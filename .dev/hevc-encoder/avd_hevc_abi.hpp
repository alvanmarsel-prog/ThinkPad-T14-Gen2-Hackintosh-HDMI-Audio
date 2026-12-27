#pragma once

#include <IOKit/IOKitLib.h>
#include <IOSurface/IOSurface.h>
#include <stddef.h>
#include <stdint.h>

// ============================================================================
// Verified macOS 26.7.3 Tahoe AVD (Apple Video Decoder/Encoder) ABI
// Cross-verified against:
//   - /System/Library/Video/Plug-Ins/AppleGVAHEVCEncoder.bundle
//   - /System/Library/Extensions/AppleIntelICLGraphicsVADriver.bundle
//   - /Library/GPUBundles/AppleIntelTGLGraphicsVADriver.bundle
// ============================================================================

using AVDErr = int32_t;

static constexpr AVDErr kAVDErrSuccess          = 0;
static constexpr AVDErr kAVDErrGeneric          = 1;
static constexpr AVDErr kAVDErrNotFound         = 4;
static constexpr AVDErr kAVDErrInvalidParam     = 5;
static constexpr AVDErr kAVDErrNoMemory         = 7;
static constexpr AVDErr kAVDErrDriverError      = 9;

// AVD Function Types & Capability Masks
static constexpr uint32_t kAVDFuncTypeDecode        = 0x01;
static constexpr uint64_t kAVDCapHEVCDecode         = 0x0800;
static constexpr uint64_t kAVDCapVP9Decode          = 0x1000;
static constexpr uint32_t kAVDFuncTypeEncode        = 0x20;
static constexpr uint64_t kAVDCapHEVCEncodeVME      = 0x1000;
static constexpr uint64_t kAVDCapHEVCEncodeVDEnc    = 0x2000;
static constexpr uint32_t kAVDEngineVCS             = 0x3e9;
static constexpr uint32_t kAVDEngineVECS            = 0x3ea;
static constexpr uint32_t kAVDEngineRCS             = 0x3eb;

// AVD Parameter IDs for kAVDPictureEncodeHEVC_VDENC
static constexpr uint32_t kAVDParamHEVCTargetUsage  = 1; // SetParam: uint32_t (1..7)
static constexpr uint32_t kAVDParamHEVCMaxLCUSize   = 2; // GetParam: uint32_t (64)
static constexpr uint32_t kAVDParamHEVCRoiRect      = 4; // SetParam: uint32_t[5] { enable, x, y, w, h }
static constexpr uint32_t kAVDParamHEVCFrameRate    = 5; // SetParam: uint32_t[2] { num, den }

// ----------------------------------------------------------------------------
// AVD_CreateAVDAccelerator structures
// ----------------------------------------------------------------------------
struct AVD_InitInfo {
    uint32_t reserved0;
    uint32_t pad0;
    io_service_t *servicePtr;
    uint32_t gpuMask;
    uint32_t pad1;
    uint8_t reserved[16];
};
static_assert(sizeof(AVD_InitInfo) == 0x28, "AVD_InitInfo must be 0x28 bytes");

#pragma pack(push, 1)
struct AVD_CapEntry {
    uint32_t funcType;        // +0x000
    uint32_t pad0;            // +0x004
    uint64_t capMask;         // +0x008
    uint32_t engineId;        // +0x010
    uint32_t unk14;           // +0x014
    uint32_t maxW;            // +0x018
    uint32_t maxH;            // +0x01c
    uint32_t minW;            // +0x020
    uint32_t minH;            // +0x024
    uint32_t numInFmts;       // +0x028
    uint64_t inFmts[64];      // +0x02c..+0x22b (low32=fourcc, high32=flags)
    uint32_t numOutFmts;      // +0x22c
    uint64_t outFmts[64];     // +0x230..+0x42f
    AVD_CapEntry *chained;    // +0x430
};
#pragma pack(pop)
static_assert(offsetof(AVD_CapEntry, numInFmts) == 0x28, "numInFmts offset");
static_assert(offsetof(AVD_CapEntry, inFmts) == 0x2c, "inFmts offset");
static_assert(offsetof(AVD_CapEntry, numOutFmts) == 0x22c, "numOutFmts offset");
static_assert(offsetof(AVD_CapEntry, outFmts) == 0x230, "outFmts offset");
static_assert(offsetof(AVD_CapEntry, chained) == 0x430, "chained offset");

struct AVD_Caps {
    uint32_t unk0[4];         // +0x00
    uint32_t count;           // +0x10
    uint32_t pad0;            // +0x14
    AVD_CapEntry **entries;   // +0x18
};
static_assert(offsetof(AVD_Caps, count) == 0x10, "AVD_Caps::count");
static_assert(offsetof(AVD_Caps, entries) == 0x18, "AVD_Caps::entries");

struct AVD_DeviceInfo {
    uint32_t rendererId;      // +0x00 (0x1080080)
    uint32_t flags;           // +0x04
    const AVD_Caps *caps;     // +0x08
    uint32_t verMajor;        // +0x10 (4)
    uint32_t verMinor;        // +0x14 (9)
    uint32_t unk18;           // +0x18 (0)
    char driverName[16];      // +0x1c ("IntelGVADriver ")
    uint8_t reserved[0x128 - 0x2c];
};
static_assert(sizeof(AVD_DeviceInfo) == 0x128, "AVD_DeviceInfo must be 0x128 bytes");

// ----------------------------------------------------------------------------
// Instance / Context / Buffer / Param / Command structures
// ----------------------------------------------------------------------------
struct AVD_Accelerator;

struct AVD_CreateInstanceInfo {
    int32_t gpuIndex;         // +0x00 (-1)
    uint32_t pad0;            // +0x04
    AVD_Accelerator *acc;     // +0x08
};

struct AVD_ContextDesc {
    uint32_t funcType;        // +0x00
    uint32_t pad0;            // +0x04
    uint64_t capMask;         // +0x08
    uint32_t engineId;        // +0x10
    uint32_t flags;           // +0x14
    uint64_t workloadHint;    // +0x18 (w * h * fps)
    uint32_t width;           // +0x20
    uint32_t height;          // +0x24
    uint64_t inFmt;           // +0x28
    uint64_t outFmt;          // +0x30
    AVD_ContextDesc *chained; // +0x38
};
static_assert(sizeof(AVD_ContextDesc) == 0x40, "AVD_ContextDesc must be 0x40 bytes");

struct AVD_ContextReqList {
    uint32_t count;           // +0x00
    uint32_t pad0;            // +0x04
    AVD_ContextDesc **descs;  // +0x08
    void **outHandles;        // +0x10
};

struct AVD_CreateContextArg {
    AVD_ContextReqList *reqList; // +0x00
    const void *outCapsMarker;   // +0x08 (must be non-NULL on success!)
};

struct AVD_DestroyContextArg {
    uint32_t count;           // +0x00
    uint32_t pad0;            // +0x04
    void **handles;           // +0x08
};

struct AVD_BufferAllocReq {
    uint32_t poolId;          // +0x00 (0 or 5)
    uint32_t flags;           // +0x04 (0)
    uint32_t bufferSize;      // +0x08
    uint32_t format;          // +0x0c ('rawb' = 0x72617762)
    uint32_t memType;         // +0x10 (1)
    uint32_t bufferCount;     // +0x14
    void **outBufferPtrs;     // +0x18 (caller-allocated array of bufferCount void*)
};
static_assert(offsetof(AVD_BufferAllocReq, outBufferPtrs) == 0x18, "outBufferPtrs offset");

struct AVD_ParamItem {
    uint32_t funcType;        // +0x00
    uint32_t pad0;            // +0x04
    uint64_t capMask;         // +0x08
    uint32_t engineId;        // +0x10
    uint32_t pad1;            // +0x14
    void *ctxHandle;          // +0x18
    uint32_t paramId;         // +0x20
    uint32_t pad2;            // +0x24
    void *data;               // +0x28
};
static_assert(sizeof(AVD_ParamItem) == 0x30, "AVD_ParamItem must be 0x30 bytes");

struct AVD_ParamList {
    uint32_t count;           // +0x00
    uint32_t pad0;            // +0x04
    AVD_ParamItem *items;     // +0x08
};

struct AVD_Cmd {
    uint32_t funcType;        // +0x00
    uint32_t pad0;            // +0x04
    uint64_t capMask;         // +0x08
    uint32_t engineId;        // +0x10
    uint32_t pad1;            // +0x14
    void *ctxHandle;          // +0x18
    void *paramPtr;           // +0x20
    uint64_t reserved28;      // +0x28
    AVD_Cmd *chained;         // +0x30
};
static_assert(sizeof(AVD_Cmd) == 0x38, "AVD_Cmd must be 0x38 bytes");

struct AVD_CmdList {
    uint32_t count;           // +0x00
    uint32_t pad0;            // +0x04
    AVD_Cmd **cmds;           // +0x08
};

struct AVD_RefConList {
    uint32_t count;           // +0x00
    uint32_t pad0;            // +0x04
    void **refCons;           // +0x08
};

struct AVD_WaitEntry {
    void *refCon;             // +0x00
    uint32_t engineId;        // +0x08
    uint32_t blocking;        // +0x0c
    uint32_t status;          // +0x10 (1 = completed, 3 = timeout)
    uint32_t pad0;            // +0x14
};
static_assert(sizeof(AVD_WaitEntry) == 0x18, "AVD_WaitEntry must be 0x18 bytes");

struct AVD_WaitList {
    uint32_t count;           // +0x00
    uint32_t pad0;            // +0x04
    AVD_WaitEntry *entries;   // +0x08
};

// AVD_Accelerator vtable (0x88 bytes = driverCtx + 16 slots)
struct AVD_Accelerator {
    void *driverCtx;                                                                      // +0x00
    AVDErr (*CreateInstance)(void **outInst, const AVD_CreateInstanceInfo *info);         // +0x08
    AVDErr (*DestroyInstance)(void *inst);                                                // +0x10
    AVDErr (*CreateFunctionContexts)(void *inst, AVD_CreateContextArg *arg);              // +0x18
    AVDErr (*DestroyFunctionContexts)(void *inst, AVD_DestroyContextArg *arg);            // +0x20
    AVDErr (*QueryBufferAlignment)(void *inst, void *query);                              // +0x28
    AVDErr (*AllocateBuffer)(void *inst, AVD_BufferAllocReq *req);                        // +0x30
    AVDErr (*FreeBuffer)(void *inst, uint32_t poolId);                                    // +0x38
    AVDErr (*Slot40)(void *inst, void *arg);                                              // +0x40
    AVDErr (*Slot48)(void *inst, void *arg);                                              // +0x48
    AVDErr (*Slot50)(void *inst, void *arg);                                              // +0x50
    AVDErr (*ScheduleCommandList)(void *inst, AVD_CmdList *cmds, AVD_RefConList *refs);   // +0x58
    AVDErr (*WaitForCommandList)(void *inst, AVD_WaitList *waitList);                     // +0x60
    AVDErr (*SetParameter)(void *inst, AVD_ParamList *params);                            // +0x68
    AVDErr (*GetParameter)(void *inst, AVD_ParamList *params);                            // +0x70
    AVDErr (*Slot78)(void *inst, void *arg);                                              // +0x78
    AVDErr (*Slot80)(void *inst, void *arg);                                              // +0x80
};
static_assert(sizeof(AVD_Accelerator) == 0x88, "AVD_Accelerator must be 0x88 bytes");

// ----------------------------------------------------------------------------
// HEVC Encode Parameter Structures (0x3c8 bytes + Feedback 0x178 bytes)
// ----------------------------------------------------------------------------
struct AVD_HEVCPicture {
    int32_t frameIndex;       // +0x00 (0..15 DPB slot index)
    int32_t picOrderCnt;      // +0x04 (POC)
    int32_t markedAs;         // +0x08 (0=unused, 1=short-term ref, 2=long-term ref)
    uint32_t pad0;            // +0x0c
    IOSurfaceRef buffer;      // +0x10
};
static_assert(sizeof(AVD_HEVCPicture) == 0x18, "AVD_HEVCPicture must be 0x18 bytes");

struct AVD_HEVCNalHeader {
    uint32_t forbidden_zero_bit;    // +0x00
    uint32_t nal_unit_type;         // +0x04 (19/20=IDR, 1=TRAIL_R, 0=TRAIL_N, etc.)
    uint32_t nuh_layer_id;          // +0x08
    uint32_t nuh_temporal_id_plus1; // +0x0c
    uint32_t temporal_id;           // +0x10
};
static_assert(sizeof(AVD_HEVCNalHeader) == 0x14, "AVD_HEVCNalHeader must be 0x14 bytes");

struct AVD_HEVCRateControlParam {
    uint32_t rcMode;          // +0x00 (0=CQP)
    uint32_t brcParam1;       // +0x04
    uint32_t targetBitrate;   // +0x08
    uint32_t maxBitrate;      // +0x0c
    uint32_t frameQP;         // +0x10 (26 + init_qp_minus26 + slice_qp_delta)
    uint8_t reserved[0x40 - 0x14];
};

struct AVD_HEVCFeedback {
    uint32_t pictureComplexity;        // +0x00
    uint32_t reserved04[5];            // +0x04..+0x17
    uint32_t totalEncodedBits;         // +0x18 (writeOffset * 8)
    uint32_t sliceEncodedBits;         // +0x1c (totalEncodedBits - headerBits)
    uint32_t headerBits;               // +0x20
    uint8_t enableCtuSatd;             // +0x24
    uint8_t enableCtuStat;             // +0x25
    uint8_t enableExtStats;            // +0x26
    uint8_t pad27;                     // +0x27
    void *ctuSatdPtr;                  // +0x28
    void *ctuStatPtr;                  // +0x30
    void *extStatsPtr;                 // +0x38
    uint32_t intraCuCountNorm;         // +0x40
    uint32_t nonSkipInterCuCountNorm;  // +0x44
    uint32_t rhoDomainStats[0x4c];     // +0x48..+0x177 (0x130 bytes)
};
static_assert(sizeof(AVD_HEVCFeedback) == 0x178, "AVD_HEVCFeedback must be 0x178 bytes");

struct AVD_HEVCEncodeParams {
    AVD_HEVCPicture currentPicture;          // +0x000..+0x017
    AVD_HEVCPicture list0[16];               // +0x018..+0x197
    AVD_HEVCPicture list1[16];               // +0x198..+0x317
    const void *vpsStruct;                   // +0x318
    const uint8_t *spsStruct;                // +0x320 (size 0x1a1dc; may be NULL after first frame)
    const uint8_t *ppsStruct;                // +0x328 (size 0x28b0; may be NULL after first frame)
    const void *seiStruct;                   // +0x330
    AVD_HEVCNalHeader nalHeader;             // +0x338..+0x34b
    uint32_t numSlices;                      // +0x34c
    const uint8_t *slicesStruct;             // +0x350 (array of numSlices, stride 0x850)
    uint32_t numParamSetBuffers;             // +0x358
    uint32_t pad35c;                         // +0x35c
    const uint8_t *const *paramSetData;      // +0x360 (array of byte buffers with 4B start codes)
    const uint64_t *paramSetSize;            // +0x368 (array of sizes in BYTES)
    const uint8_t *const *sliceHeaderData;   // +0x370 (array of byte buffers with 4B start codes)
    const uint64_t *sliceHeaderSize;         // +0x378 (array of sizes in BITS)
    AVD_HEVCPicture reconstructedPicture;    // +0x380..+0x397
    uint32_t poolId;                         // +0x398 (0 or 5)
    uint32_t bufferId;                       // +0x39c (index within pool)
    uint64_t readOffset;                     // +0x3a0 (driver writes 0)
    uint64_t writeOffset;                    // +0x3a8 (driver writes total bitstream bytes)
    const AVD_HEVCRateControlParam *rcParam; // +0x3b0
    AVD_HEVCFeedback *feedback;              // +0x3b8
    void (*completionCallback)(void);        // +0x3c0 (called upon GPU submission/completion; signals AppleGVAHEVCEncoder semaphore)
};
static_assert(sizeof(AVD_HEVCEncodeParams) == 0x3c8, "AVD_HEVCEncodeParams must be 0x3c8 bytes");
static_assert(offsetof(AVD_HEVCEncodeParams, list0) == 0x018, "list0 offset");
static_assert(offsetof(AVD_HEVCEncodeParams, list1) == 0x198, "list1 offset");
static_assert(offsetof(AVD_HEVCEncodeParams, spsStruct) == 0x320, "spsStruct offset");
static_assert(offsetof(AVD_HEVCEncodeParams, ppsStruct) == 0x328, "ppsStruct offset");
static_assert(offsetof(AVD_HEVCEncodeParams, numSlices) == 0x34c, "numSlices offset");
static_assert(offsetof(AVD_HEVCEncodeParams, slicesStruct) == 0x350, "slicesStruct offset");
static_assert(offsetof(AVD_HEVCEncodeParams, numParamSetBuffers) == 0x358, "numParamSetBuffers offset");
static_assert(offsetof(AVD_HEVCEncodeParams, sliceHeaderData) == 0x370, "sliceHeaderData offset");
static_assert(offsetof(AVD_HEVCEncodeParams, reconstructedPicture) == 0x380, "reconstructedPicture offset");
static_assert(offsetof(AVD_HEVCEncodeParams, poolId) == 0x398, "poolId offset");
static_assert(offsetof(AVD_HEVCEncodeParams, writeOffset) == 0x3a8, "writeOffset offset");
static_assert(offsetof(AVD_HEVCEncodeParams, feedback) == 0x3b8, "feedback offset");

// Verified byte offsets inside spsStruct (0x1a1dc), ppsStruct (0x28b0), slicesStruct (stride 0x850)
namespace AVDSpsOff {
    static constexpr size_t kStructSize              = 0x1a1dc;
    static constexpr size_t kGeneralTierFlag         = 0x0010; // u8
    static constexpr size_t kGeneralProfileIdc       = 0x0014; // u32
    static constexpr size_t kGeneralLevelIdc         = 0x0040; // u32
    static constexpr size_t kChromaFormatIdc         = 0x0e08; // u32
    static constexpr size_t kPicWidthInLumaSamples   = 0x0e10; // u32 (multiple of 16)
    static constexpr size_t kPicHeightInLumaSamples  = 0x0e14; // u32 (multiple of 16)
    static constexpr size_t kBitDepthLumaMinus8      = 0x0e2c; // u32
    static constexpr size_t kBitDepthChromaMinus8    = 0x0e30; // u32
    static constexpr size_t kLog2MinCbMinus3         = 0x113c; // u32
    static constexpr size_t kLog2DiffMaxMinCb        = 0x1140; // u32
    static constexpr size_t kLog2MinTbMinus2         = 0x1144; // u32
    static constexpr size_t kLog2DiffMaxMinTb        = 0x1148; // u32
    static constexpr size_t kMaxTuDepthInter         = 0x114c; // u32
    static constexpr size_t kMaxTuDepthIntra         = 0x1150; // u32
    static constexpr size_t kScalingListEnabled      = 0x1154; // u8
    static constexpr size_t kAmpEnabled              = 0x2a34; // u8
    static constexpr size_t kSaoEnabled              = 0x2a35; // u8
    static constexpr size_t kPcmEnabled              = 0x2a36; // u8
    static constexpr size_t kTemporalMvpEnabled      = 0x8e80; // u8
    static constexpr size_t kStrongIntraSmoothing    = 0x8e81; // u8
    static constexpr size_t kPicWidthInCtbs          = 0x1a0b8; // u32
    static constexpr size_t kPicHeightInCtbs         = 0x1a0c0; // u32
    static constexpr size_t kTotalCtbsInPic          = 0x1a0c8; // u32
}

namespace AVDPpsOff {
    static constexpr size_t kStructSize              = 0x28b0;
    static constexpr size_t kSignDataHiding          = 0x0010; // u8
    static constexpr size_t kInitQpMinus26           = 0x001c; // i32
    static constexpr size_t kConstrainedIntraPred    = 0x0020; // u8
    static constexpr size_t kTransformSkipEnabled    = 0x0021; // u8
    static constexpr size_t kCuQpDeltaEnabled        = 0x0022; // u8
    static constexpr size_t kDiffCuQpDeltaDepth      = 0x0024; // u32
    static constexpr size_t kWeightedPredFlag        = 0x0031; // u8
    static constexpr size_t kWeightedBipredFlag      = 0x0032; // u8
    static constexpr size_t kTransquantBypass        = 0x0033; // u8
    static constexpr size_t kDependentSlices         = 0x0034; // u8
    static constexpr size_t kCbQpOffset              = 0x0038; // i32
    static constexpr size_t kCrQpOffset              = 0x003c; // i32
    static constexpr size_t kDeblockFilterDisabled   = 0x00ec; // u8
    static constexpr size_t kLoopFilterAcrossSlices  = 0x00ed; // u8
    static constexpr size_t kLog2ParallelMergeMinus2 = 0x19e0; // u32
}

namespace AVDSliceOff {
    static constexpr size_t kStride                   = 0x0850;
    static constexpr size_t kSliceSegmentAddress      = 0x000c; // u32
    static constexpr size_t kSliceType                = 0x0014; // u32 (2=I, 1=P, 0=B)
    static constexpr size_t kSliceTemporalMvpEnabled  = 0x029c; // u8
    static constexpr size_t kSliceSaoLuma             = 0x029d; // u8
    static constexpr size_t kSliceSaoChroma           = 0x029e; // u8
    static constexpr size_t kNumRefIdxL0ActiveMinus1  = 0x02a0; // u32
    static constexpr size_t kNumRefIdxL1ActiveMinus1  = 0x02a4; // u32
    static constexpr size_t kMvdL1ZeroFlag            = 0x032c; // u8
    static constexpr size_t kCabacInitFlag            = 0x032d; // u8
    static constexpr size_t kCollocatedFromL0Flag     = 0x032e; // u8
    static constexpr size_t kCollocatedRefIdx         = 0x0330; // u32
    static constexpr size_t kFiveMinusMaxNumMergeCand = 0x077c; // u32
    static constexpr size_t kSliceQpDelta             = 0x0780; // i32
    static constexpr size_t kSliceCbQpOffset          = 0x0784; // i32
    static constexpr size_t kSliceCrQpOffset          = 0x0788; // i32
    static constexpr size_t kDeblockOverrideFlag      = 0x078d; // u8
    static constexpr size_t kSliceDeblockDisabled     = 0x078e; // u8
    static constexpr size_t kSliceBetaOffsetDiv2      = 0x0790; // i32
    static constexpr size_t kSliceTcOffsetDiv2        = 0x0794; // i32
    static constexpr size_t kLoopFilterAcrossSlices   = 0x0798; // u8
}
