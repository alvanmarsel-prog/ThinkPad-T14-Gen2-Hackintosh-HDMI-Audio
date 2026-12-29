# ThinkPad T14 Gen 2 Intel — Hackintosh (macOS Sequoia)

Configuración completa e instaladores todo-en-uno para **Lenovo ThinkPad T14 Gen 2 Intel** (`20W0` / `20W1`, Core i5-1145G7 / i5-1135G7 Tiger Lake-U, Intel Iris Xe `8086:9A49`) corriendo **macOS Sequoia 15.8.x** sobre **OpenCore 1.0.8**.

Este repositorio está dedicado exclusivamente al ThinkPad T14 Gen 2 Intel y mantiene **dos ediciones separadas**: la nueva **Edición Metal 3** (recomendada) y la **Edición Clásica Metal 2**.

---

## 1. Elegir edición

| Edición | Release | Gráficos | Cuándo usarla |
|---|---|---|---|
| **Metal 3 (`XeGfx`)** *(Recomendada)* | [`v3.0.0-metal3`](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/tag/v3.0.0-metal3) | Metal 3 nativo en Intel Iris Xe (incluye Object/Mesh Shaders), HDMI con cursor por hardware en Pipe B, Audio HDMI 48 kHz (`XeGfxHdmiAudio`) y reposo S3 | Uso diario moderno y apps que piden Metal 3 |
| **Clásica Metal 2 (`WhateverXe`)** | [`v1.0.0`](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/tag/v1.0.0) | Metal 2 (`WhateverXe 0.9.0`) + QuickSync por hardware (H.264, HEVC 8/10-bit y VP9 8/10-bit HDR), Audio HDMI y reposo S3 | Si necesitas exportación/decodificación QuickSync HEVC y VP9 por hardware |

- Guía detallada de Metal 3: [`docs/GUIA-METAL3.md`](docs/GUIA-METAL3.md)
- Guía detallada de Metal 2: [`docs/GUIA-METAL2.md`](docs/GUIA-METAL2.md)

---

## 2. Descargas

Cada release trae **únicamente dos archivos todo-en-uno** (no hay que bajar drivers ni archivos extra aparte):

### Edición Metal 3 (`v3.0.0-metal3`)
- **Windows (creador de USB):** [`ThinkPad-T14-Gen2-Metal3-USB-Creator.exe`](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/download/v3.0.0-metal3/ThinkPad-T14-Gen2-Metal3-USB-Creator.exe)
- **macOS (instalador post-instalación):** [`ThinkPad-T14-Gen2-Metal3-Installer-macOS.dmg`](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/download/v3.0.0-metal3/ThinkPad-T14-Gen2-Metal3-Installer-macOS.dmg)

### Edición Clásica Metal 2 (`v1.0.0`)
- **Windows (creador de USB):** [`ThinkPad-T14-Gen2-USB-Creator.exe`](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/download/v1.0.0/ThinkPad-T14-Gen2-USB-Creator.exe)
- **macOS (instalador post-instalación):** [`ThinkPad-T14-Gen2-Installer-macOS.dmg`](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/download/v1.0.0/ThinkPad-T14-Gen2-Installer-macOS.dmg)

---

## 3. Instalación rápida

### Paso 1 — Ajustes de BIOS (`F1` al encender)
- `Config → Power → Sleep State`: **Linux** *(necesario para que el reposo S3 funcione)*
- `Security → Secure Boot`: **Disabled**
- `Security → Intel SGX` / `Device Guard`: **Disabled**
- `Config → Thunderbolt 4 → BIOS Assist Mode` *(si aparece)*: **Disabled**
- `Security → Virtualization (VT-x / VT-d)`: **Enabled**

### Paso 2 — Crear el USB en Windows
1. Conecta una memoria USB de al menos 4 GB (se va a formatear completa).
2. Ejecuta el `.exe` de la edición que elegiste, selecciona el USB y pulsa el botón principal.
3. El programa descarga macOS Sequoia directamente desde Apple, genera un SMBIOS único, valida los archivos de OpenCore y copia la app de post-instalación de macOS ya completa dentro del USB.

### Paso 3 — Instalar macOS y terminar en 1 clic
1. Enciende la ThinkPad presionando `F12`, elige el USB (`MACINSTALL`) y arranca `macOS Base System` para instalar macOS en tu SSD.
2. Al llegar al escritorio por primera vez, abre la app del instalador que viene en el USB (o arrástrala desde el `.dmg` a `Applications`):
   - **Fase 1:** instala los drivers gráficos y activa el `config.plist` acelerado. Al terminar, reinicia.
   - **Fase 2:** configura el reposo S3, ajustes ThinkPad (`t14fan`, `t14kbl`, Bloq Mayús), Bluetooth y copia el EFI definitivo a la partición EFI del SSD **sin tocar Windows (`EFI/Microsoft`)**.

La app pide permisos de administrador de forma automática al ejecutarse.

> **Si descargaste el `.dmg` desde Chrome/Safari y macOS bloquea la app:**  
> Arrástrala a `Applications`, abre Terminal y ejecuta el comando de la edición que bajaste (este mismo comando viene en un archivo `.txt` dentro del `.dmg`):
> ```zsh
> # Edición Metal 3
> xattr -cr "/Applications/ThinkPad T14 Gen 2 Metal 3 Installer.app" && open "/Applications/ThinkPad T14 Gen 2 Metal 3 Installer.app"
>
> # Edición Metal 2
> xattr -cr "/Applications/ThinkPad T14 Gen 2 Installer.app" && open "/Applications/ThinkPad T14 Gen 2 Installer.app"
> ```
> *(Si abres la app directamente desde el USB creado en Windows, normalmente no aparece este bloqueo).*

---

## 4. Estado del hardware

| Componente | Estado | Notas |
|---|---|---|
| **Gráficos Intel Iris Xe (`8086:9A49`)** | Funciona | Metal 3 en `v3.0.0-metal3` (`XeGfx`); Metal 2 + QuickSync H.264/HEVC/VP9 en `v1.0.0` (`WhateverXe`) |
| **Pantalla interna 1080p** | Funciona | Brillo nativo y modo HiDPI |
| **Salida HDMI integrada (DDI B)** | Funciona | En Metal 3 incluye cursor por hardware en Pipe B (no se borra al ver video); en Metal 2 incluye override RGB-only |
| **Audio HDMI (48 kHz)** | Funciona | `XeGfxHdmiAudio` en Metal 3; módulo `-wex-tgl-hdmi-audio` en Metal 2. Sobrevive a reposo S3 |
| **Altavoces, jack 3.5 mm y micrófono** | Funciona | `AppleALC` (`ALC257`, `layout-id=97`) + `IntelSSTDMIC` |
| **Suspensión / despertar S3** | Funciona | Requiere `Sleep State = Linux` en BIOS |
| **Thunderbolt 4 / USB4 (Dual NHI)** | Funciona | `OpenUSB4` parcheado para S3 y Dual NHI (`TDM0` + `TDM1`) |
| **Wi-Fi y Bluetooth (Intel AX201)** | Funciona | `ForbiddenItlwm` + `IntelBluetoothFirmware` + `BlueToolFixup` + `BTLEAdvFixup` |
| **NVMe SK hynix PC711 y lector microSD** | Funciona | `PC711Probe` activo desde el USB + `RealtekCardReader` |
| **Teclado, TrackPoint, Touchpad y ventilador** | Funciona | `VoodooPS2`, `YogaSMC`, `t14fan` y `t14kbl` |
| **Lector de huellas (Touch ID)** | No funciona | Exclusivo de hardware Apple con Secure Enclave |
| **Decodificación AV1 por hardware** | No disponible | Sin soporte en Macs Intel; corre por CPU |

---

## 5. Para desarrolladores (Ingeniería inversa y código abierto)

Todo el código fuente, los parches y las notas técnicas del proyecto están abiertos para que otros desarrolladores puedan entender qué fallaba en Tiger Lake, cómo se investigó y cómo adaptar cada solución a otras laptops Intel (Tiger Lake, Alder Lake, Raptor Lake o Meteor Lake).

👉 **[Leer la guía completa para desarrolladores (`docs/DEVELOPERS.md`)](docs/DEVELOPERS.md)**

Incluye el desglose técnico de:
- **Ingeniería inversa y herramientas usadas** (`nm`/`otool` sobre `AppleHDA` y `AppleIntelTGLGraphicsFramebuffer`, volcado de AIR IR en `metalfe`, registros MMIO/DBUF/GGTT contrastados con Linux `i915` y `drivers/thunderbolt`).
- **Parches abiertos de Metal 3 ([`metal3/`](metal3/)):** fix de Object/Mesh Shaders en Sequoia (`mesh_lower.rs`), cursor por hardware en Pipe B HDMI (`XeGfxIntelFB`), mipmaps 3D/arrays (`nvmtl_vk.c`), kext standalone `XeGfxHdmiAudio` con barrera `IOHDACodecFunction`, fix S3 Master Mirror y suite de pruebas Metal 3.
- **Parches abiertos de Metal 2 y Thunderbolt 4 ([`metal2/`](metal2/)):** las 7 causas raíz del audio HDMI + S3 en `WhateverXe`, decodificación VP9 8/10-bit HDR sin romper Safari, HEVC sin HuC, H.264 Pitch-Fix y los 5 arreglos de `OpenUSB4` para Dual NHI + S3.
- **Código fuente de instaladores, ACPI y utilidades ([`shared/`](shared/)):** fuentes `.dsl`, daemons `t14fan`/`t14kbl`, apps de macOS y creadores de USB en C#.

---

## 6. Estructura del repositorio

```text
├── EFI-Metal3/           # OpenCore 1.0.8 para Edición Metal 3 (XeGfx)
├── EFI/                  # OpenCore 1.0.8 para Edición Clásica Metal 2 (WhateverXe)
├── docs/
│   ├── GUIA-METAL3.md    # Guía de usuario — Edición Metal 3
│   ├── GUIA-METAL2.md    # Guía de usuario — Edición Clásica Metal 2
│   └── DEVELOPERS.md     # Ingeniería inversa, parches y compilación para desarrolladores
├── metal3/               # Parches XeGfx, XeGfxHdmiAudio, suite Metal 3 e instaladores Metal 3
├── metal2/               # Parches WhateverXe, HDMI Audio, HEVC/VP9, OpenUSB4 e instaladores Metal 2
└── shared/               # Fuentes ACPI (.dsl), daemons (t14fan, t14kbl) y utilidades compartidas
```

---

## 7. Créditos

- **Acidanthera & Dortania** (`OpenCore`, `Lilu`, `VirtualSMC`, `AppleALC`, `RestrictEvents`, `BlueToolFixup`, `NVMeFix`, `HibernationFixup`, `RTCMemoryFixup`).
- **`XeGfx-intel-drivers`** (`rodgod-rr` / `watchthelight` / `NullMoth` / `metal2vulkan` / Mesa ANV) por la base de Metal 3 en Intel Xe.
- **`b00t0x`** (`WhateverXe`, `AMFIAnchor`), **`yuanshuai2017`** (`OpenUSB4`), **`moliyu`** (`XeHEVCEncoder`), **`rodgod-rr`** (`XeVP9`).
- **`OpenIntelWireless`**, **`retropineaple`** (`ForbiddenItlwm`, `BTLEAdvFixup`), **`IntelSSTDMIC`**, **`RealtekCardReader`**, **`PC711Probe`**, **`YogaSMC`** y **`BrunoBBS/thinkpad-T14-Gen2-hackintosh`**.
