#![allow(dead_code)]
//! Compile-time board description, one cargo feature per board.
//!
//! Every value is taken from meshtastic/firmware
//! `variants/nrf52840/<board>/variant.h` (+ `variant.cpp` for the Arduino pin
//! map, + `platformio.ini` / `boards/<board>.json` for the SoftDevice). Pins
//! are absolute nRF52840 GPIO numbers: `port * 32 + pin` (P1.10 = 42).
//! Items marked UNCERTAIN need a check on real hardware (docs/NRF52.md).

use embassy_nrf::gpio::AnyPin;
use embassy_nrf::Peri;
use everymesh_radio_sx126x::BoardConfig;

/// `port * 32 + pin`.
pub const fn p(port: u8, pin: u8) -> u8 {
    port * 32 + pin
}

/// SX1262 wiring.
#[derive(Clone, Copy, Debug)]
pub struct RadioPins {
    pub sck: u8,
    pub mosi: u8,
    pub miso: u8,
    pub nss: u8,
    pub reset: u8,
    pub busy: u8,
    pub dio1: u8,
    /// RF switch RX enable (driven high while receiving, low while
    /// transmitting; DIO2 drives the TX side), RadioLib `setRfSwitchPins`.
    pub rxen: Option<u8>,
    /// RF switch TX enable (high while transmitting), if wired.
    pub txen: Option<u8>,
}

/// A push button.
#[derive(Clone, Copy, Debug)]
pub struct ButtonPin {
    pub pin: u8,
    pub active_low: bool,
    /// Enable the internal pull resistor (up when active low, down otherwise).
    pub internal_pull: bool,
}

/// A status LED.
#[derive(Clone, Copy, Debug)]
pub struct LedPin {
    pub pin: u8,
    /// Level that lights the LED (`LED_STATE_ON`).
    pub on_high: bool,
}

/// Battery voltage divider on a SAADC input.
#[derive(Clone, Copy, Debug)]
pub struct BatterySense {
    /// SAADC analog input number (AIN0 = P0.02, AIN1 = P0.03, AIN2 = P0.04,
    /// AIN3 = P0.05, AIN4 = P0.28, AIN5 = P0.29, AIN6 = P0.30, AIN7 = P0.31).
    pub ain: u8,
    /// `ADC_MULTIPLIER`: battery mV = pin mV * multiplier.
    pub multiplier: f32,
    /// Divider enable pin and its active level (`ADC_CTRL` / `ADC_CTRL_ENABLED`).
    pub enable: Option<(u8, bool)>,
}

/// Display fitted to the board (no driver yet; recorded for the UI layer).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Display {
    None,
    /// SSD1306 128x64 OLED on I2C (sda, scl), address 0x3C.
    Ssd1306 { sda: u8, scl: u8 },
    /// SH1107 128x64 OLED on I2C (sda, scl), address 0x3C.
    Sh1107 { sda: u8, scl: u8 },
    /// ST7789 TFT on SPI.
    St7789 { width: u16, height: u16, cs: u8, dc: u8, sck: u8, mosi: u8, reset: u8, power: u8, backlight: u8 },
    /// 1.54" 200x200 e-paper (GDEH0154D67 / SSD1681) on SPI.
    Epaper154 { cs: u8, dc: u8, reset: u8, busy: u8, sck: u8, mosi: u8 },
}

/// Which SoftDevice the stock bootloader keeps below the application.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SoftDevice {
    /// S140 6.1.1 (Adafruit default): application at 0x26000.
    S140v6,
    /// S140 7.3.0 (Seeed boards): application at 0x27000.
    S140v7,
}

#[cfg(feature = "sd-s140-v6")]
pub const SOFTDEVICE: SoftDevice = SoftDevice::S140v6;
#[cfg(feature = "sd-s140-v7")]
pub const SOFTDEVICE: SoftDevice = SoftDevice::S140v7;

/// Start of the application image (must match memory.x, see build.rs).
pub const APP_BASE: u32 = match SOFTDEVICE {
    SoftDevice::S140v6 => 0x26000,
    SoftDevice::S140v7 => 0x27000,
};

/// TCXO voltage codes for `SetDIO3AsTCXOCtrl`.
pub const TCXO_1V8: u8 = 0x02;
pub const TCXO_3V3: u8 = 0x07;

/// SX1262 module: high-power PA, DIO2 drives the RF switch, DC-DC, TCXO on
/// DIO3 at `tcxo` (feature `sx126x-xtal`: crystal module, DIO3 unused).
const fn sx1262(tcxo: u8) -> BoardConfig {
    let dio3_tcxo = if cfg!(feature = "sx126x-xtal") { None } else { Some(tcxo) };
    BoardConfig { high_power_pa: true, dio2_rf_switch: true, dio3_tcxo, dcdc: true, tcxo_delay_ms: 5 }
}

/// Take a GPIO by number. Each board pin must be taken once.
///
/// # Safety
/// The caller must not take the same pin twice, nor a pin another driver
/// already owns.
pub unsafe fn pin(n: u8) -> Peri<'static, AnyPin> {
    AnyPin::steal(n)
}

#[cfg(not(any(
    feature = "rak4631",
    feature = "t-echo",
    feature = "heltec-t114",
    feature = "xiao-nrf52840-kit",
    feature = "thinknode-m1",
    feature = "nano-g2-ultra",
    feature = "wio-tracker-l1",
    feature = "promicro-diy"
)))]
compile_error!("select a board: --features rak4631|t-echo|heltec-t114|xiao-nrf52840-kit|thinknode-m1|nano-g2-ultra|wio-tracker-l1|promicro-diy");

#[cfg(all(feature = "sd-s140-v6", feature = "sd-s140-v7"))]
compile_error!("select exactly one board feature");

// ---------------------------------------------------------------------------
// RAK4631 (WisBlock RAK4630 module: nRF52840 + SX1262, TCXO, DIO2 switch).
#[cfg(feature = "rak4631")]
mod imp {
    use super::*;
    pub const NAME: &str = "RAK4631";
    pub const RADIO: RadioPins = RadioPins { sck: p(1, 11), mosi: p(1, 12), miso: p(1, 13), nss: p(1, 10), reset: p(1, 6), busy: p(1, 14), dio1: p(1, 15), rxen: None, txen: None };
    pub const SX126X: BoardConfig = sx1262(TCXO_1V8);
    /// 3V3_S rail (WB_IO2, P1.02) and SX126X_POWER_EN (P1.05).
    pub const POWER_ENABLE: &[(u8, bool)] = &[(p(1, 2), true), (p(1, 5), true)];
    /// WB_IO5 = P0.09 (NFC1, needs the NFC pins as GPIO): only on base boards
    /// that route a button there (RAK19003 / RAK19007 user button on IO5).
    pub const BUTTON: Option<ButtonPin> = Some(ButtonPin { pin: p(0, 9), active_low: true, internal_pull: true });
    pub const LED: Option<LedPin> = Some(LedPin { pin: p(1, 3), on_high: true });
    pub const LED2: Option<LedPin> = Some(LedPin { pin: p(1, 4), on_high: true });
    /// PIN_A0 = P0.05 (AIN3), x1.73.
    pub const BATTERY: Option<BatterySense> = Some(BatterySense { ain: 3, multiplier: 1.73, enable: None });
    /// Optional WisBlock display modules (RAK14000 e-paper, RAK1921 SSD1306): none by default.
    pub const DISPLAY: Display = Display::None;
    pub const LFXO: bool = true;
    pub const UNCERTAIN: &str = "button P0.09 exists only on some base boards";
}

// ---------------------------------------------------------------------------
// LilyGo T-Echo (nRF52840 + SX1262, 1.54" e-paper).
#[cfg(feature = "t-echo")]
mod imp {
    use super::*;
    pub const NAME: &str = "T-Echo";
    pub const RADIO: RadioPins = RadioPins { sck: p(0, 19), mosi: p(0, 22), miso: p(0, 23), nss: p(0, 24), reset: p(0, 25), busy: p(0, 17), dio1: p(0, 20), rxen: None, txen: None };
    /// TCXO_OPTIONAL in Meshtastic: production boards have the 1.8 V TCXO.
    pub const SX126X: BoardConfig = sx1262(TCXO_1V8);
    /// PIN_POWER_EN P0.12: e-paper, GPS, LoRa and sensors.
    pub const POWER_ENABLE: &[(u8, bool)] = &[(p(0, 12), true)];
    pub const BUTTON: Option<ButtonPin> = Some(ButtonPin { pin: p(1, 10), active_low: true, internal_pull: true });
    /// PIN_LED1 P0.14 (blue), active low; green P0.15, red P0.13.
    pub const LED: Option<LedPin> = Some(LedPin { pin: p(0, 14), on_high: false });
    pub const LED2: Option<LedPin> = Some(LedPin { pin: p(0, 15), on_high: false });
    /// PIN_A0 = P0.04 (AIN2), x2.0.
    pub const BATTERY: Option<BatterySense> = Some(BatterySense { ain: 2, multiplier: 2.0, enable: None });
    pub const DISPLAY: Display = Display::Epaper154 { cs: p(0, 30), dc: p(0, 28), reset: p(0, 2), busy: p(0, 3), sck: p(0, 31), mosi: p(0, 29) };
    pub const LFXO: bool = true;
    pub const UNCERTAIN: &str = "TCXO marked optional in Meshtastic (early boards may have a crystal)";
}

// ---------------------------------------------------------------------------
// Heltec Mesh Node T114 (nRF52840 + SX1262, ST7789 1.14" TFT).
#[cfg(feature = "heltec-t114")]
mod imp {
    use super::*;
    pub const NAME: &str = "Heltec T114";
    pub const RADIO: RadioPins = RadioPins { sck: p(0, 19), mosi: p(0, 22), miso: p(0, 23), nss: p(0, 24), reset: p(0, 25), busy: p(0, 17), dio1: p(0, 20), rxen: None, txen: None };
    pub const SX126X: BoardConfig = sx1262(TCXO_1V8);
    /// VEXT_ENABLE P0.21 (GPS / QuickLink I2C), active high.
    pub const POWER_ENABLE: &[(u8, bool)] = &[(p(0, 21), true)];
    pub const BUTTON: Option<ButtonPin> = Some(ButtonPin { pin: p(1, 10), active_low: true, internal_pull: true });
    /// PIN_LED1 P1.03 (green), active low.
    pub const LED: Option<LedPin> = Some(LedPin { pin: p(1, 3), on_high: false });
    pub const LED2: Option<LedPin> = None;
    /// BATTERY_PIN P0.04 (AIN2), ADC_CTRL P0.06 active high, x4.916.
    pub const BATTERY: Option<BatterySense> = Some(BatterySense { ain: 2, multiplier: 4.916, enable: Some((p(0, 6), true)) });
    /// VTFT_CTRL P0.03 powers the panel (active low), VTFT_LEDA P0.15 backlight (active low).
    pub const DISPLAY: Display = Display::St7789 { width: 240, height: 135, cs: p(0, 11), dc: p(0, 12), sck: p(1, 8), mosi: p(1, 9), reset: p(0, 2), power: p(0, 3), backlight: p(0, 15) };
    pub const LFXO: bool = true;
    pub const UNCERTAIN: &str = "button active level/pull not stated in variant.h (Meshtastic default: active low, pull-up)";
}

// ---------------------------------------------------------------------------
// Seeed XIAO nRF52840 Kit (XIAO nRF52840 + Wio-SX1262 module, default pinout).
#[cfg(feature = "xiao-nrf52840-kit")]
mod imp {
    use super::*;
    pub const NAME: &str = "XIAO nRF52840 Kit";
    // D8 = P1.13 SCK, D10 = P1.15 MOSI, D9 = P1.14 MISO, D4 = P0.04 NSS,
    // D2 = P0.28 RESET, D3 = P0.29 BUSY, D1 = P0.03 DIO1, D5 = P0.05 RXEN.
    pub const RADIO: RadioPins = RadioPins { sck: p(1, 13), mosi: p(1, 15), miso: p(1, 14), nss: p(0, 4), reset: p(0, 28), busy: p(0, 29), dio1: p(0, 3), rxen: Some(p(0, 5)), txen: None };
    pub const SX126X: BoardConfig = sx1262(TCXO_1V8);
    pub const POWER_ENABLE: &[(u8, bool)] = &[];
    /// The kit has no user button in the default pinout (D0 is the GNSS standby line).
    pub const BUTTON: Option<ButtonPin> = None;
    /// RGB LED, common anode: green P0.30, blue P0.06, red P0.26.
    pub const LED: Option<LedPin> = Some(LedPin { pin: p(0, 30), on_high: false });
    pub const LED2: Option<LedPin> = Some(LedPin { pin: p(0, 6), on_high: false });
    /// PIN_VBAT P0.31 (AIN7), VBAT_ENABLE P0.14 active low (sink), 1M/510k -> x3.
    pub const BATTERY: Option<BatterySense> = Some(BatterySense { ain: 7, multiplier: 3.0, enable: Some((p(0, 14), false)) });
    pub const DISPLAY: Display = Display::None;
    pub const LFXO: bool = true;
    pub const UNCERTAIN: &str = "kit pinout differs between the DIP (default) and B2B (SEEED_XIAO_NRF_WIO_BTB) Wio-SX1262 carriers; no button";
}

// ---------------------------------------------------------------------------
// Elecrow ThinkNode M1 (nRF52840 + SX1262, 1.54" e-paper).
#[cfg(feature = "thinknode-m1")]
mod imp {
    use super::*;
    pub const NAME: &str = "ThinkNode M1";
    pub const RADIO: RadioPins = RadioPins { sck: p(0, 19), mosi: p(0, 22), miso: p(0, 23), nss: p(0, 24), reset: p(0, 25), busy: p(0, 17), dio1: p(0, 20), rxen: None, txen: None };
    /// The module's TCXO runs at 3.3 V (SX126X_DIO3_TCXO_VOLTAGE 3.3).
    pub const SX126X: BoardConfig = sx1262(TCXO_3V3);
    /// PIN_POWER_EN P0.12 (all peripherals) and SX126X_POWER_EN P0.21.
    pub const POWER_ENABLE: &[(u8, bool)] = &[(p(0, 12), true), (p(0, 21), true)];
    /// PIN_BUTTON1 P1.10 (P1.07 is the second, "alt" button).
    pub const BUTTON: Option<ButtonPin> = Some(ButtonPin { pin: p(1, 10), active_low: true, internal_pull: true });
    /// LED_NOTIFICATION P0.13 (blue), LED_POWER P1.04 (red), active high.
    pub const LED: Option<LedPin> = Some(LedPin { pin: p(0, 13), on_high: true });
    pub const LED2: Option<LedPin> = Some(LedPin { pin: p(1, 4), on_high: true });
    /// PIN_A0 = P0.04 (AIN2), x2.015.
    pub const BATTERY: Option<BatterySense> = Some(BatterySense { ain: 2, multiplier: 2.015, enable: None });
    pub const DISPLAY: Display = Display::Epaper154 { cs: p(0, 30), dc: p(0, 28), reset: p(0, 2), busy: p(0, 3), sck: p(0, 31), mosi: p(0, 29) };
    pub const LFXO: bool = true;
    pub const UNCERTAIN: &str = "V1 vs V2 boards differ (GPS, battery sense tie); button active level from Meshtastic defaults";
}

// ---------------------------------------------------------------------------
// Nano G2 Ultra (B&Q Consulting; nRF52840 + SX1262, SH1107 OLED).
#[cfg(feature = "nano-g2-ultra")]
mod imp {
    use super::*;
    pub const NAME: &str = "Nano G2 Ultra";
    pub const RADIO: RadioPins = RadioPins { sck: p(0, 12), mosi: p(0, 11), miso: p(1, 9), nss: p(1, 13), reset: p(1, 15), busy: p(1, 11), dio1: p(1, 10), rxen: None, txen: None };
    pub const SX126X: BoardConfig = sx1262(TCXO_1V8);
    pub const POWER_ENABLE: &[(u8, bool)] = &[];
    pub const BUTTON: Option<ButtonPin> = Some(ButtonPin { pin: p(1, 6), active_low: true, internal_pull: true });
    /// No LED pin in variant.h (LED_STATE_ON only).
    pub const LED: Option<LedPin> = None;
    pub const LED2: Option<LedPin> = None;
    /// PIN_A4 = P0.02 (AIN0), x2.0.
    pub const BATTERY: Option<BatterySense> = Some(BatterySense { ain: 0, multiplier: 2.0, enable: None });
    /// USE_SH1107_128_64 on I2C SDA P0.17 / SCL P0.15 (not an SSD1306).
    pub const DISPLAY: Display = Display::Sh1107 { sda: p(0, 17), scl: p(0, 15) };
    pub const LFXO: bool = true;
    pub const UNCERTAIN: &str = "display is an SH1107 (128x64), not an SSD1306; no LED";
}

// ---------------------------------------------------------------------------
// Seeed Wio Tracker L1 (nRF52840 + Wio-SX1262, SSD1306 OLED). S140 7.3.0.
#[cfg(feature = "wio-tracker-l1")]
mod imp {
    use super::*;
    pub const NAME: &str = "Wio Tracker L1";
    // D8 = P0.30 SCK, D10 = P0.28 MOSI, D9 = P0.03 MISO, D4 = P1.14 NSS,
    // D2 = P1.07 RESET, D3 = P1.10 BUSY, D1 = P0.07 DIO1, D5 = P1.08 RXEN.
    pub const RADIO: RadioPins = RadioPins { sck: p(0, 30), mosi: p(0, 28), miso: p(0, 3), nss: p(1, 14), reset: p(1, 7), busy: p(1, 10), dio1: p(0, 7), rxen: Some(p(1, 8)), txen: None };
    pub const SX126X: BoardConfig = sx1262(TCXO_1V8);
    pub const POWER_ENABLE: &[(u8, bool)] = &[];
    /// D13 = P0.08 program/cancel button, active low, external pull-up.
    pub const BUTTON: Option<ButtonPin> = Some(ButtonPin { pin: p(0, 8), active_low: true, internal_pull: false });
    /// PIN_LED1 = D11 = P1.01, active high.
    pub const LED: Option<LedPin> = Some(LedPin { pin: p(1, 1), on_high: true });
    pub const LED2: Option<LedPin> = None;
    /// PIN_VBAT D16 = P0.31 (AIN7), BAT_CTL D30 = P0.04 active high, x2.0.
    pub const BATTERY: Option<BatterySense> = Some(BatterySense { ain: 7, multiplier: 2.0, enable: Some((p(0, 4), true)) });
    /// SSD1306 on I2C D14 = P0.06 (SDA) / D15 = P0.05 (SCL).
    pub const DISPLAY: Display = Display::Ssd1306 { sda: p(0, 6), scl: p(0, 5) };
    pub const LFXO: bool = true;
    pub const UNCERTAIN: &str = "variant.h comments and variant.cpp pin map disagree in places (D0, LED2); LED2 = D12 is the buzzer";
}

// ---------------------------------------------------------------------------
// nRF52 Pro Micro DIY (nice!nano-style board + E22/Ebyte/HT-RA62 SX1262),
// standard (not EasyPromicro) pinout. LF clock from the RC oscillator.
#[cfg(feature = "promicro-diy")]
mod imp {
    use super::*;
    pub const NAME: &str = "nRF52 Pro Micro DIY";
    pub const RADIO: RadioPins = RadioPins { sck: p(1, 11), mosi: p(1, 15), miso: p(0, 2), nss: p(1, 13), reset: p(0, 9), busy: p(0, 29), dio1: p(0, 10), rxen: Some(p(0, 17)), txen: None };
    /// TCXO_OPTIONAL: E22-900M22S/M30S, HT-RA62 have a 1.8 V TCXO; modules
    /// with a crystal (E22-900MM22S, RA-01SH) need `dio3_tcxo: None`.
    pub const SX126X: BoardConfig = sx1262(TCXO_1V8);
    /// PIN_3V3_EN P0.13.
    pub const POWER_ENABLE: &[(u8, bool)] = &[(p(0, 13), true)];
    pub const BUTTON: Option<ButtonPin> = Some(ButtonPin { pin: p(1, 0), active_low: true, internal_pull: true });
    pub const LED: Option<LedPin> = Some(LedPin { pin: p(0, 15), on_high: true });
    pub const LED2: Option<LedPin> = None;
    /// BATTERY_PIN P0.31 (AIN7), x1.73.
    pub const BATTERY: Option<BatterySense> = Some(BatterySense { ain: 7, multiplier: 1.73, enable: None });
    /// Optional SSD1306 on I2C SDA P1.04 / SCL P0.11.
    pub const DISPLAY: Display = Display::Ssd1306 { sda: p(1, 4), scl: p(0, 11) };
    /// USE_LFRC: no 32 kHz crystal on most clones.
    pub const LFXO: bool = false;
    pub const UNCERTAIN: &str = "DIY wiring: TCXO vs crystal module, DIO2-to-TXEN link on E22 modules, NFC pins P0.09/P0.10 used as GPIO";
}

pub use imp::*;
