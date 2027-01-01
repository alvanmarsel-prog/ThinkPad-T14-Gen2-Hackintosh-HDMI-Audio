# Series 31 · Intel Xe on ThinkPad T14 Gen 2

This is a source and test snapshot for Tiger Lake (8086:9a49) on macOS 15.8.5. It does not change published installers, the EFI, kernel extensions or the ANV binary. The baseline is [XeGfx 8df8dc4](https://github.com/rodgod-rr/XeGfx-intel-drivers/tree/8df8dc453d528fe5a8dfc71048c6ca49d66ba5e8). Its plugin tree matched the older 7007e77 tree byte for byte.

## Changes relative to the baseline

[Patch 10](../../patches/10-serie31-vs-8df8dc4.patch) is a standalone cumulative diff for nine plugin files. Apply it to a clean upstream checkout. Do not stack it on previous T14 plugin patches. The [upstream notices](https://github.com/rodgod-rr/XeGfx-intel-drivers/blob/8df8dc453d528fe5a8dfc71048c6ca49d66ba5e8/NOTICE) and PolyForm Noncommercial 1.0.0 terms for plugin code remain applicable.

* Overlapping submissions could subtract an earlier start from a later completion as an unsigned duration. The new trace reports zero idle time on overlap, keeps the completion watermark monotonic and separates lock, queue, pre-wait and fence waits.
* The submission worker can adjust its in-flight limit under concurrent queue pressure. Shared event handling and the ordering of submission and retirement also changed.
* Selective ANV resource lists are enabled by default on the tested Intel configuration. The patch tracks parent and backing allocations and retains conservative fallback paths. It also changes shared pool growth and releases optional cache references under memory pressure.
* The SDK 26.1 build omits an unavailable dynamic property declaration. No adaptive drawable-count experiment is included.

## Paired measurements

Two release plugins ran in separate processes on the same installed T14 stack, with tracing enabled. A uses upstream plus only [SDK compatibility](sdk26.1-only.patch), because the unmodified source failed on the supportsPlacementSparse declaration with SDK 26.1. B uses patch 10. The B build matched the pre-install test binary byte for byte (SHA-256 4c16263ab1af87417288cb5b371a4e43d74db02809b97efdd809f2349bc59ac5). Signing for installation changes the digest.

| ABBA pair | Verified commands | Gaps above 10¹² µs / trace records | Four-thread batch medians in ms, by process |
|---|---:|---:|---:|
| [A, default mode 0](defaults.csv) | 2,688 | 2,439 / 2,688 | 74.76, 72.06 |
| [B, default mode 1](defaults.csv) | 2,688 | 0 / 2,690 | 68.74, 70.19 |
| [A, forced mode 0](list-off.csv) | 2,688 | 2,402 / 2,688 | 136.06, 112.36 |
| [B, forced mode 0](list-off.csv) | 2,688 | 0 / 2,690 | 115.40, 142.62 |

Each process checks 21 batches of 64 commands across three configurations. Two warm-ups per configuration precede five measured batches. Trace records include auxiliary submissions and are counted independently. The impossible intervals are a logging defect. Both builds verified every output. Timing varied substantially with mode 0 held constant, so these results do not establish a general speedup or a stability advantage. WindowServer, sustained power and sleep were outside this comparison.

## Reproduce without installing

Use two clean checkouts of the pinned commit with upstream build dependencies, Vulkan headers, the same SDK and matching installed XeGfx runtime. Set A and B to absolute checkout paths and SDK to the SDK directory. Run from this test directory. The probe requires the installed ANV diagnostic symbols and a non-root user.

```bash
set -e
git -C "$A" apply "$PWD/sdk26.1-only.patch"
git -C "$B" apply "$PWD/../../patches/10-serie31-vs-8df8dc4.patch"
for tree in "$A" "$B"; do
  RELEASE=1 XEGFX_PLUGIN_SDK="$SDK" XEGFX_OUT="$tree/out" bash "$tree/build/build_plugin.sh"
  for dep in air-runtime nvmtl-air-dis; do
    ln -s "/Library/GPUBundles/NVMTLDriverXe.bundle/Contents/MacOS/$dep" "$tree/out/plugin/"
  done
done
bash compare.sh "$A/out/plugin/NVMTLDriver" "$B/out/plugin/NVMTLDriver"
FORCE_LIST=0 bash compare.sh "$A/out/plugin/NVMTLDriver" "$B/out/plugin/NVMTLDriver"
```

## Separate FFmpeg 8.0.1 regression

[The local FFmpeg build](../../ffmpeg8/build.sh) applies the existing XeGfx patch followed by [the decoder patch](../../ffmpeg8/serie31.patch). Place the official ffmpeg-8.0.1.tar.xz beside build.sh first. The build checks its hash. This change preserves VP9 references on compatible inter-frame resizes and handles hidden AV1 frames and show_existing_frame.

The previous T14 FFmpeg passed 9/11 IVF vectors. The revised executable passed [11/11 and 110 frame hashes](video-results.txt), including vp90-2-05-resize.ivf and av1-1-b8-03-sizeup.mkv.ivf. Five H.264/HEVC clips also matched software decoding across 150 frames. This compares two local FFmpeg variants and makes no claim about upstream FFmpeg, Chrome, AirPlay or encoder registration.

Run `FFMPEG=/absolute/path/to/ffmpeg zsh video-vectors.zsh /path/to/vectors` with trusted local IVF files and matching filename.ivf.md5 lists (one reference hash per frame). The test uses VideoToolbox output and checks the complete decoded sequence. It does not identify a particular hardware backend. The media are not redistributed here.
