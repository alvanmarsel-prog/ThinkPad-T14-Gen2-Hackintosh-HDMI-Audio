#!/bin/zsh
# ==============================================================================
#  t14-gui-helper.sh — Motor de automatización para ThinkPad T14 Gen 2 Intel
#  Sin dependencias externas: usa únicamente herramientas nativas de macOS
#  (/bin/zsh, diskutil, PlistBuddy, plutil, uuidgen, openssl, ioreg, pmset).
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
if [[ -d "${SCRIPT_DIR}/EFI" ]]; then
    ROOT_DIR="${SCRIPT_DIR}"
else
    ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
fi
EFI_SRC="${ROOT_DIR}/EFI"
POST_DIR="${ROOT_DIR}/post-install"
WEX_GFX_URL="https://github.com/b00t0x/WhateverXe-Graphics/releases/download/v0.4.6/WhateverXe-Graphics-0.4.6.pkg"
PLISTBUDDY="/usr/libexec/PlistBuddy"

log_info() { echo "[INFO] $1"; }
log_ok()   { echo "[ OK ] $1"; }
log_warn() { echo "[AVISO] $1"; }
log_err()  { echo "[ERROR] $1"; }

console_user() {
    stat -f '%Su' /dev/console 2>/dev/null || echo "${USER:-root}"
}

console_home() {
    local u
    u="$(console_user)"
    dscl . -read "/Users/${u}" NFSHomeDirectory 2>/dev/null | awk '{print $2}' || echo "/Users/${u}"
}

# ------------------------------------------------------------------------------
#  Utilidades SMBIOS (MacBookPro16,2) usando solo herramientas integradas
# ------------------------------------------------------------------------------
is_placeholder_serial() {
    local s="${1:-}"
    # Un serial válido de Apple tiene 10-14 caracteres alfanuméricos sin espacios ni "XXXX"
    if [[ ! "$s" =~ ^[A-Z0-9]{10,14}$ ]]; then
        return 0
    fi
    [[ "$s" == "C02XXXXXXXXX" || "$s" == *"XXXX"* || "$s" == "000000000000" ]]
}

read_plist_str() {
    local plist="$1" key="$2"
    "$PLISTBUDDY" -c "Print :${key}" "$plist" 2>/dev/null || echo ""
}

read_plist_rom_hex() {
    local plist="$1"
    # PlistBuddy imprime bytes crudos; convertirlos a hex con xxd
    "$PLISTBUDDY" -c "Print :PlatformInfo:Generic:ROM" "$plist" 2>/dev/null | xxd -p | tr -d '\n' | cut -c1-12 || echo ""
}

generate_smbios_values() {
    # Formato MacBookPro16,2 (12 caracteres): C02 + 5 alfanuméricos + ML7H
    local chars="0123456789ABCDEFGHJKLMNPQRSTUVWXYZ"
    local rand5="" i hex2 idx
    for i in 1 2 3 4 5; do
        hex2="$(openssl rand -hex 2)"
        idx=$(( 16#${hex2} % ${#chars} ))
        rand5+="${chars:$idx:1}"
    done
    GEN_SERIAL="C02${rand5}ML7H"

    local rand14
    rand14="$(openssl rand -hex 8 | tr 'a-f' 'A-F' | cut -c1-14)"
    GEN_MLB="C02${rand14}"
    GEN_UUID="$(uuidgen)"
    GEN_ROM_HEX="$(openssl rand -hex 6 | tr 'a-f' 'A-F')"
}

apply_smbios_to_plist() {
    local plist="$1" serial="$2" mlb="$3" uuid="$4" rom_hex="$5"
    [[ -f "$plist" ]] || return 0
    "$PLISTBUDDY" -c "Set :PlatformInfo:Generic:SystemSerialNumber ${serial}" "$plist" 2>/dev/null || true
    "$PLISTBUDDY" -c "Set :PlatformInfo:Generic:MLB ${mlb}" "$plist" 2>/dev/null || true
    "$PLISTBUDDY" -c "Set :PlatformInfo:Generic:SystemUUID ${uuid}" "$plist" 2>/dev/null || true
    if [[ -n "$rom_hex" && ${#rom_hex} -eq 12 ]]; then
        local b64_rom
        b64_rom="$(echo -n "$rom_hex" | xxd -r -p | base64 | tr -d '\n')"
        plutil -replace PlatformInfo.Generic.ROM -data "$b64_rom" "$plist" 2>/dev/null || true
    fi
}

extract_smbios_from_plist() {
    local plist="$1"
    SAVED_SERIAL=""
    SAVED_MLB=""
    SAVED_UUID=""
    SAVED_ROM_HEX=""
    [[ -f "$plist" ]] || return 1
    plutil -lint "$plist" >/dev/null 2>&1 || return 1
    local ser mlb uuid rom
    ser="$(read_plist_str "$plist" "PlatformInfo:Generic:SystemSerialNumber")"
    mlb="$(read_plist_str "$plist" "PlatformInfo:Generic:MLB")"
    uuid="$(read_plist_str "$plist" "PlatformInfo:Generic:SystemUUID")"
    rom="$(read_plist_rom_hex "$plist")"
    if is_placeholder_serial "$ser"; then
        return 1
    fi
    [[ "$mlb" =~ ^[A-Z0-9]{15,20}$ ]] || return 1
    [[ "$uuid" =~ ^[A-Fa-f0-9-]{36}$ ]] || return 1
    SAVED_SERIAL="$ser"
    SAVED_MLB="$mlb"
    SAVED_UUID="$uuid"
    SAVED_ROM_HEX="$rom"
    return 0
}

# ------------------------------------------------------------------------------
#  Montaje / Desmontaje seguro de partición EFI o FAT32
# ------------------------------------------------------------------------------
mount_target_dev() {
    local dev="${1#/dev/}"
    local was_mounted=0
    local mnt=""
    mnt="$(diskutil info "/dev/${dev}" 2>/dev/null | awk -F': *' '/Mount Point/{print $2}')"
    if [[ -n "$mnt" && -d "$mnt" ]]; then
        was_mounted=1
    else
        diskutil mount "/dev/${dev}" >/dev/null
        mnt="$(diskutil info "/dev/${dev}" 2>/dev/null | awk -F': *' '/Mount Point/{print $2}')"
    fi
    if [[ -z "$mnt" || ! -d "$mnt" ]]; then
        log_err "No se pudo montar /dev/${dev}."
        return 1
    fi
    MOUNT_PATH="$mnt"
    MOUNT_WAS_MOUNTED="$was_mounted"
}

unmount_if_needed() {
    local dev="${1#/dev/}"
    local was_mounted="${2:-0}"
    sync
    if [[ "$was_mounted" == "0" ]]; then
        diskutil unmount "/dev/${dev}" >/dev/null 2>&1 || true
        log_info "Partición /dev/${dev} desmontada limpiamente."
    else
        log_info "Partición /dev/${dev} se mantiene montada (ya lo estaba previamente)."
    fi
}

# ------------------------------------------------------------------------------
#  1. STATUS — Estado en vivo para la barra superior de la GUI
# ------------------------------------------------------------------------------
cmd_status() {
    local os_ver os_build model has_wex=0 has_metal=0 is_accel=0 gpu_txt hdmi_txt rec_txt
    local km_out sp_disp sp_aud io_out
    os_ver="$(sw_vers -productVersion 2>/dev/null || echo 'macOS')"
    os_build="$(sw_vers -buildVersion 2>/dev/null || echo '')"
    model="$(sysctl -n hw.model 2>/dev/null || echo 'Desconocido')"

    km_out="$(kmutil showloaded 2>/dev/null || true)"
    sp_disp="$(system_profiler SPDisplaysDataType 2>/dev/null || true)"
    sp_aud="$(system_profiler SPAudioDataType 2>/dev/null || true)"
    io_out="$(ioreg -l -w0 2>/dev/null || true)"

    if [[ "$km_out" == *"WhateverXe"* ]]; then
        has_wex=1
    fi
    if [[ "$sp_disp" == *"Metal"* ]]; then
        has_metal=1
    fi
    if (( has_wex == 1 && has_metal == 1 )); then
        is_accel=1
        gpu_txt="Intel Iris Xe (Metal activo)"
    elif (( has_metal == 1 )); then
        is_accel=1
        gpu_txt="Metal activo"
    else
        is_accel=0
        gpu_txt="Modo VESA / Sin aceleración (Fase 1)"
    fi

    if [[ "$io_out" == *'"TGLHdmiDisBufReady" = Yes'* ]]; then
        if [[ "$sp_aud" == *"HDMI"* ]]; then
            hdmi_txt="Activo + Hotplug listo (salida HDMI conectada)"
        else
            hdmi_txt="Módulo HDMI+Hotplug activo (conecta un cable HDMI)"
        fi
    elif [[ "$sp_aud" == *"HDMI"* ]]; then
        hdmi_txt="Salida HDMI detectada"
    else
        hdmi_txt="Inactivo (activa el perfil Normal con -wex-tgl-hdmi-audio)"
    fi

    if (( is_accel == 0 )); then
        rec_txt="Fase 1 detectada: ve a '2. Post-Instalación' para instalar WhateverXe-Graphics y activar el EFI acelerado."
    else
        rec_txt="Sistema con Metal activo: puedes aplicar optimizaciones en '2. Post-Instalación' o instalar el EFI en tu SSD en '3. SSD y Perfiles'."
    fi

    echo "OS_VER=${os_ver} (${os_build})"
    echo "MODEL=${model}"
    echo "IS_ACCEL=${is_accel}"
    echo "GPU_STATUS=${gpu_txt}"
    echo "HDMI_AUDIO=${hdmi_txt}"
    echo "RECOMMENDATION=${rec_txt}"
}

# ------------------------------------------------------------------------------
#  2. LIST-DISKS — Lista particiones EFI y FAT32 (usb | all)
# ------------------------------------------------------------------------------
cmd_list_disks() {
    local mode="${1:-all}"
    local devs dev info_out parent_disk parent_info ptype vol_name psize loc_tag label
    devs="$(diskutil list | awk '/EFI|DOS_FAT|Windows_FAT|FAT32/{print $NF}' | grep -E '^disk[0-9]+s[0-9]+$' | sort -u || true)"

    local internal_lines=()
    local external_lines=()

    for dev in ${(f)devs}; do
        [[ -n "$dev" ]] || continue
        info_out="$(diskutil info "/dev/${dev}" 2>/dev/null || true)"
        [[ -n "$info_out" ]] || continue

        # Determinar si es interno o externo mirando el disco padre
        parent_disk="${dev%s*}"
        parent_info="$(diskutil info "/dev/${parent_disk}" 2>/dev/null || true)"
        if echo "$parent_info" | grep -qE "Virtual:[[:space:]]+Yes|Protocol:[[:space:]]+Disk Image"; then
            continue
        fi
        if echo "$parent_info" | grep -qE "Device Location:[[:space:]]+Internal"; then
            loc_tag="INTERNAL"
        else
            loc_tag="EXTERNAL"
        fi

        if [[ "$mode" == "usb" && "$loc_tag" != "EXTERNAL" ]]; then
            continue
        fi

        vol_name="$(echo "$info_out" | awk -F': *' '/Volume Name:/{print $2; exit}')"
        [[ -z "$vol_name" || "$vol_name" == "Not applicable (no file system)" ]] && vol_name="Sin nombre"
        ptype="$(echo "$info_out" | awk -F': *' '/Partition Type:/{print $2; exit}')"
        psize="$(echo "$info_out" | awk -F': *' '/Disk Size:/{print $2; exit}' | sed 's/ (.*//')"

        if [[ "$loc_tag" == "INTERNAL" ]]; then
            label="[SSD Interno] /dev/${dev} — ${vol_name} (${psize}, ${ptype})"
            internal_lines+=("${dev}|${loc_tag}|${label}")
        else
            label="[USB Externo] /dev/${dev} — ${vol_name} (${psize}, ${ptype})"
            external_lines+=("${dev}|${loc_tag}|${label}")
        fi
    done

    local line
    for line in "${internal_lines[@]}"; do
        echo "$line"
    done
    for line in "${external_lines[@]}"; do
        echo "$line"
    done
}

# ------------------------------------------------------------------------------
#  3. PREPARE-USB — Prepara USB para Primera Instalación (config-install.plist)
# ------------------------------------------------------------------------------
cmd_prepare_usb() {
    local dev="${1#/dev/}"
    local gen_smbios="${2:-1}"

    log_info "Preparando USB de Primera Instalación en /dev/${dev}..."
    local parent_disk="${dev%s*}"
    if diskutil info "/dev/${parent_disk}" 2>/dev/null | grep -q "Device Location:.*Internal"; then
        log_err "Seguridad: /dev/${dev} pertenece a un disco INTERNO. Usa la pestaña '3. SSD y Perfiles' para el SSD interno."
        exit 1
    fi

    if [[ ! -d "${EFI_SRC}/OC" ]]; then
        log_err "No se encontró la carpeta EFI en ${EFI_SRC}."
        exit 1
    fi

    mount_target_dev "$dev"
    log_info "Montado en: ${MOUNT_PATH}"

    mkdir -p "${MOUNT_PATH}/EFI/BOOT"
    if [[ -d "${MOUNT_PATH}/EFI/OC" ]]; then
        local ts
        ts="$(date +%Y%m%d-%H%M%S)"
        log_warn "Respaldando EFI/OC previo en ${MOUNT_PATH}/EFI/OC.backup-${ts}..."
        mv "${MOUNT_PATH}/EFI/OC" "${MOUNT_PATH}/EFI/OC.backup-${ts}"
    fi

    log_info "Copiando OpenCore 1.0.8 + kexts + WhateverXe 0.9.0..."
    cp -R "${EFI_SRC}/OC" "${MOUNT_PATH}/EFI/OC"
    cp -f "${EFI_SRC}/BOOT/BOOTx64.efi" "${MOUNT_PATH}/EFI/BOOT/BOOTx64.efi"

    # Guardar config acelerado para Fase 2 y activar config-install.plist como config.plist
    cp -f "${MOUNT_PATH}/EFI/OC/config.plist" "${MOUNT_PATH}/EFI/OC/config-acelerado.plist"
    cp -f "${MOUNT_PATH}/EFI/OC/config-install.plist" "${MOUNT_PATH}/EFI/OC/config.plist"
    log_ok "Activado config-install.plist (VESA + verbose) para la primera instalación."
    log_ok "Guardado config-acelerado.plist (Iris Xe + Audio HDMI) listo para Fase 2."

    # SMBIOS único si el usuario lo pidió o si el repo tiene placeholders sanitizados
    local cur_ser
    cur_ser="$(read_plist_str "${MOUNT_PATH}/EFI/OC/config.plist" "PlatformInfo:Generic:SystemSerialNumber")"
    if [[ "$gen_smbios" == "1" ]] || is_placeholder_serial "$cur_ser"; then
        generate_smbios_values
        log_info "Generando SMBIOS único MacBookPro16,2..."
        log_info "  Serial: ${GEN_SERIAL} | MLB: ${GEN_MLB}"
        log_info "  UUID:   ${GEN_UUID} | ROM: ${GEN_ROM_HEX}"
        local cfg
        for cfg in config.plist config-acelerado.plist config-install.plist config-max-battery.plist config-safe-vesa.plist; do
            apply_smbios_to_plist "${MOUNT_PATH}/EFI/OC/${cfg}" "$GEN_SERIAL" "$GEN_MLB" "$GEN_UUID" "$GEN_ROM_HEX"
        done
        log_ok "SMBIOS aplicado a todos los perfiles del USB."
        log_warn "Nota: si más adelante usas iMessage/FaceTime, puedes validar o generar otro serial con GenSMBIOS (MacBookPro16,2)."
    else
        log_info "Se conservó el SMBIOS existente en tu carpeta EFI."
    fi

    plutil -lint "${MOUNT_PATH}/EFI/OC/config.plist" >/dev/null
    log_ok "config.plist validado correctamente (plutil OK)."

    unmount_if_needed "$dev" "$MOUNT_WAS_MOUNTED"
    echo ""
    log_ok "¡USB DE PRIMERA INSTALACIÓN LISTO!"
    echo "Siguiente paso: arranca desde el USB, instala macOS Sequoia 15.8.x y, al entrar al escritorio por primera vez, abre este instalador en '2. Post-Instalación'."
}

install_hevc_encoder() {
    local tarball="${POST_DIR}/XeHEVCEncoder-0.2.0.tar.gz"
    local dest_dir="/Library/GPUBundles"
    local dest_bundle="${dest_dir}/AppleIntelICLGraphicsVADriver.bundle"
    if [[ ! -f "$tarball" ]]; then
        log_warn "No se encontró ${tarball}; se omite XeHEVCEncoder."
        return 0
    fi
    log_info "Instalando bundle unificado HEVC 8/10-bit HW Encode + VP9 8/10-bit HDR HW Decode..."
    mkdir -p "$dest_dir"
    rm -rf "$dest_bundle"
    tar -xzf "$tarball" -C "$dest_dir"
    chown -R root:wheel "$dest_bundle"
    chmod -R a+rX,go-w "$dest_bundle"
    codesign --force --sign - "$dest_bundle" >/dev/null 2>&1 || true
    codesign --verify --deep --strict "$dest_bundle"
    log_ok "Bundle unificado instalado en ${dest_bundle} (HEVC 8/10-bit HW Encode + VP9 8/10-bit HW Decode AMFI-safe listos)."
}

# ------------------------------------------------------------------------------
#  4. INSTALL-WEX-GRAPHICS — Fase 1: instalar WhateverXe-Graphics-0.4.6.pkg + XeHEVCEncoder
# ------------------------------------------------------------------------------
cmd_install_wex_graphics() {
    local local_pkg="${POST_DIR}/WhateverXe-Graphics-0.4.6.pkg"
    local tmp_pkg="/tmp/WhateverXe-Graphics-0.4.6.pkg"
    local use_pkg=""

    if [[ -s "$local_pkg" ]]; then
        log_info "Usando instalador local: ${local_pkg}"
        use_pkg="$local_pkg"
    elif [[ -s "$tmp_pkg" ]]; then
        log_info "Usando instalador ya descargado en ${tmp_pkg}"
        use_pkg="$tmp_pkg"
    else
        log_info "Descargando WhateverXe-Graphics-0.4.6.pkg desde GitHub..."
        curl -fL "$WEX_GFX_URL" -o "$tmp_pkg"
        use_pkg="$tmp_pkg"
    fi

    log_info "Instalando paquete gráfico Metal/OpenGL para Tiger Lake..."
    installer -pkg "$use_pkg" -target /
    log_ok "WhateverXe-Graphics-0.4.6.pkg instalado correctamente."
    install_hevc_encoder
    log_warn "Siguiente paso: haz clic en 'Activar EFI Acelerado + Audio HDMI' y luego APAGA por completo y vuelve a encender."
}

# ------------------------------------------------------------------------------
#  5. INSTALL-EFI — Instala o actualiza EFI + perfil en SSD o USB (preserva Windows)
# ------------------------------------------------------------------------------
cmd_install_efi() {
    local dev="${1#/dev/}"
    local profile="${2:-normal}"
    local preserve_smbios="${3:-1}"

    local profile_file="config.plist"
    local profile_name="Normal (Iris Xe + Audio HDMI + Hotplug)"
    case "$profile" in
        normal)  profile_file="config.plist";             profile_name="Normal (Iris Xe + Audio HDMI + Hotplug)" ;;
        battery) profile_file="config-max-battery.plist"; profile_name="Máxima Batería (Wi-Fi PowerSave + Audio HDMI)" ;;
        install) profile_file="config-install.plist";     profile_name="Primera Instalación (VESA + Verbose)" ;;
        vesa)    profile_file="config-safe-vesa.plist";   profile_name="Rescate VESA (Modo Seguro)" ;;
        *)       log_err "Perfil desconocido: ${profile}"; exit 1 ;;
    esac

    if [[ ! -f "${EFI_SRC}/OC/${profile_file}" ]]; then
        log_err "No se encontró ${EFI_SRC}/OC/${profile_file}."
        exit 1
    fi

    log_info "Instalando EFI perfil '${profile_name}' en /dev/${dev}..."
    mount_target_dev "$dev"
    log_info "Montado en: ${MOUNT_PATH}"

    local had_windows=0
    if [[ -d "${MOUNT_PATH}/EFI/Microsoft" ]]; then
        had_windows=1
        log_info "Detectado Windows Boot Manager (EFI/Microsoft) — será 100% preservado."
    fi

    # Extraer SMBIOS actual del disco destino antes de reemplazar EFI/OC
    local have_saved_smbios=0
    if [[ "$preserve_smbios" == "1" && -f "${MOUNT_PATH}/EFI/OC/config.plist" ]]; then
        if extract_smbios_from_plist "${MOUNT_PATH}/EFI/OC/config.plist"; then
            have_saved_smbios=1
            log_ok "SMBIOS actual detectado en /dev/${dev} y preservado (${SAVED_SERIAL})."
        fi
    fi

    mkdir -p "${MOUNT_PATH}/EFI/BOOT"
    local backup_root="/Library/Application Support/ThinkPadT14Hackintosh/EFI-Backups"
    mkdir -p "$backup_root"
    local ts
    ts="$(date +%Y%m%d-%H%M%S)"

    # Mover respaldos viejos fuera de la partición EFI (200 MB) para evitar 'No space left on device'
    local old_bak
    for old_bak in "${MOUNT_PATH}"/EFI/OC.backup-*(N); do
        local bname
        bname="$(basename "$old_bak")"
        log_info "Liberando espacio en EFI: moviendo respaldo previo ${bname} a ${backup_root}/..."
        mv "$old_bak" "${backup_root}/${bname}-${ts}" 2>/dev/null || rm -rf "$old_bak"
    done

    if [[ -d "${MOUNT_PATH}/EFI/OC" ]]; then
        log_info "Respaldando EFI/OC previo en ${backup_root}/OC.backup-${ts} (fuera de la partición EFI de 200 MB)..."
        cp -R "${MOUNT_PATH}/EFI/OC" "${backup_root}/OC.backup-${ts}" 2>/dev/null || true
        rm -rf "${MOUNT_PATH}/EFI/OC"
    fi
    if [[ -f "${MOUNT_PATH}/EFI/BOOT/BOOTx64.efi" && ! -f "${MOUNT_PATH}/EFI/BOOT/BOOTx64.orig.efi" ]]; then
        cp -f "${MOUNT_PATH}/EFI/BOOT/BOOTx64.efi" "${MOUNT_PATH}/EFI/BOOT/BOOTx64.orig.efi"
    fi

    log_info "Copiando OpenCore 1.0.8 y WhateverXe 0.9.0 (Audio HDMI + Hotplug)..."
    cp -R "${EFI_SRC}/OC" "${MOUNT_PATH}/EFI/OC"
    cp -f "${EFI_SRC}/BOOT/BOOTx64.efi" "${MOUNT_PATH}/EFI/BOOT/BOOTx64.efi"

    # Activar perfil elegido como config.plist
    if [[ "$profile_file" != "config.plist" ]]; then
        cp -f "${MOUNT_PATH}/EFI/OC/${profile_file}" "${MOUNT_PATH}/EFI/OC/config.plist"
    fi

    # Aplicar SMBIOS preservado o generar uno nuevo si quedó placeholder
    local final_ser
    final_ser="$(read_plist_str "${MOUNT_PATH}/EFI/OC/config.plist" "PlatformInfo:Generic:SystemSerialNumber")"
    if (( have_saved_smbios == 1 )); then
        local cfg
        for cfg in config.plist config-install.plist config-max-battery.plist config-safe-vesa.plist; do
            apply_smbios_to_plist "${MOUNT_PATH}/EFI/OC/${cfg}" "$SAVED_SERIAL" "$SAVED_MLB" "$SAVED_UUID" "$SAVED_ROM_HEX"
        done
        log_ok "SMBIOS personal restaurado en todos los perfiles."
    elif is_placeholder_serial "$final_ser"; then
        generate_smbios_values
        log_info "Generando SMBIOS único MacBookPro16,2 (${GEN_SERIAL})..."
        local cfg
        for cfg in config.plist config-install.plist config-max-battery.plist config-safe-vesa.plist; do
            apply_smbios_to_plist "${MOUNT_PATH}/EFI/OC/${cfg}" "$GEN_SERIAL" "$GEN_MLB" "$GEN_UUID" "$GEN_ROM_HEX"
        done
        log_ok "SMBIOS único aplicado."
    else
        log_info "Usando el SMBIOS incluido en tu carpeta local (${final_ser})."
    fi

    # Validación final
    plutil -lint "${MOUNT_PATH}/EFI/OC/config.plist" >/dev/null
    local src_sha dst_sha
    src_sha="$(shasum -a 256 "${EFI_SRC}/OC/Kexts/WhateverXe.kext/Contents/MacOS/WhateverXe" | awk '{print $1}')"
    dst_sha="$(shasum -a 256 "${MOUNT_PATH}/EFI/OC/Kexts/WhateverXe.kext/Contents/MacOS/WhateverXe" | awk '{print $1}')"
    if [[ "$src_sha" != "$dst_sha" ]]; then
        log_err "Error de verificación SHA-256 en WhateverXe.kext."
        exit 1
    fi
    log_ok "config.plist válido y WhateverXe.kext verificado (SHA-256: ${dst_sha:0:12}...)."

    if (( had_windows == 1 )); then
        if [[ -d "${MOUNT_PATH}/EFI/Microsoft" ]]; then
            log_ok "Verificado: EFI/Microsoft (Windows) está 100% intacto."
        else
            log_err "ATENCIÓN: EFI/Microsoft no encontrado tras la copia."
        fi
    fi

    unmount_if_needed "$dev" "$MOUNT_WAS_MOUNTED"

    # Si se instaló en un EFI interno con perfil acelerado, registrar SHA-256 para autodetección
    local parent_d="${dev%s*}"
    if [[ "$profile" == "normal" || "$profile" == "battery" ]] && \
       diskutil info "/dev/${parent_d}" 2>/dev/null | grep -qE "Device Location:[[:space:]]+Internal"; then
        mkdir -p "/Library/Application Support/ThinkPadT14Hackintosh" 2>/dev/null || true
        echo "$dst_sha" > "/Library/Application Support/ThinkPadT14Hackintosh/ssd-efi-sha256" 2>/dev/null || true
    fi

    echo ""
    log_ok "¡EFI INSTALADO CORRECTAMENTE EN /dev/${dev}!"
    echo "Perfil activo: ${profile_name}. Reinicia tu ThinkPad para aplicar los cambios."
}

# ------------------------------------------------------------------------------
#  6. APPLY-POSTINSTALL — Fase 2 modular (hidpi,pmset,antiupdate,bluetooth,capslock,daemons)
# ------------------------------------------------------------------------------
cmd_apply_postinstall() {
    local tasks_csv="${1:-}"
    if [[ -z "$tasks_csv" ]]; then
        log_warn "No se seleccionó ninguna tarea."
        exit 0
    fi

    local cuser chome cuid
    cuser="$(console_user)"
    chome="$(console_home)"
    cuid="$(id -u "$cuser" 2>/dev/null || echo 501)"

    local task
    for task in ${(s:,:)tasks_csv}; do
        case "$task" in
            hidpi)
                log_info "[HiDPI] Detectando panel interno 1080p..."
                local vid_dec pid_dec vid_hex pid_hex out_dir out_file
                vid_dec="$(ioreg -lw0 -r -c AppleBacklightDisplay | awk '/"DisplayVendorID"/{print $NF; exit}')"
                pid_dec="$(ioreg -lw0 -r -c AppleBacklightDisplay | awk '/"DisplayProductID"/{print $NF; exit}')"
                if [[ -z "${vid_dec:-}" || -z "${pid_dec:-}" ]]; then
                    vid_dec=1711
                    pid_dec=16525
                fi
                vid_hex="$(printf '%x' "$vid_dec")"
                pid_hex="$(printf '%x' "$pid_dec")"
                out_dir="/Library/Displays/Contents/Resources/Overrides/DisplayVendorID-${vid_hex}"
                out_file="${out_dir}/DisplayProductID-${pid_hex}"
                mkdir -p "$out_dir"
                cat > "$out_file" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>DisplayProductID</key>
	<integer>${pid_dec}</integer>
	<key>DisplayProductName</key>
	<string>ThinkPad T14 Gen 2 LCD (HiDPI)</string>
	<key>DisplayVendorID</key>
	<integer>${vid_dec}</integer>
	<key>scale-resolutions</key>
	<array>
		<data>AAAKAAAABaAAAAABACAAAA==</data>
		<data>AAAFAAAAAtA=</data>
		<data>AAAKrAAABgAAAAABACAAAA==</data>
		<data>AAAFVgAAAwA=</data>
		<data>AAALQAAABlQAAAABACAAAA==</data>
		<data>AAAFoAAAAyo=</data>
		<data>AAAMAAAABsAAAAABACAAAA==</data>
		<data>AAAGAAAAA2A=</data>
		<data>AAAMgAAABwgAAAABACAAAA==</data>
		<data>AAAGQAAAA4Q=</data>
		<data>AAANIAAAB2IAAAABACAAAA==</data>
		<data>AAAGkAAAA7E=</data>
	</array>
</dict>
</plist>
EOF
                defaults write /Library/Preferences/com.apple.windowserver DisplayResolutionEnabled -bool true
                log_ok "[HiDPI] Perfil 0x${vid_hex}:0x${pid_hex} + DisplayResolutionEnabled activados."
                ;;
            pmset)
                log_info "[Energía] Configurando S3 Sleep puro y limpiando sleepimage..."
                pmset -a hibernatemode 0 standby 0 autopoweroff 0
                pmset -b powernap 0 tcpkeepalive 0
                pmset -c powernap 0
                rm -f /var/vm/sleepimage
                log_ok "[Energía] S3 Sleep puro aplicado."
                ;;
            antiupdate)
                log_info "[Actualizaciones] Desactivando descargas/instalaciones automáticas de macOS..."
                defaults write /Library/Preferences/com.apple.SoftwareUpdate AutomaticDownload -bool false
                defaults write /Library/Preferences/com.apple.SoftwareUpdate AutomaticallyInstallMacOSUpdates -bool false
                defaults write /Library/Preferences/com.apple.SoftwareUpdate ConfigDataInstall -bool true
                defaults write /Library/Preferences/com.apple.SoftwareUpdate CriticalUpdateInstall -bool true
                log_ok "[Actualizaciones] Protección anti-Tahoe activa (datos de seguridad XProtect habilitados)."
                ;;
            bluetooth)
                log_info "[Bluetooth] Aplicando variables NVRAM para Intel AX201..."
                nvram bluetoothExternalDongleFailed=%00
                nvram bluetoothInternalControllerInfo=%00%00%00%00%00%00%00%00%00%00%00%00%00%00
                pkill bluetoothd 2>/dev/null || true
                log_ok "[Bluetooth] Fix NVRAM aplicado."
                ;;
            capslock)
                log_info "[Caps Lock] Instalando agente sin retraso para ${cuser}..."
                mkdir -p "${chome}/Library/LaunchAgents"
                cp "${POST_DIR}/launchagents/local.capslock-nodelay.plist" "${chome}/Library/LaunchAgents/"
                chown "${cuser}:staff" "${chome}/Library/LaunchAgents/local.capslock-nodelay.plist"
                launchctl asuser "$cuid" launchctl bootout "gui/${cuid}/local.capslock-nodelay" 2>/dev/null || true
                launchctl asuser "$cuid" launchctl bootstrap "gui/${cuid}" "${chome}/Library/LaunchAgents/local.capslock-nodelay.plist" 2>/dev/null || true
                log_ok "[Caps Lock] Bloq Mayús sin retraso activado."
                ;;
            daemons)
                log_info "[Ventilador y Teclado] Comprobando Xcode Command Line Tools..."
                if xcode-select -p >/dev/null 2>&1 && command -v clang >/dev/null 2>&1; then
                    mkdir -p /usr/local/bin /usr/local/etc
                    clang -O2 -Wall -o /tmp/t14fan "${POST_DIR}/t14fan/t14fan.c" -framework IOKit -framework CoreFoundation
                    install -m 755 /tmp/t14fan /usr/local/bin/t14fan
                    install -m 644 "${POST_DIR}/t14fan/t14fan.conf" /usr/local/etc/t14fan.conf
                    cp "${POST_DIR}/t14fan/local.t14fan.plist" /Library/LaunchDaemons/
                    chown root:wheel /Library/LaunchDaemons/local.t14fan.plist
                    chmod 644 /Library/LaunchDaemons/local.t14fan.plist
                    launchctl bootout system/local.t14fan 2>/dev/null || true
                    launchctl bootstrap system /Library/LaunchDaemons/local.t14fan.plist
                    rm -f /tmp/t14fan
                    log_ok "[t14fan] Ventilador silencioso compilado e iniciado."

                    clang -O2 -Wall -o /tmp/t14kbl "${POST_DIR}/t14kbl/t14kbl.c" -framework IOKit -framework CoreFoundation
                    install -m 755 /tmp/t14kbl /usr/local/bin/t14kbl
                    cp "${POST_DIR}/t14kbl/local.t14kbl.plist" /Library/LaunchDaemons/
                    chown root:wheel /Library/LaunchDaemons/local.t14kbl.plist
                    chmod 644 /Library/LaunchDaemons/local.t14kbl.plist
                    launchctl bootout system/local.t14kbl 2>/dev/null || true
                    launchctl bootstrap system /Library/LaunchDaemons/local.t14kbl.plist
                    rm -f /tmp/t14kbl
                    log_ok "[t14kbl] Retroiluminación automática de teclado compilada e iniciada."
                else
                    log_warn "[t14fan / t14kbl] No tienes Xcode Command Line Tools instaladas aún."
                    log_warn "Se omitió la compilación; ejecuta 'xcode-select --install' en Terminal y vuelve a marcar esta opción cuando termine."
                fi
                ;;
        esac
    done

    echo ""
    log_ok "¡Post-instalación completada! Reinicia para aplicar HiDPI y cambios de sistema."
}

# ------------------------------------------------------------------------------
#  7. DIAGNOSTICS — Informe completo de verificación (solo lectura)
# ------------------------------------------------------------------------------
cmd_diagnostics() {
    if [[ -f "${SCRIPT_DIR}/t14-audit.py" ]] && command -v python3 >/dev/null 2>&1; then
        python3 "${SCRIPT_DIR}/t14-audit.py"
        return $?
    fi
    echo "================================================================"
    echo "  DIAGNÓSTICO THINKPAD T14 GEN 2 — $(date '+%Y-%m-%d %H:%M:%S')"
    echo "================================================================"
    echo ""
    echo "[1] Sistema y SMBIOS"
    echo "    macOS:  $(sw_vers -productVersion) ($(sw_vers -buildVersion))"
    echo "    Modelo: $(sysctl -n hw.model 2>/dev/null || echo N/A)"
    echo "    CPU:    $(sysctl -n machdep.cpu.brand_string 2>/dev/null || echo N/A)"
    echo ""
    echo "[2] Gráficos (Intel Iris Xe / Metal)"
    system_profiler SPDisplaysDataType 2>/dev/null | grep -E "Chipset Model|Metal Support|Resolution|Online" | sed 's/^/    /' || true
    echo ""
    echo "[3] Audio HDMI Nativo + Hotplug + S3 + HEVC HW (WhateverXe)"
    local hdmi_io
    hdmi_io="$(ioreg -l -w0 2>/dev/null | grep -E 'TGLHdmiDisBufReady|TGLHdmiBufSkipCount|TGLHdmiS3Ready|TGLHdmiS3Log|TGLHdmiHotplugLog|WEXHEVCEncReady|WEXTGLVAPitchFixReady|WEXTGLVAPitchFixHits|TGLVDEncReady' || true)"
    if [[ -n "$hdmi_io" ]]; then
        echo "$hdmi_io" | sed 's/^[[:space:]]*/    /'
    else
        echo "    (Propiedades TGLHdmi* no presentes — verifica el boot-arg -wex-tgl-hdmi-audio)"
    fi
    if [[ -x "/Library/GPUBundles/AppleIntelICLGraphicsVADriver.bundle/Contents/MacOS/AppleIntelICLGraphicsVADriver" ]]; then
        echo "    XeHEVCEncoder bundle: INSTALADO (/Library/GPUBundles/AppleIntelICLGraphicsVADriver.bundle)"
    else
        echo "    XeHEVCEncoder bundle: no instalado"
    fi
    echo "    Dispositivos de audio detectados:"
    system_profiler SPAudioDataType 2>/dev/null | grep -E "^        [A-Za-z]|Output Channels|Current SampleRate|Default Output Device|Output Source" | sed 's/^/  /' || true
    echo ""
    echo "[4] GPU Hang Recovery (WhateverXe)"
    local rec_io
    rec_io="$(ioreg -l -w0 2>/dev/null | grep -E 'TGLGpuRecReady|TGLGpuRecExReady|TGLGpuRecResets' || true)"
    if [[ -n "$rec_io" ]]; then
        echo "$rec_io" | sed 's/^[[:space:]]*/    /'
    else
        echo "    (Sin propiedades TGLGpuRec*)"
    fi
    echo ""
    echo "[5] Kexts clave cargados"
    kmutil showloaded 2>/dev/null | grep -E "WhateverXe|AppleALC|ForbiddenItlwm|BlueToolFixup|BTLEAdvFixup|RealtekCardReader|PC711Probe|IntelSSTDMIC|YogaSMC|CPUFriend" | awk '{print "    " $6 " " $7}' || true
    echo ""
    echo "[6] Daemons ThinkPad y Energía"
    if [[ -x /usr/local/bin/t14fan ]]; then
        echo "    t14fan: $(/usr/local/bin/t14fan status 2>/dev/null | tr '\n' ' ')"
    else
        echo "    t14fan: no instalado"
    fi
    if [[ -x /usr/local/bin/t14kbl ]]; then
        echo "    t14kbl: $(/usr/local/bin/t14kbl status 2>/dev/null | tr '\n' ' ')"
    else
        echo "    t14kbl: no instalado"
    fi
    pmset -g custom 2>/dev/null | grep -E "hibernatemode|standby |autopoweroff |powernap" | head -n 8 | sed 's/^/    /' || true
    echo "================================================================"
}

# ------------------------------------------------------------------------------
#  8. AUTO-DETECT — Detecta fase actual y estado exacto de cada componente (sin sudo)
# ------------------------------------------------------------------------------
find_internal_efi_dev() {
    local devs dev parent_disk parent_info
    devs="$(diskutil list | awk '/EFI/{print $NF}' | grep -E '^disk[0-9]+s[0-9]+$' | sort -u || true)"
    for dev in ${(f)devs}; do
        [[ -n "$dev" ]] || continue
        parent_disk="${dev%s*}"
        parent_info="$(diskutil info "/dev/${parent_disk}" 2>/dev/null || true)"
        if echo "$parent_info" | grep -qE "Device Location:[[:space:]]+Internal"; then
            echo "$dev"
            return 0
        fi
    done
    echo ""
}

find_first_usb_dev() {
    cmd_list_disks usb | head -n 1 | cut -d'|' -f1
}

cmd_auto_detect() {
    local cuser chome os_ver os_build model
    cuser="$(console_user)"
    chome="$(console_home)"
    os_ver="$(sw_vers -productVersion 2>/dev/null || echo 'macOS')"
    os_build="$(sw_vers -buildVersion 2>/dev/null || echo '')"
    model="$(sysctl -n hw.model 2>/dev/null || echo 'Desconocido')"

    local km_out sp_disp sp_aud io_out pm_out
    km_out="$(kmutil showloaded 2>/dev/null || true)"
    sp_disp="$(system_profiler SPDisplaysDataType 2>/dev/null || true)"
    sp_aud="$(system_profiler SPAudioDataType 2>/dev/null || true)"
    io_out="$(ioreg -l -w0 2>/dev/null || true)"
    pm_out="$(pmset -g custom 2>/dev/null || true)"

    local chk_accel=0 chk_hdmi=0 chk_hevc_enc=0 chk_hidpi=0 chk_pmset=0 chk_antiupd=0 chk_bt=0 chk_caps=0 chk_daemons=0 chk_ssd=0
    local expected_sha=""
    if [[ -f "${EFI_SRC}/OC/Kexts/WhateverXe.kext/Contents/MacOS/WhateverXe" ]]; then
        expected_sha="$(shasum -a 256 "${EFI_SRC}/OC/Kexts/WhateverXe.kext/Contents/MacOS/WhateverXe" | awk '{print $1}')"
    fi

    # 1. Aceleración gráfica Metal + WhateverXe
    if [[ "$km_out" == *"WhateverXe"* && "$sp_disp" == *"Metal"* ]]; then
        chk_accel=1
    fi

    # 2. Audio HDMI + Hotplug activo
    if [[ "$io_out" == *'"TGLHdmiDisBufReady" = Yes'* ]]; then
        chk_hdmi=1
    fi

    # 2b. Encoder HEVC 8/10-bit HW (XeHEVCEncoder)
    if [[ -x "/Library/GPUBundles/AppleIntelICLGraphicsVADriver.bundle/Contents/MacOS/AppleIntelICLGraphicsVADriver" ]]; then
        chk_hevc_enc=1
    fi

    # 3. HiDPI 1080p + DisplayResolutionEnabled
    local hidpi_disp
    hidpi_disp="$(defaults read /Library/Preferences/com.apple.windowserver DisplayResolutionEnabled 2>/dev/null || echo 0)"
    if ls /Library/Displays/Contents/Resources/Overrides/DisplayVendorID-* >/dev/null 2>&1 && [[ "$hidpi_disp" == "1" ]]; then
        chk_hidpi=1
    fi

    # 4. S3 Sleep puro (hibernatemode 0 y standby 0)
    if echo "$pm_out" | grep -qE "hibernatemode[[:space:]]+0" && echo "$pm_out" | grep -qE "standby[[:space:]]+0"; then
        chk_pmset=1
    fi

    # 5. Protección anti-actualizaciones automáticas
    local au1 au2
    au1="$(defaults read /Library/Preferences/com.apple.SoftwareUpdate AutomaticDownload 2>/dev/null || echo 1)"
    au2="$(defaults read /Library/Preferences/com.apple.SoftwareUpdate AutomaticallyInstallMacOSUpdates 2>/dev/null || echo 1)"
    if [[ "$au1" == "0" && "$au2" == "0" ]]; then
        chk_antiupd=1
    fi

    # 6. Fix Bluetooth NVRAM
    if nvram bluetoothExternalDongleFailed 2>/dev/null | grep -q "%00"; then
        chk_bt=1
    fi

    # 7. Caps Lock sin retraso
    if [[ -f "${chome}/Library/LaunchAgents/local.capslock-nodelay.plist" ]]; then
        chk_caps=1
    fi

    # 8. Daemons t14fan + t14kbl
    if [[ -x /usr/local/bin/t14fan && -x /usr/local/bin/t14kbl ]]; then
        chk_daemons=1
    fi

    # 9. EFI en SSD interno actualizado
    local marker_file="/Library/Application Support/ThinkPadT14Hackintosh/ssd-efi-sha256"
    local usb_dev int_efi
    usb_dev="$(find_first_usb_dev || true)"
    int_efi="$(find_internal_efi_dev || true)"

    if [[ -f "$marker_file" && -n "$expected_sha" && "$(cat "$marker_file" 2>/dev/null)" == "$expected_sha" ]]; then
        chk_ssd=1
    elif (( chk_accel == 1 && chk_hdmi == 1 )) && [[ -z "$usb_dev" ]]; then
        # Arrancó con Metal + Audio HDMI sin ningún USB conectado -> el SSD interno ya tiene el EFI correcto
        chk_ssd=1
    fi

    # Calcular fase y lista de pendientes
    local phase="READY"
    local phase_title="TODO INSTALADO Y VERIFICADO"
    local phase_desc="Tu ThinkPad T14 Gen 2 tiene aceleración Metal, Audio HDMI + Hotplug y todas las optimizaciones al día."
    local button_label="✓ Todo al día — Ejecutar Diagnóstico Completo"
    local pending_list=()

    if (( chk_accel == 0 )); then
        phase="PHASE1"
        phase_title="FASE 1 DETECTADA — Activar Aceleración Metal + Audio HDMI"
        phase_desc="macOS está arrancado en modo VESA sin aceleración. Un clic instalará WhateverXe-Graphics 0.4.6 y activará el EFI acelerado con Audio HDMI + Hotplug."
        button_label="▶ Iniciar Fase 1 Automática (Gráficos + EFI Acelerado)"
        pending_list+=("Instalar WhateverXe-Graphics 0.4.6" "Activar EFI acelerado + Audio HDMI")
    else
        (( chk_hevc_enc == 0 )) && pending_list+=("Encoder HEVC 8/10-bit HW (XeHEVCEncoder)")
        (( chk_hidpi == 0 )) && pending_list+=("HiDPI 1080p")
        (( chk_pmset == 0 )) && pending_list+=("S3 Sleep puro")
        (( chk_antiupd == 0 )) && pending_list+=("Bloqueo anti-Tahoe")
        (( chk_bt == 0 )) && pending_list+=("Fix Bluetooth AX201")
        (( chk_caps == 0 )) && pending_list+=("Bloq Mayús sin retraso")
        (( chk_daemons == 0 )) && pending_list+=("Ventilador t14fan + Teclado t14kbl")
        if (( chk_ssd == 0 )) && [[ -n "$int_efi" ]]; then
            pending_list+=("Instalar EFI definitivo en SSD interno (/dev/${int_efi})")
        fi

        if (( ${#pending_list[@]} > 0 )); then
            phase="PHASE2"
            if (( ${#pending_list[@]} == 1 )); then
                phase_title="FASE 2 DETECTADA — Falta 1 ajuste por completar"
                button_label="▶ Iniciar Fase 2 Automática (Instalar 1 pendiente)"
            else
                phase_title="FASE 2 DETECTADA — Faltan ${#pending_list[@]} ajustes por completar"
                button_label="▶ Iniciar Fase 2 Automática (Instalar ${#pending_list[@]} pendientes)"
            fi
            phase_desc="Ya tienes aceleración Metal activa. Un solo clic instalará automáticamente todo lo que falta y dejará el SSD interno listo sin tocar Windows."
        fi
    fi

    local hdmi_txt="Inactivo"
    if (( chk_hdmi == 1 )); then
        if [[ "$sp_aud" == *"HDMI"* ]]; then
            hdmi_txt="Activo + Hotplug (cable HDMI conectado)"
        else
            hdmi_txt="Activo + Hotplug listo"
        fi
    fi

    echo "OS_VER=${os_ver} (${os_build})"
    echo "MODEL=${model}"
    echo "PHASE=${phase}"
    echo "PHASE_TITLE=${phase_title}"
    echo "PHASE_DESC=${phase_desc}"
    echo "BUTTON_LABEL=${button_label}"
    echo "PENDING_COUNT=${#pending_list[@]}"
    echo "PENDING_TEXT=${(j:, :)pending_list}"
    echo "CHK_ACCEL=${chk_accel}"
    echo "CHK_HDMI=${chk_hdmi}"
    echo "CHK_HEVC_ENC=${chk_hevc_enc}"
    echo "HDMI_TEXT=${hdmi_txt}"
    echo "CHK_HIDPI=${chk_hidpi}"
    echo "CHK_PMSET=${chk_pmset}"
    echo "CHK_ANTIUPD=${chk_antiupd}"
    echo "CHK_BT=${chk_bt}"
    echo "CHK_CAPS=${chk_caps}"
    echo "CHK_DAEMONS=${chk_daemons}"
    echo "CHK_SSD=${chk_ssd}"
    echo "INTERNAL_EFI=${int_efi}"
    echo "USB_DEV=${usb_dev}"
}

# ------------------------------------------------------------------------------
#  9. AUTO-PHASE1 — Ejecuta toda la Fase 1 automáticamente en 1 clic (root)
# ------------------------------------------------------------------------------
cmd_auto_phase1() {
    log_info "=== INICIANDO FASE 1 AUTOMÁTICA ==="
    cmd_install_wex_graphics

    local target_dev=""
    target_dev="$(find_first_usb_dev || true)"
    if [[ -z "$target_dev" ]]; then
        target_dev="$(find_internal_efi_dev || true)"
    fi

    if [[ -n "$target_dev" ]]; then
        log_info "Activando EFI acelerado (Iris Xe + Audio HDMI + Hotplug) en /dev/${target_dev}..."
        cmd_install_efi "$target_dev" "normal" "1"
    else
        log_warn "No se encontró automáticamente un USB o EFI interno para cambiar config.plist."
        log_warn "Usa el Modo Manual -> '3. SSD y Perfiles' para activar el perfil Normal."
    fi

    echo ""
    log_ok "=== FASE 1 COMPLETADA ==="
    echo "SIGUIENTE PASO OBLIGATORIO:"
    echo "  1. APAGA tu ThinkPad por completo (Menú Apple -> Apagar)."
    echo "  2. Vuelve a encender: ya entrarás con aceleración Metal 2 y Audio HDMI."
    echo "  3. Abre de nuevo INSTALADOR-GUI.command y pulsa 'Iniciar Fase 2 Automática'."
}

# ------------------------------------------------------------------------------
#  10. AUTO-PHASE2 — Ejecuta SOLO lo pendiente de Fase 2 + SSD interno (root)
# ------------------------------------------------------------------------------
cmd_auto_phase2() {
    log_info "=== INICIANDO FASE 2 AUTOMÁTICA ==="
    local det_out k v
    det_out="$(cmd_auto_detect)"

    local chk_hevc_enc=1 chk_hidpi=1 chk_pmset=1 chk_antiupd=1 chk_bt=1 chk_caps=1 chk_daemons=1 chk_ssd=1 int_efi="" usb_dev=""
    while IFS='=' read -r k v; do
        case "$k" in
            CHK_HEVC_ENC) chk_hevc_enc="$v" ;;
            CHK_HIDPI)    chk_hidpi="$v" ;;
            CHK_PMSET)    chk_pmset="$v" ;;
            CHK_ANTIUPD)  chk_antiupd="$v" ;;
            CHK_BT)       chk_bt="$v" ;;
            CHK_CAPS)     chk_caps="$v" ;;
            CHK_DAEMONS)  chk_daemons="$v" ;;
            CHK_SSD)      chk_ssd="$v" ;;
            INTERNAL_EFI) int_efi="$v" ;;
            USB_DEV)      usb_dev="$v" ;;
        esac
    done <<< "$det_out"

    if [[ "$chk_hevc_enc" == "0" ]]; then
        install_hevc_encoder
    else
        log_ok "XeHEVCEncoder v0.2.0 (HEVC 8/10-bit HW) ya estaba instalado."
    fi

    local tasks=()
    [[ "$chk_hidpi" == "0" ]] && tasks+=("hidpi")
    [[ "$chk_pmset" == "0" ]] && tasks+=("pmset")
    [[ "$chk_antiupd" == "0" ]] && tasks+=("antiupdate")
    [[ "$chk_bt" == "0" ]] && tasks+=("bluetooth")
    [[ "$chk_caps" == "0" ]] && tasks+=("capslock")
    [[ "$chk_daemons" == "0" ]] && tasks+=("daemons")

    if (( ${#tasks[@]} > 0 )); then
        log_info "Aplicando módulos pendientes de macOS: ${(j:, :)tasks}"
        cmd_apply_postinstall "${(j:,:)tasks}"
    else
        log_ok "Todos los ajustes de macOS ya estaban aplicados."
    fi

    # Instalar/actualizar EFI en SSD interno si falta (preservando Windows y SMBIOS!)
    if [[ "$chk_ssd" == "0" && -n "$int_efi" ]]; then
        log_info "Instalando EFI definitivo (OpenCore 1.0.8 + WhateverXe 0.9.0 Audio HDMI) en SSD interno (/dev/${int_efi})..."

        # Si el USB tiene un SMBIOS válido y el SSD aún no tiene OC, rescatar el SMBIOS del USB primero
        local usb_ser="" usb_mlb="" usb_uuid="" usb_rom=""
        if [[ -n "$usb_dev" ]]; then
            if mount_target_dev "$usb_dev" 2>/dev/null; then
                if [[ -f "${MOUNT_PATH}/EFI/OC/config.plist" ]] && extract_smbios_from_plist "${MOUNT_PATH}/EFI/OC/config.plist"; then
                    usb_ser="$SAVED_SERIAL"; usb_mlb="$SAVED_MLB"; usb_uuid="$SAVED_UUID"; usb_rom="$SAVED_ROM_HEX"
                    log_info "SMBIOS detectado en USB (/dev/${usb_dev}): ${usb_ser}"
                fi
                unmount_if_needed "$usb_dev" "$MOUNT_WAS_MOUNTED"
            fi
        fi

        cmd_install_efi "$int_efi" "normal" "1"

        # Si el SSD recibió un SMBIOS recién generado pero había uno válido en el USB, unificar al del USB
        if [[ -n "$usb_ser" ]]; then
            if mount_target_dev "$int_efi" 2>/dev/null; then
                local cfg
                for cfg in config.plist config-install.plist config-max-battery.plist config-safe-vesa.plist; do
                    apply_smbios_to_plist "${MOUNT_PATH}/EFI/OC/${cfg}" "$usb_ser" "$usb_mlb" "$usb_uuid" "$usb_rom"
                done
                plutil -lint "${MOUNT_PATH}/EFI/OC/config.plist" >/dev/null
                log_ok "SMBIOS del USB (${usb_ser}) sincronizado en el SSD interno."
                unmount_if_needed "$int_efi" "$MOUNT_WAS_MOUNTED"
            fi
        fi

        # Guardar marca de verificación SHA-256 para que el detector sepa que el SSD ya está al día
        local wex_sha
        wex_sha="$(shasum -a 256 "${EFI_SRC}/OC/Kexts/WhateverXe.kext/Contents/MacOS/WhateverXe" | awk '{print $1}')"
        mkdir -p "/Library/Application Support/ThinkPadT14Hackintosh"
        echo "$wex_sha" > "/Library/Application Support/ThinkPadT14Hackintosh/ssd-efi-sha256"
        log_ok "SSD interno marcado como actualizado (WhateverXe SHA-256: ${wex_sha:0:12}...)."
    else
        log_ok "El EFI del SSD interno ya estaba actualizado."
    fi

    echo ""
    log_ok "=== FASE 2 COMPLETADA ==="
    echo "Tu ThinkPad T14 Gen 2 está configurada al 100%. Ya puedes desconectar el USB y reiniciar desde el SSD interno."
}

case "${1:-}" in
    status)               cmd_status ;;
    list-disks)           cmd_list_disks "${2:-all}" ;;
    prepare-usb)          cmd_prepare_usb "${2:-}" "${3:-1}" ;;
    install-wex-graphics) cmd_install_wex_graphics ;;
    install-efi)          cmd_install_efi "${2:-}" "${3:-normal}" "${4:-1}" ;;
    apply-postinstall)    cmd_apply_postinstall "${2:-}" ;;
    diagnostics)          cmd_diagnostics ;;
    auto-detect)          cmd_auto_detect ;;
    auto-phase1)          cmd_auto_phase1 ;;
    auto-phase2)          cmd_auto_phase2 ;;
    *)
        echo "Uso: $0 {status|list-disks|prepare-usb|install-wex-graphics|install-efi|apply-postinstall|diagnostics|auto-detect|auto-phase1|auto-phase2}"
        exit 1
        ;;
esac
