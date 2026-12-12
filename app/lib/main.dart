import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';

import 'ble/link.dart';
import 'l10n/l10n.dart';
import 'state/store.dart';
import 'ui/chats_page.dart';
import 'ui/connect_page.dart';
import 'ui/device_page.dart';
import 'ui/map_page.dart';
import 'ui/networks_page.dart';
import 'ui/nodes_page.dart';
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
  int _tab = 0;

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
    if (link.state != LinkState.connected && store.info == null) {
      return const ConnectPage();
    }
    final pages = const [ChatsPage(), NodesPage(), MapPage(), NetworksPage(), DevicePage()];
    final l = context.l10n;
    final titles = [l.tabChats, l.tabNodes, l.tabMap, l.tabNetworks, store.info?.name ?? l.tabDevice];
    final connected = link.state == LinkState.connected;
    return Scaffold(
      appBar: AppBar(
        title: Text(titles[_tab], overflow: TextOverflow.ellipsis),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Row(children: [
              Icon(connected ? Icons.bluetooth_connected : Icons.bluetooth_searching, size: 18, color: connected ? kStar : Colors.orangeAccent),
              const SizedBox(width: 4),
              Text(connected ? (store.status?.mode.localized(l) ?? '') : link.state.localized(l), style: const TextStyle(fontSize: 12)),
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
          NavigationDestination(icon: const Icon(Icons.radar_outlined), selectedIcon: const Icon(Icons.radar), label: l.tabNetworks),
          NavigationDestination(icon: const Icon(Icons.memory_outlined), selectedIcon: const Icon(Icons.memory), label: l.tabDevice),
        ],
      ),
    );
  }
}
