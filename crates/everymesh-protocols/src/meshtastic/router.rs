//! Forwarding decisions of a Meshtastic node, after the stock firmware's
//! `FloodingRouter` / `NextHopRouter` (2.6) / `ReliableRouter`:
//!
//! * duplicate detection by `(from, id)` (`PacketHistory::wasSeenRecently`);
//! * rebroadcast of packets not addressed to us while `hop_limit > 0`:
//!   the original bytes go out again with `hop_limit - 1` and our
//!   `relay_node` byte (the payload is encrypted with a nonce of `from` and
//!   `id` only, so a relay never needs the key);
//! * a 2.6 `next_hop` other than ours (or "none") means somebody else
//!   relays it;
//! * the CLIENT contention window: `2 * CWmax * slot + random(0, 2^CW) * slot`
//!   with CW growing with SNR from CWmin 3 to CWmax 8
//!   (`RadioInterface::getTxDelayMsecWeighted`), so far nodes go first; a
//!   pending rebroadcast is cancelled when somebody else's copy of the same
//!   packet is heard first;
//! * the hop limit for an answer (`RoutingModule::getHopLimitForResponse`).
//!
//! The firmware owns the queue and the radio; this module only decides.

use alloc::vec::Vec;

use everymesh_core::radio::LoRaProfile;

use super::header::{last_byte_of_node_num, PacketHeader, HEADER_LEN, HOP_RELIABLE};

/// `CWmin` / `CWmax` of the contention window (firmware >= 2.4).
pub const CW_MIN: u8 = 3;
pub const CW_MAX: u8 = 8;
/// SNR range mapped onto the contention window (`SNR_MIN`, `SNR_MAX`).
pub const SNR_MIN: f32 = -20.0;
pub const SNR_MAX: f32 = 10.0;
/// How long a `(from, id)` is remembered (`FLOOD_EXPIRE_TIME`, 10 min).
pub const SEEN_EXPIRE_MS: u64 = 10 * 60 * 1000;
/// [`Router::delay_x100`] default: the stock delays.
pub const DEFAULT_DELAY_X100: u16 = 100;
/// `NO_NEXT_HOP_PREFERENCE`.
pub const NO_NEXT_HOP: u8 = 0;

/// `RadioInterface::slotTimeMsec`: 2.5 symbols plus propagation,
/// turnaround and MAC processing (0.2 + 0.4 + 7 ms).
pub fn slot_time_ms(p: &LoRaProfile) -> u32 {
    (p.symbol_time_us() * 5 / 2 + 7_600) / 1000
}

/// `getCWsize(snr)`: linear map of SNR onto CWmin..CWmax.
pub fn cw_size(snr_db: f32) -> u8 {
    let snr = snr_db.clamp(SNR_MIN, SNR_MAX);
    let cw = CW_MIN as f32 + (snr - SNR_MIN) * (CW_MAX - CW_MIN) as f32 / (SNR_MAX - SNR_MIN);
    (cw + 0.5) as u8
}

/// Rebroadcast delay of a CLIENT node (`getTxDelayMsecWeighted`).
pub fn rebroadcast_delay_ms(p: &LoRaProfile, snr_db: f32, random: u32) -> u32 {
    let slot = slot_time_ms(p);
    let cw = 1u32 << cw_size(snr_db);
    2 * CW_MAX as u32 * slot + (random % cw) * slot
}

/// Delay before a routing answer (ACK/NAK): `getTxDelayMsec`, a short
/// `random(0, 2^CWmin) * slot`.
pub fn answer_delay_ms(p: &LoRaProfile, random: u32) -> u32 {
    (random % (1 << CW_MIN)) * slot_time_ms(p)
}

/// `RoutingModule::getHopLimitForResponse` with the default hop limit 3.
pub fn hop_limit_for_response(hop_start: u8, hop_limit: u8) -> u8 {
    let cfg = HOP_RELIABLE;
    if hop_start != 0 {
        let used = if hop_start < hop_limit { cfg } else { hop_start - hop_limit };
        if used > cfg {
            return used;
        } else if used + 2 < cfg {
            return used + 2;
        }
    }
    cfg
}

/// The bytes of `frame` as we would rebroadcast them: `hop_limit - 1`,
/// `relay_node` = our last byte, no next-hop preference. `None` when the
/// frame has no hops left or is malformed.
pub fn relay_frame(frame: &[u8], our_num: u32) -> Option<Vec<u8>> {
    let h = PacketHeader::parse_raw(frame).ok()?;
    if h.hop_limit == 0 || frame.len() <= HEADER_LEN {
        return None;
    }
    let mut out = frame.to_vec();
    out[12] = (frame[12] & !0x07) | (h.hop_limit - 1);
    out[14] = NO_NEXT_HOP;
    out[15] = last_byte_of_node_num(our_num);
    Some(out)
}

/// What to do with a received frame.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct RxDecision {
    /// `(from, id)` of the frame (0, 0 if the header did not parse).
    pub key: (u32, u32),
    /// Already seen: not a new message (a retransmission or a relayed copy).
    pub duplicate: bool,
    /// Addressed to us (unicast).
    pub to_us: bool,
    /// The frame is ours (heard back from a relay).
    pub from_us: bool,
    /// Rebroadcast these bytes after `delay_ms`.
    pub relay: Option<(Vec<u8>, u32)>,
    /// A duplicate heard from somebody else: cancel our pending
    /// rebroadcast of this `(from, id)` (CLIENT behaviour).
    pub cancel_relay: bool,
}

/// Duplicate table and forwarding decisions.
pub struct Router {
    pub our_num: u32,
    /// Rebroadcast packets for others (CLIENT role); off = CLIENT_MUTE.
    pub repeat: bool,
    /// Multiplier of the relay delays in percent (100 = stock contention
    /// window; smaller relays sooner, larger later).
    pub delay_x100: u16,
    seen: Vec<(u32, u32, u64)>,
    cap: usize,
}

impl Router {
    pub fn new(our_num: u32, cap: usize) -> Self {
        Self { our_num, repeat: true, delay_x100: DEFAULT_DELAY_X100, seen: Vec::with_capacity(cap), cap: cap.max(1) }
    }

    /// A relay delay scaled by [`Router::delay_x100`].
    pub fn scale_delay(&self, delay_ms: u32) -> u32 {
        (delay_ms as u64 * self.delay_x100 as u64 / 100).min(u32::MAX as u64) as u32
    }

    /// Whether `(from, id)` was seen in the last 10 minutes.
    pub fn was_seen(&self, from: u32, id: u32, now: u64) -> bool {
        self.seen.iter().any(|&(f, i, t)| f == from && i == id && now.saturating_sub(t) < SEEN_EXPIRE_MS)
    }

    /// Remember `(from, id)` (also for our own transmissions).
    pub fn remember(&mut self, from: u32, id: u32, now: u64) {
        if let Some(e) = self.seen.iter_mut().find(|e| e.0 == from && e.1 == id) {
            e.2 = now;
            return;
        }
        self.seen.retain(|e| now.saturating_sub(e.2) < SEEN_EXPIRE_MS);
        if self.seen.len() >= self.cap {
            // Drop the oldest.
            if let Some(i) = self.seen.iter().enumerate().min_by_key(|(_, e)| e.2).map(|(i, _)| i) {
                self.seen.swap_remove(i);
            }
        }
        self.seen.push((from, id, now));
    }

    /// Remember one of our own frames (so its relayed copies are ignored).
    pub fn remember_frame(&mut self, frame: &[u8], now: u64) {
        if let Ok(h) = PacketHeader::parse_raw(frame) {
            self.remember(h.from, h.id, now);
        }
    }

    /// Decide what to do with a received frame (`snr_db` drives the
    /// contention window, `random` its draw).
    pub fn on_receive(&mut self, frame: &[u8], profile: &LoRaProfile, snr_db: f32, random: u32, now: u64) -> RxDecision {
        let mut d = RxDecision { key: (0, 0), duplicate: false, to_us: false, from_us: false, relay: None, cancel_relay: false };
        let h = match PacketHeader::parse(frame) {
            Ok((h, _)) => h,
            Err(_) => return d,
        };
        d.key = (h.from, h.id);
        d.from_us = h.from == self.our_num;
        d.to_us = h.to == self.our_num;
        if self.was_seen(h.from, h.id, now) {
            d.duplicate = true;
            // Somebody else relayed it first (not our own echo): our copy
            // would add nothing.
            d.cancel_relay = !d.from_us;
            self.remember(h.from, h.id, now);
            return d;
        }
        self.remember(h.from, h.id, now);
        if !self.repeat || d.from_us || d.to_us || h.hop_limit == 0 || h.id == 0 {
            return d;
        }
        let ours = last_byte_of_node_num(self.our_num);
        if h.hop_start != 0 && h.next_hop != NO_NEXT_HOP {
            if h.next_hop != ours {
                // A 2.6 next-hop route through somebody else.
                return d;
            }
            // We are the chosen next hop: relay promptly.
            d.relay = relay_frame(frame, self.our_num).map(|f| (f, self.scale_delay(answer_delay_ms(profile, random))));
            return d;
        }
        d.relay = relay_frame(frame, self.our_num).map(|f| (f, self.scale_delay(rebroadcast_delay_ms(profile, snr_db, random))));
        d
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn frame(to: u32, from: u32, id: u32, hop_limit: u8, hop_start: u8, next_hop: u8) -> Vec<u8> {
        let h = PacketHeader { to, from, id, hop_limit, want_ack: true, via_mqtt: false, hop_start, channel: 0x08, next_hop, relay_node: (from & 0xFF) as u8 };
        let mut v = h.encode().to_vec();
        v.extend_from_slice(&[1, 2, 3, 4, 5, 6]);
        v
    }

    fn lf() -> LoRaProfile {
        super::super::profiles::preset("LongFast", crate::profiles::Region::Eu868).unwrap()
    }

    #[test]
    fn relays_once_with_hop_decrement_and_relay_byte() {
        let mut r = Router::new(0x1234_56AB, 16);
        let f = frame(0xFFFF_FFFF, 0x0A0B_0C0D, 77, 3, 3, 0);
        let d = r.on_receive(&f, &lf(), 0.0, 5, 1000);
        assert!(!d.duplicate);
        let (out, delay) = d.relay.expect("relay");
        let h = PacketHeader::parse_raw(&out).unwrap();
        assert_eq!((h.hop_limit, h.hop_start, h.want_ack, h.relay_node, h.next_hop), (2, 3, true, 0xAB, 0));
        assert_eq!(&out[16..], &f[16..]);
        assert_eq!((h.from, h.id, h.to), (0x0A0B_0C0D, 77, 0xFFFF_FFFF));
        assert!(delay >= 2 * CW_MAX as u32 * slot_time_ms(&lf()));
        // The same packet again (a retransmission or somebody's relay).
        let d2 = r.on_receive(&f, &lf(), 0.0, 5, 2000);
        assert!(d2.duplicate && d2.cancel_relay && d2.relay.is_none());
    }

    #[test]
    fn no_relay_cases() {
        let mut r = Router::new(0x1234_56AB, 16);
        // Out of hops.
        assert!(r.on_receive(&frame(0xFFFF_FFFF, 5, 1, 0, 3, 0), &lf(), 0.0, 0, 0).relay.is_none());
        // To us (ACKed instead).
        let d = r.on_receive(&frame(0x1234_56AB, 5, 2, 3, 3, 0), &lf(), 0.0, 0, 0);
        assert!(d.to_us && d.relay.is_none());
        // Our own echo.
        r.remember(0x1234_56AB, 3, 0);
        let d = r.on_receive(&frame(0xFFFF_FFFF, 0x1234_56AB, 3, 2, 3, 0), &lf(), 0.0, 0, 10);
        assert!(d.duplicate && d.from_us && !d.cancel_relay);
        // Next hop is somebody else.
        assert!(r.on_receive(&frame(9, 5, 4, 3, 3, 0x42), &lf(), 0.0, 0, 0).relay.is_none());
        // Next hop is us: relayed promptly.
        let d = r.on_receive(&frame(9, 5, 5, 3, 3, 0xAB), &lf(), 0.0, 0, 0);
        assert_eq!(d.relay.unwrap().1, 0);
        // Repeat off.
        r.repeat = false;
        assert!(r.on_receive(&frame(0xFFFF_FFFF, 5, 6, 3, 3, 0), &lf(), 0.0, 0, 0).relay.is_none());
    }

    #[test]
    fn delay_factor_scales_relay_delay() {
        let f = frame(0xFFFF_FFFF, 0x0A0B_0C0D, 90, 3, 3, 0);
        let stock = Router::new(1, 8).on_receive(&f, &lf(), 0.0, 5, 0).relay.unwrap().1;
        let mut r = Router::new(1, 8);
        assert_eq!(r.delay_x100, 100);
        r.delay_x100 = 50;
        assert_eq!(r.on_receive(&f, &lf(), 0.0, 5, 0).relay.unwrap().1, stock / 2);
        let mut r = Router::new(1, 8);
        r.delay_x100 = 300;
        assert_eq!(r.on_receive(&f, &lf(), 0.0, 5, 0).relay.unwrap().1, stock * 3);
        r.delay_x100 = 0;
        assert_eq!(r.scale_delay(stock), 0);
    }

    #[test]
    fn seen_entries_expire_and_table_is_bounded() {
        let mut r = Router::new(1, 4);
        for id in 0..10 {
            r.remember(7, id, id as u64);
        }
        assert!(r.seen.len() <= 4);
        assert!(r.was_seen(7, 9, 100));
        assert!(!r.was_seen(7, 9, 100 + SEEN_EXPIRE_MS));
    }

    #[test]
    fn contention_window_and_response_hops() {
        assert_eq!(cw_size(-30.0), CW_MIN);
        assert_eq!(cw_size(20.0), CW_MAX);
        // LongFast: symbol 8.192 ms -> slot 28 ms.
        assert_eq!(slot_time_ms(&lf()), 28);
        assert_eq!(hop_limit_for_response(3, 3), 2);
        assert_eq!(hop_limit_for_response(3, 2), 3);
        assert_eq!(hop_limit_for_response(7, 1), 6);
        assert_eq!(hop_limit_for_response(0, 3), 3);
    }
}
