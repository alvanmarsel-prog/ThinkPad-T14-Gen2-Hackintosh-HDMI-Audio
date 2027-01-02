# XeGfx on Tiger Lake · implementation and review guide

This guide is for maintainers porting the T14 changes. The test system was an i5-1145G7, 8086:9A49, macOS 15.8.5. Line numbers below are in the resulting Series 31 source. The [source map](SOURCE-MAP.md) gives the old and new coordinates and direct diff links for all 393 hunks in 12 patch files. Overlapping snapshots count more than once. [Measurements](MEASUREMENTS.md) describe local experiments. [Paired control data](../metal3/tests/serie31/README.md) identify what changed relative to upstream. Expected benefits below are engineering goals unless a measurement is given.

## Choose a base before porting

| Starting point | Review path |
|---|---|
| [8df8dc4](https://github.com/rodgod-rr/XeGfx-intel-drivers/commit/8df8dc453d528fe5a8dfc71048c6ca49d66ba5e8), clean plugin | [10](../metal3/patches/10-serie31-vs-8df8dc4.patch) is the entire user-space Metal diff, nine files, +1,495/−233. This does not install a kernel extension, ANV binary, translator or video library. |
| Earlier T14 plugin | Relative to only the plugin portion of [07](../metal3/patches/07-metal3-frontier-shared-event-icb-llvm19.patch), seven files changed, +959/−181. Generate the delta below. Do not apply 10 over 07. |
| Historical 7007e77 | 01 (mesh), 02 (cursor), 03 (mipmaps) are early focused patches. 04 is a combined snapshot. 05, 06 and 07 split display, acceleration/video and Metal/translator work. They overlap the earlier patches. Inspect the actual checkout before selecting changes. **Supersede the fixed HDMI placement with 09**. |
| OpenUSB4 v0.12.0 | 08 belongs to a separate project. Validate routing on the target board. |
| FFmpeg 8.0.1 | Apply xegfx-8.patch then serie31.patch using the [build script](../metal3/ffmpeg8/build.sh). These are client changes. |

### Reconstruct the exact incremental change

From this repository root, set XE to the absolute path of a local clone containing the pinned commit. Both trees are temporary source copies. The procedure does not install anything.

```bash
set -eu
base=8df8dc453d528fe5a8dfc71048c6ca49d66ba5e8
patches="$PWD/metal3/patches"
tmp=$(mktemp -d)
cd "$tmp"
for tree in prior final; do
  mkdir "$tree"
  git -C "$XE" archive "$base" plugin > "$tree.tar"
  tar xf "$tree.tar" -C "$tree"
done
(cd prior && git apply --include='plugin/*' "$patches"/07-*.patch)
(cd final && git apply "$patches"/10-*.patch)
git diff --no-index prior/plugin final/plugin > delta.patch || test "$?" = 1
git apply --stat -p2 delta.patch
cp -R prior check
(cd check && git apply -p2 ../delta.patch)
diff -qr check/plugin final/plugin
echo "$tmp"
```

This comparison excludes translator edits in 07. Identical plugin sources do not imply identical kernel or firmware revisions. When moving to a newer base check the relevant methods and structure layouts again. Keep the original [license notices](../metal3/patches/LICENSE.md) and [upstream terms](https://github.com/rodgod-rr/XeGfx-intel-drivers/blob/8df8dc453d528fe5a8dfc71048c6ca49d66ba5e8/NOTICE).

## 1. Submission, completion and events

### Queue worker · NVMTLEventSync.m 22–30, 571, 652, 845–1278 and NVMTLObjects.h 172

* **Lost retry.** A failed trylock followed by separate state observation and exchange could race the existing worker's exit. A request could remain pending with no worker. Keep the idle/running/rerun-requested transitions atomic. On contention request another pass only while a worker owns the pass. Preserve the idle path that can schedule new work. Test by forcing the owner to exit between contention and retry. Check progress without submitting a rescue command. This is the Series 24B regression.
* **Lock scope.** Claim a part under synchronization before leaving the class lock. Serialize ahead passes with the dedicated mutex. Perform input copies, list preparation and submission outside the class lock. Mark the part busy until the submit path publishes its result. Close it to new claims and wait for busy work before retiring the fence and slot. Preserve the queue-local block on a claimed part or unsatisfied event. This gives other queues room to progress without allowing a later command to overtake an earlier dependency. Compare NVMTL_AHEAD_UNLOCKED=0 as the diagnostic control.
* **Backlog.** nvmtl_gsub_pass_limit normally permits 16 parts. Permit 32 when more than 16 buffers are outstanding across at least two queues. A smaller subsequent limit must not cancel in-flight work. NVMTL_GSUB_INFLIGHT accepts auto or a fixed 1–32. Compare one queue, four queues on one thread, and four concurrent producer threads. Keep host-pointer copy restrictions intact when moving work outside the lock. Treat NVMTL_GSUB_HOSTPTR_LIFT as an experimental override.
* **Fence lifecycle.** In nvmtl_vk.c 9922 and 10043–10057, separate ready fences from used fences and batch recycling. Observe completion before reuse. Preserve the ready capacity of 32 and used capacity of 64 or resize both the arrays and their checks. Test more submissions than either capacity, reset failure and shutdown with work pending. Pooling is intended to reduce per-command allocation overhead.

### Shared timelines · NVMTLEventSync.m 1085, 1313–1537, NVMTLObjects.h 181, NVMTLObjects.m 8895, NVMTLDevice.m 3221

A local event object cannot by itself propagate changes across a process boundary. Keep the shared layout, magic, token, IOSurface ownership and handle coding together. On import validate the backing store and identity before constructing a peer. Use a monotonic shared maximum so a stale signal cannot lower the timeline. The local peer registry wakes matching handles, while the watcher observes remote progress and pumps waiting submissions. Remove peers and release surfaces on teardown. Exercise delayed signaling in both directions, out-of-order values, invalid handles, timeout and last-owner release. The historical cross-process case and the later four-queue event test exercise different paths.

### Measurement · nvmtl_vk.c 4362, 4693–4722, 5242, 9922 and 10103–10201

On overlapping submissions, start can precede the previous finish. Test the ordering **before** unsigned subtraction. Report zero idle time for overlap and advance the watermark only to a later completion. Synchronize the diagnostic enable flag, list-check reads and slow-submit maximum. Expand the in-flight timestamp storage with the readers and writers. Keep lock_us, queue_us, before_wait_us and fence_wait_us separate. They refine existing totals and must not be added a second time.

The forced mode-zero comparison found 2,402 implausible gaps in 2,688 control traces and none in 2,690 candidate traces. Both verified 2,688 command outputs. This removes fictitious stalls from telemetry. It does not eliminate measured GPU work or prove faster desktop animations.

## 2. Resource tracking and memory

| Source entry | Problem, implementation and benefit | Regression to check |
|---|---|---|
| NVMTLEmbedded.m 69, NVMTLObjects.m 1240, 1726, 3192, NVMTLObjects.h 29 | Addresses and embedded texture handles can escape explicit resource declarations. Mark address-taken buffers, including backing allocations. Walk parent and view-parent chains, storage twins, host pages and shadow buffers. Use nvmtl_vk_memory_unname to keep indirectly reachable memory from being excluded by name-based selection. | GPU address without useResource, texture view after parent release, indirect lookup and backing-buffer aliases. |
| NVMTLEventSync.m 764, nvmtl_vk.c 9998 and 10133, nvmtl_vk.h 658 | Build selective ANV lists only when complete. Track allocation failure, include access information and fall back to a full list for a managed-upload or private-zero-fill prologue that may access additional memory. Reduces unnecessary list construction on eligible workloads. | Run NVMTL_USE_LIST=0 (full), 1 (selective), 2 (verify). Require actual diagnostic symbols, the requested mode, nonempty coverage and no missing references. A missing verifier cannot count as success. |
| NVMTLDevice.m 1303, 1343, 2104, 2169 | A strong import cache can retain surfaces after client use. Start the pressure watcher, pause optional retention on warnings and drop cache references outside the lock. Reconcile coalesced normal and warning bits against current pressure. Preserve weak lookup and active references. | Import the same surface repeatedly, hold a live reference during pressure, then test recovery and cache refill. |
| nvmtl_vk.c 1871, 13048–13327 | A large first reservation wastes space on small workloads. Track block counts per memory kind. Prefer 2, 8 then 32 MiB when small-start applies. A first allocation larger than 2 MiB can go directly to 8 MiB when it fits. Account for alignment, memory type and actual reserved size. Intel shared pools can be compared with NVMTL_SHARE_MEM=0. | Hold one persistent buffer across allocation churn. Compare reserved bytes and validate its contents, including after the last empty block is removed. |
| nvmtl_vk.c 1995, 13194–13277, nvmtl_vk.h 658 | Drain parked buffers and fully empty blocks under pressure, updating per-kind and global counts. Keep destruction outside sensitive list operations and preserve live blocks. NVMTL_PRESSURE_RECLAIM controls the reclaim path. | Compare before, warning, critical, recovery and repeated warning. Zero live-data mismatches is required before considering savings. |
| nvmtl_vk.c 2515, 12849–12995 | Repeated format and alias discovery can rescan the same support matrix. Cache device-specific format features and compatible view lists. Include format, bytes per pixel, alpha treatment, storage/render intent and tiling/modifier state. Cache capability results separately from image lifetimes. | Compare with NVMTL_NO_FMT_CACHE=1. Vary linear and tiled usage, storage, renderability and unsupported formats. |
| nvmtl_vk.c 8439, 8694 | Distinguish cache hits from new image allocation when applying throttling. Match the opaque command-buffer allocation API with a void pointer. | Reuse an image after its history record expires and compile with pointer diagnostics enabled. |

## 3. Shader translation, descriptors and pipelines

* **AIR identity and diagnostics.** NVMTLObjects.m 1406, 7516, 7540 and 7710 reuse a key associated with immutable module text and record the actual selected function. NVMTLDevice.m 2748 avoids retaining and scanning shaders for inactive release logging. Compare identical kernels with logging on and off. Distinct shader bodies must keep distinct diagnostic identities.
* **Embedded bindings.** NVMTLEmbedded.m 254–286 caches an empty plan when no embedded fields exist, avoiding an unused SPIR-V declaration scan. NVMTLLibraryLoad.m 2607 expands array fields with the correct argument indices and byte offsets. In translator stage_input/mod.rs match aligned eight-byte entries across the texture array and check both fixed and dynamic loads. A single unresolved field must not be treated as a fully routed array. Exercise 256 bindless textures and compare readback.
* **Descriptor reuse.** nvmtl_vk.c 3614, 5038–5089 replaces the fixed eight-entry search with configurable recent sets per slot. Reserve storage as needed and search populated entries only. The default is 64 ways. Compare NVMTL_DESC_CACHE=0 and NVMTL_DESC_CACHE_WAYS=1, 8 and 64. Reuse must preserve the binding contents and command lifetime. Cycle through more distinct sets than the configured limit.
* **Compute pipeline reuse.** nvmtl_vk.c 624, 1764 and 6968–7152 preserve immutable module metadata and pass a device-scoped Vulkan pipeline cache through both compute creation paths. Use an uncached path on unsupported devices or creation failure. Increment active users under the lock and retire after 256 uses only when no user remains. Preserve variant checks, feature checks and alignment guards. Compare NVMTL_XE_COMPUTE_CACHE=0, cold and warm starts and concurrent creation across a retirement boundary. The 600-creation probe checked creation failures and the last output, not every intermediate result.
* **Mesh lowering.** Patches 01 and 07, mesh_lower.rs. LLVM 19 call attributes can intervene between an opaque pointer type and its value. Rewrite the mesh handle argument while retaining the type and attributes. Check the regression that forwards the mesh object through the entry point. Preserve address-space syntax when parsing opaque pointers in icb_encode.rs.
* **Indirect command buffers.** NVMTLDevice.m 3582, NVMTLObjects.m 2212 and 6672–6704. Defer record-buffer allocation until gpuResourceID is requested so CPU-only command buffers avoid it. Keep GPU address generation, bounded reset, record layout and translation in native/emitter/body/core_inst.rs and native/icb_encode.rs consistent. Compare NVMTL_GPU_ICB=0 and enabled operation. Check CPU render and compute encoding separately from records written by a GPU kernel.
* **Fragment input limit.** nvmtl_vk.c 6598 and 6756 inspect the SPIR-V interface before Intel ANV compilation. Guard the known problematic point-coordinate layout. The historical boundary test rendered 14 inputs plus point coordinates and primitive ID, and a separate 18-varying case. Sixteen inputs plus point coordinates returned a controlled error. Do not turn this into a blanket ban on all shaders with more than 16 inputs or claim the guarded layout rendered.

## 4. Rendering, counters and SDK availability

| Entry points | Change and rationale | Acceptance test |
|---|---|---|
| nvmtl_vk_cmd_image_gen_mipmaps, nvmtl_vk.c 12629, patches 03/07/10 | Distinguish a 3D image from an array. Preserve independent array layers while shrinking the depth extent of a volume with the mip level. A single slice or a constant depth silently omits or misaddresses data. | Fill layers and slices with different values and check every generated level, including dimensions that reach one. The historical blit_mipmap_generation_array_3d failure motivated this change. |
| NVMTLDevice.m 3416, NVMTLObjects.h 245/280, NVMTLObjects.m 4050–4064, 5187, 7764, 8119, 8236 and 8605 | Advertise stage-boundary sampling with the implementation. Retain attachment buffers and sample indices until the matching render, compute or blit boundary. Respect MTLCounterDontSample and clear per-encoder state. | Test first and last samples, skipped slots, repeated encoders and blit descriptors. Never write a sentinel index. |
| nvmtl_vk.h 303, nvmtl_vk.c 12389–12419 | Translate top, vertex, fragment and bottom sampling points to Vulkan stage flags. Keep the old timestamp wrapper so existing callers retain their semantics. | Check ordering and nonzero samples where supported. Do not interpret timestamp deltas as wall-clock presentation latency. |
| nvmtl_vk.c 1610, NVMTLObjects.m 1713 | Enable sparse images only if the queue and required Vulkan features exist. Expose the tier from sparse residency information and retain the NVMTL_SPARSE_TEXTURES=0 control. | Exercise mapped and unmapped regions, feature absence and the opt-out path. |
| NVMTLDevice.m 1169, 3174, NVMTLObjects.m 1082, 3575, 6501 and 6525, NVMTLMetalFXDLSS.m 183–509 | Account for SDK-specific declarations and guard newer API types. The unavailable MetalFX paths report unsupported or return nil. The SDK 26.1 control removes the unsupported dynamic declaration separately. | Build with the target SDK. Query availability before using a selector. The T14 reported no ray tracing. These guards do not add DLSS or ray-tracing support. |

## 5. Framebuffer, firmware, audio and USB-C

These changes live outside the Series 31 plugin. They have separate revision histories and need board-level validation. Review [05](../metal3/patches/05-hdmi20-pipeb-ddc-dmc212-tc-dekel.patch), [06](../metal3/patches/06-vt-session1-ffmpeg-no-dyld-issue35.patch) and [09](../metal3/patches/09-hdmi-ggtt.patch) together before considering an HDMI build.

### A. Discover and drive the external display

1. **Display identity.** Coordinate XeGfxAGDC/nvrm-agdc.cpp and XeGfxAccel/accel/nvrm-accel.cpp. The HDMI service is below a nub. Resolve its PCI parent without assuming the same depth as eDP. Preserve the built-in head as DisplayPipe 0 and external HDMI as DisplayPipe 1, matching AGDC slots regardless of discovery order. Test boot with and without the receiver and then reconnect. The accelerator portion is inside 06 despite its video-oriented filename.
2. **Bus recovery.** In xefb_hdmi_edid.h, split the data WAIT cycle from STOP so a sink NAK cannot strand the ready state. Bound transfer lengths and recover before the next operation. Read EDID again after an unsupported DDC/CI transaction. Distinguish a real NAK from a busy controller. DDC/CI monitor controls and SCDC link setup have different addresses and success criteria.
3. **Modes and link.** xefb_hdmi_modes.h and xefb_hdmi_timing.h derive timings from sink data and constrain them by TMDS capability. xefb_hdmi_pipeb.h handles Pipe B and clock programming. Coordinate scrambling with SCDC and keep xefb_hdmi_packet.h consistent with the selected mode. In intelfb.cpp expose mode and connection diagnostics. Check fallback on unsupported modes. A 594 MHz calculation cannot validate a 4K60 cable or sink. The physical receiver tested was 1080p.
4. **External framebuffer and cursor.** xefb_hdmi_fb.h owns the external scanout lifecycle. Keep the cursor independent of the scanout allocation. The 02/05 work covers Pipe B cursor handling. The 09 revision retains double-buffered cursor storage above the firmware range. Check clipping, screen edges, mode changes, disconnect and wake.
5. **Power and firmware.** Review dmc/xifb_dmc_tgl.h and intelfb.cpp with the target display generation. Verify DMC 2.12 loading, power-well ownership and reinitialization after wake. Record GuC startup and HuC authentication independently. Neither follows from the mere presence of a DMC image. Earlier power figures used a different baseline and do not establish Series 31 battery savings.

### B. Replace the obsolete GGTT placement before testing sleep

The former fixed 15 MiB HDMI reservation starting at 0xFEF00000 intersects the 0xFEE00000–0xFF200000 firmware reservation. A successful cold boot cannot rule out an overwrite on resume.

* Use XeHdmiGgtt in xefb_hdmi_ggtt.h for both the parent mirror and the external framebuffer. Request allocator-owned scanout through the resident driver, validate alignment and the entire returned range, and use the returned base when programming the plane. The observed address is not a configuration constant.
* Run allocation outside framebuffer and interrupt locks. Recheck mirror generation after reacquiring the power lock. On failure, abort the pending mode change. Keep backing pages wired if unmapping fails. Only release after the mapping owner confirms teardown. Test failure paths separately from the happy path.
* Check [HuC evidence](HuC.md). After one internal-display wake the driver reported authenticated HuC, 30 decoded frames each for H.264, HEVC and Main10, and active HEVC variable bitrate. Earlier output could use constant quantization. Count actual wakes independently of the 30 subsequent video rounds and the 7,200-frame encoder run. Five consecutive wakes on the final plugin with external audio and video are still open.

### C. Board-specific companions

* **Audio.** [XeGfxHdmiAudio](../metal3/src/XeGfxHdmiAudio/) is a separate IOKit driver for the T14 codec combination. The probe prepares display audio before normal audio-controller discovery. Keeper lifetime, pin association, valid display identification and the distinction between idle unplug and system sleep matter for rediscovery. This implementation depends on the exact AppleHDA build. Treat it as board-specific research. Test both internal and HDMI output at 48 kHz, unplug, reconnect and real sleep. Do not carry its assumptions over to Universal.
* **DisplayPort over USB-C.** xefb_tc_probe.h covers discovery, xefb_tc_dkl.h the banked Dekel PHY and clock path, xefb_tc_dp.h link training and xefb_tc_pipec.h experimental scanout. Preserve read-only probing separately from activation. Live Pipe C activation on TC3 previously froze this host. Leave it disabled. A responding AUX channel does not certify scanout.
* **Thunderbolt.** [08](../metal3/patches/08-openusb4-v0120-t14g2-v2-icm-hotplug-s3.patch) changes OpenUSB4.cpp and OpenUSB4.hpp. Bring the NHI to D0 before reading its registers, separate the two receptacle identities, discover the bridges in firmware-managed mode and handle latency-tolerance state across hotplug. Prepare the firmware for sleep before dropping forced power. Preserve the prior ICM state and bound mailbox/ring resynchronization retries after wake. Check both controllers, repeated hotplug and sleep independently of DisplayPort.

## 6. Video stack and FFmpeg

### Driver-side registration and decoding · historical patch 06

* **Process discovery.** The accelerator adds registry hints to make the video implementation discoverable in processes that did not already create a Metal device. XeGfxVideo-Info.plist, xevt.c and xevtenc.c coordinate session selection and retry entries. Avoid changing the encoder in the middle of an encode, which could mix parameter sets. Check the first query and first encode in fresh processes. This wider historical registration experiment is separate from a per-process FFmpeg launcher and from the local FFmpeg source port. Do not assume system-wide registration is necessary for the latter.
* **Variable dimensions.** xeav1dec.c and xevp9dec.c handle sessions too small for the stream. Recreate when the existing allocation cannot hold the new picture and observe codec reference rules. xevt.c must deliver a correctly sized buffer when output dimensions differ from the original session. In xeav1test.c examine all sequence headers to avoid sizing a test from the first frame only. Compare against xevttest.c output and the original frame references.
* **Quality accounting.** encpsnr.swift decodes compressed output and compares each picture with the source. Check the expected frame count separately. The PSNR exit check requires nonempty output, no bad pictures and a mean of at least 40 dB. A process exit or a nonempty file alone is insufficient. The baseline had **20 clips of 30 frames and three of eight**, 624 pictures in 23 comparisons. This corrects the shorthand that every clip had 30 frames.

### Client-side integration · FFmpeg 8.0.1

| File | Change, reason and verification |
|---|---|
| Makefile, libavcodec/Makefile, xegfx_metal.m | Link the Metal bootstrap and retain the default device while FFmpeg is running so registration remains available. Verify first-use behavior in a fresh process and fail clearly if the default device is absent. |
| videotoolboxenc.c | Request the XeGfx AVC or HEVC encoder, read back the encoder identity and configure expected rate where required. Verify the actual session, frame count and decoded output. Inspect rate control separately from codec success. |
| videotoolbox.c, vt_internal.h | Request and verify hardware decode. Generalize the VP9 hidden flag to hidden_frame. Accept a successful callback without an image only for hidden work. Preserve failures and reconfiguration handling. A visible output without a buffer must not silently pass. |
| vp9.c, videotoolbox_vp9.c | Preserve hardware references on a compatible non-key resize only when VideoToolbox and its frames context are active, format is unchanged and both dimensions fit. Mark invisible reference pictures. Exercise vp90-2-05-resize.ivf and a format or size change that must rebuild the session. |
| av1dec.c, av1dec.h, videotoolbox_av1.c | Submit the appropriate OBU range, reject overflowing lengths and distinguish hidden frames from visible output. For show_existing_frame use a new output wrapper, preserve dimensions and release stale references. Unref on failure. Exercise av1-1-b8-03-sizeup.mkv.ivf and repeated reference display. |

Direct decoding succeeded where the older client failed, which localized the two regressions to the integration. The previous T14 FFmpeg passed nine vectors. The revised build matched 110 frame hashes across eleven vectors twice. Five additional H.264 and HEVC samples matched the software path across 150 frames. [Run the client check](../metal3/tests/serie31/video-vectors.zsh) with trusted reference media. These tests establish decoded output for those samples. Browser and AirPlay service selection require independent tests.

## 7. What passed and what to port first

| Evidence | Work performed | Limits |
|---|---|---|
| Historical video suite | Vulkan Video performed 20 decodes, 18 encodes and 18 quality checks. Registered VideoToolbox performed 17 decodes, eight encodes and five quality checks. Fresh processes ran five decodes, two capability queries and two first-use encodes. | 95 successful checks across different paths, including 23 quality checks of already encoded clips. They are not 95 independent movies. |
| Historical Metal suite | 22 compute, 30 rendering, ten copy/mipmap, 28 Metal feature, 12 mixed and six boundary cases. The cases included array textures, counter samples, indirect commands, event sharing and multithreaded encoding. | 108 expected outcomes including one controlled unsupported configuration. No rerun of the full suite on the final signed plugin is claimed. |
| Pinned A/B test | For every batch, compare all output slots and 65,536 values per slot against the CPU formula. Alternate one queue, four queues on one thread and four queues on four threads. Run A-B-B-A at defaults and again in mode zero. | 5,376 commands per build, no output mismatch. The reference needed the SDK-only change. There was no consistent matched-mode speed advantage. |
| Installed Series 31 | After reboot, 32 rounds of 64 event commands, 992 mixed commands using 128 surfaces, 1,344 queue commands, 600 pipeline creations, 12 compute cases, eight rendering cases and tessellation geometry/color checks. | The separate real-sleep buffer retention check used Series 30 and an intermediate 31. Do not attach it to the final binary. |

**Suggested review order.** Land trace accounting with its overlap test first. Review the retry race independently of raising queue depth. Verify resource coverage in check mode before enabling selective lists. Test pool growth, pressure handling, format and descriptor caches independently. Pair translator changes with their ABI consumers. Validate display and video changes in separate builds so a firmware regression cannot be confused with client behavior. Keep a known-good signed build for comparisons.

**Excluded experiments.** Series 19 write tracking and the Series 32 application-level drawable limit are not part of the shipped plugin delta. The latter improved one transition phase by 16.74 ms in a synthetic client, while the first zero timestamp persisted. Do not force a global buffer count from that result. See the [chronology, rejected variants and pending physical tests](RESEARCH.md).
