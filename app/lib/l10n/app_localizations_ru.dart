// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Russian (`ru`).
class AppLocalizationsRu extends AppLocalizations {
  AppLocalizationsRu([String locale = 'ru']) : super(locale);

  @override
  String get appTitle => 'EveryMesh';

  @override
  String get cancel => 'Отмена';

  @override
  String get save => 'Сохранить';

  @override
  String get ok => 'ОК';

  @override
  String get add => 'Добавить';

  @override
  String get copy => 'Копировать';

  @override
  String get share => 'Поделиться';

  @override
  String get delete => 'Удалить';

  @override
  String get refresh => 'Обновить';

  @override
  String get linkCopied => 'Ссылка скопирована';

  @override
  String get noName => '(без имени)';

  @override
  String failedWithError(String error) {
    return 'Ошибка: $error';
  }

  @override
  String get notConnected => 'Нет подключения к узлу.';

  @override
  String get me => 'я';

  @override
  String get tabChats => 'Чаты';

  @override
  String get tabNodes => 'Узлы';

  @override
  String get tabMap => 'Карта';

  @override
  String get tabNetworks => 'Сети';

  @override
  String get tabDevice => 'Устройство';

  @override
  String get linkStateOff => 'отключено';

  @override
  String get linkStateScanning => 'поиск';

  @override
  String get linkStateConnecting => 'подключение';

  @override
  String get linkStateConnected => 'подключено';

  @override
  String get linkStateReconnecting => 'переподключение';

  @override
  String get linkErrUnsupported =>
      'Bluetooth на этом телефоне не поддерживается.';

  @override
  String get linkErrLocationOff =>
      'Включите геолокацию: без неё Android не ищет Bluetooth-устройства (само приложение ваше местоположение не использует).';

  @override
  String get linkErrBluetoothOff => 'Включите Bluetooth, чтобы найти узел.';

  @override
  String linkErrScan(String detail) {
    return 'Не удалось выполнить поиск: $detail';
  }

  @override
  String get linkErrConnect =>
      'Не удалось подключиться к узлу. Он включён и рядом?';

  @override
  String get connectTagline => 'Один mesh-клиент. Три сети.';

  @override
  String get connectScanning => 'Поиск…';

  @override
  String get connectScan => 'Найти узлы';

  @override
  String get openSettings => 'Открыть настройки';

  @override
  String get tryAgain => 'Повторить';

  @override
  String get connectReconnecting => 'Переподключение к узлу…';

  @override
  String get connectConnecting => 'Подключение…';

  @override
  String get connectStop => 'Стоп';

  @override
  String get connectEmptyTitle => 'Узлы EveryMesh не найдены';

  @override
  String get connectEmptyBody =>
      'Включите узел: он виден как MS-xxxx.\nПроверьте, что Bluetooth и геолокация включены.';

  @override
  String get language => 'Язык';

  @override
  String get languageSystem => 'Как в системе';

  @override
  String get languageRussian => 'Русский';

  @override
  String get languageEnglish => 'English';

  @override
  String get chatsEmptyTitle => 'Переписок пока нет';

  @override
  String get chatsEmptyBody =>
      'Сюда приходят сообщения из MeshCore и Meshtastic. Начните чат с узла или контакта либо откройте канал кнопкой +.';

  @override
  String get newChatTooltip => 'Новый чат';

  @override
  String get chatsLongFastSubtitle =>
      'Стандартный канал Meshtastic (общий ключ)';

  @override
  String get chatsPublicSubtitle => 'Публичный канал MeshCore (общий ключ)';

  @override
  String get contacts => 'Контакты';

  @override
  String chatsContactsSubtitle(String count) {
    return 'Сохранено: $count · отсканируйте QR или вставьте ссылку';
  }

  @override
  String get myQrCode => 'Мой QR-код';

  @override
  String get chatsMyQrSubtitle =>
      'Поделиться узлом с приложениями MeshCore / Meshtastic';

  @override
  String previewYou(String text) {
    return 'вы: $text';
  }

  @override
  String get threadGone => 'Этой переписки больше нет.';

  @override
  String threadHint(String title) {
    return 'Сообщение для $title…';
  }

  @override
  String get sendTooltip => 'Отправить';

  @override
  String get detailsFrom => 'От';

  @override
  String get detailsPath => 'Маршрут';

  @override
  String get pathDirect => 'Напрямую (слышно от отправителя)';

  @override
  String pathRelayUnknown(String hops) {
    return '$hops, ретранслятор неизвестен';
  }

  @override
  String pathVia(String hops, String via) {
    return '$hops · через $via';
  }

  @override
  String get detailsSignal => 'Сигнал';

  @override
  String signalAtLastHop(String rssi) {
    return '$rssi дБм на последнем хопе';
  }

  @override
  String get detailsSecurity => 'Защита';

  @override
  String get detailsTime => 'Время';

  @override
  String get detailsDelivery => 'Доставка';

  @override
  String get detailsSenderPosition => 'Позиция отправителя';

  @override
  String get traceToSender => 'Трассировка до отправителя';

  @override
  String get deliveryQueued => 'в очереди';

  @override
  String get deliverySent => 'отправлено';

  @override
  String get deliveryHopAcked => 'принято ретранслятором';

  @override
  String get deliveryDelivered => 'доставлено';

  @override
  String get deliveryStored => 'сохранено для доставки позже';

  @override
  String get deliveryFailed => 'не доставлено';

  @override
  String get errBadFrame => 'повреждённый кадр';

  @override
  String get errUnknownRequest => 'неизвестный запрос';

  @override
  String get errNoRoute => 'нет маршрута';

  @override
  String get errQueueFull => 'очередь заполнена';

  @override
  String get errUnsupported => 'не поддерживается';

  @override
  String get errBusy => 'занято';

  @override
  String get errNoAck => 'нет подтверждения';

  @override
  String get errNoSession => 'нет сессии';

  @override
  String get errNoKey => 'нет ключа';

  @override
  String get errTooLarge => 'слишком длинное';

  @override
  String get errRejected => 'отклонено';

  @override
  String errCode(String code) {
    return 'ошибка $code';
  }

  @override
  String get secShortNone => '--';

  @override
  String get secShortE2e => 'E2E';

  @override
  String get secShortEnvelope => 'КОНВ';

  @override
  String get secShortGroup => 'ГРП';

  @override
  String get secShortChannel => 'КАН';

  @override
  String get secShortDirect => 'ЛС';

  @override
  String get secShortBridged => 'ШЛЮЗ';

  @override
  String get secShortPlain => 'ОТКР';

  @override
  String get secShortOpaque => '?';

  @override
  String get secNone => 'Сессии пока нет';

  @override
  String get secE2e => 'EveryMesh E2E · Noise XX, прямая секретность';

  @override
  String get secEnvelope => 'Запечатанный конверт EveryMesh (Noise X)';

  @override
  String get secGroup => 'Групповой ключ сети EveryMesh';

  @override
  String get secChannel =>
      'Только общий ключ канала (прочитает любой, у кого есть ключ)';

  @override
  String get secDirect => 'Личное сообщение, ключи узлов';

  @override
  String get secBridged => 'Прошло через шлюз совместимости';

  @override
  String get secPlain => 'ОТКРЫТЫЙ ТЕКСТ в эфире';

  @override
  String get secOpaque => 'Зашифровано, ключа у нас нет';

  @override
  String get modeScan => 'Скан (обе сети)';

  @override
  String get modeMeshCore => 'Только MeshCore';

  @override
  String get modeMeshtastic => 'Только Meshtastic';

  @override
  String get modeScanDesc => 'MeshCore + Meshtastic поочерёдно на одном радио';

  @override
  String get modeMeshCoreDesc =>
      'Только MeshCore; радио: Настройки → Сеть MeshCore';

  @override
  String get modeMeshtasticDesc =>
      'Только Meshtastic; радио: Настройки → Сеть Meshtastic';

  @override
  String get wifiStateOff => 'Выключен';

  @override
  String get wifiStateConnecting => 'Подключение';

  @override
  String get wifiStateConnected => 'Подключён';

  @override
  String get wifiStateFailed => 'Ошибка';

  @override
  String get roleNormal => 'Обычный';

  @override
  String get roleLeaf => 'Оконечный (LEAF)';

  @override
  String get roleAnchor => 'Якорь (ANCHOR)';

  @override
  String roleUnknown(String n) {
    return 'роль $n';
  }

  @override
  String get roleDescNormal =>
      'Обычный: отправляет, принимает и ретранслирует.';

  @override
  String get roleDescLeaf =>
      'Оконечный: узел на батарее; спит, цепляется к базовому узлу и никогда не ретранслирует.';

  @override
  String get roleDescAnchor =>
      'Якорь: всегда включён; ретранслирует, обслуживает оконечные узлы, хранит сообщения для спящих (store-and-forward).';

  @override
  String get profileEu868 => 'EU868 (SF8, 125 кГц)';

  @override
  String get profileEu868Long => 'EU868 дальний (SF10)';

  @override
  String get profileEu868Fast => 'EU868 быстрый (SF7, 250 кГц)';

  @override
  String get profileUs915 => 'US915 (SF8, 125 кГц)';

  @override
  String get protoUnknown => 'неизвестно';

  @override
  String dbm(String value) {
    return '$value дБм';
  }

  @override
  String signalWithSnr(String rssi, String snr) {
    return '$rssi дБм, SNR $snr дБ';
  }

  @override
  String radioSummary(
    String freq,
    String bw,
    String sf,
    String cr,
    String power,
  ) {
    return '$freq МГц · BW$bw · SF$sf · CR4/$cr · $power дБм';
  }

  @override
  String volts(String value) {
    return '$value В';
  }

  @override
  String seconds(String value) {
    return '$value с';
  }

  @override
  String uptimeValue(String h, String m, String s) {
    return '$h ч $m мин $s с';
  }

  @override
  String hopsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count хопа',
      many: '$count хопов',
      few: '$count хопа',
      one: '$count хоп',
    );
    return '$_temp0';
  }

  @override
  String nodesCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count узла',
      many: '$count узлов',
      few: '$count узла',
      one: '$count узел',
    );
    return '$_temp0';
  }

  @override
  String framesCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count кадра',
      many: '$count кадров',
      few: '$count кадра',
      one: '$count кадр',
    );
    return '$_temp0';
  }

  @override
  String agoSecondsShort(String n) {
    return '$n с';
  }

  @override
  String agoMinutesShort(String n) {
    return '$n мин';
  }

  @override
  String agoHoursShort(String n) {
    return '$n ч';
  }

  @override
  String agoDaysShort(String n) {
    return '$n д';
  }

  @override
  String agoShortSuffix(String ago) {
    return '$ago назад';
  }

  @override
  String get timeNever => 'никогда';

  @override
  String get agoJustNow => 'только что';

  @override
  String agoSeconds(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count секунды назад',
      many: '$count секунд назад',
      few: '$count секунды назад',
      one: '$count секунду назад',
    );
    return '$_temp0';
  }

  @override
  String agoMinutes(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count минуты назад',
      many: '$count минут назад',
      few: '$count минуты назад',
      one: '$count минуту назад',
    );
    return '$_temp0';
  }

  @override
  String agoHours(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count часа назад',
      many: '$count часов назад',
      few: '$count часа назад',
      one: '$count час назад',
    );
    return '$_temp0';
  }

  @override
  String agoDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count дня назад',
      many: '$count дней назад',
      few: '$count дня назад',
      one: '$count день назад',
    );
    return '$_temp0';
  }

  @override
  String get nodesEmptyTitle => 'Слушаем эфир…';

  @override
  String get nodesEmptyBody =>
      'Здесь появятся все узлы, услышанные в Meshtastic и MeshCore, со значком сети и уровнем защиты.';

  @override
  String get rowNetwork => 'Сеть';

  @override
  String get rowIdentity => 'Идентификатор';

  @override
  String get rowSignal => 'Сигнал';

  @override
  String get rowHops => 'Хопы';

  @override
  String get rowRole => 'Роль';

  @override
  String get rowSecurity => 'Защита';

  @override
  String get rowLastHeard => 'Последний раз';

  @override
  String get rowPosition => 'Позиция';

  @override
  String get nodeRoleAnchor =>
      'Якорь (всегда включён, хранит сообщения для спящих)';

  @override
  String get nodeRoleLeafAsleep => 'Оконечный, сейчас спит';

  @override
  String get nodeRoleNode => 'Узел';

  @override
  String get noMessageYet => 'Сообщениями ещё не обменивались';

  @override
  String get messageE2e => 'Написать (E2E)';

  @override
  String messageOn(String network) {
    return 'Написать в $network';
  }

  @override
  String get traceRoute => 'Трассировка';

  @override
  String traceDirect(String ms) {
    return 'Напрямую, $ms мс туда и обратно';
  }

  @override
  String traceVia(String path, String ms) {
    return '$path  ·  $ms мс туда и обратно';
  }

  @override
  String get traceNoAnswer => 'Нет ответа (нет маршрута или узел спит)';

  @override
  String repliesGoOut(String network, String security) {
    return 'Ответы уходят в $network с защитой этой сети ($security) и не перешифровываются в EveryMesh.';
  }

  @override
  String get mapSharePosition => 'Передавать мою позицию';

  @override
  String get mapWaitingGps => 'ожидание GPS…';

  @override
  String get mapBroadcasting => 'передаётся на узел каждые 5 мин';

  @override
  String mapNodesWithPosition(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count узла с позицией',
      many: '$count узлов с позицией',
      few: '$count узла с позицией',
      one: '$count узел с позицией',
    );
    return '$_temp0';
  }

  @override
  String get mapNoPositions =>
      'Позиций пока нет. Включите «Передавать мою позицию» (нужны GPS и интернет для карты) или дождитесь, пока узел сообщит свою позицию.';

  @override
  String get zoomIn => 'Приблизить';

  @override
  String get zoomOut => 'Отдалить';

  @override
  String get fitAll => 'Показать все узлы';

  @override
  String latNorth(String deg) {
    return '$deg° с. ш.';
  }

  @override
  String latSouth(String deg) {
    return '$deg° ю. ш.';
  }

  @override
  String get networksHeard => 'Слышимые сети';

  @override
  String networksNothing(String scan) {
    return 'Пока ничего не слышно. В режиме «$scan» узел поочерёдно слушает MeshCore и Meshtastic.';
  }

  @override
  String networkSubtitle(String nodes, String frames, String ago) {
    return '$nodes · $frames · последний $ago';
  }

  @override
  String get radioMode => 'Режим радио';

  @override
  String radioModeHint(String scan) {
    return 'Одно радио, две сети: в режиме «$scan» узел делит эфир между MeshCore и Meshtastic.';
  }

  @override
  String get announceNow => 'Отправить анонс';

  @override
  String get securityBoundary => 'Граница безопасности';

  @override
  String get securityBoundaryBody =>
      'Трафик каналов Meshtastic LongFast и MeshCore Public защищён только общим ключом, который есть у каждого участника канала. Личные сообщения MeshCore шифруются ключами узлов. Каждое сообщение помечено соответственно.';

  @override
  String get rowName => 'Имя';

  @override
  String get rowAddress => 'Адрес';

  @override
  String get rowPublicKey => 'Публичный ключ';

  @override
  String get rowFirmware => 'Прошивка';

  @override
  String get rowRadio => 'Радио';

  @override
  String get rowMode => 'Режим';

  @override
  String get rowBattery => 'Батарея';

  @override
  String get batteryNoGauge => 'нет датчика / USB';

  @override
  String get rowUptime => 'Аптайм';

  @override
  String get rowNeighbours => 'Соседи';

  @override
  String get rowFrames => 'Кадры';

  @override
  String framesRxTx(String rx, String tx) {
    return 'приём $rx · передача $tx';
  }

  @override
  String get rowDutyCycle => 'Загрузка эфира';

  @override
  String get rowLastSignal => 'Последний сигнал';

  @override
  String get rowLink => 'Связь';

  @override
  String get settings => 'Настройки';

  @override
  String get myQr => 'Мой QR';

  @override
  String get wifi => 'Wi-Fi';

  @override
  String get rename => 'Переименовать';

  @override
  String get disconnect => 'Отключиться';

  @override
  String get events => 'События';

  @override
  String get nodeNameTitle => 'Имя узла';

  @override
  String get nodeNameHint => 'Видно на экране узла и в других сетях';

  @override
  String get settingsApp => 'Приложение';

  @override
  String get settingsNode => 'Узел';

  @override
  String get settingsNodeHint =>
      'Сохраняются на узле; для применения он перезагружается.';

  @override
  String get nameHelper =>
      'Видно на экране, в маяках и пользователям Meshtastic/MeshCore';

  @override
  String get regionProfile => 'Регион / радиопрофиль';

  @override
  String txPower(String value) {
    return 'Мощность передачи: $value дБм';
  }

  @override
  String beaconInterval(String value) {
    return 'Интервал маяка: $value с';
  }

  @override
  String get bootMode => 'Режим радио при запуске';

  @override
  String get settingsSaved =>
      'Сохранено. Узел перезагрузится и переподключится через несколько секунд.';

  @override
  String get saveAndRestart => 'Сохранить и перезагрузить узел';

  @override
  String get identityNote =>
      'Адрес и ключи здесь не меняются: они хранятся в самом узле.';

  @override
  String get myQrTooltip => 'Мой QR';

  @override
  String get pasteLink => 'Вставить ссылку';

  @override
  String get scanQr => 'Сканировать QR';

  @override
  String get addFromLink => 'Добавить контакт по ссылке';

  @override
  String notAContactLink(String reason) {
    return 'Это не ссылка на контакт: $reason';
  }

  @override
  String get invalidMeshCoreKey =>
      'в ссылке MeshCore нет корректного public_key (64 hex)';

  @override
  String get invalidMeshCoreUnknown => 'неизвестная ссылка MeshCore';

  @override
  String invalidMeshtasticKind(String kind) {
    return 'неизвестная ссылка Meshtastic (/$kind/)';
  }

  @override
  String invalidMeshtasticContact(String detail) {
    return 'повреждённый контакт Meshtastic: $detail';
  }

  @override
  String get invalidNotALink => 'это не ссылка MeshCore или Meshtastic';

  @override
  String channelLinkTitle(String network) {
    return 'Ссылка на канал $network';
  }

  @override
  String get channelLinksUnsupported =>
      'Ссылки на каналы пока не поддерживаются: узел использует стандартные каналы (Meshtastic LongFast, MeshCore Public).';

  @override
  String addContactTitle(String network) {
    return 'Добавить контакт $network?';
  }

  @override
  String contactType(String type) {
    return 'Тип: $type';
  }

  @override
  String get mcTypeChat => 'чат';

  @override
  String get mcTypeRepeater => 'ретранслятор';

  @override
  String get mcTypeRoom => 'комната (room server)';

  @override
  String get mcTypeSensor => 'датчик';

  @override
  String mcTypeOther(String n) {
    return 'тип $n';
  }

  @override
  String get contactSaved => 'Контакт сохранён';

  @override
  String get contactUpdated => 'Контакт обновлён';

  @override
  String noContactsTitle(String network) {
    return 'Нет контактов $network';
  }

  @override
  String noContactsBody(String network) {
    return 'Отсканируйте QR контакта из приложения $network или вставьте ссылку.';
  }

  @override
  String heardAgo(String ago) {
    return 'слышен $ago';
  }

  @override
  String get copyLink => 'Копировать ссылку';

  @override
  String get shareLink => 'Поделиться ссылкой';

  @override
  String get scanContactQr => 'Сканировать QR контакта';

  @override
  String get torch => 'Фонарик';

  @override
  String cameraUnavailable(String code) {
    return 'Камера недоступна: $code\nРазрешите доступ к камере в настройках Android или вставьте ссылку.';
  }

  @override
  String get scanHint => 'QR-код контакта MeshCore или Meshtastic';

  @override
  String get qrAsking => 'Запрашиваем у узла его идентификаторы…';

  @override
  String get qrConnect => 'Подключитесь к узлу, чтобы показать его QR-код.';

  @override
  String get qrNeedsFirmware => 'Нужна прошивка с GET_IDENTITIES (0x14).';

  @override
  String get qrNoMeshCoreKey => 'Узел не сообщил ключ MeshCore.';

  @override
  String shareSubject(String name) {
    return 'Контакт $name';
  }

  @override
  String get qrNoMeshtasticKey =>
      'Внимание: узел не публикует публичный ключ Meshtastic, а свежие версии приложения Meshtastic не импортируют контакт без него. Узел всё равно доступен в LongFast и по личному сообщению на его !id.';

  @override
  String get qrScanMeshCore =>
      'Отсканируйте в приложении MeshCore (Контакты → Сканировать QR), чтобы добавить узел в контакты.';

  @override
  String get qrScanMeshtastic =>
      'Отсканируйте в приложении Meshtastic (Узлы → поделиться/сканировать контакт), чтобы добавить узел.';

  @override
  String wifiSaved(String ssid) {
    return 'Сохранено. Узел подключается к «$ssid»…';
  }

  @override
  String get wifiTurnedOff => 'Wi-Fi выключен';

  @override
  String get wifiAsking => 'Запрашиваем узел… (нужна прошивка с GET_WIFI 0x16)';

  @override
  String get ipAddress => 'IP-адрес';

  @override
  String get urlCopied => 'Адрес скопирован';

  @override
  String wifiEndpoints(String list) {
    return 'Эндпоинты: $list. Телефон должен быть в той же сети.';
  }

  @override
  String get wifiConnectTitle => 'Подключение узла к Wi-Fi';

  @override
  String get wifiConnectHint =>
      'Только сети 2,4 ГГц. Настройки сохраняются на узле.';

  @override
  String get ssidLabel => 'Имя сети (SSID)';

  @override
  String get password => 'Пароль';

  @override
  String get showPassword => 'Показать пароль';

  @override
  String get hidePassword => 'Скрыть пароль';

  @override
  String get saveConnect => 'Сохранить и подключить';

  @override
  String get turnOff => 'Выключить';

  @override
  String get repeaterSection => 'Ретранслятор';

  @override
  String get repeaterHint =>
      'Пересылка чужих пакетов. Настройки сохраняются на узле.';

  @override
  String get repeatMeshtastic => 'Ретрансляция Meshtastic';

  @override
  String get repeatMeshCore => 'Ретрансляция MeshCore';

  @override
  String repeatMcTxDelay(String value) {
    return 'txdelay (flood): $value';
  }

  @override
  String get repeatMcTxDelayHint =>
      'Случайная пауза перед пересылкой flood-пакета, в долях его времени в эфире. Стандартно: 0,5.';

  @override
  String repeatMcDirectTxDelay(String value) {
    return 'direct.txdelay: $value';
  }

  @override
  String get repeatMcDirectTxDelayHint =>
      'То же для пакетов с известным маршрутом. Стандартно: 0,2.';

  @override
  String get repeatDelayNote =>
      'Большие значения уменьшают коллизии в плотной сети, но замедляют доставку.';

  @override
  String repeatMtDelay(String value) {
    return 'Задержка Meshtastic: ×$value';
  }

  @override
  String get repeatMtDelayHint =>
      'Множитель стандартного окна ожидания (contention window) Meshtastic перед ретрансляцией (1,0 = как в обычной прошивке Meshtastic).';

  @override
  String repeatStats(String sent, String dropped, String airtime) {
    return 'Ретранслировано $sent · отброшено $dropped · эфир $airtime‰';
  }

  @override
  String get repeatLoading => 'Загрузка настроек ретранслятора…';

  @override
  String get repeatDefaults => 'Стандартные значения';

  @override
  String get repeatSave => 'Сохранить настройки ретранслятора';

  @override
  String get repeatSaved => 'Настройки ретранслятора сохранены';

  @override
  String get posSection => 'Местоположение';

  @override
  String get posSectionHint =>
      'Откуда узел берёт координаты и как ими делится.';

  @override
  String get posPhoneSwitch => 'Передавать координаты телефона на ноду';

  @override
  String get posPhoneHint =>
      'У узла нет своего GPS: телефон — единственный источник координат. Пока включено, приложение отправляет местоположение телефона на узел каждые 5 минут (настройка хранится на телефоне, нужно разрешение на геолокацию).';

  @override
  String posLastSent(String lat, String lon, String time) {
    return 'Последние отправленные на узел: $lat, $lon в $time';
  }

  @override
  String get posNotSentYet =>
      'На узел пока ничего не отправлено (ожидание GPS или подключения).';

  @override
  String posNeedsPhone(String phone) {
    return 'Для рассылки узлу нужны координаты: сначала включите «$phone».';
  }

  @override
  String get posNodeSettings => 'Сохраняется на узле:';

  @override
  String get posMtBroadcast => 'Рассылать позицию в Meshtastic';

  @override
  String get posMtBroadcastHint =>
      'Отправляет пакет с позицией каждый интервал и отвечает на запросы позиции, как обычный узел Meshtastic.';

  @override
  String get posMtInterval => 'Интервал рассылки';

  @override
  String posMinutes(String n) {
    return '$n мин';
  }

  @override
  String get posIntervalCustom => 'Другой…';

  @override
  String get posIntervalCustomTitle => 'Интервал в минутах';

  @override
  String get posIntervalInvalid => 'Введите целое число минут, не меньше 1';

  @override
  String get posPrecision => 'Точность позиции';

  @override
  String get posPrecisionHint =>
      'Перед рассылкой координаты округляются до области примерно такого размера — как настройка точности позиции в приложении Meshtastic.';

  @override
  String get posPrecisionExact => 'Точно';

  @override
  String posPrecisionItem(String distance, String bits) {
    return '$distance ($bits бит)';
  }

  @override
  String posMeters(String value) {
    return '≈ $value м';
  }

  @override
  String posKm(String value) {
    return '≈ $value км';
  }

  @override
  String get posMcShare => 'Добавлять координаты в анонсы MeshCore';

  @override
  String get posMcShareHint =>
      'Тогда приложения MeshCore покажут узел на карте.';

  @override
  String get posLoading => 'Загрузка настроек местоположения…';

  @override
  String posLoadFailed(String error) {
    return 'Не удалось загрузить настройки местоположения: $error';
  }

  @override
  String get posSave => 'Сохранить настройки местоположения';

  @override
  String get posAnswerOk => 'Узел сохранил настройки местоположения.';

  @override
  String get positionSavedLog => 'настройки передачи позиции сохранены';

  @override
  String get radioMtTitle => 'Сеть Meshtastic';

  @override
  String get radioMtSubtitle =>
      'Регион, пресет модема, частота, основной канал и ключ';

  @override
  String get radioMcTitle => 'Сеть MeshCore';

  @override
  String get radioMcSubtitle => 'Частота, полоса, SF, CR, мощность и каналы';

  @override
  String get radioSettingsHeader => 'Радионастройки сетей';

  @override
  String get radioLoading => 'Загрузка радионастроек…';

  @override
  String radioLoadFailed(String error) {
    return 'Не удалось загрузить радионастройки: $error';
  }

  @override
  String get radioReload => 'Загрузить с узла';

  @override
  String get radioWarning =>
      'Неверные настройки отключат узел от локальной сети: он перестанет слышать другие узлы, а они его. Меняйте их, только если знаете параметры своей сети.';

  @override
  String get radioSave => 'Сохранить на узле';

  @override
  String get radioConfirmTitle => 'Применить радионастройки?';

  @override
  String get radioConfirmBody =>
      'Узел сразу перейдёт на новые настройки, без перезагрузки. Если они не совпадут с локальной сетью, узел потеряет с ней связь.';

  @override
  String get radioApply => 'Применить';

  @override
  String get radioSavedLog => 'радионастройки сохранены';

  @override
  String get radioAnswerOk => 'Узел применил настройки.';

  @override
  String radioAnswerError(String error) {
    return 'Узел отклонил настройки: $error';
  }

  @override
  String radioNoAnswer(String error) {
    return 'Нет ответа от узла: $error';
  }

  @override
  String get radioTimeout => 'Узел не ответил за 10 с.';

  @override
  String get radioFixErrors => 'Сначала исправьте отмеченные поля.';

  @override
  String radioTooLarge(String len, String max) {
    return 'Слишком много данных для одного кадра ($len из $max байт): удалите канал или сократите названия.';
  }

  @override
  String get radioFreqInvalid => 'Введите 150–960 МГц, до 3 знаков после точки';

  @override
  String radioTxPower(String value) {
    return 'Мощность передачи: $value';
  }

  @override
  String get radioTxPowerMax => 'максимум региона';

  @override
  String get radioBandwidth => 'Полоса';

  @override
  String get radioSf => 'Коэффициент расширения (SF)';

  @override
  String get radioCr => 'Скорость кодирования (CR)';

  @override
  String radioKhz(String value) {
    return '$value кГц';
  }

  @override
  String get radioUnsaved => 'Есть несохранённые изменения';

  @override
  String get generateKey => 'Сгенерировать случайный ключ';

  @override
  String get keyCopied => 'Ключ скопирован';

  @override
  String get copyKey => 'Копировать ключ';

  @override
  String get mtRegion => 'Регион';

  @override
  String get mtRegionHint =>
      'Определяет разрешённый диапазон и предел мощности; должен совпадать с другими узлами.';

  @override
  String get mtUsePreset => 'Использовать пресет';

  @override
  String get mtPreset => 'Пресет модема';

  @override
  String get mtCustomHint =>
      'Ручные параметры модема: у всех узлов сети они должны совпадать.';

  @override
  String get mtFrequencySection => 'Частота';

  @override
  String get mtChannelNum => 'Частотный слот';

  @override
  String get mtChannelNumHelper => '0 = автоматически по имени канала';

  @override
  String get mtChannelNumInvalid => 'Введите целое число 0–65535';

  @override
  String get mtOverrideFreq => 'Переопределить частоту, МГц';

  @override
  String get mtOverrideFreqHelper => 'Пусто или 0 = по региону и слоту';

  @override
  String get mtHopLimit => 'Лимит прыжков (hop limit)';

  @override
  String get mtChannelSection => 'Основной канал';

  @override
  String get mtChannelName => 'Имя канала';

  @override
  String get mtChannelNameHelper => 'Пусто = имя пресета (например, LongFast)';

  @override
  String get mtChannelNameInvalid =>
      'Не больше 11 байт (кириллическая буква занимает 2)';

  @override
  String get mtRegionInvalid =>
      'Выберите регион: узел не принимает незаданный регион и 2,4 ГГц.';

  @override
  String mtHopInvalid(String max) {
    return 'Лимит прыжков должен быть 1–$max';
  }

  @override
  String get mtOkToMqtt => 'OK to MQTT (разрешить MQTT)';

  @override
  String get mtOkToMqttHint =>
      'Разрешить шлюзам MQTT выгружать мои сообщения в интернет';

  @override
  String get mtPsk => 'Ключ шифрования (PSK)';

  @override
  String get mtPskDefault => 'Стандартный ключ (AQ==)';

  @override
  String get mtPskNone => 'Без шифрования';

  @override
  String get mtPskCustom => 'Свой ключ (base64)';

  @override
  String get mtPskCustomLabel => 'Ключ, base64';

  @override
  String get mtPskCustomHelper => '16 байт (AES-128) или 32 байта (AES-256)';

  @override
  String get mtPskInvalid => 'Введите ключ base64 длиной 16 или 32 байта';

  @override
  String get mtPskNoneWarning => 'Сообщения пойдут в эфир без шифрования.';

  @override
  String get mtEffectiveTitle => 'Узел использует';

  @override
  String mtEffective(String freq, String bw, String sf, String cr) {
    return '$freq МГц · BW $bw · SF$sf · CR 4/$cr';
  }

  @override
  String get mtEffectiveUnknown => 'Узел не сообщил фактическую частоту.';

  @override
  String mtRegionUnknown(String code) {
    return 'Неизвестный регион ($code)';
  }

  @override
  String get mtRegionUnset => 'Не задан';

  @override
  String get mtRegionRu => 'Россия';

  @override
  String get mtRegionEu868 => 'Европа 868 МГц';

  @override
  String get mtRegionUa868 => 'Украина 868 МГц';

  @override
  String get mtRegionKz863 => 'Казахстан 863 МГц';

  @override
  String get mtRegionEu433 => 'Европа 433 МГц';

  @override
  String get mtRegionUa433 => 'Украина 433 МГц';

  @override
  String get mtRegionKz433 => 'Казахстан 433 МГц';

  @override
  String get mtRegionUs => 'США 915 МГц';

  @override
  String get mtRegionAnz => 'Австралия / Новая Зеландия 915 МГц';

  @override
  String get mtRegionAnz433 => 'Австралия / Новая Зеландия 433 МГц';

  @override
  String get mtRegionNz865 => 'Новая Зеландия 865 МГц';

  @override
  String get mtRegionCn => 'Китай';

  @override
  String get mtRegionJp => 'Япония';

  @override
  String get mtRegionKr => 'Корея';

  @override
  String get mtRegionTw => 'Тайвань';

  @override
  String get mtRegionIn => 'Индия';

  @override
  String get mtRegionTh => 'Таиланд';

  @override
  String get mtRegionMy433 => 'Малайзия 433 МГц';

  @override
  String get mtRegionMy919 => 'Малайзия 919 МГц';

  @override
  String get mtRegionSg923 => 'Сингапур';

  @override
  String get mtRegionPh433 => 'Филиппины 433 МГц';

  @override
  String get mtRegionPh868 => 'Филиппины 868 МГц';

  @override
  String get mtRegionPh915 => 'Филиппины 915 МГц';

  @override
  String get mtRegionNp865 => 'Непал';

  @override
  String get mtRegionBr902 => 'Бразилия';

  @override
  String get mtRegionLora24 => '2,4 ГГц (весь мир)';

  @override
  String get mcFrequency => 'Частота, МГц';

  @override
  String get mcPresets => 'Рекомендуемые настройки';

  @override
  String get mcPresetsHint =>
      'Пресеты сообщества из официального приложения MeshCore. Выберите тот, что использует ваша локальная сеть.';

  @override
  String get mcPresetCustom => 'Свои значения';

  @override
  String get mcChannels => 'Каналы';

  @override
  String get mcChannelsEmpty => 'Каналов нет';

  @override
  String get mcChannelAdd => 'Добавить канал';

  @override
  String get mcChannelEdit => 'Изменить канал';

  @override
  String get mcChannelName => 'Имя канала';

  @override
  String get mcChannelNameInvalid => 'Введите имя, до 31 байта';

  @override
  String get mcChannelSecret => 'Секрет (hex или base64)';

  @override
  String get mcChannelSecretHelper =>
      '16 или 32 байта: 32/64 hex-цифры или base64';

  @override
  String get mcSecretInvalid =>
      'Введите 32 или 64 hex-цифры либо base64 длиной 16 или 32 байта';

  @override
  String get mcHashtagDerive => 'Ключ из #имени';

  @override
  String get mcHashtagHint =>
      'Хэштег-каналы (имя начинается с #) используют ключ, вычисленный из имени, как в официальном приложении MeshCore: войти может любой, кто знает имя.';

  @override
  String get mcPublicKeyNote => 'Общеизвестный ключ Public';

  @override
  String get mcAddPublic => 'Добавить Public';

  @override
  String mcTxInvalid(String min, String max) {
    return 'Мощность должна быть $min…$max дБм';
  }

  @override
  String get mcOverlapHint =>
      'При стандартных настройках Meshtastic EU_868 LongFast и MeshCore 869.618 МГц пересекаются: в режиме сканирования перенесите одну из сетей на другую частоту.';

  @override
  String get mcRole => 'Роль ноды';

  @override
  String get mcRoleChat => 'Клиент (чат)';

  @override
  String get mcRoleRepeater => 'Ретранслятор';

  @override
  String get mcRoleRoom => 'Комнатный сервер';

  @override
  String get mcRoleSensor => 'Сенсор';

  @override
  String get mcRoleHint =>
      'Роль — это только то, что другие узлы MeshCore видят в наших объявлениях (advert). Чат-ноде, которая заодно ретранслирует, оставьте «Клиент (чат)», чтобы не путать маршрутизацию MeshCore. Сама ретрансляция включается в Настройки → Ретранслятор.';

  @override
  String get mcRoleOpenRepeater => 'Настройки ретранслятора';

  @override
  String get mcRptEnable =>
      'Также работать как ретранслятор (отдельное устройство)';

  @override
  String get mcRptHint =>
      'Тогда узел виден в приложениях MeshCore как два устройства: клиент (чаты, личные сообщения) и ретранслятор со своим именем и ID. Ретранслированные пакеты несут ID ретранслятора, поэтому в путях и трассировках видно его имя. Сама ретрансляция включается в Настройки → Ретранслятор.';

  @override
  String get mcRptName => 'Имя ретранслятора';

  @override
  String get mcRptNameInvalid => 'Введите имя длиной от 1 до 31 байта';

  @override
  String get mcRptId => 'ID ретранслятора (hex, 1 байт)';

  @override
  String get mcRptIdHelper =>
      'Две hex-цифры, например a7. Пусто = автоматически.';

  @override
  String get mcRptIdInvalid =>
      'Введите две hex-цифры (00–ff) или оставьте пустым';

  @override
  String mcRptIdSameAsClient(String id) {
    return 'Должен отличаться от ID клиента ($id)';
  }

  @override
  String mcRptClientId(String id) {
    return 'ID клиента: $id';
  }

  @override
  String get mcRptNodeKey => 'Публичный ключ ретранслятора (от узла)';

  @override
  String mcRptNodeId(String id) {
    return 'ID ретранслятора: $id';
  }

  @override
  String mcChannelsMax(String max) {
    return 'Не больше $max каналов';
  }

  @override
  String mcRemoveChannel(String name) {
    return 'Удалить канал $name?';
  }

  @override
  String traceTitle(String name) {
    return 'Трассировка до $name';
  }

  @override
  String get tracePathLabel => 'Маршрут (hex-хэши через запятую)';

  @override
  String get tracePathHint =>
      'Хэши репитеров MeshCore на весь путь, как в стандартной команде trace: туда, сам узел и обратно.';

  @override
  String tracePathFromVia(String via) {
    return 'Подставлено по репитерам его последнего сообщения ($via).';
  }

  @override
  String get tracePathDirect =>
      'Репитеры неизвестны: трассировка как до прямого соседа.';

  @override
  String get tracePathInvalid =>
      'Введите 1-байтные hex-хэши через запятую, например a1,7e,a1';

  @override
  String get traceStart => 'Трассировать';

  @override
  String get traceWaiting => 'Ждём ответ (до 30 с)…';

  @override
  String get traceNoReply => 'Нет ответа';

  @override
  String get traceNoReplyHint =>
      'Трассировка не вернулась за 30 с: узел или репитер на маршруте недоступен.';

  @override
  String get traceTowards => 'Туда';

  @override
  String get traceBack => 'Обратно';

  @override
  String get traceNoRelays => 'напрямую, без ретрансляторов';

  @override
  String traceSnr(String db) {
    return 'SNR $db дБ';
  }

  @override
  String traceRtt(String ms) {
    return 'Туда и обратно: $ms мс';
  }

  @override
  String get traceNeedsLink =>
      'Подключитесь к узлу, чтобы выполнить трассировку.';

  @override
  String get notifChannelName => 'Сообщения';

  @override
  String get notifChannelDesc => 'Входящие mesh-сообщения';

  @override
  String get logPositionDenied => 'позиция: нет разрешения';

  @override
  String logFailed(String what, String error) {
    return '$what: $error';
  }

  @override
  String logSendFailed(String error) {
    return 'ошибка отправки: $error';
  }

  @override
  String logTraceStarted(String id) {
    return 'трассировка до $id запущена';
  }

  @override
  String logTraceResult(String id, String path, String ms) {
    return 'трассировка $id: $path ($ms мс)';
  }

  @override
  String get logTraceDirect => 'напрямую';

  @override
  String logTraceNoAnswer(String id) {
    return 'трассировка $id: нет ответа';
  }

  @override
  String logNodeError(String code, String text) {
    return 'ошибка $code: $text';
  }

  @override
  String get logSettingsSaved => 'настройки сохранены, узел перезагружается';

  @override
  String get logWifiOff => 'Wi-Fi: выключен';

  @override
  String logWifiConnecting(String ssid) {
    return 'Wi-Fi: подключение к $ssid';
  }

  @override
  String evNeighborUp(String id) {
    return 'сосед появился: $id';
  }

  @override
  String evNeighborDown(String id) {
    return 'сосед пропал: $id';
  }

  @override
  String evSession(String id) {
    return 'E2E-сессия с $id';
  }

  @override
  String evRouteFound(String id, String hops) {
    return 'маршрут до $id: $hops';
  }

  @override
  String evRouteLost(String id) {
    return 'маршрут потерян: $id';
  }

  @override
  String evMode(String mode) {
    return 'режим: $mode';
  }
}
