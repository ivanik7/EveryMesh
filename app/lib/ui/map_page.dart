import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/l10n.dart';
import '../protocol/companion.dart' as p;
import '../protocol/online_map.dart';
import '../state/store.dart';
import 'map_layers.dart';
import 'nodes_page.dart';
import 'widgets.dart';

/// Combined map of both mesh networks (MeshCore & Meshtastic):
/// - Local nodes heard over LoRa radio (with traced routes)
/// - Public internet nodes from map.meshcore.io and meshmap.net (cached on disk)
class MapPage extends StatefulWidget {
  const MapPage({super.key});
  @override
  State<MapPage> createState() => _MapPageState();
}

class _MapPageState extends State<MapPage> {
  final _map = MapController();
  bool _centredOnce = false;
  bool _showLocal = true;
  bool _showOnline = true;
  bool _showMeshCore = true;
  bool _showMeshtastic = true;
  bool _showLinks = true;
  bool _loadingOnline = false;
  bool _locating = false;
  bool _mapReady = false;
  bool _centerLoaded = false;
  LatLng? _pendingCenter;
  double _pendingZoom = 11;
  double _initialZoom = 11;
  LatLng? _phonePos;
  Timer? _saveCamTimer;
  List<OnlineMapNode> _onlineNodes = const [];
  TileProvider _tileProvider = NetworkTileProvider();
  LatLngBounds? _visibleBounds;
  LatLng _cameraCenter = const LatLng(55.75, 37.62);

  @override
  void initState() {
    super.initState();
    _initTileCache();
    _loadSavedCenterAndLocate();
    _loadCachedOnlineOnly();
  }

  @override
  void dispose() {
    _saveCamTimer?.cancel();
    super.dispose();
  }

  void _moveTo(LatLng pt, double zoom) {
    if (_mapReady) {
      try {
        _map.move(pt, zoom);
      } catch (_) {}
    } else {
      _pendingCenter = pt;
      _pendingZoom = zoom;
    }
  }

  Future<void> _loadSavedCenterAndLocate() async {
    var hasSaved = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      final lat = prefs.getDouble('lastMapLat');
      final lon = prefs.getDouble('lastMapLon');
      final zoom = prefs.getDouble('lastMapZoom');
      if (lat != null && lon != null) {
        _cameraCenter = LatLng(lat, lon);
        _initialZoom = (zoom ?? 11).clamp(4.0, 17.0);
        _centredOnce = true;
        hasSaved = true;
      }
    } catch (_) {}
    if (!hasSaved) {
      // Try OS cached GPS position before mounting FlutterMap so even first
      // launch opens at the user's city without loading Moscow tiles.
      try {
        final perm = await Geolocator.checkPermission();
        if (perm == LocationPermission.always || perm == LocationPermission.whileInUse) {
          final last = await Geolocator.getLastKnownPosition();
          if (last != null) {
            _cameraCenter = LatLng(last.latitude, last.longitude);
            _phonePos = _cameraCenter;
            _initialZoom = 11;
            _centredOnce = true;
            hasSaved = true;
            _saveCenter(_cameraCenter, zoom: _initialZoom);
          }
        }
      } catch (_) {}
    }
    if (mounted) setState(() => _centerLoaded = true);
    await _locateMe(requestIfDenied: !hasSaved, center: !hasSaved);
  }

  void _scheduleSaveCamera(LatLng pt, double zoom) {
    _saveCamTimer?.cancel();
    _saveCamTimer = Timer(const Duration(milliseconds: 600), () => _saveCenter(pt, zoom: zoom));
  }

  Future<void> _saveCenter(LatLng pt, {double? zoom}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble('lastMapLat', pt.latitude);
      await prefs.setDouble('lastMapLon', pt.longitude);
      if (zoom != null) await prefs.setDouble('lastMapZoom', zoom);
    } catch (_) {}
  }

  LatLng? _effectiveMe(Store store) {
    final p = store.myPosition;
    if (p != null) return LatLng(p.latitude, p.longitude);
    return _phonePos;
  }

  Future<void> _locateMe({required bool requestIfDenied, required bool center}) async {
    if (_locating) return;
    if (mounted) setState(() => _locating = true);
    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) {
        if (requestIfDenied && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(context.l10n.mapLocationOff),
            action: SnackBarAction(
              label: context.l10n.openSettings,
              onPressed: () {
                Geolocator.openLocationSettings();
              },
            ),
          ));
        }
        return;
      }
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied && requestIfDenied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
        if (requestIfDenied && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(context.l10n.logPositionDenied),
            action: SnackBarAction(
              label: context.l10n.openSettings,
              onPressed: () {
                Geolocator.openAppSettings();
              },
            ),
          ));
        }
        return;
      }

      // Fast path: last known GPS position for immediate centering.
      final last = await Geolocator.getLastKnownPosition();
      if (last != null && mounted) {
        final pt = LatLng(last.latitude, last.longitude);
        setState(() {
          _phonePos = pt;
          if (center) _cameraCenter = pt;
        });
        if (center) {
          _saveCenter(pt, zoom: 11);
          _centredOnce = true;
          _moveTo(pt, 11);
        }
      }

      // Fresh GPS fix.
      final fresh = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.medium, timeLimit: Duration(seconds: 12)),
      );
      if (!mounted) return;
      final pt = LatLng(fresh.latitude, fresh.longitude);
      setState(() {
        _phonePos = pt;
        if (center) _cameraCenter = pt;
      });
      if (center) {
        _saveCenter(pt, zoom: 12);
        _centredOnce = true;
        _moveTo(pt, 12);
      }
    } catch (_) {
      // Last-known position (if any) is already applied.
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _initTileCache() async {
    try {
      final dir = await getTemporaryDirectory();
      final tiles = Directory('${dir.path}/map_tiles');
      if (!await tiles.exists()) await tiles.create(recursive: true);
      if (mounted) {
        setState(() => _tileProvider = CachedTileProvider(tiles));
      }
    } catch (_) {}
  }

  /// Load cached viewport nodes from disk on open without hitting the network.
  Future<void> _loadCachedOnlineOnly() async {
    final cached = await loadCachedOnlineNodes();
    if (mounted && cached.isNotEmpty) {
      setState(() => _onlineNodes = cached);
    }
  }

  MapGeoBounds _currentFetchBounds() {
    final b = _visibleBounds;
    if (b != null) {
      return MapGeoBounds(
        south: b.south,
        north: b.north,
        west: b.west,
        east: b.east,
      ).padded(0.2);
    }
    return MapGeoBounds(
      south: (_cameraCenter.latitude - 1.0).clamp(-90.0, 90.0),
      north: (_cameraCenter.latitude + 1.0).clamp(-90.0, 90.0),
      west: (_cameraCenter.longitude - 1.5).clamp(-180.0, 180.0),
      east: (_cameraCenter.longitude + 1.5).clamp(-180.0, 180.0),
    );
  }

  /// Fetch online nodes strictly for the currently viewed map area when the
  /// user explicitly taps the Refresh button.
  Future<void> _refreshOnlineViewport() async {
    if (_loadingOnline) return;
    setState(() => _loadingOnline = true);
    try {
      final bounds = _currentFetchBounds();
      final res = await fetchOnlineMapNodes(
        bounds: bounds,
        fetchMeshCore: _showMeshCore,
        fetchMeshtastic: _showMeshtastic,
      );
      if (!mounted) return;
      setState(() => _onlineNodes = res.nodes);
      if (res.errors.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(res.errors.join('; '))));
      }
    } finally {
      if (mounted) setState(() => _loadingOnline = false);
    }
  }

  /// Local points worth framing: our GPS position and every locally heard node.
  List<LatLng> _localPoints(Store store) {
    final pts = <LatLng>[];
    final me = _effectiveMe(store);
    if (me != null) pts.add(me);
    for (final n in store.nodes.values) {
      if (n.hasPosition && _protoVisible(n.proto)) pts.add(LatLng(n.lat, n.lon));
    }
    return pts;
  }

  bool _protoVisible(p.Proto proto) => switch (proto) {
        p.Proto.meshCore => _showMeshCore,
        p.Proto.meshtastic => _showMeshtastic,
        _ => true,
      };

  void _fit(Store store) {
    final pts = _localPoints(store);
    if (pts.isEmpty) return;
    if (pts.length == 1) {
      _map.move(pts.first, 11);
    } else {
      _map.fitCamera(CameraFit.coordinates(coordinates: pts, padding: const EdgeInsets.all(60), maxZoom: 13));
    }
  }

  /// Filter online nodes to the current viewport and cap count so the map
  /// stays smooth even with tens of thousands of nodes globally.
  List<OnlineMapNode> _visibleOnlineNodes() {
    if (!_showOnline || _onlineNodes.isEmpty) return const [];
    final b = _visibleBounds;
    final filtered = <OnlineMapNode>[];
    for (final n in _onlineNodes) {
      if (!_protoVisible(n.proto)) continue;
      if (b != null) {
        if (n.lat < b.south || n.lat > b.north || n.lon < b.west || n.lon > b.east) continue;
      }
      filtered.add(n);
    }
    const maxMarkers = 220;
    if (filtered.length <= maxMarkers) return filtered;
    // Keep nodes closest to the camera center.
    final cLat = _cameraCenter.latitude;
    final cLon = _cameraCenter.longitude;
    filtered.sort((a, b) {
      final da = (a.lat - cLat) * (a.lat - cLat) + (a.lon - cLon) * (a.lon - cLon);
      final db = (b.lat - cLat) * (b.lat - cLat) + (b.lon - cLon) * (b.lon - cLon);
      return da.compareTo(db);
    });
    return filtered.sublist(0, maxMarkers);
  }

  void _showOnlineNodeSheet(OnlineMapNode n) {
    final l = context.l10n;
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (_) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            ProtoBadge(n.proto, size: 36),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(n.name, style: Theme.of(context).textTheme.titleMedium, overflow: TextOverflow.ellipsis),
                Text('${n.proto.label} · ${n.id}', style: Theme.of(context).textTheme.bodySmall),
              ]),
            ),
            Chip(label: Text(l.mapSourceInternet), visualDensity: VisualDensity.compact),
          ]),
          const SizedBox(height: 12),
          if (n.role.isNotEmpty) _infoRow(l.rowRole, n.role),
          if (n.hwModel.isNotEmpty) _infoRow('HW', n.hwModel),
          if (n.radioSummary.isNotEmpty) _infoRow(l.rowRadio, n.radioSummary),
          _infoRow('GPS', '${n.lat.toStringAsFixed(5)}, ${n.lon.toStringAsFixed(5)}'),
          if (n.lastSeen.isNotEmpty) _infoRow(l.mapLastSeen, n.lastSeen),
        ]),
      ),
    );
  }

  Widget _infoRow(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 96, child: Text(k, style: Theme.of(context).textTheme.bodySmall)),
          Expanded(child: SelectableText(v, style: const TextStyle(fontSize: 13))),
        ]),
      );

  List<Polyline> _buildPolylines(Store store, List<p.NodeEntry> locatedLocal, List<OnlineMapNode> visibleOnline) {
    if (!_showLinks) return const [];
    final lines = <Polyline>[];
    final mePt = _effectiveMe(store);

    if (_showLocal) {
      // 1. Traced routes (MeshCore & Meshtastic).
      for (final t in store.traces.values) {
        if (!t.reached) continue;
        final poly = <LatLng>[];
        if (mePt != null) poly.add(mePt);
        p.Proto proto = t.to.proto;
        for (final h in [...t.hops, t.to]) {
          final n = store.nodes[h];
          if (n != null && n.hasPosition && _protoVisible(n.proto)) {
            proto = n.proto;
            poly.add(LatLng(n.lat, n.lon));
          }
        }
        if (poly.length >= 2) {
          final col = proto == p.Proto.meshCore
              ? kMeshCore
              : proto == p.Proto.meshtastic
                  ? kMeshtastic
                  : kStar;
          lines.add(Polyline(points: poly, color: col, strokeWidth: 3));
        }
      }

      // 2. Direct local 0-hop LoRa links from our position.
      if (mePt != null) {
        for (final n in locatedLocal) {
          if (n.hops == 0) {
            final col = n.proto == p.Proto.meshCore ? kMeshCore : kMeshtastic;
            final alpha = ((n.rssiDbm + 125) / 60).clamp(0.35, 0.9);
            lines.add(Polyline(
              points: [mePt, LatLng(n.lat, n.lon)],
              color: col.withValues(alpha: alpha),
              strokeWidth: 2.0,
            ));
          }
        }
      }

      // 3. Observed MeshCore relay paths from message `via` 1-byte repeater prefixes.
      if (_showMeshCore) {
        final mcByPrefix = <String, LatLng>{};
        for (final n in visibleOnline) {
          if (n.proto == p.Proto.meshCore && n.id.length >= 2) {
            mcByPrefix.putIfAbsent(n.id.substring(0, 2).toLowerCase(), () => LatLng(n.lat, n.lon));
          }
        }
        for (final n in locatedLocal) {
          if (n.proto == p.Proto.meshCore && n.id.bytes.isNotEmpty) {
            final prefix = n.id.bytes.first.toRadixString(16).padLeft(2, '0').toLowerCase();
            mcByPrefix[prefix] = LatLng(n.lat, n.lon);
          }
        }
        final seenVia = <String>{};
        for (final m in store.messages.reversed) {
          final from = m.from;
          if (m.via.isEmpty || !seenVia.add('${from?.canonical ?? ''}:${m.via}')) continue;
          final poly = <LatLng>[];
          final sender = from != null ? store.nodes[from] : null;
          if (sender != null && sender.hasPosition) poly.add(LatLng(sender.lat, sender.lon));
          for (final tok in m.via.split(',')) {
            final pt = mcByPrefix[tok.trim().toLowerCase()];
            if (pt != null) poly.add(pt);
          }
          if (mePt != null) poly.add(mePt);
          if (poly.length >= 2) {
            lines.add(Polyline(points: poly, color: kMeshCore.withValues(alpha: 0.7), strokeWidth: 2.2));
          }
          if (seenVia.length >= 30) break;
        }
      }
    }

    if (_showOnline && visibleOnline.isNotEmpty) {
      const dist = Distance();
      final byId = <String, OnlineMapNode>{for (final n in visibleOnline) n.id: n};
      final addedEdges = <String>{};

      // 4. Explicit Meshtastic neighbor links from meshmap.net (when present).
      if (_showMeshtastic) {
        for (final n in visibleOnline) {
          if (n.proto != p.Proto.meshtastic || n.neighbors.isEmpty) continue;
          for (final nbId in n.neighbors) {
            final nb = byId[nbId];
            if (nb == null || nb.id == n.id) continue;
            final key = n.id.compareTo(nb.id) < 0 ? '${n.id}|${nb.id}' : '${nb.id}|${n.id}';
            if (!addedEdges.add(key)) continue;
            lines.add(Polyline(
              points: [LatLng(n.lat, n.lon), LatLng(nb.lat, nb.lon)],
              color: kMeshtastic.withValues(alpha: 0.45),
              strokeWidth: 1.5,
            ));
          }
        }
      }

      // 5. MeshCore repeater spider-web ("паутина"): link visible MeshCore
      //    repeaters/room-servers and nearby MeshCore nodes within 25 km.
      if (_showMeshCore) {
        final mcNodes = visibleOnline.where((n) => n.proto == p.Proto.meshCore).toList();
        final repeaters = mcNodes.where((n) => n.isRepeater).toList();
        var webCount = 0;
        const maxWebEdges = 180;
        const maxRangeKm = 25.0;

        for (final n in mcNodes) {
          if (webCount >= maxWebEdges) break;
          final nPt = LatLng(n.lat, n.lon);
          final candidates = <({OnlineMapNode rep, double km})>[];
          for (final r in repeaters) {
            if (r.id == n.id) continue;
            // Fast bounding-box prefilter (~0.25 deg ~ 28 km) before haversine.
            if ((r.lat - n.lat).abs() > 0.3 || (r.lon - n.lon).abs() > 0.5) continue;
            final km = dist.as(LengthUnit.Kilometer, nPt, LatLng(r.lat, r.lon));
            if (km <= maxRangeKm) candidates.add((rep: r, km: km));
          }
          candidates.sort((a, b) => a.km.compareTo(b.km));
          final limit = n.isRepeater ? 4 : 2;
          for (final c in candidates.take(limit)) {
            if (webCount >= maxWebEdges) break;
            final key = n.id.compareTo(c.rep.id) < 0 ? '${n.id}|${c.rep.id}' : '${c.rep.id}|${n.id}';
            if (!addedEdges.add(key)) continue;
            final isBackbone = n.isRepeater && c.rep.isRepeater;
            lines.add(Polyline(
              points: [nPt, LatLng(c.rep.lat, c.rep.lon)],
              color: kMeshCore.withValues(alpha: isBackbone ? 0.55 : 0.28),
              strokeWidth: isBackbone ? 1.8 : 1.1,
            ));
            webCount++;
          }
        }
      }
    }

    return lines;
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<Store>();
    final l = context.l10n;
    final mePt = _effectiveMe(store);
    final locatedLocal = _showLocal
        ? store.nodes.values.where((n) => n.hasPosition && _protoVisible(n.proto)).toList()
        : const <p.NodeEntry>[];
    final visibleOnline = _visibleOnlineNodes();
    final pts = _localPoints(store);

    if (!_centredOnce && pts.isNotEmpty) {
      _centredOnce = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _fit(store);
      });
    }

    final lines = _buildPolylines(store, locatedLocal, visibleOnline);

    return Stack(children: [
      if (!_centerLoaded)
        const ColoredBox(color: Color(0xFF10233A))
      else
      FlutterMap(
        mapController: _map,
        options: MapOptions(
          initialCenter: _cameraCenter,
          initialZoom: _initialZoom,
          backgroundColor: const Color(0xFF10233A),
          onMapReady: () {
            _mapReady = true;
            if (_pendingCenter != null) {
              final target = _pendingCenter!;
              final z = _pendingZoom;
              _pendingCenter = null;
              _map.move(target, z);
            }
            if (mounted) {
              setState(() {
                _visibleBounds = _map.camera.visibleBounds;
                _cameraCenter = _map.camera.center;
              });
            }
          },
          onPositionChanged: (pos, _) {
            final b = _map.camera.visibleBounds;
            _cameraCenter = pos.center;
            _scheduleSaveCamera(pos.center, pos.zoom);
            if (_visibleBounds == null ||
                (b.north - _visibleBounds!.north).abs() > 0.05 ||
                (b.west - _visibleBounds!.west).abs() > 0.05) {
              setState(() => _visibleBounds = b);
            }
          },
        ),
        children: [
          GraticuleLayer(north: l.latNorth, south: l.latSouth),
          TileLayer(
            urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
            userAgentPackageName: 'org.everymesh.everymesh',
            tileProvider: _tileProvider,
            keepBuffer: 2,
            panBuffer: 0,
            tileDisplay: const TileDisplay.fadeIn(duration: Duration(milliseconds: 150)),
          ),
          PolylineLayer(polylines: lines),
          MarkerLayer(markers: [
            // Online internet nodes underneath local nodes.
            for (final n in visibleOnline)
              Marker(
                point: LatLng(n.lat, n.lon),
                width: n.isRepeater ? 28 : 22,
                height: n.isRepeater ? 28 : 22,
                child: GestureDetector(
                  onTap: () => _showOnlineNodeSheet(n),
                  child: Container(
                    decoration: BoxDecoration(
                      color: (n.proto == p.Proto.meshCore ? kMeshCore : kMeshtastic).withValues(alpha: n.isRepeater ? 0.92 : 0.76),
                      shape: n.isRepeater ? BoxShape.rectangle : BoxShape.circle,
                      borderRadius: n.isRepeater ? BorderRadius.circular(6) : null,
                      border: Border.all(color: Colors.white70, width: n.isRepeater ? 1.5 : 1.1),
                    ),
                    alignment: Alignment.center,
                    child: n.isRepeater
                        ? const Icon(Icons.cell_tower, size: 15, color: Colors.black)
                        : Text(
                            n.proto.badge,
                            style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: Colors.black),
                          ),
                  ),
                ),
              ),
            if (mePt != null)
              Marker(
                point: mePt,
                width: 30,
                height: 30,
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.blueAccent.withValues(alpha: 0.9),
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 2),
                  ),
                ),
              ),
            // Local LoRa nodes on top with name labels and bright border.
            for (final n in locatedLocal)
              Marker(
                point: LatLng(n.lat, n.lon),
                width: 56,
                height: 58,
                alignment: Alignment.topCenter,
                child: GestureDetector(
                  onTap: () => showModalBottomSheet(
                    context: context,
                    showDragHandle: true,
                    isScrollControlled: true,
                    useSafeArea: true,
                    builder: (_) => NodeSheet(n),
                  ),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Container(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 2),
                      ),
                      child: ProtoBadge(n.proto, size: 32),
                    ),
                    Text(
                      n.name,
                      style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w700, backgroundColor: Color(0xCC0B1118)),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ]),
                ),
              ),
          ]),
        ],
      ),
      const Positioned(
        right: 6,
        bottom: 4,
        child: Text('© OpenStreetMap · meshcore.io · meshmap.net', style: TextStyle(fontSize: 9, color: Colors.white54, backgroundColor: Color(0x880B1118))),
      ),
      Positioned(
        left: 12,
        right: 12,
        top: 10,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Card(
            margin: EdgeInsets.zero,
            child: SwitchListTile(
              dense: true,
              title: Text(l.mapSharePosition),
              subtitle: Text(store.sharePosition
                  ? (store.myPosition == null ? l.mapWaitingGps : l.mapBroadcasting)
                  : '${l.mapSourceLocal}: ${locatedLocal.length} · ${l.mapSourceInternet}: ${visibleOnline.length}/${_onlineNodes.length}'),
              value: store.sharePosition,
              onChanged: (v) => store.setSharePosition(v),
            ),
          ),
          const SizedBox(height: 6),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              FilterChip(
                label: Text(l.mapSourceLocal),
                selected: _showLocal,
                visualDensity: VisualDensity.compact,
                onSelected: (v) => setState(() => _showLocal = v),
              ),
              const SizedBox(width: 6),
              FilterChip(
                label: Text(l.mapSourceInternet),
                selected: _showOnline,
                visualDensity: VisualDensity.compact,
                onSelected: (v) => setState(() => _showOnline = v),
              ),
              const SizedBox(width: 6),
              FilterChip(
                label: const Text('MeshCore'),
                selected: _showMeshCore,
                selectedColor: kMeshCore.withValues(alpha: 0.35),
                visualDensity: VisualDensity.compact,
                onSelected: (v) => setState(() => _showMeshCore = v),
              ),
              const SizedBox(width: 6),
              FilterChip(
                label: const Text('Meshtastic'),
                selected: _showMeshtastic,
                selectedColor: kMeshtastic.withValues(alpha: 0.35),
                visualDensity: VisualDensity.compact,
                onSelected: (v) => setState(() => _showMeshtastic = v),
              ),
              const SizedBox(width: 6),
              FilterChip(
                avatar: const Icon(Icons.hub_outlined, size: 16),
                label: Text(l.mapShowLinks),
                selected: _showLinks,
                visualDensity: VisualDensity.compact,
                onSelected: (v) => setState(() => _showLinks = v),
              ),
            ]),
          ),
        ]),
      ),
      Positioned(
        right: 12,
        bottom: 24,
        child: Column(children: [
          FloatingActionButton.small(
            heroTag: 'map_refresh',
            tooltip: l.mapRefreshOnline,
            onPressed: _loadingOnline ? null : _refreshOnlineViewport,
            child: _loadingOnline
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.cloud_sync),
          ),
          const SizedBox(height: 8),
          FloatingActionButton.small(
            heroTag: 'zin',
            tooltip: l.zoomIn,
            onPressed: () {
              if (_mapReady) _map.move(_map.camera.center, _map.camera.zoom + 1);
            },
            child: const Icon(Icons.add),
          ),
          const SizedBox(height: 8),
          FloatingActionButton.small(
            heroTag: 'zout',
            tooltip: l.zoomOut,
            onPressed: () {
              if (_mapReady) _map.move(_map.camera.center, _map.camera.zoom - 1);
            },
            child: const Icon(Icons.remove),
          ),
          const SizedBox(height: 8),
          FloatingActionButton.small(
            heroTag: 'my_loc',
            tooltip: l.mapMyLocation,
            onPressed: _locating ? null : () => _locateMe(requestIfDenied: true, center: true),
            backgroundColor: kStar,
            child: _locating
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                : const Icon(Icons.my_location, color: Colors.black),
          ),
          if (pts.length > 1) ...[
            const SizedBox(height: 8),
            FloatingActionButton.small(heroTag: 'fit', tooltip: l.fitAll, onPressed: () => _fit(store), child: const Icon(Icons.center_focus_strong)),
          ],
        ]),
      ),
    ]);
  }
}
