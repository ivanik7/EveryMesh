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
//! one radio between Meshtastic and MeshCore (see "Scan" in
//! examples/common/runtime.rs). Both networks' radio settings come from the
//! app (GET_RADIO / SET_RADIO, flash record at `STORAGE_MAP.radio`); stock
//! defaults when none is saved.
//!
//! This file is the ESP32-S3 platform only: hardware init, the bleps GATT
//! server behind `runtime::CompanionLink`, Wi-Fi + HTTP API, battery ADC,
//! deep sleep. Everything else is `runtime::Runtime` (docs/PORTING.md).
#![no_std]
#![no_main]

extern crate alloc;

/// Console output of the shared code (examples/common/*.rs).
macro_rules! println {
    ($($arg:tt)*) => { esp_println::println!($($arg)*) };
}
#[allow(unused_macros)]
macro_rules! print {
    ($($arg:tt)*) => { esp_println::print!($($arg)*) };
}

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
#[path = "../../common/ota.rs"]
mod ota;
#[path = "../../common/storage.rs"]
mod storage;
#[path = "../../common/runtime.rs"]
mod runtime;

use alloc::vec::Vec;

use bleps::ad_structure::{create_advertising_data, AdStructure, BR_EDR_NOT_SUPPORTED, LE_GENERAL_DISCOVERABLE};
use bleps::attribute_server::{AttributeServer, NotificationData, WorkResult};
use bleps::{gatt, Ble, HciConnector};
use embedded_hal_bus::spi::ExclusiveDevice;
use esp_backtrace as _;
use esp_hal::analog::adc::{Adc, AdcCalCurve, AdcPin};
use esp_hal::delay::Delay;
use esp_hal::gpio::{Flex, GpioPin, Input, Level, Output, Pull};
use esp_hal::peripherals::ADC1;
use esp_hal::rng::Rng;
use esp_hal::spi::master::{Config as SpiConfig, Spi};
use esp_hal::spi::Mode as SpiMode;
use esp_hal::time::RateExtU32;
use esp_hal::uart::Uart;
use esp_hal::Blocking;
use esp_storage::FlashStorage;
use esp_wifi::ble::controller::BleConnector;
use everymesh_radio_sx126x::{BoardConfig, Sx126x};
use rand_core::RngCore;
use runtime::{CompanionLink, LinkEvent, NoLink, Platform, WifiCtx};
use storage::StorageMap;

/// Diagnostic build switch: BLE advertising (radio activity of the ESP32).
const BLE_ADVERTISE: bool = true;

/// Where the 32 byte identity seed is stored (last 4 KiB sector of 8 MiB).
const SEED_ADDR: u32 = 0x7F_F000;

/// Flash layout (unchanged since the first releases: existing flash keeps
/// working). The seed sector also holds the Wi-Fi record at +0x200
/// (`wifi::WIFI_ADDR`, ESP only).
const STORAGE_MAP: StorageMap = StorageMap {
    seed: SEED_ADDR,
    settings: SEED_ADDR + 0x100,
    repeat: SEED_ADDR + 0x300,
    screen: SEED_ADDR + 0x380,
    position: SEED_ADDR + 0x400,
    mc_peers: 0x7F_E000,
    mt_peers: 0x7F_D000,
    radio: 0x7F_C000,
    // ESP-IDF NVS partition of the original EveryMesh firmware (see
    // docs/research/ORIGINAL_FIRMWARE_NOTES.md): if it still holds the
    // `everymesh/ed25519_sk` key, the node keeps its original identity.
    nvs: Some((0x9000, 0x6000)),
};

fn now_ms() -> u64 {
    esp_hal::time::now().duration_since_epoch().to_millis()
}

/// The board's peripherals the runtime reaches through `Platform`.
struct Board<'d> {
    flash: FlashStorage,
    delay: Delay,
    rng: Rng,
    uart: Uart<'d, Blocking>,
    button: Input<'d>,
    led: Output<'d>,
    vext: Output<'d>,
    // Battery, as Meshtastic does it on the Heltec V3 (Power.cpp,
    // variants/heltec_v3): VBAT through a divider on GPIO1, enabled by
    // ADC_CTRL (GPIO37). The enable level differs between board revisions
    // (V3.0 active low, V3.1/3.2 active high): read the idle level with the
    // pin floating and drive the opposite; float it again afterwards.
    // ADC1 at 2.5 dB with eFuse curve calibration (mV), 15 samples averaged,
    // x4.9 x1.045, every 5 s, smoothed by half (in the runtime).
    adc_ctrl: Flex<'d>,
    adc_ctrl_enable: Level,
    vbat_pin: AdcPin<GpioPin<1>, ADC1, AdcCalCurve<ADC1>>,
    adc: Adc<'d, ADC1>,
    wifi: Option<wifi::Wifi<'d>>,
    ota: Option<ota::OtaSession>,
    ota_reboot_at: Option<u64>,
}

/// `Platform` for the runtime: the board plus the companion link of the
/// current BLE session (`NoLink` while booting).
struct Esp<'a, 'd, L> {
    b: &'a mut Board<'d>,
    link: L,
}

impl<L: CompanionLink> Platform for Esp<'_, '_, L> {
    type Storage = FlashStorage;
    type Link = L;

    fn now_ms(&self) -> u64 {
        now_ms()
    }
    fn delay_ms(&mut self, ms: u32) {
        self.b.delay.delay_millis(ms);
    }
    fn fill_random(&mut self, buf: &mut [u8]) {
        self.b.rng.fill_bytes(buf);
    }
    fn storage(&mut self) -> &mut FlashStorage {
        &mut self.b.flash
    }
    fn link(&mut self) -> &mut L {
        &mut self.link
    }
    fn console_read(&mut self, buf: &mut [u8]) -> usize {
        self.b.uart.read_buffered_bytes(buf).unwrap_or(0)
    }
    fn console_write(&mut self, s: &str) {
        let _ = self.b.uart.write_bytes(s.as_bytes());
    }
    fn button_pressed(&mut self) -> bool {
        self.b.button.is_low()
    }
    fn battery_sample_mv(&mut self) -> Option<f32> {
        let b = &mut *self.b;
        b.adc_ctrl.set_as_output();
        b.adc_ctrl.set_level(b.adc_ctrl_enable);
        b.delay.delay_millis(10);
        let _ = nb::block!(b.adc.read_oneshot(&mut b.vbat_pin));
        let (mut sum, mut n) = (0u32, 0u32);
        for _ in 0..15 {
            if let Ok(mv) = nb::block!(b.adc.read_oneshot(&mut b.vbat_pin)) {
                sum += mv as u32;
                n += 1;
            }
        }
        b.adc_ctrl.set_as_input(Pull::None);
        if n == 0 {
            return None;
        }
        log::debug!("vbat pin avg {} mV", sum / n);
        Some((sum as f32 / n as f32) * 4.9 * 1.045)
    }
    fn set_led(&mut self, on: bool) {
        self.b.led.set_level(if on { Level::High } else { Level::Low });
    }
    fn set_vext(&mut self, on: bool) {
        // Vext is active low.
        self.b.vext.set_level(if on { Level::Low } else { Level::High });
    }
    fn power_off(&mut self) -> ! {
        // Deep sleep until the button (GPIO0, active low) is pressed again.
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
    fn reboot(&mut self) {
        esp_hal::reset::software_reset();
    }
    fn wifi_poll(&mut self, now: u64, ctx: WifiCtx<'_>) {
        let b = &mut *self.b;
        if let Some(at) = b.ota_reboot_at {
            if now >= at {
                println!("ota: rebooting into new firmware");
                esp_hal::reset::software_reset();
            }
        }
        if let Some(w) = b.wifi.as_mut() {
            w.poll(now);
            // SET_WIFI from the app (BLE or HTTP): save + (re)connect, no reboot.
            if let Some((ssid, pass)) = ctx.companion.pending_wifi.take() {
                match w.apply_and_save(&mut b.flash, &ssid, &pass) {
                    Ok(()) => println!("wifi: set from app, ssid \"{}\"", ssid),
                    Err(e) => println!("wifi: {}", e),
                }
            }
            // SCAN_WIFI from the app (BLE): scan nearby APs and send results.
            if ctx.companion.pending_wifi_scan {
                ctx.companion.pending_wifi_scan = false;
                match w.scan() {
                    Ok(aps) => {
                        println!("wifi: scan found {} networks", aps.len());
                        ctx.companion.wifi_scan_results(&aps);
                    }
                    Err(e) => {
                        println!("wifi: {}", e);
                        ctx.companion.wifi_scan_error(e);
                    }
                }
            }
            // GET_WIFI reports this snapshot.
            let s = w.status();
            ctx.companion.wifi = companion::WifiInfo { state: s.state, ssid: alloc::string::String::from(s.ssid.as_str()), ip: s.ip, rssi: s.rssi };
            let mut be = http_api::CompanionBackend::new(ctx.companion, ctx.node, ctx.model, ctx.stats, ctx.model.battery_mv, ctx.uptime_s, &mut b.flash, &mut b.ota, "heltec-v3-esp32s3-sx1262");
            w.poll_http(now, &mut be);
            let ota_reboot = be.ota_reboot;
            ctx.actions.append(&mut be.actions);
            ctx.sends.append(&mut be.sends);
            if ota_reboot && b.ota_reboot_at.is_none() {
                // Give TCP ~800 ms to flush the 200 OK JSON response before reset.
                b.ota_reboot_at = Some(now + 800);
            }
        }
    }
    fn wifi_console(&mut self, arg: &str) {
        // `wifi <ssid> <password>` (ssid may be "quoted"), `wifi scan`, `wifi off`, `wifi`.
        let b = &mut *self.b;
        match b.wifi.as_mut() {
            None => println!("wifi: not available (init failed)"),
            Some(w) => {
                if arg == "scan" {
                    match w.scan() {
                        Ok(aps) => {
                            println!("wifi: {} networks", aps.len());
                            for ap in &aps {
                                println!("  {} ({} dBm, ch {}, {})", ap.ssid, ap.rssi_dbm, ap.channel, if ap.auth == 0 { "open" } else { "secured" });
                            }
                        }
                        Err(e) => println!("wifi: {}", e),
                    }
                    return;
                } else if arg == "off" {
                    let _ = w.apply_and_save(&mut b.flash, "", "");
                } else if !arg.is_empty() {
                    let (ssid, pass) = wifi::split_ssid_password(arg);
                    if let Err(e) = w.apply_and_save(&mut b.flash, ssid, pass) {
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
    }
}

/// The companion app link of one BLE connection session: the bleps
/// attribute server (write characteristic -> `rx`, notify characteristic
/// `tx_handle`, its CCCD `cccd_handle`).
struct BleLink<'a, 'b> {
    srv: &'a mut AttributeServer<'b, bleps::no_rng::NoRng>,
    rx: &'a core::cell::RefCell<Vec<u8>>,
    tx_handle: u16,
    cccd_handle: u16,
    disconnected: bool,
}

impl CompanionLink for BleLink<'_, '_> {
    fn take_rx(&mut self, buf: &mut Vec<u8>) -> usize {
        let mut rx = self.rx.borrow_mut();
        let n = rx.len();
        buf.append(&mut rx);
        n
    }
    fn connected(&mut self) -> bool {
        let mut cccd = [0u8; 1];
        self.srv.get_characteristic_value(self.cccd_handle, 0, &mut cccd) == Some(1) && cccd[0] == 1
    }
    fn poll(&mut self, chunk: Option<&[u8]>) -> LinkEvent {
        // 20 bytes per notification (`max_notify`): the server truncates to
        // the negotiated MTU and we cannot read it.
        let notification = chunk.map(|c| NotificationData::new(self.tx_handle, c));
        match self.srv.do_work_with_notification(notification) {
            Ok(WorkResult::GotDisconnected) => {
                println!("ble: disconnected");
                self.disconnected = true;
                LinkEvent::Disconnected
            }
            Ok(_) => LinkEvent::Ok,
            Err(e) => {
                log::debug!("ble {:?}", e);
                LinkEvent::Error
            }
        }
    }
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

    let rng = Rng::new(peripherals.RNG);
    // BLE controller (esp-wifi) for the companion app link.
    let timg0 = esp_hal::timer::timg::TimerGroup::new(peripherals.TIMG0);
    let wifi_init = esp_wifi::init(timg0.timer0, rng, peripherals.RADIO_CLK).expect("esp-wifi init");
    let mut bluetooth = peripherals.BT;
    let flash = FlashStorage::new();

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

    // OLED (SSD1306 over I2C): Vext (GPIO36, active low) powers the display on
    // the Heltec V3; reset it (the runtime inits it).
    let vext = Output::new(peripherals.GPIO36, Level::Low);
    delay.delay_millis(20);
    let mut oled_rst = Output::new(peripherals.GPIO21, Level::Low);
    delay.delay_millis(10);
    oled_rst.set_high();
    delay.delay_millis(10);
    let i2c = esp_hal::i2c::master::I2c::new(peripherals.I2C0, esp_hal::i2c::master::Config::default().with_frequency(400.kHz()))
        .expect("i2c")
        .with_sda(peripherals.GPIO17)
        .with_scl(peripherals.GPIO18);
    let oled = ui::Ssd1306::new(i2c, 0x3C);
    let button = Input::new(peripherals.GPIO0, Pull::Up);
    let led = Output::new(peripherals.GPIO35, Level::High);
    // Battery ADC (see `Board`).
    let mut adc_ctrl = Flex::new(peripherals.GPIO37);
    adc_ctrl.set_as_input(Pull::None);
    delay.delay_millis(2);
    let adc_ctrl_enable = if adc_ctrl.is_high() { Level::Low } else { Level::High };
    let mut adc_cfg = esp_hal::analog::adc::AdcConfig::new();
    let vbat_pin = adc_cfg.enable_pin_with_cal::<_, AdcCalCurve<ADC1>>(peripherals.GPIO1, esp_hal::analog::adc::Attenuation::_2p5dB);
    let adc = Adc::new(peripherals.ADC1, adc_cfg);
    // Console on UART0.
    let uart: Uart<'_, Blocking> = Uart::new(peripherals.UART0, esp_hal::uart::Config::default()).expect("uart");

    let mut board = Board { flash, delay, rng, uart, button, led, vext, adc_ctrl, adc_ctrl_enable, vbat_pin, adc, wifi: None, ota: None, ota_reboot_at: None };
    let mut rt = runtime::Runtime::new(&mut Esp { b: &mut board, link: NoLink }, STORAGE_MAP, radio, oled);

    // Wi-Fi station + HTTP API (docs/COMPANION_EXTENSIONS.md); BLE keeps running (coex).
    board.wifi = match wifi::Wifi::new(&wifi_init, peripherals.WIFI, wifi::load_credentials(&mut board.flash), now_ms()) {
        Ok(w) => Some(w),
        Err(e) => {
            println!("wifi: init failed {:?}", e);
            None
        }
    };
    if let Some(w) = &board.wifi {
        let s = w.status();
        println!("wifi: {} {}", s.state_name(), s.ssid);
    }
    println!("heap: {} B free, {} B used", esp_alloc::HEAP.free(), esp_alloc::HEAP.used());

    // Companion app link over BLE (see docs/COMPANION_PROTOCOL.md). The
    // attribute server borrows the controller for its whole life, so every
    // connection is a session: advertise, serve until the client disconnects,
    // then start over.
    let adv_name = rt.adv_name();
    let ble_rx: core::cell::RefCell<Vec<u8>> = core::cell::RefCell::new(Vec::new());
    'ble: loop {
        let connector = BleConnector::new(&wifi_init, &mut bluetooth);
        let hci = HciConnector::new(connector, now_ms);
        let mut ble = Ble::new(&hci);
        let r_init = ble.init();
        // Advertise once a second (bleps' default is ~160 ms): every BLE
        // transmission of the ESP32 disturbs the SX1262 next to it (CRC errors
        // on long SF11 frames), so keep the 2.4 GHz duty low.
        // bleps encodes the interval big-endian: 0x4006 goes out as 0x0640
        // (1600 x 0.625 ms = 1 s).
        let r_par = ble.cmd_set_le_advertising_parameters_custom(&bleps::AdvertisingParameters {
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
                let r = ble.cmd_set_le_advertising_data(adv);
                println!("ble: adv data {:?}", r.map(|_| ()));
            }
            Err(e) => log::warn!("adv data {:?}", e),
        }
        let r_en = ble.cmd_set_le_advertise_enable(BLE_ADVERTISE);
        println!("ble: init {:?} params {:?} enable {:?}", r_init.map(|_| ()), r_par.map(|_| ()), r_en.map(|_| ()));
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
        let mut platform = Esp { b: &mut board, link: BleLink { srv: &mut srv, rx: &ble_rx, tx_handle, cccd_handle: tx_notify_enable_handle, disconnected: false } };
        loop {
            rt.poll(&mut platform);
            if platform.link.disconnected {
                continue 'ble;
            }
        }
    }
}
