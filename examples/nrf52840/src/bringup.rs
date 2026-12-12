//! Standalone bring-up (feature `bringup`): checks the platform pieces
//! without the runtime. Receives Meshtastic LongFast EU868 and prints each
//! frame's length / RSSI / SNR, echoes BLE writes back as notifications,
//! counts boots in flash. Console commands: `bat`, `uf2`, `off`, `reset`.

use embedded_storage::{ReadStorage, Storage};
use everymesh_core::radio::Radio;

use crate::board;
use crate::platform::battery::Battery;
use crate::platform::button::{Button, Led};
use crate::platform::{ble, console as usb, power, storage as flash, time};
use crate::Hw;

const BOOT_MAGIC: &[u8; 4] = b"MSB1";

pub fn run(hw: Hw) -> ! {
    let Hw { mut storage, mut radio, seed: _, twim: _ } = hw;

    // Boot counter ("MSB1" | u32le) in the diagnostics page.
    let mut rec = [0u8; 8];
    let boots = match storage.read(flash::MAP.diag, &mut rec) {
        Ok(()) if &rec[..4] == BOOT_MAGIC => u32::from_le_bytes([rec[4], rec[5], rec[6], rec[7]]).wrapping_add(1),
        Ok(()) => 1,
        Err(e) => {
            println!("flash: read error {:?}", e);
            1
        }
    };
    rec[..4].copy_from_slice(BOOT_MAGIC);
    rec[4..].copy_from_slice(&boots.to_le_bytes());
    let t0 = time::now_ms();
    crate::diag::stage(20);
    match storage.write(flash::MAP.diag, &rec) {
        Ok(()) => println!("flash: boot #{} saved at 0x{:05X} in {} ms", boots, flash::MAP.diag, time::now_ms() - t0),
        Err(e) => println!("flash: write error {:?}", e),
    }

    let name = ble::adv_name((crate::platform::console::device_id() & 0xFFFF) as u16);
    crate::diag::stage(21);
    ble::advertise_as(&name);
    crate::diag::stage(22);
    println!("ble: advertising as {}", name);

    let lf = everymesh_protocols::meshtastic::profiles::preset("LongFast", everymesh_protocols::profiles::Region::Eu868).expect("LongFast EU868");
    match radio.configure(&lf).and_then(|_| radio.start_receive()) {
        Ok(()) => println!("radio: RX LongFast EU868 {} Hz SF{} BW{}", lf.frequency_hz, lf.spreading_factor, lf.bandwidth_hz),
        Err(e) => println!("radio: configure failed {:?}", e),
    }

    crate::diag::stage(23);
    let button = board::BUTTON.map(Button::new);
    let mut led = board::LED.map(Led::new);
    let mut battery = board::BATTERY.map(Battery::new);
    let link = ble::BleLink;
    let mut buf = [0u8; 255];
    let mut line: heapless::String<64> = heapless::String::new();
    let mut led_off_at = 0u64;
    let mut last_bat = 0u64;
    let mut pressed_since: Option<u64> = None;
    let mut alive = 0u32;
    let start = time::now_ms();
    loop {
        crate::diag::wdt_feed();
        let now = time::now_ms();
        let secs = ((now - start) / 1000) as u32;
        if secs >= alive * 5 && alive < 20 {
            crate::diag::stage(0x100 + alive * 5);
            alive += 1;
        }
        match radio.receive(&mut buf) {
            Ok(Some((n, meta))) => {
                println!("[rx] {} B rssi {} dBm snr {:.1} dB", n, meta.rssi_dbm, meta.snr_db);
                if let Some(l) = led.as_mut() {
                    l.set(true);
                    led_off_at = now + 100;
                }
            }
            Ok(None) => {}
            Err(e) => println!("[rx] error {:?}", e),
        }
        if led_off_at != 0 && now >= led_off_at {
            led_off_at = 0;
            if let Some(l) = led.as_mut() {
                l.set(false);
            }
        }
        // BLE echo.
        let mut b = [0u8; 64];
        let n = link.read(&mut b);
        if n > 0 {
            crate::diag::stage(30);
            println!("ble: {} B written, echoing", n);
            let mut off = 0;
            while off < n {
                off += link.write(&b[off..n]);
                if !link.connected() {
                    break;
                }
            }
        }
        if let Some(bat) = battery.as_mut() {
            if now - last_bat > 30_000 || last_bat == 0 {
                last_bat = now.max(1);
                println!("battery: {} mV", bat.read_mv());
            }
        }
        // Hold the button 3 s: System OFF.
        if let Some(btn) = button.as_ref() {
            if btn.is_pressed() {
                let since = *pressed_since.get_or_insert(now);
                if now - since > 3000 {
                    println!("power: off");
                    time::delay_ms(100);
                    let _ = radio.sleep_cold();
                    power::disable_rails(board::POWER_ENABLE);
                    power::system_off(board::BUTTON);
                }
            } else {
                pressed_since = None;
            }
        }
        // Console.
        let mut c = [0u8; 32];
        let n = usb::read(&mut c);
        for &ch in &c[..n] {
            if ch == b'\r' || ch == b'\n' {
                match line.trim() {
                    "" => {}
                    "bat" => println!("battery: {:?} mV", battery.as_mut().map(|b| b.read_mv())),
                    "uf2" => power::reboot_to_uf2(),
                    "reset" => power::reset(),
                    "off" => {
                        let _ = radio.sleep_cold();
                        power::disable_rails(board::POWER_ENABLE);
                        power::system_off(board::BUTTON)
                    }
                    other => println!("? {} (bat uf2 off reset)", other),
                }
                line.clear();
            } else {
                let _ = line.push(ch as char);
            }
        }
        time::delay_ms(1);
    }
}
