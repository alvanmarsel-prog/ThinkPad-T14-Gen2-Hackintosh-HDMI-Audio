#import <Cocoa/Cocoa.h>
#import <CoreGraphics/CoreGraphics.h>
#import <CoreText/CoreText.h>

static NSData *renderPNG(int w, int h, void (^drawBlock)(CGContextRef ctx, CGFloat W, CGFloat H)) {
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc]
        initWithBitmapDataPlanes:NULL
                      pixelsWide:w
                      pixelsHigh:h
                   bitsPerSample:8
                 samplesPerPixel:4
                        hasAlpha:YES
                        isPlanar:NO
                  colorSpaceName:NSCalibratedRGBColorSpace
                     bytesPerRow:0
                    bitsPerPixel:0];
    NSGraphicsContext *gctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:gctx];
    CGContextRef ctx = [gctx CGContext];
    CGContextSetAllowsAntialiasing(ctx, true);
    CGContextSetShouldAntialias(ctx, true);
    CGContextSetShouldSmoothFonts(ctx, true);
    CGContextClearRect(ctx, CGRectMake(0, 0, w, h));
    drawBlock(ctx, (CGFloat)w, (CGFloat)h);
    [NSGraphicsContext restoreGraphicsState];
    return [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
}

static void writeICNS(NSString *path, NSData *png1x, NSData *png2x) {
    NSMutableData *out = [NSMutableData data];
    uint32_t totalLen = (uint32_t)(8 + 8 + png1x.length + 8 + png2x.length);
    uint32_t beTotal = CFSwapInt32HostToBig(totalLen);
    [out appendBytes:"icns" length:4];
    [out appendBytes:&beTotal length:4];

    uint32_t len1 = CFSwapInt32HostToBig((uint32_t)(8 + png1x.length));
    [out appendBytes:"ic07" length:4];
    [out appendBytes:&len1 length:4];
    [out appendData:png1x];

    uint32_t len2 = CFSwapInt32HostToBig((uint32_t)(8 + png2x.length));
    [out appendBytes:"ic13" length:4];
    [out appendBytes:&len2 length:4];
    [out appendData:png2x];

    [out writeToFile:path atomically:YES];
}

static void drawAppleGlyph(CGContextRef ctx, CGFloat W, CGFloat H, CGFloat alpha, BOOL ring) {
    // Draw authentic Apple logo glyph U+F8FF from macOS system font, optically centered
    NSFont *font = [NSFont systemFontOfSize:H * 0.56 weight:NSFontWeightRegular];
    NSDictionary *attrs = @{
        NSFontAttributeName: font,
        NSForegroundColorAttributeName: [NSColor colorWithCalibratedWhite:1.0 alpha:alpha]
    };
    NSString *apple = @"\uF8FF";
    NSAttributedString *as = [[NSAttributedString alloc] initWithString:apple attributes:attrs];
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)as);
    CGRect bounds = CTLineGetBoundsWithOptions(line, kCTLineBoundsUseGlyphPathBounds);
    CGFloat x = (W - bounds.size.width) * 0.5 - bounds.origin.x;
    CGFloat y = (H - bounds.size.height) * 0.5 - bounds.origin.y;
    CGContextSetTextPosition(ctx, x, y);
    CTLineDraw(line, ctx);
    CFRelease(line);

    if (ring) {
        CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, 0.35);
        CGContextSetLineWidth(ctx, W * 0.022);
        CGFloat pad = W * 0.14;
        CGContextStrokeEllipseInRect(ctx, CGRectMake(pad, pad, W - 2*pad, H - 2*pad));
    }
}

static void drawWindowsLogo(CGContextRef ctx, CGFloat W, CGFloat H, CGFloat alpha) {
    // Pure minimalist white Windows 11 4-pane logo, visually matched to Apple glyph weight
    CGContextSetRGBFillColor(ctx, 1.0, 1.0, 1.0, alpha);
    CGFloat side = W * 0.36;
    CGFloat gap = W * 0.030;
    CGFloat cell = (side - gap) * 0.5;
    CGFloat x0 = (W - side) * 0.5;
    CGFloat y0 = (H - side) * 0.5;
    CGFloat r = W * 0.012;
    CGRect rects[4] = {
        CGRectMake(x0, y0, cell, cell),
        CGRectMake(x0 + cell + gap, y0, cell, cell),
        CGRectMake(x0, y0 + cell + gap, cell, cell),
        CGRectMake(x0 + cell + gap, y0 + cell + gap, cell, cell)
    };
    for (int i = 0; i < 4; i++) {
        CGPathRef p = CGPathCreateWithRoundedRect(rects[i], r, r, NULL);
        CGContextAddPath(ctx, p);
        CGContextFillPath(ctx);
        CGPathRelease(p);
    }
}

static void drawSelected(CGContextRef ctx, CGFloat W, CGFloat H) {
    // Seamless Apple Startup Manager feel: NO hard box — pure logo on pure #000000 black,
    // with only an ultra-subtle soft white spotlight whisper so selection stays obvious.
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGFloat comps[] = {
        1.0, 1.0, 1.0, 0.06,
        1.0, 1.0, 1.0, 0.00
    };
    CGFloat locs[] = {0.0, 1.0};
    CGGradientRef g = CGGradientCreateWithColorComponents(cs, comps, locs, 2);
    CGPoint center = CGPointMake(W * 0.5, H * 0.5);
    CGContextDrawRadialGradient(ctx, g, center, 0, center, W * 0.46, 0);
    CGGradientRelease(g);
    CGColorSpaceRelease(cs);
}

static void drawSelector(CGContextRef ctx, CGFloat W, CGFloat H) {
    // Native Apple Startup Manager style: clean white circular outline with crisp upward arrow
    CGFloat cx = W * 0.5, cy = H * 0.5, rad = W * 0.36;
    CGContextSetRGBFillColor(ctx, 1.0, 1.0, 1.0, 0.14);
    CGContextFillEllipseInRect(ctx, CGRectMake(cx - rad, cy - rad, rad*2, rad*2));
    CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, 0.92);
    CGContextSetLineWidth(ctx, W * 0.055);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);
    CGContextStrokeEllipseInRect(ctx, CGRectMake(cx - rad, cy - rad, rad*2, rad*2));
    // Up arrow
    CGContextMoveToPoint(ctx, cx, cy - rad*0.42);
    CGContextAddLineToPoint(ctx, cx, cy + rad*0.42);
    CGContextMoveToPoint(ctx, cx - rad*0.32, cy + rad*0.10);
    CGContextAddLineToPoint(ctx, cx, cy + rad*0.42);
    CGContextAddLineToPoint(ctx, cx + rad*0.32, cy + rad*0.10);
    CGContextStrokePath(ctx);
}

static void drawChevron(CGContextRef ctx, CGFloat W, CGFloat H, BOOL right) {
    CGFloat cx = W * 0.5, cy = H * 0.5, d = W * 0.18;
    CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, 0.72);
    CGContextSetLineWidth(ctx, W * 0.065);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);
    CGFloat s = right ? 1.0 : -1.0;
    CGContextMoveToPoint(ctx, cx - s*d*0.5, cy + d);
    CGContextAddLineToPoint(ctx, cx + s*d*0.6, cy);
    CGContextAddLineToPoint(ctx, cx - s*d*0.5, cy - d);
    CGContextStrokePath(ctx);
}

static void drawPower(CGContextRef ctx, CGFloat W, CGFloat H, CGFloat alpha) {
    CGFloat cx = W * 0.5, cy = H * 0.5, rad = W * 0.28;
    CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, alpha);
    CGContextSetLineWidth(ctx, W * 0.065);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextAddArc(ctx, cx, cy, rad, M_PI * 0.72, M_PI * 2.28, 0);
    CGContextStrokePath(ctx);
    CGContextMoveToPoint(ctx, cx, cy + rad * 0.15);
    CGContextAddLineToPoint(ctx, cx, cy + rad * 1.15);
    CGContextStrokePath(ctx);
}

static void drawRestart(CGContextRef ctx, CGFloat W, CGFloat H, CGFloat alpha) {
    CGFloat cx = W * 0.5, cy = H * 0.5, rad = W * 0.28;
    CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, alpha);
    CGContextSetLineWidth(ctx, W * 0.065);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);
    // Open circle with gap at top-right (30 deg to 345 deg)
    CGContextAddArc(ctx, cx, cy, rad, M_PI * 0.22, M_PI * 1.88, 0);
    CGContextStrokePath(ctx);
    // Clean clockwise arrowhead pointing down-right at angle 0.22*pi
    CGFloat ax = cx + rad * cos(M_PI * 0.22);
    CGFloat ay = cy + rad * sin(M_PI * 0.22);
    CGContextMoveToPoint(ctx, ax - W*0.13, ay + W*0.04);
    CGContextAddLineToPoint(ctx, ax + W*0.02, ay - W*0.02);
    CGContextAddLineToPoint(ctx, ax - W*0.01, ay + W*0.13);
    CGContextStrokePath(ctx);
}

static void drawTool(CGContextRef ctx, CGFloat W, CGFloat H, NSString *sym, CGFloat alpha) {
    // Minimal thin circle + crisp symbol inside
    CGFloat pad = W * 0.26;
    CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, alpha * 0.55);
    CGContextSetLineWidth(ctx, W * 0.024);
    CGContextStrokeEllipseInRect(ctx, CGRectMake(pad, pad, W - 2*pad, H - 2*pad));
    NSFont *font = [NSFont monospacedSystemFontOfSize:H * 0.22 weight:NSFontWeightMedium];
    NSDictionary *attrs = @{
        NSFontAttributeName: font,
        NSForegroundColorAttributeName: [NSColor colorWithCalibratedWhite:1.0 alpha:alpha]
    };
    NSAttributedString *as = [[NSAttributedString alloc] initWithString:sym attributes:attrs];
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)as);
    CGRect b = CTLineGetBoundsWithOptions(line, kCTLineBoundsUseGlyphPathBounds);
    CGContextSetTextPosition(ctx, (W - b.size.width)*0.5 - b.origin.x, (H - b.size.height)*0.5 - b.origin.y);
    CTLineDraw(line, ctx);
    CFRelease(line);
}

static void drawCursor(CGContextRef ctx, CGFloat W, CGFloat H) {
    CGMutablePathRef p = CGPathCreateMutable();
    // Standard top-left pointer (note CoreGraphics origin is bottom-left!)
    CGPathMoveToPoint(p, NULL, W*0.10, H*0.92);
    CGPathAddLineToPoint(p, NULL, W*0.10, H*0.18);
    CGPathAddLineToPoint(p, NULL, W*0.36, H*0.36);
    CGPathAddLineToPoint(p, NULL, W*0.54, H*0.10);
    CGPathAddLineToPoint(p, NULL, W*0.68, H*0.17);
    CGPathAddLineToPoint(p, NULL, W*0.50, H*0.42);
    CGPathAddLineToPoint(p, NULL, W*0.84, H*0.42);
    CGPathCloseSubpath(p);
    CGContextSetRGBFillColor(ctx, 0.08, 0.08, 0.08, 1.0);
    CGContextAddPath(ctx, p);
    CGContextFillPath(ctx);
    CGContextSetRGBStrokeColor(ctx, 1.0, 1.0, 1.0, 0.95);
    CGContextSetLineWidth(ctx, W * 0.06);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);
    CGContextAddPath(ctx, p);
    CGContextStrokePath(ctx);
    CGPathRelease(p);
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc < 2) return 1;
        NSString *outDir = [NSString stringWithUTF8String:argv[1]];
        [[NSFileManager defaultManager] createDirectoryAtPath:outDir withIntermediateDirectories:YES attributes:nil error:nil];

        // 1. Apple OS icons (pure white Apple glyph on transparent)
        NSData *apple1 = renderPNG(128, 128, ^(CGContextRef c, CGFloat W, CGFloat H){ drawAppleGlyph(c, W, H, 1.0, NO); });
        NSData *apple2 = renderPNG(256, 256, ^(CGContextRef c, CGFloat W, CGFloat H){ drawAppleGlyph(c, W, H, 1.0, NO); });
        for (NSString *n in @[@"Apple", @"Apple15", @"Apple15_Dark", @"Apple26", @"ExtApple15", @"ExtApple15_Dark", @"HardDrive", @"ExtHardDrive"]) {
            writeICNS([outDir stringByAppendingPathComponent:[n stringByAppendingString:@".icns"]], apple1, apple2);
        }

        // 2. Apple Recovery / Time Machine (white Apple + subtle ring)
        NSData *rec1 = renderPNG(128, 128, ^(CGContextRef c, CGFloat W, CGFloat H){ drawAppleGlyph(c, W, H, 0.85, YES); });
        NSData *rec2 = renderPNG(256, 256, ^(CGContextRef c, CGFloat W, CGFloat H){ drawAppleGlyph(c, W, H, 0.85, YES); });
        for (NSString *n in @[@"AppleRecv", @"AppleRecv15", @"AppleRecv15_Dark", @"AppleRecv26", @"ExtAppleRecv", @"ExtAppleRecv15", @"ExtAppleRecv15_Dark", @"AppleTM", @"ExtAppleTM"]) {
            writeICNS([outDir stringByAppendingPathComponent:[n stringByAppendingString:@".icns"]], rec1, rec2);
        }

        // 3. Windows OS icons (pure white Windows 11 4-square logo, same visual weight as Apple)
        NSData *win1 = renderPNG(128, 128, ^(CGContextRef c, CGFloat W, CGFloat H){ drawWindowsLogo(c, W, H, 1.0); });
        NSData *win2 = renderPNG(256, 256, ^(CGContextRef c, CGFloat W, CGFloat H){ drawWindowsLogo(c, W, H, 1.0); });
        for (NSString *n in @[@"Windows", @"Windows10", @"ExtWindows", @"PC"]) {
            writeICNS([outDir stringByAppendingPathComponent:[n stringByAppendingString:@".icns"]], win1, win2);
        }

        // 4. Auxiliary tools (minimal monochrome)
        writeICNS([outDir stringByAppendingPathComponent:@"ResetNVRAM.icns"],
                  renderPNG(128, 128, ^(CGContextRef c, CGFloat W, CGFloat H){ drawRestart(c, W, H, 0.80); }),
                  renderPNG(256, 256, ^(CGContextRef c, CGFloat W, CGFloat H){ drawRestart(c, W, H, 0.80); }));
        writeICNS([outDir stringByAppendingPathComponent:@"ToggleSip.icns"],
                  renderPNG(128, 128, ^(CGContextRef c, CGFloat W, CGFloat H){ drawTool(c, W, H, @"SIP", 0.80); }),
                  renderPNG(256, 256, ^(CGContextRef c, CGFloat W, CGFloat H){ drawTool(c, W, H, @"SIP", 0.80); }));
        writeICNS([outDir stringByAppendingPathComponent:@"Shell.icns"],
                  renderPNG(128, 128, ^(CGContextRef c, CGFloat W, CGFloat H){ drawTool(c, W, H, @">_", 0.80); }),
                  renderPNG(256, 256, ^(CGContextRef c, CGFloat W, CGFloat H){ drawTool(c, W, H, @">_", 0.80); }));
        NSData *tool1 = renderPNG(128, 128, ^(CGContextRef c, CGFloat W, CGFloat H){ drawTool(c, W, H, @"OC", 0.78); });
        NSData *tool2 = renderPNG(256, 256, ^(CGContextRef c, CGFloat W, CGFloat H){ drawTool(c, W, H, @"OC", 0.78); });
        for (NSString *n in @[@"Tool", @"Bootloader", @"FirmwareSettings"]) {
            writeICNS([outDir stringByAppendingPathComponent:[n stringByAppendingString:@".icns"]], tool1, tool2);
        }

        // 5. Selection & Navigation UI
        writeICNS([outDir stringByAppendingPathComponent:@"Selected.icns"],
                  renderPNG(144, 144, ^(CGContextRef c, CGFloat W, CGFloat H){ drawSelected(c, W, H); }),
                  renderPNG(288, 288, ^(CGContextRef c, CGFloat W, CGFloat H){ drawSelected(c, W, H); }));
        writeICNS([outDir stringByAppendingPathComponent:@"Selector.icns"],
                  renderPNG(40, 40, ^(CGContextRef c, CGFloat W, CGFloat H){ drawSelector(c, W, H); }),
                  renderPNG(80, 80, ^(CGContextRef c, CGFloat W, CGFloat H){ drawSelector(c, W, H); }));
        writeICNS([outDir stringByAppendingPathComponent:@"SetDefault.icns"],
                  renderPNG(40, 40, ^(CGContextRef c, CGFloat W, CGFloat H){ drawSelector(c, W, H); }),
                  renderPNG(80, 80, ^(CGContextRef c, CGFloat W, CGFloat H){ drawSelector(c, W, H); }));
        writeICNS([outDir stringByAppendingPathComponent:@"Left.icns"],
                  renderPNG(40, 40, ^(CGContextRef c, CGFloat W, CGFloat H){ drawChevron(c, W, H, NO); }),
                  renderPNG(80, 80, ^(CGContextRef c, CGFloat W, CGFloat H){ drawChevron(c, W, H, NO); }));
        writeICNS([outDir stringByAppendingPathComponent:@"Right.icns"],
                  renderPNG(40, 40, ^(CGContextRef c, CGFloat W, CGFloat H){ drawChevron(c, W, H, YES); }),
                  renderPNG(80, 80, ^(CGContextRef c, CGFloat W, CGFloat H){ drawChevron(c, W, H, YES); }));
        writeICNS([outDir stringByAppendingPathComponent:@"Restart.icns"],
                  renderPNG(36, 36, ^(CGContextRef c, CGFloat W, CGFloat H){ drawRestart(c, W, H, 0.75); }),
                  renderPNG(72, 72, ^(CGContextRef c, CGFloat W, CGFloat H){ drawRestart(c, W, H, 0.75); }));
        writeICNS([outDir stringByAppendingPathComponent:@"ShutDown.icns"],
                  renderPNG(36, 36, ^(CGContextRef c, CGFloat W, CGFloat H){ drawPower(c, W, H, 0.75); }),
                  renderPNG(72, 72, ^(CGContextRef c, CGFloat W, CGFloat H){ drawPower(c, W, H, 0.75); }));
        writeICNS([outDir stringByAppendingPathComponent:@"BtnFocus.icns"],
                  renderPNG(50, 50, ^(CGContextRef c, CGFloat W, CGFloat H){
                      CGContextSetRGBStrokeColor(c, 1, 1, 1, 0.45);
                      CGContextSetLineWidth(c, 2.0);
                      CGContextStrokeEllipseInRect(c, CGRectMake(4, 4, W-8, H-8));
                  }),
                  renderPNG(100, 100, ^(CGContextRef c, CGFloat W, CGFloat H){
                      CGContextSetRGBStrokeColor(c, 1, 1, 1, 0.45);
                      CGContextSetLineWidth(c, 4.0);
                      CGContextStrokeEllipseInRect(c, CGRectMake(8, 8, W-16, H-16));
                  }));
        writeICNS([outDir stringByAppendingPathComponent:@"Cursor.icns"],
                  renderPNG(19, 28, ^(CGContextRef c, CGFloat W, CGFloat H){ drawCursor(c, W, H); }),
                  renderPNG(56, 80, ^(CGContextRef c, CGFloat W, CGFloat H){ drawCursor(c, W, H); }));
        writeICNS([outDir stringByAppendingPathComponent:@"Dot.icns"],
                  renderPNG(7, 7, ^(CGContextRef c, CGFloat W, CGFloat H){
                      CGContextSetRGBFillColor(c, 1, 1, 1, 0.85);
                      CGContextFillEllipseInRect(c, CGRectMake(1, 1, W-2, H-2));
                  }),
                  renderPNG(14, 14, ^(CGContextRef c, CGFloat W, CGFloat H){
                      CGContextSetRGBFillColor(c, 1, 1, 1, 0.85);
                      CGContextFillEllipseInRect(c, CGRectMake(2, 2, W-4, H-4));
                  }));
        writeICNS([outDir stringByAppendingPathComponent:@"Enter.icns"],
                  renderPNG(57, 24, ^(CGContextRef c, CGFloat W, CGFloat H){ drawChevron(c, W, H, YES); }),
                  renderPNG(115, 50, ^(CGContextRef c, CGFloat W, CGFloat H){ drawChevron(c, W, H, YES); }));
        writeICNS([outDir stringByAppendingPathComponent:@"Lock.icns"],
                  renderPNG(128, 128, ^(CGContextRef c, CGFloat W, CGFloat H){ drawTool(c, W, H, @"🔒", 0.8); }),
                  renderPNG(256, 256, ^(CGContextRef c, CGFloat W, CGFloat H){ drawTool(c, W, H, @"🔒", 0.8); }));
        writeICNS([outDir stringByAppendingPathComponent:@"Password.icns"],
                  renderPNG(128, 128, ^(CGContextRef c, CGFloat W, CGFloat H){ drawTool(c, W, H, @"***", 0.8); }),
                  renderPNG(256, 256, ^(CGContextRef c, CGFloat W, CGFloat H){ drawTool(c, W, H, @"***", 0.8); }));

        // 6. Generate live visual mockup preview.png (960x540) on pure #000000 black!
        NSData *prev = renderPNG(960, 540, ^(CGContextRef c, CGFloat W, CGFloat H) {
            CGContextSetRGBFillColor(c, 0, 0, 0, 1);
            CGContextFillRect(c, CGRectMake(0, 0, W, H));

            // Left: macOS (selected)
            CGContextSaveGState(c);
            CGContextTranslateCTM(c, 270, 210);
            drawSelected(c, 160, 160);
            CGContextTranslateCTM(c, 16, 16);
            drawAppleGlyph(c, 128, 128, 1.0, NO);
            CGContextRestoreGState(c);

            // Selector arrow under macOS
            CGContextSaveGState(c);
            CGContextTranslateCTM(c, 330, 145);
            drawSelector(c, 40, 40);
            CGContextRestoreGState(c);

            // Label "MACOS"
            NSFont *lf = [NSFont systemFontOfSize:13 weight:NSFontWeightRegular];
            NSDictionary *la = @{ NSFontAttributeName: lf, NSForegroundColorAttributeName: [NSColor colorWithCalibratedWhite:0.85 alpha:1.0] };
            [@"MACOS" drawAtPoint:NSMakePoint(325, 192) withAttributes:la];

            // Right: Windows
            CGContextSaveGState(c);
            CGContextTranslateCTM(c, 546, 226);
            drawWindowsLogo(c, 128, 128, 1.0);
            CGContextRestoreGState(c);
            [@"Windows" drawAtPoint:NSMakePoint(582, 192) withAttributes:la];

            // Bottom power & restart icons
            CGContextSaveGState(c);
            CGContextTranslateCTM(c, 434, 48);
            drawRestart(c, 36, 36, 0.75);
            CGContextRestoreGState(c);

            CGContextSaveGState(c);
            CGContextTranslateCTM(c, 490, 48);
            drawPower(c, 36, 36, 0.75);
            CGContextRestoreGState(c);
        });
        [prev writeToFile:[outDir stringByAppendingPathComponent:@"../preview-minimal.png"] atomically:YES];
        printf("Generated PureMinimal OpenCanopy theme in %s\n", outDir.UTF8String);
    }
    return 0;
}
