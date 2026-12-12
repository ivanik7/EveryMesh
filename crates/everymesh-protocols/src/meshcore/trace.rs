//! MeshCore TRACE packets (`PAYLOAD_TYPE_TRACE`), after the stock
//! `Mesh::createTrace` / `Mesh::sendDirect` / `Mesh::onRecvPacket`:
//!
//! ```text
//! header: DIRECT | TRACE (0x26), path_len = number of SNRs so far
//! path:    one int8 per hop = SNR * 4 measured by that hop (NOT hashes)
//! payload: tag:u32 LE, auth_code:u32 LE, flags:u8, path hashes...
//! ```
//!
//! `flags & 3` is the hash size code of the hashes in the payload (v1.11+):
//! entries are `1 << code` bytes (1, 2, 4 or 8). The node whose hash is at
//! entry `path_len` is the next hop; once `path_len` entries are used the
//! trace has reached the end of its path and is delivered (`onTraceRecv`).

use alloc::vec::Vec;

use super::packet::{Packet, PacketError, PayloadType, RouteType, MAX_PACKET_PAYLOAD, MAX_PATH_SIZE};

/// tag + auth_code + flags.
pub const TRACE_HEADER_LEN: usize = 9;

/// The fields of a TRACE packet.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Trace {
    pub tag: u32,
    pub auth_code: u32,
    pub flags: u8,
    /// Path hashes (payload after the 9-byte header).
    pub hashes: Vec<u8>,
    /// SNRs (quarter dB) appended by the hops so far (the packet path).
    pub snrs: Vec<i8>,
}

impl Trace {
    /// Bytes per hash entry: `1 << (flags & 3)`.
    pub fn entry_size(&self) -> usize {
        1usize << (self.flags & 0x03)
    }

    /// Byte offset of the next hop's hash (`path_len << path_sz`).
    pub fn offset(&self) -> usize {
        self.snrs.len() << (self.flags & 0x03)
    }

    /// The path is used up: the trace is delivered to whoever hears it.
    pub fn arrived(&self) -> bool {
        self.offset() >= self.hashes.len()
    }

    /// Hash of the next hop, if the path has one left.
    pub fn next_hop(&self) -> Option<&[u8]> {
        self.hashes.get(self.offset()..self.offset() + self.entry_size())
    }

    /// The hashes split into entries.
    pub fn hops(&self) -> impl Iterator<Item = &[u8]> {
        self.hashes.chunks(self.entry_size())
    }

    /// Result of a trace that came back to its initiator (`PUSH_CODE_TRACE_DATA`):
    /// each hop hash with the SNR measured BY that hop (the first one by
    /// the first hop hearing the initiator), then `self_hash` with
    /// `final_snr`, what we measured from the last hop. SNRs missing from
    /// the path are `i8::MIN` (unknown).
    pub fn hops_report(&self, self_hash: &[u8], final_snr: i8) -> Vec<(Vec<u8>, i8)> {
        let mut out: Vec<(Vec<u8>, i8)> = self.hops().enumerate().map(|(i, h)| (h.to_vec(), self.snrs.get(i).copied().unwrap_or(i8::MIN))).collect();
        out.push((self_hash.to_vec(), final_snr));
        out
    }

    /// The last hash of the path (the far end of a round trip's last leg).
    pub fn last_hop(&self) -> Option<&[u8]> {
        self.hops().last()
    }

    /// Fields of a parsed packet; `None` unless it is a DIRECT TRACE with a
    /// complete header and 1-byte (SNR) path entries.
    pub fn from_packet(p: &Packet) -> Option<Self> {
        if p.ptype != PayloadType::Trace || !p.route.is_direct() || p.hash_size != 1 || p.payload.len() < TRACE_HEADER_LEN {
            return None;
        }
        let b = &p.payload;
        Some(Self {
            tag: u32::from_le_bytes([b[0], b[1], b[2], b[3]]),
            auth_code: u32::from_le_bytes([b[4], b[5], b[6], b[7]]),
            flags: b[8],
            hashes: b[TRACE_HEADER_LEN..].to_vec(),
            snrs: p.path.iter().map(|&s| s as i8).collect(),
        })
    }

    pub fn parse(frame: &[u8]) -> Option<Self> {
        Self::from_packet(&Packet::parse(frame).ok()?)
    }
}

/// `createTrace(tag, auth, flags)` + `sendDirect(pkt, path)`: a DIRECT
/// TRACE with an empty SNR path and the hop hashes in the payload. `path`
/// must be a non-empty multiple of the entry size with at most 64 entries.
pub fn build_trace(tag: u32, auth_code: u32, flags: u8, path: &[u8]) -> Result<Vec<u8>, PacketError> {
    let size = 1usize << (flags & 0x03);
    if path.is_empty() || !path.len().is_multiple_of(size) {
        return Err(PacketError::BadPathLength);
    }
    if path.len() / size > MAX_PATH_SIZE {
        return Err(PacketError::PathTooLong);
    }
    if TRACE_HEADER_LEN + path.len() > MAX_PACKET_PAYLOAD {
        return Err(PacketError::PayloadTooLarge);
    }
    let mut payload = Vec::with_capacity(TRACE_HEADER_LEN + path.len());
    payload.extend_from_slice(&tag.to_le_bytes());
    payload.extend_from_slice(&auth_code.to_le_bytes());
    payload.push(flags);
    payload.extend_from_slice(path);
    Packet::new(RouteType::Direct, PayloadType::Trace, payload).encode()
}

/// `(int8_t)(snr * 4)` (C truncation toward zero; saturated).
pub fn snr_q(snr_db: f32) -> i8 {
    (snr_db * 4.0) as i8
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn build_and_parse() {
        let f = build_trace(0x1122_3344, 0xAABB_CCDD, 0, &[0x10, 0x20, 0x10]).unwrap();
        assert_eq!(f, alloc::vec![0x26, 0x00, 0x44, 0x33, 0x22, 0x11, 0xDD, 0xCC, 0xBB, 0xAA, 0x00, 0x10, 0x20, 0x10]);
        let t = Trace::parse(&f).unwrap();
        assert_eq!((t.tag, t.auth_code, t.flags), (0x1122_3344, 0xAABB_CCDD, 0));
        assert_eq!(t.hashes, alloc::vec![0x10, 0x20, 0x10]);
        assert!(t.snrs.is_empty());
        assert_eq!(t.next_hop(), Some(&[0x10u8][..]));
        assert!(!t.arrived());
        // Two SNRs recorded: next hop is entry 2.
        let mut p = Packet::parse(&f).unwrap();
        p.path = alloc::vec![40, (-12i8) as u8];
        let t = Trace::from_packet(&p).unwrap();
        assert_eq!(t.snrs, alloc::vec![40, -12]);
        assert_eq!(t.next_hop(), Some(&[0x10u8][..]));
        p.path.push(3);
        assert!(Trace::from_packet(&p).unwrap().arrived());
        // Flood / short payload: not a trace we handle.
        p.route = RouteType::Flood;
        assert!(Trace::from_packet(&p).is_none());
        let short = Packet::new(RouteType::Direct, PayloadType::Trace, alloc::vec![1, 2, 3]);
        assert!(Trace::from_packet(&short).is_none());
    }

    #[test]
    fn wide_hashes_and_bounds() {
        // flags & 3 == 1: two-byte hashes.
        let f = build_trace(1, 2, 1, &[0xA5, 0x5A, 0x01, 0x02]).unwrap();
        let mut t = Trace::parse(&f).unwrap();
        assert_eq!(t.entry_size(), 2);
        assert_eq!(t.hops().count(), 2);
        t.snrs.push(0);
        assert_eq!(t.next_hop(), Some(&[0x01u8, 0x02][..]));
        assert_eq!(build_trace(1, 2, 1, &[1, 2, 3]), Err(PacketError::BadPathLength));
        assert_eq!(build_trace(1, 2, 0, &[]), Err(PacketError::BadPathLength));
        assert_eq!(build_trace(1, 2, 0, &[7; 65]), Err(PacketError::PathTooLong));
        assert!(build_trace(1, 2, 0, &[7; 64]).is_ok());
    }

    #[test]
    fn initiator_report() {
        // We (0xEE) traced 0x10 -> 0x20 -> 0x10; it came back with three
        // SNRs (by 0x10, 0x20, 0x10) and we heard the last hop at 6.5 dB.
        let f = build_trace(5, 0, 0, &[0x10, 0x20, 0x10]).unwrap();
        let mut p = Packet::parse(&f).unwrap();
        p.path = alloc::vec![40, (-8i8) as u8, 22];
        let back = p.encode().unwrap();
        let t = Trace::parse(&back).unwrap();
        assert!(t.arrived());
        assert_eq!(t.tag, 5);
        assert_eq!(t.last_hop(), Some(&[0x10u8][..]));
        let r = t.hops_report(&[0xEE], snr_q(6.5));
        assert_eq!(r, alloc::vec![(alloc::vec![0x10], 40), (alloc::vec![0x20], -8), (alloc::vec![0x10], 22), (alloc::vec![0xEE], 26)]);
    }

    #[test]
    fn snr_quarter_db() {
        assert_eq!(snr_q(10.25), 41);
        assert_eq!(snr_q(-7.6), -30);
        assert_eq!(snr_q(100.0), 127);
    }
}
