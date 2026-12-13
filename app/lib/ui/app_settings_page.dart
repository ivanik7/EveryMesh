import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/l10n.dart';
import '../protocol/updater.dart' as upd;
import 'settings_page.dart';
import 'update_page.dart';

const String _repoUrl = 'https://github.com/ivanik7/EveryMesh';
const String _issuesUrl = 'https://github.com/ivanik7/EveryMesh/issues';
const String _webFlasherUrl = 'https://ivanik7.github.io/EveryMesh/';

Future<void> _openExternal(BuildContext context, String url) async {
  final uri = Uri.parse(url);
  if (!await launchUrl(uri, mode: LaunchMode.externalApplication) && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(url)));
  }
}

void showEveryMeshAboutDialog(BuildContext context) {
  final l = context.l10n;
  showAboutDialog(
    context: context,
    applicationName: 'EveryMesh',
    applicationVersion: 'v${upd.appVersion}',
    applicationIcon: Image.asset('assets/everymesh-logo.png', height: 48),
    applicationLegalese: 'GPL-3.0 · ivanik7/EveryMesh',
    children: [
      const SizedBox(height: 8),
      Text(l.aboutDescription),
    ],
  );
}

/// Reusable list tiles for Updates, Web Flasher, Support, GitHub, and About.
/// Works both offline (from ConnectPage) and when connected (from SettingsPage).
class AppInfoTiles extends StatelessWidget {
  const AppInfoTiles({super.key, this.includeUpdates = true});
  final bool includeUpdates;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Column(children: [
      if (includeUpdates)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.system_update_alt),
          title: Text(l.updates),
          subtitle: Text(l.updatesSubtitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const UpdatePage())),
        ),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.usb),
        title: Text(l.appWebFlasher),
        subtitle: Text(l.appWebFlasherSub),
        trailing: const Icon(Icons.open_in_new, size: 18),
        onTap: () => _openExternal(context, _webFlasherUrl),
      ),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.support_agent),
        title: Text(l.appSupport),
        subtitle: Text(l.appSupportSub),
        trailing: const Icon(Icons.open_in_new, size: 18),
        onTap: () => _openExternal(context, _issuesUrl),
      ),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.code),
        title: Text(l.appSourceCode),
        subtitle: const Text('github.com/ivanik7/EveryMesh'),
        trailing: const Icon(Icons.open_in_new, size: 18),
        onTap: () => _openExternal(context, _repoUrl),
      ),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.info_outline),
        title: Text(l.appAbout),
        subtitle: Text('EveryMesh v${upd.appVersion}'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => showEveryMeshAboutDialog(context),
      ),
    ]);
  }
}

/// Standalone App Settings page accessible even without a connected node.
class AppSettingsPage extends StatelessWidget {
  const AppSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: Text(l.settingsApp)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(l.language, style: textTheme.titleMedium),
          const SizedBox(height: 8),
          const LanguageSelector(),
          const Divider(height: 28),
          const AppInfoTiles(includeUpdates: true),
        ],
      ),
    );
  }
}
