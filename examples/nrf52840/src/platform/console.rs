//! Serial console over USB CDC-ACM (embassy-usb), the nRF52840 counterpart
//! of the ESP32's UART0.
//!
//! The USB stack runs as tasks on the interrupt executor; the blocking main
//! loop talks to it through two byte pipes:
//! * [`read`] takes the bytes the host typed (non-blocking),
//! * [`write_str`] / [`println!`](crate::println) queue text (non-blocking;
//!   dropped when nobody has the port open or the buffer is full, so a
//!   missing host never stalls the radio loop).
//!
//! VBUS: the MPSL owns the POWER/CLOCK interrupt, so instead of
//! `HardwareVbusDetect` a task polls `POWER.USBREGSTATUS` and feeds a
//! `SoftwareVbusDetect`. While VBUS is present the HFXO is requested from
//! the MPSL (USB needs the crystal; the MPSL would otherwise stop it between
//! radio events).

use core::sync::atomic::{AtomicBool, Ordering};

use embassy_executor::Spawner;
use embassy_nrf::usb::vbus_detect::SoftwareVbusDetect;
use embassy_nrf::usb::Driver;
use embassy_nrf::{bind_interrupts, pac, peripherals, usb, Peri};
use embassy_sync::blocking_mutex::raw::CriticalSectionRawMutex;
use embassy_sync::pipe::Pipe;
use embassy_time::Timer;
use embassy_usb::class::cdc_acm::{CdcAcmClass, State};
use embassy_usb::UsbDevice;
use static_cell::StaticCell;

bind_interrupts!(struct Irqs {
    USBD => usb::InterruptHandler<peripherals::USBD>;
});

type UsbDriver = Driver<'static, &'static SoftwareVbusDetect>;

/// Host -> device (typed commands).
static RX: Pipe<CriticalSectionRawMutex, 256> = Pipe::new();
/// Device -> host (console output).
static TX: Pipe<CriticalSectionRawMutex, 4096> = Pipe::new();
/// A terminal has the port open (DTR set).
static OPEN: AtomicBool = AtomicBool::new(false);

/// USB identity. pid.codes test VID/PID: we must not reuse Adafruit's or a
/// board vendor's IDs for a different firmware.
pub const USB_VID: u16 = 0x1209;
pub const USB_PID: u16 = 0x0001;

/// Start USB. `hfclk` requests the HFXO (from the MPSL) while VBUS is present.
pub fn start(spawner: &Spawner, usbd: Peri<'static, peripherals::USBD>, mpsl: &'static nrf_mpsl::MultiprotocolServiceLayer<'static>) {
    static VBUS: StaticCell<SoftwareVbusDetect> = StaticCell::new();
    let vbus: &'static SoftwareVbusDetect = VBUS.init(SoftwareVbusDetect::new(false, false));
    use embassy_nrf::interrupt::InterruptExt;
    embassy_nrf::interrupt::USBD.set_priority(embassy_nrf::interrupt::Priority::P3);
    let driver = Driver::new(usbd, Irqs, &*vbus);

    let mut config = embassy_usb::Config::new(USB_VID, USB_PID);
    config.manufacturer = Some("EveryMesh");
    config.product = Some(crate::board::NAME);
    config.serial_number = Some(serial());
    config.max_power = 100;
    config.max_packet_size_0 = 64;

    static CONFIG_DESC: StaticCell<[u8; 256]> = StaticCell::new();
    static BOS_DESC: StaticCell<[u8; 256]> = StaticCell::new();
    static MSOS_DESC: StaticCell<[u8; 128]> = StaticCell::new();
    static CONTROL_BUF: StaticCell<[u8; 128]> = StaticCell::new();
    static STATE: StaticCell<State> = StaticCell::new();
    let mut builder = embassy_usb::Builder::new(
        driver,
        config,
        &mut CONFIG_DESC.init([0; 256])[..],
        &mut BOS_DESC.init([0; 256])[..],
        &mut MSOS_DESC.init([0; 128])[..],
        &mut CONTROL_BUF.init([0; 128])[..],
    );
    let class = CdcAcmClass::new(&mut builder, STATE.init(State::new()), 64);
    let usb = builder.build();

    spawner.spawn(usb_task(usb).expect("usb task"));
    spawner.spawn(cdc_task(class).expect("cdc task"));
    spawner.spawn(vbus_task(vbus, mpsl).expect("vbus task"));
}

/// Bytes typed on the console since the last call (up to `buf.len()`).
pub fn read(buf: &mut [u8]) -> usize {
    RX.try_read(buf).unwrap_or(0)
}

/// Queue text for the console. Never blocks; drops output while no
/// terminal has the port open or the buffer is full.
pub fn write_bytes(b: &[u8]) {
    if !OPEN.load(Ordering::Relaxed) {
        return;
    }
    let _ = TX.try_write(b);
}

pub fn write_str(s: &str) {
    write_bytes(s.as_bytes());
}

/// A terminal has the port open.
pub fn connected() -> bool {
    OPEN.load(Ordering::Relaxed)
}

/// `core::fmt::Write` sink for the console (used by `print!`/`println!`).
pub struct Writer;

impl core::fmt::Write for Writer {
    /// "\n" goes out as "\r\n" (terminals).
    fn write_str(&mut self, s: &str) -> core::fmt::Result {
        let mut first = true;
        for part in s.split('\n') {
            if !first {
                write_bytes(b"\r\n");
            }
            first = false;
            write_bytes(part.as_bytes());
        }
        Ok(())
    }
}

/// `log` backend writing to the console.
pub struct Logger;

impl log::Log for Logger {
    fn enabled(&self, _m: &log::Metadata) -> bool {
        true
    }
    fn log(&self, r: &log::Record) {
        if self.enabled(r.metadata()) {
            use core::fmt::Write;
            let _ = writeln!(Writer, "[{}] {}", r.level(), r.args());
        }
    }
    fn flush(&self) {}
}

/// Install [`Logger`] as the `log` backend at `level`.
pub fn init_logger(level: log::LevelFilter) {
    static LOGGER: Logger = Logger;
    let _ = log::set_logger(&LOGGER);
    log::set_max_level(level);
}

/// "XXXXXXXXXXXXXXXX" from FICR.DEVICEID.
fn serial() -> &'static str {
    static S: StaticCell<[u8; 16]> = StaticCell::new();
    let id = device_id();
    let s = S.init([0; 16]);
    for (i, c) in s.iter_mut().enumerate() {
        let n = ((id >> ((15 - i) * 4)) & 0xF) as u8;
        *c = if n < 10 { b'0' + n } else { b'A' + n - 10 };
    }
    core::str::from_utf8(s).unwrap_or("0")
}

/// 64-bit FICR device ID.
pub fn device_id() -> u64 {
    let f = pac::FICR;
    ((f.deviceid(1).read() as u64) << 32) | f.deviceid(0).read() as u64
}

#[embassy_executor::task]
async fn usb_task(mut usb: UsbDevice<'static, UsbDriver>) -> ! {
    usb.run().await
}

#[embassy_executor::task]
async fn cdc_task(class: CdcAcmClass<'static, UsbDriver>) -> ! {
    let (mut tx, mut rx) = class.split();
    loop {
        rx.wait_connection().await;
        let session = async {
            let mut out = [0u8; 64];
            let mut inb = [0u8; 64];
            loop {
                OPEN.store(rx.dtr(), Ordering::Relaxed);
                match embassy_futures::select::select3(TX.read(&mut out), rx.read_packet(&mut inb), Timer::after_millis(200)).await {
                    embassy_futures::select::Either3::First(n) => {
                        if tx.write_packet(&out[..n]).await.is_err() {
                            break;
                        }
                        if n == 64 && tx.write_packet(&[]).await.is_err() {
                            break;
                        }
                    }
                    embassy_futures::select::Either3::Second(Ok(n)) => {
                        let _ = RX.try_write(&inb[..n]);
                    }
                    embassy_futures::select::Either3::Second(Err(_)) => break,
                    embassy_futures::select::Either3::Third(()) => {}
                }
            }
        };
        session.await;
        OPEN.store(false, Ordering::Relaxed);
        TX.clear();
    }
}

#[embassy_executor::task]
async fn vbus_task(vbus: &'static SoftwareVbusDetect, _mpsl: &'static nrf_mpsl::MultiprotocolServiceLayer<'static>) -> ! {
    use nrf_mpsl::raw;
    let mut present = false;
    let mut ready = false;
    loop {
        let st = pac::POWER.usbregstatus().read();
        let now = st.vbusdetect();
        if now != present {
            present = now;
            ready = false;
            // Keep the HFXO on while USB is powered (released on unplug).
            unsafe {
                if now {
                    raw::mpsl_clock_hfclk_src_request(raw::MPSL_CLOCK_HF_SRC_XO as _, None);
                } else {
                    raw::mpsl_clock_hfclk_src_release(raw::MPSL_CLOCK_HF_SRC_XO as _);
                }
            }
            vbus.detected(now);
        }
        if present && !ready && st.outputrdy() {
            ready = true;
            vbus.ready();
        }
        Timer::after_millis(100).await;
    }
}
