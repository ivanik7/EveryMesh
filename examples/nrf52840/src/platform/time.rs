//! Monotonic time and blocking delays (embassy-time on RTC1; RTC0 belongs to
//! the MPSL).

/// Milliseconds since boot.
pub fn now_ms() -> u64 {
    embassy_time::Instant::now().as_millis()
}

/// Blocking delay usable by the SX126x driver (`embedded_hal::delay::DelayNs`).
pub type Delay = embassy_time::Delay;

/// Busy-wait `ms` milliseconds (the BLE and USB tasks keep running: they
/// live on the interrupt executor).
pub fn delay_ms(ms: u32) {
    embassy_time::block_for(embassy_time::Duration::from_millis(ms as u64));
}
