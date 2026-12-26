#!/bin/zsh
# ==============================================================================
#  TERMINAR-CONFIGURACION.command — ThinkPad T14 Gen 2 Intel (macOS Sequoia 15.8.5)
#  Ejecuta en un solo paso todo lo pendiente de Fase 2:
#    1) Verifica/instala Xcode Command Line Tools
#    2) Aplica fix NVRAM de Bluetooth en vivo (Intel AX201)
#    3) Instala HiDPI autodetectado para el panel 1080p (0x6af:0x408d)
#    4) Configura pmset (S3 Sleep + auto-hibernación 1h en batería)
#    5) Compila e instala t14fan (ventilador silencioso) y t14kbl (teclado auto)
#    6) Compila WhateverXe 0.9.0 mejorado (GPU Hang Recovery + 4K@120Hz USB-C)
#    7) Copia EFI final (OpenCore 1.0.8 RELEASE sin -v) al SSD interno (disk0s1)
#       preservando 100% Windows 11 (EFI/Microsoft)
# ==============================================================================

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
POST_DIR="${ROOT_DIR}/post-install"
EXTRAS_DIR="${ROOT_DIR}/extras"
SRC_EFI="${ROOT_DIR}/EFI"

C_CYAN='\033[1;36m'
C_GREEN='\033[1;32m'
C_YELLOW='\033[1;33m'
C_RED='\033[1;31m'
C_RESET='\033[0m'

info()  { printf "${C_CYAN}[INFO]${C_RESET} %s\n" "$1"; }
ok()    { printf "${C_GREEN}[ OK ]${C_RESET} %s\n" "$1"; }
warn()  { printf "${C_YELLOW}[AVISO]${C_RESET} %s\n" "$1"; }
err()   { printf "${C_RED}[ERROR]${C_RESET} %s\n" "$1"; }

echo "=================================================================="
echo "  ThinkPad T14 Gen 2 Intel — Configuración Final Automática"
echo "=================================================================="
echo ""

# Pedir sudo una sola vez y mantener la sesión activa
info "Introduce tu contraseña de macOS una sola vez para ejecutar todos los pasos:"
sudo -v
( while true; do sudo -n true; sleep 50; kill -0 "$$" 2>/dev/null || exit; done ) &
SUDO_KEEPALIVE_PID=$!
trap 'kill "$SUDO_KEEPALIVE_PID" 2>/dev/null || true' EXIT

# ------------------------------------------------------------------------------
# 1. Xcode Command Line Tools
# ------------------------------------------------------------------------------
echo ""
info "[1/7] Comprobando Xcode Command Line Tools..."
if xcode-select -p >/dev/null 2>&1 && command -v clang >/dev/null 2>&1 && command -v git >/dev/null 2>&1; then
    ok "Command Line Tools ya instaladas ($(xcode-select -p))."
else
    warn "Se necesitan las Command Line Tools para compilar t14fan, t14kbl y WhateverXe mejorado."
    xcode-select --install 2>/dev/null || true
    echo ""
    echo ">>> Haz clic en 'Instalar' en la ventana de macOS que apareció."
    echo ">>> Cuando termine la instalación, pulsa ENTER aquí para continuar..."
    read -r _
    if ! command -v clang >/dev/null 2>&1; then
        err "clang todavía no está disponible. Espera a que termine Command Line Tools y vuelve a ejecutar este script."
        exit 1
    fi
    ok "Command Line Tools listas."
fi

# ------------------------------------------------------------------------------
# 2. Fix Bluetooth NVRAM en vivo
# ------------------------------------------------------------------------------
echo ""
info "[2/7] Aplicando variables NVRAM de Bluetooth (Intel AX201)..."
sudo nvram bluetoothExternalDongleFailed=%00
sudo nvram bluetoothInternalControllerInfo=%00%00%00%00%00%00%00%00%00%00%00%00%00%00
sudo pkill bluetoothd 2>/dev/null || true
sleep 2
ok "Variables NVRAM de Bluetooth aplicadas (ya también guardadas en config.plist)."

# ------------------------------------------------------------------------------
# 3. HiDPI autodetectado para el panel interno 1080p
# ------------------------------------------------------------------------------
echo ""
info "[3/7] Instalando perfil HiDPI para el panel interno 1080p..."
vid_dec=$(ioreg -lw0 -r -c AppleBacklightDisplay | awk '/"DisplayVendorID"/{print $NF; exit}')
pid_dec=$(ioreg -lw0 -r -c AppleBacklightDisplay | awk '/"DisplayProductID"/{print $NF; exit}')
if [[ -z "${vid_dec:-}" || -z "${pid_dec:-}" ]]; then
    vid_dec=1711
    pid_dec=16525
fi
vid_hex=$(printf '%x' "$vid_dec")
pid_hex=$(printf '%x' "$pid_dec")
out_dir="/Library/Displays/Contents/Resources/Overrides/DisplayVendorID-${vid_hex}"
out_file="${out_dir}/DisplayProductID-${pid_hex}"

sudo mkdir -p "$out_dir"
sudo tee "$out_file" >/dev/null <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>DisplayProductID</key>
	<integer>${pid_dec}</integer>
	<key>DisplayProductName</key>
	<string>ThinkPad T14 Gen 2 LCD (HiDPI)</string>
	<key>DisplayVendorID</key>
	<integer>${vid_dec}</integer>
	<key>scale-resolutions</key>
	<array>
		<data>AAAKAAAABaAAAAABACAAAA==</data>
		<data>AAAFAAAAAtA=</data>
		<data>AAAKrAAABgAAAAABACAAAA==</data>
		<data>AAAFVgAAAwA=</data>
		<data>AAALQAAABlQAAAABACAAAA==</data>
		<data>AAAFoAAAAyo=</data>
		<data>AAAMAAAABsAAAAABACAAAA==</data>
		<data>AAAGAAAAA2A=</data>
		<data>AAAMgAAABwgAAAABACAAAA==</data>
		<data>AAAGQAAAA4Q=</data>
		<data>AAANIAAAB2IAAAABACAAAA==</data>
		<data>AAAGkAAAA7E=</data>
	</array>
</dict>
</plist>
EOF
ok "HiDPI instalado para panel 0x${vid_hex}:0x${pid_hex} -> ${out_file}"

# ------------------------------------------------------------------------------
# 4. Gestión de energía pmset
# ------------------------------------------------------------------------------
echo ""
info "[4/7] Configurando pmset (S3 Sleep + auto-hibernación tras 1h en batería)..."
sudo pmset -a hibernatemode 3 standby 1 standbydelaylow 3600 standbydelayhigh 3600
sudo pmset -b powernap 0 tcpkeepalive 0
sudo pmset -c powernap 0
ok "pmset configurado."

# ------------------------------------------------------------------------------
# 5. Compilar e instalar t14fan y t14kbl
# ------------------------------------------------------------------------------
echo ""
info "[5/7] Compilando e instalando t14fan (ventilador) y t14kbl (teclado)..."

clang -O2 -Wall -o /tmp/t14fan "${POST_DIR}/t14fan/t14fan.c" -framework IOKit -framework CoreFoundation
sudo mkdir -p /usr/local/bin /usr/local/etc
sudo install -m 755 /tmp/t14fan /usr/local/bin/t14fan
sudo install -m 644 "${POST_DIR}/t14fan/t14fan.conf" /usr/local/etc/t14fan.conf
sudo cp "${POST_DIR}/t14fan/local.t14fan.plist" /Library/LaunchDaemons/
sudo chown root:wheel /Library/LaunchDaemons/local.t14fan.plist
sudo chmod 644 /Library/LaunchDaemons/local.t14fan.plist
sudo launchctl bootout system/local.t14fan 2>/dev/null || true
sudo launchctl bootstrap system /Library/LaunchDaemons/local.t14fan.plist
rm -f /tmp/t14fan
ok "t14fan instalado y activo."

clang -O2 -Wall -o /tmp/t14kbl "${POST_DIR}/t14kbl/t14kbl.c" -framework IOKit -framework CoreFoundation
sudo install -m 755 /tmp/t14kbl /usr/local/bin/t14kbl
sudo cp "${POST_DIR}/t14kbl/local.t14kbl.plist" /Library/LaunchDaemons/
sudo chown root:wheel /Library/LaunchDaemons/local.t14kbl.plist
sudo chmod 644 /Library/LaunchDaemons/local.t14kbl.plist
sudo launchctl bootout system/local.t14kbl 2>/dev/null || true
sudo launchctl bootstrap system /Library/LaunchDaemons/local.t14kbl.plist
rm -f /tmp/t14kbl
ok "t14kbl instalado y activo."

# ------------------------------------------------------------------------------
# 6. Compilar WhateverXe 0.9.0 mejorado (GPU Hang Recovery + 4K@120Hz)
# ------------------------------------------------------------------------------
echo ""
info "[6/7] Compilando WhateverXe 0.9.0 mejorado (GPU Hang Recovery + 4K@120Hz USB-C)..."
BUILD_SCRIPT="${EXTRAS_DIR}/whateverxe-0.9.0-enhanced/compilar-whateverxe-mejorado.sh"
BUILD_DIR="${HOME}/WhateverXe-0.9.0-Enhanced-Build"

if zsh "$BUILD_SCRIPT" "$BUILD_DIR"; then
    OUT_KEXT="$(find "${BUILD_DIR}/WhateverXe/build" -maxdepth 3 -name 'WhateverXe.kext' -type d | head -n 1)"
    if [[ -n "${OUT_KEXT:-}" && -d "$OUT_KEXT" ]]; then
        if [[ ! -d "${EXTRAS_DIR}/WhateverXe-0.9.0-stock.kext.bak" ]]; then
            cp -R "${SRC_EFI}/OC/Kexts/WhateverXe.kext" "${EXTRAS_DIR}/WhateverXe-0.9.0-stock.kext.bak"
        fi
        rm -rf "${SRC_EFI}/OC/Kexts/WhateverXe.kext"
        cp -R "$OUT_KEXT" "${SRC_EFI}/OC/Kexts/WhateverXe.kext"
        ok "WhateverXe 0.9.0 mejorado instalado en ${SRC_EFI}/OC/Kexts/ (respaldo stock en extras/)."
    else
        warn "No se encontró el .kext compilado; se mantiene WhateverXe 0.9.0 stock."
    fi
else
    warn "La compilación de WhateverXe mejorado falló; se mantiene WhateverXe 0.9.0 stock."
fi

# ------------------------------------------------------------------------------
# 7. Copiar EFI final (OpenCore 1.0.8 RELEASE sin -v) al SSD interno (disk0s1)
# ------------------------------------------------------------------------------
echo ""
info "[7/7] Instalando EFI final (OpenCore 1.0.8 RELEASE) en el SSD interno (/dev/disk0s1)..."

# Verificar que disk0s1 es realmente la partición EFI interna
EFI_DEV="disk0s1"
if ! diskutil info "/dev/${EFI_DEV}" | grep -q "EFI"; then
    err "/dev/${EFI_DEV} no parece ser una partición EFI. Operación cancelada por seguridad."
    exit 1
fi

sudo diskutil mount "/dev/${EFI_DEV}" >/dev/null
EFI_MNT="$(diskutil info "/dev/${EFI_DEV}" | awk -F': *' '/Mount Point/{print $2}')"
if [[ -z "${EFI_MNT:-}" || ! -d "$EFI_MNT" ]]; then
    err "No se pudo montar /dev/${EFI_DEV}."
    exit 1
fi
info "Partición EFI interna montada en: ${EFI_MNT}"

# Respaldar OC previo si existiera (sin tocar EFI/Microsoft)
sudo mkdir -p "${EFI_MNT}/EFI/BOOT"
if [[ -d "${EFI_MNT}/EFI/OC" ]]; then
    TS="$(date +%Y%m%d-%H%M%S)"
    warn "Respaldando OC previo en ${EFI_MNT}/EFI/OC.backup-${TS}..."
    sudo mv "${EFI_MNT}/EFI/OC" "${EFI_MNT}/EFI/OC.backup-${TS}"
fi
if [[ -f "${EFI_MNT}/EFI/BOOT/BOOTx64.efi" && ! -f "${EFI_MNT}/EFI/BOOT/BOOTx64.orig.efi" ]]; then
    sudo cp -f "${EFI_MNT}/EFI/BOOT/BOOTx64.efi" "${EFI_MNT}/EFI/BOOT/BOOTx64.orig.efi"
fi

# Copiar OC y BOOTx64.efi (sin archivos .bak extra)
sudo cp -R "${SRC_EFI}/OC" "${EFI_MNT}/EFI/OC"
sudo rm -f "${EFI_MNT}/EFI/OC/config-original-pre-pc711.plist" "${EFI_MNT}/EFI/OC/config-install.plist" "${EFI_MNT}/EFI/OC/config-max-battery.plist"
sudo cp -f "${SRC_EFI}/BOOT/BOOTx64.efi" "${EFI_MNT}/EFI/BOOT/BOOTx64.efi"
sync

echo ""
info "Contenido final de ${EFI_MNT}/EFI (verifica que Microsoft sigue intacto):"
ls -la "${EFI_MNT}/EFI"
df -h "${EFI_MNT}"

sudo diskutil unmount "/dev/${EFI_DEV}" >/dev/null || true
ok "EFI instalado en /dev/${EFI_DEV} y desmontado limpiamente."

# ------------------------------------------------------------------------------
# Diagnóstico final
# ------------------------------------------------------------------------------
echo ""
echo "=================================================================="
ok "CONFIGURACIÓN FINAL COMPLETADA"
echo "=================================================================="
echo "--- Ventilador (t14fan) ---"
/usr/local/bin/t14fan status || true
echo "--- Teclado (t14kbl) ---"
/usr/local/bin/t14kbl status || true
echo "--- Bluetooth ---"
system_profiler SPBluetoothDataType | grep -E "Address:|State:|Chipset:|Firmware" || true
echo ""
echo "SIGUIENTE PASO:"
echo "  1. Desconecta el USB MACINSTALL (guárdalo como rescate)."
echo "  2. Apaga y enciende el ThinkPad: arrancará directo desde el SSD interno"
echo "     con OpenCore 1.0.8 RELEASE (sin texto verbose) y menú para macOS / Windows 11."
echo "  3. Al entrar en macOS:"
echo "     - Ajustes del Sistema -> Pantallas -> elige 1536x864 (125% HiDPI) o 1600x900."
echo "     - Verifica Bluetooth, lector microSD Realtek y parche GPU:"
echo "       ioreg -l -w0 | grep -E 'TGLGpuRecReady|TGLGpuRecExReady'"
echo "=================================================================="
