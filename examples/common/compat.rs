//! On-device compatibility mode: tune the radio to a foreign profile and run
//! the adapter layer on received frames; transmit foreign frames.

use alloc::string::String;
use alloc::vec::Vec;

use meshstar_core::radio::{LoRaProfile, RxMeta};
use meshstar_protocols::adapter::ProtocolContext;
use meshstar_protocols::detector::Detector;
use meshstar_protocols::model::{IdentityRef, ProtocolId, UnifiedMessage};
use meshstar_protocols::{meshcore, meshtastic};

pub struct Compat {
    pub mode: Option<ProtocolId>,
    pub detector: Detector,
    pub ctx: ProtocolContext,
    pub seen: u32,
    /// (unix seconds, uptime ms) when the app last set the time.
    time_base: Option<(u32, u64)>,
    meshcore_id: meshstar_protocols::adapter::LocalProtocolIdentity,
    meshtastic_id: meshstar_protocols::adapter::LocalProtocolIdentity,
    /// When the next periodic MeshCore advert / Meshtastic NodeInfo is due
    /// (uptime ms; index 0 Meshtastic, 1 MeshCore).
    next_announce: [u64; 2],
    /// MeshCore replay rule: every advert carries a strictly greater timestamp.
    last_advert_ts: u32,
}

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
        let mut ctx = ProtocolContext::new(0, 1_700_000_000, LoRaProfile::MESHSTAR_EU868);
        ctx.channels.push(meshcore::public_channel());
        ctx.channels.push(meshtastic::default_channel_key());
        let meshcore_id = meshcore::local_identity_from_seed(seed, name);
        // Meshtastic node number: low 32 bits of the seed-derived address.
        let addr = meshstar_core::identity::Identity::from_seed(seed).address();
        let num = u32::from_be_bytes([addr.0[4], addr.0[5], addr.0[6], addr.0[7]]);
        let meshtastic_id = meshstar_protocols::adapter::LocalProtocolIdentity { protocol: ProtocolId::Meshtastic, id: IdentityRef::Meshtastic(num), display_name: String::from(name), short_name: name.chars().take(4).collect(), secret: Vec::new() };
        ctx.local = Some(meshcore_id.clone());
        Self { mode: None, detector: Detector::with_all(None, None), ctx, seen: 0, time_base: None, meshcore_id, meshtastic_id, next_announce: [MT_NODEINFO_FIRST_MS, MC_ADVERT_FIRST_MS], last_advert_ts: 0 }
    }

    /// Our MeshCore public key (Ed25519, derived from the identity seed).
    pub fn meshcore_public_key(&self) -> [u8; 32] {
        match &self.meshcore_id.id {
            IdentityRef::MeshCore(meshstar_protocols::model::MeshCoreId::PublicKey(k)) => *k,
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
    pub fn home_profile(mode: Option<ProtocolId>) -> LoRaProfile {
        Self::profile(mode.unwrap_or(ProtocolId::Meshtastic))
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

    /// Profile to tune the radio to for `mode`.
    ///
    /// Regional build:
    /// - Meshtastic: RU region, LongFast (BW 250 kHz, SF11, CR 4/5), slot 2 -> 869.075 MHz
    ///   (t.me/meshtastic_m).
    /// - MeshCore: 869.618 MHz, BW 62.5 kHz, SF8, CR 4/6 (map.meshcore.io, local repeaters).
    pub fn profile(mode: ProtocolId) -> LoRaProfile {
        match mode {
            ProtocolId::MeshCore => {
                let mut p = meshcore::profiles::eu_uk_sf8();
                p.frequency_hz = 869_618_000;
                p.bandwidth_hz = 62_500;
                p.spreading_factor = 8;
                p.coding_rate = 6;
                p.tx_power_dbm = 20;
                p
            }
            ProtocolId::Meshtastic => {
                let mut p = meshtastic::profiles::preset("LongFast", meshstar_protocols::profiles::Region::Eu868).unwrap_or(LoRaProfile::MESHSTAR_EU868);
                p.frequency_hz = 869_075_000;
                p.tx_power_dbm = 20;
                p
            }
            _ => LoRaProfile::MESHSTAR_EU868,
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

    /// Encode a public-channel text for `mode`.
    pub fn encode_text(&mut self, mode: ProtocolId, text: &str, now: u64, random: [u8; 32]) -> Result<Vec<u8>, String> {
        self.ctx.now_ms = now;
        self.ctx.unix_time_s = self.unix_time(now);
        self.ctx.random = random;
        self.ctx.profile = Self::profile(mode);
        self.select_identity(mode);
        let adapter = self.detector.adapter(mode).ok_or_else(|| String::from("no adapter"))?;
        let src = self.ctx.local.as_ref().map(|l| l.id.clone()).unwrap_or(IdentityRef::Broadcast(mode));
        let mut m = UnifiedMessage::text(src, IdentityRef::Broadcast(mode), mode, text);
        m.channel = Some(match mode {
            ProtocolId::MeshCore => "Public".into(),
            _ => "LongFast".into(),
        });
        adapter.encode(&m, &self.ctx).map(|f| f.bytes).map_err(|e| alloc::format!("{}", e))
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
        self.ctx.profile = Self::profile(mode);
        self.select_identity(mode);
        let frame = match mode {
            ProtocolId::MeshCore => {
                let ts = self.ctx.unix_time_s.max(self.last_advert_ts.saturating_add(1));
                let f = meshcore::MeshCoreAdapter::new().build_advert(&self.ctx, ts, None, false);
                if f.is_ok() {
                    self.last_advert_ts = ts;
                }
                f.ok()
            }
            ProtocolId::Meshtastic => {
                let src = self.meshtastic_id.id.clone();
                let mut m = UnifiedMessage::text(src, IdentityRef::Broadcast(mode), mode, "");
                m.content_type = meshstar_protocols::model::ContentType::NodeInfo;
                m.payload = Vec::new();
                self.detector.adapter(mode).and_then(|a| a.encode(&m, &self.ctx).ok())
            }
            _ => None,
        };
        frame.map(|f| alloc::vec![f.bytes]).unwrap_or_default()
    }

    fn announce_index(mode: ProtocolId) -> usize {
        match mode {
            ProtocolId::MeshCore => 1,
            _ => 0,
        }
    }
}
