/// Tables and helpers for the Meshtastic / MeshCore radio settings screens
/// (GET_RADIO / SET_RADIO). Pure Dart, no UI, so it is unit-tested.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'companion.dart';

/// Meshtastic `Config.LoRaConfig.RegionCode`: wire number and proto name.
class MtRegion {
  const MtRegion(this.code, this.id);
  final int code;
  final String id;
}

/// Regions in display order (RU and its neighbours first). Every RegionCode
/// of the contract is listed once.
/// UNSET and LORA_24 are listed only to name a value the node reports; the
/// UI does not offer them ([mtRegionsRejected]).
const List<MtRegion> mtRegions = [
  MtRegion(9, 'RU'),
  MtRegion(3, 'EU_868'),
  MtRegion(15, 'UA_868'),
  MtRegion(24, 'KZ_863'),
  MtRegion(2, 'EU_433'),
  MtRegion(14, 'UA_433'),
  MtRegion(23, 'KZ_433'),
  MtRegion(1, 'US'),
  MtRegion(6, 'ANZ'),
  MtRegion(22, 'ANZ_433'),
  MtRegion(11, 'NZ_865'),
  MtRegion(4, 'CN'),
  MtRegion(5, 'JP'),
  MtRegion(7, 'KR'),
  MtRegion(8, 'TW'),
  MtRegion(10, 'IN'),
  MtRegion(12, 'TH'),
  MtRegion(16, 'MY_433'),
  MtRegion(17, 'MY_919'),
  MtRegion(18, 'SG_923'),
  MtRegion(19, 'PH_433'),
  MtRegion(20, 'PH_868'),
  MtRegion(21, 'PH_915'),
  MtRegion(25, 'NP_865'),
  MtRegion(26, 'BR_902'),
  MtRegion(13, 'LORA_24'),
  MtRegion(0, 'UNSET'),
];

/// Meshtastic `ModemPreset`: wire number and the name the official app shows.
class MtPreset {
  const MtPreset(this.code, this.name, this.bandwidthHz, this.sf, this.cr);
  final int code;
  final String name;
  /// Modem parameters of the preset (stock Meshtastic), used to prefill the
  /// custom fields when the preset is switched off.
  final int bandwidthHz, sf, cr;
}

/// Presets in the order of the official Meshtastic app.
const List<MtPreset> mtPresets = [
  MtPreset(0, 'LongFast', 250000, 11, 5),
  MtPreset(1, 'LongSlow', 125000, 12, 8),
  MtPreset(7, 'LongModerate', 125000, 11, 8),
  MtPreset(9, 'LongTurbo', 500000, 11, 8),
  MtPreset(4, 'MediumFast', 250000, 9, 5),
  MtPreset(3, 'MediumSlow', 250000, 10, 5),
  MtPreset(6, 'ShortFast', 250000, 7, 5),
  MtPreset(5, 'ShortSlow', 250000, 8, 5),
  MtPreset(8, 'ShortTurbo', 500000, 7, 5),
];

MtPreset? mtPresetOf(int code) => mtPresets.where((p) => p.code == code).firstOrNull;
String mtPresetName(int code) => mtPresetOf(code)?.name ?? '#$code';

/// Regions the node refuses (UNSET, LORA_24: this radio is sub-GHz only).
const Set<int> mtRegionsRejected = {0, 13};

/// Node limits mirrored in the UI.
const int mtChannelNameMaxBytes = 11, mtHopMax = 7, mcMaxChannels = 8, mcTxMin = -9, mcTxMax = 22;

/// The Meshtastic part as it goes into SET_RADIO: in preset mode the custom
/// bandwidth / SF / CR are zeroed so they do not override the preset.
MeshtasticRadio mtForWire(MeshtasticRadio m) {
  final out = m.copy();
  if (out.usePreset) {
    out
      ..bandwidthHz = 0
      ..spreadingFactor = 0
      ..codingRate = 0;
  }
  return out;
}

/// SX126x LoRa bandwidths in Hz.
const List<int> loraBandwidthsHz = [7800, 10400, 15600, 20800, 31250, 41700, 62500, 125000, 250000, 500000];

/// Meshtastic SF range and MeshCore SF range (MeshCore allows SF5).
const int mtSfMin = 7, mtSfMax = 12, mcSfMin = 5, mcSfMax = 12;

/// Coding rate denominators 5..8 (4/5 .. 4/8).
const List<int> codingRates = [5, 6, 7, 8];

/// LoRa frequency limits of the SX1262 radio, kHz.
const int freqMinKhz = 150000, freqMaxKhz = 960000;

/// "62.5", "250", "7.8" (kHz, without the unit).
String bwKhzLabel(int hz) {
  final k = hz / 1000;
  if (k == k.roundToDouble()) return k.toStringAsFixed(0);
  return k.toStringAsFixed(1);
}

/// "869.075" (MHz with 3 decimals, without the unit).
String mhzLabel(int khz) => (khz / 1000).toStringAsFixed(3);

/// MHz text (dot or comma, up to 3 decimals) → kHz, or null when invalid.
/// Empty text → 0.
int? parseMhzToKhz(String text) {
  final t = text.trim().replaceAll(',', '.');
  if (t.isEmpty) return 0;
  if (!RegExp(r'^\d{1,4}(\.\d{1,3})?$').hasMatch(t)) return null;
  return (double.parse(t) * 1000).round();
}

/// A suggested MeshCore radio setting (the community list the official
/// MeshCore app offers, api.meshcore.nz `suggested_radio_settings`).
class McPreset {
  const McPreset(this.title, this.freqKhz, this.bandwidthHz, this.sf, this.cr);
  final String title;
  final int freqKhz, bandwidthHz, sf, cr;

  bool matches(MeshCoreRadio r) => r.freqKhz == freqKhz && r.bandwidthHz == bandwidthHz && r.spreadingFactor == sf && r.codingRate == cr;
}

const List<McPreset> mcPresets = [
  McPreset('Australia', 915800, 250000, 10, 5),
  McPreset('Australia (Narrow)', 916575, 62500, 7, 7),
  McPreset('Australia (Mid)', 915075, 125000, 9, 5),
  McPreset('Australia: SA, WA', 923125, 62500, 8, 8),
  McPreset('Australia: QLD', 923125, 62500, 8, 5),
  McPreset('Brazil', 923125, 62500, 8, 8),
  McPreset('Canada', 910525, 62500, 7, 5),
  McPreset('Costa Rica', 910525, 125000, 11, 5),
  McPreset('EU/UK (Narrow)', 869618, 62500, 8, 8),
  McPreset('EU/UK (Deprecated)', 869525, 250000, 11, 5),
  McPreset('Czech Republic (Narrow)', 869432, 62500, 7, 5),
  McPreset('EU 433MHz (Long Range)', 433650, 250000, 11, 5),
  McPreset('EU 433MHz (Narrow)', 433650, 62500, 8, 8),
  McPreset('Hungary', 869618, 62500, 7, 5),
  McPreset('Netherlands', 869618, 62500, 7, 5),
  McPreset('Netherlands (Limburg)', 869618, 62500, 8, 8),
  McPreset('New Zealand (Narrow)', 917375, 62500, 7, 5),
  McPreset('New Zealand (Gisborne)', 917375, 250000, 11, 5),
  McPreset('Portugal 433', 433375, 62500, 9, 6),
  McPreset('Portugal 868', 869618, 62500, 7, 6),
  McPreset('Slovakia', 869618, 62500, 7, 5),
  McPreset('Switzerland', 869618, 62500, 8, 8),
  McPreset('Thailand', 921000, 62500, 7, 5),
  McPreset('USA', 910525, 62500, 7, 5),
  McPreset('USA - Southern California', 927875, 62500, 7, 5),
  McPreset('Vietnam (Narrow)', 920250, 62500, 8, 5),
  McPreset('Vietnam (Deprecated)', 920250, 250000, 11, 5),
];

// ------------------------------------------------------------ keys

String hexOf(List<int> b) => b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

/// Meshtastic PSK typed as base64: 1 (default key index), 16 or 32 bytes.
/// Returns null when invalid.
Uint8List? parseMeshtasticPsk(String text) {
  final t = text.trim();
  if (t.isEmpty) return null;
  try {
    final b = base64.decode(base64.normalize(t));
    if (b.length == 1 && b[0] >= 1 && b[0] <= 10) return b;
    if (b.length == 16 || b.length == 32) return b;
  } on FormatException {
    return null;
  }
  return null;
}

/// MeshCore channel secret typed as hex (32 / 64 digits) or base64
/// (16 / 32 bytes). Returns null when invalid.
Uint8List? parseMeshCoreSecret(String text) {
  final t = text.trim().replaceAll(RegExp(r'[\s:]'), '');
  if (t.isEmpty) return null;
  if (RegExp(r'^[0-9a-fA-F]+$').hasMatch(t) && (t.length == 32 || t.length == 64)) {
    return Uint8List.fromList([for (var i = 0; i < t.length; i += 2) int.parse(t.substring(i, i + 2), radix: 16)]);
  }
  try {
    final b = base64.decode(base64.normalize(t));
    if (b.length == 16 || b.length == 32) return b;
  } on FormatException {
    return null;
  }
  return null;
}

/// Secret of a MeshCore hashtag channel, as the official clients derive it
/// (meshcore_py `set_channel`): first 16 bytes of SHA-256 of the UTF-8 name
/// including the leading '#'.
Uint8List hashtagSecret(String name) => Uint8List.fromList(sha256.convert(utf8.encode(name)).bytes.sublist(0, 16));

/// Body length of the SET_RADIO frame for [c] (the node accepts at most
/// [maxFrameLen]).
int setRadioFrameLen(RadioConfig c) => SetRadio(c).encode().length - headerLen;

// ------------------------------------------------------------ user presets

/// User-saved MeshCore frequency & radio settings preset.
class McCustomPreset {
  const McCustomPreset({
    required this.id,
    required this.title,
    required this.freqKhz,
    required this.bandwidthHz,
    required this.sf,
    required this.cr,
    this.txPowerDbm,
  });

  final String id;
  final String title;
  final int freqKhz;
  final int bandwidthHz;
  final int sf;
  final int cr;
  final int? txPowerDbm;

  bool matches(MeshCoreRadio r) =>
      r.freqKhz == freqKhz &&
      r.bandwidthHz == bandwidthHz &&
      r.spreadingFactor == sf &&
      r.codingRate == cr &&
      (txPowerDbm == null || r.txPowerDbm == txPowerDbm);

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'freqKhz': freqKhz,
        'bandwidthHz': bandwidthHz,
        'sf': sf,
        'cr': cr,
        if (txPowerDbm != null) 'txPowerDbm': txPowerDbm,
      };

  factory McCustomPreset.fromJson(Map<String, dynamic> j) {
    final title = ((j['title'] ?? j['name']) as String? ?? '').trim();
    if (title.isEmpty) throw const FormatException('Missing preset title');
    final int freqKhz;
    if (j['freqKhz'] is num) {
      freqKhz = (j['freqKhz'] as num).round();
    } else if (j['freqMhz'] is num) {
      freqKhz = ((j['freqMhz'] as num).toDouble() * 1000).round();
    } else if (j['freq_mhz'] is num) {
      freqKhz = ((j['freq_mhz'] as num).toDouble() * 1000).round();
    } else {
      throw const FormatException('Missing freqKhz/freqMhz');
    }
    final int bwHz;
    if (j['bandwidthHz'] is num) {
      bwHz = (j['bandwidthHz'] as num).round();
    } else if (j['bwKhz'] is num) {
      bwHz = ((j['bwKhz'] as num).toDouble() * 1000).round();
    } else if (j['bw_khz'] is num) {
      bwHz = ((j['bw_khz'] as num).toDouble() * 1000).round();
    } else {
      bwHz = 62500;
    }
    final sf = (j['sf'] as num?)?.toInt() ?? 8;
    final cr = (j['cr'] as num?)?.toInt() ?? 8;
    final tx = (j['txPowerDbm'] ?? j['tx_dbm']) as num?;
    return McCustomPreset(
      id: (j['id'] as String?)?.trim().isNotEmpty == true ? j['id'] as String : 'mc_${title}_$freqKhz',
      title: title,
      freqKhz: freqKhz,
      bandwidthHz: bwHz,
      sf: sf,
      cr: cr,
      txPowerDbm: tx?.toInt(),
    );
  }
}

/// User-saved Meshtastic frequency & radio settings preset.
class MtCustomPreset {
  const MtCustomPreset({
    required this.id,
    required this.title,
    required this.region,
    required this.usePreset,
    required this.preset,
    required this.bandwidthHz,
    required this.sf,
    required this.cr,
    required this.channelNum,
    required this.overrideFreqKhz,
    required this.txPowerDbm,
    required this.hopLimit,
    required this.channelName,
    required this.okToMqtt,
  });

  final String id;
  final String title;
  final int region;
  final bool usePreset;
  final int preset;
  final int bandwidthHz;
  final int sf;
  final int cr;
  final int channelNum;
  final int overrideFreqKhz;
  final int txPowerDbm;
  final int hopLimit;
  final String channelName;
  final bool okToMqtt;

  bool matches(MeshtasticRadio m) {
    if (m.region != region || m.usePreset != usePreset) return false;
    if (usePreset) {
      if (m.preset != preset) return false;
    } else {
      if (m.bandwidthHz != bandwidthHz || m.spreadingFactor != sf || m.codingRate != cr) return false;
    }
    return m.channelNum == channelNum &&
        m.overrideFreqKhz == overrideFreqKhz &&
        m.txPowerDbm == txPowerDbm &&
        m.hopLimit == hopLimit &&
        m.channelName == channelName &&
        m.okToMqtt == okToMqtt;
  }

  void applyTo(MeshtasticRadio m) {
    m
      ..region = region
      ..usePreset = usePreset
      ..preset = preset
      ..bandwidthHz = bandwidthHz
      ..spreadingFactor = sf
      ..codingRate = cr
      ..channelNum = channelNum
      ..overrideFreqKhz = overrideFreqKhz
      ..txPowerDbm = txPowerDbm
      ..hopLimit = hopLimit
      ..channelName = channelName
      ..okToMqtt = okToMqtt;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'region': region,
        'usePreset': usePreset,
        'preset': preset,
        'bandwidthHz': bandwidthHz,
        'sf': sf,
        'cr': cr,
        'channelNum': channelNum,
        'overrideFreqKhz': overrideFreqKhz,
        'txPowerDbm': txPowerDbm,
        'hopLimit': hopLimit,
        'channelName': channelName,
        'okToMqtt': okToMqtt,
      };

  static int _parseRegion(Object? raw) {
    if (raw is num) return raw.toInt();
    if (raw is String) {
      final norm = raw.trim().toUpperCase();
      for (final r in mtRegions) {
        if (r.id.toUpperCase() == norm) return r.code;
      }
      final parsed = int.tryParse(norm);
      if (parsed != null) return parsed;
    }
    return 9; // RU default
  }

  static int _parsePreset(Object? raw) {
    if (raw is num) return raw.toInt();
    if (raw is String) {
      final norm = raw.trim().toLowerCase().replaceAll(RegExp(r'[\s_-]'), '');
      for (final p in mtPresets) {
        if (p.name.toLowerCase() == norm) return p.code;
      }
      final parsed = int.tryParse(norm);
      if (parsed != null) return parsed;
    }
    return 0; // LongFast default
  }

  factory MtCustomPreset.fromJson(Map<String, dynamic> j) {
    final title = ((j['title'] ?? j['name']) as String? ?? '').trim();
    if (title.isEmpty) throw const FormatException('Missing preset title');
    final region = _parseRegion(j['region']);
    final preset = _parsePreset(j['preset']);
    final usePreset = j['usePreset'] as bool? ?? true;
    final int bwHz;
    if (j['bandwidthHz'] is num) {
      bwHz = (j['bandwidthHz'] as num).round();
    } else if (j['bwKhz'] is num) {
      bwHz = ((j['bwKhz'] as num).toDouble() * 1000).round();
    } else {
      bwHz = mtPresetOf(preset)?.bandwidthHz ?? 250000;
    }
    final int overrideKhz;
    if (j['overrideFreqKhz'] is num) {
      overrideKhz = (j['overrideFreqKhz'] as num).round();
    } else if (j['overrideFreqMhz'] is num) {
      overrideKhz = ((j['overrideFreqMhz'] as num).toDouble() * 1000).round();
    } else if (j['freqMhz'] is num) {
      overrideKhz = ((j['freqMhz'] as num).toDouble() * 1000).round();
    } else {
      overrideKhz = 0;
    }
    final slot = ((j['channelNum'] ?? j['slot']) as num?)?.toInt() ?? 0;
    return MtCustomPreset(
      id: (j['id'] as String?)?.trim().isNotEmpty == true ? j['id'] as String : 'mt_${title}_${region}_$slot',
      title: title,
      region: region,
      usePreset: usePreset,
      preset: preset,
      bandwidthHz: bwHz,
      sf: (j['sf'] as num?)?.toInt() ?? mtPresetOf(preset)?.sf ?? 11,
      cr: (j['cr'] as num?)?.toInt() ?? mtPresetOf(preset)?.cr ?? 5,
      channelNum: slot,
      overrideFreqKhz: overrideKhz,
      txPowerDbm: ((j['txPowerDbm'] ?? j['tx_dbm']) as num?)?.toInt() ?? 0,
      hopLimit: (j['hopLimit'] as num?)?.toInt() ?? 3,
      channelName: (j['channelName'] as String? ?? '').trim(),
      okToMqtt: j['okToMqtt'] as bool? ?? false,
    );
  }
}

/// Default community/starter city & regional presets JSON hosted in the repo.
const String defaultCityPresetsUrl =
    'https://raw.githubusercontent.com/ivanik7/EveryMesh/main/presets/cities.json';

/// Encode user presets into a shareable JSON preset pack.
String encodePresetPack(List<McCustomPreset> mc, List<MtCustomPreset> mt) {
  const encoder = JsonEncoder.withIndent('  ');
  return encoder.convert({
    'format': 'everymesh-presets',
    'version': 1,
    'meshcore': [for (final p in mc) p.toJson()],
    'meshtastic': [for (final p in mt) p.toJson()],
  });
}

/// Parse a shareable preset pack JSON (`everymesh-presets`, `everymesh-backup`,
/// or a plain JSON array of MeshCore / Meshtastic presets).
({List<McCustomPreset> mc, List<MtCustomPreset> mt}) parsePresetPack(String raw) {
  final decoded = jsonDecode(raw.trim());
  final mc = <McCustomPreset>[];
  final mt = <MtCustomPreset>[];

  void tryAddMc(dynamic item) {
    if (item is! Map<String, dynamic>) return;
    try {
      mc.add(McCustomPreset.fromJson(item));
    } catch (_) {}
  }

  void tryAddMt(dynamic item) {
    if (item is! Map<String, dynamic>) return;
    try {
      mt.add(MtCustomPreset.fromJson(item));
    } catch (_) {}
  }

  if (decoded is Map<String, dynamic>) {
    final mcRaw = decoded['meshcore'] ?? decoded['customMcPresets'];
    final mtRaw = decoded['meshtastic'] ?? decoded['customMtPresets'];
    if (mcRaw is List) {
      for (final item in mcRaw) {
        tryAddMc(item);
      }
    }
    if (mtRaw is List) {
      for (final item in mtRaw) {
        tryAddMt(item);
      }
    }
  } else if (decoded is List) {
    for (final item in decoded) {
      if (item is! Map<String, dynamic>) continue;
      final net = (item['network'] ?? item['proto'] ?? '').toString().toLowerCase();
      if (net == 'meshtastic' || item.containsKey('region') || item.containsKey('preset') || item.containsKey('slot')) {
        tryAddMt(item);
      } else {
        tryAddMc(item);
      }
    }
  } else {
    throw const FormatException('Expected JSON object or array');
  }

  return (mc: mc, mt: mt);
}
