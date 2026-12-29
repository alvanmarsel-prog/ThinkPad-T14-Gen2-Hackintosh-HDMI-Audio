#pragma once

#include <IOKit/IOKitLib.h>
#include <IOSurface/IOSurface.h>
#include <stddef.h>
#include <stdint.h>

#include <mutex>
#include <vector>

#include "avd_hevc_abi.hpp"
#include "vp9prob.h"

// Parsed VP9 frame parameters (from AppleGVA VP9 decode block or standalone test harness)
struct Vp9PicParams {
    uint32_t w = 0, h = 0;
    uint8_t frame_type = 0, show_frame = 1, error_res = 0, intra_only = 0, reset_ctx = 0;
    uint8_t ref_idx[3] = {0, 0, 0};       // LAST, GOLDEN, ALTREF
    uint8_t sign_bias[3] = {0, 0, 0};
    uint8_t allow_hp = 0, interp_filter = 0, refresh_ctx = 0, frame_parallel = 0, ctx_idx = 0;
    uint8_t filter_level = 0, sharpness = 0, mrd_enabled = 0;
    int8_t ref_deltas[4] = {0, 0, 0, 0};
    int8_t mode_deltas[2] = {0, 0};
    uint8_t base_q = 0;
    int8_t dq_ydc = 0, dq_uvdc = 0, dq_uvac = 0;
    uint8_t lossless = 0;
    uint8_t seg_enabled = 0, seg_update_map = 0, seg_temporal = 0, seg_update_data = 0, seg_abs = 0;
    uint8_t seg_tree[7] = {255, 255, 255, 255, 255, 255, 255};
    uint8_t seg_pred[3] = {255, 255, 255};
    uint8_t seg_en[8][4] = {};            // 0=quant, 1=filter, 2=ref, 3=skip
    int16_t seg_data[8][4] = {};
    uint8_t log2_cols = 0, log2_rows = 0;
    uint32_t uh_bytes = 0, first_part_size = 0, frame_bytes = 0;
    uint32_t ref_w[8] = {}, ref_h[8] = {};
    uint8_t refresh = 0xFF;
    uint8_t profile = 0, bit_depth = 8;   // profile 0 (8-bit NV12) or profile 2 (10-bit P010)
};

// Standalone Gen12 (Tiger Lake / Ice Lake+ HCP) VP9 8-bit & 10-bit Hardware Decoder.
// Uses direct IOAccelerator VCS0 submission with private Tile-Y DPB buffers — zero
// private offsets into AppleIntelTGLGraphicsVADriver.
class Gen12Vp9Decoder {
public:
    Gen12Vp9Decoder();
    ~Gen12Vp9Decoder();

    bool init(io_service_t accelService, uint32_t initWidth, uint32_t initHeight);
    void shutdown();

    // Entry point from AppleGVA ScheduleCommandList (cmd->paramPtr)
    AVDErr decodeAppleGvaBlock(const uint8_t *block);

    // Direct entry point for standalone verification harnesses (raw VP9 frame + parsed header)
    AVDErr decodeFrame(const Vp9PicParams &inPic, const uint8_t *frameBytes, IOSurfaceRef outSurface);

    static int parseAppleGvaBlock(const uint8_t *q, Vp9PicParams &p,
                                  const uint8_t **outFrameBytes, IOSurfaceRef *outSurface);

private:
    struct GpuBuf {
        void *res = nullptr;
        uint8_t *ptr = nullptr;
        size_t bytes = 0;
        uint32_t res_id = 0;
    };

    struct DpbSurface {
        GpuBuf buf;
        uint32_t w = 0;
        uint32_t h = 0;
        uint32_t pitch = 0;
        uint32_t yHAligned = 0;
        bool is10Bit = false;
    };

    struct IOAccelAPI {
        void *(*DeviceCreateWithAPIProperty)(io_service_t, const char *) = nullptr;
        void  (*DeviceRelease)(void *) = nullptr;
        void *(*SharedCreate)(void *) = nullptr;
        void  (*SharedRelease)(void *) = nullptr;
        void *(*ContextCreate)(void *, uint32_t) = nullptr;
        void  (*VideoContextRelease)(void *) = nullptr;
        void  (*VideoContextGetSidebandBuffer)(void *, void **, size_t *) = nullptr;
        void  (*VideoContextGetFenceBuffer)(void *, void **, size_t *, void **, size_t *) = nullptr;
        int   (*VideoContextSubmitDataBuffers)(void *, uint32_t, uint32_t *, uint32_t *) = nullptr;
        void *(*VideoContextGetDataBufferResource)(void *, uint32_t) = nullptr;
        void  (*VideoContextSetDataBufferClassUsedBytes)(void *, uint32_t, uint32_t) = nullptr;
        int   (*VideoContextFinishFenceEvent)(void *, uint32_t) = nullptr;
        void *(*ResourceCreate)(void *, const void *, size_t) = nullptr;
        void  (*ResourceRelease)(void *) = nullptr;
        void *(*ResourceGetDataBytes)(void *) = nullptr;
        size_t (*ResourceGetDataSize)(void *) = nullptr;
        void *(*ResourceGetClientShared)(void *, void **) = nullptr;
        int   (*ResourceFinishSysMem)(void *, uint32_t) = nullptr;
    };

    bool loadIOAccel();
    bool allocGpuBuf(size_t reqBytes, GpuBuf &out);
    void releaseGpuBuf(GpuBuf &b);
    bool ensureAuxBuffers(uint32_t w, uint32_t h);
    void freeAuxBuffers();
    bool ensureDpbSurface(int dpbIdx, uint32_t w, uint32_t h, bool is10Bit);
    bool ensureBitstreamBuf(size_t reqBytes);
    void copyTileYToIOSurface(const DpbSurface &src, uint32_t frameW, uint32_t frameH, IOSurfaceRef dst);

    std::mutex mu_;
    bool initialized_ = false;
    bool debugLog_ = false;
    bool wedged_ = false;

    IOAccelAPI api_;
    io_service_t svc_ = IO_OBJECT_NULL;
    void *dev_ = nullptr;
    void *shared_ = nullptr;
    void *ctx_ = nullptr;
    void *sbPtr_ = nullptr;
    size_t sbSize_ = 0;

    // Max superblock grid allocated for auxiliary HCP buffers
    uint32_t auxWsb_ = 0;
    uint32_t auxHsb_ = 0;

    GpuBuf dblkLine_;
    GpuBuf dblkTileLine_;
    GpuBuf dblkTileCol_;
    GpuBuf metaLine_;
    GpuBuf metaTileLine_;
    GpuBuf metaTileCol_;
    GpuBuf hvdLine_;
    GpuBuf hvdTile_;
    GpuBuf segId_;
    GpuBuf mvTemp_[2];
    GpuBuf probBuf_[4];
    GpuBuf statusBuf_;
    GpuBuf bsBuf_;

    // 9 Tile-Y DPB buffers (8 VP9 architectural slots + 1 guaranteed free output slot)
    static constexpr int kNumDpbSlots = 9;
    DpbSurface dpb_[kNumDpbSlots];
    int vp9SlotToDpb_[8] = {-1, -1, -1, -1, -1, -1, -1, -1};
    uint32_t slotW_[8] = {};
    uint32_t slotH_[8] = {};

    // Inter-frame state
    Vp9ProbEst probState_ = {};
    uint8_t prevKey_ = 1;
    uint8_t prevIntra_ = 0;
    uint8_t prevShow_ = 1;
    uint32_t prevW_ = 0;
    uint32_t prevH_ = 0;
    int mvCur_ = 0;
    uint32_t seq_ = 0;
    uint64_t frameCounter_ = 0;
};
