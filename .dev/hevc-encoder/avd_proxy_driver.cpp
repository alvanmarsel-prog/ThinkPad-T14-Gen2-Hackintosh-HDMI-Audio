#include <dlfcn.h>
#include <os/log.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <memory>
#include <mutex>
#include <unordered_map>
#include <vector>

#include "avd_hevc_abi.hpp"
#include "gen12_hevc_encoder.hpp"
#include "gen12_vp9_decoder.hpp"

// ============================================================================
// AppleIntelICLGraphicsVADriver Unified Proxy:
//   - Gen12 HEVC 8/10-bit VDEnc+HCP Hardware Encoder
//   - Gen12 VP9  8/10-bit HCP Hardware Decoder
//
// Design:
//   - Delegates all other AVD operations (H.264/HEVC decode, H.264 encode,
//     JPEG, Scaler, ChromaFilter, Checksum, etc.) 100% transparently to
//     /Library/GPUBundles/AppleIntelTGLGraphicsVADriver.bundle.
//   - Intercepts kAVDPictureEncodeHEVC_VDENC (funcType=0x20, capMask=0x2000/0x1000)
//     and runs Gen12HevcEncoder on VCS0.
//   - Advertises & intercepts kAVDPictureDecodeVP9 (funcType=0x01, capMask=0x1000)
//     and runs Gen12Vp9Decoder on VCS0.
// ============================================================================

namespace {

using RealCreateFn  = AVDErr (*)(AVD_Accelerator **outAcc, const AVD_InitInfo *initInfo, AVD_DeviceInfo *outInfo);
using RealDestroyFn = AVDErr (*)(AVD_Accelerator *acc);

static constexpr uint64_t kHevcCtxMagic = 0x4731324845564331ULL; // "G12HEVC1"
static constexpr uint64_t kVp9CtxMagic  = 0x4731325650393031ULL; // "G12VP901"
static constexpr uint64_t kHevcRefMagic = 0x4731325245463031ULL; // "G12REF01"

struct HevcCtxWrapper {
    uint64_t magic = kHevcCtxMagic;
    std::unique_ptr<Gen12HevcEncoder> enc;
};

struct Vp9CtxWrapper {
    uint64_t magic = kVp9CtxMagic;
    std::unique_ptr<Gen12Vp9Decoder> dec;
};

struct HevcRefCon {
    uint64_t magic = kHevcRefMagic;
    AVDErr status = kAVDErrSuccess;
};

struct PoolBufferRecord {
    std::vector<void *> ptrs;
    size_t bufferSize = 0;
};

struct ProxyAccState {
    void *tglHandle = nullptr;
    RealCreateFn realCreate = nullptr;
    RealDestroyFn realDestroy = nullptr;
    AVD_Accelerator *realAcc = nullptr;
    io_service_t accelService = IO_OBJECT_NULL;
    const AVD_Caps *realCaps = nullptr;
    // Merged AVD_Caps adding standalone VP9 decode {funcType=1, capMask=0x1000}
    AVD_Caps mergedCaps = {};
    std::vector<AVD_CapEntry *> mergedEntries;
    AVD_CapEntry vp9CapEntry = {};
    bool hasMergedCaps = false;
};

struct ProxyInstState {
    ProxyAccState *accState = nullptr;
    AVD_Accelerator *realAcc = nullptr;
    void *realInst = nullptr;
    std::mutex mu;
    std::unordered_map<void *, HevcCtxWrapper *> hevcCtxs;
    std::unordered_map<void *, Vp9CtxWrapper *> vp9Ctxs;
    std::unordered_map<uint32_t, PoolBufferRecord> pools;
    HevcRefCon syncRefOk {kHevcRefMagic, kAVDErrSuccess};
};

static bool is_hevc_encode_req(uint32_t funcType, uint64_t capMask) {
    return funcType == kAVDFuncTypeEncode &&
           (capMask == kAVDCapHEVCEncodeVDEnc || capMask == kAVDCapHEVCEncodeVME);
}

static bool is_vp9_decode_req(uint32_t funcType, uint64_t capMask) {
    return funcType == kAVDFuncTypeDecode && capMask == kAVDCapVP9Decode;
}

static HevcCtxWrapper *as_hevc_ctx(ProxyInstState *inst, void *handle) {
    if (!inst || !handle) return nullptr;
    std::lock_guard<std::mutex> lk(inst->mu);
    auto it = inst->hevcCtxs.find(handle);
    if (it == inst->hevcCtxs.end()) return nullptr;
    return it->second;
}

static Vp9CtxWrapper *as_vp9_ctx(ProxyInstState *inst, void *handle) {
    if (!inst || !handle) return nullptr;
    std::lock_guard<std::mutex> lk(inst->mu);
    auto it = inst->vp9Ctxs.find(handle);
    if (it == inst->vp9Ctxs.end()) return nullptr;
    return it->second;
}

// ----------------------------------------------------------------------------
// AVD_Accelerator vtable implementations
// ----------------------------------------------------------------------------

AVDErr proxy_CreateInstance(void **outInst, const AVD_CreateInstanceInfo *info) {
    if (!outInst || !info || !info->acc) return kAVDErrInvalidParam;
    *outInst = nullptr;
    auto *accState = static_cast<ProxyAccState *>(info->acc->driverCtx);
    if (!accState || !accState->realAcc || !accState->realAcc->CreateInstance) return kAVDErrDriverError;

    AVD_CreateInstanceInfo realInfo = *info;
    realInfo.acc = accState->realAcc;
    void *realInst = nullptr;
    AVDErr err = accState->realAcc->CreateInstance(&realInst, &realInfo);
    if (err != kAVDErrSuccess || !realInst) return err;

    auto *inst = new ProxyInstState();
    inst->accState = accState;
    inst->realAcc = accState->realAcc;
    inst->realInst = realInst;
    *outInst = inst;
    return kAVDErrSuccess;
}

AVDErr proxy_DestroyInstance(void *instVoid) {
    auto *inst = static_cast<ProxyInstState *>(instVoid);
    if (!inst) return kAVDErrInvalidParam;

    {
        std::lock_guard<std::mutex> lk(inst->mu);
        for (auto &kv : inst->hevcCtxs) {
            delete kv.second;
        }
        inst->hevcCtxs.clear();
        for (auto &kv : inst->vp9Ctxs) {
            delete kv.second;
        }
        inst->vp9Ctxs.clear();
        inst->pools.clear();
    }

    AVDErr err = kAVDErrSuccess;
    if (inst->realAcc && inst->realAcc->DestroyInstance && inst->realInst) {
        err = inst->realAcc->DestroyInstance(inst->realInst);
    }
    delete inst;
    return err;
}

AVDErr proxy_CreateFunctionContexts(void *instVoid, AVD_CreateContextArg *arg) {
    auto *inst = static_cast<ProxyInstState *>(instVoid);
    if (!inst || !arg || !arg->reqList) return kAVDErrInvalidParam;

    AVD_ContextReqList *req = arg->reqList;
    const uint32_t total = req->count;
    if (total == 0 || !req->descs || !req->outHandles) {
        arg->outCapsMarker = inst->accState->realCaps;
        return kAVDErrSuccess;
    }

    // Separate HEVC-Encode and VP9-Decode contexts from TGLVA passthrough contexts
    std::vector<uint32_t> tglIndices;
    std::vector<AVD_ContextDesc *> tglDescs;
    std::vector<void *> tglHandles;
    std::vector<std::pair<uint32_t, HevcCtxWrapper *>> createdHevc;
    std::vector<std::pair<uint32_t, Vp9CtxWrapper *>> createdVp9;

    auto cleanupCreated = [&]() {
        for (auto &kv : createdHevc) delete kv.second;
        for (auto &kv : createdVp9) delete kv.second;
    };

    for (uint32_t i = 0; i < total; ++i) {
        AVD_ContextDesc *d = req->descs[i];
        req->outHandles[i] = nullptr;
        if (d && is_hevc_encode_req(d->funcType, d->capMask)) {
            auto *wrap = new HevcCtxWrapper();
            wrap->enc = std::make_unique<Gen12HevcEncoder>();
            if (!wrap->enc->init(inst->accState->accelService, d->width, d->height)) {
                delete wrap;
                cleanupCreated();
                return kAVDErrDriverError;
            }
            createdHevc.push_back({i, wrap});
        } else if (d && is_vp9_decode_req(d->funcType, d->capMask)) {
            auto *wrap = new Vp9CtxWrapper();
            wrap->dec = std::make_unique<Gen12Vp9Decoder>();
            if (!wrap->dec->init(inst->accState->accelService, d->width, d->height)) {
                delete wrap;
                cleanupCreated();
                return kAVDErrDriverError;
            }
            createdVp9.push_back({i, wrap});
        } else {
            tglIndices.push_back(i);
            tglDescs.push_back(d);
        }
    }

    const AVD_Caps *capsMarker = inst->accState->hasMergedCaps ? &inst->accState->mergedCaps : inst->accState->realCaps;
    if (!tglDescs.empty()) {
        tglHandles.assign(tglDescs.size(), nullptr);
        AVD_ContextReqList subReq {
            static_cast<uint32_t>(tglDescs.size()),
            0,
            tglDescs.data(),
            tglHandles.data()
        };
        AVD_CreateContextArg subArg {&subReq, nullptr};
        AVDErr err = inst->realAcc->CreateFunctionContexts(inst->realInst, &subArg);
        if (err != kAVDErrSuccess) {
            cleanupCreated();
            return err;
        }
        for (size_t k = 0; k < tglIndices.size(); ++k) {
            req->outHandles[tglIndices[k]] = tglHandles[k];
        }
        arg->outCapsMarker = subArg.outCapsMarker ? subArg.outCapsMarker : capsMarker;
    } else {
        arg->outCapsMarker = capsMarker;
    }

    {
        std::lock_guard<std::mutex> lk(inst->mu);
        for (auto &kv : createdHevc) {
            req->outHandles[kv.first] = kv.second;
            inst->hevcCtxs[kv.second] = kv.second;
        }
        for (auto &kv : createdVp9) {
            req->outHandles[kv.first] = kv.second;
            inst->vp9Ctxs[kv.second] = kv.second;
        }
    }

    return kAVDErrSuccess;
}

AVDErr proxy_DestroyFunctionContexts(void *instVoid, AVD_DestroyContextArg *arg) {
    auto *inst = static_cast<ProxyInstState *>(instVoid);
    if (!inst || !arg) return kAVDErrInvalidParam;
    if (arg->count == 0 || !arg->handles) return kAVDErrSuccess;

    std::vector<void *> tglHandles;
    for (uint32_t i = 0; i < arg->count; ++i) {
        void *h = arg->handles[i];
        if (!h) continue;
        HevcCtxWrapper *hevc = nullptr;
        Vp9CtxWrapper *vp9 = nullptr;
        {
            std::lock_guard<std::mutex> lk(inst->mu);
            auto it = inst->hevcCtxs.find(h);
            if (it != inst->hevcCtxs.end()) {
                hevc = it->second;
                inst->hevcCtxs.erase(it);
            } else {
                auto vit = inst->vp9Ctxs.find(h);
                if (vit != inst->vp9Ctxs.end()) {
                    vp9 = vit->second;
                    inst->vp9Ctxs.erase(vit);
                }
            }
        }
        if (hevc) {
            delete hevc;
        } else if (vp9) {
            delete vp9;
        } else {
            tglHandles.push_back(h);
        }
    }

    if (!tglHandles.empty() && inst->realAcc && inst->realAcc->DestroyFunctionContexts) {
        AVD_DestroyContextArg subArg {static_cast<uint32_t>(tglHandles.size()), 0, tglHandles.data()};
        return inst->realAcc->DestroyFunctionContexts(inst->realInst, &subArg);
    }
    return kAVDErrSuccess;
}

AVDErr proxy_QueryBufferAlignment(void *instVoid, void *query) {
    auto *inst = static_cast<ProxyInstState *>(instVoid);
    if (!inst || !inst->realAcc || !inst->realAcc->QueryBufferAlignment) return kAVDErrInvalidParam;
    return inst->realAcc->QueryBufferAlignment(inst->realInst, query);
}

AVDErr proxy_AllocateBuffer(void *instVoid, AVD_BufferAllocReq *req) {
    auto *inst = static_cast<ProxyInstState *>(instVoid);
    if (!inst || !req || !inst->realAcc || !inst->realAcc->AllocateBuffer) return kAVDErrInvalidParam;

    AVDErr err = inst->realAcc->AllocateBuffer(inst->realInst, req);
    if (err == kAVDErrSuccess && req->outBufferPtrs && req->bufferCount > 0) {
        std::lock_guard<std::mutex> lk(inst->mu);
        PoolBufferRecord rec;
        rec.bufferSize = req->bufferSize;
        rec.ptrs.assign(req->outBufferPtrs, req->outBufferPtrs + req->bufferCount);
        inst->pools[req->poolId] = std::move(rec);
    }
    return err;
}

AVDErr proxy_FreeBuffer(void *instVoid, uint32_t poolId) {
    auto *inst = static_cast<ProxyInstState *>(instVoid);
    if (!inst || !inst->realAcc || !inst->realAcc->FreeBuffer) return kAVDErrInvalidParam;
    {
        std::lock_guard<std::mutex> lk(inst->mu);
        inst->pools.erase(poolId);
    }
    return inst->realAcc->FreeBuffer(inst->realInst, poolId);
}

AVDErr proxy_Slot40(void *instVoid, void *arg) {
    auto *inst = static_cast<ProxyInstState *>(instVoid);
    return (inst && inst->realAcc && inst->realAcc->Slot40) ? inst->realAcc->Slot40(inst->realInst, arg) : kAVDErrInvalidParam;
}
AVDErr proxy_Slot48(void *instVoid, void *arg) {
    auto *inst = static_cast<ProxyInstState *>(instVoid);
    return (inst && inst->realAcc && inst->realAcc->Slot48) ? inst->realAcc->Slot48(inst->realInst, arg) : kAVDErrInvalidParam;
}
AVDErr proxy_Slot50(void *instVoid, void *arg) {
    auto *inst = static_cast<ProxyInstState *>(instVoid);
    return (inst && inst->realAcc && inst->realAcc->Slot50) ? inst->realAcc->Slot50(inst->realInst, arg) : kAVDErrInvalidParam;
}

AVDErr proxy_ScheduleCommandList(void *instVoid, AVD_CmdList *cmds, AVD_RefConList *refs) {
    auto *inst = static_cast<ProxyInstState *>(instVoid);
    if (!inst || !cmds) return kAVDErrInvalidParam;
    if (cmds->count == 0) return kAVDErrSuccess;
    if (!cmds->cmds) return kAVDErrInvalidParam;

    std::vector<uint32_t> tglIndices;
    std::vector<AVD_Cmd *> tglCmds;

    for (uint32_t i = 0; i < cmds->count; ++i) {
        AVD_Cmd *cmd = cmds->cmds[i];
        if (!cmd) return kAVDErrInvalidParam;

        HevcCtxWrapper *hevc = as_hevc_ctx(inst, cmd->ctxHandle);
        if (hevc) {
            auto *ep = static_cast<AVD_HEVCEncodeParams *>(cmd->paramPtr);
            if (!ep) return kAVDErrInvalidParam;

            uint8_t *outPtr = nullptr;
            size_t outCap = 0;
            {
                std::lock_guard<std::mutex> lk(inst->mu);
                auto it = inst->pools.find(ep->poolId);
                if (it != inst->pools.end() && ep->bufferId < it->second.ptrs.size()) {
                    outPtr = static_cast<uint8_t *>(it->second.ptrs[ep->bufferId]);
                    outCap = it->second.bufferSize;
                }
            }
            if (!outPtr || outCap == 0) {
                os_log_error(OS_LOG_DEFAULT, "[XeHEVC] Schedule: bad pool=%u buf=%u ptr=%{public}p cap=%zu",
                             ep->poolId, ep->bufferId, outPtr, outCap);
                return kAVDErrInvalidParam;
            }

            AVDErr err = hevc->enc->encodeFrame(ep, outPtr, outCap);
            if (err != kAVDErrSuccess) {
                os_log_error(OS_LOG_DEFAULT, "[XeHEVC] Schedule: encodeFrame failed err=0x%x pool=%u buf=%u",
                             static_cast<uint32_t>(err), ep->poolId, ep->bufferId);
                return err;
            }

            if (refs && refs->refCons && i < refs->count) {
                refs->refCons[i] = &inst->syncRefOk;
            }
        } else if (Vp9CtxWrapper *vp9 = as_vp9_ctx(inst, cmd->ctxHandle)) {
            const uint8_t *vp9Block = nullptr;
            for (AVD_Cmd *node = cmd; node; node = node->chained) {
                if (node->funcType == kAVDFuncTypeDecode && node->capMask == kAVDCapVP9Decode) {
                    vp9Block = static_cast<const uint8_t *>(node->paramPtr);
                    break;
                }
            }
            if (!vp9Block) return kAVDErrInvalidParam;

            AVDErr err = vp9->dec->decodeAppleGvaBlock(vp9Block);
            if (err != kAVDErrSuccess) {
                os_log_error(OS_LOG_DEFAULT, "[XeVP9] Schedule: decodeAppleGvaBlock failed err=0x%x",
                             static_cast<uint32_t>(err));
                return err;
            }
            if (refs && refs->refCons && i < refs->count) {
                refs->refCons[i] = &inst->syncRefOk;
            }
        } else {
            tglIndices.push_back(i);
            tglCmds.push_back(cmd);
        }
    }

    if (!tglCmds.empty()) {
        std::vector<void *> tglRefs(tglCmds.size(), nullptr);
        AVD_CmdList subCmds {static_cast<uint32_t>(tglCmds.size()), 0, tglCmds.data()};
        AVD_RefConList subRefs {static_cast<uint32_t>(tglRefs.size()), 0, tglRefs.data()};
        AVDErr err = inst->realAcc->ScheduleCommandList(inst->realInst, &subCmds, &subRefs);
        if (err != kAVDErrSuccess) return err;
        if (refs && refs->refCons) {
            for (size_t k = 0; k < tglIndices.size(); ++k) {
                if (tglIndices[k] < refs->count) {
                    refs->refCons[tglIndices[k]] = tglRefs[k];
                }
            }
        }
    }

    return kAVDErrSuccess;
}

AVDErr proxy_WaitForCommandList(void *instVoid, AVD_WaitList *waitList) {
    auto *inst = static_cast<ProxyInstState *>(instVoid);
    if (!inst || !waitList) return kAVDErrInvalidParam;
    if (waitList->count == 0) return kAVDErrSuccess;
    if (!waitList->entries) return kAVDErrInvalidParam;

    std::vector<uint32_t> tglIndices;
    std::vector<AVD_WaitEntry> tglEntries;

    for (uint32_t i = 0; i < waitList->count; ++i) {
        AVD_WaitEntry &e = waitList->entries[i];
        if (e.refCon == &inst->syncRefOk) {
            e.status = 1; // already completed synchronously
        } else {
            tglIndices.push_back(i);
            tglEntries.push_back(e);
        }
    }

    if (!tglEntries.empty() && inst->realAcc && inst->realAcc->WaitForCommandList) {
        AVD_WaitList subWait {static_cast<uint32_t>(tglEntries.size()), 0, tglEntries.data()};
        AVDErr err = inst->realAcc->WaitForCommandList(inst->realInst, &subWait);
        for (size_t k = 0; k < tglIndices.size(); ++k) {
            waitList->entries[tglIndices[k]].status = tglEntries[k].status;
        }
        return err;
    }

    return kAVDErrSuccess;
}

AVDErr proxy_SetParameter(void *instVoid, AVD_ParamList *params) {
    auto *inst = static_cast<ProxyInstState *>(instVoid);
    if (!inst || !params || params->count == 0 || !params->items) return kAVDErrInvalidParam;

    std::vector<AVD_ParamItem> tglItems;
    for (uint32_t i = 0; i < params->count; ++i) {
        AVD_ParamItem &it = params->items[i];
        HevcCtxWrapper *hevc = as_hevc_ctx(inst, it.ctxHandle);
        if (hevc) {
            AVDErr err = kAVDErrInvalidParam;
            if (it.paramId == kAVDParamHEVCTargetUsage && it.data) {
                err = hevc->enc->setTargetUsage(*static_cast<const uint32_t *>(it.data));
            } else if (it.paramId == kAVDParamHEVCRoiRect && it.data) {
                err = hevc->enc->setRoiRect(static_cast<const uint32_t *>(it.data));
            } else if (it.paramId == kAVDParamHEVCFrameRate && it.data) {
                const auto *fr = static_cast<const uint32_t *>(it.data);
                err = hevc->enc->setFrameRate(fr[0], fr[1]);
            }
            if (err != kAVDErrSuccess) return err;
        } else if (as_vp9_ctx(inst, it.ctxHandle)) {
            // VP9 decode has no required SetParameter overrides
        } else {
            tglItems.push_back(it);
        }
    }

    if (!tglItems.empty() && inst->realAcc && inst->realAcc->SetParameter) {
        AVD_ParamList sub {static_cast<uint32_t>(tglItems.size()), 0, tglItems.data()};
        return inst->realAcc->SetParameter(inst->realInst, &sub);
    }
    return kAVDErrSuccess;
}

AVDErr proxy_GetParameter(void *instVoid, AVD_ParamList *params) {
    auto *inst = static_cast<ProxyInstState *>(instVoid);
    if (!inst || !params || params->count == 0 || !params->items) return kAVDErrInvalidParam;

    std::vector<AVD_ParamItem> tglItems;
    for (uint32_t i = 0; i < params->count; ++i) {
        AVD_ParamItem &it = params->items[i];
        HevcCtxWrapper *hevc = as_hevc_ctx(inst, it.ctxHandle);
        if (hevc) {
            if (it.paramId == kAVDParamHEVCMaxLCUSize && it.data) {
                *static_cast<uint32_t *>(it.data) = hevc->enc->getMaxLcuSize();
            } else {
                return kAVDErrInvalidParam;
            }
        } else if (as_vp9_ctx(inst, it.ctxHandle)) {
            // VP9 decode has no required GetParameter overrides
        } else {
            tglItems.push_back(it);
        }
    }

    if (!tglItems.empty() && inst->realAcc && inst->realAcc->GetParameter) {
        AVD_ParamList sub {static_cast<uint32_t>(tglItems.size()), 0, tglItems.data()};
        return inst->realAcc->GetParameter(inst->realInst, &sub);
    }
    return kAVDErrSuccess;
}

AVDErr proxy_Slot78(void *instVoid, void *arg) {
    auto *inst = static_cast<ProxyInstState *>(instVoid);
    return (inst && inst->realAcc && inst->realAcc->Slot78) ? inst->realAcc->Slot78(inst->realInst, arg) : kAVDErrInvalidParam;
}
AVDErr proxy_Slot80(void *instVoid, void *arg) {
    auto *inst = static_cast<ProxyInstState *>(instVoid);
    return (inst && inst->realAcc && inst->realAcc->Slot80) ? inst->realAcc->Slot80(inst->realInst, arg) : kAVDErrInvalidParam;
}

static void *get_tgl_handle(RealCreateFn &outCreate, RealDestroyFn &outDestroy) {
    static std::once_flag once;
    static void *sHandle = nullptr;
    static RealCreateFn sCreate = nullptr;
    static RealDestroyFn sDestroy = nullptr;
    std::call_once(once, []() {
        static const char *kTglPath =
            "/Library/GPUBundles/AppleIntelTGLGraphicsVADriver.bundle/Contents/MacOS/AppleIntelTGLGraphicsVADriver";
        sHandle = dlopen(kTglPath, RTLD_NOW | RTLD_LOCAL);
        if (sHandle) {
            sCreate = reinterpret_cast<RealCreateFn>(dlsym(sHandle, "AVD_CreateAVDAccelerator"));
            sDestroy = reinterpret_cast<RealDestroyFn>(dlsym(sHandle, "AVD_DestroyAVDAccelerator"));
        }
    });
    outCreate = sCreate;
    outDestroy = sDestroy;
    return sHandle;
}

} // namespace

// ============================================================================
// Exported AVD Entry Points (exact match to AppleIntelICLGraphicsVADriver)
// ============================================================================
extern "C" {

__attribute__((visibility("default")))
AVDErr AVD_CreateAVDAccelerator(AVD_Accelerator **outAcc, const AVD_InitInfo *initInfo, AVD_DeviceInfo *outInfo) {
    if (!outAcc || !initInfo || !outInfo) return kAVDErrInvalidParam;
    *outAcc = nullptr;

    RealCreateFn realCreate = nullptr;
    RealDestroyFn realDestroy = nullptr;
    void *tglHandle = get_tgl_handle(realCreate, realDestroy);
    if (!tglHandle || !realCreate || !realDestroy) {
        return kAVDErrDriverError;
    }

    AVD_Accelerator *realAcc = nullptr;
    AVDErr err = realCreate(&realAcc, initInfo, outInfo);
    if (err != kAVDErrSuccess || !realAcc) {
        return err ? err : kAVDErrDriverError;
    }

    auto *state = new ProxyAccState();
    state->tglHandle = tglHandle;
    state->realCreate = realCreate;
    state->realDestroy = realDestroy;
    state->realAcc = realAcc;
    state->realCaps = outInfo->caps;
    if (initInfo->servicePtr && *initInfo->servicePtr != IO_OBJECT_NULL) {
        IOObjectRetain(*initInfo->servicePtr);
        state->accelService = *initInfo->servicePtr;
    }

    // Clone outInfo->caps and append standalone VP9 Decode {funcType=1, capMask=0x1000}
    // modeled after the standalone HEVC Decode {funcType=1, capMask=0x800} entry.
    if (outInfo->caps && outInfo->caps->entries && outInfo->caps->count > 0 && outInfo->caps->count <= 256) {
        const AVD_Caps *srcCaps = outInfo->caps;
        bool alreadyHasVp9 = false;
        const AVD_CapEntry *hevcDecModel = nullptr;
        state->mergedEntries.reserve(srcCaps->count + 1);
        for (uint32_t i = 0; i < srcCaps->count; ++i) {
            AVD_CapEntry *e = srcCaps->entries[i];
            state->mergedEntries.push_back(e);
            if (!e) continue;
            if (e->funcType == kAVDFuncTypeDecode && e->capMask == kAVDCapVP9Decode) {
                alreadyHasVp9 = true;
            }
            if (e->funcType == kAVDFuncTypeDecode && e->capMask == kAVDCapHEVCDecode && !e->chained) {
                hevcDecModel = e;
            }
        }
        if (!alreadyHasVp9 && hevcDecModel) {
            state->vp9CapEntry = *hevcDecModel;
            state->vp9CapEntry.capMask = kAVDCapVP9Decode;
            state->vp9CapEntry.chained = nullptr;
            state->mergedEntries.push_back(&state->vp9CapEntry);

            state->mergedCaps = *srcCaps;
            state->mergedCaps.count = static_cast<uint32_t>(state->mergedEntries.size());
            state->mergedCaps.entries = state->mergedEntries.data();
            state->hasMergedCaps = true;
            outInfo->caps = &state->mergedCaps;
        }
    }

    auto *acc = static_cast<AVD_Accelerator *>(calloc(1, sizeof(AVD_Accelerator)));
    if (!acc) {
        realDestroy(realAcc);
        if (state->accelService != IO_OBJECT_NULL) IOObjectRelease(state->accelService);
        delete state;
        return kAVDErrNoMemory;
    }

    acc->driverCtx               = state;
    acc->CreateInstance          = proxy_CreateInstance;
    acc->DestroyInstance         = proxy_DestroyInstance;
    acc->CreateFunctionContexts  = proxy_CreateFunctionContexts;
    acc->DestroyFunctionContexts = proxy_DestroyFunctionContexts;
    acc->QueryBufferAlignment    = proxy_QueryBufferAlignment;
    acc->AllocateBuffer          = proxy_AllocateBuffer;
    acc->FreeBuffer              = proxy_FreeBuffer;
    acc->Slot40                  = proxy_Slot40;
    acc->Slot48                  = proxy_Slot48;
    acc->Slot50                  = proxy_Slot50;
    acc->ScheduleCommandList     = proxy_ScheduleCommandList;
    acc->WaitForCommandList      = proxy_WaitForCommandList;
    acc->SetParameter            = proxy_SetParameter;
    acc->GetParameter            = proxy_GetParameter;
    acc->Slot78                  = proxy_Slot78;
    acc->Slot80                  = proxy_Slot80;

    *outAcc = acc;
    return kAVDErrSuccess;
}

__attribute__((visibility("default")))
AVDErr AVD_DestroyAVDAccelerator(AVD_Accelerator *acc) {
    if (!acc) return kAVDErrInvalidParam;
    auto *state = static_cast<ProxyAccState *>(acc->driverCtx);
    AVDErr err = kAVDErrSuccess;
    if (state) {
        if (state->realDestroy && state->realAcc) {
            err = state->realDestroy(state->realAcc);
        }
        if (state->accelService != IO_OBJECT_NULL) {
            IOObjectRelease(state->accelService);
        }
        // Intentionally keep cached TGLVA handle loaded for process lifetime
        delete state;
    }
    free(acc);
    return err;
}

} // extern "C"
