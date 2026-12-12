# Regional fork: shared contract (firmware <-> app <-> Wi-Fi API)

All three workstreams code against this file. Do not change it without telling the integrator.

## Goals
1. MeshStar native protocol is removed from the air. The radio time-shares ONLY
   Meshtastic (869.075 MHz LongFast) and MeshCore (869.618 MHz, BW62.5 SF8 CR4/6).
   No MeshStar beacons/TX, no MeshStar RX slot in scan.
2. Wi-Fi station mode + HTTP JSON API to read/write messages.
3. App: QR codes to exchange MeshCore and Meshtastic contacts; Wi-Fi setup screen.

## Companion protocol additions (BLE framing unchanged: 0xAA | len:u16le | type | payload)
Encoding conventions as in docs/COMPANION_PROTOCOL.md (str = len:u8|utf8, bytes = len:u8|bytes, ints LE).

| dir | type | name | payload |
|---|---|---|---|
| app→node | 0x14 | GET_IDENTITIES | (empty) → IDENTITIES |
| app→node | 0x15 | SET_WIFI | ssid:str, password:str → END. Saved to flash; node (re)connects without reboot if possible. Empty ssid = Wi-Fi off |
| app→node | 0x16 | GET_WIFI | (empty) → WIFI |
| node→app | 0x90 | IDENTITIES | meshcore_pubkey:bytes(32), meshcore_name:str, meshtastic_num:u32, meshtastic_long:str, meshtastic_short:str |
| node→app | 0x91 | WIFI | state:u8 (0 off, 1 connecting, 2 connected, 3 failed), ssid:str, ipv4:bytes (4 bytes when connected, else empty), rssi:i8 (0 unknown) |

Mode values (SET_MODE / STATUS) keep their numbers; mode 0 (native) is treated as 3 (scan) by the firmware.

## Wi-Fi settings in flash
Sector 0x7FF000 (seed at +0x000, settings at +0x100). Wi-Fi record at +0x200:
"MSW1" | ssid_len:u8 | ssid[32] | pass_len:u8 | pass[64]. Writers must preserve the rest of the sector.

## Serial console additions
`wifi <ssid> <password>` (set+save+connect), `wifi off`, `wifi` (status line incl. IP).

## HTTP API (port 80, JSON, UTF-8, CORS `*`)
- `GET  /api/status`     → {"mode":"scan","uptime_s":..,"rx":..,"tx":..,"wifi":{"ssid":..,"ip":..,"rssi":..}}
- `GET  /api/identities` → {"meshcore":{"public_key":"<hex64>","name":".."},"meshtastic":{"num":123,"id":"!0000007b","long_name":"..","short_name":".."}}
- `GET  /api/messages?after=<seq>` → {"messages":[{"seq":1,"network":"meshtastic|meshcore","from":"<id>","from_name":"..","channel":"..","text":"..","rssi":-80,"snr":7.5,"hops":0,"age_s":3}],"last_seq":N}
- `GET  /api/nodes`      → {"nodes":[{"network":..,"id":..,"name":..,"rssi":..,"snr":..,"last_seen_s":..}]}
- `POST /api/send`  body {"network":"meshtastic"|"meshcore","to":null|"<id>","text":".."} → {"ok":true,"handle":N} or {"ok":false,"error":".."}
  ids: meshtastic "!hex8" node id; meshcore hex public key (full 64 hex or prefix). null/absent = public channel (LongFast / Public).
Implementation rule: the HTTP layer builds `meshstar_companion::Request`s and runs them through the SAME dispatch
the BLE path uses, then renders the `Response`s as JSON. No second copy of message logic.
Node keeps at least the last 64 messages (was 8).

## Repeater settings + trace (round 2)

Companion frames (codec in crates/meshstar-companion, already implemented + tested):

| dir | type | name | payload |
|---|---|---|---|
| app→node | 0x18 | GET_REPEAT | → REPEAT |
| app→node | 0x19 | SET_REPEAT | RepeatConfig → END (persisted) |
| app→node | 0x11 | TRACE | to:id. Meshtastic node → Meshtastic traceroute (TRACEROUTE_APP). → TRACE_RESULT |
| app→node | 0x1A | TRACE_PATH | path:bytes (MeshCore 1-byte repeater hashes, full round trip like stock CLI `trace a,b,a`) → TRACE_RESULT |
| node→app | 0x92 | REPEAT | RepeatConfig, relays_sent:u32, dropped:u32, airtime_permille:u16 |
| node→app | 0x93 | TRACE_RESULT | proto:u8, target:id, reached:u8, rtt_ms:u32, towards: n:u8 × (id, snr_q:i8), back: n:u8 × (id, snr_q:i8) |

RepeatConfig = flags:u8 (bit0 Meshtastic repeat on, bit1 MeshCore repeat on), mc_tx_delay_x100:u16 (MeshCore flood
`txdelay`, stock 0.5 → 50), mc_direct_tx_delay_x100:u16 (`direct.txdelay`, stock 0.2 → 20), mt_delay_x100:u16
(multiplier of the stock Meshtastic contention-window delay, 100 = stock). snr_q = SNR in quarter dB, i8::MIN = unknown.
MeshCore hop ids are NodeId::MeshCore(vec![hash]) (1-byte prefixes). Meshtastic hop ids NodeId::Meshtastic(num).
Timeout for a trace: 30 s → TRACE_RESULT reached=0.

## Radio / network settings (round 3)

Companion frames (codec done + tested in crates/meshstar-companion: Request::GetRadio/SetRadio, Response::Radio,
RadioConfig { meshtastic: MeshtasticRadio, meshcore: MeshCoreRadio, mt_effective_* }):

| dir | type | name | payload |
|---|---|---|---|
| app→node | 0x1B | GET_RADIO | → RADIO |
| app→node | 0x1C | SET_RADIO | RadioConfig → RADIO (effective values) or ERROR (invalid) |
| node→app | 0x94 | RADIO | RadioConfig |

RadioConfig wire order: MT region u8, use_preset u8, preset u8, bandwidth_hz u32, sf u8, cr u8 (5..8), channel_num u16
(1-based slot, 0 = name hash), override_freq_khz u32 (0 = computed), tx_power_dbm i8 (0 = region limit), hop_limit u8,
channel_name str ("" = preset name), psk bytes (0 none / 1 = default key index / 16|32 AES);
MC freq_khz u32, bandwidth_hz u32, sf u8, cr u8, tx_power_dbm i8, channels n:u8 × (name str, secret bytes 16|32);
then mt_effective_freq_khz u32, mt_effective_bandwidth_hz u32, mt_effective_sf u8, mt_effective_cr u8 (node-computed,
ignored on SET).
Enums are Meshtastic config.proto numbers (RegionCode: UNSET 0, US 1, EU_433 2, EU_868 3, CN 4, JP 5, ANZ 6, KR 7, TW 8,
RU 9, IN 10, NZ_865 11, TH 12, LORA_24 13, UA_433 14, UA_868 15, MY_433 16, MY_919 17, SG_923 18, PH_433 19, PH_868 20,
PH_915 21, ANZ_433 22, KZ_433 23, KZ_863 24, NP_865 25, BR_902 26; ModemPreset: LONG_FAST 0, LONG_SLOW 1, MEDIUM_SLOW 3,
MEDIUM_FAST 4, SHORT_SLOW 5, SHORT_FAST 6, LONG_MODERATE 7, SHORT_TURBO 8, LONG_TURBO 9).
Current Regional defaults: MT region RU(9), LongFast, channel_num 2 → 869.075 MHz, 20 dBm, hop 3, name "", psk [1];
MC 869618 kHz, 62.5 kHz, SF8, CR 4/6 (6), 20 dBm, channels [Public 8b3387e9c5cdea6ac9e5edbaa115cd72].
