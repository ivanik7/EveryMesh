import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../ble/link.dart';
import '../l10n/l10n.dart';
import '../protocol/companion.dart' as p;
import '../state/store.dart';

/// Node Wi-Fi: status (GET_WIFI), credentials (SET_WIFI) and the HTTP API URL.
class WifiPage extends StatefulWidget {
  const WifiPage({super.key});
  @override
  State<WifiPage> createState() => _WifiPageState();
}

class _WifiPageState extends State<WifiPage> {
  final _ssid = TextEditingController();
  final _pass = TextEditingController();
  bool _show = false;
  bool _busy = false;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    final store = context.read<Store>();
    _ssid.text = store.wifi?.ssid ?? '';
    store.requestWifi();
    // Refresh while the screen is open (connecting takes a few seconds).
    _poll = Timer.periodic(const Duration(seconds: 3), (_) {
      if (mounted) context.read<Store>().requestWifi();
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _ssid.dispose();
    _pass.dispose();
    super.dispose();
  }

  Future<void> _scan() async {
    final messenger = ScaffoldMessenger.of(context);
    final l = context.l10n;
    try {
      final aps = await context.read<Store>().scanWifi();
      if (mounted && aps.isEmpty) {
        messenger.showSnackBar(SnackBar(content: Text(l.wifiScanEmpty)));
      }
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(SnackBar(content: Text(l.failedWithError('$e'))));
      }
    }
  }

  Future<void> _connectScanned(p.WifiAp ap) async {
    _ssid.text = ap.ssid;
    setState(() {});
    if (!ap.secured) {
      await _apply(ap.ssid, '');
      return;
    }
    final ctl = TextEditingController();
    var show = false;
    final l = context.l10n;
    final pass = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: Text(ap.ssid),
          content: TextField(
            controller: ctl,
            autofocus: true,
            maxLength: 64,
            obscureText: !show,
            decoration: InputDecoration(
              labelText: l.password,
              prefixIcon: const Icon(Icons.key),
              suffixIcon: IconButton(
                tooltip: show ? l.hidePassword : l.showPassword,
                onPressed: () => setDlg(() => show = !show),
                icon: Icon(show ? Icons.visibility_off : Icons.visibility),
              ),
            ),
            onSubmitted: (v) => Navigator.pop(ctx, v),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l.cancel)),
            FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text), child: Text(l.connect)),
          ],
        ),
      ),
    );
    ctl.dispose();
    if (pass != null && mounted) {
      _pass.text = pass;
      await _apply(ap.ssid, pass);
    }
  }

  IconData _signalIcon(int rssi, bool secured) {
    if (rssi >= -60) return secured ? Icons.wifi_lock : Icons.wifi;
    if (rssi >= -75) return secured ? Icons.wifi_2_bar : Icons.wifi_2_bar;
    return Icons.wifi_1_bar;
  }

  Future<void> _apply(String ssid, String pass) async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    final l = context.l10n;
    try {
      await context.read<Store>().setWifi(ssid, pass);
      messenger.showSnackBar(SnackBar(content: Text(ssid.isEmpty ? l.wifiTurnedOff : l.wifiSaved(ssid))));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(l.failedWithError('$e'))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<Store>();
    final connected = context.watch<BleLink>().state == LinkState.connected;
    final w = store.wifi;
    final color = switch (w?.state) {
      p.WifiState.connected => const Color(0xFF4CD964),
      p.WifiState.connecting => const Color(0xFFFFC857),
      p.WifiState.failed => Colors.redAccent,
      _ => Colors.grey,
    };
    final api = w?.apiBase;
    final l = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l.wifi)),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: w == null
                ? Text(connected ? l.wifiAsking : l.notConnected)
                : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Icon(w.state == p.WifiState.off ? Icons.wifi_off : Icons.wifi, color: color),
                      const SizedBox(width: 8),
                      Flexible(child: Text(w.state.localized(l), overflow: TextOverflow.ellipsis, style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 16))),
                      if (w.state == p.WifiState.connecting) const Padding(padding: EdgeInsets.only(left: 8), child: SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))),
                    ]),
                    const SizedBox(height: 8),
                    _row(l.rowNetwork, w.ssid.isEmpty ? '-' : w.ssid),
                    _row(l.ipAddress, w.ip ?? '-'),
                    _row(l.rowSignal, w.rssiDbm == 0 ? '-' : l.dbm('${w.rssiDbm}')),
                  ]),
          ),
        ),
        if (api != null) ...[
          const SizedBox(height: 8),
          Card(
            child: ListTile(
              leading: const Icon(Icons.api),
              title: const Text('HTTP API'),
              subtitle: Text(api, style: const TextStyle(fontFamily: 'monospace', decoration: TextDecoration.underline)),
              onTap: () => launchUrl(Uri.parse('${api}api/status'), mode: LaunchMode.externalApplication),
              trailing: IconButton(
                tooltip: l.copy,
                icon: const Icon(Icons.copy),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: api));
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l.urlCopied)));
                },
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(l.wifiEndpoints('/api/status, /api/identities, /api/messages?after=N, /api/nodes, POST /api/send'), style: Theme.of(context).textTheme.bodySmall),
          ),
        ],
        const SizedBox(height: 20),
        Row(children: [
          Expanded(child: Text(l.wifiAvailableTitle, style: Theme.of(context).textTheme.titleMedium)),
          FilledButton.tonalIcon(
            onPressed: connected && !store.wifiScanning && !_busy ? _scan : null,
            icon: store.wifiScanning
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.radar),
            label: Text(store.wifiScanning ? l.wifiScanning : l.wifiScan),
          ),
        ]),
        const SizedBox(height: 6),
        if (store.wifiAps.isEmpty && !store.wifiScanning)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(l.wifiScanHint, style: Theme.of(context).textTheme.bodySmall),
          ),
        for (final ap in store.wifiAps)
          Card(
            child: ListTile(
              leading: Icon(_signalIcon(ap.rssiDbm, ap.secured)),
              title: Text(ap.ssid, overflow: TextOverflow.ellipsis),
              subtitle: Text('${l.dbm('${ap.rssiDbm}')} · ch ${ap.channel} · ${ap.secured ? l.wifiSecured : l.wifiOpen}'),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                if (ap.secured) const Icon(Icons.lock_outline, size: 16),
                if (w?.state == p.WifiState.connected && w?.ssid == ap.ssid)
                  const Padding(padding: EdgeInsets.only(left: 6), child: Icon(Icons.check_circle, color: Color(0xFF4CD964), size: 18)),
              ]),
              onTap: connected && !_busy ? () => _connectScanned(ap) : null,
            ),
          ),
        const SizedBox(height: 16),
        Text(l.wifiConnectTitle, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(l.wifiConnectHint, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 8),
        TextField(controller: _ssid, maxLength: 32, onChanged: (_) => setState(() {}), decoration: InputDecoration(labelText: l.ssidLabel, prefixIcon: const Icon(Icons.wifi))),
        TextField(
          controller: _pass,
          maxLength: 64,
          obscureText: !_show,
          decoration: InputDecoration(
            labelText: l.password,
            prefixIcon: const Icon(Icons.key),
            suffixIcon: IconButton(tooltip: _show ? l.hidePassword : l.showPassword, onPressed: () => setState(() => _show = !_show), icon: Icon(_show ? Icons.visibility_off : Icons.visibility)),
          ),
        ),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: FilledButton.icon(
              onPressed: connected && !_busy && _ssid.text.trim().isNotEmpty ? () => _apply(_ssid.text.trim(), _pass.text) : null,
              icon: const Icon(Icons.save_outlined),
              label: Text(l.saveConnect, overflow: TextOverflow.ellipsis),
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton.icon(
            onPressed: connected && !_busy ? () => _apply('', '') : null,
            icon: const Icon(Icons.wifi_off),
            label: Text(l.turnOff),
          ),
        ]),
      ]),
    );
  }

  Widget _row(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: [
          SizedBox(width: 110, child: Text(k, style: Theme.of(context).textTheme.bodySmall)),
          Expanded(child: SelectableText(v)),
        ]),
      );
}
