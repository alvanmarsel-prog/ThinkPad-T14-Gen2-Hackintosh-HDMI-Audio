// tests_realworld.m — phase-6 hardened real-world Metal 3 / macOS application & game stress tests:
//   1. rw_mesh_object_shaders            — Metal 3 [[object]] + [[mesh]] + [[fragment]] pipeline
//   2. rw_cametallayer_drawable          — CAMetalLayer nextDrawable render + readback (2 cycles)
//   3. rw_cvmetal_nv12_ycbcr             — CoreVideo NV12 bi-planar YCbCr -> BT.709 RGB via CVMetalTextureCache
//   4. rw_srgb_and_hdr10_formats         — BGRA8Unorm_sRGB gamma roundtrip, RGB10A2Unorm 10-bit step, RGBA16Float HDR
//   5. rw_msaa_subpixel_and_tex2dms      — 4x MSAA diagonal subpixel coverage + texture2d_ms per-sample read
//   6. rw_bc_formats_bc1_bc3_bc5_bc7     — real multi-color interpolated BC1, BC3, BC5, and BC7 (mode 6) decode
//   7. rw_msl_simd_shuffle_ballot        — simd_shuffle_xor, simd_shuffle_down, simd_ballot, prefix sum, divergent sum
//   8. rw_msl_fragment_derivatives_discard_depth — dfdx/dfdy, discard_fragment hole, [[depth(any)]] custom depth
//   9. rw_layered_render_target_array    — 4-slice MTLTextureType2DArray via [[render_target_array_index]]
//  10. rw_compute_render_cross_hazard    — compute -> vertex+texture render -> compute reduction in 1 command buffer
//  11. rw_multithread_cmd_encoding       — 4 GCD threads x 10 compute+render command buffers on 1 queue
//  12. rw_vram_pressure_and_soak         — 32 cycles x 12 MB transient VRAM churn (384 MB cumulative) + verification
#import "mt.h"
#import <QuartzCore/CAMetalLayer.h>
#import <CoreVideo/CoreVideo.h>
#import <math.h>
#import <string.h>

static NSString *rwSrc(NSString *body) {
    return [@"#include <metal_stdlib>\nusing namespace metal;\n" stringByAppendingString:body];
}

static const char *kRWFullVS =
    "struct VOut { float4 pos [[position]]; float2 uv; };\n"
    "vertex VOut vs_full(uint vid [[vertex_id]]) {\n"
    "    float2 p[3] = { float2(-1.0, -1.0), float2(3.0, -1.0), float2(-1.0, 3.0) };\n"
    "    VOut o; o.pos = float4(p[vid], 0.0, 1.0); o.uv = p[vid] * 0.5 + 0.5; return o;\n"
    "}\n";

static id<MTLTexture> rw_tex2d(id<MTLDevice> d, MTLPixelFormat pf, NSUInteger w, NSUInteger h,
                               MTLTextureUsage usage, MTLStorageMode sm) {
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:pf width:w height:h mipmapped:NO];
    td.usage = usage; td.storageMode = sm;
    return [d newTextureWithDescriptor:td];
}

static id<MTLRenderPipelineState> rw_rps(id<MTLDevice> d, id<MTLLibrary> lib, NSString *vs, NSString *fs,
                                         MTLPixelFormat pf, NSError **err) {
    MTLRenderPipelineDescriptor *rpd = [MTLRenderPipelineDescriptor new];
    rpd.vertexFunction = [lib newFunctionWithName:vs];
    rpd.fragmentFunction = [lib newFunctionWithName:fs];
    rpd.colorAttachments[0].pixelFormat = pf;
    return [d newRenderPipelineStateWithDescriptor:rpd error:err];
}

// ------------------------------------------------------------------ 1. Metal 3 object + mesh shaders
static int t_rw_mesh_object_shaders(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    if (![d supportsFamily:MTLGPUFamilyMetal3])
        return mt_skip(@"device does not advertise MTLGPUFamilyMetal3");

    MTLCompileOptions *opts = [MTLCompileOptions new];
    opts.languageVersion = MTLLanguageVersion3_0;
    NSString *src = rwSrc(
        @"struct Payload { float4 c0; float4 c1; };\n"
         "struct VOut { float4 pos [[position]]; float4 col; };\n"
         "using QuadMesh = metal::mesh<VOut, void, 4, 2, metal::topology::triangle>;\n"
         "[[object]] void obj_main(object_data Payload &pl [[payload]],\n"
         "                         mesh_grid_properties mgp,\n"
         "                         uint tid [[thread_position_in_threadgroup]]) {\n"
         "    if (tid == 0) {\n"
         "        pl.c0 = float4(1.0, 0.0, 0.0, 1.0);\n"
         "        pl.c1 = float4(0.0, 1.0, 0.0, 1.0);\n"
         "        mgp.set_threadgroups_per_grid(uint3(2, 1, 1));\n"
         "    }\n"
         "}\n"
         "[[mesh]] void mesh_main(QuadMesh outMesh,\n"
         "                        const object_data Payload &pl [[payload]],\n"
         "                        uint gid [[threadgroup_position_in_grid]],\n"
         "                        uint tid [[thread_position_in_threadgroup]]) {\n"
         "    if (tid == 0) {\n"
         "        float x0 = (gid == 0) ? -1.0f : 0.0f;\n"
         "        float x1 = (gid == 0) ?  0.0f : 1.0f;\n"
         "        float4 col = (gid == 0) ? pl.c0 : pl.c1;\n"
         "        outMesh.set_vertex(0, VOut{ float4(x0, -1.0f, 0.0f, 1.0f), col });\n"
         "        outMesh.set_vertex(1, VOut{ float4(x1, -1.0f, 0.0f, 1.0f), col });\n"
         "        outMesh.set_vertex(2, VOut{ float4(x0,  1.0f, 0.0f, 1.0f), col });\n"
         "        outMesh.set_vertex(3, VOut{ float4(x1,  1.0f, 0.0f, 1.0f), col });\n"
         "        outMesh.set_index(0, 0); outMesh.set_index(1, 1); outMesh.set_index(2, 2);\n"
         "        outMesh.set_index(3, 1); outMesh.set_index(4, 3); outMesh.set_index(5, 2);\n"
         "        outMesh.set_primitive_count(2);\n"
         "    }\n"
         "}\n"
         "fragment float4 fs_main(VOut in [[stage_in]]) { return in.col; }\n");
    id<MTLLibrary> lib = mt_lib_opts(src, opts, @"mesh_object_shaders");
    if (!lib) return 1;
    MTLMeshRenderPipelineDescriptor *mpd = [MTLMeshRenderPipelineDescriptor new];
    mpd.objectFunction = [lib newFunctionWithName:@"obj_main"];
    mpd.meshFunction = [lib newFunctionWithName:@"mesh_main"];
    mpd.fragmentFunction = [lib newFunctionWithName:@"fs_main"];
    mpd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm;
    mpd.payloadMemoryLength = 32;
    NSError *err = nil;
    id<MTLRenderPipelineState> ps = [d newRenderPipelineStateWithMeshDescriptor:mpd options:MTLPipelineOptionNone reflection:nil error:&err];
    if (!ps) return mt_abort(@"newRenderPipelineStateWithMeshDescriptor failed despite Metal3 family: %s",
                             err ? err.localizedDescription.UTF8String : "(no error)");

    const NSUInteger S = 32;
    id<MTLTexture> rt = rw_tex2d(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
    MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
    rpd.colorAttachments[0].texture = rt; rpd.colorAttachments[0].loadAction = MTLLoadActionClear; rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
    rpd.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 1, 1);
    id<MTLCommandBuffer> cb = [q commandBuffer];
    id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:rpd];
    [e setRenderPipelineState:ps];
    [e drawMeshThreadgroups:MTLSizeMake(1, 1, 1) threadsPerObjectThreadgroup:MTLSizeMake(1, 1, 1) threadsPerMeshThreadgroup:MTLSizeMake(1, 1, 1)];
    [e endEncoding];
    if (!mt_commit(cb, @"mesh_object_draw")) return 1;

    NSUInteger bpr = 0; NSData *img = mt_tex_read(d, q, rt, 0, 0, S, S, 4, &bpr);
    NSUInteger bad = 0;
    for (NSUInteger y = 0; y < S; y++) for (NSUInteger x = 0; x < S; x++) {
        const uint8_t *px = mt_px(img, bpr, x, y, 4);
        BOOL right = (x >= S / 2);
        if (right) { if (px[0] > 2 || px[1] < 253 || px[2] > 2 || px[3] < 252) bad++; }
        else       { if (px[0] < 253 || px[1] > 2 || px[2] > 2 || px[3] < 252) bad++; }
    }
    const uint8_t *pl = mt_px(img, bpr, 8, 16, 4), *pr = mt_px(img, bpr, 24, 16, 4);
    mt_ck(bad == 0, @"mesh+object shader: %lu/%lu pixels wrong (left=%u,%u,%u,%u right=%u,%u,%u,%u)",
          (unsigned long)bad, (unsigned long)(S * S), pl[0], pl[1], pl[2], pl[3], pr[0], pr[1], pr[2], pr[3]);
    mt_info(@"Metal 3 object+mesh pipeline: left=%u,%u,%u,%u right=%u,%u,%u,%u",
            pl[0], pl[1], pl[2], pl[3], pr[0], pr[1], pr[2], pr[3]);
    return mt_done("rw_mesh_object_shaders");
}
MT_TEST(rw_mesh_object_shaders, 60);

// ------------------------------------------------------------------ 2. CAMetalLayer nextDrawable render + readback
static int t_rw_cametallayer_drawable(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = rwSrc([NSString stringWithFormat:@"%s%s", kRWFullVS,
        "fragment float4 fs_quad(VOut in [[stage_in]], constant uint &frame [[buffer(0)]]) {\n"
        "    bool rx = in.pos.x >= 32.0f, ry = in.pos.y >= 32.0f;\n"
        "    if (frame == 0u) {\n"
        "        if (!rx && !ry) return float4(1, 0, 0, 1);\n"
        "        if ( rx && !ry) return float4(0, 1, 0, 1);\n"
        "        if (!rx &&  ry) return float4(0, 0, 1, 1);\n"
        "        return float4(1, 1, 0, 1);\n"
        "    }\n"
        "    return float4(0, 1, 1, 1);\n"
        "}\n"]);
    id<MTLLibrary> lib = mt_lib(src, @"cametallayer"); if (!lib) return 1;
    NSError *err = nil;
    id<MTLRenderPipelineState> ps = rw_rps(d, lib, @"vs_full", @"fs_quad", MTLPixelFormatBGRA8Unorm, &err);
    if (!ps) return mt_abort(@"CAMetalLayer pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?");

    CAMetalLayer *layer = [CAMetalLayer layer];
    layer.device = d;
    layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
    layer.framebufferOnly = NO;
    layer.drawableSize = CGSizeMake(64, 64);

    for (uint32_t frame = 0; frame < 2; frame++) {
        @autoreleasepool {
            id<CAMetalDrawable> drw = [layer nextDrawable];
            if (!drw || !drw.texture) return mt_abort(@"CAMetalLayer nextDrawable returned nil on frame %u", frame);
            mt_ck(drw.texture.width == 64 && drw.texture.height == 64,
                  @"drawable size=%lux%lu want 64x64", (unsigned long)drw.texture.width, (unsigned long)drw.texture.height);
            MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
            rpd.colorAttachments[0].texture = drw.texture;
            rpd.colorAttachments[0].loadAction = MTLLoadActionClear;
            rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
            rpd.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);
            id<MTLCommandBuffer> cb = [q commandBuffer];
            id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:rpd];
            [e setRenderPipelineState:ps];
            [e setFragmentBytes:&frame length:sizeof(frame) atIndex:0];
            [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
            [e endEncoding];
            if (!mt_commit(cb, frame == 0 ? @"cametallayer_f0" : @"cametallayer_f1")) return 1;

            NSUInteger bpr = 0; NSData *img = mt_tex_read(d, q, drw.texture, 0, 0, 64, 64, 4, &bpr);
            // BGRA8Unorm memory order: [0]=B, [1]=G, [2]=R, [3]=A
            if (frame == 0) {
                const uint8_t *tl = mt_px(img, bpr, 16, 16, 4); // red:   B=0,   G=0,   R=255
                const uint8_t *tr = mt_px(img, bpr, 48, 16, 4); // green: B=0,   G=255, R=0
                const uint8_t *bl = mt_px(img, bpr, 16, 48, 4); // blue:  B=255, G=0,   R=0
                const uint8_t *br = mt_px(img, bpr, 48, 48, 4); // yellow:B=0,   G=255, R=255
                mt_ck(tl[2] >= 253 && tl[1] <= 2 && tl[0] <= 2, @"f0 TL(red) BGRA=%u,%u,%u,%u", tl[0], tl[1], tl[2], tl[3]);
                mt_ck(tr[1] >= 253 && tr[2] <= 2 && tr[0] <= 2, @"f0 TR(green) BGRA=%u,%u,%u,%u", tr[0], tr[1], tr[2], tr[3]);
                mt_ck(bl[0] >= 253 && bl[1] <= 2 && bl[2] <= 2, @"f0 BL(blue) BGRA=%u,%u,%u,%u", bl[0], bl[1], bl[2], bl[3]);
                mt_ck(br[2] >= 253 && br[1] >= 253 && br[0] <= 2, @"f0 BR(yellow) BGRA=%u,%u,%u,%u", br[0], br[1], br[2], br[3]);
            } else {
                const uint8_t *c = mt_px(img, bpr, 32, 32, 4); // cyan: B=255, G=255, R=0
                mt_ck(c[0] >= 253 && c[1] >= 253 && c[2] <= 2, @"f1 center(cyan) BGRA=%u,%u,%u,%u", c[0], c[1], c[2], c[3]);
            }
        }
    }
    mt_info(@"CAMetalLayer 64x64 BGRA8Unorm 2-frame nextDrawable + render + readback exact");
    return mt_done("rw_cametallayer_drawable");
}
MT_TEST(rw_cametallayer_drawable, 60);

// ------------------------------------------------------------------ 3. CoreVideo NV12 bi-planar YCbCr -> BT.709 RGB
static int t_rw_cvmetal_nv12_ycbcr(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    const size_t W = 64, H = 64;
    NSDictionary *attrs = @{
        (id)kCVPixelBufferMetalCompatibilityKey: @YES,
        (id)kCVPixelBufferIOSurfacePropertiesKey: @{}
    };
    CVPixelBufferRef pb = NULL;
    CVReturn cr = CVPixelBufferCreate(kCFAllocatorDefault, W, H, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                                      (__bridge CFDictionaryRef)attrs, &pb);
    if (cr != kCVReturnSuccess || !pb) return mt_abort(@"CVPixelBufferCreate NV12 failed: %d", cr);

    // Fill left half with BT.709 video-range red (Y=63, Cb=102, Cr=240) and right half with green (Y=173, Cb=42, Cr=26)
    CVPixelBufferLockBaseAddress(pb, 0);
    uint8_t *yBase = CVPixelBufferGetBaseAddressOfPlane(pb, 0);
    size_t yBpr = CVPixelBufferGetBytesPerRowOfPlane(pb, 0);
    for (size_t y = 0; y < H; y++) {
        for (size_t x = 0; x < W; x++) yBase[y * yBpr + x] = (x < W / 2) ? 63 : 173;
    }
    uint8_t *uvBase = CVPixelBufferGetBaseAddressOfPlane(pb, 1);
    size_t uvBpr = CVPixelBufferGetBytesPerRowOfPlane(pb, 1);
    for (size_t y = 0; y < H / 2; y++) {
        for (size_t x = 0; x < W / 2; x++) {
            uvBase[y * uvBpr + x * 2 + 0] = (x < W / 4) ? 102 : 42;
            uvBase[y * uvBpr + x * 2 + 1] = (x < W / 4) ? 240 : 26;
        }
    }
    CVPixelBufferUnlockBaseAddress(pb, 0);

    CVMetalTextureCacheRef cache = NULL;
    cr = CVMetalTextureCacheCreate(kCFAllocatorDefault, NULL, d, NULL, &cache);
    if (cr != kCVReturnSuccess || !cache) { CVPixelBufferRelease(pb); return mt_abort(@"CVMetalTextureCacheCreate failed: %d", cr); }
    CVMetalTextureRef cvY = NULL, cvUV = NULL;
    CVReturn cr0 = CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault, cache, pb, NULL, MTLPixelFormatR8Unorm, W, H, 0, &cvY);
    CVReturn cr1 = CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault, cache, pb, NULL, MTLPixelFormatRG8Unorm, W / 2, H / 2, 1, &cvUV);
    if (cr0 != kCVReturnSuccess || cr1 != kCVReturnSuccess || !cvY || !cvUV) {
        if (cvY) CFRelease(cvY); if (cvUV) CFRelease(cvUV); CFRelease(cache); CVPixelBufferRelease(pb);
        return mt_abort(@"CVMetalTextureCacheCreateTextureFromImage failed: cr0=%d cr1=%d", cr0, cr1);
    }
    id<MTLTexture> texY = CVMetalTextureGetTexture(cvY);
    id<MTLTexture> texUV = CVMetalTextureGetTexture(cvUV);

    NSString *src = rwSrc([NSString stringWithFormat:@"%s%s", kRWFullVS,
        "fragment float4 fs_nv12(VOut in [[stage_in]], texture2d<float> tY [[texture(0)]], texture2d<float> tUV [[texture(1)]]) {\n"
        "    constexpr sampler s(filter::nearest, address::clamp_to_edge);\n"
        "    float y  = (tY.sample(s, in.uv).r - (16.0f / 255.0f)) * (255.0f / 219.0f);\n"
        "    float2 uv = (tUV.sample(s, in.uv).rg - (128.0f / 255.0f)) * (255.0f / 224.0f);\n"
        "    float r = saturate(y + 1.5748f * uv.y);\n"
        "    float g = saturate(y - 0.1873f * uv.x - 0.4681f * uv.y);\n"
        "    float b = saturate(y + 1.8556f * uv.x);\n"
        "    return float4(r, g, b, 1.0f);\n"
        "}\n"]);
    id<MTLLibrary> lib = mt_lib(src, @"cvmetal_nv12");
    if (!lib) { CFRelease(cvY); CFRelease(cvUV); CFRelease(cache); CVPixelBufferRelease(pb); return 1; }
    NSError *err = nil;
    id<MTLRenderPipelineState> ps = rw_rps(d, lib, @"vs_full", @"fs_nv12", MTLPixelFormatRGBA8Unorm, &err);
    if (!ps) { CFRelease(cvY); CFRelease(cvUV); CFRelease(cache); CVPixelBufferRelease(pb); return mt_abort(@"nv12 pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?"); }

    id<MTLTexture> rt = rw_tex2d(d, MTLPixelFormatRGBA8Unorm, W, H, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
    MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
    rpd.colorAttachments[0].texture = rt; rpd.colorAttachments[0].loadAction = MTLLoadActionClear; rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLCommandBuffer> cb = [q commandBuffer];
    id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:rpd];
    [e setRenderPipelineState:ps]; [e setFragmentTexture:texY atIndex:0]; [e setFragmentTexture:texUV atIndex:1];
    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e endEncoding];
    BOOL ok = mt_commit(cb, @"nv12_convert");
    if (ok) {
        NSUInteger bpr = 0; NSData *img = mt_tex_read(d, q, rt, 0, 0, W, H, 4, &bpr);
        const uint8_t *pl = mt_px(img, bpr, 16, 32, 4);
        const uint8_t *pr = mt_px(img, bpr, 48, 32, 4);
        mt_ck(pl[0] >= 250 && pl[1] <= 6 && pl[2] <= 6, @"NV12 left(BT.709 red)=%u,%u,%u,%u want ~255,0,0,255", pl[0], pl[1], pl[2], pl[3]);
        mt_ck(pr[0] <= 6 && pr[1] >= 250 && pr[2] <= 6, @"NV12 right(BT.709 green)=%u,%u,%u,%u want ~0,255,0,255", pr[0], pr[1], pr[2], pr[3]);
        mt_info(@"CVMetalTextureCache NV12 -> BT.709 RGB: left=%u,%u,%u right=%u,%u,%u", pl[0], pl[1], pl[2], pr[0], pr[1], pr[2]);
    }
    CFRelease(cvY); CFRelease(cvUV); CFRelease(cache); CVPixelBufferRelease(pb);
    return mt_done("rw_cvmetal_nv12_ycbcr");
}
MT_TEST(rw_cvmetal_nv12_ycbcr, 60);

// ------------------------------------------------------------------ 4. sRGB gamma roundtrip + RGB10A2 + RGBA16Float HDR
static int t_rw_srgb_and_hdr10_formats(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = rwSrc([NSString stringWithFormat:@"%s%s", kRWFullVS,
        "fragment float4 fs_srgb_w(VOut in [[stage_in]]) { return float4(0.214041f, 0.050876f, 0.735357f, 1.0f); }\n"
        "fragment float4 fs_srgb_r(VOut in [[stage_in]], texture2d<float> t [[texture(0)]]) {\n"
        "    constexpr sampler s(filter::nearest);\n"
        "    return t.sample(s, in.uv);\n"
        "}\n"
        "fragment float4 fs_rgb10(VOut in [[stage_in]]) {\n"
        "    float r = (in.pos.x < 8.0f) ? (500.0f / 1023.0f) : (501.0f / 1023.0f);\n"
        "    return float4(r, 768.0f / 1023.0f, 255.0f / 1023.0f, 2.0f / 3.0f);\n"
        "}\n"
        "fragment float4 fs_hdr16(VOut in [[stage_in]]) { return float4(2.5f, 4.0f, 0.125f, 1.0f); }\n"]);
    id<MTLLibrary> lib = mt_lib(src, @"srgb_hdr10"); if (!lib) return 1;
    NSError *err = nil;
    id<MTLRenderPipelineState> psSrgbW = rw_rps(d, lib, @"vs_full", @"fs_srgb_w", MTLPixelFormatBGRA8Unorm_sRGB, &err);
    id<MTLRenderPipelineState> psSrgbR = rw_rps(d, lib, @"vs_full", @"fs_srgb_r", MTLPixelFormatRGBA16Float, &err);
    id<MTLRenderPipelineState> ps10    = rw_rps(d, lib, @"vs_full", @"fs_rgb10",  MTLPixelFormatRGB10A2Unorm, &err);
    id<MTLRenderPipelineState> psHdr   = rw_rps(d, lib, @"vs_full", @"fs_hdr16",  MTLPixelFormatRGBA16Float, &err);
    if (!psSrgbW || !psSrgbR || !ps10 || !psHdr)
        return mt_abort(@"format pipelines failed: %s", err ? err.localizedDescription.UTF8String : "?");

    const NSUInteger S = 16;
    id<MTLTexture> tSrgb = rw_tex2d(d, MTLPixelFormatBGRA8Unorm_sRGB, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
    id<MTLTexture> tLin  = rw_tex2d(d, MTLPixelFormatRGBA16Float, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
    id<MTLTexture> t10   = rw_tex2d(d, MTLPixelFormatRGB10A2Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
    id<MTLTexture> tHdr  = rw_tex2d(d, MTLPixelFormatRGBA16Float, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);

    id<MTLCommandBuffer> cb = [q commandBuffer];
    // Pass 1: write linear -> BGRA8Unorm_sRGB (encode sRGB)
    MTLRenderPassDescriptor *p1 = [MTLRenderPassDescriptor renderPassDescriptor];
    p1.colorAttachments[0].texture = tSrgb; p1.colorAttachments[0].loadAction = MTLLoadActionClear; p1.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLRenderCommandEncoder> e1 = [cb renderCommandEncoderWithDescriptor:p1];
    [e1 setRenderPipelineState:psSrgbW]; [e1 drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e1 endEncoding];

    // Pass 2: sample BGRA8Unorm_sRGB -> RGBA16Float (decode linear)
    MTLRenderPassDescriptor *p2 = [MTLRenderPassDescriptor renderPassDescriptor];
    p2.colorAttachments[0].texture = tLin; p2.colorAttachments[0].loadAction = MTLLoadActionClear; p2.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLRenderCommandEncoder> e2 = [cb renderCommandEncoderWithDescriptor:p2];
    [e2 setRenderPipelineState:psSrgbR]; [e2 setFragmentTexture:tSrgb atIndex:0]; [e2 drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e2 endEncoding];

    // Pass 3: RGB10A2Unorm 10-bit step precision
    MTLRenderPassDescriptor *p3 = [MTLRenderPassDescriptor renderPassDescriptor];
    p3.colorAttachments[0].texture = t10; p3.colorAttachments[0].loadAction = MTLLoadActionClear; p3.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLRenderCommandEncoder> e3 = [cb renderCommandEncoderWithDescriptor:p3];
    [e3 setRenderPipelineState:ps10]; [e3 drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e3 endEncoding];

    // Pass 4: RGBA16Float HDR (>1.0 unclamped)
    MTLRenderPassDescriptor *p4 = [MTLRenderPassDescriptor renderPassDescriptor];
    p4.colorAttachments[0].texture = tHdr; p4.colorAttachments[0].loadAction = MTLLoadActionClear; p4.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLRenderCommandEncoder> e4 = [cb renderCommandEncoderWithDescriptor:p4];
    [e4 setRenderPipelineState:psHdr]; [e4 drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e4 endEncoding];

    if (!mt_commit(cb, @"srgb_hdr10")) return 1;

    // Verify encoded sRGB bytes (BGRA): linear(0.214041, 0.050876, 0.735357) -> sRGB(128, 64, 223) -> BGRA=(223, 64, 128, 255)
    NSUInteger bpr = 0; NSData *dSrgb = mt_tex_read(d, q, tSrgb, 0, 0, S, S, 4, &bpr);
    const uint8_t *sp = mt_px(dSrgb, bpr, 8, 8, 4);
    mt_ck(mt_near(sp[2], 128, 2) && mt_near(sp[1], 64, 2) && mt_near(sp[0], 223, 2) && sp[3] == 255,
          @"BGRA8Unorm_sRGB encoded BGRA=%u,%u,%u,%u want ~223,64,128,255 (linear-as-unorm bug would be 188,13,55)",
          sp[0], sp[1], sp[2], sp[3]);

    // Verify hardware sRGB -> linear decode
    NSData *dLin = mt_tex_read(d, q, tLin, 0, 0, S, S, 8, &bpr);
    const uint16_t *lp = (const uint16_t *)mt_px(dLin, bpr, 8, 8, 8);
    float lr = mt_half_to_float(lp[0]), lg = mt_half_to_float(lp[1]), lb = mt_half_to_float(lp[2]);
    mt_ck(fabsf(lr - 0.214041f) < 0.01f && fabsf(lg - 0.050876f) < 0.01f && fabsf(lb - 0.735357f) < 0.015f,
          @"sRGB->linear decode=%.4f,%.4f,%.4f want 0.2140,0.0509,0.7354", lr, lg, lb);

    // Verify RGB10A2Unorm distinguishes 500 vs 501 (bits 0..9=R, 10..19=G, 20..29=B, 30..31=A)
    NSData *d10 = mt_tex_read(d, q, t10, 0, 0, S, S, 4, &bpr);
    uint32_t wL = *(const uint32_t *)mt_px(d10, bpr, 4, 8, 4);
    uint32_t wR = *(const uint32_t *)mt_px(d10, bpr, 12, 8, 4);
    uint32_t rL = wL & 0x3FFu, rR = wR & 0x3FFu, gL = (wL >> 10) & 0x3FFu, bL = (wL >> 20) & 0x3FFu, aL = (wL >> 30) & 0x3u;
    mt_ck(rL == 500 && rR == 501 && gL == 768 && bL == 255 && aL == 2,
          @"RGB10A2Unorm got L=(%u,%u,%u,%u) R_r=%u want L=(500,768,255,2) R_r=501", rL, gL, bL, aL, rR);

    // Verify RGBA16Float HDR unclamped > 1.0
    NSData *dHdr = mt_tex_read(d, q, tHdr, 0, 0, S, S, 8, &bpr);
    const uint16_t *hp = (const uint16_t *)mt_px(dHdr, bpr, 8, 8, 8);
    float hr = mt_half_to_float(hp[0]), hg = mt_half_to_float(hp[1]), hb = mt_half_to_float(hp[2]), ha = mt_half_to_float(hp[3]);
    mt_ck(fabsf(hr - 2.5f) < 0.01f && fabsf(hg - 4.0f) < 0.01f && fabsf(hb - 0.125f) < 0.005f && fabsf(ha - 1.0f) < 0.01f,
          @"RGBA16Float HDR=%.3f,%.3f,%.3f,%.3f want 2.5,4.0,0.125,1.0", hr, hg, hb, ha);

    mt_info(@"sRGB BGRA=%u,%u,%u -> lin(%.3f,%.3f,%.3f); RGB10A2 r=%u/%u g=%u b=%u a=%u; HDR16F=(%.2f,%.2f,%.3f)",
            sp[0], sp[1], sp[2], lr, lg, lb, rL, rR, gL, bL, aL, hr, hg, hb);
    return mt_done("rw_srgb_and_hdr10_formats");
}
MT_TEST(rw_srgb_and_hdr10_formats, 60);

// ------------------------------------------------------------------ 5. 4x MSAA diagonal subpixel coverage + texture2d_ms::read
static int t_rw_msaa_subpixel_and_tex2dms(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    if (![d supportsTextureSampleCount:4]) return mt_skip(@"4x MSAA not supported");
    NSString *src = rwSrc(
        @"struct VOut { float4 pos [[position]]; };\n"
         "vertex VOut vs_diag(uint vid [[vertex_id]]) {\n"
         "    float2 p[3] = { float2(-1.0, -1.0), float2(1.0, -1.0), float2(-1.0, 1.0) };\n"
         "    VOut o; o.pos = float4(p[vid], 0.0, 1.0); return o;\n"
         "}\n"
         "fragment float4 fs_red(VOut in [[stage_in]]) { return float4(1.0, 0.0, 0.0, 1.0); }\n"
         "kernel void k_ms_check(texture2d_ms<float> ms [[texture(0)]],\n"
         "                       device float *avgR [[buffer(0)]],\n"
         "                       device uint *litCount [[buffer(1)]],\n"
         "                       uint2 g [[thread_position_in_grid]]) {\n"
         "    if (g.x >= 32u || g.y >= 32u) return;\n"
         "    float sum = 0.0f; uint lit = 0u;\n"
         "    for (uint s = 0u; s < 4u; s++) {\n"
         "        float r = ms.read(g, s).r;\n"
         "        sum += r;\n"
         "        if (r > 0.5f) lit++;\n"
         "    }\n"
         "    avgR[g.y * 32u + g.x] = sum * 0.25f;\n"
         "    litCount[g.y * 32u + g.x] = lit;\n"
         "}\n");
    id<MTLLibrary> lib = mt_lib(src, @"msaa_subpixel"); if (!lib) return 1;
    NSError *err = nil;
    MTLRenderPipelineDescriptor *rpd = [MTLRenderPipelineDescriptor new];
    rpd.vertexFunction = [lib newFunctionWithName:@"vs_diag"];
    rpd.fragmentFunction = [lib newFunctionWithName:@"fs_red"];
    rpd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm;
    rpd.rasterSampleCount = 4;
    id<MTLRenderPipelineState> rps = [d newRenderPipelineStateWithDescriptor:rpd error:&err];
    id<MTLComputePipelineState> cps = mt_cps(lib, @"k_ms_check");
    if (!rps || !cps) return mt_abort(@"msaa pipelines failed: %s", err ? err.localizedDescription.UTF8String : "?");

    const NSUInteger S = 32;
    MTLTextureDescriptor *msd = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:S height:S mipmapped:NO];
    msd.textureType = MTLTextureType2DMultisample;
    msd.sampleCount = 4;
    msd.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    msd.storageMode = MTLStorageModePrivate;
    id<MTLTexture> msTex = [d newTextureWithDescriptor:msd];
    id<MTLTexture> resTex = rw_tex2d(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
    id<MTLBuffer> avgBuf = [d newBufferWithLength:S * S * sizeof(float) options:MTLResourceStorageModeShared];
    id<MTLBuffer> litBuf = [d newBufferWithLength:S * S * sizeof(uint32_t) options:MTLResourceStorageModeShared];
    if (!msTex || !resTex) return mt_abort(@"MSAA textures alloc failed");

    MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
    rp.colorAttachments[0].texture = msTex;
    rp.colorAttachments[0].resolveTexture = resTex;
    rp.colorAttachments[0].loadAction = MTLLoadActionClear;
    rp.colorAttachments[0].storeAction = MTLStoreActionStoreAndMultisampleResolve;
    rp.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);

    id<MTLCommandBuffer> cb = [q commandBuffer];
    id<MTLRenderCommandEncoder> re = [cb renderCommandEncoderWithDescriptor:rp];
    [re setRenderPipelineState:rps];
    [re drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [re endEncoding];
    id<MTLComputeCommandEncoder> ce = [cb computeCommandEncoder];
    [ce setComputePipelineState:cps];
    [ce setTexture:msTex atIndex:0];
    [ce setBuffer:avgBuf offset:0 atIndex:0];
    [ce setBuffer:litBuf offset:0 atIndex:1];
    [ce dispatchThreads:MTLSizeMake(S, S, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)];
    [ce endEncoding];
    if (!mt_commit(cb, @"msaa_subpixel")) return 1;

    NSUInteger bpr = 0; NSData *img = mt_tex_read(d, q, resTex, 0, 0, S, S, 4, &bpr);
    const float *avg = avgBuf.contents;
    const uint32_t *lit = litBuf.contents;
    NSUInteger partialRes = 0, partialMs = 0, mismatch = 0, fullLit = 0, fullEmpty = 0;
    for (NSUInteger y = 0; y < S; y++) for (NSUInteger x = 0; x < S; x++) {
        uint8_t rByte = mt_px(img, bpr, x, y, 4)[0];
        uint32_t lc = lit[y * S + x];
        float msAvgByte = avg[y * S + x] * 255.0f;
        if (rByte > 10 && rByte < 245) partialRes++;
        if (lc >= 1 && lc <= 3) partialMs++;
        if (lc == 4) fullLit++;
        if (lc == 0) fullEmpty++;
        if (fabsf((float)rByte - msAvgByte) > 2.5f) mismatch++;
    }
    mt_ck(partialRes >= 16, @"resolved MSAA diagonal has only %lu partial-coverage pixels (expected >=16 — MSAA resolve may be aliased 1x)", (unsigned long)partialRes);
    mt_ck(partialMs >= 16, @"texture2d_ms::read found only %lu partial-coverage pixels (expected >=16)", (unsigned long)partialMs);
    mt_ck(mismatch == 0, @"texture2d_ms average disagreed with hardware MSAA resolve on %lu/%lu pixels", (unsigned long)mismatch, (unsigned long)(S * S));
    mt_ck(fullLit > 400 && fullEmpty > 400, @"unexpected coverage balance: fullLit=%lu fullEmpty=%lu", (unsigned long)fullLit, (unsigned long)fullEmpty);
    mt_info(@"4x MSAA diagonal: partialResolve=%lu partialTex2DMS=%lu fullLit=%lu fullEmpty=%lu mismatch=%lu",
            (unsigned long)partialRes, (unsigned long)partialMs, (unsigned long)fullLit, (unsigned long)fullEmpty, (unsigned long)mismatch);
    return mt_done("rw_msaa_subpixel_and_tex2dms");
}
MT_TEST(rw_msaa_subpixel_and_tex2dms, 60);

// ------------------------------------------------------------------ 6. BC1, BC3, BC5, BC7 (mode 6) real interpolated decode
static void bc_put_bits(uint8_t *dst, int *bitPos, uint32_t val, int count) {
    for (int i = 0; i < count; i++) {
        int b = *bitPos;
        if ((val >> i) & 1u) dst[b >> 3] |= (uint8_t)(1u << (b & 7));
        (*bitPos)++;
    }
}

static int t_rw_bc_formats_bc1_bc3_bc5_bc7(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    if (!d.supportsBCTextureCompression) return mt_skip(@"supportsBCTextureCompression == NO");

    // BC1 block (8 B): c0=0xF800 (red 255,0,0), c1=0x001F (blue 0,0,255), c0>c1 => 4-color mode
    // Indices per row: col0=0(red), col1=1(blue), col2=2(2/3 red + 1/3 blue = 170,0,85), col3=3(1/3 red + 2/3 blue = 85,0,170)
    uint8_t bc1[8] = { 0x00, 0xF8, 0x1F, 0x00, 0xE4, 0xE4, 0xE4, 0xE4 };

    // BC3 block (16 B): alpha endpoints a0=240, a1=30 (8-level interp), alpha indices per row: col0=0(240), col1=1(30), col2=2(210), col3=4(150)
    // Color: white (0xFFFF) / black (0x0000), index 0 (white) everywhere
    uint8_t bc3[16]; memset(bc3, 0, sizeof(bc3));
    bc3[0] = 240; bc3[1] = 30;
    int bp = 16;
    const uint32_t aIdx[4] = { 0, 1, 2, 4 };
    for (int y = 0; y < 4; y++) for (int x = 0; x < 4; x++) bc_put_bits(bc3, &bp, aIdx[x], 3);
    bc3[8] = 0xFF; bc3[9] = 0xFF; bc3[10] = 0x00; bc3[11] = 0x00;

    // BC5_RGUnorm block (16 B): R=(240, 30) with same indices {0,1,2,4}; G=(200, 60) with indices {0,1,3,5}
    // G values: idx0=200, idx1=60, idx3=(5*200+2*60)/7=160, idx5=(3*200+4*60)/7=120
    uint8_t bc5[16]; memset(bc5, 0, sizeof(bc5));
    bc5[0] = 240; bc5[1] = 30;
    bp = 16;
    for (int y = 0; y < 4; y++) for (int x = 0; x < 4; x++) bc_put_bits(bc5, &bp, aIdx[x], 3);
    bc5[8] = 200; bc5[9] = 60;
    bp = 80;
    const uint32_t gIdx[4] = { 0, 1, 3, 5 };
    for (int y = 0; y < 4; y++) for (int x = 0; x < 4; x++) bc_put_bits(bc5, &bp, gIdx[x], 3);

    // BC7 Mode 6 block (16 B): 7-bit RGBA endpoints + 1 p-bit each, 4-bit indices (anchor idx 0 has 3 bits)
    // ep0 (p=0): R=120->240, G=20->40, B=10->20, A=127->254
    // ep1 (p=1): R=20->41,   G=110->221, B=120->241, A=60->121
    // Col indices: col0=0 (ep0), col1=15 (ep1), col2=5 (~21/64 toward ep1), col3=10 (~43/64 toward ep1)
    uint8_t bc7[16]; memset(bc7, 0, sizeof(bc7));
    bp = 0;
    bc_put_bits(bc7, &bp, 0x40u, 7);  // mode 6: 0000001 -> bit 6 set
    bc_put_bits(bc7, &bp, 120u, 7); bc_put_bits(bc7, &bp, 20u, 7);   // R0, R1
    bc_put_bits(bc7, &bp, 20u, 7);  bc_put_bits(bc7, &bp, 110u, 7);  // G0, G1
    bc_put_bits(bc7, &bp, 10u, 7);  bc_put_bits(bc7, &bp, 120u, 7);  // B0, B1
    bc_put_bits(bc7, &bp, 127u, 7); bc_put_bits(bc7, &bp, 60u, 7);   // A0, A1
    bc_put_bits(bc7, &bp, 0u, 1);   bc_put_bits(bc7, &bp, 1u, 1);    // P0=0, P1=1
    const uint32_t b7Idx[4] = { 0, 15, 5, 10 };
    for (int y = 0; y < 4; y++) for (int x = 0; x < 4; x++) {
        int bits = (y == 0 && x == 0) ? 3 : 4;
        bc_put_bits(bc7, &bp, b7Idx[x], bits);
    }

    id<MTLTexture> t1 = rw_tex2d(d, MTLPixelFormatBC1_RGBA, 4, 4, MTLTextureUsageShaderRead, MTLStorageModeShared);
    id<MTLTexture> t3 = rw_tex2d(d, MTLPixelFormatBC3_RGBA, 4, 4, MTLTextureUsageShaderRead, MTLStorageModeShared);
    id<MTLTexture> t5 = rw_tex2d(d, MTLPixelFormatBC5_RGUnorm, 4, 4, MTLTextureUsageShaderRead, MTLStorageModeShared);
    id<MTLTexture> t7 = rw_tex2d(d, MTLPixelFormatBC7_RGBAUnorm, 4, 4, MTLTextureUsageShaderRead, MTLStorageModeShared);
    if (!t1 || !t3 || !t5 || !t7) return mt_abort(@"BC texture creation failed");
    [t1 replaceRegion:MTLRegionMake2D(0, 0, 4, 4) mipmapLevel:0 withBytes:bc1 bytesPerRow:8];
    [t3 replaceRegion:MTLRegionMake2D(0, 0, 4, 4) mipmapLevel:0 withBytes:bc3 bytesPerRow:16];
    [t5 replaceRegion:MTLRegionMake2D(0, 0, 4, 4) mipmapLevel:0 withBytes:bc5 bytesPerRow:16];
    [t7 replaceRegion:MTLRegionMake2D(0, 0, 4, 4) mipmapLevel:0 withBytes:bc7 bytesPerRow:16];

    NSString *src = rwSrc(
        @"kernel void k_bc(texture2d<float> t1 [[texture(0)]], texture2d<float> t3 [[texture(1)]],\n"
         "                 texture2d<float> t5 [[texture(2)]], texture2d<float> t7 [[texture(3)]],\n"
         "                 device float4 *out [[buffer(0)]], uint2 g [[thread_position_in_grid]]) {\n"
         "    if (g.x >= 4u || g.y >= 4u) return;\n"
         "    uint idx = g.y * 4u + g.x;\n"
         "    out[0 * 16 + idx] = t1.read(g);\n"
         "    out[1 * 16 + idx] = t3.read(g);\n"
         "    out[2 * 16 + idx] = t5.read(g);\n"
         "    out[3 * 16 + idx] = t7.read(g);\n"
         "}\n");
    id<MTLLibrary> lib = mt_lib(src, @"bc_formats"); if (!lib) return 1;
    id<MTLComputePipelineState> cps = mt_cps(lib, @"k_bc"); if (!cps) return 1;
    id<MTLBuffer> out = [d newBufferWithLength:4 * 16 * 16 options:MTLResourceStorageModeShared];
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> ce = [cb computeCommandEncoder];
    [ce setComputePipelineState:cps];
    [ce setTexture:t1 atIndex:0]; [ce setTexture:t3 atIndex:1]; [ce setTexture:t5 atIndex:2]; [ce setTexture:t7 atIndex:3];
    [ce setBuffer:out offset:0 atIndex:0];
    [ce dispatchThreads:MTLSizeMake(4, 4, 1) threadsPerThreadgroup:MTLSizeMake(4, 4, 1)];
    [ce endEncoding];
    if (!mt_commit(cb, @"bc_decode")) return 1;

    const float *f = out.contents;
    const int bc1WantR[4] = { 255, 0, 170, 85 }, bc1WantB[4] = { 0, 255, 85, 170 };
    const int bc3WantA[4] = { 240, 30, 210, 150 };
    const int bc5WantG[4] = { 200, 60, 160, 120 };
    // BC7 weights for 4-bit indices {0, 15, 5, 10}: {0, 64, 21, 43}
    const int b7w[4] = { 0, 64, 21, 43 };
    NSUInteger bad1 = 0, bad3 = 0, bad5 = 0, bad7 = 0;
    for (int y = 0; y < 4; y++) for (int x = 0; x < 4; x++) {
        int i = y * 4 + x;
        const float *p1 = f + (0 * 16 + i) * 4;
        if (!mt_near((int)lroundf(p1[0] * 255), bc1WantR[x], 4) || !mt_near((int)lroundf(p1[2] * 255), bc1WantB[x], 4)) bad1++;
        const float *p3 = f + (1 * 16 + i) * 4;
        if (!mt_near((int)lroundf(p3[3] * 255), bc3WantA[x], 4) || !mt_near((int)lroundf(p3[0] * 255), 255, 3)) bad3++;
        const float *p5 = f + (2 * 16 + i) * 4;
        if (!mt_near((int)lroundf(p5[0] * 255), bc3WantA[x], 4) || !mt_near((int)lroundf(p5[1] * 255), bc5WantG[x], 4)) bad5++;
        const float *p7 = f + (3 * 16 + i) * 4;
        int wr = ((64 - b7w[x]) * 240 + b7w[x] * 41 + 32) >> 6;
        int wg = ((64 - b7w[x]) * 40  + b7w[x] * 221 + 32) >> 6;
        int wb = ((64 - b7w[x]) * 20  + b7w[x] * 241 + 32) >> 6;
        int wa = ((64 - b7w[x]) * 254 + b7w[x] * 121 + 32) >> 6;
        if (!mt_near((int)lroundf(p7[0] * 255), wr, 4) || !mt_near((int)lroundf(p7[1] * 255), wg, 4) ||
            !mt_near((int)lroundf(p7[2] * 255), wb, 4) || !mt_near((int)lroundf(p7[3] * 255), wa, 4)) bad7++;
    }
    mt_ck(bad1 == 0, @"BC1_RGBA interpolated decode: %lu/16 wrong", (unsigned long)bad1);
    mt_ck(bad3 == 0, @"BC3_RGBA interpolated alpha decode: %lu/16 wrong", (unsigned long)bad3);
    mt_ck(bad5 == 0, @"BC5_RGUnorm dual-channel decode: %lu/16 wrong", (unsigned long)bad5);
    mt_ck(bad7 == 0, @"BC7_RGBAUnorm mode-6 interpolated decode: %lu/16 wrong", (unsigned long)bad7);
    mt_info(@"BC1/BC3/BC5/BC7 interpolated decode bad counts: bc1=%lu bc3=%lu bc5=%lu bc7=%lu",
            (unsigned long)bad1, (unsigned long)bad3, (unsigned long)bad5, (unsigned long)bad7);
    return mt_done("rw_bc_formats_bc1_bc3_bc5_bc7");
}
MT_TEST(rw_bc_formats_bc1_bc3_bc5_bc7, 60);

// ------------------------------------------------------------------ 7. MSL SIMD shuffle / ballot / prefix / divergent reduction
static int t_rw_msl_simd_shuffle_ballot(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = rwSrc(
        @"struct Out { uint swidth; uint shuf_xor; uint shuf_dn; uint prefix; uint ballot_ok; uint div_sum; };\n"
         "kernel void k_simd(device Out *out [[buffer(0)]],\n"
         "                   uint gid [[thread_position_in_grid]],\n"
         "                   uint lane [[thread_index_in_simdgroup]],\n"
         "                   uint swidth [[threads_per_simdgroup]]) {\n"
         "    uint sx = simd_shuffle_xor(lane, 1u);\n"
         "    uint sd = simd_shuffle_down(lane, 1u);\n"
         "    uint pf = simd_prefix_exclusive_sum(1u);\n"
         "    uint64_t bm = (uint64_t)simd_ballot((lane & 1u) == 0u);\n"
         "    uint want_bit = ((lane & 1u) == 0u) ? 1u : 0u;\n"
         "    uint got_bit = uint((bm >> lane) & 1ull);\n"
         "    uint half_w = swidth / 2u;\n"
         "    uint dsum = 0u;\n"
         "    if (lane < half_w) {\n"
         "        dsum = simd_sum(1u);\n"
         "    } else {\n"
         "        dsum = simd_sum(2u);\n"
         "    }\n"
         "    out[gid] = Out{ swidth, sx, sd, pf, (got_bit == want_bit) ? 1u : 0u, dsum };\n"
         "}\n");
    id<MTLLibrary> lib = mt_lib(src, @"msl_simd"); if (!lib) return 1;
    id<MTLComputePipelineState> cps = mt_cps(lib, @"k_simd"); if (!cps) return 1;
    const NSUInteger N = 256;
    struct SimdOut { uint32_t swidth, shuf_xor, shuf_dn, prefix, ballot_ok, div_sum; };
    id<MTLBuffer> out = [d newBufferWithLength:N * sizeof(struct SimdOut) options:MTLResourceStorageModeShared];
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> ce = [cb computeCommandEncoder];
    [ce setComputePipelineState:cps]; [ce setBuffer:out offset:0 atIndex:0];
    [ce dispatchThreads:MTLSizeMake(N, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
    [ce endEncoding];
    if (!mt_commit(cb, @"msl_simd")) return 1;

    const struct SimdOut *o = out.contents;
    uint32_t sw = o[0].swidth;
    mt_ck(sw >= 8 && sw <= 64 && (sw & (sw - 1)) == 0, @"unexpected simd width %u", sw);
    NSUInteger badXor = 0, badDn = 0, badPf = 0, badBal = 0, badDiv = 0;
    for (uint32_t i = 0; i < N; i++) {
        uint32_t lane = i % sw;
        if (o[i].shuf_xor != (lane ^ 1u)) badXor++;
        if (lane + 1 < sw && o[i].shuf_dn != lane + 1) badDn++;
        if (o[i].prefix != lane) badPf++;
        if (o[i].ballot_ok != 1u) badBal++;
        uint32_t wantDiv = (lane < sw / 2u) ? (sw / 2u) : sw;
        if (o[i].div_sum != wantDiv) badDiv++;
    }
    mt_ck(badXor == 0, @"simd_shuffle_xor failed on %lu/%lu threads", (unsigned long)badXor, (unsigned long)N);
    mt_ck(badDn == 0, @"simd_shuffle_down failed on %lu/%lu threads", (unsigned long)badDn, (unsigned long)N);
    mt_ck(badPf == 0, @"simd_prefix_exclusive_sum failed on %lu/%lu threads", (unsigned long)badPf, (unsigned long)N);
    mt_ck(badBal == 0, @"simd_ballot failed on %lu/%lu threads", (unsigned long)badBal, (unsigned long)N);
    mt_ck(badDiv == 0, @"divergent simd_sum failed on %lu/%lu threads (t0=%u tHalf=%u want %u/%u)",
          (unsigned long)badDiv, (unsigned long)N, o[0].div_sum, o[sw / 2].div_sum, sw / 2, sw);
    mt_info(@"SIMD width=%u: shuffle_xor/down/prefix/ballot/divergent_sum all exact across %lu threads", sw, (unsigned long)N);
    return mt_done("rw_msl_simd_shuffle_ballot");
}
MT_TEST(rw_msl_simd_shuffle_ballot, 60);

// ------------------------------------------------------------------ 8. Fragment dfdx/dfdy, discard_fragment(), [[depth(any)]]
static int t_rw_msl_fragment_derivatives_discard_depth(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = rwSrc(
        @"struct VOut { float4 pos [[position]]; float2 val; };\n"
         "vertex VOut vs_p1(uint vid [[vertex_id]]) {\n"
         "    float2 p[3] = { float2(-1.0, -1.0), float2(3.0, -1.0), float2(-1.0, 3.0) };\n"
         "    VOut o; o.pos = float4(p[vid], 0.5, 1.0);\n"
         "    // Over 32x32 target: u spans [0..32] => dfdx(u)=1.0, v spans [0..64] => dfdy(v)=-2.0 (Metal NDC y-up -> screen y-down)\n"
         "    float2 uv = p[vid] * 0.5 + 0.5;\n"
         "    o.val = float2(uv.x * 32.0f, (1.0f - uv.y) * 64.0f);\n"
         "    return o;\n"
         "}\n"
         "struct FOut { float4 col [[color(0)]]; float depth [[depth(any)]]; };\n"
         "fragment FOut fs_p1(VOut in [[stage_in]]) {\n"
         "    float gx = dfdx(in.val.x);\n"
         "    float gy = dfdy(in.val.y);\n"
         "    if (in.pos.x >= 12.0f && in.pos.x < 20.0f && in.pos.y >= 4.0f && in.pos.y < 12.0f) {\n"
         "        discard_fragment();\n"
         "    }\n"
         "    FOut o;\n"
         "    o.col = float4(saturate(gx * 0.25f), saturate(gy * 0.25f), 0.5f, 1.0f);\n"
         "    o.depth = (in.pos.x < 16.0f) ? 0.25f : 0.75f;\n"
         "    return o;\n"
         "}\n"
         "vertex VOut vs_p2(uint vid [[vertex_id]]) {\n"
         "    // Covers bottom half only (NDC y in [-1, 0] => screen y in [16, 32]), depth = 0.5\n"
         "    float2 p[6] = { float2(-1,-1), float2(1,-1), float2(-1,0), float2(1,-1), float2(1,0), float2(-1,0) };\n"
         "    VOut o; o.pos = float4(p[vid], 0.5, 1.0); o.val = 0; return o;\n"
         "}\n"
         "fragment float4 fs_p2(VOut in [[stage_in]]) { return float4(0.0, 1.0, 0.0, 1.0); }\n");
    id<MTLLibrary> lib = mt_lib(src, @"frag_deriv_discard_depth"); if (!lib) return 1;
    NSError *err = nil;
    MTLRenderPipelineDescriptor *d1 = [MTLRenderPipelineDescriptor new];
    d1.vertexFunction = [lib newFunctionWithName:@"vs_p1"]; d1.fragmentFunction = [lib newFunctionWithName:@"fs_p1"];
    d1.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm; d1.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float;
    id<MTLRenderPipelineState> ps1 = [d newRenderPipelineStateWithDescriptor:d1 error:&err];
    MTLRenderPipelineDescriptor *d2 = [MTLRenderPipelineDescriptor new];
    d2.vertexFunction = [lib newFunctionWithName:@"vs_p2"]; d2.fragmentFunction = [lib newFunctionWithName:@"fs_p2"];
    d2.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA8Unorm; d2.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float;
    id<MTLRenderPipelineState> ps2 = [d newRenderPipelineStateWithDescriptor:d2 error:&err];
    if (!ps1 || !ps2) return mt_abort(@"deriv/depth pipelines failed: %s", err ? err.localizedDescription.UTF8String : "?");

    MTLDepthStencilDescriptor *dsd = [MTLDepthStencilDescriptor new];
    dsd.depthCompareFunction = MTLCompareFunctionLess; dsd.depthWriteEnabled = YES;
    id<MTLDepthStencilState> dss = [d newDepthStencilStateWithDescriptor:dsd];

    const NSUInteger S = 32;
    id<MTLTexture> col = rw_tex2d(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
    id<MTLTexture> dep = rw_tex2d(d, MTLPixelFormatDepth32Float, S, S, MTLTextureUsageRenderTarget, MTLStorageModePrivate);
    MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
    rp.colorAttachments[0].texture = col; rp.colorAttachments[0].loadAction = MTLLoadActionClear; rp.colorAttachments[0].storeAction = MTLStoreActionStore;
    rp.colorAttachments[0].clearColor = MTLClearColorMake(0.0, 0.0, 1.0, 1.0);
    rp.depthAttachment.texture = dep; rp.depthAttachment.loadAction = MTLLoadActionClear; rp.depthAttachment.storeAction = MTLStoreActionDontCare;
    rp.depthAttachment.clearDepth = 1.0;

    id<MTLCommandBuffer> cb = [q commandBuffer];
    id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:rp];
    [e setDepthStencilState:dss];
    [e setRenderPipelineState:ps1]; [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [e setRenderPipelineState:ps2]; [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6];
    [e endEncoding];
    if (!mt_commit(cb, @"frag_deriv_discard_depth")) return 1;

    NSUInteger bpr = 0; NSData *img = mt_tex_read(d, q, col, 0, 0, S, S, 4, &bpr);
    // Top-left (4,8): dfdx=1.0->0.25(64), dfdy=2.0->0.50(128), B=0.5(128)
    const uint8_t *pDer = mt_px(img, bpr, 4, 8, 4);
    // Hole (16,8): discarded -> clear blue (0,0,255,255)
    const uint8_t *pHole = mt_px(img, bpr, 16, 8, 4);
    // Bottom-left (8,24): custom depth=0.25 beat pass2 z=0.5 -> stays pDer (~64,128,128)
    const uint8_t *pBL = mt_px(img, bpr, 8, 24, 4);
    // Bottom-right (24,24): custom depth=0.75 lost to pass2 z=0.5 -> green (0,255,0)
    const uint8_t *pBR = mt_px(img, bpr, 24, 24, 4);

    mt_ck(mt_near(pDer[0], 64, 3) && mt_near(pDer[1], 128, 3) && mt_near(pDer[2], 128, 3),
          @"dfdx/dfdy pixel=%u,%u,%u want ~64,128,128", pDer[0], pDer[1], pDer[2]);
    mt_ck(pHole[0] <= 2 && pHole[1] <= 2 && pHole[2] >= 253,
          @"discard_fragment hole=%u,%u,%u want clear blue 0,0,255", pHole[0], pHole[1], pHole[2]);
    mt_ck(mt_near(pBL[0], 64, 3) && mt_near(pBL[1], 128, 3) && mt_near(pBL[2], 128, 3),
          @"custom depth=0.25 bottom-left=%u,%u,%u want pass1 ~64,128,128", pBL[0], pBL[1], pBL[2]);
    mt_ck(pBR[0] <= 2 && pBR[1] >= 253 && pBR[2] <= 2,
          @"custom depth=0.75 bottom-right=%u,%u,%u want pass2 green 0,255,0", pBR[0], pBR[1], pBR[2]);
    mt_info(@"dfdx/dfdy=%u,%u,%u hole=%u,%u,%u depth0.25=%u,%u,%u depth0.75=%u,%u,%u",
            pDer[0], pDer[1], pDer[2], pHole[0], pHole[1], pHole[2], pBL[0], pBL[1], pBL[2], pBR[0], pBR[1], pBR[2]);
    return mt_done("rw_msl_fragment_derivatives_discard_depth");
}
MT_TEST(rw_msl_fragment_derivatives_discard_depth, 60);

// ------------------------------------------------------------------ 9. Layered rendering ([[render_target_array_index]])
static int t_rw_layered_render_target_array(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = rwSrc(
        @"struct VOut { float4 pos [[position]]; uint layer [[render_target_array_index]]; float4 col; };\n"
         "vertex VOut vs_layer(uint vid [[vertex_id]], uint iid [[instance_id]]) {\n"
         "    float2 p[3] = { float2(-1,-1), float2(3,-1), float2(-1,3) };\n"
         "    float4 cols[4] = { float4(1,0,0,1), float4(0,1,0,1), float4(0,0,1,1), float4(1,1,0,1) };\n"
         "    VOut o; o.pos = float4(p[vid], 0, 1); o.layer = iid; o.col = cols[iid & 3u]; return o;\n"
         "}\n"
         "fragment float4 fs_layer(VOut in [[stage_in]]) { return in.col; }\n");
    id<MTLLibrary> lib = mt_lib(src, @"layered_rt"); if (!lib) return 1;
    NSError *err = nil;
    id<MTLRenderPipelineState> ps = rw_rps(d, lib, @"vs_layer", @"fs_layer", MTLPixelFormatRGBA8Unorm, &err);
    if (!ps) return mt_abort(@"layered pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?");

    const NSUInteger S = 16, LAYERS = 4;
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:S height:S mipmapped:NO];
    td.textureType = MTLTextureType2DArray; td.arrayLength = LAYERS;
    td.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead; td.storageMode = MTLStorageModePrivate;
    id<MTLTexture> arr = [d newTextureWithDescriptor:td];
    if (!arr) return mt_abort(@"2D array RT alloc failed");

    MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
    rp.renderTargetArrayLength = LAYERS;
    rp.colorAttachments[0].texture = arr;
    rp.colorAttachments[0].loadAction = MTLLoadActionClear;
    rp.colorAttachments[0].storeAction = MTLStoreActionStore;
    rp.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);

    NSUInteger bpr = 256, sliceBytes = bpr * S;
    id<MTLBuffer> readback = [d newBufferWithLength:sliceBytes * LAYERS options:MTLResourceStorageModeShared];
    id<MTLCommandBuffer> cb = [q commandBuffer];
    id<MTLRenderCommandEncoder> re = [cb renderCommandEncoderWithDescriptor:rp];
    [re setRenderPipelineState:ps];
    [re drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3 instanceCount:LAYERS];
    [re endEncoding];
    id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder];
    for (NSUInteger s = 0; s < LAYERS; s++) {
        [be copyFromTexture:arr sourceSlice:s sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0)
                 sourceSize:MTLSizeMake(S, S, 1) toBuffer:readback destinationOffset:s * sliceBytes
         destinationBytesPerRow:bpr destinationBytesPerImage:sliceBytes];
    }
    [be endEncoding];
    if (!mt_commit(cb, @"layered_rt")) return 1;

    const uint8_t want[4][3] = { {255,0,0}, {0,255,0}, {0,0,255}, {255,255,0} };
    const uint8_t *base = readback.contents;
    NSUInteger bad = 0;
    for (NSUInteger s = 0; s < LAYERS; s++) {
        for (NSUInteger y = 0; y < S; y++) for (NSUInteger x = 0; x < S; x++) {
            const uint8_t *px = base + s * sliceBytes + y * bpr + x * 4;
            if (!mt_near(px[0], want[s][0], 2) || !mt_near(px[1], want[s][1], 2) || !mt_near(px[2], want[s][2], 2)) bad++;
        }
    }
    mt_ck(bad == 0, @"layered 4-slice RT array: %lu/%lu pixels wrong (s0=%u,%u,%u s1=%u,%u,%u s2=%u,%u,%u s3=%u,%u,%u)",
          (unsigned long)bad, (unsigned long)(LAYERS * S * S),
          base[0], base[1], base[2],
          base[sliceBytes+0], base[sliceBytes+1], base[sliceBytes+2],
          base[2*sliceBytes+0], base[2*sliceBytes+1], base[2*sliceBytes+2],
          base[3*sliceBytes+0], base[3*sliceBytes+1], base[3*sliceBytes+2]);
    mt_info(@"4-slice layered render target array exact across all %lu pixels", (unsigned long)(LAYERS * S * S));
    return mt_done("rw_layered_render_target_array");
}
MT_TEST(rw_layered_render_target_array, 60);

// ------------------------------------------------------------------ 10. Compute -> Render -> Compute cross-stage hazard in 1 CB
static int t_rw_compute_render_cross_hazard(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = rwSrc(
        @"struct VIn { float2 pos; float2 uv; };\n"
         "struct VOut { float4 pos [[position]]; float2 uv; };\n"
         "kernel void k_gen(device VIn *vb [[buffer(0)]], texture2d<float, access::write> tex [[texture(0)]],\n"
         "                  uint2 g [[thread_position_in_grid]]) {\n"
         "    if (g.x == 0u && g.y == 0u) {\n"
         "        vb[0] = VIn{ float2(-1,-1), float2(0,1) }; vb[1] = VIn{ float2(1,-1), float2(1,1) }; vb[2] = VIn{ float2(-1,1), float2(0,0) };\n"
         "        vb[3] = VIn{ float2( 1,-1), float2(1,1) }; vb[4] = VIn{ float2(1, 1), float2(1,0) }; vb[5] = VIn{ float2(-1,1), float2(0,0) };\n"
         "    }\n"
         "    if (g.x < 32u && g.y < 32u) {\n"
         "        tex.write(float4(float(g.x * 4u) / 255.0f, float(g.y * 4u) / 255.0f, 128.0f / 255.0f, 1.0f), g);\n"
         "    }\n"
         "}\n"
         "vertex VOut vs_draw(const device VIn *vb [[buffer(0)]], uint vid [[vertex_id]]) {\n"
         "    VOut o; o.pos = float4(vb[vid].pos, 0, 1); o.uv = vb[vid].uv; return o;\n"
         "}\n"
         "fragment float4 fs_draw(VOut in [[stage_in]], texture2d<float> tex [[texture(0)]]) {\n"
         "    constexpr sampler s(filter::nearest, address::clamp_to_edge);\n"
         "    float4 c = tex.sample(s, in.uv);\n"
         "    return float4(c.r, c.g, c.b, 1.0f);\n"
         "}\n"
         "kernel void k_reduce(texture2d<float, access::read> rt [[texture(0)]], device atomic_uint *sums [[buffer(0)]],\n"
         "                     uint2 g [[thread_position_in_grid]]) {\n"
         "    if (g.x >= 32u || g.y >= 32u) return;\n"
         "    float4 c = rt.read(g);\n"
         "    atomic_fetch_add_explicit(&sums[0], uint(rint(c.r * 255.0f)), memory_order_relaxed);\n"
         "    atomic_fetch_add_explicit(&sums[1], uint(rint(c.g * 255.0f)), memory_order_relaxed);\n"
         "    atomic_fetch_add_explicit(&sums[2], uint(rint(c.b * 255.0f)), memory_order_relaxed);\n"
         "}\n");
    id<MTLLibrary> lib = mt_lib(src, @"cross_hazard"); if (!lib) return 1;
    id<MTLComputePipelineState> pGen = mt_cps(lib, @"k_gen"), pRed = mt_cps(lib, @"k_reduce");
    NSError *err = nil;
    id<MTLRenderPipelineState> pDraw = rw_rps(d, lib, @"vs_draw", @"fs_draw", MTLPixelFormatRGBA8Unorm, &err);
    if (!pGen || !pRed || !pDraw) return mt_abort(@"cross hazard pipelines failed: %s", err ? err.localizedDescription.UTF8String : "?");

    const NSUInteger S = 32;
    id<MTLBuffer> vb = [d newBufferWithLength:6 * 16 options:MTLResourceStorageModePrivate];
    id<MTLTexture> srcTex = rw_tex2d(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageShaderWrite | MTLTextureUsageShaderRead, MTLStorageModePrivate);
    id<MTLTexture> rtTex  = rw_tex2d(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
    id<MTLBuffer> sums = [d newBufferWithLength:16 options:MTLResourceStorageModeShared];
    memset(sums.contents, 0, 16);

    MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
    rp.colorAttachments[0].texture = rtTex; rp.colorAttachments[0].loadAction = MTLLoadActionClear; rp.colorAttachments[0].storeAction = MTLStoreActionStore;
    rp.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1);

    id<MTLCommandBuffer> cb = [q commandBuffer];
    id<MTLComputeCommandEncoder> e1 = [cb computeCommandEncoder];
    [e1 setComputePipelineState:pGen]; [e1 setBuffer:vb offset:0 atIndex:0]; [e1 setTexture:srcTex atIndex:0];
    [e1 dispatchThreads:MTLSizeMake(S, S, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)];
    [e1 endEncoding];

    id<MTLRenderCommandEncoder> e2 = [cb renderCommandEncoderWithDescriptor:rp];
    [e2 setRenderPipelineState:pDraw]; [e2 setVertexBuffer:vb offset:0 atIndex:0]; [e2 setFragmentTexture:srcTex atIndex:0];
    [e2 drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:6];
    [e2 endEncoding];

    id<MTLComputeCommandEncoder> e3 = [cb computeCommandEncoder];
    [e3 setComputePipelineState:pRed]; [e3 setTexture:rtTex atIndex:0]; [e3 setBuffer:sums offset:0 atIndex:0];
    [e3 dispatchThreads:MTLSizeMake(S, S, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)];
    [e3 endEncoding];

    if (!mt_commit(cb, @"cross_stage_hazard")) return 1;

    // Exact expected sums: sum_{x=0..31}(4*x)*32 = 4*496*32 = 63488; same for G; B = 128*1024 = 131072
    const uint32_t *sv = sums.contents;
    mt_ck(sv[0] == 63488 && sv[1] == 63488 && sv[2] == 131072,
          @"compute->render->compute sums=(%u,%u,%u) want (63488,63488,131072)", sv[0], sv[1], sv[2]);
    mt_info(@"single-CB compute->render->compute cross-hazard sums exact: (%u,%u,%u)", sv[0], sv[1], sv[2]);
    return mt_done("rw_compute_render_cross_hazard");
}
MT_TEST(rw_compute_render_cross_hazard, 60);

// ------------------------------------------------------------------ 11. Multithreaded command buffer encoding (4 threads x 10 CBs)
static int t_rw_multithread_cmd_encoding(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = rwSrc([NSString stringWithFormat:@"%s%s", kRWFullVS,
        "kernel void k_mt(device uint *out [[buffer(0)]], constant uint &tag [[buffer(1)]], uint i [[thread_position_in_grid]]) {\n"
        "    out[i] = tag * 1009u + i * 7u;\n"
        "}\n"
        "fragment float4 fs_mt(VOut in [[stage_in]], constant float4 &col [[buffer(0)]]) { return col; }\n"]);
    id<MTLLibrary> lib = mt_lib(src, @"mt_encoding"); if (!lib) return 1;
    id<MTLComputePipelineState> cps = mt_cps(lib, @"k_mt");
    NSError *err = nil;
    id<MTLRenderPipelineState> rps = rw_rps(d, lib, @"vs_full", @"fs_mt", MTLPixelFormatRGBA8Unorm, &err);
    if (!cps || !rps) return mt_abort(@"mt pipelines failed");

    __block _Atomic uint32_t errCount = 0;
    const NSUInteger THREADS = 4, JOBS_PER_THREAD = 10;
    dispatch_apply(THREADS, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t t) {
        for (uint32_t j = 0; j < JOBS_PER_THREAD; j++) {
            @autoreleasepool {
                uint32_t tag = (uint32_t)(t * 100 + j + 1);
                id<MTLBuffer> buf = [d newBufferWithLength:256 * 4 options:MTLResourceStorageModeShared];
                id<MTLTexture> rt = rw_tex2d(d, MTLPixelFormatRGBA8Unorm, 16, 16, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate);
                id<MTLBuffer> rb = [d newBufferWithLength:256 * 16 options:MTLResourceStorageModeShared];
                float col[4] = { (float)((tag * 13) % 256) / 255.0f, (float)((tag * 29) % 256) / 255.0f, (float)((tag * 47) % 256) / 255.0f, 1.0f };

                MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
                rp.colorAttachments[0].texture = rt; rp.colorAttachments[0].loadAction = MTLLoadActionClear; rp.colorAttachments[0].storeAction = MTLStoreActionStore;

                id<MTLCommandBuffer> cb = [q commandBuffer];
                id<MTLComputeCommandEncoder> ce = [cb computeCommandEncoder];
                [ce setComputePipelineState:cps]; [ce setBuffer:buf offset:0 atIndex:0]; [ce setBytes:&tag length:4 atIndex:1];
                [ce dispatchThreads:MTLSizeMake(256, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
                [ce endEncoding];

                id<MTLRenderCommandEncoder> re = [cb renderCommandEncoderWithDescriptor:rp];
                [re setRenderPipelineState:rps]; [re setFragmentBytes:col length:sizeof(col) atIndex:0];
                [re drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
                [re endEncoding];

                id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder];
                [be copyFromTexture:rt sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0)
                         sourceSize:MTLSizeMake(16, 16, 1) toBuffer:rb destinationOffset:0
             destinationBytesPerRow:256 destinationBytesPerImage:256 * 16];
                [be endEncoding];

                [cb commit];
                [cb waitUntilCompleted];
                if (cb.status != MTLCommandBufferStatusCompleted) { errCount++; continue; }

                const uint32_t *bp = buf.contents;
                for (uint32_t i = 0; i < 256; i++) {
                    if (bp[i] != tag * 1009u + i * 7u) { errCount++; break; }
                }
                const uint8_t *px = (const uint8_t *)rb.contents + 8 * 256 + 8 * 4;
                if (!mt_near(px[0], (int)((tag * 13) % 256), 2) ||
                    !mt_near(px[1], (int)((tag * 29) % 256), 2) ||
                    !mt_near(px[2], (int)((tag * 47) % 256), 2)) {
                    errCount++;
                }
            }
        }
    });
    mt_ck(errCount == 0, @"multithread encoding: %u errors across %lu concurrent compute+render CBs",
          errCount, (unsigned long)(THREADS * JOBS_PER_THREAD));
    mt_info(@"4 concurrent threads x 10 compute+render+blit CBs = 40 CBs on 1 queue: 0 errors");
    return mt_done("rw_multithread_cmd_encoding");
}
MT_TEST(rw_multithread_cmd_encoding, 90);

// ------------------------------------------------------------------ 12. VRAM allocation/churn pressure soak (32 x 12 MB = 384 MB)
static int t_rw_vram_pressure_and_soak(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = rwSrc(
        @"kernel void k_churn_buf(device uint *b [[buffer(0)]], constant uint &cyc [[buffer(1)]], uint i [[thread_position_in_grid]]) {\n"
         "    b[i] = (cyc + 1u) * 0x010101u ^ (i * 2654435761u);\n"
         "}\n"
         "kernel void k_churn_tex(texture2d<float, access::write> t [[texture(0)]], constant uint &cyc [[buffer(0)]], uint2 g [[thread_position_in_grid]]) {\n"
         "    if (g.x < 1024u && g.y < 1024u) {\n"
         "        float r = float((cyc * 7u + g.x) & 0xFFu) / 255.0f;\n"
         "        float gr = float((cyc * 13u + g.y) & 0xFFu) / 255.0f;\n"
         "        t.write(float4(r, gr, float(cyc & 0xFFu) / 255.0f, 1.0f), g);\n"
         "    }\n"
         "}\n");
    id<MTLLibrary> lib = mt_lib(src, @"vram_soak"); if (!lib) return 1;
    id<MTLComputePipelineState> pBuf = mt_cps(lib, @"k_churn_buf"), pTex = mt_cps(lib, @"k_churn_tex");
    if (!pBuf || !pTex) return 1;

    const uint32_t CYCLES = 32;
    const NSUInteger BUF_UINTS = 1024 * 1024; // 4 MB
    NSUInteger allocFail = 0, dataBad = 0;
    for (uint32_t cyc = 0; cyc < CYCLES; cyc++) {
        @autoreleasepool {
            id<MTLBuffer> buf = [d newBufferWithLength:BUF_UINTS * 4 options:MTLResourceStorageModeShared];
            id<MTLTexture> t1 = rw_tex2d(d, MTLPixelFormatRGBA8Unorm, 1024, 1024, MTLTextureUsageShaderWrite, MTLStorageModePrivate);
            id<MTLTexture> t2 = rw_tex2d(d, MTLPixelFormatRGBA8Unorm, 1024, 1024, MTLTextureUsageShaderRead, MTLStorageModePrivate);
            id<MTLBuffer> sample = [d newBufferWithLength:256 * 4 options:MTLResourceStorageModeShared];
            if (!buf || !t1 || !t2 || !sample) { allocFail++; break; }

            id<MTLCommandBuffer> cb = [q commandBuffer];
            id<MTLComputeCommandEncoder> ce = [cb computeCommandEncoder];
            [ce setComputePipelineState:pBuf]; [ce setBuffer:buf offset:0 atIndex:0]; [ce setBytes:&cyc length:4 atIndex:1];
            [ce dispatchThreads:MTLSizeMake(BUF_UINTS, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            [ce setComputePipelineState:pTex]; [ce setTexture:t1 atIndex:0]; [ce setBytes:&cyc length:4 atIndex:0];
            [ce dispatchThreads:MTLSizeMake(1024, 1024, 1) threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
            [ce endEncoding];

            id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder];
            [be copyFromTexture:t1 sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0)
                     sourceSize:MTLSizeMake(1024, 1024, 1) toTexture:t2 destinationSlice:0 destinationLevel:0
              destinationOrigin:MTLOriginMake(0, 0, 0)];
            [be copyFromTexture:t2 sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(500, 500, 0)
                     sourceSize:MTLSizeMake(4, 4, 1) toBuffer:sample destinationOffset:0
         destinationBytesPerRow:256 destinationBytesPerImage:256 * 4];
            [be endEncoding];

            if (!mt_commit(cb, [NSString stringWithFormat:@"soak_%u", cyc])) return 1;

            const uint32_t *bp = buf.contents;
            const NSUInteger probes[4] = { 0, 12345, 524287, BUF_UINTS - 1 };
            for (int k = 0; k < 4; k++) {
                uint32_t idx = (uint32_t)probes[k];
                uint32_t want = (cyc + 1u) * 0x010101u ^ (idx * 2654435761u);
                if (bp[idx] != want) dataBad++;
            }
            const uint8_t *px = sample.contents;
            if (!mt_near(px[0], (int)((cyc * 7u + 500u) & 0xFFu), 1) ||
                !mt_near(px[1], (int)((cyc * 13u + 500u) & 0xFFu), 1) ||
                !mt_near(px[2], (int)(cyc & 0xFFu), 1)) {
                dataBad++;
            }
        }
    }
    mt_ck(allocFail == 0, @"VRAM churn: %lu allocation failures", (unsigned long)allocFail);
    mt_ck(dataBad == 0, @"VRAM churn: %lu corrupted data probes across %u cycles (384 MB churn)", (unsigned long)dataBad, CYCLES);
    mt_info(@"VRAM pressure soak: %u cycles x 12 MB = 384 MB churn, allocFail=%lu dataBad=%lu",
            CYCLES, (unsigned long)allocFail, (unsigned long)dataBad);
    return mt_done("rw_vram_pressure_and_soak");
}
MT_TEST(rw_vram_pressure_and_soak, 120);
