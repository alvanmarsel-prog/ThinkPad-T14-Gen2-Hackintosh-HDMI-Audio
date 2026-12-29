# Guía para Desarrolladores — Intel Xe Metal 3 en macOS Sequoia 15.8.5 (Tiger Lake / Gen12+)

Esta guía documenta **cada parche, causa raíz, método de desensamblado, registro MMIO y comando de compilación** que usamos para llevar el stack **XeGfx (Linux i915 + Mesa ANV + `NVMTLDriverXe` + `libnvmtl_translate.dylib`)** a un estado de producción diaria en una laptop **Lenovo ThinkPad T14 Gen 2 Intel (`i5-1145G7`, Tiger Lake-LP GT2 `8086:9A49`, macOS Sequoia 15.8.5 / Darwin 24.6.0)**:

- **Metal 3 endurecido:** **98 / 98 PASS (`0 FAIL`, `4 SKIP`)** en [tests/metal3-suite/](tests/metal3-suite/), incluyendo **Object + Mesh Shaders**, `CAMetalLayer`, `CVMetalTextureCache` NV12, sRGB/HDR10, 4× MSAA subpíxel + `texture2d_ms`, BC1/BC3/BC5/BC7 interpolado, SIMD32, derivados/discard/depth, layered RT, multihilo y 384 MB de churn VRAM.
- **Segunda pantalla HDMI nativa (`DDI B / Pipe B`)** con **cursor por hardware independiente (`CUR_CTL_B`)** y panel fitter hardware (`1920x1080 → 1280x720@60`).
- **Audio HDMI estéreo 48 kHz 100 % determinista** en reinicio en caliente y tras S3 (`XeGfxHdmiAudio.kext v1.1.0`).
- **Suspensión/Despertar S3 real** con `Master Mirror` + `Hardware Mirror` + Audio HDMI + Metal 3 (`0` crashes de `WindowServer`).

> Todos los parches en `.dev/metal3-dev/` están diseñados para que puedas tomarlos y adaptarlos a **cualquier otra laptop Tiger Lake, Alder Lake, Raptor Lake o Meteor Lake** basada en `XeGfx-intel-drivers`.

---

## 1. Mapa de archivos en `.dev/metal3-dev/`

```text
.dev/metal3-dev/
├── DEVELOPERS-METAL3.md                         # Esta guía técnica
├── patches/
│   ├── 01-mesh-lower-llvm19-attrs.patch         # Fix Rust en mesh_lower.rs (Sequoia metalfe-32023.622 Object+Mesh Shaders)
│   ├── 02-xegfxintelfb-hdmi-hw-cursor.patch     # Cursor por hardware Pipe B (CUR_CTL_B/CUR_POS_B/CUR_BASE_B, DBUF 2016..2047)
│   ├── 03-nvmtl-vk-mipmaps-3d-array.patch       # Fix generación de mipmaps para 2D arrays, cubemaps y texturas 3D
│   └── 04-xegfx-t14g2-complete-vs-upstream.patch# Diff completo vs upstream XeGfx v0.3.2-beta.1 (2adf648)
├── src/
│   └── XeGfxHdmiAudio/
│       ├── XeGfxHdmiAudio.cpp                   # Kext standalone v1.1.0 (barrera IOHDACodecFunction + 5 parches + 7 hooks)
│       ├── Info.plist                           # Personalidades IOHDACodecFunction (score 10000) + driver principal
│       └── build.sh                             # Compilación con Kernel.framework SDK
├── tests/
│   └── metal3-suite/                            # Suite endurecida de 102 tests Metal 3 (90 endurecidos + 12 real-world)
└── tools/
    ├── setup-amfi-anchor-signing.sh             # Generador de CA local AMFIAnchor (sin amfi=0x80)
    ├── make-anchor-kext.js                      # Generador de XeGfxSetupAnchor.kext por máquina
    ├── install-xlate.sh                         # Instalador seguro con firma AMFIAnchor para libnvmtl_translate.dylib
    ├── install-nvmtldriver.sh                   # Instalador seguro con firma AMFIAnchor para NVMTLDriverXe.bundle
    └── update-efi-hdmiaudio.sh                  # Instalador con ocvalidate + rollback para XeGfxHdmiAudio.kext
```

---

## 2. Los 5 Parches Clave y Cómo Adaptarlos a Tu Equipo

### Parche 1 — Fix de Object + Mesh Shaders en macOS Sequoia 15.8.5 (`01-mesh-lower-llvm19-attrs.patch`)
- **Archivo objetivo:** `translator/translator/src/mesh_lower.rs` (dentro de `XeGfx-intel-drivers`).
- **Síntoma original:** `newRenderPipelineStateWithMeshDescriptor:` y `drawMeshThreadgroups:` completaban sin error, pero el render target quedaba intacto en su color `clear` (0 píxeles dibujados).
- **Causa raíz probada (`NVMTL_PROCESS_ENV=1 NVMTL_MESH_DUMP=/tmp/mesh-dump`):**
  - El compilador AIR de macOS Sequoia 15.8.5 (`Apple metal version 32023.622`, LLVM 19+) emite atributos de parámetro intermedios (`noundef`, `nonnull`, `captures(none)`, `align N`, `dereferenceable(N)`) en las llamadas `@air.set_*_mesh(...)`.
  - `mesh_lower.rs` solo sustituía textualmente `ptr addrspace(1) %outMesh.coerce` y `ptr addrspace(1) nocapture %outMesh.coerce`, por lo que **ningún store se redirigía a `%m2v.mesh`**: todos escribían sobre `%outMesh.coerce + 0..164`, sobrescribiendo la cabecera del scratch buffer indirecto y dejando `cnt = 0` en el bloque real de cada threadgroup.
- **Solución (`rewrite_mesh_handle_arg` + `ty_val` iterativo):**
  - Reemplaza cualquier operando `{out_ty} <atributos LLVM arbitrarios> {mesh_value}` a `{out_ty} %m2v.mesh` respetando paréntesis balanceados (`captures(none)`), sin tocar otros punteros ni prefijos (`%0` vs `%01`).
  - Incluye unit test de regresión (`an_opaque_mesh_with_llvm19_call_attrs_writes_through_m2v_mesh`, **26/26 PASS**).
- **Aplicabilidad:** **100 % universal** para cualquier GPU/laptop que use `libnvmtl_translate.dylib` en macOS Sequoia 15+ (Tiger Lake, Alder Lake, Raptor Lake, Meteor Lake, Arc).
- **Cómo compilar:**
  ```zsh
  cd XeGfx-intel-drivers
  git apply /ruta/a/01-mesh-lower-llvm19-attrs.patch
  cargo test --manifest-path translator/translator/Cargo.toml mesh_lower
  XEGFX_OUT=/tmp/xegfx-build bash build/build_xlate.sh
  ```

---

### Parche 2 — Cursor por Hardware en Pipe B HDMI (`02-xegfxintelfb-hdmi-hw-cursor.patch`)
- **Archivos objetivo:** `kexts/XeGfxIntelFB/xefb_hdmi_fb.h` y `xefb_hdmi_pipeb.h`.
- **Síntoma original:** en HDMI externo (tanto en espejo como extendido), el cursor solo aparecía mientras movías el mouse y desaparecía al quedarse quieto — especialmente al reproducir video (YouTube 30/60 FPS sobreescribía el framebuffer de Pipe B borrando el cursor por software).
- **Causa raíz:** `XeGfxHdmiFramebuffer::getAttribute(kIOHardwareCursorAttribute)` devolvía `0` y `enableNative()` mantenía `CUR_CTL_B = 0`.
- **Solución:**
  - Reserva 512 KiB (doble buffer `256×256` ARGB premultiplicado) en GGTT `0xff700000` (justo encima del scanout Pipe B `0xfef00000..0xff6fffff` y por debajo del cursor Pipe A `0xfff60000`, dentro del rango reservado de i915).
  - Divide DBUF Slice 1 de Tiger Lake (`1024..2047`): Primary Plane 1 B usa `1024..2015` (`0x7df << 16 | 0x400`) y Cursor B usa `2016..2047` (`0x7ff << 16 | 0x7e0`), con clamp seguro de watermark `CUR_WM0_B <= 32`.
  - Implementa `setCursorImage` y `setCursorState` escribiendo `CUR_POS_B (0x71088)`, `CUR_CTL_B (0x71080 = 0x4023)` y `CUR_BASE_B (0x71084)` con flush explícito (`clflush` + `mfence`) y re-armado automático en `lightModeLocked()` tras cambio de modo o despertar S3.
  - Porque `PS_CTRL_1_B = 1u << 31` actúa como **Pipe Scaler (Panel Fitter)**, escala automáticamente todo Pipe B incluyendo Cursor B (`1920x1080 → 1280x720`) sin requerir reescalado manual de coordenadas.
- **Cómo adaptarlo a otra laptop:**
  - Si tu HDMI físico está en **DDI C** o **Pipe C**, ajusta los offsets de pipe (`+0x1000` por pipe: Pipe A `0x70xxx`, Pipe B `0x71xxx`, Pipe C `0x72xxx`) y el pin DDC del VBT (`fVbtPin`).

---

### Parche 3 — Mipmaps 3D y Texture Arrays en `NVMTLDriverXe` (`03-nvmtl-vk-mipmaps-3d-array.patch`)
- **Archivo objetivo:** `plugin/nvmtl_vk.c` (`nvmtl_vk_cmd_image_gen_mipmaps`).
- **Causa raíz:** la generación de mipmaps solo bliteaba `layer 0` / `slice Z 0`, rompiendo `MTLTextureType2DArray`, `Cube`, `CubeArray` y `3D` (`blit_mipmap_generation_array_3d` fallaba).
- **Solución:** detecta `is3d = (img->mtl_type == 7)`; en arrays/cubos itera `l = 0..layers-1` y en 3D itera `dz = 0..nd-1` mapeando `srcZ = [dz*md/nd, (dz+1)*md/nd) → dstZ = [dz, dz+1)` con `layerCount` correcto en cada barrera Vulkan.
- **Cómo compilar:**
  ```zsh
  cd XeGfx-intel-drivers
  RELEASE=1 XEGFX_DEPS=$HOME/src/deps XEGFX_OUT=/tmp/xegfx-build \
    XEGFX_PLUGIN_SDK=$HOME/src/deps/MacOSX26.1.sdk bash build/build_plugin.sh
  ```

---

### Parche 4 — Audio HDMI 48 kHz 100 % Determinista (`src/XeGfxHdmiAudio/` v1.1.0)
- **Problema original (condición de carrera en arranque en caliente y S3):**
  - Al desensamblar `com.apple.driver.AppleHDA` dentro de `SystemKernelExtensions.kc`, comprobamos que el **único** llamador directo de `AppleHDAFunctionGroupFactory::createAppleHDAFunctionGroup (+0x4be00)` es **`AppleHDACodecGeneric::start(IOService*)` (`+0xb75a = start+0x4fc`)** — que corre **antes** de que `AppleHDACodecGeneric` publique `AppleHDACodec`.
  - Si el parcheador de `AppleHDA` hace matching en `AppleHDACodec`, llega tarde y `AppleHDACodecGeneric::start()` crea un `AppleHDAFunctionGroup` genérico (3 widgets genéricos, 0 salida DP/HDMI).
- **Solución determinista en `XeGfxHdmiAudio v1.1.0`:**
  - `XeGfxHdmiAudioPreStart` hace matching un nivel arriba en **`IOProviderClass = IOHDACodecFunction`** (`IOHDACodecFunctionGroupType = 1`, `IOProbeScore = 10000`, estrictamente mayor que `AppleHDACodecGeneric`).
  - Si el nodo es Códec 0 (`ALC257`), declina al instante (`nullptr`) para que XNU cargue `AppleHDA.kext`.
  - Si el nodo es Códec 2 (`0x80862812`, Tiger Lake HDMI Display Audio):
    - Si `AppleHDA` ya está cargado: aplica los 5 parches + 7 hooks en línea y declina → `AppleHDACodecGeneric::start()` crea de inmediato `AppleHDAFunctionGroup_80862807` + 13 `AppleHDAWidget_80862805` + `AppleHDAEngineOutputDP`.
    - Si Códec 2 llegó antes que Códec 0 cargara `AppleHDA`: lo **retiene sin bloquear el hilo de matching**, espera a que `AppleHDA` aparezca (polling 5 ms), aplica parches/hooks y llama `terminate(kIOServiceSynchronous)` + `provider->registerService()`.
  - Además protege `wrapMessage`/`wrapValidEdid` con `hasHdmiCodecObj()` contra el kernel panic `NULL+0x158` en `AppleHDAHDMI_DPDriver::handleValidEDIDAction`.
- **Cómo adaptarlo a otro equipo Intel (Alder Lake / Raptor Lake):**
  - Verifica el Codec ID de tu Display Audio en `ioreg -r -c IOHDACodecDevice` (Tiger Lake: `0x80862812`; Alder Lake: `0x80862815`; Raptor Lake: `0x8086281c`) y actualiza `kTglHdmiCodecId` en `XeGfxHdmiAudio.cpp`.

---

### Parche 5 — Suspensión S3 con HDMI Master Mirror (`04-xegfx-t14g2-complete-vs-upstream.patch`)
- **Causa raíz del deadlock de `WindowServer` tras despertar de S3 (`CoreDisplay::displayDidWake → IOFramebuffer::extGetCurrentDisplayMode → sleepGate`):**
  - El segundo `IOFramebuffer` (`XeGfxHdmiFramebuffer`) comparte el `IOFBController` del framebuffer principal. Al despertar de S3, IOPM puede no invocar `checkPowerWork()` en el hijo, dejando `pagingState=false` y bloqueando a `WindowServer` hasta el watchdog.
- **Solución:**
  - En `XeGfxIntelFramebuffer::setAttribute(kIOPowerStateAttribute)`: cuando el padre aplica estado `> 0`, llama `fHdmiFb->onParentPowerApplied(state)` en el hilo de energía de `IOGraphics`, entregando `kIOFBNotifyDidWake` exactamente una vez (protegido por bandera atómica `fNeedWakeEvent`).
  - La restauración física de Pipe B (`lightModeLocked`) corre diferida (`restoreFire` a +120 ms) con re-habilitación de HPD (`SHOTPLUG_CTL_DDI 0xc4030`, `SDEIER 0xc400c`, `SHPD_FILTER_CNT 0xc4038`) y `tglPrepareHdaEarly()` (limpieza de `0x65f10`).

---

## 3. Cómo Correr Nuestra Suite Endurecida de 102 Tests Metal 3

```zsh
cd .dev/metal3-dev/tests/metal3-suite
bash build.sh
./build/phase6-tests/metaltests
```

- **Resultado esperado en Intel Xe (`8086:9A49`):** `TOTAL 102  PASS 98  FAIL 0  SKIP 4` (~35 s).
- Para ejecutar un solo test: `./build/phase6-tests/metaltests rw_mesh_object_shaders`.
- Para correr en otra GPU (no Intel Xe): `MTT_ALLOW_ANY_GPU=1 ./build/phase6-tests/metaltests`.
- Para habilitar sparse textures (opcional): `NVMTL_PROCESS_ENV=1 NVMTL_SPARSE_TEXTURES=1 ./build/phase6-tests/metaltests metal3_sparse_texture_mapping`.

---

## 4. Créditos y Licencias

- **Base Metal 3 (`XeGfx-intel-drivers`):** proyecto [`XeGfx`](https://github.com/rodgod-rr/XeGfx-intel-drivers) / `watchthelight` / `NullMoth` (`metal2vulkan` LGPL-3.0-or-later, Mesa ANV MIT, FreeBSD DRM/i915).
- **Bootloader & Kexts base:** Acidanthera (`OpenCore 1.0.8`, `Lilu`, `VirtualSMC`, `AppleALC`, `BlueToolFixup`, `RestrictEvents`), `AMFIAnchor` (`b00t0x`), `OpenUSB4` (`yuanshuai2017`), `ForbiddenItlwm` / `BTLEAdvFixup` (`retropineaple`), `IntelBluetoothFirmware` (`OpenIntelWireless`), `PC711Probe`, `IntelSSTDMIC`, `YogaSMC`.
- **Ingeniería de integración, parches Tiger Lake HDMI/S3/Cursor Pipe B, `XeGfxHdmiAudio v1.1.0`, fix `mesh_lower.rs` LLVM 19+ y suite endurecida de 102 tests:** proyecto ThinkPad T14 Gen 2 Hackintosh (`alvanmarsel-prog`).
