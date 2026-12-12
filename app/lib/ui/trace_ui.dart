import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../ble/link.dart';
import '../l10n/l10n.dart';
import '../protocol/companion.dart' as p;
import '../protocol/trace_path.dart' as tp;
import '../state/store.dart';

/// Whether [id] can be traced with the Meshtastic / MeshCore trace flow.
bool canTraceForeign(p.NodeId? id) => id != null && !id.isBroadcast && (id.proto == p.Proto.meshtastic || id.proto == p.Proto.meshCore);

/// Trace button action for a Meshtastic node or a MeshCore node / contact:
/// (MeshCore) edit the route → progress dialog → result sheet.
Future<void> startTrace(BuildContext context, p.NodeId target, String name) async {
  final store = context.read<Store>();
  final l = context.l10n;
  if (store.link.state != LinkState.connected) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l.traceNeedsLink)));
    return;
  }
  final p.Request req;
  if (target.proto == p.Proto.meshtastic) {
    req = p.Trace(target);
  } else {
    final path = await showDialog<List<int>>(context: context, builder: (_) => _PathDialog(target: target, name: name));
    if (path == null) return;
    req = p.TracePath(path);
  }
  if (!context.mounted) return;
  final result = store.runTrace(req, target);
  var cancelled = false;
  final dialog = showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => PopScope(
      canPop: false,
      child: AlertDialog(
        title: Text(l.traceTitle(name)),
        content: Row(children: [
          const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 3)),
          const SizedBox(width: 16),
          Expanded(child: Text(l.traceWaiting)),
        ]),
        actions: [
          TextButton(
            onPressed: () {
              cancelled = true;
              store.cancelTrace();
              Navigator.pop(ctx);
            },
            child: Text(l.cancel),
          ),
        ],
      ),
    ),
  );
  final r = await result;
  if (cancelled || !context.mounted) return;
  Navigator.of(context, rootNavigator: true).pop();
  await dialog;
  if (!context.mounted) return;
  await showModalBottomSheet(context: context, showDragHandle: true, isScrollControlled: true, useSafeArea: true, builder: (_) => TraceResultSheet(name: name, target: target, result: r));
}

class _PathDialog extends StatefulWidget {
  const _PathDialog({required this.target, required this.name});
  final p.NodeId target;
  final String name;
  @override
  State<_PathDialog> createState() => _PathDialogState();
}

class _PathDialogState extends State<_PathDialog> {
  late final TextEditingController _ctl;
  late final List<int> _via;
  String? _error;

  @override
  void initState() {
    super.initState();
    final store = context.read<Store>();
    _via = store.lastViaOf(widget.target);
    _ctl = TextEditingController(text: tp.formatHashPath(store.suggestedTracePath(widget.target)));
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  void _submit() {
    final path = tp.parseHashPath(_ctl.text);
    if (path == null) {
      setState(() => _error = context.l10n.tracePathInvalid);
      return;
    }
    Navigator.pop(context, path);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final small = Theme.of(context).textTheme.bodySmall;
    return AlertDialog(
      title: Text(l.traceTitle(widget.name)),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(l.tracePathHint, style: small),
          const SizedBox(height: 12),
          TextField(
            controller: _ctl,
            autofocus: true,
            autocorrect: false,
            enableSuggestions: false,
            style: const TextStyle(fontFamily: 'monospace'),
            decoration: InputDecoration(labelText: l.tracePathLabel, errorText: _error, errorMaxLines: 3, border: const OutlineInputBorder()),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: 8),
          Text(_via.isEmpty ? l.tracePathDirect : l.tracePathFromVia(tp.formatHashPath(_via)), style: small),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l.cancel)),
        FilledButton.icon(onPressed: _submit, icon: const Icon(Icons.route_outlined), label: Text(l.traceStart)),
      ],
    );
  }
}

/// Hops there (and back, for Meshtastic) with SNR, plus round-trip time.
class TraceResultSheet extends StatelessWidget {
  const TraceResultSheet({super.key, required this.name, required this.target, required this.result});
  final String name;
  final p.NodeId target;
  /// Null = timed out in the app.
  final p.TraceResultResponse? result;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final store = context.read<Store>();
    final r = result;
    final tt = Theme.of(context).textTheme;
    final reached = r != null && r.reached;
    final snrFmt = NumberFormat('0.##', l.localeName);
    String snr(p.TraceHop h) => h.snrKnown ? l.traceSnr(snrFmt.format(h.snrDb)) : l.traceSnr('?');

    Widget hops(String title, List<p.TraceHop> list, IconData icon) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.only(top: 12, bottom: 4), child: Text(title, style: tt.titleSmall)),
          if (list.isEmpty)
            Text(l.traceNoRelays, style: tt.bodyMedium)
          else
            for (var i = 0; i < list.length; i++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(children: [
                  Icon(icon, size: 16),
                  const SizedBox(width: 6),
                  SizedBox(width: 22, child: Text('${i + 1}.', style: tt.bodySmall)),
                  Expanded(child: Text(store.hopName(list[i].id), overflow: TextOverflow.ellipsis)),
                  const SizedBox(width: 8),
                  Text(snr(list[i]), style: tt.bodySmall?.copyWith(color: list[i].snrKnown ? null : Colors.orangeAccent)),
                ]),
              ),
        ]);

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(reached ? Icons.route : Icons.portable_wifi_off, color: reached ? Colors.green : Colors.orangeAccent),
          const SizedBox(width: 10),
          Expanded(child: Text(l.traceTitle(name), style: tt.titleLarge)),
        ]),
        const SizedBox(height: 8),
        if (!reached) ...[
          Text(l.traceNoReply, style: tt.titleMedium?.copyWith(color: Colors.orangeAccent)),
          const SizedBox(height: 4),
          Text(l.traceNoReplyHint, style: tt.bodySmall),
        ] else ...[
          Text(l.traceRtt('${r.rttMs}'), style: tt.titleMedium),
          hops(l.traceTowards, r.towards, Icons.arrow_forward),
          if (r.proto == p.Proto.meshtastic) hops(l.traceBack, r.back, Icons.arrow_back),
        ],
      ]),
    );
  }
}
