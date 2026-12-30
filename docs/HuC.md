# VideoToolbox después del reposo en el ThinkPad T14 Gen 2

En este Tiger Lake, el controlador modificado conservó la aceleración HEVC después de un ciclo de reposo sin monitor HDMI. La GPU registró una bajada y una subida, 17 ms y 5 ms respectivamente, sin bloqueos. Los tiempos corresponden al controlador.

| Prueba | Antes del cambio, tras reposo | Nuevo arranque | Nuevo despertar |
|---|---|---|---|
| HuC | Error -5, 0xE0000020 | Autenticado | Autenticado |
| H.264 por hardware | 30/30 | 30/30 | 30/30 |
| HEVC por hardware | Sin confirmar | 30/30 | 30/30 |
| HEVC Main10 por hardware | Sin confirmar | 30/30 | 30/30 |
| HEVC VBR | Cuantización constante | VBR activo | VBR activo |

## ¿Qué cambió en el framebuffer?

El área fija de 15 MiB desde `0xFEF00000` del parche 05 invadía las reservas de GuC y HuC entre `0xFEE00000` y `0xFF200000`. El [parche 09](../metal3/patches/09-hdmi-ggtt.patch) pide a XeGfxResident una reserva i915 alineada a 256 KiB bajo ese límite. i915 gestiona la restauración. El cursor B conserva su posición. El solapamiento está comprobado. Un ciclo exitoso aún deja abierta la posibilidad de otras causas.

Desde una copia limpia de [XeGfx 9d8590f](https://github.com/rodgod-rr/XeGfx-intel-drivers/tree/9d8590f154b41777bbdc42f5ca6f469d9133839e), con PATCH apuntando al archivo 09, ejecutar `git apply --check "$PATCH"` y luego `git apply "$PATCH"`. No apilar sobre el 05. Esta publicación contiene fuentes. Las imágenes EFI existentes conservan su versión anterior.

Extractos del kernel en orden de arranque y reactivación, con el controlador F051A73B-DA29-334F-8198-C8FFD826AE3C instalado en el portátil.

```text
12:35:23.694 XeGfxHdmiFB: i915 scanout GGTT [0x01140000,0x02040000)
12:37:39.656 GT0: HuC: authenticated for all workloads
```

## ¿Cómo comprobar VideoToolbox?

Colocar [ffmpeg-8.0.1.tar.xz](https://ffmpeg.org/releases/ffmpeg-8.0.1.tar.xz) en [metal3/ffmpeg8](../metal3/ffmpeg8) y ejecutar allí `sh build.sh`. El script valida SHA-256 y compila en un directorio temporal local sin instalar. Esta versión limitada, sin red, inicializa Metal en el proceso, selecciona XeGfx para ambas sesiones de codificación e incluye ajustes de VP9 y formatos de color. Usar `-xegfx 0` como opción de salida para recuperar la selección habitual del codificador.

Desde el directorio del ejecutable compilado, repetir antes y después del reposo con tres archivos de 30 fotogramas, H.264, HEVC y Main10.

```sh
sysctl debug.xegfx_pm_info
export XEVT_LOG=1
unset DYLD_INSERT_LIBRARIES
./ffmpeg -xerror -loglevel repeat+verbose -hwaccel videotoolbox -i entrada.mov -an -fps_mode passthrough -f null -
./ffmpeg -loglevel repeat+verbose -f lavfi -i testsrc2=size=1280x720:rate=30 -frames:v 30 -c:v hevc_videotoolbox -allow_sw 0 -b:v 4M prueba.mov
```

Exigir 30 cuadros, `Verified VideoToolbox hardware decode` y `xevt: startSession`. Para el codificador comprobar `open HEVC`, `VBR` y 30 imágenes sin aviso `no HuC rate control`. Esto verifica el modo seleccionado. No mide la precisión del bitrate.

En pruebas separadas pasaron 11 casos de codificación y los vectores VP9 y AV1 de 8 y 10 bits coincidieron cuadro por cuadro con la referencia. Queda repetir varios ciclos con HDMI en escritorio extendido y espejo.
