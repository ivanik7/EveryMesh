import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../ble/link.dart';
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
          : sl.SharedContact.meshtastic(nodeNum: id.meshtasticNum, name: id.meshtasticLong, shortName: id.meshtasticShort);
    }
    final link = contact?.toLink();
    return Scaffold(
      appBar: AppBar(title: const Text('My QR code'), actions: [
        IconButton(tooltip: 'Refresh', onPressed: connected ? store.requestIdentities : null, icon: const Icon(Icons.refresh)),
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
              Text(connected ? 'Asking the node for its identities…' : 'Connect to the node to show its QR code.', textAlign: TextAlign.center),
              const SizedBox(height: 4),
              Text('Needs firmware with GET_IDENTITIES (0x14).', style: Theme.of(context).textTheme.bodySmall),
            ]),
          )
        else if (link == null)
          const Padding(padding: EdgeInsets.all(32), child: Text('The node reported no MeshCore key.'))
        else ...[
          Center(
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
              child: QrImageView(data: link, size: 260, backgroundColor: Colors.white, errorCorrectionLevel: QrErrorCorrectLevel.M),
            ),
          ),
          const SizedBox(height: 16),
          Text(contact!.name.isNotEmpty ? contact.name : '(no name)', textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
          Text(_net == p.Proto.meshCore ? 'MeshCore · ${_short(contact.displayId)}' : 'Meshtastic · ${contact.displayId}${contact.shortName.isNotEmpty ? ' · ${contact.shortName}' : ''}', textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 12),
          Card(child: Padding(padding: const EdgeInsets.all(12), child: SelectableText(link, style: const TextStyle(fontFamily: 'monospace', fontSize: 12)))),
          const SizedBox(height: 8),
          Wrap(spacing: 8, alignment: WrapAlignment.center, children: [
            OutlinedButton.icon(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: link));
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Link copied')));
              },
              icon: const Icon(Icons.copy),
              label: const Text('Copy'),
            ),
            FilledButton.icon(onPressed: () => SharePlus.instance.share(ShareParams(text: link, subject: 'Contact ${contact!.name}')), icon: const Icon(Icons.share), label: const Text('Share')),
          ]),
          if (_net == p.Proto.meshtastic && contact.key.isEmpty) ...[
            const SizedBox(height: 12),
            Card(
              color: Colors.orange.withValues(alpha: 0.12),
              child: const Padding(
                padding: EdgeInsets.all(12),
                child: Text('Note: the node does not publish a Meshtastic public key, and recent Meshtastic apps refuse to import a contact without one. The node is still reachable on LongFast and by DM to its !id.\n'
                    'Внимание: свежие версии приложения Meshtastic не импортируют контакт без публичного ключа.', style: TextStyle(fontSize: 12)),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Text(
            _net == p.Proto.meshCore
                ? 'Scan with the MeshCore app (Contacts → Scan QR) to add this node as a chat contact. Сканируйте в приложении MeshCore.'
                : 'Scan with the Meshtastic app (Nodes → share/scan contact) to add this node. Сканируйте в приложении Meshtastic.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ]),
    );
  }

  String _short(String hex) => hex.length > 16 ? '${hex.substring(0, 8)}…${hex.substring(hex.length - 8)}' : hex;
}
