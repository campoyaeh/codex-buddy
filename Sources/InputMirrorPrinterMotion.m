#import <AppKit/AppKit.h>
#include <math.h>

void DrawInputMirrorPrinterMotion(NSRect bounds, NSRect caret, CGFloat progress) {
    if (!isfinite(progress) || progress < 0 || progress >= 1 ||
        NSWidth(bounds) < 32 || NSHeight(bounds) < 14 ||
        !NSIntersectsRect(NSInsetRect(caret, -0.5, 0), bounds)) return;

    // Put the pins just outside the current line, turning the head over at the bottom.
    BOOL below = NSMaxY(bounds) - NSMaxY(caret) >= NSMinY(caret) - NSMinY(bounds)
              || NSMaxY(bounds) - NSMaxY(caret) >= 14;
    CGFloat originX = MIN(MAX(NSMidX(caret), NSMinX(bounds) + 18), NSMaxX(bounds) - 14);
    CGFloat originY = below ? NSMaxY(caret) : NSMinY(caret);
    CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;
    CGContextSaveGState(ctx);
    CGContextClipToRect(ctx, NSRectToCGRect(bounds));
    CGContextTranslateCTM(ctx, originX, originY);
    CGContextScaleCTM(ctx, 1, below ? 1 : -1);
    CGContextSetAlpha(ctx, MIN(1, (1 - progress) / 0.28));

    const NSInteger columns = 5;
    const CGFloat pitch = 2.4;
    CGFloat feed = MIN(1, progress / 0.72) * columns;
    NSInteger column = MIN(columns - 1, (NSInteger)floor(feed));
    CGFloat beat = MIN(1, feed - column);
    CGFloat strike = MAX(0, 1 - fabs(beat - 0.34) / 0.34);
    CGFloat advance = MAX(0, (beat - 0.60) / 0.40);
    CGFloat coast = MAX(0, (progress - 0.72) / 0.28);
    CGFloat headX = -10 + (column + advance) * pitch + 4 * coast;

    // A short guide rail stays fixed while the ribbon carriage ratchets across it.
    CGContextSetRGBFillColor(ctx, 0.30, 0.39, 0.32, 0.36);
    CGContextFillRect(ctx, CGRectMake(-17, 10.5, 30, 1));
    CGContextSetRGBFillColor(ctx, 0.10, 0.25, 0.20, 0.83);
    for (NSInteger dot = 0; dot < columns; dot++) {
        if (feed < dot + 0.34) break;
        CGFloat x = -10 + dot * pitch;
        CGContextFillRect(ctx, CGRectMake(x - 0.6, 1, 1.2, 1.2));
        if (dot % 2 == 0) CGContextFillRect(ctx, CGRectMake(x - 0.6, 3, 1.2, 1.2));
    }

    CGContextTranslateCTM(ctx, headX, 0);
    CGContextSetRGBFillColor(ctx, 0.18, 0.26, 0.22, 0.95);
    CGContextFillRect(ctx, CGRectMake(-0.7, 4.1 - 2.7 * strike, 1.4, 3.1 + 2.7 * strike));
    CGContextFillRect(ctx, CGRectMake(-2.4, 5.7, 4.8, 2.5));

    CGFloat bodyY = 7.6 + strike * 0.7;
    NSBezierPath *carriage = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(-6.5, bodyY, 13, 5)
                                                             xRadius:1.5 yRadius:1.5];
    CGContextSetRGBFillColor(ctx, 0.17, 0.26, 0.22, 0.95);
    [carriage fill];
    CGContextSetRGBFillColor(ctx, 0.78, 0.84, 0.71, 1);
    CGContextFillRect(ctx, CGRectMake(-4.5, bodyY + 1.1, 6.5, 0.9));
    CGContextSetRGBFillColor(ctx, 0.71, 0.39, 0.22, 1);
    CGContextFillRect(ctx, CGRectMake(3.1, bodyY + 1.2, 1.5, 2.5));
    CGContextRestoreGState(ctx);
}
