# Guía de la Edición Metal 3 (`v3.0.0-metal3`)

Esta edición reemplaza el stack gráfico clásico (`WhateverXe`) por **XeGfx** con aceleración **Metal 3** real en la GPU Intel Iris Xe (`8086:9A49`) del ThinkPad T14 Gen 2 Intel, manteniendo AMFI activo mediante firma local (`AMFIAnchor`).

---

## Qué incluye el paquete

No necesitas descargar archivos separados. Tanto el `.exe` de Windows como el `.dmg` de macOS traen todo integrado adentro:

- **`EFI-Metal3/`** (OpenCore 1.0.8 + tema `PureMinimal`):
  - `XeGfxHdmiAudio.kext v1.1.0`: habilita audio estéreo 48 kHz por HDMI de forma consistente en arranque y tras suspensión S3.
  - `XeGfxWebKit.kext`, `AMFIAnchor.kext`, `OpenUSB4.kext` (Thunderbolt 4), `PC711Probe.kext` (NVMe SK hynix), Wi-Fi/BT Intel AX201 (`ForbiddenItlwm`, `IntelBluetoothFirmware`, `BlueToolFixup`, `BTLEAdvFixup`), `AppleALC`, `IntelSSTDMIC`, `RealtekCardReader`, `YogaSMC`.
- **Drivers Metal 3 integrados dentro de la app de macOS:**
  - `NVMTLDriverXe.bundle` con corrección de mipmaps para texturas 3D y Texture Arrays.
  - `libnvmtl_translate.dylib` con corrección para **Object + Mesh Shaders** en macOS Sequoia 15.8+.
  - `XeGfxIntelFB.kext` con **cursor por hardware en Pipe B HDMI** (evita que el puntero desaparezca al ver video en pantalla externa) y manejo correcto de reposo S3.
  - `XeGfx.kext`, `XeGfxAccel.kext`, `XeGfxAGDC.kext` y `rcodesign` para firmar localmente con tu propia clave `AMFIAnchor`.

---

## Instalación paso a paso

### 1. Crear el USB en Windows
1. Descarga `ThinkPad-T14-Gen2-Metal3-USB-Creator.exe` desde [Releases (`v3.0.0-metal3`)](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/tag/v3.0.0-metal3).
2. Selecciona tu USB (mínimo 4 GB) y pulsa el botón de creación automática.
3. El USB queda listo con macOS Sequoia Recovery, `EFI-Metal3` configurado en modo instalación (`config-install.plist`), un SMBIOS único y la app `ThinkPad T14 Gen 2 Metal 3 Installer.app` completa.

### 2. Instalar macOS
1. Arranca desde el USB (`F12` → `MACINSTALL` → `macOS Base System`).
2. Instala macOS normalmente en tu SSD. Durante esta etapa el video corre en modo básico (VESA), es normal.

### 3. Post-instalación en macOS (2 fases con 1 clic)
Abre `ThinkPad T14 Gen 2 Metal 3 Installer.app` (desde el USB o desde `/Applications` si bajaste el `.dmg`). La app detecta en qué fase estás y te pide tu contraseña de administrador cuando necesita hacer cambios de sistema.

- **Fase 1 (instalar drivers Metal 3):**
  1. Genera una clave local de firma `AMFIAnchor` única para tu laptop y crea `XeGfxSetupAnchor.kext`.
  2. Extrae e instala los drivers Metal 3 en `/Library/GPUBundles/` y `/Library/Extensions/`, firmados con tu clave local.
  3. Reconstruye la caché de kexts (`AuxiliaryKernelExtensions.kc`) de forma segura guardando respaldos previos en `/Library/XeGfx-G15/backup/`.
  4. Cambia el USB a `config-acelerado.plist` (con `XeGfxSetupAnchor.kext` activado).
  5. **Reinicia** cuando termine. Al volver a arrancar, ya tendrás Metal 3 activo.

- **Fase 2 (ajustes finales y copia al SSD):**
  1. Vuelve a abrir la app.
  2. Configura reposo S3 puro (`pmset`), bloqueo de actualizaciones mayores no deseadas, Bluetooth, Bloq Mayús sin retraso y daemons ThinkPad (`t14fan`, `t14kbl`).
  3. Instala `EFI-Metal3` en la partición EFI de tu SSD interno (`/dev/disk0s1`), conservando intacto Windows (`EFI/Microsoft`) y tu SMBIOS.

---

## Si macOS bloquea la app (Gatekeeper)

Cuando bajas un `.dmg` desde un navegador en macOS Sequoia, Apple marca el archivo en cuarentena y puede decir que no se puede verificar el desarrollador. Dentro del mismo `.dmg` viene un archivo de texto con las instrucciones, pero puedes resolverlo en un segundo pegando esto en Terminal:

```zsh
xattr -cr "/Applications/ThinkPad T14 Gen 2 Metal 3 Installer.app" && open "/Applications/ThinkPad T14 Gen 2 Metal 3 Installer.app"
```

También puedes hacerlo sin Terminal: intenta abrir la app, pulsa **Listo**, entra en *Ajustes del Sistema → Privacidad y seguridad*, baja hasta el final y pulsa **Abrir igualmente**.

---

## Solución de problemas rápida

- **Pantalla negra o reinicio tras instalar drivers:** arranca desde el USB y en el selector de OpenCore usa `config-safe-vesa.plist` para entrar sin aceleración y restaurar el respaldo desde `/Library/XeGfx-G15/backup/`.
- **El audio HDMI no aparece como salida:** verifica en *Ajustes del Sistema → Sonido* que esté seleccionado `HDMI` (`48000 Hz`). Si tu TV/monitor se conectó en frío, desconecta y vuelve a conectar el cable una vez.
- **No entra en reposo S3:** revisa en BIOS (`F1`) que `Config → Power → Sleep State` esté en **Linux** (no en Windows).
- **Si quieres volver a Metal 2 (`WhateverXe`):** basta con usar los instaladores del release [`v1.0.0`](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/tag/v1.0.0); ambas ediciones son independientes.
