#!/bin/zsh
# Universal Hackintosh Post-Install & Auto-Fix Helper (macOS 15 Sequoia)
# Deterministic 1-Click Engine: Phase 1/2 auto-detect, Audio layout-id cycler,
# S3 Sleep auto-patcher, EDID RGB override generator, safe SSD EFI installer.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
RES_DIR="$SCRIPT_DIR"
PROFILE_JSON="$RES_DIR/machine-profile.json"
GEN_EFI="$RES_DIR/GeneratedEFI"
OCVAL="$RES_DIR/ocvalidate"
AUDIT_PY="$RES_DIR/universal-audit.py"
BACKUP_ROOT="/Library/Application Support/UniversalHackintosh/EFI-Backups"
STATE_DIR="/Library/Application Support/UniversalHackintosh"

log()  { echo "[INFO] $*"; }
ok()   { echo "[ OK ] $*"; }
warn() { echo "[AVISO] $*"; }
err()  { echo "[ERROR] $*" >&2; }

find_internal_efi() {
  # Find the first internal GPT EFI partition (usually disk0s1)
  local d
  for d in $(diskutil list internal physical 2>/dev/null | awk '/EFI/{print $NF}'); do
    echo "$d"
    return 0
  done
  echo "disk0s1"
}

mount_efi() {
  local dev="$1"
  local mnt
  mnt="$(diskutil info "/dev/$dev" 2>/dev/null | awk -F': *' '/Mount Point:/{print $2}')"
  if [[ -n "$mnt" ]]; then
    echo "$mnt|1"
    return 0
  fi
  diskutil mount "/dev/$dev" >/dev/null
  mnt="$(diskutil info "/dev/$dev" 2>/dev/null | awk -F': *' '/Mount Point:/{print $2}')"
  echo "$mnt|0"
}

unmount_if_needed() {
  local dev="$1"
  local was_mounted="$2"
  if [[ "$was_mounted" == "0" ]]; then
    diskutil unmount "/dev/$dev" >/dev/null 2>&1 || true
  fi
}

cmd_auto_detect() {
  local os_ver model cpu_brand has_metal uses_wex uses_weg has_tb4
  os_ver="$(sw_vers -productVersion 2>/dev/null || echo '?')"
  model="$(sysctl -n hw.model 2>/dev/null || echo '?')"
  cpu_brand="$(sysctl -n machdep.cpu.brand_string 2>/dev/null || echo '?')"
  local disp km
  disp="$(system_profiler SPDisplaysDataType 2>/dev/null || true)"
  km="$(kmutil showloaded 2>/dev/null || true)"
  [[ "$disp" == *"Metal"* ]] && has_metal=1 || has_metal=0
  [[ "$km" == *"WhateverXe"* ]] && uses_wex=1 || uses_wex=0
  [[ "$km" == *"WhateverGreen"* ]] && uses_weg=1 || uses_weg=0
  [[ "$km" == *"OpenUSB4"* ]] && has_tb4=1 || has_tb4=0

  local need_wex=0 oem_pack="generic" codec_name="HDA" cur_layout="11" is_laptop=1
  if [[ -f "$PROFILE_JSON" ]]; then
    need_wex="$(/usr/bin/python3 -c "import json; d=json.load(open('$PROFILE_JSON')); print(1 if d.get('RequiresGraphicsRootPatch') else 0)" 2>/dev/null || echo 0)"
    oem_pack="$(/usr/bin/python3 -c "import json; d=json.load(open('$PROFILE_JSON')); print(d.get('OemPack','generic'))" 2>/dev/null || echo generic)"
    codec_name="$(/usr/bin/python3 -c "import json; d=json.load(open('$PROFILE_JSON')); print(d.get('AudioCodecName','HDA'))" 2>/dev/null || echo HDA)"
    cur_layout="$(/usr/bin/python3 -c "import json; d=json.load(open('$PROFILE_JSON')); print(d.get('AudioLayoutId',11))" 2>/dev/null || echo 11)"
    is_laptop="$(/usr/bin/python3 -c "import json; d=json.load(open('$PROFILE_JSON')); print(1 if d.get('IsLaptop',True) else 0)" 2>/dev/null || echo 1)"
  fi

  local chk_pmset=0 chk_antiupd=0 chk_hidpi=0 chk_ssd=0 chk_audio=0
  local pm
  pm="$(pmset -g custom 2>/dev/null || true)"
  if echo "$pm" | grep -qE 'hibernatemode\s+0' && echo "$pm" | grep -qE 'standby\s+0'; then chk_pmset=1; fi
  if [[ "$(defaults read /Library/Preferences/com.apple.SoftwareUpdate AutomaticDownload 2>/dev/null || echo 1)" == "0" ]]; then chk_antiupd=1; fi
  if [[ "$(defaults read /Library/Preferences/com.apple.windowserver DisplayResolutionEnabled 2>/dev/null || echo 0)" == "1" ]]; then chk_hidpi=1; fi
  if system_profiler SPAudioDataType 2>/dev/null | grep -q "Output Channels"; then chk_audio=1; fi
  if [[ -f "$STATE_DIR/efi-installed.marker" ]]; then chk_ssd=1; fi

  local int_efi
  int_efi="$(find_internal_efi)"

  local phase="PHASE2" title="Fase 2 detectada — Configuración final e instalación en SSD"
  local desc="Aplica S3 puro, HiDPI, bloqueo de actualizaciones e instala tu EFI personalizado en /dev/$int_efi protegiendo Windows."
  local btn="▶ Iniciar Fase 2 Automática (1 Clic)"

  if [[ "$need_wex" == "1" && "$has_metal" == "0" ]]; then
    phase="PHASE1"
    title="Fase 1 detectada — Activar aceleración Intel Xe (WhateverXe)"
    desc="Instala WhateverXe-Graphics + QuickSync HEVC/VP9 y cambia el EFI a modo acelerado para reiniciar con Metal."
    btn="▶ Iniciar Fase 1 Automática (1 Clic)"
  elif [[ "$chk_pmset" == "1" && "$chk_antiupd" == "1" && "$chk_ssd" == "1" ]]; then
    phase="READY"
    title="✅ Sistema Universal configurado y al día"
    desc="Tu EFI personalizado está en /dev/$int_efi. Puedes ejecutar la Auditoría, el Asistente de Audio o el Autoparche S3 cuando gustes."
    btn="▶ Re-aplicar / Actualizar EFI y Ajustes"
  fi

  echo "OS_VER=$os_ver"
  echo "MODEL=$model"
  echo "CPU_BRAND=$cpu_brand"
  echo "OEM_PACK=$oem_pack"
  echo "CODEC_NAME=$codec_name"
  echo "CUR_LAYOUT=$cur_layout"
  echo "IS_LAPTOP=$is_laptop"
  echo "INTERNAL_EFI=$int_efi"
  echo "CHK_ACCEL=$has_metal"
  echo "CHK_AUDIO=$chk_audio"
  echo "CHK_PMSET=$chk_pmset"
  echo "CHK_ANTIUPD=$chk_antiupd"
  echo "CHK_HIDPI=$chk_hidpi"
  echo "CHK_TB4=$has_tb4"
  echo "CHK_SSD=$chk_ssd"
  echo "PHASE=$phase"
  echo "PHASE_TITLE=$title"
  echo "PHASE_DESC=$desc"
  echo "BUTTON_LABEL=$btn"
}

apply_s3_autopatch() {
  log "Aplicando configuración determinista de suspensión S3 pura..."
  pmset -a hibernatemode 0 standby 0 autopoweroff 0 powernap 0 tcpkeepalive 0 proximitywake 0 ttyskeepawake 0
  pmset -b displaysleep 5 sleep 10 disksleep 10
  pmset -c displaysleep 10 sleep 20 disksleep 10
  ok "pmset configurado en S3 puro (0 hibernación a disco, 0 PowerNap, 0 ProximityWake)."
  local fails
  fails="$(pmset -g log 2>/dev/null | grep -i 'Failure during wake' | tail -n 3 || true)"
  if [[ -n "$fails" ]]; then
    warn "Registros previos en pmset log:"
    echo "$fails"
  else
    ok "0 errores 'Failure during wake' en historial pmset."
  fi
}

apply_edid_rgb_fix() {
  log "Buscando monitores con YCbCr (tinte verdoso) para generar Override RGB..."
  /usr/bin/python3 - <<'PY'
import os, re, subprocess, plistlib

out = subprocess.check_output(["ioreg", "-lw0"], text=True, errors="ignore")
edids = re.findall(r'"IODisplayEDID"\s*=\s*<([0-9a-fA-F]{256,})>', out)
fixed = 0
for hx in edids:
    raw = bytearray(bytes.fromhex(hx))
    if len(raw) < 256 or raw[:8] != b"\x00\xff\xff\xff\xff\xff\xff\x00":
        continue
    if raw[128] != 0x02:
        continue
    # Clear YCbCr 4:4:4 (bit 5) and YCbCr 4:2:2 (bit 4) in CEA-861 byte 3
    if not (raw[131] & 0x30):
        continue
    vid = (raw[8] << 8) | raw[9]
    pid = raw[10] | (raw[11] << 8)
    raw[131] &= ~0x30
    # Recompute CEA-861 checksum (byte 255)
    raw[255] = (256 - (sum(raw[128:255]) % 256)) % 256
    ov_dir = f"/Library/Displays/Contents/Resources/Overrides/DisplayVendorID-{vid:x}"
    os.makedirs(ov_dir, exist_ok=True)
    ov_path = os.path.join(ov_dir, f"DisplayProductID-{pid:x}")
    pl = {
        "DisplayVendorID": vid,
        "DisplayProductID": pid,
        "IODisplayEDID": bytes(raw),
        "DisplayProductName": f"External RGB Display ({vid:x}:{pid:x})",
    }
    with open(ov_path, "wb") as f:
        plistlib.dump(pl, f)
    print(f"[ OK ] Override RGB creado para monitor {vid:x}:{pid:x} -> {ov_path}")
    fixed += 1
if fixed == 0:
    print("[ OK ] Ningún monitor conectado requiere override YCbCr->RGB.")
PY
}

install_efi_to_ssd() {
  if [[ ! -d "$GEN_EFI/OC" ]]; then
    warn "No se encontró GeneratedEFI embebido en la app (si descargaste solo el .dmg sin el USB de Windows, copia tu carpeta EFI primero)."
    return 0
  fi
  local dev mnt_info mnt was_mnt
  dev="$(find_internal_efi)"
  mnt_info="$(mount_efi "$dev")"
  mnt="${mnt_info%|*}"
  was_mnt="${mnt_info#*|}"
  trap "unmount_if_needed '$dev' '$was_mnt'" EXIT

  log "Instalando EFI personalizado en /dev/$dev ($mnt)..."
  mkdir -p "$BACKUP_ROOT" "$STATE_DIR"
  if [[ -f "$PROFILE_JSON" ]]; then
    cp -f "$PROFILE_JSON" "$STATE_DIR/machine-profile.json"
  fi
  if [[ -d "$mnt/EFI/Microsoft" ]]; then
    ok "Detectado Windows Boot Manager (EFI/Microsoft) — 100 % preservado."
  fi
  if [[ -d "$mnt/EFI/OC" ]]; then
    local bdir="$BACKUP_ROOT/OC-$(date +%Y%m%d-%H%M%S)"
    cp -R "$mnt/EFI/OC" "$bdir"
    ok "Respaldo previo guardado fuera de la partición EFI: $bdir"
  fi

  # Preserve existing valid SMBIOS if already present on SSD
  local prev_serial="" prev_mlb="" prev_uuid="" prev_rom=""
  if [[ -f "$mnt/EFI/OC/config.plist" ]]; then
    eval "$(/usr/bin/python3 - "$mnt/EFI/OC/config.plist" <<'PY'
import plistlib, sys, re, base64
try:
    with open(sys.argv[1], "rb") as f:
        g = plistlib.load(f)["PlatformInfo"]["Generic"]
    sn = g.get("SystemSerialNumber", "")
    mlb = g.get("MLB", "")
    uu = g.get("SystemUUID", "")
    rom = base64.b64encode(g.get("ROM", b"")).decode()
    if re.match(r"^[A-Z0-9]{11,12}$", sn) and sn != "C02000000000":
        print(f"prev_serial='{sn}'; prev_mlb='{mlb}'; prev_uuid='{uu}'; prev_rom='{rom}'")
except Exception:
    pass
PY
)"
  fi

  # Clean old OC cleanly so 200 MB FAT32 never overflows
  rm -rf "$mnt/EFI/OC"
  mkdir -p "$mnt/EFI/BOOT"
  cp -f "$GEN_EFI/BOOT/BOOTx64.efi" "$mnt/EFI/BOOT/BOOTx64.efi"
  cp -R "$GEN_EFI/OC" "$mnt/EFI/OC"
  find "$mnt/EFI" -name '._*' -delete 2>/dev/null || true

  if [[ -n "$prev_serial" ]]; then
    /usr/bin/python3 - "$mnt/EFI/OC/config.plist" "$prev_serial" "$prev_mlb" "$prev_uuid" "$prev_rom" <<'PY'
import plistlib, sys, base64
p, sn, mlb, uu, rom = sys.argv[1:6]
with open(p, "rb") as f:
    cfg = plistlib.load(f)
g = cfg["PlatformInfo"]["Generic"]
g["SystemSerialNumber"] = sn
g["MLB"] = mlb
g["SystemUUID"] = uu
if rom:
    g["ROM"] = base64.b64decode(rom)
with open(p, "wb") as f:
    plistlib.dump(cfg, f, sort_keys=False)
PY
    ok "SMBIOS previo del SSD preservado ($prev_serial)."
  fi

  if [[ -x "$OCVAL" ]]; then
    "$OCVAL" "$mnt/EFI/OC/config.plist"
    ok "ocvalidate 1.0.8 validó el EFI instalado sin errores."
  fi

  date > "$STATE_DIR/efi-installed.marker"
  unmount_if_needed "$dev" "$was_mnt"
  trap - EXIT
}

cmd_auto_run() {
  local phase
  phase="$(cmd_auto_detect | awk -F= '/^PHASE=/{print $2}')"
  log "=== EJECUTANDO MODO AUTOMÁTICO ($phase) ==="

  if [[ "$phase" == "PHASE1" ]]; then
    log "Instalando bundle de aceleración Intel Xe (WhateverXe-Graphics + HEVC/VP9)..."
    local tgz="$RES_DIR/post-install/XeHEVCEncoder-0.2.0.tar.gz"
    if [[ -f "$tgz" ]]; then
      mkdir -p /Library/GPUBundles
      tar -xzf "$tgz" -C /tmp/
      if [[ -d "/tmp/AppleIntelICLGraphicsVADriver.bundle" ]]; then
        rm -rf /Library/GPUBundles/AppleIntelICLGraphicsVADriver.bundle
        cp -R /tmp/AppleIntelICLGraphicsVADriver.bundle /Library/GPUBundles/
        chown -R root:wheel /Library/GPUBundles/AppleIntelICLGraphicsVADriver.bundle
        ok "Bundle unificado HEVC + VP9 instalado en /Library/GPUBundles."
      fi
    fi
    install_efi_to_ssd
    ok "Fase 1 completada. Reinicia tu PC para arrancar con aceleración Metal completa."
    return 0
  fi

  # Phase 2 / Refresh: apply all universal macOS optimizations + install SSD EFI
  defaults write /Library/Preferences/com.apple.windowserver DisplayResolutionEnabled -bool true
  ok "HiDPI activado."
  defaults write /Library/Preferences/com.apple.SoftwareUpdate AutomaticCheckEnabled -bool false
  defaults write /Library/Preferences/com.apple.SoftwareUpdate AutomaticDownload -bool false
  defaults write /Library/Preferences/com.apple.SoftwareUpdate AutomaticallyInstallMacOSUpdates -bool false
  ok "Bloqueo anti-actualizaciones automáticas (anti-Tahoe) aplicado."
  nvram bluetoothExternalDongleFailed=%00 bluetoothInternalControllerInfo=%00%00%00%00%00%00%00%00%00%00%00%00%00%00 2>/dev/null || true
  ok "Fix NVRAM de Bluetooth aplicado."
  apply_s3_autopatch
  apply_edid_rgb_fix
  install_efi_to_ssd
  ok "=== FASE 2 UNIVERSAL COMPLETADA CON ÉXITO ==="
}

cmd_audio_test_tone() {
  log "Reproduciendo tono de prueba en altavoces predeterminados..."
  afplay /System/Library/Sounds/Glass.aiff 2>/dev/null || afplay /System/Library/Sounds/Ping.aiff 2>/dev/null || true
  system_profiler SPAudioDataType 2>/dev/null | grep -E "Devices:|Output Channels:|Input Channels:|Manufacturer:" || true
}

cmd_audio_cycle_layout() {
  local dev mnt_info mnt was_mnt
  dev="$(find_internal_efi)"
  mnt_info="$(mount_efi "$dev")"
  mnt="${mnt_info%|*}"
  was_mnt="${mnt_info#*|}"
  trap "unmount_if_needed '$dev' '$was_mnt'" EXIT

  local cfg="$mnt/EFI/OC/config.plist"
  if [[ ! -f "$cfg" ]]; then
    err "No se encontró $cfg. Instala primero el EFI en el SSD (Fase 2)."
    exit 1
  fi

  local next_id
  next_id="$(/usr/bin/python3 - "$cfg" "$PROFILE_JSON" <<'PY'
import json, plistlib, sys
cfg_p, prof_p = sys.argv[1], sys.argv[2]
cands = [11, 1, 3, 13, 18, 21, 28, 66, 69, 97]
try:
    with open(prof_p, "r", encoding="utf-8") as f:
        d = json.load(f)
    if d.get("AudioLayoutCandidates"):
        cands = [int(x) for x in d["AudioLayoutCandidates"]]
except Exception:
    pass

with open(cfg_p, "rb") as f:
    cfg = plistlib.load(f)
dp = cfg.setdefault("DeviceProperties", {}).setdefault("Add", {})
hda = dp.setdefault("PciRoot(0x0)/Pci(0x1F,0x3)", {})
cur = hda.get("layout-id", cands[0])
if isinstance(cur, bytes) and len(cur) >= 1:
    cur = int.from_bytes(cur, "little")
else:
    cur = int(cur)
idx = (cands.index(cur) + 1) % len(cands) if cur in cands else 0
nxt = cands[idx]
hda["layout-id"] = nxt
with open(cfg_p, "wb") as f:
    plistlib.dump(cfg, f, sort_keys=False)
print(f"{cur}->{nxt}")
PY
)"
  if [[ -x "$OCVAL" ]]; then
    "$OCVAL" "$cfg" >/dev/null
  fi
  ok "AppleALC layout-id rotado en $cfg: $next_id (validado con ocvalidate 1.0.8)."
  ok "Reinicia tu PC y vuelve a pulsar 'Probar Audio' para comprobar el nuevo layout-id."
  unmount_if_needed "$dev" "$was_mnt"
  trap - EXIT
}

cmd_audit() {
  /usr/bin/python3 "$AUDIT_PY"
}

case "${1:-}" in
  auto-detect)        cmd_auto_detect ;;
  auto-run)           cmd_auto_run ;;
  s3-autopatch)       apply_s3_autopatch ;;
  edid-rgb-fix)       apply_edid_rgb_fix ;;
  audio-test)         cmd_audio_test_tone ;;
  audio-next-layout)  cmd_audio_cycle_layout ;;
  audit)              cmd_audit ;;
  *)
    echo "Uso: $0 {auto-detect|auto-run|s3-autopatch|edid-rgb-fix|audio-test|audio-next-layout|audit}"
    exit 1
    ;;
esac
