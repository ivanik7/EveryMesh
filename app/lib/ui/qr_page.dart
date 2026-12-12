import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../ble/link.dart';
import '../l10n/l10n.dart';
import '../protocol/companion.dart' as p;
import '../protocol/share_links.dart' as sl;
import '../state/store.dart';
import 'widgets.dart';

/// "My QR": this node's MeshCore and Meshtastic identities as QR codes in the
/// official apps' formats, so people can add it as a contact.
class MyQrPage extends StatefulWidget {
  const MyQrPage({super.key});
  @override
  State<MyQrPage> createState() => _MyQrPageState();
}

class _MyQrPageState extends State<MyQrPage> {
  p.Proto _net = p.Proto.meshCore;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => context.read<Store>().requestIdentities());
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<Store>();
    final connected = context.watch<BleLink>().state == LinkState.connected;
    final id = store.identities;
    sl.SharedContact? contact;
    if (id != null) {
      contact = _net == p.Proto.meshCore
          ? (id.meshCorePublicKey.length == 32 ? sl.SharedContact.meshCore(name: id.meshCoreName, publicKey: id.meshCorePublicKey) : null)
          : sl.SharedContact.meshtastic(nodeNum: id.meshtasticNum, name: id.meshtasticLong, shortName: id.meshtasticShort, publicKey: id.meshtasticPublicKey.length == 32 ? id.meshtasticPublicKey : null);
    }
    final link = contact?.toLink();
    final l = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l.myQrCode), actions: [
        IconButton(tooltip: l.refresh, onPressed: connected ? store.requestIdentities : null, icon: const Icon(Icons.refresh)),
      ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        SegmentedButton<p.Proto>(
          segments: const [
            ButtonSegment(value: p.Proto.meshCore, label: Text('MeshCore'), icon: ProtoBadge(p.Proto.meshCore, size: 20)),
            ButtonSegment(value: p.Proto.meshtastic, label: Text('Meshtastic'), icon: ProtoBadge(p.Proto.meshtastic, size: 20)),
          ],
          selected: {_net},
          onSelectionChanged: (s) => setState(() => _net = s.first),
        ),
        const SizedBox(height: 16),
        if (id == null)
          Padding(
            padding: const EdgeInsets.all(32),
            child: Column(children: [
              if (connected) const CircularProgressIndicator(),
              const SizedBox(height: 12),
              Text(connected ? l.qrAsking : l.qrConnect, textAlign: TextAlign.center),
              const SizedBox(height: 4),
              Text(l.qrNeedsFirmware, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
            ]),
          )
        else if (link == null)
          Padding(padding: const EdgeInsets.all(32), child: Text(l.qrNoMeshCoreKey, textAlign: TextAlign.center))
        else ...[
          Center(
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
              child: QrImageView(data: link, size: 260, backgroundColor: Colors.white, errorCorrectionLevel: QrErrorCorrectLevel.M),
            ),
          ),
          const SizedBox(height: 16),
          Text(contact!.name.isNotEmpty ? contact.name : l.noName, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
          Text(_net == p.Proto.meshCore ? 'MeshCore · ${_short(contact.displayId)}' : 'Meshtastic · ${contact.displayId}${contact.shortName.isNotEmpty ? ' · ${contact.shortName}' : ''}', textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 12),
          Card(child: Padding(padding: const EdgeInsets.all(12), child: SelectableText(link, style: const TextStyle(fontFamily: 'monospace', fontSize: 12)))),
          const SizedBox(height: 8),
          Wrap(spacing: 8, alignment: WrapAlignment.center, children: [
            OutlinedButton.icon(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: link));
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l.linkCopied)));
              },
              icon: const Icon(Icons.copy),
              label: Text(l.copy),
            ),
            FilledButton.icon(onPressed: () => SharePlus.instance.share(ShareParams(text: link, subject: l.shareSubject(contact!.name))), icon: const Icon(Icons.share), label: Text(l.share)),
          ]),
          if (_net == p.Proto.meshtastic && contact.key.isEmpty) ...[
            const SizedBox(height: 12),
            Card(
              color: Colors.orange.withValues(alpha: 0.12),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(l.qrNoMeshtasticKey, style: const TextStyle(fontSize: 12)),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Text(
            _net == p.Proto.meshCore ? l.qrScanMeshCore : l.qrScanMeshtastic,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ]),
    );
  }

  String _short(String hex) => hex.length > 16 ? '${hex.substring(0, 8)}…${hex.substring(hex.length - 8)}' : hex;
}
