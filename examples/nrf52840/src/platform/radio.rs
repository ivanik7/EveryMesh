//! SX1262 bus for the generic driver: embassy-nrf SPIM in blocking mode,
//! plus RXEN/TXEN RF-switch control for boards that wire them.
//!
//! The generic driver (crates/everymesh-radio-sx126x) only knows DIO2 as RF
//! switch. Boards with an RXEN line (XIAO kit, Wio Tracker L1, Pro Micro DIY
//! with E22 modules) need it high while receiving and low while transmitting
//! (RadioLib `setRfSwitchPins(rxen, txen)`), so [`RfSwitchSpi`] watches the
//! opcodes going to the chip: SetTx -> TX path, SetRx / SetCad / SetFs ->
//! RX path, SetSleep -> both off. Nothing in the driver or the runtime
//! needs to know.

use embassy_nrf::gpio::{Input, Level, Output, OutputDrive, Pull};
use embassy_nrf::spim::{self, Spim};
use embassy_nrf::{bind_interrupts, peripherals, Peri};
use embedded_hal::spi::{ErrorType, Operation, SpiDevice};
use embedded_hal_bus::spi::{ExclusiveDevice, NoDelay};
use everymesh_radio_sx126x::{op, Sx126x};

use crate::board::RadioPins;

bind_interrupts!(struct Irqs {
    SPI2 => spim::InterruptHandler<peripherals::SPI2>;
});

/// NSS is driven by the SX126x driver itself (it must wait for BUSY between
/// asserting NSS and clocking), so the SPI device gets no chip select.
pub struct NoCs;

impl embedded_hal::digital::ErrorType for NoCs {
    type Error = core::convert::Infallible;
}

impl embedded_hal::digital::OutputPin for NoCs {
    fn set_low(&mut self) -> Result<(), Self::Error> {
        Ok(())
    }
    fn set_high(&mut self) -> Result<(), Self::Error> {
        Ok(())
    }
}

/// SPI device that switches the RF path from the opcodes it carries.
pub struct RfSwitchSpi<S> {
    spi: S,
    rxen: Option<Output<'static>>,
    txen: Option<Output<'static>>,
}

impl<S> RfSwitchSpi<S> {
    pub fn new(spi: S, rxen: Option<u8>, txen: Option<u8>) -> Self {
        let out = |n: u8| Output::new(unsafe { crate::board::pin(n) }, Level::Low, OutputDrive::Standard);
        Self { spi, rxen: rxen.map(out), txen: txen.map(out) }
    }

    fn switch(&mut self, opcode: u8) {
        let (rx, tx) = match opcode {
            op::SET_TX => (false, true),
            op::SET_RX | op::SET_CAD | op::SET_FS => (true, false),
            op::SET_SLEEP => (false, false),
            _ => return,
        };
        if let Some(p) = self.rxen.as_mut() {
            p.set_level(if rx { Level::High } else { Level::Low });
        }
        if let Some(p) = self.txen.as_mut() {
            p.set_level(if tx { Level::High } else { Level::Low });
        }
    }
}

impl<S: SpiDevice> ErrorType for RfSwitchSpi<S> {
    type Error = S::Error;
}

impl<S: SpiDevice> SpiDevice for RfSwitchSpi<S> {
    fn transaction(&mut self, operations: &mut [Operation<'_, u8>]) -> Result<(), Self::Error> {
        if self.rxen.is_some() || self.txen.is_some() {
            let first = operations.iter().find_map(|o| match o {
                Operation::Write(w) => w.first().copied(),
                Operation::Transfer(_, w) => w.first().copied(),
                _ => None,
            });
            if let Some(opcode) = first {
                self.switch(opcode);
            }
        }
        self.spi.transaction(operations)
    }
}

pub type RadioSpi = RfSwitchSpi<ExclusiveDevice<Spim<'static>, NoCs, NoDelay>>;
pub type Radio = Sx126x<RadioSpi, Output<'static>, Output<'static>, Input<'static>, Input<'static>, crate::platform::time::Delay>;

/// Build the (not yet initialised) driver for the board's wiring on SPIM2 at 8 MHz.
pub fn new(spi: Peri<'static, peripherals::SPI2>, pins: RadioPins, board: everymesh_radio_sx126x::BoardConfig) -> Radio {
    // Never priority 0: reserved for the MPSL (radio timing).
    use embassy_nrf::interrupt::InterruptExt;
    embassy_nrf::interrupt::SPI2.set_priority(embassy_nrf::interrupt::Priority::P3);
    let mut cfg = spim::Config::default();
    cfg.frequency = spim::Frequency::M8;
    cfg.mode = spim::MODE_0;
    let (sck, miso, mosi) = unsafe { (crate::board::pin(pins.sck), crate::board::pin(pins.miso), crate::board::pin(pins.mosi)) };
    let bus = Spim::new(spi, Irqs, sck, miso, mosi, cfg);
    let dev = ExclusiveDevice::new_no_delay(bus, NoCs).unwrap_or_else(|e: core::convert::Infallible| match e {});
    let spi = RfSwitchSpi::new(dev, pins.rxen, pins.txen);
    let nss = Output::new(unsafe { crate::board::pin(pins.nss) }, Level::High, OutputDrive::Standard);
    let rst = Output::new(unsafe { crate::board::pin(pins.reset) }, Level::High, OutputDrive::Standard);
    let busy = Input::new(unsafe { crate::board::pin(pins.busy) }, Pull::None);
    let dio1 = Input::new(unsafe { crate::board::pin(pins.dio1) }, Pull::Down);
    Sx126x::new(spi, nss, rst, busy, dio1, embassy_time::Delay, board)
}
