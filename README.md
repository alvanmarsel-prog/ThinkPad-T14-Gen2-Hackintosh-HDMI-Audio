# ThinkPad T14 Gen 2 Intel — macOS Sequoia 15.8.5 con Audio HDMI Nativo + Hotplug + S3 Sleep

[![macOS](https://img.shields.io/badge/macOS-Sequoia%2015.8.5%20(24H350)-blue.svg)]()
[![OpenCore](https://img.shields.io/badge/OpenCore-1.0.8%20RELEASE-green.svg)]()
[![WhateverXe](https://img.shields.io/badge/WhateverXe-0.9.0%20HDMI%20%2B%20S3%20%2B%20HEVC%20%2B%20VP9-orange.svg)]()
[![HDMI Audio](https://img.shields.io/badge/HDMI%20Audio-48kHz%20Stereo%20%2B%20Hotplug-brightgreen.svg)]()
[![QuickSync](https://img.shields.io/badge/QuickSync-H.264%20%2B%20HEVC%20%2B%20VP9%208%2F10--bit%20HW-blueviolet.svg)]()

Instalador todo-en-uno (**Windows `.exe` + Apple `.app`/`.dmg`**) y configuración **OpenCore 1.0.8 RELEASE** con tema minimalista **`PureMinimal`** para **Lenovo ThinkPad T14 Gen 2 Intel** (`20W1`, Core i5-1145G7 / i5-1135G7 Tiger Lake-U, Intel Iris Xe `8086:9A49`), con **Audio HDMI estéreo nativo (48 kHz) + Hotplug + Suspensión/Despertar S3 de tapa limpio** (`-wex-tgl-hdmi-audio`), **QuickSync HW completo H.264 nítido + HEVC 8/10-bit HDR Encode hasta 4K** (`-wex-hevc-enc` + `-wex-tglva-pitch-fix`) y **decodificación VP9 8-bit y 10-bit HDR por hardware 100% AMFI-safe sin afectar Safari** (`-wex-vp9-vt` + `Gen12Vp9Decoder`).

---

## Instalación Automática (1 solo clic — Sin comandos)

Todo el proceso está empaquetado en **dos aplicaciones nativas** disponibles en **[GitHub Releases (`v1.0.0`)](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/latest)**:

| Plataforma | Descarga directa | Qué incluye dentro |
|---|---|---|
| **Windows 10 / 11** | [`ThinkPad-T14-Gen2-USB-Creator.exe`](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/download/v1.0.0/ThinkPad-T14-Gen2-USB-Creator.exe) | Formateo GPT FAT32 + descarga oficial de macOS Sequoia 15.8.x + EFI OpenCore 1.0.8 (`PC711Probe` activo desde el USB) + SMBIOS único (`macserial.exe`) + `ThinkPad T14 Gen 2 Installer.app` listo en el USB |
| **macOS** | [`ThinkPad-T14-Gen2-Installer-macOS.dmg`](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/download/v1.0.0/ThinkPad-T14-Gen2-Installer-macOS.dmg) | App nativa **`ThinkPad T14 Gen 2 Installer.app`** con autodetección de Fase 1 / Fase 2 en 1 clic, EFI completo con Audio HDMI + Hotplug + S3 Sleep/Wake, respaldos seguros fuera de la partición EFI, daemons ThinkPad y Modo Manual opcional |

### Flujo completo en 3 pasos

1. **Ajustes rápidos de BIOS (`F1` al encender):**
   - `Config → Power → Sleep State`: **`Linux`** *(obligatorio para S3)*
   - `Security → Secure Boot`: **`Disabled`**
   - `Security → Intel SGX / Device Guard`: **`Disabled`**
   - `Config → Thunderbolt → BIOS Assist / Pre-boot ACL`: **`Disabled`**
   - `Security → Virtualization (VT-x / VT-d)`: **`Enabled`**

2. **Crear el USB desde Windows (1 clic):**
   - Abre **`ThinkPad-T14-Gen2-USB-Creator.exe`**, elige tu memoria USB (mínimo 4 GB) y pulsa **`Preparar USB Completo Automáticamente`**.
   - Arranca la ThinkPad con **`F12`**, elige **`MACINSTALL`** → **`macOS Base System`** e instala macOS Sequoia en tu disco interno.

3. **Terminar en macOS con la app nativa (1 clic por fase):**
   - Al entrar al escritorio de macOS por primera vez, abre el USB y ejecuta **`ThinkPad T14 Gen 2 Installer.app`** *(desde el USB FAT32 creado en Windows abre directo sin bloqueos de Gatekeeper)*.
   - **Fase 1 (modo VESA inicial):** la app la detecta sola → pulsa **`Iniciar Fase 1 Automática`** (instala `WhateverXe-Graphics 0.4.6` + `XeHEVCEncoder v0.2.0` y activa el EFI acelerado con Audio HDMI + S3 Sleep + HEVC HW) → **apaga por completo y vuelve a encender**.
   - **Fase 2 (ya con Metal / Iris Xe activo):** abre de nuevo **`ThinkPad T14 Gen 2 Installer.app`** → pulsa **`Iniciar Fase 2 Automática`** (instala solo lo pendiente: HiDPI 1080p, S3 Sleep puro, bloqueo anti-Tahoe, fix Bluetooth AX201, Bloq Mayús sin retraso, `t14fan`/`t14kbl` y copia el EFI definitivo al SSD interno **sin tocar Windows `EFI/Microsoft`**, conservando tu SMBIOS validado y guardando respaldos en `/Library/Application Support/ThinkPadT14Hackintosh/EFI-Backups/` para no saturar la partición EFI de 200 MB).
   - *(Opcional: el botón inferior **`⚙ Modo Manual / Avanzado`** permite crear USBs, cambiar perfiles OpenCore o ejecutar diagnósticos manuales).*

> **Si descargaste `ThinkPad-T14-Gen2-Installer-macOS.dmg` directo desde Chrome/Safari en macOS Sequoia 15:**  
> Al ser software libre sin certificado de pago de Apple Developer, macOS añade cuarentena al descargarlo desde el navegador. Tras arrastrar la app a `/Applications`:
> - **Opción gráfica:** intenta abrirla → pulsa *Listo* → **Ajustes del Sistema → Privacidad y seguridad → `Abrir igualmente`**.
> - **Opción rápida (1 línea en Terminal):**
>   ```zsh
>   xattr -cr "/Applications/ThinkPad T14 Gen 2 Installer.app" && open "/Applications/ThinkPad T14 Gen 2 Installer.app"
>   ```

---

## Hardware verificado (`20W1S55C0M`, BIOS `N34ET72W 1.72`)

| Componente | Hardware real | Estado | Driver / Módulo |
|---|---|---|---|
| **CPU** | Intel Core i5-1145G7 (Tiger Lake-U) | ✅ Completo | `CPUFriend` + `CPUFriendDataProvider` |
| **iGPU** | Intel Iris Xe Graphics (`8086:9A49`) | ✅ Metal 2 + HW Decode H.264 / HEVC / **VP9 8 y 10-bit HDR** | `WhateverXe 0.9.0` (`-wex-vp9-vt`) + `WhateverXe-Graphics 0.4.6` + `Gen12Vp9Decoder` (AMFI-safe, bit-exact) |
| **QuickSync HW Encode** | Intel Gen12 VDBOX / VDEnc + HCP | ✅ **H.264 (HW) nítido + HEVC 8-bit y 10-bit Main10 (HW) hasta 4K** | `WhateverXe 0.9.0` (`-wex-hevc-enc` + `-wex-tglva-pitch-fix`) + [`XeHEVCEncoder v0.2.0`](https://github.com/moliyu/XeHEVCEncoder) (MIT) |
| **Bootloader & Auditoría** | OpenCore 1.0.8 OpenCanopy + Diagnóstico profundo | ✅ Tema **`PureMinimal`** (negro puro `#000000`, manzana Apple + logo Windows 11 blancos, transición directa a macOS) + Auditor profundo `t14-audit.py` | `EFI/OC/Resources/Image/PureMinimal` + botón *Diagnóstico* en la app |
| **Audio HDMI (puerto integrado)** | Intel Display Audio (`8086:2812`, DDI B Pin `0x06`) | ✅ **Estéreo 48 kHz + Hotplug + Re-armado tras S3** | `WhateverXe 0.9.0` (`-wex-tgl-hdmi-audio`) |
| **Audio analógico** | Realtek ALC257 (`10EC:0257`) | ✅ Altavoces + Jack 3.5 mm | `AppleALC 1.9.8` (`layout-id = 97`) |
| **Micrófono** | Intel SST DMIC | ✅ Activo | `IntelSSTDMIC 1.0.8` (`-sstdmiclayout=1`) |
| **NVMe SSD** | SK hynix PC711 (`1C5C:174A`) | ✅ Estable desde instalación USB + dual-boot Windows 11 | `PC711Probe.kext 1.8.2` (`NVMeFix` desactivado) |
| **Wi-Fi / BT** | Intel AX201 | ✅ WPA3 + AirDrop + BT nativo | `ForbiddenItlwm 0.8.0` + `BTLEAdvFixup` + `BlueToolFixup` |
| **Lector microSD** | Realtek RTS522A (`10EC:522A`) | ✅ Activo | `RealtekCardReader` + `RealtekCardReaderFriend` |
| **Suspensión S3 (tapa) / Ventilador / Teclado** | EC ThinkPad + S3 puro (`Linux` en BIOS) | ✅ **Cierre/apertura de tapa limpio**, silencioso y apagado rápido | `WhateverXe` S3 PG3 hooks, `t14fan`, `t14kbl`, `SSDT-GPRW`, `pmset` |
| **macOS Sequoia 15.8.5 (`24H350`)** | Ajustes del Sistema + actualizaciones OTA | ✅ Estable sin `SIGBUS` en Cryptex `os.dmg` | `RestrictEvents` (`revpatch=sbvmm`, `revcpu=0`) |

### Limitaciones conocidas de hardware / plataforma
- **Lector de huellas:** Touch ID requiere el coprocesador Secure Enclave de Apple (sin soporte en PC).
- **Thunderbolt 4 PCIe:** macOS no enumera dispositivos Thunderbolt PCIe en Tiger Lake; USB 3.x y salida de video por USB-C sí funcionan.
- **Hubs USB-C → HDMI baratos:** los hubs multipuerto que comparten solo 2 carriles DisplayPort con USB 3.0 en el PHY Dekel pueden mostrar líneas verdes o inestabilidad en el entrenamiento DP (`0xe00002bc`). Para máxima estabilidad en presentaciones/TV usa el **puerto HDMI nativo integrado** (DDI B) o un cable USB-C a DisplayPort/HDMI directo dedicado.

---

## Ingeniería Inversa del Driver de Audio HDMI + S3 en Tiger Lake (Guía Manual para Desarrolladores)

> Todo lo anterior es 100% automático. Esta sección documenta **exclusivamente las herramientas, metodología y código fuente oculto (`.dev/`)** usados para resolver el Audio HDMI, el Hotplug y la Suspensión S3 en Intel Tiger Lake (`WhateverXe` issues `#124`, `#181`, `#283`, `#296`, `#348`), con el fin de ayudar a otros desarrolladores a portarlo a otras versiones de macOS o placas Tiger Lake.

### 1. Mapa del código clave oculto (`.dev/`)

Todo el código fuente del proyecto se mantiene ordenado dentro de la carpeta oculta **`.dev/`** para no ensuciar la raíz del repositorio:

```text
.dev/
├── hdmi-audio-driver/      # Módulo kernel -wex-tgl-hdmi-audio (C++/trampolines + S3 hooks + parche kern_xe.cpp)
├── hevc-encoder/           # Bundle unificado AppleIntelICLGraphicsVADriver: XeHEVCEncoder v0.2.0 (MIT, moliyu) + Gen12Vp9Decoder 8/10-bit (MIT/BSD, inspirado en XeVP9 / intel-media-driver / libvpx)
├── whateverxe-patches/     # Parches WhateverXe: GPU Hang Recovery, H.264 Pitch-Fix (#235) y redirección por proceso VTDecoderXPCService (-wex-vp9-vt AMFI-safe)
├── acpi-sources/           # Fuentes .dsl de todos los SSDTs
├── daemons/                # Código C de t14fan, t14kbl y LaunchAgent de CapsLock
├── macos-app/              # Código fuente de ThinkPad T14 Gen 2 Installer.app (Mach-O C + Cocoa JXA + t14-audit.py + icono)
├── windows-usb-creator/    # Código fuente C# WinForms de ThinkPad-T14-Gen2-USB-Creator.exe
└── tools/                  # t14-audit.py (auditor profundo), gen_minimal_theme.m (generador PureMinimal), macserial.exe y ocvalidate.exe (OpenCore 1.0.8)
```

### 2. Herramientas de ingeniería inversa utilizadas

Para localizar offsets, firmas binarias y comportamiento de registros sin documentación pública de Apple:

1. **Extracción y desensamblado de kexts de Apple (`otool` + `nm` + `python3`):**
   - Inspección directa de los binarios reales en macOS Sequoia 15.8.5 (`24H350`):
     - `AppleIntelTGLGraphicsFramebuffer` (`16.0.0`)
     - `AppleHDA` (`600.2`) y `AppleHDAController`
   - Comandos base usados para localizar vtables, funciones y offsets relativos a `__TEXT`:
     ```zsh
     # Listar símbolos relevantes en AppleHDA o el framebuffer TGL
     nm -m /System/Library/Extensions/AppleHDA.kext/Contents/MacOS/AppleHDA | grep -iE "HDMI|Widget_8086|EngineOutputDP|GroupFactory|NodeFactory"
     nm -m /Library/Extensions/AppleIntelTGLGraphicsFramebuffer.kext/Contents/MacOS/AppleIntelTGLGraphicsFramebuffer | grep -iE "enablePowerWellPG|disablePowerWellPG|hwSaveState|hwRestoreState|hwDisableAudioBuffer"

     # Desensamblar una función específica para verificar instrucciones y crear firmas memcmp
     otool -tV /System/Library/Extensions/AppleHDA.kext/Contents/MacOS/AppleHDA | grep -A 60 "handleValidEDIDAction"
     ```
2. **Referencia cruzada con el driver DRM de Linux (`i915`):**
   - Comparación directa contra `drivers/gpu/drm/i915/display/intel_audio.c` e `intel_display_power.c` para el orden exacto de encendido/apagado de Power Well 3 (`PG3`), frecuencia de enlace iDisp (`AUD_FREQ_CNTRL 0x65900 = 0x8010`, 48 MHz) y `AUD_PIN_BUF_CTL (0x48414)`.
3. **Inspección en vivo de estado del kernel, suspensión S3 y códec HDA (`ioreg`, `system_profiler`, `pmset`, `kmutil`):**
   - El módulo expone contadores de telemetría en vivo directamente en `IORegistry` (`Root`) para depurar sin serial/kernel debugger:
     ```zsh
     ioreg -d1 -r -n Root | grep -E "TGLHdmi|TGLGpuRec"
     system_profiler SPAudioDataType
     pmset -g log | grep -iE "Sleep|Wake|Failure" | tail -n 30
     kmutil showloaded | grep -iE "WhateverXe|AppleHDA"
     ```
   - Propiedades publicadas por `kern_tgl_hdmi_audio.hpp`:
     - `TGLHdmiDisBufReady` (`Yes` cuando `hwDisableAudioBuffer` está hookeado)
     - `TGLHdmiBufSkipCount` (veces que el enlace eléctrico iDisp se protegió al desenchufar HDMI)
     - `TGLHdmiS3Ready` (`Yes` cuando los hooks S3 `hwSaveState` / `hwRestoreState` / `disablePowerWellPG` están activos)
     - `TGLHdmiS3Log` (4 × `uint32` en little-endian: `saveCalls`, `restoreCalls`, `pg3Releases`, `pg3Reacquires`)
     - `TGLHdmiHotplugLog` (último estado tras reconexión: `vid=0x80862812`, `verb 0xF81=0x3`, pin sense `0x80000000`, `ret=0x0`)
     - `TGLHdmiEngineLog` y `TGLHdmiDpInitLog` (resultado de inicialización de `AppleHDAEngineOutputDP` y `AppleHDAHDMI_DPDriver`)

### 3. Las 7 causas raíz descubiertas y sus hooks exactos (`macOS 15.8.5 / 24H350`)

| # | Causa raíz en hardware real | Hook / Registro resuelto en `.dev/hdmi-audio-driver/kern_tgl_hdmi_audio.hpp` |
|---|---|---|
| **1** | **Clock gating de HDEF (`8086:A0C8`):** `CGCTL (0x48)` bit 6 (`MISCBDCGE=1`) bloqueaba respuestas del códec Display Audio #2 (`0x80862812`). | Limpieza temprana y continua `CGCTL &= ~0x40` + `TCSEL = 7`. |
| **2** | **Carrera de reloj en PG3:** al activar PG3, el hardware reiniciaba `AUD_FREQ_CNTRL (0x65900)` de `0x8010` (48 MHz) a `0x9010` (96 MHz) durante el sondeo de `AppleHDAController`. | Hook síncrono en `AppleIntelPowerWell::enablePowerWellPG` (`+0x5BEDC`) que restaura `0x65900 = 0x8010` y `0x48414 |= 0x80000000` en **0 ms** + refcount de PG3. |
| **3** | **Códec `0x80862812` y ruta DDI B ausentes en `AppleHDA 600.2`:** faltaba el mapeo **Convertidor `0x03` → Pin `0x06`**. | Parches verificados byte a byte (`memcmp`) en `GroupFactory` (`+0x4BE90`), `NodeFactory` (`+0x4E144`), verbo vendor `0x781` nodo `0x02` (`+0x7E81E`), ruta `0x03→0x06` (`+0x7E8BF/+0x7EA7D`) y DMA `engine+0x341` (`+0x5CC89`). |
| **4** | **Bug del BIOS Lenovo (`N34ET72W`):** dejaba `ConfigurationDefault` (`verb 0xF1C`) del Pin `0x06` en `0x00000000` (`LineOut`, `case 0`), abortando `AppleHDAEngine::init` con `0xe00002bc`. | Hook en `AppleHDAWidget_80862805::init` (`+0x74CC8`) que reprograma Pin `0x06` a **`0x18560020`** (`Digital Other Out / HDMI`) vía `setConfigurationDefault` (`vtable[0x318]`). |
| **5** | **Enlace iDisp cortado en desconexión:** `AppleIntelFramebufferController::hwDisableAudioBuffer()` (`+0x51ED6`) limpiaba `AUD_PIN_BUF_CTL (0x48414)` bit 31, dejando `kIOReturnTimeout (0xe00002d6)` permanente al reconectar. | Hook en `hwDisableAudioBuffer()` (`+0x51ED6`) que mantiene `AUD_PIN_BUF_ENABLE = 1` en desconexiones en caliente *(y cede paso normalmente durante suspensión S3)*. |
| **6** | **Re-armado en Hotplug sin congelar WindowServer:** re-armar en callbacks de modeset causaba bloqueos; el códec debía despertarse en la ruta EDID de `AppleHDA`. | Hook no bloqueante (`< 0.5 ms`) en `AppleHDAHDMI_DPDriver::handleValidEDIDAction` (`vtable[0xBE0]`, `+0x47BC6`): `AFG 0x01 → D0`, `verb 0x781 = 0x03` (NID `0x02`), Conv `0x03` y Pin `0x06` en `D0` + `OUT_EN (0x40)` + unmute (`0x003=0xB000`). |
| **7** | **Pantalla negra en Suspensión/Despertar S3 de tapa (`GFX0` `setPowerState`):** retener `PG3` con `counts[1..3] += 1` impedía que `disableDisplayEngine()` corriera al dormir y hacía que `enablePowerWellPG` (`cmpl $1`) omitiera `enableDisplayEngine()` al despertar. | Hooks en `hwSaveState` (`+0x51542`) —libera `PG3` vía `disablePowerWellPG(power, 3)` (`+0x5B366`) y permite apagar el buffer de audio en S3— y `hwRestoreState` (`+0x515EA`) —deja despertar `GFX0` con `counts[1..3] == 0` y lanza `postWakeRearmThread` (+1.5 s) para re-adquirir `PG3` y restaurar `0x65900`, `0x48414`, `CGCTL` y `TCSEL`. |

> **Notas adicionales de estabilidad en macOS Sequoia 15.8.5 (`24H350`):**
> - **Pool dedicado de trampolines (`kern_tgl_hdmi_tramp.cpp`):** usa su propia sección `__TEXT,__text` de 1024 B (**0 bytes** consumidos del pool de Lilu), evitando colisiones con `AppleALC`. Si una futura versión de macOS cambia los offsets, las validaciones `memcmp` omiten los parches de forma segura sin provocar kernel panic.
> - **Fix `SIGBUS` / `APFS compressed data hash mismatch` en `Ajustes del Sistema`:** en Sequoia 15.8.5, el parche en memoria `cpuname` de `RestrictEvents` sobre `AppleSystemInfo.framework` conflictuaba con la verificación SHA-256 de bloques APFS del Cryptex sellado `os.dmg`. Los 4 perfiles `config*.plist` usan `revpatch=sbvmm` y `revcpu=0` (eliminando `revcpuname` de NVRAM), dejando *Ajustes del Sistema* 100% estable.

### 4. Compilación manual del driver `WhateverXe 0.9.0` (solo para desarrolladores)

```zsh
# 1. Clonar WhateverXe 0.9.0 base
git clone https://github.com/b00t0x/WhateverXe.git
cd WhateverXe

# 2. (Opcional) Aplicar parches HBR3 y GPU Hang Recovery
git apply /ruta/al/repo/.dev/whateverxe-patches/01-tgl-typec-hbr3.patch
git apply /ruta/al/repo/.dev/whateverxe-patches/02-tgl-gpurec-rcs-ccs-recovery.patch

# 3. Copiar el módulo de Audio HDMI + trampolines y aplicar los parches en kern_xe.cpp
cp /ruta/al/repo/.dev/hdmi-audio-driver/kern_tgl_hdmi_audio.hpp WhateverXe/
cp /ruta/al/repo/.dev/hdmi-audio-driver/kern_tgl_hdmi_tramp.hpp WhateverXe/
cp /ruta/al/repo/.dev/hdmi-audio-driver/kern_tgl_hdmi_tramp.cpp WhateverXe/
git apply /ruta/al/repo/.dev/hdmi-audio-driver/kern_xe.cpp.patch
git apply /ruta/al/repo/.dev/hevc-encoder/03-wex-hevc-enc.patch

# 4. Compilar Release (requiere Xcode / Command Line Tools + Lilu SDK)
python3 tools/build.py --release
```

*(Para desactivar temporalmente el módulo sin cambiar el kext, basta con quitar `-wex-tgl-hdmi-audio` de `boot-args`).*

---

## Créditos
- **OpenCore / Acidanthera** (`OpenCore`, `Lilu`, `AppleALC`, `VirtualSMC`, `WhateverGreen`, `BlueToolFixup`).
- **`b00t0x/WhateverXe`** y comunidad de los issues `#124`, `#181`, `#283`, `#296`, `#314` y `#348`.
- **[`moliyu/XeHEVCEncoder`](https://github.com/moliyu/XeHEVCEncoder)** (`v0.2.0`, licencia MIT) y parches `-wex-hevc-enc` / `-wex-tglva-pitch-fix` (`#235`, `#314`) para codificación Gen12 HEVC 8/10-bit Main10 (`Apple HEVC (HW)`) y corrección de bitrate/nitidez H.264 (`Apple H.264 (HW)` — reducción de 18× en sobreconsumo de bitrate), verificados aquí en Tiger Lake-U (`0x9A49`, `-disablegfxfirmware`, macOS Sequoia 15.8.5).
- **`BrunoBBS/thinkpad-T14-Gen2-hackintosh`** por la base ACPI, `t14fan` y `t14kbl`.
- **`ForbiddenItlwm` / `BTLEAdvFixup` / `IntelSSTDMIC` / `RealtekCardReader` / `PC711Probe`**.
