#import <AppKit/AppKit.h>
#import <math.h>

// A small ink flourish in the margin of the insertion line. The pen tip
// samples the same curve as the wet ink so they stay in contact as it moves.
static CGPoint IMWritingPoint(CGFloat fraction) {
    CGFloat wave = sin(2.5 * M_PI * fraction);
    CGFloat taper = sin(M_PI * fraction);
    return CGPointMake(18 * fraction, -2.6 * wave * taper);
}

static void IMDrawFountainPen(CGContextRef context, CGFloat opacity) {
    // Local x runs from the point of the nib toward the end of the barrel.
    CGContextSetRGBFillColor(context, 0.30, 0.14, 0.10, opacity);
    CGPathRef barrel = CGPathCreateWithRoundedRect(CGRectMake(6.5, -1.95, 11, 3.9), 1.8, 1.8, NULL);
    CGContextAddPath(context, barrel);
    CGContextFillPath(context);
    CGPathRelease(barrel);

    CGContextSetRGBFillColor(context, 0.81, 0.60, 0.32, opacity);
    CGContextSetRGBStrokeColor(context, 0.32, 0.20, 0.11, opacity);
    CGContextSetLineWidth(context, 0.65);
    CGContextMoveToPoint(context, 0, 0);
    CGContextAddQuadCurveToPoint(context, 3.9, -2.5, 6.8, -1.7);
    CGContextAddLineToPoint(context, 6.8, 1.7);
    CGContextAddQuadCurveToPoint(context, 3.9, 2.5, 0, 0);
    CGContextClosePath(context);
    CGContextDrawPath(context, kCGPathFillStroke);
    CGContextMoveToPoint(context, 0, 0);
    CGContextAddLineToPoint(context, 4, 0);
    CGContextStrokePath(context);
    CGContextFillRect(context, CGRectMake(8.7, -1.8, 1.1, 3.6));
}

void DrawInputMirrorWritingMotion(NSRect bounds, NSRect caret, CGFloat progress) {
    if (!(progress >= 0 && progress < 1) || NSWidth(bounds) < 42 || NSHeight(bounds) < 16) return;
    if (NSMidX(caret) < NSMinX(bounds) || NSMidX(caret) > NSMaxX(bounds) ||
        NSMaxY(caret) < NSMinY(bounds) || NSMinY(caret) > NSMaxY(bounds)) return;
    CGContextRef context = NSGraphicsContext.currentContext.CGContext;
    if (!context) return;

    CGFloat x = MIN(MAX(NSMidX(caret) - 18, NSMinX(bounds) + 2), NSMaxX(bounds) - 39);
    CGFloat y = NSMaxY(caret) + 6;
    if (y + 3 > NSMaxY(bounds)) y = NSMinY(caret) - 2;
    y = MIN(MAX(y, NSMinY(bounds) + 12), NSMaxY(bounds) - 3);

    CGFloat written = MIN(progress / 0.72, 1);
    CGFloat lift = MAX(0, (progress - 0.72) / 0.28);
    CGFloat opacity = 1 - lift * lift * (3 - 2 * lift);
    CGPoint tip = IMWritingPoint(written);
    CGContextSaveGState(context);
    CGContextClipToRect(context, bounds);
    CGContextTranslateCTM(context, x, y);
    CGContextSetLineCap(context, kCGLineCapRound);
    CGContextSetLineJoin(context, kCGLineJoinRound);
    CGContextSetRGBStrokeColor(context, 0.38, 0.17, 0.10, opacity * 0.9);
    CGContextSetLineWidth(context, 1.2);
    CGContextMoveToPoint(context, 0, 0);
    for (NSInteger sample = 1; sample < 24 * written; sample++) {
        CGPoint point = IMWritingPoint(sample / 24.0);
        CGContextAddLineToPoint(context, point.x, point.y);
    }
    CGContextAddLineToPoint(context, tip.x, tip.y);
    CGContextStrokePath(context);

    CGContextTranslateCTM(context, tip.x + lift * 2, tip.y - lift * 1.8);
    CGContextRotateCTM(context, -0.34 - 0.08 * sin(2 * M_PI * written) - 0.08 * lift);
    IMDrawFountainPen(context, opacity);
    CGContextRestoreGState(context);
}
