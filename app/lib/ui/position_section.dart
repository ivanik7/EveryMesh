import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../ble/link.dart';
import '../l10n/l10n.dart';
import '../protocol/companion.dart' as p;
import '../state/store.dart';

/// Meshtastic broadcast intervals offered in the menu, in minutes.
const positionIntervalPresetsMin = [5, 10, 15, 30, 60, 120];

/// Meshtastic position precision choices (bits), as the Meshtastic app
/// offers them: exact, then 19 (≈ 45 m) down to 10 (≈ 23 km).
const positionPrecisionPresets = [32, 19, 18, 17, 16, 15, 14, 13, 12, 11, 10];

/// "≈ 45 m", "≈ 2,9 km", or "Exact" for [bits] of Meshtastic precision.
String positionPrecisionDistance(AppLocalizations l, int bits) {
  final m = p.positionPrecisionMeters(bits);
  if (m == null) return l.posPrecisionExact;
  if (m < 1000) return l.posMeters('${m.floor()}');
  return l.posKm(NumberFormat('0.#', l.localeName).format(m / 1000));
}

/// Settings → Position: the phone position source (SET_POSITION from the
/// phone, kept on the phone) and how the node shares it (GET/SET_POSITION_CFG:
/// Meshtastic broadcast with interval and precision, MeshCore adverts).
class PositionSection extends StatefulWidget {
  const PositionSection({super.key, this.initiallyExpanded = false});
  final bool initiallyExpanded;
  @override
  State<PositionSection> createState() => _PositionSectionState();
}

class _PositionSectionState extends State<PositionSection> {
  /// The values being edited; null until POSITION_CFG arrives.
  p.PositionConfig? _cfg;
  bool _loading = false, _saving = false;
  String? _loadError;
  bool? _answerOk;
  String? _answerText;

  @override
  void initState() {
    super.initState();
    if (widget.initiallyExpanded) WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  String _err(AppLocalizations l, int code, String text) => text.isEmpty ? errorText(l, code) : '${errorText(l, code)}: $text';

  Future<void> _load() async {
    final store = context.read<Store>();
    final l = context.l10n;
    if (!mounted || store.link.state != LinkState.connected) return;
    setState(() {
      _loading = true;
      _loadError = null;
      _answerOk = null;
      _answerText = null;
    });
    try {
      final r = await store.loadPositionCfg();
      if (!mounted) return;
      setState(() {
        switch (r) {
          case p.PositionConfigResponse(:final config):
            _cfg = config.copy();
          case p.ErrorResponse(:final code, :final text):
            _loadError = l.posLoadFailed(_err(l, code, text));
          default:
            break;
        }
      });
    } catch (e) {
      if (mounted) setState(() => _loadError = l.posLoadFailed(e is TimeoutException ? l.radioTimeout : '$e'));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _save(Store store, p.PositionConfig c) async {
    final l = context.l10n;
    setState(() {
      _saving = true;
      _answerOk = null;
      _answerText = null;
    });
    try {
      final r = await store.savePositionCfg(c.copy());
      if (!mounted) return;
      setState(() {
        switch (r) {
          case p.PositionConfigResponse(:final config):
            _cfg = config.copy();
            _answerOk = true;
            _answerText = l.posAnswerOk;
          case p.ErrorResponse(:final code, :final text):
            _answerOk = false;
            _answerText = l.radioAnswerError(_err(l, code, text));
          default:
            break;
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _answerOk = false;
          _answerText = e is TimeoutException ? l.radioTimeout : l.radioNoAnswer('$e');
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<int?> _askMinutes(int current) async {
    final l = context.l10n;
    final ctl = TextEditingController(text: '$current');
    final key = GlobalKey<FormState>();
    int? parse(String? v) {
      final n = int.tryParse((v ?? '').trim());
      return n != null && n >= 1 && n <= 0xFFFFFFFF ~/ 60 ? n : null;
    }

    final out = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l.posIntervalCustomTitle),
        content: Form(
          key: key,
          child: TextFormField(
            controller: ctl,
            autofocus: true,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            validator: (v) => parse(v) == null ? l.posIntervalInvalid : null,
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l.cancel)),
          FilledButton(
            onPressed: () {
              if (key.currentState?.validate() ?? false) Navigator.pop(ctx, parse(ctl.text));
            },
            child: Text(l.ok),
          ),
        ],
      ),
    );
    ctl.dispose();
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<Store>();
    final l = context.l10n;
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final connected = store.link.state == LinkState.connected;
    final c = _cfg;
    final sent = store.lastSentPosition;

    String sentText() {
      if (sent == null) return l.posNotSentYet;
      final now = DateTime.now();
      final at = sent.at;
      final sameDay = at.year == now.year && at.month == now.month && at.day == now.day;
      final time = (sameDay ? DateFormat.Hm(l.localeName) : DateFormat.yMd(l.localeName).add_Hm()).format(at);
      return l.posLastSent(sent.lat.toStringAsFixed(5), sent.lon.toStringAsFixed(5), time);
    }

    Widget nodePart() {
      if (!connected) return Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(l.notConnected));
      if (c == null) {
        if (_loadError != null && !_loading) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(children: [
              Expanded(child: Text(_loadError!, style: tt.bodyMedium?.copyWith(color: cs.error))),
              IconButton(tooltip: l.radioReload, icon: const Icon(Icons.refresh), onPressed: _load),
            ]),
          );
        }
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Row(children: [
            const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: 12),
            Expanded(child: Text(l.posLoading)),
          ]),
        );
      }
      final minutes = c.mtIntervalS ~/ 60;
      final intervalItems = {...positionIntervalPresetsMin, if (c.mtIntervalS % 60 == 0 && minutes >= 1) minutes}.toList()..sort();
      final intervalValue = c.mtIntervalS % 60 == 0 && minutes >= 1 ? minutes : null;
      final precisionItems = [...positionPrecisionPresets, if (!positionPrecisionPresets.contains(c.mtPrecisionBits)) c.mtPrecisionBits];
      final needsPhone = (c.mtBroadcast || c.mcShare) && !store.sharePosition;
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(l.posNodeSettings, style: tt.labelLarge),
        if (needsPhone)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.info_outline, size: 18, color: cs.tertiary),
              const SizedBox(width: 8),
              Expanded(child: Text(l.posNeedsPhone(l.posPhoneSwitch), style: tt.bodySmall?.copyWith(color: cs.tertiary))),
            ]),
          ),
        const SizedBox(height: 4),
        Text('Meshtastic', style: tt.titleSmall),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(l.posMtBroadcast),
          subtitle: Text(l.posMtBroadcastHint),
          value: c.mtBroadcast,
          onChanged: (v) => setState(() => c.mtBroadcast = v),
        ),
        DropdownButtonFormField<int>(
          key: ValueKey('interval-${c.mtIntervalS}'),
          initialValue: intervalValue,
          isExpanded: true,
          decoration: InputDecoration(labelText: l.posMtInterval, helperText: intervalValue == null ? l.seconds('${c.mtIntervalS}') : null),
          items: [
            for (final m in intervalItems) DropdownMenuItem(value: m, child: Text(l.posMinutes('$m'))),
            DropdownMenuItem(value: -1, child: Text(l.posIntervalCustom)),
          ],
          onChanged: c.mtBroadcast
              ? (v) async {
                  if (v == null) return;
                  if (v == -1) {
                    final m = await _askMinutes(minutes < 1 ? 1 : minutes);
                    if (!mounted) return;
                    setState(() {
                      if (m != null) c.mtIntervalS = m * 60;
                    });
                  } else {
                    setState(() => c.mtIntervalS = v * 60);
                  }
                }
              : null,
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<int>(
          key: ValueKey('precision-${c.mtPrecisionBits}'),
          initialValue: c.mtPrecisionBits,
          isExpanded: true,
          decoration: InputDecoration(labelText: l.posPrecision, helperText: l.posPrecisionHint, helperMaxLines: 3),
          items: [
            for (final b in precisionItems)
              DropdownMenuItem(value: b, child: Text(l.posPrecisionItem(positionPrecisionDistance(l, b), '$b'), overflow: TextOverflow.ellipsis)),
          ],
          onChanged: c.mtBroadcast ? (v) => setState(() => c.mtPrecisionBits = v ?? c.mtPrecisionBits) : null,
        ),
        const SizedBox(height: 12),
        Text('MeshCore', style: tt.titleSmall),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(l.posMcShare),
          subtitle: Text(l.posMcShareHint),
          value: c.mcShare,
          onChanged: (v) => setState(() => c.mcShare = v),
        ),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          FilledButton.icon(
            onPressed: _saving ? null : () => _save(store, c),
            icon: _saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.save_outlined),
            label: Text(l.posSave),
          ),
          IconButton(tooltip: l.radioReload, icon: const Icon(Icons.refresh), onPressed: _loading || _saving ? null : _load),
        ]),
        if (_answerText != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(_answerOk == true ? Icons.check_circle_outline : Icons.error_outline, size: 18, color: _answerOk == true ? cs.primary : cs.error),
              const SizedBox(width: 8),
              Expanded(child: Text(_answerText!, style: tt.bodyMedium?.copyWith(color: _answerOk == true ? cs.primary : cs.error))),
            ]),
          ),
      ]);
    }

    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      childrenPadding: const EdgeInsets.only(bottom: 8),
      initiallyExpanded: widget.initiallyExpanded,
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      leading: const Icon(Icons.location_on_outlined),
      title: Text(l.posSection, style: tt.titleMedium),
      subtitle: Text(l.posSectionHint, style: tt.bodySmall),
      onExpansionChanged: (open) {
        if (open) _load();
      },
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          secondary: const Icon(Icons.my_location),
          title: Text(l.posPhoneSwitch),
          subtitle: Text(l.posPhoneHint),
          value: store.sharePosition,
          onChanged: (v) => store.setSharePosition(v),
        ),
        if (store.sharePosition) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(sentText(), style: tt.bodySmall)),
        const Divider(height: 16),
        nodePart(),
      ],
    );
  }
}
