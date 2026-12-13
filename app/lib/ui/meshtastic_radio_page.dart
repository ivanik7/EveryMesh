import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../protocol/companion.dart' as p;
import '../protocol/radio_tables.dart';
import '../state/store.dart';
import 'preset_list_page.dart';
import 'radio_common.dart';

enum PskKind { defaultKey, none, custom }

/// Settings → Meshtastic network: LoRa config + primary channel, like the
/// official Meshtastic app (region, modem preset or custom BW/SF/CR, slot,
/// override frequency, power, hop limit, channel name and PSK).
class MeshtasticRadioPage extends StatefulWidget {
  const MeshtasticRadioPage({super.key});
  @override
  State<MeshtasticRadioPage> createState() => _MeshtasticRadioPageState();
}

class _MeshtasticRadioPageState extends RadioPageState<MeshtasticRadioPage> {
  /// Non-text values being edited.
  p.MeshtasticRadio _m = p.MeshtasticRadio();
  PskKind _pskKind = PskKind.defaultKey;
  final _channelNum = TextEditingController();
  final _override = TextEditingController();
  final _name = TextEditingController();
  final _psk = TextEditingController();

  @override
  void dispose() {
    for (final c in [_channelNum, _override, _name, _psk]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  String title(AppLocalizations l) => l.radioMtTitle;

  @override
  void fillFrom(p.RadioConfig c) {
    _m = c.meshtastic.copy();
    _channelNum.text = '${_m.channelNum}';
    _override.text = _m.overrideFreqKhz == 0 ? '' : mhzLabel(_m.overrideFreqKhz);
    _name.text = _m.channelName;
    final psk = _m.psk;
    if (psk.isEmpty) {
      _pskKind = PskKind.none;
      _psk.text = '';
    } else if (psk.length == 1 && psk[0] == 1) {
      _pskKind = PskKind.defaultKey;
      _psk.text = '';
    } else {
      _pskKind = PskKind.custom;
      _psk.text = base64.encode(psk);
    }
  }

  @override
  void writeTo(p.RadioConfig out) {
    final m = _m.copy();
    m.channelNum = int.parse(_channelNum.text.trim().isEmpty ? '0' : _channelNum.text.trim());
    m.overrideFreqKhz = parseMhzToKhz(_override.text)!;
    m.channelName = _name.text.trim();
    m.psk = switch (_pskKind) {
      PskKind.defaultKey => Uint8List.fromList([1]),
      PskKind.none => Uint8List(0),
      PskKind.custom => parseMeshtasticPsk(_psk.text)!,
    };
    out.meshtastic = mtForWire(m);
  }

  @override
  String? extraCheck(AppLocalizations l) {
    if (mtRegionsRejected.contains(_m.region)) return l.mtRegionInvalid;
    if (_m.hopLimit < 1 || _m.hopLimit > mtHopMax) return l.mtHopInvalid('$mtHopMax');
    if (!_m.usePreset && (!loraBandwidthsHz.contains(_m.bandwidthHz) || _m.spreadingFactor < mtSfMin || _m.spreadingFactor > mtSfMax || !codingRates.contains(_m.codingRate))) return l.radioFixErrors;
    return null;
  }

  /// Switching the preset off: prefill the custom fields with the preset's
  /// own parameters when the node sent none (preset mode sends zeros).
  void _setUsePreset(bool v) {
    final m = _m;
    m.usePreset = v;
    if (!v) {
      final x = mtPresetOf(m.preset) ?? mtPresets.first;
      if (!loraBandwidthsHz.contains(m.bandwidthHz)) m.bandwidthHz = x.bandwidthHz;
      if (m.spreadingFactor < mtSfMin || m.spreadingFactor > mtSfMax) m.spreadingFactor = x.sf;
      if (!codingRates.contains(m.codingRate)) m.codingRate = x.cr;
    }
  }

  @override
  Widget? buildNodeReport(BuildContext context) {
    final l = context.l10n;
    final n = node;
    if (n == null) return null;
    final known = n.mtEffectiveFreqKhz != 0;
    return Card(
      child: ListTile(
        leading: const Icon(Icons.settings_input_antenna),
        title: Text(l.mtEffectiveTitle),
        subtitle: Text(known ? l.mtEffective(mhzLabel(n.mtEffectiveFreqKhz), bwKhzLabel(n.mtEffectiveBandwidthHz), '${n.mtEffectiveSf}', '${n.mtEffectiveCr}') : l.mtEffectiveUnknown, key: const ValueKey('mt-effective')),
      ),
    );
  }

  /// Build a snapshot of current Meshtastic form values for preset matching/saving.
  p.MeshtasticRadio? _currentSnapshot() {
    final freq = parseMhzToKhz(_override.text);
    final slot = int.tryParse(_channelNum.text.trim().isEmpty ? '0' : _channelNum.text.trim());
    if (freq == null || slot == null) return null;
    final snap = _m.copy();
    snap
      ..channelNum = slot
      ..overrideFreqKhz = freq
      ..channelName = _name.text.trim();
    return snap;
  }

  String? _customPresetId(List<MtCustomPreset> custom) {
    final snap = _currentSnapshot();
    if (snap == null) return null;
    for (final cp in custom) {
      if (cp.matches(snap)) return cp.id;
    }
    return null;
  }

  void _applyCustomPreset(MtCustomPreset cp) {
    setState(() {
      cp.applyTo(_m);
      _channelNum.text = '${_m.channelNum}';
      _override.text = _m.overrideFreqKhz == 0 ? '' : mhzLabel(_m.overrideFreqKhz);
      _name.text = _m.channelName;
    });
  }

  Future<void> _addCustomPreset() async {
    final l = context.l10n;
    final store = context.read<Store>();
    final form = GlobalKey<FormState>();
    final nameCtl = TextEditingController();
    final freqCtl = TextEditingController(text: _override.text);
    final slotCtl = TextEditingController(text: _channelNum.text);
    final chanCtl = TextEditingController(text: _name.text);
    var region = _m.region;
    var usePreset = _m.usePreset;
    var preset = _m.preset;
    var bw = loraBandwidthsHz.contains(_m.bandwidthHz) ? _m.bandwidthHz : (mtPresetOf(preset)?.bandwidthHz ?? 250000);
    var sf = (_m.spreadingFactor >= mtSfMin && _m.spreadingFactor <= mtSfMax) ? _m.spreadingFactor : (mtPresetOf(preset)?.sf ?? 11);
    var cr = codingRates.contains(_m.codingRate) ? _m.codingRate : (mtPresetOf(preset)?.cr ?? 5);
    var tx = _m.txPowerDbm;
    var hop = _m.hopLimit;
    var okToMqtt = _m.okToMqtt;
    final regionCodes = [for (final r in mtRegions) if (!mtRegionsRejected.contains(r.code)) r.code];

    final created = await showDialog<MtCustomPreset>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: Text(l.presetAddTitle),
          content: SingleChildScrollView(
            child: Form(
              key: form,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                TextFormField(
                  controller: nameCtl,
                  autofocus: true,
                  decoration: InputDecoration(labelText: l.presetName),
                  validator: (v) => (v ?? '').trim().isEmpty ? l.presetNameRequired : null,
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<int>(
                  initialValue: region,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: l.mtRegion),
                  items: intItems(regionCodes, region, (c) => mtRegions.where((r) => r.code == c).map((r) => r.id).firstOrNull ?? '#$c'),
                  onChanged: (v) => setDlg(() => region = v ?? region),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(l.mtUsePreset),
                  value: usePreset,
                  onChanged: (v) => setDlg(() => usePreset = v),
                ),
                if (usePreset)
                  DropdownButtonFormField<int>(
                    initialValue: preset,
                    isExpanded: true,
                    decoration: InputDecoration(labelText: l.mtPreset),
                    items: intItems([for (final x in mtPresets) x.code], preset, mtPresetName),
                    onChanged: (v) => setDlg(() => preset = v ?? preset),
                  )
                else ...[
                  DropdownButtonFormField<int>(
                    initialValue: bw,
                    isExpanded: true,
                    decoration: InputDecoration(labelText: l.radioBandwidth),
                    items: intItems(loraBandwidthsHz, bw, (v) => l.radioKhz(bwKhzLabel(v))),
                    onChanged: (v) => setDlg(() => bw = v ?? bw),
                  ),
                  const SizedBox(height: 8),
                  Row(children: [
                    Expanded(
                      child: DropdownButtonFormField<int>(
                        initialValue: sf,
                        isExpanded: true,
                        decoration: InputDecoration(labelText: l.radioSf),
                        items: intItems([for (var i = mtSfMin; i <= mtSfMax; i++) i], sf, (v) => 'SF$v'),
                        onChanged: (v) => setDlg(() => sf = v ?? sf),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: DropdownButtonFormField<int>(
                        initialValue: cr,
                        isExpanded: true,
                        decoration: InputDecoration(labelText: l.radioCr),
                        items: intItems(codingRates, cr, (v) => '4/$v'),
                        onChanged: (v) => setDlg(() => cr = v ?? cr),
                      ),
                    ),
                  ]),
                ],
                const SizedBox(height: 8),
                TextFormField(
                  controller: freqCtl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: l.mtOverrideFreq),
                  validator: mhzValidator(l, allowAuto: true),
                ),
                const SizedBox(height: 8),
                TextFormField(
                  controller: slotCtl,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: InputDecoration(labelText: l.mtChannelNum),
                  validator: (v) {
                    final t = (v ?? '').trim();
                    final n = t.isEmpty ? 0 : int.tryParse(t);
                    return n == null || n < 0 || n > 65535 ? l.mtChannelNumInvalid : null;
                  },
                ),
                const SizedBox(height: 8),
                TextFormField(
                  controller: chanCtl,
                  maxLength: mtChannelNameMaxBytes,
                  decoration: InputDecoration(labelText: l.mtChannelName),
                ),
                Text(l.radioTxPower(tx == 0 ? l.radioTxPowerMax : l.dbm('$tx'))),
                Slider(
                  value: tx.clamp(0, 30).toDouble(),
                  min: 0,
                  max: 30,
                  divisions: 30,
                  label: tx == 0 ? l.radioTxPowerMax : l.dbm('$tx'),
                  onChanged: (v) => setDlg(() => tx = v.round()),
                ),
              ]),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l.cancel)),
            FilledButton(
              onPressed: () {
                if (!(form.currentState?.validate() ?? false)) return;
                final khz = parseMhzToKhz(freqCtl.text)!;
                final slot = int.parse(slotCtl.text.trim().isEmpty ? '0' : slotCtl.text.trim());
                Navigator.pop(
                  ctx,
                  MtCustomPreset(
                    id: '${DateTime.now().microsecondsSinceEpoch}',
                    title: nameCtl.text.trim(),
                    region: region,
                    usePreset: usePreset,
                    preset: preset,
                    bandwidthHz: bw,
                    sf: sf,
                    cr: cr,
                    channelNum: slot,
                    overrideFreqKhz: khz,
                    txPowerDbm: tx,
                    hopLimit: hop,
                    channelName: chanCtl.text.trim(),
                    okToMqtt: okToMqtt,
                  ),
                );
              },
              child: Text(l.save),
            ),
          ],
        ),
      ),
    );
    nameCtl.dispose();
    freqCtl.dispose();
    slotCtl.dispose();
    chanCtl.dispose();
    if (created == null || !mounted) return;
    await store.saveCustomMtPreset(created);
    if (!mounted) return;
    _applyCustomPreset(created);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l.presetSaved(created.title))));
  }

  Future<void> _deleteCustomPreset(MtCustomPreset cp) async {
    final l = context.l10n;
    final store = context.read<Store>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l.presetDeleteConfirm(cp.title)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l.cancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(l.delete)),
        ],
      ),
    );
    if (ok == true && mounted) {
      await store.deleteCustomMtPreset(cp.id);
    }
  }

  String _customPresetSummary(MtCustomPreset cp) {
    final regId = mtRegions.where((r) => r.code == cp.region).map((r) => r.id).firstOrNull ?? '#${cp.region}';
    final modem = cp.usePreset ? mtPresetName(cp.preset) : '${bwKhzLabel(cp.bandwidthHz)}/SF${cp.sf}/CR${cp.cr}';
    final freq = cp.overrideFreqKhz > 0 ? ' · ${mhzLabel(cp.overrideFreqKhz)}' : '';
    return '★ ${cp.title} · $regId / $modem$freq';
  }

  @override
  List<Widget> buildFields(BuildContext context) {
    final l = context.l10n;
    final tt = Theme.of(context).textTheme;
    final m = _m;
    final customPresets = context.watch<Store>().customMtPresets;
    final selectedId = _customPresetId(customPresets);
    final selectedCustom = selectedId == null ? null : customPresets.where((c) => c.id == selectedId).firstOrNull;
    final regionCodes = [for (final r in mtRegions) if (!mtRegionsRejected.contains(r.code)) r.code];
    String regionLabel(int code) {
      final id = mtRegions.where((r) => r.code == code).map((r) => r.id).firstOrNull;
      return id == null ? mtRegionName(l, code) : '$id — ${mtRegionName(l, code)}';
    }

    return [
      DropdownButtonFormField<String?>(
        key: ValueKey('mt-custom-preset-$selectedId-${customPresets.length}'),
        initialValue: selectedId,
        isExpanded: true,
        decoration: InputDecoration(labelText: l.mtSavedPresets),
        items: [
          DropdownMenuItem<String?>(value: null, child: Text(l.mcPresetCustom)),
          for (final cp in customPresets)
            DropdownMenuItem<String?>(
              value: cp.id,
              child: Text(_customPresetSummary(cp), overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: (v) {
          if (v == null) return;
          final cp = customPresets.where((c) => c.id == v).firstOrNull;
          if (cp != null) _applyCustomPreset(cp);
        },
      ),
      const SizedBox(height: 6),
      Wrap(spacing: 8, runSpacing: 4, children: [
        OutlinedButton.icon(
          onPressed: _addCustomPreset,
          icon: const Icon(Icons.add),
          label: Text(l.presetAdd),
        ),
        OutlinedButton.icon(
          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PresetListPage())),
          icon: const Icon(Icons.playlist_add),
          label: Text(l.presetListBtn),
        ),
        if (selectedCustom != null)
          OutlinedButton.icon(
            onPressed: () => _deleteCustomPreset(selectedCustom),
            icon: const Icon(Icons.delete_outline),
            label: Text(l.delete),
          ),
      ]),
      const SizedBox(height: 12),
      DropdownButtonFormField<int>(
        key: ValueKey('region-${m.region}'),
        initialValue: m.region,
        isExpanded: true,
        decoration: InputDecoration(labelText: l.mtRegion, helperText: l.mtRegionHint, helperMaxLines: 2),
        items: intItems(regionCodes, m.region, regionLabel),
        validator: (v) => v == null || mtRegionsRejected.contains(v) ? l.mtRegionInvalid : null,
        onChanged: (v) => setState(() => m.region = v ?? m.region),
      ),
      const SizedBox(height: 8),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(l.mtUsePreset),
        value: m.usePreset,
        onChanged: (v) => setState(() => _setUsePreset(v)),
      ),
      if (m.usePreset)
        DropdownButtonFormField<int>(
          key: ValueKey('preset-${m.preset}'),
          initialValue: m.preset,
          isExpanded: true,
          decoration: InputDecoration(labelText: l.mtPreset),
          items: intItems([for (final x in mtPresets) x.code], m.preset, mtPresetName),
          onChanged: (v) => setState(() => m.preset = v ?? m.preset),
        )
      else ...[
        Text(l.mtCustomHint, style: tt.bodySmall),
        const SizedBox(height: 8),
        DropdownButtonFormField<int>(
          key: ValueKey('bw-${m.bandwidthHz}'),
          initialValue: m.bandwidthHz,
          isExpanded: true,
          decoration: InputDecoration(labelText: l.radioBandwidth),
          items: intItems(loraBandwidthsHz, m.bandwidthHz, (v) => l.radioKhz(bwKhzLabel(v))),
          onChanged: (v) => setState(() => m.bandwidthHz = v ?? m.bandwidthHz),
        ),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: DropdownButtonFormField<int>(
              key: ValueKey('sf-${m.spreadingFactor}'),
              initialValue: m.spreadingFactor,
              isExpanded: true,
              decoration: InputDecoration(labelText: l.radioSf),
              items: intItems([for (var i = mtSfMin; i <= mtSfMax; i++) i], m.spreadingFactor, (v) => 'SF$v'),
              onChanged: (v) => setState(() => m.spreadingFactor = v ?? m.spreadingFactor),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: DropdownButtonFormField<int>(
              key: ValueKey('cr-${m.codingRate}'),
              initialValue: m.codingRate,
              isExpanded: true,
              decoration: InputDecoration(labelText: l.radioCr),
              items: intItems(codingRates, m.codingRate, (v) => '4/$v'),
              onChanged: (v) => setState(() => m.codingRate = v ?? m.codingRate),
            ),
          ),
        ]),
      ],
      RadioSectionTitle(l.mtFrequencySection),
      TextFormField(
        controller: _channelNum,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: InputDecoration(labelText: l.mtChannelNum, helperText: l.mtChannelNumHelper),
        validator: (v) {
          final t = (v ?? '').trim();
          final n = t.isEmpty ? 0 : int.tryParse(t);
          return n == null || n < 0 || n > 65535 ? l.mtChannelNumInvalid : null;
        },
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: 8),
      TextFormField(
        controller: _override,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(labelText: l.mtOverrideFreq, helperText: l.mtOverrideFreqHelper),
        validator: mhzValidator(l, allowAuto: true),
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: 16),
      Text(l.radioTxPower(m.txPowerDbm == 0 ? l.radioTxPowerMax : l.dbm('${m.txPowerDbm}'))),
      Slider(
        value: m.txPowerDbm.clamp(0, 30).toDouble(),
        min: 0,
        max: 30,
        divisions: 30,
        label: m.txPowerDbm == 0 ? l.radioTxPowerMax : l.dbm('${m.txPowerDbm}'),
        onChanged: (v) => setState(() => m.txPowerDbm = v.round()),
      ),
      DropdownButtonFormField<int>(
        key: ValueKey('hop-${m.hopLimit}'),
        initialValue: m.hopLimit,
        isExpanded: true,
        decoration: InputDecoration(labelText: l.mtHopLimit),
        items: intItems([for (var i = 1; i <= mtHopMax; i++) i], m.hopLimit, (v) => '$v'),
        validator: (v) => v == null || v < 1 || v > mtHopMax ? l.mtHopInvalid('$mtHopMax') : null,
        onChanged: (v) => setState(() => m.hopLimit = v ?? m.hopLimit),
      ),
      SwitchListTile(
        key: const ValueKey('mt-ok-to-mqtt'),
        contentPadding: EdgeInsets.zero,
        title: Text(l.mtOkToMqtt),
        subtitle: Text(l.mtOkToMqttHint),
        value: m.okToMqtt,
        onChanged: (v) => setState(() => m.okToMqtt = v),
      ),
      RadioSectionTitle(l.mtChannelSection),
      TextFormField(
        controller: _name,
        maxLength: mtChannelNameMaxBytes,
        decoration: InputDecoration(labelText: l.mtChannelName, helperText: l.mtChannelNameHelper),
        validator: (v) => utf8.encode((v ?? '').trim()).length > mtChannelNameMaxBytes ? l.mtChannelNameInvalid : null,
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: 8),
      DropdownButtonFormField<PskKind>(
        key: ValueKey('psk-$_pskKind'),
        initialValue: _pskKind,
        isExpanded: true,
        decoration: InputDecoration(labelText: l.mtPsk),
        items: [
          DropdownMenuItem(value: PskKind.defaultKey, child: Text(l.mtPskDefault)),
          DropdownMenuItem(value: PskKind.none, child: Text(l.mtPskNone)),
          DropdownMenuItem(value: PskKind.custom, child: Text(l.mtPskCustom)),
        ],
        onChanged: (v) => setState(() {
          _pskKind = v ?? _pskKind;
          if (_pskKind == PskKind.custom && parseMeshtasticPsk(_psk.text) == null) _psk.text = base64.encode(randomKey(32));
        }),
      ),
      if (_pskKind == PskKind.none) Padding(padding: const EdgeInsets.only(top: 8), child: Text(l.mtPskNoneWarning, style: tt.bodySmall?.copyWith(color: Theme.of(context).colorScheme.error))),
      if (_pskKind == PskKind.custom) ...[
        const SizedBox(height: 8),
        TextFormField(
          key: const ValueKey('psk-custom'),
          controller: _psk,
          decoration: InputDecoration(
            labelText: l.mtPskCustomLabel,
            helperText: l.mtPskCustomHelper,
            suffixIcon: IconButton(
              tooltip: l.copyKey,
              icon: const Icon(Icons.copy),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: _psk.text.trim()));
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l.keyCopied)));
              },
            ),
          ),
          validator: (v) => parseMeshtasticPsk(v ?? '') == null ? l.mtPskInvalid : null,
          onChanged: (_) => setState(() {}),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => setState(() => _psk.text = base64.encode(randomKey(32))),
            icon: const Icon(Icons.casino_outlined),
            label: Text(l.generateKey),
          ),
        ),
      ],
    ];
  }
}
