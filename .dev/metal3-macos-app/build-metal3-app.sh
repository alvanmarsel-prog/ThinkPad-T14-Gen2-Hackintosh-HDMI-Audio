#!/bin/zsh
# ==============================================================================
#  build-metal3-app.sh — Compila ThinkPad T14 Gen 2 Metal 3 Installer.app (+ .dmg)
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
OUT_DIR="${1:-${REPO_ROOT}/build-metal3-macos}"
MAKE_DMG="${2:-1}"

APP_NAME="ThinkPad T14 Gen 2 Metal 3 Installer.app"
APP_DIR="${OUT_DIR}/${APP_NAME}"
MACOS_DIR="${APP_DIR}/Contents/MacOS"
RES_DIR="${APP_DIR}/Contents/Resources"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RES_DIR/post-install" "$RES_DIR/tools"

echo "==> Compilando lanzador nativo Mach-O (x86_64)..."
clang -O2 -Wall -arch x86_64 -o "${MACOS_DIR}/ThinkPadT14Metal3Installer" "${SCRIPT_DIR}/launcher.c"
chmod +x "${MACOS_DIR}/ThinkPadT14Metal3Installer"

echo "==> Generando icono nativo AppIcon.icns..."
python3 "${REPO_ROOT}/.dev/macos-app/make-icon.py" "${RES_DIR}/AppIcon.icns"

echo "==> Empaquetando Info.plist, motor GUI Metal 3, EFI-Metal3 y daemons..."
cp "${SCRIPT_DIR}/Info.plist" "${APP_DIR}/Contents/Info.plist"
cp "${SCRIPT_DIR}/t14-m3-gui.js" "${RES_DIR}/t14-m3-gui.js"
cp "${SCRIPT_DIR}/t14-m3-helper.sh" "${RES_DIR}/t14-m3-helper.sh"
chmod +x "${RES_DIR}/t14-m3-helper.sh"

cp -R "${REPO_ROOT}/EFI-Metal3" "${RES_DIR}/EFI"
cp -R "${REPO_ROOT}/.dev/daemons/t14fan" "${RES_DIR}/post-install/"
cp -R "${REPO_ROOT}/.dev/daemons/t14kbl" "${RES_DIR}/post-install/"
cp -R "${REPO_ROOT}/.dev/daemons/launchagents" "${RES_DIR}/post-install/"
cp "${REPO_ROOT}/.dev/metal3-dev/tools/make-anchor-kext.js" "${RES_DIR}/tools/"

echo "==> Firmando ad-hoc la app..."
codesign --force --deep --sign - "$APP_DIR"

echo "==> App generada: ${APP_DIR}"
du -sh "$APP_DIR"

if [[ "$MAKE_DMG" == "1" ]]; then
    DMG_PATH="${OUT_DIR}/ThinkPad-T14-Gen2-Metal3-Installer-macOS.dmg"
    DMG_STAGE="${OUT_DIR}/dmg-stage"
    rm -rf "$DMG_STAGE" "$DMG_PATH"
    mkdir -p "$DMG_STAGE"
    cp -R "$APP_DIR" "${DMG_STAGE}/"
    ln -s /Applications "${DMG_STAGE}/Applications"
    cat > "${DMG_STAGE}/LEEME-PRIMERO.txt" <<'EOF'
ThinkPad T14 Gen 2 Metal 3 Installer (v3.0.0) — Cómo abrir en macOS Sequoia 15
==============================================================================
Incluye:
- Intel Xe Graphics Metal 3 (98/98 tests PASS, Object+Mesh Shaders corregidos)
- Segunda pantalla HDMI nativa con Cursor por Hardware Pipe B
- Audio HDMI 48 kHz determinista (XeGfxHdmiAudio v1.1.0) + S3 Sleep limpio
- Thunderbolt 4 Dual NHI (OpenUSB4) + Wi-Fi/BT AX201 + Daemons ThinkPad

1. Arrastra "ThinkPad T14 Gen 2 Metal 3 Installer.app" a Applications.
2. Si macOS indica que no se puede verificar el desarrollador (descargado desde navegador):
   Opción A: intenta abrir -> Ajustes del Sistema -> Privacidad y seguridad -> "Abrir igualmente".
   Opción B (Terminal):
     xattr -cr "/Applications/ThinkPad T14 Gen 2 Metal 3 Installer.app" && open "/Applications/ThinkPad T14 Gen 2 Metal 3 Installer.app"

Nota: Desde el USB FAT32 creado en Windows con ThinkPad-T14-Gen2-Metal3-USB-Creator.exe,
la app abre directo sin avisos de Gatekeeper.
EOF
    echo "==> Creando imagen de disco ${DMG_PATH}..."
    hdiutil create -volname "ThinkPad T14 Gen 2 Metal 3" \
        -srcfolder "$DMG_STAGE" \
        -ov -format UDZO \
        "$DMG_PATH" >/dev/null
    rm -rf "$DMG_STAGE"
    echo "==> DMG generado: ${DMG_PATH}"
    ls -lh "$DMG_PATH"
fi
