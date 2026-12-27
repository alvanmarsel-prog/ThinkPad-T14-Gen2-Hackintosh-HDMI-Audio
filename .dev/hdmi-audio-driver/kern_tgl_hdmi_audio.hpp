#pragma once
//
// Tiger Lake-U (8086:9A49 / HDA 8086:A0C8 / Display Codec 8086:2812) HDMI Audio (Iteration 2)
// Opt-in via boot-arg: -wex-tgl-hdmi-audio
// Target: Built-in HDMI on DDI B -> Intel Display Codec 0x80862812, Address 2, Pin 0x06, Converter 0x03
// Includes:
//   - AUD_FREQ_CNTRL (0x65900: 0x9010 -> 0x8010) + HSW_AUD_CHICKENBIT (0x65F10 bit 15) wake pulse
//   - HDEF (8086:A0C8) TCSEL=7 + CGCTL (0x48) MISCBDCGE=0 + HDA Multi-Link Link 1 (iDisp) 96 MHz (SCF=4) + SPA=1
//   - PG3 Power Well reference via AppleIntelPowerWell::enablePowerWellPG(3)
//   - External FB CEA-861 EDID audio gate + audio-codec-info = 0x00060102
//   - Byte-verified AppleHDA 600.2 patches for 0x80862812 (group/node factory, vendor 0x781, pin 0x06, DMA)
//   - Post-boot HDA + GPU register snapshot for live verification
//
#include <Headers/kern_patcher.hpp>
#include <Headers/kern_mach.hpp>
#include <Headers/kern_util.hpp>
#include <IOKit/IOService.h>
#include <IOKit/IORegistryEntry.h>
#include <IOKit/pci/IOPCIDevice.h>
#include <libkern/c++/OSMetaClass.h>
#include <libkern/c++/OSArray.h>
#include <libkern/c++/OSData.h>
#include <kern/thread.h>
#include <kern/clock.h>
#include "kern_tgl_hdmi_tramp.hpp"

namespace TGLHdmiGuard {
	static constexpr uint32_t CodecOffset = 0x158;
	static constexpr mach_vm_address_t MessageAt = 0x47418;
	typedef int (*Message)(void *, uint32_t, void *, void *);
	typedef int (*EngineDP)(void *, void *, int, void *);
	typedef bool (*DpInit)(void *, void *, void *, void *, void *, void *, int, void *);
	typedef int (*WidgetInit)(void *, uint32_t, void *, void *, void *, void *);
	typedef int (*CodecExecVerb)(void *, uint32_t, uint32_t, uint32_t, uint32_t *, uint32_t);
	typedef int (*DpPowerFn)(void *, uint32_t, uint32_t);
	typedef int (*ValidEdidFn)(void *, void *);
	typedef int (*StartDma)(void *, uint32_t);

	static Message original {};
	static EngineDP orgEngineDP {};
	static DpInit orgDpInit {};
	static WidgetInit orgWidgetInit {};
	static DpPowerFn orgDpSleep {};
	static DpPowerFn orgDpWake {};
	static ValidEdidFn orgValidEdid {};
	static StartDma orgStartDma {};
	static mach_vm_address_t imageBase {};
	static uint32_t patches {}; // bit 0 group factory, 1 vendor 0x781, 2 path 0x03->0x06, 3 node factory, 4 engine+0x341
	static uint64_t videoActivityNs {};
	static constexpr uint64_t QuietNs = 1500000000ULL;

	static uint32_t msgLog[8] {};      // count, lastType, avSig(138), pin(147), afg(148), addr(149), ret, hasCodec
	static uint32_t engineLog[8] {};   // calls, lastIndex, (codecAddr<<8)|pin, lastRet, ptrMask, v1b0, v1b8, dpInitCalls
	static uint32_t dpInitLog[8] {};   // calls, lastRet, pathCount, emask(11 bits), eng150Count, eng198, eng33c, eng428
	static uint32_t dpStageLog[8] {};  // stageMask(310|158|188|298|398), eng160, eng180, eng17c, eng184, eng398, assoc28, eng2f4
	static uint32_t dpSlotsLog[8] {};  // ctrl slot[0..6].0x10 + slotHasEngMask
	static uint32_t widgetLog[8] {};   // calls, nid, cachedPcm, livePcm, finalPcm, cachedFmt, liveFmt, mask64
	static uint32_t pinCfgLog[6] {};   // calls, nid, rawCfg, newCfg, setRet, finalCfg
	static uint32_t hotplugLog[8] {};  // calls, vid, afgPwrBef, v781Bef, v781Aft, senseAft, verbRet, engCntAft
	static uint32_t dpSleepLog[8] {};  // skipIdle, realSleep, wakeCalls, lastWakeRet, edidCalls, lastEdidRet, idleCalls, wakePulses
	static uint32_t hotplugHda[6] {};  // GCTL, STATESTS, CORBCTL|RIRBCTL, CGCTL, chkBef, chkAft
	static uint32_t holdStats[4] {};   // cgFixes, tcFixes, pbufFixes, freqFixes
	static DpPowerFn orgDpIdle {};

	static IOPCIDevice *gGpuPci {};
	static IOPCIDevice *gHdaPci {};

	static inline uint64_t nowNs() {
		uint64_t t = 0, ns = 0;
		clock_get_uptime(&t);
		absolutetime_to_nanoseconds(t, &ns);
		return ns;
	}
	static inline void videoActivity() { __atomic_store_n(&videoActivityNs, nowNs(), __ATOMIC_RELAXED); }

	__attribute__((noinline)) static void pulseCodecWakeSafe() {
		if (gHdaPci) {
			const uint32_t cg = gHdaPci->configRead32(0x48);
			if (cg & 0x40u) gHdaPci->configWrite32(0x48, cg & ~0x40u);
			const uint8_t tc = gHdaPci->configRead8(0x44);
			if ((tc & 0x07u) != 0x07u) gHdaPci->configWrite8(0x44, static_cast<uint8_t>((tc & ~0x07u) | 0x07u));
		}
		uint32_t chkBef = 0, chkAft = 0;
		if (gGpuPci && (gGpuPci->configRead16(4) & 2)) {
			auto gmap = gGpuPci->mapDeviceMemoryWithRegister(0x10, kIOMapInhibitCache);
			if (gmap && gmap->getVirtualAddress() && gmap->getLength() >= 0x70000) {
				auto gb = reinterpret_cast<volatile uint8_t *>(gmap->getVirtualAddress());
				auto rd = [&](uint32_t r) { return *reinterpret_cast<volatile uint32_t *>(gb + r); };
				auto wr = [&](uint32_t r, uint32_t v) { *reinterpret_cast<volatile uint32_t *>(gb + r) = v; };
				if (rd(0x65900) == 0x9010u) { wr(0x65900, 0x8010u); (void)rd(0x65900); }
				const uint32_t pb = rd(0x48414);
				if (!(pb & 0x80000000u)) { wr(0x48414, pb | 0x80000000u); (void)rd(0x48414); }
				// Unconditional Linux i915_audio_component_codec_wake_override() pulse: 0 -> 0x8000 -> 0
				chkBef = rd(0x65F10);
				wr(0x65F10, chkBef & ~0x8000u); (void)rd(0x65F10); IODelay(1500);
				wr(0x65F10, chkBef | 0x8000u);  (void)rd(0x65F10); IODelay(1500);
				wr(0x65F10, chkBef & ~0x8000u); (void)rd(0x65F10); IODelay(500);
				chkAft = rd(0x65F10);
				dpSleepLog[7]++;
			}
			if (gmap) gmap->release();
		}
		if (gHdaPci && (gHdaPci->configRead16(4) & 2)) {
			auto hmap = gHdaPci->mapDeviceMemoryWithRegister(0x10, kIOMapInhibitCache);
			if (hmap && hmap->getVirtualAddress() && hmap->getLength() >= 0x100) {
				auto hb = reinterpret_cast<volatile uint8_t *>(hmap->getVirtualAddress());
				hotplugHda[0] = *reinterpret_cast<volatile uint32_t *>(hb + 0x08); // GCTL
				hotplugHda[1] = *reinterpret_cast<volatile uint16_t *>(hb + 0x0E); // STATESTS
				const uint8_t corb = hb[0x4C];
				const uint8_t rirb = hb[0x5C];
				hotplugHda[2] = (static_cast<uint32_t>(corb) << 8) | rirb;
				hotplugHda[3] = gHdaPci->configRead32(0x48);
				hotplugHda[4] = chkBef;
				hotplugHda[5] = chkAft;
				IORegistryEntry::getRegistryRoot()->setProperty("TGLHdmiHotplugHda", hotplugHda, sizeof(hotplugHda));
			}
			if (hmap) hmap->release();
		}
	}

	__attribute__((noinline)) static void rearmCodecForHotplug(void *driver, uint8_t *) {
		auto db = static_cast<uint8_t *>(driver);
		auto afg = *reinterpret_cast<uint8_t **>(db + 0x160);
		auto codec = afg ? *reinterpret_cast<void **>(afg + 0x10) : *reinterpret_cast<void **>(db + CodecOffset);
		if (!codec) return;
		auto cvt = *static_cast<mach_vm_address_t **>(codec);
		if (!cvt) return;
		auto execVerb = reinterpret_cast<CodecExecVerb>(cvt[0x868 / 8]);
		if (!execVerb) return;

		// Keep HDEF clock gating disabled
		if (gHdaPci) {
			const uint32_t cg = gHdaPci->configRead32(0x48);
			if (cg & 0x40u) gHdaPci->configWrite32(0x48, cg & ~0x40u);
		}

		// 1) Probe codec VID; if it timed out (0xe00002d6), pulse 0x65F10 wake signal and retry!
		uint32_t vid = 0, afgPwrBef = 0, vBef = 0, vAft = 0, senseAft = 0, dummy = 0;
		int vret = execVerb(codec, 0x00u, 0xF00u, 0x00u, &vid, 1u);
		if (vret != 0 || vid != 0x80862812u) {
			pulseCodecWakeSafe();
			vid = 0;
			vret = execVerb(codec, 0x00u, 0xF00u, 0x00u, &vid, 1u);
		}
		if (vret != 0 || vid != 0x80862812u) {
			hotplugLog[0]++;
			hotplugLog[1] = vid;
			hotplugLog[6] = static_cast<uint32_t>(vret);
			return;
		}
		(void)execVerb(codec, 0x01u, 0xF05u, 0x00u, &afgPwrBef, 1u);
		if ((afgPwrBef & 0xFFu) != 0u) {
			(void)execVerb(codec, 0x01u, 0x705u, 0x00u, &dummy, 1u);
			IODelay(200);
		}

		// 2) Restore Intel TGL vendor "all-pins" bit (verb 0x781 = 0x03 on NID 0x02) if dropped on disconnect
		(void)execVerb(codec, 0x02u, 0xF81u, 0u, &vBef, 1u);
		if ((vBef & 0x03u) != 0x03u) {
			(void)execVerb(codec, 0x02u, 0x781u, 0x03u, &dummy, 1u);
			IODelay(200);
		}
		(void)execVerb(codec, 0x02u, 0xF81u, 0u, &vAft, 1u);

		// 3) Wake Converter 0x03 & Pin 0x06 to D0, enable OUT (0x40), unmute (0x3, 0xB000), verify ConfigDefault
		(void)execVerb(codec, 0x03u, 0x705u, 0x00u, &dummy, 1u);
		(void)execVerb(codec, 0x06u, 0x705u, 0x00u, &dummy, 1u);
		(void)execVerb(codec, 0x06u, 0x707u, 0x40u, &dummy, 1u);
		(void)execVerb(codec, 0x06u, 0x003u, 0xB000u, &dummy, 1u);

		uint32_t cfg = 0;
		(void)execVerb(codec, 0x06u, 0xF1Cu, 0u, &cfg, 1u);
		if (((cfg >> 20) & 0xFu) != 0x6u) {
			(void)execVerb(codec, 0x06u, 0x71Cu, 0x20u, &dummy, 1u);
			(void)execVerb(codec, 0x06u, 0x71Du, 0x00u, &dummy, 1u);
			(void)execVerb(codec, 0x06u, 0x71Eu, 0x56u, &dummy, 1u);
			(void)execVerb(codec, 0x06u, 0x71Fu, 0x18u, &dummy, 1u);
		}

		// 4) Non-blocking read of Pin 0x06 Presence Detect (bit 31)
		(void)execVerb(codec, 0x06u, 0xF09u, 0u, &senseAft, 1u);

		hotplugLog[0]++;
		hotplugLog[1] = vid;
		hotplugLog[2] = afgPwrBef;
		hotplugLog[3] = vBef;
		hotplugLog[4] = vAft;
		hotplugLog[5] = senseAft;
		hotplugLog[6] = static_cast<uint32_t>(vret);
	}

	static int wrapDpSleep(void *driver, uint32_t newState, uint32_t isSystemSleep) {
		// On HDMI unplug idle sleep (isSystemSleep == 0), keep Intel display codec #2 awake
		// so CORB/RIRB verbs don't hit kIOReturnTimeout (0xe00002d6) on reconnect!
		// On real system S3 sleep / shutdown (isSystemSleep != 0), run original sleep cleanly.
		if (newState == 0u && isSystemSleep == 0u) {
			dpSleepLog[0]++;
			IORegistryEntry::getRegistryRoot()->setProperty("TGLHdmiDpSleepLog", dpSleepLog, sizeof(dpSleepLog));
			return 0;
		}
		dpSleepLog[1]++;
		IORegistryEntry::getRegistryRoot()->setProperty("TGLHdmiDpSleepLog", dpSleepLog, sizeof(dpSleepLog));
		return orgDpSleep(driver, newState, isSystemSleep);
	}

	static int wrapDpIdle(void *driver, uint32_t newState, uint32_t isSystemSleep) {
		dpSleepLog[6]++;
		IORegistryEntry::getRegistryRoot()->setProperty("TGLHdmiDpSleepLog", dpSleepLog, sizeof(dpSleepLog));
		return orgDpIdle(driver, newState, isSystemSleep);
	}

	static int wrapDpWake(void *driver, uint32_t newState, uint32_t isSystemSleep) {
		const int ret = orgDpWake(driver, newState, isSystemSleep);
		dpSleepLog[2]++;
		dpSleepLog[3] = static_cast<uint32_t>(ret);
		IORegistryEntry::getRegistryRoot()->setProperty("TGLHdmiDpSleepLog", dpSleepLog, sizeof(dpSleepLog));
		return ret;
	}

	static int wrapValidEdid(void *driver, void *argument) {
		if (driver && argument) {
			auto arg = static_cast<uint8_t *>(argument);
			if (arg[0x147] == 0x04u && arg[0x149] == 0x02u) arg[0x147] = 0x06u;
			if (arg[0x147] == 0x06u && arg[0x149] == 0x02u) {
				rearmCodecForHotplug(driver, arg);
			}
		}
		const int ret = orgValidEdid(driver, argument);
		if (driver) {
			auto engs = *reinterpret_cast<OSArray **>(static_cast<uint8_t *>(driver) + 0x168);
			hotplugLog[7] = engs ? engs->getCount() : 0u;
			IORegistryEntry::getRegistryRoot()->setProperty("TGLHdmiHotplugLog", hotplugLog, sizeof(hotplugLog));
		}
		dpSleepLog[4]++;
		dpSleepLog[5] = static_cast<uint32_t>(ret);
		IORegistryEntry::getRegistryRoot()->setProperty("TGLHdmiDpSleepLog", dpSleepLog, sizeof(dpSleepLog));
		return ret;
	}

	static int wrapMessage(void *driver, uint32_t type, void *provider, void *argument) {
		const bool isDispMsg = (type >= 0xE03F8003u && type <= 0xE03F800Eu);
		const bool hasCodec = driver && *reinterpret_cast<void **>(static_cast<uint8_t *>(driver) + CodecOffset);
		if (isDispMsg && !hasCodec) {
			msgLog[0]++; msgLog[1] = type; msgLog[7] = 0;
			IORegistryEntry::getRegistryRoot()->setProperty("TGLHdmiMsgLog", msgLog, sizeof(msgLog));
			return 0;
		}
		if (isDispMsg && argument) {
			auto arg = static_cast<uint8_t *>(argument);
			const uint32_t avSig = *reinterpret_cast<const uint32_t *>(arg + 0x138);
			uint8_t pin = arg[0x147];
			const uint8_t afg = arg[0x148];
			const uint8_t addr = arg[0x149];
			// Fix donor pin 0x04 -> 0x06 for Tiger Lake DDI B built-in HDMI
			if (pin == 0x04u && addr == 0x02u) {
				arg[0x147] = 0x06u;
				pin = 0x06u;
			}
			const int ret = original(driver, type, provider, argument);
			msgLog[0]++; msgLog[1] = type; msgLog[2] = avSig; msgLog[3] = pin;
			msgLog[4] = afg; msgLog[5] = addr; msgLog[6] = static_cast<uint32_t>(ret); msgLog[7] = 1;
			IORegistryEntry::getRegistryRoot()->setProperty("TGLHdmiMsgLog", msgLog, sizeof(msgLog));
			return ret;
		}
		return original(driver, type, provider, argument);
	}

	static bool writeByte(uint8_t *at, const uint8_t *expected, size_t expectedLen, size_t index, uint8_t value) {
		if (memcmp(at, expected, expectedLen)) return false;
		if (MachInfo::setKernelWriting(true, KernelPatcher::kernelWriteLock) != KERN_SUCCESS) return false;
		at[index] = value;
		MachInfo::setKernelWriting(false, KernelPatcher::kernelWriteLock);
		return true;
	}

	static void patchCodecClass() {
		auto at = [](mach_vm_address_t offset) { return reinterpret_cast<uint8_t *>(imageBase + offset); };
		static const uint8_t window[] {0x8D, 0x88, 0xFB, 0xD7, 0x79, 0x7F, 0x83, 0xF9, 0x06};
		static const uint8_t mask[]   {0xBA, 0x5C, 0x00, 0x00, 0x00};

		// 1) Group factory (+0x4BE90): 0x80862805 -> 0x80862810 (0xFB -> 0xF0), 0x2812 -> index 2 -> _80862807
		if (!memcmp(at(0x4BE90), window, sizeof(window)) && !memcmp(at(0x4BE9F), mask, sizeof(mask)) &&
			writeByte(at(0x4BE90), window, sizeof(window), 2, 0xF0)) patches |= 1;
		if (!(patches & 1)) return;

		// 2) Vendor verb 0x781 ("enable all pins") (+0x7E81E): node 0x08 -> 0x02 (Tiger Lake)
		static const uint8_t verb[] {0xBE, 0x08, 0x00, 0x00, 0x00, 0xBA, 0x81, 0x07, 0x00, 0x00};
		if (writeByte(at(0x7E81E), verb, sizeof(verb), 1, 0x02)) patches |= 2;

		// 3) Path builder in _80862807: r14=3 (converter 0x03), pin=r14+3=0x06 (Built-in HDMI DDI B), limit=4
		static const uint8_t first[] {0x41, 0xBE, 0x02, 0x00, 0x00, 0x00};
		static const uint8_t pin[]   {0x49, 0x8D, 0x7E, 0x03};
		static const uint8_t limit[] {0x49, 0x83, 0xFE, 0x05};
		if (!memcmp(at(0x7E8BF), first, sizeof(first)) && !memcmp(at(0x7E926), pin, sizeof(pin)) &&
			!memcmp(at(0x7EA7D), limit, sizeof(limit)) &&
			writeByte(at(0x7E8BF), first, sizeof(first), 2, 0x03) &&
			writeByte(at(0x7EA7D), limit, sizeof(limit), 3, 0x04)) patches |= 4;

		// 4) Node factory (+0x4E144): 0x80862805 -> 0x80862812 (0xFB -> 0xEE), 0x2812 -> index 0 -> _80862805
		if (!memcmp(at(0x4E144), window, sizeof(window)) && !memcmp(at(0x4E153), mask, sizeof(mask)) &&
			writeByte(at(0x4E144), window, sizeof(window), 2, 0xEE)) patches |= 8;

		// 5) Clear engine+0x341 DP flag (+0x5CC89: 0x01 -> 0x00)
		static const uint8_t mark[] {0xC6, 0x83, 0x41, 0x03, 0x00, 0x00, 0x01};
		if (writeByte(at(0x5CC89), mark, sizeof(mark), 6, 0x00)) patches |= 16;
	}

	static int wrapStartDma(void *engine, uint32_t flag) {
		for (unsigned i = 0; i < 100; ++i) {
			const uint64_t last = __atomic_load_n(&videoActivityNs, __ATOMIC_RELAXED);
			if (!last || nowNs() - last >= QuietNs) break;
			IOSleep(50);
		}
		return orgStartDma(engine, flag);
	}

	static void hookSlot(void *object, unsigned slot, mach_vm_address_t expected, mach_vm_address_t wrapper, mach_vm_address_t &org) {
		auto table = object ? *static_cast<mach_vm_address_t **>(object) : nullptr;
		if (!table || org || table[slot / 8] != imageBase + expected) return;
		org = table[slot / 8];
		if (MachInfo::setKernelWriting(true, KernelPatcher::kernelWriteLock) != KERN_SUCCESS) { org = 0; return; }
		table[slot / 8] = wrapper;
		MachInfo::setKernelWriting(false, KernelPatcher::kernelWriteLock);
	}

	static int wrapWidgetInit(void *w, uint32_t nid, void *parent, void *codec, void *a5, void *a6) {
		const int ret = orgWidgetInit(w, nid, parent, codec, a5, a6);
		if (!w || ret != 0) return ret;
		auto wb = static_cast<uint8_t *>(w);
		const uint32_t wtype = *reinterpret_cast<const uint32_t *>(wb + 0x20);
		if (wtype == 0u) { // Audio Output Converter (0x02, 0x03, 0x04)
			const uint32_t cachedPcm = *reinterpret_cast<const uint32_t *>(wb + 0x28);
			const uint32_t cachedFmt = *reinterpret_cast<const uint32_t *>(wb + 0x2C);
			const uint32_t mask64 = *reinterpret_cast<const uint32_t *>(wb + 0x64);
			uint32_t livePcm = 0, liveFmt = 0;
			auto vt = *static_cast<mach_vm_address_t **>(w);
			if (vt) {
				auto sendCmd = reinterpret_cast<int (*)(void *, uint32_t, uint32_t, uint32_t *)>(vt[0x120 / 8]);
				if (sendCmd) {
					(void)sendCmd(w, 0xF00u, 0x0Au, &livePcm);
					(void)sendCmd(w, 0xF00u, 0x0Bu, &liveFmt);
				}
			}
			// Restore 48 kHz (bit 6 = 0x40) / 16-bit (bit 17 = 0x20000) PCM if cached mask ended up 0
			if (cachedPcm == 0u && (livePcm & 0x00020040u) == 0x00020040u) {
				*reinterpret_cast<uint32_t *>(wb + 0x28) = 0x00020040u;
			}
			if (cachedFmt == 0u && (liveFmt & 1u)) {
				*reinterpret_cast<uint32_t *>(wb + 0x2C) = liveFmt;
			}
			widgetLog[0]++;
			if (nid == 0x03u || widgetLog[1] != 0x03u) {
				widgetLog[1] = nid;
				widgetLog[2] = cachedPcm;
				widgetLog[3] = livePcm;
				widgetLog[4] = *reinterpret_cast<const uint32_t *>(wb + 0x28);
				widgetLog[5] = cachedFmt;
				widgetLog[6] = liveFmt;
				widgetLog[7] = mask64;
				IORegistryEntry::getRegistryRoot()->setProperty("TGLHdmiWidgetLog", widgetLog, sizeof(widgetLog));
			}
		} else if (wtype == 4u && (nid == 0x05u || nid == 0x06u || nid == 0x07u)) {
			// Pin Complex (0x05/0x06/0x07): Lenovo T14 Gen 2 BIOS leaves Pin 0x06 ConfigDefault
			// with Default Device = 0x0 (LineOut) instead of 0x6 (Digital Other Out / HDMI),
			// causing AppleHDAEngine::init8 to take case 0 (analog LineOut) and fail!
			const uint32_t rawCfg = *reinterpret_cast<const uint32_t *>(wb + 0x128);
			const uint32_t defDev = (rawCfg >> 20) & 0xFu;
			uint32_t newCfg = rawCfg;
			int setRet = 0;
			if (defDev != 0x6u) {
				const uint32_t assocByte = (nid == 0x05u) ? 0x10u : ((nid == 0x06u) ? 0x20u : 0x30u);
				newCfg = 0x18560000u | assocByte;
				auto vt = *static_cast<mach_vm_address_t **>(w);
				if (vt) {
					auto setCfg = reinterpret_cast<int (*)(void *, uint32_t)>(vt[0x318 / 8]);
					if (setCfg) setRet = setCfg(w, newCfg);
				}
				*reinterpret_cast<uint32_t *>(wb + 0x128) = newCfg;
			}
			pinCfgLog[0]++;
			if (nid == 0x06u || pinCfgLog[1] != 0x06u) {
				pinCfgLog[1] = nid;
				pinCfgLog[2] = rawCfg;
				pinCfgLog[3] = newCfg;
				pinCfgLog[4] = static_cast<uint32_t>(setRet);
				pinCfgLog[5] = *reinterpret_cast<const uint32_t *>(wb + 0x128);
				IORegistryEntry::getRegistryRoot()->setProperty("TGLHdmiPinCfgLog", pinCfgLog, sizeof(pinCfgLog));
			}
		}
		return ret;
	}

	static bool wrapDpInit(void *eng, void *drv, void *codec, void *p100, void *pathArr, void *p130, int idx, void *assoc) {
		auto arr = OSDynamicCast(OSArray, static_cast<OSObject *>(pathArr));
		const uint32_t pathCount = arr ? arr->getCount() : 0u;
		const bool ok = orgDpInit(eng, drv, codec, p100, pathArr, p130, idx, assoc);
		auto eb = static_cast<const uint8_t *>(eng);
		uint32_t emask = 0u, psCount = 0u;
		if (eb) {
			if (*reinterpret_cast<void *const *>(eb + 0x418)) emask |= (1u << 0);
			if (*reinterpret_cast<void *const *>(eb + 0x118)) emask |= (1u << 1);
			if (*reinterpret_cast<void *const *>(eb + 0x168)) emask |= (1u << 2);
			if (*reinterpret_cast<void *const *>(eb + 0x120)) emask |= (1u << 3);
			if (*reinterpret_cast<void *const *>(eb + 0x128)) emask |= (1u << 4);
			if (*reinterpret_cast<void *const *>(eb + 0x130)) emask |= (1u << 5);
			if (*reinterpret_cast<void *const *>(eb + 0x138)) emask |= (1u << 6);
			if (*reinterpret_cast<void *const *>(eb + 0x170)) emask |= (1u << 7);
			auto ps = *reinterpret_cast<OSArray *const *>(eb + 0x150);
			if (ps) { emask |= (1u << 8); psCount = ps->getCount(); }
			if (*reinterpret_cast<void *const *>(eb + 0x438)) emask |= (1u << 9);
			if (*reinterpret_cast<void *const *>(eb + 0x490)) emask |= (1u << 10);
		}
		dpInitLog[0]++;
		dpInitLog[1] = ok ? 1u : 0u;
		dpInitLog[2] = pathCount;
		dpInitLog[3] = emask;
		dpInitLog[4] = psCount;
		dpInitLog[5] = eb ? *reinterpret_cast<const uint32_t *>(eb + 0x198) : 0u;
		dpInitLog[6] = eb ? *reinterpret_cast<const uint32_t *>(eb + 0x33C) : 0u;
		dpInitLog[7] = eb ? *reinterpret_cast<const uint32_t *>(eb + 0x428) : 0u;
		IORegistryEntry::getRegistryRoot()->setProperty("TGLHdmiDpInitLog", dpInitLog, sizeof(dpInitLog));
		if (eb) {
			uint32_t smask = 0u;
			if (*reinterpret_cast<const uint32_t *>(eb + 0x310)) smask |= (1u << 0);
			if (*reinterpret_cast<void *const *>(eb + 0x158)) smask |= (1u << 1);
			if (*reinterpret_cast<const uint32_t *>(eb + 0x188)) smask |= (1u << 2);
			if (*reinterpret_cast<void *const *>(eb + 0x298)) smask |= (1u << 3);
			if (*reinterpret_cast<const uint32_t *>(eb + 0x398)) smask |= (1u << 4);
			dpStageLog[0] = smask;
			dpStageLog[1] = *reinterpret_cast<const uint32_t *>(eb + 0x160);
			dpStageLog[2] = *reinterpret_cast<const uint32_t *>(eb + 0x180);
			dpStageLog[3] = *reinterpret_cast<const uint32_t *>(eb + 0x17C);
			dpStageLog[4] = *reinterpret_cast<const uint32_t *>(eb + 0x184);
			dpStageLog[5] = *reinterpret_cast<const uint32_t *>(eb + 0x398);
			dpStageLog[6] = assoc ? *reinterpret_cast<const uint32_t *>(static_cast<const uint8_t *>(assoc) + 0x28) : 0u;
			dpStageLog[7] = *reinterpret_cast<const uint32_t *>(eb + 0x2F4);
			IORegistryEntry::getRegistryRoot()->setProperty("TGLHdmiDpStageLog", dpStageLog, sizeof(dpStageLog));

			auto hdaCtrl = *reinterpret_cast<const uint8_t *const *>(eb + 0x138);
			if (hdaCtrl) {
				uint32_t engMask = 0u;
				for (unsigned s = 0; s < 7; ++s) {
					const uint8_t *slot = hdaCtrl + 0xF20 + s * 0x1A8;
					dpSlotsLog[s] = *reinterpret_cast<const uint32_t *>(slot + 0x10);
					if (*reinterpret_cast<void *const *>(slot)) engMask |= (1u << s);
				}
				dpSlotsLog[7] = engMask;
				IORegistryEntry::getRegistryRoot()->setProperty("TGLHdmiDpSlotsLog", dpSlotsLog, sizeof(dpSlotsLog));
			}
		}
		return ok;
	}

	static int wrapEngineDP(void *driver, void *path, int index, void *association) {
		auto db = static_cast<uint8_t *>(driver);
		uint32_t pmask = 0, v1b0 = 0, v1b8 = 0, caddr = 0xFFu;
		if (db) {
			auto codec = *reinterpret_cast<void **>(db + 0x158);
			if (codec) {
				pmask |= 1;
				auto cvt = *static_cast<mach_vm_address_t **>(codec);
				if (cvt) caddr = reinterpret_cast<uint32_t (*)(void *)>(cvt[0x870 / 8])(codec);
			}
			if (path) pmask |= 2;
			if (*reinterpret_cast<void **>(db + 0x100)) pmask |= 4;
			if (*reinterpret_cast<void **>(db + 0x130)) pmask |= 8;
			auto ctrl = *reinterpret_cast<void **>(db + 0x160);
			if (ctrl) {
				pmask |= 16;
				auto vt = *static_cast<mach_vm_address_t **>(ctrl);
				if (vt) {
					v1b0 = reinterpret_cast<bool (*)(void *)>(vt[0x1b0 / 8])(ctrl) ? 1u : 0u;
					v1b8 = reinterpret_cast<bool (*)(void *)>(vt[0x1b8 / 8])(ctrl) ? 1u : 0u;
				}
			}
		}
		// Hook AppleHDAEngineOutputDP::init(8 args) (+0x5C128) on slot 0xC40 before first call
		if (!orgDpInit) {
			auto dpSym = OSSymbol::withCStringNoCopy("AppleHDAEngineOutputDP");
			auto dpObj = dpSym ? OSMetaClass::allocClassWithName(dpSym) : nullptr;
			if (dpObj) {
				mach_vm_address_t org = 0;
				hookSlot(dpObj, 0xC40, 0x5C128, reinterpret_cast<mach_vm_address_t>(wrapDpInit), org);
				orgDpInit = reinterpret_cast<DpInit>(org);
			}
			if (dpSym) dpSym->release();
		}
		const int result = orgEngineDP(driver, path, index, association);
		const uint32_t pinByte = association ? static_cast<const uint8_t *>(association)[0x147] : 0u;
		engineLog[0]++;
		engineLog[1] = static_cast<uint32_t>(index);
		engineLog[2] = ((caddr & 0xFFu) << 8) | pinByte;
		engineLog[3] = static_cast<uint32_t>(result);
		engineLog[4] = pmask;
		engineLog[5] = v1b0;
		engineLog[6] = v1b8;
		engineLog[7] = dpInitLog[0];
		IORegistryEntry::getRegistryRoot()->setProperty("TGLHdmiEngineLog", engineLog, sizeof(engineLog));
		if (!result && !orgStartDma) {
			auto engines = *reinterpret_cast<OSArray **>(static_cast<uint8_t *>(driver) + 0x168);
			mach_vm_address_t org = 0;
			hookSlot(engines ? engines->getLastObject() : nullptr, 0xC60, 0x20510,
				reinterpret_cast<mach_vm_address_t>(wrapStartDma), org);
			orgStartDma = reinterpret_cast<StartDma>(org);
		}
		return result;
	}

	static bool patchVtable(void *object) {
		static const uint8_t prologue[] {
			0x55, 0x48, 0x89, 0xE5, 0x41, 0x57, 0x41, 0x56, 0x41, 0x54, 0x53, 0x48, 0x83, 0xEC,
			0x10, 0x49, 0x89, 0xFE, 0x48, 0x8B, 0xBF, 0x88, 0x00, 0x00, 0x00
		};
		static const uint8_t switchBase[] {0x8D, 0x86, 0xFD, 0x7F, 0xC0, 0x1F};
		auto table = *static_cast<mach_vm_address_t **>(object);
		for (unsigned i = 0; table && i < 0x300; ++i) {
			const auto target = table[i];
			if (target < 0xFFFFFF7F80000000ULL) break;
			if (memcmp(reinterpret_cast<const void *>(target), prologue, sizeof(prologue)) ||
				memcmp(reinterpret_cast<const void *>(target + 0x25), switchBase, sizeof(switchBase))) continue;
			imageBase = target - MessageAt;
			original = reinterpret_cast<Message>(target);
			if (MachInfo::setKernelWriting(true, KernelPatcher::kernelWriteLock) != KERN_SUCCESS) return false;
			table[i] = reinterpret_cast<mach_vm_address_t>(wrapMessage);
			MachInfo::setKernelWriting(false, KernelPatcher::kernelWriteLock);
			mach_vm_address_t org = 0;
			hookSlot(object, 0xBF8, 0x4882E, reinterpret_cast<mach_vm_address_t>(wrapEngineDP), org);
			orgEngineDP = reinterpret_cast<EngineDP>(org);
			mach_vm_address_t orgS = 0, orgI = 0, orgW = 0, orgE = 0;
			hookSlot(object, 0xA38, 0x16118, reinterpret_cast<mach_vm_address_t>(wrapDpSleep), orgS);
			orgDpSleep = reinterpret_cast<DpPowerFn>(orgS);
			hookSlot(object, 0xA30, 0x48696, reinterpret_cast<mach_vm_address_t>(wrapDpIdle), orgI);
			orgDpIdle = reinterpret_cast<DpPowerFn>(orgI);
			hookSlot(object, 0xA28, 0x484FE, reinterpret_cast<mach_vm_address_t>(wrapDpWake), orgW);
			orgDpWake = reinterpret_cast<DpPowerFn>(orgW);
			hookSlot(object, 0xBE0, 0x47BC6, reinterpret_cast<mach_vm_address_t>(wrapValidEdid), orgE);
			orgValidEdid = reinterpret_cast<ValidEdidFn>(orgE);
			patchCodecClass();
			// Hook AppleHDAWidget_80862805::init (+0x74CC8) on slot 0x118 before codec #2 initializes
			if (!orgWidgetInit) {
				auto wSym = OSSymbol::withCStringNoCopy("AppleHDAWidget_80862805");
				auto wObj = wSym ? OSMetaClass::allocClassWithName(wSym) : nullptr;
				if (wObj) {
					mach_vm_address_t worg = 0;
					hookSlot(wObj, 0x118, 0x74CC8, reinterpret_cast<mach_vm_address_t>(wrapWidgetInit), worg);
					orgWidgetInit = reinterpret_cast<WidgetInit>(worg);
				}
				if (wSym) wSym->release();
			}
			return true;
		}
		return false;
	}

	__attribute__((noinline)) static void snapshotPostBoot() {
		auto root = IORegistryEntry::getRegistryRoot();
		if (gHdaPci && (gHdaPci->configRead16(4) & 2)) {
			auto hmap = gHdaPci->mapDeviceMemoryWithRegister(0x10, kIOMapInhibitCache);
			if (hmap && hmap->getVirtualAddress() && hmap->getLength() >= 0x1000) {
				auto hb = reinterpret_cast<volatile uint8_t *>(hmap->getVirtualAddress());
				auto hrd = [&](uint32_t r) { return *reinterpret_cast<volatile uint32_t *>(hb + r); };
				uint32_t post[10] {};
				post[0] = hrd(0x08); // GCTL
				post[1] = *reinterpret_cast<volatile uint16_t *>(hb + 0x0E); // STATESTS
				post[2] = gHdaPci->configRead32(0x48); // CGCTL
				post[3] = gHdaPci->configRead8(0x44);  // TCSEL
				uint32_t capOff = hrd(0x14) & 0xFFFFu; // LLCH is at HDA BAR0 + 0x14
				uint32_t mlOff = 0, ppOff = 0;
				for (unsigned s = 0; s < 16 && capOff >= 0x20 && capOff + 8 <= hmap->getLength(); ++s) {
					const uint32_t ch = hrd(capOff);
					const uint32_t id = (ch >> 16) & 0xFFFu;
					if (id == 0x2u) mlOff = capOff;
					if (id == 0x3u) ppOff = capOff;
					const uint32_t nxt = ch & 0xFFFFu;
					if (!nxt || nxt == capOff) break;
					capOff = nxt;
				}
				post[4] = mlOff;
				post[5] = ppOff ? hrd(ppOff + 0x04) : 0; // PPCTL
				if (mlOff && mlOff + 0x80 <= hmap->getLength()) {
					post[6] = hrd(mlOff + 0x40); // L0 LCAP
					post[7] = hrd(mlOff + 0x44); // L0 LCTL
					post[8] = hrd(mlOff + 0x60); // L1 LCAP
					post[9] = hrd(mlOff + 0x64); // L1 LCTL
				}
				root->setProperty("TGLHdmiHdaPost", post, sizeof(post));
			}
			if (hmap) hmap->release();
		}
		if (gGpuPci && (gGpuPci->configRead16(4) & 2)) {
			auto gmap = gGpuPci->mapDeviceMemoryWithRegister(0x10, kIOMapInhibitCache);
			if (gmap && gmap->getVirtualAddress() && gmap->getLength() >= 0x70000) {
				auto gb = reinterpret_cast<volatile uint8_t *>(gmap->getVirtualAddress());
				auto grd = [&](uint32_t r) { return *reinterpret_cast<volatile uint32_t *>(gb + r); };
				uint32_t gp[6] {grd(0x45400), grd(0x45404), grd(0x48414), grd(0x650C0), grd(0x65900), grd(0x65F10)};
				root->setProperty("TGLHdmiGpuPost", gp, sizeof(gp));
			}
			if (gmap) gmap->release();
		}
	}

	static void waitThread(void *, wait_result_t) {
		bool patched = false;
		IOMemoryMap *gmap = nullptr;
		volatile uint8_t *gb = nullptr;
		if (gGpuPci && (gGpuPci->configRead16(4) & 2)) {
			gmap = gGpuPci->mapDeviceMemoryWithRegister(0x10, kIOMapInhibitCache);
			if (gmap && gmap->getVirtualAddress() && gmap->getLength() >= 0x70000) {
				gb = reinterpret_cast<volatile uint8_t *>(gmap->getVirtualAddress());
			}
		}
		// Phase A (first ~8s of boot):
		//  1) Patch AppleHDA 600.2 as soon as MetaClass appears
		//  2) Hold HDEF CGCTL.MISCBDCGE=0 + TCSEL=7 + GPU AUD_FREQ (0x65900=0x8010)
		//     (Do NOT force 0x65F10 bit 15 stuck high — Intel wake signal must be allowed to clear!)
		for (unsigned i = 0; i < 640; ++i) {
			if (!patched) {
				auto name = OSSymbol::withCStringNoCopy("AppleHDAHDMI_DPDriver");
				const bool present = name && OSMetaClass::getMetaClassWithName(name);
				if (present) {
					auto object = OSMetaClass::allocClassWithName(name);
					const bool ok = object && patchVtable(object);
					auto root = IORegistryEntry::getRegistryRoot();
					root->setProperty("TGLHdmiGuardReady", ok);
					root->setProperty("TGLHdmiPatches", patches, 32);
					patched = true;
				}
				if (name) name->release();
			}
			if (gHdaPci) {
				const uint32_t cg = gHdaPci->configRead32(0x48);
				if (cg & 0x40u) {
					gHdaPci->configWrite32(0x48, cg & ~0x40u);
					holdStats[0]++;
				}
				const uint8_t tc = gHdaPci->configRead8(0x44);
				if ((tc & 0x07u) != 0x07u) {
					gHdaPci->configWrite8(0x44, static_cast<uint8_t>((tc & ~0x07u) | 0x07u));
					holdStats[1]++;
				}
			}
			if (gb) {
				const uint32_t frq = *reinterpret_cast<volatile uint32_t *>(gb + 0x65900);
				if (frq == 0x9010u) {
					*reinterpret_cast<volatile uint32_t *>(gb + 0x65900) = 0x8010u;
					(void)*reinterpret_cast<volatile uint32_t *>(gb + 0x65900);
					holdStats[3]++;
				}
				const uint32_t pbuf = *reinterpret_cast<volatile uint32_t *>(gb + 0x48414);
				if (!(pbuf & 0x80000000u)) {
					*reinterpret_cast<volatile uint32_t *>(gb + 0x48414) = pbuf | 0x80000000u;
					(void)*reinterpret_cast<volatile uint32_t *>(gb + 0x48414);
					holdStats[2]++;
				}
			}
			IOSleep(i < 400 ? 5 : 25);
		}
		if (gmap) {
			gmap->release();
			gmap = nullptr;
			gb = nullptr;
		}
		IORegistryEntry::getRegistryRoot()->setProperty("TGLHdmiHoldStats", holdStats, sizeof(holdStats));
		// After boot settles, capture post-boot HDA + GPU display audio registers for verification
		IOSleep(10000);
		snapshotPostBoot();
		thread_terminate(current_thread());
	}

	__attribute__((noinline)) static void start(IOPCIDevice *gpu, IOPCIDevice *hda) {
		static bool started = false;
		if (started) return;
		started = true;
		gGpuPci = gpu;
		gHdaPci = hda;
		thread_t thread {};
		if (kernel_thread_start(waitThread, nullptr, &thread) == KERN_SUCCESS) thread_deallocate(thread);
	}
}

namespace TGLHdmiAudio {
	static constexpr uint32_t PgCountOffset = 0x20;
	static constexpr uint32_t FbIndexOffset = 0x1DC;
	static constexpr uint32_t FbAudioOffset = 0x424C;
	static constexpr uint32_t BuiltinHdmiCodecInfo = 0x00060102u; // Pin 0x06 (DDI B), AFG 0x01, Codec Addr 0x02

	static mach_vm_address_t orgPowerInit {}, enablePG {}, disablePG {}, orgEnablePG {};
	static mach_vm_address_t orgOnlineInfo {}, orgSetupResources {}, readDDC {}, orgAudioProps {}, orgHwEnableAudio {}, orgHwDisableBuf {};
	static mach_vm_address_t orgHwSave {}, orgHwRestore {};
	static void *gPowerWell {};
	static volatile bool gPg3Held = false;
	static volatile bool gInSystemSleep = false;
	static bool sinkAudio[4] {};
	static uint32_t hwAudLog[8] {}; // calls, frqBef, frqAft, eldVld, chkBef, chkAft, pw2, cgctl
	static uint32_t pgAudLog[4] {}; // calls, pg3Calls, freqFixes, cgFixes
	static uint32_t s3Log[4] {};    // saveCalls, restoreCalls, pg3Releases, pg3Reacquires
	static uint32_t bufSkipCount {};

	// Stage 1: Early hardware prep in processKernel (before AppleHDAController reset)
	__attribute__((noinline)) static void prepareEarly(IOPCIDevice *gpu, IOPCIDevice *hda) {
		auto root = IORegistryEntry::getRegistryRoot();

		// Patch AppleHDA 600.2 as early as possible (before codec #2 probe on native Sequoia)
		TGLHdmiGuard::start(gpu, hda);

		// 1) Display MMIO FIRST: fix AUD_FREQ_CNTRL (0x65900: 0x9010 -> 0x8010) & pulse codec wake (0x65F10 bit 15)
		if (gpu && (gpu->configRead16(4) & 2)) {
			auto map = gpu->mapDeviceMemoryWithRegister(0x10, kIOMapInhibitCache);
			if (map && map->getVirtualAddress() && map->getLength() >= 0x70000) {
				auto base = reinterpret_cast<volatile uint8_t *>(map->getVirtualAddress());
				auto rd = [&](uint32_t r) { return *reinterpret_cast<volatile uint32_t *>(base + r); };
				auto wr = [&](uint32_t r, uint32_t v) { *reinterpret_cast<volatile uint32_t *>(base + r) = v; };

				uint32_t regs[10] {};
				regs[0] = rd(0x65020); // AUD_VID_DID (0x80862812)
				regs[1] = rd(0x65900); // AUD_FREQ_CNTRL before
				regs[2] = rd(0x65F10); // HSW_AUD_CHICKENBIT before
				regs[3] = rd(0x45400); // PWR_WELL_CTL1
				regs[4] = rd(0x45404); // PWR_WELL_CTL2
				regs[5] = rd(0x48414); // AUDIO_PIN_BUF_CTL
				regs[6] = rd(0x650C0); // AUD_PIN_ELD_CP_VLD

				if (regs[1] == 0x9010u) {
					wr(0x65900, 0x8010u);
					(void)rd(0x65900);
				}
				uint32_t chk = rd(0x65F10);
				wr(0x65F10, chk & ~0x8000u);
				(void)rd(0x65F10);
				IODelay(1500);
				wr(0x65F10, chk | 0x8000u);
				(void)rd(0x65F10);
				IODelay(1500);

				regs[7] = rd(0x65900); // AUD_FREQ_CNTRL after
				regs[8] = rd(0x65F10); // HSW_AUD_CHICKENBIT after
				regs[9] = 0x54474C32u; // "TGL2" marker
				root->setProperty("TGLHdmiEarlyRegs", regs, sizeof(regs));
			}
			if (map) map->release();
		}

		// 2) HDEF (8086:A0C8): TCSEL=7 + clear CGCTL (0x48) bit 6 (MISCBDCGE=0) + ML Link 1 (iDisp) 96MHz + SPA=1
		if (hda) {
			const uint16_t cmd = hda->configRead16(4);
			root->setProperty("TGLHdmiHdaCmd", cmd, 32);

			const uint8_t tcselBefore = hda->configRead8(0x44);
			const uint8_t tcselAfter = static_cast<uint8_t>((tcselBefore & ~0x07u) | 0x07u);
			hda->configWrite8(0x44, tcselAfter);
			const uint8_t tcselVerify = hda->configRead8(0x44);
			const uint32_t tcselRec = (static_cast<uint32_t>(tcselBefore) << 16) |
				(static_cast<uint32_t>(tcselAfter) << 8) | tcselVerify;
			root->setProperty("TGLHdmiTcsel", tcselRec, 32);

			const uint32_t cgBefore = hda->configRead32(0x48);
			const uint32_t cgAfter = cgBefore & ~0x40u; // Clear MISCBDCGE (bit 6)
			hda->configWrite32(0x48, cgAfter);
			const uint32_t cgVerify = hda->configRead32(0x48);
			uint32_t cgRec[3] {cgBefore, cgAfter, cgVerify};
			root->setProperty("TGLHdmiCgctl", cgRec, sizeof(cgRec));

			// Ensure Memory Space Enable (MSE) if needed? Read-only check first; map if MSE=1
			if (cmd & 2) {
				auto hmap = hda->mapDeviceMemoryWithRegister(0x10, kIOMapInhibitCache);
				if (hmap && hmap->getVirtualAddress() && hmap->getLength() >= 0x1000) {
					auto hb = reinterpret_cast<volatile uint8_t *>(hmap->getVirtualAddress());
					auto hrd = [&](uint32_t r) { return *reinterpret_cast<volatile uint32_t *>(hb + r); };
					auto hwr = [&](uint32_t r, uint32_t v) { *reinterpret_cast<volatile uint32_t *>(hb + r) = v; };

					uint32_t hregs[12] {};
					hregs[0] = hrd(0x08); // GCTL
					hregs[1] = *reinterpret_cast<volatile uint16_t *>(hb + 0x0E); // STATESTS
					const uint32_t llch = hrd(0x14); // LLCH is at HDA BAR0 + 0x14
					hregs[2] = llch;
					uint32_t capOff = llch & 0xFFFFu;
					uint32_t mlOff = 0, ppOff = 0;
					for (unsigned step = 0; step < 16 && capOff >= 0x20 && capOff + 8 <= hmap->getLength(); ++step) {
						const uint32_t ch = hrd(capOff);
						const uint32_t id = (ch >> 16) & 0xFFFu;
						if (id == 0x2u) mlOff = capOff;
						if (id == 0x3u) ppOff = capOff;
						const uint32_t next = ch & 0xFFFFu;
						if (!next || next == capOff) break;
						capOff = next;
					}
					hregs[3] = mlOff;
					hregs[4] = ppOff ? hrd(ppOff + 0x04) : 0; // PPCTL
					if (mlOff && mlOff + 0x80 <= hmap->getLength()) {
						hregs[5] = hrd(mlOff + 0x04); // MLCD
						const uint32_t l0 = mlOff + 0x40;
						const uint32_t l1 = mlOff + 0x60;
						hregs[6] = hrd(l0 + 0x00); // L0 LCAP
						hregs[7] = hrd(l0 + 0x04); // L0 LCTL
						hregs[8] = hrd(l1 + 0x00); // L1 (iDisp) LCAP
						const uint32_t l1ctlBefore = hrd(l1 + 0x04);
						hregs[9] = l1ctlBefore;

						// If Link 1 supports 96 MHz (LCAP bit 4 = 0x10), ensure SCF=4 (96 MHz) & SPA=1 (bit 16)
						if ((hregs[8] & 0x10u) && (((l1ctlBefore & 0x0Fu) != 4u) || !(l1ctlBefore & 0x10000u))) {
							hwr(l1 + 0x04, l1ctlBefore & ~0x10000u);
							for (unsigned w = 0; w < 50; ++w) {
								if (!(hrd(l1 + 0x04) & 0x800000u)) break;
								IODelay(100);
							}
							const uint32_t scfVal = (hrd(l1 + 0x04) & ~0x0001000Fu) | 0x00000004u;
							hwr(l1 + 0x04, scfVal);
							hwr(l1 + 0x04, scfVal | 0x10000u);
							for (unsigned w = 0; w < 50; ++w) {
								if (hrd(l1 + 0x04) & 0x800000u) break;
								IODelay(100);
							}
						}
						hregs[10] = hrd(l1 + 0x04); // L1 LCTL after
						hregs[11] = 0x48444132u;    // "HDA2"
					}
					root->setProperty("TGLHdmiHdaRegs", hregs, sizeof(hregs));
				}
				if (hmap) hmap->release();
			}
		}
	}

	// Synchronous Linux i915 intel_audio_component_get_power() equivalent:
	// the exact microsecond PG3 turns on, restore AUD_FREQ_CNTRL (0x65900=0x8010),
	// AUD_PIN_BUF_ENABLE (0x48414 bit 31), and HDEF CGCTL.MISCBDCGE=0 before codec #2 probe!
	__attribute__((noinline)) static void wrapEnablePowerWellPG(void *power, uint32_t pg) {
		reinterpret_cast<void (*)(void *, uint32_t)>(orgEnablePG)(power, pg);
		if (gInSystemSleep) return;
		pgAudLog[0]++;
		if (pg >= 3u) pgAudLog[1]++;
		if (TGLHdmiGuard::gGpuPci && (TGLHdmiGuard::gGpuPci->configRead16(4) & 2)) {
			auto map = TGLHdmiGuard::gGpuPci->mapDeviceMemoryWithRegister(0x10, kIOMapInhibitCache);
			if (map && map->getVirtualAddress() && map->getLength() >= 0x70000) {
				auto base = reinterpret_cast<volatile uint8_t *>(map->getVirtualAddress());
				const uint32_t frq = *reinterpret_cast<volatile uint32_t *>(base + 0x65900);
				if (frq == 0x9010u) {
					*reinterpret_cast<volatile uint32_t *>(base + 0x65900) = 0x8010u;
					(void)*reinterpret_cast<volatile uint32_t *>(base + 0x65900);
					pgAudLog[2]++;
				}
				const uint32_t pbuf = *reinterpret_cast<volatile uint32_t *>(base + 0x48414);
				if (!(pbuf & 0x80000000u)) {
					*reinterpret_cast<volatile uint32_t *>(base + 0x48414) = pbuf | 0x80000000u;
					(void)*reinterpret_cast<volatile uint32_t *>(base + 0x48414);
				}
				// Only pulse codec wake on initial boot calls, never stall S3 wake
				if (pg >= 3u && pgAudLog[0] <= 12u) {
					const uint32_t chk = *reinterpret_cast<volatile uint32_t *>(base + 0x65F10);
					if ((chk & 0xC0000000u) == 0u) {
						*reinterpret_cast<volatile uint32_t *>(base + 0x65F10) = chk & ~0x8000u;
						(void)*reinterpret_cast<volatile uint32_t *>(base + 0x65F10);
						IODelay(1000);
						*reinterpret_cast<volatile uint32_t *>(base + 0x65F10) = chk | 0x8000u;
						(void)*reinterpret_cast<volatile uint32_t *>(base + 0x65F10);
						IODelay(1000);
						*reinterpret_cast<volatile uint32_t *>(base + 0x65F10) = chk & ~0x8000u;
						(void)*reinterpret_cast<volatile uint32_t *>(base + 0x65F10);
					}
				}
			}
			if (map) map->release();
		}
		if (TGLHdmiGuard::gHdaPci) {
			const uint32_t cg = TGLHdmiGuard::gHdaPci->configRead32(0x48);
			if (cg & 0x40u) {
				TGLHdmiGuard::gHdaPci->configWrite32(0x48, cg & ~0x40u);
				pgAudLog[3]++;
			}
			const uint8_t tc = TGLHdmiGuard::gHdaPci->configRead8(0x44);
			if ((tc & 0x07u) != 0x07u) {
				TGLHdmiGuard::gHdaPci->configWrite8(0x44, static_cast<uint8_t>((tc & ~0x07u) | 0x07u));
			}
		}
		if (pgAudLog[0] <= 24u) {
			IORegistryEntry::getRegistryRoot()->setProperty("TGLHdmiPgEnableLog", pgAudLog, sizeof(pgAudLog));
		}
	}

	// Stage 2A: Keep PG3 powered cleanly using Apple's own enablePowerWellPG(3)
	static void wrapPowerInit(void *power, void *controller) {
		reinterpret_cast<void (*)(void *, void *)>(orgPowerInit)(power, controller);
		static bool done = false;
		if (!power || done) return;
		done = true;
		gPowerWell = power;
		auto counts = reinterpret_cast<const uint32_t *>(static_cast<uint8_t *>(power) + PgCountOffset);
		uint32_t record[8] {counts[0], counts[1], counts[2], counts[3], 0, 0, 0, 0};
		gPg3Held = true;
		if (orgEnablePG) wrapEnablePowerWellPG(power, 3);
		else reinterpret_cast<void (*)(void *, uint32_t)>(enablePG)(power, 3);
		for (unsigned i = 0; i < 4; ++i) record[4 + i] = counts[i];
		IORegistryEntry::getRegistryRoot()->setProperty("TGLHdmiPowerCounts", record, sizeof(record));
	}

	// Background post-wake thread: lets S3 wake complete 100% untouched (counts[1..3]==0 -> enableDisplayEngine),
	// then re-acquires PG3 and restores HDMI display audio clock/buffer registers cleanly.
	static void postWakeRearmThread(void *, wait_result_t) {
		IOSleep(1500);
		if (!gInSystemSleep && !gPg3Held && gPowerWell && orgEnablePG) {
			gPg3Held = true;
			wrapEnablePowerWellPG(gPowerWell, 3);
			s3Log[3]++;
			IORegistryEntry::getRegistryRoot()->setProperty("TGLHdmiS3Log", s3Log, sizeof(s3Log));
		}
		thread_terminate(current_thread());
	}

	static uint32_t wrapHwSaveState(void *controller) {
		gInSystemSleep = true;
		s3Log[0]++;
		// Release our extra PG3 refcount BEFORE S3 sleep so counts[1..3] reach 0 cleanly
		// and AppleIntelPowerWell::enablePowerWellPG() runs enableDisplayEngine() on wake!
		if (gPg3Held && gPowerWell && disablePG) {
			gPg3Held = false;
			reinterpret_cast<void (*)(void *, uint32_t)>(disablePG)(gPowerWell, 3);
			s3Log[2]++;
		}
		return reinterpret_cast<uint32_t (*)(void *)>(orgHwSave)(controller);
	}

	static uint32_t wrapHwRestoreState(void *controller) {
		const uint32_t ret = reinterpret_cast<uint32_t (*)(void *)>(orgHwRestore)(controller);
		gInSystemSleep = false;
		s3Log[1]++;
		thread_t th {};
		if (kernel_thread_start(postWakeRearmThread, nullptr, &th) == KERN_SUCCESS) {
			thread_deallocate(th);
		}
		return ret;
	}

	// Stage 2B: External FB EDID CEA-861 Basic Audio gate + audio-codec-info (Pin 0x06)
	static uint64_t wrapOnlineInfo(void *fb, void *path, uint8_t *online, uint8_t *edid) {
		TGLHdmiGuard::videoActivity();
		const auto result = reinterpret_cast<uint64_t (*)(void *, void *, uint8_t *, uint8_t *)>(orgOnlineInfo)(fb, path, online, edid);
		auto bytes = static_cast<uint8_t *>(fb);
		if (!bytes) return result;
		const uint32_t idx = *reinterpret_cast<const uint32_t *>(bytes + FbIndexOffset);
		if (idx == 0 || idx >= 4) return result;

		bool hasAudio = false;
		if (path && online && *online && edid && !edid[0] && edid[1] == 0xFF && edid[0x7E] < 8) {
			const uint32_t exts = edid[0x7E];
			uint8_t block[128] {};
			for (uint32_t i = 0; i < exts; ++i) {
				uint64_t len = sizeof(block);
				if (reinterpret_cast<uint32_t (*)(void *, uint32_t, uint8_t *, uint64_t *, uint32_t, void *)>(readDDC)(
					fb, i + 2, block, &len, 0, path)) break;
				if (block[0] != 2) continue;
				hasAudio = block[1] >= 2 && (block[3] & 0x40);
				break;
			}
		}
		sinkAudio[idx] = hasAudio;
		if (hasAudio) bytes[FbAudioOffset] = 1;
		IORegistryEntry::getRegistryRoot()->setProperty("TGLHdmiSinkAudio", hasAudio);
		return result;
	}

	static void wrapSetupResources(void *fb) {
		TGLHdmiGuard::videoActivity();
		reinterpret_cast<void (*)(void *)>(orgSetupResources)(fb);
		auto bytes = static_cast<uint8_t *>(fb);
		if (!bytes) return;
		const uint32_t idx = *reinterpret_cast<const uint32_t *>(bytes + FbIndexOffset);
		if (idx > 0 && idx < 4 && sinkAudio[idx]) bytes[FbAudioOffset] = 1;
	}

	static uint32_t wrapAudioProperties(void *fb) {
		const auto result = reinterpret_cast<uint32_t (*)(void *)>(orgAudioProps)(fb);
		auto bytes = static_cast<uint8_t *>(fb);
		if (!bytes) return result;
		const uint32_t idx = *reinterpret_cast<const uint32_t *>(bytes + FbIndexOffset);
		if (idx == 0 || idx >= 4) return result;

		auto entry = static_cast<IORegistryEntry *>(fb);
		uint32_t raw = 0;
		if (auto data = OSDynamicCast(OSData, entry->getProperty("audio-codec-info"))) {
			if (data->getLength() == sizeof(uint32_t))
				raw = *static_cast<const uint32_t *>(data->getBytesNoCopy());
		}
		auto root = IORegistryEntry::getRegistryRoot();
		root->setProperty("TGLHdmiCodecInfoRaw", raw, 32);

		if (sinkAudio[idx] && raw != BuiltinHdmiCodecInfo) {
			uint32_t val = BuiltinHdmiCodecInfo;
			entry->setProperty("audio-codec-info", &val, sizeof(val));
			root->setProperty("TGLHdmiCodecInfoFinal", val, 32);
		} else {
			root->setProperty("TGLHdmiCodecInfoFinal", raw, 32);
		}
		return result;
	}

	// Prevent AppleIntelFramebufferController::hwDisableAudioBuffer() from clearing
	// AUD_PIN_BUF_CTL (0x48414) bit 31 on HDMI unplug, which severs the electrical iDisp HDA
	// link and causes permanent kIOReturnTimeout (0xe00002d6) on reconnect!
	// During real S3 system sleep, let the original run cleanly.
	static void wrapHwDisableAudioBuffer(void *controller) {
		if (gInSystemSleep && orgHwDisableBuf) {
			reinterpret_cast<void (*)(void *)>(orgHwDisableBuf)(controller);
			return;
		}
		bufSkipCount++;
		IORegistryEntry::getRegistryRoot()->setProperty("TGLHdmiBufSkipCount", bufSkipCount, 32);
	}

	static void wrapHwEnableAudio(void *controller, void *fb, void *path) {
		reinterpret_cast<void (*)(void *, void *, void *)>(orgHwEnableAudio)(controller, fb, path);
		if (TGLHdmiGuard::gHdaPci) {
			const uint32_t cg = TGLHdmiGuard::gHdaPci->configRead32(0x48);
			if (cg & 0x40u) TGLHdmiGuard::gHdaPci->configWrite32(0x48, cg & ~0x40u);
			const uint8_t tc = TGLHdmiGuard::gHdaPci->configRead8(0x44);
			if ((tc & 0x07u) != 0x07u)
				TGLHdmiGuard::gHdaPci->configWrite8(0x44, static_cast<uint8_t>((tc & ~0x07u) | 0x07u));
		}
		if (TGLHdmiGuard::gGpuPci && (TGLHdmiGuard::gGpuPci->configRead16(4) & 2)) {
			auto map = TGLHdmiGuard::gGpuPci->mapDeviceMemoryWithRegister(0x10, kIOMapInhibitCache);
			if (map && map->getVirtualAddress() && map->getLength() >= 0x70000) {
				auto base = reinterpret_cast<volatile uint8_t *>(map->getVirtualAddress());
				auto rd = [&](uint32_t r) { return *reinterpret_cast<volatile uint32_t *>(base + r); };
				auto wr = [&](uint32_t r, uint32_t v) { *reinterpret_cast<volatile uint32_t *>(base + r) = v; };
				const uint32_t bef = rd(0x65900);
				if (bef == 0x9010u) {
					wr(0x65900, 0x8010u);
					(void)rd(0x65900);
				}
				const uint32_t pbuf = rd(0x48414);
				if (!(pbuf & 0x80000000u)) {
					wr(0x48414, pbuf | 0x80000000u);
					(void)rd(0x48414);
				}
				const uint32_t chkBef = rd(0x65F10);
				if ((chkBef & 0xC0000000u) == 0u) {
					wr(0x65F10, chkBef & ~0x8000u); (void)rd(0x65F10); IODelay(1000);
					wr(0x65F10, chkBef | 0x8000u);  (void)rd(0x65F10); IODelay(1000);
					wr(0x65F10, chkBef & ~0x8000u); (void)rd(0x65F10);
				}
				hwAudLog[0]++;
				hwAudLog[1] = bef;
				hwAudLog[2] = rd(0x65900);
				hwAudLog[3] = rd(0x650C0);
				hwAudLog[4] = chkBef;
				hwAudLog[5] = rd(0x65F10);
				hwAudLog[6] = rd(0x45404);
				hwAudLog[7] = TGLHdmiGuard::gHdaPci ? TGLHdmiGuard::gHdaPci->configRead32(0x48) : 0u;
				IORegistryEntry::getRegistryRoot()->setProperty("TGLHdmiHwEnableLog", hwAudLog, sizeof(hwAudLog));
			}
			if (map) map->release();
		}
	}

	__attribute__((noinline)) static void installFramebuffer(KernelPatcher &patcher, size_t index, mach_vm_address_t address, size_t size) {
		static const uint8_t initEntry[] {0x55, 0x48, 0x89, 0xE5, 0x41, 0x57, 0x41, 0x56, 0x41, 0x55, 0x41, 0x54, 0x53};
		static const uint8_t frame[]     {0x55, 0x48, 0x89, 0xE5};
		static const uint8_t propEntry[] {0x55, 0x48, 0x89, 0xE5, 0x41, 0x57, 0x41, 0x56, 0x53};
		auto root = IORegistryEntry::getRegistryRoot();

		const char *initSym = "__ZN19AppleIntelPowerWell4initEP31AppleIntelFramebufferController";
		const char *pgSym   = "__ZN19AppleIntelPowerWell17enablePowerWellPGEj";
		const char *disPgSym = "__ZN19AppleIntelPowerWell18disablePowerWellPGEj";
		static const uint8_t pgEntry[] {0x55, 0x48, 0x89, 0xE5, 0x53};
		const auto foundInit = patcher.solveSymbol<mach_vm_address_t>(index, initSym, address, size);
		patcher.clearError();
		enablePG = patcher.solveSymbol<mach_vm_address_t>(index, pgSym, address, size);
		patcher.clearError();
		disablePG = patcher.solveSymbol<mach_vm_address_t>(index, disPgSym, address, size);
		patcher.clearError();
		bool pgReady = false;
		bool pgHookReady = false;
		if (size > 0x5BF80 && foundInit == address + 0x59F88 && enablePG == address + 0x5BEDC &&
			!memcmp(reinterpret_cast<const void *>(foundInit), initEntry, sizeof(initEntry)) &&
			!memcmp(reinterpret_cast<const void *>(enablePG), pgEntry, sizeof(pgEntry))) {
			pgReady = tglHdmiOwnRoute(patcher, index, address, size, initSym, wrapPowerInit, orgPowerInit);
			pgHookReady = tglHdmiOwnRoute(patcher, index, address, size, pgSym, wrapEnablePowerWellPG, orgEnablePG);
		}
		root->setProperty("TGLHdmiPowerReady", pgReady);
		root->setProperty("TGLHdmiPgHookReady", pgHookReady);

		const char *saveSym    = "__ZN31AppleIntelFramebufferController11hwSaveStateEv";
		const char *restoreSym = "__ZN31AppleIntelFramebufferController14hwRestoreStateEv";
		const auto foundSave    = patcher.solveSymbol<mach_vm_address_t>(index, saveSym, address, size);
		patcher.clearError();
		const auto foundRestore = patcher.solveSymbol<mach_vm_address_t>(index, restoreSym, address, size);
		patcher.clearError();
		bool s3Ready = false;
		if (disablePG == address + 0x5B366 && foundSave == address + 0x51542 && foundRestore == address + 0x515EA &&
			!memcmp(reinterpret_cast<const void *>(foundSave), pgEntry, sizeof(pgEntry)) &&
			!memcmp(reinterpret_cast<const void *>(foundRestore), pgEntry, sizeof(pgEntry))) {
			s3Ready = tglHdmiOwnRoute(patcher, index, address, size, saveSym, wrapHwSaveState, orgHwSave) &&
				tglHdmiOwnRoute(patcher, index, address, size, restoreSym, wrapHwRestoreState, orgHwRestore);
		}
		root->setProperty("TGLHdmiS3Ready", s3Ready);

		const char *infoSym = "__ZN21AppleIntelFramebuffer13getOnlineInfoEP21AppleIntelDisplayPathPhS2_";
		const char *resSym  = "__ZN21AppleIntelFramebuffer21setupDisplayResourcesEv";
		const auto foundInfo = patcher.solveSymbol<mach_vm_address_t>(index, infoSym, address, size);
		patcher.clearError();
		const auto foundRes  = patcher.solveSymbol<mach_vm_address_t>(index, resSym, address, size);
		patcher.clearError();
		readDDC = patcher.solveSymbol<mach_vm_address_t>(index, "__ZN21AppleIntelFramebuffer13fbGetDDCBlockEjPhPyjP21AppleIntelDisplayPath", address, size);
		patcher.clearError();
		bool fbAudioReady = false;
		if (foundInfo == address + 0x2E232 && foundRes == address + 0x670BA && readDDC == address + 0x2F1B4 &&
			!memcmp(reinterpret_cast<const void *>(foundInfo), frame, sizeof(frame)) &&
			!memcmp(reinterpret_cast<const void *>(foundRes), frame, sizeof(frame))) {
			fbAudioReady = tglHdmiOwnRoute(patcher, index, address, size, infoSym, wrapOnlineInfo, orgOnlineInfo) &&
				tglHdmiOwnRoute(patcher, index, address, size, resSym, wrapSetupResources, orgSetupResources);
		}
		root->setProperty("TGLHdmiFbAudioReady", fbAudioReady);

		const char *propSym = "__ZN21AppleIntelFramebuffer18setAudioPropertiesEv";
		const auto foundProp = patcher.solveSymbol<mach_vm_address_t>(index, propSym, address, size);
		patcher.clearError();
		bool pinReady = false;
		if (foundProp == address + 0x2EE44 && !memcmp(reinterpret_cast<const void *>(foundProp), propEntry, sizeof(propEntry))) {
			pinReady = tglHdmiOwnRoute(patcher, index, address, size, propSym, wrapAudioProperties, orgAudioProps);
		}
		root->setProperty("TGLHdmiPinReady", pinReady);

		const char *hwAudSym = "__ZN31AppleIntelFramebufferController13hwEnableAudioEP21AppleIntelFramebufferP21AppleIntelDisplayPath";
		const auto foundHwAud = patcher.solveSymbol<mach_vm_address_t>(index, hwAudSym, address, size);
		patcher.clearError();
		bool hwAudReady = false;
		if (foundHwAud == address + 0x50BEA && !memcmp(reinterpret_cast<const void *>(foundHwAud), initEntry, sizeof(initEntry))) {
			hwAudReady = tglHdmiOwnRoute(patcher, index, address, size, hwAudSym, wrapHwEnableAudio, orgHwEnableAudio);
		}
		root->setProperty("TGLHdmiHwEnableReady", hwAudReady);

		const char *disBufSym = "__ZN31AppleIntelFramebufferController20hwDisableAudioBufferEv";
		const auto foundDisBuf = patcher.solveSymbol<mach_vm_address_t>(index, disBufSym, address, size);
		patcher.clearError();
		bool disBufReady = false;
		if (foundDisBuf == address + 0x51ED6 && !memcmp(reinterpret_cast<const void *>(foundDisBuf), pgEntry, sizeof(pgEntry))) {
			disBufReady = tglHdmiOwnRoute(patcher, index, address, size, disBufSym, wrapHwDisableAudioBuffer, orgHwDisableBuf);
		}
		root->setProperty("TGLHdmiDisBufReady", disBufReady);
	}
}
