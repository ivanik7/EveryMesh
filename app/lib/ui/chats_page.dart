import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../protocol/companion.dart' as p;
import '../state/store.dart';
import 'contacts_page.dart';
import 'qr_page.dart';
import 'thread_page.dart';
import 'widgets.dart';

class ChatsPage extends StatelessWidget {
  const ChatsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final store = context.watch<Store>();
    final threads = store.sortedThreads;
    final l = context.l10n;
    return Scaffold(
      body: threads.isEmpty
          ? EmptyHint(Icons.forum_outlined, l.chatsEmptyTitle, l.chatsEmptyBody)
          : ListView.separated(
              itemCount: threads.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, i) {
                final t = threads[i];
                return ListTile(
                  leading: Stack(children: [
                    Avatar(t.proto, photo: t.target == null ? null : store.avatars[t.target]),
                    if (t.channel != null) const Positioned(right: 0, bottom: 0, child: Icon(Icons.tag, size: 14)),
                  ]),
                  title: Row(children: [
                    Expanded(child: Text(t.title, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: t.unread > 0 ? FontWeight.w800 : FontWeight.w600))),
                    if (t.last != null) Padding(padding: const EdgeInsets.only(left: 6), child: Text(agoCompact(l, t.last!), style: Theme.of(context).textTheme.bodySmall)),
                  ]),
                  subtitle: Row(children: [
                    SecurityChip(t.security, dense: true),
                    const SizedBox(width: 6),
                    Expanded(child: Text(t.preview, maxLines: 1, overflow: TextOverflow.ellipsis)),
                  ]),
                  trailing: t.unread > 0 ? CircleAvatar(radius: 11, backgroundColor: kStar, child: Text('${t.unread}', style: const TextStyle(fontSize: 11, color: Colors.black))) : null,
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ThreadPage(t.key))),
                );
              },
            ),
      floatingActionButton: FloatingActionButton(
        tooltip: l.newChatTooltip,
        onPressed: () => _newChat(context, store),
        child: const Icon(Icons.add_comment_outlined),
      ),
    );
  }

  void _newChat(BuildContext context, Store store) {
    final l = context.l10n;
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (_) => ListView(shrinkWrap: true, children: [
        ListTile(leading: const ProtoBadge(p.Proto.meshtastic), title: const Text('#LongFast'), subtitle: Text(l.chatsLongFastSubtitle), onTap: () => _open(context, store.channelThread(p.Proto.meshtastic, 'LongFast'))),
        ListTile(leading: const ProtoBadge(p.Proto.meshCore), title: const Text('#Public'), subtitle: Text(l.chatsPublicSubtitle), onTap: () => _open(context, store.channelThread(p.Proto.meshCore, 'Public'))),
        const Divider(),
        ListTile(leading: const Icon(Icons.contacts_outlined), title: Text(l.contacts), subtitle: Text(l.chatsContactsSubtitle('${store.contacts.length}')), onTap: () => _push(context, const ContactsPage())),
        ListTile(leading: const Icon(Icons.qr_code_2), title: Text(l.myQrCode), subtitle: Text(l.chatsMyQrSubtitle), onTap: () => _push(context, const MyQrPage())),
        const Divider(),
        for (final n in store.sortedNodes)
          ListTile(leading: ProtoBadge(n.proto, size: 32), title: Text(n.name, overflow: TextOverflow.ellipsis), subtitle: Text('${n.proto.localized(l)} · ${n.id.short}'), trailing: SecurityChip(n.security, dense: true), onTap: () => _open(context, store.threadForNode(n))),
      ]),
    );
  }

  void _push(BuildContext context, Widget page) {
    Navigator.pop(context);
    Navigator.push(context, MaterialPageRoute(builder: (_) => page));
  }

  void _open(BuildContext context, Thread t) {
    Navigator.pop(context);
    Navigator.push(context, MaterialPageRoute(builder: (_) => ThreadPage(t.key)));
  }
}
