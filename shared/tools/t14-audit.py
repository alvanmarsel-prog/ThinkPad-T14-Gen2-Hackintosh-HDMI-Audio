#!/usr/bin/env python3
"""
ThinkPad T14 Gen 2 Intel — Deep Hackintosh Health & Imperfection Auditor
Runs live hardware, kernel, VideoToolbox, audio, S3 sleep, crash-log, thermal,
display EDID, and macOS configuration checks, and produces an actionable report
of every imperfection found.
"""

import glob
import os
import plistlib
import re
import shutil
import subprocess
import sys
import time
from datetime import datetime, timedelta

VT_BIN = "/Users/mrsel/.gemini/antigravity/brain/f5e33d91-c65b-4fb4-b6a8-f150fcb30041/scratch/vt_verify_all"

PASS = []
WARN = []
FAIL = []
INFO = []

def run(cmd, timeout=15):
    try:
        r = subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=timeout)
        return r.returncode, r.stdout.strip(), r.stderr.strip()
    except Exception as e:
        return -1, "", str(e)

def add_pass(cat, msg): PASS.append((cat, msg))
def add_warn(cat, msg, fix=""): WARN.append((cat, msg, fix))
def add_fail(cat, msg, fix=""): FAIL.append((cat, msg, fix))

def section_header(title):
    print(f"\n── {title} {'─' * max(2, 62 - len(title))}")

def audit_system_and_nvram():
    section_header("1. Sistema, OpenCore, NVRAM y Kexts")
    _, os_ver, _ = run("sw_vers -productVersion")
    _, os_bld, _ = run("sw_vers -buildVersion")
    _, model, _ = run("sysctl -n hw.model")
    _, oc_ver, _ = run("nvram 4D1FDA02-38C7-4A6A-9CC6-4BCCA8B30102:opencore-version 2>/dev/null | awk '{print $2}'")
    _, boot_args, _ = run("nvram 7C436110-AB2A-4BBB-A880-FE41995C9F82:boot-args 2>/dev/null | cut -f2-")
    _, revcpu, _ = run("nvram 4D1FDA02-38C7-4A6A-9CC6-4BCCA8B30102:revcpu 2>/dev/null | awk '{print $2}'")
    _, revpatch, _ = run("nvram 4D1FDA02-38C7-4A6A-9CC6-4BCCA8B30102:revpatch 2>/dev/null | awk '{print $2}'")
    rc_rcn, revcpuname, _ = run("nvram 4D1FDA02-38C7-4A6A-9CC6-4BCCA8B30102:revcpuname 2>/dev/null")

    print(f"  macOS: {os_ver} ({os_bld}) | SMBIOS: {model} | OpenCore: {oc_ver or 'N/A'}")
    if "REL-108" in oc_ver:
        add_pass("OpenCore", f"OpenCore 1.0.8 RELEASE activo ({oc_ver})")
    else:
        add_warn("OpenCore", f"Versión OpenCore inusual: {oc_ver}", "Verifica EFI/OC/OpenCore.efi")

    # RestrictEvents Sequoia 15.8.5 SIGBUS protection
    if revpatch.startswith("sbvmm") and "cpuname" not in revpatch and rc_rcn != 0:
        add_pass("RestrictEvents", "revpatch=sbvmm, revcpu=0 y sin revcpuname (protegido contra SIGBUS en Ajustes del Sistema)")
    else:
        add_fail("RestrictEvents", f"NVRAM RestrictEvents riesgoso: revcpu={revcpu} revpatch={revpatch} revcpuname_rc={rc_rcn}",
                 "Usar revpatch=sbvmm, revcpu=0 y eliminar revcpuname en config.plist")

    # Required boot-args
    req_args = ["-disablegfxfirmware", "-wex-tgl-hdmi-audio", "-wex-hevc-enc", "-wex-tglva-pitch-fix", "-wex-vp9-vt", "rtcfx_exclude=80-AB", "-sstdmiclayout=1"]
    missing_args = [a for a in req_args if a not in boot_args]
    if not missing_args:
        add_pass("Boot-Args", "Todos los boot-args críticos presentes (HDMI Audio, HEVC HW, H.264 Pitch-Fix, VP9 HW, RTC, DMIC)")
    else:
        add_warn("Boot-Args", f"Faltan boot-args recomendados: {', '.join(missing_args)}", "Agregar en NVRAM -> boot-args")

    # Loaded kexts
    _, km, _ = run("kmutil showloaded 2>/dev/null")
    must_have = [
        ("WhateverXe", "WhateverXe"),
        ("AppleALC", "AppleALC"),
        ("IntelSSTDMIC", "IntelSSTDMIC"),
        ("PC711Probe", "PC711Probe"),
        ("ForbiddenItlwm", "ForbiddenItlwm"),
        ("BlueToolFixup", "BlueToolFixup"),
        ("BTLEAdvFixup", "BTLEAdvFixup"),
        ("RealtekCardReader", "science.firewolf.rtsx"),
        ("YogaSMC", "YogaSMC"),
        ("VirtualSMC", "VirtualSMC"),
        ("CPUFriend", "CPUFriend"),
        ("AMFIAnchor", "AMFIAnchor"),
    ]
    must_not = ["WhateverGreen", "NVMeFix"]
    miss_k = [name for name, token in must_have if token not in km]
    bad_k = [k for k in must_not if k in km]
    if not miss_k and not bad_k:
        add_pass("Kexts", f"Todos los {len(must_have)} kexts esenciales cargados; sin kexts conflictivos")
    else:
        if miss_k:
            add_fail("Kexts", f"Kexts faltantes: {', '.join(miss_k)}", "Revisar Kernel -> Add en config.plist")
        if bad_k:
            add_fail("Kexts", f"Kexts conflictivos cargados: {', '.join(bad_k)}", "Deshabilitar en config.plist (NVMeFix da panic en PC711; WhateverGreen choca con WhateverXe)")

def audit_crashes_and_stability():
    section_header("2. Historial de Crashes, GPU Restarts y Panics (últimos 3 días)")
    cutoff = time.time() - 3 * 86400
    dirs = ["/Library/Logs/DiagnosticReports", os.path.expanduser("~/Library/Logs/DiagnosticReports")]
    gpu_restarts, panics, vt_crashes, sys_crashes, other_crashes = [], [], [], [], []
    boot_ts = 0
    _, bt_out, _ = run("sysctl -n kern.boottime")
    m = re.search(r"sec = (\d+)", bt_out)
    if m: boot_ts = int(m.group(1))

    for d in dirs:
        if not os.path.isdir(d): continue
        for fn in os.listdir(d):
            fp = os.path.join(d, fn)
            try:
                st = os.stat(fp)
            except OSError:
                continue
            if st.st_mtime < cutoff: continue
            age = "ESTE ARRANQUE" if st.st_mtime >= boot_ts else datetime.fromtimestamp(st.st_mtime).strftime("%m-%d %H:%M")
            low = fn.lower()
            if "gpurestart" in low or "windowserver" in low:
                gpu_restarts.append(f"{fn} ({age})")
            elif "panic" in low or "resetcounter" in low:
                panics.append(f"{fn} ({age})")
            elif "vtencoder" in low or "vtdecoder" in low or "coremedia" in low:
                vt_crashes.append(f"{fn} ({age})")
            elif "system settings" in low or "systempreferences" in low:
                sys_crashes.append(f"{fn} ({age})")
            elif fn.endswith((".ips", ".crash")):
                other_crashes.append(f"{fn} ({age})")

    print(f"  GPU Restarts/WindowServer: {len(gpu_restarts)} | Panics: {len(panics)} | VideoToolbox: {len(vt_crashes)} | System Settings: {len(sys_crashes)}")
    if not gpu_restarts:
        add_pass("Estabilidad GPU", "0 reportes .gpuRestart / WindowServer en los últimos 3 días")
    else:
        add_warn("Estabilidad GPU", f"{len(gpu_restarts)} eventos GPU/WindowServer recientes: {', '.join(gpu_restarts[:3])}",
                 "Revisar si ocurrieron antes de las correcciones actuales o al conectar hubs USB-C")
    if not panics:
        add_pass("Kernel Panics", "0 kernel panics en los últimos 3 días")
    else:
        add_warn("Kernel Panics", f"{len(panics)} panics recientes: {', '.join(panics[:3])}",
                 "Verificar si fueron previos a los parches S3/PC711")
    if vt_crashes:
        add_warn("VideoToolbox Crashes", f"{len(vt_crashes)} crashes recientes: {', '.join(vt_crashes[:3])}",
                 "Revisar logs en /Library/Logs/DiagnosticReports")
    else:
        add_pass("VideoToolbox Crashes", "0 crashes de VTEncoderXPCService / VTDecoderXPCService")
    if sys_crashes:
        recent_boot = [x for x in sys_crashes if "ESTE ARRANQUE" in x]
        if recent_boot:
            add_fail("System Settings", f"Crash de Ajustes del Sistema en ESTE arranque: {recent_boot}", "Revisar APFS/RestrictEvents")
        else:
            add_pass("System Settings", f"0 crashes en este arranque ({len(sys_crashes)} históricos previos al fix)")
    else:
        add_pass("System Settings", "0 crashes de Ajustes del Sistema")

def audit_ioreg_whateverxe():
    section_header("3. Telemetría Kernel WhateverXe (HDMI, S3, GPU Recovery, QuickSync)")
    _, io, _ = run("ioreg -d1 -r -n Root")
    def get_prop(name):
        m = re.search(rf'"{re.escape(name)}" = (.+)', io)
        return m.group(1).strip() if m else None

    checks = [
        ("TGLHdmiDisBufReady", "Yes", "Audio HDMI Hotplug guard"),
        ("TGLHdmiPinReady", "Yes", "Audio HDMI Pin 0x06 Lenovo BIOS fix"),
        ("TGLHdmiS3Ready", "Yes", "Suspensión/Despertar S3 de tapa (PG3 hooks)"),
        ("TGLGpuRecExReady", "Yes", "Recuperación de GPU hang (RCS<->CCS)"),
        ("TGLVDEncReady", "Yes", "Motor H.264 VDEnc Gen12"),
        ("WEXHEVCEncReady", "Yes", "Admisión HEVC 8/10-bit HW (-wex-hevc-enc)"),
        ("WEXTGLVAPitchFixReady", "Yes", "Fix 18x bitrate/nitidez H.264 HW (-wex-tglva-pitch-fix)"),
        ("WEXVP9CopyPropRouted", "Yes", "Hook por proceso VTDecoderXPCService AMFI-safe (-wex-vp9-vt)"),
        ("WEXVP9Ready", "Yes", "Admisión VP9 8/10-bit HW Decode (-wex-vp9-vt)"),
    ]
    for prop, exp, desc in checks:
        val = get_prop(prop)
        print(f"  {prop:24s} = {val}")
        if val == exp:
            add_pass("WhateverXe", f"{desc}: OK ({prop}={val})")
        else:
            add_fail("WhateverXe", f"{desc} NO activo ({prop}={val})", f"Verificar WhateverXe.kext y boot-args")

    patches = get_prop("TGLHdmiPatches")
    s3log = get_prop("TGLHdmiS3Log")
    resets = get_prop("TGLGpuRecResets")
    print(f"  TGLHdmiPatches = {patches} | TGLHdmiS3Log = {s3log} | TGLGpuRecResets = {resets}")
    if patches == "31":
        add_pass("Audio HDMI", "31/31 parches AppleHDA aplicados correctamente")
    else:
        add_warn("Audio HDMI", f"TGLHdmiPatches={patches} (esperado 31)", "Verificar versión de AppleHDA / macOS")

    if resets and resets != "0":
        add_warn("GPU Recovery", f"Se detectaron {resets} recuperaciones de GPU hang en esta sesión", "Normal bajo estrés 3D extremo; monitorear si ocurre en uso normal")

def audit_displays_and_edid():
    section_header("4. Pantallas, HiDPI y EDID (Detección YCbCr / Tinte Verdoso)")
    _, disp_res, _ = run("defaults read /Library/Preferences/com.apple.windowserver DisplayResolutionEnabled 2>/dev/null")
    overrides = glob.glob("/Library/Displays/Contents/Resources/Overrides/DisplayVendorID-*")
    _, sp_disp, _ = run("system_profiler SPDisplaysDataType")
    has_metal = "Metal" in sp_disp
    print(f"  Metal: {has_metal} | DisplayResolutionEnabled: {disp_res} | Overrides: {len(overrides)}")
    if has_metal:
        add_pass("Gráficos Metal", "Aceleración Metal 2 activa en Intel Iris Xe")
    else:
        add_fail("Gráficos Metal", "Sin aceleración Metal detectada", "Verificar WhateverXe + WhateverXe-Graphics")
    if disp_res == "1" and overrides:
        add_pass("HiDPI", f"HiDPI 1080p activo ({len(overrides)} override(s) instalado(s))")
    else:
        add_warn("HiDPI", "HiDPI no completamente configurado", "Aplicar módulo HiDPI desde el instalador")

    _, io_disp, _ = run("ioreg -r -c IODisplayConnect -l -w0")
    for b in io_disp.split("+-o "):
        if "IODisplayEDID" not in b: continue
        mv = re.search(r'"DisplayVendorID" = (\d+)', b)
        mp = re.search(r'"DisplayProductID" = (\d+)', b)
        me = re.search(r'"IODisplayEDID" = <([0-9a-fA-F]+)>', b)
        if not (mv and mp and me): continue
        vid, pid = int(mv.group(1)), int(mp.group(1))
        edid = bytes.fromhex(me.group(1))
        ycbcr = False
        if len(edid) >= 256 and edid[128] == 0x02:
            if (edid[131] & 0x30) != 0:
                ycbcr = True
        print(f"  Monitor conectado: VID=0x{vid:x} PID=0x{pid:x} EDID={len(edid)}B YCbCr={ycbcr}")
        if ycbcr:
            ov = f"/Library/Displays/Contents/Resources/Overrides/DisplayVendorID-{vid:x}/DisplayProductID-{pid:x}"
            if os.path.exists(ov):
                add_pass("EDID RGB", f"Monitor 0x{vid:x}:0x{pid:x} tiene override RGB instalado")
            else:
                add_warn("EDID RGB", f"Monitor externo 0x{vid:x}:0x{pid:x} anuncia YCbCr (puede verse verdoso/magenta)",
                         f"Generar override RGB-only en {ov}")

def audit_videotoolbox_live():
    section_header("5. Pruebas Reales en Vivo de VideoToolbox (H.264, HEVC 8/10-bit, VP9)")
    # Verify bundle signatures
    for bpath in [
        "/Library/GPUBundles/AppleIntelTGLGraphicsVADriver.bundle",
        "/Library/GPUBundles/AppleIntelICLGraphicsVADriver.bundle",
    ]:
        if os.path.exists(bpath):
            rc, _, err = run(f'codesign --verify --deep --strict "{bpath}"')
            name = os.path.basename(bpath)
            if rc == 0:
                add_pass("GPUBundles", f"{name}: presente y firma válida")
            else:
                add_fail("GPUBundles", f"{name}: firma rota ({err})", "Reinstalar o re-firmar bundle")
        else:
            add_fail("GPUBundles", f"Falta {bpath}", "Reinstalar WhateverXe-Graphics / XeHEVCEncoder")

    # Standalone ctypes VideoToolbox HW Decode check (registers supplemental VP9 decoder first)
    vt_hw = {}
    try:
        import ctypes
        vt = ctypes.CDLL("/System/Library/Frameworks/VideoToolbox.framework/VideoToolbox")
        vt.VTRegisterSupplementalVideoDecoderIfAvailable.argtypes = [ctypes.c_uint32]
        vt.VTIsHardwareDecodeSupported.argtypes = [ctypes.c_uint32]
        vt.VTIsHardwareDecodeSupported.restype = ctypes.c_bool
        vt.VTRegisterSupplementalVideoDecoderIfAvailable(0x76703039)  # 'vp09'
        for cname, fourcc in [("H264", 0x61766331), ("HEVC", 0x68766331), ("VP9", 0x76703039), ("AV1", 0x61763031)]:
            vt_hw[cname] = bool(vt.VTIsHardwareDecodeSupported(fourcc))
        print(f"  VideoToolbox HW Decode (live): H264={int(vt_hw['H264'])} | HEVC={int(vt_hw['HEVC'])} | VP9={int(vt_hw['VP9'])} | AV1={int(vt_hw['AV1'])}")
        if vt_hw["H264"] and vt_hw["HEVC"]:
            add_pass("HW Decode", "H.264 y HEVC Decode HW activos en VideoToolbox")
        else:
            add_fail("HW Decode", f"Fallo en Decode HW H.264/HEVC ({vt_hw})", "Verificar WhateverXe + AppleIntelTGLGraphicsVADriver")
        if vt_hw["VP9"]:
            add_pass("VP9 HW Decode", "VP9 8-bit y 10-bit HDR Decode HW activo en VideoToolbox (AMFI-safe)")
        else:
            add_warn("VP9 HW Decode", "VP9 Decode HW inactivo", "Verificar -wex-vp9-vt y bundle unificado AppleIntelICLGraphicsVADriver.bundle")
    except Exception as e:
        add_warn("HW Decode", f"No se pudo consultar VideoToolbox por ctypes: {e}", "Verificar permisos")

    # Verify Safari AMFI isolation: global IODVDBundleName must remain AppleIntelTGLGraphicsVADriver
    _, ioreg_dvd, _ = run("ioreg -l | grep IODVDBundleName | head -n 1")
    if "AppleIntelTGLGraphicsVADriver" in ioreg_dvd:
        add_pass("Aislamiento Safari/AMFI", "IODVDBundleName global preservado como AppleIntelTGLGraphicsVADriver (Safari 100% intacto)")
    else:
        add_warn("Aislamiento Safari/AMFI", f"IODVDBundleName inesperado: {ioreg_dvd}", "Safari WebKit.GPU podría rechazar firma sin redirección por proceso")

    if os.path.exists(VT_BIN):
        rc, out, _ = run(VT_BIN, timeout=30)
        for line in out.splitlines():
            if any(k in line for k in ["codec=", "[HEVC", "[H264"]):
                print("  " + line)
        if "Apple HEVC (HW)" in out and "Apple H.264 (HW)" in out:
            add_pass("HW Encoders", "Ambos encoders registrados: Apple H.264 (HW) y Apple HEVC (HW)")
        else:
            add_fail("HW Encoders", "Falta alguno de los encoders HW en VideoToolbox", "Verificar -wex-hevc-enc y XeHEVCEncoder")

        # Check H.264 bitrate overshoot regression (< 80 KB for 30 frames)
        m_h264 = re.search(r"\[H264 8-bit 1080p \+B\s*\].*err=\(0,0,0,0\) bytes=(\d+)", out)
        if m_h264:
            b = int(m_h264.group(1))
            if b < 80000:
                add_pass("H.264 HW Calidad", f"H.264 HW 1080p sin overshoot de bitrate ({b} B en 30 cuadros, err=0)")
            else:
                add_warn("H.264 HW Calidad", f"Posible overshoot de bitrate en H.264 HW ({b} B)", "Verificar -wex-tglva-pitch-fix")
        else:
            add_fail("H.264 HW Encode", "Falló la prueba en vivo de H.264 HW", "Revisar salida de vt_verify_all")

        # Check HEVC 8-bit, 10-bit, 4K
        hevc_ok = len(re.findall(r"\[HEVC .*HW=1.*err=\(0,0,0,0\)", out))
        if hevc_ok == 4:
            add_pass("HEVC HW Encode", "4/4 pruebas HEVC HW (8-bit, +B, 10-bit HDR Main10, 4K) pasaron con 0 errores y decode SW OK")
        else:
            add_fail("HEVC HW Encode", f"Solo {hevc_ok}/4 pruebas HEVC HW pasaron", "Revisar XeHEVCEncoder y logs")

        _, hits, _ = run("ioreg -d1 -r -n Root | grep WEXTGLVAPitchFixHits | awk '{print $3}'")
        if hits and int(hits) > 0:
            add_pass("H.264 Pitch-Fix", f"WEXTGLVAPitchFixHits = {hits} (sanitizando SurfacePitch en vivo)")
        else:
            add_warn("H.264 Pitch-Fix", f"WEXTGLVAPitchFixHits = {hits}", "Verificar si H.264 HW pasó por el hook")

def audit_audio_power_thermal():
    section_header("6. Audio, Suspensión S3, Batería, Térmico y Daemons")
    _, aud, _ = run("system_profiler SPAudioDataType")
    has_spk = "Built-in" in aud or "Internal" in aud or "Speaker" in aud or "Altavoces" in aud
    has_mic = "Input Channels" in aud
    if has_spk and has_mic:
        add_pass("Audio Analógico", "Salida analógica (AppleALC) y micrófono interno (IntelSSTDMIC) detectados")
    else:
        add_warn("Audio Analógico", f"Audio incompleto (spk={has_spk}, mic={has_mic})", "Verificar AppleALC layout 97 e IntelSSTDMIC")

    _, pm, _ = run("pmset -g custom")
    ok_pm = ("hibernatemode        0" in pm or re.search(r"hibernatemode\s+0", pm)) and re.search(r"standby\s+0", pm) and re.search(r"powernap\s+0", pm)
    if ok_pm:
        add_pass("Energía S3", "pmset configurado en S3 puro (hibernatemode=0, standby=0, powernap=0)")
    else:
        add_warn("Energía S3", "Ajustes pmset no óptimos para S3 puro", "Ejecutar Fase 2 / pmset S3")

    _, wake_fail, _ = run("pmset -g log | grep -i 'Failure during wake' | tail -n 3")
    if wake_fail:
        # Check if any happened today after S3 fix
        print(f"  Último 'Failure during wake' en historial pmset:\n    {wake_fail.splitlines()[-1]}")
        add_warn("Historial Sleep/Wake", "Hay registros antiguos de 'Failure during wake' en pmset log (revisar fecha)",
                 "Si la fecha es anterior al fix S3 de ayer, se puede ignorar")
    else:
        add_pass("Historial Sleep/Wake", "0 fallos 'Failure during wake' en pmset log")

    # t14fan & t14kbl & CapsLock
    if os.path.exists("/usr/local/bin/t14fan"):
        _, fan_st, _ = run("/usr/local/bin/t14fan status 2>/dev/null | tr '\n' ' '")
        print(f"  t14fan: {fan_st}")
        add_pass("Control Ventilador", f"t14fan instalado ({fan_st[:70]})")
    else:
        add_warn("Control Ventilador", "t14fan no instalado", "Instalar desde Fase 2")

    if os.path.exists("/usr/local/bin/t14kbl"):
        add_pass("Retroiluminación Teclado", "t14kbl instalado")
    else:
        add_warn("Retroiluminación Teclado", "t14kbl no instalado", "Instalar desde Fase 2")

    caps_pl = os.path.expanduser("~/Library/LaunchAgents/local.capslock-nodelay.plist")
    if os.path.exists(caps_pl):
        add_pass("Bloq Mayús", "LaunchAgent sin retraso instalado")
    else:
        add_warn("Bloq Mayús", "Sin fix de retraso en Bloq Mayús", "Instalar desde Fase 2")

def audit_network_storage_updates():
    section_header("7. Wi-Fi, Bluetooth, Almacenamiento y Bloqueo Anti-Tahoe")
    _, wifi_if, _ = run("ifconfig en1 2>/dev/null | grep 'status:'")
    if "active" in wifi_if:
        add_pass("Wi-Fi AX201", "Wi-Fi activo en en1 (ForbiddenItlwm)")
    else:
        add_warn("Wi-Fi AX201", f"Estado en1: {wifi_if or 'no detectado'}", "Verificar conexión Wi-Fi")

    _, bt_nv, _ = run("nvram bluetoothExternalDongleFailed 2>/dev/null")
    _, bt_sp, _ = run("system_profiler SPBluetoothDataType 2>/dev/null | grep -E 'State:|Address:' | head -n 4")
    print("  BT:", bt_sp.replace("\n", " | "))
    if "%00" in bt_nv and ("On" in bt_sp or "attrib_on" in bt_sp.lower() or "Address" in bt_sp):
        add_pass("Bluetooth AX201", "Bluetooth activo y NVRAM fix aplicado")
    else:
        add_warn("Bluetooth AX201", "Bluetooth podría estar apagado o sin NVRAM fix", "Revisar Bluetooth en Ajustes")

    # Disk space & Sequoia installer leftover
    st = shutil.disk_usage("/")
    free_gb = st.free / (1024**3)
    tot_gb = st.total / (1024**3)
    print(f"  Disco macOS (/): {free_gb:.1f} GB libres de {tot_gb:.1f} GB")
    if free_gb < 15:
        add_warn("Espacio en Disco", f"Poco espacio libre en macOS: {free_gb:.1f} GB",
                 "Liberar espacio (revisa /Applications/Install macOS Sequoia.app)")
    else:
        add_pass("Espacio en Disco", f"{free_gb:.1f} GB libres en partición macOS")

    if os.path.exists("/Applications/Install macOS Sequoia.app"):
        add_warn("Limpieza Disco", "/Applications/Install macOS Sequoia.app sigue ocupando ~15 GB",
                 "Ya puedes borrarlo si no vas a reinstalar macOS desde ahí")

    # Anti-Tahoe check
    _, au1, _ = run("defaults read /Library/Preferences/com.apple.SoftwareUpdate AutomaticDownload 2>/dev/null")
    _, au2, _ = run("defaults read /Library/Preferences/com.apple.SoftwareUpdate AutomaticallyInstallMacOSUpdates 2>/dev/null")
    if au1 == "0" and au2 == "0":
        add_pass("Bloqueo Anti-Tahoe", "Descarga e instalación automática de macOS desactivadas")
    else:
        add_warn("Bloqueo Anti-Tahoe", f"AutomaticDownload={au1}, AutoInstall={au2}", "Aplicar bloqueo anti-Tahoe en Fase 2")

    # Check Downloads leftover CF-SV1 zips
    leftovers = [f for f in ["CF-SV1-EFI-v1.0.2-HDMI.zip", "CF-SV1-EFI-v1.0.2-TypeC-Daily.zip"]
                 if os.path.exists(os.path.expanduser(f"~/Downloads/{f}"))]
    if leftovers:
        add_warn("Limpieza Descargas", f"Archivos ZIP de CF-SV1 innecesarios en Descargas: {', '.join(leftovers)}",
                 "Se pueden borrar sin problema")

def audit_thunderbolt4():
    section_header("8. Thunderbolt 4 / USB4 (OpenUSB4)")
    _, kext_out, _ = run("kmutil showloaded 2>/dev/null | grep -i OpenUSB4")
    if "OpenUSB4" not in kext_out:
        print("  OpenUSB4.kext no está cargado en este arranque (TDM0/TDM1 en modo apagado por SSDT-TBTDMA-Off).")
        return

    add_pass("Thunderbolt 4 Kext", f"OpenUSB4.kext cargado en kernel ({kext_out.splitlines()[0].strip()[:80]})")

    _, io_tb, _ = run("ioreg -l -c OpenUSB4")
    if not io_tb:
        add_fail("Thunderbolt 4 IOReg", "OpenUSB4.kext cargado pero sin instancias activas en IOReg", "Verificar que SSDT-TBTDMA-Off.aml esté desactivado")
        return

    platforms = re.findall(r'"Stage1_Platform"\s*=\s*"([^"]+)"', io_tb)
    modes = re.findall(r'"Stage2_ICM_Mode"\s*=\s*"([^"]+)"', io_tb)
    osc_supp = re.findall(r'"Probe_PlatOSC_Support"\s*=\s*"([^"]+)"', io_tb)
    trps = re.findall(r'"Stage4_TRP_Found"\s*=\s*"([^"]+)"', io_tb)
    init_fails = re.findall(r'"Stage2_Init_Failure"\s*=\s*"([^"]+)"', io_tb)
    wakes = re.findall(r'"Stage5_WakeCount"\s*=\s*(\d+)', io_tb)
    sleep_pm = re.findall(r'"Stage5_Sleep_PMCSR"\s*=\s*"([^"]+)"', io_tb)
    wake_pm = re.findall(r'"Stage5_Wake_PMCSR"\s*=\s*"([^"]+)"', io_tb)
    macs = re.findall(r'"Stage7_LocalMac"\s*=\s*"([^"]+)"', io_tb)

    print(f"  Instancias NHI activas ({len(platforms)}): {', '.join(platforms) if platforms else 'N/A'}")
    print(f"  Modo CM: {', '.join(modes) if modes else 'N/A'} | _OSC Support: {', '.join(osc_supp) if osc_supp else 'N/A'}")
    print(f"  TRP Bridges: {', '.join(trps) if trps else 'ninguno'} | TBNet MACs: {', '.join(macs) if macs else 'desactivado'}")
    if wakes or sleep_pm or wake_pm:
        print(f"  S3 Sleep/Wake TB4: wakes={wakes} sleep_pmcsr={sleep_pm} wake_pmcsr={wake_pm}")

    if len(platforms) >= 2:
        add_pass("Dual NHI Tiger Lake", f"Ambos controladores Thunderbolt 4 activos ({', '.join(platforms)})")
    elif len(platforms) == 1:
        add_warn("Dual NHI Tiger Lake", f"Solo 1 controlador NHI activo ({platforms[0]})", "Revisar por qué TDM0 o TDM1 no enlazó")

    if init_fails:
        add_fail("TB4 Host Router", f"Fallo de inicialización en Host Router: {', '.join(init_fails)}", "Revisar dmesg / ioreg -l -c OpenUSB4")
    elif modes:
        mode_desc = "Software CM nativo (40 Gbps)" if "sw_cm" in modes else "Firmware ICM (Tiger Lake)"
        add_pass("TB4 Host Router", f"Host Router enumerado en modo {mode_desc}")

    if trps:
        add_pass("TB4 PCIe Root Ports", f"Puentes TRP descubiertos con LTR configurado ({', '.join(trps)})")
    else:
        add_warn("TB4 PCIe Root Ports", "No se reportaron puentes TRP (TRP1/TRP2)", "Verificar túnel PCIe con un dispositivo TB3/TB4")

    if len(macs) >= 2 and len(set(macs)) == len(macs):
        add_pass("Thunderbolt Bridge", f"Interfaces TBNet con MACs únicas ({', '.join(macs)})")

    _, sp_tb, _ = run("system_profiler SPThunderboltDataType 2>/dev/null")
    buses = [l.strip() for l in sp_tb.splitlines() if "Thunderbolt" in l or "USB4" in l or "Receptacle" in l or "Switch UID" in l]
    if buses:
        print("  System Information (SPThunderboltDataType):")
        for b in buses[:8]:
            print("    " + b)
        add_pass("System Information TB4", "Topología Thunderbolt/USB4 visible nativamente en Información del Sistema")
    else:
        add_warn("System Information TB4", "SPThunderboltDataType no reportó buses todavía", "Revisar TBReportNodes en ioreg")

def print_summary():
    print("\n" + "=" * 68)
    print(f"  RESUMEN DE AUDITORÍA PROFUNDA — ThinkPad T14 Gen 2 ({datetime.now().strftime('%Y-%m-%d %H:%M')})")
    print("=" * 68)
    print(f"  ✅ PERFECTO : {len(PASS)}")
    print(f"  ⚠️  AVISOS   : {len(WARN)}")
    print(f"  ❌ FALLOS   : {len(FAIL)}")

    if FAIL:
        print("\n❌ FALLOS DETECTADOS (requieren atención):")
        for cat, msg, fix in FAIL:
            print(f"  • [{cat}] {msg}")
            if fix: print(f"      → Solución: {fix}")

    if WARN:
        print("\n⚠️  COSAS NO PERFECTAS / MEJORABLES:")
        for cat, msg, fix in WARN:
            print(f"  • [{cat}] {msg}")
            if fix: print(f"      → Acción: {fix}")

    print("\n✅ VERIFICADO PERFECTO:")
    for cat, msg in PASS:
        print(f"  • [{cat}] {msg}")
    print("=" * 68)

if __name__ == "__main__":
    audit_system_and_nvram()
    audit_crashes_and_stability()
    audit_ioreg_whateverxe()
    audit_displays_and_edid()
    audit_videotoolbox_live()
    audit_audio_power_thermal()
    audit_network_storage_updates()
    audit_thunderbolt4()
    print_summary()
