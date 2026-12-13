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
import '../protocol/companion.dart' as p;
import '../protocol/updater.dart' as upd;
import '../state/store.dart';
import 'connect_page.dart';
import 'contacts_page.dart';
import 'device_page.dart';
import 'meshcore_radio_page.dart';
import 'meshtastic_radio_page.dart';
import 'preset_list_page.dart';
import 'qr_page.dart';
import 'settings_page.dart';
import 'update_page.dart';
import 'wifi_page.dart';
import 'widgets.dart';

const String _repoUrl = 'https://github.com/ivanik7/EveryMesh';
const String _issuesUrl = 'https://github.com/ivanik7/EveryMesh/issues';
const String _webFlasherUrl = 'https://ivanik7.github.io/EveryMesh/';

const List<String> _backupStringKeys = [
  'locale',
  'everymesh_wifi_nodes_v1',
  'customMcPresets',
  'customMtPresets',
  'contacts',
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

Map<String, dynamic> _encodeNodeConfig(Store store, p.BatteryCalResponse? batCal) {
  final node = <String, dynamic>{};
  final st = store.settings;
  if (st != null) {
    node['settings'] = {
      'name': st.name,
      'role': st.role,
      'profile': st.profile,
      'txPowerDbm': st.txPowerDbm,
      'mode': st.mode.code,
      'beaconIntervalS': st.beaconIntervalS,
    };
  }
  final radio = store.radio;
  if (radio != null) {
    final mt = radio.meshtastic;
    final mc = radio.meshCore;
    node['radio'] = {
      'meshtastic': {
        'region': mt.region,
        'usePreset': mt.usePreset,
        'preset': mt.preset,
        'bandwidthHz': mt.bandwidthHz,
        'spreadingFactor': mt.spreadingFactor,
        'codingRate': mt.codingRate,
        'channelNum': mt.channelNum,
        'overrideFreqKhz': mt.overrideFreqKhz,
        'txPowerDbm': mt.txPowerDbm,
        'hopLimit': mt.hopLimit,
        'channelName': mt.channelName,
        'psk': base64Encode(mt.psk),
        'okToMqtt': mt.okToMqtt,
      },
      'meshCore': {
        'freqKhz': mc.freqKhz,
        'bandwidthHz': mc.bandwidthHz,
        'spreadingFactor': mc.spreadingFactor,
        'codingRate': mc.codingRate,
        'txPowerDbm': mc.txPowerDbm,
        'role': mc.role,
        'repeater': mc.repeater,
        'repeaterName': mc.repeaterName,
        'repeaterId': mc.repeaterId,
        'channels': [
          for (final ch in mc.channels) {'name': ch.name, 'secret': base64Encode(ch.secret)},
        ],
      },
    };
  }
  final rep = store.repeat?.config;
  if (rep != null) {
    node['repeat'] = {
      'meshtastic': rep.meshtastic,
      'meshCore': rep.meshCore,
      'mcTxDelayX100': rep.mcTxDelayX100,
      'mcDirectTxDelayX100': rep.mcDirectTxDelayX100,
      'mtDelayX100': rep.mtDelayX100,
    };
  }
  final pos = store.positionCfg;
  if (pos != null) {
    node['position'] = {
      'mtBroadcast': pos.mtBroadcast,
      'mcShare': pos.mcShare,
      'mtIntervalS': pos.mtIntervalS,
      'mtPrecisionBits': pos.mtPrecisionBits,
    };
  }
  if (batCal != null) {
    node['batteryCal'] = {
      'permille': batCal.permille,
      'displayMode': batCal.displayMode,
    };
  }
  return node;
}

Future<int> _applyNodeConfig(Store store, Map<String, dynamic> node) async {
  var applied = 0;

  final rMap = node['radio'];
  if (rMap is Map<String, dynamic>) {
    final mtMap = rMap['meshtastic'] as Map<String, dynamic>?;
    final mcMap = rMap['meshCore'] as Map<String, dynamic>?;
    if (mtMap != null && mcMap != null) {
      final mt = p.MeshtasticRadio(
        region: (mtMap['region'] as num?)?.toInt() ?? 0,
        usePreset: (mtMap['usePreset'] as bool?) ?? true,
        preset: (mtMap['preset'] as num?)?.toInt() ?? 0,
        bandwidthHz: (mtMap['bandwidthHz'] as num?)?.toInt() ?? 0,
        spreadingFactor: (mtMap['spreadingFactor'] as num?)?.toInt() ?? 0,
        codingRate: (mtMap['codingRate'] as num?)?.toInt() ?? 0,
        channelNum: (mtMap['channelNum'] as num?)?.toInt() ?? 0,
        overrideFreqKhz: (mtMap['overrideFreqKhz'] as num?)?.toInt() ?? 0,
        txPowerDbm: (mtMap['txPowerDbm'] as num?)?.toInt() ?? 0,
        hopLimit: (mtMap['hopLimit'] as num?)?.toInt() ?? 3,
        channelName: (mtMap['channelName'] as String?) ?? '',
        psk: mtMap['psk'] is String ? base64Decode(mtMap['psk'] as String) : const [1],
        okToMqtt: (mtMap['okToMqtt'] as bool?) ?? false,
      );
      final chList = (mcMap['channels'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map((c) => p.MeshCoreChannel(
                (c['name'] as String?) ?? '',
                c['secret'] is String ? base64Decode(c['secret'] as String) : p.MeshCoreChannel.publicSecret,
              ))
          .toList();
      final mc = p.MeshCoreRadio(
        freqKhz: (mcMap['freqKhz'] as num?)?.toInt() ?? 869618,
        bandwidthHz: (mcMap['bandwidthHz'] as num?)?.toInt() ?? 62500,
        spreadingFactor: (mcMap['spreadingFactor'] as num?)?.toInt() ?? 8,
        codingRate: (mcMap['codingRate'] as num?)?.toInt() ?? 8,
        txPowerDbm: (mcMap['txPowerDbm'] as num?)?.toInt() ?? 14,
        channels: chList.isEmpty ? [p.MeshCoreChannel.public()] : chList,
        role: (mcMap['role'] as num?)?.toInt() ?? p.mcRoleChat,
        repeater: (mcMap['repeater'] as bool?) ?? false,
        repeaterName: (mcMap['repeaterName'] as String?) ?? '',
        repeaterId: (mcMap['repeaterId'] as num?)?.toInt(),
      );
      await store.saveRadio(p.RadioConfig(meshtastic: mt, meshCore: mc));
      applied++;
    }
  }

  final repMap = node['repeat'];
  if (repMap is Map<String, dynamic>) {
    await store.saveRepeat(p.RepeatConfig(
      meshtastic: (repMap['meshtastic'] as bool?) ?? true,
      meshCore: (repMap['meshCore'] as bool?) ?? true,
      mcTxDelayX100: (repMap['mcTxDelayX100'] as num?)?.toInt() ?? 50,
      mcDirectTxDelayX100: (repMap['mcDirectTxDelayX100'] as num?)?.toInt() ?? 20,
      mtDelayX100: (repMap['mtDelayX100'] as num?)?.toInt() ?? 100,
    ));
    applied++;
  }

  final posMap = node['position'];
  if (posMap is Map<String, dynamic>) {
    await store.savePositionCfg(p.PositionConfig(
      mtBroadcast: (posMap['mtBroadcast'] as bool?) ?? false,
      mcShare: (posMap['mcShare'] as bool?) ?? false,
      mtIntervalS: (posMap['mtIntervalS'] as num?)?.toInt() ?? p.PositionConfig.defaultIntervalS,
      mtPrecisionBits: (posMap['mtPrecisionBits'] as num?)?.toInt() ?? p.PositionConfig.defaultPrecisionBits,
    ));
    applied++;
  }

  final batMap = node['batteryCal'];
  if (batMap is Map<String, dynamic>) {
    final pm = (batMap['permille'] as num?)?.toInt();
    final dm = (batMap['displayMode'] as num?)?.toInt() ?? 1;
    if (pm != null && pm >= 700 && pm <= 1300) {
      await store.setBatteryCal(pm, displayMode: dm);
      applied++;
    }
  }

  // Apply SetSettings last because it persists and reboots the node.
  final stMap = node['settings'];
  if (stMap is Map<String, dynamic>) {
    await store.saveSettings(p.Settings(
      name: (stMap['name'] as String?) ?? '',
      role: (stMap['role'] as num?)?.toInt() ?? 0,
      profile: (stMap['profile'] as num?)?.toInt() ?? 0,
      txPowerDbm: (stMap['txPowerDbm'] as num?)?.toInt() ?? 14,
      mode: p.Mode.fromCode((stMap['mode'] as num?)?.toInt() ?? p.Mode.scan.code),
      beaconIntervalS: (stMap['beaconIntervalS'] as num?)?.toInt() ?? 120,
    ));
    applied++;
  }

  return applied;
}

Future<void> _exportSettingsBackup(BuildContext context) async {
  final l = context.l10n;
  final messenger = ScaffoldMessenger.of(context);
  final store = context.read<Store>();
  try {
    p.BatteryCalResponse? batCal;
    if (store.link.state == LinkState.connected) {
      // Pull fresh node settings before exporting so backup is complete.
      if (store.radio == null) {
        try {
          await store.loadRadio();
        } catch (_) {}
      }
      if (store.positionCfg == null) {
        try {
          await store.loadPositionCfg();
        } catch (_) {}
      }
      if (store.repeat == null) {
        try {
          await store.requestRepeat();
          await Future.delayed(const Duration(milliseconds: 250));
        } catch (_) {}
      }
      try {
        batCal = await store.loadBatteryCal();
      } catch (_) {}
    }

    final prefs = await SharedPreferences.getInstance();
    final nodeMap = _encodeNodeConfig(store, batCal);
    final data = <String, dynamic>{
      'app': 'EveryMesh',
      'version': upd.appVersion,
      'exportedAt': DateTime.now().toIso8601String(),
      'prefs': <String, dynamic>{
        for (final k in _backupStringKeys)
          if (prefs.containsKey(k)) k: prefs.getString(k),
        if (prefs.containsKey('sharePosition')) 'sharePosition': prefs.getBool('sharePosition'),
      },
      if (nodeMap.isNotEmpty) 'node': nodeMap,
    };
    final pretty = const JsonEncoder.withIndent('  ').convert(data);
    await Clipboard.setData(ClipboardData(text: pretty));
    final dir = await getApplicationDocumentsDirectory();
    final file = File('${dir.path}/everymesh-backup.json');
    await file.writeAsString(pretty);
    if (context.mounted) {
      final msg = nodeMap.isNotEmpty ? l.backupExportedWithNode(file.path) : l.backupExported(file.path);
      messenger.showSnackBar(SnackBar(content: Text(msg)));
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
  final store = context.read<Store>();
  final locale = context.read<LocaleController>();
  final ctrl = TextEditingController();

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

  var applyToNode = link.state == LinkState.connected;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDlgState) => AlertDialog(
        title: Text(l.backupImportTitle),
        content: SizedBox(
          width: double.maxFinite,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: ctrl,
                maxLines: 7,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                decoration: const InputDecoration(
                  hintText: '{"app": "EveryMesh", ...}',
                  border: OutlineInputBorder(),
                ),
              ),
              if (link.state == LinkState.connected)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  value: applyToNode,
                  title: Text(l.backupApplyNode),
                  onChanged: (v) => setDlgState(() => applyToNode = v ?? false),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l.cancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(l.backupImportBtn)),
        ],
      ),
    ),
  );

  final raw = ctrl.text.trim();
  ctrl.dispose();
  if (confirmed != true || raw.isEmpty) return;

  try {
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    final pMap = decoded['prefs'] as Map<String, dynamic>?;
    final nodeMap = decoded['node'] as Map<String, dynamic>?;
    if (pMap == null && nodeMap == null) throw const FormatException('Empty backup');

    var appCount = 0;
    if (pMap != null) {
      final prefs = await SharedPreferences.getInstance();
      for (final k in _backupStringKeys) {
        if (!pMap.containsKey(k)) continue;
        final v = pMap[k];
        if (v is String) {
          await prefs.setString(k, v);
          appCount++;
        }
      }
      if (pMap['sharePosition'] is bool) {
        await prefs.setBool('sharePosition', pMap['sharePosition'] as bool);
        appCount++;
      }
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
      await store.reloadLocalPrefs();
    }

    var nodeCount = 0;
    if (applyToNode && nodeMap != null && link.state == LinkState.connected) {
      nodeCount = await _applyNodeConfig(store, nodeMap);
    }

    if (context.mounted) {
      final msg = nodeCount > 0
          ? l.backupImportedWithNode('$appCount', '$nodeCount')
          : l.backupImported('$appCount');
      messenger.showSnackBar(SnackBar(content: Text(msg)));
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

/// Card-grouped Backup & Restore (App + Node), App tools, and Information/About tiles.
/// Works both offline (from ConnectPage / AppBar) and when connected (from SettingsPage).
class AppInfoTiles extends StatelessWidget {
  const AppInfoTiles({super.key, this.includeUpdates = true});
  final bool includeUpdates;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final connected = context.watch<BleLink>().state == LinkState.connected;
    final store = context.watch<Store>();
    final hasUpdate = store.hasAnyUpdate;
    final updateTag = store.latestRelease?.tagName ?? '';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _sectionHeader(context, l.sectionBackup),
      Card(
        margin: EdgeInsets.zero,
        child: Column(children: [
          ListTile(
            leading: const Icon(Icons.download_outlined),
            title: Text(l.backupImportTitle),
            subtitle: Text(connected ? l.backupSubWithNode : l.backupSubAppOnly),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _importSettingsBackup(context),
          ),
          const Divider(height: 1, indent: 56),
          ListTile(
            leading: const Icon(Icons.upload_outlined),
            title: Text(l.backupExportTitle),
            subtitle: Text(connected ? l.backupSubWithNode : l.backupSubAppOnly),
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
              leading: Badge(isLabelVisible: hasUpdate, child: const Icon(Icons.system_update_alt)),
              title: Text(l.updates),
              subtitle: Text(hasUpdate ? l.notifUpdateTitle(updateTag) : l.updatesSubtitle),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const UpdatePage())),
            ),
            const Divider(height: 1, indent: 56),
          ],
          ListTile(
            leading: const Icon(Icons.playlist_add),
            title: Text(l.presetListTitle),
            subtitle: Text(l.presetListSub),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PresetListPage())),
          ),
          const Divider(height: 1, indent: 56),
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
      body: const SettingsHubPage(),
    );
  }
}

/// Main Settings tab (like Meshtastic): grouped cards for Device/Radio settings,
/// Backup & Restore, App tools, and Information/Version. Works both offline and
/// when connected to a node.
class SettingsHubPage extends StatelessWidget {
  const SettingsHubPage({super.key});

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final store = context.watch<Store>();
    final link = context.watch<BleLink>();
    final connected = link.state == LinkState.connected;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
      children: [
        _sectionHeader(context, l.tabConnections),
        Card(
          margin: EdgeInsets.zero,
          child: ListTile(
            leading: Icon(
              connected
                  ? (link.transport == LinkTransport.wifi ? Icons.wifi : Icons.bluetooth_connected)
                  : Icons.portable_wifi_off,
              color: connected ? kStar : Colors.redAccent,
            ),
            title: Text(connected ? (store.info?.name ?? link.deviceName) : l.connectNoDevice),
            subtitle: Text(
              connected
                  ? '${link.transport == LinkTransport.wifi ? 'Wi-Fi' : 'Bluetooth'} · ${link.deviceName}'
                  : '${l.connectTabBle} / ${l.connectTabWifi}',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => connected
                    ? Scaffold(
                        appBar: AppBar(title: Text(store.info?.name ?? l.tabDevice)),
                        body: const DevicePage(),
                      )
                    : const ConnectPage(),
              ),
            ),
          ),
        ),
        if (connected) ...[
          _sectionHeader(context, l.settingsNode),
          Card(
            margin: EdgeInsets.zero,
            child: Column(children: [
              ListTile(
                leading: const Icon(Icons.person_outline),
                title: Text(l.settingsNode),
                subtitle: Text(store.info?.name ?? ''),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsPage())),
              ),
              const Divider(height: 1, indent: 56),
              ListTile(
                leading: const Icon(Icons.settings_input_antenna),
                title: Text(l.radioMtTitle),
                subtitle: Text(l.radioMtSubtitle),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const MeshtasticRadioPage())),
              ),
              const Divider(height: 1, indent: 56),
              ListTile(
                leading: const Icon(Icons.hub_outlined),
                title: Text(l.radioMcTitle),
                subtitle: Text(l.radioMcSubtitle),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const MeshCoreRadioPage())),
              ),
              const Divider(height: 1, indent: 56),
              ListTile(
                leading: const Icon(Icons.wifi),
                title: Text(l.wifi),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const WifiPage())),
              ),
              const Divider(height: 1, indent: 56),
              ListTile(
                leading: const Icon(Icons.contacts_outlined),
                title: Text(l.contacts),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ContactsPage())),
              ),
              const Divider(height: 1, indent: 56),
              ListTile(
                leading: const Icon(Icons.qr_code_2),
                title: Text(l.myQr),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const MyQrPage())),
              ),
              const Divider(height: 1, indent: 56),
              ListTile(
                leading: const Icon(Icons.memory_outlined),
                title: Text(l.tabDevice),
                subtitle: Text(l.batteryCalButton),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => Scaffold(
                      appBar: AppBar(title: Text(store.info?.name ?? l.tabDevice)),
                      body: const DevicePage(),
                    ),
                  ),
                ),
              ),
            ]),
          ),
        ],
        _sectionHeader(context, l.language),
        const LanguageSelector(),
        const AppInfoTiles(includeUpdates: true),
      ],
    );
  }
}
