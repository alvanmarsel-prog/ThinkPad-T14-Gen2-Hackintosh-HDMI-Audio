#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <IOKit/IOKitLib.h>
#include <time.h>

@interface ProbeDevice : NSObject
- (instancetype)initWithAcceleratorPort:(mach_port_t)port;
@end
static id<MTLDevice> probe_device(void)
{
    const char *pp = getenv("NVMTL_TEST_PLUGIN");
    if (!pp || !*pp) return MTLCreateSystemDefaultDevice();
    void *h = dlopen(pp, RTLD_NOW | RTLD_LOCAL);
    if (!h) { fprintf(stderr, "dlopen %s: %s\n", pp, dlerror()); return nil; }
    Class cls = NSClassFromString(@"XeMTLDevice");
    io_service_t port = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("NMXAccel"));
    if (!cls || !port) { fprintf(stderr, "no XeMTLDevice class or NMXAccel port\n"); return nil; }
    id<MTLDevice> d = (id<MTLDevice>)[(ProbeDevice *)[cls alloc] initWithAcceleratorPort:port];
    IOObjectRelease(port);
    return d;
}

// sched_probe.m - Fase 4 (componentes 4 y 5):
// Frecuencia/energia observada y planificacion de colas Metal sobre el plugin instalado.
// No crea ventanas ni captura imagenes; solo buffers y computo propios.
// Secciones: ventana de reposo, primer toque tras reposo, rafagas repetidas, continuo y 1 vs 4 colas.
// 2 ciclos de calentamiento + 5 medidos por caso. No escribe sysctls ni modifica el sistema.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#include <sys/sysctl.h>
#include <pthread.h>
#include <stdint.h>
#include <string.h>
#include <unistd.h>

#define THREADS 65536u
#define TGSIZE 256u
#define SLOTS 64
#define CYCLES 7
#define WARM 2
#define MEASURED 5
#define FRAMES 8
#define BURSTS 4
#define CONT_FRAMES 64
#define QCOMMANDS 64

typedef struct { int ok, act, cur, min, max, boost, rp0, rp1, rpn, slpc, waiters; } Freq;
typedef struct { int ok; unsigned long long now, render, copy, video, enhance, compute, mem; } Busy;
typedef struct { int ok, on, now_mhz, us, hold_ms, max_ms, mhz; long long boosts, late, steady; } Boost;
typedef struct {
    int slice, queue, status;
    double commit_start, commit_end, gpu_start, gpu_end, handler, wait_done, recorded;
} Rec;

static id<MTLComputePipelineState> g_pso;
static id<MTLBuffer> g_out;
static uint32_t g_loops;
static id<MTLCommandQueue> g_qarr[4];

static double now_s(void) { return CACurrentMediaTime(); }
static double ms_between(double a, double b) { return (b - a) * 1e3; }

static Freq read_freq(void) {
    Freq f; memset(&f, 0, sizeof f);
    char b[256] = {0}; size_t l = sizeof b - 1;
    if (sysctlbyname("debug.xegfx_freq", b, &l, NULL, 0)) return f;
    if (sscanf(b, "act %d cur %d min %d max %d boost %d RP0 %d RP1 %d RPn %d slpc %d waiters %d",
               &f.act, &f.cur, &f.min, &f.max, &f.boost, &f.rp0, &f.rp1, &f.rpn, &f.slpc, &f.waiters) == 10) f.ok = 1;
    return f;
}
static NSDictionary *freq_dict(Freq f) {
    if (!f.ok) return @{@"ok": @NO};
    return @{@"ok": @YES, @"act": @(f.act), @"cur": @(f.cur), @"min": @(f.min), @"max": @(f.max),
             @"boost_mhz": @(f.boost), @"rp0": @(f.rp0), @"rp1": @(f.rp1), @"rpn": @(f.rpn),
             @"slpc": @(f.slpc), @"waiters": @(f.waiters)};
}
static Busy read_busy(void) {
    Busy x; memset(&x, 0, sizeof x);
    char b[512] = {0}; size_t l = sizeof b - 1;
    if (sysctlbyname("debug.xegfx_busy", b, &l, NULL, 0)) return x;
    if (sscanf(b, "now %llu render %llu copy %llu video %llu enhance %llu compute %llu mem %llu",
               &x.now, &x.render, &x.copy, &x.video, &x.enhance, &x.compute, &x.mem) == 7) x.ok = 1;
    return x;
}
static NSDictionary *busy_dict(Busy x) {
    if (!x.ok) return @{@"ok": @NO};
    return @{@"ok": @YES, @"now_ns": @(x.now), @"render_ns": @(x.render), @"copy_ns": @(x.copy),
             @"video_ns": @(x.video), @"enhance_ns": @(x.enhance), @"compute_ns": @(x.compute), @"mem_bytes": @(x.mem)};
}
static int read_int_sysctl(const char *name, long long *out) {
    long long v = 0; size_t l = sizeof v;
    if (sysctlbyname(name, &v, &l, NULL, 0)) return -1;
    *out = v; return 0;
}
static Boost read_boost(void) {
    Boost b; memset(&b, 0, sizeof b);
    long long v;
    int ok = 1;
    ok &= !read_int_sysctl("debug.xeaccel_boost", &v); b.on = (int)v;
    ok &= !read_int_sysctl("debug.xeaccel_boost_now", &v); b.now_mhz = (int)v;
    ok &= !read_int_sysctl("debug.xeaccel_boost_us", &v); b.us = (int)v;
    ok &= !read_int_sysctl("debug.xeaccel_boost_hold_ms", &v); b.hold_ms = (int)v;
    ok &= !read_int_sysctl("debug.xeaccel_boost_max_ms", &v); b.max_ms = (int)v;
    ok &= !read_int_sysctl("debug.xeaccel_boost_mhz", &v); b.mhz = (int)v;
    ok &= !read_int_sysctl("debug.xeaccel_boosts", &b.boosts);
    ok &= !read_int_sysctl("debug.xeaccel_boost_late", &b.late);
    ok &= !read_int_sysctl("debug.xeaccel_boost_steady", &b.steady);
    b.ok = ok; return b;
}
static NSDictionary *boost_dict(Boost b) {
    if (!b.ok) return @{@"ok": @NO};
    return @{@"ok": @YES, @"on": @(b.on), @"now_mhz": @(b.now_mhz), @"us": @(b.us), @"hold_ms": @(b.hold_ms),
             @"max_ms": @(b.max_ms), @"mhz": @(b.mhz), @"boosts": @(b.boosts), @"late": @(b.late), @"steady": @(b.steady)};
}
static NSDictionary *rec_dict(const Rec *r, const Freq *f) {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    d[@"slice"] = @(r->slice); d[@"queue"] = @(r->queue); d[@"status"] = @(r->status);
    d[@"commit_start"] = @(r->commit_start); d[@"commit_end"] = @(r->commit_end);
    d[@"gpu_start"] = @(r->gpu_start); d[@"gpu_end"] = @(r->gpu_end);
    d[@"recorded"] = @(r->recorded); d[@"handler"] = @(r->handler); d[@"wait_done"] = @(r->wait_done);
    d[@"submit_ms"] = @(ms_between(r->commit_start, r->commit_end));
    d[@"total_ms"] = @(ms_between(r->commit_start, r->handler ? r->handler : r->wait_done));
    if (r->gpu_start > 0 && r->gpu_end >= r->gpu_start) {
        d[@"queue_wait_ms"] = @(ms_between(r->commit_end, r->gpu_start));
        d[@"exec_ms"] = @(ms_between(r->gpu_start, r->gpu_end));
        d[@"completion_delay_ms"] = @(r->handler > 0 ? ms_between(r->gpu_end, r->handler) : NAN);
    }
    if (f) d[@"freq_after"] = freq_dict(*f);
    return d;
}

static NSString *const kSrc =
    @"#include <metal_stdlib>\n"
    "using namespace metal;\n"
    "kernel void work(device uint *out [[buffer(0)]], constant uint &loops [[buffer(1)]], constant uint &slot [[buffer(2)]], uint gid [[thread_position_in_grid]]) {\n"
    "    float x = float(gid & 1023u) * 0.001f + float(slot) * 0.01f;\n"
    "    float y = x * 1.0001f + 0.5f;\n"
    "    for (uint i = 0; i < loops; i++) { x = fma(x, 1.0000001f, 0.0000001f); y = fma(y, 0.9999999f, x * 0.0000001f); }\n"
    "    uint z = (gid * 2654435761u) ^ (slot * 0x9e3779b9u);\n"
    "    if (x + y == -12345.0f) z = 0xDEADBEEFu;\n"
    "    out[slot * 65536u + gid] = z;\n"
    "}\n";

static id<MTLCommandBuffer> make_cb(id<MTLCommandQueue> q, int slot, Rec *r) {
    id<MTLCommandBuffer> cb = [q commandBuffer];
    if (!cb) return nil;
    id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
    if (!e) return nil;
    [e setComputePipelineState:g_pso];
    [e setBuffer:g_out offset:0 atIndex:0];
    uint32_t loops = g_loops, sl = (uint32_t)slot;
    [e setBytes:&loops length:sizeof loops atIndex:1];
    [e setBytes:&sl length:sizeof sl atIndex:2];
    [e dispatchThreadgroups:MTLSizeMake(THREADS / TGSIZE, 1, 1) threadsPerThreadgroup:MTLSizeMake(TGSIZE, 1, 1)];
    [e endEncoding];
    if (r) {
        r->slice = slot;
        [cb addCompletedHandler:^(id<MTLCommandBuffer> x) {
            r->handler = now_s(); r->recorded = x.kernelEndTime + (now_s() - clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9);
            r->gpu_start = x.GPUStartTime;
            r->gpu_end = x.GPUEndTime;
            r->status = (int)x.status;
        }];
    }
    return cb;
}
static int run_sync(id<MTLCommandQueue> q, int slot, Rec *r, Freq *f) {
    memset(r, 0, sizeof *r); r->slice = slot; r->queue = 0;
    @autoreleasepool {
        id<MTLCommandBuffer> cb = make_cb(q, slot, r);
        if (!cb) { r->status = -1; return -1; }
        r->commit_start = now_s();
        [cb commit];
        r->commit_end = now_s();
        [cb waitUntilCompleted];
        r->wait_done = now_s();
        if (r->gpu_end == 0) { r->gpu_start = cb.GPUStartTime; r->gpu_end = cb.GPUEndTime; }
        r->status = (int)cb.status;
        if (f) *f = read_freq();
    }
    return r->status == 4 ? 0 : -1;
}
static void fill_sentinel(void) { memset(g_out.contents, 0xEF, SLOTS * THREADS * sizeof(uint32_t)); }
static int verify_slots(int first, int count, int *mismatches) {
    const uint32_t *p = (const uint32_t *)g_out.contents;
    int bad = 0;
    for (int s = first; s < first + count; s++)
        for (uint32_t g = 0; g < THREADS; g++) {
            uint32_t want = (g * 2654435761u) ^ ((uint32_t)s * 0x9e3779b9u);
            if (p[(size_t)s * THREADS + g] != want) bad++;
        }
    if (mismatches) *mismatches = bad;
    return bad == 0;
}

// ---- colas ----
static Rec g_qrec[3][CYCLES][QCOMMANDS];
typedef struct { pthread_mutex_t m; pthread_cond_t c; int arrived, n; } StartBar;
static void sbar_init(StartBar *b, int n) { pthread_mutex_init(&b->m, NULL); pthread_cond_init(&b->c, NULL); b->arrived = 0; b->n = n; }
static void sbar_wait(StartBar *b) {
    pthread_mutex_lock(&b->m);
    if (++b->arrived >= b->n) pthread_cond_broadcast(&b->c);
    else while (b->arrived < b->n) pthread_cond_wait(&b->c, &b->m);
    pthread_mutex_unlock(&b->m);
}
static void sbar_destroy(StartBar *b) { pthread_cond_destroy(&b->c); pthread_mutex_destroy(&b->m); }
typedef struct { int cfg, trial, qi, k0, count; StartBar *bar; } TArg;
static TArg g_targ[4];

static void *queue_thread(void *p) {
    TArg *a = (TArg *)p;
    @autoreleasepool {
        NSMutableArray *cbs = [NSMutableArray arrayWithCapacity:(NSUInteger)a->count];
        sbar_wait(a->bar);
        for (int i = 0; i < a->count; i++) {
            int k = a->k0 + i;
            Rec *r = &g_qrec[a->cfg][a->trial][k];
            memset(r, 0, sizeof *r); r->queue = a->qi;
            id<MTLCommandBuffer> cb = make_cb(g_qarr[a->qi], k, r);
            if (!cb) { r->status = -1; continue; }
            [cbs addObject:cb];
            r->commit_start = now_s();
            [cb commit];
            r->commit_end = now_s();
        }
        for (NSUInteger i = 0; i < cbs.count; i++) {
            Rec *r = &g_qrec[a->cfg][a->trial][a->k0 + (int)i];
            id<MTLCommandBuffer> cb = cbs[i];
            [cb waitUntilCompleted];
            r->wait_done = now_s();
            if (r->gpu_end == 0) { r->gpu_start = cb.GPUStartTime; r->gpu_end = cb.GPUEndTime; }
            r->status = (int)cb.status;
        }
    }
    return NULL;
}
static void run_queue_config(int cfg, int trial, int nqueues, int nthreads, Freq *fb, Boost *bb, int *verified, int *mismatches) {
    for (int k = 0; k < QCOMMANDS; k++) {
        Rec *r = &g_qrec[cfg][trial][k];
        memset(r, 0, sizeof *r); r->queue = nqueues == 1 ? 0 : k % nqueues;
    }
    fill_sentinel();
    *fb = read_freq(); *bb = read_boost();
    if (nthreads > 1) {
        StartBar bar; sbar_init(&bar, nqueues);
        pthread_t th[4];
        for (int q = 0; q < nqueues; q++) { g_targ[q] = (TArg){cfg, trial, q, q * (QCOMMANDS / nqueues), QCOMMANDS / nqueues, &bar}; pthread_create(&th[q], NULL, queue_thread, &g_targ[q]); }
        for (int q = 0; q < nqueues; q++) pthread_join(th[q], NULL);
        sbar_destroy(&bar);
    } else {
        NSMutableArray *cbs = [NSMutableArray arrayWithCapacity:QCOMMANDS];
        for (int k = 0; k < QCOMMANDS; k++) {
            Rec *r = &g_qrec[cfg][trial][k];
            int qi = nqueues == 1 ? 0 : k % nqueues;
            r->queue = qi;
            id<MTLCommandBuffer> cb = make_cb(g_qarr[qi], k, r);
            if (!cb) { r->status = -1; continue; }
            [cbs addObject:cb];
            r->commit_start = now_s();
            [cb commit];
            r->commit_end = now_s();
        }
        for (NSUInteger i = 0; i < cbs.count; i++) {
            Rec *r = &g_qrec[cfg][trial][(int)i];
            id<MTLCommandBuffer> cb = cbs[i];
            [cb waitUntilCompleted];
            r->wait_done = now_s();
            if (r->gpu_end == 0) { r->gpu_start = cb.GPUStartTime; r->gpu_end = cb.GPUEndTime; }
            r->status = (int)cb.status;
        }
    }
    *verified = verify_slots(0, SLOTS, mismatches);
}

int main(int argc, char **argv) { @autoreleasepool {
    const char *outpath = argc > 1 ? argv[1] : NULL;
    double idle_s = argc > 2 ? atof(argv[2]) : 3.0;
    if (idle_s < 1.0) idle_s = 1.0;
    NSMutableDictionary *root = [NSMutableDictionary dictionary];
    root[@"sonda"] = @"sched_probe";
    root[@"version"] = @1;
    root[@"fecha"] = [[NSISO8601DateFormatter new] stringFromDate:[NSDate date]];
    root[@"argumentos"] = @{@"reposo_s": @(idle_s)};
    root[@"prueba"] = @{@"hilos_dispatch": @(THREADS), @"hilo_tam": @(TGSIZE), @"slots": @(SLOTS),
                        @"calentamiento": @(WARM), @"medidos": @(MEASURED)};

    id<MTLDevice> dev = nil;

    if (!dev) dev = probe_device();
    if (!dev) { fprintf(stderr, "device=nil\n"); return 1; }
    root[@"dispositivo"] = @{@"nombre": dev.name ?: @"", @"maxWorkingSet": @(dev.recommendedMaxWorkingSetSize), @"unified": @(dev.hasUnifiedMemory)};

    NSError *err = nil;
    id<MTLLibrary> lib = [dev newLibraryWithSource:kSrc options:nil error:&err];
    if (!lib) { fprintf(stderr, "lib: %s\n", err.localizedDescription.UTF8String); return 2; }
    g_pso = [dev newComputePipelineStateWithFunction:[lib newFunctionWithName:@"work"] error:&err];
    if (!g_pso) { fprintf(stderr, "pso: %s\n", err.localizedDescription.UTF8String); return 3; }
    g_out = [dev newBufferWithLength:(NSUInteger)SLOTS * THREADS * sizeof(uint32_t) options:MTLResourceStorageModeShared];
    if (!g_out) { fprintf(stderr, "buffer=nil\n"); return 4; }
    for (int i = 0; i < 4; i++) { g_qarr[i] = [dev newCommandQueue]; if (!g_qarr[i]) { fprintf(stderr, "queue %d nil\n", i); return 5; } }
    g_loops = 1024;
    root[@"boost_inicial"] = boost_dict(read_boost());
    root[@"freq_inicial"] = freq_dict(read_freq());

    g_loops = getenv("LONG_TEST") ? 3008 : 2048; root[@"loops"]=@(g_loops);
    // ---- 1 vs 4 colas ----
    {
        const char *names[3] = {"1q", "4q_hilo", "4q_hilos"};
        const int nqueues[3] = {1, 4, 4};
        const int nthreads[3] = {1, 1, 4};
        NSMutableArray *cycles = [NSMutableArray array];
        for (int c = 0; c < CYCLES; c++) {
            int order[3] = {0, 1, 2}; if (c & 1) { order[0] = 2; order[1] = 1; order[2] = 0; }
            for (int oi = 0; oi < 3; oi++) {
                int cfg = order[oi];
                Freq fb, fa; Boost bb, ba; int vok = 0, bad = 0;
                run_queue_config(cfg, c, nqueues[cfg], nthreads[cfg], &fb, &bb, &vok, &bad);
                fa = read_freq(); ba = read_boost();
                NSMutableArray *cmds = [NSMutableArray array];
                double first = 0, last = 0, sumexec = 0; int ok = 0;
                for (int k = 0; k < QCOMMANDS; k++) {
                    Rec *r = &g_qrec[cfg][c][k];
                    [cmds addObject:rec_dict(r, NULL)];
                    if (r->status == 4) ok++;
                    if (r->commit_start > 0 && (first == 0 || r->commit_start < first)) first = r->commit_start;
                    double end = r->handler ? r->handler : r->wait_done;
                    if (end > last) last = end;
                    if (r->gpu_end > r->gpu_start) sumexec += ms_between(r->gpu_start, r->gpu_end);
                }
                [cycles addObject:@{@"fase": c < WARM ? @"calentamiento" : @"medido", @"ciclo": @(c),
                                    @"config": [NSString stringWithUTF8String:names[cfg]], @"cfg": @(cfg),
                                    @"freq_antes": freq_dict(fb), @"freq_despues": freq_dict(fa),
                                    @"boost_antes": boost_dict(bb), @"boost_despues": boost_dict(ba),
                                    @"ok": @(ok), @"verificado": @(vok), @"mismatches": @(bad),
                                    @"makespan_ms": @(first > 0 ? ms_between(first, last) : 0),
                                    @"suma_exec_ms": @(sumexec), @"comandos": cmds}];
            }
        }
        root[@"colas"] = @{@"comandos_por_corrida": @(QCOMMANDS), @"configs": @[@"1q", @"4q_hilo", @"4q_hilos"],
                           @"descripcion": @{@"1q": @"1 cola, 64 commits en el hilo principal",
                                             @"4q_hilo": @"4 colas, 64 commits en el hilo principal (16 por cola, round-robin)",
                                             @"4q_hilos": @"4 colas, 4 hilos, 16 commits concurrentes por cola"},
                           @"ciclos": cycles};
        printf("colas done\n"); fflush(stdout);
    }

    root[@"boost_final"] = boost_dict(read_boost());
    root[@"freq_final"] = freq_dict(read_freq());
    root[@"busy_final"] = busy_dict(read_busy());
    NSError *je = nil;
    NSData *jd = [NSJSONSerialization dataWithJSONObject:root options:0 error:&je];
    if (!jd) { fprintf(stderr, "json: %s\n", je.localizedDescription.UTF8String); return 6; }
    if (outpath) { if (![jd writeToFile:[NSString stringWithUTF8String:outpath] options:NSDataWritingAtomic error:&je]) { fprintf(stderr, "write: %s\n", je.localizedDescription.UTF8String); return 7; } }
    else { fwrite(jd.bytes, 1, jd.length, stdout); fputc('\n', stdout); }
    usleep(50000);
 void *ph=dlopen(getenv("NVMTL_TEST_PLUGIN"),RTLD_LAZY|RTLD_NOLOAD);
 if(!ph)return 51;
 void (*dump)(void)=dlsym(ph,"s20dump");
 int (*queryMode)(void)=dlsym(ph,"nvmtl_vk_use_list_mode");
 if(!queryMode)return 52;
 int m=queryMode();
 void *anv=dlopen("/Library/GPUBundles/nvmtl-xe/libvulkan_intel.dylib",RTLD_NOLOAD|RTLD_LAZY);
 if(!anv)return 53;
 void (*check)(int,uint64_t*)=dlsym(anv,"xegfx_anv_list_check");
 if(!check)return 54;
 uint64_t values[4]={0};check(m==2,values);
 fprintf(stderr,"MODE %d %llu %llu %llu %llu\n",m,values[0],values[1],values[2],values[3]);
 if(dump)dump();
 return 0;
} }
