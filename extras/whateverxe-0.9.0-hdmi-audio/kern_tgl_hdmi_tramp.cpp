#include <Headers/kern_patcher.hpp>
#include <Headers/kern_mach.hpp>
#include <Headers/kern_util.hpp>
#include "kern_tgl_hdmi_tramp.hpp"

namespace {
constexpr size_t PoolSize = 1024;
constexpr size_t Align = 16;
constexpr size_t MinPatch = 5;
constexpr size_t BackJump = 14;
constexpr size_t MaxPrologue = 16;

uint8_t pool[PoolSize] __attribute__((section("__TEXT,__text"), aligned(16)));
size_t used {};

size_t insnLen(const uint8_t *p, size_t avail) {
	if (!avail) return 0;
	const uint8_t b = p[0];
	if (b >= 0x50 && b <= 0x57) return 1;
	if (b == 0x41) return avail >= 2 && p[1] >= 0x50 && p[1] <= 0x57 ? 2 : 0;
	if (b >= 0x48 && b <= 0x4F) {
		if (avail < 3 || (p[1] != 0x89 && p[1] != 0x8B)) return 0;
		const uint8_t mod = p[2] >> 6, rm = p[2] & 7;
		if (mod == 3) return 3;
		if (rm == 4) return 0;
		if (mod == 1) return avail >= 4 ? 4 : 0;
		if (mod == 2) return avail >= 7 ? 7 : 0;
		return 0;
	}
	return 0;
}

size_t prologueLen(const uint8_t *p, size_t avail) {
	size_t n = 0;
	while (n < MinPatch) {
		const size_t k = insnLen(p + n, avail - n);
		if (!k) return 0;
		n += k;
	}
	return n <= MaxPrologue ? n : 0;
}
}

uintptr_t tglHdmiOwnTrampoline(mach_vm_address_t fn) {
	uint8_t code[MaxPrologue + BackJump];
	const size_t n = prologueLen(reinterpret_cast<const uint8_t *>(fn), MaxPrologue);
	if (!n) return 0;
	const size_t length = n + BackJump;
	for (size_t i = 0; i < n; ++i) code[i] = reinterpret_cast<const uint8_t *>(fn)[i];
	code[n] = 0xFF; code[n + 1] = 0x25;
	code[n + 2] = code[n + 3] = code[n + 4] = code[n + 5] = 0;
	const uint64_t back = fn + n;
	for (unsigned i = 0; i < 8; ++i) code[n + 6 + i] = static_cast<uint8_t>(back >> (8 * i));

	const size_t at = (used + Align - 1) & ~(Align - 1);
	if (at + length > PoolSize) return 0;
	if (MachInfo::setKernelWriting(true, KernelPatcher::kernelWriteLock) != KERN_SUCCESS) return 0;
	uint8_t *target = pool + at;
	lilu_os_memcpy(target, code, length);
	used = at + length;
	MachInfo::setKernelWriting(false, KernelPatcher::kernelWriteLock);
	if (memcmp(target, code, length)) return 0;
	return reinterpret_cast<uintptr_t>(target);
}
