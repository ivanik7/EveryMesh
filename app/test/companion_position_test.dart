import 'package:flutter_test/flutter_test.dart';
import 'package:everymesh/protocol/companion.dart';

/// Byte vectors are the output of the Rust reference codec
/// (crates/everymesh-companion `Request::encode` / `Response::encode`) for
/// the same PositionConfig values.
Response decodeFrame(List<int> f) {
  final frames = Framer().push(f);
  expect(frames.length, 1);
  return Response.decode(frames.first);
}

const getVec = [0xaa, 0x01, 0x00, 0x1d];
// mt_broadcast + mc_share, 600 s, 16 bits.
const setAVec = [0xaa, 0x07, 0x00, 0x1e, 0x03, 0x58, 0x02, 0x00, 0x00, 0x10];
// mc_share only, 86400 s, exact.
const setBVec = [0xaa, 0x07, 0x00, 0x1e, 0x02, 0x80, 0x51, 0x01, 0x00, 0x20];
// PositionConfig::default().
const respDefVec = [0xaa, 0x07, 0x00, 0x95, 0x00, 0x84, 0x03, 0x00, 0x00, 0x0d];
// mt_broadcast only, 0x12345678 s, 10 bits.
const respMtVec = [0xaa, 0x07, 0x00, 0x95, 0x01, 0x78, 0x56, 0x34, 0x12, 0x0a];

void main() {
  test('GET_POSITION_CFG matches Rust', () {
    expect(GetPositionConfig().encode(), getVec);
  });

  test('SET_POSITION_CFG matches Rust', () {
    expect(SetPositionConfig(PositionConfig(mtBroadcast: true, mtIntervalS: 600, mtPrecisionBits: 16, mcShare: true)).encode(), setAVec);
    expect(SetPositionConfig(PositionConfig(mtBroadcast: false, mtIntervalS: 86400, mtPrecisionBits: 32, mcShare: true)).encode(), setBVec);
  });

  test('defaults match Rust PositionConfig::default', () {
    final d = PositionConfig();
    expect(d.mtBroadcast, false);
    expect(d.mcShare, false);
    expect(d.mtIntervalS, 900);
    expect(d.mtPrecisionBits, 13);
  });

  test('POSITION_CFG decodes Rust frames', () {
    final a = decodeFrame(respDefVec);
    expect(a, isA<PositionConfigResponse>());
    expect((a as PositionConfigResponse).config, PositionConfig());
    final b = decodeFrame(respMtVec) as PositionConfigResponse;
    expect(b.config, PositionConfig(mtBroadcast: true, mtIntervalS: 0x12345678, mtPrecisionBits: 10, mcShare: false));
  });

  test('POSITION_CFG with trailing bytes still decodes', () {
    final f = [0xaa, 0x08, 0x00, 0x95, 0x02, 0x84, 0x03, 0x00, 0x00, 0x0d, 0x99];
    final r = decodeFrame(f) as PositionConfigResponse;
    expect(r.config.mcShare, true);
    expect(r.config.mtBroadcast, false);
    expect(r.config.mtPrecisionBits, 13);
  });

  test('truncated POSITION_CFG throws', () {
    expect(() => decodeFrame([0xaa, 0x03, 0x00, 0x95, 0x01, 0x84]), throwsFormatException);
  });

  test('precision table as in the Meshtastic apps', () {
    expect(positionPrecisionMeters(32), isNull);
    expect(positionPrecisionMeters(19)!.floor(), 45);
    expect(positionPrecisionMeters(16)!.floor(), 364);
    expect(positionPrecisionMeters(13)!.floor(), 2918);
    expect(positionPrecisionMeters(10)!.floor(), 23345);
  });
}
