#!/usr/bin/env python3
"""
Universal Hackintosh Deep Health Auditor v2.0
Evaluates ANY Intel 6th-14th Gen Hackintosh (WhateverGreen or WhateverXe,
Laptop or Desktop, with or without OpenUSB4 Thunderbolt 4).
"""
import ctypes, json, os, re, shutil, subprocess, sys
from datetime import datetime

PASS, WARN, FAIL = [], [], []

def run(cmd, timeout=20):
    try:
        r = subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=timeout)
        return r.returncode, r.stdout.strip(), r.stderr.strip()
    except Exception as e:
        return 1, "", str(e)

def add_pass(cat, msg): PASS.append((cat, msg))
def add_warn(cat, msg, fix=""): WARN.append((cat, msg, fix))
def add_fail(cat, msg, fix=""): FAIL.append((cat, msg, fix))

def header(t):
    print(f"\n── {t} " + "─" * max(2, 64 - len(t)))

def load_profile():
    candidates = [
        os.path.join(os.path.dirname(os.path.abspath(__file__)), "machine-profile.json"),
        "/Library/Application Support/UniversalHackintosh/machine-profile.json",
    ]
    for p in candidates:
        if os.path.exists(p):
            try:
                with open(p, "r", encoding="utf-8") as f:
                    return json.load(f)
            except Exception:
                pass
    return {}

def main():
    prof = load_profile()
    header("1. Sistema, CPU, OpenCore y Perfil")
    _, os_ver, _ = run("sw_vers -productVersion")
    _, os_bld, _ = run("sw_vers -buildVersion")
    _, model, _ = run("sysctl -n hw.model")
    _, cpu, _ = run("sysctl -n machdep.cpu.brand_string")
    _, oc_ver, _ = run("nvram 4D1FDA02-38C7-4A6A-9CC6-4BCCA8B30102:opencore-version 2>/dev/null | awk '{print $2}'")
    _, bargs, _ = run("nvram boot-args 2>/dev/null | cut -f2-")
    print(f"  macOS: {os_ver} ({os_bld}) | SMBIOS: {model} | OpenCore: {oc_ver or 'N/A'}")
    print(f"  CPU  : {cpu}")
    if prof:
        print(f"  Perfil USB: {prof.get('Manufacturer','')} {prof.get('Model','')} ({prof.get('CpuGenerationLabel','')})")
    if oc_ver:
        add_pass("OpenCore", f"OpenCore activo ({oc_ver})")
    else:
        add_warn("OpenCore", "No se leyó versión de OpenCore en NVRAM")

    if "revcpuname" in bargs:
        add_fail("RestrictEvents", "revcpuname activo — puede causar SIGBUS en Ajustes del Sistema en Sequoia", "Quitar revcpuname y usar revpatch=sbvmm revcpu=0")
    else:
        add_pass("RestrictEvents", "Sin revcpuname (Ajustes del Sistema protegido en Sequoia)")

    header("2. Gráficos, Aceleración Metal y VideoToolbox")
    _, disp, _ = run("system_profiler SPDisplaysDataType")
    has_metal = "Metal" in disp
    _, km, _ = run("kmutil showloaded 2>/dev/null")
    uses_wex = "WhateverXe" in km
    uses_weg = "WhateverGreen" in km
    print(f"  Driver GPU: {'WhateverXe' if uses_wex else ('WhateverGreen' if uses_weg else 'Otro/Ninguno')} | Metal: {has_metal}")
    if uses_wex and uses_weg:
        add_fail("Conflicto GPU", "WhateverXe y WhateverGreen están cargados al mismo tiempo", "Mantener solo uno según generación de CPU")
    elif has_metal:
        add_pass("Aceleración Metal", f"Metal activo ({'WhateverXe' if uses_wex else 'WhateverGreen/Nativo'})")
    else:
        add_fail("Aceleración Metal", "Sin aceleración Metal (modo VESA)", "Ejecutar Fase 1 o revisar AAPL,ig-platform-id")

    # VideoToolbox live HW decode probe
    try:
        vt = ctypes.CDLL("/System/Library/Frameworks/VideoToolbox.framework/VideoToolbox")
        vt.VTRegisterSupplementalVideoDecoderIfAvailable.argtypes = [ctypes.c_uint32]
        vt.VTIsHardwareDecodeSupported.argtypes = [ctypes.c_uint32]
        vt.VTIsHardwareDecodeSupported.restype = ctypes.c_bool
        vt.VTRegisterSupplementalVideoDecoderIfAvailable(0x76703039)
        h264 = bool(vt.VTIsHardwareDecodeSupported(0x61766331))
        hevc = bool(vt.VTIsHardwareDecodeSupported(0x68766331))
        vp9 = bool(vt.VTIsHardwareDecodeSupported(0x76703039))
        print(f"  VideoToolbox HW Decode: H.264={int(h264)} | HEVC={int(hevc)} | VP9={int(vp9)}")
        if h264 and hevc:
            add_pass("VideoToolbox HW", f"H.264 y HEVC Decode HW activos (VP9 HW={'Sí' if vp9 else 'No'})")
        else:
            add_warn("VideoToolbox HW", f"Decode HW parcial (H264={h264}, HEVC={hevc})")
    except Exception:
        pass

    # Check EDID YCbCr green tint risk
    _, edid_out, _ = run("ioreg -lw0 | grep IODisplayEDID")
    edid_hexes = re.findall(r"<([0-9a-fA-F]{256,})>", edid_out)
    for hx in edid_hexes:
        raw = bytes.fromhex(hx)
        if len(raw) >= 128 and raw[:8] == b"\x00\xff\xff\xff\xff\xff\xff\x00":
            vid = (raw[8] << 8) | raw[9]
            pid = raw[10] | (raw[11] << 8)
            ycbcr = len(raw) >= 256 and raw[128] == 0x02 and bool(raw[131] & 0x30)
            if ycbcr:
                add_warn("EDID Monitor", f"Monitor externo VID=0x{vid:x} PID=0x{pid:x} anuncia YCbCr (posible tinte verdoso)", "Usar botón 'Corregir EDID RGB' en el instalador")
            else:
                add_pass("EDID Monitor", f"Monitor VID=0x{vid:x} PID=0x{pid:x} en RGB limpio")

    header("3. Audio (AppleALC / HDMI) y Micrófono")
    _, aud, _ = run("system_profiler SPAudioDataType")
    has_out = "Output Channels" in aud
    has_in = "Input Channels" in aud
    print(f"  Salida de audio: {'Sí' if has_out else 'No'} | Entrada/Micrófono: {'Sí' if has_in else 'No'}")
    if has_out:
        add_pass("Audio Salida", "Dispositivo de salida de audio detectado por macOS")
    else:
        add_fail("Audio Salida", "No se detectó salida de audio", "Usar 'Asistente Automático de Audio' para probar siguiente layout-id")
    if has_in:
        add_pass("Micrófono", "Entrada de micrófono detectada")
    else:
        add_warn("Micrófono", "Sin entrada de micrófono detectada", "Probar otro layout-id en el Asistente de Audio")

    header("4. Suspensión S3, Batería y Estabilidad")
    _, pm, _ = run("pmset -g custom")
    ok_s3 = bool(re.search(r"hibernatemode\s+0", pm) and re.search(r"standby\s+0", pm) and re.search(r"powernap\s+0", pm))
    if ok_s3:
        add_pass("Energía S3", "pmset optimizado para S3 puro (hibernatemode=0, standby=0, powernap=0)")
    else:
        add_warn("Energía S3", "pmset no está en S3 puro", "Usar 'Autoparche S3' en el instalador")

    _, wake_fail, _ = run("pmset -g log | grep -i 'Failure during wake' | tail -n 1")
    if wake_fail:
        add_warn("Wake Log", f"Registro en pmset log: {wake_fail[:90]}", "Si es antiguo, ignóralo; si es reciente, ejecutar Autoparche S3")
    else:
        add_pass("Wake Log", "0 fallos 'Failure during wake' en pmset log")

    _, panics, _ = run("ls /Library/Logs/DiagnosticReports/*.panic 2>/dev/null | wc -l")
    if int(panics or "0") == 0:
        add_pass("Kernel Panics", "0 kernel panics registrados")
    else:
        add_warn("Kernel Panics", f"{panics} archivos .panic en DiagnosticReports")

    header("5. Red (Wi-Fi / Ethernet / Bluetooth) y Almacenamiento")
    _, ifc, _ = run("ifconfig")
    if "status: active" in ifc:
        add_pass("Red", "Al menos una interfaz de red activa (Wi-Fi o Ethernet)")
    else:
        add_warn("Red", "Sin interfaz de red activa en este momento")

    st = shutil.disk_usage("/")
    free_gb = st.free / (1024**3)
    print(f"  Espacio libre en /: {free_gb:.1f} GB")
    if free_gb < 12:
        add_warn("Espacio en Disco", f"Poco espacio libre: {free_gb:.1f} GB")
    else:
        add_pass("Espacio en Disco", f"{free_gb:.1f} GB libres")

    header("6. Thunderbolt 4 / USB4 (OpenUSB4)")
    if "OpenUSB4" in km:
        _, io_tb, _ = run("ioreg -r -c OpenUSB4 -d 1 -l")
        modes = re.findall(r'"Stage2_ICM_Mode"\s*=\s*"([^"]+)"', io_tb)
        trps = re.findall(r'"Stage4_TRP_Found"\s*=\s*"([^"]+)"', io_tb)
        wakes = re.findall(r'"Stage5_WakeCount"\s*=\s*(\d+)', io_tb)
        print(f"  OpenUSB4 activo | Modos: {modes} | TRPs: {trps} | Wakes S3: {wakes}")
        add_pass("Thunderbolt 4", f"OpenUSB4.kext activo ({len(modes)} NHI, modo {', '.join(set(modes)) or 'ok'})")
    else:
        print("  OpenUSB4 no cargado (no aplica o desactivado en este equipo).")

    print("\n" + "=" * 68)
    print(f"  AUDITORÍA UNIVERSAL — {datetime.now().strftime('%Y-%m-%d %H:%M')}")
    print("=" * 68)
    print(f"  ✅ PERFECTO : {len(PASS)}")
    print(f"  ⚠️  AVISOS   : {len(WARN)}")
    print(f"  ❌ FALLOS   : {len(FAIL)}")
    for cat, msg, fix in FAIL:
        print(f"  ❌ [{cat}] {msg}" + (f" -> {fix}" if fix else ""))
    for cat, msg, fix in WARN:
        print(f"  ⚠️  [{cat}] {msg}" + (f" -> {fix}" if fix else ""))
    print("=" * 68)

if __name__ == "__main__":
    main()
