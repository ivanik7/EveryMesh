import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../ble/link.dart';
import '../l10n/l10n.dart';
import '../protocol/companion.dart' as p;
import 'widgets.dart';

class ConnectPage extends StatefulWidget {
  const ConnectPage({super.key, this.embedded = false});
  final bool embedded;
  @override
  State<ConnectPage> createState() => _ConnectPageState();
}

class _ConnectPageState extends State<ConnectPage> {
  bool _permissionsOk = false;
  bool _permissionsChecked = false;
  LinkTransport _tab = LinkTransport.ble;
  final TextEditingController _hostCtrl = TextEditingController();
  bool _wifiBusy = false;
  String? _wifiError;
  bool _poppedOnConnect = false;
  BleLink? _link;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _link = context.read<BleLink>();
  }

  @override
  void initState() {
    super.initState();
    _requestPermissions();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final link = context.read<BleLink>();
      if (link.savedWifiNodes.isNotEmpty && _hostCtrl.text.isEmpty) {
        _hostCtrl.text = link.savedWifiNodes.first.host;
      }
      // Also discover Wi-Fi nodes in the background so switching to the Wi-Fi tab
      // shows nearby nodes right away.
      if (!link.wifiScanning && link.discoveredWifiNodes.isEmpty) {
        link.scanWifiNodes();
      }
    });
  }

  @override
  void dispose() {
    _link?.stopWifiScan();
    if (_link?.state == LinkState.scanning) {
      _link?.stopScan();
    }
    _hostCtrl.dispose();
    super.dispose();
  }

  Future<void> _requestPermissions() async {
    final wanted = [Permission.bluetoothScan, Permission.bluetoothConnect, Permission.locationWhenInUse];
    final res = await wanted.request();
    final scanOk = res[Permission.bluetoothScan]?.isGranted ?? false;
    final connOk = res[Permission.bluetoothConnect]?.isGranted ?? false;
    _permissionsOk = scanOk && connOk;
    _permissionsChecked = true;
    if (mounted) setState(() {});
    if (_permissionsOk && mounted && _tab == LinkTransport.ble) {
      context.read<BleLink>().startScan();
    }
  }

  Future<void> _connectWifi(String rawHost) async {
    final host = BleLink.normalizeHost(rawHost);
    if (host.isEmpty) return;
    setState(() {
      _wifiBusy = true;
      _wifiError = null;
    });
    final link = context.read<BleLink>();
    final res = await link.connectWifi(host);
    if (!mounted) return;
    if (res == WifiConnectResult.pairingRequired) {
      final startErr = await link.startWifiPair(host);
      if (!mounted) return;
      if (startErr != null) {
        setState(() {
          _wifiBusy = false;
          _wifiError = startErr;
        });
        return;
      }
      setState(() => _wifiBusy = false);
      await _showPairDialog(host);
      return;
    }
    setState(() {
      _wifiBusy = false;
      if (res == WifiConnectResult.failed) {
        _wifiError = linkErrorText(context.l10n, LinkError.connectFailed, link.errorDetail);
      }
    });
  }

  Future<void> _showPairDialog(String host) async {
    final l = context.l10n;
    final link = context.read<BleLink>();
    final codeCtrl = TextEditingController();
    String? errText;
    bool submitting = false;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: Text(l.wifiPairTitle),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l.wifiPairBody),
              const SizedBox(height: 14),
              TextField(
                controller: codeCtrl,
                autofocus: true,
                keyboardType: TextInputType.number,
                maxLength: 6,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 24, letterSpacing: 6, fontWeight: FontWeight.w600),
                decoration: InputDecoration(
                  labelText: l.wifiPairCodeLabel,
                  counterText: '',
                  border: const OutlineInputBorder(),
                  errorText: errText,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: submitting ? null : () => Navigator.of(ctx).pop(),
              child: Text(l.cancel),
            ),
            FilledButton(
              onPressed: submitting
                  ? null
                  : () async {
                      final code = codeCtrl.text.trim();
                      if (code.length != 6) {
                        setDlgState(() => errText = l.wifiPairInvalid);
                        return;
                      }
                      setDlgState(() {
                        submitting = true;
                        errText = null;
                      });
                      final err = await link.confirmWifiPair(host, code);
                      if (!ctx.mounted) return;
                      if (err == null) {
                        Navigator.of(ctx).pop();
                      } else {
                        setDlgState(() {
                          submitting = false;
                          errText = l.wifiPairInvalid;
                        });
                      }
                    },
              child: submitting
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(l.wifiPairConfirm),
            ),
          ],
        ),
      ),
    );
    codeCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final link = context.watch<BleLink>();
    final l = context.l10n;
    if (!widget.embedded && link.state == LinkState.connected && !_poppedOnConnect) {
      _poppedOnConnect = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        }
      });
    }
    final body = Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 6),
        child: Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
            child: Column(children: [
              Image.asset('assets/everymesh-logo.png', height: 52),
              const SizedBox(height: 6),
              Text(l.connectNoDevice, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Colors.white70)),
              const SizedBox(height: 2),
              Text(l.connectTagline, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: kStar)),
            ]),
          ),
        ),
      ),
      const SizedBox(height: 10),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: SegmentedButton<LinkTransport>(
          segments: [
            ButtonSegment(value: LinkTransport.ble, icon: const Icon(Icons.bluetooth, size: 18), label: Text(l.connectTabBle)),
            ButtonSegment(value: LinkTransport.wifi, icon: const Icon(Icons.wifi, size: 18), label: Text(l.connectTabWifi)),
          ],
          selected: {_tab},
          onSelectionChanged: (s) {
            final next = s.first;
            setState(() {
              _tab = next;
              _wifiError = null;
            });
            if (next == LinkTransport.wifi) {
              link.stopScan();
              if (_hostCtrl.text.isEmpty && link.savedWifiNodes.isNotEmpty) {
                _hostCtrl.text = link.savedWifiNodes.first.host;
              }
              if (!link.wifiScanning) {
                link.scanWifiNodes();
              }
            } else {
              link.stopWifiScan();
              if (link.state != LinkState.scanning) {
                _permissionsOk ? link.startScan() : _requestPermissions();
              }
            }
          },
        ),
      ),
      const SizedBox(height: 12),
      if (link.state == LinkState.connecting || link.state == LinkState.reconnecting)
        Padding(
          padding: const EdgeInsets.all(10),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: 10),
            Flexible(child: Text(link.state == LinkState.reconnecting ? l.connectReconnecting : l.connectConnecting, overflow: TextOverflow.ellipsis)),
            TextButton(onPressed: link.disconnect, child: Text(l.connectStop)),
          ]),
        ),
      Expanded(
        child: _tab == LinkTransport.ble ? _buildBleTab(context, link) : _buildWifiTab(context, link),
      ),
    ]);

    if (widget.embedded) return body;
    return Scaffold(
      appBar: AppBar(title: Text(l.tabConnections)),
      body: SafeArea(child: body),
    );
  }

  Widget _buildBleTab(BuildContext context, BleLink link) {
    final l = context.l10n;
    final hasAny = link.found.isNotEmpty || link.savedBleNodes.isNotEmpty;
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      children: [
        FilledButton.icon(
          onPressed: link.state == LinkState.scanning ? null : () => _permissionsOk ? link.startScan() : _requestPermissions(),
          icon: link.state == LinkState.scanning
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.bluetooth_searching),
          label: Text(link.state == LinkState.scanning ? l.connectScanning : l.connectScan),
        ),
        if (_permissionsChecked && !_permissionsOk)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Column(children: [
              Text(l.connectBlePermDenied, textAlign: TextAlign.center, style: const TextStyle(color: Colors.orangeAccent)),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 4, alignment: WrapAlignment.center, children: [
                OutlinedButton.icon(onPressed: openAppSettings, icon: const Icon(Icons.settings_outlined, size: 18), label: Text(l.openSettings)),
                OutlinedButton.icon(onPressed: _requestPermissions, icon: const Icon(Icons.refresh, size: 18), label: Text(l.tryAgain)),
              ]),
            ]),
          )
        else if (link.error != null && link.state == LinkState.off && link.transport == LinkTransport.ble)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Column(children: [
              Text(linkErrorText(l, link.error!, link.errorDetail), textAlign: TextAlign.center, style: const TextStyle(color: Colors.orangeAccent)),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 4, alignment: WrapAlignment.center, children: [
                OutlinedButton.icon(onPressed: openAppSettings, icon: const Icon(Icons.settings_outlined, size: 18), label: Text(l.openSettings)),
                OutlinedButton.icon(onPressed: link.startScan, icon: const Icon(Icons.refresh, size: 18), label: Text(l.tryAgain)),
              ]),
            ]),
          ),
        const SizedBox(height: 12),
        if (link.found.isNotEmpty) ...[
          Text(l.connectBleFoundTitle, style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 6),
          for (final d in link.found)
            Card(
              child: ListTile(
                leading: const ProtoBadge(p.Proto.everyMesh),
                title: Text(d.name.isEmpty ? d.id : (d.name.startsWith('MS-') ? 'EveryMesh ${d.name.replaceFirst('MS-', '')}' : d.name)),
                subtitle: Text('${d.id} · ${l.dbm('${d.rssi}')}'),
                trailing: SignalBars(d.rssi),
                onTap: () => link.connect(d.device),
              ),
            ),
          const SizedBox(height: 12),
        ],
        if (link.savedBleNodes.isNotEmpty) ...[
          Text(l.connectBleSavedTitle, style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 6),
          for (final n in link.savedBleNodes)
            Card(
              child: ListTile(
                leading: const Icon(Icons.bluetooth, color: kStar),
                title: Text(n.name.isNotEmpty ? (n.name.startsWith('MS-') ? 'EveryMesh ${n.name.replaceFirst('MS-', '')}' : n.name) : n.id),
                subtitle: Text(n.id),
                trailing: IconButton(
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => link.removeSavedBleNode(n.id),
                ),
                onTap: () => link.connectById(n.id),
              ),
            ),
        ],
        if (!hasAny)
          Padding(
            padding: const EdgeInsets.only(top: 24),
            child: EmptyHint(Icons.radar, l.connectEmptyTitle, l.connectEmptyBody),
          ),
      ],
    );
  }

  Widget _buildWifiTab(BuildContext context, BleLink link) {
    final l = context.l10n;
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      children: [
        FilledButton.icon(
          onPressed: link.wifiScanning ? null : link.scanWifiNodes,
          icon: link.wifiScanning
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.wifi_find),
          label: Text(link.wifiScanning ? l.connectWifiScanning : l.connectWifiScan),
        ),
        const SizedBox(height: 12),
        if (link.discoveredWifiNodes.isNotEmpty) ...[
          Text(l.connectWifiFoundTitle, style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 6),
          for (final n in link.discoveredWifiNodes)
            Card(
              child: ListTile(
                leading: const Icon(Icons.router_outlined, color: kStar),
                title: Text(n.name.isNotEmpty ? n.name : n.host),
                subtitle: Text([
                  n.host,
                  if (n.board.isNotEmpty) n.board,
                  if (n.firmware.isNotEmpty) n.firmware,
                ].join(' · ')),
                trailing: const Icon(Icons.chevron_right),
                onTap: _wifiBusy
                    ? null
                    : () {
                        _hostCtrl.text = n.host;
                        _connectWifi(n.host);
                      },
              ),
            ),
          const SizedBox(height: 12),
        ] else if (!link.wifiScanning && link.savedWifiNodes.isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(l.connectWifiNoneFound, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
          ),
        TextField(
          controller: _hostCtrl,
          keyboardType: TextInputType.url,
          decoration: InputDecoration(
            labelText: l.connectWifiHostLabel,
            hintText: l.connectWifiHostHint,
            prefixIcon: const Icon(Icons.lan_outlined),
            border: const OutlineInputBorder(),
          ),
          onSubmitted: (v) => _connectWifi(v),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: _wifiBusy ? null : () => _connectWifi(_hostCtrl.text),
          icon: _wifiBusy
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.wifi),
          label: Text(l.connectWifiBtn),
        ),
        if (_wifiError != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(_wifiError!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.orangeAccent)),
          ),
        const SizedBox(height: 16),
        if (link.savedWifiNodes.isNotEmpty) ...[
          Text(l.connectWifiSavedTitle, style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 6),
          for (final n in link.savedWifiNodes)
            Card(
              child: ListTile(
                leading: const Icon(Icons.wifi, color: kStar),
                title: Text(n.name.isNotEmpty ? n.name : n.host),
                subtitle: Text(n.host),
                trailing: IconButton(
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => link.removeSavedWifiNode(n.host),
                ),
                onTap: () {
                  _hostCtrl.text = n.host;
                  _connectWifi(n.host);
                },
              ),
            ),
        ] else
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(l.connectWifiEmptyBody, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
          ),
      ],
    );
  }
}
