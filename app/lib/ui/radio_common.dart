import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../ble/link.dart';
import '../l10n/l10n.dart';
import '../protocol/companion.dart' as p;
import '../protocol/radio_tables.dart';
import '../state/store.dart';

/// Random key bytes for a PSK / channel secret.
Uint8List randomKey(int n) {
  final r = Random.secure();
  return Uint8List.fromList(List.generate(n, (_) => r.nextInt(256)));
}

/// Dropdown items for [values], plus [current] when the node reported a
/// value outside the list (so the field never asserts).
List<DropdownMenuItem<int>> intItems(List<int> values, int current, String Function(int) label) => [
  for (final v in values)
    DropdownMenuItem(
      value: v,
      child: Text(label(v), overflow: TextOverflow.ellipsis),
    ),
  if (!values.contains(current))
    DropdownMenuItem(
      value: current,
      child: Text(label(current), overflow: TextOverflow.ellipsis),
    ),
];

/// Validator for a frequency field in MHz; [allowAuto] accepts empty / 0.
String? Function(String?) mhzValidator(AppLocalizations l, {bool allowAuto = false}) => (v) {
  final k = parseMhzToKhz(v ?? '');
  if (k == null) return l.radioFreqInvalid;
  if (k == 0 && allowAuto) return null;
  if (k < freqMinKhz || k > freqMaxKhz) return l.radioFreqInvalid;
  return null;
};

/// Shared load / save logic of the two radio screens: GET_RADIO when opened,
/// SET_RADIO with the whole RadioConfig where only this screen's network is
/// replaced (the other network keeps the values the node reported last).
abstract class RadioPageState<T extends StatefulWidget> extends State<T> {
  final formKey = GlobalKey<FormState>();

  /// The node's last RADIO (this screen edits a copy of its own half).
  p.RadioConfig? node;
  bool loading = false, saving = false;
  String? loadError;

  /// Result of the last save: true = applied, false = error, null = none.
  bool? answerOk;
  String? answerText;

  String title(AppLocalizations l);

  /// Fill the editors from [c] (after load / save).
  void fillFrom(p.RadioConfig c);

  /// Write this screen's edits into [out] (controllers are already valid).
  void writeTo(p.RadioConfig out);

  /// Extra checks outside the form fields; returns an error text or null.
  String? extraCheck(AppLocalizations l) => null;

  List<Widget> buildFields(BuildContext context);

  /// Optional block under the node's answer (e.g. effective frequency).
  Widget? buildNodeReport(BuildContext context) => null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => load());
  }

  Future<void> load() async {
    final store = context.read<Store>();
    final l = context.l10n;
    if (store.link.state != LinkState.connected) return;
    setState(() {
      loading = true;
      loadError = null;
    });
    try {
      final r = await store.loadRadio();
      if (!mounted) return;
      setState(() {
        switch (r) {
          case p.RadioResponse(:final config):
            node = config.copy();
            fillFrom(config);
            answerOk = null;
          case p.ErrorResponse(:final code, :final text):
            loadError = l.radioLoadFailed(text.isEmpty ? errorText(l, code) : '${errorText(l, code)}: $text');
          default:
            break;
        }
      });
    } catch (e) {
      if (mounted) setState(() => loadError = l.radioLoadFailed(e is TimeoutException ? l.radioTimeout : '$e'));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  /// The config SET_RADIO would send now, or null when a field is invalid.
  p.RadioConfig? pending() {
    final base = node;
    if (base == null) return null;
    final out = base.copy();
    try {
      writeTo(out);
    } catch (_) {
      return null;
    }
    return out;
  }

  bool get dirty {
    final n = node;
    final c = pending();
    return n != null && (c == null || mtForWire(c.meshtastic) != mtForWire(n.meshtastic) || c.meshCore != n.meshCore);
  }

  Future<void> save() async {
    final l = context.l10n;
    final store = context.read<Store>();
    final messenger = ScaffoldMessenger.of(context);
    if (!(formKey.currentState?.validate() ?? false)) {
      messenger.showSnackBar(SnackBar(content: Text(l.radioFixErrors)));
      return;
    }
    final extra = extraCheck(l);
    if (extra != null) {
      messenger.showSnackBar(SnackBar(content: Text(extra)));
      return;
    }
    // Keep the other network as the node reported it most recently.
    final latest = store.radio ?? node;
    if (latest == null) return;
    final out = latest.copy();
    writeTo(out);
    final len = setRadioFrameLen(out);
    if (len > p.maxFrameLen) {
      messenger.showSnackBar(SnackBar(content: Text(l.radioTooLarge('$len', '${p.maxFrameLen}'))));
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.warning_amber_rounded),
        title: Text(l.radioConfirmTitle),
        content: Text(l.radioConfirmBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l.cancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(l.radioApply)),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => saving = true);
    try {
      final r = await store.saveRadio(out);
      if (!mounted) return;
      setState(() {
        switch (r) {
          case p.RadioResponse(:final config):
            node = config.copy();
            fillFrom(config);
            answerOk = true;
            answerText = l.radioAnswerOk;
          case p.ErrorResponse(:final code, :final text):
            answerOk = false;
            answerText = l.radioAnswerError(text.isEmpty ? errorText(l, code) : '${errorText(l, code)}: $text');
          default:
            break;
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          answerOk = false;
          answerText = e is TimeoutException ? l.radioTimeout : l.radioNoAnswer('$e');
        });
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final store = context.watch<Store>();
    final connected = store.link.state == LinkState.connected;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    Widget body;
    if (!connected) {
      body = Center(
        child: Padding(padding: const EdgeInsets.all(24), child: Text(l.notConnected)),
      );
    } else if (node == null && (loading || loadError == null)) {
      body = Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: 12),
            Flexible(child: Text(l.radioLoading)),
          ],
        ),
      );
    } else if (node == null) {
      body = ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(loadError!, style: TextStyle(color: cs.error)),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(onPressed: load, icon: const Icon(Icons.refresh), label: Text(l.radioReload)),
          ),
        ],
      );
    } else {
      final report = buildNodeReport(context);
      body = Form(
        key: formKey,
        // A Column (not a lazy ListView) so every field stays mounted and
        // is validated on save, even when scrolled out of view.
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Card(
                color: cs.errorContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.warning_amber_rounded, color: cs.onErrorContainer),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(l.radioWarning, style: tt.bodyMedium?.copyWith(color: cs.onErrorContainer)),
                      ),
                    ],
                  ),
                ),
              ),
              if (loadError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(loadError!, style: TextStyle(color: cs.error)),
                ),
              if (report != null) Padding(padding: const EdgeInsets.only(top: 8), child: report),
              if (answerText != null)
                Card(
                  color: answerOk == true ? cs.secondaryContainer : cs.errorContainer,
                  child: ListTile(leading: Icon(answerOk == true ? Icons.check_circle_outline : Icons.error_outline), title: Text(answerText!)),
                ),
              const SizedBox(height: 8),
              ...buildFields(context),
              const SizedBox(height: 24),
              if (dirty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(l.radioUnsaved, style: tt.bodySmall?.copyWith(color: cs.tertiary)),
                ),
              FilledButton.icon(
                onPressed: saving ? null : save,
                icon: saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.save_outlined),
                label: Text(l.radioSave),
              ),
            ],
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(title(l)),
        actions: [IconButton(tooltip: l.radioReload, onPressed: connected && !loading && !saving ? load : null, icon: const Icon(Icons.refresh))],
      ),
      body: body,
    );
  }
}

/// Section header inside a radio screen.
class RadioSectionTitle extends StatelessWidget {
  const RadioSectionTitle(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 8),
    child: Text(text, style: Theme.of(context).textTheme.titleMedium),
  );
}
