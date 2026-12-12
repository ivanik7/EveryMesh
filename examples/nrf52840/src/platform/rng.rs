//! Random numbers.
//!
//! The RNG peripheral is handed to the SoftDevice Controller (it needs it for
//! the whole run), so the application gets a ChaCha20 generator seeded once
//! from 32 hardware-random bytes at boot.

use rand_chacha::rand_core::SeedableRng;

/// Application RNG: `rand_core` 0.6 `RngCore + CryptoRng`, as the
/// EveryMesh crates expect.
pub type Rng = rand_chacha::ChaCha20Rng;

/// Fill `out` from the hardware RNG (bias correction on).
pub fn hw_fill(hw: &mut embassy_nrf::rng::Rng<'_, embassy_nrf::mode::Blocking>, out: &mut [u8]) {
    hw.blocking_fill_bytes(out);
}

/// A ChaCha20 RNG seeded from the hardware RNG.
pub fn from_hw(hw: &mut embassy_nrf::rng::Rng<'_, embassy_nrf::mode::Blocking>) -> Rng {
    let mut seed = [0u8; 32];
    hw.blocking_fill_bytes(&mut seed);
    Rng::from_seed(seed)
}
