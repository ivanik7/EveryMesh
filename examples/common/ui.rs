//! Device UI for 128x64 SSD1306 OLEDs: a pixel framebuffer driver, a 5x7
//! font (plus 2x scaling), small icons, and the screens described in
//! `docs/UI.md`. The look borrows the inverted status bar and signal/battery
//! icons from Meshtastic and the contact/message lists from MeshCore; what is
//! EveryMesh's own is that every list mixes the three networks, each entry
//! tagged with its protocol badge and an honest security label.
//!
//! One button drives everything: short press moves the cursor (and past the
//! last entry, to the next screen of the ring Home > Chats > Networks >
//! Signal > Node > Settings), long press acts on the selected entry.
//!
//! The screens read a [`UiModel`] that the firmware keeps up to date from
//! `Node` events and the compatibility layer, so the code here has no radio
//! or protocol logic.

use core::fmt::Write;

#[path = "logo.rs"]
mod logo;

#[path = "font.rs"]
mod font;

use embedded_hal::i2c::I2c;
use everymesh_core::identity::Address;
use everymesh_core::node::{Node, Protection};
use everymesh_core::protocol::Role;
use everymesh_core::radio::RadioStats;
use everymesh_protocols::model::{ContentType, IdentityRef, ProtocolId, SecurityLevel, UnifiedMessage};

pub const WIDTH: usize = 128;
pub const HEIGHT: usize = 64;
const PAGES: usize = HEIGHT / 8;

/// Show the device's own labels in Russian (`false`: English).
pub const LANG_RU: bool = true;

/// Pick a UI label for the configured language.
const fn tr(en: &'static str, ru: &'static str) -> &'static str {
    if LANG_RU {
        ru
    } else {
        en
    }
}

// ---------------------------------------------------------------- icons

/// Row bitmaps, bit 7 = leftmost pixel, one byte per row.
const ICON_STAR: [u8; 7] = [0x10, 0x10, 0xFE, 0x7C, 0x38, 0x6C, 0x44];
/// 12x12 star for the splash screen.
const LOGO_STAR: [u16; 12] = [0x060, 0x060, 0x0F0, 0x0F0, 0xFFF, 0x7FE, 0x3FC, 0x1F8, 0x1F8, 0x3CC, 0x786, 0xC03];
const ICON_LOCK: [u8; 7] = [0x70, 0x88, 0x88, 0xF8, 0xF8, 0xD8, 0xF8];
const ICON_LOCK_OPEN: [u8; 7] = [0x70, 0x88, 0x08, 0xF8, 0xF8, 0xD8, 0xF8];
const ICON_BRIDGE: [u8; 7] = [0x20, 0x7E, 0x20, 0x00, 0x08, 0xFC, 0x08];
const ICON_MOON: [u8; 7] = [0x38, 0x60, 0xC0, 0xC0, 0xC0, 0x60, 0x38];
const ICON_ANCHOR: [u8; 7] = [0x20, 0x50, 0x20, 0xF8, 0x20, 0xA8, 0x70];
const ICON_ANTENNA: [u8; 7] = [0x88, 0x50, 0x20, 0x20, 0x20, 0x20, 0x20];
const ICON_WIFI: [u8; 7] = [0x7C, 0x82, 0x38, 0x44, 0x10, 0x10, 0x00];
const ICON_MAIL_W: usize = 9;
const ICON_MAIL: [u16; 7] = [0x1FF, 0x101, 0x183, 0x145, 0x129, 0x111, 0x1FF];

// ---------------------------------------------------------------- driver

pub struct Ssd1306<I> {
    i2c: I,
    addr: u8,
    buf: [u8; WIDTH * PAGES],
    prev: [u8; WIDTH * PAGES],
    dirty: [bool; PAGES],
}

impl<I: I2c> Ssd1306<I> {
    pub fn new(i2c: I, addr: u8) -> Self {
        Self { i2c, addr, buf: [0; WIDTH * PAGES], prev: [0xFF; WIDTH * PAGES], dirty: [true; PAGES] }
    }

    fn cmd(&mut self, c: &[u8]) -> Result<(), I::Error> {
        let mut b = [0u8; 8];
        b[0] = 0x00;
        let n = c.len().min(7);
        b[1..1 + n].copy_from_slice(&c[..n]);
        self.i2c.write(self.addr, &b[..1 + n])
    }

    /// Init sequence (datasheet 128x64, charge pump on).
    pub fn init(&mut self) -> Result<(), I::Error> {
        for c in [&[0xAEu8][..], &[0xD5, 0x80], &[0xA8, 0x3F], &[0xD3, 0x00], &[0x40], &[0x8D, 0x14], &[0x20, 0x02], &[0xA1], &[0xC8], &[0xDA, 0x12], &[0x81, 0xCF], &[0xD9, 0xF1], &[0xDB, 0x40], &[0xA4], &[0xA6], &[0x2E], &[0xAF]] {
            self.cmd(c)?;
        }
        self.clear();
        self.flush()
    }

    /// Display on/off (contents are kept in RAM). Off is sleep mode with
    /// the charge pump disabled (panel dark, ~10 uA); on re-enables the pump
    /// before leaving sleep, as the datasheet requires.
    pub fn power(&mut self, on: bool) -> Result<(), I::Error> {
        if on {
            self.cmd(&[0x8D, 0x14])?;
            self.cmd(&[0xAF])
        } else {
            self.cmd(&[0xAE])?;
            self.cmd(&[0x8D, 0x10])
        }
    }

    pub fn clear(&mut self) {
        self.buf.fill(0);
        self.dirty.fill(true);
    }

    /// Write dirty pages only.
    pub fn flush(&mut self) -> Result<(), I::Error> {
        self.flush_pages(PAGES)
    }

    /// Write up to `max` dirty pages (about 3 ms each at 400 kHz), so a
    /// firmware loop that must keep polling the radio can spread a redraw
    /// over several iterations. Returns Ok when nothing is left dirty.
    pub fn flush_pages(&mut self, max: usize) -> Result<(), I::Error> {
        let mut n = 0;
        for p in 0..PAGES {
            if !self.dirty[p] {
                continue;
            }
            let start = p * WIDTH;
            let end = start + WIDTH;
            if self.buf[start..end] == self.prev[start..end] {
                self.dirty[p] = false;
                continue;
            }
            if n >= max {
                break;
            }
            // Write each 128-byte page in 16-byte chunks (17 B with 0x40 prefix)
            // so every I2C transaction fits inside ESP32-S3's 32-byte hardware
            // TX FIFO and cannot underrun when Wi-Fi/BLE interrupts fire.
            for seg in 0..8usize {
                let col = (seg * 16) as u8;
                self.cmd(&[0xB0 | p as u8, col & 0x0F, 0x10 | (col >> 4)])?;
                let mut chunk = [0x40u8; 17];
                let off = start + seg * 16;
                chunk[1..].copy_from_slice(&self.buf[off..off + 16]);
                self.i2c.write(self.addr, &chunk)?;
            }
            self.prev[start..end].copy_from_slice(&self.buf[start..end]);
            self.dirty[p] = false;
            n += 1;
        }
        Ok(())
    }

    pub fn is_dirty(&self) -> bool {
        self.dirty.iter().any(|d| *d)
    }

    #[inline]
    pub fn pixel(&mut self, x: i32, y: i32, on: bool) {
        if x < 0 || y < 0 || x >= WIDTH as i32 || y >= HEIGHT as i32 {
            return;
        }
        let (x, y) = (x as usize, y as usize);
        let i = (y / 8) * WIDTH + x;
        let m = 1 << (y % 8);
        if on {
            self.buf[i] |= m;
        } else {
            self.buf[i] &= !m;
        }
        self.dirty[y / 8] = true;
    }

    pub fn fill_rect(&mut self, x: i32, y: i32, w: i32, h: i32, on: bool) {
        for yy in y..y + h {
            for xx in x..x + w {
                self.pixel(xx, yy, on);
            }
        }
    }

    pub fn rect(&mut self, x: i32, y: i32, w: i32, h: i32) {
        self.hline(x, y, w);
        self.hline(x, y + h - 1, w);
        self.vline(x, y, h);
        self.vline(x + w - 1, y, h);
    }

    pub fn hline(&mut self, x: i32, y: i32, w: i32) {
        for xx in x..x + w {
            self.pixel(xx, y, true);
        }
    }

    pub fn vline(&mut self, x: i32, y: i32, h: i32) {
        for yy in y..y + h {
            self.pixel(x, yy, true);
        }
    }

    /// XOR a rectangle (used for the cursor and inverted bars).
    pub fn invert_rect(&mut self, x: i32, y: i32, w: i32, h: i32) {
        for yy in y.max(0)..(y + h).min(HEIGHT as i32) {
            for xx in x.max(0)..(x + w).min(WIDTH as i32) {
                let i = (yy as usize / 8) * WIDTH + xx as usize;
                self.buf[i] ^= 1 << (yy % 8);
            }
            self.dirty[yy as usize / 8] = true;
        }
    }

    /// Draw a glyph with its top-left corner at (x, y), scaled by `s`.
    fn glyph(&mut self, x: i32, y: i32, ch: char, s: i32, on: bool) {
        let g = font::glyph(ch);
        for (i, col) in g.iter().enumerate() {
            for b in 0..7 {
                if col & (1 << b) != 0 {
                    self.fill_rect(x + i as i32 * s, y + b * s, s, s, on);
                }
            }
        }
    }

    /// Text with the top-left corner at (x, y). Returns the x after the text.
    pub fn text(&mut self, x: i32, y: i32, s: &str) -> i32 {
        self.text_on(x, y, s, true)
    }

    pub fn text_on(&mut self, x: i32, y: i32, s: &str, on: bool) -> i32 {
        self.chars_on(x, y, s.chars(), 1, on)
    }

    fn chars_on(&mut self, x: i32, y: i32, chars: impl Iterator<Item = char>, scale: i32, on: bool) -> i32 {
        let mut cx = x;
        for ch in chars {
            if cx >= WIDTH as i32 {
                break;
            }
            self.glyph(cx, y, ch, scale, on);
            cx += font::ADVANCE * scale;
        }
        cx
    }

    /// At most `max` characters of `s`; a longer string ends in '…'.
    pub fn text_fit(&mut self, x: i32, y: i32, s: &str, max: usize, on: bool) -> i32 {
        if s.chars().nth(max).is_none() {
            self.text_on(x, y, s, on)
        } else {
            let cx = self.chars_on(x, y, s.chars().take(max.saturating_sub(1)), 1, on);
            self.chars_on(cx, y, core::iter::once('…'), 1, on)
        }
    }

    /// Double-size text (10x14 per glyph, 12 px pitch).
    pub fn text_2x(&mut self, x: i32, y: i32, s: &str) -> i32 {
        self.chars_on(x, y, s.chars(), 2, true)
    }

    /// Text right-aligned so that it ends at `right`.
    pub fn text_right(&mut self, right: i32, y: i32, s: &str) -> i32 {
        let x = right - font::width(s) + 1;
        self.text(x, y, s)
    }

    /// Right-aligned text with explicit pixel polarity (`on = false` for dark
    /// text on an inverted bar). Returns the leftmost x coordinate drawn.
    pub fn text_right_on(&mut self, right: i32, y: i32, s: &str, on: bool) -> i32 {
        let x = right - font::width(s) + 1;
        self.text_on(x, y, s, on);
        x
    }

    pub fn icon8(&mut self, x: i32, y: i32, rows: &[u8], on: bool) {
        for (r, bits) in rows.iter().enumerate() {
            for c in 0..8 {
                if bits & (0x80 >> c) != 0 {
                    self.pixel(x + c, y + r as i32, on);
                }
            }
        }
    }

    pub fn icon16(&mut self, x: i32, y: i32, rows: &[u16], w: usize, on: bool) {
        for (r, bits) in rows.iter().enumerate() {
            for c in 0..w {
                if bits & (1 << (w - 1 - c)) != 0 {
                    self.pixel(x + c as i32, y + r as i32, on);
                }
            }
        }
    }

    /// Row-major 1-bit bitmap, MSB first, rows padded to whole bytes.
    pub fn bitmap(&mut self, x: i32, y: i32, w: usize, h: usize, data: &[u8]) {
        let bpr = w.div_ceil(8);
        for r in 0..h {
            for c in 0..w {
                if data.get(r * bpr + c / 8).map(|b| b & (0x80 >> (c % 8)) != 0).unwrap_or(false) {
                    self.pixel(x + c as i32, y + r as i32, true);
                }
            }
        }
    }

    /// Meshtastic-style signal bars (4 bars, 9x7) for an RSSI in dBm.
    pub fn bars(&mut self, x: i32, y: i32, rssi: i16, on: bool) {
        let level = if rssi == 0 { 0 } else if rssi > -80 { 4 } else if rssi > -95 { 3 } else if rssi > -110 { 2 } else { 1 };
        for b in 0..4 {
            let h = 1 + 2 * b;
            if b < level {
                self.fill_rect(x + b * 2 + (b.max(0)), y + 7 - h, 2, h, on);
            } else {
                self.fill_rect(x + b * 2 + b, y + 6, 2, 1, on);
            }
        }
    }

    /// Battery outline 12x7:
    /// - `None`: no battery fitted (crossed-out outline)
    /// - `Some(p)` with `charging = true`: lightning bolt inside
    /// - `Some(p)` with `charging = false`: fill proportional to `p`
    pub fn battery(&mut self, x: i32, y: i32, percent: Option<u8>, charging: bool, on: bool) {
        self.fill_rect(x, y, 11, 7, on);
        self.fill_rect(x + 1, y + 1, 9, 5, !on);
        self.fill_rect(x + 11, y + 2, 1, 3, on);
        match percent {
            Some(_) if charging => {
                // Crisp lightning bolt inside the battery outline.
                self.pixel(x + 6, y + 1, on);
                self.pixel(x + 5, y + 2, on);
                self.pixel(x + 4, y + 3, on);
                self.pixel(x + 5, y + 3, on);
                self.pixel(x + 6, y + 3, on);
                self.pixel(x + 7, y + 3, on);
                self.pixel(x + 6, y + 4, on);
                self.pixel(x + 5, y + 5, on);
            }
            Some(p) => {
                let w = (p as i32 * 9 + 50) / 100;
                self.fill_rect(x + 1, y + 1, w.min(9), 5, on);
            }
            None => {
                // No battery fitted: crisp X inside the outline.
                for i in 0..5 {
                    self.pixel(x + 3 + i, y + 1 + i, on);
                    self.pixel(x + 7 - i, y + 1 + i, on);
                }
            }
        }
    }

    /// Protocol badge (7x9): a star for EveryMesh, an inverted box with a
    /// letter for foreign networks.
    pub fn badge(&mut self, x: i32, y: i32, p: Proto, on: bool) {
        match p {
            Proto::Star => self.icon8(x, y + 1, &ICON_STAR, on),
            Proto::Meshtastic | Proto::MeshCore | Proto::Unknown => {
                self.fill_rect(x, y, 7, 9, on);
                self.glyph(x + 1, y + 1, p.letter(), 1, !on);
            }
        }
    }
}

// ---------------------------------------------------------------- model

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Proto {
    Star,
    Meshtastic,
    MeshCore,
    Unknown,
}

impl Proto {
    pub fn from_id(p: ProtocolId) -> Self {
        match p {
            ProtocolId::EveryMesh => Self::Star,
            ProtocolId::Meshtastic => Self::Meshtastic,
            ProtocolId::MeshCore => Self::MeshCore,
            _ => Self::Unknown,
        }
    }
    pub fn letter(self) -> char {
        match self {
            Self::Star => '*',
            Self::Meshtastic => 'M',
            Self::MeshCore => 'C',
            Self::Unknown => '?',
        }
    }
    pub fn name(self) -> &'static str {
        match self {
            Self::Star => "EveryMesh",
            Self::Meshtastic => "Meshtastic",
            Self::MeshCore => "MeshCore",
            Self::Unknown => "unknown",
        }
    }
    /// Name for the screen (only "unknown" is translated).
    fn label(self) -> &'static str {
        match self {
            Self::Unknown => tr("unknown", "неизв."),
            _ => self.name(),
        }
    }
}

/// Security label shown next to nodes and messages.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Sec {
    /// Noise XX session established.
    E2e,
    /// Sealed envelope.
    Envelope,
    /// Network group key.
    Group,
    /// Foreign shared channel key.
    Channel,
    /// Foreign direct message with per-node keys.
    Direct,
    /// Crossed a gateway.
    Bridged,
    /// Plaintext.
    Plain,
    /// Encrypted, no key.
    Opaque,
    /// Nothing exchanged yet.
    None,
}

impl Sec {
    pub fn from_level(l: &SecurityLevel) -> Self {
        match l {
            SecurityLevel::EveryMeshE2E => Self::E2e,
            SecurityLevel::EveryMeshEnvelope => Self::Envelope,
            SecurityLevel::EveryMeshGroup => Self::Group,
            SecurityLevel::Plaintext => Self::Plain,
            SecurityLevel::ForeignSharedKey { .. } => Self::Channel,
            SecurityLevel::ForeignDirect { .. } => Self::Direct,
            SecurityLevel::Undecryptable { .. } => Self::Opaque,
            SecurityLevel::Bridged { .. } => Self::Bridged,
        }
    }
    pub fn from_protection(p: Protection) -> Self {
        match p {
            Protection::Session => Self::E2e,
            Protection::Envelope => Self::Envelope,
            Protection::Group => Self::Group,
            Protection::Plaintext => Self::Plain,
        }
    }
    /// Three-character label.
    pub fn short(self) -> &'static str {
        match self {
            Self::E2e => "E2E",
            Self::Envelope => "ENV",
            Self::Group => "GRP",
            Self::Channel => "CH",
            Self::Direct => "DM",
            Self::Bridged => "BR",
            Self::Plain => "TXT",
            Self::Opaque => "?",
            Self::None => "--",
        }
    }
    /// One-line description, at most 20 characters.
    pub fn long(self) -> &'static str {
        match self {
            Self::E2e => tr("E2E, fwd secrecy", "Сквозное, PFS"),
            Self::Envelope => tr("Sealed envelope", "Запечат. конверт"),
            Self::Group => tr("Network group key", "Групп. ключ сети"),
            Self::Channel => tr("Shared channel key", "Общий ключ канала"),
            Self::Direct => tr("Direct, node keys", "Личн., ключи узлов"),
            Self::Bridged => tr("Bridged, gateway", "Через шлюз"),
            Self::Plain => tr("PLAINTEXT", "БЕЗ ШИФРА"),
            Self::Opaque => tr("Encrypted, no key", "Шифр, нет ключа"),
            Self::None => tr("No session yet", "Нет сессии"),
        }
    }
    /// Whether to draw a closed lock, an open lock or nothing.
    fn lock(self) -> Option<bool> {
        match self {
            Self::E2e | Self::Envelope | Self::Direct => Some(true),
            Self::Group | Self::Channel | Self::Bridged | Self::Opaque => Some(false),
            Self::Plain | Self::None => None,
        }
    }
}

/// Up to 16 characters: 32 bytes hold 16 Cyrillic (2-byte) characters.
pub type Name = heapless::String<32>;

/// At most `max_chars` characters of `s` that fit in a `heapless::String<N>`
/// (collecting chars into one panics once multi-byte text, e.g. Cyrillic,
/// exceeds its byte capacity).
pub fn fit<const N: usize>(s: &str, max_chars: usize) -> heapless::String<N> {
    let mut o = heapless::String::new();
    for c in s.chars().take(max_chars) {
        if o.push(c).is_err() {
            break;
        }
    }
    o
}

/// Meshtastic power.h OCV_ARRAY: single-cell Li-ion open-circuit voltage
/// (mV) for 100 %, 90 % ... 0 %.
pub const OCV_MV: [u32; 11] = [4190, 4050, 3990, 3890, 3800, 3720, 3630, 3530, 3420, 3300, 3100];
/// Below this there is no battery (Meshtastic: OCV[last] - 500).
pub const NO_BATTERY_MV: u32 = 2600;
/// Above this the board is on USB / charging (Meshtastic: OCV[0] + 10).
pub const CHARGING_MV: u32 = 4200;

/// Battery state of charge like Meshtastic's AnalogBatteryLevel: linear
/// interpolation in the OCV table, clamped to 0..=100.
pub fn battery_percent_from_mv(mv: u32) -> u8 {
    for (i, &ocv) in OCV_MV.iter().enumerate() {
        if ocv <= mv {
            if i == 0 {
                return 100;
            }
            let span = (OCV_MV[i - 1] - ocv) as f32;
            let soc = 100.0 / 10.0 * (10.0 - i as f32 + (mv - ocv) as f32 / span);
            return soc.clamp(0.0, 100.0) as u8;
        }
    }
    0
}

/// Message history kept for the screens and GET_MESSAGES.
pub const MAX_MSGS: usize = 64;
/// Longest message text kept, in bytes (cut on a char boundary).
pub const MAX_TEXT: usize = 200;

fn clip_text(s: &str) -> alloc::string::String {
    let mut n = s.len().min(MAX_TEXT);
    while n > 0 && !s.is_char_boundary(n) {
        n -= 1;
    }
    alloc::string::String::from(&s[..n])
}

#[derive(Clone, Debug)]
pub struct UiNode {
    pub proto: Proto,
    pub key: IdentityRef,
    pub name: Name,
    pub rssi: i16,
    pub sec: Sec,
    pub hops: u8,
    pub sleeping: bool,
    pub anchor: bool,
    pub last_seen: u64,
    /// Degrees x 1e7; both 0 = unknown.
    pub lat_e7: i32,
    pub lon_e7: i32,
}

/// Application payload of a EveryMesh DATA message: text, or a position
/// record `[0x01][lat_e7 i32 BE][lon_e7 i32 BE]` (9 bytes).
pub const APP_POSITION: u8 = 0x01;

#[allow(dead_code)] // EveryMesh position payloads (off the air in this build)
pub fn encode_position(lat_e7: i32, lon_e7: i32) -> [u8; 9] {
    let mut b = [0u8; 9];
    b[0] = APP_POSITION;
    b[1..5].copy_from_slice(&lat_e7.to_be_bytes());
    b[5..9].copy_from_slice(&lon_e7.to_be_bytes());
    b
}

pub fn decode_position(payload: &[u8]) -> Option<(i32, i32)> {
    if payload.len() == 9 && payload[0] == APP_POSITION {
        Some((i32::from_be_bytes([payload[1], payload[2], payload[3], payload[4]]), i32::from_be_bytes([payload[5], payload[6], payload[7], payload[8]])))
    } else {
        None
    }
}

/// "12.3456789" -> 123456789 (degrees x 1e7).
pub fn parse_coord_e7(s: &str) -> Option<i32> {
    let (neg, s) = match s.strip_prefix('-') {
        Some(r) => (true, r),
        None => (false, s),
    };
    let (int, frac) = s.split_once('.').unwrap_or((s, ""));
    let mut v: i64 = int.parse::<i64>().ok()?;
    v *= 10_000_000;
    let mut scale = 1_000_000i64;
    for c in frac.bytes().take(7) {
        v += (c.checked_sub(b'0')? as i64) * scale;
        scale /= 10;
    }
    Some(if neg { -v } else { v } as i32)
}

#[derive(Clone, Debug)]
pub struct UiMsg {
    /// Node-local sequence number (1-based, from `UiModel::total_msgs`).
    pub seq: u32,
    pub proto: Proto,
    pub from_id: IdentityRef,
    pub from: Name,
    pub channel: Name,
    pub text: alloc::string::String,
    pub sec: Sec,
    pub rssi: i16,
    pub hops: u8,
    pub at: u64,
    pub unread: bool,
    /// Path as the protocol tells it (last relay / repeater hashes).
    pub via: Name,
}

#[derive(Clone, Debug)]
pub struct UiNet {
    pub proto: Proto,
    pub name: Name,
    pub nodes: u8,
    pub rssi: i16,
    pub frames: u32,
    pub last_seen: u64,
}

/// Everything the screens show. Filled by the firmware.
pub struct UiModel {
    pub name: Name,
    pub short_id: heapless::String<10>,
    pub role: Role,
    pub nodes: heapless::Vec<UiNode, 16>,
    /// Newest first, at most `MAX_MSGS` (on the heap).
    pub msgs: alloc::vec::Vec<UiMsg>,
    pub nets: heapless::Vec<UiNet, 4>,
    pub compat: Option<Proto>,
    /// Parked on Meshtastic, CAD-probing MeshCore.
    pub scan: bool,
    pub bridge: bool,
    pub battery_mv: Option<u32>,
    /// Status-bar battery style: 0 = icon, 1 = percentage digits.
    pub battery_display_mode: u8,
    pub rssi_hist: [i16; 56],
    pub hist_len: usize,
    last_rx_frames: u32,
    pub screen_on: bool,
    pub last_activity: u64,
    pub screen_timeout_s: u32,
    /// Messages ever pushed (for the popup trigger).
    pub total_msgs: u32,
    /// Active Wi-Fi pairing PIN (6-digit code, expires_at_ms).
    pub pair_pin: Option<(u32, u64)>,
    /// Current Wi-Fi IPv4 address when connected.
    pub wifi_ip: Option<[u8; 4]>,
}

impl UiModel {
    pub fn new(name: &str, addr: Address, role: Role) -> Self {
        let mut short_id = heapless::String::new();
        let s = u32::from_be_bytes([addr.0[4], addr.0[5], addr.0[6], addr.0[7]]);
        let _ = write!(short_id, "{:04X}.{:04X}", s >> 16, s & 0xFFFF);
        // EveryMesh is off the air: only the foreign networks are listed.
        let mut nets = heapless::Vec::new();
        let _ = nets.push(UiNet { proto: Proto::Meshtastic, name: Name::try_from("LongFast").unwrap_or_default(), nodes: 0, rssi: 0, frames: 0, last_seen: 0 });
        let _ = nets.push(UiNet { proto: Proto::MeshCore, name: Name::try_from("Public").unwrap_or_default(), nodes: 0, rssi: 0, frames: 0, last_seen: 0 });
        Self { name: fit(name, 16), short_id, role, nodes: heapless::Vec::new(), msgs: alloc::vec::Vec::new(), nets, compat: None, scan: false, bridge: false, battery_mv: None, battery_display_mode: 1, rssi_hist: [0; 56], hist_len: 0, last_rx_frames: 0, screen_on: true, last_activity: 0, screen_timeout_s: 0, total_msgs: 0, pair_pin: None, wifi_ip: None }
    }

    pub fn unread(&self) -> usize {
        self.msgs.iter().filter(|m| m.unread).count()
    }

    pub fn battery_percent(&self) -> Option<u8> {
        self.battery_mv.map(battery_percent_from_mv)
    }

    /// Above the full-charge voltage: on USB power / charging.
    pub fn on_external_power(&self) -> bool {
        self.battery_mv.is_some_and(|mv| mv > CHARGING_MV)
    }

    fn short_addr(a: &Address) -> Name {
        let mut n = Name::new();
        let _ = write!(n, "{:02X}{:02X}.{:02X}{:02X}", a.0[4], a.0[5], a.0[6], a.0[7]);
        n
    }

    fn short_ref(r: &IdentityRef) -> Name {
        match r {
            IdentityRef::EveryMesh(a) => Self::short_addr(a),
            IdentityRef::Meshtastic(n) => {
                let mut s = Name::new();
                let _ = write!(s, "!{:08x}", n);
                s
            }
            IdentityRef::MeshCore(_) => {
                // `meshcore:<hex>` -> first 8 hex digits of the key / hash.
                fit(r.canonical().trim_start_matches("meshcore:"), 8)
            }
            IdentityRef::Broadcast(_) => Name::try_from("broadcast").unwrap_or_default(),
        }
    }

    /// Refresh the EveryMesh entries from the node's tables.
    pub fn sync_native(&mut self, node: &Node, now: u64) {
        self.role = node.role();
        let positions: heapless::Vec<(IdentityRef, i32, i32), 16> = self.nodes.iter().filter(|n| n.proto == Proto::Star && (n.lat_e7 != 0 || n.lon_e7 != 0)).map(|n| (n.key.clone(), n.lat_e7, n.lon_e7)).collect();
        self.nodes.retain(|n| n.proto != Proto::Star);
        let sessions = node.sessions();
        let mut count = 0u8;
        for nb in node.neighbors().iter() {
            let key = IdentityRef::EveryMesh(nb.addr);
            let sec = if sessions.contains_key(&nb.addr) { Sec::E2e } else { Sec::None };
            let sleeping = nb.role == Role::Leaf && nb.awake_until.map(|u| u < now).unwrap_or(true);
            let (lat_e7, lon_e7) = positions.iter().find(|(k, _, _)| *k == key).map(|(_, a, b)| (*a, *b)).unwrap_or((0, 0));
            let e = UiNode { proto: Proto::Star, key, name: Self::short_addr(&nb.addr), rssi: nb.rssi_dbm as i16, sec, hops: 1, sleeping, anchor: nb.role == Role::Anchor, last_seen: nb.last_seen, lat_e7, lon_e7 };
            count = count.saturating_add(1);
            if self.nodes.push(e).is_err() {
                break;
            }
        }
        for z in node.zone().iter().filter(|z| z.distance > 1) {
            let key = IdentityRef::EveryMesh(z.addr);
            let sec = if sessions.contains_key(&z.addr) { Sec::E2e } else { Sec::None };
            let (lat_e7, lon_e7) = positions.iter().find(|(k, _, _)| *k == key).map(|(_, a, b)| (*a, *b)).unwrap_or((0, 0));
            let e = UiNode { proto: Proto::Star, key, name: Self::short_addr(&z.addr), rssi: 0, sec, hops: z.distance, sleeping: false, anchor: false, last_seen: now, lat_e7, lon_e7 };
            count = count.saturating_add(1);
            if self.nodes.push(e).is_err() {
                break;
            }
        }
        if let Some(n) = self.nets.iter_mut().find(|n| n.proto == Proto::Star) {
            n.nodes = count;
            n.frames = node.counters().rx_packets as u32;
            if count > 0 {
                n.last_seen = now;
            }
        }
        self.sort_nodes();
    }

    fn sort_nodes(&mut self) {
        // Strongest signal first, unknown (multi-hop) last.
        let mut v: heapless::Vec<UiNode, 16> = heapless::Vec::new();
        let mut items: alloc::vec::Vec<UiNode> = self.nodes.iter().cloned().collect();
        items.sort_by_key(|n| if n.rssi == 0 { 0 } else { n.rssi as i32 + 300 });
        items.reverse();
        for n in items {
            let _ = v.push(n);
        }
        self.nodes = v;
    }

    /// A EveryMesh message arrived.
    pub fn push_native(&mut self, from: Address, text: &str, protection: Protection, rssi: i16, hops: u8, relay: Option<Address>, now: u64) {
        let via = relay.map(|r| Self::short_addr(&r)).unwrap_or_default();
        // Broadcasts (plaintext or group key) belong to the "all" channel.
        let channel = match protection {
            Protection::Session | Protection::Envelope => "direct",
            Protection::Group | Protection::Plaintext => "all",
        };
        self.push_msg(UiMsg { seq: 0, proto: Proto::Star, from_id: IdentityRef::EveryMesh(from), from: Self::short_addr(&from), channel: Name::try_from(channel).unwrap_or_default(), text: clip_text(text), sec: Sec::from_protection(protection), rssi, hops, at: now, unread: true, via });
    }

    /// A node told us where it is.
    pub fn set_position(&mut self, key: &IdentityRef, lat_e7: i32, lon_e7: i32) {
        if let Some(n) = self.nodes.iter_mut().find(|n| n.key == *key) {
            n.lat_e7 = lat_e7;
            n.lon_e7 = lon_e7;
        }
    }

    /// A frame decoded by the compatibility layer.
    /// `to_us`: `None` for a broadcast / channel frame, `Some(true)` for a
    /// direct message to us, `Some(false)` for someone else's direct message.
    pub fn observe_foreign(&mut self, m: &UnifiedMessage, rssi: i16, now: u64, to_us: Option<bool>) {
        let proto = Proto::from_id(m.protocol);
        let name: Name = m.meta("long_name").or(m.meta("name")).or(m.meta("sender_name")).map(|s| fit(s, 16)).unwrap_or_else(|| Self::short_ref(&m.source));
        // A copy of our own channel text relayed by a foreign repeater.
        if m.content_type == ContentType::Text && name == self.name {
            return;
        }
        // Announcements are public by design: they set no security label.
        let sec = match m.content_type {
            ContentType::Advert | ContentType::NodeInfo => Sec::None,
            _ => Sec::from_level(&m.security),
        };
        // MeshCore channel texts carry no sender hash: nothing to list as a node.
        let anonymous = matches!(&m.source, IdentityRef::MeshCore(everymesh_protocols::model::MeshCoreId::HashPrefix(h)) if h.is_empty());
        if !m.source.is_broadcast() && !anonymous {
            if let Some(n) = self.nodes.iter_mut().find(|n| n.key == m.source) {
                n.rssi = rssi;
                n.last_seen = now;
                if m.meta("long_name").or(m.meta("name")).or(m.meta("sender_name")).is_some() {
                    n.name = name.clone();
                }
                if sec != Sec::None && (sec != Sec::Opaque || n.sec == Sec::None) {
                    n.sec = sec;
                }
            } else {
                let e = UiNode { proto, key: m.source.clone(), name: name.clone(), rssi, sec, hops: m.hops.hops_travelled.unwrap_or(0), sleeping: false, anchor: false, last_seen: now, lat_e7: 0, lon_e7: 0 };
                if self.nodes.is_full() {
                    // Drop the oldest foreign entry.
                    if let Some(i) = self.nodes.iter().enumerate().filter(|(_, n)| n.proto != Proto::Star).min_by_key(|(_, n)| n.last_seen).map(|(i, _)| i) {
                        self.nodes.swap_remove(i);
                    }
                }
                let _ = self.nodes.push(e);
            }
            if let (Some(lat), Some(lon)) = (m.meta("lat").and_then(parse_coord_e7), m.meta("lon").and_then(parse_coord_e7)) {
                if lat != 0 || lon != 0 {
                    self.set_position(&m.source, lat, lon);
                }
            }
            self.sort_nodes();
        }
        // One entry per foreign network, named after the channel we decode.
        let chan: Name = fit(m.channel.as_deref().unwrap_or(proto.name()), 12);
        let nodes = self.nodes.iter().filter(|x| x.proto == proto).count() as u8;
        if let Some(n) = self.nets.iter_mut().find(|n| n.proto == proto) {
            n.frames += 1;
            n.rssi = rssi;
            n.last_seen = now;
            n.nodes = nodes;
            if m.channel.is_some() {
                n.name = chan.clone();
            }
        } else {
            let _ = self.nets.push(UiNet { proto, name: chan.clone(), nodes, rssi, frames: 1, last_seen: now });
        }
        if m.content_type == ContentType::Text && to_us != Some(false) {
            // Direct messages to us go to a per-sender thread ("direct"), not
            // to the channel whose key happened to encrypt them.
            let chan: Name = if to_us == Some(true) { fit("direct", 12) } else { chan };
            if let Some(t) = m.text_payload() {
                let via: Name = fit(&m.hops.path.iter().map(|h| h.trim_start_matches("0x")).collect::<alloc::vec::Vec<_>>().join(","), 16);
                let via = if via.is_empty() { fit(m.hops.relayed_by.as_deref().unwrap_or("").trim_start_matches("0x"), 16) } else { via };
                self.push_msg(UiMsg { seq: 0, proto, from_id: m.source.clone(), from: name, channel: chan, text: clip_text(t), sec, rssi, hops: m.hops.hops_travelled.unwrap_or(0), at: now, unread: true, via });
            }
        }
    }

    fn push_msg(&mut self, mut m: UiMsg) {
        if self.msgs.len() >= MAX_MSGS {
            self.msgs.pop();
        }
        self.total_msgs = self.total_msgs.wrapping_add(1);
        m.seq = self.total_msgs;
        let _ = self.msgs.insert(0, m);
    }

    /// Record the RSSI of each new frame for the sparkline.
    pub fn sample_signal(&mut self, radio: &RadioStats) {
        if radio.rx_frames == self.last_rx_frames {
            return;
        }
        self.last_rx_frames = radio.rx_frames;
        if self.hist_len < self.rssi_hist.len() {
            self.rssi_hist[self.hist_len] = radio.last_rssi_dbm;
            self.hist_len += 1;
        } else {
            self.rssi_hist.rotate_left(1);
            self.rssi_hist[self.rssi_hist.len() - 1] = radio.last_rssi_dbm;
        }
    }
}

// ---------------------------------------------------------------- input

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Press {
    Short,
    Long,
}

/// Debounced single-button decoder: short on release, long once after
/// 600 ms held.
pub struct Button {
    down_since: Option<u64>,
    long_fired: bool,
}

impl Button {
    pub const LONG_MS: u64 = 600;
    pub fn new() -> Self {
        Self { down_since: None, long_fired: false }
    }
    pub fn update(&mut self, down: bool, now: u64) -> Option<Press> {
        match (down, self.down_since) {
            (true, None) => {
                self.down_since = Some(now);
                self.long_fired = false;
                None
            }
            (true, Some(t)) => {
                if !self.long_fired && now.saturating_sub(t) >= Self::LONG_MS {
                    self.long_fired = true;
                    Some(Press::Long)
                } else {
                    None
                }
            }
            (false, Some(t)) => {
                self.down_since = None;
                if !self.long_fired && now.saturating_sub(t) >= 30 {
                    Some(Press::Short)
                } else {
                    None
                }
            }
            (false, None) => None,
        }
    }
}

impl Default for Button {
    fn default() -> Self {
        Self::new()
    }
}

// ---------------------------------------------------------------- screens

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Screen {
    Home,
    Chats,
    Networks,
    Signal,
    Node,
    Settings,
}

impl Screen {
    const RING: [Screen; 6] = [Screen::Home, Screen::Chats, Screen::Networks, Screen::Signal, Screen::Node, Screen::Settings];
    fn next(self) -> Self {
        let i = Self::RING.iter().position(|s| *s == self).unwrap_or(0);
        Self::RING[(i + 1) % Self::RING.len()]
    }
    fn index(self) -> usize {
        Self::RING.iter().position(|s| *s == self).unwrap_or(0)
    }
}

/// What the firmware should do after a long press.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Action {
    None,
    /// Cycle compat mode off -> MeshCore -> Meshtastic -> off.
    CycleCompat,
    /// Send a compat advert / node info now.
    Advert,
    /// Turn the screen off (any press turns it back on).
    ScreenOff,
    Reboot,
}

const SETTINGS: [&str; 5] = if LANG_RU { ["Режим", "Анонс", "Экран выкл", "Роль", "Перезагрузка"] } else { ["Compat", "Advert now", "Screen off", "Role", "Reboot"] };

/// Role name for the screens.
fn role_name(r: Role) -> &'static str {
    match r {
        Role::Anchor => tr("anchor", "якорь"),
        Role::Leaf => tr("leaf", "лист"),
        Role::Normal => tr("normal", "обычный"),
    }
}

pub struct Ui {
    pub screen: Screen,
    cursor: usize,
    detail: bool,
    frame: u32,
    /// A message view opened automatically (Meshtastic style) and when it closes.
    popup_until: Option<u64>,
    seen_msgs: u32,
}

impl Ui {
    pub fn new() -> Self {
        Self { screen: Screen::Home, cursor: 0, detail: false, frame: 0, popup_until: None, seen_msgs: 0 }
    }

    fn items(&self, m: &UiModel) -> usize {
        match self.screen {
            Screen::Home => m.nodes.len(),
            Screen::Chats => m.msgs.len(),
            Screen::Networks => m.nets.len(),
            Screen::Signal | Screen::Node => 0,
            Screen::Settings => SETTINGS.len(),
        }
    }

    /// Feed a button press; returns the action the firmware must perform.
    pub fn press(&mut self, p: Press, m: &mut UiModel) -> Action {
        if self.popup_until.is_some() {
            // Any press dismisses a new-message popup (and marks it read).
            self.popup_until = None;
            if let Some(msg) = m.msgs.first_mut() {
                msg.unread = false;
            }
            return Action::None;
        }
        if self.detail {
            // Any press leaves a detail view.
            self.detail = false;
            return Action::None;
        }
        match p {
            Press::Short => {
                self.cursor += 1;
                if self.cursor >= self.items(m) {
                    self.cursor = 0;
                    self.screen = self.screen.next();
                }
                Action::None
            }
            Press::Long => match self.screen {
                Screen::Home => {
                    if !m.nodes.is_empty() {
                        self.detail = true;
                    }
                    Action::None
                }
                Screen::Chats => {
                    if let Some(msg) = m.msgs.get_mut(self.cursor) {
                        msg.unread = false;
                        self.detail = true;
                    }
                    Action::None
                }
                Screen::Networks => Action::CycleCompat,
                Screen::Signal | Screen::Node => Action::None,
                Screen::Settings => match self.cursor {
                    0 => Action::CycleCompat,
                    1 => Action::Advert,
                    2 => Action::ScreenOff,
                    4 => Action::Reboot,
                    _ => Action::None,
                },
            },
        }
    }

    /// Draw the current screen.
    pub fn render<I: I2c>(&mut self, d: &mut Ssd1306<I>, m: &UiModel, radio: &RadioStats, uptime_s: u64, now: u64) {
        self.frame = self.frame.wrapping_add(1);
        d.clear();
        self.header(d, m);
        // Active Wi-Fi pairing PIN takes over the screen until confirmed or expired.
        if let Some((pin, until)) = m.pair_pin {
            if now < until {
                self.pair_pin_overlay(d, pin, (until - now + 999) / 1000);
                let _ = d.flush_pages(0);
                return;
            }
        }
        // A message that arrived since the last frame pops up for 30 s.
        if m.total_msgs != self.seen_msgs {
            self.seen_msgs = m.total_msgs;
            if !m.msgs.is_empty() {
                self.popup_until = Some(now + 30_000);
            }
        }
        if let Some(until) = self.popup_until {
            if now < until {
                self.popup(d, m, now);
                let _ = d.flush_pages(0);
                return;
            }
            self.popup_until = None;
        }
        if self.detail {
            match self.screen {
                Screen::Home => self.node_card(d, m, now),
                Screen::Chats => self.message(d, m, now),
                _ => self.detail = false,
            }
        } else {
            match self.screen {
                Screen::Home => self.home(d, m, now),
                Screen::Chats => self.chats(d, m, now),
                Screen::Networks => self.networks(d, m, now),
                Screen::Signal => self.signal(d, m, radio),
                Screen::Node => self.node(d, m, uptime_s),
                Screen::Settings => self.settings(d, m),
            }
        }
        // Ring position: a thin scrollbar at the right edge.
        let track = HEIGHT as i32 - 13;
        let thumb = track / Screen::RING.len() as i32;
        d.vline(WIDTH as i32 - 1, 13, track);
        d.fill_rect(WIDTH as i32 - 2, 13 + thumb * self.screen.index() as i32, 2, thumb, true);
        // The caller flushes (all at once or a few pages per loop iteration).
    }

    /// Inverted status bar: badge + name, role, compat, unread, nodes, battery.
    fn header<I: I2c>(&self, d: &mut Ssd1306<I>, m: &UiModel) {
        d.fill_rect(0, 0, WIDTH as i32, 11, true);
        d.icon8(1, 2, &ICON_STAR, false);
        let mut x = d.text_fit(10, 2, &m.name, 6, false) + 3;
        let role = match m.role {
            Role::Anchor => tr("A", "Я"),
            Role::Leaf => tr("L", "Л"),
            Role::Normal => tr("N", "О"),
        };
        x = d.text_on(x, 2, role, false) + 2;
        if let Some(c) = m.compat {
            d.fill_rect(x, 1, 7, 9, false);
            d.glyph(x + 1, 2, c.letter(), 1, true);
            x += 8;
        } else if m.scan {
            for c in [Proto::MeshCore, Proto::Meshtastic] {
                d.fill_rect(x, 1, 7, 9, false);
                d.glyph(x + 1, 2, c.letter(), 1, true);
                x += 8;
            }
        }
        if m.bridge {
            d.icon8(x, 2, &ICON_BRIDGE, false);
            x += 9;
        }
        // Right side, laid out from the edge inwards (black on inverted bar).
        let mut r = WIDTH as i32 - 1;
        let bat_pct = m.battery_percent();
        let charging = m.battery_mv.is_some_and(|mv| mv > CHARGING_MV);
        if m.battery_display_mode == 0 || bat_pct.is_none() {
            // Battery icon mode (or no-battery crossed outline).
            d.battery(r - 12, 2, bat_pct, charging, false);
            r -= 17;
        } else if let Some(pct) = bat_pct {
            // Percentage digits mode (with small bolt when charging).
            let p = alloc::format!("{}%", pct);
            r = d.text_right_on(r, 2, &p, false) - 2;
            if charging && r - x >= 6 {
                let bx = r - 4;
                d.pixel(bx + 2, 2, false);
                d.pixel(bx + 1, 3, false);
                d.pixel(bx, 4, false);
                d.pixel(bx + 1, 4, false);
                d.pixel(bx + 2, 4, false);
                d.pixel(bx + 3, 4, false);
                d.pixel(bx + 2, 5, false);
                d.pixel(bx + 1, 6, false);
                r -= 6;
            }
            r -= 4;
        }
        if m.wifi_ip.is_some() && r - x >= 9 {
            d.icon8(r - 7, 2, &ICON_WIFI, false);
            r -= 10;
        }
        if !m.nodes.is_empty() {
            let n = alloc::format!("{}", m.nodes.len());
            if r - x >= font::width(&n) + 10 {
                r = d.text_right_on(r, 2, &n, false) - 1;
                d.icon8(r - 7, 2, &ICON_ANTENNA, false);
                r -= 10;
            }
        }
        let unread = m.unread();
        if unread > 0 {
            let u = alloc::format!("{}", unread);
            if r - x >= font::width(&u) + ICON_MAIL_W as i32 + 2 {
                r = d.text_right_on(r, 2, &u, false) - 1;
                d.icon16(r - ICON_MAIL_W as i32, 2, &ICON_MAIL, ICON_MAIL_W, false);
            }
        }
    }

    fn row_y(i: usize) -> i32 {
        13 + 10 * i as i32
    }

    /// Which list window to show so that the cursor is visible.
    fn window(&self, len: usize, rows: usize) -> usize {
        if self.cursor >= rows {
            (self.cursor + 1 - rows).min(len.saturating_sub(rows))
        } else {
            0
        }
    }

    fn sec_tag<I: I2c>(d: &mut Ssd1306<I>, x: i32, y: i32, sec: Sec) {
        match sec.lock() {
            Some(true) => d.icon8(x, y, &ICON_LOCK, true),
            Some(false) => d.icon8(x, y, &ICON_LOCK_OPEN, true),
            None => {}
        }
        d.text(x + 6, y, sec.short());
    }

    fn age(now: u64, at: u64) -> heapless::String<8> {
        let s = now.saturating_sub(at) / 1000;
        let mut o = heapless::String::new();
        let _ = if s < 60 { write!(o, "{}s", s) } else if s < 3600 { write!(o, "{}m", s / 60) } else { write!(o, "{}h", s / 3600) };
        o
    }

    fn home<I: I2c>(&self, d: &mut Ssd1306<I>, m: &UiModel, now: u64) {
        if m.nodes.is_empty() {
            d.text(4, 22, tr("Listening...", "Слушаю эфир…"));
            d.text(4, 34, tr("no nodes heard yet", "узлов пока нет"));
            if let Some(ip) = m.wifi_ip {
                let s = alloc::format!("IP {}.{}.{}.{}", ip[0], ip[1], ip[2], ip[3]);
                d.text(4, 48, &s);
            }
            return;
        }
        let start = self.window(m.nodes.len(), 5);
        for (i, n) in m.nodes.iter().enumerate().skip(start).take(5) {
            let y = Self::row_y(i - start);
            d.badge(1, y, n.proto, true);
            d.text_fit(10, y + 1, &n.name, 9, true);
            if n.sleeping {
                d.icon8(66, y + 1, &ICON_MOON, true);
            } else if n.rssi != 0 {
                d.bars(66, y + 1, n.rssi, true);
                let r = alloc::format!("{}", n.rssi);
                d.text(78, y + 1, &r);
            } else {
                let h = alloc::format!("{}{}", n.hops, tr("hop", "хоп"));
                d.text(66, y + 1, &h);
            }
            if n.anchor {
                d.icon8(112, y + 1, &ICON_ANCHOR, true);
            } else {
                Self::sec_tag(d, 101, y + 1, n.sec);
            }
            if i == self.cursor {
                d.invert_rect(0, y, WIDTH as i32 - 3, 10);
            }
        }
        let _ = now;
    }

    fn node_card<I: I2c>(&self, d: &mut Ssd1306<I>, m: &UiModel, now: u64) {
        let Some(n) = m.nodes.get(self.cursor) else { return };
        d.badge(1, 13, n.proto, true);
        d.text_fit(10, 14, &n.name, 15, true);
        d.text_right(WIDTH as i32 - 4, 14, &Self::age(now, n.last_seen));
        let kind = alloc::format!("{}{}", n.proto.label(), if n.anchor { tr(" anchor", " якорь") } else if n.sleeping { tr(" leaf, asleep", " лист, спит") } else { "" });
        d.text(4, 24, &kind);
        let sig = if n.rssi != 0 { alloc::format!("{} dBm, {} {}", n.rssi, n.hops, tr("hop", "хоп")) } else { alloc::format!("{} {}", n.hops, tr("hops away", "хоп. от нас")) };
        d.text(4, 34, &sig);
        if n.rssi != 0 {
            d.bars(100, 34, n.rssi, true);
        }
        Self::sec_tag(d, 4, 46, n.sec);
        d.text(4, 55, n.sec.long());
    }

    fn chats<I: I2c>(&self, d: &mut Ssd1306<I>, m: &UiModel, now: u64) {
        if m.msgs.is_empty() {
            d.text(4, 22, tr("No messages yet.", "Сообщений нет."));
            d.text(4, 34, tr("Hold to open one.", "Удерж. - открыть"));
            return;
        }
        let start = self.window(m.msgs.len(), 5);
        for (i, msg) in m.msgs.iter().enumerate().skip(start).take(5) {
            let y = Self::row_y(i - start);
            d.badge(1, y, msg.proto, true);
            let x = d.text_fit(10, y + 1, &msg.from, 7, true);
            let width = ((104 - x) / font::ADVANCE).max(0) as usize;
            d.text_fit(x + 4, y + 1, &msg.text, width, true);
            d.text_right(WIDTH as i32 - 4, y + 1, &Self::age(now, msg.at));
            if msg.unread {
                d.fill_rect(WIDTH as i32 - 5, y + 3, 2, 2, true);
            }
            if i == self.cursor {
                d.invert_rect(0, y, WIDTH as i32 - 3, 10);
            }
        }
    }

    /// Meshtastic-style incoming message screen: sender and network on top,
    /// the text below, security and signal at the bottom.
    fn pair_pin_overlay<I: I2c>(&self, d: &mut Ssd1306<I>, pin: u32, rem_s: u64) {
        d.rect(2, 13, 124, 49);
        d.text(40, 16, "WIFI PIN");
        let mut code: heapless::String<8> = heapless::String::new();
        let _ = write!(code, "{:03} {:03}", pin / 1000, pin % 1000);
        d.text_2x(22, 28, &code);
        let mut sub: heapless::String<16> = heapless::String::new();
        let _ = write!(sub, "{}s", rem_s);
        d.text(55, 50, &sub);
    }

    fn popup<I: I2c>(&self, d: &mut Ssd1306<I>, m: &UiModel, now: u64) {
        let Some(msg) = m.msgs.first() else { return };
        d.fill_rect(0, 12, WIDTH as i32, 11, true);
        d.badge(1, 13, msg.proto, false);
        let age = Self::age(now, msg.at);
        let age_x = WIDTH as i32 - font::width(&age) - 1;
        // Sender, then as much of the channel as fits before the age.
        let x = d.text_fit(10, 14, &msg.from, 12, false);
        let room = ((age_x - 2 - (x + 4)) / font::ADVANCE).max(0) as usize;
        d.text_fit(x + 4, 14, msg.channel.as_str(), room, false);
        d.text_on(age_x, 14, &age, false);
        Self::wrap_text(d, &msg.text, 2, 25, 3, 21);
        Self::sec_tag(d, 2, 55, msg.sec);
        let meta = alloc::format!("{}dBm {}{}", msg.rssi, msg.hops, tr("hop", "хоп"));
        d.text_right(WIDTH as i32 - 2, 55, &meta);
    }

    /// Draw `text` word-wrapped at `cols` characters per line, at most
    /// `lines` lines (9 px apart) from (x, y). Words longer than a line are
    /// split; text that does not fit ends in '…'. Counts chars, not bytes.
    fn wrap_text<I: I2c>(d: &mut Ssd1306<I>, text: &str, x: i32, y: i32, lines: usize, cols: usize) {
        let out = font::wrap(text, cols, lines);
        for (i, l) in out.iter().enumerate() {
            d.text(x, y + 9 * i as i32, l);
        }
    }

    fn message<I: I2c>(&self, d: &mut Ssd1306<I>, m: &UiModel, now: u64) {
        let Some(msg) = m.msgs.get(self.cursor) else { return };
        d.badge(1, 13, msg.proto, true);
        d.text_fit(10, 14, &msg.from, 14, true);
        d.text_right(WIDTH as i32 - 4, 14, &Self::age(now, msg.at));
        // Up to three lines of text, wrapped at 20 columns.
        Self::wrap_text(d, &msg.text, 4, 24, 3, 20);
        Self::sec_tag(d, 4, 54, msg.sec);
        let meta = alloc::format!("{}dBm {}{}", msg.rssi, msg.hops, tr("h", "х"));
        d.text_right(WIDTH as i32 - 4, 54, &meta);
    }

    fn networks<I: I2c>(&self, d: &mut Ssd1306<I>, m: &UiModel, now: u64) {
        let start = self.window(m.nets.len(), 4);
        for (i, n) in m.nets.iter().enumerate().skip(start).take(4) {
            let y = Self::row_y(i - start);
            d.badge(1, y, n.proto, true);
            d.text_fit(10, y + 1, &n.name, 9, true);
            let cnt = alloc::format!("{}", n.nodes);
            d.icon8(66, y + 1, &ICON_ANTENNA, true);
            d.text(74, y + 1, &cnt);
            if n.rssi != 0 {
                d.bars(88, y + 1, n.rssi, true);
                let r = alloc::format!("{}", n.rssi);
                d.text_right(WIDTH as i32 - 4, y + 1, &r);
            } else if n.last_seen == 0 {
                d.text_right(WIDTH as i32 - 4, y + 1, "--");
            }
            if i == self.cursor {
                d.invert_rect(0, y, WIDTH as i32 - 3, 10);
            }
        }
        let status = match (m.compat, m.scan) {
            (Some(p), _) => alloc::format!("{}{}", tr("compat: ", "Режим: "), p.label()),
            (None, _) => alloc::string::String::from(tr("scan: MT + MC", "Скан: MT + MC")),
        };
        d.text(4, 54, &status);
        // Blink a dot while listening.
        if self.frame % 4 < 2 {
            d.fill_rect(WIDTH as i32 - 8, 56, 3, 3, true);
        }
        let _ = now;
    }

    fn signal<I: I2c>(&self, d: &mut Ssd1306<I>, m: &UiModel, radio: &RadioStats) {
        let rssi = alloc::format!("{}", radio.last_rssi_dbm);
        let x = d.text_2x(2, 14, &rssi);
        d.text(x + 2, 21, "dBm");
        d.bars(2, 32, radio.last_rssi_dbm, true);
        let snr = alloc::format!("snr {:+.1}", radio.last_snr_db);
        d.text(14, 32, &snr);
        let l1 = alloc::format!("rx {} tx {}", radio.rx_frames, radio.tx_frames);
        d.text(2, 43, &l1);
        let l2 = alloc::format!("crc {} {} {}{}", radio.rx_crc_errors, tr("air", "эфир"), radio.tx_airtime_ms / 1000, tr("s", "с"));
        d.text(2, 53, &l2);
        // Sparkline of the last frames' RSSI, -130..-30 dBm over 30 px.
        let (gx, gy, gw, gh) = (70, 14, 54, 30);
        d.rect(gx - 1, gy - 1, gw + 2, gh + 2);
        for (i, r) in m.rssi_hist[..m.hist_len].iter().enumerate() {
            let v = (*r as i32).clamp(-130, -30) + 130;
            let h = v * gh / 100;
            d.vline(gx + i as i32, gy + gh - h, h.max(1));
        }
        d.text(gx, gy + gh + 3, tr("last frm", "история"));
    }

    fn node<I: I2c>(&self, d: &mut Ssd1306<I>, m: &UiModel, uptime_s: u64) {
        d.icon8(2, 14, &ICON_STAR, true);
        let role = role_name(m.role);
        let room = (WIDTH as i32 - 4 - font::width(role) - 2 - 12) / font::ADVANCE;
        d.text_fit(12, 14, &m.name, room.max(0) as usize, true);
        d.text_right(WIDTH as i32 - 4, 14, role);
        let id = alloc::format!("ID {}", m.short_id);
        d.text(2, 24, &id);
        if let Some(ip) = m.wifi_ip {
            let s = alloc::format!("IP {}.{}.{}.{}", ip[0], ip[1], ip[2], ip[3]);
            d.text(2, 34, &s);
        } else {
            let l = alloc::format!("{} {}, {} {}", m.nodes.len(), tr("nodes", "узл"), m.msgs.len(), tr("msgs", "сообщ"));
            d.text(2, 34, &l);
        }
        let bat = match m.battery_mv {
            Some(mv) if m.on_external_power() => alloc::format!("{} {}.{:02}{} USB", tr("bat", "бат"), mv / 1000, (mv % 1000) / 10, tr("V", "В")),
            Some(mv) => alloc::format!("{} {}.{:02}{} {}%", tr("bat", "бат"), mv / 1000, (mv % 1000) / 10, tr("V", "В"), m.battery_percent().unwrap_or(0)),
            None => alloc::string::String::from(tr("bat: none", "бат: нет")),
        };
        d.text(2, 44, &bat);
        let up = alloc::format!("{} {:02}:{:02}:{:02}", tr("up", "работа"), uptime_s / 3600, (uptime_s / 60) % 60, uptime_s % 60);
        d.text(2, 54, &up);
    }

    fn settings<I: I2c>(&self, d: &mut Ssd1306<I>, m: &UiModel) {
        for (i, name) in SETTINGS.iter().enumerate() {
            let y = Self::row_y(i);
            d.text(4, y + 1, name);
            let hold = tr("hold", "удерж.");
            let value = match i {
                0 => m.compat.map(|p| p.label()).unwrap_or(tr("scan", "Скан")),
                3 => role_name(m.role),
                _ => hold,
            };
            d.text_right(WIDTH as i32 - 4, y + 1, value);
            if i == self.cursor {
                d.invert_rect(0, y, WIDTH as i32 - 3, 10);
            }
        }
    }
}

impl Default for Ui {
    fn default() -> Self {
        Self::new()
    }
}

/// Boot screen: the EveryMesh logo (emblem above the wordmark).
pub fn splash<I: I2c>(d: &mut Ssd1306<I>) {
    d.clear();
    d.bitmap((WIDTH as i32 - logo::EMBLEM_W as i32) / 2, 0, logo::EMBLEM_W, logo::EMBLEM_H, &logo::EMBLEM);
    d.bitmap(0, HEIGHT as i32 - logo::WORDMARK_H as i32, logo::WORDMARK_W, logo::WORDMARK_H, &logo::WORDMARK);
    let _ = d.flush();
}

/// Second boot screen: name, id and version.
pub fn boot_info<I: I2c>(d: &mut Ssd1306<I>, name: &str, short_id: &str, version: &str) {
    d.clear();
    d.bitmap(0, 2, logo::WORDMARK_W, logo::WORDMARK_H, &logo::WORDMARK);
    d.text(4, 32, name);
    d.text(4, 42, short_id);
    d.text(4, 54, version);
    let _ = d.flush();
}
