//! Meshtastic modem presets and per-region frequency slots.
//!
//! Preset parameters come from `MeshRadio.h` (`modemPresetToParams`), display
//! names from `DisplayFormatters.cpp`, the region table and slot formula from
//! `RadioInterface.cpp` (`applyModemConfig`), all as recorded in
//! `docs/research/MESHTASTIC_PROTOCOL_NOTES.md` section 2.
//!
//! ```text
//! numChannels = floor((freqEnd - freqStart) / bw)
//! slot        = djb2(channelName) % numChannels          // 0-based
//! freq        = freqStart + bw/2 + slot * bw
//! ```
//!
//! Only sub-GHz values are tabulated (the 2.4 GHz `wideLora` variants are out
//! of scope). Presets whose bandwidth is wider than a region's span are not
//! listed for that region because the firmware silently falls back to LongFast.

use alloc::string::String;
use alloc::vec::Vec;

use everymesh_core::radio::LoRaProfile;

use crate::model::ProtocolId;
use crate::profiles::{NamedProfile, Region};

/// Meshtastic LoRa sync word.
pub const SYNC_WORD: u8 = 0x2B;
/// Preamble length for sub-GHz radios (12 on 2.4 GHz, not covered here).
pub const PREAMBLE_SYMBOLS: u16 = 16;

/// One `ModemPreset` entry.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Preset {
    /// `config.proto` enum value.
    pub value: u8,
    /// Display name (also the default channel name).
    pub name: &'static str,
    pub bandwidth_hz: u32,
    pub spreading_factor: u8,
    pub coding_rate: u8,
    /// Whether the notes tabulate the computed default slot for this preset
    /// (LongFast additionally cross-checked against the docs page).
    pub slot_tabulated: bool,
}

/// All presets the `master` firmware switch knows (sub-GHz parameters).
pub const PRESETS: [Preset; 9] = [
    Preset { value: 0, name: "LongFast", bandwidth_hz: 250_000, spreading_factor: 11, coding_rate: 5, slot_tabulated: true },
    Preset { value: 1, name: "LongSlow", bandwidth_hz: 125_000, spreading_factor: 12, coding_rate: 8, slot_tabulated: true },
    Preset { value: 3, name: "MediumSlow", bandwidth_hz: 250_000, spreading_factor: 10, coding_rate: 5, slot_tabulated: false },
    Preset { value: 4, name: "MediumFast", bandwidth_hz: 250_000, spreading_factor: 9, coding_rate: 5, slot_tabulated: true },
    Preset { value: 5, name: "ShortSlow", bandwidth_hz: 250_000, spreading_factor: 8, coding_rate: 5, slot_tabulated: false },
    Preset { value: 6, name: "ShortFast", bandwidth_hz: 250_000, spreading_factor: 7, coding_rate: 5, slot_tabulated: true },
    Preset { value: 7, name: "LongMod", bandwidth_hz: 125_000, spreading_factor: 11, coding_rate: 8, slot_tabulated: true },
    Preset { value: 8, name: "ShortTurbo", bandwidth_hz: 500_000, spreading_factor: 7, coding_rate: 5, slot_tabulated: true },
    Preset { value: 9, name: "LongTurbo", bandwidth_hz: 500_000, spreading_factor: 11, coding_rate: 8, slot_tabulated: false },
];

/// A regulatory region row (`RDEF`).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct RegionParams {
    pub region: Region,
    pub start_hz: u32,
    pub end_hz: u32,
    pub power_limit_dbm: i8,
    pub duty_cycle_percent: u8,
}

/// Regions this adapter tabulates (those `crate::profiles::Region` knows).
pub const REGIONS: [RegionParams; 4] = [
    RegionParams { region: Region::Eu868, start_hz: 869_400_000, end_hz: 869_650_000, power_limit_dbm: 27, duty_cycle_percent: 10 },
    RegionParams { region: Region::Us915, start_hz: 902_000_000, end_hz: 928_000_000, power_limit_dbm: 30, duty_cycle_percent: 100 },
    RegionParams { region: Region::Eu433, start_hz: 433_000_000, end_hz: 434_000_000, power_limit_dbm: 10, duty_cycle_percent: 10 },
    RegionParams { region: Region::Anz, start_hz: 915_000_000, end_hz: 928_000_000, power_limit_dbm: 30, duty_cycle_percent: 100 },
];

/// `uint32_t hash(const char*)` in `RadioInterface.cpp` (djb2).
pub fn djb2(s: &str) -> u32 {
    s.bytes().fold(5381u32, |h, c| h.wrapping_mul(33).wrapping_add(c as u32))
}

/// Region parameters for a [`Region`].
pub fn region_params(region: Region) -> Option<RegionParams> {
    REGIONS.iter().copied().find(|r| r.region == region)
}

/// Preset by display name (case-insensitive).
pub fn preset_params(name: &str) -> Option<Preset> {
    PRESETS.iter().copied().find(|p| p.name.eq_ignore_ascii_case(name))
}

/// Default frequency slot (0-based) and centre frequency for a channel name
/// in a region at a bandwidth. `None` when the bandwidth exceeds the span.
pub fn frequency_slot(channel_name: &str, region: RegionParams, bandwidth_hz: u32) -> Option<(u32, u32)> {
    if bandwidth_hz == 0 {
        return None;
    }
    let num_channels = region.end_hz.checked_sub(region.start_hz)? / bandwidth_hz;
    if num_channels == 0 {
        return None;
    }
    let slot = djb2(channel_name) % num_channels;
    let freq = region.start_hz.checked_add(bandwidth_hz / 2)?.checked_add(slot.checked_mul(bandwidth_hz)?)?;
    Some((slot, freq))
}

fn build(preset: Preset, region: RegionParams) -> Option<LoRaProfile> {
    let (_, frequency_hz) = frequency_slot(preset.name, region, preset.bandwidth_hz)?;
    Some(LoRaProfile {
        frequency_hz,
        bandwidth_hz: preset.bandwidth_hz,
        spreading_factor: preset.spreading_factor,
        coding_rate: preset.coding_rate,
        sync_word: SYNC_WORD,
        preamble_symbols: PREAMBLE_SYMBOLS,
        crc: true,
        implicit_header: false,
        tx_power_dbm: region.power_limit_dbm,
    })
}

/// The modem profile of a preset (by display name) in a region, on the
/// preset's default frequency slot.
pub fn preset(name: &str, region: Region) -> Option<LoRaProfile> {
    build(preset_params(name)?, region_params(region)?)
}

/// Every preset in every tabulated region.
pub fn profiles() -> Vec<NamedProfile> {
    let mut v = Vec::new();
    for r in REGIONS {
        for p in PRESETS {
            if let Some(profile) = build(p, r) {
                v.push(NamedProfile { protocol: ProtocolId::Meshtastic, name: String::from(p.name), region: r.region.name().into(), profile, verified: p.slot_tabulated });
            }
        }
    }
    v
}

/// The preset whose bandwidth / spreading factor / coding rate match a
/// profile (frequency and sync word are not compared).
pub fn matching_preset(profile: &LoRaProfile) -> Option<Preset> {
    PRESETS.iter().copied().find(|p| p.bandwidth_hz == profile.bandwidth_hz && p.spreading_factor == profile.spreading_factor && p.coding_rate == profile.coding_rate)
}

/// One row of the stock `regions[]` table (`RDEF` in `RadioInterface.cpp`,
/// meshtastic/firmware `master`), keyed by the `config.proto` `RegionCode`.
/// Frequencies in kHz (every stock value is a whole kHz).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct RegionDef {
    /// `Config.LoRaConfig.RegionCode`.
    pub code: u8,
    /// Stock name (`EU_868` ...).
    pub name: &'static str,
    pub start_khz: u32,
    pub end_khz: u32,
    /// Duty cycle limit in percent (100 = none).
    pub duty_cycle_percent: u8,
    /// Gap between channels in kHz (0 in every current row).
    pub spacing_khz: u32,
    /// Regulatory TX power limit in dBm.
    pub power_limit_dbm: i8,
}

const fn rdef(code: u8, name: &'static str, start_khz: u32, end_khz: u32, duty_cycle_percent: u8, spacing_khz: u32, power_limit_dbm: i8) -> RegionDef {
    RegionDef { code, name, start_khz, end_khz, duty_cycle_percent, spacing_khz, power_limit_dbm }
}

/// Every sub-GHz stock region (`LORA_24` (13) is 2.4 GHz: not for the SX1262;
/// `UNSET` (0) does not transmit in stock firmware).
pub const REGION_DEFS: [RegionDef; 25] = [
    rdef(1, "US", 902_000, 928_000, 100, 0, 30),
    rdef(2, "EU_433", 433_000, 434_000, 10, 0, 10),
    rdef(3, "EU_868", 869_400, 869_650, 10, 0, 27),
    rdef(4, "CN", 470_000, 510_000, 100, 0, 19),
    rdef(5, "JP", 920_500, 923_500, 100, 0, 13),
    rdef(6, "ANZ", 915_000, 928_000, 100, 0, 30),
    rdef(7, "KR", 920_000, 923_000, 100, 0, 23),
    rdef(8, "TW", 920_000, 925_000, 100, 0, 27),
    rdef(9, "RU", 868_700, 869_200, 100, 0, 20),
    rdef(10, "IN", 865_000, 867_000, 100, 0, 30),
    rdef(11, "NZ_865", 864_000, 868_000, 100, 0, 36),
    rdef(12, "TH", 920_000, 925_000, 10, 0, 27),
    rdef(14, "UA_433", 433_000, 434_700, 10, 0, 10),
    rdef(15, "UA_868", 868_000, 868_600, 1, 0, 14),
    rdef(16, "MY_433", 433_000, 435_000, 100, 0, 20),
    rdef(17, "MY_919", 919_000, 924_000, 100, 0, 27),
    rdef(18, "SG_923", 917_000, 925_000, 100, 0, 20),
    rdef(19, "PH_433", 433_000, 434_700, 100, 0, 10),
    rdef(20, "PH_868", 868_000, 869_400, 100, 0, 14),
    rdef(21, "PH_915", 915_000, 918_000, 100, 0, 24),
    rdef(22, "ANZ_433", 433_050, 434_790, 100, 0, 14),
    rdef(23, "KZ_433", 433_075, 434_775, 100, 0, 10),
    rdef(24, "KZ_863", 863_000, 868_000, 100, 0, 30),
    rdef(25, "NP_865", 865_000, 868_000, 100, 0, 30),
    rdef(26, "BR_902", 902_000, 907_500, 100, 0, 30),
];

/// Region row by `RegionCode` number.
pub fn region_by_code(code: u8) -> Option<RegionDef> {
    REGION_DEFS.iter().copied().find(|r| r.code == code)
}

/// Region row by stock name (case-insensitive, `-` accepted for `_`).
pub fn region_by_name(name: &str) -> Option<RegionDef> {
    REGION_DEFS.iter().copied().find(|r| r.name.len() == name.len() && r.name.bytes().zip(name.bytes()).all(|(a, b)| a == b.to_ascii_uppercase() || (a == b'_' && b == b'-')))
}

/// Preset by `ModemPreset` number.
pub fn preset_by_value(value: u8) -> Option<Preset> {
    PRESETS.iter().copied().find(|p| p.value == value)
}

/// `DisplayFormatters::getModemPresetDisplayName(preset, false, use_preset)`:
/// the default primary channel name.
pub fn preset_display_name(preset: u8, use_preset: bool) -> &'static str {
    if !use_preset {
        return "Custom";
    }
    preset_by_value(preset).map(|p| p.name).unwrap_or("Invalid")
}

/// Highest TX power of the SX1262 (and lowest), dBm.
pub const SX1262_MAX_DBM: i8 = 22;
pub const SX1262_MIN_DBM: i8 = -9;

/// The `LoRaConfig` fields `applyModemConfig` reads.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ModemConfig {
    pub region: u8,
    pub use_preset: bool,
    pub preset: u8,
    pub bandwidth_hz: u32,
    pub spreading_factor: u8,
    pub coding_rate: u8,
    /// 1-based slot, 0 = hash of the primary channel name.
    pub channel_num: u16,
    /// kHz, 0 = computed.
    pub override_freq_khz: u32,
    /// 0 = region limit.
    pub tx_power_dbm: i8,
}

/// What the radio actually uses (`applyModemConfig` result).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Effective {
    pub frequency_hz: u32,
    pub bandwidth_hz: u32,
    pub spreading_factor: u8,
    pub coding_rate: u8,
    /// Region limit (not licensed), clamped to the SX1262 range.
    pub tx_power_dbm: i8,
    /// Number of slots in the region at this bandwidth.
    pub num_channels: u32,
    /// 0-based slot (`None` with an override frequency).
    pub slot: Option<u32>,
    /// The requested modem did not fit the region: stock fell back to LongFast.
    pub fell_back: bool,
    pub region: RegionDef,
}

impl Effective {
    /// The modem profile (Meshtastic sync word / preamble).
    pub fn profile(&self) -> LoRaProfile {
        LoRaProfile {
            frequency_hz: self.frequency_hz,
            bandwidth_hz: self.bandwidth_hz,
            spreading_factor: self.spreading_factor,
            coding_rate: self.coding_rate,
            sync_word: SYNC_WORD,
            preamble_symbols: PREAMBLE_SYMBOLS,
            crc: true,
            implicit_header: false,
            tx_power_dbm: self.tx_power_dbm,
        }
    }
}

/// `RadioInterface::applyModemConfig` (meshtastic/firmware `master`):
///
/// ```text
/// preset: bw/sf/cr from modemPresetToParams; a coding_rate 5..8 that differs overrides cr
/// custom: bw/sf/cr as given
/// region span < bw  -> LongFast preset
/// power = tx_power; 0 or > limit -> limit           (then clamped to the SX1262 range)
/// numChannels = floor((freqEnd - freqStart) / (spacing + bw))     // float MHz, as stock
/// slot = (channel_num ? channel_num - 1 : hash(channelName)) % numChannels
/// freq = freqStart + bw/2 + slot * bw
/// override_frequency -> freq = override
/// ```
///
/// `channel_name` is the primary channel's effective name (preset display
/// name when empty). `None` for an unknown / non-sub-GHz region.
pub fn apply_modem_config(c: &ModemConfig, channel_name: &str) -> Option<Effective> {
    let region = region_by_code(c.region)?;
    let mut use_preset = c.use_preset;
    let mut preset = c.preset;
    let mut fell_back = false;
    let (bw, sf, cr) = loop {
        let (bw, sf, mut cr) = if use_preset {
            // modemPresetToParams: an unknown preset is LongFast.
            let p = preset_by_value(preset).unwrap_or(PRESETS[0]);
            (p.bandwidth_hz, p.spreading_factor, p.coding_rate)
        } else {
            (c.bandwidth_hz, c.spreading_factor, c.coding_rate)
        };
        if use_preset && (5..=8).contains(&c.coding_rate) && c.coding_rate != cr {
            cr = c.coding_rate;
        }
        if region.end_khz - region.start_khz < bw / 1000 || bw == 0 {
            use_preset = true;
            preset = 0;
            fell_back = true;
            if bw == PRESETS[0].bandwidth_hz {
                // cannot happen for a sub-GHz region (all are >= 250 kHz wide)
                return None;
            }
            continue;
        }
        break (bw, sf, cr);
    };
    let limit = region.power_limit_dbm;
    let mut power = c.tx_power_dbm;
    if power == 0 || power > limit {
        power = limit;
    }
    if power == 0 {
        power = 17;
    }
    let power = power.clamp(SX1262_MIN_DBM, SX1262_MAX_DBM);
    // The channel count in single precision floats, like the firmware.
    let start_mhz = region.start_khz as f32 / 1000.0;
    let end_mhz = region.end_khz as f32 / 1000.0;
    let bw_khz = bw as f32 / 1000.0;
    let spacing_mhz = region.spacing_khz as f32 / 1000.0;
    let num_channels = ((end_mhz - start_mhz) / (spacing_mhz + bw_khz / 1000.0)) as u32;
    let num_channels = num_channels.max(1);
    let slot = if c.channel_num != 0 { (c.channel_num as u32 - 1) % num_channels } else { djb2(channel_name) % num_channels };
    let mut frequency_hz = region.start_khz * 1000 + bw / 2 + slot * bw;
    let mut slot = Some(slot);
    if c.override_freq_khz != 0 {
        frequency_hz = c.override_freq_khz * 1000;
        slot = None;
    }
    Some(Effective { frequency_hz, bandwidth_hz: bw, spreading_factor: sf, coding_rate: cr, tx_power_dbm: power, num_channels, slot, fell_back, region })
}

/// Bandwidths the SX1262 supports, Hz.
pub const SX1262_BANDWIDTHS_HZ: [u32; 10] = [7_800, 10_400, 15_600, 20_800, 31_250, 41_700, 62_500, 125_000, 250_000, 500_000];

#[cfg(test)]
mod tests {
    use super::*;

    fn lf(region: u8, channel_num: u16) -> ModemConfig {
        ModemConfig { region, use_preset: true, preset: 0, bandwidth_hz: 0, spreading_factor: 0, coding_rate: 0, channel_num, override_freq_khz: 0, tx_power_dbm: 0 }
    }

    #[test]
    fn apply_modem_config_matches_stock() {
        // RU LongFast, slot 2 -> 869.075 MHz, power 20 (RU limit)
        let e = apply_modem_config(&lf(9, 2), "LongFast").unwrap();
        assert_eq!((e.frequency_hz, e.bandwidth_hz, e.spreading_factor, e.coding_rate, e.tx_power_dbm, e.num_channels), (869_075_000, 250_000, 11, 5, 20, 2));
        // EU_868 LongFast, slot from the name hash -> 869.525 MHz, 27 dBm clamped to 22
        let e = apply_modem_config(&lf(3, 0), "LongFast").unwrap();
        assert_eq!((e.frequency_hz, e.num_channels, e.slot, e.tx_power_dbm), (869_525_000, 1, Some(0), 22));
        // US LongFast -> 906.875 MHz (slot 20)
        let e = apply_modem_config(&lf(1, 0), "LongFast").unwrap();
        assert_eq!((e.frequency_hz, e.num_channels, e.slot), (906_875_000, 104, Some(19)));
        // override frequency, explicit power over the limit
        let mut c = lf(9, 2);
        c.override_freq_khz = 869_100;
        c.tx_power_dbm = 30;
        let e = apply_modem_config(&c, "x").unwrap();
        assert_eq!((e.frequency_hz, e.slot, e.tx_power_dbm), (869_100_000, None, 20));
        // ShortTurbo (500 kHz) does not fit EU_868 -> LongFast
        let mut c = lf(3, 0);
        c.preset = 8;
        let e = apply_modem_config(&c, "LongFast").unwrap();
        assert!(e.fell_back);
        assert_eq!((e.bandwidth_hz, e.spreading_factor), (250_000, 11));
        // custom modem, custom CR override on a preset
        let c = ModemConfig { region: 9, use_preset: false, preset: 0, bandwidth_hz: 62_500, spreading_factor: 8, coding_rate: 6, channel_num: 1, override_freq_khz: 0, tx_power_dbm: 10 };
        let e = apply_modem_config(&c, "Custom").unwrap();
        assert_eq!((e.frequency_hz, e.num_channels, e.tx_power_dbm, e.coding_rate), (868_731_250, 8, 10, 6));
        let mut c = lf(9, 2);
        c.coding_rate = 8;
        assert_eq!(apply_modem_config(&c, "").unwrap().coding_rate, 8);
        // the old table agrees with the new one for the shared regions
        for (name, region, code) in [("LongSlow", Region::Us915, 1u8), ("MediumFast", Region::Eu433, 2), ("ShortTurbo", Region::Anz, 6)] {
            let p = preset_params(name).unwrap();
            let c = ModemConfig { preset: p.value, ..lf(code, 0) };
            assert_eq!(apply_modem_config(&c, name).unwrap().frequency_hz, preset(name, region).unwrap().frequency_hz, "{}", name);
        }
        assert!(apply_modem_config(&lf(0, 0), "LongFast").is_none());
        assert!(apply_modem_config(&lf(13, 0), "LongFast").is_none());
        assert_eq!(region_by_name("eu-868").unwrap().code, 3);
        assert_eq!(preset_display_name(0, true), "LongFast");
        assert_eq!(preset_display_name(0, false), "Custom");
    }

    #[test]
    fn djb2_values_match_notes() {
        assert_eq!(djb2("LongFast"), 0x07c6_3403);
        assert_eq!(djb2("LongSlow"), 0x07cd_833a);
        assert_eq!(djb2("LongMod"), 0xe8f6_9d35);
        assert_eq!(djb2("MediumFast"), 0x5716_3d94);
        assert_eq!(djb2("ShortFast"), 0x23fb_41a3);
        assert_eq!(djb2("ShortTurbo"), 0xa46b_be81);
    }

    #[test]
    fn default_slots_match_notes() {
        let cases: &[(&str, Region, u32, u32)] = &[
            ("LongFast", Region::Us915, 20, 906_875_000),
            ("LongFast", Region::Eu868, 1, 869_525_000),
            ("LongFast", Region::Eu433, 4, 433_875_000),
            ("LongFast", Region::Anz, 20, 919_875_000),
            ("LongSlow", Region::Us915, 27, 905_312_500),
            ("LongSlow", Region::Eu868, 1, 869_462_500),
            ("LongSlow", Region::Eu433, 3, 433_312_500),
            ("LongMod", Region::Us915, 6, 902_687_500),
            ("LongMod", Region::Eu868, 2, 869_587_500),
            ("LongMod", Region::Eu433, 6, 433_687_500),
            ("MediumFast", Region::Us915, 45, 913_125_000),
            ("MediumFast", Region::Eu868, 1, 869_525_000),
            ("MediumFast", Region::Eu433, 1, 433_125_000),
            ("ShortFast", Region::Us915, 68, 918_875_000),
            ("ShortFast", Region::Eu868, 1, 869_525_000),
            ("ShortFast", Region::Eu433, 4, 433_875_000),
            ("ShortTurbo", Region::Us915, 50, 926_750_000),
            ("ShortTurbo", Region::Eu433, 2, 433_750_000),
            ("ShortTurbo", Region::Anz, 24, 926_750_000),
        ];
        for (name, region, slot1, freq) in cases {
            let p = preset_params(name).unwrap();
            let r = region_params(*region).unwrap();
            let (slot0, f) = frequency_slot(name, r, p.bandwidth_hz).unwrap();
            assert_eq!(slot0 + 1, *slot1, "{} {:?}", name, region);
            assert_eq!(f, *freq, "{} {:?}", name, region);
        }
        // 500 kHz is wider than the EU_868 span: no profile (firmware falls back to LongFast)
        assert!(preset("ShortTurbo", Region::Eu868).is_none());
        assert!(preset("LongFast", Region::Unknown).is_none());
        assert!(preset("nope", Region::Eu868).is_none());
    }

    #[test]
    fn profile_table_shape() {
        let all = profiles();
        assert!(all.iter().all(|p| p.protocol == ProtocolId::Meshtastic && p.profile.sync_word == 0x2B && p.profile.preamble_symbols == 16 && p.profile.crc && !p.profile.implicit_header));
        let lf = all.iter().find(|p| p.name == "LongFast" && p.region == "EU_868").unwrap();
        assert!(lf.verified);
        assert_eq!(lf.profile.frequency_hz, 869_525_000);
        assert_eq!(lf.profile.spreading_factor, 11);
        assert_eq!(lf.profile.coding_rate, 5);
        assert_eq!(lf.profile.tx_power_dbm, 27);
        assert_eq!(all.iter().filter(|p| p.region == "EU_868").count(), 7);
        assert_eq!(all.iter().filter(|p| p.region == "US_915").count(), 9);
        assert_eq!(matching_preset(&lf.profile).unwrap().name, "LongFast");
        assert!(matching_preset(&LoRaProfile::EVERYMESH_EU868).is_none());
    }
}
