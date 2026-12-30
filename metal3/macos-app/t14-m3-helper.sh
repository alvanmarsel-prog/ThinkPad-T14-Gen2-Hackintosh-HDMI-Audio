#!/bin/zsh
# ==============================================================================
#  t14-m3-helper.sh — Instalador Post-Instalación ThinkPad T14 Gen 2 (Metal 3)
#  Intel Xe Metal 3 + Cursor HW HDMI Pipe B + Audio HDMI + S3 + AMFIAnchor
# ==============================================================================
set -euo pipefail
export PATH="/usr/bin:/bin:/usr/sbin:/sbin"

RES_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_PARENT="$(cd "${RES_DIR}/../../.." 2>/dev/null && pwd || echo "$RES_DIR")"
EFI_SRC="${RES_DIR}/EFI"
POST_SRC="${RES_DIR}/post-install"
TOOLS_SRC="${RES_DIR}/tools"
STATE_DIR="/Library/Application Support/ThinkPadT14Metal3"
SIGN_DIR="/Library/Application Support/XeGfx Setup Signing"
BACKUP_ROOT="/Library/XeGfx-G15/backup"
EXPECTED_XLATE_SHA="2f9abbe7fceba82d8efc4e6020e4af740d8bc910fdde83f50d7ee063818e69fa"

log_info() { echo "[INFO] $*"; }
log_ok()   { echo "[ OK ] $*"; }
log_warn() { echo "[AVISO] $*"; }
log_err()  { echo "[ERROR] $*" >&2; }

console_user() {
    local u
    u="$(stat -f '%Su' /dev/console 2>/dev/null || echo "${SUDO_USER:-$USER}")"
    [[ "$u" == "root" || -z "$u" ]] && u="${SUDO_USER:-$USER}"
    echo "$u"
}

console_home() {
    local u h
    u="$(console_user)"
    h="$(dscl . -read "/Users/${u}" NFSHomeDirectory 2>/dev/null | awk '{print $2}' || true)"
    [[ -n "$h" && -d "$h" ]] && echo "$h" || echo "/Users/${u}"
}

is_placeholder_serial() {
    local s="${1:-}"
    [[ -z "$s" || "$s" == *"XXXX"* || "$s" == *"REPLACE"* || "${#s}" -lt 11 || "${#s}" -gt 12 ]]
}

read_plist_str() {
    /usr/libexec/PlistBuddy -c "Print :$2" "$1" 2>/dev/null || true
}

extract_smbios_from_plist() {
    local pl="$1"
    SAVED_SERIAL="$(read_plist_str "$pl" "PlatformInfo:Generic:SystemSerialNumber")"
    SAVED_MLB="$(read_plist_str "$pl" "PlatformInfo:Generic:MLB")"
    SAVED_UUID="$(read_plist_str "$pl" "PlatformInfo:Generic:SystemUUID")"
    SAVED_ROM="$(plutil -extract PlatformInfo.Generic.ROM raw "$pl")"
    if is_placeholder_serial "$SAVED_SERIAL" || [[ "${#SAVED_MLB}" -lt 15 || "${#SAVED_UUID}" -lt 32 || "${#SAVED_ROM}" != 8 ]]; then
        return 1
    fi
    return 0
}

apply_smbios_to_plist() {
    local pl="$1"
    plutil -replace PlatformInfo.Generic.SystemSerialNumber -string "$2" "$pl"
    plutil -replace PlatformInfo.Generic.MLB -string "$3" "$pl"
    plutil -replace PlatformInfo.Generic.SystemUUID -string "$4" "$pl"
    plutil -replace PlatformInfo.Generic.ROM -data "$5" "$pl"
}

enable_anchor_in_plist() {
    local i=0 bundle
    while bundle="$(plutil -extract "Kernel.Add.$i.BundlePath" raw "$1" 2>/dev/null)"; do
        if [[ "$bundle" == XeGfxSetupAnchor.kext ]]; then
            plutil -replace "Kernel.Add.$i.Enabled" -bool YES "$1"
            return
        fi
        i=$((i+1))
    done
    log_err "Falta la entrada de XeGfxSetupAnchor."
    return 1
}

MOUNT_PATH=""
MOUNT_WE_MOUNTED=0
mount_target_dev() {
    local dev="$1"
    [[ "$dev" == /dev/* ]] || dev="/dev/${dev}"
    local mp
    mp="$(diskutil info "$dev" 2>/dev/null | awk -F': *' '/Mount Point:/{print $2}')"
    if [[ -n "$mp" && -d "$mp" ]]; then
        MOUNT_PATH="$mp"
        MOUNT_WE_MOUNTED=0
        return 0
    fi
    diskutil mount "$dev" >/dev/null 2>&1 || return 1
    mp="$(diskutil info "$dev" 2>/dev/null | awk -F': *' '/Mount Point:/{print $2}')"
    [[ -n "$mp" && -d "$mp" ]] || return 1
    MOUNT_PATH="$mp"
    MOUNT_WE_MOUNTED=1
    return 0
}

unmount_if_needed() {
    local dev="$1"
    [[ "$dev" == /dev/* ]] || dev="/dev/${dev}"
    if [[ "$MOUNT_WE_MOUNTED" == "1" ]]; then
        diskutil unmount "$dev" >/dev/null 2>&1 || true
    fi
    MOUNT_PATH=""
    MOUNT_WE_MOUNTED=0
}

find_internal_efi_dev() {
    diskutil list internal 2>/dev/null | awk '$2=="EFI" {d=$NF; n++} END {if(n==1) print d}' || true
}

find_first_usb_dev() {
    local d candidate=""
    for d in $(diskutil list external 2>/dev/null | awk '/EFI|MACINSTALL|Windows_FAT_32/{print $NF}'); do
        if mount_target_dev "$d" 2>/dev/null; then
            if [[ -f "$MOUNT_PATH/EFI/OC/config.plist" && -f "$MOUNT_PATH/EFI/OC/Kexts/XeGfxHdmiAudio.kext/Contents/Info.plist" ]]; then
                unmount_if_needed "$d"
                [[ -z "$candidate" ]] || return 2
                candidate="$d"
                continue
            fi
            unmount_if_needed "$d"
        fi
    done
    [[ -n "$candidate" ]] || return 1
    echo "$candidate"
}

FB_UUID=F051A73B-DA29-334F-8198-C8FFD826AE3C
OLD_FB=C9638B0A-81A0-3F35-89D6-B39AB2630287
ensure_payload() {
    local arc="$RES_DIR/XeGfx-Metal3-Binaries.tar.gz"
    (cd "$RES_DIR" && shasum -a 256 -c payload.sha256) || return 1
    mkdir -p "$STATE_DIR"
    local stage
    stage="$(mktemp -d "$STATE_DIR/drivers.XXXXXX")"
    [[ -d "$stage" ]] || return 1
    tar -xzf "$arc" -C "$stage"
    PAYLOAD_DIR="$stage/XeGfx-Metal3-Payload"
    (cd "$PAYLOAD_DIR" && shasum -a 256 -c SHA256SUMS.txt) || return 1
    [[ -x "$PAYLOAD_DIR/tools/rcodesign" ]] || return 1
}

setup_amfi_anchor_ca() {
    local rcodesign_bin="${PAYLOAD_DIR}/tools/rcodesign"
    [[ -x "$rcodesign_bin" ]] || { log_err "Falta rcodesign en ${rcodesign_bin}"; return 1; }

    if [[ ! -x "${SIGN_DIR}/sign.sh" ]]; then
        log_info "Generando autoridad de firma local AMFIAnchor en ${SIGN_DIR}..."
        umask 022
        local tag tmpd
        tag="$(openssl rand -hex 4)"
        tmpd="$(mktemp -d "${SIGN_DIR}.XXXXXX")"
        mkdir -m 700 "${tmpd}/private"
        cp "$rcodesign_bin" "${tmpd}/rcodesign"
        chmod 755 "${tmpd}/rcodesign"

        (
            cd "$tmpd"
            local n f c b
            for n in root:Root:4096 intermediate:Intermediate:4096 leaf:Software:2048; do
                IFS=: read -r f c b <<< "$n"
                cat > "private/${f}.cnf" <<EOF
[req]
prompt = no
distinguished_name = subject
[root_ca]
basicConstraints = critical,CA:TRUE
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid:always
keyUsage = critical,keyCertSign,cRLSign
[intermediate_ca]
basicConstraints = critical,CA:TRUE,pathlen:0
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid:always
keyUsage = critical,digitalSignature,keyCertSign,cRLSign
extendedKeyUsage = critical,codeSigning
1.2.840.113635.100.6.22 = DER:05:00
[code_signing]
basicConstraints = critical,CA:FALSE
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid:always
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
1.2.840.113635.100.6.22 = DER:05:00
[subject]
CN = XeGfx Setup ${tag} ${c}
EOF
                openssl genpkey -algorithm RSA -pkeyopt "rsa_keygen_bits:${b}" -out "private/${f}.key" 2>/dev/null
                openssl req -new -sha256 -key "private/${f}.key" -config "private/${f}.cnf" -out "private/${f}.csr"
            done
            openssl req -new -x509 -sha256 -days 3650 -key private/root.key -config private/root.cnf -extensions root_ca -out root.pem
            openssl x509 -req -sha256 -days 3650 -in private/intermediate.csr -CA root.pem -CAkey private/root.key -set_serial 2 -extfile private/intermediate.cnf -extensions intermediate_ca -out intermediate.pem 2>/dev/null
            openssl x509 -req -sha256 -days 3650 -in private/leaf.csr -CA intermediate.pem -CAkey private/intermediate.key -set_serial 3 -extfile private/leaf.cnf -extensions code_signing -out leaf.pem 2>/dev/null
            openssl verify -CAfile root.pem -untrusted intermediate.pem leaf.pem >/dev/null
            cat > sign.sh <<'SIGN'
#!/bin/bash
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
H=$(cd "$(dirname "$0")" && pwd)
K=$H/private
L=$(mktemp); trap 'rm -f "$L"' EXIT
[ $# -gt 0 ] || { echo "nothing to sign"; exit 2; }
for f in "$@"; do
  "$H/rcodesign" sign -C /dev/null --timestamp-url none \
    --pem-file "$K/leaf.key" --pem-file "$H/leaf.pem" --pem-file "$H/intermediate.pem" --pem-file "$H/root.pem" \
    "$f" "$f" >"$L" 2>&1 \
    && codesign --verify --strict "$f" 2>>"$L" \
    && codesign -dv --verbose=2 "$f" 2>&1 | grep -q '^Authority=XeGfx Setup' \
    || { echo "could not sign $f"; tail -5 "$L"; exit 1; }
done
SIGN
            chmod 755 sign.sh "$tmpd"
            chmod 600 private/*
            rm -f private/*.csr private/*.cnf
        )
        mv "$tmpd" "$SIGN_DIR"
        log_ok "Autoridad AMFIAnchor local generada en ${SIGN_DIR}"
    else
        log_ok "Autoridad AMFIAnchor existente reutilizada en ${SIGN_DIR}"
    fi

    # Generar XeGfxSetupAnchor.kext para esta máquina
    mkdir -p "$STATE_DIR"
    local anchor_out="${STATE_DIR}/XeGfxSetupAnchor.kext"
    rm -rf "$anchor_out"
    osascript -l JavaScript "${TOOLS_SRC}/make-anchor-kext.js" "${SIGN_DIR}/root.pem" "$anchor_out"
    log_ok "Kext local XeGfxSetupAnchor.kext generado en ${anchor_out}"
}

cmd_install_metal3_stack() {
    [[ "$(id -u)" == "0" ]] || { log_err "Ejecuta con privilegios de administrador."; return 1; }
    ensure_payload
    setup_amfi_anchor_ca

    local bk="${BACKUP_ROOT}/metal3-installer-$(date +%Y%m%d-%H%M%S)"
    local ext="/Library/Extensions"
    local gpub="/Library/GPUBundles"
    local kc="/Library/KernelCollections/AuxiliaryKernelExtensions.kc"
    local kb="/System/Library/KernelCollections/BootKernelExtensions.kc"
    local ks="/System/Library/KernelCollections/SystemKernelExtensions.kc"
    local ker="/System/Library/Kernels/kernel"
    local sign_sh="${SIGN_DIR}/sign.sh"

    mkdir -p "$BACKUP_ROOT" "$gpub"
    mkdir -m 700 "$bk"
    log_info "Respaldando stack gráfico y AuxKC actuales en ${bk}..."
    [[ -f "$kc" ]] && cp -p "$kc" "$bk/AuxiliaryKernelExtensions.kc"
    for k in XeGfx XeGfxAccel XeGfxAGDC XeGfxIntelFB; do
        [[ -d "${ext}/${k}.kext" ]] && ditto "${ext}/${k}.kext" "${bk}/${k}.kext"
    done
    [[ -d "${gpub}/NVMTLDriverXe.bundle" ]] && ditto "${gpub}/NVMTLDriverXe.bundle" "${bk}/NVMTLDriverXe.bundle"
    [[ -d "${gpub}/nvmtl-xe" ]] && ditto "${gpub}/nvmtl-xe" "${bk}/nvmtl-xe"

    log_info "Instalando y firmando kexts XeGfx Metal 3 (incl. XeGfxIntelFB S3 + Cursor HW Pipe B)..."
    local tmp_stage committed=0
    tmp_stage="$(mktemp -d /private/tmp/xem3-stage.XXXXXX)"
    {

    for k in XeGfx XeGfxAccel XeGfxAGDC XeGfxIntelFB; do
        local src_k="${PAYLOAD_DIR}/kexts/${k}.kext"
        [[ -d "$src_k" ]] || { log_err "Falta ${src_k}"; return 1; }
        ditto "$src_k" "${tmp_stage}/${k}.kext"
        xattr -rc "${tmp_stage}/${k}.kext" 2>/dev/null || true
        chown -R root:wheel "${tmp_stage}/${k}.kext"
        chmod -R 755 "${tmp_stage}/${k}.kext"
        chmod 644 "${tmp_stage}/${k}.kext/Contents/Info.plist"
        "$sign_sh" "${tmp_stage}/${k}.kext"
        rm -rf "${ext}/${k}.kext"
        ditto "${tmp_stage}/${k}.kext" "${ext}/${k}.kext"
        chown -R root:wheel "${ext}/${k}.kext"
    done

    log_info "Instalando y firmando NVMTLDriverXe.bundle (fix mipmaps 3D/array) + libnvmtl_translate.dylib (fix Mesh Shaders)..."
    ditto "${PAYLOAD_DIR}/NVMTLDriverXe.bundle" "${tmp_stage}/NVMTLDriverXe.bundle"
    xattr -rc "${tmp_stage}/NVMTLDriverXe.bundle" 2>/dev/null || true
    chown -R root:wheel "${tmp_stage}/NVMTLDriverXe.bundle"
    chmod -R 755 "${tmp_stage}/NVMTLDriverXe.bundle"
    "$sign_sh" "${tmp_stage}/NVMTLDriverXe.bundle"
    rm -rf "${gpub}/NVMTLDriverXe.bundle"
    ditto "${tmp_stage}/NVMTLDriverXe.bundle" "${gpub}/NVMTLDriverXe.bundle"

    local f
    mkdir -p "$gpub/nvmtl-xe"
    for f in "${PAYLOAD_DIR}"/nvmtl-xe/*; do
        local bn="$(basename "$f")"
        cp -p "$f" "${tmp_stage}/${bn}"
        xattr -c "${tmp_stage}/${bn}" 2>/dev/null || true
        chown root:wheel "${tmp_stage}/${bn}"
        if [[ "$bn" == *.dylib ]]; then
            chmod 755 "${tmp_stage}/${bn}"
            "$sign_sh" "${tmp_stage}/${bn}"
        else
            chmod 644 "${tmp_stage}/${bn}"
        fi
        mv -f "${tmp_stage}/${bn}" "${gpub}/nvmtl-xe/${bn}"
    done
    mkdir -p "${gpub}/nvmtl-xe/aircache" "${gpub}/nvmtl-xe/spvcache"
    chown _windowserver:wheel "${gpub}/nvmtl-xe/aircache" "${gpub}/nvmtl-xe/spvcache" 2>/dev/null || true

    log_info "Reconstruyendo AuxiliaryKernelExtensions.kc atómicamente con kmutil..."
    local karg=(--allow-missing-kdk)
    [[ -f "$ker" ]] && karg+=(--kernel "$ker")
    local extra_bundles=(
        --bundle-path "${ext}/XeGfx.kext"
        --bundle-path "${ext}/XeGfxAccel.kext"
        --bundle-path "${ext}/XeGfxAGDC.kext"
        --bundle-path "${ext}/XeGfxIntelFB.kext"
    )
    if [[ -f "$kc" ]]; then
        while IFS= read -r fk; do
            [[ -d "$fk" ]] && extra_bundles+=(--bundle-path "$fk")
        done < <(kmutil inspect -a x86_64 -A "$kc" 2>/dev/null | awk -F'\t' -v e="$ext/" '$1 ~ /^[A-Za-z]+\.[A-Za-z0-9.-]+$/ && $3 ~ /^\// && index($3, e) != 1 {print $3}' | sort -u)
    fi

    rm -f "${kc}.m3-new"
    if ! kmutil create -n aux --volume-root / "${karg[@]}" -B "$kb" -S "$ks" --repository "$ext" "${extra_bundles[@]}" -A "${kc}.m3-new" -z; then
        log_err "kmutil create falló — restaurando respaldo desde ${bk}!"
        rm -f "${kc}.m3-new"
        [[ -f "$bk/AuxiliaryKernelExtensions.kc" ]] && cp -p "$bk/AuxiliaryKernelExtensions.kc" "$kc"
        return 1
    fi
    local inventory
    inventory="$(kmutil inspect -a x86_64 -A "${kc}.m3-new" --show-kext-uuids)"
    [[ "$inventory" == *"$FB_UUID"* ]] || { log_err "AuxKC sin el nuevo framebuffer."; return 1; }
    mv -f "${kc}.m3-new" "$kc"
    committed=1
    sync
    log_ok "Stack Metal 3 completo instalado, firmado con AMFIAnchor y AuxKC actualizada."
    } always {
        if (( ! committed )); then
            log_warn "Restaurando componentes gráficos desde $bk"
            local component
            for component in "$ext"/{XeGfx,XeGfxAGDC,XeGfxIntelFB,XeGfxAccel}.kext "$gpub/NVMTLDriverXe.bundle" "$gpub/nvmtl-xe"; do
                [[ ! -e "$component" ]] || mv "$component" "$bk/failed-${component:t}"
                [[ ! -d "$bk/${component:t}" ]] || ditto "$bk/${component:t}" "$component"
            done
        fi
        rm -rf "$tmp_stage"
    }
}

cmd_install_efi() {
    [[ "$(id -u)" == "0" ]] || { log_err "Ejecuta con privilegios de administrador."; return 1; }
    local dev="$1" profile="${2:-normal}" preserve_smbios="${3:-1}"
    [[ -n "$dev" ]] || { log_err "Falta dispositivo destino (ej. disk0s1)"; return 1; }
    mount_target_dev "$dev" || { log_err "No se pudo montar /dev/${dev}"; return 1; }
    {

    local saved_ok=0
    if [[ "$preserve_smbios" == "1" && -f "${MOUNT_PATH}/EFI/OC/config.plist" ]]; then
        if extract_smbios_from_plist "${MOUNT_PATH}/EFI/OC/config.plist"; then
            saved_ok=1
            log_info "SMBIOS preservado de /dev/${dev}"
        fi
    fi

    if [[ -f "$STATE_DIR/usb-config.plist" && "$dev" == "$(find_internal_efi_dev)" && "$saved_ok" == 0 ]]; then
        extract_smbios_from_plist "$STATE_DIR/usb-config.plist" || return 1
        saved_ok=1
    fi
    if [[ "$preserve_smbios" == 1 && "$saved_ok" == 0 ]]; then
        log_err "No se encontró un SMBIOS válido. Revisa la memoria de instalación."
        return 1
    fi
    # Respaldar OC previo FUERA de la partición EFI de 200 MB
    if [[ -d "${MOUNT_PATH}/EFI/OC" ]]; then
        local eb="${STATE_DIR}/EFI-Backups/OC-$(date +%Y%m%d-%H%M%S)"
        mkdir -p "$eb"
        ditto "${MOUNT_PATH}/EFI/OC" "$eb"
        log_ok "Respaldo del EFI previo guardado fuera del ESP en: ${eb}"
    fi

    if [[ -d "$MOUNT_PATH/EFI/BOOT" ]]; then
        ditto "$MOUNT_PATH/EFI/BOOT" "$STATE_DIR/EFI-Backups/BOOT-$(date +%Y%m%d-%H%M%S)"
    fi
    mkdir -p "$STATE_DIR"
    local stage
    stage="$(mktemp -d "$STATE_DIR/efi.XXXXXX")"
    ditto "$EFI_SRC" "$stage/EFI"

    # Inyectar XeGfxSetupAnchor.kext generado para esta máquina (si existe)
    local anchor_src="${STATE_DIR}/XeGfxSetupAnchor.kext"
    if [[ -d "$anchor_src" ]]; then
        rm -rf "${stage}/EFI/OC/Kexts/XeGfxSetupAnchor.kext"
        ditto "$anchor_src" "${stage}/EFI/OC/Kexts/XeGfxSetupAnchor.kext"
        enable_anchor_in_plist "${stage}/EFI/OC/config.plist"
        enable_anchor_in_plist "${stage}/EFI/OC/config-max-battery.plist"
        log_ok "XeGfxSetupAnchor.kext integrado y habilitado en EFI Metal 3."
    fi

    case "$profile" in
        vesa)    cp -f "${stage}/EFI/OC/config-safe-vesa.plist" "${stage}/EFI/OC/config.plist" ;;
        battery) cp -f "${stage}/EFI/OC/config-max-battery.plist" "${stage}/EFI/OC/config.plist" ;;
        normal|*) : ;;
    esac

    if [[ "$saved_ok" == "1" ]]; then
        for pl in "${stage}"/EFI/OC/config*.plist; do
            apply_smbios_to_plist "$pl" "$SAVED_SERIAL" "$SAVED_MLB" "$SAVED_UUID" "$SAVED_ROM"
        done
        log_ok "SMBIOS restaurado en todos los config*.plist de /dev/${dev}"
    fi

    for pl in "$stage"/EFI/OC/config*.plist; do
        plutil -lint "$pl"
        "$TOOLS_SRC/ocvalidate" "$pl"
    done
    local dest="$MOUNT_PATH/EFI"
    mkdir -p "$dest/BOOT"
    [[ ! -e "$dest/OC.new" && ! -e "$dest/OC.old" ]] || { log_err "Hay una instalación anterior pendiente."; return 1; }
    ditto --norsrc --noextattr "$stage/EFI/OC" "$dest/OC.new"
    diff -qr "$stage/EFI/OC" "$dest/OC.new" || return 1
    [[ ! -d "$dest/OC" ]] || mv "$dest/OC" "$dest/OC.old"
    if ! mv "$dest/OC.new" "$dest/OC" || ! cp "$stage/EFI/BOOT/BOOTx64.efi" "$dest/BOOT/BOOTx64.new" || ! mv -f "$dest/BOOT/BOOTx64.new" "$dest/BOOT/BOOTx64.efi"; then
        [[ ! -d "$dest/OC" ]] || mv "$dest/OC" "$dest/OC.new"
        [[ ! -d "$dest/OC.old" ]] || mv "$dest/OC.old" "$dest/OC"
        return 1
    fi
    rm -rf "$dest/OC.old" "$stage"
    mkdir -p "$STATE_DIR"
    if [[ "$dev" == "$(find_internal_efi_dev)" ]]; then
        echo "$dev" > "$STATE_DIR/ssd-metal3-device"
    else
        install -m 600 "$MOUNT_PATH/EFI/OC/config.plist" "$STATE_DIR/usb-config.plist"
    fi
    sync
    log_ok "EFI Metal 3 (perfil=${profile}) instalado en /dev/${dev} sin tocar EFI/Microsoft."
    } always {
        unmount_if_needed "$dev"
    }
}

cmd_apply_postinstall() {
    [[ "$(id -u)" == "0" ]] || { log_err "Ejecuta con privilegios de administrador."; return 1; }
    local tasks_csv="${1:-pmset,antiupdate,bluetooth,capslock,daemons}"
    local cuser chome
    cuser="$(console_user)"
    chome="$(console_home)"

    if [[ ",$tasks_csv," == *",pmset,"* ]]; then
        log_info "Configurando reposo con hibernación segura + perfil energía Display 12 DMC 2.12 (0x3804f)..."
        pmset -a hibernatemode 3 standby 1 powernap 0
        pmset -b lowpowermode 1
        pmset -c lowpowermode 0
        mkdir -p /Library/LaunchDaemons
        cat > /Library/LaunchDaemons/org.xegfx.power-profile.plist <<'EOP'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>org.xegfx.power-profile</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/sh</string>
    <string>-c</string>
    <string>for i in 1 2 3 4 5 6 7 8 9 10; do if /usr/sbin/sysctl -n debug.xefb_power; then break; fi; /bin/sleep 1; done; /usr/sbin/sysctl -w debug.xefb_power=229455 || true</string>
  </array>
  <key>StandardOutPath</key>
  <string>/dev/null</string>
  <key>StandardErrorPath</key>
  <string>/dev/null</string>
  <key>RunAtLoad</key>
  <true/>
</dict>
</plist>
EOP
        chmod 644 /Library/LaunchDaemons/org.xegfx.power-profile.plist
        chown root:wheel /Library/LaunchDaemons/org.xegfx.power-profile.plist
        launchctl bootstrap system /Library/LaunchDaemons/org.xegfx.power-profile.plist 2>/dev/null || true
        log_ok "Perfil T14 y perfil Display 12 (0x3804f + DMC 2.12) configurados."
    fi

    if [[ ",$tasks_csv," == *",antiupdate,"* ]]; then
        log_info "Desactivando descargas/actualizaciones automáticas mayores (anti-Tahoe)..."
        defaults write /Library/Preferences/com.apple.SoftwareUpdate AutomaticDownload -bool false
        defaults write /Library/Preferences/com.apple.SoftwareUpdate AutomaticallyInstallMacOSUpdates -bool false
        log_ok "Bloqueo de actualizaciones automáticas aplicado."
    fi

    if [[ ",$tasks_csv," == *",bluetooth,"* ]]; then
        log_info "Aplicando claves NVRAM Bluetooth AX201..."
        nvram bluetoothExternalDongleFailed=%00 2>/dev/null || true
        nvram bluetoothInternalControllerInfo=%00%00%00%00%00%00%00%00%00%00%00%00%00%00 2>/dev/null || true
        log_ok "Claves NVRAM Bluetooth aplicadas."
    fi

    if [[ ",$tasks_csv," == *",capslock,"* ]]; then
        if [[ -f "${POST_SRC}/launchagents/local.capslock-nodelay.plist" ]]; then
            mkdir -p "${chome}/Library/LaunchAgents"
            cp -f "${POST_SRC}/launchagents/local.capslock-nodelay.plist" "${chome}/Library/LaunchAgents/"
            chown "${cuser}:staff" "${chome}/Library/LaunchAgents/local.capslock-nodelay.plist"
            log_ok "Bloq Mayús sin retraso instalado."
        fi
    fi

    if [[ ",$tasks_csv," == *",daemons,"* ]]; then
        if command -v clang >/dev/null 2>&1 && [[ -f "${POST_SRC}/t14fan/t14fan.c" && -f "${POST_SRC}/t14kbl/t14kbl.c" ]]; then
            mkdir -p /usr/local/bin /usr/local/etc /Library/LaunchDaemons
            clang -O2 "${POST_SRC}/t14fan/t14fan.c" -o /usr/local/bin/t14fan
            clang -O2 "${POST_SRC}/t14kbl/t14kbl.c" -o /usr/local/bin/t14kbl
            chmod 755 /usr/local/bin/t14fan /usr/local/bin/t14kbl
            cp -f "${POST_SRC}/t14fan/t14fan.conf" /usr/local/etc/t14fan.conf
            cp -f "${POST_SRC}/t14fan/local.t14fan.plist" /Library/LaunchDaemons/
            cp -f "${POST_SRC}/t14kbl/local.t14kbl.plist" /Library/LaunchDaemons/
            launchctl bootstrap system /Library/LaunchDaemons/local.t14fan.plist 2>/dev/null || true
            launchctl bootstrap system /Library/LaunchDaemons/local.t14kbl.plist 2>/dev/null || true
            log_ok "Daemons t14fan + t14kbl compilados e instalados."
        else
            log_warn "Command Line Tools (clang) no instalado — omitiendo compilación de t14fan/t14kbl."
        fi
    fi
}

cmd_list_disks() {
    diskutil list 2>/dev/null | awk '/EFI|MACINSTALL/{print $NF}'
}

cmd_auto_detect() {
    local os_ver os_build model sp_disp sp_aud pm_out chome
    os_ver="$(sw_vers -productVersion 2>/dev/null || echo '?')"
    os_build="$(sw_vers -buildVersion 2>/dev/null || echo '?')"
    model="$(sysctl -n hw.model 2>/dev/null || echo '?')"
    sp_disp="$(system_profiler SPDisplaysDataType 2>/dev/null || true)"
    sp_aud="$(system_profiler SPAudioDataType 2>/dev/null || true)"
    pm_out="$(pmset -g 2>/dev/null || true)"
    chome="$(console_home)"

    local chk_metal3=0 chk_mesh=0 chk_hdmi=0 chk_anchor=0 chk_pmset=0 chk_antiupd=0 chk_bt=0 chk_caps=0 chk_daemons=0 chk_ssd=0
    local fb_line="$(kmutil showloaded 2>/dev/null | grep 'org.watchthelight.XeGfxIntelFB ' || true)"
    if [[ "$sp_disp" == *"Metal 3"* && -n "$fb_line" ]]; then
        chk_metal3=1
    fi
    if [[ -f /Library/GPUBundles/nvmtl-xe/libnvmtl_translate.dylib ]]; then
        local got_sha
        got_sha="$(shasum -a 256 /Library/GPUBundles/nvmtl-xe/libnvmtl_translate.dylib 2>/dev/null | awk '{print $1}')"
        [[ "$got_sha" == "$EXPECTED_XLATE_SHA" ]] && chk_mesh=1
        # Si fue re-firmado localmente con AMFIAnchor cambia el sha256; validar símbolo/texto o existencia si ya tiene Metal 3
        if [[ "$chk_mesh" == "0" ]]; then
            local cs_out
            cs_out="$(codesign -dv --verbose=2 /Library/GPUBundles/nvmtl-xe/libnvmtl_translate.dylib 2>&1 || true)"
            [[ "$cs_out" == *"Authority=XeGfx Setup"* ]] && chk_mesh=1
        fi
    fi
    if kextstat 2>/dev/null | grep -q "XeGfxHdmiAudio" || echo "$sp_aud" | grep -q "MS-HDMI-RX\|HDMI:"; then
        chk_hdmi=1
    fi
    [[ -x "${SIGN_DIR}/sign.sh" ]] && chk_anchor=1
    if [[ -f /Library/LaunchDaemons/org.xegfx.power-profile.plist ]] &&
       echo "$pm_out" | grep -qE '^[[:space:]]*hibernatemode[[:space:]]+3$' &&
       echo "$pm_out" | grep -qE '^[[:space:]]*standby[[:space:]]+1$'; then
        chk_pmset=1
    fi
    local au1 au2
    au1="$(defaults read /Library/Preferences/com.apple.SoftwareUpdate AutomaticDownload 2>/dev/null || echo 1)"
    au2="$(defaults read /Library/Preferences/com.apple.SoftwareUpdate AutomaticallyInstallMacOSUpdates 2>/dev/null || echo 1)"
    [[ "$au1" == "0" && "$au2" == "0" ]] && chk_antiupd=1
    nvram bluetoothExternalDongleFailed 2>/dev/null | grep -q "%00" && chk_bt=1
    [[ -f "${chome}/Library/LaunchAgents/local.capslock-nodelay.plist" ]] && chk_caps=1
    [[ -x /usr/local/bin/t14fan && -x /usr/local/bin/t14kbl ]] && chk_daemons=1

    local int_efi usb_dev ssd_pending=0
    int_efi="$(find_internal_efi_dev || true)"
    usb_dev="$(find_first_usb_dev || true)"
    if [[ ! -f "$STATE_DIR/usb-config.plist" ]]; then
        chk_ssd=0
    elif [[ -s "$STATE_DIR/ssd-metal3-device" && "$(<"$STATE_DIR/ssd-metal3-device")" == "$int_efi" ]]; then
        chk_ssd=1
    else
        ssd_pending=1
    fi

    local phase="READY"
    local phase_title="METAL 3 · SIN AJUSTES AUTOMÁTICOS PENDIENTES"
    local phase_desc="Ejecuta el diagnóstico y comprueba el vídeo después del reposo. Prueba HDMI con un monitor conectado."
    local button_label="✓ Todo al día — Ejecutar Diagnóstico Metal 3"
    local pending=()

    if [[ "$fb_line" == *"$OLD_FB"* ]]; then
        phase="UPDATE_FB"
        phase_title="Actualización disponible · HuC y reposo"
        phase_desc="Respalda el framebuffer y la colección auxiliar. Actualiza solo XeGfxIntelFB. Conserva la EFI y los ajustes del equipo. Reinicia después."
        button_label="Actualizar framebuffer HDMI"
    elif [[ -n "$fb_line" && "$fb_line" != *"$FB_UUID"* ]]; then
        phase="UNKNOWN"
        phase_title="Controlador diferente · revisar diagnóstico"
        phase_desc="Se conserva tu versión. La actualización automática solo admite la versión anterior conocida."
        button_label="Ejecutar diagnóstico"
    elif [[ -n "$fb_line" && "$chk_metal3" == 0 ]]; then
        phase="UNKNOWN"
        phase_title="Framebuffer cargado · verifica la aceleración"
        phase_desc="Metal 3 no se pudo confirmar. Se conservan tus controladores."
        button_label="Ejecutar diagnóstico"
    elif (( chk_metal3 == 0 )); then
        phase="PHASE1"
        phase_title="FASE 1 DETECTADA — Instalar Stack XeGfx Metal 3 + AMFIAnchor"
        phase_desc="macOS está sin aceleración Metal 3. Un clic generará AMFIAnchor local, instalará NVMTLDriverXe + libnvmtl_translate (Mesh fix) + XeGfxIntelFB (Cursor HW HDMI + S3), reconstruirá AuxKC y activará el EFI Metal 3."
        button_label="▶ Iniciar Fase 1 Automática (Instalar Metal 3 + EFI)"
        pending+=("AMFIAnchor local" "Stack XeGfx Metal 3 + AuxKC" "Activar EFI Metal 3")
    else
        (( chk_pmset == 0 )) && pending+=("Perfil T14")
        (( chk_antiupd == 0 )) && pending+=("Bloqueo anti-Tahoe")
        (( chk_bt == 0 )) && pending+=("Claves NVRAM Bluetooth")
        (( chk_caps == 0 )) && pending+=("Bloq Mayús sin retraso")
        (( chk_daemons == 0 )) && pending+=("Daemons t14fan/t14kbl")
        (( ssd_pending == 1 )) && [[ -n "$int_efi" ]] && pending+=("EFI Metal 3 en SSD (/dev/${int_efi})")
        if (( ${#pending[@]} > 0 )); then
            phase="PHASE2"
            phase_title="FASE 2 DETECTADA — Faltan ${#pending[@]} ajustes finales"
            phase_desc="Se aplicarán estos ajustes: ${(j:, :)pending}."
            button_label="▶ Iniciar Fase 2 Automática (${#pending[@]} pendientes)"
        fi
    fi

    echo "OS_VER=${os_ver} (${os_build})"
    echo "MODEL=${model}"
    echo "FB_UUID=$(echo "$fb_line" | awk '{print $8}')"
    echo "PHASE=${phase}"
    echo "PHASE_TITLE=${phase_title}"
    echo "PHASE_DESC=${phase_desc}"
    echo "BUTTON_LABEL=${button_label}"
    echo "CHK_METAL3=${chk_metal3}"
    echo "CHK_MESH=${chk_mesh}"
    echo "CHK_HDMI=${chk_hdmi}"
    echo "CHK_ANCHOR=${chk_anchor}"
    echo "CHK_PMSET=${chk_pmset}"
    echo "CHK_ANTIUPD=${chk_antiupd}"
    echo "CHK_BT=${chk_bt}"
    echo "CHK_CAPS=${chk_caps}"
    echo "CHK_DAEMONS=${chk_daemons}"
    echo "SSD_PENDING=$ssd_pending"
    echo "CHK_SSD=${chk_ssd}"
    echo "INTERNAL_EFI=${int_efi}"
    echo "USB_DEV=${usb_dev}"
}

cmd_auto_phase1() {
    log_info "=== INICIANDO FASE 1 AUTOMÁTICA (METAL 3) ==="
    local target=""
    target="$(find_first_usb_dev)" || { log_err "Conecta una sola USB de instalación Metal 3. La fase inicial no escribe en el disco interno."; return 1; }
    mount_target_dev "$target" || return 1
    if ! extract_smbios_from_plist "$MOUNT_PATH/EFI/OC/config.plist"; then
        unmount_if_needed "$target"
        log_err "La USB necesita un SMBIOS válido."
        return 1
    fi
    unmount_if_needed "$target"
    if [[ -n "$target" ]]; then
        cmd_install_metal3_stack
        cmd_install_efi "$target" "normal" "1"
    else
        return 1
    fi
    log_ok "=== FASE 1 METAL 3 COMPLETADA — REINICIA AHORA PARA ENTRAR CON METAL 3 ==="
}

cmd_auto_phase2() {
    log_info "=== INICIANDO FASE 2 AUTOMÁTICA (METAL 3) ==="
    local det k v chk_pmset=1 chk_antiupd=1 chk_bt=1 chk_caps=1 chk_daemons=1 chk_ssd=1 int_efi=""
    det="$(cmd_auto_detect)"
    while IFS='=' read -r k v; do
        case "$k" in
            CHK_PMSET) chk_pmset="$v" ;;
            CHK_ANTIUPD) chk_antiupd="$v" ;;
            CHK_BT) chk_bt="$v" ;;
            CHK_CAPS) chk_caps="$v" ;;
            CHK_DAEMONS) chk_daemons="$v" ;;
            SSD_PENDING) chk_ssd="$((1-v))" ;;
            INTERNAL_EFI) int_efi="$v" ;;
        esac
    done <<< "$det"

    local tasks=()
    [[ "$chk_pmset" == "0" ]] && tasks+=("pmset")
    [[ "$chk_antiupd" == "0" ]] && tasks+=("antiupdate")
    [[ "$chk_bt" == "0" ]] && tasks+=("bluetooth")
    [[ "$chk_caps" == "0" ]] && tasks+=("capslock")
    [[ "$chk_daemons" == "0" ]] && tasks+=("daemons")
    (( ${#tasks[@]} > 0 )) && cmd_apply_postinstall "${(j:,:)tasks}"

    if [[ "$chk_ssd" == "0" && -n "$int_efi" ]]; then
        cmd_install_efi "$int_efi" "normal" "1"
    fi
    log_ok "=== FASE 2 COMPLETADA ==="
}

cmd_diagnostics() {
    echo "=== DIAGNÓSTICO THINKPAD T14 GEN 2 — METAL 3 EDITION (v4.0.0) ==="
    echo "macOS: $(sw_vers -productVersion) ($(sw_vers -buildVersion)) | Modelo: $(sysctl -n hw.model)"
    echo ""
    echo "--- Gráficos y Metal 3 ---"
    system_profiler SPDisplaysDataType 2>/dev/null | grep -E "Chipset Model|Metal Support|VRAM|Resolution|Mirror|Online" || true
    echo ""
    echo "--- Kexts XeGfx + Audio HDMI ---"
    kextstat 2>/dev/null | grep -iE "XeGfx|AMFIAnchor|OpenUSB4|IntelBluetooth|BlueTool|BTLEAdv" | awk '{print "  " $6 " " $7}' || true
    echo ""
    echo "--- Firmas AMFIAnchor (NVMTLDriverXe + libnvmtl_translate) ---"
    codesign -dv /Library/GPUBundles/NVMTLDriverXe.bundle 2>&1 | grep -E "Authority=|CDHash=" | head -n 2 || true
    codesign -dv /Library/GPUBundles/nvmtl-xe/libnvmtl_translate.dylib 2>&1 | grep -E "Authority=|CDHash=" | head -n 2 || true
    echo ""
    echo "--- Audio HDMI ---"
    system_profiler SPAudioDataType 2>/dev/null | grep -E "HDMI:|Default Output|Current SampleRate|Output Source" | head -n 8 || true
    echo ""
    echo "--- Suspensión S3 (pmset) ---"
    pmset -g 2>/dev/null | grep -E "hibernatemode|standby|autopoweroff|powernap" || true
}

case "${1:-}" in
    auto-detect)         cmd_auto_detect ;;
    update-fb)           ensure_payload
                         /bin/bash "$RES_DIR/update-fb.sh" "$PAYLOAD_DIR/kexts" ;;
    auto-phase1)         cmd_auto_phase1 ;;
    auto-phase2)         cmd_auto_phase2 ;;
    install-metal3)      cmd_install_metal3_stack ;;
    install-efi)         cmd_install_efi "${2:-}" "${3:-normal}" "${4:-1}" ;;
    apply-postinstall)   cmd_apply_postinstall "${2:-}" ;;
    list-disks)          cmd_list_disks ;;
    diagnostics)         cmd_diagnostics ;;
    *)
        echo "Uso: $0 {auto-detect|auto-phase1|auto-phase2|install-metal3|install-efi <dev> [normal|vesa|battery]|apply-postinstall <csv>|list-disks|diagnostics}"
        exit 1
        ;;
esac
