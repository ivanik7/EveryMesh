//! The platform-independent node: Meshtastic + MeshCore on one SX126x
//! (scan / time-sharing, repeater, transmit queue, duty cycle), the
//! companion app link, the serial console commands, the OLED UI, settings
//! persistence. A board brings the hardware through `Platform` (time,
//! delays, RNG, storage, companion link, console, button, LED, battery,
//! power) plus the SX126x driver and the SSD1306 display, then calls
//! `Runtime::poll` in its main loop. See docs/PORTING.md.
//!
//! Common code prints through the crate-level `println!` macro, which every
//! binary defines before its `mod` items (e.g. mapped to `esp_println`).

use alloc::vec::Vec;

use embedded_hal::delay::DelayNs;
use embedded_hal::digital::{InputPin, OutputPin};
use embedded_hal::i2c::I2c;
use embedded_hal::spi::SpiDevice;
use embedded_storage::Storage;
use everymesh_companion::{Mode, Settings};
use everymesh_core::identity::Identity;
use everymesh_core::node::{Node, NodeConfig, NodeEvent};
use everymesh_core::platform::rng_from_seed;
use everymesh_core::radio::{LoRaProfile, Radio, RadioStats};
use everymesh_radio_sx126x::Sx126x;
use rand_core::RngCore;

use crate::storage::{self, StorageMap};
use crate::{companion, compat, console, ui};

// ------------------------------------------------------------ platform

/// Outcome of one `CompanionLink::poll`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LinkEvent {
    /// Serviced; the chunk (if any) went out.
    Ok,
    /// The client went away (the runtime drops what it had queued for it).
    Disconnected,
    /// Transient error; the chunk (if any) was not sent and is retried.
    Error,
}

/// The companion app transport (BLE GATT on the ESP32: one write
/// characteristic in, one notify characteristic out). Bytes are a stream:
/// the companion protocol's framer (everymesh-companion) splits frames.
pub trait CompanionLink {
    /// Append the bytes the app wrote since the last call to `buf`;
    /// returns how many.
    fn take_rx(&mut self, buf: &mut Vec<u8>) -> usize;
    /// A client is connected and subscribed to notifications. While it is
    /// not, outgoing bytes are discarded.
    fn connected(&mut self) -> bool;
    /// Largest `chunk` the link accepts in one `poll` (BLE: 20 bytes, the
    /// default ATT MTU; the server truncates to the negotiated MTU, which
    /// bleps does not expose).
    fn max_notify(&self) -> usize {
        20
    }
    /// One pass of the link, called once per runtime iteration: send `chunk`
    /// as one notification (if any) and service the connection.
    fn poll(&mut self, chunk: Option<&[u8]>) -> LinkEvent;
}

/// No companion link (boot, or a board without one).
pub struct NoLink;

impl CompanionLink for NoLink {
    fn take_rx(&mut self, _buf: &mut Vec<u8>) -> usize {
        0
    }
    fn connected(&mut self) -> bool {
        false
    }
    fn poll(&mut self, _chunk: Option<&[u8]>) -> LinkEvent {
        LinkEvent::Ok
    }
}

/// What the (optional) Wi-Fi / HTTP API needs to run companion requests
/// through the same dispatch as the app link. Actions and sends it collects
/// are handled with the app's ones in the same iteration.
pub struct WifiCtx<'a> {
    pub companion: &'a mut companion::Companion,
    pub node: &'a mut Node,
    pub model: &'a ui::UiModel,
    pub stats: &'a RadioStats,
    pub uptime_s: u64,
    pub actions: &'a mut Vec<companion::CompanionAction>,
    pub sends: &'a mut Vec<companion::ForeignSend>,
}

/// Everything board-specific the runtime uses (besides the SX126x driver and
/// the SSD1306, which it owns). All methods are called from `Runtime::poll`.
pub trait Platform {
    /// Byte-addressed persistent storage, read-modify-write (a write must
    /// keep the rest of its sector).
    type Storage: Storage<Error: core::fmt::Debug>;
    type Link: CompanionLink;

    /// Monotonic milliseconds since boot.
    fn now_ms(&self) -> u64;
    /// Busy-wait (short: a few ms in the radio paths, up to 1.5 s at power-off).
    fn delay_ms(&mut self, ms: u32);
    /// Hardware randomness (identity seed on first boot, RNG seed).
    fn fill_random(&mut self, buf: &mut [u8]);
    fn storage(&mut self) -> &mut Self::Storage;
    fn link(&mut self) -> &mut Self::Link;

    /// Console input: copy the bytes received so far into `buf`, without
    /// waiting; returns how many.
    fn console_read(&mut self, buf: &mut [u8]) -> usize;
    /// Console output of the shared console commands (`console.rs`). Other
    /// output goes through `println!`.
    fn console_write(&mut self, s: &str);

    /// The user button is held down.
    fn button_pressed(&mut self) -> bool;
    /// One battery measurement in mV (at the battery, divider applied),
    /// taken every 5 s; the runtime smooths it. None: no reading.
    fn battery_sample_mv(&mut self) -> Option<f32> {
        None
    }
    /// Status LED.
    fn set_led(&mut self, _on: bool) {}
    /// Switched peripheral power (Heltec Vext: OLED + antenna boost).
    fn set_vext(&mut self, _on: bool) {}
    /// Power off (deep sleep until the button wakes the board). The runtime
    /// has saved state, blanked the display, slept the radio, switched Vext
    /// off and waited for the button to be released.
    fn power_off(&mut self) -> !;
    /// Restart the MCU.
    fn reboot(&mut self);

    /// Optional Wi-Fi + HTTP API, polled once per iteration (non-blocking).
    /// Also owns SET_WIFI (`ctx.companion.pending_wifi`) and GET_WIFI
    /// (`ctx.companion.wifi`).
    fn wifi_poll(&mut self, _now: u64, _ctx: WifiCtx<'_>) {}
    /// The `wifi [ssid password | off]` console command (`arg` after "wifi").
    fn wifi_console(&mut self, _arg: &str) {
        println!("wifi: not available");
    }
}

// ------------------------------------------------------------ helpers

/// Start a Meshtastic traceroute (frame to transmit, request packet id).
fn start_meshtastic_trace(compat: &mut compat::Compat, to: u32, now: u64, r: [u8; 32]) -> Option<(Vec<u8>, u32)> {
    compat.meshtastic_traceroute(to, now, r)
}

/// Push repeater settings into the radio layer.
fn apply_repeat(compat: &mut compat::Compat, c: &everymesh_companion::RepeatConfig) {
    compat.set_repeat(everymesh_protocols::model::ProtocolId::Meshtastic, c.meshtastic);
    compat.set_repeat(everymesh_protocols::model::ProtocolId::MeshCore, c.meshcore);
    compat.set_mc_delay_factors(c.mc_tx_delay_x100, c.mc_direct_tx_delay_x100);
    compat.set_mt_delay_factor(c.mt_delay_x100);
}

/// MeshCore lock-on after a CAD hit: a preamble within ~8 symbols, a header
/// within the preamble + 12 symbols, the frame within its airtime.
fn mc_lock_timings(p: &LoRaProfile) -> (u64, u64, u64) {
    let head = 8 * p.symbol_time_us() as u64 / 1000 + 10;
    let header_by = (p.preamble_symbols as u64 + 12) * p.symbol_time_us() as u64 / 1000 + 30;
    (head, header_by, p.airtime_ms(255) as u64 + 100)
}

/// Name the networks screen after the configured channels.
fn ui_net_names(model: &mut ui::UiModel, compat: &compat::Compat) {
    for n in model.nets.iter_mut() {
        match n.proto {
            ui::Proto::Meshtastic => n.name = ui::fit(compat.mt_channel_name(), 12),
            ui::Proto::MeshCore => n.name = ui::fit(compat.mc_default_channel().unwrap_or("MeshCore"), 12),
            _ => {}
        }
    }
}

/// One line per network for the `radio` console command.
fn print_radio(compat: &compat::Compat) {
    let c = compat.radio();
    let m = &c.meshtastic;
    let region = everymesh_protocols::meshtastic::profiles::region_by_code(m.region).map(|r| r.name).unwrap_or("?");
    println!(
        "radio mt: region {} ({}) {} bw {} sf {} cr {} slot {} override {} kHz power {} hop {} channel \"{}\" psk {} B mqtt {} -> {} kHz bw {} sf {} cr {} | {}",
        region, m.region, if m.use_preset { everymesh_protocols::meshtastic::profiles::preset_display_name(m.preset, true) } else { "custom" }, m.bandwidth_hz, m.spreading_factor, m.coding_rate, m.channel_num, m.override_freq_khz, m.tx_power_dbm, m.hop_limit, compat.mt_channel_name(), m.psk.len(), m.ok_to_mqtt,
        c.mt_effective_freq_khz, c.mt_effective_bandwidth_hz, c.mt_effective_sf, c.mt_effective_cr, compat.profile(everymesh_protocols::model::ProtocolId::Meshtastic)
    );
    let mc = &c.meshcore;
    let names: Vec<&str> = mc.channels.iter().map(|ch| ch.name.as_str()).collect();
    println!("radio mc: {} kHz bw {} sf {} cr {} power {} role {} channels {:?} | duty cap {} %", mc.freq_khz, mc.bandwidth_hz, mc.spreading_factor, mc.coding_rate, mc.tx_power_dbm, mc.role, names, compat.duty_percent());
    if mc.repeater {
        let pk: alloc::string::String = mc.repeater_public_key.iter().take(4).map(|b| alloc::format!("{:02x}", b)).collect();
        println!("radio mc repeater: \"{}\" id {:?} key {}..", mc.repeater_name, mc.repeater_id, pk);
    }
}

/// `radio mt|mc <key> <value>` / `radio reset`: the changed settings, or a usage error.
fn radio_console(compat: &compat::Compat, args: &str) -> Result<everymesh_companion::RadioConfig, alloc::string::String> {
    let mut c = compat.radio();
    let mut it = args.split_whitespace();
    let net = it.next().unwrap_or("");
    if net == "reset" {
        return Ok(compat::default_radio());
    }
    let (key, val) = (it.next().unwrap_or(""), it.next().unwrap_or(""));
    let khz = |v: &str| v.parse::<f64>().ok().filter(|f| *f > 0.0).map(|f| (f * 1000.0 + 0.5) as u32);
    let num = |v: &str| v.parse::<i32>().ok();
    let bad = || alloc::string::String::from("usage: radio | radio reset | radio mt freq|region|preset|slot|power|hop|channel|mqtt <v> | radio mc freq|bw|sf|cr|power|role|repeater|rname|rid <v> (freq MHz, bw kHz; mt freq 0 = computed, channel - = preset name)");
    match (net, key) {
        ("mt", "freq") => c.meshtastic.override_freq_khz = if val == "0" { 0 } else { khz(val).ok_or_else(bad)? },
        ("mt", "region") => c.meshtastic.region = num(val).map(|n| n as u8).or_else(|| everymesh_protocols::meshtastic::profiles::region_by_name(val).map(|r| r.code)).ok_or_else(bad)?,
        ("mt", "preset") => {
            c.meshtastic.preset = num(val).map(|n| n as u8).or_else(|| everymesh_protocols::meshtastic::profiles::preset_params(val).map(|p| p.value)).ok_or_else(bad)?;
            c.meshtastic.use_preset = true;
            c.meshtastic.coding_rate = 0;
        }
        ("mt", "slot") => c.meshtastic.channel_num = num(val).ok_or_else(bad)? as u16,
        ("mt", "power") => c.meshtastic.tx_power_dbm = num(val).ok_or_else(bad)? as i8,
        ("mt", "hop") => c.meshtastic.hop_limit = num(val).ok_or_else(bad)? as u8,
        ("mt", "channel") => c.meshtastic.channel_name = alloc::string::String::from(if val == "-" { "" } else { val }),
        ("mt", "mqtt") => c.meshtastic.ok_to_mqtt = matches!(val, "on" | "1"),
        ("mc", "role") => c.meshcore.role = num(val).ok_or_else(bad)? as u8,
        ("mc", "repeater") => c.meshcore.repeater = matches!(val, "on" | "1"),
        ("mc", "rname") => c.meshcore.repeater_name = alloc::string::String::from(val),
        ("mc", "rid") => c.meshcore.repeater_id = if val == "auto" { None } else { Some(u8::from_str_radix(val, 16).map_err(|_| bad())?) },
        ("mc", "freq") => c.meshcore.freq_khz = khz(val).ok_or_else(bad)?,
        ("mc", "bw") => c.meshcore.bandwidth_hz = khz(val).ok_or_else(bad)?,
        ("mc", "sf") => c.meshcore.spreading_factor = num(val).ok_or_else(bad)? as u8,
        ("mc", "cr") => c.meshcore.coding_rate = num(val).ok_or_else(bad)? as u8,
        ("mc", "power") => c.meshcore.tx_power_dbm = num(val).ok_or_else(bad)? as i8,
        _ => return Err(bad()),
    }
    compat::validate_radio(&c)?;
    Ok(c)
}

/// Wake the screen for `WAKE_ON_MESSAGE_MS` when a text arrives while it is off.
const WAKE_ON_MESSAGE: bool = true;
const WAKE_ON_MESSAGE_MS: u64 = 10_000;

/// Airtime used in the last hour, in one-minute buckets (both networks
/// usually share one sub-band, so they share one budget).
struct Duty {
    minutes: [u32; 60],
    last_min: u64,
}

/// Duty-cycle budget per rolling hour: 10 % in all (or the Meshtastic
/// region's limit when stricter, `Compat::duty_percent`); relays may use
/// 80 % of it so our own traffic and ACKs always have room.
fn duty_caps_ms(percent: u8) -> (u32, u32) {
    let cap = 36_000 * percent as u32;
    (cap, cap / 10 * 8)
}

impl Duty {
    fn roll(&mut self, now: u64) {
        let m = now / 60_000;
        if m != self.last_min {
            for i in 1..=(m - self.last_min).min(60) {
                self.minutes[((self.last_min + i) % 60) as usize] = 0;
            }
            self.last_min = m;
        }
    }
    fn add(&mut self, now: u64, ms: u32) {
        self.roll(now);
        self.minutes[((now / 60_000) % 60) as usize] += ms;
    }
    fn used(&mut self, now: u64) -> u32 {
        self.roll(now);
        self.minutes.iter().sum()
    }
}

/// A frame waiting for the radio.
/// A Meshtastic direct message of ours waiting for its ACK (stock
/// ReliableRouter: up to 3 transmissions of the same packet).
struct PendingDm {
    id: u32,
    to: u32,
    frame: Vec<u8>,
    handle: Option<u32>,
    sends: u8,
    retry_at: u64,
}
const DM_RETRY_MS: u64 = 6_000;

/// A MeshCore direct message of ours waiting for its ACK (stock companion:
/// resent with attempt+1, new ACK code, up to 3 sends).
struct PendingMcDm {
    to: everymesh_protocols::model::IdentityRef,
    text: alloc::string::String,
    ts: u32,
    attempt: u8,
    code: [u8; 4],
    frame: Vec<u8>,
    handle: Option<u32>,
    retry_at: u64,
}
const MC_DM_RETRY_MS: u64 = 8_000;

/// A trace we started (Meshtastic traceroute / MeshCore TRACE).
struct PendingTrace {
    proto: everymesh_protocols::model::ProtocolId,
    key: u32,
    target: everymesh_companion::NodeId,
    started: u64,
}
const TRACE_TIMEOUT_MS: u64 = 30_000;

fn ref_to_node_id(r: &everymesh_protocols::model::IdentityRef) -> everymesh_companion::NodeId {
    use everymesh_protocols::model::{IdentityRef, MeshCoreId};
    match r {
        IdentityRef::Meshtastic(n) => everymesh_companion::NodeId::Meshtastic(*n),
        IdentityRef::MeshCore(MeshCoreId::PublicKey(k)) => everymesh_companion::NodeId::MeshCore(k.to_vec()),
        IdentityRef::MeshCore(MeshCoreId::HashPrefix(h)) => everymesh_companion::NodeId::MeshCore(h.clone()),
        _ => everymesh_companion::NodeId::Broadcast(everymesh_companion::Proto::Unknown),
    }
}
const DM_MAX_SENDS: u8 = 3;

struct TxItem {
    proto: everymesh_protocols::model::ProtocolId,
    frame: Vec<u8>,
    due: u64,
    /// A relay for somebody else (lowest priority, droppable).
    relay: bool,
    /// Meshtastic `(from, id)` of a relay (cancelled when somebody else
    /// rebroadcasts first).
    key: Option<(u32, u32)>,
    /// Companion handle to report the send to.
    handle: Option<u32>,
    what: &'static str,
}

/// Pending transmissions in all (relays beyond this are dropped).
const TXQ_MAX: usize = 16;

/// Persist learned peer keys at most this often (flash wear).
const PEERS_SAVE_MIN_INTERVAL_MS: u64 = 60_000;

/// How long a frame on `p` may keep the receiver: from a preamble until
/// its header is due, from a header until the longest frame ends.
fn rx_limits(p: &LoRaProfile) -> (u64, u64) {
    let header_by = (p.preamble_symbols as u64 + 12) * p.symbol_time_us() as u64 / 1000 + 20;
    (header_by, p.airtime_ms(255) as u64 + 100)
}

fn profile_for(st: &Settings) -> LoRaProfile {
    let mut p = match st.profile {
        1 => LoRaProfile::EVERYMESH_EU868_LONG,
        2 => LoRaProfile::EVERYMESH_EU868_FAST,
        3 => LoRaProfile::EVERYMESH_US915,
        _ => LoRaProfile::EVERYMESH_EU868,
    };
    p.tx_power_dbm = st.tx_power_dbm.clamp(-9, 22);
    p
}

/// The single network of a mode, or None for scan (and the retired native mode).
fn mode_proto(m: Mode) -> Option<everymesh_protocols::model::ProtocolId> {
    match m {
        Mode::MeshCore => Some(everymesh_protocols::model::ProtocolId::MeshCore),
        Mode::Meshtastic => Some(everymesh_protocols::model::ProtocolId::Meshtastic),
        Mode::Native | Mode::Scan => None,
    }
}

/// Transmit `frame` on `profile` with listen-before-talk, then go back to
/// receive on `home`.
fn transmit_on<SPI, NSS, RST, BUSY, DIO1, D, P>(radio: &mut Sx126x<SPI, NSS, RST, BUSY, DIO1, D>, profile: &LoRaProfile, home: &LoRaProfile, frame: &[u8], p: &mut P, rng: &mut impl RngCore) -> Result<(), everymesh_core::radio::RadioError>
where
    SPI: SpiDevice,
    NSS: OutputPin,
    RST: OutputPin,
    BUSY: InputPin,
    DIO1: InputPin,
    D: DelayNs,
    P: Platform,
{
    let same = profile == home;
    let res = (if same { Ok(()) } else { radio.configure(profile) }).and_then(|_| {
        radio.start_receive()?;
        let mut tries = 0;
        while tries < 8 && radio.channel_busy().unwrap_or(false) {
            p.delay_ms(5 + (rng.next_u32() % 25));
            tries += 1;
        }
        radio.transmit(frame)
    });
    // Same profile: resume RX like RadioLib (no reconfigure); else retune home.
    let back = if same { radio.resume_rx() } else { radio.configure(home).and_then(|_| radio.start_receive()) };
    if let Err(e) = back {
        log::warn!("radio back home: {:?}", e);
    }
    res
}

/// `core::fmt::Write` into the platform console.
struct ConsoleOut<'a, P: Platform>(&'a mut P);

impl<P: Platform> core::fmt::Write for ConsoleOut<'_, P> {
    fn write_str(&mut self, s: &str) -> core::fmt::Result {
        self.0.console_write(s);
        Ok(())
    }
}

// ------------------------------------------------------------ scan tuning

// Scan: EveryMesh is off the air; the radio time-shares Meshtastic and
// MeshCore (on their configured channels, which should not overlap).
//
// The receiver parks in continuous RX on Meshtastic (e.g. LongFast). Its
// 16-symbol preamble at SF11/250 kHz (131 ms) cannot be caught reliably
// by a CAD probe, but a parked receiver catches every frame. Every
// MT_LISTEN_MS of Meshtastic listening it makes one 4-symbol CAD probe on
// MeshCore (SF8/62.5 kHz: ~16 ms of CAD, ~20 ms off Meshtastic in all).
// A MeshCore preamble is 32 symbols (131 ms), so the probes, at most
// ~70-80 ms apart, always land inside one with enough of it left to
// lock on. On a hit the receiver stays on MeshCore for that frame (or
// gives up quickly when no preamble/header follows), then goes back.
//
// MT_LISTEN_MS is also what protects Meshtastic: the modem reports a
// preamble ~4.5 symbols (37 ms) after it starts listening, so a
// Meshtastic preamble that begins just before a probe is detected within
// MT_LISTEN_MS after the return, and from then on no probe interrupts the
// frame (preamble seen or header valid = busy until the frame ends).
const MT_LISTEN_MS: u64 = 50;
const VEXT_OFF_DURING_TX: bool = false;
const SLEEP_AFTER_CAD: bool = false;
// RSSI on the home (Meshtastic) channel above which no MeshCore probe is
// made: only a very strong, nearby Meshtastic transmission (whose
// adjacent-channel energy would trip the MeshCore CAD). At -90 dBm the
// ambient noise near a PC already crossed it and MeshCore was never
// probed (no MeshCore reception in scan).
const SCAN_HOME_BUSY_DBM: i16 = -50;
// Periodic AGC reset while idle (Meshtastic does it too).
const AGC_RESET_INTERVAL_MS: u64 = 60_000;
const MC_CAD_SYMBOLS: u8 = 4;
// Power off by holding the button this long (Meshtastic: a few seconds).
const POWER_OFF_HOLD_MS: u64 = 5_000;

// ------------------------------------------------------------ runtime

/// The node: all state of the main loop. `I` is the SSD1306's I2C bus.
pub struct Runtime<SPI, NSS, RST, BUSY, DIO1, D, I> {
    radio: Sx126x<SPI, NSS, RST, BUSY, DIO1, D>,
    oled: ui::Ssd1306<I>,
    have_oled: bool,
    map: StorageMap,
    node: Node,
    model: ui::UiModel,
    boot_info_shown: bool,
    ui: ui::Ui,
    btn: ui::Button,
    power_hold_since: u64,
    power_off_now: bool,
    led_until: u64,
    led_beat: u64,
    last_render: u64,
    boot_ms: u64,
    // Screen sleep: off after `screen_timeout_s` without a button press;
    // `msg_wake_until` is set while the screen is up only for a new message.
    msg_wake_until: Option<u64>,
    seen_total_msgs: u32,
    last_battery: u64,
    vbat_filtered: Option<f32>,
    battery_cal_permille: u16,
    console: console::Console,
    rx_buf: [u8; 255],
    cline: heapless::String<160>,
    lbt_rng: everymesh_core::platform::Rng,
    compat: compat::Compat,
    // Recomputed when the app changes the radio settings (SET_RADIO).
    mt_profile: LoRaProfile,
    mc_profile: LoRaProfile,
    mc_head_ms: u64,
    mc_header_by: u64,
    mc_frame_max: u64,
    foreign: [(everymesh_protocols::model::ProtocolId, LoRaProfile); 2],
    settings: Settings,
    scan: bool,
    /// The profile the receiver sits on (Meshtastic in scan).
    home: LoRaProfile,
    /// When the receiver last came back to the home profile.
    home_since: u64,
    /// Start of the frame being received on the home profile (0 = none).
    home_busy_since: u64,
    last_agc_reset: u64,
    rx_rearm_at: u64,
    rearms: u32,
    scan_skips: u32,
    probe_mode: u8,
    light_restore: bool,
    /// 0 = off (not needed with power-saving RX gain).
    rx_rearm_ms: u64,
    /// Locked on MeshCore after a CAD hit: (since, preamble seen).
    mc_lock: Option<(u64, bool)>,
    scan_probes: u32,
    scan_hits: u32,
    scan_frames: u32,
    // Announcements (NodeInfo / advert) are checked every few seconds; the
    // compat layer keeps their schedule. `announce_now` forces both.
    last_announce_check: u64,
    announce_now: bool,
    last_mt_peers_save: u64,
    last_peers_save: u64,
    // Repeater: per-network flags (persisted), one transmit queue shared by
    // relays, ACKs, announcements and our texts, and the duty budget.
    repeat_cfg: everymesh_companion::RepeatConfig,
    txq: Vec<TxItem>,
    pending_dms: Vec<PendingDm>,
    pending_mc: Vec<PendingMcDm>,
    pending_traces: Vec<PendingTrace>,
    /// Companion actions raised from the serial console (handled with the app ones).
    console_actions: Vec<companion::CompanionAction>,
    duty: Duty,
    tx_dropped: u32,
    tx_cancelled: u32,
    relays_sent: u32,
    companion: companion::Companion,
    /// Companion requests that arrived over HTTP, processed with the app ones.
    http_actions: Vec<companion::CompanionAction>,
    http_sends: Vec<companion::ForeignSend>,
    /// Bytes for the app not yet notified.
    tx_pending: Vec<u8>,
}

impl<SPI, NSS, RST, BUSY, DIO1, D, I> Runtime<SPI, NSS, RST, BUSY, DIO1, D, I>
where
    SPI: SpiDevice,
    NSS: OutputPin,
    RST: OutputPin,
    BUSY: InputPin,
    DIO1: InputPin,
    D: DelayNs,
    I: I2c,
{
    /// Boot: identity, settings, node, display, radio settings, scan setup.
    /// `radio` must be initialised (`init()`), the display powered and reset
    /// (not yet initialised: done here, headless when that fails).
    pub fn new<P: Platform>(p: &mut P, map: StorageMap, mut radio: Sx126x<SPI, NSS, RST, BUSY, DIO1, D>, mut oled: ui::Ssd1306<I>) -> Self {
        let seed = match storage::load_seed(p.storage(), &map) {
            Some(s) => s,
            None => {
                let mut s = [0u8; 32];
                p.fill_random(&mut s);
                storage::save_seed(p.storage(), &map, &s);
                s
            }
        };
        let identity = Identity::from_seed(&seed);
        let mut rng_seed = [0u8; 32];
        p.fill_random(&mut rng_seed);

        // Settings saved by the app (name, role, profile, power, mode, beacons).
        let settings = storage::load_settings(p.storage(), &map, &identity.address());
        // EveryMesh profile: only the (off-air) node's configuration uses it.
        let profile = profile_for(&settings);

        // Node.
        let mut cfg = match settings.role {
            1 => NodeConfig::leaf(settings.beacon_interval_s.max(30), 8_000),
            2 => NodeConfig::anchor(),
            _ => NodeConfig::default(),
        };
        cfg.profile = profile;
        cfg.neighbor.beacon_interval_ms = settings.beacon_interval_s as u64 * 1000;
        cfg.name = settings.name.clone();
        let node = Node::new(cfg, identity, rng_from_seed(rng_seed), p.now_ms());
        println!("EveryMesh {} role {} profile {}", node.address(), node.role().name(), profile);

        // OLED (SSD1306).
        let have_oled = match oled.init() {
            Ok(()) => {
                println!("oled: SSD1306 at 0x3C ready");
                true
            }
            Err(e) => {
                println!("oled: init failed ({:?}), running headless", e);
                false
            }
        };
        let mut model = ui::UiModel::new(&node.config().name, node.address(), node.role());
        if have_oled {
            ui::splash(&mut oled);
        }
        let boot_ms = p.now_ms();
        model.screen_timeout_s = storage::load_screen_timeout(p.storage(), &map);
        model.last_activity = boot_ms;

        let lbt_rng = rng_from_seed(rng_seed);
        let mut compat = compat::Compat::new(&seed, &node.config().name);
        // Radio settings of both networks (app-configurable; stock defaults).
        match storage::load_radio(p.storage(), &map) {
            Some(c) => compat.apply_radio(c),
            None => println!("radio: no saved settings, stock defaults"),
        }
        print_radio(&compat);
        ui_net_names(&mut model, &compat);

        let mt_profile = compat.profile(everymesh_protocols::model::ProtocolId::Meshtastic);
        let mc_profile = compat.profile(everymesh_protocols::model::ProtocolId::MeshCore);
        let (mc_head_ms, mc_header_by, mc_frame_max) = mc_lock_timings(&mc_profile);
        let foreign = [(everymesh_protocols::model::ProtocolId::Meshtastic, mt_profile), (everymesh_protocols::model::ProtocolId::MeshCore, mc_profile)];
        let mut settings = settings;
        if settings.mode == Mode::Native {
            settings.mode = Mode::Scan;
        }
        compat.mode = mode_proto(settings.mode);
        let scan = compat.mode.is_none();
        let home = compat.home_profile(compat.mode);
        if let Err(e) = radio.configure(&home).and_then(|_| radio.start_receive()) {
            println!("radio error {:?}", e);
        }
        println!("radio: {} ({})", if scan { "scan Meshtastic + MeshCore" } else { "single network" }, home);
        let peers = storage::load_peers(p.storage(), &map);
        for k in peers.iter() {
            compat.add_meshcore_peer(k);
        }
        compat.peers_dirty = false;
        println!("MeshCore: {} peer keys loaded", peers.len());
        let mt_peers = storage::load_mt_peers(p.storage(), &map);
        for (n, k) in mt_peers.iter() {
            compat.add_meshtastic_peer(*n, k);
        }
        compat.mt_peers_dirty = false;
        let mpk = compat.meshtastic_public_key();
        println!("Meshtastic: !{:08x}, PKI key {:02x}{:02x}{:02x}{:02x}.., {} peer keys loaded", compat.meshtastic_num(), mpk[0], mpk[1], mpk[2], mpk[3], mt_peers.len());
        let pos_cfg = storage::load_position_cfg(p.storage(), &map);
        compat.set_position_config(pos_cfg, 0);
        let repeat_cfg = storage::load_repeat(p.storage(), &map);
        apply_repeat(&mut compat, &repeat_cfg);

        // Companion app link (see docs/COMPANION_PROTOCOL.md).
        let mut companion = companion::Companion::new(concat!("v", env!("CARGO_PKG_VERSION")));
        companion.mode = settings.mode;
        companion.set_identities(&compat);
        companion.set_radio(&compat);

        let (battery_cal_permille, bat_display_mode) = storage::load_battery_cal(p.storage(), &map);
        model.battery_display_mode = bat_display_mode;
        Self {
            radio,
            oled,
            have_oled,
            map,
            node,
            model,
            boot_info_shown: false,
            ui: ui::Ui::new(),
            btn: ui::Button::new(),
            power_hold_since: 0,
            power_off_now: false,
            led_until: 0,
            led_beat: 0,
            last_render: 0,
            boot_ms,
            msg_wake_until: None,
            seen_total_msgs: 0,
            last_battery: 0,
            vbat_filtered: None,
            battery_cal_permille,
            console: console::Console::new(),
            rx_buf: [0u8; 255],
            cline: heapless::String::new(),
            lbt_rng,
            compat,
            mt_profile,
            mc_profile,
            mc_head_ms,
            mc_header_by,
            mc_frame_max,
            foreign,
            settings,
            scan,
            home,
            home_since: 0,
            home_busy_since: 0,
            last_agc_reset: 0,
            rx_rearm_at: 0,
            rearms: 0,
            scan_skips: 0,
            probe_mode: 0,
            light_restore: true,
            rx_rearm_ms: 0,
            mc_lock: None,
            scan_probes: 0,
            scan_hits: 0,
            scan_frames: 0,
            last_announce_check: 0,
            announce_now: false,
            last_mt_peers_save: 0,
            last_peers_save: 0,
            repeat_cfg,
            txq: Vec::new(),
            pending_dms: Vec::new(),
            pending_mc: Vec::new(),
            pending_traces: Vec::new(),
            console_actions: Vec::new(),
            duty: Duty { minutes: [0; 60], last_min: 0 },
            tx_dropped: 0,
            tx_cancelled: 0,
            relays_sent: 0,
            companion,
            http_actions: Vec::new(),
            http_sends: Vec::new(),
            tx_pending: Vec::new(),
        }
    }

    /// BLE advertising name: prefix + the short id's hex digits.
    pub fn adv_name(&self) -> alloc::string::String {
        alloc::format!("{}{}", everymesh_companion::ADV_NAME_PREFIX, &self.model.short_id[5..])
    }

    /// One iteration of the main loop. Never blocks for long: short waits
    /// inside (listen-before-talk, TX done, a 16 ms probe, a 5 ms idle nap
    /// when nothing is due and not scanning) stay as they were in the
    /// blocking firmware.
    pub fn poll<P: Platform>(&mut self, p: &mut P) {
        let now = p.now_ms();
        // Radio receive, on whatever profile is tuned: every frame goes
        // through the compat layer (Meshtastic / MeshCore decoders).
        let rx = self.radio.receive(&mut self.rx_buf);
        let frame_done = !matches!(rx, Ok(None));
        match rx {
            Ok(Some((n, mut meta))) => {
                meta.timestamp_ms = now;
                let on = if self.mc_lock.is_some() { everymesh_protocols::model::ProtocolId::MeshCore } else { self.compat.mode.unwrap_or(everymesh_protocols::model::ProtocolId::Meshtastic) };
                if self.scan {
                    self.scan_frames += 1;
                }
                let mut r = [0u8; 32];
                self.lbt_rng.fill_bytes(&mut r);
                let res = self.compat.receive(on, &self.rx_buf[..n], &meta, now, r);
                if let Some(t) = res.trace.as_ref() {
                    if let Some(i) = self.pending_traces.iter().position(|p| p.proto == t.proto && p.key == t.key) {
                        let p = self.pending_traces.remove(i);
                        let hops = |v: &Vec<(everymesh_protocols::model::IdentityRef, i8)>| v.iter().map(|(id, q)| everymesh_companion::TraceHop { id: ref_to_node_id(id), snr_q: *q }).collect::<Vec<_>>();
                        println!("[{}] trace {:08x}: {} hops there, {} back, {} ms", t.proto, t.key, t.towards.len(), t.back.len(), now.saturating_sub(p.started));
                        let proto = if t.proto == everymesh_protocols::model::ProtocolId::MeshCore { everymesh_companion::Proto::MeshCore } else { everymesh_companion::Proto::Meshtastic };
                        self.companion.trace_result(proto, p.target, true, now.saturating_sub(p.started) as u32, hops(&t.towards), hops(&t.back));
                    }
                }
                if on == everymesh_protocols::model::ProtocolId::MeshCore && !self.pending_mc.is_empty() {
                    if let Some(code) = self.compat.meshcore_ack_in(&self.rx_buf[..n]) {
                        if let Some(i) = self.pending_mc.iter().position(|p| p.code == code) {
                            let p = self.pending_mc.remove(i);
                            println!("[MeshCore] DM to {} acknowledged (attempt {})", p.to, p.attempt);
                            if let Some(h) = p.handle {
                                self.companion.foreign_delivered(h, true);
                            }
                        }
                    }
                }
                println!("[{} {}] rx at {} ms fei {} {} B rssi {} snr {:.1}{}: {}", if self.scan { "scan" } else { "compat" }, on, now, self.radio.last_fei, n, meta.rssi_dbm, meta.snr_db, if res.duplicate { " dup" } else { "" }, res.line);
                if let Some(key) = res.cancel {
                    let before = self.txq.len();
                    self.txq.retain(|t| !(t.relay && t.key == Some(key)));
                    if self.txq.len() < before {
                        self.tx_cancelled += 1;
                        println!("[{}] relay of {:08x}/{:08x} cancelled: rebroadcast heard", on, key.0, key.1);
                    }
                }
                for o in res.tx {
                    if o.relay && self.txq.len() >= TXQ_MAX {
                        self.tx_dropped += 1;
                        println!("[{}] relay dropped: queue full", o.proto);
                        continue;
                    }
                    println!("[{}] {} queued at {} ms, due in {} ms", o.proto, if o.relay { "relay" } else { "answer" }, now, o.delay_ms);
                    self.txq.push(TxItem { proto: o.proto, frame: o.frame, due: now + o.delay_ms as u64, relay: o.relay, key: o.key, handle: None, what: if o.relay { "relay" } else { "ack" } });
                }
                if let Some(m) = res.msg.as_ref() {
                    if m.content_type == everymesh_protocols::model::ContentType::Ack {
                        if let Some(req) = m.meta("request_id").and_then(|r| u32::from_str_radix(r, 16).ok()) {
                            if let Some(i) = self.pending_dms.iter().position(|p| p.id == req) {
                                let p = self.pending_dms.remove(i);
                                println!("[Meshtastic] DM {:08x} to !{:08x} acknowledged after {} send(s)", p.id, p.to, p.sends);
                                if let Some(h) = p.handle {
                                    self.companion.foreign_delivered(h, true);
                                }
                            }
                        }
                    }
                }
                if let Some(m) = res.msg {
                    if !res.duplicate {
                        if m.content_type == everymesh_protocols::model::ContentType::Text {
                            self.led_until = now + 400;
                        }
                        // Direct message: ours (shown as a DM thread) or someone
                        // else's that we only relay (decodable with the channel
                        // key on Meshtastic, but not for our chat).
                        let to_us = match &m.destination {
                            everymesh_protocols::model::IdentityRef::Broadcast(_) => None,
                            everymesh_protocols::model::IdentityRef::Meshtastic(n) => Some(*n == self.compat.meshtastic_num()),
                            // A MeshCore TXT_MSG only decrypts with our key.
                            everymesh_protocols::model::IdentityRef::MeshCore(_) => Some(true),
                            _ => None,
                        };
                        // A MeshCore DM to us that we cannot decrypt (sender's key
                        // unknown): show a notice instead of dropping it silently.
                        if m.protocol == everymesh_protocols::model::ProtocolId::MeshCore
                            && m.content_type == everymesh_protocols::model::ContentType::Opaque
                            && m.meta(everymesh_protocols::meshcore::meta::OPAQUE_REASON) == Some("no matching peer key")
                        {
                            println!("[MeshCore] DM to us from {} not decrypted: sender key unknown", m.source);
                            let mut n = m.clone();
                            n.content_type = everymesh_protocols::model::ContentType::Text;
                            n.payload = alloc::string::String::from("[зашифрованное ЛС: нет ключа отправителя. Добавьте его контакт по QR или дождитесь его анонса]").into_bytes();
                            self.model.observe_foreign(&n, meta.rssi_dbm, now, Some(true));
                        }
                        self.model.observe_foreign(&m, meta.rssi_dbm, now, to_us);
                    }
                }
            }
            Ok(None) => {}
            Err(e) => {
                let (irqs, len, _ps) = self.radio.last_err;
                println!("[radio] rx error {:?} at {} ms (lock {}) irq {:#06x} len {} fei {}", e, now, self.mc_lock.is_some(), irqs, len, self.radio.last_fei);
            }
        }
        if frame_done {
            // The frame (or its CRC error) is over: forget its preamble, and
            // go back home if we had locked onto MeshCore for it.
            self.radio.clear_preamble_seen();
            self.home_busy_since = 0;
            if self.mc_lock.take().is_some() {
                if let Err(e) = self.radio.retune(&self.home) {
                    log::warn!("retune error {:?}", e);
                    let _ = self.radio.configure(&self.home).and_then(|_| self.radio.start_receive());
                }
                self.home_since = p.now_ms();
                if self.rx_rearm_ms > 0 { self.rx_rearm_at = p.now_ms() + self.rx_rearm_ms; }
            }
        }
        // A frame being received on the home profile is never interrupted
        // (not by a probe, not by a transmission): from its preamble until
        // its header is due, from a valid header to its end (both bounded:
        // the modem reports the odd false preamble).
        let home_busy = if self.mc_lock.is_none() && (self.radio.rx_active() || self.radio.preamble_seen()) {
            let now = p.now_ms();
            if self.home_busy_since == 0 {
                self.home_busy_since = now;
            }
            let (header_by, frame_max) = rx_limits(&self.home);
            let el = now.saturating_sub(self.home_busy_since);
            let busy = if self.radio.rx_active() { el < frame_max } else { el < header_by };
            if !busy {
                self.radio.clear_preamble_seen();
                self.home_busy_since = 0;
            }
            busy
        } else {
            self.home_busy_since = 0;
            false
        };
        // Transmit queue: one due frame per pass, only while not receiving.
        if self.mc_lock.is_none() && !home_busy {
            let now = p.now_ms();
            // Our own frames first, then relays, each in due order.
            let pick = self.txq.iter().enumerate().filter(|(_, t)| t.due <= now).min_by_key(|(_, t)| (t.relay, t.due)).map(|(i, _)| i);
            if let Some(i) = pick {
                let t = self.txq.remove(i);
                let fp = self.compat.profile(t.proto);
                let air = fp.airtime_ms(t.frame.len());
                let used = self.duty.used(now);
                let (cap_all, cap_relay) = duty_caps_ms(self.compat.duty_percent());
                let cap = if t.relay { cap_relay } else { cap_all };
                let ok = if used + air > cap {
                    self.tx_dropped += 1;
                    println!("[{}] {} dropped: duty cycle ({} s used in the last hour)", t.proto, t.what, used / 1000);
                    false
                } else {
                    p.set_led(true);
                    // Heltec V3: Vext also powers the antenna boost circuit; left
                    // powered through a 20 dBm transmission it ends up in a state
                    // where every following reception fails CRC until Vext is
                    // power-cycled (measured). Keep it off while transmitting.
                    if VEXT_OFF_DURING_TX {
                        p.set_vext(false);
                    }
                    let res = transmit_on(&mut self.radio, &fp, &self.home, &t.frame, p, &mut self.lbt_rng);
                    if VEXT_OFF_DURING_TX {
                        p.set_vext(true);
                        p.delay_ms(50);
                        let _ = self.radio.configure(&self.home).and_then(|_| self.radio.start_receive());
                        // The panel lost power: init again (it is repainted by the
                        // next render), and keep it dark if the screen is asleep.
                        if self.have_oled {
                            let _ = self.oled.init();
                            if !self.model.screen_on {
                                let _ = self.oled.power(false);
                            }
                        }
                    }
                    p.set_led(false);
                    // Right after a transmission the receiver comes back in a
                    // state where every frame fails CRC (valid header, right
                    // length, systematically corrupted payload) and stays so
                    // until RX is configured again some time later; re-arming
                    // immediately (even after warm sleep + Calibrate) does not
                    // help (measured on two Heltec V3). Re-arm after a delay.
                    if self.rx_rearm_ms > 0 { self.rx_rearm_at = p.now_ms() + self.rx_rearm_ms; }
                    self.duty.add(now, air);
                    if t.relay && res.is_ok() {
                        self.relays_sent += 1;
                    }
                    println!("[{}] {} sent at {} ms ({} B, {} ms): {:?}", t.proto, t.what, now, t.frame.len(), air, res);
                    res.is_ok()
                };
                if let Some(h) = t.handle {
                    self.companion.foreign_sent(h, ok);
                }
                // Our MeshCore DM: (re)arm its ACK timeout.
                if t.proto == everymesh_protocols::model::ProtocolId::MeshCore && !t.relay {
                    if let Some(pm) = self.pending_mc.iter_mut().find(|pm| pm.frame == t.frame) {
                        pm.retry_at = p.now_ms() + MC_DM_RETRY_MS;
                    }
                }
                // Our Meshtastic DM: (re)arm its ACK timeout.
                if t.proto == everymesh_protocols::model::ProtocolId::Meshtastic && !t.relay && t.frame.len() >= 16 {
                    let id = u32::from_le_bytes([t.frame[8], t.frame[9], t.frame[10], t.frame[11]]);
                    if let Some(pd) = self.pending_dms.iter_mut().find(|pd| pd.id == id) {
                        pd.retry_at = p.now_ms() + DM_RETRY_MS;
                    }
                }
                self.home_since = p.now_ms();
            }
        }
        // Delayed receiver re-arm after a transmission (see the TX queue).
        if self.rx_rearm_at != 0 && p.now_ms() >= self.rx_rearm_at && self.mc_lock.is_none() && !self.radio.rx_active() {
            self.rx_rearm_at = 0;
            self.rearms += 1;
            let _ = self.radio.configure(&self.home).and_then(|_| self.radio.start_receive());
            self.home_since = p.now_ms();
        }
        // Periodic AGC reset, never in the middle of a reception.
        if self.mc_lock.is_none() && !home_busy && p.now_ms().saturating_sub(self.last_agc_reset) >= AGC_RESET_INTERVAL_MS {
            self.last_agc_reset = p.now_ms();
            if let Err(e) = self.radio.reset_agc() {
                println!("[radio] periodic AGC reset failed: {:?}", e);
                let _ = self.radio.configure(&self.home).and_then(|_| self.radio.start_receive());
            }
            self.home_since = p.now_ms();
        }
        // Scan: MeshCore lock-on, or a CAD probe on MeshCore.
        if self.scan {
            let now = p.now_ms();
            if let Some((t0, started)) = self.mc_lock {
                let el = now.saturating_sub(t0);
                let started = started || self.radio.preamble_seen();
                self.mc_lock = Some((t0, started));
                let give_up = if started { el > self.mc_frame_max || (!self.radio.rx_active() && el > self.mc_header_by) } else { el > self.mc_head_ms };
                if give_up {
                    log::debug!("scan: MeshCore CAD hit without a frame ({} ms, preamble {})", el, started);
                    self.mc_lock = None;
                    if let Err(e) = self.radio.retune(&self.home) {
                        log::warn!("retune error {:?}", e);
                        let _ = self.radio.configure(&self.home).and_then(|_| self.radio.start_receive());
                    }
                    self.home_since = p.now_ms();
                    if self.rx_rearm_ms > 0 { self.rx_rearm_at = p.now_ms() + self.rx_rearm_ms; }
                }
            } else if !home_busy && self.rx_rearm_at == 0 && now.saturating_sub(self.home_since) >= MT_LISTEN_MS && {
                // Energy on the Meshtastic channel: a frame is (about to be)
                // there. Don't leave: a strong Meshtastic signal also trips the
                // MeshCore CAD on a nearby channel and the lock-on would
                // make us miss the Meshtastic frame.
                let hot = self.radio.rssi_inst().map(|r| r > SCAN_HOME_BUSY_DBM).unwrap_or(false);
                if hot {
                    self.scan_skips += 1;
                    self.home_since = now;
                }
                !hot
            } {
                self.scan_probes += 1;
                let cad = match self.probe_mode {
                    1 => self.radio.cad_probe_symbols(&self.home, MC_CAD_SYMBOLS).map(|_| false),
                    2 => {
                        let _ = self.radio.configure(&self.mc_profile).and_then(|_| self.radio.start_receive());
                        p.delay_ms(16);
                        Ok(false)
                    }
                    _ => self.radio.cad_probe_symbols(&self.mc_profile, MC_CAD_SYMBOLS),
                };
                match cad {
                    Ok(true) => {
                        self.scan_hits += 1;
                        if self.radio.retune(&self.mc_profile).is_ok() {
                            self.mc_lock = Some((p.now_ms(), false));
                        }
                    }
                    Ok(false) => {}
                    Err(e) => log::warn!("scan probe error {:?}", e),
                }
                if self.mc_lock.is_none() {
                    let back = if SLEEP_AFTER_CAD { self.radio.sleep_restart_rx(&self.home) } else if self.light_restore { self.radio.restore_rx(&self.home) } else { self.radio.retune(&self.home) };
                    if let Err(e) = back {
                        log::warn!("retune error {:?}", e);
                        let _ = self.radio.configure(&self.home).and_then(|_| self.radio.start_receive());
                    }
                    self.home_since = p.now_ms();
                    // RX entered from CAD needs a second start (see the TX queue).
                    if self.rx_rearm_ms > 0 { self.rx_rearm_at = p.now_ms() + self.rx_rearm_ms; }
                }
            }
        }
        // The EveryMesh node only keeps the identity and its bookkeeping:
        // whatever it wants to transmit is dropped (EveryMesh is off the air).
        self.node.poll(now);
        while self.node.next_tx(p.now_ms()).is_some() {}
        // Events.
        while let Some(ev) = self.node.next_event() {
            match &ev {
                NodeEvent::MessageReceived { from, payload, protection, hops, rssi_dbm, snr_db, relay, .. } => {
                    if let Some((lat, lon)) = ui::decode_position(payload) {
                        println!("[pos] {} at {} {}", from, lat, lon);
                        self.model.set_position(&everymesh_protocols::model::IdentityRef::EveryMesh(*from), lat, lon);
                    } else {
                        let text = core::str::from_utf8(payload).unwrap_or("<binary>");
                        println!("[msg] {} ({:?}, {} hops, {} dBm, {:.1} dB, via {:?}): {}", from, protection, hops, rssi_dbm, snr_db, relay, text);
                        self.model.push_native(*from, text, *protection, *rssi_dbm, *hops, *relay, now);
                        self.led_until = now + 400;
                    }
                }
                NodeEvent::TraceResult { dst, reached, hops, rtt_ms } => {
                    println!("[trace] {} reached {} hops {:?} rtt {} ms", dst, reached, hops, rtt_ms);
                    self.companion.on_trace(&self.node, *dst, *reached, hops, *rtt_ms);
                }
                NodeEvent::Delivered { handle, to, rtt_ms } => {
                    println!("[ack] #{} to {} in {} ms", handle, to, rtt_ms);
                    self.companion.on_event(&ev);
                }
                NodeEvent::Stored { handle, anchor } => {
                    println!("[stored] #{} at {}", handle, anchor);
                    self.companion.on_event(&ev);
                }
                NodeEvent::Failed { handle, to, reason } => {
                    println!("[fail] #{} to {}: {:?}", handle, to, reason);
                    self.companion.on_event(&ev);
                }
                NodeEvent::NeighborUp(a) => {
                    println!("[nb+] {}", a);
                    self.companion.on_event(&ev);
                }
                NodeEvent::NeighborDown(a) => {
                    println!("[nb-] {}", a);
                    self.companion.on_event(&ev);
                }
                NodeEvent::SessionEstablished(a) => {
                    println!("[session] {}", a);
                    self.companion.on_event(&ev);
                }
                ref other => {
                    log::debug!("{:?}", other);
                    self.companion.on_event(&ev);
                }
            }
        }
        // Our unacknowledged Meshtastic DMs: retransmit the same packet, then give up.
        {
            let now = p.now_ms();
            let mut i = 0;
            while i < self.pending_dms.len() {
                if now >= self.pending_dms[i].retry_at {
                    if self.pending_dms[i].sends >= DM_MAX_SENDS {
                        let p = self.pending_dms.remove(i);
                        println!("[Meshtastic] DM {:08x} to !{:08x}: no ACK after {} sends", p.id, p.to, p.sends);
                        if let Some(h) = p.handle {
                            self.companion.foreign_delivered(h, false);
                        }
                        continue;
                    }
                    let p = &mut self.pending_dms[i];
                    p.sends += 1;
                    p.retry_at = u64::MAX; // re-armed when it is on air
                    println!("[Meshtastic] DM {:08x} to !{:08x}: no ACK, send {}", p.id, p.to, p.sends);
                    self.txq.push(TxItem { proto: everymesh_protocols::model::ProtocolId::Meshtastic, frame: p.frame.clone(), due: now, relay: false, key: None, handle: None, what: "dm retry" });
                }
                i += 1;
            }
        }
        // Traces that never came back.
        {
            let now = p.now_ms();
            while let Some(i) = self.pending_traces.iter().position(|p| now.saturating_sub(p.started) > TRACE_TIMEOUT_MS) {
                let p = self.pending_traces.remove(i);
                println!("[{}] trace {:08x}: no answer", p.proto, p.key);
                let proto = if p.proto == everymesh_protocols::model::ProtocolId::MeshCore { everymesh_companion::Proto::MeshCore } else { everymesh_companion::Proto::Meshtastic };
                self.companion.trace_result(proto, p.target, false, 0, Vec::new(), Vec::new());
            }
        }
        // Our unacknowledged MeshCore DMs: resend with attempt+1, then give up.
        {
            let now = p.now_ms();
            let mut i = 0;
            while i < self.pending_mc.len() {
                if now >= self.pending_mc[i].retry_at {
                    if self.pending_mc[i].attempt + 1 >= DM_MAX_SENDS {
                        let p = self.pending_mc.remove(i);
                        println!("[MeshCore] DM to {}: no ACK after {} sends", p.to, p.attempt + 1);
                        if let Some(h) = p.handle {
                            self.companion.foreign_delivered(h, false);
                        }
                        continue;
                    }
                    let mut r = [0u8; 32];
                    self.lbt_rng.fill_bytes(&mut r);
                    let p = &mut self.pending_mc[i];
                    p.attempt += 1;
                    p.retry_at = u64::MAX;
                    match self.compat.encode_meshcore_dm(&p.to.clone(), &p.text.clone(), p.ts, p.attempt, now, r) {
                        Ok((f, Some(code))) => {
                            println!("[MeshCore] DM to {}: no ACK, attempt {}", p.to, p.attempt);
                            p.code = code;
                            p.frame = f.clone();
                            self.txq.push(TxItem { proto: everymesh_protocols::model::ProtocolId::MeshCore, frame: f, due: now, relay: false, key: None, handle: None, what: "dm retry" });
                        }
                        _ => {
                            self.pending_mc.remove(i);
                            continue;
                        }
                    }
                }
                i += 1;
            }
        }
        // Our Meshtastic position broadcast, when due.
        {
            let mut r = [0u8; 32];
            self.lbt_rng.fill_bytes(&mut r);
            if self.compat.mode.is_none_or(|m| m == everymesh_protocols::model::ProtocolId::Meshtastic) {
                if let Some(f) = self.compat.periodic_position(p.now_ms(), r) {
                    self.txq.push(TxItem { proto: everymesh_protocols::model::ProtocolId::Meshtastic, frame: f, due: p.now_ms(), relay: false, key: None, handle: None, what: "position" });
                }
            }
        }
        // Persist learned MeshCore peer keys (rate-limited: flash wear).
        if self.compat.peers_dirty && now.saturating_sub(self.last_peers_save) >= PEERS_SAVE_MIN_INTERVAL_MS {
            self.compat.peers_dirty = false;
            self.last_peers_save = now;
            let keys = self.compat.meshcore_peers();
            storage::save_peers(p.storage(), &self.map, &keys);
            println!("MeshCore: {} peer keys saved", keys.len());
        }
        if self.compat.mt_peers_dirty && now.saturating_sub(self.last_mt_peers_save) >= PEERS_SAVE_MIN_INTERVAL_MS {
            self.compat.mt_peers_dirty = false;
            self.last_mt_peers_save = now;
            let keys = self.compat.meshtastic_peers();
            storage::save_mt_peers(p.storage(), &self.map, &keys);
            println!("Meshtastic: {} peer keys saved", keys.len());
        }
        // Announcements (Meshtastic NodeInfo, MeshCore advert) for the
        // networks we are on, never in the middle of a reception.
        if self.announce_now || now.saturating_sub(self.last_announce_check) >= 5_000 {
            self.last_announce_check = now;
            let force = core::mem::take(&mut self.announce_now);
            for (pid, _) in self.foreign.iter() {
                if self.compat.mode.is_some_and(|m| m != *pid) {
                    continue;
                }
                let mut r = [0u8; 32];
                self.lbt_rng.fill_bytes(&mut r);
                let frames = if force { self.compat.announce(*pid, now, r) } else { self.compat.periodic(*pid, now, r) };
                // MeshCore: [client advert, repeater advert]. The repeater one
                // goes 4..8 s later, clear of the relays of the first.
                for (k, f) in frames.into_iter().enumerate() {
                    let due = if k == 0 { now } else { now + 4_000 + (r[0] as u64 % 16) * 250 };
                    let what = if k == 0 { "announce" } else { "announce repeater" };
                    self.txq.push(TxItem { proto: *pid, frame: f, due, relay: false, key: None, handle: None, what });
                }
            }
        }
        // Console: accumulate a line, then handle compat commands here and the rest
        // through the shared console.
        let mut uart_buf = [0u8; 64];
        let n = p.console_read(&mut uart_buf);
        for &b in &uart_buf[..n] {
            match b {
                b'\r' | b'\n' => {
                    if !self.cline.is_empty() {
                        let line = self.cline.clone();
                        self.cline.clear();
                        self.console_line(p, line.trim());
                    }
                }
                0x08 | 0x7f => {
                    self.cline.pop();
                }
                _ => {
                    let _ = self.cline.push(b as char);
                }
            }
        }
        // UI: one button (short = next, long = act); redraw at 4 Hz.
        let now = p.now_ms();
        // Very long hold = power off (deep sleep until the button is pressed
        // again), like Meshtastic. `poweroff` on the console does the same.
        let pressed = p.button_pressed();
        if pressed {
            if self.power_hold_since == 0 {
                self.power_hold_since = now.max(1);
            }
            if now.saturating_sub(self.power_hold_since) >= POWER_OFF_HOLD_MS {
                self.power_off_now = true;
            }
        } else {
            self.power_hold_since = 0;
        }
        if self.power_off_now {
            self.power_off(p);
        }
        if let Some(press) = self.btn.update(p.button_pressed(), now) {
            self.model.last_activity = now;
            self.msg_wake_until = None;
            if !self.model.screen_on {
                // The first press only wakes the screen.
                self.model.screen_on = true;
                let _ = self.oled.power(true);
            } else {
                match self.ui.press(press, &mut self.model) {
                    ui::Action::None => {}
                    ui::Action::CycleCompat => {
                        // scan -> MeshCore -> Meshtastic -> scan
                        self.compat.mode = match self.compat.mode {
                            None => Some(everymesh_protocols::model::ProtocolId::MeshCore),
                            Some(everymesh_protocols::model::ProtocolId::MeshCore) => Some(everymesh_protocols::model::ProtocolId::Meshtastic),
                            Some(_) => None,
                        };
                        self.scan = self.compat.mode.is_none();
                        self.settings.mode = match self.compat.mode {
                            Some(everymesh_protocols::model::ProtocolId::MeshCore) => Mode::MeshCore,
                            Some(_) => Mode::Meshtastic,
                            None => Mode::Scan,
                        };
                        storage::save_settings(p.storage(), &self.map, &self.settings);
                        self.home = self.compat.home_profile(self.compat.mode);
                        self.mc_lock = None;
                        match self.radio.configure(&self.home).and_then(|_| self.radio.start_receive()) {
                            Ok(()) => println!("compat {:?}: radio {}", self.compat.mode, self.home),
                            Err(e) => println!("radio error {:?}", e),
                        }
                        self.home_since = p.now_ms();
                        self.companion.mode_changed(match self.compat.mode {
                            Some(everymesh_protocols::model::ProtocolId::MeshCore) => everymesh_companion::Mode::MeshCore,
                            Some(_) => everymesh_companion::Mode::Meshtastic,
                            None => everymesh_companion::Mode::Scan,
                        });
                    }
                    ui::Action::Advert => self.announce_now = true,
                    ui::Action::ScreenOff => {
                        self.model.screen_on = false;
                        let _ = self.oled.power(false);
                    }
                    ui::Action::Reboot => p.reboot(),
                }
            }
            self.last_render = 0;
        }
        // Screen sleep: off after the timeout (or the message wake-up), and
        // briefly back on for a new text if `WAKE_ON_MESSAGE`.
        if self.have_oled && now.saturating_sub(self.boot_ms) >= 4500 {
            if self.model.total_msgs != self.seen_total_msgs {
                self.seen_total_msgs = self.model.total_msgs;
                if WAKE_ON_MESSAGE && !self.model.screen_on {
                    self.model.screen_on = true;
                    let _ = self.oled.power(true);
                    self.msg_wake_until = Some(now + WAKE_ON_MESSAGE_MS);
                    self.last_render = 0;
                } else if let Some(u) = self.msg_wake_until.as_mut() {
                    *u = now + WAKE_ON_MESSAGE_MS;
                }
            }
            let expired = match self.msg_wake_until {
                Some(u) => now >= u,
                None => self.model.screen_timeout_s > 0 && now.saturating_sub(self.model.last_activity) >= self.model.screen_timeout_s as u64 * 1000,
            };
            if self.model.screen_on && expired {
                self.model.screen_on = false;
                self.msg_wake_until = None;
                let _ = self.oled.power(false);
            }
        } else {
            self.seen_total_msgs = self.model.total_msgs;
        }
        // Model refresh at 4 Hz even with the screen off (the companion API
        // reports the battery); drawing and I2C only while it is on.
        if self.have_oled && now.saturating_sub(self.last_render) >= 250 {
            self.last_render = now;
            if now.saturating_sub(self.last_battery) >= 5000 {
                self.last_battery = now;
                if let Some(scaled) = p.battery_sample_mv() {
                    let v = match self.vbat_filtered {
                        None => scaled,
                        Some(f) => f + (scaled - f) * 0.5,
                    };
                    self.vbat_filtered = Some(v);
                    let cal_mv = v * (self.battery_cal_permille as f32 / 1000.0);
                    // Below 2.6 V: no battery fitted (Meshtastic noBatVolt).
                    self.model.battery_mv = if cal_mv >= ui::NO_BATTERY_MV as f32 { Some(cal_mv as u32) } else { None };
                    log::debug!("vbat raw {} mV, cal {} mV ({}‰)", v as u32, cal_mv as u32, self.battery_cal_permille);
                }
            }
            let stats = self.radio.stats();
            self.model.sample_signal(&stats);
            self.model.sync_native(&self.node, now);
            self.model.compat = self.compat.mode.map(ui::Proto::from_id);
            self.model.scan = self.scan;
            if !self.model.screen_on {
                // Asleep: nothing to draw.
            } else if now.saturating_sub(self.boot_ms) < 2500 {
                // Logo splash stays up.
            } else if now.saturating_sub(self.boot_ms) < 4500 {
                if !self.boot_info_shown {
                    self.boot_info_shown = true;
                    ui::boot_info(&mut self.oled, &self.model.name, &self.model.short_id, concat!("v", env!("CARGO_PKG_VERSION"), " ZRP+Noise XX"));
                }
            } else {
                self.ui.render(&mut self.oled, &self.model, &stats, (now - self.boot_ms) / 1000, now);
            }
        }
        // White LED: on during the splash, then a short heartbeat every 3 s,
        // a longer flash on every message and a blip on every transmission.
        if now.saturating_sub(self.boot_ms) < 2500 {
            self.led_until = now + 1;
        } else if now.saturating_sub(self.led_beat) >= 3000 {
            self.led_beat = now;
            self.led_until = self.led_until.max(now + 30);
        }
        p.set_led(now < self.led_until);
        if self.have_oled && self.model.screen_on && self.oled.is_dirty() {
            // Two pages (~6 ms) per iteration keeps the radio polled during redraws.
            let _ = self.oled.flush_pages(2);
        }
        // Wi-Fi: link state machine, IP stack and HTTP API (all non-blocking).
        // HTTP requests go through the companion dispatch; their actions and
        // foreign sends are handled below together with the app link ones.
        {
            let stats = self.radio.stats();
            let ctx = WifiCtx { companion: &mut self.companion, node: &mut self.node, model: &self.model, stats: &stats, uptime_s: (now - self.boot_ms) / 1000, actions: &mut self.http_actions, sends: &mut self.http_sends };
            p.wifi_poll(now, ctx);
            if self.companion.pending_wifi_scan {
                self.companion.pending_wifi_scan = false;
                self.companion.wifi_scan_error("wifi not available");
            }
            self.companion.wifi_expire(now);
            self.model.wifi_ip = if self.companion.wifi.state == 2 { self.companion.wifi.ip } else { None };
            let had_pin = self.model.pair_pin.is_some();
            self.model.pair_pin = self.companion.pair_pin;
            if self.model.pair_pin.is_some() {
                if !self.model.screen_on {
                    let _ = self.oled.power(true);
                }
                self.model.screen_on = true;
                self.model.last_activity = now;
            } else if had_pin {
                self.model.last_activity = now;
            }
        }
        // Companion link: requests in, frames out (one chunk per pass).
        {
            let mut rx: Vec<u8> = Vec::new();
            p.link().take_rx(&mut rx);
            if !rx.is_empty() || !self.http_actions.is_empty() || !self.http_sends.is_empty() || !self.console_actions.is_empty() {
                let stats = self.radio.stats();
                let (mut actions, mut sends) = self.companion.feed(&rx, &mut self.node, &self.model, &stats, self.model.battery_mv, (now - self.boot_ms) / 1000);
                actions.append(&mut self.http_actions);
                actions.append(&mut self.console_actions);
                sends.append(&mut self.http_sends);
                for a in actions {
                    self.companion_action(p, a, now);
                }
                for fs in sends {
                    self.foreign_send(fs, now);
                }
            }
            self.companion.push_new_messages(&self.model, now);
            if self.tx_pending.is_empty() && self.companion.has_outgoing() {
                self.tx_pending = self.companion.take_outgoing();
            }
            let mut sent_len = 0;
            if !self.tx_pending.is_empty() {
                if p.link().connected() {
                    sent_len = self.tx_pending.len().min(p.link().max_notify());
                } else {
                    // No subscriber: nothing to deliver to.
                    self.tx_pending.clear();
                }
            }
            let chunk = if sent_len > 0 { Some(&self.tx_pending[..sent_len]) } else { None };
            match p.link().poll(chunk) {
                LinkEvent::Disconnected => {
                    self.tx_pending.clear();
                    return;
                }
                LinkEvent::Ok => {
                    if sent_len > 0 {
                        self.tx_pending.drain(..sent_len);
                    }
                }
                LinkEvent::Error => {}
            }
        }
        // Sleep until something is due (light sleep is left to the board
        // integrator). Scanning never sleeps: the probes need the loop.
        let wake = self.node.next_wakeup();
        let now = p.now_ms();
        if wake > now + 5 && !self.scan && !frame_done && self.txq.is_empty() {
            p.delay_ms(5);
        }
    }

    /// Save what is dirty, blank the display, sleep the radio, then
    /// `Platform::power_off`.
    fn power_off<P: Platform>(&mut self, p: &mut P) -> ! {
        println!("power: off (deep sleep; press the button to wake)");
        if self.compat.peers_dirty {
            storage::save_peers(p.storage(), &self.map, &self.compat.meshcore_peers());
        }
        if self.compat.mt_peers_dirty {
            storage::save_mt_peers(p.storage(), &self.map, &self.compat.meshtastic_peers());
        }
        if self.have_oled {
            let _ = self.oled.power(true);
            self.oled.clear();
            self.oled.text(10, 28, if ui::LANG_RU { "Выключение…" } else { "Powering off…" });
            let _ = self.oled.flush();
        }
        let _ = self.radio.sleep_cold();
        p.set_led(false);
        p.delay_ms(1500);
        if self.have_oled {
            let _ = self.oled.power(false);
        }
        p.set_vext(false);
        // Wait for the release, or the still-pressed button wakes us at once.
        while p.button_pressed() {
            p.delay_ms(20);
        }
        p.delay_ms(100);
        p.power_off()
    }

    /// The radio / scan state after a mode change (console, button, app).
    fn set_mode_proto(&mut self, mode: Option<everymesh_protocols::model::ProtocolId>) {
        self.compat.mode = mode;
        self.scan = mode.is_none();
    }

    /// One console line: the runtime's own commands, the rest through the
    /// shared console (`console.rs`).
    fn console_line<P: Platform>(&mut self, p: &mut P, text: &str) {
        let mut handled = true;
        if let Some(arg) = text.strip_prefix("compat ") {
            let a = arg.trim();
            let mode = match a {
                "meshcore" | "mc" => Some(everymesh_protocols::model::ProtocolId::MeshCore),
                "meshtastic" | "mt" => Some(everymesh_protocols::model::ProtocolId::Meshtastic),
                _ => None,
            };
            self.set_mode_proto(mode);
            self.settings.mode = match mode {
                Some(everymesh_protocols::model::ProtocolId::MeshCore) => Mode::MeshCore,
                Some(_) => Mode::Meshtastic,
                None => Mode::Scan,
            };
            storage::save_settings(p.storage(), &self.map, &self.settings);
            self.companion.mode_changed(self.settings.mode);
            self.home = self.compat.home_profile(mode);
            self.mc_lock = None;
            match self.radio.configure(&self.home).and_then(|_| self.radio.start_receive()) {
                Ok(()) => println!("compat {}: radio {}", if self.scan { "scan (Meshtastic + MeshCore CAD)" } else { "single network" }, self.home),
                Err(e) => println!("radio error {:?}", e),
            }
            self.home_since = p.now_ms();
        } else if let Some(v) = text.strip_prefix("rearm ") {
            self.rx_rearm_ms = v.trim().parse().unwrap_or(self.rx_rearm_ms);
            println!("rearm: {} ms after tx", self.rx_rearm_ms);
        } else if let Some(v) = text.strip_prefix("rxgain ") {
            self.radio.rx_gain = if v.trim() == "save" { 0x94 } else { 0x96 };
            let _ = self.radio.configure(&self.home).and_then(|_| self.radio.start_receive());
            println!("rxgain: {:#04x}", self.radio.rx_gain);
        } else if let Some(v) = text.strip_prefix("restore ") {
            self.light_restore = v.trim() != "full";
            println!("restore after probe: {}", if self.light_restore { "light" } else { "full configure" });
        } else if let Some(v) = text.strip_prefix("probemode ") {
            self.probe_mode = v.trim().parse().unwrap_or(0);
            println!("probemode: {}", self.probe_mode);
        } else if text == "rxrestart" {
            let r = self.radio.configure(&self.home).and_then(|_| self.radio.start_receive());
            println!("rxrestart: {:?}", r);
        } else if text == "oledinit" {
            let r = if self.have_oled { self.oled.init().is_ok() } else { false };
            println!("oledinit: {}", r);
        } else if text == "vext" {
            // Diagnostic: power-cycle Vext (OLED + antenna boost on Heltec V3).
            p.set_vext(false);
            p.delay_ms(200);
            p.set_vext(true);
            p.delay_ms(50);
            if self.have_oled {
                let _ = self.oled.init();
            }
            let _ = self.radio.configure(&self.home).and_then(|_| self.radio.start_receive());
            println!("vext: power-cycled");
        } else if let Some(v) = text.strip_prefix("regdump ") {
            let mut it = v.split_whitespace();
            let start = u16::from_str_radix(it.next().unwrap_or("0580"), 16).unwrap_or(0x0580);
            let len = it.next().and_then(|x| x.parse::<u16>().ok()).unwrap_or(256);
            let mut a = start;
            while a < start.saturating_add(len) {
                let mut line: heapless::String<120> = heapless::String::new();
                let _ = core::fmt::Write::write_fmt(&mut line, format_args!("rd {:04x}:", a));
                for k in 0..16u16 {
                    let _ = core::fmt::Write::write_fmt(&mut line, format_args!(" {:02x}", self.radio.peek(a + k)));
                }
                println!("{}", line);
                a += 16;
            }
            let _ = self.radio.start_receive();
        } else if let Some(v) = text.strip_prefix("trace ") {
            // `trace mc ab,cd,ab` / `trace mt !296f45ab`: same path as the app.
            let v = v.trim();
            let req = if let Some(p) = v.strip_prefix("mc ") {
                let path: Vec<u8> = p.split(',').filter_map(|h| u8::from_str_radix(h.trim(), 16).ok()).collect();
                Some(everymesh_companion::Request::TracePath { path })
            } else if let Some(n) = v.strip_prefix("mt ") {
                u32::from_str_radix(n.trim().trim_start_matches('!'), 16).ok().map(|n| everymesh_companion::Request::Trace { to: everymesh_companion::NodeId::Meshtastic(n) })
            } else {
                None
            };
            match req {
                Some(req) => {
                    let stats = self.radio.stats();
                    let (_, act, _) = self.companion.dispatch(req, &mut self.node, &self.model, &stats, self.model.battery_mv, (p.now_ms() - self.boot_ms) / 1000);
                    self.console_actions.push(act);
                    println!("trace: started");
                }
                None => println!("usage: trace mc <hex,hex,..> | trace mt !<id>"),
            }
        } else if let Some(v) = text.strip_prefix("pos ") {
            // `pos <lat> <lon>` | `pos mt on|off [interval_s] [bits]` | `pos mc on|off`
            let mut it = v.split_whitespace();
            let (a0, a1) = (it.next().unwrap_or(""), it.next().unwrap_or(""));
            let mut c = self.compat.position_config();
            match a0 {
                "mt" => {
                    c.mt_broadcast = a1 == "on";
                    if let Some(i) = it.next().and_then(|x| x.parse().ok()) { c.mt_interval_s = core::cmp::max(60, i); }
                    if let Some(b) = it.next().and_then(|x| x.parse::<u8>().ok()) { c.mt_precision_bits = b.clamp(1, 32); }
                    self.compat.set_position_config(c, p.now_ms());
                    storage::save_position_cfg(p.storage(), &self.map, &c);
                }
                "mc" => {
                    c.mc_share = a1 == "on";
                    self.compat.set_position_config(c, p.now_ms());
                    storage::save_position_cfg(p.storage(), &self.map, &c);
                }
                _ => match (a0.parse::<f64>(), a1.parse::<f64>()) {
                    (Ok(la), Ok(lo)) => self.compat.set_my_position((la * 1e7) as i32, (lo * 1e7) as i32, p.now_ms()),
                    _ => println!("usage: pos <lat> <lon> | pos mt on|off [interval_s] [bits] | pos mc on|off"),
                },
            }
            let c = self.compat.position_config();
            println!("pos: mt {} every {} s {} bits, mc {}", c.mt_broadcast, c.mt_interval_s, c.mt_precision_bits, c.mc_share);
        } else if text == "poweroff" {
            self.power_off_now = true;
        } else if text == "regs" {
            let r = self.radio.dump_regs();
            println!("regs {:04x?}", r);
        } else if let Some(arg) = text.strip_prefix("dm ") {
            // `dm mt <!hex8|num> <text>` / `dm mc <hex pubkey or prefix> <text>`:
            // a direct message through the same path as the app's SEND_TEXT.
            let mut it = arg.trim().splitn(3, ' ');
            let (net, dest, body) = (it.next().unwrap_or(""), it.next().unwrap_or(""), it.next().unwrap_or(""));
            let to = match net {
                "mt" => {
                    let d = dest.trim_start_matches('!');
                    u32::from_str_radix(d, 16).ok().filter(|_| dest.starts_with('!')).or_else(|| d.parse::<u32>().ok()).map(everymesh_companion::NodeId::Meshtastic)
                }
                "mc" => {
                    let b: Vec<u8> = (0..dest.len() / 2).filter_map(|i| u8::from_str_radix(dest.get(i * 2..i * 2 + 2)?, 16).ok()).collect();
                    if b.is_empty() { None } else { Some(everymesh_companion::NodeId::MeshCore(b)) }
                }
                _ => None,
            };
            match to {
                None => println!("usage: dm mt <!hex8|num> <text> | dm mc <hex key> <text>"),
                Some(to) => {
                    let req = everymesh_companion::Request::SendText { to, reliability: 1, text: alloc::string::String::from(body) };
                    let stats = self.radio.stats();
                    let (_, _, send) = self.companion.dispatch(req, &mut self.node, &self.model, &stats, self.model.battery_mv, (p.now_ms() - self.boot_ms) / 1000);
                    if let Some(fs) = send {
                        let mut r = [0u8; 32];
                        self.lbt_rng.fill_bytes(&mut r);
                        let ts = self.compat.now_unix(p.now_ms());
                        let enc = if fs.proto == everymesh_protocols::model::ProtocolId::MeshCore {
                            let pending_mc = &mut self.pending_mc;
                            self.compat.encode_meshcore_dm(&fs.to, &fs.text, ts, 0, p.now_ms(), r).map(|(f, code)| {
                                if let (Some(code), false) = (code, fs.text.starts_with("--dry")) {
                                    pending_mc.push(PendingMcDm { to: fs.to.clone(), text: fs.text.clone(), ts, attempt: 0, code, frame: f.clone(), handle: None, retry_at: u64::MAX });
                                }
                                f
                            })
                        } else {
                            self.compat.encode_text_to(fs.proto, &fs.to, &fs.text, p.now_ms(), r)
                        };
                        match enc {
                            Ok(f) => {
                                println!("dm {} to {}: {} B, head {:02x?}", fs.proto, fs.to, f.len(), &f[..f.len().min(16)]);
                                if fs.text.starts_with("--dry") {
                                    return;
                                }
                                if let everymesh_protocols::model::IdentityRef::Meshtastic(to) = fs.to {
                                    let id = u32::from_le_bytes([f[8], f[9], f[10], f[11]]);
                                    self.pending_dms.push(PendingDm { id, to, frame: f.clone(), handle: None, sends: 1, retry_at: u64::MAX });
                                }
                                self.txq.push(TxItem { proto: fs.proto, frame: f, due: p.now_ms(), relay: false, key: None, handle: None, what: "dm" });
                            }
                            Err(e) => println!("dm encode error {}", e),
                        }
                    }
                }
            }
        } else if let Some(msg) = text.strip_prefix("csend ") {
            // `csend [mt|mc] <text>`; without a network: the
            // current one, or both while scanning.
            let msg = msg.trim();
            let (targets, body): (&[everymesh_protocols::model::ProtocolId], &str) = if let Some(t) = msg.strip_prefix("mt ") {
                (&[everymesh_protocols::model::ProtocolId::Meshtastic], t)
            } else if let Some(t) = msg.strip_prefix("mc ") {
                (&[everymesh_protocols::model::ProtocolId::MeshCore], t)
            } else {
                match self.compat.mode {
                    Some(everymesh_protocols::model::ProtocolId::MeshCore) => (&[everymesh_protocols::model::ProtocolId::MeshCore], msg),
                    Some(_) => (&[everymesh_protocols::model::ProtocolId::Meshtastic], msg),
                    None => (&[everymesh_protocols::model::ProtocolId::Meshtastic, everymesh_protocols::model::ProtocolId::MeshCore], msg),
                }
            };
            for pid in targets {
                let mut r = [0u8; 32];
                self.lbt_rng.fill_bytes(&mut r);
                match self.compat.encode_text(*pid, body.trim(), p.now_ms(), r) {
                    Ok(f) => self.txq.push(TxItem { proto: *pid, frame: f, due: p.now_ms(), relay: false, key: None, handle: None, what: "text" }),
                    Err(e) => println!("encode error {}", e),
                }
            }
        } else if text == "repeat" || text.starts_with("repeat ") {
            // `repeat [mt|mc on|off]`
            let mut it = text.split_whitespace().skip(1);
            if let (Some(net), Some(v)) = (it.next(), it.next()) {
                let pid = match net {
                    "mt" | "meshtastic" => Some(everymesh_protocols::model::ProtocolId::Meshtastic),
                    "mc" | "meshcore" => Some(everymesh_protocols::model::ProtocolId::MeshCore),
                    _ => None,
                };
                let on = match v {
                    "on" | "1" => Some(true),
                    "off" | "0" => Some(false),
                    _ => None,
                };
                match (pid, on) {
                    (Some(pid), Some(on)) => {
                        if pid == everymesh_protocols::model::ProtocolId::Meshtastic { self.repeat_cfg.meshtastic = on } else { self.repeat_cfg.meshcore = on }
                        apply_repeat(&mut self.compat, &self.repeat_cfg);
                        storage::save_repeat(p.storage(), &self.map, &self.repeat_cfg);
                    }
                    _ => println!("usage: repeat [mt|mc on|off]"),
                }
            }
            let used = self.duty.used(p.now_ms());
            println!(
                "repeat: mt {} mc {} | relays queued {} sent {} cancelled {} | acks {} | dups {} | queue {} dropped {} | airtime {} s in the last hour ({}.{} %, cap {} %)",
                if self.compat.repeat(everymesh_protocols::model::ProtocolId::Meshtastic) { "on" } else { "off" },
                if self.compat.repeat(everymesh_protocols::model::ProtocolId::MeshCore) { "on" } else { "off" },
                self.compat.relays_queued, self.relays_sent, self.tx_cancelled, self.compat.acks_queued, self.compat.duplicates, self.txq.len(), self.tx_dropped,
                used / 1000, used / 36_000, (used / 3_600) % 10, self.compat.duty_percent()
            );
        } else if text == "radio" || text.starts_with("radio ") {
            // `radio` / `radio reset` / `radio mt freq 869.075` ...: same path as SET_RADIO.
            let args = text[5..].trim();
            if args.is_empty() {
                print_radio(&self.compat);
            } else {
                match radio_console(&self.compat, args) {
                    Ok(c) => self.console_actions.push(companion::CompanionAction::SetRadio(c)),
                    Err(e) => println!("radio: {}", e),
                }
            }
        } else if text == "advert" {
            self.announce_now = true;
        } else if text == "cadtest" {
            // False-positive rate of the CAD probes at idle.
            for (pid, fp) in self.foreign.iter() {
                for sym in [1u8, 2, 4, 8] {
                    let mut hits = 0;
                    for _ in 0..100 {
                        if self.radio.cad_probe_symbols(fp, sym).unwrap_or(false) {
                            hits += 1;
                        }
                    }
                    println!("cadtest {} {} symbols: {}/100 hits", pid, sym, hits);
                }
            }
            // MeshCore probes from Meshtastic receive, like the scan loop does.
            for wait in [0u32, 2, 10] {
                let mut hits = 0;
                for _ in 0..50 {
                    let _ = self.radio.retune(&self.mt_profile);
                    p.delay_ms(wait);
                    if self.radio.cad_probe_symbols(&self.mc_profile, MC_CAD_SYMBOLS).unwrap_or(false) {
                        hits += 1;
                    }
                }
                println!("cadtest meshcore {} symbols after Meshtastic RX (wait {} ms): {}/50 hits", MC_CAD_SYMBOLS, wait, hits);
            }
            self.mc_lock = None;
            let _ = self.radio.configure(&self.home).and_then(|_| self.radio.start_receive());
            self.home_since = p.now_ms();
        } else if text == "wifi" || text.starts_with("wifi ") {
            // `wifi <ssid> <password>` (ssid may be "quoted"), `wifi off`, `wifi`.
            p.wifi_console(text[4..].trim());
        } else if text == "screen" || text.starts_with("screen ") {
            // `screen [seconds]`: OLED auto-off timeout, 0 = never.
            if let Some(arg) = text.split_whitespace().nth(1) {
                match arg.parse::<u16>() {
                    Ok(v) => {
                        self.model.screen_timeout_s = v as u32;
                        self.model.last_activity = p.now_ms();
                        storage::save_screen_timeout(p.storage(), &self.map, self.model.screen_timeout_s);
                    }
                    Err(_) => println!("usage: screen [seconds 0..65535, 0 = never off]"),
                }
            }
            if self.model.screen_timeout_s == 0 {
                println!("screen: auto-off never, now {}", if self.model.screen_on { "on" } else { "off" });
            } else {
                println!("screen: auto-off after {} s, now {}", self.model.screen_timeout_s, if self.model.screen_on { "on" } else { "off" });
            }
        } else if text == "ui" {
            // Dump what the screens show (for tests without eyes on the OLED).
            let st = self.radio.stats();
            println!("ui: screen {:?} battery {:?} compat {:?} scan {} (probes {} hits {} frames {} rearms {} skips {}) radio preambles {} headers {} rx {}", self.ui.screen, self.model.battery_mv, self.model.compat, self.scan, self.scan_probes, self.scan_hits, self.scan_frames, self.rearms, self.scan_skips, st.preambles, st.headers, st.rx_frames);
            for n in self.model.nodes.iter() {
                println!("ui node: {:?} {} rssi {} {:?} hops {} sleeping {} anchor {}", n.proto, n.name, n.rssi, n.sec, n.hops, n.sleeping, n.anchor);
            }
            for m in self.model.msgs.iter() {
                println!("ui msg: {:?} {} [{}] {:?} unread {}: {}", m.proto, m.from, m.channel, m.sec, m.unread, m.text);
            }
            for n in self.model.nets.iter() {
                println!("ui net: {:?} {} nodes {} rssi {} frames {}", n.proto, n.name, n.nodes, n.rssi, n.frames);
            }
        } else {
            handled = false;
        }
        if !handled {
            let stats = self.radio.stats();
            let mut out = ConsoleOut(p);
            self.console.feed(text.as_bytes(), &mut self.node, stats, &mut out);
            self.console.feed(b"\n", &mut self.node, stats, &mut out);
        }
    }

    /// One companion action (app link, HTTP or console).
    fn companion_action<P: Platform>(&mut self, p: &mut P, a: companion::CompanionAction, now: u64) {
        match a {
            companion::CompanionAction::None => {}
            companion::CompanionAction::SetMode(m) => {
                let m = if m == Mode::Native { Mode::Scan } else { m };
                self.settings.mode = m;
                storage::save_settings(p.storage(), &self.map, &self.settings);
                self.set_mode_proto(mode_proto(m));
                self.home = self.compat.home_profile(self.compat.mode);
                self.mc_lock = None;
                match self.radio.configure(&self.home).and_then(|_| self.radio.start_receive()) {
                    Ok(()) => println!("compat {:?} scan {}: radio {}", self.compat.mode, self.scan, self.home),
                    Err(e) => println!("radio error {:?}", e),
                }
            }
            companion::CompanionAction::Announce => self.announce_now = true,
            companion::CompanionAction::Reboot => p.reboot(),
            companion::CompanionAction::SetTime(unix) => self.compat.set_time(unix, now),
            companion::CompanionAction::SetName(name) => {
                self.model.name = ui::fit(&name, 16);
                self.compat.set_name(&name);
                self.companion.set_identities(&self.compat);
                self.settings.name = name.clone();
                storage::save_settings(p.storage(), &self.map, &self.settings);
                println!("name: {}", name);
            }
            companion::CompanionAction::GetSettings => self.companion.settings(&self.settings),
            // EveryMesh is off the air: position and profile photo
            // are accepted but not broadcast.
            companion::CompanionAction::SetPosition(lat, lon) => {
                self.compat.set_my_position(lat, lon, now);
                let c = self.compat.position_config();
                println!("[position] {} {} from the app (Meshtastic broadcast {}, MeshCore adverts {})", lat, lon, c.mt_broadcast, c.mc_share);
            }
            companion::CompanionAction::GetPositionConfig => self.companion.position_cfg_info(self.compat.position_config()),
            companion::CompanionAction::SetPositionConfig(c) => {
                self.compat.set_position_config(c, now);
                storage::save_position_cfg(p.storage(), &self.map, &c);
                println!("[position] settings: mt {} every {} s, {} bits; mc share {}", c.mt_broadcast, c.mt_interval_s, c.mt_precision_bits, c.mc_share);
                self.companion.position_cfg_info(c);
            }
            companion::CompanionAction::GetBatteryCal => {
                let raw = self.vbat_filtered.unwrap_or(0.0).clamp(0.0, u16::MAX as f32) as u16;
                self.companion.battery_cal_info(self.battery_cal_permille, raw, self.model.battery_display_mode);
            }
            companion::CompanionAction::SetBatteryCal(permille, display_mode) => {
                self.battery_cal_permille = permille;
                self.model.battery_display_mode = display_mode.min(1);
                storage::save_battery_cal(p.storage(), &self.map, permille, self.model.battery_display_mode);
                if let Some(v) = self.vbat_filtered {
                    let cal_mv = v * (permille as f32 / 1000.0);
                    self.model.battery_mv = if cal_mv >= ui::NO_BATTERY_MV as f32 { Some(cal_mv as u32) } else { None };
                }
                let raw = self.vbat_filtered.unwrap_or(0.0).clamp(0.0, u16::MAX as f32) as u16;
                println!("battery: cal {}‰ mode {} (raw {} mV, cal {:?} mV)", permille, self.model.battery_display_mode, raw, self.model.battery_mv);
                self.companion.battery_cal_info(permille, raw, self.model.battery_display_mode);
            }
            companion::CompanionAction::TracePath(path) => {
                let mut r = [0u8; 32];
                self.lbt_rng.fill_bytes(&mut r);
                match self.compat.meshcore_trace(&path, now, r) {
                    Some((f, tag)) => {
                        let target = everymesh_companion::NodeId::MeshCore(path.last().map(|h| alloc::vec![*h]).unwrap_or_default());
                        self.pending_traces.push(PendingTrace { proto: everymesh_protocols::model::ProtocolId::MeshCore, key: tag, target, started: now });
                        self.txq.push(TxItem { proto: everymesh_protocols::model::ProtocolId::MeshCore, frame: f, due: now, relay: false, key: None, handle: None, what: "trace" });
                    }
                    None => self.companion.trace_result(everymesh_companion::Proto::MeshCore, everymesh_companion::NodeId::MeshCore(Vec::new()), false, 0, Vec::new(), Vec::new()),
                }
            }
            companion::CompanionAction::TraceMeshtastic(to) => {
                let mut r = [0u8; 32];
                self.lbt_rng.fill_bytes(&mut r);
                match start_meshtastic_trace(&mut self.compat, to, now, r) {
                    Some((f, id)) => {
                        self.pending_traces.push(PendingTrace { proto: everymesh_protocols::model::ProtocolId::Meshtastic, key: id, target: everymesh_companion::NodeId::Meshtastic(to), started: now });
                        self.txq.push(TxItem { proto: everymesh_protocols::model::ProtocolId::Meshtastic, frame: f, due: now, relay: false, key: None, handle: None, what: "traceroute" });
                    }
                    None => self.companion.trace_result(everymesh_companion::Proto::Meshtastic, everymesh_companion::NodeId::Meshtastic(to), false, 0, Vec::new(), Vec::new()),
                }
            }
            companion::CompanionAction::GetRepeat => {
                let air = self.duty.used(p.now_ms());
                self.companion.repeat_info(self.repeat_cfg, self.relays_sent, self.tx_dropped, (air * 1000 / 3_600_000) as u16);
            }
            companion::CompanionAction::SetRepeat(c) => {
                self.repeat_cfg = c;
                apply_repeat(&mut self.compat, &self.repeat_cfg);
                storage::save_repeat(p.storage(), &self.map, &self.repeat_cfg);
                println!("repeat: settings from app: mt {} mc {} mc txdelay {:.2} direct {:.2} mt x{:.2}", c.meshtastic, c.meshcore, c.mc_tx_delay_x100 as f32 / 100.0, c.mc_direct_tx_delay_x100 as f32 / 100.0, c.mt_delay_x100 as f32 / 100.0);
            }
            companion::CompanionAction::SetRadio(c) => {
                // Persist, apply, retune and recompute the scan timings; no reboot.
                storage::save_radio(p.storage(), &self.map, &c);
                let rpt_before = { let m = self.compat.radio().meshcore; m.repeater.then_some((m.repeater_name, m.repeater_public_key)) };
                self.compat.apply_radio(c);
                let rpt_after = { let m = self.compat.radio().meshcore; m.repeater.then_some((m.repeater_name, m.repeater_public_key)) };
                // Repeater identity switched on or renamed: advertise it now.
                if rpt_after.is_some() && rpt_after != rpt_before {
                    self.announce_now = true;
                }
                self.mt_profile = self.compat.profile(everymesh_protocols::model::ProtocolId::Meshtastic);
                self.mc_profile = self.compat.profile(everymesh_protocols::model::ProtocolId::MeshCore);
                (self.mc_head_ms, self.mc_header_by, self.mc_frame_max) = mc_lock_timings(&self.mc_profile);
                self.foreign = [(everymesh_protocols::model::ProtocolId::Meshtastic, self.mt_profile), (everymesh_protocols::model::ProtocolId::MeshCore, self.mc_profile)];
                self.home = self.compat.home_profile(self.compat.mode);
                self.mc_lock = None;
                self.home_busy_since = 0;
                self.radio.clear_preamble_seen();
                if let Err(e) = self.radio.configure(&self.home).and_then(|_| self.radio.start_receive()) {
                    println!("radio error {:?}", e);
                }
                self.home_since = p.now_ms();
                self.companion.set_radio(&self.compat);
                self.companion.radio_info();
                ui_net_names(&mut self.model, &self.compat);
                print_radio(&self.compat);
            }
            companion::CompanionAction::AddPeer(k) => {
                if self.compat.add_meshcore_peer(&k) {
                    println!("[MeshCore] contact key {:02x}{:02x}{:02x}{:02x}.. added", k[0], k[1], k[2], k[3]);
                }
            }
            companion::CompanionAction::SetSettings(st) => {
                println!("settings: {:?} (saving, rebooting)", st);
                storage::save_settings(p.storage(), &self.map, &st);
                // Let the END frame go out before restarting.
                let mut reboot_at = p.now_ms() + 1500;
                while p.now_ms() < reboot_at {
                    if self.tx_pending.is_empty() && self.companion.has_outgoing() {
                        self.tx_pending = self.companion.take_outgoing();
                    }
                    if !self.tx_pending.is_empty() {
                        let n = self.tx_pending.len().min(p.link().max_notify());
                        let _ = p.link().poll(Some(&self.tx_pending[..n]));
                        self.tx_pending.drain(..n);
                    } else {
                        let _ = p.link().poll(None);
                        reboot_at = reboot_at.min(p.now_ms() + 300);
                    }
                }
                p.reboot();
            }
        }
    }

    /// A text the app (or HTTP) asked to send on Meshtastic / MeshCore.
    fn foreign_send(&mut self, fs: companion::ForeignSend, now: u64) {
        let mut r = [0u8; 32];
        self.lbt_rng.fill_bytes(&mut r);
        // Unknown PKI key: send our NodeInfo asking for theirs first,
        // like stock nodes; this DM goes out channel-encrypted.
        if let everymesh_protocols::model::IdentityRef::Meshtastic(n) = fs.to {
            if !self.compat.has_meshtastic_peer(n) {
                if let Some(f) = self.compat.meshtastic_nodeinfo_to(n, true, now, r) {
                    self.txq.push(TxItem { proto: fs.proto, frame: f, due: now, relay: false, key: None, handle: None, what: "nodeinfo request" });
                }
                r.rotate_left(12);
            }
        }
        // MeshCore DM: encoded with an attempt counter, ACK awaited.
        if fs.proto == everymesh_protocols::model::ProtocolId::MeshCore && !fs.to.is_broadcast() {
            let ts = self.compat.now_unix(now);
            match self.compat.encode_meshcore_dm(&fs.to, &fs.text, ts, 0, now, r) {
                Ok((f, code)) => {
                    if let Some(code) = code {
                        self.pending_mc.push(PendingMcDm { to: fs.to.clone(), text: fs.text.clone(), ts, attempt: 0, code, frame: f.clone(), handle: Some(fs.handle), retry_at: u64::MAX });
                    }
                    self.txq.push(TxItem { proto: fs.proto, frame: f, due: now, relay: false, key: None, handle: Some(fs.handle), what: "dm" });
                }
                Err(e) => {
                    println!("[companion] encode error {}", e);
                    self.companion.foreign_sent(fs.handle, false);
                }
            }
            return;
        }
        match self.compat.encode_text_to(fs.proto, &fs.to, &fs.text, now, r) {
            // Reported to the app once it is on air.
            Ok(f) => {
                if let everymesh_protocols::model::IdentityRef::Meshtastic(to) = fs.to {
                    if f.len() >= 16 {
                        let id = u32::from_le_bytes([f[8], f[9], f[10], f[11]]);
                        self.pending_dms.push(PendingDm { id, to, frame: f.clone(), handle: Some(fs.handle), sends: 1, retry_at: u64::MAX });
                    }
                }
                self.txq.push(TxItem { proto: fs.proto, frame: f, due: now, relay: false, key: None, handle: Some(fs.handle), what: "text" })
            }
            Err(e) => {
                println!("[companion] encode error {}", e);
                self.companion.foreign_sent(fs.handle, false);
            }
        }
    }
}
