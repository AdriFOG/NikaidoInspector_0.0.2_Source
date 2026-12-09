# BloomInspector 0.1.0-alpha.3 — Twoyi diagnostic

Only activates inside app.twoyi. Remove Alpha 2 before installing Alpha 3; do not load both. Assign the dylib to Twoyi's exclusive tweak folder. Back up your guest data before testing.

Open the guest, tap BI and activate if needed. The prior consent marker may activate the diagnostic before the UI appears if the runtime has already established the guest identity and home. Restart the guest after granting consent. Tap BI → Escanear archivos de Android after Android finishes loading; then export BloomInspector-alpha3.jsonl.

New: filtered guest-image stack offsets, NSDate date and interval observations, relevant NSUserDefaults read/write categories (no values), loaded guest image inventory, and bounded metadata-only inventory of large files in Documents and Library/Application Support and Caches. Does not read disk image contents or modify files. The log itself is capped at 2 MiB. Review paths and hosts before sharing.

Limits: Objective-C API hooks only; native C/C++ time calls are not hooked. Native guest dylibs may appear in stack offsets and image inventory. Early startup coverage depends on loader timing. No expiration bypass, deletion prevention, or backup/restore implementation. Do not rely on this diagnostic to protect data.

Build: bash BloomInspector/build.sh on macOS with Xcode. Output: BloomInspector/dist/BloomInspector.dylib.
