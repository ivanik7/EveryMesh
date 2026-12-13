import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';

import 'ble/link.dart';
import 'l10n/l10n.dart';
import 'protocol/battery.dart';
import 'state/store.dart';
import 'ui/app_settings_page.dart';
import 'ui/chats_page.dart';
import 'ui/connect_page.dart';
import 'ui/device_page.dart';
import 'ui/map_page.dart';
import 'ui/nodes_page.dart';
import 'ui/update_page.dart';
import 'ui/widgets.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final link = BleLink();
  final locale = await LocaleController.load();
  runApp(MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: locale),
      ChangeNotifierProvider.value(value: link),
      ChangeNotifierProvider(create: (_) => Store(link)),
    ],
    child: const EveryMeshApp(),
  ));
}

class EveryMeshApp extends StatelessWidget {
  const EveryMeshApp({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(seedColor: kStar, brightness: Brightness.dark, surface: const Color(0xFF0E1620));
    return MaterialApp(
      onGenerateTitle: (context) => context.l10n.appTitle,
      debugShowCheckedModeBanner: false,
      // null = follow the phone's language; unsupported languages fall back
      // to the first supported locale (English).
      locale: context.watch<LocaleController>().locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (context, child) {
        // Texts the store writes itself (previews, log) follow the UI.
        context.read<Store>().l10n = context.l10n;
        return child!;
      },
      theme: ThemeData(colorScheme: scheme, useMaterial3: true, scaffoldBackgroundColor: const Color(0xFF0B1118), appBarTheme: const AppBarTheme(backgroundColor: Color(0xFF0E1620))),
      home: const Shell(),
    );
  }
}

class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with WidgetsBindingObserver {
  // Start on the Connections / Device tab when disconnected so users can
  // connect immediately while still having full access to Map, Chats, Settings.
  int _tab = 4;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    context.read<Store>().inForeground = state == AppLifecycleState.resumed;
  }

  @override
  Widget build(BuildContext context) {
    final link = context.watch<BleLink>();
    final store = context.watch<Store>();
    final connected = link.state == LinkState.connected;
    final hasNode = connected || store.info != null;
    final pages = [
      const ChatsPage(),
      const NodesPage(),
      const MapPage(),
      const SettingsHubPage(),
      hasNode ? const DevicePage() : const ConnectPage(embedded: true),
    ];
    final l = context.l10n;
    final titles = [
      l.tabChats,
      l.tabNodes,
      l.tabMap,
      l.settings,
      hasNode ? (store.info?.name ?? l.tabConnections) : l.tabConnections,
    ];
    final linkIcon = connected
        ? (link.transport == LinkTransport.wifi ? Icons.wifi : Icons.bluetooth_connected)
        : (link.state == LinkState.connecting || link.state == LinkState.reconnecting
            ? (link.transport == LinkTransport.wifi ? Icons.wifi_find : Icons.bluetooth_searching)
            : Icons.portable_wifi_off);
    final linkColor = connected
        ? kStar
        : (link.state == LinkState.connecting || link.state == LinkState.reconnecting
            ? Colors.orangeAccent
            : Colors.redAccent);
    return Scaffold(
      appBar: AppBar(
        title: Text(titles[_tab], overflow: TextOverflow.ellipsis),
        actions: [
          if (store.status != null && connected)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: _BatteryBadge(mv: store.status!.batteryMv),
            ),
          if (!connected) ...[
            IconButton(
              tooltip: l.updates,
              icon: const Icon(Icons.system_update_alt),
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const UpdatePage())),
            ),
            IconButton(
              tooltip: l.settingsApp,
              icon: const Icon(Icons.settings_outlined),
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const AppSettingsPage())),
            ),
          ] else
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Row(children: [
                Icon(linkIcon, size: 18, color: linkColor),
                const SizedBox(width: 4),
                Text(store.status?.mode.localized(l) ?? '', style: const TextStyle(fontSize: 12)),
              ]),
            ),
        ],
      ),
      body: pages[_tab],
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: [
          NavigationDestination(icon: Badge(isLabelVisible: store.unreadTotal > 0, label: Text('${store.unreadTotal}'), child: const Icon(Icons.forum_outlined)), selectedIcon: const Icon(Icons.forum), label: l.tabChats),
          NavigationDestination(icon: Badge(isLabelVisible: store.nodes.isNotEmpty, label: Text('${store.nodes.length}'), child: const Icon(Icons.hub_outlined)), selectedIcon: const Icon(Icons.hub), label: l.tabNodes),
          NavigationDestination(icon: const Icon(Icons.map_outlined), selectedIcon: const Icon(Icons.map), label: l.tabMap),
          NavigationDestination(icon: const Icon(Icons.settings_outlined), selectedIcon: const Icon(Icons.settings), label: l.settings),
          NavigationDestination(
            icon: Icon(connected ? (link.transport == LinkTransport.wifi ? Icons.wifi : Icons.bluetooth_connected) : Icons.portable_wifi_off, color: connected ? kStar : Colors.redAccent),
            selectedIcon: Icon(connected ? (link.transport == LinkTransport.wifi ? Icons.wifi : Icons.bluetooth_connected) : Icons.portable_wifi_off, color: connected ? kStar : Colors.redAccent),
            label: l.tabConnections,
          ),
        ],
      ),
    );
  }
}

/// Compact battery icon with percentage label for the top app bar.
class _BatteryBadge extends StatelessWidget {
  const _BatteryBadge({required this.mv});
  final int mv;

  @override
  Widget build(BuildContext context) {
    if (mv == 0) {
      return const Tooltip(
        message: 'USB / no battery',
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.battery_unknown, size: 18, color: Colors.white54),
          SizedBox(width: 2),
          Text('USB', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Colors.white54)),
        ]),
      );
    }
    final pct = batteryPercentFromMv(mv);
    final charging = mv > 4200;
    final color = charging
        ? const Color(0xFF4CD964)
        : (pct <= 15 ? Colors.redAccent : (pct <= 35 ? Colors.amber : Colors.white70));
    final icon = charging
        ? Icons.battery_charging_full
        : (pct >= 90
            ? Icons.battery_full
            : pct >= 70
                ? Icons.battery_6_bar
                : pct >= 55
                    ? Icons.battery_5_bar
                    : pct >= 40
                        ? Icons.battery_4_bar
                        : pct >= 25
                            ? Icons.battery_2_bar
                            : Icons.battery_1_bar);
    return Tooltip(
      message: '${(mv / 1000).toStringAsFixed(2)} V${charging ? ' (USB)' : ''}',
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 2),
        Text('$pct%', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color)),
      ]),
    );
  }
}
