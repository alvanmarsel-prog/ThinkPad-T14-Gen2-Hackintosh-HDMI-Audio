# ThinkPad T14 Gen 2 Intel (Tiger Lake / Iris Xe) — Hackintosh macOS Sequoia 15.8.5 con Audio HDMI Nativo + Hotplug

[![macOS](https://img.shields.io/badge/macOS-Sequoia%2015.8.5%20(24H350)-blue.svg)]()
[![OpenCore](https://img.shields.io/badge/OpenCore-1.0.8%20RELEASE-green.svg)]()
[![WhateverXe](https://img.shields.io/badge/WhateverXe-0.9.0%20Custom%20HDMI%20Audio-orange.svg)]()
[![HDMI Audio](https://img.shields.io/badge/HDMI%20Audio-48kHz%20Stereo%20%2B%20Hotplug%20OK-brightgreen.svg)]()

Configuración **OpenCore 1.0.8 RELEASE** optimizada y probada en hardware real para **Lenovo ThinkPad T14 Gen 2 Intel** (`20W1`, Core i5-1145G7 / i5-1135G7 Tiger Lake-U, Intel Iris Xe `8086:9A49`), incluyendo un **módulo de kernel personalizado en `WhateverXe 0.9.0` que habilita Audio HDMI estéreo nativo (48 kHz) con Hotplug completo** — una de las limitaciones históricas más difíciles de Tiger Lake en macOS.

---

## Logro principal: Audio HDMI nativo + Hotplug en Intel Tiger Lake (`8086:9A49` / `8086:2812`)

En plataformas Intel Tiger Lake-U con `WhateverXe`, el audio por el puerto HDMI integrado normalmente no aparece (issues abiertos en `WhateverXe` `#124`, `#181`, `#283`, `#296`, `#348`). Mediante ingeniería inversa binaria directa sobre `AppleIntelTGLGraphicsFramebuffer` (16.0.0) y `AppleHDA` (600.2, macOS Sequoia 15.8.5 `24H350`), desarrollamos el módulo opt-in **`-wex-tgl-hdmi-audio`** ([código fuente completo aquí](extras/whateverxe-0.9.0-hdmi-audio/)) con su propio pool de trampolines `__TEXT,__text` de 1024 B (consume **0 bytes** del pool de Lilu, manteniendo intacto `AppleALC`).

### Las 6 causas raíz descubiertas y resueltas

| # | Problema encontrado en hardware real | Solución implementada en `kern_tgl_hdmi_audio.hpp` |
|---|---|---|
| **1** | **Clock gating de HDEF (`8086:A0C8`):** `CGCTL (0x48)` bit 6 (`MISCBDCGE=1`) bloqueaba las respuestas del códec Display Audio #2 (`0x80862812`). | Limpieza temprana y continua de `CGCTL &= ~0x40` + `TCSEL = 7` en `prepareEarly` y durante el arranque. |
| **2** | **Carrera de reloj en Power Well 3 (PG3):** al encenderse PG3 en `AppleIntelPowerWell::enablePowerWellPG`, el hardware reiniciaba `AUD_FREQ_CNTRL (0x65900)` de `0x8010` (48 MHz) a `0x9010` (96 MHz) justo cuando `AppleHDAController` sondeaba el códec #2. | Hook síncrono en `AppleIntelPowerWell::enablePowerWellPG` (`+0x5BEDC`) que restaura `0x65900 = 0x8010` y `AUD_PIN_BUF_ENABLE (0x48414 bit 31)` en **0 ms** + retención de PG3 vía `enablePowerWellPG(3)`. |
| **3** | **Soporte del códec `0x80862812` en `AppleHDA 600.2`:** el driver nativo de macOS no reconocía `0x80862812` ni el mapeo DDI B → **Pin `0x06` / Convertidor `0x03`**. | Parches verificados byte a byte (`memcmp`) en `GroupFactory` (`+0x4BE90`), `NodeFactory` (`+0x4E144`), verbo vendor `0x781` nodo `0x02` (`+0x7E81E`), constructor de rutas `0x03 → 0x06` (`+0x7E8BF/+0x7EA7D`) y bandera DMA `engine+0x341` (`+0x5CC89`). |
| **4** | **Bug del BIOS Lenovo (`N34ET72W`) en Pin `0x06`:** el BIOS dejaba `ConfigurationDefault` (`verb 0xF1C`) del Pin `0x06` en **`0x00000000`** (`Default Device = 0x0 = LineOut`), haciendo que `AppleHDAEngine::init` entrara al caso analógico (`case 0`) y abortara con `0xe00002bc`. | Hook en `AppleHDAWidget_80862805::init` (`+0x74CC8`) que programa el `ConfigurationDefault` a **`0x18560020`** (`Digital Other Out / HDMI`) vía `setConfigurationDefault` (`verbs 0x71C–0x71F`). |
| **5** | **Enlace eléctrico iDisp cortado al desconectar HDMI:** al desenchufar el cable, `AppleIntelFramebufferController::hwDisableAudioBuffer()` (`+0x51ED6`) limpiaba `0x48414` bit 31 (`AUD_PIN_BUF_ENABLE = 0`), provocando `kIOReturnTimeout (0xe00002d6)` permanente al reconectar. | Hook en `hwDisableAudioBuffer()` (`+0x51ED6`) que mantiene `AUD_PIN_BUF_ENABLE = 1` durante desconexiones en caliente (sin afectar sleep/apagado del sistema). |
| **6** | **Re-armado en Hotplug:** tras desconectar, el códec podía perder D0 o el bit `all-pins` (`0x781`). | Hook en `AppleHDAHDMI_DPDriver::handleValidEDIDAction` (`vtable[0xBE0]`, `+0x47BC6`) que despierta en `< 0.5 ms` en orden correcto: `AFG 0x01 → D0`, `verb 0x781 = 0x03` (nodo `0x02`), Convertidor `0x03` y Pin `0x06` en `D0` + `OUT_EN (0x40)` + `UNMUTE (0x3, 0xB000)`. |

### Resultado verificado en vivo (`system_profiler SPAudioDataType`)
```text
HDMI:
  Default Output Device: Yes
  Default System Output Device: Yes
  Manufacturer: Apple Inc.
  Output Channels: 2
  Current SampleRate: 48000
  Transport: HDMI
  Output Source: MS-HDMI-RX
```
- **Hotplug verificado:** desconectar y reconectar el cable HDMI múltiples veces restaura automáticamente el video y el audio estéreo por HDMI sin reinicios ni congelamientos (`3/3` reconexiones, `0` timeouts).
- **Efecto positivo adicional:** el manejo limpio de PG3 + `CGCTL` + S3 puro también hizo el **apagado y reinicio del equipo notablemente más rápido y estable**.

---

## Hardware probado y estado completo

Equipo de prueba: **Lenovo ThinkPad T14 Gen 2 (`20W1S55C0M`, BIOS `N34ET72W 1.72`)**

| Componente | Modelo real | Estado | Driver / Configuración |
|---|---|---|---|
| **CPU** | Intel Core i5-1145G7 (Tiger Lake-U, 4C/8T) | ✅ Funciona | `CPUFriend` + `CPUFriendDataProvider` |
| **iGPU** | Intel Iris Xe Graphics (`8086:9A49`) | ✅ Metal 2 + HW Decode H.264/HEVC (`1536 MB`) | `WhateverXe 0.9.0` (custom: HBR3 + GPU Hang Recovery + HDMI Audio) + `WhateverXe-Graphics 0.4.6` |
| **Audio HDMI** | Intel Display Audio (`8086:2812`, DDI B Pin `0x06`) | ✅ **Estéreo 48 kHz + Hotplug** | `WhateverXe 0.9.0` + boot-arg `-wex-tgl-hdmi-audio` |
| **Audio analógico** | Realtek ALC257 (`10EC:0257`) | ✅ Altavoces + Jack 3.5 mm | `AppleALC 1.9.8` (`layout-id = 97`) |
| **Micrófono interno** | Intel SST DMIC | ✅ Funciona | `IntelSSTDMIC 1.0.8` (`-sstdmiclayout=1`) |
| **NVMe SSD** | SK hynix PC711 (`1C5C:174A`) | ✅ Estable (dual-boot Windows 11) | `PC711Probe.kext 1.8.2` (`NVMeFix` desactivado, `DMAR` drop) |
| **Wi-Fi** | Intel AX201 | ✅ Nativo + WPA3 + AirDrop/Handoff | `ForbiddenItlwm 0.8.0` + `BTLEAdvFixup 0.9.15` |
| **Bluetooth** | Intel AX201 | ✅ Activo (`IOBuiltin = Yes`) | `IntelBluetoothFirmware 2.5.0` + `BlueToolFixup 2.7.2` + claves NVRAM |
| **Lector microSD** | Realtek RTS522A (`10EC:522A`) | ✅ Funciona | `RealtekCardReader 0.9.8` + `RealtekCardReaderFriend 1.0.5` |
| **Ethernet / USB / Webcam** | Intel I219 + USB-A 3.0 + USB-C + Cámara | ✅ Todo funcional | `IntelMausi` + `USBMap` |
| **Ventilador / Teclado / CapsLock** | EC ThinkPad | ✅ Control automático | `t14fan`, `t14kbl` y `local.capslock-nodelay` en `post-install/` |
| **Suspensión y Apagado** | S3 puro (`Sleep State = Linux`) | ✅ Fluido y limpio | `SSDT-GPRW` + `pmset hibernatemode 0 standby 0` |

> **Nota sobre lectores microSD en T14 Gen 2:** dependiendo del lote, algunos T14 Gen 2 traen lector **Realtek `10EC:522A`** (activado por defecto en este EFI) y otros traen **Genesys `GL9750`**. Revisa tu PCI ID si necesitas cambiar el kext del lector SD.

---

## ⚠️ Seguridad antes de usar este EFI (MUY IMPORTANTE)

1. **SMBIOS sanitizado:** Todos los archivos `EFI/OC/config*.plist` de este repositorio tienen placeholders en `PlatformInfo → Generic` (`C02XXXXXXXXX`, `00000000-0000-0000-0000-000000000000`). **Debes generar tu propio SMBIOS `MacBookPro16,2`** con `tools/generar-smbios.ps1` (Windows) o [GenSMBIOS](https://github.com/corpnewt/GenSMBIOS) antes de iniciar sesión en iCloud/iMessage.
2. **Versión de macOS:** Los offsets de `AppleHDA` en `-wex-tgl-hdmi-audio` están verificados byte a byte (`memcmp`) contra **macOS Sequoia 15.8.5 (build `24H350`, `AppleHDA 600.2`)** y **`AppleIntelTGLGraphicsFramebuffer 16.0.0`**. Si alguna versión distinta no coincide en firma binaria, los parches simplemente se omiten de forma segura sin causar kernel panic.
3. **SSD SK hynix PC711:** Este `config.plist` incluye `PC711Probe.kext` para evitar kernel panics en SSDs SK hynix PC711/BC711. Si tu ThinkPad usa otro NVMe (Samsung/WD/Kioxia), es inofensivo, aunque puedes desactivar `PC711Probe.kext` si lo deseas.
4. **Respaldo previo:** Prueba siempre primero desde un **USB FAT32** antes de copiar el EFI al SSD interno.

---

## Instalador Automático Todo-en-Uno para Windows (`.exe` — 1 solo clic)

Si partes desde **Windows 10 o Windows 11** y quieres preparar el USB desde cero sin comandos:
1. Descarga **`ThinkPad-T14-Gen2-USB-Creator.exe`** desde **[Releases → v1.0.0](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/latest)** (compilado automáticamente desde [`windows-usb-creator/`](windows-usb-creator/) mediante GitHub Actions, con todo el EFI y los archivos de post-instalación embebidos dentro del propio `.exe`).
2. Conecta una memoria USB (mínimo 4 GB) y haz doble clic en **`ThinkPad-T14-Gen2-USB-Creator.exe`**.
3. Selecciona tu USB en el desplegable y pulsa **`Preparar USB Completo Automáticamente`**.

El ejecutable hace todo solo:
- Formatea el USB en **GPT + FAT32** (`MACINSTALL`, creando partición UEFI de 16 GB FAT32 en USBs > 28 GB).
- Extrae el **EFI OpenCore 1.0.8 + `WhateverXe 0.9.0` (Audio HDMI + Hotplug)** activando `config-install.plist` para la primera instalación.
- Genera un **SMBIOS único (`MacBookPro16,2`)** con `macserial.exe` y valida con `ocvalidate.exe`.
- Descarga la imagen oficial de **macOS Sequoia 15.8.x** directo de Apple (`com.apple.recovery.boot\BaseSystem.dmg`).
- Copia la carpeta **`POST-INSTALACION-MACOS`** en el USB con **`INSTALADOR-GUI.command`** listo para terminar todo al entrar a macOS.

---

## Instalador Gráfico Automático para macOS (`INSTALADOR-GUI.command`)

Este repositorio incluye un **instalador gráfico nativo de macOS** (`INSTALADOR-GUI.command`, respaldado por [`tools/t14-gui-installer.js`](tools/t14-gui-installer.js) y [`tools/t14-gui-helper.sh`](tools/t14-gui-helper.sh)) escrito 100% en **Cocoa/JXA + Zsh sin dependencias externas**: funciona incluso en un macOS recién instalado sin Xcode, sin Python y sin binarios sin firmar bloqueados por Gatekeeper.

### ¿Cómo abrirlo?
Haz doble clic en **`INSTALADOR-GUI.command`** (o en Terminal: `zsh INSTALADOR-GUI.command`). Si descargaste el ZIP desde el navegador y macOS bloquea el archivo por cuarentena, ejecuta antes `xattr -cr .` dentro de la carpeta.

### ¿Qué automatiza el instalador GUI?
1. **Pestaña `1. USB Instalación` (Primera instalación desde cero):**
   - Detecta automáticamente solo discos **USB externos** (bloquea discos internos por seguridad).
   - Copia `EFI/` activando **`config-install.plist`** (VESA + verbose, necesario antes de instalar los drivers gráficos Metal) y deja guardado `config-acelerado.plist` listo para Fase 2.
   - Genera automáticamente un **SMBIOS único (`MacBookPro16,2`)** y lo aplica a todos los perfiles del USB.
2. **Pestaña `2. Post-Instalación` (Fase 1 + Fase 2):**
   - **Fase 1:** descarga e instala `WhateverXe-Graphics-0.4.6.pkg` y cambia el EFI del USB/SSD al perfil acelerado con Audio HDMI conservando tu SMBIOS.
   - **Fase 2 (seleccionable por casillas):** HiDPI 1080p autodetectado (`DisplayResolutionEnabled`), S3 Sleep puro (`pmset`), bloqueo de descargas automáticas de macOS (protección anti-Tahoe), fix NVRAM Bluetooth AX201, Caps Lock sin retraso y compilación/instalación de `t14fan` + `t14kbl`.
3. **Pestaña `3. SSD y Perfiles` (Arranque definitivo sin USB):**
   - Instala o actualiza el EFI en tu **SSD interno** (o cualquier USB) eligiendo entre los 4 perfiles (`Normal + Audio HDMI`, `Máxima Batería + Audio HDMI`, `Primera Instalación`, `Rescate VESA`).
   - **Protege Windows 10/11:** respalda tu `EFI/OC` previo, **nunca toca `EFI/Microsoft`**, conserva tu SMBIOS personal y valida `plutil` + SHA-256 de `WhateverXe.kext`.
4. **Pestaña `4. Diagnóstico` (1 clic, sin contraseña):**
   - Verifica Metal/Iris Xe, estado en vivo de Audio HDMI + Hotplug (`TGLHdmiDisBufReady`, `TGLHdmiHotplugLog`), GPU Recovery, kexts cargados, ventilador y energía, con botón para copiar el reporte al portapapeles.

---

## Instalación manual paso a paso

> **¿Por qué hay dos perfiles (`config-install.plist` vs `config.plist`)?**  
> La carpeta `EFI/` tiene los mismos kexts, drivers y SSDTs, pero durante la **primera instalación** macOS todavía no cuenta con los frameworks Metal/OpenGL de `WhateverXe-Graphics-0.4.6.pkg`, por lo que debe arrancar con `config-install.plist` (`WhateverGreen` + `-igfxvesa` + `-v`). Una vez instalado el paquete gráfico, se activa `config.plist` (`WhateverXe 0.9.0` + aceleración Metal + `-wex-tgl-hdmi-audio`).

### 1. Configurar BIOS (`F1` al encender)
- **Config → Power → Sleep State:** `Linux` (obligatorio para S3)
- **Security → Secure Boot:** `Disabled`
- **Security → Intel SGX / Device Guard:** `Disabled`
- **Config → Thunderbolt → BIOS Assist / Pre-boot ACL:** `Disabled`
- **Security → Virtualization (VT-x / VT-d):** `Enabled`

### 2. Generar tu SMBIOS único
En Windows: ejecuta `tools\generar-smbios.bat` (o en macOS usa `GenSMBIOS` eligiendo `MacBookPro16,2`) y coloca los valores en `EFI/OC/config.plist` y `EFI/OC/config-install.plist`.

### 3. Instalar macOS Sequoia 15.8.5 (sin aceleración primero)
1. Copia la carpeta `EFI/` a un USB FAT32 (GPT) con tu instalador/recovery de **macOS Sequoia 15.8.5**.
2. Renombra en `EFI/OC/`:
   - `config.plist` → `config-acelerado.plist`
   - `config-install.plist` → `config.plist`
3. Instala macOS arrancando desde el USB (`F12`).

### 4. Activar aceleración gráfica + Audio HDMI
1. Ya dentro de macOS Sequoia, descarga e instala **`WhateverXe-Graphics-0.4.6.pkg`**:
   - Descarga oficial: <https://github.com/b00t0x/WhateverXe-Graphics/releases/download/v0.4.6/WhateverXe-Graphics-0.4.6.pkg>
2. Aprueba la extensión si macOS lo solicita y **apaga el equipo**.
3. En `EFI/OC/`, vuelve a activar el perfil acelerado:
   - `config.plist` → `config-install.plist`
   - `config-acelerado.plist` → `config.plist`
4. Enciende el equipo: ya tendrás **Metal 2, decodificación H.264/HEVC, Wi-Fi/BT, audio interno y Audio HDMI estéreo + Hotplug** (`-wex-tgl-hdmi-audio` ya viene activado en `config.plist`).

### 5. Post-instalación recomendada (ventilador, teclado, HiDPI y S3 puro)
```zsh
zsh post-install/instalar-extras.sh
```
Y para S3 puro estable en ThinkPad T14 Gen 2:
```zsh
sudo pmset -a hibernatemode 0 standby 0 autopoweroff 0 powernap 0
sudo pmset -b tcpkeepalive 0
```

---

## Compilar el módulo de Audio HDMI desde cero (para desarrolladores)

Todo el código fuente del módulo HDMI Audio está incluido en [`extras/whateverxe-0.9.0-hdmi-audio/`](extras/whateverxe-0.9.0-hdmi-audio/):
- `kern_tgl_hdmi_audio.hpp` — Lógica completa de relojes PG3/HDEF, parches `AppleHDA 600.2`, fix de `ConfigurationDefault` del Pin `0x06`, bloqueo de `hwDisableAudioBuffer()` y re-armado hotplug.
- `kern_tgl_hdmi_tramp.hpp` / `kern_tgl_hdmi_tramp.cpp` — Pool dedicado de 1024 B en `__TEXT,__text` (0 bytes usados del pool de Lilu).
- `kern_xe.cpp.patch` — Parche mínimo de 3 puntos de entrada sobre `b00t0x/WhateverXe 0.9.0`.
- Ver detalles técnicos completos en [`extras/whateverxe-0.9.0-hdmi-audio/README.md`](extras/whateverxe-0.9.0-hdmi-audio/README.md).

### Verificación en vivo tras arrancar con `-wex-tgl-hdmi-audio`
```zsh
ioreg -d1 -r -n Root | grep -E "TGLHdmi"
system_profiler SPAudioDataType
```
Si necesitas desactivar temporalmente el módulo de Audio HDMI sin cambiar el kext, simplemente quita `-wex-tgl-hdmi-audio` de `boot-args`.

---

## Créditos y agradecimientos
- **OpenCore / Acidanthera** (`OpenCore`, `Lilu`, `AppleALC`, `VirtualSMC`, `WhateverGreen`, `BlueToolFixup`).
- **`b00t0x/WhateverXe`** y colaboradores de los issues `#124`, `#181`, `#283` (`@gupaixao`), `#296` y `#348` (`@ClaudevanAndrade`) por las bases de investigación de Display Audio en Tiger Lake.
- **`BrunoBBS/thinkpad-T14-Gen2-hackintosh`** por la base ACPI, `t14fan` y `t14kbl`.
- **`ForbiddenItlwm` / `BTLEAdvFixup` / `IntelSSTDMIC` / `RealtekCardReader` / `PC711Probe`**.
