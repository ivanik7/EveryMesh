/// EveryMesh companion protocol v1 (mirror of `crates/everymesh-companion`).
/// See `docs/COMPANION_PROTOCOL.md` for the wire format.
library;

import 'dart:convert';
import 'dart:typed_data';

const int protocolVersion = 1;
const int frameStart = 0xAA;
const int headerLen = 3;

const String serviceUuid = '4d657368-5374-6172-4d53-000000000100';
const String rxUuid = '4d657368-5374-6172-4d53-000000000101';
const String txUuid = '4d657368-5374-6172-4d53-000000000102';
const String advNamePrefix = 'MS-';

enum Proto {
  everyMesh(0, 'EveryMesh', '★'),
  meshtastic(1, 'Meshtastic', 'M'),
  meshCore(2, 'MeshCore', 'C'),
  unknown(0xFF, 'unknown', '?');

  const Proto(this.code, this.label, this.badge);
  final int code;
  final String label;
  final String badge;

  static Proto fromCode(int v) => Proto.values.firstWhere((p) => p.code == v, orElse: () => Proto.unknown);
}

/// Message protection. User-visible labels live in `l10n/l10n.dart`.
enum Security {
  none(0, false),
  e2e(1, true),
  envelope(2, true),
  group(3, false),
  channel(4, false),
  direct(5, true),
  bridged(6, false),
  plain(7, false),
  opaque(8, false);

  const Security(this.code, this.strong);
  final int code;
  /// Whether the message is protected end to end with per-node keys.
  final bool strong;

  static Security fromCode(int v) => Security.values.firstWhere((s) => s.code == v, orElse: () => Security.none);
}

/// Radio mode. EveryMesh native (wire value 0) is gone: the firmware treats
/// 0 as scan, and so does the decoder. Labels live in `l10n/l10n.dart`.
enum Mode {
  meshCore(1),
  meshtastic(2),
  scan(3);

  const Mode(this.code);
  final int code;

  /// Modes offered in the UI, in display order.
  static const offered = [Mode.scan, Mode.meshCore, Mode.meshtastic];

  static Mode fromCode(int v) => Mode.values.firstWhere((m) => m.code == v, orElse: () => Mode.scan);
}

enum Delivery { queued, sent, hopAcked, delivered, stored, failed }

/// A node identity on any network.
class NodeId {
  NodeId(this.proto, this.bytes);
  final Proto proto;
  final Uint8List bytes; // empty = broadcast

  bool get isBroadcast => bytes.isEmpty;

  factory NodeId.broadcast(Proto p) => NodeId(p, Uint8List(0));

  /// Meshtastic node number (u32, little-endian on the wire).
  factory NodeId.meshtastic(int num) => NodeId(Proto.meshtastic, Uint8List(4)..buffer.asByteData().setUint32(0, num & 0xFFFFFFFF, Endian.little));

  /// MeshCore public key (32 bytes) or a hash prefix (e.g. 1-byte repeater hash).
  factory NodeId.meshCore(List<int> key) => NodeId(Proto.meshCore, Uint8List.fromList(key));

  /// Meshtastic node number, or null for other networks.
  int? get meshtasticNum => proto == Proto.meshtastic && bytes.length == 4 ? ByteData.sublistView(bytes).getUint32(0, Endian.little) : null;

  /// Canonical text: `everymesh:MS-…`, `meshtastic:!xxxxxxxx`, `meshcore:<hex>`.
  String get canonical {
    if (isBroadcast) return '${proto.label.toLowerCase()}:broadcast';
    switch (proto) {
      case Proto.everyMesh:
        return 'everymesh:MS-${_hex(bytes)}';
      case Proto.meshtastic:
        final n = ByteData.sublistView(bytes).getUint32(0, Endian.little);
        return 'meshtastic:!${n.toRadixString(16).padLeft(8, '0')}';
      case Proto.meshCore:
        return 'meshcore:${_hex(bytes)}';
      case Proto.unknown:
        return 'unknown:${_hex(bytes)}';
    }
  }

  /// Short form for lists.
  String get short {
    if (isBroadcast) return 'broadcast';
    switch (proto) {
      case Proto.everyMesh:
        if (bytes.sublist(0, 6).every((b) => b == 0)) return '~${_hex(bytes.sublist(6, 8)).toUpperCase()}';
        return '${_hex(bytes.sublist(4, 6))}.${_hex(bytes.sublist(6, 8))}'.toUpperCase();
      case Proto.meshtastic:
        final n = ByteData.sublistView(bytes).getUint32(0, Endian.little);
        return '!${n.toRadixString(16).padLeft(8, '0')}';
      default:
        return _hex(bytes.sublist(0, bytes.length < 4 ? bytes.length : 4));
    }
  }

  @override
  bool operator ==(Object other) => other is NodeId && other.canonical == canonical;
  @override
  int get hashCode => canonical.hashCode;
  @override
  String toString() => canonical;

  Map<String, dynamic> toJson() => {'p': proto.code, 'b': base64Encode(bytes)};
  factory NodeId.fromJson(Map<String, dynamic> j) => NodeId(Proto.fromCode(j['p'] as int), base64Decode(j['b'] as String));
}

String _hex(List<int> b) => b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

class NodeInfo {
  NodeInfo({required this.name, required this.id, required this.publicKey, required this.role, required this.firmware, required this.frequencyHz, required this.bandwidthHz, required this.spreadingFactor, required this.codingRate, required this.txPowerDbm, required this.capabilities});
  final String name;
  final NodeId id;
  final Uint8List publicKey;
  final int role;
  final String firmware;
  final int frequencyHz, bandwidthHz, spreadingFactor, codingRate, txPowerDbm, capabilities;

}

class NodeEntry {
  NodeEntry({required this.id, required this.name, required this.rssiDbm, required this.snrQ, required this.security, required this.hops, required this.flags, required this.lastSeenS, this.latE7 = 0, this.lonE7 = 0});
  final NodeId id;
  final String name;
  final int rssiDbm, snrQ, hops, flags, lastSeenS, latE7, lonE7;
  final Security security;
  bool get hasPosition => (latE7.abs() > 1000 || lonE7.abs() > 1000) && latE7.abs() <= 900000000 && lonE7.abs() <= 1800000000;
  double get lat => latE7 / 1e7;
  double get lon => lonE7 / 1e7;
  bool get sleeping => flags & 1 != 0;
  bool get anchor => flags & 2 != 0;
  bool get hasSession => flags & 4 != 0;
  Proto get proto => id.proto;
}

class Message {
  Message({required this.seq, required this.from, required this.fromName, required this.channel, required this.text, required this.security, required this.rssiDbm, required this.snrQ, required this.hops, required this.ageS, this.via = ''});
  final int seq;
  final NodeId from;
  final String fromName, channel, text, via;
  final Security security;
  final int rssiDbm, snrQ, hops, ageS;
}

class Network {
  Network({required this.proto, required this.name, required this.nodes, required this.rssiDbm, required this.frames, required this.lastSeenS});
  final Proto proto;
  final String name;
  final int nodes, rssiDbm, frames, lastSeenS;
}

class Status {
  Status({required this.mode, required this.batteryMv, required this.uptimeS, required this.neighbors, required this.zone, required this.sessions, required this.rxFrames, required this.txFrames, required this.dutyPermille, required this.unread, required this.lastRssiDbm, required this.lastSnrQ});
  final Mode mode;
  final int batteryMv, uptimeS, neighbors, zone, sessions, rxFrames, txFrames, dutyPermille, unread, lastRssiDbm, lastSnrQ;
}

sealed class Event {}

class NeighborUp extends Event {
  NeighborUp(this.id);
  final NodeId id;
}

class NeighborDown extends Event {
  NeighborDown(this.id);
  final NodeId id;
}

class SessionEstablished extends Event {
  SessionEstablished(this.id);
  final NodeId id;
}

class RouteFound extends Event {
  RouteFound(this.dst, this.hops);
  final NodeId dst;
  final int hops;
}

class RouteLost extends Event {
  RouteLost(this.id);
  final NodeId id;
}

class ModeChanged extends Event {
  ModeChanged(this.mode);
  final Mode mode;
}

// ------------------------------------------------------------ requests

class Req {
  static const getInfo = 0x01, getNodes = 0x02, sendText = 0x03, getNetworks = 0x04, setMode = 0x05, getStatus = 0x06, setName = 0x07, setRole = 0x08, announce = 0x09, getMessages = 0x0A, setTime = 0x0B, reboot = 0x0C, ping = 0x0D, getSettings = 0x0E, setSettings = 0x0F, setPosition = 0x10, trace = 0x11, getIdentities = 0x14, setWifi = 0x15, getWifi = 0x16, addPeer = 0x17, getRepeat = 0x18, setRepeat = 0x19, tracePath = 0x1A, getRadio = 0x1B, setRadio = 0x1C, getPositionCfg = 0x1D, setPositionCfg = 0x1E, scanWifi = 0x1F, getBatteryCal = 0x20, setBatteryCal = 0x21;
}

class Resp {
  static const info = 0x81, node = 0x82, sendResult = 0x83, message = 0x84, delivery = 0x85, network = 0x86, status = 0x87, event = 0x88, settings = 0x89, trace = 0x8A, legacyImage = 0x8B, pong = 0x8D, end = 0x8F, identities = 0x90, wifi = 0x91, repeat = 0x92, traceResult = 0x93, radio = 0x94, positionCfg = 0x95, wifiAp = 0x96, batteryCal = 0x97, error = 0xFF;
}

/// Persistent node settings (role, profile and beacon interval apply after
/// the node reboots, which it does on SetSettings).
class Settings {
  Settings({required this.name, required this.role, required this.profile, required this.txPowerDbm, required this.mode, required this.beaconIntervalS});
  String name;
  int role, profile, txPowerDbm, beaconIntervalS;
  Mode mode;

  /// Wire values: role 0 normal, 1 leaf, 2 anchor; profile 0 EU868,
  /// 1 EU868 long, 2 EU868 fast, 3 US915 (labels in `l10n/l10n.dart`).
  static const roleCount = 3;
  static const profileCount = 4;

  Settings copy() => Settings(name: name, role: role, profile: profile, txPowerDbm: txPowerDbm, mode: mode, beaconIntervalS: beaconIntervalS);
}

/// Repeater settings. Delays are x100: MeshCore flood `txdelay` (stock 0.5 →
/// 50), `direct.txdelay` (stock 0.2 → 20); Meshtastic multiplier of the
/// stock contention window (100 = stock).
class RepeatConfig {
  RepeatConfig({this.meshtastic = true, this.meshCore = true, this.mcTxDelayX100 = 50, this.mcDirectTxDelayX100 = 20, this.mtDelayX100 = 100});
  bool meshtastic, meshCore;
  int mcTxDelayX100, mcDirectTxDelayX100, mtDelayX100;

  int get flags => (meshtastic ? 1 : 0) | (meshCore ? 2 : 0);

  RepeatConfig copy() => RepeatConfig(meshtastic: meshtastic, meshCore: meshCore, mcTxDelayX100: mcTxDelayX100, mcDirectTxDelayX100: mcDirectTxDelayX100, mtDelayX100: mtDelayX100);

  @override
  bool operator ==(Object other) => other is RepeatConfig && other.flags == flags && other.mcTxDelayX100 == mcTxDelayX100 && other.mcDirectTxDelayX100 == mcDirectTxDelayX100 && other.mtDelayX100 == mtDelayX100;
  @override
  int get hashCode => Object.hash(flags, mcTxDelayX100, mcDirectTxDelayX100, mtDelayX100);
}

/// How our position (from the phone, SET_POSITION) goes on air
/// (GET_POSITION_CFG / SET_POSITION_CFG / POSITION_CFG).
class PositionConfig {
  PositionConfig({this.mtBroadcast = false, this.mtIntervalS = defaultIntervalS, this.mtPrecisionBits = defaultPrecisionBits, this.mcShare = false});
  /// Broadcast POSITION_APP on Meshtastic (and answer position requests).
  bool mtBroadcast;
  /// Put our position into MeshCore adverts.
  bool mcShare;
  /// Seconds between Meshtastic position broadcasts (node minimum 60).
  int mtIntervalS;
  /// Meshtastic `position_precision` bits: 32 = exact, lower = coarser (1..32).
  int mtPrecisionBits;

  static const defaultIntervalS = 900, minIntervalS = 60, defaultPrecisionBits = 13, exactPrecisionBits = 32;

  int get flags => (mtBroadcast ? 1 : 0) | (mcShare ? 2 : 0);

  PositionConfig copy() => PositionConfig(mtBroadcast: mtBroadcast, mtIntervalS: mtIntervalS, mtPrecisionBits: mtPrecisionBits, mcShare: mcShare);

  @override
  bool operator ==(Object other) => other is PositionConfig && other.flags == flags && other.mtIntervalS == mtIntervalS && other.mtPrecisionBits == mtPrecisionBits;
  @override
  int get hashCode => Object.hash(flags, mtIntervalS, mtPrecisionBits);
}

/// Approximate size in metres of the area a Meshtastic position truncated to
/// [bits] of precision falls in, as the Meshtastic apps show it
/// (23905787.925008 * 0.5^bits: 10 ≈ 23.3 km, 13 ≈ 2.9 km, 19 ≈ 45 m);
/// null for 32 (exact) or out-of-range values.
double? positionPrecisionMeters(int bits) {
  if (bits <= 0 || bits >= 32) return null;
  return 23905787.925008 / (1 << bits);
}

/// One hop of a trace: who (Meshtastic node / MeshCore 1-byte hash) and the
/// SNR it measured in quarter dB ([snrUnknown] = unknown).
class TraceHop {
  TraceHop(this.id, this.snrQ);
  final NodeId id;
  final int snrQ;

  static const snrUnknown = -128;
  bool get snrKnown => snrQ != snrUnknown;
  double get snrDb => snrQ / 4;
}

/// Largest frame body the node accepts (its framer drops longer frames).
const int maxFrameLen = 600;

bool _bytesEq(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Meshtastic radio settings (numbers as in meshtastic config.proto). The
/// defaults are stock Meshtastic ones (LongFast, default key, region unset).
class MeshtasticRadio {
  MeshtasticRadio({this.region = 0, this.usePreset = true, this.preset = 0, this.bandwidthHz = 0, this.spreadingFactor = 0, this.codingRate = 0, this.channelNum = 0, this.overrideFreqKhz = 0, this.txPowerDbm = 0, this.hopLimit = 3, this.channelName = '', List<int>? psk, this.okToMqtt = false}) : psk = Uint8List.fromList(psk ?? const [1]);

  /// `Config.LoRaConfig.RegionCode` (RU = 9, EU_868 = 3 ...).
  int region;
  bool usePreset;
  /// `ModemPreset` (LONG_FAST = 0 ...).
  int preset;
  /// Custom modem parameters; with [usePreset] they are sent as 0 (a
  /// non-zero coding rate would override the preset's, as stock firmware).
  int bandwidthHz, spreadingFactor;
  /// 5..8 = 4/5..4/8.
  int codingRate;
  /// Frequency slot, 1-based; 0 = from the primary channel name hash.
  int channelNum;
  /// Exact frequency in kHz; 0 = computed from region + slot.
  int overrideFreqKhz;
  /// dBm; 0 = the region's limit.
  int txPowerDbm;
  int hopLimit;
  /// Primary channel name ("" = preset name).
  String channelName;
  /// 0 bytes = no encryption, 1 byte = default key index (1 = "AQ=="),
  /// 16 / 32 bytes = AES key.
  Uint8List psk;
  /// `config.lora.config_ok_to_mqtt`: our own packets carry the OK_TO_MQTT
  /// bit, so MQTT gateways may upload them (trailing field on the wire).
  bool okToMqtt;

  MeshtasticRadio copy() => MeshtasticRadio(region: region, usePreset: usePreset, preset: preset, bandwidthHz: bandwidthHz, spreadingFactor: spreadingFactor, codingRate: codingRate, channelNum: channelNum, overrideFreqKhz: overrideFreqKhz, txPowerDbm: txPowerDbm, hopLimit: hopLimit, channelName: channelName, psk: psk, okToMqtt: okToMqtt);

  @override
  bool operator ==(Object other) => other is MeshtasticRadio && other.region == region && other.usePreset == usePreset && other.preset == preset && other.bandwidthHz == bandwidthHz && other.spreadingFactor == spreadingFactor && other.codingRate == codingRate && other.channelNum == channelNum && other.overrideFreqKhz == overrideFreqKhz && other.txPowerDbm == txPowerDbm && other.hopLimit == hopLimit && other.channelName == channelName && other.okToMqtt == okToMqtt && _bytesEq(other.psk, psk);
  @override
  int get hashCode => Object.hash(region, usePreset, preset, bandwidthHz, spreadingFactor, codingRate, channelNum, overrideFreqKhz, txPowerDbm, hopLimit, channelName, okToMqtt, Object.hashAll(psk));
}

/// A MeshCore group channel: name + 16 / 32-byte secret.
class MeshCoreChannel {
  MeshCoreChannel(this.name, List<int> secret) : secret = Uint8List.fromList(secret);
  String name;
  Uint8List secret;

  /// The well-known key of the MeshCore "Public" channel.
  static final publicSecret = Uint8List.fromList(const [0x8b, 0x33, 0x87, 0xe9, 0xc5, 0xcd, 0xea, 0x6a, 0xc9, 0xe5, 0xed, 0xba, 0xa1, 0x15, 0xcd, 0x72]);
  static MeshCoreChannel public() => MeshCoreChannel('Public', publicSecret);

  MeshCoreChannel copy() => MeshCoreChannel(name, secret);

  @override
  bool operator ==(Object other) => other is MeshCoreChannel && other.name == name && _bytesEq(other.secret, secret);
  @override
  int get hashCode => Object.hash(name, Object.hashAll(secret));
}

/// MeshCore advertised node types (`ADV_TYPE_*`).
const mcRoleChat = 1, mcRoleRepeater = 2, mcRoleRoom = 3, mcRoleSensor = 4;

/// MeshCore radio settings.
class MeshCoreRadio {
  MeshCoreRadio({required this.freqKhz, required this.bandwidthHz, required this.spreadingFactor, required this.codingRate, required this.txPowerDbm, List<MeshCoreChannel>? channels, this.role = mcRoleChat, this.repeater = false, this.repeaterName = '', this.repeaterId, List<int>? repeaterPublicKey})
      : channels = channels ?? [MeshCoreChannel.public()],
        repeaterPublicKey = Uint8List.fromList(repeaterPublicKey ?? const []);
  int freqKhz, bandwidthHz, spreadingFactor;
  /// 5..8 = 4/5..4/8.
  int codingRate;
  int txPowerDbm;
  /// Group channels; the first is normally "Public".
  List<MeshCoreChannel> channels;
  /// Advertised node role (`ADV_TYPE_*`, [mcRoleChat] ...). Only what other
  /// MeshCore nodes see in our adverts; relaying is the REPEAT setting
  /// (trailing field on the wire).
  int role;
  /// Also act as a separate MeshCore repeater "device" with its own key and
  /// name (second identity); relayed packets carry its hash.
  bool repeater;
  String repeaterName;
  /// Wanted first public-key byte (path hash) of the repeater; null = derived.
  int? repeaterId;
  /// The repeater's public key (node-computed; ignored in SET_RADIO).
  Uint8List repeaterPublicKey;

  MeshCoreRadio copy() => MeshCoreRadio(freqKhz: freqKhz, bandwidthHz: bandwidthHz, spreadingFactor: spreadingFactor, codingRate: codingRate, txPowerDbm: txPowerDbm, channels: [for (final c in channels) c.copy()], role: role, repeater: repeater, repeaterName: repeaterName, repeaterId: repeaterId, repeaterPublicKey: repeaterPublicKey);

  @override
  bool operator ==(Object other) {
    final o = other;
    if (o is! MeshCoreRadio || o.freqKhz != freqKhz || o.bandwidthHz != bandwidthHz || o.spreadingFactor != spreadingFactor || o.codingRate != codingRate || o.txPowerDbm != txPowerDbm || o.role != role || o.repeater != repeater || o.repeaterName != repeaterName || o.repeaterId != repeaterId || !_bytesEq(o.repeaterPublicKey, repeaterPublicKey) || o.channels.length != channels.length) return false;
    for (var i = 0; i < channels.length; i++) {
      if (o.channels[i] != channels[i]) return false;
    }
    return true;
  }
  @override
  int get hashCode => Object.hash(freqKhz, bandwidthHz, spreadingFactor, codingRate, txPowerDbm, role, Object.hashAll(channels), repeater, repeaterName, repeaterId, Object.hashAll(repeaterPublicKey));
}

/// Radio settings of both networks (GET_RADIO / SET_RADIO / RADIO). The
/// `mtEffective*` values are computed by the node (ignored in SET_RADIO).
class RadioConfig {
  RadioConfig({required this.meshtastic, required this.meshCore, this.mtEffectiveFreqKhz = 0, this.mtEffectiveBandwidthHz = 0, this.mtEffectiveSf = 0, this.mtEffectiveCr = 0});
  MeshtasticRadio meshtastic;
  MeshCoreRadio meshCore;
  int mtEffectiveFreqKhz, mtEffectiveBandwidthHz, mtEffectiveSf, mtEffectiveCr;

  RadioConfig copy() => RadioConfig(meshtastic: meshtastic.copy(), meshCore: meshCore.copy(), mtEffectiveFreqKhz: mtEffectiveFreqKhz, mtEffectiveBandwidthHz: mtEffectiveBandwidthHz, mtEffectiveSf: mtEffectiveSf, mtEffectiveCr: mtEffectiveCr);

  @override
  bool operator ==(Object other) => other is RadioConfig && other.meshtastic == meshtastic && other.meshCore == meshCore && other.mtEffectiveFreqKhz == mtEffectiveFreqKhz && other.mtEffectiveBandwidthHz == mtEffectiveBandwidthHz && other.mtEffectiveSf == mtEffectiveSf && other.mtEffectiveCr == mtEffectiveCr;
  @override
  int get hashCode => Object.hash(meshtastic, meshCore, mtEffectiveFreqKhz, mtEffectiveBandwidthHz, mtEffectiveSf, mtEffectiveCr);
}

/// Up to 16 MeshCore channels go on the wire (as the Rust codec).
const int maxMeshCoreChannels = 16;

class _W {
  _W(int type) {
    _b.addAll([frameStart, 0, 0, type]);
  }
  final List<int> _b = [];
  void u8(int v) => _b.add(v & 0xFF);
  void i8(int v) => _b.add(v & 0xFF);
  void u16(int v) => _b.addAll([v & 0xFF, (v >> 8) & 0xFF]);
  void u32(int v) => _b.addAll([v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF]);
  void i32(int v) => u32(v & 0xFFFFFFFF);
  void blob16(List<int> b) {
    final n = b.length > 65535 ? 65535 : b.length;
    u16(n);
    _b.addAll(b.sublist(0, n));
  }
  void bytes(List<int> b) {
    final n = b.length > 255 ? 255 : b.length;
    _b.add(n);
    _b.addAll(b.sublist(0, n));
  }
  void str(String s) => bytes(utf8Clip(s, 255));
  void id(NodeId id) {
    u8(id.proto.code);
    bytes(id.bytes);
  }
  void repeat(RepeatConfig c) {
    u8(c.flags);
    u16(c.mcTxDelayX100);
    u16(c.mcDirectTxDelayX100);
    u16(c.mtDelayX100);
  }
  void positionCfg(PositionConfig c) {
    u8(c.flags);
    u32(c.mtIntervalS);
    u8(c.mtPrecisionBits);
  }
  void radio(RadioConfig c) {
    final m = c.meshtastic;
    u8(m.region);
    u8(m.usePreset ? 1 : 0);
    u8(m.preset);
    u32(m.bandwidthHz);
    u8(m.spreadingFactor);
    u8(m.codingRate);
    u16(m.channelNum);
    u32(m.overrideFreqKhz);
    i8(m.txPowerDbm);
    u8(m.hopLimit);
    str(m.channelName);
    bytes(m.psk);
    final k = c.meshCore;
    u32(k.freqKhz);
    u32(k.bandwidthHz);
    u8(k.spreadingFactor);
    u8(k.codingRate);
    i8(k.txPowerDbm);
    final chans = k.channels.take(maxMeshCoreChannels).toList();
    u8(chans.length);
    for (final ch in chans) {
      str(ch.name);
      bytes(ch.secret);
    }
    u32(c.mtEffectiveFreqKhz);
    u32(c.mtEffectiveBandwidthHz);
    u8(c.mtEffectiveSf);
    u8(c.mtEffectiveCr);
    // Trailing, optional on decode (older frames end above).
    u8(m.okToMqtt ? 1 : 0);
    u8(k.role);
    u8(k.repeater ? 1 : 0);
    str(k.repeaterName);
    u8(k.repeaterId != null ? 1 : 0);
    u8(k.repeaterId ?? 0);
    bytes(k.repeaterPublicKey);
  }
  Uint8List finish() {
    final len = _b.length - headerLen;
    _b[1] = len & 0xFF;
    _b[2] = (len >> 8) & 0xFF;
    return Uint8List.fromList(_b);
  }
}

class _R {
  _R(this.d);
  final Uint8List d;
  int p = 0;
  int u8() {
    if (p >= d.length) throw const FormatException('truncated');
    return d[p++];
  }
  int i8() {
    final v = u8();
    return v > 127 ? v - 256 : v;
  }
  int u16() => u8() | (u8() << 8);
  int i16() {
    final v = u16();
    return v > 32767 ? v - 65536 : v;
  }
  int u32() => u8() | (u8() << 8) | (u8() << 16) | (u8() << 24);
  Uint8List blob16() {
    final n = u16();
    if (p + n > d.length) throw const FormatException('truncated');
    final out = Uint8List.sublistView(d, p, p + n);
    p += n;
    return out;
  }
  int i32() {
    final v = u32();
    return v > 0x7FFFFFFF ? v - 0x100000000 : v;
  }
  bool get more => p < d.length;
  Uint8List bytes() {
    final n = u8();
    if (p + n > d.length) throw const FormatException('truncated');
    final out = Uint8List.sublistView(d, p, p + n);
    p += n;
    return out;
  }
  String str() => utf8.decode(bytes(), allowMalformed: true);
  NodeId id() {
    final proto = Proto.fromCode(u8());
    final b = Uint8List.fromList(bytes());
    return NodeId(proto, b);
  }
  RepeatConfig repeat() {
    final f = u8();
    return RepeatConfig(meshtastic: f & 1 != 0, meshCore: f & 2 != 0, mcTxDelayX100: u16(), mcDirectTxDelayX100: u16(), mtDelayX100: u16());
  }
  RadioConfig radio() {
    final m = MeshtasticRadio(region: u8(), usePreset: u8() != 0, preset: u8(), bandwidthHz: u32(), spreadingFactor: u8(), codingRate: u8(), channelNum: u16(), overrideFreqKhz: u32(), txPowerDbm: i8(), hopLimit: u8(), channelName: str(), psk: bytes());
    final freq = u32(), bw = u32(), sf = u8(), cr = u8(), tx = i8();
    final n = u8();
    final chans = <MeshCoreChannel>[];
    for (var i = 0; i < n; i++) {
      final name = str();
      chans.add(MeshCoreChannel(name, bytes()));
    }
    final k = MeshCoreRadio(freqKhz: freq, bandwidthHz: bw, spreadingFactor: sf, codingRate: cr, txPowerDbm: tx, channels: chans);
    final c = RadioConfig(meshtastic: m, meshCore: k, mtEffectiveFreqKhz: u32(), mtEffectiveBandwidthHz: u32(), mtEffectiveSf: u8(), mtEffectiveCr: u8());
    // Trailing fields, absent in frames from older firmware.
    if (more) m.okToMqtt = u8() != 0;
    if (more) k.role = u8();
    if (more) {
      k.repeater = u8() != 0;
      k.repeaterName = str();
      final has = u8() != 0;
      final id = u8();
      k.repeaterId = has ? id : null;
      k.repeaterPublicKey = Uint8List.fromList(bytes());
    }
    return c;
  }
  PositionConfig positionCfg() {
    final f = u8();
    return PositionConfig(mtBroadcast: f & 1 != 0, mcShare: f & 2 != 0, mtIntervalS: u32(), mtPrecisionBits: u8());
  }
  List<TraceHop> hops() {
    final n = u8();
    return [for (var i = 0; i < n; i++) TraceHop(id(), i8())];
  }
}

abstract class Request {
  Uint8List encode();
}

class GetInfo extends Request {
  @override
  Uint8List encode() => _W(Req.getInfo).finish();
}

class GetNodes extends Request {
  @override
  Uint8List encode() => _W(Req.getNodes).finish();
}

class SendText extends Request {
  SendText(this.to, this.text, {this.reliability = 1});
  final NodeId to;
  final String text;
  final int reliability;
  @override
  Uint8List encode() {
    final w = _W(Req.sendText);
    w.id(to);
    w.u8(reliability);
    w.str(text);
    return w.finish();
  }
}

class SetName extends Request {
  SetName(this.name);
  final String name;
  @override
  Uint8List encode() => (_W(Req.setName)..str(name)).finish();
}

class GetSettings extends Request {
  @override
  Uint8List encode() => _W(Req.getSettings).finish();
}

class SetSettings extends Request {
  SetSettings(this.s);
  final Settings s;
  @override
  Uint8List encode() {
    final w = _W(Req.setSettings);
    w.str(s.name);
    w.u8(s.role);
    w.u8(s.profile);
    w.i8(s.txPowerDbm);
    w.u8(s.mode.code);
    w.u16(s.beaconIntervalS);
    return w.finish();
  }
}

class SetPosition extends Request {
  SetPosition(this.latE7, this.lonE7);
  final int latE7, lonE7;
  @override
  Uint8List encode() => (_W(Req.setPosition)..i32(latE7)..i32(lonE7)).finish();
}

/// Trace the route to a node. EveryMesh → TRACE (0x8A); a Meshtastic node
/// (`NodeId.meshtastic`) → Meshtastic traceroute, answered by TRACE_RESULT.
class Trace extends Request {
  Trace(this.to);
  final NodeId to;
  @override
  Uint8List encode() => (_W(Req.trace)..id(to)).finish();
}

class GetNetworks extends Request {
  @override
  Uint8List encode() => _W(Req.getNetworks).finish();
}

class SetMode extends Request {
  SetMode(this.mode);
  final Mode mode;
  @override
  Uint8List encode() => (_W(Req.setMode)..u8(mode.code)).finish();
}

class GetStatus extends Request {
  @override
  Uint8List encode() => _W(Req.getStatus).finish();
}

class Announce extends Request {
  @override
  Uint8List encode() => _W(Req.announce).finish();
}

class GetMessages extends Request {
  GetMessages(this.afterSeq);
  final int afterSeq;
  @override
  Uint8List encode() => (_W(Req.getMessages)..u32(afterSeq)).finish();
}

class SetTime extends Request {
  SetTime(this.unixS);
  final int unixS;
  @override
  Uint8List encode() => (_W(Req.setTime)..u32(unixS)).finish();
}

class Reboot extends Request {
  @override
  Uint8List encode() => _W(Req.reboot).finish();
}

class GetIdentities extends Request {
  @override
  Uint8List encode() => _W(Req.getIdentities).finish();
}

/// Save Wi-Fi credentials on the node. Empty [ssid] turns Wi-Fi off.
class SetWifi extends Request {
  SetWifi(this.ssid, this.password);
  SetWifi.off() : ssid = '', password = '';
  final String ssid, password;
  @override
  Uint8List encode() => (_W(Req.setWifi)..str(ssid)..str(password)).finish();
}

class GetWifi extends Request {
  @override
  Uint8List encode() => _W(Req.getWifi).finish();
}

/// Ask the node to scan nearby 2.4 GHz Wi-Fi access points. Answered by zero
/// or more [WifiApResponse] frames followed by [EndResponse(Req.scanWifi)].
class ScanWifi extends Request {
  @override
  Uint8List encode() => _W(Req.scanWifi).finish();
}

class GetBatteryCal extends Request {
  @override
  Uint8List encode() => _W(Req.getBatteryCal).finish();
}

class SetBatteryCal extends Request {
  SetBatteryCal(this.permille, {this.displayMode = 1});
  final int permille;
  final int displayMode;
  @override
  Uint8List encode() => (_W(Req.setBatteryCal)..u16(permille)..u8(displayMode)).finish();
}

/// A MeshCore contact's 32-byte public key, so the node can decrypt and ACK
/// its direct messages (persisted on the node). Answered by END.
class AddPeer extends Request {
  AddPeer(this.publicKey);
  final List<int> publicKey;
  @override
  Uint8List encode() => (_W(Req.addPeer)..bytes(publicKey)).finish();
}

/// Repeater settings and counters; answered by REPEAT.
class GetRepeat extends Request {
  @override
  Uint8List encode() => _W(Req.getRepeat).finish();
}

/// Change and persist the repeater settings; answered by END.
class SetRepeat extends Request {
  SetRepeat(this.config);
  final RepeatConfig config;
  @override
  Uint8List encode() => (_W(Req.setRepeat)..repeat(config)).finish();
}

/// MeshCore trace along explicit 1-byte repeater hashes, the full round trip
/// as in the stock CLI (`trace a,b,a`); answered by TRACE_RESULT.
class TracePath extends Request {
  TracePath(this.path);
  final List<int> path;
  @override
  Uint8List encode() => (_W(Req.tracePath)..bytes(path)).finish();
}

/// Radio / network settings of both networks; answered by RADIO.
class GetRadio extends Request {
  @override
  Uint8List encode() => _W(Req.getRadio).finish();
}

/// Change and persist the radio settings of both networks (applied without a
/// reboot); answered by RADIO with the effective values, or ERROR.
class SetRadio extends Request {
  SetRadio(this.config);
  final RadioConfig config;
  @override
  Uint8List encode() => (_W(Req.setRadio)..radio(config)).finish();
}

/// Position sharing settings; answered by POSITION_CFG.
class GetPositionConfig extends Request {
  @override
  Uint8List encode() => _W(Req.getPositionCfg).finish();
}

/// Change and persist position sharing; answered by POSITION_CFG, or ERROR
/// (interval < 60 s, precision not 1..32).
class SetPositionConfig extends Request {
  SetPositionConfig(this.config);
  final PositionConfig config;
  @override
  Uint8List encode() => (_W(Req.setPositionCfg)..positionCfg(config)).finish();
}

class Ping extends Request {
  Ping(this.n);
  final int n;
  @override
  Uint8List encode() => (_W(Req.ping)..u32(n)).finish();
}

// ------------------------------------------------------------ responses

sealed class Response {
  /// Decode one frame (type byte + payload). Throws [FormatException].
  static Response decode(Uint8List frame) {
    final r = _R(frame);
    final t = r.u8();
    switch (t) {
      case Resp.info:
        r.u8(); // protocol version
        final name = r.str();
        final id = r.id();
        final pk = Uint8List.fromList(r.bytes());
        return InfoResponse(NodeInfo(name: name, id: id, publicKey: pk, role: r.u8(), firmware: r.str(), frequencyHz: r.u32(), bandwidthHz: r.u32(), spreadingFactor: r.u8(), codingRate: r.u8(), txPowerDbm: r.i8(), capabilities: r.u16()));
      case Resp.node:
        final n = NodeEntry(id: r.id(), name: r.str(), rssiDbm: r.i16(), snrQ: r.i8(), security: Security.fromCode(r.u8()), hops: r.u8(), flags: r.u8(), lastSeenS: r.u32());
        if (r.more) {
          final lat = r.i32();
          final lon = r.i32();
          return NodeResponse(NodeEntry(id: n.id, name: n.name, rssiDbm: n.rssiDbm, snrQ: n.snrQ, security: n.security, hops: n.hops, flags: n.flags, lastSeenS: n.lastSeenS, latE7: lat, lonE7: lon));
        }
        return NodeResponse(n);
      case Resp.sendResult:
        return SendResult(r.u32(), r.u8() != 0, r.u8());
      case Resp.message:
        final m = Message(seq: r.u32(), from: r.id(), fromName: r.str(), channel: r.str(), text: r.str(), security: Security.fromCode(r.u8()), rssiDbm: r.i16(), snrQ: r.i8(), hops: r.u8(), ageS: r.u32());
        final via = r.more ? r.str() : '';
        return MessageResponse(Message(seq: m.seq, from: m.from, fromName: m.fromName, channel: m.channel, text: m.text, security: m.security, rssiDbm: m.rssiDbm, snrQ: m.snrQ, hops: m.hops, ageS: m.ageS, via: via));
      case Resp.delivery:
        final handle = r.u32();
        final st = r.u8();
        return DeliveryUpdate(handle, Delivery.values.elementAtOrNull(st) ?? Delivery.failed, r.u8());
      case Resp.network:
        return NetworkResponse(Network(proto: Proto.fromCode(r.u8()), name: r.str(), nodes: r.u8(), rssiDbm: r.i16(), frames: r.u32(), lastSeenS: r.u32()));
      case Resp.status:
        return StatusResponse(Status(mode: Mode.fromCode(r.u8()), batteryMv: r.u16(), uptimeS: r.u32(), neighbors: r.u8(), zone: r.u8(), sessions: r.u8(), rxFrames: r.u32(), txFrames: r.u32(), dutyPermille: r.u16(), unread: r.u8(), lastRssiDbm: r.i16(), lastSnrQ: r.i8()));
      case Resp.event:
        final k = r.u8();
        switch (k) {
          case 1:
            return EventResponse(NeighborUp(r.id()));
          case 2:
            return EventResponse(NeighborDown(r.id()));
          case 3:
            return EventResponse(SessionEstablished(r.id()));
          case 4:
            return EventResponse(RouteFound(r.id(), r.u8()));
          case 5:
            return EventResponse(RouteLost(r.id()));
          case 6:
            return EventResponse(ModeChanged(Mode.fromCode(r.u8())));
          default:
            throw FormatException('event $k');
        }
      case Resp.legacyImage:
        // Old EveryMesh firmware may still push IMAGE frames; images are
        // gone from the app, so accept and drop them without parsing.
        return IgnoredResponse(t);
      case Resp.trace:
        final to = r.id();
        final reached = r.u8() != 0;
        final rtt = r.u32();
        final n = r.u8();
        final hops = <NodeId>[for (var i = 0; i < n; i++) r.id()];
        return TraceResponse(to, reached, hops, rtt);
      case Resp.settings:
        return SettingsResponse(Settings(name: r.str(), role: r.u8(), profile: r.u8(), txPowerDbm: r.i8(), mode: Mode.fromCode(r.u8()), beaconIntervalS: r.u16()));
      case Resp.end:
        return EndResponse(r.u8());
      case Resp.identities:
        final pk = Uint8List.fromList(r.bytes());
        final mcName = r.str(), mtNum = r.u32(), mtLong = r.str(), mtShort = r.str();
        // Trailing Meshtastic PKI key (absent from older firmware).
        final mtPk = r.p < r.d.length ? Uint8List.fromList(r.bytes()) : Uint8List(0);
        return IdentitiesResponse(Identities(meshCorePublicKey: pk, meshCoreName: mcName, meshtasticNum: mtNum, meshtasticLong: mtLong, meshtasticShort: mtShort, meshtasticPublicKey: mtPk));
      case Resp.wifi:
        final st = r.u8();
        final ssid = r.str();
        final ip = Uint8List.fromList(r.bytes());
        return WifiResponse(WifiStatus(state: WifiState.fromCode(st), ssid: ssid, ipv4: ip, rssiDbm: r.more ? r.i8() : 0));
      case Resp.wifiAp:
        return WifiApResponse(WifiAp(ssid: r.str(), rssiDbm: r.i8(), channel: r.u8(), secured: r.u8() != 0));
      case Resp.batteryCal:
        return BatteryCalResponse(permille: r.u16(), rawMv: r.u16(), displayMode: r.more ? r.u8() : 1);
      case Resp.repeat:
        return RepeatResponse(r.repeat(), relaysSent: r.u32(), dropped: r.u32(), airtimePermille: r.u16());
      case Resp.traceResult:
        final proto = Proto.fromCode(r.u8());
        final target = r.id();
        final reached = r.u8() != 0;
        final rtt = r.u32();
        final towards = r.hops();
        final back = r.hops();
        return TraceResultResponse(proto: proto, target: target, reached: reached, rttMs: rtt, towards: towards, back: back);
      case Resp.radio:
        return RadioResponse(r.radio());
      case Resp.positionCfg:
        return PositionConfigResponse(r.positionCfg());
      case Resp.pong:
        return Pong(r.u32());
      case Resp.error:
        return ErrorResponse(r.u8(), r.str());
      default:
        throw FormatException('type $t');
    }
  }
}

class InfoResponse extends Response {
  InfoResponse(this.info);
  final NodeInfo info;
}

class NodeResponse extends Response {
  NodeResponse(this.node);
  final NodeEntry node;
}

class SendResult extends Response {
  SendResult(this.handle, this.accepted, this.reason);
  final int handle, reason;
  final bool accepted;
}

class MessageResponse extends Response {
  MessageResponse(this.message);
  final Message message;
}

class DeliveryUpdate extends Response {
  DeliveryUpdate(this.handle, this.state, this.reason);
  final int handle, reason;
  final Delivery state;
}

class NetworkResponse extends Response {
  NetworkResponse(this.network);
  final Network network;
}

class StatusResponse extends Response {
  StatusResponse(this.status);
  final Status status;
}

class EventResponse extends Response {
  EventResponse(this.event);
  final Event event;
}

class EndResponse extends Response {
  EndResponse(this.kind);
  final int kind;
}

class Pong extends Response {
  Pong(this.n);
  final int n;
}

/// A known frame type the app deliberately ignores (e.g. legacy IMAGE).
class IgnoredResponse extends Response {
  IgnoredResponse(this.type);
  final int type;
}

class TraceResponse extends Response {
  TraceResponse(this.to, this.reached, this.hops, this.rttMs);
  final NodeId to;
  final bool reached;
  final List<NodeId> hops;
  final int rttMs;
}

class RepeatResponse extends Response {
  RepeatResponse(this.config, {required this.relaysSent, required this.dropped, required this.airtimePermille});
  final RepeatConfig config;
  final int relaysSent, dropped, airtimePermille;
}

/// Result of TRACE (Meshtastic) or TRACE_PATH (MeshCore). [back] is filled
/// for Meshtastic only.
class TraceResultResponse extends Response {
  TraceResultResponse({required this.proto, required this.target, required this.reached, required this.rttMs, required this.towards, required this.back});
  final Proto proto;
  final NodeId target;
  final bool reached;
  final int rttMs;
  final List<TraceHop> towards, back;
}

/// Radio settings of both networks (answer to GET_RADIO / SET_RADIO).
class RadioResponse extends Response {
  RadioResponse(this.config);
  final RadioConfig config;
}

/// Position sharing settings (answer to GET/SET_POSITION_CFG).
class PositionConfigResponse extends Response {
  PositionConfigResponse(this.config);
  final PositionConfig config;
}

class SettingsResponse extends Response {
  SettingsResponse(this.settings);
  final Settings settings;
}

/// The node's own identities on the foreign networks (for QR sharing).
class Identities {
  Identities({required this.meshCorePublicKey, required this.meshCoreName, required this.meshtasticNum, required this.meshtasticLong, required this.meshtasticShort, Uint8List? meshtasticPublicKey}) : meshtasticPublicKey = meshtasticPublicKey ?? Uint8List(0);
  /// Meshtastic PKI (X25519) public key; empty on firmware without PKI.
  final Uint8List meshtasticPublicKey;
  final Uint8List meshCorePublicKey;
  final String meshCoreName;
  final int meshtasticNum;
  final String meshtasticLong, meshtasticShort;

  String get meshCoreKeyHex => _hex(meshCorePublicKey);
  /// Meshtastic user id, `!` + 8 lowercase hex digits.
  String get meshtasticId => '!${meshtasticNum.toRadixString(16).padLeft(8, '0')}';
}

class IdentitiesResponse extends Response {
  IdentitiesResponse(this.identities);
  final Identities identities;
}

enum WifiState {
  off(0),
  connecting(1),
  connected(2),
  failed(3);

  const WifiState(this.code);
  final int code;
  static WifiState fromCode(int v) => WifiState.values.firstWhere((s) => s.code == v, orElse: () => WifiState.failed);
}

class WifiStatus {
  WifiStatus({required this.state, required this.ssid, required this.ipv4, required this.rssiDbm});
  final WifiState state;
  final String ssid;
  /// 4 bytes when connected, else empty.
  final Uint8List ipv4;
  /// 0 = unknown.
  final int rssiDbm;

  String? get ip => ipv4.length == 4 ? ipv4.join('.') : null;
  /// Base URL of the node's HTTP API, when connected.
  String? get apiBase => state == WifiState.connected && ip != null ? 'http://$ip/' : null;
}

class WifiResponse extends Response {
  WifiResponse(this.wifi);
  final WifiStatus wifi;
}

class WifiAp {
  WifiAp({required this.ssid, required this.rssiDbm, required this.channel, required this.secured});
  final String ssid;
  final int rssiDbm;
  final int channel;
  final bool secured;
}

class WifiApResponse extends Response {
  WifiApResponse(this.ap);
  final WifiAp ap;
}

class BatteryCalResponse extends Response {
  BatteryCalResponse({required this.permille, required this.rawMv, this.displayMode = 1});
  final int permille;
  final int rawMv;
  final int displayMode;
}

class ErrorResponse extends Response {
  ErrorResponse(this.code, this.text);
  final int code;
  final String text;
}

/// Reassembles frames from BLE notifications (resyncs on the start byte).
class Framer {
  Framer({this.max = 600});
  final int max;
  final List<int> _buf = [];

  List<Uint8List> push(List<int> bytes) {
    _buf.addAll(bytes);
    final out = <Uint8List>[];
    while (true) {
      final i = _buf.indexOf(frameStart);
      if (i < 0) {
        _buf.clear();
        break;
      }
      if (i > 0) _buf.removeRange(0, i);
      if (_buf.length < headerLen) break;
      final len = _buf[1] | (_buf[2] << 8);
      if (len == 0 || len > max) {
        _buf.removeAt(0);
        continue;
      }
      if (_buf.length < headerLen + len) break;
      out.add(Uint8List.fromList(_buf.sublist(headerLen, headerLen + len)));
      _buf.removeRange(0, headerLen + len);
    }
    return out;
  }
}

/// UTF-8 bytes of [s], at most [maxBytes], cut on a character boundary so a
/// multi-byte character (Cyrillic is 2 bytes, emoji 4) is never split.
Uint8List utf8Clip(String s, int maxBytes) {
  final enc = utf8.encode(s);
  if (enc.length <= maxBytes) return enc;
  var n = maxBytes;
  // enc[n] is the first byte left out: while it is a continuation byte
  // (10xxxxxx) the character it belongs to started before the cut.
  while (n > 0 && (enc[n] & 0xC0) == 0x80) {
    n--;
  }
  return Uint8List.sublistView(enc, 0, n);
}

/// [s] shortened to at most [maxBytes] of UTF-8, on a character boundary.
String utf8ClipString(String s, int maxBytes) => utf8.decode(utf8Clip(s, maxBytes));
