import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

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
  bool _loadingOnline = false;
  List<OnlineMapNode> _onlineNodes = const [];
  TileProvider _tileProvider = NetworkTileProvider();
  LatLngBounds? _visibleBounds;
  LatLng _cameraCenter = const LatLng(55.75, 37.62);

  @override
  void initState() {
    super.initState();
    _initTileCache();
    _loadOnline();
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

  Future<void> _loadOnline({bool forceRefresh = false}) async {
    if (_onlineNodes.isEmpty) {
      final cached = await loadCachedOnlineNodes();
      if (mounted && cached.isNotEmpty) {
        setState(() => _onlineNodes = cached);
      }
      if (!forceRefresh && cached.isNotEmpty) {
        // Refresh in background after showing cached nodes immediately.
        _refreshOnlineFromNet(silent: true);
        return;
      }
    }
    await _refreshOnlineFromNet(silent: !forceRefresh);
  }

  Future<void> _refreshOnlineFromNet({bool silent = false}) async {
    if (_loadingOnline) return;
    setState(() => _loadingOnline = true);
    try {
      final res = await fetchOnlineMapNodes();
      if (!mounted) return;
      if (res.nodes.isNotEmpty) {
        setState(() => _onlineNodes = res.nodes);
      }
      if (!silent && res.errors.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(res.errors.join('; '))));
      }
    } finally {
      if (mounted) setState(() => _loadingOnline = false);
    }
  }

  /// Local points worth framing: our GPS position and every locally heard node.
  List<LatLng> _localPoints(Store store) {
    final pts = <LatLng>[];
    final me = store.myPosition;
    if (me != null) pts.add(LatLng(me.latitude, me.longitude));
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

  @override
  Widget build(BuildContext context) {
    final store = context.watch<Store>();
    final l = context.l10n;
    final me = store.myPosition;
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

    final lines = <Polyline>[];
    if (_showLocal) {
      for (final t in store.traces.values) {
        if (!t.reached) continue;
        final poly = <LatLng>[];
        if (me != null) poly.add(LatLng(me.latitude, me.longitude));
        for (final h in [...t.hops, t.to]) {
          final n = store.nodes[h];
          if (n != null && n.hasPosition && _protoVisible(n.proto)) poly.add(LatLng(n.lat, n.lon));
        }
        if (poly.length >= 2) lines.add(Polyline(points: poly, color: kStar, strokeWidth: 3));
      }
    }

    return Stack(children: [
      FlutterMap(
        mapController: _map,
        options: MapOptions(
          initialCenter: _cameraCenter,
          initialZoom: 5,
          backgroundColor: const Color(0xFF10233A),
          onMapReady: () {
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
            keepBuffer: 6,
            panBuffer: 3,
            tileDisplay: const TileDisplay.fadeIn(duration: Duration(milliseconds: 150)),
          ),
          PolylineLayer(polylines: lines),
          MarkerLayer(markers: [
            // Online internet nodes underneath local nodes.
            for (final n in visibleOnline)
              Marker(
                point: LatLng(n.lat, n.lon),
                width: 24,
                height: 24,
                child: GestureDetector(
                  onTap: () => _showOnlineNodeSheet(n),
                  child: Container(
                    decoration: BoxDecoration(
                      color: (n.proto == p.Proto.meshCore ? kMeshCore : kMeshtastic).withValues(alpha: 0.78),
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white70, width: 1.2),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      n.proto.badge,
                      style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Colors.black),
                    ),
                  ),
                ),
              ),
            if (me != null)
              Marker(
                point: LatLng(me.latitude, me.longitude),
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
                  ? (me == null ? l.mapWaitingGps : l.mapBroadcasting)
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
            onPressed: _loadingOnline ? null : () => _loadOnline(forceRefresh: true),
            child: _loadingOnline
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.cloud_sync),
          ),
          const SizedBox(height: 8),
          FloatingActionButton.small(heroTag: 'zin', tooltip: l.zoomIn, onPressed: () => _map.move(_map.camera.center, _map.camera.zoom + 1), child: const Icon(Icons.add)),
          const SizedBox(height: 8),
          FloatingActionButton.small(heroTag: 'zout', tooltip: l.zoomOut, onPressed: () => _map.move(_map.camera.center, _map.camera.zoom - 1), child: const Icon(Icons.remove)),
          const SizedBox(height: 8),
          FloatingActionButton(heroTag: 'fit', tooltip: l.fitAll, onPressed: pts.isEmpty ? null : () => _fit(store), backgroundColor: pts.isEmpty ? Colors.grey : kStar, child: const Icon(Icons.center_focus_strong)),
        ]),
      ),
    ]);
  }
}
