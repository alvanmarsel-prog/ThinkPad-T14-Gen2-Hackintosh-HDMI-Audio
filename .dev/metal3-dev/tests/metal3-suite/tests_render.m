// tests_render.m — phase-6 render pipeline tests, part 1: formats, vertex input, blending,
// depth/stencil, MSAA, samplers, mipmaps, scissor/viewport, instancing, culling, primitives.
#import "mt.h"
#import <string.h>
#import <math.h>

static NSString *rHdr(void) {
    return @"#include <metal_stdlib>\nusing namespace metal;\n";
}
static NSString *rSrc(NSString *body) { return [rHdr() stringByAppendingString:body]; }

static const char *kFullVS =
    "struct VOut { float4 pos [[position]]; float2 uv; };\n"
    "vertex VOut vs_full(uint vid [[vertex_id]]) {\n"
    "    float2 p[3] = { float2(-1.0, -1.0), float2(3.0, -1.0), float2(-1.0, 3.0) };\n"
    "    VOut o; o.pos = float4(p[vid], 0.0, 1.0); o.uv = p[vid] * 0.5 + 0.5; return o;\n"
    "}\n";

static id<MTLTexture> mk_tex2d(id<MTLDevice> d, MTLPixelFormat pf, NSUInteger w, NSUInteger h,
                               MTLTextureUsage usage, MTLStorageMode sm) {
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:pf width:w height:h mipmapped:NO];
    td.usage = usage; td.storageMode = sm;
    return [d newTextureWithDescriptor:td];
}

static id<MTLRenderPipelineState> mk_simple_rps(id<MTLDevice> d, id<MTLLibrary> lib, NSString *vs, NSString *fs,
                                                MTLPixelFormat pf, NSError **err) {
    MTLRenderPipelineDescriptor *rpd = [MTLRenderPipelineDescriptor new];
    rpd.vertexFunction = [lib newFunctionWithName:vs];
    rpd.fragmentFunction = [lib newFunctionWithName:fs];
    rpd.colorAttachments[0].pixelFormat = pf;
    return [d newRenderPipelineStateWithDescriptor:rpd error:err];
}

static void check_rgba8_pattern(NSData *data, NSUInteger bpr, NSUInteger w, NSUInteger h, const uint8_t want[4], int tol, const char *what) {
    if (!data) return;
    NSUInteger bad = 0, first = 0;
    for (NSUInteger y = 0; y < h; y++) for (NSUInteger x = 0; x < w; x++) {
        const uint8_t *p = mt_px(data, bpr, x, y, 4);
        for (int c = 0; c < 4; c++) {
            int diff = (int)p[c] - (int)want[c]; if (diff < 0) diff = -diff;
            if (diff > tol) { if (!bad) first = y * w + x; bad++; break; }
        }
    }
    mt_ck(bad == 0, @"%s: %lu of %lux%lu pixels differ from %u,%u,%u,%u (first idx %lu)", what, (unsigned long)bad, (unsigned long)w, (unsigned long)h,
          want[0], want[1], want[2], want[3], (unsigned long)first);
}

// ------------------------------------------------------------------ 1. clear across pixel formats
static int t_render_clear_pixel_formats(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    const NSUInteger S = 8;

    // RGBA8Unorm: (1, 0.5, 0, 1) -> 255,128,0,255
    {
        id<MTLTexture> t = mk_tex2d(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
        if (!t) return mt_abort(@"RGBA8Unorm render target alloc failed");
        MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
        p.colorAttachments[0].texture = t; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
        p.colorAttachments[0].clearColor = MTLClearColorMake(1.0, 0.5, 0.0, 1.0);
        id<MTLCommandBuffer> cb = [q commandBuffer]; [[cb renderCommandEncoderWithDescriptor:p] endEncoding];
        if (!mt_commit(cb, @"clear RGBA8Unorm")) return 1;
        NSUInteger bpr = 0; NSData *r = mt_tex_read(d, q, t, 0, 0, S, S, 4, &bpr);
        const uint8_t want[4] = {255, 128, 0, 255}; check_rgba8_pattern(r, bpr, S, S, want, 1, "RGBA8Unorm clear");
        const uint8_t *px = mt_px(r, bpr, 4, 4, 4); mt_info(@"RGBA8Unorm clear center = %u,%u,%u,%u", px[0], px[1], px[2], px[3]);
    }
    // BGRA8Unorm: (0.25, 0.5, 1, 0.75) -> memory bytes B=255,G=128,R=64,A=191
    {
        id<MTLTexture> t = mk_tex2d(d, MTLPixelFormatBGRA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
        if (!t) return mt_abort(@"BGRA8Unorm render target alloc failed");
        MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
        p.colorAttachments[0].texture = t; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
        p.colorAttachments[0].clearColor = MTLClearColorMake(0.25, 0.5, 1.0, 0.75);
        id<MTLCommandBuffer> cb = [q commandBuffer]; [[cb renderCommandEncoderWithDescriptor:p] endEncoding];
        if (!mt_commit(cb, @"clear BGRA8Unorm")) return 1;
        NSUInteger bpr = 0; NSData *r = mt_tex_read(d, q, t, 0, 0, S, S, 4, &bpr);
        const uint8_t want[4] = {255, 128, 64, 191}; check_rgba8_pattern(r, bpr, S, S, want, 1, "BGRA8Unorm clear");
        const uint8_t *px = mt_px(r, bpr, 4, 4, 4); mt_info(@"BGRA8Unorm clear bytes = %u,%u,%u,%u (B,G,R,A)", px[0], px[1], px[2], px[3]);
    }
    // R8Unorm: (0.5,0,0,1) -> byte 128
    {
        id<MTLTexture> t = mk_tex2d(d, MTLPixelFormatR8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
        if (!t) return mt_abort(@"R8Unorm render target alloc failed");
        MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
        p.colorAttachments[0].texture = t; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
        p.colorAttachments[0].clearColor = MTLClearColorMake(0.5, 0.0, 0.0, 1.0);
        id<MTLCommandBuffer> cb = [q commandBuffer]; [[cb renderCommandEncoderWithDescriptor:p] endEncoding];
        if (!mt_commit(cb, @"clear R8Unorm")) return 1;
        NSUInteger bpr = 0; NSData *r = mt_tex_read(d, q, t, 0, 0, S, S, 1, &bpr);
        NSUInteger wrong = 0; int last = -1;
        for (NSUInteger y = 0; y < S; y++) for (NSUInteger x = 0; x < S; x++) { int v = mt_px(r, bpr, x, y, 1)[0]; last = v; if (abs(v - 128) > 1) wrong++; }
        mt_ck(wrong == 0, @"R8Unorm clear: %lu pixels wrong (center=%d want 128)", (unsigned long)wrong, last);
        mt_info(@"R8Unorm clear byte = %d (want 128)", last);
    }
    // RG16Unorm: (0.25, 0.75) -> two little-endian uint16 channels: 16384 (0x4000) and 49151 (0xBFFF)
    {
        id<MTLTexture> t = mk_tex2d(d, MTLPixelFormatRG16Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
        if (!t) { mt_info(@"RG16Unorm render target not created - skipped subcase"); }
        else {
            MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
            p.colorAttachments[0].texture = t; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
            p.colorAttachments[0].clearColor = MTLClearColorMake(0.25, 0.75, 0.0, 1.0);
            id<MTLCommandBuffer> cb = [q commandBuffer]; [[cb renderCommandEncoderWithDescriptor:p] endEncoding];
            if (!mt_commit(cb, @"clear RG16Unorm")) return 1;
            NSUInteger bpr = 0; NSData *r = mt_tex_read(d, q, t, 0, 0, S, S, 4, &bpr);
            NSUInteger wrong = 0; uint16_t cr = 0, cg = 0;
            for (NSUInteger y = 0; y < S; y++) for (NSUInteger x = 0; x < S; x++) {
                const uint16_t *px = (const uint16_t *)mt_px(r, bpr, x, y, 4);
                if (x == 4 && y == 4) { cr = px[0]; cg = px[1]; }
                if (abs((int)px[0] - 16384) > 2 || abs((int)px[1] - 49151) > 2) wrong++;
            }
            mt_ck(wrong == 0, @"RG16Unorm clear: %lu pixels wrong (center=%u,%u want 16384,49151)", (unsigned long)wrong, cr, cg);
            mt_info(@"RG16Unorm clear center u16 = %u,%u (want 16384,49151)", cr, cg);
        }
    }
    // RGBA16Float: (1, 0.5, 0.25, 1)
    {
        id<MTLTexture> t = mk_tex2d(d, MTLPixelFormatRGBA16Float, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
        if (!t) return mt_abort(@"RGBA16Float render target alloc failed");
        MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
        p.colorAttachments[0].texture = t; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
        p.colorAttachments[0].clearColor = MTLClearColorMake(1.0, 0.5, 0.25, 1.0);
        id<MTLCommandBuffer> cb = [q commandBuffer]; [[cb renderCommandEncoderWithDescriptor:p] endEncoding];
        if (!mt_commit(cb, @"clear RGBA16Float")) return 1;
        NSUInteger bpr = 0; NSData *r = mt_tex_read(d, q, t, 0, 0, S, S, 8, &bpr);
        NSUInteger wrong = 0; float cv[4] = {0,0,0,0};
        for (NSUInteger y = 0; y < S; y++) for (NSUInteger x = 0; x < S; x++) {
            const uint16_t *h = (const uint16_t *)mt_px(r, bpr, x, y, 8);
            float v[4]; for (int k = 0; k < 4; k++) v[k] = mt_half_to_float(h[k]);
            if (x == 4 && y == 4) for (int k = 0; k < 4; k++) cv[k] = v[k];
            if (fabsf(v[0] - 1.0f) > 1e-3f || fabsf(v[1] - 0.5f) > 1e-3f || fabsf(v[2] - 0.25f) > 1e-3f || fabsf(v[3] - 1.0f) > 1e-3f) wrong++;
        }
        mt_ck(wrong == 0, @"RGBA16Float clear: %lu pixels wrong (center %.4f %.4f %.4f %.4f want 1 .5 .25 1)", (unsigned long)wrong, cv[0], cv[1], cv[2], cv[3]);
        mt_info(@"RGBA16Float clear center = %.4f %.4f %.4f %.4f", cv[0], cv[1], cv[2], cv[3]);
    }
    // RGBA32Float: (0.3, 0.6, 0.9, 1.0)
    {
        id<MTLTexture> t = mk_tex2d(d, MTLPixelFormatRGBA32Float, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
        if (!t) return mt_abort(@"RGBA32Float render target alloc failed");
        MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
        p.colorAttachments[0].texture = t; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
        p.colorAttachments[0].clearColor = MTLClearColorMake(0.3, 0.6, 0.9, 1.0);
        id<MTLCommandBuffer> cb = [q commandBuffer]; [[cb renderCommandEncoderWithDescriptor:p] endEncoding];
        if (!mt_commit(cb, @"clear RGBA32Float")) return 1;
        NSUInteger bpr = 0; NSData *r = mt_tex_read(d, q, t, 0, 0, S, S, 16, &bpr);
        NSUInteger wrong = 0; float cv[4] = {0,0,0,0};
        for (NSUInteger y = 0; y < S; y++) for (NSUInteger x = 0; x < S; x++) {
            const float *f = (const float *)mt_px(r, bpr, x, y, 16);
            if (x == 4 && y == 4) for (int k = 0; k < 4; k++) cv[k] = f[k];
            if (fabsf(f[0] - 0.3f) > 1e-5f || fabsf(f[1] - 0.6f) > 1e-5f || fabsf(f[2] - 0.9f) > 1e-5f || fabsf(f[3] - 1.0f) > 1e-5f) wrong++;
        }
        mt_ck(wrong == 0, @"RGBA32Float clear: %lu pixels wrong (center %.5f %.5f %.5f %.5f)", (unsigned long)wrong, cv[0], cv[1], cv[2], cv[3]);
        mt_info(@"RGBA32Float clear center = %.5f %.5f %.5f %.5f", cv[0], cv[1], cv[2], cv[3]);
    }
    mt_info(@"cleared formats: RGBA8Unorm, BGRA8Unorm, R8Unorm, RG16Unorm, RGBA16Float, RGBA32Float");
    return mt_done("render_clear_pixel_formats");
}
MT_TEST(render_clear_pixel_formats, 60);

// ------------------------------------------------------------------ 2. vertex buffer + stage_in + indexed UInt16/UInt32 + baseVertex
typedef struct { float x, y, r, g, b, a; } RVertex;
static int t_render_vbo_stage_in_indexed_basevertex(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = rSrc(@"struct VIn { float2 pos [[attribute(0)]]; float4 col [[attribute(1)]]; };\n"
        "struct VOut { float4 pos [[position]]; float4 col; };\n"
        "vertex VOut vs(VIn in [[stage_in]]) { VOut o; o.pos = float4(in.pos, 0.0, 1.0); o.col = in.col; return o; }\n"
        "fragment float4 fs(VOut in [[stage_in]]) { return in.col; }\n");
    id<MTLLibrary> lib = mt_lib(src, @"vbo_indexed"); if (!lib) return 1;
    MTLVertexDescriptor *vd = [MTLVertexDescriptor vertexDescriptor];
    vd.attributes[0].format = MTLVertexFormatFloat2; vd.attributes[0].offset = 0; vd.attributes[0].bufferIndex = 0;
    vd.attributes[1].format = MTLVertexFormatFloat4; vd.attributes[1].offset = 8; vd.attributes[1].bufferIndex = 0;
    vd.layouts[0].stride = sizeof(RVertex); vd.layouts[0].stepFunction = MTLVertexStepFunctionPerVertex; vd.layouts[0].stepRate = 1;
    MTLRenderPipelineDescriptor *rpd = [MTLRenderPipelineDescriptor new];
    rpd.vertexFunction = [lib newFunctionWithName:@"vs"]; rpd.fragmentFunction = [lib newFunctionWithName:@"fs"];
    rpd.vertexDescriptor = vd; rpd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm;
    NSError *err = nil; id<MTLRenderPipelineState> ps = [d newRenderPipelineStateWithDescriptor:rpd error:&err];
    if (!ps) return mt_abort(@"render pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?");

    // 4 dummy vertices, then the real quad at index 4..7. Left vertices red, right vertices green.
    RVertex verts[8]; memset(verts, 0, sizeof(verts));
    verts[4] = (RVertex){-1, -1, 1, 0, 0, 1}; verts[5] = (RVertex){ 1, -1, 0, 1, 0, 1};
    verts[6] = (RVertex){ 1,  1, 0, 1, 0, 1}; verts[7] = (RVertex){-1,  1, 1, 0, 0, 1};
    id<MTLBuffer> vb = [d newBufferWithBytes:verts length:sizeof(verts) options:MTLResourceStorageModeShared];
    uint16_t idx16[6] = {0, 1, 2, 2, 3, 0};
    uint32_t idx32[6] = {0, 1, 2, 2, 3, 0};
    id<MTLBuffer> ib16 = [d newBufferWithBytes:idx16 length:sizeof(idx16) options:MTLResourceStorageModeShared];
    id<MTLBuffer> ib32 = [d newBufferWithBytes:idx32 length:sizeof(idx32) options:MTLResourceStorageModeShared];
    const NSUInteger S = 32;
    for (int use32 = 0; use32 < 2; use32++) {
        id<MTLTexture> tex = mk_tex2d(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
        MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
        p.colorAttachments[0].texture = tex; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
        p.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 1, 1);
        id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
        [e setRenderPipelineState:ps]; [e setVertexBuffer:vb offset:0 atIndex:0];
        [e drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:6 indexType:(use32 ? MTLIndexTypeUInt32 : MTLIndexTypeUInt16)
                      indexBuffer:(use32 ? ib32 : ib16) indexBufferOffset:0 instanceCount:1 baseVertex:4 baseInstance:0];
        [e endEncoding];
        if (!mt_commit(cb, use32 ? @"VBO UInt32 indexed baseVertex" : @"VBO UInt16 indexed baseVertex")) return 1;
        NSUInteger bpr = 0; NSData *r = mt_tex_read(d, q, tex, 0, 0, S, S, 4, &bpr);
        const uint8_t *c = mt_px(r, bpr, 16, 16, 4), *l = mt_px(r, bpr, 2, 16, 4), *rt = mt_px(r, bpr, 29, 16, 4);
        // Pixel centers at x=16.5/32 and 2.5/32: interpolation gives ~124,131 at center and ~235,20 at the edges.
        mt_ck(abs((int)c[0] - 124) <= 4 && abs((int)c[1] - 131) <= 4 && c[2] == 0 && c[3] == 255,
              @"%@: center = %u,%u,%u,%u want ~124,131,0,255", use32 ? @"UInt32" : @"UInt16", c[0], c[1], c[2], c[3]);
        mt_ck(l[0] > 225 && l[1] < 30 && rt[0] < 30 && rt[1] > 225,
              @"%@: left=%u,%u,%u right=%u,%u,%u (want red left, green right)", use32 ? @"UInt32" : @"UInt16", l[0], l[1], l[2], rt[0], rt[1], rt[2]);
        mt_info(@"%s indexed baseVertex=4: center=%u,%u,%u,%u left=%u,%u,%u right=%u,%u,%u", use32 ? "UInt32" : "UInt16",
                c[0], c[1], c[2], c[3], l[0], l[1], l[2], rt[0], rt[1], rt[2]);
    }
    return mt_done("render_vbo_stage_in_indexed_basevertex");
}
MT_TEST(render_vbo_stage_in_indexed_basevertex, 45);

// ------------------------------------------------------------------ 3. MRT + alpha blending
static int t_render_mrt_alpha_blend(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = rSrc([NSString stringWithFormat:@"%s"
        "struct FOut { float4 c0 [[color(0)]]; float4 c1 [[color(1)]]; };\n"
        "fragment FOut fs(VOut in [[stage_in]], constant float4 &c0 [[buffer(0)]], constant float4 &c1 [[buffer(1)]]) {\n"
        "    FOut o; o.c0 = c0; o.c1 = c1; return o;\n"
        "}\n", kFullVS]);
    id<MTLLibrary> lib = mt_lib(src, @"mrt_blend"); if (!lib) return 1;
    MTLRenderPipelineDescriptor *rpd = [MTLRenderPipelineDescriptor new];
    rpd.vertexFunction = [lib newFunctionWithName:@"vs_full"]; rpd.fragmentFunction = [lib newFunctionWithName:@"fs"];
    rpd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm;
    rpd.colorAttachments[0].blendingEnabled = YES;
    rpd.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorSourceAlpha;
    rpd.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
    rpd.colorAttachments[0].rgbBlendOperation = MTLBlendOperationAdd;
    rpd.colorAttachments[0].sourceAlphaBlendFactor = MTLBlendFactorOne;
    rpd.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
    rpd.colorAttachments[0].alphaBlendOperation = MTLBlendOperationAdd;
    rpd.colorAttachments[1].pixelFormat = MTLPixelFormatRGBA8Unorm;
    rpd.colorAttachments[1].blendingEnabled = NO;
    NSError *err = nil; id<MTLRenderPipelineState> ps = [d newRenderPipelineStateWithDescriptor:rpd error:&err];
    if (!ps) return mt_abort(@"MRT pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?");
    const NSUInteger S = 16;
    id<MTLTexture> t0 = mk_tex2d(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
    id<MTLTexture> t1 = mk_tex2d(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
    MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
    p.colorAttachments[0].texture = t0; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
    p.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 1, 1);
    p.colorAttachments[1].texture = t1; p.colorAttachments[1].loadAction = MTLLoadActionClear; p.colorAttachments[1].storeAction = MTLStoreActionStore;
    p.colorAttachments[1].clearColor = MTLClearColorMake(1, 1, 0, 1);
    float c0[4] = {1, 0, 0, 0.5f}, c1[4] = {0, 1, 0, 1};
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
    [e setRenderPipelineState:ps]; [e setFragmentBytes:c0 length:sizeof(c0) atIndex:0]; [e setFragmentBytes:c1 length:sizeof(c1) atIndex:1];
    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [e endEncoding];
    if (!mt_commit(cb, @"MRT blend")) return 1;
    NSUInteger bpr0 = 0, bpr1 = 0;
    NSData *r0 = mt_tex_read(d, q, t0, 0, 0, S, S, 4, &bpr0), *r1 = mt_tex_read(d, q, t1, 0, 0, S, S, 4, &bpr1);
    const uint8_t *a = mt_px(r0, bpr0, 8, 8, 4), *b = mt_px(r1, bpr1, 8, 8, 4);
    mt_ck(abs((int)a[0] - 128) <= 2 && a[1] <= 2 && abs((int)a[2] - 128) <= 2 && a[3] >= 253,
          @"MRT color0 blended = %u,%u,%u,%u want ~128,0,128,255", a[0], a[1], a[2], a[3]);
    mt_ck(b[0] <= 2 && b[1] >= 253 && b[2] <= 2 && b[3] >= 253, @"MRT color1 raw = %u,%u,%u,%u want 0,255,0,255", b[0], b[1], b[2], b[3]);
    mt_info(@"MRT: color0(blend srcAlpha/1-srcAlpha over blue)=%u,%u,%u,%u color1(raw)=%u,%u,%u,%u", a[0], a[1], a[2], a[3], b[0], b[1], b[2], b[3]);
    return mt_done("render_mrt_alpha_blend");
}
MT_TEST(render_mrt_alpha_blend, 45);

// ------------------------------------------------------------------ 4. blendColor + Max blend op
static int t_render_blend_color_max(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = rSrc([NSString stringWithFormat:@"%s%s", kFullVS,
        "fragment float4 fs(VOut in [[stage_in]], constant float4 &c [[buffer(0)]]) { return c; }\n"]);
    id<MTLLibrary> lib = mt_lib(src, @"blend_color_max"); if (!lib) return 1;
    const NSUInteger S = 8;
    float white[4] = {1,1,1,1};

    // (a) src * blendColor + dst * zero
    {
        MTLRenderPipelineDescriptor *rpd = [MTLRenderPipelineDescriptor new];
        rpd.vertexFunction = [lib newFunctionWithName:@"vs_full"]; rpd.fragmentFunction = [lib newFunctionWithName:@"fs"];
        rpd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm; rpd.colorAttachments[0].blendingEnabled = YES;
        rpd.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorBlendColor; rpd.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorZero;
        rpd.colorAttachments[0].rgbBlendOperation = MTLBlendOperationAdd;
        rpd.colorAttachments[0].sourceAlphaBlendFactor = MTLBlendFactorBlendColor; rpd.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorZero;
        rpd.colorAttachments[0].alphaBlendOperation = MTLBlendOperationAdd;
        NSError *err = nil; id<MTLRenderPipelineState> ps = [d newRenderPipelineStateWithDescriptor:rpd error:&err];
        if (!ps) return mt_abort(@"blendColor pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?");
        id<MTLTexture> t = mk_tex2d(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
        MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
        p.colorAttachments[0].texture = t; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
        p.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);
        id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
        [e setRenderPipelineState:ps]; [e setBlendColorRed:0.25f green:0.5f blue:0.75f alpha:1.0f];
        [e setFragmentBytes:white length:sizeof(white) atIndex:0];
        [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e endEncoding];
        if (!mt_commit(cb, @"blendColor")) return 1;
        NSUInteger bpr = 0; NSData *r = mt_tex_read(d, q, t, 0, 0, S, S, 4, &bpr);
        const uint8_t *px = mt_px(r, bpr, 4, 4, 4);
        mt_ck(abs((int)px[0] - 64) <= 2 && abs((int)px[1] - 128) <= 2 && abs((int)px[2] - 191) <= 2 && px[3] >= 253,
              @"blendColor result = %u,%u,%u,%u want 64,128,191,255", px[0], px[1], px[2], px[3]);
        mt_info(@"blendColor factor: %u,%u,%u,%u", px[0], px[1], px[2], px[3]);
    }
    // (b) Max(src, dst)
    {
        MTLRenderPipelineDescriptor *rpd = [MTLRenderPipelineDescriptor new];
        rpd.vertexFunction = [lib newFunctionWithName:@"vs_full"]; rpd.fragmentFunction = [lib newFunctionWithName:@"fs"];
        rpd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm; rpd.colorAttachments[0].blendingEnabled = YES;
        rpd.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorOne; rpd.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOne;
        rpd.colorAttachments[0].rgbBlendOperation = MTLBlendOperationMax;
        rpd.colorAttachments[0].sourceAlphaBlendFactor = MTLBlendFactorOne; rpd.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorOne;
        rpd.colorAttachments[0].alphaBlendOperation = MTLBlendOperationMax;
        NSError *err = nil; id<MTLRenderPipelineState> ps = [d newRenderPipelineStateWithDescriptor:rpd error:&err];
        if (!ps) return mt_abort(@"Max blend pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?");
        id<MTLTexture> t = mk_tex2d(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
        MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
        p.colorAttachments[0].texture = t; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
        p.colorAttachments[0].clearColor = MTLClearColorMake(0.5, 0.1, 0.9, 1);
        float c[4] = {0.25f, 0.6f, 0.3f, 1.0f};
        id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
        [e setRenderPipelineState:ps]; [e setFragmentBytes:c length:sizeof(c) atIndex:0];
        [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e endEncoding];
        if (!mt_commit(cb, @"Max blend")) return 1;
        NSUInteger bpr = 0; NSData *r = mt_tex_read(d, q, t, 0, 0, S, S, 4, &bpr);
        const uint8_t *px = mt_px(r, bpr, 4, 4, 4);
        mt_ck(abs((int)px[0] - 128) <= 2 && abs((int)px[1] - 153) <= 2 && abs((int)px[2] - 230) <= 2 && px[3] >= 253,
              @"Max blend result = %u,%u,%u,%u want 128,153,230,255", px[0], px[1], px[2], px[3]);
        mt_info(@"Max blend: %u,%u,%u,%u", px[0], px[1], px[2], px[3]);
    }
    return mt_done("render_blend_color_max");
}
MT_TEST(render_blend_color_max, 45);

// ------------------------------------------------------------------ 5. depth test
static int t_render_depth_test(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = rSrc(@"struct VOut { float4 pos [[position]]; };\n"
        "vertex VOut vs_z(uint vid [[vertex_id]], constant float &z [[buffer(0)]]) {\n"
        "    float2 p[3] = { float2(-1.0, -1.0), float2(3.0, -1.0), float2(-1.0, 3.0) };\n"
        "    VOut o; o.pos = float4(p[vid], z, 1.0); return o;\n"
        "}\n"
        "fragment float4 fs(constant float4 &c [[buffer(0)]]) { return c; }\n");
    id<MTLLibrary> lib = mt_lib(src, @"depth"); if (!lib) return 1;
    MTLRenderPipelineDescriptor *rpd = [MTLRenderPipelineDescriptor new];
    rpd.vertexFunction = [lib newFunctionWithName:@"vs_z"]; rpd.fragmentFunction = [lib newFunctionWithName:@"fs"];
    rpd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm; rpd.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float;
    NSError *err = nil; id<MTLRenderPipelineState> ps = [d newRenderPipelineStateWithDescriptor:rpd error:&err];
    if (!ps) return mt_abort(@"depth pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?");
    MTLDepthStencilDescriptor *dsd = [MTLDepthStencilDescriptor new];
    dsd.depthCompareFunction = MTLCompareFunctionLess; dsd.depthWriteEnabled = YES;
    id<MTLDepthStencilState> ds = [d newDepthStencilStateWithDescriptor:dsd];
    if (!ds) return mt_abort(@"depth-stencil state failed");
    const NSUInteger S = 16;
    float red[4] = {1,0,0,1}, green[4] = {0,1,0,1};
    for (int second = 0; second < 2; second++) {
        id<MTLTexture> color = mk_tex2d(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
        id<MTLTexture> depth = mk_tex2d(d, MTLPixelFormatDepth32Float, S, S, MTLTextureUsageRenderTarget, MTLStorageModePrivate);
        if (!color || !depth) return mt_abort(@"depth textures alloc failed");
        MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
        p.colorAttachments[0].texture = color; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
        p.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);
        p.depthAttachment.texture = depth; p.depthAttachment.loadAction = MTLLoadActionClear; p.depthAttachment.storeAction = MTLStoreActionDontCare;
        p.depthAttachment.clearDepth = 1.0;
        float z1 = 0.5f, z2 = second == 0 ? 0.75f : 0.25f;
        id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
        [e setRenderPipelineState:ps]; [e setDepthStencilState:ds];
        [e setVertexBytes:&z1 length:sizeof(z1) atIndex:0]; [e setFragmentBytes:red length:sizeof(red) atIndex:0];
        [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        [e setVertexBytes:&z2 length:sizeof(z2) atIndex:0]; [e setFragmentBytes:green length:sizeof(green) atIndex:0];
        [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        [e endEncoding];
        if (!mt_commit(cb, second == 0 ? @"depth reject" : @"depth accept")) return 1;
        NSUInteger bpr = 0; NSData *r = mt_tex_read(d, q, color, 0, 0, S, S, 4, &bpr);
        const uint8_t *px = mt_px(r, bpr, 8, 8, 4);
        if (second == 0)
            mt_ck(px[0] >= 253 && px[1] <= 2 && px[2] <= 2, @"depth reject (z=0.75 after z=0.5): center=%u,%u,%u,%u want red", px[0], px[1], px[2], px[3]);
        else
            mt_ck(px[0] <= 2 && px[1] >= 253 && px[2] <= 2, @"depth accept (z=0.25 after z=0.5): center=%u,%u,%u,%u want green", px[0], px[1], px[2], px[3]);
        mt_info(@"depth %s: center=%u,%u,%u,%u", second == 0 ? "reject z=0.75" : "accept z=0.25", px[0], px[1], px[2], px[3]);
    }
    return mt_done("render_depth_test");
}
MT_TEST(render_depth_test, 45);

// ------------------------------------------------------------------ 6. stencil test
static int t_render_stencil_test(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = rSrc([NSString stringWithFormat:@"%s%s", kFullVS,
        "fragment float4 fs(VOut in [[stage_in]], constant float4 &c [[buffer(0)]]) { return c; }\n"]);
    id<MTLLibrary> lib = mt_lib(src, @"stencil"); if (!lib) return 1;
    MTLRenderPipelineDescriptor *rpd = [MTLRenderPipelineDescriptor new];
    rpd.vertexFunction = [lib newFunctionWithName:@"vs_full"]; rpd.fragmentFunction = [lib newFunctionWithName:@"fs"];
    rpd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm; rpd.stencilAttachmentPixelFormat = MTLPixelFormatStencil8;
    NSError *err = nil; id<MTLRenderPipelineState> ps = [d newRenderPipelineStateWithDescriptor:rpd error:&err];
    if (!ps) return mt_abort(@"stencil pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?");
    MTLDepthStencilDescriptor *dd = [MTLDepthStencilDescriptor new];
    dd.depthCompareFunction = MTLCompareFunctionAlways; dd.depthWriteEnabled = NO;
    MTLStencilDescriptor *sWrite = [MTLStencilDescriptor new];
    sWrite.stencilCompareFunction = MTLCompareFunctionAlways;
    sWrite.stencilFailureOperation = MTLStencilOperationKeep; sWrite.depthFailureOperation = MTLStencilOperationKeep;
    sWrite.depthStencilPassOperation = MTLStencilOperationReplace;
    dd.frontFaceStencil = sWrite; dd.backFaceStencil = sWrite;
    id<MTLDepthStencilState> dsWrite = [d newDepthStencilStateWithDescriptor:dd];
    MTLStencilDescriptor *sTest = [MTLStencilDescriptor new];
    sTest.stencilCompareFunction = MTLCompareFunctionEqual;
    sTest.stencilFailureOperation = MTLStencilOperationKeep; sTest.depthFailureOperation = MTLStencilOperationKeep;
    sTest.depthStencilPassOperation = MTLStencilOperationKeep;
    dd.frontFaceStencil = sTest; dd.backFaceStencil = sTest;
    id<MTLDepthStencilState> dsTest = [d newDepthStencilStateWithDescriptor:dd];
    if (!dsWrite || !dsTest) return mt_abort(@"stencil states failed");
    const NSUInteger S = 32;
    id<MTLTexture> color = mk_tex2d(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
    id<MTLTexture> stenc = mk_tex2d(d, MTLPixelFormatStencil8, S, S, MTLTextureUsageRenderTarget, MTLStorageModePrivate);
    if (!color || !stenc) return mt_abort(@"stencil textures alloc failed");
    float red[4] = {1,0,0,1}, green[4] = {0,1,0,1};
    MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
    p.colorAttachments[0].texture = color; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
    p.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);
    p.stencilAttachment.texture = stenc; p.stencilAttachment.loadAction = MTLLoadActionClear; p.stencilAttachment.storeAction = MTLStoreActionStore;
    p.stencilAttachment.clearStencil = 0;
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
    // The fragment shader reads buffer(0); the colour must be bound with setFragmentBytes, not setVertexBytes.
    [e setRenderPipelineState:ps]; [e setStencilReferenceValue:1];
    [e setDepthStencilState:dsWrite];
    [e setScissorRect:(MTLScissorRect){0, 0, S / 2, S}];
    [e setFragmentBytes:red length:sizeof(red) atIndex:0];
    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [e setScissorRect:(MTLScissorRect){0, 0, S, S}];
    [e setDepthStencilState:dsTest]; [e setFragmentBytes:green length:sizeof(green) atIndex:0];
    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [e endEncoding];
    if (!mt_commit(cb, @"stencil write+test")) return 1;
    NSUInteger bpr = 0; NSData *r = mt_tex_read(d, q, color, 0, 0, S, S, 4, &bpr);
    NSUInteger bad = 0;
    for (NSUInteger y = 0; y < S; y++) for (NSUInteger x = 0; x < S; x++) {
        const uint8_t *px = mt_px(r, bpr, x, y, 4);
        if (x < S / 2) { if (!(px[1] >= 253 && px[0] <= 2 && px[2] <= 2)) bad++; }
        else           { if (!(px[0] <= 2 && px[1] <= 2 && px[2] <= 2)) bad++; }
    }
    const uint8_t *l = mt_px(r, bpr, 8, 16, 4), *rt = mt_px(r, bpr, 24, 16, 4);
    mt_ck(bad == 0, @"stencil: %lu pixels wrong (left=%u,%u,%u want green, right=%u,%u,%u want black)", (unsigned long)bad, l[0], l[1], l[2], rt[0], rt[1], rt[2]);
    mt_info(@"stencil write(ref=1) then Equal(ref=1): left=%u,%u,%u green, right=%u,%u,%u black", l[0], l[1], l[2], rt[0], rt[1], rt[2]);
    return mt_done("render_stencil_test");
}
MT_TEST(render_stencil_test, 45);

// ------------------------------------------------------------------ 7. MSAA 2x/4x/8x resolve
static int t_render_msaa_resolve(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = rSrc([[NSString stringWithFormat:@"%s", kFullVS] stringByAppendingString:
        @"fragment float4 fs(VOut in [[stage_in]], constant float4 &c [[buffer(0)]]) { return c; }\n"]);
    id<MTLLibrary> lib = mt_lib(src, @"msaa"); if (!lib) return 1;
    const NSUInteger S = 32; float green[4] = {0,1,0,1};
    int tested = 0;
    for (NSUInteger sc = 2; sc <= 8; sc *= 2) {
        if (![d supportsTextureSampleCount:sc]) { mt_info(@"sampleCount %lu not supported - skipped", (unsigned long)sc); continue; }
        MTLTextureDescriptor *mtd = [MTLTextureDescriptor new];
        mtd.textureType = MTLTextureType2DMultisample; mtd.pixelFormat = MTLPixelFormatRGBA8Unorm;
        mtd.width = S; mtd.height = S; mtd.sampleCount = sc; mtd.mipmapLevelCount = 1;
        mtd.usage = MTLTextureUsageRenderTarget; mtd.storageMode = MTLStorageModePrivate;
        id<MTLTexture> ms = [d newTextureWithDescriptor:mtd];
        id<MTLTexture> resolve = mk_tex2d(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
        if (!ms || !resolve) { mt_info(@"sampleCount %lu: texture creation failed - skipped", (unsigned long)sc); continue; }
        MTLRenderPipelineDescriptor *rpd = [MTLRenderPipelineDescriptor new];
        rpd.vertexFunction = [lib newFunctionWithName:@"vs_full"]; rpd.fragmentFunction = [lib newFunctionWithName:@"fs"];
        rpd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm; rpd.rasterSampleCount = sc;
        NSError *err = nil; id<MTLRenderPipelineState> ps = [d newRenderPipelineStateWithDescriptor:rpd error:&err];
        if (!ps) { mt_abort(@"MSAA %lux pipeline failed: %s", (unsigned long)sc, err ? err.localizedDescription.UTF8String : "?"); continue; }
        MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
        p.colorAttachments[0].texture = ms; p.colorAttachments[0].resolveTexture = resolve;
        p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 1, 1);
        p.colorAttachments[0].storeAction = MTLStoreActionMultisampleResolve;
        id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
        [e setRenderPipelineState:ps]; [e setFragmentBytes:green length:sizeof(green) atIndex:0];
        [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e endEncoding];
        if (!mt_commit(cb, @"MSAA resolve")) return 1;
        NSUInteger bpr = 0; NSData *r = mt_tex_read(d, q, resolve, 0, 0, S, S, 4, &bpr);
        const uint8_t want[4] = {0,255,0,255};
        int before = mt_failures; check_rgba8_pattern(r, bpr, S, S, want, 1, "MSAA resolve"); BOOL ok = mt_failures == before;
        const uint8_t *c = mt_px(r, bpr, 16, 16, 4);
        mt_info(@"MSAA %lux resolve: %s (center=%u,%u,%u,%u)", (unsigned long)sc, ok ? "OK" : "WRONG", c[0], c[1], c[2], c[3]);
        tested++;
    }
    if (!tested) return mt_skip(@"no MSAA sample count supported");
    return mt_done("render_msaa_resolve");
}
MT_TEST(render_msaa_resolve, 60);

// ------------------------------------------------------------------ 8. sampler address modes + filter
static int t_render_sampler_address_modes(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = rSrc([[NSString stringWithFormat:@"%s", kFullVS] stringByAppendingString:
        @"fragment float4 fs(VOut in [[stage_in]], texture2d<float> t [[texture(0)]], sampler s [[sampler(0)]], constant float2 &uv [[buffer(0)]]) {\n"
        "    return t.sample(s, uv);\n"
        "}\n"]);
    id<MTLLibrary> lib = mt_lib(src, @"sampler_address"); if (!lib) return 1;
    NSError *err = nil; id<MTLRenderPipelineState> ps = mk_simple_rps(d, lib, @"vs_full", @"fs", MTLPixelFormatRGBA8Unorm, &err);
    if (!ps) return mt_abort(@"sampler pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?");
    id<MTLTexture> tex = mk_tex2d(d, MTLPixelFormatRGBA8Unorm, 2, 2, MTLTextureUsageShaderRead, MTLStorageModeShared);
    if (!tex) return mt_abort(@"2x2 texture alloc failed");
    uint8_t px[16] = {255,0,0,255,  0,255,0,255,   0,0,255,255,  255,255,255,255};
    [tex replaceRegion:MTLRegionMake2D(0, 0, 2, 2) mipmapLevel:0 withBytes:px bytesPerRow:8];
    MTLSamplerDescriptor *(^mks)(MTLSamplerAddressMode, MTLSamplerAddressMode, MTLSamplerMinMagFilter) =
      ^(MTLSamplerAddressMode sx, MTLSamplerAddressMode sy, MTLSamplerMinMagFilter f) {
        MTLSamplerDescriptor *s = [MTLSamplerDescriptor new];
        s.minFilter = f; s.magFilter = f; s.sAddressMode = sx; s.tAddressMode = sy; s.normalizedCoordinates = YES;
        return s;
    };
    id<MTLSamplerState> clamp = [d newSamplerStateWithDescriptor:mks(MTLSamplerAddressModeClampToEdge, MTLSamplerAddressModeClampToEdge, MTLSamplerMinMagFilterNearest)];
    id<MTLSamplerState> repeat = [d newSamplerStateWithDescriptor:mks(MTLSamplerAddressModeRepeat, MTLSamplerAddressModeRepeat, MTLSamplerMinMagFilterNearest)];
    id<MTLSamplerState> mirror = [d newSamplerStateWithDescriptor:mks(MTLSamplerAddressModeMirrorRepeat, MTLSamplerAddressModeMirrorRepeat, MTLSamplerMinMagFilterNearest)];
    id<MTLSamplerState> linear = [d newSamplerStateWithDescriptor:mks(MTLSamplerAddressModeClampToEdge, MTLSamplerAddressModeClampToEdge, MTLSamplerMinMagFilterLinear)];
    if (!clamp || !repeat || !mirror || !linear) return mt_abort(@"sampler creation failed");
    struct { const char *name; id<MTLSamplerState> s; float u, v; int er, eg, eb; } cases[] = {
        {"clamp(-0.5,0.25)", clamp, -0.5f, 0.25f, 255,0,0},
        {"clamp(1.25,0.25)", clamp, 1.25f, 0.25f, 0,255,0},
        {"repeat(-0.5,0.25)", repeat, -0.5f, 0.25f, 0,255,0},
        {"repeat(1.25,0.25)", repeat, 1.25f, 0.25f, 255,0,0},
        {"mirror(1.25,0.25)", mirror, 1.25f, 0.25f, 0,255,0},
        {"mirror(-0.25,0.25)", mirror, -0.25f, 0.25f, 255,0,0},
        {"linear(0.5,0.5)", linear, 0.5f, 0.5f, 128,128,128},
    };
    const NSUInteger S = 4; float uv[2];
    for (size_t i = 0; i < sizeof(cases)/sizeof(cases[0]); i++) {
        id<MTLTexture> rt = mk_tex2d(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
        MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
        p.colorAttachments[0].texture = rt; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
        p.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);
        uv[0] = cases[i].u; uv[1] = cases[i].v;
        id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
        [e setRenderPipelineState:ps]; [e setFragmentTexture:tex atIndex:0]; [e setFragmentSamplerState:cases[i].s atIndex:0];
        [e setFragmentBytes:uv length:sizeof(uv) atIndex:0]; [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e endEncoding];
        if (!mt_commit(cb, @"sampler case")) return 1;
        NSUInteger bpr = 0; NSData *r = mt_tex_read(d, q, rt, 0, 0, S, S, 4, &bpr);
        const uint8_t *c = mt_px(r, bpr, 2, 2, 4);
        mt_ck(abs((int)c[0] - cases[i].er) <= 3 && abs((int)c[1] - cases[i].eg) <= 3 && abs((int)c[2] - cases[i].eb) <= 3 && c[3] >= 252,
              @"%s: got %u,%u,%u,%u want %d,%d,%d,255", cases[i].name, c[0], c[1], c[2], c[3], cases[i].er, cases[i].eg, cases[i].eb);
        mt_info(@"sampler %-20s -> %u,%u,%u,%u", cases[i].name, c[0], c[1], c[2], c[3]);
    }
    return mt_done("render_sampler_address_modes");
}
MT_TEST(render_sampler_address_modes, 60);

// ------------------------------------------------------------------ 9. mipmap generation + explicit LOD sampling
static int t_render_mipmap_lod(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = rSrc([[NSString stringWithFormat:@"%s", kFullVS] stringByAppendingString:
        @"fragment float4 fs(VOut in [[stage_in]], texture2d<float> t [[texture(0)]], sampler s [[sampler(0)]], constant float2 &uv [[buffer(0)]]) {\n"
        "    return t.sample(s, uv, level(1.0));\n"
        "}\n"]);
    id<MTLLibrary> lib = mt_lib(src, @"mipmap_lod"); if (!lib) return 1;
    NSError *err = nil; id<MTLRenderPipelineState> ps = mk_simple_rps(d, lib, @"vs_full", @"fs", MTLPixelFormatRGBA8Unorm, &err);
    if (!ps) return mt_abort(@"mipmap pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?");
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:16 height:16 mipmapped:YES];
    td.usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget; td.storageMode = MTLStorageModeShared;
    id<MTLTexture> tex = [d newTextureWithDescriptor:td];
    if (!tex) return mt_abort(@"mipmapped texture alloc failed");
    uint8_t base[16 * 16 * 4];
    for (NSUInteger y = 0; y < 16; y++) for (NSUInteger x = 0; x < 16; x++) {
        uint8_t *p = base + (y * 16 + x) * 4;
        if (x < 8 && y < 8) { p[0]=255; p[1]=0; p[2]=0; p[3]=255; }
        else { p[0]=0; p[1]=0; p[2]=255; p[3]=255; }
    }
    [tex replaceRegion:MTLRegionMake2D(0, 0, 16, 16) mipmapLevel:0 withBytes:base bytesPerRow:16 * 4];
    // CPU fill of shared texture happened before commit; synchronize not needed on this driver but keep it explicit.
    id<MTLCommandBuffer> cb0 = [q commandBuffer];
    id<MTLBlitCommandEncoder> be = [cb0 blitCommandEncoder];
    [be generateMipmapsForTexture:tex]; [be endEncoding];
    if (!mt_commit(cb0, @"generateMipmaps")) return 1;
    mt_ck(tex.mipmapLevelCount == 5, @"mipmapLevelCount=%lu want 5", (unsigned long)tex.mipmapLevelCount);
    MTLSamplerDescriptor *sd = [MTLSamplerDescriptor new];
    sd.minFilter = MTLSamplerMinMagFilterNearest; sd.magFilter = MTLSamplerMinMagFilterNearest;
    sd.mipFilter = MTLSamplerMipFilterNearest; sd.sAddressMode = MTLSamplerAddressModeClampToEdge; sd.tAddressMode = MTLSamplerAddressModeClampToEdge;
    id<MTLSamplerState> smp = [d newSamplerStateWithDescriptor:sd];
    if (!smp) return mt_abort(@"sampler failed");
    struct { const char *name; float u, v; int er, eg, eb; } cases[] = {
        {"level1 top-left", 0.125f, 0.125f, 255, 0, 0},
        {"level1 bottom-right", 0.875f, 0.875f, 0, 0, 255},
    };
    for (int i = 0; i < 2; i++) {
        const NSUInteger S = 4; float uv[2] = {cases[i].u, cases[i].v};
        id<MTLTexture> rt = mk_tex2d(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
        MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
        p.colorAttachments[0].texture = rt; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
        p.colorAttachments[0].clearColor = MTLClearColorMake(0, 1, 0, 1);
        id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
        [e setRenderPipelineState:ps]; [e setFragmentTexture:tex atIndex:0]; [e setFragmentSamplerState:smp atIndex:0];
        [e setFragmentBytes:uv length:sizeof(uv) atIndex:0]; [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e endEncoding];
        if (!mt_commit(cb, @"mipmap sample")) return 1;
        NSUInteger bpr = 0; NSData *r = mt_tex_read(d, q, rt, 0, 0, S, S, 4, &bpr);
        const uint8_t *c = mt_px(r, bpr, 2, 2, 4);
        mt_ck(abs((int)c[0] - cases[i].er) <= 3 && abs((int)c[1] - cases[i].eg) <= 3 && abs((int)c[2] - cases[i].eb) <= 3,
              @"%s: got %u,%u,%u,%u want %d,%d,%d,255", cases[i].name, c[0], c[1], c[2], c[3], cases[i].er, cases[i].eg, cases[i].eb);
        mt_info(@"mipmap %-20s -> %u,%u,%u,%u", cases[i].name, c[0], c[1], c[2], c[3]);
    }
    return mt_done("render_mipmap_lod");
}
MT_TEST(render_mipmap_lod, 45);

// ------------------------------------------------------------------ 10. scissor + viewport
static int t_render_scissor_viewport(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = rSrc([[NSString stringWithFormat:@"%s", kFullVS] stringByAppendingString:
        @"fragment float4 fs(VOut in [[stage_in]], constant float4 &c [[buffer(0)]]) { return c; }\n"]);
    id<MTLLibrary> lib = mt_lib(src, @"scissor_viewport"); if (!lib) return 1;
    NSError *err = nil; id<MTLRenderPipelineState> ps = mk_simple_rps(d, lib, @"vs_full", @"fs", MTLPixelFormatRGBA8Unorm, &err);
    if (!ps) return mt_abort(@"pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?");
    const NSUInteger S = 64;
    id<MTLTexture> tex = mk_tex2d(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
    MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
    p.colorAttachments[0].texture = tex; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
    p.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 1, 1);
    float red[4] = {1,0,0,1};
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
    [e setRenderPipelineState:ps];
    [e setViewport:(MTLViewport){8.0, 8.0, 32.0, 32.0, 0.0, 1.0}];
    [e setScissorRect:(MTLScissorRect){16, 16, 16, 16}];
    [e setFragmentBytes:red length:sizeof(red) atIndex:0];
    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e endEncoding];
    if (!mt_commit(cb, @"scissor+viewport")) return 1;
    NSUInteger bpr = 0; NSData *r = mt_tex_read(d, q, tex, 0, 0, S, S, 4, &bpr);
    NSUInteger bad = 0;
    for (NSUInteger y = 0; y < S; y++) for (NSUInteger x = 0; x < S; x++) {
        const uint8_t *px = mt_px(r, bpr, x, y, 4);
        BOOL inside = x >= 16 && x < 32 && y >= 16 && y < 32;
        if (inside) { if (!(px[0] >= 253 && px[1] <= 2 && px[2] <= 2)) bad++; }
        else        { if (!(px[0] <= 2 && px[1] <= 2 && px[2] >= 253)) bad++; }
    }
    const uint8_t *in = mt_px(r, bpr, 20, 20, 4), *vpOnly = mt_px(r, bpr, 10, 10, 4), *out = mt_px(r, bpr, 40, 40, 4);
    mt_ck(bad == 0, @"viewport(8..40)+scissor(16..32): %lu pixels wrong (inside=%u,%u,%u viewport-only=%u,%u,%u outside=%u,%u,%u)", (unsigned long)bad,
          in[0], in[1], in[2], vpOnly[0], vpOnly[1], vpOnly[2], out[0], out[1], out[2]);
    mt_info(@"scissor/viewport: inside=%u,%u,%u red, viewport-only=%u,%u,%u blue, outside=%u,%u,%u blue", in[0], in[1], in[2], vpOnly[0], vpOnly[1], vpOnly[2], out[0], out[1], out[2]);
    return mt_done("render_scissor_viewport");
}
MT_TEST(render_scissor_viewport, 45);

// ------------------------------------------------------------------ 11. instancing + baseInstance
static int t_render_instancing_baseinstance(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = rSrc(@"struct VOut { float4 pos [[position]]; float4 col; };\n"
        "vertex VOut vs(uint vid [[vertex_id]], uint iid [[instance_id]], uint bid [[base_instance]], constant float4 *cols [[buffer(0)]]) {\n"
        "    float2 q[4] = { float2(-1.0,-1.0), float2(1.0,-1.0), float2(-1.0,1.0), float2(1.0,1.0) };\n"
        // Metal's instance_id runs from baseInstance through baseInstance+instanceCount-1; relative band = iid - base_instance.
        "    float2 p = q[vid]; float idx = float(iid - bid);\n"
        "    p.y = p.y * (1.0/3.0) + (1.0 - (idx + 0.5) * 2.0 / 3.0);\n"
        "    VOut o; o.pos = float4(p, 0.0, 1.0); o.col = cols[iid]; return o;\n"
        "}\n"
        "fragment float4 fs(VOut in [[stage_in]]) { return in.col; }\n");
    id<MTLLibrary> lib = mt_lib(src, @"instancing"); if (!lib) return 1;
    NSError *err = nil; id<MTLRenderPipelineState> ps = mk_simple_rps(d, lib, @"vs", @"fs", MTLPixelFormatRGBA8Unorm, &err);
    if (!ps) return mt_abort(@"instancing pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?");
    float cols[5][4] = { {0,0,0,1}, {0,0,0,1}, {1,0,0,1}, {0,1,0,1}, {0,0,1,1} };
    id<MTLBuffer> cb = [d newBufferWithBytes:cols length:sizeof(cols) options:MTLResourceStorageModeShared];
    const NSUInteger S = 64;
    id<MTLTexture> tex = mk_tex2d(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
    MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
    p.colorAttachments[0].texture = tex; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
    p.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);
    id<MTLCommandBuffer> cmd = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [cmd renderCommandEncoderWithDescriptor:p];
    [e setRenderPipelineState:ps]; [e setVertexBuffer:cb offset:0 atIndex:0];
    [e drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4 instanceCount:3 baseInstance:2];
    [e endEncoding];
    if (!mt_commit(cmd, @"instancing baseInstance")) return 1;
    NSUInteger bpr = 0; NSData *r = mt_tex_read(d, q, tex, 0, 0, S, S, 4, &bpr);
    const uint8_t *top = mt_px(r, bpr, 32, 10, 4), *mid = mt_px(r, bpr, 32, 32, 4), *bot = mt_px(r, bpr, 32, 54, 4);
    mt_ck(top[0] >= 253 && top[1] <= 2 && top[2] <= 2, @"instance 0 top band = %u,%u,%u,%u want red", top[0], top[1], top[2], top[3]);
    mt_ck(mid[0] <= 2 && mid[1] >= 253 && mid[2] <= 2, @"instance 1 middle band = %u,%u,%u,%u want green", mid[0], mid[1], mid[2], mid[3]);
    mt_ck(bot[0] <= 2 && bot[1] <= 2 && bot[2] >= 253, @"instance 2 bottom band = %u,%u,%u,%u want blue", bot[0], bot[1], bot[2], bot[3]);
    mt_info(@"instances baseInstance=2 (colors[2..4]): top red=%u,%u,%u mid green=%u,%u,%u bottom blue=%u,%u,%u",
            top[0], top[1], top[2], mid[0], mid[1], mid[2], bot[0], bot[1], bot[2]);
    return mt_done("render_instancing_baseinstance");
}
MT_TEST(render_instancing_baseinstance, 45);

// ------------------------------------------------------------------ 12. culling + winding + front_facing
static int t_render_front_facing_cull_winding(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = rSrc(@"struct VOut { float4 pos [[position]]; };\n"
        "vertex VOut vs(uint vid [[vertex_id]]) {\n"
        "    float2 p[3] = { float2(-1.0,-1.0), float2(1.0,-1.0), float2(0.0,1.0) };\n"
        "    VOut o; o.pos = float4(p[vid], 0.0, 1.0); return o;\n"
        "}\n"
        "fragment float4 fs(bool front [[front_facing]]) { return front ? float4(0,1,0,1) : float4(1,0,0,1); }\n");
    id<MTLLibrary> lib = mt_lib(src, @"front_facing"); if (!lib) return 1;
    NSError *err = nil; id<MTLRenderPipelineState> ps = mk_simple_rps(d, lib, @"vs", @"fs", MTLPixelFormatRGBA8Unorm, &err);
    if (!ps) return mt_abort(@"front_facing pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?");
    const NSUInteger S = 32;
    int shown[2][2] = {{0,0},{0,0}}; int colors[2][2][3]; memset(colors, 0, sizeof(colors));
    for (int wi = 0; wi < 2; wi++) for (int cm = 0; cm < 2; cm++) {
        MTLWinding w = wi == 0 ? MTLWindingCounterClockwise : MTLWindingClockwise;
        MTLCullMode cull = cm == 0 ? MTLCullModeBack : MTLCullModeFront;
        id<MTLTexture> tex = mk_tex2d(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
        MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
        p.colorAttachments[0].texture = tex; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
        p.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 1, 1);
        id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
        [e setRenderPipelineState:ps]; [e setFrontFacingWinding:w]; [e setCullMode:cull];
        [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e endEncoding];
        if (!mt_commit(cb, @"cull/winding")) return 1;
        NSUInteger bpr = 0; NSData *r = mt_tex_read(d, q, tex, 0, 0, S, S, 4, &bpr);
        NSUInteger drawn = 0; const uint8_t *c = mt_px(r, bpr, 16, 20, 4);
        for (NSUInteger y = 0; y < S; y++) for (NSUInteger x = 0; x < S; x++) {
            const uint8_t *px = mt_px(r, bpr, x, y, 4);
            if (px[0] > 200 || px[1] > 200) drawn++;
        }
        shown[wi][cm] = drawn > 100;
        colors[wi][cm][0] = c[0]; colors[wi][cm][1] = c[1]; colors[wi][cm][2] = c[2];
        mt_info(@"winding=%s cull=%s: drawn pixels=%lu center=%u,%u,%u", wi == 0 ? "CCW" : "CW", cm == 0 ? "Back" : "Front",
                (unsigned long)drawn, c[0], c[1], c[2]);
        // CCW is front-facing here: cull Back draws it (green); cull Front removes it.
        // Declaring CW front makes the same triangle back-facing: cull Back removes it; cull Front draws it (red).
        BOOL expectDrawn = (wi == 0 && cm == 0) || (wi == 1 && cm == 1);
        mt_ck(shown[wi][cm] == expectDrawn, @"winding=%@ cull=%@ drawn=%d expected=%d", wi == 0 ? @"CCW" : @"CW", cm == 0 ? @"Back" : @"Front", shown[wi][cm], expectDrawn);
    }
    mt_ck(shown[0][0] && !shown[1][0] && !shown[0][1] && shown[1][1], @"cull/winding visibility matrix mismatch");
    mt_ck(colors[0][0][1] > 200 && colors[0][0][0] < 50, @"CCW cull Back should be green (front_facing true), got %u,%u,%u", colors[0][0][0], colors[0][0][1], colors[0][0][2]);
    mt_ck(colors[1][1][0] > 200 && colors[1][1][1] < 50, @"CW cull Front should be red (front_facing false), got %u,%u,%u", colors[1][1][0], colors[1][1][1], colors[1][1][2]);
    return mt_done("render_front_facing_cull_winding");
}
MT_TEST(render_front_facing_cull_winding, 60);

// ------------------------------------------------------------------ 13. primitive types: strip, fan, line, point
static int t_render_primitive_types(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = rSrc(@"struct VOut { float4 pos [[position]]; float4 col; };\n"
        "vertex VOut vs(uint vid [[vertex_id]], constant float2 *pts [[buffer(0)]], constant float4 &c [[buffer(1)]]) {\n"
        "    VOut o; o.pos = float4(pts[vid], 0.0, 1.0); o.col = c; return o;\n"
        "}\n"
        "fragment float4 fs(VOut in [[stage_in]]) { return in.col; }\n");
    id<MTLLibrary> lib = mt_lib(src, @"primitives"); if (!lib) return 1;
    NSError *err = nil; id<MTLRenderPipelineState> ps = mk_simple_rps(d, lib, @"vs", @"fs", MTLPixelFormatRGBA8Unorm, &err);
    if (!ps) return mt_abort(@"primitives pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?");
    const NSUInteger S = 32;
    float green[4] = {0,1,0,1};
    struct { const char *name; MTLPrimitiveType type; float pts[8][2]; NSUInteger n; int mode; } cases[] = {
        {"triangleStrip quad", MTLPrimitiveTypeTriangleStrip, {{-1,-1},{1,-1},{-1,1},{1,1}}, 4, 0},
        {"line horizontal", MTLPrimitiveTypeLine, {{-0.5,0},{0.5,0}}, 2, 1},
        {"point center", MTLPrimitiveTypePoint, {{0,0}}, 1, 2},
    };
    for (size_t i = 0; i < sizeof(cases)/sizeof(cases[0]); i++) {
        id<MTLBuffer> pb = [d newBufferWithBytes:cases[i].pts length:sizeof(cases[i].pts) options:MTLResourceStorageModeShared];
        id<MTLTexture> tex = mk_tex2d(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
        MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
        p.colorAttachments[0].texture = tex; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
        p.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 1, 1);
        id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
        [e setRenderPipelineState:ps]; [e setVertexBuffer:pb offset:0 atIndex:0]; [e setVertexBytes:green length:sizeof(green) atIndex:1];
        [e drawPrimitives:cases[i].type vertexStart:0 vertexCount:cases[i].n]; [e endEncoding];
        if (!mt_commit(cb, @"primitive type")) return 1;
        NSUInteger bpr = 0; NSData *r = mt_tex_read(d, q, tex, 0, 0, S, S, 4, &bpr);
        NSUInteger greenPx = 0, regionGreen = 0;
        for (NSUInteger y = 0; y < S; y++) for (NSUInteger x = 0; x < S; x++) {
            const uint8_t *px = mt_px(r, bpr, x, y, 4);
            BOOL g = px[1] > 200 && px[0] < 50 && px[2] < 50;
            if (g) greenPx++;
            if (cases[i].mode == 1 && g && y >= 14 && y <= 17 && x >= 5 && x <= 26) regionGreen++;
            if (cases[i].mode == 2 && g && y >= 14 && y <= 17 && x >= 14 && x <= 17) regionGreen++;
        }
        if (cases[i].mode == 0)
            mt_ck(greenPx >= S * S - 4, @"%s: only %lu of %lu pixels green", cases[i].name, (unsigned long)greenPx, (unsigned long)(S * S));
        else
            mt_ck(regionGreen > 0 && greenPx < 160, @"%s: regionGreen=%lu totalGreen=%lu (expected sparse coverage)", cases[i].name, (unsigned long)regionGreen, (unsigned long)greenPx);
        mt_info(@"%-20s: green pixels=%lu (region=%lu)", cases[i].name, (unsigned long)greenPx, (unsigned long)regionGreen);
    }
    return mt_done("render_primitive_types");
}
MT_TEST(render_primitive_types, 60);

// ------------------------------------------------------------------ 14. IOSurface-backed render target
static int t_render_iosurface_target(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    const NSUInteger W = 32, H = 32;
    NSDictionary *props = @{(id)kIOSurfaceWidth: @(W), (id)kIOSurfaceHeight: @(H), (id)kIOSurfaceBytesPerElement: @(4),
                            (id)kIOSurfaceBytesPerRow: @(W * 4), (id)kIOSurfacePixelFormat: @((uint32_t)'BGRA')};
    IOSurfaceRef surf = IOSurfaceCreate((__bridge CFDictionaryRef)props);
    if (!surf) return mt_abort(@"IOSurfaceCreate failed");
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:W height:H mipmapped:NO];
    td.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead; td.storageMode = MTLStorageModeShared;
    id<MTLTexture> tex = [d newTextureWithDescriptor:td iosurface:surf plane:0];
    if (!tex) { CFRelease(surf); return mt_abort(@"newTextureWithDescriptor:iosurface:plane: returned nil"); }
    NSString *src = rSrc([[NSString stringWithFormat:@"%s", kFullVS] stringByAppendingString:
        @"fragment float4 fs(VOut in [[stage_in]], constant float4 &c [[buffer(0)]]) { return c; }\n"]);
    id<MTLLibrary> lib = mt_lib(src, @"iosurface"); if (!lib) { CFRelease(surf); return 1; }
    NSError *err = nil; id<MTLRenderPipelineState> ps = mk_simple_rps(d, lib, @"vs_full", @"fs", MTLPixelFormatBGRA8Unorm, &err);
    if (!ps) { CFRelease(surf); return mt_abort(@"IOSurface pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?"); }
    MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
    p.colorAttachments[0].texture = tex; p.colorAttachments[0].loadAction = MTLLoadActionClear; p.colorAttachments[0].storeAction = MTLStoreActionStore;
    p.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 1, 1);
    float c[4] = {0, 1, 0, 1};   // green
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
    [e setRenderPipelineState:ps]; [e setScissorRect:(MTLScissorRect){W/2, 0, W/2, H}];
    [e setFragmentBytes:c length:sizeof(c) atIndex:0]; [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e endEncoding];
    if (!mt_commit(cb, @"IOSurface render target")) { CFRelease(surf); return 1; }
    IOSurfaceLock(surf, kIOSurfaceLockReadOnly, NULL);
    const uint8_t *base = IOSurfaceGetBaseAddress(surf); size_t row = IOSurfaceGetBytesPerRow(surf);
    NSUInteger bad = 0;
    for (NSUInteger y = 0; y < H; y++) for (NSUInteger x = 0; x < W; x++) {
        const uint8_t *px = base + y * row + x * 4; // BGRA bytes
        if (x < W/2) { if (!(px[0] >= 253 && px[1] <= 2 && px[2] <= 2)) bad++; }        // blue
        else         { if (!(px[0] <= 2 && px[1] >= 253 && px[2] <= 2)) bad++; }        // green
    }
    const uint8_t *l = base + (H/2) * row + (W/4) * 4, *rt = base + (H/2) * row + (3*W/4) * 4;
    IOSurfaceUnlock(surf, kIOSurfaceLockReadOnly, NULL);
    mt_ck(bad == 0, @"IOSurface BGRA target: %lu pixels wrong (left BGR=%u,%u,%u want blue, right=%u,%u,%u want green)", (unsigned long)bad, l[0], l[1], l[2], rt[0], rt[1], rt[2]);
    mt_info(@"IOSurface-backed BGRA8Unorm render target: left BGR=%u,%u,%u blue, right BGR=%u,%u,%u green, bad=%lu", l[0], l[1], l[2], rt[0], rt[1], rt[2], (unsigned long)bad);
    CFRelease(surf);
    return mt_done("render_iosurface_target");
}
MT_TEST(render_iosurface_target, 45);
