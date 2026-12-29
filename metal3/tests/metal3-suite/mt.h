// mt.h — shared helpers for the phase-6 Metal 3 synthetic test suite.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <stdlib.h>

typedef int (*mt_fn)(void);
typedef struct { const char *name; mt_fn fn; int timeout; } mt_case;

extern int mt_failures;

// Registration (each test file registers its cases via MT_TEST).
void mt_register(const char *name, mt_fn fn, int timeout);
#define MT_TEST(name, secs) \
    __attribute__((constructor)) static void mt_reg_##name(void) { mt_register(#name, t_##name, (secs)); }

// Core helpers.
id<MTLDevice> mt_dev(void);
id<MTLCommandQueue> mt_newq(void);
void mt_info(NSString *fmt, ...) NS_FORMAT_FUNCTION(1, 2);
void mt_ck(BOOL ok, NSString *fmt, ...) NS_FORMAT_FUNCTION(2, 3);
int mt_abort(NSString *fmt, ...) NS_FORMAT_FUNCTION(1, 2);
int mt_skip(NSString *fmt, ...) NS_FORMAT_FUNCTION(1, 2);
int mt_done(const char *name);

id<MTLLibrary> mt_lib(NSString *src, NSString *what);
id<MTLLibrary> mt_lib_opts(NSString *src, MTLCompileOptions *opts, NSString *what);
id<MTLComputePipelineState> mt_cps(id<MTLLibrary> lib, NSString *fn);
BOOL mt_commit(id<MTLCommandBuffer> cb, NSString *what);

// Blit a texture region (RGBA-ish 2D, slice 0, level 0) to a shared buffer and return a copy of the
// tightly packed rows (row stride padded to 256 bytes, returned in *bprOut).
NSData *mt_tex_read(id<MTLDevice> d, id<MTLCommandQueue> q, id<MTLTexture> tex,
                    NSUInteger x, NSUInteger y, NSUInteger w, NSUInteger h,
                    NSUInteger bpp, NSUInteger *bprOut);

// Byte helpers.
static inline BOOL mt_near(int got, int want, int tol) { return abs(got - want) <= tol; }
static inline const uint8_t *mt_px(NSData *d, NSUInteger bpr, NSUInteger x, NSUInteger y, NSUInteger bpp) {
    return (const uint8_t *)d.bytes + y * bpr + x * bpp;
}
NSString *mt_hex(const uint8_t *p, NSUInteger n);
float mt_half_to_float(uint16_t h);

// Root test queue used by many tests.
extern id<MTLDevice> g_dev;
extern id<MTLCommandQueue> g_q;
