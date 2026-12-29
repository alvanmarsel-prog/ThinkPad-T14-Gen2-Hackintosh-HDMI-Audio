// SPDX-License-Identifier: BSD-2-Clause
// XeGfxHdmiAudio.kext — Standalone pure-IOKit Tiger Lake HDMI Audio (codec 0x80862812) enabler for XeGfx boots.
// 1) XeGfxHdmiAudioProbe matches HDEF (8086:A0C8) at IOProbeScore 10000 (strictly BEFORE AppleHDAController),
//    powers up GFX0 display audio (0x65900/0x65f10) + HDEF PCI TCSEL/CGCTL + Multi-Link Link 1 (96 MHz, SPA/CPA),
//    patches AppleHDA in memory (5 verified 1-byte sites + handleValidEDID/message/widgetInit hooks), and returns
//    nullptr so AppleHDAController probes BOTH ALC257 (addr 0) and Intel TGL HDMI 0x80862812 (addr 2).
// 2) XeGfxHdmiAudioKeeper attaches to IOResources so XNU never unloads the kext while vtable hooks are active.
// Only activates when boot-arg xegfxboot=1 is present (100% no-op on WhateverXe / normal boots).

#include <IOKit/IOService.h>
#include <IOKit/IOLib.h>
#include <IOKit/pci/IOPCIDevice.h>
#include <IOKit/IOMemoryDescriptor.h>
#include <libkern/OSAtomic.h>
#include <libkern/c++/OSMetaClass.h>
#include <libkern/c++/OSObject.h>
#include <libkern/c++/OSSymbol.h>
#include <libkern/c++/OSData.h>
#include <libkern/c++/OSNumber.h>
#include <kern/thread_call.h>
#include <kern/clock.h>
#include <pexpert/pexpert.h>
#include <string.h>

#define HDALOG(fmt, ...) IOLog("XeGfxHdmiAudio: " fmt "\n", ##__VA_ARGS__)

namespace {

static bool isXeGfxBoot() {
    int on = 0;
    if (PE_parse_boot_argn("-xegfxhdmiaudiooff", &on, sizeof on)) return false;
    return PE_parse_boot_argn("xegfxboot", &on, sizeof on) && on == 1;
}

// Safely patch read-only kernel memory on x86_64 (disable interrupts + clear CR0.WP during write)
static bool writeKernelBytes(void *dst, const void *src, size_t len) {
    if (!dst || !src || !len) return false;
    uint64_t rflags = 0, cr0 = 0;
    __asm__ volatile("pushfq; popq %0; cli" : "=r"(rflags) :: "memory");
    __asm__ volatile("movq %%cr0, %0" : "=r"(cr0));
    __asm__ volatile("movq %0, %%cr0" :: "r"(cr0 & ~(1ull << 16)) : "memory");
    const uint8_t *s = (const uint8_t *)src;
    volatile uint8_t *d = (volatile uint8_t *)dst;
    for (size_t i = 0; i < len; ++i) d[i] = s[i];
    __asm__ volatile("movq %0, %%cr0" :: "r"(cr0) : "memory");
    if (rflags & 0x200ull) __asm__ volatile("sti" ::: "memory");
    return true;
}

static bool verifyAndWriteByte(uint8_t *addr, const uint8_t *expected, size_t expLen, size_t patchOff, uint8_t newVal) {
    if (!addr || !expected || patchOff >= expLen) return false;
    if (memcmp(addr, expected, expLen) != 0) return false;
    return writeKernelBytes(addr + patchOff, &newVal, 1);
}

static bool patchVtableSlot(void *obj, uint32_t byteOff, uintptr_t expectedTarget, uintptr_t hookFn, uintptr_t &origOut) {
    if (!obj || (byteOff & 7u)) return false;
    uintptr_t *vt = *(uintptr_t **)obj;
    if (!vt) return false;
    const uint32_t idx = byteOff / 8u;
    const uintptr_t cur = vt[idx];
    if (cur == hookFn) return true;
    if (expectedTarget && cur != expectedTarget) return false;
    origOut = cur;
    return writeKernelBytes(&vt[idx], &hookFn, sizeof(uintptr_t));
}

// --- Saved state & hooks for AppleHDA (macOS Sequoia 15.8.5 verified signatures) ---
static volatile SInt32 gPatched = 0;
static uint32_t gPatchMask = 0;
static uint32_t gHookMask = 0;
static uintptr_t gImageBase = 0;
static IOPCIDevice *gGpuPci = nullptr;
static IOPCIDevice *gHdaPci = nullptr;

using MessageFn     = IOReturn (*)(void *self, uint32_t type, void *provider, void *arg);
using ValidEdidFn   = IOReturn (*)(void *self, void *assoc);
using WidgetInitFn  = IOReturn (*)(void *self, uint32_t nid, void *a2, void *a3, void *a4, void *a5);
using DpPowerFn     = IOReturn (*)(void *self, uint32_t newState, uint32_t isSystemSleep);
using EngineDpFn    = IOReturn (*)(void *self, void *path, int index, void *assoc);
using CodecExecVerb = IOReturn (*)(void *codec, uint32_t nid, uint32_t verb, uint32_t param, uint32_t *out, uint32_t flags);

static MessageFn    gOrigMessage    = nullptr;
static ValidEdidFn  gOrigValidEdid  = nullptr;
static WidgetInitFn gOrigWidgetInit = nullptr;
static DpPowerFn    gOrigDpSleep    = nullptr;
static DpPowerFn    gOrigDpIdle     = nullptr;
static DpPowerFn    gOrigDpWake     = nullptr;
static EngineDpFn   gOrigEngineDp   = nullptr;

static volatile SInt32 gMsgCalls      = 0;
static volatile SInt32 gMsgGuarded    = 0;
static volatile SInt32 gEdidCalls     = 0;
static volatile SInt32 gEdidGuarded   = 0;
static volatile SInt32 gWidgetCalls   = 0;
static volatile SInt32 gWidgetRetries = 0;
static volatile SInt32 gWidgetFails   = 0;
static volatile SInt32 gEngineCalls   = 0;
static volatile SInt32 gSkipSleep     = 0;
static uint32_t gHoldStats[5]         = {}; // cgFixes, tcFixes, freqFixes, pbufFixes, chkFixes

static void publishHookCounter(const char *key, SInt32 val) {
    if (IORegistryEntry *root = IORegistryEntry::getRegistryRoot()) {
        root->setProperty(key, (unsigned long long)(uint32_t)val, 32);
    }
}

static void publishDataProp(const char *key, const void *buf, uint32_t len) {
    if (!key || !buf || !len) return;
    if (IORegistryEntry *root = IORegistryEntry::getRegistryRoot()) {
        if (OSData *d = OSData::withBytes(buf, len)) {
            root->setProperty(key, d);
            d->release();
        }
    }
}

static void ensureDisplayAudioRegs(uint32_t *stats) {
    if (gHdaPci) {
        const uint32_t cg = gHdaPci->configRead32(0x48);
        if (cg & 0x40u) {
            gHdaPci->configWrite32(0x48, cg & ~0x40u);
            if (stats) stats[0]++;
        }
        const uint8_t tc = gHdaPci->configRead8(0x44);
        if ((tc & 0x07u) != 0x07u) {
            gHdaPci->configWrite8(0x44, (uint8_t)((tc & ~0x07u) | 0x07u));
            if (stats) stats[1]++;
        }
    }
    if (gGpuPci && (gGpuPci->configRead16(kIOPCIConfigCommand) & kIOPCICommandMemorySpace) != 0) {
        if (IOMemoryMap *gmap = gGpuPci->mapDeviceMemoryWithRegister(kIOPCIConfigBaseAddress0, kIOMapInhibitCache)) {
            if (gmap->getLength() >= 0x70000u && gmap->getVirtualAddress()) {
                volatile uint32_t *mmio = (volatile uint32_t *)gmap->getVirtualAddress();
                if (mmio[0x65900 / 4] == 0x9010u) {
                    mmio[0x65900 / 4] = 0x8010u;
                    (void)mmio[0x65900 / 4];
                    if (stats) stats[2]++;
                }
                const uint32_t pb = mmio[0x48414 / 4];
                if (!(pb & 0x80000000u)) {
                    mmio[0x48414 / 4] = pb | 0x80000000u;
                    (void)mmio[0x48414 / 4];
                    if (stats) stats[3]++;
                }
                const uint32_t chk = mmio[0x65f10 / 4];
                if (chk & 0x8000u) {
                    mmio[0x65f10 / 4] = chk & ~0x8000u;
                    (void)mmio[0x65f10 / 4];
                    if (stats) stats[4]++;
                }
            }
            gmap->release();
        }
    }
}

static void snapshotPostRegs() {
    uint32_t regs[14] = {};
    if (gHdaPci && (gHdaPci->configRead16(kIOPCIConfigCommand) & kIOPCICommandMemorySpace) != 0) {
        regs[2] = gHdaPci->configRead32(0x48);
        regs[3] = gHdaPci->configRead8(0x44);
        if (IOMemoryMap *hmap = gHdaPci->mapDeviceMemoryWithRegister(kIOPCIConfigBaseAddress0, kIOMapInhibitCache)) {
            if (hmap->getLength() >= 0x1000u && hmap->getVirtualAddress()) {
                volatile uint8_t *hb = (volatile uint8_t *)hmap->getVirtualAddress();
                volatile uint32_t *hr = (volatile uint32_t *)hb;
                const uint32_t hlen = (uint32_t)hmap->getLength();
                regs[0] = hr[0x08 / 4];
                regs[1] = *(volatile uint16_t *)(hb + 0x0e);
                uint32_t off = hr[0x14 / 4] & 0xffffu;
                uint32_t mlOff = 0;
                for (unsigned iter = 0; iter < 16 && off >= 0x20u && off + 8u <= hlen; ++iter) {
                    const uint32_t hdr = hr[off / 4];
                    if (((hdr >> 16) & 0xfffu) == 2u) { mlOff = off; break; }
                    const uint32_t next = hdr & 0xffffu;
                    if (!next || next == off) break;
                    off = next;
                }
                if (mlOff && mlOff + 0x80u <= hlen) {
                    regs[4] = hr[(mlOff + 0x04u) / 4];
                    regs[5] = hr[(mlOff + 0x40u) / 4];
                    regs[6] = hr[(mlOff + 0x44u) / 4];
                    regs[7] = hr[(mlOff + 0x60u) / 4];
                    regs[8] = hr[(mlOff + 0x64u) / 4];
                }
            }
            hmap->release();
        }
    }
    if (gGpuPci && (gGpuPci->configRead16(kIOPCIConfigCommand) & kIOPCICommandMemorySpace) != 0) {
        if (IOMemoryMap *gmap = gGpuPci->mapDeviceMemoryWithRegister(kIOPCIConfigBaseAddress0, kIOMapInhibitCache)) {
            if (gmap->getLength() >= 0x70000u && gmap->getVirtualAddress()) {
                volatile uint32_t *mmio = (volatile uint32_t *)gmap->getVirtualAddress();
                regs[9]  = mmio[0x45404 / 4];
                regs[10] = mmio[0x48414 / 4];
                regs[11] = mmio[0x65900 / 4];
                regs[12] = mmio[0x65f10 / 4];
                regs[13] = mmio[0x650c0 / 4];
            }
            gmap->release();
        }
    }
    publishDataProp("XeGfxHdmiAudioPostRegs", regs, sizeof regs);
}

static inline bool hasHdmiCodecObj(const void *self) {
    return self && *(void *const *)((const uint8_t *)self + 0x158) != nullptr;
}

// Remap TGL HDMI Pin NID 4 -> 6 when device/port index == 2 (matches WhateverXe TGLHdmiGuard)
static inline void fixTglPinAssoc(void *assoc) {
    if (!assoc) return;
    uint8_t *b = (uint8_t *)assoc;
    if (b[0x147] == 4u && b[0x149] == 2u) {
        b[0x147] = 6u;
    }
}

static void pulseCodecWakeSafe() {
    if (gHdaPci) {
        const uint32_t cg = gHdaPci->configRead32(0x48);
        if (cg & 0x40u) gHdaPci->configWrite32(0x48, cg & ~0x40u);
        const uint8_t tc = gHdaPci->configRead8(0x44);
        if ((tc & 0x07u) != 0x07u) gHdaPci->configWrite8(0x44, (uint8_t)((tc & ~0x07u) | 0x07u));
    }
    if (gGpuPci && (gGpuPci->configRead16(kIOPCIConfigCommand) & kIOPCICommandMemorySpace) != 0) {
        if (IOMemoryMap *gmap = gGpuPci->mapDeviceMemoryWithRegister(kIOPCIConfigBaseAddress0, kIOMapInhibitCache)) {
            if (gmap->getLength() >= 0x70000u && gmap->getVirtualAddress()) {
                volatile uint32_t *mmio = (volatile uint32_t *)gmap->getVirtualAddress();
                if (mmio[0x65900 / 4] == 0x9010u) {
                    mmio[0x65900 / 4] = 0x8010u;
                    (void)mmio[0x65900 / 4];
                }
                const uint32_t pb = mmio[0x48414 / 4];
                if (!(pb & 0x80000000u)) {
                    mmio[0x48414 / 4] = pb | 0x80000000u;
                    (void)mmio[0x48414 / 4];
                }
                const uint32_t chk = mmio[0x65f10 / 4];
                mmio[0x65f10 / 4] = chk & ~0x8000u; (void)mmio[0x65f10 / 4]; IODelay(1500);
                mmio[0x65f10 / 4] = chk |  0x8000u; (void)mmio[0x65f10 / 4]; IODelay(1500);
                mmio[0x65f10 / 4] = chk & ~0x8000u; (void)mmio[0x65f10 / 4]; IODelay(500);
            }
            gmap->release();
        }
    }
}

static void rearmCodecForHotplug(void *driver) {
    if (!driver) return;
    uint8_t *db = (uint8_t *)driver;
    uint8_t *afg = *(uint8_t **)(db + 0x160);
    void *codec = afg ? *(void **)(afg + 0x10) : *(void **)(db + 0x158);
    if (!codec) return;
    uintptr_t *cvt = *(uintptr_t **)codec;
    if (!cvt || !cvt[0x868 / 8]) return;
    CodecExecVerb execVerb = (CodecExecVerb)cvt[0x868 / 8];

    if (gHdaPci) {
        const uint32_t cg = gHdaPci->configRead32(0x48);
        if (cg & 0x40u) gHdaPci->configWrite32(0x48, cg & ~0x40u);
    }

    uint32_t vid = 0, afgPwr = 0, v781 = 0, cfg = 0, sense = 0, dummy = 0;
    IOReturn vret = execVerb(codec, 0x00u, 0xf00u, 0x00u, &vid, 1u);
    if (vret != kIOReturnSuccess || vid != 0x80862812u) {
        pulseCodecWakeSafe();
        vid = 0;
        vret = execVerb(codec, 0x00u, 0xf00u, 0x00u, &vid, 1u);
    }
    if (vret != kIOReturnSuccess || vid != 0x80862812u) return;

    execVerb(codec, 0x01u, 0xf05u, 0x00u, &afgPwr, 1u);
    if ((afgPwr & 0xffu) != 0u) {
        execVerb(codec, 0x01u, 0x705u, 0x00u, &dummy, 1u);
        IODelay(200);
    }
    execVerb(codec, 0x02u, 0xf81u, 0x00u, &v781, 1u);
    if ((v781 & 0x03u) != 0x03u) {
        execVerb(codec, 0x02u, 0x781u, 0x03u, &dummy, 1u);
        IODelay(200);
    }
    execVerb(codec, 0x03u, 0x705u, 0x00u, &dummy, 1u);
    execVerb(codec, 0x06u, 0x705u, 0x00u, &dummy, 1u);
    execVerb(codec, 0x06u, 0x707u, 0x40u, &dummy, 1u);
    execVerb(codec, 0x06u, 0x003u, 0xb000u, &dummy, 1u);

    execVerb(codec, 0x06u, 0xf1cu, 0x00u, &cfg, 1u);
    if (((cfg >> 20) & 0xfu) != 0x6u) {
        execVerb(codec, 0x06u, 0x71cu, 0x20u, &dummy, 1u);
        execVerb(codec, 0x06u, 0x71du, 0x00u, &dummy, 1u);
        execVerb(codec, 0x06u, 0x71eu, 0x56u, &dummy, 1u);
        execVerb(codec, 0x06u, 0x71fu, 0x18u, &dummy, 1u);
    }
    execVerb(codec, 0x06u, 0xf09u, 0x00u, &sense, 1u);
    publishHookCounter("XeGfxHdmiAudioRearmSense", (SInt32)sense);
}

static IOReturn wrapMessage(void *self, uint32_t type, void *provider, void *arg) {
    const bool isHdmiMsg = (type >= 0xe03f8003u && type <= 0xe03f800eu);
    if (isHdmiMsg && !hasHdmiCodecObj(self)) {
        publishHookCounter("XeGfxHdmiAudioMsgGuarded", OSIncrementAtomic(&gMsgGuarded) + 1);
        return kIOReturnSuccess;
    }
    if (isHdmiMsg && arg) {
        publishHookCounter("XeGfxHdmiAudioMsgCalls", OSIncrementAtomic(&gMsgCalls) + 1);
        fixTglPinAssoc(arg);
    }
    return gOrigMessage ? gOrigMessage(self, type, provider, arg) : kIOReturnSuccess;
}

static IOReturn wrapValidEdid(void *self, void *assoc) {
    if (!hasHdmiCodecObj(self)) {
        publishHookCounter("XeGfxHdmiAudioEdidGuarded", OSIncrementAtomic(&gEdidGuarded) + 1);
        return kIOReturnSuccess;
    }
    publishHookCounter("XeGfxHdmiAudioEdidCalls", OSIncrementAtomic(&gEdidCalls) + 1);
    fixTglPinAssoc(assoc);
    if (assoc) {
        const uint8_t *b = (const uint8_t *)assoc;
        if (b[0x147] == 0x06u && b[0x149] == 0x02u) {
            rearmCodecForHotplug(self);
        }
    }
    return gOrigValidEdid ? gOrigValidEdid(self, assoc) : kIOReturnSuccess;
}

static IOReturn wrapDpSleep(void *self, uint32_t newState, uint32_t isSystemSleep) {
    // Keep Intel display codec #2 awake across HDMI unplug idle sleep; allow real S3 sleep.
    if (newState == 0u && isSystemSleep == 0u) {
        publishHookCounter("XeGfxHdmiAudioSkipIdleSleep", OSIncrementAtomic(&gSkipSleep) + 1);
        return kIOReturnSuccess;
    }
    return gOrigDpSleep ? gOrigDpSleep(self, newState, isSystemSleep) : kIOReturnSuccess;
}

static IOReturn wrapDpIdle(void *self, uint32_t newState, uint32_t isSystemSleep) {
    return gOrigDpIdle ? gOrigDpIdle(self, newState, isSystemSleep) : kIOReturnSuccess;
}

static IOReturn wrapDpWake(void *self, uint32_t newState, uint32_t isSystemSleep) {
    return gOrigDpWake ? gOrigDpWake(self, newState, isSystemSleep) : kIOReturnSuccess;
}

static IOReturn wrapEngineDp(void *self, void *path, int index, void *assoc) {
    const IOReturn ret = gOrigEngineDp ? gOrigEngineDp(self, path, index, assoc) : kIOReturnError;
    publishHookCounter("XeGfxHdmiAudioEngineCalls", OSIncrementAtomic(&gEngineCalls) + 1);
    publishHookCounter("XeGfxHdmiAudioEngineRet", (SInt32)ret);
    if (assoc) {
        publishHookCounter("XeGfxHdmiAudioEnginePin", (SInt32)((const uint8_t *)assoc)[0x147]);
    }
    return ret;
}

static IOReturn wrapWidgetInit(void *self, uint32_t nid, void *a2, void *a3, void *a4, void *a5) {
    publishHookCounter("XeGfxHdmiAudioWidgetCalls", OSIncrementAtomic(&gWidgetCalls) + 1);
    ensureDisplayAudioRegs(nullptr);
    IOReturn ret = gOrigWidgetInit ? gOrigWidgetInit(self, nid, a2, a3, a4, a5) : kIOReturnError;
    if (ret != kIOReturnSuccess && gOrigWidgetInit) {
        publishHookCounter("XeGfxHdmiAudioWidgetRetries", OSIncrementAtomic(&gWidgetRetries) + 1);
        pulseCodecWakeSafe();
        ret = gOrigWidgetInit(self, nid, a2, a3, a4, a5);
    }
    publishHookCounter("XeGfxHdmiAudioWidgetLastNid", (SInt32)nid);
    publishHookCounter("XeGfxHdmiAudioWidgetLastRet", (SInt32)ret);
    if (!self || ret != kIOReturnSuccess) {
        publishHookCounter("XeGfxHdmiAudioWidgetFails", OSIncrementAtomic(&gWidgetFails) + 1);
        return ret;
    }

    uint8_t *w = (uint8_t *)self;
    const uint32_t wtype = *(const uint32_t *)(w + 0x20);
    uintptr_t *vt = *(uintptr_t **)self;

    if (wtype == 0u) {
        // Audio Output Converter: ensure PCM capabilities (48 kHz 16-bit) & stream format (PCM) are populated
        const uint32_t pcm = *(const uint32_t *)(w + 0x28);
        const uint32_t fmt = *(const uint32_t *)(w + 0x2c);
        uint32_t hwPcm = 0, hwFmt = 0;
        if (vt && vt[0x120 / 8]) {
            using SendVerbFn = IOReturn (*)(void *, uint32_t, uint32_t, uint32_t *);
            SendVerbFn sendVerb = (SendVerbFn)vt[0x120 / 8];
            sendVerb(self, 0xf00u, 0x0au, &hwPcm);
            sendVerb(self, 0xf00u, 0x0bu, &hwFmt);
        }
        if (pcm == 0u && ((hwPcm & 0x20040u) == 0x20040u)) {
            *(uint32_t *)(w + 0x28) = 0x20040u;
        }
        if (fmt == 0u && (hwFmt & 1u)) {
            *(uint32_t *)(w + 0x2c) = hwFmt;
        }
    } else if (wtype == 4u && (nid == 5u || nid == 6u || nid == 7u)) {
        // Digital Pin Complex (NIDs 5/6/7): populate valid HDMI Digital Out Pin Config if firmware left it unset
        const uint32_t cfg = *(const uint32_t *)(w + 0x128);
        if (((cfg >> 20) & 0xfu) != 6u) {
            const uint32_t assoc = (nid == 5u) ? 0x10u : (nid == 6u) ? 0x20u : 0x30u;
            const uint32_t newCfg = 0x18560000u | assoc;
            if (vt && vt[0x318 / 8]) {
                using SetCfgFn = IOReturn (*)(void *, uint32_t);
                SetCfgFn setCfg = (SetCfgFn)vt[0x318 / 8];
                setCfg(self, newCfg);
            }
            *(uint32_t *)(w + 0x128) = newCfg;
        }
    }
    return ret;
}

static bool patchAppleHdaOnce() {
    if (gPatched) return true;

    const OSSymbol *dpSym = OSSymbol::withCStringNoCopy("AppleHDAHDMI_DPDriver");
    if (!dpSym) return false;
    const OSMetaClass *mc = OSMetaClass::getMetaClassWithName(dpSym);
    if (!mc) { dpSym->release(); return false; }

    OSObject *dpObj = OSMetaClass::allocClassWithName(dpSym);
    dpSym->release();
    if (!dpObj) return false;

    static const uint8_t kMsgPrologue[25] = {
        0x55,0x48,0x89,0xe5,0x41,0x57,0x41,0x56,0x41,0x54,0x53,0x48,0x83,0xec,0x10,
        0x49,0x89,0xfe,0x48,0x8b,0xbf,0x88,0x00,0x00,0x00
    };
    static const uint8_t kMsgSwitch[6] = { 0x8d,0x86,0xfd,0x7f,0xc0,0x1f };

    uintptr_t *vt = *(uintptr_t **)dpObj;
    uintptr_t base = 0;
    uint32_t msgSlot = ~0u;
    if (vt) {
        for (uint32_t i = 0; i < 0x300u; ++i) {
            const uintptr_t fn = vt[i];
            if (fn < 0xffffff7f80000000ull) break;
            const uint8_t *p = (const uint8_t *)fn;
            if (memcmp(p, kMsgPrologue, sizeof kMsgPrologue) == 0 &&
                memcmp(p + 0x25, kMsgSwitch, sizeof kMsgSwitch) == 0) {
                base = fn - 0x47418ull;
                msgSlot = i;
                break;
            }
        }
    }

    if (!base) {
        dpObj->release();
        return false;
    }

    if (!OSCompareAndSwap(0, 1, &gPatched)) {
        dpObj->release();
        return true;
    }
    gImageBase = base;

    // 1. Hook AppleHDAHDMI_DPDriver::message, handleValidEDID, engineDP, and DP power slots
    uintptr_t orig = 0;
    if (patchVtableSlot(dpObj, msgSlot * 8u, base + 0x47418ull, (uintptr_t)&wrapMessage, orig)) {
        gOrigMessage = (MessageFn)orig;
        gHookMask |= 0x01u;
    }
    orig = 0;
    if (patchVtableSlot(dpObj, 0xbe0u, base + 0x47bc6ull, (uintptr_t)&wrapValidEdid, orig)) {
        gOrigValidEdid = (ValidEdidFn)orig;
        gHookMask |= 0x02u;
    }
    orig = 0;
    if (patchVtableSlot(dpObj, 0xa38u, base + 0x16118ull, (uintptr_t)&wrapDpSleep, orig)) {
        gOrigDpSleep = (DpPowerFn)orig;
        gHookMask |= 0x08u;
    }
    orig = 0;
    if (patchVtableSlot(dpObj, 0xa30u, base + 0x48696ull, (uintptr_t)&wrapDpIdle, orig)) {
        gOrigDpIdle = (DpPowerFn)orig;
        gHookMask |= 0x10u;
    }
    orig = 0;
    if (patchVtableSlot(dpObj, 0xa28u, base + 0x484feull, (uintptr_t)&wrapDpWake, orig)) {
        gOrigDpWake = (DpPowerFn)orig;
        gHookMask |= 0x20u;
    }
    orig = 0;
    if (patchVtableSlot(dpObj, 0xbf8u, base + 0x4882eull, (uintptr_t)&wrapEngineDp, orig)) {
        gOrigEngineDp = (EngineDpFn)orig;
        gHookMask |= 0x40u;
    }
    dpObj->release();

    // 2. Apply the 5 verified 1-byte Tiger Lake 0x80862812 codec patches in AppleHDA
    uint8_t *img = (uint8_t *)base;
    static const uint8_t kWindow[9] = { 0x8d,0x88,0xfb,0xd7,0x79,0x7f,0x83,0xf9,0x06 };
    static const uint8_t kMask[5]   = { 0xba,0x5c,0x00,0x00,0x00 };
    static const uint8_t kVerb[10]  = { 0xbe,0x08,0x00,0x00,0x00,0xba,0x81,0x07,0x00,0x00 };
    static const uint8_t kFirst[6]  = { 0x41,0xbe,0x02,0x00,0x00,0x00 };
    static const uint8_t kPin[4]    = { 0x49,0x8d,0x7e,0x03 };
    static const uint8_t kLimit[4]  = { 0x49,0x83,0xfe,0x05 };
    static const uint8_t kMark[7]   = { 0xc6,0x83,0x41,0x03,0x00,0x00,0x01 };

    if (memcmp(img + 0x4be9f, kMask, sizeof kMask) == 0 &&
        verifyAndWriteByte(img + 0x4be90, kWindow, sizeof kWindow, 2, 0xf0u)) {
        gPatchMask |= 0x01u;
    }
    if (verifyAndWriteByte(img + 0x7e81e, kVerb, sizeof kVerb, 1, 0x02u)) {
        gPatchMask |= 0x02u;
    }
    if (memcmp(img + 0x7e926, kPin, sizeof kPin) == 0 &&
        memcmp(img + 0x7e8bf, kFirst, sizeof kFirst) == 0 &&
        memcmp(img + 0x7ea7d, kLimit, sizeof kLimit) == 0) {
        if (verifyAndWriteByte(img + 0x7e8bf, kFirst, sizeof kFirst, 2, 0x03u) &&
            verifyAndWriteByte(img + 0x7ea7d, kLimit, sizeof kLimit, 3, 0x04u)) {
            gPatchMask |= 0x04u;
        }
    }
    if (memcmp(img + 0x4e153, kMask, sizeof kMask) == 0 &&
        verifyAndWriteByte(img + 0x4e144, kWindow, sizeof kWindow, 2, 0xeeu)) {
        gPatchMask |= 0x08u;
    }
    if (verifyAndWriteByte(img + 0x5cc89, kMark, sizeof kMark, 6, 0x00u)) {
        gPatchMask |= 0x10u;
    }

    // 3. Hook AppleHDAWidget_80862805::initForNodeID (vtable +0x118, +0x74cc8)
    if (const OSSymbol *wSym = OSSymbol::withCStringNoCopy("AppleHDAWidget_80862805")) {
        if (OSObject *wObj = OSMetaClass::allocClassWithName(wSym)) {
            orig = 0;
            if (patchVtableSlot(wObj, 0x118u, base + 0x74cc8ull, (uintptr_t)&wrapWidgetInit, orig)) {
                gOrigWidgetInit = (WidgetInitFn)orig;
                gHookMask |= 4u;
            }
            wObj->release();
        }
        wSym->release();
    }

    if (IORegistryEntry *root = IORegistryEntry::getRegistryRoot()) {
        root->setProperty("XeGfxHdmiAudioPatchMask", (unsigned long long)gPatchMask, 32);
        root->setProperty("XeGfxHdmiAudioHookMask", (unsigned long long)gHookMask, 32);
    }
    HDALOG("AppleHDA patched: base=0x%llx patches=0x%02x hooks=0x%x",
           (unsigned long long)base, gPatchMask, gHookMask);
    return true;
}

static IOPCIDevice *findIntelIgpu() {
    IOPCIDevice *found = nullptr;
    if (OSDictionary *m = IOService::serviceMatching("IOPCIDevice")) {
        if (OSIterator *it = IOService::getMatchingServices(m)) {
            while (OSObject *o = it->getNextObject()) {
                IOPCIDevice *d = OSDynamicCast(IOPCIDevice, o);
                if (!d) continue;
                const uint16_t vid = d->configRead16(kIOPCIConfigVendorID);
                const uint32_t cls = d->configRead32(kIOPCIConfigRevisionID) >> 8;
                if (vid == 0x8086u && ((cls >> 16) == 0x03u)) {
                    found = d;
                    found->retain();
                    break;
                }
            }
            it->release();
        }
        m->release();
    }
    return found;
}

static void setDataPropU32IfMissing(IOService *obj, const char *key, uint32_t val) {
    if (!obj || !key || obj->getProperty(key)) return;
    if (OSData *d = OSData::withBytes(&val, sizeof val)) {
        obj->setProperty(key, d);
        d->release();
    }
}

static void setDisplayCodecProps(IOService *obj) {
    setDataPropU32IfMissing(obj, "AAPL,DisplayPipe", 1u);
    setDataPropU32IfMissing(obj, "audio-codec-info", 0x00060102u);
}

static void setHdaGfxIfMissing(IOService *obj) {
    if (!obj || obj->getProperty("hda-gfx")) return;
    static const char kHdaGfx[] = "onboard-1";
    if (OSData *d = OSData::withBytes(kHdaGfx, sizeof kHdaGfx)) {
        obj->setProperty("hda-gfx", d);
        d->release();
    }
}

static bool tagHdmiFramebufferOnce() {
    static volatile SInt32 tagged = 0;
    if (tagged) return true;
    OSDictionary *m = IOService::serviceMatching("XeGfxHdmiFramebuffer");
    if (!m) return false;
    IOService *fb = IOService::copyMatchingService(m);
    m->release();
    if (!fb) return false;
    if (OSCompareAndSwap(0, 1, &tagged)) {
        setDataPropU32IfMissing(fb, "AAPL,DisplayPipe", 1u);
        setHdaGfxIfMissing(fb);
        if (IOService *nub = fb->getProvider()) {
            if (nub->metaCast("XeGfxHdmiNub")) {
                setHdaGfxIfMissing(nub);
            }
        }
        HDALOG("tagged XeGfxHdmiFramebuffer (+nub) with AAPL,DisplayPipe=1 & hda-gfx=onboard-1");
    }
    fb->release();
    return true;
}

static void prepareEarlyHardware(IOPCIDevice *hdef) {
    if (!hdef) return;
    if (!gHdaPci) {
        gHdaPci = hdef;
        gHdaPci->retain();
    }

    // 1. Wake GFX0 Display Audio codec (AUD_FREQ_CNTRL 0x65900, AUD_PIN_BUF_CTL 0x48414,
    //    and AUD_CHICKENBIT 0x65f10 bit 15 pulse 0->1->0) and publish AAPL,DisplayPipe +
    //    audio-codec-info on GFX0 so AppleHDAController::findValidDisplayCodec() keeps bit 2
    //    (codec 0x80862812) in status-mask during AppleHDAController::start().
    uint32_t freq0 = 0, chk0 = 0, chk1 = 0, pbuf0 = 0;
    bool igpuOk = false;
    if (IOPCIDevice *igpu = findIntelIgpu()) {
        if (!gGpuPci) {
            gGpuPci = igpu;
            gGpuPci->retain();
        }
        setDisplayCodecProps(igpu);
        if ((igpu->configRead16(kIOPCIConfigCommand) & kIOPCICommandMemorySpace) != 0) {
            if (IOMemoryMap *gmap = igpu->mapDeviceMemoryWithRegister(kIOPCIConfigBaseAddress0, kIOMapInhibitCache)) {
                if (gmap->getLength() >= 0x70000u && gmap->getVirtualAddress()) {
                    volatile uint32_t *mmio = (volatile uint32_t *)gmap->getVirtualAddress();
                    freq0 = mmio[0x65900 / 4];
                    if (freq0 == 0x9010u) {
                        mmio[0x65900 / 4] = 0x8010u;
                        (void)mmio[0x65900 / 4];
                    }
                    pbuf0 = mmio[0x48414 / 4];
                    if (!(pbuf0 & 0x80000000u)) {
                        mmio[0x48414 / 4] = pbuf0 | 0x80000000u;
                        (void)mmio[0x48414 / 4];
                    }
                    chk0 = mmio[0x65f10 / 4];
                    mmio[0x65f10 / 4] = chk0 & ~0x8000u; (void)mmio[0x65f10 / 4]; IODelay(1500);
                    mmio[0x65f10 / 4] = chk0 |  0x8000u; (void)mmio[0x65f10 / 4]; IODelay(1500);
                    mmio[0x65f10 / 4] = chk0 & ~0x8000u; (void)mmio[0x65f10 / 4]; IODelay(500);
                    chk1 = mmio[0x65f10 / 4];
                    igpuOk = true;
                }
                gmap->release();
            }
        }
        igpu->release();
    }

    // 2. Configure HDEF PCI TCSEL (0x44 |= 7) & CGCTL (0x48 &= ~0x40), enable MMIO if needed,
    //    and power up HDA Multi-Link Link 1 (Intel iDisplay Audio) at 96 MHz (SCF=4, SPA=1 -> CPA=1)
    const uint16_t cmd0 = hdef->configRead16(kIOPCIConfigCommand);
    if ((cmd0 & kIOPCICommandMemorySpace) == 0) {
        hdef->configWrite16(kIOPCIConfigCommand, (uint16_t)(cmd0 | kIOPCICommandMemorySpace));
    }
    const uint8_t tc0 = hdef->configRead8(0x44);
    hdef->configWrite8(0x44, (uint8_t)((tc0 & ~0x7u) | 0x7u));
    const uint32_t cg0 = hdef->configRead32(0x48);
    hdef->configWrite32(0x48, cg0 & ~0x40u);

    uint32_t mlOff = 0, lctl0 = 0, lctl1 = 0;
    if (IOMemoryMap *hmap = hdef->mapDeviceMemoryWithRegister(kIOPCIConfigBaseAddress0, kIOMapInhibitCache)) {
        if (hmap->getLength() >= 0x1000u && hmap->getVirtualAddress()) {
            volatile uint32_t *hr = (volatile uint32_t *)hmap->getVirtualAddress();
            const uint32_t hlen = (uint32_t)hmap->getLength();
            uint32_t off = hr[0x14 / 4] & 0xffffu;
            for (unsigned iter = 0; iter < 16 && off >= 0x20u && off + 8u <= hlen; ++iter) {
                const uint32_t hdr = hr[off / 4];
                if (((hdr >> 16) & 0xfffu) == 2u) { mlOff = off; break; }
                const uint32_t next = hdr & 0xffffu;
                if (!next || next == off) break;
                off = next;
            }
            if (mlOff && mlOff + 0x80u <= hlen) {
                const uint32_t lcap = hr[(mlOff + 0x60u) / 4];
                lctl0 = hr[(mlOff + 0x64u) / 4];
                if ((lcap & 0x10u) && ((lctl0 & 0xfu) != 4u || !(lctl0 & 0x10000u))) {
                    hr[(mlOff + 0x64u) / 4] = lctl0 & ~0x10000u;
                    for (unsigned i = 0; i < 50 && (hr[(mlOff + 0x64u) / 4] & 0x800000u); ++i) IODelay(100);
                    const uint32_t v = (hr[(mlOff + 0x64u) / 4] & ~0x1000fu) | 4u;
                    hr[(mlOff + 0x64u) / 4] = v;
                    hr[(mlOff + 0x64u) / 4] = v | 0x10000u;
                    for (unsigned i = 0; i < 50 && !(hr[(mlOff + 0x64u) / 4] & 0x800000u); ++i) IODelay(100);
                }
                lctl1 = hr[(mlOff + 0x64u) / 4];
            }
        }
        hmap->release();
    }

    if (IORegistryEntry *root = IORegistryEntry::getRegistryRoot()) {
        root->setProperty("XeGfxHdmiAudioEarly", igpuOk ? kOSBooleanTrue : kOSBooleanFalse);
        root->setProperty("XeGfxHdmiAudioLink1", (unsigned long long)lctl1, 32);
    }
    HDALOG("prepareEarly: igpu=%d freq=%08x pbuf=%08x chk=%08x->%08x | HDEF cmd=%04x tc=%02x cg=%08x mlOff=%x lctl=%08x->%08x",
           igpuOk ? 1 : 0, freq0, pbuf0, chk0, chk1, cmd0, tc0, cg0, mlOff, lctl0, lctl1);
}

static thread_call_t gPollCall = nullptr;
static unsigned gPollTries = 0;

static void pollPatchAppleHda(thread_call_param_t, thread_call_param_t) {
    if (!gPatched) (void)patchAppleHdaOnce();
    (void)tagHdmiFramebufferOnce();
    ensureDisplayAudioRegs(gHoldStats);

    ++gPollTries;
    if (gPollTries < 520 && gPollCall) {
        const uint32_t intervalMs = (gPollTries <= 200) ? 10u : 25u; // 200*10ms + 320*25ms = 10s
        uint64_t dl = 0;
        clock_interval_to_deadline(intervalMs, kMillisecondScale, &dl);
        thread_call_enter_delayed(gPollCall, dl);
        return;
    }
    publishDataProp("XeGfxHdmiAudioHoldStats", gHoldStats, sizeof gHoldStats);
    snapshotPostRegs();
}

} // namespace

// 1) High-priority probe on HDEF (8086:A0C8): runs strictly BEFORE AppleHDAController::start(), then returns nullptr
class XeGfxHdmiAudioProbe : public IOService {
    OSDeclareDefaultStructors(XeGfxHdmiAudioProbe)
public:
    IOService *probe(IOService *provider, SInt32 *score) override {
        (void)score;
        if (!isXeGfxBoot()) return nullptr;
        static volatile SInt32 ran = 0;
        if (!OSCompareAndSwap(0, 1, &ran)) return nullptr;

        if (IOPCIDevice *hdef = OSDynamicCast(IOPCIDevice, provider)) {
            prepareEarlyHardware(hdef);
        }
        (void)patchAppleHdaOnce();
        (void)tagHdmiFramebufferOnce();
        gPollCall = thread_call_allocate(&pollPatchAppleHda, nullptr);
        if (gPollCall) {
            uint64_t dl = 0;
            clock_interval_to_deadline(10, kMillisecondScale, &dl);
            thread_call_enter_delayed(gPollCall, dl);
        }
        return nullptr; // Always decline so AppleHDAController claims HDEF immediately
    }
};
OSDefineMetaClassAndStructors(XeGfxHdmiAudioProbe, IOService)

// 2) Lightweight resident keeper on IOResources so XNU never unloads our kext while vtable hooks are active
class XeGfxHdmiAudioKeeper : public IOService {
    OSDeclareDefaultStructors(XeGfxHdmiAudioKeeper)
public:
    bool start(IOService *provider) override {
        if (!isXeGfxBoot()) return false;
        if (!IOService::start(provider)) return false;
        setProperty("XeGfxHdmiAudioVersion", "1.1.0");
        setDisplayCodecProps(this);
        registerService();
        return true;
    }
};
OSDefineMetaClassAndStructors(XeGfxHdmiAudioKeeper, IOService)

namespace {

static bool isIntelHdmiCodecFunction(IOService *func) {
    IORegistryEntry *cur = func;
    for (unsigned depth = 0; cur && depth < 4; ++depth) {
        if (OSNumber *vid = OSDynamicCast(OSNumber, cur->getProperty("IOHDACodecVendorID"))) {
            if (vid->unsigned32BitValue() == 0x80862812u) return true;
        }
        if (OSNumber *addr = OSDynamicCast(OSNumber, cur->getProperty("IOHDACodecAddress"))) {
            if (addr->unsigned32BitValue() == 2u) return true;
        }
        cur = cur->getParentEntry(gIOServicePlane);
    }
    return false;
}

static thread_call_t gHoldCall = nullptr;
static IOService *gHeldSelf    = nullptr;
static IOService *gHeldProv    = nullptr;
static unsigned gHoldTries     = 0;
static volatile SInt32 gHoldDone = 0;

static void releaseHeldCodec2(thread_call_param_t, thread_call_param_t) {
    ensureDisplayAudioRegs(nullptr);
    const bool patched = patchAppleHdaOnce();
    if (!patched && ++gHoldTries < 1000 && gHoldCall) { // wait up to 5s (5ms steps) for Codec 0 to load AppleHDA
        uint64_t dl = 0;
        clock_interval_to_deadline(5, kMillisecondScale, &dl);
        thread_call_enter_delayed(gHoldCall, dl);
        return;
    }
    OSCompareAndSwap(0, 1, &gHoldDone);
    if (IORegistryEntry *root = IORegistryEntry::getRegistryRoot()) {
        root->setProperty("XeGfxHdmiAudioPreStartRan", patched ? kOSBooleanTrue : kOSBooleanFalse);
        root->setProperty("XeGfxHdmiAudioPreStartMode", 2ull, 32);
        root->setProperty("XeGfxHdmiAudioPreStartHoldTicks", (unsigned long long)gHoldTries, 32);
    }
    HDALOG("PreStart released held Codec 2 after %u ticks: patched=%d patches=0x%02x hooks=0x%x",
           gHoldTries, patched ? 1 : 0, gPatchMask, gHookMask);

    IOService *selfObj = gHeldSelf; gHeldSelf = nullptr;
    IOService *provObj = gHeldProv; gHeldProv = nullptr;
    if (selfObj) {
        selfObj->terminate(kIOServiceSynchronous);
        selfObj->release();
    }
    if (provObj) {
        provObj->registerService(kIOServiceAsynchronous);
        provObj->release();
    }
}

} // namespace

// 3) Deterministic pre-start barrier on IOHDACodecFunction (GroupType=1, score 10000):
//    AppleHDACodecGeneric::start() calls AppleHDAFunctionGroupFactory::createAppleHDAFunctionGroup(),
//    so patching MUST finish strictly BEFORE AppleHDACodecGeneric::start() runs on Codec 2 (0x80862812).
//    - Codec 0 (ALC257): declined immediately so XNU loads AppleHDA.kext.
//    - Codec 2 (0x80862812): if AppleHDA is already loaded, patches inline and declines;
//      if Codec 2 probed before AppleHDA loaded, temporarily holds Codec 2 (non-blocking) until
//      Codec 0 loads AppleHDA, patches immediately, then terminates & re-registers Codec 2.
class XeGfxHdmiAudioPreStart : public IOService {
    OSDeclareDefaultStructors(XeGfxHdmiAudioPreStart)
public:
    IOService *probe(IOService *provider, SInt32 *score) override {
        (void)score;
        if (!isXeGfxBoot() || !provider) return nullptr;
        if (!isIntelHdmiCodecFunction(provider)) return nullptr;

        ensureDisplayAudioRegs(nullptr);
        const bool patched = patchAppleHdaOnce();
        if (patched || gHoldDone) {
            if (IORegistryEntry *root = IORegistryEntry::getRegistryRoot()) {
                root->setProperty("XeGfxHdmiAudioPreStartRan", patched ? kOSBooleanTrue : kOSBooleanFalse);
                if (!gHoldDone) {
                    root->setProperty("XeGfxHdmiAudioPreStartMode", 1ull, 32);
                }
            }
            HDALOG("PreStart barrier on IOHDACodecFunction (Codec 2): patched=%d holdDone=%d patches=0x%02x hooks=0x%x",
                   patched ? 1 : 0, (int)gHoldDone, gPatchMask, gHookMask);
            return nullptr;
        }
        HDALOG("PreStart holding Codec 2 until AppleHDA loads via Codec 0");
        return this;
    }

    bool start(IOService *provider) override {
        if (!IOService::start(provider)) return false;
        gHeldSelf = this;     gHeldSelf->retain();
        gHeldProv = provider; gHeldProv->retain();
        gHoldTries = 0;
        if (!gHoldCall) gHoldCall = thread_call_allocate(&releaseHeldCodec2, nullptr);
        if (gHoldCall) {
            uint64_t dl = 0;
            clock_interval_to_deadline(5, kMillisecondScale, &dl);
            thread_call_enter_delayed(gHoldCall, dl);
            return true;
        }
        OSCompareAndSwap(0, 1, &gHoldDone);
        gHeldSelf->release(); gHeldSelf = nullptr;
        gHeldProv->release(); gHeldProv = nullptr;
        return false;
    }
};
OSDefineMetaClassAndStructors(XeGfxHdmiAudioPreStart, IOService)
