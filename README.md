# ThinkPad T14 Gen 2 Intel — Hackintosh (macOS Sequoia)

> **Crédito y agradecimiento directo a Upstream / Upstream Credit:**  
> La edición Metal 3 de este proyecto está construida directamente sobre el extraordinario trabajo de **[`rodgod-rr/XeGfx-intel-drivers`](https://github.com/rodgod-rr/XeGfx-intel-drivers)** (sincronizado con `v0.3.2-beta.2+` @ `7007e77`), junto con **[`watchthelight-labs/WTLIntelGfx`](https://github.com/watchthelight-labs/WTLIntelGfx)**, **NullMoth Systems**, **Mesa ANV**, **[`yuanshuai2017/OpenUSB4`](https://github.com/yuanshuai2017/OpenUSB4)** (`v0.12.0`), **`b00t0x/WhateverXe`** y **Acidanthera**.  
> Todo lo publicado abajo son parches abiertos, pruebas reproducibles y hallazgos de hardware sobre Tiger Lake (`8086:9A49`) compartidos para contribuir de vuelta a upstream.

Configuración completa, parches de ingeniería inversa e instaladores todo-en-uno para **Lenovo ThinkPad T14 Gen 2 Intel** (`20W0` / `20W1`, Core i5-1145G7 / i5-1135G7 Tiger Lake-U, Intel Iris Xe `8086:9A49`) corriendo **macOS Sequoia 15.8.5 (`24H350`)** sobre **OpenCore 1.0.8**.

---

## Logros Técnicos y Contribuciones para Upstream (`XeGfx v0.3.2-beta.2+` en `8086:9A49`)

> **For upstream developers (`rodgod-rr` / Intel Xe macOS devs):** See the full technical breakdown & patch index in **[`docs/UPSTREAM-CONTRIBUTIONS.md`](docs/UPSTREAM-CONTRIBUTIONS.md)**. Every item below is backed by modular patches against `rodgod-rr/XeGfx-intel-drivers@7007e77` in [`metal3/patches/`](metal3/patches/) and raw live-hardware certification logs in [`docs/logs/`](docs/logs/).

| Área / Subsystem | Resultado Certificado en Hardware Real (`8086:9A49`) | Parche / Evidencia |
|---|---|---|
| **Metal 3 + Frontier Suite** | **`108/108 PASS, 0 FAIL, 0 SKIP`** en **`25.2 s`** *(2.0× más rápido tras merge con `v0.3.2-beta.2+`)* | [`07-metal3-frontier-shared-event-icb-llvm19.patch`](metal3/patches/07-metal3-frontier-shared-event-icb-llvm19.patch) · [`phase14-upstream-cert.txt`](docs/logs/phase14-upstream-cert.txt) |
| **VideoToolbox + Vulkan Video** | **`95/95 PASS, 0 FAIL, 0 SKIP`** (H.264, HEVC 8/10-bit, VP9 8/10-bit, AV1 8/10-bit + encode **PSNR ≥ 40 dB** en todos los cuadros, sin `DYLD_INSERT_LIBRARIES`) | [`06-vt-session1-ffmpeg-no-dyld-issue35.patch`](metal3/patches/06-vt-session1-ffmpeg-no-dyld-issue35.patch) · [`phase14-upstream-cert.txt`](docs/logs/phase14-upstream-cert.txt) |
| **Reposo S3 + Fix GGTT (`BootROM=0x50`)** | **Despertar GPU en `4 ms`** (`downs=1 ups=1 lost=0 wedged=0`, `DC9 err=0`, panel `258 ms`, Metal 3 + VT encode + TB4 operativos post-S3) | [`05-hdmi20-pipeb-ddc-dmc212-tc-dekel.patch`](metal3/patches/05-hdmi20-pipeb-ddc-dmc212-tc-dekel.patch) · [`phase14-beta2-s3-certified.txt`](docs/logs/phase14-beta2-s3-certified.txt) |
| **HDMI 2.0 Pipe B + Audio + DDC/CI** | **2.º `IOFramebuffer`** (`15 MiB` scanout, cursor HW Pipe B, Audio HDMI `48 kHz` vía `ELD`, GMBUS anti-hang, SCDC/DDC/CI) | [`05-hdmi20-pipeb-ddc-dmc212-tc-dekel.patch`](metal3/patches/05-hdmi20-pipeb-ddc-dmc212-tc-dekel.patch) · [`test_hdmi4a_unit.cpp`](metal3/tests/unit/test_hdmi4a_unit.cpp) |
| **Energía Display 12 + DMC 2.12** | **`tgl_dmc_ver2_12` (`4460 words`)** + `debug.xefb_power=0x3804f` → **`-42 %` RAPL en batería** (`17.6 W → 10.15 W` bajo carga activa) | [`05-hdmi20-pipeb-ddc-dmc212-tc-dekel.patch`](metal3/patches/05-hdmi20-pipeb-ddc-dmc212-tc-dekel.patch) · [`UPSTREAM-CONTRIBUTIONS.md`](docs/UPSTREAM-CONTRIBUTIONS.md) |
| **Thunderbolt 4 / USB4 (Dual NHI)** | **`OpenUSB4 v0.12.0-t14g2-v2` — `10/10 PASS`** pre y post-S3 (`9A1B` + `9A1D`, TRP LTR `0x0400`, watchdog ICM, 2 buses 40 Gb/s) | [`08-openusb4-v0120-t14g2-v2-icm-hotplug-s3.patch`](metal3/patches/08-openusb4-v0120-t14g2-v2-icm-hotplug-s3.patch) · [`phase11-tb4-v2-verify.txt`](docs/logs/phase11-tb4-v2-verify.txt) |
| **USB-C / DP Alt-Mode (Dekel PHY)** | **Sonda real en `TC3 (FIA2[0])`** (`DP 1.2 HBR2 5.4 Gbps`, 2 carriles, `EDID 256 B`, `0` errores) + headers Linux v6.12 (**`18/18` tests host**) | [`05-hdmi20-pipeb-ddc-dmc212-tc-dekel.patch`](metal3/patches/05-hdmi20-pipeb-ddc-dmc212-tc-dekel.patch) · [`phase13-tc-live-probe.txt`](docs/logs/phase13-tc-live-probe.txt) |

### Resumen de hallazgos clave (listos para portar a upstream)

1. **Causa raíz y fix de `GuC: BootROM = 0x50` al despertar de S3 (Top-of-GGTT map en Tiger Lake):**
   - En Tiger Lake, `i915` reserva `0xFEE00000..0xFEEFFFFF` (`uc_fw_ggtt_offset()`) para DMA de `tgl_guc_70.1.1.bin` y `tgl_huc_7.9.3.bin`. Colocar un framebuffer secundario en `0xFEE00000` sobreescribe las entradas GGTT del firmware y rompe la verificación RSA del BootROM al despertar de S3 (`BootROM = 0x50`).
   - Reubicar el scanout de 15 MiB en **`0xFEF00000..0xFFDFFFFF`** y el cursor Pipe B en **`0xFFE00000..0xFFE7FFFF`** (con `static_assert` en tiempo de compilación, debajo del cursor Pipe A `0xFFF60000`) restauró S3 limpio con `XeGfx v0.3.2-beta.2` en **`4 ms`**.
2. **VideoToolbox puro y `ffmpeg` HW en Sesión #1 sin `DYLD_INSERT_LIBRARIES` (Upstream `#35`):**
   - `XeGfxAccel` (`debug.xeaccel_vt_hints=23`) publica las llaves IORegistry de los plugins Apple `x86_64`, disparando el registro nativo de `NVMTLDriverXe → NMXVT_Register` incluso en clientes sin Metal (CLI `ffmpeg`, `vtprobe`).
   - Slots `.s1` en `xevt.c`/`xevtenc.c` (`VTRating=300` decode / `-50` encode) + fix de resize dinámico en `xeav1dec.c`/`xevp9dec.c` + fast-path zero-copy `IOSurface` (`video-direct`, **2.54× más rápido** en 4K H.264): **`95/95 PASS`**, encode H.264/HEVC **`30/30` HW** en `ffmpeg` stock sin tocar firmas.
3. **HDMI 2.0 universal en Pipe B, Audio `48 kHz`, GMBUS sin bloqueos y DDC/CI (Upstream `#42`):**
   - Parser EDID dinámico + DPLL fraccional + SCDC (`>340 MHz`) + 2.º `IOFramebuffer` (`15 MiB`) con cursor por hardware en Pipe B + paquete `ELD` para audio HDMI (`XeGfxHdmiAudio`).
   - Fix crítico de máquina de estados **GMBUS**: ciclo de datos `VALID|WAIT` → espera `HW_WAIT_PHASE` → ciclo `STOP` separado (elimina `SW_RDY` pegado tras un `NAK` de monitor sin DDC/CI).
4. **Frontera Metal 3 (`108/108 PASS`, 0 `SKIP`):**
   - **`MTLSharedEventHandle` cross-process real** sobre `IOSurface` global atómico (compatible con `NSKeyedArchiver` y `NSXPCCoder`, probado entre dos procesos OS vía `posix_spawn` con señal/espera GPU).
   - **Stage-Boundary Counter Sampling** (`TOP_OF_PIPE`, `VERTEX`, `FRAGMENT`, `BOTTOM_OF_PIPE`), **Sparse Textures** activas por defecto, **Tier 2 Bindless 256 texturas** (`array<texture2d, N>` en `NVMTLLibraryLoad.m` + `stage_input/mod.rs`), **GPU-encoded ICB BDA `ptrtoint`** (`icb_encode.rs` + `core_inst.rs`), **LLVM 19+ `mesh_lower.rs`** (Object/Mesh Shaders en Sequoia) y guarda SPIR-V anti-`SIGSEGV` contra el bug de `brw_instruction_scheduler` en Mesa ANV cuando `locs + [[point_coord]] + [[primitive_id]] > 16`.
   - **`NVMTLMetal4.m`** compilado con `MacOSX26.1.sdk` dentro del bundle: Metal 3 en Sequoia 15.8.5 y listo para Metal 4 en macOS 26 Tahoe.
5. **Firmware `DMC 2.12` para Tiger Lake + Energía Display 12:**
   - `xifb_dmc_tgl.h` (`tgl_dmc_ver2_12.bin`, `4460 words`) + guarda `PG2→PG3` en Pipe B HDMI + `debug.xefb_power=0x3804f` (`WM|MEMUP|DCPR|DMC|QGV|PANEL|REFCLK|DC9`). Medido con `powermetrics` RAPL real en batería: **`-42 %`** de consumo de paquete.
6. **USB-C / DP Alt-Mode (Dekel PHY) + `OpenUSB4 v0.12.0-t14g2-v2`:**
   - Sonda read-only `debug.xefb_tc_info` validada en hardware físico `TC3 (FIA2[0])` sin conflictos con `OpenUSB4` (`pin=D(2L)`, `DP 1.2 HBR2 5.4 Gbps`, `256 B EDID`).
   - Implementación Linux v6.12 bit-exacta (`xefb_tc_dkl.h`, `xefb_tc_dp.h`, `xefb_tc_pipec.h`), incluyendo el orden estricto de silicio Tiger Lake (`MGPLL` locked + `DDI_CLK_SEL_MG` **antes** de activar `PWR_WELL_CTL_DDI2`), verificado con **`18/18` pruebas unitarias host** (`clang++ -std=c++17 -Wall -Werror -O2`).

> **Límites conocidos (transparencia técnica):**
> - **HuC tras S3 (`XeGfx.kext` upstream):** tras despertar de S3, el firmware GuC/SLPC/RC y el encode H.264/HEVC HW sobreviven al 100 %, pero la re-autenticación HuC devuelve `status=0xE0000020` (desactiva `VK_KHR_video_decode_h265` hasta el próximo reinicio; VideoToolbox cae limpiamente a HEVC SW bit-exacto sin crashes).
> - **USB-C Pipe C modeset en vivo (`debug.xefb_tc_test=1`):** mantenido inactivo por defecto (`=0`) al arranque mientras se depura un bloqueo al activar Pipe C en caliente; la sonda read-only `debug.xefb_tc_info` y `OpenUSB4` funcionan sin problemas.
> - **4K@60 HDMI y DDC/CI positivo:** DPLL 594 MHz y SCDC/DDC/CI están verificados en pruebas unitarias (`12/12`), y el enlace HDMI físico está certificado hasta 1080p con receptor `MS-HDMI-RX` (sin monitor 4K físico conectado aún).
> - **Panel eDP sin PSR1 físico:** el panel de esta unidad reporta `DPCD 0x70=0x00`, por lo que `DMC 2.12` + `DC9` actúan en display sleep y S3 (no DC5/DC6 con pantalla encendida).

---

## 1. Elegir edición

Este repositorio mantiene **dos ediciones separadas** dedicadas al ThinkPad T14 Gen 2 Intel:

| Edición | Release | Gráficos | Cuándo usarla |
|---|---|---|---|
| **Metal 3 (`XeGfx`)** *(Recomendada)* | [`v3.0.0-metal3`](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/tag/v3.0.0-metal3) *(código/parches en `main` actualizados a `v0.3.2-beta.2+`)* | Metal 3 nativo en Intel Iris Xe (`108/108`), VideoToolbox HW H.264/HEVC/VP9/AV1 (`95/95`), HDMI 2.0 + cursor HW Pipe B + Audio 48 kHz, DMC 2.12 y reposo S3 en `4 ms` | Uso diario moderno, aceleración completa de vídeo y apps Metal 3 |
| **Clásica Metal 2 (`WhateverXe`)** | [`v1.0.0`](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/tag/v1.0.0) | Metal 2 (`WhateverXe 0.9.0`) + QuickSync por hardware (H.264, HEVC 8/10-bit y VP9 8/10-bit HDR), Audio HDMI y reposo S3 | Alternativa clásica estable si prefieres la rama Metal 2 |

- Guía detallada de Metal 3: [`docs/GUIA-METAL3.md`](docs/GUIA-METAL3.md)
- Guía detallada de Metal 2: [`docs/GUIA-METAL2.md`](docs/GUIA-METAL2.md)
- Notas técnicas y parches para upstream: [`docs/UPSTREAM-CONTRIBUTIONS.md`](docs/UPSTREAM-CONTRIBUTIONS.md)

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
| **Gráficos Intel Iris Xe (`8086:9A49`)** | Funciona | Metal 3 + Frontier (`108/108 PASS` en `25.2 s`) en `XeGfx v0.3.2-beta.2+`; listo para Metal 4 en macOS 26 Tahoe |
| **Vídeo HW (H.264, HEVC, VP9 y AV1 8/10-bit)** | Funciona | `95/95 PASS` en VideoToolbox + Vulkan Video (incluye **AV1 & VP9 8/10-bit HW decode** y **H.264/HEVC HW encode** en `ffmpeg` stock sin `DYLD_INSERT_LIBRARIES`) |
| **Pantalla interna 1080p** | Funciona | Brillo nativo, HiDPI, `DMC 2.12` (`4460 words`) y Display 12 power (`0x3804f`, `-42 %` RAPL en batería) |
| **Salida HDMI integrada (DDI B)** | Funciona | 2.º `IOFramebuffer` (`15 MiB`), cursor HW Pipe B, EDID dinámico, GMBUS anti-hang y soporte SCDC/DDC/CI |
| **Audio HDMI (48 kHz)** | Funciona | `XeGfxHdmiAudio` (`ELD`) en Metal 3; módulo `-wex-tgl-hdmi-audio` en Metal 2. Sobrevive a reposo S3 |
| **Altavoces, jack 3.5 mm y micrófono** | Funciona | `AppleALC` (`ALC257`, `layout-id=97`) + `IntelSSTDMIC` |
| **Suspensión / despertar S3** | Funciona | Requiere `Sleep State = Linux` en BIOS; despertar GPU certificado en **`4 ms`** (`0xFEF00000` GGTT fix) |
| **Thunderbolt 4 / USB4 (Dual NHI)** | Funciona | `OpenUSB4 v0.12.0-t14g2-v2` (`10/10 PASS` pre y post-S3, `TDM0` + `TDM1`, TRP LTR `0x0400`, 2 buses 40 Gb/s) |
| **USB-C / DP Alt-Mode (Dekel PHY)** | Parcial (sonda OK) | Detección FIA + DPCD + EDID validada en `TC3` (`5.4 Gbps`, 0 errores); modeset activo Pipe C en desarrollo (inactivo por defecto) |
| **Wi-Fi y Bluetooth (Intel AX201)** | Funciona | `ForbiddenItlwm` + `IntelBluetoothFirmware` + `BlueToolFixup` + `BTLEAdvFixup` |
| **NVMe SK hynix PC711 y lector microSD** | Funciona | `PC711Probe` activo desde el USB + `RealtekCardReader` |
| **Teclado, TrackPoint, Touchpad y ventilador** | Funciona | `VoodooPS2`, `YogaSMC`, `t14fan` y `t14kbl` |
| **Lector de huellas (Touch ID)** | No funciona | Exclusivo de hardware Apple con Secure Enclave |

---

## 5. Para desarrolladores (Ingeniería inversa y contribuciones)

Todo el código fuente, los parches modulares, las pruebas unitarias y los logs de hardware real están abiertos para facilitar su revisión y adopción en upstream o en otras laptops Intel Xe (Tiger Lake, Alder Lake, Raptor Lake, Meteor Lake).

- 👉 **[Notas técnicas para upstream (`docs/UPSTREAM-CONTRIBUTIONS.md`)](docs/UPSTREAM-CONTRIBUTIONS.md)** — índice de parches `04..08`, mapa exacto GGTT `0xFEE00000→0xFEF00000`, detalles de `#35` y `#42`, y comandos de verificación.
- 👉 **[Guía completa de ingeniería inversa (`docs/DEVELOPERS.md`)](docs/DEVELOPERS.md)** — metodología (`nm`/`otool`, AIR IR, MMIO/DBUF/GGTT vs Linux `i915` y `drivers/thunderbolt`).
- **Parches modulares contra `rodgod-rr/XeGfx-intel-drivers@7007e77` ([`metal3/patches/`](metal3/patches/)):**
  - [`04-xegfx-t14g2-complete-vs-7007e77.patch`](metal3/patches/04-xegfx-t14g2-complete-vs-7007e77.patch) — diff completo limpio sobre upstream `7007e77`.
  - [`05-hdmi20-pipeb-ddc-dmc212-tc-dekel.patch`](metal3/patches/05-hdmi20-pipeb-ddc-dmc212-tc-dekel.patch) — `XeGfxIntelFB` + `XeGfxAGDC`: HDMI 2.0, Pipe B HW cursor, GMBUS fix, GGTT `0xFEF00000` S3 fix, DMC 2.12, USB-C Dekel PHY/DP.
  - [`06-vt-session1-ffmpeg-no-dyld-issue35.patch`](metal3/patches/06-vt-session1-ffmpeg-no-dyld-issue35.patch) — `XeGfxAccel` + `video/`: `debug.xeaccel_vt_hints=23`, slots `.s1` (`#35`), resize AV1/VP9.
  - [`07-metal3-frontier-shared-event-icb-llvm19.patch`](metal3/patches/07-metal3-frontier-shared-event-icb-llvm19.patch) — `plugin/` + `translator/`: `NVMTLSharedEventHandle`, Stage-Boundary Counters, Sparse default, Tier 2 Bindless 256, GPU ICB BDA, LLVM 19+ `mesh_lower.rs`, guarda ANV SBE>16.
  - [`08-openusb4-v0120-t14g2-v2-icm-hotplug-s3.patch`](metal3/patches/08-openusb4-v0120-t14g2-v2-icm-hotplug-s3.patch) — `OpenUSB4 v0.12.0` Dual NHI + TRP LTR + ICM S3 watchdog.
- **Pruebas unitarias host (`18/18 PASS`) y suite Metal 3 (`108/108 PASS`):** [`metal3/tests/unit/`](metal3/tests/unit/) y [`metal3/tests/metal3-suite/`](metal3/tests/metal3-suite/).
- **Logs de certificación en hardware real:** [`docs/logs/`](docs/logs/).

---

## 6. Estructura del repositorio

```text
├── EFI-Metal3/           # OpenCore 1.0.8 para Edición Metal 3 (XeGfx)
├── EFI/                  # OpenCore 1.0.8 para Edición Clásica Metal 2 (WhateverXe)
├── docs/
│   ├── UPSTREAM-CONTRIBUTIONS.md  # Resumen técnico directo para rodgod-rr y devs XeGfx
│   ├── DEVELOPERS.md              # Ingeniería inversa, parches y compilación
│   ├── GUIA-METAL3.md             # Guía de usuario — Edición Metal 3
│   ├── GUIA-METAL2.md             # Guía de usuario — Edición Clásica Metal 2
│   └── logs/                      # Logs crudos certificados en hardware real (8086:9A49)
├── metal3/
│   ├── patches/                   # Parches 01..08 sobre rodgod-rr/XeGfx-intel-drivers@7007e77
│   └── tests/                     # Suite Metal 3 (108 tests) + unit tests host (18 grupos)
├── metal2/               # Parches WhateverXe, HDMI Audio, HEVC/VP9, OpenUSB4 e instaladores Metal 2
└── shared/               # Fuentes ACPI (.dsl), daemons (t14fan, t14kbl) y utilidades compartidas
```

---

## 7. Créditos

- **[`rodgod-rr/XeGfx-intel-drivers`](https://github.com/rodgod-rr/XeGfx-intel-drivers)**, **[`watchthelight-labs/WTLIntelGfx`](https://github.com/watchthelight-labs/WTLIntelGfx)**, **NullMoth Systems**, **`metal2vulkan`** y **Mesa ANV** — base fundamental de Metal 3 / Vulkan / VideoToolbox en Intel Xe sobre macOS.
- **`yuanshuai2017`** ([`OpenUSB4`](https://github.com/yuanshuai2017/OpenUSB4)) — base del stack Thunderbolt 4 / USB4 en macOS.
- **`Acidanthera` & `Dortania`** (`OpenCore`, `Lilu`, `VirtualSMC`, `AppleALC`, `RestrictEvents`, `BlueToolFixup`, `NVMeFix`, `HibernationFixup`, `RTCMemoryFixup`).
- **`b00t0x`** (`WhateverXe`, `AMFIAnchor`), **`moliyu`** (`XeHEVCEncoder`), **`rodgod-rr`** (`XeVP9`).
- **`OpenIntelWireless`**, **`retropineaple`** (`ForbiddenItlwm`, `BTLEAdvFixup`), **`IntelSSTDMIC`**, **`RealtekCardReader`**, **`PC711Probe`**, **`YogaSMC`** y **`BrunoBBS/thinkpad-T14-Gen2-hackintosh`**.
