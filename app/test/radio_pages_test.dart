import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:everymesh/ble/link.dart';
import 'package:everymesh/l10n/l10n.dart';
import 'package:everymesh/protocol/companion.dart';
import 'package:everymesh/protocol/radio_tables.dart';
import 'package:everymesh/state/store.dart';
import 'package:everymesh/ui/meshcore_radio_page.dart';
import 'package:everymesh/ui/meshtastic_radio_page.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A connected link that answers GET_RADIO with [node] and SET_RADIO with
/// [onSet] (RADIO echo by default).
class FakeLink extends BleLink {
  FakeLink(this.node) {
    state = LinkState.connected;
  }
  RadioConfig node;
  Identities? identities;
  Response Function(RadioConfig)? onSet;
  final sent = <Request>[];
  final _ctl = StreamController<Response>.broadcast();
  @override
  Stream<Response> get responses => _ctl.stream;
  @override
  Future<void> send(Request req) async {
    sent.add(req);
    if (req is GetIdentities && identities != null) scheduleMicrotask(() => _ctl.add(IdentitiesResponse(identities!)));
    if (req is GetRadio) scheduleMicrotask(() => _ctl.add(RadioResponse(node.copy())));
    if (req is SetRadio) {
      final r = onSet?.call(req.config) ?? RadioResponse(req.config.copy());
      if (r is RadioResponse) node = r.config.copy();
      scheduleMicrotask(() => _ctl.add(r));
    }
  }
}

/// Test node values (arbitrary, not app defaults).
RadioConfig nodeCfg() => RadioConfig(
      meshtastic: MeshtasticRadio(region: 3, preset: 4, channelNum: 1, txPowerDbm: 17, hopLimit: 4, channelName: 'Test', psk: [1]),
      meshCore: MeshCoreRadio(freqKhz: 869618, bandwidthHz: 62500, spreadingFactor: 8, codingRate: 8, txPowerDbm: 14, channels: [MeshCoreChannel.public()]),
      mtEffectiveFreqKhz: 869525,
      mtEffectiveBandwidthHz: 250000,
      mtEffectiveSf: 9,
      mtEffectiveCr: 5,
    );

Widget _app(FakeLink link, Widget home, Locale locale) => MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: LocaleController(locale)),
        ChangeNotifierProvider<BleLink>.value(value: link),
        ChangeNotifierProvider(create: (_) => Store(link)),
      ],
      child: MaterialApp(
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [AppLocalizations.delegate, GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
        home: home,
      ),
    );

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(360 * 3, 760 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

Future<void> _saveAndConfirm(WidgetTester tester, String save, String apply) async {
  await tester.scrollUntilVisible(find.text(save), 200, scrollable: find.byType(Scrollable).first);
  await tester.tap(find.text(save));
  await tester.pumpAndSettle();
  await tester.tap(find.text(apply));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('Meshtastic page (ru): loads, shows effective values, saves only its half', (tester) async {
    _phone(tester);
    final link = FakeLink(nodeCfg());
    await tester.pumpWidget(_app(link, const MeshtasticRadioPage(), const Locale('ru')));
    await tester.pumpAndSettle();
    expect(link.sent.whereType<GetRadio>().length, 1);
    expect(find.text('Сеть Meshtastic'), findsOneWidget);
    expect(find.text('869.525 МГц · BW 250 · SF9 · CR 4/5'), findsOneWidget);
    expect(find.text('EU_868 — Европа 868 МГц'), findsOneWidget);
    expect(find.text('MediumFast'), findsOneWidget);
    expect(find.textContaining('отключат узел от локальной сети'), findsOneWidget);

    // Switch the preset off: custom modem fields appear.
    await tester.tap(find.text('Использовать пресет'));
    await tester.pumpAndSettle();
    expect(find.text('Полоса'), findsOneWidget);

    // Invalid override frequency blocks saving.
    await tester.scrollUntilVisible(find.widgetWithText(TextFormField, 'Переопределить частоту, МГц'), 200, scrollable: find.byType(Scrollable).first);
    await tester.enterText(find.widgetWithText(TextFormField, 'Переопределить частоту, МГц'), '12');
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Сохранить на узле'), 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Сохранить на узле'));
    await tester.pumpAndSettle();
    expect(find.text('Применить радионастройки?'), findsNothing);
    expect(link.sent.whereType<SetRadio>(), isEmpty);
    expect(find.text('Сначала исправьте отмеченные поля.'), findsOneWidget);
    // Let the snack bar go away (it covers the save button).
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.widgetWithText(TextFormField, 'Переопределить частоту, МГц'), -200, scrollable: find.byType(Scrollable).first);
    await tester.enterText(find.widgetWithText(TextFormField, 'Переопределить частоту, МГц'), '869,4');
    await tester.pumpAndSettle();
    await _saveAndConfirm(tester, 'Сохранить на узле', 'Применить');
    final set = link.sent.whereType<SetRadio>().single.config;
    expect(set.meshtastic.usePreset, isFalse);
    // Prefilled from MediumFast when the preset was switched off.
    expect(set.meshtastic.bandwidthHz, 250000);
    expect(set.meshtastic.spreadingFactor, 9);
    expect(set.meshtastic.codingRate, 5);
    expect(set.meshtastic.overrideFreqKhz, 869400);
    expect(set.meshtastic.channelName, 'Test');
    expect(set.meshtastic.psk, [1]);
    expect(set.meshCore, nodeCfg().meshCore);
    expect(find.text('Узел применил настройки.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Meshtastic page shows the node ERROR text', (tester) async {
    _phone(tester);
    final link = FakeLink(nodeCfg())..onSet = (_) => ErrorResponse(14, 'bad region');
    await tester.pumpWidget(_app(link, const MeshtasticRadioPage(), const Locale('en')));
    await tester.pumpAndSettle();
    await _saveAndConfirm(tester, 'Save to node', 'Apply');
    await tester.scrollUntilVisible(find.textContaining('bad region'), -200, scrollable: find.byType(Scrollable).first);
    expect(find.textContaining('The node rejected the settings'), findsOneWidget);
    expect(find.textContaining('bad region'), findsWidgets);
    // Preset mode: custom bandwidth / SF / CR go out as 0.
    final m = link.sent.whereType<SetRadio>().single.config.meshtastic;
    expect(m.usePreset, isTrue);
    expect([m.bandwidthHz, m.spreadingFactor, m.codingRate], [0, 0, 0]);
  });

  testWidgets('Meshtastic: the node refuses region UNSET, so saving is blocked', (tester) async {
    _phone(tester);
    final link = FakeLink(nodeCfg()..meshtastic.region = 0);
    await tester.pumpWidget(_app(link, const MeshtasticRadioPage(), const Locale('en')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Save to node'), 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Save to node'));
    await tester.pumpAndSettle();
    expect(find.text('Apply radio settings?'), findsNothing);
    expect(link.sent.whereType<SetRadio>(), isEmpty);
    await tester.scrollUntilVisible(find.textContaining('Choose a region'), -200, scrollable: find.byType(Scrollable).first);
    expect(find.textContaining('Choose a region'), findsOneWidget);
  });

  testWidgets('MeshCore: at most 8 channels can be added', (tester) async {
    _phone(tester);
    final cfg = nodeCfg()..meshCore.channels = List.generate(8, (i) => MeshCoreChannel('c$i', List.filled(16, i)));
    final link = FakeLink(cfg);
    await tester.pumpWidget(_app(link, const MeshCoreRadioPage(), const Locale('en')));
    await tester.pumpAndSettle();
    final add = find.widgetWithText(OutlinedButton, 'Add channel');
    await tester.scrollUntilVisible(add, 200, scrollable: find.byType(Scrollable).first);
    expect(tester.widget<OutlinedButton>(add).onPressed, isNull);
    expect(find.text('At most 8 channels'), findsOneWidget);
    expect(find.textContaining('overlap'), findsOneWidget);
  });

  testWidgets('Meshtastic custom PSK must be 16 or 32 bytes base64', (tester) async {
    _phone(tester);
    final link = FakeLink(nodeCfg());
    await tester.pumpWidget(_app(link, const MeshtasticRadioPage(), const Locale('en')));
    await tester.pumpAndSettle();
    final psk = find.text('Default key (AQ==)');
    await tester.scrollUntilVisible(psk, 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(psk);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Custom key (base64)').last);
    await tester.pumpAndSettle();
    // A random 32-byte key is proposed.
    final field = find.widgetWithText(TextFormField, 'Key, base64');
    expect(parseMeshtasticPsk(tester.widget<TextFormField>(field).controller!.text)!.length, 32);
    await tester.enterText(field, 'AAAA');
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Save to node'), 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Save to node'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Enter a base64 key of 16 or 32 bytes'), -200, scrollable: find.byType(Scrollable).first);
    expect(find.text('Enter a base64 key of 16 or 32 bytes'), findsOneWidget);
    expect(link.sent.whereType<SetRadio>(), isEmpty);
  });

  testWidgets('MeshCore page (ru): preset, hashtag channel, keeps Meshtastic half', (tester) async {
    _phone(tester);
    final link = FakeLink(nodeCfg());
    await tester.pumpWidget(_app(link, const MeshCoreRadioPage(), const Locale('ru')));
    await tester.pumpAndSettle();
    expect(find.text('Сеть MeshCore'), findsOneWidget);
    expect(find.text('Public'), findsOneWidget);
    expect(find.text('Общеизвестный ключ Public'), findsOneWidget);
    // 869.618 / 62.5 / SF8 / CR8 is recognised as the EU/UK (Narrow) preset.
    expect(find.textContaining('EU/UK (Narrow)'), findsOneWidget);

    // Choose the Canada preset (910.525 / 62.5 / SF7 / CR5).
    await tester.tap(find.textContaining('EU/UK (Narrow)'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Canada ·').last);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextFormField, '910.525'), findsOneWidget);

    // Add a hashtag channel with the key derived from its name.
    final add = find.text('Добавить канал');
    await tester.scrollUntilVisible(add, 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(add);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Имя канала'), '#test');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ключ из #имени'));
    await tester.pumpAndSettle();
    expect(find.text('9cd8fcf22a47333b591d96a2b848b73f'), findsOneWidget);
    await tester.tap(find.text('ОК'));
    await tester.pumpAndSettle();
    expect(find.text('#test'), findsOneWidget);

    await _saveAndConfirm(tester, 'Сохранить на узле', 'Применить');
    final set = link.sent.whereType<SetRadio>().single.config;
    expect(set.meshCore.freqKhz, 910525);
    expect(set.meshCore.spreadingFactor, 7);
    expect(set.meshCore.codingRate, 5);
    expect(set.meshCore.channels.map((c) => c.name), ['Public', '#test']);
    expect(hexOf(set.meshCore.channels[1].secret), '9cd8fcf22a47333b591d96a2b848b73f');
    expect(set.meshtastic, nodeCfg().meshtastic);
    expect(tester.takeException(), isNull);
  });

  testWidgets('MeshCore channel secret validation', (tester) async {
    _phone(tester);
    final link = FakeLink(nodeCfg());
    await tester.pumpWidget(_app(link, const MeshCoreRadioPage(), const Locale('en')));
    await tester.pumpAndSettle();
    final add = find.text('Add channel');
    await tester.scrollUntilVisible(add, 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(add);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Channel name'), 'Private');
    await tester.enterText(find.widgetWithText(TextFormField, 'Secret (hex or base64)'), '1234');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('Enter 32 or 64 hex digits, or base64 of 16 or 32 bytes'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextFormField, 'Secret (hex or base64)'), '00112233445566778899aabbccddeeff');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('Private'), findsOneWidget);
  });

  testWidgets('Meshtastic OK to MQTT switch (ru) is sent', (tester) async {
    _phone(tester);
    final link = FakeLink(nodeCfg());
    await tester.pumpWidget(_app(link, const MeshtasticRadioPage(), const Locale('ru')));
    await tester.pumpAndSettle();
    final sw = find.byKey(const ValueKey('mt-ok-to-mqtt'));
    await tester.scrollUntilVisible(sw, 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('Разрешить шлюзам MQTT выгружать мои сообщения в интернет'), findsOneWidget);
    expect(tester.widget<SwitchListTile>(sw).value, isFalse);
    await tester.tap(sw);
    await tester.pumpAndSettle();
    await _saveAndConfirm(tester, 'Сохранить на узле', 'Применить');
    final set = link.sent.whereType<SetRadio>().single.config;
    expect(set.meshtastic.okToMqtt, isTrue);
    expect(set.meshCore, nodeCfg().meshCore);
  });

  testWidgets('MeshCore node role (ru): selector, hint, link to the repeater settings', (tester) async {
    _phone(tester);
    final link = FakeLink(nodeCfg());
    await tester.pumpWidget(_app(link, const MeshCoreRadioPage(), const Locale('ru')));
    await tester.pumpAndSettle();
    final role = find.text('Клиент (чат)');
    await tester.scrollUntilVisible(role, 200, scrollable: find.byType(Scrollable).first);
    expect(find.textContaining('Настройки → Ретранслятор'), findsNWidgets(2));
    await tester.tap(role);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Комнатный сервер').last);
    await tester.pumpAndSettle();
    await _saveAndConfirm(tester, 'Сохранить на узле', 'Применить');
    final set = link.sent.whereType<SetRadio>().single.config;
    expect(set.meshCore.role, mcRoleRoom);
    expect(set.meshtastic, nodeCfg().meshtastic);

    final open = find.byKey(const ValueKey('mc-role-repeater-link'));
    await tester.scrollUntilVisible(open, -200, scrollable: find.byType(Scrollable).first);
    await tester.tap(open);
    // The fake link does not answer GET_REPEAT: the section keeps loading.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(RepeaterSettingsPage), findsOneWidget);
    expect(find.text('Загрузка настроек ретранслятора…'), findsOneWidget);
    expect(link.sent.whereType<GetRepeat>(), hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('MeshCore second identity (ru): repeater checkbox, name, ID != client, node key', (tester) async {
    _phone(tester);
    final link = FakeLink(nodeCfg())
      ..identities = Identities(meshCorePublicKey: Uint8List.fromList(List.filled(32, 0x3c)), meshCoreName: 'Клиент', meshtasticNum: 1, meshtasticLong: 'a', meshtasticShort: 'b')
      // The node computes the repeater key (first byte = the wanted ID).
      ..onSet = (c) => RadioResponse(c.copy()..meshCore.repeaterPublicKey = Uint8List.fromList(List.filled(32, c.meshCore.repeaterId ?? 0x99)));
    await tester.pumpWidget(_app(link, const MeshCoreRadioPage(), const Locale('ru')));
    await tester.pumpAndSettle();
    expect(link.sent.whereType<GetIdentities>(), hasLength(1));
    final box = find.byKey(const ValueKey('mc-repeater'));
    await tester.scrollUntilVisible(box, 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('Также работать как ретранслятор (отдельное устройство)'), findsOneWidget);
    expect(find.textContaining('как два устройства'), findsOneWidget);
    expect(find.text('Имя ретранслятора'), findsNothing);
    await tester.tap(box);
    await tester.pumpAndSettle();
    expect(find.text('Имя ретранслятора'), findsOneWidget);
    expect(find.text('ID ретранслятора (hex, 1 байт)'), findsOneWidget);
    expect(find.textContaining('ID клиента: 3c'), findsOneWidget);

    // Name required: the form does not validate, nothing to confirm.
    await tester.scrollUntilVisible(find.text('Сохранить на узле'), 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Сохранить на узле'));
    await tester.pumpAndSettle();
    expect(find.text('Применить'), findsNothing);
    expect(link.sent.whereType<SetRadio>(), isEmpty);
    await tester.scrollUntilVisible(find.text('Введите имя длиной от 1 до 31 байта'), -200, scrollable: find.byType(Scrollable).first);

    await tester.enterText(find.byKey(const ValueKey('mc-repeater-name')), 'Тестовый RPT');
    await tester.enterText(find.byKey(const ValueKey('mc-repeater-id')), '3C');
    await tester.pumpAndSettle();
    expect(find.text('Должен отличаться от ID клиента (3c)'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('mc-repeater-id')), 'a7');
    await tester.pumpAndSettle();
    expect(find.text('Должен отличаться от ID клиента (3c)'), findsNothing);

    ScaffoldMessenger.of(tester.element(box)).removeCurrentSnackBar();
    await tester.pumpAndSettle();
    await _saveAndConfirm(tester, 'Сохранить на узле', 'Применить');
    final set = link.sent.whereType<SetRadio>().single.config;
    expect(set.meshCore.repeater, isTrue);
    expect(set.meshCore.repeaterName, 'Тестовый RPT');
    expect(set.meshCore.repeaterId, 0xa7);
    expect(set.meshtastic, nodeCfg().meshtastic);

    // The node-reported key and ID are shown.
    final key = find.byKey(const ValueKey('mc-repeater-key'));
    await tester.scrollUntilVisible(key, 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('ID ретранслятора: a7'), findsOneWidget);
    expect(find.textContaining('a7a7a7a7'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('MeshCore repeater ID empty = automatic', (tester) async {
    _phone(tester);
    final link = FakeLink(nodeCfg()..meshCore.repeaterName = 'R1');
    await tester.pumpWidget(_app(link, const MeshCoreRadioPage(), const Locale('en')));
    await tester.pumpAndSettle();
    final box = find.byKey(const ValueKey('mc-repeater'));
    await tester.scrollUntilVisible(box, 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(box);
    await tester.pumpAndSettle();
    await _saveAndConfirm(tester, 'Save to node', 'Apply');
    final set = link.sent.whereType<SetRadio>().single.config;
    expect(set.meshCore.repeater, isTrue);
    expect(set.meshCore.repeaterName, 'R1');
    expect(set.meshCore.repeaterId, isNull);
  });
}
