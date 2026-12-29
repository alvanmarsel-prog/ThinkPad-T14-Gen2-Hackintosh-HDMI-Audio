# Documentación para Desarrolladores — Ingeniería Inversa y Código Abierto

Este documento reúne la investigación técnica, los hallazgos de ingeniería inversa, las causas raíz y el código abierto de este repositorio. Está pensado para que cualquier desarrollador pueda auditar cómo funciona cada parche o adaptarlo a otras laptops Intel (Tiger Lake, Alder Lake, Raptor Lake o Meteor Lake).

---

## 1. Metodología y herramientas de ingeniería inversa

Para diagnosticar cada fallo en hardware real (ThinkPad T14 Gen 2 Intel, Core i5-1145G7, Intel Iris Xe `8086:9A49`, Dual NHI `8086:9A1B` / `8086:9A1D`, macOS Sequoia 15.8.5) se usaron cuatro técnicas principales:

1. **Desensamblado y símbolos de kexts de Apple (`nm` + `otool`):**
   ```zsh
   # Inspección de símbolos y rutas de arranque en AppleHDA (extrayendo desde SystemKernelExtensions.kc o el binario del kext)
   nm -m /System/Library/Extensions/AppleHDA.kext/Contents/MacOS/AppleHDA \
     | grep -iE "HDMI|Widget_8086|EngineOutputDP|GroupFactory|NodeFactory|CodecGeneric"
   otool -tV /System/Library/Extensions/AppleHDA.kext/Contents/MacOS/AppleHDA \
     | grep -A 60 "handleValidEDIDAction"

   # Símbolos de gestión de energía y buffer de audio en el framebuffer de Apple
   nm -m /Library/Extensions/AppleIntelTGLGraphicsFramebuffer.kext/Contents/MacOS/AppleIntelTGLGraphicsFramebuffer \
     | grep -iE "enablePowerWellPG|disablePowerWellPG|hwSaveState|hwRestoreState|hwDisableAudioBuffer"
   ```
2. **Contraste de registros MMIO y secuencias PCI/ACPI con Linux:**
   - Se cruzaron los offsets MMIO de Gen12/Tiger Lake (DBUF, planos, cursores `CUR_*_B`, Panel Fitter `PS_CTRL_1_B`, HPD `0xc4030`/`0xc400c`/`0xc4038`, audio iDisp `0x65900`/`0x48414`/`0x65f10`) contra `drivers/gpu/drm/i915/` y la secuencia ICM/S3 de Thunderbolt 4 contra `drivers/thunderbolt/` (`nhi.c`, `icm.c`, `pci.c`).
3. **Volcado de IR del compilador Metal (`metalfe` → `libnvmtl_translate.dylib`):**
   ```zsh
   NVMTL_PROCESS_ENV=1 NVMTL_MESH_DUMP=/tmp/mesh-dump ./mi-app-o-test
   ```
   Permite capturar el LLVM IR exacto que produce Apple AIR antes y después de la bajada (`mesh_lower.rs`) a SPIR-V.
4. **Inspección de estado en vivo (`ioreg`, `system_profiler`, `pmset`):**
   ```zsh
   ioreg -r -c IOHDACodecDevice -l
   ioreg -r -c OpenUSB4 -d 1 -l | grep -E "Stage1_|Stage2_|Stage4_|Stage5_|Stage7_"
   ioreg -d1 -r -n Root | grep -E "TGLHdmi|TGLGpuRec|WEXVP9|WEXHEVC|WEXTGLVAPitch"
   pmset -g log | grep -iE "Sleep|Wake|Failure" | tail -n 30
   ```

---

## 2. Edición Metal 3 (`metal3/`)

La base es [`XeGfx-intel-drivers`](https://github.com/rodgod-rr/XeGfx-intel-drivers) (i915 + Mesa ANV + `NVMTLDriverXe` + `libnvmtl_translate.dylib`). Todo el código y los parches están organizados en [`metal3/`](../metal3):

```text
metal3/
├── patches/
│   ├── 01-mesh-lower-llvm19-attrs.patch          # Fix Object + Mesh Shaders en macOS Sequoia 15+
│   ├── 02-xegfxintelfb-hdmi-hw-cursor.patch      # Cursor por hardware independiente en Pipe B HDMI
│   ├── 03-nvmtl-vk-mipmaps-3d-array.patch        # Generación de mipmaps en 3D, Cubemaps y 2D Arrays
│   └── 04-xegfx-t14g2-complete-vs-upstream.patch # Diff completo contra upstream XeGfx v0.3.2-beta.1
├── src/XeGfxHdmiAudio/                           # Kext standalone de audio HDMI (C++ + Info.plist + build.sh)
├── tests/metal3-suite/                           # Suite Metal 3 en Objective-C/Metal para probar drivers
├── tools/                                        # Firma local AMFIAnchor y scripts de instalación
├── macos-app/                                    # Código de la app nativa Todo-en-Uno de macOS
└── windows-usb-creator/                          # Código C# WinForms del creador de USB de Windows
```

### 2.1. Object + Mesh Shaders en macOS Sequoia 15+ (`01-mesh-lower-llvm19-attrs.patch`)
- **Archivo:** `translator/translator/src/mesh_lower.rs`
- **Qué pasaba:** los pipelines de Object + Mesh Shaders compilaban sin error y `drawMeshThreadgroups:` se ejecutaba sin fallos, pero la pantalla o textura destino quedaba completamente vacía (solo el color de `clear`).
- **Qué descubrimos:** al volcar el IR con `NVMTL_MESH_DUMP`, el compilador AIR de Sequoia 15.8+ (`metalfe` basado en LLVM 19+) emitía atributos de parámetro entre el tipo y el identificador en llamadas `@air.set_*_mesh(...)`, por ejemplo:
  ```llvm
  ptr addrspace(1) noundef nonnull align 8 captures(none) %outMesh.coerce
  ```
  El traductor original solo hacía reemplazo literal para `ptr addrspace(1) %outMesh.coerce` y `ptr addrspace(1) nocapture %outMesh.coerce`. Como no coincidía, ninguna escritura se redirigía hacia `%m2v.mesh`: todo se escribía sobre la cabecera del buffer indirecto (`+0..164`) y el bloque real de cada threadgroup quedaba con `cnt = 0`.
- **Cómo se resolvió:** se implementó `rewrite_mesh_handle_arg()` (junto con `ty_val()` iterativo) para sustituir cualquier `{out_ty} <atributos LLVM arbitrarios> {mesh_value}` por `{out_ty} %m2v.mesh`, respetando paréntesis balanceados (`captures(none)`, `dereferenceable(N)`) y sin colisionar prefijos (`%0` vs `%01`). Incluye test unitario en Rust (`an_opaque_mesh_with_llvm19_call_attrs_writes_through_m2v_mesh`).
- **Portabilidad:** universal para cualquier GPU Intel Xe/Arc que use `libnvmtl_translate.dylib` en macOS Sequoia 15+.
- **Compilación:**
  ```zsh
  cd XeGfx-intel-drivers
  git apply /ruta/al/repo/metal3/patches/01-mesh-lower-llvm19-attrs.patch
  cargo test --manifest-path translator/translator/Cargo.toml mesh_lower
  XEGFX_OUT=/tmp/xegfx-build bash build/build_xlate.sh
  ```

### 2.2. Cursor por Hardware en Pipe B HDMI (`02-xegfxintelfb-hdmi-hw-cursor.patch`)
- **Archivos:** `kexts/XeGfxIntelFB/xefb_hdmi_fb.h` y `kexts/XeGfxIntelFB/xefb_hdmi_pipeb.h`
- **Qué pasaba:** en pantalla HDMI externa, el cursor aparecía mientras movías el mouse pero desaparecía al dejarlo quieto, sobre todo al reproducir video (por ejemplo YouTube a 30/60 FPS).
- **Qué descubrimos:** `XeGfxHdmiFramebuffer::getAttribute(kIOHardwareCursorAttribute)` devolvía `0` y `enableNative()` dejaba `CUR_CTL_B = 0`. Sin plano de cursor por hardware en Pipe B, el cursor caía a composición por software y cada frame de video sobrescribía el scanout de Pipe B borrando el puntero.
- **Cómo se resolvió:**
  - Se reservan 512 KiB en GGTT `0xff700000` (doble buffer `256×256` ARGB premultiplicado, entre el scanout Pipe B `0xfef00000..0xff6fffff` y el cursor Pipe A `0xfff60000`).
  - Se reparte **DBUF Slice 1** de Tiger Lake (`1024..2047`): Primary Plane 1 B usa `1024..2015` (`0x7df << 16 | 0x400`) y Cursor B usa `2016..2047` (`0x7ff << 16 | 0x7e0`), limitando `CUR_WM0_B <= 32`.
  - Se implementan `setCursorImage` y `setCursorState` escribiendo `CUR_POS_B (0x71088)`, `CUR_CTL_B (0x71080 = 0x4023)` y `CUR_BASE_B (0x71084)` con `clflush` + `mfence` y re-armado automático dentro de `lightModeLocked()` tras cambios de modo o S3.
  - Al estar activo el Panel Fitter de Pipe B (`PS_CTRL_1_B = 1u << 31`), el hardware escala automáticamente tanto el framebuffer como Cursor B al ajustar la resolución sin requerir transformación manual de coordenadas.
- **Cómo adaptarlo a otro equipo:** si tu HDMI físico está conectado en **DDI C / Pipe C**, suma `+0x1000` a los registros de pipe (`Pipe A = 0x70xxx`, `Pipe B = 0x71xxx`, `Pipe C = 0x72xxx`) y ajusta el pin DDC del VBT (`fVbtPin`).

### 2.3. Mipmaps 3D y Texture Arrays (`03-nvmtl-vk-mipmaps-3d-array.patch`)
- **Archivo:** `plugin/nvmtl_vk.c` (`nvmtl_vk_cmd_image_gen_mipmaps`)
- **Qué pasaba:** `generateMipmapsForTexture:` solo bliteaba `layer 0` / `slice Z 0`, dejando sin mipmaps el resto de capas en `MTLTextureType2DArray`, cubemaps y texturas 3D.
- **Cómo se resolvió:** detecta `is3d = (img->mtl_type == 7)`; en arrays y cubos recorre `l = 0..layers-1`, y en 3D recorre `dz = 0..nd-1` mapeando `[dz*md/nd, (dz+1)*md/nd) → [dz, dz+1)` con el `layerCount` correcto en cada barrera Vulkan.
- **Compilación:**
  ```zsh
  cd XeGfx-intel-drivers
  git apply /ruta/al/repo/metal3/patches/03-nvmtl-vk-mipmaps-3d-array.patch
  RELEASE=1 XEGFX_DEPS=$HOME/src/deps XEGFX_OUT=/tmp/xegfx-build \
    XEGFX_PLUGIN_SDK=$HOME/src/deps/MacOSX26.1.sdk bash build/build_plugin.sh
  ```

### 2.4. Audio HDMI determinista (`metal3/src/XeGfxHdmiAudio/`)
- **Qué pasaba:** el audio HDMI funcionaba de forma intermitente tras reiniciar o desaparecer después de suspender.
- **Qué descubrimos al desensamblar `AppleHDA`:** dentro de `SystemKernelExtensions.kc`, el único punto que invoca `AppleHDAFunctionGroupFactory::createAppleHDAFunctionGroup (+0x4be00)` es `AppleHDACodecGeneric::start(IOService*)` (`+0xb75a`), que se ejecuta **antes** de publicar `AppleHDACodec`. Cualquier kext que haga matching en `AppleHDACodec` entra tarde: `AppleHDACodecGeneric::start()` ya creó un grupo genérico sin salida DP/HDMI.
- **Cómo se resolvió (`XeGfxHdmiAudio v1.1.0`):**
  - `XeGfxHdmiAudioPreStart` hace matching un nivel arriba en **`IOHDACodecFunction`** (`IOHDACodecFunctionGroupType = 1`, `IOProbeScore = 10000`, por encima de `AppleHDACodecGeneric`).
  - Cuando entra Códec 0 (`ALC257`), devuelve `nullptr` de inmediato para dejar que XNU cargue `AppleHDA.kext`.
  - Cuando entra Códec 2 (`0x80862812`, Tiger Lake HDMI Display Audio): si `AppleHDA` ya está cargado, aplica los 5 parches y 7 hooks en línea y suelta el nodo; si Códec 2 llegó antes de que Códec 0 cargara `AppleHDA`, lo retiene sin bloquear el hilo de matching, espera a que aparezca `AppleHDA`, aplica parches/hooks y llama `terminate(kIOServiceSynchronous)` + `provider->registerService()`.
  - Además protege `wrapMessage` y `wrapValidEdid` con `hasHdmiCodecObj()` para evitar un kernel panic por lectura nula en `NULL + 0x158` dentro de `AppleHDAHDMI_DPDriver::handleValidEDIDAction`.
- **Adaptación a otras generaciones Intel:** busca tu Codec ID con `ioreg -r -c IOHDACodecDevice` (Tiger Lake: `0x80862812`; Alder Lake: `0x80862815`; Raptor Lake: `0x8086281c`), cambia `kTglHdmiCodecId` en `XeGfxHdmiAudio.cpp` y compila con:
  ```zsh
  bash metal3/src/XeGfxHdmiAudio/build.sh
  ```

### 2.5. Suspensión S3 con HDMI secundario (`04-xegfx-t14g2-complete-vs-upstream.patch`)
- **Qué pasaba:** al despertar de S3 con HDMI conectado, `WindowServer` quedaba congelado hasta el reinicio por watchdog.
- **Qué descubrimos:** el backtrace mostraba bloqueo en `CoreDisplay::displayDidWake → IOFramebuffer::extGetCurrentDisplayMode → sleepGate`. Como `XeGfxIntelFramebuffer` (eDP) y `XeGfxHdmiFramebuffer` (HDMI) comparten `IOFBController`, IOPM despertaba al padre pero podía omitir `checkPowerWork()` en el hijo, dejándolo con `pagingState = false`.
- **Cómo se resolvió:** en `XeGfxIntelFramebuffer::setAttribute(kIOPowerStateAttribute)`, al aplicar un estado `> 0`, invoca `fHdmiFb->onParentPowerApplied(state)` en el hilo de energía de `IOGraphics` entregando `kIOFBNotifyDidWake` exactamente una vez (`fNeedWakeEvent`). Luego reprograma Pipe B de forma diferida (`+120 ms`) junto con HPD (`SHOTPLUG_CTL_DDI 0xc4030`, `SDEIER 0xc400c`, `SHPD_FILTER_CNT 0xc4038`) y `tglPrepareHdaEarly()` (`0x65f10`).

### 2.6. Firma local AMFIAnchor y suite Metal 3 (`metal3/tools/`, `metal3/tests/metal3-suite/`)
- `metal3/tools/setup-amfi-anchor-signing.sh` y `make-anchor-kext.js` generan una CA local por máquina y su `XeGfxSetupAnchor.kext`, permitiendo cargar bundles y kexts firmados localmente sin desactivar AMFI (`amfi=0x80`).
- La suite en `metal3/tests/metal3-suite/` cubre render, cómputo, blits, mipmaps 3D/arrays, `CAMetalLayer`, `CVMetalTextureCache` NV12, sRGB/HDR10, MSAA, compresión BC, SIMD32 y Object+Mesh Shaders:
  ```zsh
  cd metal3/tests/metal3-suite
  bash build.sh
  ./build/phase6-tests/metaltests
  # En una GPU distinta a Intel Xe:
  MTT_ALLOW_ANY_GPU=1 ./build/phase6-tests/metaltests
  ```

---

## 3. Edición Clásica Metal 2 (`metal2/`)

```text
metal2/
├── hdmi-audio-driver/    # Módulo -wex-tgl-hdmi-audio (trampolines + hooks PG3/S3/Pin 0x06)
├── hevc-encoder/         # Bundle AppleIntelICLGraphicsVADriver (XeHEVCEncoder + Gen12Vp9Decoder)
├── whateverxe-patches/   # Parches HBR3, GPU Hang Recovery, H.264 Pitch-Fix y -wex-vp9-vt
├── thunderbolt4/         # Parche OpenUSB4 v0.9.0 para Dual NHI + ICM v3 + S3
├── macos-app/            # Código de la app nativa de macOS (Metal 2)
└── windows-usb-creator/  # Código C# del creador de USB de Windows (Metal 2)
```

### 3.1. Las 7 causas raíz resueltas en Audio HDMI + Hotplug + S3 (`metal2/hdmi-audio-driver/`)
El módulo `-wex-tgl-hdmi-audio` usa una sección propia de trampolines de 1024 bytes (sin tocar el pool de Lilu) y resuelve 7 problemas encontrados al inspeccionar `AppleHDA` y `AppleIntelTGLGraphicsFramebuffer`:

| # | Causa raíz descubierta | Solución en `kern_tgl_hdmi_audio.hpp` |
|---|---|---|
| 1 | **Clock gating HDEF (`8086:A0C8`):** `CGCTL (0x48)` bit 6 (`MISCBDCGE=1`) bloqueaba al códec `#2` (`0x80862812`). | Limpieza de `CGCTL &= ~0x40` y `TCSEL = 7`. |
| 2 | **Carrera de reloj en PG3:** `AUD_FREQ_CNTRL (0x65900)` volvía a `0x9010` (96 MHz) durante el sondeo de `AppleHDAController`. | Hook síncrono en `AppleIntelPowerWell::enablePowerWellPG` que restaura `0x65900 = 0x8010` (48 MHz) y `AUD_PIN_BUF_CTL (0x48414) |= 0x80000000`. |
| 3 | **Códec `0x80862812` y ruta DDI B ausentes en `AppleHDA`:** faltaba la ruta Convertidor `0x03 → Pin 0x06`. | Parches verificados por `memcmp` en `GroupFactory`, `NodeFactory`, verbo vendor `0x781` (NID `0x02`), ruta `0x03 → 0x06` y DMA `engine+0x341`. |
| 4 | **Pin `0x06` sin configurar por BIOS Lenovo:** `ConfigurationDefault` quedaba en `0x00000000`, abortando `AppleHDAEngine::init` (`0xe00002bc`). | Hook en `AppleHDAWidget_80862805::init` que reprograma Pin `0x06` a `0x18560020` (`Digital Other Out / HDMI`). |
| 5 | **Corte del bus iDisp en hotplug:** `hwDisableAudioBuffer()` limpiaba bit 31 de `0x48414`, rompiendo la reconexión (`0xe00002d6`). | Hook en `hwDisableAudioBuffer()` que mantiene `AUD_PIN_BUF_ENABLE = 1` en hotplug, pero cede el paso durante S3. |
| 6 | **Re-armado en hotplug sin congelar `WindowServer`:** el códec necesitaba despertarse al llegar el nuevo EDID. | Hook no bloqueante (`< 0.5 ms`) en `AppleHDAHDMI_DPDriver::handleValidEDIDAction` (`AFG 0x01 → D0`, `0x781=0x03`, Conv `0x03` + Pin `0x06` en `D0`, `OUT_EN` y unmute). |
| 7 | **Pantalla negra tras S3 de tapa (`GFX0 setPowerState`):** retener `PG3` bloqueaba `disableDisplayEngine()` y `enableDisplayEngine()`. | Hooks en `hwSaveState` (libera `PG3` al suspender) y `hwRestoreState` (permite despertar `GFX0` y re-arma el audio a +1.5 s). |

### 3.2. QuickSync VP9 8/10-bit HDR sin romper Safari, HEVC sin HuC y H.264 Pitch-Fix
- **VP9 8/10-bit HDR (`-wex-vp9-vt` + `Gen12Vp9Decoder`):** parchear en disco `AppleIntelTGLGraphicsVADriver.bundle` invalida su firma y deshabilita el video en Safari (`WebKit.GPU`). En su lugar, `WhateverXe` intercepta `IORegistryEntry::copyProperty("IODVDBundleName")` y redirige a `AppleIntelICLGraphicsVADriver` **solo cuando el proceso solicitante es `VTDecoderXPCService`**. En espacio de usuario, `Gen12Vp9Decoder` programa el motor Gen12 HCP sobre VCS0 vía `IOAccelerator` con pool DPB Tile-Y de 9 buffers y detiling OWord 16B hacia NV12 (`420v`) / P010 (`x420`).
- **HEVC 8/10-bit sin HuC (`-wex-hevc-enc` + `XeHEVCEncoder`):** usa el pipeline Gen12 VDEnc + HCP en el mismo bundle unificado sin requerir firmware HuC.
- **H.264 Pitch-Fix (`-wex-tglva-pitch-fix`):** corrige el bug de doble `SurfacePitch` en `AppleIntelTGLGraphics.kext` sanitizando el pitch antes de enviarlo a VDBOX.

### 3.3. Thunderbolt 4 Dual NHI + ICM v3 + S3 (`metal2/thunderbolt4/`)
Al inspeccionar `OpenUSB4 v0.9.0` sobre Tiger Lake Dual NHI (`TDM0 8086:9a1b` + `TRP1 8086:9a25`, `TDM1 8086:9a1d` + `TRP2 8086:9a27`) con firmware en modo ICM v3 (`slevel=5`, `proto=3`), se corrigieron 5 problemas en `01-thinkpad-t14g2-s3-icm-dualnhi.patch`:
1. Ejecutar `_PS0` y sacar el NHI de `D3hot` antes de leer `NHI_REG_HOP_COUNT` en `BAR0` (evita leer `0xffffffff` y corromper `fHopCount`).
2. Llamar `discoverTRPBridges()` desde `enumerateHostRouterICM()` para configurar LTR en `TRP1`/`TRP2`.
3. Publicar y limpiar dispositivos aprobados en `icmHandleEvent()` dentro de `SPThunderboltDataType`.
4. Liberar `ForcePower` después de `ICL_LC_GO2SX` y antes de `D3hot`/`_PS3` en S3, evitando que un timeout al despertar limpie `fIcmMode`.
5. Asignar numeración consistente a ambos receptáculos (`TDM0` → 1, `TDM1` → 2). Se puede desactivar en arranque con `-openusb4_off`.

### 3.4. Compilación de `WhateverXe` y `OpenUSB4`
```zsh
# 1. WhateverXe con Audio HDMI + S3 + GPU Recovery + HEVC + Pitch-Fix + VP9 AMFI-safe
git clone https://github.com/b00t0x/WhateverXe.git && cd WhateverXe
git apply /ruta/al/repo/metal2/whateverxe-patches/01-tgl-typec-hbr3.patch
git apply /ruta/al/repo/metal2/whateverxe-patches/02-tgl-gpurec-rcs-ccs-recovery.patch
cp /ruta/al/repo/metal2/hdmi-audio-driver/kern_tgl_hdmi_* WhateverXe/
git apply /ruta/al/repo/metal2/hdmi-audio-driver/kern_xe.cpp.patch
git apply /ruta/al/repo/metal2/hevc-encoder/03-wex-hevc-enc.patch
git apply /ruta/al/repo/metal2/whateverxe-patches/04-wex-vp9-vt-and-all.patch
python3 tools/build.py --release

# 2. OpenUSB4 con los 5 arreglos para Dual NHI + ICM + S3
git clone https://github.com/yuanshuai2017/OpenUSB4.git && cd OpenUSB4
git apply /ruta/al/repo/metal2/thunderbolt4/01-thinkpad-t14g2-s3-icm-dualnhi.patch
make clean && make check
```

---

## 4. Recursos compartidos y código de instaladores (`shared/`)

- **`shared/acpi-sources/`:** fuentes `.dsl` de los SSDTs (`SSDT-ECRW`, `SSDT-GPRW`, `SSDT-PNLF`, `SSDT-WAK`, `SSDT-dGPU-Off`, etc.).
- **`shared/daemons/`:** código C y LaunchDaemons/LaunchAgents de `t14fan` (curva térmica), `t14kbl` (retroiluminación de teclado) y Bloq Mayús sin retraso.
- **`shared/tools/`:** `ocvalidate` / `ocvalidate.exe` (OpenCore 1.0.8), `macserial.exe`, `gen_minimal_theme.m` (generador CoreGraphics del tema `PureMinimal`) y `t14-audit.py`.
- **Instaladores:**
  - macOS (Cocoa/JXA + shell + lanzador C): `metal3/macos-app/` y `metal2/macos-app/`.
  - Windows (C# WinForms `.NET 4.8` single-file con `payload.zip` embebido): `metal3/windows-usb-creator/` y `metal2/windows-usb-creator/`.
