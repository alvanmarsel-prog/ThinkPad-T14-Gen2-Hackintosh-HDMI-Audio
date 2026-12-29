// tests_blit.m — phase-6 blit engine tests: buffer fill/copy, texture<->buffer roundtrips with
// odd sizes and subregions, texture-to-texture, 2D-array/3D slices, mipmap generation on 2D,
// arrays and 3D, texture views (format / slice / level), managed/private sync, edge cases,
// IOSurface-backed textures.
#import "mt.h"
#import <string.h>
#import <IOSurface/IOSurface.h>

static id<MTLTexture> b_tex(id<MTLDevice> d, MTLPixelFormat pf, NSUInteger w, NSUInteger h,
                            MTLTextureUsage usage, MTLStorageMode sm, NSUInteger mips) {
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:pf width:w height:h mipmapped:(mips > 1)];
    if (mips > 1) td.mipmapLevelCount = mips;
    td.usage = usage; td.storageMode = sm;
    return [d newTextureWithDescriptor:td];
}

static id<MTLBuffer> b_shared(id<MTLDevice> d, NSUInteger n) {
    return [d newBufferWithLength:n options:MTLResourceStorageModeShared];
}

// Read an arbitrary texture region/slice/level into an NSData with 256-aligned rows.
static NSData *b_read(id<MTLDevice> d, id<MTLCommandQueue> q, id<MTLTexture> tex, NSUInteger slice, NSUInteger level,
                      NSUInteger x, NSUInteger y, NSUInteger z, NSUInteger w, NSUInteger h, NSUInteger depth,
                      NSUInteger bpp, NSUInteger *bprOut, NSUInteger *bpiOut) {
    NSUInteger bpr = ((w * bpp + 255) / 256) * 256;
    NSUInteger bpi = bpr * h;
    NSUInteger bytes = bpi * depth;
    if (bprOut) *bprOut = bpr;
    if (bpiOut) *bpiOut = bpi;
    id<MTLBuffer> dst = b_shared(d, bytes);
    if (!dst) return nil;
    memset(dst.contents, 0xCC, bytes);
    id<MTLCommandBuffer> cb = [q commandBuffer];
    id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder];
    [be copyFromTexture:tex sourceSlice:slice sourceLevel:level sourceOrigin:MTLOriginMake(x, y, z)
             sourceSize:MTLSizeMake(w, h, depth) toBuffer:dst destinationOffset:0
     destinationBytesPerRow:bpr destinationBytesPerImage:bpi];
    [be endEncoding];
    if (!mt_commit(cb, @"b_read")) return nil;
    return [NSData dataWithBytes:dst.contents length:bytes];
}

// Upload CPU rows (tight bpp*w) into a texture slice/level region.
static BOOL b_write(id<MTLDevice> d, id<MTLCommandQueue> q, id<MTLTexture> tex, NSUInteger slice, NSUInteger level,
                    NSUInteger x, NSUInteger y, NSUInteger z, NSUInteger w, NSUInteger h, NSUInteger depth,
                    NSUInteger bpp, const void *src, NSUInteger srcRowBytes) {
    NSUInteger bpr = ((w * bpp + 255) / 256) * 256;
    NSUInteger bpi = bpr * h;
    NSUInteger bytes = bpi * depth;
    id<MTLBuffer> tmp = b_shared(d, bytes);
    if (!tmp) return NO;
    uint8_t *p = tmp.contents;
    memset(p, 0, bytes);
    for (NSUInteger zz = 0; zz < depth; zz++)
        for (NSUInteger yy = 0; yy < h; yy++)
            memcpy(p + zz * bpi + yy * bpr, (const uint8_t *)src + (zz * h + yy) * srcRowBytes, w * bpp);
    id<MTLCommandBuffer> cb = [q commandBuffer];
    id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder];
    [be copyFromBuffer:tmp sourceOffset:0 sourceBytesPerRow:bpr sourceBytesPerImage:bpi
          sourceSize:MTLSizeMake(w, h, depth) toTexture:tex destinationSlice:slice destinationLevel:level
     destinationOrigin:MTLOriginMake(x, y, z)];
    [be endEncoding];
    return mt_commit(cb, @"b_write");
}

// ------------------------------------------------------------------ 1. fillBuffer
static int t_blit_fill_buffer(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    id<MTLBuffer> buf = b_shared(d, 64);
    if (!buf) return mt_abort(@"buffer allocation failed");
    uint8_t *p = buf.contents;
    memset(p, 0xAA, 64);
    id<MTLCommandBuffer> cb = [q commandBuffer];
    id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder];
    [be fillBuffer:buf range:NSMakeRange(4, 12) value:0x55];
    [be fillBuffer:buf range:NSMakeRange(20, 4) value:0x00];
    [be fillBuffer:buf range:NSMakeRange(32, 24) value:0xFF];
    [be fillBuffer:buf range:NSMakeRange(60, 4) value:0x0F];
    [be endEncoding];
    if (!mt_commit(cb, @"fillBuffer shared")) return 1;
    BOOL ok = YES;
    for (NSUInteger i = 0; i < 64; i++) {
        uint8_t want = 0xAA;
        if (i >= 4 && i < 16) want = 0x55;
        if (i >= 20 && i < 24) want = 0x00;
        if (i >= 32 && i < 56) want = 0xFF;
        if (i >= 60 && i < 64) want = 0x0F;
        if (p[i] != want) { ok = NO; mt_ck(NO, @"fillBuffer: byte %lu = 0x%02x want 0x%02x", (unsigned long)i, p[i], want); break; }
    }
    mt_ck(ok, @"fillBuffer shared buffer byte pattern mismatch");
    if (ok) mt_info(@"fillBuffer: 4 ranged fills on shared buffer all bytes match (0xAA/0x55/0x00/0xFF/0x0F)");

    // fill a Private buffer, then copy to shared and verify
    id<MTLBuffer> priv = [d newBufferWithLength:64 options:MTLResourceStorageModePrivate];
    if (!priv) return mt_abort(@"private buffer allocation failed");
    id<MTLBuffer> back = b_shared(d, 64); memset(back.contents, 0xEE, 64);
    cb = [q commandBuffer];
    be = [cb blitCommandEncoder];
    [be fillBuffer:priv range:NSMakeRange(0, 64) value:0x00];
    [be fillBuffer:priv range:NSMakeRange(8, 40) value:0x5A];
    [be copyFromBuffer:priv sourceOffset:0 toBuffer:back destinationOffset:0 size:64];
    [be endEncoding];
    if (!mt_commit(cb, @"fillBuffer private")) return 1;
    const uint8_t *bp = back.contents;
    NSUInteger bad = 0;
    for (NSUInteger i = 0; i < 64; i++) {
        uint8_t want = (i >= 8 && i < 48) ? 0x5A : 0x00;
        if (bp[i] != want) bad++;
    }
    mt_ck(bad == 0, @"fillBuffer private buffer: %lu wrong bytes after copy back", (unsigned long)bad);
    if (bad == 0) mt_info(@"fillBuffer on Private buffer (zero then 40-byte 0x5A range) copied back: 64/64 bytes correct");
    return mt_done("blit_fill_buffer");
}
MT_TEST(blit_fill_buffer, 45);

// ------------------------------------------------------------------ 2. buffer-to-buffer copy
static int t_blit_copy_buffer(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    id<MTLBuffer> src = b_shared(d, 128);
    id<MTLBuffer> dst = b_shared(d, 128);
    if (!src || !dst) return mt_abort(@"buffer allocation failed");
    uint8_t *sp = src.contents, *dp = dst.contents;
    for (NSUInteger i = 0; i < 128; i++) sp[i] = (uint8_t)(i ^ 0x5A);
    memset(dp, 0xCC, 128);
    id<MTLCommandBuffer> cb = [q commandBuffer];
    id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder];
    [be copyFromBuffer:src sourceOffset:3 toBuffer:dst destinationOffset:5 size:7];
    [be copyFromBuffer:src sourceOffset:40 toBuffer:dst destinationOffset:32 size:13];
    [be copyFromBuffer:src sourceOffset:127 toBuffer:dst destinationOffset:100 size:1];
    [be endEncoding];
    if (!mt_commit(cb, @"copy buffer odd sizes")) return 1;
    NSUInteger bad = 0;
    uint8_t want[128]; memset(want, 0xCC, 128);
    memcpy(want + 5, sp + 3, 7); memcpy(want + 32, sp + 40, 13); memcpy(want + 100, sp + 127, 1);
    for (NSUInteger i = 0; i < 128; i++) if (dp[i] != want[i]) bad++;
    mt_ck(bad == 0, @"copyFromBuffer odd sizes: %lu/128 bytes wrong", (unsigned long)bad);
    if (bad == 0) mt_info(@"copyFromBuffer: 7-byte@3->5, 13-byte@40->32, 1-byte@127->100 all exact; untouched bytes intact");
    return mt_done("blit_copy_buffer");
}
MT_TEST(blit_copy_buffer, 45);

// ------------------------------------------------------------------ 3. texture <-> buffer roundtrip (odd sizes, subregions, arrays)
static int t_blit_buffer_texture_roundtrip(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    // ---- RGBA8 13x7 roundtrip: buffer -> texture -> buffer (offset 256, rows 512), full + subregion
    {
        const NSUInteger W = 13, H = 7, BPP = 4;
        id<MTLTexture> tex = b_tex(d, MTLPixelFormatRGBA8Unorm, W, H, MTLTextureUsageShaderRead, MTLStorageModePrivate, 1);
        if (!tex) return mt_abort(@"RGBA8 13x7 texture failed");
        uint8_t cpu[13 * 7 * 4];
        for (NSUInteger y = 0; y < H; y++) for (NSUInteger x = 0; x < W; x++) {
            uint8_t *p = cpu + (y * W + x) * 4;
            p[0] = (uint8_t)(x * 17 + y); p[1] = (uint8_t)(y * 31 + x * 3);
            p[2] = (uint8_t)(x * 7 + y * 13); p[3] = (uint8_t)(200 + y * 5);
        }
        if (!b_write(d, q, tex, 0, 0, 0, 0, 0, W, H, 1, BPP, cpu, W * BPP)) return 1;
        // full read with destinationOffset 256 and bytesPerRow 512
        NSUInteger bpr = 512, bytes = bpr * H + 256;
        id<MTLBuffer> out = b_shared(d, bytes);
        if (!out) return mt_abort(@"out buffer alloc failed");
        memset(out.contents, 0xCC, bytes);
        id<MTLCommandBuffer> cb = [q commandBuffer];
        id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder];
        [be copyFromTexture:tex sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0)
                 sourceSize:MTLSizeMake(W, H, 1) toBuffer:out destinationOffset:256
         destinationBytesPerRow:bpr destinationBytesPerImage:bpr * H];
        [be endEncoding];
        if (!mt_commit(cb, @"RGBA8 texture->buffer")) return 1;
        const uint8_t *op = (const uint8_t *)out.contents + 256;
        NSUInteger bad = 0;
        for (NSUInteger y = 0; y < H; y++) for (NSUInteger x = 0; x < W; x++)
            if (memcmp(op + y * bpr + x * 4, cpu + (y * W + x) * 4, 4) != 0) bad++;
        mt_ck(bad == 0, @"RGBA8 13x7 roundtrip: %lu/%lu pixels differ", (unsigned long)bad, (unsigned long)(W * H));
        for (NSUInteger i = 0; i < 256; i++) if (((const uint8_t *)out.contents)[i] != 0xCC) { bad++; break; }
        mt_ck(bad == 0, @"texture->buffer destinationOffset=256 wrote into the offset prefix");
        // subregion read (2,1,5,4) -> tight compare
        NSUInteger sbpr = 0;
        NSData *sub = b_read(d, q, tex, 0, 0, 2, 1, 0, 5, 4, 1, BPP, &sbpr, NULL);
        NSUInteger sbad = 0;
        for (NSUInteger y = 0; y < 4; y++) for (NSUInteger x = 0; x < 5; x++)
            if (memcmp((const uint8_t *)sub.bytes + y * sbpr + x * 4, cpu + ((y + 1) * W + (x + 2)) * 4, 4) != 0) sbad++;
        mt_ck(sbad == 0, @"RGBA8 subregion (2,1,5,4) read: %lu pixels differ", (unsigned long)sbad);
        if (bad == 0 && sbad == 0) mt_info(@"RGBA8 13x7: buffer->texture->buffer exact (offset 256, stride 512), prefix intact, subregion (2,1,5x4) exact");

        // write a subregion (3,2,4x3) of a pre-filled texture
        id<MTLTexture> tex2 = b_tex(d, MTLPixelFormatRGBA8Unorm, W, H, MTLTextureUsageShaderRead, MTLStorageModePrivate, 1);
        uint8_t fill[13 * 7 * 4]; memset(fill, 0x11, sizeof(fill));
        if (!b_write(d, q, tex2, 0, 0, 0, 0, 0, W, H, 1, BPP, fill, W * BPP)) return 1;
        uint8_t patch[3 * 4 * 4];
        for (NSUInteger y = 0; y < 3; y++) for (NSUInteger x = 0; x < 4; x++) {
            uint8_t *p = patch + (y * 4 + x) * 4; p[0] = 0xF0 + (uint8_t)x; p[1] = 0xA0 + (uint8_t)y; p[2] = 0x33; p[3] = 0xFF;
        }
        if (!b_write(d, q, tex2, 0, 0, 3, 2, 0, 4, 3, 1, BPP, patch, 4 * BPP)) return 1;
        NSUInteger bpr2 = 0; NSData *r2 = b_read(d, q, tex2, 0, 0, 0, 0, 0, W, H, 1, BPP, &bpr2, NULL);
        NSUInteger ubad = 0;
        for (NSUInteger y = 0; y < H; y++) for (NSUInteger x = 0; x < W; x++) {
            const uint8_t *g = (const uint8_t *)r2.bytes + y * bpr2 + x * 4;
            if (x >= 3 && x < 7 && y >= 2 && y < 5) {
                const uint8_t *w = patch + ((y - 2) * 4 + (x - 3)) * 4;
                if (memcmp(g, w, 4) != 0) ubad++;
            } else if (g[0] != 0x11 || g[1] != 0x11 || g[2] != 0x11 || g[3] != 0x11) ubad++;
        }
        mt_ck(ubad == 0, @"subregion buffer->texture (3,2,4x3): %lu pixels wrong (patched or background)", (unsigned long)ubad);
        if (ubad == 0) mt_info(@"buffer->texture subregion write (3,2,4x3) into 13x7: delta pixels exact, background 0x11 intact");
    }
    // ---- R8Unorm 13x7 roundtrip + RGBA16Float 5x3 roundtrip
    {
        const NSUInteger W = 13, H = 7;
        id<MTLTexture> r8 = b_tex(d, MTLPixelFormatR8Unorm, W, H, MTLTextureUsageShaderRead, MTLStorageModePrivate, 1);
        if (!r8) return mt_abort(@"R8 texture failed");
        uint8_t cpu[13 * 7]; for (NSUInteger i = 0; i < sizeof(cpu); i++) cpu[i] = (uint8_t)(i * 37 + 5);
        if (!b_write(d, q, r8, 0, 0, 0, 0, 0, W, H, 1, 1, cpu, W)) return 1;
        NSUInteger bpr = 0; NSData *r = b_read(d, q, r8, 0, 0, 0, 0, 0, W, H, 1, 1, &bpr, NULL);
        NSUInteger bad = 0;
        for (NSUInteger y = 0; y < H; y++) for (NSUInteger x = 0; x < W; x++)
            if (((const uint8_t *)r.bytes)[y * bpr + x] != cpu[y * W + x]) bad++;
        mt_ck(bad == 0, @"R8Unorm 13x7 roundtrip: %lu/%lu bytes differ", (unsigned long)bad, (unsigned long)(W * H));

        const NSUInteger W2 = 5, H2 = 3;
        id<MTLTexture> hf = b_tex(d, MTLPixelFormatRGBA16Float, W2, H2, MTLTextureUsageShaderRead, MTLStorageModePrivate, 1);
        if (!hf) return mt_abort(@"RGBA16Float texture failed");
        uint8_t hcpu[5 * 3 * 8]; for (NSUInteger i = 0; i < sizeof(hcpu); i++) hcpu[i] = (uint8_t)(0x80 + i * 3);
        if (!b_write(d, q, hf, 0, 0, 0, 0, 0, W2, H2, 1, 8, hcpu, W2 * 8)) return 1;
        NSUInteger bpr2 = 0; NSData *r2 = b_read(d, q, hf, 0, 0, 0, 0, 0, W2, H2, 1, 8, &bpr2, NULL);
        NSUInteger bad2 = 0;
        for (NSUInteger y = 0; y < H2; y++) for (NSUInteger x = 0; x < W2; x++)
            if (memcmp((const uint8_t *)r2.bytes + y * bpr2 + x * 8, hcpu + (y * W2 + x) * 8, 8) != 0) bad2++;
        mt_ck(bad2 == 0, @"RGBA16Float 5x3 roundtrip: %lu/%lu pixels differ", (unsigned long)bad2, (unsigned long)(W2 * H2));
        if (bad == 0 && bad2 == 0) mt_info(@"R8Unorm 13x7 (1 B/px) and RGBA16Float 5x3 (8 B/px) roundtrips exact");
    }
    // ---- 2D array 8x4, 3 slices: write each slice, read slice 2 back
    {
        MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:8 height:4 mipmapped:NO];
        td.textureType = MTLTextureType2DArray; td.arrayLength = 3;
        td.usage = MTLTextureUsageShaderRead; td.storageMode = MTLStorageModePrivate;
        id<MTLTexture> arr = [d newTextureWithDescriptor:td];
        if (!arr) return mt_abort(@"array texture failed");
        const uint8_t sc[3][4] = { {255,0,0,255}, {0,255,0,255}, {0,0,255,200} };
        uint8_t src[8 * 4 * 4];
        for (int s = 0; s < 3; s++) {
            for (int i = 0; i < 32; i++) memcpy(src + i * 4, sc[s], 4);
            if (!b_write(d, q, arr, s, 0, 0, 0, 0, 8, 4, 1, 4, src, 8 * 4)) return 1;
        }
        NSUInteger bpr = 0; NSData *r = b_read(d, q, arr, 2, 0, 0, 0, 0, 8, 4, 1, 4, &bpr, NULL);
        NSUInteger bad = 0;
        for (NSUInteger y = 0; y < 4; y++) for (NSUInteger x = 0; x < 8; x++) {
            const uint8_t *c = (const uint8_t *)r.bytes + y * bpr + x * 4;
            if (memcmp(c, sc[2], 4) != 0) bad++;
        }
        mt_ck(bad == 0, @"2D array slice 2 readback: %lu/32 pixels differ from (0,0,255,200)", (unsigned long)bad);
        if (bad == 0) mt_info(@"2D array 8x4x3: wrote three slices via copyFromBuffer(destinationSlice), slice 2 reads back exact");
    }
    return mt_done("blit_buffer_texture_roundtrip");
}
MT_TEST(blit_buffer_texture_roundtrip, 60);

// ------------------------------------------------------------------ 4. texture-to-texture copies (2D, mip levels, 3D)
static int t_blit_texture_to_texture(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    const NSUInteger S = 16, BPP = 4;
    uint8_t cpu[16 * 16 * 4];
    for (NSUInteger y = 0; y < S; y++) for (NSUInteger x = 0; x < S; x++) {
        uint8_t *p = cpu + (y * S + x) * 4;
        p[0] = (uint8_t)(x * 16); p[1] = (uint8_t)(y * 16); p[2] = (uint8_t)((x + y) * 8); p[3] = 255;
    }
    id<MTLTexture> src = b_tex(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageShaderRead, MTLStorageModePrivate, 1);
    id<MTLTexture> dst = b_tex(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageShaderRead, MTLStorageModePrivate, 1);
    if (!src || !dst) return mt_abort(@"texture creation failed");
    if (!b_write(d, q, src, 0, 0, 0, 0, 0, S, S, 1, BPP, cpu, S * BPP)) return 1;
    uint8_t zeros[16 * 16 * 4]; memset(zeros, 0, sizeof(zeros));
    if (!b_write(d, q, dst, 0, 0, 0, 0, 0, S, S, 1, BPP, zeros, S * BPP)) return 1;

    // subregion (3,2,8,5) -> (1,1)
    id<MTLCommandBuffer> cb = [q commandBuffer];
    id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder];
    [be copyFromTexture:src sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(3, 2, 0) sourceSize:MTLSizeMake(8, 5, 1)
              toTexture:dst destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(1, 1, 0)];
    [be endEncoding];
    if (!mt_commit(cb, @"texture-to-texture subregion")) return 1;
    NSUInteger bpr = 0; NSData *r = b_read(d, q, dst, 0, 0, 0, 0, 0, S, S, 1, BPP, &bpr, NULL);
    NSUInteger bad = 0, inReg = 0;
    for (NSUInteger y = 0; y < S; y++) for (NSUInteger x = 0; x < S; x++) {
        const uint8_t *g = (const uint8_t *)r.bytes + y * bpr + x * 4;
        if (x >= 1 && x < 9 && y >= 1 && y < 6) {
            inReg++;
            if (memcmp(g, cpu + ((y - 1 + 2) * S + (x - 1 + 3)) * 4, 4) != 0) bad++;
        } else if (g[0] || g[1] || g[2] || g[3]) bad++;
    }
    mt_ck(bad == 0 && inReg == 40, @"texture-to-texture (3,2,8x5)->(1,1): %lu wrong pixels (checked %lu)", (unsigned long)bad, (unsigned long)inReg);
    if (bad == 0) mt_info(@"copyFromTexture subregion (3,2,8x5)->(1,1): copied region exact, outside untouched (0)");

    // mip level copy: source level 1 (8x8) -> dest level 1 (8x8)
    id<MTLTexture> msrc = b_tex(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageShaderRead, MTLStorageModePrivate, 4);
    id<MTLTexture> mdst = b_tex(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageShaderRead, MTLStorageModePrivate, 4);
    if (!msrc || !mdst) return mt_abort(@"mipmapped texture creation failed");
    uint8_t lvl1[8 * 8 * 4];
    for (NSUInteger i = 0; i < 64; i++) { lvl1[i * 4 + 0] = (uint8_t)(i * 4 + 1); lvl1[i * 4 + 1] = (uint8_t)(i * 4 + 2); lvl1[i * 4 + 2] = 0x77; lvl1[i * 4 + 3] = 0xFF; }
    if (!b_write(d, q, msrc, 0, 1, 0, 0, 0, 8, 8, 1, BPP, lvl1, 8 * BPP)) return 1;
    cb = [q commandBuffer]; be = [cb blitCommandEncoder];
    [be copyFromTexture:msrc sourceSlice:0 sourceLevel:1 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(8, 8, 1)
              toTexture:mdst destinationSlice:0 destinationLevel:1 destinationOrigin:MTLOriginMake(0, 0, 0)];
    [be endEncoding];
    if (!mt_commit(cb, @"mip level copy")) return 1;
    NSData *ml = b_read(d, q, mdst, 0, 1, 0, 0, 0, 8, 8, 1, BPP, &bpr, NULL);
    NSUInteger mbad = 0;
    for (NSUInteger y = 0; y < 8; y++) for (NSUInteger x = 0; x < 8; x++)
        if (memcmp((const uint8_t *)ml.bytes + y * bpr + x * 4, lvl1 + (y * 8 + x) * 4, 4) != 0) mbad++;
    mt_ck(mbad == 0, @"mip level copy level1->level1: %lu/64 pixels differ", (unsigned long)mbad);

    // 3D subregion copy (1,1,1,2x2x2) -> (0,0,0)
    {
        MTLTextureDescriptor *td = [MTLTextureDescriptor new];
        td.textureType = MTLTextureType3D; td.pixelFormat = MTLPixelFormatRGBA8Unorm;
        td.width = 4; td.height = 4; td.depth = 4; td.mipmapLevelCount = 1;
        td.usage = MTLTextureUsageShaderRead; td.storageMode = MTLStorageModeShared;
        id<MTLTexture> s3 = [d newTextureWithDescriptor:td];
        id<MTLTexture> d3 = [d newTextureWithDescriptor:td];
        if (!s3 || !d3) return mt_abort(@"3D texture creation failed");
        uint8_t vox[4 * 4 * 4 * 4];
        for (NSUInteger z = 0; z < 4; z++) for (NSUInteger y = 0; y < 4; y++) for (NSUInteger x = 0; x < 4; x++) {
            uint8_t *p = vox + ((z * 4 + y) * 4 + x) * 4;
            p[0] = (uint8_t)(x * 60); p[1] = (uint8_t)(y * 60); p[2] = (uint8_t)(z * 60); p[3] = 255;
        }
        [s3 replaceRegion:MTLRegionMake3D(0, 0, 0, 4, 4, 4) mipmapLevel:0 slice:0 withBytes:vox bytesPerRow:16 bytesPerImage:64];
        uint8_t z3[4 * 4 * 4 * 4]; memset(z3, 0, sizeof(z3));
        [d3 replaceRegion:MTLRegionMake3D(0, 0, 0, 4, 4, 4) mipmapLevel:0 slice:0 withBytes:z3 bytesPerRow:16 bytesPerImage:64];
        // copy sub-volume 2x2x2 from (1,1,1) -> (0,0,0)
        cb = [q commandBuffer]; be = [cb blitCommandEncoder];
        [be copyFromTexture:s3 sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(1, 1, 1) sourceSize:MTLSizeMake(2, 2, 2)
                  toTexture:d3 destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)];
        [be endEncoding];
        if (!mt_commit(cb, @"3D subvolume copy")) return 1;
        uint8_t out[4 * 4 * 4 * 4]; memset(out, 0xEE, sizeof(out));
        [d3 getBytes:out bytesPerRow:16 bytesPerImage:64 fromRegion:MTLRegionMake3D(0, 0, 0, 4, 4, 4) mipmapLevel:0 slice:0];
        NSUInteger vbad = 0;
        for (NSUInteger z = 0; z < 4; z++) for (NSUInteger y = 0; y < 4; y++) for (NSUInteger x = 0; x < 4; x++) {
            const uint8_t *g = out + ((z * 4 + y) * 4 + x) * 4;
            if (x < 2 && y < 2 && z < 2) {
                if (g[0] != (x + 1) * 60 || g[1] != (y + 1) * 60 || g[2] != (z + 1) * 60 || g[3] != 255) vbad++;
            } else if (g[0] || g[1] || g[2] || g[3]) vbad++;
        }
        mt_ck(vbad == 0, @"3D texture-to-texture subvolume (1,1,1,2x2x2)->(0,0,0): %lu voxels wrong", (unsigned long)vbad);
        if (vbad == 0) mt_info(@"3D copyFromTexture subvolume 2x2x2 from (1,1,1) to (0,0,0): 8 voxels exact, rest untouched");
    }
    if (mbad == 0) mt_info(@"mip-level copy level 1 (8x8) -> level 1 exact (64/64 pixels)");
    return mt_done("blit_texture_to_texture");
}
MT_TEST(blit_texture_to_texture, 60);

// ------------------------------------------------------------------ 5a. mipmap generation on 2D textures
static int t_blit_mipmap_generation_2d(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    // ---- 2D 16x16, 5 levels, four coloured quadrants
    {
        const NSUInteger S = 16, BPP = 4;
        id<MTLTexture> tex = b_tex(d, MTLPixelFormatRGBA8Unorm, S, S, MTLTextureUsageShaderRead, MTLStorageModePrivate, 5);
        if (!tex) return mt_abort(@"mipmapped 2D texture failed");
        uint8_t cpu[16 * 16 * 4];
        for (NSUInteger y = 0; y < S; y++) for (NSUInteger x = 0; x < S; x++) {
            uint8_t *p = cpu + (y * S + x) * 4;
            if (x < 8 && y < 8)       { p[0] = 255; p[1] = 0;   p[2] = 0;   p[3] = 255; }  // red
            else if (x >= 8 && y < 8) { p[0] = 0;   p[1] = 255; p[2] = 0;   p[3] = 255; }  // green
            else if (x < 8)           { p[0] = 0;   p[1] = 0;   p[2] = 255; p[3] = 255; }  // blue
            else                      { p[0] = 255; p[1] = 255; p[2] = 0;   p[3] = 255; }  // yellow
        }
        if (!b_write(d, q, tex, 0, 0, 0, 0, 0, S, S, 1, BPP, cpu, S * BPP)) return 1;
        id<MTLCommandBuffer> cb = [q commandBuffer];
        id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder];
        [be generateMipmapsForTexture:tex];
        [be endEncoding];
        if (!mt_commit(cb, @"generateMipmaps 2D")) return 1;
        NSUInteger bpr = 0;
        NSData *l2 = b_read(d, q, tex, 0, 2, 0, 0, 0, 4, 4, 1, BPP, &bpr, NULL);
        const uint8_t *tl = mt_px(l2, bpr, 0, 0, 4), *tr = mt_px(l2, bpr, 3, 0, 4);
        const uint8_t *bl = mt_px(l2, bpr, 0, 3, 4), *br = mt_px(l2, bpr, 3, 3, 4);
        BOOL qok = tl[0] > 245 && tl[1] < 10 && tl[2] < 10 && tr[1] > 245 && tr[0] < 10 && tr[2] < 10 &&
                   bl[2] > 245 && bl[0] < 10 && bl[1] < 10 && br[0] > 245 && br[1] > 245 && br[2] < 10;
        mt_ck(qok, @"mip level 2 quadrants: TL=%u,%u,%u TR=%u,%u,%u BL=%u,%u,%u BR=%u,%u,%u", tl[0],tl[1],tl[2], tr[0],tr[1],tr[2], bl[0],bl[1],bl[2], br[0],br[1],br[2]);
        NSData *l4 = b_read(d, q, tex, 0, 4, 0, 0, 0, 1, 1, 1, BPP, &bpr, NULL);
        const uint8_t *c4 = (const uint8_t *)l4.bytes;
        // average of red(255,0,0) + green(0,255,0) + blue(0,0,255) + yellow(255,255,0) = (127.5,127.5,63.75,255)
        BOOL aok = abs((int)c4[0] - 128) <= 5 && abs((int)c4[1] - 128) <= 5 && abs((int)c4[2] - 64) <= 5 && c4[3] >= 250;
        mt_ck(aok, @"mip level 4 (1x1) average=%u,%u,%u,%u want ~128,128,64,255", c4[0], c4[1], c4[2], c4[3]);
        if (qok && aok) mt_info(@"2D generateMipmaps (16x16x5 levels): level 2 quadrant colours exact; level 4 1x1 average %u,%u,%u,%u (~128,128,64)", c4[0], c4[1], c4[2], c4[3]);
    }
    return mt_done("blit_mipmap_generation_2d");
}
MT_TEST(blit_mipmap_generation_2d, 60);

// ------------------------------------------------------------------ 5b. mipmap generation on 2D arrays and 3D textures
static int t_blit_mipmap_generation_array_3d(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    // ---- 2D array 8x8x3 levels, 2 slices: red and blue
    {
        MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:8 height:8 mipmapped:YES];
        td.mipmapLevelCount = 3; td.textureType = MTLTextureType2DArray; td.arrayLength = 2;
        td.usage = MTLTextureUsageShaderRead; td.storageMode = MTLStorageModePrivate;
        id<MTLTexture> arr = [d newTextureWithDescriptor:td];
        if (!arr) return mt_abort(@"mipmapped array texture failed");
        const uint8_t sc[2][4] = { {255,0,0,255}, {0,0,255,255} };
        uint8_t src[8 * 8 * 4];
        for (int s = 0; s < 2; s++) {
            for (int i = 0; i < 64; i++) memcpy(src + i * 4, sc[s], 4);
            if (!b_write(d, q, arr, s, 0, 0, 0, 0, 8, 8, 1, 4, src, 8 * 4)) return 1;
        }
        NSUInteger bprBase = 0;
        NSData *base1 = b_read(d, q, arr, 1, 0, 0, 0, 0, 8, 8, 1, 4, &bprBase, NULL);
        const uint8_t *b1px = mt_px(base1, bprBase, 4, 4, 4);
        mt_ck(b1px[2] > 245 && b1px[0] < 10 && b1px[1] < 10, @"array slice 1 level 0 before mipgen = %u,%u,%u,%u want blue (upload worked)", b1px[0], b1px[1], b1px[2], b1px[3]);
        id<MTLCommandBuffer> cb = [q commandBuffer];
        id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder];
        [be generateMipmapsForTexture:arr];
        [be endEncoding];
        if (!mt_commit(cb, @"generateMipmaps array")) return 1;
        NSUInteger bpr = 0;
        NSData *r0 = b_read(d, q, arr, 0, 2, 0, 0, 0, 2, 2, 1, 4, &bpr, NULL);
        NSData *r1 = b_read(d, q, arr, 1, 2, 0, 0, 0, 2, 2, 1, 4, &bpr, NULL);
        const uint8_t *a = mt_px(r0, bpr, 1, 1, 4), *b = mt_px(r1, bpr, 1, 1, 4);
        mt_ck(a[0] > 245 && a[1] < 10 && a[2] < 10 && b[2] > 245 && b[0] < 10 && b[1] < 10,
              @"mipmapped 2D array level 2: slice0=%u,%u,%u,%u want red, slice1=%u,%u,%u,%u want blue", a[0],a[1],a[2],a[3], b[0],b[1],b[2],b[3]);
        if (a[0] > 245 && a[1] < 10 && a[2] < 10 && b[2] > 245 && b[0] < 10 && b[1] < 10)
            mt_info(@"2D array generateMipmaps (8x8x2 slices, 3 levels): level 2 slice 0 red, slice 1 blue");
    }
    // ---- 3D 8x8x4, 4 levels: z<2 red, z>=2 green -> level 2 (2x2x1) should be ~(128,128,0)
    {
        MTLTextureDescriptor *td = [MTLTextureDescriptor new];
        td.textureType = MTLTextureType3D; td.pixelFormat = MTLPixelFormatRGBA8Unorm;
        td.width = 8; td.height = 8; td.depth = 4; td.mipmapLevelCount = 4;
        td.usage = MTLTextureUsageShaderRead; td.storageMode = MTLStorageModePrivate;
        id<MTLTexture> t3 = [d newTextureWithDescriptor:td];
        if (!t3) return mt_abort(@"mipmapped 3D texture failed");
        uint8_t vox[4 * 8 * 8 * 4];
        for (NSUInteger z = 0; z < 4; z++) for (NSUInteger i = 0; i < 64; i++) {
            uint8_t *p = vox + (z * 64 + i) * 4;
            if (z < 2) { p[0] = 255; p[1] = 0; p[2] = 0; } else { p[0] = 0; p[1] = 255; p[2] = 0; }
            p[3] = 255;
        }
        if (!b_write(d, q, t3, 0, 0, 0, 0, 0, 8, 8, 4, 4, vox, 8 * 4)) return 1;
        NSUInteger bprZ = 0;
        NSData *baseZ = b_read(d, q, t3, 0, 0, 0, 0, 3, 8, 8, 1, 4, &bprZ, NULL);
        const uint8_t *bzpx = mt_px(baseZ, bprZ, 4, 4, 4);
        mt_ck(bzpx[1] > 245 && bzpx[0] < 10 && bzpx[2] < 10, @"3D level 0 z=3 before mipgen = %u,%u,%u,%u want green (upload worked)", bzpx[0], bzpx[1], bzpx[2], bzpx[3]);
        mt_info(@"driver gap candidate: nvmtl_vk_cmd_image_gen_mipmaps blits with layerCount=1/depth=1 -> only layer 0 of arrays and first depth slice of 3D are generated; other slices stay uninitialised");
        id<MTLCommandBuffer> cb = [q commandBuffer];
        id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder];
        [be generateMipmapsForTexture:t3];
        [be endEncoding];
        if (!mt_commit(cb, @"generateMipmaps 3D")) return 1;
        NSUInteger bpr = 0;
        NSData *l2 = b_read(d, q, t3, 0, 2, 0, 0, 0, 2, 2, 1, 4, &bpr, NULL);
        NSUInteger bad = 0; int rr = 0, gg = 0;
        for (NSUInteger i = 0; i < 4; i++) {
            const uint8_t *p = (const uint8_t *)l2.bytes + (i / 2) * bpr + (i % 2) * 4;
            rr += p[0]; gg += p[1];
            if (!(abs((int)p[0] - 128) <= 8 && abs((int)p[1] - 128) <= 8 && p[2] <= 8 && p[3] >= 250)) bad++;
        }
        mt_ck(bad == 0, @"mipmapped 3D level 2 (2x2x1): %lu/4 voxels not ~128,128,0 (avg %d,%d)", (unsigned long)bad, rr / 4, gg / 4);
        if (bad == 0) mt_info(@"3D generateMipmaps (8x8x4, 4 levels): level 2 (2x2x1) averages ~128,128,0 from red+green z halves");
    }
    return mt_done("blit_mipmap_generation_array_3d");
}
MT_TEST(blit_mipmap_generation_array_3d, 60);

// ------------------------------------------------------------------ 6. texture views (format, slices, levels)
static int t_blit_texture_views(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *ksrc = @"#include <metal_stdlib>\nusing namespace metal;\n"
                      "kernel void kread(texture2d<float, access::read> t [[texture(0)]], device float4 *o [[buffer(0)]]) {\n"
                      "    o[0] = t.read(uint2(0, 0)); o[1] = t.read(uint2(1, 0));\n"
                      "}\n";
    id<MTLLibrary> lib = mt_lib(ksrc, @"texture_views");
    if (!lib) return 1;
    id<MTLComputePipelineState> cps = mt_cps(lib, @"kread");
    if (!cps) return 1;
    id<MTLBuffer> out = b_shared(d, 64);

    // ---- format reinterpretation RGBA8Unorm -> BGRA8Unorm view
    {
        id<MTLTexture> base = b_tex(d, MTLPixelFormatRGBA8Unorm, 2, 2, MTLTextureUsageShaderRead, MTLStorageModeShared, 1);
        if (!base) return mt_abort(@"base 2x2 texture failed");
        uint8_t px[16] = { 10, 20, 30, 255,   40, 50, 60, 200,   70, 80, 90, 250,   100, 110, 120, 255 };
        [base replaceRegion:MTLRegionMake2D(0, 0, 2, 2) mipmapLevel:0 withBytes:px bytesPerRow:8];
        id<MTLTexture> bgra = [base newTextureViewWithPixelFormat:MTLPixelFormatBGRA8Unorm];
        if (!bgra) { mt_ck(NO, @"newTextureViewWithPixelFormat:BGRA8Unorm returned nil"); return mt_done("blit_texture_views"); }
        mt_ck(bgra.pixelFormat == MTLPixelFormatBGRA8Unorm && bgra.width == 2 && bgra.height == 2, @"BGRA view props pf=%lu size=%lux%lu", (unsigned long)bgra.pixelFormat, (unsigned long)bgra.width, (unsigned long)bgra.height);
        memset(out.contents, 0, 64);
        id<MTLCommandBuffer> cb = [q commandBuffer];
        id<MTLComputeCommandEncoder> ce = [cb computeCommandEncoder];
        [ce setComputePipelineState:cps]; [ce setTexture:bgra atIndex:0]; [ce setBuffer:out offset:0 atIndex:0];
        [ce dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)];
        [ce endEncoding];
        if (!mt_commit(cb, @"BGRA view read")) return 1;
        const float *f = out.contents;
        // memory [10,20,30,255] seen as BGRA -> logical (R=30/255, G=20/255, B=10/255, A=1)
        BOOL ok0 = fabsf(f[0] - 30.0f / 255.0f) < 0.01f && fabsf(f[1] - 20.0f / 255.0f) < 0.01f && fabsf(f[2] - 10.0f / 255.0f) < 0.01f && fabsf(f[3] - 1.0f) < 0.01f;
        BOOL ok1 = fabsf(f[4] - 60.0f / 255.0f) < 0.01f && fabsf(f[5] - 50.0f / 255.0f) < 0.01f && fabsf(f[6] - 40.0f / 255.0f) < 0.01f && fabsf(f[7] - 200.0f / 255.0f) < 0.01f;
        mt_ck(ok0 && ok1, @"RGBA8Unorm->BGRA8Unorm view read: px0=%.3f,%.3f,%.3f,%.3f (want 0.118,0.078,0.039,1) px1=%.3f,%.3f,%.3f,%.3f (want 0.235,0.196,0.157,0.784)",
              f[0], f[1], f[2], f[3], f[4], f[5], f[6], f[7]);
        if (ok0 && ok1) mt_info(@"pixel-format view RGBA8Unorm->BGRA8Unorm: channels swapped R/B on read (30,20,10) and (60,50,40)");
    }

    // ---- 2D array slice view: slice 2 of 3 seen as a single 2D texture
    {
        MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:4 height:4 mipmapped:NO];
        td.textureType = MTLTextureType2DArray; td.arrayLength = 3; td.usage = MTLTextureUsageShaderRead; td.storageMode = MTLStorageModeShared;
        id<MTLTexture> arr = [d newTextureWithDescriptor:td];
        if (!arr) return mt_abort(@"array texture failed");
        const uint8_t sc[3][4] = { {255,0,0,255}, {0,255,0,255}, {0,0,255,255} };
        uint8_t sl[4 * 4 * 4];
        for (int s = 0; s < 3; s++) {
            for (int i = 0; i < 16; i++) memcpy(sl + i * 4, sc[s], 4);
            [arr replaceRegion:MTLRegionMake2D(0, 0, 4, 4) mipmapLevel:0 slice:s withBytes:sl bytesPerRow:16 bytesPerImage:sizeof(sl)];
        }
        id<MTLTexture> view = [arr newTextureViewWithPixelFormat:MTLPixelFormatRGBA8Unorm textureType:MTLTextureType2D levels:NSMakeRange(0, 1) slices:NSMakeRange(2, 1)];
        if (!view) { mt_ck(NO, @"array slice view creation returned nil"); }
        else {
            mt_ck(view.textureType == MTLTextureType2D && view.arrayLength == 1 && view.width == 4 && view.height == 4,
                  @"array slice view props type=%lu arrayLength=%lu size=%lux%lu", (unsigned long)view.textureType, (unsigned long)view.arrayLength, (unsigned long)view.width, (unsigned long)view.height);
            memset(out.contents, 0, 64);
            id<MTLCommandBuffer> cb = [q commandBuffer];
            id<MTLComputeCommandEncoder> ce = [cb computeCommandEncoder];
            [ce setComputePipelineState:cps]; [ce setTexture:view atIndex:0]; [ce setBuffer:out offset:0 atIndex:0];
            [ce dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)];
            [ce endEncoding];
            if (!mt_commit(cb, @"array slice view read")) return 1;
            const float *f = out.contents;
            BOOL ok = fabsf(f[0]) < 0.01f && fabsf(f[1]) < 0.01f && fabsf(f[2] - 1.0f) < 0.01f && fabsf(f[3] - 1.0f) < 0.01f;
            mt_ck(ok, @"array slice view (slice 2) read: %.3f,%.3f,%.3f,%.3f want 0,0,1,1", f[0], f[1], f[2], f[3]);
            if (ok) mt_info(@"2D array slice view (slices {2,1}, type 2D): reads slice 2 blue via texture2d read()");
        }
    }

    // ---- mip-level view: view whose base level is level 1
    {
        id<MTLTexture> base = b_tex(d, MTLPixelFormatRGBA8Unorm, 4, 4, MTLTextureUsageShaderRead, MTLStorageModeShared, 3);
        if (!base) return mt_abort(@"mipmapped base texture failed");
        uint8_t red[4 * 4 * 4]; for (int i = 0; i < 16; i++) { red[i*4]=255; red[i*4+1]=0; red[i*4+2]=0; red[i*4+3]=255; }
        uint8_t grn[2 * 2 * 4]; for (int i = 0; i < 4; i++) { grn[i*4]=0; grn[i*4+1]=255; grn[i*4+2]=0; grn[i*4+3]=255; }
        uint8_t blu[4] = {0, 0, 255, 255};
        [base replaceRegion:MTLRegionMake2D(0, 0, 4, 4) mipmapLevel:0 withBytes:red bytesPerRow:16];
        [base replaceRegion:MTLRegionMake2D(0, 0, 2, 2) mipmapLevel:1 withBytes:grn bytesPerRow:8];
        [base replaceRegion:MTLRegionMake2D(0, 0, 1, 1) mipmapLevel:2 withBytes:blu bytesPerRow:4];
        id<MTLTexture> view = [base newTextureViewWithPixelFormat:MTLPixelFormatRGBA8Unorm textureType:MTLTextureType2D levels:NSMakeRange(1, 1) slices:NSMakeRange(0, 1)];
        if (!view) { mt_ck(NO, @"mip-level view creation returned nil"); }
        else {
            memset(out.contents, 0, 64);
            id<MTLCommandBuffer> cb = [q commandBuffer];
            id<MTLComputeCommandEncoder> ce = [cb computeCommandEncoder];
            [ce setComputePipelineState:cps]; [ce setTexture:view atIndex:0]; [ce setBuffer:out offset:0 atIndex:0];
            [ce dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(1, 1, 1)];
            [ce endEncoding];
            if (!mt_commit(cb, @"mip-level view read")) return 1;
            const float *f = out.contents;
            BOOL ok = fabsf(f[0]) < 0.01f && fabsf(f[1] - 1.0f) < 0.01f && fabsf(f[2]) < 0.01f && fabsf(f[3] - 1.0f) < 0.01f;
            mt_ck(ok, @"mip-level view (baseLevel=1) read: %.3f,%.3f,%.3f,%.3f want 0,1,0,1", f[0], f[1], f[2], f[3]);
            if (ok) mt_info(@"mip-level view (levels {1,1}): view base is level 1, read() returns green (level 0 red shadowed)");
        }
    }
    return mt_done("blit_texture_views");
}
MT_TEST(blit_texture_views, 60);

// ------------------------------------------------------------------ 7. managed/private sync
static int t_blit_managed_private_sync(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    mt_info(@"hasUnifiedMemory=%d (managed storage is %s)", d.hasUnifiedMemory, d.hasUnifiedMemory ? "unified; testing anyway" : "non-unified; Managed is distinct");
    id<MTLBuffer> managed = [d newBufferWithLength:64 options:MTLResourceStorageModeManaged];
    id<MTLBuffer> priv = [d newBufferWithLength:64 options:MTLResourceStorageModePrivate];
    id<MTLBuffer> managed2 = [d newBufferWithLength:64 options:MTLResourceStorageModeManaged];
    if (!managed || !priv || !managed2) return mt_abort(@"buffer allocation failed (managed=%p private=%p managed2=%p)", managed, priv, managed2);
    uint8_t *p = managed.contents;
    for (NSUInteger i = 0; i < 64; i++) p[i] = (uint8_t)(i + 1);
    [managed didModifyRange:NSMakeRange(0, 64)];
    // GPU fill + synchronizeResource (in-encoder) + commit; CPU checks after commit
    id<MTLCommandBuffer> cb = [q commandBuffer];
    id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder];
    [be fillBuffer:managed range:NSMakeRange(0, 32) value:0x3C];
    [be synchronizeResource:managed];
    [be endEncoding];
    if (!mt_commit(cb, @"managed fill + synchronizeResource")) return 1;
    NSUInteger bad = 0;
    for (NSUInteger i = 0; i < 64; i++) {
        uint8_t want = (i < 32) ? 0x3C : (uint8_t)(i + 1);
        if (p[i] != want) bad++;
    }
    mt_ck(bad == 0, @"managed buffer after encoder fill+synchronizeResource: %lu/64 bytes wrong", (unsigned long)bad);
    // CPU edits the range 32..48 and marks it, then GPU copies managed -> private -> managed2
    for (NSUInteger i = 32; i < 48; i++) p[i] = 0x99;
    [managed didModifyRange:NSMakeRange(32, 16)];
    memset(managed2.contents, 0xEE, 64);
    cb = [q commandBuffer]; be = [cb blitCommandEncoder];
    [be copyFromBuffer:managed sourceOffset:0 toBuffer:priv destinationOffset:0 size:64];
    [be copyFromBuffer:priv sourceOffset:0 toBuffer:managed2 destinationOffset:0 size:64];
    [be synchronizeResource:managed2];
    [be endEncoding];
    if (!mt_commit(cb, @"managed->private->managed")) return 1;
    const uint8_t *p2 = managed2.contents;
    NSUInteger bad2 = 0;
    for (NSUInteger i = 0; i < 64; i++) {
        uint8_t want = (i < 32) ? 0x3C : (i < 48 ? 0x99 : (uint8_t)(i + 1));
        if (p2[i] != want) bad2++;
    }
    mt_ck(bad2 == 0, @"managed->private->managed roundtrip: %lu/64 bytes wrong", (unsigned long)bad2);
    if (bad == 0 && bad2 == 0)
        mt_info(@"Managed didModifyRange + sync: fill 0x3C/CPU edit 0x99 roundtripped managed->private->managed exact; synchronizeResource (encoder + resource) honoured");
    return mt_done("blit_managed_private_sync");
}
MT_TEST(blit_managed_private_sync, 60);

// ------------------------------------------------------------------ 8. edge cases: shared replace/get, 1x1, cross-storage, optimizeContents
static int t_blit_edge_cases(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    // ---- shared texture direct replaceRegion/getBytes with tight bytesPerRow
    {
        id<MTLTexture> t = b_tex(d, MTLPixelFormatRGBA8Unorm, 5, 3, MTLTextureUsageShaderRead, MTLStorageModeShared, 1);
        if (!t) return mt_abort(@"shared texture failed");
        uint8_t cpu[5 * 3 * 4];
        for (NSUInteger i = 0; i < sizeof(cpu); i++) cpu[i] = (uint8_t)(i * 11 + 3);
        [t replaceRegion:MTLRegionMake2D(0, 0, 5, 3) mipmapLevel:0 withBytes:cpu bytesPerRow:20];
        uint8_t out[5 * 3 * 4]; memset(out, 0, sizeof(out));
        [t getBytes:out bytesPerRow:20 fromRegion:MTLRegionMake2D(0, 0, 5, 3) mipmapLevel:0];
        mt_ck(memcmp(cpu, out, sizeof(cpu)) == 0, @"shared texture replaceRegion/getBytes 5x3 (bytesPerRow 20) mismatch");
        if (memcmp(cpu, out, sizeof(cpu)) == 0) mt_info(@"shared texture replaceRegion/getBytes 5x3 with tight 20-byte rows: exact");
    }
    // ---- 1x1 texture roundtrip via blit
    {
        id<MTLTexture> t = b_tex(d, MTLPixelFormatRGBA8Unorm, 1, 1, MTLTextureUsageShaderRead, MTLStorageModePrivate, 1);
        if (!t) return mt_abort(@"1x1 texture failed");
        uint8_t px[4] = { 12, 34, 56, 78 };
        if (!b_write(d, q, t, 0, 0, 0, 0, 0, 1, 1, 1, 4, px, 4)) return 1;
        NSUInteger bpr = 0; NSData *r = b_read(d, q, t, 0, 0, 0, 0, 0, 1, 1, 1, 4, &bpr, NULL);
        BOOL ok = memcmp(r.bytes, px, 4) == 0;
        mt_ck(ok, @"1x1 texture blit roundtrip: %u,%u,%u,%u want 12,34,56,78", ((const uint8_t *)r.bytes)[0], ((const uint8_t *)r.bytes)[1], ((const uint8_t *)r.bytes)[2], ((const uint8_t *)r.bytes)[3]);
        // optimizeContentsForGPUAccess followed by readback
        id<MTLCommandBuffer> cb = [q commandBuffer];
        id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder];
        if ([be respondsToSelector:@selector(optimizeContentsForGPUAccess:)]) [be optimizeContentsForGPUAccess:t];
        [be endEncoding];
        BOOL cok = mt_commit(cb, @"optimizeContentsForGPUAccess");
        NSData *r2 = b_read(d, q, t, 0, 0, 0, 0, 0, 1, 1, 1, 4, &bpr, NULL);
        mt_ck(cok && memcmp(r2.bytes, px, 4) == 0, @"1x1 texture after optimizeContentsForGPUAccess: content changed");
        // optimizeContentsForCPUAccess on a shared? call on private texture is permitted in a blit encoder on macOS
        cb = [q commandBuffer]; be = [cb blitCommandEncoder];
        if ([be respondsToSelector:@selector(optimizeContentsForCPUAccess:)]) [be optimizeContentsForCPUAccess:t];
        [be endEncoding];
        BOOL cok2 = mt_commit(cb, @"optimizeContentsForCPUAccess");
        mt_ck(cok2, @"optimizeContentsForCPUAccess command buffer failed");
        if (ok && cok && cok2) mt_info(@"1x1 texture roundtrip exact; optimizeContentsForGPUAccess/CPUAccess accepted with no error");
    }
    // ---- cross-storage texture copy: shared source -> private dest -> buffer
    {
        const NSUInteger W = 9, H = 5, BPP = 4;
        id<MTLTexture> s = b_tex(d, MTLPixelFormatRGBA8Unorm, W, H, MTLTextureUsageShaderRead, MTLStorageModeShared, 1);
        id<MTLTexture> p = b_tex(d, MTLPixelFormatRGBA8Unorm, W, H, MTLTextureUsageShaderRead, MTLStorageModePrivate, 1);
        if (!s || !p) return mt_abort(@"cross-storage textures failed");
        uint8_t cpu[9 * 5 * 4];
        for (NSUInteger i = 0; i < sizeof(cpu); i++) cpu[i] = (uint8_t)(i * 53 + 7);
        [s replaceRegion:MTLRegionMake2D(0, 0, W, H) mipmapLevel:0 withBytes:cpu bytesPerRow:W * BPP];
        id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder];
        [be copyFromTexture:s sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(W, H, 1)
                 toTexture:p destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)];
        [be endEncoding];
        if (!mt_commit(cb, @"shared->private texture copy")) return 1;
        NSUInteger bpr = 0; NSData *r = b_read(d, q, p, 0, 0, 0, 0, 0, W, H, 1, BPP, &bpr, NULL);
        NSUInteger bad = 0;
        for (NSUInteger y = 0; y < H; y++) for (NSUInteger x = 0; x < W; x++)
            if (memcmp((const uint8_t *)r.bytes + y * bpr + x * 4, cpu + (y * W + x) * 4, 4) != 0) bad++;
        mt_ck(bad == 0, @"shared->private texture copy 9x5: %lu/45 pixels differ", (unsigned long)bad);
        if (bad == 0) mt_info(@"cross-storage copyFromTexture shared->private 9x5 exact (45/45 pixels)");
    }
    // ---- shared mipmapped texture: replaceRegion/getBytes on level 1
    {
        id<MTLTexture> t = b_tex(d, MTLPixelFormatRGBA8Unorm, 4, 4, MTLTextureUsageShaderRead, MTLStorageModeShared, 3);
        if (!t) return mt_abort(@"shared mipmapped texture failed");
        uint8_t l1[2 * 2 * 4];
        for (int i = 0; i < 16; i++) l1[i] = (uint8_t)(i * 9 + 1);
        [t replaceRegion:MTLRegionMake2D(0, 0, 2, 2) mipmapLevel:1 withBytes:l1 bytesPerRow:8];
        uint8_t out[16]; memset(out, 0, sizeof(out));
        [t getBytes:out bytesPerRow:8 fromRegion:MTLRegionMake2D(0, 0, 2, 2) mipmapLevel:1];
        mt_ck(memcmp(l1, out, sizeof(l1)) == 0, @"shared mipmapped texture replace/get level 1 mismatch");
        if (memcmp(l1, out, sizeof(l1)) == 0) mt_info(@"shared mipmapped texture replaceRegion/getBytes on mip level 1 (2x2, stride 8): exact");
    }
    return mt_done("blit_edge_cases");
}
MT_TEST(blit_edge_cases, 45);

// ------------------------------------------------------------------ 9. IOSurface-backed blit
static int t_blit_iosurface(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    const NSUInteger W = 64, H = 32;
    NSDictionary *props = @{(id)kIOSurfaceWidth: @(W), (id)kIOSurfaceHeight: @(H), (id)kIOSurfaceBytesPerElement: @(4),
                            (id)kIOSurfacePixelFormat: @((uint32_t)'BGRA')};
    IOSurfaceRef surf = IOSurfaceCreate((__bridge CFDictionaryRef)props);
    if (!surf) return mt_abort(@"IOSurfaceCreate failed");
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:W height:H mipmapped:NO];
    td.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead; td.storageMode = MTLStorageModeShared;
    id<MTLTexture> tex = [d newTextureWithDescriptor:td iosurface:surf plane:0];
    if (!tex) { CFRelease(surf); return mt_abort(@"IOSurface texture creation failed"); }
    // buffer -> IOSurface texture (blit)
    uint8_t src[32 * 256];
    for (NSUInteger y = 0; y < H; y++) for (NSUInteger x = 0; x < W; x++) {
        uint8_t *p = src + y * 256 + x * 4;
        p[0] = (uint8_t)(255 - x * 4); p[1] = (uint8_t)(y * 8); p[2] = (uint8_t)(x * 4); p[3] = 255;   // BGRA order memory
    }
    id<MTLBuffer> inBuf = b_shared(d, sizeof(src)); memcpy(inBuf.contents, src, sizeof(src));
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder];
    [be copyFromBuffer:inBuf sourceOffset:0 sourceBytesPerRow:256 sourceBytesPerImage:sizeof(src)
            sourceSize:MTLSizeMake(W, H, 1) toTexture:tex destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)];
    [be endEncoding];
    if (!mt_commit(cb, @"buffer -> IOSurface texture")) { CFRelease(surf); return 1; }
    IOSurfaceLock(surf, kIOSurfaceLockReadOnly, NULL);
    const uint8_t *base = (const uint8_t *)IOSurfaceGetBaseAddress(surf);
    size_t row = IOSurfaceGetBytesPerRow(surf);
    NSUInteger bad = 0;
    for (NSUInteger y = 0; y < H; y++) for (NSUInteger x = 0; x < W; x++) {
        const uint8_t *g = base + y * row + x * 4;
        const uint8_t *w = src + y * 256 + x * 4;
        if (g[0] != w[0] || g[1] != w[1] || g[2] != w[2] || g[3] != w[3]) bad++;
    }
    const uint8_t *s0 = base + 8 * row + 16 * 4, *s1 = base + 20 * row + 40 * 4;
    uint8_t p0[4] = { s0[0], s0[1], s0[2], s0[3] }, p1[4] = { s1[0], s1[1], s1[2], s1[3] };
    IOSurfaceUnlock(surf, kIOSurfaceLockReadOnly, NULL);
    mt_ck(bad == 0, @"buffer->IOSurface blit: %lu/%lu pixels differ in IOSurface memory", (unsigned long)bad, (unsigned long)(W * H));
    // IOSurface texture -> buffer (blit) with 512 stride
    id<MTLBuffer> outBuf = b_shared(d, 512 * H + 256); memset(outBuf.contents, 0xCC, 512 * H + 256);
    cb = [q commandBuffer]; be = [cb blitCommandEncoder];
    [be copyFromTexture:tex sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(W, H, 1)
               toBuffer:outBuf destinationOffset:256 destinationBytesPerRow:512 destinationBytesPerImage:512 * H];
    [be endEncoding];
    if (!mt_commit(cb, @"IOSurface texture -> buffer")) { CFRelease(surf); return 1; }
    const uint8_t *op = (const uint8_t *)outBuf.contents + 256;
    NSUInteger bad2 = 0;
    for (NSUInteger y = 0; y < H; y++) for (NSUInteger x = 0; x < W; x++) {
        const uint8_t *g = op + y * 512 + x * 4, *w = src + y * 256 + x * 4;
        if (g[0] != w[0] || g[1] != w[1] || g[2] != w[2] || g[3] != w[3]) bad2++;
    }
    mt_ck(bad2 == 0, @"IOSurface->buffer blit: %lu/%lu pixels differ in destination buffer", (unsigned long)bad2, (unsigned long)(W * H));
    if (bad == 0 && bad2 == 0)
        mt_info(@"IOSurface BGRA blit roundtrip 64x32: buffer->IOSurface exact (sample BGRA=%u,%u,%u and %u,%u,%u), IOSurface->buffer offset 256/stride 512 exact",
                p0[0], p0[1], p0[2], p1[0], p1[1], p1[2]);
    CFRelease(surf);
    return mt_done("blit_iosurface");
}
MT_TEST(blit_iosurface, 45);
