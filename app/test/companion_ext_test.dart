import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:everymesh/protocol/companion.dart';

Uint8List body(Uint8List frame) {
  // Strip 0xAA | len:u16le, check the length.
  expect(frame[0], 0xAA);
  expect(frame[1] | (frame[2] << 8), frame.length - 3);
  return Uint8List.sublistView(frame, 3);
}

void main() {
  test('GET_IDENTITIES / GET_WIFI are empty frames', () {
    expect(GetIdentities().encode(), [0xAA, 1, 0, 0x14]);
    expect(GetWifi().encode(), [0xAA, 1, 0, 0x16]);
  });

  test('SET_WIFI encodes ssid:str, password:str', () {
    expect(body(SetWifi('Home', 'pw12').encode()), [0x15, 4, ...utf8.encode('Home'), 4, ...utf8.encode('pw12')]);
    expect(body(SetWifi.off().encode()), [0x15, 0, 0]);
  });

  test('IDENTITIES decodes', () {
    final pk = List.generate(32, (i) => i);
    final frame = Uint8List.fromList([0x90, 32, ...pk, 4, ...utf8.encode('Node'), 0x31, 0x43, 0x52, 0x42, 3, ...utf8.encode('Big'), 2, ...utf8.encode('BG')]);
    final r = Response.decode(frame) as IdentitiesResponse;
    expect(r.identities.meshCorePublicKey, pk);
    expect(r.identities.meshCoreName, 'Node');
    expect(r.identities.meshtasticNum, 0x42524331);
    expect(r.identities.meshtasticId, '!42524331');
    expect(r.identities.meshtasticLong, 'Big');
    expect(r.identities.meshtasticShort, 'BG');
    expect(r.identities.meshCoreKeyHex.length, 64);
  });

  test('WIFI decodes connected and off', () {
    final c = Response.decode(Uint8List.fromList([0x91, 2, 2, ...utf8.encode('AP'), 4, 192, 168, 1, 50, 0xC4])) as WifiResponse;
    expect(c.wifi.state, WifiState.connected);
    expect(c.wifi.ssid, 'AP');
    expect(c.wifi.ip, '192.168.1.50');
    expect(c.wifi.rssiDbm, -60);
    expect(c.wifi.apiBase, 'http://192.168.1.50/');
    final off = Response.decode(Uint8List.fromList([0x91, 0, 0, 0, 0])) as WifiResponse;
    expect(off.wifi.state, WifiState.off);
    expect(off.wifi.ip, isNull);
    expect(off.wifi.apiBase, isNull);
  });

  test('framer passes new frames', () {
    final f = Framer();
    final out = f.push([0xAA, 5, 0, 0x91, 3, 0, 0, 0]);
    expect(out.length, 1);
    expect((Response.decode(out.first) as WifiResponse).wifi.state, WifiState.failed);
  });

  test('mode 0 (old native) decodes as scan', () {
    expect(Mode.fromCode(0), Mode.scan);
    expect(Mode.offered, [Mode.scan, Mode.meshCore, Mode.meshtastic]);
  });

  test('legacy IMAGE frame (0x8B) is ignored, not an error', () {
    // seq:u32, from:id, name, kind, rssi, hops, age, blob16 — or even truncated.
    final full = Uint8List.fromList([0x8B, 1, 0, 0, 0, 0, 1, 2, 3, 4, 5, 6, 7, 8, 0, 0, 0xC4, 0xFF, 0, 0, 0, 0, 0, 2, 0, 0x54, 0x48]);
    expect(Response.decode(full), isA<IgnoredResponse>());
    expect(Response.decode(Uint8List.fromList([0x8B])), isA<IgnoredResponse>());
  });
}
