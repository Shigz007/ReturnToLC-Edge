#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p out
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
xcrun --sdk iphoneos clang -arch arm64 -isysroot "$SDK" -miphoneos-version-min=15.0 \
  -fobjc-arc -fblocks -O2 -Wall -Wextra -Wno-unused-parameter -dynamiclib \
  -framework UIKit -framework Foundation -framework QuartzCore -framework CoreGraphics \
  -Wl,-install_name,@rpath/ReturnToLC.dylib Tweak.m -o out/ReturnToLC.dylib
codesign --force --sign - --timestamp=none out/ReturnToLC.dylib
file out/ReturnToLC.dylib
xcrun otool -hv out/ReturnToLC.dylib
