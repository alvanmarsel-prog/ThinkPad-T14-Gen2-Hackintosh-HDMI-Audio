#!/bin/bash
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
LAB="$(cd "$DIR/../.." && pwd)"
SDK="${SDKROOT:-/Library/Developer/CommandLineTools/SDKs/MacOSX15.5.sdk}"
K="$SDK/System/Library/Frameworks/Kernel.framework/Headers"
OUT="$LAB/build/kexts/XeGfxHdmiAudio"
NAME=XeGfxHdmiAudio
BID=org.xegfx.XeGfxHdmiAudio
VER=1.0.0

rm -rf "$OUT/$NAME.kext" "$OUT/info.c" "$OUT/info.o" "$OUT/audio.o"
mkdir -p "$OUT/$NAME.kext/Contents/MacOS"

cat > "$OUT/info.c" <<EOC
#include <mach/mach_types.h>
#include <mach/kmod.h>
kern_return_t _start(kmod_info_t *ki, void *data) { (void)ki; (void)data; return KERN_SUCCESS; }
kern_return_t _stop(kmod_info_t *ki, void *data)  { (void)ki; (void)data; return KERN_SUCCESS; }
__attribute__((visibility("default"))) KMOD_EXPLICIT_DECL($BID, "$VER", _start, _stop)
__private_extern__ kmod_start_func_t *_realmain = 0;
__private_extern__ kmod_stop_func_t *_antimain = 0;
__private_extern__ int _kext_apple_cc = __APPLE_CC__;
EOC

COMMON=(-arch x86_64 -mmacosx-version-min=15.0 -fapple-kext -mkernel -nostdinc -isysroot "$SDK" -I"$K"
        -DKERNEL -DKERNEL_PRIVATE -DDRIVER_PRIVATE -DAPPLE -DNeXT
        -fno-builtin -fno-common -fno-stack-protector -O2 -g0)

xcrun clang "${COMMON[@]}" -c "$OUT/info.c" -o "$OUT/info.o"
xcrun clang++ "${COMMON[@]}" -std=c++17 -fno-rtti -fno-exceptions -fno-register-global-dtors-with-atexit \
  -Wall -Wextra -Werror -Wno-deprecated-declarations -Wno-inconsistent-missing-override -Wno-overloaded-virtual \
  -c "$DIR/XeGfxHdmiAudio.cpp" -o "$OUT/audio.o"
xcrun clang++ -arch x86_64 -mmacosx-version-min=15.0 -fapple-kext -nostdlib -Xlinker -kext -lkmodc++ -lkmod -lcc_kext \
  "$OUT/info.o" "$OUT/audio.o" -o "$OUT/$NAME.kext/Contents/MacOS/$NAME"

cp "$DIR/Info.plist" "$OUT/$NAME.kext/Contents/Info.plist"
plutil -lint "$OUT/$NAME.kext/Contents/Info.plist" >/dev/null
codesign -s - -f "$OUT/$NAME.kext" >/dev/null 2>&1 || true

echo "Built: $OUT/$NAME.kext ($(stat -f %z "$OUT/$NAME.kext/Contents/MacOS/$NAME") B)"
echo "Undefined symbols:"
nm -u "$OUT/$NAME.kext/Contents/MacOS/$NAME" | sort -u
