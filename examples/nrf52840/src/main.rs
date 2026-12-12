//! EveryMesh on nRF52840 + SX1262 boards (the boards Meshtastic supports),
//! booted by the stock Adafruit UF2 bootloader next to the S140 SoftDevice.
//! See docs/NRF52.md.
//!
//! Execution model: the shared runtime (examples/common/runtime.rs) is a
//! blocking superloop and runs in thread mode. Everything asynchronous (MPSL
//! low-priority work, the BLE host on the SoftDevice Controller, USB CDC)
//! runs on an interrupt executor (EGU1_SWI1, priority 6) that preempts it.
//! The MPSL owns priority 0 (RADIO, TIMER0, RTC0); nothing else uses it.
//!
//! Feature `bringup`: a standalone radio/BLE/flash check instead of the runtime.
#![no_std]
#![no_main]

extern crate alloc;

/// Console output of the shared code (examples/common/*.rs): USB CDC.
macro_rules! println {
    ($($arg:tt)*) => {{
        use core::fmt::Write as _;
        let _ = writeln!($crate::platform::console::Writer, $($arg)*);
    }};
}
#[allow(unused_macros)]
macro_rules! print {
    ($($arg:tt)*) => {{
        use core::fmt::Write as _;
        let _ = write!($crate::platform::console::Writer, $($arg)*);
    }};
}

mod board;
mod diag;
mod platform;

#[cfg(not(feature = "bringup"))]
#[allow(dead_code)]
#[path = "../../common/companion.rs"]
mod companion;
#[cfg(not(feature = "bringup"))]
#[allow(dead_code)]
#[path = "../../common/console.rs"]
mod console;
#[cfg(not(feature = "bringup"))]
#[allow(dead_code)]
#[path = "../../common/ui.rs"]
mod ui;
#[cfg(not(feature = "bringup"))]
#[allow(dead_code)]
#[path = "../../common/compat.rs"]
mod compat;
#[cfg(not(feature = "bringup"))]
#[allow(dead_code)]
#[path = "../../common/storage.rs"]
mod storage;
#[cfg(not(feature = "bringup"))]
#[allow(dead_code)]
#[path = "../../common/runtime.rs"]
mod runtime;

#[cfg(feature = "bringup")]
mod bringup;
#[cfg(not(feature = "bringup"))]
mod port;

use embassy_executor::{InterruptExecutor, Spawner};
use embassy_nrf::interrupt::{InterruptExt, Priority};
use embassy_nrf::{bind_interrupts, peripherals, rng, Peri};
use nrf_sdc::mpsl::MultiprotocolServiceLayer;
use nrf_sdc::{self as sdc, mpsl, SoftdeviceController};
use static_cell::StaticCell;
use trouble_host::prelude::{DefaultPacketPool, PacketPool};

use platform::{ble, console as usb, power, storage as flash, time};

#[global_allocator]
static HEAP: embedded_alloc::LlffHeap = embedded_alloc::LlffHeap::empty();
const HEAP_SIZE: usize = 96 * 1024;

bind_interrupts!(struct MpslIrqs {
    EGU0_SWI0 => mpsl::LowPrioInterruptHandler;
    CLOCK_POWER => mpsl::ClockInterruptHandler;
    RADIO => mpsl::HighPrioInterruptHandler;
    TIMER0 => mpsl::HighPrioInterruptHandler;
    RTC0 => mpsl::HighPrioInterruptHandler;
});

static EXECUTOR: InterruptExecutor = InterruptExecutor::new();

#[allow(non_snake_case)]
#[no_mangle]
unsafe extern "C" fn EGU1_SWI1() {
    EXECUTOR.on_interrupt()
}

/// Moves non-`Send` values into the boot task. Sound here: the task runs on
/// the interrupt executor and is the only user of what it receives.
struct AssertSend<T>(T);
unsafe impl<T> Send for AssertSend<T> {}

struct BootArgs {
    mpsl: &'static MultiprotocolServiceLayer<'static>,
    sdc: SoftdeviceController<'static>,
    usbd: Peri<'static, peripherals::USBD>,
    flash: nrf_mpsl::Flash<'static>,
}

/// Starts the async side on the interrupt executor.
#[embassy_executor::task]
async fn boot(args: AssertSend<BootArgs>) {
    let BootArgs { mpsl, sdc, usbd, flash } = args.0;
    // SAFETY: called from a task of an Embassy executor.
    let spawner = unsafe { Spawner::for_current_executor().await };
    diag::stage(11);
    spawner.spawn(mpsl_task(mpsl).expect("mpsl task"));
    spawner.spawn(flash::flash_task(flash).expect("flash task"));
    diag::stage(12);
    usb::start(&spawner, usbd, mpsl);
    diag::stage(13);
    ble::start(&spawner, sdc);
    diag::stage(14);
}

#[embassy_executor::task]
async fn mpsl_task(mpsl: &'static MultiprotocolServiceLayer<'static>) -> ! {
    mpsl.run().await
}

/// What `init` hands to the main loop.
pub struct Hw {
    pub storage: flash::Storage,
    pub radio: platform::radio::Radio,
    /// Hardware entropy for the application RNG (the RNG itself belongs to the SDC).
    pub seed: [u8; 32],
    pub twim: Option<Peri<'static, peripherals::TWISPI0>>,
}

fn init() -> Hw {
    power::sanitize_after_bootloader();
    diag::fresh_if_parked();
    diag::begin();
    diag::stage(1);
    diag::wdt_start(20);
    diag::wdt_irq_enable();
    {
        use core::mem::MaybeUninit;
        static mut HEAP_MEM: [MaybeUninit<u8>; HEAP_SIZE] = [MaybeUninit::uninit(); HEAP_SIZE];
        unsafe { HEAP.init(core::ptr::addr_of_mut!(HEAP_MEM) as usize, HEAP_SIZE) }
    }
    let mut config = embassy_nrf::config::Config::default();
    // Priority 0 belongs to the MPSL.
    config.time_interrupt_priority = Priority::P2;
    config.gpiote_interrupt_priority = Priority::P2;
    config.lfclk_source = if board::LFXO { embassy_nrf::config::LfclkSource::ExternalXtal } else { embassy_nrf::config::LfclkSource::InternalRC };
    let p = embassy_nrf::init(config);
    diag::stage(2);
    let reset_reason = power::reset_reason();

    embassy_nrf::interrupt::EGU1_SWI1.set_priority(Priority::P6);
    let send_spawner = EXECUTOR.start(embassy_nrf::interrupt::EGU1_SWI1);
    diag::stage(3);

    power::enable_rails(board::POWER_ENABLE);

    // Hardware RNG: application seed first, then it belongs to the SDC.
    static RNG: StaticCell<rng::Rng<'static, embassy_nrf::mode::Blocking>> = StaticCell::new();
    let hw_rng = RNG.init(rng::Rng::new_blocking(p.RNG));
    let mut seed = [0u8; 32];
    platform::rng::hw_fill(hw_rng, &mut seed);
    diag::stage(4);

    // MPSL (radio scheduler, clocks, flash timeslots) + SoftDevice Controller.
    let mpsl_p = mpsl::Peripherals::new(p.RTC0, p.TIMER0, p.TEMP, p.PPI_CH19, p.PPI_CH30, p.PPI_CH31);
    let lfclk_cfg = if board::LFXO {
        mpsl::raw::mpsl_clock_lfclk_cfg_t {
            source: mpsl::raw::MPSL_CLOCK_LF_SRC_XTAL as u8,
            rc_ctiv: 0,
            rc_temp_ctiv: 0,
            accuracy_ppm: 50,
            skip_wait_lfclk_started: false,
        }
    } else {
        mpsl::raw::mpsl_clock_lfclk_cfg_t {
            source: mpsl::raw::MPSL_CLOCK_LF_SRC_RC as u8,
            rc_ctiv: mpsl::raw::MPSL_RECOMMENDED_RC_CTIV as u8,
            rc_temp_ctiv: mpsl::raw::MPSL_RECOMMENDED_RC_TEMP_CTIV as u8,
            accuracy_ppm: mpsl::raw::MPSL_DEFAULT_CLOCK_ACCURACY_PPM as u16,
            skip_wait_lfclk_started: mpsl::raw::MPSL_DEFAULT_SKIP_WAIT_LFCLK_STARTED != 0,
        }
    };
    static SESSION_MEM: StaticCell<mpsl::SessionMem<1>> = StaticCell::new();
    static MPSL: StaticCell<MultiprotocolServiceLayer<'static>> = StaticCell::new();
    let mpsl: &'static MultiprotocolServiceLayer<'static> = MPSL.init(mpsl::MultiprotocolServiceLayer::with_timeslots(mpsl_p, MpslIrqs, lfclk_cfg, SESSION_MEM.init(mpsl::SessionMem::new())).expect("mpsl init"));
    diag::stage(5);

    let sdc_p = sdc::Peripherals::new(p.PPI_CH17, p.PPI_CH18, p.PPI_CH20, p.PPI_CH21, p.PPI_CH22, p.PPI_CH23, p.PPI_CH24, p.PPI_CH25, p.PPI_CH26, p.PPI_CH27, p.PPI_CH28, p.PPI_CH29);
    static SDC_MEM: StaticCell<sdc::Mem<4096>> = StaticCell::new();
    let sdc = sdc::Builder::new()
        .and_then(|b| b.support_adv().support_peripheral().peripheral_count(1))
        .and_then(|b| b.buffer_cfg(DefaultPacketPool::MTU as u16, DefaultPacketPool::MTU as u16, 3, 3))
        .and_then(|b| b.build(sdc_p, hw_rng, mpsl, SDC_MEM.init(sdc::Mem::new())))
        .expect("sdc init");
    diag::stage(6);

    // Flash through MPSL timeslots (safe while BLE is active).
    let mpsl_flash = nrf_mpsl::Flash::take(mpsl, p.NVMC);
    let storage = flash::storage(flash::RegionFlash::new());

    diag::stage(7);
    send_spawner.spawn(boot(AssertSend(BootArgs { mpsl, sdc, usbd: p.USBD, flash: mpsl_flash })).expect("boot task"));
    diag::stage(8);

    // Give a terminal a moment to open the port so the boot log is seen.
    let t_before = time::now_ms();
    for _ in 0..250 {
        if usb::connected() {
            break;
        }
        diag::wdt_feed();
        cortex_m::asm::delay(640_000); // ~10 ms at 64 MHz, no RTC needed
    }
    if time::now_ms() == t_before {
        diag::stage(95); // RTC1 / embassy-time not running
    }
    diag::stage(96);
    time::delay_ms(100);
    println!("EveryMesh nRF52840 on {} ({:?}, app at 0x{:05X}), reset reason 0x{:08X}", board::NAME, board::SOFTDEVICE, board::APP_BASE, reset_reason);
    println!("board notes: {}", board::UNCERTAIN);

    diag::stage(9);
    let mut radio = platform::radio::new(p.SPI2, board::RADIO, board::SX126X);
    match radio.init() {
        Ok(()) => println!("sx1262: init ok"),
        Err(e) => println!("sx1262: init failed {:?}", e),
    }
    diag::stage(10);
    Hw { storage, radio, seed, twim: Some(p.TWISPI0) }
}

#[cortex_m_rt::entry]
fn main() -> ! {
    let hw = init();
    #[cfg(feature = "bringup")]
    bringup::run(hw);
    #[cfg(not(feature = "bringup"))]
    port::run(hw);
}

#[panic_handler]
fn panic(info: &core::panic::PanicInfo) -> ! {
    // Print (the USB task preempts us and drains it), then restart.
    println!("PANIC: {}", info);
    {
        struct W { b: [u8; 224], n: usize }
        impl core::fmt::Write for W {
            fn write_str(&mut self, s: &str) -> core::fmt::Result {
                for &c in s.as_bytes() { if self.n < self.b.len() { self.b[self.n] = c; self.n += 1; } }
                Ok(())
            }
        }
        let mut w = W { b: [0; 224], n: 0 };
        let _ = core::fmt::write(&mut w, format_args!("PANIC: {}", info));
        diag::text(&w.b[..w.n]);
    }
    let t0 = time::now_ms();
    while time::now_ms().wrapping_sub(t0) < 500 {}
    power::reset()
}

#[cortex_m_rt::exception]
unsafe fn HardFault(ef: &cortex_m_rt::ExceptionFrame) -> ! {
    let mut b = [0u8; 40];
    let pc = ef.pc();
    let lr = ef.lr();
    let hex = b"0123456789ABCDEF";
    b[..9].copy_from_slice(b"HARDFAULT");
    for (k, v) in [(10usize, pc), (20, lr)] {
        b[k - 1] = b' ';
        for i in 0..8 { b[k + i] = hex[((v >> (28 - 4 * i)) & 0xF) as usize]; }
    }
    diag::text(&b[..28]);
    power::reset()
}
