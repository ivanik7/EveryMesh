import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_ru.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('ru'),
  ];

  /// No description provided for @appTitle.
  ///
  /// In en, this message translates to:
  /// **'EveryMesh'**
  String get appTitle;

  /// No description provided for @cancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancel;

  /// No description provided for @save.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get save;

  /// No description provided for @ok.
  ///
  /// In en, this message translates to:
  /// **'OK'**
  String get ok;

  /// No description provided for @add.
  ///
  /// In en, this message translates to:
  /// **'Add'**
  String get add;

  /// No description provided for @copy.
  ///
  /// In en, this message translates to:
  /// **'Copy'**
  String get copy;

  /// No description provided for @share.
  ///
  /// In en, this message translates to:
  /// **'Share'**
  String get share;

  /// No description provided for @delete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get delete;

  /// No description provided for @refresh.
  ///
  /// In en, this message translates to:
  /// **'Refresh'**
  String get refresh;

  /// No description provided for @linkCopied.
  ///
  /// In en, this message translates to:
  /// **'Link copied'**
  String get linkCopied;

  /// No description provided for @noName.
  ///
  /// In en, this message translates to:
  /// **'(no name)'**
  String get noName;

  /// No description provided for @failedWithError.
  ///
  /// In en, this message translates to:
  /// **'Failed: {error}'**
  String failedWithError(String error);

  /// No description provided for @notConnected.
  ///
  /// In en, this message translates to:
  /// **'Not connected to the node.'**
  String get notConnected;

  /// The user themself, e.g. in a route "me > relay > node"
  ///
  /// In en, this message translates to:
  /// **'me'**
  String get me;

  /// No description provided for @tabChats.
  ///
  /// In en, this message translates to:
  /// **'Chats'**
  String get tabChats;

  /// No description provided for @tabNodes.
  ///
  /// In en, this message translates to:
  /// **'Nodes'**
  String get tabNodes;

  /// No description provided for @tabMap.
  ///
  /// In en, this message translates to:
  /// **'Map'**
  String get tabMap;

  /// No description provided for @tabNetworks.
  ///
  /// In en, this message translates to:
  /// **'Networks'**
  String get tabNetworks;

  /// No description provided for @tabDevice.
  ///
  /// In en, this message translates to:
  /// **'Device'**
  String get tabDevice;

  /// No description provided for @linkStateOff.
  ///
  /// In en, this message translates to:
  /// **'off'**
  String get linkStateOff;

  /// No description provided for @linkStateScanning.
  ///
  /// In en, this message translates to:
  /// **'scanning'**
  String get linkStateScanning;

  /// No description provided for @linkStateConnecting.
  ///
  /// In en, this message translates to:
  /// **'connecting'**
  String get linkStateConnecting;

  /// No description provided for @linkStateConnected.
  ///
  /// In en, this message translates to:
  /// **'connected'**
  String get linkStateConnected;

  /// No description provided for @linkStateReconnecting.
  ///
  /// In en, this message translates to:
  /// **'reconnecting'**
  String get linkStateReconnecting;

  /// No description provided for @linkErrUnsupported.
  ///
  /// In en, this message translates to:
  /// **'Bluetooth is not supported on this phone.'**
  String get linkErrUnsupported;

  /// No description provided for @linkErrLocationOff.
  ///
  /// In en, this message translates to:
  /// **'Turn on Location: Android requires it to scan for Bluetooth devices (the app does not use your location).'**
  String get linkErrLocationOff;

  /// No description provided for @linkErrBluetoothOff.
  ///
  /// In en, this message translates to:
  /// **'Turn on Bluetooth to find your node.'**
  String get linkErrBluetoothOff;

  /// No description provided for @linkErrScan.
  ///
  /// In en, this message translates to:
  /// **'Could not scan: {detail}'**
  String linkErrScan(String detail);

  /// No description provided for @linkErrConnect.
  ///
  /// In en, this message translates to:
  /// **'Could not connect to the node. Is it powered and in range?'**
  String get linkErrConnect;

  /// No description provided for @connectTagline.
  ///
  /// In en, this message translates to:
  /// **'One mesh client. Three networks.'**
  String get connectTagline;

  /// No description provided for @connectScanning.
  ///
  /// In en, this message translates to:
  /// **'Scanning…'**
  String get connectScanning;

  /// No description provided for @connectScan.
  ///
  /// In en, this message translates to:
  /// **'Scan for nodes'**
  String get connectScan;

  /// No description provided for @openSettings.
  ///
  /// In en, this message translates to:
  /// **'Open settings'**
  String get openSettings;

  /// No description provided for @tryAgain.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get tryAgain;

  /// No description provided for @connectReconnecting.
  ///
  /// In en, this message translates to:
  /// **'Reconnecting to your node…'**
  String get connectReconnecting;

  /// No description provided for @connectConnecting.
  ///
  /// In en, this message translates to:
  /// **'Connecting…'**
  String get connectConnecting;

  /// No description provided for @connectStop.
  ///
  /// In en, this message translates to:
  /// **'Stop'**
  String get connectStop;

  /// No description provided for @connectEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'No EveryMesh nodes yet'**
  String get connectEmptyTitle;

  /// No description provided for @connectEmptyBody.
  ///
  /// In en, this message translates to:
  /// **'Power the node: it advertises as MS-xxxx.\nMake sure Bluetooth and location are on.'**
  String get connectEmptyBody;

  /// No description provided for @language.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get language;

  /// No description provided for @languageSystem.
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get languageSystem;

  /// No description provided for @languageRussian.
  ///
  /// In en, this message translates to:
  /// **'Русский'**
  String get languageRussian;

  /// No description provided for @languageEnglish.
  ///
  /// In en, this message translates to:
  /// **'English'**
  String get languageEnglish;

  /// No description provided for @chatsEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'No conversations yet'**
  String get chatsEmptyTitle;

  /// No description provided for @chatsEmptyBody.
  ///
  /// In en, this message translates to:
  /// **'Messages from MeshCore and Meshtastic land here. Start one from a node or a contact, or open a channel with +.'**
  String get chatsEmptyBody;

  /// No description provided for @newChatTooltip.
  ///
  /// In en, this message translates to:
  /// **'New chat'**
  String get newChatTooltip;

  /// No description provided for @chatsLongFastSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Meshtastic default channel (shared key)'**
  String get chatsLongFastSubtitle;

  /// No description provided for @chatsPublicSubtitle.
  ///
  /// In en, this message translates to:
  /// **'MeshCore public channel (shared key)'**
  String get chatsPublicSubtitle;

  /// No description provided for @contacts.
  ///
  /// In en, this message translates to:
  /// **'Contacts'**
  String get contacts;

  /// No description provided for @chatsContactsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'{count} saved · scan a QR or paste a link'**
  String chatsContactsSubtitle(String count);

  /// No description provided for @myQrCode.
  ///
  /// In en, this message translates to:
  /// **'My QR code'**
  String get myQrCode;

  /// No description provided for @chatsMyQrSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Share this node with MeshCore / Meshtastic apps'**
  String get chatsMyQrSubtitle;

  /// Chat list preview of my own last message
  ///
  /// In en, this message translates to:
  /// **'you: {text}'**
  String previewYou(String text);

  /// No description provided for @threadGone.
  ///
  /// In en, this message translates to:
  /// **'This conversation no longer exists.'**
  String get threadGone;

  /// No description provided for @threadHint.
  ///
  /// In en, this message translates to:
  /// **'Message {title}…'**
  String threadHint(String title);

  /// No description provided for @sendTooltip.
  ///
  /// In en, this message translates to:
  /// **'Send'**
  String get sendTooltip;

  /// No description provided for @detailsFrom.
  ///
  /// In en, this message translates to:
  /// **'From'**
  String get detailsFrom;

  /// No description provided for @detailsPath.
  ///
  /// In en, this message translates to:
  /// **'Path'**
  String get detailsPath;

  /// No description provided for @pathDirect.
  ///
  /// In en, this message translates to:
  /// **'Direct (heard from the sender)'**
  String get pathDirect;

  /// No description provided for @pathRelayUnknown.
  ///
  /// In en, this message translates to:
  /// **'{hops}, relay unknown'**
  String pathRelayUnknown(String hops);

  /// No description provided for @pathVia.
  ///
  /// In en, this message translates to:
  /// **'{hops} · via {via}'**
  String pathVia(String hops, String via);

  /// No description provided for @detailsSignal.
  ///
  /// In en, this message translates to:
  /// **'Signal'**
  String get detailsSignal;

  /// No description provided for @signalAtLastHop.
  ///
  /// In en, this message translates to:
  /// **'{rssi} dBm at the last hop'**
  String signalAtLastHop(String rssi);

  /// No description provided for @detailsSecurity.
  ///
  /// In en, this message translates to:
  /// **'Security'**
  String get detailsSecurity;

  /// No description provided for @detailsTime.
  ///
  /// In en, this message translates to:
  /// **'Time'**
  String get detailsTime;

  /// No description provided for @detailsDelivery.
  ///
  /// In en, this message translates to:
  /// **'Delivery'**
  String get detailsDelivery;

  /// No description provided for @detailsSenderPosition.
  ///
  /// In en, this message translates to:
  /// **'Sender position'**
  String get detailsSenderPosition;

  /// No description provided for @traceToSender.
  ///
  /// In en, this message translates to:
  /// **'Trace route to sender'**
  String get traceToSender;

  /// No description provided for @deliveryQueued.
  ///
  /// In en, this message translates to:
  /// **'queued'**
  String get deliveryQueued;

  /// No description provided for @deliverySent.
  ///
  /// In en, this message translates to:
  /// **'sent'**
  String get deliverySent;

  /// No description provided for @deliveryHopAcked.
  ///
  /// In en, this message translates to:
  /// **'accepted by a relay'**
  String get deliveryHopAcked;

  /// No description provided for @deliveryDelivered.
  ///
  /// In en, this message translates to:
  /// **'delivered'**
  String get deliveryDelivered;

  /// No description provided for @deliveryStored.
  ///
  /// In en, this message translates to:
  /// **'stored for later delivery'**
  String get deliveryStored;

  /// No description provided for @deliveryFailed.
  ///
  /// In en, this message translates to:
  /// **'failed'**
  String get deliveryFailed;

  /// No description provided for @errBadFrame.
  ///
  /// In en, this message translates to:
  /// **'bad frame'**
  String get errBadFrame;

  /// No description provided for @errUnknownRequest.
  ///
  /// In en, this message translates to:
  /// **'unknown request'**
  String get errUnknownRequest;

  /// No description provided for @errNoRoute.
  ///
  /// In en, this message translates to:
  /// **'no route'**
  String get errNoRoute;

  /// No description provided for @errQueueFull.
  ///
  /// In en, this message translates to:
  /// **'queue full'**
  String get errQueueFull;

  /// No description provided for @errUnsupported.
  ///
  /// In en, this message translates to:
  /// **'unsupported'**
  String get errUnsupported;

  /// No description provided for @errBusy.
  ///
  /// In en, this message translates to:
  /// **'busy'**
  String get errBusy;

  /// No description provided for @errNoAck.
  ///
  /// In en, this message translates to:
  /// **'no ack'**
  String get errNoAck;

  /// No description provided for @errNoSession.
  ///
  /// In en, this message translates to:
  /// **'no session'**
  String get errNoSession;

  /// No description provided for @errNoKey.
  ///
  /// In en, this message translates to:
  /// **'no key'**
  String get errNoKey;

  /// No description provided for @errTooLarge.
  ///
  /// In en, this message translates to:
  /// **'too large'**
  String get errTooLarge;

  /// No description provided for @errRejected.
  ///
  /// In en, this message translates to:
  /// **'rejected'**
  String get errRejected;

  /// No description provided for @errCode.
  ///
  /// In en, this message translates to:
  /// **'error {code}'**
  String errCode(String code);

  /// No description provided for @secShortNone.
  ///
  /// In en, this message translates to:
  /// **'--'**
  String get secShortNone;

  /// No description provided for @secShortE2e.
  ///
  /// In en, this message translates to:
  /// **'E2E'**
  String get secShortE2e;

  /// Short badge: sealed envelope
  ///
  /// In en, this message translates to:
  /// **'ENV'**
  String get secShortEnvelope;

  /// Short badge: group key
  ///
  /// In en, this message translates to:
  /// **'GRP'**
  String get secShortGroup;

  /// Short badge: shared channel key
  ///
  /// In en, this message translates to:
  /// **'CH'**
  String get secShortChannel;

  /// Short badge: direct (private) message
  ///
  /// In en, this message translates to:
  /// **'DM'**
  String get secShortDirect;

  /// Short badge: crossed a gateway
  ///
  /// In en, this message translates to:
  /// **'BR'**
  String get secShortBridged;

  /// Short badge: plaintext
  ///
  /// In en, this message translates to:
  /// **'TXT'**
  String get secShortPlain;

  /// No description provided for @secShortOpaque.
  ///
  /// In en, this message translates to:
  /// **'?'**
  String get secShortOpaque;

  /// No description provided for @secNone.
  ///
  /// In en, this message translates to:
  /// **'No session yet'**
  String get secNone;

  /// No description provided for @secE2e.
  ///
  /// In en, this message translates to:
  /// **'EveryMesh E2E · Noise XX, forward secrecy'**
  String get secE2e;

  /// No description provided for @secEnvelope.
  ///
  /// In en, this message translates to:
  /// **'EveryMesh sealed envelope (Noise X)'**
  String get secEnvelope;

  /// No description provided for @secGroup.
  ///
  /// In en, this message translates to:
  /// **'EveryMesh network group key'**
  String get secGroup;

  /// No description provided for @secChannel.
  ///
  /// In en, this message translates to:
  /// **'Shared channel key only (anyone with the key reads it)'**
  String get secChannel;

  /// No description provided for @secDirect.
  ///
  /// In en, this message translates to:
  /// **'Direct message, per-node keys'**
  String get secDirect;

  /// No description provided for @secBridged.
  ///
  /// In en, this message translates to:
  /// **'Crossed a compatibility gateway'**
  String get secBridged;

  /// No description provided for @secPlain.
  ///
  /// In en, this message translates to:
  /// **'PLAINTEXT on the air'**
  String get secPlain;

  /// No description provided for @secOpaque.
  ///
  /// In en, this message translates to:
  /// **'Encrypted, we have no key'**
  String get secOpaque;

  /// No description provided for @modeScan.
  ///
  /// In en, this message translates to:
  /// **'Scan (both)'**
  String get modeScan;

  /// No description provided for @modeMeshCore.
  ///
  /// In en, this message translates to:
  /// **'MeshCore only'**
  String get modeMeshCore;

  /// No description provided for @modeMeshtastic.
  ///
  /// In en, this message translates to:
  /// **'Meshtastic only'**
  String get modeMeshtastic;

  /// No description provided for @modeScanDesc.
  ///
  /// In en, this message translates to:
  /// **'MeshCore + Meshtastic, time-shared on one radio'**
  String get modeScanDesc;

  /// No description provided for @modeMeshCoreDesc.
  ///
  /// In en, this message translates to:
  /// **'MeshCore only; radio: Settings → MeshCore network'**
  String get modeMeshCoreDesc;

  /// No description provided for @modeMeshtasticDesc.
  ///
  /// In en, this message translates to:
  /// **'Meshtastic only; radio: Settings → Meshtastic network'**
  String get modeMeshtasticDesc;

  /// No description provided for @wifiStateOff.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get wifiStateOff;

  /// No description provided for @wifiStateConnecting.
  ///
  /// In en, this message translates to:
  /// **'Connecting'**
  String get wifiStateConnecting;

  /// No description provided for @wifiStateConnected.
  ///
  /// In en, this message translates to:
  /// **'Connected'**
  String get wifiStateConnected;

  /// No description provided for @wifiStateFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed'**
  String get wifiStateFailed;

  /// No description provided for @roleNormal.
  ///
  /// In en, this message translates to:
  /// **'NORMAL'**
  String get roleNormal;

  /// No description provided for @roleLeaf.
  ///
  /// In en, this message translates to:
  /// **'LEAF'**
  String get roleLeaf;

  /// No description provided for @roleAnchor.
  ///
  /// In en, this message translates to:
  /// **'ANCHOR'**
  String get roleAnchor;

  /// No description provided for @roleUnknown.
  ///
  /// In en, this message translates to:
  /// **'role {n}'**
  String roleUnknown(String n);

  /// No description provided for @roleDescNormal.
  ///
  /// In en, this message translates to:
  /// **'NORMAL: sends, receives and relays.'**
  String get roleDescNormal;

  /// No description provided for @roleDescLeaf.
  ///
  /// In en, this message translates to:
  /// **'LEAF: battery node; sleeps and attaches to a host, never relays.'**
  String get roleDescLeaf;

  /// No description provided for @roleDescAnchor.
  ///
  /// In en, this message translates to:
  /// **'ANCHOR: always on; relays, hosts leaves, keeps a store-and-forward mailbox.'**
  String get roleDescAnchor;

  /// No description provided for @profileEu868.
  ///
  /// In en, this message translates to:
  /// **'EU868 (SF8, 125 kHz)'**
  String get profileEu868;

  /// No description provided for @profileEu868Long.
  ///
  /// In en, this message translates to:
  /// **'EU868 long range (SF10)'**
  String get profileEu868Long;

  /// No description provided for @profileEu868Fast.
  ///
  /// In en, this message translates to:
  /// **'EU868 fast (SF7, 250 kHz)'**
  String get profileEu868Fast;

  /// No description provided for @profileUs915.
  ///
  /// In en, this message translates to:
  /// **'US915 (SF8, 125 kHz)'**
  String get profileUs915;

  /// No description provided for @protoUnknown.
  ///
  /// In en, this message translates to:
  /// **'unknown'**
  String get protoUnknown;

  /// No description provided for @dbm.
  ///
  /// In en, this message translates to:
  /// **'{value} dBm'**
  String dbm(String value);

  /// No description provided for @signalWithSnr.
  ///
  /// In en, this message translates to:
  /// **'{rssi} dBm, SNR {snr} dB'**
  String signalWithSnr(String rssi, String snr);

  /// No description provided for @radioSummary.
  ///
  /// In en, this message translates to:
  /// **'{freq} MHz · BW{bw} · SF{sf} · CR4/{cr} · {power} dBm'**
  String radioSummary(
    String freq,
    String bw,
    String sf,
    String cr,
    String power,
  );

  /// No description provided for @volts.
  ///
  /// In en, this message translates to:
  /// **'{value} V'**
  String volts(String value);

  /// No description provided for @seconds.
  ///
  /// In en, this message translates to:
  /// **'{value} s'**
  String seconds(String value);

  /// No description provided for @uptimeValue.
  ///
  /// In en, this message translates to:
  /// **'{h}h {m}m {s}s'**
  String uptimeValue(String h, String m, String s);

  /// No description provided for @hopsCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{{count} hop} other{{count} hops}}'**
  String hopsCount(int count);

  /// No description provided for @nodesCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{{count} node} other{{count} nodes}}'**
  String nodesCount(int count);

  /// No description provided for @framesCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{{count} frame} other{{count} frames}}'**
  String framesCount(int count);

  /// No description provided for @agoSecondsShort.
  ///
  /// In en, this message translates to:
  /// **'{n}s'**
  String agoSecondsShort(String n);

  /// No description provided for @agoMinutesShort.
  ///
  /// In en, this message translates to:
  /// **'{n}m'**
  String agoMinutesShort(String n);

  /// No description provided for @agoHoursShort.
  ///
  /// In en, this message translates to:
  /// **'{n}h'**
  String agoHoursShort(String n);

  /// No description provided for @agoDaysShort.
  ///
  /// In en, this message translates to:
  /// **'{n}d'**
  String agoDaysShort(String n);

  /// Compact "time ago", e.g. "5m ago"
  ///
  /// In en, this message translates to:
  /// **'{ago} ago'**
  String agoShortSuffix(String ago);

  /// No description provided for @timeNever.
  ///
  /// In en, this message translates to:
  /// **'never'**
  String get timeNever;

  /// No description provided for @agoJustNow.
  ///
  /// In en, this message translates to:
  /// **'just now'**
  String get agoJustNow;

  /// No description provided for @agoSeconds.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{{count} second ago} other{{count} seconds ago}}'**
  String agoSeconds(int count);

  /// No description provided for @agoMinutes.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{{count} minute ago} other{{count} minutes ago}}'**
  String agoMinutes(int count);

  /// No description provided for @agoHours.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{{count} hour ago} other{{count} hours ago}}'**
  String agoHours(int count);

  /// No description provided for @agoDays.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{{count} day ago} other{{count} days ago}}'**
  String agoDays(int count);

  /// No description provided for @nodesEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'Listening…'**
  String get nodesEmptyTitle;

  /// No description provided for @nodesEmptyBody.
  ///
  /// In en, this message translates to:
  /// **'Every node heard on Meshtastic and MeshCore will show here, with its network badge and how well it is protected.'**
  String get nodesEmptyBody;

  /// No description provided for @rowNetwork.
  ///
  /// In en, this message translates to:
  /// **'Network'**
  String get rowNetwork;

  /// No description provided for @rowIdentity.
  ///
  /// In en, this message translates to:
  /// **'Identity'**
  String get rowIdentity;

  /// No description provided for @rowSignal.
  ///
  /// In en, this message translates to:
  /// **'Signal'**
  String get rowSignal;

  /// No description provided for @rowHops.
  ///
  /// In en, this message translates to:
  /// **'Hops'**
  String get rowHops;

  /// No description provided for @rowRole.
  ///
  /// In en, this message translates to:
  /// **'Role'**
  String get rowRole;

  /// No description provided for @rowSecurity.
  ///
  /// In en, this message translates to:
  /// **'Security'**
  String get rowSecurity;

  /// No description provided for @rowLastHeard.
  ///
  /// In en, this message translates to:
  /// **'Last heard'**
  String get rowLastHeard;

  /// No description provided for @rowPosition.
  ///
  /// In en, this message translates to:
  /// **'Position'**
  String get rowPosition;

  /// No description provided for @nodeRoleAnchor.
  ///
  /// In en, this message translates to:
  /// **'Anchor (always on, store-and-forward mailbox)'**
  String get nodeRoleAnchor;

  /// No description provided for @nodeRoleLeafAsleep.
  ///
  /// In en, this message translates to:
  /// **'Leaf, asleep now'**
  String get nodeRoleLeafAsleep;

  /// No description provided for @nodeRoleNode.
  ///
  /// In en, this message translates to:
  /// **'Node'**
  String get nodeRoleNode;

  /// No description provided for @noMessageYet.
  ///
  /// In en, this message translates to:
  /// **'No message exchanged yet'**
  String get noMessageYet;

  /// No description provided for @messageE2e.
  ///
  /// In en, this message translates to:
  /// **'Message (E2E)'**
  String get messageE2e;

  /// No description provided for @messageOn.
  ///
  /// In en, this message translates to:
  /// **'Message on {network}'**
  String messageOn(String network);

  /// No description provided for @traceRoute.
  ///
  /// In en, this message translates to:
  /// **'Trace route'**
  String get traceRoute;

  /// No description provided for @traceDirect.
  ///
  /// In en, this message translates to:
  /// **'Direct, {ms} ms round trip'**
  String traceDirect(String ms);

  /// No description provided for @traceVia.
  ///
  /// In en, this message translates to:
  /// **'{path}  ·  {ms} ms round trip'**
  String traceVia(String path, String ms);

  /// No description provided for @traceNoAnswer.
  ///
  /// In en, this message translates to:
  /// **'No answer (no route or the node is asleep)'**
  String get traceNoAnswer;

  /// No description provided for @repliesGoOut.
  ///
  /// In en, this message translates to:
  /// **'Replies go out on {network} with its own security ({security}), never re-encrypted as EveryMesh.'**
  String repliesGoOut(String network, String security);

  /// No description provided for @mapSharePosition.
  ///
  /// In en, this message translates to:
  /// **'Share my position'**
  String get mapSharePosition;

  /// No description provided for @mapWaitingGps.
  ///
  /// In en, this message translates to:
  /// **'waiting for GPS…'**
  String get mapWaitingGps;

  /// No description provided for @mapBroadcasting.
  ///
  /// In en, this message translates to:
  /// **'sent to the node every 5 min'**
  String get mapBroadcasting;

  /// No description provided for @mapNodesWithPosition.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{{count} node with a position} other{{count} nodes with a position}}'**
  String mapNodesWithPosition(int count);

  /// No description provided for @mapNoPositions.
  ///
  /// In en, this message translates to:
  /// **'No positions yet. Turn on \"Share my position\" (needs GPS + internet for tiles), or a node appears here when it announces a position.'**
  String get mapNoPositions;

  /// No description provided for @zoomIn.
  ///
  /// In en, this message translates to:
  /// **'Zoom in'**
  String get zoomIn;

  /// No description provided for @zoomOut.
  ///
  /// In en, this message translates to:
  /// **'Zoom out'**
  String get zoomOut;

  /// No description provided for @fitAll.
  ///
  /// In en, this message translates to:
  /// **'Show all nodes'**
  String get fitAll;

  /// No description provided for @latNorth.
  ///
  /// In en, this message translates to:
  /// **'{deg}° N'**
  String latNorth(String deg);

  /// No description provided for @latSouth.
  ///
  /// In en, this message translates to:
  /// **'{deg}° S'**
  String latSouth(String deg);

  /// No description provided for @networksHeard.
  ///
  /// In en, this message translates to:
  /// **'Networks heard'**
  String get networksHeard;

  /// No description provided for @networksNothing.
  ///
  /// In en, this message translates to:
  /// **'Nothing heard yet. In \"{scan}\" the node listens to MeshCore and Meshtastic in turn.'**
  String networksNothing(String scan);

  /// No description provided for @networkSubtitle.
  ///
  /// In en, this message translates to:
  /// **'{nodes} · {frames} · last {ago}'**
  String networkSubtitle(String nodes, String frames, String ago);

  /// No description provided for @radioMode.
  ///
  /// In en, this message translates to:
  /// **'Radio mode'**
  String get radioMode;

  /// No description provided for @radioModeHint.
  ///
  /// In en, this message translates to:
  /// **'One radio, two networks: in \"{scan}\" the node time-shares MeshCore and Meshtastic.'**
  String radioModeHint(String scan);

  /// No description provided for @announceNow.
  ///
  /// In en, this message translates to:
  /// **'Announce now'**
  String get announceNow;

  /// No description provided for @securityBoundary.
  ///
  /// In en, this message translates to:
  /// **'Security boundary'**
  String get securityBoundary;

  /// No description provided for @securityBoundaryBody.
  ///
  /// In en, this message translates to:
  /// **'Meshtastic LongFast and MeshCore Public channel traffic is protected only by a shared key that every member of the channel has. MeshCore direct messages use per-node keys. Each message is labelled accordingly.'**
  String get securityBoundaryBody;

  /// No description provided for @rowName.
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get rowName;

  /// No description provided for @rowAddress.
  ///
  /// In en, this message translates to:
  /// **'Address'**
  String get rowAddress;

  /// No description provided for @rowPublicKey.
  ///
  /// In en, this message translates to:
  /// **'Public key'**
  String get rowPublicKey;

  /// No description provided for @rowFirmware.
  ///
  /// In en, this message translates to:
  /// **'Firmware'**
  String get rowFirmware;

  /// No description provided for @rowRadio.
  ///
  /// In en, this message translates to:
  /// **'Radio'**
  String get rowRadio;

  /// No description provided for @rowMode.
  ///
  /// In en, this message translates to:
  /// **'Mode'**
  String get rowMode;

  /// No description provided for @rowBattery.
  ///
  /// In en, this message translates to:
  /// **'Battery'**
  String get rowBattery;

  /// No description provided for @batteryNoGauge.
  ///
  /// In en, this message translates to:
  /// **'no gauge / USB'**
  String get batteryNoGauge;

  /// No description provided for @rowUptime.
  ///
  /// In en, this message translates to:
  /// **'Uptime'**
  String get rowUptime;

  /// No description provided for @rowNeighbours.
  ///
  /// In en, this message translates to:
  /// **'Neighbours'**
  String get rowNeighbours;

  /// No description provided for @rowFrames.
  ///
  /// In en, this message translates to:
  /// **'Frames'**
  String get rowFrames;

  /// No description provided for @framesRxTx.
  ///
  /// In en, this message translates to:
  /// **'rx {rx} · tx {tx}'**
  String framesRxTx(String rx, String tx);

  /// No description provided for @rowDutyCycle.
  ///
  /// In en, this message translates to:
  /// **'Duty cycle'**
  String get rowDutyCycle;

  /// No description provided for @rowLastSignal.
  ///
  /// In en, this message translates to:
  /// **'Last signal'**
  String get rowLastSignal;

  /// No description provided for @rowLink.
  ///
  /// In en, this message translates to:
  /// **'Link'**
  String get rowLink;

  /// No description provided for @settings.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settings;

  /// No description provided for @myQr.
  ///
  /// In en, this message translates to:
  /// **'My QR'**
  String get myQr;

  /// No description provided for @wifi.
  ///
  /// In en, this message translates to:
  /// **'Wi-Fi'**
  String get wifi;

  /// No description provided for @rename.
  ///
  /// In en, this message translates to:
  /// **'Rename'**
  String get rename;

  /// No description provided for @disconnect.
  ///
  /// In en, this message translates to:
  /// **'Disconnect'**
  String get disconnect;

  /// No description provided for @events.
  ///
  /// In en, this message translates to:
  /// **'Events'**
  String get events;

  /// No description provided for @nodeNameTitle.
  ///
  /// In en, this message translates to:
  /// **'Node name'**
  String get nodeNameTitle;

  /// No description provided for @nodeNameHint.
  ///
  /// In en, this message translates to:
  /// **'Shown on the screen and to other networks'**
  String get nodeNameHint;

  /// No description provided for @settingsApp.
  ///
  /// In en, this message translates to:
  /// **'App'**
  String get settingsApp;

  /// No description provided for @settingsNode.
  ///
  /// In en, this message translates to:
  /// **'Node'**
  String get settingsNode;

  /// No description provided for @settingsNodeHint.
  ///
  /// In en, this message translates to:
  /// **'Saved on the node, which restarts to apply them.'**
  String get settingsNodeHint;

  /// No description provided for @nameHelper.
  ///
  /// In en, this message translates to:
  /// **'Shown on the screen, in beacons and to Meshtastic/MeshCore users'**
  String get nameHelper;

  /// No description provided for @regionProfile.
  ///
  /// In en, this message translates to:
  /// **'Region / radio profile'**
  String get regionProfile;

  /// No description provided for @txPower.
  ///
  /// In en, this message translates to:
  /// **'TX power: {value} dBm'**
  String txPower(String value);

  /// No description provided for @beaconInterval.
  ///
  /// In en, this message translates to:
  /// **'Beacon interval: {value} s'**
  String beaconInterval(String value);

  /// No description provided for @bootMode.
  ///
  /// In en, this message translates to:
  /// **'Radio mode at boot'**
  String get bootMode;

  /// No description provided for @settingsSaved.
  ///
  /// In en, this message translates to:
  /// **'Saved. The node restarts and reconnects in a few seconds.'**
  String get settingsSaved;

  /// No description provided for @saveAndRestart.
  ///
  /// In en, this message translates to:
  /// **'Save and restart node'**
  String get saveAndRestart;

  /// No description provided for @identityNote.
  ///
  /// In en, this message translates to:
  /// **'Identity (address and keys) never changes here: it lives in the node.'**
  String get identityNote;

  /// No description provided for @myQrTooltip.
  ///
  /// In en, this message translates to:
  /// **'My QR'**
  String get myQrTooltip;

  /// No description provided for @pasteLink.
  ///
  /// In en, this message translates to:
  /// **'Paste link'**
  String get pasteLink;

  /// No description provided for @scanQr.
  ///
  /// In en, this message translates to:
  /// **'Scan QR'**
  String get scanQr;

  /// No description provided for @addFromLink.
  ///
  /// In en, this message translates to:
  /// **'Add contact from link'**
  String get addFromLink;

  /// No description provided for @notAContactLink.
  ///
  /// In en, this message translates to:
  /// **'Not a contact link: {reason}'**
  String notAContactLink(String reason);

  /// No description provided for @invalidMeshCoreKey.
  ///
  /// In en, this message translates to:
  /// **'MeshCore link without a valid 64-hex public_key'**
  String get invalidMeshCoreKey;

  /// No description provided for @invalidMeshCoreUnknown.
  ///
  /// In en, this message translates to:
  /// **'unknown MeshCore link'**
  String get invalidMeshCoreUnknown;

  /// No description provided for @invalidMeshtasticKind.
  ///
  /// In en, this message translates to:
  /// **'unknown Meshtastic link (/{kind}/)'**
  String invalidMeshtasticKind(String kind);

  /// No description provided for @invalidMeshtasticContact.
  ///
  /// In en, this message translates to:
  /// **'bad Meshtastic contact: {detail}'**
  String invalidMeshtasticContact(String detail);

  /// No description provided for @invalidNotALink.
  ///
  /// In en, this message translates to:
  /// **'not a MeshCore or Meshtastic link'**
  String get invalidNotALink;

  /// No description provided for @channelLinkTitle.
  ///
  /// In en, this message translates to:
  /// **'{network} channel link'**
  String channelLinkTitle(String network);

  /// No description provided for @channelLinksUnsupported.
  ///
  /// In en, this message translates to:
  /// **'Channel links are not supported yet: this node uses the default channels (Meshtastic LongFast, MeshCore Public).'**
  String get channelLinksUnsupported;

  /// No description provided for @addContactTitle.
  ///
  /// In en, this message translates to:
  /// **'Add {network} contact?'**
  String addContactTitle(String network);

  /// No description provided for @contactType.
  ///
  /// In en, this message translates to:
  /// **'Type: {type}'**
  String contactType(String type);

  /// No description provided for @mcTypeChat.
  ///
  /// In en, this message translates to:
  /// **'chat'**
  String get mcTypeChat;

  /// No description provided for @mcTypeRepeater.
  ///
  /// In en, this message translates to:
  /// **'repeater'**
  String get mcTypeRepeater;

  /// No description provided for @mcTypeRoom.
  ///
  /// In en, this message translates to:
  /// **'room server'**
  String get mcTypeRoom;

  /// No description provided for @mcTypeSensor.
  ///
  /// In en, this message translates to:
  /// **'sensor'**
  String get mcTypeSensor;

  /// No description provided for @mcTypeOther.
  ///
  /// In en, this message translates to:
  /// **'type {n}'**
  String mcTypeOther(String n);

  /// No description provided for @contactSaved.
  ///
  /// In en, this message translates to:
  /// **'Contact saved'**
  String get contactSaved;

  /// No description provided for @contactUpdated.
  ///
  /// In en, this message translates to:
  /// **'Contact updated'**
  String get contactUpdated;

  /// No description provided for @noContactsTitle.
  ///
  /// In en, this message translates to:
  /// **'No {network} contacts'**
  String noContactsTitle(String network);

  /// No description provided for @noContactsBody.
  ///
  /// In en, this message translates to:
  /// **'Scan a contact QR from the {network} app, or paste a share link.'**
  String noContactsBody(String network);

  /// No description provided for @heardAgo.
  ///
  /// In en, this message translates to:
  /// **'heard {ago}'**
  String heardAgo(String ago);

  /// No description provided for @copyLink.
  ///
  /// In en, this message translates to:
  /// **'Copy link'**
  String get copyLink;

  /// No description provided for @shareLink.
  ///
  /// In en, this message translates to:
  /// **'Share link'**
  String get shareLink;

  /// No description provided for @scanContactQr.
  ///
  /// In en, this message translates to:
  /// **'Scan contact QR'**
  String get scanContactQr;

  /// No description provided for @torch.
  ///
  /// In en, this message translates to:
  /// **'Flashlight'**
  String get torch;

  /// No description provided for @cameraUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Camera unavailable: {code}\nAllow camera access in Android settings, or paste the link instead.'**
  String cameraUnavailable(String code);

  /// No description provided for @scanHint.
  ///
  /// In en, this message translates to:
  /// **'MeshCore or Meshtastic contact QR'**
  String get scanHint;

  /// No description provided for @qrAsking.
  ///
  /// In en, this message translates to:
  /// **'Asking the node for its identities…'**
  String get qrAsking;

  /// No description provided for @qrConnect.
  ///
  /// In en, this message translates to:
  /// **'Connect to the node to show its QR code.'**
  String get qrConnect;

  /// No description provided for @qrNeedsFirmware.
  ///
  /// In en, this message translates to:
  /// **'Needs firmware with GET_IDENTITIES (0x14).'**
  String get qrNeedsFirmware;

  /// No description provided for @qrNoMeshCoreKey.
  ///
  /// In en, this message translates to:
  /// **'The node reported no MeshCore key.'**
  String get qrNoMeshCoreKey;

  /// No description provided for @shareSubject.
  ///
  /// In en, this message translates to:
  /// **'Contact {name}'**
  String shareSubject(String name);

  /// No description provided for @qrNoMeshtasticKey.
  ///
  /// In en, this message translates to:
  /// **'Note: the node does not publish a Meshtastic public key, and recent Meshtastic apps refuse to import a contact without one. The node is still reachable on LongFast and by DM to its !id.'**
  String get qrNoMeshtasticKey;

  /// No description provided for @qrScanMeshCore.
  ///
  /// In en, this message translates to:
  /// **'Scan with the MeshCore app (Contacts → Scan QR) to add this node as a chat contact.'**
  String get qrScanMeshCore;

  /// No description provided for @qrScanMeshtastic.
  ///
  /// In en, this message translates to:
  /// **'Scan with the Meshtastic app (Nodes → share/scan contact) to add this node.'**
  String get qrScanMeshtastic;

  /// No description provided for @wifiSaved.
  ///
  /// In en, this message translates to:
  /// **'Saved. The node is connecting to \"{ssid}\"…'**
  String wifiSaved(String ssid);

  /// No description provided for @wifiTurnedOff.
  ///
  /// In en, this message translates to:
  /// **'Wi-Fi turned off'**
  String get wifiTurnedOff;

  /// No description provided for @wifiAsking.
  ///
  /// In en, this message translates to:
  /// **'Asking the node… (needs firmware with GET_WIFI 0x16)'**
  String get wifiAsking;

  /// No description provided for @ipAddress.
  ///
  /// In en, this message translates to:
  /// **'IP address'**
  String get ipAddress;

  /// No description provided for @urlCopied.
  ///
  /// In en, this message translates to:
  /// **'URL copied'**
  String get urlCopied;

  /// No description provided for @wifiEndpoints.
  ///
  /// In en, this message translates to:
  /// **'Endpoints: {list}. The phone must be on the same network.'**
  String wifiEndpoints(String list);

  /// No description provided for @wifiConnectTitle.
  ///
  /// In en, this message translates to:
  /// **'Connect the node to Wi-Fi'**
  String get wifiConnectTitle;

  /// No description provided for @wifiConnectHint.
  ///
  /// In en, this message translates to:
  /// **'2.4 GHz networks only. Settings are saved on the node.'**
  String get wifiConnectHint;

  /// No description provided for @ssidLabel.
  ///
  /// In en, this message translates to:
  /// **'Network name (SSID)'**
  String get ssidLabel;

  /// No description provided for @password.
  ///
  /// In en, this message translates to:
  /// **'Password'**
  String get password;

  /// No description provided for @showPassword.
  ///
  /// In en, this message translates to:
  /// **'Show password'**
  String get showPassword;

  /// No description provided for @hidePassword.
  ///
  /// In en, this message translates to:
  /// **'Hide password'**
  String get hidePassword;

  /// No description provided for @saveConnect.
  ///
  /// In en, this message translates to:
  /// **'Save & connect'**
  String get saveConnect;

  /// No description provided for @turnOff.
  ///
  /// In en, this message translates to:
  /// **'Turn off'**
  String get turnOff;

  /// No description provided for @repeaterSection.
  ///
  /// In en, this message translates to:
  /// **'Repeater'**
  String get repeaterSection;

  /// No description provided for @repeaterHint.
  ///
  /// In en, this message translates to:
  /// **'Relaying other nodes\' packets. Saved on the node.'**
  String get repeaterHint;

  /// No description provided for @repeatMeshtastic.
  ///
  /// In en, this message translates to:
  /// **'Meshtastic relaying'**
  String get repeatMeshtastic;

  /// No description provided for @repeatMeshCore.
  ///
  /// In en, this message translates to:
  /// **'MeshCore relaying'**
  String get repeatMeshCore;

  /// MeshCore setting name txdelay, kept as in the stock repeater CLI
  ///
  /// In en, this message translates to:
  /// **'txdelay (flood): {value}'**
  String repeatMcTxDelay(String value);

  /// No description provided for @repeatMcTxDelayHint.
  ///
  /// In en, this message translates to:
  /// **'Random wait before relaying a flood packet, in units of its airtime. Stock: 0.5.'**
  String get repeatMcTxDelayHint;

  /// MeshCore setting name direct.txdelay, kept as in the stock repeater CLI
  ///
  /// In en, this message translates to:
  /// **'direct.txdelay: {value}'**
  String repeatMcDirectTxDelay(String value);

  /// No description provided for @repeatMcDirectTxDelayHint.
  ///
  /// In en, this message translates to:
  /// **'The same for packets with a known route. Stock: 0.2.'**
  String get repeatMcDirectTxDelayHint;

  /// No description provided for @repeatDelayNote.
  ///
  /// In en, this message translates to:
  /// **'Larger values reduce collisions in dense meshes but slow delivery down.'**
  String get repeatDelayNote;

  /// No description provided for @repeatMtDelay.
  ///
  /// In en, this message translates to:
  /// **'Meshtastic delay: ×{value}'**
  String repeatMtDelay(String value);

  /// No description provided for @repeatMtDelayHint.
  ///
  /// In en, this message translates to:
  /// **'Multiplier of the stock Meshtastic contention window before relaying (1.0 = as stock Meshtastic).'**
  String get repeatMtDelayHint;

  /// No description provided for @repeatStats.
  ///
  /// In en, this message translates to:
  /// **'Relayed {sent} · dropped {dropped} · airtime {airtime}‰'**
  String repeatStats(String sent, String dropped, String airtime);

  /// No description provided for @repeatLoading.
  ///
  /// In en, this message translates to:
  /// **'Loading repeater settings…'**
  String get repeatLoading;

  /// No description provided for @repeatDefaults.
  ///
  /// In en, this message translates to:
  /// **'Stock values'**
  String get repeatDefaults;

  /// No description provided for @repeatSave.
  ///
  /// In en, this message translates to:
  /// **'Save repeater settings'**
  String get repeatSave;

  /// No description provided for @repeatSaved.
  ///
  /// In en, this message translates to:
  /// **'Repeater settings saved'**
  String get repeatSaved;

  /// No description provided for @posSection.
  ///
  /// In en, this message translates to:
  /// **'Position'**
  String get posSection;

  /// No description provided for @posSectionHint.
  ///
  /// In en, this message translates to:
  /// **'Where the node gets its coordinates and how it shares them.'**
  String get posSectionHint;

  /// No description provided for @posPhoneSwitch.
  ///
  /// In en, this message translates to:
  /// **'Send phone coordinates to the node'**
  String get posPhoneSwitch;

  /// No description provided for @posPhoneHint.
  ///
  /// In en, this message translates to:
  /// **'The node has no GPS of its own: the phone is its only position source. While this is on, the app sends the phone location to the node every 5 minutes (stored on the phone, needs location permission).'**
  String get posPhoneHint;

  /// No description provided for @posLastSent.
  ///
  /// In en, this message translates to:
  /// **'Last sent to the node: {lat}, {lon} at {time}'**
  String posLastSent(String lat, String lon, String time);

  /// No description provided for @posNotSentYet.
  ///
  /// In en, this message translates to:
  /// **'Nothing sent to the node yet (waiting for GPS or connection).'**
  String get posNotSentYet;

  /// No description provided for @posNeedsPhone.
  ///
  /// In en, this message translates to:
  /// **'Broadcasting needs a position on the node: turn on \"{phone}\" first.'**
  String posNeedsPhone(String phone);

  /// No description provided for @posNodeSettings.
  ///
  /// In en, this message translates to:
  /// **'Saved on the node:'**
  String get posNodeSettings;

  /// No description provided for @posMtBroadcast.
  ///
  /// In en, this message translates to:
  /// **'Broadcast position on Meshtastic'**
  String get posMtBroadcast;

  /// No description provided for @posMtBroadcastHint.
  ///
  /// In en, this message translates to:
  /// **'Sends a position packet every interval and answers position requests, like a stock Meshtastic node.'**
  String get posMtBroadcastHint;

  /// No description provided for @posMtInterval.
  ///
  /// In en, this message translates to:
  /// **'Broadcast interval'**
  String get posMtInterval;

  /// No description provided for @posMinutes.
  ///
  /// In en, this message translates to:
  /// **'{n} min'**
  String posMinutes(String n);

  /// No description provided for @posIntervalCustom.
  ///
  /// In en, this message translates to:
  /// **'Custom…'**
  String get posIntervalCustom;

  /// No description provided for @posIntervalCustomTitle.
  ///
  /// In en, this message translates to:
  /// **'Interval in minutes'**
  String get posIntervalCustomTitle;

  /// No description provided for @posIntervalInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter a whole number of minutes, at least 1'**
  String get posIntervalInvalid;

  /// No description provided for @posPrecision.
  ///
  /// In en, this message translates to:
  /// **'Position precision'**
  String get posPrecision;

  /// No description provided for @posPrecisionHint.
  ///
  /// In en, this message translates to:
  /// **'Coordinates are rounded to an area of about this size before broadcasting, as the position precision setting of the Meshtastic app.'**
  String get posPrecisionHint;

  /// No description provided for @posPrecisionExact.
  ///
  /// In en, this message translates to:
  /// **'Exact'**
  String get posPrecisionExact;

  /// Position precision choice: approximate distance and the Meshtastic precision bit count
  ///
  /// In en, this message translates to:
  /// **'{distance} ({bits} bits)'**
  String posPrecisionItem(String distance, String bits);

  /// No description provided for @posMeters.
  ///
  /// In en, this message translates to:
  /// **'≈ {value} m'**
  String posMeters(String value);

  /// No description provided for @posKm.
  ///
  /// In en, this message translates to:
  /// **'≈ {value} km'**
  String posKm(String value);

  /// No description provided for @posMcShare.
  ///
  /// In en, this message translates to:
  /// **'Add coordinates to MeshCore adverts'**
  String get posMcShare;

  /// No description provided for @posMcShareHint.
  ///
  /// In en, this message translates to:
  /// **'MeshCore apps then show the node on their map.'**
  String get posMcShareHint;

  /// No description provided for @posLoading.
  ///
  /// In en, this message translates to:
  /// **'Loading position settings…'**
  String get posLoading;

  /// No description provided for @posLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not load the position settings: {error}'**
  String posLoadFailed(String error);

  /// No description provided for @posSave.
  ///
  /// In en, this message translates to:
  /// **'Save position settings'**
  String get posSave;

  /// No description provided for @posAnswerOk.
  ///
  /// In en, this message translates to:
  /// **'The node saved the position settings.'**
  String get posAnswerOk;

  /// No description provided for @positionSavedLog.
  ///
  /// In en, this message translates to:
  /// **'position sharing settings saved'**
  String get positionSavedLog;

  /// No description provided for @radioMtTitle.
  ///
  /// In en, this message translates to:
  /// **'Meshtastic network'**
  String get radioMtTitle;

  /// No description provided for @radioMtSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Region, modem preset, frequency, primary channel and key'**
  String get radioMtSubtitle;

  /// No description provided for @radioMcTitle.
  ///
  /// In en, this message translates to:
  /// **'MeshCore network'**
  String get radioMcTitle;

  /// No description provided for @radioMcSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Frequency, bandwidth, SF, CR, power and channels'**
  String get radioMcSubtitle;

  /// No description provided for @radioSettingsHeader.
  ///
  /// In en, this message translates to:
  /// **'Network radio settings'**
  String get radioSettingsHeader;

  /// No description provided for @radioLoading.
  ///
  /// In en, this message translates to:
  /// **'Loading radio settings…'**
  String get radioLoading;

  /// No description provided for @radioLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not load the radio settings: {error}'**
  String radioLoadFailed(String error);

  /// No description provided for @radioReload.
  ///
  /// In en, this message translates to:
  /// **'Reload from node'**
  String get radioReload;

  /// No description provided for @radioWarning.
  ///
  /// In en, this message translates to:
  /// **'Wrong settings disconnect the node from your local network: it stops hearing other nodes and they stop hearing it. Change them only if you know the parameters of your network.'**
  String get radioWarning;

  /// No description provided for @radioSave.
  ///
  /// In en, this message translates to:
  /// **'Save to node'**
  String get radioSave;

  /// No description provided for @radioConfirmTitle.
  ///
  /// In en, this message translates to:
  /// **'Apply radio settings?'**
  String get radioConfirmTitle;

  /// No description provided for @radioConfirmBody.
  ///
  /// In en, this message translates to:
  /// **'The node switches to the new settings right away, without a reboot. If they do not match your local network, the node will lose contact with it.'**
  String get radioConfirmBody;

  /// No description provided for @radioApply.
  ///
  /// In en, this message translates to:
  /// **'Apply'**
  String get radioApply;

  /// No description provided for @radioSavedLog.
  ///
  /// In en, this message translates to:
  /// **'radio settings saved'**
  String get radioSavedLog;

  /// No description provided for @radioAnswerOk.
  ///
  /// In en, this message translates to:
  /// **'The node applied the settings.'**
  String get radioAnswerOk;

  /// No description provided for @radioAnswerError.
  ///
  /// In en, this message translates to:
  /// **'The node rejected the settings: {error}'**
  String radioAnswerError(String error);

  /// No description provided for @radioNoAnswer.
  ///
  /// In en, this message translates to:
  /// **'No answer from the node: {error}'**
  String radioNoAnswer(String error);

  /// No description provided for @radioTimeout.
  ///
  /// In en, this message translates to:
  /// **'The node did not answer within 10 s.'**
  String get radioTimeout;

  /// No description provided for @radioFixErrors.
  ///
  /// In en, this message translates to:
  /// **'Fix the highlighted fields first.'**
  String get radioFixErrors;

  /// No description provided for @radioTooLarge.
  ///
  /// In en, this message translates to:
  /// **'Too much data for one frame ({len} of {max} bytes): remove a channel or shorten names.'**
  String radioTooLarge(String len, String max);

  /// No description provided for @radioFreqInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter 150–960 MHz, up to 3 decimals'**
  String get radioFreqInvalid;

  /// No description provided for @radioTxPower.
  ///
  /// In en, this message translates to:
  /// **'TX power: {value}'**
  String radioTxPower(String value);

  /// No description provided for @radioTxPowerMax.
  ///
  /// In en, this message translates to:
  /// **'region maximum'**
  String get radioTxPowerMax;

  /// No description provided for @radioBandwidth.
  ///
  /// In en, this message translates to:
  /// **'Bandwidth'**
  String get radioBandwidth;

  /// No description provided for @radioSf.
  ///
  /// In en, this message translates to:
  /// **'Spreading factor (SF)'**
  String get radioSf;

  /// No description provided for @radioCr.
  ///
  /// In en, this message translates to:
  /// **'Coding rate (CR)'**
  String get radioCr;

  /// No description provided for @radioKhz.
  ///
  /// In en, this message translates to:
  /// **'{value} kHz'**
  String radioKhz(String value);

  /// No description provided for @radioUnsaved.
  ///
  /// In en, this message translates to:
  /// **'Unsaved changes'**
  String get radioUnsaved;

  /// No description provided for @generateKey.
  ///
  /// In en, this message translates to:
  /// **'Generate random key'**
  String get generateKey;

  /// No description provided for @keyCopied.
  ///
  /// In en, this message translates to:
  /// **'Key copied'**
  String get keyCopied;

  /// No description provided for @copyKey.
  ///
  /// In en, this message translates to:
  /// **'Copy key'**
  String get copyKey;

  /// No description provided for @mtRegion.
  ///
  /// In en, this message translates to:
  /// **'Region'**
  String get mtRegion;

  /// No description provided for @mtRegionHint.
  ///
  /// In en, this message translates to:
  /// **'Sets the allowed band and power limit; must match the other nodes.'**
  String get mtRegionHint;

  /// No description provided for @mtUsePreset.
  ///
  /// In en, this message translates to:
  /// **'Use modem preset'**
  String get mtUsePreset;

  /// No description provided for @mtPreset.
  ///
  /// In en, this message translates to:
  /// **'Modem preset'**
  String get mtPreset;

  /// No description provided for @mtCustomHint.
  ///
  /// In en, this message translates to:
  /// **'Custom modem settings: all nodes of the network must use the same values.'**
  String get mtCustomHint;

  /// No description provided for @mtFrequencySection.
  ///
  /// In en, this message translates to:
  /// **'Frequency'**
  String get mtFrequencySection;

  /// No description provided for @mtChannelNum.
  ///
  /// In en, this message translates to:
  /// **'Frequency slot'**
  String get mtChannelNum;

  /// No description provided for @mtChannelNumHelper.
  ///
  /// In en, this message translates to:
  /// **'0 = automatic from the channel name'**
  String get mtChannelNumHelper;

  /// No description provided for @mtChannelNumInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter a whole number 0–65535'**
  String get mtChannelNumInvalid;

  /// No description provided for @mtOverrideFreq.
  ///
  /// In en, this message translates to:
  /// **'Override frequency, MHz'**
  String get mtOverrideFreq;

  /// No description provided for @mtOverrideFreqHelper.
  ///
  /// In en, this message translates to:
  /// **'Empty or 0 = from region and slot'**
  String get mtOverrideFreqHelper;

  /// No description provided for @mtHopLimit.
  ///
  /// In en, this message translates to:
  /// **'Hop limit'**
  String get mtHopLimit;

  /// No description provided for @mtChannelSection.
  ///
  /// In en, this message translates to:
  /// **'Primary channel'**
  String get mtChannelSection;

  /// No description provided for @mtChannelName.
  ///
  /// In en, this message translates to:
  /// **'Channel name'**
  String get mtChannelName;

  /// No description provided for @mtChannelNameHelper.
  ///
  /// In en, this message translates to:
  /// **'Empty = the preset name (e.g. LongFast)'**
  String get mtChannelNameHelper;

  /// No description provided for @mtChannelNameInvalid.
  ///
  /// In en, this message translates to:
  /// **'Up to 11 bytes (a Cyrillic letter takes 2)'**
  String get mtChannelNameInvalid;

  /// No description provided for @mtRegionInvalid.
  ///
  /// In en, this message translates to:
  /// **'Choose a region: the node does not accept an unset region or 2.4 GHz.'**
  String get mtRegionInvalid;

  /// No description provided for @mtHopInvalid.
  ///
  /// In en, this message translates to:
  /// **'Hop limit must be 1–{max}'**
  String mtHopInvalid(String max);

  /// No description provided for @mtOkToMqtt.
  ///
  /// In en, this message translates to:
  /// **'OK to MQTT'**
  String get mtOkToMqtt;

  /// No description provided for @mtOkToMqttHint.
  ///
  /// In en, this message translates to:
  /// **'Allow MQTT gateways to upload my messages to the internet'**
  String get mtOkToMqttHint;

  /// No description provided for @mtPsk.
  ///
  /// In en, this message translates to:
  /// **'Encryption key (PSK)'**
  String get mtPsk;

  /// No description provided for @mtPskDefault.
  ///
  /// In en, this message translates to:
  /// **'Default key (AQ==)'**
  String get mtPskDefault;

  /// No description provided for @mtPskNone.
  ///
  /// In en, this message translates to:
  /// **'No encryption'**
  String get mtPskNone;

  /// No description provided for @mtPskCustom.
  ///
  /// In en, this message translates to:
  /// **'Custom key (base64)'**
  String get mtPskCustom;

  /// No description provided for @mtPskCustomLabel.
  ///
  /// In en, this message translates to:
  /// **'Key, base64'**
  String get mtPskCustomLabel;

  /// No description provided for @mtPskCustomHelper.
  ///
  /// In en, this message translates to:
  /// **'16 bytes (AES-128) or 32 bytes (AES-256)'**
  String get mtPskCustomHelper;

  /// No description provided for @mtPskInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter a base64 key of 16 or 32 bytes'**
  String get mtPskInvalid;

  /// No description provided for @mtPskNoneWarning.
  ///
  /// In en, this message translates to:
  /// **'Messages will go over the air unencrypted.'**
  String get mtPskNoneWarning;

  /// No description provided for @mtEffectiveTitle.
  ///
  /// In en, this message translates to:
  /// **'The node uses'**
  String get mtEffectiveTitle;

  /// No description provided for @mtEffective.
  ///
  /// In en, this message translates to:
  /// **'{freq} MHz · BW {bw} · SF{sf} · CR 4/{cr}'**
  String mtEffective(String freq, String bw, String sf, String cr);

  /// No description provided for @mtEffectiveUnknown.
  ///
  /// In en, this message translates to:
  /// **'The node did not report the effective frequency.'**
  String get mtEffectiveUnknown;

  /// No description provided for @mtRegionUnknown.
  ///
  /// In en, this message translates to:
  /// **'Unknown region ({code})'**
  String mtRegionUnknown(String code);

  /// No description provided for @mtRegionUnset.
  ///
  /// In en, this message translates to:
  /// **'Not set'**
  String get mtRegionUnset;

  /// No description provided for @mtRegionRu.
  ///
  /// In en, this message translates to:
  /// **'Russia'**
  String get mtRegionRu;

  /// No description provided for @mtRegionEu868.
  ///
  /// In en, this message translates to:
  /// **'Europe 868 MHz'**
  String get mtRegionEu868;

  /// No description provided for @mtRegionUa868.
  ///
  /// In en, this message translates to:
  /// **'Ukraine 868 MHz'**
  String get mtRegionUa868;

  /// No description provided for @mtRegionKz863.
  ///
  /// In en, this message translates to:
  /// **'Kazakhstan 863 MHz'**
  String get mtRegionKz863;

  /// No description provided for @mtRegionEu433.
  ///
  /// In en, this message translates to:
  /// **'Europe 433 MHz'**
  String get mtRegionEu433;

  /// No description provided for @mtRegionUa433.
  ///
  /// In en, this message translates to:
  /// **'Ukraine 433 MHz'**
  String get mtRegionUa433;

  /// No description provided for @mtRegionKz433.
  ///
  /// In en, this message translates to:
  /// **'Kazakhstan 433 MHz'**
  String get mtRegionKz433;

  /// No description provided for @mtRegionUs.
  ///
  /// In en, this message translates to:
  /// **'USA 915 MHz'**
  String get mtRegionUs;

  /// No description provided for @mtRegionAnz.
  ///
  /// In en, this message translates to:
  /// **'Australia / New Zealand 915 MHz'**
  String get mtRegionAnz;

  /// No description provided for @mtRegionAnz433.
  ///
  /// In en, this message translates to:
  /// **'Australia / New Zealand 433 MHz'**
  String get mtRegionAnz433;

  /// No description provided for @mtRegionNz865.
  ///
  /// In en, this message translates to:
  /// **'New Zealand 865 MHz'**
  String get mtRegionNz865;

  /// No description provided for @mtRegionCn.
  ///
  /// In en, this message translates to:
  /// **'China'**
  String get mtRegionCn;

  /// No description provided for @mtRegionJp.
  ///
  /// In en, this message translates to:
  /// **'Japan'**
  String get mtRegionJp;

  /// No description provided for @mtRegionKr.
  ///
  /// In en, this message translates to:
  /// **'Korea'**
  String get mtRegionKr;

  /// No description provided for @mtRegionTw.
  ///
  /// In en, this message translates to:
  /// **'Taiwan'**
  String get mtRegionTw;

  /// No description provided for @mtRegionIn.
  ///
  /// In en, this message translates to:
  /// **'India'**
  String get mtRegionIn;

  /// No description provided for @mtRegionTh.
  ///
  /// In en, this message translates to:
  /// **'Thailand'**
  String get mtRegionTh;

  /// No description provided for @mtRegionMy433.
  ///
  /// In en, this message translates to:
  /// **'Malaysia 433 MHz'**
  String get mtRegionMy433;

  /// No description provided for @mtRegionMy919.
  ///
  /// In en, this message translates to:
  /// **'Malaysia 919 MHz'**
  String get mtRegionMy919;

  /// No description provided for @mtRegionSg923.
  ///
  /// In en, this message translates to:
  /// **'Singapore'**
  String get mtRegionSg923;

  /// No description provided for @mtRegionPh433.
  ///
  /// In en, this message translates to:
  /// **'Philippines 433 MHz'**
  String get mtRegionPh433;

  /// No description provided for @mtRegionPh868.
  ///
  /// In en, this message translates to:
  /// **'Philippines 868 MHz'**
  String get mtRegionPh868;

  /// No description provided for @mtRegionPh915.
  ///
  /// In en, this message translates to:
  /// **'Philippines 915 MHz'**
  String get mtRegionPh915;

  /// No description provided for @mtRegionNp865.
  ///
  /// In en, this message translates to:
  /// **'Nepal'**
  String get mtRegionNp865;

  /// No description provided for @mtRegionBr902.
  ///
  /// In en, this message translates to:
  /// **'Brazil'**
  String get mtRegionBr902;

  /// No description provided for @mtRegionLora24.
  ///
  /// In en, this message translates to:
  /// **'2.4 GHz (worldwide)'**
  String get mtRegionLora24;

  /// No description provided for @mcFrequency.
  ///
  /// In en, this message translates to:
  /// **'Frequency, MHz'**
  String get mcFrequency;

  /// No description provided for @mcPresets.
  ///
  /// In en, this message translates to:
  /// **'Suggested settings'**
  String get mcPresets;

  /// No description provided for @mcPresetsHint.
  ///
  /// In en, this message translates to:
  /// **'Community presets offered by the official MeshCore app. Pick the one your local network uses.'**
  String get mcPresetsHint;

  /// No description provided for @mcPresetCustom.
  ///
  /// In en, this message translates to:
  /// **'Custom'**
  String get mcPresetCustom;

  /// No description provided for @mcChannels.
  ///
  /// In en, this message translates to:
  /// **'Channels'**
  String get mcChannels;

  /// No description provided for @mcChannelsEmpty.
  ///
  /// In en, this message translates to:
  /// **'No channels'**
  String get mcChannelsEmpty;

  /// No description provided for @mcChannelAdd.
  ///
  /// In en, this message translates to:
  /// **'Add channel'**
  String get mcChannelAdd;

  /// No description provided for @mcChannelEdit.
  ///
  /// In en, this message translates to:
  /// **'Edit channel'**
  String get mcChannelEdit;

  /// No description provided for @mcChannelName.
  ///
  /// In en, this message translates to:
  /// **'Channel name'**
  String get mcChannelName;

  /// No description provided for @mcChannelNameInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter a name, up to 31 bytes'**
  String get mcChannelNameInvalid;

  /// No description provided for @mcChannelSecret.
  ///
  /// In en, this message translates to:
  /// **'Secret (hex or base64)'**
  String get mcChannelSecret;

  /// No description provided for @mcChannelSecretHelper.
  ///
  /// In en, this message translates to:
  /// **'16 or 32 bytes: 32/64 hex digits or base64'**
  String get mcChannelSecretHelper;

  /// No description provided for @mcSecretInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter 32 or 64 hex digits, or base64 of 16 or 32 bytes'**
  String get mcSecretInvalid;

  /// No description provided for @mcHashtagDerive.
  ///
  /// In en, this message translates to:
  /// **'Key from #name'**
  String get mcHashtagDerive;

  /// No description provided for @mcHashtagHint.
  ///
  /// In en, this message translates to:
  /// **'Hashtag channels (the name starts with #) use a key derived from the name, as in the official MeshCore app: anyone who knows the name can join.'**
  String get mcHashtagHint;

  /// No description provided for @mcPublicKeyNote.
  ///
  /// In en, this message translates to:
  /// **'Well-known Public key'**
  String get mcPublicKeyNote;

  /// No description provided for @mcAddPublic.
  ///
  /// In en, this message translates to:
  /// **'Add Public'**
  String get mcAddPublic;

  /// No description provided for @mcTxInvalid.
  ///
  /// In en, this message translates to:
  /// **'TX power must be {min}…{max} dBm'**
  String mcTxInvalid(String min, String max);

  /// No description provided for @mcOverlapHint.
  ///
  /// In en, this message translates to:
  /// **'With stock settings Meshtastic EU_868 LongFast and MeshCore 869.618 MHz overlap: in scan mode move one of the networks to another frequency.'**
  String get mcOverlapHint;

  /// No description provided for @mcRole.
  ///
  /// In en, this message translates to:
  /// **'Node role'**
  String get mcRole;

  /// No description provided for @mcRoleChat.
  ///
  /// In en, this message translates to:
  /// **'Client (chat)'**
  String get mcRoleChat;

  /// No description provided for @mcRoleRepeater.
  ///
  /// In en, this message translates to:
  /// **'Repeater'**
  String get mcRoleRepeater;

  /// No description provided for @mcRoleRoom.
  ///
  /// In en, this message translates to:
  /// **'Room server'**
  String get mcRoleRoom;

  /// No description provided for @mcRoleSensor.
  ///
  /// In en, this message translates to:
  /// **'Sensor'**
  String get mcRoleSensor;

  /// No description provided for @mcRoleHint.
  ///
  /// In en, this message translates to:
  /// **'The role is only what other MeshCore nodes see in our adverts. Keep \"Client (chat)\" on a chat node even if it relays, so MeshCore routing is not confused. Relaying itself is switched in Settings → Repeater.'**
  String get mcRoleHint;

  /// No description provided for @mcRoleOpenRepeater.
  ///
  /// In en, this message translates to:
  /// **'Repeater settings'**
  String get mcRoleOpenRepeater;

  /// No description provided for @mcRptEnable.
  ///
  /// In en, this message translates to:
  /// **'Also work as a repeater (a separate device)'**
  String get mcRptEnable;

  /// No description provided for @mcRptHint.
  ///
  /// In en, this message translates to:
  /// **'The node then appears in MeshCore apps as two devices: the client (chats, DMs) and a repeater with its own name and ID. Relayed packets carry the repeater\'s ID, so paths and traces show its name. Relaying itself is switched in Settings → Repeater.'**
  String get mcRptHint;

  /// No description provided for @mcRptName.
  ///
  /// In en, this message translates to:
  /// **'Repeater name'**
  String get mcRptName;

  /// No description provided for @mcRptNameInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter a name of 1 to 31 bytes'**
  String get mcRptNameInvalid;

  /// No description provided for @mcRptId.
  ///
  /// In en, this message translates to:
  /// **'Repeater ID (hex, 1 byte)'**
  String get mcRptId;

  /// No description provided for @mcRptIdHelper.
  ///
  /// In en, this message translates to:
  /// **'Two hex digits, e.g. a7. Empty = automatic.'**
  String get mcRptIdHelper;

  /// No description provided for @mcRptIdInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter two hex digits (00–ff) or leave empty'**
  String get mcRptIdInvalid;

  /// No description provided for @mcRptIdSameAsClient.
  ///
  /// In en, this message translates to:
  /// **'Must differ from the client\'s ID ({id})'**
  String mcRptIdSameAsClient(String id);

  /// No description provided for @mcRptClientId.
  ///
  /// In en, this message translates to:
  /// **'Client ID: {id}'**
  String mcRptClientId(String id);

  /// No description provided for @mcRptNodeKey.
  ///
  /// In en, this message translates to:
  /// **'Repeater public key (from the node)'**
  String get mcRptNodeKey;

  /// No description provided for @mcRptNodeId.
  ///
  /// In en, this message translates to:
  /// **'Repeater ID: {id}'**
  String mcRptNodeId(String id);

  /// No description provided for @mcChannelsMax.
  ///
  /// In en, this message translates to:
  /// **'At most {max} channels'**
  String mcChannelsMax(String max);

  /// No description provided for @mcRemoveChannel.
  ///
  /// In en, this message translates to:
  /// **'Remove channel {name}?'**
  String mcRemoveChannel(String name);

  /// No description provided for @traceTitle.
  ///
  /// In en, this message translates to:
  /// **'Trace to {name}'**
  String traceTitle(String name);

  /// No description provided for @tracePathLabel.
  ///
  /// In en, this message translates to:
  /// **'Route (hex hashes, comma-separated)'**
  String get tracePathLabel;

  /// No description provided for @tracePathHint.
  ///
  /// In en, this message translates to:
  /// **'MeshCore repeater hashes of the whole round trip, as in the stock trace command: there, the node, and back.'**
  String get tracePathHint;

  /// No description provided for @tracePathFromVia.
  ///
  /// In en, this message translates to:
  /// **'Prefilled from the repeaters of its last message ({via}).'**
  String tracePathFromVia(String via);

  /// No description provided for @tracePathDirect.
  ///
  /// In en, this message translates to:
  /// **'No repeaters known: traced as a direct neighbour.'**
  String get tracePathDirect;

  /// No description provided for @tracePathInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter 1-byte hex hashes separated by commas, e.g. a1,7e,a1'**
  String get tracePathInvalid;

  /// No description provided for @traceStart.
  ///
  /// In en, this message translates to:
  /// **'Trace'**
  String get traceStart;

  /// No description provided for @traceWaiting.
  ///
  /// In en, this message translates to:
  /// **'Waiting for the answer (up to 30 s)…'**
  String get traceWaiting;

  /// No description provided for @traceNoReply.
  ///
  /// In en, this message translates to:
  /// **'No answer'**
  String get traceNoReply;

  /// No description provided for @traceNoReplyHint.
  ///
  /// In en, this message translates to:
  /// **'The trace did not come back within 30 s: the node or a repeater on the route is out of reach.'**
  String get traceNoReplyHint;

  /// No description provided for @traceTowards.
  ///
  /// In en, this message translates to:
  /// **'There'**
  String get traceTowards;

  /// No description provided for @traceBack.
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get traceBack;

  /// No description provided for @traceNoRelays.
  ///
  /// In en, this message translates to:
  /// **'direct, no relays'**
  String get traceNoRelays;

  /// No description provided for @traceSnr.
  ///
  /// In en, this message translates to:
  /// **'SNR {db} dB'**
  String traceSnr(String db);

  /// No description provided for @traceRtt.
  ///
  /// In en, this message translates to:
  /// **'Round trip: {ms} ms'**
  String traceRtt(String ms);

  /// No description provided for @traceNeedsLink.
  ///
  /// In en, this message translates to:
  /// **'Connect to the node to trace.'**
  String get traceNeedsLink;

  /// No description provided for @notifChannelName.
  ///
  /// In en, this message translates to:
  /// **'Messages'**
  String get notifChannelName;

  /// No description provided for @notifChannelDesc.
  ///
  /// In en, this message translates to:
  /// **'Incoming mesh messages'**
  String get notifChannelDesc;

  /// No description provided for @logPositionDenied.
  ///
  /// In en, this message translates to:
  /// **'position: permission denied'**
  String get logPositionDenied;

  /// Technical failure in the event log; {what} is an internal operation id
  ///
  /// In en, this message translates to:
  /// **'{what}: {error}'**
  String logFailed(String what, String error);

  /// No description provided for @logSendFailed.
  ///
  /// In en, this message translates to:
  /// **'send failed: {error}'**
  String logSendFailed(String error);

  /// No description provided for @logTraceStarted.
  ///
  /// In en, this message translates to:
  /// **'trace to {id} started'**
  String logTraceStarted(String id);

  /// No description provided for @logTraceResult.
  ///
  /// In en, this message translates to:
  /// **'trace {id}: {path} ({ms} ms)'**
  String logTraceResult(String id, String path, String ms);

  /// No description provided for @logTraceDirect.
  ///
  /// In en, this message translates to:
  /// **'direct'**
  String get logTraceDirect;

  /// No description provided for @logTraceNoAnswer.
  ///
  /// In en, this message translates to:
  /// **'trace {id}: no answer'**
  String logTraceNoAnswer(String id);

  /// No description provided for @logNodeError.
  ///
  /// In en, this message translates to:
  /// **'error {code}: {text}'**
  String logNodeError(String code, String text);

  /// No description provided for @logSettingsSaved.
  ///
  /// In en, this message translates to:
  /// **'settings saved, node restarting'**
  String get logSettingsSaved;

  /// No description provided for @logWifiOff.
  ///
  /// In en, this message translates to:
  /// **'Wi-Fi: off'**
  String get logWifiOff;

  /// No description provided for @logWifiConnecting.
  ///
  /// In en, this message translates to:
  /// **'Wi-Fi: connecting to {ssid}'**
  String logWifiConnecting(String ssid);

  /// No description provided for @evNeighborUp.
  ///
  /// In en, this message translates to:
  /// **'neighbour up {id}'**
  String evNeighborUp(String id);

  /// No description provided for @evNeighborDown.
  ///
  /// In en, this message translates to:
  /// **'neighbour down {id}'**
  String evNeighborDown(String id);

  /// No description provided for @evSession.
  ///
  /// In en, this message translates to:
  /// **'E2E session with {id}'**
  String evSession(String id);

  /// No description provided for @evRouteFound.
  ///
  /// In en, this message translates to:
  /// **'route to {id}: {hops}'**
  String evRouteFound(String id, String hops);

  /// No description provided for @evRouteLost.
  ///
  /// In en, this message translates to:
  /// **'route lost {id}'**
  String evRouteLost(String id);

  /// No description provided for @evMode.
  ///
  /// In en, this message translates to:
  /// **'mode: {mode}'**
  String evMode(String mode);
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'ru'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'ru':
      return AppLocalizationsRu();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
