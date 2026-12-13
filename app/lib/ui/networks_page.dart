import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../protocol/companion.dart' as p;
import '../state/store.dart';
import 'widgets.dart';

class NetworksPage extends StatelessWidget {
  const NetworksPage({super.key});

  @override
  Widget build(BuildContext context) {
    final store = context.watch<Store>();
    final mode = store.status?.mode ?? p.Mode.scan;
    final networks = store.visibleNetworks;
    final l = context.l10n;
    final scan = p.Mode.scan.localized(l);
    final connected = store.link.state.name == 'connected';
    return ListView(padding: const EdgeInsets.all(12), children: [
      Text(l.networksHeard, style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 8),
      if (networks.isEmpty) Padding(padding: const EdgeInsets.all(12), child: Text(l.networksNothing(scan))),
      for (final n in networks)
        Card(
          child: ListTile(
            leading: ProtoBadge(n.proto),
            title: Text('${n.name}  ·  ${n.proto.localized(l)}', overflow: TextOverflow.ellipsis),
            subtitle: Text(l.networkSubtitle(l.nodesCount(n.nodes), l.framesCount(n.frames), agoLong(l, n.lastSeenS))),
            trailing: n.rssiDbm != 0 ? Column(mainAxisAlignment: MainAxisAlignment.center, children: [SignalBars(n.rssiDbm, color: protoColor(n.proto)), Text('${n.rssiDbm}', style: Theme.of(context).textTheme.labelSmall)]) : null,
          ),
        ),
      const SizedBox(height: 20),
      Text(l.radioMode, style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 4),
      Text(l.radioModeHint(scan), style: Theme.of(context).textTheme.bodySmall),
      const SizedBox(height: 8),
      RadioGroup<p.Mode>(
        groupValue: mode,
        onChanged: connected ? (v) => store.setMode(v!) : (_) {},
        child: Column(children: [
          for (final m in p.Mode.offered)
            RadioListTile<p.Mode>(
              value: m,
              enabled: connected,
              title: Text(m.localized(l)),
              subtitle: Text(m.description(l)),
            ),
        ]),
      ),
      const SizedBox(height: 12),
      Wrap(spacing: 8, runSpacing: 4, children: [
        OutlinedButton.icon(onPressed: connected ? store.announce : null, icon: const Icon(Icons.campaign_outlined), label: Text(l.announceNow)),
        OutlinedButton.icon(onPressed: connected ? store.refresh : null, icon: const Icon(Icons.refresh), label: Text(l.refresh)),
      ]),
      const SizedBox(height: 20),
      Text(l.securityBoundary, style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 4),
      Text(l.securityBoundaryBody, style: const TextStyle(fontSize: 13)),
    ]);
  }
}
