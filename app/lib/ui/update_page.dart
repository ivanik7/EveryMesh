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

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final store = context.read<Store>();
      if (store.link.state == LinkState.connected) store.requestWifi();
      _check();
    });
  }

  Future<void> _check() async {
    setState(() {
      _checking = true;
      _checkError = null;
    });
    try {
      final rel = await upd.fetchLatestRelease();
      upd.NodeOtaStatus? nodeOta;
      if (mounted) {
        final api = context.read<Store>().wifi?.apiBase;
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
    final api = context.read<Store>().wifi?.apiBase;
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
      _progress = 0;
      _stageText = l.updateDownloading;
    });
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
      }
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(SnackBar(content: Text(l.failedWithError('$e'))));
      }
    } finally {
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
    final api = store.wifi?.apiBase;
    final nodeFw = store.info?.firmware ?? _nodeOta?.firmware ?? '';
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
              Row(children: [
                const Icon(Icons.phone_android),
                const SizedBox(width: 8),
                Expanded(child: Text(l.updateAppTitle, style: Theme.of(context).textTheme.titleMedium)),
                if (appHasUpdate)
                  Chip(label: Text(l.updateAvailable), visualDensity: VisualDensity.compact),
              ]),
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
              Row(children: [
                const Icon(Icons.memory),
                const SizedBox(width: 8),
                Expanded(child: Text(l.updateFwTitle, style: Theme.of(context).textTheme.titleMedium)),
                if (fwHasUpdate)
                  Chip(label: Text(l.updateAvailable), visualDensity: VisualDensity.compact),
              ]),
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
