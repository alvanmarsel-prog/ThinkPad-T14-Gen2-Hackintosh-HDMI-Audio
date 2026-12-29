# Upstream Technical Contributions & Tiger Lake (`8086:9A49`) Findings

> **Upstream Credit:** Built directly on **[`rodgod-rr/XeGfx-intel-drivers`](https://github.com/rodgod-rr/XeGfx-intel-drivers)** (`main` @ `7007e77`, `v0.3.2-beta.2+`), [`watchthelight-labs/WTLIntelGfx`](https://github.com/watchthelight-labs/WTLIntelGfx), NullMoth Systems, Mesa ANV, and [`yuanshuai2017/OpenUSB4`](https://github.com/yuanshuai2017/OpenUSB4) (`v0.12.0`).  
> This document summarizes every standalone fix, hardware finding, and test suite verified on a **Lenovo ThinkPad T14 Gen 2 Intel (`20W1`, i5-1145G7, Intel Iris Xe `8086:9A49`, macOS Sequoia `15.8.5 / 24H350`)** so upstream maintainers can cherry-pick or review any piece independently.

---

## Modular Patch Index (against `rodgod-rr/XeGfx-intel-drivers@7007e77`)

| Patch | Scope | Highlights |
|---|---|---|
| [`04-xegfx-t14g2-complete-vs-7007e77.patch`](../metal3/patches/04-xegfx-t14g2-complete-vs-7007e77.patch) | Full fork diff | Clean combined diff of all components vs `7007e77` |
| [`05-hdmi20-pipeb-ddc-dmc212-tc-dekel.patch`](../metal3/patches/05-hdmi20-pipeb-ddc-dmc212-tc-dekel.patch) | `XeGfxIntelFB` + `XeGfxAGDC` | GGTT `0xFEF00000` S3 fix, HDMI 2.0 Pipe B 2nd FB + HW cursor + ELD audio, GMBUS state-machine fix, DDC/CI, Tiger Lake DMC 2.12 (`4460 words`), USB-C Dekel PHY + DP 1.2/1.4 headers |
| [`06-vt-session1-ffmpeg-no-dyld-issue35.patch`](../metal3/patches/06-vt-session1-ffmpeg-no-dyld-issue35.patch) | `XeGfxAccel` + `video/` | Native VideoToolbox & `ffmpeg` Session-1 HW encode/decode without `DYLD_INSERT_LIBRARIES` (upstream `#35`), dynamic resize fix for AV1/VP9 |
| [`07-metal3-frontier-shared-event-icb-llvm19.patch`](../metal3/patches/07-metal3-frontier-shared-event-icb-llvm19.patch) | `plugin/` + `translator/` | Cross-process `NVMTLSharedEventHandle`, Stage-Boundary Counter Sampling, Sparse Textures on by default, Tier 2 Bindless 256 textures, GPU ICB BDA `ptrtoint`, LLVM 19+ `mesh_lower.rs`, ANV SBE>16 anti-crash guard |
| [`08-openusb4-v0120-t14g2-v2-icm-hotplug-s3.patch`](../metal3/patches/08-openusb4-v0120-t14g2-v2-icm-hotplug-s3.patch) | `OpenUSB4 v0.12.0` | Dual-NHI (`9A1B` + `9A1D`) TRP LTR `0x0400` in ICM mode + multi-cycle S3 ICM/DMA ring watchdog |

---

## 1. Critical S3 Root Cause & Fix: Top-of-GGTT Collision with `uc_fw_ggtt_offset()` (`BootROM = 0x50`)

- **Symptom:** On Tiger Lake S3 resume with `XeGfx v0.3.2-beta.2`, GuC failed RSA verification (`GT0: GUC: BootROM = 0x50 (firmware signature verification failed)`) and `xegfx` stayed wedged when `XeGfxIntelFB`'s secondary HDMI framebuffer mapped its scanout at `0xFEE00000`.
- **Root Cause:** Linux `i915` reserves **`0xFEE00000..0xFEEFFFFF` (`1 MiB`)** as `uc_fw_ggtt_offset()` for GuC (`tgl_guc_70.1.1.bin`) and HuC (`tgl_huc_7.9.3.bin`) DMA loading. Writing secondary scanout PTEs into `0xFEE00000` clobbers the firmware GGTT window on wake.
- **Fix (`xefb_hdmi_fb.h`):**
  ```text
  0xFEE00000 .. 0xFEEFFFFF  ( 1 MiB) : i915 uc_fw_ggtt_offset() — NEVER TOUCH
  0xFEF00000 .. 0xFFDFFFFF  (15 MiB) : XeGfxHdmiFramebuffer scanout (kGgttBase)
  0xFFE00000 .. 0xFFE7FFFF  (512 KiB): Pipe B HW cursor (kCurGgttBase)
  0xFFF60000 .. 0xFFFDFFFF  (512 KiB): Pipe A HW cursor (XIFB_CUR_GGTT)
  ```
  Protected by compile-time `static_assert` invariants.
- **Live Post-S3 Proof ([`docs/logs/phase14-beta2-s3-certified.txt`](logs/phase14-beta2-s3-certified.txt)):**
  - `debug.xegfx_pm_info`: `up | downs 1 ups 1 refused 0 lost 0 wedged 0 last 0 | down 12 ms up 4 ms`
  - `XeGfxIntelFB`: `DMC 2.12 loaded (4460 words)`, `DC9 err 0`, panel on in `258 ms`
  - Post-S3 Metal 3 PASS (`0.2 s`), VT HW H.264/HEVC encode `16/16 HW`, OpenUSB4 `10/10 PASS`, `0` crashes.

---

## 2. Upstream `#35` — Pure VideoToolbox & Stock `ffmpeg` HW Encode/Decode Without `DYLD_INSERT_LIBRARIES`

- **Problem:** Non-Metal CLI clients (e.g. stock `ffmpeg`) never trigger `MTLCopyAllDevicesWithObserver`, so `NVMTLDriverXe` never runs `NMXVT_Register` on first session creation — causing `-12908` / `-12906` or silent software fallback.
- **Mechanism (zero codesign hacks, `AMFIAnchor` intact):**
  1. `kexts/XeGfxAccel/accel/nvrm-accel.cpp`: sysctl `debug.xeaccel_vt_hints` (default `23 = 1|2|4|16`, overridable via `-xegfxnovthints` / `xegfxvthints=<mask>`) publishes the IORegistry keys for Apple's stock `x86_64` video plugins (`AppleVideoDecoder.bundle`, `AppleGVAHEVCEncoder.bundle`, `IOGVACodec`), making VideoToolbox natively load `NVMTLDriverXe` → `NMXVT_Register` on session #1.
  2. `video/vt/xevt.c` + `video/vt/xevtenc.c`: Session-1 retry slots (`.s1`: `VTRating=300` for H.264 decode between `avd.avc=400` and `AppleH264SW=200`; `VTRating=-50` for encoders below `AppleGVAHEVCEncoder=0`), cleanly compatible with upstream `-xegfxairplay` and `xelowlat.c`.
  3. `video/src/xeav1dec.c` + `video/src/xevp9dec.c`: dynamic resolution change (`vk_close` + `max(w, maxExt)`) for adaptive streams.
  4. Zero-copy `IOSurface` fast-path (`/Library/GPUBundles/nvmtl-xe/video-direct`): **2.54× faster** 4K H.264 decode (`95.69 ms` vs `243.47 ms/img`).
- **Live Proof ([`docs/logs/phase14-upstream-cert.txt`](logs/phase14-upstream-cert.txt)):**
  - **`95/95 PASS, 0 FAIL, 0 SKIP`** (Vulkan Video `56/56` + VideoToolbox registered `30/30` + Pure VT no-Metal `9/9`, every encode checked across all 30 frames with mean PSNR ≥ 40 dB and worst frame ≥ 30 dB).
  - Low-latency HEVC HW encode (`xelowlat.c`): `61.4 dB` (`30/30`, `0 wrong`).

---

## 3. Upstream `#42` — HDMI 2.0 Pipe B Second Framebuffer, HW Cursor, 48 kHz Audio (`ELD`) & GMBUS Fix

- **What was added in `XeGfxIntelFB`:**
  - Secondary `IOFramebuffer` (`XeGfxHdmiFramebuffer`, 15 MiB scanout up to `2560×1440×32` native or scaled 4K) with independent Pipe B HW cursor (eliminates cursor erasure during video playback).
  - Dynamic EDID parser (honoring `maxTmdsKhz`), fractional DPLL (verified across 575,001 frequencies 25–600 MHz; 594 MHz 4K60 passes with `<0.07 ppm` error), SCDC scrambling control (`>340 MHz`, clean abort `errStep=12` if SCDC fails), and `ELD` packet programming for 48 kHz HDMI audio (`XeGfxHdmiAudio`).
  - **GMBUS state-machine fix (`xefb_hdmi_edid.h`):** issuing `STOP` inside the data cycle left `GMBUS1` `SW_RDY` wedged after a `NAK` on sinks without DDC/CI (`0x37`), breaking subsequent EDID reads (`Busy(2)`). Splitting into `VALID|WAIT` → poll `HW_WAIT_PHASE` → separate `VALID|STOP` + idle/release completely fixes bus recovery after `NAK`.
  - Read-only `debug.xefb_hdmi_info` and `debug.xefb_hdmi_ddc` sysctls.

---

## 4. Metal 3 Frontier (`108/108 PASS` in `25.2 s`, `0 SKIP`)

After merging upstream `v0.3.2-beta.2+` (which cut total suite wall-time in half from `50.1 s` to **`25.2 s`**), our patches close the remaining Metal 3 frontier gaps:

1. **Cross-process `MTLSharedEventHandle` (`plugin/NVMTLEventSync.m`, `NVMTLObjects.m`):** `NVMTLSharedEventHandle <NSSecureCoding>` backed by a global atomic `IOSurface` supporting both `NSKeyedArchiver` (`IOSurfaceLookup`) and `NSXPCCoder` (`IOSurfaceCreateXPCObject`), verified between two separate OS processes (`posix_spawn`) with GPU `encodeWaitForEvent:` + `notifyListener:`.
2. **Stage-Boundary Counter Sampling (`plugin/nvmtl_vk.c`, `NVMTLObjects.m`):** `nvmtl_vk_cmd_ts_write_stage` (`TOP_OF_PIPE`, `VERTEX`, `FRAGMENT`, `BOTTOM_OF_PIPE`) for compute, render, and blit pass attachments, advertising `MTLCounterSamplingPointAtStageBoundary`.
3. **Sparse Textures enabled by default** when Vulkan reports `sparseBinding` + `sparseResidencyImage2D` (opt-out `NVMTL_SPARSE_TEXTURES=0`), with full page + mip-tail cleanup in `-dealloc`.
4. **Tier 2 Bindless 256 Textures (`plugin/NVMTLLibraryLoad.m`, `translator/src/passes/stage_input/mod.rs`):** expands `array<texture2d, N>` counts after `air.location_index` in AIR argument-buffer metadata and routes fixed-size texture arrays to the Tier 2 bindless heap (verified `compute bad=0/256, fragment bad=0/256`).
5. **GPU-Encoded ICB BDA Fix (`translator/src/native/icb_encode.rs`, `core_inst.rs`, `plugin/NVMTLObjects.m`):** fixes LLVM 19+ attribute parsing in `type_of()` and resolves 64-bit BDA addresses in `emit_ptrtoint_resolved()` so GPU `set_render_pipeline_state`/`set_compute_pipeline_state` writes real `gpuResourceID`s into `OFF_PSO`.
6. **LLVM 19+ Object/Mesh Shaders (`translator/src/passes/mesh_lower.rs`):** fixes Sequoia `metalfe` attribute handling so Object + Mesh shaders pass natively.
7. **Mesa ANV SBE>16 Anti-`SIGSEGV` Guard (`plugin/nvmtl_vk.c`):** prevents `brw_instruction_scheduler::calculate_deps` crash (`urb_setup[VARYING_SLOT_PNTC] == -1`) when `locs + [[point_coord]] + [[primitive_id]] > 16` by returning a clean `NSError` instead of crashing `WebKit.GPU`/Chromium (opt-out `NVMTL_ALLOW_ANV_SBE17=1`).
8. **Metal 4 Ready:** `NVMTLMetal4.m` compiled against `MacOSX26.1.sdk` inside `NVMTLDriverXe.bundle` (exposes Metal 3 on Sequoia 15.8.5, activates Metal 4 automatically on macOS 26 Tahoe).

---

## 5. Tiger Lake DMC 2.12 Firmware & Display 12 Power (`-42%` Battery RAPL)

- Embedded `tgl_dmc_ver2_12.bin` (`4460 words`) as `kexts/XeGfxIntelFB/dmc/xifb_dmc_tgl.h`, auto-loaded on `0x9a00` unless `-xefbnodmc`.
- Added `pg2Own` ordering in `xefb_hdmi_pipeb.h` so `PG2` is acquired before `PG3` and released in reverse order for Pipe B HDMI.
- Live Intel RAPL `powermetrics` A/B on battery (`debug.xefb_power=0x3804f` = `WM|MEMUP|DCPR|DMC|QGV|PANEL|REFCLK|DC9` + `pmset -b lowpowermode 1`, HDMI unplugged):
  - Baseline (`0x38008`, `lowpowermode=0`, HDMI on): **`14.88–20.04 W`** (mean **`17.6 W`**)
  - Optimized (`0x3804f`, `lowpowermode=1`, eDP only): **`9.09–11.37 W`** (mean **`10.15 W`**, **`-42%` / `-7.5 W`** even under active IDE workload).
  - Verified 8/8 watermarks active, `clkreq=00000000`, `dcpr=0f000056`, QGV `global 00000410` (`0` retries), `dmc load 0`.

---

## 6. USB-C / DP Alt-Mode (Dekel PHY) & `OpenUSB4 v0.12.0-t14g2-v2`

- **Live Hardware Probe ([`docs/logs/phase13-tc-live-probe.txt`](logs/phase13-tc-live-probe.txt)):**
  - `debug.xefb_tc_info` (100% read-only) probed a physical USB-C Digital AV Adapter on **`TC3 (FIA2[0])`**: `pin=D(2L)(4)`, `DP 1.2 HBR2 5.4 Gbps`, `2 lanes`, `TPS3`, `256 B EDID` (`MS-HDMI-RX`), `0` AUX errors, `0` conflicts with `OpenUSB4`.
- **Linux v6.12 Bit-Exact Headers (`XeGfxIntelFB`):**
  - `xefb_tc_probe.h`: strict 128-byte-per-transaction I2C-over-AUX EDID + native/I2C NACK/DEFER handling.
  - `xefb_tc_dkl.h`: banked `HIP_INDEX_REG0/1`, 8.1 GHz DCO DP PLL (`162/270/540/810 MHz`), `MG_PLL_ENABLE`, `DDI_CLK_SEL_MG`, `ICL_DPCLKA_CFGCR0` (`TC4=bit 21`), `DKL_DP_MODE`, FIA `DFLEXDPCSSS`/`DFLEXDPMLE1`, TGL HBR/HBR2 TX swing tables.
  - `xefb_tc_dp.h`: 32-bit DPCD addressing, DP 1.2/1.4 CR+EQ Link Training (`TPS1 0x21` → `TPS3/TPS2` → `0x00`), rate fallback, DP M/N (`TU=64`).
  - `xefb_tc_pipec.h`: dormant by default (`debug.xefb_tc_test=0`); documents & enforces the critical Tiger Lake Dekel sequencing rule where **`PWR_WELL_CTL_DDI2` (`DDI_IO`) must be enabled AFTER `MGPLL` lock + `DDI_CLK_SEL_MG`** (enabling `DDI_IO` first times out on silicon).
- **`OpenUSB4 v0.12.0-t14g2-v2` ([`08-openusb4-v0120-t14g2-v2-icm-hotplug-s3.patch`](../metal3/patches/08-openusb4-v0120-t14g2-v2-icm-hotplug-s3.patch)):**
  - Ensures `discoverTRPBridges()` + `ensureTRPLtrEnabled()` (`0x0400`) run in ICM mode (`enumerateHostRouterICM`), handles hotplug LTR cleanup, and adds a multi-cycle S3 ICM/DMA ring watchdog (`icmRescan()`). Certified **`10/10 PASS`** pre- and post-S3 on Dual-NHI (`9A1B` + `9A1D`).

---

## Reproducing Host Unit Tests (`18/18 PASS`)

Both unit-test suites compile standalone against the `XeGfxIntelFB` headers with zero warnings:

```zsh
# HDMI 2.0, GMBUS recovery, SCDC/DDC/CI & read-only TC AUX probe (12/12 groups)
clang++ -std=c++17 -Wall -Werror -O2 -I<XeGfx-repo>/kexts/XeGfxIntelFB \
  metal3/tests/unit/test_hdmi4a_unit.cpp -o /tmp/test_hdmi4a_unit && /tmp/test_hdmi4a_unit

# Dekel PHY PLL, DP 1.2/1.4 Link Training & TGL MGPLL->DDI_IO ordering (6/6 groups)
clang++ -std=c++17 -Wall -Werror -O2 -I<XeGfx-repo>/kexts/XeGfxIntelFB \
  metal3/tests/unit/test_tc_dp_unit.cpp -o /tmp/test_tc_dp_unit && /tmp/test_tc_dp_unit
```

---

## Honest Open Items

1. **Post-S3 HuC re-authentication (`XeGfx.kext` upstream):** `GT0: GUC: CT: Sending action 0x4000 failed (-5) status=0xE0000020` disables `VK_KHR_video_decode_h265` after S3 wake until reboot (GuC/SLPC/RC, H.264/HEVC HW encode, VP9/AV1 HW decode, and Metal 3 all remain 100% healthy; VideoToolbox falls back cleanly to SW HEVC decode with zero crashes).
2. **USB-C Pipe C live modeset (`debug.xefb_tc_test=1`):** triggers a hard freeze during live Pipe C activation on `TC3`; kept strictly dormant (`=0`) at boot while staged diagnostics (`PLL only` → `LT only` → `Pipe C`) are prepared. Also note: after DC9/S3 wake, `SHOTPLUG_CTL_TC` (`0xC4034`) and `TBT_HOTPLUG_CTL` (`0x44030`) reset from `0x8888` to `0x0000` and should be restored in `sleepUp()` once live TC hotplug is enabled.
3. **Physical 4K@60 HDMI & positive DDC/CI monitor verification:** DPLL 594 MHz and SCDC/DDC/CI are unit-tested, while physical HDMI testing so far used a 1080p `MS-HDMI-RX` capture sink (no physical 4K60 or DDC/CI-capable monitor on hand yet).
