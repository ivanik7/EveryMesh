//! Power: peripheral rails, System OFF with wake on the button, reset,
//! reboot into the UF2 bootloader.

use embassy_nrf::gpio::{Level, Output, OutputDrive};
use embassy_nrf::pac;
use embassy_nrf::pac::gpio::vals;

use crate::board::ButtonPin;

/// Drive the board's power-enable pins (radio / 3V3 / VEXT) to their on
/// level and keep them so (the pins are leaked on purpose). Call before
/// touching the radio; waits 10 ms for the rails.
pub fn enable_rails(pins: &[(u8, bool)]) {
    for &(n, on_high) in pins {
        let o = Output::new(unsafe { crate::board::pin(n) }, if on_high { Level::High } else { Level::Low }, OutputDrive::Standard);
        core::mem::forget(o);
    }
    if !pins.is_empty() {
        crate::platform::time::delay_ms(10);
    }
}

/// Drop the rails (System OFF keeps GPIO levels, so switch them off first).
pub fn disable_rails(pins: &[(u8, bool)]) {
    for &(n, on_high) in pins {
        let port = if n >= 32 { pac::P1 } else { pac::P0 };
        let bit = n % 32;
        if on_high {
            port.outclr().write(|w| w.0 = 1 << bit);
        } else {
            port.outset().write(|w| w.0 = 1 << bit);
        }
    }
}

/// System OFF (~2 uA); a press of `button` wakes the chip with a reset (the
/// bootloader then starts the application again). Put the SX1262 to sleep
/// (`radio.sleep_cold()`) and call [`disable_rails`] first.
pub fn system_off(button: Option<ButtonPin>) -> ! {
    if let Some(b) = button {
        let port = if b.pin >= 32 { pac::P1 } else { pac::P0 };
        let n = (b.pin % 32) as usize;
        port.pin_cnf(n).write(|w| {
            w.set_dir(vals::Dir::Input);
            w.set_input(vals::Input::Connect);
            w.set_pull(match (b.internal_pull, b.active_low) {
                (false, _) => vals::Pull::Disabled,
                (true, true) => vals::Pull::Pullup,
                (true, false) => vals::Pull::Pulldown,
            });
            w.set_sense(if b.active_low { vals::Sense::Low } else { vals::Sense::High });
        });
        // Do not go off while the button is still held: it would wake at once.
        while (port.in_().read().0 >> n & 1 == 0) == b.active_low {}
        crate::platform::time::delay_ms(50);
    }
    cortex_m::interrupt::disable();
    // Clear a pending DETECT so the wake-up is a fresh edge.
    pac::P0.latch().write(|w| w.0 = 0xFFFF_FFFF);
    pac::P1.latch().write(|w| w.0 = 0xFFFF_FFFF);
    pac::POWER.systemoff().write(|w| w.set_systemoff(true));
    loop {
        cortex_m::asm::wfe();
    }
}

/// Software reset.
pub fn reset() -> ! {
    cortex_m::peripheral::SCB::sys_reset()
}

/// Reboot into the Adafruit bootloader's UF2 mass-storage mode
/// (GPREGRET = 0x57, DFU_MAGIC_UF2_RESET), for drag-and-drop updates.
pub fn reboot_to_uf2() -> ! {
    pac::POWER.gpregret().write(|w| w.set_gpregret(0x57));
    reset()
}

/// RESETREAS (cleared after reading). Bit 16 = woken from System OFF by GPIO.
pub fn reset_reason() -> u32 {
    let r = pac::POWER.resetreas().read().0;
    pac::POWER.resetreas().write(|w| w.0 = r);
    r
}

/// Undo what the UF2 bootloader leaves behind when it ran USB (DFU drive,
/// or USB-connected boot): POWER USB-event interrupts and CLOCK interrupts
/// still enabled, clocks running, USBD enabled, NVIC lines enabled/pending.
/// The MPSL's CLOCK_POWER handler does not clear POWER USB events, so a
/// pending USBDETECTED/USBPWRRDY re-fires it forever and starves everything
/// below priority 4 (seen on hardware: boots after the UF2 drive hung).
/// Call first thing in main, before `embassy_nrf::init` and the MPSL.
pub fn sanitize_after_bootloader() {
    use cortex_m::peripheral::NVIC;
    unsafe {
        let nvic = &*NVIC::PTR;
        for i in 0..2 {
            nvic.icer[i].write(0xFFFF_FFFF);
            nvic.icpr[i].write(0xFFFF_FFFF);
        }
    }
    // POWER: no interrupts, clear the USB and power-fail events.
    pac::POWER.intenclr().write(|w| w.0 = 0xFFFF_FFFF);
    pac::POWER.events_usbdetected().write_value(0);
    pac::POWER.events_usbremoved().write_value(0);
    pac::POWER.events_usbpwrrdy().write_value(0);
    pac::POWER.events_pofwarn().write_value(0);
    pac::POWER.events_sleepenter().write_value(0);
    pac::POWER.events_sleepexit().write_value(0);
    // USBD off (embassy-usb enables it again).
    pac::USBD.enable().write(|w| w.0 = 0);
    // CLOCK: no interrupts, clocks stopped, events cleared.
    let c = pac::CLOCK;
    c.intenclr().write(|w| w.0 = 0xFFFF_FFFF);
    c.tasks_hfclkstop().write_value(1);
    c.tasks_lfclkstop().write_value(1);
    let mut n = 0u32;
    while c.lfclkstat().read().0 & (1 << 16) != 0 && n < 1_000_000 {
        n += 1;
    }
    c.events_hfclkstarted().write_value(0);
    c.events_lfclkstarted().write_value(0);
    c.events_done().write_value(0);
    c.events_ctto().write_value(0);
    cortex_m::asm::dsb();
    cortex_m::asm::isb();
}
