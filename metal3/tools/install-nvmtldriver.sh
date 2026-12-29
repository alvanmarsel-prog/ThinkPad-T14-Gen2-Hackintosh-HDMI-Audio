#!/bin/zsh
# install-nvmtldriver.sh — Instala NVMTLDriver compilado en NVMTLDriverXe.bundle,
# respalda el bundle actual y re-firma con AMFIAnchor local.
# Uso: sudo ./tools/install-nvmtldriver.sh [ruta-del-binario]
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin

[[ "$(id -u)" == "0" ]] || { echo "[ERROR] Ejecuta con sudo: sudo $0 [binario]"; exit 1; }

LAB="$(cd "$(dirname "$0")/.." && pwd)"
SIGN_SH="/Library/Application Support/XeGfx Setup Signing/sign.sh"
BUNDLE="/Library/GPUBundles/NVMTLDriverXe.bundle"
BIN="$BUNDLE/Contents/MacOS/NVMTLDriverXe"
SRC="${1:-/tmp/xegfx-build/plugin/NVMTLDriver}"
BK="/Library/XeGfx-G15/backup/nvmtl-$(date +%Y%m%d-%H%M%S)"
LOG="$LAB/logs/phase6-plugin-deploy.log"

[[ -f "$SRC" ]] || { echo "[ERROR] Falta binario fuente: $SRC"; exit 1; }
[[ -d "$BUNDLE" ]] || { echo "[ERROR] Falta bundle: $BUNDLE"; exit 1; }
[[ -x "$SIGN_SH" ]] || { echo "[ERROR] Falta $SIGN_SH"; exit 1; }

{
  echo "=== NVMTLDriverXe Deploy ($(date -Iseconds)) ==="
  echo "[1/3] Respaldando bundle actual en $BK ..."
  mkdir -p "$BK"
  ditto "$BUNDLE" "$BK/NVMTLDriverXe.bundle"
  echo "  anterior sha256=$(shasum -a 256 "$BIN" | awk '{print $1}')"
  echo "  nuevo    sha256=$(shasum -a 256 "$SRC" | awk '{print $1}')"

  echo "[2/3] Instalando binario y firmando con AMFIAnchor local ..."
  cp "$SRC" "$BIN.new"
  chown root:wheel "$BIN.new"
  chmod 755 "$BIN.new"
  xattr -c "$BIN.new" 2>/dev/null || true
  mv -f "$BIN.new" "$BIN"
  if ! "$SIGN_SH" "$BUNDLE"; then
    echo "[ERROR] Firma falló — restaurando bundle respaldado!"
    rm -rf "$BUNDLE"
    ditto "$BK/NVMTLDriverXe.bundle" "$BUNDLE"
    exit 1
  fi
  codesign -dv --verbose=2 "$BUNDLE" 2>&1 | grep -E "Identifier=|Authority=|CDHash=" | head -5

  echo "[3/3] Verificando firma estricta ..."
  codesign --verify --strict --verbose=2 "$BUNDLE" 2>&1 | tail -3
  echo "[ OK ] NVMTLDriverXe desplegado. Respaldo en: $BK"
} 2>&1 | tee "$LOG"
