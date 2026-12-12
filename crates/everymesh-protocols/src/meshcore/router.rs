//! Forwarding decisions of a MeshCore repeater, after the stock firmware's
//! `Mesh::onRecvPacket` / `routeRecvPacket` and `simple_repeater`:
//!
//! * duplicate detection by the 8-byte packet hash (`SimpleMeshTables`,
//!   a cyclic table);
//! * FLOOD (and TRANSPORT_FLOOD): append our path hash (the first
//!   `hash_size` bytes of our public key) and retransmit after
//!   `random(0, 5 * airtime * tx_delay_factor)`, while the path has room
//!   (`MAX_PATH_SIZE`) and fewer than `flood_max` hops;
//! * DIRECT (and TRANSPORT_DIRECT): only when the next hop (the first path
//!   hash) is ours: remove it from the path (`removeSelfFromPath`) and
//!   retransmit after the direct delay; a direct packet with an empty path
//!   is for us and never forwarded;
//! * TRACE (DIRECT only; its path carries SNRs, the hop hashes are in the
//!   payload): when the next hash is ours and the packet is not a
//!   duplicate, append our receive SNR (`snr * 4` as i8) and retransmit
//!   after the direct delay; once the hashes are used up the trace is
//!   handed to the caller (`onTraceRecv`). A FLOOD TRACE is never
//!   forwarded (stock: unknown flood types are not routed).
//!
//! The firmware owns the queue and the radio; this module only decides.

use alloc::vec::Vec;

use everymesh_core::radio::LoRaProfile;

use super::packet::{Packet, PayloadType, MAX_HOP_COUNT, MAX_PATH_SIZE, PACKET_HASH_SIZE};

/// Default `tx_delay_factor` of a repeater (flood, CLI `txdelay`).
pub const TX_DELAY_FACTOR: f32 = 0.5;
/// Default `direct_tx_delay_factor` of a repeater (CLI `direct.txdelay`).
pub const DIRECT_TX_DELAY_FACTOR: f32 = 0.2;
/// Default `flood_max` (hops).
pub const FLOOD_MAX: u8 = 64;
/// `TXT_ACK_DELAY` of the stock chat firmware.
pub const ACK_DELAY_MS: u32 = 200;

/// `getRetransmitDelay`: `random(0, 5 * t + 1)` with `t` the airtime of
/// the forwarded packet times the delay factor.
pub fn retransmit_delay_ms(profile: &LoRaProfile, raw_len: usize, factor: f32, random: u32) -> u32 {
    let t = (profile.airtime_ms(raw_len) as f32 * factor) as u32;
    random % (5 * t + 1)
}

/// A flood ACK (`createAck`): PAYLOAD_TYPE_ACK carrying the 4-byte ack
/// code of a TXT_MSG we received. The stock sender matches it against its
/// expected ACK whatever the route, and stops retrying.
pub fn ack_frame(code: [u8; 4]) -> Vec<u8> {
    let p = Packet::new(super::packet::RouteType::Flood, PayloadType::Ack, code.to_vec());
    p.encode().unwrap_or_default()
}

/// What to do with a received frame.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct RxDecision {
    /// Already seen (a relayed copy or a retry with the same payload).
    pub duplicate: bool,
    /// Retransmit these bytes after the delay.
    pub forward: Option<(Vec<u8>, u32)>,
    /// A DIRECT TRACE that reached the end of its path here (whoever
    /// started it; the caller matches the tag).
    pub trace: Option<super::trace::Trace>,
}

/// Seen-packet table and forwarding decisions.
pub struct Router {
    /// Our public key's first bytes (path hashes are 1..=3 bytes).
    pub self_hash: [u8; 3],
    /// Repeat packets for others.
    pub repeat: bool,
    pub flood_max: u8,
    /// Flood retransmit delay factor (`txdelay`).
    pub tx_delay_factor: f32,
    /// Direct retransmit delay factor (`direct.txdelay`).
    pub direct_tx_delay_factor: f32,
    /// First 8 bytes of our public key (TRACE hashes are 1..=8 bytes).
    self_prefix: [u8; 8],
    seen: Vec<[u8; PACKET_HASH_SIZE]>,
    next: usize,
    cap: usize,
}

impl Router {
    pub fn new(public_key: &[u8; 32], cap: usize) -> Self {
        let mut self_prefix = [0u8; 8];
        self_prefix.copy_from_slice(&public_key[..8]);
        Self {
            self_hash: [public_key[0], public_key[1], public_key[2]],
            repeat: true,
            flood_max: FLOOD_MAX,
            tx_delay_factor: TX_DELAY_FACTOR,
            direct_tx_delay_factor: DIRECT_TX_DELAY_FACTOR,
            self_prefix,
            seen: Vec::with_capacity(cap),
            next: 0,
            cap: cap.max(1),
        }
    }

    /// Set both delay factors from hundredths (stock CLI `txdelay 0.5` = 50).
    pub fn set_delay_factors_x100(&mut self, flood_x100: u16, direct_x100: u16) {
        self.tx_delay_factor = flood_x100 as f32 / 100.0;
        self.direct_tx_delay_factor = direct_x100 as f32 / 100.0;
    }

    pub fn has_seen(&self, hash: &[u8; PACKET_HASH_SIZE]) -> bool {
        self.seen.iter().any(|h| h == hash)
    }

    /// Remember a packet hash (cyclic, like `SimpleMeshTables`).
    pub fn remember(&mut self, hash: [u8; PACKET_HASH_SIZE]) {
        if self.has_seen(&hash) {
            return;
        }
        if self.seen.len() < self.cap {
            self.seen.push(hash);
        } else {
            self.seen[self.next] = hash;
            self.next = (self.next + 1) % self.cap;
        }
    }

    /// Remember one of our own frames (its relayed copies are ignored).
    pub fn remember_frame(&mut self, frame: &[u8]) {
        if let Ok(p) = Packet::parse(frame) {
            self.remember(p.packet_hash());
        }
    }

    /// Decide what to do with a received frame (receive SNR unknown: 0 dB).
    pub fn on_receive(&mut self, frame: &[u8], profile: &LoRaProfile, random: u32) -> RxDecision {
        self.on_receive_snr(frame, 0.0, profile, random)
    }

    /// Decide what to do with a received frame heard at `snr_db` (the SNR
    /// is what a forwarded TRACE records for us).
    pub fn on_receive_snr(&mut self, frame: &[u8], snr_db: f32, profile: &LoRaProfile, random: u32) -> RxDecision {
        let mut d = RxDecision { duplicate: false, forward: None, trace: None };
        let Ok(mut p) = Packet::parse(frame) else { return d };
        if p.ptype == PayloadType::Trace {
            if p.route.is_direct() {
                self.on_trace(p, snr_db, profile, random, &mut d);
            }
            return d;
        }
        let hash = p.packet_hash();
        if self.has_seen(&hash) {
            d.duplicate = true;
            return d;
        }
        let size = p.hash_size.clamp(1, 3) as usize;
        let self_hash = self.self_hash;
        let ours = &self_hash[..size];
        if p.route.is_direct() {
            // Only the next hop handles a direct packet in transit; with an
            // empty path it has arrived (for us or for nobody here).
            if p.path.len() < size || &p.path[..size] != ours {
                // Not ours to forward: do not mark it seen, so the copy the
                // real next hop sends on is still processed (it may end here).
                return d;
            }
            self.remember(hash);
            if !self.repeat {
                return d;
            }
            p.path.drain(..size);
            if let Ok(out) = p.encode() {
                let delay = retransmit_delay_ms(profile, out.len(), self.direct_tx_delay_factor, random);
                d.forward = Some((out, delay));
            }
            return d;
        }
        self.remember(hash);
        if !self.repeat || p.hop_count() >= self.flood_max.min(MAX_HOP_COUNT) || p.path.len() + size > MAX_PATH_SIZE {
            return d;
        }
        p.path.extend_from_slice(ours);
        if let Ok(out) = p.encode() {
            let delay = retransmit_delay_ms(profile, out.len(), self.tx_delay_factor, random);
            d.forward = Some((out, delay));
        }
        d
    }

    /// `Mesh::onRecvPacket`, DIRECT TRACE branch.
    fn on_trace(&mut self, mut p: Packet, snr_db: f32, profile: &LoRaProfile, random: u32, d: &mut RxDecision) {
        // Stock: `path_len < MAX_PATH_SIZE` on the raw byte, i.e. 1-byte
        // entries and fewer than 64 SNRs (`from_packet` checks the size).
        let Some(t) = super::trace::Trace::from_packet(&p) else { return };
        if t.arrived() {
            d.trace = Some(t);
            return;
        }
        let size = t.entry_size();
        let Some(next) = t.next_hop() else { return };
        if size > self.self_prefix.len() || next != &self.self_prefix[..size] || !self.repeat {
            return;
        }
        let hash = p.packet_hash();
        if self.has_seen(&hash) {
            d.duplicate = true;
            return;
        }
        self.remember(hash);
        p.path.push(super::trace::snr_q(snr_db) as u8);
        if let Ok(out) = p.encode() {
            let delay = retransmit_delay_ms(profile, out.len(), self.direct_tx_delay_factor, random);
            d.forward = Some((out, delay));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::super::packet::RouteType;
    use super::*;

    fn mc() -> LoRaProfile {
        let mut p = super::super::profiles::eu_uk_sf8();
        p.bandwidth_hz = 62_500;
        p.coding_rate = 6;
        p
    }

    fn me() -> [u8; 32] {
        let mut k = [0u8; 32];
        k[0] = 0xA5;
        k[1] = 0x5A;
        k[2] = 0x33;
        k
    }

    #[test]
    fn flood_appends_our_hash_once() {
        let mut r = Router::new(&me(), 16);
        let mut p = Packet::new(RouteType::Flood, PayloadType::GrpTxt, alloc::vec![1, 2, 3, 4]);
        p.path = alloc::vec![0x10, 0x20];
        let f = p.encode().unwrap();
        let d = r.on_receive(&f, &mc(), 12345);
        let (out, delay) = d.forward.expect("forward");
        let q = Packet::parse(&out).unwrap();
        assert_eq!(q.path, alloc::vec![0x10, 0x20, 0xA5]);
        assert_eq!(q.payload, p.payload);
        assert_eq!(q.route, RouteType::Flood);
        let t = (mc().airtime_ms(out.len()) as f32 * TX_DELAY_FACTOR) as u32;
        assert!(delay <= 5 * t);
        // The same payload again (via another repeater): duplicate.
        let mut p2 = p.clone();
        p2.path = alloc::vec![0x77];
        let d2 = r.on_receive(&p2.encode().unwrap(), &mc(), 1);
        assert!(d2.duplicate && d2.forward.is_none());
        // Our own forwarded copy coming back: duplicate too.
        assert!(r.on_receive(&out, &mc(), 1).duplicate);
    }

    #[test]
    fn flood_limits_and_repeat_off() {
        let mut r = Router::new(&me(), 16);
        let mut p = Packet::new(RouteType::Flood, PayloadType::GrpTxt, alloc::vec![9]);
        p.path = alloc::vec![1; MAX_PATH_SIZE - 1];
        assert!(r.on_receive(&p.encode().unwrap(), &mc(), 0).forward.is_none());
        r.flood_max = 2;
        let mut p = Packet::new(RouteType::Flood, PayloadType::GrpTxt, alloc::vec![8]);
        p.path = alloc::vec![1, 2];
        assert!(r.on_receive(&p.encode().unwrap(), &mc(), 0).forward.is_none());
        r.flood_max = FLOOD_MAX;
        r.repeat = false;
        let p = Packet::new(RouteType::Flood, PayloadType::GrpTxt, alloc::vec![7]);
        let d = r.on_receive(&p.encode().unwrap(), &mc(), 0);
        assert!(!d.duplicate && d.forward.is_none());
    }

    #[test]
    fn direct_forwards_only_when_we_are_next_hop() {
        let mut r = Router::new(&me(), 16);
        let mut p = Packet::new(RouteType::Direct, PayloadType::TxtMsg, alloc::vec![1, 2, 3]);
        p.path = alloc::vec![0x42, 0xA5];
        assert!(r.on_receive(&p.encode().unwrap(), &mc(), 0).forward.is_none());
        p.path = alloc::vec![0xA5, 0x42];
        let (out, _) = r.on_receive(&p.encode().unwrap(), &mc(), 0).forward.expect("forward");
        let q = Packet::parse(&out).unwrap();
        assert_eq!((q.route, q.path.clone()), (RouteType::Direct, alloc::vec![0x42]));
        // Forwarded once only.
        assert!(r.on_receive(&p.encode().unwrap(), &mc(), 0).duplicate);
        // Arrived (empty path): never forwarded.
        let p = Packet::new(RouteType::Direct, PayloadType::TxtMsg, alloc::vec![5, 5]);
        assert!(r.on_receive(&p.encode().unwrap(), &mc(), 0).forward.is_none());
        // Two-byte hashes.
        let mut p = Packet::new(RouteType::Direct, PayloadType::Req, alloc::vec![6]);
        p.hash_size = 2;
        p.path = alloc::vec![0xA5, 0x5A, 0x01, 0x02];
        let (out, _) = r.on_receive(&p.encode().unwrap(), &mc(), 0).forward.expect("forward");
        assert_eq!(Packet::parse(&out).unwrap().path, alloc::vec![0x01, 0x02]);
    }

    #[test]
    fn trace_forwarded_by_next_hop_with_snr() {
        use super::super::trace::{build_trace, Trace};
        let mut r = Router::new(&me(), 16);
        // Round trip 0x42 -> us -> 0x42; 0x42 has already recorded 8.5 dB.
        let f = build_trace(7, 9, 0, &[0x42, 0xA5, 0x42]).unwrap();
        let mut p = Packet::parse(&f).unwrap();
        // We are not the first hop: ignored, not marked seen.
        let d = r.on_receive_snr(&f, 5.0, &mc(), 0);
        assert!(d.forward.is_none() && !d.duplicate && d.trace.is_none());
        p.path = alloc::vec![34];
        let f = p.encode().unwrap();
        let (out, delay) = r.on_receive_snr(&f, -3.25, &mc(), 1_000_000).forward.expect("forward");
        let q = Packet::parse(&out).unwrap();
        assert_eq!((q.route, q.ptype), (RouteType::Direct, PayloadType::Trace));
        assert_eq!(q.path, alloc::vec![34, (-13i8) as u8]);
        assert_eq!(q.payload, p.payload);
        let t = (mc().airtime_ms(out.len()) as f32 * DIRECT_TX_DELAY_FACTOR) as u32;
        assert!(delay <= 5 * t);
        assert_eq!(Trace::parse(&out).unwrap().next_hop(), Some(&[0x42u8][..]));
        // The same copy again: duplicate, not forwarded twice.
        let d = r.on_receive_snr(&f, -3.25, &mc(), 0);
        assert!(d.duplicate && d.forward.is_none());
        // Repeat off: not forwarded.
        let mut r2 = Router::new(&me(), 16);
        r2.repeat = false;
        assert!(r2.on_receive_snr(&f, 1.0, &mc(), 0).forward.is_none());
        // Path used up: handed over, never forwarded.
        let mut done = q.clone();
        done.path.push(20);
        let d = r.on_receive_snr(&done.encode().unwrap(), 6.0, &mc(), 0);
        assert!(d.forward.is_none());
        let t = d.trace.expect("arrived");
        assert_eq!((t.tag, t.snrs.clone()), (7, alloc::vec![34, -13, 20]));
        // FLOOD TRACE: never forwarded.
        let mut fl = Packet::parse(&build_trace(8, 0, 0, &[0xA5]).unwrap()).unwrap();
        fl.route = RouteType::Flood;
        assert!(r.on_receive_snr(&fl.encode().unwrap(), 0.0, &mc(), 0).forward.is_none());
    }

    #[test]
    fn trace_revisits_node_on_way_back() {
        use super::super::trace::build_trace;
        let mut r = Router::new(&me(), 16);
        // us -> 0x42 -> us: first visit at SNR count 0, second at 2.
        let f = build_trace(1, 0, 0, &[0xA5, 0x42, 0xA5]).unwrap();
        let (out, _) = r.on_receive_snr(&f, 2.0, &mc(), 0).forward.expect("first");
        let mut p = Packet::parse(&out).unwrap();
        p.path.push(12);
        let (out, _) = r.on_receive_snr(&p.encode().unwrap(), 3.0, &mc(), 0).forward.expect("second");
        assert_eq!(Packet::parse(&out).unwrap().path, alloc::vec![8, 12, 12]);
    }

    #[test]
    fn trace_wide_hash_match() {
        use super::super::trace::build_trace;
        let mut r = Router::new(&me(), 16);
        let f = build_trace(1, 0, 1, &[0xA5, 0x5A, 0x01, 0x02]).unwrap();
        assert!(r.on_receive_snr(&f, 0.0, &mc(), 0).forward.is_some());
        let f = build_trace(2, 0, 1, &[0xA5, 0x00, 0x01, 0x02]).unwrap();
        assert!(r.on_receive_snr(&f, 0.0, &mc(), 0).forward.is_none());
    }

    #[test]
    fn delay_factors_configurable() {
        let mut r = Router::new(&me(), 64);
        assert_eq!((r.tx_delay_factor, r.direct_tx_delay_factor), (TX_DELAY_FACTOR, DIRECT_TX_DELAY_FACTOR));
        // random = u32::MAX - 1 picks near the top of the window.
        let flood = |r: &mut Router, n: u8| {
            let p = Packet::new(RouteType::Flood, PayloadType::GrpTxt, alloc::vec![n; 40]);
            r.on_receive(&p.encode().unwrap(), &mc(), 0).forward.unwrap()
        };
        let (out, _) = flood(&mut r, 1);
        let air = mc().airtime_ms(out.len());
        r.set_delay_factors_x100(0, 0);
        let p = Packet::new(RouteType::Flood, PayloadType::GrpTxt, alloc::vec![2; 40]);
        assert_eq!(r.on_receive(&p.encode().unwrap(), &mc(), 123_457).forward.unwrap().1, 0);
        r.set_delay_factors_x100(200, 100);
        assert_eq!((r.tx_delay_factor, r.direct_tx_delay_factor), (2.0, 1.0));
        let p = Packet::new(RouteType::Flood, PayloadType::GrpTxt, alloc::vec![3; 40]);
        let window = 5 * (air as f32 * 2.0) as u32;
        // random % (window + 1) == window
        assert_eq!(r.on_receive(&p.encode().unwrap(), &mc(), window).forward.unwrap().1, window);
        let mut p = Packet::new(RouteType::Direct, PayloadType::TxtMsg, alloc::vec![4; 40]);
        p.path = alloc::vec![0xA5];
        let (out, delay) = r.on_receive(&p.encode().unwrap(), &mc(), u32::MAX).forward.unwrap();
        let w = 5 * (mc().airtime_ms(out.len()) as f32 * 1.0) as u32;
        assert_eq!(delay, u32::MAX % (w + 1));
        assert!(w > 0);
    }

    #[test]
    fn ack_frame_layout() {
        // header: FLOOD (1) | ACK (3) << 2 = 0x0D, path_len 0, then the code.
        assert_eq!(ack_frame([1, 2, 3, 4]), alloc::vec![0x0D, 0x00, 1, 2, 3, 4]);
    }

    #[test]
    fn seen_table_is_cyclic() {
        let mut r = Router::new(&me(), 3);
        for i in 0..5u8 {
            r.remember([i; 8]);
        }
        assert_eq!(r.seen.len(), 3);
        assert!(!r.has_seen(&[0; 8]) && r.has_seen(&[4; 8]));
    }
}
