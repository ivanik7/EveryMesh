/// Online node directory fetcher & local disk cache for both MeshCore
/// (map.meshcore.io) and Meshtastic (meshmap.net) public maps.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'companion.dart' as p;
import 'updater.dart' show appVersion;

const String meshCoreMapUrl = 'https://map.meshcore.io/api/v1/nodes';
const String meshtasticMapUrl = 'https://meshmap.net/nodes.json';

/// Geographic bounding box used to restrict online node parsing & caching
/// strictly to the map region currently viewed by the user.
class MapGeoBounds {
  const MapGeoBounds({
    required this.south,
    required this.north,
    required this.west,
    required this.east,
  });

  final double south;
  final double north;
  final double west;
  final double east;

  bool contains(double lat, double lon) =>
      lat >= south && lat <= north && lon >= west && lon <= east;

  /// Expand bounds by [fraction] on each side so small pans still show nearby nodes.
  MapGeoBounds padded(double fraction) {
    final dLat = ((north - south).abs() * fraction).clamp(0.05, 5.0);
    final dLon = ((east - west).abs() * fraction).clamp(0.05, 5.0);
    return MapGeoBounds(
      south: (south - dLat).clamp(-90.0, 90.0),
      north: (north + dLat).clamp(-90.0, 90.0),
      west: (west - dLon).clamp(-180.0, 180.0),
      east: (east + dLon).clamp(-180.0, 180.0),
    );
  }
}

class OnlineMapNode {
  const OnlineMapNode({
    required this.proto,
    required this.id,
    required this.name,
    required this.lat,
    required this.lon,
    this.role = '',
    this.hwModel = '',
    this.radioSummary = '',
    this.lastSeen = '',
    this.neighbors = const [],
  });

  final p.Proto proto;
  final String id;
  final String name;
  final double lat;
  final double lon;
  final String role;
  final String hwModel;
  final String radioSummary;
  final String lastSeen;
  final List<String> neighbors;

  bool get isRepeater {
    final r = role.toLowerCase();
    return r.contains('repeater') || r.contains('router') || r.contains('room');
  }

  Map<String, dynamic> toJson() => {
        'p': proto.code,
        'i': id,
        'n': name,
        'a': lat,
        'o': lon,
        if (role.isNotEmpty) 'r': role,
        if (hwModel.isNotEmpty) 'h': hwModel,
        if (radioSummary.isNotEmpty) 's': radioSummary,
        if (lastSeen.isNotEmpty) 't': lastSeen,
        if (neighbors.isNotEmpty) 'nb': neighbors,
      };

  factory OnlineMapNode.fromJson(Map<String, dynamic> j) => OnlineMapNode(
        proto: p.Proto.fromCode(j['p'] as int? ?? 0xFF),
        id: j['i'] as String? ?? '',
        name: j['n'] as String? ?? '',
        lat: (j['a'] as num).toDouble(),
        lon: (j['o'] as num).toDouble(),
        role: j['r'] as String? ?? '',
        hwModel: j['h'] as String? ?? '',
        radioSummary: j['s'] as String? ?? '',
        lastSeen: j['t'] as String? ?? '',
        neighbors: (j['nb'] as List<dynamic>?)?.whereType<String>().toList() ?? const [],
      );
}

bool _validLatLon(double lat, double lon) =>
    lat.isFinite && lon.isFinite && (lat.abs() > 0.001 || lon.abs() > 0.001) && lat.abs() <= 90.0 && lon.abs() <= 180.0;

String _mcTypeLabel(int? t) => switch (t) {
      1 => 'Chat',
      2 => 'Repeater',
      3 => 'Room Server',
      4 => 'Sensor',
      _ => '',
    };

/// Parse `https://map.meshcore.io/api/v1/nodes` JSON array, optionally filtered
/// to [bounds] so out-of-viewport nodes are never allocated or cached.
List<OnlineMapNode> parseMeshCoreNodesJson(String body, {MapGeoBounds? bounds}) {
  final raw = jsonDecode(body);
  if (raw is! List) return const [];
  final out = <OnlineMapNode>[];
  for (final item in raw) {
    if (item is! Map<String, dynamic>) continue;
    final lat = (item['adv_lat'] as num?)?.toDouble();
    final lon = (item['adv_lon'] as num?)?.toDouble();
    if (lat == null || lon == null || !_validLatLon(lat, lon)) continue;
    if (bounds != null && !bounds.contains(lat, lon)) continue;
    final pk = item['public_key'] as String? ?? '';
    final name = (item['adv_name'] as String? ?? '').trim();
    final params = item['params'];
    var radio = '';
    if (params is Map<String, dynamic>) {
      final f = params['freq'];
      final bw = params['bw'];
      final sf = params['sf'];
      final cr = params['cr'];
      if (f != null) {
        radio = '$f MHz${bw != null ? ' / $bw kHz' : ''}${sf != null ? ' / SF$sf' : ''}${cr != null ? ' / CR$cr' : ''}';
      }
    }
    out.add(OnlineMapNode(
      proto: p.Proto.meshCore,
      id: pk.length > 12 ? pk.substring(0, 12) : pk,
      name: name.isNotEmpty ? name : (pk.length >= 8 ? pk.substring(0, 8) : 'MeshCore'),
      lat: lat,
      lon: lon,
      role: _mcTypeLabel((item['type'] as num?)?.toInt()),
      radioSummary: radio,
      lastSeen: item['last_advert'] as String? ?? item['updated_date'] as String? ?? '',
    ));
  }
  return out;
}

/// Parse `https://meshmap.net/nodes.json` JSON object, optionally filtered
/// to [bounds] so out-of-viewport nodes are never allocated or cached.
List<OnlineMapNode> parseMeshtasticNodesJson(String body, {MapGeoBounds? bounds}) {
  final raw = jsonDecode(body);
  if (raw is! Map<String, dynamic>) return const [];
  final out = <OnlineMapNode>[];
  for (final entry in raw.entries) {
    final v = entry.value;
    if (v is! Map<String, dynamic>) continue;
    final latRaw = (v['latitude'] as num?)?.toDouble();
    final lonRaw = (v['longitude'] as num?)?.toDouble();
    if (latRaw == null || lonRaw == null) continue;
    // meshmap.net encodes lat/lon as integer * 1e7.
    final lat = latRaw.abs() > 180 ? latRaw / 1e7 : latRaw;
    final lon = lonRaw.abs() > 180 ? lonRaw / 1e7 : lonRaw;
    if (!_validLatLon(lat, lon)) continue;
    if (bounds != null && !bounds.contains(lat, lon)) continue;
    final numId = int.tryParse(entry.key);
    final hexId = numId != null ? '!${numId.toRadixString(16).padLeft(8, '0')}' : entry.key;
    final longName = (v['longName'] as String? ?? '').trim();
    final shortName = (v['shortName'] as String? ?? '').trim();
    final nbRaw = v['neighbours'] ?? v['neighbors'];
    final neighbors = <String>[];
    if (nbRaw is List) {
      for (final nb in nbRaw) {
        if (nb is Map<String, dynamic>) {
          final nid = (nb['node_id'] ?? nb['nodeId'] ?? nb['id']);
          if (nid is int) {
            neighbors.add('!${nid.toRadixString(16).padLeft(8, '0')}');
          } else if (nid is String && nid.isNotEmpty) {
            neighbors.add(nid);
          }
        } else if (nb is int) {
          neighbors.add('!${nb.toRadixString(16).padLeft(8, '0')}');
        } else if (nb is String && nb.isNotEmpty) {
          neighbors.add(nb);
        }
      }
    }
    out.add(OnlineMapNode(
      proto: p.Proto.meshtastic,
      id: hexId,
      name: longName.isNotEmpty ? longName : (shortName.isNotEmpty ? shortName : hexId),
      lat: lat,
      lon: lon,
      role: (v['role'] as String? ?? '').trim(),
      hwModel: (v['hwModel'] as String? ?? '').trim(),
      neighbors: neighbors,
    ));
  }
  return out;
}

Future<String> _httpGet(String url) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final req = await client.getUrl(Uri.parse(url));
    req.headers.set(HttpHeaders.userAgentHeader, 'EveryMesh/$appVersion');
    req.headers.set(HttpHeaders.acceptEncodingHeader, 'gzip');
    final resp = await req.close().timeout(const Duration(seconds: 25));
    if (resp.statusCode != 200) {
      throw HttpException('HTTP ${resp.statusCode} ($url)');
    }
    return await resp.transform(utf8.decoder).join();
  } finally {
    client.close();
  }
}

Future<File> _cacheFile() async {
  final dir = await getApplicationDocumentsDirectory();
  return File('${dir.path}/online_map_nodes.json');
}

/// Load previously cached online nodes from disk (for instant offline display).
Future<List<OnlineMapNode>> loadCachedOnlineNodes() async {
  try {
    final f = await _cacheFile();
    if (!await f.exists()) return const [];
    final text = await f.readAsString();
    return await compute(_decodeCachedList, text);
  } catch (_) {
    return const [];
  }
}

List<OnlineMapNode> _decodeCachedList(String text) {
  final list = jsonDecode(text);
  if (list is! List) return const [];
  return [
    for (final j in list)
      if (j is Map<String, dynamic>) OnlineMapNode.fromJson(j),
  ];
}

List<OnlineMapNode> _parseMcInIsolate(({String body, MapGeoBounds? bounds}) args) =>
    parseMeshCoreNodesJson(args.body, bounds: args.bounds);

List<OnlineMapNode> _parseMtInIsolate(({String body, MapGeoBounds? bounds}) args) =>
    parseMeshtasticNodesJson(args.body, bounds: args.bounds);

/// Fetch MeshCore and/or Meshtastic online maps on demand, filter to [bounds]
/// on background isolates so only the viewed area is kept in RAM/cache, and
/// cache the filtered result to disk.
Future<({List<OnlineMapNode> nodes, List<String> errors})> fetchOnlineMapNodes({
  MapGeoBounds? bounds,
  bool fetchMeshCore = true,
  bool fetchMeshtastic = true,
}) async {
  final errors = <String>[];
  final mcFuture = fetchMeshCore
      ? _httpGet(meshCoreMapUrl)
          .then((b) => compute(_parseMcInIsolate, (body: b, bounds: bounds)))
          .catchError((Object e) {
          errors.add('MeshCore: $e');
          return const <OnlineMapNode>[];
        })
      : Future.value(const <OnlineMapNode>[]);
  final mtFuture = fetchMeshtastic
      ? _httpGet(meshtasticMapUrl)
          .then((b) => compute(_parseMtInIsolate, (body: b, bounds: bounds)))
          .catchError((Object e) {
          errors.add('Meshtastic: $e');
          return const <OnlineMapNode>[];
        })
      : Future.value(const <OnlineMapNode>[]);

  final results = await Future.wait([mcFuture, mtFuture]);
  final all = <OnlineMapNode>[...results[0], ...results[1]];
  if (errors.isEmpty || all.isNotEmpty) {
    try {
      final f = await _cacheFile();
      final encoded = jsonEncode(all.map((n) => n.toJson()).toList());
      await f.writeAsString(encoded, flush: false);
    } catch (_) {}
  }
  return (nodes: all, errors: errors);
}
