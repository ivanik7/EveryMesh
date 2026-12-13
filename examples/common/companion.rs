//! Companion protocol service: answers app requests from the node, the UI
//! model and the compatibility layer, and turns node events into
//! asynchronous frames. Transport-agnostic: the firmware feeds it bytes from
//! BLE (or serial) and sends back whatever `take_outgoing()` returns.

use alloc::string::String;
use alloc::vec::Vec;

use everymesh_companion::{err, req, Delivery, Event, Framer, Identities, Message, Mode, Network, NodeEntry, NodeId, NodeInfo, Proto, Request, Response, Security, Status, WifiStatus};
use everymesh_core::identity::Address;
use everymesh_core::node::{FailReason, Node, NodeEvent};
use everymesh_core::protocol::Role;
use everymesh_core::radio::RadioStats;
use everymesh_protocols::model::{IdentityRef, MeshCoreId, ProtocolId};

use crate::ui::{self, Sec, UiModel};

/// What the firmware must do after handling a request (things the service
/// cannot do by itself).
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum CompanionAction {
    None,
    SetMode(Mode),
    Announce,
    Reboot,
    SetTime(u32),
    SetName(String),
    GetSettings,
    SetSettings(everymesh_companion::Settings),
    /// The phone's position (both 0 clears it); kept, not broadcast.
    SetPosition(i32, i32),
    /// A MeshCore contact key from the app.
    AddPeer([u8; 32]),
    /// The app asks for the repeater settings (answered by `repeat_info`).
    GetRepeat,
    /// New repeater settings from the app.
    SetRepeat(everymesh_companion::RepeatConfig),
    /// The app asks for the position sharing settings.
    GetPositionConfig,
    /// New position sharing settings.
    SetPositionConfig(everymesh_companion::PositionConfig),
    /// Start a MeshCore trace along these repeater hashes.
    TracePath(Vec<u8>),
    /// Start a Meshtastic traceroute to this node.
    TraceMeshtastic(u32),
    /// New (validated) radio settings: persist, apply, retune, answer RADIO.
    SetRadio(everymesh_companion::RadioConfig),
    /// The app asks for battery calibration settings.
    GetBatteryCal,
    /// New battery calibration factor in permille (700..=1300) and OLED display mode (0 icon, 1 percent).
    SetBatteryCal(u16, u8),
}

/// A text the app wants sent on a foreign network (the firmware encodes it
/// with the compat layer).
pub struct ForeignSend {
    pub proto: ProtocolId,
    /// Destination: `IdentityRef::Broadcast(proto)` for the public channel,
    /// otherwise the direct-message recipient.
    pub to: IdentityRef,
    pub text: String,
    pub handle: u32,
}

/// Wi-Fi station state as reported by GET_WIFI (filled by the Wi-Fi code).
/// `state`: 0 off, 1 connecting, 2 connected, 3 failed. `rssi` 0 = unknown.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct WifiInfo {
    pub state: u8,
    pub ssid: String,
    pub ip: Option<[u8; 4]>,
    pub rssi: i8,
}

pub struct Companion {
    /// Reported by GET_WIFI; the Wi-Fi code keeps it current.
    pub wifi: WifiInfo,
    /// Set by SET_WIFI (ssid, password); the main loop takes it, saves it
    /// and (re)connects. An empty ssid means Wi-Fi off.
    pub pending_wifi: Option<(String, String)>,
    /// Set by SCAN_WIFI; the Wi-Fi layer clears it and pushes `WifiAp` + `End`.
    pub pending_wifi_scan: bool,
    /// Our MeshCore / Meshtastic identities (see `set_identities`).
    identities: Option<Identities>,
    framer: Framer,
    out: Vec<u8>,
    /// Outgoing companion frames mirrored for an active Wi-Fi companion client.
    wifi_out: Vec<u8>,
    /// Epoch ms until which a Wi-Fi companion client is considered active.
    wifi_active_until_ms: u64,
    /// Active Wi-Fi first-time pairing code (pin, expires_at_ms), mirrored to OLED.
    pub pair_pin: Option<(u32, u64)>,
    pair_attempts: u8,
    wifi_nonce: u32,
    pub firmware: &'static str,
    pub mode: Mode,
    /// Messages already pushed to the app (by seq), so history and live
    /// delivery do not duplicate.
    last_pushed_seq: u32,
    next_foreign_handle: u32,
    /// Current radio settings (GET_RADIO), kept current by the firmware.
    pub radio: everymesh_companion::RadioConfig,
    /// Home profiles reported by GET_INFO: Meshtastic, MeshCore.
    pub profiles: [everymesh_core::radio::LoRaProfile; 2],
}

impl Companion {
    pub fn new(firmware: &'static str) -> Self {
        Self { wifi: WifiInfo::default(), pending_wifi: None, pending_wifi_scan: false, identities: None, framer: Framer::new(600), out: Vec::new(), wifi_out: Vec::new(), wifi_active_until_ms: 0, pair_pin: None, pair_attempts: 0, wifi_nonce: 0, firmware, mode: Mode::Scan, last_pushed_seq: 0, next_foreign_handle: 0x8000_0000, radio: crate::compat::default_radio(), profiles: [everymesh_core::radio::LoRaProfile::EVERYMESH_EU868; 2] }
    }

    /// Refresh the identities GET_IDENTITIES reports (call at boot and
    /// after a name change).
    pub fn set_identities(&mut self, compat: &crate::compat::Compat) {
        self.identities = Some(Identities {
            meshcore_public_key: compat.meshcore_public_key(),
            meshcore_name: String::from(compat.meshcore_name()),
            meshtastic_num: compat.meshtastic_num(),
            meshtastic_long: String::from(compat.meshtastic_long_name()),
            meshtastic_short: String::from(compat.meshtastic_short_name()),
            meshtastic_public_key: compat.meshtastic_public_key().to_vec(),
        });
    }

    /// Refresh what GET_RADIO / GET_INFO report (call at boot and after
    /// the radio settings changed).
    pub fn set_radio(&mut self, compat: &crate::compat::Compat) {
        self.radio = compat.radio();
        self.profiles = [compat.profile(ProtocolId::Meshtastic), compat.profile(ProtocolId::MeshCore)];
    }

    /// Answer with the current radio settings (RADIO).
    pub fn radio_info(&mut self) {
        self.push(Response::Radio(self.radio.clone()));
    }

    /// The identities GET_IDENTITIES reports (None before `set_identities`);
    /// for the HTTP API.
    #[allow(dead_code)]
    pub fn identities(&self) -> Option<&Identities> {
        self.identities.as_ref()
    }

    /// Bytes to transmit to the app (drained).
    pub fn take_outgoing(&mut self) -> Vec<u8> {
        core::mem::take(&mut self.out)
    }

    pub fn has_outgoing(&self) -> bool {
        !self.out.is_empty()
    }

    fn push(&mut self, r: Response) {
        let encoded = r.encode();
        self.out.extend_from_slice(&encoded);
        if self.wifi_active_until_ms > 0 && self.wifi_out.len() + encoded.len() <= 4096 {
            self.wifi_out.extend_from_slice(&encoded);
        }
    }

    /// Mark a Wi-Fi companion client as active for the next 15 seconds.
    #[allow(dead_code)]
    pub fn wifi_touch(&mut self, now_ms: u64) {
        self.wifi_active_until_ms = now_ms.saturating_add(15_000);
    }

    /// Expire inactive Wi-Fi companion queues and stale OLED pairing codes.
    pub fn wifi_expire(&mut self, now_ms: u64) {
        if self.wifi_active_until_ms > 0 && now_ms > self.wifi_active_until_ms {
            self.wifi_active_until_ms = 0;
            self.wifi_out.clear();
        }
        if let Some((_, until)) = self.pair_pin {
            if now_ms >= until {
                self.pair_pin = None;
                self.pair_attempts = 0;
            }
        }
    }

    /// Persistent 32-hex-char Wi-Fi auth token derived from the node's private key.
    #[allow(dead_code)]
    pub fn wifi_token_hex(&self, node: &Node) -> String {
        use core::fmt::Write as _;
        let sig = node.identity().sign(b"everymesh-wifi-auth-v1");
        let mut s = String::with_capacity(32);
        for b in &sig[..16] {
            let _ = write!(s, "{:02x}", b);
        }
        s
    }

    /// Start first-time Wi-Fi pairing: generate a 6-digit PIN shown on the OLED for 60s.
    #[allow(dead_code)]
    pub fn wifi_pair_start(&mut self, node: &Node, now_ms: u64) -> u32 {
        self.wifi_nonce = self.wifi_nonce.wrapping_add(1);
        let mut seed = [0u8; 16];
        seed[..8].copy_from_slice(&now_ms.to_le_bytes());
        seed[8..12].copy_from_slice(&self.wifi_nonce.to_le_bytes());
        seed[12..16].copy_from_slice(&self.last_pushed_seq.to_le_bytes());
        let sig = node.identity().sign(&seed);
        let pin = u32::from_le_bytes([sig[0], sig[1], sig[2], sig[3]]) % 1_000_000;
        self.pair_pin = Some((pin, now_ms.saturating_add(60_000)));
        self.pair_attempts = 0;
        pin
    }

    /// Verify a 6-digit PIN entered in the app. On success clears OLED PIN and returns token.
    #[allow(dead_code)]
    pub fn wifi_pair_confirm(&mut self, node: &Node, code: &str, now_ms: u64) -> Result<String, &'static str> {
        let Some((pin, until)) = self.pair_pin else {
            return Err("no active pairing");
        };
        if now_ms >= until {
            self.pair_pin = None;
            return Err("pairing expired");
        }
        let cleaned: String = code.chars().filter(|c| c.is_ascii_digit()).collect();
        let parsed: Option<u32> = if cleaned.len() == 6 { cleaned.parse().ok() } else { None };
        if parsed == Some(pin) {
            self.pair_pin = None;
            self.pair_attempts = 0;
            self.wifi_touch(now_ms);
            Ok(self.wifi_token_hex(node))
        } else {
            self.pair_attempts = self.pair_attempts.saturating_add(1);
            if self.pair_attempts >= 5 {
                self.pair_pin = None;
                return Err("too many attempts");
            }
            Err("invalid code")
        }
    }

    /// Drain complete companion frames up to `max_bytes` from the Wi-Fi queue.
    #[allow(dead_code)]
    pub fn take_wifi_outgoing(&mut self, max_bytes: usize) -> Vec<u8> {
        let mut cut = 0usize;
        while cut + 3 <= self.wifi_out.len() && self.wifi_out[cut] == 0xAA {
            let flen = 3 + u16::from_le_bytes([self.wifi_out[cut + 1], self.wifi_out[cut + 2]]) as usize;
            if cut + flen > self.wifi_out.len() {
                break;
            }
            if cut > 0 && cut + flen > max_bytes {
                break;
            }
            cut += flen;
            if cut >= max_bytes {
                break;
            }
        }
        if cut == 0 {
            if !self.wifi_out.is_empty() && self.wifi_out[0] != 0xAA {
                self.wifi_out.clear();
            }
            return Vec::new();
        }
        self.wifi_out.drain(..cut).collect()
    }

    /// Run one raw framed companion request for the Wi-Fi HTTP bridge, returning
    /// encoded response frames (overflow queued in `wifi_out` for the next poll).
    #[allow(dead_code)]
    pub fn dispatch_wifi_raw(&mut self, bytes: &[u8], now_ms: u64, node: &mut Node, model: &UiModel, radio: &RadioStats, battery_mv: Option<u32>, uptime_s: u64, max_bytes: usize) -> Result<(Vec<u8>, CompanionAction, Option<ForeignSend>), &'static str> {
        let payload = if bytes.len() >= 3 && bytes[0] == 0xAA {
            let len = u16::from_le_bytes([bytes[1], bytes[2]]) as usize;
            if bytes.len() < 3 + len {
                return Err("truncated frame");
            }
            &bytes[3..3 + len]
        } else {
            bytes
        };
        let req = Request::decode(payload).map_err(|_| "bad companion request")?;
        let saved_out = core::mem::take(&mut self.out);
        let saved_wifi_until = self.wifi_active_until_ms;
        self.wifi_active_until_ms = 0; // avoid double-enqueueing direct reply
        let (action, send) = self.handle(req, node, model, radio, battery_mv, uptime_s);
        let resp_bytes = core::mem::replace(&mut self.out, saved_out);
        self.wifi_active_until_ms = saved_wifi_until;
        self.wifi_touch(now_ms);
        // Split on a complete frame boundary if larger than max_bytes.
        let mut cut = 0usize;
        while cut + 3 <= resp_bytes.len() && resp_bytes[cut] == 0xAA {
            let flen = 3 + u16::from_le_bytes([resp_bytes[cut + 1], resp_bytes[cut + 2]]) as usize;
            if cut + flen > resp_bytes.len() {
                break;
            }
            if cut > 0 && cut + flen > max_bytes {
                break;
            }
            cut += flen;
        }
        if cut < resp_bytes.len() {
            let rem = &resp_bytes[cut..];
            if self.wifi_out.len() + rem.len() <= 4096 {
                self.wifi_out.extend_from_slice(rem);
            }
        }
        Ok((resp_bytes[..cut].to_vec(), action, send))
    }

    /// Feed received bytes; handles every complete request. Returns actions
    /// for the firmware and foreign sends.
    pub fn feed(&mut self, bytes: &[u8], node: &mut Node, model: &UiModel, radio: &RadioStats, battery_mv: Option<u32>, uptime_s: u64) -> (Vec<CompanionAction>, Vec<ForeignSend>) {
        let mut actions = Vec::new();
        let mut foreign = Vec::new();
        for frame in self.framer.push(bytes) {
            match Request::decode(&frame) {
                Ok(r) => {
                    let (a, f) = self.handle(r, node, model, radio, battery_mv, uptime_s);
                    if a != CompanionAction::None {
                        actions.push(a);
                    }
                    if let Some(f) = f {
                        foreign.push(f);
                    }
                }
                Err(e) => self.push(Response::Error { code: err::BAD_FRAME, text: alloc::format!("{:?}", e) }),
            }
        }
        (actions, foreign)
    }

    fn handle(&mut self, r: Request, node: &mut Node, model: &UiModel, radio: &RadioStats, battery_mv: Option<u32>, uptime_s: u64) -> (CompanionAction, Option<ForeignSend>) {
        match r {
            Request::GetInfo => {
                // The radio parks on the Meshtastic profile in scan.
                let p = match self.mode {
                    Mode::MeshCore => self.profiles[1],
                    _ => self.profiles[0],
                };
                self.push(Response::Info(NodeInfo {
                    name: String::from(model.name.as_str()),
                    id: NodeId::EveryMesh(node.address().0),
                    public_key: node.identity().public().public_key_bytes(),
                    role: node.role() as u8,
                    firmware: String::from(self.firmware),
                    frequency_hz: p.frequency_hz,
                    bandwidth_hz: p.bandwidth_hz,
                    spreading_factor: p.spreading_factor,
                    coding_rate: p.coding_rate,
                    tx_power_dbm: p.tx_power_dbm,
                    capabilities: 1 | 2 | 4,
                }));
            }
            Request::GetNodes => {
                let now = node.diagnostics().now;
                for n in model.nodes.iter() {
                    let mut flags = 0u8;
                    if n.sleeping {
                        flags |= 1;
                    }
                    if n.anchor {
                        flags |= 2;
                    }
                    if n.sec == Sec::E2e {
                        flags |= 4;
                    }
                    self.push(Response::Node(NodeEntry { id: to_node_id(&n.key), name: String::from(n.name.as_str()), rssi_dbm: n.rssi, snr_q: 0, security: to_security(n.sec), hops: n.hops, flags, last_seen_s: (now.saturating_sub(n.last_seen) / 1000) as u32, lat_e7: n.lat_e7, lon_e7: n.lon_e7 }));
                }
                self.push(Response::End { kind: req::GET_NODES });
            }
            Request::SendText { to, reliability: _, text } => match to {
                // EveryMesh is off the air in this build.
                NodeId::EveryMesh(_) | NodeId::Broadcast(Proto::EveryMesh) => self.push(Response::SendResult { handle: 0, accepted: false, reason: err::UNSUPPORTED }),
                NodeId::Broadcast(Proto::Meshtastic) | NodeId::Meshtastic(_) => {
                    let dest = match to {
                        NodeId::Meshtastic(n) if n != 0 && n != 0xFFFF_FFFF => IdentityRef::Meshtastic(n),
                        _ => IdentityRef::Broadcast(ProtocolId::Meshtastic),
                    };
                    let handle = self.foreign_handle();
                    self.push(Response::SendResult { handle, accepted: true, reason: 0 });
                    return (CompanionAction::None, Some(ForeignSend { proto: ProtocolId::Meshtastic, to: dest, text, handle }));
                }
                NodeId::Broadcast(Proto::MeshCore) | NodeId::MeshCore(_) => {
                    let dest = match to {
                        NodeId::MeshCore(k) if k.len() == 32 => {
                            let mut pk = [0u8; 32];
                            pk.copy_from_slice(&k);
                            IdentityRef::MeshCore(MeshCoreId::PublicKey(pk))
                        }
                        NodeId::MeshCore(k) if !k.is_empty() => IdentityRef::MeshCore(MeshCoreId::HashPrefix(k)),
                        _ => IdentityRef::Broadcast(ProtocolId::MeshCore),
                    };
                    let handle = self.foreign_handle();
                    self.push(Response::SendResult { handle, accepted: true, reason: 0 });
                    return (CompanionAction::None, Some(ForeignSend { proto: ProtocolId::MeshCore, to: dest, text, handle }));
                }
                NodeId::Broadcast(Proto::Unknown) => self.push(Response::SendResult { handle: 0, accepted: false, reason: err::UNSUPPORTED }),
            },
            Request::GetNetworks => {
                let now = node.diagnostics().now;
                for n in model.nets.iter() {
                    self.push(Response::Network(Network { proto: to_proto(n.proto), name: String::from(n.name.as_str()), nodes: n.nodes, rssi_dbm: n.rssi, frames: n.frames, last_seen_s: if n.last_seen == 0 { u32::MAX } else { (now.saturating_sub(n.last_seen) / 1000) as u32 } }));
                }
                self.push(Response::End { kind: req::GET_NETWORKS });
            }
            Request::SetMode(m) => {
                // Native (EveryMesh) is gone: it means scan.
                let m = if m == Mode::Native { Mode::Scan } else { m };
                self.mode = m;
                self.push_status(node, model, radio, battery_mv, uptime_s);
                return (CompanionAction::SetMode(m), None);
            }
            Request::GetStatus => self.push_status(node, model, radio, battery_mv, uptime_s),
            Request::SetName(name) => {
                let name: String = name.chars().filter(|c| !c.is_control()).take(31).collect();
                if name.trim().is_empty() {
                    self.push(Response::Error { code: err::BAD_FRAME, text: "empty name".into() });
                } else {
                    self.push(Response::End { kind: req::SET_NAME });
                    return (CompanionAction::SetName(name), None);
                }
            }
            Request::SetRole(_) => self.push(Response::Error { code: err::UNSUPPORTED, text: "role is set at build time for now".into() }),
            Request::Announce => {
                self.push(Response::End { kind: req::ANNOUNCE });
                return (CompanionAction::Announce, None);
            }
            Request::GetMessages { after_seq } => {
                let now = node.diagnostics().now;
                for m in model.msgs.iter().rev() {
                    if m.seq > after_seq {
                        self.push(Response::Message(to_message(m, now)));
                        self.last_pushed_seq = self.last_pushed_seq.max(m.seq);
                    }
                }
                self.push(Response::End { kind: req::GET_MESSAGES });
            }
            Request::SetTime { unix_s } => {
                self.push(Response::End { kind: req::SET_TIME });
                return (CompanionAction::SetTime(unix_s), None);
            }
            Request::Reboot => return (CompanionAction::Reboot, None),
            Request::GetSettings => return (CompanionAction::GetSettings, None),
            Request::SetPosition { lat_e7, lon_e7 } => {
                self.push(Response::End { kind: req::SET_POSITION });
                return (CompanionAction::SetPosition(lat_e7, lon_e7), None);
            }
            Request::AddPeer { public_key } => match <[u8; 32]>::try_from(public_key.as_slice()) {
                Ok(k) => {
                    self.push(Response::End { kind: req::ADD_PEER });
                    return (CompanionAction::AddPeer(k), None);
                }
                Err(_) => self.push(Response::Error { code: err::BAD_FRAME, text: "public key must be 32 bytes".into() }),
            },
            // Repeater settings / traces: wired by the integrator (main loop).
            Request::GetRepeat => return (CompanionAction::GetRepeat, None),
            Request::SetRepeat(c) => {
                self.push(Response::End { kind: req::SET_REPEAT });
                return (CompanionAction::SetRepeat(c), None);
            }
            Request::TracePath { path } => return (CompanionAction::TracePath(path), None),
            Request::GetRadio => self.radio_info(),
            Request::GetPositionConfig => return (CompanionAction::GetPositionConfig, None),
            Request::SetPositionConfig(c) => {
                if c.mt_interval_s < 60 || !(1..=32).contains(&c.mt_precision_bits) {
                    self.push(Response::Error { code: err::BAD_FRAME, text: "position: interval >= 60 s, precision 1..32 bits".into() });
                } else {
                    return (CompanionAction::SetPositionConfig(c), None);
                }
            }
            // Answered with RADIO once applied (firmware), or ERROR here.
            Request::SetRadio(c) => match crate::compat::validate_radio(&c) {
                Ok(()) => return (CompanionAction::SetRadio(c), None),
                Err(e) => self.push(Response::Error { code: err::BAD_FRAME, text: e }),
            },
            // Images are not part of Meshtastic / MeshCore.
            Request::SendImage { .. } | Request::SetProfilePhoto { .. } => self.push(Response::Error { code: err::UNSUPPORTED, text: "images are not supported".into() }),
            Request::Trace { to: NodeId::Meshtastic(n) } => return (CompanionAction::TraceMeshtastic(n), None),
            Request::Trace { .. } => self.push(Response::Error { code: err::UNSUPPORTED, text: "trace: Meshtastic node, or TRACE_PATH for MeshCore".into() }),
            Request::SetSettings(st) => {
                let name: String = st.name.chars().filter(|c| !c.is_control()).take(31).collect();
                if name.trim().is_empty() || st.role > 2 || st.profile > 3 || !(-9..=22).contains(&st.tx_power_dbm) || !(30..=3600).contains(&st.beacon_interval_s) {
                    self.push(Response::Error { code: err::BAD_FRAME, text: "settings out of range".into() });
                } else {
                    self.push(Response::End { kind: req::SET_SETTINGS });
                    let mode = if st.mode == Mode::Native { Mode::Scan } else { st.mode };
                    return (CompanionAction::SetSettings(everymesh_companion::Settings { name, mode, ..st }), None);
                }
            }
            Request::Ping(n) => self.push(Response::Pong(n)),
            Request::GetIdentities => match self.identities.clone() {
                Some(i) => self.push(Response::Identities(i)),
                None => self.push(Response::Error { code: err::BUSY, text: "identities not ready".into() }),
            },
            Request::SetWifi { ssid, password } => {
                if ssid.len() > 32 || password.len() > 64 || ssid.chars().any(|c| c.is_control()) {
                    self.push(Response::Error { code: err::BAD_FRAME, text: "ssid max 32 bytes, password max 64".into() });
                } else {
                    self.pending_wifi = Some((ssid, password));
                    self.push(Response::End { kind: req::SET_WIFI });
                }
            }
            Request::GetWifi => {
                let w = &self.wifi;
                let r = Response::Wifi(WifiStatus { state: w.state, ssid: w.ssid.clone(), ipv4: if w.state == 2 { w.ip } else { None }, rssi_dbm: w.rssi });
                self.push(r);
            }
            Request::ScanWifi => {
                self.pending_wifi_scan = true;
            }
            Request::GetBatteryCal => return (CompanionAction::GetBatteryCal, None),
            Request::SetBatteryCal { permille, display_mode } => {
                if !(700..=1300).contains(&permille) {
                    self.push(Response::Error { code: err::BAD_FRAME, text: "battery cal: 700..=1300 permille".into() });
                } else {
                    return (CompanionAction::SetBatteryCal(permille, display_mode.min(1)), None);
                }
            }
        }
        (CompanionAction::None, None)
    }

    /// Run one request through the same handler as `feed` (the BLE path) and
    /// return its responses instead of queueing them for BLE. Used by the
    /// HTTP API (`http_api.rs`). The BLE stream state is left untouched: frames
    /// already queued for the app stay queued, and the live message push
    /// cursor is not advanced by an HTTP GET_MESSAGES.
    pub fn dispatch(&mut self, r: Request, node: &mut Node, model: &UiModel, radio: &RadioStats, battery_mv: Option<u32>, uptime_s: u64) -> (Vec<Response>, CompanionAction, Option<ForeignSend>) {
        let saved_out = core::mem::take(&mut self.out);
        let saved_seq = self.last_pushed_seq;
        let (action, send) = self.handle(r, node, model, radio, battery_mv, uptime_s);
        let bytes = core::mem::replace(&mut self.out, saved_out);
        self.last_pushed_seq = saved_seq;
        // Walk the encoded frames: 0xAA | len:u16le | type | payload.
        let mut resps = Vec::new();
        let mut i = 0;
        while i + 3 <= bytes.len() && bytes[i] == 0xAA {
            let end = i + 3 + u16::from_le_bytes([bytes[i + 1], bytes[i + 2]]) as usize;
            if end > bytes.len() {
                break;
            }
            if let Ok(r) = Response::decode(&bytes[i + 3..end]) {
                resps.push(r);
            }
            i = end;
        }
        (resps, action, send)
    }

    fn foreign_handle(&mut self) -> u32 {
        self.next_foreign_handle = self.next_foreign_handle.wrapping_add(1);
        self.next_foreign_handle
    }

    fn push_status(&mut self, node: &mut Node, model: &UiModel, radio: &RadioStats, battery_mv: Option<u32>, uptime_s: u64) {
        let d = node.diagnostics();
        self.push(Response::Status(Status {
            mode: self.mode,
            battery_mv: battery_mv.unwrap_or(0) as u16,
            uptime_s: uptime_s as u32,
            neighbors: d.neighbors.len() as u8,
            zone: d.zone.len() as u8,
            sessions: d.sessions.len() as u8,
            rx_frames: radio.rx_frames,
            tx_frames: radio.tx_frames,
            duty_permille: d.airtime_permille,
            unread: model.unread() as u8,
            last_rssi_dbm: radio.last_rssi_dbm,
            last_snr_q: (radio.last_snr_db * 4.0) as i8,
        }));
    }

    /// Push every message the app has not seen yet (call after the model
    /// changed).
    pub fn push_new_messages(&mut self, model: &UiModel, now: u64) {
        let mut newest = self.last_pushed_seq;
        for m in model.msgs.iter().rev() {
            if m.seq > self.last_pushed_seq {
                self.push(Response::Message(to_message(m, now)));
                newest = newest.max(m.seq);
            }
        }
        self.last_pushed_seq = newest;
    }

    /// Mirror a node event to the app.
    pub fn on_event(&mut self, ev: &NodeEvent) {
        let r = match ev {
            NodeEvent::Delivered { handle, .. } => Response::DeliveryUpdate { handle: *handle, state: Delivery::Delivered, reason: 0 },
            NodeEvent::Stored { handle, .. } => Response::DeliveryUpdate { handle: *handle, state: Delivery::Stored, reason: 0 },
            NodeEvent::Failed { handle, reason, .. } => Response::DeliveryUpdate { handle: *handle, state: Delivery::Failed, reason: fail_code(*reason) },
            NodeEvent::NeighborUp(a) => Response::Event(Event::NeighborUp(NodeId::EveryMesh(a.0))),
            NodeEvent::NeighborDown(a) => Response::Event(Event::NeighborDown(NodeId::EveryMesh(a.0))),
            NodeEvent::SessionEstablished(a) => Response::Event(Event::SessionEstablished(NodeId::EveryMesh(a.0))),
            NodeEvent::RouteFound { dst, hops, .. } => Response::Event(Event::RouteFound { dst: NodeId::EveryMesh(dst.0), hops: *hops }),
            NodeEvent::RouteLost(a) => Response::Event(Event::RouteLost(NodeId::EveryMesh(a.0))),
            _ => return,
        };
        self.push(r);
    }

    /// A trace finished: resolve the relays' short ids against what the
    /// node knows (unknown ones are sent as `00..00xxxx`).
    pub fn on_trace(&mut self, node: &Node, dst: Address, reached: bool, hops: &[u16], rtt_ms: u64) {
        let resolve = |s: u16| -> NodeId {
            if let Some(n) = node.neighbors().iter().find(|n| n.addr.short() == s) {
                return NodeId::EveryMesh(n.addr.0);
            }
            if let Some(z) = node.zone().iter().find(|z| z.addr.short() == s) {
                return NodeId::EveryMesh(z.addr.0);
            }
            if let Some(r) = node.routes().iter().find(|r| r.dst.short() == s) {
                return NodeId::EveryMesh(r.dst.0);
            }
            let b = s.to_be_bytes();
            NodeId::EveryMesh([0, 0, 0, 0, 0, 0, b[0], b[1]])
        };
        self.push(Response::Trace { to: NodeId::EveryMesh(dst.0), reached, hops: hops.iter().map(|s| resolve(*s)).collect(), rtt_ms: rtt_ms as u32 });
    }

    /// Report a foreign send as done (sent on air; foreign networks have no
    /// end-to-end ack we can observe).
    /// A trace finished (or timed out).
    pub fn trace_result(&mut self, proto: Proto, target: NodeId, reached: bool, rtt_ms: u32, towards: Vec<everymesh_companion::TraceHop>, back: Vec<everymesh_companion::TraceHop>) {
        self.push(Response::TraceResult { proto, target, reached, rtt_ms, towards, back });
    }

    /// Answer GET/SET_POSITION_CFG.
    pub fn position_cfg_info(&mut self, c: everymesh_companion::PositionConfig) {
        self.push(Response::PositionConfig(c));
    }

    /// Answer GET_REPEAT.
    pub fn repeat_info(&mut self, config: everymesh_companion::RepeatConfig, relays_sent: u32, dropped: u32, airtime_permille: u16) {
        self.push(Response::Repeat { config, relays_sent, dropped, airtime_permille });
    }

    /// A direct message was acknowledged by its recipient (or gave up).
    pub fn foreign_delivered(&mut self, handle: u32, delivered: bool) {
        self.push(Response::DeliveryUpdate { handle, state: if delivered { Delivery::Delivered } else { Delivery::Failed }, reason: if delivered { 0 } else { err::NO_ROUTE } });
    }

    pub fn foreign_sent(&mut self, handle: u32, ok: bool) {
        self.push(Response::DeliveryUpdate { handle, state: if ok { Delivery::Sent } else { Delivery::Failed }, reason: if ok { 0 } else { err::BUSY } });
    }

    /// Answer SCAN_WIFI with discovered APs followed by END.
    #[allow(dead_code)]
    pub fn wifi_scan_results(&mut self, aps: &[everymesh_companion::WifiAp]) {
        for ap in aps {
            self.push(Response::WifiAp(ap.clone()));
        }
        self.push(Response::End { kind: req::SCAN_WIFI });
    }

    /// Answer SCAN_WIFI with an error (e.g. board has no Wi-Fi or scan failed).
    pub fn wifi_scan_error(&mut self, msg: &str) {
        self.push(Response::Error { code: err::UNSUPPORTED, text: String::from(msg) });
    }

    /// Answer GET/SET_BATTERY_CAL.
    pub fn battery_cal_info(&mut self, permille: u16, raw_mv: u16, display_mode: u8) {
        self.push(Response::BatteryCal { permille, raw_mv, display_mode });
    }

    /// Answer GET_SETTINGS.
    pub fn settings(&mut self, st: &everymesh_companion::Settings) {
        self.push(Response::Settings(st.clone()));
    }

    pub fn mode_changed(&mut self, mode: Mode) {
        self.mode = mode;
        self.push(Response::Event(Event::ModeChanged(mode)));
    }
}

fn fail_code(r: FailReason) -> u8 {
    match r {
        FailReason::NoRoute => err::NO_ROUTE,
        FailReason::QueueFull => err::QUEUE_FULL,
        FailReason::NoAck => 10,
        FailReason::NoSession => 11,
        FailReason::NoKey => 12,
        FailReason::TooLarge => 13,
        FailReason::Rejected => 14,
    }
}

pub fn to_node_id(r: &IdentityRef) -> NodeId {
    match r {
        IdentityRef::EveryMesh(a) => NodeId::EveryMesh(a.0),
        IdentityRef::Meshtastic(n) => NodeId::Meshtastic(*n),
        IdentityRef::MeshCore(MeshCoreId::PublicKey(k)) => NodeId::MeshCore(k.to_vec()),
        IdentityRef::MeshCore(MeshCoreId::HashPrefix(h)) => NodeId::MeshCore(h.clone()),
        IdentityRef::Broadcast(p) => NodeId::Broadcast(to_proto(ui::Proto::from_id(*p))),
    }
}

fn to_proto(p: ui::Proto) -> Proto {
    match p {
        ui::Proto::Star => Proto::EveryMesh,
        ui::Proto::Meshtastic => Proto::Meshtastic,
        ui::Proto::MeshCore => Proto::MeshCore,
        ui::Proto::Unknown => Proto::Unknown,
    }
}

fn to_security(s: Sec) -> Security {
    match s {
        Sec::E2e => Security::E2e,
        Sec::Envelope => Security::Envelope,
        Sec::Group => Security::Group,
        Sec::Channel => Security::Channel,
        Sec::Direct => Security::Direct,
        Sec::Bridged => Security::Bridged,
        Sec::Plain => Security::Plain,
        Sec::Opaque => Security::Opaque,
        Sec::None => Security::None,
    }
}

fn to_message(m: &ui::UiMsg, now: u64) -> Message {
    Message { seq: m.seq, from: to_node_id(&m.from_id), from_name: String::from(m.from.as_str()), channel: String::from(m.channel.as_str()), text: String::from(m.text.as_str()), security: to_security(m.sec), rssi_dbm: m.rssi, snr_q: 0, hops: m.hops, age_s: (now.saturating_sub(m.at) / 1000) as u32, via: String::from(m.via.as_str()) }
}

#[allow(dead_code)]
fn _role_name(r: Role) -> &'static str {
    r.name()
}
