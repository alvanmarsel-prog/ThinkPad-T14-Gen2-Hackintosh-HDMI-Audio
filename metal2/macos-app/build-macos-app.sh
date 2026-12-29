#!/bin/zsh
# ==============================================================================
#  build-macos-app.sh — Compila ThinkPad T14 Gen 2 Installer.app (+ .dmg opcional)
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
OUT_DIR="${1:-${REPO_ROOT}/build-macos}"
MAKE_DMG="${2:-1}"

APP_NAME="ThinkPad T14 Gen 2 Installer.app"
APP_DIR="${OUT_DIR}/${APP_NAME}"
MACOS_DIR="${APP_DIR}/Contents/MacOS"
RES_DIR="${APP_DIR}/Contents/Resources"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RES_DIR/post-install"

echo "==> Compilando lanzador nativo Mach-O (x86_64)..."
clang -O2 -Wall -arch x86_64 -o "${MACOS_DIR}/ThinkPadT14Installer" "${SCRIPT_DIR}/launcher.c"
chmod +x "${MACOS_DIR}/ThinkPadT14Installer"

echo "==> Generando icono nativo AppIcon.icns..."
python3 "${SCRIPT_DIR}/make-icon.py" "${RES_DIR}/AppIcon.icns"

echo "==> Empaquetando Info.plist, motor GUI, EFI y daemons dentro del .app..."
cp "${SCRIPT_DIR}/Info.plist" "${APP_DIR}/Contents/Info.plist"
cp "${SCRIPT_DIR}/t14-gui-installer.js" "${RES_DIR}/t14-gui-installer.js"
cp "${SCRIPT_DIR}/t14-gui-helper.sh" "${RES_DIR}/t14-gui-helper.sh"
cp "${SCRIPT_DIR}/t14-audit.py" "${RES_DIR}/t14-audit.py"
chmod +x "${RES_DIR}/t14-gui-helper.sh" "${RES_DIR}/t14-audit.py"

cp -R "${REPO_ROOT}/EFI" "${RES_DIR}/EFI"
cp -R "${REPO_ROOT}/shared/daemons/t14fan" "${RES_DIR}/post-install/"
cp -R "${REPO_ROOT}/shared/daemons/t14kbl" "${RES_DIR}/post-install/"
cp -R "${REPO_ROOT}/shared/daemons/launchagents" "${RES_DIR}/post-install/"
cp "${REPO_ROOT}/metal2/hevc-encoder/XeHEVCEncoder-0.2.0.tar.gz" "${RES_DIR}/post-install/"

echo "==> Firmando ad-hoc la app..."
codesign --force --deep --sign - "$APP_DIR"

echo "==> App generada: ${APP_DIR}"
du -sh "$APP_DIR"

if [[ "$MAKE_DMG" == "1" ]]; then
    DMG_PATH="${OUT_DIR}/ThinkPad-T14-Gen2-Installer-macOS.dmg"
    DMG_STAGE="${OUT_DIR}/dmg-stage"
    rm -rf "$DMG_STAGE" "$DMG_PATH"
    mkdir -p "$DMG_STAGE"
    cp -R "$APP_DIR" "${DMG_STAGE}/"
    ln -s /Applications "${DMG_STAGE}/Applications"
    cat > "${DMG_STAGE}/LEEME-PRIMERO.txt" <<'EOF'
ThinkPad T14 Gen 2 Installer — Cómo abrir en macOS Sequoia 15
==============================================================
1. Arrastra "ThinkPad T14 Gen 2 Installer.app" a la carpeta Applications.
2. Si macOS indica que no se puede verificar el desarrollador (porque fue
   descargado desde Chrome/Safari sin certificado de pago de Apple):

   Opción A (sin Terminal):
     - Intenta abrir la app y pulsa "Listo".
     - Abre Ajustes del Sistema -> Privacidad y seguridad -> baja al final
       y pulsa "Abrir igualmente".

   Opción B (1 comando en Terminal):
     xattr -cr "/Applications/ThinkPad T14 Gen 2 Installer.app" && open "/Applications/ThinkPad T14 Gen 2 Installer.app"

Nota: Si usaste el USB FAT32 creado con ThinkPad-T14-Gen2-USB-Creator.exe en
Windows, la app no tiene cuarentena y abre directo sin estos pasos.
EOF
    echo "==> Creando imagen de disco ${DMG_PATH}..."
    hdiutil create -volname "ThinkPad T14 Gen 2 Installer" \
        -srcfolder "$DMG_STAGE" \
        -ov -format UDZO \
        "$DMG_PATH" >/dev/null
    rm -rf "$DMG_STAGE"
    echo "==> DMG generado: ${DMG_PATH}"
    ls -lh "$DMG_PATH"
fi
