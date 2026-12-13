//! ESP-IDF compatible OTA firmware writer (reads partition table at 0x8000,
//! streams an ESP32 app image into the inactive `ota_0` / `ota_1` slot in
//! 4 KiB chunks, then switches `otadata` so the stock ESP-IDF bootloader
//! boots the new image on reboot).

use alloc::vec::Vec;
use embedded_storage::{ReadStorage, Storage};

const PART_TABLE_ADDR: u32 = 0x8000;
const PART_ENTRY_LEN: usize = 32;
const PART_MAGIC: [u8; 2] = [0xAA, 0x50];
const SECTOR_SIZE: usize = 4096;

const TYPE_APP: u8 = 0x00;
const SUB_OTA_0: u8 = 0x10;
const SUB_OTA_1: u8 = 0x11;
const TYPE_DATA: u8 = 0x01;
const SUB_OTADATA: u8 = 0x00;

/// ESP32 application image magic byte (first byte of every `elf2image` .bin).
const ESP_IMAGE_MAGIC: u8 = 0xE9;
/// `ESP_OTA_IMG_VALID`: bootloader boots the slot without rollback check.
const ESP_OTA_IMG_VALID: u32 = 0x0000_0002;
const ESP_OTA_IMG_INVALID: u32 = 0x0000_0003;
const ESP_OTA_IMG_ABORTED: u32 = 0x0000_0004;

#[derive(Clone, Copy, Debug)]
pub struct OtaLayout {
    pub ota0_off: u32,
    pub ota0_size: u32,
    pub ota1_off: u32,
    pub ota1_size: u32,
    pub otadata_off: u32,
}

impl OtaLayout {
    /// Parse the ESP-IDF partition table at `0x8000` and return `Some` when
    /// `ota_0`, `ota_1`, and a 2-sector `otadata` partition are present.
    pub fn from_flash<F: ReadStorage>(flash: &mut F) -> Option<Self> {
        let mut ota0 = None;
        let mut ota1 = None;
        let mut otadata = None;
        let mut entry = [0u8; PART_ENTRY_LEN];
        for i in 0..32u32 {
            let addr = PART_TABLE_ADDR + i * PART_ENTRY_LEN as u32;
            if flash.read(addr, &mut entry).is_err() {
                return None;
            }
            if entry[0..2] != PART_MAGIC {
                break;
            }
            let ptype = entry[2];
            let subtype = entry[3];
            let off = u32::from_le_bytes([entry[4], entry[5], entry[6], entry[7]]);
            let size = u32::from_le_bytes([entry[8], entry[9], entry[10], entry[11]]);
            match (ptype, subtype) {
                (TYPE_APP, SUB_OTA_0) => ota0 = Some((off, size)),
                (TYPE_APP, SUB_OTA_1) => ota1 = Some((off, size)),
                (TYPE_DATA, SUB_OTADATA) if size >= (SECTOR_SIZE * 2) as u32 => otadata = Some(off),
                _ => {}
            }
        }
        let ((ota0_off, ota0_size), (ota1_off, ota1_size), otadata_off) = (ota0?, ota1?, otadata?);
        Some(Self { ota0_off, ota0_size, ota1_off, ota1_size, otadata_off })
    }

    /// Read both `otadata` sectors to determine the current sequence number
    /// and which slot is currently active (`false` = `ota_0`, `true` = `ota_1`).
    fn active_seq<F: ReadStorage>(&self, flash: &mut F) -> (u32, bool) {
        let mut best: Option<u32> = None;
        for idx in 0..2u32 {
            let mut raw = [0u8; 32];
            if flash.read(self.otadata_off + idx * SECTOR_SIZE as u32, &mut raw).is_err() {
                continue;
            }
            let seq = u32::from_le_bytes([raw[0], raw[1], raw[2], raw[3]]);
            let state = u32::from_le_bytes([raw[24], raw[25], raw[26], raw[27]]);
            let crc = u32::from_le_bytes([raw[28], raw[29], raw[30], raw[31]]);
            if seq == 0 || seq == u32::MAX {
                continue;
            }
            if state == ESP_OTA_IMG_INVALID || state == ESP_OTA_IMG_ABORTED {
                continue;
            }
            if crc != ota_seq_crc(seq) {
                continue;
            }
            if best.map_or(true, |b| seq > b) {
                best = Some(seq);
            }
        }
        match best {
            None => (0, false), // blank otadata -> bootloader booted ota_0
            Some(seq) => (seq, ((seq - 1) & 1) == 1),
        }
    }
}

/// ESP-IDF `bootloader_common_ota_select_crc`:
/// `esp_rom_crc32_le(UINT32_MAX, &ota_seq, 4)`.
pub fn ota_seq_crc(ota_seq: u32) -> u32 {
    let mut crc: u32 = 0;
    for &b in &ota_seq.to_le_bytes() {
        crc ^= b as u32;
        for _ in 0..8 {
            if crc & 1 != 0 {
                crc = (crc >> 1) ^ 0xEDB8_8320;
            } else {
                crc >>= 1;
            }
        }
    }
    !crc
}

pub struct OtaSession {
    target_off: u32,
    target_name: &'static str,
    next_seq: u32,
    otadata_sector_off: u32,
    expected_len: usize,
    written: usize,
    received: usize,
    buf: Vec<u8>,
    checked_header: bool,
}

impl OtaSession {
    pub fn begin<F: ReadStorage>(flash: &mut F, total_len: usize) -> Result<Self, &'static str> {
        let layout = OtaLayout::from_flash(flash).ok_or("no OTA partition table; flash full.bin via USB once")?;
        if total_len < 32 {
            return Err("firmware image too small");
        }
        let (cur_seq, active_is_ota1) = layout.active_seq(flash);
        // If otadata was blank (cur_seq == 0), we are running from ota_0 so
        // the next slot is ota_1 which requires seq == 2 ((2 - 1) % 2 == 1).
        let (next_seq, target_is_ota1) = if cur_seq == 0 {
            (2u32, true)
        } else {
            let mut ns = cur_seq.wrapping_add(1);
            if ns == 0 || ns == u32::MAX {
                ns = 1;
            }
            (ns, !active_is_ota1)
        };
        let (target_off, target_size, target_name) = if target_is_ota1 {
            (layout.ota1_off, layout.ota1_size, "ota_1")
        } else {
            (layout.ota0_off, layout.ota0_size, "ota_0")
        };
        if total_len > target_size as usize {
            return Err("firmware image larger than OTA slot");
        }
        let otadata_sector_off = layout.otadata_off + if ((next_seq - 1) & 1) == 1 { SECTOR_SIZE as u32 } else { 0 };
        println!("ota: starting {} bytes -> {} (0x{:06x}), seq {}", total_len, target_name, target_off, next_seq);
        Ok(Self {
            target_off,
            target_name,
            next_seq,
            otadata_sector_off,
            expected_len: total_len,
            written: 0,
            received: 0,
            buf: Vec::with_capacity(SECTOR_SIZE),
            checked_header: false,
        })
    }

    pub fn write<F: Storage>(&mut self, flash: &mut F, chunk: &[u8]) -> Result<(), &'static str> {
        if chunk.is_empty() {
            return Ok(());
        }
        if !self.checked_header {
            if chunk[0] != ESP_IMAGE_MAGIC {
                return Err("invalid firmware image (missing 0xE9 ESP header)");
            }
            self.checked_header = true;
        }
        if self.received + chunk.len() > self.expected_len {
            return Err("received more bytes than Content-Length");
        }
        self.received += chunk.len();
        let mut rest = chunk;
        while !rest.is_empty() {
            let need = SECTOR_SIZE - self.buf.len();
            let take = rest.len().min(need);
            self.buf.extend_from_slice(&rest[..take]);
            rest = &rest[take..];
            if self.buf.len() == SECTOR_SIZE {
                let addr = self.target_off + self.written as u32;
                flash.write(addr, &self.buf).map_err(|_| "flash write failed")?;
                self.written += SECTOR_SIZE;
                self.buf.clear();
            }
        }
        Ok(())
    }

    pub fn finish<F: Storage>(mut self, flash: &mut F) -> Result<(&'static str, usize), &'static str> {
        if self.received != self.expected_len {
            return Err("incomplete firmware upload");
        }
        if !self.buf.is_empty() {
            self.buf.resize(SECTOR_SIZE, 0xFF);
            let addr = self.target_off + self.written as u32;
            flash.write(addr, &self.buf).map_err(|_| "flash write failed")?;
            self.written += self.buf.len();
            self.buf.clear();
        }
        // Build 32-byte esp_ota_select_entry_t + 0xFF padding for the 4 KiB sector.
        let mut sector = alloc::vec![0xFFu8; SECTOR_SIZE];
        sector[0..4].copy_from_slice(&self.next_seq.to_le_bytes());
        sector[24..28].copy_from_slice(&ESP_OTA_IMG_VALID.to_le_bytes());
        sector[28..32].copy_from_slice(&ota_seq_crc(self.next_seq).to_le_bytes());
        flash.write(self.otadata_sector_off, &sector).map_err(|_| "otadata write failed")?;
        println!("ota: complete ({} bytes -> {}), switching boot slot (seq {})", self.expected_len, self.target_name, self.next_seq);
        Ok((self.target_name, self.expected_len))
    }
}
