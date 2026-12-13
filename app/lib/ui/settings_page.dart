import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../protocol/companion.dart' as p;
import '../state/store.dart';
import 'app_settings_page.dart';
import 'meshcore_radio_page.dart';
import 'meshtastic_radio_page.dart';
import 'position_section.dart';
import 'repeater_section.dart';
import 'update_page.dart';

/// App settings (language, stored on the phone) and node settings (saved on
/// the node, which restarts to apply them).
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  p.Settings? _s;
  late TextEditingController _name;

  @override
  void initState() {
    super.initState();
    final st = context.read<Store>().settings ?? p.Settings(name: context.read<Store>().info?.name ?? '', role: 0, profile: 0, txPowerDbm: 14, mode: p.Mode.scan, beaconIntervalS: 120);
    _s = st.copy();
    _name = TextEditingController(text: _s!.name);
  }

  @override
  Widget build(BuildContext context) {
    final s = _s!;
    final store = context.watch<Store>();
    final l = context.l10n;
    final textTheme = Theme.of(context).textTheme;
    final profiles = profileNames(l);
    return Scaffold(
      appBar: AppBar(title: Text(l.settings)),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text(l.settingsApp, style: textTheme.titleMedium),
        const SizedBox(height: 8),
        const LanguageSelector(),
        const SizedBox(height: 8),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.system_update_alt),
          title: Text(l.updates),
          subtitle: Text(l.updatesSubtitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const UpdatePage())),
        ),
        const Divider(height: 32),
        Text(l.settingsNode, style: textTheme.titleMedium),
        const SizedBox(height: 2),
        Text(l.settingsNodeHint, style: textTheme.bodySmall),
        const SizedBox(height: 12),
        TextField(controller: _name, maxLength: 31, decoration: InputDecoration(labelText: l.rowName, helperText: l.nameHelper, helperMaxLines: 2), onChanged: (v) => s.name = v),
        const SizedBox(height: 8),
        DropdownButtonFormField<int>(
          initialValue: s.role,
          isExpanded: true,
          decoration: InputDecoration(labelText: l.rowRole),
          items: [for (var i = 0; i < p.Settings.roleCount; i++) DropdownMenuItem(value: i, child: Text(roleName(l, i), overflow: TextOverflow.ellipsis))],
          onChanged: (v) => setState(() => s.role = v ?? 0),
        ),
        Padding(padding: const EdgeInsets.only(top: 4, bottom: 12), child: Text(roleDescription(l, s.role), style: textTheme.bodySmall)),
        DropdownButtonFormField<int>(
          initialValue: s.profile,
          isExpanded: true,
          decoration: InputDecoration(labelText: l.regionProfile),
          items: [for (var i = 0; i < p.Settings.profileCount; i++) DropdownMenuItem(value: i, child: Text(profiles[i], overflow: TextOverflow.ellipsis))],
          onChanged: (v) => setState(() => s.profile = v ?? 0),
        ),
        const SizedBox(height: 12),
        Text(l.txPower('${s.txPowerDbm}')),
        Slider(value: s.txPowerDbm.toDouble(), min: -9, max: 22, divisions: 31, label: l.dbm('${s.txPowerDbm}'), onChanged: (v) => setState(() => s.txPowerDbm = v.round())),
        Text(l.beaconInterval('${s.beaconIntervalS}')),
        Slider(value: s.beaconIntervalS.toDouble(), min: 30, max: 600, divisions: 19, label: l.seconds('${s.beaconIntervalS}'), onChanged: (v) => setState(() => s.beaconIntervalS = v.round())),
        const SizedBox(height: 4),
        DropdownButtonFormField<p.Mode>(
          initialValue: s.mode,
          isExpanded: true,
          decoration: InputDecoration(labelText: l.bootMode),
          items: [for (final m in p.Mode.offered) DropdownMenuItem(value: m, child: Text(m.localized(l), overflow: TextOverflow.ellipsis))],
          onChanged: (v) => setState(() => s.mode = v ?? p.Mode.scan),
        ),
        const SizedBox(height: 20),
        FilledButton.icon(
          onPressed: store.link.state.name == 'connected'
              ? () async {
                  s.name = _name.text.trim();
                  await store.saveSettings(s);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l.settingsSaved)));
                    Navigator.pop(context);
                  }
                }
              : null,
          icon: const Icon(Icons.save_outlined),
          label: Text(l.saveAndRestart),
        ),
        const SizedBox(height: 8),
        Text(l.identityNote, style: textTheme.bodySmall),
        const Divider(height: 32),
        Text(l.radioSettingsHeader, style: textTheme.titleMedium),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.settings_input_antenna),
          title: Text(l.radioMtTitle),
          subtitle: Text(l.radioMtSubtitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const MeshtasticRadioPage())),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.hub_outlined),
          title: Text(l.radioMcTitle),
          subtitle: Text(l.radioMcSubtitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const MeshCoreRadioPage())),
        ),
        const Divider(height: 32),
        const PositionSection(),
        const Divider(height: 32),
        const RepeaterSection(),
        const Divider(height: 32),
        const AppInfoTiles(includeUpdates: false),
      ]),
    );
  }
}

/// System / Русский / English, applied at once and remembered on the phone.
class LanguageSelector extends StatelessWidget {
  const LanguageSelector({super.key});

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final ctl = context.watch<LocaleController>();
    return SegmentedButton<String>(
      showSelectedIcon: false,
      segments: [
        ButtonSegment(value: '', label: Text(l.languageSystem, overflow: TextOverflow.ellipsis), icon: const Icon(Icons.phone_android, size: 18)),
        ButtonSegment(value: 'ru', label: Text(l.languageRussian, overflow: TextOverflow.ellipsis)),
        ButtonSegment(value: 'en', label: Text(l.languageEnglish, overflow: TextOverflow.ellipsis)),
      ],
      selected: {ctl.locale?.languageCode ?? ''},
      onSelectionChanged: (sel) => ctl.setLocale(sel.first.isEmpty ? null : Locale(sel.first)),
    );
  }
}

/// Compact language menu for screens without the settings page (connect).
class LanguageMenuButton extends StatelessWidget {
  const LanguageMenuButton({super.key});

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final ctl = context.read<LocaleController>();
    final current = context.watch<LocaleController>().locale?.languageCode ?? '';
    return PopupMenuButton<String>(
      tooltip: l.language,
      icon: const Icon(Icons.translate),
      initialValue: current,
      onSelected: (v) => ctl.setLocale(v.isEmpty ? null : Locale(v)),
      itemBuilder: (_) => [
        PopupMenuItem(value: '', child: Text(l.languageSystem)),
        PopupMenuItem(value: 'ru', child: Text(l.languageRussian)),
        PopupMenuItem(value: 'en', child: Text(l.languageEnglish)),
      ],
    );
  }
}
