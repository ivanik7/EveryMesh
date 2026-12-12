import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:everymesh/protocol/companion.dart';
import 'package:everymesh/protocol/trace_path.dart';
import 'package:everymesh/ble/link.dart';
import 'package:everymesh/state/store.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Byte vectors below are the output of the Rust reference codec
/// (crates/everymesh-companion, `Request::encode` / `Response::encode`).
Uint8List frame(List<int> f) => Uint8List.fromList(f);

/// Decode a full frame (0xAA | len | body) the way the BLE framer does.
Response decodeFrame(List<int> f) {
  final frames = Framer().push(f);
  expect(frames.length, 1);
  return Response.decode(frames.first);
}

void main() {
  group('requests (Rust vectors)', () {
    test('GET_REPEAT', () {
      expect(GetRepeat().encode(), [0xaa, 0x01, 0x00, 0x18]);
    });

    test('SET_REPEAT', () {
      // RepeatConfig { meshtastic: false, meshcore: true, 70, 30, 150 }
      expect(SetRepeat(RepeatConfig(meshtastic: false, meshCore: true, mcTxDelayX100: 70, mcDirectTxDelayX100: 30, mtDelayX100: 150)).encode(), [0xaa, 0x08, 0x00, 0x19, 0x02, 0x46, 0x00, 0x1e, 0x00, 0x96, 0x00]);
      // RepeatConfig::default()
      expect(SetRepeat(RepeatConfig()).encode(), [0xaa, 0x08, 0x00, 0x19, 0x03, 0x32, 0x00, 0x14, 0x00, 0x64, 0x00]);
    });

    test('TRACE_PATH', () {
      expect(TracePath([0xab, 0x12, 0xcd, 0x12, 0xab]).encode(), [0xaa, 0x07, 0x00, 0x1a, 0x05, 0xab, 0x12, 0xcd, 0x12, 0xab]);
    });

    test('TRACE carries Meshtastic and MeshCore ids', () {
      expect(Trace(NodeId.meshtastic(0x296f45ab)).encode(), [0xaa, 0x07, 0x00, 0x11, 0x01, 0x04, 0xab, 0x45, 0x6f, 0x29]);
      expect(Trace(NodeId.meshCore([0xab, 0xcd, 0xef, 0x01])).encode(), [0xaa, 0x07, 0x00, 0x11, 0x02, 0x04, 0xab, 0xcd, 0xef, 0x01]);
      expect(NodeId.meshtastic(0x296f45ab).meshtasticNum, 0x296f45ab);
      expect(NodeId.meshtastic(0x296f45ab).canonical, 'meshtastic:!296f45ab');
    });
  });

  group('responses (Rust vectors)', () {
    test('REPEAT', () {
      final r = decodeFrame([0xaa, 0x12, 0x00, 0x92, 0x03, 0x32, 0x00, 0x14, 0x00, 0x64, 0x00, 0x07, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x0c, 0x00]) as RepeatResponse;
      expect(r.config, RepeatConfig());
      expect(r.config.meshtastic, isTrue);
      expect(r.config.meshCore, isTrue);
      expect(r.config.mcTxDelayX100, 50);
      expect(r.config.mcDirectTxDelayX100, 20);
      expect(r.config.mtDelayX100, 100);
      expect(r.relaysSent, 7);
      expect(r.dropped, 1);
      expect(r.airtimePermille, 12);
    });

    test('TRACE_RESULT Meshtastic, towards and back', () {
      final r = decodeFrame([0xaa, 0x1d, 0x00, 0x93, 0x01, 0x01, 0x04, 0xab, 0x45, 0x6f, 0x29, 0x01, 0x04, 0x10, 0x00, 0x00, 0x01, 0x01, 0x04, 0x44, 0x33, 0x22, 0x11, 0x18, 0x01, 0x01, 0x04, 0x88, 0x77, 0x66, 0x55, 0xf8]) as TraceResultResponse;
      expect(r.proto, Proto.meshtastic);
      expect(r.target, NodeId.meshtastic(0x296f45ab));
      expect(r.reached, isTrue);
      expect(r.rttMs, 4100);
      expect(r.towards.length, 1);
      expect(r.towards[0].id, NodeId.meshtastic(0x11223344));
      expect(r.towards[0].snrQ, 24);
      expect(r.towards[0].snrDb, 6.0);
      expect(r.back.length, 1);
      expect(r.back[0].id, NodeId.meshtastic(0x55667788));
      expect(r.back[0].snrQ, -8);
    });

    test('TRACE_RESULT MeshCore with unknown SNR', () {
      final r = decodeFrame([0xaa, 0x14, 0x00, 0x93, 0x02, 0x02, 0x01, 0xab, 0x01, 0xd2, 0x04, 0x00, 0x00, 0x02, 0x02, 0x01, 0x12, 0x28, 0x02, 0x01, 0xab, 0x80, 0x00]) as TraceResultResponse;
      expect(r.proto, Proto.meshCore);
      expect(r.target, NodeId.meshCore([0xab]));
      expect(r.reached, isTrue);
      expect(r.rttMs, 1234);
      expect(r.towards.map((h) => h.id), [NodeId.meshCore([0x12]), NodeId.meshCore([0xab])]);
      expect(r.towards[0].snrQ, 40);
      expect(r.towards[1].snrQ, TraceHop.snrUnknown);
      expect(r.towards[1].snrKnown, isFalse);
      expect(r.back, isEmpty);
    });

    test('TRACE_RESULT not reached', () {
      final r = decodeFrame([0xaa, 0x0c, 0x00, 0x93, 0x02, 0x02, 0x01, 0xab, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]) as TraceResultResponse;
      expect(r.reached, isFalse);
      expect(r.rttMs, 0);
      expect(r.towards, isEmpty);
      expect(r.back, isEmpty);
    });

    test('truncated REPEAT is an error', () {
      expect(() => Response.decode(frame([0x92, 0x03, 0x32])), throwsFormatException);
    });
  });

  group('MeshCore trace paths', () {
    test('via parsing', () {
      expect(viaHashes(''), isEmpty);
      expect(viaHashes('ab'), [0xab]);
      expect(viaHashes('a1,b2'), [0xa1, 0xb2]);
      expect(viaHashes('a1f0,0xb2'), [0xa1, 0xb2]);
      expect(viaHashes('zz'), isEmpty);
    });

    test('out-and-back route', () {
      // Direct neighbour.
      expect(meshCoreRoundTrip([], 0x7e), [0x7e]);
      // Flood order x (sender side), y (our side): out y,x then back x,y.
      expect(meshCoreRoundTrip([0xa1, 0xb2], 0x7e), [0xb2, 0xa1, 0x7e, 0xa1, 0xb2]);
    });

    test('format / parse', () {
      expect(formatHashPath([0x0a, 0xb2, 0x0a]), '0a,b2,0a');
      expect(parseHashPath('0a, b2 0xA'), [0x0a, 0xb2, 0x0a]);
      expect(parseHashPath(''), isNull);
      expect(parseHashPath('abc'), isNull);
      expect(parseHashPath('g1'), isNull);
    });
  });

  group('store prefill', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('path from the last message via, else the node hash', () {
      final store = Store(BleLink());
      final key = List<int>.generate(32, (i) => i == 0 ? 0x7e : i);
      final t = NodeId.meshCore(key);
      expect(store.suggestedTracePath(t), [0x7e]);
      store.messages.add(ChatMessage(thread: t.canonical, text: 'old', mine: false, at: DateTime(2026), from: t, via: 'c3'));
      store.messages.add(ChatMessage(thread: t.canonical, text: 'new', mine: false, at: DateTime(2026), from: t, via: 'a1,b2'));
      expect(store.suggestedTracePath(t), [0xb2, 0xa1, 0x7e, 0xa1, 0xb2]);
      // A 1-byte prefix id of the same node matches too.
      expect(store.suggestedTracePath(NodeId.meshCore([0x7e])), [0xb2, 0xa1, 0x7e, 0xa1, 0xb2]);
      expect(store.suggestedTracePath(NodeId.meshCore([0x7f])), [0x7f]);
    });
  });
}
