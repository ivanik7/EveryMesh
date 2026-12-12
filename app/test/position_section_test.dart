import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:everymesh/ble/link.dart';
import 'package:everymesh/l10n/l10n.dart';
import 'package:everymesh/protocol/companion.dart';
import 'package:everymesh/state/store.dart';
import 'package:everymesh/ui/position_section.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A connected link answering GET_POSITION_CFG with [node] and
/// SET_POSITION_CFG with [onSet] (POSITION_CFG echo by default).
class FakeLink extends BleLink {
  FakeLink(this.node) {
    state = LinkState.connected;
  }
  PositionConfig node;
  Response Function(PositionConfig)? onSet;
  final sent = <Request>[];
  final _ctl = StreamController<Response>.broadcast();
  @override
  Stream<Response> get responses => _ctl.stream;
  @override
  Future<void> send(Request req) async {
    sent.add(req);
    if (req is GetPositionConfig) scheduleMicrotask(() => _ctl.add(PositionConfigResponse(node.copy())));
    if (req is SetPositionConfig) {
      final r = onSet?.call(req.config) ?? PositionConfigResponse(req.config.copy());
      if (r is PositionConfigResponse) node = r.config.copy();
      scheduleMicrotask(() => _ctl.add(r));
    }
  }
}

Widget _app(FakeLink link, Locale locale) => MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: LocaleController(locale)),
        ChangeNotifierProvider<BleLink>.value(value: link),
        ChangeNotifierProvider(create: (_) => Store(link)),
      ],
      child: MaterialApp(
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [AppLocalizations.delegate, GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
        home: Scaffold(body: ListView(padding: const EdgeInsets.all(16), children: const [PositionSection(initiallyExpanded: true)])),
      ),
    );

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(320 * 3, 2000 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('position section (ru): loads, edits, saves SET_POSITION_CFG', (tester) async {
    _phone(tester);
    final link = FakeLink(PositionConfig());
    await tester.pumpWidget(_app(link, const Locale('ru')));
    await tester.pumpAndSettle();
    expect(link.sent.whereType<GetPositionConfig>().length, 1);
    expect(find.text('Передавать координаты телефона на ноду'), findsOneWidget);
    expect(find.text('Рассылать позицию в Meshtastic'), findsOneWidget);
    expect(find.text('Добавлять координаты в анонсы MeshCore'), findsOneWidget);
    expect(find.text('15 мин'), findsOneWidget);
    expect(find.text('≈ 2,9 км (13 бит)'), findsOneWidget);

    await tester.tap(find.text('Рассылать позицию в Meshtastic'));
    await tester.pumpAndSettle();
    // Broadcasting without the phone position: the hint shows up.
    expect(find.textContaining('сначала включите'), findsOneWidget);

    await tester.tap(find.text('≈ 2,9 км (13 бит)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('≈ 364 м (16 бит)').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('15 мин'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('30 мин').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Добавлять координаты в анонсы MeshCore'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Сохранить настройки местоположения'));
    await tester.pumpAndSettle();
    final set = link.sent.whereType<SetPositionConfig>().single;
    expect(set.encode(), [0xaa, 0x07, 0x00, 0x1e, 0x03, 0x08, 0x07, 0x00, 0x00, 0x10]);
    expect(find.text('Узел сохранил настройки местоположения.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('position section (en): node ERROR is shown', (tester) async {
    _phone(tester);
    final link = FakeLink(PositionConfig(mtBroadcast: true, mtIntervalS: 90, mtPrecisionBits: 5))..onSet = (_) => ErrorResponse(3, 'interval');
    await tester.pumpWidget(_app(link, const Locale('en')));
    await tester.pumpAndSettle();
    // Values outside the menus are kept and shown.
    expect(find.textContaining('(5 bits)'), findsOneWidget);
    await tester.tap(find.text('Save position settings'));
    await tester.pumpAndSettle();
    expect(find.textContaining('The node rejected the settings'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
