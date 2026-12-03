#import "InputMirrorTheme.h"
#import <QuartzCore/QuartzCore.h>

// Palette slots use stable settings IDs. Retired slots are never selected.
static const IMMirrorPalette mirrorPalettes[] = {
    // Surface, border, body ink, highlight, secondary ink, code fill, radius, text margins.
    [InputMirrorStyleGlass] = {
        {0xf5f7fa,0x222631}, {0xd1d5db,0x4b5563}, {0x111827,0xf9fafb}, {0x2563eb,0x60a5fa},
        {0x616b79,0xb1bac8}, {0xeef2f7,0x262c38}, 18,14,14 },
    [InputMirrorStylePrinter] = {
        {0xf2f5e9,0xf2f5e9}, {0x859482,0x859482}, {0x193c31,0x193c31}, {0x246640,0x246640},
        {0x415e4c,0x415e4c}, {0xd8e7d2,0xd8e7d2}, 5,29,26 },
    [InputMirrorStyleKraft] = {
        {0xe7c496,0xe7c496}, {0xa87947,0xa87947}, {0x392514,0x392514}, {0x813a21,0x813a21},
        {0x68492c,0x68492c}, {0xefd8b8,0xefd8b8}, 7,21,18 },
    [InputMirrorStyleBlueprint] = {
        {0x19395b,0x19395b}, {0x517d9b,0x517d9b}, {0xf1f9ff,0xf1f9ff}, {0x9ce6ef,0x9ce6ef},
        {0xb9d6e7,0xb9d6e7}, {0x29526d,0x29526d}, 6,24,20 },
    [InputMirrorStyleVinyl] = {
        {0x38253e,0x38253e}, {0x79617d,0x79617d}, {0xfff5ee,0xfff5ee}, {0xffbc96,0xffbc96},
        {0xe1bfd3,0xe1bfd3}, {0x55394f,0x55394f}, 18,23,17 },
};

const IMMirrorPalette *IMPaletteForStyle(InputMirrorStyle style) {
    return &mirrorPalettes[IMResolvedMirrorStyle(style)];
}

static NSColor *IMRGB(uint32_t rgb, CGFloat alpha) {
    return [NSColor colorWithSRGBRed:((rgb >> 16) & 255) / 255.0
                               green:((rgb >> 8) & 255) / 255.0
                                blue:(rgb & 255) / 255.0 alpha:alpha];
}

NSColor *IMMirrorColor(IMMirrorInk ink) {
    return ink.light == ink.dark ? IMRGB(ink.light, 1) : PanelColor(ink.light, ink.dark, 1);
}

NSFont *IMMirrorBodyFont(InputMirrorStyle style, CGFloat size) {
    switch (style) {
        case InputMirrorStylePrinter: return [NSFont fontWithName:@"Courier-Bold" size:size] ?: [NSFont monospacedSystemFontOfSize:size weight:NSFontWeightMedium];
        case InputMirrorStyleKraft: return [NSFont fontWithName:@"PingFangSC-Regular" size:size + 1] ?: [NSFont systemFontOfSize:size + 1 weight:NSFontWeightRegular];
        case InputMirrorStyleVinyl: return [NSFont fontWithName:@"AvenirNext-Regular" size:size + 1] ?: [NSFont systemFontOfSize:size + 1 weight:NSFontWeightRegular];
        default: return [NSFont systemFontOfSize:size weight:NSFontWeightRegular];
    }
}

NSFont *IMMirrorTitleFont(InputMirrorStyle style) {
    switch (style) {
        case InputMirrorStylePrinter:
        case InputMirrorStyleBlueprint: return [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightSemibold];
        case InputMirrorStyleKraft: return [NSFont fontWithName:@"PingFangSC-Medium" size:13] ?: [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
        case InputMirrorStyleVinyl: return [NSFont fontWithName:@"AvenirNext-DemiBold" size:14] ?: [NSFont systemFontOfSize:14 weight:NSFontWeightSemibold];
        default: return [NSFont systemFontOfSize:12.5 weight:NSFontWeightMedium];
    }
}

void IMStyleMirrorSurface(PanelSurface *surface, NSVisualEffectView *glass, InputMirrorStyle style) {
    style = IMResolvedMirrorStyle(style);
    const IMMirrorPalette *p = IMPaletteForStyle(style);
    NSString *appearance = nil;
    if (style == InputMirrorStylePrinter || style == InputMirrorStyleKraft) appearance = NSAppearanceNameAqua;
    else if (style != InputMirrorStyleGlass) appearance = NSAppearanceNameDarkAqua;
    surface.appearance = appearance ? [NSAppearance appearanceNamed:appearance] : nil;
    glass.hidden = style != InputMirrorStyleGlass;
    glass.material = NSVisualEffectMaterialPopover;
    surface.fillColor = glass.hidden ? IMMirrorColor(p->paper) : NSColor.clearColor;
    surface.outlineColor = IMMirrorColor(p->border);
    surface.layer.cornerRadius = p->radius;
    surface.layer.borderWidth = 1;
}

static void IMFill(NSRect rect, uint32_t rgb, CGFloat alpha) {
    [IMRGB(rgb, alpha) setFill];
    NSRectFillUsingOperation(rect, NSCompositingOperationSourceOver);
}

static void IMRule(NSPoint start, NSPoint end, NSColor *ink, CGFloat width, BOOL dashed) {
    NSBezierPath *path = [NSBezierPath bezierPath];
    [path moveToPoint:start];
    [path lineToPoint:end];
    path.lineWidth = width;
    if (dashed) {
        CGFloat dash[] = {3, 3};
        [path setLineDash:dash count:2 phase:0];
    }
    [ink setStroke];
    [path stroke];
}

static void IMDrawPrinter(CGFloat w, CGFloat h, CGFloat headerY) {
    // Green-bar fanfold stock, with paired sprocket holes and tear-off margins.
    IMFill(NSMakeRect(0, headerY, w, h - headerY), 0xd7e4d2, 1);
    CGFloat margin = 18;
    [IMRGB(0xbfd7b9, 0.34) setFill];
    for (CGFloat y = headerY - 20; y > -20; y -= 40)
        NSRectFillUsingOperation(NSMakeRect(margin, y, w - 2 * margin, 17), NSCompositingOperationSourceOver);
    for (NSInteger side = 0; side < 2; side++) {
        CGFloat x = side ? w - margin : margin;
        IMRule(NSMakePoint(x, 0), NSMakePoint(x, headerY), IMRGB(0x62846c, 0.6), 0.8, YES);
        CGFloat center = side ? w - 9 : 9;
        for (CGFloat y = headerY - 12; y > 3; y -= 18) {
            [IMRGB(0x899b87, 1) setFill];
            [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(center - 2.7, y - 2.7, 5.4, 5.4)] fill];
            [IMRGB(0xfdfcf4, 1) setFill];
            [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(center - 1.7, y - 1.6, 3.4, 2.8)] fill];
        }
    }
    IMRule(NSMakePoint(0, headerY), NSMakePoint(w, headerY), IMRGB(0x66836e, 0.8), 1, YES);
}

static void IMDrawKraft(CGFloat w, CGFloat h, CGFloat headerY) {
    // A repeatable tile of short, irregular fibers, cached once for resizing and caret redraws.
    static NSColor *fibers;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSImage *tile = [NSImage imageWithSize:NSMakeSize(96, 96) flipped:NO drawingHandler:^BOOL(NSRect r) {
            uint32_t seed = 179;
            for (NSUInteger i = 0; i < 195; i++) {
                seed = seed * 1664525u + 1013904223u;
                CGFloat x = ((seed >> 8) % 960) / 10.0;
                seed = seed * 1664525u + 1013904223u;
                CGFloat y = ((seed >> 8) % 960) / 10.0;
                IMRule(NSMakePoint(x, y), NSMakePoint(x + 0.8 + seed % 3, y + ((NSInteger)(i % 3) - 1) * 0.6),
                       i % 3 ? IMRGB(0x76502d, 0.09) : IMRGB(0xffefd8, 0.26), 0.65, NO);
            }
            return YES;
        }];
        fibers = [NSColor colorWithPatternImage:tile];
    });
    IMFill(NSMakeRect(0, headerY, w, h - headerY), 0xf1d7b2, 1);
    [fibers setFill];
    NSRectFillUsingOperation(NSMakeRect(0, 0, w, h), NSCompositingOperationSourceOver);
    IMRule(NSMakePoint(0, headerY), NSMakePoint(w, headerY), IMRGB(0x8f623a, 0.55), 1, NO);
    IMRule(NSMakePoint(12, 6.5), NSMakePoint(w - 12, 6.5), IMRGB(0x8c5d31, 0.48), 1, YES);
    // Folded corner and its diagonal crease.
    NSBezierPath *fold = [NSBezierPath bezierPath];
    [fold moveToPoint:NSMakePoint(0, 0)];
    [fold lineToPoint:NSMakePoint(26, 0)];
    [fold lineToPoint:NSMakePoint(0, 26)];
    [fold closePath];
    [IMRGB(0xcda370, 1) setFill];
    [fold fill];
    IMRule(NSMakePoint(0, 26), NSMakePoint(26, 0), IMRGB(0x976c41, 0.72), 0.8, NO);
}

static void IMDrawBlueprint(CGFloat w, CGFloat h, CGFloat headerY) {
    IMFill(NSMakeRect(0, headerY, w, h - headerY), 0x132e49, 1);
    for (NSInteger major = 0; major <= 1; major++) {
        CGFloat step = major ? 64 : 16;
        NSBezierPath *grid = [NSBezierPath bezierPath];
        for (CGFloat x = 12; x < w; x += step) {
            [grid moveToPoint:NSMakePoint(x, 0)]; [grid lineToPoint:NSMakePoint(x, headerY)];
        }
        for (CGFloat y = headerY; y > 0; y -= step) {
            [grid moveToPoint:NSMakePoint(0, y)]; [grid lineToPoint:NSMakePoint(w, y)];
        }
        grid.lineWidth = major ? 0.8 : 0.5;
        [IMRGB(0xa1e0ed, major ? 0.18 : 0.12) setStroke];
        [grid stroke];
    }
    for (CGFloat x = 14; x < w - 12; x += 8)
        IMFill(NSMakeRect(x, headerY + 1, 0.8, fmod(x - 14, 32) == 0 ? 4 : 2), 0xa1e0ed, 0.55);
    IMRule(NSMakePoint(0, headerY), NSMakePoint(w, headerY), IMRGB(0xa1e0ed, 0.62), 1, NO);
}

static void IMDrawVinyl(CGFloat w, CGFloat h, CGFloat headerY) {
    // An eccentric crop leaves the grooves at the sleeve's edge and the body text calm.
    NSPoint center = NSMakePoint(w + 5, -12);
    [NSGraphicsContext saveGraphicsState];
    NSRectClip(NSMakeRect(0, 0, w, headerY));
    [IMRGB(0x292233, 0.86) setFill];
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(center.x - 106, center.y - 106, 212, 212)] fill];
    [IMRGB(0xd09b85, 0.72) setFill];
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(center.x - 25, center.y - 25, 50, 50)] fill];
    NSBezierPath *grooves = [NSBezierPath bezierPath];
    for (CGFloat radius = 32; radius < 106; radius += 4.5)
        [grooves appendBezierPathWithOvalInRect:NSMakeRect(center.x - radius, center.y - radius, radius * 2, radius * 2)];
    grooves.lineWidth = 0.8;
    [IMRGB(0xf8bb9d, 0.19) setStroke];
    [grooves stroke];
    [NSGraphicsContext restoreGraphicsState];
    IMFill(NSMakeRect(0, headerY, w, h - headerY), 0x493248, 1);
    IMRule(NSMakePoint(12, headerY), NSMakePoint(w - 12, headerY), IMRGB(0xdfa785, 0.54), 0.8, NO);
    IMFill(NSMakeRect(12, 13, 2, MAX(0, headerY - 26)), 0xe8a783, 0.90);
}

void IMDrawMirrorStationery(InputMirrorStyle style, NSRect bounds, CGFloat headerHeight) {
    CGFloat w = NSWidth(bounds), h = NSHeight(bounds), headerY = h - headerHeight;
    switch (IMResolvedMirrorStyle(style)) {
        case InputMirrorStyleGlass:
            [PanelColor(0x536981, 0xd0dded, 0.18) setFill];
            NSRectFillUsingOperation(NSMakeRect(15, headerY, w - 30, 1), NSCompositingOperationSourceOver);
            break;
        case InputMirrorStylePrinter: IMDrawPrinter(w, h, headerY); break;
        case InputMirrorStyleKraft: IMDrawKraft(w, h, headerY); break;
        case InputMirrorStyleBlueprint: IMDrawBlueprint(w, h, headerY); break;
        case InputMirrorStyleVinyl: IMDrawVinyl(w, h, headerY); break;
    }
}

NSImage *IMMirrorStyleSwatch(InputMirrorStyle style) {
    return [NSImage imageWithSize:NSMakeSize(40, 20) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [NSGraphicsContext saveGraphicsState];
        NSAffineTransform *scale = [NSAffineTransform transform];
        [scale scaleBy:0.25];
        [scale concat];
        NSRect box = NSMakeRect(0, 0, 160, 80);
        NSBezierPath *clip = [NSBezierPath bezierPathWithRoundedRect:box xRadius:12 yRadius:12];
        [clip addClip];
        const IMMirrorPalette *p = IMPaletteForStyle(style);
        [IMMirrorColor(p->paper) setFill];
        [clip fill];
        IMDrawMirrorStationery(style, box, 25);
        [IMMirrorColor(p->text) setFill];
        NSRectFill(NSMakeRect(p->leftInset + 5, 37, 66, 4));
        NSRectFill(NSMakeRect(p->leftInset + 5, 22, 43, 4));
        [IMMirrorColor(p->border) setStroke];
        clip.lineWidth = 3;
        [clip stroke];
        [NSGraphicsContext restoreGraphicsState];
        return YES;
    }];
}
