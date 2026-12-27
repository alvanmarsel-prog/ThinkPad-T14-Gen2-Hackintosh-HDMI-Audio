# ThinkPad T14 Gen 2 Intel — macOS Sequoia 15.8.5 con Audio HDMI Nativo + Hotplug + S3 Sleep

[![macOS](https://img.shields.io/badge/macOS-Sequoia%2015.8.5%20(24H350)-blue.svg)]()
[![OpenCore](https://img.shields.io/badge/OpenCore-1.0.8%20RELEASE-green.svg)]()
[![WhateverXe](https://img.shields.io/badge/WhateverXe-0.9.0%20HDMI%20%2B%20S3%20%2B%20HEVC%20%2B%20VP9-orange.svg)]()
[![Thunderbolt 4](https://img.shields.io/badge/Thunderbolt%204%20%2F%20USB4-OpenUSB4%2040Gb%2Fs%20%2B%20S3-0071C5.svg)]()
[![Universal v2.0](https://img.shields.io/badge/Universal%201--Click-v2.0.0%20(Intel%206th--14th%20Gen)-success.svg)]()

---

## 🚀 Nuevo: Edición Universal 1-Clic (`Release v2.0.0` — Intel 6ª a 14ª Gen)

¿Tienes **otra PC o Laptop Intel (6ª–14ª generación)**? Usa nuestra **Edición Universal 100 % determinista** disponible en **[GitHub Releases (`v2.0.0`)](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/tag/v2.0.0)**:

| Plataforma | Descarga Universal (`v2.0.0`) | Qué automatiza en 1 solo clic |
|---|---|---|
| **Windows 10 / 11** | [`Universal-Hackintosh-USB-Creator.exe`](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/download/v2.0.0/Universal-Hackintosh-USB-Creator.exe) | Escanea tu CPU (Skylake → Raptor Lake), GPU (Intel / AMD / NVIDIA off), codec HDA, Wi-Fi/BT, Ethernet, Touchpad (I2C/SMBus/PS2), NVMe, **Thunderbolt 4 (`OpenUSB4`)** y soporte S3 (`powercfg /a`) → compila un **EFI OpenCore 1.0.8 a medida** validado con `ocvalidate.exe`, genera SMBIOS único (`macserial.exe`), descarga macOS Sequoia 15.8.x y graba el USB + app de macOS |
| **macOS** | [`Universal-Hackintosh-Installer-macOS.dmg`](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/download/v2.0.0/Universal-Hackintosh-Installer-macOS.dmg) | App nativa **`Universal Hackintosh Installer.app`**: autodetección de Fase 1 / Fase 2, instalación segura del EFI en el SSD (protegiendo Windows), **Asistente Automático de Audio (`AppleALC` layout-id)**, **Autoparche S3**, **Fix EDID RGB** y **Auditoría Universal (`universal-audit.py`)** |

---

## Instalación Automática — ThinkPad T14 Gen 2 (`Release v1.0.0`)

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

## Informe Completo: Qué SÍ funciona y Qué NO funciona

Verificado en hardware real (**Lenovo ThinkPad T14 Gen 2 Intel `20W1S55C0M`**, BIOS `N34ET72W 1.72`, Core i5-1145G7 Tiger Lake-U, Intel Iris Xe `8086:9A49`, Dual NHI Thunderbolt 4 `8086:9A1B` + `8086:9A1D`, SK hynix PC711 NVMe, macOS Sequoia `15.8.5 / 24H350`, OpenCore `1.0.8 RELEASE`) mediante el auditor profundo `.dev/tools/t14-audit.py` (**42/42 pruebas activas en verde, 0 fallos**):

### ✅ Lo que SÍ funciona

| Categoría | Funcionalidad | Estado | Módulo / Solución |
|---|---|---|---|
| **Gráficos y Pantalla** | Aceleración Metal 2 completa + pantalla interna 1080p HiDPI nítida | ✅ Completo | `WhateverXe 0.9.0` + `WhateverXe-Graphics 0.4.6` + Override HiDPI |
| **HW Decode (Reproducción)** | **H.264**, **HEVC 8/10-bit HDR** y **VP9 8/10-bit HDR** por hardware en VideoToolbox (YouTube 4K/HDR, Chrome, IINA, VLC; Safari intacto con AMFI) | ✅ Completo (bit-exact) | `WhateverXe` (`-wex-vp9-vt`) + `Gen12Vp9Decoder` en bundle unificado `AppleIntelICLGraphicsVADriver.bundle` |
| **HW Encode (Exportación / Grabación)** | **H.264 (HW)** nítido sin exceso de bitrate + **HEVC 8-bit y 10-bit Main10 HDR (HW)** hasta **4K UHD** | ✅ Completo | `WhateverXe` (`-wex-hevc-enc` + `-wex-tglva-pitch-fix`) + [`XeHEVCEncoder v0.2.0`](https://github.com/moliyu/XeHEVCEncoder) |
| **Salida de Video HDMI** | Puerto HDMI integrado (DDI B) 1080p/4K + override RGB-only (sin tinte verdoso YCbCr) + recuperación de GPU hang (`RCS↔CCS`) | ✅ Completo | `WhateverXe 0.9.0` + `DisplayVendorID` RGB-only |
| **Audio HDMI Nativo** | Estéreo 48 kHz por HDMI integrado + **Hotplug** (conectar/desconectar sin congelar ni perder audio) + re-armado automático tras S3 | ✅ Completo | `WhateverXe 0.9.0` (`-wex-tgl-hdmi-audio`, 31 parches AppleHDA + hooks PG3) |
| **Audio Analógico y Micrófono** | Altavoces internos, jack 3.5 mm (`ALC257`) y micrófono interno digital | ✅ Completo | `AppleALC 1.9.8` (`layout-id = 97`) + `IntelSSTDMIC 1.0.8` (`-sstdmiclayout=1`) |
| **Energía, Suspensión S3 y Térmica** | Suspensión/despertar **S3 puro al cerrar/abrir tapa** sin pantalla negra, apagado rápido, control de ventilador, teclado retroiluminado y Bloq Mayús sin retraso | ✅ Completo | `WhateverXe` S3 PG3 hooks, `pmset` S3, `SSDT-GPRW`, `t14fan`, `t14kbl`, `CPUFriend`, `YogaSMC` |
| **Conectividad** | Wi-Fi Intel AX201 (WPA3, AirDrop) y Bluetooth AX201 estable | ✅ Completo | `ForbiddenItlwm 0.8.0` + `BTLEAdvFixup` + `BlueToolFixup` |
| **Almacenamiento y Lector SD** | NVMe SK hynix PC711 en dual-boot con Windows 11 + lector microSD Realtek RTS522A | ✅ Completo | `PC711Probe.kext 1.8.2` (`NVMeFix` off) + `RealtekCardReader` / `RealtekCardReaderFriend` |
| **Thunderbolt 4 / USB4 Nativo** | **Dual NHI (`TDM0 9a1b` + `TDM1 9a1d`) a 40 Gb/s**, puentes PCIe `TRP1`/`TRP2` con LTR, topología nativa en *Información del Sistema*, **`Thunderbolt Bridge` (`bridge0`, `en4`/`en3`)** y **suspensión/despertar S3 puro (0 errores)** | ✅ Completo | [`OpenUSB4 0.9.0`](https://github.com/yuanshuai2017/OpenUSB4) + 5 parches propios para ThinkPad T14 Gen 2 (`.dev/thunderbolt4/01-thinkpad-t14g2-s3-icm-dualnhi.patch`, interruptor `-openusb4_off`) |
| **Sistema, Bootloader y Auditoría** | macOS Sequoia 15.8.5 sin crashes en *Ajustes del Sistema* (`SIGBUS` resuelto), bloqueo anti-Tahoe, arranque OpenCore **`PureMinimal`** (`#000000` + logos Apple/Windows blancos) y auditor profundo `t14-audit.py` | ✅ Completo | `RestrictEvents` (`revpatch=sbvmm`, `revcpu=0`), `EFI/OC/Resources/Image/PureMinimal`, app nativa 1 clic |

### ❌ Lo que NO funciona (limitaciones físicas o de arquitectura Apple)

| Componente | Estado | Razón técnica real |
|---|---|---|
| **Lector de huellas (Touch ID)** | ❌ No soportado | Touch ID exige el coprocesador Apple Secure Enclave; imposible en hardware PC. |
| **Hubs multipuerto USB-C → HDMI baratos** | ⚠️ Inestable | Los hubs que multiplexan USB 3.0 + video en solo 2 carriles DisplayPort sobre el PHY Dekel pueden fallar al entrenar (`0xe00002bc`) o mostrar interferencias verdes. Usa el **HDMI integrado** (DDI B) o un cable/adaptador USB-C → HDMI/DP de buena calidad. |
| **Metal 3 y Apple Intelligence** | ❌ No soportado | Exclusivos de Apple Silicon y GPUs más recientes con soporte Metal 3 en macOS. |
| **Decodificación AV1 por hardware** | ❌ Solo CPU (SW) | Aunque Tiger Lake tiene bloque AV1 en Linux/Windows, Apple nunca incluyó un backend GVA/AVD de AV1 para Intel en macOS; la reproducción AV1 corre por CPU sin problema. |

---

## Grandes Logros de Ingeniería (Qué fallaba, Cómo lo resolvimos y Métricas)

Este proyecto supera **5 barreras técnicas históricas** de Intel Tiger Lake (11ª gen, Gen12) en macOS que normalmente obligaban a renunciar a audio HDMI, suspensión S3, aceleración de video moderna o estabilidad de Safari/AMFI:

### 1. Audio HDMI Nativo (48 kHz) + Hotplug + Suspensión S3 sin pantalla negra (`-wex-tgl-hdmi-audio`)
- **El problema:** en Tiger Lake (`WhateverXe` issues `#124`, `#181`, `#283`, `#296`, `#348`), el códec Intel Display Audio (`8086:2812`) no respondía en macOS, el BIOS de Lenovo dejaba el Pin `0x06` sin configurar (`0x00000000`), al desconectar el cable el driver apagaba eléctricamente el bus iDisp impidiendo reconectar, y retener el Power Well 3 (`PG3`) rompía el despertar S3 dejando la pantalla en negro (`GFX0 setPowerState`).
- **Cómo lo resolvimos:** ingeniería inversa directa sobre `AppleHDA 600.2` y `AppleIntelTGLGraphicsFramebuffer 16.0.0` (contrastada con Linux `i915`), implementada en un módulo modular con su propia sección de trampolines de 1024 B (**0 bytes consumidos del pool de Lilu**) y 31 parches verificados por firma `memcmp`:
  1. Limpieza de `CGCTL (0x48)` bit 6 (`MISCBDCGE`) y `TCSEL = 7` en `HDEF`.
  2. Hook en `enablePowerWellPG` para restaurar al instante `AUD_FREQ_CNTRL (0x65900 = 0x8010, 48 MHz)` y `AUD_PIN_BUF_CTL (0x48414)`.
  3. Inyección de la ruta Convertidor `0x03 → Pin 0x06` (DDI B) + reprogramación del Pin `0x06` a `0x18560020` (`Digital Other Out / HDMI`) en `AppleHDAWidget_80862805::init`.
  4. Protección de `hwDisableAudioBuffer()` en hotplug + re-armado no bloqueante (`< 0.5 ms`) en `AppleHDAHDMI_DPDriver::handleValidEDIDAction`.
  5. Hooks S3 en `hwSaveState` / `hwRestoreState` que liberan limpiamente `PG3` antes de dormir y lanzan `postWakeRearmThread` (+1.5 s) al despertar para devolver el audio HDMI sin bloquear `GFX0`.
- **Resultado verificado:** `TGLHdmiPatches = 31`, `TGLHdmiDisBufReady = Yes`, `TGLHdmiPinReady = Yes`, `TGLHdmiS3Ready = Yes`, audio 48 kHz estéreo inmediato, hotplug infinito sin cuelgues y cierre/apertura de tapa S3 limpio.

### 2. Decodificación VP9 8-bit y 10-bit HDR por Hardware 100% AMFI-Safe sin afectar Safari (`-wex-vp9-vt` + `Gen12Vp9Decoder`)
- **El problema:** `AppleIntelTGLGraphicsVADriver.bundle` no incluye soporte de decodificación VP9. Las soluciones existentes en la comunidad parchean el binario de `AppleIntelTGLGraphicsVADriver` en disco, lo cual **rompe la firma de la CA de WhateverXe**, rompe AMFI y deja inutilizable la decodificación de video en Safari (`com.apple.WebKit.GPU`, que exige validación de librerías estricta).
- **Cómo lo resolvimos (arquitectura limpia en 2 capas):**
  - **Capa Kernel (`WhateverXe.kext`, `-wex-vp9-vt`):** publica `IOGVAXDecode="2"` e `IOGVAVP9Decode="2"` e instala un hook en `IORegistryEntry::copyProperty(const char *)` (verificado sin instrucciones RIP-relativas en el prólogo de XNU Sequoia `24H350`) que retorna `"AppleIntelICLGraphicsVADriver"` para la clave `"IODVDBundleName"` **exclusivamente cuando el proceso solicitante es `VTDecoderXPCService`** (servicio oficial de VideoToolbox que posee el entitlement `disable-library-validation`). Todos los demás procesos —incluido Safari (`com.apple.WebKit.GPU`)— siguen recibiendo `"AppleIntelTGLGraphicsVADriver"` firmado intacto.
  - **Capa Usuario (`Gen12Vp9Decoder` dentro del bundle unificado `/Library/GPUBundles/AppleIntelICLGraphicsVADriver.bundle`):** anuncia la capacidad AVD `{funcType=1, capMask=0x1000}` clonada de HEVC Decode, intercepta los contextos VP9 y programa directamente el motor **Gen12 HCP** sobre **VCS0 vía `IOAccelerator`** con su propio pool DPB Tile-Y de 9 buffers (manejo nativo de cambios de resolución mid-stream, sincronización coherente de tablas de probabilidad `vp9prob.c`, fence síncrono sin carreras en VCS dual y detiling rápido OWord 16B hacia el `IOSurface` de salida `420v` NV12 / `x420` P010). Cero offsets privados de `AppleIntelTGLGraphicsVADriver`.
- **Resultado verificado en VideoToolbox real:** `VTIsHardwareDecodeSupported('vp09') = 1`, `UsingHardwareAcceleratedVideoDecoder = 1`, **10/10 cuadros bit-exact MD5** en VP9 Profile 0 (8-bit `420v`) y **10/10 cuadros bit-exact MD5** en VP9 Profile 2 (10-bit HDR `x420` P010) contra los hashes oficiales de Google `libvpx`, manteniendo el aislamiento AMFI de Safari al 100%.

### 3. Codificación QuickSync HEVC 8-bit y 10-bit HDR Main10 hasta 4K sin HuC (`-wex-hevc-enc` + `XeHEVCEncoder v0.2.0`)
- **El problema:** con `-disablegfxfirmware` (necesario en Tiger Lake bajo macOS), el firmware HuC no está cargado y `AppleIntelTGLGraphicsVADriver` no expone codificación HEVC por hardware (`Apple HEVC (HW)`).
- **Cómo lo resolvimos:** integramos [`moliyu/XeHEVCEncoder v0.2.0`](https://github.com/moliyu/XeHEVCEncoder) (MIT) en el mismo bundle proxy unificado `/Library/GPUBundles/AppleIntelICLGraphicsVADriver.bundle` junto con la admisión `-wex-hevc-enc` (`IOGVAHEVCEncode="2"`, `IOGVACodec="Gen11"`), impulsando directamente el pipeline Gen12 **VDEnc + HCP** sin necesidad de HuC y reescribiendo el SPS a CTB 64×64 para compatibilidad total con `AppleGVAHEVCEncoder`.
- **Resultado verificado en silicio real (`0x9A49`):** **7/7 vectores de prueba superados** (`165–251 fps` en 1080p 8-bit, `87 fps` en 10-bit HDR Main10, 4K UHD funcional, `~47–51 dB PSNR`, 0 errores) y **4/4 pruebas en vivo de VideoToolbox** (`Apple HEVC (HW)` registrado).

### 4. Corrección de Bitrate y Nitidez en H.264 HW (`-wex-tglva-pitch-fix`, mejora de 18×)
- **El problema:** el encoder H.264 HW nativo de `AppleIntelTGLGraphics.kext` sufría un bug donde el kernel escribía un `SurfacePitch` duplicado (`WhateverXe #235`), generando archivos borrosos y con bitrate descontrolado.
- **Cómo lo resolvimos:** portamos y verificamos las 5 firmas binarias de `-wex-tglva-pitch-fix` contra `AppleIntelTGLGraphics.kext`, sanitizando el pitch en caliente antes del envío a VDBOX.
- **Resultado verificado en vivo:** `WEXTGLVAPitchFixReady = Yes`, contador activo (`WEXTGLVAPitchFixHits > 470` por sesión); en 30 cuadros H.264 1080p +B el tamaño cayó de **`414,341 B` a `23,095 B`** (**reducción de 17.9× en sobreconsumo de bitrate**, 0 errores y salto inmediato de nitidez).

### 5. Estabilidad Sequoia 15.8.5, Bootloader `PureMinimal` y Auditor Profundo (`t14-audit.py`)
- **Fix `SIGBUS` en *Ajustes del Sistema*:** identificamos que el parche `cpuname` de `RestrictEvents` alteraba páginas de `AppleSystemInfo.framework` dentro del Cryptex sellado `os.dmg`, disparando `APFS compressed data hash mismatch`. Al estandarizar `revpatch=sbvmm` y `revcpu=0` en los 4 perfiles `config*.plist`, el fallo desapareció por completo (0 crashes).
- **Tema OpenCore `PureMinimal` (`464 KB` vs `7.6 MB`):** generado programáticamente con CoreGraphics (`.dev/tools/gen_minimal_theme.m`) sobre fondo negro puro `#000000` (`DefaultBackgroundColor = 00000000`, sin `background.icns`) con manzana Apple blanca y logo Windows 11 blanco del mismo peso óptico para una transición fluida hacia la manzana de carga de macOS, liberando además 7+ MB en la partición EFI de 200 MB.
- **Auditor Profundo `t14-audit.py`:** herramienta de verificación integral integrada en el botón *Diagnóstico* de `ThinkPad T14 Gen 2 Installer.app` que audita en segundos OpenCore, NVRAM, kexts, logs de crashes/GPU Restarts, telemetría `WhateverXe`, EDID YCbCr, firmas de `GPUBundles`, pruebas reales de VideoToolbox (H.264/HEVC/VP9), aislamiento Safari/AMFI, S3, térmica, Wi-Fi/BT, disco y bloqueo anti-Tahoe.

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
- **[`rodgod-rr/XeVP9`](https://github.com/rodgod-rr/XeVP9)** (MIT), **Intel `intel-media-driver`** (MIT) y **Google `libvpx`** (BSD) por la referencia de comandos HCP Gen12, tablas de probabilidad y cuantización 8/10-bit usadas en nuestro `Gen12Vp9Decoder` standalone y AMFI-safe.
- **`BrunoBBS/thinkpad-T14-Gen2-hackintosh`** por la base ACPI, `t14fan` y `t14kbl`.
- **`ForbiddenItlwm` / `BTLEAdvFixup` / `IntelSSTDMIC` / `RealtekCardReader` / `PC711Probe`**.
