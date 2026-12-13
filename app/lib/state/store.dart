/// Application state: what the node told us, plus local chat history.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ble/link.dart';
import '../l10n/l10n.dart';
import '../protocol/companion.dart' as p;
import '../protocol/radio_tables.dart' as rt;
import '../protocol/share_links.dart' as sl;
import '../protocol/updater.dart' as upd;
import '../protocol/trace_path.dart' as tp;

/// A chat line, ours or theirs.
class ChatMessage {
  ChatMessage({required this.thread, required this.text, required this.mine, required this.at, this.from, this.fromName = '', this.security = p.Security.none, this.rssiDbm = 0, this.hops = 0, this.handle, this.delivery = p.Delivery.queued, this.reason = 0, this.seq, this.via = ''});
  final String thread;
  final String text;
  final bool mine;
  final DateTime at;
  final p.NodeId? from;
  final String fromName;
  /// Path as the protocol reports it (last relay / repeater hashes).
  final String via;
  final p.Security security;
  final int rssiDbm, hops;
  int? handle;
  p.Delivery delivery;
  int reason;
  int? seq;

  Map<String, dynamic> toJson() => {'t': thread, 'x': text, 'm': mine, 'a': at.millisecondsSinceEpoch, 'f': from?.toJson(), 'n': fromName, 's': security.code, 'r': rssiDbm, 'h': hops, 'd': delivery.index, 'q': seq, 'v': via};
  factory ChatMessage.fromJson(Map<String, dynamic> j) => ChatMessage(thread: j['t'], text: j['x'], mine: j['m'], at: DateTime.fromMillisecondsSinceEpoch(j['a']), from: j['f'] == null ? null : p.NodeId.fromJson(j['f']), fromName: j['n'] ?? '', security: p.Security.fromCode(j['s'] ?? 0), rssiDbm: j['r'] ?? 0, hops: j['h'] ?? 0, delivery: p.Delivery.values[j['d'] ?? 0], seq: j['q'], via: j['v'] ?? '');
}

/// A conversation: a contact (any network) or a channel.
class Thread {
  Thread({required this.key, required this.title, required this.proto, this.target, this.channel});
  final String key;
  final String title;
  final p.Proto proto;
  /// Destination for replies (null for a channel = broadcast on proto).
  final p.NodeId? target;
  final String? channel;
  int unread = 0;
  DateTime? last;
  String preview = '';
  p.Security security = p.Security.none;

  Map<String, dynamic> toJson() => {'k': key, 'ti': title, 'p': proto.code, 'tg': target?.toJson(), 'c': channel, 'u': unread, 'l': last?.millisecondsSinceEpoch, 'v': preview, 's': security.code};
  factory Thread.fromJson(Map<String, dynamic> j) => Thread(key: j['k'], title: j['ti'], proto: p.Proto.fromCode(j['p']), target: j['tg'] == null ? null : p.NodeId.fromJson(j['tg']), channel: j['c'])
    ..unread = j['u'] ?? 0
    ..last = j['l'] == null ? null : DateTime.fromMillisecondsSinceEpoch(j['l'])
    ..preview = j['v'] ?? ''
    ..security = p.Security.fromCode(j['s'] ?? 0);
}

class Store extends ChangeNotifier {
  Store(this.link) {
    _sub = link.responses.listen(_onResponse);
    link.addListener(_onLinkChanged);
    _load();
  }

  final BleLink link;
  StreamSubscription? _sub;
  /// Strings for texts the store writes itself (previews, notifications,
  /// event log). The app sets this to the active UI language.
  AppLocalizations l10n = lookupAppLocalizations(const Locale('en'));
  p.NodeInfo? info;
  p.Status? status;
  p.Settings? settings;
  /// Node identities on MeshCore / Meshtastic (IDENTITIES), for QR sharing.
  p.Identities? identities;
  /// Node Wi-Fi status (WIFI).
  p.WifiStatus? wifi;
  /// Last Wi-Fi scan results (SCAN_WIFI).
  final List<p.WifiAp> wifiAps = [];
  final List<p.WifiAp> _wifiApsPending = [];
  bool wifiScanning = false;
  String? wifiScanError;
  Completer<List<p.WifiAp>>? _wifiScanWait;
  /// User-defined frequency & radio settings presets (stored locally on phone).
  final List<rt.McCustomPreset> customMcPresets = [];
  final List<rt.MtCustomPreset> customMtPresets = [];
  /// Node battery voltage calibration (permille, 1000 = 1.000x), raw mV, and OLED display mode (0 icon, 1 percent).
  int batteryCalPermille = 1000;
  int batteryRawMv = 0;
  int batteryDisplayMode = 1;
  Completer<p.BatteryCalResponse>? _batCalWait;
  /// Contacts imported from QR codes / links, per network.
  final List<sl.SharedContact> contacts = [];
  /// Last trace per destination.
  final Map<p.NodeId, p.TraceResponse> traces = {};
  /// Repeater settings and counters (REPEAT), null until asked / loading.
  p.RepeatResponse? repeat;
  /// Radio settings of both networks (RADIO), null until loaded.
  p.RadioConfig? radio;
  /// GET_RADIO / SET_RADIO waiting for RADIO or ERROR.
  Completer<p.Response>? _radioWait;
  /// The Meshtastic / MeshCore trace waiting for TRACE_RESULT.
  Completer<p.TraceResultResponse>? _traceWait;
  /// Position sharing settings (POSITION_CFG), null until loaded.
  p.PositionConfig? positionCfg;
  /// GET_POSITION_CFG / SET_POSITION_CFG waiting for POSITION_CFG or ERROR.
  Completer<p.Response>? _posCfgWait;
  bool sharePosition = false;
  Position? myPosition;
  /// The last phone position handed to the node with SET_POSITION
  /// (latitude, longitude, when); null when none since sharing was turned on.
  ({double lat, double lon, DateTime at})? lastSentPosition;
  StreamSubscription<Position>? _posSub;
  Timer? _posTimer;
  bool inForeground = true;
  final FlutterLocalNotificationsPlugin _notifications = FlutterLocalNotificationsPlugin();
  bool _notificationsReady = false;
  final Map<p.NodeId, p.NodeEntry> nodes = {};
  final List<p.Network> networks = [];
  final Map<String, Thread> threads = {};
  final List<ChatMessage> messages = [];
  final List<String> log = [];
  int lastSeq = 0;
  String? lastDeviceId;
  bool _synced = false;
  bool _disposed = false;
  Timer? _poll;
  Timer? _initialUpdateTimer;
  Timer? _updateTimer;
  upd.ReleaseInfo? latestRelease;

  bool get hasAppUpdate => latestRelease != null && upd.compareVersions(upd.appVersion, latestRelease!.tagName) < 0;
  bool get hasFirmwareUpdate =>
      latestRelease != null && (info?.firmware.isNotEmpty ?? false) && upd.compareVersions(info!.firmware, latestRelease!.tagName) < 0;
  bool get hasAnyUpdate => hasAppUpdate || hasFirmwareUpdate;

  List<Thread> get sortedThreads {
    // EveryMesh native is gone: old EveryMesh threads stay stored but hidden.
    final t = threads.values.where((t) => t.proto != p.Proto.everyMesh).toList();
    t.sort((a, b) => (b.last ?? DateTime(2000)).compareTo(a.last ?? DateTime(2000)));
    return t;
  }

  List<p.NodeEntry> get sortedNodes {
    final n = nodes.values.where((n) => n.proto != p.Proto.everyMesh).toList();
    n.sort((a, b) {
      if ((a.rssiDbm == 0) != (b.rssiDbm == 0)) return a.rssiDbm == 0 ? 1 : -1;
      return b.rssiDbm.compareTo(a.rssiDbm);
    });
    return n;
  }

  int get unreadTotal => threads.values.where((t) => t.proto != p.Proto.everyMesh).fold(0, (a, t) => a + t.unread);

  /// Networks heard, without EveryMesh native.
  List<p.Network> get visibleNetworks => networks.where((n) => n.proto != p.Proto.everyMesh).toList();

  List<ChatMessage> messagesOf(String thread) => messages.where((m) => m.thread == thread).toList();

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    lastDeviceId = prefs.getString('device');
    lastSeq = prefs.getInt('lastSeq') ?? 0;
    sharePosition = prefs.getBool('sharePosition') ?? false;
    // Drop profile-photo caches left by older builds (images were removed).
    prefs.remove('myAvatar');
    prefs.remove('avatars');
    _initNotifications();
    if (sharePosition) _startPosition();
    try {
      for (final j in (jsonDecode(prefs.getString('contacts') ?? '[]') as List)) {
        contacts.add(sl.SharedContact.fromJson(j));
      }
    } catch (e) {
      debugPrint('contacts: $e');
    }
    try {
      for (final j in (jsonDecode(prefs.getString('customMcPresets') ?? '[]') as List)) {
        customMcPresets.add(rt.McCustomPreset.fromJson(j as Map<String, dynamic>));
      }
      for (final j in (jsonDecode(prefs.getString('customMtPresets') ?? '[]') as List)) {
        customMtPresets.add(rt.MtCustomPreset.fromJson(j as Map<String, dynamic>));
      }
    } catch (e) {
      debugPrint('presets: $e');
    }
    try {
      for (final j in (jsonDecode(prefs.getString('threads') ?? '[]') as List)) {
        final t = Thread.fromJson(j);
        threads[t.key] = t;
      }
      for (final j in (jsonDecode(prefs.getString('messages') ?? '[]') as List)) {
        messages.add(ChatMessage.fromJson(j));
      }
    } catch (e) {
      debugPrint('load: $e');
    }
    if (_disposed) return;
    notifyListeners();
    _initialUpdateTimer?.cancel();
    _initialUpdateTimer = Timer(const Duration(seconds: 4), () {
      if (!_disposed) checkForUpdates();
    });
    _updateTimer?.cancel();
    _updateTimer = Timer.periodic(const Duration(hours: 6), (_) {
      if (!_disposed) checkForUpdates();
    });
    await link.ready;
    if (_disposed || link.state == LinkState.connected) return;
    final target = (lastDeviceId != null && link.hasSavedDevice(lastDeviceId!))
        ? lastDeviceId
        : link.mostRecentDeviceId();
    if (target != null) {
      debugPrint('auto-reconnect to $target');
      link.connectById(target);
    }
  }

  /// Reload contacts, custom presets, and sharePosition from SharedPreferences
  /// after restoring a backup.
  Future<void> reloadLocalPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    sharePosition = prefs.getBool('sharePosition') ?? sharePosition;
    try {
      final list = jsonDecode(prefs.getString('contacts') ?? '[]') as List;
      contacts
        ..clear()
        ..addAll(list.map((j) => sl.SharedContact.fromJson(j)));
    } catch (_) {}
    try {
      final mc = jsonDecode(prefs.getString('customMcPresets') ?? '[]') as List;
      customMcPresets
        ..clear()
        ..addAll(mc.map((j) => rt.McCustomPreset.fromJson(j as Map<String, dynamic>)));
      final mt = jsonDecode(prefs.getString('customMtPresets') ?? '[]') as List;
      customMtPresets
        ..clear()
        ..addAll(mt.map((j) => rt.MtCustomPreset.fromJson(j as Map<String, dynamic>)));
    } catch (_) {}
    notifyListeners();
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('threads', jsonEncode(threads.values.map((t) => t.toJson()).toList()));
    final keep = messages.length > 500 ? messages.sublist(messages.length - 500) : messages;
    await prefs.setString('messages', jsonEncode(keep.map((m) => m.toJson()).toList()));
    await prefs.setInt('lastSeq', lastSeq);
    if (link.deviceId != null) await prefs.setString('device', link.deviceId!);
  }

  void _onLinkChanged() {
    if (link.state == LinkState.connected && !_synced) {
      _synced = true;
      _rememberDevice();
      _initialSync();
    } else if (link.state != LinkState.connected) {
      _synced = false;
      _poll?.cancel();
    }
    notifyListeners();
  }

  Future<void> _rememberDevice() async {
    final id = link.deviceId;
    if (id == null) return;
    lastDeviceId = id;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('device', id);
  }

  Future<void> _initNotifications() async {
    try {
      const android = AndroidInitializationSettings('@mipmap/ic_launcher');
      await _notifications.initialize(const InitializationSettings(android: android));
      await _notifications.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.requestNotificationsPermission();
      _notificationsReady = true;
    } catch (e) {
      debugPrint('notifications: $e');
    }
  }

  Future<void> _notify(Thread t, ChatMessage m) async {
    if (!_notificationsReady || inForeground) return;
    try {
      final details = NotificationDetails(android: AndroidNotificationDetails('messages', l10n.notifChannelName, channelDescription: l10n.notifChannelDesc, importance: Importance.high, priority: Priority.high));
      await _notifications.show(m.seq ?? DateTime.now().millisecondsSinceEpoch & 0x7FFFFFFF, '${t.title} · ${t.proto.label}', t.channel != null ? '${m.fromName}: ${m.text}' : m.text, details);
    } catch (e) {
      debugPrint('notify: $e');
    }
  }

  /// Check GitHub Releases in the background and show a system notification
  /// once per new release tag when a newer app or firmware version is available.
  Future<void> checkForUpdates({bool forceNotify = false}) async {
    try {
      final rel = await upd.fetchLatestRelease();
      latestRelease = rel;
      notifyListeners();
      if (!hasAnyUpdate) return;
      final prefs = await SharedPreferences.getInstance();
      final lastTag = prefs.getString('lastNotifiedReleaseTag') ?? '';
      if (!forceNotify && lastTag == rel.tagName) return;
      await prefs.setString('lastNotifiedReleaseTag', rel.tagName);
      if (!_notificationsReady) return;
      final details = NotificationDetails(
        android: AndroidNotificationDetails(
          'updates',
          l10n.notifUpdateChannel,
          importance: Importance.defaultImportance,
          priority: Priority.defaultPriority,
        ),
      );
      await _notifications.show(
        900001,
        l10n.notifUpdateTitle(rel.tagName),
        l10n.notifUpdateBody,
        details,
      );
    } catch (e) {
      debugPrint('update check: $e');
    }
  }

  // ----- position sharing -----

  Future<void> setSharePosition(bool on) async {
    sharePosition = on;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('sharePosition', on);
    if (on) {
      await _startPosition();
    } else {
      _posSub?.cancel();
      _posTimer?.cancel();
      myPosition = null;
      lastSentPosition = null;
      try {
        await link.send(p.SetPosition(0, 0));
      } catch (_) {}
    }
    notifyListeners();
  }

  Future<void> _startPosition() async {
    try {
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
        log.add(l10n.logPositionDenied);
        sharePosition = false;
        notifyListeners();
        return;
      }
      _posSub?.cancel();
      _posSub = Geolocator.getPositionStream(locationSettings: const LocationSettings(accuracy: LocationAccuracy.medium, distanceFilter: 25)).listen((pos) {
        myPosition = pos;
        notifyListeners();
      });
      _posTimer?.cancel();
      _posTimer = Timer.periodic(const Duration(minutes: 5), (_) => _pushPosition());
      Future.delayed(const Duration(seconds: 5), _pushPosition);
    } catch (e) {
      log.add(l10n.logFailed('position', '$e'));
      notifyListeners();
    }
  }

  Future<void> _pushPosition() async {
    final pos = myPosition;
    if (pos == null || link.state != LinkState.connected) return;
    try {
      await link.send(p.SetPosition((pos.latitude * 1e7).round(), (pos.longitude * 1e7).round()));
      lastSentPosition = (lat: pos.latitude, lon: pos.longitude, at: DateTime.now());
      notifyListeners();
    } catch (_) {}
  }

  /// Send GET_POSITION_CFG / SET_POSITION_CFG and wait for the node's
  /// POSITION_CFG or ERROR. Throws on a link failure or a timeout.
  Future<p.Response> _posCfgCall(p.Request req) async {
    final prev = _posCfgWait;
    if (prev != null && !prev.isCompleted) prev.completeError(StateError('superseded'));
    final wait = Completer<p.Response>();
    _posCfgWait = wait;
    try {
      await link.send(req);
      return await wait.future.timeout(const Duration(seconds: 10));
    } finally {
      if (identical(_posCfgWait, wait)) _posCfgWait = null;
    }
  }

  /// Load the position sharing settings (GET_POSITION_CFG). Returns
  /// [p.PositionConfigResponse] or [p.ErrorResponse].
  Future<p.Response> loadPositionCfg() => _posCfgCall(p.GetPositionConfig());

  /// Save the position sharing settings (SET_POSITION_CFG). Returns the
  /// node's POSITION_CFG, or ERROR when it rejected the values. When the
  /// phone position is shared, it is handed to the node right away so a
  /// newly enabled broadcast has something to send.
  Future<p.Response> savePositionCfg(p.PositionConfig c) async {
    final r = await _posCfgCall(p.SetPositionConfig(c));
    if (r is p.PositionConfigResponse) {
      log.add(l10n.positionSavedLog);
      if (sharePosition) unawaited(_pushPosition());
    }
    notifyListeners();
    return r;
  }

  Future<void> trace(p.NodeId to) async {
    try {
      traces.remove(to);
      await link.send(p.Trace(to));
      log.add(l10n.logTraceStarted(to.short));
      notifyListeners();
    } catch (e) {
      log.add(l10n.logFailed('trace', '$e'));
      notifyListeners();
    }
  }

  // ----- repeater settings + Meshtastic / MeshCore trace -----

  /// Ask for the repeater settings; [repeat] is cleared until REPEAT comes.
  Future<void> requestRepeat() async {
    repeat = null;
    notifyListeners();
    try {
      await link.send(p.GetRepeat());
    } catch (e) {
      log.add(l10n.logFailed('repeat', '$e'));
      notifyListeners();
    }
  }

  /// Send GET_RADIO / SET_RADIO and wait for the node's RADIO or ERROR.
  /// Throws on a link failure or a timeout.
  Future<p.Response> _radioCall(p.Request req) async {
    final prev = _radioWait;
    if (prev != null && !prev.isCompleted) prev.completeError(StateError('superseded'));
    final wait = Completer<p.Response>();
    _radioWait = wait;
    try {
      await link.send(req);
      return await wait.future.timeout(const Duration(seconds: 10));
    } finally {
      if (identical(_radioWait, wait)) _radioWait = null;
    }
  }

  /// Load the radio settings of both networks (GET_RADIO). Returns the
  /// node's RADIO ([p.RadioResponse]) or ERROR ([p.ErrorResponse]).
  Future<p.Response> loadRadio() => _radioCall(p.GetRadio());

  /// Save the whole radio config (SET_RADIO). Returns RADIO with the
  /// effective values, or ERROR when the node rejected the settings.
  Future<p.Response> saveRadio(p.RadioConfig c) async {
    final r = await _radioCall(p.SetRadio(c));
    if (r is p.RadioResponse) log.add(l10n.radioSavedLog);
    notifyListeners();
    return r;
  }

  /// Save the repeater settings on the node, then refresh the counters.
  Future<void> saveRepeat(p.RepeatConfig c) async {
    await link.send(p.SetRepeat(c));
    log.add(l10n.repeatSaved);
    try {
      await link.send(p.GetRepeat());
    } catch (_) {}
    notifyListeners();
  }

  /// Send a Meshtastic TRACE or a MeshCore TRACE_PATH and wait for
  /// TRACE_RESULT. Null when nothing came back within [timeout].
  Future<p.TraceResultResponse?> runTrace(p.Request req, p.NodeId target, {Duration timeout = const Duration(seconds: 30)}) async {
    final wait = Completer<p.TraceResultResponse>();
    _traceWait = wait;
    final sw = Stopwatch()..start();
    try {
      await link.send(req);
      log.add(l10n.logTraceStarted(target.short));
      notifyListeners();
      final r = await wait.future.timeout(timeout);
      if (r.reached && r.rttMs == 0) {
        // Older firmware may leave rtt empty: use our own clock.
        return p.TraceResultResponse(proto: r.proto, target: r.target, reached: true, rttMs: sw.elapsedMilliseconds, towards: r.towards, back: r.back);
      }
      return r;
    } on TimeoutException {
      log.add(l10n.logTraceNoAnswer(target.short));
      notifyListeners();
      return null;
    } catch (e) {
      log.add(l10n.logFailed('trace', '$e'));
      notifyListeners();
      return null;
    } finally {
      if (identical(_traceWait, wait)) _traceWait = null;
    }
  }

  /// Abandon the trace being waited for (the dialog was cancelled).
  void cancelTrace() {
    _traceWait = null;
  }

  /// Repeater hashes (flood order) of the last message heard from the
  /// MeshCore node [target], or empty when it came direct / is unknown.
  List<int> lastViaOf(p.NodeId target) {
    if (target.proto != p.Proto.meshCore || target.bytes.isEmpty) return const [];
    for (final m in messages.reversed) {
      final f = m.from;
      if (m.mine || f == null || f.proto != p.Proto.meshCore || f.bytes.isEmpty) continue;
      final n = f.bytes.length < target.bytes.length ? f.bytes.length : target.bytes.length;
      var same = true;
      for (var i = 0; i < n; i++) {
        if (f.bytes[i] != target.bytes[i]) {
          same = false;
          break;
        }
      }
      if (same) return tp.viaHashes(m.via);
    }
    return const [];
  }

  /// Out-and-back MeshCore trace path to [target] (see `meshCoreRoundTrip`).
  List<int> suggestedTracePath(p.NodeId target) => tp.meshCoreRoundTrip(lastViaOf(target), target.bytes.isEmpty ? 0 : target.bytes[0]);

  /// Display name of a trace hop: a known node, or its id / hash.
  String hopName(p.NodeId id) {
    final known = nodes[id];
    if (known != null && known.name.isNotEmpty) return known.name;
    if (id.proto == p.Proto.meshCore && id.bytes.length == 1) {
      final matches = nodes.values.where((n) => n.proto == p.Proto.meshCore && n.id.bytes.isNotEmpty && n.id.bytes[0] == id.bytes[0] && n.name.isNotEmpty).toList();
      final hex = id.bytes[0].toRadixString(16).padLeft(2, '0');
      return matches.length == 1 ? '${matches.first.name} ($hex)' : hex;
    }
    for (final c in contacts) {
      if (c.nodeId == id && c.name.isNotEmpty) return c.name;
    }
    return id.short;
  }

  Future<void> _initialSync() async {
    try {
      await link.send(p.SetTime(DateTime.now().millisecondsSinceEpoch ~/ 1000));
      await link.send(p.GetInfo());
      await link.send(p.GetSettings());
      await link.send(p.GetStatus());
      await link.send(p.GetNodes());
      await link.send(p.GetNetworks());
      await link.send(p.GetMessages(lastSeq));
      await _pushPeerKeys();
      await _save();
    } catch (e) {
      debugPrint('sync: $e');
    }
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(seconds: 10), (_) => refresh());
  }

  Future<void> refresh() async {
    if (link.state != LinkState.connected) return;
    try {
      await link.send(p.GetStatus());
      await link.send(p.GetNodes());
      await link.send(p.GetNetworks());
    } catch (_) {}
  }

  final Map<p.NodeId, p.NodeEntry> _nodesPending = {};
  final List<p.Network> _netsPending = [];

  void _onResponse(p.Response r) {
    switch (r) {
      case p.InfoResponse(:final info):
        this.info = info;
        unawaited(link.updateCurrentNodeName(info.name));
      case p.SettingsResponse(:final settings):
        this.settings = settings;
      case p.IdentitiesResponse(:final identities):
        this.identities = identities;
      case p.WifiResponse(:final wifi):
        this.wifi = wifi;
      case p.WifiApResponse(:final ap):
        _wifiApsPending.add(ap);
      case p.BatteryCalResponse():
        batteryCalPermille = r.permille;
        batteryRawMv = r.rawMv;
        batteryDisplayMode = r.displayMode;
        final w = _batCalWait;
        if (w != null && !w.isCompleted) w.complete(r);
      case p.IgnoredResponse():
        break;
      case p.TraceResponse():
        traces[r.to] = r;
        log.add(r.reached ? l10n.logTraceResult(r.to.short, r.hops.isEmpty ? l10n.logTraceDirect : r.hops.map((h) => h.short).join(' > '), '${r.rttMs}') : l10n.logTraceNoAnswer(r.to.short));
      case p.StatusResponse(:final status):
        this.status = status;
      case p.NodeResponse(:final node):
        _nodesPending[node.id] = node;
      case p.NetworkResponse(:final network):
        _netsPending.add(network);
      case p.EndResponse(:final kind):
        if (kind == p.Req.getNodes) {
          nodes
            ..clear()
            ..addAll(_nodesPending);
          _nodesPending.clear();
        } else if (kind == p.Req.getNetworks) {
          networks
            ..clear()
            ..addAll(_netsPending);
          _netsPending.clear();
        } else if (kind == p.Req.scanWifi) {
          wifiAps
            ..clear()
            ..addAll(_wifiApsPending);
          _wifiApsPending.clear();
          wifiScanning = false;
          wifiScanError = null;
          final w = _wifiScanWait;
          if (w != null && !w.isCompleted) w.complete(List.of(wifiAps));
        }
      case p.MessageResponse(:final message):
        _onMessage(message);
      case p.SendResult(:final handle, :final accepted, :final reason):
        final m = messages.lastWhere((m) => m.mine && m.handle == null && m.delivery == p.Delivery.queued, orElse: () => ChatMessage(thread: '', text: '', mine: true, at: DateTime.now()));
        if (m.thread.isNotEmpty) {
          m.handle = handle;
          if (!accepted) {
            m.delivery = p.Delivery.failed;
            m.reason = reason;
          } else if (threads[m.thread]?.target?.isBroadcast ?? false) {
            // Broadcasts have no acknowledgement: accepted = on the air.
            m.delivery = p.Delivery.sent;
          }
        }
        _save();
      case p.DeliveryUpdate(:final handle, :final state, :final reason):
        for (final m in messages.where((m) => m.mine && m.handle == handle)) {
          m.delivery = state;
          m.reason = reason;
        }
        _save();
      case p.EventResponse(:final event):
        log.add('${DateTime.now().toIso8601String().substring(11, 19)} ${_eventText(event)}');
        if (log.length > 200) log.removeAt(0);
        if (event is p.ModeChanged && status != null) {
          refresh();
        }
      case p.ErrorResponse(:final code, :final text):
        log.add(l10n.logNodeError(errorText(l10n, code), text));
        // An ERROR answers whichever settings/scan call is waiting.
        final sw = _wifiScanWait;
        final pw = _posCfgWait;
        final w = _radioWait;
        if (sw != null && !sw.isCompleted) {
          wifiScanning = false;
          wifiScanError = text.isEmpty ? errorText(l10n, code) : text;
          _wifiApsPending.clear();
          sw.completeError(wifiScanError!);
        } else if (pw != null && !pw.isCompleted) {
          pw.complete(r);
        } else if (w != null && !w.isCompleted) {
          w.complete(r);
        }
      case p.PositionConfigResponse(:final config):
        positionCfg = config;
        final w = _posCfgWait;
        if (w != null && !w.isCompleted) w.complete(r);
      case p.RadioResponse(:final config):
        radio = config;
        final w = _radioWait;
        if (w != null && !w.isCompleted) w.complete(r);
      case p.RepeatResponse():
        repeat = r;
      case p.TraceResultResponse():
        final w = _traceWait;
        if (w != null && !w.isCompleted) w.complete(r);
        if (!r.reached) log.add(l10n.logTraceNoAnswer(r.target.short));
      case p.Pong():
        break;
    }
    notifyListeners();
  }

  String _eventText(p.Event e) => switch (e) {
        p.NeighborUp(:final id) => l10n.evNeighborUp(id.short),
        p.NeighborDown(:final id) => l10n.evNeighborDown(id.short),
        p.SessionEstablished(:final id) => l10n.evSession(id.short),
        p.RouteFound(:final dst, :final hops) => l10n.evRouteFound(dst.short, l10n.hopsCount(hops)),
        p.RouteLost(:final id) => l10n.evRouteLost(id.short),
        p.ModeChanged(:final mode) => l10n.evMode(mode.localized(l10n)),
      };

  /// Thread key for an incoming message: channel threads per network, direct
  /// threads per sender.
  String threadKeyFor(p.Proto proto, p.NodeId? from, String channel) {
    if (channel.isNotEmpty && channel != 'direct') return '${proto.name}/#$channel';
    return from?.canonical ?? '${proto.name}/#$channel';
  }

  void _onMessage(p.Message m) {
    if (m.seq <= lastSeq && messages.any((x) => x.seq == m.seq && x.text == m.text)) return;
    lastSeq = m.seq > lastSeq ? m.seq : lastSeq;
    final key = threadKeyFor(m.from.proto, m.from, m.channel);
    final t = threads.putIfAbsent(key, () {
      final isChannel = key.contains('/#');
      return Thread(key: key, title: isChannel ? '#${m.channel}' : (m.fromName.isNotEmpty ? m.fromName : m.from.short), proto: m.from.proto, target: isChannel ? p.NodeId.broadcast(m.from.proto) : m.from, channel: isChannel ? m.channel : null);
    });
    final at = DateTime.now().subtract(Duration(seconds: m.ageS));
    final cm = ChatMessage(thread: key, text: m.text, mine: false, at: at, from: m.from, fromName: m.fromName, security: m.security, rssiDbm: m.rssiDbm, hops: m.hops, seq: m.seq, via: m.via);
    messages.add(cm);
    t.unread += 1;
    if (m.ageS < 120) _notify(t, cm);
    t.last = at;
    t.preview = (t.channel != null ? '${m.fromName}: ' : '') + m.text;
    t.security = m.security;
    _save();
  }

  Thread threadForNode(p.NodeEntry n) {
    final key = n.id.canonical;
    return threads.putIfAbsent(key, () => Thread(key: key, title: n.name, proto: n.proto, target: n.id));
  }

  Thread channelThread(p.Proto proto, String channel) {
    final key = '${proto.name}/#$channel';
    return threads.putIfAbsent(key, () => Thread(key: key, title: '#$channel', proto: proto, target: p.NodeId.broadcast(proto), channel: channel));
  }

  Future<void> sendText(Thread t, String text) async {
    final target = t.target ?? p.NodeId.broadcast(t.proto);
    final m = ChatMessage(thread: t.key, text: text, mine: true, at: DateTime.now(), security: target.proto == p.Proto.everyMesh ? (target.isBroadcast ? p.Security.group : p.Security.e2e) : (!target.isBroadcast && target.proto == p.Proto.meshCore ? p.Security.direct : p.Security.channel));
    messages.add(m);
    t.last = m.at;
    t.preview = l10n.previewYou(text);
    notifyListeners();
    try {
      await link.send(p.SendText(target, text, reliability: target.isBroadcast ? 0 : 1));
    } catch (e) {
      m.delivery = p.Delivery.failed;
      log.add(l10n.logSendFailed('$e'));
      notifyListeners();
    }
    _save();
  }

  void markRead(Thread t) {
    if (t.unread != 0) {
      t.unread = 0;
      notifyListeners();
      _save();
    }
  }

  Future<void> setMode(p.Mode m) async {
    try {
      await link.send(p.SetMode(m));
    } catch (e) {
      log.add(l10n.logFailed('mode', '$e'));
      notifyListeners();
    }
  }

  Future<void> setName(String name) async {
    try {
      await link.send(p.SetName(name));
      await Future.delayed(const Duration(milliseconds: 300));
      await link.send(p.GetInfo());
    } catch (e) {
      log.add(l10n.logFailed('name', '$e'));
      notifyListeners();
    }
  }

  /// Save settings on the node; it reboots to apply them and the link
  /// reconnects by itself.
  Future<void> saveSettings(p.Settings s) async {
    try {
      await link.send(p.SetSettings(s));
      settings = s;
      log.add(l10n.logSettingsSaved);
      notifyListeners();
    } catch (e) {
      log.add(l10n.logFailed('settings', '$e'));
      notifyListeners();
    }
  }

  // ----- identities, contacts, Wi-Fi (companion extensions) -----

  Future<void> requestIdentities() async {
    try {
      await link.send(p.GetIdentities());
    } catch (e) {
      log.add(l10n.logFailed('identities', '$e'));
      notifyListeners();
    }
  }

  Future<void> requestWifi() async {
    try {
      await link.send(p.GetWifi());
    } catch (e) {
      log.add(l10n.logFailed('wifi', '$e'));
      notifyListeners();
    }
  }

  /// Save Wi-Fi credentials on the node; empty [ssid] turns Wi-Fi off.
  Future<void> setWifi(String ssid, String password) async {
    await link.send(p.SetWifi(ssid, password));
    log.add(ssid.isEmpty ? l10n.logWifiOff : l10n.logWifiConnecting(ssid));
    notifyListeners();
  }

  /// Scan nearby 2.4 GHz Wi-Fi networks on the node.
  Future<List<p.WifiAp>> scanWifi() async {
    _wifiApsPending.clear();
    wifiScanning = true;
    wifiScanError = null;
    final c = Completer<List<p.WifiAp>>();
    _wifiScanWait = c;
    notifyListeners();
    try {
      await link.send(p.ScanWifi());
      return await c.future.timeout(const Duration(seconds: 12));
    } catch (e) {
      wifiScanning = false;
      wifiScanError = '$e';
      notifyListeners();
      rethrow;
    } finally {
      if (identical(_wifiScanWait, c)) _wifiScanWait = null;
    }
  }

  /// Load battery calibration factor and raw mV from the node.
  Future<p.BatteryCalResponse> loadBatteryCal() async {
    final c = Completer<p.BatteryCalResponse>();
    _batCalWait = c;
    try {
      await link.send(p.GetBatteryCal());
      return await c.future.timeout(const Duration(seconds: 6));
    } finally {
      if (identical(_batCalWait, c)) _batCalWait = null;
    }
  }

  /// Set and persist battery calibration factor (700..=1300 permille) and OLED display mode (0 icon, 1 percent).
  Future<p.BatteryCalResponse> setBatteryCal(int permille, {int displayMode = 1}) async {
    final c = Completer<p.BatteryCalResponse>();
    _batCalWait = c;
    try {
      await link.send(p.SetBatteryCal(permille, displayMode: displayMode));
      final res = await c.future.timeout(const Duration(seconds: 6));
      await refresh();
      return res;
    } finally {
      if (identical(_batCalWait, c)) _batCalWait = null;
    }
  }

  // ----- custom radio presets (phone-local) -----

  Future<void> saveCustomMcPreset(rt.McCustomPreset preset) async {
    final i = customMcPresets.indexWhere((x) => x.id == preset.id);
    if (i >= 0) {
      customMcPresets[i] = preset;
    } else {
      customMcPresets.add(preset);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('customMcPresets', jsonEncode(customMcPresets.map((x) => x.toJson()).toList()));
    notifyListeners();
  }

  Future<void> deleteCustomMcPreset(String id) async {
    customMcPresets.removeWhere((x) => x.id == id);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('customMcPresets', jsonEncode(customMcPresets.map((x) => x.toJson()).toList()));
    notifyListeners();
  }

  Future<void> saveCustomMtPreset(rt.MtCustomPreset preset) async {
    final i = customMtPresets.indexWhere((x) => x.id == preset.id);
    if (i >= 0) {
      customMtPresets[i] = preset;
    } else {
      customMtPresets.add(preset);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('customMtPresets', jsonEncode(customMtPresets.map((x) => x.toJson()).toList()));
    notifyListeners();
  }

  Future<void> deleteCustomMtPreset(String id) async {
    customMtPresets.removeWhere((x) => x.id == id);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('customMtPresets', jsonEncode(customMtPresets.map((x) => x.toJson()).toList()));
    notifyListeners();
  }

  /// Export all user-defined MeshCore & Meshtastic presets as a shareable JSON pack.
  String exportPresetPackJson() => rt.encodePresetPack(customMcPresets, customMtPresets);

  /// Parse and merge a JSON preset pack (cities / frequency lists) with deduplication.
  Future<({int mcAdded, int mtAdded})> importPresetPackJson(String raw) async {
    final parsed = rt.parsePresetPack(raw);
    var mcAdded = 0;
    var mtAdded = 0;
    for (final p in parsed.mc) {
      final idx = customMcPresets.indexWhere((x) => x.id == p.id || (x.title == p.title && x.freqKhz == p.freqKhz));
      if (idx >= 0) {
        customMcPresets[idx] = p;
      } else {
        customMcPresets.add(p);
        mcAdded++;
      }
    }
    for (final p in parsed.mt) {
      final idx = customMtPresets.indexWhere((x) => x.id == p.id || (x.title == p.title && x.region == p.region));
      if (idx >= 0) {
        customMtPresets[idx] = p;
      } else {
        customMtPresets.add(p);
        mtAdded++;
      }
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('customMcPresets', jsonEncode(customMcPresets.map((x) => x.toJson()).toList()));
    await prefs.setString('customMtPresets', jsonEncode(customMtPresets.map((x) => x.toJson()).toList()));
    notifyListeners();
    return (mcAdded: mcAdded, mtAdded: mtAdded);
  }

  /// Download a JSON preset pack from an HTTP(S) URL and merge it into local presets.
  Future<({int mcAdded, int mtAdded})> importPresetPackFromUrl(String rawUrl) async {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null || !(uri.isScheme('http') || uri.isScheme('https'))) {
      throw const FormatException('Invalid HTTP(S) URL');
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await client.getUrl(uri);
      req.headers.set(HttpHeaders.userAgentHeader, 'EveryMesh/${upd.appVersion}');
      final resp = await req.close().timeout(const Duration(seconds: 20));
      if (resp.statusCode != 200) {
        throw HttpException('HTTP ${resp.statusCode}');
      }
      final body = await resp.transform(utf8.decoder).join();
      return await importPresetPackJson(body);
    } finally {
      client.close(force: true);
    }
  }

  List<sl.SharedContact> contactsOf(p.Proto proto) => contacts.where((c) => c.proto == proto).toList();

  /// Add or update (same address) a contact. Returns true if it was new.
  Future<bool> saveContact(sl.SharedContact c) async {
    final i = contacts.indexWhere((x) => x.nodeId == c.nodeId);
    if (i >= 0) {
      contacts[i] = c;
    } else {
      contacts.add(c);
    }
    await _saveContacts();
    await _pushPeerKeys([c]);
    return i < 0;
  }

  /// Give the node the MeshCore keys of our contacts: it needs the sender's
  /// key to decrypt (and ACK) a direct message.
  Future<void> _pushPeerKeys([Iterable<sl.SharedContact>? only]) async {
    for (final c in (only ?? contacts)) {
      if (c.proto == p.Proto.meshCore && c.key.length == 32) {
        try {
          await link.send(p.AddPeer(c.key));
        } catch (e) {
          debugPrint('addPeer: $e');
        }
      }
    }
  }

  Future<void> deleteContact(sl.SharedContact c) async {
    contacts.removeWhere((x) => x.nodeId == c.nodeId);
    await _saveContacts();
  }

  Future<void> _saveContacts() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('contacts', jsonEncode(contacts.map((c) => c.toJson()).toList()));
    notifyListeners();
  }

  /// DM thread with a saved contact (same key as threads from received DMs).
  Thread threadForContact(sl.SharedContact c) {
    final id = c.nodeId;
    final title = c.name.isNotEmpty ? c.name : c.displayId;
    return threads.putIfAbsent(id.canonical, () => Thread(key: id.canonical, title: title, proto: id.proto, target: id));
  }

  Future<void> announce() async {
    try {
      await link.send(p.Announce());
    } catch (_) {}
  }

  Future<void> forgetDevice() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('device');
    lastDeviceId = null;
    info = null;
    status = null;
    settings = null;
    identities = null;
    wifi = null;
    await link.disconnect();
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _sub?.cancel();
    _poll?.cancel();
    _initialUpdateTimer?.cancel();
    _updateTimer?.cancel();
    _posSub?.cancel();
    _posTimer?.cancel();
    link.removeListener(_onLinkChanged);
    super.dispose();
  }
}
