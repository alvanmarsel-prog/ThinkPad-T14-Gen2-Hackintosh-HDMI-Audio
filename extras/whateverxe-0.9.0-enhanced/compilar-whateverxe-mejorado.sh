#!/bin/zsh
# Compila WhateverXe 0.9.0 MEJORADO para ThinkPad T14 Gen 2 (Tiger Lake 8086:9A49)
# Incluye:
#   1) 01-tgl-typec-hbr3.patch: 4K @ 120 Hz sobre USB-C (DP Alt Mode HBR3)
#   2) 02-tgl-gpurec-rcs-ccs-recovery.patch: Recuperación de cuelgues GPU RCS<->CCS
#      + restauración de RCU_MODE (0x14800) tras reset + fix de stale target BCS.
#      (Kill-switch al arrancar si lo necesitaras: -wex-no-gpurec)
#
# Requisitos en macOS: Command Line Tools (xcode-select --install), Python 3.9+, git, curl.

set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="${1:-${HOME}/WhateverXe-0.9.0-Enhanced-Build}"
mkdir -p "$WORK"
cd "$WORK"

echo "=== [1/5] Clonando WhateverXe 0.9.0 ==="
if [[ ! -d WhateverXe ]]; then
    git clone --branch 0.9.0 --depth 1 https://github.com/b00t0x/WhateverXe.git WhateverXe
fi
cd WhateverXe
git checkout -- .

echo "=== [2/5] Descargando MacKernelSDK y Lilu 1.7.2 (headers de desarrollo) ==="
if [[ ! -d MacKernelSDK ]]; then
    git clone --depth 1 https://github.com/acidanthera/MacKernelSDK.git MacKernelSDK
fi
if [[ ! -d Lilu.kext ]]; then
    curl -fL "https://github.com/acidanthera/Lilu/releases/download/1.7.2/Lilu-1.7.2-DEBUG.zip" -o /tmp/Lilu-1.7.2-DEBUG.zip
    unzip -q -o /tmp/Lilu-1.7.2-DEBUG.zip "Lilu.kext/*" -d .
    rm -f /tmp/Lilu-1.7.2-DEBUG.zip
fi

echo "=== [3/5] Aplicando parches HBR3 + GPU Recovery (RCS<->CCS / RCU_MODE) ==="
git apply "${HERE}/01-tgl-typec-hbr3.patch"
git apply "${HERE}/02-tgl-gpurec-rcs-ccs-recovery.patch"

echo "=== [4/5] Ejecutando pruebas unitarias de WhateverXe ==="
python3 tools/test.py

echo "=== [5/5] Compilando WhateverXe.kext (RELEASE) ==="
python3 tools/build.py --release

OUT_KEXT="$(find build -maxdepth 3 -name 'WhateverXe.kext' -type d | head -n 1)"
if [[ -z "${OUT_KEXT:-}" ]]; then
    echo "ERROR: No se encontró el WhateverXe.kext compilado en build/."
    exit 1
fi

echo ""
echo "=================================================================="
echo "  COMPILACIÓN COMPLETADA CON ÉXITO"
echo "=================================================================="
echo "  Kext generado: ${WORK}/WhateverXe/${OUT_KEXT}"
echo ""
echo "  Cómo instalarlo de forma segura:"
echo "    1. Haz copia de seguridad de tu EFI actual (ej. en un USB)."
echo "    2. Sustituye EFI/OC/Kexts/WhateverXe.kext por el recién compilado."
echo "    3. Reinicia y comprueba en Terminal:"
echo "       ioreg -l -w0 | grep -E 'TGLGpuRecReady|TGLGpuRecExReady'"
echo "       (Ambos deben mostrar = Yes)"
echo "    4. Si alguna vez quisieras desactivar el parche de recuperación:"
echo "       añade -wex-no-gpurec a boot-args."
