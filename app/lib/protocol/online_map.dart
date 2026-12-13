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

  /// Bounding box centered on ([lat], [lon]) with half-size [dLat] / [dLon] degrees.
  factory MapGeoBounds.around(double lat, double lon, {required double dLat, required double dLon}) =>
      MapGeoBounds(
        south: (lat - dLat).clamp(-90.0, 90.0),
        north: (lat + dLat).clamp(-90.0, 90.0),
        west: (lon - dLon).clamp(-180.0, 180.0),
        east: (lon + dLon).clamp(-180.0, 180.0),
      );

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

/// Online map loading scope: City (~30 km / city bbox) -> Region (~180 km) -> Screen viewport.
enum OnlineMapScope { city, region, viewport }

/// Detected city & administrative region (oblast/state) for online map loading.
class OnlinePlaceInfo {
  const OnlinePlaceInfo({
    required this.lat,
    required this.lon,
    this.city = '',
    this.region = '',
    this.cityBounds,
    this.regionBounds,
  });

  final double lat;
  final double lon;
  final String city;
  final String region;
  final MapGeoBounds? cityBounds;
  final MapGeoBounds? regionBounds;

  MapGeoBounds boundsForCity() =>
      (cityBounds ?? MapGeoBounds.around(lat, lon, dLat: 0.28, dLon: 0.45)).padded(0.25);

  MapGeoBounds boundsForRegion() =>
      regionBounds ?? MapGeoBounds.around(lat, lon, dLat: 2.5, dLon: 3.5);
}

/// Cooperative cancel token that forcefully closes in-flight HTTP clients
/// so the user can abort an online map download immediately.
class OnlineFetchCancelToken {
  bool _cancelled = false;
  final List<HttpClient> _clients = [];

  bool get cancelled => _cancelled;

  void attach(HttpClient c) {
    if (_cancelled) {
      c.close(force: true);
    } else {
      _clients.add(c);
    }
  }

  void detach(HttpClient c) {
    _clients.remove(c);
  }

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    for (final c in List<HttpClient>.from(_clients)) {
      try {
        c.close(force: true);
      } catch (_) {}
    }
    _clients.clear();
  }
}

class _CancelledException implements Exception {
  const _CancelledException();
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

Future<String> _httpGet(String url, {OnlineFetchCancelToken? cancel, Duration timeout = const Duration(seconds: 25)}) async {
  if (cancel?.cancelled == true) throw const _CancelledException();
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  cancel?.attach(client);
  try {
    final req = await client.getUrl(Uri.parse(url));
    req.headers.set(HttpHeaders.userAgentHeader, 'EveryMesh/$appVersion');
    req.headers.set(HttpHeaders.acceptEncodingHeader, 'gzip');
    final resp = await req.close().timeout(timeout);
    if (cancel?.cancelled == true) throw const _CancelledException();
    if (resp.statusCode != 200) {
      throw HttpException('HTTP ${resp.statusCode} ($url)');
    }
    final buf = StringBuffer();
    await for (final chunk in resp.transform(utf8.decoder)) {
      if (cancel?.cancelled == true) throw const _CancelledException();
      buf.write(chunk);
    }
    return buf.toString();
  } catch (e) {
    if (cancel?.cancelled == true) throw const _CancelledException();
    rethrow;
  } finally {
    cancel?.detach(client);
    client.close(force: true);
  }
}

/// Detect the city and administrative region (oblast/state) for ([lat], [lon])
/// using a lightweight ~1 KB OSM Nominatim reverse-geocode request.
Future<OnlinePlaceInfo> detectPlaceForCoords(
  double lat,
  double lon, {
  String lang = 'ru',
  OnlineFetchCancelToken? cancel,
}) async {
  try {
    final url = 'https://nominatim.openstreetmap.org/reverse?format=json&lat=${lat.toStringAsFixed(4)}&lon=${lon.toStringAsFixed(4)}&zoom=12&accept-language=$lang';
    final body = await _httpGet(url, cancel: cancel, timeout: const Duration(seconds: 8));
    final j = jsonDecode(body);
    if (j is Map<String, dynamic>) {
      final addr = j['address'];
      var city = '';
      var region = '';
      if (addr is Map<String, dynamic>) {
        city = (addr['city'] ?? addr['town'] ?? addr['village'] ?? addr['municipality'] ?? addr['county'] ?? '').toString().trim();
        region = (addr['state'] ?? addr['region'] ?? addr['province'] ?? '').toString().trim();
      }
      MapGeoBounds? cityBbox;
      final bb = j['boundingbox'];
      if (bb is List && bb.length == 4) {
        final s = double.tryParse('${bb[0]}');
        final n = double.tryParse('${bb[1]}');
        final w = double.tryParse('${bb[2]}');
        final e = double.tryParse('${bb[3]}');
        if (s != null && n != null && w != null && e != null) {
          cityBbox = MapGeoBounds(south: s, north: n, west: w, east: e);
        }
      }
      return OnlinePlaceInfo(
        lat: lat,
        lon: lon,
        city: city,
        region: region,
        cityBounds: cityBbox,
      );
    }
  } on _CancelledException {
    rethrow;
  } catch (_) {}
  return OnlinePlaceInfo(lat: lat, lon: lon);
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
/// on background isolates so only the selected city/region/viewport is kept in
/// RAM/cache, and support immediate cancellation via [cancel].
Future<({List<OnlineMapNode> nodes, List<String> errors, bool cancelled})> fetchOnlineMapNodes({
  MapGeoBounds? bounds,
  bool fetchMeshCore = true,
  bool fetchMeshtastic = true,
  OnlineFetchCancelToken? cancel,
}) async {
  final errors = <String>[];
  Future<List<OnlineMapNode>> fetchOne(
    String label,
    String url,
    List<OnlineMapNode> Function(({String body, MapGeoBounds? bounds})) parser,
  ) async {
    try {
      final b = await _httpGet(url, cancel: cancel);
      if (cancel?.cancelled == true) return const [];
      return await compute(parser, (body: b, bounds: bounds));
    } on _CancelledException {
      return const [];
    } catch (e) {
      if (cancel?.cancelled == true) return const [];
      errors.add('$label: $e');
      return const [];
    }
  }

  final results = await Future.wait([
    if (fetchMeshCore) fetchOne('MeshCore', meshCoreMapUrl, _parseMcInIsolate) else Future.value(const <OnlineMapNode>[]),
    if (fetchMeshtastic) fetchOne('Meshtastic', meshtasticMapUrl, _parseMtInIsolate) else Future.value(const <OnlineMapNode>[]),
  ]);
  if (cancel?.cancelled == true) {
    return (nodes: const <OnlineMapNode>[], errors: const <String>[], cancelled: true);
  }
  final all = <OnlineMapNode>[...results[0], ...results[1]];
  if (errors.isEmpty || all.isNotEmpty) {
    try {
      final f = await _cacheFile();
      final encoded = jsonEncode(all.map((n) => n.toJson()).toList());
      await f.writeAsString(encoded, flush: false);
    } catch (_) {}
  }
  return (nodes: all, errors: errors, cancelled: false);
}
