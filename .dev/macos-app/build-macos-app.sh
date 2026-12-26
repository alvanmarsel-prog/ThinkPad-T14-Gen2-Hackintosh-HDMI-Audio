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
chmod +x "${RES_DIR}/t14-gui-helper.sh"

cp -R "${REPO_ROOT}/EFI" "${RES_DIR}/EFI"
cp -R "${REPO_ROOT}/.dev/daemons/t14fan" "${RES_DIR}/post-install/"
cp -R "${REPO_ROOT}/.dev/daemons/t14kbl" "${RES_DIR}/post-install/"
cp -R "${REPO_ROOT}/.dev/daemons/launchagents" "${RES_DIR}/post-install/"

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
    echo "==> Creando imagen de disco ${DMG_PATH}..."
    hdiutil create -volname "ThinkPad T14 Gen 2 Installer" \
        -srcfolder "$DMG_STAGE" \
        -ov -format UDZO \
        "$DMG_PATH" >/dev/null
    rm -rf "$DMG_STAGE"
    echo "==> DMG generado: ${DMG_PATH}"
    ls -lh "$DMG_PATH"
fi
