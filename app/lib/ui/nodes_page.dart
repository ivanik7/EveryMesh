import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../protocol/companion.dart' as p;
import '../state/store.dart';
import 'thread_page.dart';
import 'trace_ui.dart';
import 'widgets.dart';

class NodesPage extends StatelessWidget {
  const NodesPage({super.key});

  @override
  Widget build(BuildContext context) {
    final store = context.watch<Store>();
    final nodes = store.sortedNodes;
    if (nodes.isEmpty) {
      return EmptyHint(Icons.hub_outlined, context.l10n.nodesEmptyTitle, context.l10n.nodesEmptyBody);
    }
    return RefreshIndicator(
      onRefresh: store.refresh,
      child: ListView.separated(
        itemCount: nodes.length,
        separatorBuilder: (_, _) => const Divider(height: 1),
        itemBuilder: (context, i) => NodeTile(nodes[i]),
      ),
    );
  }
}

class NodeTile extends StatelessWidget {
  const NodeTile(this.n, {super.key});
  final p.NodeEntry n;

  @override
  Widget build(BuildContext context) {
    final c = protoColor(n.proto);
    final l = context.l10n;
    return ListTile(
      leading: ProtoBadge(n.proto),
      title: Row(children: [
        Flexible(child: Text(n.name, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600))),
        if (n.anchor) const Padding(padding: EdgeInsets.only(left: 6), child: Icon(Icons.anchor, size: 15)),
        if (n.sleeping) const Padding(padding: EdgeInsets.only(left: 6), child: Icon(Icons.bedtime, size: 15)),
      ]),
      subtitle: Text('${n.proto.localized(l)} · ${n.id.short} · ${n.rssiDbm != 0 ? l.dbm('${n.rssiDbm}') : l.hopsCount(n.hops)} · ${agoShort(l, n.lastSeenS)}', maxLines: 2, overflow: TextOverflow.ellipsis),
      trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
        SignalBars(n.rssiDbm, color: c),
        const SizedBox(height: 4),
        SecurityChip(n.security, dense: true),
      ]),
      onTap: () => showModalBottomSheet(context: context, showDragHandle: true, isScrollControlled: true, useSafeArea: true, builder: (_) => NodeSheet(n)),
      onLongPress: canTraceForeign(n.id) ? () => startTrace(context, n.id, n.name.isNotEmpty ? n.name : n.id.short) : null,
    );
  }
}

class NodeSheet extends StatelessWidget {
  const NodeSheet(this.n, {super.key});
  final p.NodeEntry n;

  @override
  Widget build(BuildContext context) {
    final store = context.read<Store>();
    final l = context.l10n;
    final rows = <(String, String)>[
      (l.rowNetwork, n.proto.localized(l)),
      (l.rowIdentity, n.id.canonical),
      if (n.rssiDbm != 0) (l.rowSignal, l.signalWithSnr('${n.rssiDbm}', (n.snrQ / 4).toStringAsFixed(1))),
      (l.rowHops, '${n.hops}'),
      (l.rowRole, n.anchor ? l.nodeRoleAnchor : (n.sleeping ? l.nodeRoleLeafAsleep : l.nodeRoleNode)),
      (l.rowSecurity, n.proto == p.Proto.everyMesh ? n.security.longLabel(l) : (n.security == p.Security.none ? l.noMessageYet : n.security.longLabel(l))),
      (l.rowLastHeard, agoLong(l, n.lastSeenS)),
      if (n.hasPosition) (l.rowPosition, '${n.lat.toStringAsFixed(5)}, ${n.lon.toStringAsFixed(5)}'),
    ];
    final trace = context.watch<Store>().traces[n.id];
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 24 + MediaQuery.of(context).viewInsets.bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          ProtoBadge(n.proto, size: 48),
          const SizedBox(width: 12),
          Expanded(child: Text(n.name, style: Theme.of(context).textTheme.titleLarge)),
          SecurityChip(n.security),
        ]),
        const SizedBox(height: 16),
        for (final (k, v) in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 110, child: Text(k, style: Theme.of(context).textTheme.bodySmall)),
              Expanded(child: SelectableText(v)),
            ]),
          ),
        const SizedBox(height: 16),
        Row(children: [
          Expanded(
            child: FilledButton.icon(
              onPressed: () {
                final t = store.threadForNode(n);
                Navigator.pop(context);
                Navigator.push(context, MaterialPageRoute(builder: (_) => ThreadPage(t.key)));
              },
              icon: const Icon(Icons.chat_bubble_outline),
              label: Text(n.proto == p.Proto.everyMesh ? l.messageE2e : l.messageOn(n.proto.localized(l)), overflow: TextOverflow.ellipsis),
            ),
          ),
        ]),
        if (n.proto == p.Proto.everyMesh) ...[
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: OutlinedButton.icon(onPressed: () => context.read<Store>().trace(n.id), icon: const Icon(Icons.route_outlined), label: Text(l.traceRoute))),
          ]),
          if (trace != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                trace.reached
                    ? (trace.hops.isEmpty ? l.traceDirect('${trace.rttMs}') : l.traceVia([l.me, ...trace.hops.map((h) => context.read<Store>().nodes[h]?.name ?? h.short), n.name].join(' > '), '${trace.rttMs}'))
                    : l.traceNoAnswer,
                style: TextStyle(color: trace.reached ? kStar : Colors.orangeAccent),
              ),
            ),
        ],
        if (canTraceForeign(n.id)) ...[
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () {
                  final nav = Navigator.of(context);
                  final ctx = nav.context;
                  nav.pop();
                  startTrace(ctx, n.id, n.name.isNotEmpty ? n.name : n.id.short);
                },
                icon: const Icon(Icons.route_outlined),
                label: Text(l.traceRoute),
              ),
            ),
          ]),
        ],
        if (n.proto != p.Proto.everyMesh)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(l.repliesGoOut(n.proto.localized(l), n.security.longLabel(l).toLowerCase()), style: Theme.of(context).textTheme.bodySmall),
          ),
      ]),
    );
  }
}
