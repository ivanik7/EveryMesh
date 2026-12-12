/// Contact share links compatible with the official apps.
///
/// MeshCore (docs/qr_codes.md in meshcore-dev/MeshCore):
///   `meshcore://contact/add?name=<urlenc>&public_key=<hex64>&type=<1..4>`
///   plus the older "biz card" `meshcore://<hex of a self-advert packet>`.
/// Meshtastic (Meshtastic-Android, core/model/.../SharedContact.kt):
///   `https://meshtastic.org/v/#<base64url(SharedContact protobuf)>`
///   SharedContact { uint32 node_num = 1; User user = 2; bool should_ignore = 3; bool manually_verified = 4; }
///   User { string id = 1; string long_name = 2; string short_name = 3; ...; bytes public_key = 8; }
library;

import 'dart:convert';
import 'dart:typed_data';

import 'companion.dart' show NodeId, Proto;

String _hex(List<int> b) => b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

Uint8List? _unhex(String s) {
  if (s.length.isOdd || !RegExp(r'^[0-9a-fA-F]*$').hasMatch(s)) return null;
  return Uint8List.fromList([for (var i = 0; i < s.length; i += 2) int.parse(s.substring(i, i + 2), radix: 16)]);
}

/// A contact taken from (or rendered into) a share link.
class SharedContact {
  SharedContact.meshCore({required this.name, required Uint8List publicKey, this.type = 1})
      : proto = Proto.meshCore,
        key = publicKey,
        nodeNum = 0,
        shortName = '';
  SharedContact.meshtastic({required this.nodeNum, required this.name, this.shortName = '', Uint8List? publicKey})
      : proto = Proto.meshtastic,
        key = publicKey ?? Uint8List(0),
        type = 1;

  final Proto proto;
  /// MeshCore: long name; Meshtastic: long_name.
  final String name;
  final String shortName;
  /// MeshCore: 32-byte public key (the address). Meshtastic: user.public_key (may be empty).
  final Uint8List key;
  /// Meshtastic node number.
  final int nodeNum;
  /// MeshCore contact type (1 chat, 2 repeater, 3 room, 4 sensor).
  final int type;

  /// Meshtastic user id `!xxxxxxxx`.
  String get meshtasticId => '!${nodeNum.toRadixString(16).padLeft(8, '0')}';

  /// Address in the companion protocol, for SEND_TEXT.
  NodeId get nodeId {
    if (proto == Proto.meshtastic) {
      final b = ByteData(4)..setUint32(0, nodeNum, Endian.little);
      return NodeId(Proto.meshtastic, b.buffer.asUint8List());
    }
    return NodeId(Proto.meshCore, Uint8List.fromList(key));
  }

  /// Human id: hex key or `!node`.
  String get displayId => proto == Proto.meshtastic ? meshtasticId : _hex(key);

  /// The share link in the official app format.
  String toLink() => proto == Proto.meshtastic ? meshtasticContactUrl(this) : meshCoreContactUri(name, key, type: type);

  Map<String, dynamic> toJson() => {'p': proto.code, 'n': name, 's': shortName, 'k': base64Encode(key), 'num': nodeNum, 't': type};
  factory SharedContact.fromJson(Map<String, dynamic> j) {
    final key = base64Decode(j['k'] as String? ?? '');
    if (j['p'] == Proto.meshtastic.code) return SharedContact.meshtastic(nodeNum: j['num'] as int, name: j['n'] as String? ?? '', shortName: j['s'] as String? ?? '', publicKey: key);
    return SharedContact.meshCore(name: j['n'] as String? ?? '', publicKey: key, type: j['t'] as int? ?? 1);
  }
}

/// What a scanned / pasted text turned out to be.
sealed class ParsedLink {}

class ContactLink extends ParsedLink {
  ContactLink(this.contact);
  final SharedContact contact;
}

/// Recognised but not supported (channel links of [proto]).
class UnsupportedLink extends ParsedLink {
  UnsupportedLink(this.proto);
  final Proto proto;
}

enum InvalidLinkKind { meshCoreBadKey, meshCoreUnknown, meshtasticUnknownKind, meshtasticBadContact, notALink }

/// Not a usable link. [kind] is localized by the UI; [detail] is raw
/// technical text (a path segment or a decoder message).
class InvalidLink extends ParsedLink {
  InvalidLink(this.kind, [this.detail = '']);
  final InvalidLinkKind kind;
  final String detail;
}

// ------------------------------------------------------------ MeshCore

const meshCoreContactPrefix = 'meshcore://contact/add';

String meshCoreContactUri(String name, List<int> publicKey, {int type = 1}) =>
    '$meshCoreContactPrefix?name=${Uri.encodeQueryComponent(name)}&public_key=${_hex(publicKey)}&type=$type';

ParsedLink _parseMeshCore(String s) {
  final rest = s.substring('meshcore://'.length);
  if (rest.startsWith('contact/add')) {
    final q = rest.contains('?') ? Uri.splitQueryString(rest.substring(rest.indexOf('?') + 1)) : const <String, String>{};
    final key = _unhex(q['public_key'] ?? '');
    if (key == null || key.length != 32) return InvalidLink(InvalidLinkKind.meshCoreBadKey);
    return ContactLink(SharedContact.meshCore(name: q['name'] ?? '', publicKey: key, type: int.tryParse(q['type'] ?? '') ?? 1));
  }
  if (rest.startsWith('channel/add')) return UnsupportedLink(Proto.meshCore);
  // Biz card: hex of a self-advert packet.
  final bytes = _unhex(rest.trim());
  if (bytes != null && bytes.isNotEmpty) {
    final c = parseMeshCoreAdvert(bytes);
    if (c != null) return ContactLink(c);
  }
  return InvalidLink(InvalidLinkKind.meshCoreUnknown);
}

/// Parse a MeshCore advert packet (header, [transport codes], path_len, path,
/// payload = pub_key 32 | timestamp 4 | signature 64 | app_data). The
/// signature is not checked.
SharedContact? parseMeshCoreAdvert(Uint8List b) {
  try {
    var i = 0;
    final header = b[i++];
    if ((header >> 2) & 0x0F != 0x04) return null; // PAYLOAD_TYPE_ADVERT
    final route = header & 0x03;
    if (route == 0 || route == 3) i += 4;
    final pathLen = b[i++];
    i += (pathLen & 63) * ((pathLen >> 6) + 1);
    if (b.length < i + 32 + 4 + 64 + 1) return null;
    final key = Uint8List.fromList(b.sublist(i, i + 32));
    i += 32 + 4 + 64;
    final flags = b[i++];
    if (flags & 0x10 != 0) i += 8;
    if (flags & 0x20 != 0) i += 2;
    if (flags & 0x40 != 0) i += 2;
    final name = (flags & 0x80 != 0 && i < b.length) ? utf8.decode(b.sublist(i), allowMalformed: true).replaceAll('\u0000', '').replaceAll(RegExp('\uFFFD+\$'), '') : '';
    return SharedContact.meshCore(name: name, publicKey: key, type: flags & 0x0F == 0 ? 1 : flags & 0x0F);
  } on RangeError {
    return null;
  }
}

// ------------------------------------------------------------ Meshtastic

const meshtasticContactPrefix = 'https://meshtastic.org/v/#';

class _Pb {
  final List<int> b = [];
  void varint(int v) {
    while (v >= 0x80) {
      b.add((v & 0x7F) | 0x80);
      v >>= 7;
    }
    b.add(v);
  }
  void tag(int field, int wire) => varint((field << 3) | wire);
  void uint(int field, int v) {
    if (v == 0) return; // proto3 default, omitted
    tag(field, 0);
    varint(v);
  }
  void len(int field, List<int> data) {
    if (data.isEmpty) return;
    tag(field, 2);
    varint(data.length);
    b.addAll(data);
  }
  void str(int field, String s) => len(field, utf8.encode(s));
}

/// SharedContact protobuf bytes (node_num, user{id, long_name, short_name, public_key}).
Uint8List encodeMeshtasticSharedContact(SharedContact c) {
  final user = _Pb()
    ..str(1, c.meshtasticId)
    ..str(2, c.name)
    ..str(3, c.shortName)
    ..len(8, c.key);
  final pb = _Pb()
    ..uint(1, c.nodeNum)
    ..len(2, user.b);
  return Uint8List.fromList(pb.b);
}

/// Like Meshtastic-Android: okio `ByteString.base64Url()` (URL-safe, padded).
String meshtasticContactUrl(SharedContact c) => '$meshtasticContactPrefix${base64Url.encode(encodeMeshtasticSharedContact(c))}';

class _PbReader {
  _PbReader(this.d);
  final Uint8List d;
  int p = 0;
  bool get more => p < d.length;
  int varint() {
    var v = 0, shift = 0;
    while (true) {
      if (p >= d.length || shift > 63) throw const FormatException('varint');
      final x = d[p++];
      v |= (x & 0x7F) << shift;
      if (x & 0x80 == 0) return v;
      shift += 7;
    }
  }
  Uint8List bytes() {
    final n = varint();
    if (n < 0 || p + n > d.length) throw const FormatException('length');
    final out = Uint8List.sublistView(d, p, p + n);
    p += n;
    return out;
  }
  void skip(int wire) {
    switch (wire) {
      case 0:
        varint();
      case 1:
        p += 8;
      case 2:
        bytes();
      case 5:
        p += 4;
      default:
        throw FormatException('wire type $wire');
    }
    if (p > d.length) throw const FormatException('truncated');
  }
}

SharedContact decodeMeshtasticSharedContact(Uint8List data) {
  final r = _PbReader(data);
  var num = 0;
  var id = '', long = '', short = '';
  var key = Uint8List(0);
  while (r.more) {
    final t = r.varint();
    final field = t >> 3, wire = t & 7;
    if (field == 1 && wire == 0) {
      num = r.varint() & 0xFFFFFFFF;
    } else if (field == 2 && wire == 2) {
      final u = _PbReader(r.bytes());
      while (u.more) {
        final ut = u.varint();
        final uf = ut >> 3, uw = ut & 7;
        if (uw == 2 && (uf == 1 || uf == 2 || uf == 3 || uf == 8)) {
          final v = u.bytes();
          switch (uf) {
            case 1:
              id = utf8.decode(v, allowMalformed: true);
            case 2:
              long = utf8.decode(v, allowMalformed: true);
            case 3:
              short = utf8.decode(v, allowMalformed: true);
            case 8:
              key = Uint8List.fromList(v);
          }
        } else {
          u.skip(uw);
        }
      }
    } else {
      r.skip(wire);
    }
  }
  if (num == 0 && id.startsWith('!')) num = int.tryParse(id.substring(1), radix: 16) ?? 0;
  if (num == 0) throw const FormatException('no node number');
  return SharedContact.meshtastic(nodeNum: num, name: long, shortName: short, publicKey: key);
}

Uint8List _b64urlLoose(String s) {
  var t = s.trim().replaceAll('-', '+').replaceAll('_', '/').replaceAll('=', '');
  while (t.length % 4 != 0) {
    t += '=';
  }
  return base64.decode(t);
}

// ------------------------------------------------------------ entry point

/// Parse a scanned or pasted string.
ParsedLink parseShareLink(String input) {
  final s = input.trim();
  final lower = s.toLowerCase();
  if (lower.startsWith('meshcore://')) return _parseMeshCore(s);
  final m = RegExp(r'^(?:https?://)?(?:www\.)?meshtastic\.org/([a-z])/?(?:\?[^#]*)?#(.*)$', caseSensitive: false).firstMatch(s);
  if (m != null) {
    final kind = m.group(1)!.toLowerCase();
    if (kind == 'e') return UnsupportedLink(Proto.meshtastic);
    if (kind != 'v') return InvalidLink(InvalidLinkKind.meshtasticUnknownKind, kind);
    try {
      return ContactLink(decodeMeshtasticSharedContact(_b64urlLoose(m.group(2)!)));
    } on FormatException catch (e) {
      return InvalidLink(InvalidLinkKind.meshtasticBadContact, e.message);
    }
  }
  return InvalidLink(InvalidLinkKind.notALink);
}
