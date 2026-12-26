#!/bin/zsh
# ==============================================================================
#  INSTALADOR-GUI.command — ThinkPad T14 Gen 2 Intel (macOS Sequoia 15.8.x)
#  Abre el instalador gráfico nativo de macOS (sin dependencias externas).
# ==============================================================================

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
HELPER="${ROOT_DIR}/tools/t14-gui-helper.sh"
GUI_JS="${ROOT_DIR}/tools/t14-gui-installer.js"

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "Este instalador gráfico está diseñado para ejecutarse en macOS."
    exit 1
fi

chmod +x "$HELPER" 2>/dev/null || true

echo "Abriendo ThinkPad T14 Gen 2 — Instalador Gráfico Nativo..."
exec /usr/bin/osascript -l JavaScript "$GUI_JS" "$ROOT_DIR"
