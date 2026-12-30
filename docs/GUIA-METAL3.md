# Guía de la Edición Metal 3 (`v4.1.0-metal3`)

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
1. Descarga `ThinkPad-T14-Gen2-Metal3-USB-Creator.exe` desde [Releases (`v4.1.0-metal3`)](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/tag/v4.1.0-metal3).
2. Identifica el disco por modelo, tamaño y letra. Si ya tiene FAT32, deja **Formatear** desmarcado. Con varias FAT32, identifica una con la etiqueta MACINSTALL. **Formatear borra todas las particiones**, incluso las de datos.
3. Mantén activada la generación de SMBIOS. El asistente crea una identidad nueva y valida los perfiles antes de sustituir las carpetas. Guarda tu EFI aparte antes de reutilizar una USB. Los archivos anteriores pasan a una carpeta T14-backup en la misma unidad cuando trabajas sin formatear.
4. Con las opciones predeterminadas se copian Recovery, OpenCore y el DMG. Para actualizar un sistema que ya funciona descarga directamente el DMG. No necesitas recrear la USB.

### 2. Instalar macOS
1. Arranca desde el USB (`F12` → `MACINSTALL` → `macOS Base System`).
2. Instala macOS normalmente en tu SSD. Durante esta etapa el video corre en modo básico (VESA), es normal.

### 3. Post-instalación en macOS (2 fases con 1 clic)
Abre el DMG de la USB o de Releases y ejecuta la app. Revisa la acción indicada antes de autorizar cambios.

**Instalaciones existentes**. La versión C9638B0A ofrece actualizar solo el framebuffer. Requiere la firma local existente y las herramientas de desarrollo para dwarfdump. El respaldo queda en `/Library/XeGfx-G15/backup/HuC-F051A73B`. Tras reiniciar, comprueba F051A73B y la [prueba de vídeo](HuC.md). Una versión desconocida abre diagnósticos. Una USB conectada por sí sola no solicita sustituir la EFI del SSD.

- **Fase 1 (instalar drivers Metal 3):**
  1. Genera una clave local de firma `AMFIAnchor` única para tu laptop y crea `XeGfxSetupAnchor.kext`.
  2. Extrae e instala los drivers Metal 3 en `/Library/GPUBundles/` y `/Library/Extensions/`, firmados con tu clave local.
  3. Reconstruye la caché de kexts (`AuxiliaryKernelExtensions.kc`) de forma segura guardando respaldos previos en `/Library/XeGfx-G15/backup/`.
  4. Valida los perfiles con ocvalidate y coloca la configuración acelerada en la única USB Metal 3 detectada (con `XeGfxSetupAnchor.kext` activado).
  5. **Reinicia** cuando termine. Al volver a arrancar, ya tendrás Metal 3 activo.

- **Fase 2 (ajustes finales y copia al SSD):**
  1. Vuelve a abrir la app.
  2. Configura reposo con hibernación segura (modo 3 y standby 1), desactivación de descargas automáticas y de la instalación automática de macOS, Bluetooth, Bloq Mayús sin retraso y daemons ThinkPad (`t14fan`, `t14kbl`).
  3. Instala `EFI-Metal3` en la EFI interna si se identifica una sola y la fase USB está registrada, conservando intacto Windows (`EFI/Microsoft`) y tu SMBIOS.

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
