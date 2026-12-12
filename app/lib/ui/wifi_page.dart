import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../ble/link.dart';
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

  Future<void> _apply(String ssid, String pass) async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await context.read<Store>().setWifi(ssid, pass);
      messenger.showSnackBar(SnackBar(content: Text(ssid.isEmpty ? 'Wi-Fi turned off' : 'Saved. The node is connecting to "$ssid"…')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Failed: $e')));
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
    return Scaffold(
      appBar: AppBar(title: const Text('Wi-Fi')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: w == null
                ? Text(connected ? 'Asking the node… (needs firmware with GET_WIFI 0x16)' : 'Not connected to the node.')
                : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Icon(w.state == p.WifiState.off ? Icons.wifi_off : Icons.wifi, color: color),
                      const SizedBox(width: 8),
                      Text(w.state.label, style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 16)),
                      if (w.state == p.WifiState.connecting) const Padding(padding: EdgeInsets.only(left: 8), child: SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))),
                    ]),
                    const SizedBox(height: 8),
                    _row('Network', w.ssid.isEmpty ? '-' : w.ssid),
                    _row('IP address', w.ip ?? '-'),
                    _row('Signal', w.rssiDbm == 0 ? '-' : '${w.rssiDbm} dBm'),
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
                tooltip: 'Copy',
                icon: const Icon(Icons.copy),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: api));
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('URL copied')));
                },
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text('Endpoints: /api/status, /api/identities, /api/messages?after=N, /api/nodes, POST /api/send. The phone must be on the same network.', style: Theme.of(context).textTheme.bodySmall),
          ),
        ],
        const SizedBox(height: 20),
        Text('Connect the node to Wi-Fi', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 4),
        Text('Подключение узла к Wi-Fi (2.4 GHz). Settings are saved on the node.', style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 8),
        TextField(controller: _ssid, maxLength: 32, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Network name (SSID)', prefixIcon: Icon(Icons.wifi))),
        TextField(
          controller: _pass,
          maxLength: 64,
          obscureText: !_show,
          decoration: InputDecoration(
            labelText: 'Password',
            prefixIcon: const Icon(Icons.key),
            suffixIcon: IconButton(onPressed: () => setState(() => _show = !_show), icon: Icon(_show ? Icons.visibility_off : Icons.visibility)),
          ),
        ),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: FilledButton.icon(
              onPressed: connected && !_busy && _ssid.text.trim().isNotEmpty ? () => _apply(_ssid.text.trim(), _pass.text) : null,
              icon: const Icon(Icons.save_outlined),
              label: const Text('Save & connect'),
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton.icon(
            onPressed: connected && !_busy ? () => _apply('', '') : null,
            icon: const Icon(Icons.wifi_off),
            label: const Text('Turn off'),
          ),
        ]),
      ]),
    );
  }

  Widget _row(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: [
          SizedBox(width: 96, child: Text(k, style: Theme.of(context).textTheme.bodySmall)),
          Expanded(child: SelectableText(v)),
        ]),
      );
}
