import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:everymesh/protocol/companion.dart';
import 'package:everymesh/protocol/share_links.dart';

Uint8List unhex(String s) => Uint8List.fromList([for (var i = 0; i < s.length; i += 2) int.parse(s.substring(i, i + 2), radix: 16)]);

void main() {
  group('MeshCore', () {
    // Example from meshcore-dev/MeshCore docs/qr_codes.md.
    const docExample = 'meshcore://contact/add?name=Example+Contact&public_key=9cd8fcf22a47333b591d96a2b848b73f457b1bb1a3ea2453a885f9e5787765b1&type=1';

    test('encodes the documented example exactly', () {
      final key = unhex('9cd8fcf22a47333b591d96a2b848b73f457b1bb1a3ea2453a885f9e5787765b1');
      expect(meshCoreContactUri('Example Contact', key), docExample);
    });

    test('parses the documented example', () {
      final r = parseShareLink(docExample) as ContactLink;
      expect(r.contact.proto, Proto.meshCore);
      expect(r.contact.name, 'Example Contact');
      expect(r.contact.type, 1);
      expect(r.contact.nodeId.bytes.length, 32);
      expect(r.contact.nodeId.canonical, 'meshcore:9cd8fcf22a47333b591d96a2b848b73f457b1bb1a3ea2453a885f9e5787765b1');
    });

    test('round-trips a Cyrillic name', () {
      final c = SharedContact.meshCore(name: 'Тестовый контакт', publicKey: Uint8List.fromList(List.generate(32, (i) => i)));
      final back = (parseShareLink(c.toLink()) as ContactLink).contact;
      expect(back.name, 'Тестовый контакт');
      expect(back.key, c.key);
    });

    test('channel link is recognised but unsupported', () {
      expect(parseShareLink('meshcore://channel/add?name=Public&secret=8b3387e9c5cdea6ac9e5edbaa115cd72'), isA<UnsupportedLink>());
    });

    test('rejects a short key', () {
      expect(parseShareLink('meshcore://contact/add?name=x&public_key=abcd&type=1'), isA<InvalidLink>());
    });

    test('parses a biz card (self advert hex)', () {
      final key = List.generate(32, (i) => 0xA0 + (i % 16));
      final pkt = <int>[0x11, 0x00, ...key, 1, 2, 3, 4, ...List.filled(64, 0x55), 0x81, ...'Bob'.codeUnits];
      final hex = pkt.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
      final c = (parseShareLink('meshcore://$hex') as ContactLink).contact;
      expect(c.name, 'Bob');
      expect(c.key, key);
      expect(c.type, 1);
    });
  });

  group('Meshtastic', () {
    // Known-good URL from Meshtastic-Android core/ui/.../AlertPreviews.kt (PREVIEW_SHARE_URL).
    const upstream = 'https://meshtastic.org/v/#CLGGyZIEEiQKCSE0MjUyNDMzMRIPUmVwbGF5IE9ic2VydmVyGgRSUExZKCs=';

    test('decodes the upstream vector', () {
      final c = (parseShareLink(upstream) as ContactLink).contact;
      expect(c.proto, Proto.meshtastic);
      expect(c.nodeNum, 0x42524331);
      expect(c.meshtasticId, '!42524331');
      expect(c.name, 'Replay Observer');
      expect(c.shortName, 'RPLY');
      expect(c.nodeId.canonical, 'meshtastic:!42524331');
    });

    test('encodes the same contact (minus hw_model) byte-exactly', () {
      final c = SharedContact.meshtastic(nodeNum: 0x42524331, name: 'Replay Observer', shortName: 'RPLY');
      // Upstream vector with the trailing hw_model field (0x28 0x2b) removed
      // and the User length fixed up (0x24 -> 0x22).
      expect(c.toLink(), 'https://meshtastic.org/v/#CLGGyZIEEiIKCSE0MjUyNDMzMRIPUmVwbGF5IE9ic2VydmVyGgRSUExZ');
    });

    test('accepts no padding, no scheme, and round-trips a public key', () {
      final c = SharedContact.meshtastic(nodeNum: 0xdeadbeef, name: 'Тестовый', shortName: 'TS', publicKey: Uint8List.fromList(List.filled(32, 7)));
      final link = c.toLink().replaceAll('=', '').replaceFirst('https://', '');
      final back = (parseShareLink(link) as ContactLink).contact;
      expect(back.nodeNum, 0xdeadbeef);
      expect(back.name, 'Тестовый');
      expect(back.key.length, 32);
    });

    test('channel URL is recognised but unsupported', () {
      expect(parseShareLink('https://meshtastic.org/e/#CgMSAQESBggBQANIAQ'), isA<UnsupportedLink>());
      expect(parseShareLink('https://meshtastic.org/e/?add=true#CgMSAQESBggBQANIAQ'), isA<UnsupportedLink>());
    });

    test('garbage is invalid', () {
      expect(parseShareLink('https://meshtastic.org/v/#!!!'), isA<InvalidLink>());
      expect(parseShareLink('hello'), isA<InvalidLink>());
    });
  });

  test('json round trip', () {
    final c = SharedContact.meshtastic(nodeNum: 123, name: 'a', shortName: 'b');
    final back = SharedContact.fromJson(c.toJson());
    expect(back.nodeId, c.nodeId);
    final m = SharedContact.meshCore(name: 'x', publicKey: Uint8List(32), type: 3);
    expect(SharedContact.fromJson(m.toJson()).type, 3);
  });
}
