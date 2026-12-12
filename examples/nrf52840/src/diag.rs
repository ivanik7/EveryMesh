//! Boot diagnostics without a debugger.
//!
//! During a boot, progress markers and a panic/fault text go to a small log
//! in RAM (survives a soft reset). At the start of the next boot, before the
//! MPSL owns the flash, that log is appended to the last application flash
//! page (0xE9000, exported by the UF2 bootloader in CURRENT.UF2). After
//! `MAX_BOOTS` logged boots the firmware parks itself in the UF2 drive so the
//! log can be read and a new image dropped (feature `diag-park` only;
//! normal builds keep a rotating log and never park).
use embassy_nrf::pac;

pub const PAGE: u32 = 0xE_9000;
const PAGE_END: u32 = PAGE + 0x1000;
const MAX_BOOTS: u32 = 4;

const RAM_LOG: *mut u32 = 0x2003_0000 as *mut u32;
const MAGIC: u32 = 0xD1A6_0001;
const N_WORDS: usize = 48;
const TEXT_BYTES: usize = 160;
// RAM layout (u32): [0] magic, [1] resetreas, [2] n, [3..3+N_WORDS] stage words, then text bytes.
const TEXT_OFF: usize = 3 + N_WORDS;

fn wait_ready() {
    while !pac::NVMC.ready().read().ready() {}
}

fn flash_write(addr: u32, words: &[u32]) {
    pac::NVMC.config().write(|w| w.set_wen(pac::nvmc::vals::Wen::Wen));
    wait_ready();
    for (i, w) in words.iter().enumerate() {
        unsafe { core::ptr::write_volatile((addr + 4 * i as u32) as *mut u32, *w) };
        wait_ready();
    }
    pac::NVMC.config().write(|w| w.set_wen(pac::nvmc::vals::Wen::Ren));
    wait_ready();
}

fn erase() {
    pac::NVMC.config().write(|w| w.set_wen(pac::nvmc::vals::Wen::Een));
    wait_ready();
    pac::NVMC.erasepage().write_value(PAGE);
    wait_ready();
    pac::NVMC.config().write(|w| w.set_wen(pac::nvmc::vals::Wen::Ren));
    wait_ready();
}

fn rd(i: usize) -> u32 {
    unsafe { core::ptr::read_volatile(RAM_LOG.add(i)) }
}
fn wr(i: usize, v: u32) {
    unsafe { core::ptr::write_volatile(RAM_LOG.add(i), v) }
}

/// First free word in the flash log.
fn flash_free() -> u32 {
    let mut a = PAGE;
    while a < PAGE_END && unsafe { core::ptr::read_volatile(a as *const u32) } != 0xFFFF_FFFF {
        a += 4;
    }
    a
}

fn count_boots() -> u32 {
    let mut n = 0;
    let mut a = PAGE;
    while a < PAGE_END {
        let w = unsafe { core::ptr::read_volatile(a as *const u32) };
        if w == 0xFFFF_FFFF {
            break;
        }
        if w >> 24 == 0xB0 {
            n += 1;
        }
        a += 4;
    }
    n
}

/// Call first thing in main: persist the previous boot's RAM log, start a
/// new one. Returns normally unless the log is full (then UF2 drive).
pub fn begin() {
    let resetreas = pac::POWER.resetreas().read().0;
    let mut out = [0xFFFF_FFFFu32; 4 + N_WORDS + TEXT_BYTES / 4];
    let mut n = 0;
    if rd(0) == MAGIC {
        out[n] = 0xB000_0000 | (rd(1) & 0x00FF_FFFF);
        n += 1;
        let k = (rd(2) as usize).min(N_WORDS);
        for i in 0..k {
            out[n] = rd(3 + i);
            n += 1;
        }
        let text = unsafe { core::slice::from_raw_parts(RAM_LOG.add(TEXT_OFF) as *const u8, TEXT_BYTES) };
        let len = text.iter().position(|&c| c == 0).unwrap_or(TEXT_BYTES);
        if len > 0 {
            out[n] = 0xCC00_0000 | len as u32;
            n += 1;
            for c in text[..len].chunks(4) {
                let mut b = [0u8; 4];
                b[..c.len()].copy_from_slice(c);
                out[n] = u32::from_le_bytes(b);
                n += 1;
            }
        }
    }
    if n > 0 {
        let mut at = flash_free();
        if at + 4 * n as u32 > PAGE_END {
            erase();
            at = PAGE;
        }
        flash_write(at, &out[..n]);
    }
    // New RAM log for this boot.
    wr(0, MAGIC);
    wr(1, resetreas);
    wr(2, 0);
    for i in 0..TEXT_BYTES / 4 {
        wr(TEXT_OFF + i, 0);
    }
    // Debug builds only (feature diag-park): park in the UF2 drive after
    // MAX_BOOTS logged (non power-on) boots, so a crash loop can be read out.
    if cfg!(feature = "diag-park") && count_boots() >= MAX_BOOTS {
        // Park in the UF2 drive with the log readable; a fresh page next time.
        wr(0, 0);
        erase_after_park();
        crate::platform::power::reboot_to_uf2();
    }
}

/// The log is kept for reading; it is cleared by the next `begin` that
/// finds MAX_BOOTS already logged... so mark it: write a 0xEE word.
fn erase_after_park() {
    let at = flash_free();
    if at < PAGE_END {
        flash_write(at, &[0xEE00_0000]);
    }
}

/// After a park marker the next boot starts a fresh page.
pub fn fresh_if_parked() {
    let mut a = PAGE;
    while a < PAGE_END {
        let w = unsafe { core::ptr::read_volatile(a as *const u32) };
        if w == 0xFFFF_FFFF {
            return;
        }
        if w == 0xEE00_0000 {
            erase();
            return;
        }
        a += 4;
    }
}

pub fn stage(s: u32) {
    if rd(0) != MAGIC {
        return;
    }
    let n = rd(2) as usize;
    if n < N_WORDS {
        wr(3 + n, 0x5A00_0000 | (s & 0xFFFF));
        wr(2, n as u32 + 1);
    }
}

pub fn text(s: &[u8]) {
    if rd(0) != MAGIC {
        return;
    }
    let base = unsafe { RAM_LOG.add(TEXT_OFF) as *mut u8 };
    let n = s.len().min(TEXT_BYTES - 1);
    for (i, &c) in s[..n].iter().enumerate() {
        unsafe { core::ptr::write_volatile(base.add(i), if c == 0 { b'?' } else { c }) };
    }
}

/// Hardware watchdog (diagnostics): a hang resets the chip so the next boot
/// persists this boot's RAM log. Fed from the main thread only.
pub fn wdt_start(secs: u32) {
    let w = pac::WDT;
    if w.runstatus().read().0 & 1 != 0 {
        return; // already running (left by a previous firmware): keep feeding it
    }
    // SLEEP = run (bit 0), HALT = pause (bit 3 clear).
    w.config().write(|c| c.0 = 1);
    w.crv().write_value(secs * 32768);
    w.rren().write(|r| r.set_rr(0, true));
    w.tasks_start().write_value(1);
}

pub fn wdt_feed() {
    pac::WDT.rr(0).write_value(pac::wdt::regs::Rr(0x6E52_4635));
}

/// A raw 32-bit value with a tag (two log words: 0x77TT_hhhh, 0x78TT_llll).
pub fn raw(tag: u8, v: u32) {
    if rd(0) != MAGIC {
        return;
    }
    let n = rd(2) as usize;
    if n + 1 < N_WORDS {
        wr(3 + n, 0x7700_0000 | (tag as u32) << 16 | (v >> 16));
        wr(4 + n, 0x7800_0000 | (tag as u32) << 16 | (v & 0xFFFF));
        wr(2, n as u32 + 2);
    }
}

/// WDT timeout interrupt (2 LFCLK cycles before the reset): record what the
/// CPU was busy with.
pub fn wdt_irq_enable() {
    pac::WDT.intenset().write(|w| w.0 = 1);
    unsafe {
        let mut nvic = cortex_m::Peripherals::steal().NVIC;
        nvic.set_priority(embassy_nrf::pac::Interrupt::WDT, 1 << 5);
        cortex_m::peripheral::NVIC::unmask(embassy_nrf::pac::Interrupt::WDT);
    }
}

#[no_mangle]
#[unsafe(naked)]
unsafe extern "C" fn WDT() {
    // r0 = the stacked exception frame (MSP: no PSP in this firmware).
    core::arch::naked_asm!("mrs r0, msp", "b {h}", h = sym wdt_capture);
}

unsafe extern "C" fn wdt_capture(frame: *const u32) -> ! {
    raw(7, core::ptr::read_volatile(frame.add(6))); // PC of the interrupted code
    raw(8, core::ptr::read_volatile(frame.add(5))); // its LR
    let ipsr: u32;
    core::arch::asm!("mrs {}, BASEPRI", out(reg) ipsr);
    raw(9, ipsr);
    let nvic = &*cortex_m::peripheral::NVIC::PTR;
    raw(10, nvic.iser[0].read());
    raw(1, nvic.iabr[0].read());
    raw(2, nvic.iabr[1].read());
    raw(3, pac::CLOCK.lfclkstat().read().0);
    raw(4, pac::RTC1.counter().read().0);
    raw(5, (*cortex_m::peripheral::SCB::PTR).icsr.read());
    raw(6, nvic.ispr[0].read());
    loop {}
}
