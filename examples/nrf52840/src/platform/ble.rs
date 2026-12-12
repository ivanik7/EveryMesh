//! BLE companion link: the same GATT service the ESP32 firmware serves with
//! bleps (examples/esp32-sx1262/src/main.rs), on Nordic's SoftDevice
//! Controller (`nrf-sdc`) + the TrouBLE host, without the S140 SoftDevice.
//!
//! * Advertising: connectable undirected, every 1 s, flags + the 128-bit
//!   service UUID + complete local name "MS-XXXX" (31 bytes max).
//! * Service 4d657368-5374-6172-4d53-000000000100:
//!   * ...0101 write (+ write without response): every write is appended to
//!     the receive stream regardless of the ATT offset, as the ESP32 callback
//!     does; the companion protocol frames itself (docs/COMPANION_PROTOCOL.md).
//!     Long (prepared) writes are supported.
//!   * ...0102 read (empty) + notify: outgoing bytes go out in 20-byte
//!     notifications, exactly like the ESP32 build (the app reassembles), and
//!     only while the client has notifications enabled; otherwise dropped.
//! * One connection at a time; after a disconnect, advertising restarts and
//!   queued output is discarded.
//!
//! The blocking main loop uses [`BleLink`] (non-blocking pipes); the stack
//! runs as a task on the interrupt executor.

use core::sync::atomic::{AtomicBool, Ordering};

use embassy_executor::Spawner;
use embassy_futures::join::join;
use embassy_futures::select::{select, Either};
use embassy_sync::blocking_mutex::raw::CriticalSectionRawMutex;
use embassy_sync::pipe::Pipe;
use embassy_time::Duration;
use nrf_sdc::SoftdeviceController;
use trouble_host::prelude::*;

/// Notification payload size (the ESP32 build sends 20 bytes per notification).
pub const NOTIFY_CHUNK: usize = 20;

static RX: Pipe<CriticalSectionRawMutex, 2048> = Pipe::new();
static TX: Pipe<CriticalSectionRawMutex, 4096> = Pipe::new();
static CONNECTED: AtomicBool = AtomicBool::new(false);
/// The client enabled notifications on ...0102 (CCCD bit 0).
static SUBSCRIBED: AtomicBool = AtomicBool::new(false);
/// A connection ended and [`BleLink::take_disconnect`] has not reported it yet.
static DISCONNECT_EVENT: AtomicBool = AtomicBool::new(false);

/// Handle the runtime uses (a `CompanionLink`): connected flag, received
/// bytes in, notify bytes out. All methods are non-blocking.
#[derive(Clone, Copy, Debug, Default)]
pub struct BleLink;

impl BleLink {
    /// A central is connected.
    pub fn connected(&self) -> bool {
        CONNECTED.load(Ordering::Relaxed)
    }

    /// Bytes written by the app since the last call (up to `buf.len()`).
    pub fn read(&self, buf: &mut [u8]) -> usize {
        RX.try_read(buf).unwrap_or(0)
    }

    /// Queue bytes for notification. Returns how many were accepted (0 when
    /// not connected or the queue is full: call again with the rest later).
    pub fn write(&self, bytes: &[u8]) -> usize {
        if !self.connected() || bytes.is_empty() {
            return 0;
        }
        TX.try_write(bytes).unwrap_or(0)
    }

    /// Connected and notifications enabled: queued bytes can be delivered.
    pub fn subscribed(&self) -> bool {
        self.connected() && SUBSCRIBED.load(Ordering::Relaxed)
    }

    /// Queue `chunk` only if it fits whole (one notification's worth).
    pub fn write_all(&self, chunk: &[u8]) -> bool {
        if !self.connected() {
            return false;
        }
        if TX.free_capacity() < chunk.len() {
            return false;
        }
        TX.try_write(chunk).map(|n| n == chunk.len()).unwrap_or(false)
    }

    /// True once after each disconnect.
    pub fn take_disconnect(&self) -> bool {
        DISCONNECT_EVENT.swap(false, Ordering::Relaxed)
    }

    /// Room left in the notify queue.
    pub fn write_capacity(&self) -> usize {
        TX.free_capacity()
    }
}

#[gatt_server]
struct Server {
    companion: CompanionService,
}

#[gatt_service(uuid = "4d657368-5374-6172-4d53-000000000100")]
struct CompanionService {
    #[characteristic(uuid = "4d657368-5374-6172-4d53-000000000101", write, write_without_response)]
    rx: heapless09::Vec<u8, 244>,
    #[characteristic(uuid = "4d657368-5374-6172-4d53-000000000102", read, notify)]
    tx: heapless09::Vec<u8, 20>,
}

/// "MS-XXXX": `everymesh_companion::ADV_NAME_PREFIX` + 4 hex digits.
pub fn adv_name(suffix: u16) -> heapless::String<16> {
    use core::fmt::Write;
    let mut s = heapless::String::new();
    let _ = write!(s, "{}{:04X}", everymesh_companion::ADV_NAME_PREFIX, suffix);
    s
}

/// Static random address from FICR.DEVICEADDR (two top bits set).
pub fn device_address() -> [u8; 6] {
    let f = embassy_nrf::pac::FICR;
    let a = f.deviceaddr(0).read().to_le_bytes();
    let b = f.deviceaddr(1).read().to_le_bytes();
    [a[0], a[1], a[2], a[3], b[0], b[1] | 0xC0]
}

static NAME: embassy_sync::signal::Signal<CriticalSectionRawMutex, heapless::String<16>> = embassy_sync::signal::Signal::new();

/// Start the BLE task on `spawner` (the interrupt executor's). It waits for
/// [`advertise_as`] before advertising (the name derives from the identity,
/// known only once the runtime has loaded it).
pub fn start(spawner: &Spawner, sdc: SoftdeviceController<'static>) {
    spawner.spawn(ble_task(sdc).expect("ble task"));
}

/// Set the advertised / GAP name ("MS-XXXX") and start advertising.
pub fn advertise_as(name: &str) {
    let mut s = heapless::String::new();
    for c in name.chars() {
        if s.push(c).is_err() {
            break;
        }
    }
    NAME.signal(s);
}

#[embassy_executor::task]
async fn ble_task(sdc: SoftdeviceController<'static>) {
    let name_buf = NAME.wait().await;
    let name: &str = name_buf.as_str();
    let mut resources: HostResources<DefaultPacketPool, 1, 2> = HostResources::new();
    let stack = trouble_host::new(sdc, &mut resources).set_random_address(Address::random(device_address())).build();
    crate::diag::stage(40);
    let mut runner = stack.runner();
    let mut peripheral = stack.peripheral();
    let server = match Server::new_with_config(GapConfig::Peripheral(PeripheralConfig { name, appearance: &appearance::UNKNOWN })) {
        Ok(s) => s,
        Err(e) => {
            log::error!("ble: gatt server: {:?}", e);
            return;
        }
    };

    crate::diag::stage(41);
    let _ = join(
        async {
            loop {
                crate::diag::stage(42);
                if let Err(e) = runner.run().await {
                    crate::diag::stage(45);
                    log::warn!("ble: host runner: {:?}", e);
                }
            }
        },
        async {
            loop {
                match advertise(name, &mut peripheral, &server).await {
                    Ok(conn) => {
                        crate::diag::stage(43);
                        CONNECTED.store(true, Ordering::Relaxed);
                        log::info!("ble: connected");
                        match select(gatt_events(&server, &conn), notify_pump(&server, &conn)).await {
                            Either::First(()) | Either::Second(()) => {}
                        }
                        CONNECTED.store(false, Ordering::Relaxed);
                        SUBSCRIBED.store(false, Ordering::Relaxed);
                        TX.clear();
                        DISCONNECT_EVENT.store(true, Ordering::Relaxed);
                        crate::diag::stage(44);
                        log::info!("ble: disconnected");
                    }
                    Err(e) => {
                        crate::diag::stage(46);
                        log::warn!("ble: advertise: {:?}", e);
                        embassy_time::Timer::after_secs(1).await;
                    }
                }
            }
        },
    )
    .await;
}

async fn advertise<'v, 's, C: Controller>(name: &'v str, peripheral: &mut Peripheral<'v, C, DefaultPacketPool>, server: &'s Server<'v>) -> Result<GattConnection<'v, 's, DefaultPacketPool>, BleHostError<C::Error>> {
    let mut adv = [0u8; 31];
    let len = AdStructure::encode_slice(
        &[
            AdStructure::Flags(LE_GENERAL_DISCOVERABLE | BR_EDR_NOT_SUPPORTED),
            AdStructure::CompleteServiceUuids128(&[everymesh_companion::SERVICE_UUID_LE]),
            AdStructure::CompleteLocalName(name.as_bytes()),
        ],
        &mut adv[..],
    )?;
    // 1 s, as the ESP32 build (keeps 2.4 GHz activity next to the SX1262 low).
    let params = AdvertisementParameters { interval_min: Duration::from_millis(1000), interval_max: Duration::from_millis(1000), ..Default::default() };
    let advertiser = peripheral.advertise(&params, Advertisement::ConnectableScannableUndirected { adv_data: &adv[..len], scan_data: &[] }).await?;
    let conn = advertiser.accept().await?.with_attribute_server(server)?;
    Ok(conn)
}

/// Writes in, until the connection ends.
async fn gatt_events<P: PacketPool>(server: &Server<'_>, conn: &GattConnection<'_, '_, P>) {
    let rx_handle = server.companion.rx.handle;
    let cccd_handle = server.companion.tx.cccd_handle;
    loop {
        match conn.next().await {
            GattConnectionEvent::Disconnected { reason } => {
                log::info!("ble: disconnect reason {:?}", reason);
                return;
            }
            GattConnectionEvent::Gatt { event } => {
                let reply = match event {
                    GattEvent::Write(ev) if ev.handle() == rx_handle => {
                        ev.with_data(|_offset, data| {
                            if RX.try_write(data).unwrap_or(0) < data.len() {
                                log::warn!("ble: rx queue full, {} B dropped", data.len());
                            }
                        });
                        ev.accept_unprocessed()
                    }
                    GattEvent::Write(ev) if Some(ev.handle()) == cccd_handle => {
                        ev.with_data(|_offset, data| {
                            let on = data.first().map(|b| b & 0x01 != 0).unwrap_or(false);
                            SUBSCRIBED.store(on, Ordering::Relaxed);
                        });
                        ev.accept()
                    }
                    other => other.accept(),
                };
                if let Ok(r) = reply {
                    r.send().await;
                }
            }
            _ => {}
        }
    }
}

/// Queued output out, 20 bytes per notification.
async fn notify_pump<P: PacketPool>(server: &Server<'_>, conn: &GattConnection<'_, '_, P>) {
    let mut buf = [0u8; NOTIFY_CHUNK];
    loop {
        let n = TX.read(&mut buf).await;
        if server.companion.tx.notify_raw(conn, &buf[..n], false).await.is_err() {
            log::warn!("ble: notify failed");
            return;
        }
    }
}
