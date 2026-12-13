import 'dart:typed_data';

import 'package:everymesh/protocol/companion.dart';
import 'package:everymesh/protocol/online_map.dart';
import 'package:everymesh/protocol/radio_tables.dart';
import 'package:everymesh/protocol/updater.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('ScanWifi request encodes and WifiAp response decodes', () {
    final req = ScanWifi().encode();
    expect(req, Uint8List.fromList([0xAA, 0x01, 0x00, Req.scanWifi]));

    // Manually build a WIFI_AP frame: type | ssid_len | ssid | rssi:i8 | ch:u8 | auth:u8
    final ssid = 'Home-2.4G'.codeUnits;
    final payload = <int>[Resp.wifiAp, ssid.length, ...ssid, (-58) & 0xFF, 6, 1];
    final decoded = Response.decode(Uint8List.fromList(payload));
    expect(decoded, isA<WifiApResponse>());
    final ap = (decoded as WifiApResponse).ap;
    expect(ap.ssid, 'Home-2.4G');
    expect(ap.rssiDbm, -58);
    expect(ap.channel, 6);
    expect(ap.secured, isTrue);
  });

  test('compareVersions handles v-prefix and multi-digit segments', () {
    expect(compareVersions('0.1.0', 'v0.2.0'), lessThan(0));
    expect(compareVersions('v0.2.0', '0.2.0'), 0);
    expect(compareVersions('0.2.0', 'v0.10.0'), lessThan(0));
    expect(compareVersions('v1.0.0', '0.9.9'), greaterThan(0));
    expect(compareVersions('v0.2.0-beta', '0.2.0'), 0);
  });

  test('McCustomPreset JSON roundtrip and matching', () {
    const preset = McCustomPreset(
      id: 'p1',
      title: 'RU 868',
      freqKhz: 868750,
      bandwidthHz: 62500,
      sf: 8,
      cr: 5,
      txPowerDbm: 20,
    );
    final decoded = McCustomPreset.fromJson(preset.toJson());
    expect(decoded.id, 'p1');
    expect(decoded.title, 'RU 868');
    expect(decoded.freqKhz, 868750);
    expect(decoded.txPowerDbm, 20);

    final radio = MeshCoreRadio(freqKhz: 868750, bandwidthHz: 62500, spreadingFactor: 8, codingRate: 5, txPowerDbm: 20, channels: []);
    expect(decoded.matches(radio), isTrue);
    radio.freqKhz = 869618;
    expect(decoded.matches(radio), isFalse);
  });

  test('MtCustomPreset JSON roundtrip, applyTo and matching', () {
    const preset = MtCustomPreset(
      id: 'm1',
      title: 'RU Custom 868.9',
      region: 9,
      usePreset: false,
      preset: 0,
      bandwidthHz: 125000,
      sf: 10,
      cr: 5,
      channelNum: 2,
      overrideFreqKhz: 868900,
      txPowerDbm: 18,
      hopLimit: 4,
      channelName: 'MyNet',
      okToMqtt: true,
    );
    final decoded = MtCustomPreset.fromJson(preset.toJson());
    final mt = MeshtasticRadio();
    decoded.applyTo(mt);
    expect(decoded.matches(mt), isTrue);
    expect(mt.region, 9);
    expect(mt.usePreset, isFalse);
    expect(mt.overrideFreqKhz, 868900);
    expect(mt.channelName, 'MyNet');
    expect(mt.okToMqtt, isTrue);
  });

  test('Online map parsers decode MeshCore and Meshtastic JSON feeds', () {
    const mcJson = '[{"public_key":"01000001536ea211","type":2,"adv_name":"Repeater-1","adv_lat":55.75,"adv_lon":37.62,"params":{"freq":869.618,"bw":62.5,"sf":8,"cr":8}}]';
    final mc = parseMeshCoreNodesJson(mcJson);
    expect(mc, hasLength(1));
    expect(mc.first.proto, Proto.meshCore);
    expect(mc.first.name, 'Repeater-1');
    expect(mc.first.role, 'Repeater');
    expect(mc.first.lat, closeTo(55.75, 0.001));
    expect(mc.first.radioSummary, contains('869.618'));

    const mtJson = '{"1000940354":{"longName":"Tower-A","shortName":"TWRA","hwModel":"RAK4631","role":"ROUTER","latitude":444334080,"longitude":-1002176512}}';
    final mt = parseMeshtasticNodesJson(mtJson);
    expect(mt, hasLength(1));
    expect(mt.first.proto, Proto.meshtastic);
    expect(mt.first.name, 'Tower-A');
    expect(mt.first.hwModel, 'RAK4631');
    expect(mt.first.lat, closeTo(44.433408, 0.0001));
    expect(mt.first.lon, closeTo(-100.2176512, 0.0001));

    // Viewport bounds filter drops out-of-area nodes during parsing.
    const mgnBounds = MapGeoBounds(south: 53.0, north: 54.0, west: 58.0, east: 60.0);
    expect(parseMeshCoreNodesJson(mcJson, bounds: mgnBounds), isEmpty);
    expect(parseMeshtasticNodesJson(mtJson, bounds: mgnBounds), isEmpty);
    const moscowBounds = MapGeoBounds(south: 55.0, north: 56.5, west: 37.0, east: 38.5);
    expect(parseMeshCoreNodesJson(mcJson, bounds: moscowBounds), hasLength(1));
  });

  test('Preset pack JSON parses city lists (human-friendly MHz/region names) and round-trips', () {
    const cityJson = '''
    {
      "format": "everymesh-presets",
      "version": 1,
      "meshcore": [
        {"name": "Magnitogorsk", "freqMhz": 869.618, "bwKhz": 62.5, "sf": 8, "cr": 8, "txPowerDbm": 22}
      ],
      "meshtastic": [
        {"name": "Magnitogorsk RU", "region": "RU", "preset": "LongFast", "slot": 2, "txPowerDbm": 20}
      ]
    }
    ''';
    final pack = parsePresetPack(cityJson);
    expect(pack.mc, hasLength(1));
    expect(pack.mc.first.title, 'Magnitogorsk');
    expect(pack.mc.first.freqKhz, 869618);
    expect(pack.mc.first.bandwidthHz, 62500);
    expect(pack.mc.first.txPowerDbm, 22);

    expect(pack.mt, hasLength(1));
    expect(pack.mt.first.title, 'Magnitogorsk RU');
    expect(pack.mt.first.region, 9);
    expect(pack.mt.first.preset, 0);
    expect(pack.mt.first.channelNum, 2);

    final reencoded = encodePresetPack(pack.mc, pack.mt);
    final again = parsePresetPack(reencoded);
    expect(again.mc, hasLength(1));
    expect(again.mt, hasLength(1));
  });

  test('Online map cancel token and city/region place bounds work', () {
    final token = OnlineFetchCancelToken();
    expect(token.cancelled, isFalse);
    token.cancel();
    expect(token.cancelled, isTrue);

    const place = OnlinePlaceInfo(lat: 53.4186, lon: 58.9703, city: 'Magnitogorsk', region: 'Chelyabinsk Oblast');
    final cityB = place.boundsForCity();
    final regB = place.boundsForRegion();
    expect(cityB.contains(53.4186, 58.9703), isTrue);
    expect(cityB.contains(55.75, 37.62), isFalse);
    expect(regB.contains(55.16, 61.40), isTrue); // Chelyabinsk inside oblast
    expect(regB.contains(55.75, 37.62), isFalse); // Moscow outside oblast
  });
}
