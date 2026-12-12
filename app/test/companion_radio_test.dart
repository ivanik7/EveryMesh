import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshstar/protocol/companion.dart';
import 'package:meshstar/protocol/radio_tables.dart';

/// Byte vectors are the output of the Rust reference codec
/// (crates/meshstar-companion `Request::encode` / `Response::encode`) for
/// the same RadioConfig values.
Response decodeFrame(List<int> f) {
  final frames = Framer().push(f);
  expect(frames.length, 1);
  return Response.decode(frames.first);
}

final publicKey = [0x8b, 0x33, 0x87, 0xe9, 0xc5, 0xcd, 0xea, 0x6a, 0xc9, 0xe5, 0xed, 0xba, 0xa1, 0x15, 0xcd, 0x72];

/// "def" vector: RU LongFast slot 2 + one MeshCore channel, with effective
/// values, OK to MQTT, advertised as a repeater.
RadioConfig defCfg() => RadioConfig(
      meshtastic: MeshtasticRadio(region: 9, usePreset: true, preset: 0, bandwidthHz: 250000, spreadingFactor: 11, codingRate: 5, channelNum: 2, overrideFreqKhz: 0, txPowerDbm: 20, hopLimit: 3, channelName: '', psk: [1], okToMqtt: true),
      meshCore: MeshCoreRadio(freqKhz: 869618, bandwidthHz: 62500, spreadingFactor: 8, codingRate: 6, txPowerDbm: 20, channels: [MeshCoreChannel('Public', publicKey)], role: mcRoleRepeater),
      mtEffectiveFreqKhz: 869075,
      mtEffectiveBandwidthHz: 250000,
      mtEffectiveSf: 11,
      mtEffectiveCr: 5,
    );

/// "custom" vector: custom modem, override frequency, negative power,
/// Cyrillic names, 32-byte PSK, two channels, no effective values, not OK
/// to MQTT, advertised as a sensor.
RadioConfig customCfg() => RadioConfig(
      meshtastic: MeshtasticRadio(region: 3, usePreset: false, preset: 4, bandwidthHz: 125000, spreadingFactor: 12, codingRate: 8, channelNum: 0, overrideFreqKhz: 869525, txPowerDbm: -3, hopLimit: 7, channelName: 'Тест', psk: List.generate(32, (i) => i)),
      meshCore: MeshCoreRadio(freqKhz: 910525, bandwidthHz: 7800, spreadingFactor: 5, codingRate: 5, txPowerDbm: 0, channels: [MeshCoreChannel('Public', publicKey), MeshCoreChannel('#тестовый', List.filled(16, 7))], role: mcRoleSensor),
    );

const getRadioVec = [0xaa, 0x01, 0x00, 0x1b];
const setRadioDefVec = [0xaa, 0x45, 0x00, 0x1c, 0x09, 0x01, 0x00, 0x90, 0xd0, 0x03, 0x00, 0x0b, 0x05, 0x02, 0x00, 0x00, 0x00, 0x00, 0x00, 0x14, 0x03, 0x00, 0x01, 0x01, 0xf2, 0x44, 0x0d, 0x00, 0x24, 0xf4, 0x00, 0x00, 0x08, 0x06, 0x14, 0x01, 0x06, 0x50, 0x75, 0x62, 0x6c, 0x69, 0x63, 0x10, 0x8b, 0x33, 0x87, 0xe9, 0xc5, 0xcd, 0xea, 0x6a, 0xc9, 0xe5, 0xed, 0xba, 0xa1, 0x15, 0xcd, 0x72, 0xd3, 0x42, 0x0d, 0x00, 0x90, 0xd0, 0x03, 0x00, 0x0b, 0x05, 0x01, 0x02];
const radioDefVec = [0xaa, 0x45, 0x00, 0x94, 0x09, 0x01, 0x00, 0x90, 0xd0, 0x03, 0x00, 0x0b, 0x05, 0x02, 0x00, 0x00, 0x00, 0x00, 0x00, 0x14, 0x03, 0x00, 0x01, 0x01, 0xf2, 0x44, 0x0d, 0x00, 0x24, 0xf4, 0x00, 0x00, 0x08, 0x06, 0x14, 0x01, 0x06, 0x50, 0x75, 0x62, 0x6c, 0x69, 0x63, 0x10, 0x8b, 0x33, 0x87, 0xe9, 0xc5, 0xcd, 0xea, 0x6a, 0xc9, 0xe5, 0xed, 0xba, 0xa1, 0x15, 0xcd, 0x72, 0xd3, 0x42, 0x0d, 0x00, 0x90, 0xd0, 0x03, 0x00, 0x0b, 0x05, 0x01, 0x02];
const setRadioCustomVec = [0xaa, 0x8f, 0x00, 0x1c, 0x03, 0x00, 0x04, 0x48, 0xe8, 0x01, 0x00, 0x0c, 0x08, 0x00, 0x00, 0x95, 0x44, 0x0d, 0x00, 0xfd, 0x07, 0x08, 0xd0, 0xa2, 0xd0, 0xb5, 0xd1, 0x81, 0xd1, 0x82, 0x20, 0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0a, 0x0b, 0x0c, 0x0d, 0x0e, 0x0f, 0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16, 0x17, 0x18, 0x19, 0x1a, 0x1b, 0x1c, 0x1d, 0x1e, 0x1f, 0xbd, 0xe4, 0x0d, 0x00, 0x78, 0x1e, 0x00, 0x00, 0x05, 0x05, 0x00, 0x02, 0x06, 0x50, 0x75, 0x62, 0x6c, 0x69, 0x63, 0x10, 0x8b, 0x33, 0x87, 0xe9, 0xc5, 0xcd, 0xea, 0x6a, 0xc9, 0xe5, 0xed, 0xba, 0xa1, 0x15, 0xcd, 0x72, 0x11, 0x23, 0xd1, 0x82, 0xd0, 0xb5, 0xd1, 0x81, 0xd1, 0x82, 0xd0, 0xbe, 0xd0, 0xb2, 0xd1, 0x8b, 0xd0, 0xb9, 0x10, 0x07, 0x07, 0x07, 0x07, 0x07, 0x07, 0x07, 0x07, 0x07, 0x07, 0x07, 0x07, 0x07, 0x07, 0x07, 0x07, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x04];
const radioCustomVec = [0xaa, 0x8f, 0x00, 0x94, 0x03, 0x00, 0x04, 0x48, 0xe8, 0x01, 0x00, 0x0c, 0x08, 0x00, 0x00, 0x95, 0x44, 0x0d, 0x00, 0xfd, 0x07, 0x08, 0xd0, 0xa2, 0xd0, 0xb5, 0xd1, 0x81, 0xd1, 0x82, 0x20, 0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0a, 0x0b, 0x0c, 0x0d, 0x0e, 0x0f, 0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16, 0x17, 0x18, 0x19, 0x1a, 0x1b, 0x1c, 0x1d, 0x1e, 0x1f, 0xbd, 0xe4, 0x0d, 0x00, 0x78, 0x1e, 0x00, 0x00, 0x05, 0x05, 0x00, 0x02, 0x06, 0x50, 0x75, 0x62, 0x6c, 0x69, 0x63, 0x10, 0x8b, 0x33, 0x87, 0xe9, 0xc5, 0xcd, 0xea, 0x6a, 0xc9, 0xe5, 0xed, 0xba, 0xa1, 0x15, 0xcd, 0x72, 0x11, 0x23, 0xd1, 0x82, 0xd0, 0xb5, 0xd1, 0x81, 0xd1, 0x82, 0xd0, 0xbe, 0xd0, 0xb2, 0xd1, 0x8b, 0xd0, 0xb9, 0x10, 0x07, 0x07, 0x07, 0x07, 0x07, 0x07, 0x07, 0x07, 0x07, 0x07, 0x07, 0x07, 0x07, 0x07, 0x07, 0x07, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x04];
/// RADIO from older firmware: ends at mt_effective_cr (no ok_to_mqtt / role).
const radioDefOldVec = [0xaa, 0x43, 0x00, 0x94, 0x09, 0x01, 0x00, 0x90, 0xd0, 0x03, 0x00, 0x0b, 0x05, 0x02, 0x00, 0x00, 0x00, 0x00, 0x00, 0x14, 0x03, 0x00, 0x01, 0x01, 0xf2, 0x44, 0x0d, 0x00, 0x24, 0xf4, 0x00, 0x00, 0x08, 0x06, 0x14, 0x01, 0x06, 0x50, 0x75, 0x62, 0x6c, 0x69, 0x63, 0x10, 0x8b, 0x33, 0x87, 0xe9, 0xc5, 0xcd, 0xea, 0x6a, 0xc9, 0xe5, 0xed, 0xba, 0xa1, 0x15, 0xcd, 0x72, 0xd3, 0x42, 0x0d, 0x00, 0x90, 0xd0, 0x03, 0x00, 0x0b, 0x05];
const radioNoPskVec = [0xaa, 0x2c, 0x00, 0x94, 0x09, 0x01, 0x00, 0x90, 0xd0, 0x03, 0x00, 0x0b, 0x05, 0x02, 0x00, 0x00, 0x00, 0x00, 0x00, 0x14, 0x03, 0x00, 0x00, 0xf2, 0x44, 0x0d, 0x00, 0x24, 0xf4, 0x00, 0x00, 0x08, 0x06, 0x14, 0x00, 0xd3, 0x42, 0x0d, 0x00, 0x90, 0xd0, 0x03, 0x00, 0x0b, 0x05, 0x01, 0x02];

void main() {
  group('GET/SET_RADIO, RADIO (Rust vectors)', () {
    test('GET_RADIO', () => expect(GetRadio().encode(), getRadioVec));

    test('SET_RADIO encodes byte-exactly', () {
      expect(SetRadio(defCfg()).encode(), setRadioDefVec);
      expect(SetRadio(customCfg()).encode(), setRadioCustomVec);
    });

    test('RADIO decodes', () {
      final r = decodeFrame(radioDefVec) as RadioResponse;
      expect(r.config, defCfg());
      expect(r.config.meshtastic.region, 9);
      expect(r.config.meshtastic.psk, [1]);
      expect(r.config.meshCore.channels.single.name, 'Public');
      expect(r.config.mtEffectiveFreqKhz, 869075);
      expect(r.config.mtEffectiveSf, 11);
      expect(r.config.meshtastic.okToMqtt, isTrue);
      expect(r.config.meshCore.role, mcRoleRepeater);

      final c = (decodeFrame(radioCustomVec) as RadioResponse).config;
      expect(c, customCfg());
      expect(c.meshtastic.txPowerDbm, -3);
      expect(c.meshtastic.channelName, 'Тест');
      expect(c.meshtastic.usePreset, isFalse);
      expect(c.meshtastic.psk.length, 32);
      expect(c.meshCore.channels[1].name, '#тестовый');
      expect(c.meshCore.bandwidthHz, 7800);
      expect(c.meshtastic.okToMqtt, isFalse);
      expect(c.meshCore.role, mcRoleSensor);
    });

    test('RADIO from older firmware without the trailing fields', () {
      final c = (decodeFrame(radioDefOldVec) as RadioResponse).config;
      expect(c.meshtastic.okToMqtt, isFalse);
      expect(c.meshCore.role, mcRoleChat);
      expect(c.mtEffectiveCr, 5);
      expect(c, defCfg()
        ..meshtastic.okToMqtt = false
        ..meshCore.role = mcRoleChat);
      expect(MeshCoreRadio(freqKhz: 0, bandwidthHz: 0, spreadingFactor: 0, codingRate: 0, txPowerDbm: 0).role, mcRoleChat);
      expect(MeshtasticRadio().okToMqtt, isFalse);
    });

    test('RADIO with empty PSK and no channels', () {
      final c = (decodeFrame(radioNoPskVec) as RadioResponse).config;
      expect(c.meshtastic.psk, isEmpty);
      expect(c.meshCore.channels, isEmpty);
      expect(c.mtEffectiveCr, 5);
    });

    test('decode(encode) round trip and copy independence', () {
      final a = customCfg();
      final b = a.copy();
      b.meshCore.channels.add(MeshCoreChannel('x', List.filled(16, 1)));
      b.meshtastic.psk[0] = 0xff;
      expect(a, customCfg());
      expect(b == a, isFalse);
      expect(a.copy()..meshtastic.okToMqtt = true, isNot(a));
      expect(a.copy()..meshCore.role = mcRoleRoom, isNot(a));
      final back = (Response.decode(SetRadio(a).encode().sublist(headerLen)..[0] = Resp.radio) as RadioResponse).config;
      expect(back, a);
    });

    test('truncated RADIO throws', () {
      expect(() => Response.decode(Uint8List.fromList(radioDefOldVec.sublist(headerLen, radioDefOldVec.length - 1))), throwsFormatException);
    });

    test('at most 16 MeshCore channels on the wire, frame length helper', () {
      final c = defCfg()..meshCore.channels = List.generate(20, (i) => MeshCoreChannel('channel number $i', List.filled(32, i)));
      final r = (Response.decode(SetRadio(c).encode().sublist(headerLen)..[0] = Resp.radio) as RadioResponse).config;
      expect(r.meshCore.channels.length, maxMeshCoreChannels);
      expect(setRadioFrameLen(defCfg()), setRadioDefVec.length - headerLen);
      expect(setRadioFrameLen(c), greaterThan(maxFrameLen));
    });
  });

  group('radio tables and key helpers', () {
    test('every RegionCode once, RU first; presets numbers', () {
      expect(mtRegions.first.id, 'RU');
      expect(mtRegions.first.code, 9);
      expect({for (final r in mtRegions) r.code}, {for (var i = 0; i <= 26; i++) i});
      expect(mtRegions.length, 27);
      final presets = {for (final x in mtPresets) x.name: x.code};
      expect(presets, {'LongFast': 0, 'LongSlow': 1, 'MediumSlow': 3, 'MediumFast': 4, 'ShortSlow': 5, 'ShortFast': 6, 'LongModerate': 7, 'ShortTurbo': 8, 'LongTurbo': 9});
    });

    test('preset mode zeroes custom modem fields on the wire', () {
      final m = MeshtasticRadio(usePreset: true, preset: 4, bandwidthHz: 250000, spreadingFactor: 9, codingRate: 5);
      final w = mtForWire(m);
      expect([w.bandwidthHz, w.spreadingFactor, w.codingRate], [0, 0, 0]);
      expect(m.codingRate, 5);
      final c = mtForWire(m..usePreset = false);
      expect([c.bandwidthHz, c.spreadingFactor, c.codingRate], [250000, 9, 5]);
      expect(mtRegionsRejected, {0, 13});
      expect(mtPresetOf(0)!.name, 'LongFast');
    });

    test('labels and MHz parsing', () {
      expect(bwKhzLabel(62500), '62.5');
      expect(bwKhzLabel(7800), '7.8');
      expect(bwKhzLabel(250000), '250');
      expect(mhzLabel(869075), '869.075');
      expect(parseMhzToKhz('869.618'), 869618);
      expect(parseMhzToKhz('869,5'), 869500);
      expect(parseMhzToKhz(''), 0);
      expect(parseMhzToKhz('869.6185'), isNull);
      expect(parseMhzToKhz('abc'), isNull);
    });

    test('MeshCore suggested presets include the official EU/UK and USA ones', () {
      bool has(int f, int bw, int sf, int cr) => mcPresets.any((p) => p.freqKhz == f && p.bandwidthHz == bw && p.sf == sf && p.cr == cr);
      expect(has(869618, 62500, 8, 8), isTrue);
      expect(has(869525, 250000, 11, 5), isTrue);
      expect(has(910525, 62500, 7, 5), isTrue);
      for (final p in mcPresets) {
        expect(loraBandwidthsHz, contains(p.bandwidthHz));
        expect(codingRates, contains(p.cr));
      }
    });

    test('Meshtastic PSK parsing', () {
      expect(parseMeshtasticPsk('AQ=='), [1]);
      expect(parseMeshtasticPsk(base64.encode(List.filled(16, 9)))!.length, 16);
      expect(parseMeshtasticPsk(base64.encode(List.filled(32, 9)))!.length, 32);
      expect(parseMeshtasticPsk(base64.encode(List.filled(20, 9))), isNull);
      expect(parseMeshtasticPsk('not base64!'), isNull);
      expect(parseMeshtasticPsk(''), isNull);
    });

    test('MeshCore secret parsing: hex or base64', () {
      expect(parseMeshCoreSecret('8b3387e9c5cdea6ac9e5edbaa115cd72'), publicKey);
      expect(parseMeshCoreSecret('8B3387E9 C5CDEA6A C9E5EDBA A115CD72'), publicKey);
      expect(parseMeshCoreSecret(base64.encode(publicKey)), publicKey);
      expect(parseMeshCoreSecret('8b3387'), isNull);
      expect(parseMeshCoreSecret('AQ=='), isNull);
      expect(MeshCoreChannel.public().secret, publicKey);
    });

    test('hashtag channel secret = SHA-256(name incl. #)[0..16]', () {
      expect(hexOf(hashtagSecret('#test')), '9cd8fcf22a47333b591d96a2b848b73f');
      expect(hexOf(hashtagSecret('#тестовый')), 'ff91732593b98cd1325b7907d158cfe7');
    });
  });
}
