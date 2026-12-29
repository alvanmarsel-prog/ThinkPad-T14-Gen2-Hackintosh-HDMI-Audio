#!/bin/zsh
# install-xlate.sh — Instala libnvmtl_translate.dylib compilado en /Library/GPUBundles/nvmtl-xe/,
# respalda el dylib actual y re-firma con AMFIAnchor local (con rollback automático si falla).
# Uso: sudo ./tools/install-xlate.sh [ruta-del-dylib]
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin

[[ "$(id -u)" == "0" ]] || { echo "[ERROR] Ejecuta con sudo: sudo $0 [dylib]"; exit 1; }

LAB="$(cd "$(dirname "$0")/.." && pwd)"
SIGN_SH="/Library/Application Support/XeGfx Setup Signing/sign.sh"
DST="/Library/GPUBundles/nvmtl-xe/libnvmtl_translate.dylib"
SRC="${1:-/tmp/xegfx-build/xlate/libnvmtl_translate.dylib}"
BK="/Library/XeGfx-G15/backup/xlate-$(date +%Y%m%d-%H%M%S)"
LOG="$LAB/logs/phase6-xlate-deploy.log"

[[ -f "$SRC" ]] || { echo "[ERROR] Falta dylib fuente: $SRC"; exit 1; }
[[ -f "$DST" ]] || { echo "[ERROR] Falta dylib destino: $DST"; exit 1; }
[[ -x "$SIGN_SH" ]] || { echo "[ERROR] Falta $SIGN_SH"; exit 1; }

{
  echo "=== libnvmtl_translate.dylib Deploy ($(date -Iseconds)) ==="
  echo "[1/3] Respaldando dylib actual en $BK ..."
  mkdir -p "$BK"
  cp -p "$DST" "$BK/libnvmtl_translate.dylib"
  echo "  anterior sha256=$(shasum -a 256 "$DST" | awk '{print $1}')"
  echo "  nuevo    sha256=$(shasum -a 256 "$SRC" | awk '{print $1}')"

  echo "[2/3] Instalando dylib y firmando con AMFIAnchor local ..."
  cp "$SRC" "$DST.new"
  chown root:wheel "$DST.new"
  chmod 755 "$DST.new"
  xattr -c "$DST.new" 2>/dev/null || true
  if ! "$SIGN_SH" "$DST.new"; then
    echo "[ERROR] Firma falló — eliminando staging, destino intacto!"
    rm -f "$DST.new"
    exit 1
  fi
  mv -f "$DST.new" "$DST"
  codesign -dv --verbose=2 "$DST" 2>&1 | grep -E "Identifier=|Authority=|CDHash=" | head -5

  echo "[3/3] Verificando firma estricta ..."
  codesign --verify --strict --verbose=2 "$DST" 2>&1 | tail -3
  echo "[ OK ] libnvmtl_translate.dylib desplegado. Respaldo en: $BK"
} 2>&1 | tee "$LOG"
