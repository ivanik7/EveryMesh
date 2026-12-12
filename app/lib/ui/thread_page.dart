import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../protocol/companion.dart' as p;
import '../state/store.dart';
import 'trace_ui.dart';
import 'widgets.dart';

class ThreadPage extends StatefulWidget {
  const ThreadPage(this.threadKey, {super.key});
  final String threadKey;
  @override
  State<ThreadPage> createState() => _ThreadPageState();
}

class _ThreadPageState extends State<ThreadPage> {
  final _ctl = TextEditingController();
  final _scroll = ScrollController();

  @override
  Widget build(BuildContext context) {
    final store = context.watch<Store>();
    final t = store.threads[widget.threadKey];
    final l = context.l10n;
    if (t == null) return Scaffold(appBar: AppBar(), body: Center(child: Text(l.threadGone)));
    WidgetsBinding.instance.addPostFrameCallback((_) => store.markRead(t));
    final msgs = store.messagesOf(t.key);
    final target = t.target ?? p.NodeId.broadcast(t.proto);
    final outSec = target.proto == p.Proto.everyMesh ? (target.isBroadcast ? p.Security.group : p.Security.e2e) : (!target.isBroadcast && target.proto == p.Proto.meshCore ? p.Security.direct : p.Security.channel);
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Row(children: [
          ProtoBadge(t.proto, size: 32),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(t.title, style: const TextStyle(fontSize: 17), maxLines: 1, overflow: TextOverflow.ellipsis),
            Text('${t.proto.localized(l)} · ${outSec.longLabel(l)}', style: Theme.of(context).textTheme.bodySmall, overflow: TextOverflow.ellipsis),
          ])),
          SecurityChip(outSec),
          const SizedBox(width: 4),
        ]),
        actions: [
          if (t.channel == null && canTraceForeign(t.target))
            IconButton(tooltip: l.traceRoute, icon: const Icon(Icons.route_outlined), onPressed: () => startTrace(context, t.target!, t.title)),
        ],
      ),
      body: Column(children: [
        Expanded(
          child: ListView.builder(
            controller: _scroll,
            reverse: true,
            padding: const EdgeInsets.all(12),
            itemCount: msgs.length,
            itemBuilder: (context, i) => _Bubble(msgs[msgs.length - 1 - i], showSender: t.channel != null),
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 8, 8),
            child: Row(children: [
              Expanded(
                child: TextField(
                  controller: _ctl,
                  minLines: 1,
                  maxLines: 4,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _send(store, t),
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(hintText: l.threadHint(t.title), hintMaxLines: 1, border: const OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(24))), contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10)),
                ),
              ),
              IconButton.filled(tooltip: l.sendTooltip, onPressed: () => _send(store, t), icon: const Icon(Icons.send)),
            ]),
          ),
        ),
      ]),
    );
  }

  void _send(Store store, Thread t) {
    final text = _ctl.text.trim();
    if (text.isEmpty) return;
    _ctl.clear();
    store.sendText(t, text);
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble(this.m, {required this.showSender});
  final ChatMessage m;
  final bool showSender;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = m.mine ? cs.primary.withValues(alpha: 0.25) : cs.surfaceContainerHigh;
    final l = context.l10n;
    final time = DateFormat.Hm(l.localeName).format(m.at);
    final deliveryIcon = switch (m.delivery) {
      p.Delivery.queued => const Icon(Icons.schedule, size: 13),
      p.Delivery.sent => const Icon(Icons.done, size: 13),
      p.Delivery.hopAcked => const Icon(Icons.done, size: 13),
      p.Delivery.delivered => const Icon(Icons.done_all, size: 13, color: Color(0xFF4CD964)),
      p.Delivery.stored => const Icon(Icons.inventory_2_outlined, size: 13, color: Color(0xFFFFC857)),
      p.Delivery.failed => const Icon(Icons.error_outline, size: 13, color: Colors.redAccent),
    };
    final delivery = Tooltip(message: m.delivery.localized(l), child: deliveryIcon);
    return Align(
      alignment: m.mine ? Alignment.centerRight : Alignment.centerLeft,
      child: GestureDetector(
        onTap: () => _details(context),
        child: Container(
        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.78),
        margin: const EdgeInsets.symmetric(vertical: 3),
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.only(topLeft: const Radius.circular(16), topRight: const Radius.circular(16), bottomLeft: Radius.circular(m.mine ? 16 : 4), bottomRight: Radius.circular(m.mine ? 4 : 16))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          if (showSender && !m.mine) Text(m.fromName.isNotEmpty ? m.fromName : (m.from?.short ?? ''), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: protoColor(m.from?.proto ?? p.Proto.unknown))),
          if (m.text.isNotEmpty) Text(m.text, style: const TextStyle(fontSize: 15)),
          const SizedBox(height: 4),
          // Wrap, not Row: localized meta (hops, error reason) may not fit.
          Wrap(spacing: 4, runSpacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Padding(padding: const EdgeInsets.only(right: 2), child: SecurityChip(m.security, dense: true)),
            if (!m.mine && m.rssiDbm != 0) Text('${l.dbm('${m.rssiDbm}')} · ${l.hopsCount(m.hops)}', style: Theme.of(context).textTheme.labelSmall),
            Text(time, style: Theme.of(context).textTheme.labelSmall),
            if (m.mine) delivery,
            if (m.mine && m.delivery == p.Delivery.failed) Text(errorText(l, m.reason), style: const TextStyle(fontSize: 10, color: Colors.redAccent)),
            if (!m.mine && (m.via.isNotEmpty || m.hops > 0)) const Icon(Icons.alt_route, size: 13),
          ]),
        ]),
      ),
      ),
    );
  }

  void _details(BuildContext context) {
    final store = context.read<Store>();
    final fromNode = m.from == null ? null : store.nodes[m.from!];
    final l = context.l10n;
    final path = m.mine
        ? null
        : (m.via.isEmpty ? (m.hops == 0 ? l.pathDirect : l.pathRelayUnknown(l.hopsCount(m.hops))) : l.pathVia(l.hopsCount(m.hops), m.via));
    final rows = <(String, String)>[
      (l.detailsFrom, m.mine ? l.me : '${m.fromName.isNotEmpty ? m.fromName : ''} ${m.from?.canonical ?? ''}'.trim()),
      if (path != null) (l.detailsPath, path),
      if (!m.mine && m.rssiDbm != 0) (l.detailsSignal, l.signalAtLastHop('${m.rssiDbm}')),
      (l.detailsSecurity, m.security.longLabel(l)),
      (l.detailsTime, DateFormat.yMd(l.localeName).add_Hms().format(m.at)),
      if (m.mine) (l.detailsDelivery, '${m.delivery.localized(l)}${m.reason != 0 ? ' (${errorText(l, m.reason)})' : ''}'),
      if (fromNode != null && fromNode.hasPosition) (l.detailsSenderPosition, '${fromNode.lat.toStringAsFixed(5)}, ${fromNode.lon.toStringAsFixed(5)}'),
    ];
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(m.text, style: const TextStyle(fontSize: 16)),
          const SizedBox(height: 12),
          for (final (k, v) in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: 120, child: Text(k, style: Theme.of(context).textTheme.bodySmall)),
                Expanded(child: SelectableText(v)),
              ]),
            ),
          if (!m.mine && canTraceForeign(m.from))
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: OutlinedButton.icon(
                onPressed: () {
                  final nav = Navigator.of(context);
                  nav.pop();
                  startTrace(nav.context, m.from!, m.fromName.isNotEmpty ? m.fromName : m.from!.short);
                },
                icon: const Icon(Icons.route_outlined),
                label: Text(l.traceToSender),
              ),
            ),
          if (!m.mine && m.from?.proto == p.Proto.everyMesh)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: OutlinedButton.icon(onPressed: () => store.trace(m.from!), icon: const Icon(Icons.route_outlined), label: Text(l.traceToSender)),
            ),
        ]),
      ),
    );
  }
}
