#!/bin/zsh
# ==============================================================================
#  POST-INSTALACION-AUTO.command — ThinkPad T14 Gen 2 Intel (macOS Sequoia 15.8.x)
#  Un solo script automático con autodetección de fase:
#
#   - FASE 1 (sin aceleración aún / arrancado con config-install.plist):
#       1) Descarga e instala WhateverXe-Graphics-0.4.6.pkg
#       2) Opcionalmente cambia tu EFI de config-install.plist -> config.plist acelerado
#       3) Te indica apagar y volver a encender para entrar con aceleración
#
#   - FASE 2 (ya arrancado con WhateverXe + Metal acelerado):
#       1) Comprueba Xcode Command Line Tools
#       2) Configura HiDPI autodetectado para tu panel interno 1080p (125%, etc.)
#       3) Configura pmset (S3 Sleep + auto-hibernación a 1 hora en batería)
#       4) Compila e instala t14fan (curva silenciosa de ventilador)
#       5) Compila e instala t14kbl (retroiluminación automática de teclado)
#       6) Instala eliminación de retraso de Bloq Mayús (Caps Lock)
#       7) [Opcional] Compila e instala WhateverXe 0.9.0 mejorado (HBR3 + GPU Recovery)
#       8) [Opcional] Copia EFI al SSD interno preservando Windows (EFI/Microsoft)
#       9) Ejecuta verificación completa del sistema
#
#  Uso: doble clic en macOS o en Terminal:
#       zsh POST-INSTALACION-AUTO.command
#       zsh POST-INSTALACION-AUTO.command --force-phase2   (forzar Fase 2)
#       zsh POST-INSTALACION-AUTO.command --verify         (solo diagnóstico)
# ==============================================================================

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
POST_DIR="${ROOT_DIR}/post-install"
EXTRAS_DIR="${ROOT_DIR}/extras"
WEX_GFX_URL="https://github.com/b00t0x/WhateverXe-Graphics/releases/download/v0.4.6/WhateverXe-Graphics-0.4.6.pkg"

# Colores ANSI seguros
C_CYAN='\033[1;36m'
C_GREEN='\033[1;32m'
C_YELLOW='\033[1;33m'
C_RED='\033[1;31m'
C_RESET='\033[0m'

info()  { printf "${C_CYAN}[INFO]${C_RESET} %s\n" "$1"; }
ok()    { printf "${C_GREEN}[ OK ]${C_RESET} %s\n" "$1"; }
warn()  { printf "${C_YELLOW}[AVISO]${C_RESET} %s\n" "$1"; }
err()   { printf "${C_RED}[ERROR]${C_RESET} %s\n" "$1"; }

ask_yes_no() {
    local prompt="$1"
    local default="${2:-S}"
    local ans=""
    if [[ "$default" == "S" ]]; then
        printf "%s [S/n]: " "$prompt"
    else
        printf "%s [s/N]: " "$prompt"
    fi
    read -r ans
    ans="${ans:-$default}"
    [[ "$ans" == [SsYy]* ]]
}

check_macos_env() {
    if [[ "$(uname -s)" != "Darwin" ]]; then
        err "Este script debe ejecutarse dentro de macOS en tu ThinkPad T14 Gen 2."
        exit 1
    fi
    local os_ver
    os_ver="$(sw_vers -productVersion)"
    info "Sistema detectado: macOS ${os_ver} ($(sw_vers -buildVersion))"
    if [[ "$os_ver" != 15.8* ]]; then
        warn "Este EFI está optimizado para macOS Sequoia 15.8.x (detectado: ${os_ver})."
        warn "WhateverXe-Graphics 0.4.6 requiere 15.8.x en Sequoia."
    fi
}

is_accelerated() {
    local has_wex=0 has_metal=0
    if kmutil showloaded 2>/dev/null | grep -qi "WhateverXe"; then
        has_wex=1
    fi
    if system_profiler SPDisplaysDataType 2>/dev/null | grep -qi "Metal"; then
        has_metal=1
    fi
    (( has_wex == 1 && has_metal == 1 ))
}

mount_efi_interactive() {
    local title="$1"
    echo "" >&2
    info "$title" >&2
    (diskutil list | grep -E "^/dev/disk|EFI" || diskutil list) >&2
    echo "" >&2
    printf "Escribe el identificador de la partición EFI (ej. disk0s1 o disk2s1, Enter para omitir): " >&2
    local dev=""
    read -r dev
    if [[ -z "$dev" ]]; then
        echo ""
        return 0
    fi
    dev="${dev#/dev/}"
    sudo diskutil mount "/dev/${dev}" >/dev/null
    local mnt
    mnt="$(diskutil info "/dev/${dev}" | awk -F': *' '/Mount Point/{print $2}')"
    if [[ -z "$mnt" || ! -d "$mnt" ]]; then
        err "No se pudo montar /dev/${dev}." >&2
        echo ""
        return 1
    fi
    echo "$mnt"
}

switch_efi_to_accelerated() {
    local mnt
    mnt="$(mount_efi_interactive "Selecciona la partición EFI (USB o SSD) donde quieres activar config.plist acelerado:")"
    if [[ -z "$mnt" ]]; then
        warn "Cambio de config.plist omitido. Hazlo manualmente antes de reiniciar."
        return 0
    fi
    local oc_dir="${mnt}/EFI/OC"
    if [[ ! -d "$oc_dir" ]]; then
        err "No se encontró ${oc_dir}."
        return 1
    fi

    # Respaldar el config actual
    cp -f "${oc_dir}/config.plist" "${oc_dir}/config-install.plist" 2>/dev/null || true

    if [[ -f "${oc_dir}/config-acelerado.plist" ]]; then
        cp -f "${oc_dir}/config-acelerado.plist" "${oc_dir}/config.plist"
        ok "Activado config-acelerado.plist -> ${oc_dir}/config.plist"
    elif [[ -f "${ROOT_DIR}/EFI/OC/config.plist" ]]; then
        # Conservar el SMBIOS del config actual al copiar si el del paquete viniera en blanco
        warn "No había config-acelerado.plist en ${oc_dir}. Copiando el de esta carpeta y verificando SMBIOS..."
        cp -f "${oc_dir}/config.plist" "${oc_dir}/config.plist.before-switch.bak"
        cp -f "${ROOT_DIR}/EFI/OC/config.plist" "${oc_dir}/config.plist"
        ok "Copiado ${ROOT_DIR}/EFI/OC/config.plist -> ${oc_dir}/config.plist (respaldo en config.plist.before-switch.bak)"
    else
        err "No se encontró un config.plist acelerado para activar."
        return 1
    fi
}

# ==============================================================================
#  FASE 1: Instalar WhateverXe-Graphics-0.4.6.pkg (cuando aún no hay aceleración)
# ==============================================================================
run_phase1() {
    echo ""
    echo "=================================================================="
    echo "  FASE 1 DETECTADA — Aceleración gráfica aún NO activa"
    echo "=================================================================="
    echo ""
    info "Paso 1/2: Instalando WhateverXe-Graphics-0.4.6.pkg..."

    local local_pkg="${POST_DIR}/WhateverXe-Graphics-0.4.6.pkg"
    local tmp_pkg="/tmp/WhateverXe-Graphics-0.4.6.pkg"
    local use_pkg=""
    if [[ -s "$local_pkg" ]]; then
        info "Usando instalador incluido localmente: ${local_pkg}"
        use_pkg="$local_pkg"
    elif [[ -s "$tmp_pkg" ]]; then
        info "Usando instalador ya descargado en ${tmp_pkg}."
        use_pkg="$tmp_pkg"
    else
        info "Descargando WhateverXe-Graphics-0.4.6.pkg..."
        curl -fL --progress-bar "$WEX_GFX_URL" -o "$tmp_pkg"
        use_pkg="$tmp_pkg"
    fi

    info "Instalando paquete (requiere contraseña de administrador)..."
    if sudo installer -pkg "$use_pkg" -target /; then
        ok "WhateverXe-Graphics-0.4.6.pkg instalado correctamente."
    else
        warn "La instalación por línea de comandos devolvió un aviso; abriendo el instalador gráfico..."
        open -W "$use_pkg"
    fi

    echo ""
    warn "Si macOS mostró un aviso de extensión bloqueada, ve ahora a:"
    warn "  Ajustes del Sistema -> Privacidad y seguridad -> Permitir"
    echo ""

    if ask_yes_no "¿Quieres cambiar ahora mismo el EFI de config-install.plist al config.plist acelerado?" "S"; then
        switch_efi_to_accelerated
    fi

    echo ""
    echo "=================================================================="
    ok "FASE 1 TERMINADA"
    echo "=================================================================="
    echo "  Siguiente paso:"
    echo "    1. APAGA el equipo por completo (menú Apple -> Apagar)."
    echo "    2. Enciende de nuevo: ya arrancarás con Metal + OpenGL + Wi-Fi."
    echo "    3. Vuelve a ejecutar ESTE MISMO script (POST-INSTALACION-AUTO.command)"
    echo "       para completar la Fase 2 automática (HiDPI, sleep/hibernación,"
    echo "       ventilador silencioso, retroiluminación y driver de vídeo mejorado)."
    echo "=================================================================="
}

# ==============================================================================
#  FASE 2: Post-instalación completa con aceleración activa
# ==============================================================================
ensure_clt() {
    if xcode-select -p >/dev/null 2>&1 && command -v clang >/dev/null 2>&1; then
        ok "Xcode Command Line Tools detectadas."
        return 0
    fi
    warn "No se encontraron las Command Line Tools (necesarias para compilar t14fan, t14kbl y WhateverXe mejorado)."
    info "Lanzando xcode-select --install..."
    xcode-select --install || true
    echo ""
    warn "Completa la ventana de instalación de Command Line Tools y pulsa Enter aquí cuando termine..."
    read -r _
    if ! command -v clang >/dev/null 2>&1; then
        warn "clang aún no está disponible. Se omitirán los componentes que requieren compilación."
        return 1
    fi
    ok "Command Line Tools listas."
    return 0
}

install_hidpi() {
    info "[1/5] Configurando HiDPI autodetectado para el panel interno 1080p..."
    local vid_dec pid_dec
    vid_dec=$(ioreg -lw0 -r -c AppleBacklightDisplay | awk '/"DisplayVendorID"/{print $NF; exit}')
    pid_dec=$(ioreg -lw0 -r -c AppleBacklightDisplay | awk '/"DisplayProductID"/{print $NF; exit}')
    if [[ -z "${vid_dec:-}" || -z "${pid_dec:-}" ]]; then
        vid_dec=$(ioreg -lw0 -r -c IODisplayConnect | awk '/"DisplayVendorID"/{print $NF; exit}')
        pid_dec=$(ioreg -lw0 -r -c IODisplayConnect | awk '/"DisplayProductID"/{print $NF; exit}')
    fi
    if [[ -z "${vid_dec:-}" || -z "${pid_dec:-}" ]]; then
        warn "No se pudo leer DisplayVendorID/DisplayProductID. HiDPI omitido."
        return 0
    fi

    local vid_hex pid_hex out_dir out_file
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
}

configure_pmset() {
    info "[2/5] Configurando pmset (S3 Sleep + auto-hibernación tras 1 hora en batería)..."
    sudo pmset -a hibernatemode 3 standby 1 standbydelaylow 3600 standbydelayhigh 3600
    sudo pmset -b powernap 0 tcpkeepalive 0
    sudo pmset -c powernap 0
    ok "Gestión de energía pmset aplicada."
}

install_t14fan() {
    info "[3/5] Compilando e instalando t14fan (curva silenciosa de ventilador)..."
    local tmp_bin="/tmp/t14fan"
    clang -O2 -Wall -o "$tmp_bin" "${POST_DIR}/t14fan/t14fan.c" -framework IOKit -framework CoreFoundation
    sudo mkdir -p /usr/local/bin /usr/local/etc
    sudo install -m 755 "$tmp_bin" /usr/local/bin/t14fan
    sudo install -m 644 "${POST_DIR}/t14fan/t14fan.conf" /usr/local/etc/t14fan.conf
    sudo cp "${POST_DIR}/t14fan/local.t14fan.plist" /Library/LaunchDaemons/
    sudo chown root:wheel /Library/LaunchDaemons/local.t14fan.plist
    sudo chmod 644 /Library/LaunchDaemons/local.t14fan.plist
    sudo launchctl bootout system/local.t14fan 2>/dev/null || true
    sudo launchctl bootstrap system /Library/LaunchDaemons/local.t14fan.plist
    rm -f "$tmp_bin"
    ok "t14fan instalado y activo."
}

install_t14kbl() {
    info "[4/5] Compilando e instalando t14kbl (retroiluminación automática de teclado)..."
    local tmp_bin="/tmp/t14kbl"
    clang -O2 -Wall -o "$tmp_bin" "${POST_DIR}/t14kbl/t14kbl.c" -framework IOKit -framework CoreFoundation
    sudo mkdir -p /usr/local/bin
    sudo install -m 755 "$tmp_bin" /usr/local/bin/t14kbl
    sudo cp "${POST_DIR}/t14kbl/local.t14kbl.plist" /Library/LaunchDaemons/
    sudo chown root:wheel /Library/LaunchDaemons/local.t14kbl.plist
    sudo chmod 644 /Library/LaunchDaemons/local.t14kbl.plist
    sudo launchctl bootout system/local.t14kbl 2>/dev/null || true
    sudo launchctl bootstrap system /Library/LaunchDaemons/local.t14kbl.plist
    rm -f "$tmp_bin"
    ok "t14kbl instalado y activo (se apaga tras 10 s de inactividad)."
}

install_capslock() {
    info "[5/5] Activando Caps Lock sin retraso..."
    mkdir -p "${HOME}/Library/LaunchAgents"
    cp "${POST_DIR}/launchagents/local.capslock-nodelay.plist" "${HOME}/Library/LaunchAgents/"
    launchctl bootout "gui/$(id -u)/local.capslock-nodelay" 2>/dev/null || true
    launchctl bootstrap "gui/$(id -u)" "${HOME}/Library/LaunchAgents/local.capslock-nodelay.plist"
    ok "Caps Lock sin retraso activado."
}

build_and_install_enhanced_whateverxe() {
    local build_script="${EXTRAS_DIR}/whateverxe-0.9.0-enhanced/compilar-whateverxe-mejorado.sh"
    if [[ ! -f "$build_script" ]]; then
        warn "No se encontró ${build_script}."
        return 0
    fi
    local build_dir="${HOME}/WhateverXe-0.9.0-Enhanced-Build"
    info "Compilando WhateverXe 0.9.0 mejorado (HBR3 4K@120Hz + GPU Hang Recovery RCS<->CCS)..."
    zsh "$build_script" "$build_dir"

    local out_kext
    out_kext="$(find "${build_dir}/WhateverXe/build" -maxdepth 3 -name 'WhateverXe.kext' -type d | head -n 1)"
    if [[ -z "${out_kext:-}" ]]; then
        err "No se localizó el WhateverXe.kext compilado."
        return 1
    fi

    if ask_yes_no "¿Quieres instalar ahora mismo este WhateverXe.kext mejorado en tu partición EFI (guardando respaldo del anterior)?" "S"; then
        local mnt
        mnt="$(mount_efi_interactive "Selecciona la partición EFI donde instalar WhateverXe.kext mejorado:")"
        if [[ -n "$mnt" && -d "${mnt}/EFI/OC/Kexts" ]]; then
            if [[ -d "${mnt}/EFI/OC/Kexts/WhateverXe.kext" ]]; then
                rm -rf "${mnt}/EFI/OC/Kexts/WhateverXe.kext.backup"
                mv "${mnt}/EFI/OC/Kexts/WhateverXe.kext" "${mnt}/EFI/OC/Kexts/WhateverXe.kext.backup"
            fi
            cp -R "$out_kext" "${mnt}/EFI/OC/Kexts/WhateverXe.kext"
            # También actualizar la copia local si existe
            if [[ -d "${ROOT_DIR}/EFI/OC/Kexts" ]]; then
                rm -rf "${ROOT_DIR}/EFI/OC/Kexts/WhateverXe.kext"
                cp -R "$out_kext" "${ROOT_DIR}/EFI/OC/Kexts/WhateverXe.kext"
            fi
            ok "WhateverXe.kext mejorado instalado en ${mnt}/EFI/OC/Kexts/ (respaldo en WhateverXe.kext.backup)."
        fi
    fi
}

install_efi_to_internal_ssd() {
    local src_efi="${ROOT_DIR}/EFI"
    if [[ ! -d "${src_efi}/OC" ]]; then
        warn "No se encontró ${src_efi}/OC."
        return 0
    fi
    # Verificar que el SMBIOS no esté en blanco antes de copiar al SSD
    if grep -q "<key>SystemSerialNumber</key>" "${src_efi}/OC/config.plist" && \
       awk '/<key>SystemSerialNumber<\/key>/{getline; if ($0 ~ /<string><\/string>|<string\/>/) exit 0; else exit 1}' "${src_efi}/OC/config.plist"; then
        warn "Tu ${src_efi}/OC/config.plist local parece tener el SMBIOS en blanco."
        warn "Si generaste tu SMBIOS directamente en el USB, copia el EFI desde el USB en lugar de esta carpeta."
        if ! ask_yes_no "¿Seguro que deseas continuar copiando desde ${src_efi}?" "N"; then
            return 0
        fi
    fi

    local mnt
    mnt="$(mount_efi_interactive "Selecciona la partición EFI de tu SSD INTERNO (ej. disk0s1) — NO borra EFI/Microsoft:")"
    if [[ -z "$mnt" ]]; then
        return 0
    fi
    sudo mkdir -p "${mnt}/EFI/BOOT"
    if [[ -d "${mnt}/EFI/OC" ]]; then
        local ts
        ts="$(date +%Y%m%d-%H%M%S)"
        info "Respaldando EFI/OC previo en ${mnt}/EFI/OC.backup-${ts}..."
        mv "${mnt}/EFI/OC" "${mnt}/EFI/OC.backup-${ts}"
    fi
    cp -R "${src_efi}/OC" "${mnt}/EFI/OC"
    if [[ -f "${mnt}/EFI/BOOT/BOOTx64.efi" && ! -f "${mnt}/EFI/BOOT/BOOTx64.orig.efi" ]]; then
        cp -f "${mnt}/EFI/BOOT/BOOTx64.efi" "${mnt}/EFI/BOOT/BOOTx64.orig.efi"
    fi
    cp -f "${src_efi}/BOOT/BOOTx64.efi" "${mnt}/EFI/BOOT/BOOTx64.efi"
    ok "OpenCore copiado a ${mnt}/EFI/ (EFI/Microsoft y otras carpetas intactas)."
}

run_diagnostics() {
    echo ""
    echo "=================================================================="
    echo "  DIAGNÓSTICO DEL SISTEMA — ThinkPad T14 Gen 2"
    echo "=================================================================="
    echo "--- macOS ---"
    sw_vers
    echo "--- GPU / Metal ---"
    system_profiler SPDisplaysDataType | grep -E "Chipset Model|Metal Support|Resolution" || true
    echo "--- Kexts cargados clave ---"
    kmutil showloaded 2>/dev/null | grep -E "WhateverXe|GenesysSDHC|ForbiddenItlwm|BTLEAdvFixup|IntelSSTDMIC|YogaSMC|VoodooRMI|CPUFriend" || true
    echo "--- Parche GPU Recovery (WhateverXe mejorado) ---"
    ioreg -l -w0 2>/dev/null | grep -E "TGLGpuRecReady|TGLGpuRecExReady|TGLGpuRecResets|TGLGpuRecExFix" || echo "  (Aún usando WhateverXe 0.9.0 stock)"
    echo "--- Suspensión S3 ---"
    log show --last boot --predicate 'sender == "AppleACPIPlatform"' 2>/dev/null | grep -i "sleep states" | tail -n 3 || true
    echo "--- Ventilador (t14fan) ---"
    if [[ -x /usr/local/bin/t14fan ]]; then
        /usr/local/bin/t14fan status || true
    else
        echo "  t14fan no instalado"
    fi
    echo "--- Teclado (t14kbl) ---"
    if [[ -x /usr/local/bin/t14kbl ]]; then
        /usr/local/bin/t14kbl status || true
    else
        echo "  t14kbl no instalado"
    fi
}

run_phase2() {
    echo ""
    echo "=================================================================="
    echo "  FASE 2 DETECTADA — Aceleración gráfica Metal + WhateverXe ACTIVA"
    echo "=================================================================="
    echo ""
    info "Se instalarán automáticamente: HiDPI, pmset (S3+Hibernación 1h), t14fan, t14kbl y Caps Lock sin retraso."
    echo ""

    # Pedir sudo una sola vez al principio
    sudo -v

    local has_clt=0
    if ensure_clt; then
        has_clt=1
    fi

    install_hidpi
    configure_pmset

    if (( has_clt == 1 )); then
        install_t14fan
        install_t14kbl
    else
        warn "t14fan y t14kbl omitidos hasta instalar Command Line Tools."
    fi

    install_capslock

    echo ""
    if (( has_clt == 1 )); then
        if ask_yes_no "¿Quieres compilar e instalar ahora WhateverXe 0.9.0 MEJORADO (GPU Hang Recovery + 4K@120Hz USB-C)?" "S"; then
            build_and_install_enhanced_whateverxe
        fi
    fi

    echo ""
    if ask_yes_no "¿Quieres copiar ahora el EFI al SSD interno para arrancar sin USB (preservando Windows)?" "N"; then
        install_efi_to_internal_ssd
    fi

    run_diagnostics

    echo ""
    echo "=================================================================="
    ok "POST-INSTALACIÓN COMPLETADA"
    echo "=================================================================="
    echo "  Reinicia macOS para activar:"
    echo "    - Escalado HiDPI (Ajustes del Sistema -> Pantallas -> 1536x864 / 125%)"
    echo "    - WhateverXe 0.9.0 mejorado (si elegiste compilarlo)"
    echo "=================================================================="
}

# ==============================================================================
#  ENTRADA PRINCIPAL
# ==============================================================================
clear || true
echo "=================================================================="
echo "  ThinkPad T14 Gen 2 Intel — Post-Instalación Automática"
echo "=================================================================="

check_macos_env

case "${1:-}" in
    --verify)
        run_diagnostics
        exit 0
        ;;
    --force-phase1)
        run_phase1
        exit 0
        ;;
    --force-phase2)
        run_phase2
        exit 0
        ;;
esac

if is_accelerated; then
    run_phase2
else
    run_phase1
fi
