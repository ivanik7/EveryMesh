//! Battery voltage on the SAADC (blocking, register level: one conversion
//! takes ~50 us, no interrupt needed).
//!
//! Gain 1/6 with the internal 0.6 V reference = 3.6 V full scale, 12 bit,
//! 40 us acquisition (the dividers are 100 k .. 1 M), 8x oversampling.
//! Battery mV = pin mV * the board's `ADC_MULTIPLIER` (Meshtastic computes
//! the same with its 3.0 V AREF; the scale does not depend on the gain).

use embassy_nrf::gpio::{Level, Output, OutputDrive};
use embassy_nrf::pac;
use embassy_nrf::pac::saadc::vals;

use crate::board::BatterySense;

pub struct Battery {
    sense: BatterySense,
    enable: Option<(Output<'static>, bool)>,
}

impl Battery {
    /// Takes the divider enable pin (if any) of `sense`.
    pub fn new(sense: BatterySense) -> Self {
        let enable = sense.enable.map(|(pin, on_high)| {
            // Divider off between readings.
            let idle = if on_high { Level::Low } else { Level::High };
            (Output::new(unsafe { crate::board::pin(pin) }, idle, OutputDrive::Standard), on_high)
        });
        Self { sense, enable }
    }

    /// One reading in millivolts (0 when the ADC returns nonsense).
    pub fn read_mv(&mut self) -> u16 {
        if let Some((pin, on_high)) = self.enable.as_mut() {
            pin.set_level(if *on_high { Level::High } else { Level::Low });
            crate::platform::time::delay_ms(2);
        }
        let raw = sample(self.sense.ain);
        if let Some((pin, on_high)) = self.enable.as_mut() {
            pin.set_level(if *on_high { Level::Low } else { Level::High });
        }
        let pin_mv = raw.max(0) as f32 * 3600.0 / 4096.0;
        (pin_mv * self.sense.multiplier) as u16
    }
}

/// Single-ended 12-bit sample of AIN`ain` (0..=7).
pub fn sample(ain: u8) -> i16 {
    let r = pac::SAADC;
    let mut buf = [0i16; 1];
    r.enable().write(|w| w.set_enable(true));
    r.resolution().write(|w| w.set_val(vals::Val::_12bit));
    r.oversample().write(|w| w.set_oversample(vals::Oversample::Over8x));
    r.ch(0).pselp().write(|w| w.set_pselp(vals::Psel::from_bits(ain.min(7) + 1)));
    r.ch(0).pseln().write(|w| w.set_pseln(vals::Psel::Nc));
    r.ch(0).config().write(|w| {
        w.set_gain(vals::Gain::Gain16);
        w.set_refsel(vals::Refsel::Internal);
        w.set_tacq(vals::Tacq::_40us);
        w.set_mode(vals::ConfigMode::Se);
        w.set_resp(vals::Resp::Bypass);
        w.set_resn(vals::Resn::Bypass);
        w.set_burst(true);
    });
    for c in 1..8 {
        r.ch(c).pselp().write(|w| w.set_pselp(vals::Psel::Nc));
    }
    r.result().ptr().write_value(buf.as_mut_ptr() as u32);
    r.result().maxcnt().write(|w| w.set_maxcnt(1));
    r.events_started().write_value(0);
    r.events_end().write_value(0);
    r.events_stopped().write_value(0);
    r.tasks_start().write_value(1);
    while r.events_started().read() == 0 {}
    r.tasks_sample().write_value(1);
    while r.events_end().read() == 0 {}
    r.tasks_stop().write_value(1);
    while r.events_stopped().read() == 0 {}
    r.enable().write(|w| w.set_enable(false));
    core::sync::atomic::compiler_fence(core::sync::atomic::Ordering::SeqCst);
    unsafe { core::ptr::read_volatile(buf.as_ptr()) }
}
