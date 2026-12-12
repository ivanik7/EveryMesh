//! nRF52840 platform layer: independent modules the generic runtime
//! (examples/common/runtime.rs) plugs into. See docs/NRF52.md.

#![allow(dead_code)]

pub mod battery;
pub mod ble;
pub mod button;
pub mod console;
pub mod power;
pub mod radio;
pub mod rng;
pub mod storage;
pub mod time;
