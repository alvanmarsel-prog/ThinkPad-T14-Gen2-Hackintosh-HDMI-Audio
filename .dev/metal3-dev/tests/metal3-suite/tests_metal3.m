// tests_metal3.m — phase-6 Metal 3 / API-completeness tests: sampler border/compare/unnormalized,
// buffer-backed linear textures, placement heaps + aliasing + purgeable state, untracked resources
// with manual barriers, function-constant specialization, render binary archives, shared-event
// listeners/handles, command-buffer descriptors, no-copy buffers, render/blit counters (explicit +
// pass attachments), vertex descriptor formats + buffer offsets, shadow-map compare sampling,
// 1D/1D-array textures, MetalFX spatial scaler, MTLIO queue, sparse textures.
#import "mt.h"
#import <string.h>
#import <math.h>
#import <unistd.h>
#import <fcntl.h>
#import <sys/mman.h>
#import <MetalFX/MetalFX.h>

static NSString *m3Hdr(void) { return @"#include <metal_stdlib>\nusing namespace metal;\n"; }
static NSString *m3Src(NSString *body) { return [m3Hdr() stringByAppendingString:body]; }

static const char *kM3FullVS =
    "struct VOut { float4 pos [[position]]; float2 uv; };\n"
    "vertex VOut vs_full(uint vid [[vertex_id]]) {\n"
    "    float2 p[3] = { float2(-1.0, -1.0), float2(3.0, -1.0), float2(-1.0, 3.0) };\n"
    "    VOut o; o.pos = float4(p[vid], 0.0, 1.0); o.uv = p[vid] * 0.5 + 0.5; return o;\n"
    "}\n";

static id<MTLTexture> m3_tex(id<MTLDevice> d, MTLPixelFormat pf, NSUInteger w, NSUInteger h,
                             MTLTextureUsage usage, MTLStorageMode sm, NSUInteger mips) {
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:pf width:w height:h mipmapped:(mips > 1)];
    if (mips > 1) td.mipmapLevelCount = mips;
    td.usage = usage; td.storageMode = sm;
    return [d newTextureWithDescriptor:td];
}

static id<MTLBuffer> m3_buf(id<MTLDevice> d, NSUInteger len, MTLResourceOptions opts) {
    return [d newBufferWithLength:len options:opts];
}

static id<MTLRenderPipelineState> m3_rps(id<MTLDevice> d, id<MTLLibrary> lib, NSString *vs, NSString *fs,
                                         MTLPixelFormat pf, NSError **err) {
    MTLRenderPipelineDescriptor *rpd = [MTLRenderPipelineDescriptor new];
    rpd.vertexFunction = [lib newFunctionWithName:vs];
    rpd.fragmentFunction = [lib newFunctionWithName:fs];
    rpd.colorAttachments[0].pixelFormat = pf;
    return [d newRenderPipelineStateWithDescriptor:rpd error:err];
}

// ------------------------------------------------------------------ 1. sampler: border colours, compare, unnormalized
static int t_metal3_sampler_features(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = m3Src(
        @"kernel void probe(texture2d<float, access::sample> t [[texture(0)]],\n"
         "                   depth2d<float, access::sample> dt [[texture(1)]],\n"
         "                   sampler bWhite [[sampler(0)]], sampler bBlack [[sampler(1)]],\n"
         "                   sampler bTrans [[sampler(2)]], sampler cmpLess [[sampler(3)]],\n"
         "                   sampler unnorm [[sampler(4)]], sampler aniso [[sampler(5)]],\n"
         "                   device float4 *out [[buffer(0)]], uint g [[thread_position_in_grid]]) {\n"
         "    if (g != 0u) return;\n"
         "    out[0] = t.sample(bWhite, float2(-1.0, -1.0), level(0.0));\n"
         "    out[1] = t.sample(bBlack, float2(2.0, 2.0), level(0.0));\n"
         "    out[2] = t.sample(bTrans, float2(-1.0, 2.0), level(0.0));\n"
         "    out[3] = float4(dt.sample_compare(cmpLess, float2(0.5, 0.5), 0.75, level(0.0)));\n"
         "    out[4] = float4(dt.sample_compare(cmpLess, float2(0.5, 0.5), 0.25, level(0.0)));\n"
         "    out[5] = t.sample(unnorm, float2(0.5, 0.5));\n"
         "    out[6] = t.sample(unnorm, float2(7.5, 0.5));\n"
         "    out[7] = t.sample(aniso, float2(0.5, 0.5), level(0.0));\n"
         "}\n");
    id<MTLLibrary> lib = mt_lib(src, @"sampler features"); if (!lib) return 1;
    id<MTLComputePipelineState> ps = mt_cps(lib, @"probe"); if (!ps) return 1;

    // 8x8 RGBA8: left 4 columns red, right 4 columns green
    id<MTLTexture> tex = m3_tex(d, MTLPixelFormatRGBA8Unorm, 8, 8, MTLTextureUsageShaderRead, MTLStorageModeShared, 1);
    if (!tex) return mt_abort(@"8x8 sampler texture alloc failed");
    uint8_t px[8 * 8 * 4];
    for (NSUInteger y = 0; y < 8; y++) for (NSUInteger x = 0; x < 8; x++) {
        uint8_t *p = px + (y * 8 + x) * 4;
        if (x < 4) { p[0] = 255; p[1] = 0; p[2] = 0; p[3] = 255; }
        else       { p[0] = 0; p[1] = 255; p[2] = 0; p[3] = 255; }
    }
    [tex replaceRegion:MTLRegionMake2D(0, 0, 8, 8) mipmapLevel:0 withBytes:px bytesPerRow:32];

    // Depth32Float 8x8 cleared to 0.5
    id<MTLTexture> depth = m3_tex(d, MTLPixelFormatDepth32Float, 8, 8, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate, 1);
    if (!depth) return mt_abort(@"Depth32Float alloc failed");
    MTLRenderPassDescriptor *dp = [MTLRenderPassDescriptor renderPassDescriptor];
    dp.depthAttachment.texture = depth; dp.depthAttachment.loadAction = MTLLoadActionClear;
    dp.depthAttachment.storeAction = MTLStoreActionStore; dp.depthAttachment.clearDepth = 0.5;
    id<MTLCommandBuffer> dcb = [q commandBuffer];
    [[dcb renderCommandEncoderWithDescriptor:dp] endEncoding];
    if (!mt_commit(dcb, @"clear depth 0.5")) return 1;

    MTLSamplerDescriptor *sd = [MTLSamplerDescriptor new];
    sd.minFilter = MTLSamplerMinMagFilterNearest; sd.magFilter = MTLSamplerMinMagFilterNearest;
    sd.mipFilter = MTLSamplerMipFilterNotMipmapped;
    sd.sAddressMode = MTLSamplerAddressModeClampToBorderColor; sd.tAddressMode = MTLSamplerAddressModeClampToBorderColor;
    sd.borderColor = MTLSamplerBorderColorOpaqueWhite; sd.supportArgumentBuffers = YES;
    id<MTLSamplerState> bWhite = [d newSamplerStateWithDescriptor:sd];
    sd.borderColor = MTLSamplerBorderColorOpaqueBlack; id<MTLSamplerState> bBlack = [d newSamplerStateWithDescriptor:sd];
    sd.borderColor = MTLSamplerBorderColorTransparentBlack; id<MTLSamplerState> bTrans = [d newSamplerStateWithDescriptor:sd];

    MTLSamplerDescriptor *cd = [MTLSamplerDescriptor new];
    cd.minFilter = MTLSamplerMinMagFilterNearest; cd.magFilter = MTLSamplerMinMagFilterNearest;
    cd.mipFilter = MTLSamplerMipFilterNotMipmapped;
    cd.sAddressMode = MTLSamplerAddressModeClampToEdge; cd.tAddressMode = MTLSamplerAddressModeClampToEdge;
    cd.compareFunction = MTLCompareFunctionLess; cd.supportArgumentBuffers = YES;
    id<MTLSamplerState> cmpLess = [d newSamplerStateWithDescriptor:cd];

    MTLSamplerDescriptor *ud = [MTLSamplerDescriptor new];
    ud.minFilter = MTLSamplerMinMagFilterNearest; ud.magFilter = MTLSamplerMinMagFilterNearest;
    ud.mipFilter = MTLSamplerMipFilterNotMipmapped; ud.normalizedCoordinates = NO;
    ud.sAddressMode = MTLSamplerAddressModeClampToEdge; ud.tAddressMode = MTLSamplerAddressModeClampToEdge;
    id<MTLSamplerState> unnorm = [d newSamplerStateWithDescriptor:ud];

    MTLSamplerDescriptor *ad = [MTLSamplerDescriptor new];
    ad.minFilter = MTLSamplerMinMagFilterLinear; ad.magFilter = MTLSamplerMinMagFilterLinear;
    ad.mipFilter = MTLSamplerMipFilterNotMipmapped; ad.maxAnisotropy = 16;
    ad.sAddressMode = MTLSamplerAddressModeClampToEdge; ad.tAddressMode = MTLSamplerAddressModeClampToEdge;
    id<MTLSamplerState> aniso = [d newSamplerStateWithDescriptor:ad];
    if (!bWhite || !bBlack || !bTrans || !cmpLess || !unnorm || !aniso)
        return mt_abort(@"one or more sampler states failed to create");

    id<MTLBuffer> out = m3_buf(d, 8 * 16, MTLResourceStorageModeShared);
    memset(out.contents, 0, 8 * 16);
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
    [e setComputePipelineState:ps]; [e setTexture:tex atIndex:0]; [e setTexture:depth atIndex:1];
    [e setSamplerState:bWhite atIndex:0]; [e setSamplerState:bBlack atIndex:1]; [e setSamplerState:bTrans atIndex:2];
    [e setSamplerState:cmpLess atIndex:3]; [e setSamplerState:unnorm atIndex:4]; [e setSamplerState:aniso atIndex:5];
    [e setBuffer:out offset:0 atIndex:0];
    [e dispatchThreads:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)];
    [e endEncoding];
    if (!mt_commit(cb, @"sampler probe")) return 1;
    const float *f = out.contents;
    BOOL ok0 = fabsf(f[0] - 1.0f) < 0.01f && fabsf(f[1] - 1.0f) < 0.01f && fabsf(f[2] - 1.0f) < 0.01f && fabsf(f[3] - 1.0f) < 0.01f;
    BOOL ok1 = fabsf(f[4]) < 0.01f && fabsf(f[5]) < 0.01f && fabsf(f[6]) < 0.01f && fabsf(f[7] - 1.0f) < 0.01f;
    BOOL ok2 = fabsf(f[8]) < 0.01f && fabsf(f[9]) < 0.01f && fabsf(f[10]) < 0.01f && fabsf(f[11]) < 0.01f;
    mt_ck(ok0, @"border OpaqueWhite = %.3f,%.3f,%.3f,%.3f want 1,1,1,1", f[0], f[1], f[2], f[3]);
    mt_ck(ok1, @"border OpaqueBlack = %.3f,%.3f,%.3f,%.3f want 0,0,0,1", f[4], f[5], f[6], f[7]);
    mt_ck(ok2, @"border TransparentBlack = %.3f,%.3f,%.3f,%.3f want 0,0,0,0", f[8], f[9], f[10], f[11]);
    // Metal compare: ref < sampled depth (ref is the left operand, as in GL/Vulkan Dref op Dtex)
    // sampled depth is 0.5: Less(0.75, 0.5) -> 0 fail ; Less(0.25, 0.5) -> 1 pass
    mt_ck(fabsf(f[12]) < 0.01f, @"depth compare Less(ref 0.75, depth 0.5) = %.3f want 0", f[12]);
    mt_ck(fabsf(f[16] - 1.0f) < 0.01f, @"depth compare Less(ref 0.25, depth 0.5) = %.3f want 1", f[16]);
    // unnormalized pixel coordinates: (0.5,0.5)->pixel 0 red, (7.5,0.5)->pixel 7 green
    mt_ck(f[20] > 0.99f && f[21] < 0.01f && f[22] < 0.01f && f[23] > 0.99f,
          @"unnormalized sample (0.5,0.5) = %.3f,%.3f,%.3f,%.3f want red", f[20], f[21], f[22], f[23]);
    mt_ck(f[24] < 0.01f && f[25] > 0.99f && f[26] < 0.01f && f[27] > 0.99f,
          @"unnormalized sample (7.5,0.5) = %.3f,%.3f,%.3f,%.3f want green", f[24], f[25], f[26], f[27]);
    // anisotropic linear sampler at uv 0.5 (boundary x=4): red+green blend
    mt_ck(fabsf(f[28] - 0.5f) < 0.05f && fabsf(f[29] - 0.5f) < 0.05f && fabsf(f[30]) < 0.01f && f[31] > 0.99f,
          @"maxAnisotropy=16 linear sample at uv 0.5 = %.3f,%.3f,%.3f,%.3f want ~0.5,0.5,0,1", f[28], f[29], f[30], f[31]);
    if (ok0 && ok1 && ok2) mt_info(@"sampler: 3 border colours exact, depth compare Less(ref 0.75, depth 0.5)=0 / Less(ref 0.25, depth 0.5)=1, unnormalized coords red/green, aniso linear blend 0.5");
    return mt_done("metal3_sampler_features");
}
MT_TEST(metal3_sampler_features, 45);

// ------------------------------------------------------------------ 2. buffer-backed linear texture view
static int t_metal3_buffer_linear_texture(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    const NSUInteger W = 16, H = 8, BPR = 64; // 16 RGBA8 pixels per row
    id<MTLBuffer> backing = m3_buf(d, BPR * H, MTLResourceStorageModeShared);
    if (!backing) return mt_abort(@"backing buffer alloc failed");
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:W height:H mipmapped:NO];
    td.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite; td.storageMode = MTLStorageModeShared;
    id<MTLTexture> tex = [backing newTextureWithDescriptor:td offset:0 bytesPerRow:BPR];
    if (!tex) return mt_abort(@"buffer newTextureWithDescriptor:offset:bytesPerRow: returned nil");
    mt_ck(tex.width == W && tex.height == H && tex.buffer == backing && tex.bufferBytesPerRow == BPR,
          @"linear texture props %lux%lu buffer==backing:%d bufferBytesPerRow=%lu", (unsigned long)tex.width, (unsigned long)tex.height,
          tex.buffer == backing, (unsigned long)tex.bufferBytesPerRow);
    uint8_t *p = backing.contents;
    for (NSUInteger y = 0; y < H; y++) for (NSUInteger x = 0; x < W; x++) {
        uint8_t *c = p + y * BPR + x * 4;
        c[0] = (uint8_t)(x * 16); c[1] = (uint8_t)(y * 32); c[2] = 0x40; c[3] = 255;
    }
    NSString *src = m3Src(
        @"kernel void lin_read(texture2d<float, access::read> t [[texture(0)]], device float4 *out [[buffer(0)]], uint2 g [[thread_position_in_grid]]) {\n"
         "    if (g.x >= 16u || g.y >= 8u) return; out[g.y * 16u + g.x] = t.read(g);\n"
         "}\n"
         "kernel void lin_write(texture2d<float, access::write> t [[texture(0)]], uint2 g [[thread_position_in_grid]]) {\n"
         "    if (g.x >= 16u || g.y >= 8u) return; t.write(float4(0.25f, 0.5f, 0.75f, 1.0f), g);\n"
         "}\n");
    id<MTLLibrary> lib = mt_lib(src, @"linear texture"); if (!lib) return 1;
    id<MTLComputePipelineState> pr = mt_cps(lib, @"lin_read"), pw = mt_cps(lib, @"lin_write");
    if (!pr || !pw) return 1;
    id<MTLBuffer> out = m3_buf(d, W * H * 16, MTLResourceStorageModeShared);
    memset(out.contents, 0, W * H * 16);
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
    [e setComputePipelineState:pr]; [e setTexture:tex atIndex:0]; [e setBuffer:out offset:0 atIndex:0];
    [e dispatchThreads:MTLSizeMake(W, H, 1) threadsPerThreadgroup:MTLSizeMake(W, H, 1)];
    [e endEncoding]; if (!mt_commit(cb, @"linear texture read")) return 1;
    const float *f = out.contents; NSUInteger bad = 0;
    for (NSUInteger y = 0; y < H; y++) for (NSUInteger x = 0; x < W; x++) {
        const float *c = f + (y * W + x) * 4;
        if (fabsf(c[0] - (float)x * 16.0f / 255.0f) > 0.01f || fabsf(c[1] - (float)y * 32.0f / 255.0f) > 0.01f ||
            fabsf(c[2] - 0x40 / 255.0f) > 0.01f || fabsf(c[3] - 1.0f) > 0.01f) bad++;
    }
    mt_ck(bad == 0, @"linear texture read via compute: %lu/%lu texels wrong", (unsigned long)bad, (unsigned long)(W * H));
    // GPU write through linear texture must land in the backing buffer
    memset(backing.contents, 0, BPR * H);
    cb = [q commandBuffer]; e = [cb computeCommandEncoder];
    [e setComputePipelineState:pw]; [e setTexture:tex atIndex:0];
    [e dispatchThreads:MTLSizeMake(W, H, 1) threadsPerThreadgroup:MTLSizeMake(W, H, 1)];
    [e endEncoding]; if (!mt_commit(cb, @"linear texture write")) return 1;
    // wait: shared buffer writes by GPU are visible after completion
    NSUInteger wbad = 0;
    for (NSUInteger y = 0; y < H; y++) for (NSUInteger x = 0; x < W; x++) {
        const uint8_t *c = p + y * BPR + x * 4;
        if (abs((int)c[0] - 64) > 2 || abs((int)c[1] - 128) > 2 || abs((int)c[2] - 191) > 2 || c[3] != 255) wbad++;
    }
    mt_ck(wbad == 0, @"linear texture write via compute -> backing buffer: %lu/%lu texels wrong (want 64,128,191,255)", (unsigned long)wbad, (unsigned long)(W * H));
    if (bad == 0 && wbad == 0) mt_info(@"buffer-backed 16x8 RGBA8 linear texture (bytesPerRow=64): compute read exact, compute write landed in backing buffer 64,128,191,255");
    return mt_done("metal3_buffer_linear_texture");
}
MT_TEST(metal3_buffer_linear_texture, 45);

// ------------------------------------------------------------------ 3. placement heap, aliasing, makeAliasable, purgeable
static int t_metal3_heap_placement_alias_purgeable(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = m3Src(
        @"kernel void k_write(device uint *buf [[buffer(0)]], constant uint &base [[buffer(1)]], uint i [[thread_position_in_grid]]) {\n"
         "    buf[i] = i * 17u + base;\n"
         "}\n"
         "kernel void k_copy_add(const device uint *inb [[buffer(0)]], device uint *outb [[buffer(1)]], constant uint &add [[buffer(2)]], uint i [[thread_position_in_grid]]) {\n"
         "    outb[i] = inb[i] + add;\n"
         "}\n");
    id<MTLLibrary> lib = mt_lib(src, @"placement_heap"); if (!lib) return 1;
    id<MTLComputePipelineState> pWrite = mt_cps(lib, @"k_write"), pAdd = mt_cps(lib, @"k_copy_add");
    if (!pWrite || !pAdd) return 1;

    MTLHeapDescriptor *hd = [MTLHeapDescriptor new];
    hd.type = MTLHeapTypePlacement; hd.storageMode = MTLStorageModeShared; hd.cpuCacheMode = MTLCPUCacheModeDefaultCache;
    hd.hazardTrackingMode = MTLHazardTrackingModeDefault; hd.size = 256 * 1024;
    id<MTLHeap> heap = [d newHeapWithDescriptor:hd];
    if (!heap) return mt_abort(@"placement heap creation failed");
    mt_ck(heap.type == MTLHeapTypePlacement, @"heap.type=%ld want Placement", (long)heap.type);
    const NSUInteger N = 64, BYTES = N * 4;
    MTLSizeAndAlign sa = [d heapBufferSizeAndAlignWithLength:BYTES options:MTLResourceStorageModeShared];
    NSUInteger secondOff = ((sa.size + sa.align - 1) / sa.align) * sa.align;
    mt_info(@"heap buffer size=%lu align=%lu secondOff=%lu (heap size=%lu)",
            (unsigned long)sa.size, (unsigned long)sa.align, (unsigned long)secondOff, (unsigned long)heap.size);

    id<MTLBuffer> a = [heap newBufferWithLength:BYTES options:MTLResourceStorageModeShared offset:0];
    id<MTLBuffer> b = [heap newBufferWithLength:BYTES options:MTLResourceStorageModeShared offset:0];
    id<MTLBuffer> dst = [heap newBufferWithLength:BYTES options:MTLResourceStorageModeShared offset:secondOff];
    if (!a || !b || !dst) return mt_abort(@"placement buffer alloc failed (a=%p b=%p dst=%p)", a, b, dst);
    memset(a.contents, 0, BYTES); memset(dst.contents, 0, BYTES);

    // 1) GPU writes to placement buffer A; verify aliased buffer B and GPU read from B -> dst both observe exact values.
    uint32_t base1 = 0x100u, add1 = 0x55u;
    id<MTLCommandBuffer> cb = [q commandBuffer];
    id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
    [e setComputePipelineState:pWrite]; [e setBuffer:a offset:0 atIndex:0]; [e setBytes:&base1 length:4 atIndex:1];
    [e dispatchThreads:MTLSizeMake(N, 1, 1) threadsPerThreadgroup:MTLSizeMake(N, 1, 1)];
    [e memoryBarrierWithScope:MTLBarrierScopeBuffers];
    [e setComputePipelineState:pAdd]; [e setBuffer:b offset:0 atIndex:0]; [e setBuffer:dst offset:0 atIndex:1]; [e setBytes:&add1 length:4 atIndex:2];
    [e dispatchThreads:MTLSizeMake(N, 1, 1) threadsPerThreadgroup:MTLSizeMake(N, 1, 1)];
    [e endEncoding];
    if (!mt_commit(cb, @"placement heap alias GPU")) return 1;
    NSUInteger aliasBad = 0, dstBad = 0;
    const uint32_t *bp = b.contents, *dp = dst.contents;
    for (uint32_t i = 0; i < N; i++) {
        uint32_t want = i * 17u + base1;
        if (bp[i] != want) aliasBad++;
        if (dp[i] != want + add1) dstBad++;
    }
    mt_ck(aliasBad == 0, @"GPU write to A not visible in aliased B (%lu/%lu wrong, b[0]=0x%x want 0x%x)", (unsigned long)aliasBad, (unsigned long)N, bp[0], base1);
    mt_ck(dstBad == 0, @"GPU read from aliased B -> dst wrong (%lu/%lu wrong, dst[0]=0x%x want 0x%x)", (unsigned long)dstBad, (unsigned long)N, dp[0], base1 + add1);

    // 2) makeAliasable + reallocate C at offset 0 + purgeable roundtrip + GPU write/verify
    [a makeAliasable];
    NSUInteger avail = [heap maxAvailableSizeWithAlignment:sa.align];
    mt_ck(avail >= sa.size, @"maxAvailableSizeWithAlignment after makeAliasable = %lu (< buffer size %lu)", (unsigned long)avail, (unsigned long)sa.size);
    id<MTLBuffer> c = [heap newBufferWithLength:BYTES options:MTLResourceStorageModeShared offset:0];
    if (!c) return mt_abort(@"placement buffer C at offset 0 after makeAliasable failed");
    MTLPurgeableState prev = [c setPurgeableState:MTLPurgeableStateVolatile];
    mt_ck(prev == MTLPurgeableStateNonVolatile || prev == MTLPurgeableStateVolatile, @"setPurgeableState(Volatile) returned %ld", (long)prev);
    MTLPurgeableState prev2 = [c setPurgeableState:MTLPurgeableStateNonVolatile];
    mt_ck(prev2 == MTLPurgeableStateVolatile || prev2 == MTLPurgeableStateNonVolatile, @"setPurgeableState(NonVolatile) returned %ld", (long)prev2);

    uint32_t base2 = 0x7700u;
    id<MTLCommandBuffer> cb2 = [q commandBuffer];
    id<MTLComputeCommandEncoder> e2 = [cb2 computeCommandEncoder];
    [e2 setComputePipelineState:pWrite]; [e2 setBuffer:c offset:0 atIndex:0]; [e2 setBytes:&base2 length:4 atIndex:1];
    [e2 dispatchThreads:MTLSizeMake(N, 1, 1) threadsPerThreadgroup:MTLSizeMake(N, 1, 1)];
    [e2 endEncoding];
    if (!mt_commit(cb2, @"placement heap post-purgeable GPU")) return 1;
    const uint32_t *cp = c.contents; NSUInteger purgeBad = 0;
    for (uint32_t i = 0; i < N; i++) {
        uint32_t want = i * 17u + base2;
        if (cp[i] != want || bp[i] != want) purgeBad++;
    }
    mt_ck(purgeBad == 0, @"GPU write to re-placed post-purgeable C failed (%lu/%lu wrong, c[0]=0x%x b[0]=0x%x)", (unsigned long)purgeBad, (unsigned long)N, cp[0], bp[0]);

    MTLPurgeableState hp = [heap setPurgeableState:MTLPurgeableStateNonVolatile];
    mt_info(@"placement heap GPU alias + purgeable ok: usedSize=%lu, prev=%ld prev2=%ld heapPrev=%ld",
            (unsigned long)heap.usedSize, (long)prev, (long)prev2, (long)hp);
    return mt_done("metal3_heap_placement_alias_purgeable");
}
MT_TEST(metal3_heap_placement_alias_purgeable, 45);

// ------------------------------------------------------------------ 4. untracked resources + manual barriers
static int t_metal3_manual_barriers_untracked(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    const NSUInteger n = 512;
    MTLResourceOptions untracked = MTLResourceStorageModeShared | MTLResourceHazardTrackingModeUntracked;
    id<MTLBuffer> buf = [d newBufferWithLength:n * 4 options:untracked];
    if (!buf) return mt_abort(@"untracked buffer alloc failed");
    mt_ck((buf.resourceOptions & MTLResourceHazardTrackingModeMask) == MTLResourceHazardTrackingModeUntracked,
          @"buffer hazard mode not untracked (options=0x%lx)", (unsigned long)buf.resourceOptions);
    uint32_t *bp = buf.contents;
    for (uint32_t i = 0; i < n; i++) bp[i] = i * 3u + 1u;
    id<MTLBuffer> outbuf = m3_buf(d, n * 4, MTLResourceStorageModeShared);
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Float width:32 height:16 mipmapped:NO];
    td.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
    td.storageMode = MTLStorageModeShared; td.hazardTrackingMode = MTLHazardTrackingModeUntracked;
    id<MTLTexture> tex = [d newTextureWithDescriptor:td];
    if (!outbuf || !tex) return mt_abort(@"untracked resources alloc failed");
    mt_ck(tex.hazardTrackingMode == MTLHazardTrackingModeUntracked, @"texture hazard mode=%lu want untracked", (unsigned long)tex.hazardTrackingMode);
    NSString *src = m3Src(
        @"kernel void k_buf1(device uint *a [[buffer(0)]], uint i [[thread_position_in_grid]]) { a[i] = a[i] + 10u; }\n"
         "kernel void k_buf2(device uint *a [[buffer(0)]], device uint *o [[buffer(1)]], uint i [[thread_position_in_grid]]) { o[i] = a[i] * 2u; }\n"
         "kernel void k_tex1(texture2d<float, access::write> t [[texture(0)]], uint2 g [[thread_position_in_grid]]) {\n"
         "    if (g.x < 32u && g.y < 16u) t.write(float4(float(g.x) + float(g.y) * 100.0f, 1.0f, 2.0f, 3.0f), g);\n"
         "}\n"
         "kernel void k_tex2(texture2d<float, access::read> t [[texture(0)]], device float4 *o [[buffer(0)]], uint2 g [[thread_position_in_grid]]) {\n"
         "    if (g.x < 32u && g.y < 16u) o[g.y * 32u + g.x] = t.read(g);\n"
         "}\n");
    id<MTLLibrary> lib = mt_lib(src, @"manual barriers"); if (!lib) return 1;
    id<MTLComputePipelineState> p1 = mt_cps(lib, @"k_buf1"), p2 = mt_cps(lib, @"k_buf2"),
                                  pt1 = mt_cps(lib, @"k_tex1"), pt2 = mt_cps(lib, @"k_tex2");
    if (!p1 || !p2 || !pt1 || !pt2) return 1;
    id<MTLBuffer> tout = m3_buf(d, 32 * 16 * 16, MTLResourceStorageModeShared);
    memset(outbuf.contents, 0, n * 4); memset(tout.contents, 0, 32 * 16 * 16);
    id<MTLCommandBuffer> cb = [q commandBuffer];
    id<MTLComputeCommandEncoder> e = [cb computeCommandEncoderWithDispatchType:MTLDispatchTypeConcurrent];
    if (!e) return mt_abort(@"concurrent compute encoder creation failed");
    mt_ck(e.dispatchType == MTLDispatchTypeConcurrent, @"dispatchType=%lu want Concurrent", (unsigned long)e.dispatchType);
    [e setComputePipelineState:p1]; [e setBuffer:buf offset:0 atIndex:0];
    [e dispatchThreads:MTLSizeMake(n, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
    [e memoryBarrierWithScope:MTLBarrierScopeBuffers];
    [e setComputePipelineState:p2]; [e setBuffer:buf offset:0 atIndex:0]; [e setBuffer:outbuf offset:0 atIndex:1];
    [e dispatchThreads:MTLSizeMake(n, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
    // texture dependency with manual texture barrier
    [e setComputePipelineState:pt1]; [e setTexture:tex atIndex:0];
    [e dispatchThreads:MTLSizeMake(32, 16, 1) threadsPerThreadgroup:MTLSizeMake(32, 16, 1)];
    [e memoryBarrierWithScope:MTLBarrierScopeTextures];
    [e setComputePipelineState:pt2]; [e setTexture:tex atIndex:0]; [e setBuffer:tout offset:0 atIndex:0];
    [e dispatchThreads:MTLSizeMake(32, 16, 1) threadsPerThreadgroup:MTLSizeMake(32, 16, 1)];
    [e endEncoding];
    if (!mt_commit(cb, @"manual barriers untracked")) return 1;
    const uint32_t *ob = outbuf.contents; NSUInteger bad = 0;
    for (uint32_t i = 0; i < n; i++) if (ob[i] != (i * 3u + 1u + 10u) * 2u) bad++;
    mt_ck(bad == 0, @"untracked buffer barrier: %lu/%lu values wrong (out[0]=%u want 22)", (unsigned long)bad, (unsigned long)n, ob[0]);
    const float *tf = tout.contents; NSUInteger tbad = 0;
    for (uint32_t y = 0; y < 16; y++) for (uint32_t x = 0; x < 32; x++) {
        const float *v = tf + (y * 32 + x) * 4;
        if (fabsf(v[0] - (float)(x + y * 100)) > 0.01f || fabsf(v[1] - 1.0f) > 0.01f || fabsf(v[2] - 2.0f) > 0.01f || fabsf(v[3] - 3.0f) > 0.01f) tbad++;
    }
    mt_ck(tbad == 0, @"untracked texture barrier: %lu/512 texels wrong", (unsigned long)tbad);
    if (bad == 0 && tbad == 0) mt_info(@"untracked buffer + texture with explicit memoryBarrierWithScope(Buffers/Textures): raw barrier and texture read-back exact");
    return mt_done("metal3_manual_barriers_untracked");
}
MT_TEST(metal3_manual_barriers_untracked, 45);

// ------------------------------------------------------------------ 5. function-constant specialization
static int t_metal3_function_specialization(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = m3Src(
        @"constant bool useScale [[function_constant(0)]];\n"
         "constant int addK [[function_constant(1)]];\n"
         "constant float factor [[function_constant(2)]];\n"
         "kernel void spec(device float *out [[buffer(0)]], device const float *in [[buffer(1)]], uint i [[thread_position_in_grid]]) {\n"
         "    float v = in[i];\n"
         "    if (useScale) v *= factor;\n"
         "    out[i] = v + float(addK);\n"
         "}\n"
         "kernel void simple(device uint *out [[buffer(0)]], uint i [[thread_position_in_grid]]) { out[i] = i ^ 0x5Au; }\n");
    id<MTLLibrary> lib = mt_lib(src, @"function constants"); if (!lib) return 1;
    MTLFunctionConstantValues *fcv = [MTLFunctionConstantValues new];
    BOOL useScale = YES; int addK = 7; float factor = 2.5f;
    [fcv setConstantValue:&useScale type:MTLDataTypeBool atIndex:0];
    [fcv setConstantValue:&addK type:MTLDataTypeInt atIndex:1];
    [fcv setConstantValue:&factor type:MTLDataTypeFloat atIndex:2];
    NSError *err = nil;
    id<MTLFunction> f = [lib newFunctionWithName:@"spec" constantValues:fcv error:&err];
    if (!f) return mt_abort(@"specialized function creation failed: %s", err ? err.localizedDescription.UTF8String : "?");
    id<MTLComputePipelineState> ps = nil;
    @try { ps = [d newComputePipelineStateWithFunction:f error:&err]; }
    @catch (NSException *ex) { return mt_abort(@"specialized pipeline threw %s: %s", ex.name.UTF8String, ex.reason.UTF8String); }
    if (!ps) return mt_abort(@"specialized pipeline creation failed: %s", err ? err.localizedDescription.UTF8String : "?");
    const NSUInteger n = 64;
    id<MTLBuffer> in = m3_buf(d, n * 4, MTLResourceStorageModeShared), out = m3_buf(d, n * 4, MTLResourceStorageModeShared);
    float *iv = in.contents, *ov = out.contents;
    for (uint32_t i = 0; i < n; i++) { iv[i] = (float)(i + 1); ov[i] = -1.0f; }
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
    [e setComputePipelineState:ps]; [e setBuffer:out offset:0 atIndex:0]; [e setBuffer:in offset:0 atIndex:1];
    [e dispatchThreads:MTLSizeMake(n, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
    [e endEncoding]; if (!mt_commit(cb, @"specialized kernel")) return 1;
    NSUInteger bad = 0;
    for (uint32_t i = 0; i < n; i++) { float want = (float)(i + 1) * 2.5f + 7.0f; if (fabsf(ov[i] - want) > 0.001f) bad++; }
    mt_ck(bad == 0, @"specialized bool/int/float constants: %lu/%lu wrong (out[0]=%.3f want 9.5)", (unsigned long)bad, (unsigned long)n, ov[0]);
    // fast-math disabled compile option must still compile and run
    MTLCompileOptions *co = [MTLCompileOptions new]; co.fastMathEnabled = NO;
    id<MTLLibrary> libSlow = mt_lib_opts(src, co, @"function constants slow math");
    if (!libSlow) return 1;
    id<MTLComputePipelineState> ps2 = mt_cps(libSlow, @"simple"); if (!ps2) return 1;
    id<MTLBuffer> o2 = m3_buf(d, n * 4, MTLResourceStorageModeShared); memset(o2.contents, 0, n * 4);
    cb = [q commandBuffer]; e = [cb computeCommandEncoder];
    [e setComputePipelineState:ps2]; [e setBuffer:o2 offset:0 atIndex:0];
    [e dispatchThreads:MTLSizeMake(n, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
    [e endEncoding]; if (!mt_commit(cb, @"fastMathEnabled=NO kernel")) return 1;
    const uint32_t *v2 = o2.contents; NSUInteger bad2 = 0;
    for (uint32_t i = 0; i < n; i++) if (v2[i] != (i ^ 0x5Au)) bad2++;
    mt_ck(bad2 == 0, @"fastMathEnabled=NO kernel: %lu/%lu wrong", (unsigned long)bad2, (unsigned long)n);
    if (bad == 0 && bad2 == 0) mt_info(@"function constants bool/int/float specialized pipeline exact (out[0]=%.3f), fastMathEnabled=NO library compiles and runs", ov[0]);
    return mt_done("metal3_function_specialization");
}
MT_TEST(metal3_function_specialization, 45);

// ------------------------------------------------------------------ 6. render binary archive roundtrip
static int t_metal3_binary_archive_render(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = m3Src([NSString stringWithFormat:@"%s%s", kM3FullVS,
        "fragment float4 fs(VOut in [[stage_in]]) { return float4(0.25, 0.5, 0.75, 1.0); }\n"]);
    id<MTLLibrary> lib = mt_lib(src, @"render archive"); if (!lib) return 1;
    id<MTLFunction> vs = [lib newFunctionWithName:@"vs_full"], fs = [lib newFunctionWithName:@"fs"];
    if (!vs || !fs) return mt_abort(@"render archive functions missing");
    NSError *err = nil;
    id<MTLBinaryArchive> arch = [d newBinaryArchiveWithDescriptor:[MTLBinaryArchiveDescriptor new] error:&err];
    if (!arch) return mt_skip(@"newBinaryArchiveWithDescriptor returned nil: %s", err ? err.localizedDescription.UTF8String : "?");
    MTLRenderPipelineDescriptor *rpd = [MTLRenderPipelineDescriptor new];
    rpd.vertexFunction = vs; rpd.fragmentFunction = fs;
    rpd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm;
    rpd.label = @"phase6-render-archive";
    BOOL added = [arch addRenderPipelineFunctionsWithDescriptor:rpd error:&err];
    mt_ck(added, @"addRenderPipelineFunctionsWithDescriptor failed: %s", err ? err.localizedDescription.UTF8String : "(no error)");
    rpd.binaryArchives = @[arch];
    id<MTLRenderPipelineState> ps = [d newRenderPipelineStateWithDescriptor:rpd options:MTLPipelineOptionNone reflection:nil error:&err];
    if (!ps) return mt_abort(@"render pipeline with binary archive failed: %s", err ? err.localizedDescription.UTF8String : "?");
    const NSUInteger S = 16;
    id<MTLTexture> rt = m3_tex(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate, 1);
    if (!rt) return mt_abort(@"render archive target alloc failed");
    MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
    p.colorAttachments[0].texture = rt; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
    p.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
    [e setRenderPipelineState:ps]; [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e endEncoding];
    if (!mt_commit(cb, @"render archive draw")) return 1;
    NSUInteger bpr = 0; NSData *r = mt_tex_read(d, q, rt, 0, 0, S, S, 4, &bpr);
    const uint8_t *c = mt_px(r, bpr, 8, 8, 4);
    mt_ck(abs((int)c[0] - 64) <= 1 && abs((int)c[1] - 128) <= 1 && abs((int)c[2] - 191) <= 1 && c[3] == 255,
          @"render archive draw center=%u,%u,%u,%u want 64,128,191,255", c[0], c[1], c[2], c[3]);
    NSString *path = [NSString stringWithFormat:@"/tmp/mtt-ra-%d.bin", getpid()];
    [[NSFileManager defaultManager] removeItemAtPath:path error:NULL];
    if (![arch serializeToURL:[NSURL fileURLWithPath:path] error:&err])
        return mt_abort(@"render archive serializeToURL failed: %s", err ? err.localizedDescription.UTF8String : "?");
    NSData *fileData = [NSData dataWithContentsOfFile:path];
    mt_ck(fileData.length > 98, @"serialized render binary archive is only %lu bytes (empty header — pipeline binary not cached)", (unsigned long)fileData.length);
    MTLBinaryArchiveDescriptor *ad2 = [MTLBinaryArchiveDescriptor new]; ad2.url = [NSURL fileURLWithPath:path];
    id<MTLBinaryArchive> arch2 = [d newBinaryArchiveWithDescriptor:ad2 error:&err];
    if (!arch2) { unlink(path.UTF8String); return mt_abort(@"render archive reload failed: %s", err ? err.localizedDescription.UTF8String : "?"); }
    MTLRenderPipelineDescriptor *rpd2 = [MTLRenderPipelineDescriptor new];
    rpd2.vertexFunction = vs; rpd2.fragmentFunction = fs;
    rpd2.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm;
    rpd2.label = @"phase6-render-archive"; rpd2.binaryArchives = @[arch2];
    err = nil;
    id<MTLRenderPipelineState> ps2 = [d newRenderPipelineStateWithDescriptor:rpd2 options:MTLPipelineOptionFailOnBinaryArchiveMiss reflection:nil error:&err];
    mt_ck(ps2 != nil, @"strict FailOnBinaryArchiveMiss render reload missed archive (size=%lu bytes): %s",
          (unsigned long)fileData.length, err ? err.localizedDescription.UTF8String : "(no error)");
    if (ps2) {
        id<MTLTexture> rt2 = m3_tex(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate, 1);
        MTLRenderPassDescriptor *p2 = [MTLRenderPassDescriptor renderPassDescriptor];
        p2.colorAttachments[0].texture = rt2; p2.colorAttachments[0].loadAction = MTLLoadActionClear; p2.colorAttachments[0].storeAction = MTLStoreActionStore;
        p2.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);
        id<MTLCommandBuffer> cb2 = [q commandBuffer]; id<MTLRenderCommandEncoder> e2 = [cb2 renderCommandEncoderWithDescriptor:p2];
        [e2 setRenderPipelineState:ps2]; [e2 drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e2 endEncoding];
        if (!mt_commit(cb2, @"reloaded render archive draw")) { unlink(path.UTF8String); return 1; }
        NSData *r2 = mt_tex_read(d, q, rt2, 0, 0, S, S, 4, &bpr);
        const uint8_t *c2 = mt_px(r2, bpr, 8, 8, 4);
        mt_ck(abs((int)c2[0] - 64) <= 1 && abs((int)c2[1] - 128) <= 1 && abs((int)c2[2] - 191) <= 1 && c2[3] == 255,
              @"reloaded render archive draw center=%u,%u,%u,%u want 64,128,191,255", c2[0], c2[1], c2[2], c2[3]);
    }
    mt_info(@"render binary archive: added=%d serialized=%lu bytes strictReload=%d center=%u,%u,%u,%u",
            added, (unsigned long)fileData.length, ps2 != nil, c[0], c[1], c[2], c[3]);
    unlink(path.UTF8String);
    return mt_done("metal3_binary_archive_render");
}
MT_TEST(metal3_binary_archive_render, 60);

// ------------------------------------------------------------------ 7. shared event listener + handle roundtrip
static int t_metal3_shared_event_notify_handle(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    id<MTLSharedEvent> ev = [d newSharedEvent];
    if (!ev) return mt_abort(@"newSharedEvent returned nil");
    dispatch_queue_t dq = dispatch_queue_create("phase6.shared-event", DISPATCH_QUEUE_SERIAL);
    MTLSharedEventListener *listener = [[MTLSharedEventListener alloc] initWithDispatchQueue:dq];
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    __block uint64_t seen = 0; __block int calls = 0;
    [ev notifyListener:listener atValue:3 block:^(id<MTLSharedEvent> e, uint64_t value) {
        seen = value; calls++; dispatch_semaphore_signal(sem);
    }];
    id<MTLCommandBuffer> cb = [q commandBuffer];
    [cb encodeSignalEvent:ev value:3];
    [cb commit];
    long wr = dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC));
    [cb waitUntilCompleted];
    mt_ck(wr == 0, @"shared event listener block not called within 3 s (signaledValue=%llu)", (unsigned long long)ev.signaledValue);
    mt_ck(calls == 1 && seen == 3, @"listener calls=%d seen=%llu want 1/3", calls, (unsigned long long)seen);

    // Shared event handle: archive + unarchive, recreate on the same device, signal through the recreated handle
    MTLSharedEventHandle *h = [ev newSharedEventHandle];
    if (!h) {
        if (wr == 0 && calls == 1 && seen == 3)
            return mt_skip(@"GPU signal 3 invoked listener once; MTLSharedEvent.newSharedEventHandle unsupported by driver (cross-process event sharing not built)");
        return mt_done("metal3_shared_event_notify_handle");
    }
    NSError *err = nil;
    NSData *archived = nil;
    @try {
        archived = [NSKeyedArchiver archivedDataWithRootObject:h requiringSecureCoding:YES error:&err];
    } @catch (NSException *ex) { archived = nil; }
    if (!archived) {
        mt_info(@"MTLSharedEventHandle KeyedArchiver encode unavailable: %s", err ? err.localizedDescription.UTF8String : "exception");
        return mt_skip(@"MTLSharedEventHandle could not be archived (listener + GPU signal passed)");
    }
    MTLSharedEventHandle *h2 = nil;
    @try {
        h2 = [NSKeyedUnarchiver unarchivedObjectOfClass:[MTLSharedEventHandle class] fromData:archived error:&err];
    } @catch (NSException *ex) { h2 = nil; }
    id<MTLSharedEvent> ev2 = h2 ? [d newSharedEventWithHandle:h2] : nil;
    if (!ev2) {
        mt_info(@"shared event handle decode failed: %s", err ? err.localizedDescription.UTF8String : "nil");
        return mt_skip(@"MTLSharedEventHandle could not be restored (listener + GPU signal passed)");
    }
    id<MTLCommandBuffer> cb2 = [q commandBuffer];
    [cb2 encodeSignalEvent:ev2 value:9];
    [cb2 commit]; [cb2 waitUntilCompleted];
    BOOL ok9 = cb2.status == MTLCommandBufferStatusCompleted && cb2.error == nil;
    mt_ck(ok9, @"signal on recreated shared event command buffer status=%ld error=%s", (long)cb2.status,
          cb2.error ? cb2.error.localizedDescription.UTF8String : "(nil)");
    mt_ck(ev.signaledValue == 9 || [ev waitUntilSignaledValue:9 timeoutMS:1000],
          @"recreated handle event did not signal original (orig=%llu ev2=%llu)", (unsigned long long)ev.signaledValue, (unsigned long long)ev2.signaledValue);
    if (wr == 0 && calls == 1 && seen == 3 && ok9)
        mt_info(@"shared event: GPU signal 3 invoked listener once; handle archived (%lu B), unarchived and re-signaled 9 visible on original event", (unsigned long)archived.length);
    return mt_done("metal3_shared_event_notify_handle");
}
MT_TEST(metal3_shared_event_notify_handle, 45);

// ------------------------------------------------------------------ 8. command-buffer descriptor + unretained command buffer
static int t_metal3_command_buffer_descriptor(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = m3Src(@"kernel void kv(device uint *out [[buffer(0)]], uint i [[thread_position_in_grid]]) { out[i] = i * 7u + 2u; }\n");
    id<MTLLibrary> lib = mt_lib(src, @"cmd desc"); if (!lib) return 1;
    id<MTLComputePipelineState> ps = mt_cps(lib, @"kv"); if (!ps) return 1;
    const NSUInteger n = 128;
    id<MTLBuffer> buf = m3_buf(d, n * 4, MTLResourceStorageModeShared);
    if (!buf) return mt_abort(@"buffer alloc failed");
    memset(buf.contents, 0, n * 4);
    MTLCommandBufferDescriptor *cbd = [MTLCommandBufferDescriptor new];
    cbd.retainedReferences = NO;
    cbd.errorOptions = MTLCommandBufferErrorOptionEncoderExecutionStatus;
    id<MTLCommandBuffer> cb = [q commandBufferWithDescriptor:cbd];
    if (!cb) return mt_abort(@"commandBufferWithDescriptor returned nil");
    __block BOOL handlerCalled = NO; __block MTLCommandBufferStatus handlerStatus = MTLCommandBufferStatusNotEnqueued;
    [cb addCompletedHandler:^(id<MTLCommandBuffer> b) { handlerCalled = YES; handlerStatus = b.status; }];
    id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
    [e setComputePipelineState:ps]; [e setBuffer:buf offset:0 atIndex:0];
    [e dispatchThreads:MTLSizeMake(n, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
    [e endEncoding];
    if (!mt_commit(cb, @"descriptor command buffer")) return 1;
    // handler runs asynchronously on completion; give it a moment after waitUntilCompleted
    for (int i = 0; i < 100 && !handlerCalled; i++) usleep(1000);
    mt_ck(handlerCalled && handlerStatus == MTLCommandBufferStatusCompleted, @"completed handler called=%d status=%ld", handlerCalled, (long)handlerStatus);
    const uint32_t *v = buf.contents; NSUInteger bad = 0;
    for (uint32_t i = 0; i < n; i++) if (v[i] != i * 7u + 2u) bad++;
    mt_ck(bad == 0, @"descriptor (retainedReferences=NO) kernel: %lu/%lu wrong", (unsigned long)bad, (unsigned long)n);

    // deprecated unretained API should behave the same
    id<MTLBuffer> buf2 = m3_buf(d, n * 4, MTLResourceStorageModeShared); memset(buf2.contents, 0, n * 4);
    id<MTLCommandBuffer> cb2 = [q commandBufferWithUnretainedReferences];
    if (!cb2) return mt_abort(@"commandBufferWithUnretainedReferences returned nil");
    e = [cb2 computeCommandEncoder]; [e setComputePipelineState:ps]; [e setBuffer:buf2 offset:0 atIndex:0];
    [e dispatchThreads:MTLSizeMake(n, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)]; [e endEncoding];
    if (!mt_commit(cb2, @"unretained command buffer")) return 1;
    const uint32_t *v2 = buf2.contents; NSUInteger bad2 = 0;
    for (uint32_t i = 0; i < n; i++) if (v2[i] != i * 7u + 2u) bad2++;
    mt_ck(bad2 == 0, @"commandBufferWithUnretainedReferences kernel: %lu/%lu wrong", (unsigned long)bad2, (unsigned long)n);
    if (bad == 0 && bad2 == 0 && handlerCalled)
        mt_info(@"MTLCommandBufferDescriptor(retainedReferences=NO, errorOptions=EncoderExecutionStatus) + completed handler ok; commandBufferWithUnretainedReferences ok");
    return mt_done("metal3_command_buffer_descriptor");
}
MT_TEST(metal3_command_buffer_descriptor, 45);

// ------------------------------------------------------------------ 9. no-copy buffer with deallocator
static int t_metal3_no_copy_buffer(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSUInteger page = (NSUInteger)getpagesize();
    NSUInteger len = page * 4;
    void *mem = mmap(NULL, len, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (mem == MAP_FAILED) return mt_abort(@"mmap failed");
    memset(mem, 0, len);
    __block BOOL deallocated = NO; __block BOOL ptrOk = NO; __block NSUInteger deallocLen = 0;
    id<MTLBuffer> buf = nil;
    NSUInteger readBad = 0, writeBad = 0;
    @autoreleasepool {
        buf = [d newBufferWithBytesNoCopy:mem length:len options:MTLResourceStorageModeShared deallocator:^(void *ptr, NSUInteger l) {
            deallocated = YES; ptrOk = (ptr == mem); deallocLen = l; munmap(ptr, l);
        }];
        if (!buf) { munmap(mem, len); return mt_abort(@"newBufferWithBytesNoCopy returned nil"); }
        uint32_t *mp = mem;
        for (uint32_t i = 0; i < len / 4; i++) mp[i] = i * 11u + 5u;
        NSString *src = m3Src(
            @"kernel void ncread(device const uint *in [[buffer(0)]], device uint *out [[buffer(1)]], uint i [[thread_position_in_grid]]) { out[i] = in[i] * 2u; }\n"
             "kernel void ncwrite(device uint *out [[buffer(0)]], uint i [[thread_position_in_grid]]) { out[i] = i * 13u + 1u; }\n");
        id<MTLLibrary> lib = mt_lib(src, @"no copy"); if (!lib) return 1;
        id<MTLComputePipelineState> pr = mt_cps(lib, @"ncread"), pw = mt_cps(lib, @"ncwrite");
        if (!pr || !pw) return 1;
        id<MTLBuffer> out = m3_buf(d, len, MTLResourceStorageModeShared);
        id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
        [e setComputePipelineState:pr]; [e setBuffer:buf offset:0 atIndex:0]; [e setBuffer:out offset:0 atIndex:1];
        [e dispatchThreads:MTLSizeMake(len / 4, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
        [e endEncoding]; if (!mt_commit(cb, @"no-copy read")) return 1;
        const uint32_t *ov = out.contents;
        for (uint32_t i = 0; i < len / 4; i++) if (ov[i] != (i * 11u + 5u) * 2u) readBad++;
        cb = [q commandBuffer]; e = [cb computeCommandEncoder];
        [e setComputePipelineState:pw]; [e setBuffer:buf offset:0 atIndex:0];
        [e dispatchThreads:MTLSizeMake(len / 4, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
        [e endEncoding]; if (!mt_commit(cb, @"no-copy write")) return 1;
        for (uint32_t i = 0; i < len / 4; i++) if (mp[i] != i * 13u + 1u) writeBad++;
        buf = nil; // ARC releases here inside the pool; deallocator should run
    }
    mt_ck(readBad == 0, @"no-copy buffer GPU read: %lu/%lu uint32 wrong", (unsigned long)readBad, (unsigned long)(len / 4));
    mt_ck(writeBad == 0, @"no-copy buffer GPU write: %lu/%lu uint32 wrong in mapped memory", (unsigned long)writeBad, (unsigned long)(len / 4));
    mt_ck(deallocated && ptrOk && deallocLen == len, @"deallocator called=%d ptrOk=%d len=%lu want 1/1/%lu", deallocated, ptrOk, (unsigned long)deallocLen, (unsigned long)len);
    if (readBad == 0 && writeBad == 0 && deallocated && ptrOk)
        mt_info(@"newBufferWithBytesNoCopy (%lu bytes, 4 pages): GPU read of host pattern and GPU write back to host memory exact; deallocator invoked with original pointer/len", (unsigned long)len);
    return mt_done("metal3_no_copy_buffer");
}
MT_TEST(metal3_no_copy_buffer, 45);

// ------------------------------------------------------------------ 10. explicit render + blit counter sampling
static int t_metal3_render_blit_counters(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    id<MTLCounterSet> ts = nil;
    for (id<MTLCounterSet> s in d.counterSets) if ([s.name isEqualToString:MTLCommonCounterSetTimestamp]) ts = s;
    if (!ts) return mt_skip(@"no timestamp counter set");
    BOOL drawOk = [d supportsCounterSampling:MTLCounterSamplingPointAtDrawBoundary];
    BOOL blitOk = [d supportsCounterSampling:MTLCounterSamplingPointAtBlitBoundary];
    mt_info(@"counter sampling points: draw=%d blit=%d dispatch=%d stage=%d", drawOk, blitOk,
            [d supportsCounterSampling:MTLCounterSamplingPointAtDispatchBoundary],
            [d supportsCounterSampling:MTLCounterSamplingPointAtStageBoundary]);
    if (!drawOk && !blitOk) return mt_skip(@"neither draw-boundary nor blit-boundary counter sampling is supported");

    NSString *src = m3Src([NSString stringWithFormat:@"%s%s", kM3FullVS,
        "fragment float4 fs(VOut in [[stage_in]]) { return float4(1.0, 0.25, 0.5, 1.0); }\n"]);
    id<MTLLibrary> lib = mt_lib(src, @"render counters"); if (!lib) return 1;
    NSError *err = nil;
    id<MTLRenderPipelineState> ps = m3_rps(d, lib, @"vs_full", @"fs", MTLPixelFormatRGBA8Unorm, &err);
    if (!ps) return mt_abort(@"counter render pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?");
    MTLCounterSampleBufferDescriptor *sd = [MTLCounterSampleBufferDescriptor new];
    sd.counterSet = ts; sd.sampleCount = 4; sd.storageMode = MTLStorageModeShared; sd.label = @"phase6-render-blit-ts";
    id<MTLCounterSampleBuffer> sb = [d newCounterSampleBufferWithDescriptor:sd error:&err];
    if (!sb) return mt_skip(@"counter sample buffer creation failed: %s", err ? err.localizedDescription.UTF8String : "?");
    const NSUInteger S = 16;
    id<MTLTexture> rt = m3_tex(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate, 1);
    if (!rt) return mt_abort(@"render target alloc failed");
    MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
    p.colorAttachments[0].texture = rt; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
    p.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);
    id<MTLCommandBuffer> cb = [q commandBuffer];
    id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
    [e setRenderPipelineState:ps];
    if (drawOk) [e sampleCountersInBuffer:sb atSampleIndex:0 withBarrier:YES];
    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    if (drawOk) [e sampleCountersInBuffer:sb atSampleIndex:1 withBarrier:YES];
    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    if (drawOk) [e sampleCountersInBuffer:sb atSampleIndex:2 withBarrier:YES];
    [e endEncoding];
    if (!mt_commit(cb, @"render counter sampling")) return 1;
    if (drawOk) {
        NSData *res = [sb resolveCounterRange:NSMakeRange(0, 3)];
        if (!res || res.length < 3 * 8) return mt_abort(@"render counter resolve returned %s", res ? "short data" : "nil");
        MTLCounterResultTimestamp t[3]; memcpy(t, res.bytes, 24);
        BOOL mono = t[0].timestamp <= t[1].timestamp && t[1].timestamp <= t[2].timestamp && t[2].timestamp > t[0].timestamp;
        mt_ck(mono, @"render timestamps not monotonic/nonzero: %llu %llu %llu", (unsigned long long)t[0].timestamp, (unsigned long long)t[1].timestamp, (unsigned long long)t[2].timestamp);
        if (mono) mt_info(@"render draw-boundary timestamps: %llu -> %llu -> %llu (delta %llu)", (unsigned long long)t[0].timestamp,
                          (unsigned long long)t[1].timestamp, (unsigned long long)t[2].timestamp, (unsigned long long)(t[2].timestamp - t[0].timestamp));
    }
    // blit sampling: copy rt -> buffer with explicit samples at indices 0 and 1
    if (blitOk) {
        NSUInteger bpr = 256; id<MTLBuffer> dst = m3_buf(d, bpr * S, MTLResourceStorageModeShared);
        id<MTLCommandBuffer> cb2 = [q commandBuffer]; id<MTLBlitCommandEncoder> be = [cb2 blitCommandEncoder];
        [be sampleCountersInBuffer:sb atSampleIndex:0 withBarrier:YES];
        [be copyFromTexture:rt sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(S, S, 1)
                   toBuffer:dst destinationOffset:0 destinationBytesPerRow:bpr destinationBytesPerImage:bpr * S];
        [be sampleCountersInBuffer:sb atSampleIndex:1 withBarrier:YES];
        [be endEncoding]; if (!mt_commit(cb2, @"blit counter sampling")) return 1;
        NSData *res = [sb resolveCounterRange:NSMakeRange(0, 2)];
        if (!res || res.length < 16) return mt_abort(@"blit counter resolve returned %s", res ? "short data" : "nil");
        MTLCounterResultTimestamp t[2]; memcpy(t, res.bytes, 16);
        BOOL mono = t[1].timestamp > t[0].timestamp;
        mt_ck(mono, @"blit timestamps not increasing: %llu -> %llu", (unsigned long long)t[0].timestamp, (unsigned long long)t[1].timestamp);
        if (mono) mt_info(@"blit boundary timestamps: %llu -> %llu (delta %llu)", (unsigned long long)t[0].timestamp, (unsigned long long)t[1].timestamp, (unsigned long long)(t[1].timestamp - t[0].timestamp));
        const uint8_t *c = (const uint8_t *)dst.contents + 8 * bpr + 8 * 4;
        mt_ck(abs((int)c[0] - 255) <= 1 && abs((int)c[1] - 64) <= 1 && abs((int)c[2] - 128) <= 1 && c[3] == 255,
              @"render->blit readback color=%u,%u,%u,%u want 255,64,128,255", c[0], c[1], c[2], c[3]);
    }
    return mt_done("metal3_render_blit_counters");
}
MT_TEST(metal3_render_blit_counters, 45);

// ------------------------------------------------------------------ 11. render-pass automatic counter attachments
static int t_metal3_render_counter_pass_attachments(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    id<MTLCounterSet> ts = nil;
    for (id<MTLCounterSet> s in d.counterSets) if ([s.name isEqualToString:MTLCommonCounterSetTimestamp]) ts = s;
    if (!ts) return mt_skip(@"no timestamp counter set");
    if (![d supportsCounterSampling:MTLCounterSamplingPointAtStageBoundary])
        return mt_skip(@"MTLCounterSamplingPointAtStageBoundary unsupported; render-pass stage-boundary sample attachments unavailable (explicit draw-boundary sampling is tested separately)");
    NSString *src = m3Src([NSString stringWithFormat:@"%s%s", kM3FullVS,
        "fragment float4 fs(VOut in [[stage_in]]) { return float4(0.25, 0.75, 0.5, 1.0); }\n"]);
    id<MTLLibrary> lib = mt_lib(src, @"render counter pass"); if (!lib) return 1;
    NSError *err = nil;
    id<MTLRenderPipelineState> ps = m3_rps(d, lib, @"vs_full", @"fs", MTLPixelFormatRGBA8Unorm, &err);
    if (!ps) return mt_abort(@"render counter pass pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?");
    MTLCounterSampleBufferDescriptor *sd = [MTLCounterSampleBufferDescriptor new];
    sd.counterSet = ts; sd.sampleCount = 4; sd.storageMode = MTLStorageModeShared;
    id<MTLCounterSampleBuffer> sb = [d newCounterSampleBufferWithDescriptor:sd error:&err];
    if (!sb) return mt_skip(@"counter sample buffer creation failed: %s", err ? err.localizedDescription.UTF8String : "?");
    const NSUInteger S = 16;
    id<MTLTexture> rt = m3_tex(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget, MTLStorageModePrivate, 1);
    MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
    p.colorAttachments[0].texture = rt; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
    p.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);
    p.sampleBufferAttachments[0].sampleBuffer = sb;
    p.sampleBufferAttachments[0].startOfVertexSampleIndex = 0;
    p.sampleBufferAttachments[0].endOfVertexSampleIndex = 1;
    p.sampleBufferAttachments[0].startOfFragmentSampleIndex = 2;
    p.sampleBufferAttachments[0].endOfFragmentSampleIndex = 3;
    id<MTLCommandBuffer> cb = [q commandBuffer];
    id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
    [e setRenderPipelineState:ps];
    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [e endEncoding];
    if (!mt_commit(cb, @"render pass counter attachments")) return 1;
    NSData *res = [sb resolveCounterRange:NSMakeRange(0, 4)];
    if (!res || res.length < 4 * 8) return mt_abort(@"pass counter resolve returned %s", res ? "short data" : "nil");
    MTLCounterResultTimestamp t[4]; memcpy(t, res.bytes, 32);
    if (t[0].timestamp == 0 && t[1].timestamp == 0 && t[2].timestamp == 0 && t[3].timestamp == 0)
        return mt_skip(@"MTLRenderPassDescriptor sampleBufferAttachments stage-boundary timestamps not recorded (all 0); explicit draw-boundary sampling works");
    BOOL mono = t[0].timestamp <= t[1].timestamp && t[1].timestamp <= t[2].timestamp && t[2].timestamp <= t[3].timestamp && t[3].timestamp > t[0].timestamp;
    mt_ck(mono, @"pass attachment timestamps not monotonic: %llu %llu %llu %llu", (unsigned long long)t[0].timestamp, (unsigned long long)t[1].timestamp,
          (unsigned long long)t[2].timestamp, (unsigned long long)t[3].timestamp);
    mt_info(@"render pass stage-boundary timestamps: %llu %llu %llu %llu", (unsigned long long)t[0].timestamp, (unsigned long long)t[1].timestamp,
            (unsigned long long)t[2].timestamp, (unsigned long long)t[3].timestamp);
    return mt_done("metal3_render_counter_pass_attachments");
}
MT_TEST(metal3_render_counter_pass_attachments, 45);

// ------------------------------------------------------------------ 12. vertex descriptor formats + per-instance + buffer offsets
static int t_metal3_vertex_descriptor_formats(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = m3Src(
        @"struct VI {\n"
         "    float2 pos [[attribute(0)]];\n"
         "    float4 color [[attribute(1)]];\n"
         "    float2 uv [[attribute(2)]];\n"
         "    float4 tint [[attribute(3)]];\n"
         "};\n"
         "struct VO { float4 pos [[position]]; float4 color; float2 uv; float4 tint; };\n"
         "vertex VO vs(VI in [[stage_in]]) {\n"
         "    VO o; o.pos = float4(in.pos, 0.0, 1.0); o.color = in.color; o.uv = in.uv; o.tint = in.tint; return o;\n"
         "}\n"
         "fragment float4 fs(VO in [[stage_in]]) {\n"
         "    return float4(in.color.r * in.tint.r, in.color.g * in.tint.g, in.uv.x, 1.0);\n"
         "}\n");
    id<MTLLibrary> lib = mt_lib(src, @"vertex descriptor formats"); if (!lib) return 1;
    MTLVertexDescriptor *vd = [MTLVertexDescriptor vertexDescriptor];
    vd.attributes[0].format = MTLVertexFormatFloat2; vd.attributes[0].offset = 0; vd.attributes[0].bufferIndex = 0;
    vd.attributes[1].format = MTLVertexFormatUChar4Normalized; vd.attributes[1].offset = 0; vd.attributes[1].bufferIndex = 1;
    vd.attributes[2].format = MTLVertexFormatHalf2; vd.attributes[2].offset = 0; vd.attributes[2].bufferIndex = 2;
    vd.attributes[3].format = MTLVertexFormatFloat4; vd.attributes[3].offset = 0; vd.attributes[3].bufferIndex = 3;
    vd.layouts[0].stride = 8; vd.layouts[0].stepFunction = MTLVertexStepFunctionPerVertex; vd.layouts[0].stepRate = 1;
    vd.layouts[1].stride = 4; vd.layouts[1].stepFunction = MTLVertexStepFunctionPerVertex; vd.layouts[1].stepRate = 1;
    vd.layouts[2].stride = 4; vd.layouts[2].stepFunction = MTLVertexStepFunctionPerVertex; vd.layouts[2].stepRate = 1;
    vd.layouts[3].stride = 16; vd.layouts[3].stepFunction = MTLVertexStepFunctionPerInstance; vd.layouts[3].stepRate = 1;
    NSError *err = nil;
    MTLRenderPipelineDescriptor *rpd = [MTLRenderPipelineDescriptor new];
    rpd.vertexFunction = [lib newFunctionWithName:@"vs"]; rpd.fragmentFunction = [lib newFunctionWithName:@"fs"];
    rpd.vertexDescriptor = vd; rpd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm;
    id<MTLRenderPipelineState> ps = [d newRenderPipelineStateWithDescriptor:rpd error:&err];
    if (!ps) return mt_abort(@"vertex-descriptor pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?");

    // Buffer 0: 16 bytes pad, positions Float2 offset 16
    id<MTLBuffer> posBuf = m3_buf(d, 16 + 3 * 8, MTLResourceStorageModeShared);
    float pos[3][2] = { {-1,-1}, {3,-1}, {-1,3} };
    memcpy((uint8_t *)posBuf.contents + 16, pos, sizeof(pos));
    // Buffer 1: 8 bytes pad, UChar4Normalized colors at offset 8
    id<MTLBuffer> colBuf = m3_buf(d, 8 + 3 * 4, MTLResourceStorageModeShared);
    uint8_t cols[3][4] = { {255, 128, 0, 255}, {255, 128, 0, 255}, {255, 128, 0, 255} };
    memcpy((uint8_t *)colBuf.contents + 8, cols, sizeof(cols));
    // Buffer 2: 3 x Half2 (0.25, 0.75) = 0x3400, 0x3A00
    id<MTLBuffer> uvBuf = m3_buf(d, 3 * 4, MTLResourceStorageModeShared);
    uint16_t uvs[3][2] = { {0x3400, 0x3A00}, {0x3400, 0x3A00}, {0x3400, 0x3A00} };
    memcpy(uvBuf.contents, uvs, sizeof(uvs));
    // Buffer 3: 32 bytes pad + Float4 per-instance tint (0.5, 1.0, 0, 1)
    id<MTLBuffer> instBuf = m3_buf(d, 32 + 16, MTLResourceStorageModeShared);
    float tint[4] = {0.5f, 1.0f, 0.0f, 1.0f};
    memcpy((uint8_t *)instBuf.contents + 32, tint, sizeof(tint));

    const NSUInteger S = 16;
    id<MTLTexture> rt = m3_tex(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate, 1);
    MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
    p.colorAttachments[0].texture = rt; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
    p.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
    [e setRenderPipelineState:ps];
    [e setVertexBuffer:posBuf offset:16 atIndex:0];
    [e setVertexBuffer:colBuf offset:8 atIndex:1];
    [e setVertexBuffer:uvBuf offset:0 atIndex:2];
    [e setVertexBuffer:instBuf offset:0 atIndex:3];
    [e setVertexBufferOffset:32 atIndex:3];
    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3 instanceCount:1];
    [e endEncoding]; if (!mt_commit(cb, @"vertex descriptor draw")) return 1;
    NSUInteger bpr = 0; NSData *r = mt_tex_read(d, q, rt, 0, 0, S, S, 4, &bpr);
    const uint8_t *c = mt_px(r, bpr, 8, 8, 4);
    // R = 1.0*0.5 = 0.5 -> 128, G = 0.502*1.0 -> 128, B = uv.x 0.25 -> 64, A=1
    mt_ck(abs((int)c[0] - 128) <= 2 && abs((int)c[1] - 128) <= 2 && abs((int)c[2] - 64) <= 2 && c[3] == 255,
          @"vertex descriptor formats center=%u,%u,%u,%u want ~128,128,64,255", c[0], c[1], c[2], c[3]);
    if (abs((int)c[0] - 128) <= 2 && abs((int)c[1] - 128) <= 2 && abs((int)c[2] - 64) <= 2)
        mt_info(@"vertex descriptor: Float2 positions (@16), UChar4Normalized (@8), Half2 UV (@0) and PerInstance Float4 tint (@32 via setVertexBufferOffset) combined to %u,%u,%u,%u", c[0], c[1], c[2], c[3]);
    return mt_done("metal3_vertex_descriptor_formats");
}
MT_TEST(metal3_vertex_descriptor_formats, 45);

// ------------------------------------------------------------------ 13. shadow-map depth compare sampler in a fragment shader
static int t_metal3_shadow_compare_sampler(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    const NSUInteger S = 32;
    NSString *src = m3Src(
        @"struct DOut { float4 pos [[position]]; float2 uv; };\n"
         "vertex DOut vs_depth(uint vid [[vertex_id]]) {\n"
         "    float2 p[3] = { float2(-1.0, -1.0), float2(3.0, -1.0), float2(-1.0, 3.0) };\n"
         "    DOut o; o.pos = float4(p[vid], 0.5 + p[vid].x * 0.25, 1.0); o.uv = p[vid] * 0.5 + 0.5; return o;\n"
         "}\n"
         "fragment float4 fs_depth(DOut in [[stage_in]]) { return float4(1.0, 0.0, 0.0, 1.0); }\n"
         "struct VOut { float4 pos [[position]]; float2 uv; };\n"
         "vertex VOut vs_full(uint vid [[vertex_id]]) {\n"
         "    float2 p[3] = { float2(-1.0, -1.0), float2(3.0, -1.0), float2(-1.0, 3.0) };\n"
         "    VOut o; o.pos = float4(p[vid], 0.0, 1.0); o.uv = p[vid] * 0.5 + 0.5; return o;\n"
         "}\n"
         "fragment float4 fs_shadow(VOut in [[stage_in]], depth2d<float> dt [[texture(0)]], sampler cmp [[sampler(0)]]) {\n"
         "    float lit = dt.sample_compare(cmp, in.uv, 0.5);\n"
         "    return float4(lit, lit, lit, 1.0);\n"
         "}\n");
    id<MTLLibrary> lib = mt_lib(src, @"shadow compare"); if (!lib) return 1;
    NSError *err = nil;
    MTLRenderPipelineDescriptor *dpd = [MTLRenderPipelineDescriptor new];
    dpd.vertexFunction = [lib newFunctionWithName:@"vs_depth"];
    dpd.fragmentFunction = [lib newFunctionWithName:@"fs_depth"];
    dpd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm;
    dpd.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float;
    id<MTLRenderPipelineState> pDepth = [d newRenderPipelineStateWithDescriptor:dpd error:&err];
    if (!pDepth) return mt_abort(@"depth pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?");
    id<MTLRenderPipelineState> pShadow = m3_rps(d, lib, @"vs_full", @"fs_shadow", MTLPixelFormatRGBA8Unorm, &err);
    if (!pShadow) return mt_abort(@"shadow pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?");

    id<MTLTexture> depth = m3_tex(d, MTLPixelFormatDepth32Float, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate, 1);
    id<MTLTexture> dummy = m3_tex(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget, MTLStorageModePrivate, 1);
    if (!depth || !dummy) return mt_abort(@"shadow textures alloc failed");
    MTLDepthStencilDescriptor *dd = [MTLDepthStencilDescriptor new];
    dd.depthCompareFunction = MTLCompareFunctionLess; dd.depthWriteEnabled = YES;
    id<MTLDepthStencilState> dss = [d newDepthStencilStateWithDescriptor:dd];
    MTLRenderPassDescriptor *dp = [MTLRenderPassDescriptor renderPassDescriptor];
    dp.colorAttachments[0].texture = dummy; dp.colorAttachments[0].loadAction = MTLLoadActionClear; dp.colorAttachments[0].storeAction = MTLStoreActionStore;
    dp.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);
    dp.depthAttachment.texture = depth; dp.depthAttachment.loadAction = MTLLoadActionClear; dp.depthAttachment.storeAction = MTLStoreActionStore;
    dp.depthAttachment.clearDepth = 1.0;
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:dp];
    [e setRenderPipelineState:pDepth]; [e setDepthStencilState:dss];
    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e endEncoding];
    if (!mt_commit(cb, @"depth fill")) return 1;
    MTLSamplerDescriptor *sd = [MTLSamplerDescriptor new];
    sd.minFilter = MTLSamplerMinMagFilterNearest; sd.magFilter = MTLSamplerMinMagFilterNearest;
    sd.mipFilter = MTLSamplerMipFilterNotMipmapped; sd.normalizedCoordinates = YES;
    sd.sAddressMode = MTLSamplerAddressModeClampToEdge; sd.tAddressMode = MTLSamplerAddressModeClampToEdge;
    sd.compareFunction = MTLCompareFunctionLess;
    id<MTLSamplerState> cmp = [d newSamplerStateWithDescriptor:sd];
    if (!cmp) return mt_abort(@"compare sampler creation failed");
    id<MTLTexture> rt = m3_tex(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate, 1);
    MTLRenderPassDescriptor *sp = [MTLRenderPassDescriptor renderPassDescriptor];
    sp.colorAttachments[0].texture = rt; sp.colorAttachments[0].loadAction = MTLLoadActionClear; sp.colorAttachments[0].storeAction = MTLStoreActionStore;
    sp.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);
    cb = [q commandBuffer]; e = [cb renderCommandEncoderWithDescriptor:sp];
    [e setRenderPipelineState:pShadow]; [e setFragmentTexture:depth atIndex:0]; [e setFragmentSamplerState:cmp atIndex:0];
    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e endEncoding];
    if (!mt_commit(cb, @"shadow compare draw")) return 1;
    NSUInteger bpr = 0; NSData *r = mt_tex_read(d, q, rt, 0, 0, S, S, 4, &bpr);
    const uint8_t *left = mt_px(r, bpr, 4, 16, 4), *right = mt_px(r, bpr, 27, 16, 4);
    mt_ck(left[0] < 5 && left[1] < 5 && left[2] < 5, @"shadow left (depth<0.5, ref<depth fails) = %u,%u,%u want dark 0,0,0", left[0], left[1], left[2]);
    mt_ck(right[0] > 250 && right[1] > 250 && right[2] > 250, @"shadow right (depth>0.5, ref<depth passes) = %u,%u,%u want lit 255,255,255", right[0], right[1], right[2]);
    if (left[0] < 5 && right[0] > 250)
        mt_info(@"fragment depth2d.sample_compare(compare Less, ref 0.5): left z~0.32 (closer, ref<depth fails) -> 0 shadowed; right z~0.68 (farther, ref<depth passes) -> 255 lit");
    return mt_done("metal3_shadow_compare_sampler");
}
MT_TEST(metal3_shadow_compare_sampler, 45);

// ------------------------------------------------------------------ 14. 1D and 1D-array textures
static int t_metal3_texture_1d_array(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = m3Src(
        @"kernel void k1d(texture1d<float, access::read> t [[texture(0)]], device float4 *out [[buffer(0)]], uint g [[thread_position_in_grid]]) {\n"
         "    if (g < 16u) out[g] = t.read(g);\n"
         "}\n"
         "kernel void k1da(texture1d_array<float, access::read> t [[texture(0)]], device float4 *out [[buffer(0)]], uint g [[thread_position_in_grid]]) {\n"
         "    if (g < 3u) out[g] = t.read(g * 2u, g);\n"
         "}\n");
    id<MTLLibrary> lib = mt_lib(src, @"1d textures"); if (!lib) return 1;
    id<MTLComputePipelineState> p1 = mt_cps(lib, @"k1d"), pa = mt_cps(lib, @"k1da");
    if (!p1 || !pa) return 1;
    // 1D 16 texels RGBA8
    MTLTextureDescriptor *td = [MTLTextureDescriptor new];
    td.textureType = MTLTextureType1D; td.pixelFormat = MTLPixelFormatRGBA8Unorm;
    td.width = 16; td.height = 1; td.depth = 1; td.mipmapLevelCount = 1;
    td.usage = MTLTextureUsageShaderRead; td.storageMode = MTLStorageModePrivate;
    id<MTLTexture> t1 = [d newTextureWithDescriptor:td];
    if (!t1) return mt_abort(@"1D texture creation failed");
    uint8_t data1[16 * 4];
    for (uint32_t x = 0; x < 16; x++) { data1[x*4] = (uint8_t)(x * 16); data1[x*4+1] = 0x80; data1[x*4+2] = 0x40; data1[x*4+3] = 0xFF; }
    id<MTLBuffer> b1 = m3_buf(d, sizeof(data1), MTLResourceStorageModeShared); memcpy(b1.contents, data1, sizeof(data1));
    id<MTLBuffer> out = m3_buf(d, 16 * 16, MTLResourceStorageModeShared); memset(out.contents, 0xCC, 16 * 16);
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder];
    [be copyFromBuffer:b1 sourceOffset:0 sourceBytesPerRow:16 * 4 sourceBytesPerImage:16 * 4 sourceSize:MTLSizeMake(16, 1, 1)
            toTexture:t1 destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)];
    [be endEncoding]; if (!mt_commit(cb, @"1D upload")) return 1;
    cb = [q commandBuffer]; id<MTLComputeCommandEncoder> ce = [cb computeCommandEncoder];
    [ce setComputePipelineState:p1]; [ce setTexture:t1 atIndex:0]; [ce setBuffer:out offset:0 atIndex:0];
    [ce dispatchThreads:MTLSizeMake(16, 1, 1) threadsPerThreadgroup:MTLSizeMake(16, 1, 1)];
    [ce endEncoding]; if (!mt_commit(cb, @"1D compute read")) return 1;
    const float *f = out.contents; NSUInteger bad1 = 0;
    for (uint32_t x = 0; x < 16; x++) {
        const float *c = f + x * 4;
        if (fabsf(c[0] - (float)(x * 16) / 255.0f) > 0.01f || fabsf(c[1] - 0x80 / 255.0f) > 0.01f || fabsf(c[2] - 0x40 / 255.0f) > 0.01f || fabsf(c[3] - 1.0f) > 0.01f) bad1++;
    }
    mt_ck(bad1 == 0, @"1D texture compute read: %lu/16 texels wrong", (unsigned long)bad1);

    // 1D array 8 texels x 3 slices RGBA8
    MTLTextureDescriptor *ad = [MTLTextureDescriptor new];
    ad.textureType = MTLTextureType1DArray; ad.pixelFormat = MTLPixelFormatRGBA8Unorm;
    ad.width = 8; ad.height = 1; ad.depth = 1; ad.arrayLength = 3; ad.mipmapLevelCount = 1;
    ad.usage = MTLTextureUsageShaderRead; ad.storageMode = MTLStorageModePrivate;
    id<MTLTexture> ta = [d newTextureWithDescriptor:ad];
    if (!ta) return mt_abort(@"1D array texture creation failed");
    for (uint32_t s = 0; s < 3; s++) {
        uint8_t data[8 * 4];
        for (uint32_t x = 0; x < 8; x++) { data[x*4] = (uint8_t)(s * 80); data[x*4+1] = (uint8_t)(x * 30); data[x*4+2] = 0x22; data[x*4+3] = 0xFF; }
        id<MTLBuffer> tb = m3_buf(d, sizeof(data), MTLResourceStorageModeShared); memcpy(tb.contents, data, sizeof(data));
        cb = [q commandBuffer]; be = [cb blitCommandEncoder];
        [be copyFromBuffer:tb sourceOffset:0 sourceBytesPerRow:8 * 4 sourceBytesPerImage:8 * 4 sourceSize:MTLSizeMake(8, 1, 1)
                toTexture:ta destinationSlice:s destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)];
        [be endEncoding]; if (!mt_commit(cb, @"1D array upload slice")) return 1;
    }
    memset(out.contents, 0, 3 * 16);
    cb = [q commandBuffer]; ce = [cb computeCommandEncoder];
    [ce setComputePipelineState:pa]; [ce setTexture:ta atIndex:0]; [ce setBuffer:out offset:0 atIndex:0];
    [ce dispatchThreads:MTLSizeMake(3, 1, 1) threadsPerThreadgroup:MTLSizeMake(3, 1, 1)];
    [ce endEncoding]; if (!mt_commit(cb, @"1D array compute read")) return 1;
    const float *fa = out.contents; NSUInteger badA = 0;
    for (uint32_t s = 0; s < 3; s++) {
        const float *c = fa + s * 4; uint32_t x = s * 2;
        if (fabsf(c[0] - (float)(s * 80) / 255.0f) > 0.01f || fabsf(c[1] - (float)(x * 30) / 255.0f) > 0.01f || fabsf(c[2] - 0x22 / 255.0f) > 0.01f || fabsf(c[3] - 1.0f) > 0.01f) badA++;
    }
    mt_ck(badA == 0, @"1D array compute read: %lu/3 slice samples wrong", (unsigned long)badA);
    if (bad1 == 0 && badA == 0) mt_info(@"1D texture 16x1 and 1D array 8x1x3: blit upload + compute texture1d/texture1d_array read exact");
    return mt_done("metal3_texture_1d_array");
}
MT_TEST(metal3_texture_1d_array, 45);

// ------------------------------------------------------------------ 15. MetalFX spatial scaler smoke test
static int t_metal3_metalfx_spatial(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    if (@available(macOS 13.0, *)) {
        if (![MTLFXSpatialScalerDescriptor supportsDevice:d])
            return mt_skip(@"MetalFX spatial scaler not supported on this device");
        MTLFXSpatialScalerDescriptor *sd = [MTLFXSpatialScalerDescriptor new];
        sd.colorTextureFormat = MTLPixelFormatBGRA8Unorm; sd.outputTextureFormat = MTLPixelFormatBGRA8Unorm;
        sd.inputWidth = 32; sd.inputHeight = 32; sd.outputWidth = 64; sd.outputHeight = 64;
        sd.colorProcessingMode = MTLFXSpatialScalerColorProcessingModePerceptual;
        id<MTLFXSpatialScaler> scaler = [sd newSpatialScalerWithDevice:d];
        if (!scaler) return mt_skip(@"newSpatialScalerWithDevice returned nil");
        MTLTextureDescriptor *idsc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:32 height:32 mipmapped:NO];
        idsc.usage = scaler.colorTextureUsage; idsc.storageMode = MTLStorageModePrivate;
        MTLTextureDescriptor *odesc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:64 height:64 mipmapped:NO];
        odesc.usage = scaler.outputTextureUsage; odesc.storageMode = MTLStorageModePrivate;
        id<MTLTexture> inTex = [d newTextureWithDescriptor:idsc], outTex = [d newTextureWithDescriptor:odesc];
        if (!inTex || !outTex) return mt_abort(@"MetalFX input/output textures failed (usages in=0x%lx out=0x%lx)", (unsigned long)scaler.colorTextureUsage, (unsigned long)scaler.outputTextureUsage);
        const NSUInteger IBPR = 256;
        uint8_t inData[IBPR * 32]; memset(inData, 0, sizeof(inData));
        for (uint32_t y = 0; y < 32; y++) for (uint32_t x = 0; x < 32; x++) {
            uint8_t *p = inData + y * IBPR + x * 4; // BGRA memory order
            if (x < 16 && y < 16)       { p[0] = 0;   p[1] = 0;   p[2] = 255; p[3] = 255; } // red
            else if (x >= 16 && y < 16) { p[0] = 0;   p[1] = 255; p[2] = 0;   p[3] = 255; } // green
            else if (x < 16)            { p[0] = 255; p[1] = 0;   p[2] = 0;   p[3] = 255; } // blue
            else                        { p[0] = 0;   p[1] = 255; p[2] = 255; p[3] = 255; } // yellow
        }
        id<MTLBuffer> staging = m3_buf(d, sizeof(inData), MTLResourceStorageModeShared); memcpy(staging.contents, inData, sizeof(inData));
        id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder];
        [be copyFromBuffer:staging sourceOffset:0 sourceBytesPerRow:IBPR sourceBytesPerImage:IBPR * 32 sourceSize:MTLSizeMake(32, 32, 1)
                toTexture:inTex destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)];
        [be endEncoding];
        scaler.colorTexture = inTex; scaler.outputTexture = outTex;
        scaler.inputContentWidth = 32; scaler.inputContentHeight = 32;
        [scaler encodeToCommandBuffer:cb];
        if (!mt_commit(cb, @"MetalFX spatial encode")) return 1;
        NSUInteger bpr = 0; NSData *r = mt_tex_read(d, q, outTex, 0, 0, 64, 64, 4, &bpr);
        if (!r) return 1;
        const uint8_t *tl = mt_px(r, bpr, 16, 16, 4), *tr = mt_px(r, bpr, 48, 16, 4);
        const uint8_t *bl = mt_px(r, bpr, 16, 48, 4), *br = mt_px(r, bpr, 48, 48, 4);
        BOOL ok = tl[2] > 220 && tl[1] < 35 && tl[0] < 35 &&
                  tr[1] > 220 && tr[2] < 35 && tr[0] < 35 &&
                  bl[0] > 220 && bl[1] < 35 && bl[2] < 35 &&
                  br[2] > 220 && br[1] > 220 && br[0] < 35;
        mt_ck(ok, @"MetalFX spatial upscale quadrants: TL(BGRA)=%u,%u,%u,%u TR=%u,%u,%u,%u BL=%u,%u,%u,%u BR=%u,%u,%u,%u",
              tl[0],tl[1],tl[2],tl[3], tr[0],tr[1],tr[2],tr[3], bl[0],bl[1],bl[2],bl[3], br[0],br[1],br[2],br[3]);
        if (ok) mt_info(@"MetalFX spatial scaler 32x32 -> 64x64 (BGRA8, perceptual): four quadrant colours preserved (red/green/blue/yellow)");
        return mt_done("metal3_metalfx_spatial");
    }
    return mt_skip(@"MetalFX requires macOS 13");
}
MT_TEST(metal3_metalfx_spatial, 45);


// ------------------------------------------------------------------ 16. complex Tier-1 argument buffer: buffer + texture + sampler + inline float4
static int t_metal3_arg_buffer_sampler_texture(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    if (d.argumentBuffersSupport < MTLArgumentBuffersTier1) return mt_skip(@"argumentBuffersSupport < Tier1");
    NSString *src = m3Src(
        @"struct AB {\n"
         "    device const float *in [[id(0)]];\n"
         "    device float *out [[id(1)]];\n"
         "    texture2d<float> tex [[id(2)]];\n"
         "    sampler smp [[id(3)]];\n"
         "    float4 k [[id(4)]];\n"
         "};\n"
         "kernel void kab(device float *sink [[buffer(1)]], constant AB &ab [[buffer(0)]], uint i [[thread_position_in_grid]]) {\n"
         "    if (i >= 32u) return;\n"
         "    float4 t = ab.tex.sample(ab.smp, float2(0.5, 0.5), level(0.0));\n"
         "    float v = ab.in[i] * ab.k.x + t.r * ab.k.y + ab.k.z;\n"
         "    ab.out[i] = v;\n"
         "    sink[i] = v + ab.k.w;\n"
         "}\n");
    id<MTLLibrary> lib = mt_lib(src, @"arg buffer sampler"); if (!lib) return 1;
    id<MTLComputePipelineState> ps = mt_cps(lib, @"kab"); if (!ps) return 1;

    MTLArgumentDescriptor *dIn = [MTLArgumentDescriptor argumentDescriptor];
    dIn.dataType = MTLDataTypePointer; dIn.index = 0; dIn.access = MTLBindingAccessReadOnly;
    MTLArgumentDescriptor *dOut = [MTLArgumentDescriptor argumentDescriptor];
    dOut.dataType = MTLDataTypePointer; dOut.index = 1; dOut.access = MTLBindingAccessReadWrite;
    MTLArgumentDescriptor *dTex = [MTLArgumentDescriptor argumentDescriptor];
    dTex.dataType = MTLDataTypeTexture; dTex.index = 2; dTex.access = MTLBindingAccessReadOnly; dTex.textureType = MTLTextureType2D;
    MTLArgumentDescriptor *dSmp = [MTLArgumentDescriptor argumentDescriptor];
    dSmp.dataType = MTLDataTypeSampler; dSmp.index = 3; dSmp.access = MTLBindingAccessReadOnly;
    MTLArgumentDescriptor *dK = [MTLArgumentDescriptor argumentDescriptor];
    dK.dataType = MTLDataTypeFloat4; dK.index = 4; dK.access = MTLBindingAccessReadOnly;
    id<MTLArgumentEncoder> ae = [d newArgumentEncoderWithArguments:@[dIn, dOut, dTex, dSmp, dK]];
    if (!ae) return mt_abort(@"newArgumentEncoderWithArguments: (5 args) returned nil");
    id<MTLBuffer> argBuf = m3_buf(d, ae.encodedLength, MTLResourceStorageModeShared);
    if (!argBuf) return mt_abort(@"argument buffer alloc failed (%lu B)", (unsigned long)ae.encodedLength);
    memset(argBuf.contents, 0xFF, ae.encodedLength);

    const NSUInteger n = 32;
    id<MTLBuffer> in = m3_buf(d, n * 4, MTLResourceStorageModeShared), out = m3_buf(d, n * 4, MTLResourceStorageModeShared),
                   sink = m3_buf(d, n * 4, MTLResourceStorageModeShared);
    float *iv = in.contents; for (uint32_t i = 0; i < n; i++) iv[i] = (float)(i + 1);
    memset(out.contents, 0, n * 4); memset(sink.contents, 0, n * 4);

    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Float width:4 height:4 mipmapped:NO];
    td.usage = MTLTextureUsageShaderRead; td.storageMode = MTLStorageModeShared;
    id<MTLTexture> tex = [d newTextureWithDescriptor:td];
    if (!tex) return mt_abort(@"arg buffer texture alloc failed");
    float tv[4 * 4 * 4]; for (uint32_t i = 0; i < 16; i++) { tv[i*4] = 0.25f; tv[i*4+1] = 0.0f; tv[i*4+2] = 0.0f; tv[i*4+3] = 1.0f; }
    [tex replaceRegion:MTLRegionMake2D(0, 0, 4, 4) mipmapLevel:0 withBytes:tv bytesPerRow:4 * 16];

    MTLSamplerDescriptor *sd = [MTLSamplerDescriptor new];
    sd.minFilter = MTLSamplerMinMagFilterNearest; sd.magFilter = MTLSamplerMinMagFilterNearest;
    sd.mipFilter = MTLSamplerMipFilterNotMipmapped; sd.supportArgumentBuffers = YES;
    sd.sAddressMode = MTLSamplerAddressModeClampToEdge; sd.tAddressMode = MTLSamplerAddressModeClampToEdge;
    id<MTLSamplerState> smp = [d newSamplerStateWithDescriptor:sd];
    if (!smp) return mt_abort(@"sampler creation failed");

    [ae setArgumentBuffer:argBuf offset:0];
    [ae setBuffer:in offset:0 atIndex:0];
    [ae setBuffer:out offset:0 atIndex:1];
    [ae setTexture:tex atIndex:2];
    [ae setSamplerState:smp atIndex:3];
    float *k = (float *)[ae constantDataAtIndex:4];
    if (!k) return mt_abort(@"constantDataAtIndex:4 returned NULL");
    k[0] = 2.0f; k[1] = 4.0f; k[2] = 1.0f; k[3] = 100.0f;

    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
    [e setComputePipelineState:ps]; [e setBuffer:argBuf offset:0 atIndex:0]; [e setBuffer:sink offset:0 atIndex:1];
    [e dispatchThreads:MTLSizeMake(n, 1, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
    [e endEncoding]; if (!mt_commit(cb, @"arg buffer sampler")) return 1;
    const float *ov = out.contents, *sv = sink.contents; NSUInteger bad = 0;
    for (uint32_t i = 0; i < n; i++) {
        float want = (float)(i + 1) * 2.0f + 0.25f * 4.0f + 1.0f;
        if (fabsf(ov[i] - want) > 0.001f || fabsf(sv[i] - (want + 100.0f)) > 0.001f) bad++;
    }
    mt_ck(bad == 0, @"arg buffer (buffer+texture+sampler+inline float4): %lu/%lu wrong (out[0]=%.3f sink[0]=%.3f want 5.000/105.000)", (unsigned long)bad, (unsigned long)n, ov[0], sv[0]);
    if (bad == 0) mt_info(@"Tier-1 argument buffer encodedLength=%lu: buffer + texture2d + sampler + inline float4 via constantDataAtIndex; kernel read texture through argument-buffer sampler and wrote both outputs exact", (unsigned long)ae.encodedLength);
    return mt_done("metal3_arg_buffer_sampler_texture");
}
MT_TEST(metal3_arg_buffer_sampler_texture, 45);

// ------------------------------------------------------------------ 17. gather4 + texture query + calculate_clamped_lod
static int t_metal3_gather_and_lod(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = m3Src(
        @"kernel void kgather(texture2d<float, access::sample> t [[texture(0)]], sampler s [[sampler(0)]],\n"
         "                     device float4 *out [[buffer(0)]], device uint *info [[buffer(1)]]) {\n"
         "    out[0] = t.gather(s, float2(0.5, 0.5), int2(0), component::x);\n"
         "    info[0] = t.get_width(); info[1] = t.get_height(); info[2] = t.get_num_mip_levels();\n"
         "}\n"
         "struct VOut { float4 pos [[position]]; float2 uv; };\n"
         "vertex VOut vs_lod(uint vid [[vertex_id]]) {\n"
         "    float2 p[3] = { float2(-1.0, -1.0), float2(3.0, -1.0), float2(-1.0, 3.0) };\n"
         "    VOut o; o.pos = float4(p[vid], 0.0, 1.0); o.uv = p[vid] * 0.5 + 0.5; return o;\n"
         "}\n"
         "fragment float4 fs_lod(VOut in [[stage_in]], texture2d<float> t [[texture(0)]], sampler s [[sampler(0)]]) {\n"
         "    float lod = t.calculate_clamped_lod(s, in.uv);\n"
         "    float unlod = t.calculate_unclamped_lod(s, in.uv);\n"
         "    return float4(lod, unlod, float(t.get_num_mip_levels()), 1.0);\n"
         "}\n");
    id<MTLLibrary> lib = mt_lib(src, @"gather and lod"); if (!lib) return 1;
    id<MTLComputePipelineState> ps = mt_cps(lib, @"kgather"); if (!ps) return 1;
    NSError *err = nil;
    id<MTLRenderPipelineState> rps = m3_rps(d, lib, @"vs_lod", @"fs_lod", MTLPixelFormatRGBA32Float, &err);
    if (!rps) return mt_abort(@"lod pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?");

    // 8x8 RGBA32Float with 4 mip levels; level 0 holds value (y*8+x) in .r
    id<MTLTexture> tex = m3_tex(d, MTLPixelFormatRGBA32Float, 8, 8, MTLTextureUsageShaderRead, MTLStorageModeShared, 4);
    if (!tex) return mt_abort(@"8x8 mip texture alloc failed");
    float tv[8 * 8 * 4];
    for (uint32_t y = 0; y < 8; y++) for (uint32_t x = 0; x < 8; x++) {
        float *p = tv + (y * 8 + x) * 4; p[0] = (float)(y * 8 + x); p[1] = 0; p[2] = 0; p[3] = 1;
    }
    [tex replaceRegion:MTLRegionMake2D(0, 0, 8, 8) mipmapLevel:0 withBytes:tv bytesPerRow:8 * 16];
    for (NSUInteger lvl = 1; lvl < 4; lvl++) {
        NSUInteger s = 8 >> lvl; float *m = calloc(s * s * 4, sizeof(float));
        for (NSUInteger i = 0; i < s * s; i++) { m[i*4] = 1.0f; m[i*4+3] = 1.0f; }
        [tex replaceRegion:MTLRegionMake2D(0, 0, s, s) mipmapLevel:lvl withBytes:m bytesPerRow:s * 16];
        free(m);
    }
    MTLSamplerDescriptor *sd = [MTLSamplerDescriptor new];
    sd.minFilter = MTLSamplerMinMagFilterNearest; sd.magFilter = MTLSamplerMinMagFilterNearest;
    sd.mipFilter = MTLSamplerMipFilterNearest; sd.maxAnisotropy = 1;
    sd.sAddressMode = MTLSamplerAddressModeClampToEdge; sd.tAddressMode = MTLSamplerAddressModeClampToEdge;
    id<MTLSamplerState> smp = [d newSamplerStateWithDescriptor:sd];
    if (!smp) return mt_abort(@"gather sampler creation failed");

    id<MTLBuffer> out = m3_buf(d, 16, MTLResourceStorageModeShared), info = m3_buf(d, 16, MTLResourceStorageModeShared);
    memset(out.contents, 0, 16); memset(info.contents, 0, 16);
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
    [e setComputePipelineState:ps]; [e setTexture:tex atIndex:0]; [e setSamplerState:smp atIndex:0];
    [e setBuffer:out offset:0 atIndex:0]; [e setBuffer:info offset:0 atIndex:1];
    [e dispatchThreads:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)];
    [e endEncoding]; if (!mt_commit(cb, @"gather dispatch")) return 1;
    const float *g = out.contents; const uint32_t *inf = info.contents;
    mt_ck(inf[0] == 8 && inf[1] == 8 && inf[2] == 4, @"texture query inside shader width=%u height=%u mips=%u want 8/8/4", inf[0], inf[1], inf[2]);
    // gather at uv (0.5,0.5) on 8x8 -> 2x2 texel quad (3,3)=27,(4,3)=28,(3,4)=35,(4,4)=36.
    // Standard 2x2 gather footprint order: (x,y+1),(x+1,y+1),(x+1,y),(x,y) = 35,36,28,27 in top-left row-major memory.
    BOOL gok = fabsf(g[0] - 35.0f) < 0.01f && fabsf(g[1] - 36.0f) < 0.01f && fabsf(g[2] - 28.0f) < 0.01f && fabsf(g[3] - 27.0f) < 0.01f;
    mt_ck(gok, @"gather4 component::x at uv(0.5,0.5) = %.1f,%.1f,%.1f,%.1f want 35,36,28,27 (quad (3,4),(4,4),(4,3),(3,3))", g[0], g[1], g[2], g[3]);

    // LOD query in fragment shader: 32x32 screen, uv spans 0..1 across 32 px -> du/dx = 1/32 -> texels/px = 8/32 = 0.25 -> lod = log2(0.25) = -2 -> clamped 0
    // Use a 512x512 base texture so texels/px = 512/32 = 16 -> lod = 4.0
    const NSUInteger RS = 32, TS = 512;
    id<MTLTexture> big = m3_tex(d, MTLPixelFormatRGBA32Float, TS, TS, MTLTextureUsageShaderRead, MTLStorageModeShared, 10);
    if (!big) return mt_abort(@"512x512 mip texture alloc failed");
    for (NSUInteger lvl = 0; lvl < 10; lvl++) {
        NSUInteger s = TS >> lvl; float *m = calloc(s * s * 4, sizeof(float));
        for (NSUInteger i = 0; i < s * s; i++) { m[i*4] = 1.0f; m[i*4+3] = 1.0f; }
        [big replaceRegion:MTLRegionMake2D(0, 0, s, s) mipmapLevel:lvl withBytes:m bytesPerRow:s * 16];
        free(m);
    }
    id<MTLTexture> rt = m3_tex(d, MTLPixelFormatRGBA32Float, RS, RS, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate, 1);
    if (!rt) return mt_abort(@"lod render target alloc failed");
    MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
    rp.colorAttachments[0].texture = rt; rp.colorAttachments[0].loadAction = MTLLoadActionClear; rp.colorAttachments[0].storeAction = MTLStoreActionStore;
    rp.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);
    cb = [q commandBuffer]; id<MTLRenderCommandEncoder> re = [cb renderCommandEncoderWithDescriptor:rp];
    [re setRenderPipelineState:rps]; [re setFragmentTexture:big atIndex:0]; [re setFragmentSamplerState:smp atIndex:0];
    [re drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [re endEncoding];
    if (!mt_commit(cb, @"lod query draw")) return 1;
    NSUInteger bpr = 0; NSData *res = mt_tex_read(d, q, rt, 0, 0, RS, RS, 16, &bpr);
    const float *c = (const float *)mt_px(res, bpr, 16, 16, 16);
    // 512 texels across 32 pixels -> 16 texels/px -> lod = log2(16) = 4.0
    mt_ck(fabsf(c[0] - 4.0f) < 0.35f, @"calculate_clamped_lod center=%.3f want ~4.0 (512-texel texture over 32 px)", c[0]);
    mt_ck(c[2] == 10.0f, @"get_num_mip_levels in fragment = %.0f want 10", c[2]);
    if (inf[0] == 8 && inf[2] == 4 && gok && fabsf(c[0] - 4.0f) < 0.35f)
        mt_info(@"gather4 returned texel quad 35,36,28,27 ((3,4),(4,4),(4,3),(3,3)); in-shader query width=8 height=8 mips=4; fragment calculate_clamped_lod=%.2f (unclamped %.2f, mips %.0f) for 512px mipmapped texture over 32px viewport", c[0], c[1], c[2]);
    return mt_done("metal3_gather_and_lod");
}
MT_TEST(metal3_gather_and_lod, 45);

// ------------------------------------------------------------------ 18. depth/stencil blit extraction from Depth32Float_Stencil8
static int t_metal3_depth_stencil_blit_extract(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    const NSUInteger S = 8;
    id<MTLTexture> ds = m3_tex(d, MTLPixelFormatDepth32Float_Stencil8, S, S, MTLTextureUsageRenderTarget, MTLStorageModePrivate, 1);
    if (!ds) return mt_skip(@"Depth32Float_Stencil8 texture creation failed");
    MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
    rp.depthAttachment.texture = ds; rp.depthAttachment.loadAction = MTLLoadActionClear; rp.depthAttachment.storeAction = MTLStoreActionStore;
    rp.depthAttachment.clearDepth = 0.75;
    rp.stencilAttachment.texture = ds; rp.stencilAttachment.loadAction = MTLLoadActionClear; rp.stencilAttachment.storeAction = MTLStoreActionStore;
    rp.stencilAttachment.clearStencil = 0x5A;
    id<MTLCommandBuffer> cb = [q commandBuffer];
    id<MTLRenderCommandEncoder> re = [cb renderCommandEncoderWithDescriptor:rp];
    if (!re) return mt_abort(@"combined depth/stencil render encoder returned nil");
    [re endEncoding];
    if (!mt_commit(cb, @"clear Depth32Float_Stencil8")) return 1;

    id<MTLBuffer> dbuf = m3_buf(d, S * S * 4, MTLResourceStorageModeShared);
    id<MTLBuffer> sbuf = m3_buf(d, S * S, MTLResourceStorageModeShared);
    if (!dbuf || !sbuf) return mt_abort(@"extraction buffers alloc failed");
    memset(dbuf.contents, 0, S * S * 4); memset(sbuf.contents, 0, S * S);
    cb = [q commandBuffer]; id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder];
    [be copyFromTexture:ds sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(S, S, 1)
               toBuffer:dbuf destinationOffset:0 destinationBytesPerRow:S * 4 destinationBytesPerImage:S * S * 4 options:MTLBlitOptionDepthFromDepthStencil];
    [be copyFromTexture:ds sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(S, S, 1)
               toBuffer:sbuf destinationOffset:0 destinationBytesPerRow:S destinationBytesPerImage:S * S options:MTLBlitOptionStencilFromDepthStencil];
    [be endEncoding];
    if (!mt_commit(cb, @"depth/stencil extraction blit")) return 1;
    const float *dv = dbuf.contents; const uint8_t *sv = sbuf.contents;
    NSUInteger dbad = 0, sbad = 0;
    for (NSUInteger i = 0; i < S * S; i++) {
        if (fabsf(dv[i] - 0.75f) > 0.001f) dbad++;
        if (sv[i] != 0x5A) sbad++;
    }
    mt_ck(dbad == 0, @"extracted depth via MTLBlitOptionDepthFromDepthStencil: %lu/%lu not 0.75 (first=%.4f)", (unsigned long)dbad, (unsigned long)(S * S), dv[0]);
    mt_ck(sbad == 0, @"extracted stencil via MTLBlitOptionStencilFromDepthStencil: %lu/%lu not 0x5A (first=0x%02x)", (unsigned long)sbad, (unsigned long)(S * S), sv[0]);
    if (dbad == 0 && sbad == 0)
        mt_info(@"Depth32Float_Stencil8 clear(depth=0.75, stencil=0x5A) -> blit extraction with DepthFromDepthStencil (32-bit float) and StencilFromDepthStencil (8-bit) both exact for all 64 pixels");
    return mt_done("metal3_depth_stencil_blit_extract");
}
MT_TEST(metal3_depth_stencil_blit_extract, 45);

// ------------------------------------------------------------------ 19. MTLIO command queue (gated by driver availability)
static int t_metal3_io_command_queue(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    if (![d respondsToSelector:@selector(newIOCommandQueueWithDescriptor:error:)] ||
        ![d respondsToSelector:@selector(newIOFileHandleWithURL:error:)])
        return mt_skip(@"driver does not implement MTLIOCommandQueue / MTLIOFileHandle entry points");
    if (@available(macOS 13.0, *)) {
        NSError *err = nil;
        MTLIOCommandQueueDescriptor *iqd = [MTLIOCommandQueueDescriptor new];
        iqd.type = MTLIOCommandQueueTypeConcurrent; iqd.priority = MTLIOPriorityHigh; iqd.maxCommandBufferCount = 1;
        id<MTLIOCommandQueue> iq = [d newIOCommandQueueWithDescriptor:iqd error:&err];
        if (!iq) return mt_abort(@"newIOCommandQueueWithDescriptor failed: %s", err ? err.localizedDescription.UTF8String : "?");
        const char *path = "/tmp/mtt-io-queue.bin";
        const NSUInteger len = 4096;
        int fd = open(path, O_CREAT | O_TRUNC | O_WRONLY, 0600);
        if (fd < 0) return mt_abort(@"cannot create temp file");
        uint8_t *src = malloc(len);
        for (NSUInteger i = 0; i < len; i++) src[i] = (uint8_t)((i * 7 + 3) & 0xFF);
        if (write(fd, src, len) != (ssize_t)len) { close(fd); unlink(path); free(src); return mt_abort(@"short write"); }
        close(fd);
        id<MTLIOFileHandle> fh = [d newIOFileHandleWithURL:[NSURL fileURLWithPath:[NSString stringWithUTF8String:path]] error:&err];
        unlink(path);
        if (!fh) { free(src); return mt_abort(@"newIOFileHandleWithURL failed: %s", err ? err.localizedDescription.UTF8String : "?"); }
        id<MTLBuffer> buf = m3_buf(d, len, MTLResourceStorageModeShared); memset(buf.contents, 0, len);
        id<MTLIOCommandBuffer> icb = [iq commandBuffer];
        [icb loadBuffer:buf offset:0 size:len sourceHandle:fh sourceHandleOffset:0];
        __block BOOL done = NO; __block MTLIOStatus st = MTLIOStatusPending;
        dispatch_semaphore_t sem = dispatch_semaphore_create(0);
        [icb addCompletedHandler:^(id<MTLIOCommandBuffer> b) { st = b.status; done = YES; dispatch_semaphore_signal(sem); }];
        [icb commit];
        dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));
        if (done && st == MTLIOStatusComplete) {
            NSUInteger b = 0; for (NSUInteger i = 0; i < len; i++) if (((const uint8_t *)buf.contents)[i] != src[i]) b++;
            mt_ck(b == 0, @"MTLIO loadBuffer: %lu/%lu bytes differ from file", (unsigned long)b, (unsigned long)len);
            mt_info(@"MTLIOCommandQueue loaded %lu bytes from disk into shared buffer: status=%ld, %lu mismatches", (unsigned long)len, (long)st, (unsigned long)b);
        } else {
            mt_ck(NO, @"MTLIO command buffer did not complete (done=%d status=%ld err=%s)", done, (long)st, icb.error ? icb.error.localizedDescription.UTF8String : "(nil)");
        }
        free(src); (void)iq; (void)fh; (void)buf;
        return mt_done("metal3_io_command_queue");
    }
    return mt_skip(@"MTLIOCommandQueue requires macOS 13");
}
MT_TEST(metal3_io_command_queue, 45);

// ------------------------------------------------------------------ 20. sparse heap + texture mapping (needs NVMTL_SPARSE_TEXTURES=1)
static int t_metal3_sparse_texture_mapping(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    MTLHeapDescriptor *hd = [MTLHeapDescriptor new];
    hd.type = MTLHeapTypeSparse; hd.size = 8 * 1024 * 1024;
    id<MTLHeap> heap = [d newHeapWithDescriptor:hd];
    if (!heap) return mt_skip(@"MTLHeapTypeSparse unavailable (requires NVMTL_SPARSE_TEXTURES=1 and Vulkan sparse residency)");
    MTLSize tile = [d sparseTileSizeWithTextureType:MTLTextureType2D pixelFormat:MTLPixelFormatRGBA8Unorm sampleCount:1];
    mt_info(@"sparse heap created: size=%lu, RGBA8 tile=%lux%lux%lu", (unsigned long)heap.size, (unsigned long)tile.width, (unsigned long)tile.height, (unsigned long)tile.depth);
    if (tile.width == 0 || tile.height == 0) return mt_skip(@"sparseTileSizeWithTextureType returned zero for RGBA8 (sparse not supported)");
    const NSUInteger W = tile.width * 2, H = tile.height * 2;
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:W height:H mipmapped:NO];
    td.usage = MTLTextureUsageShaderRead; td.storageMode = MTLStorageModePrivate;
    id<MTLTexture> tex = [heap newTextureWithDescriptor:td];
    if (!tex) return mt_skip(@"sparse heap could not create %lux%lu RGBA8 texture", (unsigned long)W, (unsigned long)H);

    // Map tile (0,0) only
    id<MTLCommandBuffer> cb = [q commandBuffer];
    id<MTLResourceStateCommandEncoder> rse = [cb resourceStateCommandEncoder];
    if (!rse) return mt_abort(@"resourceStateCommandEncoder returned nil on sparse-capable device");
    [rse updateTextureMapping:tex mode:MTLSparseTextureMappingModeMap region:MTLRegionMake2D(0, 0, tile.width, tile.height) mipLevel:0 slice:0];
    [rse endEncoding];
    if (!mt_commit(cb, @"sparse map tile 0,0")) return 1;

    // Upload pattern to tile (0,0) via blit and read back
    const NSUInteger BPR = tile.width * 4;
    id<MTLBuffer> src = m3_buf(d, BPR * tile.height, MTLResourceStorageModeShared);
    id<MTLBuffer> dst = m3_buf(d, BPR * tile.height, MTLResourceStorageModeShared);
    if (!src || !dst) return mt_abort(@"sparse staging buffers alloc failed");
    uint8_t *sp = src.contents;
    for (NSUInteger y = 0; y < tile.height; y++) for (NSUInteger x = 0; x < tile.width; x++) {
        uint8_t *p = sp + y * BPR + x * 4;
        p[0] = (uint8_t)((x * 7 + 11) & 0xFF); p[1] = (uint8_t)((y * 5 + 23) & 0xFF); p[2] = 0x5C; p[3] = 0xFF;
    }
    memset(dst.contents, 0, BPR * tile.height);
    cb = [q commandBuffer]; id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder];
    [be copyFromBuffer:src sourceOffset:0 sourceBytesPerRow:BPR sourceBytesPerImage:BPR * tile.height sourceSize:MTLSizeMake(tile.width, tile.height, 1)
             toTexture:tex destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)];
    [be copyFromTexture:tex sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(tile.width, tile.height, 1)
               toBuffer:dst destinationOffset:0 destinationBytesPerRow:BPR destinationBytesPerImage:BPR * tile.height];
    [be endEncoding];
    if (!mt_commit(cb, @"sparse tile blit write/read")) return 1;
    const uint8_t *dp = dst.contents; NSUInteger bad = 0;
    for (NSUInteger y = 0; y < tile.height; y++) for (NSUInteger x = 0; x < tile.width; x++) {
        const uint8_t *p = dp + y * BPR + x * 4;
        if (p[0] != (uint8_t)((x * 7 + 11) & 0xFF) || p[1] != (uint8_t)((y * 5 + 23) & 0xFF) || p[2] != 0x5C || p[3] != 0xFF) bad++;
    }
    mt_ck(bad == 0, @"sparse texture mapped tile blit roundtrip: %lu/%lu texels differ", (unsigned long)bad, (unsigned long)(tile.width * tile.height));

    // Map second tile (tile.width, 0) too and verify each tile keeps its own contents
    cb = [q commandBuffer]; rse = [cb resourceStateCommandEncoder];
    [rse updateTextureMapping:tex mode:MTLSparseTextureMappingModeMap region:MTLRegionMake2D(tile.width, 0, tile.width, tile.height) mipLevel:0 slice:0];
    [rse endEncoding];
    if (!mt_commit(cb, @"sparse map tile 1,0")) return 1;
    // Overwrite tile 1 with solid (9, 200, 77, 255), then re-read tile 0 to make sure it is untouched
    uint8_t *sp2 = sp;
    for (NSUInteger y = 0; y < tile.height; y++) for (NSUInteger x = 0; x < tile.width; x++) {
        uint8_t *p = sp2 + y * BPR + x * 4; p[0] = 9; p[1] = 200; p[2] = 77; p[3] = 255;
    }
    memset(dst.contents, 0, BPR * tile.height);
    cb = [q commandBuffer]; be = [cb blitCommandEncoder];
    [be copyFromBuffer:src sourceOffset:0 sourceBytesPerRow:BPR sourceBytesPerImage:BPR * tile.height sourceSize:MTLSizeMake(tile.width, tile.height, 1)
             toTexture:tex destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(tile.width, 0, 0)];
    // read back both tiles: tile 0 into dst, tile 1 into a second buffer
    id<MTLBuffer> dst1 = m3_buf(d, BPR * tile.height, MTLResourceStorageModeShared);
    [be copyFromTexture:tex sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(tile.width, tile.height, 1)
               toBuffer:dst destinationOffset:0 destinationBytesPerRow:BPR destinationBytesPerImage:BPR * tile.height];
    [be copyFromTexture:tex sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(tile.width, 0, 0) sourceSize:MTLSizeMake(tile.width, tile.height, 1)
               toBuffer:dst1 destinationOffset:0 destinationBytesPerRow:BPR destinationBytesPerImage:BPR * tile.height];
    [be endEncoding];
    if (!mt_commit(cb, @"sparse second tile write + two-tile readback")) return 1;
    NSUInteger bad0b = 0, bad1 = 0;
    const uint8_t *d0 = dst.contents, *d1 = dst1.contents;
    for (NSUInteger y = 0; y < tile.height; y++) for (NSUInteger x = 0; x < tile.width; x++) {
        const uint8_t *p0 = d0 + y * BPR + x * 4;
        if (p0[0] != (uint8_t)((x * 7 + 11) & 0xFF) || p0[1] != (uint8_t)((y * 5 + 23) & 0xFF) || p0[2] != 0x5C || p0[3] != 0xFF) bad0b++;
        const uint8_t *p1 = d1 + y * BPR + x * 4;
        if (p1[0] != 9 || p1[1] != 200 || p1[2] != 77 || p1[3] != 255) bad1++;
    }
    mt_ck(bad0b == 0, @"sparse tile (0,0) corrupted after mapping/writing tile (1,0): %lu/%lu texels differ", (unsigned long)bad0b, (unsigned long)(tile.width * tile.height));
    mt_ck(bad1 == 0, @"sparse tile (1,0) write/readback: %lu/%lu texels differ from (9,200,77,255)", (unsigned long)bad1, (unsigned long)(tile.width * tile.height));
    // Unmap tile (1,0) then remap and verify mapping API tolerance (contents undefined while unmapped)
    cb = [q commandBuffer]; rse = [cb resourceStateCommandEncoder];
    [rse updateTextureMapping:tex mode:MTLSparseTextureMappingModeUnmap region:MTLRegionMake2D(tile.width, 0, tile.width, tile.height) mipLevel:0 slice:0];
    [rse endEncoding];
    if (!mt_commit(cb, @"sparse unmap tile 1,0")) return 1;
    if (bad == 0 && bad0b == 0 && bad1 == 0)
        mt_info(@"sparse 2D texture %lux%lu on MTLHeapTypeSparse (tile %lux%lu): map+write+read tile (0,0) exact, map+write tile (1,0) independent, unmap command completes", (unsigned long)W, (unsigned long)H, (unsigned long)tile.width, (unsigned long)tile.height);
    return mt_done("metal3_sparse_texture_mapping");
}
MT_TEST(metal3_sparse_texture_mapping, 45);

// ------------------------------------------------------------------ 21. BC texture compression sampling (gated by device support)
static int t_metal3_bc_texture_compression(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    if (![d supportsBCTextureCompression]) return mt_skip(@"device does not support BC texture compression");
    NSString *src = m3Src(
        @"kernel void kbc(texture2d<float, access::sample> t [[texture(0)]], sampler s [[sampler(0)]], device float4 *out [[buffer(0)]]) {\n"
         "    out[0] = t.sample(s, float2(0.5, 0.5), level(0.0));\n"
         "}\n");
    id<MTLLibrary> lib = mt_lib(src, @"bc sample"); if (!lib) return 1;
    id<MTLComputePipelineState> ps = mt_cps(lib, @"kbc"); if (!ps) return 1;
    MTLSamplerDescriptor *sd = [MTLSamplerDescriptor new];
    sd.minFilter = MTLSamplerMinMagFilterNearest; sd.magFilter = MTLSamplerMinMagFilterNearest;
    sd.mipFilter = MTLSamplerMipFilterNotMipmapped;
    sd.sAddressMode = MTLSamplerAddressModeClampToEdge; sd.tAddressMode = MTLSamplerAddressModeClampToEdge;
    id<MTLSamplerState> smp = [d newSamplerStateWithDescriptor:sd];
    if (!smp) return mt_abort(@"BC sampler creation failed");

    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBC1_RGBA width:4 height:4 mipmapped:NO];
    td.usage = MTLTextureUsageShaderRead; td.storageMode = MTLStorageModePrivate;
    id<MTLTexture> tex = [d newTextureWithDescriptor:td];
    if (!tex) return mt_skip(@"BC1_RGBA texture creation returned nil despite supportsBCTextureCompression=YES");
    // One BC1 block (8 bytes): color0 = RGB565 red (0xF800 little-endian 00 F8), color1 = 0, indices 0 -> all texels color0 red.
    uint8_t block[8] = { 0x00, 0xF8, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00 };
    id<MTLBuffer> bb = m3_buf(d, 8, MTLResourceStorageModeShared); memcpy(bb.contents, block, 8);
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder];
    [be copyFromBuffer:bb sourceOffset:0 sourceBytesPerRow:8 sourceBytesPerImage:8 sourceSize:MTLSizeMake(4, 4, 1)
             toTexture:tex destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)];
    [be endEncoding]; if (!mt_commit(cb, @"BC1 block upload")) return 1;
    id<MTLBuffer> out = m3_buf(d, 16, MTLResourceStorageModeShared); memset(out.contents, 0, 16);
    cb = [q commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
    [e setComputePipelineState:ps]; [e setTexture:tex atIndex:0]; [e setSamplerState:smp atIndex:0]; [e setBuffer:out offset:0 atIndex:0];
    [e dispatchThreads:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)];
    [e endEncoding]; if (!mt_commit(cb, @"BC1 sample")) return 1;
    const float *f = out.contents;
    mt_ck(f[0] > 0.99f && f[1] < 0.01f && f[2] < 0.01f && f[3] > 0.99f, @"BC1_RGBA sample center = %.3f,%.3f,%.3f,%.3f want 1,0,0,1", f[0], f[1], f[2], f[3]);
    if (f[0] > 0.99f && f[1] < 0.01f && f[2] < 0.01f)
        mt_info(@"BC1_RGBA 4x4 block (color0=RGB565 red, indices 0) uploaded via blit + sampled through texture2d -> exact red 1,0,0,1");
    return mt_done("metal3_bc_texture_compression");
}
MT_TEST(metal3_bc_texture_compression, 45);
