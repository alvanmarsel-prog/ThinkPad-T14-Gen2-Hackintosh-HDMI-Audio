# ThinkPad T14 Gen 2 · XeGfx research record

[Implementation guide](IMPLEMENTATION.md) · [Source map](SOURCE-MAP.md)

**Intel Core i5-1145G7 · Iris Xe 8086:9A49 · 1920 × 1080 at 60 Hz · macOS 15.8.5 (24H350) · OpenCore 1.0.8**

The project covered display bring-up, sleep, video, Metal correctness, application latency and deployment. This record connects the earlier hardware work to the Series 31 plugin. [Historical measurement tables in Spanish](MEASUREMENTS.md) preserve the original units and results, including regressions. Only the [paired plugin study](../metal3/tests/serie31/README.md) used upstream 8df8dc4 as a direct control. The earlier experiments used different builds, test methods and baselines.

## What is actually different from upstream?

| Layer | Downstream work | Evidence and boundaries |
|---|---|---|
| Metal user-space plugin | [Patch 10](../metal3/patches/10-serie31-vs-8df8dc4.patch) against 8df8dc4, nine files | Clean application, release rebuild, identical candidate binary before installation signing. Queue tests passed on both builds. Instrumentation fixed. No general speed or stability claim. |
| Framebuffer and display | [Earlier modular changes](UPSTREAM-CONTRIBUTIONS.md) and [GGTT correction](../metal3/patches/09-hdmi-ggtt.patch) | Separate historical changes. The older 7007e77 and 8df8dc4 plugin trees matched. That comparison does not cover kernel or display code. |
| FFmpeg | [Decoder changes](../metal3/ffmpeg8/serie31.patch) on top of the T14 FFmpeg 8.0.1 port | The direct decoder passed 110 reference frames while the older integration failed two vectors. The revised integration matched all 110 twice. |
| OpenUSB4 | [Board-specific patch](../metal3/patches/08-openusb4-v0120-t14g2-v2-icm-hotplug-s3.patch) | Dual NHI and controller discovery are distinct from bringing up a physical DisplayPort stream. |
| Universal installer | [Opt-in decoder verification](https://github.com/alvanmarsel-prog/OpenCore-Universal-AutoBuilder/blob/6f59482af5db49765a998887904253da1265bf22/tests/video-vectors.zsh) | Only the validation method was ported. No global change to EFI selection, memory policy or display routing. |

## Display and firmware history

The initial work separated the lab EFI from the daily configuration, brought up the internal panel and checked Metal and video independently. The HDMI path uses DDI B and Pipe B. The earlier work covers EDID timing selection, a second framebuffer, cursor handling, 48 kHz HDMI audio and the interaction between GMBUS WAIT and STOP after a NAK. The physical receiver used for this work was a 1080p MS-HDMI-RX. A 594 MHz PLL calculation and SCDC unit tests cannot certify a physical 4K60 connection. The receiver returned NAK to DDC/CI. Positive monitor control remains open.

**The fixed HDMI address in patch 05 is obsolete for the HuC test.** The 15 MiB range starting at 0xFEF00000 overlapped the firmware reservation. Patch 09 requests an aligned allocation below 0xFEE00000. The observed allocation was [0x01140000, 0x02040000). Hard-coding that observed range would defeat the allocator. [Before and after HuC evidence](HuC.md) documents the original error, the successful boot and one wake without HDMI attached.

| Historical observation | Interpretation |
|---|---|
| HuC error -5 / 0xE0000020, HEVC VBR fell back to constant quantization | Successful output alone was insufficient to prove the intended encoder mode. |
| DMC 2.12, HuC authenticated at boot and after wake, GPU down/up 17/5 ms | Driver timings for one framebuffer revision. These are not end-to-end laptop wake times. |
| 30/30 H.264, HEVC and Main10 per short check, VBR active | Checked on both sides of the wake. |
| 30 subsequent rounds, 900 frames per input format and 900 encoded | Repeated video checks after a single wake. |
| Concurrent 7,200-frame HEVC VBR 720p30 run | Four minutes with no duplicates or drops reported. |

HDMI audio regression after S3, extended and mirrored desktops, and the internal-only HuC test need separate acceptance criteria. See the [earlier S3 log](logs/phase14-beta2-s3-certified.txt), [OpenUSB4 verification](logs/phase11-tb4-v2-verify.txt) and [Type-C probe](logs/phase13-tc-live-probe.txt). Live TC3 Pipe C activation previously froze the system. Keep that path disabled. Detection of a controller is insufficient to certify DP Alt Mode.

## Correctness before timing

* **Metal.** Earlier testing found an array/3D mipmap generation error. The blit path needed distinct handling for layers and shrinking depth. The [Metal test sources](../metal3/tests/metal3-suite/) cover a wider set of behavior than the queue benchmark. The historical 108/108 result includes a controlled rejection of 16 interpolators plus point coordinates. Rendering that configuration remains unproven. Shared events, indirect command buffers, LLVM 19 lowering and counters are described in the [modular findings](UPSTREAM-CONTRIBUTIONS.md).
* **Video.** The historical 95/95 suite combined 56 Vulkan Video checks, 30 registered VideoToolbox checks and nine standalone VT checks. The 23 quality checks compared all frames, with per-case mean PSNR of 41.03–50.42 dB. These counts cannot be added to the Series 31 vector results as independent coverage. FFmpeg process registration, native clients, browser decoding and AirPlay services have different lifetimes.
* **New decoder regressions.** Compatible VP9 inter-frame resizes need their references preserved. AV1 hidden frames can complete without producing a displayable buffer, then appear via show_existing_frame. [Per-vector counts](../metal3/tests/serie31/video-results.txt) include 8-bit and 10-bit cases. Five additional H.264 and HEVC clips matched software across 150 frames.
* **After the Series 31 reboot.** The loaded plugin UUID matched the signed candidate. A 32-round event probe completed 2,048 commands, mixed work completed 992 and the queue probe completed 1,344. All 600 pipeline creations completed, along with 12 compute and eight render cases. Tessellation produced verified geometry and color. The device did not advertise ray tracing. This was a reduced post-boot check, not a rerun of all historical suites.

## Performance experiments and rejected changes

Read the [per-series tables](MEASUREMENTS.md) alongside this index. Tests sharing the same measurements should be counted once.

| Campaign | Question and decision |
|---|---|
| Early resize and AIR cache, 07 | Separate drawable acquisition from execution. An isolated repeated-kernel benchmark went from 332.147 to 223.178 ms elapsed, three samples per arm, 128 measured iterations after four warm-ups. No desktop acceleration factor follows from that microbenchmark. |
| 08–11 | Descriptor allocation and per-bank reservation had workload-dependent costs. Retain cand2c as the experimental reference. Compare fixed 16 and 32 in-flight parts against adaptive scheduling under one and four queues. A callback delay can overlap useful GPU execution. |
| 12–14 | Compare display pacing, surface reuse and render passes. Reusing stable sizes helped the test app. Grouping eight layers at 1080p with auxiliary paths retained reduced that workload's median from 22.046 to 5.128 ms. A–D in series 14 mean separate, grouped, separate direct and grouped direct. Arbitrary application passes cannot safely be merged on that evidence alone. |
| 15–17B | Separate first-touch power behavior, cold and warm shader caches, repeated pipelines, cache pruning and combined candidates. Cold and warm library times are different workloads. The adaptive candidate was tested with the descriptor changes. |
| 18–21 | Compare actual windows with a Metal probe. The IOSurface write-tracking variant in 19 was rejected for general use. Instrument class locking, callbacks and queue submission separately. Earlier inter-submit gaps are unreliable where unsigned subtraction wrapped. |
| 22–24B | Scale ANV resource lists and mixed work across surface counts. Test import retention and memory pressure. The 24B regression test forces a worker to exit between the failed trylock and rescheduling. Preserve the corrected scheduling transition to avoid stranded work. |
| 25–28 | Chrome showed a 186.9 ms interval coinciding with a 182.61 ms raster flush in one run. Disabling accelerated decode still left a 135.2 ms interval. This weakens a decoder-only explanation. Separate window zoom from full-screen Spaces transitions and separate UI waits from drawable availability. |
| 29–30 | Test persistent allocations, pool growth, pressure reclamation and selective lists. Use the recalculated [29](research/recalculo-29.txt) and [30](research/recalculo-30.txt) counts. A missing ANV symbol or empty list must fail verification. |
| 31 | Clamp negative idle intervals, preserve the completion watermark, split waits and synchronize diagnostics. Isolate FFmpeg reference handling from direct video decoding. |
| 32 | Application-only experiment described below. No driver policy change was shipped. |

## Direct control and desktop latency

In two ABBA comparisons, A was upstream with only the SDK 26.1 declaration adjustment. B was the cumulative plugin patch. Each verified 5,376 commands. A produced 4,841 impossible gaps across 5,376 traces. B produced zero across 5,380 traces. Four-thread batch medians overlapped when both list modes were held at zero. The clearest improvement was trace correctness. [Probe, hashes, build instructions and CSVs](../metal3/tests/serie31/README.md).

| Post-boot experiment | Observation | Limit |
|---|---|---|
| [48 transitions](research/Latencia.md) | Median 599.39 ms with active Metal, 602.76 ms static, 606.47 ms without a custom Metal layer | All windows share the system compositor. A delayed timer is not a dropped-frame counter. |
| [32 transitions with fixed buffers](research/Entrega.md) | After warm-up, 24/24 first destination-sized drawables returned a zero presentation timestamp. Two versus three buffers gave 69.77 versus 87.08 ms to first recorded presentation after AppKit. | A zero timestamp does not identify the component responsible. |
| [32 adaptive transitions](research/Serie32.md) | Temporarily using two buffers, then restoring three, changed the median from 88.58 to 71.84 ms after AppKit. End-to-end medians were 688.35 and 670.40 ms. | The first zero timestamp persisted. A 16.74 ms improvement in one phase is not a 19% speedup of the whole transition. |

## Remaining validation

1. Repeat five real sleep cycles on the final signed plugin. Log HuC timestamps, VBR mode, decode outputs, display, audio, network and GPU recovery counters per wake. The later 4 MiB retention and 64-command test used Series 30 and an intermediate Series 31 build.
2. Repeat on battery and with HDMI attached in mirror and extended modes. Historical DMC measurements and the later AC/battery probe use different baselines. The latter did not establish energy savings.
3. Check physical 4K60, a DDC/CI-capable monitor, long application sessions under pressure, and first visible frames in real browsers. Preserve the default drawable policy until a safe client-independent improvement is demonstrated.
4. Validate the Windows USB creator on physical media, recovery download and the complete boot and rollback path. The historical 193-entry package verification and simulation do not certify physical installation. Source patches do not update previously published installers.

## Source chronology

The working notes span several versions. This public synthesis omits local machine paths and operational handoff instructions.

| Local record | Role in this review |
|---|---|
| README.md, MASTER_PLAN.md, HANDOFF_NEXT_AI.md | Original scope, hardware, coexistence and early milestones |
| PHASE4_HDMI_PLAN.md, INFORME_TECNICO_COMPLETO.md | Display design, audio, mipmaps, S3 and historical failure analysis |
| PLAN_PARTE1_PERFECCION.md, PLAN_PARTE2_PERFECCION.md | Test design, proposed work and open hardware gates |
| HANDOFF.md, SESSION_CHECKPOINT.md, TASK.md, OBJETIVOS_Y_CONTINUIDAD.md | Later framebuffer correction, firmware checks, stress counts, distribution status and follow-up priorities |
