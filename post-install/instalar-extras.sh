#!/bin/zsh
# Script de post-instalación para ThinkPad T14 Gen 2 (Intel i5 Iris Xe) en macOS Sequoia 15.8.x
# Instala y configura: WhateverXe Graphics, HiDPI autodetectado, pmset S3+Hibernación 1h,
# t14fan (ventilador silencioso), t14kbl (retroiluminación teclado) y Caps Lock sin delay.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
WEX_GFX_URL="https://github.com/b00t0x/WhateverXe-Graphics/releases/download/v0.4.6/WhateverXe-Graphics-0.4.6.pkg"

print_header() {
    echo ""
    echo "=================================================================="
    echo "  ThinkPad T14 Gen 2 Intel — Post-Instalación macOS Sequoia"
    echo "=================================================================="
}

install_whateverxe_graphics() {
    echo "\n[1] Descargando WhateverXe-Graphics-0.4.6.pkg..."
    local tmp_pkg="/tmp/WhateverXe-Graphics-0.4.6.pkg"
    curl -fL --progress-bar "$WEX_GFX_URL" -o "$tmp_pkg"
    echo "Abriendo el instalador gráfico (sigue las instrucciones y aprueba la extensión en Ajustes -> Privacidad y seguridad si se solicita)..."
    open "$tmp_pkg"
    echo "IMPORTANTE: Tras instalar WhateverXe-Graphics-0.4.6.pkg, apaga el equipo,"
    echo "reemplaza EFI/OC/config.plist (de instalación) por el config.plist acelerado y arranca."
}

install_hidpi() {
    echo "\n[2] Configurando HiDPI autodetectado para tu panel interno 1080p..."
    local vid_dec pid_dec
    vid_dec=$(ioreg -lw0 -r -c AppleBacklightDisplay | awk '/"DisplayVendorID"/{print $NF; exit}')
    pid_dec=$(ioreg -lw0 -r -c AppleBacklightDisplay | awk '/"DisplayProductID"/{print $NF; exit}')

    if [[ -z "${vid_dec:-}" || -z "${pid_dec:-}" ]]; then
        vid_dec=$(ioreg -lw0 -r -c IODisplayConnect | awk '/"DisplayVendorID"/{print $NF; exit}')
        pid_dec=$(ioreg -lw0 -r -c IODisplayConnect | awk '/"DisplayProductID"/{print $NF; exit}')
    fi

    if [[ -z "${vid_dec:-}" || -z "${pid_dec:-}" ]]; then
        echo "ERROR: No se pudo detectar DisplayVendorID / DisplayProductID."
        echo "Asegúrate de haber arrancado ya con WhateverXe (aceleración gráfica activa)."
        return 1
    fi

    local vid_hex pid_hex
    vid_hex=$(printf '%x' "$vid_dec")
    pid_hex=$(printf '%x' "$pid_dec")
    echo "Panel detectado: VendorID=0x${vid_hex} (${vid_dec}), ProductID=0x${pid_hex} (${pid_dec})"

    local out_dir="/Library/Displays/Contents/Resources/Overrides/DisplayVendorID-${vid_hex}"
    local out_file="${out_dir}/DisplayProductID-${pid_hex}"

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
    echo "HiDPI instalado en: ${out_file}"
    echo "Reinicia y selecciona 1536x864 (125%) o 1600x900 en Ajustes del Sistema -> Pantallas."
}

configure_pmset() {
    echo "\n[3] Configurando gestión de energía (S3 Sleep + auto-hibernación tras 1h en batería)..."
    sudo pmset -a hibernatemode 3 standby 1 standbydelaylow 3600 standbydelayhigh 3600
    sudo pmset -b powernap 0 tcpkeepalive 0
    sudo pmset -c powernap 0
    echo "Configuración pmset actual:"
    pmset -g
}

install_t14fan() {
    echo "\n[4] Compilando e instalando t14fan (curva silenciosa de ventilador)..."
    if ! command -v clang >/dev/null 2>&1; then
        echo "Necesitas Command Line Tools. Ejecuta: xcode-select --install"
        return 1
    fi
    local tmp_bin="/tmp/t14fan"
    clang -O2 -Wall -o "$tmp_bin" "${SCRIPT_DIR}/t14fan/t14fan.c" -framework IOKit -framework CoreFoundation
    sudo mkdir -p /usr/local/bin /usr/local/etc
    sudo install -m 755 "$tmp_bin" /usr/local/bin/t14fan
    sudo install -m 644 "${SCRIPT_DIR}/t14fan/t14fan.conf" /usr/local/etc/t14fan.conf
    sudo cp "${SCRIPT_DIR}/t14fan/local.t14fan.plist" /Library/LaunchDaemons/
    sudo chown root:wheel /Library/LaunchDaemons/local.t14fan.plist
    sudo chmod 644 /Library/LaunchDaemons/local.t14fan.plist
    sudo launchctl bootout system/local.t14fan 2>/dev/null || true
    sudo launchctl bootstrap system /Library/LaunchDaemons/local.t14fan.plist
    rm -f "$tmp_bin"
    echo "t14fan instalado. Estado:"
    /usr/local/bin/t14fan status || true
}

install_t14kbl() {
    echo "\n[5] Compilando e instalando t14kbl (retroiluminación automática de teclado)..."
    if ! command -v clang >/dev/null 2>&1; then
        echo "Necesitas Command Line Tools. Ejecuta: xcode-select --install"
        return 1
    fi
    local tmp_bin="/tmp/t14kbl"
    clang -O2 -Wall -o "$tmp_bin" "${SCRIPT_DIR}/t14kbl/t14kbl.c" -framework IOKit -framework CoreFoundation
    sudo mkdir -p /usr/local/bin
    sudo install -m 755 "$tmp_bin" /usr/local/bin/t14kbl
    sudo cp "${SCRIPT_DIR}/t14kbl/local.t14kbl.plist" /Library/LaunchDaemons/
    sudo chown root:wheel /Library/LaunchDaemons/local.t14kbl.plist
    sudo chmod 644 /Library/LaunchDaemons/local.t14kbl.plist
    sudo launchctl bootout system/local.t14kbl 2>/dev/null || true
    sudo launchctl bootstrap system /Library/LaunchDaemons/local.t14kbl.plist
    rm -f "$tmp_bin"
    echo "t14kbl instalado. Estado:"
    /usr/local/bin/t14kbl status || true
}

install_capslock() {
    echo "\n[6] Instalando eliminación de retraso de Bloq Mayús (Caps Lock)..."
    mkdir -p "${HOME}/Library/LaunchAgents"
    cp "${SCRIPT_DIR}/launchagents/local.capslock-nodelay.plist" "${HOME}/Library/LaunchAgents/"
    launchctl bootout "gui/$(id -u)/local.capslock-nodelay" 2>/dev/null || true
    launchctl bootstrap "gui/$(id -u)" "${HOME}/Library/LaunchAgents/local.capslock-nodelay.plist"
    echo "Caps Lock sin retraso activado."
}

run_diagnostics() {
    echo "\n[7] Diagnóstico del sistema:"
    echo "--- macOS ---"
    sw_vers
    echo "--- GPU / Metal ---"
    system_profiler SPDisplaysDataType | grep -E "Chipset Model|Metal Support|Resolution" || true
    echo "--- Kexts cargados clave ---"
    kmutil showloaded 2>/dev/null | grep -E "WhateverXe|GenesysSDHC|ForbiddenItlwm|BTLEAdvFixup|IntelSSTDMIC|YogaSMC|VoodooRMI|CPUFriend" || true
    echo "--- Parche GPU Recovery (si compilaste WhateverXe mejorado) ---"
    ioreg -l -w0 2>/dev/null | grep -E "TGLGpuRecReady|TGLGpuRecExReady|TGLGpuRecResets|TGLGpuRecExFix" || echo "WhateverXe stock (sin parche TGLGpuRec)"
    echo "--- Estados Sleep (debe incluir S3) ---"
    log show --last boot --predicate 'sender == "AppleACPIPlatform"' 2>/dev/null | grep -i "sleep states" | tail -n 3 || true
    echo "--- Ventilador ---"
    [[ -x /usr/local/bin/t14fan ]] && /usr/local/bin/t14fan status || echo "t14fan no instalado aún"
}

if [[ "${1:-}" == "--all" ]]; then
    print_header
    install_hidpi
    configure_pmset
    install_t14fan
    install_t14kbl
    install_capslock
    run_diagnostics
    echo "\n¡Listo! Reinicia macOS para aplicar HiDPI y los nuevos ajustes."
    exit 0
fi

while true; do
    print_header
    echo "  1) Descargar e instalar WhateverXe-Graphics-0.4.6.pkg (requerido para aceleración)"
    echo "  2) Instalar HiDPI autodetectado para tu panel 1080p (125% / 1536x864, etc.)"
    echo "  3) Configurar pmset (S3 Sleep + auto-hibernación a 1h en batería)"
    echo "  4) Instalar t14fan (curva silenciosa de ventilador)"
    echo "  5) Instalar t14kbl (retroiluminación automática de teclado)"
    echo "  6) Quitar retraso de Bloq Mayús (Caps Lock)"
    echo "  7) Instalar TODO lo de post-instalación (opciones 2 a 6)"
    echo "  8) Ejecutar diagnóstico de verificación"
    echo "  0) Salir"
    echo ""
    printf "Elige una opción: "
    read -r opt
    case "$opt" in
        1) install_whateverxe_graphics ;;
        2) install_hidpi ;;
        3) configure_pmset ;;
        4) install_t14fan ;;
        5) install_t14kbl ;;
        6) install_capslock ;;
        7) install_hidpi; configure_pmset; install_t14fan; install_t14kbl; install_capslock; run_diagnostics ;;
        8) run_diagnostics ;;
        0) echo "Saliendo."; exit 0 ;;
        *) echo "Opción no válida." ;;
    esac
done
