# Tiger Lake Built-in HDMI Audio + Hotplug Module for WhateverXe 0.9.0 (`-wex-tgl-hdmi-audio`)

Kernel module developed and verified live on **Lenovo ThinkPad T14 Gen 2 Intel** (`i5-1145G7`, Intel Iris Xe `8086:9A49`, HDA Controller `8086:A0C8`, Intel Display Audio Codec `8086:2812` at HDA Address `2`, DDI B → **Pin `0x06` / Converter `0x03`**) running **macOS Sequoia 15.8.5 (build `24H350`)**.

---

## Summary of Kernel / Hardware Findings

1. **Zero Lilu Trampoline Pool Usage (`kern_tgl_hdmi_tramp.cpp`):**
   Allocates a dedicated 1024-byte executable trampoline pool in `__TEXT,__text` so all framebuffer hooks consume **0 bytes** of Lilu's 4096-byte trampoline pool, keeping `AppleALC` analog audio safe.
2. **HDEF Clock Gating & Traffic Class (`8086:A0C8`):**
   Clears `CGCTL (0x48)` bit 6 (`MISCBDCGE=0`) and sets `TCSEL (0x44) = 7` early in `processKernel` and across `AppleHDAController` initialization so codec #2 (`0x80862812`) answers verbs reliably on every boot.
3. **Synchronous PG3 Clock Race Elimination (`AppleIntelPowerWell::enablePowerWellPG`, `+0x5BEDC`):**
   On Tiger Lake, enabling Power Well 3 resets `AUD_FREQ_CNTRL (0x65900)` back to `0x9010` (96 MHz) right as codec #2 wakes up. Hooking `enablePowerWellPG` synchronously restores `0x65900 = 0x8010` (48 MHz) and `AUD_PIN_BUF_CTL (0x48414)` bit 31 (`AUD_PIN_BUF_ENABLE`) with **0 ms race window**, alongside holding a PG3 refcount via `enablePowerWellPG(3)`.
4. **Byte-Verified `AppleHDA 600.2` Patches for `0x80862812`:**
   - `GroupFactory` (`+0x4BE90`): maps `0x80862812` → `AppleHDAFunctionGroup_80862807`.
   - `NodeFactory` (`+0x4E144`): maps `0x80862812` → `AppleHDAWidget_80862805` (natively binds Pin `0x06` → Converter `0x03` and sets PCM capability mask `0xFFEFF1FF`).
   - Vendor verb `0x781` (`+0x7E81E`): redirects vendor NID `0x08 → 0x02` (Tiger Lake).
   - Path builder (`+0x7E8BF`, `+0x7EA7D`): builds Converter `0x03` → Pin `0x06`.
   - `AppleHDAEngineOutputDP` DMA flag (`+0x5CC89`): clears `engine+0x341` so `startDMAEngine(false)` starts DMA cleanly.
5. **Lenovo BIOS Pin `0x06` `ConfigurationDefault` Bug Fix (`AppleHDAWidget_80862805::init`, `+0x74CC8`):**
   ThinkPad T14 Gen 2 BIOS (`N34ET72W`) leaves Pin `0x06`'s `ConfigurationDefault` (`verb 0xF1C`) at **`0x00000000`** (`Default Device = 0x0 = LineOut`). That caused `AppleHDAEngine::init` to enter analog `case 0` instead of digital HDMI `case 6`, failing `createAudioEngine` with `0xe00002bc`. Reprogramming Pin `0x06` to **`0x18560020`** (`Digital Other Out / HDMI`) via `setConfigurationDefault` (`vtable[0x318]`, verbs `0x71C–0x71F`) allows `AppleHDAEngineOutputDP` to initialize on the first attempt.
6. **Seamless Hotplug Fix (`AppleIntelFramebufferController::hwDisableAudioBuffer`, `+0x51ED6` + `handleValidEDIDAction`, `vtable[0xBE0]`):**
   - On HDMI disconnect, `hwDisableAudioBuffer()` clears `AUD_PIN_BUF_CTL (0x48414)` bit 31, severing the electrical iDisp HDA link and causing permanent `kIOReturnTimeout (0xe00002d6)` on reconnect. Making `hwDisableAudioBuffer()` a no-op keeps the iDisp link alive across hotplug cycles without affecting S3 sleep or shutdown.
   - Inside `AppleHDAHDMI_DPDriver::handleValidEDIDAction` (`vtable[0xBE0]`, `+0x47BC6`), a fast `< 0.5 ms` non-blocking re-arm wakes `AFG (0x01) → D0`, restores vendor `verb 0x781 = 0x03` on NID `0x02`, and ensures Converter `0x03` & Pin `0x06` are in `D0`, `OUT_EN (0x40)`, unmuted (`0x003 = 0xB000`), with `ConfigDefault = 0x18560020`.

---

## How to Build on Upstream `WhateverXe 0.9.0`

1. Clone `b00t0x/WhateverXe` at tag `0.9.0` (with `MacKernelSDK` and `Lilu.kext` SDK).
2. Optionally apply `01-tgl-typec-hbr3.patch` and `02-tgl-gpurec-rcs-ccs-recovery.patch` from `../whateverxe-0.9.0-enhanced/`.
3. Copy `kern_tgl_hdmi_audio.hpp`, `kern_tgl_hdmi_tramp.hpp`, and `kern_tgl_hdmi_tramp.cpp` into `WhateverXe/`.
4. Apply `kern_xe.cpp.patch`:
   ```zsh
   git apply kern_xe.cpp.patch
   ```
5. Build release kext (passes `check_boot_stack.py`):
   ```zsh
   python3 tools/build.py --release
   ```
6. Add `-wex-tgl-hdmi-audio` to `boot-args` in OpenCore `config.plist`.

---

## Live Telemetry Keys (`ioreg -d1 -r -n Root | grep TGLHdmi`)

- `TGLHdmiGuardReady = Yes`, `TGLHdmiPatches = 31`
- `TGLHdmiPowerReady = Yes`, `TGLHdmiPgHookReady = Yes`, `TGLHdmiDisBufReady = Yes`
- `TGLHdmiPinCfgLog`: shows raw BIOS `0x0` reprogrammed to `0x18560020`
- `TGLHdmiHotplugLog`: shows `vid = 0x80862812`, `0xF81 = 0x3`, `sense = 0x80000000`, `ret = 0x0`
- `TGLHdmiEngineLog` / `TGLHdmiDpInitLog`: confirms `createAudioEngine = 0x0` and `AppleHDAEngineOutputDP::init = 1`
