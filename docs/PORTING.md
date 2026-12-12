# Porting the firmware to another board

The node logic (Meshtastic + MeshCore on one SX126x, scan / time-sharing,
repeater, transmit queue and duty cycle, companion app protocol, serial
console, OLED UI, persisted settings) lives in `examples/common/` and does
not depend on any `esp_*` crate. A board supplies the hardware behind a
small `Platform` trait and calls `Runtime::poll` from its main loop.

The reference port is `examples/esp32-sx1262/src/main.rs` (Heltec WiFi
LoRa 32 V3, ESP32-S3): it only initialises the hardware, implements
`Platform` and `CompanionLink`, and loops.

## Files

| File | What |
|---|---|
| `examples/common/runtime.rs` | `Runtime` (all main-loop state, `new` = boot, `poll` = one loop iteration), the `Platform` / `CompanionLink` traits, `WifiCtx`, `NoLink` |
| `examples/common/storage.rs` | Persisted records, generic over `embedded_storage`; `StorageMap` (addresses from the platform) |
| `examples/common/compat.rs` | Meshtastic / MeshCore protocol layer (decode, encode, relay, announcements) |
| `examples/common/companion.rs` | Companion app protocol (requests, events, framing) |
| `examples/common/console.rs` | Shared console commands (`help` and the EveryMesh node commands) |
| `examples/common/ui.rs` (+ `font.rs`, `logo.rs`) | SSD1306 driver (`Ssd1306<I: embedded_hal::i2c::I2c>`), screens, button |
| `examples/common/wifi.rs`, `http_api.rs` | Wi-Fi station + HTTP API: **ESP only** (esp-wifi, smoltcp); not used by the runtime directly |

Include them with `#[path]` like the ESP binary does (`companion`,
`console`, `ui`, `compat`, `storage`, `runtime`; `wifi` and `http_api` only
with Wi-Fi). Crates the shared code needs: `everymesh-core`
(`default-features = false`), `everymesh-protocols` (features `meshcore`,
`meshtastic`), `everymesh-companion`, `everymesh-radio-sx126x`,
`embedded-hal` 1.0, `embedded-storage` 0.3, `heapless` 0.8, `log`,
`rand_core` 0.6, `sha2` 0.10 (no default features), plus a global allocator.

## Console output: `println!`

Common code prints with an unqualified `println!`. Every binary defines it
(and `print!`) **before** its `mod` items, so the macro is in scope in the
included modules:

```rust
macro_rules! println {
    ($($arg:tt)*) => { esp_println::println!($($arg)*) };
}
#[allow(unused_macros)]
macro_rules! print {
    ($($arg:tt)*) => { esp_println::print!($($arg)*) };
}
```

On nRF52840 map it to RTT (`rtt_target::rprintln!`), a USB CDC writer, or
`defmt` behind a formatting shim. `log::` calls go to whatever logger the
binary installs (optional).

## The platform boundary

```rust
pub enum LinkEvent { Ok, Disconnected, Error }

pub trait CompanionLink {
    /// Append the bytes the app wrote since the last call to `buf`; returns how many.
    fn take_rx(&mut self, buf: &mut Vec<u8>) -> usize;
    /// A client is connected and subscribed to notifications.
    fn connected(&mut self) -> bool;
    /// Largest chunk per `poll` (default 20: BLE default ATT MTU).
    fn max_notify(&self) -> usize { 20 }
    /// One link pass per runtime iteration: send `chunk` as one
    /// notification (if any) and service the connection.
    fn poll(&mut self, chunk: Option<&[u8]>) -> LinkEvent;
}

pub struct NoLink; // CompanionLink that never connects

pub struct WifiCtx<'a> {
    pub companion: &'a mut companion::Companion,
    pub node: &'a mut Node,
    pub model: &'a ui::UiModel,
    pub stats: &'a RadioStats,
    pub uptime_s: u64,
    pub actions: &'a mut Vec<companion::CompanionAction>,
    pub sends: &'a mut Vec<companion::ForeignSend>,
}

pub trait Platform {
    type Storage: embedded_storage::Storage<Error: core::fmt::Debug>;
    type Link: CompanionLink;

    fn now_ms(&self) -> u64;
    fn delay_ms(&mut self, ms: u32);
    fn fill_random(&mut self, buf: &mut [u8]);
    fn storage(&mut self) -> &mut Self::Storage;
    fn link(&mut self) -> &mut Self::Link;

    fn console_read(&mut self, buf: &mut [u8]) -> usize;
    fn console_write(&mut self, s: &str);

    fn button_pressed(&mut self) -> bool;
    fn battery_sample_mv(&mut self) -> Option<f32> { None }
    fn set_led(&mut self, _on: bool) {}
    fn set_vext(&mut self, _on: bool) {}
    fn power_off(&mut self) -> !;
    fn reboot(&mut self);

    fn wifi_poll(&mut self, _now: u64, _ctx: WifiCtx<'_>) {}
    fn wifi_console(&mut self, _arg: &str) { println!("wifi: not available"); }
}

impl<SPI, NSS, RST, BUSY, DIO1, D, I> Runtime<SPI, NSS, RST, BUSY, DIO1, D, I>
where SPI: SpiDevice, NSS: OutputPin, RST: OutputPin, BUSY: InputPin, DIO1: InputPin, D: DelayNs, I: I2c
{
    pub fn new<P: Platform>(p: &mut P, map: StorageMap, radio: Sx126x<SPI, NSS, RST, BUSY, DIO1, D>, oled: ui::Ssd1306<I>) -> Self;
    pub fn adv_name(&self) -> String;          // "<ADV_NAME_PREFIX><short id>"
    pub fn poll<P: Platform>(&mut self, p: &mut P);
}
```

Notes per item:

- **Time** — `now_ms` is monotonic milliseconds since boot (all timers,
  duty cycle and scan timings use it).
- **Delays** — `delay_ms` is a busy wait. The runtime uses short ones
  inside `poll` (listen-before-talk backoff 5..30 ms, probe mode 2: 16 ms,
  an idle nap of 5 ms when nothing is due and not scanning, diagnostics
  commands) and 1.5 s at power-off. The SX126x driver also waits for
  BUSY / TX done with its own `DelayNs`.
- **RNG** — `fill_random` is used at boot only: the identity seed on the
  very first boot and the seed of the software RNG used for everything else.
- **Storage** — byte-addressed, **read-modify-write** storage: several
  records share one 4 KiB sector, so a write must preserve the rest of its
  sector (esp-storage's `FlashStorage` does; on a NOR flash driver wrap it in
  `embedded_storage::nor_flash::RmwNorFlashStorage`). Addresses come from
  `StorageMap` (below).
- **Companion link** — a byte stream; the companion framer splits frames.
  Every `poll` iteration calls `take_rx`, then (if bytes are queued for the
  app) `connected` and one `poll(Some(chunk))` of at most `max_notify()`
  bytes, else `poll(None)`. `connected() == false` discards the queued
  bytes (nobody to deliver to). Return `Disconnected` once when the client
  goes away (the runtime drops its queue and returns from `poll`
  immediately). On SET_SETTINGS the runtime flushes the reply for up to
  1.5 s by calling `poll` in a loop, then `reboot()`. The ESP port keeps the
  bleps GATT server in `main.rs` (`BleLink`) and rebuilds it after every
  disconnect; nRF can wrap a SoftDevice / trouble GATT server the same way
  (service and characteristic UUIDs: docs/COMPANION_PROTOCOL.md).
- **Console** — `console_read` must not block (return 0 when nothing came);
  lines end with CR or LF, backspace / DEL edit the line.
  `console_write` carries the output of the shared console commands
  (`console.rs`); everything else goes through `println!`. On the ESP both
  end up on UART0.
- **Radio** — `everymesh_radio_sx126x::Sx126x<SPI, NSS, RST, BUSY, DIO1, D>`
  over embedded-hal 1.0 traits, already `init()`-ed (pass the right
  `BoardConfig`: TCXO voltage, DIO2 RF switch, DC-DC). The runtime owns it.
- **Display** — `ui::Ssd1306<I>` for any `embedded_hal::i2c::I2c` (128x64,
  address given to `Ssd1306::new`). Power the panel and pulse its reset
  before `Runtime::new`; `new` runs `init()` and goes headless when it
  fails. Screen sleep uses the panel's own sleep command (`Ssd1306::power`).
  A board without an SSD1306 can pass any `I2c` whose writes fail.
  Note (unchanged behaviour): the 4 Hz model refresh and the battery
  sampling only run when the display initialised.
- **Button** — `button_pressed` = held down (active level handled by the
  platform). Short / long presses drive the UI; held 5 s = power off.
- **Battery** — `battery_sample_mv` returns one measurement at the
  battery (divider and calibration applied), called every 5 s; the runtime
  smooths it (half-step filter) and reports "no battery" below
  `ui::NO_BATTERY_MV`.
- **Power off** — the runtime prints, saves dirty peer keys, shows
  "Powering off", puts the radio into cold sleep, LED off, waits 1.5 s,
  blanks the display, `set_vext(false)`, waits for the button to be
  released, then calls `power_off()` (ESP: deep sleep, wake on GPIO0 low;
  nRF: System OFF with a GPIO sense wake-up).
- **Vext** — switched peripheral power (Heltec: OLED + antenna boost,
  active low on GPIO36). Used by the `vext` diagnostics command and
  power-off. No-op default.
- **Wi-Fi / HTTP API** — optional (`wifi_poll`, `wifi_console` default to
  nothing / "wifi: not available"). The ESP port owns `wifi::Wifi` and runs
  the HTTP API through `http_api::CompanionBackend` built from `WifiCtx`;
  actions and sends it collects are handled by the runtime in the same
  iteration, exactly like the app's.

## Storage map

`StorageMap` fields and record sizes (layouts in `storage.rs`; the platform
chooses the addresses):

| Field | Record | Size | ESP32-S3 (8 MiB flash) |
|---|---|---|---|
| `seed` | "MSS1" identity seed | 36 B | `0x7FF000` |
| `settings` | "MSC1" settings (old "MSN1" read) | 42 B | `0x7FF100` |
| — | "MSW1" Wi-Fi credentials (`wifi.rs`, ESP only) | 102 B | `0x7FF200` |
| `repeat` | "MSR2" repeater (old "MSR1" read) | 11 B | `0x7FF300` |
| `screen` | "MSD1" screen timeout | 6 B | `0x7FF380` |
| `position` | "MSP1" position sharing | 10 B | `0x7FF400` |
| `mc_peers` | "MSK1" MeshCore peer keys | ≤ 2053 B | `0x7FE000` (own sector) |
| `mt_peers` | "MTK1" Meshtastic PKI keys | ≤ 2309 B | `0x7FD000` (own sector) |
| `radio` | "MRC1" radio settings | ≤ 1034 B | `0x7FC000` (own sector) |
| `nvs` | original firmware's NVS (read once, optional) | | `Some((0x9000, 0x6000))` |

A missing / erased record (0xFF) means defaults; a new board starts clean.
On nRF52840 put the records in pages the application and the bootloader /
SoftDevice do not use (e.g. just below the bootloader) and set `nvs: None`.

## Main loop

Blocking (as on the ESP32):

```rust
let mut rt = runtime::Runtime::new(&mut platform, MAP, radio, oled);
loop {
    rt.poll(&mut platform);
}
```

`poll` is one non-blocking iteration of the former superloop, so an async
executor can run it as `loop { rt.poll(&mut p); yield_now().await; }`
(or a short `Timer::after_millis(1)`). Keep the iterations frequent: in
scan mode the MeshCore CAD probes are scheduled from `poll` every
`MT_LISTEN_MS` (50 ms) of Meshtastic listening, and the radio is polled
(DIO1 / IRQ status over SPI), not interrupt driven.

## Checklist for a new board

1. Define `println!` / `print!`, a global allocator (the ESP uses ~260 KiB
   with Wi-Fi + BLE; the runtime alone needs far less), a panic handler.
2. SX126x: SPI device + NSS / RST / BUSY / DIO1 pins + delay, `BoardConfig`
   for the module's TCXO / RF switch, `radio.init()`.
3. SSD1306 on I2C (or a failing stub), panel powered and reset.
4. `Platform`: time, delay, RNG, `RmwNorFlashStorage`, console (UART / USB
   CDC / RTT), button, LED, battery ADC, power off, reboot.
5. `CompanionLink` over your BLE stack (same GATT service as the ESP).
6. A `StorageMap` for your flash.
7. `Runtime::new`, then `poll` forever.
