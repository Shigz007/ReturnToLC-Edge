#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p out
sdk="$(xcrun --sdk iphoneos --show-sdk-path)"
sdk_version="$(xcrun --sdk iphoneos --show-sdk-version)"
if (( ${sdk_version%%.*} < 26 )); then
    echo "ReturnToLC requires an iPhoneOS SDK version of at least 26." >&2
    exit 1
fi
xcrun --sdk macosx clang -std=c11 -Wall -Wextra -Werror tests/gesture.c -o out/test-gesture
out/test-gesture
xcrun --sdk macosx clang -fobjc-arc -fblocks -Wall -Wextra -Werror tests/shared-profile.m -framework Foundation -o out/test-shared-profile
out/test-shared-profile
optimization="${RTLC_SIZE_OPT:--Oz}"
case "$optimization" in -Os|-Oz) ;; *) echo "Unsupported optimization flag" >&2; exit 1;; esac
lite="${RTLC_LITE:-0}"
case "$lite" in 0|1) ;; *) echo "Unsupported RTLC_LITE value" >&2; exit 1;; esac
compiler_flags=("$optimization" -fmerge-all-constants)
if [[ "$optimization" == -Oz ]]; then
    compiler_flags+=(-mllvm -enable-machine-outliner=always -mllvm -machine-outliner-reruns=2)
fi
linker_flags=(-Wl,-dead_strip,-no_implicit_dylibs,-objc_stubs_small,-install_name,@rpath/ReturnToLC.dylib)
if [[ "${RTLC_NO_DATA_CONST:-1}" == 1 ]]; then
    linker_flags+=(-Wl,-no_data_const)
fi
if [[ "${RTLC_STRIP_META:-1}" == 1 ]]; then
    linker_flags+=(-Wl,-no_function_starts,-no_data_in_code_info)
fi
xcrun --sdk iphoneos clang -arch arm64 -isysroot "$sdk" -miphoneos-version-min=15.0 \
    -fobjc-arc -fblocks "${compiler_flags[@]}" -fvisibility=hidden -Wall -Wextra -Werror -Wno-unused-parameter \
    -DRTLC_LITE="$lite" -DRTLC_WINDOW_FALLBACK="${RTLC_WINDOW_FALLBACK:-1}" -dynamiclib Tweak.m -framework UIKit -framework Foundation -framework CoreGraphics -framework QuartzCore \
    "${linker_flags[@]}" \
    -current_version 0.6.0 -compatibility_version 0.2.0 -o out/ReturnToLC.dylib
if [[ "${RTLC_STRIP_LOCAL:-1}" == 1 ]]; then
    xcrun strip -x out/ReturnToLC.dylib
fi
codesign --force --sign - --timestamp=none out/ReturnToLC.dylib
codesign --verify --strict --verbose=2 out/ReturnToLC.dylib
xcrun lipo out/ReturnToLC.dylib -verify_arch arm64
xcrun otool -hv -L out/ReturnToLC.dylib
xcrun size -m out/ReturnToLC.dylib
wc -c out/ReturnToLC.dylib
( cd out && shasum -a 256 ReturnToLC.dylib > SHA256SUMS.txt )
