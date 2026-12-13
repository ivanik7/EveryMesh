//! HTTP/1.1 JSON API on port 80 (docs/COMPANION_EXTENSIONS.md). Hand-written and
//! bounded: two sockets, requests up to `MAX_REQUEST` bytes, `Connection:
//! close` on every answer. Every endpoint is answered by building a
//! `everymesh_companion::Request`, running it through the same dispatch the
//! BLE link uses (`Companion::dispatch`) and rendering the `Response`s as
//! JSON; there is no second copy of the message logic here.

use alloc::string::String;
use alloc::vec::Vec;
use core::fmt::Write as _;

use everymesh_companion::{Mode, NodeId, Proto, Request, Response};
use everymesh_core::node::Node;
use everymesh_core::radio::RadioStats;
use smoltcp::iface::{SocketHandle, SocketSet};
use smoltcp::socket::tcp;

use crate::companion::{Companion, CompanionAction, ForeignSend};
use crate::ui::UiModel;
use crate::wifi::WifiStatus;

const PORT: u16 = 80;
const SOCKETS: usize = 2;
/// Request line + headers + body.
const MAX_REQUEST: usize = 2048;
const RX_BUF: usize = 2048;
const TX_BUF: usize = 4096;
/// A connection that has not finished within this time is dropped.
const CONN_TIMEOUT_MS: u64 = 10_000;

// ------------------------------------------------------------------ backend

/// Our own identities on the foreign networks (GET_IDENTITIES / IDENTITIES).
pub struct Identities {
    pub meshcore_pubkey: [u8; 32],
    pub meshcore_name: String,
    pub meshtastic_num: u32,
    pub meshtastic_long: String,
    pub meshtastic_short: String,
    pub meshtastic_pubkey: Vec<u8>,
}

/// What the HTTP layer needs from the firmware.
pub trait Backend {
    /// Run one companion request through the shared dispatch.
    fn request(&mut self, r: Request) -> Vec<Response>;
    /// GET_IDENTITIES. `None` answers 501.
    fn identities(&mut self) -> Option<Identities>;
    /// Firmware version string (e.g. "v0.2.0").
    fn firmware(&self) -> &str {
        ""
    }
    /// Board target slug matching release artifact names (e.g. "heltec-v3-esp32s3-sx1262").
    fn board(&self) -> &str {
        ""
    }
    /// Whether the flash partition table supports OTA updates.
    fn ota_supported(&mut self) -> bool {
        false
    }
    fn ota_begin(&mut self, _total: usize) -> Result<(), &'static str> {
        Err("OTA not supported on this board")
    }
    fn ota_write(&mut self, _chunk: &[u8]) -> Result<(), &'static str> {
        Err("OTA not supported on this board")
    }
    fn ota_finish(&mut self) -> Result<(&'static str, usize), &'static str> {
        Err("OTA not supported on this board")
    }
    fn ota_abort(&mut self) {}
    /// Start first-time Wi-Fi companion pairing (shows 6-digit PIN on OLED).
    fn wifi_pair_start(&mut self, _now_ms: u64) -> Result<(), &'static str> {
        Err("Wi-Fi pairing not supported")
    }
    /// Confirm 6-digit OLED PIN; returns (token_hex, node_name).
    fn wifi_pair_confirm(&mut self, _code: &str, _now_ms: u64) -> Result<(String, String), &'static str> {
        Err("Wi-Fi pairing not supported")
    }
    /// Check whether `X-EveryMesh-Token` matches this node's persistent token.
    fn wifi_auth_ok(&self, _token: &str) -> bool {
        false
    }
    /// Execute one raw companion Request frame over HTTP.
    fn wifi_companion_send(&mut self, _now_ms: u64, _raw: &[u8]) -> Result<Vec<u8>, &'static str> {
        Err("Wi-Fi companion not supported")
    }
    /// Drain queued unsolicited/deferred companion Response frames.
    fn wifi_companion_poll(&mut self, _now_ms: u64) -> Vec<u8> {
        Vec::new()
    }
}

/// The firmware-side backend: the BLE path's `Companion` plus the state its
/// handler reads. Actions and foreign sends are collected for the main loop,
/// which processes them exactly like those from BLE.
pub struct CompanionBackend<'a, F> {
    pub companion: &'a mut Companion,
    pub node: &'a mut Node,
    pub model: &'a UiModel,
    pub radio: &'a RadioStats,
    pub battery_mv: Option<u32>,
    pub uptime_s: u64,
    pub actions: Vec<CompanionAction>,
    pub sends: Vec<ForeignSend>,
    pub flash: &'a mut F,
    pub ota: &'a mut Option<crate::ota::OtaSession>,
    pub ota_reboot: bool,
    pub board: &'static str,
}

impl<'a, F> CompanionBackend<'a, F> {
    pub fn new(companion: &'a mut Companion, node: &'a mut Node, model: &'a UiModel, radio: &'a RadioStats, battery_mv: Option<u32>, uptime_s: u64, flash: &'a mut F, ota: &'a mut Option<crate::ota::OtaSession>, board: &'static str) -> Self {
        Self { companion, node, model, radio, battery_mv, uptime_s, actions: Vec::new(), sends: Vec::new(), flash, ota, ota_reboot: false, board }
    }
}

impl<F: embedded_storage::ReadStorage + embedded_storage::Storage> Backend for CompanionBackend<'_, F> {
    fn request(&mut self, r: Request) -> Vec<Response> {
        let (resps, action, send) = self.companion.dispatch(r, self.node, self.model, self.radio, self.battery_mv, self.uptime_s);
        if action != CompanionAction::None {
            self.actions.push(action);
        }
        if let Some(s) = send {
            self.sends.push(s);
        }
        resps
    }

    fn identities(&mut self) -> Option<Identities> {
        for r in self.request(Request::GetIdentities) {
            if let Response::Identities(i) = r {
                return Some(Identities { meshcore_pubkey: i.meshcore_public_key, meshcore_name: i.meshcore_name, meshtastic_num: i.meshtastic_num, meshtastic_long: i.meshtastic_long, meshtastic_short: i.meshtastic_short, meshtastic_pubkey: i.meshtastic_public_key });
            }
        }
        None
    }

    fn firmware(&self) -> &str {
        self.companion.firmware
    }

    fn board(&self) -> &str {
        self.board
    }

    fn ota_supported(&mut self) -> bool {
        crate::ota::OtaLayout::from_flash(self.flash).is_some()
    }

    fn ota_begin(&mut self, total: usize) -> Result<(), &'static str> {
        if self.ota.is_some() {
            return Err("OTA already in progress");
        }
        let s = crate::ota::OtaSession::begin(self.flash, total)?;
        *self.ota = Some(s);
        Ok(())
    }

    fn ota_write(&mut self, chunk: &[u8]) -> Result<(), &'static str> {
        let Some(s) = self.ota.as_mut() else {
            return Err("no active OTA session");
        };
        s.write(self.flash, chunk)
    }

    fn ota_finish(&mut self) -> Result<(&'static str, usize), &'static str> {
        let Some(s) = self.ota.take() else {
            return Err("no active OTA session");
        };
        let res = s.finish(self.flash)?;
        self.ota_reboot = true;
        Ok(res)
    }

    fn ota_abort(&mut self) {
        if self.ota.take().is_some() {
            println!("ota: aborted");
        }
    }

    fn wifi_pair_start(&mut self, now_ms: u64) -> Result<(), &'static str> {
        let pin = self.companion.wifi_pair_start(self.node, now_ms);
        println!("wifi-pair: PIN generated (shown on OLED, {:06})", pin);
        Ok(())
    }

    fn wifi_pair_confirm(&mut self, code: &str, now_ms: u64) -> Result<(String, String), &'static str> {
        let token = self.companion.wifi_pair_confirm(self.node, code, now_ms)?;
        println!("wifi-pair: paired successfully");
        Ok((token, String::from(self.model.name.as_str())))
    }

    fn wifi_auth_ok(&self, token: &str) -> bool {
        let expected = self.companion.wifi_token_hex(self.node);
        !token.is_empty() && token.len() == expected.len() && token.eq_ignore_ascii_case(&expected)
    }

    fn wifi_companion_send(&mut self, now_ms: u64, raw: &[u8]) -> Result<Vec<u8>, &'static str> {
        let (bytes, action, send) = self.companion.dispatch_wifi_raw(raw, now_ms, self.node, self.model, self.radio, self.battery_mv, self.uptime_s, 3072)?;
        if action != CompanionAction::None {
            self.actions.push(action);
        }
        if let Some(s) = send {
            self.sends.push(s);
        }
        Ok(bytes)
    }

    fn wifi_companion_poll(&mut self, now_ms: u64) -> Vec<u8> {
        self.companion.wifi_touch(now_ms);
        self.companion.take_wifi_outgoing(3072)
    }
}

// ------------------------------------------------------------------ server

#[derive(Clone, Copy, PartialEq, Eq)]
enum Phase {
    Reading,
    OtaBody { remaining: usize },
    Writing,
    Closing,
}

struct Conn {
    handle: SocketHandle,
    phase: Phase,
    req: Vec<u8>,
    resp: Vec<u8>,
    sent: usize,
    since: u64,
}

impl Conn {
    fn reset(&mut self) {
        self.phase = Phase::Reading;
        self.req = Vec::new();
        self.resp = Vec::new();
        self.sent = 0;
        self.since = 0;
    }
}

pub struct HttpServer {
    conns: Vec<Conn>,
}

impl HttpServer {
    pub fn new(sockets: &mut SocketSet<'static>) -> Self {
        let mut conns = Vec::new();
        for _ in 0..SOCKETS {
            let s = tcp::Socket::new(tcp::SocketBuffer::new(alloc::vec![0; RX_BUF]), tcp::SocketBuffer::new(alloc::vec![0; TX_BUF]));
            let handle = sockets.add(s);
            conns.push(Conn { handle, phase: Phase::Reading, req: Vec::new(), resp: Vec::new(), sent: 0, since: 0 });
        }
        Self { conns }
    }

    pub fn abort_all(&mut self, sockets: &mut SocketSet<'static>) {
        for c in self.conns.iter_mut() {
            sockets.get_mut::<tcp::Socket>(c.handle).abort();
            c.reset();
        }
    }

    /// One pass over the sockets. Returns true if anything was queued for
    /// sending.
    pub fn serve(&mut self, sockets: &mut SocketSet<'static>, now: u64, wifi: &WifiStatus, backend: &mut dyn Backend) -> bool {
        let mut work = false;
        for c in self.conns.iter_mut() {
            let s = sockets.get_mut::<tcp::Socket>(c.handle);
            if !s.is_open() {
                c.reset();
                let _ = s.listen(PORT);
                continue;
            }
            if !s.is_active() {
                continue; // listening
            }
            if c.since == 0 {
                c.since = now.max(1);
            }
            if now.saturating_sub(c.since) > CONN_TIMEOUT_MS {
                if matches!(c.phase, Phase::OtaBody { .. }) {
                    backend.ota_abort();
                }
                s.abort();
                c.reset();
                continue;
            }
            match c.phase {
                Phase::Reading => {
                    // Wait for the 3-way handshake to finish before checking may_recv()
                    // (in SynReceived, may_recv() is false and would prematurely close).
                    if s.state() == tcp::State::SynReceived {
                        continue;
                    }
                    let mut tmp = [0u8; 256];
                    while s.can_recv() && c.req.len() < MAX_REQUEST {
                        let room = (MAX_REQUEST - c.req.len()).min(tmp.len());
                        match s.recv_slice(&mut tmp[..room]) {
                            Ok(0) | Err(_) => break,
                            Ok(n) => c.req.extend_from_slice(&tmp[..n]),
                        }
                    }
                    // Check for streaming POST /api/ota before regular size-capped parse.
                    if let Some((content_length, body_start)) = parse_ota_header(&c.req) {
                        if content_length == 0 {
                            c.resp = ota_error(400, "missing or zero Content-Length");
                        } else if let Err(e) = backend.ota_begin(content_length) {
                            c.resp = ota_error(400, e);
                        } else {
                            let extra_len = (c.req.len() - body_start).min(content_length);
                            let write_res = if extra_len > 0 { backend.ota_write(&c.req[body_start..body_start + extra_len]) } else { Ok(()) };
                            c.req = Vec::new();
                            if let Err(e) = write_res {
                                backend.ota_abort();
                                c.resp = ota_error(400, e);
                            } else {
                                let rem = content_length - extra_len;
                                if rem == 0 {
                                    c.resp = finish_ota(backend);
                                } else {
                                    c.phase = Phase::OtaBody { remaining: rem };
                                    c.since = now.max(1);
                                    continue;
                                }
                            }
                        }
                        c.req = Vec::new();
                        c.phase = Phase::Writing;
                        c.sent = 0;
                        work |= send_more(s, c);
                        continue;
                    }
                    match parse(&c.req) {
                        Parse::Incomplete if c.req.len() >= MAX_REQUEST => {
                            c.resp = reply(413, "application/json", br#"{"error":"request too large"}"#);
                        }
                        Parse::Incomplete => {
                            if !s.may_recv() {
                                s.close();
                                c.phase = Phase::Closing;
                            }
                            continue;
                        }
                        Parse::Bad => c.resp = reply(400, "application/json", br#"{"error":"bad request"}"#),
                        Parse::Done(r) => c.resp = route(&r, now, wifi, backend),
                    }
                    c.req = Vec::new();
                    c.phase = Phase::Writing;
                    c.sent = 0;
                    work |= send_more(s, c);
                }
                Phase::OtaBody { mut remaining } => {
                    let mut tmp = [0u8; 512];
                    let mut budget = 4096usize;
                    let mut failed: Option<&'static str> = None;
                    while s.can_recv() && remaining > 0 && budget > 0 {
                        let want = remaining.min(tmp.len()).min(budget);
                        match s.recv_slice(&mut tmp[..want]) {
                            Ok(0) | Err(_) => break,
                            Ok(n) => {
                                c.since = now.max(1);
                                remaining -= n;
                                budget -= n;
                                if let Err(e) = backend.ota_write(&tmp[..n]) {
                                    failed = Some(e);
                                    break;
                                }
                            }
                        }
                    }
                    if let Some(e) = failed {
                        backend.ota_abort();
                        c.resp = ota_error(400, e);
                        c.phase = Phase::Writing;
                        c.sent = 0;
                        work |= send_more(s, c);
                    } else if remaining == 0 {
                        c.resp = finish_ota(backend);
                        c.phase = Phase::Writing;
                        c.sent = 0;
                        work |= send_more(s, c);
                    } else if !s.may_recv() && !s.can_recv() {
                        backend.ota_abort();
                        s.close();
                        c.phase = Phase::Closing;
                    } else {
                        c.phase = Phase::OtaBody { remaining };
                    }
                }
                Phase::Writing => work |= send_more(s, c),
                Phase::Closing => {
                    // Our FIN is out; once the peer closed too, free the socket
                    // instead of sitting in TIME-WAIT (we only have two).
                    if matches!(s.state(), tcp::State::TimeWait | tcp::State::Closed) {
                        s.abort();
                        c.reset();
                    }
                }
            }
        }
        work
    }
}

fn send_more(s: &mut tcp::Socket, c: &mut Conn) -> bool {
    let mut work = false;
    if c.sent < c.resp.len() && s.can_send() {
        if let Ok(n) = s.send_slice(&c.resp[c.sent..]) {
            c.sent += n;
            work = n > 0;
        }
    }
    if c.sent >= c.resp.len() {
        c.resp = Vec::new();
        s.close();
        c.phase = Phase::Closing;
        work = true;
    }
    work
}

// ------------------------------------------------------------------ parsing

struct HttpRequest<'a> {
    method: &'a str,
    path: &'a str,
    query: &'a str,
    token: &'a str,
    body: &'a [u8],
}

enum Parse<'a> {
    Incomplete,
    Bad,
    Done(HttpRequest<'a>),
}

fn parse_ota_header(buf: &[u8]) -> Option<(usize, usize)> {
    let hend = find(buf, b"\r\n\r\n")?;
    let head = core::str::from_utf8(&buf[..hend]).ok()?;
    let mut lines = head.split("\r\n");
    let mut first = lines.next()?.split(' ');
    let method = first.next()?;
    let target = first.next()?;
    let path = target.split_once('?').map_or(target, |(p, _)| p);
    if method != "POST" || path != "/api/ota" {
        return None;
    }
    let mut content_length = 0usize;
    for l in lines {
        if let Some((k, v)) = l.split_once(':') {
            if k.trim().eq_ignore_ascii_case("content-length") {
                content_length = v.trim().parse().unwrap_or(0);
            }
        }
    }
    Some((content_length, hend + 4))
}

fn ota_error(code: u16, msg: &str) -> Vec<u8> {
    let mut o = String::from(r#"{"ok":false,"error":"#);
    jstr(&mut o, msg);
    o.push('}');
    json(code, o)
}

fn finish_ota(backend: &mut dyn Backend) -> Vec<u8> {
    match backend.ota_finish() {
        Ok((slot, bytes)) => {
            let mut o = String::new();
            let _ = write!(o, r#"{{"ok":true,"rebooting":true,"slot":"{}","bytes":{}}}"#, slot, bytes);
            json(200, o)
        }
        Err(e) => ota_error(500, e),
    }
}

fn find(h: &[u8], n: &[u8]) -> Option<usize> {
    h.windows(n.len()).position(|w| w == n)
}

fn parse(buf: &[u8]) -> Parse<'_> {
    let Some(hend) = find(buf, b"\r\n\r\n") else {
        return Parse::Incomplete;
    };
    let Ok(head) = core::str::from_utf8(&buf[..hend]) else {
        return Parse::Bad;
    };
    let mut lines = head.split("\r\n");
    let mut first = lines.next().unwrap_or("").split(' ');
    let (Some(method), Some(target)) = (first.next(), first.next()) else {
        return Parse::Bad;
    };
    let mut content_length = 0usize;
    let mut token: &str = "";
    for l in lines {
        if let Some((k, v)) = l.split_once(':') {
            let kt = k.trim();
            if kt.eq_ignore_ascii_case("content-length") {
                match v.trim().parse() {
                    Ok(n) => content_length = n,
                    Err(_) => return Parse::Bad,
                }
            } else if kt.eq_ignore_ascii_case("x-everymesh-token") {
                token = v.trim();
            }
        }
    }
    let body_start = hend + 4;
    if body_start + content_length > MAX_REQUEST {
        return Parse::Incomplete; // reported as 413 once the buffer is full
    }
    if buf.len() < body_start + content_length {
        return Parse::Incomplete;
    }
    let (path, query) = target.split_once('?').unwrap_or((target, ""));
    Parse::Done(HttpRequest { method, path, query, token, body: &buf[body_start..body_start + content_length] })
}

fn query_param<'a>(q: &'a str, key: &str) -> Option<&'a str> {
    q.split('&').find_map(|kv| {
        let (k, v) = kv.split_once('=').unwrap_or((kv, ""));
        (k == key).then_some(v)
    })
}

// ------------------------------------------------------------------ responses

fn reason(code: u16) -> &'static str {
    match code {
        200 => "OK",
        204 => "No Content",
        400 => "Bad Request",
        401 => "Unauthorized",
        403 => "Forbidden",
        404 => "Not Found",
        405 => "Method Not Allowed",
        413 => "Payload Too Large",
        500 => "Internal Server Error",
        501 => "Not Implemented",
        _ => "Error",
    }
}

fn reply(code: u16, ctype: &str, body: &[u8]) -> Vec<u8> {
    let mut h = String::with_capacity(240 + body.len());
    let _ = write!(
        h,
        "HTTP/1.1 {} {}\r\nContent-Type: {}\r\nContent-Length: {}\r\nAccess-Control-Allow-Origin: *\r\nAccess-Control-Allow-Methods: GET, POST, OPTIONS\r\nAccess-Control-Allow-Headers: Content-Type, X-EveryMesh-Token\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n",
        code,
        reason(code),
        ctype,
        body.len()
    );
    let mut v = h.into_bytes();
    v.extend_from_slice(body);
    v
}

fn json(code: u16, body: String) -> Vec<u8> {
    reply(code, "application/json; charset=utf-8", body.as_bytes())
}

fn route(r: &HttpRequest, now_ms: u64, wifi: &WifiStatus, b: &mut dyn Backend) -> Vec<u8> {
    if r.path != "/api/companion/poll" {
        println!("http: {} {}", r.method, r.path);
    }
    if r.method == "OPTIONS" {
        return reply(204, "text/plain", b"");
    }
    let get = r.method == "GET";
    let post = r.method == "POST";
    match r.path {
        "/" | "/index.html" if get => reply(200, "text/html; charset=utf-8", INDEX_HTML.as_bytes()),
        "/api/status" if get => api_status(wifi, b),
        "/api/identities" if get => api_identities(b),
        "/api/messages" if get => api_messages(query_param(r.query, "after").and_then(|v| v.parse().ok()).unwrap_or(0), b),
        "/api/nodes" if get => api_nodes(b),
        "/api/send" if post => api_send(r.body, b),
        "/api/pair/start" if post => api_pair_start(now_ms, b),
        "/api/pair/confirm" if post => api_pair_confirm(r.body, now_ms, b),
        "/api/companion" if post => api_companion_send(r.token, r.body, now_ms, b),
        "/api/companion/poll" if get => api_companion_poll(r.token, now_ms, b),
        "/" | "/index.html" | "/api/status" | "/api/identities" | "/api/messages" | "/api/nodes" | "/api/send" | "/api/ota" | "/api/pair/start" | "/api/pair/confirm" | "/api/companion" | "/api/companion/poll" => json(405, String::from(r#"{"error":"method not allowed"}"#)),
        _ => json(404, String::from(r#"{"error":"not found"}"#)),
    }
}

fn api_pair_start(now_ms: u64, b: &mut dyn Backend) -> Vec<u8> {
    match b.wifi_pair_start(now_ms) {
        Ok(()) => json(200, String::from(r#"{"ok":true,"expires_s":60}"#)),
        Err(e) => ota_error(501, e),
    }
}

fn api_pair_confirm(body: &[u8], now_ms: u64, b: &mut dyn Backend) -> Vec<u8> {
    let Ok(text) = core::str::from_utf8(body) else {
        return ota_error(400, "body is not UTF-8");
    };
    let Some(Json::Str(code)) = json_field(text, "code") else {
        return ota_error(400, "missing code");
    };
    match b.wifi_pair_confirm(&code, now_ms) {
        Ok((token, name)) => {
            let mut o = String::from(r#"{"ok":true,"token":"#);
            jstr(&mut o, &token);
            o.push_str(r#","name":"#);
            jstr(&mut o, &name);
            o.push('}');
            json(200, o)
        }
        Err(e) => ota_error(403, e),
    }
}

fn api_companion_send(token: &str, body: &[u8], now_ms: u64, b: &mut dyn Backend) -> Vec<u8> {
    if !b.wifi_auth_ok(token) {
        return ota_error(401, "pairing required");
    }
    match b.wifi_companion_send(now_ms, body) {
        Ok(bytes) => reply(200, "application/octet-stream", &bytes),
        Err(e) => ota_error(400, e),
    }
}

fn api_companion_poll(token: &str, now_ms: u64, b: &mut dyn Backend) -> Vec<u8> {
    if !b.wifi_auth_ok(token) {
        return ota_error(401, "pairing required");
    }
    let bytes = b.wifi_companion_poll(now_ms);
    reply(200, "application/octet-stream", &bytes)
}

fn mode_name(m: Mode) -> &'static str {
    match m {
        Mode::MeshCore => "meshcore",
        Mode::Meshtastic => "meshtastic",
        // The native mode is gone, 0 is treated as scan.
        Mode::Scan | Mode::Native => "scan",
    }
}

fn api_status(wifi: &WifiStatus, b: &mut dyn Backend) -> Vec<u8> {
    let Some(st) = b.request(Request::GetStatus).into_iter().find_map(|r| if let Response::Status(s) = r { Some(s) } else { None }) else {
        return json(500, String::from(r#"{"error":"no status"}"#));
    };
    let mut o = String::with_capacity(280);
    let _ = write!(o, r#"{{"mode":"{}","firmware":"#, mode_name(st.mode));
    jstr(&mut o, b.firmware());
    o.push_str(r#","board":"#);
    jstr(&mut o, b.board());
    let _ = write!(o, r#","ota":{},"uptime_s":{},"rx":{},"tx":{},"battery_mv":{},"wifi":{{"state":"{}","ssid":"#, b.ota_supported(), st.uptime_s, st.rx_frames, st.tx_frames, st.battery_mv, wifi.state_name());
    jstr(&mut o, &wifi.ssid);
    o.push_str(r#","ip":"#);
    match wifi.ip {
        Some(a) => {
            let _ = write!(o, r#""{}.{}.{}.{}""#, a[0], a[1], a[2], a[3]);
        }
        None => o.push_str("null"),
    }
    let _ = write!(o, r#","rssi":{}}}}}"#, wifi.rssi);
    json(200, o)
}

fn api_identities(b: &mut dyn Backend) -> Vec<u8> {
    let Some(i) = b.identities() else {
        return json(501, String::from(r#"{"error":"identities not available yet"}"#));
    };
    let mut o = String::with_capacity(256);
    o.push_str(r#"{"meshcore":{"public_key":""#);
    hex(&mut o, &i.meshcore_pubkey);
    o.push_str(r#"","name":"#);
    jstr(&mut o, &i.meshcore_name);
    let _ = write!(o, r#"}},"meshtastic":{{"num":{},"id":"!{:08x}","long_name":"#, i.meshtastic_num, i.meshtastic_num);
    jstr(&mut o, &i.meshtastic_long);
    o.push_str(r#","short_name":"#);
    jstr(&mut o, &i.meshtastic_short);
    o.push_str(r#","public_key":""#);
    for b in i.meshtastic_pubkey.iter() {
        let _ = write!(o, "{:02x}", b);
    }
    o.push('"');
    o.push_str("}}");
    json(200, o)
}

fn api_messages(after: u32, b: &mut dyn Backend) -> Vec<u8> {
    let mut msgs: Vec<everymesh_companion::Message> = b.request(Request::GetMessages { after_seq: after }).into_iter().filter_map(|r| if let Response::Message(m) = r { Some(m) } else { None }).collect();
    msgs.sort_by_key(|m| m.seq);
    let mut last = after;
    let mut o = String::with_capacity(64 + msgs.len() * 220);
    o.push_str(r#"{"messages":["#);
    for (i, m) in msgs.iter().enumerate() {
        last = last.max(m.seq);
        if i > 0 {
            o.push(',');
        }
        let _ = write!(o, r#"{{"seq":{},"network":"{}","from":"#, m.seq, network(&m.from));
        node_id(&mut o, &m.from);
        o.push_str(r#","from_name":"#);
        jstr(&mut o, &m.from_name);
        o.push_str(r#","channel":"#);
        jstr(&mut o, &m.channel);
        o.push_str(r#","text":"#);
        jstr(&mut o, &m.text);
        let _ = write!(o, r#","rssi":{},"snr":{},"hops":{},"age_s":{}}}"#, m.rssi_dbm, m.snr_q as f32 / 4.0, m.hops, m.age_s);
    }
    let _ = write!(o, r#"],"last_seq":{}}}"#, last);
    json(200, o)
}

fn api_nodes(b: &mut dyn Backend) -> Vec<u8> {
    let resps = b.request(Request::GetNodes);
    let mut o = String::with_capacity(32 + resps.len() * 140);
    o.push_str(r#"{"nodes":["#);
    let mut first = true;
    for r in resps {
        if let Response::Node(n) = r {
            if !first {
                o.push(',');
            }
            first = false;
            let _ = write!(o, r#"{{"network":"{}","id":"#, network(&n.id));
            node_id(&mut o, &n.id);
            o.push_str(r#","name":"#);
            jstr(&mut o, &n.name);
            let _ = write!(o, r#","rssi":{},"snr":{},"last_seen_s":{}}}"#, n.rssi_dbm, n.snr_q as f32 / 4.0, n.last_seen_s);
        }
    }
    o.push_str("]}");
    json(200, o)
}

fn send_error(msg: &str) -> Vec<u8> {
    let mut o = String::from(r#"{"ok":false,"error":"#);
    jstr(&mut o, msg);
    o.push('}');
    json(200, o)
}

fn api_send(body: &[u8], b: &mut dyn Backend) -> Vec<u8> {
    let Ok(body) = core::str::from_utf8(body) else {
        return send_error("body is not UTF-8");
    };
    let proto = match json_field(body, "network") {
        Some(Json::Str(s)) if s == "meshtastic" => Proto::Meshtastic,
        Some(Json::Str(s)) if s == "meshcore" => Proto::MeshCore,
        _ => return send_error("network must be \"meshtastic\" or \"meshcore\""),
    };
    let text = match json_field(body, "text") {
        Some(Json::Str(s)) if !s.is_empty() && s.len() <= 255 => s,
        Some(Json::Str(_)) => return send_error("text must be 1..255 bytes"),
        _ => return send_error("missing text"),
    };
    let to = match json_field(body, "to") {
        None | Some(Json::Null) => NodeId::Broadcast(proto),
        Some(Json::Str(s)) => match parse_id(proto, &s) {
            Some(id) => id,
            None => return send_error("bad destination id"),
        },
        Some(Json::Other) => return send_error("to must be a string or null"),
    };
    for r in b.request(Request::SendText { to, reliability: 1, text }) {
        match r {
            Response::SendResult { handle, accepted: true, .. } => {
                let mut o = String::new();
                let _ = write!(o, r#"{{"ok":true,"handle":{}}}"#, handle);
                return json(200, o);
            }
            Response::SendResult { reason, .. } => {
                let mut o = String::new();
                let _ = write!(o, "rejected (reason {})", reason);
                return send_error(&o);
            }
            Response::Error { text, .. } => return send_error(&text),
            _ => {}
        }
    }
    send_error("no result")
}

/// Meshtastic "!hex8" (or bare hex / decimal), MeshCore hex public key or prefix.
fn parse_id(proto: Proto, s: &str) -> Option<NodeId> {
    let s = s.trim();
    match proto {
        Proto::Meshtastic => {
            let n = if let Some(h) = s.strip_prefix('!') {
                u32::from_str_radix(h, 16).ok()?
            } else {
                s.parse().ok().or_else(|| u32::from_str_radix(s, 16).ok())?
            };
            Some(NodeId::Meshtastic(n))
        }
        Proto::MeshCore => {
            if s.is_empty() || s.len() % 2 != 0 || s.len() > 64 {
                return None;
            }
            let mut v = Vec::with_capacity(s.len() / 2);
            for i in (0..s.len()).step_by(2) {
                v.push(u8::from_str_radix(s.get(i..i + 2)?, 16).ok()?);
            }
            Some(NodeId::MeshCore(v))
        }
        _ => None,
    }
}

fn network(id: &NodeId) -> &'static str {
    match id.proto() {
        Proto::Meshtastic => "meshtastic",
        Proto::MeshCore => "meshcore",
        Proto::EveryMesh => "everymesh",
        Proto::Unknown => "unknown",
    }
}

/// JSON string for a node id (null for a broadcast).
fn node_id(o: &mut String, id: &NodeId) {
    match id {
        NodeId::Meshtastic(n) => {
            let _ = write!(o, r#""!{:08x}""#, n);
        }
        NodeId::MeshCore(k) => {
            o.push('"');
            hex(o, k);
            o.push('"');
        }
        NodeId::EveryMesh(a) => {
            o.push('"');
            hex(o, a);
            o.push('"');
        }
        NodeId::Broadcast(_) => o.push_str("null"),
    }
}

fn hex(o: &mut String, b: &[u8]) {
    for x in b {
        let _ = write!(o, "{:02x}", x);
    }
}

/// Append `s` as a JSON string literal.
fn jstr(o: &mut String, s: &str) {
    o.push('"');
    for c in s.chars() {
        match c {
            '"' => o.push_str("\\\""),
            '\\' => o.push_str("\\\\"),
            '\n' => o.push_str("\\n"),
            '\r' => o.push_str("\\r"),
            '\t' => o.push_str("\\t"),
            c if (c as u32) < 0x20 => {
                let _ = write!(o, "\\u{:04x}", c as u32);
            }
            c => o.push(c),
        }
    }
    o.push('"');
}

// ------------------------------------------------------------------ tiny JSON reader

enum Json {
    Null,
    Str(String),
    Other,
}

/// Value of a top-level-ish `"key": value` in a flat JSON object. Enough for
/// the /api/send body; strings inside values cannot fake a key because their
/// quotes are escaped.
fn json_field(body: &str, key: &str) -> Option<Json> {
    let b = body.as_bytes();
    let mut from = 0;
    while let Some(p) = body[from..].find('"').map(|p| p + from) {
        // Read the string starting at p.
        let (s, end) = json_string(b, p)?;
        let mut i = end;
        while i < b.len() && b[i].is_ascii_whitespace() {
            i += 1;
        }
        if i < b.len() && b[i] == b':' {
            i += 1;
            while i < b.len() && b[i].is_ascii_whitespace() {
                i += 1;
            }
            if s == key {
                return Some(if body[i..].starts_with("null") {
                    Json::Null
                } else if i < b.len() && b[i] == b'"' {
                    Json::Str(json_string(b, i)?.0)
                } else {
                    Json::Other
                });
            }
            // Skip a string value so its content is never read as a key.
            if i < b.len() && b[i] == b'"' {
                from = json_string(b, i)?.1;
                continue;
            }
        }
        from = end;
    }
    None
}

/// Decode the JSON string whose opening quote is at `start`; returns the
/// string and the index after the closing quote.
fn json_string(b: &[u8], start: usize) -> Option<(String, usize)> {
    let mut out: Vec<u8> = Vec::new();
    let mut i = start + 1;
    while i < b.len() {
        match b[i] {
            b'"' => return Some((String::from_utf8(out).ok()?, i + 1)),
            b'\\' => {
                i += 1;
                match *b.get(i)? {
                    b'n' => out.push(b'\n'),
                    b'r' => out.push(b'\r'),
                    b't' => out.push(b'\t'),
                    b'b' => out.push(8),
                    b'f' => out.push(12),
                    b'u' => {
                        let mut cp = hex4(b, i + 1)?;
                        i += 4;
                        if (0xD800..0xDC00).contains(&cp) && b.get(i + 1) == Some(&b'\\') && b.get(i + 2) == Some(&b'u') {
                            let lo = hex4(b, i + 3)?;
                            if (0xDC00..0xE000).contains(&lo) {
                                cp = 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00);
                                i += 6;
                            }
                        }
                        let c = char::from_u32(cp).unwrap_or('\u{FFFD}');
                        let mut tmp = [0u8; 4];
                        out.extend_from_slice(c.encode_utf8(&mut tmp).as_bytes());
                    }
                    c => out.push(c),
                }
            }
            c => out.push(c),
        }
        i += 1;
    }
    None
}

fn hex4(b: &[u8], at: usize) -> Option<u32> {
    let s = core::str::from_utf8(b.get(at..at + 4)?).ok()?;
    u32::from_str_radix(s, 16).ok()
}

// ------------------------------------------------------------------ test page

const INDEX_HTML: &str = r#"<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>EveryMesh</title>
<style>body{font:15px system-ui,sans-serif;margin:0 auto;max-width:640px;padding:12px}#st{color:#666;font-size:13px}.m{border-bottom:1px solid #ddd;padding:6px 0}.h{color:#666;font-size:12px}form{display:flex;gap:6px;flex-wrap:wrap;margin:10px 0}input[name=text]{flex:1;min-width:160px}</style></head><body>
<h3>EveryMesh</h3><div id="st">...</div>
<form id="f"><select name="network"><option>meshcore</option><option>meshtastic</option></select><input name="to" placeholder="to (empty = channel)" size="12"><input name="text" placeholder="message" maxlength="200"><button>Send</button></form>
<div id="r"></div>
<details style="margin:10px 0"><summary>Firmware update (OTA)</summary><div style="display:flex;gap:6px;align-items:center;margin-top:6px"><input type="file" id="fw" accept=".bin"><button id="ub">Upload</button><span id="us"></span></div></details>
<div id="ms"></div>
<script>
let last=0;const ms=document.getElementById('ms');
function esc(s){return String(s).replace(/[&<>"]/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]))}
async function st(){try{const s=await (await fetch('/api/status')).json();document.getElementById('st').textContent=`${s.firmware||''} · mode ${s.mode} · up ${s.uptime_s}s · rx ${s.rx} tx ${s.tx} · wifi ${s.wifi.ssid} ${s.wifi.ip} ${s.wifi.rssi} dBm`}catch(e){}}
async function poll(){try{const j=await (await fetch('/api/messages?after='+last)).json();for(const m of j.messages){const d=document.createElement('div');d.className='m';d.innerHTML=`<div class="h">#${m.seq} ${esc(m.network)} ${esc(m.channel)} · ${esc(m.from_name||m.from||'')} · ${m.rssi} dBm · ${m.age_s}s ago</div>${esc(m.text)}`;ms.prepend(d)}last=j.last_seq}catch(e){}}
document.getElementById('f').onsubmit=async e=>{e.preventDefault();const f=e.target;const b={network:f.network.value,to:f.to.value||null,text:f.text.value};const r=await (await fetch('/api/send',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(b)})).json();document.getElementById('r').textContent=r.ok?'sent #'+r.handle:'error: '+r.error;if(r.ok)f.text.value=''};
document.getElementById('ub').onclick=async()=>{const f=document.getElementById('fw').files[0];const us=document.getElementById('us');if(!f){us.textContent='Choose a .bin file';return}us.textContent='Uploading...';try{const r=await (await fetch('/api/ota',{method:'POST',headers:{'Content-Type':'application/octet-stream'},body:f})).json();us.textContent=r.ok?'Updated ('+r.slot+'), rebooting...':'Error: '+r.error}catch(e){us.textContent='Error: '+e}};
st();poll();setInterval(poll,3000);setInterval(st,10000);
</script></body></html>"#;
