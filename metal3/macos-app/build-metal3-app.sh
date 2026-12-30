#!/bin/zsh
# ==============================================================================
#  build-metal3-app.sh — Compila ThinkPad T14 Gen 2 Metal 3 Installer.app (+ .dmg)
#  Empaqueta TODO adentro (EFI-Metal3 + drivers Metal 3 + daemons) para uso 100% offline.
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
OUT_DIR="${1:-${REPO_ROOT}/build-metal3-macos}"
MAKE_DMG="${2:-1}"
PAYLOAD_ARCHIVE="${3:-${METAL3_PAYLOAD_ARCHIVE:-}}"

APP_NAME="ThinkPad T14 Gen 2 Metal 3 Installer.app"
APP_DIR="${OUT_DIR}/${APP_NAME}"
MACOS_DIR="${APP_DIR}/Contents/MacOS"
RES_DIR="${APP_DIR}/Contents/Resources"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RES_DIR/post-install" "$RES_DIR/tools"

echo "==> Compilando lanzador nativo Mach-O (x86_64)..."
clang -O2 -Wall -arch x86_64 -o "${MACOS_DIR}/ThinkPadT14Metal3Installer" "${SCRIPT_DIR}/launcher.c"
chmod +x "${MACOS_DIR}/ThinkPadT14Metal3Installer"

echo "==> Generando icono AppIcon.icns..."
python3 "${REPO_ROOT}/metal2/macos-app/make-icon.py" "${RES_DIR}/AppIcon.icns"

echo "==> Empaquetando app, EFI-Metal3 y daemons..."
cp "${SCRIPT_DIR}/Info.plist" "${APP_DIR}/Contents/Info.plist"
cp "${SCRIPT_DIR}/t14-m3-gui.js" "${RES_DIR}/t14-m3-gui.js"
cp "${SCRIPT_DIR}/t14-m3-helper.sh" "${RES_DIR}/t14-m3-helper.sh"
chmod +x "${RES_DIR}/t14-m3-helper.sh"

cp -R "${REPO_ROOT}/EFI-Metal3" "${RES_DIR}/EFI"
cp -R "${REPO_ROOT}/shared/daemons/t14fan" "${RES_DIR}/post-install/"
cp -R "${REPO_ROOT}/shared/daemons/t14kbl" "${RES_DIR}/post-install/"
cp -R "${REPO_ROOT}/shared/daemons/launchagents" "${RES_DIR}/post-install/"
cp "$REPO_ROOT/shared/tools/ocvalidate" "$RES_DIR/tools/"
cp "${REPO_ROOT}/metal3/tools/make-anchor-kext.js" "${RES_DIR}/tools/"

[[ -f "$PAYLOAD_ARCHIVE" && "$PAYLOAD_ARCHIVE" == *.tar.gz ]] || exit 1
cp "$SCRIPT_DIR/update-fb.sh" "$RES_DIR/"
cp "$PAYLOAD_ARCHIVE" "$RES_DIR/XeGfx-Metal3-Binaries.tar.gz"
(cd "$RES_DIR" && shasum -a 256 XeGfx-Metal3-Binaries.tar.gz > payload.sha256)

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
    cat > "${DMG_STAGE}/LEEME - Como abrir y dar permisos.txt" <<'EOF'
ThinkPad T14 Gen 2 — Instalador Todo-en-Uno Metal 3
===================================================

Todo viene incluido dentro de la app (EFI, drivers Metal 3, audio HDMI y ajustes).
No necesitas descargar ningún archivo adicional.

COMO USARLA:
1. Arrastra "ThinkPad T14 Gen 2 Metal 3 Installer.app" a la carpeta Applications.
2. Para una instalación nueva, conecta la USB Metal 3 con SMBIOS propio. Abre la app y revisa la acción indicada antes de pulsar el botón principal. Te pedirá tu contraseña de administrador
   de macOS para instalar los drivers y copiar el EFI al SSD.

SI MACOS BLOQUEA LA APP AL ABRIRLA ("no se puede verificar el desarrollador"):
Esto pasa cuando descargas la app desde un navegador (Chrome/Safari).
Tienes dos formas de quitar el bloqueo:

  Opción 1 (Terminal — la más rápida):
  Abre Terminal y pega este comando:

    xattr -cr "/Applications/ThinkPad T14 Gen 2 Metal 3 Installer.app" && open "/Applications/ThinkPad T14 Gen 2 Metal 3 Installer.app"

  Opción 2 (sin Terminal):
  Intenta abrirla -> pulsa "Listo" -> abre Ajustes del Sistema ->
  Privacidad y seguridad -> baja al final y pulsa "Abrir igualmente".

Nota: Si corres la app directamente desde el USB creado en Windows, macOS
normalmente la abre a la primera sin pedir estos pasos.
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
