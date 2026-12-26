#pragma once
#include <stddef.h>
#include <stdint.h>
#include <Headers/kern_patcher.hpp>

// Dedicated trampoline pool in __TEXT,__text so HDMI audio hooks consume 0 bytes
// of Lilu's 4 KiB trampoline pool (protecting AppleALC analog audio).
uintptr_t tglHdmiOwnTrampoline(mach_vm_address_t fn);

template <typename W>
static bool tglHdmiOwnRoute(KernelPatcher &patcher, size_t index, mach_vm_address_t address, size_t size,
	const char *symbol, W wrapper, mach_vm_address_t &original) {
	const auto fn = patcher.solveSymbol<mach_vm_address_t>(index, symbol, address, size);
	patcher.clearError();
	if (!fn || fn < address || fn - address + 64 > size) return false;
	const uintptr_t trampoline = tglHdmiOwnTrampoline(fn);
	if (!trampoline) return false;
	__atomic_store_n(&original, static_cast<mach_vm_address_t>(trampoline), __ATOMIC_RELEASE);
	KernelPatcher::RouteRequest request {symbol, wrapper};
	const bool routed = patcher.routeMultipleShort(index, &request, 1, address, size);
	patcher.clearError();
	if (!routed) __atomic_store_n(&original, static_cast<mach_vm_address_t>(0), __ATOMIC_RELEASE);
	return routed;
}
