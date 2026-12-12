/// Localization helpers: `context.l10n`, the app language override, and
/// localized labels for protocol enums (the protocol layer stays
/// language-neutral; every user-visible label is built here from the ARB
/// strings in app_en.arb / app_ru.arb).
library;

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ble/link.dart';
import '../protocol/companion.dart' as p;
import '../protocol/share_links.dart' as sl;
import 'app_localizations.dart';

export 'app_localizations.dart';

extension L10nContext on BuildContext {
  AppLocalizations get l10n => AppLocalizations.of(this);

  /// Locale name for intl formatters (DateFormat), e.g. `ru` or `en`.
  String get localeName => l10n.localeName;
}

/// In-app language override: null = follow the phone's system language.
class LocaleController extends ChangeNotifier {
  LocaleController([this._locale]);

  static const _prefKey = 'appLocale';
  Locale? _locale;
  Locale? get locale => _locale;

  /// Reads the saved choice ('' or absent = system).
  static Future<LocaleController> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final code = prefs.getString(_prefKey) ?? '';
      return LocaleController(code.isEmpty ? null : Locale(code));
    } catch (_) {
      return LocaleController();
    }
  }

  Future<void> setLocale(Locale? locale) async {
    _locale = locale;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefKey, locale?.languageCode ?? '');
    } catch (_) {}
  }
}

// ------------------------------------------------------------ relative time

/// Compact age for lists: `5m` / `5 мин`.
String agoCompactSeconds(AppLocalizations l, int s) {
  if (s < 60) return l.agoSecondsShort('${s < 0 ? 0 : s}');
  if (s < 3600) return l.agoMinutesShort('${s ~/ 60}');
  if (s < 86400) return l.agoHoursShort('${s ~/ 3600}');
  return l.agoDaysShort('${s ~/ 86400}');
}

String agoCompact(AppLocalizations l, DateTime t) => agoCompactSeconds(l, DateTime.now().difference(t).inSeconds);

/// Full "time ago" with plural forms: `5 minutes ago` / `5 минут назад`.
/// [s] is seconds; 0xFFFFFFFF means never heard.
String agoLong(AppLocalizations l, int s) {
  if (s == 0xFFFFFFFF) return l.timeNever;
  if (s < 5) return l.agoJustNow;
  if (s < 60) return l.agoSeconds(s);
  if (s < 3600) return l.agoMinutes(s ~/ 60);
  if (s < 86400) return l.agoHours(s ~/ 3600);
  return l.agoDays(s ~/ 86400);
}

/// Compact "time ago" for dense rows: `5m ago` / `5 мин назад`.
String agoShort(AppLocalizations l, int s) => s == 0xFFFFFFFF ? l.timeNever : l.agoShortSuffix(agoCompactSeconds(l, s));

// ------------------------------------------------------------ enum labels

extension ProtoL10n on p.Proto {
  /// Network names are proper nouns and stay untranslated.
  String localized(AppLocalizations l) => this == p.Proto.unknown ? l.protoUnknown : label;
}

extension ModeL10n on p.Mode {
  String localized(AppLocalizations l) => switch (this) {
        p.Mode.scan => l.modeScan,
        p.Mode.meshCore => l.modeMeshCore,
        p.Mode.meshtastic => l.modeMeshtastic,
      };

  String description(AppLocalizations l) => switch (this) {
        p.Mode.scan => l.modeScanDesc,
        p.Mode.meshCore => l.modeMeshCoreDesc,
        p.Mode.meshtastic => l.modeMeshtasticDesc,
      };
}

extension SecurityL10n on p.Security {
  String shortLabel(AppLocalizations l) => switch (this) {
        p.Security.none => l.secShortNone,
        p.Security.e2e => l.secShortE2e,
        p.Security.envelope => l.secShortEnvelope,
        p.Security.group => l.secShortGroup,
        p.Security.channel => l.secShortChannel,
        p.Security.direct => l.secShortDirect,
        p.Security.bridged => l.secShortBridged,
        p.Security.plain => l.secShortPlain,
        p.Security.opaque => l.secShortOpaque,
      };

  String longLabel(AppLocalizations l) => switch (this) {
        p.Security.none => l.secNone,
        p.Security.e2e => l.secE2e,
        p.Security.envelope => l.secEnvelope,
        p.Security.group => l.secGroup,
        p.Security.channel => l.secChannel,
        p.Security.direct => l.secDirect,
        p.Security.bridged => l.secBridged,
        p.Security.plain => l.secPlain,
        p.Security.opaque => l.secOpaque,
      };
}

extension DeliveryL10n on p.Delivery {
  String localized(AppLocalizations l) => switch (this) {
        p.Delivery.queued => l.deliveryQueued,
        p.Delivery.sent => l.deliverySent,
        p.Delivery.hopAcked => l.deliveryHopAcked,
        p.Delivery.delivered => l.deliveryDelivered,
        p.Delivery.stored => l.deliveryStored,
        p.Delivery.failed => l.deliveryFailed,
      };
}

extension WifiStateL10n on p.WifiState {
  String localized(AppLocalizations l) => switch (this) {
        p.WifiState.off => l.wifiStateOff,
        p.WifiState.connecting => l.wifiStateConnecting,
        p.WifiState.connected => l.wifiStateConnected,
        p.WifiState.failed => l.wifiStateFailed,
      };
}

extension LinkStateL10n on LinkState {
  String localized(AppLocalizations l) => switch (this) {
        LinkState.off => l.linkStateOff,
        LinkState.scanning => l.linkStateScanning,
        LinkState.connecting => l.linkStateConnecting,
        LinkState.connected => l.linkStateConnected,
        LinkState.reconnecting => l.linkStateReconnecting,
      };
}

String linkErrorText(AppLocalizations l, LinkError e, String detail) => switch (e) {
      LinkError.unsupported => l.linkErrUnsupported,
      LinkError.locationOff => l.linkErrLocationOff,
      LinkError.bluetoothOff => l.linkErrBluetoothOff,
      LinkError.scanFailed => l.linkErrScan(detail),
      LinkError.connectFailed => l.linkErrConnect,
    };

/// Node role (wire value 0 normal, 1 leaf, 2 anchor).
String roleName(AppLocalizations l, int role) => switch (role) {
      0 => l.roleNormal,
      1 => l.roleLeaf,
      2 => l.roleAnchor,
      _ => l.roleUnknown('$role'),
    };

String roleDescription(AppLocalizations l, int role) => switch (role) {
      1 => l.roleDescLeaf,
      2 => l.roleDescAnchor,
      _ => l.roleDescNormal,
    };

/// Radio profile (wire value, see SET_SETTINGS).
List<String> profileNames(AppLocalizations l) => [l.profileEu868, l.profileEu868Long, l.profileEu868Fast, l.profileUs915];

/// Companion protocol error codes.
String errorText(AppLocalizations l, int code) => switch (code) {
      1 => l.errBadFrame,
      2 => l.errUnknownRequest,
      3 => l.errNoRoute,
      4 => l.errQueueFull,
      5 => l.errUnsupported,
      6 => l.errBusy,
      10 => l.errNoAck,
      11 => l.errNoSession,
      12 => l.errNoKey,
      13 => l.errTooLarge,
      14 => l.errRejected,
      _ => l.errCode('$code'),
    };

/// MeshCore contact type (1 chat, 2 repeater, 3 room server, 4 sensor).
String meshCoreType(AppLocalizations l, int t) => switch (t) {
      1 => l.mcTypeChat,
      2 => l.mcTypeRepeater,
      3 => l.mcTypeRoom,
      4 => l.mcTypeSensor,
      _ => l.mcTypeOther('$t'),
    };

String invalidLinkReason(AppLocalizations l, sl.InvalidLink r) => switch (r.kind) {
      sl.InvalidLinkKind.meshCoreBadKey => l.invalidMeshCoreKey,
      sl.InvalidLinkKind.meshCoreUnknown => l.invalidMeshCoreUnknown,
      sl.InvalidLinkKind.meshtasticUnknownKind => l.invalidMeshtasticKind(r.detail),
      sl.InvalidLinkKind.meshtasticBadContact => l.invalidMeshtasticContact(r.detail),
      sl.InvalidLinkKind.notALink => l.invalidNotALink,
    };

String radioSummary(AppLocalizations l, p.NodeInfo i) =>
    l.radioSummary((i.frequencyHz / 1e6).toStringAsFixed(3), '${i.bandwidthHz ~/ 1000}', '${i.spreadingFactor}', '${i.codingRate}', '${i.txPowerDbm}');

/// Human name of a Meshtastic RegionCode (config.proto number).
String mtRegionName(AppLocalizations l, int code) => switch (code) {
      0 => l.mtRegionUnset,
      1 => l.mtRegionUs,
      2 => l.mtRegionEu433,
      3 => l.mtRegionEu868,
      4 => l.mtRegionCn,
      5 => l.mtRegionJp,
      6 => l.mtRegionAnz,
      7 => l.mtRegionKr,
      8 => l.mtRegionTw,
      9 => l.mtRegionRu,
      10 => l.mtRegionIn,
      11 => l.mtRegionNz865,
      12 => l.mtRegionTh,
      13 => l.mtRegionLora24,
      14 => l.mtRegionUa433,
      15 => l.mtRegionUa868,
      16 => l.mtRegionMy433,
      17 => l.mtRegionMy919,
      18 => l.mtRegionSg923,
      19 => l.mtRegionPh433,
      20 => l.mtRegionPh868,
      21 => l.mtRegionPh915,
      22 => l.mtRegionAnz433,
      23 => l.mtRegionKz433,
      24 => l.mtRegionKz863,
      25 => l.mtRegionNp865,
      26 => l.mtRegionBr902,
      _ => l.mtRegionUnknown('$code'),
    };
