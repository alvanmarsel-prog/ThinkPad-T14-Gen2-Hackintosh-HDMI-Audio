// tests_render2.m — phase-6 render pipeline tests, part 2: indirect draws, render ICB, visibility
// result buffer, parallel render encoders, argument buffers, render dynamic libraries, function
// pointers/visible function tables, array/3D/cube textures, combined depth-stencil, MSAA+depth,
// blend operations/masks, load actions, point size, triangle fill mode, depth bias, tessellation.
#import "mt.h"
#import <string.h>
#import <math.h>

static NSString *r2Hdr(void) { return @"#include <metal_stdlib>\nusing namespace metal;\n"; }
static NSString *r2Src(NSString *body) { return [r2Hdr() stringByAppendingString:body]; }

static const char *kR2FullVS =
    "struct VOut { float4 pos [[position]]; float2 uv; };\n"
    "vertex VOut vs_full(uint vid [[vertex_id]]) {\n"
    "    float2 p[3] = { float2(-1.0, -1.0), float2(3.0, -1.0), float2(-1.0, 3.0) };\n"
    "    VOut o; o.pos = float4(p[vid], 0.0, 1.0); o.uv = p[vid] * 0.5 + 0.5; return o;\n"
    "}\n";

static id<MTLTexture> r2_tex2d(id<MTLDevice> d, MTLPixelFormat pf, NSUInteger w, NSUInteger h,
                               MTLTextureUsage usage, MTLStorageMode sm) {
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:pf width:w height:h mipmapped:NO];
    td.usage = usage; td.storageMode = sm;
    return [d newTextureWithDescriptor:td];
}

static id<MTLRenderPipelineState> r2_rps_simple(id<MTLDevice> d, id<MTLLibrary> lib, NSString *vs, NSString *fs,
                                                MTLPixelFormat pf, NSError **err) {
    MTLRenderPipelineDescriptor *rpd = [MTLRenderPipelineDescriptor new];
    rpd.vertexFunction = [lib newFunctionWithName:vs];
    rpd.fragmentFunction = [lib newFunctionWithName:fs];
    rpd.colorAttachments[0].pixelFormat = pf;
    return [d newRenderPipelineStateWithDescriptor:rpd error:err];
}

// ------------------------------------------------------------------ 1. indirect draws (non-indexed + indexed)
static int t_render_indirect_draws(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = r2Src([NSString stringWithFormat:@"%s%s",
        kR2FullVS,
        "fragment float4 fs(VOut in [[stage_in]], constant float4 &c [[buffer(0)]]) { return c; }\n"]);
    id<MTLLibrary> lib = mt_lib(src, @"indirect_draws"); if (!lib) return 1;
    NSError *err = nil;
    id<MTLRenderPipelineState> ps = r2_rps_simple(d, lib, @"vs_full", @"fs", MTLPixelFormatRGBA8Unorm, &err);
    if (!ps) return mt_abort(@"indirect pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?");

    // --- A: non-indexed indirect draw twice with different fragment colours and scissor bands
    {
        const NSUInteger S = 32;
        id<MTLTexture> tex = r2_tex2d(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
        MTLDrawPrimitivesIndirectArguments args[2];
        memset(args, 0, sizeof(args));
        args[0].vertexCount = 3; args[0].instanceCount = 1; args[0].vertexStart = 0; args[0].baseInstance = 0;
        args[1] = args[0];
        id<MTLBuffer> ibuf = [d newBufferWithBytes:args length:sizeof(args) options:MTLResourceStorageModeShared];
        float red[4] = {1, 0, 0, 1}, green[4] = {0, 1, 0, 1};
        MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
        p.colorAttachments[0].texture = tex; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
        p.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 1, 1);
        id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
        [e setRenderPipelineState:ps];
        [e setScissorRect:(MTLScissorRect){0, 0, S, S / 2}]; [e setFragmentBytes:red length:sizeof(red) atIndex:0];
        [e drawPrimitives:MTLPrimitiveTypeTriangle indirectBuffer:ibuf indirectBufferOffset:0];
        [e setScissorRect:(MTLScissorRect){0, S / 2, S, S / 2}]; [e setFragmentBytes:green length:sizeof(green) atIndex:0];
        [e drawPrimitives:MTLPrimitiveTypeTriangle indirectBuffer:ibuf indirectBufferOffset:sizeof(MTLDrawPrimitivesIndirectArguments)];
        [e endEncoding];
        if (!mt_commit(cb, @"indirect non-indexed draws")) return 1;
        NSUInteger bpr = 0; NSData *r = mt_tex_read(d, q, tex, 0, 0, S, S, 4, &bpr);
        const uint8_t *top = mt_px(r, bpr, 16, 8, 4), *bot = mt_px(r, bpr, 16, 24, 4);
        mt_ck(top[0] >= 253 && top[1] <= 2 && top[2] <= 2, @"indirect draw #0 top band = %u,%u,%u,%u want red", top[0], top[1], top[2], top[3]);
        mt_ck(bot[1] >= 253 && bot[0] <= 2 && bot[2] <= 2, @"indirect draw #1 bottom band = %u,%u,%u,%u want green", bot[0], bot[1], bot[2], bot[3]);
        mt_info(@"indirect non-indexed: top red=%u,%u,%u bottom green=%u,%u,%u", top[0], top[1], top[2], bot[0], bot[1], bot[2]);
    }

    // --- B: indexed indirect (UInt16 and UInt32) with indexStart=2 and baseVertex=2
    for (int use32 = 0; use32 < 2; use32++) {
        NSString *isrc = r2Src(
            @"struct VOut { float4 pos [[position]]; float4 col; };\n"
            "vertex VOut vs(uint vid [[vertex_id]], constant float2 *pts [[buffer(0)]], constant float4 &c [[buffer(1)]]) {\n"
            "    VOut o; o.pos = float4(pts[vid], 0.0, 1.0); o.col = c; return o;\n"
            "}\n"
            "fragment float4 fs(VOut in [[stage_in]]) { return in.col; }\n");
        id<MTLLibrary> ilib = mt_lib(isrc, @"indirect_indexed"); if (!ilib) return 1;
        id<MTLRenderPipelineState> ips = r2_rps_simple(d, ilib, @"vs", @"fs", MTLPixelFormatRGBA8Unorm, &err);
        if (!ips) return mt_abort(@"indexed indirect pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?");
        float pts[6][2] = { {0,0}, {0,0}, {-1,-1}, {1,-1}, {1,1}, {-1,1} };   // pts[0..1] are dummy; quad at 2..5
        id<MTLBuffer> ptsb = [d newBufferWithBytes:pts length:sizeof(pts) options:MTLResourceStorageModeShared];
        uint16_t idx16[8] = { 77, 77, 0, 1, 2, 2, 3, 0 };
        uint32_t idx32[8] = { 77, 77, 0, 1, 2, 2, 3, 0 };
        id<MTLBuffer> ib = [d newBufferWithBytes:(use32 ? (void *)idx32 : (void *)idx16)
                                          length:(use32 ? sizeof(idx32) : sizeof(idx16)) options:MTLResourceStorageModeShared];
        MTLDrawIndexedPrimitivesIndirectArguments ia = { 6, 1, 2, 2, 0 };
        id<MTLBuffer> ab = [d newBufferWithBytes:&ia length:sizeof(ia) options:MTLResourceStorageModeShared];
        const NSUInteger S = 24;
        id<MTLTexture> tex = r2_tex2d(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
        MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
        p.colorAttachments[0].texture = tex; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
        p.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 1, 1);
        float red[4] = {1, 0, 0, 1};
        id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
        [e setRenderPipelineState:ips]; [e setVertexBuffer:ptsb offset:0 atIndex:0]; [e setVertexBytes:red length:sizeof(red) atIndex:1];
        [e drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexType:(use32 ? MTLIndexTypeUInt32 : MTLIndexTypeUInt16)
                     indexBuffer:ib indexBufferOffset:0 indirectBuffer:ab indirectBufferOffset:0];
        [e endEncoding];
        if (!mt_commit(cb, @"indirect indexed draw")) return 1;
        NSUInteger bpr = 0; NSData *r = mt_tex_read(d, q, tex, 0, 0, S, S, 4, &bpr);
        NSUInteger redPx = 0;
        for (NSUInteger y = 0; y < S; y++) for (NSUInteger x = 0; x < S; x++) {
            const uint8_t *px = mt_px(r, bpr, x, y, 4);
            if (px[0] > 250 && px[1] < 5 && px[2] < 5) redPx++;
        }
        const uint8_t *c = mt_px(r, bpr, 12, 12, 4);
        mt_ck(redPx == S * S, @"indexed indirect (%s): %lu of %lu pixels red (center=%u,%u,%u,%u)", use32 ? "UInt32" : "UInt16",
              (unsigned long)redPx, (unsigned long)(S * S), c[0], c[1], c[2], c[3]);
        mt_info(@"indexed indirect %s (indexStart=2 baseVertex=2): red pixels=%lu/%lu", use32 ? "UInt32" : "UInt16",
                (unsigned long)redPx, (unsigned long)(S * S));
    }
    return mt_done("render_indirect_draws");
}
MT_TEST(render_indirect_draws, 60);

// ------------------------------------------------------------------ 2. render indirect command buffer (ICB)
static int t_render_icb(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    if (!d.supportsRenderDynamicLibraries) { /* unrelated; ICB is macOS 10.14+ */ }
    // Pipeline A: full-screen triangle. Pipeline B: right-half quad (triangle strip). Both take a colour in fragment buffer(0).
    NSString *src = r2Src([NSString stringWithFormat:@"%s%s",
        kR2FullVS,
        "struct VHalf { float4 pos [[position]]; };\n"
        "vertex VHalf vs_right(uint vid [[vertex_id]]) {\n"
        "    float2 q[4] = { float2(0.0,-1.0), float2(1.0,-1.0), float2(0.0,1.0), float2(1.0,1.0) };\n"
        "    VHalf o; o.pos = float4(q[vid], 0.0, 1.0); return o;\n"
        "}\n"
        "fragment float4 fs(VOut in [[stage_in]], constant float4 &c [[buffer(0)]]) { return c; }\n"
        "fragment float4 fs_half(VHalf in [[stage_in]], constant float4 &c [[buffer(0)]]) { return c; }\n"]);
    id<MTLLibrary> lib = mt_lib(src, @"icb"); if (!lib) return 1;
    NSError *err = nil;
    MTLRenderPipelineDescriptor *pa = [MTLRenderPipelineDescriptor new];
    pa.vertexFunction = [lib newFunctionWithName:@"vs_full"]; pa.fragmentFunction = [lib newFunctionWithName:@"fs"];
    pa.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm; pa.supportIndirectCommandBuffers = YES;
    id<MTLRenderPipelineState> psA = [d newRenderPipelineStateWithDescriptor:pa error:&err];
    if (!psA) return mt_abort(@"ICB pipeline A failed: %s", err ? err.localizedDescription.UTF8String : "?");
    MTLRenderPipelineDescriptor *pb = [MTLRenderPipelineDescriptor new];
    pb.vertexFunction = [lib newFunctionWithName:@"vs_right"]; pb.fragmentFunction = [lib newFunctionWithName:@"fs_half"];
    pb.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm; pb.supportIndirectCommandBuffers = YES;
    id<MTLRenderPipelineState> psB = [d newRenderPipelineStateWithDescriptor:pb error:&err];
    if (!psB) return mt_abort(@"ICB pipeline B failed: %s", err ? err.localizedDescription.UTF8String : "?");

    MTLIndirectCommandBufferDescriptor *icbd = [MTLIndirectCommandBufferDescriptor new];
    icbd.commandTypes = MTLIndirectCommandTypeDraw;
    icbd.inheritPipelineState = NO; icbd.inheritBuffers = NO;
    icbd.maxVertexBufferBindCount = 1; icbd.maxFragmentBufferBindCount = 1;
    id<MTLIndirectCommandBuffer> icb = [d newIndirectCommandBufferWithDescriptor:icbd maxCommandCount:4 options:MTLResourceStorageModeShared];
    if (!icb) return mt_abort(@"newIndirectCommandBufferWithDescriptor returned nil");
    mt_ck(icb.size == 4, @"ICB size=%lu want 4", (unsigned long)icb.size);

    float red[4] = {1,0,0,1}, green[4] = {0,1,0,1}, blue[4] = {0,0,1,1};
    id<MTLBuffer> vb = [d newBufferWithLength:16 options:MTLResourceStorageModeShared];
    id<MTLBuffer> bRed = [d newBufferWithBytes:red length:sizeof(red) options:MTLResourceStorageModeShared];
    id<MTLBuffer> bGreen = [d newBufferWithBytes:green length:sizeof(green) options:MTLResourceStorageModeShared];
    id<MTLBuffer> bBlue = [d newBufferWithBytes:blue length:sizeof(blue) options:MTLResourceStorageModeShared];

    // slot 0: full-screen red triangle; slot 1: right-half green quad; slot 2: unused slot; slot 3: erased red (reset)
    id<MTLIndirectRenderCommand> c0 = [icb indirectRenderCommandAtIndex:0];
    [c0 setRenderPipelineState:psA]; [c0 setVertexBuffer:vb offset:0 atIndex:0]; [c0 setFragmentBuffer:bRed offset:0 atIndex:0];
    [c0 drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3 instanceCount:1 baseInstance:0];
    id<MTLIndirectRenderCommand> c1 = [icb indirectRenderCommandAtIndex:1];
    [c1 setRenderPipelineState:psB]; [c1 setVertexBuffer:vb offset:0 atIndex:0]; [c1 setFragmentBuffer:bGreen offset:0 atIndex:0];
    [c1 drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4 instanceCount:1 baseInstance:0];
    id<MTLIndirectRenderCommand> c3 = [icb indirectRenderCommandAtIndex:3];
    [c3 setRenderPipelineState:psA]; [c3 setVertexBuffer:vb offset:0 atIndex:0]; [c3 setFragmentBuffer:bRed offset:0 atIndex:0];
    [c3 drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3 instanceCount:1 baseInstance:0];

    const NSUInteger S = 32;
    id<MTLTexture> tex = r2_tex2d(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
    MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
    p.colorAttachments[0].texture = tex; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
    p.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 1, 1);
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
    [e setFragmentBytes:blue length:sizeof(blue) atIndex:0];
    [e executeCommandsInBuffer:icb withRange:NSMakeRange(0, 2)];
    [e endEncoding];
    if (!mt_commit(cb, @"ICB execute 0..1")) return 1;
    NSUInteger bpr = 0; NSData *r = mt_tex_read(d, q, tex, 0, 0, S, S, 4, &bpr);
    const uint8_t *l = mt_px(r, bpr, 8, 16, 4), *rt = mt_px(r, bpr, 24, 16, 4);
    mt_ck(l[0] >= 253 && l[1] <= 2 && l[2] <= 2, @"ICB: left=%u,%u,%u,%u want red (slot 0 full-screen)", l[0], l[1], l[2], l[3]);
    mt_ck(rt[1] >= 253 && rt[0] <= 2 && rt[2] <= 2, @"ICB: right=%u,%u,%u,%u want green (slot 1 right-half)", rt[0], rt[1], rt[2], rt[3]);
    mt_info(@"ICB range 0..1: left red=%u,%u,%u right green=%u,%u,%u", l[0], l[1], l[2], rt[0], rt[1], rt[2]);

    // reset slot 3 and re-record it blue, then execute only slot 3 on a fresh target
    [icb resetWithRange:NSMakeRange(3, 1)];
    id<MTLIndirectRenderCommand> c3b = [icb indirectRenderCommandAtIndex:3];
    [c3b setRenderPipelineState:psA]; [c3b setVertexBuffer:vb offset:0 atIndex:0]; [c3b setFragmentBuffer:bBlue offset:0 atIndex:0];
    [c3b drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3 instanceCount:1 baseInstance:0];
    id<MTLTexture> tex2 = r2_tex2d(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
    MTLRenderPassDescriptor *p2 = [MTLRenderPassDescriptor renderPassDescriptor];
    p2.colorAttachments[0].texture = tex2; p2.colorAttachments[0].loadAction = MTLLoadActionClear; p2.colorAttachments[0].storeAction = MTLStoreActionStore;
    p2.colorAttachments[0].clearColor = MTLClearColorMake(0, 1, 0, 1);
    id<MTLCommandBuffer> cb2 = [q commandBuffer]; id<MTLRenderCommandEncoder> e2 = [cb2 renderCommandEncoderWithDescriptor:p2];
    [e2 executeCommandsInBuffer:icb withRange:NSMakeRange(3, 1)];
    [e2 endEncoding];
    if (!mt_commit(cb2, @"ICB reset slot 3")) return 1;
    NSData *r2 = mt_tex_read(d, q, tex2, 0, 0, S, S, 4, &bpr);
    const uint8_t *c = mt_px(r2, bpr, 16, 16, 4);
    mt_ck(c[2] >= 253 && c[0] <= 2 && c[1] <= 2, @"ICB reset slot 3: center=%u,%u,%u,%u want blue", c[0], c[1], c[2], c[3]);

    // slot 0 reset? resetWithRange only touched slot 3; executing range 2..3 must not draw slot 2 (empty) or slot 0
    id<MTLTexture> tex3 = r2_tex2d(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
    MTLRenderPassDescriptor *p3 = [MTLRenderPassDescriptor renderPassDescriptor];
    p3.colorAttachments[0].texture = tex3; p3.colorAttachments[0].loadAction = MTLLoadActionClear; p3.colorAttachments[0].storeAction = MTLStoreActionStore;
    p3.colorAttachments[0].clearColor = MTLClearColorMake(0, 1, 0, 1);
    id<MTLCommandBuffer> cb3 = [q commandBuffer]; id<MTLRenderCommandEncoder> e3 = [cb3 renderCommandEncoderWithDescriptor:p3];
    [e3 executeCommandsInBuffer:icb withRange:NSMakeRange(2, 1)];
    [e3 endEncoding];
    if (!mt_commit(cb3, @"ICB empty slot 2")) return 1;
    NSData *r3 = mt_tex_read(d, q, tex3, 0, 0, S, S, 4, &bpr);
    const uint8_t *c3p = mt_px(r3, bpr, 16, 16, 4);
    mt_ck(c3p[1] >= 253 && c3p[0] <= 2 && c3p[2] <= 2, @"ICB empty slot 2: center=%u,%u,%u,%u want background green", c3p[0], c3p[1], c3p[2], c3p[3]);
    mt_info(@"ICB reset+re-record slot 3 -> blue (%u,%u,%u); range 0..1 replay and empty slot 2 untouched", c[0], c[1], c[2]);
    return mt_done("render_icb");
}
MT_TEST(render_icb, 60);

// ------------------------------------------------------------------ 3. visibility result buffer
static int t_render_visibility_result(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = r2Src([NSString stringWithFormat:@"%s%s", kR2FullVS,
        "fragment float4 fs(VOut in [[stage_in]], constant float4 &c [[buffer(0)]]) { return c; }\n"]);
    id<MTLLibrary> lib = mt_lib(src, @"visibility"); if (!lib) return 1;
    NSError *err = nil;
    id<MTLRenderPipelineState> ps = r2_rps_simple(d, lib, @"vs_full", @"fs", MTLPixelFormatRGBA8Unorm, &err);
    if (!ps) return mt_abort(@"visibility pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?");
    const NSUInteger S = 32;
    id<MTLTexture> tex = r2_tex2d(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
    id<MTLBuffer> vis = [d newBufferWithLength:64 options:MTLResourceStorageModeShared];
    memset(vis.contents, 0, 64);
    MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
    p.colorAttachments[0].texture = tex; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
    p.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 1, 1);
    p.visibilityResultBuffer = vis;
    float green[4] = {0,1,0,1}, red[4] = {1,0,0,1}, yellow[4] = {1,1,0,1};
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
    [e setRenderPipelineState:ps];
    // full 32x32 = 1024 samples
    [e setVisibilityResultMode:MTLVisibilityResultModeCounting offset:0];
    [e setFragmentBytes:green length:sizeof(green) atIndex:0];
    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [e setVisibilityResultMode:MTLVisibilityResultModeDisabled offset:0];
    // half 16x32 = 512 samples
    [e setVisibilityResultMode:MTLVisibilityResultModeCounting offset:8];
    [e setScissorRect:(MTLScissorRect){0, 0, S / 2, S}];
    [e setFragmentBytes:red length:sizeof(red) atIndex:0];
    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [e setVisibilityResultMode:MTLVisibilityResultModeDisabled offset:0];
    // 4x4 = 16 samples
    [e setVisibilityResultMode:MTLVisibilityResultModeCounting offset:16];
    [e setScissorRect:(MTLScissorRect){S - 4, S - 4, 4, 4}];
    [e setFragmentBytes:yellow length:sizeof(yellow) atIndex:0];
    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [e setVisibilityResultMode:MTLVisibilityResultModeDisabled offset:0];
    // empty query at offset 24: counting mode enabled and disabled without any draw
    [e setVisibilityResultMode:MTLVisibilityResultModeCounting offset:24];
    [e setVisibilityResultMode:MTLVisibilityResultModeDisabled offset:0];
    [e endEncoding];
    if (!mt_commit(cb, @"visibility result")) return 1;
    const uint64_t *v = vis.contents;
    mt_ck(v[0] == 1024, @"visibility offset 0: %llu want 1024", (unsigned long long)v[0]);
    mt_ck(v[1] == 512, @"visibility offset 8: %llu want 512", (unsigned long long)v[1]);
    mt_ck(v[2] == 16, @"visibility offset 16: %llu want 16", (unsigned long long)v[2]);
    mt_ck(v[3] == 0, @"visibility offset 24 (no draw): %llu want 0", (unsigned long long)v[3]);
    mt_info(@"visibility counts: full=%llu half=%llu 4x4=%llu empty=%llu (want 1024 512 16 0)",
            (unsigned long long)v[0], (unsigned long long)v[1], (unsigned long long)v[2], (unsigned long long)v[3]);
    return mt_done("render_visibility_result");
}
MT_TEST(render_visibility_result, 45);

// ------------------------------------------------------------------ 4. parallel render command encoders
static int t_render_parallel_encoders(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = r2Src([NSString stringWithFormat:@"%s%s", kR2FullVS,
        "fragment float4 fs(VOut in [[stage_in]], constant float4 &c [[buffer(0)]]) { return c; }\n"]);
    id<MTLLibrary> lib = mt_lib(src, @"parallel"); if (!lib) return 1;
    NSError *err = nil;
    id<MTLRenderPipelineState> ps = r2_rps_simple(d, lib, @"vs_full", @"fs", MTLPixelFormatRGBA8Unorm, &err);
    if (!ps) return mt_abort(@"parallel pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?");
    const NSUInteger W = 48, H = 16, BAND = W / 3;
    id<MTLTexture> tex = r2_tex2d(d, MTLPixelFormatRGBA8Unorm, W, H, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
    MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
    p.colorAttachments[0].texture = tex; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
    p.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 1, 1);

    static const float cols[3][4] = { {1,0,0,1}, {0,1,0,1}, {1,1,0,1} };
    const char *names[3] = { "red", "green", "yellow" };
    id<MTLCommandBuffer> cb = [q commandBuffer];
    id<MTLParallelRenderCommandEncoder> par = [cb parallelRenderCommandEncoderWithDescriptor:p];
    if (!par) return mt_abort(@"parallelRenderCommandEncoderWithDescriptor returned nil");
    // Create three sub-encoders up front (defines draw order) then encode all three concurrently across GCD threads.
    NSMutableArray<id<MTLRenderCommandEncoder>> *encs = [NSMutableArray arrayWithCapacity:3];
    for (int i = 0; i < 3; i++) {
        id<MTLRenderCommandEncoder> e = [par renderCommandEncoder];
        if (!e) return mt_abort(@"parallel sub-encoder %d is nil", i);
        [encs addObject:e];
    }
    dispatch_apply(3, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t i) {
        id<MTLRenderCommandEncoder> e = encs[i];
        [e setRenderPipelineState:ps];
        [e setViewport:(MTLViewport){0, 0, W, H, 0, 1}];
        [e setScissorRect:(MTLScissorRect){i * BAND, 0, BAND, H}];
        for (int iter = 0; iter < 8; iter++) {
            [e setFragmentBytes:cols[i] length:sizeof(cols[i]) atIndex:0];
            [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        }
        [e endEncoding];
    });
    [par endEncoding];
    if (!mt_commit(cb, @"parallel encoders")) return 1;
    NSUInteger bpr = 0; NSData *r = mt_tex_read(d, q, tex, 0, 0, W, H, 4, &bpr);
    NSUInteger bad = 0;
    for (NSUInteger y = 0; y < H; y++) for (NSUInteger x = 0; x < W; x++) {
        int seg = (int)(x / BAND);
        const uint8_t *px = mt_px(r, bpr, x, y, 4);
        const float *c = cols[seg];
        if (abs((int)px[0] - (int)(c[0] * 255)) > 2 || abs((int)px[1] - (int)(c[1] * 255)) > 2 || abs((int)px[2] - (int)(c[2] * 255)) > 2) bad++;
    }
    const uint8_t *a = mt_px(r, bpr, 8, 8, 4), *b = mt_px(r, bpr, 24, 8, 4), *c = mt_px(r, bpr, 40, 8, 4);
    mt_ck(bad == 0, @"parallel encoders: %lu of %lu pixels wrong (bands: %u,%u,%u | %u,%u,%u | %u,%u,%u)", (unsigned long)bad, (unsigned long)(W * H),
          a[0], a[1], a[2], b[0], b[1], b[2], c[0], c[1], c[2]);
    mt_info(@"parallel sub-encoders bands: %s=%u,%u,%u %s=%u,%u,%u %s=%u,%u,%u", names[2], c[0], c[1], c[2],
            names[0], a[0], a[1], a[2], names[1], b[0], b[1], b[2]);
    return mt_done("render_parallel_encoders");
}
MT_TEST(render_parallel_encoders, 60);

// ------------------------------------------------------------------ 5. argument buffer (fragment stage)
static int t_render_argument_buffer(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = r2Src([NSString stringWithFormat:@"%s%s", kR2FullVS,
        "struct AB { constant float4 *colors [[id(0)]]; texture2d<float> tex [[id(1)]]; };\n"
        "fragment float4 fs(VOut in [[stage_in]], constant AB &ab [[buffer(0)]]) {\n"
        "    constexpr sampler s(filter::nearest, address::clamp_to_edge);\n"
        "    return ab.colors[0] + ab.tex.sample(s, in.uv);\n"
        "}\n"]);
    id<MTLLibrary> lib = mt_lib(src, @"argument_buffer"); if (!lib) return 1;
    id<MTLFunction> fn = [lib newFunctionWithName:@"fs"];
    if (!fn) return mt_abort(@"fs function missing");
    id<MTLArgumentEncoder> ae = [fn newArgumentEncoderWithBufferIndex:0];
    if (!ae) return mt_abort(@"newArgumentEncoderWithBufferIndex:0 returned nil");
    mt_info(@"argument encoder encodedLength=%lu alignment=%lu", (unsigned long)ae.encodedLength, (unsigned long)ae.alignment);
    NSError *err = nil;
    MTLRenderPipelineDescriptor *rpd = [MTLRenderPipelineDescriptor new];
    rpd.vertexFunction = [lib newFunctionWithName:@"vs_full"]; rpd.fragmentFunction = fn;
    rpd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm;
    id<MTLRenderPipelineState> ps = [d newRenderPipelineStateWithDescriptor:rpd error:&err];
    if (!ps) return mt_abort(@"argument-buffer pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?");

    float col[4] = {0.25f, 0.5f, 0.0f, 0.0f};
    id<MTLBuffer> colorBuf = [d newBufferWithBytes:col length:sizeof(col) options:MTLResourceStorageModeShared];
    id<MTLTexture> tex = r2_tex2d(d, MTLPixelFormatRGBA8Unorm, 1, 1, MTLTextureUsageShaderRead, MTLStorageModeShared);
    uint8_t px[4] = {64, 64, 64, 255};
    [tex replaceRegion:MTLRegionMake2D(0, 0, 1, 1) mipmapLevel:0 withBytes:px bytesPerRow:4];
    id<MTLBuffer> ab = [d newBufferWithLength:MAX(ae.encodedLength, (NSUInteger)16) options:MTLResourceStorageModeShared];
    memset(ab.contents, 0, ab.length);
    [ae setArgumentBuffer:ab offset:0];
    [ae setBuffer:colorBuf offset:0 atIndex:0];
    [ae setTexture:tex atIndex:1];

    const NSUInteger S = 16;
    id<MTLTexture> rt = r2_tex2d(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
    MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
    p.colorAttachments[0].texture = rt; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
    p.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 1, 1);
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
    [e setRenderPipelineState:ps];
    [e setFragmentBuffer:ab offset:0 atIndex:0];
    [e useResource:colorBuf usage:MTLResourceUsageRead];
    [e useResource:tex usage:MTLResourceUsageRead];
    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [e endEncoding];
    if (!mt_commit(cb, @"argument buffer draw")) return 1;
    NSUInteger bpr = 0; NSData *r = mt_tex_read(d, q, rt, 0, 0, S, S, 4, &bpr);
    const uint8_t *c = mt_px(r, bpr, 8, 8, 4);
    // col (0.25,0.5,0) + tex(64/255=0.251) = (0.501,0.751,0.251,1) -> 128,191,64,255
    mt_ck(abs((int)c[0] - 128) <= 3 && abs((int)c[1] - 191) <= 3 && abs((int)c[2] - 64) <= 3 && c[3] >= 252,
          @"argument buffer fragment: center=%u,%u,%u,%u want ~128,191,64,255", c[0], c[1], c[2], c[3]);
    mt_info(@"argument buffer (buffer + texture via MTLArgumentEncoder): center=%u,%u,%u,%u", c[0], c[1], c[2], c[3]);
    return mt_done("render_argument_buffer");
}
MT_TEST(render_argument_buffer, 60);

// ------------------------------------------------------------------ 6. render dynamic library
static int t_render_dynamic_library(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    if (!d.supportsDynamicLibraries || !d.supportsRenderDynamicLibraries)
        return mt_skip(@"supportsDynamicLibraries=%d supportsRenderDynamicLibraries=%d", d.supportsDynamicLibraries, d.supportsRenderDynamicLibraries);
    NSString *path = [NSString stringWithFormat:@"/tmp/mtt-rdyn-%d.metallib", getpid()];
    [[NSFileManager defaultManager] removeItemAtPath:path error:NULL];
    NSError *err = nil;
    NSString *dlSrc = r2Src(@"float4 dl_shade(float2 uv) { return float4(uv.x, uv.y, 0.25, 1.0); }\n");
    MTLCompileOptions *o1 = [MTLCompileOptions new];
    o1.libraryType = MTLLibraryTypeDynamic; o1.installName = path;
    id<MTLLibrary> dlLib = [d newLibraryWithSource:dlSrc options:o1 error:&err];
    if (!dlLib) return mt_abort(@"render dynamic library compile failed: %s", err ? err.localizedDescription.UTF8String : "?");
    id<MTLDynamicLibrary> dl = [d newDynamicLibrary:dlLib error:&err];
    if (!dl) return mt_abort(@"newDynamicLibrary (render) failed: %s", err ? err.localizedDescription.UTF8String : "?");
    if (![dl.installName isEqualToString:path])
        mt_info(@"note: render MTLDynamicLibrary.installName=%@ (expected %@ if compile option were honored)", dl.installName, path);
    if (![dl serializeToURL:[NSURL fileURLWithPath:path] error:&err]) return mt_abort(@"render serializeToURL failed: %s", err ? err.localizedDescription.UTF8String : "?");
    mt_ck([[NSFileManager defaultManager] fileExistsAtPath:path], @"serialized render dynamic library missing at %@", path);

    NSString *mainSrc = r2Src([NSString stringWithFormat:@"%s%@", kR2FullVS,
        @"extern float4 dl_shade(float2 uv);\n"
         "fragment float4 fs(VOut in [[stage_in]]) { return dl_shade(in.uv); }\n"]);
    MTLCompileOptions *o2 = [MTLCompileOptions new]; o2.libraries = @[dl];
    id<MTLLibrary> lib = [d newLibraryWithSource:mainSrc options:o2 error:&err];
    if (!lib) { unlink(path.UTF8String); return mt_abort(@"render library compile against dynamic library failed: %s", err ? err.localizedDescription.UTF8String : "?"); }
    NSError *perr = nil;
    id<MTLRenderPipelineState> ps = r2_rps_simple(d, lib, @"vs_full", @"fs", MTLPixelFormatRGBA8Unorm, &perr);
    if (!ps) { unlink(path.UTF8String); return mt_abort(@"dynamic-library render pipeline failed: %s", perr ? perr.localizedDescription.UTF8String : "?"); }

    const NSUInteger S = 16;
    id<MTLTexture> tex = r2_tex2d(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
    MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
    p.colorAttachments[0].texture = tex; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
    p.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
    [e setRenderPipelineState:ps]; [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e endEncoding];
    if (!mt_commit(cb, @"render dynamic library")) { unlink(path.UTF8String); return 1; }
    NSUInteger bpr = 0; NSData *r = mt_tex_read(d, q, tex, 0, 0, S, S, 4, &bpr);

    // pixel (8,8) centre: uv = (8.5/16, 1-8.5/16) = (0.53125, 0.46875) -> (136, 120, 64, 255)
    const uint8_t *c = mt_px(r, bpr, 8, 8, 4);
    mt_ck(abs((int)c[0] - 136) <= 3 && abs((int)c[1] - 120) <= 3 && abs((int)c[2] - 64) <= 3 && c[3] >= 252,
          @"render dynamic library: center=%u,%u,%u,%u want ~136,120,64,255", c[0], c[1], c[2], c[3]);
    mt_info(@"render dynamic library serialized (%@), linked, drew: center=%u,%u,%u,%u", path.lastPathComponent, c[0], c[1], c[2], c[3]);

    // reload from URL and link again
    id<MTLDynamicLibrary> dl2 = [d newDynamicLibraryWithURL:[NSURL fileURLWithPath:path] error:&err];
    if (!dl2) { unlink(path.UTF8String); return mt_abort(@"render newDynamicLibraryWithURL failed: %s", err ? err.localizedDescription.UTF8String : "?"); }
    MTLCompileOptions *o3 = [MTLCompileOptions new]; o3.libraries = @[dl2];
    id<MTLLibrary> lib2 = [d newLibraryWithSource:mainSrc options:o3 error:&err];
    if (!lib2) { unlink(path.UTF8String); return mt_abort(@"render library compile against reloaded dynamic library failed: %s", err ? err.localizedDescription.UTF8String : "?"); }
    id<MTLRenderPipelineState> ps2 = r2_rps_simple(d, lib2, @"vs_full", @"fs", MTLPixelFormatRGBA8Unorm, &perr);
    if (!ps2) { unlink(path.UTF8String); return mt_abort(@"reloaded dynamic-library render pipeline failed: %s", perr ? perr.localizedDescription.UTF8String : "?"); }
    id<MTLTexture> tex2 = r2_tex2d(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
    MTLRenderPassDescriptor *p2 = [MTLRenderPassDescriptor renderPassDescriptor];
    p2.colorAttachments[0].texture = tex2; p2.colorAttachments[0].loadAction = MTLLoadActionClear; p2.colorAttachments[0].storeAction = MTLStoreActionStore;
    p2.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);
    id<MTLCommandBuffer> cb2 = [q commandBuffer]; id<MTLRenderCommandEncoder> e2 = [cb2 renderCommandEncoderWithDescriptor:p2];
    [e2 setRenderPipelineState:ps2]; [e2 drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e2 endEncoding];
    if (mt_commit(cb2, @"render dynamic library reloaded")) {
        NSData *r2 = mt_tex_read(d, q, tex2, 0, 0, S, S, 4, &bpr);
        const uint8_t *c2 = mt_px(r2, bpr, 8, 8, 4);
        mt_ck(abs((int)c2[0] - 136) <= 3 && abs((int)c2[1] - 120) <= 3 && abs((int)c2[2] - 64) <= 3,
              @"reloaded render dynamic library: center=%u,%u,%u,%u want ~136,120,64,255", c2[0], c2[1], c2[2], c2[3]);
    }
    unlink(path.UTF8String);
    return mt_done("render_dynamic_library");
}
MT_TEST(render_dynamic_library, 60);

// ------------------------------------------------------------------ 7. function pointers / visible function table (fragment)
static int t_render_function_pointers(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    if (!d.supportsFunctionPointers || !d.supportsFunctionPointersFromRender)
        return mt_skip(@"supportsFunctionPointers=%d supportsFunctionPointersFromRender=%d", d.supportsFunctionPointers, d.supportsFunctionPointersFromRender);
    NSString *src = r2Src([NSString stringWithFormat:@"%s%@", kR2FullVS,
        @"[[visible]] float4 fp_red(float2 uv) { return float4(1.0, 0.0, 0.0, 1.0); }\n"
         "[[visible]] float4 fp_green(float2 uv) { return float4(0.0, 1.0, 0.0, 1.0); }\n"
         "fragment float4 fs(VOut in [[stage_in]], visible_function_table<float4(float2)> vt [[buffer(0)]]) {\n"
         "    uint idx = (in.pos.x >= 8.0f) ? 1u : 0u;\n"
         "    return vt[idx](in.uv);\n"
         "}\n"]);
    id<MTLLibrary> lib = mt_lib(src, @"render_function_pointers"); if (!lib) return 1;
    id<MTLFunction> fs = [lib newFunctionWithName:@"fs"];
    id<MTLFunction> fRed = [lib newFunctionWithName:@"fp_red"], fGreen = [lib newFunctionWithName:@"fp_green"];
    if (!fs) return mt_abort(@"fs missing");
    if (!fRed || !fGreen) {
        NSError *pe = nil;
        MTLRenderPipelineDescriptor *base = [MTLRenderPipelineDescriptor new];
        base.vertexFunction = [lib newFunctionWithName:@"vs_full"]; base.fragmentFunction = fs; base.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm;
        id<MTLRenderPipelineState> bp = [d newRenderPipelineStateWithDescriptor:base error:&pe];
        return mt_skip(@"driver advertises function pointers, but linked visible functions are not exposed (red=%d green=%d) and the table-reading pipeline %s%s",
                       fRed != nil, fGreen != nil, bp ? "unexpectedly compiled" : "fails translation", pe ? [[@": " stringByAppendingString:pe.localizedDescription ?: @""] UTF8String] : "");
    }
    MTLLinkedFunctions *lf = [MTLLinkedFunctions linkedFunctions];
    lf.functions = @[fRed, fGreen];
    MTLRenderPipelineDescriptor *rpd = [MTLRenderPipelineDescriptor new];
    rpd.vertexFunction = [lib newFunctionWithName:@"vs_full"]; rpd.fragmentFunction = fs;
    rpd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm; rpd.fragmentLinkedFunctions = lf;
    NSError *err = nil;
    id<MTLRenderPipelineState> ps = [d newRenderPipelineStateWithDescriptor:rpd error:&err];
    if (!ps) return mt_abort(@"function-pointer render pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?");
    id<MTLFunctionHandle> hRed = [ps functionHandleWithFunction:fRed stage:MTLRenderStageFragment];
    id<MTLFunctionHandle> hGreen = [ps functionHandleWithFunction:fGreen stage:MTLRenderStageFragment];
    if (!hRed || !hGreen) return mt_abort(@"functionHandleWithFunction returned nil (red=%p green=%p)", hRed, hGreen);
    MTLVisibleFunctionTableDescriptor *vtd = [MTLVisibleFunctionTableDescriptor visibleFunctionTableDescriptor];
    vtd.functionCount = 2;
    id<MTLVisibleFunctionTable> vt = [ps newVisibleFunctionTableWithDescriptor:vtd stage:MTLRenderStageFragment];
    if (!vt) return mt_abort(@"newVisibleFunctionTableWithDescriptor returned nil");
    [vt setFunction:hRed atIndex:0]; [vt setFunction:hGreen atIndex:1];

    const NSUInteger S = 16;
    id<MTLTexture> tex = r2_tex2d(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
    MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
    p.colorAttachments[0].texture = tex; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
    p.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 1, 1);
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
    [e setRenderPipelineState:ps]; [e setFragmentVisibleFunctionTable:vt atBufferIndex:0];
    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e endEncoding];
    if (!mt_commit(cb, @"function pointers render")) return 1;
    NSUInteger bpr = 0; NSData *r = mt_tex_read(d, q, tex, 0, 0, S, S, 4, &bpr);
    const uint8_t *cl = mt_px(r, bpr, 3, 8, 4), *cr = mt_px(r, bpr, 12, 8, 4);
    NSUInteger bad = 0;
    for (NSUInteger y = 0; y < S; y++) for (NSUInteger x = 0; x < S; x++) {
        const uint8_t *px = mt_px(r, bpr, x, y, 4);
        BOOL right = (x >= 8);
        if (right) { if (px[0] > 2 || px[1] < 253 || px[2] > 2 || px[3] < 252) bad++; }
        else       { if (px[0] < 253 || px[1] > 2 || px[2] > 2 || px[3] < 252) bad++; }
    }
    mt_ck(bad == 0, @"dynamic fragment visible function table: %lu/%lu wrong (left=%u,%u,%u,%u right=%u,%u,%u,%u)",
          (unsigned long)bad, (unsigned long)(S * S), cl[0], cl[1], cl[2], cl[3], cr[0], cr[1], cr[2], cr[3]);
    mt_info(@"dynamic fragment visible function table (2 linked functions): left=%u,%u,%u,%u right=%u,%u,%u,%u",
            cl[0], cl[1], cl[2], cl[3], cr[0], cr[1], cr[2], cr[3]);
    return mt_done("render_function_pointers");
}
MT_TEST(render_function_pointers, 60);

// ------------------------------------------------------------------ 8. texture arrays, 3D textures, cube maps
static int t_render_texture_arrays_3d_cube(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    const uint8_t cols[6][4] = { {255,0,0,255}, {0,255,0,255}, {0,0,255,255}, {255,255,0,255}, {0,255,255,255}, {255,0,255,255} };

    // ---- 2D array (4 slices, 4x4), sampled by slice index
    {
        MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:4 height:4 mipmapped:NO];
        td.textureType = MTLTextureType2DArray; td.arrayLength = 4;
        td.usage = MTLTextureUsageShaderRead; td.storageMode = MTLStorageModeShared;
        id<MTLTexture> arr = [d newTextureWithDescriptor:td];
        if (!arr) return mt_abort(@"2D array texture creation failed");
        mt_ck(arr.arrayLength == 4 && arr.textureType == MTLTextureType2DArray, @"array properties arrayLength=%lu type=%lu", (unsigned long)arr.arrayLength, (unsigned long)arr.textureType);
        uint8_t slice[4 * 4 * 4];
        for (int s = 0; s < 4; s++) {
            for (int i = 0; i < 16; i++) memcpy(slice + i * 4, cols[s], 4);
            [arr replaceRegion:MTLRegionMake2D(0, 0, 4, 4) mipmapLevel:0 slice:s withBytes:slice bytesPerRow:16 bytesPerImage:sizeof(slice)];
        }
        NSString *src = r2Src([NSString stringWithFormat:@"%s%@", kR2FullVS,
            @"fragment float4 fs(VOut in [[stage_in]], texture2d_array<float> arr [[texture(0)]], constant uint &sl [[buffer(0)]]) {\n"
             "    constexpr sampler s(filter::nearest, address::clamp_to_edge);\n"
             "    return arr.sample(s, in.uv, sl);\n"
             "}\n"]);
        id<MTLLibrary> lib = mt_lib(src, @"texarray"); if (!lib) return 1;
        NSError *err = nil;
        id<MTLRenderPipelineState> ps = r2_rps_simple(d, lib, @"vs_full", @"fs", MTLPixelFormatRGBA8Unorm, &err);
        if (!ps) return mt_abort(@"array pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?");
        const NSUInteger W = 32, H = 8, BAND = W / 4;
        id<MTLTexture> rt = r2_tex2d(d, MTLPixelFormatRGBA8Unorm, W, H, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
        MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
        p.colorAttachments[0].texture = rt; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
        p.colorAttachments[0].clearColor = MTLClearColorMake(0.5, 0.5, 0.5, 1);
        id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
        [e setRenderPipelineState:ps]; [e setFragmentTexture:arr atIndex:0];
        for (uint32_t s = 0; s < 4; s++) {
            [e setScissorRect:(MTLScissorRect){s * BAND, 0, BAND, H}];
            [e setFragmentBytes:&s length:sizeof(s) atIndex:0];
            [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        }
        [e endEncoding];
        if (!mt_commit(cb, @"2D array sampling")) return 1;
        NSUInteger bpr = 0; NSData *r = mt_tex_read(d, q, rt, 0, 0, W, H, 4, &bpr);
        NSUInteger bad = 0;
        for (uint32_t s = 0; s < 4; s++) {
            const uint8_t *c = mt_px(r, bpr, s * BAND + BAND / 2, H / 2, 4);
            for (int k = 0; k < 4; k++) if (abs((int)c[k] - (int)cols[s][k]) > 2) bad++;
        }
        mt_ck(bad == 0, @"2D array slices: %lu channel mismatches (s0=%u,%u,%u s1=%u,%u,%u s2=%u,%u,%u s3=%u,%u,%u)", (unsigned long)bad,
              mt_px(r, bpr, 4, 4, 4)[0], mt_px(r, bpr, 4, 4, 4)[1], mt_px(r, bpr, 4, 4, 4)[2],
              mt_px(r, bpr, 12, 4, 4)[0], mt_px(r, bpr, 12, 4, 4)[1], mt_px(r, bpr, 12, 4, 4)[2],
              mt_px(r, bpr, 20, 4, 4)[0], mt_px(r, bpr, 20, 4, 4)[1], mt_px(r, bpr, 20, 4, 4)[2],
              mt_px(r, bpr, 28, 4, 4)[0], mt_px(r, bpr, 28, 4, 4)[1], mt_px(r, bpr, 28, 4, 4)[2]);
        mt_info(@"2D array (4 slices): all bands match slice colours (%s)", bad == 0 ? "yes" : "no");
    }

    // ---- 3D texture (4x4x4), sampled at z = (slice+0.5)/4
    {
        MTLTextureDescriptor *td = [MTLTextureDescriptor new];
        td.textureType = MTLTextureType3D; td.pixelFormat = MTLPixelFormatRGBA8Unorm;
        td.width = 4; td.height = 4; td.depth = 4; td.mipmapLevelCount = 1;
        td.usage = MTLTextureUsageShaderRead; td.storageMode = MTLStorageModeShared;
        id<MTLTexture> t3 = [d newTextureWithDescriptor:td];
        if (!t3) return mt_abort(@"3D texture creation failed");
        mt_ck(t3.depth == 4 && t3.textureType == MTLTextureType3D, @"3D texture depth=%lu type=%lu", (unsigned long)t3.depth, (unsigned long)t3.textureType);
        uint8_t vox[4 * 4 * 4 * 4];
        for (int z = 0; z < 4; z++) for (int i = 0; i < 16; i++) memcpy(vox + (z * 16 + i) * 4, cols[z], 4);
        [t3 replaceRegion:MTLRegionMake3D(0, 0, 0, 4, 4, 4) mipmapLevel:0 slice:0 withBytes:vox bytesPerRow:16 bytesPerImage:4 * 16];
        NSString *src = r2Src([NSString stringWithFormat:@"%s%@", kR2FullVS,
            @"fragment float4 fs(VOut in [[stage_in]], texture3d<float> t3 [[texture(0)]], constant float &z [[buffer(0)]]) {\n"
             "    constexpr sampler s(filter::nearest, address::clamp_to_edge);\n"
             "    return t3.sample(s, float3(in.uv.x, in.uv.y, z));\n"
             "}\n"]);
        id<MTLLibrary> lib = mt_lib(src, @"tex3d"); if (!lib) return 1;
        NSError *err = nil;
        id<MTLRenderPipelineState> ps = r2_rps_simple(d, lib, @"vs_full", @"fs", MTLPixelFormatRGBA8Unorm, &err);
        if (!ps) return mt_abort(@"3D pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?");
        const NSUInteger W = 32, H = 8, BAND = W / 4;
        id<MTLTexture> rt = r2_tex2d(d, MTLPixelFormatRGBA8Unorm, W, H, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
        MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
        p.colorAttachments[0].texture = rt; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
        p.colorAttachments[0].clearColor = MTLClearColorMake(0.5, 0.5, 0.5, 1);
        id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
        [e setRenderPipelineState:ps]; [e setFragmentTexture:t3 atIndex:0];
        for (uint32_t z = 0; z < 4; z++) {
            float zf = ((float)z + 0.5f) / 4.0f;
            [e setScissorRect:(MTLScissorRect){z * BAND, 0, BAND, H}];
            [e setFragmentBytes:&zf length:sizeof(zf) atIndex:0];
            [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        }
        [e endEncoding];
        if (!mt_commit(cb, @"3D texture sampling")) return 1;
        NSUInteger bpr = 0; NSData *r = mt_tex_read(d, q, rt, 0, 0, W, H, 4, &bpr);
        NSUInteger bad = 0;
        for (uint32_t z = 0; z < 4; z++) {
            const uint8_t *c = mt_px(r, bpr, z * BAND + BAND / 2, H / 2, 4);
            for (int k = 0; k < 4; k++) if (abs((int)c[k] - (int)cols[z][k]) > 2) bad++;
        }
        mt_ck(bad == 0, @"3D texture slices: %lu channel mismatches (z0=%u,%u,%u z1=%u,%u,%u z2=%u,%u,%u z3=%u,%u,%u)", (unsigned long)bad,
              mt_px(r, bpr, 4, 4, 4)[0], mt_px(r, bpr, 4, 4, 4)[1], mt_px(r, bpr, 4, 4, 4)[2],
              mt_px(r, bpr, 12, 4, 4)[0], mt_px(r, bpr, 12, 4, 4)[1], mt_px(r, bpr, 12, 4, 4)[2],
              mt_px(r, bpr, 20, 4, 4)[0], mt_px(r, bpr, 20, 4, 4)[1], mt_px(r, bpr, 20, 4, 4)[2],
              mt_px(r, bpr, 28, 4, 4)[0], mt_px(r, bpr, 28, 4, 4)[1], mt_px(r, bpr, 28, 4, 4)[2]);
        mt_info(@"3D texture (4x4x4): all z slices match (%s)", bad == 0 ? "yes" : "no");
    }

    // ---- cube map (6 faces 4x4), sample by direction
    {
        MTLTextureDescriptor *td = [MTLTextureDescriptor textureCubeDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm size:4 mipmapped:NO];
        td.usage = MTLTextureUsageShaderRead; td.storageMode = MTLStorageModeShared;
        id<MTLTexture> cube = [d newTextureWithDescriptor:td];
        if (!cube) return mt_abort(@"cube texture creation failed");
        uint8_t face[4 * 4 * 4];
        for (int f = 0; f < 6; f++) {
            for (int i = 0; i < 16; i++) memcpy(face + i * 4, cols[f], 4);
            [cube replaceRegion:MTLRegionMake2D(0, 0, 4, 4) mipmapLevel:0 slice:f withBytes:face bytesPerRow:16 bytesPerImage:sizeof(face)];
        }
        NSString *src = r2Src([NSString stringWithFormat:@"%s%@", kR2FullVS,
            @"fragment float4 fs(VOut in [[stage_in]], texturecube<float> cube [[texture(0)]], constant float4 &dir [[buffer(0)]]) {\n"
             "    constexpr sampler s(filter::nearest, address::clamp_to_edge);\n"
             "    return cube.sample(s, dir.xyz);\n"
             "}\n"]);
        id<MTLLibrary> lib = mt_lib(src, @"texcube"); if (!lib) return 1;
        NSError *err = nil;
        id<MTLRenderPipelineState> ps = r2_rps_simple(d, lib, @"vs_full", @"fs", MTLPixelFormatRGBA8Unorm, &err);
        if (!ps) return mt_abort(@"cube pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?");
        const int faces[4] = { 0, 1, 2, 4 };
        const float dirs[4][4] = { {1,0,0,0}, {-1,0,0,0}, {0,1,0,0}, {0,0,1,0} };
        const NSUInteger W = 32, H = 8, BAND = W / 4;
        id<MTLTexture> rt = r2_tex2d(d, MTLPixelFormatRGBA8Unorm, W, H, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
        MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
        p.colorAttachments[0].texture = rt; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
        p.colorAttachments[0].clearColor = MTLClearColorMake(0.5, 0.5, 0.5, 1);
        id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
        [e setRenderPipelineState:ps]; [e setFragmentTexture:cube atIndex:0];
        for (uint32_t i = 0; i < 4; i++) {
            [e setScissorRect:(MTLScissorRect){i * BAND, 0, BAND, H}];
            [e setFragmentBytes:dirs[i] length:sizeof(dirs[i]) atIndex:0];
            [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        }
        [e endEncoding];
        if (!mt_commit(cb, @"cube sampling")) return 1;
        NSUInteger bpr = 0; NSData *r = mt_tex_read(d, q, rt, 0, 0, W, H, 4, &bpr);
        NSUInteger bad = 0;
        for (uint32_t i = 0; i < 4; i++) {
            const uint8_t *c = mt_px(r, bpr, i * BAND + BAND / 2, H / 2, 4);
            for (int k = 0; k < 4; k++) if (abs((int)c[k] - (int)cols[faces[i]][k]) > 2) bad++;
        }
        mt_ck(bad == 0, @"cube faces +/-X, +Y, +Z: %lu channel mismatches (X+=%u,%u,%u X-=%u,%u,%u Y+=%u,%u,%u Z+=%u,%u,%u)", (unsigned long)bad,
              mt_px(r, bpr, 4, 4, 4)[0], mt_px(r, bpr, 4, 4, 4)[1], mt_px(r, bpr, 4, 4, 4)[2],
              mt_px(r, bpr, 12, 4, 4)[0], mt_px(r, bpr, 12, 4, 4)[1], mt_px(r, bpr, 12, 4, 4)[2],
              mt_px(r, bpr, 20, 4, 4)[0], mt_px(r, bpr, 20, 4, 4)[1], mt_px(r, bpr, 20, 4, 4)[2],
              mt_px(r, bpr, 28, 4, 4)[0], mt_px(r, bpr, 28, 4, 4)[1], mt_px(r, bpr, 28, 4, 4)[2]);
        mt_info(@"cube map faces: +X=%u,%u,%u -X=%u,%u,%u +Y=%u,%u,%u +Z=%u,%u,%u", 
                mt_px(r, bpr, 4, 4, 4)[0], mt_px(r, bpr, 4, 4, 4)[1], mt_px(r, bpr, 4, 4, 4)[2], 
                mt_px(r, bpr, 12, 4, 4)[0], mt_px(r, bpr, 12, 4, 4)[1], mt_px(r, bpr, 12, 4, 4)[2],
                mt_px(r, bpr, 20, 4, 4)[0], mt_px(r, bpr, 20, 4, 4)[1], mt_px(r, bpr, 20, 4, 4)[2],
                mt_px(r, bpr, 28, 4, 4)[0], mt_px(r, bpr, 28, 4, 4)[1], mt_px(r, bpr, 28, 4, 4)[2]);
    }
    return mt_done("render_texture_arrays_3d_cube");
}
MT_TEST(render_texture_arrays_3d_cube, 60);

// ------------------------------------------------------------------ 9. combined depth+stencil formats
static int t_render_depth_stencil_combined(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = r2Src(
        @"struct BOut { float4 pos [[position]]; };\n"
         "vertex BOut vs_pos(uint vid [[vertex_id]], constant float4 *pts [[buffer(0)]]) { BOut o; o.pos = pts[vid]; return o; }\n"
         "fragment float4 fs_col(BOut in [[stage_in]], constant float4 &c [[buffer(0)]]) { return c; }\n");
    id<MTLLibrary> lib = mt_lib(src, @"depth_stencil_combined"); if (!lib) return 1;
    const MTLPixelFormat formats[2] = { MTLPixelFormatDepth32Float_Stencil8, MTLPixelFormatDepth24Unorm_Stencil8 };
    const char *fnames[2] = { "Depth32Float_Stencil8", "Depth24Unorm_Stencil8" };
    const NSUInteger S = 24;
    for (int fi = 0; fi < 2; fi++) {
        NSError *err = nil;
        MTLRenderPipelineDescriptor *rpd = [MTLRenderPipelineDescriptor new];
        rpd.vertexFunction = [lib newFunctionWithName:@"vs_pos"]; rpd.fragmentFunction = [lib newFunctionWithName:@"fs_col"];
        rpd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm;
        rpd.depthAttachmentPixelFormat = formats[fi]; rpd.stencilAttachmentPixelFormat = formats[fi];
        id<MTLRenderPipelineState> ps = [d newRenderPipelineStateWithDescriptor:rpd error:&err];
        if (!ps) { mt_ck(NO, @"%s: pipeline creation failed: %s", fnames[fi], err ? err.localizedDescription.UTF8String : "?"); continue; }
        // depth-stencil A: always, write depth + replace stencil with ref=1
        MTLDepthStencilDescriptor *da = [MTLDepthStencilDescriptor new];
        da.depthCompareFunction = MTLCompareFunctionLess; da.depthWriteEnabled = YES;
        MTLStencilDescriptor *sa = [MTLStencilDescriptor new];
        sa.stencilCompareFunction = MTLCompareFunctionAlways; sa.stencilFailureOperation = MTLStencilOperationKeep;
        sa.depthFailureOperation = MTLStencilOperationKeep; sa.depthStencilPassOperation = MTLStencilOperationReplace;
        sa.readMask = 0xFF; sa.writeMask = 0xFF;
        da.frontFaceStencil = sa; da.backFaceStencil = sa;
        id<MTLDepthStencilState> dssA = [d newDepthStencilStateWithDescriptor:da];
        // depth-stencil B/C: depth Less, stencil Equal (no write)
        MTLDepthStencilDescriptor *db = [MTLDepthStencilDescriptor new];
        db.depthCompareFunction = MTLCompareFunctionLess; db.depthWriteEnabled = YES;
        MTLStencilDescriptor *sb = [MTLStencilDescriptor new];
        sb.stencilCompareFunction = MTLCompareFunctionEqual; sb.stencilFailureOperation = MTLStencilOperationKeep;
        sb.depthFailureOperation = MTLStencilOperationKeep; sb.depthStencilPassOperation = MTLStencilOperationKeep;
        sb.readMask = 0xFF; sb.writeMask = 0xFF;
        db.frontFaceStencil = sb; db.backFaceStencil = sb;
        id<MTLDepthStencilState> dssB = [d newDepthStencilStateWithDescriptor:db];
        // depth-stencil E: depth Less, stencil Always (no write)
        MTLDepthStencilDescriptor *de = [MTLDepthStencilDescriptor new];
        de.depthCompareFunction = MTLCompareFunctionLess; de.depthWriteEnabled = YES;
        MTLStencilDescriptor *se = [MTLStencilDescriptor new];
        se.stencilCompareFunction = MTLCompareFunctionAlways; se.stencilFailureOperation = MTLStencilOperationKeep;
        se.depthFailureOperation = MTLStencilOperationKeep; se.depthStencilPassOperation = MTLStencilOperationKeep;
        de.frontFaceStencil = se; de.backFaceStencil = se;
        id<MTLDepthStencilState> dssE = [d newDepthStencilStateWithDescriptor:de];
        if (!dssA || !dssB || !dssE) { mt_ck(NO, @"%s: depth-stencil state creation failed", fnames[fi]); continue; }

        id<MTLTexture> color = r2_tex2d(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
        MTLTextureDescriptor *dd = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:formats[fi] width:S height:S mipmapped:NO];
        dd.usage = MTLTextureUsageRenderTarget; dd.storageMode = MTLStorageModePrivate;
        id<MTLTexture> depthTex = [d newTextureWithDescriptor:dd];
        if (!depthTex) { mt_ck(NO, @"%s: depth-stencil texture creation failed", fnames[fi]); continue; }
        float full[3][4] = { {-1,-1,0.5f,1}, {3,-1,0.5f,1}, {-1,3,0.5f,1} };            // z=0.5
        float rightNear[3][4] = { {0,-1,0.25f,1}, {3,-1,0.25f,1}, {0,3,0.25f,1} };      // x>=0, z=0.25
        float leftNear[3][4] = { {-1,-1,0.25f,1}, {1,-1,0.25f,1}, {-1,3,0.25f,1} };     // x<=0, z=0.25
        float fullFar[3][4] = { {-1,-1,0.75f,1}, {3,-1,0.75f,1}, {-1,3,0.75f,1} };      // z=0.75
        float red[4] = {1,0,0,1}, green[4] = {0,1,0,1}, blue[4] = {0,0,1,1}, yellow[4] = {1,1,0,1};

        MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
        p.colorAttachments[0].texture = color; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
        p.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 1, 1);
        p.depthAttachment.texture = depthTex; p.depthAttachment.loadAction = MTLLoadActionClear; p.depthAttachment.storeAction = MTLStoreActionDontCare;
        p.depthAttachment.clearDepth = 1.0;
        p.stencilAttachment.texture = depthTex; p.stencilAttachment.loadAction = MTLLoadActionClear; p.stencilAttachment.storeAction = MTLStoreActionDontCare;
        p.stencilAttachment.clearStencil = 0;
        id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
        [e setRenderPipelineState:ps];
        // A: full-screen red at z=0.5, stencil=1 everywhere
        [e setDepthStencilState:dssA]; [e setStencilReferenceValue:1];
        [e setVertexBytes:full length:sizeof(full) atIndex:0]; [e setFragmentBytes:red length:sizeof(red) atIndex:0];
        [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        // B: right half green at z=0.25 with stencil Equal ref=1 -> passes depth + stencil
        [e setDepthStencilState:dssB]; [e setStencilReferenceValue:1];
        [e setVertexBytes:rightNear length:sizeof(rightNear) atIndex:0]; [e setFragmentBytes:green length:sizeof(green) atIndex:0];
        [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        // C: left half blue at z=0.25 with stencil Equal ref=2 -> stencil fails, stays red
        [e setStencilReferenceValue:2];
        [e setVertexBytes:leftNear length:sizeof(leftNear) atIndex:0]; [e setFragmentBytes:blue length:sizeof(blue) atIndex:0];
        [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        // E: full-screen yellow at z=0.75, stencil Always -> depth fails everywhere, stays red/green
        [e setDepthStencilState:dssE];
        [e setVertexBytes:fullFar length:sizeof(fullFar) atIndex:0]; [e setFragmentBytes:yellow length:sizeof(yellow) atIndex:0];
        [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        [e endEncoding];
        if (!mt_commit(cb, @"depth-stencil combined pass")) continue;
        NSUInteger bpr = 0; NSData *r = mt_tex_read(d, q, color, 0, 0, S, S, 4, &bpr);
        const uint8_t *l = mt_px(r, bpr, 6, 12, 4), *rt = mt_px(r, bpr, 18, 12, 4);
        BOOL ok = l[0] >= 253 && l[1] <= 2 && l[2] <= 2 && rt[1] >= 253 && rt[0] <= 2 && rt[2] <= 2;
        mt_ck(ok, @"%s: left(stencil fail)=%u,%u,%u,%u want red, right(depth+stencil pass)=%u,%u,%u,%u want green",
              fnames[fi], l[0], l[1], l[2], l[3], rt[0], rt[1], rt[2], rt[3]);
        mt_info(@"%s: left=%u,%u,%u right=%u,%u,%u (depth write/compare + stencil replace/equal/ref all in one pass)",
                fnames[fi], l[0], l[1], l[2], rt[0], rt[1], rt[2]);
    }
    return mt_done("render_depth_stencil_combined");
}
MT_TEST(render_depth_stencil_combined, 60);

// ------------------------------------------------------------------ 10. MSAA with depth attachment and resolve
static int t_render_msaa_depth(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    if (![d supportsTextureSampleCount:4]) return mt_skip(@"supportsTextureSampleCount:4 == NO");
    NSString *src = r2Src(
        @"struct BOut { float4 pos [[position]]; };\n"
         "vertex BOut vs_pos(uint vid [[vertex_id]], constant float4 *pts [[buffer(0)]]) { BOut o; o.pos = pts[vid]; return o; }\n"
         "fragment float4 fs_col(BOut in [[stage_in]], constant float4 &c [[buffer(0)]]) { return c; }\n");
    id<MTLLibrary> lib = mt_lib(src, @"msaa_depth"); if (!lib) return 1;
    NSError *err = nil;
    MTLRenderPipelineDescriptor *rpd = [MTLRenderPipelineDescriptor new];
    rpd.vertexFunction = [lib newFunctionWithName:@"vs_pos"]; rpd.fragmentFunction = [lib newFunctionWithName:@"fs_col"];
    rpd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm; rpd.sampleCount = 4;
    rpd.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float;
    id<MTLRenderPipelineState> ps = [d newRenderPipelineStateWithDescriptor:rpd error:&err];
    if (!ps) return mt_abort(@"MSAA depth pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?");
    MTLDepthStencilDescriptor *dd = [MTLDepthStencilDescriptor new];
    dd.depthCompareFunction = MTLCompareFunctionLess; dd.depthWriteEnabled = YES;
    id<MTLDepthStencilState> dss = [d newDepthStencilStateWithDescriptor:dd];
    const NSUInteger S = 32;
    MTLTextureDescriptor *ctd = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:S height:S mipmapped:NO];
    ctd.textureType = MTLTextureType2DMultisample; ctd.sampleCount = 4; ctd.usage = MTLTextureUsageRenderTarget; ctd.storageMode = MTLStorageModePrivate;
    id<MTLTexture> msaa = [d newTextureWithDescriptor:ctd];
    if (!msaa) return mt_abort(@"MSAA colour texture creation failed (sampleCount=%lu)", (unsigned long)ctd.sampleCount);
    id<MTLTexture> resolve = r2_tex2d(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
    MTLTextureDescriptor *dtd = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatDepth32Float width:S height:S mipmapped:NO];
    dtd.textureType = MTLTextureType2DMultisample; dtd.sampleCount = 4; dtd.usage = MTLTextureUsageRenderTarget; dtd.storageMode = MTLStorageModePrivate;
    id<MTLTexture> depth = [d newTextureWithDescriptor:dtd];
    if (!depth) return mt_abort(@"MSAA depth texture creation failed");

    float farTri[3][4] = { {-1,-1,0.75f,1}, {3,-1,0.75f,1}, {-1,3,0.75f,1} };
    float nearRight[3][4] = { {0,-1,0.25f,1}, {3,-1,0.25f,1}, {0,3,0.25f,1} };
    float red[4] = {1,0,0,1}, green[4] = {0,1,0,1};
    MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
    p.colorAttachments[0].texture = msaa; p.colorAttachments[0].resolveTexture = resolve;
    p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionMultisampleResolve;
    p.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 1, 1);
    p.depthAttachment.texture = depth; p.depthAttachment.loadAction = MTLLoadActionClear; p.depthAttachment.storeAction = MTLStoreActionDontCare;
    p.depthAttachment.clearDepth = 1.0;
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
    [e setRenderPipelineState:ps]; [e setDepthStencilState:dss];
    [e setVertexBytes:farTri length:sizeof(farTri) atIndex:0]; [e setFragmentBytes:red length:sizeof(red) atIndex:0];
    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [e setVertexBytes:nearRight length:sizeof(nearRight) atIndex:0]; [e setFragmentBytes:green length:sizeof(green) atIndex:0];
    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [e endEncoding];
    if (!mt_commit(cb, @"MSAA depth pass")) return 1;
    NSUInteger bpr = 0; NSData *r = mt_tex_read(d, q, resolve, 0, 0, S, S, 4, &bpr);
    const uint8_t *l = mt_px(r, bpr, 8, 16, 4), *rt = mt_px(r, bpr, 24, 16, 4);
    mt_ck(l[0] >= 253 && l[1] <= 2 && l[2] <= 2, @"MSAA4+depth: left=%u,%u,%u,%u want red (far triangle)", l[0], l[1], l[2], l[3]);
    mt_ck(rt[1] >= 253 && rt[0] <= 2 && rt[2] <= 2, @"MSAA4+depth: right=%u,%u,%u,%u want green (near triangle)", rt[0], rt[1], rt[2], rt[3]);
    mt_info(@"4x MSAA + Depth32Float + MultisampleResolve: left red=%u,%u,%u right green=%u,%u,%u", l[0], l[1], l[2], rt[0], rt[1], rt[2]);
    return mt_done("render_msaa_depth");
}
MT_TEST(render_msaa_depth, 60);

// ------------------------------------------------------------------ 11. blend operations + write mask
static int t_render_blend_ops_mask(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = r2Src([NSString stringWithFormat:@"%s%@", kR2FullVS,
        @"fragment float4 fs(VOut in [[stage_in]], constant float4 &c [[buffer(0)]]) { return c; }\n"]);
    id<MTLLibrary> lib = mt_lib(src, @"blend_ops"); if (!lib) return 1;
    id<MTLFunction> vf = [lib newFunctionWithName:@"vs_full"];
    id<MTLFunction> ff = [lib newFunctionWithName:@"fs"];
    if (!vf || !ff) return mt_abort(@"blend functions missing");
    const MTLBlendOperation ops[4] = { MTLBlendOperationMin, MTLBlendOperationMax, MTLBlendOperationSubtract, MTLBlendOperationReverseSubtract };
    const char *names[4] = { "Min", "Max", "Subtract(src-dst)", "ReverseSubtract(dst-src)" };
    id<MTLRenderPipelineState> pss[4];
    for (int i = 0; i < 4; i++) {
        NSError *err = nil;
        MTLRenderPipelineDescriptor *rpd = [MTLRenderPipelineDescriptor new];
        rpd.vertexFunction = vf; rpd.fragmentFunction = ff; rpd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm;
        MTLRenderPipelineColorAttachmentDescriptor *ca = rpd.colorAttachments[0];
        ca.blendingEnabled = YES; ca.rgbBlendOperation = ops[i];
        ca.sourceRGBBlendFactor = MTLBlendFactorOne; ca.destinationRGBBlendFactor = MTLBlendFactorOne;
        ca.alphaBlendOperation = MTLBlendOperationAdd; ca.sourceAlphaBlendFactor = MTLBlendFactorOne; ca.destinationAlphaBlendFactor = MTLBlendFactorZero;
        pss[i] = [d newRenderPipelineStateWithDescriptor:rpd error:&err];
        if (!pss[i]) return mt_abort(@"blend pipeline %s failed: %s", names[i], err ? err.localizedDescription.UTF8String : "?");
    }
    // write-mask pipeline: blending off, only green channel written
    NSError *err = nil;
    MTLRenderPipelineDescriptor *wpd = [MTLRenderPipelineDescriptor new];
    wpd.vertexFunction = vf; wpd.fragmentFunction = ff; wpd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm;
    wpd.colorAttachments[0].writeMask = MTLColorWriteMaskGreen;
    id<MTLRenderPipelineState> psMask = [d newRenderPipelineStateWithDescriptor:wpd error:&err];
    if (!psMask) return mt_abort(@"write-mask pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?");

    const NSUInteger W = 80, H = 16, BAND = 16;
    id<MTLTexture> tex = r2_tex2d(d, MTLPixelFormatRGBA8Unorm, W, H, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
    MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
    p.colorAttachments[0].texture = tex; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
    p.colorAttachments[0].clearColor = MTLClearColorMake(0.5, 0.5, 0.5, 1.0);
    const float srcCol[5][4] = { {0.25f,0.25f,0.25f,1}, {0.75f,0.75f,0.75f,1}, {0.75f,0.75f,0.75f,1}, {0.75f,0.75f,0.75f,1}, {0.9f,0.25f,0.9f,0.0f} };
    const uint8_t want[5][4] = { {64,64,64,255}, {191,191,191,255}, {64,64,64,255}, {0,0,0,255}, {128,64,128,255} };
    const char *allNames[5] = { "Min", "Max", "Subtract", "ReverseSubtract", "WriteMask(Green)" };
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
    for (int i = 0; i < 5; i++) {
        [e setRenderPipelineState:(i < 4 ? pss[i] : psMask)];
        [e setScissorRect:(MTLScissorRect){i * BAND, 0, BAND, H}];
        [e setFragmentBytes:srcCol[i] length:sizeof(srcCol[i]) atIndex:0];
        [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    }
    [e endEncoding];
    if (!mt_commit(cb, @"blend ops + write mask")) return 1;
    NSUInteger bpr = 0; NSData *r = mt_tex_read(d, q, tex, 0, 0, W, H, 4, &bpr);
    for (int i = 0; i < 5; i++) {
        const uint8_t *c = mt_px(r, bpr, i * BAND + BAND / 2, H / 2, 4);
        BOOL ok = abs((int)c[0] - want[i][0]) <= 2 && abs((int)c[1] - want[i][1]) <= 2 && abs((int)c[2] - want[i][2]) <= 2 && abs((int)c[3] - want[i][3]) <= 2;
        mt_ck(ok, @"blend %s: got %u,%u,%u,%u want %u,%u,%u,%u", allNames[i], c[0], c[1], c[2], c[3], want[i][0], want[i][1], want[i][2], want[i][3]);
        if (ok) mt_info(@"blend %s: %u,%u,%u,%u OK", allNames[i], c[0], c[1], c[2], c[3]);
    }
    return mt_done("render_blend_ops_mask");
}
MT_TEST(render_blend_ops_mask, 60);

// ------------------------------------------------------------------ 12. load actions (Load / DontCare) for colour + depth
static int t_render_load_actions(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = r2Src(
        @"struct BOut { float4 pos [[position]]; };\n"
         "vertex BOut vs_pos(uint vid [[vertex_id]], constant float4 *pts [[buffer(0)]]) { BOut o; o.pos = pts[vid]; return o; }\n"
         "fragment float4 fs_col(BOut in [[stage_in]], constant float4 &c [[buffer(0)]]) { return c; }\n");
    id<MTLLibrary> lib = mt_lib(src, @"load_actions"); if (!lib) return 1;
    NSError *err = nil;
    MTLRenderPipelineDescriptor *rpd = [MTLRenderPipelineDescriptor new];
    rpd.vertexFunction = [lib newFunctionWithName:@"vs_pos"]; rpd.fragmentFunction = [lib newFunctionWithName:@"fs_col"];
    rpd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm; rpd.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float;
    id<MTLRenderPipelineState> ps = [d newRenderPipelineStateWithDescriptor:rpd error:&err];
    if (!ps) return mt_abort(@"load-action pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?");
    MTLDepthStencilDescriptor *dd = [MTLDepthStencilDescriptor new];
    dd.depthCompareFunction = MTLCompareFunctionLess; dd.depthWriteEnabled = YES;
    id<MTLDepthStencilState> dss = [d newDepthStencilStateWithDescriptor:dd];
    const NSUInteger S = 32;
    id<MTLTexture> color = r2_tex2d(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
    MTLTextureDescriptor *dtd = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatDepth32Float width:S height:S mipmapped:NO];
    dtd.usage = MTLTextureUsageRenderTarget; dtd.storageMode = MTLStorageModePrivate;
    id<MTLTexture> depth = [d newTextureWithDescriptor:dtd];
    if (!depth) return mt_abort(@"depth texture creation failed");
    float full[3][4] = { {-1,-1,0,1}, {3,-1,0,1}, {-1,3,0,1} };
    float mid[3][4] = { {-1,-1,0.25f,1}, {3,-1,0.25f,1}, {-1,3,0.25f,1} };
    float far[3][4] = { {-1,-1,0.75f,1}, {3,-1,0.75f,1}, {-1,3,0.75f,1} };
    float red[4] = {1,0,0,1}, green[4] = {0,1,0,1}, yellow[4] = {1,1,0,1};
    NSUInteger bpr = 0;

    // Pass 1: clear colour to blue, depth to 1.0; draw red at z=0.25; store both colour and depth.
    {
        MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
        p.colorAttachments[0].texture = color; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
        p.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 1, 1);
        p.depthAttachment.texture = depth; p.depthAttachment.loadAction = MTLLoadActionClear; p.depthAttachment.storeAction = MTLStoreActionStore;
        p.depthAttachment.clearDepth = 1.0;
        id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
        [e setRenderPipelineState:ps]; [e setDepthStencilState:dss];
        [e setVertexBytes:mid length:sizeof(mid) atIndex:0]; [e setFragmentBytes:red length:sizeof(red) atIndex:0];
        [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        [e endEncoding];
        if (!mt_commit(cb, @"load action pass1")) return 1;
    }
    // Pass 2: colour Load, depth Load. Draw yellow at z=0.75 -> depth test must reject it, red stays.
    {
        MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
        p.colorAttachments[0].texture = color; p.colorAttachments[0].loadAction = MTLLoadActionLoad; p.colorAttachments[0].storeAction = MTLStoreActionStore;
        p.depthAttachment.texture = depth; p.depthAttachment.loadAction = MTLLoadActionLoad; p.depthAttachment.storeAction = MTLStoreActionStore;
        id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
        [e setRenderPipelineState:ps]; [e setDepthStencilState:dss];
        [e setVertexBytes:far length:sizeof(far) atIndex:0]; [e setFragmentBytes:yellow length:sizeof(yellow) atIndex:0];
        [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        [e endEncoding];
        if (!mt_commit(cb, @"load action pass2 (depth reject)")) return 1;
        NSData *r = mt_tex_read(d, q, color, 0, 0, S, S, 4, &bpr);
        const uint8_t *c = mt_px(r, bpr, S / 2, S / 2, 4);
        mt_ck(c[0] >= 253 && c[1] <= 2 && c[2] <= 2, @"Load color+depth: far yellow draw after Load should be rejected; centre=%u,%u,%u,%u want red", c[0], c[1], c[2], c[3]);
    }
    // Pass 3: colour Load, depth Load; draw green at z=0.1 (closer) -> must pass and overwrite red. Depth was preserved by Load.
    {
        MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
        p.colorAttachments[0].texture = color; p.colorAttachments[0].loadAction = MTLLoadActionLoad; p.colorAttachments[0].storeAction = MTLStoreActionStore;
        p.depthAttachment.texture = depth; p.depthAttachment.loadAction = MTLLoadActionLoad; p.depthAttachment.storeAction = MTLStoreActionDontCare;
        id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
        [e setRenderPipelineState:ps]; [e setDepthStencilState:dss];
        float nearTri[3][4] = { {-1,-1,0.1f,1}, {3,-1,0.1f,1}, {-1,3,0.1f,1} };
        [e setVertexBytes:nearTri length:sizeof(nearTri) atIndex:0]; [e setFragmentBytes:green length:sizeof(green) atIndex:0];
        [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        [e endEncoding];
        if (!mt_commit(cb, @"load action pass3 (closer passes)")) return 1;
        NSData *r = mt_tex_read(d, q, color, 0, 0, S, S, 4, &bpr);
        const uint8_t *c = mt_px(r, bpr, S / 2, S / 2, 4);
        mt_ck(c[1] >= 253 && c[0] <= 2 && c[2] <= 2, @"Load color+depth: closer green draw should pass; centre=%u,%u,%u,%u want green", c[0], c[1], c[2], c[3]);
        if (c[1] >= 253 && c[0] <= 2 && c[2] <= 2) mt_info(@"colour Load preserved red, depth Load rejected z=0.75 and accepted z=0.1: green drawn");
    }
    // Pass 4: DontCare colour: skip loading previous content, draw yellow only on right half via scissor.
    {
        MTLRenderPipelineDescriptor *rpd2 = [rpd copy];
        rpd2.depthAttachmentPixelFormat = MTLPixelFormatInvalid;
        id<MTLRenderPipelineState> psColorOnly = [d newRenderPipelineStateWithDescriptor:rpd2 error:&err];
        if (!psColorOnly) return mt_abort(@"color-only pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?");
        id<MTLTexture> color2 = r2_tex2d(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
        MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
        p.colorAttachments[0].texture = color2; p.colorAttachments[0].loadAction = MTLLoadActionDontCare; p.colorAttachments[0].storeAction = MTLStoreActionStore;
        id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
        [e setRenderPipelineState:psColorOnly];
        [e setScissorRect:(MTLScissorRect){S / 2, 0, S / 2, S}];
        [e setVertexBytes:full length:sizeof(full) atIndex:0]; [e setFragmentBytes:yellow length:sizeof(yellow) atIndex:0];
        [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        [e endEncoding];
        if (!mt_commit(cb, @"load action DontCare")) return 1;
        NSData *r = mt_tex_read(d, q, color2, 0, 0, S, S, 4, &bpr);
        const uint8_t *c = mt_px(r, bpr, 3 * S / 4, S / 2, 4);
        mt_ck(c[0] >= 253 && c[1] >= 253 && c[2] <= 2, @"DontCare color: right-half draw=%u,%u,%u,%u want yellow (left undefined)", c[0], c[1], c[2], c[3]);
        if (c[0] >= 253 && c[1] >= 253 && c[2] <= 2) mt_info(@"colour DontCare: right half drawn yellow, no load/clear performed, no error");
    }
    return mt_done("render_load_actions");
}
MT_TEST(render_load_actions, 60);

// ------------------------------------------------------------------ 13. point size + triangle fill mode
static int t_render_point_size_fill_mode(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = r2Src([NSString stringWithFormat:@"%s%@", kR2FullVS,
        @"struct POut { float4 pos [[position]]; float size [[point_size]]; };\n"
         "vertex POut vs_point(uint vid [[vertex_id]], constant float2 &c [[buffer(0)]]) {\n"
         "    POut o; o.pos = float4(c.x, c.y, 0.0, 1.0); o.size = 8.0; return o;\n"
         "}\n"
         "fragment float4 fs_plain(constant float4 &c [[buffer(0)]]) { return c; }\n"
         "fragment float4 fs(VOut in [[stage_in]], constant float4 &c [[buffer(0)]]) { return c; }\n"]);
    id<MTLLibrary> lib = mt_lib(src, @"point_fill"); if (!lib) return 1;
    NSError *err = nil;
    id<MTLRenderPipelineState> psPoint = r2_rps_simple(d, lib, @"vs_point", @"fs_plain", MTLPixelFormatRGBA8Unorm, &err);
    if (!psPoint) return mt_abort(@"point pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?");
    id<MTLRenderPipelineState> psTri = r2_rps_simple(d, lib, @"vs_full", @"fs", MTLPixelFormatRGBA8Unorm, &err);
    if (!psTri) return mt_abort(@"fill pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?");
    const NSUInteger S = 32;
    float green[4] = {0,1,0,1}, red[4] = {1,0,0,1};

    // Point primitive with [[point_size]] = 8
    {
        id<MTLTexture> tex = r2_tex2d(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
        MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
        p.colorAttachments[0].texture = tex; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
        p.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 1, 1);
        float center[2] = {0.0f, 0.0f};
        id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
        [e setRenderPipelineState:psPoint]; [e setVertexBytes:center length:sizeof(center) atIndex:0];
        [e setFragmentBytes:green length:sizeof(green) atIndex:0];
        [e drawPrimitives:MTLPrimitiveTypePoint vertexStart:0 vertexCount:1];
        [e endEncoding];
        if (!mt_commit(cb, @"point_size")) return 1;
        NSUInteger bpr = 0; NSData *r = mt_tex_read(d, q, tex, 0, 0, S, S, 4, &bpr);
        NSUInteger cnt = 0;
        for (NSUInteger y = 0; y < S; y++) for (NSUInteger x = 0; x < S; x++) {
            const uint8_t *px = mt_px(r, bpr, x, y, 4);
            if (px[1] > 200 && px[0] < 50 && px[2] < 50) cnt++;
        }
        const uint8_t *c = mt_px(r, bpr, S / 2, S / 2, 4);
        mt_ck(c[1] > 200 && c[0] < 50, @"[[point_size]]=8: centre=%u,%u,%u,%u want green", c[0], c[1], c[2], c[3]);
        mt_ck(cnt >= 25 && cnt <= 121, @"[[point_size]]=8: covered %lu pixels (want roughly 64, acceptance 25..121)", (unsigned long)cnt);
        if (c[1] > 200 && c[0] < 50 && cnt >= 25 && cnt <= 121) mt_info(@"point primitive [[point_size]]=8: %lu green pixels centred on (16,16)", (unsigned long)cnt);
    }
    // Triangle fill mode Lines then Fill
    {
        id<MTLTexture> tex = r2_tex2d(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
        MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
        p.colorAttachments[0].texture = tex; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
        p.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 1, 1);
        id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
        [e setRenderPipelineState:psTri];
        [e setTriangleFillMode:MTLTriangleFillModeLines];
        [e setFragmentBytes:green length:sizeof(green) atIndex:0];
        [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        [e endEncoding];
        if (!mt_commit(cb, @"triangle fill mode lines")) return 1;
        NSUInteger bpr = 0; NSData *r = mt_tex_read(d, q, tex, 0, 0, S, S, 4, &bpr);
        NSUInteger linesN = 0;
        for (NSUInteger y = 0; y < S; y++) for (NSUInteger x = 0; x < S; x++) {
            const uint8_t *px = mt_px(r, bpr, x, y, 4);
            if (px[1] > 200 && px[0] < 50 && px[2] < 50) linesN++;
        }
        const uint8_t *c = mt_px(r, bpr, S / 2, S / 2, 4);
        mt_ck(linesN >= 10 && linesN <= 400, @"fill mode Lines: %lu green pixels (want only edge lines, 10..400 of 1024)", (unsigned long)linesN);
        mt_ck(c[2] > 200 && c[1] < 50, @"fill mode Lines: centre=%u,%u,%u,%u should still be background blue (triangle interior empty)", c[0], c[1], c[2], c[3]);
        if (linesN >= 10 && linesN <= 400) mt_info(@"fill mode Lines: %lu edge pixels, centre blue (%u,%u,%u)", (unsigned long)linesN, c[0], c[1], c[2]);
        // now switch back to Fill on the same encoder? new pass clears and draws red filled
        id<MTLTexture> tex2 = r2_tex2d(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
        MTLRenderPassDescriptor *p2 = [MTLRenderPassDescriptor renderPassDescriptor];
        p2.colorAttachments[0].texture = tex2; p2.colorAttachments[0].loadAction = MTLLoadActionClear; p2.colorAttachments[0].storeAction = MTLStoreActionStore;
        p2.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 1, 1);
        id<MTLCommandBuffer> cb2 = [q commandBuffer]; id<MTLRenderCommandEncoder> e2 = [cb2 renderCommandEncoderWithDescriptor:p2];
        [e2 setRenderPipelineState:psTri];
        [e2 setTriangleFillMode:MTLTriangleFillModeLines];   // set Lines first, then Fill: last call must win
        [e2 setTriangleFillMode:MTLTriangleFillModeFill];
        [e2 setFragmentBytes:red length:sizeof(red) atIndex:0];
        [e2 drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        [e2 endEncoding];
        if (!mt_commit(cb2, @"triangle fill mode fill")) return 1;
        NSData *r2 = mt_tex_read(d, q, tex2, 0, 0, S, S, 4, &bpr);
        const uint8_t *c2 = mt_px(r2, bpr, S / 2, S / 2, 4);
        NSUInteger redN = 0;
        for (NSUInteger i = 0; i < S * S; i++) { const uint8_t *px = mt_px(r2, bpr, i % S, i / S, 4); if (px[0] > 200 && px[1] < 50 && px[2] < 50) redN++; }
        mt_ck(c2[0] > 200 && c2[1] < 50 && c2[2] < 50 && redN == S * S, @"fill mode Fill: centre=%u,%u,%u and %lu/%lu red pixels", c2[0], c2[1], c2[2], (unsigned long)redN, (unsigned long)(S * S));
        if (redN == S * S) mt_info(@"fill mode Fill after Lines: full 1024/1024 pixels red (state change honoured)");
    }
    return mt_done("render_point_size_fill_mode");
}
MT_TEST(render_point_size_fill_mode, 60);

// ------------------------------------------------------------------ 14. depth clip mode + depth bias
static int t_render_depth_clip_bias(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = r2Src(
        @"struct BOut { float4 pos [[position]]; };\n"
         "vertex BOut vs_pos(uint vid [[vertex_id]], constant float4 *pts [[buffer(0)]]) { BOut o; o.pos = pts[vid]; return o; }\n"
         "fragment float4 fs_col(BOut in [[stage_in]], constant float4 &c [[buffer(0)]]) { return c; }\n");
    id<MTLLibrary> lib = mt_lib(src, @"depth_clip_bias"); if (!lib) return 1;
    const NSUInteger S = 32;
    NSUInteger bpr = 0;

    // ---- setDepthClipMode: z=1.5 triangle clipped in Clip mode, drawn in Clamp mode
    {
        NSError *err = nil;
        MTLRenderPipelineDescriptor *rpd = [MTLRenderPipelineDescriptor new];
        rpd.vertexFunction = [lib newFunctionWithName:@"vs_pos"]; rpd.fragmentFunction = [lib newFunctionWithName:@"fs_col"];
        rpd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm; rpd.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float;
        id<MTLRenderPipelineState> ps = [d newRenderPipelineStateWithDescriptor:rpd error:&err];
        if (!ps) return mt_abort(@"depth-clip pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?");
        MTLDepthStencilDescriptor *dd = [MTLDepthStencilDescriptor new];
        dd.depthCompareFunction = MTLCompareFunctionAlways; dd.depthWriteEnabled = NO;
        id<MTLDepthStencilState> dss = [d newDepthStencilStateWithDescriptor:dd];
        id<MTLTexture> color = r2_tex2d(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
        MTLTextureDescriptor *dtd = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatDepth32Float width:S height:S mipmapped:NO];
        dtd.usage = MTLTextureUsageRenderTarget; dtd.storageMode = MTLStorageModePrivate;
        id<MTLTexture> depth = [d newTextureWithDescriptor:dtd];
        float farZ[3][4] = { {-1,-1,1.5f,1}, {3,-1,1.5f,1}, {-1,3,1.5f,1} };
        float green[4] = {0,1,0,1};
        MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
        p.colorAttachments[0].texture = color; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
        p.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 1, 1);
        p.depthAttachment.texture = depth; p.depthAttachment.loadAction = MTLLoadActionClear; p.depthAttachment.storeAction = MTLStoreActionDontCare;
        p.depthAttachment.clearDepth = 1.0;
        id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
        [e setRenderPipelineState:ps]; [e setDepthStencilState:dss];
        [e setVertexBytes:farZ length:sizeof(farZ) atIndex:0]; [e setFragmentBytes:green length:sizeof(green) atIndex:0];
        // left half with default Clip mode -> must be clipped, left stays blue
        [e setDepthClipMode:MTLDepthClipModeClip];
        [e setScissorRect:(MTLScissorRect){0, 0, S / 2, S}];
        [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        // right half with Clamp mode -> z clamped to 1.0, depthCompare Always draws green
        [e setDepthClipMode:MTLDepthClipModeClamp];
        [e setScissorRect:(MTLScissorRect){S / 2, 0, S / 2, S}];
        [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        [e endEncoding];
        if (!mt_commit(cb, @"depth clip mode")) return 1;
        NSData *r = mt_tex_read(d, q, color, 0, 0, S, S, 4, &bpr);
        const uint8_t *l = mt_px(r, bpr, S / 4, S / 2, 4), *rt = mt_px(r, bpr, 3 * S / 4, S / 2, 4);
        mt_ck(l[2] > 200 && l[1] < 50, @"depth clip Clip mode (z=1.5): left=%u,%u,%u,%u should stay blue (clipped)", l[0], l[1], l[2], l[3]);
        mt_ck(rt[1] > 200 && rt[0] < 50 && rt[2] < 50, @"depth clip Clamp mode (z=1.5): right=%u,%u,%u,%u should be green (clamped & drawn)", rt[0], rt[1], rt[2], rt[3]);
        if (l[2] > 200 && l[1] < 50 && rt[1] > 200 && rt[0] < 50 && rt[2] < 50)
            mt_info(@"setDepthClipMode: z=1.5 clipped in Clip mode (left blue), drawn in Clamp mode (right green)");
    }

    // ---- depth bias: B at same z=0.5 as A but biased closer via clamp, and C un-biased fails Less
    {
        NSError *err = nil;
        MTLRenderPipelineDescriptor *rpd = [MTLRenderPipelineDescriptor new];
        rpd.vertexFunction = [lib newFunctionWithName:@"vs_pos"]; rpd.fragmentFunction = [lib newFunctionWithName:@"fs_col"];
        rpd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm; rpd.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float;
        id<MTLRenderPipelineState> ps = [d newRenderPipelineStateWithDescriptor:rpd error:&err];
        if (!ps) return mt_abort(@"depth-bias pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?");
        MTLDepthStencilDescriptor *dd = [MTLDepthStencilDescriptor new];
        dd.depthCompareFunction = MTLCompareFunctionLess; dd.depthWriteEnabled = YES;
        id<MTLDepthStencilState> dss = [d newDepthStencilStateWithDescriptor:dd];
        id<MTLTexture> color = r2_tex2d(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
        MTLTextureDescriptor *dtd = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatDepth32Float width:S height:S mipmapped:NO];
        dtd.usage = MTLTextureUsageRenderTarget; dtd.storageMode = MTLStorageModePrivate;
        id<MTLTexture> depth = [d newTextureWithDescriptor:dtd];
        float full[3][4] = { {-1,-1,0.5f,1}, {3,-1,0.5f,1}, {-1,3,0.5f,1} };
        float red[4] = {1,0,0,1}, green[4] = {0,1,0,1}, yellow[4] = {1,1,0,1};
        MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
        p.colorAttachments[0].texture = color; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
        p.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 1, 1);
        p.depthAttachment.texture = depth; p.depthAttachment.loadAction = MTLLoadActionClear; p.depthAttachment.storeAction = MTLStoreActionDontCare;
        p.depthAttachment.clearDepth = 1.0;
        id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
        [e setRenderPipelineState:ps]; [e setDepthStencilState:dss];
        [e setVertexBytes:full length:sizeof(full) atIndex:0];
        // A: red full-screen at z=0.5, no bias
        [e setDepthBias:0.0f slopeScale:0.0f clamp:0.0f];
        [e setFragmentBytes:red length:sizeof(red) atIndex:0];
        [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        // B: green right half at z=0.5 with negative bias clamped to -0.25 -> should pass Less
        [e setDepthBias:-1.0e7f slopeScale:0.0f clamp:0.25f];
        [e setScissorRect:(MTLScissorRect){S / 2, 0, S / 2, S}];
        [e setFragmentBytes:green length:sizeof(green) atIndex:0];
        [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        // C: yellow left half at z=0.5 with bias reset to zero -> equal depth must fail Less
        [e setDepthBias:0.0f slopeScale:0.0f clamp:0.0f];
        [e setScissorRect:(MTLScissorRect){0, 0, S / 2, S}];
        [e setFragmentBytes:yellow length:sizeof(yellow) atIndex:0];
        [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        [e endEncoding];
        if (!mt_commit(cb, @"depth bias")) return 1;
        NSData *r = mt_tex_read(d, q, color, 0, 0, S, S, 4, &bpr);
        const uint8_t *l = mt_px(r, bpr, S / 4, S / 2, 4), *rt = mt_px(r, bpr, 3 * S / 4, S / 2, 4);
        mt_ck(l[0] > 200 && l[1] < 50 && l[2] < 50, @"depth bias: left=%u,%u,%u,%u want red (A; C equal depth rejected)", l[0], l[1], l[2], l[3]);
        mt_ck(rt[1] > 200 && rt[0] < 50 && rt[2] < 50, @"depth bias: right=%u,%u,%u,%u want green (B biased closer by constant+clamp)", rt[0], rt[1], rt[2], rt[3]);
        if (l[0] > 200 && l[1] < 50 && l[2] < 50 && rt[1] > 200 && rt[0] < 50 && rt[2] < 50)
            mt_info(@"setDepthBias: constant -1e7/clamp 0.25 pushed B forward (right green); reset made C fail Less (left red)");
    }
    return mt_done("render_depth_clip_bias");
}
MT_TEST(render_depth_clip_bias, 60);

// ------------------------------------------------------------------ 15. tessellation (triangle, indexed triangle, quad)
static int t_render_tessellation(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = r2Src(
        @"struct ControlPoint { float4 position [[attribute(0)]]; };\n"
         "struct PatchIn { patch_control_point<ControlPoint> controlPoints; };\n"
         "struct VOut { float4 pos [[position]]; };\n"
         "kernel void tess_factors_tri(constant float2 &f [[buffer(0)]], device MTLTriangleTessellationFactorsHalf *out [[buffer(1)]]) {\n"
         "    out[0].edgeTessellationFactor[0] = f.x; out[0].edgeTessellationFactor[1] = f.x; out[0].edgeTessellationFactor[2] = f.x;\n"
         "    out[0].insideTessellationFactor = f.y;\n"
         "}\n"
         "kernel void tess_factors_quad(constant float2 &f [[buffer(0)]], device MTLQuadTessellationFactorsHalf *out [[buffer(1)]]) {\n"
         "    out[0].edgeTessellationFactor[0] = f.x; out[0].edgeTessellationFactor[1] = f.x;\n"
         "    out[0].edgeTessellationFactor[2] = f.x; out[0].edgeTessellationFactor[3] = f.x;\n"
         "    out[0].insideTessellationFactor[0] = f.y; out[0].insideTessellationFactor[1] = f.y;\n"
         "}\n"
         "[[patch(triangle, 3)]]\n"
         "vertex VOut tess_vertex_tri(PatchIn patchIn [[stage_in]], float3 pc [[position_in_patch]]) {\n"
         "    VOut o; o.pos = float4(pc.x * patchIn.controlPoints[0].position.xyz + pc.y * patchIn.controlPoints[1].position.xyz + pc.z * patchIn.controlPoints[2].position.xyz, 1.0);\n"
         "    return o;\n"
         "}\n"
         "[[patch(quad, 4)]]\n"
         "vertex VOut tess_vertex_quad(PatchIn patchIn [[stage_in]], float2 pc [[position_in_patch]]) {\n"
         "    VOut o;\n"
         "    float4 a = mix(patchIn.controlPoints[0].position, patchIn.controlPoints[1].position, pc.x);\n"
         "    float4 b = mix(patchIn.controlPoints[2].position, patchIn.controlPoints[3].position, pc.x);\n"
         "    o.pos = float4(mix(a, b, pc.y).xyz, 1.0);\n"
         "    return o;\n"
         "}\n"
         "fragment float4 fs_tess(VOut in [[stage_in]], constant float4 &c [[buffer(0)]]) { return c; }\n");
    id<MTLLibrary> lib = mt_lib(src, @"tessellation"); if (!lib) return 1;
    MTLVertexDescriptor *vd = [MTLVertexDescriptor vertexDescriptor];
    vd.attributes[0].format = MTLVertexFormatFloat4; vd.attributes[0].offset = 0; vd.attributes[0].bufferIndex = 0;
    vd.layouts[0].stride = 16; vd.layouts[0].stepFunction = MTLVertexStepFunctionPerPatchControlPoint;

    NSError *err = nil;
    MTLRenderPipelineDescriptor *rpd = [MTLRenderPipelineDescriptor new];
    rpd.vertexFunction = [lib newFunctionWithName:@"tess_vertex_tri"]; rpd.fragmentFunction = [lib newFunctionWithName:@"fs_tess"];
    rpd.vertexDescriptor = vd; rpd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm;
    rpd.maxTessellationFactor = 16; rpd.tessellationFactorFormat = MTLTessellationFactorFormatHalf;
    rpd.tessellationControlPointIndexType = MTLTessellationControlPointIndexTypeNone;
    rpd.tessellationFactorStepFunction = MTLTessellationFactorStepFunctionConstant;
    rpd.tessellationOutputWindingOrder = MTLWindingClockwise;
    rpd.tessellationPartitionMode = MTLTessellationPartitionModeFractionalEven;
    id<MTLRenderPipelineState> psTri = [d newRenderPipelineStateWithDescriptor:rpd error:&err];
    if (!psTri) return mt_abort(@"triangle tessellation pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?");

    MTLRenderPipelineDescriptor *rpi = [rpd copy];
    rpi.tessellationControlPointIndexType = MTLTessellationControlPointIndexTypeUInt16;
    id<MTLRenderPipelineState> psTriIdx = [d newRenderPipelineStateWithDescriptor:rpi error:&err];
    if (!psTriIdx) { mt_ck(NO, @"indexed triangle tessellation pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?"); }

    MTLRenderPipelineDescriptor *rpq = [rpd copy];
    rpq.vertexFunction = [lib newFunctionWithName:@"tess_vertex_quad"];
    id<MTLRenderPipelineState> psQuad = [d newRenderPipelineStateWithDescriptor:rpq error:&err];
    if (!psQuad) { mt_ck(NO, @"quad tessellation pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?"); }

    if (!psTriIdx || !psQuad) return mt_done("render_tessellation");

    // control points for a full-screen triangle and a full-screen quad
    float triCP[3][4] = { {-1,-1,0,1}, {3,-1,0,1}, {-1,3,0,1} };
    float quadCP[4][4] = { {-1,-1,0,1}, {3,-1,0,1}, {-1,3,0,1}, {3,3,0,1} };
    uint16_t triIdx[3] = { 0, 1, 2 };
    id<MTLBuffer> cpTri = [d newBufferWithBytes:triCP length:sizeof(triCP) options:MTLResourceStorageModeShared];
    id<MTLBuffer> cpQuad = [d newBufferWithBytes:quadCP length:sizeof(quadCP) options:MTLResourceStorageModeShared];
    id<MTLBuffer> idxBuf = [d newBufferWithBytes:triIdx length:sizeof(triIdx) options:MTLResourceStorageModeShared];
    MTLTriangleTessellationFactorsHalf tfTri;
    uint16_t edges[3] = { 2, 2, 2 }; memcpy(tfTri.edgeTessellationFactor, edges, sizeof(edges)); tfTri.insideTessellationFactor = 2;
    MTLQuadTessellationFactorsHalf tfQuad;
    for (int i = 0; i < 4; i++) tfQuad.edgeTessellationFactor[i] = 2;
    tfQuad.insideTessellationFactor[0] = 2; tfQuad.insideTessellationFactor[1] = 2;
    id<MTLBuffer> facTri = [d newBufferWithBytes:&tfTri length:sizeof(tfTri) options:MTLResourceStorageModeShared];
    id<MTLBuffer> facQuad = [d newBufferWithBytes:&tfQuad length:sizeof(tfQuad) options:MTLResourceStorageModeShared];
    id<MTLBuffer> facTriKernel = [d newBufferWithLength:64 options:MTLResourceStorageModeShared];
    id<MTLBuffer> facQuadKernel = [d newBufferWithLength:64 options:MTLResourceStorageModeShared];

    // Run the factor kernels into the buffers (to also exercise the kernel path), then render:
    //   left third  = non-indexed triangle patch  (green)
    //   middle third = quad patch                 (yellow)
    //   right third = indexed triangle patch      (cyan)
    const NSUInteger W = 48, H = 16, BAND = W / 3;
    id<MTLTexture> rt = r2_tex2d(d, MTLPixelFormatRGBA8Unorm, W, H, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
    MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
    p.colorAttachments[0].texture = rt; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
    p.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 1, 1);

    id<MTLCommandBuffer> cb = [q commandBuffer];
    NSError *cerr = nil;
    id<MTLComputePipelineState> cpt = [d newComputePipelineStateWithFunction:[lib newFunctionWithName:@"tess_factors_tri"] error:&cerr];
    id<MTLComputePipelineState> cpq = [d newComputePipelineStateWithFunction:[lib newFunctionWithName:@"tess_factors_quad"] error:&cerr];
    if (cpt && cpq) {
        float f[2] = { 2.0f, 2.0f };
        id<MTLComputeCommandEncoder> ce = [cb computeCommandEncoder];
        [ce setComputePipelineState:cpt]; [ce setBytes:f length:sizeof(f) atIndex:0]; [ce setBuffer:facTriKernel offset:0 atIndex:1];
        [ce dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)];
        [ce setComputePipelineState:cpq]; [ce setBytes:f length:sizeof(f) atIndex:0]; [ce setBuffer:facQuadKernel offset:0 atIndex:1];
        [ce dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)];
        [ce endEncoding];
    }
    id<MTLBuffer> facTriUse = (cpt ? facTriKernel : facTri);
    id<MTLBuffer> facQuadUse = (cpq ? facQuadKernel : facQuad);
    float green[4] = {0,1,0,1}, yellow[4] = {1,1,0,1}, cyan[4] = {0,1,1,1};

    id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
    // triangle patch (non-indexed)
    [e setRenderPipelineState:psTri];
    [e setScissorRect:(MTLScissorRect){0, 0, BAND, H}];
    [e setVertexBuffer:cpTri offset:0 atIndex:0];
    [e setTessellationFactorBuffer:facTriUse offset:0 instanceStride:0];
    [e setFragmentBytes:green length:sizeof(green) atIndex:0];
    [e drawPatches:3 patchStart:0 patchCount:1 patchIndexBuffer:nil patchIndexBufferOffset:0 instanceCount:1 baseInstance:0];
    // quad patch
    [e setRenderPipelineState:psQuad];
    [e setScissorRect:(MTLScissorRect){BAND, 0, BAND, H}];
    [e setVertexBuffer:cpQuad offset:0 atIndex:0];
    [e setTessellationFactorBuffer:facQuadUse offset:0 instanceStride:0];
    [e setFragmentBytes:yellow length:sizeof(yellow) atIndex:0];
    [e drawPatches:4 patchStart:0 patchCount:1 patchIndexBuffer:nil patchIndexBufferOffset:0 instanceCount:1 baseInstance:0];
    // triangle patch (indexed control points)
    [e setRenderPipelineState:psTriIdx];
    [e setScissorRect:(MTLScissorRect){2 * BAND, 0, BAND, H}];
    [e setVertexBuffer:cpTri offset:0 atIndex:0];
    [e setTessellationFactorBuffer:facTriUse offset:0 instanceStride:0];
    [e setFragmentBytes:cyan length:sizeof(cyan) atIndex:0];
    [e drawIndexedPatches:3 patchStart:0 patchCount:1 patchIndexBuffer:nil patchIndexBufferOffset:0
        controlPointIndexBuffer:idxBuf controlPointIndexBufferOffset:0 instanceCount:1 baseInstance:0];
    [e endEncoding];
    if (!mt_commit(cb, @"tessellation patches")) return 1;
    NSData *r = NULL; NSUInteger bpr = 0; r = mt_tex_read(d, q, rt, 0, 0, W, H, 4, &bpr);
    // sample well inside each band at vertical centre
    const uint8_t *c0 = mt_px(r, bpr, BAND / 2, H / 2, 4), *c1 = mt_px(r, bpr, BAND + BAND / 2, H / 2, 4), *c2 = mt_px(r, bpr, 2 * BAND + BAND / 2, H / 2, 4);
    mt_ck(c0[1] > 200 && c0[0] < 50 && c0[2] < 50, @"tess triangle patch: centre of band=%u,%u,%u,%u want green", c0[0], c0[1], c0[2], c0[3]);
    mt_ck(c1[0] > 200 && c1[1] > 200 && c1[2] < 50, @"tess quad patch: centre of band=%u,%u,%u,%u want yellow", c1[0], c1[1], c1[2], c1[3]);
    mt_ck(c2[1] > 200 && c2[2] > 200 && c2[0] < 50, @"tess indexed triangle patch: centre of band=%u,%u,%u,%u want cyan", c2[0], c2[1], c2[2], c2[3]);
    NSUInteger gN = 0, yN = 0, cN = 0;
    for (NSUInteger y = 0; y < H; y++) for (NSUInteger x = 0; x < W; x++) {
        const uint8_t *px = mt_px(r, bpr, x, y, 4);
        if (px[1] > 200 && px[0] < 50 && px[2] < 50) gN++;
        else if (px[0] > 200 && px[1] >200 && px[2] < 50) yN++;
        else if (px[1] > 200 && px[2] > 200 && px[0] < 50) cN++;
    }
    mt_info(@"tessellation: tri(kernel factors)=%lu px green, quad=%lu px yellow, indexed tri=%lu px cyan (of %lu total; bands %lu px each)",
            (unsigned long)gN, (unsigned long)yN, (unsigned long)cN, (unsigned long)(W * H), (unsigned long)(BAND * H));
    return mt_done("render_tessellation");
}
MT_TEST(render_tessellation, 90);

// ------------------------------------------------------------------ 16. framebuffer fetch (programmable blending)
static int t_render_framebuffer_fetch(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = r2Src([NSString stringWithFormat:@"%s%@", kR2FullVS,
        @"fragment float4 fs_fetch(VOut in [[stage_in]], float4 cur [[color(0)]]) {\n"
         "    return float4(cur.r, cur.g, 1.0 - cur.b, 1.0);\n"
         "}\n"]);
    NSError *err = nil;
    MTLCompileOptions *co = [MTLCompileOptions new];
    id<MTLLibrary> lib = [d newLibraryWithSource:src options:co error:&err];
    if (!lib) return mt_skip(@"fragment [[color(0)]] input (framebuffer fetch) rejected by compiler: %s", err ? err.localizedDescription.UTF8String : "?");
    id<MTLFunction> ff = [lib newFunctionWithName:@"fs_fetch"];
    if (!ff) return mt_skip(@"fs_fetch function missing");
    MTLRenderPipelineDescriptor *rpd = [MTLRenderPipelineDescriptor new];
    rpd.vertexFunction = [lib newFunctionWithName:@"vs_full"]; rpd.fragmentFunction = ff;
    rpd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm;
    id<MTLRenderPipelineState> ps = [d newRenderPipelineStateWithDescriptor:rpd error:&err];
    if (!ps) return mt_skip(@"framebuffer fetch pipeline rejected ([[color(0)]] not supported): %s", err ? err.localizedDescription.UTF8String : "?");
    const NSUInteger S = 16;
    id<MTLTexture> tex = r2_tex2d(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
    // pass 1: clear to red; pass 2: Load + fetch-read the red, output (r, g, 1-b, 1) = magenta (255,0,255,255)
    id<MTLCommandBuffer> cb = [q commandBuffer];
    MTLRenderPassDescriptor *p1 = [MTLRenderPassDescriptor renderPassDescriptor];
    p1.colorAttachments[0].texture = tex; p1.colorAttachments[0].loadAction = MTLLoadActionClear; p1.colorAttachments[0].storeAction = MTLStoreActionStore;
    p1.colorAttachments[0].clearColor = MTLClearColorMake(1, 0, 0, 1);
    id<MTLRenderCommandEncoder> e1 = [cb renderCommandEncoderWithDescriptor:p1];
    [e1 endEncoding];
    MTLRenderPassDescriptor *p2 = [MTLRenderPassDescriptor renderPassDescriptor];
    p2.colorAttachments[0].texture = tex; p2.colorAttachments[0].loadAction = MTLLoadActionLoad; p2.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLRenderCommandEncoder> e2 = [cb renderCommandEncoderWithDescriptor:p2];
    [e2 setRenderPipelineState:ps];
    [e2 drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [e2 endEncoding];
    if (!mt_commit(cb, @"framebuffer fetch")) return 1;
    NSUInteger bpr = 0; NSData *r = mt_tex_read(d, q, tex, 0, 0, S, S, 4, &bpr);
    const uint8_t *c = mt_px(r, bpr, S / 2, S / 2, 4);
    mt_ck(c[0] > 250 && c[1] < 5 && c[2] > 250 && c[3] > 250, @"framebuffer fetch: clear red -> fetch (r,g,1-b) should be magenta; got %u,%u,%u,%u", c[0], c[1], c[2], c[3]);
    if (c[0] > 250 && c[1] < 5 && c[2] > 250) mt_info(@"framebuffer fetch [[color(0)]]: read cleared red (1,0,0,1) and wrote (1,0,1,1) magenta: %u,%u,%u,%u", c[0], c[1], c[2], c[3]);
    return mt_done("render_framebuffer_fetch");
}
MT_TEST(render_framebuffer_fetch, 60);
