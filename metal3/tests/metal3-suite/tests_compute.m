// tests_compute.m — phase-6 compute, texture-kernel and buffer tests (part 1: core compute paths).
#import "mt.h"
#import <string.h>
#import <math.h>
#import <dispatch/dispatch.h>

static const NSString *kHdr = @"#include <metal_stdlib>\nusing namespace metal;\n";

static id<MTLBuffer> mk_shared(id<MTLDevice> d, NSUInteger len, uint32_t fill) {
    id<MTLBuffer> b = [d newBufferWithLength:len options:MTLResourceStorageModeShared];
    if (b && fill) memset(b.contents, (int)(fill & 0xFF), len);
    return b;
}

// ------------------------------------------------------------------ 1. basic fill
static int t_compute_basic_fill(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = [kHdr stringByAppendingString:
        @"kernel void fill(device uint *out [[buffer(0)]], uint i [[thread_position_in_grid]]) {\n"
         "    out[i] = i * 3u + 0x58670000u;\n}\n"];
    id<MTLLibrary> lib = mt_lib(src, @"basic_fill"); if (!lib) return 1;
    id<MTLComputePipelineState> ps = mt_cps(lib, @"fill"); if (!ps) return 1;
    const NSUInteger n = 4096;
    id<MTLBuffer> buf = mk_shared(d, n * 4, 0);
    id<MTLCommandBuffer> cb = [q commandBuffer];
    id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
    [e setComputePipelineState:ps]; [e setBuffer:buf offset:0 atIndex:0];
    [e dispatchThreads:MTLSizeMake(n, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
    [e endEncoding];
    if (!mt_commit(cb, @"basic_fill")) return 1;
    const uint32_t *v = buf.contents; NSUInteger bad = 0;
    for (NSUInteger i = 0; i < n; i++) bad += v[i] != (uint32_t)(i * 3u + 0x58670000u);
    mt_ck(bad == 0, @"%lu of %lu values wrong", (unsigned long)bad, (unsigned long)n);
    mt_info(@"n=%lu threadsPerTG=64 maxThreadsPerTG=%lu execWidth=%lu", (unsigned long)n,
            (unsigned long)ps.maxTotalThreadsPerThreadgroup, (unsigned long)ps.threadExecutionWidth);
    return mt_done("compute_basic_fill");
}
MT_TEST(compute_basic_fill, 45);

// ------------------------------------------------------------------ 2. 2D/3D non-uniform grid
static int t_compute_grid_2d_3d(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = [kHdr stringByAppendingString:
        @"kernel void grid(device uint *out [[buffer(0)]], uint3 g [[thread_position_in_grid]],\n"
         "                  uint3 t [[thread_position_in_threadgroup]], uint3 tg [[threadgroup_position_in_grid]],\n"
         "                  uint3 tgs [[threads_per_threadgroup]], uint ti [[thread_index_in_threadgroup]]) {\n"
         "    if (g.x < 37u && g.y < 19u && g.z < 3u) {\n"
         "        uint idx = g.x + g.y * 37u + g.z * 37u * 19u;\n"
         "        out[idx] = g.x * 10000u + g.y * 100u + g.z;\n"
         "        if (g.x == 0u && g.y == 0u && g.z == 0u) {\n"
         "            out[2109] = tgs.x; out[2110] = tgs.y; out[2111] = tgs.z;\n"
         "            out[2112] = t.x; out[2113] = t.y; out[2114] = t.z;\n"
         "            out[2115] = tg.x; out[2116] = tg.y; out[2117] = tg.z;\n"
         "            out[2118] = ti;\n"
         "        }\n    }\n}\n"];
    id<MTLLibrary> lib = mt_lib(src, @"grid"); if (!lib) return 1;
    id<MTLComputePipelineState> ps = mt_cps(lib, @"grid"); if (!ps) return 1;
    const NSUInteger len = 2119 + 64;
    id<MTLBuffer> buf = [d newBufferWithLength:len * 4 options:MTLResourceStorageModeShared];
    uint32_t *v = buf.contents; for (NSUInteger i = 0; i < len; i++) v[i] = 0xDEADBEEFu;
    id<MTLCommandBuffer> cb = [q commandBuffer];
    id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
    [e setComputePipelineState:ps]; [e setBuffer:buf offset:0 atIndex:0];
    [e dispatchThreads:MTLSizeMake(37, 19, 3) threadsPerThreadgroup:MTLSizeMake(16, 4, 2)];
    [e endEncoding];
    if (!mt_commit(cb, @"grid")) return 1;
    NSUInteger bad = 0;
    for (uint32_t z = 0; z < 3; z++) for (uint32_t y = 0; y < 19; y++) for (uint32_t x = 0; x < 37; x++) {
        NSUInteger idx = x + y * 37 + z * 37 * 19;
        if (v[idx] != x * 10000u + y * 100u + z) bad++;
    }
    mt_ck(bad == 0, @"%lu grid values wrong", (unsigned long)bad);
    mt_ck(v[2109] == 16 && v[2110] == 4 && v[2111] == 2, @"threads_per_threadgroup = %u,%u,%u (want 16,4,2)", v[2109], v[2110], v[2111]);
    mt_ck(v[2112] == 0 && v[2113] == 0 && v[2114] == 0 && v[2115] == 0 && v[2116] == 0 && v[2117] == 0 && v[2118] == 0,
          @"first thread builtins not zero: t=%u,%u,%u tg=%u,%u,%u ti=%u", v[2112], v[2113], v[2114], v[2115], v[2116], v[2117], v[2118]);
    NSUInteger guard = 0; for (NSUInteger i = 2119; i < len; i++) if (v[i] != 0xDEADBEEFu) guard++;
    mt_ck(guard == 0, @"%lu guard values overwritten by out-of-grid threads", (unsigned long)guard);
    mt_info(@"grid 37x19x3 (2109 values), tg 16x4x2 non-uniform dispatchThreads, guard=%lu", (unsigned long)guard);
    return mt_done("compute_grid_2d_3d");
}
MT_TEST(compute_grid_2d_3d, 45);

// ------------------------------------------------------------------ 3. threadgroup memory + barrier + simd_sum
static int t_compute_threadgroup_barrier_simd(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = [kHdr stringByAppendingString:
        @"#include <metal_simdgroup>\n"
         "kernel void red(device uint *out [[buffer(0)]], uint tid [[thread_index_in_threadgroup]],\n"
         "                uint lane [[thread_index_in_simdgroup]], uint simdsz [[threads_per_simdgroup]]) {\n"
         "    threadgroup uint smem[64];\n"
         "    smem[tid] = tid + 1u;\n"
         "    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
         "    for (uint s = 32u; s > 0u; s >>= 1) {\n"
         "        if (tid < s) smem[tid] += smem[tid + s];\n"
         "        threadgroup_barrier(mem_flags::mem_threadgroup);\n"
         "    }\n"
         "    if (tid == 0u) out[0] = smem[0];\n"
         "    uint seg = tid / simdsz;\n"
         "    atomic_fetch_add_explicit((device atomic_uint *)&out[1 + seg], tid + 1u, memory_order_relaxed);\n"
         "    uint ss = simd_sum(tid + 1u);\n"
         "    if (lane == 0u) out[128 + seg] = ss;\n"
         "    if (tid == 0u) out[200] = simdsz;\n"
         "}\n"];
    id<MTLLibrary> lib = mt_lib(src, @"barrier_simd"); if (!lib) return 1;
    id<MTLComputePipelineState> ps = mt_cps(lib, @"red"); if (!ps) return 1;
    id<MTLBuffer> buf = mk_shared(d, 256 * 4, 0);
    id<MTLCommandBuffer> cb = [q commandBuffer];
    id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
    [e setComputePipelineState:ps]; [e setBuffer:buf offset:0 atIndex:0];
    [e dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
    [e endEncoding];
    if (!mt_commit(cb, @"barrier_simd")) return 1;
    const uint32_t *v = buf.contents;
    uint32_t simdsz = v[200];
    mt_ck(v[0] == 2080, @"threadgroup reduction = %u (want 2080)", v[0]);
    mt_ck(simdsz >= 8 && simdsz <= 64 && (64 % simdsz) == 0, @"threads_per_simdgroup = %u", simdsz);
    uint32_t nseg = simdsz ? 64 / simdsz : 0; NSUInteger bad = 0;
    for (uint32_t s = 0; s < nseg; s++) {
        uint32_t base = s * simdsz, want = 0;
        for (uint32_t k = 0; k < simdsz; k++) want += base + k + 1;
        if (v[1 + s] != want) bad++;
        if (v[128 + s] != want) bad++;
    }
    mt_ck(bad == 0, @"%lu segment sums wrong (simdsz=%u, segments=%u)", (unsigned long)bad, simdsz, nseg);
    mt_info(@"simdsz=%u segments=%u reduction=%u", simdsz, nseg, v[0]);
    return mt_done("compute_threadgroup_barrier_simd");
}
MT_TEST(compute_threadgroup_barrier_simd, 45);

// ------------------------------------------------------------------ 4. atomics
static int t_compute_atomics(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = [kHdr stringByAppendingString:
        @"kernel void atom(device atomic_uint *out [[buffer(0)]], uint gid [[thread_position_in_grid]]) {\n"
         "    atomic_fetch_add_explicit(&out[0], 1u, memory_order_relaxed);\n"
         "    atomic_fetch_add_explicit(&out[1], gid, memory_order_relaxed);\n"
         "    atomic_fetch_min_explicit(&out[2], gid + 7u, memory_order_relaxed);\n"
         "    atomic_fetch_max_explicit(&out[3], gid + 3u, memory_order_relaxed);\n"
         "    atomic_fetch_and_explicit(&out[4], gid | 0xF0u, memory_order_relaxed);\n"
         "    atomic_fetch_or_explicit(&out[5], 1u << (gid & 31u), memory_order_relaxed);\n"
         "    atomic_fetch_xor_explicit(&out[6], gid, memory_order_relaxed);\n"
         "    atomic_fetch_add_explicit(&out[7], 2u, memory_order_relaxed);\n"
         "}\n"];
    id<MTLLibrary> lib = mt_lib(src, @"atomics"); if (!lib) return 1;
    id<MTLComputePipelineState> ps = mt_cps(lib, @"atom"); if (!ps) return 1;
    const uint32_t N = 4096;
    id<MTLBuffer> buf = mk_shared(d, 32 * 4, 0);
    uint32_t *v = buf.contents;
    memset(v, 0, 32 * 4);
    v[2] = 0xFFFFFFFFu; v[4] = 0xFFFFFFFFu;
    id<MTLCommandBuffer> cb = [q commandBuffer];
    id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
    [e setComputePipelineState:ps]; [e setBuffer:buf offset:0 atIndex:0];
    [e dispatchThreads:MTLSizeMake(N, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
    [e endEncoding];
    if (!mt_commit(cb, @"atomics")) return 1;
    uint32_t wantSum = N * (N - 1) / 2;
    mt_ck(v[0] == N, @"count=%u want %u", v[0], N);
    mt_ck(v[1] == wantSum, @"sum=%u want %u", v[1], wantSum);
    mt_ck(v[2] == 7, @"min=%u want 7", v[2]);
    mt_ck(v[3] == N - 1 + 3, @"max=%u want %u", v[3], N + 2);
    mt_ck(v[4] == 0xF0u, @"and=0x%x want 0xf0", v[4]);
    mt_ck(v[5] == 0xFFFFFFFFu, @"or=0x%x want 0xffffffff", v[5]);
    mt_ck(v[6] == 0u, @"xor=0x%x want 0", v[6]);
    mt_ck(v[7] == 2 * N, @"add2=%u want %u", v[7], 2 * N);
    mt_info(@"4096 threads atomics: count=%u sum=%u min=%u max=%u and=0x%x or=0x%x xor=0x%x", v[0], v[1], v[2], v[3], v[4], v[5], v[6]);
    return mt_done("compute_atomics");
}
MT_TEST(compute_atomics, 45);

// ------------------------------------------------------------------ 5. 100003-thread tail
static int t_compute_tail_100003(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = [kHdr stringByAppendingString:
        @"kernel void tail(device uint *out [[buffer(0)]], uint i [[thread_position_in_grid]]) {\n"
         "    if (i < 100003u) out[i] = (i ^ 0x5A5A5A5Au) + 17u;\n"
         "}\n"];
    id<MTLLibrary> lib = mt_lib(src, @"tail"); if (!lib) return 1;
    id<MTLComputePipelineState> ps = mt_cps(lib, @"tail"); if (!ps) return 1;
    const uint32_t N = 100003;
    id<MTLBuffer> bufU = [d newBufferWithLength:(N + 64) * 4 options:MTLResourceStorageModeShared];
    id<MTLBuffer> bufG = [d newBufferWithLength:(N + 64) * 4 options:MTLResourceStorageModeShared];
    uint32_t *u = bufU.contents, *g = bufG.contents;
    for (NSUInteger i = 0; i < N + 64; i++) u[i] = g[i] = 0xDEADBEEFu;
    // dispatchThreads: non-uniform grid; kernel bounds-checks.
    {
        id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
        [e setComputePipelineState:ps]; [e setBuffer:bufU offset:0 atIndex:0];
        [e dispatchThreads:MTLSizeMake(N, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        [e endEncoding]; if (!mt_commit(cb, @"tail threads")) return 1;
    }
    // dispatchThreadgroups: uniform grid of ceil(N/256) groups, kernel bounds-checks.
    {
        uint32_t groups = (N + 255) / 256;
        id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
        [e setComputePipelineState:ps]; [e setBuffer:bufG offset:0 atIndex:0];
        [e dispatchThreadgroups:MTLSizeMake(groups, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        [e endEncoding]; if (!mt_commit(cb, @"tail groups")) return 1;
    }
    NSUInteger badU = 0, badG = 0, guardU = 0, guardG = 0;
    for (uint32_t i = 0; i < N; i++) {
        uint32_t want = (i ^ 0x5A5A5A5Au) + 17u;
        if (u[i] != want) badU++; if (g[i] != want) badG++;
    }
    for (uint32_t i = N; i < N + 64; i++) { if (u[i] != 0xDEADBEEFu) guardU++; if (g[i] != 0xDEADBEEFu) guardG++; }
    mt_ck(badU == 0, @"dispatchThreads: %lu of %u wrong", (unsigned long)badU, N);
    mt_ck(badG == 0, @"dispatchThreadgroups: %lu of %u wrong", (unsigned long)badG, N);
    mt_ck(guardU == 0 && guardG == 0, @"guard overwritten: threads=%lu groups=%lu", (unsigned long)guardU, (unsigned long)guardG);
    mt_info(@"N=%u: dispatchThreads bad=%lu guard=%lu, dispatchThreadgroups bad=%lu guard=%lu, last=%u",
            N, (unsigned long)badU, (unsigned long)guardU, (unsigned long)badG, (unsigned long)guardG, u[N - 1]);
    return mt_done("compute_tail_100003");
}
MT_TEST(compute_tail_100003, 45);

// ------------------------------------------------------------------ 6. indirect dispatch
static int t_compute_indirect_dispatch(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = [kHdr stringByAppendingString:
        @"kernel void ind(device uint *out [[buffer(0)]], uint i [[thread_position_in_grid]]) { out[i] = i * 11u + 5u; }\n"];
    id<MTLLibrary> lib = mt_lib(src, @"indirect"); if (!lib) return 1;
    id<MTLComputePipelineState> ps = mt_cps(lib, @"ind"); if (!ps) return 1;
    id<MTLBuffer> args = mk_shared(d, sizeof(MTLDispatchThreadgroupsIndirectArguments), 0);
    MTLDispatchThreadgroupsIndirectArguments *a = args.contents;
    a->threadgroupsPerGrid[0] = 13; a->threadgroupsPerGrid[1] = 1; a->threadgroupsPerGrid[2] = 1;
    id<MTLBuffer> out = mk_shared(d, 512 * 4, 0);
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
    [e setComputePipelineState:ps]; [e setBuffer:out offset:0 atIndex:0];
    [e dispatchThreadgroupsWithIndirectBuffer:args indirectBufferOffset:0 threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
    [e endEncoding]; if (!mt_commit(cb, @"indirect")) return 1;
    const uint32_t *v = out.contents; NSUInteger bad = 0;
    for (uint32_t i = 0; i < 416; i++) if (v[i] != i * 11u + 5u) bad++;
    mt_ck(bad == 0, @"%lu of 416 indirect-dispatch values wrong", (unsigned long)bad);
    mt_ck(v[416] == 0, @"wrote past 13*32 threads (v[416]=%u)", v[416]);
    mt_info(@"indirect threadgroups=13x1x1, tg=32 -> 416 threads, bad=%lu", (unsigned long)bad);
    return mt_done("compute_indirect_dispatch");
}
MT_TEST(compute_indirect_dispatch, 45);

// ------------------------------------------------------------------ 7. 64 MB buffer
static int t_compute_large_buffer_64mb(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = [kHdr stringByAppendingString:
        @"kernel void big(device uint *out [[buffer(0)]], uint i [[thread_position_in_grid]]) {\n"
         "    out[i] = (i * 2654435761u) ^ (i >> 7);\n}\n"];
    id<MTLLibrary> lib = mt_lib(src, @"large"); if (!lib) return 1;
    id<MTLComputePipelineState> ps = mt_cps(lib, @"big"); if (!ps) return 1;
    const NSUInteger N = 16u * 1024u * 1024u;
    id<MTLBuffer> buf = [d newBufferWithLength:N * 4 options:MTLResourceStorageModeShared];
    if (!buf) return mt_abort(@"could not allocate 64 MB buffer");
    memset(buf.contents, 0, N * 4);
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
    [e setComputePipelineState:ps]; [e setBuffer:buf offset:0 atIndex:0];
    [e dispatchThreads:MTLSizeMake(N, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
    [e endEncoding];
    CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
    if (!mt_commit(cb, @"large")) return 1;
    double dt = CFAbsoluteTimeGetCurrent() - t0;
    const uint32_t *v = buf.contents; NSUInteger bad = 0, firstBad = N;
    for (NSUInteger i = 0; i < N; i++) {
        uint32_t want = ((uint32_t)i * 2654435761u) ^ ((uint32_t)i >> 7);
        if (v[i] != want) { if (firstBad == N) firstBad = i; bad++; }
    }
    mt_ck(bad == 0, @"%lu of %lu values wrong (first bad idx %lu)", (unsigned long)bad, (unsigned long)N, (unsigned long)firstBad);
    double gb = (double)(N * 4) * 2.0 / 1e9; // write + readback
    mt_info(@"64 MB fill of %lu uints in %.1f ms (incl. wait), checksum=0x%08x, bad=%lu", (unsigned long)N, dt * 1000.0, v[12345], (unsigned long)bad);
    mt_info(@"effective %.2f GB/s (GPU write + CPU verify)", gb / (dt > 0 ? dt : 1e-9));
    return mt_done("compute_large_buffer_64mb");
}
MT_TEST(compute_large_buffer_64mb, 90);

// ------------------------------------------------------------------ 8. bindings: buffer offsets + sparse indices + setBytes
static int t_compute_bindings_offsets_bytes(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = [kHdr stringByAppendingString:
        @"struct Params { uint scale; uint bias; uint pad0; uint pad1; };\n"
         "kernel void k(device uint *out [[buffer(0)]], device const uint *in [[buffer(3)]],\n"
         "              constant Params &p [[buffer(7)]], uint i [[thread_position_in_grid]]) {\n"
         "    out[i] = in[i] * p.scale + p.bias;\n}\n"];
    id<MTLLibrary> lib = mt_lib(src, @"bindings"); if (!lib) return 1;
    id<MTLComputePipelineState> ps = mt_cps(lib, @"k"); if (!ps) return 1;
    const NSUInteger n = 16, guardWords = 1024;
    id<MTLBuffer> out = [d newBufferWithLength:guardWords * 4 options:MTLResourceStorageModeShared];
    uint32_t *o = out.contents; for (NSUInteger i = 0; i < guardWords; i++) o[i] = 0xA5A5A5A5u;
    id<MTLBuffer> in = mk_shared(d, n * 4, 0);
    uint32_t *iv = in.contents; for (NSUInteger i = 0; i < n; i++) iv[i] = (uint32_t)(i * 7 + 3);
    struct { uint32_t scale, bias, p0, p1; } params = { 5, 9, 0, 0 };
    const NSUInteger offWords = 128; // 512 bytes into the output buffer
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
    [e setComputePipelineState:ps];
    [e setBuffer:out offset:offWords * 4 atIndex:0];
    [e setBuffer:in offset:0 atIndex:3];
    [e setBytes:&params length:sizeof(params) atIndex:7];
    [e dispatchThreads:MTLSizeMake(n, 1, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
    [e endEncoding]; if (!mt_commit(cb, @"bindings")) return 1;
    NSUInteger bad = 0, guard = 0;
    for (NSUInteger i = 0; i < n; i++) if (o[offWords + i] != iv[i] * 5u + 9u) bad++;
    for (NSUInteger i = 0; i < offWords; i++) if (o[i] != 0xA5A5A5A5u) guard++;
    for (NSUInteger i = offWords + n; i < guardWords; i++) if (o[i] != 0xA5A5A5A5u) guard++;
    mt_ck(bad == 0, @"%lu of %lu values wrong", (unsigned long)bad, (unsigned long)n);
    mt_ck(guard == 0, @"%lu words outside the 64-byte target window changed", (unsigned long)guard);
    mt_info(@"buffer offset 512 B at index 0, index 3 buffer, index 7 setBytes(16 B): bad=%lu guard=%lu", (unsigned long)bad, (unsigned long)guard);
    return mt_done("compute_bindings_offsets_bytes");
}
MT_TEST(compute_bindings_offsets_bytes, 45);

// ------------------------------------------------------------------ 9. private + managed buffers + blit fill/copy
static int t_compute_private_managed_buffers(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = [kHdr stringByAppendingString:
        @"kernel void priv(device uint *out [[buffer(0)]], uint i [[thread_position_in_grid]]) { out[i] = i * i + 7u; }\n"
         "kernel void man(device uint *out [[buffer(0)]], device const uint *in [[buffer(1)]], uint i [[thread_position_in_grid]]) {\n"
         "    out[i] = in[i] * 2u + 1u;\n}\n"];
    id<MTLLibrary> lib = mt_lib(src, @"private_managed"); if (!lib) return 1;
    id<MTLComputePipelineState> psP = mt_cps(lib, @"priv"); id<MTLComputePipelineState> psM = mt_cps(lib, @"man");
    if (!psP || !psM) return 1;
    const NSUInteger n = 1024, bytes = n * 4;

    // (a) blit fillBuffer on a private buffer -> shared copy -> verify byte pattern.
    id<MTLBuffer> pbuf = [d newBufferWithLength:bytes options:MTLResourceStorageModePrivate];
    if (!pbuf) return mt_abort(@"private buffer alloc failed");
    id<MTLBuffer> stage = mk_shared(d, bytes, 0); memset(stage.contents, 0, bytes);
    id<MTLCommandBuffer> cb0 = [q commandBuffer]; id<MTLBlitCommandEncoder> b0 = [cb0 blitCommandEncoder];
    [b0 fillBuffer:pbuf range:NSMakeRange(64, 256) value:0xAB];
    [b0 copyFromBuffer:pbuf sourceOffset:0 toBuffer:stage destinationOffset:0 size:bytes];
    [b0 endEncoding]; if (!mt_commit(cb0, @"private fill+copy")) return 1;
    const uint8_t *sb = stage.contents; NSUInteger fillBad = 0, fillGuard = 0;
    for (NSUInteger i = 0; i < bytes; i++) {
        if (i >= 64 && i < 320) fillBad += sb[i] != 0xAB;
        else fillGuard += sb[i] != 0;
    }
    mt_ck(fillBad == 0, @"fillBuffer: %lu of 256 bytes not 0xAB", (unsigned long)fillBad);
    mt_ck(fillGuard == 0, @"fillBuffer touched %lu bytes outside [64,320)", (unsigned long)fillGuard);

    // (b) compute into private buffer, blit copy to shared, verify.
    id<MTLCommandBuffer> cb1 = [q commandBuffer]; id<MTLComputeCommandEncoder> e1 = [cb1 computeCommandEncoder];
    [e1 setComputePipelineState:psP]; [e1 setBuffer:pbuf offset:0 atIndex:0];
    [e1 dispatchThreads:MTLSizeMake(n, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
    [e1 endEncoding];
    id<MTLBlitCommandEncoder> b1 = [cb1 blitCommandEncoder];
    [b1 copyFromBuffer:pbuf sourceOffset:0 toBuffer:stage destinationOffset:0 size:bytes];
    [b1 endEncoding]; if (!mt_commit(cb1, @"private compute+copy")) return 1;
    const uint32_t *sv = stage.contents; NSUInteger pBad = 0;
    for (uint32_t i = 0; i < n; i++) if (sv[i] != i * i + 7u) pBad++;
    mt_ck(pBad == 0, @"private compute: %lu of %lu wrong", (unsigned long)pBad, (unsigned long)n);

    // (c) managed buffers: CPU writes, didModifyRange, compute, synchronizeResource, CPU reads.
    id<MTLBuffer> min = [d newBufferWithLength:bytes options:MTLResourceStorageModeManaged];
    id<MTLBuffer> mout = [d newBufferWithLength:bytes options:MTLResourceStorageModeManaged];
    if (!min || !mout) return mt_abort(@"managed buffer alloc failed (storageModeManaged)");
    uint32_t *mi = min.contents, *mo = mout.contents;
    for (uint32_t i = 0; i < n; i++) { mi[i] = i + 100u; mo[i] = 0; }
    [min didModifyRange:NSMakeRange(0, bytes)];
    [mout didModifyRange:NSMakeRange(0, bytes)];
    id<MTLCommandBuffer> cb2 = [q commandBuffer]; id<MTLComputeCommandEncoder> e2 = [cb2 computeCommandEncoder];
    [e2 setComputePipelineState:psM]; [e2 setBuffer:mout offset:0 atIndex:0]; [e2 setBuffer:min offset:0 atIndex:1];
    [e2 dispatchThreads:MTLSizeMake(n, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
    [e2 endEncoding];
    id<MTLBlitCommandEncoder> b2 = [cb2 blitCommandEncoder];
    [b2 synchronizeResource:mout];
    [b2 endEncoding]; if (!mt_commit(cb2, @"managed compute+sync")) return 1;
    NSUInteger mBad = 0; for (uint32_t i = 0; i < n; i++) if (mo[i] != (i + 100u) * 2u + 1u) mBad++;
    mt_ck(mBad == 0, @"managed compute: %lu of %lu wrong", (unsigned long)mBad, (unsigned long)n);
    mt_info(@"private fill bad=%lu guard=%lu, private compute bad=%lu, managed compute bad=%lu",
            (unsigned long)fillBad, (unsigned long)fillGuard, (unsigned long)pBad, (unsigned long)mBad);
    return mt_done("compute_private_managed_buffers");
}
MT_TEST(compute_private_managed_buffers, 45);

// ------------------------------------------------------------------ 10. read-write textures (uint + float)
static int t_compute_rwtextures(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = [kHdr stringByAppendingString:
        @"kernel void rw_uint(texture2d<uint, access::read_write> outT [[texture(0)]],\n"
         "                    texture2d<uint, access::read> inT [[texture(1)]], uint2 g [[thread_position_in_grid]]) {\n"
         "    uint4 v = inT.read(g);\n"
         "    uint4 r = uint4(v.x + g.x, v.y + g.y * 100u, v.z ^ 0xFFFFu, v.w * 3u);\n"
         "    outT.write(r, g);\n"
         "    threadgroup_barrier(mem_flags::mem_texture);\n"
         "    uint4 w = outT.read(g);\n"
         "    w.z = w.z + g.x + g.y;\n"
         "    outT.write(w, g);\n"
         "}\n"
         "kernel void rw_float(texture2d<float, access::read_write> outT [[texture(0)]],\n"
         "                     texture2d<float, access::read> inT [[texture(1)]], uint2 g [[thread_position_in_grid]]) {\n"
         "    float4 v = inT.read(g);\n"
         "    float4 r = float4(v.x * 2.0 + float(g.x), v.y - 1.0, v.z * 0.5, v.w + 0.25);\n"
         "    outT.write(r, g);\n"
         "    threadgroup_barrier(mem_flags::mem_texture);\n"
         "    float4 w = outT.read(g);\n"
         "    w.x = w.x + 0.5;\n"
         "    outT.write(w, g);\n"
         "}\n"];
    id<MTLLibrary> lib = mt_lib(src, @"rwtextures"); if (!lib) return 1;
    id<MTLComputePipelineState> psU = mt_cps(lib, @"rw_uint"), psF = mt_cps(lib, @"rw_float");
    if (!psU || !psF) return 1;
    const NSUInteger W = 32, H = 16;
    MTLTextureDescriptor *tdU = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Uint width:W height:H mipmapped:NO];
    tdU.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite; tdU.storageMode = MTLStorageModeShared;
    MTLTextureDescriptor *tdF = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Float width:W height:H mipmapped:NO];
    tdF.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite; tdF.storageMode = MTLStorageModeShared;
    id<MTLTexture> inU = [d newTextureWithDescriptor:tdU], outU = [d newTextureWithDescriptor:tdU];
    id<MTLTexture> inF = [d newTextureWithDescriptor:tdF], outF = [d newTextureWithDescriptor:tdF];
    if (!inU || !outU || !inF || !outF) return mt_abort(@"failed to create RGBA32Uint/RGBA32Float shared textures");
    uint32_t *ub = calloc(W * H * 4, 4); float *fb = calloc(W * H * 4, 4);
    for (uint32_t y = 0; y < H; y++) for (uint32_t x = 0; x < W; x++) {
        uint32_t i = (y * W + x) * 4;
        ub[i] = x * 10 + y; ub[i+1] = x + y * 7; ub[i+2] = 0x12340000u + x * 256 + y; ub[i+3] = x ^ y;
        fb[i] = (float)x * 0.5f; fb[i+1] = (float)y + 10.0f; fb[i+2] = (float)(x + y); fb[i+3] = 1.25f;
    }
    [inU replaceRegion:MTLRegionMake2D(0, 0, W, H) mipmapLevel:0 withBytes:ub bytesPerRow:W * 16];
    [inF replaceRegion:MTLRegionMake2D(0, 0, W, H) mipmapLevel:0 withBytes:fb bytesPerRow:W * 16];
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
    [e setComputePipelineState:psU]; [e setTexture:outU atIndex:0]; [e setTexture:inU atIndex:1];
    [e dispatchThreads:MTLSizeMake(W, H, 1) threadsPerThreadgroup:MTLSizeMake(W, H, 1)];
    [e setComputePipelineState:psF]; [e setTexture:outF atIndex:0]; [e setTexture:inF atIndex:1];
    [e dispatchThreads:MTLSizeMake(W, H, 1) threadsPerThreadgroup:MTLSizeMake(W, H, 1)];
    [e endEncoding]; if (!mt_commit(cb, @"rwtextures")) return 1;
    NSUInteger bprU = 0, bprF = 0;
    NSData *ru = mt_tex_read(d, q, outU, 0, 0, W, H, 16, &bprU);
    NSData *rf = mt_tex_read(d, q, outF, 0, 0, W, H, 16, &bprF);
    if (!ru || !rf) return 1;
    NSUInteger badU = 0, badF = 0;
    for (uint32_t y = 0; y < H; y++) for (uint32_t x = 0; x < W; x++) {
        uint32_t i = (y * W + x) * 4;
        const uint32_t *g = (const uint32_t *)((const uint8_t *)ru.bytes + y * bprU + x * 16);
        uint32_t e0 = ub[i] + x, e1 = ub[i+1] + y * 100u, e2 = (ub[i+2] ^ 0xFFFFu) + x + y, e3 = ub[i+3] * 3u;
        if (g[0] != e0 || g[1] != e1 || g[2] != e2 || g[3] != e3) badU++;
        const float *gf = (const float *)((const uint8_t *)rf.bytes + y * bprF + x * 16);
        float f0 = fb[i] * 2.0f + (float)x + 0.5f, f1 = fb[i+1] - 1.0f, f2 = fb[i+2] * 0.5f, f3 = fb[i+3] + 0.25f;
        if (fabsf(gf[0] - f0) > 1e-4f || fabsf(gf[1] - f1) > 1e-4f || fabsf(gf[2] - f2) > 1e-4f || fabsf(gf[3] - f3) > 1e-4f) badF++;
    }
    mt_ck(badU == 0, @"RGBA32Uint read_write: %lu of %lu texels wrong", (unsigned long)badU, (unsigned long)(W * H));
    mt_ck(badF == 0, @"RGBA32Float read_write: %lu of %lu texels wrong", (unsigned long)badF, (unsigned long)(W * H));
    free(ub); free(fb);
    mt_info(@"read_write textures %lux%lu: uint bad=%lu float bad=%lu", (unsigned long)W, (unsigned long)H, (unsigned long)badU, (unsigned long)badF);
    return mt_done("compute_rwtextures");
}
MT_TEST(compute_rwtextures, 45);

// ------------------------------------------------------------------ 11. texture sampling + array + 3D + depth reads
static int t_compute_texture_sample_types(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = [kHdr stringByAppendingString:
        @"kernel void samp(device float *out [[buffer(0)]], texture2d<float, access::sample> t [[texture(0)]],\n"
         "                  sampler s [[sampler(0)]], uint2 g [[thread_position_in_grid]]) {\n"
         "    if (g.x >= 3u || g.y >= 3u) return;\n"
         "    float4 v = t.sample(s, (float2(g) + 1.0) / 4.0);\n"
         "    out[g.x + g.y * 3u] = v.x;\n"
         "}\n"
         "kernel void arr(device float *out [[buffer(0)]], texture2d_array<float, access::read> t [[texture(0)]],\n"
         "                uint g [[thread_position_in_grid]]) {\n"
         "    if (g < 4u) out[16 + g] = t.read(uint2(g, 0), 1).x;\n"
         "}\n"
         "kernel void t3(device float *out [[buffer(0)]], texture3d<float, access::read> t [[texture(0)]],\n"
         "               uint g [[thread_position_in_grid]]) {\n"
         "    if (g < 4u) out[24 + g] = t.read(uint3(g >> 1, 0, g & 1u)).x;\n"
         "}\n"
         "kernel void dep(device float *out [[buffer(0)]], depth2d<float, access::read> t [[texture(0)]],\n"
         "                uint g [[thread_position_in_grid]]) {\n"
         "    if (g < 4u) out[32 + g] = t.read(uint2(g & 1u, g >> 1));\n"
         "}\n"];
    id<MTLLibrary> lib = mt_lib(src, @"tex_sample_types"); if (!lib) return 1;
    id<MTLComputePipelineState> psS = mt_cps(lib, @"samp"), psA = mt_cps(lib, @"arr"), ps3 = mt_cps(lib, @"t3"), psD = mt_cps(lib, @"dep");
    if (!psS || !psA || !ps3 || !psD) return 1;

    // (a) bilinear sampling of a 4x4 RGBA32Float texture.
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Float width:4 height:4 mipmapped:NO];
    td.usage = MTLTextureUsageShaderRead; td.storageMode = MTLStorageModeShared;
    id<MTLTexture> t2 = [d newTextureWithDescriptor:td];
    if (!t2) return mt_abort(@"2D RGBA32Float texture alloc failed");
    float vals[16 * 4]; for (uint32_t y = 0; y < 4; y++) for (uint32_t x = 0; x < 4; x++) {
        vals[(y * 4 + x) * 4] = (float)(x + y * 10); vals[(y * 4 + x) * 4 + 1] = 0; vals[(y * 4 + x) * 4 + 2] = 0; vals[(y * 4 + x) * 4 + 3] = 1; }
    [t2 replaceRegion:MTLRegionMake2D(0, 0, 4, 4) mipmapLevel:0 withBytes:vals bytesPerRow:4 * 16];
    MTLSamplerDescriptor *sdesc = [MTLSamplerDescriptor new];
    sdesc.minFilter = MTLSamplerMinMagFilterLinear; sdesc.magFilter = MTLSamplerMinMagFilterLinear;
    sdesc.sAddressMode = MTLSamplerAddressModeClampToEdge; sdesc.tAddressMode = MTLSamplerAddressModeClampToEdge;
    id<MTLSamplerState> smp = [d newSamplerStateWithDescriptor:sdesc];
    if (!smp) return mt_abort(@"sampler creation failed");

    // (b) 4x4 x 2 array.
    MTLTextureDescriptor *tda = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Float width:4 height:4 mipmapped:NO];
    tda.textureType = MTLTextureType2DArray; tda.arrayLength = 2; tda.usage = MTLTextureUsageShaderRead; tda.storageMode = MTLStorageModeShared;
    id<MTLTexture> ta = [d newTextureWithDescriptor:tda];
    if (!ta) return mt_abort(@"2D array texture alloc failed");
    for (uint32_t s = 0; s < 2; s++) {
        float av[16 * 4]; for (uint32_t y = 0; y < 4; y++) for (uint32_t x = 0; x < 4; x++) {
            av[(y * 4 + x) * 4] = (float)(100 * (s + 1) + x); av[(y * 4 + x) * 4 + 1] = 0; av[(y * 4 + x) * 4 + 2] = 0; av[(y * 4 + x) * 4 + 3] = 1; }
        [ta replaceRegion:MTLRegionMake2D(0, 0, 4, 4) mipmapLevel:0 slice:s withBytes:av bytesPerRow:4 * 16 bytesPerImage:4 * 16 * 4];
    }

    // (c) 2x2x2 3D texture.
    MTLTextureDescriptor *td3 = [MTLTextureDescriptor new];
    td3.textureType = MTLTextureType3D; td3.pixelFormat = MTLPixelFormatRGBA32Float;
    td3.width = 2; td3.height = 2; td3.depth = 2; td3.mipmapLevelCount = 1;
    td3.usage = MTLTextureUsageShaderRead; td3.storageMode = MTLStorageModeShared;
    id<MTLTexture> t3d = [d newTextureWithDescriptor:td3];
    if (!t3d) return mt_abort(@"3D texture alloc failed");
    float v3[2 * 2 * 2 * 4];
    for (uint32_t z = 0; z < 2; z++) for (uint32_t y = 0; y < 2; y++) for (uint32_t x = 0; x < 2; x++) {
        uint32_t i = ((z * 2 + y) * 2 + x) * 4;
        v3[i] = (float)(300 + z * 10 + x); v3[i+1] = 0; v3[i+2] = 0; v3[i+3] = 1; }
    [t3d replaceRegion:MTLRegionMake3D(0, 0, 0, 2, 2, 2) mipmapLevel:0 slice:0 withBytes:v3 bytesPerRow:2 * 16 bytesPerImage:2 * 2 * 16];

    // (d) depth 2x2 texture.
    MTLTextureDescriptor *tdd = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatDepth32Float width:2 height:2 mipmapped:NO];
    tdd.usage = MTLTextureUsageShaderRead; tdd.storageMode = MTLStorageModeShared;
    id<MTLTexture> tdep = [d newTextureWithDescriptor:tdd];
    if (!tdep) return mt_abort(@"Depth32Float read texture alloc failed");
    float dv[4] = { 0.25f, 0.5f, 0.75f, 1.0f };
    [tdep replaceRegion:MTLRegionMake2D(0, 0, 2, 2) mipmapLevel:0 withBytes:dv bytesPerRow:2 * 4];

    float *out = calloc(64, 4);
    id<MTLBuffer> ob = [d newBufferWithBytes:out length:64 * 4 options:MTLResourceStorageModeShared];
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
    [e setComputePipelineState:psS]; [e setBuffer:ob offset:0 atIndex:0]; [e setTexture:t2 atIndex:0]; [e setSamplerState:smp atIndex:0];
    [e dispatchThreads:MTLSizeMake(3, 3, 1) threadsPerThreadgroup:MTLSizeMake(4, 4, 1)];
    [e setComputePipelineState:psA]; [e setBuffer:ob offset:0 atIndex:0]; [e setTexture:ta atIndex:0];
    [e dispatchThreads:MTLSizeMake(4, 1, 1) threadsPerThreadgroup:MTLSizeMake(4, 1, 1)];
    [e setComputePipelineState:ps3]; [e setBuffer:ob offset:0 atIndex:0]; [e setTexture:t3d atIndex:0];
    [e dispatchThreads:MTLSizeMake(4, 1, 1) threadsPerThreadgroup:MTLSizeMake(4, 1, 1)];
    [e setComputePipelineState:psD]; [e setBuffer:ob offset:0 atIndex:0]; [e setTexture:tdep atIndex:0];
    [e dispatchThreads:MTLSizeMake(4, 1, 1) threadsPerThreadgroup:MTLSizeMake(4, 1, 1)];
    [e endEncoding]; if (!mt_commit(cb, @"tex_sample_types")) return 1;
    const float *r = ob.contents;
    NSUInteger badS = 0, badA = 0, bad3 = 0, badD = 0;
    // uv=(g+1)/4 on a 4x4 texture lands on texel coordinate (x+1, y+1), the shared corner of the four texels
    // (x,y),(x+1,y),(x,y+1),(x+1,y+1); bilinear average = (x + y*10 + (x+1) + (y+1)*10) / 4 = x + y*10 + 5.5.
    for (uint32_t y = 0; y < 3; y++) for (uint32_t x = 0; x < 3; x++) {
        float want = (float)(x + y * 10) + 5.5f;
        if (fabsf(r[x + y * 3] - want) > 1e-3f) { badS++; mt_info(@"sample[%u,%u]=%.4f want %.4f", x, y, r[x + y * 3], want); }
    }
    for (uint32_t g = 0; g < 4; g++) {
        if (fabsf(r[16 + g] - (float)(200 + g)) > 1e-3f) badA++;
        if (fabsf(r[24 + g] - (float)(300 + (g & 1) * 10 + (g >> 1))) > 1e-3f) bad3++;
        if (fabsf(r[32 + g] - dv[g]) > 1e-5f) badD++;
    }
    mt_ck(badS == 0, @"bilinear sample: %lu of 9 wrong", (unsigned long)badS);
    mt_ck(badA == 0, @"2D array read slice 1: %lu of 4 wrong", (unsigned long)badA);
    mt_ck(bad3 == 0, @"3D texture read: %lu of 4 wrong", (unsigned long)bad3);
    mt_ck(badD == 0, @"depth2d read: %lu of 4 wrong", (unsigned long)badD);
    free(out);
    mt_info(@"sample bilinear bad=%lu, array bad=%lu, 3D bad=%lu, depth bad=%lu", (unsigned long)badS, (unsigned long)badA, (unsigned long)bad3, (unsigned long)badD);
    return mt_done("compute_texture_sample_types");
}
MT_TEST(compute_texture_sample_types, 45);

// ------------------------------------------------------------------ 12. function constants
static int t_compute_func_constants(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = [kHdr stringByAppendingString:
        @"constant uint kAdd [[function_constant(0)]];\n"
         "constant bool kExtra [[function_constant(1)]];\n"
         "constant uint kMul [[function_constant(2)]];\n"
         "kernel void fc(device uint *out [[buffer(0)]], uint i [[thread_position_in_grid]]) {\n"
         "    uint v = i + kAdd;\n"
         "    if (is_function_constant_defined(kExtra) && kExtra) v += 500u;\n"
         "    v *= kMul;\n"
         "    out[i] = v;\n"
         "}\n"];
    id<MTLLibrary> lib = mt_lib(src, @"func_constants"); if (!lib) return 1;
    NSUInteger totalBad = 0;
    for (int variant = 0; variant < 2; variant++) {
        uint32_t add = variant == 0 ? 0x1000u : 0x2000u;
        bool extra = variant == 0 ? true : false;
        uint32_t mul = variant == 0 ? 3u : 2u;
        MTLFunctionConstantValues *fcv = [MTLFunctionConstantValues new];
        [fcv setConstantValue:&add type:MTLDataTypeUInt atIndex:0];
        [fcv setConstantValue:&extra type:MTLDataTypeBool atIndex:1];
        [fcv setConstantValue:&mul type:MTLDataTypeUInt atIndex:2];
        NSError *err = nil;
        id<MTLFunction> fn = [lib newFunctionWithName:@"fc" constantValues:fcv error:&err];
        if (!fn) return mt_abort(@"specialized function variant %d failed: %s", variant, err ? err.localizedDescription.UTF8String : "?");
        id<MTLComputePipelineState> ps = [d newComputePipelineStateWithFunction:fn error:&err];
        if (!ps) return mt_abort(@"specialized pipeline variant %d failed: %s", variant, err ? err.localizedDescription.UTF8String : "?");
        id<MTLBuffer> buf = mk_shared(d, 256 * 4, 0);
        id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
        [e setComputePipelineState:ps]; [e setBuffer:buf offset:0 atIndex:0];
        [e dispatchThreads:MTLSizeMake(256, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
        [e endEncoding]; if (!mt_commit(cb, @"func_constants")) return 1;
        const uint32_t *v = buf.contents; NSUInteger bad = 0;
        for (uint32_t i = 0; i < 256; i++) {
            uint32_t want = (i + add + (extra ? 500u : 0u)) * mul;
            if (v[i] != want) bad++;
        }
        totalBad += bad;
        mt_ck(bad == 0, @"variant %d: %lu values wrong", variant, (unsigned long)bad);
    }
    mt_info(@"two specialized pipelines (add=0x1000/extra/mul=3 and add=0x2000/noextra/mul=2): bad=%lu", (unsigned long)totalBad);
    return mt_done("compute_func_constants");
}
MT_TEST(compute_func_constants, 45);

// ------------------------------------------------------------------ 13. int64
static int t_compute_int64(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = [kHdr stringByAppendingString:
        @"kernel void k64(device long *out [[buffer(0)]], device const long *in [[buffer(1)]], uint i [[thread_position_in_grid]]) {\n"
         "    out[i] = in[i] + (long)i * 0x100000001L;\n}\n"];
    id<MTLLibrary> lib = mt_lib(src, @"int64"); if (!lib) return 1;
    id<MTLComputePipelineState> ps = mt_cps(lib, @"k64"); if (!ps) return 1;
    const NSUInteger n = 64;
    int64_t in[64], *out = calloc(n, 8);
    for (int64_t i = 0; i < (int64_t)n; i++) in[i] = i * 0x100000001LL + 0x123456789ABCDEFLL;
    id<MTLBuffer> bi = [d newBufferWithBytes:in length:n * 8 options:MTLResourceStorageModeShared];
    id<MTLBuffer> bo = mk_shared(d, n * 8, 0);
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
    [e setComputePipelineState:ps]; [e setBuffer:bo offset:0 atIndex:0]; [e setBuffer:bi offset:0 atIndex:1];
    [e dispatchThreads:MTLSizeMake(n, 1, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
    [e endEncoding]; if (!mt_commit(cb, @"int64")) return 1;
    memcpy(out, bo.contents, n * 8);
    NSUInteger bad = 0;
    for (int64_t i = 0; i < (int64_t)n; i++) if (out[i] != in[i] + i * 0x100000001LL) bad++;
    mt_ck(bad == 0, @"%lu of %lu int64 values wrong", (unsigned long)bad, (unsigned long)n);
    mt_info(@"64-bit integer kernel: bad=%lu, out[63]=0x%llx", (unsigned long)bad, (unsigned long long)out[63]);
    free(out);
    return mt_done("compute_int64");
}
MT_TEST(compute_int64, 45);
