#!/usr/bin/env python3
"""Verifica el ejecutable y el Info.plist objetivo antes de probar el inspector."""

from __future__ import annotations

import argparse
import plistlib
import struct
from pathlib import Path

MH_MAGIC_64 = 0xFEEDFACF
MH_CIGAM_64 = 0xCFFAEDFE


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("executable", type=Path)
    parser.add_argument("plist", type=Path)
    args = parser.parse_args()

    with args.plist.open("rb") as handle:
        info = plistlib.load(handle)

    with args.executable.open("rb") as handle:
        magic_data = handle.read(4)

    if len(magic_data) != 4:
        raise SystemExit("Ejecutable vacío o truncado")

    magic_le = struct.unpack("<I", magic_data)[0]
    magic_be = struct.unpack(">I", magic_data)[0]
    if magic_le not in (MH_MAGIC_64, MH_CIGAM_64) and magic_be not in (MH_MAGIC_64, MH_CIGAM_64):
        raise SystemExit("El archivo no parece un Mach-O de 64 bits")

    expected = {
        "CFBundleIdentifier": "com.google.ios.youtube",
        "CFBundleExecutable": "YouTube",
        "CFBundleShortVersionString": "21.29.3",
    }

    failed = False
    for key, expected_value in expected.items():
        actual = info.get(key)
        status = "OK" if actual == expected_value else "ERROR"
        print(f"[{status}] {key}: {actual!r}")
        failed |= actual != expected_value

    print(f"[OK] Mach-O detectado: {args.executable} ({args.executable.stat().st_size:,} bytes)")
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
