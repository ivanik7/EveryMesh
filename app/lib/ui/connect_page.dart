import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../ble/link.dart';
import '../l10n/l10n.dart';
import '../protocol/companion.dart' as p;
import 'settings_page.dart';
import 'widgets.dart';

class ConnectPage extends StatefulWidget {
  const ConnectPage({super.key});
  @override
  State<ConnectPage> createState() => _ConnectPageState();
}

class _ConnectPageState extends State<ConnectPage> {
  bool _permissionsOk = false;

  @override
  void initState() {
    super.initState();
    _requestPermissions();
  }

  Future<void> _requestPermissions() async {
    final wanted = [Permission.bluetoothScan, Permission.bluetoothConnect, Permission.locationWhenInUse, Permission.bluetooth];
    final res = await wanted.request();
    _permissionsOk = res.values.any((s) => s.isGranted);
    if (mounted) setState(() {});
    if (_permissionsOk && mounted) context.read<BleLink>().startScan();
  }

  @override
  Widget build(BuildContext context) {
    final link = context.watch<BleLink>();
    final l = context.l10n;
    return Scaffold(
      body: SafeArea(
        child: Column(children: [
          const Align(alignment: Alignment.topRight, child: LanguageMenuButton()),
          Image.asset('assets/everymesh-logo.png', height: 90),
          const SizedBox(height: 8),
          Text(l.connectTagline, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: kStar)),
          const SizedBox(height: 20),
          Wrap(alignment: WrapAlignment.center, children: [
            FilledButton.icon(
              onPressed: link.state == LinkState.scanning ? null : () => _permissionsOk ? link.startScan() : _requestPermissions(),
              icon: link.state == LinkState.scanning ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.bluetooth_searching),
              label: Text(link.state == LinkState.scanning ? l.connectScanning : l.connectScan),
            ),
          ]),
          if (link.error != null && link.state == LinkState.off)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(children: [
                Text(linkErrorText(l, link.error!, link.errorDetail), textAlign: TextAlign.center, style: const TextStyle(color: Colors.orangeAccent)),
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 4, alignment: WrapAlignment.center, children: [
                  OutlinedButton.icon(onPressed: openAppSettings, icon: const Icon(Icons.settings_outlined, size: 18), label: Text(l.openSettings)),
                  OutlinedButton.icon(onPressed: link.startScan, icon: const Icon(Icons.refresh, size: 18), label: Text(l.tryAgain)),
                ]),
              ]),
            ),
          if (link.state == LinkState.connecting || link.state == LinkState.reconnecting)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: 10),
                Flexible(child: Text(link.state == LinkState.reconnecting ? l.connectReconnecting : l.connectConnecting, overflow: TextOverflow.ellipsis)),
                TextButton(onPressed: link.disconnect, child: Text(l.connectStop)),
              ]),
            ),
          const SizedBox(height: 8),
          Expanded(
            child: link.found.isEmpty
                ? EmptyHint(Icons.radar, l.connectEmptyTitle, l.connectEmptyBody)
                : ListView(children: [
                    for (final d in link.found)
                      ListTile(
                        leading: const ProtoBadge(p.Proto.everyMesh),
                        title: Text(d.name.isEmpty ? d.id : 'EveryMesh ${d.name.replaceFirst('MS-', '')}'),
                        subtitle: Text('${d.id} · ${l.dbm('${d.rssi}')}'),
                        trailing: SignalBars(d.rssi),
                        onTap: () => link.connect(d.device),
                      ),
                  ]),
          ),
        ]),
      ),
    );
  }
}

