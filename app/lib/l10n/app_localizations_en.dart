// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'EveryMesh';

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
  String get connectEmptyTitle => 'No EveryMesh nodes yet';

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
  String get secE2e => 'EveryMesh E2E · Noise XX, forward secrecy';

  @override
  String get secEnvelope => 'EveryMesh sealed envelope (Noise X)';

  @override
  String get secGroup => 'EveryMesh network group key';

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
      'MeshCore only; radio: Settings → MeshCore network';

  @override
  String get modeMeshtasticDesc =>
      'Meshtastic only; radio: Settings → Meshtastic network';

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
    return 'Replies go out on $network with its own security ($security), never re-encrypted as EveryMesh.';
  }

  @override
  String get mapSharePosition => 'Share my position';

  @override
  String get mapWaitingGps => 'waiting for GPS…';

  @override
  String get mapBroadcasting => 'sent to the node every 5 min';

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
  String get posSection => 'Position';

  @override
  String get posSectionHint =>
      'Where the node gets its coordinates and how it shares them.';

  @override
  String get posPhoneSwitch => 'Send phone coordinates to the node';

  @override
  String get posPhoneHint =>
      'The node has no GPS of its own: the phone is its only position source. While this is on, the app sends the phone location to the node every 5 minutes (stored on the phone, needs location permission).';

  @override
  String posLastSent(String lat, String lon, String time) {
    return 'Last sent to the node: $lat, $lon at $time';
  }

  @override
  String get posNotSentYet =>
      'Nothing sent to the node yet (waiting for GPS or connection).';

  @override
  String posNeedsPhone(String phone) {
    return 'Broadcasting needs a position on the node: turn on \"$phone\" first.';
  }

  @override
  String get posNodeSettings => 'Saved on the node:';

  @override
  String get posMtBroadcast => 'Broadcast position on Meshtastic';

  @override
  String get posMtBroadcastHint =>
      'Sends a position packet every interval and answers position requests, like a stock Meshtastic node.';

  @override
  String get posMtInterval => 'Broadcast interval';

  @override
  String posMinutes(String n) {
    return '$n min';
  }

  @override
  String get posIntervalCustom => 'Custom…';

  @override
  String get posIntervalCustomTitle => 'Interval in minutes';

  @override
  String get posIntervalInvalid =>
      'Enter a whole number of minutes, at least 1';

  @override
  String get posPrecision => 'Position precision';

  @override
  String get posPrecisionHint =>
      'Coordinates are rounded to an area of about this size before broadcasting, as the position precision setting of the Meshtastic app.';

  @override
  String get posPrecisionExact => 'Exact';

  @override
  String posPrecisionItem(String distance, String bits) {
    return '$distance ($bits bits)';
  }

  @override
  String posMeters(String value) {
    return '≈ $value m';
  }

  @override
  String posKm(String value) {
    return '≈ $value km';
  }

  @override
  String get posMcShare => 'Add coordinates to MeshCore adverts';

  @override
  String get posMcShareHint => 'MeshCore apps then show the node on their map.';

  @override
  String get posLoading => 'Loading position settings…';

  @override
  String posLoadFailed(String error) {
    return 'Could not load the position settings: $error';
  }

  @override
  String get posSave => 'Save position settings';

  @override
  String get posAnswerOk => 'The node saved the position settings.';

  @override
  String get positionSavedLog => 'position sharing settings saved';

  @override
  String get radioMtTitle => 'Meshtastic network';

  @override
  String get radioMtSubtitle =>
      'Region, modem preset, frequency, primary channel and key';

  @override
  String get radioMcTitle => 'MeshCore network';

  @override
  String get radioMcSubtitle =>
      'Frequency, bandwidth, SF, CR, power and channels';

  @override
  String get radioSettingsHeader => 'Network radio settings';

  @override
  String get radioLoading => 'Loading radio settings…';

  @override
  String radioLoadFailed(String error) {
    return 'Could not load the radio settings: $error';
  }

  @override
  String get radioReload => 'Reload from node';

  @override
  String get radioWarning =>
      'Wrong settings disconnect the node from your local network: it stops hearing other nodes and they stop hearing it. Change them only if you know the parameters of your network.';

  @override
  String get radioSave => 'Save to node';

  @override
  String get radioConfirmTitle => 'Apply radio settings?';

  @override
  String get radioConfirmBody =>
      'The node switches to the new settings right away, without a reboot. If they do not match your local network, the node will lose contact with it.';

  @override
  String get radioApply => 'Apply';

  @override
  String get radioSavedLog => 'radio settings saved';

  @override
  String get radioAnswerOk => 'The node applied the settings.';

  @override
  String radioAnswerError(String error) {
    return 'The node rejected the settings: $error';
  }

  @override
  String radioNoAnswer(String error) {
    return 'No answer from the node: $error';
  }

  @override
  String get radioTimeout => 'The node did not answer within 10 s.';

  @override
  String get radioFixErrors => 'Fix the highlighted fields first.';

  @override
  String radioTooLarge(String len, String max) {
    return 'Too much data for one frame ($len of $max bytes): remove a channel or shorten names.';
  }

  @override
  String get radioFreqInvalid => 'Enter 150–960 MHz, up to 3 decimals';

  @override
  String radioTxPower(String value) {
    return 'TX power: $value';
  }

  @override
  String get radioTxPowerMax => 'region maximum';

  @override
  String get radioBandwidth => 'Bandwidth';

  @override
  String get radioSf => 'Spreading factor (SF)';

  @override
  String get radioCr => 'Coding rate (CR)';

  @override
  String radioKhz(String value) {
    return '$value kHz';
  }

  @override
  String get radioUnsaved => 'Unsaved changes';

  @override
  String get generateKey => 'Generate random key';

  @override
  String get keyCopied => 'Key copied';

  @override
  String get copyKey => 'Copy key';

  @override
  String get mtRegion => 'Region';

  @override
  String get mtRegionHint =>
      'Sets the allowed band and power limit; must match the other nodes.';

  @override
  String get mtUsePreset => 'Use modem preset';

  @override
  String get mtPreset => 'Modem preset';

  @override
  String get mtCustomHint =>
      'Custom modem settings: all nodes of the network must use the same values.';

  @override
  String get mtFrequencySection => 'Frequency';

  @override
  String get mtChannelNum => 'Frequency slot';

  @override
  String get mtChannelNumHelper => '0 = automatic from the channel name';

  @override
  String get mtChannelNumInvalid => 'Enter a whole number 0–65535';

  @override
  String get mtOverrideFreq => 'Override frequency, MHz';

  @override
  String get mtOverrideFreqHelper => 'Empty or 0 = from region and slot';

  @override
  String get mtHopLimit => 'Hop limit';

  @override
  String get mtChannelSection => 'Primary channel';

  @override
  String get mtChannelName => 'Channel name';

  @override
  String get mtChannelNameHelper => 'Empty = the preset name (e.g. LongFast)';

  @override
  String get mtChannelNameInvalid =>
      'Up to 11 bytes (a Cyrillic letter takes 2)';

  @override
  String get mtRegionInvalid =>
      'Choose a region: the node does not accept an unset region or 2.4 GHz.';

  @override
  String mtHopInvalid(String max) {
    return 'Hop limit must be 1–$max';
  }

  @override
  String get mtOkToMqtt => 'OK to MQTT';

  @override
  String get mtOkToMqttHint =>
      'Allow MQTT gateways to upload my messages to the internet';

  @override
  String get mtPsk => 'Encryption key (PSK)';

  @override
  String get mtPskDefault => 'Default key (AQ==)';

  @override
  String get mtPskNone => 'No encryption';

  @override
  String get mtPskCustom => 'Custom key (base64)';

  @override
  String get mtPskCustomLabel => 'Key, base64';

  @override
  String get mtPskCustomHelper => '16 bytes (AES-128) or 32 bytes (AES-256)';

  @override
  String get mtPskInvalid => 'Enter a base64 key of 16 or 32 bytes';

  @override
  String get mtPskNoneWarning => 'Messages will go over the air unencrypted.';

  @override
  String get mtEffectiveTitle => 'The node uses';

  @override
  String mtEffective(String freq, String bw, String sf, String cr) {
    return '$freq MHz · BW $bw · SF$sf · CR 4/$cr';
  }

  @override
  String get mtEffectiveUnknown =>
      'The node did not report the effective frequency.';

  @override
  String mtRegionUnknown(String code) {
    return 'Unknown region ($code)';
  }

  @override
  String get mtRegionUnset => 'Not set';

  @override
  String get mtRegionRu => 'Russia';

  @override
  String get mtRegionEu868 => 'Europe 868 MHz';

  @override
  String get mtRegionUa868 => 'Ukraine 868 MHz';

  @override
  String get mtRegionKz863 => 'Kazakhstan 863 MHz';

  @override
  String get mtRegionEu433 => 'Europe 433 MHz';

  @override
  String get mtRegionUa433 => 'Ukraine 433 MHz';

  @override
  String get mtRegionKz433 => 'Kazakhstan 433 MHz';

  @override
  String get mtRegionUs => 'USA 915 MHz';

  @override
  String get mtRegionAnz => 'Australia / New Zealand 915 MHz';

  @override
  String get mtRegionAnz433 => 'Australia / New Zealand 433 MHz';

  @override
  String get mtRegionNz865 => 'New Zealand 865 MHz';

  @override
  String get mtRegionCn => 'China';

  @override
  String get mtRegionJp => 'Japan';

  @override
  String get mtRegionKr => 'Korea';

  @override
  String get mtRegionTw => 'Taiwan';

  @override
  String get mtRegionIn => 'India';

  @override
  String get mtRegionTh => 'Thailand';

  @override
  String get mtRegionMy433 => 'Malaysia 433 MHz';

  @override
  String get mtRegionMy919 => 'Malaysia 919 MHz';

  @override
  String get mtRegionSg923 => 'Singapore';

  @override
  String get mtRegionPh433 => 'Philippines 433 MHz';

  @override
  String get mtRegionPh868 => 'Philippines 868 MHz';

  @override
  String get mtRegionPh915 => 'Philippines 915 MHz';

  @override
  String get mtRegionNp865 => 'Nepal';

  @override
  String get mtRegionBr902 => 'Brazil';

  @override
  String get mtRegionLora24 => '2.4 GHz (worldwide)';

  @override
  String get mcFrequency => 'Frequency, MHz';

  @override
  String get mcPresets => 'Suggested settings';

  @override
  String get mcPresetsHint =>
      'Community presets offered by the official MeshCore app. Pick the one your local network uses.';

  @override
  String get mcPresetCustom => 'Custom';

  @override
  String get mcChannels => 'Channels';

  @override
  String get mcChannelsEmpty => 'No channels';

  @override
  String get mcChannelAdd => 'Add channel';

  @override
  String get mcChannelEdit => 'Edit channel';

  @override
  String get mcChannelName => 'Channel name';

  @override
  String get mcChannelNameInvalid => 'Enter a name, up to 31 bytes';

  @override
  String get mcChannelSecret => 'Secret (hex or base64)';

  @override
  String get mcChannelSecretHelper =>
      '16 or 32 bytes: 32/64 hex digits or base64';

  @override
  String get mcSecretInvalid =>
      'Enter 32 or 64 hex digits, or base64 of 16 or 32 bytes';

  @override
  String get mcHashtagDerive => 'Key from #name';

  @override
  String get mcHashtagHint =>
      'Hashtag channels (the name starts with #) use a key derived from the name, as in the official MeshCore app: anyone who knows the name can join.';

  @override
  String get mcPublicKeyNote => 'Well-known Public key';

  @override
  String get mcAddPublic => 'Add Public';

  @override
  String mcTxInvalid(String min, String max) {
    return 'TX power must be $min…$max dBm';
  }

  @override
  String get mcOverlapHint =>
      'With stock settings Meshtastic EU_868 LongFast and MeshCore 869.618 MHz overlap: in scan mode move one of the networks to another frequency.';

  @override
  String get mcRole => 'Node role';

  @override
  String get mcRoleChat => 'Client (chat)';

  @override
  String get mcRoleRepeater => 'Repeater';

  @override
  String get mcRoleRoom => 'Room server';

  @override
  String get mcRoleSensor => 'Sensor';

  @override
  String get mcRoleHint =>
      'The role is only what other MeshCore nodes see in our adverts. Keep \"Client (chat)\" on a chat node even if it relays, so MeshCore routing is not confused. Relaying itself is switched in Settings → Repeater.';

  @override
  String get mcRoleOpenRepeater => 'Repeater settings';

  @override
  String get mcRptEnable => 'Also work as a repeater (a separate device)';

  @override
  String get mcRptHint =>
      'The node then appears in MeshCore apps as two devices: the client (chats, DMs) and a repeater with its own name and ID. Relayed packets carry the repeater\'s ID, so paths and traces show its name. Relaying itself is switched in Settings → Repeater.';

  @override
  String get mcRptName => 'Repeater name';

  @override
  String get mcRptNameInvalid => 'Enter a name of 1 to 31 bytes';

  @override
  String get mcRptId => 'Repeater ID (hex, 1 byte)';

  @override
  String get mcRptIdHelper => 'Two hex digits, e.g. a7. Empty = automatic.';

  @override
  String get mcRptIdInvalid => 'Enter two hex digits (00–ff) or leave empty';

  @override
  String mcRptIdSameAsClient(String id) {
    return 'Must differ from the client\'s ID ($id)';
  }

  @override
  String mcRptClientId(String id) {
    return 'Client ID: $id';
  }

  @override
  String get mcRptNodeKey => 'Repeater public key (from the node)';

  @override
  String mcRptNodeId(String id) {
    return 'Repeater ID: $id';
  }

  @override
  String mcChannelsMax(String max) {
    return 'At most $max channels';
  }

  @override
  String mcRemoveChannel(String name) {
    return 'Remove channel $name?';
  }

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
