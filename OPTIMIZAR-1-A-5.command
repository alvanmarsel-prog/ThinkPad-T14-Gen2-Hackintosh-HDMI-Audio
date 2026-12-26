#!/bin/zsh
# ==============================================================================
#  OPTIMIZAR-1-A-5.command — ThinkPad T14 Gen 2 Intel (macOS Sequoia 15.8.5)
#  Aplica las optimizaciones pendientes (Puntos 1 a 4; Punto 5 ya limpiado):
#    1) S3 Sleep puro (hibernatemode 0, standby 0, autopoweroff 0) + limpia sleepimage
#    2) Bloquea descargas/instalaciones automáticas de macOS (protección anti-Tahoe)
#    3) Instala WhateverXe 0.9.0 mejorado (GPU Hang Recovery + 4K@120Hz) en SSD (disk0s1)
#    4) Habilita DisplayResolutionEnabled para desbloquear modos HiDPI 2x reales
# ==============================================================================

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
WEX_SRC="${ROOT_DIR}/EFI/OC/Kexts/WhateverXe.kext"

C_CYAN='\033[1;36m'
C_GREEN='\033[1;32m'
C_RED='\033[1;31m'
C_RESET='\033[0m'

info() { printf "${C_CYAN}[INFO]${C_RESET} %s\n" "$1"; }
ok()   { printf "${C_GREEN}[ OK ]${C_RESET} %s\n" "$1"; }
err()  { printf "${C_RED}[ERROR]${C_RESET} %s\n" "$1"; }

echo "=================================================================="
echo "  ThinkPad T14 Gen 2 Intel — Optimizaciones (Puntos 1 a 4)"
echo "=================================================================="
echo ""
info "Introduce tu contraseña de macOS una sola vez:"
sudo -v

# ------------------------------------------------------------------------------
# Punto 1: S3 Sleep puro + limpiar sleepimage
# ------------------------------------------------------------------------------
echo ""
info "[1/4] Configurando S3 Sleep puro y eliminando /var/vm/sleepimage..."
sudo pmset -a hibernatemode 0 standby 0 autopoweroff 0
sudo pmset -b powernap 0 tcpkeepalive 0
sudo pmset -c powernap 0
sudo rm -f /var/vm/sleepimage
ok "S3 Sleep puro configurado (hibernatemode=0, standby=0, autopoweroff=0)."

# ------------------------------------------------------------------------------
# Punto 2: Bloquear actualizaciones automáticas de macOS (protección anti-Tahoe)
# ------------------------------------------------------------------------------
echo ""
info "[2/4] Desactivando descargas/instalaciones automáticas de macOS..."
sudo defaults write /Library/Preferences/com.apple.SoftwareUpdate AutomaticDownload -bool false
sudo defaults write /Library/Preferences/com.apple.SoftwareUpdate AutomaticallyInstallMacOSUpdates -bool false
sudo defaults write /Library/Preferences/com.apple.SoftwareUpdate ConfigDataInstall -bool true
sudo defaults write /Library/Preferences/com.apple.SoftwareUpdate CriticalUpdateInstall -bool true
ok "Actualizaciones automáticas de macOS desactivadas (XProtect/datos de seguridad activos)."

# ------------------------------------------------------------------------------
# Punto 3: Instalar WhateverXe 0.9.0 mejorado en el SSD interno (/dev/disk0s1)
# ------------------------------------------------------------------------------
echo ""
info "[3/4] Copiando WhateverXe 0.9.0 mejorado al SSD interno (/dev/disk0s1)..."
if [[ ! -d "$WEX_SRC" ]]; then
    err "No se encontró ${WEX_SRC}."
    exit 1
fi
SRC_HASH="$(shasum -a 256 "${WEX_SRC}/Contents/MacOS/WhateverXe" | awk '{print $1}')"

sudo diskutil mount /dev/disk0s1 >/dev/null
EFI_MNT="$(diskutil info /dev/disk0s1 | awk -F': *' '/Mount Point/{print $2}')"
if [[ -z "${EFI_MNT:-}" || ! -d "${EFI_MNT}/EFI/OC/Kexts" ]]; then
    err "No se encontró ${EFI_MNT:-}/EFI/OC/Kexts en /dev/disk0s1."
    exit 1
fi

sudo rm -rf "${EFI_MNT}/EFI/OC/Kexts/WhateverXe.kext"
sudo cp -R "$WEX_SRC" "${EFI_MNT}/EFI/OC/Kexts/WhateverXe.kext"
sync
DST_HASH="$(shasum -a 256 "${EFI_MNT}/EFI/OC/Kexts/WhateverXe.kext/Contents/MacOS/WhateverXe" | awk '{print $1}')"
sudo diskutil unmount /dev/disk0s1 >/dev/null || true

if [[ "$SRC_HASH" != "$DST_HASH" ]]; then
    err "El checksum no coincide (${SRC_HASH} != ${DST_HASH})."
    exit 1
fi
ok "WhateverXe 0.9.0 mejorado instalado y verificado en /dev/disk0s1 (SHA-256: ${DST_HASH:0:12}...)."

# ------------------------------------------------------------------------------
# Punto 4: Habilitar modos HiDPI 2x reales en WindowServer
# ------------------------------------------------------------------------------
echo ""
info "[4/4] Habilitando DisplayResolutionEnabled para modos HiDPI 2x..."
sudo defaults write /Library/Preferences/com.apple.windowserver DisplayResolutionEnabled -bool true
ok "DisplayResolutionEnabled = true aplicado (el perfil 0x6af:0x408d ya está instalado)."

echo ""
echo "=================================================================="
ok "TODAS LAS OPTIMIZACIONES APLICADAS"
echo "=================================================================="
echo "--- pmset actual ---"
pmset -g custom | grep -E "hibernatemode|standby|autopoweroff|powernap|tcpkeepalive"
echo "--- SoftwareUpdate ---"
defaults read /Library/Preferences/com.apple.SoftwareUpdate | grep -E "AutomaticDownload|AutomaticallyInstallMacOSUpdates|ConfigDataInstall|CriticalUpdateInstall"
echo ""
echo "SIGUIENTE PASO:"
echo "  1. Reinicia macOS para cargar WhateverXe 0.9.0 mejorado y los modos HiDPI 2x."
echo "  2. Al volver, ve a Ajustes del Sistema -> Pantallas -> elige 1536x864 (HiDPI) o 1600x900."
echo "  3. (Opcional) Comprueba el parche GPU en Terminal:"
echo "     ioreg -l -w0 | grep -E 'TGLGpuRecReady|TGLGpuRecExReady'"
echo "=================================================================="
