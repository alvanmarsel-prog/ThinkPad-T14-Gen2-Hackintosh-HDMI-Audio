#include "gen12_vp9_decoder.hpp"

#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <os/log.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "mos_utilities.h"
#include "mhw_vdbox_hcp_hwcmd_g12_X.h"
#include "vp9_quant_8bit.h"
#include "vp9_quant_10bit.h"

// ============================================================================
// Gen12 (Tiger Lake) VP9 8-bit & 10-bit Hardware Decoder
//
// Command buffer architecture derived from Intel intel-media-driver (MIT)
// mhw_vdbox_hcp_g12_X.cpp / codechal_decode_vp9.cpp and XeVP9 (MIT), running
// over XeHEVCEncoder's standalone IOAccelerator VCS0 submission engine.
// ============================================================================

namespace {

inline uint32_t align_up(uint32_t v, uint32_t a) { return (v + a - 1u) & ~(a - 1u); }
inline uint8_t clip6(int v) { return static_cast<uint8_t>(v < 0 ? 0 : (v > 63 ? 63 : v)); }
inline int clipq(int v) { return v < 0 ? 0 : (v > 255 ? 255 : v); }

inline uint32_t rd_u32(const uint8_t *p, size_t off) {
    uint32_t v = 0;
    memcpy(&v, p + off, sizeof(v));
    return v;
}
inline uint16_t rd_u16(const uint8_t *p, size_t off) {
    uint16_t v = 0;
    memcpy(&v, p + off, sizeof(v));
    return v;
}
inline uint64_t rd_u64(const uint8_t *p, size_t off) {
    uint64_t v = 0;
    memcpy(&v, p + off, sizeof(v));
    return v;
}

inline size_t tile_y_offset(uint32_t x, uint32_t y, uint32_t pitch) {
    const uint32_t tx = x >> 7;
    const uint32_t ty = y >> 5;
    const uint32_t lx = x & 127u;
    const uint32_t ly = y & 31u;
    const uint32_t tiles_per_row = pitch >> 7;
    return (static_cast<size_t>(ty) * tiles_per_row + tx) * 4096u
         + static_cast<size_t>(lx >> 4) * 512u
         + static_cast<size_t>(ly) * 16u
         + (lx & 15u);
}

// Fast 16-byte-OWord Tile-Y -> Linear detile copy (exact inverse of Gen12HevcEncoder uploader)
void copy_plane_tiley_to_linear(const uint8_t *srcTileY, uint32_t srcPitch,
                                uint8_t *dstLinear, size_t dstStride,
                                uint32_t rowBytes, uint32_t rows) {
    if (!srcTileY || !dstLinear || rowBytes == 0 || rows == 0) return;
    const uint32_t tilesPerRow = srcPitch >> 7;
    const uint32_t fastBytes = rowBytes & ~15u;

    for (uint32_t y = 0; y < rows; ++y) {
        uint8_t *drow = dstLinear + static_cast<size_t>(y) * dstStride;
        const size_t tyBase = static_cast<size_t>(y >> 5) * tilesPerRow * 4096u
                            + static_cast<size_t>(y & 31u) * 16u;

        for (uint32_t x = 0; x < fastBytes; x += 16u) {
            const size_t off = tyBase + static_cast<size_t>(x >> 7) * 4096u
                             + static_cast<size_t>((x & 127u) >> 4) * 512u;
            memcpy(drow + x, srcTileY + off, 16u);
        }
        for (uint32_t x = fastBytes; x < rowBytes; ++x) {
            drow[x] = srcTileY[tile_y_offset(x, y, srcPitch)];
        }
    }
}

// Fallback 10-bit P010 Tile-Y -> 8-bit NV12 Linear (in case caller allocates 8-bit surface for 10-bit frame)
void copy_plane_p010_tiley_to_nv12_linear(const uint8_t *srcTileY, uint32_t srcPitch,
                                          uint8_t *dstLinear, size_t dstStride,
                                          uint32_t samplesPerRow, uint32_t rows) {
    if (!srcTileY || !dstLinear || samplesPerRow == 0 || rows == 0) return;
    for (uint32_t y = 0; y < rows; ++y) {
        uint8_t *drow = dstLinear + static_cast<size_t>(y) * dstStride;
        for (uint32_t x = 0; x < samplesPerRow; ++x) {
            drow[x] = srcTileY[tile_y_offset(x * 2u + 1u, y, srcPitch)];
        }
    }
}

// Fallback 8-bit NV12 Tile-Y -> 10-bit P010 Linear
void copy_plane_nv12_tiley_to_p010_linear(const uint8_t *srcTileY, uint32_t srcPitch,
                                          uint8_t *dstLinear, size_t dstStride,
                                          uint32_t samplesPerRow, uint32_t rows) {
    if (!srcTileY || !dstLinear || samplesPerRow == 0 || rows == 0) return;
    for (uint32_t y = 0; y < rows; ++y) {
        uint8_t *drow = dstLinear + static_cast<size_t>(y) * dstStride;
        for (uint32_t x = 0; x < samplesPerRow; ++x) {
            uint8_t v = srcTileY[tile_y_offset(x, y, srcPitch)];
            drow[x * 2u + 0u] = 0;
            drow[x * 2u + 1u] = v;
        }
    }
}

struct Vp9Patch {
    uint32_t cmd_dw;
    uint32_t res_id;
    uint32_t offset;
    bool is_write;
};

struct Vp9CmdBuilder {
    uint32_t *base;
    uint32_t cap_dw;
    uint32_t dw = 0;
    std::vector<Vp9Patch> patches;

    template <typename T>
    uint32_t emit(const T &cmd) {
        static_assert(sizeof(T) % 4 == 0, "Command size must be multiple of 4");
        uint32_t n = sizeof(T) / 4;
        uint32_t start = dw;
        if (dw + n <= cap_dw) memcpy(base + dw, &cmd, sizeof(T));
        dw += n;
        return start;
    }
    uint32_t emit_dws(const uint32_t *data, uint32_t count) {
        uint32_t start = dw;
        if (dw + count <= cap_dw) memcpy(base + dw, data, count * 4);
        dw += count;
        return start;
    }
    void dw_emit(uint32_t v) {
        if (dw < cap_dw) base[dw] = v;
        ++dw;
    }
    void patch(uint32_t cmd_dw_offset, uint32_t res_id, uint32_t byte_off, bool is_write) {
        if (!res_id) return;
        patches.push_back({cmd_dw_offset, res_id, byte_off, is_write});
    }
};

constexpr uint32_t kMocsImg = 0x1a;
constexpr uint32_t kMocsDf  = 0x0e;
constexpr uint32_t kMocsMv  = 0x12;

constexpr uint32_t kBatchBegin[] = {
    0x0e800000u, 0x03000100u,         // MI_FORCE_WAKEUP (HCP/MFX)
    0x13000082u, 0u, 0u, 0u,          // MI_FLUSH_DW + video pipeline cache invalidate
    0x738a0001u, 1u, 0u,              // VD_CONTROL_STATE: initialization
    0x68000100u                       // MFX_WAIT
};
constexpr uint32_t kBatchMidEnd[] = {
    0x738a0001u, 0u, 4u,              // VD_CONTROL_STATE: memory implicit flush
    0x77800000u, 0x00010011u,         // VD_PIPELINE_FLUSH: wait HCP + parser
    0x13000002u, 0u, 0u, 0u           // MI_FLUSH_DW
};
constexpr uint32_t kBatchEnd[] = {
    0x13000002u, 0u, 0u, 0u,          // MI_FLUSH_DW
    0x05000000u                       // MI_BATCH_BUFFER_END
};

} // namespace

Gen12Vp9Decoder::Gen12Vp9Decoder() {
    const char *dbg = getenv("XEV_VP9_DEBUG");
    debugLog_ = (dbg && dbg[0] != '0');
}

Gen12Vp9Decoder::~Gen12Vp9Decoder() {
    shutdown();
}

bool Gen12Vp9Decoder::loadIOAccel() {
    void *h = dlopen("/System/Library/PrivateFrameworks/IOAccelerator.framework/IOAccelerator", RTLD_NOW);
    if (!h) return false;
#define LOAD(field, sym)                                                \
    do {                                                                \
        api_.field = reinterpret_cast<decltype(api_.field)>(dlsym(h, sym)); \
        if (!api_.field) return false;                                  \
    } while (0)
    LOAD(DeviceCreateWithAPIProperty, "IOAccelDeviceCreateWithAPIProperty");
    LOAD(DeviceRelease, "IOAccelDeviceRelease");
    LOAD(SharedCreate, "IOAccelSharedCreate");
    LOAD(SharedRelease, "IOAccelSharedRelease");
    LOAD(ContextCreate, "IOAccelContextCreate");
    LOAD(VideoContextRelease, "IOAccelVideoContextRelease");
    LOAD(VideoContextGetSidebandBuffer, "IOAccelVideoContextGetSidebandBuffer");
    LOAD(VideoContextGetFenceBuffer, "IOAccelVideoContextGetFenceBuffer");
    LOAD(VideoContextSubmitDataBuffers, "IOAccelVideoContextSubmitDataBuffers");
    LOAD(VideoContextGetDataBufferResource, "IOAccelVideoContextGetDataBufferResource");
    LOAD(VideoContextSetDataBufferClassUsedBytes, "IOAccelVideoContextSetDataBufferClassUsedBytes");
    LOAD(VideoContextFinishFenceEvent, "IOAccelVideoContextFinishFenceEvent");
    LOAD(ResourceCreate, "IOAccelResourceCreate");
    LOAD(ResourceRelease, "IOAccelResourceRelease");
    LOAD(ResourceGetDataBytes, "IOAccelResourceGetDataBytes");
    LOAD(ResourceGetDataSize, "IOAccelResourceGetDataSize");
    LOAD(ResourceGetClientShared, "IOAccelResourceGetClientShared");
    LOAD(ResourceFinishSysMem, "IOAccelResourceFinishSysMem");
#undef LOAD
    return true;
}

bool Gen12Vp9Decoder::allocGpuBuf(size_t reqBytes, GpuBuf &out) {
    releaseGpuBuf(out);
    const size_t bytes = align_up(static_cast<uint32_t>(reqBytes), 4096u);
    uint8_t rargs[0xec0];
    memset(rargs, 0, sizeof(rargs));

    const uint16_t w16 = (bytes <= 65535u) ? static_cast<uint16_t>(bytes) : 4096u;
    const uint16_t h16 = (bytes <= 65535u) ? 1u : static_cast<uint16_t>((bytes + 4095u) / 4096u);
    const uint16_t d16 = 1u;
    const uint64_t sz64 = bytes;
    const uint16_t pm = 0x0101u;
    memcpy(rargs + 0x08, &w16, 2);
    memcpy(rargs + 0x0a, &h16, 2);
    memcpy(rargs + 0x0c, &d16, 2);
    memcpy(rargs + 0x18, &sz64, 8);
    memcpy(rargs + 0x20, &pm, 2);
    rargs[0x23] = 1;
    memcpy(rargs + 0x58, &sz64, 8);

    void *res = api_.ResourceCreate(shared_, rargs, sizeof(rargs));
    if (!res) return false;
    uint8_t *ptr = static_cast<uint8_t *>(api_.ResourceGetDataBytes(res));
    if (!ptr) {
        api_.ResourceRelease(res);
        return false;
    }
    void *ro = nullptr;
    uint8_t *cs = static_cast<uint8_t *>(api_.ResourceGetClientShared(res, &ro));
    if (!cs) {
        api_.ResourceRelease(res);
        return false;
    }
    uint32_t res_id = 0;
    memcpy(&res_id, cs + 0x100, sizeof(res_id));
    memset(ptr, 0, bytes);

    out = {res, ptr, bytes, res_id};
    return true;
}

void Gen12Vp9Decoder::releaseGpuBuf(GpuBuf &b) {
    if (b.res && api_.ResourceRelease) {
        api_.ResourceRelease(b.res);
    }
    b = {};
}

void Gen12Vp9Decoder::freeAuxBuffers() {
    releaseGpuBuf(dblkLine_);
    releaseGpuBuf(dblkTileLine_);
    releaseGpuBuf(dblkTileCol_);
    releaseGpuBuf(metaLine_);
    releaseGpuBuf(metaTileLine_);
    releaseGpuBuf(metaTileCol_);
    releaseGpuBuf(hvdLine_);
    releaseGpuBuf(hvdTile_);
    releaseGpuBuf(segId_);
    for (int i = 0; i < 2; ++i) releaseGpuBuf(mvTemp_[i]);
    for (int i = 0; i < 4; ++i) releaseGpuBuf(probBuf_[i]);
    releaseGpuBuf(statusBuf_);
    releaseGpuBuf(bsBuf_);
    for (int i = 0; i < kNumDpbSlots; ++i) {
        releaseGpuBuf(dpb_[i].buf);
        dpb_[i] = {};
    }
    for (int i = 0; i < 8; ++i) {
        vp9SlotToDpb_[i] = -1;
        slotW_[i] = 0;
        slotH_[i] = 0;
    }
    auxWsb_ = 0;
    auxHsb_ = 0;
}

bool Gen12Vp9Decoder::ensureAuxBuffers(uint32_t w, uint32_t h) {
    const uint32_t wsb = (w + 63u) / 64u;
    const uint32_t hsb = (h + 63u) / 64u;
    if (wsb <= auxWsb_ && hsb <= auxHsb_ && dblkLine_.res != nullptr) {
        return true;
    }

    // Grow auxiliary buffers (preserving probBuf_ and DPB if already allocated!)
    const uint32_t newWsb = (wsb > auxWsb_) ? wsb : auxWsb_;
    const uint32_t newHsb = (hsb > auxHsb_) ? hsb : auxHsb_;
    constexpr uint32_t CL = 64u;

    bool ok = true;
    // Allocate for 10-bit worst-case DBLK sizes (36/34 CL per SB) so 8-bit and 10-bit both fit
    ok &= allocGpuBuf(newWsb * 36u * CL, dblkLine_);
    ok &= allocGpuBuf(newWsb * 36u * CL, dblkTileLine_);
    ok &= allocGpuBuf(newHsb * 34u * CL, dblkTileCol_);
    ok &= allocGpuBuf(newWsb * 5u * CL, metaLine_);
    ok &= allocGpuBuf(newWsb * 5u * CL, metaTileLine_);
    ok &= allocGpuBuf(newHsb * 5u * CL, metaTileCol_);
    ok &= allocGpuBuf(newWsb * CL, hvdLine_);
    ok &= allocGpuBuf(newWsb * CL, hvdTile_);
    ok &= allocGpuBuf(newWsb * newHsb * CL, segId_);
    ok &= allocGpuBuf(newWsb * newHsb * 9u * CL, mvTemp_[0]);
    ok &= allocGpuBuf(newWsb * newHsb * 9u * CL, mvTemp_[1]);

    if (!statusBuf_.res) {
        ok &= allocGpuBuf(4096u, statusBuf_);
    }
    if (!probBuf_[0].res) {
        for (int i = 0; i < 4; ++i) {
            ok &= allocGpuBuf(4096u, probBuf_[i]);
            if (ok) {
                memset(probBuf_[i].ptr, 0, 2048u);
                vp9ContextBufferInit(probBuf_[i].ptr, 1);
                memset(probBuf_[i].ptr + 2010, 255, 10);
            }
        }
    }
    if (!bsBuf_.res) {
        ok &= allocGpuBuf(4u * 1024u * 1024u, bsBuf_);
    }

    if (!ok) {
        freeAuxBuffers();
        return false;
    }
    auxWsb_ = newWsb;
    auxHsb_ = newHsb;
    return true;
}

bool Gen12Vp9Decoder::ensureBitstreamBuf(size_t reqBytes) {
    const size_t need = align_up(static_cast<uint32_t>(reqBytes + 4096u), 4096u);
    if (bsBuf_.res && bsBuf_.bytes >= need) return true;
    size_t allocSz = need < (4u * 1024u * 1024u) ? (4u * 1024u * 1024u) : need;
    return allocGpuBuf(allocSz, bsBuf_);
}

bool Gen12Vp9Decoder::ensureDpbSurface(int dpbIdx, uint32_t w, uint32_t h, bool is10Bit) {
    if (dpbIdx < 0 || dpbIdx >= kNumDpbSlots) return false;
    DpbSurface &s = dpb_[dpbIdx];
    const uint32_t alignedW = align_up(w, 8u);
    const uint32_t alignedH = align_up(h, 8u);
    const uint32_t bps = is10Bit ? 2u : 1u;
    const uint32_t pitch = align_up(alignedW * bps, 128u);
    const uint32_t yHAligned = align_up(alignedH, 64u);
    const uint32_t uvHAligned = align_up(alignedH / 2u, 32u);
    const size_t totalBytes = static_cast<size_t>(pitch) * (yHAligned + uvHAligned);

    if (s.buf.res && s.pitch == pitch && s.yHAligned == yHAligned && s.is10Bit == is10Bit && s.buf.bytes >= totalBytes) {
        s.w = w;
        s.h = h;
        return true;
    }

    if (!allocGpuBuf(totalBytes, s.buf)) {
        s = {};
        return false;
    }
    s.w = w;
    s.h = h;
    s.pitch = pitch;
    s.yHAligned = yHAligned;
    s.is10Bit = is10Bit;
    return true;
}

bool Gen12Vp9Decoder::init(io_service_t accelService, uint32_t initWidth, uint32_t initHeight) {
    std::lock_guard<std::mutex> lk(mu_);
    if (initialized_) return true;
    if (!loadIOAccel()) {
        os_log_error(OS_LOG_DEFAULT, "[XeVP9] loadIOAccel failed");
        return false;
    }

    if (accelService != IO_OBJECT_NULL) {
        IOObjectRetain(accelService);
        svc_ = accelService;
    } else {
        svc_ = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IntelAccelerator"));
    }
    if (svc_ == IO_OBJECT_NULL) {
        os_log_error(OS_LOG_DEFAULT, "[XeVP9] IntelAccelerator service not found");
        return false;
    }

    dev_ = api_.DeviceCreateWithAPIProperty(svc_, "GVA");
    if (!dev_) {
        os_log_error(OS_LOG_DEFAULT, "[XeVP9] DeviceCreateWithAPIProperty failed");
        shutdown();
        return false;
    }
    shared_ = api_.SharedCreate(dev_);
    if (!shared_) {
        os_log_error(OS_LOG_DEFAULT, "[XeVP9] SharedCreate failed");
        shutdown();
        return false;
    }
    ctx_ = api_.ContextCreate(shared_, 0x101); // IGAccelVideoContextMedia (VCS0)
    if (!ctx_) {
        os_log_error(OS_LOG_DEFAULT, "[XeVP9] ContextCreate(0x101) failed");
        shutdown();
        return false;
    }

    api_.VideoContextGetSidebandBuffer(ctx_, &sbPtr_, &sbSize_);
    uint32_t submitFlags = 0, submitErr = 0;
    int sr = api_.VideoContextSubmitDataBuffers(ctx_, 0, &submitFlags, &submitErr);
    if (sr != 0) {
        os_log_error(OS_LOG_DEFAULT, "[XeVP9] Initial SubmitDataBuffers failed sr=0x%x err=0x%x", sr, submitErr);
        shutdown();
        return false;
    }
    void *fencePtr = nullptr, *fenceRes = nullptr;
    size_t fenceSize = 0, fenceTotal = 0;
    api_.VideoContextGetFenceBuffer(ctx_, &fencePtr, &fenceSize, &fenceRes, &fenceTotal);

    uint32_t w = (initWidth >= 64u && initWidth <= 8192u) ? initWidth : 1920u;
    uint32_t h = (initHeight >= 64u && initHeight <= 8192u) ? initHeight : 1080u;
    if (!ensureAuxBuffers(w, h)) {
        os_log_error(OS_LOG_DEFAULT, "[XeVP9] ensureAuxBuffers(%u,%u) failed", w, h);
        shutdown();
        return false;
    }

    memset(&probState_, 0, sizeof(probState_));
    prevKey_ = 1;
    prevIntra_ = 0;
    prevShow_ = 1;
    prevW_ = 0;
    prevH_ = 0;
    mvCur_ = 0;
    seq_ = 0;
    frameCounter_ = 0;
    wedged_ = false;
    initialized_ = true;

    if (debugLog_) {
        fprintf(stderr, "[Gen12VP9] init OK: %ux%u (aux %ux%u SBs)\n", initWidth, initHeight, auxWsb_, auxHsb_);
    }
    os_log(OS_LOG_DEFAULT, "[XeVP9] init OK: %ux%u", initWidth, initHeight);
    return true;
}

void Gen12Vp9Decoder::shutdown() {
    freeAuxBuffers();
    if (ctx_) { api_.VideoContextRelease(ctx_); ctx_ = nullptr; }
    if (shared_) { api_.SharedRelease(shared_); shared_ = nullptr; }
    if (dev_) { api_.DeviceRelease(dev_); dev_ = nullptr; }
    if (svc_ != IO_OBJECT_NULL) { IOObjectRelease(svc_); svc_ = IO_OBJECT_NULL; }
    sbPtr_ = nullptr;
    sbSize_ = 0;
    initialized_ = false;
}

int Gen12Vp9Decoder::parseAppleGvaBlock(const uint8_t *q, Vp9PicParams &p,
                                        const uint8_t **outFrameBytes, IOSurfaceRef *outSurface) {
    if (!q) return -10;
    p = Vp9PicParams{};

    uint64_t bitsPtr = rd_u64(q, 0x00);
    if (outFrameBytes) *outFrameBytes = reinterpret_cast<const uint8_t *>(bitsPtr);
    if (outSurface) {
        uint64_t surfPtr = rd_u64(q, 0x1250);
        *outSurface = reinterpret_cast<IOSurfaceRef>(surfPtr);
    }

    p.frame_bytes = rd_u32(q, 0x08);
    p.first_part_size = rd_u16(q, 0x12);
    p.refresh = q[0x14];
    p.frame_type = q[0x15];
    p.show_frame = q[0x16];
    p.error_res = q[0x17];
    p.intra_only = q[0x18];
    p.reset_ctx = q[0x1d];
    for (int i = 0; i < 3; ++i) {
        p.ref_idx[i] = q[0x1e + i] & 7u;
        p.sign_bias[i] = q[0x22 + i];
    }
    p.allow_hp = q[0x25];
    p.interp_filter = q[0x26];
    p.refresh_ctx = q[0x27];
    p.frame_parallel = q[0x28];
    p.ctx_idx = q[0x29] & 3u;
    p.filter_level = q[0x2a];
    p.sharpness = q[0x2b];
    p.mrd_enabled = q[0x2c];
    for (int i = 0; i < 4; ++i) p.ref_deltas[i] = static_cast<int8_t>(q[0x32 + i]);
    for (int i = 0; i < 2; ++i) p.mode_deltas[i] = static_cast<int8_t>(q[0x38 + i]);
    p.base_q = q[0x3a];
    p.dq_ydc = static_cast<int8_t>(q[0x3b]);
    p.dq_uvdc = static_cast<int8_t>(q[0x3c]);
    p.dq_uvac = static_cast<int8_t>(q[0x3d]);

    p.seg_enabled = q[0x3e];
    p.seg_update_map = q[0x3f];
    memcpy(p.seg_tree, q + 0x40, 7);
    p.seg_temporal = q[0x47];
    memcpy(p.seg_pred, q + 0x48, 3);
    p.seg_update_data = q[0x4b];
    p.seg_abs = q[0x4c];
    for (int s = 0; s < 8; ++s) {
        for (int f = 0; f < 4; ++f) {
            p.seg_en[s][f] = q[0xbd + 4 * s + f];
            p.seg_data[s][f] = static_cast<int16_t>(rd_u16(q, 0xde + 8 * s + 2 * f));
        }
    }

    p.profile = q[0x58];
    p.bit_depth = q[0x59];
    if (!p.bit_depth) p.bit_depth = (p.profile >= 2) ? 10 : 8;
    if (!((p.profile == 0 && p.bit_depth == 8) || (p.profile == 2 && p.bit_depth == 10))) return -3;

    p.log2_cols = static_cast<uint8_t>(rd_u32(q, 0x50));
    p.log2_rows = static_cast<uint8_t>(rd_u32(q, 0x54));
    p.w = rd_u32(q, 0x5c);
    p.h = rd_u32(q, 0x60);
    for (int i = 0; i < 8; ++i) {
        p.ref_w[i] = rd_u32(q, 0x7c + 4 * i);
        p.ref_h[i] = rd_u32(q, 0x9c + 4 * i);
    }
    p.lossless = q[0xbc];

    const uint32_t tile0 = rd_u32(q, 0x130);
    const uint32_t ntiles = rd_u32(q, 0x128) * rd_u32(q, 0x12c);
    const uint32_t pref = (ntiles > 1) ? 4u : 0u;
    if (tile0 <= p.first_part_size + pref) return -1;
    p.uh_bytes = tile0 - p.first_part_size - pref;
    if (!p.w || !p.h || p.w > 8192u || p.h > 8192u || p.uh_bytes >= p.frame_bytes) return -2;
    return 0;
}

void Gen12Vp9Decoder::copyTileYToIOSurface(const DpbSurface &src, uint32_t frameW, uint32_t frameH, IOSurfaceRef dst) {
    if (!dst || !src.buf.ptr) return;
    if (IOSurfaceLock(dst, 0, nullptr) != kIOReturnSuccess) return;

    const OSType pixFmt = IOSurfaceGetPixelFormat(dst);
    const size_t planeCount = IOSurfaceGetPlaneCount(dst);
    const bool dstIs10Bit = (pixFmt == 0x78343230u /* 'x420' */ || pixFmt == 0x78343232u ||
                             pixFmt == 0x70343230u /* 'p420' */ || pixFmt == 0x78323066u /* 'x20f' */);

    if (planeCount >= 2) {
        uint8_t *yDst = static_cast<uint8_t *>(IOSurfaceGetBaseAddressOfPlane(dst, 0));
        uint8_t *uvDst = static_cast<uint8_t *>(IOSurfaceGetBaseAddressOfPlane(dst, 1));
        const size_t yStride = IOSurfaceGetBytesPerRowOfPlane(dst, 0);
        const size_t uvStride = IOSurfaceGetBytesPerRowOfPlane(dst, 1);
        const uint32_t yW = static_cast<uint32_t>(IOSurfaceGetWidthOfPlane(dst, 0));
        const uint32_t yH = static_cast<uint32_t>(IOSurfaceGetHeightOfPlane(dst, 0));
        const uint32_t uvW = static_cast<uint32_t>(IOSurfaceGetWidthOfPlane(dst, 1));
        const uint32_t uvH = static_cast<uint32_t>(IOSurfaceGetHeightOfPlane(dst, 1));

        const uint32_t copyYW = (frameW < yW) ? frameW : yW;
        const uint32_t copyYH = (frameH < yH) ? frameH : yH;
        const uint32_t copyUvW = (((frameW + 1u) >> 1) < uvW) ? ((frameW + 1u) >> 1) : uvW;
        const uint32_t copyUvH = (((frameH + 1u) >> 1) < uvH) ? ((frameH + 1u) >> 1) : uvH;

        const uint8_t *srcY = src.buf.ptr;
        const uint8_t *srcUV = src.buf.ptr + static_cast<size_t>(src.pitch) * src.yHAligned;

        if (!src.is10Bit && !dstIs10Bit) {
            copy_plane_tiley_to_linear(srcY, src.pitch, yDst, yStride, copyYW, copyYH);
            copy_plane_tiley_to_linear(srcUV, src.pitch, uvDst, uvStride, copyUvW * 2u, copyUvH);
        } else if (src.is10Bit && dstIs10Bit) {
            copy_plane_tiley_to_linear(srcY, src.pitch, yDst, yStride, copyYW * 2u, copyYH);
            copy_plane_tiley_to_linear(srcUV, src.pitch, uvDst, uvStride, copyUvW * 4u, copyUvH);
        } else if (src.is10Bit && !dstIs10Bit) {
            copy_plane_p010_tiley_to_nv12_linear(srcY, src.pitch, yDst, yStride, copyYW, copyYH);
            copy_plane_p010_tiley_to_nv12_linear(srcUV, src.pitch, uvDst, uvStride, copyUvW * 2u, copyUvH);
        } else {
            copy_plane_nv12_tiley_to_p010_linear(srcY, src.pitch, yDst, yStride, copyYW, copyYH);
            copy_plane_nv12_tiley_to_p010_linear(srcUV, src.pitch, uvDst, uvStride, copyUvW * 2u, copyUvH);
        }
    }

    IOSurfaceUnlock(dst, 0, nullptr);
}

AVDErr Gen12Vp9Decoder::decodeAppleGvaBlock(const uint8_t *block) {
    Vp9PicParams pic;
    const uint8_t *frameBytes = nullptr;
    IOSurfaceRef outSurface = nullptr;
    int pr = parseAppleGvaBlock(block, pic, &frameBytes, &outSurface);
    if (pr != 0 || !frameBytes) {
        os_log_error(OS_LOG_DEFAULT, "[XeVP9] parseAppleGvaBlock failed err=%d bits=%{public}p", pr, frameBytes);
        return kAVDErrInvalidParam;
    }
    return decodeFrame(pic, frameBytes, outSurface);
}

AVDErr Gen12Vp9Decoder::decodeFrame(const Vp9PicParams &inPic, const uint8_t *frameBytes, IOSurfaceRef outSurface) {
    std::lock_guard<std::mutex> lk(mu_);
    if (!initialized_ || !frameBytes) return kAVDErrInvalidParam;
    if (wedged_) return kAVDErrDriverError;

    Vp9PicParams p = inPic;
    if (!p.w || !p.h || p.w > 8192u || p.h > 8192u || !p.frame_bytes || p.uh_bytes >= p.frame_bytes) {
        return kAVDErrInvalidParam;
    }

    const bool is10Bit = (p.bit_depth > 8);
    const bool inter = (p.frame_type != 0 && p.intra_only == 0);

    // Ensure aux buffers & bitstream buffer fit this frame
    if (!ensureAuxBuffers(p.w, p.h)) return kAVDErrNoMemory;
    if (!ensureBitstreamBuf(p.frame_bytes)) return kAVDErrNoMemory;

    // Preserve pre-update reference slot dimensions
    for (int i = 0; i < 8; ++i) {
        if (slotW_[i] && slotH_[i]) {
            p.ref_w[i] = slotW_[i];
            p.ref_h[i] = slotH_[i];
        }
    }

    // Pick a free DPB surface not currently pinned by any of the 8 VP9 reference slots
    bool dpbInUse[kNumDpbSlots] = {};
    for (int i = 0; i < 8; ++i) {
        if (vp9SlotToDpb_[i] >= 0 && vp9SlotToDpb_[i] < kNumDpbSlots) {
            dpbInUse[vp9SlotToDpb_[i]] = true;
        }
    }
    int outDpbIdx = -1;
    for (int i = 0; i < kNumDpbSlots; ++i) {
        if (!dpbInUse[i]) {
            outDpbIdx = i;
            break;
        }
    }
    if (outDpbIdx < 0) outDpbIdx = 0; // unreachable with 9 buffers and 8 slots

    if (!ensureDpbSurface(outDpbIdx, p.w, p.h, is10Bit)) return kAVDErrNoMemory;
    const DpbSurface &outSurf = dpb_[outDpbIdx];

    // Resolve the 3 reference DPB surfaces (LAST, GOLDEN, ALTREF)
    int refDpb[3] = {outDpbIdx, outDpbIdx, outDpbIdx};
    if (inter) {
        for (int i = 0; i < 3; ++i) {
            int d = vp9SlotToDpb_[p.ref_idx[i] & 7u];
            if (d >= 0 && d < kNumDpbSlots && dpb_[d].buf.res) {
                refDpb[i] = d;
            } else {
                refDpb[i] = outDpbIdx;
            }
        }
    }

    // Copy frame bitstream to GPU-mapped buffer (with 64-byte zero tail padding)
    memcpy(bsBuf_.ptr, frameBytes, p.frame_bytes);
    size_t padLen = (bsBuf_.bytes - p.frame_bytes >= 64u) ? 64u : (bsBuf_.bytes - p.frame_bytes);
    if (padLen > 0) memset(bsBuf_.ptr + p.frame_bytes, 0, padLen);

    // Update VP9 probability tables & segment ID buffer (CPU side, Codechal state machine)
    Vp9ProbQuadroIn pq = {};
    pq.frame_type = p.frame_type;
    pq.intra_only = p.intra_only;
    pq.error_res = p.error_res;
    pq.reset_frame_context = p.reset_ctx;
    pq.frame_context_idx = p.ctx_idx;
    pq.is_scaling = (p.w != prevW_ || p.h != prevH_) ? 1u : 0u;
    pq.seg_enabled = p.seg_enabled;
    pq.seg_update_map = p.seg_update_map;
    memcpy(pq.seg_tree, p.seg_tree, 7);
    memcpy(pq.seg_pred, p.seg_pred, 3);

    uint8_t *probs[4] = {probBuf_[0].ptr, probBuf_[1].ptr, probBuf_[2].ptr, probBuf_[3].ptr};
    int probCtx = 0;
    int resetSeg = 0;
    vp9ProbQuadro(&probState_, &pq, probs, &probCtx, &resetSeg);
    if (resetSeg) {
        memset(segId_.ptr, 0, segId_.bytes);
    }
    if (inter) {
        mvCur_ = (mvCur_ + 1) & 1;
    }

    // Acquire VCS0 command buffer from IOAccelerator
    void *cmdRes = api_.VideoContextGetDataBufferResource(ctx_, 0);
    if (!cmdRes) return kAVDErrDriverError;
    uint32_t *cmdBase = static_cast<uint32_t *>(api_.ResourceGetDataBytes(cmdRes));
    size_t cmdBytes = api_.ResourceGetDataSize(cmdRes);
    void *cmdRo = nullptr;
    uint8_t *cmdCs = static_cast<uint8_t *>(api_.ResourceGetClientShared(cmdRes, &cmdRo));
    if (!cmdBase || !cmdCs || cmdBytes < 4096u) return kAVDErrDriverError;
    uint32_t cmdResId = 0;
    memcpy(&cmdResId, cmdCs + 0x100, sizeof(cmdResId));

    Vp9CmdBuilder cb;
    cb.base = cmdBase;
    cb.cap_dw = static_cast<uint32_t>(cmdBytes / 4u);
    cb.patches.reserve(48);

    using H = mhw_vdbox_hcp_g12_X;
    const int16_t *dcq = is10Bit ? dc_qlookup_10 : dc_qlookup;
    const int16_t *acq = is10Bit ? ac_qlookup_10 : ac_qlookup;

    // 1. Batch prologue
    cb.emit_dws(kBatchBegin, sizeof(kBatchBegin) / 4u);

    // 2. HCP_PIPE_MODE_SELECT (VP9 Decode)
    {
        H::HCP_PIPE_MODE_SELECT_CMD c;
        c.DW1.CodecSelect = c.CODEC_SELECT_DECODE;
        c.DW1.CodecStandardSelect = 1; // VP9
        c.DW2.MediaSoftResetCounterPer1000Clocks = c.MEDIA_SOFT_RESET_COUNTER_PER_1000_CLOCKS_DISABLE;
        cb.emit(c);
    }

    // 3. HCP_SURFACE_STATE for output (SurfaceId=0) and, on inter frames, LAST(2), GOLDEN(3), ALTREF(4)
    for (int i = 0; i < (inter ? 4 : 1); ++i) {
        const DpbSurface &s = (i == 0) ? outSurf : dpb_[refDpb[i - 1]];
        H::HCP_SURFACE_STATE_CMD c;
        c.DW1.SurfaceId = (i == 0) ? 0u : static_cast<uint32_t>(i + 1);
        c.DW1.SurfacePitchMinus1 = s.pitch - 1u;
        c.DW2.SurfaceFormat = s.is10Bit ? c.SURFACE_FORMAT_P010 : c.SURFACE_FORMAT_PLANAR4208;
        c.DW2.YOffsetForUCbInPixel = s.yHAligned;
        c.DW3.DefaultAlphaValue = 0;
        c.DW3.YOffsetForVCr = s.yHAligned;
        cb.emit(c);
    }

    // 4. HCP_PIPE_BUF_ADDR_STATE (all Type-0 64-bit GPU address patches)
    {
        H::HCP_PIPE_BUF_ADDR_STATE_CMD c;
        uint32_t *d = reinterpret_cast<uint32_t *>(&c);
        struct BufBind { uint32_t loc, id, mocs; bool esc; };
        const BufBind binds[] = {
            {1,  outSurf.buf.res_id,          kMocsImg, true},
            {4,  dblkLine_.res_id,            kMocsDf,  true},
            {7,  dblkTileLine_.res_id,        kMocsDf,  true},
            {10, dblkTileCol_.res_id,         kMocsDf,  true},
            {13, metaLine_.res_id,            kMocsImg, true},
            {16, metaTileLine_.res_id,        kMocsImg, true},
            {19, metaTileCol_.res_id,         kMocsImg, true},
            {31, inter ? mvTemp_[mvCur_].res_id : 0u, kMocsMv, true},
            {83, probBuf_[probCtx].res_id,    kMocsImg, true},
            {86, segId_.res_id,               kMocsImg, true},
            {89, hvdLine_.res_id,             kMocsDf,  true},
            {92, hvdTile_.res_id,             kMocsDf,  true},
        };
        for (const auto &b : binds) d[b.loc + 2] = b.mocs;
        d[53] = kMocsImg; // Reference pictures MOCS
        d[82] = kMocsMv;  // Collocated MV MOCS

        const uint32_t base = cb.emit(c);
        for (const auto &b : binds) {
            cb.patch(base + b.loc, b.id, 0u, b.esc);
        }
        for (int i = 0; i < 8; ++i) {
            uint32_t rid = (inter && i < 3) ? dpb_[refDpb[i]].buf.res_id : outSurf.buf.res_id;
            cb.patch(base + 37u + 2u * static_cast<uint32_t>(i), rid, 0u, false);
        }
        if (inter && !prevKey_ && !prevIntra_) {
            cb.patch(base + 66u, mvTemp_[mvCur_ ^ 1].res_id, 0u, false);
        }
    }

    // 5. HCP_IND_OBJ_BASE_ADDR_STATE (bitstream buffer base + upper bound)
    {
        H::HCP_IND_OBJ_BASE_ADDR_STATE_CMD c;
        uint32_t *d = reinterpret_cast<uint32_t *>(&c);
        d[3] = kMocsImg;
        const uint32_t base = cb.emit(c);
        cb.patch(base + 1u, bsBuf_.res_id, 0u, false);
        cb.patch(base + 4u, bsBuf_.res_id, static_cast<uint32_t>(bsBuf_.bytes), false);
    }

    // 6. HCP_VP9_SEGMENT_STATE (1 when segmentation off, 8 when on)
    for (int s = 0; s < (p.seg_enabled ? 8 : 1); ++s) {
        H::HCP_VP9_SEGMENT_STATE_CMD c;
        const bool seg = (p.seg_enabled != 0);
        int lvl = p.filter_level;
        int lseg = lvl;
        if (seg && p.seg_en[s][1]) {
            int delta = p.seg_data[s][1];
            lseg = clip6(p.seg_abs ? delta : (lvl + delta));
        }
        int f[4][2];
        if (!lvl) {
            for (auto &x : f) x[0] = x[1] = 0;
        } else if (!p.mrd_enabled) {
            for (auto &x : f) x[0] = x[1] = lseg;
        } else {
            int sc = 1 << (lvl >> 5);
            f[0][0] = f[0][1] = clip6(lseg + p.ref_deltas[0] * sc);
            for (int j = 1; j < 4; ++j) {
                f[j][0] = clip6(lseg + p.ref_deltas[j] * sc + p.mode_deltas[0] * sc);
                f[j][1] = clip6(lseg + p.ref_deltas[j] * sc + p.mode_deltas[1] * sc);
            }
        }
        int q = p.base_q;
        if (seg && p.seg_en[s][0]) {
            int delta = p.seg_data[s][0];
            q = clipq(p.seg_abs ? delta : (q + delta));
        }
        c.DW1.SegmentId = static_cast<uint32_t>(s);
        if (seg) {
            c.DW2.SegmentSkipped = p.seg_en[s][3] ? 1u : 0u;
            c.DW2.SegmentReferenceEnabled = p.seg_en[s][2] ? 1u : 0u;
            c.DW2.SegmentReference = inter ? static_cast<uint32_t>(p.seg_data[s][2] & 3) : 0u;
        }
        c.DW3.Filterlevelref0Mode0 = f[0][0]; c.DW3.Filterlevelref0Mode1 = f[0][1];
        c.DW3.Filterlevelref1Mode0 = f[1][0]; c.DW3.Filterlevelref1Mode1 = f[1][1];
        c.DW4.Filterlevelref2Mode0 = f[2][0]; c.DW4.Filterlevelref2Mode1 = f[2][1];
        c.DW4.Filterlevelref3Mode0 = f[3][0]; c.DW4.Filterlevelref3Mode1 = f[3][1];
        c.DW5.LumaDcQuantScaleDecodeModeOnly   = static_cast<uint16_t>(dcq[clipq(q + p.dq_ydc)]);
        c.DW5.LumaAcQuantScaleDecodeModeOnly   = static_cast<uint16_t>(acq[clipq(q)]);
        c.DW6.ChromaDcQuantScaleDecodeModeOnly = static_cast<uint16_t>(dcq[clipq(q + p.dq_uvdc)]);
        c.DW6.ChromaAcQuantScaleDecodeModeOnly = static_cast<uint16_t>(acq[clipq(q + p.dq_uvac)]);
        cb.emit(c);
    }

    // 7. HCP_VP9_PIC_STATE (12 dwords in decode mode)
    {
        H::HCP_VP9_PIC_STATE_CMD c;
        c.DW0.DwordLength = 12u - 2u;
        c.DW1.FrameWidthInPixelsMinus1 = align_up(p.w, 8u) - 1u;
        c.DW1.FrameHeightInPixelsMinus1 = align_up(p.h, 8u) - 1u;
        c.DW2.FrameType = p.frame_type;
        c.DW2.AdaptProbabilitiesFlag = (!p.error_res && !p.frame_parallel) ? 1u : 0u;
        c.DW2.IntraonlyFlag = p.intra_only;
        c.DW2.RefreshFrameContext = p.refresh_ctx;
        c.DW2.ErrorResilientMode = p.error_res;
        c.DW2.FrameParallelDecodingMode = p.frame_parallel;
        c.DW2.FilterLevel = p.filter_level;
        c.DW2.SharpnessLevel = p.sharpness;
        c.DW2.SegmentationEnabled = p.seg_enabled;
        c.DW2.SegmentationUpdateMap = (p.seg_enabled && p.seg_update_map) ? 1u : 0u;
        c.DW2.SegmentIdStreamoutEnable = c.DW2.SegmentationUpdateMap;
        c.DW2.LosslessMode = p.lossless;
        c.DW3.Log2TileRow = p.log2_rows;
        c.DW3.Log2TileColumn = p.log2_cols;
        c.DW3.ChromaSamplingFormat = 0; // 4:2:0
        c.DW3.Bitdepthminus8 = p.bit_depth - 8u;
        c.DW3.ProfileLevel = p.profile;
        c.DW10.UncompressedHeaderLengthInBytes70 = p.uh_bytes;
        c.DW10.FirstPartitionSizeInBytes150 = p.first_part_size;

        if (inter) {
            constexpr uint32_t S = 1u << 14;
            uint32_t lw = p.ref_w[p.ref_idx[0]] ? p.ref_w[p.ref_idx[0]] : p.w;
            uint32_t lh = p.ref_h[p.ref_idx[0]] ? p.ref_h[p.ref_idx[0]] : p.h;
            uint32_t gw = p.ref_w[p.ref_idx[1]] ? p.ref_w[p.ref_idx[1]] : p.w;
            uint32_t gh = p.ref_h[p.ref_idx[1]] ? p.ref_h[p.ref_idx[1]] : p.h;
            uint32_t aw = p.ref_w[p.ref_idx[2]] ? p.ref_w[p.ref_idx[2]] : p.w;
            uint32_t ah = p.ref_h[p.ref_idx[2]] ? p.ref_h[p.ref_idx[2]] : p.h;
            const bool scaling = !(p.w == prevW_ && p.h == prevH_);
            c.DW2.AllowHiPrecisionMv = p.allow_hp;
            c.DW2.McompFilterType = p.interp_filter;
            c.DW2.RefFrameSignBias02 = p.sign_bias[0] | (p.sign_bias[1] << 1) | (p.sign_bias[2] << 2);
            c.DW2.LastFrameType = prevKey_ ? 0u : 1u;
            c.DW2.UsePrevInFindMvReferences = (p.error_res || prevKey_ || prevIntra_ || !prevShow_ || scaling) ? 0u : 1u;
            c.DW2.SegmentationTemporalUpdate = (c.DW2.SegmentationUpdateMap && p.seg_temporal) ? 1u : 0u;
            c.DW2.SegmentIdStreaminEnable = (p.error_res || !p.seg_enabled || scaling) ? 0u : 1u;
            c.DW4.HorizontalScaleFactorForLast   = (lw * S) / p.w;
            c.DW4.VerticalScaleFactorForLast     = (lh * S) / p.h;
            c.DW5.HorizontalScaleFactorForGolden = (gw * S) / p.w;
            c.DW5.VerticalScaleFactorForGolden   = (gh * S) / p.h;
            c.DW6.HorizontalScaleFactorForAltref = (aw * S) / p.w;
            c.DW6.VerticalScaleFactorForAltref   = (ah * S) / p.h;
            c.DW7.LastFrameWidthInPixelsMinus1    = lw - 1u;
            c.DW7.LastFrameHieghtInPixelsMinus1   = lh - 1u;
            c.DW8.GoldenFrameWidthInPixelsMinus1  = gw - 1u;
            c.DW8.GoldenFrameHieghtInPixelsMinus1 = gh - 1u;
            c.DW9.AltrefFrameWidthInPixelsMinus1  = aw - 1u;
            c.DW9.AltrefFrameHieghtInPixelsMinus1 = ah - 1u;
        }
        cb.emit_dws(reinterpret_cast<const uint32_t *>(&c), 12u);
    }

    // 8. HCP_BSD_OBJECT
    {
        H::HCP_BSD_OBJECT_CMD c;
        c.DW1.IndirectBsdDataLength = p.frame_bytes - p.uh_bytes;
        c.DW2.IndirectDataStartAddress = p.uh_bytes;
        cb.emit(c);
    }

    // 9. Flush + MI_STORE_DATA_IMM sentinel + Batch End
    cb.emit_dws(kBatchMidEnd, sizeof(kBatchMidEnd) / 4u);

    const uint32_t nextSeq = seq_ + 1u;
    volatile uint32_t *st32 = reinterpret_cast<volatile uint32_t *>(statusBuf_.ptr);
    st32[0] = 0u;
    {
        const uint32_t base = cb.dw;
        cb.dw_emit(0x10000002u); // MI_STORE_DATA_IMM (PPGTT)
        cb.dw_emit(0u);
        cb.dw_emit(0u);
        cb.dw_emit(nextSeq);
        cb.patch(base + 1u, statusBuf_.res_id, 0u, true);
    }

    cb.emit_dws(kBatchEnd, sizeof(kBatchEnd) / 4u);
    if (cb.dw & 1u) cb.dw_emit(0u);
    cb.dw_emit(0u);
    cb.dw_emit(0u);

    if (cb.dw > cb.cap_dw) return kAVDErrNoMemory;

    // 10. Build IOAccelerator Sideband & Submit to VCS0
    const uint32_t fenceSlot = static_cast<uint32_t>((frameCounter_ % 60u) + 1u);
    ++frameCounter_;

    uint32_t *sb = static_cast<uint32_t *>(sbPtr_);
    uint32_t idx = 4;
    sb[idx++] = 0x00020100u; sb[idx++] = 0;
    sb[idx++] = 0x00030000u; sb[idx++] = 0; sb[idx++] = cmdResId;
    const uint32_t ptokDws = 2u + 1u + static_cast<uint32_t>(cb.patches.size()) * 5u + 1u;
    sb[idx++] = (ptokDws << 16) | 0x8200u; sb[idx++] = 0; sb[idx++] = 0;
    for (const auto &pt : cb.patches) {
        sb[idx++] = 1u | ((pt.is_write ? 1u : 0u) << 4) | (pt.cmd_dw << 5);
        sb[idx++] = pt.res_id & 0xFFFFu;
        sb[idx++] = pt.offset;
        sb[idx++] = 0u;
        sb[idx++] = 0u;
    }
    sb[idx++] = 0u;
    sb[idx++] = 0x00038000u; sb[idx++] = 0; sb[idx++] = fenceSlot;
    sb[idx++] = 0x00000200u; sb[idx++] = cb.dw;
    sb[2] = idx - 4u;

    api_.VideoContextSetDataBufferClassUsedBytes(ctx_, 0, cb.dw * 4u);
    uint32_t submitFlags = 0, submitErr = 0;
    int kr = api_.VideoContextSubmitDataBuffers(ctx_, 0, &submitFlags, &submitErr);
    if (kr != 0 || submitErr != 0) {
        os_log_error(OS_LOG_DEFAULT, "[XeVP9] Submit failed kr=0x%x err=0x%x cbDw=%u patches=%zu",
                     kr, submitErr, cb.dw, cb.patches.size());
        return kAVDErrDriverError;
    }
    int fk = api_.VideoContextFinishFenceEvent(ctx_, fenceSlot);
    if (fk != 0) {
        os_log_error(OS_LOG_DEFAULT, "[XeVP9] FinishFence failed fk=0x%x slot=%u", fk, fenceSlot);
        wedged_ = true;
        return kAVDErrDriverError;
    }

    // Coherency sync for sentinel, adapted probabilities, and decoded picture
    api_.ResourceFinishSysMem(statusBuf_.res, 0);
    api_.ResourceFinishSysMem(probBuf_[probCtx].res, 0);
    api_.ResourceFinishSysMem(outSurf.buf.res, 0);

    if (st32[0] != nextSeq) {
        os_log_error(OS_LOG_DEFAULT, "[XeVP9] F%llu sentinel mismatch got=%u want=%u",
                     static_cast<unsigned long long>(frameCounter_), st32[0], nextSeq);
        wedged_ = true;
        return kAVDErrDriverError;
    }
    seq_ = nextSeq;

    // 11. Update VP9 DPB reference slots & inter-frame state
    prevKey_ = (p.frame_type == 0) ? 1u : 0u;
    prevIntra_ = p.intra_only;
    prevShow_ = p.show_frame;
    prevW_ = p.w;
    prevH_ = p.h;
    const uint8_t rf = p.frame_type ? p.refresh : 0xFFu;
    for (int i = 0; i < 8; ++i) {
        if ((rf >> i) & 1u) {
            vp9SlotToDpb_[i] = outDpbIdx;
            slotW_[i] = p.w;
            slotH_[i] = p.h;
        }
    }

    // 12. Detile decoded frame into caller's output IOSurface
    if (outSurface) {
        copyTileYToIOSurface(outSurf, p.w, p.h, outSurface);
    }

    if (debugLog_ && (frameCounter_ <= 5 || frameCounter_ % 120 == 0)) {
        fprintf(stderr, "[Gen12VP9] Frame #%llu %ux%u p%u/%ub %s dpb=%d probCtx=%d (%u B, %u dw) OK\n",
                static_cast<unsigned long long>(frameCounter_), p.w, p.h, p.profile, p.bit_depth,
                inter ? "INTER" : "KEY", outDpbIdx, probCtx, p.frame_bytes, cb.dw);
    }
    return kAVDErrSuccess;
}
