//! The nRF52840 `runtime::Platform` and `runtime::CompanionLink`: glue from
//! the platform modules (src/platform) to the shared runtime.

use alloc::vec::Vec;

use embassy_nrf::twim::{self, Twim};
use embassy_nrf::{bind_interrupts, peripherals, Peri};
use embedded_hal::i2c::{ErrorKind, ErrorType, I2c, Operation};
use rand_chacha::rand_core::{RngCore, SeedableRng};

use crate::board::{self, Display};
use crate::platform::battery::Battery;
use crate::platform::button::{Button, Led};
use crate::platform::{ble, console as usb, power, storage as flash, time};
use crate::runtime::{CompanionLink, LinkEvent, Platform, Runtime};
use crate::Hw;

bind_interrupts!(struct Irqs {
    TWISPI0 => twim::InterruptHandler<peripherals::TWISPI0>;
});

/// Record addresses for the shared storage helpers (platform/storage.rs).
pub const STORAGE_MAP: crate::storage::StorageMap = crate::storage::StorageMap {
    seed: flash::MAP.seed,
    settings: flash::MAP.settings,
    repeat: flash::MAP.repeat,
    screen: flash::MAP.screen,
    position: flash::MAP.position,
    mc_peers: flash::MAP.mc_peers,
    mt_peers: flash::MAP.mt_peers,
    radio: flash::MAP.radio,
    nvs: None,
};

/// BLE companion link (SoftDevice Controller + TrouBLE, platform/ble.rs).
pub struct NrfLink(pub ble::BleLink);

impl CompanionLink for NrfLink {
    fn take_rx(&mut self, buf: &mut Vec<u8>) -> usize {
        let mut tmp = [0u8; 128];
        let mut total = 0;
        loop {
            let n = self.0.read(&mut tmp);
            if n == 0 {
                return total;
            }
            buf.extend_from_slice(&tmp[..n]);
            total += n;
        }
    }
    fn connected(&mut self) -> bool {
        self.0.subscribed()
    }
    fn max_notify(&self) -> usize {
        ble::NOTIFY_CHUNK
    }
    fn poll(&mut self, chunk: Option<&[u8]>) -> LinkEvent {
        if self.0.take_disconnect() {
            println!("ble: disconnected");
            return LinkEvent::Disconnected;
        }
        match chunk {
            // Queue full: keep the chunk, retry on the next pass.
            Some(c) if !self.0.write_all(c) => LinkEvent::Error,
            _ => LinkEvent::Ok,
        }
    }
}

/// I2C bus of the OLED, or a stub whose writes fail (headless boards).
pub enum OledBus {
    Twim(Twim<'static>),
    None,
}

impl ErrorType for OledBus {
    type Error = ErrorKind;
}

impl I2c for OledBus {
    fn transaction(&mut self, address: u8, operations: &mut [Operation<'_>]) -> Result<(), ErrorKind> {
        match self {
            OledBus::Twim(t) => I2c::transaction(t, address, operations).map_err(|e| embedded_hal::i2c::Error::kind(&e)),
            OledBus::None => Err(ErrorKind::Other),
        }
    }
}

fn oled_bus(twim: Option<Peri<'static, peripherals::TWISPI0>>) -> OledBus {
    match (board::DISPLAY, twim) {
        (Display::Ssd1306 { sda, scl }, Some(t)) => {
            use embassy_nrf::interrupt::InterruptExt;
            embassy_nrf::interrupt::TWISPI0.set_priority(embassy_nrf::interrupt::Priority::P3);
            static BUF: static_cell::StaticCell<[u8; 1100]> = static_cell::StaticCell::new();
            let mut cfg = twim::Config::default();
            cfg.frequency = twim::Frequency::K400;
            let (sda, scl) = unsafe { (board::pin(sda), board::pin(scl)) };
            OledBus::Twim(Twim::new(t, Irqs, sda, scl, cfg, &mut BUF.init([0; 1100])[..]))
        }
        _ => OledBus::None,
    }
}

pub struct Nrf {
    storage: flash::Storage,
    rng: crate::platform::rng::Rng,
    button: Option<Button>,
    led: Option<Led>,
    battery: Option<Battery>,
    link: NrfLink,
}

impl Platform for Nrf {
    type Storage = flash::Storage;
    type Link = NrfLink;

    fn now_ms(&self) -> u64 {
        time::now_ms()
    }
    fn delay_ms(&mut self, ms: u32) {
        time::delay_ms(ms);
    }
    fn fill_random(&mut self, buf: &mut [u8]) {
        self.rng.fill_bytes(buf);
    }
    fn storage(&mut self) -> &mut flash::Storage {
        &mut self.storage
    }
    fn link(&mut self) -> &mut NrfLink {
        &mut self.link
    }
    fn console_read(&mut self, buf: &mut [u8]) -> usize {
        let n = usb::read(buf);
        // nRF-only command: `uf2` reboots into the bootloader's UF2 drive
        // (drag-and-drop update without the double reset).
        static mut LINE: [u8; 8] = [0; 8];
        static mut LEN: usize = 0;
        for &c in &buf[..n] {
            unsafe {
                if c == b'\r' || c == b'\n' {
                    if LEN == 3 && LINE[..3] == *b"uf2" {
                        crate::platform::power::reboot_to_uf2();
                    }
                    LEN = 0;
                } else if LEN < 8 {
                    LINE[LEN] = c;
                    LEN += 1;
                } else {
                    LEN = 9;
                }
            }
        }
        n
    }
    fn console_write(&mut self, s: &str) {
        use core::fmt::Write;
        let _ = usb::Writer.write_str(s);
    }
    fn button_pressed(&mut self) -> bool {
        self.button.as_ref().map(|b| b.is_pressed()).unwrap_or(false)
    }
    fn battery_sample_mv(&mut self) -> Option<f32> {
        let b = self.battery.as_mut()?;
        let mut sum = 0u32;
        for _ in 0..4 {
            sum += b.read_mv() as u32;
        }
        Some(sum as f32 / 4.0)
    }
    fn set_led(&mut self, on: bool) {
        if let Some(l) = self.led.as_mut() {
            l.set(on);
        }
    }
    fn set_vext(&mut self, on: bool) {
        if !on {
            power::disable_rails(board::POWER_ENABLE);
        }
    }
    fn power_off(&mut self) -> ! {
        power::disable_rails(board::POWER_ENABLE);
        if board::BUTTON.is_none() {
            println!("power: no button on this board, wake with reset");
            time::delay_ms(200);
        }
        power::system_off(board::BUTTON)
    }
    fn reboot(&mut self) {
        power::reset()
    }
}

pub fn run(hw: Hw) -> ! {
    let Hw { storage, radio, seed, twim } = hw;
    let mut p = Nrf {
        storage,
        rng: crate::platform::rng::Rng::from_seed(seed),
        button: board::BUTTON.map(Button::new),
        led: board::LED.map(Led::new),
        battery: board::BATTERY.map(Battery::new),
        link: NrfLink(ble::BleLink),
    };
    let oled = crate::ui::Ssd1306::new(oled_bus(twim), 0x3C);
    let mut rt = Runtime::new(&mut p, STORAGE_MAP, radio, oled);
    let name = rt.adv_name();
    ble::advertise_as(&name);
    println!("ble: advertising as {}", name);
    loop {
        crate::diag::wdt_feed();
        rt.poll(&mut p);
    }
}
