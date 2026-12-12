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
//!   is for us and never forwarded. TRACE packets are not forwarded (their
//!   path carries SNRs, not hashes).
//!
//! The firmware owns the queue and the radio; this module only decides.

use alloc::vec::Vec;

use meshstar_core::radio::LoRaProfile;

use super::packet::{Packet, PayloadType, MAX_HOP_COUNT, MAX_PATH_SIZE, PACKET_HASH_SIZE};

/// `tx_delay_factor` of a repeater (flood).
pub const TX_DELAY_FACTOR: f32 = 0.5;
/// `direct_tx_delay_factor` of a repeater.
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
}

/// Seen-packet table and forwarding decisions.
pub struct Router {
    /// Our public key's first bytes (path hashes are 1..=3 bytes).
    pub self_hash: [u8; 3],
    /// Repeat packets for others.
    pub repeat: bool,
    pub flood_max: u8,
    seen: Vec<[u8; PACKET_HASH_SIZE]>,
    next: usize,
    cap: usize,
}

impl Router {
    pub fn new(public_key: &[u8; 32], cap: usize) -> Self {
        Self { self_hash: [public_key[0], public_key[1], public_key[2]], repeat: true, flood_max: FLOOD_MAX, seen: Vec::with_capacity(cap), next: 0, cap: cap.max(1) }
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

    /// Decide what to do with a received frame.
    pub fn on_receive(&mut self, frame: &[u8], profile: &LoRaProfile, random: u32) -> RxDecision {
        let mut d = RxDecision { duplicate: false, forward: None };
        let Ok(mut p) = Packet::parse(frame) else { return d };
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
            if !self.repeat || p.ptype == PayloadType::Trace {
                return d;
            }
            p.path.drain(..size);
            if let Ok(out) = p.encode() {
                let delay = retransmit_delay_ms(profile, out.len(), DIRECT_TX_DELAY_FACTOR, random);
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
            let delay = retransmit_delay_ms(profile, out.len(), TX_DELAY_FACTOR, random);
            d.forward = Some((out, delay));
        }
        d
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
