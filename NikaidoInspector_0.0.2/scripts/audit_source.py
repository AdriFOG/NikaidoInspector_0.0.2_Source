#!/usr/bin/env python3
"""Auditoría simple para impedir red/cargadores de jailbreak en la versión 0.0.2."""

from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCE = (ROOT / "Tweak.m").read_text(encoding="utf-8")
MAKEFILE = (ROOT / "Makefile").read_text(encoding="utf-8")

forbidden = [
    "NSURLSession",
    "NSURLConnection",
    "CFStreamCreatePairWithSocket",
    "socket(",
    "CydiaSubstrate",
    "MobileSubstrate",
    "MSHook",
    "ElleKit",
]

failures = [token for token in forbidden if token in SOURCE]
if failures:
    raise SystemExit(f"APIs prohibidas encontradas: {', '.join(failures)}")

if "NikaidoInspector_USE_SUBSTRATE = 0" not in MAKEFILE:
    raise SystemExit("Falta desactivar Substrate en Makefile")

if '"com.google.ios.youtube"' not in (ROOT / "NikaidoInspector.plist").read_text(encoding="utf-8"):
    raise SystemExit("El filtro no apunta a YouTube")

print("[OK] Sin APIs de red ni cargadores de jailbreak en el código fuente")
