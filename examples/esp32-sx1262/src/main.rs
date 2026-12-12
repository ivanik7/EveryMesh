//! EveryMesh node on a Heltec WiFi LoRa 32 V3 (ESP32-S3 + SX1262).
//!
//! Pin map (Heltec V3): SCK 9, MISO 11, MOSI 10, NSS 8, RST 12, BUSY 13,
//! DIO1 14. Serial console on UART0 (USB). The identity seed lives in the
//! last flash sector; the first boot generates it from the hardware RNG.
//!
//! Build: see docs/HARDWARE.md ("Building the examples").
//!
//! EveryMesh's own protocol is off the air. The node keeps its identity seed
//! (the MeshCore and Meshtastic identities derive from it) and time-shares
//! one radio between Meshtastic and MeshCore (see "Scan"). Both networks'
//! radio settings come from the app (GET_RADIO / SET_RADIO, flash record at
//! `RADIO_ADDR`); stock defaults when none is saved.
#![no_std]
#![no_main]

extern crate alloc;

#[path = "../../common/companion.rs"]
mod companion;
#[path = "../../common/console.rs"]
mod console;
#[path = "../../common/ui.rs"]
mod ui;
#[path = "../../common/compat.rs"]
mod compat;
#[path = "../../common/wifi.rs"]
mod wifi;
#[path = "../../common/http_api.rs"]
mod http_api;

use alloc::vec::Vec;

use embedded_hal_bus::spi::ExclusiveDevice;
use embedded_storage::{ReadStorage, Storage};
use esp_backtrace as _;
use esp_hal::delay::Delay;
use esp_hal::gpio::{Input, Level, Output, Pull};
use esp_hal::rng::Rng;
use esp_hal::spi::master::{Config as SpiConfig, Spi};
use esp_hal::spi::Mode as SpiMode;
use esp_hal::time::RateExtU32;
use esp_hal::uart::Uart;
use esp_hal::Blocking;
use bleps::ad_structure::{create_advertising_data, AdStructure, BR_EDR_NOT_SUPPORTED, LE_GENERAL_DISCOVERABLE};
use bleps::attribute_server::{AttributeServer, NotificationData, WorkResult};
use bleps::{gatt, Ble, HciConnector};
use esp_wifi::ble::controller::BleConnector;
use esp_println::println;
use esp_storage::FlashStorage;
use everymesh_core::identity::Identity;
use everymesh_core::node::{Node, NodeConfig, NodeEvent};
use everymesh_core::platform::rng_from_seed;
use everymesh_core::radio::{LoRaProfile, Radio};
use everymesh_radio_sx126x::{BoardConfig, Sx126x};
use rand_core::RngCore;

/// Diagnostic build switch: BLE advertising (radio activity of the ESP32).
const BLE_ADVERTISE: bool = true;

/// Where the 32 byte identity seed is stored (last 4 KiB sector of 8 MiB).
const SEED_ADDR: u32 = 0x7F_F000;
const SEED_MAGIC: &[u8; 4] = b"MSS1";

/// Settings record (same sector as the seed, after it):
/// "MSC1" | role | profile | tx_power | mode | beacon_s:u16le | name_len | name[31].
/// An older "MSN1" name-only record is still read.
const SETTINGS_ADDR: u32 = SEED_ADDR + 0x100;
const SETTINGS_MAGIC: &[u8; 4] = b"MSC1";
const NAME_MAGIC: &[u8; 4] = b"MSN1";

use everymesh_companion::{Mode, Settings};

fn default_settings(addr: &everymesh_core::identity::Address) -> Settings {
    Settings { name: alloc::format!("EveryMesh-{:02X}{:02X}", addr.0[6], addr.0[7]), role: 0, profile: 0, tx_power_dbm: 14, mode: Mode::Scan, beacon_interval_s: 120 }
}

fn load_settings(flash: &mut FlashStorage, addr: &everymesh_core::identity::Address) -> Settings {
    let mut d = default_settings(addr);
    let mut buf = [0u8; 42];
    if flash.read(SETTINGS_ADDR, &mut buf).is_err() {
        return d;
    }
    if &buf[..4] == SETTINGS_MAGIC {
        d.role = buf[4].min(2);
        d.profile = buf[5].min(3);
        d.tx_power_dbm = buf[6] as i8;
        d.mode = Mode::from_u8(buf[7]).unwrap_or(Mode::Scan);
        d.beacon_interval_s = u16::from_le_bytes([buf[8], buf[9]]).clamp(30, 3600);
        let n = (buf[10] as usize).min(31);
        if let Ok(name) = core::str::from_utf8(&buf[11..11 + n]) {
            if !name.trim().is_empty() {
                d.name = alloc::string::String::from(name);
            }
        }
    } else if &buf[..4] == NAME_MAGIC {
        let n = (buf[4] as usize).min(31);
        if let Ok(name) = core::str::from_utf8(&buf[5..5 + n]) {
            d.name = alloc::string::String::from(name);
        }
    }
    d
}

fn save_settings(flash: &mut FlashStorage, st: &Settings) {
    let mut buf = [0xFFu8; 42];
    buf[..4].copy_from_slice(SETTINGS_MAGIC);
    buf[4] = st.role;
    buf[5] = st.profile;
    buf[6] = st.tx_power_dbm as u8;
    buf[7] = st.mode as u8;
    buf[8..10].copy_from_slice(&st.beacon_interval_s.to_le_bytes());
    // Cut on a char boundary: a split Cyrillic letter would fail UTF-8
    // validation in load_settings and lose the whole name.
    let mut n = st.name.len().min(31);
    while n > 0 && !st.name.is_char_boundary(n) {
        n -= 1;
    }
    buf[10] = n as u8;
    buf[11..11 + n].copy_from_slice(&st.name.as_bytes()[..n]);
    if let Err(e) = flash.write(SETTINGS_ADDR, &buf) {
        log::warn!("settings save failed {:?}", e);
    }
}

/// Repeater flags (own record, the settings record has no spare byte):
/// Repeater settings: "MSR2" | flags (bit 0 Meshtastic, bit 1 MeshCore) |
/// mc_tx_delay_x100:u16le | mc_direct_tx_delay_x100:u16le | mt_delay_x100:u16le.
/// The older "MSR1" | flags record is still read. Missing = defaults.
const REPEAT_ADDR: u32 = SEED_ADDR + 0x300;
const REPEAT_MAGIC: &[u8; 4] = b"MSR2";
const REPEAT_MAGIC_V1: &[u8; 4] = b"MSR1";

fn load_repeat(flash: &mut FlashStorage) -> everymesh_companion::RepeatConfig {
    let mut c = everymesh_companion::RepeatConfig::default();
    let mut buf = [0u8; 11];
    if flash.read(REPEAT_ADDR, &mut buf).is_ok() {
        if &buf[..4] == REPEAT_MAGIC || &buf[..4] == REPEAT_MAGIC_V1 {
            c.meshtastic = buf[4] & 1 != 0;
            c.meshcore = buf[4] & 2 != 0;
        }
        if &buf[..4] == REPEAT_MAGIC {
            c.mc_tx_delay_x100 = u16::from_le_bytes([buf[5], buf[6]]);
            c.mc_direct_tx_delay_x100 = u16::from_le_bytes([buf[7], buf[8]]);
            c.mt_delay_x100 = u16::from_le_bytes([buf[9], buf[10]]);
        }
    }
    c
}

fn save_repeat(flash: &mut FlashStorage, c: &everymesh_companion::RepeatConfig) {
    let mut buf = [0u8; 11];
    buf[..4].copy_from_slice(REPEAT_MAGIC);
    buf[4] = u8::from(c.meshtastic) | (u8::from(c.meshcore) << 1);
    buf[5..7].copy_from_slice(&c.mc_tx_delay_x100.to_le_bytes());
    buf[7..9].copy_from_slice(&c.mc_direct_tx_delay_x100.to_le_bytes());
    buf[9..11].copy_from_slice(&c.mt_delay_x100.to_le_bytes());
    if let Err(e) = flash.write(REPEAT_ADDR, &buf) {
        log::warn!("repeat settings save failed {:?}", e);
    }
}

/// MeshCore peer keys (adverts heard + app contacts), so direct messages
/// still decrypt after a reboot. Own sector (the seed sector is full of
/// small records): "MSK1" | count:u8 | count x 32-byte keys (oldest first).
const PEERS_ADDR: u32 = 0x7F_E000;
const PEERS_MAGIC: &[u8; 4] = b"MSK1";
const PEERS_SAVE_MIN_INTERVAL_MS: u64 = 60_000;

fn load_peers(flash: &mut FlashStorage) -> Vec<[u8; 32]> {
    let mut head = [0u8; 5];
    let mut out = Vec::new();
    if flash.read(PEERS_ADDR, &mut head).is_ok() && &head[..4] == PEERS_MAGIC {
        let n = (head[4] as usize).min(64);
        let mut buf = alloc::vec![0u8; n * 32];
        if flash.read(PEERS_ADDR + 5, &mut buf).is_ok() {
            for c in buf.chunks_exact(32) {
                let mut k = [0u8; 32];
                k.copy_from_slice(c);
                out.push(k);
            }
        }
    }
    out
}

fn save_peers(flash: &mut FlashStorage, keys: &[[u8; 32]]) {
    let n = keys.len().min(64);
    let mut buf = alloc::vec![0u8; 5 + n * 32];
    buf[..4].copy_from_slice(PEERS_MAGIC);
    buf[4] = n as u8;
    for (i, k) in keys[keys.len() - n..].iter().enumerate() {
        buf[5 + i * 32..5 + (i + 1) * 32].copy_from_slice(k);
    }
    if let Err(e) = flash.write(PEERS_ADDR, &buf) {
        log::warn!("peer keys save failed {:?}", e);
    }
}

/// Meshtastic PKI keys of other nodes (learned from their NodeInfo), so
/// PKI direct messages still work after a reboot. Own sector:
/// "MTK1" | count:u8 | count x (node num u32le, 32-byte key).
const MT_PEERS_ADDR: u32 = 0x7F_D000;
const MT_PEERS_MAGIC: &[u8; 4] = b"MTK1";

fn load_mt_peers(flash: &mut FlashStorage) -> Vec<(u32, [u8; 32])> {
    let mut head = [0u8; 5];
    let mut out = Vec::new();
    if flash.read(MT_PEERS_ADDR, &mut head).is_ok() && &head[..4] == MT_PEERS_MAGIC {
        let n = (head[4] as usize).min(64);
        let mut buf = alloc::vec![0u8; n * 36];
        if flash.read(MT_PEERS_ADDR + 5, &mut buf).is_ok() {
            for c in buf.chunks_exact(36) {
                let num = u32::from_le_bytes([c[0], c[1], c[2], c[3]]);
                let mut k = [0u8; 32];
                k.copy_from_slice(&c[4..]);
                out.push((num, k));
            }
        }
    }
    out
}

fn save_mt_peers(flash: &mut FlashStorage, keys: &[(u32, [u8; 32])]) {
    let n = keys.len().min(64);
    let mut buf = alloc::vec![0u8; 5 + n * 36];
    buf[..4].copy_from_slice(MT_PEERS_MAGIC);
    buf[4] = n as u8;
    for (i, (num, k)) in keys[keys.len() - n..].iter().enumerate() {
        let o = 5 + i * 36;
        buf[o..o + 4].copy_from_slice(&num.to_le_bytes());
        buf[o + 4..o + 36].copy_from_slice(k);
    }
    if let Err(e) = flash.write(MT_PEERS_ADDR, &buf) {
        log::warn!("meshtastic keys save failed {:?}", e);
    }
}

/// Start a Meshtastic traceroute (frame to transmit, request packet id).
fn start_meshtastic_trace(compat: &mut compat::Compat, to: u32, now: u64, r: [u8; 32]) -> Option<(Vec<u8>, u32)> {
    compat.meshtastic_traceroute(to, now, r)
}

/// Position sharing settings: "MSP1" | flags | interval_s:u32le | precision.
const POSITION_ADDR: u32 = SEED_ADDR + 0x400;
const POSITION_MAGIC: &[u8; 4] = b"MSP1";

fn load_position_cfg(flash: &mut FlashStorage) -> everymesh_companion::PositionConfig {
    let mut b = [0u8; 10];
    let mut c = everymesh_companion::PositionConfig::default();
    if flash.read(POSITION_ADDR, &mut b).is_ok() && &b[..4] == POSITION_MAGIC {
        c.mt_broadcast = b[4] & 1 != 0;
        c.mc_share = b[4] & 2 != 0;
        c.mt_interval_s = u32::from_le_bytes([b[5], b[6], b[7], b[8]]).max(60);
        c.mt_precision_bits = b[9].clamp(1, 32);
    }
    c
}

fn save_position_cfg(flash: &mut FlashStorage, c: &everymesh_companion::PositionConfig) {
    let mut b = [0u8; 10];
    b[..4].copy_from_slice(POSITION_MAGIC);
    b[4] = u8::from(c.mt_broadcast) | (u8::from(c.mc_share) << 1);
    b[5..9].copy_from_slice(&c.mt_interval_s.to_le_bytes());
    b[9] = c.mt_precision_bits;
    if let Err(e) = flash.write(POSITION_ADDR, &b) {
        log::warn!("position settings save failed {:?}", e);
    }
}

/// Push repeater settings into the radio layer.
fn apply_repeat(compat: &mut compat::Compat, c: &everymesh_companion::RepeatConfig) {
    compat.set_repeat(everymesh_protocols::model::ProtocolId::Meshtastic, c.meshtastic);
    compat.set_repeat(everymesh_protocols::model::ProtocolId::MeshCore, c.meshcore);
    compat.set_mc_delay_factors(c.mc_tx_delay_x100, c.mc_direct_tx_delay_x100);
    compat.set_mt_delay_factor(c.mt_delay_x100);
}

/// Radio / network settings of both networks (own sector):
/// "MRC1" | len:u16le | RADIO companion frame (0xAA | len | 0x94 | RadioConfig,
/// docs/COMPANION_EXTENSIONS.md) | fnv1a32(frame):u32le. Missing / invalid record
/// = stock defaults (`compat::default_radio`). A new layout gets a new magic.
const RADIO_ADDR: u32 = 0x7F_C000;
const RADIO_MAGIC: &[u8; 4] = b"MRC1";
const RADIO_MAX_LEN: usize = 1024;

fn fnv1a32(b: &[u8]) -> u32 {
    b.iter().fold(0x811c_9dc5u32, |h, &x| (h ^ x as u32).wrapping_mul(0x0100_0193))
}

fn load_radio(flash: &mut FlashStorage) -> Option<everymesh_companion::RadioConfig> {
    let mut head = [0u8; 6];
    flash.read(RADIO_ADDR, &mut head).ok()?;
    if &head[..4] != RADIO_MAGIC {
        return None;
    }
    let n = u16::from_le_bytes([head[4], head[5]]) as usize;
    if !(3..=RADIO_MAX_LEN).contains(&n) {
        return None;
    }
    let mut buf = alloc::vec![0u8; n + 4];
    flash.read(RADIO_ADDR + 6, &mut buf).ok()?;
    let (frame, sum) = buf.split_at(n);
    if fnv1a32(frame) != u32::from_le_bytes([sum[0], sum[1], sum[2], sum[3]]) {
        return None;
    }
    match everymesh_companion::Response::decode(&frame[3..]).ok()? {
        everymesh_companion::Response::Radio(c) if compat::validate_radio(&c).is_ok() => Some(c),
        _ => None,
    }
}

fn save_radio(flash: &mut FlashStorage, c: &everymesh_companion::RadioConfig) {
    let frame = everymesh_companion::Response::Radio(c.clone()).encode();
    if frame.len() > RADIO_MAX_LEN {
        log::warn!("radio settings too large to save");
        return;
    }
    let mut buf = Vec::with_capacity(frame.len() + 10);
    buf.extend_from_slice(RADIO_MAGIC);
    buf.extend_from_slice(&(frame.len() as u16).to_le_bytes());
    buf.extend_from_slice(&frame);
    buf.extend_from_slice(&fnv1a32(&frame).to_le_bytes());
    if let Err(e) = flash.write(RADIO_ADDR, &buf) {
        log::warn!("radio settings save failed {:?}", e);
    }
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

/// Screen auto-off timeout (own record, settings has no spare byte):
/// "MSD1" | seconds:u16le (0 = never). Missing record = `SCREEN_TIMEOUT_DEFAULT_S`.
const SCREEN_ADDR: u32 = SEED_ADDR + 0x380;
const SCREEN_MAGIC: &[u8; 4] = b"MSD1";
const SCREEN_TIMEOUT_DEFAULT_S: u32 = 60;
/// Wake the screen for `WAKE_ON_MESSAGE_MS` when a text arrives while it is off.
const WAKE_ON_MESSAGE: bool = true;
const WAKE_ON_MESSAGE_MS: u64 = 10_000;

fn load_screen_timeout(flash: &mut FlashStorage) -> u32 {
    let mut buf = [0u8; 6];
    if flash.read(SCREEN_ADDR, &mut buf).is_ok() && &buf[..4] == SCREEN_MAGIC {
        return u16::from_le_bytes([buf[4], buf[5]]) as u32;
    }
    SCREEN_TIMEOUT_DEFAULT_S
}

fn save_screen_timeout(flash: &mut FlashStorage, s: u32) {
    let mut buf = [0u8; 6];
    buf[..4].copy_from_slice(SCREEN_MAGIC);
    buf[4..].copy_from_slice(&(s.min(u16::MAX as u32) as u16).to_le_bytes());
    if let Err(e) = flash.write(SCREEN_ADDR, &buf) {
        log::warn!("screen timeout save failed {:?}", e);
    }
}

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

fn now_ms() -> u64 {
    esp_hal::time::now().duration_since_epoch().to_millis()
}

/// ESP-IDF NVS partition of the original EveryMesh firmware (see
/// docs/research/ORIGINAL_FIRMWARE_NOTES.md): if it still holds the
/// `everymesh/ed25519_sk` key, the node keeps its original identity.
const NVS_ADDR: u32 = 0x9000;
const NVS_LEN: usize = 0x6000;

fn load_or_create_seed(flash: &mut FlashStorage, rng: &mut Rng) -> [u8; 32] {
    let mut buf = [0u8; 36];
    let _ = flash.read(SEED_ADDR, &mut buf);
    if &buf[..4] == SEED_MAGIC {
        let mut s = [0u8; 32];
        s.copy_from_slice(&buf[4..]);
        return s;
    }
    let mut nvs = alloc::vec![0u8; NVS_LEN];
    if flash.read(NVS_ADDR, &mut nvs).is_ok() {
        if let Some(s) = everymesh_core::platform::nvs::original_identity_seed(&nvs) {
            println!("identity: reusing the original EveryMesh firmware's Ed25519 key from NVS");
            return s;
        }
    }
    let mut s = [0u8; 32];
    rng.fill_bytes(&mut s);
    buf[..4].copy_from_slice(SEED_MAGIC);
    buf[4..].copy_from_slice(&s);
    let _ = flash.write(SEED_ADDR, &buf);
    s
}

#[esp_hal::main]
fn main() -> ! {
    let peripherals = esp_hal::init(esp_hal::Config::default().with_cpu_clock(esp_hal::clock::CpuClock::max()));
    esp_alloc::heap_allocator!(200 * 1024);
    // Wi-Fi + BLE coexistence needs a lot of heap: add the RAM the 2nd stage
    // bootloader used (dram2, 0x3FCDC700..0x3FCED710, free once we run).
    {
        #[link_section = ".dram2_uninit"]
        static mut HEAP2: core::mem::MaybeUninit<[u8; 64 * 1024]> = core::mem::MaybeUninit::uninit();
        unsafe {
            esp_alloc::HEAP.add_region(esp_alloc::HeapRegion::new(core::ptr::addr_of_mut!(HEAP2) as *mut u8, 64 * 1024, esp_alloc::MemoryCapability::Internal.into()));
        }
    }
    esp_println::logger::init_logger_from_env();

    let mut rng = Rng::new(peripherals.RNG);
    // BLE controller (esp-wifi) for the companion app link.
    let timg0 = esp_hal::timer::timg::TimerGroup::new(peripherals.TIMG0);
    let wifi_init = esp_wifi::init(timg0.timer0, rng, peripherals.RADIO_CLK).expect("esp-wifi init");
    let mut bluetooth = peripherals.BT;
    let mut flash = FlashStorage::new();
    let seed = load_or_create_seed(&mut flash, &mut rng);
    let identity = Identity::from_seed(&seed);
    let mut rng_seed = [0u8; 32];
    rng.fill_bytes(&mut rng_seed);

    let delay = Delay::new();

    // Radio.
    let spi = Spi::new(peripherals.SPI2, SpiConfig::default().with_frequency(8.MHz()).with_mode(SpiMode::_0))
        .expect("spi")
        .with_sck(peripherals.GPIO9)
        .with_mosi(peripherals.GPIO10)
        .with_miso(peripherals.GPIO11);
    let nss = Output::new(peripherals.GPIO8, Level::High);
    let rst = Output::new(peripherals.GPIO12, Level::High);
    let busy = Input::new(peripherals.GPIO13, Pull::None);
    let dio1 = Input::new(peripherals.GPIO14, Pull::Down);
    let dev = ExclusiveDevice::new_no_delay(spi, esp_hal::gpio::NoPin).expect("spi device");
    let mut radio = Sx126x::new(dev, nss, rst, busy, dio1, Delay::new(), BoardConfig::HELTEC_V3);
    radio.init().expect("sx1262 init");
    // Settings saved by the app (name, role, profile, power, mode, beacons).
    let settings = load_settings(&mut flash, &identity.address());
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
    let mut node = Node::new(cfg, identity, rng_from_seed(rng_seed), now_ms());
    println!("EveryMesh {} role {} profile {}", node.address(), node.role().name(), profile);

    // OLED (SSD1306 over I2C): Vext (GPIO36, active low) powers the display on
    // the Heltec V3; reset it, then init.
    let mut vext = Output::new(peripherals.GPIO36, Level::Low);
    delay.delay_millis(20);
    let mut oled_rst = Output::new(peripherals.GPIO21, Level::Low);
    delay.delay_millis(10);
    oled_rst.set_high();
    delay.delay_millis(10);
    let i2c = esp_hal::i2c::master::I2c::new(peripherals.I2C0, esp_hal::i2c::master::Config::default().with_frequency(400.kHz()))
        .expect("i2c")
        .with_sda(peripherals.GPIO17)
        .with_scl(peripherals.GPIO18);
    let mut oled = ui::Ssd1306::new(i2c, 0x3C);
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
    let mut boot_info_shown = false;
    let mut ui = ui::Ui::new();
    let button = Input::new(peripherals.GPIO0, Pull::Up);
    let mut btn = ui::Button::new();
    // Power off by holding the button this long (Meshtastic: a few seconds).
    const POWER_OFF_HOLD_MS: u64 = 5_000;
    let mut power_hold_since = 0u64;
    let mut power_off_now = false;
    let mut led = Output::new(peripherals.GPIO35, Level::High);
    let mut led_until = 0u64;
    let mut led_beat = 0u64;
    let mut last_render = 0u64;
    let boot_ms = now_ms();
    // Screen sleep: off after `screen_timeout_s` without a button press;
    // `msg_wake_until` is set while the screen is up only for a new message.
    model.screen_timeout_s = load_screen_timeout(&mut flash);
    model.last_activity = boot_ms;
    let mut msg_wake_until: Option<u64> = None;
    let mut seen_total_msgs = 0u32;
    // Battery, as Meshtastic does it on the Heltec V3 (Power.cpp,
    // variants/heltec_v3): VBAT through a divider on GPIO1, enabled by
    // ADC_CTRL (GPIO37). The enable level differs between board revisions
    // (V3.0 active low, V3.1/3.2 active high): read the idle level with the
    // pin floating and drive the opposite; float it again afterwards.
    // ADC1 at 2.5 dB with eFuse curve calibration (mV), 15 samples averaged,
    // x4.9 x1.045, every 5 s, smoothed by half.
    let mut adc_ctrl = esp_hal::gpio::Flex::new(peripherals.GPIO37);
    adc_ctrl.set_as_input(Pull::None);
    delay.delay_millis(2);
    let adc_ctrl_enable = if adc_ctrl.is_high() { Level::Low } else { Level::High };
    let mut adc_cfg = esp_hal::analog::adc::AdcConfig::new();
    let mut vbat_pin = adc_cfg.enable_pin_with_cal::<_, esp_hal::analog::adc::AdcCalCurve<esp_hal::peripherals::ADC1>>(peripherals.GPIO1, esp_hal::analog::adc::Attenuation::_2p5dB);
    let mut adc = esp_hal::analog::adc::Adc::new(peripherals.ADC1, adc_cfg);
    let mut last_battery = 0u64;
    let mut vbat_filtered: Option<f32> = None;

    // Console on UART0.
    let mut uart: Uart<'_, Blocking> = Uart::new(peripherals.UART0, esp_hal::uart::Config::default()).expect("uart");
    let mut console = console::Console::new();
    let mut rx_buf = [0u8; 255];
    let mut uart_buf = [0u8; 64];
    let mut cline: heapless::String<160> = heapless::String::new();
    let mut lbt_rng = rng_from_seed(rng_seed);
    let mut compat = compat::Compat::new(&seed, &node.config().name);
    // Radio settings of both networks (app-configurable; stock defaults).
    match load_radio(&mut flash) {
        Some(c) => compat.apply_radio(c),
        None => println!("radio: no saved settings, stock defaults"),
    }
    print_radio(&compat);
    ui_net_names(&mut model, &compat);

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
    // Recomputed when the app changes the radio settings (SET_RADIO).
    let mut mt_profile = compat.profile(everymesh_protocols::model::ProtocolId::Meshtastic);
    let mut mc_profile = compat.profile(everymesh_protocols::model::ProtocolId::MeshCore);
    let (mut mc_head_ms, mut mc_header_by, mut mc_frame_max) = mc_lock_timings(&mc_profile);
    let mut foreign = [
        (everymesh_protocols::model::ProtocolId::Meshtastic, mt_profile),
        (everymesh_protocols::model::ProtocolId::MeshCore, mc_profile),
    ];
    let mut settings = settings;
    if settings.mode == Mode::Native {
        settings.mode = Mode::Scan;
    }
    compat.mode = mode_proto(settings.mode);
    let mut scan = compat.mode.is_none();
    // The profile the receiver sits on (Meshtastic in scan).
    let mut home = compat.home_profile(compat.mode);
    if let Err(e) = radio.configure(&home).and_then(|_| radio.start_receive()) {
        println!("radio error {:?}", e);
    }
    println!("radio: {} ({})", if scan { "scan Meshtastic + MeshCore" } else { "single network" }, home);
    // When the receiver last came back to the home profile.
    let mut home_since = 0u64;
    // Start of the frame being received on the home profile (0 = none).
    let mut home_busy_since = 0u64;
    let mut last_agc_reset = 0u64;
    let mut rx_rearm_at = 0u64;
    let mut rearms = 0u32;
    let mut scan_skips = 0u32;
    let mut probe_mode = 0u8;
    let mut light_restore = true;
    let mut rx_rearm_ms: u64 = 0; // 0 = off (not needed with power-saving RX gain)
    // Locked on MeshCore after a CAD hit: (since, preamble seen).
    let mut mc_lock: Option<(u64, bool)> = None;
    let mut scan_probes = 0u32;
    let mut scan_hits = 0u32;
    let mut scan_frames = 0u32;
    // Announcements (NodeInfo / advert) are checked every few seconds; the
    // compat layer keeps their schedule. `announce_now` forces both.
    let mut last_announce_check = 0u64;
    let mut announce_now = false;
    // Repeater: per-network flags (persisted), one transmit queue shared by
    // relays, ACKs, announcements and our texts, and the duty budget.
    let peers = load_peers(&mut flash);
    for k in peers.iter() {
        compat.add_meshcore_peer(k);
    }
    compat.peers_dirty = false;
    println!("MeshCore: {} peer keys loaded", peers.len());
    let mt_peers = load_mt_peers(&mut flash);
    for (n, k) in mt_peers.iter() {
        compat.add_meshtastic_peer(*n, k);
    }
    compat.mt_peers_dirty = false;
    let mpk = compat.meshtastic_public_key();
    println!("Meshtastic: !{:08x}, PKI key {:02x}{:02x}{:02x}{:02x}.., {} peer keys loaded", compat.meshtastic_num(), mpk[0], mpk[1], mpk[2], mpk[3], mt_peers.len());
    let mut last_mt_peers_save = 0u64;
    let mut last_peers_save = 0u64;
    let pos_cfg = load_position_cfg(&mut flash);
    compat.set_position_config(pos_cfg, 0);
    let mut repeat_cfg = load_repeat(&mut flash);
    apply_repeat(&mut compat, &repeat_cfg);
    let mut txq: Vec<TxItem> = Vec::new();
    let mut pending_dms: Vec<PendingDm> = Vec::new();
    let mut pending_mc: Vec<PendingMcDm> = Vec::new();
    let mut pending_traces: Vec<PendingTrace> = Vec::new();
    // Companion actions raised from the serial console (handled with the app ones).
    let mut console_actions: Vec<companion::CompanionAction> = Vec::new();
    let mut duty = Duty { minutes: [0; 60], last_min: 0 };
    let mut tx_dropped = 0u32;
    let mut tx_cancelled = 0u32;
    let mut relays_sent = 0u32;

    // Companion app link over BLE (see docs/COMPANION_PROTOCOL.md). The
    // attribute server borrows the controller for its whole life, so every
    // connection is a session: advertise, serve until the client disconnects,
    // then start over.
    let mut companion = companion::Companion::new(concat!("v", env!("CARGO_PKG_VERSION")));
    companion.mode = settings.mode;
    companion.set_identities(&compat);
    companion.set_radio(&compat);
    // Wi-Fi station + HTTP API (docs/COMPANION_EXTENSIONS.md); BLE keeps running (coex).
    let mut wifi = match wifi::Wifi::new(&wifi_init, peripherals.WIFI, wifi::load_credentials(&mut flash), now_ms()) {
        Ok(w) => Some(w),
        Err(e) => {
            println!("wifi: init failed {:?}", e);
            None
        }
    };
    if let Some(w) = &wifi {
        let s = w.status();
        println!("wifi: {} {}", s.state_name(), s.ssid);
    }
    println!("heap: {} B free, {} B used", esp_alloc::HEAP.free(), esp_alloc::HEAP.used());
    // Companion requests that arrived over HTTP, processed with the BLE ones.
    let mut http_actions: Vec<companion::CompanionAction> = Vec::new();
    let mut http_sends: Vec<companion::ForeignSend> = Vec::new();
    let adv_name = alloc::format!("{}{}", everymesh_companion::ADV_NAME_PREFIX, &model.short_id[5..]);
    let ble_rx: core::cell::RefCell<Vec<u8>> = core::cell::RefCell::new(Vec::new());
    'ble: loop {
        let connector = BleConnector::new(&wifi_init, &mut bluetooth);
        let hci = HciConnector::new(connector, ble_now);
        let mut ble = Ble::new(&hci);
        if let Err(e) = ble.init() {
            log::warn!("ble init {:?}", e);
        }
        // Advertise once a second (bleps' default is ~160 ms): every BLE
        // transmission of the ESP32 disturbs the SX1262 next to it (CRC errors
        // on long SF11 frames), so keep the 2.4 GHz duty low.
        // bleps encodes the interval big-endian: 0x4006 goes out as 0x0640
        // (1600 x 0.625 ms = 1 s).
        let _ = ble.cmd_set_le_advertising_parameters_custom(&bleps::AdvertisingParameters {
            advertising_interval_min: 0x4006,
            advertising_interval_max: 0x4006,
            advertising_type: bleps::AdvertisingType::AdvInd,
            own_address_type: bleps::OwnAddressType::Public,
            peer_address_type: bleps::PeerAddressType::Public,
            peer_address: [0; 6],
            advertising_channel_map: 7,
            filter_policy: bleps::AdvertisingFilterPolicy::All,
        });
        match create_advertising_data(&[AdStructure::Flags(LE_GENERAL_DISCOVERABLE | BR_EDR_NOT_SUPPORTED), AdStructure::ServiceUuids128(&[bleps::att::Uuid::Uuid128(everymesh_companion::SERVICE_UUID_LE)]), AdStructure::CompleteLocalName(&adv_name)]) {
            Ok(adv) => {
                let _ = ble.cmd_set_le_advertising_data(adv);
            }
            Err(e) => log::warn!("adv data {:?}", e),
        }
        let _ = ble.cmd_set_le_advertise_enable(BLE_ADVERTISE);
        println!("ble: advertising as {}", adv_name);
        let mut wf = |_offset: usize, data: &[u8]| {
            ble_rx.borrow_mut().extend_from_slice(data);
        };
        let mut rf = |_offset: usize, _data: &mut [u8]| 0usize;
        gatt!([service {
            uuid: "4d657368-5374-6172-4d53-000000000100",
            characteristics: [
                characteristic {
                    uuid: "4d657368-5374-6172-4d53-000000000101",
                    write: wf,
                },
                characteristic {
                    name: "tx",
                    uuid: "4d657368-5374-6172-4d53-000000000102",
                    notify: true,
                    read: rf,
                },
            ],
        },]);
        let mut ble_rng = bleps::no_rng::NoRng;
        let mut srv = AttributeServer::new(&mut ble, &mut gatt_attributes, &mut ble_rng);
        let mut tx_pending: Vec<u8> = Vec::new();

    loop {
        let now = now_ms();
        // Radio receive, on whatever profile is tuned: every frame goes
        // through the compat layer (Meshtastic / MeshCore decoders).
        let rx = radio.receive(&mut rx_buf);
        let frame_done = !matches!(rx, Ok(None));
        match rx {
            Ok(Some((n, mut meta))) => {
                meta.timestamp_ms = now;
                let on = if mc_lock.is_some() { everymesh_protocols::model::ProtocolId::MeshCore } else { compat.mode.unwrap_or(everymesh_protocols::model::ProtocolId::Meshtastic) };
                if scan {
                    scan_frames += 1;
                }
                let mut r = [0u8; 32];
                lbt_rng.fill_bytes(&mut r);
                let res = compat.receive(on, &rx_buf[..n], &meta, now, r);
                if let Some(t) = res.trace.as_ref() {
                    if let Some(i) = pending_traces.iter().position(|p| p.proto == t.proto && p.key == t.key) {
                        let p = pending_traces.remove(i);
                        let hops = |v: &Vec<(everymesh_protocols::model::IdentityRef, i8)>| v.iter().map(|(id, q)| everymesh_companion::TraceHop { id: ref_to_node_id(id), snr_q: *q }).collect::<Vec<_>>();
                        println!("[{}] trace {:08x}: {} hops there, {} back, {} ms", t.proto, t.key, t.towards.len(), t.back.len(), now.saturating_sub(p.started));
                        let proto = if t.proto == everymesh_protocols::model::ProtocolId::MeshCore { everymesh_companion::Proto::MeshCore } else { everymesh_companion::Proto::Meshtastic };
                        companion.trace_result(proto, p.target, true, now.saturating_sub(p.started) as u32, hops(&t.towards), hops(&t.back));
                    }
                }
                if on == everymesh_protocols::model::ProtocolId::MeshCore && !pending_mc.is_empty() {
                    if let Some(code) = compat.meshcore_ack_in(&rx_buf[..n]) {
                        if let Some(i) = pending_mc.iter().position(|p| p.code == code) {
                            let p = pending_mc.remove(i);
                            println!("[MeshCore] DM to {} acknowledged (attempt {})", p.to, p.attempt);
                            if let Some(h) = p.handle {
                                companion.foreign_delivered(h, true);
                            }
                        }
                    }
                }
                println!("[{} {}] rx at {} ms fei {} {} B rssi {} snr {:.1}{}: {}", if scan { "scan" } else { "compat" }, on, now, radio.last_fei, n, meta.rssi_dbm, meta.snr_db, if res.duplicate { " dup" } else { "" }, res.line);
                if let Some(key) = res.cancel {
                    let before = txq.len();
                    txq.retain(|t| !(t.relay && t.key == Some(key)));
                    if txq.len() < before {
                        tx_cancelled += 1;
                        println!("[{}] relay of {:08x}/{:08x} cancelled: rebroadcast heard", on, key.0, key.1);
                    }
                }
                for o in res.tx {
                    if o.relay && txq.len() >= TXQ_MAX {
                        tx_dropped += 1;
                        println!("[{}] relay dropped: queue full", o.proto);
                        continue;
                    }
                    println!("[{}] {} queued at {} ms, due in {} ms", o.proto, if o.relay { "relay" } else { "answer" }, now, o.delay_ms);
                    txq.push(TxItem { proto: o.proto, frame: o.frame, due: now + o.delay_ms as u64, relay: o.relay, key: o.key, handle: None, what: if o.relay { "relay" } else { "ack" } });
                }
                if let Some(m) = res.msg.as_ref() {
                    if m.content_type == everymesh_protocols::model::ContentType::Ack {
                        if let Some(req) = m.meta("request_id").and_then(|r| u32::from_str_radix(r, 16).ok()) {
                            if let Some(i) = pending_dms.iter().position(|p| p.id == req) {
                                let p = pending_dms.remove(i);
                                println!("[Meshtastic] DM {:08x} to !{:08x} acknowledged after {} send(s)", p.id, p.to, p.sends);
                                if let Some(h) = p.handle {
                                    companion.foreign_delivered(h, true);
                                }
                            }
                        }
                    }
                }
                if let Some(m) = res.msg {
                    if !res.duplicate {
                        if m.content_type == everymesh_protocols::model::ContentType::Text {
                            led_until = now + 400;
                        }
                        // Direct message: ours (shown as a DM thread) or someone
                        // else's that we only relay (decodable with the channel
                        // key on Meshtastic, but not for our chat).
                        let to_us = match &m.destination {
                            everymesh_protocols::model::IdentityRef::Broadcast(_) => None,
                            everymesh_protocols::model::IdentityRef::Meshtastic(n) => Some(*n == compat.meshtastic_num()),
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
                            model.observe_foreign(&n, meta.rssi_dbm, now, Some(true));
                        }
                        model.observe_foreign(&m, meta.rssi_dbm, now, to_us);
                    }
                }
            }
            Ok(None) => {}
            Err(e) => {
                let (irqs, len, _ps) = radio.last_err;
                println!("[radio] rx error {:?} at {} ms (lock {}) irq {:#06x} len {} fei {}", e, now, mc_lock.is_some(), irqs, len, radio.last_fei);
            }
        }
        if frame_done {
            // The frame (or its CRC error) is over: forget its preamble, and
            // go back home if we had locked onto MeshCore for it.
            radio.clear_preamble_seen();
            home_busy_since = 0;
            if mc_lock.take().is_some() {
                if let Err(e) = radio.retune(&home) {
                    log::warn!("retune error {:?}", e);
                    let _ = radio.configure(&home).and_then(|_| radio.start_receive());
                }
                home_since = now_ms();
                if rx_rearm_ms > 0 { rx_rearm_at = now_ms() + rx_rearm_ms; }
            }
        }
        // A frame being received on the home profile is never interrupted
        // (not by a probe, not by a transmission): from its preamble until
        // its header is due, from a valid header to its end (both bounded:
        // the modem reports the odd false preamble).
        let home_busy = if mc_lock.is_none() && (radio.rx_active() || radio.preamble_seen()) {
            let now = now_ms();
            if home_busy_since == 0 {
                home_busy_since = now;
            }
            let (header_by, frame_max) = rx_limits(&home);
            let el = now.saturating_sub(home_busy_since);
            let busy = if radio.rx_active() { el < frame_max } else { el < header_by };
            if !busy {
                radio.clear_preamble_seen();
                home_busy_since = 0;
            }
            busy
        } else {
            home_busy_since = 0;
            false
        };
        // Transmit queue: one due frame per pass, only while not receiving.
        if mc_lock.is_none() && !home_busy {
            let now = now_ms();
            // Our own frames first, then relays, each in due order.
            let pick = txq.iter().enumerate().filter(|(_, t)| t.due <= now).min_by_key(|(_, t)| (t.relay, t.due)).map(|(i, _)| i);
            if let Some(i) = pick {
                let t = txq.remove(i);
                let fp = compat.profile(t.proto);
                let air = fp.airtime_ms(t.frame.len());
                let used = duty.used(now);
                let (cap_all, cap_relay) = duty_caps_ms(compat.duty_percent());
                let cap = if t.relay { cap_relay } else { cap_all };
                let ok = if used + air > cap {
                    tx_dropped += 1;
                    println!("[{}] {} dropped: duty cycle ({} s used in the last hour)", t.proto, t.what, used / 1000);
                    false
                } else {
                    led.set_high();
                    // Heltec V3: Vext also powers the antenna boost circuit; left
                    // powered through a 20 dBm transmission it ends up in a state
                    // where every following reception fails CRC until Vext is
                    // power-cycled (measured). Keep it off while transmitting.
                    if VEXT_OFF_DURING_TX {
                        vext.set_high();
                    }
                    let res = transmit_on(&mut radio, &fp, &home, &t.frame, &delay, &mut lbt_rng);
                    if VEXT_OFF_DURING_TX {
                        vext.set_low();
                        delay.delay_millis(50);
                        let _ = radio.configure(&home).and_then(|_| radio.start_receive());
                        // The panel lost power: init again (it is repainted by the
                        // next render), and keep it dark if the screen is asleep.
                        if have_oled {
                            let _ = oled.init();
                            if !model.screen_on {
                                let _ = oled.power(false);
                            }
                        }
                    }
                    led.set_low();
                    // Right after a transmission the receiver comes back in a
                    // state where every frame fails CRC (valid header, right
                    // length, systematically corrupted payload) and stays so
                    // until RX is configured again some time later; re-arming
                    // immediately (even after warm sleep + Calibrate) does not
                    // help (measured on two Heltec V3). Re-arm after a delay.
                    if rx_rearm_ms > 0 { rx_rearm_at = now_ms() + rx_rearm_ms; }
                    duty.add(now, air);
                    if t.relay && res.is_ok() {
                        relays_sent += 1;
                    }
                    println!("[{}] {} sent at {} ms ({} B, {} ms): {:?}", t.proto, t.what, now, t.frame.len(), air, res);
                    res.is_ok()
                };
                if let Some(h) = t.handle {
                    companion.foreign_sent(h, ok);
                }
                // Our MeshCore DM: (re)arm its ACK timeout.
                if t.proto == everymesh_protocols::model::ProtocolId::MeshCore && !t.relay {
                    if let Some(p) = pending_mc.iter_mut().find(|p| p.frame == t.frame) {
                        p.retry_at = now_ms() + MC_DM_RETRY_MS;
                    }
                }
                // Our Meshtastic DM: (re)arm its ACK timeout.
                if t.proto == everymesh_protocols::model::ProtocolId::Meshtastic && !t.relay && t.frame.len() >= 16 {
                    let id = u32::from_le_bytes([t.frame[8], t.frame[9], t.frame[10], t.frame[11]]);
                    if let Some(p) = pending_dms.iter_mut().find(|p| p.id == id) {
                        p.retry_at = now_ms() + DM_RETRY_MS;
                    }
                }
                home_since = now_ms();
            }
        }
        // Delayed receiver re-arm after a transmission (see the TX queue).
        if rx_rearm_at != 0 && now_ms() >= rx_rearm_at && mc_lock.is_none() && !radio.rx_active() {
            rx_rearm_at = 0;
            rearms += 1;
            let _ = radio.configure(&home).and_then(|_| radio.start_receive());
            home_since = now_ms();
        }
        // Periodic AGC reset, never in the middle of a reception.
        if mc_lock.is_none() && !home_busy && now_ms().saturating_sub(last_agc_reset) >= AGC_RESET_INTERVAL_MS {
            last_agc_reset = now_ms();
            if let Err(e) = radio.reset_agc() {
                println!("[radio] periodic AGC reset failed: {:?}", e);
                let _ = radio.configure(&home).and_then(|_| radio.start_receive());
            }
            home_since = now_ms();
        }
        // Scan: MeshCore lock-on, or a CAD probe on MeshCore.
        if scan {
            let now = now_ms();
            if let Some((t0, started)) = mc_lock {
                let el = now.saturating_sub(t0);
                let started = started || radio.preamble_seen();
                mc_lock = Some((t0, started));
                let give_up = if started { el > mc_frame_max || (!radio.rx_active() && el > mc_header_by) } else { el > mc_head_ms };
                if give_up {
                    log::debug!("scan: MeshCore CAD hit without a frame ({} ms, preamble {})", el, started);
                    mc_lock = None;
                    if let Err(e) = radio.retune(&home) {
                        log::warn!("retune error {:?}", e);
                        let _ = radio.configure(&home).and_then(|_| radio.start_receive());
                    }
                    home_since = now_ms();
                    if rx_rearm_ms > 0 { rx_rearm_at = now_ms() + rx_rearm_ms; }
                }
            } else if !home_busy && rx_rearm_at == 0 && now.saturating_sub(home_since) >= MT_LISTEN_MS && {
                // Energy on the Meshtastic channel: a frame is (about to be)
                // there. Don't leave: a strong Meshtastic signal also trips the
                // MeshCore CAD on a nearby channel and the lock-on would
                // make us miss the Meshtastic frame.
                let hot = radio.rssi_inst().map(|r| r > SCAN_HOME_BUSY_DBM).unwrap_or(false);
                if hot {
                    scan_skips += 1;
                    home_since = now;
                }
                !hot
            } {
                scan_probes += 1;
                let cad = match probe_mode {
                    1 => radio.cad_probe_symbols(&home, MC_CAD_SYMBOLS).map(|_| false),
                    2 => {
                        let _ = radio.configure(&mc_profile).and_then(|_| radio.start_receive());
                        delay.delay_millis(16);
                        Ok(false)
                    }
                    _ => radio.cad_probe_symbols(&mc_profile, MC_CAD_SYMBOLS),
                };
                match cad {
                    Ok(true) => {
                        scan_hits += 1;
                        if radio.retune(&mc_profile).is_ok() {
                            mc_lock = Some((now_ms(), false));
                        }
                    }
                    Ok(false) => {}
                    Err(e) => log::warn!("scan probe error {:?}", e),
                }
                if mc_lock.is_none() {
                    let back = if SLEEP_AFTER_CAD { radio.sleep_restart_rx(&home) } else if light_restore { radio.restore_rx(&home) } else { radio.retune(&home) };
                    if let Err(e) = back {
                        log::warn!("retune error {:?}", e);
                        let _ = radio.configure(&home).and_then(|_| radio.start_receive());
                    }
                    home_since = now_ms();
                    // RX entered from CAD needs a second start (see the TX queue).
                    if rx_rearm_ms > 0 { rx_rearm_at = now_ms() + rx_rearm_ms; }
                }
            }
        }
        // The EveryMesh node only keeps the identity and its bookkeeping:
        // whatever it wants to transmit is dropped (EveryMesh is off the air).
        node.poll(now);
        while node.next_tx(now_ms()).is_some() {}
        // Events.
        while let Some(ev) = node.next_event() {
            match &ev {
                NodeEvent::MessageReceived { from, payload, protection, hops, rssi_dbm, snr_db, relay, .. } => {
                    if let Some((lat, lon)) = ui::decode_position(payload) {
                        println!("[pos] {} at {} {}", from, lat, lon);
                        model.set_position(&everymesh_protocols::model::IdentityRef::EveryMesh(*from), lat, lon);
                    } else {
                        let text = core::str::from_utf8(payload).unwrap_or("<binary>");
                        println!("[msg] {} ({:?}, {} hops, {} dBm, {:.1} dB, via {:?}): {}", from, protection, hops, rssi_dbm, snr_db, relay, text);
                        model.push_native(*from, text, *protection, *rssi_dbm, *hops, *relay, now);
                        led_until = now + 400;
                    }
                }
                NodeEvent::TraceResult { dst, reached, hops, rtt_ms } => {
                    println!("[trace] {} reached {} hops {:?} rtt {} ms", dst, reached, hops, rtt_ms);
                    companion.on_trace(&node, *dst, *reached, hops, *rtt_ms);
                }
                NodeEvent::Delivered { handle, to, rtt_ms } => {
                    println!("[ack] #{} to {} in {} ms", handle, to, rtt_ms);
                    companion.on_event(&ev);
                }
                NodeEvent::Stored { handle, anchor } => {
                    println!("[stored] #{} at {}", handle, anchor);
                    companion.on_event(&ev);
                }
                NodeEvent::Failed { handle, to, reason } => {
                    println!("[fail] #{} to {}: {:?}", handle, to, reason);
                    companion.on_event(&ev);
                }
                NodeEvent::NeighborUp(a) => {
                    println!("[nb+] {}", a);
                    companion.on_event(&ev);
                }
                NodeEvent::NeighborDown(a) => {
                    println!("[nb-] {}", a);
                    companion.on_event(&ev);
                }
                NodeEvent::SessionEstablished(a) => {
                    println!("[session] {}", a);
                    companion.on_event(&ev);
                }
                ref other => {
                    log::debug!("{:?}", other);
                    companion.on_event(&ev);
                }
            }
        }
        // Our unacknowledged Meshtastic DMs: retransmit the same packet, then give up.
        {
            let now = now_ms();
            let mut i = 0;
            while i < pending_dms.len() {
                if now >= pending_dms[i].retry_at {
                    if pending_dms[i].sends >= DM_MAX_SENDS {
                        let p = pending_dms.remove(i);
                        println!("[Meshtastic] DM {:08x} to !{:08x}: no ACK after {} sends", p.id, p.to, p.sends);
                        if let Some(h) = p.handle {
                            companion.foreign_delivered(h, false);
                        }
                        continue;
                    }
                    let p = &mut pending_dms[i];
                    p.sends += 1;
                    p.retry_at = u64::MAX; // re-armed when it is on air
                    println!("[Meshtastic] DM {:08x} to !{:08x}: no ACK, send {}", p.id, p.to, p.sends);
                    txq.push(TxItem { proto: everymesh_protocols::model::ProtocolId::Meshtastic, frame: p.frame.clone(), due: now, relay: false, key: None, handle: None, what: "dm retry" });
                }
                i += 1;
            }
        }
        // Traces that never came back.
        {
            let now = now_ms();
            while let Some(i) = pending_traces.iter().position(|p| now.saturating_sub(p.started) > TRACE_TIMEOUT_MS) {
                let p = pending_traces.remove(i);
                println!("[{}] trace {:08x}: no answer", p.proto, p.key);
                let proto = if p.proto == everymesh_protocols::model::ProtocolId::MeshCore { everymesh_companion::Proto::MeshCore } else { everymesh_companion::Proto::Meshtastic };
                companion.trace_result(proto, p.target, false, 0, Vec::new(), Vec::new());
            }
        }
        // Our unacknowledged MeshCore DMs: resend with attempt+1, then give up.
        {
            let now = now_ms();
            let mut i = 0;
            while i < pending_mc.len() {
                if now >= pending_mc[i].retry_at {
                    if pending_mc[i].attempt + 1 >= DM_MAX_SENDS {
                        let p = pending_mc.remove(i);
                        println!("[MeshCore] DM to {}: no ACK after {} sends", p.to, p.attempt + 1);
                        if let Some(h) = p.handle {
                            companion.foreign_delivered(h, false);
                        }
                        continue;
                    }
                    let mut r = [0u8; 32];
                    lbt_rng.fill_bytes(&mut r);
                    let p = &mut pending_mc[i];
                    p.attempt += 1;
                    p.retry_at = u64::MAX;
                    match compat.encode_meshcore_dm(&p.to.clone(), &p.text.clone(), p.ts, p.attempt, now, r) {
                        Ok((f, Some(code))) => {
                            println!("[MeshCore] DM to {}: no ACK, attempt {}", p.to, p.attempt);
                            p.code = code;
                            p.frame = f.clone();
                            txq.push(TxItem { proto: everymesh_protocols::model::ProtocolId::MeshCore, frame: f, due: now, relay: false, key: None, handle: None, what: "dm retry" });
                        }
                        _ => {
                            pending_mc.remove(i);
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
            lbt_rng.fill_bytes(&mut r);
            if compat.mode.is_none_or(|m| m == everymesh_protocols::model::ProtocolId::Meshtastic) {
                if let Some(f) = compat.periodic_position(now_ms(), r) {
                    txq.push(TxItem { proto: everymesh_protocols::model::ProtocolId::Meshtastic, frame: f, due: now_ms(), relay: false, key: None, handle: None, what: "position" });
                }
            }
        }
        // Persist learned MeshCore peer keys (rate-limited: flash wear).
        if compat.peers_dirty && now.saturating_sub(last_peers_save) >= PEERS_SAVE_MIN_INTERVAL_MS {
            compat.peers_dirty = false;
            last_peers_save = now;
            let keys = compat.meshcore_peers();
            save_peers(&mut flash, &keys);
            println!("MeshCore: {} peer keys saved", keys.len());
        }
        if compat.mt_peers_dirty && now.saturating_sub(last_mt_peers_save) >= PEERS_SAVE_MIN_INTERVAL_MS {
            compat.mt_peers_dirty = false;
            last_mt_peers_save = now;
            let keys = compat.meshtastic_peers();
            save_mt_peers(&mut flash, &keys);
            println!("Meshtastic: {} peer keys saved", keys.len());
        }
        // Announcements (Meshtastic NodeInfo, MeshCore advert) for the
        // networks we are on, never in the middle of a reception.
        if announce_now || now.saturating_sub(last_announce_check) >= 5_000 {
            last_announce_check = now;
            let force = core::mem::take(&mut announce_now);
            for (pid, _) in foreign.iter() {
                if compat.mode.is_some_and(|m| m != *pid) {
                    continue;
                }
                let mut r = [0u8; 32];
                lbt_rng.fill_bytes(&mut r);
                let frames = if force { compat.announce(*pid, now, r) } else { compat.periodic(*pid, now, r) };
                // MeshCore: [client advert, repeater advert]. The repeater one
                // goes 4..8 s later, clear of the relays of the first.
                for (k, f) in frames.into_iter().enumerate() {
                    let due = if k == 0 { now } else { now + 4_000 + (r[0] as u64 % 16) * 250 };
                    let what = if k == 0 { "announce" } else { "announce repeater" };
                    txq.push(TxItem { proto: *pid, frame: f, due, relay: false, key: None, handle: None, what });
                }
            }
        }
        // Console: accumulate a line, then handle compat commands here and the rest
        // through the shared console.
        if let Ok(n) = uart.read_buffered_bytes(&mut uart_buf) {
            for &b in &uart_buf[..n] {
                match b {
                    b'\r' | b'\n' => {
                        if !cline.is_empty() {
                            let line = cline.clone();
                            cline.clear();
                            let text = line.trim();
                            let mut handled = true;
                            if let Some(arg) = text.strip_prefix("compat ") {
                                let a = arg.trim();
                                let mode = match a {
                                    "meshcore" | "mc" => Some(everymesh_protocols::model::ProtocolId::MeshCore),
                                    "meshtastic" | "mt" => Some(everymesh_protocols::model::ProtocolId::Meshtastic),
                                    _ => None,
                                };
                                compat.mode = mode;
                                scan = mode.is_none();
                                settings.mode = match mode {
                                    Some(everymesh_protocols::model::ProtocolId::MeshCore) => Mode::MeshCore,
                                    Some(_) => Mode::Meshtastic,
                                    None => Mode::Scan,
                                };
                                save_settings(&mut flash, &settings);
                                companion.mode_changed(settings.mode);
                                home = compat.home_profile(mode);
                                mc_lock = None;
                                match radio.configure(&home).and_then(|_| radio.start_receive()) {
                                    Ok(()) => println!("compat {}: radio {}", if scan { "scan (Meshtastic + MeshCore CAD)" } else { "single network" }, home),
                                    Err(e) => println!("radio error {:?}", e),
                                }
                                home_since = now_ms();
                            } else if let Some(v) = text.strip_prefix("rearm ") {
                                rx_rearm_ms = v.trim().parse().unwrap_or(rx_rearm_ms);
                                println!("rearm: {} ms after tx", rx_rearm_ms);
                            } else if let Some(v) = text.strip_prefix("rxgain ") {
                                radio.rx_gain = if v.trim() == "save" { 0x94 } else { 0x96 };
                                let _ = radio.configure(&home).and_then(|_| radio.start_receive());
                                println!("rxgain: {:#04x}", radio.rx_gain);
                            } else if let Some(v) = text.strip_prefix("restore ") {
                                light_restore = v.trim() != "full";
                                println!("restore after probe: {}", if light_restore { "light" } else { "full configure" });
                            } else if let Some(v) = text.strip_prefix("probemode ") {
                                probe_mode = v.trim().parse().unwrap_or(0);
                                println!("probemode: {}", probe_mode);
                            } else if text == "rxrestart" {
                                let r = radio.configure(&home).and_then(|_| radio.start_receive());
                                println!("rxrestart: {:?}", r);
                            } else if text == "oledinit" {
                                let r = if have_oled { oled.init().is_ok() } else { false };
                                println!("oledinit: {}", r);
                            } else if text == "vext" {
                                // Diagnostic: power-cycle Vext (OLED + antenna boost on Heltec V3).
                                vext.set_high();
                                delay.delay_millis(200);
                                vext.set_low();
                                delay.delay_millis(50);
                                if have_oled {
                                    let _ = oled.init();
                                }
                                let _ = radio.configure(&home).and_then(|_| radio.start_receive());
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
                                        let _ = core::fmt::Write::write_fmt(&mut line, format_args!(" {:02x}", radio.peek(a + k)));
                                    }
                                    println!("{}", line);
                                    a += 16;
                                }
                                let _ = radio.start_receive();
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
                                        let stats = radio.stats();
                                        let (_, act, _) = companion.dispatch(req, &mut node, &model, &stats, model.battery_mv, (now_ms() - boot_ms) / 1000);
                                        console_actions.push(act);
                                        println!("trace: started");
                                    }
                                    None => println!("usage: trace mc <hex,hex,..> | trace mt !<id>"),
                                }
                            } else if let Some(v) = text.strip_prefix("pos ") {
                                // `pos <lat> <lon>` | `pos mt on|off [interval_s] [bits]` | `pos mc on|off`
                                let mut it = v.split_whitespace();
                                let (a0, a1) = (it.next().unwrap_or(""), it.next().unwrap_or(""));
                                let mut c = compat.position_config();
                                match a0 {
                                    "mt" => {
                                        c.mt_broadcast = a1 == "on";
                                        if let Some(i) = it.next().and_then(|x| x.parse().ok()) { c.mt_interval_s = core::cmp::max(60, i); }
                                        if let Some(b) = it.next().and_then(|x| x.parse::<u8>().ok()) { c.mt_precision_bits = b.clamp(1, 32); }
                                        compat.set_position_config(c, now_ms());
                                        save_position_cfg(&mut flash, &c);
                                    }
                                    "mc" => {
                                        c.mc_share = a1 == "on";
                                        compat.set_position_config(c, now_ms());
                                        save_position_cfg(&mut flash, &c);
                                    }
                                    _ => match (a0.parse::<f64>(), a1.parse::<f64>()) {
                                        (Ok(la), Ok(lo)) => compat.set_my_position((la * 1e7) as i32, (lo * 1e7) as i32, now_ms()),
                                        _ => println!("usage: pos <lat> <lon> | pos mt on|off [interval_s] [bits] | pos mc on|off"),
                                    },
                                }
                                let c = compat.position_config();
                                println!("pos: mt {} every {} s {} bits, mc {}", c.mt_broadcast, c.mt_interval_s, c.mt_precision_bits, c.mc_share);
                            } else if text == "poweroff" {
                                power_off_now = true;
                            } else if text == "regs" {
                                let r = radio.dump_regs();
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
                                        let stats = radio.stats();
                                        let (_, _, send) = companion.dispatch(req, &mut node, &model, &stats, model.battery_mv, (now_ms() - boot_ms) / 1000);
                                        if let Some(fs) = send {
                                            let mut r = [0u8; 32];
                                            lbt_rng.fill_bytes(&mut r);
                                            let ts = compat.now_unix(now_ms());
                                            let enc = if fs.proto == everymesh_protocols::model::ProtocolId::MeshCore {
                                                compat.encode_meshcore_dm(&fs.to, &fs.text, ts, 0, now_ms(), r).map(|(f, code)| {
                                                    if let (Some(code), false) = (code, fs.text.starts_with("--dry")) {
                                                        pending_mc.push(PendingMcDm { to: fs.to.clone(), text: fs.text.clone(), ts, attempt: 0, code, frame: f.clone(), handle: None, retry_at: u64::MAX });
                                                    }
                                                    f
                                                })
                                            } else {
                                                compat.encode_text_to(fs.proto, &fs.to, &fs.text, now_ms(), r)
                                            };
                                            match enc {
                                                Ok(f) => {
                                                    println!("dm {} to {}: {} B, head {:02x?}", fs.proto, fs.to, f.len(), &f[..f.len().min(16)]);
                                                    if fs.text.starts_with("--dry") { continue; }
                                                    if let everymesh_protocols::model::IdentityRef::Meshtastic(to) = fs.to {
                                                        let id = u32::from_le_bytes([f[8], f[9], f[10], f[11]]);
                                                        pending_dms.push(PendingDm { id, to, frame: f.clone(), handle: None, sends: 1, retry_at: u64::MAX });
                                                    }
                                                    txq.push(TxItem { proto: fs.proto, frame: f, due: now_ms(), relay: false, key: None, handle: None, what: "dm" });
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
                                    match compat.mode {
                                        Some(everymesh_protocols::model::ProtocolId::MeshCore) => (&[everymesh_protocols::model::ProtocolId::MeshCore], msg),
                                        Some(_) => (&[everymesh_protocols::model::ProtocolId::Meshtastic], msg),
                                        None => (&[everymesh_protocols::model::ProtocolId::Meshtastic, everymesh_protocols::model::ProtocolId::MeshCore], msg),
                                    }
                                };
                                for pid in targets {
                                    let mut r = [0u8; 32];
                                    lbt_rng.fill_bytes(&mut r);
                                    match compat.encode_text(*pid, body.trim(), now_ms(), r) {
                                        Ok(f) => txq.push(TxItem { proto: *pid, frame: f, due: now_ms(), relay: false, key: None, handle: None, what: "text" }),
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
                                            if pid == everymesh_protocols::model::ProtocolId::Meshtastic { repeat_cfg.meshtastic = on } else { repeat_cfg.meshcore = on }
                                            apply_repeat(&mut compat, &repeat_cfg);
                                            save_repeat(&mut flash, &repeat_cfg);
                                        }
                                        _ => println!("usage: repeat [mt|mc on|off]"),
                                    }
                                }
                                let used = duty.used(now_ms());
                                println!(
                                    "repeat: mt {} mc {} | relays queued {} sent {} cancelled {} | acks {} | dups {} | queue {} dropped {} | airtime {} s in the last hour ({}.{} %, cap {} %)",
                                    if compat.repeat(everymesh_protocols::model::ProtocolId::Meshtastic) { "on" } else { "off" },
                                    if compat.repeat(everymesh_protocols::model::ProtocolId::MeshCore) { "on" } else { "off" },
                                    compat.relays_queued, relays_sent, tx_cancelled, compat.acks_queued, compat.duplicates, txq.len(), tx_dropped,
                                    used / 1000, used / 36_000, (used / 3_600) % 10, compat.duty_percent()
                                );
                            } else if text == "radio" || text.starts_with("radio ") {
                                // `radio` / `radio reset` / `radio mt freq 869.075` ...: same path as SET_RADIO.
                                let args = text[5..].trim();
                                if args.is_empty() {
                                    print_radio(&compat);
                                } else {
                                    match radio_console(&compat, args) {
                                        Ok(c) => console_actions.push(companion::CompanionAction::SetRadio(c)),
                                        Err(e) => println!("radio: {}", e),
                                    }
                                }
                            } else if text == "advert" {
                                announce_now = true;
                            } else if text == "cadtest" {
                                // False-positive rate of the CAD probes at idle.
                                for (pid, fp) in foreign.iter() {
                                    for sym in [1u8, 2, 4, 8] {
                                        let mut hits = 0;
                                        for _ in 0..100 {
                                            if radio.cad_probe_symbols(fp, sym).unwrap_or(false) {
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
                                        let _ = radio.retune(&mt_profile);
                                        delay.delay_millis(wait);
                                        if radio.cad_probe_symbols(&mc_profile, MC_CAD_SYMBOLS).unwrap_or(false) {
                                            hits += 1;
                                        }
                                    }
                                    println!("cadtest meshcore {} symbols after Meshtastic RX (wait {} ms): {}/50 hits", MC_CAD_SYMBOLS, wait, hits);
                                }
                                mc_lock = None;
                                let _ = radio.configure(&home).and_then(|_| radio.start_receive());
                                home_since = now_ms();
                            } else if text == "wifi" || text.starts_with("wifi ") {
                                // `wifi <ssid> <password>` (ssid may be "quoted"), `wifi off`, `wifi`.
                                let arg = text[4..].trim();
                                match wifi.as_mut() {
                                    None => println!("wifi: not available (init failed)"),
                                    Some(w) => {
                                        if arg == "off" {
                                            let _ = w.apply_and_save(&mut flash, "", "");
                                        } else if !arg.is_empty() {
                                            let (ssid, pass) = wifi::split_ssid_password(arg);
                                            if let Err(e) = w.apply_and_save(&mut flash, ssid, pass) {
                                                println!("wifi: {}", e);
                                            }
                                        }
                                        let s = w.status();
                                        match s.ip {
                                            Some(a) => println!("wifi: {} ssid \"{}\" ip {}.{}.{}.{} rssi {} dBm, heap free {} used {}", s.state_name(), s.ssid, a[0], a[1], a[2], a[3], s.rssi, esp_alloc::HEAP.free(), esp_alloc::HEAP.used()),
                                            None => println!("wifi: {} ssid \"{}\" ip - rssi {} dBm, heap free {} used {}", s.state_name(), s.ssid, s.rssi, esp_alloc::HEAP.free(), esp_alloc::HEAP.used()),
                                        }
                                    }
                                }
                            } else if text == "screen" || text.starts_with("screen ") {
                                // `screen [seconds]`: OLED auto-off timeout, 0 = never.
                                if let Some(arg) = text.split_whitespace().nth(1) {
                                    match arg.parse::<u16>() {
                                        Ok(v) => {
                                            model.screen_timeout_s = v as u32;
                                            model.last_activity = now_ms();
                                            save_screen_timeout(&mut flash, model.screen_timeout_s);
                                        }
                                        Err(_) => println!("usage: screen [seconds 0..65535, 0 = never off]"),
                                    }
                                }
                                if model.screen_timeout_s == 0 {
                                    println!("screen: auto-off never, now {}", if model.screen_on { "on" } else { "off" });
                                } else {
                                    println!("screen: auto-off after {} s, now {}", model.screen_timeout_s, if model.screen_on { "on" } else { "off" });
                                }
                            } else if text == "ui" {
                                // Dump what the screens show (for tests without eyes on the OLED).
                                let st = radio.stats();
                                println!("ui: screen {:?} battery {:?} compat {:?} scan {} (probes {} hits {} frames {} rearms {} skips {}) radio preambles {} headers {} rx {}", ui.screen, model.battery_mv, model.compat, scan, scan_probes, scan_hits, scan_frames, rearms, scan_skips, st.preambles, st.headers, st.rx_frames);
                                for n in model.nodes.iter() {
                                    println!("ui node: {:?} {} rssi {} {:?} hops {} sleeping {} anchor {}", n.proto, n.name, n.rssi, n.sec, n.hops, n.sleeping, n.anchor);
                                }
                                for m in model.msgs.iter() {
                                    println!("ui msg: {:?} {} [{}] {:?} unread {}: {}", m.proto, m.from, m.channel, m.sec, m.unread, m.text);
                                }
                                for n in model.nets.iter() {
                                    println!("ui net: {:?} {} nodes {} rssi {} frames {}", n.proto, n.name, n.nodes, n.rssi, n.frames);
                                }
                            } else {
                                handled = false;
                            }
                            if !handled {
                                let stats = radio.stats();
                                let mut out = Writer(&mut uart);
                                console.feed(text.as_bytes(), &mut node, stats, &mut out);
                                console.feed(b"\n", &mut node, stats, &mut out);
                            }
                        }
                    }
                    0x08 | 0x7f => {
                        cline.pop();
                    }
                    _ => {
                        let _ = cline.push(b as char);
                    }
                }
            }
        }
        // UI: one button (short = next, long = act); redraw at 4 Hz.
        let now = now_ms();
        // Very long hold = power off (deep sleep until the button is pressed
        // again), like Meshtastic. `poweroff` on the console does the same.
        if button.is_low() {
            if power_hold_since == 0 {
                power_hold_since = now.max(1);
            }
            if now.saturating_sub(power_hold_since) >= POWER_OFF_HOLD_MS {
                power_off_now = true;
            }
        } else {
            power_hold_since = 0;
        }
        if power_off_now {
            println!("power: off (deep sleep; press the button to wake)");
            if compat.peers_dirty {
                save_peers(&mut flash, &compat.meshcore_peers());
            }
            if compat.mt_peers_dirty {
                save_mt_peers(&mut flash, &compat.meshtastic_peers());
            }
            if have_oled {
                let _ = oled.power(true);
                oled.clear();
                oled.text(10, 28, if ui::LANG_RU { "Выключение…" } else { "Powering off…" });
                let _ = oled.flush();
            }
            let _ = radio.sleep_cold();
            led.set_low();
            delay.delay_millis(1500);
            if have_oled {
                let _ = oled.power(false);
            }
            vext.set_high();
            // Wait for the release, or the still-pressed button wakes us at once.
            while button.is_low() {
                delay.delay_millis(20);
            }
            delay.delay_millis(100);
            // SAFETY: we never return; nothing else uses these afterwards.
            let p = unsafe { esp_hal::peripherals::Peripherals::steal() };
            let mut gpio0 = p.GPIO0;
            {
                use esp_hal::gpio::RtcPinWithResistors;
                gpio0.rtcio_pullup(true);
            }
            let mut rtc = esp_hal::rtc_cntl::Rtc::new(p.LPWR);
            let wake = esp_hal::rtc_cntl::sleep::Ext0WakeupSource::new(gpio0, esp_hal::rtc_cntl::sleep::WakeupLevel::Low);
            rtc.sleep_deep(&[&wake]);
        }
        if let Some(press) = btn.update(button.is_low(), now) {
            model.last_activity = now;
            msg_wake_until = None;
            if !model.screen_on {
                // The first press only wakes the screen.
                model.screen_on = true;
                let _ = oled.power(true);
            } else {
                match ui.press(press, &mut model) {
                    ui::Action::None => {}
                    ui::Action::CycleCompat => {
                        // scan -> MeshCore -> Meshtastic -> scan
                        compat.mode = match compat.mode {
                            None => Some(everymesh_protocols::model::ProtocolId::MeshCore),
                            Some(everymesh_protocols::model::ProtocolId::MeshCore) => Some(everymesh_protocols::model::ProtocolId::Meshtastic),
                            Some(_) => None,
                        };
                        scan = compat.mode.is_none();
                        settings.mode = match compat.mode {
                            Some(everymesh_protocols::model::ProtocolId::MeshCore) => Mode::MeshCore,
                            Some(_) => Mode::Meshtastic,
                            None => Mode::Scan,
                        };
                        save_settings(&mut flash, &settings);
                        home = compat.home_profile(compat.mode);
                        mc_lock = None;
                        match radio.configure(&home).and_then(|_| radio.start_receive()) {
                            Ok(()) => println!("compat {:?}: radio {}", compat.mode, home),
                            Err(e) => println!("radio error {:?}", e),
                        }
                        home_since = now_ms();
                        companion.mode_changed(match compat.mode {
                            Some(everymesh_protocols::model::ProtocolId::MeshCore) => everymesh_companion::Mode::MeshCore,
                            Some(_) => everymesh_companion::Mode::Meshtastic,
                            None => everymesh_companion::Mode::Scan,
                        });
                    }
                    ui::Action::Advert => announce_now = true,
                    ui::Action::ScreenOff => {
                        model.screen_on = false;
                        let _ = oled.power(false);
                    }
                    ui::Action::Reboot => esp_hal::reset::software_reset(),
                }
            }
            last_render = 0;
        }
        // Screen sleep: off after the timeout (or the message wake-up), and
        // briefly back on for a new text if `WAKE_ON_MESSAGE`.
        if have_oled && now.saturating_sub(boot_ms) >= 4500 {
            if model.total_msgs != seen_total_msgs {
                seen_total_msgs = model.total_msgs;
                if WAKE_ON_MESSAGE && !model.screen_on {
                    model.screen_on = true;
                    let _ = oled.power(true);
                    msg_wake_until = Some(now + WAKE_ON_MESSAGE_MS);
                    last_render = 0;
                } else if let Some(u) = msg_wake_until.as_mut() {
                    *u = now + WAKE_ON_MESSAGE_MS;
                }
            }
            let expired = match msg_wake_until {
                Some(u) => now >= u,
                None => model.screen_timeout_s > 0 && now.saturating_sub(model.last_activity) >= model.screen_timeout_s as u64 * 1000,
            };
            if model.screen_on && expired {
                model.screen_on = false;
                msg_wake_until = None;
                let _ = oled.power(false);
            }
        } else {
            seen_total_msgs = model.total_msgs;
        }
        // Model refresh at 4 Hz even with the screen off (the companion API
        // reports the battery); drawing and I2C only while it is on.
        if have_oled && now.saturating_sub(last_render) >= 250 {
            last_render = now;
            if now.saturating_sub(last_battery) >= 5000 {
                last_battery = now;
                adc_ctrl.set_as_output();
                adc_ctrl.set_level(adc_ctrl_enable);
                delay.delay_millis(10);
                let _ = nb::block!(adc.read_oneshot(&mut vbat_pin));
                let (mut sum, mut n) = (0u32, 0u32);
                for _ in 0..15 {
                    if let Ok(mv) = nb::block!(adc.read_oneshot(&mut vbat_pin)) {
                        sum += mv as u32;
                        n += 1;
                    }
                }
                adc_ctrl.set_as_input(Pull::None);
                if n > 0 {
                    let scaled = (sum as f32 / n as f32) * 4.9 * 1.045;
                    let v = match vbat_filtered {
                        None => scaled,
                        Some(f) => f + (scaled - f) * 0.5,
                    };
                    vbat_filtered = Some(v);
                    // Below 2.6 V: no battery fitted (Meshtastic noBatVolt).
                    model.battery_mv = if v >= ui::NO_BATTERY_MV as f32 { Some(v as u32) } else { None };
                    log::debug!("vbat {} mV (pin avg {} mV)", v as u32, sum / n);
                }
            }
            let stats = radio.stats();
            model.sample_signal(&stats);
            model.sync_native(&node, now);
            model.compat = compat.mode.map(ui::Proto::from_id);
            model.scan = scan;
            if !model.screen_on {
                // Asleep: nothing to draw.
            } else if now.saturating_sub(boot_ms) < 2500 {
                // Logo splash stays up.
            } else if now.saturating_sub(boot_ms) < 4500 {
                if !boot_info_shown {
                    boot_info_shown = true;
                    ui::boot_info(&mut oled, &model.name, &model.short_id, concat!("v", env!("CARGO_PKG_VERSION"), " ZRP+Noise XX"));
                }
            } else {
                ui.render(&mut oled, &model, &stats, (now - boot_ms) / 1000, now);
            }
        }
        // White LED: on during the splash, then a short heartbeat every 3 s,
        // a longer flash on every message and a blip on every transmission.
        if now.saturating_sub(boot_ms) < 2500 {
            led_until = now + 1;
        } else if now.saturating_sub(led_beat) >= 3000 {
            led_beat = now;
            led_until = led_until.max(now + 30);
        }
        led.set_level(if now < led_until { Level::High } else { Level::Low });
        if have_oled && model.screen_on && oled.is_dirty() {
            // Two pages (~6 ms) per iteration keeps the radio polled during redraws.
            let _ = oled.flush_pages(2);
        }
        // Wi-Fi: link state machine, IP stack and HTTP API (all non-blocking).
        // HTTP requests go through the companion dispatch; their actions and
        // foreign sends are handled below together with the BLE ones.
        if let Some(w) = wifi.as_mut() {
            w.poll(now);
            // SET_WIFI from the app (BLE or HTTP): save + (re)connect, no reboot.
            if let Some((ssid, pass)) = companion.pending_wifi.take() {
                match w.apply_and_save(&mut flash, &ssid, &pass) {
                    Ok(()) => println!("wifi: set from app, ssid \"{}\"", ssid),
                    Err(e) => println!("wifi: {}", e),
                }
            }
            // GET_WIFI reports this snapshot.
            let s = w.status();
            companion.wifi = companion::WifiInfo { state: s.state, ssid: alloc::string::String::from(s.ssid.as_str()), ip: s.ip, rssi: s.rssi };
            let stats = radio.stats();
            let mut be = http_api::CompanionBackend::new(&mut companion, &mut node, &model, &stats, model.battery_mv, (now - boot_ms) / 1000);
            w.poll_http(now, &mut be);
            http_actions.append(&mut be.actions);
            http_sends.append(&mut be.sends);
        }
        // Companion link: requests in, frames out (20 bytes per notification:
        // the server truncates to the negotiated MTU and we cannot read it).
        {
            let rx: Vec<u8> = core::mem::take(&mut *ble_rx.borrow_mut());
            if !rx.is_empty() || !http_actions.is_empty() || !http_sends.is_empty() || !console_actions.is_empty() {
                let stats = radio.stats();
                let (mut actions, mut sends) = companion.feed(&rx, &mut node, &model, &stats, model.battery_mv, (now - boot_ms) / 1000);
                actions.append(&mut http_actions);
                actions.append(&mut console_actions);
                sends.append(&mut http_sends);
                for a in actions {
                    match a {
                        companion::CompanionAction::None => {}
                        companion::CompanionAction::SetMode(m) => {
                            let m = if m == Mode::Native { Mode::Scan } else { m };
                            settings.mode = m;
                            save_settings(&mut flash, &settings);
                            compat.mode = mode_proto(m);
                            scan = compat.mode.is_none();
                            home = compat.home_profile(compat.mode);
                            mc_lock = None;
                            match radio.configure(&home).and_then(|_| radio.start_receive()) {
                                Ok(()) => println!("compat {:?} scan {}: radio {}", compat.mode, scan, home),
                                Err(e) => println!("radio error {:?}", e),
                            }
                        }
                        companion::CompanionAction::Announce => announce_now = true,
                        companion::CompanionAction::Reboot => esp_hal::reset::software_reset(),
                        companion::CompanionAction::SetTime(unix) => compat.set_time(unix, now),
                        companion::CompanionAction::SetName(name) => {
                            model.name = ui::fit(&name, 16);
                            compat.set_name(&name);
                            companion.set_identities(&compat);
                            settings.name = name.clone();
                            save_settings(&mut flash, &settings);
                            println!("name: {}", name);
                        }
                        companion::CompanionAction::GetSettings => companion.settings(&settings),
                        // EveryMesh is off the air: position and profile photo
                        // are accepted but not broadcast.
                        companion::CompanionAction::SetPosition(lat, lon) => {
                            compat.set_my_position(lat, lon, now);
                            let c = compat.position_config();
                            println!("[position] {} {} from the app (Meshtastic broadcast {}, MeshCore adverts {})", lat, lon, c.mt_broadcast, c.mc_share);
                        }
                        companion::CompanionAction::GetPositionConfig => companion.position_cfg_info(compat.position_config()),
                        companion::CompanionAction::SetPositionConfig(c) => {
                            compat.set_position_config(c, now);
                            save_position_cfg(&mut flash, &c);
                            println!("[position] settings: mt {} every {} s, {} bits; mc share {}", c.mt_broadcast, c.mt_interval_s, c.mt_precision_bits, c.mc_share);
                            companion.position_cfg_info(c);
                        }
                        companion::CompanionAction::TracePath(path) => {
                            let mut r = [0u8; 32];
                            lbt_rng.fill_bytes(&mut r);
                            match compat.meshcore_trace(&path, now, r) {
                                Some((f, tag)) => {
                                    let target = everymesh_companion::NodeId::MeshCore(path.last().map(|h| alloc::vec![*h]).unwrap_or_default());
                                    pending_traces.push(PendingTrace { proto: everymesh_protocols::model::ProtocolId::MeshCore, key: tag, target, started: now });
                                    txq.push(TxItem { proto: everymesh_protocols::model::ProtocolId::MeshCore, frame: f, due: now, relay: false, key: None, handle: None, what: "trace" });
                                }
                                None => companion.trace_result(everymesh_companion::Proto::MeshCore, everymesh_companion::NodeId::MeshCore(Vec::new()), false, 0, Vec::new(), Vec::new()),
                            }
                        }
                        companion::CompanionAction::TraceMeshtastic(to) => {
                            let mut r = [0u8; 32];
                            lbt_rng.fill_bytes(&mut r);
                            match start_meshtastic_trace(&mut compat, to, now, r) {
                                Some((f, id)) => {
                                    pending_traces.push(PendingTrace { proto: everymesh_protocols::model::ProtocolId::Meshtastic, key: id, target: everymesh_companion::NodeId::Meshtastic(to), started: now });
                                    txq.push(TxItem { proto: everymesh_protocols::model::ProtocolId::Meshtastic, frame: f, due: now, relay: false, key: None, handle: None, what: "traceroute" });
                                }
                                None => companion.trace_result(everymesh_companion::Proto::Meshtastic, everymesh_companion::NodeId::Meshtastic(to), false, 0, Vec::new(), Vec::new()),
                            }
                        }
                        companion::CompanionAction::GetRepeat => {
                            let air = duty.used(now_ms());
                            companion.repeat_info(repeat_cfg, relays_sent, tx_dropped, (air * 1000 / 3_600_000) as u16);
                        }
                        companion::CompanionAction::SetRepeat(c) => {
                            repeat_cfg = c;
                            apply_repeat(&mut compat, &repeat_cfg);
                            save_repeat(&mut flash, &repeat_cfg);
                            println!("repeat: settings from app: mt {} mc {} mc txdelay {:.2} direct {:.2} mt x{:.2}", c.meshtastic, c.meshcore, c.mc_tx_delay_x100 as f32 / 100.0, c.mc_direct_tx_delay_x100 as f32 / 100.0, c.mt_delay_x100 as f32 / 100.0);
                        }
                        companion::CompanionAction::SetRadio(c) => {
                            // Persist, apply, retune and recompute the scan timings; no reboot.
                            save_radio(&mut flash, &c);
                            let rpt_before = { let m = compat.radio().meshcore; m.repeater.then_some((m.repeater_name, m.repeater_public_key)) };
                            compat.apply_radio(c);
                            let rpt_after = { let m = compat.radio().meshcore; m.repeater.then_some((m.repeater_name, m.repeater_public_key)) };
                            // Repeater identity switched on or renamed: advertise it now.
                            if rpt_after.is_some() && rpt_after != rpt_before {
                                announce_now = true;
                            }
                            mt_profile = compat.profile(everymesh_protocols::model::ProtocolId::Meshtastic);
                            mc_profile = compat.profile(everymesh_protocols::model::ProtocolId::MeshCore);
                            (mc_head_ms, mc_header_by, mc_frame_max) = mc_lock_timings(&mc_profile);
                            foreign = [(everymesh_protocols::model::ProtocolId::Meshtastic, mt_profile), (everymesh_protocols::model::ProtocolId::MeshCore, mc_profile)];
                            home = compat.home_profile(compat.mode);
                            mc_lock = None;
                            home_busy_since = 0;
                            radio.clear_preamble_seen();
                            if let Err(e) = radio.configure(&home).and_then(|_| radio.start_receive()) {
                                println!("radio error {:?}", e);
                            }
                            home_since = now_ms();
                            companion.set_radio(&compat);
                            companion.radio_info();
                            ui_net_names(&mut model, &compat);
                            print_radio(&compat);
                        }
                        companion::CompanionAction::AddPeer(k) => {
                            if compat.add_meshcore_peer(&k) {
                                println!("[MeshCore] contact key {:02x}{:02x}{:02x}{:02x}.. added", k[0], k[1], k[2], k[3]);
                            }
                        }
                        companion::CompanionAction::SetSettings(st) => {
                            println!("settings: {:?} (saving, rebooting)", st);
                            save_settings(&mut flash, &st);
                            // Let the END frame go out before restarting.
                            let mut reboot_at = now_ms() + 1500;
                            while now_ms() < reboot_at {
                                if tx_pending.is_empty() && companion.has_outgoing() {
                                    tx_pending = companion.take_outgoing();
                                }
                                if !tx_pending.is_empty() {
                                    let n = tx_pending.len().min(20);
                                    let _ = srv.do_work_with_notification(Some(NotificationData::new(tx_handle, &tx_pending[..n])));
                                    tx_pending.drain(..n);
                                } else {
                                    let _ = srv.do_work_with_notification(None);
                                    reboot_at = reboot_at.min(now_ms() + 300);
                                }
                            }
                            esp_hal::reset::software_reset();
                        }
                    }
                }
                for fs in sends {
                    let mut r = [0u8; 32];
                    lbt_rng.fill_bytes(&mut r);
                    // Unknown PKI key: send our NodeInfo asking for theirs first,
                    // like stock nodes; this DM goes out channel-encrypted.
                    if let everymesh_protocols::model::IdentityRef::Meshtastic(n) = fs.to {
                        if !compat.has_meshtastic_peer(n) {
                            if let Some(f) = compat.meshtastic_nodeinfo_to(n, true, now, r) {
                                txq.push(TxItem { proto: fs.proto, frame: f, due: now, relay: false, key: None, handle: None, what: "nodeinfo request" });
                            }
                            r.rotate_left(12);
                        }
                    }
                    // MeshCore DM: encoded with an attempt counter, ACK awaited.
                    if fs.proto == everymesh_protocols::model::ProtocolId::MeshCore && !fs.to.is_broadcast() {
                        let ts = compat.now_unix(now);
                        match compat.encode_meshcore_dm(&fs.to, &fs.text, ts, 0, now, r) {
                            Ok((f, code)) => {
                                if let Some(code) = code {
                                    pending_mc.push(PendingMcDm { to: fs.to.clone(), text: fs.text.clone(), ts, attempt: 0, code, frame: f.clone(), handle: Some(fs.handle), retry_at: u64::MAX });
                                }
                                txq.push(TxItem { proto: fs.proto, frame: f, due: now, relay: false, key: None, handle: Some(fs.handle), what: "dm" });
                            }
                            Err(e) => {
                                println!("[companion] encode error {}", e);
                                companion.foreign_sent(fs.handle, false);
                            }
                        }
                        continue;
                    }
                    match compat.encode_text_to(fs.proto, &fs.to, &fs.text, now, r) {
                        // Reported to the app once it is on air.
                        Ok(f) => {
                            if let everymesh_protocols::model::IdentityRef::Meshtastic(to) = fs.to {
                                if f.len() >= 16 {
                                    let id = u32::from_le_bytes([f[8], f[9], f[10], f[11]]);
                                    pending_dms.push(PendingDm { id, to, frame: f.clone(), handle: Some(fs.handle), sends: 1, retry_at: u64::MAX });
                                }
                            }
                            txq.push(TxItem { proto: fs.proto, frame: f, due: now, relay: false, key: None, handle: Some(fs.handle), what: "text" })
                        }
                        Err(e) => {
                            println!("[companion] encode error {}", e);
                            companion.foreign_sent(fs.handle, false);
                        }
                    }
                }
            }
            companion.push_new_messages(&model, now);
            if tx_pending.is_empty() && companion.has_outgoing() {
                tx_pending = companion.take_outgoing();
            }
            let mut notification = None;
            let mut sent_len = 0;
            if !tx_pending.is_empty() {
                let mut cccd = [0u8; 1];
                if srv.get_characteristic_value(tx_notify_enable_handle, 0, &mut cccd) == Some(1) && cccd[0] == 1 {
                    sent_len = tx_pending.len().min(20);
                    notification = Some(NotificationData::new(tx_handle, &tx_pending[..sent_len]));
                } else {
                    // No subscriber: nothing to deliver to.
                    tx_pending.clear();
                }
            }
            match srv.do_work_with_notification(notification) {
                Ok(WorkResult::GotDisconnected) => {
                    println!("ble: disconnected");
                    tx_pending.clear();
                    continue 'ble;
                }
                Ok(_) => {
                    if sent_len > 0 {
                        tx_pending.drain(..sent_len);
                    }
                }
                Err(e) => log::debug!("ble {:?}", e),
            }
        }
        // Sleep until something is due (light sleep is left to the board
        // integrator). Scanning never sleeps: the probes need the loop.
        let wake = node.next_wakeup();
        let now = now_ms();
        if wake > now + 5 && !scan && !frame_done && txq.is_empty() {
            delay.delay_millis(5);
        }
    }
    }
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
fn transmit_on(radio: &mut Sx126x<impl embedded_hal::spi::SpiDevice, Output<'static>, Output<'static>, Input<'static>, Input<'static>, Delay>, profile: &LoRaProfile, home: &LoRaProfile, frame: &[u8], delay: &Delay, rng: &mut impl RngCore) -> Result<(), everymesh_core::radio::RadioError> {
    let same = profile == home;
    let res = (if same { Ok(()) } else { radio.configure(profile) }).and_then(|_| {
        radio.start_receive()?;
        let mut tries = 0;
        while tries < 8 && radio.channel_busy().unwrap_or(false) {
            delay.delay_millis(5 + (rng.next_u32() % 25));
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

fn ble_now() -> u64 {
    esp_hal::time::now().duration_since_epoch().to_millis()
}

struct Writer<'a, 'b>(&'a mut Uart<'b, Blocking>);

impl core::fmt::Write for Writer<'_, '_> {
    fn write_str(&mut self, s: &str) -> core::fmt::Result {
        let _ = self.0.write_bytes(s.as_bytes());
        Ok(())
    }
}

#[allow(dead_code)]
fn _unused(_: Vec<u8>) {}
