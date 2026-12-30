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
 grep -v "  $fb$" SHA256SUMS.txt > manifest
 shasum -a 256 "$fb" >> manifest
 mv manifest SHA256SUMS.txt
 shasum -a 256 -c SHA256SUMS.txt
)
COPYFILE_DISABLE=1 tar czf "$2" -C "$tmp" XeGfx-Metal3-Payload
