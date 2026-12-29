# Documentación para Desarrolladores

Esta sección reúne todos los parches, fuentes y comandos de compilación del proyecto para que otros desarrolladores puedan auditarlos o adaptarlos a otras laptops Intel (Tiger Lake, Alder Lake, Raptor Lake o Meteor Lake).

---

## Parte A — Edición Metal 3 (`metal3/`)

Todo el trabajo de Metal 3 parte de [`XeGfx-intel-drivers`](https://github.com/rodgod-rr/XeGfx-intel-drivers) (i915 + Mesa ANV + `NVMTLDriverXe` + `libnvmtl_translate.dylib`). Los parches están separados por componente dentro de [`metal3/`](../metal3):

```text
metal3/
├── patches/
│   ├── 01-mesh-lower-llvm19-attrs.patch          # Fix Object + Mesh Shaders en macOS Sequoia 15+
│   ├── 02-xegfxintelfb-hdmi-hw-cursor.patch      # Cursor por hardware en Pipe B HDMI
│   ├── 03-nvmtl-vk-mipmaps-3d-array.patch        # Generación de mipmaps en 3D y Texture Arrays
│   └── 04-xegfx-t14g2-complete-vs-upstream.patch # Diff completo contra upstream XeGfx v0.3.2-beta.1
├── src/XeGfxHdmiAudio/                           # Kext standalone de audio HDMI (C++ + build.sh)
├── tests/metal3-suite/                           # Suite de pruebas Metal 3 para validar drivers
├── tools/                                        # Firma local AMFIAnchor y scripts de instalación
├── macos-app/                                    # Código de la app nativa de macOS
└── windows-usb-creator/                          # Código C# del creador de USB de Windows
```

### 1. Fix de Object + Mesh Shaders en Sequoia (`01-mesh-lower-llvm19-attrs.patch`)
- **Archivo:** `translator/translator/src/mesh_lower.rs`
- **Problema:** en macOS Sequoia 15.8+ (`metalfe` basado en LLVM 19+), el IR generado para llamadas `@air.set_*_mesh(...)` incluye atributos de parámetro intermedios (`noundef`, `nonnull`, `captures(none)`, `align N`, `dereferenceable(N)`). La sustitución textual original solo buscaba `ptr addrspace(1) %outMesh.coerce` y `ptr addrspace(1) nocapture %outMesh.coerce`, dejando sin redirigir las escrituras hacia `%m2v.mesh`. El pipeline compilaba sin error pero no dibujaba geometría.
- **Cambio:** se reemplaza cualquier operando `{out_ty} <atributos> {mesh_value}` por `{out_ty} %m2v.mesh` respetando paréntesis balanceados y nombres de valores sin colisiones de prefijo. Incluye test unitario en Rust.
- **Portabilidad:** aplica a cualquier GPU que use `libnvmtl_translate.dylib` en macOS Sequoia 15+.
- **Compilación:**
  ```zsh
  cd XeGfx-intel-drivers
  git apply /ruta/al/repo/metal3/patches/01-mesh-lower-llvm19-attrs.patch
  cargo test --manifest-path translator/translator/Cargo.toml mesh_lower
  XEGFX_OUT=/tmp/xegfx-build bash build/build_xlate.sh
  ```

### 2. Cursor por Hardware en Pipe B HDMI (`02-xegfxintelfb-hdmi-hw-cursor.patch`)
- **Archivos:** `kexts/XeGfxIntelFB/xefb_hdmi_fb.h` y `kexts/XeGfxIntelFB/xefb_hdmi_pipeb.h`
- **Problema:** `XeGfxHdmiFramebuffer` reportaba `kIOHardwareCursorAttribute = 0` y mantenía `CUR_CTL_B = 0`. Al reproducir video a 30/60 FPS en pantalla HDMI, el framebuffer de Pipe B sobrescribía el cursor por software cuando el ratón estaba quieto.
- **Cambio:**
  - Reserva 512 KiB (doble buffer `256×256` ARGB premultiplicado) en GGTT `0xff700000`.
  - Reparte DBUF Slice 1 de Tiger Lake (`1024..2047`): Primary Plane 1 B en `1024..2015` y Cursor B en `2016..2047`, limitando `CUR_WM0_B <= 32`.
  - Implementa `setCursorImage` y `setCursorState` sobre `CUR_CTL_B (0x71080)`, `CUR_BASE_B (0x71084)` y `CUR_POS_B (0x71088)` con `clflush` + `mfence` y re-armado en `lightModeLocked()`.
  - El Panel Fitter de Pipe B (`PS_CTRL_1_B`) escala automáticamente el cursor junto con la imagen al cambiar de resolución.
- **Cómo adaptarlo a otro equipo:** si tu salida HDMI física usa DDI C / Pipe C, ajusta los offsets de pipe (`+0x1000` por pipe: Pipe A `0x70xxx`, Pipe B `0x71xxx`, Pipe C `0x72xxx`) y el pin DDC del VBT (`fVbtPin`).

### 3. Mipmaps 3D y Texture Arrays (`03-nvmtl-vk-mipmaps-3d-array.patch`)
- **Archivo:** `plugin/nvmtl_vk.c` (`nvmtl_vk_cmd_image_gen_mipmaps`)
- **Problema:** la generación de mipmaps solo procesaba `layer 0` / `slice Z 0`, fallando en `MTLTextureType2DArray`, cubemaps y texturas 3D.
- **Cambio:** itera sobre todas las capas en arrays/cubemaps y sobre cada profundidad `dz` en texturas 3D con el `layerCount` correcto en las barreras Vulkan.
- **Compilación:**
  ```zsh
  cd XeGfx-intel-drivers
  git apply /ruta/al/repo/metal3/patches/03-nvmtl-vk-mipmaps-3d-array.patch
  RELEASE=1 XEGFX_DEPS=$HOME/src/deps XEGFX_OUT=/tmp/xegfx-build \
    XEGFX_PLUGIN_SDK=$HOME/src/deps/MacOSX26.1.sdk bash build/build_plugin.sh
  ```

### 4. Audio HDMI determinista (`metal3/src/XeGfxHdmiAudio/`)
- **Problema:** en `AppleHDA`, `AppleHDACodecGeneric::start()` invoca `AppleHDAFunctionGroupFactory::createAppleHDAFunctionGroup` antes de publicar `AppleHDACodec`. Si el parcheador hace matching sobre `AppleHDACodec`, suele llegar tarde y el códec HDMI queda como grupo genérico sin salida DP/HDMI.
- **Diseño de `XeGfxHdmiAudio v1.1.0`:**
  - `XeGfxHdmiAudioPreStart` hace matching en `IOHDACodecFunction` (`IOProbeScore = 10000`).
  - Deja pasar inmediatamente al códec analógico (`ALC257`) para que cargue `AppleHDA.kext`.
  - Para el códec HDMI (`0x80862812`), aplica los parches y hooks antes de soltar el nodo hacia `AppleHDACodecGeneric::start()`. Si el códec HDMI llegó antes de que `AppleHDA` cargara, lo retiene sin bloquear el hilo de matching y lo libera en cuanto `AppleHDA` aparece.
  - Incluye guarda `hasHdmiCodecObj()` en `wrapMessage` y `wrapValidEdid` para evitar un kernel panic por puntero nulo en `handleValidEDIDAction`.
- **Adaptación a otras generaciones Intel:** revisa tu Codec ID con `ioreg -r -c IOHDACodecDevice` (Tiger Lake: `0x80862812`, Alder Lake: `0x80862815`, Raptor Lake: `0x8086281c`), actualiza `kTglHdmiCodecId` en `XeGfxHdmiAudio.cpp` y compila con `bash metal3/src/XeGfxHdmiAudio/build.sh`.

### 5. Suspensión S3 con HDMI secundario (`04-xegfx-t14g2-complete-vs-upstream.patch`)
- Cuando `XeGfxIntelFramebuffer` y `XeGfxHdmiFramebuffer` comparten `IOFBController`, despertar de S3 sin entregar `kIOFBNotifyDidWake` al framebuffer secundario deja bloqueado a `WindowServer` en `CoreDisplay::displayDidWake`.
- El parche propaga el evento de energía desde `setAttribute(kIOPowerStateAttribute)` del framebuffer padre al secundario exactamente una vez (`fNeedWakeEvent`) y reprograma Pipe B, HPD (`0xc4030`, `0xc400c`, `0xc4038`) y `0x65f10` de forma diferida al despertar.

### 6. Suite de pruebas Metal 3 (`metal3/tests/metal3-suite/`)
Permite comprobar renderizado, cómputo, blits, mipmaps 3D, `CAMetalLayer`, `CVMetalTextureCache`, MSAA, compresión BC, SIMD32 y Object+Mesh Shaders:
```zsh
cd metal3/tests/metal3-suite
bash build.sh
./build/phase6-tests/metaltests
```
Para probar en otra GPU que no sea Intel Xe: `MTT_ALLOW_ANY_GPU=1 ./build/phase6-tests/metaltests`.

---

## Parte B — Edición Metal 2 / WhateverXe y Thunderbolt 4 (`metal2/`)

```text
metal2/
├── hdmi-audio-driver/    # Módulo -wex-tgl-hdmi-audio (trampolines + hooks PG3/S3/Pin 0x06)
├── hevc-encoder/         # Bundle AppleIntelICLGraphicsVADriver (XeHEVCEncoder + Gen12Vp9Decoder)
├── whateverxe-patches/   # Parches HBR3, GPU Hang Recovery, H.264 Pitch-Fix y -wex-vp9-vt
├── thunderbolt4/         # Parche OpenUSB4 v0.9.0 para Dual NHI + ICM v3 + S3
├── macos-app/            # Código de la app nativa de macOS (Metal 2)
└── windows-usb-creator/  # Código C# del creador de USB de Windows (Metal 2)
```

### Compilar `WhateverXe` con todos los parches
```zsh
git clone https://github.com/b00t0x/WhateverXe.git && cd WhateverXe
git apply /ruta/al/repo/metal2/whateverxe-patches/01-tgl-typec-hbr3.patch
git apply /ruta/al/repo/metal2/whateverxe-patches/02-tgl-gpurec-rcs-ccs-recovery.patch
cp /ruta/al/repo/metal2/hdmi-audio-driver/kern_tgl_hdmi_* WhateverXe/
git apply /ruta/al/repo/metal2/hdmi-audio-driver/kern_xe.cpp.patch
git apply /ruta/al/repo/metal2/hevc-encoder/03-wex-hevc-enc.patch
git apply /ruta/al/repo/metal2/whateverxe-patches/04-wex-vp9-vt-and-all.patch
python3 tools/build.py --release
```

Puntos clave de estos parches:
- **Audio HDMI (`kern_tgl_hdmi_audio.hpp`):** limpia `CGCTL (0x48)` bit 6, mantiene `AUD_FREQ_CNTRL (0x65900 = 0x8010)` en `enablePowerWellPG`, reprograma el Pin `0x06` (`0x18560020`, que el BIOS de Lenovo deja en `0x00000000`), protege `hwDisableAudioBuffer()` en hotplug y libera `PG3` durante S3 en `hwSaveState`/`hwRestoreState`.
- **VP9 HW sin romper Safari (`-wex-vp9-vt`):** intercepta `IORegistryEntry::copyProperty("IODVDBundleName")` solo cuando el proceso solicitante es `VTDecoderXPCService`, dejando `WebKit.GPU` intacto.
- **H.264 Pitch-Fix (`-wex-tglva-pitch-fix`):** corrige el doble `SurfacePitch` en `AppleIntelTGLGraphics.kext` para evitar videos borrosos y bitrate inflado.

### Compilar `OpenUSB4` con el parche de ThinkPad T14 Gen 2
```zsh
git clone https://github.com/yuanshuai2017/OpenUSB4.git && cd OpenUSB4
git apply /ruta/al/repo/metal2/thunderbolt4/01-thinkpad-t14g2-s3-icm-dualnhi.patch
make clean && make check
```
El parche corrige el orden `_PS0` antes de leer `NHI_REG_HOP_COUNT`, activa `discoverTRPBridges()` con LTR en modo ICM, publica eventos de conexión en *Información del Sistema*, libera `ForcePower` antes de `_PS3` en S3 y numera correctamente ambos controladores NHI (`TDM0` y `TDM1`). Se puede desactivar en arranque con el argumento `-openusb4_off`.

---

## Parte C — Recursos compartidos (`shared/`)

- **`shared/acpi-sources/`:** fuentes `.dsl` de los SSDTs específicos del equipo (`SSDT-ECRW`, `SSDT-GPRW`, `SSDT-PNLF`, `SSDT-WAK`, `SSDT-dGPU-Off`, etc.).
- **`shared/daemons/`:** código C y plists de `t14fan` (control térmico), `t14kbl` (retroiluminación de teclado) y LaunchAgent de Bloq Mayús sin retraso.
- **`shared/tools/`:** `ocvalidate` / `ocvalidate.exe` (OpenCore 1.0.8), `macserial.exe`, `gen_minimal_theme.m` (generador del tema `PureMinimal`) y `t14-audit.py`.
