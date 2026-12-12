import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../l10n/l10n.dart';
import '../protocol/companion.dart' as p;
import '../protocol/share_links.dart' as sl;
import '../state/store.dart';
import 'qr_page.dart';
import 'thread_page.dart';
import 'trace_ui.dart';
import 'widgets.dart';

/// Contacts imported from QR codes / links, one tab per network.
class ContactsPage extends StatelessWidget {
  const ContactsPage({super.key});

  static const _nets = [p.Proto.meshCore, p.Proto.meshtastic];

  @override
  Widget build(BuildContext context) {
    final store = context.watch<Store>();
    final l = context.l10n;
    return DefaultTabController(
      length: _nets.length,
      child: Scaffold(
        appBar: AppBar(
          title: Text(l.contacts),
          actions: [
            IconButton(tooltip: l.myQrTooltip, onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const MyQrPage())), icon: const Icon(Icons.qr_code_2)),
            IconButton(tooltip: l.pasteLink, onPressed: () => _paste(context), icon: const Icon(Icons.content_paste_go)),
          ],
          bottom: TabBar(tabs: [
            for (final n in _nets) Tab(child: Row(mainAxisSize: MainAxisSize.min, children: [ProtoBadge(n, size: 18), const SizedBox(width: 6), Flexible(child: Text('${n.localized(l)} (${store.contactsOf(n).length})', overflow: TextOverflow.ellipsis))])),
          ]),
        ),
        body: TabBarView(children: [for (final n in _nets) _ContactList(n)]),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: () => _scan(context),
          icon: const Icon(Icons.qr_code_scanner),
          label: Text(l.scanQr),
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
    final l = context.l10n;
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l.addFromLink),
        content: TextField(
          controller: ctl,
          autofocus: true,
          minLines: 2,
          maxLines: 5,
          decoration: const InputDecoration(hintText: 'meshcore://contact/add?…\nhttps://meshtastic.org/v/#…'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l.cancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text), child: Text(l.add)),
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
  final l = context.l10n;
  switch (sl.parseShareLink(text)) {
    case final sl.InvalidLink invalid:
      messenger.showSnackBar(SnackBar(content: Text(l.notAContactLink(invalidLinkReason(l, invalid)))));
    case sl.UnsupportedLink(:final proto):
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(l.channelLinkTitle(proto.localized(l))),
          content: Text(l.channelLinksUnsupported),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l.ok))],
        ),
      );
    case sl.ContactLink(:final contact):
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(l.addContactTitle(contact.proto.localized(l))),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(contact.name.isNotEmpty ? contact.name : l.noName, style: Theme.of(ctx).textTheme.titleMedium),
            if (contact.shortName.isNotEmpty) Text(contact.shortName),
            const SizedBox(height: 6),
            SelectableText(contact.displayId, style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
            if (contact.proto == p.Proto.meshCore && contact.type != 1) Padding(padding: const EdgeInsets.only(top: 6), child: Text(l.contactType(meshCoreType(l, contact.type)))),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l.cancel)),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(l.save)),
          ],
        ),
      );
      if (ok != true) return;
      final isNew = await store.saveContact(contact);
      messenger.showSnackBar(SnackBar(content: Text(isNew ? l.contactSaved : l.contactUpdated)));
  }
}

class _ContactList extends StatelessWidget {
  const _ContactList(this.proto);
  final p.Proto proto;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<Store>();
    final list = store.contactsOf(proto);
    final l = context.l10n;
    if (list.isEmpty) {
      return EmptyHint(Icons.contacts_outlined, l.noContactsTitle(proto.localized(l)), l.noContactsBody(proto.localized(l)));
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
          title: Text(c.name.isNotEmpty ? c.name : c.displayId, overflow: TextOverflow.ellipsis),
          subtitle: Text([
            if (c.proto == p.Proto.meshtastic) c.meshtasticId else '${c.displayId.substring(0, 12)}…',
            if (c.proto == p.Proto.meshCore && c.type != 1) meshCoreType(l, c.type),
            if (heard != null) l.heardAgo(agoLong(l, heard.lastSeenS)),
          ].join(' · ')),
          trailing: PopupMenuButton<String>(
            onSelected: (v) async {
              switch (v) {
                case 'copy':
                  await Clipboard.setData(ClipboardData(text: c.toLink()));
                  if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l.linkCopied)));
                case 'share':
                  await SharePlus.instance.share(ShareParams(text: c.toLink()));
                case 'delete':
                  await store.deleteContact(c);
                case 'trace':
                  if (context.mounted) await startTrace(context, c.nodeId, c.name.isNotEmpty ? c.name : c.displayId);
              }
            },
            itemBuilder: (_) => [
              if (canTraceForeign(c.nodeId)) PopupMenuItem(value: 'trace', child: Text(l.traceRoute)),
              PopupMenuItem(value: 'copy', child: Text(l.copyLink)),
              PopupMenuItem(value: 'share', child: Text(l.shareLink)),
              PopupMenuItem(value: 'delete', child: Text(l.delete)),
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
    final l = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l.scanContactQr), actions: [
        IconButton(tooltip: l.torch, onPressed: _controller.toggleTorch, icon: const Icon(Icons.flashlight_on_outlined)),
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
              child: Text(l.cameraUnavailable(error.errorCode.name), textAlign: TextAlign.center),
            ),
          ),
        ),
        Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(l.scanHint, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, shadows: [Shadow(blurRadius: 4)])),
          ),
        ),
      ]),
    );
  }
}
