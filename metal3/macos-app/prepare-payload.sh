#!/bin/bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
echo "24f4413aa1bd1e4add310cdf26621d1c291be9430e44db52475b84279149471f  $1" | shasum -a 256 -c -
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
tar xzf "$1" -C "$tmp"
payload="$tmp/XeGfx-Metal3-Payload"
(cd "$payload" && shasum -a 256 -c SHA256SUMS.txt)
rm -rf "$payload/kexts/XeGfxIntelFB.kext"
tar xzf "$here/../drivers/XeGfxIntelFB.tar.gz" -C "$payload/kexts"
(
 cd "$payload"
 fb=kexts/XeGfxIntelFB.kext/Contents/MacOS/XeGfxIntelFB
 dwarfdump --uuid "$fb" | grep -Fi F051A73B-DA29-334F-8198-C8FFD826AE3C
 plugin=NVMTLDriverXe.bundle/Contents/MacOS/NVMTLDriverXe
 gzip -dc "$here/../drivers/NVMTLDriverXe-31.gz" > "$plugin"
 chmod 755 "$plugin"
 echo "4c16263ab1af87417288cb5b371a4e43d74db02809b97efdd809f2349bc59ac5  $plugin" | shasum -a 256 -c -
 dwarfdump --uuid "$plugin" | grep -Fi B62B1E72-FEFF-3C8F-8B78-ABCCC72D5828
 awk -v fb="$fb" -v plugin="$plugin" '$2 != fb && $2 != plugin' SHA256SUMS.txt > manifest
 shasum -a 256 "$fb" "$plugin" >> manifest
 mv manifest SHA256SUMS.txt
 shasum -a 256 -c SHA256SUMS.txt
)
COPYFILE_DISABLE=1 tar czf "$2" -C "$tmp" XeGfx-Metal3-Payload
