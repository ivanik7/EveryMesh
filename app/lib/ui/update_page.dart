import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../ble/link.dart';
import '../l10n/l10n.dart';
import '../protocol/updater.dart' as upd;
import '../state/store.dart';
import 'wifi_page.dart';

/// Network updates for both the Android app (GitHub Releases APK) and the
/// connected node's firmware (GitHub Releases .bin -> Wi-Fi HTTP OTA).
class UpdatePage extends StatefulWidget {
  const UpdatePage({super.key});
  @override
  State<UpdatePage> createState() => _UpdatePageState();
}

class _UpdatePageState extends State<UpdatePage> {
  upd.ReleaseInfo? _release;
  upd.ReleaseAsset? _selectedFw;
  upd.NodeOtaStatus? _nodeOta;
  bool _checking = false;
  String? _checkError;
  bool _updatingApp = false;
  bool _updatingFw = false;
  double? _progress;
  String? _stageText;
  String? _actionError;

  /// Resolve the node's HTTP API base URL from live BLE Wi-Fi status,
  /// active Wi-Fi companion host, saved Wi-Fi nodes, or LAN scan results.
  String? _resolveApiBase(Store store) {
    final fromNode = store.wifi?.apiBase;
    if (fromNode != null && fromNode.isNotEmpty) return fromNode;
    final link = store.link;
    if (link.wifiHost != null && link.wifiHost!.isNotEmpty) {
      return 'http://${link.wifiHost}/';
    }
    if (link.savedWifiNodes.isNotEmpty) {
      return 'http://${link.savedWifiNodes.first.host}/';
    }
    if (link.discoveredWifiNodes.isNotEmpty) {
      return 'http://${link.discoveredWifiNodes.first.host}/';
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final store = context.read<Store>();
      if (store.link.state == LinkState.connected) store.requestWifi();
      await store.link.ready;
      if (mounted) _check();
    });
  }

  Future<void> _check() async {
    setState(() {
      _checking = true;
      _checkError = null;
      _actionError = null;
    });
    try {
      final rel = await upd.fetchLatestRelease();
      upd.NodeOtaStatus? nodeOta;
      if (mounted) {
        final store = context.read<Store>();
        var api = _resolveApiBase(store);
        if (api == null && store.link.state == LinkState.connected) {
          // Give GET_WIFI a brief moment to arrive over BLE.
          await Future<void>.delayed(const Duration(milliseconds: 600));
          if (mounted) api = _resolveApiBase(store);
        }
        if (api != null) {
          try {
            nodeOta = await upd.checkNodeOtaStatus(api);
          } catch (_) {
            nodeOta = null;
          }
        }
      }
      if (!mounted) return;
      setState(() {
        _release = rel;
        _selectedFw = rel.matchEspOtaAsset(nodeOta?.board ?? '');
        _nodeOta = nodeOta;
      });
    } catch (e) {
      if (mounted) setState(() => _checkError = '$e');
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _updateApp() async {
    final apk = _release?.apkAsset;
    if (apk == null) return;
    final l = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _updatingApp = true;
      _actionError = null;
      _progress = 0;
      _stageText = l.updateDownloading;
    });
    try {
      await upd.downloadAndInstallApk(apk, onProgress: (p) {
        if (mounted) setState(() => _progress = p);
      });
      if (mounted) {
        messenger.showSnackBar(SnackBar(content: Text(l.updateAppInstallerOpened)));
      }
    } catch (e) {
      if (mounted) {
        setState(() => _actionError = '$e');
        messenger.showSnackBar(SnackBar(content: Text(l.failedWithError('$e'))));
      }
    } finally {
      if (mounted) {
        setState(() {
          _updatingApp = false;
          _progress = null;
          _stageText = null;
        });
      }
    }
  }

  Future<void> _updateFirmware() async {
    final asset = _selectedFw;
    final store = context.read<Store>();
    final api = _resolveApiBase(store);
    if (asset == null || api == null) return;
    final l = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l.updateFwConfirmTitle),
        content: Text(l.updateFwConfirmBody(_release!.tagName, asset.name)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l.cancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(l.updateNow)),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    setState(() {
      _updatingFw = true;
      _actionError = null;
      _progress = 0;
      _stageText = l.updateDownloading;
    });
    store.link.setWifiPollingPaused(true);
    try {
      final bytes = await upd.downloadBytes(asset.downloadUrl, expectedSize: asset.size, onProgress: (p) {
        if (mounted) setState(() => _progress = p == null ? null : p * 0.5);
      });
      if (!mounted) return;
      setState(() {
        _stageText = l.updateUploading;
        _progress = 0.5;
      });
      final res = await upd.uploadFirmwareOta(api, bytes, onProgress: (p) {
        if (mounted) setState(() => _progress = 0.5 + p * 0.5);
      });
      if (mounted) {
        messenger.showSnackBar(SnackBar(content: Text(l.updateFwDone(res.slot))));
        // Node reboots into the new slot and rejoins Wi-Fi (~6-8 s); refresh
        // status automatically so the updated firmware version & board appear.
        Future<void>.delayed(const Duration(seconds: 8), () {
          if (!mounted) return;
          store.refresh();
          _check();
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _actionError = '$e');
        messenger.showSnackBar(SnackBar(content: Text(l.failedWithError('$e'))));
      }
    } finally {
      store.link.setWifiPollingPaused(false);
      if (mounted) {
        setState(() {
          _updatingFw = false;
          _progress = null;
          _stageText = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final store = context.watch<Store>();
    final rel = _release;
    final api = _resolveApiBase(store);
    final nodeFw = (_nodeOta != null && _nodeOta!.firmware.isNotEmpty)
        ? _nodeOta!.firmware
        : (store.info?.firmware ?? '');
    final appHasUpdate = rel != null && upd.compareVersions(upd.appVersion, rel.tagName) < 0;
    final fwHasUpdate = rel != null && nodeFw.isNotEmpty && upd.compareVersions(nodeFw, rel.tagName) < 0;
    final busy = _checking || _updatingApp || _updatingFw;
    final fwAssets = rel?.espOtaAssets ?? const <upd.ReleaseAsset>[];

    return Scaffold(
      appBar: AppBar(
        title: Text(l.updates),
        actions: [
          IconButton(
            tooltip: l.updateCheck,
            onPressed: busy ? null : _check,
            icon: _checking
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (_checkError != null)
          Card(
            color: Theme.of(context).colorScheme.errorContainer,
            child: ListTile(
              leading: const Icon(Icons.error_outline),
              title: Text(l.updateCheckFailed),
              subtitle: Text(_checkError!),
            ),
          ),
        if (_actionError != null)
          Card(
            color: Theme.of(context).colorScheme.errorContainer,
            child: ListTile(
              leading: const Icon(Icons.error_outline),
              title: Text(l.updateFwTitle),
              subtitle: SelectableText(_actionError!),
            ),
          ),
        if (_stageText != null) ...[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_stageText!),
                const SizedBox(height: 8),
                LinearProgressIndicator(value: _progress),
              ]),
            ),
          ),
          const SizedBox(height: 8),
        ],
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.phone_android),
                    const SizedBox(width: 8),
                    Text(l.updateAppTitle, style: Theme.of(context).textTheme.titleMedium, softWrap: false),
                  ]),
                  if (appHasUpdate)
                    Chip(
                      label: Text(l.updateAvailable, style: const TextStyle(fontSize: 12)),
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text('${l.updateInstalled}: v${upd.appVersion}'),
              Text('${l.updateLatest}: ${rel?.tagName ?? (_checking ? '...' : '-')}'),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: !busy && rel?.apkAsset != null ? _updateApp : null,
                icon: const Icon(Icons.download),
                label: Text(appHasUpdate ? l.updateAppAction(rel.tagName) : l.updateReinstallApp),
              ),
            ]),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.memory),
                    const SizedBox(width: 8),
                    Text(l.updateFwTitle, style: Theme.of(context).textTheme.titleMedium, softWrap: false),
                  ]),
                  if (fwHasUpdate)
                    Chip(
                      label: Text(l.updateAvailable, style: const TextStyle(fontSize: 12)),
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text('${l.updateInstalled}: ${nodeFw.isEmpty ? '-' : nodeFw}'),
              Text('${l.updateLatest}: ${rel?.tagName ?? (_checking ? '...' : '-')}'),
              if (_nodeOta != null && _nodeOta!.board.isNotEmpty)
                Text('${l.updateBoardDetected}: ${_nodeOta!.board}'),
              Text('${l.wifi}: ${api ?? l.updateWifiRequired}'),
              if (_nodeOta != null && !_nodeOta!.otaSupported)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(l.updateOtaPartitionHint, style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 12)),
                ),
              if (fwAssets.length > 1) ...[
                const SizedBox(height: 8),
                DropdownButtonFormField<upd.ReleaseAsset>(
                  initialValue: _selectedFw,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: l.updateFwImage),
                  items: [
                    for (final a in fwAssets)
                      DropdownMenuItem(value: a, child: Text(a.name, overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: busy ? null : (v) => setState(() => _selectedFw = v),
                ),
              ],
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: [
                FilledButton.icon(
                  onPressed: !busy && api != null && _selectedFw != null ? _updateFirmware : null,
                  icon: const Icon(Icons.system_update_alt),
                  label: Text(l.updateFwAction),
                ),
                if (api == null)
                  OutlinedButton.icon(
                    onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const WifiPage())).then((_) => _check()),
                    icon: const Icon(Icons.wifi),
                    label: Text(l.wifi),
                  ),
              ]),
            ]),
          ),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: () => launchUrl(Uri.parse(rel?.htmlUrl ?? upd.releasesPageUrl), mode: LaunchMode.externalApplication),
          icon: const Icon(Icons.open_in_new),
          label: Text(l.updateOpenReleases),
        ),
      ]),
    );
  }
}
