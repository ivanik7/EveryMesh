import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../protocol/companion.dart' as p;
import '../protocol/share_links.dart' as sl;
import '../state/store.dart';
import 'qr_page.dart';
import 'thread_page.dart';
import 'widgets.dart';

/// Contacts imported from QR codes / links, one tab per network.
class ContactsPage extends StatelessWidget {
  const ContactsPage({super.key});

  static const _nets = [p.Proto.meshCore, p.Proto.meshtastic];

  @override
  Widget build(BuildContext context) {
    final store = context.watch<Store>();
    return DefaultTabController(
      length: _nets.length,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Contacts'),
          actions: [
            IconButton(tooltip: 'My QR', onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const MyQrPage())), icon: const Icon(Icons.qr_code_2)),
            IconButton(tooltip: 'Paste link', onPressed: () => _paste(context), icon: const Icon(Icons.content_paste_go)),
          ],
          bottom: TabBar(tabs: [
            for (final n in _nets) Tab(child: Row(mainAxisSize: MainAxisSize.min, children: [ProtoBadge(n, size: 18), const SizedBox(width: 6), Text('${n.label} (${store.contactsOf(n).length})')])),
          ]),
        ),
        body: TabBarView(children: [for (final n in _nets) _ContactList(n)]),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: () => _scan(context),
          icon: const Icon(Icons.qr_code_scanner),
          label: const Text('Scan QR'),
        ),
      ),
    );
  }

  Future<void> _scan(BuildContext context) async {
    final text = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => const ScanPage()));
    if (text != null && context.mounted) await importLink(context, text);
  }

  Future<void> _paste(BuildContext context) async {
    final clip = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
    if (!context.mounted) return;
    final ctl = TextEditingController(text: sl.parseShareLink(clip) is sl.InvalidLink ? '' : clip.trim());
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add contact from link'),
        content: TextField(
          controller: ctl,
          autofocus: true,
          minLines: 2,
          maxLines: 5,
          decoration: const InputDecoration(hintText: 'meshcore://contact/add?…\nhttps://meshtastic.org/v/#…'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text), child: const Text('Add')),
        ],
      ),
    );
    if (text != null && text.trim().isNotEmpty && context.mounted) await importLink(context, text);
  }
}

/// Parse [text] and, if it is a contact, confirm and save it.
Future<void> importLink(BuildContext context, String text) async {
  final store = context.read<Store>();
  final messenger = ScaffoldMessenger.of(context);
  switch (sl.parseShareLink(text)) {
    case sl.InvalidLink(:final reason):
      messenger.showSnackBar(SnackBar(content: Text('Not a contact link: $reason')));
    case sl.UnsupportedLink(:final what):
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(what),
          content: const Text('Channel links are not supported yet: this node uses the default channels (Meshtastic LongFast, MeshCore Public).\n\nСсылки на каналы пока не поддерживаются.'),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
        ),
      );
    case sl.ContactLink(:final contact):
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Add ${contact.proto.label} contact?'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(contact.name.isNotEmpty ? contact.name : '(no name)', style: Theme.of(ctx).textTheme.titleMedium),
            if (contact.shortName.isNotEmpty) Text(contact.shortName),
            const SizedBox(height: 6),
            SelectableText(contact.displayId, style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
            if (contact.proto == p.Proto.meshCore && contact.type != 1) Padding(padding: const EdgeInsets.only(top: 6), child: Text('Type: ${_mcType(contact.type)}')),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
          ],
        ),
      );
      if (ok != true) return;
      final isNew = await store.saveContact(contact);
      messenger.showSnackBar(SnackBar(content: Text(isNew ? 'Contact saved' : 'Contact updated')));
  }
}

String _mcType(int t) => const {1: 'chat', 2: 'repeater', 3: 'room server', 4: 'sensor'}[t] ?? 'type $t';

class _ContactList extends StatelessWidget {
  const _ContactList(this.proto);
  final p.Proto proto;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<Store>();
    final list = store.contactsOf(proto);
    if (list.isEmpty) {
      return EmptyHint(Icons.contacts_outlined, 'No ${proto.label} contacts', 'Scan a contact QR from the ${proto.label} app, or paste a share link.');
    }
    return ListView.separated(
      padding: const EdgeInsets.only(bottom: 88),
      itemCount: list.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, i) {
        final c = list[i];
        final heard = store.nodes[c.nodeId];
        return ListTile(
          leading: ProtoBadge(c.proto),
          title: Text(c.name.isNotEmpty ? c.name : c.displayId),
          subtitle: Text([
            if (c.proto == p.Proto.meshtastic) c.meshtasticId else '${c.displayId.substring(0, 12)}…',
            if (c.proto == p.Proto.meshCore && c.type != 1) _mcType(c.type),
            if (heard != null) 'heard ${agoS(heard.lastSeenS)} ago',
          ].join(' · ')),
          trailing: PopupMenuButton<String>(
            onSelected: (v) async {
              switch (v) {
                case 'copy':
                  await Clipboard.setData(ClipboardData(text: c.toLink()));
                  if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Link copied')));
                case 'share':
                  await SharePlus.instance.share(ShareParams(text: c.toLink()));
                case 'delete':
                  await store.deleteContact(c);
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'copy', child: Text('Copy link')),
              PopupMenuItem(value: 'share', child: Text('Share link')),
              PopupMenuItem(value: 'delete', child: Text('Delete')),
            ],
          ),
          onTap: () {
            final t = store.threadForContact(c);
            Navigator.push(context, MaterialPageRoute(builder: (_) => ThreadPage(t.key)));
          },
        );
      },
    );
  }
}

/// Full-screen camera QR scanner; pops with the first QR text found.
class ScanPage extends StatefulWidget {
  const ScanPage({super.key});
  @override
  State<ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<ScanPage> {
  final _controller = MobileScannerController(formats: const [BarcodeFormat.qrCode], detectionSpeed: DetectionSpeed.noDuplicates);
  bool _done = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Scan contact QR'), actions: [
        IconButton(onPressed: _controller.toggleTorch, icon: const Icon(Icons.flashlight_on_outlined)),
      ]),
      body: Stack(children: [
        MobileScanner(
          controller: _controller,
          onDetect: (capture) {
            if (_done) return;
            for (final b in capture.barcodes) {
              final v = b.rawValue;
              if (v != null && v.isNotEmpty) {
                _done = true;
                Navigator.pop(context, v);
                return;
              }
            }
          },
          errorBuilder: (context, error) => Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text('Camera unavailable: ${error.errorCode.name}\nAllow camera access in Android settings, or paste the link instead.', textAlign: TextAlign.center),
            ),
          ),
        ),
        const Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text('MeshCore or Meshtastic contact QR', style: TextStyle(color: Colors.white, shadows: [Shadow(blurRadius: 4)])),
          ),
        ),
      ]),
    );
  }
}
