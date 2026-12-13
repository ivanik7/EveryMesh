/// Transport to an EveryMesh node over BLE or Wi-Fi HTTP companion bridge:
/// scan/connect, first-time 6-digit OLED PIN pairing for Wi-Fi, send/poll
/// companion frames, and reconnect with backoff while enabled.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../protocol/companion.dart' as p;

enum LinkState { off, scanning, connecting, connected, reconnecting }

enum LinkTransport { ble, wifi }

/// Why scanning/connecting failed; the UI turns it into localized text.
enum LinkError { unsupported, locationOff, bluetoothOff, scanFailed, connectFailed }

enum WifiConnectResult { connected, pairingRequired, failed }

class FoundDevice {
  FoundDevice(this.device, this.name, this.rssi);
  final BluetoothDevice device;
  final String name;
  final int rssi;
  String get id => device.remoteId.str;
}

class SavedBleNode {
  const SavedBleNode({required this.id, this.name = '', this.lastUsedMs = 0});
  final String id;
  final String name;
  final int lastUsedMs;

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'lastUsedMs': lastUsedMs};

  static SavedBleNode? fromJson(Map<String, dynamic> j) {
    final id = j['id'] as String?;
    if (id == null || id.isEmpty) return null;
    return SavedBleNode(
      id: id,
      name: (j['name'] as String?) ?? '',
      lastUsedMs: (j['lastUsedMs'] as num?)?.toInt() ?? 0,
    );
  }
}

class DiscoveredWifiNode {
  const DiscoveredWifiNode({required this.host, this.name = '', this.board = '', this.firmware = ''});
  final String host;
  final String name;
  final String board;
  final String firmware;
}

class SavedWifiNode {
  const SavedWifiNode({required this.host, required this.token, this.name = '', this.lastUsedMs = 0});
  final String host;
  final String token;
  final String name;
  final int lastUsedMs;

  Map<String, dynamic> toJson() => {'host': host, 'token': token, 'name': name, 'lastUsedMs': lastUsedMs};

  static SavedWifiNode? fromJson(Map<String, dynamic> j) {
    final host = j['host'] as String?;
    final token = j['token'] as String?;
    if (host == null || host.isEmpty || token == null || token.isEmpty) return null;
    return SavedWifiNode(
      host: host,
      token: token,
      name: (j['name'] as String?) ?? '',
      lastUsedMs: (j['lastUsedMs'] as num?)?.toInt() ?? 0,
    );
  }
}

class BleLink extends ChangeNotifier {
  BleLink() {
    ready = Future.wait([_loadSavedWifiNodes(), _loadSavedBleNodes()]).then((_) {});
  }

  late final Future<void> ready;

  static const _savedWifiKey = 'everymesh_wifi_nodes_v1';
  static const _savedBleKey = 'everymesh_ble_nodes_v1';

  LinkState state = LinkState.off;
  LinkTransport transport = LinkTransport.ble;
  LinkError? error;
  /// Raw plugin or HTTP error detail.
  String errorDetail = '';
  final List<FoundDevice> found = [];
  final List<SavedBleNode> savedBleNodes = [];
  final List<SavedWifiNode> savedWifiNodes = [];
  final List<DiscoveredWifiNode> discoveredWifiNodes = [];
  bool wifiScanning = false;
  int _wifiScanGen = 0;

  BluetoothDevice? _device;
  BluetoothCharacteristic? _rx;
  StreamSubscription? _scanSub, _notifySub, _connSub;

  String? _wifiHost;
  String? _wifiToken;
  String _wifiName = '';
  Timer? _wifiPollTimer;
  bool _wifiPollingPaused = false;
  Future<void> _wifiQueue = Future<void>.value();
  int _wifiFailCount = 0;

  final p.Framer _framer = p.Framer();
  final StreamController<p.Response> _responses = StreamController.broadcast();
  bool _wantConnected = false;
  int _backoffS = 1;
  int mtu = 23;

  Stream<p.Response> get responses => _responses.stream;
  String? get deviceId => transport == LinkTransport.wifi
      ? (_wifiHost != null ? 'wifi:$_wifiHost' : null)
      : _device?.remoteId.str;
  String get deviceName => transport == LinkTransport.wifi
      ? (_wifiName.isNotEmpty ? _wifiName : (_wifiHost ?? ''))
      : (_device?.platformName ?? '');
  String? get wifiHost => _wifiHost;

  static String normalizeHost(String raw) {
    var s = raw.trim();
    if (s.startsWith('http://')) s = s.substring(7);
    if (s.startsWith('https://')) s = s.substring(8);
    final slash = s.indexOf('/');
    if (slash >= 0) s = s.substring(0, slash);
    return s.trim();
  }

  Future<void> _loadSavedWifiNodes() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_savedWifiKey);
      if (raw == null || raw.isEmpty) return;
      final list = jsonDecode(raw) as List<dynamic>;
      savedWifiNodes
        ..clear()
        ..addAll(list.whereType<Map<String, dynamic>>().map(SavedWifiNode.fromJson).whereType<SavedWifiNode>());
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _persistSavedWifiNodes() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_savedWifiKey, jsonEncode(savedWifiNodes.map((n) => n.toJson()).toList()));
    } catch (_) {}
  }

  SavedWifiNode? savedWifiFor(String host) {
    final norm = normalizeHost(host);
    for (final n in savedWifiNodes) {
      if (n.host == norm) return n;
    }
    return null;
  }

  Future<void> saveWifiNode(SavedWifiNode node) async {
    final existing = savedWifiFor(node.host);
    final keepName = node.name.isNotEmpty ? node.name : (existing?.name ?? '');
    final ts = node.lastUsedMs > 0 ? node.lastUsedMs : DateTime.now().millisecondsSinceEpoch;
    savedWifiNodes.removeWhere((n) => n.host == node.host);
    savedWifiNodes.insert(0, SavedWifiNode(host: node.host, token: node.token, name: keepName, lastUsedMs: ts));
    await _persistSavedWifiNodes();
    notifyListeners();
  }

  Future<void> removeSavedWifiNode(String host) async {
    savedWifiNodes.removeWhere((n) => n.host == host);
    await _persistSavedWifiNodes();
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString('device') == 'wifi:$host') {
        await prefs.remove('device');
      }
    } catch (_) {}
    if (transport == LinkTransport.wifi && _wifiHost == host) {
      await disconnect();
    }
    notifyListeners();
  }

  Future<void> _loadSavedBleNodes() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_savedBleKey);
      if (raw != null && raw.isNotEmpty) {
        final list = jsonDecode(raw) as List<dynamic>;
        savedBleNodes
          ..clear()
          ..addAll(list.whereType<Map<String, dynamic>>().map(SavedBleNode.fromJson).whereType<SavedBleNode>());
      } else {
        // Migrate last connected BLE device from legacy prefs key if present.
        final legacy = prefs.getString('device');
        if (legacy != null && legacy.isNotEmpty && !legacy.startsWith('wifi:')) {
          savedBleNodes.add(SavedBleNode(id: legacy, lastUsedMs: 1));
        }
      }
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _persistSavedBleNodes() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_savedBleKey, jsonEncode(savedBleNodes.map((n) => n.toJson()).toList()));
    } catch (_) {}
  }

  Future<void> saveBleNode(SavedBleNode node) async {
    final existingIdx = savedBleNodes.indexWhere((n) => n.id == node.id);
    final keepName = node.name.isNotEmpty
        ? node.name
        : (existingIdx >= 0 ? savedBleNodes[existingIdx].name : '');
    final ts = node.lastUsedMs > 0 ? node.lastUsedMs : DateTime.now().millisecondsSinceEpoch;
    savedBleNodes.removeWhere((n) => n.id == node.id);
    savedBleNodes.insert(0, SavedBleNode(id: node.id, name: keepName, lastUsedMs: ts));
    await _persistSavedBleNodes();
    notifyListeners();
  }

  Future<void> removeSavedBleNode(String id) async {
    savedBleNodes.removeWhere((n) => n.id == id);
    await _persistSavedBleNodes();
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString('device') == id) {
        await prefs.remove('device');
      }
    } catch (_) {}
    if (transport == LinkTransport.ble && _device?.remoteId.str == id) {
      await disconnect();
    }
    notifyListeners();
  }

  /// Most recently connected device ID (`wifi:<host>` or BLE MAC) across both
  /// saved lists, or `null` if both lists are empty.
  String? mostRecentDeviceId() {
    final ble = savedBleNodes.isNotEmpty ? savedBleNodes.first : null;
    final wifi = savedWifiNodes.isNotEmpty ? savedWifiNodes.first : null;
    if (ble == null && wifi == null) return null;
    if (ble != null && wifi == null) return ble.id;
    if (wifi != null && ble == null) return 'wifi:${wifi.host}';
    return wifi!.lastUsedMs >= ble!.lastUsedMs ? 'wifi:${wifi.host}' : ble.id;
  }

  /// Whether [id] still exists in the saved BLE or Wi-Fi recent list.
  bool hasSavedDevice(String id) {
    if (id.startsWith('wifi:')) {
      return savedWifiFor(id.substring(5)) != null;
    }
    return savedBleNodes.any((n) => n.id == id);
  }

  /// Update the display name of the currently connected BLE or Wi-Fi node
  /// once NodeInfo arrives from the firmware.
  Future<void> updateCurrentNodeName(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    if (transport == LinkTransport.wifi) {
      final host = _wifiHost;
      if (host == null) return;
      _wifiName = trimmed;
      final existing = savedWifiFor(host);
      if (existing != null && existing.name != trimmed) {
        await saveWifiNode(SavedWifiNode(host: host, token: existing.token, name: trimmed));
      } else {
        notifyListeners();
      }
    } else {
      final dev = _device;
      if (dev == null) return;
      await saveBleNode(SavedBleNode(id: dev.remoteId.str, name: trimmed));
    }
  }

  // ------------------------------------------------------------------ BLE

  Future<void> startScan() async {
    if (state == LinkState.scanning) return;
    // Stop any background reconnect attempt so it cannot clobber BLE scanning.
    _wantConnected = false;
    _stopWifiLoop();
    found.clear();
    transport = LinkTransport.ble;
    error = null;
    errorDetail = '';
    state = LinkState.scanning;
    notifyListeners();
    try {
      if (await FlutterBluePlus.isSupported == false) {
        error = LinkError.unsupported;
        state = LinkState.off;
        notifyListeners();
        return;
      }
      var adapter = FlutterBluePlus.adapterStateNow;
      if (adapter == BluetoothAdapterState.unknown) {
        try {
          adapter = await FlutterBluePlus.adapterState
              .where((s) => s != BluetoothAdapterState.unknown)
              .first
              .timeout(const Duration(seconds: 3));
        } catch (_) {
          adapter = FlutterBluePlus.adapterStateNow;
        }
      }
      if (adapter != BluetoothAdapterState.on) {
        try {
          await FlutterBluePlus.turnOn();
        } catch (_) {}
        await FlutterBluePlus.adapterState.where((s) => s == BluetoothAdapterState.on).first.timeout(const Duration(seconds: 8));
      }

      // Include already-connected / system-known EveryMesh BLE devices:
      // when the ESP32 is still holding a GATT session, it does not advertise.
      void addOrUpdate(BluetoothDevice dev, String name, int rssi) {
        final i = found.indexWhere((f) => f.id == dev.remoteId.str);
        final fd = FoundDevice(dev, name, rssi);
        if (i < 0) {
          found.add(fd);
        } else {
          found[i] = fd;
        }
      }

      try {
        final sys = await FlutterBluePlus.systemDevices([Guid(p.serviceUuid)]);
        for (final d in sys) {
          addOrUpdate(d, d.platformName, -50);
        }
      } catch (_) {}
      try {
        for (final d in FlutterBluePlus.connectedDevices) {
          final n = d.platformName;
          if (n.startsWith(p.advNamePrefix) || n.toLowerCase().contains('everymesh')) {
            addOrUpdate(d, n, -50);
          }
        }
      } catch (_) {}
      if (found.isNotEmpty) notifyListeners();

      await _scanSub?.cancel();
      _scanSub = FlutterBluePlus.onScanResults.listen((results) {
        for (final r in results) {
          final name = r.advertisementData.advName.isNotEmpty ? r.advertisementData.advName : r.device.platformName;
          final hasService = r.advertisementData.serviceUuids.any((u) => u.str128.toLowerCase() == p.serviceUuid);
          if (!hasService && !name.startsWith(p.advNamePrefix) && !name.toLowerCase().contains('everymesh')) continue;
          addOrUpdate(r.device, name, r.rssi);
        }
        notifyListeners();
      });
      await FlutterBluePlus.startScan(timeout: const Duration(seconds: 12), androidScanMode: AndroidScanMode.lowLatency);
      await FlutterBluePlus.isScanning.where((s) => s == false).first;
    } catch (e) {
      final msg = e.toString();
      if (msg.contains('Location') || msg.contains('location')) {
        error = LinkError.locationOff;
      } else if (msg.contains('bluetooth') || msg.contains('Bluetooth') || msg.contains('adapter')) {
        error = LinkError.bluetoothOff;
      } else {
        error = LinkError.scanFailed;
        errorDetail = msg;
      }
    }
    if (state == LinkState.scanning) state = LinkState.off;
    notifyListeners();
  }

  Future<void> stopScan() async {
    try {
      await FlutterBluePlus.stopScan();
    } catch (_) {}
  }

  Future<void> connect(BluetoothDevice device) async {
    _stopWifiLoop();
    stopWifiScan();
    transport = LinkTransport.ble;
    _wantConnected = true;
    _device = device;
    _backoffS = 1;
    await stopScan();
    state = LinkState.off;
    await _connectOnce();
  }

  Future<void> connectById(String id) async {
    if (id.startsWith('wifi:')) {
      await connectWifi(id.substring(5));
      return;
    }
    await connect(BluetoothDevice.fromId(id));
  }

  Future<void> _connectOnce() async {
    final device = _device;
    if (device == null) return;
    state = state == LinkState.off ? LinkState.connecting : LinkState.reconnecting;
    error = null;
    errorDetail = '';
    notifyListeners();
    try {
      await device.connect(timeout: const Duration(seconds: 15), autoConnect: false);
      await _connSub?.cancel();
      _connSub = device.connectionState.listen((s) {
        if (s == BluetoothConnectionState.disconnected) _onDisconnected();
      });
      try {
        mtu = await device.requestMtu(247);
      } catch (_) {
        mtu = 23;
      }
      final services = await device.discoverServices();
      final svc = services.firstWhere((s) => s.uuid.str128.toLowerCase() == p.serviceUuid, orElse: () => throw Exception('EveryMesh service not found'));
      _rx = svc.characteristics.firstWhere((c) => c.uuid.str128.toLowerCase() == p.rxUuid);
      final tx = svc.characteristics.firstWhere((c) => c.uuid.str128.toLowerCase() == p.txUuid);
      await _notifySub?.cancel();
      _notifySub = tx.onValueReceived.listen(_onBytes);
      await tx.setNotifyValue(true);
      state = LinkState.connected;
      _backoffS = 1;
      String advName = device.platformName;
      if (advName.isEmpty) {
        for (final f in found) {
          if (f.id == device.remoteId.str && f.name.isNotEmpty) {
            advName = f.name;
            break;
          }
        }
      }
      unawaited(saveBleNode(SavedBleNode(id: device.remoteId.str, name: advName)));
      notifyListeners();
    } catch (e) {
      debugPrint('connect failed: $e');
      error = _wantConnected ? null : LinkError.connectFailed;
      try {
        await device.disconnect();
      } catch (_) {}
      _onDisconnected();
    }
  }

  // ------------------------------------------------------------------ Wi-Fi

  void stopWifiScan() {
    _wifiScanGen++;
    if (wifiScanning) {
      wifiScanning = false;
      notifyListeners();
    }
  }

  static bool _isLanInterface(String name) {
    final n = name.toLowerCase();
    for (final bad in const ['rmnet', 'ccmni', 'tun', 'ppp', 'pdp', 'wwan', 'dummy', 'v4-', 'clat']) {
      if (n.startsWith(bad)) return false;
    }
    return true;
  }

  static bool _isPrivateLanIpv4(String ip) {
    if (ip.startsWith('192.168.') || ip.startsWith('10.')) return true;
    if (ip.startsWith('172.')) {
      final parts = ip.split('.');
      final second = parts.length == 4 ? int.tryParse(parts[1]) : null;
      if (second != null && second >= 16 && second <= 31) return true;
    }
    return false;
  }

  /// Auto-discover EveryMesh nodes on the local Wi-Fi subnet(s) by probing
  /// TCP port 80 and confirming `GET /api/status`.
  Future<void> scanWifiNodes() async {
    final gen = ++_wifiScanGen;
    wifiScanning = true;
    discoveredWifiNodes.clear();
    notifyListeners();

    void recordNode(DiscoveredWifiNode node) {
      if (gen != _wifiScanGen) return;
      final idx = discoveredWifiNodes.indexWhere((x) => x.host == node.host);
      if (idx < 0) {
        discoveredWifiNodes.add(node);
      } else {
        discoveredWifiNodes[idx] = node;
      }
      notifyListeners();
    }

    // Check mDNS hostname independently so slow Android DNS cannot stall IPv4 batches.
    unawaited(() async {
      try {
        final addrs = await InternetAddress.lookup('everymesh.local', type: InternetAddressType.IPv4)
            .timeout(const Duration(milliseconds: 1500));
        if (addrs.isEmpty || gen != _wifiScanGen) return;
        final node = await _probeWifiHost(addrs.first.address);
        if (node != null) recordNode(node);
      } catch (_) {}
    }());

    final candidates = <String>{};
    for (final n in savedWifiNodes) {
      if (n.host.isNotEmpty) candidates.add(n.host);
    }

    final ownIps = <String>{};
    final prefixes = <String>{};
    try {
      final ifaces = await NetworkInterface.list(type: InternetAddressType.IPv4, includeLoopback: false);
      for (final iface in ifaces) {
        if (!_isLanInterface(iface.name)) continue;
        for (final addr in iface.addresses) {
          final ip = addr.address;
          if (_isPrivateLanIpv4(ip)) {
            ownIps.add(ip);
            final parts = ip.split('.');
            if (parts.length == 4) {
              prefixes.add('${parts[0]}.${parts[1]}.${parts[2]}');
            }
          }
        }
      }
    } catch (_) {}

    for (final prefix in prefixes) {
      for (var i = 1; i <= 254; i++) {
        final ip = '$prefix.$i';
        if (!ownIps.contains(ip)) candidates.add(ip);
      }
    }

    final list = candidates.toList(growable: false);
    const batchSize = 40;
    try {
      for (var offset = 0; offset < list.length; offset += batchSize) {
        if (gen != _wifiScanGen) return;
        final end = (offset + batchSize) > list.length ? list.length : (offset + batchSize);
        final batch = list.sublist(offset, end);
        await Future.wait(batch.map((host) async {
          if (gen != _wifiScanGen) return;
          final node = await _probeWifiHost(host);
          if (node != null) recordNode(node);
        }));
      }
    } finally {
      if (gen == _wifiScanGen) {
        wifiScanning = false;
        notifyListeners();
      }
    }
  }

  Future<DiscoveredWifiNode?> _probeWifiHost(String host) async {
    try {
      final sock = await Socket.connect(host, 80, timeout: const Duration(milliseconds: 450));
      sock.destroy();
    } catch (_) {
      return null;
    }
    try {
      final res = await _httpRequest(host, 'GET', '/api/status', timeout: const Duration(milliseconds: 1800));
      if (res.status != 200) return null;
      final j = jsonDecode(utf8.decode(res.body, allowMalformed: true));
      if (j is! Map<String, dynamic>) return null;
      if (j['uptime_s'] is! num && j['firmware'] is! String && j['board'] is! String) return null;
      final wifi = j['wifi'];
      final ip = (wifi is Map && wifi['ip'] is String && (wifi['ip'] as String).isNotEmpty)
          ? wifi['ip'] as String
          : host;
      final savedName = savedWifiFor(ip)?.name ?? savedWifiFor(host)?.name ?? '';
      return DiscoveredWifiNode(
        host: ip,
        name: (j['name'] as String?) ?? savedName,
        board: (j['board'] as String?) ?? '',
        firmware: (j['firmware'] as String?) ?? '',
      );
    } catch (_) {
      return null;
    }
  }

  Future<({int status, Uint8List body})> _httpRequest(
    String host,
    String method,
    String path, {
    Uint8List? body,
    String? contentType,
    String? token,
    Duration timeout = const Duration(seconds: 6),
  }) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final uri = Uri.parse('http://$host$path');
      final req = await client.openUrl(method, uri).timeout(timeout);
      req.persistentConnection = false;
      req.headers.set(HttpHeaders.connectionHeader, 'close');
      if (contentType != null) req.headers.set(HttpHeaders.contentTypeHeader, contentType);
      if (token != null && token.isNotEmpty) req.headers.set('X-EveryMesh-Token', token);
      if (body != null) {
        req.contentLength = body.length;
        req.add(body);
      }
      final resp = await req.close().timeout(timeout);
      final chunks = <int>[];
      await for (final c in resp.timeout(timeout)) {
        chunks.addAll(c);
      }
      return (status: resp.statusCode, body: Uint8List.fromList(chunks));
    } finally {
      client.close(force: true);
    }
  }

  /// Serialize all HTTP requests to the ESP32's 2-socket server.
  Future<T> _enqueueWifi<T>(Future<T> Function() fn) {
    final completer = Completer<T>();
    _wifiQueue = _wifiQueue.then((_) async {
      try {
        completer.complete(await fn());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  /// Request the node to show a 6-digit pairing PIN on its OLED screen.
  Future<String?> startWifiPair(String rawHost) async {
    final host = normalizeHost(rawHost);
    if (host.isEmpty) return 'Empty IP';
    try {
      final res = await _enqueueWifi(() => _httpRequest(host, 'POST', '/api/pair/start', body: Uint8List(0), contentType: 'application/json'));
      if (res.status == 200) return null;
      final txt = utf8.decode(res.body, allowMalformed: true);
      try {
        final j = jsonDecode(txt) as Map<String, dynamic>;
        return (j['error'] as String?) ?? 'HTTP ${res.status}';
      } catch (_) {
        return 'HTTP ${res.status}';
      }
    } catch (e) {
      return e.toString();
    }
  }

  /// Confirm the 6-digit PIN from the OLED screen, save token, and connect.
  Future<String?> confirmWifiPair(String rawHost, String code) async {
    final host = normalizeHost(rawHost);
    try {
      final payload = Uint8List.fromList(utf8.encode(jsonEncode({'code': code.trim()})));
      final res = await _enqueueWifi(() => _httpRequest(host, 'POST', '/api/pair/confirm', body: payload, contentType: 'application/json'));
      final txt = utf8.decode(res.body, allowMalformed: true);
      final j = jsonDecode(txt) as Map<String, dynamic>;
      if (res.status == 200 && j['ok'] == true && j['token'] is String) {
        final token = j['token'] as String;
        final name = (j['name'] as String?) ?? '';
        await saveWifiNode(SavedWifiNode(host: host, token: token, name: name));
        final conn = await connectWifi(host, token: token, name: name);
        return conn == WifiConnectResult.connected ? null : (errorDetail.isNotEmpty ? errorDetail : 'Connection failed');
      }
      return (j['error'] as String?) ?? 'Invalid code';
    } catch (e) {
      return e.toString();
    }
  }

  /// Connect to an EveryMesh node over Wi-Fi. Returns [WifiConnectResult.pairingRequired]
  /// if this node has not been paired with a 6-digit OLED code yet.
  Future<WifiConnectResult> connectWifi(String rawHost, {String? token, String? name}) async {
    final host = normalizeHost(rawHost);
    if (host.isEmpty) return WifiConnectResult.failed;

    await stopScan();
    stopWifiScan();
    try {
      await _device?.disconnect();
    } catch (_) {}
    _stopWifiLoop();

    if (savedWifiNodes.isEmpty) {
      await _loadSavedWifiNodes();
    }
    final saved = savedWifiFor(host);
    final effectiveToken = token ?? saved?.token ?? '';
    final effectiveName = name ?? saved?.name ?? '';

    transport = LinkTransport.wifi;
    _wifiHost = host;
    _wifiToken = effectiveToken;
    _wifiName = effectiveName;
    _wantConnected = true;
    error = null;
    errorDetail = '';
    state = LinkState.connecting;
    notifyListeners();

    if (effectiveToken.isEmpty) {
      _wantConnected = false;
      state = LinkState.off;
      notifyListeners();
      return WifiConnectResult.pairingRequired;
    }

    try {
      final res = await _enqueueWifi(() => _httpRequest(host, 'GET', '/api/companion/poll', token: effectiveToken));
      if (res.status == 401) {
        await removeSavedWifiNode(host);
        _wifiToken = '';
        _wantConnected = false;
        state = LinkState.off;
        notifyListeners();
        return WifiConnectResult.pairingRequired;
      }
      if (res.status != 200) {
        throw Exception('HTTP ${res.status}');
      }
      _wifiFailCount = 0;
      state = LinkState.connected;
      unawaited(saveWifiNode(SavedWifiNode(host: host, token: effectiveToken, name: effectiveName)));
      notifyListeners();
      if (res.body.isNotEmpty) _onBytes(res.body);
      _startWifiLoop();
      return WifiConnectResult.connected;
    } catch (e) {
      debugPrint('wifi connect failed: $e');
      _wantConnected = false;
      error = LinkError.connectFailed;
      errorDetail = e.toString();
      state = LinkState.off;
      notifyListeners();
      return WifiConnectResult.failed;
    }
  }

  /// Temporarily pause background `/api/companion/poll` requests (e.g. while
  /// streaming a Wi-Fi OTA image to the ESP32's 2-socket HTTP server).
  void setWifiPollingPaused(bool paused) {
    _wifiPollingPaused = paused;
  }

  void _startWifiLoop() {
    _wifiPollTimer?.cancel();
    _wifiPollTimer = Timer.periodic(const Duration(milliseconds: 900), (_) {
      if (!_wifiPollingPaused && transport == LinkTransport.wifi && _wantConnected && state == LinkState.connected) {
        _pollWifiOnce();
      }
    });
  }

  void _stopWifiLoop() {
    _wifiPollTimer?.cancel();
    _wifiPollTimer = null;
  }

  Future<void> _pollWifiOnce() async {
    final host = _wifiHost;
    final token = _wifiToken;
    if (host == null || token == null || token.isEmpty) return;
    try {
      final res = await _enqueueWifi(() => _httpRequest(host, 'GET', '/api/companion/poll', token: token));
      if (res.status == 401) {
        await disconnect();
        return;
      }
      if (res.status == 200) {
        _wifiFailCount = 0;
        if (state == LinkState.reconnecting) {
          state = LinkState.connected;
          notifyListeners();
        }
        if (res.body.isNotEmpty) {
          _onBytes(res.body);
          // Drain immediately if more queued frames remain.
          unawaited(_pollWifiOnce());
        }
      }
    } catch (e) {
      _wifiFailCount++;
      if (_wifiFailCount >= 4 && state == LinkState.connected) {
        debugPrint('wifi poll lost connection: $e');
        state = LinkState.reconnecting;
        notifyListeners();
      }
    }
  }

  // ------------------------------------------------------------------ Common

  void _onBytes(List<int> bytes) {
    for (final f in _framer.push(bytes)) {
      try {
        _responses.add(p.Response.decode(f));
      } catch (e) {
        debugPrint('bad frame: $e');
      }
    }
  }

  void _onDisconnected() {
    if (transport != LinkTransport.ble || state == LinkState.off) return;
    state = _wantConnected ? LinkState.reconnecting : LinkState.off;
    notifyListeners();
    if (_wantConnected) {
      Future.delayed(Duration(seconds: _backoffS), () {
        if (_wantConnected && transport == LinkTransport.ble && state != LinkState.connected) _connectOnce();
      });
      _backoffS = (_backoffS * 2).clamp(1, 6);
    }
  }

  Future<void> disconnect() async {
    _wantConnected = false;
    _stopWifiLoop();
    state = LinkState.off;
    notifyListeners();
    try {
      await _device?.disconnect();
    } catch (_) {}
  }

  /// Send one companion request (BLE chunked write or Wi-Fi HTTP POST).
  Future<void> send(p.Request req) async {
    if (state != LinkState.connected) throw Exception('not connected');
    final bytes = req.encode();
    if (transport == LinkTransport.wifi) {
      final host = _wifiHost;
      final token = _wifiToken;
      if (host == null || token == null || token.isEmpty) throw Exception('not connected');
      final res = await _enqueueWifi(() => _httpRequest(
            host,
            'POST',
            '/api/companion',
            body: bytes,
            contentType: 'application/octet-stream',
            token: token,
          ));
      if (res.status == 401) {
        await disconnect();
        throw Exception('pairing required');
      }
      if (res.status != 200) {
        throw Exception('HTTP ${res.status}');
      }
      _wifiFailCount = 0;
      if (res.body.isNotEmpty) _onBytes(res.body);
      // Schedule a quick poll to pick up deferred CompanionAction responses.
      Future.delayed(const Duration(milliseconds: 140), () {
        if (transport == LinkTransport.wifi && state == LinkState.connected) {
          _pollWifiOnce();
        }
      });
      return;
    }

    final rx = _rx;
    if (rx == null) throw Exception('not connected');
    final chunk = (mtu - 3).clamp(20, 244);
    for (var i = 0; i < bytes.length; i += chunk) {
      final end = (i + chunk) > bytes.length ? bytes.length : i + chunk;
      await rx.write(Uint8List.sublistView(bytes, i, end), withoutResponse: rx.properties.writeWithoutResponse);
    }
  }

  @override
  void dispose() {
    _wifiScanGen++;
    _stopWifiLoop();
    _scanSub?.cancel();
    _notifySub?.cancel();
    _connSub?.cancel();
    _responses.close();
    super.dispose();
  }
}
