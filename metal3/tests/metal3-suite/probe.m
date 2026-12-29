// phase6/probe.m — read-only Metal device capability probe for the XeGfx Metal 3 validation.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>

static void p(NSString *fmt, ...) NS_FORMAT_FUNCTION(1,2);
static void p(NSString *fmt, ...) {
    va_list ap; va_start(ap, fmt);
    NSString *s = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    printf("%s\n", s.UTF8String);
}

int main(void) {
    @autoreleasepool {
        NSArray<id<MTLDevice>> *all = MTLCopyAllDevices();
        id<MTLDevice> def = MTLCreateSystemDefaultDevice();
        p(@"MTLCopyAllDevices count: %lu", (unsigned long)all.count);
        p(@"MTLCreateSystemDefaultDevice: %s", def ? def.name.UTF8String : "(nil)");
        for (id<MTLDevice> d in all) {
            p(@"device: %s", d.name.UTF8String);
            p(@"  registryID=0x%llx lowPower=%d headless=%d removable=%d unifiedMemory=%d", d.registryID, d.lowPower, d.headless, d.removable, d.hasUnifiedMemory);
            p(@"  location=%ld number=%lu maxTransferRate=%llu", (long)d.location, (unsigned long)d.locationNumber, d.maxTransferRate);
            p(@"  recommendedMaxWorkingSetSize=%llu currentAllocatedSize=%lu", d.recommendedMaxWorkingSetSize, (unsigned long)d.currentAllocatedSize);
            p(@"  maxBufferLength=%lu maxThreadgroupMemoryLength=%lu maxArgumentBufferSamplerCount=%lu", (unsigned long)d.maxBufferLength, (unsigned long)d.maxThreadgroupMemoryLength, (unsigned long)d.maxArgumentBufferSamplerCount);
            p(@"  maxThreadsPerThreadgroup=%lux%lux%lu", (unsigned long)d.maxThreadsPerThreadgroup.width, (unsigned long)d.maxThreadsPerThreadgroup.height, (unsigned long)d.maxThreadsPerThreadgroup.depth);
            p(@"  argumentBuffersSupport=%ld readWriteTextureSupport=%ld rasterOrderGroups=%d", (long)d.argumentBuffersSupport, (long)d.readWriteTextureSupport, d.rasterOrderGroupsSupported);
            p(@"  depth24Stencil8=%d programmableSamplePositions=%d", d.depth24Stencil8PixelFormatSupported, d.programmableSamplePositionsSupported);
            p(@"  supports32BitFloatFiltering=%d supports32BitMSAA=%d supportsQueryTextureLOD=%d", d.supports32BitFloatFiltering, d.supports32BitMSAA, d.supportsQueryTextureLOD);
            p(@"  supportsPullModelInterpolation=%d supportsShaderBarycentricCoordinates=%d", d.supportsPullModelInterpolation, d.supportsShaderBarycentricCoordinates);
            p(@"  supportsDynamicLibraries=%d supportsRenderDynamicLibraries=%d", d.supportsDynamicLibraries, d.supportsRenderDynamicLibraries);
            p(@"  supportsRaytracing=%d supportsRaytracingFromRender=%d", d.supportsRaytracing, d.supportsRaytracingFromRender);
            p(@"  supportsFunctionPointers=%d supportsFunctionPointersFromRender=%d supportsPrimitiveMotionBlur=%d", d.supportsFunctionPointers, d.supportsFunctionPointersFromRender, d.supportsPrimitiveMotionBlur);
            p(@"  maximumConcurrentCompilationTaskCount=%lu", (unsigned long)d.maximumConcurrentCompilationTaskCount);
            p(@"  sparseTileSizeInBytes=%lu peerGroupID=%llu peerIndex=%u peerCount=%u", (unsigned long)d.sparseTileSizeInBytes, d.peerGroupID, d.peerIndex, d.peerCount);
            if (@available(macOS 14.0, *)) p(@"  architecture=%s", d.architecture.name.UTF8String);

            struct { MTLGPUFamily f; const char *n; } fams[] = {
                {MTLGPUFamilyApple1,"Apple1"},{MTLGPUFamilyApple2,"Apple2"},{MTLGPUFamilyApple3,"Apple3"},
                {MTLGPUFamilyApple4,"Apple4"},{MTLGPUFamilyApple5,"Apple5"},{MTLGPUFamilyApple6,"Apple6"},
                {MTLGPUFamilyApple7,"Apple7"},{MTLGPUFamilyApple8,"Apple8"},{MTLGPUFamilyApple9,"Apple9"},
                {MTLGPUFamilyMac2,"Mac2"},{MTLGPUFamilyCommon1,"Common1"},{MTLGPUFamilyCommon2,"Common2"},
                {MTLGPUFamilyCommon3,"Common3"},{MTLGPUFamilyMacCatalyst1,"MacCatalyst1"},
                {MTLGPUFamilyMacCatalyst2,"MacCatalyst2"},{MTLGPUFamilyMetal3,"Metal3"},
            };
            p(@"  families:");
            for (unsigned i = 0; i < sizeof(fams)/sizeof(fams[0]); i++)
                p(@"    %-14s %d", fams[i].n, [d supportsFamily:fams[i].f]);
            p(@"  featureSets:");
            for (NSUInteger fs = 10000; fs <= 10011; fs++)
                p(@"    %lu %d", (unsigned long)fs, [d supportsFeatureSet:(MTLFeatureSet)fs]);
            p(@"  counterSets: %s", d.counterSets ? d.counterSets.description.UTF8String : "(nil)");
            p(@"  defaultDevice == all[0]: %d", def == d);
        }
    }
    return 0;
}
