import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:everymesh/ble/link.dart';
import 'package:everymesh/l10n/l10n.dart';
import 'package:everymesh/protocol/companion.dart';
import 'package:everymesh/state/store.dart';
import 'package:everymesh/ui/chats_page.dart';
import 'package:everymesh/ui/networks_page.dart';
import 'package:everymesh/ui/settings_page.dart';
import 'package:everymesh/ui/trace_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _app(Widget home, {Locale? locale, LocaleController? controller}) {
  final link = BleLink();
  return MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: controller ?? LocaleController(locale)),
      ChangeNotifierProvider.value(value: link),
      ChangeNotifierProvider(create: (_) => Store(link)),
    ],
    child: Builder(
      builder: (context) => MaterialApp(
        locale: context.watch<LocaleController>().locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [AppLocalizations.delegate, GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
        home: Scaffold(body: home),
      ),
    ),
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('chats page renders in Russian under Locale(ru)', (tester) async {
    await tester.pumpWidget(_app(const ChatsPage(), locale: const Locale('ru')));
    await tester.pumpAndSettle();
    expect(find.text('Переписок пока нет'), findsOneWidget);
    expect(find.text('No conversations yet'), findsNothing);
  });

  testWidgets('networks page in Russian: mode labels, no overflow', (tester) async {
    tester.view.physicalSize = const Size(360 * 3, 740 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(const NetworksPage(), locale: const Locale('ru')));
    await tester.pumpAndSettle();
    expect(find.text('Только MeshCore'), findsOneWidget);
    expect(find.text('Режим радио'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final page in <(String, Widget)>[('settings', const SettingsPage()), ('networks', const NetworksPage()), ('chats', const ChatsPage())]) {
    testWidgets('${page.$1} page fits a narrow 320 dp phone in Russian', (tester) async {
      tester.view.physicalSize = const Size(320 * 2, 640 * 2);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_app(page.$2, locale: const Locale('ru')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('settings page has the repeater section in Russian', (tester) async {
    tester.view.physicalSize = const Size(360 * 2, 3000 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(const SettingsPage(), locale: const Locale('ru')));
    await tester.pumpAndSettle();
    expect(find.text('Ретранслятор'), findsOneWidget);
    await tester.tap(find.text('Ретранслятор'));
    await tester.pumpAndSettle();
    // Not connected: the section says so instead of loading forever.
    expect(find.text('Нет подключения к узлу.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('settings page has the position section in Russian (320 dp)', (tester) async {
    tester.view.physicalSize = const Size(320 * 2, 3000 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(const SettingsPage(), locale: const Locale('ru')));
    await tester.pumpAndSettle();
    expect(find.text('Местоположение'), findsOneWidget);
    await tester.tap(find.text('Местоположение'));
    await tester.pumpAndSettle();
    expect(find.text('Передавать координаты телефона на ноду'), findsOneWidget);
    expect(find.text('Нет подключения к узлу.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('trace result sheet: hops both ways, SNR, unknown SNR, RTT (ru, 320 dp)', (tester) async {
    tester.view.physicalSize = const Size(320 * 2, 640 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final r = TraceResultResponse(
      proto: Proto.meshtastic,
      target: NodeId.meshtastic(0x296f45ab),
      reached: true,
      rttMs: 4100,
      towards: [TraceHop(NodeId.meshtastic(0x11223344), 24), TraceHop(NodeId.meshtastic(0x296f45ab), TraceHop.snrUnknown)],
      back: [TraceHop(NodeId.meshtastic(0x55667788), -10)],
    );
    await tester.pumpWidget(_app(TraceResultSheet(name: 'Очень длинное имя тестового узла', target: r.target, result: r), locale: const Locale('ru')));
    await tester.pumpAndSettle();
    expect(find.text('Туда'), findsOneWidget);
    expect(find.text('Обратно'), findsOneWidget);
    expect(find.text('Туда и обратно: 4100 мс'), findsOneWidget);
    expect(find.text('SNR 6 дБ'), findsOneWidget);
    expect(find.text('SNR ? дБ'), findsOneWidget);
    expect(find.text('SNR -2,5 дБ'), findsOneWidget);
    expect(find.text('!11223344'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('trace result sheet: timeout says no answer', (tester) async {
    await tester.pumpWidget(_app(TraceResultSheet(name: 'A', target: NodeId.meshCore([0xab]), result: null), locale: const Locale('ru')));
    await tester.pumpAndSettle();
    expect(find.text('Нет ответа'), findsOneWidget);
  });

  testWidgets('falls back to English for an unsupported system locale', (tester) async {
    await tester.pumpWidget(_app(const ChatsPage(), locale: const Locale('de')));
    await tester.pumpAndSettle();
    expect(find.text('No conversations yet'), findsOneWidget);
  });

  testWidgets('language override switches at once and is persisted', (tester) async {
    final ctl = LocaleController();
    await tester.pumpWidget(_app(const ListTile(title: LanguageSelector()), controller: ctl, locale: null));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Русский'));
    await tester.pumpAndSettle();
    expect(find.text('Как в системе'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('appLocale'), 'ru');
    expect((await LocaleController.load()).locale, const Locale('ru'));
  });

  test('Russian plural forms', () {
    final ru = lookupAppLocalizations(const Locale('ru'));
    expect(ru.agoMinutes(1), '1 минуту назад');
    expect(ru.agoMinutes(3), '3 минуты назад');
    expect(ru.agoMinutes(5), '5 минут назад');
    expect(ru.agoMinutes(11), '11 минут назад');
    expect(ru.agoMinutes(21), '21 минуту назад');
    expect(ru.hopsCount(2), '2 хопа');
    expect(ru.nodesCount(25), '25 узлов');
    expect(agoLong(ru, 7200), '2 часа назад');
    expect(agoLong(ru, 0xFFFFFFFF), 'никогда');
    final en = lookupAppLocalizations(const Locale('en'));
    expect(en.agoMinutes(1), '1 minute ago');
    expect(en.hopsCount(3), '3 hops');
  });

  test('enum labels are localized', () {
    final ru = lookupAppLocalizations(const Locale('ru'));
    expect(Mode.scan.localized(ru), 'Скан (обе сети)');
    expect(Security.direct.shortLabel(ru), 'ЛС');
    expect(Delivery.delivered.localized(ru), 'доставлено');
    expect(WifiState.connected.localized(ru), 'Подключён');
    expect(errorText(ru, 3), 'нет маршрута');
  });

  group('UTF-8 strings on the wire', () {
    test('Cyrillic is clipped on a character boundary', () {
      // 'Привет' = 12 bytes, 2 per letter: an odd limit must not split one.
      expect(utf8.decode(utf8Clip('Привет', 5)), 'Пр');
      expect(utf8Clip('Привет', 5).length, 4);
      expect(utf8ClipString('Привет', 12), 'Привет');
      // 4-byte emoji after ASCII.
      expect(utf8ClipString('ab😀', 4), 'ab');
    });

    test('long Cyrillic text in SEND_TEXT stays valid UTF-8', () {
      final text = 'Ж' * 200; // 400 bytes > 255
      final frame = SendText(NodeId.broadcast(Proto.meshCore), text).encode();
      // 0xAA len16 | type | id(proto, len 0) | reliability | str
      final strLen = frame[3 + 1 + 2 + 1];
      final bytes = frame.sublist(3 + 1 + 2 + 1 + 1);
      expect(strLen, 254);
      expect(bytes.length, strLen);
      expect(utf8.decode(bytes), 'Ж' * 127);
    });

    test('Cyrillic names round-trip through SET_NAME', () {
      final frame = SetName('Тестовый узел').encode();
      final n = frame[4];
      expect(utf8.decode(frame.sublist(5, 5 + n)), 'Тестовый узел');
    });
  });
}
