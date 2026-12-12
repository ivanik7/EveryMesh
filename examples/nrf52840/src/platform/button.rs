//! User button and status LED.

use embassy_nrf::gpio::{Input, Level, Output, OutputDrive, Pull};

use crate::board::{ButtonPin, LedPin};

pub struct Button {
    pin: Input<'static>,
    active_low: bool,
}

impl Button {
    pub fn new(b: ButtonPin) -> Self {
        let pull = match (b.internal_pull, b.active_low) {
            (false, _) => Pull::None,
            (true, true) => Pull::Up,
            (true, false) => Pull::Down,
        };
        Self { pin: Input::new(unsafe { crate::board::pin(b.pin) }, pull), active_low: b.active_low }
    }

    /// Currently pressed (raw level, no debounce: the UI layer debounces).
    pub fn is_pressed(&self) -> bool {
        self.pin.is_low() == self.active_low
    }
}

pub struct Led {
    pin: Output<'static>,
    on_high: bool,
}

impl Led {
    /// Starts off.
    pub fn new(l: LedPin) -> Self {
        let off = if l.on_high { Level::Low } else { Level::High };
        Self { pin: Output::new(unsafe { crate::board::pin(l.pin) }, off, OutputDrive::Standard), on_high: l.on_high }
    }

    pub fn set(&mut self, on: bool) {
        self.pin.set_level(if on == self.on_high { Level::High } else { Level::Low });
    }
}
