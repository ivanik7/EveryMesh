//! TRACEROUTE_APP (port 70), after the stock `TraceRouteModule`:
//!
//! * the initiator sends an empty `RouteDiscovery` to the target with
//!   `want_response` (and `want_ack`, like `startTraceRoute`), hop limit =
//!   the configured default (3);
//! * every node that handles the packet (relay, destination, initiator) runs
//!   `alterReceivedProtobuf`: `insertUnknownHops` pads the route with
//!   `0xFFFFFFFF` / `INT8_MIN` up to the hops the header says were taken,
//!   then `appendMyIDandSNR` adds `(int8)(rx_snr * 4)` and, unless the
//!   packet is addressed to it, its own node number. Requests
//!   (`request_id == 0`) fill `route` / `snr_towards`, responses
//!   `route_back` / `snr_back`;
//! * a relay re-encodes the altered `Data` and re-encrypts it with the same
//!   channel (same `from` / `id`, so the nonce is unchanged); traceroute is
//!   never PKI (`perhapsEncode` excludes the port);
//! * the destination answers (`allocReply` + `setReplyTo`) with the altered
//!   `RouteDiscovery`, `request_id` = the request id, same channel,
//!   `getHopLimitForResponse`, `want_ack` copied from the request, no
//!   `want_response`; that reply replaces the ACK. Multi-hop broadcast
//!   requests are ignored.

use alloc::vec::Vec;

use super::header::{is_broadcast, PacketHeader, BROADCAST, HEADER_LEN, HOP_RELIABLE, MAX_FRAME_LEN};
use super::proto::{Data, RouteDiscovery, BITFIELD_WANT_RESPONSE, ROUTE_SIZE, SNR_UNKNOWN};
use super::{crypto, ports, router, try_decrypt, Decrypted, MeshtasticAdapter, ResolvedChannel};
use crate::adapter::{AdapterError, OutboundFrame, ProtocolContext};

/// Hop limit of a traceroute request (stock: the configured
/// `lora.hop_limit`, default 3).
pub const DEFAULT_HOP_LIMIT: u8 = HOP_RELIABLE;

/// A route entry the header says was taken but nobody recorded (a node
/// that could not decrypt the packet).
pub const UNKNOWN_HOP: u32 = BROADCAST;

/// `(int8_t)(snr * 4)`: SNR in quarter dB, truncated towards zero.
pub fn snr_q(snr_db: f32) -> i8 {
    (snr_db * 4.0) as i8
}

/// `getHopsAway`: hops taken so far, `None` when the header cannot tell
/// (`hop_start` 0 from old firmware, or `hop_start < hop_limit`).
pub fn hops_taken(h: &PacketHeader) -> Option<u8> {
    if h.hop_start == 0 || h.hop_start < h.hop_limit {
        None
    } else {
        Some(h.hop_start - h.hop_limit)
    }
}

fn lists(rd: &mut RouteDiscovery, towards: bool) -> (&mut Vec<u32>, &mut Vec<i8>) {
    if towards {
        (&mut rd.route, &mut rd.snr_towards)
    } else {
        (&mut rd.route_back, &mut rd.snr_back)
    }
}

/// `insertUnknownHops`.
pub fn insert_unknown_hops(rd: &mut RouteDiscovery, hops_taken: Option<u8>, towards: bool) {
    let Some(taken) = hops_taken else { return };
    let (route, snr) = lists(rd, towards);
    while route.len() < taken as usize && route.len() < ROUTE_SIZE {
        route.push(UNKNOWN_HOP);
    }
    while snr.len() < route.len() && snr.len() < ROUTE_SIZE {
        snr.push(SNR_UNKNOWN);
    }
}

/// `appendMyIDandSNR`.
pub fn append_hop(rd: &mut RouteDiscovery, our_num: u32, snr_q: i8, towards: bool, snr_only: bool) {
    let (route, snr) = lists(rd, towards);
    if snr.len() < ROUTE_SIZE {
        snr.push(snr_q);
    }
    if !snr_only && route.len() < ROUTE_SIZE {
        route.push(our_num);
    }
}

/// A decrypted traceroute packet.
#[derive(Clone, Debug)]
pub struct Traceroute {
    pub header: PacketHeader,
    pub data: Data,
    pub rd: RouteDiscovery,
    /// The channel it was encrypted with; `None` for PKI.
    pub channel: Option<ResolvedChannel>,
}

impl Traceroute {
    /// Decrypt `frame` with the context's keys; `None` unless it is a
    /// TRACEROUTE_APP packet with a valid `RouteDiscovery`.
    pub fn decode(frame: &[u8], ctx: &ProtocolContext) -> Option<Self> {
        let (header, payload) = PacketHeader::parse(frame).ok()?;
        let (data, channel) = match try_decrypt(&header, payload, ctx).ok()? {
            Decrypted::Psk { channel, data } => (data, Some(channel)),
            Decrypted::Pki { data } => (data, None),
        };
        if data.portnum != ports::TRACEROUTE_APP {
            return None;
        }
        let rd = RouteDiscovery::decode(&data.payload).ok()?;
        Some(Self { header, data, rd, channel })
    }

    /// A request (towards the destination) rather than a response.
    pub fn is_request(&self) -> bool {
        self.data.request_id == 0
    }

    /// `alterReceivedProtobuf` as done by the node `our_num` that received
    /// this packet with `snr_db`.
    pub fn alter_received(&mut self, our_num: u32, snr_db: f32) {
        let towards = self.is_request();
        insert_unknown_hops(&mut self.rd, hops_taken(&self.header), towards);
        append_hop(&mut self.rd, our_num, snr_q(snr_db), towards, self.header.to == our_num);
        self.data.payload = self.rd.encode();
    }
}

/// The traceroute-aware version of a relay: `relay` is the rebroadcast the
/// router built from `received` (header already rewritten: hop limit,
/// relay byte, next hop); when `received` is a traceroute we can decrypt,
/// the payload is replaced by the altered `RouteDiscovery`, re-encrypted
/// with the same channel. `None` means "relay `relay` unchanged" (not a
/// traceroute, or no key, as stock relays undecodable packets untouched).
pub fn alter_relay(received: &[u8], relay: &[u8], our_num: u32, snr_db: f32, ctx: &ProtocolContext) -> Option<Vec<u8>> {
    if relay.len() < HEADER_LEN {
        return None;
    }
    let mut t = Traceroute::decode(received, ctx)?;
    let channel = t.channel.clone()?;
    t.alter_received(our_num, snr_db);
    let plain = t.data.encode();
    if plain.len() + HEADER_LEN > MAX_FRAME_LEN {
        return None;
    }
    let body = crypto::psk_crypt(&channel.key, t.header.from, t.header.id, &plain).ok()?;
    let mut out = Vec::with_capacity(HEADER_LEN + body.len());
    out.extend_from_slice(&relay[..HEADER_LEN]);
    out.extend_from_slice(&body);
    Some(out)
}

/// The stock destination reply to a traceroute request in `received`
/// (heard with `snr_db`), or `None` when we should not answer: not a
/// request with `want_response`, from us, not for us, a multi-hop
/// broadcast, or undecodable. The frame id comes from `ctx.random[0..4]`.
pub fn reply(received: &[u8], our_num: u32, snr_db: f32, ctx: &ProtocolContext) -> Option<OutboundFrame> {
    let mut t = Traceroute::decode(received, ctx)?;
    let h = t.header;
    if !t.is_request() || !t.data.want_response || h.from == our_num {
        return None;
    }
    if h.to != our_num && !(is_broadcast(h.to) && h.hop_limit >= h.hop_start) {
        return None;
    }
    t.alter_received(our_num, snr_db);
    let data = Data { portnum: ports::TRACEROUTE_APP, payload: t.rd.encode(), request_id: h.id, bitfield: Some(0), ..Default::default() };
    let channel = t.channel.as_ref().map(|c| c.name.clone());
    let hop = router::hop_limit_for_response(h.hop_start, h.hop_limit);
    MeshtasticAdapter::new().encode_data(h.from, &data, channel.as_deref(), hop, h.want_ack, ctx).ok()
}

/// A traceroute request from us to `to` (empty `RouteDiscovery`,
/// `want_response`, `want_ack`) on `channel` (None = primary) with
/// `hop_limit`. The packet id is `ctx.random[0..4]` (or 1).
pub fn request(to: u32, hop_limit: u8, channel: Option<&str>, ctx: &ProtocolContext) -> Result<OutboundFrame, AdapterError> {
    if to == 0 || is_broadcast(to) {
        return Err(AdapterError::Unsupported("traceroute to broadcast".into()));
    }
    let data = Data { portnum: ports::TRACEROUTE_APP, want_response: true, bitfield: Some(BITFIELD_WANT_RESPONSE), ..Default::default() };
    MeshtasticAdapter::new().encode_data(to, &data, channel, hop_limit, true, ctx)
}

/// A finished traceroute as the initiator sees it (what the stock app /
/// CLI print). SNRs are quarter dB, `i8::MIN` unknown; a hop of
/// [`UNKNOWN_HOP`] is a node that did not record itself.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TraceResult {
    /// Id of our request.
    pub request_id: u32,
    /// The node that answered.
    pub target: u32,
    /// Relays towards the target, then the target itself with the SNR it
    /// heard the last hop with.
    pub towards: Vec<(u32, i8)>,
    /// Relays on the way back, then us with the SNR we heard the response.
    pub back: Vec<(u32, i8)>,
}

/// A traceroute response addressed to us (heard with `snr_db`), as the
/// stock initiator completes it (`alterReceivedProtobuf` appends our SNR
/// to `snr_back`). `None` for anything else.
pub fn parse_response(frame: &[u8], our_num: u32, snr_db: f32, ctx: &ProtocolContext) -> Option<TraceResult> {
    let mut t = Traceroute::decode(frame, ctx)?;
    if t.is_request() || t.header.to != our_num {
        return None;
    }
    t.alter_received(our_num, snr_db);
    let snr = |v: &[i8], i: usize| v.get(i).copied().unwrap_or(SNR_UNKNOWN);
    let rd = &t.rd;
    let mut towards: Vec<(u32, i8)> = rd.route.iter().enumerate().map(|(i, &n)| (n, snr(&rd.snr_towards, i))).collect();
    towards.push((t.header.from, snr(&rd.snr_towards, rd.route.len())));
    let mut back: Vec<(u32, i8)> = rd.route_back.iter().enumerate().map(|(i, &n)| (n, snr(&rd.snr_back, i))).collect();
    back.push((our_num, snr(&rd.snr_back, rd.route_back.len())));
    Some(TraceResult { request_id: t.data.request_id, target: t.header.from, towards, back })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::adapter::LocalProtocolIdentity;
    use crate::meshtastic::{default_channel_key, expand_psk, profiles, router::Router};
    use crate::model::{IdentityRef, ProtocolId};

    const A: u32 = 0xA0A0_A0A1; // initiator
    const B: u32 = 0xB0B0_B0B2; // relay
    const C: u32 = 0xC0C0_C0C3; // relay
    const D: u32 = 0xD0D0_D0D4; // target

    fn ctx(node: u32, rnd: u8) -> ProtocolContext {
        let mut ctx = ProtocolContext::new(1000, 1_700_000_000, profiles::preset("LongFast", crate::profiles::Region::Eu868).unwrap());
        ctx.channels.push(default_channel_key());
        ctx.local = Some(LocalProtocolIdentity { protocol: ProtocolId::Meshtastic, id: IdentityRef::Meshtastic(node), display_name: "n".into(), short_name: "n".into(), secret: Vec::new() });
        ctx.random = [rnd; 32];
        ctx
    }

    fn plain(frame: &[u8]) -> (PacketHeader, Data) {
        let (h, body) = PacketHeader::parse(frame).unwrap();
        (h, Data::decode(&crypto::psk_crypt(&expand_psk(&[1]), h.from, h.id, body).unwrap()).unwrap())
    }

    fn lf() -> everymesh_core::radio::LoRaProfile {
        profiles::preset("LongFast", crate::profiles::Region::Eu868).unwrap()
    }

    /// The router's rebroadcast of `f` by `node`, altered for traceroute.
    fn relay_by(node: u32, f: &[u8], snr: f32) -> Vec<u8> {
        let mut r = Router::new(node, 8);
        let (relayed, _) = r.on_receive(f, &lf(), snr, 0, 0).relay.expect("relayed");
        let out = alter_relay(f, &relayed, node, snr, &ctx(node, 0)).expect("altered");
        // Header semantics are the router's: same from/id/flags, hop - 1.
        assert_eq!(&out[..HEADER_LEN], &relayed[..HEADER_LEN]);
        out
    }

    #[test]
    fn request_layout() {
        let f = request(D, DEFAULT_HOP_LIMIT, Some("LongFast"), &ctx(A, 0x42)).unwrap().bytes;
        let (h, d) = plain(&f);
        assert_eq!((h.to, h.from, h.id, h.hop_limit, h.hop_start, h.want_ack), (D, A, 0x4242_4242, 3, 3, true));
        assert_eq!(h.channel, 0x08);
        assert_eq!((d.portnum, d.want_response, d.bitfield, d.request_id), (70, true, Some(2), 0));
        assert!(d.payload.is_empty());
        // Data bytes as stock: portnum 70, want_response, bitfield 2.
        assert_eq!(d.encode(), [0x08, 0x46, 0x18, 0x01, 0x48, 0x02]);
        assert!(request(BROADCAST, 3, None, &ctx(A, 1)).is_err());
    }

    #[test]
    fn full_round_trip_through_two_relays() {
        // A -> B -> C -> D, then D -> C -> B -> A.
        let req = request(D, 3, None, &ctx(A, 0x11)).unwrap().bytes;
        let req_id = PacketHeader::parse_raw(&req).unwrap().id;
        let at_c = relay_by(B, &req, 6.25); // B heard A at 6.25 dB
        let (h, d) = plain(&at_c);
        assert_eq!((h.hop_limit, h.hop_start, h.id, h.from), (2, 3, req_id, A));
        assert_eq!(RouteDiscovery::decode(&d.payload).unwrap(), RouteDiscovery { route: alloc::vec![B], snr_towards: alloc::vec![25], ..Default::default() });
        assert!(d.want_response);
        let at_d = relay_by(C, &at_c, -3.5);
        // Not a request for B, C: no reply from them.
        assert!(reply(&at_c, C, 0.0, &ctx(C, 0)).is_none());
        // D answers.
        let resp = reply(&at_d, D, 2.0, &ctx(D, 0x22)).unwrap().bytes;
        let (h, d) = plain(&resp);
        assert_eq!((h.to, h.from, h.want_ack), (A, D, true));
        // hop_start 3, hop_limit 1 on arrival: 2 hops used -> getHopLimitForResponse = 3.
        assert_eq!((h.hop_limit, h.hop_start), (3, 3));
        assert_eq!((d.portnum, d.request_id, d.want_response, d.bitfield), (70, req_id, false, Some(0)));
        assert_eq!(RouteDiscovery::decode(&d.payload).unwrap(), RouteDiscovery { route: alloc::vec![B, C], snr_towards: alloc::vec![25, -14, 8], ..Default::default() });
        // Way back: C then B append to route_back.
        let back1 = relay_by(C, &resp, 1.0);
        let back2 = relay_by(B, &back1, -20.25);
        let (_, d) = plain(&back2);
        assert_eq!(RouteDiscovery::decode(&d.payload).unwrap().route_back, alloc::vec![C, B]);
        // The response is not ours to parse at B; A completes it.
        assert!(parse_response(&back2, B, 0.0, &ctx(B, 0)).is_none());
        let r = parse_response(&back2, A, 9.0, &ctx(A, 0)).unwrap();
        assert_eq!(r, TraceResult { request_id: req_id, target: D, towards: alloc::vec![(B, 25), (C, -14), (D, 8)], back: alloc::vec![(C, 4), (B, -81), (A, 36)] });
        // A request is not a response.
        assert!(parse_response(&req, D, 0.0, &ctx(D, 0)).is_none());
    }

    #[test]
    fn direct_trace_and_unknown_hops() {
        // Direct: D hears A, answers; A gets one entry each way.
        let req = request(D, 3, None, &ctx(A, 0x31)).unwrap().bytes;
        let resp = reply(&req, D, -7.0, &ctx(D, 0x32)).unwrap().bytes;
        // Hop limit for a 0-hop request: used 0 -> 0 + 2 < 3 -> 2.
        assert_eq!(PacketHeader::parse_raw(&resp).unwrap().hop_limit, 2);
        let r = parse_response(&resp, A, 5.5, &ctx(A, 0)).unwrap();
        assert_eq!((r.towards, r.back), (alloc::vec![(D, -28)], alloc::vec![(A, 22)]));

        // A hop that could not decrypt (hop_limit 3 -> 1 without entries):
        // padded with 0xFFFFFFFF / INT8_MIN like insertUnknownHops.
        let mut f = req.clone();
        f[12] = (f[12] & !0x07) | 1;
        let resp = reply(&f, D, 1.0, &ctx(D, 0x33)).unwrap().bytes;
        let (_, d) = plain(&resp);
        let rd = RouteDiscovery::decode(&d.payload).unwrap();
        assert_eq!(rd.route, alloc::vec![UNKNOWN_HOP, UNKNOWN_HOP]);
        assert_eq!(rd.snr_towards, alloc::vec![i8::MIN, i8::MIN, 4]);
    }

    #[test]
    fn reply_rules() {
        // Multi-hop broadcast request: ignored; 0-hop broadcast: answered
        // with our id in the route (not addressed to us).
        let mut c = ctx(A, 0x51);
        c.random = [0x51; 32];
        let data = Data { portnum: 70, want_response: true, bitfield: Some(2), ..Default::default() };
        let b = MeshtasticAdapter::new().encode_data(BROADCAST, &data, None, 3, false, &c).unwrap().bytes;
        let r = reply(&b, D, 0.0, &ctx(D, 1)).unwrap().bytes;
        assert_eq!(RouteDiscovery::decode(&plain(&r).1.payload).unwrap().route, alloc::vec![D]);
        let mut b2 = b.clone();
        b2[12] = (b2[12] & !0x07) | 2;
        assert!(reply(&b2, D, 0.0, &ctx(D, 1)).is_none());
        // No want_response: no reply.
        let data = Data { portnum: 70, bitfield: Some(0), ..Default::default() };
        let f = MeshtasticAdapter::new().encode_data(D, &data, None, 3, false, &c).unwrap().bytes;
        assert!(reply(&f, D, 0.0, &ctx(D, 1)).is_none());
        // Not a traceroute: nothing to alter.
        let data = Data { portnum: 1, payload: b"hi".to_vec(), bitfield: Some(0), ..Default::default() };
        let f = MeshtasticAdapter::new().encode_data(D, &data, None, 3, false, &c).unwrap().bytes;
        assert!(reply(&f, D, 0.0, &ctx(D, 1)).is_none());
        assert!(alter_relay(&f, &f, B, 0.0, &ctx(B, 1)).is_none());
    }

    #[test]
    fn route_is_capped_at_eight() {
        let mut rd = RouteDiscovery::default();
        for i in 0..10 {
            append_hop(&mut rd, i, i as i8, true, false);
        }
        assert_eq!((rd.route.len(), rd.snr_towards.len()), (ROUTE_SIZE, ROUTE_SIZE));
        insert_unknown_hops(&mut rd, Some(12), true);
        assert_eq!(rd.route.len(), ROUTE_SIZE);
        assert_eq!(snr_q(-0.3), -1);
        assert_eq!(snr_q(6.25), 25);
    }
}
