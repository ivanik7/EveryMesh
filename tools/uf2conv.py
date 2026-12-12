#!/usr/bin/env python3
"""Convert a firmware image to UF2 for the Adafruit nRF52 bootloader.

A small, self-contained writer for the UF2 format
(https://github.com/microsoft/uf2, format spec; no code copied).

Input: an ELF (the loadable segments are placed at their physical
addresses) or a raw .bin (placed at --base). Output: 512-byte UF2 blocks,
256 payload bytes each, family ID present (flag 0x2000).

    tools/uf2conv.py firmware.elf -o everymesh-rak4631.uf2
    tools/uf2conv.py firmware.bin --base 0x26000 -o out.uf2
    tools/uf2conv.py firmware.elf --base 0x26000 --check -o out.uf2

Defaults: family 0xADA52840 (nRF52840, Adafruit bootloader). With --base
and an ELF, the image must start exactly there (guards against flashing an
S140 v6 build, app at 0x26000, onto an S140 v7 board, app at 0x27000).
"""
import argparse
import struct
import sys

UF2_MAGIC_START0 = 0x0A324655  # "UF2\n"
UF2_MAGIC_START1 = 0x9E5D5157
UF2_MAGIC_END = 0x0AB16F30
UF2_FLAG_FAMILY_ID = 0x00002000
PAYLOAD = 256
NRF52840_FAMILY = 0xADA52840
# Never write the MBR/SoftDevice or the bootloader.
APP_MIN = 0x26000
APP_MAX = 0xF4000


def elf_segments(data):
    """[(paddr, bytes)] of the PT_LOAD segments with file data (ELF32 LE)."""
    if data[:4] != b"\x7fELF" or data[4] != 1 or data[5] != 1:
        raise ValueError("not a 32-bit little-endian ELF")
    e_phoff, = struct.unpack_from("<I", data, 28)
    e_phentsize, e_phnum = struct.unpack_from("<HH", data, 42)
    headers_end = e_phoff + e_phnum * e_phentsize
    segs = []
    for i in range(e_phnum):
        p_type, p_offset, _vaddr, p_paddr, p_filesz, _memsz, p_flags, _align = struct.unpack_from("<8I", data, e_phoff + i * e_phentsize)
        # lld maps the ELF/program headers (+ notes) in a small read-only
        # load segment at file offset 0, below the image: not firmware.
        if p_offset == 0 and not p_flags & 1 and p_filesz < 0x1000 and p_filesz >= headers_end:
            continue
        if p_type == 1 and p_filesz > 0:
            segs.append((p_paddr, data[p_offset:p_offset + p_filesz]))
    return sorted(segs)


def flatten(segs):
    """One contiguous image (gaps filled with 0xFF) and its start address."""
    start = segs[0][0]
    end = max(a + len(b) for a, b in segs)
    img = bytearray(b"\xff" * (end - start))
    for a, b in segs:
        img[a - start:a - start + len(b)] = b
    return start, bytes(img)


def to_uf2(start, img, family):
    nblocks = (len(img) + PAYLOAD - 1) // PAYLOAD
    out = bytearray()
    for i in range(nblocks):
        # Always a full 256-byte payload: the Adafruit nRF52 bootloader drops
        # shorter blocks, never sees the last one and stays in UF2 mode.
        chunk = img[i * PAYLOAD:(i + 1) * PAYLOAD].ljust(PAYLOAD, b"\xff")
        hdr = struct.pack("<8I", UF2_MAGIC_START0, UF2_MAGIC_START1, UF2_FLAG_FAMILY_ID,
                          start + i * PAYLOAD, len(chunk), i, nblocks, family)
        block = hdr + chunk + b"\x00" * (476 - len(chunk)) + struct.pack("<I", UF2_MAGIC_END)
        assert len(block) == 512
        out += block
    return bytes(out)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("input", help="ELF or .bin")
    ap.add_argument("-o", "--output", required=True)
    ap.add_argument("-b", "--base", type=lambda s: int(s, 0), help="load address of a .bin / expected start of an ELF")
    ap.add_argument("-f", "--family", type=lambda s: int(s, 0), default=NRF52840_FAMILY)
    args = ap.parse_args()

    data = open(args.input, "rb").read()
    if data[:4] == b"\x7fELF":
        start, img = flatten(elf_segments(data))
        if args.base is not None and start != args.base:
            sys.exit(f"uf2conv: image starts at 0x{start:X}, expected 0x{args.base:X}")
    else:
        if args.base is None:
            sys.exit("uf2conv: --base is required for a .bin")
        start, img = args.base, data
    end = start + len(img)
    if start < APP_MIN or end > APP_MAX:
        sys.exit(f"uf2conv: 0x{start:X}..0x{end:X} is outside the application area 0x{APP_MIN:X}..0x{APP_MAX:X}")
    uf2 = to_uf2(start, img, args.family)
    open(args.output, "wb").write(uf2)
    print(f"uf2conv: {args.output}: 0x{start:X}..0x{end:X} ({len(img)} B, {len(uf2) // 512} blocks, family 0x{args.family:08X})")


if __name__ == "__main__":
    main()
