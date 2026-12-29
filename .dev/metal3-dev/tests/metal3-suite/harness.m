// harness.m — parent/child process-isolated runner for the phase-6 Metal 3 synthetic suite.
// Every test runs in its own fresh process (fork + exec of this same binary) with a wall-clock timeout,
// so a GPU hang, driver crash or process abort in one case cannot lose the rest of the run.
#import "mt.h"
#import <mach-o/dyld.h>
#import <sys/wait.h>
#import <signal.h>
#import <unistd.h>
#import <fcntl.h>
#import <errno.h>
#import <time.h>

int mt_failures = 0;
id<MTLDevice> g_dev = nil;
id<MTLCommandQueue> g_q = nil;

// ---------------------------------------------------------------- registry
static mt_case *g_cases = NULL;
static size_t g_ncases = 0, g_cap = 0;

void mt_register(const char *name, mt_fn fn, int timeout) {
    if (g_ncases == g_cap) {
        g_cap = g_cap ? g_cap * 2 : 64;
        g_cases = realloc(g_cases, g_cap * sizeof(*g_cases));
    }
    g_cases[g_ncases++] = (mt_case){ name, fn, timeout > 0 ? timeout : 45 };
}

// ---------------------------------------------------------------- output / checks
void mt_info(NSString *fmt, ...) {
    va_list ap; va_start(ap, fmt);
    NSString *s = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    printf("%s\n", s.UTF8String);
    fflush(stdout);
}

void mt_ck(BOOL ok, NSString *fmt, ...) {
    va_list ap; va_start(ap, fmt);
    NSString *s = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    if (!ok) {
        mt_failures++;
        printf("    FAIL: %s\n", s.UTF8String);
        fflush(stdout);
    }
}

int mt_abort(NSString *fmt, ...) {
    va_list ap; va_start(ap, fmt);
    NSString *s = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    mt_failures++;
    printf("    ABORT: %s\n", s.UTF8String);
    fflush(stdout);
    return 1;
}

int mt_skip(NSString *fmt, ...) {
    va_list ap; va_start(ap, fmt);
    NSString *s = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    printf("    SKIP: %s\n", s.UTF8String);
    fflush(stdout);
    return 77;
}

int mt_done(const char *name) {
    if (mt_failures == 0) {
        printf("    PASS %s\n", name);
        fflush(stdout);
        return 0;
    }
    printf("    FAIL %s (%d failure%s)\n", name, mt_failures, mt_failures == 1 ? "" : "s");
    fflush(stdout);
    return 1;
}

// ---------------------------------------------------------------- Metal helpers
id<MTLDevice> mt_dev(void) {
    if (!g_dev) {
        g_dev = MTLCreateSystemDefaultDevice();
        if (g_dev && !getenv("MTT_ALLOW_ANY_GPU")) {
            NSString *name = g_dev.name ?: @"";
            if ([name rangeOfString:@"Intel" options:NSCaseInsensitiveSearch].location == NSNotFound &&
                [name rangeOfString:@"Xe" options:NSCaseInsensitiveSearch].location == NSNotFound) {
                fprintf(stderr, "ABORT: unexpected Metal device '%s' (expected Intel Xe; set MTT_ALLOW_ANY_GPU=1 to override)\n",
                        name.UTF8String);
                g_dev = nil;
            }
        }
    }
    return g_dev;
}

id<MTLCommandQueue> mt_newq(void) {
    id<MTLDevice> d = mt_dev();
    return d ? [d newCommandQueue] : nil;
}

id<MTLLibrary> mt_lib_opts(NSString *src, MTLCompileOptions *opts, NSString *what) {
    id<MTLDevice> d = mt_dev();
    if (!d) { mt_failures++; printf("    ABORT: no Metal device\n"); return nil; }
    NSError *err = nil;
    id<MTLLibrary> l = [d newLibraryWithSource:src options:opts error:&err];
    if (!l) {
        mt_failures++;
        printf("    ABORT: library compile failed (%s): %s\n", what.UTF8String,
               err ? err.localizedDescription.UTF8String : "(no error)");
        fflush(stdout);
    }
    return l;
}

id<MTLLibrary> mt_lib(NSString *src, NSString *what) {
    return mt_lib_opts(src, nil, what);
}

id<MTLComputePipelineState> mt_cps(id<MTLLibrary> lib, NSString *fn) {
    id<MTLDevice> d = mt_dev();
    id<MTLFunction> f = [lib newFunctionWithName:fn];
    if (!f) {
        mt_failures++;
        printf("    ABORT: function %s not found\n", fn.UTF8String);
        return nil;
    }
    NSError *err = nil;
    id<MTLComputePipelineState> ps = [d newComputePipelineStateWithFunction:f error:&err];
    if (!ps) {
        mt_failures++;
        printf("    ABORT: compute pipeline %s failed: %s\n", fn.UTF8String,
               err ? err.localizedDescription.UTF8String : "(no error)");
        fflush(stdout);
    }
    return ps;
}

BOOL mt_commit(id<MTLCommandBuffer> cb, NSString *what) {
    if (!cb) { mt_failures++; printf("    FAIL: nil command buffer (%s)\n", what.UTF8String); return NO; }
    [cb commit];
    [cb waitUntilCompleted];
    BOOL ok = cb.status == MTLCommandBufferStatusCompleted && cb.error == nil;
    if (!ok) {
        mt_failures++;
        printf("    FAIL: command buffer %s status=%ld error=%s\n", what.UTF8String, (long)cb.status,
               cb.error ? cb.error.localizedDescription.UTF8String : "(nil)");
        fflush(stdout);
    }
    return ok;
}

NSData *mt_tex_read(id<MTLDevice> d, id<MTLCommandQueue> q, id<MTLTexture> tex,
                    NSUInteger x, NSUInteger y, NSUInteger w, NSUInteger h,
                    NSUInteger bpp, NSUInteger *bprOut) {
    NSUInteger bpr = ((w * bpp + 255) / 256) * 256;
    if (bprOut) *bprOut = bpr;
    NSUInteger bytes = bpr * h;
    id<MTLBuffer> dst = [d newBufferWithLength:bytes options:MTLResourceStorageModeShared];
    if (!dst) { mt_failures++; printf("    FAIL: mt_tex_read buffer alloc failed (%lu bytes)\n", (unsigned long)bytes); return nil; }
    memset(dst.contents, 0xCC, bytes);
    id<MTLCommandBuffer> cb = [q commandBuffer];
    id<MTLBlitCommandEncoder> be = [cb blitCommandEncoder];
    [be copyFromTexture:tex sourceSlice:0 sourceLevel:0
           sourceOrigin:MTLOriginMake(x, y, 0) sourceSize:MTLSizeMake(w, h, 1)
               toBuffer:dst destinationOffset:0 destinationBytesPerRow:bpr destinationBytesPerImage:bytes];
    [be endEncoding];
    if (!mt_commit(cb, @"mt_tex_read")) return nil;
    return [NSData dataWithBytes:dst.contents length:bytes];
}

NSString *mt_hex(const uint8_t *p, NSUInteger n) {
    NSMutableString *s = [NSMutableString string];
    for (NSUInteger i = 0; i < n; i++) [s appendFormat:@"%02x", p[i]];
    return s;
}

float mt_half_to_float(uint16_t h) {
    uint32_t sign = (h >> 15) & 1u, exp = (h >> 10) & 0x1fu, man = h & 0x3ffu;
    uint32_t f;
    if (exp == 0) {
        if (man == 0) f = sign << 31;
        else { int e = 1; while (!(man & 0x400)) { man <<= 1; e--; } man &= 0x3ff;
               f = (sign << 31) | ((uint32_t)(127 - 15 + e) << 23) | (man << 13); }
    } else if (exp == 31) {
        f = (sign << 31) | 0x7f800000u | (man << 13);
    } else {
        f = (sign << 31) | ((exp + 127 - 15) << 23) | (man << 13);
    }
    float out; memcpy(&out, &f, 4); return out;
}

// ---------------------------------------------------------------- runner
static double now_sec(void) {
    struct timespec ts; clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec + ts.tv_nsec * 1e-9;
}

static mt_case *find_case(const char *name) {
    for (size_t i = 0; i < g_ncases; i++)
        if (strcmp(g_cases[i].name, name) == 0) return &g_cases[i];
    return NULL;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        const char *child = getenv("MTT_CHILD");
        if (child) {
            mt_case *c = find_case(child);
            if (!c) { fprintf(stderr, "unknown test %s\n", child); return 2; }
            setvbuf(stdout, NULL, _IOLBF, 0);
            int rc = 0;
            @autoreleasepool { rc = c->fn(); }
            fflush(stdout);
            if (rc == 77) return 77;
            return rc == 0 ? 0 : 1;
        }

        // Parent: list / filter.
        BOOL list_only = NO;
        NSMutableArray<NSString *> *filters = [NSMutableArray array];
        for (int i = 1; i < argc; i++) {
            if (strcmp(argv[i], "--list") == 0) { list_only = YES; continue; }
            [filters addObject:[NSString stringWithUTF8String:argv[i]]];
        }
        const char *env_only = getenv("MTT_ONLY");
        if (env_only && *env_only) {
            for (NSString *p in [[NSString stringWithUTF8String:env_only] componentsSeparatedByString:@","])
                if (p.length) [filters addObject:p];
        }
        NSMutableArray<NSValue *> *selected = [NSMutableArray array];
        for (size_t i = 0; i < g_ncases; i++) {
            BOOL match = filters.count == 0;
            NSString *n = [NSString stringWithUTF8String:g_cases[i].name];
            for (NSString *f in filters) if ([n rangeOfString:f].location != NSNotFound) match = YES;
            if (match) [selected addObject:[NSValue valueWithPointer:&g_cases[i]]];
        }
        if (list_only) {
            for (NSValue *v in selected) {
                mt_case *c = v.pointerValue;
                printf("%-40s timeout=%ds\n", c->name, c->timeout);
            }
            printf("%lu test(s)\n", (unsigned long)selected.count);
            return 0;
        }

        char self[4096]; uint32_t sz = sizeof(self);
        if (_NSGetExecutablePath(self, &sz) != 0) { fprintf(stderr, "cannot resolve own path\n"); return 2; }
        char resolved[PATH_MAX];
        if (realpath(self, resolved)) strncpy(self, resolved, sizeof(self) - 1);

        const char *scale_s = getenv("MTT_TIMEOUT_SCALE");
        double scale = scale_s ? atof(scale_s) : 1.0;
        if (scale <= 0) scale = 1.0;

        printf("Metal 3 synthetic suite: %lu selected of %zu registered\n", (unsigned long)selected.count, g_ncases);
        fflush(stdout);

        double t0 = now_sec();
        int npass = 0, nfail = 0, nskip = 0;
        NSMutableArray<NSString *> *failed = [NSMutableArray array];
        NSMutableArray<NSString *> *skipped = [NSMutableArray array];

        for (NSValue *v in selected) {
            mt_case *c = v.pointerValue;
            char tmpl[] = "/tmp/mtt-XXXXXX";
            int fd = mkstemp(tmpl);
            if (fd < 0) { printf("[FAIL] %-40s cannot create temp file: %s\n", c->name, strerror(errno)); nfail++; continue; }
            pid_t pid = fork();
            if (pid < 0) { close(fd); unlink(tmpl); printf("[FAIL] %-40s fork failed: %s\n", c->name, strerror(errno)); nfail++; continue; }
            if (pid == 0) {
                dup2(fd, STDOUT_FILENO);
                dup2(fd, STDERR_FILENO);
                if (fd > 2) close(fd);
                setenv("MTT_CHILD", c->name, 1);
                execl(self, self, (char *)NULL);
                _exit(127);
            }
            close(fd);
            double tstart = now_sec(), deadline = tstart + c->timeout * scale;
            int status = 0; BOOL timedout = NO, reaped = NO;
            for (;;) {
                pid_t r = waitpid(pid, &status, WNOHANG);
                if (r == pid) { reaped = YES; break; }
                if (r < 0) { if (errno == EINTR) continue; break; }
                if (now_sec() > deadline) {
                    kill(pid, SIGKILL);
                    waitpid(pid, &status, 0);
                    timedout = YES; reaped = YES; break;
                }
                usleep(10000);
            }
            double el = now_sec() - tstart;
            NSString *out = [NSString stringWithContentsOfFile:[NSString stringWithUTF8String:tmpl]
                                                      encoding:NSUTF8StringEncoding error:NULL] ?: @"";
            unlink(tmpl);
            int code = -1, sig = 0;
            if (reaped) {
                if (WIFEXITED(status)) code = WEXITSTATUS(status);
                else if (WIFSIGNALED(status)) sig = WTERMSIG(status);
            }
            const char *tag; BOOL pass = NO, skip = NO;
            NSString *extra = @"";
            if (timedout) { tag = "FAIL"; extra = [NSString stringWithFormat:@" (TIMEOUT after %.0fs, killed)", c->timeout * scale]; }
            else if (sig) { tag = "FAIL"; extra = [NSString stringWithFormat:@" (CRASH signal %d: %s)", sig, strsignal(sig)]; }
            else if (code == 0) { tag = "PASS"; pass = YES; }
            else if (code == 77) { tag = "SKIP"; skip = YES; }
            else { tag = "FAIL"; extra = [NSString stringWithFormat:@" (exit %d)", code]; }

            printf("[%s] %-40s %6.2fs%s\n", tag, c->name, el, extra.UTF8String);
            if (out.length) {
                NSArray<NSString *> *lines = [out componentsSeparatedByString:@"\n"];
                for (NSString *line in lines) {
                    if (line.length == 0) continue;
                    // Child output is already indented on failures; normalize to 4 spaces.
                    if ([line hasPrefix:@"    "]) printf("  %s\n", line.UTF8String);
                    else printf("    %s\n", line.UTF8String);
                }
            }
            if (pass) npass++;
            else if (skip) { nskip++; [skipped addObject:[NSString stringWithUTF8String:c->name]]; }
            else { nfail++; [failed addObject:[NSString stringWithUTF8String:c->name]]; }
            fflush(stdout);
        }

        double wall = now_sec() - t0;
        printf("\n================ SUMMARY ================\n");
        printf("TOTAL %d  PASS %d  FAIL %d  SKIP %d  wall %.1fs\n",
               npass + nfail + nskip, npass, nfail, nskip, wall);
        if (failed.count) {
            printf("FAILED:\n");
            for (NSString *n in failed) printf("  - %s\n", n.UTF8String);
        }
        if (skipped.count) {
            printf("SKIPPED:\n");
            for (NSString *n in skipped) printf("  - %s\n", n.UTF8String);
        }
        printf("=========================================\n");
        return nfail ? 1 : 0;
    }
}
