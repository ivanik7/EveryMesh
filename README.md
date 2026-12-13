<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/everymesh-logo.png">
    <img alt="EveryMesh" src="assets/everymesh-logo-light.png" width="520">
  </picture>
</p>

# EveryMesh

Прошивка для LoRa-нод, которая на одном радио одновременно работает в сетях **Meshtastic** и **MeshCore**, плюс Android-приложение и HTTP API по Wi-Fi.

> **Основано на [MeshStar](https://github.com/MaliosDark/MeshStar)** (Rust, GPL-3.0). EveryMesh — его форк. Собственный эфирный протокол MeshStar отсюда убран, а совместимость с Meshtastic и MeshCore доведена до работы со стоковыми нодами.

## Возможности

- **Режим «Скан».** Радио стоит на Meshtastic и каждые ~50 мс проверяет эфир MeshCore (CAD), поэтому принимает обе сети. Можно также закрепить одну сеть.
- **Meshtastic:**
  - каналы с PSK, личные сообщения (PKI, X25519), ACK/NAK, повторы, NodeInfo с публичным ключом;
  - traceroute, позиция с огрублением, флаг OK to MQTT;
  - любые регион, пресет, слот и мощность.
- **MeshCore:**
  - публичный и хештег-каналы, личные сообщения с ACK и повторами;
  - адверты с ролью и координатами, TRACE;
  - отдельная «вторая личность» ретранслятора со своим именем и ID: в путях и трассировках видно её имя.
- **Ретранслятор для обеих сетей:** включается отдельно для каждой, задержки как в стоковых прошивках.
- **Android-приложение (Flutter), русский и английский:**
  - чаты и контакты, обмен контактами через QR;
  - все настройки радио обеих сетей, ретранслятор, трассировка;
  - местоположение, Wi-Fi.
- **Wi-Fi + HTTP JSON API** для ботов (`examples/common/http_api.rs`, контракт в `docs/COMPANION_EXTENSIONS.md`).
- **OLED:** интерфейс на русском и английском, автоотключение экрана, заряд аккумулятора как в Meshtastic. Долгое удержание кнопки (5 с) выключает ноду (глубокий сон).

## Железо

Проверено на **Heltec WiFi LoRa 32 V3** (ESP32-S3 + SX1262). Остальные примеры в `examples/` унаследованы от MeshStar и в этом форке не проверялись.

## Прошивка из браузера

**https://ivanik7.github.io/EveryMesh/** — выберите плату и прошейте её прямо из Chrome или Edge на компьютере (Web Serial). ESP32: обновление с сохранением настроек или полная установка со стиранием. nRF52840: файл `.uf2`, перезагрузка в загрузчик и пошаговая инструкция. На сайте всегда последняя успешная сборка ветки `main` (`.github/workflows/pages.yml`, подробности в `docs/WEB_FLASHER.md`).

## Сборка

```sh
# Прошивка (нужен тулчейн esp: espup)
cd examples/esp32-sx1262
source ~/export-esp.sh
cargo +esp build --release
esptool.py --chip esp32s3 elf2image --flash-mode dio --flash-freq 80m --flash-size 8MB -o app.bin target/xtensa-esp32s3-none-elf/release/everymesh-esp32-sx1262
esptool.py --chip esp32s3 write_flash 0x10000 app.bin
# новая плата целиком: 0x0 firmware/bootloader-esp32s3.bin, 0x8000 firmware/partitions-8mb.bin, 0x10000 app.bin

# Тесты
cargo test --workspace --release

# Приложение
cd app && flutter test && cd android && ./gradlew assembleRelease
```

## Документация

- `docs/APP_MAP.md` — карта Android-приложения (все вкладки, экраны, функции, офлайн/онлайн матрица и структура кода).
- `docs/COMPANION_EXTENSIONS.md` — протокол приложения ↔ нода ↔ Wi-Fi API в этом форке.
- `docs/research/` — заметки о протоколах Meshtastic и MeshCore.
- Остальные документы в `docs/` описывают исходную архитектуру MeshStar.

## Брендинг

Все картинки (иконка приложения, логотипы, заставка OLED) делаются из `assets/everymesh-icon.png`: `python3 tools/brand_assets.py [исходник.png]`, затем `python3 tools/logo_to_rs.py` и в `app/` — `dart run flutter_launcher_icons`. Шрифт надписи — Exo 2 (SIL OFL, `tools/fonts/`).

## Лицензия

GPL-3.0, как у исходного проекта (см. `LICENSE`). Это изменённая версия MeshStar: история изменений — в git-истории этого репозитория.
