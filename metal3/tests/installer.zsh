#!/bin/zsh
# Exercise the real EFI path with synthetic volumes only.
set -eu
cd "${0:A:h}/../.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
sed '/^case "\$.*:-.*" in$/,$d' metal3/macos-app/t14-m3-helper.sh > "$tmp/helper.sh"
source "$tmp/helper.sh"
STATE_DIR="$tmp/state"
EFI_SRC="$PWD/EFI-Metal3"
TOOLS_SRC="$PWD/shared/tools"
mkdir -p "$STATE_DIR" "$tmp/usb/EFI/OC" "$tmp/ssd/EFI/Microsoft" "$tmp/usb/EFI/BOOT"
touch "$tmp/ssd/EFI/Microsoft/keep" "$tmp/usb/EFI/BOOT/keep"
ditto "$EFI_SRC/OC/Kexts/XeGfxSetupAnchor.kext" "$STATE_DIR/XeGfxSetupAnchor.kext"
id() { echo 0; }
mount_target_dev() { MOUNT_PATH="$tmp/$1"; }
unmount_if_needed() { :; }
find_internal_efi_dev() { echo ssd; }
cp "$EFI_SRC/OC/config-install.plist" "$tmp/usb/EFI/OC/config.plist"
apply_smbios_to_plist "$tmp/usb/EFI/OC/config.plist" TEST12345678 TEST1234567890123 00000000-0000-4000-8000-000000000001 AQIDBAUG
cmd_install_efi usb normal 1
[[ ! -e "$STATE_DIR/ssd-metal3-device" ]]
cmd_install_efi ssd normal 1
[[ -f "$tmp/ssd/EFI/Microsoft/keep" && "$(<"$STATE_DIR/ssd-metal3-device")" == ssd ]]
for pl in "$tmp"/{usb,ssd}/EFI/OC/config*.plist; do
    extract_smbios_from_plist "$pl"
    [[ "$SAVED_SERIAL" == TEST12345678 && "$SAVED_ROM" == AQIDBAUG ]]
done
echo "PASS: USB, SSD, SMBIOS, OC profiles and Microsoft directory"
