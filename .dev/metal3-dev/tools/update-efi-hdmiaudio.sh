#!/bin/bash
# update-efi-hdmiaudio.sh — Safely update ONLY EFI/OC/Kexts/XeGfxHdmiAudio.kext on USB and/or internal SSD (/dev/disk0s1).
# Usage:
#   ./tools/update-efi-hdmiaudio.sh --usb          (no sudo; updates /Volumes/MACINSTALL if mounted)
#   sudo ./tools/update-efi-hdmiaudio.sh --ssd     (updates /dev/disk0s1 with automatic backup + ocvalidate + rollback)
#   sudo ./tools/update-efi-hdmiaudio.sh --both    (updates /dev/disk0s1 and /Volumes/MACINSTALL if mounted)
set -euo pipefail

LAB="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$LAB/build/kexts/XeGfxHdmiAudio/XeGfxHdmiAudio.kext"
OCV="$LAB/tools/ocvalidate"
USB_VOL="${XE_USB_VOL:-/Volumes/MACINSTALL}"
SSD_DEV="/dev/disk0s1"
OWNER_USER="${SUDO_USER:-mrsel}"
MODE="${1:---ssd}"

[[ -d "$SRC" && -f "$SRC/Contents/MacOS/XeGfxHdmiAudio" ]] || { echo "[ERROR] Falta $SRC; ejecuta bash src/XeGfxHdmiAudio/build.sh"; exit 1; }
[[ -x "$OCV" ]] || { echo "[ERROR] Falta $OCV"; exit 1; }

TS="$(date +%Y%m%d-%H%M%S)"

update_usb() {
  if [[ ! -d "$USB_VOL/EFI/OC/Kexts" ]]; then
    echo "[INFO] USB no montado en $USB_VOL (omitido)."
    return 0
  fi
  local bak="$LAB/backups/hdmiaudio-usb-$TS"
  mkdir -p "$bak"
  [[ -d "$USB_VOL/EFI/OC/Kexts/XeGfxHdmiAudio.kext" ]] && cp -R "$USB_VOL/EFI/OC/Kexts/XeGfxHdmiAudio.kext" "$bak/"
  rm -rf "$USB_VOL/EFI/OC/Kexts/XeGfxHdmiAudio.kext"
  cp -R "$SRC" "$USB_VOL/EFI/OC/Kexts/XeGfxHdmiAudio.kext"
  xattr -rc "$USB_VOL/EFI/OC/Kexts/XeGfxHdmiAudio.kext" 2>/dev/null || true
  "$OCV" "$USB_VOL/EFI/OC/config.plist" >/dev/null
  sync
  echo "[ OK ] USB actualizado ($USB_VOL/EFI/OC/Kexts/XeGfxHdmiAudio.kext). Respaldo: $bak"
}

update_ssd() {
  if [[ $EUID -ne 0 ]]; then
    echo "Uso: sudo $0 --ssd"
    exit 1
  fi
  diskutil mount "$SSD_DEV" >/dev/null
  local ssd_efi
  ssd_efi="$(diskutil info "$SSD_DEV" | awk -F': *' '/Mount Point/{print $2}')"
  if [[ -z "$ssd_efi" || "$ssd_efi" == "/" || ! -d "$ssd_efi/EFI/OC/Kexts" ]]; then
    echo "[ERROR] Punto de montaje inválido para $SSD_DEV: '$ssd_efi'"
    diskutil unmount "$SSD_DEV" >/dev/null 2>&1 || true
    exit 1
  fi

  local bak="$LAB/backups/hdmiaudio-ssd-$TS"
  mkdir -p "$bak"
  if [[ -d "$ssd_efi/EFI/OC/Kexts/XeGfxHdmiAudio.kext" ]]; then
    cp -R "$ssd_efi/EFI/OC/Kexts/XeGfxHdmiAudio.kext" "$bak/"
  fi
  chown -R "$OWNER_USER:staff" "$bak" 2>/dev/null || true

  rollback() {
    echo "[ROLLBACK] Restaurando XeGfxHdmiAudio.kext previo en $SSD_DEV ..."
    rm -rf "$ssd_efi/EFI/OC/Kexts/XeGfxHdmiAudio.kext"
    [[ -d "$bak/XeGfxHdmiAudio.kext" ]] && cp -R "$bak/XeGfxHdmiAudio.kext" "$ssd_efi/EFI/OC/Kexts/"
    sync
    diskutil unmount "$SSD_DEV" >/dev/null 2>&1 || true
    exit 1
  }

  rm -rf "$ssd_efi/EFI/OC/Kexts/XeGfxHdmiAudio.kext" || rollback
  cp -R "$SRC" "$ssd_efi/EFI/OC/Kexts/XeGfxHdmiAudio.kext" || rollback
  xattr -rc "$ssd_efi/EFI/OC/Kexts/XeGfxHdmiAudio.kext" 2>/dev/null || true
  "$OCV" "$ssd_efi/EFI/OC/config.plist" >/dev/null || rollback
  sync
  diskutil unmount "$SSD_DEV" >/dev/null
  echo "[ OK ] SSD ($SSD_DEV) actualizado con XeGfxHdmiAudio.kext v1.1.0 ($(stat -f %z "$SRC/Contents/MacOS/XeGfxHdmiAudio") B)."
  echo "       Respaldo previo: $bak (EFI/Microsoft y config.plist intactos)."
}

case "$MODE" in
  --usb)  update_usb ;;
  --ssd)  update_ssd ;;
  --both) update_ssd; update_usb ;;
  *) echo "Uso: $0 [--usb | --ssd | --both]"; exit 1 ;;
esac
