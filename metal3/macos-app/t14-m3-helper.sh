#!/bin/zsh
# ==============================================================================
#  t14-m3-helper.sh — Instalador Post-Instalación ThinkPad T14 Gen 2 (Metal 3)
#  Intel Xe Metal 3 + Cursor HW HDMI Pipe B + Audio HDMI + S3 + AMFIAnchor
# ==============================================================================
set -euo pipefail
export PATH="/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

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

read_plist_rom_hex() {
    python3 - "$1" <<'PY' 2>/dev/null || true
import plistlib, sys
with open(sys.argv[1], "rb") as f:
    p = plistlib.load(f)
rom = p.get("PlatformInfo", {}).get("Generic", {}).get("ROM", b"")
if isinstance(rom, (bytes, bytearray)) and len(rom) == 6:
    print(rom.hex().upper())
PY
}

extract_smbios_from_plist() {
    local pl="$1"
    SAVED_SERIAL="$(read_plist_str "$pl" "PlatformInfo:Generic:SystemSerialNumber")"
    SAVED_MLB="$(read_plist_str "$pl" "PlatformInfo:Generic:MLB")"
    SAVED_UUID="$(read_plist_str "$pl" "PlatformInfo:Generic:SystemUUID")"
    SAVED_ROM_HEX="$(read_plist_rom_hex "$pl")"
    if is_placeholder_serial "$SAVED_SERIAL" || [[ "${#SAVED_MLB}" -lt 15 || "${#SAVED_UUID}" -lt 32 ]]; then
        return 1
    fi
    return 0
}

apply_smbios_to_plist() {
    local pl="$1" ser="$2" mlb="$3" uuid="$4" rom_hex="${5:-}"
    /usr/libexec/PlistBuddy -c "Set :PlatformInfo:Generic:SystemSerialNumber ${ser}" "$pl" 2>/dev/null || true
    /usr/libexec/PlistBuddy -c "Set :PlatformInfo:Generic:MLB ${mlb}" "$pl" 2>/dev/null || true
    /usr/libexec/PlistBuddy -c "Set :PlatformInfo:Generic:SystemUUID ${uuid}" "$pl" 2>/dev/null || true
    if [[ "${#rom_hex}" == "12" ]]; then
        python3 - "$pl" "$rom_hex" <<'PY' 2>/dev/null || true
import plistlib, sys
with open(sys.argv[1], "rb") as f:
    p = plistlib.load(f)
p["PlatformInfo"]["Generic"]["ROM"] = bytes.fromhex(sys.argv[2])
with open(sys.argv[1], "wb") as f:
    plistlib.dump(p, f)
PY
    fi
}

enable_anchor_in_plist() {
    local pl="$1"
    python3 - "$pl" <<'PY' 2>/dev/null || true
import plistlib, sys
with open(sys.argv[1], "rb") as f:
    p = plistlib.load(f)
for k in p.get("Kernel", {}).get("Add", []):
    if k.get("BundlePath") == "XeGfxSetupAnchor.kext":
        k["Enabled"] = True
with open(sys.argv[1], "wb") as f:
    plistlib.dump(p, f)
PY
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
    diskutil list internal 2>/dev/null | awk '/EFI/{print $NF; exit}' || true
}

find_first_usb_dev() {
    local d
    for d in $(diskutil list external 2>/dev/null | awk '/EFI|MACINSTALL|Windows_FAT_32/{print $NF}'); do
        if mount_target_dev "$d" 2>/dev/null; then
            if [[ -d "${MOUNT_PATH}/EFI/OC" ]]; then
                unmount_if_needed "$d"
                echo "$d"
                return 0
            fi
            unmount_if_needed "$d"
        fi
    done
    return 1
}

find_payload_dir() {
    local cand
    for cand in \
        "${APP_PARENT}/XeGfx-Metal3-Payload" \
        "${RES_DIR}/XeGfx-Metal3-Payload" \
        /Volumes/*/XeGfx-Metal3-Payload \
        "${STATE_DIR}/XeGfx-Metal3-Payload"; do
        if [[ -d "$cand/kexts/XeGfxIntelFB.kext" && -d "$cand/NVMTLDriverXe.bundle" && -f "$cand/nvmtl-xe/libnvmtl_translate.dylib" ]]; then
            echo "$cand"
            return 0
        fi
    done
    return 1
}

ensure_payload() {
    local p
    if p="$(find_payload_dir)"; then
        log_ok "Drivers Metal 3 listos en: $p"
        PAYLOAD_DIR="$p"
        return 0
    fi
    # Buscar archivo integrado dentro de la propia .app (100% todo-en-uno offline)
    local arc=""
    for arc in \
        "${RES_DIR}/XeGfx-Metal3-Binaries.tar.xz" \
        "${RES_DIR}/XeGfx-Metal3-Binaries.tar.gz" \
        "${APP_PARENT}/XeGfx-Metal3-Binaries.tar.xz" \
        "${APP_PARENT}/XeGfx-Metal3-Binaries.tar.gz" \
        /Volumes/*/XeGfx-Metal3-Binaries.tar.xz \
        /Volumes/*/XeGfx-Metal3-Binaries.tar.gz; do
        [[ -f "$arc" ]] && break
        arc=""
    done
    if [[ -z "$arc" ]]; then
        log_err "No se encontró el paquete de drivers integrado dentro de la app. Descarga de nuevo ThinkPad-T14-Gen2-Metal3-Installer-macOS.dmg desde Releases."
        return 1
    fi
    mkdir -p "$STATE_DIR"
    log_info "Extrayendo drivers Metal 3 integrados (esto tarda unos segundos)..."
    rm -rf "${STATE_DIR}/XeGfx-Metal3-Payload"
    case "$arc" in
        *.tar.xz) tar -xJf "$arc" -C "$STATE_DIR" ;;
        *)        tar -xzf "$arc" -C "$STATE_DIR" ;;
    esac
    p="$(find_payload_dir)" || { log_err "El paquete extraído en ${STATE_DIR} está incompleto."; return 1; }
    PAYLOAD_DIR="$p"
    log_ok "Drivers Metal 3 listos en: $PAYLOAD_DIR"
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
    local ker="/Library/Kernels/kernel"
    local sign_sh="${SIGN_DIR}/sign.sh"

    mkdir -p "$bk" "$gpub/nvmtl-xe"
    log_info "Respaldando stack gráfico y AuxKC actuales en ${bk}..."
    [[ -f "$kc" ]] && cp -p "$kc" "$bk/AuxiliaryKernelExtensions.kc"
    for k in XeGfx XeGfxAccel XeGfxAGDC XeGfxIntelFB; do
        [[ -d "${ext}/${k}.kext" ]] && ditto "${ext}/${k}.kext" "${bk}/${k}.kext"
    done
    [[ -d "${gpub}/NVMTLDriverXe.bundle" ]] && ditto "${gpub}/NVMTLDriverXe.bundle" "${bk}/NVMTLDriverXe.bundle"
    [[ -d "${gpub}/nvmtl-xe" ]] && ditto "${gpub}/nvmtl-xe" "${bk}/nvmtl-xe"

    log_info "Instalando y firmando kexts XeGfx Metal 3 (incl. XeGfxIntelFB S3 + Cursor HW Pipe B)..."
    local tmp_stage
    tmp_stage="$(mktemp -d /private/tmp/xem3-stage.XXXXXX)"
    trap 'rm -rf "$tmp_stage"' RETURN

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
    mv -f "${kc}.m3-new" "$kc"
    sync
    log_ok "Stack Metal 3 completo instalado, firmado con AMFIAnchor y AuxKC actualizada."
}

cmd_install_efi() {
    [[ "$(id -u)" == "0" ]] || { log_err "Ejecuta con privilegios de administrador."; return 1; }
    local dev="$1" profile="${2:-normal}" preserve_smbios="${3:-1}"
    [[ -n "$dev" ]] || { log_err "Falta dispositivo destino (ej. disk0s1)"; return 1; }
    mount_target_dev "$dev" || { log_err "No se pudo montar /dev/${dev}"; return 1; }
    trap 'unmount_if_needed "$dev"' RETURN

    local saved_ok=0
    if [[ "$preserve_smbios" == "1" && -f "${MOUNT_PATH}/EFI/OC/config.plist" ]]; then
        if extract_smbios_from_plist "${MOUNT_PATH}/EFI/OC/config.plist"; then
            saved_ok=1
            log_info "SMBIOS preservado de /dev/${dev}: ${SAVED_SERIAL}"
        fi
    fi

    # Respaldar OC previo FUERA de la partición EFI de 200 MB
    if [[ -d "${MOUNT_PATH}/EFI/OC" ]]; then
        local eb="${STATE_DIR}/EFI-Backups/OC-$(date +%Y%m%d-%H%M%S)"
        mkdir -p "$eb"
        ditto "${MOUNT_PATH}/EFI/OC" "$eb"
        log_ok "Respaldo del EFI previo guardado fuera del ESP en: ${eb}"
    fi

    mkdir -p "${MOUNT_PATH}/EFI/BOOT"
    cp -f "${EFI_SRC}/BOOT/BOOTx64.efi" "${MOUNT_PATH}/EFI/BOOT/BOOTx64.efi"
    rm -rf "${MOUNT_PATH}/EFI/OC"
    ditto "${EFI_SRC}/OC" "${MOUNT_PATH}/EFI/OC"

    # Inyectar XeGfxSetupAnchor.kext generado para esta máquina (si existe)
    local anchor_src="${STATE_DIR}/XeGfxSetupAnchor.kext"
    if [[ -d "$anchor_src" ]]; then
        rm -rf "${MOUNT_PATH}/EFI/OC/Kexts/XeGfxSetupAnchor.kext"
        ditto "$anchor_src" "${MOUNT_PATH}/EFI/OC/Kexts/XeGfxSetupAnchor.kext"
        enable_anchor_in_plist "${MOUNT_PATH}/EFI/OC/config.plist"
        enable_anchor_in_plist "${MOUNT_PATH}/EFI/OC/config-max-battery.plist"
        log_ok "XeGfxSetupAnchor.kext integrado y habilitado en EFI Metal 3."
    fi

    case "$profile" in
        vesa)    cp -f "${MOUNT_PATH}/EFI/OC/config-safe-vesa.plist" "${MOUNT_PATH}/EFI/OC/config.plist" ;;
        battery) cp -f "${MOUNT_PATH}/EFI/OC/config-max-battery.plist" "${MOUNT_PATH}/EFI/OC/config.plist" ;;
        normal|*) : ;;
    esac

    if [[ "$saved_ok" == "1" ]]; then
        for pl in "${MOUNT_PATH}"/EFI/OC/config*.plist; do
            apply_smbios_to_plist "$pl" "$SAVED_SERIAL" "$SAVED_MLB" "$SAVED_UUID" "$SAVED_ROM_HEX"
        done
        log_ok "SMBIOS restaurado en todos los config*.plist de /dev/${dev}"
    fi

    mkdir -p "$STATE_DIR"
    shasum -a 256 "${MOUNT_PATH}/EFI/OC/Kexts/XeGfxHdmiAudio.kext/Contents/MacOS/XeGfxHdmiAudio" | awk '{print $1}' > "${STATE_DIR}/ssd-metal3-efi-sha256" 2>/dev/null || true
    sync
    log_ok "EFI Metal 3 (perfil=${profile}) instalado en /dev/${dev} sin tocar EFI/Microsoft."
}

cmd_apply_postinstall() {
    [[ "$(id -u)" == "0" ]] || { log_err "Ejecuta con privilegios de administrador."; return 1; }
    local tasks_csv="${1:-pmset,antiupdate,bluetooth,capslock,daemons}"
    local cuser chome
    cuser="$(console_user)"
    chome="$(console_home)"

    if [[ ",$tasks_csv," == *",pmset,"* ]]; then
        log_info "Configurando suspensión S3 pura + perfil energía Display 12 DMC 2.12 (0x3804f)..."
        pmset -a hibernatemode 0 standby 0 autopoweroff 0 powernap 0 tcpkeepalive 0 proximitywake 0 ttyskeepawake 0 2>/dev/null || true
        pmset -b lowpowermode 1 2>/dev/null || true
        pmset -c lowpowermode 0 2>/dev/null || true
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
        log_ok "S3 Sleep puro y perfil Display 12 (0x3804f + DMC 2.12) configurados."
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
    if echo "$sp_disp" | grep -q "Metal 3" && kextstat 2>/dev/null | grep -q "XeGfxIntelFB"; then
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
    echo "$pm_out" | grep -qE "hibernatemode[[:space:]]+0" && echo "$pm_out" | grep -qE "standby[[:space:]]+0" && chk_pmset=1
    local au1 au2
    au1="$(defaults read /Library/Preferences/com.apple.SoftwareUpdate AutomaticDownload 2>/dev/null || echo 1)"
    au2="$(defaults read /Library/Preferences/com.apple.SoftwareUpdate AutomaticallyInstallMacOSUpdates 2>/dev/null || echo 1)"
    [[ "$au1" == "0" && "$au2" == "0" ]] && chk_antiupd=1
    nvram bluetoothExternalDongleFailed 2>/dev/null | grep -q "%00" && chk_bt=1
    [[ -f "${chome}/Library/LaunchAgents/local.capslock-nodelay.plist" ]] && chk_caps=1
    [[ -x /usr/local/bin/t14fan && -x /usr/local/bin/t14kbl ]] && chk_daemons=1

    local int_efi usb_dev
    int_efi="$(find_internal_efi_dev || true)"
    usb_dev="$(find_first_usb_dev || true)"
    if (( chk_metal3 == 1 && chk_hdmi == 1 )) && [[ -z "$usb_dev" ]]; then
        chk_ssd=1
    elif [[ -f "${STATE_DIR}/ssd-metal3-efi-sha256" ]]; then
        chk_ssd=1
    fi

    local phase="READY"
    local phase_title="TODO INSTALADO — METAL 3 + HDMI + AUDIO + S3 AL DÍA"
    local phase_desc="Tu ThinkPad T14 Gen 2 tiene XeGfx Metal 3 (Object+Mesh Shaders), Cursor HW Pipe B, Audio HDMI v1.1.0 y S3 activos."
    local button_label="✓ Todo al día — Ejecutar Diagnóstico Metal 3"
    local pending=()

    if (( chk_metal3 == 0 )); then
        phase="PHASE1"
        phase_title="FASE 1 DETECTADA — Instalar Stack XeGfx Metal 3 + AMFIAnchor"
        phase_desc="macOS está sin aceleración Metal 3. Un clic generará AMFIAnchor local, instalará NVMTLDriverXe + libnvmtl_translate (Mesh fix) + XeGfxIntelFB (Cursor HW HDMI + S3), reconstruirá AuxKC y activará el EFI Metal 3."
        button_label="▶ Iniciar Fase 1 Automática (Instalar Metal 3 + EFI)"
        pending+=("AMFIAnchor local" "Stack XeGfx Metal 3 + AuxKC" "Activar EFI Metal 3")
    else
        (( chk_pmset == 0 )) && pending+=("S3 Sleep puro")
        (( chk_antiupd == 0 )) && pending+=("Bloqueo anti-Tahoe")
        (( chk_bt == 0 )) && pending+=("Claves NVRAM Bluetooth")
        (( chk_caps == 0 )) && pending+=("Bloq Mayús sin retraso")
        (( chk_daemons == 0 )) && pending+=("Daemons t14fan/t14kbl")
        (( chk_ssd == 0 )) && [[ -n "$int_efi" ]] && pending+=("EFI Metal 3 en SSD (/dev/${int_efi})")
        if (( ${#pending[@]} > 0 )); then
            phase="PHASE2"
            phase_title="FASE 2 DETECTADA — Faltan ${#pending[@]} ajustes finales"
            phase_desc="Metal 3 ya está activo. Un clic aplicará S3, ajustes ThinkPad y sincronizará el EFI Metal 3 en tu SSD interno sin tocar Windows."
            button_label="▶ Iniciar Fase 2 Automática (${#pending[@]} pendientes)"
        fi
    fi

    echo "OS_VER=${os_ver} (${os_build})"
    echo "MODEL=${model}"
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
    echo "CHK_SSD=${chk_ssd}"
    echo "INTERNAL_EFI=${int_efi}"
    echo "USB_DEV=${usb_dev}"
}

cmd_auto_phase1() {
    log_info "=== INICIANDO FASE 1 AUTOMÁTICA (METAL 3) ==="
    cmd_install_metal3_stack
    local target=""
    target="$(find_first_usb_dev || true)"
    [[ -z "$target" ]] && target="$(find_internal_efi_dev || true)"
    if [[ -n "$target" ]]; then
        cmd_install_efi "$target" "normal" "1"
    else
        log_warn "No se detectó disco EFI automáticamente; usa el Modo Manual para instalar el EFI Metal 3."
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
            CHK_SSD) chk_ssd="$v" ;;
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
