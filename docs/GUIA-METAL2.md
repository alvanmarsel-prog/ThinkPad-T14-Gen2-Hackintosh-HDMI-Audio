# Guía de la Edición Clásica Metal 2 (`v1.0.0`)

Esta edición usa **`WhateverXe 0.9.0`** como base gráfica en la carpeta [`EFI/`](../EFI) y se mantiene intacta e independiente de la edición Metal 3. Es la opción adecuada si priorizas la codificación y decodificación de video por hardware (**QuickSync H.264, HEVC 8/10-bit y VP9 8/10-bit HDR**) en VideoToolbox.

---

## Qué incluye

- **Gráficos Metal 2:** `WhateverXe 0.9.0` + `WhateverXe-Graphics 0.4.6` + perfil HiDPI 1080p.
- **Video por hardware (QuickSync):**
  - Decodificación H.264, HEVC 8/10-bit y **VP9 8/10-bit HDR** (`-wex-vp9-vt` + `Gen12Vp9Decoder`), redirigiendo únicamente `VTDecoderXPCService` para no afectar la reproducción en Safari con AMFI activo.
  - Codificación H.264 (con corrección de pitch `-wex-tglva-pitch-fix`) y **HEVC 8/10-bit hasta 4K** (`-wex-hevc-enc` + `XeHEVCEncoder`).
- **Audio HDMI 48 kHz + Hotplug + S3:** módulo `-wex-tgl-hdmi-audio` compilado dentro de `WhateverXe`, con manejo de `PG3` en suspensión y despertar.
- **Thunderbolt 4 / USB4 (Dual NHI):** `OpenUSB4` parcheado para soporte S3 y ambos controladores NHI (`TDM0` y `TDM1`).
- **Resto del equipo:** Wi-Fi/BT Intel AX201, NVMe SK hynix PC711 (`PC711Probe`), lector microSD Realtek, audio interno `ALC257` + micrófono `IntelSSTDMIC`, `t14fan`, `t14kbl` y script de diagnóstico `t14-audit.py`.

---

## Instalación paso a paso

1. **En Windows:** descarga [`ThinkPad-T14-Gen2-USB-Creator.exe`](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/download/v1.0.0/ThinkPad-T14-Gen2-USB-Creator.exe), elige tu USB y deja que prepare el instalador de macOS Sequoia + `EFI` + app de macOS.
2. **Instala macOS:** arranca con `F12` → `MACINSTALL` → `macOS Base System` e instala en el SSD.
3. **En macOS:** abre `ThinkPad T14 Gen 2 Installer.app` desde el USB (o desde [`ThinkPad-T14-Gen2-Installer-macOS.dmg`](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/download/v1.0.0/ThinkPad-T14-Gen2-Installer-macOS.dmg)):
   - **Fase 1:** instala `WhateverXe-Graphics`, el bundle de aceleración HEVC/VP9 y activa `config-acelerado.plist`. Apaga y vuelve a encender.
   - **Fase 2:** aplica HiDPI, reposo S3, ajustes ThinkPad y copia el EFI al SSD interno sin tocar Windows (`EFI/Microsoft`).

### Si macOS bloquea la app al descargar el `.dmg`
```zsh
xattr -cr "/Applications/ThinkPad T14 Gen 2 Installer.app" && open "/Applications/ThinkPad T14 Gen 2 Installer.app"
```
