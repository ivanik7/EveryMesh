#!/usr/bin/env bash
# Build the nRF52840 firmware for one or more boards and write
# out/everymesh-<board>.{elf,uf2} (drag-and-drop onto the bootloader drive).
#   tools/build_nrf52.sh                 # every board
#   tools/build_nrf52.sh promicro-diy    # one board
#   EXTRA_FEATURES=bringup tools/build_nrf52.sh promicro-diy
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIR="$ROOT/examples/nrf52840"
OUT="${OUT:-$DIR/out}"
BOARDS=("$@")
if [ ${#BOARDS[@]} -eq 0 ]; then
  BOARDS=(rak4631 t-echo heltec-t114 xiao-nrf52840-kit thinknode-m1 nano-g2-ultra wio-tracker-l1 promicro-diy)
fi
# S140 7.3.0 boards start the application at 0x27000, the others at 0x26000.
base_for() {
  case "$1" in
    xiao-nrf52840-kit|wio-tracker-l1) echo 0x27000 ;;
    *) echo 0x26000 ;;
  esac
}
mkdir -p "$OUT"
cd "$DIR"
TARGET_DIR="${CARGO_TARGET_DIR:-$DIR/target}"
for b in "${BOARDS[@]}"; do
  features="$b"
  suffix=""
  if [ -n "${EXTRA_FEATURES:-}" ]; then
    features="$b,$EXTRA_FEATURES"
    suffix="-${EXTRA_FEATURES//,/-}"
  fi
  echo "== $b ($features)"
  cargo build --release --features "$features"
  cp "$TARGET_DIR/thumbv7em-none-eabihf/release/everymesh-nrf52840" "$OUT/everymesh-$b$suffix.elf"
  python3 "$ROOT/tools/uf2conv.py" "$OUT/everymesh-$b$suffix.elf" --base "$(base_for "$b")" -o "$OUT/everymesh-$b$suffix.uf2"
done
ls -la "$OUT"
