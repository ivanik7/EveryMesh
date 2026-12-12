# Shared firmware pieces

Included with `#[path]` so each example stays a standalone crate.

- `runtime.rs`: the whole node (boot + one main-loop iteration) behind the
  `Platform` / `CompanionLink` traits; `storage.rs`: persisted records over
  `embedded_storage` with a platform-supplied `StorageMap`.
  See docs/PORTING.md.
- `compat.rs` (Meshtastic / MeshCore), `companion.rs` (app protocol),
  `console.rs` (serial console used by all examples), `ui.rs` (+ `font.rs`,
  `logo.rs`: SSD1306 UI).
- `wifi.rs`, `http_api.rs`: Wi-Fi station + HTTP API, ESP only.

Common code prints with `println!`, which each binary defines before its
`mod` items (the ESP examples map it to `esp_println`).
