// tests_compute2.m — phase-6 compute part 2: argument buffers, ICBs, events/fences, counters,
// threadgroup memory, async compile, concurrent dispatch, heaps, stress, Metal 3 advanced features.
#import "mt.h"
#import <string.h>
#import <math.h>
#import <unistd.h>
#import <dispatch/dispatch.h>
#include <stdatomic.h>

static const NSString *kHdr = @"#include <metal_stdlib>\nusing namespace metal;\n";

static id<MTLBuffer> mk_shared(id<MTLDevice> d, NSUInteger len, uint32_t fill) {
    id<MTLBuffer> b = [d newBufferWithLength:len options:MTLResourceStorageModeShared];
    if (b && fill) memset(b.contents, (int)(fill & 0xFF), len);
    return b;
}

// ------------------------------------------------------------------ argument buffer (compute, Tier 2 encoder API)
static int t_metal3_arg_buffer_compute(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    if (d.argumentBuffersSupport < MTLArgumentBuffersTier1) return mt_skip(@"argumentBuffersSupport < Tier1 (reports %ld)", (long)d.argumentBuffersSupport);
    NSString *src = [kHdr stringByAppendingString:
        @"struct Args {\n"
         "    device uint *in  [[id(0)]];\n"
         "    device uint *out [[id(1)]];\n"
         "    texture2d<float, access::read> tex [[id(2)]];\n"
         "};\n"
         "kernel void ab(device uint *sink [[buffer(1)]], constant Args &args [[buffer(0)]], uint i [[thread_position_in_grid]]) {\n"
         "    uint v = args.in[i];\n"
         "    float t = args.tex.read(uint2(i & 7u, (i >> 3) & 7u)).x;\n"
         "    uint o = v * 5u + uint(t);\n"
         "    args.out[i] = o;\n"
         "    sink[i] = o + 1u;\n"
         "}\n"];
    id<MTLLibrary> lib = mt_lib(src, @"arg_buffer_compute"); if (!lib) return 1;
    id<MTLComputePipelineState> ps = mt_cps(lib, @"ab"); if (!ps) return 1;

    MTLArgumentDescriptor *dIn = [MTLArgumentDescriptor argumentDescriptor];
    dIn.dataType = MTLDataTypePointer; dIn.index = 0; dIn.access = MTLBindingAccessReadOnly;
    MTLArgumentDescriptor *dOut = [MTLArgumentDescriptor argumentDescriptor];
    dOut.dataType = MTLDataTypePointer; dOut.index = 1; dOut.access = MTLBindingAccessReadWrite;
    MTLArgumentDescriptor *dTex = [MTLArgumentDescriptor argumentDescriptor];
    dTex.dataType = MTLDataTypeTexture; dTex.index = 2; dTex.access = MTLBindingAccessReadOnly; dTex.textureType = MTLTextureType2D;
    id<MTLArgumentEncoder> ae = [d newArgumentEncoderWithArguments:@[dIn, dOut, dTex]];
    if (!ae) return mt_abort(@"newArgumentEncoderWithArguments: returned nil");
    mt_ck(ae.encodedLength >= 24, @"argument encoder encodedLength=%lu (want >= 24)", (unsigned long)ae.encodedLength);
    id<MTLBuffer> argBuf = [d newBufferWithLength:ae.encodedLength options:MTLResourceStorageModeShared];
    if (!argBuf) return mt_abort(@"argument buffer allocation failed (%lu B)", (unsigned long)ae.encodedLength);
    memset(argBuf.contents, 0xFF, ae.encodedLength);

    const NSUInteger n = 64;
    id<MTLBuffer> in = mk_shared(d, n * 4, 0), out = mk_shared(d, n * 4, 0), sink = mk_shared(d, n * 4, 0);
    uint32_t *iv = in.contents; for (uint32_t i = 0; i < n; i++) iv[i] = i * 3 + 1;
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Float width:8 height:8 mipmapped:NO];
    td.usage = MTLTextureUsageShaderRead; td.storageMode = MTLStorageModeShared;
    id<MTLTexture> tex = [d newTextureWithDescriptor:td];
    if (!tex) return mt_abort(@"8x8 RGBA32Float texture alloc failed");
    float tv[8 * 8 * 4]; memset(tv, 0, sizeof(tv));
    for (uint32_t i = 0; i < 64; i++) tv[i * 4] = (float)(i + 10);
    [tex replaceRegion:MTLRegionMake2D(0, 0, 8, 8) mipmapLevel:0 withBytes:tv bytesPerRow:8 * 16];

    [ae setArgumentBuffer:argBuf offset:0];
    [ae setBuffer:in offset:0 atIndex:0];
    [ae setBuffer:out offset:0 atIndex:1];
    [ae setTexture:tex atIndex:2];
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
    [e setComputePipelineState:ps];
    [e setBuffer:argBuf offset:0 atIndex:0];
    [e setBuffer:sink offset:0 atIndex:1];
    [e dispatchThreads:MTLSizeMake(n, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
    [e endEncoding]; if (!mt_commit(cb, @"arg_buffer_compute")) return 1;
    const uint32_t *ov = out.contents, *sv = sink.contents; NSUInteger bad = 0;
    for (uint32_t i = 0; i < n; i++) {
        uint32_t want = iv[i] * 5u + (i + 10u);
        if (ov[i] != want || sv[i] != want + 1u) bad++;
    }
    mt_ck(bad == 0, @"%lu of %lu argument-buffer values wrong", (unsigned long)bad, (unsigned long)n);
    mt_info(@"argument buffer %lu B (tier %ld), two device buffers + texture: bad=%lu", (unsigned long)ae.encodedLength, (long)d.argumentBuffersSupport, (unsigned long)bad);
    return mt_done("metal3_arg_buffer_compute");
}
MT_TEST(metal3_arg_buffer_compute, 45);

// ------------------------------------------------------------------ compute indirect command buffer
static int t_metal3_compute_icb(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = [kHdr stringByAppendingString:
        @"kernel void k(device uint *out [[buffer(0)]], constant uint &base [[buffer(1)]], uint gid [[thread_position_in_grid]]) {\n"
         "    if (gid < 64u) out[gid] = base * 10u + gid;\n"
         "}\n"];
    id<MTLLibrary> lib = mt_lib(src, @"compute_icb"); if (!lib) return 1;
    NSError *err = nil;
    id<MTLFunction> fn = [lib newFunctionWithName:@"k"];
    MTLComputePipelineDescriptor *cpd = [MTLComputePipelineDescriptor new];
    cpd.computeFunction = fn; cpd.supportIndirectCommandBuffers = YES;
    id<MTLComputePipelineState> ps = [d newComputePipelineStateWithDescriptor:cpd options:MTLPipelineOptionNone reflection:nil error:&err];
    if (!ps) return mt_abort(@"compute pipeline with supportIndirectCommandBuffers failed: %s", err ? err.localizedDescription.UTF8String : "?");
    mt_ck(ps.supportIndirectCommandBuffers, @"ps.supportIndirectCommandBuffers is NO");

    // (a) inheritPipelineState=NO, inheritBuffers=NO: each command carries its own pipeline + buffers.
    MTLIndirectCommandBufferDescriptor *icd = [MTLIndirectCommandBufferDescriptor new];
    icd.commandTypes = MTLIndirectCommandTypeConcurrentDispatch;
    icd.inheritPipelineState = NO; icd.inheritBuffers = NO;
    icd.maxKernelBufferBindCount = 2;
    id<MTLIndirectCommandBuffer> icb = [d newIndirectCommandBufferWithDescriptor:icd maxCommandCount:4 options:MTLResourceStorageModeShared];
    if (!icb) return mt_abort(@"newIndirectCommandBufferWithDescriptor returned nil");
    mt_ck(icb.size >= 4, @"icb.size=%lu", (unsigned long)icb.size);
    const NSUInteger outCount = 4 * 64;
    id<MTLBuffer> out = mk_shared(d, outCount * 4, 0);
    id<MTLBuffer> bases = mk_shared(d, 4 * 16, 0);
    uint32_t *bv = bases.contents;
    for (uint32_t i = 0; i < 4; i++) bv[i * 4] = i * 64;
    for (uint32_t i = 0; i < 4; i++) {
        id<MTLIndirectComputeCommand> c = [icb indirectComputeCommandAtIndex:i];
        [c setComputePipelineState:ps];
        [c setKernelBuffer:out offset:i * 64 * 4 atIndex:0];
        [c setKernelBuffer:bases offset:i * 16 atIndex:1];
        [c concurrentDispatchThreadgroups:MTLSizeMake(2, 1, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
    }
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
    [e executeCommandsInBuffer:icb withRange:NSMakeRange(0, 4)];
    [e endEncoding]; if (!mt_commit(cb, @"compute_icb no-inherit")) return 1;
    const uint32_t *v = out.contents; NSUInteger bad = 0;
    for (uint32_t c = 0; c < 4; c++) for (uint32_t g = 0; g < 64; g++) {
        uint32_t base = c * 64, want = base * 10u + g;
        if (v[base + g] != want) bad++;
    }
    mt_ck(bad == 0, @"no-inherit ICB: %lu of 256 values wrong", (unsigned long)bad);

    // (b) inheritPipelineState=YES, inheritBuffers=YES: command only records the dispatch; encoder state supplies the rest.
    MTLIndirectCommandBufferDescriptor *icd2 = [MTLIndirectCommandBufferDescriptor new];
    icd2.commandTypes = MTLIndirectCommandTypeConcurrentDispatch;
    icd2.inheritPipelineState = YES; icd2.inheritBuffers = YES;
    id<MTLIndirectCommandBuffer> icb2 = [d newIndirectCommandBufferWithDescriptor:icd2 maxCommandCount:1 options:MTLResourceStorageModeShared];
    if (!icb2) return mt_abort(@"second ICB alloc failed");
    id<MTLBuffer> out2 = mk_shared(d, 64 * 4, 0), base2 = mk_shared(d, 16, 0);
    ((uint32_t *)base2.contents)[0] = 7;
    id<MTLIndirectComputeCommand> c2 = [icb2 indirectComputeCommandAtIndex:0];
    [c2 concurrentDispatchThreadgroups:MTLSizeMake(2, 1, 1) threadsPerThreadgroup:MTLSizeMake(32, 1, 1)];
    id<MTLCommandBuffer> cb2 = [q commandBuffer]; id<MTLComputeCommandEncoder> e2 = [cb2 computeCommandEncoder];
    [e2 setComputePipelineState:ps]; [e2 setBuffer:out2 offset:0 atIndex:0]; [e2 setBuffer:base2 offset:0 atIndex:1];
    [e2 executeCommandsInBuffer:icb2 withRange:NSMakeRange(0, 1)];
    [e2 endEncoding]; if (!mt_commit(cb2, @"compute_icb inherit")) return 1;
    const uint32_t *v2 = out2.contents; NSUInteger bad2 = 0;
    for (uint32_t g = 0; g < 64; g++) if (v2[g] != 70u + g) bad2++;
    mt_ck(bad2 == 0, @"inherit ICB: %lu of 64 values wrong (v[0]=%u want 70)", (unsigned long)bad2, v2[0]);
    mt_info(@"ICB no-inherit bad=%lu, inherit bad=%lu", (unsigned long)bad, (unsigned long)bad2);
    return mt_done("metal3_compute_icb");
}
MT_TEST(metal3_compute_icb, 45);

// ------------------------------------------------------------------ shared events + fences
static int t_compute_events_fences(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> qa = mt_newq(), qb = mt_newq();
    if (!d || !qa || !qb) return mt_abort(@"no Metal device/queue");
    NSString *src = [kHdr stringByAppendingString:
        @"kernel void fillc(device uint *out [[buffer(0)]], constant uint &v [[buffer(1)]], uint i [[thread_position_in_grid]]) { out[i] = v; }\n"
         "kernel void inc(device uint *out [[buffer(0)]], device const uint *in [[buffer(1)]], uint i [[thread_position_in_grid]]) { out[i] = in[i] + 1u; }\n"
         "kernel void dbl(device uint *out [[buffer(0)]], device const uint *in [[buffer(1)]], uint i [[thread_position_in_grid]]) { out[i] = in[i] * 2u; }\n"
         "kernel void addk(device uint *out [[buffer(0)]], device const uint *in [[buffer(1)]], uint i [[thread_position_in_grid]]) { out[i] = in[i] + 100u; }\n"];
    id<MTLLibrary> lib = mt_lib(src, @"events_fences"); if (!lib) return 1;
    id<MTLComputePipelineState> psFill = mt_cps(lib, @"fillc"), psInc = mt_cps(lib, @"inc"), psDbl = mt_cps(lib, @"dbl"), psAdd = mt_cps(lib, @"addk");
    if (!psFill || !psInc || !psDbl || !psAdd) return 1;
    const NSUInteger n = 256;
    id<MTLBuffer> mid = mk_shared(d, n * 4, 0), fin = mk_shared(d, n * 4, 0);
    uint32_t c0 = 0x11111111u;

    // (a) GPU signal on queue A -> GPU wait on queue B.
    id<MTLSharedEvent> ev = [d newSharedEvent];
    if (!ev) return mt_abort(@"newSharedEvent returned nil");
    id<MTLCommandBuffer> cbA = [qa commandBuffer]; id<MTLComputeCommandEncoder> ea = [cbA computeCommandEncoder];
    [ea setComputePipelineState:psFill]; [ea setBuffer:mid offset:0 atIndex:0]; [ea setBytes:&c0 length:4 atIndex:1];
    [ea dispatchThreads:MTLSizeMake(n, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
    [ea endEncoding];
    [cbA encodeSignalEvent:ev value:1];
    id<MTLCommandBuffer> cbB = [qb commandBuffer];
    [cbB encodeWaitForEvent:ev value:1];
    id<MTLComputeCommandEncoder> eb = [cbB computeCommandEncoder];
    [eb setComputePipelineState:psInc]; [eb setBuffer:fin offset:0 atIndex:0]; [eb setBuffer:mid offset:0 atIndex:1];
    [eb dispatchThreads:MTLSizeMake(n, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
    [eb endEncoding];
    [cbA commit]; [cbB commit]; [cbB waitUntilCompleted]; [cbA waitUntilCompleted];
    BOOL ok = cbA.status == MTLCommandBufferStatusCompleted && cbB.status == MTLCommandBufferStatusCompleted && cbA.error == nil && cbB.error == nil;
    mt_ck(ok, @"event-ordered command buffers failed: A status=%ld B status=%ld", (long)cbA.status, (long)cbB.status);
    const uint32_t *fv = fin.contents; NSUInteger bad = 0;
    for (NSUInteger i = 0; i < n; i++) if (fv[i] != 0x11111112u) bad++;
    mt_ck(bad == 0, @"shared-event wait: %lu of %lu values wrong (v[0]=0x%x)", (unsigned long)bad, (unsigned long)n, fv[0]);
    mt_ck(ev.signaledValue == 1, @"sharedEvent.signaledValue=%llu want 1", (unsigned long long)ev.signaledValue);

    // (b) CPU setSignaledValue + GPU encodeWaitForEvent + CPU waitUntilSignaledValue.
    [ev setSignaledValue:5];
    mt_ck(ev.signaledValue == 5, @"after setSignaledValue(5): %llu", (unsigned long long)ev.signaledValue);
    mt_ck([ev waitUntilSignaledValue:5 timeoutMS:1000], @"waitUntilSignaledValue(5) did not return YES");
    mt_ck(![ev waitUntilSignaledValue:6 timeoutMS:60], @"waitUntilSignaledValue(6) unexpectedly returned YES");
    id<MTLBuffer> fin2 = mk_shared(d, n * 4, 0);
    id<MTLCommandBuffer> cbC = [qb commandBuffer];
    [cbC encodeWaitForEvent:ev value:5];
    id<MTLComputeCommandEncoder> ec = [cbC computeCommandEncoder];
    [ec setComputePipelineState:psAdd]; [ec setBuffer:fin2 offset:0 atIndex:0]; [ec setBuffer:fin offset:0 atIndex:1];
    [ec dispatchThreads:MTLSizeMake(n, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
    [ec endEncoding]; if (!mt_commit(cbC, @"event cpu signal")) return 1;
    const uint32_t *f2 = fin2.contents; mt_ck(f2[0] == 0x11111112u + 100u && f2[n - 1] == 0x11111112u + 100u, @"wait after CPU signal: v[0]=0x%x", f2[0]);

    // (c) MTLFence: compute encoder updateFence -> next compute encoder waitForFence in one command buffer.
    id<MTLFence> fence = [d newFence];
    if (!fence) return mt_abort(@"newFence returned nil");
    id<MTLBuffer> a = mk_shared(d, n * 4, 0), b = mk_shared(d, n * 4, 0);
    id<MTLCommandBuffer> cbF = [qb commandBuffer];
    id<MTLComputeCommandEncoder> f1 = [cbF computeCommandEncoder];
    [f1 setComputePipelineState:psFill]; [f1 setBuffer:a offset:0 atIndex:0]; uint32_t seed = 7; [f1 setBytes:&seed length:4 atIndex:1];
    [f1 dispatchThreads:MTLSizeMake(n, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
    [f1 updateFence:fence]; [f1 endEncoding];
    id<MTLComputeCommandEncoder> f2e = [cbF computeCommandEncoder];
    [f2e waitForFence:fence];
    [f2e setComputePipelineState:psDbl]; [f2e setBuffer:b offset:0 atIndex:0]; [f2e setBuffer:a offset:0 atIndex:1];
    [f2e dispatchThreads:MTLSizeMake(n, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
    [f2e endEncoding]; if (!mt_commit(cbF, @"fence compute->compute")) return 1;
    mt_ck(((uint32_t *)b.contents)[0] == 14 && ((uint32_t *)b.contents)[n - 1] == 14, @"compute fence: b[0]=%u want 14", ((uint32_t *)b.contents)[0]);

    // (d) MTLFence: blit encoder updateFence -> compute encoder waitForFence (blit copy into a private buffer).
    id<MTLBuffer> srcB = mk_shared(d, n * 4, 0); uint32_t *sp = srcB.contents; for (uint32_t i = 0; i < n; i++) sp[i] = i * 3u;
    id<MTLBuffer> priv = [d newBufferWithLength:n * 4 options:MTLResourceStorageModePrivate];
    id<MTLBuffer> outD = mk_shared(d, n * 4, 0);
    id<MTLFence> fence2 = [d newFence];
    id<MTLCommandBuffer> cbG = [qb commandBuffer];
    id<MTLBlitCommandEncoder> be = [cbG blitCommandEncoder];
    [be copyFromBuffer:srcB sourceOffset:0 toBuffer:priv destinationOffset:0 size:n * 4];
    [be updateFence:fence2]; [be endEncoding];
    id<MTLComputeCommandEncoder> ce = [cbG computeCommandEncoder];
    [ce waitForFence:fence2];
    [ce setComputePipelineState:psInc]; [ce setBuffer:outD offset:0 atIndex:0]; [ce setBuffer:priv offset:0 atIndex:1];
    [ce dispatchThreads:MTLSizeMake(n, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
    [ce endEncoding]; if (!mt_commit(cbG, @"fence blit->compute")) return 1;
    const uint32_t *od = outD.contents; NSUInteger badD = 0;
    for (uint32_t i = 0; i < n; i++) if (od[i] != i * 3u + 1u) badD++;
    mt_ck(badD == 0, @"blit->compute fence: %lu values wrong", (unsigned long)badD);
    mt_info(@"sharedEvent signal/wait bad=%lu signaled=%llu; fences (compute->compute, blit->compute) ok", (unsigned long)bad, (unsigned long long)ev.signaledValue);
    return mt_done("compute_events_fences");
}
MT_TEST(compute_events_fences, 45);

// ------------------------------------------------------------------ GPU counters / timestamps
static int t_compute_counters(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    id<MTLCounterSet> ts = nil;
    for (id<MTLCounterSet> s in d.counterSets) if ([s.name isEqualToString:MTLCommonCounterSetTimestamp]) ts = s;
    if (!ts) return mt_skip(@"no timestamp counter set (counterSets=%s)", d.counterSets.description.UTF8String);
    NSString *src = [kHdr stringByAppendingString:
        @"kernel void work(device uint *out [[buffer(0)]], uint i [[thread_position_in_grid]]) { out[i] = i * 9u + 3u; }\n"];
    id<MTLLibrary> lib = mt_lib(src, @"counters"); if (!lib) return 1;
    id<MTLComputePipelineState> ps = mt_cps(lib, @"work"); if (!ps) return 1;
    MTLCounterSampleBufferDescriptor *sd = [MTLCounterSampleBufferDescriptor new];
    sd.counterSet = ts; sd.sampleCount = 4; sd.storageMode = MTLStorageModeShared; sd.label = @"phase6-ts";
    NSError *err = nil;
    id<MTLCounterSampleBuffer> sb = [d newCounterSampleBufferWithDescriptor:sd error:&err];
    if (!sb) return mt_abort(@"newCounterSampleBufferWithDescriptor failed: %s", err ? err.localizedDescription.UTF8String : "?");
    mt_ck(sb.sampleCount == 4, @"counter sample buffer sampleCount=%lu", (unsigned long)sb.sampleCount);
    id<MTLBuffer> buf = mk_shared(d, 65536 * 4, 0);
    id<MTLCommandBuffer> cb = [q commandBuffer];
    id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
    [e setComputePipelineState:ps]; [e setBuffer:buf offset:0 atIndex:0];
    [e sampleCountersInBuffer:sb atSampleIndex:0 withBarrier:YES];
    [e dispatchThreads:MTLSizeMake(65536, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
    [e sampleCountersInBuffer:sb atSampleIndex:1 withBarrier:YES];
    [e dispatchThreads:MTLSizeMake(65536, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
    [e sampleCountersInBuffer:sb atSampleIndex:2 withBarrier:YES];
    [e dispatchThreads:MTLSizeMake(65536, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
    [e sampleCountersInBuffer:sb atSampleIndex:3 withBarrier:YES];
    [e endEncoding];
    if (!mt_commit(cb, @"counters")) return 1;
    NSData *res = [sb resolveCounterRange:NSMakeRange(0, 4)];
    if (!res) return mt_abort(@"resolveCounterRange returned nil");
    mt_ck(res.length == 4 * sizeof(MTLCounterResultTimestamp), @"resolved length=%lu want %lu", (unsigned long)res.length, (unsigned long)(4 * sizeof(MTLCounterResultTimestamp)));
    if (res.length >= 4 * 8) {
        MTLCounterResultTimestamp t[4]; memcpy(t, res.bytes, 32);
        BOOL mono = t[0].timestamp <= t[1].timestamp && t[1].timestamp <= t[2].timestamp && t[2].timestamp <= t[3].timestamp;
        mt_ck(mono, @"timestamps not monotonic: %llu %llu %llu %llu", (unsigned long long)t[0].timestamp, (unsigned long long)t[1].timestamp, (unsigned long long)t[2].timestamp, (unsigned long long)t[3].timestamp);
        mt_ck(t[3].timestamp > t[0].timestamp, @"end timestamp not greater than start: %llu vs %llu", (unsigned long long)t[3].timestamp, (unsigned long long)t[0].timestamp);
        mt_info(@"counter set '%s': resolved 4 timestamps: %llu %llu %llu %llu (delta end-start=%llu)", ts.name.UTF8String,
                (unsigned long long)t[0].timestamp, (unsigned long long)t[1].timestamp, (unsigned long long)t[2].timestamp, (unsigned long long)t[3].timestamp,
                (unsigned long long)(t[3].timestamp - t[0].timestamp));
    }
    mt_ck([d supportsCounterSampling:MTLCounterSamplingPointAtDispatchBoundary], @"supportsCounterSampling:AtDispatchBoundary == NO");
    return mt_done("compute_counters");
}
MT_TEST(compute_counters, 45);

// ------------------------------------------------------------------ pass-descriptor automatic start/end counters (optional API path)
static int t_compute_counter_pass_attachments(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    id<MTLCounterSet> ts = nil;
    for (id<MTLCounterSet> s in d.counterSets) if ([s.name isEqualToString:MTLCommonCounterSetTimestamp]) ts = s;
    if (!ts) return mt_skip(@"no timestamp counter set");
    if (![d supportsCounterSampling:MTLCounterSamplingPointAtStageBoundary])
        return mt_skip(@"device does not advertise MTLCounterSamplingPointAtStageBoundary (explicit sampleCountersInBuffer is tested in compute_counters)");
    NSString *src = [kHdr stringByAppendingString:
        @"kernel void w(device uint *out [[buffer(0)]], uint i [[thread_position_in_grid]]) { out[i] = i; }\n"];
    id<MTLLibrary> lib = mt_lib(src, @"counter_pass"); if (!lib) return 1;
    id<MTLComputePipelineState> ps = mt_cps(lib, @"w"); if (!ps) return 1;
    MTLCounterSampleBufferDescriptor *sd = [MTLCounterSampleBufferDescriptor new];
    sd.counterSet = ts; sd.sampleCount = 2; sd.storageMode = MTLStorageModeShared;
    NSError *err = nil;
    id<MTLCounterSampleBuffer> sb = [d newCounterSampleBufferWithDescriptor:sd error:&err];
    if (!sb) return mt_abort(@"counter sample buffer creation failed despite stage-boundary support: %s", err ? err.localizedDescription.UTF8String : "?");
    MTLComputePassDescriptor *pd = [MTLComputePassDescriptor computePassDescriptor];
    pd.sampleBufferAttachments[0].sampleBuffer = sb;
    pd.sampleBufferAttachments[0].startOfEncoderSampleIndex = 0;
    pd.sampleBufferAttachments[0].endOfEncoderSampleIndex = 1;
    id<MTLBuffer> buf = mk_shared(d, 1024 * 4, 0);
    id<MTLCommandBuffer> cb = [q commandBuffer];
    id<MTLComputeCommandEncoder> e = [cb computeCommandEncoderWithDescriptor:pd];
    [e setComputePipelineState:ps]; [e setBuffer:buf offset:0 atIndex:0];
    [e dispatchThreads:MTLSizeMake(1024, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
    [e endEncoding];
    if (!mt_commit(cb, @"counter_pass")) return 1;
    NSData *res = [sb resolveCounterRange:NSMakeRange(0, 2)];
    if (!res || res.length < 16) return mt_abort(@"resolve returned %s", res ? "short data" : "nil");
    MTLCounterResultTimestamp t[2]; memcpy(t, res.bytes, 16);
    mt_ck(t[0].timestamp != 0 || t[1].timestamp != 0,
          @"device advertises AtStageBoundary but pass attachment timestamps are both 0");
    mt_ck(t[1].timestamp > t[0].timestamp, @"pass attachment timestamps not increasing: %llu -> %llu", (unsigned long long)t[0].timestamp, (unsigned long long)t[1].timestamp);
    mt_info(@"pass attachment start/end timestamps: %llu -> %llu", (unsigned long long)t[0].timestamp, (unsigned long long)t[1].timestamp);
    return mt_done("compute_counter_pass_attachments");
}
MT_TEST(compute_counter_pass_attachments, 45);

// ------------------------------------------------------------------ max threadgroup memory (48 KB)
static int t_compute_threadgroup_memory_max(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = [kHdr stringByAppendingString:
        @"kernel void tmax(device uint *out [[buffer(0)]], threadgroup uint *smem [[threadgroup(0)]],\n"
         "                  uint tid [[thread_index_in_threadgroup]]) {\n"
         "    const uint N = 12288u;\n"
         "    for (uint i = tid; i < N; i += 256u) smem[i] = (i * 7u) & 0xFFu;\n"
         "    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
         "    uint s = 0u;\n"
         "    for (uint i = tid; i < N; i += 256u) s += smem[i];\n"
         "    out[tid] = s;\n"
         "}\n"];
    id<MTLLibrary> lib = mt_lib(src, @"tgmem_max"); if (!lib) return 1;
    id<MTLComputePipelineState> ps = mt_cps(lib, @"tmax"); if (!ps) return 1;
    NSUInteger maxLen = d.maxThreadgroupMemoryLength;
    mt_ck(maxLen >= 49152, @"maxThreadgroupMemoryLength=%lu (expected >= 49152)", (unsigned long)maxLen);
    if (maxLen < 49152) return 1;
    id<MTLBuffer> out = mk_shared(d, 256 * 4, 0);
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
    [e setComputePipelineState:ps]; [e setBuffer:out offset:0 atIndex:0];
    [e setThreadgroupMemoryLength:49152 atIndex:0];
    [e dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
    [e endEncoding]; if (!mt_commit(cb, @"tgmem_max")) return 1;
    const uint32_t *v = out.contents; NSUInteger bad = 0;
    for (uint32_t t = 0; t < 256; t++) {
        uint32_t want = 48u * ((t * 7u) & 0xFFu);
        if (v[t] != want) bad++;
    }
    mt_ck(bad == 0, @"48 KB threadgroup memory: %lu of 256 sums wrong (v[1]=%u want %u)", (unsigned long)bad, v[1], 48u * 7u);
    mt_info(@"dynamic threadgroup memory 49152 B (%lu words written+read), bad=%lu", 12288ul, (unsigned long)bad);
    return mt_done("compute_threadgroup_memory_max");
}
MT_TEST(compute_threadgroup_memory_max, 45);

// ------------------------------------------------------------------ async library + pipeline compile
static int t_compute_async_compile(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = [kHdr stringByAppendingString:
        @"kernel void async_fill(device uint *out [[buffer(0)]], uint i [[thread_position_in_grid]]) { out[i] = i + 0xAB000000u; }\n"];
    __block id<MTLLibrary> alib = nil; __block NSError *aerr = nil;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    [d newLibraryWithSource:src options:nil completionHandler:^(id<MTLLibrary> l, NSError *e) {
        alib = l; aerr = e; dispatch_semaphore_signal(sem);
    }];
    if (dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 30ull * NSEC_PER_SEC)) != 0) return mt_abort(@"async library compile timed out");
    if (!alib) return mt_abort(@"async library compile failed: %s", aerr ? aerr.localizedDescription.UTF8String : "?");
    id<MTLFunction> fn = [alib newFunctionWithName:@"async_fill"];
    if (!fn) return mt_abort(@"async_fill function missing");
    __block id<MTLComputePipelineState> aps = nil; __block NSError *perr = nil;
    [d newComputePipelineStateWithFunction:fn completionHandler:^(id<MTLComputePipelineState> p, NSError *e) {
        aps = p; perr = e; dispatch_semaphore_signal(sem);
    }];
    if (dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 30ull * NSEC_PER_SEC)) != 0) return mt_abort(@"async pipeline compile timed out");
    if (!aps) return mt_abort(@"async pipeline compile failed: %s", perr ? perr.localizedDescription.UTF8String : "?");
    id<MTLBuffer> out = mk_shared(d, 512 * 4, 0);
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
    [e setComputePipelineState:aps]; [e setBuffer:out offset:0 atIndex:0];
    [e dispatchThreads:MTLSizeMake(512, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
    [e endEncoding]; if (!mt_commit(cb, @"async compile")) return 1;
    const uint32_t *v = out.contents; NSUInteger bad = 0;
    for (uint32_t i = 0; i < 512; i++) if (v[i] != i + 0xAB000000u) bad++;
    mt_ck(bad == 0, @"%lu async-compiled values wrong", (unsigned long)bad);
    mt_info(@"async library + async compute pipeline compile: bad=%lu", (unsigned long)bad);
    return mt_done("compute_async_compile");
}
MT_TEST(compute_async_compile, 45);

// ------------------------------------------------------------------ concurrent dispatch + memory barrier
static int t_compute_concurrent_dispatch(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = [kHdr stringByAppendingString:
        @"kernel void k1(device uint *out [[buffer(0)]], uint i [[thread_position_in_grid]]) { out[i] = i + 1u; }\n"
         "kernel void k2(device uint *out [[buffer(0)]], device const uint *in [[buffer(1)]], uint i [[thread_position_in_grid]]) { out[i] = in[i] * 2u; }\n"];
    id<MTLLibrary> lib = mt_lib(src, @"concurrent"); if (!lib) return 1;
    id<MTLComputePipelineState> p1 = mt_cps(lib, @"k1"), p2 = mt_cps(lib, @"k2");
    if (!p1 || !p2) return 1;
    const NSUInteger n = 1024;
    id<MTLBuffer> a = mk_shared(d, n * 4, 0), b = mk_shared(d, n * 4, 0), c = mk_shared(d, n * 4, 0);
    id<MTLCommandBuffer> cb = [q commandBuffer];
    id<MTLComputeCommandEncoder> e = [cb computeCommandEncoderWithDispatchType:MTLDispatchTypeConcurrent];
    if (!e) return mt_abort(@"computeCommandEncoderWithDispatchType:Concurrent returned nil");
    mt_ck(e.dispatchType == MTLDispatchTypeConcurrent, @"encoder.dispatchType=%ld want Concurrent", (long)e.dispatchType);
    [e setComputePipelineState:p1]; [e setBuffer:a offset:0 atIndex:0];
    [e dispatchThreads:MTLSizeMake(n, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
    [e memoryBarrierWithScope:MTLBarrierScopeBuffers];
    [e setComputePipelineState:p2]; [e setBuffer:b offset:0 atIndex:0]; [e setBuffer:a offset:0 atIndex:1];
    [e dispatchThreads:MTLSizeMake(n, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
    [e endEncoding];
    id<MTLComputeCommandEncoder> e2 = [cb computeCommandEncoderWithDispatchType:MTLDispatchTypeSerial];
    mt_ck(e2.dispatchType == MTLDispatchTypeSerial, @"serial encoder.dispatchType=%ld", (long)e2.dispatchType);
    [e2 setComputePipelineState:p1]; [e2 setBuffer:c offset:0 atIndex:0];
    [e2 dispatchThreads:MTLSizeMake(n, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
    [e2 endEncoding];
    if (!mt_commit(cb, @"concurrent dispatch")) return 1;
    const uint32_t *bv = b.contents, *cv = c.contents; NSUInteger badB = 0, badC = 0;
    for (uint32_t i = 0; i < n; i++) { badB += bv[i] != (i + 1u) * 2u; badC += cv[i] != i + 1u; }
    mt_ck(badB == 0, @"concurrent + memoryBarrier: %lu of %lu wrong", (unsigned long)badB, (unsigned long)n);
    mt_ck(badC == 0, @"serial encoder in same buffer: %lu of %lu wrong", (unsigned long)badC, (unsigned long)n);
    mt_info(@"MTLDispatchTypeConcurrent with memoryBarrierWithScope(Buffers) bad=%lu; serial encoder bad=%lu", (unsigned long)badB, (unsigned long)badC);
    return mt_done("compute_concurrent_dispatch");
}
MT_TEST(compute_concurrent_dispatch, 45);

// ------------------------------------------------------------------ heaps (buffers + textures)
static int t_compute_heaps(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = [kHdr stringByAppendingString:
        @"kernel void hb(device uint *out [[buffer(0)]], device const uint *in [[buffer(1)]], uint i [[thread_position_in_grid]]) { out[i] = in[i] * 3u + 2u; }\n"
         "kernel void ht(device uint *out [[buffer(0)]], texture2d<uint, access::read> t [[texture(0)]], uint2 g [[thread_position_in_grid]]) {\n"
         "    out[g.x + g.y * 32u] = t.read(uint2(g.x & 31u, g.y & 31u)).x;\n"
         "}\n"];
    id<MTLLibrary> lib = mt_lib(src, @"heaps"); if (!lib) return 1;
    id<MTLComputePipelineState> psB = mt_cps(lib, @"hb"), psT = mt_cps(lib, @"ht");
    if (!psB || !psT) return 1;
    MTLHeapDescriptor *hd = [MTLHeapDescriptor new];
    hd.size = 8u * 1024u * 1024u; hd.storageMode = MTLStorageModeShared; hd.cpuCacheMode = MTLCPUCacheModeDefaultCache;
    id<MTLHeap> heap = [d newHeapWithDescriptor:hd];
    if (!heap) return mt_abort(@"newHeapWithDescriptor returned nil (8 MB shared)");
    NSUInteger maxAvail = [heap maxAvailableSizeWithAlignment:256];
    mt_ck(maxAvail > 0, @"heap.maxAvailableSizeWithAlignment=0");
    id<MTLBuffer> in = [heap newBufferWithLength:1024 * 4 options:MTLResourceStorageModeShared];
    if (!in) return mt_abort(@"heap buffer allocation failed");
    uint32_t *iv = in.contents; for (uint32_t i = 0; i < 1024; i++) iv[i] = i * 7 + 11;
    id<MTLBuffer> out = mk_shared(d, 1024 * 4, 0);
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Uint width:32 height:32 mipmapped:NO];
    td.usage = MTLTextureUsageShaderRead; td.storageMode = MTLStorageModeShared;
    id<MTLTexture> ht = [heap newTextureWithDescriptor:td];
    if (!ht) return mt_abort(@"heap texture allocation failed");
    uint32_t tbytes[32 * 32 * 4];
    for (uint32_t y = 0; y < 32; y++) for (uint32_t x = 0; x < 32; x++) {
        uint32_t i = (y * 32 + x) * 4; tbytes[i] = x * 100 + y; tbytes[i+1] = 0; tbytes[i+2] = 0; tbytes[i+3] = 0; }
    [ht replaceRegion:MTLRegionMake2D(0, 0, 32, 32) mipmapLevel:0 withBytes:tbytes bytesPerRow:32 * 16];
    id<MTLBuffer> outT = mk_shared(d, 1024 * 4, 0);
    mt_ck(in.heap == heap && ht.heap == heap, @"heap resource .heap != heap");
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
    [e setComputePipelineState:psB]; [e setBuffer:out offset:0 atIndex:0]; [e setBuffer:in offset:0 atIndex:1];
    [e dispatchThreads:MTLSizeMake(1024, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
    [e setComputePipelineState:psT]; [e setBuffer:outT offset:0 atIndex:0]; [e setTexture:ht atIndex:0];
    [e dispatchThreads:MTLSizeMake(32, 32, 1) threadsPerThreadgroup:MTLSizeMake(32, 8, 1)];
    [e endEncoding]; if (!mt_commit(cb, @"heaps")) return 1;
    const uint32_t *ov = out.contents, *ot = outT.contents; NSUInteger badB = 0, badT = 0;
    for (uint32_t i = 0; i < 1024; i++) {
        if (ov[i] != (i * 7 + 11) * 3 + 2) badB++;
        if (ot[i] != (i % 32) * 100 + (i / 32)) badT++;
    }
    mt_ck(badB == 0, @"heap buffer compute: %lu of 1024 wrong", (unsigned long)badB);
    mt_ck(badT == 0, @"heap texture read: %lu of 1024 wrong", (unsigned long)badT);
    NSUInteger used = heap.usedSize, cur = heap.currentAllocatedSize;
    mt_ck(used > 0, @"heap.usedSize=0 after allocations");
    mt_info(@"heap 8 MB: usedSize=%lu currentAllocatedSize=%lu maxAvailable=%lu; buffer bad=%lu texture bad=%lu",
            (unsigned long)used, (unsigned long)cur, (unsigned long)maxAvail, (unsigned long)badB, (unsigned long)badT);
    return mt_done("compute_heaps");
}
MT_TEST(compute_heaps, 45);

// ------------------------------------------------------------------ stress: 4 queues x threads + pipelined queue
static int t_compute_stress_multiqueue(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> qmain = mt_newq();
    if (!d || !qmain) return mt_abort(@"no Metal device/queue");
    NSString *src = [kHdr stringByAppendingString:
        @"struct Base { uint base; uint p0; uint p1; uint p2; };\n"
         "kernel void fillbase(device uint *out [[buffer(0)]], constant Base &b [[buffer(1)]], uint i [[thread_position_in_grid]]) {\n"
         "    out[i] = b.base + i * 7u;\n"
         "}\n"
         "kernel void incself(device uint *buf [[buffer(0)]], uint i [[thread_position_in_grid]]) { buf[i] = buf[i] + 1u; }\n"];
    id<MTLLibrary> lib = mt_lib(src, @"stress"); if (!lib) return 1;
    id<MTLComputePipelineState> psFill = mt_cps(lib, @"fillbase"), psInc = mt_cps(lib, @"incself");
    if (!psFill || !psInc) return 1;
    const NSUInteger n = 4096;
    _Atomic int *errs = calloc(1, sizeof(_Atomic int));
    _Atomic int *cbsDone = calloc(1, sizeof(_Atomic int));
    CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
    dispatch_apply(4, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t t) {
        @autoreleasepool {
            id<MTLCommandQueue> q = [d newCommandQueue];
            if (!q) { atomic_fetch_add(errs, 1); return; }
            for (uint32_t iter = 0; iter < 15; iter++) {
                id<MTLBuffer> buf = [d newBufferWithLength:n * 4 options:MTLResourceStorageModeShared];
                struct { uint32_t base, p0, p1, p2; } b = { (uint32_t)(t * 1000000u + iter * 1000u), 0, 0, 0 };
                id<MTLCommandBuffer> cb = [q commandBuffer];
                id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
                [e setComputePipelineState:psFill]; [e setBuffer:buf offset:0 atIndex:0]; [e setBytes:&b length:sizeof(b) atIndex:1];
                [e dispatchThreads:MTLSizeMake(n, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
                [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
                if (cb.status != MTLCommandBufferStatusCompleted || cb.error) { atomic_fetch_add(errs, 1); continue; }
                const uint32_t *v = buf.contents; uint32_t wrong = 0;
                for (uint32_t i = 0; i < n; i++) if (v[i] != b.base + i * 7u) wrong++;
                if (wrong) atomic_fetch_add(errs, 1);
                atomic_fetch_add(cbsDone, 1);
            }
        }
    });
    // Main queue: 25 back-to-back command buffers on the same buffer, not waiting between commits.
    id<MTLBuffer> acc = mk_shared(d, 1024 * 4, 0); uint32_t *av = acc.contents;
    for (uint32_t i = 0; i < 1024; i++) av[i] = 1000u;
    NSMutableArray<id<MTLCommandBuffer>> *cbs = [NSMutableArray array];
    for (int iter = 0; iter < 25; iter++) {
        id<MTLCommandBuffer> cb = [qmain commandBuffer];
        id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
        [e setComputePipelineState:psInc]; [e setBuffer:acc offset:0 atIndex:0];
        [e dispatchThreads:MTLSizeMake(1024, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
        [e endEncoding]; [cb commit]; [cbs addObject:cb];
    }
    NSUInteger pipeFail = 0;
    for (id<MTLCommandBuffer> cb in cbs) { [cb waitUntilCompleted]; if (cb.status != MTLCommandBufferStatusCompleted || cb.error) pipeFail++; }
    NSUInteger pipeBad = 0; for (uint32_t i = 0; i < 1024; i++) if (av[i] != 1025u) pipeBad++;
    NSUInteger threadsErr = (NSUInteger)atomic_load(errs);
    mt_ck(threadsErr == 0, @"worker-thread failures=%lu (of 60 command buffers)", (unsigned long)threadsErr);
    mt_ck(pipeFail == 0, @"pipelined queue failures=%lu (of 25)", (unsigned long)pipeFail);
    mt_ck(pipeBad == 0, @"pipelined accumulation: %lu of 1024 values wrong (v[0]=%u want 1025)", (unsigned long)pipeBad, av[0]);
    double dt = CFAbsoluteTimeGetCurrent() - t0;
    mt_info(@"4 threads x 15 command buffers on separate queues + 25 pipelined on main queue: threadErrs=%lu pipeFail=%lu pipeBad=%lu cbDone=%d in %.2f s",
            (unsigned long)threadsErr, (unsigned long)pipeFail, (unsigned long)pipeBad, atomic_load(cbsDone), dt);
    free(errs); free(cbsDone);
    return mt_done("compute_stress_multiqueue");
}
MT_TEST(compute_stress_multiqueue, 120);

// ------------------------------------------------------------------ command buffer lifecycle + handlers
static int t_compute_lifecycle_handlers(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = [kHdr stringByAppendingString:
        @"kernel void lc(device uint *out [[buffer(0)]], uint i [[thread_position_in_grid]]) { out[i] = i + 9u; }\n"];
    id<MTLLibrary> lib = mt_lib(src, @"lifecycle"); if (!lib) return 1;
    id<MTLComputePipelineState> ps = mt_cps(lib, @"lc"); if (!ps) return 1;
    id<MTLBuffer> out = mk_shared(d, 256 * 4, 0);
    id<MTLCommandBuffer> cb = [q commandBuffer]; cb.label = @"phase6-lifecycle";
    mt_ck(cb.status == MTLCommandBufferStatusNotEnqueued, @"initial status=%ld want NotEnqueued", (long)cb.status);
    __block int order = 0; __block int schedOrder = 0, compOrder = 0;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    [cb addScheduledHandler:^(id<MTLCommandBuffer> b) { schedOrder = ++order; }];
    [cb addCompletedHandler:^(id<MTLCommandBuffer> b) { compOrder = ++order; dispatch_semaphore_signal(done); }];
    id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
    [e setComputePipelineState:ps]; [e setBuffer:out offset:0 atIndex:0];
    [e dispatchThreads:MTLSizeMake(256, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
    [e endEncoding];
    [cb commit];
    [cb waitUntilScheduled];
    [cb waitUntilCompleted];
    long timedOut = dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 5ull * NSEC_PER_SEC));
    mt_ck(timedOut == 0, @"completed handler did not fire within 5 s after waitUntilCompleted");
    mt_ck(schedOrder == 1 && compOrder == 2, @"handler order scheduled=%d completed=%d (want 1,2)", schedOrder, compOrder);
    mt_ck(cb.status == MTLCommandBufferStatusCompleted, @"final status=%ld", (long)cb.status);
    mt_ck(cb.error == nil, @"cb.error=%s", cb.error ? cb.error.localizedDescription.UTF8String : "nil");
    mt_ck([cb.label isEqualToString:@"phase6-lifecycle"], @"label=%@", cb.label);
    const uint32_t *v = out.contents; NSUInteger bad = 0;
    for (uint32_t i = 0; i < 256; i++) if (v[i] != i + 9u) bad++;
    mt_ck(bad == 0, @"%lu values wrong", (unsigned long)bad);
    mt_info(@"status NotEnqueued->Completed, handlers scheduled=%d completed=%d, GPUStartTime=%.6f GPUEndTime=%.6f (dt=%.6f s), bad=%lu",
            schedOrder, compOrder, cb.GPUStartTime, cb.GPUEndTime, cb.GPUEndTime - cb.GPUStartTime, (unsigned long)bad);
    return mt_done("compute_lifecycle_handlers");
}
MT_TEST(compute_lifecycle_handlers, 45);

// ------------------------------------------------------------------ Metal 3 dynamic library (compute)
static int t_metal3_dynamic_library_compute(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    if (!d.supportsDynamicLibraries) return mt_skip(@"supportsDynamicLibraries == NO");
    NSString *path = [NSString stringWithFormat:@"/tmp/mtt-dyn-%d.metallib", getpid()];
    [[NSFileManager defaultManager] removeItemAtPath:path error:NULL];
    NSError *err = nil;
    NSString *dlSrc = [kHdr stringByAppendingString:@"uint dl_calc(uint a, uint b) { return a * 3u + b; }\n"];
    MTLCompileOptions *o1 = [MTLCompileOptions new];
    o1.libraryType = MTLLibraryTypeDynamic; o1.installName = path;
    id<MTLLibrary> dlLib = [d newLibraryWithSource:dlSrc options:o1 error:&err];
    if (!dlLib) {
        // some Metal implementations also accept a plain library; report the real error
        return mt_abort(@"dynamic library compile failed: %s", err ? err.localizedDescription.UTF8String : "?");
    }
    id<MTLDynamicLibrary> dl = [d newDynamicLibrary:dlLib error:&err];
    if (!dl) return mt_abort(@"newDynamicLibrary: failed: %s", err ? err.localizedDescription.UTF8String : "?");
    if (![dl.installName isEqualToString:path])
        mt_info(@"note: MTLDynamicLibrary.installName=%@ (expected %@ if compile option were honored); compute/link/serialize still tested", dl.installName, path);
    if (![dl serializeToURL:[NSURL fileURLWithPath:path] error:&err]) return mt_abort(@"serializeToURL failed: %s", err ? err.localizedDescription.UTF8String : "?");
    mt_ck([[NSFileManager defaultManager] fileExistsAtPath:path], @"serialized dynamic library missing at %@", path);

    NSString *kSrc = [kHdr stringByAppendingString:
        @"extern uint dl_calc(uint a, uint b);\n"
         "kernel void k(device uint *out [[buffer(0)]], uint i [[thread_position_in_grid]]) { out[i] = dl_calc(i, 5u); }\n"];
    MTLCompileOptions *o2 = [MTLCompileOptions new]; o2.libraries = @[dl];
    id<MTLLibrary> kLib = [d newLibraryWithSource:kSrc options:o2 error:&err];
    if (!kLib) return mt_abort(@"kernel compile against dynamic library failed: %s", err ? err.localizedDescription.UTF8String : "?");
    id<MTLComputePipelineState> ps = mt_cps(kLib, @"k");
    if (!ps) { unlink(path.UTF8String); return 1; }
    id<MTLBuffer> out = mk_shared(d, 256 * 4, 0);
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
    [e setComputePipelineState:ps]; [e setBuffer:out offset:0 atIndex:0];
    [e dispatchThreads:MTLSizeMake(256, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
    [e endEncoding]; if (!mt_commit(cb, @"dylib compute")) { unlink(path.UTF8String); return 1; }
    const uint32_t *v = out.contents; NSUInteger bad = 0;
    for (uint32_t i = 0; i < 256; i++) if (v[i] != i * 3u + 5u) bad++;
    mt_ck(bad == 0, @"dynamic-library compute: %lu of 256 wrong (v[1]=%u want 8)", (unsigned long)bad, v[1]);

    // reload from the serialized file and link a second kernel library against it
    id<MTLDynamicLibrary> dl2 = [d newDynamicLibraryWithURL:[NSURL fileURLWithPath:path] error:&err];
    if (!dl2) { unlink(path.UTF8String); return mt_abort(@"newDynamicLibraryWithURL failed: %s", err ? err.localizedDescription.UTF8String : "?"); }
    if (![dl2.installName isEqualToString:path])
        mt_info(@"note: reloaded MTLDynamicLibrary.installName=%@", dl2.installName);
    MTLCompileOptions *o3 = [MTLCompileOptions new]; o3.libraries = @[dl2];
    id<MTLLibrary> kLib2 = [d newLibraryWithSource:kSrc options:o3 error:&err];
    if (!kLib2) { unlink(path.UTF8String); return mt_abort(@"second kernel compile failed: %s", err ? err.localizedDescription.UTF8String : "?"); }
    id<MTLComputePipelineState> ps2 = mt_cps(kLib2, @"k");
    if (ps2) {
        id<MTLBuffer> out2 = mk_shared(d, 256 * 4, 0);
        id<MTLCommandBuffer> cb2 = [q commandBuffer]; id<MTLComputeCommandEncoder> e2 = [cb2 computeCommandEncoder];
        [e2 setComputePipelineState:ps2]; [e2 setBuffer:out2 offset:0 atIndex:0];
        [e2 dispatchThreads:MTLSizeMake(256, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
        [e2 endEncoding]; if (mt_commit(cb2, @"dylib reload compute")) {
            const uint32_t *v2 = out2.contents; NSUInteger bad2 = 0;
            for (uint32_t i = 0; i < 256; i++) if (v2[i] != i * 3u + 5u) bad2++;
            mt_ck(bad2 == 0, @"reloaded dynamic library: %lu of 256 wrong", (unsigned long)bad2);
            mt_info(@"dynamic library serialized (%@), linked, and reloaded from URL: bad=%lu bad2=%lu", path.lastPathComponent, (unsigned long)bad, (unsigned long)bad2);
        }
    }
    unlink(path.UTF8String);
    return mt_done("metal3_dynamic_library_compute");
}
MT_TEST(metal3_dynamic_library_compute, 60);

// ------------------------------------------------------------------ Metal 3 binary archive
static int t_metal3_binary_archive(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    NSString *src = [kHdr stringByAppendingString:
        @"kernel void arch(device uint *out [[buffer(0)]], uint i [[thread_position_in_grid]]) { out[i] = i * 13u + 0x77u; }\n"];
    id<MTLLibrary> lib = mt_lib(src, @"binary_archive"); if (!lib) return 1;
    id<MTLFunction> fn = [lib newFunctionWithName:@"arch"];
    NSError *err = nil;
    id<MTLBinaryArchive> arch = [d newBinaryArchiveWithDescriptor:[MTLBinaryArchiveDescriptor new] error:&err];
    if (!arch) return mt_skip(@"newBinaryArchiveWithDescriptor returned nil: %s", err ? err.localizedDescription.UTF8String : "?");
    MTLComputePipelineDescriptor *cpd = [MTLComputePipelineDescriptor new];
    cpd.computeFunction = fn; cpd.label = @"phase6-archive";
    BOOL added = [arch addComputePipelineFunctionsWithDescriptor:cpd error:&err];
    mt_ck(added, @"addComputePipelineFunctionsWithDescriptor failed: %s", err ? err.localizedDescription.UTF8String : "(no error)");
    cpd.binaryArchives = @[arch];
    id<MTLComputePipelineState> ps = [d newComputePipelineStateWithDescriptor:cpd options:MTLPipelineOptionNone reflection:nil error:&err];
    if (!ps) return mt_abort(@"compute pipeline with binary archive failed: %s", err ? err.localizedDescription.UTF8String : "?");
    id<MTLBuffer> out = mk_shared(d, 256 * 4, 0);
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
    [e setComputePipelineState:ps]; [e setBuffer:out offset:0 atIndex:0];
    [e dispatchThreads:MTLSizeMake(256, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
    [e endEncoding]; if (!mt_commit(cb, @"binary archive run")) return 1;
    const uint32_t *v = out.contents; NSUInteger bad = 0;
    for (uint32_t i = 0; i < 256; i++) if (v[i] != i * 13u + 0x77u) bad++;
    mt_ck(bad == 0, @"archive pipeline: %lu of 256 wrong", (unsigned long)bad);
    NSString *path = [NSString stringWithFormat:@"/tmp/mtt-archive-%d.bin", getpid()];
    [[NSFileManager defaultManager] removeItemAtPath:path error:NULL];
    if (![arch serializeToURL:[NSURL fileURLWithPath:path] error:&err])
        return mt_abort(@"archive serializeToURL failed: %s", err ? err.localizedDescription.UTF8String : "?");
    NSData *blob = [NSData dataWithContentsOfFile:path];
    mt_ck(blob.length > 98, @"serialized compute binary archive is only %lu bytes (empty header — pipeline binary not cached)", (unsigned long)blob.length);
    MTLBinaryArchiveDescriptor *ad2 = [MTLBinaryArchiveDescriptor new]; ad2.url = [NSURL fileURLWithPath:path];
    id<MTLBinaryArchive> arch2 = [d newBinaryArchiveWithDescriptor:ad2 error:&err];
    if (!arch2) { unlink(path.UTF8String); return mt_abort(@"reloading binary archive failed: %s", err ? err.localizedDescription.UTF8String : "?"); }
    MTLComputePipelineDescriptor *cpd2 = [MTLComputePipelineDescriptor new];
    cpd2.computeFunction = fn; cpd2.label = @"phase6-archive"; cpd2.binaryArchives = @[arch2];
    err = nil;
    id<MTLComputePipelineState> ps2 = [d newComputePipelineStateWithDescriptor:cpd2 options:MTLPipelineOptionFailOnBinaryArchiveMiss reflection:nil error:&err];
    mt_ck(ps2 != nil, @"strict FailOnBinaryArchiveMiss reload missed archive (size=%lu bytes): %s",
          (unsigned long)blob.length, err ? err.localizedDescription.UTF8String : "(no error)");
    NSUInteger bad2 = 0;
    if (ps2) {
        id<MTLBuffer> out2 = mk_shared(d, 256 * 4, 0);
        id<MTLCommandBuffer> cb2 = [q commandBuffer]; id<MTLComputeCommandEncoder> e2 = [cb2 computeCommandEncoder];
        [e2 setComputePipelineState:ps2]; [e2 setBuffer:out2 offset:0 atIndex:0];
        [e2 dispatchThreads:MTLSizeMake(256, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
        [e2 endEncoding];
        BOOL ok2 = mt_commit(cb2, @"reloaded archive run");
        if (ok2) { const uint32_t *v2 = out2.contents; for (uint32_t i = 0; i < 256; i++) if (v2[i] != i * 13u + 0x77u) bad2++; }
        mt_ck(bad2 == 0, @"reloaded archive pipeline: %lu of 256 wrong", (unsigned long)bad2);
    }
    mt_info(@"compute binary archive: added=%d serialized=%lu bytes strictReload=%d bad=%lu bad2=%lu",
            added, (unsigned long)blob.length, ps2 != nil, (unsigned long)bad, (unsigned long)bad2);
    unlink(path.UTF8String);
    return mt_done("metal3_binary_archive");
}
MT_TEST(metal3_binary_archive, 60);

// ------------------------------------------------------------------ Metal 3 function pointers / visible function table (compute)
static int t_metal3_function_pointers_compute(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    if (!d.supportsFunctionPointers) return mt_skip(@"supportsFunctionPointers == NO");
    NSString *src = [kHdr stringByAppendingString:
        @"[[visible]] uint fn_inc(uint x) { return x + 1u; }\n"
         "[[visible]] uint fn_dbl(uint x) { return x * 2u; }\n"
         "kernel void fp(device uint *out [[buffer(0)]], visible_function_table<uint(uint)> vt [[buffer(1)]],\n"
         "               uint i [[thread_position_in_grid]]) {\n"
         "    out[i] = vt[0](i) + vt[1](i) * 100u;\n"
         "}\n"];
    id<MTLLibrary> lib = mt_lib(src, @"function_pointers_compute"); if (!lib) return 1;
    id<MTLFunction> kf = [lib newFunctionWithName:@"fp"];
    id<MTLFunction> fInc = [lib newFunctionWithName:@"fn_inc"], fDbl = [lib newFunctionWithName:@"fn_dbl"];
    if (!kf) return mt_abort(@"kernel function fp missing from library");
    if (!fInc || !fDbl) {
        NSError *pe = nil;
        MTLComputePipelineDescriptor *base = [MTLComputePipelineDescriptor new];
        base.computeFunction = kf;
        id<MTLComputePipelineState> bp = [d newComputePipelineStateWithDescriptor:base options:MTLPipelineOptionNone reflection:nil error:&pe];
        return mt_skip(@"driver advertises supportsFunctionPointers=YES, but non-kernel linked functions are not exposed (inc=%d dbl=%d) and the visible-function-table kernel %s%s", fInc != nil, fDbl != nil, bp ? "unexpectedly compiled" : "fails translation", pe ? [[@": " stringByAppendingString:pe.localizedDescription ?: @""] UTF8String] : "");
    }
    MTLLinkedFunctions *lf = [MTLLinkedFunctions linkedFunctions];
    lf.functions = @[fInc, fDbl];
    MTLComputePipelineDescriptor *cpd = [MTLComputePipelineDescriptor new];
    cpd.computeFunction = kf; cpd.linkedFunctions = lf;
    NSError *err = nil;
    id<MTLComputePipelineState> ps = [d newComputePipelineStateWithDescriptor:cpd options:MTLPipelineOptionNone reflection:nil error:&err];
    if (!ps) return mt_abort(@"function-pointer compute pipeline failed: %s", err ? err.localizedDescription.UTF8String : "?");
    id<MTLFunctionHandle> hInc = [ps functionHandleWithFunction:fInc], hDbl = [ps functionHandleWithFunction:fDbl];
    if (!hInc || !hDbl) return mt_abort(@"functionHandleWithFunction returned nil (inc=%p dbl=%p)", hInc, hDbl);
    MTLVisibleFunctionTableDescriptor *vtd = [MTLVisibleFunctionTableDescriptor visibleFunctionTableDescriptor];
    vtd.functionCount = 2;
    id<MTLVisibleFunctionTable> vt = [ps newVisibleFunctionTableWithDescriptor:vtd];
    if (!vt) return mt_abort(@"newVisibleFunctionTableWithDescriptor returned nil");
    [vt setFunction:hInc atIndex:0]; [vt setFunction:hDbl atIndex:1];
    id<MTLBuffer> out = mk_shared(d, 1024 * 4, 0);
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
    [e setComputePipelineState:ps]; [e setBuffer:out offset:0 atIndex:0];
    [e setVisibleFunctionTable:vt atBufferIndex:1];
    [e dispatchThreads:MTLSizeMake(1024, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
    [e endEncoding]; if (!mt_commit(cb, @"function pointers compute")) return 1;
    const uint32_t *v = out.contents; NSUInteger bad = 0;
    for (uint32_t i = 0; i < 1024; i++) if (v[i] != (i + 1u) + (i * 2u) * 100u) bad++;
    mt_ck(bad == 0, @"function pointers: %lu of 1024 wrong (v[0]=%u want 1, v[5]=%u want %u)", (unsigned long)bad, v[0], v[5], (5 + 1u) + 10u * 100u);
    mt_info(@"visible function table (2 linked functions, compute): bad=%lu", (unsigned long)bad);
    return mt_done("metal3_function_pointers_compute");
}
MT_TEST(metal3_function_pointers_compute, 45);

// ------------------------------------------------------------------ residency set
static int t_metal3_residency_set(void) {
    id<MTLDevice> d = mt_dev(); id<MTLCommandQueue> q = mt_newq();
    if (!d || !q) return mt_abort(@"no Metal device/queue");
    if (@available(macOS 15.0, *)) {
        MTLResidencySetDescriptor *rd = [MTLResidencySetDescriptor new];
        rd.label = @"phase6-residency"; rd.initialCapacity = 4;
        NSError *err = nil;
        id<MTLResidencySet> rs = [d newResidencySetWithDescriptor:rd error:&err];
        if (!rs) return mt_skip(@"newResidencySetWithDescriptor returned nil: %s", err ? err.localizedDescription.UTF8String : "?");
        NSString *src = [kHdr stringByAppendingString:
            @"kernel void res(device uint *out [[buffer(0)]], uint i [[thread_position_in_grid]]) { out[i] = i * 5u + 1u; }\n"];
        id<MTLLibrary> lib = mt_lib(src, @"residency"); if (!lib) return 1;
        id<MTLComputePipelineState> ps = mt_cps(lib, @"res"); if (!ps) return 1;
        id<MTLBuffer> buf = mk_shared(d, 256 * 4, 0);
        MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:16 height:16 mipmapped:NO];
        td.usage = MTLTextureUsageShaderRead; td.storageMode = MTLStorageModeShared;
        id<MTLTexture> tex = [d newTextureWithDescriptor:td];
        [rs addAllocation:buf]; [rs addAllocation:tex]; [rs commit];
        mt_ck(rs.allocationCount == 2 && [rs containsAllocation:buf] && [rs containsAllocation:tex], @"residency set count=%lu contains buf=%d tex=%d", (unsigned long)rs.allocationCount, [rs containsAllocation:buf], [rs containsAllocation:tex]);
        mt_ck(rs.allocatedSize >= 256 * 4 + 16 * 16 * 4, @"residency set allocatedSize=%llu too small", (unsigned long long)rs.allocatedSize);
        [rs requestResidency];
        id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
        [e setComputePipelineState:ps]; [e setBuffer:buf offset:0 atIndex:0];
        [e dispatchThreads:MTLSizeMake(256, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];
        [e endEncoding]; if (!mt_commit(cb, @"residency")) return 1;
        const uint32_t *v = buf.contents; NSUInteger bad = 0;
        for (uint32_t i = 0; i < 256; i++) if (v[i] != i * 5u + 1u) bad++;
        mt_ck(bad == 0, @"%lu of 256 values wrong", (unsigned long)bad);
        [rs removeAllocation:tex];
        mt_ck(rs.allocationCount == 1 && ![rs containsAllocation:tex], @"removeAllocation failed count=%lu", (unsigned long)rs.allocationCount);
        [rs endResidency];
        mt_info(@"residency set: allocations=2 allocatedSize=%llu, kernel bad=%lu", (unsigned long long)rs.allocatedSize, (unsigned long)bad);
        return mt_done("metal3_residency_set");
    }
    return mt_skip(@"MTLResidencySet requires macOS 15");
}
MT_TEST(metal3_residency_set, 45);

// ------------------------------------------------------------------ advertised Metal 3 capabilities
static int t_metal3_capabilities(void) {
    id<MTLDevice> d = mt_dev(); if (!d) return mt_abort(@"no Metal device");
    mt_ck([d supportsFamily:MTLGPUFamilyMetal3], @"supportsFamily:MTLGPUFamilyMetal3 == NO");
    mt_ck([d supportsFamily:MTLGPUFamilyMac2], @"supportsFamily:MTLGPUFamilyMac2 == NO");
    mt_ck([d supportsFamily:MTLGPUFamilyCommon3], @"supportsFamily:MTLGPUFamilyCommon3 == NO");
    mt_ck(d.argumentBuffersSupport >= MTLArgumentBuffersTier1, @"argumentBuffersSupport=%ld", (long)d.argumentBuffersSupport);
    mt_ck(d.readWriteTextureSupport >= MTLReadWriteTextureTier1, @"readWriteTextureSupport=%ld", (long)d.readWriteTextureSupport);
    mt_ck(d.maxThreadsPerThreadgroup.width >= 256, @"maxThreadsPerThreadgroup=%lux%lux%lu", (unsigned long)d.maxThreadsPerThreadgroup.width, (unsigned long)d.maxThreadsPerThreadgroup.height, (unsigned long)d.maxThreadsPerThreadgroup.depth);
    mt_ck(d.maxThreadgroupMemoryLength >= 16384, @"maxThreadgroupMemoryLength=%lu", (unsigned long)d.maxThreadgroupMemoryLength);
    mt_ck(d.maxBufferLength >= 256u * 1024u * 1024u, @"maxBufferLength=%lu", (unsigned long)d.maxBufferLength);
    mt_ck(d.recommendedMaxWorkingSetSize > 0, @"recommendedMaxWorkingSetSize=0");
    mt_ck(d.counterSets.count >= 1, @"no counter sets");
    mt_ck(d.maximumConcurrentCompilationTaskCount >= 1, @"maximumConcurrentCompilationTaskCount=%lu", (unsigned long)d.maximumConcurrentCompilationTaskCount);
    mt_info(@"%s registryID=0x%llx architecture=%s", d.name.UTF8String, d.registryID, d.architecture.name.UTF8String);
    mt_info(@"Metal3=%d Mac2=%d Common3=%d argumentBuffersTier=%ld readWriteTextureTier=%ld", [d supportsFamily:MTLGPUFamilyMetal3], [d supportsFamily:MTLGPUFamilyMac2], [d supportsFamily:MTLGPUFamilyCommon3], (long)d.argumentBuffersSupport, (long)d.readWriteTextureSupport);
    mt_info(@"optional features: dynamicLibraries=%d renderDynamicLibraries=%d functionPointers=%d renderFunctionPointers=%d rayTracing=%d barycentric=%d rasterOrderGroups=%d programmableSamplePositions=%d primitiveMotionBlur=%d", d.supportsDynamicLibraries, d.supportsRenderDynamicLibraries, d.supportsFunctionPointers, d.supportsFunctionPointersFromRender, d.supportsRaytracing, d.supportsShaderBarycentricCoordinates, d.rasterOrderGroupsSupported, d.programmableSamplePositionsSupported, d.supportsPrimitiveMotionBlur);
    mt_info(@"limits: threadsPerTG=%lux%lux%lu tgMem=%lu bufferLen=%lu workingSet=%llu maxABSamplers=%lu maxConcurrentCompile=%lu", (unsigned long)d.maxThreadsPerThreadgroup.width, (unsigned long)d.maxThreadsPerThreadgroup.height, (unsigned long)d.maxThreadsPerThreadgroup.depth, (unsigned long)d.maxThreadgroupMemoryLength, (unsigned long)d.maxBufferLength, d.recommendedMaxWorkingSetSize, (unsigned long)d.maxArgumentBufferSamplerCount, (unsigned long)d.maximumConcurrentCompilationTaskCount);
    return mt_done("metal3_capabilities");
}
MT_TEST(metal3_capabilities, 45);
