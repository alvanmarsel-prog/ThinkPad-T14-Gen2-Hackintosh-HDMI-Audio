#!/bin/bash
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
umask 022
cd "${1:?Directorio de controladores requerido}"
[[ $EUID = 0 ]] || { echo "Se requiere autorización de macOS."; exit 1; }
ext=/Library/Extensions
fb="$ext/XeGfxIntelFB.kext"
bin=Contents/MacOS/XeGfxIntelFB
kc=/Library/KernelCollections/AuxiliaryKernelExtensions.kc
sys=/System/Library/KernelCollections
sign='/Library/Application Support/XeGfx Setup Signing/sign.sh'
old=C9638B0A-81A0-3F35-89D6-B39AB2630287
new=F051A73B-DA29-334F-8198-C8FFD826AE3C
bk=/Library/XeGfx-G15/backup/HuC-F051A73B
hashfile(){ shasum -a 256 "$1" | awk '{print $1}'; }
inspect(){ kmutil inspect -a x86_64 -A "$1" --show-kext-uuids | awk -F '\t' '$1 ~ /^[a-zA-Z]+\./ {print $1,$2,$4}' | LC_ALL=C sort; }
if [[ ${2:-} = restore ]]; then
  cd "$bk"
  shasum -a 256 -c backup.sha
  cmp "$kc" "$bk/new.kc"
  dwarfdump --uuid "$fb/$bin" | grep -q "$new"
  [[ ! -e "$bk/removed.kext" ]]
  mv "$fb" "$bk/removed.kext"
  if ! ditto "$bk/XeGfxIntelFB.kext" "$fb" || ! cp -p "$bk/original.kc" "$bk/restore.kc" || ! mv "$bk/restore.kc" "$kc"; then
    if [[ -e "$fb" ]]; then mv "$fb" "$bk/restore-incomplete.kext"; fi
    mv "$bk/removed.kext" "$fb"
    exit 1
  fi
  echo "Original restaurado en disco."
  exit
fi
[[ ! -e "$bk" && -x "$sign" ]]
mkdir -p "${bk%/*}"
dwarfdump --uuid "$fb/$bin" | grep -F "$old"
cmp "$fb/Contents/Info.plist" XeGfxIntelFB.kext/Contents/Info.plist
mkdir -m 700 "$bk"
ditto "$fb" "$bk/XeGfxIntelFB.kext"
cp -p "$kc" "$bk/original.kc"
cmp "$kc" "$bk/original.kc"
diff -qr "$fb" "$bk/XeGfxIntelFB.kext"
(cd "$bk"; shasum -a 256 original.kc "XeGfxIntelFB.kext/$bin" XeGfxIntelFB.kext/Contents/Info.plist > backup.sha)
inspect "$kc" > "$bk/before.txt"
grep -F "org.watchthelight.XeGfxIntelFB 0.15 ($old)" "$bk/before.txt"
stage="$bk/staging/XeGfxIntelFB.kext"
mkdir -p "$stage/Contents/MacOS"
cp "$fb/Contents/Info.plist" "$stage/Contents/"
install -m 755 "XeGfxIntelFB.kext/$bin" "$stage/$bin"
[[ $(hashfile "$stage/$bin") = abc3f14efd93d242ddc8dd25859b77b831c2c8e114fea4923dcfc06bcd128748 ]]
"$sign" "$stage"
codesign --verify --strict "$stage"
dwarfdump --uuid "$stage/$bin" | grep "$new"
chown -R root:wheel "$stage"
rollback(){
  if [[ -d "$bk/previous.kext" ]]; then
    if [[ -e "$fb" ]]; then mv "$fb" "$bk/failed.kext"; fi
    mv "$bk/previous.kext" "$fb"
    echo "Controlador anterior restaurado" >&2
  fi
}
trap rollback EXIT
trap 'exit 1' INT TERM HUP
mv "$fb" "$bk/previous.kext"
mv "$stage" "$fb"
kmutil create -n aux --volume-root / --allow-missing-kdk --kernel /System/Library/Kernels/kernel -B "$sys/BootKernelExtensions.kc" -S "$sys/SystemKernelExtensions.kc" --repository "$ext" --bundle-path /Library/Apple/System/Library/Extensions/AppleMobileDevice.kext -A "$bk/candidate.kc" -z >"$bk/create.log" 2>&1 || { tail -10 "$bk/create.log"; exit 1; }
inspect "$bk/candidate.kc" > "$bk/after.txt"
sed "s/$old/$new/" "$bk/before.txt" > "$bk/expected.txt"
diff -u "$bk/expected.txt" "$bk/after.txt"
cmp "$kc" "$bk/original.kc"
chown root:wheel "$bk/candidate.kc"
chmod 744 "$bk/candidate.kc"
cp -p "$bk/candidate.kc" "$bk/new.kc"
trap '' INT TERM HUP
mv -f "$bk/candidate.kc" "$kc"
trap - EXIT
echo "Instalado en disco. Respaldo: $bk"
