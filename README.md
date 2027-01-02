# macOS Sequoia en ThinkPad T14 Gen 2 Intel

Instaladores, configuración de OpenCore y controladores para los modelos **20W0 y 20W1 con Intel Iris Xe**. Las pruebas de referencia se realizaron en un T14 Gen 2 con Core i5-1145G7, Iris Xe `8086:9A49` y macOS 15.8.5. Comprueba el hardware de tu unidad antes de instalar. La variante AMD queda fuera de este proyecto.

[Guía de implementación para mantenedores de XeGfx](docs/IMPLEMENTATION.md) · [Índice de cambios por archivo y línea](docs/SOURCE-MAP.md)

[Investigación completa de la T14](docs/RESEARCH.md) · [Tablas de laboratorio](docs/MEASUREMENTS.md)

[Serie 31 · código, pruebas y comparación con XeGfx](metal3/tests/serie31/README.md) · Incluida en la instalación completa de Metal 3 4.2.0 en pruebas. La actualización exclusiva del framebuffer no instala el plugin. FFmpeg se distribuye por separado.

[Descargas](#descargas) · [Instalación](#instalación) · [Actualización](#actualización) · [Compatibilidad](#compatibilidad) · [Desarrollo](#desarrollo)

## Descargas

| Edición y notas de versión | Windows · EXE | macOS · DMG | Integridad |
|---|---|---|---|
| [Metal 3 · 4.0.0 estable](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/tag/v4.0.0-metal3) | [Crear USB](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/download/v4.0.0-metal3/ThinkPad-T14-Gen2-Metal3-USB-Creator.exe) | [Instalador](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/download/v4.0.0-metal3/ThinkPad-T14-Gen2-Metal3-Installer-macOS.dmg) | [SHA-256](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/download/v4.0.0-metal3/SHA256SUMS.txt) |
| [Metal 3 · 4.2.0 Serie 31 en pruebas](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/tag/v4.2.0-metal3) | [Crear USB](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/download/v4.2.0-metal3/ThinkPad-T14-Gen2-Metal3-USB-Creator.exe) | [Instalador](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/download/v4.2.0-metal3/ThinkPad-T14-Gen2-Metal3-Installer-macOS.dmg) | [SHA-256](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/download/v4.2.0-metal3/SHA256SUMS.txt) |
| [Metal 3 · 4.1.0 en pruebas](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/tag/v4.1.0-metal3) | [Crear USB](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/download/v4.1.0-metal3/ThinkPad-T14-Gen2-Metal3-USB-Creator.exe) | [Instalador](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/download/v4.1.0-metal3/ThinkPad-T14-Gen2-Metal3-Installer-macOS.dmg) | [SHA-256](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/download/v4.1.0-metal3/SHA256SUMS.txt) |
| [Metal 2 · 1.0.0 clásica](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/tag/v1.0.0) | [Crear USB](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/download/v1.0.0/ThinkPad-T14-Gen2-USB-Creator.exe) | [Instalador](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/download/v1.0.0/ThinkPad-T14-Gen2-Installer-macOS.dmg) | [SHA-256](https://github.com/alvanmarsel-prog/ThinkPad-T14-Gen2-Hackintosh-HDMI-Audio/releases/download/v1.0.0/SHA256SUMS.txt) |

- **Instalación nueva con Metal 3.** La 4.0.0 es la versión estable publicada. En algunos despertares se observó pérdida de aceleración HEVC con su controlador.
- **HEVC deja de funcionar después del reposo.** La 4.1.0 incorpora la [corrección de HuC](docs/HuC.md). Superó un ciclo de reposo sin monitor externo. Falta validar la creación de la USB en Windows físico y una instalación limpia completa.
- **Equipo con WhateverXe.** Sigue la [guía de Metal 2](docs/GUIA-METAL2.md) si quieres conservar la edición clásica. Mantén juntos la EFI y los controladores de la misma edición.

Para preparar una USB desde Windows, descarga el EXE. Si ya tienes macOS y quieres actualizar el controlador, descarga el DMG. Compara la suma SHA-256 del archivo con la de su fila.

> [!WARNING]
> **Formatear borra todas las particiones del dispositivo seleccionado.** Usa una memoria dedicada y guarda una copia de la EFI en otro disco. Incluso sin formatear, el creador 4.1.0 sustituye las carpetas de arranque OC y BOOT y genera un SMBIOS nuevo.

## Instalación

### 1. Revisar la BIOS

Pulsa **F1** al encender. Estos son los ajustes de referencia para este equipo. Anota los valores originales antes de cambiarlos.

| Opción | Valor de referencia |
|---|---|
| Config → Power → Sleep State | Linux para reposo S3 |
| Security → Secure Boot | Disabled |
| Intel SGX y Device Guard | Disabled |
| Thunderbolt 4 → BIOS Assist Mode, si aparece | Disabled |
| Virtualization → VT-x y VT-d | Enabled |

### 2. Preparar la USB e instalar Sequoia

1. En Windows, abre el creador y confirma el modelo, el tamaño y la letra de la memoria. En la 4.1.0 el formato está desmarcado inicialmente. Si hay varias particiones FAT32, identifica la de instalación con la etiqueta `MACINSTALL`.
2. Mantén activadas la descarga de Recovery desde Apple, la generación de SMBIOS y la copia del instalador de macOS. Necesitas conexión a Internet para descargar Recovery.
3. Enciende el ThinkPad con **F12**, elige la USB y abre **macOS Base System** en OpenCore. Comprueba el disco de destino antes de instalar.

### 3. Completar la instalación de Metal 3

Conserva la USB conectada. En la 4.0.0 abre la aplicación incluida en la memoria. En la 4.1.0 abre primero el DMG y ejecuta la aplicación que contiene. Revisa la acción indicada antes de autorizar los cambios de administrador.

1. **Primer arranque.** El asistente instala los controladores gráficos, reconstruye la colección auxiliar de extensiones y prepara el arranque acelerado en la USB. Reinicia desde ella.
2. **Segundo arranque.** Abre de nuevo el asistente. Revisa los ajustes de energía, Bluetooth, teclado, ventilador, preferencias de actualización de macOS y copia de la EFI al SSD. Comprueba que el equipo arranca desde el SSD antes de guardar la USB de recuperación.

La [guía de Metal 3](docs/GUIA-METAL3.md) describe el proceso de la 4.1.0, la firma local y los permisos de la aplicación.

## Actualización

Si ya usas XeGfx, abre el **DMG 4.1.0** directamente en macOS. Para actualizar el framebuffer no necesitas recrear la USB. El asistente identifica el controlador cargado por el comienzo de su UUID.

| Resultado | Acción |
|---|---|
| `C9638B0A` | El asistente ofrece actualizar solo XeGfxIntelFB. Revisa el respaldo, aplica el cambio y reinicia. La EFI se conserva. |
| `F051A73B` | La corrección ya está cargada. Comprueba el vídeo antes y después del reposo. |
| Otra versión cargada | Ejecuta el diagnóstico y revisa la compatibilidad antes de sustituir los controladores. |

El estado `READY` indica que el asistente no detectó tareas automáticas pendientes. La estabilidad tras el reposo y las salidas de vídeo externas requieren pruebas independientes.

## Compatibilidad

| Componente | Qué se comprobó | Qué queda pendiente |
|---|---|---|
| Iris Xe y pantalla interna | Metal 3 activo, panel 1080p y firmware DMC 2.12 | Repetir la suite completa con el framebuffer 4.1.0. Metal 4 queda fuera de las pruebas. |
| VideoToolbox y reposo | Con F051A73B, HuC volvió a autenticarse. H.264, HEVC y Main10 decodificaron 30/30 cuadros por hardware y HEVC VBR siguió activo. | Varios reposos consecutivos, reproducción 4K60 prolongada y compatibilidad con AirPlay. |
| HDMI | Imagen, cursor y audio a 48 kHz en pruebas anteriores | Repetir con el nuevo controlador, monitor externo, 4K60, DDC/CI, espejo y extensión. |
| USB-C y DisplayPort | Detección del adaptador y lectura del enlace en TC3 | Salida de imagen y audio. Pipe C experimental permanece desactivado por un bloqueo previo. |
| Thunderbolt 4 y USB4 | OpenUSB4 cargado y dos controladores detectados | Reconexiones y reposos repetidos con un dock o dispositivo PCIe físico. |
| Batería | El perfil probado usa `hibernatemode 3` y `standby 1` | Medir autonomía e hibernación nocturna. |
| Lector de huellas | Sin compatibilidad con Touch ID | — |

**Otros componentes documentados en el equipo de referencia.** Wi-Fi y Bluetooth Intel AX201, audio ALC257, micrófono Intel SST, NVMe SK hynix PC711, lector microSD Realtek, TrackPoint, panel táctil y teclado. La configuración de otras unidades puede variar.

Los resultados **108/108 de Metal 3**, **95/95 de vídeo** y **10/10 de USB4** proceden de [campañas anteriores](docs/logs/). Consulta las [mediciones de HuC](docs/HuC.md) para conocer el alcance de las pruebas de la 4.1.0. El FFmpeg 8.0.1 personalizado se distribuye por separado.

## Desarrollo

| Recurso | Contenido |
|---|---|
| [Guía técnica](docs/DEVELOPERS.md) · [Contribuciones a los proyectos originales](docs/UPSTREAM-CONTRIBUTIONS.md) | Arquitectura, versiones base y pruebas reproducibles |
| [EFI Metal 3](EFI-Metal3/) · [EFI clásica](EFI/) | Configuraciones de OpenCore por edición |
| [Asistente de macOS](metal3/macos-app/) · [Creador para Windows](metal3/windows-usb-creator/) | Código y compilación de los instaladores |
| [Parches](metal3/patches/) · [FFmpeg 8](metal3/ffmpeg8/) · [Pruebas](metal3/tests/) | Cambios de controladores, cliente de vídeo y pruebas de instalación |
| [Registro de reposo](docs/logs/phase14-beta2-s3-certified.txt) · [Sonda USB-C](docs/logs/phase13-tc-live-probe.txt) · [USB4](docs/logs/phase11-tb4-v2-verify.txt) | Evidencia histórica por subsistema |

El [parche 09](metal3/patches/09-hdmi-ggtt.patch) utiliza reservas dinámicas de i915 y tiene una base distinta a la del parche 05. Consulta [las instrucciones de aplicación](docs/HuC.md) antes de compilar.

Para informar de un problema, incluye modelo, versión de macOS, edición, UUID del controlador y pasos para reproducirlo. Oculta los números de serie, MLB, ROM y SystemUUID del equipo antes de compartir registros.

## Créditos y licencias

- **[`rodgod-rr/XeGfx-intel-drivers`](https://github.com/rodgod-rr/XeGfx-intel-drivers)**, **[`watchthelight-labs/WTLIntelGfx`](https://github.com/watchthelight-labs/WTLIntelGfx)**, **NullMoth Systems**, **`metal2vulkan`** y **Mesa ANV** — base fundamental de Metal 3 / Vulkan / VideoToolbox en Intel Xe sobre macOS.
- **`yuanshuai2017`** ([`OpenUSB4`](https://github.com/yuanshuai2017/OpenUSB4)) — base del stack Thunderbolt 4 / USB4 en macOS.
- **`Acidanthera` & `Dortania`** (`OpenCore`, `Lilu`, `VirtualSMC`, `AppleALC`, `RestrictEvents`, `BlueToolFixup`, `NVMeFix`, `HibernationFixup`, `RTCMemoryFixup`).
- **`b00t0x`** (`WhateverXe`, `AMFIAnchor`), **`moliyu`** (`XeHEVCEncoder`), **`rodgod-rr`** (`XeVP9`).
- **`OpenIntelWireless`**, **`retropineaple`** (`ForbiddenItlwm`, `BTLEAdvFixup`), **`IntelSSTDMIC`**, **`RealtekCardReader`**, **`PC711Probe`**, **`YogaSMC`** y **`BrunoBBS/thinkpad-T14-Gen2-hackintosh`**.

Consulta la [licencia de las aportaciones originales](metal3/patches/LICENSE.md). Los componentes de terceros y el firmware conservan sus propias condiciones de distribución.
