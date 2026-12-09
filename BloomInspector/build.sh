#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p dist
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
xcrun --sdk iphoneos clang -arch arm64 -isysroot "$SDK" -miphoneos-version-min=15.0 -fobjc-arc -fblocks -O2 -dynamiclib -framework Foundation -framework UIKit -Wl,-install_name,@rpath/BloomInspector.dylib -o dist/BloomInspector.dylib BloomInspector.m BIBinaryInspector.m
xcrun lipo -info dist/BloomInspector.dylib
xcrun otool -L dist/BloomInspector.dylib
