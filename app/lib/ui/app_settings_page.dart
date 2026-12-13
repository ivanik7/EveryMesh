import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../ble/link.dart';
import '../l10n/l10n.dart';
import '../protocol/updater.dart' as upd;
import '../state/store.dart';
import 'settings_page.dart';
import 'update_page.dart';
import 'widgets.dart';

const String _repoUrl = 'https://github.com/ivanik7/EveryMesh';
const String _issuesUrl = 'https://github.com/ivanik7/EveryMesh/issues';
const String _webFlasherUrl = 'https://ivanik7.github.io/EveryMesh/';

const List<String> _backupKeys = [
  'locale',
  'everymesh_wifi_nodes_v1',
  'mc_custom_presets_v1',
  'mt_custom_presets_v1',
  'device',
];

Future<void> _openExternal(BuildContext context, String url) async {
  final uri = Uri.parse(url);
  if (!await launchUrl(uri, mode: LaunchMode.externalApplication) && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(url)));
  }
}

void showEveryMeshAboutDialog(BuildContext context) {
  final l = context.l10n;
  showAboutDialog(
    context: context,
    applicationName: 'EveryMesh',
    applicationVersion: 'v${upd.appVersion}',
    applicationIcon: Image.asset('assets/everymesh-logo.png', height: 48),
    applicationLegalese: 'GPL-3.0 · ivanik7/EveryMesh',
    children: [
      const SizedBox(height: 8),
      Text(l.aboutDescription),
    ],
  );
}

Future<void> _exportSettingsBackup(BuildContext context) async {
  final l = context.l10n;
  final messenger = ScaffoldMessenger.of(context);
  try {
    final prefs = await SharedPreferences.getInstance();
    final data = <String, dynamic>{
      'app': 'EveryMesh',
      'version': upd.appVersion,
      'exportedAt': DateTime.now().toIso8601String(),
      'prefs': <String, dynamic>{
        for (final k in _backupKeys)
          if (prefs.containsKey(k)) k: prefs.get(k),
      },
    };
    final pretty = const JsonEncoder.withIndent('  ').convert(data);
    await Clipboard.setData(ClipboardData(text: pretty));
    final dir = await getApplicationDocumentsDirectory();
    final file = File('${dir.path}/everymesh-backup.json');
    await file.writeAsString(pretty);
    if (context.mounted) {
      messenger.showSnackBar(SnackBar(content: Text(l.backupExported(file.path))));
    }
  } catch (e) {
    if (context.mounted) {
      messenger.showSnackBar(SnackBar(content: Text(l.failedWithError('$e'))));
    }
  }
}

Future<void> _importSettingsBackup(BuildContext context) async {
  final l = context.l10n;
  final messenger = ScaffoldMessenger.of(context);
  final link = context.read<BleLink>();
  final locale = context.read<LocaleController>();
  final ctrl = TextEditingController();

  // Pre-fill from clipboard if it looks like an EveryMesh backup JSON.
  try {
    final clip = await Clipboard.getData(Clipboard.kTextPlain);
    if (clip?.text != null && clip!.text!.contains('"EveryMesh"')) {
      ctrl.text = clip.text!;
    } else {
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/everymesh-backup.json');
      if (await file.exists()) {
        ctrl.text = await file.readAsString();
      }
    }
  } catch (_) {}

  if (!context.mounted) {
    ctrl.dispose();
    return;
  }

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(l.backupImportTitle),
      content: SizedBox(
        width: double.maxFinite,
        child: TextField(
          controller: ctrl,
          maxLines: 8,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          decoration: InputDecoration(
            hintText: '{"app": "EveryMesh", ...}',
            border: const OutlineInputBorder(),
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l.cancel)),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(l.backupImportBtn)),
      ],
    ),
  );

  final raw = ctrl.text.trim();
  ctrl.dispose();
  if (confirmed != true || raw.isEmpty) return;

  try {
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    final pMap = decoded['prefs'] as Map<String, dynamic>?;
    if (pMap == null) throw const FormatException('Missing prefs');
    final prefs = await SharedPreferences.getInstance();
    var count = 0;
    for (final k in _backupKeys) {
      if (!pMap.containsKey(k)) continue;
      final v = pMap[k];
      if (v is String) {
        await prefs.setString(k, v);
        count++;
      }
    }
    // Reload live state for Wi-Fi nodes and locale.
    final wifiRaw = prefs.getString('everymesh_wifi_nodes_v1');
    if (wifiRaw != null) {
      final list = jsonDecode(wifiRaw) as List<dynamic>;
      for (final item in list.whereType<Map<String, dynamic>>()) {
        final node = SavedWifiNode.fromJson(item);
        if (node != null) await link.saveWifiNode(node);
      }
    }
    final loc = prefs.getString('locale');
    if (loc != null && loc.isNotEmpty) {
      await locale.setLocale(Locale(loc));
    }
    if (context.mounted) {
      messenger.showSnackBar(SnackBar(content: Text(l.backupImported('$count'))));
    }
  } catch (e) {
    if (context.mounted) {
      messenger.showSnackBar(SnackBar(content: Text(l.failedWithError('$e'))));
    }
  }
}

Future<void> _exportPacketsCsv(BuildContext context) async {
  final l = context.l10n;
  final messenger = ScaffoldMessenger.of(context);
  final store = context.read<Store>();
  try {
    final buf = StringBuffer('timestamp,thread,direction,from,rssi,hops,via,text\n');
    String esc(String s) => '"${s.replaceAll('"', '""').replaceAll('\n', ' ')}"';
    for (final m in store.messages) {
      buf.writeln(
        '${m.at.toIso8601String()},${esc(m.thread)},${m.mine ? 'tx' : 'rx'},${esc(m.fromName)},${m.rssiDbm},${m.hops},${esc(m.via)},${esc(m.text)}',
      );
    }
    final csv = buf.toString();
    await Clipboard.setData(ClipboardData(text: csv));
    final dir = await getApplicationDocumentsDirectory();
    final file = File('${dir.path}/everymesh-packets.csv');
    await file.writeAsString(csv);
    if (context.mounted) {
      messenger.showSnackBar(SnackBar(content: Text(l.packetsExported('${store.messages.length}', file.path))));
    }
  } catch (e) {
    if (context.mounted) {
      messenger.showSnackBar(SnackBar(content: Text(l.failedWithError('$e'))));
    }
  }
}

Widget _sectionHeader(BuildContext context, String title) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
      child: Text(
        title,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(color: kStar, fontWeight: FontWeight.w600),
      ),
    );

/// Card-grouped Backup & Restore, App tools, and Information/About tiles.
/// Works both offline (from ConnectPage / AppBar) and when connected (from SettingsPage).
class AppInfoTiles extends StatelessWidget {
  const AppInfoTiles({super.key, this.includeUpdates = true});
  final bool includeUpdates;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _sectionHeader(context, l.sectionBackup),
      Card(
        margin: EdgeInsets.zero,
        child: Column(children: [
          ListTile(
            leading: const Icon(Icons.download_outlined),
            title: Text(l.backupImportTitle),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _importSettingsBackup(context),
          ),
          const Divider(height: 1, indent: 56),
          ListTile(
            leading: const Icon(Icons.upload_outlined),
            title: Text(l.backupExportTitle),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _exportSettingsBackup(context),
          ),
        ]),
      ),
      _sectionHeader(context, l.settingsApp),
      Card(
        margin: EdgeInsets.zero,
        child: Column(children: [
          if (includeUpdates) ...[
            ListTile(
              leading: const Icon(Icons.system_update_alt),
              title: Text(l.updates),
              subtitle: Text(l.updatesSubtitle),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const UpdatePage())),
            ),
            const Divider(height: 1, indent: 56),
          ],
          ListTile(
            leading: const Icon(Icons.file_download_outlined),
            title: Text(l.exportPacketsTitle),
            subtitle: Text(l.exportPacketsSub),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _exportPacketsCsv(context),
          ),
          const Divider(height: 1, indent: 56),
          ListTile(
            leading: const Icon(Icons.notifications_outlined),
            title: Text(l.appSystemSettings),
            subtitle: Text(l.appSystemSettingsSub),
            trailing: const Icon(Icons.open_in_new, size: 18),
            onTap: openAppSettings,
          ),
        ]),
      ),
      _sectionHeader(context, l.sectionInfo),
      Card(
        margin: EdgeInsets.zero,
        child: Column(children: [
          ListTile(
            leading: const Icon(Icons.usb),
            title: Text(l.appWebFlasher),
            subtitle: Text(l.appWebFlasherSub),
            trailing: const Icon(Icons.open_in_new, size: 18),
            onTap: () => _openExternal(context, _webFlasherUrl),
          ),
          const Divider(height: 1, indent: 56),
          ListTile(
            leading: const Icon(Icons.support_agent),
            title: Text(l.appSupport),
            subtitle: Text(l.appSupportSub),
            trailing: const Icon(Icons.open_in_new, size: 18),
            onTap: () => _openExternal(context, _issuesUrl),
          ),
          const Divider(height: 1, indent: 56),
          ListTile(
            leading: const Icon(Icons.code),
            title: Text(l.appSourceCode),
            subtitle: const Text('github.com/ivanik7/EveryMesh'),
            trailing: const Icon(Icons.open_in_new, size: 18),
            onTap: () => _openExternal(context, _repoUrl),
          ),
          const Divider(height: 1, indent: 56),
          ListTile(
            leading: const Icon(Icons.info_outline),
            title: Text(l.appLicenses),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => showLicensePage(
              context: context,
              applicationName: 'EveryMesh',
              applicationVersion: 'v${upd.appVersion}',
              applicationIcon: Image.asset('assets/everymesh-logo.png', height: 48),
            ),
          ),
          const Divider(height: 1, indent: 56),
          ListTile(
            leading: const Icon(Icons.memory),
            title: Text(l.appVersionTitle),
            subtitle: Text('EveryMesh v${upd.appVersion}'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => showEveryMeshAboutDialog(context),
          ),
        ]),
      ),
    ]);
  }
}

/// Standalone App Settings page accessible even without a connected node.
class AppSettingsPage extends StatelessWidget {
  const AppSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l.settingsApp)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          _sectionHeader(context, l.language),
          const LanguageSelector(),
          const AppInfoTiles(includeUpdates: true),
        ],
      ),
    );
  }
}
