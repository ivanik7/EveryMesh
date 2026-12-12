# nRF52840 boards

EveryMesh runs on the nRF52840 + SX1262 boards Meshtastic supports, using
the bootloader those boards already have. The firmware is
`examples/nrf52840` (one cargo feature per board); it runs the shared
runtime (`examples/common/runtime.rs`, see docs/PORTING.md) on top of the
platform layer in `examples/nrf52840/src/platform/`.

None of this has run on hardware yet (no board was attached while writing
it). Everything below "builds and links"; the "Risks" section lists what a
first flash has to confirm.

## Install and go back

1. Double-tap reset (or `meshtastic --enter-dfu`, or `uf2` on our bring-up
   console): the board shows up as a USB drive (`RAK4631`, `NRF52BOOT`,
   `TECHOBOOT`, `XIAO-SENSE`, ...).
2. Copy `everymesh-<board>.uf2` onto it. The bootloader writes the
   application and restarts.
3. Back to Meshtastic: the same way, copy a Meshtastic `.uf2`. Meshtastic
   finds no valid LittleFS where we kept our settings (0xED000..0xF4000),
   formats it and starts with a default config (keys and settings are not
   carried over in either direction).

The SoftDevice, MBR and bootloader are never written: our image covers only
the application area, and `tools/uf2conv.py` refuses anything outside
`0x26000..0xF4000`.

Build: `tools/build_nrf52.sh [board...]` (needs `rustup target add
thumbv7em-none-eabihf`) writes `examples/nrf52840/out/everymesh-<board>.uf2`.
CI builds every board (`firmware-nrf52840` job) and uploads the `.uf2`s.

## Flash and RAM layout

Stock Meshtastic nRF52840 flash (Adafruit nRF52 UF2 bootloader):

| Range | Content | Ours |
|---|---|---|
| `0x00000..0x01000` | MBR | untouched |
| `0x01000..0x26000` | SoftDevice S140 6.1.1 | untouched (present, never enabled) |
| `0x01000..0x27000` | SoftDevice S140 7.3.0 (Seeed boards) | untouched |
| `0x26000` / `0x27000` `..0xEA000` | application | **EveryMesh** (~570 KB used of 784 KB) |
| `0xEA000..0xED000` | Meshtastic warm-node store | untouched |
| `0xED000..0xF4000` | Meshtastic LittleFS (user data) | **EveryMesh records** |
| `0xF4000..0xFE000` | UF2 bootloader | untouched |
| `0xFE000..0x100000` | MBR params / bootloader settings | untouched |

Which SoftDevice a board carries decides where the application starts:
S140 6.1.1 -> `0x26000` (RAK4631, T-Echo, T114, ThinkNode M1, Nano G2
Ultra, Pro Micro), S140 7.3.0 -> `0x27000` (Seeed XIAO nRF52840 Kit, Wio
Tracker L1; their Meshtastic `platformio.ini` use `nrf52840_s140_v7.ld`).
The board feature selects it (`sd-s140-v6` / `sd-s140-v7`); `build.rs`
writes `memory.x`:

```
FLASH : ORIGIN = 0x26000 (0x27000), LENGTH = 0xEA000 - ORIGIN
RAM   : ORIGIN = 0x20004000,         LENGTH = 0x3C000   (240 KiB)
```

RAM starts where Meshtastic's linker scripts start it. The SoftDevice is
not enabled, so strictly only the MBR's first 8 bytes would have to be
avoided; keeping the 16 KiB margin costs nothing (heap 96 KiB, the image
uses ~133 KiB static) and keeps the option to switch to the SoftDevice
later without moving RAM.

`cortex-m-rt`'s `set-vtor` points VTOR at our vector table at reset, so
interrupts do not go through the MBR / SoftDevice forwarding (the MPSL's
radio interrupts are timing critical).

Wrong-board protection: a 6.1.1 build (`0x26000`) dropped on a 7.3.0 board
would overwrite the last 4 KiB of its SoftDevice. Use the `.uf2` named for
your board; `uf2conv.py --base` checks the image start against the board's
base at build time.

### Settings records (`platform/storage.rs`)

Same records and relative layout as the ESP32 build (docs/PORTING.md):

| Page | Records |
|---|---|
| `0xF3000` | seed `+0x000`, settings `+0x100`, (Wi-Fi `+0x200`, unused), repeat `+0x300`, screen `+0x380`, position `+0x400` |
| `0xF2000` | MeshCore peer keys |
| `0xF1000` | Meshtastic peer keys |
| `0xF0000` | radio settings |
| `0xED000` | diagnostics (boot counter of the bring-up build) |
| `0xEE000`, `0xEF000` | free |

Erase/write go through the MPSL timeslot flash driver (`nrf_mpsl::Flash`),
wrapped into a blocking `NorFlash` limited to `0xED000..0xF4000`, then
`RmwNorFlashStorage` (read-modify-write per 4 KiB page) for
`embedded_storage::Storage`.

## BLE: SoftDevice Controller, not the SoftDevice

Options considered:

* **`nrf-softdevice`** (Rust bindings to the S140): its bindings are
  generated for S140 **7.3.0** (`nrf-softdevice-s140`); the crates.io release
  is 0.1.0 from January 2024, development is on git. Most Meshtastic boards
  carry **6.1.1**, whose SVC API and structures differ (6.x -> 7.x changed
  several BLE structs/calls), so it would only fit the two Seeed boards, and
  it would tie RAM layout to the SoftDevice's needs.
* **SoftDevice Controller + MPSL** (`nrf-sdc` 0.4 / `nrf-mpsl` 0.4, Nordic's
  nRF Connect SDK link-layer libraries) with the **TrouBLE** host
  (`trouble-host` 0.8) on embassy-nrf 0.11: a self-contained BLE stack
  linked into the application. It does not use the S140 in flash at all, so
  one build works whatever SoftDevice version the bootloader keeps. The
  S140 stays present but disabled; MBR, SoftDevice and bootloader are
  unchanged, so going back to Meshtastic is a plain UF2 copy.

**Chosen: nrf-sdc + nrf-mpsl + trouble-host.** Versions that build together
(checked; `Cargo.lock` committed): embassy-nrf 0.11, embassy-executor 0.10,
embassy-time 0.5, embassy-sync 0.8, embassy-usb 0.6, nrf-sdc 0.4,
nrf-mpsl 0.4, trouble-host 0.8, bt-hci 0.10 (stable Rust, no nightly).
(embassy-usb 0.7 needs embassy-usb-driver 0.3, which embassy-nrf 0.11 does
not implement yet.)

The MPSL owns RTC0, TIMER0, TEMP, RADIO, CLOCK/POWER, PPI channels 17..31,
EGU0/SWI0 and interrupt priority 0. embassy-time uses RTC1; every other
interrupt the firmware enables is set to priority 2..6.

GATT (`platform/ble.rs`) mirrors the ESP32/bleps server: name `MS-XXXX`
(from the identity, `Runtime::adv_name`), advertising every 1 s with flags,
the 128-bit service UUID and the complete local name; service
`4d657368-5374-6172-4d53-000000000100`, write characteristic `...0101`
(write + write without response, long writes supported; every write is
appended to the receive stream), notify characteristic `...0102` (read
returns nothing). Output goes out in 20-byte notifications, only while the
client has enabled notifications; after a disconnect the queue is dropped
and advertising restarts. Address: static random from FICR.DEVICEADDR.

## Execution model

The runtime is a blocking superloop (`rt.poll()` forever in thread mode).
The async parts run on an `InterruptExecutor` on EGU1_SWI1 (priority 6),
which preempts the loop: MPSL low-priority work, the TrouBLE host, USB.
They talk to the loop through lock-free byte pipes (`embassy_sync::pipe`).
A blocking radio transmit (up to ~1 s at SF11) therefore never starves BLE
or USB.

## Platform modules (`examples/nrf52840/src/platform`)

| Module | API |
|---|---|
| `time` | `now_ms() -> u64`, `delay_ms(u32)`, `type Delay = embassy_time::Delay` (DelayNs for the driver) |
| `rng` | `type Rng = ChaCha20Rng` seeded from the hardware RNG (`hw_fill`, `from_hw`); the RNG peripheral itself belongs to the SDC |
| `storage` | `RegionFlash` (NorFlash on `nrf_mpsl::Flash`), `type Storage = RmwNorFlashStorage<RegionFlash>`, `storage(RegionFlash) -> Storage`, `StorageMap`, `MAP` |
| `radio` | `new(SPI2, RadioPins, BoardConfig) -> Radio` (Sx126x on SPIM2 8 MHz, blocking), `RfSwitchSpi` (RXEN/TXEN from the opcodes: SetTx -> TX, SetRx/SetCad/SetFs -> RX, SetSleep -> off) |
| `ble` | `start(&Spawner, SoftdeviceController)`, `advertise_as(&str)`, `BleLink { connected, subscribed, read, write, write_all, take_disconnect }`, `NOTIFY_CHUNK = 20` |
| `console` | USB CDC-ACM: `start(&Spawner, USBD, &Mpsl)`, `read(&mut [u8]) -> usize`, `write_str`, `Writer` (fmt::Write, `\n` -> `\r\n`), `connected()`, `init_logger`, `device_id()` |
| `battery` | `Battery::new(BatterySense)`, `read_mv() -> u16` (SAADC, gain 1/6, 12 bit, 8x oversampling, divider enable pin handled) |
| `button` | `Button::new(ButtonPin).is_pressed()`, `Led::new(LedPin).set(bool)` |
| `power` | `enable_rails`, `disable_rails`, `system_off(Option<ButtonPin>) -> !` (GPIO SENSE wake), `reset`, `reboot_to_uf2` (GPREGRET 0x57), `reset_reason` |

`src/port.rs` implements `runtime::Platform` / `runtime::CompanionLink`
with them; `src/bringup.rs` (feature `bringup`) is a standalone check:
Meshtastic LongFast EU868 receive with length/RSSI/SNR on the console, BLE
echo, boot counter in flash, console `bat`, `uf2`, `off`, `reset`.

USB: VID:PID `1209:0001` (pid.codes test ID; we must not reuse Adafruit's
or a vendor's), product string = board name. The MPSL owns the POWER
interrupt, so VBUS is polled (`USBREGSTATUS`) and fed to
`SoftwareVbusDetect`; the HFXO is requested from the MPSL while VBUS is
present.

## Boards

Pins are absolute GPIO numbers written `Pport.pin`; source: meshtastic/firmware
`variants/nrf52840/<board>/variant.h` (+ `variant.cpp` pin map) on
`develop` (December 2026), Pro Micro also checked against tag
`v2.7.26.54e0d8d`.

| Board (feature) | SD | SCK / MOSI / MISO | NSS | RESET | BUSY | DIO1 | RF switch | TCXO | Power enable | Button | LED | Battery | Display |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| RAK4631 (`rak4631`) | 6.1.1 | P1.11 / P1.12 / P1.13 | P1.10 | P1.06 | P1.14 | P1.15 | DIO2 | 1.8 V | P1.02 (3V3_S), P1.05 (SX126X_POWER_EN) | P0.09 low, pull-up * | P1.03 green, P1.04 blue (high) | AIN3 (P0.05) x1.73 | none (optional modules) |
| T-Echo (`t-echo`) | 6.1.1 | P0.19 / P0.22 / P0.23 | P0.24 | P0.25 | P0.17 | P0.20 | DIO2 | 1.8 V * | P0.12 (all peripherals) | P1.10 low, pull-up | P0.14 blue (low) | AIN2 (P0.04) x2.0 | 1.54" e-paper 200x200 |
| Heltec T114 (`heltec-t114`) | 6.1.1 | P0.19 / P0.22 / P0.23 | P0.24 | P0.25 | P0.17 | P0.20 | DIO2 | 1.8 V | P0.21 (VEXT) | P1.10 low * | P1.03 (low) | AIN2 (P0.04) x4.916, enable P0.06 high | ST7789 240x135 TFT |
| XIAO nRF52840 Kit (`xiao-nrf52840-kit`) | 7.3.0 | P1.13 / P1.15 / P1.14 | P0.04 | P0.28 | P0.29 | P0.03 | DIO2 + RXEN P0.05 | 1.8 V | — | none * | P0.30 green (low) | AIN7 (P0.31) x3, enable P0.14 low | none |
| ThinkNode M1 (`thinknode-m1`) | 6.1.1 | P0.19 / P0.22 / P0.23 | P0.24 | P0.25 | P0.17 | P0.20 | DIO2 | **3.3 V** | P0.12, P0.21 | P1.10 low * | P0.13 blue (high) | AIN2 (P0.04) x2.015 | 1.54" e-paper 200x200 |
| Nano G2 Ultra (`nano-g2-ultra`) | 6.1.1 | P0.12 / P0.11 / P1.09 | P1.13 | P1.15 | P1.11 | P1.10 | DIO2 | 1.8 V | — | P1.06 low | none | AIN0 (P0.02) x2.0 | SH1107 128x64 OLED (I2C P0.17/P0.15) * |
| Wio Tracker L1 (`wio-tracker-l1`) | 7.3.0 | P0.30 / P0.28 / P0.03 | P1.14 | P1.07 | P1.10 | P0.07 | DIO2 + RXEN P1.08 | 1.8 V | — | P0.08 low, external pull-up | P1.01 (high) | AIN7 (P0.31) x2.0, enable P0.04 high | SSD1306 128x64 (I2C P0.06/P0.05) |
| Pro Micro DIY (`promicro-diy`) | 6.1.1 | P1.11 / P1.15 / P0.02 | P1.13 | P0.09 | P0.29 | P0.10 | DIO2 + RXEN P0.17 | 1.8 V * | P0.13 (3V3_EN) | P1.00 low, pull-up | P0.15 (high) | AIN7 (P0.31) x1.73 | optional SSD1306 (I2C P1.04/P0.11) |

`*` = uncertain, check on hardware:

* **RAK4631**: the button on P0.09 (WB_IO5, an NFC pin; the build sets the
  NFC pins to GPIO) exists only on base boards that route one there.
* **T-Echo**, **Pro Micro**: Meshtastic marks the TCXO optional
  (`TCXO_OPTIONAL`, it retries without). We always enable 1.8 V on DIO3;
  for a Pro Micro with a crystal module (E22-900MM22S, RA-01SH) build with
  `--features promicro-diy,sx126x-xtal`.
* **T114**, **ThinkNode M1**: button level/pull not stated in variant.h
  (Meshtastic default: active low with pull-up). ThinkNode M1 V1/V2 boards
  differ (GPS, battery sense).
* **XIAO Kit**: no user button in the default pinout (D0 is the GNSS
  standby); the B2B Wio-SX1262 carrier uses a different pin map (not
  supported). Power-off can only be woken by reset there.
* **Nano G2 Ultra**: the display is an SH1107, not an SSD1306; the runtime's
  SSD1306 driver is not used on it (headless) until an SH1107 driver exists.
* **Wio Tracker L1**: variant.h comments and variant.cpp disagree in places
  (D0, LED2); values above follow variant.cpp.
* **Pro Micro DIY** (first-class target; Meshtastic hwModel
  `NRF52_PROMICRO_DIY`, env `nrf52_promicro_diy_tcxo`, USB `239A:00B3`
  bootloader): no 32 kHz crystal (`USE_LFRC`), the MPSL runs the LF clock
  from the RC oscillator with calibration; P0.09 / P0.10 are NFC pins
  (set to GPIO by the build); E22 modules need DIO2 wired to TXEN
  externally (Meshtastic assumes so: `SX126X_TXEN` not connected).

Displays: only the SSD1306 boards (Wio Tracker L1, Pro Micro) get the
runtime's OLED UI (TWIM0, 400 kHz, address 0x3C); the others run headless
for now (e-paper / ST7789 / SH1107 drivers are future work). The runtime
samples the battery only when a display came up.

## Risks / to verify on hardware

1. **First boot after the bootloader**: VTOR (set-vtor), LF clock start
   (crystal boards vs. RC), MPSL init. Symptom of trouble: no USB port.
2. **BLE with the SDC on these boards**: advertising visible as `MS-XXXX`,
   the Android app connects, long writes and 20-byte notifications.
3. **Flash writes during BLE**: timeslot erase/write (seed on first boot,
   settings from the app) while connected.
4. **USB CDC**: enumeration with polled VBUS and the MPSL-managed HFXO;
   reconnecting a terminal.
5. **RXEN switching** (XIAO, Wio L1, Pro Micro): RX sensitivity and TX
   power with `RfSwitchSpi`.
6. **TCXO 3.3 V on ThinkNode M1**, TCXO vs crystal on T-Echo/Pro Micro.
7. **System OFF and wake** on each board's button (pull-ups, SENSE level);
   current in OFF with the rails dropped.
8. **Battery scaling** (multipliers are Meshtastic's; gain/ref are ours).
9. **Returning to Meshtastic** reformats its LittleFS (expected) — confirm
   it boots cleanly.
10. Wrong `.uf2` for the board's SoftDevice version (6.1.1 vs 7.3.0) would
    damage the SoftDevice (the bootloader still works; re-flashing the
    bootloader package restores it).

## Hardware bring-up findings (ProMicro nRF52840, nice!nano bootloader 0.9.2, S140 6.1.1)

Verified on hardware: boot from the stock bootloader at 0x26000, USB console, SX1262 init and scan RX,
BLE advertising + companion GATT (GET_INFO/GET_STATUS over BLE from a Mac), flash writes through the MPSL
(161 ms per record), the full shared runtime.

Fixed during bring-up:
1. **UF2 last block** must carry a full 256-byte payload: the Adafruit bootloader ignores shorter blocks,
   never sees the last one and stays in the drive (tools/uf2conv.py pads with 0xFF).
2. **Bootloader leftovers**: after the bootloader ran USB (UF2 drive, or a USB-connected boot) POWER
   USB-event interrupts, CLOCK interrupts, running clocks and USBD are left enabled. The MPSL CLOCK_POWER
   handler (priority 4) does not clear POWER USB events, so it re-fires forever and starves the executor
   and thread mode. `power::sanitize_after_bootloader()` resets POWER/CLOCK/USBD/NVIC first thing in main.
3. **Flash from thread mode panicked** ("RefCell already borrowed" in nrf-mpsl flash.rs): the MPSL
   low-priority processing (`mpsl.run()` on the interrupt executor) preempted the operation inside its
   RefCell. Erase/write now run in `storage::flash_task` on that same executor; callers block on a signal.

Diagnostics without a debugger (`src/diag.rs`): stage markers and the panic/HardFault text are kept in RAM,
persisted at the next boot to the last application page 0xE9000 (readable from CURRENT.UF2 on the
bootloader drive). A 20 s hardware watchdog (fed by the main loop) turns hangs into resets; its timeout
interrupt records the interrupted PC/LR, active/pending IRQs, BASEPRI, LFCLKSTAT and RTC1. Feature
`diag-park` stops in the UF2 drive after 4 abnormal boots. Console command `uf2` reboots into the drive.

Not verified yet: the other seven boards, cold power-on, TX on air / interop with stock Meshtastic and
MeshCore nodes from this board, battery (headless boards report none), System OFF / wake.
