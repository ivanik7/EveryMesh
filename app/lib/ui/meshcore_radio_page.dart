import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../ble/link.dart';
import '../l10n/l10n.dart';
import '../protocol/companion.dart' as p;
import '../protocol/radio_tables.dart';
import '../state/store.dart';
import 'preset_list_page.dart';
import 'radio_common.dart';
import 'repeater_section.dart';

/// Settings → MeshCore network: radio parameters like the official MeshCore
/// app (frequency, bandwidth, SF, CR, power, suggested presets) and the
/// group channels (name + secret, hashtag channels).
class MeshCoreRadioPage extends StatefulWidget {
  const MeshCoreRadioPage({super.key});
  @override
  State<MeshCoreRadioPage> createState() => _MeshCoreRadioPageState();
}

class _MeshCoreRadioPageState extends RadioPageState<MeshCoreRadioPage> {
  p.MeshCoreRadio _k = p.MeshCoreRadio(freqKhz: 0, bandwidthHz: 0, spreadingFactor: 0, codingRate: 0, txPowerDbm: 0, channels: []);
  final _freq = TextEditingController();
  final _rptName = TextEditingController();
  final _rptId = TextEditingController();

  @override
  void initState() {
    super.initState();
    // The client's MeshCore ID (first public-key byte) for the repeater ID check.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final store = context.read<Store>();
      if (store.identities == null && store.link.state == LinkState.connected) store.requestIdentities();
    });
  }

  @override
  void dispose() {
    _freq.dispose();
    _rptName.dispose();
    _rptId.dispose();
    super.dispose();
  }

  @override
  String title(AppLocalizations l) => l.radioMcTitle;

  @override
  void fillFrom(p.RadioConfig c) {
    _k = c.meshCore.copy();
    _freq.text = mhzLabel(_k.freqKhz);
    _rptName.text = _k.repeaterName;
    _rptId.text = _k.repeaterId == null ? '' : _hex2(_k.repeaterId!);
  }

  @override
  void writeTo(p.RadioConfig out) {
    final k = _k.copy();
    k.freqKhz = parseMhzToKhz(_freq.text)!;
    k.repeaterName = _rptName.text.trim();
    k.repeaterId = _parseHexId(_rptId.text.trim());
    out.meshCore = k;
  }

  @override
  String? extraCheck(AppLocalizations l) {
    if (_k.txPowerDbm < mcTxMin || _k.txPowerDbm > mcTxMax) return l.mcTxInvalid('$mcTxMin', '$mcTxMax');
    if (_k.channels.length > mcMaxChannels) return l.mcChannelsMax('$mcMaxChannels');
    if (_k.repeater) {
      final n = utf8.encode(_rptName.text.trim()).length;
      if (n == 0 || n > 31) return l.mcRptNameInvalid;
      final e = _rptIdError(l, _rptId.text, _clientId(context.read<Store>()));
      if (e != null) return e;
    }
    return null;
  }

  /// The client's MeshCore ID (first byte of its public key), when known.
  int? _clientId(Store store) {
    final pk = store.identities?.meshCorePublicKey;
    return pk == null || pk.isEmpty ? null : pk[0];
  }

  String? _rptIdError(AppLocalizations l, String? v, int? clientId) {
    final t = (v ?? '').trim();
    if (t.isEmpty) return null;
    final id = _parseHexId(t);
    if (id == null) return l.mcRptIdInvalid;
    if (clientId != null && id == clientId) return l.mcRptIdSameAsClient(_hex2(clientId));
    return null;
  }

  /// Key of the preset matching the current values (`u:<id>` for user,
  /// `b:<idx>` for built-in), or null.
  String? _presetKey(List<McCustomPreset> custom) {
    final khz = parseMhzToKhz(_freq.text);
    if (khz == null) return null;
    for (final cp in custom) {
      if (cp.freqKhz == khz && cp.bandwidthHz == _k.bandwidthHz && cp.sf == _k.spreadingFactor && cp.cr == _k.codingRate && (cp.txPowerDbm == null || cp.txPowerDbm == _k.txPowerDbm)) {
        return 'u:${cp.id}';
      }
    }
    for (var i = 0; i < mcPresets.length; i++) {
      final x = mcPresets[i];
      if (x.freqKhz == khz && x.bandwidthHz == _k.bandwidthHz && x.sf == _k.spreadingFactor && x.cr == _k.codingRate) return 'b:$i';
    }
    return null;
  }

  Future<void> _addCustomPreset() async {
    final l = context.l10n;
    final store = context.read<Store>();
    final form = GlobalKey<FormState>();
    final nameCtl = TextEditingController();
    final freqCtl = TextEditingController(text: _freq.text);
    var bw = _k.bandwidthHz;
    var sf = _k.spreadingFactor;
    var cr = _k.codingRate;
    var tx = _k.txPowerDbm;

    final created = await showDialog<McCustomPreset>(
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
                TextFormField(
                  controller: freqCtl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: l.mcFrequency),
                  validator: mhzValidator(l),
                ),
                const SizedBox(height: 8),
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
                      items: intItems([for (var i = mcSfMin; i <= mcSfMax; i++) i], sf, (v) => 'SF$v'),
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
                const SizedBox(height: 8),
                Text(l.radioTxPower(l.dbm('$tx'))),
                Slider(
                  value: tx.clamp(mcTxMin, mcTxMax).toDouble(),
                  min: mcTxMin.toDouble(),
                  max: mcTxMax.toDouble(),
                  divisions: mcTxMax - mcTxMin,
                  label: l.dbm('$tx'),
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
                Navigator.pop(
                  ctx,
                  McCustomPreset(
                    id: '${DateTime.now().microsecondsSinceEpoch}',
                    title: nameCtl.text.trim(),
                    freqKhz: khz,
                    bandwidthHz: bw,
                    sf: sf,
                    cr: cr,
                    txPowerDbm: tx,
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
    if (created == null || !mounted) return;
    await store.saveCustomMcPreset(created);
    if (!mounted) return;
    setState(() {
      _freq.text = mhzLabel(created.freqKhz);
      _k
        ..bandwidthHz = created.bandwidthHz
        ..spreadingFactor = created.sf
        ..codingRate = created.cr
        ..txPowerDbm = created.txPowerDbm ?? _k.txPowerDbm;
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l.presetSaved(created.title))));
  }

  Future<void> _deleteCustomPreset(McCustomPreset cp) async {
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
      await store.deleteCustomMcPreset(cp.id);
    }
  }

  Future<void> _editChannel(int? index) async {
    final res = await showDialog<p.MeshCoreChannel>(
      context: context,
      builder: (_) => McChannelDialog(channel: index == null ? null : _k.channels[index]),
    );
    if (res == null || !mounted) return;
    setState(() {
      if (index == null) {
        _k.channels.add(res);
      } else {
        _k.channels[index] = res;
      }
    });
  }

  Future<void> _removeChannel(int index) async {
    final l = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l.mcRemoveChannel(_k.channels[index].name)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l.cancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(l.delete)),
        ],
      ),
    );
    if (ok == true && mounted) setState(() => _k.channels.removeAt(index));
  }

  @override
  List<Widget> buildFields(BuildContext context) {
    final l = context.l10n;
    final tt = Theme.of(context).textTheme;
    final k = _k;
    final customPresets = context.watch<Store>().customMcPresets;
    final presetKey = _presetKey(customPresets);
    final selectedCustom = presetKey != null && presetKey.startsWith('u:')
        ? customPresets.where((c) => 'u:${c.id}' == presetKey).firstOrNull
        : null;
    final hasPublic = k.channels.any((c) => c == p.MeshCoreChannel.public());
    final full = k.channels.length >= mcMaxChannels;
    return [
      DropdownButtonFormField<String?>(
        key: ValueKey('mc-preset-$presetKey-${customPresets.length}'),
        initialValue: presetKey,
        isExpanded: true,
        decoration: InputDecoration(labelText: l.mcPresets, helperText: l.mcPresetsHint, helperMaxLines: 3),
        items: [
          DropdownMenuItem<String?>(value: null, child: Text(l.mcPresetCustom)),
          for (final cp in customPresets)
            DropdownMenuItem<String?>(
              value: 'u:${cp.id}',
              child: Text('★ ${cp.title} · ${mhzLabel(cp.freqKhz)} / ${bwKhzLabel(cp.bandwidthHz)} / SF${cp.sf} / CR${cp.cr}', overflow: TextOverflow.ellipsis),
            ),
          for (var i = 0; i < mcPresets.length; i++)
            DropdownMenuItem<String?>(
              value: 'b:$i',
              child: Text('${mcPresets[i].title} · ${mhzLabel(mcPresets[i].freqKhz)} / ${bwKhzLabel(mcPresets[i].bandwidthHz)} / SF${mcPresets[i].sf} / CR${mcPresets[i].cr}', overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: (v) => setState(() {
          if (v == null) return;
          if (v.startsWith('u:')) {
            final id = v.substring(2);
            final cp = customPresets.where((c) => c.id == id).firstOrNull;
            if (cp == null) return;
            _freq.text = mhzLabel(cp.freqKhz);
            k
              ..bandwidthHz = cp.bandwidthHz
              ..spreadingFactor = cp.sf
              ..codingRate = cp.cr;
            if (cp.txPowerDbm != null) k.txPowerDbm = cp.txPowerDbm!;
          } else if (v.startsWith('b:')) {
            final idx = int.tryParse(v.substring(2));
            if (idx == null || idx < 0 || idx >= mcPresets.length) return;
            final x = mcPresets[idx];
            _freq.text = mhzLabel(x.freqKhz);
            k
              ..bandwidthHz = x.bandwidthHz
              ..spreadingFactor = x.sf
              ..codingRate = x.cr;
          }
        }),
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
      Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.info_outline, size: 16),
          const SizedBox(width: 6),
          Expanded(child: Text(l.mcOverlapHint, style: tt.bodySmall)),
        ]),
      ),
      const SizedBox(height: 16),
      TextFormField(
        controller: _freq,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(labelText: l.mcFrequency),
        validator: mhzValidator(l),
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: 8),
      DropdownButtonFormField<int>(
        key: ValueKey('mc-bw-${k.bandwidthHz}'),
        initialValue: k.bandwidthHz,
        isExpanded: true,
        decoration: InputDecoration(labelText: l.radioBandwidth),
        items: intItems(loraBandwidthsHz, k.bandwidthHz, (v) => l.radioKhz(bwKhzLabel(v))),
        onChanged: (v) => setState(() => k.bandwidthHz = v ?? k.bandwidthHz),
      ),
      const SizedBox(height: 8),
      Row(children: [
        Expanded(
          child: DropdownButtonFormField<int>(
            key: ValueKey('mc-sf-${k.spreadingFactor}'),
            initialValue: k.spreadingFactor,
            isExpanded: true,
            decoration: InputDecoration(labelText: l.radioSf),
            items: intItems([for (var i = mcSfMin; i <= mcSfMax; i++) i], k.spreadingFactor, (v) => 'SF$v'),
            onChanged: (v) => setState(() => k.spreadingFactor = v ?? k.spreadingFactor),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: DropdownButtonFormField<int>(
            key: ValueKey('mc-cr-${k.codingRate}'),
            initialValue: k.codingRate,
            isExpanded: true,
            decoration: InputDecoration(labelText: l.radioCr),
            items: intItems(codingRates, k.codingRate, (v) => '4/$v'),
            onChanged: (v) => setState(() => k.codingRate = v ?? k.codingRate),
          ),
        ),
      ]),
      const SizedBox(height: 16),
      Text(l.radioTxPower(l.dbm('${k.txPowerDbm}'))),
      Slider(
        value: k.txPowerDbm.clamp(mcTxMin, mcTxMax).toDouble(),
        min: mcTxMin.toDouble(),
        max: mcTxMax.toDouble(),
        divisions: mcTxMax - mcTxMin,
        label: l.dbm('${k.txPowerDbm}'),
        onChanged: (v) => setState(() => k.txPowerDbm = v.round()),
      ),
      const SizedBox(height: 8),
      DropdownButtonFormField<int>(
        key: ValueKey('mc-role-${k.role}'),
        initialValue: k.role,
        isExpanded: true,
        decoration: InputDecoration(labelText: l.mcRole),
        items: intItems(const [p.mcRoleChat, p.mcRoleRepeater, p.mcRoleRoom, p.mcRoleSensor], k.role, (v) => mcRoleName(l, v)),
        onChanged: (v) => setState(() => k.role = v ?? k.role),
      ),
      Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.info_outline, size: 16),
          const SizedBox(width: 6),
          Expanded(child: Text(l.mcRoleHint, style: tt.bodySmall)),
        ]),
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          key: const ValueKey('mc-role-repeater-link'),
          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const RepeaterSettingsPage())),
          icon: const Icon(Icons.cell_tower),
          label: Text(l.mcRoleOpenRepeater),
        ),
      ),
      ..._repeaterFields(context),
      RadioSectionTitle(l.mcChannels),
      if (k.channels.isEmpty) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(l.mcChannelsEmpty, style: tt.bodyMedium)),
      for (var i = 0; i < k.channels.length; i++)
        Card(
          child: ListTile(
            leading: Icon(k.channels[i].name.startsWith('#') ? Icons.tag : Icons.forum_outlined),
            title: Text(k.channels[i].name.isEmpty ? l.noName : k.channels[i].name),
            subtitle: Text(k.channels[i] == p.MeshCoreChannel.public() ? l.mcPublicKeyNote : hexOf(k.channels[i].secret), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontFamily: 'monospace')),
            onTap: () => _editChannel(i),
            trailing: IconButton(tooltip: l.delete, icon: const Icon(Icons.delete_outline), onPressed: () => _removeChannel(i)),
          ),
        ),
      if (full) Text(l.mcChannelsMax('$mcMaxChannels'), style: tt.bodySmall),
      Wrap(spacing: 8, runSpacing: 8, children: [
        OutlinedButton.icon(onPressed: full ? null : () => _editChannel(null), icon: const Icon(Icons.add), label: Text(l.mcChannelAdd)),
        if (!hasPublic) OutlinedButton.icon(onPressed: full ? null : () => setState(() => k.channels.insert(0, p.MeshCoreChannel.public())), icon: const Icon(Icons.public), label: Text(l.mcAddPublic)),
      ]),
    ];
  }

  /// The second MeshCore identity: "also a repeater" with its own name / ID.
  List<Widget> _repeaterFields(BuildContext context) {
    final l = context.l10n;
    final tt = Theme.of(context).textTheme;
    final k = _k;
    final clientId = _clientId(context.watch<Store>());
    final nodeKey = node?.meshCore.repeaterPublicKey ?? const <int>[];
    return [
      const SizedBox(height: 8),
      CheckboxListTile(
        key: const ValueKey('mc-repeater'),
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        value: k.repeater,
        title: Text(l.mcRptEnable),
        onChanged: (v) => setState(() => k.repeater = v ?? false),
      ),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Icon(Icons.info_outline, size: 16),
        const SizedBox(width: 6),
        Expanded(child: Text(l.mcRptHint, style: tt.bodySmall)),
      ]),
      if (k.repeater) ...[
        const SizedBox(height: 8),
        TextFormField(
          key: const ValueKey('mc-repeater-name'),
          controller: _rptName,
          decoration: InputDecoration(labelText: l.mcRptName),
          validator: (v) {
            final n = utf8.encode((v ?? '').trim()).length;
            return n == 0 || n > 31 ? l.mcRptNameInvalid : null;
          },
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 8),
        TextFormField(
          key: const ValueKey('mc-repeater-id'),
          controller: _rptId,
          maxLength: 2,
          style: const TextStyle(fontFamily: 'monospace'),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp('[0-9a-fA-F]'))],
          decoration: InputDecoration(
            labelText: l.mcRptId,
            helperText: clientId == null ? l.mcRptIdHelper : '${l.mcRptIdHelper} ${l.mcRptClientId(_hex2(clientId))}',
            helperMaxLines: 2,
            counterText: '',
          ),
          autovalidateMode: AutovalidateMode.onUserInteraction,
          validator: (v) => _rptIdError(l, v, clientId),
          onChanged: (_) => setState(() {}),
        ),
        if (nodeKey.isNotEmpty)
          Card(
            child: ListTile(
              key: const ValueKey('mc-repeater-key'),
              leading: const Icon(Icons.cell_tower),
              title: Text(l.mcRptNodeId(_hex2(nodeKey[0]))),
              subtitle: SelectableText('${l.mcRptNodeKey}\n${hexOf(nodeKey)}', style: const TextStyle(fontFamily: 'monospace')),
              trailing: IconButton(
                tooltip: l.copyKey,
                icon: const Icon(Icons.copy),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: hexOf(nodeKey)));
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l.keyCopied)));
                },
              ),
            ),
          ),
      ],
    ];
  }
}

String _hex2(int v) => v.toRadixString(16).padLeft(2, '0');

/// Two hex digits → 0..255, else null.
int? _parseHexId(String s) => RegExp(r'^[0-9a-fA-F]{2}$').hasMatch(s) ? int.parse(s, radix: 16) : null;

/// Label of a MeshCore advertised role (`ADV_TYPE_*`).
String mcRoleName(AppLocalizations l, int role) => switch (role) {
  p.mcRoleChat => l.mcRoleChat,
  p.mcRoleRepeater => l.mcRoleRepeater,
  p.mcRoleRoom => l.mcRoleRoom,
  p.mcRoleSensor => l.mcRoleSensor,
  _ => l.mcTypeOther('$role'),
};

/// Settings → Repeater on its own screen (opened from the node role hint).
class RepeaterSettingsPage extends StatelessWidget {
  const RepeaterSettingsPage({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(context.l10n.repeaterSection)),
    body: const SingleChildScrollView(
      padding: EdgeInsets.symmetric(horizontal: 16),
      child: RepeaterSection(initiallyExpanded: true),
    ),
  );
}

/// Add / edit a MeshCore channel: name + secret (hex or base64), random key,
/// hashtag key from the name.
class McChannelDialog extends StatefulWidget {
  const McChannelDialog({super.key, this.channel});
  final p.MeshCoreChannel? channel;
  @override
  State<McChannelDialog> createState() => _McChannelDialogState();
}

class _McChannelDialogState extends State<McChannelDialog> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.channel?.name ?? '#');
  late final _secret = TextEditingController(text: widget.channel == null ? '' : hexOf(widget.channel!.secret));

  @override
  void dispose() {
    _name.dispose();
    _secret.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_form.currentState?.validate() ?? false)) return;
    final name = _name.text.trim();
    final secret = _secret.text.trim().isEmpty ? hashtagSecret(name) : parseMeshCoreSecret(_secret.text)!;
    Navigator.pop(context, p.MeshCoreChannel(name, secret));
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final tt = Theme.of(context).textTheme;
    final isHashtag = _name.text.trim().startsWith('#') && _name.text.trim().length > 1;
    return AlertDialog(
      title: Text(widget.channel == null ? l.mcChannelAdd : l.mcChannelEdit),
      content: SingleChildScrollView(
        child: Form(
          key: _form,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            TextFormField(
              controller: _name,
              autofocus: true,
              decoration: InputDecoration(labelText: l.mcChannelName),
              validator: (v) {
                final n = utf8.encode((v ?? '').trim()).length;
                return n == 0 || n > 31 ? l.mcChannelNameInvalid : null;
              },
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            TextFormField(
              controller: _secret,
              minLines: 1,
              maxLines: 3,
              style: const TextStyle(fontFamily: 'monospace'),
              decoration: InputDecoration(
                labelText: l.mcChannelSecret,
                helperText: l.mcChannelSecretHelper,
                helperMaxLines: 2,
                suffixIcon: IconButton(
                  tooltip: l.copyKey,
                  icon: const Icon(Icons.copy),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: _secret.text.trim()));
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l.keyCopied)));
                  },
                ),
              ),
              validator: (v) {
                // Empty is fine for a hashtag channel: the key comes from the name.
                if ((v ?? '').trim().isEmpty && _name.text.trim().startsWith('#')) return null;
                return parseMeshCoreSecret(v ?? '') == null ? l.mcSecretInvalid : null;
              },
            ),
            const SizedBox(height: 4),
            Wrap(spacing: 4, children: [
              TextButton.icon(
                onPressed: () => setState(() => _secret.text = hexOf(randomKey(16))),
                icon: const Icon(Icons.casino_outlined),
                label: Text(l.generateKey),
              ),
              TextButton.icon(
                onPressed: isHashtag ? () => setState(() => _secret.text = hexOf(hashtagSecret(_name.text.trim()))) : null,
                icon: const Icon(Icons.tag),
                label: Text(l.mcHashtagDerive),
              ),
            ]),
            Text(l.mcHashtagHint, style: tt.bodySmall),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l.cancel)),
        FilledButton(onPressed: _submit, child: Text(l.ok)),
      ],
    );
  }
}
