//! Wi-Fi station (esp-wifi, BLE coexistence) + smoltcp stack, polled from the
//! firmware's blocking superloop. Nothing in here waits: `poll()` handles the
//! link state machine (connect, DHCP, auto-reconnect with backoff) and one
//! pass of the IP stack, `poll_http()` serves the HTTP API (see
//! `http_api.rs`). Credentials live in flash next to the seed and settings
//! (docs/COMPANION_EXTENSIONS.md: sector 0x7FF000, record "MSW1" at +0x200).

use alloc::string::String;
use alloc::vec;
use alloc::vec::Vec;

use embedded_storage::{ReadStorage, Storage};
use esp_wifi::wifi::{self, AuthMethod, ClientConfiguration, Configuration, WifiController, WifiDevice, WifiStaDevice, WifiState};
use esp_wifi::EspWifiController;
use smoltcp::iface::{Config as IfaceConfig, Interface, SocketSet};
use smoltcp::socket::dhcpv4;
use smoltcp::time::Instant;
use smoltcp::wire::{EthernetAddress, HardwareAddress, IpCidr};

use crate::http_api::{Backend, HttpServer};

/// Wi-Fi record: "MSW1" | ssid_len:u8 | ssid[32] | pass_len:u8 | pass[64].
/// The flash driver rewrites the whole 4 KiB sector (read-modify-write), so
/// the seed at +0 and the settings at +0x100 are preserved.
pub const WIFI_ADDR: u32 = 0x7F_F000 + 0x200;
pub const WIFI_MAGIC: &[u8; 4] = b"MSW1";
const RECORD_LEN: usize = 4 + 1 + 32 + 1 + 64;

/// Link state as reported to the app / HTTP / console
/// (0 off, 1 connecting, 2 connected, 3 failed).
pub const STATE_OFF: u8 = 0;
pub const STATE_CONNECTING: u8 = 1;
pub const STATE_CONNECTED: u8 = 2;
pub const STATE_FAILED: u8 = 3;

/// One connect attempt may take this long before it counts as failed.
const ATTEMPT_MS: u64 = 10_000;
/// Consecutive failed attempts before the state reads "failed" (retries go on).
const FAILED_AFTER: u8 = 2;
const HOSTNAME: &str = "everymesh";

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Credentials {
    pub ssid: heapless::String<32>,
    pub password: heapless::String<64>,
}

impl Credentials {
    pub fn new(ssid: &str, password: &str) -> Result<Self, &'static str> {
        if ssid.is_empty() {
            return Err("empty ssid");
        }
        let mut c = Credentials { ssid: heapless::String::new(), password: heapless::String::new() };
        c.ssid.push_str(ssid).map_err(|_| "ssid longer than 32 bytes")?;
        c.password.push_str(password).map_err(|_| "password longer than 64 bytes")?;
        if !password.is_empty() && password.len() < 8 {
            return Err("WPA password must be 8..64 characters");
        }
        Ok(c)
    }
}

/// Read the stored credentials (None: never set, or Wi-Fi switched off).
pub fn load_credentials<F: ReadStorage>(flash: &mut F) -> Option<Credentials> {
    let mut b = [0u8; RECORD_LEN];
    flash.read(WIFI_ADDR, &mut b).ok()?;
    if &b[..4] != WIFI_MAGIC {
        return None;
    }
    let sl = b[4] as usize;
    let pl = b[37] as usize;
    if sl == 0 || sl > 32 || pl > 64 {
        return None;
    }
    let ssid = core::str::from_utf8(&b[5..5 + sl]).ok()?;
    let pass = core::str::from_utf8(&b[38..38 + pl]).ok()?;
    Credentials::new(ssid, pass).ok()
}

/// Store the credentials (None writes an empty record = Wi-Fi off).
pub fn save_credentials<F: Storage>(flash: &mut F, c: Option<&Credentials>) {
    let mut b = [0u8; RECORD_LEN];
    b[..4].copy_from_slice(WIFI_MAGIC);
    if let Some(c) = c {
        b[4] = c.ssid.len() as u8;
        b[5..5 + c.ssid.len()].copy_from_slice(c.ssid.as_bytes());
        b[37] = c.password.len() as u8;
        b[38..38 + c.password.len()].copy_from_slice(c.password.as_bytes());
    }
    if flash.write(WIFI_ADDR, &b).is_err() {
        log::warn!("wifi: saving credentials failed");
    }
}

/// Snapshot for GET_WIFI / HTTP / console.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct WifiStatus {
    /// 0 off, 1 connecting, 2 connected, 3 failed.
    pub state: u8,
    pub ssid: heapless::String<32>,
    pub ip: Option<[u8; 4]>,
    /// dBm, 0 = unknown.
    pub rssi: i8,
}

impl WifiStatus {
    pub fn state_name(&self) -> &'static str {
        match self.state {
            STATE_OFF => "off",
            STATE_CONNECTING => "connecting",
            STATE_CONNECTED => "connected",
            _ => "failed",
        }
    }
}

pub struct Wifi<'d> {
    controller: WifiController<'d>,
    device: WifiDevice<'d, WifiStaDevice>,
    iface: Interface,
    sockets: SocketSet<'static>,
    dhcp: smoltcp::iface::SocketHandle,
    http: HttpServer,
    creds: Option<Credentials>,
    /// Associated with the AP (802.11 link up).
    link_up: bool,
    ip: Option<[u8; 4]>,
    /// A connect() is in flight since this time.
    attempt_at: Option<u64>,
    next_try: u64,
    failures: u8,
}

fn ts(now_ms: u64) -> Instant {
    Instant::from_millis(now_ms as i64)
}

impl<'d> Wifi<'d> {
    /// Create the station interface and the IP stack. With credentials the
    /// radio starts and connects in the background; without, Wi-Fi stays off.
    pub fn new(init: &'d EspWifiController<'d>, device: esp_hal::peripherals::WIFI, creds: Option<Credentials>, now_ms: u64) -> Result<Self, wifi::WifiError> {
        let (mut device, controller) = wifi::new_with_mode(init, device, WifiStaDevice)?;
        let mac = device.mac_address();
        let iface = Interface::new(IfaceConfig::new(HardwareAddress::Ethernet(EthernetAddress::from_bytes(&mac))), &mut device, ts(now_ms));
        let mut sockets = SocketSet::new(vec![]);
        let mut dhcp_socket = dhcpv4::Socket::new();
        // Hostname option so the router lists the node by name.
        static HOSTNAME_OPT: [smoltcp::wire::DhcpOption<'static>; 1] = [smoltcp::wire::DhcpOption { kind: 12, data: HOSTNAME.as_bytes() }];
        dhcp_socket.set_outgoing_options(&HOSTNAME_OPT);
        let dhcp = sockets.add(dhcp_socket);
        let http = HttpServer::new(&mut sockets);
        let mut w = Self { controller, device, iface, sockets, dhcp, http, creds: None, link_up: false, ip: None, attempt_at: None, next_try: 0, failures: 0 };
        if let Some(c) = creds {
            if let Err(e) = w.configure(&c.ssid, &c.password) {
                log::warn!("wifi: stored credentials rejected: {}", e);
            }
        }
        Ok(w)
    }

    /// Set the network and (re)connect. Does not touch flash (see
    /// `save_credentials`, or `apply_and_save`).
    pub fn configure(&mut self, ssid: &str, password: &str) -> Result<(), &'static str> {
        let c = Credentials::new(ssid, password)?;
        if self.creds.is_some() {
            let _ = self.controller.disconnect();
        }
        self.drop_link();
        let conf = Configuration::Client(ClientConfiguration {
            ssid: c.ssid.clone(),
            password: c.password.clone(),
            // The auth method is the *minimum* accepted (WPA2 also admits WPA3 / mixed APs).
            auth_method: if c.password.is_empty() { AuthMethod::None } else { AuthMethod::WPA2Personal },
            ..Default::default()
        });
        self.controller.set_configuration(&conf).map_err(|_| "wifi: bad configuration")?;
        if !matches!(self.controller.is_started(), Ok(true)) {
            self.controller.start().map_err(|_| "wifi: start failed")?;
        }
        self.creds = Some(c);
        self.failures = 0;
        self.attempt_at = None;
        self.next_try = 0;
        Ok(())
    }

    /// Switch Wi-Fi off (radio stopped; BLE keeps running). Does not touch flash.
    pub fn disable(&mut self) {
        if self.creds.take().is_some() {
            let _ = self.controller.disconnect();
            let _ = self.controller.stop();
        }
        self.drop_link();
        self.failures = 0;
        self.attempt_at = None;
    }

    /// SET_WIFI semantics: empty ssid = off. Saves to flash, applies live.
    pub fn apply_and_save<F: Storage>(&mut self, flash: &mut F, ssid: &str, password: &str) -> Result<(), &'static str> {
        if ssid.is_empty() {
            self.disable();
            save_credentials(flash, None);
            return Ok(());
        }
        let c = Credentials::new(ssid, password)?;
        self.configure(ssid, password)?;
        save_credentials(flash, Some(&c));
        Ok(())
    }

    pub fn status(&self) -> WifiStatus {
        let Some(c) = &self.creds else {
            return WifiStatus { state: STATE_OFF, ssid: heapless::String::new(), ip: None, rssi: 0 };
        };
        let state = if self.link_up && self.ip.is_some() {
            STATE_CONNECTED
        } else if self.failures >= FAILED_AFTER {
            STATE_FAILED
        } else {
            STATE_CONNECTING
        };
        let rssi = if self.link_up { ap_rssi() } else { 0 };
        WifiStatus { state, ssid: c.ssid.clone(), ip: if state == STATE_CONNECTED { self.ip } else { None }, rssi }
    }

    fn drop_link(&mut self) {
        if self.link_up || self.ip.is_some() {
            self.link_up = false;
            self.ip = None;
            self.iface.update_ip_addrs(|a| a.clear());
            self.iface.routes_mut().remove_default_ipv4_route();
            self.http.abort_all(&mut self.sockets);
        }
        self.sockets.get_mut::<dhcpv4::Socket>(self.dhcp).reset();
    }

    /// Link state machine + one non-blocking pass of the IP stack. Call every
    /// main-loop iteration.
    pub fn poll(&mut self, now_ms: u64) {
        if self.creds.is_none() {
            return;
        }
        let associated = wifi::sta_state() == WifiState::StaConnected;
        if associated && !self.link_up {
            self.link_up = true;
            self.attempt_at = None;
            self.sockets.get_mut::<dhcpv4::Socket>(self.dhcp).reset();
            log::info!("wifi: associated, DHCP...");
        } else if !associated && self.link_up {
            log::warn!("wifi: link lost, reconnecting");
            self.drop_link();
            self.next_try = now_ms + 1_000;
        }
        if !self.link_up {
            if let Some(t) = self.attempt_at {
                if now_ms.saturating_sub(t) > ATTEMPT_MS {
                    self.attempt_at = None;
                    self.failures = self.failures.saturating_add(1);
                    // 2 s, 5 s, 10 s, then every 30 s.
                    self.next_try = now_ms + match self.failures { 1 => 2_000, 2 => 5_000, 3 => 10_000, _ => 30_000 };
                    log::warn!("wifi: connect attempt {} failed", self.failures);
                }
            }
            if self.attempt_at.is_none() && now_ms >= self.next_try && matches!(self.controller.is_started(), Ok(true)) {
                match self.controller.connect() {
                    Ok(()) => self.attempt_at = Some(now_ms),
                    Err(e) => {
                        log::warn!("wifi: connect {:?}", e);
                        self.next_try = now_ms + 5_000;
                    }
                }
            }
            return;
        }
        for _ in 0..4 {
            if matches!(self.iface.poll(ts(now_ms), &mut self.device, &mut self.sockets), smoltcp::iface::PollResult::None) {
                break;
            }
        }
        let ev = self.sockets.get_mut::<dhcpv4::Socket>(self.dhcp).poll();
        match ev {
            Some(dhcpv4::Event::Configured(cfg)) => {
                let a = cfg.address.address().octets();
                self.iface.update_ip_addrs(|addrs| {
                    addrs.clear();
                    let _ = addrs.push(IpCidr::Ipv4(cfg.address));
                });
                if let Some(r) = cfg.router {
                    let _ = self.iface.routes_mut().add_default_ipv4_route(r);
                } else {
                    self.iface.routes_mut().remove_default_ipv4_route();
                }
                self.ip = Some(a);
                self.failures = 0;
                println!("wifi: connected, http://{}.{}.{}.{}/", a[0], a[1], a[2], a[3]);
            }
            Some(dhcpv4::Event::Deconfigured) => {
                self.ip = None;
                self.iface.update_ip_addrs(|a| a.clear());
                self.iface.routes_mut().remove_default_ipv4_route();
                self.http.abort_all(&mut self.sockets);
            }
            None => {}
        }
    }

    /// Scan nearby 2.4 GHz Wi-Fi access points (blocking ~1–2 s). Starts the
    /// STA radio temporarily if Wi-Fi is currently off, then stops it again.
    pub fn scan(&mut self) -> Result<Vec<everymesh_companion::WifiAp>, &'static str> {
        let was_started = matches!(self.controller.is_started(), Ok(true));
        if !was_started {
            let conf = Configuration::Client(ClientConfiguration::default());
            self.controller.set_configuration(&conf).map_err(|_| "wifi: scan config failed")?;
            self.controller.start().map_err(|_| "wifi: start failed")?;
        } else if self.attempt_at.is_some() && !self.link_up {
            // Cancel an in-flight connect attempt so the driver accepts a scan.
            let _ = self.controller.disconnect();
            self.attempt_at = None;
        }
        let res = self.controller.scan_n::<16>();
        if !was_started && self.creds.is_none() {
            let _ = self.controller.stop();
        }
        let (raw, _count) = res.map_err(|_| "wifi: scan failed")?;
        let mut out: Vec<everymesh_companion::WifiAp> = Vec::new();
        for ap in raw.iter() {
            let ssid = ap.ssid.as_str();
            if ssid.is_empty() {
                continue;
            }
            let auth = if matches!(ap.auth_method, Some(AuthMethod::None)) { 0 } else { 1 };
            if let Some(existing) = out.iter_mut().find(|x| x.ssid == ssid) {
                if ap.signal_strength > existing.rssi_dbm {
                    existing.rssi_dbm = ap.signal_strength;
                    existing.channel = ap.channel;
                    existing.auth = auth;
                }
            } else {
                out.push(everymesh_companion::WifiAp {
                    ssid: String::from(ssid),
                    rssi_dbm: ap.signal_strength,
                    channel: ap.channel,
                    auth,
                });
            }
        }
        out.sort_by(|a, b| b.rssi_dbm.cmp(&a.rssi_dbm));
        out.truncate(12);
        Ok(out)
    }

    /// Serve the HTTP API (bounded work: a request is parsed and answered at
    /// most once per socket per call; large responses drip out across calls).
    pub fn poll_http(&mut self, now_ms: u64, backend: &mut dyn Backend) {
        if self.ip.is_none() {
            return;
        }
        let st = self.status();
        if self.http.serve(&mut self.sockets, now_ms, &st, backend) {
            // Push out what the handlers queued without waiting for the next loop.
            for _ in 0..4 {
                if matches!(self.iface.poll(ts(now_ms), &mut self.device, &mut self.sockets), smoltcp::iface::PollResult::None) {
                    break;
                }
            }
        }
    }
}

/// RSSI of the AP we are associated with (0 if unknown).
fn ap_rssi() -> i8 {
    let mut rec: esp_wifi_sys::include::wifi_ap_record_t = unsafe { core::mem::zeroed() };
    if unsafe { esp_wifi_sys::include::esp_wifi_sta_get_ap_info(&mut rec) } == 0 {
        rec.rssi
    } else {
        0
    }
}

/// Console argument `<ssid> <password>`: the ssid may be "quoted" (spaces);
/// the password is the rest of the line (may be empty for an open network).
pub fn split_ssid_password(arg: &str) -> (&str, &str) {
    if let Some(rest) = arg.strip_prefix('"') {
        if let Some(e) = rest.find('"') {
            return (&rest[..e], rest[e + 1..].trim());
        }
    }
    match arg.split_once(' ') {
        Some((s, p)) => (s, p.trim()),
        None => (arg, ""),
    }
}
