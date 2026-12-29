#!/bin/sh
# Build the phase-6 Metal 3 synthetic test suite and device probe into build/phase6-tests/.
# Usage: tools/phase6/build.sh
set -eu
cd "$(dirname "$0")/../.."
CC=${CC:-clang}
OUT=build/phase6-tests
CFLAGS="-O2 -fobjc-arc -Wall -Wextra -Wno-unused-parameter -Wno-unused-function -Wno-deprecated-declarations -Itools/phase6"
METAL_FW="-framework Foundation -framework Metal -framework IOSurface -framework CoreVideo"
mkdir -p "$OUT"

$CC $CFLAGS $METAL_FW tools/phase6/probe.m -o "$OUT/probe"
$CC $CFLAGS $METAL_FW -framework MetalFX -framework QuartzCore \
    tools/phase6/harness.m \
    tools/phase6/tests_compute.m \
    tools/phase6/tests_compute2.m \
    tools/phase6/tests_render.m \
    tools/phase6/tests_render2.m \
    tools/phase6/tests_blit.m \
    tools/phase6/tests_metal3.m \
    tools/phase6/tests_realworld.m \
    -o "$OUT/metaltests"

echo "built $OUT/probe and $OUT/metaltests"
"$OUT/metaltests" --list | tail -1
