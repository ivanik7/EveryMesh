import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../protocol/radio_tables.dart';
import '../state/store.dart';
import 'widgets.dart';

/// Manage, import (by URL or JSON paste), and export city/frequency preset lists
/// for both MeshCore and Meshtastic. Works both online and offline.
class PresetListPage extends StatefulWidget {
  const PresetListPage({super.key});

  @override
  State<PresetListPage> createState() => _PresetListPageState();
}

class _PresetListPageState extends State<PresetListPage> {
  final TextEditingController _urlCtrl = TextEditingController(text: defaultCityPresetsUrl);
  bool _busy = false;

  @override
  void dispose() {
    _urlCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadFromUrl() async {
    final url = _urlCtrl.text.trim();
    if (url.isEmpty || _busy) return;
    final store = context.read<Store>();
    final l = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      final res = await store.importPresetPackFromUrl(url);
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(
        content: Text(l.presetImportedCount('${res.mcAdded}', '${res.mtAdded}')),
      ));
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text(l.failedWithError('$e'))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importFromJsonDialog() async {
    final l = context.l10n;
    final store = context.read<Store>();
    final messenger = ScaffoldMessenger.of(context);
    final ctl = TextEditingController();
    try {
      final clip = await Clipboard.getData(Clipboard.kTextPlain);
      final txt = clip?.text?.trim() ?? '';
      if (txt.startsWith('{') || txt.startsWith('[')) {
        ctl.text = txt;
      }
    } catch (_) {}
    if (!mounted) {
      ctl.dispose();
      return;
    }
    final raw = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l.presetImportJsonBtn),
        content: SizedBox(
          width: double.maxFinite,
          child: TextField(
            controller: ctl,
            maxLines: 10,
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              hintText: '{"meshcore": [...], "meshtastic": [...]}',
            ),
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l.cancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text.trim()), child: Text(l.ok)),
        ],
      ),
    );
    ctl.dispose();
    if (raw == null || raw.isEmpty || !mounted) return;
    try {
      final res = await store.importPresetPackJson(raw);
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(
        content: Text(l.presetImportedCount('${res.mcAdded}', '${res.mtAdded}')),
      ));
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text(l.failedWithError('$e'))));
    }
  }

  Future<void> _exportList() async {
    final l = context.l10n;
    final store = context.read<Store>();
    final messenger = ScaffoldMessenger.of(context);
    try {
      final jsonStr = store.exportPresetPackJson();
      await Clipboard.setData(ClipboardData(text: jsonStr));
      final dir = await getApplicationDocumentsDirectory();
      final ts = DateTime.now().toIso8601String().replaceAll(':', '-').split('.').first;
      final file = File('${dir.path}/everymesh-presets-$ts.json');
      await file.writeAsString(jsonStr);
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text(l.presetExportedPath(file.path))));
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text(l.failedWithError('$e'))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final store = context.watch<Store>();
    final mc = store.customMcPresets;
    final mt = store.customMtPresets;

    return Scaffold(
      appBar: AppBar(title: Text(l.presetListTitle)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(l.presetImportUrlTitle, style: Theme.of(context).textTheme.titleSmall?.copyWith(color: kStar)),
                const SizedBox(height: 8),
                TextField(
                  controller: _urlCtrl,
                  keyboardType: TextInputType.url,
                  decoration: InputDecoration(
                    hintText: l.presetImportUrlHint,
                    border: const OutlineInputBorder(),
                    isDense: true,
                    prefixIcon: const Icon(Icons.link),
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  FilledButton.icon(
                    onPressed: _busy ? null : _loadFromUrl,
                    icon: _busy
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.cloud_download_outlined),
                    label: Text(l.presetImportUrlBtn),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _importFromJsonDialog,
                    icon: const Icon(Icons.content_paste_go),
                    label: Text(l.presetImportJsonBtn),
                  ),
                  OutlinedButton.icon(
                    onPressed: (mc.isEmpty && mt.isEmpty) ? null : _exportList,
                    icon: const Icon(Icons.share_outlined),
                    label: Text(l.presetExportListBtn),
                  ),
                ]),
              ]),
            ),
          ),
          const SizedBox(height: 16),
          if (mc.isEmpty && mt.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 12),
              child: Text(l.presetListEmpty, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyMedium),
            ),
          if (mc.isNotEmpty) ...[
            Text('MeshCore (${mc.length})', style: Theme.of(context).textTheme.titleSmall?.copyWith(color: kMeshCore)),
            const SizedBox(height: 6),
            for (final cp in mc)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.hub_outlined, color: kMeshCore),
                  title: Text(cp.title),
                  subtitle: Text(
                    '${mhzLabel(cp.freqKhz)} · ${bwKhzLabel(cp.bandwidthHz)} · SF${cp.sf} · CR${cp.cr}${cp.txPowerDbm != null ? ' · ${cp.txPowerDbm} dBm' : ''}',
                  ),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => store.deleteCustomMcPreset(cp.id),
                  ),
                ),
              ),
            const SizedBox(height: 12),
          ],
          if (mt.isNotEmpty) ...[
            Text('Meshtastic (${mt.length})', style: Theme.of(context).textTheme.titleSmall?.copyWith(color: kMeshtastic)),
            const SizedBox(height: 6),
            for (final cp in mt)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.settings_input_antenna, color: kMeshtastic),
                  title: Text(cp.title),
                  subtitle: Text([
                    mtRegions.where((r) => r.code == cp.region).map((r) => r.id).firstOrNull ?? '#${cp.region}',
                    cp.usePreset ? mtPresetName(cp.preset) : '${bwKhzLabel(cp.bandwidthHz)}/SF${cp.sf}/CR${cp.cr}',
                    if (cp.overrideFreqKhz > 0) mhzLabel(cp.overrideFreqKhz) else if (cp.channelNum > 0) 'slot ${cp.channelNum}',
                    if (cp.channelName.isNotEmpty) cp.channelName,
                  ].join(' · ')),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => store.deleteCustomMtPreset(cp.id),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}
