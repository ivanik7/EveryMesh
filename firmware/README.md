# firmware/

* `original-heltec-v3/`, the original EveryMesh v0.1.0-alpha firmware (see its README).
* `bootloader-esp32s3.bin`, stock ESP-IDF 5.2.1 second-stage bootloader for ESP32-S3 (8 MB, DIO, 80 MHz), used by `tools/flash_example.sh … full`.
* `partitions-8mb.bin`, EveryMesh OTA partition table (see `partitions-8mb.csv`): nvs 0x9000, phy_init 0xF000, ota_0 0x10000 (3 MiB), ota_1 0x310000 (3 MiB), otadata 0x610000 (8 KiB), spiffs 0x620000 (1 MiB).
