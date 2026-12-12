import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../ble/link.dart';
import '../l10n/l10n.dart';
import '../protocol/companion.dart' as p;
import '../state/store.dart';

/// Settings → Repeater: relaying on/off per network and the relay delays
/// (MeshCore `txdelay` / `direct.txdelay` like the stock repeater, Meshtastic
/// contention-window multiplier). Loads with GET_REPEAT when opened, saves
/// with SET_REPEAT.
class RepeaterSection extends StatefulWidget {
  const RepeaterSection({super.key, this.initiallyExpanded = false});
  final bool initiallyExpanded;
  @override
  State<RepeaterSection> createState() => _RepeaterSectionState();
}

class _RepeaterSectionState extends State<RepeaterSection> {
  /// The values being edited; null until REPEAT arrives.
  p.RepeatConfig? _cfg;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    if (widget.initiallyExpanded) WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  void _load() {
    if (!mounted) return;
    setState(() => _cfg = null);
    context.read<Store>().requestRepeat();
  }

  Future<void> _save(Store store, p.RepeatConfig c) async {
    final l = context.l10n;
    setState(() => _saving = true);
    try {
      await store.saveRepeat(c.copy());
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l.repeatSaved)));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l.failedWithError('$e'))));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<Store>();
    final l = context.l10n;
    final tt = Theme.of(context).textTheme;
    final connected = store.link.state == LinkState.connected;
    final rep = store.repeat;
    if (_cfg == null && rep != null) _cfg = rep.config.copy();
    final c = _cfg;
    final fmt = NumberFormat('0.0', l.localeName);
    String x100(int v) => fmt.format(v / 100);

    Widget slider({required String label, required String hint, required int value, required double min, required double max, required ValueChanged<int> onChanged}) {
      final v = (value / 100).clamp(min, max).toDouble();
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label),
        Slider(
          value: v,
          min: min,
          max: max,
          divisions: ((max - min) * 10).round(),
          label: fmt.format(v),
          onChanged: connected ? (d) => setState(() => onChanged((d * 10).round() * 10)) : null,
        ),
        Text(hint, style: tt.bodySmall),
        const SizedBox(height: 12),
      ]);
    }

    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      childrenPadding: const EdgeInsets.only(bottom: 8),
      initiallyExpanded: widget.initiallyExpanded,
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      leading: const Icon(Icons.cell_tower),
      title: Text(l.repeaterSection, style: tt.titleMedium),
      subtitle: Text(l.repeaterHint, style: tt.bodySmall),
      onExpansionChanged: (open) {
        if (open) _load();
      },
      children: [
        if (!connected)
          Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(l.notConnected))
        else if (c == null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Row(children: [
              const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
              const SizedBox(width: 12),
              Expanded(child: Text(l.repeatLoading)),
            ]),
          )
        else ...[
          if (rep != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(children: [
                const Icon(Icons.bar_chart, size: 18),
                const SizedBox(width: 8),
                Expanded(child: Text(l.repeatStats('${rep.relaysSent}', '${rep.dropped}', '${rep.airtimePermille}'), style: tt.bodyMedium)),
                IconButton(tooltip: l.refresh, icon: const Icon(Icons.refresh), onPressed: () => store.requestRepeat()),
              ]),
            ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(l.repeatMeshtastic),
            value: c.meshtastic,
            onChanged: (v) => setState(() => c.meshtastic = v),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(l.repeatMeshCore),
            value: c.meshCore,
            onChanged: (v) => setState(() => c.meshCore = v),
          ),
          const SizedBox(height: 8),
          slider(label: l.repeatMcTxDelay(x100(c.mcTxDelayX100)), hint: l.repeatMcTxDelayHint, value: c.mcTxDelayX100, min: 0, max: 2, onChanged: (v) => c.mcTxDelayX100 = v),
          slider(label: l.repeatMcDirectTxDelay(x100(c.mcDirectTxDelayX100)), hint: l.repeatMcDirectTxDelayHint, value: c.mcDirectTxDelayX100, min: 0, max: 2, onChanged: (v) => c.mcDirectTxDelayX100 = v),
          Text(l.repeatDelayNote, style: tt.bodySmall?.copyWith(fontStyle: FontStyle.italic)),
          const SizedBox(height: 16),
          slider(label: l.repeatMtDelay(x100(c.mtDelayX100)), hint: l.repeatMtDelayHint, value: c.mtDelayX100, min: 0.5, max: 3, onChanged: (v) => c.mtDelayX100 = v),
          Wrap(spacing: 8, runSpacing: 8, children: [
            OutlinedButton.icon(
              onPressed: () => setState(() {
                final d = p.RepeatConfig();
                c
                  ..mcTxDelayX100 = d.mcTxDelayX100
                  ..mcDirectTxDelayX100 = d.mcDirectTxDelayX100
                  ..mtDelayX100 = d.mtDelayX100;
              }),
              icon: const Icon(Icons.restart_alt),
              label: Text(l.repeatDefaults),
            ),
            FilledButton.icon(
              onPressed: _saving ? null : () => _save(store, c),
              icon: const Icon(Icons.save_outlined),
              label: Text(l.repeatSave),
            ),
          ]),
        ],
      ],
    );
  }
}
