# ThinkPad T14 Gen 2 Intel — Metal 3 Edition (`v3.0.0-metal3`) & Metal 2 Edition (`v1.0.0`)

[![macOS](https://img.shields.io/badge/macOS-Sequoia%2015.8.5%20(24H350)-blue.svg)]()
[![OpenCore](https://img.shields.io/badge/OpenCore-1.0.8%20RELEASE-green.svg)]()
[![Metal 3](https://img.shields.io/badge/Metal%203-98%2F98%20PASS%20%2B%20Mesh%20Shaders-blueviolet.svg)]()
[![HDMI Audio](https://img.shields.io/badge/HDMI%20Audio-v1.1.0%2048kHz%20%2B%20Pipe%20B%20HW%20Cursor-brightgreen.svg)]()
[![WhateverXe](https://img.shields.io/badge/Metal%202%20Legacy-WhateverXe%200.9.0%20(v1.0.0)-orange.svg)]()
[![Thunderbolt 4](https://img.shields.io/badge/Thunderbolt%204%20%2F%20USB4-OpenUSB4%2040Gb%2Fs%20%2B%20S3-0071C5.svg)]()

Este repositorio mantiene **dos ediciones oficiales e independientes para Lenovo ThinkPad T14 Gen 2 Intel (`20W1`, Tiger Lake-U `i5-1145G7`, Intel Iris Xe `8086:9A49`)**, construidas con **OpenCore 1.0.8 RELEASE** y el tema **`PureMinimal`** — sin mezclarlas entre sí:

1. **[`Release v3.0.0-metal3` — Edición Metal 3 (`XeGfx` + Object/Mesh Shaders + Cursor HW HDMI + Audio HDMI v1.1.0 + S3)](#0-nueva-edición-metal-3-para-thinkpad-t14-gen-2-release-v300-metal3):** aceleración **Metal 3 completa** verificada en vivo (**98/98 PASS, 0 FAIL** en suite endurecida de 102 tests), con parches propios en el compilador SPIR-V/AIR (`mesh_lower.rs`), mipmaps 3D/arrays (`nvmtl_vk.c`), **cursor por hardware independiente en Pipe B HDMI** (inmune a video 60 FPS en YouTube), **Audio HDMI 48 kHz 100 % determinista (`XeGfxHdmiAudio v1.1.0`)**, suspensión **S3 real** y AMFI activo (`AMFIAnchor`).
2. **[`Release v1.0.0` — Edición Clásica Metal 2 (`WhateverXe 0.9.0`)](#2-edición-clásica-metal-2-thinkpad-t14-gen-2-intel-release-v100):** se conserva **100 % intacta** en su propia carpeta `EFI/` y su propio release (`v1.0.0`), ideal si necesitas QuickSync VP9/HEVC HW sobre `WhateverXe`.

> 🌟 **Nota:** El instalador universal para otras PC/Laptops Intel (6ª–14ª Gen) vive en su propio repositorio dedicado [**`alvanmarsel-prog/OpenCore-Universal-AutoBuilder`**](https://github.com/alvanmarsel-prog/OpenCore-Universal-AutoBuilder) (y en el release histórico `v2.0.0`); este repositorio está enfocado en la ingeniería dedicada del **ThinkPad T14 Gen 2 Intel**.

---

## 0. NUEVA Edición Metal 3 para ThinkPad T14 Gen 2 (`Release v3.0.0-metal3`)

Descarga directa desde **[GitHub Releases (`v3.0.0-metal3`)](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/tag/v3.0.0-metal3)**:

| Plataforma | Descarga directa (`v3.0.0-metal3`) | Qué incluye |
|---|---|---|
| **Windows 10 / 11** | [`ThinkPad-T14-Gen2-Metal3-USB-Creator.exe`](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/download/v3.0.0-metal3/ThinkPad-T14-Gen2-Metal3-USB-Creator.exe) | Formateo GPT FAT32 + descarga oficial de macOS Sequoia 15.8.x + **`EFI-Metal3`** (OpenCore 1.0.8 + `XeGfxHdmiAudio v1.1.0` + `XeGfxWebKit` + `OpenUSB4` + `PC711Probe`) + SMBIOS único (`macserial.exe`) + `ThinkPad T14 Gen 2 Metal 3 Installer.app` en el USB *(soporta copia automática del payload offline si se coloca junto al `.exe`)* |
| **macOS** | [`ThinkPad-T14-Gen2-Metal3-Installer-macOS.dmg`](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/download/v3.0.0-metal3/ThinkPad-T14-Gen2-Metal3-Installer-macOS.dmg) | App nativa **`ThinkPad T14 Gen 2 Metal 3 Installer.app`** (1 clic): genera clave local **AMFIAnchor** (AMFI ON, sin `amfi=0x80`), instala nuestro stack Metal 3 parchado (`NVMTLDriverXe.bundle` + `libnvmtl_translate.dylib` + `XeGfxIntelFB.kext` + AuxKC atómica), sincroniza `EFI-Metal3` al SSD sin tocar Windows y configura S3 + daemons |
| **Payload Offline** | [`XeGfx-Metal3-Binaries-v3.0.0.tar.gz`](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/download/v3.0.0-metal3/XeGfx-Metal3-Binaries-v3.0.0.tar.gz) | Binarios Metal 3 compilados y verificados (descargado automáticamente por la app de macOS, o descomprimible junto a ella para instalación 100 % sin internet) |

### Logros técnicos verificados en Metal 3 (`98 / 98 PASS`, `0 FAIL`)

| Logro | Problema resuelto | Verificación en vivo |
|---|---|---|
| **Metal 3 real en Intel Tiger Lake (`8086:9A49`)** | Suite endurecida de **102 tests** (eliminando falsos positivos y añadiendo 12 tests reales de apps/juegos: `CAMetalLayer`, `CVMetalTextureCache` NV12→BT.709, sRGB/HDR10, 4× MSAA subpíxel + `texture2d_ms`, BC1/BC3/BC5/BC7, SIMD32, derivados/discard/depth, layered RT, multihilo y 384 MB churn VRAM). | **`TOTAL 102 — 98 PASS / 0 FAIL / 4 SKIP`** (`34.3s`) |
| **Fix propio de compilador para Object + Mesh Shaders (`mesh_lower.rs`)** | En macOS Sequoia 15.8.5 (`metalfe-32023.622`, LLVM 19+), las llamadas `@air.set_*_mesh` llevan atributos intermedios (`noundef`, `nonnull`, `captures(none)`), haciendo fallar la sustitución `%outMesh.coerce → %m2v.mesh` y dibujando 0 píxeles. | **`rw_mesh_object_shaders` PASS** (`left=255,0,0 right=0,255,0`) + **26/26** unit tests Rust |
| **Fix propio de mipmaps 3D y Texture Arrays (`nvmtl_vk.c`)** | `nvmtl_vk_cmd_image_gen_mipmaps` solo generaba mipmaps para slice 0. | **`blit_mipmap_generation_array_3d` PASS** |
| **Cursor por Hardware independiente en HDMI Pipe B (`CUR_CTL_B`)** | Con cursor por software en Pipe B, reproducir video a 60 FPS (YouTube) sobreescribía el framebuffer y hacía desaparecer el mouse al quedarse quieto. Implementamos cursor HW doble-buffer `256×256` en GGTT `0xff700000` + DBUF `2016..2047` escalado automáticamente por el panel fitter Pipe B. | `Pipe B hw cursor ready` en vivo; cursor fijo sobre video 60 FPS |
| **Audio HDMI 48 kHz 100 % determinista (`XeGfxHdmiAudio.kext v1.1.0`)** | Desensamblando `AppleHDA` demostramos que `AppleHDACodecGeneric::start()` crea los `FunctionGroup` antes de publicar `AppleHDACodec`. Movimos la barrera a `IOHDACodecFunction` (`IOProbeScore=10000`) + guarda `hasHdmiCodecObj()` contra kernel panic `NULL+0x158`. | `0x65f10=0xc0000000`, **`MS-HDMI-RX 48000 Hz`** en reinicio en caliente y tras S3 |
| **Suspensión S3 real con HDMI Master Mirror + Audio + Metal 3** | Resuelto deadlock de `WindowServer` en `CoreDisplay::displayDidWake` entregando `kIOFBNotifyDidWake` desde el hilo de energía compartido + restauración diferida de HPD/Pipe B. | S3 real verificado (`0` crashes de `WindowServer`, audio HDMI + Metal 3 activos al despertar) |

### 👨‍💻 Sección para Desarrolladores — Cómo adaptar nuestro código Metal 3 a tu equipo

Todo el código fuente, los parches modulares y la suite de 102 tests están publicados dentro de **[`.dev/metal3-dev/`](.dev/metal3-dev/)** junto con la guía técnica completa **[`.dev/metal3-dev/DEVELOPERS-METAL3.md`](.dev/metal3-dev/DEVELOPERS-METAL3.md)**:

- **Parches listos para `git apply` sobre [`XeGfx-intel-drivers`](https://github.com/rodgod-rr/XeGfx-intel-drivers):**
  - [`01-mesh-lower-llvm19-attrs.patch`](.dev/metal3-dev/patches/01-mesh-lower-llvm19-attrs.patch) — **100 % universal** para arreglar Metal 3 Object+Mesh Shaders en Sequoia 15+ (cualquier GPU Intel Xe/Arc).
  - [`02-xegfxintelfb-hdmi-hw-cursor.patch`](.dev/metal3-dev/patches/02-xegfxintelfb-hdmi-hw-cursor.patch) — Cursor por hardware en Pipe B HDMI (`CUR_CTL_B`/`CUR_POS_B`/`CUR_BASE_B`, DBUF Slice 1 `2016..2047`).
  - [`03-nvmtl-vk-mipmaps-3d-array.patch`](.dev/metal3-dev/patches/03-nvmtl-vk-mipmaps-3d-array.patch) — Generación de mipmaps en 2D Arrays, Cubemaps y 3D.
  - [`04-xegfx-t14g2-complete-vs-upstream.patch`](.dev/metal3-dev/patches/04-xegfx-t14g2-complete-vs-upstream.patch) — Diff completo contra upstream `v0.3.2-beta.1` (incluye DDI B/Pipe B nativo, S3 Master Mirror y `tglPrepareHdaEarly`).
- **Kext standalone [`XeGfxHdmiAudio v1.1.0`](.dev/metal3-dev/src/XeGfxHdmiAudio/):** código C++ completo con barrera `IOHDACodecFunction` adaptable a otros Codec IDs Intel (`0x80862812` TGL, `0x80862815` ADL, `0x8086281c` RPL).
- **Suite endurecida de 102 tests Metal 3 ([`.dev/metal3-dev/tests/metal3-suite/`](.dev/metal3-dev/tests/metal3-suite/)):** compila con `bash build.sh` y ejecuta `./build/phase6-tests/metaltests` para auditar cualquier driver Metal 3 en macOS sin falsos positivos.

---

## 1. Edición Universal 1-Clic (`Release v2.0.0` — Repositorio Independiente)

> 🌟 **Repositorio oficial dedicado de la herramienta Universal:** [**`alvanmarsel-prog/OpenCore-Universal-AutoBuilder`**](https://github.com/alvanmarsel-prog/OpenCore-Universal-AutoBuilder) *(con `README` en Inglés + Español, Releases propios y arquitectura limpia para cualquier PC/Laptop Intel 6ª–14ª Gen).*

Diseñada para eliminar la configuración manual de OpenCore siguiendo estrictamente la guía oficial de **Dortania** y el esquema **OpenCore 1.0.8**, integrando en una sola herramienta todo lo descubierto en este proyecto (**sin IA**, 100 % reglas deterministas verificadas por `ocvalidate 1.0.8`).

Descarga directa desde **[GitHub Releases (`v2.0.0`)](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/tag/v2.0.0)**:

| Plataforma | Descarga directa (`v2.0.0`) | Qué hace automáticamente |
|---|---|---|
| **Windows 10 / 11** | [`Universal-Hackintosh-USB-Creator.exe`](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/download/v2.0.0/Universal-Hackintosh-USB-Creator.exe) | Escanea tu PC (WMI + PCI + HDA + PnP + `powercfg /a`) → compila un **EFI OpenCore 1.0.8 personalizado** → genera SMBIOS único (`macserial.exe`) → valida los 3 `config*.plist` con **`ocvalidate.exe`** → formatea el USB en GPT+FAT32 → descarga **macOS Sequoia 15.8.x** oficial desde Apple → guarda `machine-profile.json` y copia la app nativa de macOS al USB *(también incluye botón **"Solo Exportar EFI"**)* |
| **macOS** | [`Universal-Hackintosh-Installer-macOS.dmg`](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/download/v2.0.0/Universal-Hackintosh-Installer-macOS.dmg) | App nativa Cocoa **`Universal Hackintosh Installer.app`**: lee `machine-profile.json` + estado en vivo, detecta Fase 1 / Fase 2 / Listo en 1 clic, instala tu EFI en el SSD **protegiendo Windows (`EFI/Microsoft`)**, e incluye **Asistente Automático de Audio (`AppleALC`)**, **Autoparche S3**, **Fix EDID RGB** y **Auditoría Universal (`universal-audit.py`)** |

### Qué detecta y configura automáticamente en Windows (`.exe`)

| Subsistema | Detección automática | Regla OpenCore 1.0.8 aplicada |
|---|---|---|
| **CPU (Intel 6ª–14ª Gen)** | `Win32_Processor` (Family / Model / Stepping) | Clasifica **Skylake, Kaby Lake, Coffee/Whiskey Lake, Comet Lake, Ice Lake, Tiger Lake, Rocket Lake, Alder Lake-N, Alder Lake Híbrido y Raptor Lake**. Inyecta SMBIOS exacto, `Cpuid1Data`/`Cpuid1Mask` (11ª–14ª Gen), `ProvideCurrentCpuInfo` y `CpuTopologyRebuild.kext` (P/E cores). |
| **Gráficos (iGPU + dGPU)** | PCI IDs de Display (`8086`, `1002`, `10DE`) | Selecciona **`WhateverGreen`** (`AAPL,ig-platform-id` Dortania + `agdpmod=pikera` en AMD Navi Polaris/Vega) o **`WhateverXe 0.9.0`** (Tiger Lake / Alder Lake Xe con Audio HDMI + HEVC + H.264 Pitch-Fix + VP9) — nunca ambos a la vez. Desactiva automáticamente NVIDIA o AMD incompatibles (`-wegnoegpu`). |
| **Audio HDA (`AppleALC`)** | `HDAUDIO\FUNC_01&VEN_XXXX&DEV_YYYY` | Identifica el códec entre 21+ modelos Realtek/Conexant (`ALC255/256/257/269/285/287/289/294/295/298/887/892/897/1200/1220`, `CX2075x`, `CX8070`) y guarda su lista priorizada de `layout-id` por fabricante en `machine-profile.json`. |
| **Touchpad (Laptops)** | Bus ACPI/PnP (`PNP0C50`/I2C, `SYN`/SMBus, PS2) | Elige automáticamente **`VoodooI2C` + `VoodooI2CHID` + `SSDT-XOSI`** (respetando el orden estricto de carga de OpenCore), **`VoodooSMBus` + `VoodooRMI`**, o **`VoodooPS2Controller`**. |
| **Red y Bluetooth** | PCI IDs Net + USB Bluetooth | Selecciona `IntelMausi`, `RealtekRTL8111` (1GbE), `LucyRTL8125Ethernet` (2.5GbE) o `AtherosE2200Ethernet`; `ForbiddenItlwm` + `IntelBluetoothFirmware` + `BlueToolFixup` + `BTLEAdvFixup` (Intel) o `BrcmPatchRAM3` (Broadcom). |
| **Thunderbolt 4 / USB4** | PCI IDs NHI Intel (`9A1B`..`E434`) | Si detecta controlador Thunderbolt 4 / USB4 integrado (11ª–16ª Gen), incluye automáticamente nuestro **`OpenUSB4.kext` parcheado** (`MinKernel=24.0.0`). |
| **Almacenamiento, SD y ACPI** | NVMe, lectores PCIe, chasis, `powercfg /a` | Incluye `NVMeFix`, `PC711Probe` (si hay SK hynix PC711), `RealtekCardReader` o `GenesysSDHC`, SSDTs oficiales de Dortania (`PLUG`, `EC-USBX`, `AWAC`, `PMC`, `PNLF`, `XOSI`), `LapicKernelPanic` en HP y verifica si la BIOS soporta **S3 real** o solo S0ix. |

### Qué automatiza en macOS (`Universal Hackintosh Installer.app`)
- **Botón principal 1-Clic:** detecta si estás en **Fase 1** (instala bundle unificado HEVC/VP9 y cambia a `config-acelerado.plist` para activar Metal en equipos `WhateverXe`), **Fase 2** (HiDPI, S3 puro, bloqueo anti-Tahoe, fix Bluetooth, fix EDID RGB e instalación segura del EFI al SSD interno con respaldo fuera de la partición de 200 MB) o **Todo al día**.
- **🔊 Asistente Automático de Audio (`AppleALC`):** reproduce un tono de prueba; si no sonó, rota automáticamente al siguiente `layout-id` candidato de tu códec en `config.plist` y lo valida con `ocvalidate 1.0.8`.
- **🌙 Diagnóstico y Autoparche S3:** configura `pmset` para S3 puro e inspecciona fallos previos en `pmset -g log`.
- **🖥 Fix Automático de EDID RGB:** detecta monitores externos que anuncien YCbCr (tinte verdoso) y genera el Display Override RGB-only automáticamente.
- **🩺 Auditoría Universal (`universal-audit.py`):** revisa OpenCore, Metal, VideoToolbox H.264/HEVC/VP9, EDID, Audio, S3, Red y Thunderbolt 4 en un solo reporte.

---

## 2. Edición Clásica Metal 2 ThinkPad T14 Gen 2 Intel (`Release v1.0.0`)

Build específica y afinada al detalle para **Lenovo ThinkPad T14 Gen 2 Intel (`20W1` / `20W0`, Core i5-1145G7 / i5-1135G7 Tiger Lake-U, Intel Iris Xe `8086:9A49`, Dual NHI Thunderbolt 4 `8086:9A1B` + `8086:9A1D`)**.

Descarga directa desde **[GitHub Releases (`v1.0.0`)](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/tag/v1.0.0)**:

| Plataforma | Descarga directa (`v1.0.0`) | Qué incluye dentro |
|---|---|---|
| **Windows 10 / 11** | [`ThinkPad-T14-Gen2-USB-Creator.exe`](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/download/v1.0.0/ThinkPad-T14-Gen2-USB-Creator.exe) | Formateo GPT FAT32 + descarga oficial de macOS Sequoia 15.8.x + EFI OpenCore 1.0.8 (`PC711Probe`, `WhateverXe 0.9.0`, **`OpenUSB4 0.9.0` TB4**, mapa USB exacto `USBMap.kext`) + SMBIOS único (`macserial.exe`) + `ThinkPad T14 Gen 2 Installer.app` listo en el USB |
| **macOS** | [`ThinkPad-T14-Gen2-Installer-macOS.dmg`](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/download/v1.0.0/ThinkPad-T14-Gen2-Installer-macOS.dmg) | App nativa **`ThinkPad T14 Gen 2 Installer.app`** con autodetección de Fase 1 / Fase 2 en 1 clic, EFI completo con Audio HDMI + Thunderbolt 4 + QuickSync HEVC/VP9, daemons ThinkPad (`t14fan`, `t14kbl`), auditor profundo `t14-audit.py` y Modo Manual |

### Flujo en 3 pasos (ThinkPad T14 Gen 2)

1. **Ajustes rápidos de BIOS (`F1` al encender):**
   - `Config → Power → Sleep State`: **`Linux`** *(obligatorio para S3 puro)*
   - `Security → Secure Boot`: **`Disabled`**
   - `Security → Intel SGX / Device Guard`: **`Disabled`**
   - `Config → Thunderbolt 4 → BIOS Assist Mode` (si aparece): **`Disabled`**
   - `Security → Virtualization (VT-x / VT-d)`: **`Enabled`**
2. **Crear el USB desde Windows (1 clic):** abre `ThinkPad-T14-Gen2-USB-Creator.exe`, selecciona tu USB (mínimo 4 GB) y pulsa **`Preparar USB Completo Automáticamente`**. Arranca con `F12` → `MACINSTALL` → `macOS Base System`.
3. **Terminar en macOS (1 clic por fase):** abre `ThinkPad T14 Gen 2 Installer.app` desde el USB:
   - **Fase 1 (VESA):** instala `WhateverXe-Graphics` + bundle unificado HEVC/VP9 y activa el EFI acelerado → apaga y vuelve a encender.
   - **Fase 2 (Metal activo):** aplica HiDPI 1080p, S3 puro, anti-Tahoe, Bluetooth AX201, Bloq Mayús sin retraso, `t14fan`/`t14kbl` e instala el EFI definitivo al SSD interno **sin tocar Windows `EFI/Microsoft`**.

> **Nota de Gatekeeper si descargas cualquier `.dmg` desde Chrome/Safari en macOS Sequoia 15:**  
> Desde el USB FAT32 creado en Windows las apps abren directo sin avisos. Si bajaste el `.dmg` desde el navegador, arrastra la app a `/Applications` y apruébala en *Ajustes del Sistema → Privacidad y seguridad → Abrir igualmente*, o ejecuta:
> ```zsh
> xattr -cr "/Applications/ThinkPad T14 Gen 2 Installer.app" && open "/Applications/ThinkPad T14 Gen 2 Installer.app"
> ```

---

## 3. Informe Completo: Qué SÍ funciona y Qué NO funciona (ThinkPad T14 Gen 2)

Verificado en hardware real (**Lenovo ThinkPad T14 Gen 2 Intel `20W1S55C0M`**, BIOS `N34ET72W 1.72`, Core i5-1145G7, Intel Iris Xe `8086:9A49`, Dual NHI Thunderbolt 4 `8086:9A1B` + `8086:9A1D`, SK hynix PC711, macOS Sequoia `15.8.5 / 24H350`, OpenCore `1.0.8 RELEASE`) mediante `.dev/tools/t14-audit.py` (**42/42 pruebas en verde, 0 fallos**):

### ✅ Lo que SÍ funciona

| Categoría | Funcionalidad | Estado | Módulo / Solución |
|---|---|---|---|
| **Gráficos y Pantalla** | Aceleración Metal 2 completa + pantalla interna 1080p HiDPI nítida | ✅ Completo | `WhateverXe 0.9.0` + `WhateverXe-Graphics 0.4.6` + Override HiDPI |
| **HW Decode (Reproducción)** | **H.264**, **HEVC 8/10-bit HDR** y **VP9 8/10-bit HDR** por hardware en VideoToolbox (YouTube 4K/HDR, Chrome, IINA, VLC; Safari intacto con AMFI) | ✅ Completo (bit-exact) | `WhateverXe` (`-wex-vp9-vt`) + `Gen12Vp9Decoder` en bundle unificado `AppleIntelICLGraphicsVADriver.bundle` |
| **HW Encode (Exportación)** | **H.264 (HW)** nítido sin exceso de bitrate + **HEVC 8-bit y 10-bit Main10 HDR (HW)** hasta **4K UHD** | ✅ Completo | `WhateverXe` (`-wex-hevc-enc` + `-wex-tglva-pitch-fix`) + [`XeHEVCEncoder v0.2.0`](https://github.com/moliyu/XeHEVCEncoder) |
| **Salida de Video HDMI** | Puerto HDMI integrado (DDI B) 1080p/4K + override RGB-only (sin tinte verdoso YCbCr) + recuperación de GPU hang (`RCS↔CCS`) | ✅ Completo | `WhateverXe 0.9.0` + `DisplayVendorID` RGB-only |
| **Audio HDMI Nativo** | Estéreo 48 kHz por HDMI integrado + **Hotplug** (conectar/desconectar sin congelar ni perder audio) + re-armado automático tras S3 | ✅ Completo | `WhateverXe 0.9.0` (`-wex-tgl-hdmi-audio`, 31 parches AppleHDA + hooks PG3) |
| **Thunderbolt 4 / USB4 Nativo** | **Dual NHI (`TDM0 9a1b` + `TDM1 9a1d`) a 40 Gb/s**, puentes PCIe `TRP1`/`TRP2` con LTR, topología nativa en *Información del Sistema*, **`Thunderbolt Bridge` (`bridge0`, `en4`/`en3`)** y **suspensión/despertar S3 puro (0 errores)** | ✅ Completo | [`OpenUSB4 0.9.0`](https://github.com/yuanshuai2017/OpenUSB4) + 5 parches propios (`.dev/thunderbolt4/01-thinkpad-t14g2-s3-icm-dualnhi.patch`, interruptor `-openusb4_off`) |
| **Audio Analógico y Micrófono** | Altavoces internos, jack 3.5 mm (`ALC257`) y micrófono interno digital | ✅ Completo | `AppleALC 1.9.8` (`layout-id = 97`) + `IntelSSTDMIC 1.0.8` (`-sstdmiclayout=1`) |
| **Energía, Suspensión S3 y Térmica** | Suspensión/despertar **S3 puro al cerrar/abrir tapa** sin pantalla negra (con HDMI Audio y Thunderbolt 4 activos), control de ventilador, teclado retroiluminado y Bloq Mayús sin retraso | ✅ Completo | `WhateverXe` S3 PG3 hooks, `OpenUSB4` S3 `ICL_LC_GO2SX`+`ForcePower`, `pmset` S3, `SSDT-GPRW`, `t14fan`, `t14kbl`, `CPUFriend`, `YogaSMC` |
| **Conectividad** | Wi-Fi Intel AX201 (WPA3, AirDrop) y Bluetooth AX201 estable | ✅ Completo | `ForbiddenItlwm 0.8.0` + `BTLEAdvFixup` + `BlueToolFixup` |
| **Almacenamiento y Lector SD** | NVMe SK hynix PC711 en dual-boot con Windows 11 + lector microSD Realtek RTS522A | ✅ Completo | `PC711Probe.kext 1.8.2` + `RealtekCardReader` / `RealtekCardReaderFriend` |
| **Sistema, Bootloader y Auditoría** | macOS Sequoia 15.8.5 sin crashes en *Ajustes del Sistema* (`SIGBUS` resuelto), bloqueo anti-Tahoe, tema **`PureMinimal`** (`#000000` + logos Apple/Windows blancos) y auditor `t14-audit.py` | ✅ Completo | `RestrictEvents` (`revpatch=sbvmm`, `revcpu=0`), `EFI/OC/Resources/Image/PureMinimal` |

### ❌ Lo que NO funciona (limitaciones físicas o de arquitectura Apple)

| Componente | Estado | Razón técnica real |
|---|---|---|
| **Lector de huellas (Touch ID)** | ❌ No soportado | Touch ID exige el coprocesador Apple Secure Enclave; imposible en hardware PC. |
| **Hubs multipuerto USB-C → HDMI baratos** | ⚠️ Inestable | Los hubs económicos que multiplexan USB 3.0 + video en 2 carriles DisplayPort sobre el PHY Dekel pueden fallar al entrenar o mostrar interferencias. Usa el **HDMI integrado** (DDI B) o un adaptador USB-C → HDMI/DP de buena calidad. |
| **Metal 3 (Edición `v3.0.0-metal3`)** | ✅ **Soportado en `v3.0.0-metal3`** | En la edición Metal 2 (`v1.0.0` WhateverXe) no aplica; en la nueva **[Edición Metal 3 (`v3.0.0-metal3`)](#0-nueva-edición-metal-3-para-thinkpad-t14-gen-2-release-v300-metal3)** corre con **98/98 PASS**, Object+Mesh Shaders y Audio HDMI v1.1.0. *(Apple Intelligence sigue siendo exclusivo de Apple Silicon).* |
| **Decodificación AV1 por hardware** | ❌ Solo CPU (SW) | Ningún Mac Intel incluyó backend GVA/AVD de AV1; en 1080p `dav1d` corre fluido por CPU (~8–15 %) y en 4K YouTube usa nuestro **VP9 HW**. |

---

## 4. Los 6 Grandes Logros de Ingeniería y Parches Descubiertos

Este proyecto supera **6 barreras técnicas históricas** de Intel Tiger Lake (11ª gen, Gen12) en macOS:

### 1. Audio HDMI Nativo (48 kHz) + Hotplug + Suspensión S3 sin pantalla negra (`-wex-tgl-hdmi-audio`)
- **El problema:** en Tiger Lake (`WhateverXe` issues `#124`, `#181`, `#283`, `#296`, `#348`), el códec Intel Display Audio (`8086:2812`) no respondía en macOS, el BIOS de Lenovo dejaba el Pin `0x06` sin configurar (`0x00000000`), desconectar el cable apagaba el bus iDisp impidiendo reconectar, y retener `PG3` rompía el despertar S3 dejando la pantalla negra (`GFX0 setPowerState`).
- **Cómo lo resolvimos:** módulo modular con sección dedicada de trampolines de 1024 B (**0 bytes del pool de Lilu**) y 31 parches verificados por firma `memcmp`: limpieza de `CGCTL (0x48)` bit 6 y `TCSEL = 7`; hook síncrono en `enablePowerWellPG` para restaurar `AUD_FREQ_CNTRL (0x65900 = 0x8010, 48 MHz)` y `AUD_PIN_BUF_CTL (0x48414)`; inyección de la ruta Convertidor `0x03 → Pin 0x06` + reprogramación del Pin `0x06` a `0x18560020` (`Digital Other Out / HDMI`); guarda de `hwDisableAudioBuffer()` en hotplug + re-armado no bloqueante (`< 0.5 ms`) en `handleValidEDIDAction`; y hooks S3 en `hwSaveState`/`hwRestoreState` que liberan `PG3` al dormir y re-arman audio a +1.5 s del despertar.
- **Resultado verificado:** `TGLHdmiPatches = 31`, `TGLHdmiDisBufReady = Yes`, `TGLHdmiPinReady = Yes`, `TGLHdmiS3Ready = Yes`, audio 48 kHz estéreo inmediato, hotplug infinito y S3 limpio.

### 2. Thunderbolt 4 / USB4 Nativo Dual NHI (40 Gb/s) + Suspensión S3 Pura (`OpenUSB4` parcheado)
- **El problema:** en ThinkPad T14 Gen 2 (`TDM0 8086:9a1b` + `TRP1 8086:9a25` y `TDM1 8086:9a1d` + `TRP2 8086:9a27`), el firmware entra en **ICM v3 (`slevel=5`, `proto=3`)**. En `OpenUSB4 v0.9.0` base detectamos **5 huecos críticos** para Tiger Lake Dual-NHI + S3 puro:
  1. `start()` leía `NHI_REG_HOP_COUNT` en `BAR0` antes de ejecutar `_PS0` y sacar el NHI de `D3hot` (riesgo de leer `0xffffffff` y corromper `fHopCount = 0x3ff`).
  2. `enumerateHostRouterICM()` nunca llamaba a `discoverTRPBridges()`, dejando `TRP1`/`TRP2` sin LTR configurado.
  3. `icmHandleEvent()` aprobaba dispositivos en ICM sin publicarlos ni limpiarlos en *Información del Sistema* (`SPThunderboltDataType`).
  4. En S3 puro (`setPowerState(0)`), el modo ICM enviaba `ICL_LC_GO2SX` pero **no liberaba `ForcePower`** antes de `D3hot` + `_PS3`, y un timeout transitorio al despertar podía borrar `fIcmMode`.
  5. Ambos NHIs necesitaban numeración coherente de receptáculos (`TDM0` → 1, `TDM1` → 2).
- **Cómo lo resolvimos:** implementamos los 5 parches en `.dev/thunderbolt4/01-thinkpad-t14g2-s3-icm-dualnhi.patch` (compilado con 0 warnings y 0 errores, SHA-256 `d0e775cb...`) y desactivamos `SSDT-TBTDMA-Off.aml` (respetado limpiamente por el `If (CondRefOf (\TDOF))` de `SSDT-WAK.aml`), manteniendo `-openusb4_off` como interruptor de emergencia.
- **Resultado verificado en vivo:** ambos buses a **40 Gb/s** visibles en *Información del Sistema*, `TRP1`/`TRP2` descubiertos con LTR (`0x0000 → 0x0400`), `Thunderbolt Bridge (bridge0)` + `en4`/`en3` con MACs únicas (`32:4b:3f:8e:8c:38` y `42:a3:a6:24:41:1c`), y **suspensión/despertar S3 puro verificado con 0 errores** (`go2sx_ok` → `_PS3 ok` → `PMCSR 0x000b → 0x0008` → `ICM_Rescan = driver_ready_ok`).

### 3. Decodificación VP9 8-bit y 10-bit HDR por Hardware 100 % AMFI-Safe sin afectar Safari (`-wex-vp9-vt` + `Gen12Vp9Decoder`)
- **El problema:** `AppleIntelTGLGraphicsVADriver.bundle` no incluye decodificación VP9, y parchearlo en disco rompe la firma CA de `WhateverXe` y deshabilita el video en Safari (`com.apple.WebKit.GPU`).
- **Cómo lo resolvimos (arquitectura en 2 capas):**
  - **Kernel (`WhateverXe.kext`, `-wex-vp9-vt`):** hook en `IORegistryEntry::copyProperty(const char *)` que redirige `"IODVDBundleName"` a `"AppleIntelICLGraphicsVADriver"` **solo cuando el proceso solicitante es `VTDecoderXPCService`** (que tiene `disable-library-validation`), dejando Safari 100 % intacto en `AppleIntelTGLGraphicsVADriver`.
  - **Usuario (`Gen12Vp9Decoder` en `/Library/GPUBundles/AppleIntelICLGraphicsVADriver.bundle`):** programa el motor **Gen12 HCP** sobre **VCS0 vía `IOAccelerator`** con pool DPB Tile-Y de 9 buffers, sincronización `vp9prob.c`, fence síncrono y detiling rápido OWord 16B hacia `420v` NV12 / `x420` P010.
- **Resultado verificado:** `VTIsHardwareDecodeSupported('vp09') = 1`, `UsingHardwareAcceleratedVideoDecoder = 1`, **10/10 cuadros bit-exact MD5** en VP9 Profile 0 (8-bit) y **10/10 bit-exact MD5** en Profile 2 (10-bit HDR), con Safari 100 % intacto.

### 4. Codificación QuickSync HEVC 8-bit y 10-bit HDR Main10 hasta 4K sin HuC (`-wex-hevc-enc` + `XeHEVCEncoder v0.2.0`)
- **El problema:** con `-disablegfxfirmware` el firmware HuC no se carga y macOS no expone `Apple HEVC (HW)`.
- **Cómo lo resolvimos:** integramos [`moliyu/XeHEVCEncoder v0.2.0`](https://github.com/moliyu/XeHEVCEncoder) (MIT) en el mismo bundle unificado junto con `-wex-hevc-enc`, impulsando el pipeline Gen12 **VDEnc + HCP** sin HuC.
- **Resultado verificado:** **7/7 vectores de prueba superados** (`165–251 fps` en 1080p 8-bit, `87 fps` en 10-bit HDR Main10, 4K UHD funcional, `~47–51 dB PSNR`, 0 errores) y **4/4 pruebas en vivo de VideoToolbox**.

### 5. Corrección de Bitrate y Nitidez en H.264 HW (`-wex-tglva-pitch-fix`, mejora de 17.9×)
- **El problema:** bug de doble `SurfacePitch` en `AppleIntelTGLGraphics.kext` (`WhateverXe #235`) que producía archivos borrosos y con bitrate desmedido.
- **Cómo lo resolvimos:** portamos las 5 firmas binarias de `-wex-tglva-pitch-fix` sanitizando el pitch antes de enviarlo a VDBOX.
- **Resultado verificado:** `WEXTGLVAPitchFixReady = Yes`; en 30 cuadros H.264 1080p +B el tamaño cayó de **`414,341 B` a `23,095 B`** (**reducción de 17.9×**).

### 6. Estabilidad Sequoia 15.8.5, OpenCanopy `PureMinimal` (`464 KB`) y Auditores Profundos
- **Fix `SIGBUS` en *Ajustes del Sistema*:** `revcpuname` de `RestrictEvents` chocaba con el Cryptex APFS sellado `os.dmg` en Sequoia 15.8.5 (`APFS compressed data hash mismatch`). Estandarizamos `revpatch=sbvmm` y `revcpu=0` → 0 crashes.
- **Tema OpenCore `PureMinimal` (`464 KB` vs `7.6 MB`):** generado con CoreGraphics (`.dev/tools/gen_minimal_theme.m`) sobre fondo `#000000` con manzana blanca Apple y logo blanco Windows 11 para una transición casi invisible hacia la carga de macOS.
- **Auditores Profundos (`t14-audit.py` + `universal-audit.py`):** verifican OpenCore, NVRAM, kexts, logs de crashes, telemetría `WhateverXe`, EDID RGB/YCbCr, VideoToolbox H.264/HEVC/VP9, Safari/AMFI, S3, térmica, red y **Thunderbolt 4 (`OpenUSB4`)**.

---

## 5. Ingeniería Inversa y Código Fuente para Desarrolladores (`.dev/`)

> Todo el uso normal es 100 % automático con los instaladores. Esta sección documenta el **código fuente oculto en `.dev/`** y las **herramientas de ingeniería inversa** para desarrolladores que deseen auditar, portar o extender los parches.

### Mapa del código clave oculto (`.dev/`)

```text
.dev/
├── universal/                  # Base de datos hardware-db.json (Intel 6ª–14ª Gen), config-base.plist (OC 1.0.8) y 17 SSDTs Dortania/custom
├── universal-windows-creator/  # Código fuente C# de Universal-Hackintosh-USB-Creator.exe (HardwareScanner, OpenCoreBuilder, GUI 1-Clic)
├── universal-macos-app/        # Código fuente de Universal Hackintosh Installer.app (Cocoa JXA, helper, audio cycler, S3 autopatcher, universal-audit.py)
├── thunderbolt4/               # Parche 01-thinkpad-t14g2-s3-icm-dualnhi.patch sobre OpenUSB4 v0.9.0 (BSD-3-Clause)
├── hdmi-audio-driver/          # Módulo kernel -wex-tgl-hdmi-audio (C++/trampolines + S3 hooks + parche kern_xe.cpp)
├── hevc-encoder/               # Bundle unificado AppleIntelICLGraphicsVADriver: XeHEVCEncoder v0.2.0 + Gen12Vp9Decoder 8/10-bit
├── whateverxe-patches/         # Parches WhateverXe: HBR3, GPU Hang Recovery, H.264 Pitch-Fix (#235) y -wex-vp9-vt AMFI-safe
├── acpi-sources/               # Fuentes .dsl de los SSDTs del ThinkPad T14 Gen 2
├── daemons/                    # Código C de t14fan, t14kbl y LaunchAgent de CapsLock
├── macos-app/                  # Código fuente de ThinkPad T14 Gen 2 Installer.app + t14-audit.py
├── windows-usb-creator/        # Código fuente C# de ThinkPad-T14-Gen2-USB-Creator.exe
└── tools/                      # t14-audit.py, gen_minimal_theme.m, macserial.exe, ocvalidate y ocvalidate.exe (OpenCore 1.0.8)
```

### Herramientas de ingeniería inversa utilizadas
1. **Desensamblado y análisis de símbolos de kexts de Apple (`otool` + `nm` + `python3`):**
   ```zsh
   nm -m /System/Library/Extensions/AppleHDA.kext/Contents/MacOS/AppleHDA | grep -iE "HDMI|Widget_8086|EngineOutputDP|GroupFactory|NodeFactory"
   nm -m /Library/Extensions/AppleIntelTGLGraphicsFramebuffer.kext/Contents/MacOS/AppleIntelTGLGraphicsFramebuffer | grep -iE "enablePowerWellPG|disablePowerWellPG|hwSaveState|hwRestoreState|hwDisableAudioBuffer"
   otool -tV /System/Library/Extensions/AppleHDA.kext/Contents/MacOS/AppleHDA | grep -A 60 "handleValidEDIDAction"
   ```
2. **Referencia cruzada con Linux DRM `i915` y Linux `drivers/thunderbolt/` (`nhi.c`, `icm.c`, `pci.c`, `tb.c`):** contrastamos el orden de PG3/iDisp (`0x65900`, `0x48414`), `ICL_LC_GO2SX`, `ForcePower`, LTR en `TRP1`/`TRP2` y la transición D0/D3hot en S3.
3. **Telemetría en vivo vía `IORegistry`:**
   ```zsh
   ioreg -d1 -r -n Root | grep -E "TGLHdmi|TGLGpuRec|WEXVP9|WEXHEVC|WEXTGLVAPitch"
   ioreg -r -c OpenUSB4 -d 1 -l | grep -E "Stage1_|Stage2_|Stage4_|Stage5_|Stage7_"
   system_profiler SPAudioDataType SPThunderboltDataType
   pmset -g log | grep -iE "Sleep|Wake|Failure" | tail -n 30
   ```

### Las 7 causas raíz del Audio HDMI + S3 (`macOS 15.8.5 / 24H350`)

| # | Causa raíz en hardware real | Hook / Registro resuelto en `.dev/hdmi-audio-driver/kern_tgl_hdmi_audio.hpp` |
|---|---|---|
| **1** | **Clock gating de HDEF (`8086:A0C8`):** `CGCTL (0x48)` bit 6 (`MISCBDCGE=1`) bloqueaba al códec `#2` (`0x80862812`). | Limpieza continua `CGCTL &= ~0x40` + `TCSEL = 7`. |
| **2** | **Carrera de reloj en PG3:** `AUD_FREQ_CNTRL (0x65900)` volvía a `0x9010` (96 MHz) durante el sondeo de `AppleHDAController`. | Hook síncrono en `AppleIntelPowerWell::enablePowerWellPG` (`+0x5BEDC`) que restaura `0x65900 = 0x8010` y `0x48414 |= 0x80000000` en 0 ms. |
| **3** | **Códec `0x80862812` y ruta DDI B ausentes en `AppleHDA 600.2`:** faltaba **Convertidor `0x03` → Pin `0x06`**. | Parches verificados byte a byte (`memcmp`) en `GroupFactory`, `NodeFactory`, verbo vendor `0x781` (NID `0x02`), ruta `0x03→0x06` y DMA `engine+0x341`. |
| **4** | **Bug del BIOS Lenovo (`N34ET72W`):** dejaba `ConfigurationDefault` del Pin `0x06` en `0x00000000` (`LineOut`), abortando `AppleHDAEngine::init` (`0xe00002bc`). | Hook en `AppleHDAWidget_80862805::init` que reprograma Pin `0x06` a **`0x18560020`** (`Digital Other Out / HDMI`). |
| **5** | **Enlace iDisp cortado al desconectar:** `hwDisableAudioBuffer()` limpiaba `AUD_PIN_BUF_CTL (0x48414)` bit 31 dejando `0xe00002d6` al reconectar. | Hook en `hwDisableAudioBuffer()` que mantiene `AUD_PIN_BUF_ENABLE = 1` en hotplug *(cediendo paso en S3)*. |
| **6** | **Re-armado en Hotplug sin congelar WindowServer:** el códec debía despertarse en la ruta EDID de `AppleHDA`. | Hook no bloqueante (`< 0.5 ms`) en `AppleHDAHDMI_DPDriver::handleValidEDIDAction` (`AFG 0x01 → D0`, `0x781=0x03`, Conv `0x03` + Pin `0x06` en `D0` + `OUT_EN` + unmute). |
| **7** | **Pantalla negra en S3 de tapa (`GFX0` `setPowerState`):** retener `PG3` bloqueaba `disableDisplayEngine()` al dormir y `enableDisplayEngine()` al despertar. | Hooks en `hwSaveState` (libera `PG3` en S3) y `hwRestoreState` (deja despertar `GFX0` limpio y lanza `postWakeRearmThread` a +1.5 s). |

### Compilación manual para desarrolladores (`WhateverXe` y `OpenUSB4`)

```zsh
# 1. Compilar WhateverXe 0.9.0 con Audio HDMI + S3 + GPU Recovery + HEVC + Pitch-Fix + VP9 AMFI-safe
git clone https://github.com/b00t0x/WhateverXe.git && cd WhateverXe
git apply /ruta/al/repo/.dev/whateverxe-patches/01-tgl-typec-hbr3.patch
git apply /ruta/al/repo/.dev/whateverxe-patches/02-tgl-gpurec-rcs-ccs-recovery.patch
cp /ruta/al/repo/.dev/hdmi-audio-driver/kern_tgl_hdmi_* WhateverXe/
git apply /ruta/al/repo/.dev/hdmi-audio-driver/kern_xe.cpp.patch
git apply /ruta/al/repo/.dev/hevc-encoder/03-wex-hevc-enc.patch
git apply /ruta/al/repo/.dev/whateverxe-patches/04-wex-vp9-vt-and-all.patch
python3 tools/build.py --release

# 2. Compilar OpenUSB4 0.9.0 con los 5 parches ThinkPad T14 Gen 2 (S3 + ICM + Dual-NHI)
git clone https://github.com/yuanshuai2017/OpenUSB4.git && cd OpenUSB4
git apply /ruta/al/repo/.dev/thunderbolt4/01-thinkpad-t14g2-s3-icm-dualnhi.patch
make clean && make check
```

---

## Créditos
- **Dortania & Acidanthera** (`OpenCore 1.0.8`, `Lilu`, `AppleALC`, `VirtualSMC`, `WhateverGreen`, `RestrictEvents`, `HibernationFixup`, `RTCMemoryFixup`, `NVMeFix`, `BlueToolFixup`, `BrcmPatchRAM`, `Getting-Started-With-ACPI`).
- **`b00t0x/WhateverXe`** y **`b00t0x/CpuTopologyRebuild`** (issues `#124`, `#181`, `#235`, `#283`, `#296`, `#314`, `#348`).
- **[`yuanshuai2017/OpenUSB4`](https://github.com/yuanshuai2017/OpenUSB4)** (`v0.9.0`, licencia BSD-3-Clause) y sus contribuidores (`@qqaoshi888`, `@daliansky`, `@bmwisbmw`, `@yimaochem`) por la base open-source de Thunderbolt 4 / USB4 nativo en macOS.
- **[`moliyu/XeHEVCEncoder`](https://github.com/moliyu/XeHEVCEncoder)** (`v0.2.0`, MIT) y parches `-wex-hevc-enc` / `-wex-tglva-pitch-fix`.
- **[`rodgod-rr/XeVP9`](https://github.com/rodgod-rr/XeVP9)** (MIT), **Intel `intel-media-driver`** (MIT) y **Google `libvpx`** (BSD) por la referencia Gen12 HCP VP9 usada en `Gen12Vp9Decoder`.
- **`VoodooI2C`**, **`VoodooPS2`**, **`VoodooSMBus`/`VoodooRMI`**, **`Mieze`** (`RealtekRTL8111`, `LucyRTL8125Ethernet`, `AtherosE2200Ethernet`), **`USBToolBox`**, **`BrunoBBS/thinkpad-T14-Gen2-hackintosh`**, **`ForbiddenItlwm`**, **`BTLEAdvFixup`**, **`IntelSSTDMIC`**, **`RealtekCardReader`** y **`PC711Probe`**.
