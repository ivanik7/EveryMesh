//! Persisted node state: identity seed, settings and the other small
//! records, generic over `embedded_storage` (byte-addressed, read-modify-write
//! storage such as esp-storage's `FlashStorage`, or `RmwNorFlashStorage` on
//! top of a NOR flash driver). The addresses come from the platform
//! (`StorageMap`); the record layouts are fixed, so the same map reads the
//! same flash contents byte for byte.
//!
//! Records may share a sector (the seed sector holds seed, settings,
//! Wi-Fi, repeat, screen and position records): the storage driver must
//! preserve the rest of the sector on every write.

use alloc::vec::Vec;
use core::fmt::Debug;

use embedded_storage::{ReadStorage, Storage};
use everymesh_companion::{Mode, Settings};

use crate::compat;

/// Where each record lives. See docs/PORTING.md for the ESP32 (Heltec V3) map.
#[derive(Clone, Copy, Debug)]
pub struct StorageMap {
    /// 36 B identity seed: "MSS1" | seed[32].
    pub seed: u32,
    /// 42 B settings: "MSC1" | role | profile | tx_power | mode | beacon_s:u16le | name_len | name[31].
    pub settings: u32,
    /// 11 B repeater settings ("MSR2").
    pub repeat: u32,
    /// 6 B screen auto-off timeout ("MSD1").
    pub screen: u32,
    /// 10 B position sharing settings ("MSP1").
    pub position: u32,
    /// MeshCore peer keys: 5 + 64 x 32 B ("MSK1"), own sector.
    pub mc_peers: u32,
    /// Meshtastic PKI keys: 5 + 64 x 36 B ("MTK1"), own sector.
    pub mt_peers: u32,
    /// Radio settings of both networks: up to 1034 B ("MRC1"), own sector.
    pub radio: u32,
    /// ESP-IDF NVS partition of the original EveryMesh firmware
    /// `(address, length)`: its Ed25519 key becomes the seed on first boot.
    /// None on platforms that never ran that firmware.
    pub nvs: Option<(u32, usize)>,
}

const SEED_MAGIC: &[u8; 4] = b"MSS1";
const BAT_CAL_MAGIC: &[u8; 4] = b"MBC2";
const BAT_CAL_MAGIC_V1: &[u8; 4] = b"MBC1";
const BAT_CAL_OFFSET_FROM_POS: u32 = 0x40;

pub fn load_battery_cal<F: ReadStorage>(flash: &mut F, map: &StorageMap) -> (u16, u8) {
    let mut b = [0u8; 7];
    if flash.read(map.position + BAT_CAL_OFFSET_FROM_POS, &mut b).is_ok() {
        if &b[..4] == BAT_CAL_MAGIC {
            let p = u16::from_le_bytes([b[4], b[5]]);
            let m = if b[6] <= 1 { b[6] } else { 1 };
            if (700..=1300).contains(&p) {
                return (p, m);
            }
        } else if &b[..4] == BAT_CAL_MAGIC_V1 {
            let p = u16::from_le_bytes([b[4], b[5]]);
            if (700..=1300).contains(&p) {
                return (p, 1);
            }
        }
    }
    (1000, 1)
}

pub fn save_battery_cal<F: Storage>(flash: &mut F, map: &StorageMap, permille: u16, display_mode: u8) {
    let mut b = [0u8; 7];
    b[..4].copy_from_slice(BAT_CAL_MAGIC);
    b[4..6].copy_from_slice(&permille.to_le_bytes());
    b[6] = display_mode.min(1);
    let _ = flash.write(map.position + BAT_CAL_OFFSET_FROM_POS, &b);
}

/// Settings record (same sector as the seed, after it):
/// "MSC1" | role | profile | tx_power | mode | beacon_s:u16le | name_len | name[31].
/// An older "MSN1" name-only record is still read.
const SETTINGS_MAGIC: &[u8; 4] = b"MSC1";
const NAME_MAGIC: &[u8; 4] = b"MSN1";

pub fn default_settings(addr: &everymesh_core::identity::Address) -> Settings {
    Settings { name: alloc::format!("EveryMesh-{:02X}{:02X}", addr.0[6], addr.0[7]), role: 0, profile: 0, tx_power_dbm: 14, mode: Mode::Scan, beacon_interval_s: 120 }
}

/// The stored identity seed, or the original firmware's key from NVS.
/// None: nothing stored (create one with `save_seed`).
pub fn load_seed<F: ReadStorage>(flash: &mut F, map: &StorageMap) -> Option<[u8; 32]> {
    let mut buf = [0u8; 36];
    let _ = flash.read(map.seed, &mut buf);
    if &buf[..4] == SEED_MAGIC {
        let mut s = [0u8; 32];
        s.copy_from_slice(&buf[4..]);
        return Some(s);
    }
    if let Some((nvs_addr, nvs_len)) = map.nvs {
        let mut nvs = alloc::vec![0u8; nvs_len];
        if flash.read(nvs_addr, &mut nvs).is_ok() {
            if let Some(s) = everymesh_core::platform::nvs::original_identity_seed(&nvs) {
                println!("identity: reusing the original EveryMesh firmware's Ed25519 key from NVS");
                return Some(s);
            }
        }
    }
    None
}

pub fn save_seed<F: Storage>(flash: &mut F, map: &StorageMap, s: &[u8; 32]) {
    let mut buf = [0u8; 36];
    buf[..4].copy_from_slice(SEED_MAGIC);
    buf[4..].copy_from_slice(s);
    let _ = flash.write(map.seed, &buf);
}

pub fn load_settings<F: ReadStorage>(flash: &mut F, map: &StorageMap, addr: &everymesh_core::identity::Address) -> Settings {
    let mut d = default_settings(addr);
    let mut buf = [0u8; 42];
    if flash.read(map.settings, &mut buf).is_err() {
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

pub fn save_settings<F: Storage>(flash: &mut F, map: &StorageMap, st: &Settings)
where
    F::Error: Debug,
{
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
    if let Err(e) = flash.write(map.settings, &buf) {
        log::warn!("settings save failed {:?}", e);
    }
}

/// Repeater flags (own record, the settings record has no spare byte):
/// Repeater settings: "MSR2" | flags (bit 0 Meshtastic, bit 1 MeshCore) |
/// mc_tx_delay_x100:u16le | mc_direct_tx_delay_x100:u16le | mt_delay_x100:u16le.
/// The older "MSR1" | flags record is still read. Missing = defaults.
const REPEAT_MAGIC: &[u8; 4] = b"MSR2";
const REPEAT_MAGIC_V1: &[u8; 4] = b"MSR1";

pub fn load_repeat<F: ReadStorage>(flash: &mut F, map: &StorageMap) -> everymesh_companion::RepeatConfig {
    let mut c = everymesh_companion::RepeatConfig::default();
    let mut buf = [0u8; 11];
    if flash.read(map.repeat, &mut buf).is_ok() {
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

pub fn save_repeat<F: Storage>(flash: &mut F, map: &StorageMap, c: &everymesh_companion::RepeatConfig)
where
    F::Error: Debug,
{
    let mut buf = [0u8; 11];
    buf[..4].copy_from_slice(REPEAT_MAGIC);
    buf[4] = u8::from(c.meshtastic) | (u8::from(c.meshcore) << 1);
    buf[5..7].copy_from_slice(&c.mc_tx_delay_x100.to_le_bytes());
    buf[7..9].copy_from_slice(&c.mc_direct_tx_delay_x100.to_le_bytes());
    buf[9..11].copy_from_slice(&c.mt_delay_x100.to_le_bytes());
    if let Err(e) = flash.write(map.repeat, &buf) {
        log::warn!("repeat settings save failed {:?}", e);
    }
}

/// MeshCore peer keys (adverts heard + app contacts), so direct messages
/// still decrypt after a reboot. Own sector (the seed sector is full of
/// small records): "MSK1" | count:u8 | count x 32-byte keys (oldest first).
const PEERS_MAGIC: &[u8; 4] = b"MSK1";

pub fn load_peers<F: ReadStorage>(flash: &mut F, map: &StorageMap) -> Vec<[u8; 32]> {
    let mut head = [0u8; 5];
    let mut out = Vec::new();
    if flash.read(map.mc_peers, &mut head).is_ok() && &head[..4] == PEERS_MAGIC {
        let n = (head[4] as usize).min(64);
        let mut buf = alloc::vec![0u8; n * 32];
        if flash.read(map.mc_peers + 5, &mut buf).is_ok() {
            for c in buf.chunks_exact(32) {
                let mut k = [0u8; 32];
                k.copy_from_slice(c);
                out.push(k);
            }
        }
    }
    out
}

pub fn save_peers<F: Storage>(flash: &mut F, map: &StorageMap, keys: &[[u8; 32]])
where
    F::Error: Debug,
{
    let n = keys.len().min(64);
    let mut buf = alloc::vec![0u8; 5 + n * 32];
    buf[..4].copy_from_slice(PEERS_MAGIC);
    buf[4] = n as u8;
    for (i, k) in keys[keys.len() - n..].iter().enumerate() {
        buf[5 + i * 32..5 + (i + 1) * 32].copy_from_slice(k);
    }
    if let Err(e) = flash.write(map.mc_peers, &buf) {
        log::warn!("peer keys save failed {:?}", e);
    }
}

/// Meshtastic PKI keys of other nodes (learned from their NodeInfo), so
/// PKI direct messages still work after a reboot. Own sector:
/// "MTK1" | count:u8 | count x (node num u32le, 32-byte key).
const MT_PEERS_MAGIC: &[u8; 4] = b"MTK1";

pub fn load_mt_peers<F: ReadStorage>(flash: &mut F, map: &StorageMap) -> Vec<(u32, [u8; 32])> {
    let mut head = [0u8; 5];
    let mut out = Vec::new();
    if flash.read(map.mt_peers, &mut head).is_ok() && &head[..4] == MT_PEERS_MAGIC {
        let n = (head[4] as usize).min(64);
        let mut buf = alloc::vec![0u8; n * 36];
        if flash.read(map.mt_peers + 5, &mut buf).is_ok() {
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

pub fn save_mt_peers<F: Storage>(flash: &mut F, map: &StorageMap, keys: &[(u32, [u8; 32])])
where
    F::Error: Debug,
{
    let n = keys.len().min(64);
    let mut buf = alloc::vec![0u8; 5 + n * 36];
    buf[..4].copy_from_slice(MT_PEERS_MAGIC);
    buf[4] = n as u8;
    for (i, (num, k)) in keys[keys.len() - n..].iter().enumerate() {
        let o = 5 + i * 36;
        buf[o..o + 4].copy_from_slice(&num.to_le_bytes());
        buf[o + 4..o + 36].copy_from_slice(k);
    }
    if let Err(e) = flash.write(map.mt_peers, &buf) {
        log::warn!("meshtastic keys save failed {:?}", e);
    }
}

/// Position sharing settings: "MSP1" | flags | interval_s:u32le | precision.
const POSITION_MAGIC: &[u8; 4] = b"MSP1";

pub fn load_position_cfg<F: ReadStorage>(flash: &mut F, map: &StorageMap) -> everymesh_companion::PositionConfig {
    let mut b = [0u8; 10];
    let mut c = everymesh_companion::PositionConfig::default();
    if flash.read(map.position, &mut b).is_ok() && &b[..4] == POSITION_MAGIC {
        c.mt_broadcast = b[4] & 1 != 0;
        c.mc_share = b[4] & 2 != 0;
        c.mt_interval_s = u32::from_le_bytes([b[5], b[6], b[7], b[8]]).max(60);
        c.mt_precision_bits = b[9].clamp(1, 32);
    }
    c
}

pub fn save_position_cfg<F: Storage>(flash: &mut F, map: &StorageMap, c: &everymesh_companion::PositionConfig)
where
    F::Error: Debug,
{
    let mut b = [0u8; 10];
    b[..4].copy_from_slice(POSITION_MAGIC);
    b[4] = u8::from(c.mt_broadcast) | (u8::from(c.mc_share) << 1);
    b[5..9].copy_from_slice(&c.mt_interval_s.to_le_bytes());
    b[9] = c.mt_precision_bits;
    if let Err(e) = flash.write(map.position, &b) {
        log::warn!("position settings save failed {:?}", e);
    }
}

/// Radio / network settings of both networks (own sector):
/// "MRC1" | len:u16le | RADIO companion frame (0xAA | len | 0x94 | RadioConfig,
/// docs/COMPANION_EXTENSIONS.md) | fnv1a32(frame):u32le. Missing / invalid record
/// = stock defaults (`compat::default_radio`). A new layout gets a new magic.
const RADIO_MAGIC: &[u8; 4] = b"MRC1";
const RADIO_MAX_LEN: usize = 1024;

fn fnv1a32(b: &[u8]) -> u32 {
    b.iter().fold(0x811c_9dc5u32, |h, &x| (h ^ x as u32).wrapping_mul(0x0100_0193))
}

pub fn load_radio<F: ReadStorage>(flash: &mut F, map: &StorageMap) -> Option<everymesh_companion::RadioConfig> {
    let mut head = [0u8; 6];
    flash.read(map.radio, &mut head).ok()?;
    if &head[..4] != RADIO_MAGIC {
        return None;
    }
    let n = u16::from_le_bytes([head[4], head[5]]) as usize;
    if !(3..=RADIO_MAX_LEN).contains(&n) {
        return None;
    }
    let mut buf = alloc::vec![0u8; n + 4];
    flash.read(map.radio + 6, &mut buf).ok()?;
    let (frame, sum) = buf.split_at(n);
    if fnv1a32(frame) != u32::from_le_bytes([sum[0], sum[1], sum[2], sum[3]]) {
        return None;
    }
    match everymesh_companion::Response::decode(&frame[3..]).ok()? {
        everymesh_companion::Response::Radio(c) if compat::validate_radio(&c).is_ok() => Some(c),
        _ => None,
    }
}

pub fn save_radio<F: Storage>(flash: &mut F, map: &StorageMap, c: &everymesh_companion::RadioConfig)
where
    F::Error: Debug,
{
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
    if let Err(e) = flash.write(map.radio, &buf) {
        log::warn!("radio settings save failed {:?}", e);
    }
}

/// Screen auto-off timeout (own record, settings has no spare byte):
/// "MSD1" | seconds:u16le (0 = never). Missing record = `SCREEN_TIMEOUT_DEFAULT_S`.
const SCREEN_MAGIC: &[u8; 4] = b"MSD1";
pub const SCREEN_TIMEOUT_DEFAULT_S: u32 = 60;

pub fn load_screen_timeout<F: ReadStorage>(flash: &mut F, map: &StorageMap) -> u32 {
    let mut buf = [0u8; 6];
    if flash.read(map.screen, &mut buf).is_ok() && &buf[..4] == SCREEN_MAGIC {
        return u16::from_le_bytes([buf[4], buf[5]]) as u32;
    }
    SCREEN_TIMEOUT_DEFAULT_S
}

pub fn save_screen_timeout<F: Storage>(flash: &mut F, map: &StorageMap, s: u32)
where
    F::Error: Debug,
{
    let mut buf = [0u8; 6];
    buf[..4].copy_from_slice(SCREEN_MAGIC);
    buf[4..].copy_from_slice(&(s.min(u16::MAX as u32) as u16).to_le_bytes());
    if let Err(e) = flash.write(map.screen, &buf) {
        log::warn!("screen timeout save failed {:?}", e);
    }
}
