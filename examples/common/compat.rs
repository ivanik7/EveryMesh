//! On-device compatibility mode: tune the radio to a foreign profile and run
//! the adapter layer on received frames; transmit foreign frames.

use alloc::string::String;
use alloc::vec::Vec;

use everymesh_companion::{MeshCoreChannel, MeshCoreRadio, MeshtasticRadio, RadioConfig};
use everymesh_core::radio::{LoRaProfile, RxMeta};
use everymesh_protocols::adapter::ProtocolContext;
use everymesh_protocols::detector::Detector;
use everymesh_protocols::model::{IdentityRef, ProtocolId, UnifiedMessage};
use everymesh_protocols::{meshcore, meshtastic};

/// A frame the compat layer wants transmitted (relay or routing answer).
pub struct OutFrame {
    pub proto: ProtocolId,
    pub frame: Vec<u8>,
    /// Send after this long (contention window / stock answer delay).
    pub delay_ms: u32,
    /// A relay for somebody else (droppable when the duty budget is spent);
    /// false for our own answers (ACK / NAK).
    pub relay: bool,
    /// Meshtastic `(from, id)` of a relay, so a pending one can be cancelled.
    pub key: Option<(u32, u32)>,
}

/// Outcome of a received frame.
pub struct RxOutcome {
    pub line: String,
    pub msg: Option<UnifiedMessage>,
    /// Seen before (retransmission or a relayed copy): not a new message.
    pub duplicate: bool,
    pub tx: Vec<OutFrame>,
    /// Cancel our pending Meshtastic relay of this `(from, id)`: somebody
    /// else rebroadcast it first.
    pub cancel: Option<(u32, u32)>,
    /// The answer to a trace WE started (Meshtastic traceroute response or
    /// a MeshCore TRACE that came back to us).
    pub trace: Option<TraceReport>,
}

/// A finished trace of ours. `key`: Meshtastic request packet id, or the
/// MeshCore trace tag, as returned when the trace was started.
pub struct TraceReport {
    pub proto: ProtocolId,
    pub key: u32,
    pub target: IdentityRef,
    /// Hops towards the target with the SNR (quarter dB, i8::MIN unknown)
    /// measured on each hop; MeshCore: hash prefixes along the path.
    pub towards: Vec<(IdentityRef, i8)>,
    /// Meshtastic: hops of the way back with their SNR. MeshCore: empty.
    pub back: Vec<(IdentityRef, i8)>,
}

/// `"a1b2c3d4"` -> 4 bytes.
fn parse_hex4(s: &str) -> Option<[u8; 4]> {
    if s.len() != 8 {
        return None;
    }
    let v = u32::from_str_radix(s, 16).ok()?;
    Some(v.to_be_bytes())
}

/// Remembered peer public keys (MeshCore adverts), for direct messages.
const MAX_PEER_KEYS: usize = 128;

pub struct Compat {
    pub mode: Option<ProtocolId>,
    pub detector: Detector,
    pub ctx: ProtocolContext,
    pub seen: u32,
    /// (unix seconds, uptime ms) when the app last set the time.
    time_base: Option<(u32, u64)>,
    meshcore_id: everymesh_protocols::adapter::LocalProtocolIdentity,
    /// The node seed (second MeshCore identity derivation).
    seed: [u8; 32],
    /// MeshCore repeater identity ("second device"), when enabled.
    mc_repeater_id: Option<everymesh_protocols::adapter::LocalProtocolIdentity>,
    meshtastic_id: everymesh_protocols::adapter::LocalProtocolIdentity,
    /// When the next periodic MeshCore advert / Meshtastic NodeInfo is due
    /// (uptime ms; index 0 Meshtastic, 1 MeshCore).
    next_announce: [u64; 2],
    /// MeshCore replay rule: every advert carries a strictly greater timestamp.
    last_advert_ts: u32,
    /// Duplicate tables and repeater decisions.
    pub mt_router: meshtastic::router::Router,
    pub mc_router: meshcore::router::Router,
    /// Counters for the `repeat` status line.
    pub relays_queued: u32,
    pub acks_queued: u32,
    pub duplicates: u32,
    /// Peer keys changed since the last flash save.
    pub peers_dirty: bool,
    /// Meshtastic peer keys changed since the last flash save.
    pub mt_peers_dirty: bool,
    /// Last NodeInfo reply per node (rate limit).
    nodeinfo_replied: Vec<(u32, u64)>,
    /// Our position from the phone: (lat_e7, lon_e7, set at uptime ms).
    my_pos: Option<(i32, i32, u64)>,
    /// How our position goes on air.
    pos_cfg: everymesh_companion::PositionConfig,
    /// Next Meshtastic position broadcast (uptime ms).
    next_mt_pos: u64,
    /// Last position reply per node (rate limit).
    pos_replied: Vec<(u32, u64)>,
    /// MeshCore TRACE tags we started (tag, uptime ms), newest last.
    mc_traces: Vec<(u32, u64)>,
    /// Our pending Meshtastic traceroutes: (request id, target, sent at ms).
    mt_traces: Vec<(u32, u32, u64)>,
    /// Radio / network settings (app-configurable, persisted by the firmware).
    radio: RadioConfig,
    /// Profiles derived from `radio` (index 0 Meshtastic, 1 MeshCore).
    profiles: [LoRaProfile; 2],
    /// Meshtastic region duty-cycle limit, percent.
    mt_duty_percent: u8,
    /// Effective Meshtastic primary channel name.
    mt_channel: String,
    /// MeshCore channel names (decode: all; our channel texts: the first).
    mc_channels: Vec<String>,
}

/// Stock defaults when nothing is configured: Meshtastic EU_868 LongFast
/// (coding_rate 0 = the preset's; 5..8 would override it, like stock),
/// slot from the channel name hash, region power limit, hop limit 3, the
/// default channel (name "" = preset name, psk [1] = well-known key);
/// MeshCore's repo-wide build default (869.618 MHz, BW 62.5, SF8, CR 4/5,
/// 20 dBm) with the "Public" channel.
pub fn default_radio() -> RadioConfig {
    let mc = meshcore::profiles::build_default();
    let public = meshcore::public_channel();
    let mut c = RadioConfig {
        meshtastic: MeshtasticRadio { region: 3, use_preset: true, preset: 0, bandwidth_hz: 250_000, spreading_factor: 11, coding_rate: 0, channel_num: 0, override_freq_khz: 0, tx_power_dbm: 0, hop_limit: 3, channel_name: String::new(), psk: alloc::vec![1], ok_to_mqtt: false },
        meshcore: MeshCoreRadio { freq_khz: mc.frequency_hz / 1000, bandwidth_hz: mc.bandwidth_hz, spreading_factor: mc.spreading_factor, coding_rate: mc.coding_rate, tx_power_dbm: mc.tx_power_dbm, channels: alloc::vec![MeshCoreChannel { name: public.name, secret: public.key }], role: meshcore::identity::node_type::CHAT, repeater: false, repeater_name: String::new(), repeater_id: None, repeater_public_key: Vec::new() },
        mt_effective_freq_khz: 0,
        mt_effective_bandwidth_hz: 0,
        mt_effective_sf: 0,
        mt_effective_cr: 0,
    };
    fill_effective(&mut c);
    c
}

fn modem_config(m: &MeshtasticRadio) -> meshtastic::profiles::ModemConfig {
    meshtastic::profiles::ModemConfig { region: m.region, use_preset: m.use_preset, preset: m.preset, bandwidth_hz: m.bandwidth_hz, spreading_factor: m.spreading_factor, coding_rate: m.coding_rate, channel_num: m.channel_num, override_freq_khz: m.override_freq_khz, tx_power_dbm: m.tx_power_dbm }
}

/// Effective primary channel name: the configured one, else the preset
/// display name (`Channels::getName`).
pub fn mt_channel_name(m: &MeshtasticRadio) -> String {
    if m.channel_name.is_empty() {
        String::from(meshtastic::profiles::preset_display_name(m.preset, m.use_preset))
    } else {
        m.channel_name.clone()
    }
}

/// Effective Meshtastic modem (`applyModemConfig`).
pub fn mt_effective(m: &MeshtasticRadio) -> Option<meshtastic::profiles::Effective> {
    meshtastic::profiles::apply_modem_config(&modem_config(m), &mt_channel_name(m))
}

/// Second MeshCore identity for the repeater: key = SHA-256("meshcore-repeater"
/// | seed | n) for the first n whose public key starts with `want` (when
/// given) and differs from the client's first byte and 00/FF.
fn derive_repeater_identity(seed: &[u8; 32], name: &str, want: Option<u8>, client_first: u8) -> Option<(everymesh_protocols::adapter::LocalProtocolIdentity, [u8; 32])> {
    use sha2::Digest;
    if want == Some(client_first) {
        return None;
    }
    for n in 0u32..20_000 {
        let mut h = sha2::Sha256::new();
        h.update(b"meshcore-repeater");
        h.update(seed);
        h.update(n.to_le_bytes());
        let sk: [u8; 32] = h.finalize().into();
        let id = meshcore::local_identity_from_seed(&sk, name);
        let pk = match &id.id {
            IdentityRef::MeshCore(everymesh_protocols::model::MeshCoreId::PublicKey(k)) => *k,
            _ => return None,
        };
        let ok = match want {
            Some(w) => pk[0] == w,
            None => pk[0] != client_first && pk[0] != 0x00 && pk[0] != 0xFF,
        };
        if ok {
            return Some((id, pk));
        }
    }
    None
}

/// Fill the `mt_effective_*` fields.
pub fn fill_effective(c: &mut RadioConfig) {
    if let Some(e) = mt_effective(&c.meshtastic) {
        c.mt_effective_freq_khz = e.frequency_hz / 1000;
        c.mt_effective_bandwidth_hz = e.bandwidth_hz;
        c.mt_effective_sf = e.spreading_factor;
        c.mt_effective_cr = e.coding_rate;
    }
}

fn freq_ok(khz: u32) -> bool {
    (150_000..=960_000).contains(&khz)
}

/// Check SET_RADIO values; the error text goes back to the app.
pub fn validate_radio(c: &RadioConfig) -> Result<(), String> {
    use meshtastic::profiles::SX1262_BANDWIDTHS_HZ;
    let m = &c.meshtastic;
    if c.meshcore.repeater {
        let n = c.meshcore.repeater_name.len();
        if n == 0 || n > 31 {
            return Err(String::from("MeshCore repeater name: 1..31 bytes"));
        }
        if matches!(c.meshcore.repeater_id, Some(0x00) | Some(0xFF)) {
            return Err(String::from("MeshCore repeater id 00 / FF is reserved"));
        }
    }
    if !(1..=4).contains(&c.meshcore.role) {
        return Err(alloc::format!("MeshCore role {} not supported (1 chat, 2 repeater, 3 room server, 4 sensor)", c.meshcore.role));
    }
    if meshtastic::profiles::region_by_code(m.region).is_none() {
        return Err(alloc::format!("Meshtastic region {} not supported (sub-GHz regions only)", m.region));
    }
    if m.use_preset {
        if meshtastic::profiles::preset_by_value(m.preset).is_none() {
            return Err(alloc::format!("Meshtastic preset {} unknown", m.preset));
        }
        if m.coding_rate != 0 && !(5..=8).contains(&m.coding_rate) {
            return Err("Meshtastic coding rate: 5..8 (or 0 = preset)".into());
        }
    } else {
        if !SX1262_BANDWIDTHS_HZ.contains(&m.bandwidth_hz) {
            return Err(alloc::format!("Meshtastic bandwidth {} Hz not supported by the SX1262", m.bandwidth_hz));
        }
        if !(5..=12).contains(&m.spreading_factor) || !(5..=8).contains(&m.coding_rate) {
            return Err("Meshtastic SF 5..12, CR 5..8".into());
        }
    }
    if m.override_freq_khz != 0 && !freq_ok(m.override_freq_khz) {
        return Err("Meshtastic override frequency must be 150..960 MHz".into());
    }
    if m.hop_limit > 7 {
        return Err("Meshtastic hop limit 0..7".into());
    }
    if m.channel_name.len() > 11 || m.channel_name.chars().any(|ch| ch.is_control()) {
        return Err("Meshtastic channel name: at most 11 bytes".into());
    }
    match m.psk.len() {
        0 | 16 | 32 => {}
        1 if m.psk[0] <= 10 => {}
        _ => return Err("Meshtastic PSK: empty, 1 byte index 0..10, 16 or 32 bytes".into()),
    }
    match mt_effective(m) {
        Some(e) if freq_ok(e.frequency_hz / 1000) => {}
        _ => return Err("Meshtastic frequency out of range".into()),
    }
    let mc = &c.meshcore;
    if !freq_ok(mc.freq_khz) {
        return Err("MeshCore frequency must be 150..960 MHz".into());
    }
    if !SX1262_BANDWIDTHS_HZ.contains(&mc.bandwidth_hz) {
        return Err(alloc::format!("MeshCore bandwidth {} Hz not supported by the SX1262", mc.bandwidth_hz));
    }
    if !(5..=12).contains(&mc.spreading_factor) || !(5..=8).contains(&mc.coding_rate) {
        return Err("MeshCore SF 5..12, CR 5..8".into());
    }
    if !(meshtastic::profiles::SX1262_MIN_DBM..=meshtastic::profiles::SX1262_MAX_DBM).contains(&mc.tx_power_dbm) {
        return Err("MeshCore TX power -9..22 dBm".into());
    }
    if mc.channels.len() > 8 {
        return Err("at most 8 MeshCore channels".into());
    }
    for ch in mc.channels.iter() {
        if ch.secret.len() != 16 && ch.secret.len() != 32 {
            return Err(alloc::format!("MeshCore channel '{}': secret must be 16 or 32 bytes", ch.name));
        }
        if ch.name.is_empty() || ch.name.len() > 31 || ch.name.chars().any(|c| c.is_control()) {
            return Err("MeshCore channel name: 1..31 bytes".into());
        }
    }
    Ok(())
}

/// Pending MeshCore traces remembered (oldest dropped) and their lifetime.
const MC_TRACE_PENDING_MAX: usize = 8;
const MC_TRACE_TIMEOUT_MS: u64 = 60_000;

/// How long the answer to one of our Meshtastic traceroutes is awaited.
const MT_TRACE_KEEP_MS: u64 = 60_000;
/// Pending Meshtastic traceroutes remembered at once.
const MT_TRACE_MAX: usize = 4;

/// Meshtastic NodeInfo: first 30 s after boot, then every 3 h (the
/// Meshtastic firmware default).
const MT_NODEINFO_FIRST_MS: u64 = 30_000;
const MT_NODEINFO_INTERVAL_MS: u64 = 3 * 3_600_000;
/// MeshCore flood advert: first 45 s after boot, then every 12 h (adverts
/// flood the whole mesh, so they are kept rare).
const MC_ADVERT_FIRST_MS: u64 = 45_000;
const MC_ADVERT_INTERVAL_MS: u64 = 12 * 3_600_000;

impl Compat {
    pub fn new(seed: &[u8; 32], name: &str) -> Self {
        let mut ctx = ProtocolContext::new(0, 1_700_000_000, LoRaProfile::EVERYMESH_EU868);
        // Channels: see `apply_radio` (the Meshtastic primary channel first).
        ctx.channels.push(meshtastic::default_channel_key());
        ctx.channels.push(meshcore::public_channel());
        let meshcore_id = meshcore::local_identity_from_seed(seed, name);
        // Meshtastic node number: low 32 bits of the seed-derived address.
        let addr = everymesh_core::identity::Identity::from_seed(seed).address();
        let num = u32::from_be_bytes([addr.0[4], addr.0[5], addr.0[6], addr.0[7]]);
        // Meshtastic PKI key (X25519), derived from the seed so it never
        // changes across reflashes (stock nodes flag a changed key).
        let mt_secret: [u8; 32] = {
            use sha2::Digest;
            let mut h = sha2::Sha256::new();
            h.update(b"meshtastic-pki-x25519");
            h.update(seed);
            h.finalize().into()
        };
        let meshtastic_id = everymesh_protocols::adapter::LocalProtocolIdentity { protocol: ProtocolId::Meshtastic, id: IdentityRef::Meshtastic(num), display_name: String::from(name), short_name: name.chars().take(4).collect(), secret: mt_secret.to_vec() };
        ctx.local = Some(meshcore_id.clone());
        let mc_pk = match &meshcore_id.id {
            IdentityRef::MeshCore(everymesh_protocols::model::MeshCoreId::PublicKey(k)) => *k,
            _ => [0; 32],
        };
        let mut c = Self {
            radio: default_radio(),
            profiles: [LoRaProfile::EVERYMESH_EU868; 2],
            mt_duty_percent: 100,
            mt_channel: String::new(),
            mc_channels: Vec::new(),
            peers_dirty: false,
            mt_peers_dirty: false,
            nodeinfo_replied: Vec::new(),
            my_pos: None,
            pos_cfg: everymesh_companion::PositionConfig::default(),
            next_mt_pos: 60_000,
            pos_replied: Vec::new(),
            mc_traces: Vec::new(),
            mt_traces: Vec::new(),
            mode: None,
            detector: Detector::with_all(None, None),
            ctx,
            seen: 0,
            time_base: None,
            meshcore_id,
            meshtastic_id,
            next_announce: [MT_NODEINFO_FIRST_MS, MC_ADVERT_FIRST_MS],
            last_advert_ts: 0,
            mt_router: meshtastic::router::Router::new(num, 64),
            mc_router: meshcore::router::Router::new(&mc_pk, 128),
            seed: *seed,
            mc_repeater_id: None,
            relays_queued: 0,
            acks_queued: 0,
            duplicates: 0,
        };
        c.apply_radio(default_radio());
        c
    }

    /// Current radio settings with the effective Meshtastic values.
    pub fn radio(&self) -> RadioConfig {
        self.radio.clone()
    }

    /// Take new radio settings (validated by the caller with
    /// [`validate_radio`]): profiles, channels, hop limit. The firmware
    /// retunes the radio afterwards.
    pub fn apply_radio(&mut self, mut c: RadioConfig) {
        fill_effective(&mut c);
        let mt = mt_effective(&c.meshtastic).map(|e| (e.profile(), e.region.duty_cycle_percent));
        let (mt_profile, duty) = mt.unwrap_or_else(|| (meshtastic::profiles::apply_modem_config(&modem_config(&default_radio().meshtastic), "LongFast").map(|e| e.profile()).unwrap_or(LoRaProfile::EVERYMESH_EU868), 10));
        let mut mc = meshcore::profiles::build_default();
        mc.frequency_hz = c.meshcore.freq_khz * 1000;
        mc.bandwidth_hz = c.meshcore.bandwidth_hz;
        mc.spreading_factor = c.meshcore.spreading_factor;
        mc.coding_rate = c.meshcore.coding_rate;
        mc.tx_power_dbm = c.meshcore.tx_power_dbm.clamp(meshtastic::profiles::SX1262_MIN_DBM, meshtastic::profiles::SX1262_MAX_DBM);
        self.profiles = [mt_profile, mc];
        self.mt_duty_percent = duty;
        self.mt_channel = mt_channel_name(&c.meshtastic);
        self.ctx.ok_to_mqtt = c.meshtastic.ok_to_mqtt;
        // MeshCore repeater "second device": own key (from the seed, searched
        // for the wanted first byte), relaying under its hash.
        let client_pk = self.meshcore_public_key();
        self.mc_repeater_id = None;
        c.meshcore.repeater_public_key = Vec::new();
        if c.meshcore.repeater {
            if let Some((id, pk)) = derive_repeater_identity(&self.seed, &c.meshcore.repeater_name, c.meshcore.repeater_id, client_pk[0]) {
                c.meshcore.repeater_public_key = pk.to_vec();
                self.mc_router.self_hash = [pk[0], pk[1], pk[2]];
                self.mc_repeater_id = Some(id);
            }
        }
        if self.mc_repeater_id.is_none() {
            self.mc_router.self_hash = [client_pk[0], client_pk[1], client_pk[2]];
        }
        // Meshtastic's primary channel MUST come first: the Meshtastic adapter
        // uses the first channel when none is named (NodeInfo, NAKs). With
        // MeshCore's Public first, our NodeInfo went out under a key stock
        // Meshtastic nodes don't have, so they never learned our PKI key.
        // The name is stored resolved ("" -> preset name), the PSK raw (the
        // adapter expands 1-byte indexes).
        self.ctx.channels.clear();
        self.ctx.channels.push(everymesh_protocols::adapter::ChannelKey { name: self.mt_channel.clone(), key: c.meshtastic.psk.clone() });
        self.mc_channels.clear();
        for ch in c.meshcore.channels.iter() {
            self.ctx.channels.push(everymesh_protocols::adapter::ChannelKey { name: ch.name.clone(), key: ch.secret.clone() });
            self.mc_channels.push(ch.name.clone());
        }
        self.radio = c;
    }

    /// Meshtastic hop limit for our own packets (0 = stock default 3).
    fn mt_hop_limit(&self) -> u8 {
        match self.radio.meshtastic.hop_limit {
            0 => 3,
            h => h.min(7),
        }
    }

    /// Effective Meshtastic primary channel name.
    pub fn mt_channel_name(&self) -> &str {
        &self.mt_channel
    }

    /// MeshCore channel our channel texts go to (the first configured one).
    pub fn mc_default_channel(&self) -> Option<&str> {
        self.mc_channels.first().map(|s| s.as_str())
    }

    /// Duty-cycle limit in percent: the Meshtastic region's when stricter
    /// than our 10 % policy.
    pub fn duty_percent(&self) -> u8 {
        self.mt_duty_percent.clamp(1, 10)
    }

    /// Our MeshCore public key (Ed25519, derived from the identity seed).
    pub fn meshcore_public_key(&self) -> [u8; 32] {
        match &self.meshcore_id.id {
            IdentityRef::MeshCore(everymesh_protocols::model::MeshCoreId::PublicKey(k)) => *k,
            _ => [0; 32],
        }
    }

    /// Name announced in our MeshCore adverts.
    pub fn meshcore_name(&self) -> &str {
        &self.meshcore_id.display_name
    }

    /// Our Meshtastic node number.
    pub fn meshtastic_num(&self) -> u32 {
        match self.meshtastic_id.id {
            IdentityRef::Meshtastic(n) => n,
            _ => 0,
        }
    }

    /// Long name announced in our Meshtastic NodeInfo.
    pub fn meshtastic_long_name(&self) -> &str {
        &self.meshtastic_id.display_name
    }

    /// Short name announced in our Meshtastic NodeInfo.
    pub fn meshtastic_short_name(&self) -> &str {
        &self.meshtastic_id.short_name
    }

    /// Profile the receiver parks on: the single network of a compat mode,
    /// or Meshtastic in scan (MeshCore is CAD-probed from there).
    pub fn home_profile(&self, mode: Option<ProtocolId>) -> LoRaProfile {
        self.profile(mode.unwrap_or(ProtocolId::Meshtastic))
    }

    /// Change the display name used on the foreign networks.
    pub fn set_name(&mut self, name: &str) {
        self.meshcore_id.display_name = String::from(name);
        self.meshtastic_id.display_name = String::from(name);
        self.meshtastic_id.short_name = name.chars().take(4).collect();
    }

    /// Set the wall clock (from the companion app).
    pub fn set_time(&mut self, unix_s: u32, now: u64) {
        self.time_base = Some((unix_s, now));
    }

    fn unix_time(&self, now: u64) -> u32 {
        match self.time_base {
            Some((u, t0)) => u.wrapping_add((now.saturating_sub(t0) / 1000) as u32),
            None => 1_700_000_000 + (now / 1000) as u32,
        }
    }

    fn select_identity(&mut self, mode: ProtocolId) {
        self.ctx.local = Some(match mode {
            ProtocolId::Meshtastic => self.meshtastic_id.clone(),
            _ => self.meshcore_id.clone(),
        });
    }

    /// Profile to tune the radio to for `mode` (from the radio settings).
    pub fn profile(&self, mode: ProtocolId) -> LoRaProfile {
        match mode {
            ProtocolId::MeshCore => self.profiles[1],
            _ => self.profiles[0],
        }
    }

    /// Classify and decode a received frame; returns a one-line summary and
    /// the decoded message, if any.
    pub fn on_rx(&mut self, frame: &[u8], meta: &RxMeta, now: u64, random: [u8; 32]) -> (String, Option<UnifiedMessage>) {
        self.ctx.now_ms = now;
        self.ctx.random = random;
        self.seen += 1;
        let (d, r) = self.detector.classify(frame, meta, &self.ctx);
        match r {
            Some(Ok(m)) => {
                let line = alloc::format!("[{} {}] {} -> {} {:?} {} | {}", d.protocol, d.score, m.source, m.destination, m.content_type, m.text_payload().map(|t| alloc::format!("{:?}", t)).unwrap_or_default(), m.security.label());
                (line, Some(m))
            }
            Some(Err(e)) => (alloc::format!("[{} {}] decode error {}", d.protocol, d.score, e), None),
            None => (alloc::format!("[unknown {} probable {:?}] {} bytes", d.score, d.probable, frame.len()), None),
        }
    }

    /// Repeat (relay) packets for others on `proto`.
    pub fn set_repeat(&mut self, proto: ProtocolId, on: bool) {
        match proto {
            ProtocolId::MeshCore => self.mc_router.repeat = on,
            _ => self.mt_router.repeat = on,
        }
    }

    /// MeshCore repeater delay factors in hundredths: flood `txdelay`
    /// (stock 0.5 -> 50) and `direct.txdelay` (0.2 -> 20; also used for
    /// TRACE forwarding).
    pub fn set_mc_delay_factors(&mut self, flood_x100: u16, direct_x100: u16) {
        self.mc_router.set_delay_factors_x100(flood_x100, direct_x100);
    }

    /// Start a MeshCore TRACE along `path` (1-byte repeater hashes, the full
    /// round trip like stock `trace a,b,a`). Returns the frame to transmit
    /// now and the trace tag (`TraceReport::key` when it comes back).
    pub fn meshcore_trace(&mut self, path: &[u8], now: u64, random: [u8; 32]) -> Option<(Vec<u8>, u32)> {
        let tag = u32::from_le_bytes([random[0], random[1], random[2], random[3]]);
        let auth = u32::from_le_bytes([random[4], random[5], random[6], random[7]]);
        let f = meshcore::trace::build_trace(tag, auth, 0, path).ok()?;
        // `sendDirect` marks it seen.
        self.remember_sent(ProtocolId::MeshCore, &f, now);
        self.mc_traces.retain(|(t, at)| *t != tag && now.saturating_sub(*at) < MC_TRACE_TIMEOUT_MS);
        if self.mc_traces.len() >= MC_TRACE_PENDING_MAX {
            self.mc_traces.remove(0);
        }
        self.mc_traces.push((tag, now));
        Some((f, tag))
    }

    /// A MeshCore trace that reached the end of its path here: ours?
    fn meshcore_trace_report(&mut self, t: &meshcore::trace::Trace, snr_db: f32, now: u64) -> Option<TraceReport> {
        let i = self.mc_traces.iter().position(|(tag, at)| *tag == t.tag && now.saturating_sub(*at) < MC_TRACE_TIMEOUT_MS)?;
        self.mc_traces.remove(i);
        let hp = |h: Vec<u8>| IdentityRef::MeshCore(everymesh_protocols::model::MeshCoreId::HashPrefix(h));
        let me = self.mc_router.self_hash[0];
        let target = hp(t.last_hop().map(|h| h.to_vec()).unwrap_or_default());
        let towards = t.hops_report(&[me], meshcore::trace::snr_q(snr_db)).into_iter().map(|(h, s)| (hp(h), s)).collect();
        Some(TraceReport { proto: ProtocolId::MeshCore, key: t.tag, target, towards, back: Vec::new() })
    }

    /// Scale the Meshtastic relay (rebroadcast) delay: 100 = the stock
    /// contention window, 50 = half as long, 200 = twice.
    pub fn set_mt_delay_factor(&mut self, x100: u16) {
        self.mt_router.delay_x100 = x100;
    }

    /// Current Meshtastic relay delay factor (100 = stock).
    pub fn mt_delay_factor(&self) -> u16 {
        self.mt_router.delay_x100
    }

    pub fn repeat(&self, proto: ProtocolId) -> bool {
        match proto {
            ProtocolId::MeshCore => self.mc_router.repeat,
            _ => self.mt_router.repeat,
        }
    }

    /// Remember a frame we transmitted, so its echoes are duplicates.
    pub fn remember_sent(&mut self, proto: ProtocolId, frame: &[u8], now: u64) {
        match proto {
            ProtocolId::MeshCore => self.mc_router.remember_frame(frame),
            _ => self.mt_router.remember_frame(frame, now),
        }
    }

    /// Receive pipeline for a frame heard on `on`'s profile: duplicate
    /// check, decode, repeater decision, ACK/NAK for what is addressed to us.
    pub fn receive(&mut self, on: ProtocolId, frame: &[u8], meta: &RxMeta, now: u64, random: [u8; 32]) -> RxOutcome {
        let r32 = u32::from_le_bytes([random[8], random[9], random[10], random[11]]);
        let mut out = RxOutcome { line: String::new(), msg: None, duplicate: false, tx: Vec::new(), cancel: None, trace: None };
        // Decode with the identity of the network the frame came from.
        self.select_identity(on);
        self.ctx.profile = self.profile(on);
        let (line, msg) = self.on_rx(frame, meta, now, random);
        out.line = line;
        match on {
            ProtocolId::MeshCore => {
                let d = self.mc_router.on_receive_snr(frame, meta.snr_db, &self.profile(on), r32);
                out.duplicate = d.duplicate;
                if let Some(t) = &d.trace {
                    out.trace = self.meshcore_trace_report(t, meta.snr_db, now);
                }
                // A direct message we decrypted is for us: deliver, don't re-flood
                // it (stock firmware forwards only what it can't consume).
                let mine = msg.as_ref().is_some_and(|m| m.content_type == everymesh_protocols::model::ContentType::Text && m.destination == IdentityRef::MeshCore(everymesh_protocols::model::MeshCoreId::PublicKey(self.meshcore_public_key())));
                if let Some((f, delay_ms)) = d.forward.filter(|_| !mine) {
                    self.relays_queued += 1;
                    out.tx.push(OutFrame { proto: on, frame: f, delay_ms, relay: true, key: None });
                }
                if let Some(m) = &msg {
                    self.learn_meshcore_peer(m);
                    // A direct text to us: ACK it like the stock chat firmware
                    // (flood ACK with the 4-byte code; CLI data is not acked).
                    if !d.duplicate && m.content_type == everymesh_protocols::model::ContentType::Text && m.meta(meshcore::meta::TXT_TYPE).is_some_and(|t| t == "plain" || t == "signed") {
                        if let Some(code) = m.meta(meshcore::meta::ACK_CODE).and_then(parse_hex4) {
                            let f = meshcore::router::ack_frame(code);
                            self.mc_router.remember_frame(&f);
                            self.acks_queued += 1;
                            out.tx.push(OutFrame { proto: on, frame: f, delay_ms: meshcore::router::ACK_DELAY_MS, relay: false, key: None });
                        }
                    }
                }
            }
            _ => {
                let d = self.mt_router.on_receive(frame, &self.profile(on), meta.snr_db, r32, now);
                out.duplicate = d.duplicate;
                if d.cancel_relay {
                    out.cancel = Some(d.key);
                }
                let traceroute = msg.as_ref().is_some_and(|m| m.meta("portnum") == Some("70"));
                if let Some((mut f, delay_ms)) = d.relay {
                    // TraceRouteModule::alterReceivedProtobuf: a relayed
                    // traceroute carries our node num and the SNR we heard it.
                    if traceroute {
                        if let Some(t) = meshtastic::traceroute::alter_relay(frame, &f, self.meshtastic_num(), meta.snr_db, &self.ctx) {
                            f = t;
                        }
                    }
                    self.relays_queued += 1;
                    out.tx.push(OutFrame { proto: on, frame: f, delay_ms, relay: true, key: Some(d.key) });
                }
                // Traceroute addressed to us: answer a request (the reply
                // replaces the ACK, like stock), or complete one of ours.
                let mut replied = false;
                if traceroute && !d.duplicate {
                    let me = self.meshtastic_num();
                    let mut r = random;
                    r.rotate_left(12);
                    self.prepare_meshtastic_ctx(now, r);
                    if let Some(f) = meshtastic::traceroute::reply(frame, me, meta.snr_db, &self.ctx) {
                        self.mt_router.remember_frame(&f.bytes, now);
                        replied = true;
                        out.tx.push(OutFrame { proto: on, frame: f.bytes, delay_ms: meshtastic::router::answer_delay_ms(&self.profile(on), r32 >> 12), relay: false, key: None });
                    } else if let Some(t) = meshtastic::traceroute::parse_response(frame, me, meta.snr_db, &self.ctx) {
                        self.mt_traces.retain(|e| now.saturating_sub(e.2) < MT_TRACE_KEEP_MS);
                        if let Some(i) = self.mt_traces.iter().position(|e| e.0 == t.request_id) {
                            self.mt_traces.swap_remove(i);
                            let id = |v: Vec<(u32, i8)>| v.into_iter().map(|(n, q)| (IdentityRef::Meshtastic(n), q)).collect();
                            out.trace = Some(TraceReport { proto: ProtocolId::Meshtastic, key: t.request_id, target: IdentityRef::Meshtastic(t.target), towards: id(t.towards), back: id(t.back) });
                        }
                    }
                }
                // NodeInfo: learn the sender's PKI key; answer a want_response
                // request with our NodeInfo (key exchange, NodeInfoModule).
                if let Some(m) = msg.as_ref().filter(|m| m.content_type == everymesh_protocols::model::ContentType::NodeInfo && !d.duplicate) {
                    if let IdentityRef::Meshtastic(from) = m.source {
                        if let Some(k) = m.meta("public_key").and_then(parse_hex32) {
                            if self.add_meshtastic_peer(from, &k) {
                                esp_println::println!("[Meshtastic] PKI key of !{:08x} learned", from);
                            }
                        }
                        let to_us_or_all = m.destination.is_broadcast() || m.destination == IdentityRef::Meshtastic(self.meshtastic_num());
                        if m.meta("want_response") == Some("true") && to_us_or_all && from != self.meshtastic_num() {
                            let recent = self.nodeinfo_replied.iter().any(|(n, t)| *n == from && now.saturating_sub(*t) < 300_000);
                            if !recent {
                                self.nodeinfo_replied.retain(|(n, t)| *n != from && now.saturating_sub(*t) < 300_000);
                                self.nodeinfo_replied.push((from, now));
                                let mut r = random;
                                r.rotate_left(8);
                                if let Some(f) = self.meshtastic_nodeinfo_to(from, false, now, r) {
                                    out.tx.push(OutFrame { proto: on, frame: f, delay_ms: meshtastic::router::answer_delay_ms(&self.profile(on), r32 >> 4), relay: false, key: None });
                                }
                            }
                        }
                    }
                }
                // Position request (want_response) to us: answer with ours
                // (PositionModule::allocReply), rate-limited per node.
                if let Some(m) = msg.as_ref().filter(|m| m.content_type == everymesh_protocols::model::ContentType::Position && !d.duplicate && m.meta("want_response") == Some("true")) {
                    if let IdentityRef::Meshtastic(from) = m.source {
                        let to_us = m.destination == IdentityRef::Meshtastic(self.meshtastic_num());
                        let recent = self.pos_replied.iter().any(|(n, t)| *n == from && now.saturating_sub(*t) < 300_000);
                        if to_us && self.pos_cfg.mt_broadcast && !recent {
                            let req_id = meshtastic::header::PacketHeader::parse_raw(frame).ok().map(|h| h.id).unwrap_or(0);
                            self.pos_replied.retain(|(n, t)| *n != from && now.saturating_sub(*t) < 300_000);
                            self.pos_replied.push((from, now));
                            let mut r = random;
                            r.rotate_left(12);
                            if let Some(f) = self.meshtastic_position_frame(from, req_id, now, r) {
                                out.tx.push(OutFrame { proto: on, frame: f, delay_ms: meshtastic::router::answer_delay_ms(&self.profile(on), r32 >> 6), relay: false, key: None });
                            }
                        }
                    }
                }
                if let Some(f) = self.meshtastic_answer(frame, msg.as_ref(), now, random).filter(|_| !replied) {
                    self.acks_queued += 1;
                    out.tx.push(OutFrame { proto: on, frame: f, delay_ms: meshtastic::router::answer_delay_ms(&self.profile(on), r32 >> 8), relay: false, key: None });
                }
            }
        }
        if out.duplicate {
            self.duplicates += 1;
        }
        out.msg = msg;
        out
    }

    /// `ReliableRouter`: a want_ack packet addressed to us is answered with
    /// an ACK on its channel (also when it is a retransmission: our first
    /// ACK was lost), or a NAK on the primary channel when we cannot decode
    /// it (PKI_UNKNOWN_PUBKEY for PKI, NO_CHANNEL otherwise).
    fn meshtastic_answer(&mut self, frame: &[u8], msg: Option<&UnifiedMessage>, now: u64, random: [u8; 32]) -> Option<Vec<u8>> {
        let (h, _) = meshtastic::header::PacketHeader::parse(frame).ok()?;
        if h.to != self.meshtastic_num() || !h.want_ack {
            return None;
        }
        let undecoded = msg.is_none_or(|m| m.content_type == everymesh_protocols::model::ContentType::Opaque);
        // Never answer an answer.
        if msg.is_some_and(|m| matches!(m.content_type, everymesh_protocols::model::ContentType::Ack | everymesh_protocols::model::ContentType::RouteControl)) {
            return None;
        }
        let (err, channel) = if !undecoded {
            (meshtastic::proto::ROUTING_ERROR_NONE, msg.and_then(|m| m.channel.clone()))
        } else if h.channel == 0 {
            (meshtastic::proto::ROUTING_ERROR_PKI_UNKNOWN_PUBKEY, None)
        } else {
            (meshtastic::proto::ROUTING_ERROR_NO_CHANNEL, None)
        };
        // ReliableRouter::sniffReceived: a decoded non-text reply (request_id
        // / reply_id, e.g. a traceroute response) was implicitly ACKed
        // already; only a 0-hop ACK when it came directly or via next-hop.
        let reply = !undecoded && msg.is_some_and(|m| m.content_type != everymesh_protocols::model::ContentType::Text && (m.meta("request_id").is_some() || m.reply_to.is_some()));
        let hop = if reply {
            if h.hops_away() == Some(0) || h.next_hop != 0 {
                0
            } else {
                return None;
            }
        } else {
            meshtastic::router::hop_limit_for_response(h.hop_start, h.hop_limit)
        };
        // Fresh packet id: other bytes than the ones used for delays.
        let mut r = random;
        r.rotate_left(16);
        self.prepare_meshtastic_ctx(now, r);
        let f = meshtastic::MeshtasticAdapter::new().routing_answer(h.from, h.id, err, channel.as_deref(), hop, &self.ctx).ok()?.bytes;
        self.mt_router.remember_frame(&f, now);
        Some(f)
    }

    /// Context for building a Meshtastic frame of ours (packet id from
    /// `random[0..4]`).
    fn prepare_meshtastic_ctx(&mut self, now: u64, random: [u8; 32]) {
        let mode = ProtocolId::Meshtastic;
        self.ctx.now_ms = now;
        self.ctx.unix_time_s = self.unix_time(now);
        self.ctx.random = random;
        self.ctx.profile = self.profile(mode);
        self.select_identity(mode);
    }

    /// Start a Meshtastic traceroute to `to` (TRACEROUTE_APP request on the
    /// primary channel, want_response + want_ack, our hop limit). Returns
    /// the frame to transmit and its packet id; the answer arrives as
    /// `RxOutcome::trace` with `key` = that id. Stock destinations answer
    /// with the traceroute response instead of an ACK.
    pub fn meshtastic_traceroute(&mut self, to: u32, now: u64, random: [u8; 32]) -> Option<(Vec<u8>, u32)> {
        if to == self.meshtastic_num() {
            return None;
        }
        self.prepare_meshtastic_ctx(now, random);
        let f = meshtastic::traceroute::request(to, self.mt_hop_limit(), Some(&self.mt_channel.clone()), &self.ctx).ok()?.bytes;
        let id = meshtastic::header::PacketHeader::parse_raw(&f).ok()?.id;
        self.remember_sent(ProtocolId::Meshtastic, &f, now);
        self.mt_traces.retain(|e| now.saturating_sub(e.2) < MT_TRACE_KEEP_MS && e.0 != id);
        if self.mt_traces.len() >= MT_TRACE_MAX {
            self.mt_traces.remove(0);
        }
        self.mt_traces.push((id, to, now));
        Some((f, id))
    }

    /// Our position from the phone (0,0 clears it).
    pub fn set_my_position(&mut self, lat_e7: i32, lon_e7: i32, now: u64) {
        let first = self.my_pos.is_none();
        self.my_pos = if lat_e7 == 0 && lon_e7 == 0 { None } else { Some((lat_e7, lon_e7, now)) };
        if first && self.my_pos.is_some() {
            // Share soon after the first fix instead of waiting a full interval.
            self.next_mt_pos = self.next_mt_pos.min(now + 10_000);
            if self.pos_cfg.mc_share {
                self.next_announce[1] = self.next_announce[1].min(now + 15_000);
            }
        }
    }

    pub fn position_config(&self) -> everymesh_companion::PositionConfig {
        self.pos_cfg
    }

    pub fn set_position_config(&mut self, c: everymesh_companion::PositionConfig, now: u64) {
        let mc_turned_on = c.mc_share && !self.pos_cfg.mc_share;
        let mt_turned_on = c.mt_broadcast && !self.pos_cfg.mt_broadcast;
        self.pos_cfg = c;
        if mt_turned_on {
            self.next_mt_pos = now + 10_000;
        }
        if mc_turned_on && self.my_pos.is_some() {
            self.next_announce[1] = self.next_announce[1].min(now + 15_000);
        }
    }

    /// Our position truncated to `bits` of precision like stock
    /// (PositionModule: keep the top bits, then centre in the cell).
    fn fuzzed(v: i32, bits: u8) -> i32 {
        if bits == 0 || bits >= 32 {
            return v;
        }
        let mask = u32::MAX << (32 - bits as u32);
        ((v as u32 & mask).wrapping_add(1u32 << (31 - bits as u32))) as i32
    }

    /// A Meshtastic POSITION_APP packet with our position to `to`
    /// (broadcast or a requester; `request_id` != 0 for a reply).
    fn meshtastic_position_frame(&mut self, to: u32, request_id: u32, now: u64, random: [u8; 32]) -> Option<Vec<u8>> {
        let (lat, lon, _) = self.my_pos?;
        self.prepare_meshtastic_ctx(now, random);
        let bits = self.pos_cfg.mt_precision_bits;
        let p = meshtastic::proto::Position { latitude_i: Some(Self::fuzzed(lat, bits)), longitude_i: Some(Self::fuzzed(lon, bits)), time: self.ctx.unix_time_s, precision_bits: bits as u32, ..Default::default() };
        let data = meshtastic::proto::Data { portnum: meshtastic::ports::POSITION_APP, payload: p.encode(), request_id, ..Default::default() };
        let ch = self.mt_channel.clone();
        let f = meshtastic::MeshtasticAdapter::new().encode_data(to, &data, Some(&ch), self.mt_hop_limit(), false, &self.ctx).ok()?.bytes;
        self.remember_sent(ProtocolId::Meshtastic, &f, now);
        Some(f)
    }

    /// The periodic Meshtastic position broadcast, when due.
    pub fn periodic_position(&mut self, now: u64, random: [u8; 32]) -> Option<Vec<u8>> {
        if !self.pos_cfg.mt_broadcast || self.my_pos.is_none() || now < self.next_mt_pos {
            return None;
        }
        self.next_mt_pos = now + self.pos_cfg.mt_interval_s.max(60) as u64 * 1000;
        self.meshtastic_position_frame(0xFFFF_FFFF, 0, now, random)
    }

    /// Keep the public key of a MeshCore node that adverted (to decrypt and
    /// ACK its direct messages).
    fn learn_meshcore_peer(&mut self, m: &UnifiedMessage) {
        if m.content_type != everymesh_protocols::model::ContentType::Advert {
            return;
        }
        let IdentityRef::MeshCore(everymesh_protocols::model::MeshCoreId::PublicKey(k)) = &m.source else {
            return;
        };
        let k = *k;
        self.add_meshcore_peer(&k);
    }

    /// Remember a MeshCore peer key (advert, app contact, flash). Returns
    /// true when it was new; most recent keys are kept (LRU, MAX_PEER_KEYS).
    pub fn add_meshcore_peer(&mut self, k: &[u8; 32]) -> bool {
        if *k == self.meshcore_public_key() || everymesh_protocols::meshcore::identity::verifying_key(k).is_err() {
            return false;
        }
        let id = IdentityRef::MeshCore(everymesh_protocols::model::MeshCoreId::PublicKey(*k));
        let before = self.ctx.peer_keys.len();
        let was_last = self.ctx.peer_keys.last().is_some_and(|(i, _)| *i == id);
        self.ctx.peer_keys.retain(|(i, _)| *i != id);
        let new = self.ctx.peer_keys.len() == before;
        if self.ctx.peer_keys.len() >= MAX_PEER_KEYS {
            self.ctx.peer_keys.remove(0);
        }
        self.ctx.peer_keys.push((id, k.to_vec()));
        if new || !was_last {
            self.peers_dirty = true;
        }
        new
    }

    /// Our Meshtastic PKI public key (X25519), as sent in NodeInfo.
    pub fn meshtastic_public_key(&self) -> [u8; 32] {
        let sk = <[u8; 32]>::try_from(self.meshtastic_id.secret.as_slice()).unwrap_or([0; 32]);
        meshtastic::crypto::x25519_public(&sk)
    }

    /// Whether we know `num`'s PKI key (DMs to it are then PKI-encrypted).
    pub fn has_meshtastic_peer(&self, num: u32) -> bool {
        self.ctx.peer_key(&IdentityRef::Meshtastic(num)).is_some_and(|k| k.len() == 32)
    }

    /// Remember a Meshtastic node's PKI public key (from its NodeInfo or
    /// flash). Returns true when new or changed.
    pub fn add_meshtastic_peer(&mut self, num: u32, k: &[u8; 32]) -> bool {
        if num == self.meshtastic_num() || *k == [0u8; 32] {
            return false;
        }
        let id = IdentityRef::Meshtastic(num);
        if self.ctx.peer_key(&id) == Some(&k[..]) {
            return false;
        }
        self.ctx.peer_keys.retain(|(i, _)| *i != id);
        if self.ctx.peer_keys.len() >= MAX_PEER_KEYS {
            self.ctx.peer_keys.remove(0);
        }
        self.ctx.peer_keys.push((id, k.to_vec()));
        self.mt_peers_dirty = true;
        true
    }

    /// Known Meshtastic PKI keys (for persisting).
    pub fn meshtastic_peers(&self) -> Vec<(u32, [u8; 32])> {
        self.ctx
            .peer_keys
            .iter()
            .filter_map(|(i, k)| match i {
                IdentityRef::Meshtastic(n) => <[u8; 32]>::try_from(k.as_slice()).ok().map(|k| (*n, k)),
                _ => None,
            })
            .collect()
    }

    /// Our NodeInfo sent directly to `to` (with want_response it asks for
    /// theirs back): the PKI key exchange stock nodes do before a DM.
    pub fn meshtastic_nodeinfo_to(&mut self, to: u32, want_response: bool, now: u64, random: [u8; 32]) -> Option<Vec<u8>> {
        let mode = ProtocolId::Meshtastic;
        self.ctx.now_ms = now;
        self.ctx.unix_time_s = self.unix_time(now);
        self.ctx.random = random;
        self.ctx.profile = self.profile(mode);
        self.select_identity(mode);
        let src = self.meshtastic_id.id.clone();
        let mut m = UnifiedMessage::text(src, IdentityRef::Meshtastic(to), mode, "");
        m.content_type = everymesh_protocols::model::ContentType::NodeInfo;
        m.payload = Vec::new();
        m.channel = Some(self.mt_channel.clone());
        m.set_meta("hop_limit", alloc::format!("{}", self.mt_hop_limit()));
        if want_response {
            m.set_meta("want_response", "true");
        }
        let f = self.detector.adapter(mode)?.encode(&m, &self.ctx).ok()?.bytes;
        self.remember_sent(mode, &f, now);
        Some(f)
    }

    /// Known MeshCore peer keys, oldest first (for persisting).
    pub fn meshcore_peers(&self) -> Vec<[u8; 32]> {
        self.ctx.peer_keys.iter().filter(|(i, _)| matches!(i, IdentityRef::MeshCore(_))).filter_map(|(_, k)| <[u8; 32]>::try_from(k.as_slice()).ok()).collect()
    }

    /// Encode a public-channel text for `mode`.
    pub fn encode_text(&mut self, mode: ProtocolId, text: &str, now: u64, random: [u8; 32]) -> Result<Vec<u8>, String> {
        self.encode_text_to(mode, &IdentityRef::Broadcast(mode), text, now, random)
    }

    /// MeshCore DM with an explicit attempt counter; returns the frame and
    /// the ACK code the recipient will answer with.
    pub fn encode_meshcore_dm(&mut self, to: &IdentityRef, text: &str, timestamp: u32, attempt: u8, now: u64, random: [u8; 32]) -> Result<(Vec<u8>, Option<[u8; 4]>), String> {
        let mode = ProtocolId::MeshCore;
        self.ctx.now_ms = now;
        self.ctx.unix_time_s = self.unix_time(now);
        self.ctx.random = random;
        self.ctx.profile = self.profile(mode);
        self.select_identity(mode);
        let adapter = self.detector.adapter(mode).ok_or_else(|| String::from("no adapter"))?;
        let src = self.ctx.local.as_ref().map(|l| l.id.clone()).unwrap_or(IdentityRef::Broadcast(mode));
        let mut m = UnifiedMessage::text(src, to.clone(), mode, text);
        m.channel = None;
        m.wants_ack = true;
        m.timestamp = Some(timestamp);
        m.set_meta(meshcore::meta::ATTEMPT, alloc::format!("{}", attempt));
        let f = adapter.encode(&m, &self.ctx).map(|f| f.bytes).map_err(|e| alloc::format!("{}", e))?;
        self.remember_sent(mode, &f, now);
        let code = meshcore::expected_text_ack(timestamp, attempt, text, &self.meshcore_public_key());
        Ok((f, code))
    }

    /// Current wall clock (unix seconds) as used for MeshCore timestamps.
    pub fn now_unix(&self, now: u64) -> u32 {
        self.unix_time(now)
    }

    /// ACK code in a received MeshCore frame (plain ACK or PATH+ACK to us).
    pub fn meshcore_ack_in(&mut self, frame: &[u8]) -> Option<[u8; 4]> {
        self.select_identity(ProtocolId::MeshCore);
        meshcore::ack_in_frame(frame, &self.ctx)
    }

    /// Encode a text for `mode` to `to`: the primary channel (Meshtastic) /
    /// first configured channel (MeshCore) when `to` is a broadcast, otherwise a direct message
    /// (Meshtastic: unicast with want_ack; MeshCore: TXT_MSG to the peer key).
    pub fn encode_text_to(&mut self, mode: ProtocolId, to: &IdentityRef, text: &str, now: u64, random: [u8; 32]) -> Result<Vec<u8>, String> {
        self.ctx.now_ms = now;
        self.ctx.unix_time_s = self.unix_time(now);
        self.ctx.random = random;
        self.ctx.profile = self.profile(mode);
        self.select_identity(mode);
        let adapter = self.detector.adapter(mode).ok_or_else(|| String::from("no adapter"))?;
        let src = self.ctx.local.as_ref().map(|l| l.id.clone()).unwrap_or(IdentityRef::Broadcast(mode));
        let direct = !to.is_broadcast();
        let mut m = UnifiedMessage::text(src, if direct { to.clone() } else { IdentityRef::Broadcast(mode) }, mode, text);
        m.channel = match (mode, direct) {
            // MeshCore DMs are encrypted with the peer's key, not a channel.
            (ProtocolId::MeshCore, true) => None,
            (ProtocolId::MeshCore, false) => Some(String::from(self.mc_default_channel().ok_or_else(|| String::from("no MeshCore channel configured"))?)),
            // Meshtastic DMs without PKI use the primary channel key.
            _ => Some(self.mt_channel.clone()),
        };
        m.wants_ack = direct;
        if mode == ProtocolId::Meshtastic {
            m.set_meta("hop_limit", alloc::format!("{}", self.mt_hop_limit()));
        }
        // MeshCore finds its channel by name: hide the Meshtastic primary
        // channel meanwhile (it may carry the same name).
        let hidden = if mode == ProtocolId::MeshCore && !self.ctx.channels.is_empty() { Some(self.ctx.channels.remove(0)) } else { None };
        let r = adapter.encode(&m, &self.ctx).map(|f| f.bytes).map_err(|e| alloc::format!("{}", e));
        if let Some(h) = hidden {
            self.ctx.channels.insert(0, h);
        }
        let f = r?;
        self.remember_sent(mode, &f, now);
        Ok(f)
    }

    /// Periodic frames for `mode` that are due now (Meshtastic NodeInfo,
    /// MeshCore flood advert); empty when nothing is due.
    pub fn periodic(&mut self, mode: ProtocolId, now: u64, random: [u8; 32]) -> Vec<Vec<u8>> {
        let i = Self::announce_index(mode);
        if now < self.next_announce[i] {
            return Vec::new();
        }
        self.announce(mode, now, random)
    }

    /// Build our announcement for `mode` now (NodeInfo / advert) and restart
    /// its periodic schedule.
    pub fn announce(&mut self, mode: ProtocolId, now: u64, random: [u8; 32]) -> Vec<Vec<u8>> {
        let i = Self::announce_index(mode);
        self.next_announce[i] = now + if i == 0 { MT_NODEINFO_INTERVAL_MS } else { MC_ADVERT_INTERVAL_MS };
        self.ctx.now_ms = now;
        self.ctx.unix_time_s = self.unix_time(now);
        self.ctx.random = random;
        self.ctx.profile = self.profile(mode);
        self.select_identity(mode);
        let frame = match mode {
            ProtocolId::MeshCore => {
                let ts = self.ctx.unix_time_s.max(self.last_advert_ts.saturating_add(1));
                let mut a = meshcore::MeshCoreAdapter::new();
                a.node_type = self.radio.meshcore.role;
                // Location in the advert only when the owner shares it.
                if self.pos_cfg.mc_share {
                    if let Some((lat, lon, _)) = self.my_pos {
                        a.location_e6 = Some((lat / 10, lon / 10));
                    }
                }
                let f = a.build_advert(&self.ctx, ts, None, false);
                match &f {
                    Ok(_) => self.last_advert_ts = ts,
                    Err(e) => esp_println::println!("[MeshCore] advert build failed: {}", e),
                }
                f.ok()
            }
            ProtocolId::Meshtastic => {
                let src = self.meshtastic_id.id.clone();
                let mut m = UnifiedMessage::text(src, IdentityRef::Broadcast(mode), mode, "");
                m.content_type = everymesh_protocols::model::ContentType::NodeInfo;
                m.payload = Vec::new();
                m.channel = Some(self.mt_channel.clone());
                m.set_meta("hop_limit", alloc::format!("{}", self.mt_hop_limit()));
                self.detector.adapter(mode).and_then(|a| a.encode(&m, &self.ctx).ok())
            }
            _ => None,
        };
        let mut frames: Vec<Vec<u8>> = frame.map(|f| alloc::vec![f.bytes]).unwrap_or_default();
        // The repeater "second device" adverts too (own key, ADV_TYPE_REPEATER).
        if mode == ProtocolId::MeshCore {
            if let Some(rid) = self.mc_repeater_id.clone() {
                let saved = self.ctx.local.replace(rid);
                let mut a = meshcore::MeshCoreAdapter::new();
                a.node_type = meshcore::identity::node_type::REPEATER;
                if self.pos_cfg.mc_share {
                    if let Some((lat, lon, _)) = self.my_pos {
                        a.location_e6 = Some((lat / 10, lon / 10));
                    }
                }
                match a.build_advert(&self.ctx, self.last_advert_ts, None, false) {
                    Ok(f) => frames.push(f.bytes),
                    Err(e) => esp_println::println!("[MeshCore] repeater advert build failed: {}", e),
                }
                self.ctx.local = saved;
            }
        }
        for f in frames.iter() {
            self.remember_sent(mode, f, now);
        }
        frames
    }

    fn announce_index(mode: ProtocolId) -> usize {
        match mode {
            ProtocolId::MeshCore => 1,
            _ => 0,
        }
    }
}

/// 64 hex chars -> 32 bytes.
fn parse_hex32(s: &str) -> Option<[u8; 32]> {
    let b = s.as_bytes();
    if b.len() != 64 {
        return None;
    }
    let mut out = [0u8; 32];
    for i in 0..32 {
        let hi = (b[2 * i] as char).to_digit(16)?;
        let lo = (b[2 * i + 1] as char).to_digit(16)?;
        out[i] = (hi * 16 + lo) as u8;
    }
    Some(out)
}
