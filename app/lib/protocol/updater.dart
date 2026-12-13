/// Network update client for the Android app (GitHub Releases APK) and
/// ESP32 node firmware (GitHub Releases .bin -> node HTTP POST /api/ota).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// Current companion app version (kept in sync with pubspec.yaml).
const String appVersion = '0.2.3.1';
const String githubOwnerRepo = 'ivanik7/EveryMesh';
const String latestReleaseApiUrl = 'https://api.github.com/repos/$githubOwnerRepo/releases/latest';
const String releasesPageUrl = 'https://github.com/$githubOwnerRepo/releases';

const _channel = MethodChannel('org.everymesh.everymesh/updater');

class ReleaseAsset {
  const ReleaseAsset({required this.name, required this.downloadUrl, required this.size});
  final String name;
  final String downloadUrl;
  final int size;
}

class ReleaseInfo {
  const ReleaseInfo({required this.tagName, required this.htmlUrl, required this.body, required this.assets});
  final String tagName;
  final String htmlUrl;
  final String body;
  final List<ReleaseAsset> assets;

  /// Android APK asset, if published in this release.
  ReleaseAsset? get apkAsset => assets.where((a) => a.name.toLowerCase().endsWith('.apk')).firstOrNull;

  /// ESP32 OTA app images (`*-app-0x10000.bin`).
  List<ReleaseAsset> get espOtaAssets => assets.where((a) => a.name.endsWith('-app-0x10000.bin')).toList();

  /// Default ESP32-S3 Heltec V3 OTA image, falling back to first ESP OTA image.
  ReleaseAsset? get defaultEspOtaAsset {
    final list = espOtaAssets;
    if (list.isEmpty) return null;
    return list.where((a) => a.name.contains('heltec-v3')).firstOrNull ?? list.first;
  }
  /// Match the OTA image for [board] (from `/api/status`), falling back to [defaultEspOtaAsset].
  ReleaseAsset? matchEspOtaAsset(String board) {
    final b = board.trim().toLowerCase();
    if (b.isNotEmpty) {
      for (final a in espOtaAssets) {
        if (a.name.toLowerCase().contains(b)) return a;
      }
    }
    return defaultEspOtaAsset;
  }
}

class NodeOtaStatus {
  const NodeOtaStatus({required this.firmware, required this.otaSupported, this.board = ''});
  final String firmware;
  final bool otaSupported;
  final String board;
}

class OtaUploadResult {
  const OtaUploadResult({required this.slot, required this.bytes});
  final String slot;
  final int bytes;
}

/// Compare two semver strings (leading `v` ignored).
/// Returns `< 0` if [a] < [b], `0` if equal, `> 0` if [a] > [b].
int compareVersions(String a, String b) {
  List<int> parse(String s) {
    final clean = s.trim().replaceFirst(RegExp(r'^[vV]'), '').split(RegExp(r'[-+]')).first;
    return clean.split(RegExp(r'[._]')).map((p) => int.tryParse(p) ?? 0).toList();
  }

  final pa = parse(a);
  final pb = parse(b);
  final len = pa.length > pb.length ? pa.length : pb.length;
  for (var i = 0; i < len; i++) {
    final va = i < pa.length ? pa[i] : 0;
    final vb = i < pb.length ? pb[i] : 0;
    if (va != vb) return va.compareTo(vb);
  }
  return 0;
}

/// Fetch the latest GitHub release metadata.
Future<ReleaseInfo> fetchLatestRelease() async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final req = await client.getUrl(Uri.parse(latestReleaseApiUrl));
    req.headers.set(HttpHeaders.userAgentHeader, 'EveryMesh/$appVersion');
    req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
    final resp = await req.close().timeout(const Duration(seconds: 20));
    final body = await resp.transform(utf8.decoder).join();
    if (resp.statusCode != 200) {
      throw HttpException('GitHub API HTTP ${resp.statusCode}');
    }
    final j = jsonDecode(body) as Map<String, dynamic>;
    final rawAssets = (j['assets'] as List? ?? const []);
    final assets = <ReleaseAsset>[
      for (final a in rawAssets)
        if (a is Map<String, dynamic> && a['name'] is String && a['browser_download_url'] is String)
          ReleaseAsset(
            name: a['name'] as String,
            downloadUrl: a['browser_download_url'] as String,
            size: (a['size'] as num?)?.toInt() ?? 0,
          ),
    ];
    return ReleaseInfo(
      tagName: j['tag_name'] as String? ?? '',
      htmlUrl: j['html_url'] as String? ?? releasesPageUrl,
      body: j['body'] as String? ?? '',
      assets: assets,
    );
  } finally {
    client.close();
  }
}

/// Download [url] into bytes, verifying [expectedSize] when known and retrying
/// transient drops once so ISP hiccups don't leave truncated APK/firmware files.
Future<Uint8List> downloadBytes(String url, {int expectedSize = 0, void Function(double? progress)? onProgress}) async {
  Object? lastErr;
  for (var attempt = 0; attempt < 2; attempt++) {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      final req = await client.getUrl(Uri.parse(url));
      req.headers.set(HttpHeaders.userAgentHeader, 'EveryMesh/$appVersion');
      final resp = await req.close().timeout(const Duration(seconds: 30));
      if (resp.statusCode != 200) {
        throw HttpException('HTTP ${resp.statusCode}');
      }
      final total = resp.contentLength > 0 ? resp.contentLength : expectedSize;
      final builder = BytesBuilder(copy: false);
      var received = 0;
      await for (final chunk in resp.timeout(const Duration(seconds: 30))) {
        builder.add(chunk);
        received += chunk.length;
        if (onProgress != null) {
          onProgress(total > 0 ? (received / total).clamp(0.0, 1.0) : null);
        }
      }
      final bytes = builder.takeBytes();
      if (total > 0 && bytes.length != total) {
        throw HttpException('Incomplete download (${bytes.length}/$total bytes)');
      }
      return bytes;
    } catch (e) {
      lastErr = e;
      if (attempt == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 800));
        continue;
      }
      rethrow;
    } finally {
      client.close(force: true);
    }
  }
  throw lastErr ?? const HttpException('Download failed');
}

/// Download an APK to the app cache directory and trigger the Android installer.
Future<void> downloadAndInstallApk(ReleaseAsset apk, {void Function(double? progress)? onProgress}) async {
  final bytes = await downloadBytes(apk.downloadUrl, expectedSize: apk.size, onProgress: onProgress);
  final dir = await getTemporaryDirectory();
  final file = File('${dir.path}/everymesh-update.apk');
  await file.writeAsBytes(bytes, flush: true);
  await _channel.invokeMethod<bool>('installApk', {'path': file.path});
}

/// Query `GET http://<node-ip>/api/status` to verify reachability and OTA support.
Future<NodeOtaStatus> checkNodeOtaStatus(String apiBase) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
  try {
    final req = await client.getUrl(Uri.parse('${apiBase}api/status'));
    final resp = await req.close().timeout(const Duration(seconds: 8));
    final body = await resp.transform(utf8.decoder).join();
    if (resp.statusCode != 200) {
      throw HttpException('Node HTTP ${resp.statusCode}');
    }
    final j = jsonDecode(body) as Map<String, dynamic>;
    return NodeOtaStatus(
      firmware: j['firmware'] as String? ?? '',
      otaSupported: j['ota'] == true,
      board: j['board'] as String? ?? '',
    );
  } finally {
    client.close();
  }
}

/// Upload an ESP32 `.bin` image to the node via `POST http://<node-ip>/api/ota`.
Future<OtaUploadResult> uploadFirmwareOta(String apiBase, Uint8List image, {void Function(double progress)? onProgress}) async {
  if (image.isEmpty || image[0] != 0xE9) {
    throw const FormatException('Not a valid ESP32 firmware image (expected 0xE9 header)');
  }
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
  try {
    final req = await client.postUrl(Uri.parse('${apiBase}api/ota'));
    req.persistentConnection = false;
    req.headers.set(HttpHeaders.connectionHeader, 'close');
    req.headers.set(HttpHeaders.contentTypeHeader, 'application/octet-stream');
    req.contentLength = image.length;
    const chunkSize = 8192;
    var sent = 0;
    while (sent < image.length) {
      final end = (sent + chunkSize).clamp(0, image.length);
      req.add(image.sublist(sent, end));
      await req.flush();
      sent = end;
      onProgress?.call(sent / image.length);
    }
    final resp = await req.close().timeout(const Duration(seconds: 45));
    final body = await resp.transform(utf8.decoder).join().timeout(const Duration(seconds: 15));
    final j = jsonDecode(body) as Map<String, dynamic>;
    if (resp.statusCode != 200 || j['ok'] != true) {
      throw HttpException(j['error'] as String? ?? 'OTA failed (HTTP ${resp.statusCode})');
    }
    return OtaUploadResult(
      slot: j['slot'] as String? ?? 'ota',
      bytes: (j['bytes'] as num?)?.toInt() ?? image.length,
    );
  } finally {
    client.close(force: true);
  }
}
