// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'MeshStar';

  @override
  String get cancel => 'Cancel';

  @override
  String get save => 'Save';

  @override
  String get ok => 'OK';

  @override
  String get add => 'Add';

  @override
  String get copy => 'Copy';

  @override
  String get share => 'Share';

  @override
  String get delete => 'Delete';

  @override
  String get refresh => 'Refresh';

  @override
  String get linkCopied => 'Link copied';

  @override
  String get noName => '(no name)';

  @override
  String failedWithError(String error) {
    return 'Failed: $error';
  }

  @override
  String get notConnected => 'Not connected to the node.';

  @override
  String get me => 'me';

  @override
  String get tabChats => 'Chats';

  @override
  String get tabNodes => 'Nodes';

  @override
  String get tabMap => 'Map';

  @override
  String get tabNetworks => 'Networks';

  @override
  String get tabDevice => 'Device';

  @override
  String get linkStateOff => 'off';

  @override
  String get linkStateScanning => 'scanning';

  @override
  String get linkStateConnecting => 'connecting';

  @override
  String get linkStateConnected => 'connected';

  @override
  String get linkStateReconnecting => 'reconnecting';

  @override
  String get linkErrUnsupported => 'Bluetooth is not supported on this phone.';

  @override
  String get linkErrLocationOff =>
      'Turn on Location: Android requires it to scan for Bluetooth devices (the app does not use your location).';

  @override
  String get linkErrBluetoothOff => 'Turn on Bluetooth to find your node.';

  @override
  String linkErrScan(String detail) {
    return 'Could not scan: $detail';
  }

  @override
  String get linkErrConnect =>
      'Could not connect to the node. Is it powered and in range?';

  @override
  String get connectTagline => 'One mesh client. Three networks.';

  @override
  String get connectScanning => 'Scanning…';

  @override
  String get connectScan => 'Scan for nodes';

  @override
  String get openSettings => 'Open settings';

  @override
  String get tryAgain => 'Try again';

  @override
  String get connectReconnecting => 'Reconnecting to your node…';

  @override
  String get connectConnecting => 'Connecting…';

  @override
  String get connectStop => 'Stop';

  @override
  String get connectEmptyTitle => 'No MeshStar nodes yet';

  @override
  String get connectEmptyBody =>
      'Power the node: it advertises as MS-xxxx.\nMake sure Bluetooth and location are on.';

  @override
  String get language => 'Language';

  @override
  String get languageSystem => 'System';

  @override
  String get languageRussian => 'Русский';

  @override
  String get languageEnglish => 'English';

  @override
  String get chatsEmptyTitle => 'No conversations yet';

  @override
  String get chatsEmptyBody =>
      'Messages from MeshCore and Meshtastic land here. Start one from a node or a contact, or open a channel with +.';

  @override
  String get newChatTooltip => 'New chat';

  @override
  String get chatsLongFastSubtitle => 'Meshtastic default channel (shared key)';

  @override
  String get chatsPublicSubtitle => 'MeshCore public channel (shared key)';

  @override
  String get contacts => 'Contacts';

  @override
  String chatsContactsSubtitle(String count) {
    return '$count saved · scan a QR or paste a link';
  }

  @override
  String get myQrCode => 'My QR code';

  @override
  String get chatsMyQrSubtitle =>
      'Share this node with MeshCore / Meshtastic apps';

  @override
  String previewYou(String text) {
    return 'you: $text';
  }

  @override
  String get threadGone => 'This conversation no longer exists.';

  @override
  String threadHint(String title) {
    return 'Message $title…';
  }

  @override
  String get sendTooltip => 'Send';

  @override
  String get detailsFrom => 'From';

  @override
  String get detailsPath => 'Path';

  @override
  String get pathDirect => 'Direct (heard from the sender)';

  @override
  String pathRelayUnknown(String hops) {
    return '$hops, relay unknown';
  }

  @override
  String pathVia(String hops, String via) {
    return '$hops · via $via';
  }

  @override
  String get detailsSignal => 'Signal';

  @override
  String signalAtLastHop(String rssi) {
    return '$rssi dBm at the last hop';
  }

  @override
  String get detailsSecurity => 'Security';

  @override
  String get detailsTime => 'Time';

  @override
  String get detailsDelivery => 'Delivery';

  @override
  String get detailsSenderPosition => 'Sender position';

  @override
  String get traceToSender => 'Trace route to sender';

  @override
  String get deliveryQueued => 'queued';

  @override
  String get deliverySent => 'sent';

  @override
  String get deliveryHopAcked => 'accepted by a relay';

  @override
  String get deliveryDelivered => 'delivered';

  @override
  String get deliveryStored => 'stored for later delivery';

  @override
  String get deliveryFailed => 'failed';

  @override
  String get errBadFrame => 'bad frame';

  @override
  String get errUnknownRequest => 'unknown request';

  @override
  String get errNoRoute => 'no route';

  @override
  String get errQueueFull => 'queue full';

  @override
  String get errUnsupported => 'unsupported';

  @override
  String get errBusy => 'busy';

  @override
  String get errNoAck => 'no ack';

  @override
  String get errNoSession => 'no session';

  @override
  String get errNoKey => 'no key';

  @override
  String get errTooLarge => 'too large';

  @override
  String get errRejected => 'rejected';

  @override
  String errCode(String code) {
    return 'error $code';
  }

  @override
  String get secShortNone => '--';

  @override
  String get secShortE2e => 'E2E';

  @override
  String get secShortEnvelope => 'ENV';

  @override
  String get secShortGroup => 'GRP';

  @override
  String get secShortChannel => 'CH';

  @override
  String get secShortDirect => 'DM';

  @override
  String get secShortBridged => 'BR';

  @override
  String get secShortPlain => 'TXT';

  @override
  String get secShortOpaque => '?';

  @override
  String get secNone => 'No session yet';

  @override
  String get secE2e => 'MeshStar E2E · Noise XX, forward secrecy';

  @override
  String get secEnvelope => 'MeshStar sealed envelope (Noise X)';

  @override
  String get secGroup => 'MeshStar network group key';

  @override
  String get secChannel =>
      'Shared channel key only (anyone with the key reads it)';

  @override
  String get secDirect => 'Direct message, per-node keys';

  @override
  String get secBridged => 'Crossed a compatibility gateway';

  @override
  String get secPlain => 'PLAINTEXT on the air';

  @override
  String get secOpaque => 'Encrypted, we have no key';

  @override
  String get modeScan => 'Scan (both)';

  @override
  String get modeMeshCore => 'MeshCore only';

  @override
  String get modeMeshtastic => 'Meshtastic only';

  @override
  String get modeScanDesc => 'MeshCore + Meshtastic, time-shared on one radio';

  @override
  String get modeMeshCoreDesc =>
      '869.618 MHz · BW62.5 · SF8 · CR4/6 · Public (Regional)';

  @override
  String get modeMeshtasticDesc =>
      '869.075 MHz · LongFast (SF11) · default key (Regional)';

  @override
  String get wifiStateOff => 'Off';

  @override
  String get wifiStateConnecting => 'Connecting';

  @override
  String get wifiStateConnected => 'Connected';

  @override
  String get wifiStateFailed => 'Failed';

  @override
  String get roleNormal => 'NORMAL';

  @override
  String get roleLeaf => 'LEAF';

  @override
  String get roleAnchor => 'ANCHOR';

  @override
  String roleUnknown(String n) {
    return 'role $n';
  }

  @override
  String get roleDescNormal => 'NORMAL: sends, receives and relays.';

  @override
  String get roleDescLeaf =>
      'LEAF: battery node; sleeps and attaches to a host, never relays.';

  @override
  String get roleDescAnchor =>
      'ANCHOR: always on; relays, hosts leaves, keeps a store-and-forward mailbox.';

  @override
  String get profileEu868 => 'EU868 (SF8, 125 kHz)';

  @override
  String get profileEu868Long => 'EU868 long range (SF10)';

  @override
  String get profileEu868Fast => 'EU868 fast (SF7, 250 kHz)';

  @override
  String get profileUs915 => 'US915 (SF8, 125 kHz)';

  @override
  String get protoUnknown => 'unknown';

  @override
  String dbm(String value) {
    return '$value dBm';
  }

  @override
  String signalWithSnr(String rssi, String snr) {
    return '$rssi dBm, SNR $snr dB';
  }

  @override
  String radioSummary(
    String freq,
    String bw,
    String sf,
    String cr,
    String power,
  ) {
    return '$freq MHz · BW$bw · SF$sf · CR4/$cr · $power dBm';
  }

  @override
  String volts(String value) {
    return '$value V';
  }

  @override
  String seconds(String value) {
    return '$value s';
  }

  @override
  String uptimeValue(String h, String m, String s) {
    return '${h}h ${m}m ${s}s';
  }

  @override
  String hopsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count hops',
      one: '$count hop',
    );
    return '$_temp0';
  }

  @override
  String nodesCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count nodes',
      one: '$count node',
    );
    return '$_temp0';
  }

  @override
  String framesCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count frames',
      one: '$count frame',
    );
    return '$_temp0';
  }

  @override
  String agoSecondsShort(String n) {
    return '${n}s';
  }

  @override
  String agoMinutesShort(String n) {
    return '${n}m';
  }

  @override
  String agoHoursShort(String n) {
    return '${n}h';
  }

  @override
  String agoDaysShort(String n) {
    return '${n}d';
  }

  @override
  String agoShortSuffix(String ago) {
    return '$ago ago';
  }

  @override
  String get timeNever => 'never';

  @override
  String get agoJustNow => 'just now';

  @override
  String agoSeconds(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count seconds ago',
      one: '$count second ago',
    );
    return '$_temp0';
  }

  @override
  String agoMinutes(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count minutes ago',
      one: '$count minute ago',
    );
    return '$_temp0';
  }

  @override
  String agoHours(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count hours ago',
      one: '$count hour ago',
    );
    return '$_temp0';
  }

  @override
  String agoDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count days ago',
      one: '$count day ago',
    );
    return '$_temp0';
  }

  @override
  String get nodesEmptyTitle => 'Listening…';

  @override
  String get nodesEmptyBody =>
      'Every node heard on Meshtastic and MeshCore will show here, with its network badge and how well it is protected.';

  @override
  String get rowNetwork => 'Network';

  @override
  String get rowIdentity => 'Identity';

  @override
  String get rowSignal => 'Signal';

  @override
  String get rowHops => 'Hops';

  @override
  String get rowRole => 'Role';

  @override
  String get rowSecurity => 'Security';

  @override
  String get rowLastHeard => 'Last heard';

  @override
  String get rowPosition => 'Position';

  @override
  String get nodeRoleAnchor => 'Anchor (always on, store-and-forward mailbox)';

  @override
  String get nodeRoleLeafAsleep => 'Leaf, asleep now';

  @override
  String get nodeRoleNode => 'Node';

  @override
  String get noMessageYet => 'No message exchanged yet';

  @override
  String get messageE2e => 'Message (E2E)';

  @override
  String messageOn(String network) {
    return 'Message on $network';
  }

  @override
  String get traceRoute => 'Trace route';

  @override
  String traceDirect(String ms) {
    return 'Direct, $ms ms round trip';
  }

  @override
  String traceVia(String path, String ms) {
    return '$path  ·  $ms ms round trip';
  }

  @override
  String get traceNoAnswer => 'No answer (no route or the node is asleep)';

  @override
  String repliesGoOut(String network, String security) {
    return 'Replies go out on $network with its own security ($security), never re-encrypted as MeshStar.';
  }

  @override
  String get mapSharePosition => 'Share my position';

  @override
  String get mapWaitingGps => 'waiting for GPS…';

  @override
  String get mapBroadcasting => 'broadcast on MeshStar every 5 min';

  @override
  String mapNodesWithPosition(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count nodes with a position',
      one: '$count node with a position',
    );
    return '$_temp0';
  }

  @override
  String get mapNoPositions =>
      'No positions yet. Turn on \"Share my position\" (needs GPS + internet for tiles), or a node appears here when it announces a position.';

  @override
  String get zoomIn => 'Zoom in';

  @override
  String get zoomOut => 'Zoom out';

  @override
  String get fitAll => 'Show all nodes';

  @override
  String latNorth(String deg) {
    return '$deg° N';
  }

  @override
  String latSouth(String deg) {
    return '$deg° S';
  }

  @override
  String get networksHeard => 'Networks heard';

  @override
  String networksNothing(String scan) {
    return 'Nothing heard yet. In \"$scan\" the node listens to MeshCore and Meshtastic in turn.';
  }

  @override
  String networkSubtitle(String nodes, String frames, String ago) {
    return '$nodes · $frames · last $ago';
  }

  @override
  String get radioMode => 'Radio mode';

  @override
  String radioModeHint(String scan) {
    return 'One radio, two networks: in \"$scan\" the node time-shares MeshCore and Meshtastic.';
  }

  @override
  String get announceNow => 'Announce now';

  @override
  String get securityBoundary => 'Security boundary';

  @override
  String get securityBoundaryBody =>
      'Meshtastic LongFast and MeshCore Public channel traffic is protected only by a shared key that every member of the channel has. MeshCore direct messages use per-node keys. Each message is labelled accordingly.';

  @override
  String get rowName => 'Name';

  @override
  String get rowAddress => 'Address';

  @override
  String get rowPublicKey => 'Public key';

  @override
  String get rowFirmware => 'Firmware';

  @override
  String get rowRadio => 'Radio';

  @override
  String get rowMode => 'Mode';

  @override
  String get rowBattery => 'Battery';

  @override
  String get batteryNoGauge => 'no gauge / USB';

  @override
  String get rowUptime => 'Uptime';

  @override
  String get rowNeighbours => 'Neighbours';

  @override
  String get rowFrames => 'Frames';

  @override
  String framesRxTx(String rx, String tx) {
    return 'rx $rx · tx $tx';
  }

  @override
  String get rowDutyCycle => 'Duty cycle';

  @override
  String get rowLastSignal => 'Last signal';

  @override
  String get rowLink => 'Link';

  @override
  String get settings => 'Settings';

  @override
  String get myQr => 'My QR';

  @override
  String get wifi => 'Wi-Fi';

  @override
  String get rename => 'Rename';

  @override
  String get disconnect => 'Disconnect';

  @override
  String get events => 'Events';

  @override
  String get nodeNameTitle => 'Node name';

  @override
  String get nodeNameHint => 'Shown on the screen and to other networks';

  @override
  String get settingsApp => 'App';

  @override
  String get settingsNode => 'Node';

  @override
  String get settingsNodeHint =>
      'Saved on the node, which restarts to apply them.';

  @override
  String get nameHelper =>
      'Shown on the screen, in beacons and to Meshtastic/MeshCore users';

  @override
  String get regionProfile => 'Region / radio profile';

  @override
  String txPower(String value) {
    return 'TX power: $value dBm';
  }

  @override
  String beaconInterval(String value) {
    return 'Beacon interval: $value s';
  }

  @override
  String get bootMode => 'Radio mode at boot';

  @override
  String get settingsSaved =>
      'Saved. The node restarts and reconnects in a few seconds.';

  @override
  String get saveAndRestart => 'Save and restart node';

  @override
  String get identityNote =>
      'Identity (address and keys) never changes here: it lives in the node.';

  @override
  String get myQrTooltip => 'My QR';

  @override
  String get pasteLink => 'Paste link';

  @override
  String get scanQr => 'Scan QR';

  @override
  String get addFromLink => 'Add contact from link';

  @override
  String notAContactLink(String reason) {
    return 'Not a contact link: $reason';
  }

  @override
  String get invalidMeshCoreKey =>
      'MeshCore link without a valid 64-hex public_key';

  @override
  String get invalidMeshCoreUnknown => 'unknown MeshCore link';

  @override
  String invalidMeshtasticKind(String kind) {
    return 'unknown Meshtastic link (/$kind/)';
  }

  @override
  String invalidMeshtasticContact(String detail) {
    return 'bad Meshtastic contact: $detail';
  }

  @override
  String get invalidNotALink => 'not a MeshCore or Meshtastic link';

  @override
  String channelLinkTitle(String network) {
    return '$network channel link';
  }

  @override
  String get channelLinksUnsupported =>
      'Channel links are not supported yet: this node uses the default channels (Meshtastic LongFast, MeshCore Public).';

  @override
  String addContactTitle(String network) {
    return 'Add $network contact?';
  }

  @override
  String contactType(String type) {
    return 'Type: $type';
  }

  @override
  String get mcTypeChat => 'chat';

  @override
  String get mcTypeRepeater => 'repeater';

  @override
  String get mcTypeRoom => 'room server';

  @override
  String get mcTypeSensor => 'sensor';

  @override
  String mcTypeOther(String n) {
    return 'type $n';
  }

  @override
  String get contactSaved => 'Contact saved';

  @override
  String get contactUpdated => 'Contact updated';

  @override
  String noContactsTitle(String network) {
    return 'No $network contacts';
  }

  @override
  String noContactsBody(String network) {
    return 'Scan a contact QR from the $network app, or paste a share link.';
  }

  @override
  String heardAgo(String ago) {
    return 'heard $ago';
  }

  @override
  String get copyLink => 'Copy link';

  @override
  String get shareLink => 'Share link';

  @override
  String get scanContactQr => 'Scan contact QR';

  @override
  String get torch => 'Flashlight';

  @override
  String cameraUnavailable(String code) {
    return 'Camera unavailable: $code\nAllow camera access in Android settings, or paste the link instead.';
  }

  @override
  String get scanHint => 'MeshCore or Meshtastic contact QR';

  @override
  String get qrAsking => 'Asking the node for its identities…';

  @override
  String get qrConnect => 'Connect to the node to show its QR code.';

  @override
  String get qrNeedsFirmware => 'Needs firmware with GET_IDENTITIES (0x14).';

  @override
  String get qrNoMeshCoreKey => 'The node reported no MeshCore key.';

  @override
  String shareSubject(String name) {
    return 'Contact $name';
  }

  @override
  String get qrNoMeshtasticKey =>
      'Note: the node does not publish a Meshtastic public key, and recent Meshtastic apps refuse to import a contact without one. The node is still reachable on LongFast and by DM to its !id.';

  @override
  String get qrScanMeshCore =>
      'Scan with the MeshCore app (Contacts → Scan QR) to add this node as a chat contact.';

  @override
  String get qrScanMeshtastic =>
      'Scan with the Meshtastic app (Nodes → share/scan contact) to add this node.';

  @override
  String wifiSaved(String ssid) {
    return 'Saved. The node is connecting to \"$ssid\"…';
  }

  @override
  String get wifiTurnedOff => 'Wi-Fi turned off';

  @override
  String get wifiAsking =>
      'Asking the node… (needs firmware with GET_WIFI 0x16)';

  @override
  String get ipAddress => 'IP address';

  @override
  String get urlCopied => 'URL copied';

  @override
  String wifiEndpoints(String list) {
    return 'Endpoints: $list. The phone must be on the same network.';
  }

  @override
  String get wifiConnectTitle => 'Connect the node to Wi-Fi';

  @override
  String get wifiConnectHint =>
      '2.4 GHz networks only. Settings are saved on the node.';

  @override
  String get ssidLabel => 'Network name (SSID)';

  @override
  String get password => 'Password';

  @override
  String get showPassword => 'Show password';

  @override
  String get hidePassword => 'Hide password';

  @override
  String get saveConnect => 'Save & connect';

  @override
  String get turnOff => 'Turn off';

  @override
  String get repeaterSection => 'Repeater';

  @override
  String get repeaterHint =>
      'Relaying other nodes\' packets. Saved on the node.';

  @override
  String get repeatMeshtastic => 'Meshtastic relaying';

  @override
  String get repeatMeshCore => 'MeshCore relaying';

  @override
  String repeatMcTxDelay(String value) {
    return 'txdelay (flood): $value';
  }

  @override
  String get repeatMcTxDelayHint =>
      'Random wait before relaying a flood packet, in units of its airtime. Stock: 0.5.';

  @override
  String repeatMcDirectTxDelay(String value) {
    return 'direct.txdelay: $value';
  }

  @override
  String get repeatMcDirectTxDelayHint =>
      'The same for packets with a known route. Stock: 0.2.';

  @override
  String get repeatDelayNote =>
      'Larger values reduce collisions in dense meshes but slow delivery down.';

  @override
  String repeatMtDelay(String value) {
    return 'Meshtastic delay: ×$value';
  }

  @override
  String get repeatMtDelayHint =>
      'Multiplier of the stock Meshtastic contention window before relaying (1.0 = as stock Meshtastic).';

  @override
  String repeatStats(String sent, String dropped, String airtime) {
    return 'Relayed $sent · dropped $dropped · airtime $airtime‰';
  }

  @override
  String get repeatLoading => 'Loading repeater settings…';

  @override
  String get repeatDefaults => 'Stock values';

  @override
  String get repeatSave => 'Save repeater settings';

  @override
  String get repeatSaved => 'Repeater settings saved';

  @override
  String traceTitle(String name) {
    return 'Trace to $name';
  }

  @override
  String get tracePathLabel => 'Route (hex hashes, comma-separated)';

  @override
  String get tracePathHint =>
      'MeshCore repeater hashes of the whole round trip, as in the stock trace command: there, the node, and back.';

  @override
  String tracePathFromVia(String via) {
    return 'Prefilled from the repeaters of its last message ($via).';
  }

  @override
  String get tracePathDirect =>
      'No repeaters known: traced as a direct neighbour.';

  @override
  String get tracePathInvalid =>
      'Enter 1-byte hex hashes separated by commas, e.g. a1,7e,a1';

  @override
  String get traceStart => 'Trace';

  @override
  String get traceWaiting => 'Waiting for the answer (up to 30 s)…';

  @override
  String get traceNoReply => 'No answer';

  @override
  String get traceNoReplyHint =>
      'The trace did not come back within 30 s: the node or a repeater on the route is out of reach.';

  @override
  String get traceTowards => 'There';

  @override
  String get traceBack => 'Back';

  @override
  String get traceNoRelays => 'direct, no relays';

  @override
  String traceSnr(String db) {
    return 'SNR $db dB';
  }

  @override
  String traceRtt(String ms) {
    return 'Round trip: $ms ms';
  }

  @override
  String get traceNeedsLink => 'Connect to the node to trace.';

  @override
  String get notifChannelName => 'Messages';

  @override
  String get notifChannelDesc => 'Incoming mesh messages';

  @override
  String get logPositionDenied => 'position: permission denied';

  @override
  String logFailed(String what, String error) {
    return '$what: $error';
  }

  @override
  String logSendFailed(String error) {
    return 'send failed: $error';
  }

  @override
  String logTraceStarted(String id) {
    return 'trace to $id started';
  }

  @override
  String logTraceResult(String id, String path, String ms) {
    return 'trace $id: $path ($ms ms)';
  }

  @override
  String get logTraceDirect => 'direct';

  @override
  String logTraceNoAnswer(String id) {
    return 'trace $id: no answer';
  }

  @override
  String logNodeError(String code, String text) {
    return 'error $code: $text';
  }

  @override
  String get logSettingsSaved => 'settings saved, node restarting';

  @override
  String get logWifiOff => 'Wi-Fi: off';

  @override
  String logWifiConnecting(String ssid) {
    return 'Wi-Fi: connecting to $ssid';
  }

  @override
  String evNeighborUp(String id) {
    return 'neighbour up $id';
  }

  @override
  String evNeighborDown(String id) {
    return 'neighbour down $id';
  }

  @override
  String evSession(String id) {
    return 'E2E session with $id';
  }

  @override
  String evRouteFound(String id, String hops) {
    return 'route to $id: $hops';
  }

  @override
  String evRouteLost(String id) {
    return 'route lost $id';
  }

  @override
  String evMode(String mode) {
    return 'mode: $mode';
  }
}
