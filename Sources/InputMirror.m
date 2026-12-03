#import "InputMirrorInternal.h"
#import "InputMirrorTheme.h"
#import "InputMirrorHistoryStore.h"
#import "InputMirrorCandidates.h"
#include <unistd.h>
#include <stdio.h>
static NSString *IMTrimMeaningfulInputText(NSString *raw);
static BOOL IMSubmissionValueWasConsumed(NSString *submitted, id value, AXError valueError,
                                        id count, AXError countError, id placeholder, BOOL codexComposer);
#pragma mark - Skill Popover Panel, Category Pills & Row Views

@interface InputMirrorSkillMenuPanel : NSPanel
@end

@implementation InputMirrorSkillMenuPanel
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)canBecomeMainWindow { return NO; }
@end

@interface InputMirrorCategoryTabView : NSView
@property(nonatomic, copy) NSString *categoryKey;
@property(nonatomic, copy) NSString *titleText;
@property(nonatomic) BOOL activeTab;
@property(nonatomic) BOOL hovered;
@property(nonatomic, strong) NSColor *accentColor;
@property(nonatomic, strong) NSColor *mutedColor;
@property(nonatomic, copy, nullable) void (^onSelect)(NSString *key);
@property(nonatomic, strong, nullable) NSTrackingArea *hoverArea;
@end

@implementation InputMirrorCategoryTabView

- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (self.hoverArea) [self removeTrackingArea:self.hoverArea];
    self.hoverArea = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                  options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                    owner:self
                                                 userInfo:nil];
    [self addTrackingArea:self.hoverArea];
}

- (void)mouseEntered:(NSEvent *)event {
    self.hovered = YES;
    [self setNeedsDisplay:YES];
}

- (void)mouseExited:(NSEvent *)event {
    self.hovered = NO;
    [self setNeedsDisplay:YES];
}

- (void)mouseDown:(NSEvent *)event {
    if (self.onSelect && self.categoryKey.length) self.onSelect(self.categoryKey);
}

- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    NSRect pill = NSInsetRect(self.bounds, 1.0, 2.5);
    NSColor *accent = self.accentColor ?: NSColor.controlAccentColor;
    NSColor *muted = self.mutedColor ?: NSColor.secondaryLabelColor;
    if (self.activeTab) {
        [[accent colorWithAlphaComponent:0.16] setFill];
        NSBezierPath *bp = [NSBezierPath bezierPathWithRoundedRect:pill xRadius:6.5 yRadius:6.5];
        [bp fill];
        [[accent colorWithAlphaComponent:0.38] setStroke];
        bp.lineWidth = 0.85;
        [bp stroke];
    } else if (self.hovered) {
        [[muted colorWithAlphaComponent:0.12] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:pill xRadius:6.5 yRadius:6.5] fill];
    }
    NSFont *font = [NSFont systemFontOfSize:11.5 weight:(self.activeTab ? NSFontWeightSemibold : NSFontWeightMedium)];
    NSColor *fg = self.activeTab ? accent : muted;
    NSDictionary *attrs = @{ NSFontAttributeName: font, NSForegroundColorAttributeName: fg };
    NSSize sz = [(self.titleText ?: @"") sizeWithAttributes:attrs];
    NSPoint pt = NSMakePoint(floor((NSWidth(self.bounds) - sz.width) * 0.5),
                             floor((NSHeight(self.bounds) - sz.height) * 0.5));
    [(self.titleText ?: @"") drawAtPoint:pt withAttributes:attrs];
}

@end

@interface InputMirrorSkillRowView : NSView
@property(nonatomic) NSInteger rowIndex;
@property(nonatomic) BOOL selectedRow;
@property(nonatomic) BOOL pointerInside;
@property(nonatomic, strong) NSColor *selectionColor;
@property(nonatomic, copy, nullable) void (^onHover)(NSInteger idx);
@property(nonatomic, copy, nullable) void (^onClick)(NSInteger idx);
@property(nonatomic, strong, nullable) NSTrackingArea *hoverArea;
@end

@implementation InputMirrorSkillRowView

// The labels and icon describe a single action and share the row's click target.
- (NSView *)hitTest:(NSPoint)point {
    return [super hitTest:point] ? self : nil;
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (self.hoverArea) [self removeTrackingArea:self.hoverArea];
    self.hoverArea = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                  options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                    owner:self
                                                 userInfo:nil];
    [self addTrackingArea:self.hoverArea];
}

- (void)mouseEntered:(NSEvent *)event {
    self.pointerInside = YES;
    if (self.onHover) self.onHover(self.rowIndex);
    [self setNeedsDisplay:YES];
}

- (void)mouseExited:(NSEvent *)event {
    self.pointerInside = NO;
    [self setNeedsDisplay:YES];
}

- (void)mouseDown:(NSEvent *)event {
    if (self.onClick) self.onClick(self.rowIndex);
}

- (void)setSelectedRow:(BOOL)selectedRow {
    if (_selectedRow == selectedRow) return;
    _selectedRow = selectedRow;
    [self setNeedsDisplay:YES];
}

- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    BOOL pointerHighlight = self.pointerInside && !self.onHover;
    if ((self.selectedRow || pointerHighlight) && self.selectionColor) {
        NSColor *color = self.selectedRow ? self.selectionColor :
            [self.selectionColor colorWithAlphaComponent:self.selectionColor.alphaComponent * 0.5];
        [color setFill];
        NSRect pill = NSInsetRect(self.bounds, 6.0, 2.0);
        [[NSBezierPath bezierPathWithRoundedRect:pill xRadius:8.0 yRadius:8.0] fill];
    }
}

@end

#pragma mark - InputMirrorPanel

@implementation InputMirrorPanel
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow { return NO; }
@end

#pragma mark - Attachments Model, Drag Surface & Pill Views

@implementation InputMirrorAttachment
@end

static NSString *IMFormatByteSize(unsigned long long bytes) {
    if (bytes < 1024ULL) return [NSString stringWithFormat:@"%llu B", bytes];
    if (bytes < 1024ULL * 1024ULL) return [NSString stringWithFormat:@"%.0f KB", MAX(1.0, (double)bytes / 1024.0)];
    return [NSString stringWithFormat:@"%.1f MB", (double)bytes / (1024.0 * 1024.0)];
}

static BOOL IMIsRasterImageExtension(NSString *ext) {
    NSString *lower = ext.lowercaseString ?: @"";
    static NSSet<NSString *> *exts = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        exts = [NSSet setWithArray:@[@"png", @"jpg", @"jpeg", @"webp", @"heic", @"heif", @"bmp", @"tif", @"tiff"]];
    });
    return [exts containsObject:lower];
}

static BOOL IMIsAnyImageExtension(NSString *ext) {
    NSString *lower = ext.lowercaseString ?: @"";
    return IMIsRasterImageExtension(lower) || [lower isEqualToString:@"gif"] || [lower isEqualToString:@"svg"] || [lower isEqualToString:@"ico"];
}

static NSImage *IMMakeSquareThumbnail(NSImage *src, CGFloat side) {
    if (!src || src.size.width <= 0 || src.size.height <= 0) return nil;
    return [NSImage imageWithSize:NSMakeSize(side, side) flipped:NO drawingHandler:^BOOL(NSRect dstRect) {
        [NSGraphicsContext currentContext].imageInterpolation = NSImageInterpolationHigh;
        NSBezierPath *clip = [NSBezierPath bezierPathWithRoundedRect:dstRect xRadius:6.0 yRadius:6.0];
        [clip addClip];
        NSSize sz = src.size;
        CGFloat scale = MAX(side / sz.width, side / sz.height);
        CGFloat dw = sz.width * scale, dh = sz.height * scale;
        NSRect drawRect = NSMakeRect((side - dw) * 0.5, (side - dh) * 0.5, dw, dh);
        [src drawInRect:drawRect fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0];
        return YES;
    }];
}

static NSData *IMPNGDataFromImage(NSImage *image) {
    if (!image) return nil;
    NSRect r = NSMakeRect(0, 0, image.size.width, image.size.height);
    CGImageRef cg = [image CGImageForProposedRect:&r context:nil hints:nil];
    if (!cg) return nil;
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithCGImage:cg];
    return [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
}

static InputMirrorAttachment * _Nullable IMCreateAttachmentFromFileURL(NSURL *fileURL, BOOL isTemporary) {
    if (!fileURL || !fileURL.isFileURL) return nil;
    NSString *path = fileURL.URLByStandardizingPath.path;
    if (!path.length) return nil;
    BOOL isDir = NO;
    if (![NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&isDir] || isDir) return nil;

    NSDictionary *attrs = [NSFileManager.defaultManager attributesOfItemAtPath:path error:NULL];
    unsigned long long fsize = [attrs[NSFileSize] unsignedLongLongValue];
    NSString *ext = path.pathExtension ?: @"";
    BOOL isImg = IMIsAnyImageExtension(ext);

    InputMirrorAttachment *att = [[InputMirrorAttachment alloc] init];
    att.identifier = isTemporary ? NSUUID.UUID.UUIDString : path;
    att.fileURL = [NSURL fileURLWithPath:path];
    att.displayName = path.lastPathComponent.length ? path.lastPathComponent : @"附件";
    NSString *typePrefix = isImg ? @"图片" : (ext.length ? ext.uppercaseString : @"文件");
    att.sizeLabel = [NSString stringWithFormat:@"%@ · %@", typePrefix, IMFormatByteSize(fsize)];
    att.isImage = isImg;
    att.isTemporaryFile = isTemporary;

    if (isImg) {
        NSImage *loaded = [[NSImage alloc] initWithContentsOfFile:path];
        att.thumbnail = IMMakeSquareThumbnail(loaded, 28.0);
    }
    if (!att.thumbnail) {
        NSImage *icon = [NSWorkspace.sharedWorkspace iconForFile:path];
        icon.size = NSMakeSize(28.0, 28.0);
        att.thumbnail = icon;
    }
    return att;
}

static InputMirrorAttachment * _Nullable IMCreateAttachmentFromClipboardImage(NSImage *image, NSString * _Nullable suggestedName) {
    NSData *png = IMPNGDataFromImage(image);
    if (!png.length) return nil;
    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:@"codex-buddy-mirror-attachments"];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    static NSUInteger seq = 0;
    seq++;
    NSString *stem = suggestedName.length ? [suggestedName stringByDeletingPathExtension] : nil;
    if (!stem.length) {
        NSDateFormatter *df = [[NSDateFormatter alloc] init];
        df.dateFormat = @"HHmmss";
        stem = [NSString stringWithFormat:@"粘贴图片-%@-%lu", [df stringFromDate:[NSDate date]], (unsigned long)seq];
    }
    NSString *filename = [stem stringByAppendingPathExtension:@"png"];
    NSString *fullPath = [dir stringByAppendingPathComponent:filename];
    if (![png writeToFile:fullPath options:NSDataWritingAtomic error:NULL]) return nil;
    return IMCreateAttachmentFromFileURL([NSURL fileURLWithPath:fullPath], YES);
}

static NSArray<NSURL *> *IMExtractDroppedOrPastedFileURLs(NSPasteboard *pb) {
    if (!pb) return @[];
    NSArray<NSURL *> *urls = [pb readObjectsForClasses:@[NSURL.class]
                                               options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
    if (!urls.count) return @[];
    NSMutableArray<NSURL *> *valid = [NSMutableArray arrayWithCapacity:urls.count];
    for (NSURL *u in urls) {
        BOOL isDir = NO;
        if (u.isFileURL && [NSFileManager.defaultManager fileExistsAtPath:u.path isDirectory:&isDir] && !isDir) {
            [valid addObject:u];
        }
    }
    return valid;
}

// Draw only the editor's stationery. All mouse events continue to the real controls.
@interface InputMirrorEditorChrome : NSView
@property(nonatomic) InputMirrorStyle style;
@end

@implementation InputMirrorEditorChrome
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (void)drawRect:(NSRect)dirtyRect {
    IMDrawMirrorStationery(self.style, self.bounds, kMirrorHeaderHeight);
}
@end

@interface InputMirrorDropSurface : PanelSurface
@property(nonatomic, copy, nullable) BOOL (^onReceiveFileURLs)(NSArray<NSURL *> *urls);
@property(nonatomic, copy, nullable) BOOL (^onReceiveImage)(NSImage *image);
@property(nonatomic, copy, nullable) void (^onDragHoverChanged)(BOOL hovering);
@end

@implementation InputMirrorDropSurface
- (instancetype)initWithFrame:(NSRect)frameRect {
    if ((self = [super initWithFrame:frameRect])) {
        [self registerForDraggedTypes:@[NSPasteboardTypeFileURL, NSPasteboardTypePNG, NSPasteboardTypeTIFF]];
    }
    return self;
}
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    NSPasteboard *pb = [sender draggingPasteboard];
    BOOL canAccept = (IMExtractDroppedOrPastedFileURLs(pb).count > 0) || [NSImage canInitWithPasteboard:pb];
    if (canAccept && self.onDragHoverChanged) self.onDragHoverChanged(YES);
    return canAccept ? NSDragOperationCopy : NSDragOperationNone;
}
- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender {
    NSPasteboard *pb = [sender draggingPasteboard];
    BOOL canAccept = (IMExtractDroppedOrPastedFileURLs(pb).count > 0) || [NSImage canInitWithPasteboard:pb];
    return canAccept ? NSDragOperationCopy : NSDragOperationNone;
}
- (void)draggingExited:(id<NSDraggingInfo>)sender {
    if (self.onDragHoverChanged) self.onDragHoverChanged(NO);
}
- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    if (self.onDragHoverChanged) self.onDragHoverChanged(NO);
    NSPasteboard *pb = [sender draggingPasteboard];
    NSArray<NSURL *> *urls = IMExtractDroppedOrPastedFileURLs(pb);
    if (urls.count > 0 && self.onReceiveFileURLs) {
        return self.onReceiveFileURLs(urls);
    }
    if ([NSImage canInitWithPasteboard:pb] && self.onReceiveImage) {
        NSImage *img = [[NSImage alloc] initWithPasteboard:pb];
        if (img) return self.onReceiveImage(img);
    }
    return NO;
}
@end

@interface InputMirrorAttachmentPillView : NSView
@property(nonatomic, strong) InputMirrorAttachment *attachment;
@property(nonatomic, strong) NSColor *fillColor;
@property(nonatomic, strong) NSColor *borderColor;
@property(nonatomic, strong) NSColor *textColor;
@property(nonatomic, strong) NSColor *mutedColor;
@property(nonatomic, copy, nullable) void (^onRemove)(void);
@end

@implementation InputMirrorAttachmentPillView {
    NSRect _removeRect;
    BOOL _hoverRemove;
    NSTrackingArea *_trackingArea;
}
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_trackingArea) [self removeTrackingArea:_trackingArea];
    _trackingArea = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                 options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                   owner:self
                                                userInfo:nil];
    [self addTrackingArea:_trackingArea];
}
- (void)mouseMoved:(NSEvent *)event {
    NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
    BOOL inside = NSPointInRect(pt, NSInsetRect(_removeRect, -3, -3));
    if (inside != _hoverRemove) {
        _hoverRemove = inside;
        [self setNeedsDisplay:YES];
    }
}
- (void)mouseExited:(NSEvent *)event {
    if (_hoverRemove) {
        _hoverRemove = NO;
        [self setNeedsDisplay:YES];
    }
}
- (void)mouseDown:(NSEvent *)event {
    NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
    if (NSPointInRect(pt, NSInsetRect(_removeRect, -4, -4))) {
        if (self.onRemove) self.onRemove();
    }
}
- (void)drawRect:(NSRect)dirtyRect {
    NSRect cardRect = NSInsetRect(self.bounds, 0.5, 0.5);
    NSBezierPath *card = [NSBezierPath bezierPathWithRoundedRect:cardRect xRadius:9.0 yRadius:9.0];
    [(self.fillColor ?: [NSColor colorWithWhite:1.0 alpha:0.08]) setFill];
    [card fill];
    [(self.borderColor ?: [NSColor colorWithWhite:1.0 alpha:0.18]) setStroke];
    card.lineWidth = 0.85;
    [card stroke];

    if (self.attachment.thumbnail) {
        [self.attachment.thumbnail drawInRect:NSMakeRect(5.0, 5.0, 28.0, 28.0)
                                     fromRect:NSZeroRect
                                    operation:NSCompositingOperationSourceOver
                                     fraction:1.0];
    }

    CGFloat textX = 38.0;
    CGFloat maxTextW = MAX(40.0, self.bounds.size.width - textX - 26.0);
    NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
    ps.lineBreakMode = NSLineBreakByTruncatingMiddle;

    NSDictionary *nameAttrs = @{
        NSFontAttributeName: [NSFont systemFontOfSize:11.5 weight:NSFontWeightMedium],
        NSForegroundColorAttributeName: self.textColor ?: NSColor.labelColor,
        NSParagraphStyleAttributeName: ps
    };
    [self.attachment.displayName ?: @"附件" drawInRect:NSMakeRect(textX, 18.5, maxTextW, 15.0) withAttributes:nameAttrs];

    NSDictionary *subAttrs = @{
        NSFontAttributeName: [NSFont systemFontOfSize:9.5 weight:NSFontWeightRegular],
        NSForegroundColorAttributeName: self.mutedColor ?: NSColor.secondaryLabelColor,
        NSParagraphStyleAttributeName: ps
    };
    [self.attachment.sizeLabel ?: @"" drawInRect:NSMakeRect(textX, 4.5, maxTextW, 13.0) withAttributes:subAttrs];

    _removeRect = NSMakeRect(self.bounds.size.width - 21.0, (self.bounds.size.height - 16.0) * 0.5, 16.0, 16.0);
    if (_hoverRemove) {
        [[(self.mutedColor ?: NSColor.secondaryLabelColor) colorWithAlphaComponent:0.22] setFill];
        [[NSBezierPath bezierPathWithOvalInRect:_removeRect] fill];
    }
    NSColor *xColor = _hoverRemove ? (self.textColor ?: NSColor.labelColor) : (self.mutedColor ?: NSColor.secondaryLabelColor);
    [xColor setStroke];
    NSBezierPath *xPath = [NSBezierPath bezierPath];
    CGFloat cx = NSMidX(_removeRect), cy = NSMidY(_removeRect), d = 3.3;
    [xPath moveToPoint:NSMakePoint(cx - d, cy - d)];
    [xPath lineToPoint:NSMakePoint(cx + d, cy + d)];
    [xPath moveToPoint:NSMakePoint(cx - d, cy + d)];
    [xPath lineToPoint:NSMakePoint(cx + d, cy - d)];
    xPath.lineWidth = 1.35;
    xPath.lineCapStyle = NSLineCapStyleRound;
    [xPath stroke];
}
@end

#pragma mark - 7-Day Persistent Input History, In-Box Quick Pill & History Row Views



static NSString *IMFormatRelativeHistoryTime(NSTimeInterval epoch, NSTimeInterval nowEpoch) {
    NSTimeInterval diff = MAX(0.0, nowEpoch - epoch);
    if (diff < 45.0) return @"刚刚";
    if (diff < 3600.0) return [NSString stringWithFormat:@"%ld 分钟前", MAX(1L, (long)(diff / 60.0))];
    if (diff < 86400.0) return [NSString stringWithFormat:@"%ld 小时前", MAX(1L, (long)(diff / 3600.0))];
    NSDateFormatter *df = [[NSDateFormatter alloc] init];
    df.dateFormat = (diff < 172800.0) ? @"昨天 HH:mm" : @"MM-dd HH:mm";
    return [df stringFromDate:[NSDate dateWithTimeIntervalSince1970:epoch]];
}

static NSString *IMCompactHistoryPreviewText(NSString *raw) {
    if (!raw.length) return @"";
    NSString *trimmed = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSArray<NSString *> *lines = [trimmed componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet];
    NSMutableArray<NSString *> *nonEmpty = [NSMutableArray arrayWithCapacity:lines.count];
    for (NSString *ln in lines) {
        NSString *clean = [ln stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (clean.length) [nonEmpty addObject:clean];
        if (nonEmpty.count >= 4) break;
    }
    NSString *joined = [nonEmpty componentsJoinedByString:@" ↵ "];
    if (joined.length > 140) {
        return [[joined substringToIndex:140] stringByAppendingString:@"…"];
    }
    return joined.length ? joined : trimmed;
}

@interface InputMirrorQuickEntryPillView : NSView
@property(nonatomic, copy) NSString *titleText;
@property(nonatomic) BOOL highlightAlert;
@property(nonatomic) BOOL activeOpen;
@property(nonatomic) BOOL subtleWhenEmpty;
@property(nonatomic, strong) NSColor *fillColor;
@property(nonatomic, strong) NSColor *borderColor;
@property(nonatomic, strong) NSColor *textColor;
@property(nonatomic, strong) NSColor *accentColor;
@property(nonatomic, copy, nullable) void (^onClick)(void);
@end

@implementation InputMirrorQuickEntryPillView {
    BOOL _hovered;
    NSTrackingArea *_trackingArea;
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_trackingArea) [self removeTrackingArea:_trackingArea];
    _trackingArea = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                 options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                   owner:self
                                                userInfo:nil];
    [self addTrackingArea:_trackingArea];
}

- (void)mouseEntered:(NSEvent *)event {
    _hovered = YES;
    [self setNeedsDisplay:YES];
}

- (void)mouseExited:(NSEvent *)event {
    _hovered = NO;
    [self setNeedsDisplay:YES];
}

- (void)mouseDown:(NSEvent *)event {
    if (self.onClick) self.onClick();
}

- (void)drawRect:(NSRect)dirtyRect {
    NSRect pillRect = NSInsetRect(self.bounds, 0.5, 0.5);
    CGFloat radius = floor(NSHeight(pillRect) * 0.5);
    NSBezierPath *bp = [NSBezierPath bezierPathWithRoundedRect:pillRect xRadius:radius yRadius:radius];

    NSColor *amber = PanelColor(0xd97706, 0xfbbf24, 1.0);
    NSColor *accent = self.accentColor ?: NSColor.controlAccentColor;
    CGFloat baseAlpha = (self.subtleWhenEmpty && !_hovered && !self.activeOpen && !self.highlightAlert) ? 0.68 : 1.0;

    NSColor *bg = self.fillColor ?: [NSColor colorWithWhite:0.5 alpha:0.14];
    NSColor *border = self.borderColor ?: [NSColor colorWithWhite:0.5 alpha:0.24];
    NSColor *fg = self.textColor ?: NSColor.secondaryLabelColor;

    if (self.highlightAlert) {
        bg = [amber colorWithAlphaComponent:(_hovered ? 0.24 : 0.16)];
        border = [amber colorWithAlphaComponent:(_hovered ? 0.62 : 0.45)];
        fg = amber;
    } else if (self.activeOpen) {
        bg = [accent colorWithAlphaComponent:0.18];
        border = [accent colorWithAlphaComponent:0.48];
        fg = accent;
    } else if (_hovered) {
        bg = [accent colorWithAlphaComponent:0.13];
        border = [accent colorWithAlphaComponent:0.35];
        fg = accent;
    } else {
        bg = [bg colorWithAlphaComponent:bg.alphaComponent * baseAlpha];
        border = [border colorWithAlphaComponent:border.alphaComponent * baseAlpha];
        fg = [fg colorWithAlphaComponent:fg.alphaComponent * baseAlpha];
    }

    [bg setFill];
    [bp fill];
    [border setStroke];
    bp.lineWidth = 0.85;
    [bp stroke];

    CGFloat x = 7.5;
    if (self.highlightAlert) {
        NSRect dotRect = NSMakeRect(x, floor((NSHeight(self.bounds) - 5.5) * 0.5), 5.5, 5.5);
        [amber setFill];
        [[NSBezierPath bezierPathWithOvalInRect:dotRect] fill];
        x += 8.0;
    } else {
        NSImage *clockImg = [NSImage imageWithSystemSymbolName:@"clock.arrow.circlepath" accessibilityDescription:nil];
        if (clockImg) {
            NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:10.5 weight:NSFontWeightMedium];
            cfg = [cfg configurationByApplyingConfiguration:[NSImageSymbolConfiguration configurationWithPaletteColors:@[fg]]];
            NSImage *tinted = [clockImg imageWithSymbolConfiguration:cfg] ?: clockImg;
            NSRect iconRect = NSMakeRect(x, floor((NSHeight(self.bounds) - 12.0) * 0.5), 12.0, 12.0);
            [tinted drawInRect:iconRect fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1];
            x += 14.5;
        }
    }

    NSDictionary *attrs = @{
        NSFontAttributeName: [NSFont systemFontOfSize:11.0 weight:(self.highlightAlert || self.activeOpen) ? NSFontWeightSemibold : NSFontWeightMedium],
        NSForegroundColorAttributeName: fg,
    };
    NSString *label = self.titleText ?: @"历史";
    NSSize sz = [label sizeWithAttributes:attrs];
    [label drawAtPoint:NSMakePoint(x, floor((NSHeight(self.bounds) - sz.height) * 0.5)) withAttributes:attrs];
}

@end

@interface InputMirrorHistoryRowView : NSView
@property(nonatomic) NSInteger rowIndex;
@property(nonatomic, strong) InputMirrorHistoryEntry *entry;
@property(nonatomic) BOOL selectedRow;
@property(nonatomic) BOOL copiedFlash;
@property(nonatomic, strong) NSColor *selectionColor;
@property(nonatomic, strong) NSColor *textColor;
@property(nonatomic, strong) NSColor *mutedColor;
@property(nonatomic, strong) NSColor *accentColor;
@property(nonatomic, strong) NSColor *pillBgColor;
@property(nonatomic, copy, nullable) void (^onHover)(NSInteger idx);
@property(nonatomic, copy, nullable) void (^onApply)(NSInteger idx);
@property(nonatomic, copy, nullable) void (^onCopy)(NSInteger idx);
@property(nonatomic, copy, nullable) void (^onDelete)(NSInteger idx);
@end

@implementation InputMirrorHistoryRowView {
    NSRect _copyRect;
    NSRect _applyRect;
    NSRect _deleteRect;
    NSInteger _hoveredAction; // 0 none, 1 copy, 2 apply, 3 delete
    NSTrackingArea *_trackingArea;
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_trackingArea) [self removeTrackingArea:_trackingArea];
    _trackingArea = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                 options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                   owner:self
                                                userInfo:nil];
    [self addTrackingArea:_trackingArea];
}

- (void)computeActionRects {
    CGFloat w = NSWidth(self.bounds);
    CGFloat topY = NSHeight(self.bounds) - 24.0;
    _deleteRect = NSMakeRect(w - 30.0, topY, 18.0, 18.0);
    _applyRect  = NSMakeRect(w - 74.0, topY, 40.0, 18.0);
    _copyRect   = NSMakeRect(w - 124.0, topY, 46.0, 18.0);
}

- (NSInteger)hitActionForPoint:(NSPoint)pt {
    [self computeActionRects];
    if (NSPointInRect(pt, NSInsetRect(_copyRect, -2, -2))) return 1;
    if (NSPointInRect(pt, NSInsetRect(_applyRect, -2, -2))) return 2;
    if (NSPointInRect(pt, NSInsetRect(_deleteRect, -2, -2))) return 3;
    return 0;
}

- (void)mouseEntered:(NSEvent *)event {
    if (self.onHover) self.onHover(self.rowIndex);
    NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
    _hoveredAction = [self hitActionForPoint:pt];
    [self setNeedsDisplay:YES];
}

- (void)mouseMoved:(NSEvent *)event {
    NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
    NSInteger hit = [self hitActionForPoint:pt];
    if (hit != _hoveredAction) {
        _hoveredAction = hit;
        [self setNeedsDisplay:YES];
    }
}

- (void)mouseExited:(NSEvent *)event {
    if (_hoveredAction != 0) {
        _hoveredAction = 0;
        [self setNeedsDisplay:YES];
    }
}

- (void)mouseDown:(NSEvent *)event {
    NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
    NSInteger hit = [self hitActionForPoint:pt];
    if (hit == 1) {
        if (self.onCopy) self.onCopy(self.rowIndex);
    } else if (hit == 3) {
        if (self.onDelete) self.onDelete(self.rowIndex);
    } else {
        if (self.onApply) self.onApply(self.rowIndex);
    }
}

- (void)setSelectedRow:(BOOL)selectedRow {
    if (_selectedRow == selectedRow) return;
    _selectedRow = selectedRow;
    [self setNeedsDisplay:YES];
}

- (void)drawActionPill:(NSRect)rect title:(NSString *)title hovered:(BOOL)hovered emphasized:(BOOL)emphasized {
    NSColor *accent = self.accentColor ?: NSColor.controlAccentColor;
    NSColor *muted = self.mutedColor ?: NSColor.secondaryLabelColor;
    NSColor *bg = emphasized
        ? [accent colorWithAlphaComponent:(hovered ? 0.24 : 0.14)]
        : [(self.pillBgColor ?: [muted colorWithAlphaComponent:0.12]) colorWithAlphaComponent:(hovered ? 0.95 : 0.65)];
    NSColor *border = emphasized
        ? [accent colorWithAlphaComponent:(hovered ? 0.55 : 0.32)]
        : [muted colorWithAlphaComponent:(hovered ? 0.42 : 0.22)];
    NSColor *fg = emphasized ? accent : (hovered ? (self.textColor ?: NSColor.labelColor) : muted);

    NSBezierPath *bp = [NSBezierPath bezierPathWithRoundedRect:rect xRadius:5.0 yRadius:5.0];
    [bg setFill];
    [bp fill];
    [border setStroke];
    bp.lineWidth = 0.75;
    [bp stroke];

    NSDictionary *attrs = @{
        NSFontAttributeName: [NSFont systemFontOfSize:10.5 weight:NSFontWeightMedium],
        NSForegroundColorAttributeName: fg,
    };
    NSSize sz = [title sizeWithAttributes:attrs];
    [title drawAtPoint:NSMakePoint(NSMidX(rect) - sz.width * 0.5, NSMidY(rect) - sz.height * 0.5) withAttributes:attrs];
}

- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    if (self.selectedRow && self.selectionColor) {
        [self.selectionColor setFill];
        NSRect bgRect = NSInsetRect(self.bounds, 6.0, 2.0);
        [[NSBezierPath bezierPathWithRoundedRect:bgRect xRadius:8.0 yRadius:8.0] fill];
    }

    [self computeActionRects];
    NSColor *textColor = self.textColor ?: NSColor.labelColor;
    NSColor *muted = self.mutedColor ?: NSColor.secondaryLabelColor;
    NSColor *amber = PanelColor(0xd97706, 0xfbbf24, 1.0);
    NSColor *green = PanelColor(0x059669, 0x34d399, 1.0);

    BOOL isDraft = !self.entry.wasSent;
    NSColor *badgeColor = isDraft ? amber : green;
    NSString *badgeText = isDraft ? @"草稿" : @"已发送";
    NSFont *badgeFont = [NSFont systemFontOfSize:10.0 weight:NSFontWeightSemibold];
    NSDictionary *badgeAttrs = @{ NSFontAttributeName: badgeFont, NSForegroundColorAttributeName: badgeColor };
    NSSize bSz = [badgeText sizeWithAttributes:badgeAttrs];
    NSRect badgeRect = NSMakeRect(14.0, NSHeight(self.bounds) - 23.0, bSz.width + 10.0, 16.0);
    [[badgeColor colorWithAlphaComponent:0.15] setFill];
    NSBezierPath *badgeBp = [NSBezierPath bezierPathWithRoundedRect:badgeRect xRadius:4.5 yRadius:4.5];
    [badgeBp fill];
    [badgeText drawAtPoint:NSMakePoint(NSMinX(badgeRect) + 5.0, NSMidY(badgeRect) - bSz.height * 0.5) withAttributes:badgeAttrs];

    NSString *appLabel = self.entry.appName.length ? self.entry.appName : @"镜像输入";
    NSString *timeLabel = IMFormatRelativeHistoryTime(self.entry.updatedAt, NSDate.date.timeIntervalSince1970);
    NSString *metaStr = [NSString stringWithFormat:@"%@ · %@ · %lu 字", appLabel, timeLabel, (unsigned long)self.entry.text.length];
    NSMutableParagraphStyle *metaPs = [[NSMutableParagraphStyle alloc] init];
    metaPs.lineBreakMode = NSLineBreakByTruncatingTail;
    NSDictionary *metaAttrs = @{
        NSFontAttributeName: [NSFont systemFontOfSize:11.0 weight:NSFontWeightMedium],
        NSForegroundColorAttributeName: muted,
        NSParagraphStyleAttributeName: metaPs,
    };
    CGFloat metaX = NSMaxX(badgeRect) + 6.0;
    CGFloat metaW = MAX(40.0, NSMinX(_copyRect) - metaX - 8.0);
    [metaStr drawInRect:NSMakeRect(metaX, NSHeight(self.bounds) - 23.0, metaW, 15.0) withAttributes:metaAttrs];

    NSString *preview = IMCompactHistoryPreviewText(self.entry.text);
    NSMutableParagraphStyle *bodyPs = [[NSMutableParagraphStyle alloc] init];
    bodyPs.lineBreakMode = NSLineBreakByTruncatingTail;
    NSDictionary *bodyAttrs = @{
        NSFontAttributeName: [NSFont systemFontOfSize:12.5 weight:NSFontWeightRegular],
        NSForegroundColorAttributeName: [textColor colorWithAlphaComponent:0.92],
        NSParagraphStyleAttributeName: bodyPs,
    };
    [preview drawInRect:NSMakeRect(14.0, 7.0, NSWidth(self.bounds) - 28.0, 20.0) withAttributes:bodyAttrs];

    [self drawActionPill:_copyRect
                   title:(self.copiedFlash ? @"已复制" : @"复制")
                 hovered:(_hoveredAction == 1)
              emphasized:self.copiedFlash];
    [self drawActionPill:_applyRect
                   title:@"填入"
                 hovered:(_hoveredAction == 2)
              emphasized:YES];

    if (_hoveredAction == 3) {
        [[muted colorWithAlphaComponent:0.20] setFill];
        [[NSBezierPath bezierPathWithOvalInRect:_deleteRect] fill];
    }
    [(_hoveredAction == 3 ? textColor : muted) setStroke];
    NSBezierPath *xPath = [NSBezierPath bezierPath];
    CGFloat cx = NSMidX(_deleteRect), cy = NSMidY(_deleteRect), d = 3.4;
    [xPath moveToPoint:NSMakePoint(cx - d, cy - d)];
    [xPath lineToPoint:NSMakePoint(cx + d, cy + d)];
    [xPath moveToPoint:NSMakePoint(cx - d, cy + d)];
    [xPath lineToPoint:NSMakePoint(cx + d, cy - d)];
    xPath.lineWidth = 1.3;
    xPath.lineCapStyle = NSLineCapStyleRound;
    [xPath stroke];
}

@end

#pragma mark - Smart List Editing Helpers

typedef NS_ENUM(NSInteger, IMListLineKind) {
    IMListLineKindNone = 0,
    IMListLineKindUnordered,
    IMListLineKindOrdered,
    IMListLineKindTask,
};

@interface IMParsedListLine : NSObject
@property(nonatomic) IMListLineKind kind;
@property(nonatomic, copy) NSString *indent;
@property(nonatomic, copy) NSString *marker;
@property(nonatomic, copy) NSString *taskBox;
@property(nonatomic) NSInteger orderedNumber;
@property(nonatomic) NSUInteger prefixLength;
@property(nonatomic, copy) NSString *body;
@end

@implementation IMParsedListLine
@end

static IMParsedListLine *IMParseListLine(NSString *line) {
    IMParsedListLine *info = [[IMParsedListLine alloc] init];
    info.kind = IMListLineKindNone;
    info.indent = @"";
    info.marker = @"";
    info.taskBox = @"";
    info.body = line ?: @"";
    if (!line.length) return info;

    NSRange all = NSMakeRange(0, line.length);
    NSRegularExpression *taskRe = IMRegex(@"^([ \\t\\u00A0\\u3000]*)([-*+•◦▪▫●○■□‣⁃·–—])([ \\t\\u00A0\\u3000]+)(\\[[ xX]\\])([ \\t\\u00A0\\u3000]+)");
    NSRegularExpression *ulRe = IMRegex(@"^([ \\t\\u00A0\\u3000]*)([-*+•◦▪▫●○■□‣⁃·–—])([ \\t\\u00A0\\u3000]+)");
    NSRegularExpression *olRe = IMRegex(@"^([ \\t\\u00A0\\u3000]*)(\\d+)([.)、])([ \\t\\u00A0\\u3000]+)");

    NSTextCheckingResult *m = nil;
    if ((m = [taskRe firstMatchInString:line options:0 range:all])) {
        info.kind = IMListLineKindTask;
        info.indent = [line substringWithRange:[m rangeAtIndex:1]];
        info.marker = [line substringWithRange:[m rangeAtIndex:2]];
        info.taskBox = [line substringWithRange:[m rangeAtIndex:4]];
        info.prefixLength = NSMaxRange(m.range);
        info.body = [line substringFromIndex:info.prefixLength];
    } else if ((m = [ulRe firstMatchInString:line options:0 range:all])) {
        info.kind = IMListLineKindUnordered;
        info.indent = [line substringWithRange:[m rangeAtIndex:1]];
        info.marker = [line substringWithRange:[m rangeAtIndex:2]];
        info.prefixLength = NSMaxRange(m.range);
        info.body = [line substringFromIndex:info.prefixLength];
    } else if ((m = [olRe firstMatchInString:line options:0 range:all])) {
        info.kind = IMListLineKindOrdered;
        info.indent = [line substringWithRange:[m rangeAtIndex:1]];
        info.orderedNumber = [[line substringWithRange:[m rangeAtIndex:2]] integerValue];
        info.marker = [line substringWithRange:[m rangeAtIndex:3]];
        info.prefixLength = NSMaxRange(m.range);
        info.body = [line substringFromIndex:info.prefixLength];
    }
    return info;
}

static BOOL IMIsUnicodeCycleBullet(NSString *marker) {
    return [marker isEqualToString:@"•"] ||
           [marker isEqualToString:@"◦"] ||
           [marker isEqualToString:@"▪"];
}

static NSString *IMBulletForLevel(NSString *originalMarker, NSUInteger level) {
    if (!IMIsUnicodeCycleBullet(originalMarker)) return originalMarker;
    if (level == 0) return @"•";
    if (level == 1) return @"◦";
    return @"▪";
}

static NSString *IMOutdentOneLevel(NSString *indent) {
    if (!indent.length) return @"";
    unichar last = [indent characterAtIndex:indent.length - 1];
    if (last == '\t' || last == 0x3000) {
        return [indent substringToIndex:indent.length - 1];
    }
    if (indent.length >= 2) {
        unichar prev = [indent characterAtIndex:indent.length - 2];
        if (prev == ' ' || prev == 0x00A0) {
            return [indent substringToIndex:indent.length - 2];
        }
    }
    return [indent substringToIndex:indent.length - 1];
}

static NSInteger IMNextOrderedNumberBeforeLine(NSString *text, NSUInteger lineStart, NSUInteger targetIndentCols) {
    NSUInteger pos = lineStart;
    while (pos > 0) {
        NSRange prevLineRange = [text lineRangeForRange:NSMakeRange(pos - 1, 0)];
        NSUInteger contentLen = prevLineRange.length;
        while (contentLen > 0) {
            unichar ch = [text characterAtIndex:prevLineRange.location + contentLen - 1];
            if (ch == '\n' || ch == '\r') contentLen--;
            else break;
        }
        NSString *prevLine = [text substringWithRange:NSMakeRange(prevLineRange.location, contentLen)];
        IMParsedListLine *prev = IMParseListLine(prevLine);
        if (prev.kind == IMListLineKindNone) break;
        NSUInteger prevCols = IMIndentColumns(prev.indent);
        if (prevCols == targetIndentCols && prev.kind == IMListLineKindOrdered) {
            return prev.orderedNumber + 1;
        }
        if (prevCols < targetIndentCols) {
            return 1;
        }
        if (prevLineRange.location == 0) break;
        pos = prevLineRange.location;
    }
    return 1;
}

static NSString *IMBuildListPrefix(IMParsedListLine *info, NSString *newIndent, NSInteger orderedNumOverride, BOOL resetTaskUnchecked) {
    NSUInteger level = IMListNestingLevel(newIndent);
    switch (info.kind) {
        case IMListLineKindUnordered: {
            NSString *bullet = IMBulletForLevel(info.marker, level);
            return [NSString stringWithFormat:@"%@%@ ", newIndent, bullet];
        }
        case IMListLineKindTask: {
            NSString *bullet = IMBulletForLevel(info.marker, level);
            NSString *box = resetTaskUnchecked ? @"[ ]" : (info.taskBox.length ? info.taskBox : @"[ ]");
            return [NSString stringWithFormat:@"%@%@ %@ ", newIndent, bullet, box];
        }
        case IMListLineKindOrdered: {
            NSInteger num = orderedNumOverride > 0 ? orderedNumOverride : MAX(1, info.orderedNumber);
            return [NSString stringWithFormat:@"%@%ld%@ ", newIndent, (long)num, info.marker];
        }
        default:
            return newIndent;
    }
}

#pragma mark - InputMirrorTextView

// AX reports whole strings. Accept one contiguous insertion and prefer the
// reported caret when repeated characters make its position ambiguous.
static NSUInteger IMInsertionEnd(NSString *old, NSString *text, NSRange selection) {
    if (text.length <= old.length) return NSNotFound;
    NSUInteger added = text.length - old.length;
    NSUInteger common = 0;
    while (common < old.length && [old characterAtIndex:common] == [text characterAtIndex:common]) common++;
    NSUInteger start = common;
    if (!selection.length && selection.location >= added && selection.location - added <= common) {
        NSUInteger hint = selection.location - added;
        if ([[old substringFromIndex:hint] isEqualToString:[text substringFromIndex:selection.location]]) return selection.location;
    }
    return [[old substringFromIndex:start] isEqualToString:[text substringFromIndex:start + added]] ? start + added : NSNotFound;
}

// A transient, non-interactive view in the text document's flipped coordinates.
@interface IMTypingOverlay : NSView
@property InputMirrorStyle style;
@property NSRect caret;
@property CFTimeInterval started;
@property CGFloat duration;
@property (strong) NSTimer *frameTimer;
@end

@implementation IMTypingOverlay
- (BOOL)isFlipped { return YES; }
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (void)drawRect:(NSRect)dirtyRect {
    CGFloat progress = (CACurrentMediaTime() - self.started) / self.duration;
    if (self.style == InputMirrorStylePrinter) DrawInputMirrorPrinterMotion(self.bounds, self.caret, progress);
    else DrawInputMirrorWritingMotion(self.bounds, self.caret, progress);
}
- (void)cancel {
    [self.frameTimer invalidate];
    self.frameTimer = nil;
    [self removeFromSuperview];
}
- (void)startAtCaret:(NSRect)caret inView:(NSView *)document style:(InputMirrorStyle)style {
    NSRect region = NSIntersectionRect(document.visibleRect, NSInsetRect(caret, -42, -18));
    if (NSIsEmptyRect(region)) { [self cancel]; return; }
    self.frame = region;
    self.caret = NSOffsetRect(caret, -NSMinX(region), -NSMinY(region));
    self.style = style;
    self.duration = style == InputMirrorStylePrinter ? 0.21 : 0.31;
    self.started = CACurrentMediaTime();
    if (!self.superview) [document addSubview:self];
    self.needsDisplay = YES;
    if (self.frameTimer) return;
    __weak IMTypingOverlay *weakSelf = self;
    self.frameTimer = [NSTimer timerWithTimeInterval:1.0/60 repeats:YES block:^(NSTimer *timer) {
        IMTypingOverlay *view = weakSelf;
        if (!view) { [timer invalidate]; return; }
        if (!view.window.visible || CACurrentMediaTime() - view.started >= view.duration ||
            NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) [view cancel];
        else view.needsDisplay = YES;
    }];
    [NSRunLoop.mainRunLoop addTimer:self.frameTimer forMode:NSRunLoopCommonModes];
}
- (void)dealloc { [_frameTimer invalidate]; }
@end

@interface InputMirrorTextView ()
@property(nonatomic) BOOL performingMirrorPaste;
@property(nonatomic, copy) void (^onUserClipboardWrite)(void);
@property(nonatomic) BOOL committingComposition;
@property(nonatomic) NSTimeInterval lastPasteKeyTime;
@property(nonatomic, copy) BOOL (^onRecoverUnverified)(void);
@property InputMirrorStyle motionStyle;
@property (strong) IMTypingOverlay *typingOverlay;

- (void)applyUndoableReplacementInRange:(NSRange)range withString:(NSString *)replacement newSelection:(NSRange)newSel;
@end

@implementation InputMirrorTextView
- (void)copy:(id)sender {
    if (self.selectedRange.length && self.onUserClipboardWrite) self.onUserClipboardWrite();
    [super copy:sender];
}
- (void)cut:(id)sender {
    if (self.selectedRange.length && self.onUserClipboardWrite) self.onUserClipboardWrite();
    [super cut:sender];
}

- (NSRect)mirrorCaretRectAtIndex:(NSUInteger)charIdx {
    NSLayoutManager *lm = self.layoutManager;
    NSTextContainer *tc = self.textContainer;
    if (!lm || !tc || charIdx > self.string.length) return NSZeroRect;

    [lm ensureLayoutForTextContainer:tc];
    NSUInteger textLen = self.string.length;
    NSRect caretRect = NSZeroRect;
    NSPoint origin = self.textContainerOrigin;
    CGFloat defaultLineH = MAX(20.0, [lm defaultLineHeightForFont:self.font ?: [NSFont systemFontOfSize:kMirrorBodyFontSize]]);

    if (textLen == 0) {
        caretRect = NSMakeRect(origin.x + 2.0, origin.y + 1.0, 2.2, defaultLineH);
    } else if (charIdx >= textLen) {
        NSRect extra = lm.extraLineFragmentRect;
        if (!NSIsEmptyRect(extra)) {
            caretRect = NSMakeRect(origin.x + extra.origin.x, origin.y + extra.origin.y + 1.0, 2.2, MIN(defaultLineH + 2.0, MAX(18.0, extra.size.height - 2.0)));
        } else {
            NSUInteger glyphIdx = [lm glyphIndexForCharacterAtIndex:textLen - 1];
            NSRect lineUsed = [lm lineFragmentUsedRectForGlyphAtIndex:glyphIdx effectiveRange:NULL];
            NSRect glyphRect = [lm boundingRectForGlyphRange:NSMakeRange(glyphIdx, 1) inTextContainer:tc];
            CGFloat caretX = MAX(NSMaxX(glyphRect), NSMaxX(lineUsed));
            CGFloat caretH = MIN(defaultLineH + 2.0, MAX(18.0, lineUsed.size.height - 4.0));
            caretRect = NSMakeRect(origin.x + caretX, origin.y + lineUsed.origin.y + 1.0, 2.2, caretH);
        }
    } else {
        NSUInteger glyphIdx = [lm glyphIndexForCharacterAtIndex:charIdx];
        NSRect lineUsed = [lm lineFragmentUsedRectForGlyphAtIndex:glyphIdx effectiveRange:NULL];
        NSRect glyphRect = [lm boundingRectForGlyphRange:NSMakeRange(glyphIdx, 1) inTextContainer:tc];
        CGFloat caretH = MIN(defaultLineH + 2.0, MAX(18.0, lineUsed.size.height - 4.0));
        caretRect = NSMakeRect(origin.x + glyphRect.origin.x, origin.y + lineUsed.origin.y + 1.0, 2.2, caretH);
    }

    return caretRect;
}

- (BOOL)typingMotionEnabled {
    return (self.motionStyle == InputMirrorStylePrinter || self.motionStyle == InputMirrorStyleKraft)
        && self.window.visible && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
}

- (void)playTypingMotionAtIndex:(NSUInteger)index {
    if (![self typingMotionEnabled] || self.hasMarkedText || index > self.string.length) return;
    NSRect caret = [self mirrorCaretRectAtIndex:index];
    if (!NSIntersectsRect(self.visibleRect, caret)) return;
    if (!self.typingOverlay) self.typingOverlay = [IMTypingOverlay new];
    [self.typingOverlay startAtCaret:caret inView:self style:self.motionStyle];
}

- (void)setFrameSize:(NSSize)size {
    if (!NSEqualSizes(size, self.frame.size)) [self.typingOverlay cancel];
    [super setFrameSize:size];
}

- (BOOL)needsPanelToBecomeKey { return YES; }

- (BOOL)showingMirrorPlaceholder {
    return self.string.length == 0 && !self.hasMarkedText && self.mirrorPlaceholder.length > 0;
}

- (void)applyUndoableReplacementInRange:(NSRange)range withString:(NSString *)replacement newSelection:(NSRange)newSel {
    if (![self shouldChangeTextInRange:range replacementString:replacement]) return;
    [self.textStorage replaceCharactersInRange:range withString:replacement];
    [self didChangeText];
    NSUInteger maxLen = self.string.length;
    if (newSel.location > maxLen) newSel.location = maxLen;
    if (NSMaxRange(newSel) > maxLen) newSel.length = maxLen - newSel.location;
    [self setSelectedRange:newSel];
}

- (NSRange)contentRangeForLineAtIndex:(NSUInteger)index {
    NSString *text = self.string ?: @"";
    NSUInteger safeIdx = MIN(index, text.length);
    NSRange lineRange = [text lineRangeForRange:NSMakeRange(safeIdx, 0)];
    NSUInteger contentLen = lineRange.length;
    while (contentLen > 0) {
        unichar ch = [text characterAtIndex:lineRange.location + contentLen - 1];
        if (ch == '\n' || ch == '\r') contentLen--;
        else break;
    }
    return NSMakeRange(lineRange.location, contentLen);
}

- (BOOL)handleSmartListNewline {
    NSRange sel = self.selectedRange;
    if (sel.length > 0) return NO;
    NSString *text = self.string ?: @"";
    NSRange contentRange = [self contentRangeForLineAtIndex:sel.location];
    NSString *line = [text substringWithRange:contentRange];
    IMParsedListLine *info = IMParseListLine(line);
    if (info.kind == IMListLineKindNone) return NO;

    NSUInteger col = sel.location - contentRange.location;
    if (col < info.prefixLength) return NO;

    NSString *trimmedBody = IMTrimWhitespaceAndNBSP(info.body);
    if (trimmedBody.length == 0) {
        // Empty list item: outdent one level if nested, or exit list if already top-level
        if (info.indent.length > 0) {
            NSString *newIndent = IMOutdentOneLevel(info.indent);
            NSInteger nextNum = (info.kind == IMListLineKindOrdered)
                ? IMNextOrderedNumberBeforeLine(text, contentRange.location, IMIndentColumns(newIndent))
                : 0;
            NSString *newPrefix = IMBuildListPrefix(info, newIndent, nextNum, YES);
            [self applyUndoableReplacementInRange:contentRange
                                       withString:newPrefix
                                     newSelection:NSMakeRange(contentRange.location + newPrefix.length, 0)];
        } else {
            [self applyUndoableReplacementInRange:contentRange
                                       withString:@""
                                     newSelection:NSMakeRange(contentRange.location, 0)];
        }
        return YES;
    }

    // Non-empty list item: continue list on next line with matching level/marker (and incremented number for ordered lists)
    NSInteger nextNum = (info.kind == IMListLineKindOrdered) ? (info.orderedNumber + 1) : 0;
    NSString *nextPrefix = IMBuildListPrefix(info, info.indent, nextNum, YES);
    NSString *insertion = [@"\n" stringByAppendingString:nextPrefix];
    [self applyUndoableReplacementInRange:sel
                               withString:insertion
                             newSelection:NSMakeRange(sel.location + insertion.length, 0)];
    return YES;
}

- (BOOL)handleSmartListIndent:(BOOL)isOutdent {
    NSString *text = self.string ?: @"";
    NSRange sel = self.selectedRange;
    NSRange effectiveSel = sel;
    if (effectiveSel.length > 0 && NSMaxRange(effectiveSel) > 0 &&
        [text characterAtIndex:NSMaxRange(effectiveSel) - 1] == '\n') {
        effectiveSel.length -= 1;
    }
    NSRange blockRange = [text lineRangeForRange:effectiveSel];
    NSUInteger blockEnd = NSMaxRange(blockRange);

    // Collect line content ranges in blockRange
    NSMutableArray<NSValue *> *lineRanges = [NSMutableArray array];
    BOOL hasListLine = NO;
    BOOL hasIndentedLine = NO;
    NSUInteger pos = blockRange.location;
    while (pos < blockEnd || (pos == blockEnd && blockRange.length == 0)) {
        NSRange lr = [text lineRangeForRange:NSMakeRange(pos, 0)];
        NSUInteger cLen = lr.length;
        while (cLen > 0) {
            unichar ch = [text characterAtIndex:lr.location + cLen - 1];
            if (ch == '\n' || ch == '\r') cLen--;
            else break;
        }
        NSRange cr = NSMakeRange(lr.location, cLen);
        [lineRanges addObject:[NSValue valueWithRange:cr]];
        NSString *line = [text substringWithRange:cr];
        IMParsedListLine *info = IMParseListLine(line);
        if (info.kind != IMListLineKindNone) hasListLine = YES;
        if (info.indent.length > 0) hasIndentedLine = YES;
        pos = NSMaxRange(lr);
        if (lr.length == 0) break;
    }

    if (!hasListLine && !(isOutdent && hasIndentedLine)) return NO;

    NSMutableString *rebuilt = [NSMutableString string];
    NSInteger selStartDelta = 0;
    NSInteger selEndDelta = 0;
    NSUInteger origSelStart = sel.location;
    NSUInteger origSelEnd = NSMaxRange(sel);

    NSUInteger cursor = blockRange.location;
    for (NSUInteger i = 0; i < lineRanges.count; i++) {
        NSRange cr = lineRanges[i].rangeValue;
        NSString *line = [text substringWithRange:cr];
        IMParsedListLine *info = IMParseListLine(line);
        NSString *newLine = line;
        NSInteger linePrefixDelta = 0;

        if (info.kind != IMListLineKindNone) {
            if (!isOutdent) {
                if (IMIndentColumns(info.indent) < 12) {
                    NSString *newIndent = [info.indent stringByAppendingString:@"  "];
                    NSInteger nextNum = (info.kind == IMListLineKindOrdered)
                        ? IMNextOrderedNumberBeforeLine(text, cr.location, IMIndentColumns(newIndent))
                        : 0;
                    NSString *newPrefix = IMBuildListPrefix(info, newIndent, nextNum, NO);
                    newLine = [newPrefix stringByAppendingString:info.body];
                    linePrefixDelta = (NSInteger)newPrefix.length - (NSInteger)info.prefixLength;
                }
            } else if (info.indent.length > 0) {
                NSString *newIndent = IMOutdentOneLevel(info.indent);
                NSInteger nextNum = (info.kind == IMListLineKindOrdered)
                    ? IMNextOrderedNumberBeforeLine(text, cr.location, IMIndentColumns(newIndent))
                    : 0;
                NSString *newPrefix = IMBuildListPrefix(info, newIndent, nextNum, NO);
                newLine = [newPrefix stringByAppendingString:info.body];
                linePrefixDelta = (NSInteger)newPrefix.length - (NSInteger)info.prefixLength;
            }
        } else if (!isOutdent && lineRanges.count > 1 && line.length > 0) {
            newLine = [@"  " stringByAppendingString:line];
            linePrefixDelta = 2;
        } else if (isOutdent && line.length > 0) {
            unichar first = [line characterAtIndex:0];
            if (first == '\t' || first == 0x3000) {
                newLine = [line substringFromIndex:1];
                linePrefixDelta = -1;
            } else if (first == ' ' || first == 0x00A0) {
                NSUInteger remove = (line.length >= 2 && ([line characterAtIndex:1] == ' ' || [line characterAtIndex:1] == 0x00A0)) ? 2 : 1;
                newLine = [line substringFromIndex:remove];
                linePrefixDelta = -(NSInteger)remove;
            }
        }

        if (origSelStart >= cr.location) {
            if (origSelStart <= NSMaxRange(cr)) {
                selStartDelta += linePrefixDelta;
            } else {
                selStartDelta += linePrefixDelta;
            }
        }
        if (origSelEnd >= cr.location) {
            selEndDelta += linePrefixDelta;
        }

        [rebuilt appendString:newLine];
        // Append original line ending (\n or \r\n) if present inside blockRange
        NSUInteger lineContentEnd = NSMaxRange(cr);
        NSUInteger nextLineStart = (i + 1 < lineRanges.count) ? lineRanges[i + 1].rangeValue.location : blockEnd;
        if (nextLineStart > lineContentEnd) {
            [rebuilt appendString:[text substringWithRange:NSMakeRange(lineContentEnd, nextLineStart - lineContentEnd)]];
        }
        cursor = nextLineStart;
    }
    (void)cursor;

    NSInteger newStart = MAX((NSInteger)blockRange.location, (NSInteger)origSelStart + selStartDelta);
    NSInteger newEnd = MAX(newStart, (NSInteger)origSelEnd + selEndDelta);
    NSRange nextSel = NSMakeRange((NSUInteger)newStart, (NSUInteger)(newEnd - newStart));
    if (![rebuilt isEqualToString:[text substringWithRange:blockRange]]) {
        [self applyUndoableReplacementInRange:blockRange withString:rebuilt newSelection:nextSel];
    }
    return YES;
}

- (BOOL)handleSmartListBackspace {
    NSRange sel = self.selectedRange;
    if (sel.length > 0) return NO;
    NSString *text = self.string ?: @"";
    NSRange contentRange = [self contentRangeForLineAtIndex:sel.location];
    NSString *line = [text substringWithRange:contentRange];
    IMParsedListLine *info = IMParseListLine(line);
    if (info.kind == IMListLineKindNone) return NO;

    NSUInteger col = sel.location - contentRange.location;
    if (col != info.prefixLength) return NO;

    NSRange prefixRange = NSMakeRange(contentRange.location, info.prefixLength);
    if (info.indent.length > 0) {
        // Outdent back to previous list level (preserving any body text after the cursor)
        NSString *newIndent = IMOutdentOneLevel(info.indent);
        NSInteger nextNum = (info.kind == IMListLineKindOrdered)
            ? IMNextOrderedNumberBeforeLine(text, contentRange.location, IMIndentColumns(newIndent))
            : 0;
        NSString *newPrefix = IMBuildListPrefix(info, newIndent, nextNum, NO);
        [self applyUndoableReplacementInRange:prefixRange
                                   withString:newPrefix
                                 newSelection:NSMakeRange(contentRange.location + newPrefix.length, 0)];
    } else {
        // Top-level list item: remove list prefix to exit list (preserving any body text)
        [self applyUndoableReplacementInRange:prefixRange
                                   withString:@""
                                 newSelection:NSMakeRange(contentRange.location, 0)];
    }
    return YES;
}

// Accessory apps have no Edit menu, so explicitly handle standard Cmd+A/C/V/X/Z/Shift+Z, Cmd+U attach & Cmd+/ shortcuts!
- (void)paste:(id)sender {
    if (self.performingMirrorPaste) return;
    self.performingMirrorPaste = YES;
    @try {
        [self pasteMirrorSelection:sender];
    } @finally {
        self.performingMirrorPaste = NO;
    }
}

- (void)pasteMirrorSelection:(id)sender {
    NSPasteboard *pb = NSPasteboard.generalPasteboard;
    NSArray<NSURL *> *fileURLs = IMExtractDroppedOrPastedFileURLs(pb);
    if (fileURLs.count > 0 && self.onPasteFileURLs && self.onPasteFileURLs(fileURLs)) {
        return;
    }
    NSString *plainText = [pb stringForType:NSPasteboardTypeString];
    if (plainText.length == 0 && [NSImage canInitWithPasteboard:pb] && self.onPasteImage) {
        NSImage *img = [[NSImage alloc] initWithPasteboard:pb];
        if (img && self.onPasteImage(img)) {
            return;
        }
    }
    NSString *before = [self typingMotionEnabled] ? [self.string copy] : nil;
    [super paste:sender];
    if (before && !self.typingOverlay.frameTimer) {
        NSUInteger end = IMInsertionEnd(before, self.string, self.selectedRange);
        if (end != NSNotFound) [self playTypingMotionAtIndex:end];
    }
}

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    NSPasteboard *pb = [sender draggingPasteboard];
    BOOL canAccept = (IMExtractDroppedOrPastedFileURLs(pb).count > 0) || [NSImage canInitWithPasteboard:pb];
    if (canAccept) {
        if (self.onDragHoverChanged) self.onDragHoverChanged(YES);
        return NSDragOperationCopy;
    }
    return [super draggingEntered:sender];
}

- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender {
    NSPasteboard *pb = [sender draggingPasteboard];
    if (IMExtractDroppedOrPastedFileURLs(pb).count > 0 || [NSImage canInitWithPasteboard:pb]) {
        return NSDragOperationCopy;
    }
    return [super draggingUpdated:sender];
}

- (void)draggingExited:(id<NSDraggingInfo>)sender {
    if (self.onDragHoverChanged) self.onDragHoverChanged(NO);
    [super draggingExited:sender];
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    if (self.onDragHoverChanged) self.onDragHoverChanged(NO);
    NSPasteboard *pb = [sender draggingPasteboard];
    NSArray<NSURL *> *urls = IMExtractDroppedOrPastedFileURLs(pb);
    if (urls.count > 0 && self.onPasteFileURLs && self.onPasteFileURLs(urls)) {
        return YES;
    }
    if ([NSImage canInitWithPasteboard:pb] && self.onPasteImage) {
        NSImage *img = [[NSImage alloc] initWithPasteboard:pb];
        if (img && self.onPasteImage(img)) {
            return YES;
        }
    }
    return [super performDragOperation:sender];
}

static BOOL IMInvokeShortcut(void (^callback)(void)) {
    if (!callback) return NO;
    callback();
    return YES;
}

- (BOOL)performKeyEquivalent:(NSEvent *)event {
    if (event.type == NSEventTypeKeyDown) {
        NSEventModifierFlags mods = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
        BOOL cmdOnly = (mods == NSEventModifierFlagCommand);
        BOOL cmdShift = (mods == (NSEventModifierFlagCommand | NSEventModifierFlagShift));
        NSString *key = event.charactersIgnoringModifiers.lowercaseString;
        if (cmdOnly) {
            if ([key isEqualToString:@"a"]) {
                [self selectAll:nil];
                return YES;
            }
            if ([key isEqualToString:@"c"]) {
                if (self.onSkillMenuKeyDown && self.onSkillMenuKeyDown(event)) return YES;
                [self copy:nil];
                return YES;
            }
            if ((event.keyCode == kVK_Return || event.keyCode == kVK_ANSI_KeypadEnter) &&
                !self.hasMarkedText && self.onRecoverUnverified && !event.isARepeat && self.onRecoverUnverified()) return YES;
            if ([key isEqualToString:@"v"]) {
                NSTimeInterval elapsed = event.timestamp - self.lastPasteKeyTime;
                self.lastPasteKeyTime = event.timestamp;
                if (event.isARepeat && elapsed >= 0 && elapsed <= 0.30) return YES;
                [self paste:nil];
                return YES;
            }
            if ([key isEqualToString:@"x"]) {
                [self cut:nil];
                return YES;
            }
            if (([key isEqualToString:@"u"]) && IMInvokeShortcut(self.onOpenAttachmentPickerShortcut)) return YES;
            if (([key isEqualToString:@"y"]) && IMInvokeShortcut(self.onToggleHistoryShortcut)) return YES;
            if ([key isEqualToString:@"z"]) {
                if (self.undoManager.canUndo) [self.undoManager undo];
                return YES;
            }
            if (([key isEqualToString:@"/"] || event.keyCode == kVK_ANSI_Slash) && IMInvokeShortcut(self.onNativeSlashHandoffShortcut)) return YES;
            if (([key isEqualToString:@"@"]) && IMInvokeShortcut(self.onNativeMentionHandoffShortcut)) return YES;
        } else if (cmdShift) {
            if ([key isEqualToString:@"z"]) {
                if (self.undoManager.canRedo) [self.undoManager redo];
                return YES;
            }
            if (([key isEqualToString:@"a"]) && IMInvokeShortcut(self.onOpenAttachmentPickerShortcut)) return YES;
            if (([key isEqualToString:@"h"]) && IMInvokeShortcut(self.onToggleHistoryShortcut)) return YES;
            if (([key isEqualToString:@"2"] || [key isEqualToString:@"@"] || event.keyCode == kVK_ANSI_2) && IMInvokeShortcut(self.onNativeMentionHandoffShortcut)) return YES;
        }
    }
    return [super performKeyEquivalent:event];
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }

- (NSMenu *)menuForEvent:(NSEvent *)event {
    NSMenu *base = [super menuForEvent:event];
    if (self.onBuildHistoryContextMenu) {
        NSMenu *customized = self.onBuildHistoryContextMenu(base);
        if (customized) return customized;
    }
    return base;
}

- (void)mouseDown:(NSEvent *)event {
    if (self.window && !self.window.isKeyWindow) {
        [self.window makeKeyAndOrderFront:nil];
        [self.window makeFirstResponder:self];
    }
    [super mouseDown:event];
}

- (void)setMarkedText:(id)string selectedRange:(NSRange)selectedRange replacementRange:(NSRange)replacementRange {
    [self.typingOverlay cancel];
    [super setMarkedText:string selectedRange:selectedRange replacementRange:replacementRange];
    if (self.onCompositionChanged) self.onCompositionChanged();
}

- (void)unmarkText {
    [super unmarkText];
    if (self.onCompositionChanged) self.onCompositionChanged();
}

- (void)insertText:(id)string replacementRange:(NSRange)replacementRange {
    BOOL animate = [self typingMotionEnabled];
    NSUInteger before = self.string.length;
    NSRange replaced = replacementRange;
    if (animate && replaced.location == NSNotFound) replaced = self.hasMarkedText ? self.markedRange : self.selectedRange;
    NSString *inserted = [string isKindOfClass:NSAttributedString.class] ? [string string] : string;
    self.committingComposition = self.hasMarkedText || inserted.length > 1;
    [super insertText:string replacementRange:replacementRange];
    self.committingComposition = NO;
    // AppKit has committed the edit and delivered textDidChange (including relayout).
    if (animate && inserted.length && replaced.location <= before && replaced.length <= before - replaced.location &&
        self.string.length == before - replaced.length + inserted.length &&
        [self.string compare:inserted options:NSLiteralSearch range:NSMakeRange(replaced.location, inserted.length)] == NSOrderedSame)
        [self playTypingMotionAtIndex:replaced.location + inserted.length];
}

- (void)didChangeText {
    [super didChangeText];
    [self setNeedsDisplay:YES];
    [self.enclosingScrollView.contentView setNeedsDisplay:YES];
    [self.enclosingScrollView setNeedsDisplay:YES];
    [self.window.contentView setNeedsDisplay:YES];
}

- (void)keyDown:(NSEvent *)event {
    unsigned short keyCode = event.keyCode;
    BOOL isReturn = (keyCode == kVK_Return || keyCode == kVK_ANSI_KeypadEnter);
    BOOL isTab = (keyCode == kVK_Tab);
    BOOL isDelete = (keyCode == kVK_Delete);
    BOOL isEscape = (keyCode == kVK_Escape);
    NSEventModifierFlags mods = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
    BOOL hasShift = (mods & NSEventModifierFlagShift) != 0;
    BOOL hasOtherMods = (mods & (NSEventModifierFlagCommand | NSEventModifierFlagOption | NSEventModifierFlagControl)) != 0;

    if (!self.hasMarkedText) {
        if (isReturn && mods == NSEventModifierFlagCommand && self.onRecoverUnverified &&
            (event.isARepeat || self.onRecoverUnverified())) return;
        // A held confirmation key can repeat after its popover has already closed.
        if ((isReturn || isTab) && !hasShift && !hasOtherMods && event.isARepeat) return;
        if (self.onSkillMenuKeyDown && self.onSkillMenuKeyDown(event)) return;
    }
    if (isReturn && !self.hasMarkedText) {
        if (hasShift && !hasOtherMods) {
            if ([self handleSmartListNewline]) return;
            [self insertNewlineIgnoringFieldEditor:nil];
            return;
        }
        if (!hasShift && !hasOtherMods) {
            if (self.onSubmit) self.onSubmit();
            return;
        }
    }
    if (isTab && !hasOtherMods && !self.hasMarkedText) {
        if ([self handleSmartListIndent:hasShift]) return;
    }
    if (isDelete && !hasShift && !hasOtherMods && !self.hasMarkedText) {
        if (self.onAtomicChipBackspace && self.onAtomicChipBackspace()) return;
        if ([self handleSmartListBackspace]) return;
    }
    if (isEscape && !self.hasMarkedText) {
        if (self.onCancelEdit) self.onCancelEdit();
        return;
    }
    [super keyDown:event];
}

// Codex-style vector bullets: level 0 filled dot, level 1 hollow ring, level 2+ small filled square.
- (void)drawVectorListBullets {
    NSTextStorage *storage = self.textStorage;
    NSLayoutManager *lm = self.layoutManager;
    NSTextContainer *tc = self.textContainer;
    if (!storage.length || !lm || !tc) return;
    NSPoint origin = self.textContainerOrigin;
    [storage enumerateAttribute:InputMirrorListBulletLevelAttributeName
                        inRange:NSMakeRange(0, storage.length)
                        options:0
                     usingBlock:^(id value, NSRange range, BOOL *stop) {
        if (![value isKindOfClass:NSNumber.class]) return;
        NSUInteger level = [value unsignedIntegerValue];
        NSColor *color = [storage attribute:InputMirrorListBulletColorAttributeName atIndex:range.location effectiveRange:NULL] ?: NSColor.labelColor;
        NSRange glyphRange = [lm glyphRangeForCharacterRange:range actualCharacterRange:NULL];
        NSRect r = [lm boundingRectForGlyphRange:glyphRange inTextContainer:tc];
        if (NSIsEmptyRect(r)) return;
        r.origin.x += origin.x;
        r.origin.y += origin.y;
        if (!NSIntersectsRect(r, self.visibleRect)) return;
        NSFont *font = self.font ?: [NSFont systemFontOfSize:kMirrorBodyFontSize];
        CGFloat d = (level == 0) ? 6.0 : (level == 1 ? 6.0 : 4.5);
        CGFloat cx = NSMinX(r) + MAX(d * 0.5, NSWidth(r) * 0.5);
        CGFloat cy = NSMinY(r) + NSHeight(r) * 0.5 - (font.pointSize > 0 ? 0.5 : 0);
        NSRect b = NSMakeRect(cx - d * 0.5, cy - d * 0.5, d, d);
        [color setFill];
        [color setStroke];
        if (level == 0) {
            [[NSBezierPath bezierPathWithOvalInRect:b] fill];
        } else if (level == 1) {
            NSBezierPath *ring = [NSBezierPath bezierPathWithOvalInRect:NSInsetRect(b, 0.7, 0.7)];
            ring.lineWidth = 1.4;
            [ring stroke];
        } else {
            [[NSBezierPath bezierPathWithRoundedRect:b xRadius:0.8 yRadius:0.8] fill];
        }
    }];
}

- (void)drawMentionChips {
    NSTextStorage *storage = self.textStorage;
    NSLayoutManager *lm = self.layoutManager;
    NSTextContainer *tc = self.textContainer;
    if (!storage.length || !lm || !tc) return;
    [lm ensureLayoutForTextContainer:tc];
    NSPoint origin = self.textContainerOrigin;

    [storage enumerateAttribute:InputMirrorChipColorAttributeName
                        inRange:NSMakeRange(0, storage.length)
                        options:0
                     usingBlock:^(id borderVal, NSRange charRange, BOOL *stop) {
        if (![borderVal isKindOfClass:NSColor.class] || charRange.length == 0) return;
        NSColor *borderColor = (NSColor *)borderVal;
        NSColor *fillColor = [storage attribute:InputMirrorChipFillColorAttributeName atIndex:charRange.location effectiveRange:NULL];
        if (![fillColor isKindOfClass:NSColor.class]) {
            fillColor = [borderColor colorWithAlphaComponent:0.12];
        }
        NSRange glyphRange = [lm glyphRangeForCharacterRange:charRange actualCharacterRange:NULL];
        if (glyphRange.length == 0) return;
        [lm enumerateEnclosingRectsForGlyphRange:glyphRange
                        withinSelectedGlyphRange:NSMakeRange(NSNotFound, 0)
                                 inTextContainer:tc
                                      usingBlock:^(NSRect rect, BOOL *innerStop) {
            if (NSIsEmptyRect(rect)) return;
            NSRect pill = NSMakeRect(origin.x + rect.origin.x - 2.0,
                                     origin.y + rect.origin.y + 1.0,
                                     rect.size.width + 4.0,
                                     MAX(16.0, rect.size.height - 3.0));
            if (!NSIntersectsRect(pill, self.visibleRect)) return;
            NSBezierPath *bp = [NSBezierPath bezierPathWithRoundedRect:pill xRadius:5.0 yRadius:5.0];
            [fillColor setFill];
            [bp fill];
            bp.lineWidth = 0.85;
            [borderColor setStroke];
            [bp stroke];
        }];
    }];
}

// Let AppKit reconstruct invalid regions on this transparent view and its ancestors.
// Clearing a shared drawing destination here punches holes through the card and its chips.
- (BOOL)isOpaque { return NO; }

- (void)drawRect:(NSRect)dirtyRect {
    // Paint inline mention/skill/slash chips underneath text glyphs so typography stays Retina-crisp
    [self drawMentionChips];
    [super drawRect:dirtyRect];
    [self drawVectorListBullets];

    // Draw placeholder directly inside drawRect ONLY when completely empty and not composing IME text
    if (self.showingMirrorPlaceholder) {
        NSPoint origin = self.textContainerOrigin;
        NSDictionary *attrs = @{
            NSFontAttributeName: self.font ?: [NSFont systemFontOfSize:kMirrorBodyFontSize],
            NSForegroundColorAttributeName: self.mirrorPlaceholderColor ?: NSColor.tertiaryLabelColor
        };
        [self.mirrorPlaceholder drawAtPoint:NSMakePoint(origin.x + 5.0, origin.y + 1.0) withAttributes:attrs];
    }

    if (!self.mirrorCaretVisible || !self.mirrorCaretBlinkOn || self.window.isKeyWindow) return;
    if (self.mirrorSelectionRange.length > 0) return;
    NSRect caretRect = [self mirrorCaretRectAtIndex:self.mirrorSelectionRange.location];
    NSColor *caretColor = self.mirrorCaretColor ?: PanelColor(0x2563eb, 0x60a5fa, 0.95);
    [caretColor setFill];
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:caretRect xRadius:1.1 yRadius:1.1];
    [path fill];
}

@end

#pragma mark - InputMirrorController

static NSString *const IMUnconfirmedSubmissionMessage = @"发送待确认 · 请核对原窗口，镜像内回车仅复查";

static NSString *const IMUnverifiedWriteMessage = @"填入待确认 · 回车复查原框，确认空框后可按 ⌘↩ 重新填入，或选中文字复制";
static NSString *const IMConflictingWriteMessage = @"原框待核对 · 请先核对原窗口中的内容";
static NSString *const IMOutstandingClipboardMessage = @"请核对上一次粘贴，再右键选择“恢复发送前剪贴板”，回车继续。当前草稿已保留。";
static NSString *const IMManualHandoffMessage = @"请复制镜像正文，在原输入框粘贴。若有附件，请在原框核对或添加后发送。";

@class IMDeferredPasteboardProvider;
@interface InputMirrorDraft : NSObject
@property(nonatomic) NSUInteger localRevisionID;
@property(nonatomic) BOOL unverifiedWritePending;
@property(nonatomic) BOOL explicitRecoveryAttempted;
@property(nonatomic) BOOL payloadWriteAttempted;
@property(nonatomic) BOOL didIssuePrePasteClear;
@property(nonatomic) NSUInteger writeAttemptedRevisionID;
@property(nonatomic) NSUInteger writeVerifiedRevisionID;
@property(nonatomic, copy) NSString *writeAttemptedPayload;
@property(nonatomic, copy) NSString *writeAttemptedRoute;
@property(nonatomic, copy) NSString *prePasteBaselineText;
@property(nonatomic, copy) NSString *s1ObservedNativeSnapshot;
@property(nonatomic, strong) id writeAttemptedWindow;
@property(nonatomic, strong) id writeAttemptedElement;
@property(nonatomic) pid_t writeAttemptedPID;
@property(nonatomic) NSTimeInterval writeAttemptedAt;
@property(nonatomic, copy) NSArray<InputMirrorAttachment *> *replayedAttachments;
@property(nonatomic, strong) InputMirrorAttachment *attachmentAwaitingReceipt;
@property(nonatomic, copy) NSString *attachmentReceiptBaseline;
@property(nonatomic, strong) IMDeferredPasteboardProvider *attachmentReceiptProvider;
// A dispatched payload may be acknowledged after the initial confirmation timeout.
@property(nonatomic, strong) id dispatchedElement;
@property(nonatomic, strong) id dispatchedWindow;
@property(nonatomic) pid_t dispatchedPID;
@property(nonatomic) NSTimeInterval lateAckWatchUntil;
@property(nonatomic) NSUInteger dispatchedTxSeq;
@property(nonatomic, copy) NSString *text;
@property(nonatomic, copy) NSString *contextKey;
@property(nonatomic, copy) NSString *sourceBundleID;
@property(nonatomic, copy) NSString *sourceAppName;
@property(nonatomic) BOOL hasLocalRevision;
@property(nonatomic) BOOL recoveryOnly;
@property(nonatomic, copy) NSDictionary<NSString *, NSArray<NSString *> *> *confirmedChipAliases;
@property(nonatomic) NSRange selection;
@property(nonatomic, copy) NSString *baseTargetText;
@property(nonatomic, copy) NSString *lastObservedNativeText;
@property(nonatomic, copy, nullable) NSString *historyEntryID;
@property(nonatomic, copy) NSSet<NSString *> *confirmedChips;
@property(nonatomic, copy) NSArray<InputMirrorAttachment *> *attachments;
@property(nonatomic) NSTimeInterval savedAt;
@end

@implementation InputMirrorDraft
@end

typedef NS_ENUM(NSUInteger, IMSyncPhase) {
    IMSyncFocusing, IMSyncWriting, IMSyncVerifyingWrite, IMSyncReplayingAttachments,
    IMSyncSubmitting, IMSyncConfirmingSend, IMSyncCommitted, IMSyncParkedUnconfirmed,
    IMSyncFailedNotWritten, IMSyncFailedWriteUnverified, IMSyncCancelled
};
@class IMAttachmentReplayContext, IMPasteboardLease;
@interface InputMirrorController ()
@property(nonatomic) NSUInteger localRevisionID;
@property(nonatomic) NSUInteger nextRevisionID;
@property(nonatomic, copy) NSString *localOriginMask;
@property(nonatomic) BOOL explicitWriteRecoveryRequested;
@property(nonatomic) BOOL syncReadWasPlaceholder;
@property(nonatomic) NSTimeInterval lastNativeDeleteTime;
@property(nonatomic) BOOL weakScopeContinuity;
@property(nonatomic) BOOL weakScopeContinuityLost;
@property(nonatomic, copy) NSString *cachedCandidateIdentity;
@property(nonatomic, strong) InputMirrorHistoryStore *historyStore;
@property(nonatomic, copy) NSString *dataDirectory;
@property(nonatomic) NSUInteger candidateTargetEpoch;
@property(nonatomic, strong) IMCandidateRequestGate *candidateGate;
@property(nonatomic) NSUInteger syncSessionGeneration;
@property(nonatomic, strong) IMAttachmentReplayContext *syncAttachmentContext;
@property(nonatomic, weak) IMPasteboardLease *retainedClipboardLease;
@property(nonatomic, strong, readwrite) InputMirrorPanel *panel;
@property(nonatomic, strong, readwrite) InputMirrorTextView *textView;
@property(nonatomic, strong) NSScrollView *scrollView;
@property(nonatomic, strong) NSScrollView *attachmentScrollView;
@property(nonatomic, strong) NSView *attachmentContainer;
@property(nonatomic, strong) NSVisualEffectView *glassView;
@property(nonatomic, strong) InputMirrorDropSurface *cardSurface;
@property(nonatomic, strong) NSView *dragPill;
@property(nonatomic, strong) NSView *statusDot;
@property(nonatomic, strong) NSImageView *appIconView;
@property(nonatomic, strong) NSTextField *titleLabel;
@property(nonatomic, strong) NSTextField *countLabel;
@property(nonatomic, strong) NSTextField *sendWarningLabel;
@property(nonatomic, strong) NSButton *attachButton;
@property(nonatomic, strong) NSButton *closeButton;
@property(nonatomic, strong) NSMutableArray<InputMirrorAttachment *> *pendingAttachmentList;
@property(nonatomic, assign) BOOL attachmentPickerOpen;
@property(nonatomic, assign) BOOL dragHovering;
@property(nonatomic, copy, readwrite) NSString *mirroredText;
@property(nonatomic, readwrite) NSRange mirroredSelection;
@property(nonatomic, copy, readwrite) NSString *targetAppName;
@property(nonatomic, copy, readwrite) NSString *targetBundleID;
@property(nonatomic, assign) pid_t targetPID;
@property(nonatomic, assign) AXUIElementRef targetElement;
@property(nonatomic, copy) NSString *targetDraftContextKey;
@property(nonatomic, copy) NSString *incomingDraftContextKey;
@property(nonatomic) BOOL nativeInputChanged;
@property(nonatomic, copy) NSString *nativeInputChangeContextKey;
@property(nonatomic, copy) NSString *nativeInputChangeBaselineText;
@property(nonatomic) NSTimeInterval nativeInputChangeRecordedAt;
@property(nonatomic, copy) NSString *latestLocalRevisionContextKey;
@property(nonatomic, strong) id observedDraftElement;
@property(nonatomic, strong) id observedDraftWindow;
@property(nonatomic, strong) id targetWindow;
@property(nonatomic, copy) NSString *syncStatusMessage;
@property(nonatomic) BOOL awaitingNativeMenuSelection;
@property(nonatomic) BOOL refreshDraftContext;
@property(nonatomic) BOOL draftContextUnresolved;

@property(nonatomic, copy) NSString *lastObservedNativeInputText;
@property(nonatomic, copy) NSString *lastObservedNativeInputContext;
@property(nonatomic, strong) NSMutableArray<NSDictionary *> *syncDiagnosticEvents;
@property(nonatomic, strong) NSMutableArray<NSDictionary *> *ackTraceRecords;
@property(nonatomic, strong) NSMutableArray<NSDictionary *> *txTraceRecords;
@property(nonatomic) NSUInteger syncTxSequence;
@property(nonatomic) NSUInteger txTraceSequence;
@property(nonatomic) NSUInteger ackTraceTxSeq;
@property(nonatomic, strong) IMAttachmentReplayContext *pendingTxDiagnostic;
@property(nonatomic, copy) NSString *syncCancelDiagnosticReason;
@property(nonatomic, strong) NSMutableDictionary *ackWindowDiagnostic;
@property(nonatomic) BOOL lateAckWatchWasActive;
@property(nonatomic) BOOL ackObservationEndFrame;
@property(nonatomic, copy) NSString *ackTraceSource;
@property(nonatomic) NSUInteger ackTraceAttempt;
@property(nonatomic) NSUInteger ackTraceSequence;
@property(nonatomic) NSTimeInterval ackTraceStartedAt;
@property(nonatomic, copy) NSDictionary *lastAckObservationState;
@property(nonatomic, copy) NSString *lastPassiveAckContext;
@property(nonatomic, strong) id lastPassiveAckElement;

@property(nonatomic, assign) AXUIElementRef dismissedElement;
@property(nonatomic, copy) NSString *dismissedTextSnapshot;
@property(nonatomic, copy) NSString *lastSyncedToTargetText;
@property(nonatomic, assign) AXObserverRef axObserver;
@property(nonatomic, assign) pid_t observedPID;
@property(nonatomic, copy, readwrite) NSDictionary *axNotificationDiagnostics;
@property(nonatomic, strong) NSMutableSet<NSNumber *> *manualAXPids;
@property(nonatomic, strong) NSMutableDictionary<NSString *, InputMirrorDraft *> *unsyncedDrafts;
@property(nonatomic, strong) NSMutableSet<NSString *> *confirmedChipSet;
@property(nonatomic, strong) NSMutableDictionary<NSString *, NSArray<NSString *> *> *confirmedChipAliases;
@property(nonatomic, assign, readwrite) BOOL lastNativeHandoffAutoConfirmed;
@property(nonatomic, strong) NSTimer *pollTimer;
@property(nonatomic, strong) NSTimer *caretTimer;
@property(nonatomic, strong) NSTimer *liveSyncTimer;
@property(nonatomic, strong) id globalMouseMonitor;
@property(nonatomic, strong) id globalKeyMonitor;
@property(nonatomic, assign) NSTimeInterval lastExternalReturnTime;
@property(nonatomic, assign) NSTimeInterval sendCloseCooldownUntil;
@property(nonatomic, assign) NSTimeInterval postSyncGraceUntil;
@property(nonatomic, assign) NSTimeInterval lastInputSeenTime;
@property(nonatomic, assign) BOOL suppressFrameSave;
@property(nonatomic, assign) BOOL inPreviewSample;
@property(nonatomic, assign) BOOL applyingFormattedText;
@property(nonatomic, assign) BOOL hasLocalEditsPendingSync;
@property(nonatomic, assign) BOOL suppressResignSync;
@property(nonatomic, readonly) BOOL syncInFlight;
@property(nonatomic, assign) BOOL axPollScheduled;
@property(nonatomic) NSTimeInterval observationActivityUntil;
@property(nonatomic) BOOL monitoringInput;
@property(nonatomic, assign) BOOL targetSupportsLiveAXWrite;
@property(nonatomic, assign) BOOL explicitlyDismissedUntilUserAction;
@property(nonatomic, assign) BOOL pendingRefocusFromExternalClick;
@property(nonatomic, assign, readwrite) BOOL awaitingUserClickAfterJump;
@property(nonatomic, assign, readwrite) BOOL hasUnreadArchivedDraft;
@property(nonatomic, strong) NSMutableArray<InputMirrorHistoryEntry *> *mutableHistoryEntries;
@property(nonatomic, copy, nullable) NSString *activeSessionHistoryID;
@property(nonatomic, strong, nullable) NSTimer *historySaveDebounceTimer;
@property(nonatomic, assign) NSTimeInterval lastHistoryPruneCheckTime;
@property(nonatomic, copy, readwrite) NSString *activeHistoryFilterKey;
@property(nonatomic, strong) InputMirrorQuickEntryPillView *historyQuickPill;
@property(nonatomic, strong) InputMirrorSkillMenuPanel *historyPanel;
@property(nonatomic, strong) InputMirrorEditorChrome *editorChrome;
@property(nonatomic, strong) PanelSurface *historyCard;
@property(nonatomic, strong) NSVisualEffectView *historyGlass;
@property(nonatomic, strong) NSView *historyHeaderBar;
@property(nonatomic, strong) NSView *historyHeaderDivider;
@property(nonatomic, strong) NSButton *historyCleanupButton;
@property(nonatomic, strong) NSScrollView *historyScroll;
@property(nonatomic, strong) NSView *historyListContainer;
@property(nonatomic, strong) NSTextField *historyEmptyLabel;
@property(nonatomic, strong) NSView *historyFooterDivider;
@property(nonatomic, strong) NSTextField *historyFooterHintLabel;
@property(nonatomic, strong) NSTextField *historyFooterRetentionLabel;
@property(nonatomic, strong) NSArray<InputMirrorCategoryTabView *> *historyFilterTabViews;
@property(nonatomic, strong) NSArray<InputMirrorHistoryRowView *> *historyRowViews;
@property(nonatomic, assign) NSInteger historySelectedIndex;

@property(nonatomic, strong) dispatch_queue_t candidateLoadQueue;
@property(nonatomic, assign) BOOL candidateLoadInFlight;
@property(nonatomic, copy) NSString *candidateLoadInFlightKey;
@property(nonatomic, copy) NSString *cachedWorkspaceRoot;
@property(nonatomic, copy) NSString *cachedWorkspaceAppKey;
@property(nonatomic, assign) NSTimeInterval cachedWorkspaceResolvedAt;
@property(nonatomic, copy) NSString *lastRenderedSkillMenuSignature;

@property(nonatomic, strong) InputMirrorSkillMenuPanel *skillMenuPanel;
@property(nonatomic, strong) PanelSurface *skillMenuCard;
@property(nonatomic, strong) NSVisualEffectView *skillMenuGlass;
@property(nonatomic, strong) NSView *skillMenuCategoryBar;
@property(nonatomic, strong) NSView *skillMenuCategoryDivider;
@property(nonatomic, strong) NSScrollView *skillMenuScroll;
@property(nonatomic, strong) NSView *skillMenuListContainer;
@property(nonatomic, strong) NSView *skillMenuFooterDivider;
@property(nonatomic, strong) InputMirrorSkillRowView *skillMenuFooterRow;
@property(nonatomic, strong) NSTextField *skillMenuFooterTitle;
@property(nonatomic, strong) NSTextField *skillMenuFooterHint;
@property(nonatomic, strong) NSArray<InputMirrorSkillItem *> *skillMenuItems;
@property(nonatomic, strong) NSArray<InputMirrorSkillRowView *> *skillMenuRowViews;
@property(nonatomic, strong) NSArray<InputMirrorCategoryTabView *> *skillMenuCategoryTabViews;
@property(nonatomic, copy, readwrite) NSString *activeSkillMenuCategoryKey;
@property(nonatomic, copy, readwrite) NSArray<NSString *> *availableSkillMenuCategories;
@property(nonatomic, assign) unichar lastCategoryTriggerChar;
@property(nonatomic, assign) NSInteger skillMenuSelectedIndex;
@property(nonatomic) BOOL skillMenuSelectionIsExplicit;
@property(nonatomic) BOOL hasUnmatchedActiveSkillQuery;
@property(nonatomic, copy) NSString *skillConfirmationHint;
@property(nonatomic, assign) InputMirrorSkillTrigger activeSkillTrigger;
@property(nonatomic, assign) NSUInteger dismissedSkillTriggerLocation;
@property(nonatomic, copy) NSArray<InputMirrorSkillItem *> *cachedSkills;
@property(nonatomic, copy) NSString *cachedSkillsCacheKey;
@property(nonatomic, assign) NSTimeInterval cachedSkillsLoadedAt;
@property(nonatomic, copy) NSArray<InputMirrorSkillItem *> *cachedSlashCommands;
@property(nonatomic, copy) NSString *cachedSlashCommandsFamily;
@property(nonatomic, copy) NSArray<InputMirrorSkillItem *> *cachedMentions;
@property(nonatomic, copy) NSString *cachedMentionsCacheKey;
@property(nonatomic, assign) NSTimeInterval cachedMentionsLoadedAt;
- (void)pollFocusedInput;
- (void)updateObservationSchedule;
- (void)wakeInputObservation;
- (void)invalidateCandidateContext;
- (void)cancelSyncSession;
- (void)handleFocusedWindowChange;
- (void)resetEditorBufferAfterSend;
- (void)warmCandidatesAsyncForBundleID:(NSString *)bundleID
                               appName:(NSString *)appName
                                   pid:(pid_t)pid
                                 force:(BOOL)force;
@end

static void IMAxObserverCallback(AXObserverRef observer, AXUIElementRef element, CFStringRef notification, void *refcon) {
    InputMirrorController *controller = (__bridge InputMirrorController *)refcon;
    if (!controller) return;
    if (CFEqual(notification,kAXFocusedWindowChangedNotification)) [controller handleFocusedWindowChange];
    [controller wakeInputObservation];
}

@interface IMDeferredPasteboardProvider : NSObject <NSPasteboardItemDataProvider>
@property(atomic, copy) NSDictionary<NSPasteboardType, id> *payload;
@property(nonatomic, copy) NSArray<NSPasteboardType> *advertisedTypes;
@property(atomic) NSUInteger provideCount;
@property(atomic) BOOL providedPayload;
@property(atomic) NSTimeInterval firstProvidedAt;
@property(atomic) BOOL invalidated;
@property(atomic) BOOL finished;
@end

@implementation IMDeferredPasteboardProvider
- (void)pasteboard:(NSPasteboard *)pasteboard item:(NSPasteboardItem *)item provideDataForType:(NSPasteboardType)type {
    @synchronized (self) {
        if (!self.provideCount) self.firstProvidedAt = NSProcessInfo.processInfo.systemUptime;
        self.provideCount++;
        id value = self.invalidated ? nil : self.payload[type];
        if (value) self.providedPayload = YES;
        if (!value) value = [type isEqual:NSPasteboardTypeString] ? @"" : NSData.data;
        if ([value isKindOfClass:NSString.class]) [item setString:value forType:type];
        else if ([value isKindOfClass:NSData.class]) [item setData:value forType:type];
        else [item setPropertyList:value forType:type];
    }
}
- (void)pasteboardFinishedWithDataProvider:(NSPasteboard *)pasteboard {
    @synchronized (self) {
        self.finished = YES;
        self.payload = nil;
    }
}
@end

@interface IMPasteboardLease : NSObject
@property(nonatomic, strong) NSPasteboard *pasteboard;
@property(nonatomic, copy) NSArray<NSDictionary<NSPasteboardType, NSData *> *> *originalSnapshot;
@property(nonatomic) NSInteger baselineChangeCount;
@property(nonatomic) NSInteger ownedChangeCount;
@property(nonatomic) NSUInteger issuedPasteCount;
@property(nonatomic) BOOL unsettled;
@property(nonatomic) BOOL taintedByPriorUnsettledPaste;
@property(nonatomic) BOOL hasAttachments;
@property(nonatomic) BOOL neutralizedMatchingText;
@property(nonatomic, weak) InputMirrorDraft *issuedDraft;
@property(nonatomic) NSUInteger issuedRevision;
@property(nonatomic) NSUInteger attachmentPastesIssued;
@property(nonatomic) NSUInteger targetAttachmentReceipts;
@property(nonatomic) BOOL issuedAttachmentPaste;
@property(nonatomic) BOOL targetWasAlive;
@property(nonatomic) pid_t targetPID;
@property(nonatomic, copy) NSString *draftKey;
@property(nonatomic, copy) NSString *scope;
@property(nonatomic, strong) id window;
@property(nonatomic, strong) id element;
@property(nonatomic, copy) NSString *expectedTextPayload;
@property(nonatomic, copy) NSSet *chips;
@property(nonatomic, copy) NSDictionary *chipAliases;
@property(nonatomic) NSTimeInterval lastIssuedAt;
@property(nonatomic, strong) IMDeferredPasteboardProvider *lastProvider;
@property(nonatomic, strong) IMDeferredPasteboardProvider *lastIssuedProvider;
@end
@implementation IMPasteboardLease
@end

@interface IMAttachmentReplayContext : NSObject
@property(nonatomic) NSUInteger generation;
@property(nonatomic) IMSyncPhase phase;
@property(nonatomic) NSTimeInterval startedAt;
@property(nonatomic) BOOL shouldSend;
@property(nonatomic, copy) NSString *draftKey;
@property(nonatomic, strong) id expectedWindow;
@property(nonatomic, strong) id retainedElement;
@property(nonatomic) BOOL submissionDispatched;
@property(nonatomic) NSUInteger disabledSubmitPolls;
@property(nonatomic, copy) NSString *pasteRoute;
@property(nonatomic, copy) NSString *submitRoute;
@property(nonatomic, copy) NSString *lastSyncFailureCode;
@property(nonatomic, strong) NSDictionary *submitButtonMetadata;
@property(nonatomic) BOOL didIssuePrePasteClear;
@property(nonatomic, strong) NSPasteboard *pasteboard;
@property(nonatomic, strong) IMPasteboardLease *lease;
@property(nonatomic, weak) InputMirrorController *owner;
@property(nonatomic, copy) NSArray<InputMirrorAttachment *> *attachments;
@property(nonatomic) BOOL cleaned;
@property(nonatomic, copy) BOOL (^shouldDiscardAttachment)(InputMirrorAttachment *attachment);
@property(nonatomic, copy) void (^onFailure)(NSString *message);
@property(nonatomic) BOOL deferCleanup;
@property(nonatomic, copy) NSString *prePasteText;
@property(nonatomic) BOOL pidPasteAttempted;
@property(nonatomic) BOOL menuPasteAttempted;
@property(nonatomic) BOOL focusRetryPending;
@property(nonatomic) NSUInteger focusRetryCount;
@property(nonatomic) BOOL focusResolvedLogged;
@property(nonatomic) NSUInteger txSeq;
@property(nonatomic) pid_t txPID;
@property(nonatomic, copy) NSString *txEntry;
@property(nonatomic, copy) NSString *txScope;
@property(nonatomic, copy) NSString *txOutcome;
@property(nonatomic, copy) NSString *txReadback;
@property(nonatomic, copy) NSString *txPayload;
@property(nonatomic, copy) NSString *txFocusRole;
@property(nonatomic) BOOL txCodex;
@property(nonatomic) BOOL txTargetAlive;
@property(nonatomic) BOOL txWriteVerified;
@property(nonatomic) BOOL explicitRecovery;
@property(nonatomic, copy) NSString *pasteAttemptPlan;
@property(nonatomic, strong) InputMirrorDraft *writeDraft;
@property(nonatomic) BOOL txTerminalRecorded;
@property(nonatomic, copy) NSString *txContextKey;
@property(nonatomic, copy) NSString *txPrePasteBucket;
@property(nonatomic, copy) NSString *txLocalOrigin;
@property(nonatomic, copy) NSString *txWindowCheck;
@property(nonatomic, copy) NSString *txLastAckCode;
@end
@implementation IMAttachmentReplayContext
@end
static void IMCleanupAttachmentReplay(IMAttachmentReplayContext *context);
static void IMNeutralizeClipboardLease(IMPasteboardLease *lease, BOOL leavingTarget);
static void IMForgetClipboardLease(IMPasteboardLease *lease);
static NSMutableDictionary<NSString *, IMPasteboardLease *> *IMClipboardLeases(void);
static BOOL IMClipboardLeaseCurrent(IMPasteboardLease *lease);
BOOL IMShouldIgnoreSyncReturnRepeat(NSEvent *event, NSTimeInterval elapsed) {
    NSEventModifierFlags mods=event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
    return (event.keyCode==kVK_Return || event.keyCode==kVK_ANSI_KeypadEnter) && event.isARepeat && mods==0 && elapsed>=0 && elapsed<=0.30;
}
static IMAttachmentReplayContext *IMPrepareAttachmentReplay(NSArray<InputMirrorAttachment *> *attachments) {
    IMAttachmentReplayContext *context=IMAttachmentReplayContext.new;
    context.attachments=attachments ?: @[]; return context;
}

@implementation InputMirrorController

- (instancetype)init {
    NSString *defaultDir = NSProcessInfo.processInfo.environment[@"TASK_PANEL_DATA_DIR"]
        ?: [NSHomeDirectory() stringByAppendingPathComponent:@".codex/task-manager"];
    return [self initWithDataDirectory:defaultDir];
}

- (instancetype)initWithDataDirectory:(NSString *)dataDirectory {
    if ((self = [super init])) {
        NSString *resolvedDir = dataDirectory.length
            ? dataDirectory
            : (NSProcessInfo.processInfo.environment[@"TASK_PANEL_DATA_DIR"]
               ?: [NSHomeDirectory() stringByAppendingPathComponent:@".codex/task-manager"]);
        _dataDirectory = [resolvedDir copy];
        _ackTraceStartedAt = NSProcessInfo.processInfo.systemUptime;
        _historyStoragePath = [resolvedDir stringByAppendingPathComponent:@"input-mirror-history.json"];
        _mutableHistoryEntries = [NSMutableArray array];
        _activeHistoryFilterKey = @"all";
        _historyFilterTabViews = @[];
        _historyRowViews = @[];
        _defaultsKeyPrefix = @"InputMirror";
        _style = InputMirrorStylePrinter;
        _mirroredText = @"";
        _mirroredSelection = NSMakeRange(0, 0);
        _targetAppName = @"";
        _targetBundleID = @"";
        _manualAXPids = [NSMutableSet set];
        _unsyncedDrafts = [NSMutableDictionary dictionary];
        _confirmedChipSet = [NSMutableSet set];
        _confirmedChipAliases = [NSMutableDictionary dictionary];
        _pendingAttachmentList = [NSMutableArray array];
        _skillMenuItems = @[];
        _skillMenuRowViews = @[];
        _skillMenuCategoryTabViews = @[];
        _activeSkillMenuCategoryKey = @"all";
        _availableSkillMenuCategories = @[@"all"];
        _dismissedSkillTriggerLocation = NSNotFound;
        _targetSupportsLiveAXWrite = YES;
        dispatch_queue_attr_t qAttr = dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0);
        _candidateGate = IMCandidateRequestGate.new;
        _candidateLoadQueue = dispatch_queue_create("com.campoyaeh.codex-buddy.input-mirror-candidates", qAttr);
        [self loadHistoryFromDisk];
        [self buildPanel];
        [self buildSkillMenuPanel];
        [self buildHistoryPanel];
        [self applyStyleAppearance];
        [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self selector:@selector(clipboardTargetDidTerminate:)
            name:NSWorkspaceDidTerminateApplicationNotification object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(screenParametersChanged:)
                                                     name:NSApplicationDidChangeScreenParametersNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(applicationWillTerminateFlushHistory:)
                                                     name:NSApplicationWillTerminateNotification
                                                   object:nil];
    }
    return self;
}

- (void)dealloc {
    [self stop];
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self name:NSWorkspaceDidTerminateApplicationNotification object:nil];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self clearTargetElement];
    [self clearDismissedElement];
}

- (BOOL)visible {
    return self.panel.visible;
}

- (BOOL)skillMenuVisible {
    return self.skillMenuPanel.visible;
}

- (BOOL)historyPanelVisible {
    return self.historyPanel.visible;
}

- (NSArray<NSValue *> *)visibleWindowFrames {
    NSMutableArray<NSValue *> *frames = [NSMutableArray arrayWithCapacity:3];
    if (self.panel.visible) [frames addObject:[NSValue valueWithRect:self.panel.frame]];
    if (self.skillMenuPanel.visible) [frames addObject:[NSValue valueWithRect:self.skillMenuPanel.frame]];
    if (self.historyPanel.visible) [frames addObject:[NSValue valueWithRect:self.historyPanel.frame]];
    return frames;
}

- (NSView *)historyQuickEntryView {
    return self.historyQuickPill;
}

- (NSArray<InputMirrorHistoryEntry *> *)historyEntries {
    return [self.mutableHistoryEntries copy] ?: @[];
}

- (NSUInteger)visibleSkillMenuRowCount {
    return self.skillMenuRowViews.count;
}

- (BOOL)explicitlyDismissed {
    return self.explicitlyDismissedUntilUserAction;
}

- (BOOL)syncInFlight {
    return self.syncAttachmentContext && !self.syncAttachmentContext.cleaned &&
        self.syncAttachmentContext.phase < IMSyncCommitted;
}

- (void)finalizeSyncTransaction:(IMAttachmentReplayContext *)context phase:(IMSyncPhase)phase {
    if (!context || context.cleaned) return;
    if (phase == IMSyncCancelled || [context.txOutcome isEqual:@"FAIL_FOCUS_UNRESOLVED"] ||
        [context.txOutcome isEqual:@"FAIL_WINDOW_MISMATCH"])
        IMNeutralizeClipboardLease(context.lease, YES);
    context.phase = phase;
    IMCleanupAttachmentReplay(context);
    if (context != self.syncAttachmentContext) return;
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    self.postSyncGraceUntil = phase == IMSyncCommitted ? now + 0.55 : 0;
    self.sendCloseCooldownUntil = self.postSyncGraceUntil;
    [self updateObservationSchedule];
    NSString *outcome = context.txOutcome ?: (phase == IMSyncCommitted ?
        ([context.txEntry isEqual:@"native_handoff"] ? @"COMMITTED_HANDOFF" : context.shouldSend ? @"COMMITTED_SEND_ACKED" : @"COMMITTED_WRITE_ONLY") :
        phase == IMSyncParkedUnconfirmed ? @"PARKED_UNCONFIRMED" : phase == IMSyncCancelled ? @"CANCELLED_STOP" : @"FAIL_WRITE_UNVERIFIED");
    [self recordTxTerminal:context outcome:outcome];
}

- (BOOL)isSyncCurrentlyInFlight {
    if (!self.syncInFlight) return NO;
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (self.syncAttachmentContext.startedAt > 0 && (now - self.syncAttachmentContext.startedAt) > 5.0) {
        [self cancelSyncSessionForDiagnosticReason:@"CANCELLED_TIMEOUT_5S"];
        return NO;
    }
    return YES;
}

- (void)discardActiveMarkedTextIfNeeded {
    if (!self.textView) return;
    if (self.textView.hasMarkedText) {
        [self.textView.inputContext discardMarkedText];
        [self.textView unmarkText];
    }
}

- (BOOL)hasUnsyncedEdits {
    return self.hasLocalEditsPendingSync || self.pendingAttachmentList.count > 0 || [self pendingSubmissionForCurrentPayload] != nil;
}

- (void)recordSyncDiagnostic:(NSString *)event value:(NSInteger)value {
    if(!self.syncDiagnosticEvents)self.syncDiagnosticEvents=NSMutableArray.new;
    IMDraftScopeStrength strength=IMDraftScopeStrengthForKey(self.targetDraftContextKey);
    NSTimeInterval elapsed=self.syncAttachmentContext.startedAt>0 ? (NSProcessInfo.processInfo.systemUptime-self.syncAttachmentContext.startedAt)*1000:0;
    [self.syncDiagnosticEvents addObject:@{@"stage":event,@"event":event,@"value":@(value),@"time":@(NSDate.date.timeIntervalSince1970),
        @"elapsed_ms":@(MAX(0,elapsed)),@"scope_strength":strength==IMDraftScopeStrong?@"strong":strength==IMDraftScopeMedium?@"medium":@"weak",
        @"scope_hash":@(self.targetDraftContextKey.hash),@"local_len":@(self.textView.string.length),@"local_length":@(self.textView.string.length),
        @"readback_len":@([event isEqual:@"write-verified"]?value:0),@"chip_count":@(self.confirmedChipSet.count),
        @"paste_route":self.syncAttachmentContext.pasteRoute ?: @"none",@"submit_route":self.syncAttachmentContext.submitRoute ?: @"none",@"disabled_polls":@(self.syncAttachmentContext.disabledSubmitPolls),
        @"ax_button_count":self.syncAttachmentContext.submitButtonMetadata[@"ax_button_count"] ?: @0,@"ax_button_enabled":self.syncAttachmentContext.submitButtonMetadata[@"ax_button_enabled"] ?: @NO,
        @"failure_code":self.syncAttachmentContext.lastSyncFailureCode ?: @"none",@"pending":@(self.hasLocalEditsPendingSync)}];
    while(self.syncDiagnosticEvents.count>50)[self.syncDiagnosticEvents removeObjectAtIndex:0];
}
- (NSDictionary *)syncDiagnostics {
    return @{@"target_bundle":self.targetBundleID ?: @"",@"has_context":@(self.targetDraftContextKey.length>0),
        @"sync_in_flight":@(self.syncInFlight),@"awaiting_native_menu":@(self.awaitingNativeMenuSelection),
        @"draft_count":@(self.unsyncedDrafts.count),@"events":[self.syncDiagnosticEvents copy] ?: @[]};
}

// Diagnostic contexts never drive the transport state machine or contain exported payloads.
- (IMAttachmentReplayContext *)newTxDiagnosticForEntry:(NSString *)entry {
    IMAttachmentReplayContext *trace = IMAttachmentReplayContext.new;
    trace.txSeq = self.syncTxSequence = MIN((NSUInteger)1000000, self.syncTxSequence + 1);
    trace.txEntry = entry;
    trace.txPID = self.targetPID;
    trace.txScope = IMAXAckScopeName(self.targetDraftContextKey);
    trace.txCodex = [IMSkillAppFamilyKey(self.targetBundleID, self.targetAppName) isEqual:@"codex"];
    trace.txReadback = @"not_read";
    trace.txContextKey = self.targetDraftContextKey;
    trace.txLocalOrigin = self.localOriginMask;
    trace.txPayload = [self.textView.string copy];
    trace.draftKey = [self currentDraftKey];
    trace.retainedElement = self.targetElement ? (__bridge id)self.targetElement : nil;
    if (trace.retainedElement && self.targetPID > 0) {
        AXError error = kAXErrorSuccess;
        trace.txTargetAlive = [[self submissionAXReader] isEditable:trace.retainedElement error:&error] && IMAxErrorIsAllowedMissing(error);
    }
    return trace;
}
- (void)beginTxDiagnosticEntry:(NSString *)entry {
    self.pendingTxDiagnostic = [self newTxDiagnosticForEntry:entry];
}
- (void)recordTxDiagnosticRecord:(NSDictionary *)record {
    NSDictionary *safe = IMAXTxSanitize(record);
    if (!safe[@"tx_outcome"] || !safe[@"tx_entry"]) return;
    if (!self.txTraceRecords) self.txTraceRecords = NSMutableArray.new;
    NSMutableDictionary *frame = safe.mutableCopy;
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (!self.ackTraceStartedAt) self.ackTraceStartedAt = now;
    frame[@"seq"] = @(++self.txTraceSequence);
    frame[@"uptime_ms"] = @((unsigned long long)(MAX(0, now - self.ackTraceStartedAt) * 1000));
    [self.txTraceRecords addObject:IMAXTxSanitize(frame)];
    while (self.txTraceRecords.count > 24) [self.txTraceRecords removeObjectAtIndex:0];
    [self persistAckDiagnosticRecords];
    self.sendWarningLabel.toolTip = [self latestAckDiagnosticSummary];
}
- (NSDictionary *)txDiagnosticSnapshot:(IMAttachmentReplayContext *)context outcome:(NSString *)outcome settle:(BOOL)settle {
    NSString *role = @"none";
    if (context.txPID > 0) {
        IMAXSubmissionReader *reader = [self submissionAXReader];
        AXError error = kAXErrorSuccess;
        id focus = [reader focusedElementForPID:context.txPID error:&error];
        id raw = focus && IMAxErrorIsAllowedMissing(error) ? [reader attribute:kAXRoleAttribute ofElement:focus error:&error] : nil;
        if (IMAxErrorIsAllowedMissing(error) && [raw isKindOfClass:NSString.class])
            role = @{@"AXTextArea": @"editable", @"AXTextField": @"editable", @"AXWebArea": @"web_area", @"AXWindow": @"window", @"AXButton": @"button", @"AXGroup": @"group"}[raw] ?: @"other";
        context.txFocusRole = role;
    } else role = context.txFocusRole ?: @"none";
    BOOL originalAlive = NO;
    if (settle && context.retainedElement) {
        AXError error = kAXErrorSuccess;
        IMAXSubmissionReader *reader = [self submissionAXReader];
        reader.submittedText = context.txPayload; reader.codexComposer = context.txCodex; reader.ackDiagnostic = nil;
        originalAlive = [reader isEditable:context.retainedElement error:&error] && IMAxErrorIsAllowedMissing(error);
        id target = context.retainedElement;
        if (!originalAlive) {
            target = nil;
            BOOL sameScope = context.txPID == self.targetPID && context.expectedWindow &&
                [context.expectedWindow isEqual:self.targetWindow] && [context.txContextKey isEqual:self.targetDraftContextKey];
            if (sameScope && IMDraftScopeStrengthForKey(context.txContextKey) != IMDraftScopeWeak &&
                [self syncWindowMatches:context.expectedWindow pid:context.txPID]) {
                target = IMAXResolveSubmissionReadbackInput(context.txPID, context.retainedElement, context.expectedWindow,
                    context.txContextKey, self.cachedWorkspaceRoot, NO, reader);
            }
        }
        id value = target ? [reader attribute:kAXValueAttribute ofElement:target error:&error] : nil;
        if (error != kAXErrorSuccess || ![value isKindOfClass:NSString.class]) context.txReadback = @"ax_error";
        else {
            [self noteTxReadback:value error:error payload:context.txPayload context:context];
            if (self.retainedClipboardLease && context.txPID == self.targetPID &&
                [context.expectedWindow isEqual:self.targetWindow] && [context.txContextKey isEqual:self.targetDraftContextKey] &&
                [self syncWindowMatches:context.expectedWindow pid:context.txPID])
                [self settleClipboardText:value pid:context.txPID window:context.expectedWindow element:target
                    scope:context.txContextKey key:context.draftKey];
            if (![(NSString *)value length] || IMIsKnownComposerPlaceholder(value)) {
                AXError structureError = kAXErrorSuccess;
                BOOL blocked = [reader hasBlockingContent:target error:&structureError];
                if (!IMAxErrorIsAllowedMissing(structureError)) context.txReadback = @"ax_error";
                else if (blocked) context.txReadback = @"other_nonempty";
            }
        }
    }
    NSString *paste = @{@"existing-match": @"existing_match", @"ax-value": @"ax_value", @"pid-paste": @"pid_paste", @"menu-paste": @"menu_paste", @"keystroke-handoff": @"keystroke_handoff"}[context.pasteRoute ?: @""] ?: @"none";
    if ([context.txEntry isEqual:@"native_handoff"] && ![paste isEqual:@"ax_value"]) paste = @"keystroke_handoff";
    NSString *submit = @{@"axpress-primary": @"axpress_primary", @"axpress-queue": @"axpress_queue", @"pid-return": @"pid_return"}[context.submitRoute ?: @""] ?: @"none";
    BOOL lock = NSProcessInfo.processInfo.systemUptime < self.sendCloseCooldownUntil ||
        (self.dismissedElement && context.retainedElement && CFEqual(self.dismissedElement, (__bridge CFTypeRef)context.retainedElement));
    NSMutableDictionary *snapshot = [@{@"tx_seq": @(context.txSeq), @"tx_entry": settle ? @"tx_settle_300ms" : context.txEntry ?: @"sync_and_send",
        @"tx_outcome": outcome, @"codex_family": @(context.txCodex), @"scope_strength": context.txScope ?: @"weak",
        @"target_alive_at_start": @(context.txTargetAlive), @"focus_retries": @(MIN(3, context.focusRetryCount)),
        @"paste_attempt_plan": context.pasteAttemptPlan ?: @"none",
        @"focus_role_at_end": role, @"paste_route": paste, @"submit_route": submit,
        @"write_verified": @(context.txWriteVerified), @"submit_dispatched": @(context.submissionDispatched),
        @"readback_bucket_at_end": context.txReadback ?: @"not_read", @"panel_visible_at_end": @(self.panel.visible),
        @"panel_key_at_end": @(self.panel.isKeyWindow), @"dismissed_lock_active": @(lock),
        @"draft_retained": @(self.unsyncedDrafts[context.draftKey ?: @""] != nil),
        @"local_origin_mask": context.txLocalOrigin ?: @"none",
        @"pre_paste_bucket": context.txPrePasteBucket ?: @"not_read",
        @"last_ack_reject_code": context.txLastAckCode ?: @"none",
        @"submit_fallback_reason": context.submitButtonMetadata[@"submit_fallback_reason"] ?: @"none"} mutableCopy];
    if (context.txWindowCheck) snapshot[@"window_check_code"] = context.txWindowCheck;
    if (settle) snapshot[@"settle_target_alive"] = @(originalAlive);
    return snapshot;
}
- (void)recordTxTerminal:(IMAttachmentReplayContext *)context outcome:(NSString *)outcome {
    if (!context.txSeq || context.txTerminalRecorded) return;
    context.txTerminalRecorded = YES;
    [self recordTxDiagnosticRecord:[self txDiagnosticSnapshot:context outcome:outcome settle:NO]];
    if (![outcome hasPrefix:@"FAIL_"] && ![outcome hasPrefix:@"CANCELLED_"] && ![outcome isEqual:@"PARKED_UNCONFIRMED"]) return;
    __weak InputMirrorController *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.30 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        InputMirrorController *owner = weakSelf;
        if (owner) [owner recordTxDiagnosticRecord:[owner txDiagnosticSnapshot:context outcome:@"SETTLE_SNAPSHOT" settle:YES]];
    });
}
- (void)recordEarlyTxOutcome:(NSString *)outcome {
    [self recordTxTerminal:self.pendingTxDiagnostic outcome:outcome];
    self.pendingTxDiagnostic = nil;
}
- (void)cancelSyncSessionForDiagnosticReason:(NSString *)reason {
    NSString *previous = self.syncCancelDiagnosticReason;
    self.syncCancelDiagnosticReason = reason;
    [self cancelSyncSession];
    self.syncCancelDiagnosticReason = previous;
}
- (void)noteTxReadback:(NSString *)value error:(AXError)error payload:(NSString *)payload context:(IMAttachmentReplayContext *)context {
    context.txReadback = error != kAXErrorSuccess ? @"ax_error" : !value.length ? @"empty" :
        IMNativeChipTextMatches(payload, value, self.confirmedChipSet, self.confirmedChipAliases) ? @"eq_payload" :
        IMIsKnownComposerPlaceholder(value) ? @"placeholder" : @"other_nonempty";
}

// Independent zero-content recorder: never serialize syncDiagnostics (it contains identities/lengths).
- (NSMutableDictionary *)newAckDiagnosticForDraft:(InputMirrorDraft *)draft source:(NSString *)source {
    return [@{@"trigger_source": source ?: @"late_poll", @"tx_seq": @(self.ackTraceTxSeq ?: draft.dispatchedTxSeq), @"attempt": @(MIN(20, self.ackTraceAttempt)),
        @"scope_strength": IMAXAckScopeName(draft.contextKey ?: self.targetDraftContextKey),
        @"weak_continuity": @(self.weakScopeContinuity), @"weak_continuity_lost": @(self.weakScopeContinuityLost),
        @"codex_family": @([IMSkillAppFamilyKey(draft.sourceBundleID ?: self.targetBundleID, draft.sourceAppName ?: self.targetAppName) isEqual:@"codex"]),
        @"panel_is_key": @(self.panel.isKeyWindow), @"poll_timer_active": @(self.pollTimer.isValid),
        @"ax_notif_count": @(MIN(4, [self.axNotificationDiagnostics[@"supported_count"] unsignedIntegerValue])),
        @"readback_shape": @"not_reached", @"blocking_reason": @"none"} mutableCopy];
}
- (void)persistAckDiagnosticRecords {
    if (!self.dataDirectory.length) return;
    NSData *data = [NSJSONSerialization dataWithJSONObject:@{@"records": self.ackTraceRecords ?: @[], @"tx_records": self.txTraceRecords ?: @[]} options:0 error:NULL];
    if (!data) return;
    [NSFileManager.defaultManager createDirectoryAtPath:self.dataDirectory withIntermediateDirectories:YES
        attributes:@{NSFilePosixPermissions: @0700} error:NULL];
    NSString *pattern = [self.dataDirectory stringByAppendingPathComponent:@".input-mirror-ack.XXXXXX"];
    char *temporary = strdup(pattern.fileSystemRepresentation);
    int fd = mkstemp(temporary);
    if (fd < 0) { free(temporary); return; }
    BOOL complete = fchmod(fd, 0600) == 0;
    const unsigned char *bytes = data.bytes;
    NSUInteger remaining = data.length;
    while (complete && remaining) {
        ssize_t written = write(fd, bytes, remaining);
        if (written <= 0) { complete = NO; break; }
        bytes += written;
        remaining -= (NSUInteger)written;
    }
    if (complete && fsync(fd) != 0) complete = NO;
    close(fd);
    NSString *path = [self.dataDirectory stringByAppendingPathComponent:@"input-mirror-ack-diagnostics.json"];
    if (!complete || rename(temporary, path.fileSystemRepresentation) != 0) unlink(temporary);
    free(temporary);
}
- (void)recordAckDiagnostic:(NSDictionary *)record {
    if (!record) return;
    NSMutableDictionary *safe = [IMAXAckSanitize(record) mutableCopy];
    for (IMAttachmentReplayContext *context in @[self.syncAttachmentContext ?: IMAttachmentReplayContext.new, self.pendingTxDiagnostic ?: IMAttachmentReplayContext.new]) {
        if (!context.txSeq || context.txSeq != [safe[@"tx_seq"] unsignedIntegerValue]) continue;
        context.txLastAckCode = safe[@"reject_code"];
        if ([safe[@"ax_error"] integerValue] != 0) context.txReadback = @"ax_error";
        else if ([safe[@"reject_code"] isEqual:@"ACK_CONSUMED_OK"])
            context.txReadback = [safe[@"value_shape"] isEqual:@"known_composer_placeholder"] || [safe[@"value_shape"] isEqual:@"eq_ax_placeholder"] ? @"placeholder" : @"empty";
        else if ([safe[@"reject_code"] isEqual:@"R_BLOCKING_CHILD_VALUE"]) context.txReadback = @"other_nonempty";
    }
    if (!safe[@"trigger_source"]) return;
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (!self.ackTraceStartedAt) self.ackTraceStartedAt = now;
    safe[@"seq"] = @(++self.ackTraceSequence);
    safe[@"uptime_ms"] = @((unsigned long long)(MAX(0, now - self.ackTraceStartedAt) * 1000));
    if (!self.ackTraceRecords) self.ackTraceRecords = NSMutableArray.new;
    [self.ackTraceRecords addObject:IMAXAckSanitize(safe)];
    while (self.ackTraceRecords.count > 32) [self.ackTraceRecords removeObjectAtIndex:0];
    [self persistAckDiagnosticRecords];
    self.sendWarningLabel.toolTip = [self latestAckDiagnosticSummary];
}
- (NSString *)latestAckDiagnosticSummary {
    NSString *ack = nil;
    for (NSDictionary *record in self.ackTraceRecords.reverseObjectEnumerator) {
        ack = IMAXAckSummary(record);
        if (ack) break;
    }
    NSString *tx = IMAXTxSummary(self.txTraceRecords.lastObject);
    return ack || tx ? [NSString stringWithFormat:@"%@ | %@", ack ?: @"ACK:none", tx ?: @"TX:none"] : nil;
}
- (void)recordAckObservationState {
    BOOL ending = self.ackObservationEndFrame;
    self.ackObservationEndFrame = NO;
    if (!self.ackTraceRecords.count || (![self pendingSubmissionForCurrentPayload] && !ending)) {
        self.lastAckObservationState = nil;
        return;
    }
    NSDictionary *state = @{@"panel_is_key": @(self.panel.isKeyWindow), @"poll_timer_active": @(self.pollTimer.isValid)};
    if ([state isEqual:self.lastAckObservationState]) return;
    self.lastAckObservationState = state;
    NSMutableDictionary *record = [self.ackTraceRecords.lastObject mutableCopy];
    [record addEntriesFromDictionary:state];
    record[@"trigger_source"] = @"schedule_state";
    [self recordAckDiagnostic:record];
}
- (void)contextCopyAckDiagnostic:(id)sender {
    NSString *summary = [self latestAckDiagnosticSummary];
    if (!summary.length) return;
    NSPasteboard *board = [self syncPasteboard];
    IMForgetClipboardLease(IMClipboardLeases()[board.name]);
    [board clearContents];
    [board setString:summary forType:NSPasteboardTypeString];
}
- (BOOL)ackElementWasConsumed:(id)candidate submitted:(NSString *)submitted codex:(BOOL)codex reader:(IMAXSubmissionReader *)reader {
    if (!IMTrimMeaningfulInputText(submitted).length) {
        IMAXAckReject(reader.ackDiagnostic, @"R_EMPTY_SUBMITTED_TEXT", kAXErrorSuccess);
        return NO;
    }
    reader.submittedText = submitted;
    reader.codexComposer = codex;
    IMAXSubmissionEmptyState *state = [reader emptyStateForElement:candidate];
    NSString *shape = IMAXAckValueShape(state.rawValue, state.rawCharacterCount, state.rawPlaceholder, submitted);
    reader.ackDiagnostic[@"value_shape"] = IMAXAckRefineValueShape(reader, candidate, state.rawValue, shape);
    reader.ackDiagnostic[@"count_bucket"] = IMAXAckCountBucket(state.rawCharacterCount);
    if (!state.consumed || !IMAxErrorIsAllowedMissing(state.axError)) {
        IMAXAckReject(reader.ackDiagnostic, state.rejectCode, state.axError);
        return NO;
    }
    AXError structureError = kAXErrorSuccess;
    BOOL blocked = [reader hasBlockingContent:candidate error:&structureError];
    if (blocked || !IMAxErrorIsAllowedMissing(structureError)) {
        NSString *reason = reader.ackDiagnostic[@"blocking_reason"];
        NSString *code = !IMAxErrorIsAllowedMissing(structureError) ? @"R_BLOCKING_AX_OR_BUDGET" :
            [reason hasPrefix:@"role_"] ? @"R_BLOCKING_CHILD_ROLE" : @"R_BLOCKING_CHILD_VALUE";
        IMAXAckReject(reader.ackDiagnostic, code, structureError);
        return NO;
    }
    AXError textError = kAXErrorSuccess;
    NSString *readback = [reader textForElement:candidate error:&textError];
    BOOL object = readback && [readback rangeOfString:@"\uFFFC"].location != NSNotFound;
    reader.ackDiagnostic[@"readback_shape"] = !readback ? @"nil" : object ? @"fffc" :
        !readback.length ? @"empty" : [readback isEqual:@"\n"] ? @"single_lf" : @"nonempty";
    if (!readback || !IMAxErrorIsAllowedMissing(textError)) {
        IMAXAckReject(reader.ackDiagnostic, @"R_TEXT_READER_AX_ERROR", textError);
        return NO;
    }
    if (object || IMTrimMeaningfulInputText(readback).length) {
        IMAXAckReject(reader.ackDiagnostic, @"R_TEXT_READER_UNCONSUMED", textError);
        return NO;
    }
    IMAXAckReject(reader.ackDiagnostic, @"ACK_CONSUMED_OK", kAXErrorSuccess);
    return YES;
}
- (void)probeEmptyAckElement:(id)element context:(NSString *)context pid:(pid_t)pid bundleID:(NSString *)bundle appName:(NSString *)name {
    if (!element || !context.length || self.syncInFlight || self.previewMode) return;
    if ([self.lastPassiveAckElement isEqual:element] && [self.lastPassiveAckContext isEqual:context]) return;
    self.lastPassiveAckElement = element;
    self.lastPassiveAckContext = context;
    IMAXSubmissionReader *reader = [self submissionAXReader];
    reader.ackDiagnostic = [self newAckDiagnosticForDraft:nil source:@"passive_empty_focus_probe"];
    reader.ackDiagnostic[@"scope_strength"] = IMAXAckScopeName(context);
    BOOL codex = [IMSkillAppFamilyKey(bundle, name) isEqual:@"codex"];
    reader.ackDiagnostic[@"codex_family"] = @(codex);
    AXError contextError = kAXErrorSuccess;
    NSString *observed = [reader contextForElement:element pid:pid workspace:self.cachedWorkspaceRoot error:&contextError];
    reader.ackDiagnostic[@"new_scope_strength"] = observed.length ? IMAXAckScopeName(observed) : @"none";
    reader.ackDiagnostic[@"same_context"] = @([observed isEqual:context]);
    // A fixed synthetic nonempty token exercises the exact tuple/content policy; never send it.
    (void)[self ackElementWasConsumed:element submitted:@"[ACK-PROBE]" codex:codex reader:reader];
    if (!IMAxErrorIsAllowedMissing(contextError)) IMAXAckReject(reader.ackDiagnostic, @"R_ALIVE_CONTEXT_AX_ERROR", contextError);
    [self recordAckDiagnostic:reader.ackDiagnostic];
}

- (NSSet<NSString *> *)confirmedChipTokens {
    return [self.confirmedChipSet copy] ?: [NSSet set];
}

- (NSArray<InputMirrorAttachment *> *)pendingAttachments {
    return [self.pendingAttachmentList copy] ?: @[];
}

#pragma mark - Unsynced Draft Protection

static const NSTimeInterval kMirrorDraftTTL = 7200.0;

static NSString *IMTrimMeaningfulInputText(NSString *raw) {
    if (!raw.length) return @"";
    static NSCharacterSet *ignoredSet = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableCharacterSet *set = [NSMutableCharacterSet whitespaceAndNewlineCharacterSet];
        [set addCharactersInString:@"\u00A0\u3000\u200B\u200C\u200D\u2060\uFEFF\uFFFC"];
        ignoredSet = [set copy];
    });
    return [raw stringByTrimmingCharactersInSet:ignoredSet];
}

static BOOL IMHasMeaningfulDraftText(NSString *raw) {
    NSString *trimmed = IMTrimMeaningfulInputText(raw);
    if (!trimmed.length) return NO;
    if ([trimmed isEqualToString:@"@"] || [trimmed isEqualToString:@"/"] || [trimmed isEqualToString:@"$"]) {
        return NO;
    }
    return YES;
}

- (NSString *)draftKeyForBundleID:(NSString *)bundleID appName:(NSString *)appName pid:(pid_t)pid {
    NSString *ident = bundleID.length ? bundleID.lowercaseString : (appName.lowercaseString ?: @"");
    if (!ident.length) return @"";
    if (pid > 0) {
        return [NSString stringWithFormat:@"%@:%d", ident, (int)pid];
    }
    return ident;
}

- (NSString *)draftKeyForBundleID:(NSString *)bundleID appName:(NSString *)appName pid:(pid_t)pid contextKey:(NSString *)contextKey {
    NSString *base=[self draftKeyForBundleID:bundleID appName:appName pid:pid];
    if (IMDraftScopeStrengthForKey(contextKey)==IMDraftScopeStrong) return contextKey;
    if (!base.length || !contextKey.length) return base;
    return [base stringByAppendingFormat:@"|context:%lu:%@",(unsigned long)contextKey.length,contextKey];
}

- (NSString *)currentDraftKey {
    return [self draftKeyForBundleID:self.targetBundleID appName:self.targetAppName pid:self.targetPID contextKey:self.targetDraftContextKey];
}

- (InputMirrorDraft *)pendingSubmissionForCurrentPayload {
    NSString *key = [self currentDraftKey];
    InputMirrorDraft *draft = key.length ? self.unsyncedDrafts[key] : nil;
    if (!draft.dispatchedElement || ![draft.text isEqualToString:self.textView.string] ||
        ![draft.attachments isEqualToArray:self.pendingAttachmentList ?: @[]]) return nil;
    return draft;
}

- (void)saveCurrentDraftIfNeeded {
    if (self.inPreviewSample) return;
    NSString *key = [self currentDraftKey];
    if (!key.length) return;
    NSString *text = self.textView.string ?: @"";
    if ([self pendingSubmissionForCurrentPayload]) return;
    NSString *meaningful = IMTrimMeaningfulInputText(text);
    NSString *base = self.lastSyncedToTargetText ?: @"";
    BOOL ownsLocalRevision=self.targetDraftContextKey.length && [self.latestLocalRevisionContextKey isEqualToString:self.targetDraftContextKey];
    BOOL hasTextDiff = self.hasLocalEditsPendingSync && (meaningful.length > 0 || ownsLocalRevision) && ![text isEqualToString:base];
    BOOL hasAttachments = self.pendingAttachmentList.count > 0;
    // A verified live write may later be rolled back by the client's editor remount.
    // Retain locally authored recovery text until send/clear, separately from pending sync.
    InputMirrorDraft *previous = self.unsyncedDrafts[key];
    BOOL ownsWrite = previous.unverifiedWritePending || previous.writeVerifiedRevisionID != 0;
    if (!ownsWrite && !hasTextDiff && !hasAttachments && !ownsLocalRevision && !(self.syncInFlight && self.syncAttachmentContext.submissionDispatched)) {
        if ((meaningful.length == 0 || [text isEqualToString:base]) && !hasAttachments) {
            [self.unsyncedDrafts removeObjectForKey:key];
        }
        return;
    }
    InputMirrorDraft *draft = previous && !previous.dispatchedElement ? previous : InputMirrorDraft.new;
    if (!self.localRevisionID) self.localRevisionID = ++self.nextRevisionID;
    draft.localRevisionID = self.localRevisionID;
    if (draft.writeVerifiedRevisionID && (![draft.text isEqual:text] || draft.localRevisionID != draft.writeVerifiedRevisionID))
        draft.writeVerifiedRevisionID = 0;
    draft.text = [text copy];
    draft.contextKey = self.targetDraftContextKey ?: @"";
    draft.sourceBundleID = self.targetBundleID ?: @"";
    draft.sourceAppName = self.targetAppName ?: @"";
    draft.hasLocalRevision = ownsLocalRevision;
    draft.recoveryOnly = !hasTextDiff && !hasAttachments;
    draft.confirmedChipAliases = [self.confirmedChipAliases copy] ?: @{};
    draft.selection = self.textView.selectedRange;
    draft.baseTargetText = base;
    draft.lastObservedNativeText=[self.lastObservedNativeInputContext isEqual:self.targetDraftContextKey] ? self.lastObservedNativeInputText : base;
    draft.historyEntryID = self.activeSessionHistoryID;
    draft.confirmedChips = [self.confirmedChipSet copy];
    draft.attachments = [self.pendingAttachmentList copy];
    draft.savedAt = NSProcessInfo.processInfo.systemUptime;
    self.unsyncedDrafts[key] = draft;
}

- (void)clearDraftForKey:(NSString *)key {
    if (key.length) {
        [self.unsyncedDrafts removeObjectForKey:key];
    }
}

- (void)clearNativeInputChangeTracking {
    self.nativeInputChanged=NO;
    self.nativeInputChangeContextKey=nil;
    self.nativeInputChangeBaselineText=nil;
    self.nativeInputChangeRecordedAt=0;
}

- (void)noteNativeInputChange {
    // Capture the last observed native value, not the newer mirror text. Multiple key events
    // before the next AX response share that baseline instead of moving it underneath the response.
    BOOL samePending=self.nativeInputChanged && self.nativeInputChangeBaselineText!=nil &&
        [self.nativeInputChangeContextKey isEqualToString:self.targetDraftContextKey];
    if (!samePending) {
        self.nativeInputChangeContextKey=[self.targetDraftContextKey copy];
        self.nativeInputChangeBaselineText=[self.lastObservedNativeInputContext isEqualToString:self.targetDraftContextKey]
            ? (self.lastObservedNativeInputText ?: @"") : ([self.lastSyncedToTargetText copy] ?: @"");
    }
    self.nativeInputChanged=YES;
    self.nativeInputChangeRecordedAt=NSProcessInfo.processInfo.systemUptime;
    if (self.lateAckWatchWasActive) [self updateObservationSchedule];
}

- (void)archiveUnsentDraft:(InputMirrorDraft *)draft {
    if (!IMHasMeaningfulDraftText(draft.text)) return;
    InputMirrorHistoryEntry *archived=[self recordHistoryText:draft.text
        appName:draft.sourceAppName.length ? draft.sourceAppName : self.targetAppName
        bundleID:draft.sourceBundleID.length ? draft.sourceBundleID : self.targetBundleID
        wasSent:NO timestamp:NSDate.date.timeIntervalSince1970];
    if (archived && !archived.wasSent) {
        self.hasUnreadArchivedDraft=YES;
        [self refreshHistoryQuickPillAppearance];
    }
}

// A real keystroke can precede an unrelated queued paste. Preserve both editors' contents
// while the target's value is a repeated copy of our outstanding payload.
static BOOL IMIsUnverifiedPayloadEcho(NSString *value, NSString *payload) {
    if (IMContainsOnlyRepeatedCopies(value, payload)) return YES;
    if ([value hasSuffix:@"\n"]) value = [value substringToIndex:value.length - 1];
    if (IMContainsOnlyRepeatedCopies(value, payload)) return YES;
    if (![payload hasSuffix:@"\n"]) return NO;
    return IMContainsOnlyRepeatedCopies(value, [payload substringToIndex:payload.length - 1]);
}

- (InputMirrorDraft * _Nullable)validDraftForKey:(NSString *)key currentTargetText:(NSString *)targetText {
    if (!key.length) return nil;
    InputMirrorDraft *draft = self.unsyncedDrafts[key];
    if (!draft) return nil;
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    NSString *meaningfulDraft = IMTrimMeaningfulInputText(draft.text);
    if ((now - draft.savedAt) > kMirrorDraftTTL || (meaningfulDraft.length == 0 && draft.attachments.count == 0 && !draft.hasLocalRevision)) {
        [self.unsyncedDrafts removeObjectForKey:key];
        return nil;
    }
    NSString *safeTarget = targetText ?: @"";
    if (!draft.dispatchedElement && (draft.unverifiedWritePending || draft.writeVerifiedRevisionID)) {
        id window = self.observedDraftElement ? self.observedDraftWindow : self.targetWindow;
        id element = self.observedDraftElement ?: (__bridge id)self.targetElement;
        if (draft.writeAttemptedPID != self.targetPID || ![draft.writeAttemptedWindow isEqual:window] ||
            (IMDraftScopeStrengthForKey(draft.contextKey) == IMDraftScopeWeak &&
             ![draft.writeAttemptedElement isEqual:element])) return nil;
        BOOL exact = IMNativeChipTextMatches(draft.text, safeTarget, draft.confirmedChips, draft.confirmedChipAliases);
        [self settleClipboardText:safeTarget pid:self.targetPID window:window element:element scope:draft.contextKey key:key];
        BOOL editedHere = self.nativeInputChanged && [self.nativeInputChangeContextKey isEqual:draft.contextKey] &&
            self.nativeInputChangeRecordedAt > draft.writeAttemptedAt &&
            self.nativeInputChangeBaselineText && ![self.nativeInputChangeBaselineText isEqual:safeTarget];
        if (exact) {
            draft.unverifiedWritePending = NO;
            draft.writeVerifiedRevisionID = draft.localRevisionID;
        } else if (editedHere && !safeTarget.length && self.lastNativeDeleteTime > draft.writeAttemptedAt) {
            [self neutralizeClipboardAfterNativeEvent:self.nativeInputChangeRecordedAt pid:self.targetPID window:window
                element:element scope:draft.contextKey key:key];
            draft.unverifiedWritePending = NO;
            draft.payloadWriteAttempted = NO;
            draft.didIssuePrePasteClear = NO;
            draft.writeVerifiedRevisionID = 0;
            draft.explicitRecoveryAttempted = NO;
        } else if (editedHere && safeTarget.length &&
                   !(draft.unverifiedWritePending && IMIsUnverifiedPayloadEcho(safeTarget, draft.writeAttemptedPayload))) {
            [self neutralizeClipboardAfterNativeEvent:self.nativeInputChangeRecordedAt pid:self.targetPID window:window
                element:element scope:draft.contextKey key:key];
            [self archiveUnsentDraft:draft];
            [self.unsyncedDrafts removeObjectForKey:key];
            return nil;
        }
        draft.s1ObservedNativeSnapshot = safeTarget;
        return draft;
    }
    if (draft.dispatchedElement && (!self.nativeInputChanged || [draft.text isEqualToString:safeTarget]) &&
        (IMDraftScopeStrengthForKey(draft.contextKey) != IMDraftScopeWeak || self.weakScopeContinuity ||
         !draft.contextKey.length)) return draft;
    if ([safeTarget isEqualToString:draft.text] && draft.attachments.count == 0) {
        if (draft.contextKey.length && draft.hasLocalRevision) return draft;
        [self.unsyncedDrafts removeObjectForKey:key];
        return nil;
    }
    if (draft.contextKey.length) {
        // AX remounts and delayed native values are observations, not evidence of a human edit.
        // Only an input event in this same context can supersede a newer local draft.
        BOOL nativeEdit=self.nativeInputChanged && [key isEqualToString:[self currentDraftKey]];
        IMDraftScopeStrength strength=IMDraftScopeStrengthForKey(draft.contextKey);
        BOOL sameBaseline=IMNormalizedSyncTextMatches(draft.baseTargetText ?: @"",safeTarget,NSSet.set,@{}) ||
            IMNormalizedSyncTextMatches(draft.lastObservedNativeText ?: @"",safeTarget,NSSet.set,@{});
        BOOL safeScope=strength==IMDraftScopeStrong ||
            (strength==IMDraftScopeMedium && (!IMTrimMeaningfulInputText(safeTarget).length || sameBaseline)) ||
            (strength==IMDraftScopeWeak && (self.weakScopeContinuity || (IMTrimMeaningfulInputText(safeTarget).length && sameBaseline)));
        if (!nativeEdit && safeScope) return draft;
        [self archiveUnsentDraft:draft];
        [self.unsyncedDrafts removeObjectForKey:key];
        return nil;
    }
    // Compatibility for callers that do not provide a window/conversation context.
    if (IMTrimMeaningfulInputText(safeTarget).length == 0 || [safeTarget isEqualToString:(draft.baseTargetText ?: @"")] || draft.attachments.count > 0) return draft;
    [self archiveUnsentDraft:draft];
    [self.unsyncedDrafts removeObjectForKey:key];
    return nil;
}

- (NSString * _Nullable)savedDraftTextForBundleID:(NSString *)bundleID appName:(NSString *)appName pid:(pid_t)pid {
    NSString *base = [self draftKeyForBundleID:bundleID appName:appName pid:pid];
    if (!base.length) return nil;
    NSString *currentBase=[self draftKeyForBundleID:self.targetBundleID appName:self.targetAppName pid:self.targetPID];
    NSString *key=[base isEqualToString:currentBase] ? [self currentDraftKey] : base;
    InputMirrorDraft *draft = self.unsyncedDrafts[key];
    return draft ? draft.text : nil;
}

- (void)setStyle:(InputMirrorStyle)style {
    style = IMResolvedMirrorStyle(style);
    if (_style != style) [self.textView.typingOverlay cancel];
    self.textView.motionStyle = style;
    _style = style;
    [self applyStyleAppearance];
    if (!self.textView.hasMarkedText) {
        [self applyFormattedText:self.textView.string ?: @""
                       selection:self.panel.isKeyWindow ? self.textView.selectedRange : self.mirroredSelection
             showMirrorSelection:!self.panel.isKeyWindow
                   replaceString:NO];
        if (self.visible) [self adjustHeightToFitContentAnimated:NO];
    }
    if (self.skillMenuVisible) [self refreshSkillMenuAfterCandidateLoad];
}

#pragma mark - Style Palette

- (NSColor *)currentTextColor { return IMMirrorColor(IMPaletteForStyle(self.style)->text); }
- (NSColor *)currentAccentColor { return IMMirrorColor(IMPaletteForStyle(self.style)->accent); }
- (NSColor *)currentMutedColor { return IMMirrorColor(IMPaletteForStyle(self.style)->muted); }
- (NSColor *)currentCodeBgColor { return IMMirrorColor(IMPaletteForStyle(self.style)->code); }
- (NSFont *)currentBodyFont { return IMMirrorBodyFont(self.style, kMirrorBodyFontSize); }

- (void)applyStyleAppearance {
    if (!self.cardSurface) return;
    IMStyleMirrorSurface(self.cardSurface, self.glassView, self.style);
    self.dragPill.layer.backgroundColor = [[self currentMutedColor] colorWithAlphaComponent:0.4].CGColor;
    NSColor *headerMuted = (self.style == InputMirrorStyleGlass) ? NSColor.secondaryLabelColor : [self currentMutedColor];
    self.editorChrome.style = self.style;
    [self.editorChrome setNeedsDisplay:YES];
    self.statusDot.hidden = NO;
    self.appIconView.contentTintColor = headerMuted;
    self.titleLabel.font = IMMirrorTitleFont(self.style);
    self.titleLabel.textColor = [self currentTextColor];
    self.countLabel.textColor = headerMuted;
    self.attachButton.contentTintColor = self.pendingAttachmentList.count > 0 ? [self currentAccentColor] : headerMuted;
    self.closeButton.contentTintColor = headerMuted;
    if (self.dragHovering) {
        self.cardSurface.outlineColor = [self currentAccentColor];
        self.cardSurface.layer.borderWidth = 1.8;
    }
    self.textView.mirrorPlaceholder = @"在这里输入，回车发送 · Shift+Enter 换行";
    self.textView.mirrorPlaceholderColor = (self.style == InputMirrorStyleGlass) ? NSColor.tertiaryLabelColor : [self currentMutedColor];
    if (!self.textView.hasMarkedText) {
        self.textView.font = [self currentBodyFont];
        self.textView.textColor = [self currentTextColor];
    }
    self.textView.insertionPointColor = [self currentAccentColor];
    self.textView.mirrorCaretColor = [self currentAccentColor];
    self.statusDot.layer.backgroundColor = [self currentAccentColor].CGColor;
    [self rebuildAttachmentStripUI];
    [self refreshHistoryQuickPillAppearance];
    [self applyHistoryPanelStyle];
    [self.cardSurface setNeedsDisplay:YES];
    [self.textView setNeedsDisplay:YES];
    [self updateHeaderSummaryLabelForText:self.textView.string];
    [self applySkillMenuStyle];
}

- (void)setDragHoverState:(BOOL)hovering {
    if (self.dragHovering == hovering) return;
    self.dragHovering = hovering;
    [self applyStyleAppearance];
}

- (void)updateHeaderSummaryLabelForText:(NSString *)text {
    NSString *message = self.hasUnmatchedActiveSkillQuery ? @"无匹配 · Esc 退出选词" : (self.skillConfirmationHint ?: self.syncStatusMessage);
    NSString *base = text.length ? InputMirrorSummaryText(text) : @"就绪";
    NSColor *muted = self.style == InputMirrorStyleGlass ? NSColor.secondaryLabelColor : [self currentMutedColor];
    NSColor *statusColor = muted;
    BOOL uncertainWrite = [message isEqual:IMUnverifiedWriteMessage] || [message isEqual:IMConflictingWriteMessage];
    BOOL previousPaste = [message isEqual:IMOutstandingClipboardMessage];
    BOOL manualHandoff = [message isEqual:IMManualHandoffMessage];
    BOOL showWarning = uncertainWrite || previousPaste || manualHandoff || [message isEqualToString:IMUnconfirmedSubmissionMessage];
    if (showWarning) self.sendWarningLabel.stringValue = [@"⚠ " stringByAppendingString:message];
    if (uncertainWrite) base = [message isEqual:IMUnverifiedWriteMessage] ? @"! 填入待确认" : @"! 原框待核对";
    if (previousPaste) base = @"! 核对上次粘贴";
    if (manualHandoff) base = @"! 请在原框填入";
    if (showWarning) {
        statusColor = PanelIsDark(self.cardSurface.effectiveAppearance)
            ? [NSColor colorWithSRGBRed:1 green:0.77 blue:0.32 alpha:1]
            : [NSColor colorWithSRGBRed:0.49 green:0.24 blue:0.02 alpha:1];
    } else if ([message containsString:@"确认发送"] || [message hasPrefix:@"正在"]) {
        base = [message containsString:@"填入原输入框"] ? @"… 正在填入" : @"… 正在确认发送";
        statusColor = [self currentAccentColor];
    } else if ([message containsString:@"保留"]) {
        NSString *reason = [message componentsSeparatedByString:@"，"].firstObject;
        reason = [reason componentsSeparatedByString:@"·"].lastObject;
        base = [@"! " stringByAppendingString:[reason stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]];
    } else if (message.length) {
        base = [message containsString:@"历史可恢复"] ? @"↗ 已交接 · 历史可恢复" : message;
    } else if (text.length) {
        base = [@"编辑 · " stringByAppendingString:base];
    }
    self.sendWarningLabel.textColor = statusColor;
    if (self.sendWarningLabel && self.sendWarningLabel.hidden == showWarning) {
        self.sendWarningLabel.hidden = !showWarning;
        [self adjustHeightToFitContentAnimated:NO];
    }
    self.countLabel.textColor = showWarning ? muted : statusColor;
    self.countLabel.toolTip = message.length ? message : nil;
    [self.countLabel setAccessibilityLabel:message.length ? message : base];
    if (self.pendingAttachmentList.count > 0 && !self.syncStatusMessage.length) {
        self.countLabel.stringValue = [NSString stringWithFormat:@"📎%lu · %@", (unsigned long)self.pendingAttachmentList.count, base];
    } else {
        self.countLabel.stringValue = base;
    }
    NSColor *headerMuted = (self.style == InputMirrorStyleGlass) ? NSColor.secondaryLabelColor : [self currentMutedColor];
    self.attachButton.contentTintColor = self.pendingAttachmentList.count > 0 ? [self currentAccentColor] : headerMuted;
}

- (CGFloat)sendWarningHeight {
    if (!self.sendWarningLabel || self.sendWarningLabel.hidden) return 0;
    const IMMirrorPalette *palette = IMPaletteForStyle(self.style);
    CGFloat width = MAX(60, NSWidth(self.cardSurface.bounds) - palette->leftInset - palette->rightInset);
    NSSize size = [self.sendWarningLabel.cell cellSizeForBounds:NSMakeRect(0, 0, width, CGFLOAT_MAX)];
    return ceil(size.height) + 12;
}

- (CGFloat)editorBottomInset {
    if (!self.historyQuickPill || self.historyQuickPill.hidden) return kMirrorBottomPadding;
    return MAX(kMirrorBottomPadding, NSMaxY(self.historyQuickPill.frame) + 4.0);
}

- (BOOL)selectionStartIsVisible {
    NSRect caret = [self.textView mirrorCaretRectAtIndex:self.textView.selectedRange.location];
    NSRect viewport = self.scrollView.contentView.documentVisibleRect;
    return !NSIsEmptyRect(caret) && NSMinY(caret) >= NSMinY(viewport) && NSMaxY(caret) <= NSMaxY(viewport);
}

- (void)layoutMirrorContentSubviews {
    if (!self.panel || !self.cardSurface || !self.scrollView) return;
    NSRect bounds = self.cardSurface.bounds;
    BOOL hasAtt = (self.pendingAttachmentList.count > 0);
    CGFloat attH = hasAtt ? kMirrorAttachmentBarHeight : 0.0;
    CGFloat warningH = [self sendWarningHeight];
    CGFloat bodyTop = NSHeight(bounds) - kMirrorHeaderHeight - warningH;
    const IMMirrorPalette *palette = IMPaletteForStyle(self.style);
    CGFloat leading = palette->leftInset;
    CGFloat contentWidth = MAX(60, NSWidth(bounds) - leading - palette->rightInset);
    if (warningH > 0) {
        self.sendWarningLabel.frame = NSMakeRect(leading, bodyTop + 5, contentWidth, warningH - 10);
    }
    self.attachmentScrollView.hidden = !hasAtt;
    if (hasAtt) {
        self.attachmentScrollView.frame = NSMakeRect(leading, bodyTop - attH, contentWidth, attH - 2.0);
    }
    [self layoutHistoryQuickPill];
    CGFloat bottom = [self editorBottomInset];
    CGFloat scrollH = MAX(1.0, bodyTop - attH - bottom);
    NSRect frame = NSMakeRect(leading, bottom, contentWidth, scrollH);
    if (NSEqualRects(frame, self.scrollView.frame)) return;

    NSRect viewport = self.scrollView.contentView.documentVisibleRect;
    BOOL followingEnd = self.textView.selectedRange.location == self.textView.string.length &&
        NSMaxY(viewport) >= NSMaxY(self.textView.bounds) - 1.0;
    BOOL keepSelectionVisible = followingEnd || [self selectionStartIsVisible];
    self.scrollView.frame = frame;
    self.textView.minSize = NSMakeSize(0.0, scrollH);
    if (keepSelectionVisible && ![self selectionStartIsVisible]) {
        [self.textView scrollRangeToVisible:self.textView.selectedRange];
    }
}

- (void)rebuildAttachmentStripUI {
    if (!self.attachmentContainer || !self.attachmentScrollView) return;
    for (NSView *sub in [self.attachmentContainer.subviews copy]) {
        [sub removeFromSuperview];
    }
    NSUInteger count = self.pendingAttachmentList.count;
    [self layoutMirrorContentSubviews];
    if (count == 0) return;

    NSColor *textColor = [self currentTextColor];
    NSColor *mutedColor = (self.style == InputMirrorStyleGlass) ? NSColor.secondaryLabelColor : [self currentMutedColor];
    NSColor *accentColor = [self currentAccentColor];
    NSColor *pillFill = [[self currentCodeBgColor] colorWithAlphaComponent:0.88];
    NSColor *pillBorder = [accentColor colorWithAlphaComponent:0.28];

    __weak InputMirrorController *weakSelf = self;
    CGFloat x = 0.0;
    for (NSUInteger i = 0; i < count; i++) {
        InputMirrorAttachment *att = self.pendingAttachmentList[i];
        NSFont *measureFont = [NSFont systemFontOfSize:11.5 weight:NSFontWeightMedium];
        CGFloat nameW = ceil([att.displayName sizeWithAttributes:@{NSFontAttributeName: measureFont}].width);
        CGFloat subW = ceil([att.sizeLabel sizeWithAttributes:@{NSFontAttributeName: [NSFont systemFontOfSize:9.5]}].width);
        CGFloat pillW = MIN(196.0, MAX(118.0, MAX(nameW, subW) + 68.0));

        InputMirrorAttachmentPillView *pill = [[InputMirrorAttachmentPillView alloc] initWithFrame:NSMakeRect(x, 3.0, pillW, 38.0)];
        pill.attachment = att;
        pill.fillColor = pillFill;
        pill.borderColor = pillBorder;
        pill.textColor = textColor;
        pill.mutedColor = mutedColor;
        pill.toolTip = att.fileURL.path ?: att.displayName;
        NSUInteger idxCopy = i;
        pill.onRemove = ^{
            [weakSelf removeAttachmentAtIndex:idxCopy];
        };
        [self.attachmentContainer addSubview:pill];
        x += pillW + 6.0;
    }

    NSButton *addMore = [NSButton buttonWithTitle:@"+" target:self action:@selector(openAttachmentPicker:)];
    addMore.bordered = NO;
    addMore.wantsLayer = YES;
    addMore.layer.cornerRadius = 9.0;
    addMore.layer.backgroundColor = [pillFill colorWithAlphaComponent:0.65].CGColor;
    addMore.layer.borderWidth = 0.85;
    addMore.layer.borderColor = [mutedColor colorWithAlphaComponent:0.25].CGColor;
    addMore.font = [NSFont systemFontOfSize:15.0 weight:NSFontWeightMedium];
    addMore.contentTintColor = accentColor;
    addMore.toolTip = @"继续添加图片或文件附件（⌘U）";
    addMore.frame = NSMakeRect(x, 3.0, 32.0, 38.0);
    [self.attachmentContainer addSubview:addMore];
    x += 34.0;

    self.attachmentContainer.frame = NSMakeRect(0, 0, MAX(x, NSWidth(self.attachmentScrollView.bounds)), 44.0);
}

- (BOOL)appendAttachmentObject:(InputMirrorAttachment *)att {
    if (!att || !att.fileURL) return NO;
    NSString *stdPath = att.fileURL.URLByStandardizingPath.path;
    if (stdPath.length > 0) {
        for (InputMirrorAttachment *existing in self.pendingAttachmentList) {
            if ([existing.fileURL.URLByStandardizingPath.path isEqualToString:stdPath]) {
                return YES;
            }
        }
    }
    self.localRevisionID = ++self.nextRevisionID;
    [self.pendingAttachmentList addObject:att];
    [self refreshAttachmentsUpdatingLayout:YES];
    return YES;
}

- (BOOL)addAttachmentFromFileURL:(NSURL *)fileURL {
    InputMirrorAttachment *att = IMCreateAttachmentFromFileURL(fileURL, NO);
    return [self appendAttachmentObject:att];
}

- (BOOL)addAttachmentFromImage:(NSImage *)image suggestedName:(NSString *)suggestedName {
    InputMirrorAttachment *att = IMCreateAttachmentFromClipboardImage(image, suggestedName);
    return [self appendAttachmentObject:att];
}

- (void)removeAttachmentAtIndex:(NSUInteger)index {
    if (index >= self.pendingAttachmentList.count) return;
    InputMirrorAttachment *removed = self.pendingAttachmentList[index];
    if (removed.isTemporaryFile && removed.fileURL.isFileURL) {
        [NSFileManager.defaultManager removeItemAtURL:removed.fileURL error:NULL];
    }
    self.localRevisionID = ++self.nextRevisionID;
    [self.pendingAttachmentList removeObjectAtIndex:index];
    [self refreshAttachmentsUpdatingLayout:YES];
}

- (void)refreshAttachmentsUpdatingLayout:(BOOL)updateLayout {
    if (self.lateAckWatchWasActive) [self updateObservationSchedule];
    [self updateHeaderSummaryLabelForText:self.textView.string ?: @""];
    [self rebuildAttachmentStripUI];
    if (updateLayout) {
        [self adjustHeightToFitContentAnimated:self.panel.visible && !self.previewMode];
        [self saveCurrentDraftIfNeeded];
    }
}

- (void)clearAttachmentsUpdatingLayout:(BOOL)updateLayout {
    [self.pendingAttachmentList removeAllObjects];
    [self refreshAttachmentsUpdatingLayout:updateLayout];
}

- (void)clearAttachments {
    NSArray *discarded=[self.pendingAttachmentList copy];
    [self clearAttachmentsUpdatingLayout:YES];
    IMCleanupAttachmentReplay([self attachmentContextForAttachments:discarded]);
}

- (void)openAttachmentPicker:(id)sender {
    if (self.attachmentPickerOpen) return;
    self.attachmentPickerOpen = YES;
    if (self.lateAckWatchWasActive) [self updateObservationSchedule];
    self.suppressResignSync = YES;
    [NSApp activateIgnoringOtherApps:YES];

    NSOpenPanel *picker = [NSOpenPanel openPanel];
    picker.canChooseFiles = YES;
    picker.canChooseDirectories = NO;
    picker.allowsMultipleSelection = YES;
    picker.title = @"添加附件到镜像输入";
    picker.prompt = @"添加附件";
    picker.message = @"可多选图片、PDF、文档或代码文件，回车发送时将自动同步粘贴至目标应用";

    NSModalResponse resp = [picker runModal];
    self.attachmentPickerOpen = NO;
    self.suppressResignSync = NO;

    if (resp == NSModalResponseOK) {
        for (NSURL *url in picker.URLs) {
            [self addAttachmentFromFileURL:url];
        }
    }
    if (self.panel.visible && !self.previewMode) {
        [self.panel makeKeyAndOrderFront:nil];
        [self.panel makeFirstResponder:self.textView];
    }
}

#pragma mark - Minimalist UI Construction

static id IMCreateMirrorWindow(Class type, NSRect frame, BOOL resizable) {
    NSWindowStyleMask style = NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel;
    if (resizable) style |= NSWindowStyleMaskResizable;
    NSPanel *panel = [[type alloc] initWithContentRect:frame styleMask:style backing:NSBackingStoreBuffered defer:NO];
    panel.level = NSFloatingWindowLevel + (resizable ? 0 : 1);
    panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary;
    panel.backgroundColor = NSColor.clearColor;
    panel.opaque = NO;
    panel.hasShadow = YES;
    panel.hidesOnDeactivate = NO;
    panel.releasedWhenClosed = NO;
    return panel;
}

static NSTextField *IMCreateLabel(NSView *parent, NSString *text, NSFont *font, NSRect frame, NSAutoresizingMaskOptions mask) {
    NSTextField *label = [NSTextField labelWithString:text];
    label.font = font;
    label.frame = frame;
    label.autoresizingMask = mask;
    [parent addSubview:label];

    return label;
}

static NSView *IMCreateLayeredView(NSView *parent, NSRect frame, NSAutoresizingMaskOptions mask, CGFloat radius) {
    NSView *view = [[NSView alloc] initWithFrame:frame];
    view.autoresizingMask = mask;
    view.wantsLayer = YES;
    view.layer.cornerRadius = radius;
    [parent addSubview:view];
    return view;
}

static NSScrollView *IMCreateScrollView(NSView *parent, NSRect frame, NSAutoresizingMaskOptions mask, BOOL vertical) {
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:frame];
    scroll.autoresizingMask = mask;
    scroll.hasVerticalScroller = vertical;
    scroll.hasHorizontalScroller = NO;
    scroll.autohidesScrollers = vertical;
    scroll.drawsBackground = NO;
    scroll.borderType = NSNoBorder;
    [parent addSubview:scroll];
    return scroll;
}

- (void)buildPanel {
    NSRect frame = [self loadRestoredFrame];
    self.panel = IMCreateMirrorWindow(InputMirrorPanel.class, frame, YES);
    self.panel.delegate = self;
    self.panel.becomesKeyOnlyIfNeeded = YES;
    self.panel.movableByWindowBackground = YES;
    self.panel.minSize = NSMakeSize(kMirrorMinWidth, kMirrorMinHeight);
    self.panel.maxSize = NSMakeSize(1200.0, kMirrorMaxHeight);

    InputMirrorDropSurface *card = [[InputMirrorDropSurface alloc] initWithFrame:NSMakeRect(0, 0, NSWidth(frame), NSHeight(frame))];
    card.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    card.wantsLayer = YES;
    card.layer.cornerRadius = 18.0;
    card.layer.borderWidth = 1.0;
    card.layer.masksToBounds = YES;
    __weak InputMirrorController *weakCardSelf = self;
    card.onDragHoverChanged = ^(BOOL hovering) {
        [weakCardSelf setDragHoverState:hovering];
    };
    card.onReceiveFileURLs = ^BOOL(NSArray<NSURL *> *urls) {
        BOOL any = NO;
        for (NSURL *u in urls) {
            if ([weakCardSelf addAttachmentFromFileURL:u]) any = YES;
        }
        return any;
    };
    card.onReceiveImage = ^BOOL(NSImage *image) {
        return [weakCardSelf addAttachmentFromImage:image suggestedName:nil];
    };
    self.panel.contentView = card;
    self.cardSurface = card;

    // Frosted glass backdrop (used by Glass style)
    NSVisualEffectView *glass = [[NSVisualEffectView alloc] initWithFrame:card.bounds];
    glass.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    glass.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    glass.state = NSVisualEffectStateActive;
    glass.material = NSVisualEffectMaterialHUDWindow;
    [card addSubview:glass];
    self.glassView = glass;

    self.editorChrome = [[InputMirrorEditorChrome alloc] initWithFrame:card.bounds];
    self.editorChrome.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [card addSubview:self.editorChrome];

    // Header: status dot + app icon + subtle app name + centered drag pill + minimal close
    NSView *header = [[NSView alloc] initWithFrame:NSMakeRect(0, NSHeight(frame) - kMirrorHeaderHeight, NSWidth(frame), kMirrorHeaderHeight)];
    header.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    [card addSubview:header];

    NSView *pill = IMCreateLayeredView(header, NSMakeRect(floor((NSWidth(frame) - 34.0) * 0.5), kMirrorHeaderHeight - 9.0, 34.0, 3.5),
        NSViewMinXMargin | NSViewMaxXMargin, 1.75);
    self.dragPill = pill;

    NSView *dot = IMCreateLayeredView(header, NSMakeRect(18, 12, 7, 7),
        NSViewNotSizable, 3.5);
    self.statusDot = dot;

    NSImageView *iconView = [[NSImageView alloc] initWithFrame:NSMakeRect(31, 8, 16, 16)];
    iconView.imageScaling = NSImageScaleProportionallyUpOrDown;
    [header addSubview:iconView];
    self.appIconView = iconView;

    NSTextField *title = IMCreateLabel(header, @"镜像输入", [NSFont systemFontOfSize:12.5 weight:NSFontWeightMedium],
        NSMakeRect(53, 7, MAX(80.0, NSWidth(frame) - 280.0), 18), NSViewWidthSizable);
    title.lineBreakMode = NSLineBreakByTruncatingTail;

    self.titleLabel = title;

    NSTextField *count = IMCreateLabel(header, @"0 字 · 1 行", [NSFont monospacedDigitSystemFontOfSize:11.5 weight:NSFontWeightMedium],
        NSMakeRect(NSWidth(frame) - 222, 7, 154, 18), NSViewMinXMargin);
    count.alignment = NSTextAlignmentRight;
    count.drawsBackground = NO;
    count.bezeled = NO;
    count.backgroundColor = NSColor.clearColor;
    count.wantsLayer = YES;
    count.layer.backgroundColor = NSColor.clearColor.CGColor;

    self.countLabel = count;

    NSButton *attachBtn = [[NSButton alloc] initWithFrame:NSMakeRect(NSWidth(frame) - 64, 4, 26, 26)];
    attachBtn.bordered = NO;
    attachBtn.target = self;
    attachBtn.action = @selector(openAttachmentPicker:);
    attachBtn.autoresizingMask = NSViewMinXMargin;
    attachBtn.toolTip = @"上传图片或文件附件（⌘U · 支持拖拽与 ⌘V 粘贴截图）";
    NSImage *clipImg = [NSImage imageWithSystemSymbolName:@"paperclip" accessibilityDescription:@"上传附件"];
    if (clipImg) {
        NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:13.5 weight:NSFontWeightMedium];
        attachBtn.image = [clipImg imageWithSymbolConfiguration:cfg] ?: clipImg;
        attachBtn.imagePosition = NSImageOnly;
    } else {
        attachBtn.title = @"📎";
    }
    [header addSubview:attachBtn];
    self.attachButton = attachBtn;

    NSButton *closeBtn = [NSButton buttonWithTitle:@"×" target:self action:@selector(handleCloseButton:)];
    closeBtn.bordered = NO;
    closeBtn.font = [NSFont systemFontOfSize:16.5 weight:NSFontWeightRegular];
    closeBtn.frame = NSMakeRect(NSWidth(frame) - 36, 4, 26, 26);
    closeBtn.autoresizingMask = NSViewMinXMargin;
    closeBtn.toolTip = @"收起（再次点击输入框恢复）";
    [header addSubview:closeBtn];
    self.closeButton = closeBtn;

    NSTextField *warning = [NSTextField wrappingLabelWithString:[@"⚠ " stringByAppendingString:IMUnconfirmedSubmissionMessage]];
    warning.font = [NSFont systemFontOfSize:12.5 weight:NSFontWeightSemibold];
    warning.hidden = YES;
    [card addSubview:warning];
    self.sendWarningLabel = warning;

    // Horizontal attachment thumbnail strip (shown dynamically when attachments are staged)
    NSScrollView *attScroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(14, NSHeight(frame) - kMirrorHeaderHeight - kMirrorAttachmentBarHeight, NSWidth(frame) - 28, kMirrorAttachmentBarHeight - 2)];
    attScroll.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    attScroll.hasHorizontalScroller = NO;
    attScroll.hasVerticalScroller = NO;
    attScroll.drawsBackground = NO;
    attScroll.borderType = NSNoBorder;
    attScroll.hidden = YES;
    NSView *attContainer = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, NSWidth(attScroll.bounds), 44.0)];
    attScroll.documentView = attContainer;
    [card addSubview:attScroll];
    self.attachmentScrollView = attScroll;
    self.attachmentContainer = attContainer;

    // The controller sizes the viewport after capturing its scroll position.
    NSRect scrollFrame = NSMakeRect(14, kMirrorBottomPadding, NSWidth(frame) - 28, NSHeight(frame) - kMirrorHeaderHeight - kMirrorBottomPadding);
    NSScrollView *scroll = IMCreateScrollView(card, scrollFrame, NSViewNotSizable, YES);
    self.scrollView = scroll;

    InputMirrorTextView *tv = [[InputMirrorTextView alloc] initWithFrame:NSMakeRect(0, 0, NSWidth(scrollFrame), NSHeight(scrollFrame))];
    tv.wantsLayer = YES;
    tv.layer.opaque = NO;
    tv.layer.backgroundColor = NSColor.clearColor.CGColor;
    tv.minSize = NSMakeSize(0, NSHeight(scrollFrame));
    tv.maxSize = NSMakeSize(FLT_MAX, FLT_MAX);
    tv.verticallyResizable = YES;
    tv.horizontallyResizable = NO;
    tv.autoresizingMask = NSViewWidthSizable;
    tv.textContainer.containerSize = NSMakeSize(NSWidth(scrollFrame), FLT_MAX);
    tv.textContainer.widthTracksTextView = YES;
    tv.textContainerInset = NSMakeSize(4.0, 6.0);
    tv.drawsBackground = NO;
    tv.richText = NO;
    tv.allowsUndo = YES;
    tv.automaticQuoteSubstitutionEnabled = NO;
    tv.automaticDashSubstitutionEnabled = NO;
    tv.automaticTextReplacementEnabled = NO;
    tv.editable = YES;
    tv.selectable = YES;
    tv.delegate = self;
    tv.mirrorCaretVisible = YES;
    tv.mirrorCaretBlinkOn = YES;

    __weak InputMirrorController *weakSelf = self;
    tv.onUserClipboardWrite = ^{
        InputMirrorController *owner = weakSelf;
        IMPasteboardLease *lease = owner.retainedClipboardLease;
        if (lease && IMClipboardLeaseCurrent(lease)) IMForgetClipboardLease(lease);
    };
    tv.onRecoverUnverified = ^BOOL{ return [weakSelf recoverUnverifiedEmptySync]; };
    tv.onSubmit = ^{
        [weakSelf syncAndSend];
    };
    tv.onCancelEdit = ^{
        [weakSelf dismissTemporarily];
    };
    tv.onCompositionChanged = ^{
        [weakSelf updatePlaceholderVisibility];
        if (weakSelf.panel.visible) {
            [weakSelf refreshSkillMenuForCurrentText];
        }
    };
    tv.onSkillMenuKeyDown = ^BOOL(NSEvent *event) {
        return [weakSelf handleSkillMenuKeyDown:event];
    };
    tv.onAtomicChipBackspace = ^BOOL{
        return [weakSelf handleAtomicChipBackspace];
    };
    tv.onNativeSlashHandoffShortcut = ^{
        [weakSelf handoffToNativeSlashMenu];
    };
    tv.onNativeMentionHandoffShortcut = ^{
        [weakSelf handoffToNativeMentionMenu];
    };
    tv.onOpenAttachmentPickerShortcut = ^{
        [weakSelf openAttachmentPicker:nil];
    };
    tv.onToggleHistoryShortcut = ^{
        [weakSelf toggleHistoryPanel:nil];
    };
    tv.onBuildHistoryContextMenu = ^NSMenu *(NSMenu *baseMenu) {
        return [weakSelf buildInputContextMenuWithBaseMenu:baseMenu];
    };
    tv.onPasteFileURLs = ^BOOL(NSArray<NSURL *> *urls) {
        BOOL any = NO;
        for (NSURL *u in urls) {
            if ([weakSelf addAttachmentFromFileURL:u]) any = YES;
        }
        return any;
    };
    tv.onPasteImage = ^BOOL(NSImage *image) {
        return [weakSelf addAttachmentFromImage:image suggestedName:nil];
    };
    tv.onDragHoverChanged = ^(BOOL hovering) {
        [weakSelf setDragHoverState:hovering];
    };
    [tv registerForDraggedTypes:@[NSPasteboardTypeFileURL, NSPasteboardTypePNG, NSPasteboardTypeTIFF]];

    scroll.documentView = tv;
    self.textView = tv;

    // In-box bottom-right quick entry pill (inside the mirror input box, never cluttering the top header bar!)
    InputMirrorQuickEntryPillView *histPill = [[InputMirrorQuickEntryPillView alloc] initWithFrame:NSMakeRect(NSWidth(frame) - 82.0, 7.0, 68.0, 21.0)];
    histPill.autoresizingMask = NSViewMinXMargin | NSViewMaxYMargin;
    histPill.toolTip = @"查看最近 7 天输入历史与未发送草稿（⌘Y · 支持一键复制、填入与清理）";
    histPill.onClick = ^{
        [weakSelf toggleHistoryPanel:nil];
    };
    [card addSubview:histPill positioned:NSWindowAbove relativeTo:scroll];
    self.historyQuickPill = histPill;
    [self refreshHistoryQuickPillAppearance];
    [self layoutMirrorContentSubviews];
}

- (void)updatePlaceholderVisibility {
    [self.textView setNeedsDisplay:YES];
}

- (void)adjustHeightToFitContentAnimated:(BOOL)animated {
    if (!self.panel || !self.textView.layoutManager || !self.textView.textContainer) return;
    [self.textView.layoutManager ensureLayoutForTextContainer:self.textView.textContainer];
    NSRect used = [self.textView.layoutManager usedRectForTextContainer:self.textView.textContainer];
    CGFloat attachmentH = self.pendingAttachmentList.count > 0 ? kMirrorAttachmentBarHeight : 0;
    CGFloat warningH = [self sendWarningHeight];
    CGFloat reservedH = attachmentH + warningH + [self editorBottomInset] - kMirrorBottomPadding;
    CGFloat extraH = reservedH + 12;
    self.panel.minSize = NSMakeSize(kMirrorMinWidth, kMirrorMinHeight + reservedH);
    CGFloat targetH = MIN(kMirrorMaxHeight, InputMirrorTargetHeightForContentHeight(used.size.height) + extraH);
    NSRect current = self.panel.frame;
    if (fabs(current.size.height - targetH) < 2.0) {
        [self layoutMirrorContentSubviews];
        if (self.historyPanel.visible) [self repositionHistoryPanel];
        return;
    }

    // Anchor top edge so the input grows naturally downward (clamped safely to visible screen)
    CGFloat topY = NSMaxY(current);
    NSRect nextFrame = NSMakeRect(current.origin.x, topY - targetH, current.size.width, targetH);
    NSScreen *screen = self.panel.screen ?: NSScreen.mainScreen;
    if (screen) {
        nextFrame = ClampRectToVisibleFrame(nextFrame, screen.visibleFrame);
    }
    self.suppressFrameSave = YES;
    [self.panel setFrame:nextFrame display:YES animate:animated && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion];
    self.suppressFrameSave = NO;
    [self layoutMirrorContentSubviews];
    if (self.skillMenuPanel.visible) {
        [self repositionSkillMenuPanel];
    }
    if (self.historyPanel.visible) {
        [self repositionHistoryPanel];
    }
}

#pragma mark - Position Persistence

- (NSString *)frameDefaultsKey {
    return [self.defaultsKeyPrefix stringByAppendingString:@"Frame"];
}

- (NSString *)screenDefaultsKey {
    return [self.defaultsKeyPrefix stringByAppendingString:@"ScreenID"];
}

- (NSRect)loadRestoredFrame {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *savedStr = [defaults stringForKey:[self frameDefaultsKey]];
    NSRect savedRect = savedStr.length ? NSRectFromString(savedStr) : NSZeroRect;
    CGDirectDisplayID savedScreenID = (CGDirectDisplayID)[defaults integerForKey:[self screenDefaultsKey]];
    return InputMirrorRestoredFrame(savedRect, savedScreenID, NSScreen.screens, NSScreen.mainScreen);
}

- (void)saveCurrentFrame {
    if (self.suppressFrameSave || !self.panel) return;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults setObject:NSStringFromRect(self.panel.frame) forKey:[self frameDefaultsKey]];
    NSScreen *screen = self.panel.screen ?: NSScreen.mainScreen;
    CGDirectDisplayID displayID = DisplayIDForScreen(screen);
    if (displayID != 0) {
        [defaults setInteger:(NSInteger)displayID forKey:[self screenDefaultsKey]];
    }
}

- (void)resetSavedPosition {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults removeObjectForKey:[self frameDefaultsKey]];
    [defaults removeObjectForKey:[self screenDefaultsKey]];
    self.suppressFrameSave = YES;
    [self.panel setFrame:DefaultFrameForScreen(NSScreen.mainScreen) display:YES animate:YES];
    self.suppressFrameSave = NO;
}

- (void)screenParametersChanged:(NSNotification *)note {
    NSRect restored = [self loadRestoredFrame];
    self.suppressFrameSave = YES;
    [self.panel setFrame:restored display:YES];
    self.suppressFrameSave = NO;
}

- (void)windowDidMove:(NSNotification *)notification {
    [self saveCurrentFrame];
    if (self.skillMenuPanel.visible) {
        [self repositionSkillMenuPanel];
    }
    if (self.historyPanel.visible) {
        [self repositionHistoryPanel];
    }
}

- (void)windowDidResize:(NSNotification *)notification {
    [self saveCurrentFrame];
    [self layoutMirrorContentSubviews];
    if (self.skillMenuPanel.visible) {
        [self repositionSkillMenuPanel];
    }
    if (self.historyPanel.visible) {
        [self repositionHistoryPanel];
    }
}

- (void)windowDidBecomeKey:(NSNotification *)notification {
    // Sync cursor position into textView immediately when user clicks into the floating mirror
    NSRange safeSel = self.mirroredSelection;
    NSUInteger len = self.textView.string.length;
    if (safeSel.location > len) safeSel.location = len;
    if (NSMaxRange(safeSel) > len) safeSel.length = len - safeSel.location;
    if (self.textView.selectedRange.location == 0 && self.textView.selectedRange.length == 0 && len > 0 && safeSel.location > 0) {
        [self.textView setSelectedRange:safeSel];
    }
    [self.textView setNeedsDisplay:YES];
}

- (void)windowDidResignKey:(NSNotification *)notification {
    [self hideSkillMenu];
    [self.liveSyncTimer invalidate];
    self.liveSyncTimer = nil;
    [self.historySaveDebounceTimer invalidate];
    self.historySaveDebounceTimer = nil;
    // Never forcibly reactivate targetApp or fire blind Cmd+A/Delete/keystrokes on resign
    // (which breaks Space switching, steals focus from other apps, and races with pollFocusedInput!).
    // Instead, preserve the unsynced draft safely and attempt a silent, non-activating AXValue sync.
    if (!self.suppressResignSync && ![self isSyncCurrentlyInFlight] && self.hasLocalEditsPendingSync) {
        [self saveCurrentDraftIfNeeded];
        [self captureCurrentInputToHistoryAsSent:NO markUnreadAlert:NO endSession:NO];
        if (self.targetElement && self.targetPID > 0) {
            [self pushLiveEditsToTarget];
        }
    }
    [self.textView setNeedsDisplay:YES];
    [self wakeInputObservation];
}

#pragma mark - Enable / Lifecycle

- (void)setEnabled:(BOOL)enabled {
    if (_enabled == enabled) return;
    _enabled = enabled;
    if (enabled) {
        if (!self.previewMode) [self startMonitoring];
    } else {
        [self stopMonitoring];
        self.inPreviewSample = NO;
        [self hidePanel];
    }
}

- (void)stop {
    [self stopMonitoring];
    self.inPreviewSample = NO;
    [self hidePanel];
}

- (void)startMonitoring {
    [self stopMonitoring];
    self.monitoringInput = YES;
    [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self
                                                       selector:@selector(activeAppDidChange:)
                                                           name:NSWorkspaceDidActivateApplicationNotification
                                                         object:nil];
    [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self
                                                       selector:@selector(activeSpaceDidChange:)
                                                           name:NSWorkspaceActiveSpaceDidChangeNotification
                                                         object:nil];

    __weak InputMirrorController *weakSelf = self;
    self.globalMouseMonitor = [NSEvent addGlobalMonitorForEventsMatchingMask:(NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown) handler:^(NSEvent *event) {
        [weakSelf handleExternalMouseClick];
    }];
    self.globalKeyMonitor = [NSEvent addGlobalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^(NSEvent *event) {
        InputMirrorController *owner = weakSelf;
        if (!owner) return;
        if (event.CGEvent && (CGEventGetIntegerValueField(event.CGEvent, kCGEventSourceUnixProcessID) == NSProcessInfo.processInfo.processIdentifier ||
            CGEventGetIntegerValueField(event.CGEvent, kCGEventSourceUserData) == kInputMirrorSyntheticEventMarker)) return;
        [owner wakeInputObservation];
        unsigned short code = event.keyCode;
        NSEventModifierFlags mods = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
        BOOL hasShift = (mods & NSEventModifierFlagShift) != 0;
        BOOL hasCmdCtrlOpt = (mods & (NSEventModifierFlagCommand | NSEventModifierFlagOption | NSEventModifierFlagControl)) != 0;
        BOOL targetIsFront = [owner frontmostWorkspaceApplication].processIdentifier == owner.targetPID;
        unichar character = event.characters.length ? [event.characters characterAtIndex:0] : 0;
        BOOL plainEdit = !hasCmdCtrlOpt && (code == kVK_Delete || code == kVK_ForwardDelete || code == kVK_Return || code == kVK_ANSI_KeypadEnter ||
                         (character >= 0x20 && !(character >= 0xF700 && character <= 0xF8FF)));
        BOOL changesText = plainEdit || ((mods & NSEventModifierFlagCommand) && (code == kVK_ANSI_V || code == kVK_ANSI_X || code == kVK_ANSI_Z));
        InputMirrorDraft *owned = owner.unsyncedDrafts[[owner currentDraftKey] ?: @""];
        if (targetIsFront && changesText && (owned.unverifiedWritePending || owned.writeVerifiedRevisionID)) {
            if (![owner syncWindowMatches:owned.writeAttemptedWindow ?: owner.targetWindow pid:owner.targetPID] ||
                ![owner syncInputIsFocused:owner.targetElement pid:owner.targetPID]) changesText = NO;
            else if (code == kVK_Delete || code == kVK_ForwardDelete)
                owner.lastNativeDeleteTime = NSProcessInfo.processInfo.systemUptime;
        }
        if (targetIsFront && [owner isSyncCurrentlyInFlight]) {
            if(IMShouldIgnoreSyncReturnRepeat(event,NSProcessInfo.processInfo.systemUptime-owner.syncAttachmentContext.startedAt))return;
            [owner cancelSyncSessionForDiagnosticReason:@"CANCELLED_KEY_EVENT"];
            if (changesText) [owner noteNativeInputChange];
            else owner.refreshDraftContext = YES;
            return;
        }
        if (targetIsFront && !changesText) owner.refreshDraftContext = YES;
        if (targetIsFront && changesText) [owner noteNativeInputChange];
        if (targetIsFront && owner.awaitingNativeMenuSelection &&
            (code == kVK_Return || code == kVK_ANSI_KeypadEnter || code == kVK_Tab || code == kVK_Escape)) {
            owner.awaitingNativeMenuSelection = NO;
            [owner noteNativeInputChange];
            owner.sendCloseCooldownUntil = 0;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.08 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [weakSelf pollFocusedInput]; });
        }
        if (code == kVK_Return || code == kVK_ANSI_KeypadEnter) {
            if (!hasShift && !hasCmdCtrlOpt) {
                owner.lastExternalReturnTime = NSProcessInfo.processInfo.systemUptime;
            }
        } else if (code == kVK_Delete || code == kVK_ForwardDelete) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.025 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [weakSelf pollFocusedInput];
            });
        }
        // Wake up cleanly when the user starts typing directly in the target AI app after a task jump or explicit close
        if (![owner isSyncCurrentlyInFlight] &&
            code != kVK_Escape && code != kVK_Tab &&
            !(mods & (NSEventModifierFlagCommand | NSEventModifierFlagControl))) {
            NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
            BOOL wokeUp = NO;
            if (owner.awaitingUserClickAfterJump) {
                owner.awaitingUserClickAfterJump = NO;
                wokeUp = YES;
            }
            if (owner.explicitlyDismissedUntilUserAction &&
                now >= owner.sendCloseCooldownUntil &&
                now >= owner.postSyncGraceUntil) {
                owner.explicitlyDismissedUntilUserAction = NO;
                [owner clearDismissedElement];
                wokeUp = YES;
            }
            if (wokeUp) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.03 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    [weakSelf pollFocusedInput];
                });
            }
        }
    }];

    [self attachObserverForFrontmostApp];
    [self wakeInputObservation];
}

- (void)stopMonitoring {
    self.monitoringInput = NO;
    [self cancelSyncSessionForDiagnosticReason:@"CANCELLED_STOP"];
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self
                                                              name:NSWorkspaceDidActivateApplicationNotification
                                                            object:nil];
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self
                                                              name:NSWorkspaceActiveSpaceDidChangeNotification
                                                            object:nil];
    if (self.globalMouseMonitor) {
        [NSEvent removeMonitor:self.globalMouseMonitor];
        self.globalMouseMonitor = nil;
    }
    if (self.globalKeyMonitor) {
        [NSEvent removeMonitor:self.globalKeyMonitor];
        self.globalKeyMonitor = nil;
    }
    [self.pollTimer invalidate];
    self.pollTimer = nil;
    [self.liveSyncTimer invalidate];
    self.liveSyncTimer = nil;
    [self.historySaveDebounceTimer invalidate];
    self.historySaveDebounceTimer = nil;
    [self detachAXObserver];
    [self stopCaretTimer];
}

- (void)suppressAutoPopupUntilNextClick {
    [self.liveSyncTimer invalidate];
    self.liveSyncTimer = nil;
    [self saveCurrentDraftIfNeeded];
    [self captureCurrentInputToHistoryAsSent:NO markUnreadAlert:NO endSession:YES];
    self.awaitingUserClickAfterJump = YES;
    self.inPreviewSample = NO;
    self.suppressResignSync = YES;
    [self hidePanel];
    self.suppressResignSync = NO;
}

- (void)handleExternalMouseClick {
    self.refreshDraftContext = YES;
    if (self.syncInFlight) [self cancelSyncSessionForDiagnosticReason:@"CANCELLED_MOUSE_CLICK"];
    [self invalidateCandidateContext];
    if (!self.enabled) return;
    BOOL shouldRepoll = self.awaitingNativeMenuSelection || self.sendCloseCooldownUntil > 0 ||
        self.awaitingUserClickAfterJump || self.explicitlyDismissedUntilUserAction || self.dismissedElement;
    if (self.awaitingNativeMenuSelection) [self noteNativeInputChange];
    self.awaitingNativeMenuSelection = NO;
    self.sendCloseCooldownUntil = 0;
    self.awaitingUserClickAfterJump = NO;
    self.explicitlyDismissedUntilUserAction = NO;
    [self clearDismissedElement];
    // Accessory panels may retain a stale key-window bit after an external click.
    if (self.panel.visible && !self.inPreviewSample && !self.attachmentPickerOpen) {
        [self hideHistoryPanel];
        if (self.panel.isKeyWindow) {
            [self saveCurrentDraftIfNeeded];
            [self captureCurrentInputToHistoryAsSent:NO markUnreadAlert:NO endSession:NO];
            [self hideSkillMenu];
            [self.panel resignKeyWindow];
        }
        self.pendingRefocusFromExternalClick = YES;
        shouldRepoll = YES;
    }
    self.observationActivityUntil = NSProcessInfo.processInfo.systemUptime + 1.5;
    [self updateObservationSchedule];
    if (shouldRepoll) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.06 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self pollFocusedInput];
    });
}

- (void)startCaretTimer {
    if (self.caretTimer) return;
    self.textView.mirrorCaretBlinkOn = YES;
    __weak InputMirrorController *weakSelf = self;
    self.caretTimer = [NSTimer timerWithTimeInterval:0.53 repeats:YES block:^(NSTimer *timer) {
        InputMirrorController *owner = weakSelf;
        if (!owner || !owner.panel.visible || owner.panel.isKeyWindow) return;
        owner.textView.mirrorCaretBlinkOn = !owner.textView.mirrorCaretBlinkOn;
        [owner.textView setNeedsDisplay:YES];
    }];
    [NSRunLoop.mainRunLoop addTimer:self.caretTimer forMode:NSRunLoopCommonModes];
}

- (void)stopCaretTimer {
    [self.caretTimer invalidate];
    self.caretTimer = nil;
}

#pragma mark - AX Observer & Polling

- (BOOL)hasActiveLateSubmissionWatch {
    if (!self.monitoringInput || !self.enabled || self.previewMode || self.syncInFlight || self.nativeInputChanged ||
        self.explicitlyDismissedUntilUserAction || self.attachmentPickerOpen || self.awaitingNativeMenuSelection || self.textView.hasMarkedText) return NO;
    InputMirrorDraft *pending = [self pendingSubmissionForCurrentPayload];
    return pending && pending.dispatchedPID > 0 && self.targetPID == pending.dispatchedPID &&
        pending.dispatchedWindow && [self.targetWindow isEqual:pending.dispatchedWindow] &&
        [self syncTargetApplicationIsFrontmost:pending.dispatchedPID] &&
        NSProcessInfo.processInfo.systemUptime < pending.lateAckWatchUntil;
}
- (void)updateObservationSchedule {
    BOOL late = [self hasActiveLateSubmissionWatch];
    BOOL ended = self.lateAckWatchWasActive && !late;
    self.lateAckWatchWasActive = late;
    if (ended) {
        [self.pollTimer invalidate];
        self.pollTimer = nil;
        self.ackObservationEndFrame = YES;
        [self recordAckObservationState];
        return;
    }
    NSRunningApplication *front = [self frontmostWorkspaceApplication];
    BOOL supported = InputMirrorIsSupportedAIApp(front.bundleIdentifier, front.localizedName) &&
        !InputMirrorIsAppExcluded(front.bundleIdentifier, front.localizedName, self.excludeIDEs, self.excludedAppTokens);
    InputMirrorDraft *pending = [self pendingSubmissionForCurrentPayload];
    BOOL parkedWithoutWatch = pending && pending.lateAckWatchUntil > 0 && !late;
    BOOL paused = !self.monitoringInput || !self.enabled || self.previewMode || self.syncInFlight || parkedWithoutWatch ||
        (self.panel.isKeyWindow && !self.liveSyncTimer.isValid && !late) || (!supported && !self.panel.visible);
    NSTimeInterval interval = paused ? 0 : late ? 0.35 :
        (NSProcessInfo.processInfo.systemUptime < self.observationActivityUntil ? kMirrorPollInterval : 0.35);
    if (self.pollTimer.isValid && self.pollTimer.timeInterval == interval) { [self recordAckObservationState]; return; }
    [self.pollTimer invalidate];
    self.pollTimer = nil;
    if (!interval) { [self recordAckObservationState]; return; }
    __weak InputMirrorController *weakSelf = self;
    self.pollTimer = [NSTimer timerWithTimeInterval:interval repeats:YES block:^(NSTimer *timer) {
        InputMirrorController *owner = weakSelf;
        [owner updateObservationSchedule];
        if (owner.pollTimer == timer) [owner pollFocusedInput];
    }];
    [NSRunLoop.mainRunLoop addTimer:self.pollTimer forMode:NSRunLoopCommonModes];
    [self recordAckObservationState];
}

- (void)wakeInputObservation {
    if (!self.monitoringInput || !self.enabled || self.previewMode) return;
    self.observationActivityUntil = NSProcessInfo.processInfo.systemUptime + 1.5;
    [self updateObservationSchedule];
    if (self.axPollScheduled) return;
    self.axPollScheduled = YES;
    __weak InputMirrorController *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        InputMirrorController *owner = weakSelf;
        owner.axPollScheduled = NO;
        if (owner.monitoringInput && !owner.syncInFlight) [owner pollFocusedInput];
    });
}

- (void)invalidateCandidateContext {
    [self.candidateGate invalidate];
    self.candidateTargetEpoch++;
    self.candidateLoadInFlight=NO; self.candidateLoadInFlightKey=nil; self.cachedWorkspaceAppKey=nil;
}
- (IMAttachmentReplayContext *)attachmentContextForAttachments:(NSArray<InputMirrorAttachment *> *)attachments {
    IMAttachmentReplayContext *context=IMPrepareAttachmentReplay(attachments);
    __weak InputMirrorController *weakSelf=self;
    context.owner = self;
    __weak IMAttachmentReplayContext *weakContext=context;
    context.shouldDiscardAttachment=^BOOL(InputMirrorAttachment *attachment) {
        InputMirrorController *owner=weakSelf;
        IMAttachmentReplayContext *active=owner.syncAttachmentContext;
        if (active!=weakContext && !active.cleaned)
            for (InputMirrorAttachment *pending in active.attachments)
                if ([pending.fileURL isEqual:attachment.fileURL]) return NO;
        for (InputMirrorAttachment *pending in owner.pendingAttachmentList)
            if ([pending.fileURL isEqual:attachment.fileURL]) return NO;
        for (InputMirrorDraft *draft in owner.unsyncedDrafts.allValues)
            for (InputMirrorAttachment *pending in draft.attachments)
                if ([pending.fileURL isEqual:attachment.fileURL]) return NO;
        return YES;
    };
    return context;
}
- (void)armLateSubmissionWatch {
    InputMirrorDraft *pending = [self pendingSubmissionForCurrentPayload];
    if (pending) pending.lateAckWatchUntil = NSProcessInfo.processInfo.systemUptime + 10.0;
}
- (void)stopLateSubmissionWatch {
    InputMirrorDraft *pending = [self pendingSubmissionForCurrentPayload];
    if (pending.lateAckWatchUntil > 0) pending.lateAckWatchUntil = MIN(pending.lateAckWatchUntil, NSProcessInfo.processInfo.systemUptime);
    if (!self.lateAckWatchWasActive) return;
    self.lateAckWatchWasActive = NO;
    [self.pollTimer invalidate];
    self.pollTimer = nil;
    self.ackObservationEndFrame = YES;
    [self recordAckObservationState];
}
- (void)cancelSyncSession {
    NSString *reason = self.syncCancelDiagnosticReason ?: @"CANCELLED_STOP";
    BOOL leaving = [@[@"CANCELLED_WINDOW_CHANGE", @"CANCELLED_APP_SWITCH", @"CANCELLED_SPACE_CHANGE", @"CANCELLED_STOP"] containsObject:reason];
    IMNeutralizeClipboardLease(self.retainedClipboardLease, leaving);
    if (self.syncInFlight) self.syncAttachmentContext.txOutcome = self.syncCancelDiagnosticReason ?: @"CANCELLED_STOP";
    self.awaitingNativeMenuSelection = NO;
    BOOL pending = [self pendingSubmissionForCurrentPayload] != nil;
    if (self.syncInFlight) {
        self.hasLocalEditsPendingSync = !pending;
        [self saveCurrentDraftIfNeeded];
        self.syncStatusMessage = pending ? IMUnconfirmedSubmissionMessage : @"同步已中断，草稿已保留";
        [self updateHeaderSummaryLabelForText:self.textView.string];
    }
    if (pending) [self armLateSubmissionWatch];
    else if (self.syncInFlight) {
        [self clearDismissedElement];
        self.sendCloseCooldownUntil = 0;
    }
    self.syncSessionGeneration++;
    [self finalizeSyncTransaction:self.syncAttachmentContext phase:pending ? IMSyncParkedUnconfirmed : IMSyncCancelled];
}
- (void)handleFocusedWindowChange {
    // Activation can announce the very same window. Only an actual window switch cancels a replay.
    id current = [self focusedSyncWindowForPID:self.targetPID];
    if (self.targetWindow && current && !CFEqual((__bridge CFTypeRef)self.targetWindow, (__bridge CFTypeRef)current)) {
        self.weakScopeContinuityLost=YES;
        [self cancelSyncSessionForDiagnosticReason:@"CANCELLED_WINDOW_CHANGE"];
        [self stopLateSubmissionWatch];
        [self invalidateCandidateContext];
    }
}
- (void)clearTargetElement {
    [self stopLateSubmissionWatch];
    [self.textView.typingOverlay cancel];
    [self invalidateCandidateContext];
    if (_targetElement) {
        CFRelease(_targetElement);
        _targetElement = NULL;
    }
    self.targetWindow = nil;
}

- (void)clearDismissedElement {
    if (_dismissedElement) {
        CFRelease(_dismissedElement);
        _dismissedElement = NULL;
    }
    _dismissedTextSnapshot = nil;
}

- (void)detachAXObserver {
    if (_axObserver) {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(_axObserver), kCFRunLoopCommonModes);
        CFRelease(_axObserver);
        _axObserver = NULL;
    }
    _observedPID = 0;
}

- (void)activeAppDidChange:(NSNotification *)note {
    [self wakeInputObservation];
    [self saveCurrentDraftIfNeeded];
    [self captureCurrentInputToHistoryAsSent:NO markUnreadAlert:NO endSession:YES];
    self.explicitlyDismissedUntilUserAction = NO;
    self.pendingRefocusFromExternalClick = NO;
    [self clearDismissedElement];
    NSRunningApplication *front = [self frontmostWorkspaceApplication];
    pid_t myPid = NSProcessInfo.processInfo.processIdentifier;
    if (front && front.processIdentifier != myPid && self.targetPID>0 && front.processIdentifier != self.targetPID) { self.weakScopeContinuityLost=YES; [self cancelSyncSessionForDiagnosticReason:@"CANCELLED_APP_SWITCH"]; [self invalidateCandidateContext]; }
    if (front && front.processIdentifier != myPid) {
        BOOL supported = InputMirrorIsSupportedAIApp(front.bundleIdentifier, front.localizedName) &&
                         !InputMirrorIsAppExcluded(front.bundleIdentifier, front.localizedName, self.excludeIDEs, self.excludedAppTokens);
        if (!supported) {
            if (!self.inPreviewSample && self.panel.visible) {
                self.suppressResignSync = YES;
                [self clearTargetElement];
                [self hidePanel];
                self.suppressResignSync = NO;
            }
            return;
        }
        if (self.targetPID > 0 && front.processIdentifier != self.targetPID && !self.inPreviewSample && self.panel.visible) {
            self.suppressResignSync = YES;
            [self clearTargetElement];
            [self hidePanel];
            self.suppressResignSync = NO;
        }
    }
    [self attachObserverForFrontmostApp];
    [self pollFocusedInput];
}

- (void)activeSpaceDidChange:(NSNotification *)note {
    [self handleActiveSpaceChange];
}

- (void)handleActiveSpaceChange {
    self.weakScopeContinuityLost=YES;
    [self cancelSyncSessionForDiagnosticReason:@"CANCELLED_SPACE_CHANGE"]; [self stopLateSubmissionWatch]; [self invalidateCandidateContext];
    if (self.inPreviewSample) return;
    [self.liveSyncTimer invalidate];
    self.liveSyncTimer = nil;
    [self saveCurrentDraftIfNeeded];
    [self captureCurrentInputToHistoryAsSent:NO markUnreadAlert:NO endSession:YES];
    if (self.panel.visible) {
        self.suppressResignSync = YES;
        [self clearTargetElement];
        [self hidePanel];
        self.suppressResignSync = NO;
    }
    if (!self.enabled || self.previewMode) return;
    __weak InputMirrorController *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf pollFocusedInput];
    });
}

// Only the live same-target branches opt in. Restored drafts and preview fills
// go through the ordinary, silent updateMirroredText entry point.
- (void)updateExternalText:(NSString *)text selection:(NSRange)selection appName:(NSString *)name
                   appIcon:(NSImage *)icon continuing:(BOOL)continuing {
    NSUInteger end = NSNotFound;
    if (continuing && [self.textView typingMotionEnabled] && !self.textView.hasMarkedText) {
        end = IMInsertionEnd(self.mirroredText, text, selection);
    }
    [self updateMirroredText:text selection:selection appName:name appIcon:icon];
    if (end != NSNotFound) [self.textView playTypingMotionAtIndex:end];
}

static NSString *IMMirrorDisplayName(NSString *bundle, NSString *name) {
    if (!name.length) return @"输入中";
    return [bundle.lowercaseString hasPrefix:@"com.openai.codex"] && [name.lowercaseString isEqual:@"chatgpt"] ? @"Codex" : name;
}

- (void)restoreDraft:(InputMirrorDraft *)draft nativeText:(NSString *)text selection:(NSRange)selection
                appName:(NSString *)appName appIcon:(NSImage *)icon scoped:(BOOL)scoped {
    [self.confirmedChipSet setSet:draft.confirmedChips ?: NSSet.set];
    if (!self.confirmedChipAliases) self.confirmedChipAliases = NSMutableDictionary.new;
    [self.confirmedChipAliases setDictionary:draft.confirmedChipAliases ?: @{}];
    [self.pendingAttachmentList setArray:draft.attachments ?: @[]];
    [self rebuildAttachmentStripUI];
    BOOL different = ![draft.text isEqualToString:text];
    [self updateMirroredText:draft.text selection:scoped && !different ? selection : draft.selection appName:appName appIcon:icon];
    self.lastSyncedToTargetText = text;
    self.hasLocalEditsPendingSync = different && (scoped || draft.text.length) && !draft.dispatchedElement;
    self.activeSessionHistoryID = scoped || draft.historyEntryID.length ? draft.historyEntryID :
        [self matchingUnsentHistoryIDForText:draft.text bundleID:self.targetBundleID appName:appName];
    if (!scoped) return;
    self.latestLocalRevisionContextKey = self.targetDraftContextKey;
    self.localRevisionID = draft.localRevisionID ?: ++self.nextRevisionID;
    if (draft.dispatchedElement) self.syncStatusMessage = IMUnconfirmedSubmissionMessage;
    else if (draft.unverifiedWritePending) self.syncStatusMessage = text.length ? IMConflictingWriteMessage : IMUnverifiedWriteMessage;
    else if (draft.writeVerifiedRevisionID) self.syncStatusMessage = @"已填入原框 · 回车发送";
    else if ([self.syncStatusMessage isEqual:IMConflictingWriteMessage] || [self.syncStatusMessage isEqual:IMUnverifiedWriteMessage])
        self.syncStatusMessage = @"待填入 · 回车发送";
    else if ((self.hasLocalEditsPendingSync || self.pendingAttachmentList.count) && !self.syncStatusMessage.length)
        self.syncStatusMessage = @"待填入 · 回车发送";
    [self updateHeaderSummaryLabelForText:draft.text];
}

- (BOOL)reconcileScopedFocusText:(NSString *)text selection:(NSRange)selection
                      bundleID:(NSString *)bundleID appName:(NSString *)appName pid:(pid_t)pid
                       appIcon:(NSImage *)appIcon contextKey:(NSString *)contextKey {
    NSString *safeText=[text copy] ?: @"";
    NSString *oldKey=[self currentDraftKey];
    NSString *newKey=[self draftKeyForBundleID:bundleID appName:appName pid:pid contextKey:contextKey];
    BOOL sameContext=self.targetDraftContextKey.length && [oldKey isEqualToString:newKey];
    BOOL trackedNativeEvent=self.nativeInputChanged && self.nativeInputChangeBaselineText!=nil;
    BOOL eventMatchesContext=trackedNativeEvent && [self.nativeInputChangeContextKey isEqualToString:contextKey];
    BOOL unchangedNativeBaseline=eventMatchesContext && [safeText isEqualToString:self.nativeInputChangeBaselineText];
    BOOL waitingForNativeResponse=sameContext && unchangedNativeBaseline &&
        NSProcessInfo.processInfo.systemUptime-self.nativeInputChangeRecordedAt<=1.5;
    // A key event can arrive before the target application's AX text update. Its unchanged
    // baseline must not be mistaken for the user's completed edit over a newer local revision.
    // Expiration only drops the event marker; it never authorizes replacing the local draft.
    BOOL nativeEdit=sameContext && self.nativeInputChanged &&
        (!trackedNativeEvent || (eventMatchesContext && !unchangedNativeBaseline));
    // Commit the outgoing editor under its own key before looking up the incoming draft.
    [self saveCurrentDraftIfNeeded];
    if (!sameContext) {
        [self.textView.typingOverlay cancel];
        [self invalidateCandidateContext];
        BOOL hadOutgoing=self.hasLocalEditsPendingSync || self.pendingAttachmentList.count>0;
        [self captureCurrentInputToHistoryAsSent:NO markUnreadAlert:hadOutgoing endSession:YES];
        self.activeSessionHistoryID=nil;
        [self.pendingAttachmentList removeAllObjects];
        [self.confirmedChipSet removeAllObjects];
        [self.confirmedChipAliases removeAllObjects];
        self.latestLocalRevisionContextKey=nil;
        self.syncStatusMessage=nil;
    }
    self.targetBundleID=bundleID ?: @"";
    self.targetPID=pid;
    self.targetDraftContextKey=contextKey;
    NSString *displayName = IMMirrorDisplayName(self.targetBundleID, appName);
    self.targetAppName=displayName;
    self.nativeInputChanged=nativeEdit;
    if (!self.unsyncedDrafts[newKey] && IMDraftScopeStrengthForKey(contextKey)==IMDraftScopeStrong && !nativeEdit) {
        for(InputMirrorHistoryEntry *entry in self.mutableHistoryEntries) {
            if(![entry.scopeKey isEqual:contextKey] || ![entry.bundleID.lowercaseString isEqual:bundleID.lowercaseString])continue;
            // A newer send closes the editing session. Older drafts remain in manual history.
            if (entry.wasSent || entry.manualRecoveryOnly) break;
            if(!safeText.length || [entry.text hasPrefix:safeText]) {
                InputMirrorDraft *restored=InputMirrorDraft.new;
                restored.text=entry.text; restored.contextKey=contextKey; restored.sourceBundleID=bundleID;
                restored.sourceAppName=displayName; restored.baseTargetText=safeText; restored.lastObservedNativeText=safeText;
                restored.hasLocalRevision=YES; restored.historyEntryID=entry.identifier;
                restored.selection=NSMakeRange(entry.text.length,0); restored.savedAt=NSProcessInfo.processInfo.systemUptime;
                self.unsyncedDrafts[newKey]=restored;
            }
            break;
        }
    }
    if ([self reconcileReturnedSubmissionForKey:newKey]) return YES;
    InputMirrorDraft *owned = self.unsyncedDrafts[newKey];
    if (nativeEdit && eventMatchesContext && (owned.unverifiedWritePending || owned.writeVerifiedRevisionID) &&
        self.lastExternalReturnTime > owned.writeAttemptedAt && self.lastExternalReturnTime >= self.nativeInputChangeRecordedAt &&
        !safeText.length && IMNativeChipTextMatches(owned.text, self.nativeInputChangeBaselineText, owned.confirmedChips, owned.confirmedChipAliases)) {
        [self neutralizeClipboardAfterNativeEvent:self.lastExternalReturnTime pid:pid
            window:self.observedDraftElement ? self.observedDraftWindow : self.targetWindow
            element:self.observedDraftElement ?: (__bridge id)self.targetElement scope:contextKey key:newKey];
        [self captureCurrentInputToHistoryAsSent:YES markUnreadAlert:NO endSession:YES];
        [self clearDraftForKey:newKey];
        [self resetEditorBufferAfterSend];
        return YES;
    }
    InputMirrorDraft *draft=[self validDraftForKey:newKey currentTargetText:safeText];
    if (waitingForNativeResponse) self.nativeInputChanged=YES;
    else [self clearNativeInputChangeTracking];
    if (nativeEdit) self.latestLocalRevisionContextKey=nil;
    NSString *syncedSnapshot=[self.lastSyncedToTargetText copy] ?: @"";
    BOOL hasActiveUnsynced=self.hasLocalEditsPendingSync || self.pendingAttachmentList.count>0 || (draft && !draft.recoveryOnly);
    NSTimeInterval now=NSProcessInfo.processInfo.systemUptime;
    BOOL recentSubmitKey=now-self.lastExternalReturnTime<1.5;
    BOOL likelySent=syncedSnapshot.length>=2 || recentSubmitKey;
    BOOL requiresSubmitEvidence=draft.hasLocalRevision && draft.recoveryOnly;
    if (sameContext && !draft.dispatchedElement && self.panel.visible && !hasActiveUnsynced && syncedSnapshot.length>0 &&
        IMTrimMeaningfulInputText(safeText).length==0 && likelySent && (!nativeEdit || recentSubmitKey) &&
        (!requiresSubmitEvidence || recentSubmitKey)) {
        [self captureCurrentInputToHistoryAsSent:YES markUnreadAlert:NO endSession:YES];
        [self clearDraftForKey:newKey];
        [self resetEditorBufferAfterSend];
        return YES;
    }
    self.inPreviewSample=NO;
    if (draft) {
        [self restoreDraft:draft nativeText:safeText selection:selection appName:displayName appIcon:appIcon scoped:YES];
        return NO;
    }
    // An observed native edit is authoritative in this context; retain pending attachment owners.
    if (nativeEdit || !sameContext || safeText.length==0) {
        [self.confirmedChipSet removeAllObjects];
        [self.confirmedChipAliases removeAllObjects];
    }
    [self rebuildAttachmentStripUI];
    if (!sameContext || nativeEdit || ![safeText isEqual:self.mirroredText]) self.localOriginMask = @"native_adopt";
    [self updateExternalText:safeText selection:selection appName:displayName appIcon:appIcon continuing:sameContext];
    self.lastSyncedToTargetText=safeText;
    self.hasLocalEditsPendingSync=NO;
    self.syncStatusMessage=self.hasUnreadArchivedDraft && !safeText.length && IMDraftScopeStrengthForKey(contextKey)==IMDraftScopeWeak ? @"未发草稿已存入历史 · 可从右下角恢复" : nil;
    if (!sameContext || nativeEdit) self.activeSessionHistoryID=nil;
    if (self.pendingAttachmentList.count) [self saveCurrentDraftIfNeeded];
    [self updateHeaderSummaryLabelForText:safeText];
    return NO;
}

- (BOOL)reconcileExternalFocusText:(NSString *)text
                         selection:(NSRange)selection
                          bundleID:(NSString *)bundleID
                           appName:(NSString *)appName
                               pid:(pid_t)pid
                           appIcon:(NSImage *)appIcon
                        sameTarget:(BOOL)sameTarget {
    self.weakScopeContinuity=sameTarget && !self.weakScopeContinuityLost;
    NSString *incomingContext=[self.incomingDraftContextKey copy];
    self.incomingDraftContextKey=nil;
    if (incomingContext.length) return [self reconcileScopedFocusText:text selection:selection bundleID:bundleID appName:appName pid:pid appIcon:appIcon contextKey:incomingContext];
    // The public compatibility entry point has no reliable conversation identity.
    if (self.targetDraftContextKey.length) [self saveCurrentDraftIfNeeded];
    self.targetDraftContextKey=nil;
    self.latestLocalRevisionContextKey=nil;
    [self clearNativeInputChangeTracking];
    NSString *safeText = text ?: @"";
    NSString *draftKey = [self draftKeyForBundleID:bundleID appName:appName pid:pid];
    InputMirrorDraft *draft = [self validDraftForKey:draftKey currentTargetText:safeText];
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;

    // Auto-close after successful send in external app:
    // NEVER fire when we have unsynced local edits or a saved draft, and only when the target app
    // actually held synced text before suddenly emptying.
    NSString *trimmed = IMTrimMeaningfulInputText(safeText);
    NSString *syncedSnapshot = self.lastSyncedToTargetText ?: @"";
    BOOL hasActiveUnsynced = self.hasLocalEditsPendingSync || (self.pendingAttachmentList.count > 0) || (draft != nil);
    BOOL likelySent = (syncedSnapshot.length >= 2) || ((now - self.lastExternalReturnTime) < 1.5);
    if (sameTarget && self.panel.visible && !hasActiveUnsynced && syncedSnapshot.length > 0 && trimmed.length == 0 && likelySent) {
        [self captureCurrentInputToHistoryAsSent:YES markUnreadAlert:NO endSession:YES];
        [self clearDraftForKey:draftKey];
        [self resetEditorBufferAfterSend];
        return YES;
    }

    if (!sameTarget) {
        [self.textView.typingOverlay cancel];
        NSString *currentText = self.textView.string ?: @"";
        NSString *syncedBase = self.lastSyncedToTargetText ?: @"";
        BOOL hadUnsentLocal = !self.inPreviewSample &&
                              self.hasLocalEditsPendingSync &&
                              IMHasMeaningfulDraftText(currentText) &&
                              ![currentText isEqualToString:syncedBase];
        if (self.targetPID > 0 && self.targetPID != pid) {
            if (hadUnsentLocal) {
                [self captureCurrentInputToHistoryAsSent:NO markUnreadAlert:NO endSession:NO];
            }
            [self saveCurrentDraftIfNeeded];
            self.activeSessionHistoryID = nil;
            if (self.hasUnreadArchivedDraft) {
                self.hasUnreadArchivedDraft = NO;
                [self refreshHistoryQuickPillAppearance];
            }
        } else if (hadUnsentLocal) {
            // Switching between two DIFFERENT input boxes inside the SAME app while mirror is open:
            // Archive meaningful unsent text to 7-day history! Never trigger alert if previous input was empty or already closed.
            BOOL intraAppInputSwitch = (self.panel.visible && self.targetElement != NULL && self.targetPID == pid);
            [self captureCurrentInputToHistoryAsSent:NO markUnreadAlert:intraAppInputSwitch endSession:NO];
            if (intraAppInputSwitch) {
                [self clearDraftForKey:[self currentDraftKey]];
                draft = nil;
            } else {
                [self saveCurrentDraftIfNeeded];
                draft = [self validDraftForKey:draftKey currentTargetText:safeText];
            }
            self.activeSessionHistoryID = nil;
        } else {
            self.activeSessionHistoryID = nil;
        }
    }

    self.inPreviewSample = NO;
    self.targetBundleID = bundleID ?: @"";
    self.targetPID = pid;
    NSString *displayName = IMMirrorDisplayName(self.targetBundleID, appName);

    if (draft) {
        [self restoreDraft:draft nativeText:safeText selection:selection appName:displayName appIcon:appIcon scoped:NO];
        return NO;
    }

    if (sameTarget && (self.hasLocalEditsPendingSync || self.pendingAttachmentList.count > 0) && [safeText isEqualToString:syncedSnapshot]) {
        self.targetAppName = displayName;
        self.titleLabel.stringValue = displayName;
        self.appIconView.image = appIcon;
        [self saveCurrentDraftIfNeeded];
        return NO;
    }

    if (!sameTarget) {
        [self.pendingAttachmentList removeAllObjects];
        [self rebuildAttachmentStripUI];
    }
    if (!sameTarget || safeText.length == 0) {
        [self.confirmedChipSet removeAllObjects];
        [self.confirmedChipAliases removeAllObjects];
    }
    [self updateExternalText:safeText selection:selection appName:displayName appIcon:appIcon continuing:sameTarget];
    self.lastSyncedToTargetText = safeText;
    self.hasLocalEditsPendingSync = NO;
    if (!sameTarget) {
        self.activeSessionHistoryID = safeText.length > 0
            ? [self matchingUnsentHistoryIDForText:safeText bundleID:self.targetBundleID appName:displayName]
            : nil;
    }
    return NO;
}

- (void)attachObserverForFrontmostApp {
    if (!AXIsProcessTrusted()) return;
    NSRunningApplication *front = [self frontmostWorkspaceApplication];
    pid_t myPid = NSProcessInfo.processInfo.processIdentifier;
    if (!front || front.processIdentifier == myPid) return;
    if (!InputMirrorIsSupportedAIApp(front.bundleIdentifier, front.localizedName) ||
        InputMirrorIsAppExcluded(front.bundleIdentifier, front.localizedName, self.excludeIDEs, self.excludedAppTokens)) return;
    pid_t pid = front.processIdentifier;
    if (pid == self.observedPID && self.axObserver) return;

    [self detachAXObserver];
    AXUIElementRef appElem = IMAxCreateApplication(pid, kMirrorAXPollTimeoutSeconds);
    if (!appElem) return;

    if (self.manualAXPids.count > 128) {
        [self.manualAXPids removeAllObjects];
    }
    if (![self.manualAXPids containsObject:@(pid)]) {
        AXUIElementSetAttributeValue(appElem, CFSTR("AXManualAccessibility"), kCFBooleanTrue);
        [self.manualAXPids addObject:@(pid)];
    }

    AXObserverRef observer = NULL;
    if (AXObserverCreate(pid, IMAxObserverCallback, &observer) == kAXErrorSuccess && observer) {
        self.axNotificationDiagnostics=IMAXRegisterNotifications(observer,appElem,(__bridge void *)self);
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), kCFRunLoopCommonModes);
        self.axObserver = observer;
        self.observedPID = pid;
    }
    CFRelease(appElem);
}

- (void)pollFocusedInput {
    if (!self.enabled || self.previewMode) return;
    [self updateObservationSchedule];
    NSTimeInterval monoNow = NSProcessInfo.processInfo.systemUptime;
    if ((monoNow - self.lastHistoryPruneCheckTime) > 3600.0) {
        self.lastHistoryPruneCheckTime = monoNow;
        [self pruneExpiredHistoryEntriesWithReferenceTime:NSDate.date.timeIntervalSince1970];
    }
    if (self.attachmentPickerOpen) return;
    if (self.awaitingUserClickAfterJump) return;
    if (self.awaitingNativeMenuSelection) return;
    if (self.explicitlyDismissedUntilUserAction) return;
    if ([self isSyncCurrentlyInFlight]) return;
    if (self.textView.hasMarkedText) return;
    // A key-window tick is acknowledgement-only, never a live write or focus adoption.
    if (self.panel.isKeyWindow) {
        NSString *previousSource = self.ackTraceSource;
        self.ackTraceSource = @"late_poll";
        if ([self hasActiveLateSubmissionWatch]) [self reconcileLateSubmission];
        self.ackTraceSource = previousSource;
        return;
    }
    if ([self syncTargetApplicationIsFrontmost:self.targetPID] && [self reconcileLateSubmission]) return;
    if (![self canObserveExternalFocus]) return;

    NSRunningApplication *front = [self frontmostWorkspaceApplication];
    pid_t myPid = NSProcessInfo.processInfo.processIdentifier;
    if (!front) return;
    if (front.processIdentifier == myPid) return;

    // Only mirror inputs belonging to supported (and non-excluded) AI apps; hide immediately when switching to other apps
    if (!InputMirrorIsSupportedAIApp(front.bundleIdentifier, front.localizedName) ||
        InputMirrorIsAppExcluded(front.bundleIdentifier, front.localizedName, self.excludeIDEs, self.excludedAppTokens)) {
        if (!self.inPreviewSample && self.panel.visible) {
            [self saveCurrentDraftIfNeeded];
            [self captureCurrentInputToHistoryAsSent:NO markUnreadAlert:NO endSession:YES];
            self.suppressResignSync = YES;
            [self clearTargetElement];
            [self hidePanel];
            self.suppressResignSync = NO;
        }
        return;
    }

    if (front.processIdentifier != self.observedPID) {
        [self attachObserverForFrontmostApp];
    }

    AXError focusErr = kAXErrorSuccess;
    IMAXSubmissionReader *reader = [self submissionAXReader];
    id focusedObj = [reader focusedElementForPID:front.processIdentifier error:&focusErr];
    AXUIElementRef focused = (__bridge AXUIElementRef)focusedObj;
    BOOL editable = focused && focusErr == kAXErrorSuccess && [reader isEditable:focusedObj error:&focusErr];
    if (!editable) {
        BOOL sameWindowFocus = focusErr == kAXErrorSuccess && front.processIdentifier == self.targetPID &&
            IMAXFocusPreservesSubmissionContinuity(focusedObj, (__bridge id)self.targetElement, self.targetWindow, reader);
        if (!sameWindowFocus) self.weakScopeContinuityLost = YES;
        else {
            InputMirrorDraft *draft = self.unsyncedDrafts[[self currentDraftKey] ?: @""];
            if ([self hasActiveLateSubmissionWatch] || (self.panel.visible && draft &&
                (draft.unverifiedWritePending || draft.writeVerifiedRevisionID || self.hasLocalEditsPendingSync))) return;
        }
    }
    if (editable) {
        NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
        if (now < self.sendCloseCooldownUntil || now < self.postSyncGraceUntil) {
            return;
        }
        BOOL usedStructuredList = NO;
        NSRange axSel = NSMakeRange(0, 0);
        BOOL hasAxSel = NO;
        NSString *text = IMAxReadTextValueEx(focused, &usedStructuredList, &axSel, &hasAxSel);
        BOOL sameTarget = (self.targetElement != NULL && CFEqual(self.targetElement, focused));
        if (!sameTarget || ![text isEqualToString:self.lastSyncedToTargetText])
            self.observationActivityUntil = now + 1.5;
        self.incomingDraftContextKey = sameTarget && !self.refreshDraftContext && self.targetDraftContextKey.length
            ? self.targetDraftContextKey : IMAXDraftContextKeyInWorkspace(front.processIdentifier, focused, self.cachedWorkspaceRoot);
        if (!self.incomingDraftContextKey.length) {
            // A slow/unsupported AX read is not permission to merge all chats into the legacy app-wide draft.
            self.draftContextUnresolved = YES;
            self.refreshDraftContext = YES;
            [self saveCurrentDraftIfNeeded];
            [self recordSyncDiagnostic:@"context-unresolved" value:0];
            self.suppressResignSync = YES;
            [self hidePanel];
            self.suppressResignSync = NO;
            return;
        }
        if (!IMTrimMeaningfulInputText(text).length) {
            [self probeEmptyAckElement:(__bridge id)focused context:self.incomingDraftContextKey pid:front.processIdentifier bundleID:front.bundleIdentifier appName:front.localizedName];
        } else {
            self.lastPassiveAckElement = nil;
            self.lastPassiveAckContext = nil;
        }
        self.draftContextUnresolved = NO;
        NSString *observedContext = self.incomingDraftContextKey;
        if (![self.incomingDraftContextKey isEqualToString:self.targetDraftContextKey]) [self recordSyncDiagnostic:@"context-change" value:(NSInteger)text.length];
        self.refreshDraftContext = NO;

        if (self.dismissedElement && CFEqual(self.dismissedElement, focused)) {
            if ([text isEqualToString:(self.dismissedTextSnapshot ?: @"")] || text.length == 0) {
                return;
            }
            [self clearDismissedElement];
        }

        // Accurate cursor alignment:
        // 1. If structured AXList extraction was used, raw AXSelectedTextRange indices belong to the unformatted tree -> align to end.
        // 2. If Electron reports stale {0, 0} while text was just appended at the end, align to end.
        NSString *prevText = sameTarget ? (self.mirroredText ?: @"") : @"";
        NSRange sel = NSMakeRange(text.length, 0);
        if (!usedStructuredList && hasAxSel) {
            BOOL appendedAtEnd = (text.length > prevText.length && [text hasPrefix:prevText]);
            if (appendedAtEnd && axSel.location == 0 && axSel.length == 0) {
                sel = NSMakeRange(text.length, 0);
            } else {
                sel = axSel;
            }
        }
        if (sel.location > text.length) sel.location = text.length;
        if (sel.location + sel.length > text.length) sel.length = text.length - sel.location;

        self.observedDraftElement = (__bridge id)focused;
        self.observedDraftWindow = IMAxCopyAttribute(focused, kAXWindowAttribute);
        BOOL detectedSent = [self reconcileExternalFocusText:text
                                                   selection:sel
                                                    bundleID:front.bundleIdentifier ?: @""
                                                     appName:front.localizedName ?: @"输入中"
                                                         pid:front.processIdentifier
                                                     appIcon:front.icon
                                                  sameTarget:sameTarget];
        self.lastObservedNativeInputText = text;
        self.lastObservedNativeInputContext = observedContext;
        self.observedDraftWindow = nil;
        self.observedDraftElement = nil;
        if (detectedSent) {
            self.dismissedTextSnapshot = @"";
            [self clearDismissedElement];
            self.dismissedElement = (AXUIElementRef)CFRetain(focused);
            self.suppressResignSync = YES;
            [self clearTargetElement];
            [self hidePanel];
            self.suppressResignSync = NO;
            return;
        }

        self.inPreviewSample = NO;
        self.lastInputSeenTime = now;

        if (!sameTarget) {
            self.targetSupportsLiveAXWrite = YES;
        }
        if (!sameTarget) [self clearTargetElement];
        else { CFRelease(self.targetElement); self.targetElement=NULL; }
        self.targetElement = (AXUIElementRef)CFRetain(focused);
        self.weakScopeContinuityLost=NO;
        self.targetWindow = IMAxCopyAttribute(focused, kAXWindowAttribute) ?: IMAXFocusedWindowForPID(front.processIdentifier);
        AXUIElementSetMessagingTimeout(self.targetElement, kMirrorAXPollTimeoutSeconds);

        // Focus the non-activating mirror panel WITHOUT activating NSApp so:
        // 1) Typing & Chinese IME stay right in front of the user on our mirror panel, AND
        // 2) The AI app stays active in the background so live CGEvent/AX sync updates it in real time!
        [self showPanelAndFocus:YES];
        return;
    }

    if (self.inPreviewSample) return;
    self.pendingRefocusFromExternalClick = NO;
    // If the target app timed out (kAXErrorCannotComplete) due to heavy Electron rendering, allow a longer grace period so the mirror doesn't flicker closed.
    NSTimeInterval grace = (focusErr == kAXErrorCannotComplete) ? 1.25 : kMirrorHideGraceInterval;
    NSTimeInterval elapsed = NSProcessInfo.processInfo.systemUptime - self.lastInputSeenTime;
    if (self.panel.visible && elapsed >= grace) {
        [self saveCurrentDraftIfNeeded];
        [self captureCurrentInputToHistoryAsSent:NO markUnreadAlert:NO endSession:YES];
        self.suppressResignSync = YES;
        [self clearTargetElement];
        [self hidePanel];
        self.suppressResignSync = NO;
    }
}

#pragma mark - Presentation & Formatted Text Rendering

- (void)showPanelAndFocus:(BOOL)shouldFocus {
    BOOL wasVisible = self.panel.visible;
    if (!wasVisible) {
        self.pendingRefocusFromExternalClick = NO;
        NSRect restored = [self loadRestoredFrame];
        self.suppressFrameSave = YES;
        [self.panel setFrame:restored display:NO];
        self.suppressFrameSave = NO;
        [self adjustHeightToFitContentAnimated:NO];
        if (shouldFocus && !self.previewMode) {
            [self.panel makeKeyAndOrderFront:nil];
            [self.panel makeFirstResponder:self.textView];
            NSRange safeSel = self.mirroredSelection;
            NSUInteger len = self.textView.string.length;
            if (safeSel.location > len) safeSel.location = len;
            if (NSMaxRange(safeSel) > len) safeSel.length = len - safeSel.location;
            [self.textView setSelectedRange:safeSel];
        } else {
            [self.panel orderFrontRegardless];
        }
        [self warmCandidatesAsyncForBundleID:self.targetBundleID appName:self.targetAppName pid:self.targetPID force:NO];
    } else if (self.pendingRefocusFromExternalClick && shouldFocus && !self.previewMode && !self.panel.isKeyWindow) {
        self.pendingRefocusFromExternalClick = NO;
        [self.panel makeKeyAndOrderFront:nil];
        [self.panel makeFirstResponder:self.textView];
        NSRange safeSel = self.mirroredSelection;
        NSUInteger len = self.textView.string.length;
        if (safeSel.location > len) safeSel.location = len;
        if (NSMaxRange(safeSel) > len) safeSel.length = len - safeSel.location;
        [self.textView setSelectedRange:safeSel];
    }
    [self startCaretTimer];
    [self updateObservationSchedule];
}

- (void)showPanel {
    [self showPanelAndFocus:NO];
}

- (void)resetEditorBufferAfterSend {
    self.localRevisionID = 0;
    self.localOriginMask = nil;
    [self.textView.typingOverlay cancel];
    self.skillConfirmationHint = nil;
    self.lastObservedNativeInputText = nil;
    self.lastObservedNativeInputContext = nil;
    [self clearNativeInputChangeTracking];
    self.latestLocalRevisionContextKey = nil;
    [self.confirmedChipSet removeAllObjects];
    [self.confirmedChipAliases removeAllObjects];
    self.syncStatusMessage = nil;
    self.mirroredText = @"";
    self.mirroredSelection = NSMakeRange(0, 0);
    self.lastSyncedToTargetText = @"";
    self.hasLocalEditsPendingSync = NO;
    self.activeSessionHistoryID = nil;
    self.hasUnreadArchivedDraft = NO;
    if (self.textView) {
        self.applyingFormattedText = YES;
        [self.textView setString:@""];
        [self.textView setSelectedRange:NSMakeRange(0, 0)];
        self.applyingFormattedText = NO;
    }
    [self updateHeaderSummaryLabelForText:@""];
    [self updatePlaceholderVisibility];
    [self refreshHistoryQuickPillAppearance];
}

- (void)hidePanel {
    [self.textView.typingOverlay cancel];
    self.skillConfirmationHint = nil;
    [self invalidateCandidateContext];
    [self hideSkillMenu];
    [self hideHistoryPanel];
    [self stopCaretTimer];
    if (self.hasUnreadArchivedDraft) {
        self.hasUnreadArchivedDraft = NO;
        [self refreshHistoryQuickPillAppearance];
    }
    if (self.panel.visible) {
        [self.panel orderOut:nil];
    }
}

- (void)showPreviewSample {
    // A theme preview shares the editor. An active or suspended editing session owns its contents.
    if (!self.inPreviewSample && !self.previewMode &&
        (self.targetElement || self.syncInFlight || self.hasUnsyncedEdits || self.panel.visible)) return;
    self.inPreviewSample = YES;
    NSString *sample = @"请把今天的讨论整理成会议纪要。\n- 列出已经确定的结论\n- 按负责人整理后续行动\n- 单独标出仍待确认的问题";
    [self updateMirroredText:sample
                   selection:NSMakeRange(sample.length, 0)
                     appName:@"预览示例"
                     appIcon:[NSImage imageWithSystemSymbolName:@"keyboard" accessibilityDescription:@"输入镜像"]];
    [self showPanel];
}

- (void)applyFormattedText:(NSString *)text selection:(NSRange)selection showMirrorSelection:(BOOL)showMirrorSelection replaceString:(BOOL)replaceString {
    self.applyingFormattedText = YES;
    NSAttributedString *formatted = InputMirrorFormatAttributedText(
        text,
        [self currentBodyFont],
        [self currentTextColor],
        [self currentAccentColor],
        [self currentMutedColor],
        [self currentCodeBgColor],
        selection,
        showMirrorSelection
    );
    NSTextStorage *storage = self.textView.textStorage;
    BOOL stringChanged = ![storage.string isEqualToString:formatted.string];
    [storage beginEditing];
    if (replaceString || stringChanged) {
        [storage setAttributedString:formatted];
    } else if (formatted.length > 0) {
        NSRange fullRange = NSMakeRange(0, formatted.length);
        [formatted enumerateAttributesInRange:fullRange options:0 usingBlock:^(NSDictionary<NSAttributedStringKey,id> *attrs, NSRange range, BOOL *stop) {
            [storage setAttributes:attrs range:range];
        }];
    }
    [storage endEditing];
    if (replaceString && stringChanged) {
        // Prevent dangling out-of-bounds undo ranges after external focus replacement!
        [self.textView.undoManager removeAllActions];
    }
    if (self.textView.layoutManager && self.textView.textContainer) {
        [self.textView.layoutManager ensureLayoutForTextContainer:self.textView.textContainer];
    }
    [self.textView setNeedsDisplay:YES];
    [self.scrollView.contentView setNeedsDisplay:YES];
    [self.scrollView setNeedsDisplay:YES];
    [self.cardSurface setNeedsDisplay:YES];
    self.applyingFormattedText = NO;
}

- (void)updateMirroredText:(NSString *)text
                 selection:(NSRange)selection
                   appName:(NSString *)appName
                   appIcon:(NSImage *)appIcon {
    NSString *safeText = text ?: @"";
    if (selection.location > safeText.length) selection.location = safeText.length;
    if (selection.location + selection.length > safeText.length) selection.length = safeText.length - selection.location;

    BOOL textChanged = ![self.mirroredText isEqualToString:safeText];
    if (textChanged) {
        [self.textView.typingOverlay cancel];
        self.skillConfirmationHint = nil;
    }
    BOOL selChanged = !NSEqualRanges(self.mirroredSelection, selection);
    self.mirroredText = safeText;
    self.mirroredSelection = selection;
    self.targetAppName = appName ?: @"";

    self.titleLabel.stringValue = appName.length ? appName : @"镜像输入";
    self.appIconView.image = appIcon;
    [self updateHeaderSummaryLabelForText:safeText];

    if (textChanged || selChanged) {
        if (textChanged) {
            self.dismissedSkillTriggerLocation = NSNotFound;
            [self discardActiveMarkedTextIfNeeded];
        }
        [self applyFormattedText:safeText selection:selection showMirrorSelection:!self.panel.isKeyWindow replaceString:YES];
        self.textView.mirrorSelectionRange = selection;
        self.textView.mirrorCaretBlinkOn = YES;
        // Keep NSTextView's own selectedRange aligned with the mirrored focus position!
        self.applyingFormattedText = YES;
        [self.textView setSelectedRange:selection];
        self.applyingFormattedText = NO;
        [self.textView setNeedsDisplay:YES];
        if (textChanged) {
            [self adjustHeightToFitContentAnimated:self.panel.visible && !self.previewMode];
        }
        [self.textView scrollRangeToVisible:selection];
    }
    [self updatePlaceholderVisibility];
}

#pragma mark - Direct Editing, Live Sync & Send-to-Close

- (void)textDidChange:(NSNotification *)notification {
    if (self.applyingFormattedText) return;
    [self.textView.typingOverlay cancel];
    self.skillConfirmationHint = nil;
    if (self.lateAckWatchWasActive) [self updateObservationSchedule];
    if (self.syncInFlight) [self cancelSyncSessionForDiagnosticReason:@"CANCELLED_TEXT_EDIT"];
    self.localRevisionID = ++self.nextRevisionID;
    BOOL paste = [self.textView respondsToSelector:@selector(performingMirrorPaste)] && self.textView.performingMirrorPaste;
    BOOL ime = [self.textView respondsToSelector:@selector(committingComposition)] && self.textView.committingComposition;
    NSString *origin = paste ? @"single_paste" : ime || self.textView.hasMarkedText ? @"ime_or_insert_multi" : @"typed_only";
    if (paste && ([self.localOriginMask isEqual:@"single_paste"] || [self.localOriginMask isEqual:@"multi_paste"])) origin = @"multi_paste";
    else if (self.localOriginMask.length && ![self.localOriginMask isEqual:origin] && ![self.localOriginMask isEqual:@"native_adopt"]) origin = @"mixed";
    self.localOriginMask = origin;
    self.latestLocalRevisionContextKey = self.targetDraftContextKey;
    self.syncStatusMessage = self.targetSupportsLiveAXWrite ? nil : @"待填入 · 回车发送";
    NSString *current = self.textView.string ?: @"";
    self.mirroredText = current;
    self.mirroredSelection = self.textView.selectedRange;
    [self updateHeaderSummaryLabelForText:current];
    [self updatePlaceholderVisibility];

    if (!self.textView.hasMarkedText) {
        NSRange savedSel = self.textView.selectedRange;
        [self applyFormattedText:current selection:savedSel showMirrorSelection:NO replaceString:NO];
        if (NSMaxRange(savedSel) <= self.textView.string.length && !NSEqualRanges(self.textView.selectedRange, savedSel)) {
            self.applyingFormattedText = YES;
            [self.textView setSelectedRange:savedSel];
            self.applyingFormattedText = NO;
        }
    }
    [self adjustHeightToFitContentAnimated:NO];
    [self refreshSkillMenuForCurrentText];

    NSString *syncedBase = self.lastSyncedToTargetText ?: @"";
    BOOL hasMeaningful = (IMTrimMeaningfulInputText(current).length > 0);
    self.hasLocalEditsPendingSync = ![current isEqualToString:syncedBase] && (hasMeaningful || syncedBase.length > 0);
    if (!hasMeaningful) {
        self.activeSessionHistoryID = nil;
    }
    if (self.hasUnreadArchivedDraft) {
        self.hasUnreadArchivedDraft = NO;
        [self refreshHistoryQuickPillAppearance];
    }
    if (self.historyPanel.visible) {
        [self hideHistoryPanel];
    }
    [self.liveSyncTimer invalidate];
    self.liveSyncTimer = nil;
    [self.historySaveDebounceTimer invalidate];
    self.historySaveDebounceTimer = nil;
    if (!self.textView.hasMarkedText) {
        [self saveCurrentDraftIfNeeded];
        [self captureCurrentInputToHistoryAsSent:NO markUnreadAlert:NO endSession:NO];
        __weak InputMirrorController *weakSelf = self;
        self.liveSyncTimer = [NSTimer scheduledTimerWithTimeInterval:0.04 repeats:NO block:^(NSTimer *timer) {
            [weakSelf pushLiveEditsToTarget];
        }];
    }
}

- (void)textViewDidChangeSelection:(NSNotification *)notification {
    if (self.applyingFormattedText) return;
    if (self.skillMenuPanel.visible || self.hasUnmatchedActiveSkillQuery || self.dismissedSkillTriggerLocation != NSNotFound) {
        [self refreshSkillMenuForCurrentText];
    }
}

#pragma mark - Skill Autocomplete Popover, Category Tabs, Atomic Chips & Native Segment Replay

static const CGFloat kSkillMenuCategoryBarHeight = 32.0;
static const CGFloat kSkillMenuRowHeight = 42.0;
static const CGFloat kSkillMenuFooterHeight = 32.0;
static const NSUInteger kSkillMenuMaxVisibleRows = 6;
static const NSUInteger kSkillMenuMaxCandidateRows = 48;

static NSImage *IMCachedSkillSymbolImage(NSString *symbolName) {
    if (!symbolName.length) return nil;
    static NSMutableDictionary<NSString *, NSImage *> *cache = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ cache = [NSMutableDictionary dictionary]; });
    @synchronized (cache) {
        NSImage *img = cache[symbolName];
        if (!img) {
            NSImage *raw = [NSImage imageWithSystemSymbolName:symbolName accessibilityDescription:nil];
            if (raw) {
                NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:13.0 weight:NSFontWeightMedium];
                img = [raw imageWithSymbolConfiguration:cfg] ?: raw;
                cache[symbolName] = img;
            }
        }
        return img;
    }
}

static NSString *IMCategoryDisplayName(NSString *categoryKey, NSString *family) {
    if ([categoryKey isEqualToString:@"all"]) return @"全部";
    if ([categoryKey isEqualToString:@"files"]) return @"文件";
    if ([categoryKey isEqualToString:@"commands"]) return @"命令";
    if ([categoryKey isEqualToString:@"skills"]) return [family isEqualToString:@"antigravity"] ? @"工作流·技能" : @"技能";
    if ([categoryKey isEqualToString:@"chats"]) return @"对话";
    if ([categoryKey isEqualToString:@"mcp"]) return [family isEqualToString:@"codex"] ? @"MCP·智能体" : @"规则·MCP";
    if ([categoryKey isEqualToString:@"context"]) return @"上下文";
    return categoryKey ?: @"其他";
}

static InputMirrorSkillMenuPanel *IMCreatePopover(NSRect frame, PanelSurface **surface, NSVisualEffectView **backdrop) {
    InputMirrorSkillMenuPanel *panel = IMCreateMirrorWindow(InputMirrorSkillMenuPanel.class, frame, NO);
    PanelSurface *card = [[PanelSurface alloc] initWithFrame:NSMakeRect(0, 0, NSWidth(frame), NSHeight(frame))];
    card.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    card.wantsLayer = YES;
    card.layer.cornerRadius = 14.0;
    card.layer.borderWidth = 1.0;
    card.layer.masksToBounds = YES;
    panel.contentView = card;
    NSVisualEffectView *glass = [[NSVisualEffectView alloc] initWithFrame:card.bounds];
    glass.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    glass.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    glass.state = NSVisualEffectStateActive;
    glass.material = NSVisualEffectMaterialPopover;
    [card addSubview:glass];
    *surface = card;
    *backdrop = glass;
    return panel;
}

- (void)buildSkillMenuPanel {
    NSRect frame = NSMakeRect(0, 0, 460.0, 220.0);
    PanelSurface *card;
    NSVisualEffectView *glass;
    InputMirrorSkillMenuPanel *sp = IMCreatePopover(frame, &card, &glass);
    self.skillMenuCard = card;
    self.skillMenuGlass = glass;

    NSView *catBar = [[NSView alloc] initWithFrame:NSMakeRect(0, NSHeight(frame) - kSkillMenuCategoryBarHeight, NSWidth(frame), kSkillMenuCategoryBarHeight)];
    catBar.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    [card addSubview:catBar];
    self.skillMenuCategoryBar = catBar;

    NSView *catDiv = IMCreateLayeredView(card, NSMakeRect(10.0, NSHeight(frame) - kSkillMenuCategoryBarHeight - 1.0, NSWidth(frame) - 20.0, 1.0),
        NSViewWidthSizable | NSViewMinYMargin, 0);
    self.skillMenuCategoryDivider = catDiv;

    NSScrollView *scroll = IMCreateScrollView(card, NSMakeRect(0, kSkillMenuFooterHeight + 1.0, NSWidth(frame), NSHeight(frame) - kSkillMenuFooterHeight - kSkillMenuCategoryBarHeight - 2.0),
        NSViewWidthSizable | NSViewHeightSizable, YES);
    self.skillMenuScroll = scroll;

    NSView *listContainer = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, NSWidth(frame), 10.0)];
    scroll.documentView = listContainer;
    self.skillMenuListContainer = listContainer;

    NSView *divider = IMCreateLayeredView(card, NSMakeRect(10.0, kSkillMenuFooterHeight, NSWidth(frame) - 20.0, 1.0),
        NSViewWidthSizable | NSViewMaxYMargin, 0);
    self.skillMenuFooterDivider = divider;

    InputMirrorSkillRowView *footerRow = [[InputMirrorSkillRowView alloc] initWithFrame:NSMakeRect(0, 0, NSWidth(frame), kSkillMenuFooterHeight)];
    footerRow.autoresizingMask = NSViewWidthSizable | NSViewMaxYMargin;
    __weak InputMirrorController *weakSelf = self;
    footerRow.onClick = ^(NSInteger idx) {
        [weakSelf confirmSkillMenuItemAtIndex:idx];
    };
    [card addSubview:footerRow];
    self.skillMenuFooterRow = footerRow;

    NSTextField *footerTitle = IMCreateLabel(footerRow, @"在原应用原生菜单中打开…", [NSFont systemFontOfSize:11.5 weight:NSFontWeightMedium],
        NSMakeRect(14.0, 7.0, NSWidth(frame) - 168.0, 18.0), NSViewWidthSizable);
    footerTitle.lineBreakMode = NSLineBreakByTruncatingTail;

    self.skillMenuFooterTitle = footerTitle;

    NSTextField *footerHint = IMCreateLabel(footerRow, @"↵ 确认 · ⇧Tab 分类", [NSFont monospacedSystemFontOfSize:10.5 weight:NSFontWeightMedium],
        NSMakeRect(NSWidth(frame) - 152.0, 7.0, 138.0, 18.0), NSViewMinXMargin);
    footerHint.alignment = NSTextAlignmentRight;

    self.skillMenuFooterHint = footerHint;

    self.skillMenuPanel = sp;
}

- (void)applySkillMenuStyle {
    if (!self.skillMenuCard) return;
    IMStyleMirrorSurface(self.skillMenuCard, self.skillMenuGlass, self.style);
    NSColor *accent = [self currentAccentColor];
    NSColor *muted = (self.style == InputMirrorStyleGlass) ? NSColor.secondaryLabelColor : [self currentMutedColor];
    self.skillMenuCategoryDivider.layer.backgroundColor = [muted colorWithAlphaComponent:0.18].CGColor;
    self.skillMenuFooterDivider.layer.backgroundColor = [muted colorWithAlphaComponent:0.22].CGColor;
    self.skillMenuFooterRow.wantsLayer = YES;
    self.skillMenuFooterRow.layer.backgroundColor = [accent colorWithAlphaComponent:0.065].CGColor;
    self.skillMenuFooterTitle.textColor = accent;
    self.skillMenuFooterHint.textColor = muted;
    self.skillMenuFooterRow.selectionColor = [accent colorWithAlphaComponent:0.16];
    for (InputMirrorCategoryTabView *tab in self.skillMenuCategoryTabViews) {
        tab.accentColor = accent;
        tab.mutedColor = muted;
        [tab setNeedsDisplay:YES];
    }
    for (InputMirrorSkillRowView *row in self.skillMenuRowViews) {
        row.selectionColor = [accent colorWithAlphaComponent:0.16];
        [row setNeedsDisplay:YES];
    }
    self.lastRenderedSkillMenuSignature = nil;
    [self.skillMenuCard setNeedsDisplay:YES];
}

- (NSArray<InputMirrorSkillItem *> *)slashCommandsForActiveApp {
    if (self.overrideSlashCommandsForTesting != nil) {
        return self.overrideSlashCommandsForTesting;
    }
    NSString *family = IMSkillAppFamilyKey(self.targetBundleID, self.targetAppName);
    if (self.cachedSlashCommands && [self.cachedSlashCommandsFamily isEqualToString:family]) {
        return self.cachedSlashCommands;
    }
    NSArray<InputMirrorSkillItem *> *loaded = InputMirrorLoadSlashCommandsForApp(self.targetBundleID, self.targetAppName);
    self.cachedSlashCommands = loaded;
    self.cachedSlashCommandsFamily = family;
    return loaded;
}







- (void)warmCandidatesAsyncForBundleID:(NSString *)bundleID
                               appName:(NSString *)appName
                                   pid:(pid_t)pid
                                 force:(BOOL)force {
    if (self.previewMode || self.overrideSkillsForTesting != nil || self.overrideMentionsForTesting != nil) {
        return;
    }
    NSString *safeBid = [bundleID ?: @"" copy];
    NSString *safeName = [appName ?: @"" copy];
    NSString *family = IMSkillAppFamilyKey(safeBid, safeName);
    NSString *appKey = [NSString stringWithFormat:@"%@|%@|%d|%lu", family,safeBid,(int)pid,(unsigned long)self.candidateTargetEpoch];
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;

    if (!force &&
        self.cachedSkills != nil &&
        self.cachedMentions != nil &&
        [self.cachedWorkspaceAppKey isEqualToString:appKey] &&
        (!self.overrideWorkspaceRootForTesting.length || [self.overrideWorkspaceRootForTesting isEqual:self.cachedWorkspaceRoot]) &&
        (now - self.cachedMentionsLoadedAt) < 30.0 &&
        (now - self.cachedWorkspaceResolvedAt) < 5.0) {
        return;
    }
    if (self.candidateLoadInFlight && [self.candidateLoadInFlightKey isEqualToString:appKey]) {
        return;
    }

    NSDictionary *baseTicket = [self.candidateGate beginForBundleID:safeBid pid:pid family:family];
    self.candidateLoadInFlight = YES;
    self.candidateLoadInFlightKey = appKey;
    NSString *overrideWs = [self.overrideWorkspaceRootForTesting copy];
    NSString *dataDirectory = [self.dataDirectory copy];
    NSString *documentSnapshot=@"", *titleSnapshot=@"";
    id candidateWindow=IMAXFocusedWindowForPID(pid);
    if(candidateWindow) {
        id document=IMAxCopyAttribute((__bridge AXUIElementRef)candidateWindow,kAXDocumentAttribute);
        id title=IMAxCopyAttribute((__bridge AXUIElementRef)candidateWindow,kAXTitleAttribute);
        if([document isKindOfClass:NSString.class])documentSnapshot=[document copy];
        if([title isKindOfClass:NSString.class])titleSnapshot=[title copy];
    }
    NSString *capturedDocument=documentSnapshot, *capturedTitle=titleSnapshot;
    __weak InputMirrorController *weakSelf = self;

    dispatch_async(self.candidateLoadQueue, ^{
        @autoreleasepool {
            NSString *wsRoot = overrideWs.length > 0
                ? overrideWs
                : (IMResolveWorkspaceRootFromSnapshot(safeBid,safeName,capturedDocument,capturedTitle) ?: @"");
            NSString *cacheKey = [NSString stringWithFormat:@"%@|%@", family, wsRoot];
            NSArray<InputMirrorSkillItem *> *skills = InputMirrorLoadSkillsForAppInWorkspace(safeBid, safeName, wsRoot, nil);
            NSArray<InputMirrorSkillItem *> *baseMentions = InputMirrorLoadMentionsForApp(safeBid, safeName, wsRoot);
            NSArray<InputMirrorSkillItem *> *convMentions = IMLoadConversationMentions(safeBid, safeName, nil, dataDirectory);
            NSArray<InputMirrorSkillItem *> *codexSkills = [family isEqualToString:@"codex"] ? skills : @[];
            NSArray<InputMirrorSkillItem *> *mergedMentions = IMMergeMentionCandidates(baseMentions, convMentions, codexSkills);

            NSString *checkedWorkspace=wsRoot;
            NSMutableDictionary *ticket = [baseTicket mutableCopy]; ticket[@"workspace"] = wsRoot;
            dispatch_async(dispatch_get_main_queue(), ^{
                InputMirrorController *strong = weakSelf;
                if (!strong) return;
                BOOL latest = [baseTicket[@"generation"] unsignedIntegerValue] == strong.candidateGate.generation;
                if (latest) { strong.candidateLoadInFlight = NO; strong.candidateLoadInFlightKey = nil; }
                if (![strong.candidateGate accept:ticket bundleID:strong.targetBundleID pid:strong.targetPID
                    workspace:checkedWorkspace family:IMSkillAppFamilyKey(strong.targetBundleID,strong.targetAppName)
                    enabled:strong.enabled dismissed:strong.explicitlyDismissed] || ![wsRoot isEqual:checkedWorkspace]) return;
                NSTimeInterval finishTime = NSProcessInfo.processInfo.systemUptime;
                strong.cachedCandidateIdentity=[NSString stringWithFormat:@"%@|%@",family,safeBid];
                strong.cachedWorkspaceRoot = wsRoot;
                strong.cachedWorkspaceAppKey = appKey;
                strong.cachedWorkspaceResolvedAt = finishTime;
                strong.cachedSkills = skills;
                strong.cachedSkillsCacheKey = cacheKey;
                strong.cachedSkillsLoadedAt = finishTime;
                strong.cachedMentions = mergedMentions;
                strong.cachedMentionsCacheKey = cacheKey;
                strong.cachedMentionsLoadedAt = finishTime;

                if (strong.panel.visible && strong.panel.isKeyWindow) {
                    [strong refreshSkillMenuAfterCandidateLoad];
                }
            });
        }
    });
}

- (NSString *)resolveActiveWorkspaceRoot {
    if (self.overrideWorkspaceRootForTesting.length > 0) {
        return self.overrideWorkspaceRootForTesting;
    }
    if (!self.previewMode) {
        NSString *family = IMSkillAppFamilyKey(self.targetBundleID, self.targetAppName);
        NSString *appKey = [NSString stringWithFormat:@"%@|%@|%d|%lu", family,self.targetBundleID ?: @"",(int)self.targetPID,(unsigned long)self.candidateTargetEpoch];
        if ([self.cachedWorkspaceAppKey isEqualToString:appKey]) {
            return self.cachedWorkspaceRoot;
        }
        return nil;
    }
    return IMResolveActiveWorkspaceRootSync(self.targetBundleID, self.targetAppName, self.targetPID, AXIsProcessTrusted());
}

- (NSArray<InputMirrorSkillItem *> *)candidatesForActiveAppMentions:(BOOL)mentions {
    NSArray *override = mentions ? self.overrideMentionsForTesting : self.overrideSkillsForTesting;
    if (override) return override;
    NSArray *cached = mentions ? self.cachedMentions : self.cachedSkills;
    NSTimeInterval loadedAt = mentions ? self.cachedMentionsLoadedAt : self.cachedSkillsLoadedAt;
    NSString *family = IMSkillAppFamilyKey(self.targetBundleID, self.targetAppName);
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (!self.previewMode) {
        NSString *appKey = [NSString stringWithFormat:@"%@|%@|%d|%lu", family, self.targetBundleID ?: @"", (int)self.targetPID, (unsigned long)self.candidateTargetEpoch];
        BOOL stale = !cached || ![self.cachedWorkspaceAppKey isEqualToString:appKey] ||
            (self.overrideWorkspaceRootForTesting.length && ![self.overrideWorkspaceRootForTesting isEqual:self.cachedWorkspaceRoot]) ||
            now - loadedAt >= 45.0 || now - self.cachedWorkspaceResolvedAt >= 6.0;
        if (stale) [self warmCandidatesAsyncForBundleID:self.targetBundleID appName:self.targetAppName pid:self.targetPID force:NO];
        BOOL sameApp = [self.cachedCandidateIdentity isEqual:[NSString stringWithFormat:@"%@|%@", family, self.targetBundleID ?: @""]] ||
            [self.cachedWorkspaceAppKey hasPrefix:[NSString stringWithFormat:@"%@|%@|", family, self.targetBundleID ?: @""]];
        return sameApp ? (cached ?: @[]) : @[];
    }
    NSString *workspace = [self resolveActiveWorkspaceRoot] ?: @"";
    NSString *cacheKey = [NSString stringWithFormat:@"%@|%@", family, workspace];
    if (cached && [cacheKey isEqual:mentions ? self.cachedMentionsCacheKey : self.cachedSkillsCacheKey] && now - loadedAt < 15.0) return cached;
    NSArray *loaded;
    if (mentions) {
        loaded = IMMergeMentionCandidates(InputMirrorLoadMentionsForApp(self.targetBundleID, self.targetAppName, workspace),
            IMLoadConversationMentions(self.targetBundleID, self.targetAppName, nil, self.dataDirectory),
            [family isEqual:@"codex"] ? [self skillsForActiveApp] : @[]);
        self.cachedMentions = loaded;
        self.cachedMentionsCacheKey = cacheKey;
        self.cachedMentionsLoadedAt = now;
    } else {
        loaded = InputMirrorLoadSkillsForAppInWorkspace(self.targetBundleID, self.targetAppName, workspace, nil);
        self.cachedSkills = loaded;
        self.cachedSkillsCacheKey = cacheKey;
        self.cachedSkillsLoadedAt = now;
    }
    return loaded;
}

- (NSArray<InputMirrorSkillItem *> *)skillsForActiveApp {
    return [self candidatesForActiveAppMentions:NO];
}

- (NSArray<InputMirrorSkillItem *> *)mentionsForActiveApp {
    return [self candidatesForActiveAppMentions:YES];
}

- (NSArray<InputMirrorSkillItem *> *)slashAndSkillCandidatesForActiveApp {
    if (self.overrideSkillsForTesting != nil && self.overrideSlashCommandsForTesting == nil) {
        return self.overrideSkillsForTesting;
    }
    NSMutableArray<InputMirrorSkillItem *> *builtIn = [NSMutableArray array];
    if (self.overrideSlashCommandsForTesting == nil) {
        InputMirrorSkillItem *histItem = [[InputMirrorSkillItem alloc] init];
        histItem.name = @"history";
        histItem.displayTitle = @"历史输入与草稿箱";
        histItem.displayDetail = @"⌘Y · 保留 7 天";
        histItem.summary = @"查看最近输入记录与切框未保存草稿，支持一键复制、填入与清理";
        histItem.insertPrefix = @"/";
        histItem.sourceLabel = @"镜像内置";
        histItem.categoryKey = @"commands";
        histItem.searchKeywords = @"history 历史 草稿 恢复 复制 粘贴 lishi caogao";
        histItem.symbolName = @"clock.arrow.circlepath";
        histItem.itemKind = InputMirrorItemKindHistoryAction;
        [builtIn addObject:histItem];
    }
    NSArray<InputMirrorSkillItem *> *cmds = [builtIn arrayByAddingObjectsFromArray:[self slashCommandsForActiveApp]];
    NSArray<InputMirrorSkillItem *> *skills = [self skillsForActiveApp];
    if (!cmds.count) return skills;
    if (!skills.count) return cmds;
    NSMutableArray<InputMirrorSkillItem *> *merged = [NSMutableArray arrayWithCapacity:cmds.count + skills.count];
    NSMutableSet<NSString *> *seenCmds = [NSMutableSet set];
    for (InputMirrorSkillItem *c in cmds) {
        [merged addObject:c];
        if (c.name.length) [seenCmds addObject:[NSString stringWithFormat:@"%@%@", c.insertPrefix ?: @"/", c.name.lowercaseString]];
    }
    for (InputMirrorSkillItem *s in skills) {
        NSString *key = [NSString stringWithFormat:@"%@%@", s.insertPrefix ?: @"/", s.name.lowercaseString ?: @""];
        if (![seenCmds containsObject:key]) {
            [merged addObject:s];
        }
    }
    return merged;
}

- (NSArray<NSString *> *)categoriesForCandidates:(NSArray<InputMirrorSkillItem *> *)candidates triggerChar:(unichar)triggerChar {
    if (triggerChar == '$') return @[@"all"];
    NSMutableOrderedSet<NSString *> *present = [NSMutableOrderedSet orderedSet];
    for (InputMirrorSkillItem *item in candidates) {
        NSString *cat = item.categoryKey.length ? item.categoryKey : @"skills";
        [present addObject:cat];
    }
    if (present.count <= 1) return @[@"all"];
    NSArray<NSString *> *preferredOrder = (triggerChar == '@')
        ? @[@"files", @"skills", @"chats", @"mcp", @"context"]
        : @[@"commands", @"skills"];
    NSMutableArray<NSString *> *ordered = [NSMutableArray arrayWithObject:@"all"];
    for (NSString *k in preferredOrder) {
        if ([present containsObject:k]) [ordered addObject:k];
    }
    for (NSString *k in present) {
        if (![ordered containsObject:k]) [ordered addObject:k];
    }
    return ordered;
}

- (NSArray<InputMirrorSkillItem *> *)curateItems:(NSArray<InputMirrorSkillItem *> *)candidates
                                     forCategory:(NSString *)categoryKey
                                           query:(NSString *)query
                                     triggerChar:(unichar)triggerChar {
    NSString *cat = categoryKey.length ? categoryKey : @"all";
    NSArray<InputMirrorSkillItem *> *scoped = candidates;
    if (![cat isEqualToString:@"all"]) {
        NSMutableArray<InputMirrorSkillItem *> *sub = [NSMutableArray array];
        for (InputMirrorSkillItem *it in candidates) {
            NSString *itCat = it.categoryKey.length ? it.categoryKey : @"skills";
            if ([itCat isEqualToString:cat]) [sub addObject:it];
        }
        scoped = sub;
    }

    NSString *trimmedQuery = [query ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (trimmedQuery.length > 0 || ![cat isEqualToString:@"all"]) {
        NSArray<InputMirrorSkillItem *> *ranked = InputMirrorFilterSkills(scoped, trimmedQuery);
        if (ranked.count > kSkillMenuMaxCandidateRows) {
            return [ranked subarrayWithRange:NSMakeRange(0, kSkillMenuMaxCandidateRows)];
        }
        return ranked;
    }

    // Empty '@' query in 'all' tab: balanced Codex/Antigravity overview (top recent files first, then concise slices of context/MCP, skills & chats)
    if (triggerChar == '@' && self.overrideMentionsForTesting == nil) {
        NSMutableArray<InputMirrorSkillItem *> *curated = [NSMutableArray array];
        NSUInteger fileCap = 12, ctxCap = 4, skillCap = 4, chatCap = 4;
        for (InputMirrorSkillItem *it in scoped) {
            NSString *c = it.categoryKey ?: @"";
            if ([c isEqualToString:@"files"]) {
                if (fileCap > 0) { [curated addObject:it]; fileCap--; }
            } else if ([c isEqualToString:@"mcp"] || [c isEqualToString:@"context"]) {
                if (ctxCap > 0) { [curated addObject:it]; ctxCap--; }
            } else if ([c isEqualToString:@"skills"]) {
                if (skillCap > 0) { [curated addObject:it]; skillCap--; }
            } else if ([c isEqualToString:@"chats"]) {
                if (chatCap > 0) { [curated addObject:it]; chatCap--; }
            } else if (curated.count < kSkillMenuMaxCandidateRows) {
                [curated addObject:it];
            }
            if (curated.count >= kSkillMenuMaxCandidateRows) break;
        }
        if (curated.count) return curated;
    }
    if (scoped.count > kSkillMenuMaxCandidateRows) {
        return [scoped subarrayWithRange:NSMakeRange(0, kSkillMenuMaxCandidateRows)];
    }
    return scoped;
}

- (void)selectSkillMenuCategory:(NSString *)categoryKey {
    if (!categoryKey.length || ![self.availableSkillMenuCategories containsObject:categoryKey]) return;
    self.activeSkillMenuCategoryKey = categoryKey;
    [self refreshSkillMenuForCurrentText];
}

- (void)cycleSkillMenuCategoryByDelta:(NSInteger)delta {
    NSArray<NSString *> *cats = self.availableSkillMenuCategories;
    if (cats.count <= 1) return;
    NSUInteger cur = [cats indexOfObject:self.activeSkillMenuCategoryKey ?: @"all"];
    if (cur == NSNotFound) cur = 0;
    NSInteger count = (NSInteger)cats.count;
    NSInteger next = (((NSInteger)cur + delta) % count + count) % count;
    [self selectSkillMenuCategory:cats[(NSUInteger)next]];
}

- (void)hideSkillMenu {
    if (self.skillMenuPanel.visible) {
        [self.skillMenuPanel orderOut:nil];
    }
    self.skillMenuItems = @[];
    self.skillMenuRowViews = @[];
    self.skillMenuSelectedIndex = -1;
    self.skillMenuSelectionIsExplicit = NO;
    if (self.hasUnmatchedActiveSkillQuery) {
        self.hasUnmatchedActiveSkillQuery = NO;
        [self updateHeaderSummaryLabelForText:self.textView.string];
    }
    self.lastRenderedSkillMenuSignature = nil;
    self.activeSkillTrigger = (InputMirrorSkillTrigger){ NO, NSMakeRange(NSNotFound, 0), 0 };
}

- (CGFloat)preferredPopoverAnchorScreenX {
    NSRect parentFrame = self.panel.frame;
    if (!self.activeSkillTrigger.active || !self.textView.layoutManager || !self.textView.textContainer) {
        return NSMinX(parentFrame);
    }
    NSUInteger charIdx = MIN(self.activeSkillTrigger.tokenRange.location, self.textView.string.length);
    if (charIdx >= self.textView.string.length) return NSMinX(parentFrame);
    [self.textView.layoutManager ensureLayoutForTextContainer:self.textView.textContainer];
    NSUInteger glyphIdx = [self.textView.layoutManager glyphIndexForCharacterAtIndex:charIdx];
    NSRect glyphRect = [self.textView.layoutManager boundingRectForGlyphRange:NSMakeRange(glyphIdx, 1) inTextContainer:self.textView.textContainer];
    NSPoint viewPt = NSMakePoint(self.textView.textContainerOrigin.x + glyphRect.origin.x - 10.0,
                                 self.textView.textContainerOrigin.y + glyphRect.origin.y);
    NSPoint winPt = [self.textView convertPoint:viewPt toView:nil];
    NSRect screenRect = [self.panel convertRectToScreen:NSMakeRect(winPt.x, winPt.y, 1.0, 1.0)];
    return MAX(NSMinX(parentFrame), screenRect.origin.x);
}

- (void)repositionSkillMenuPanel {
    if (!self.panel || !self.skillMenuPanel) return;
    BOOL showCatBar = (self.availableSkillMenuCategories.count > 1);
    CGFloat catBarTotal = showCatBar ? (kSkillMenuCategoryBarHeight + 1.0) : 0.0;
    NSUInteger skillCount = self.skillMenuItems.count > 0 ? (self.skillMenuItems.count - 1) : 0;
    NSUInteger visibleRows = MIN(skillCount, kSkillMenuMaxVisibleRows);
    CGFloat listHeight = (visibleRows > 0) ? (visibleRows * kSkillMenuRowHeight + 8.0) : 0.0;
    CGFloat totalHeight = catBarTotal + listHeight + (listHeight > 0 ? 1.0 : 0.0) + kSkillMenuFooterHeight;

    NSRect parentFrame = self.panel.frame;
    CGFloat width = MIN(MAX(NSWidth(parentFrame) * 0.86, 390.0), 540.0);
    NSScreen *screen = self.panel.screen ?: NSScreen.mainScreen;
    NSRect visible = screen ? screen.visibleFrame : NSMakeRect(0, 0, 1440, 900);

    CGFloat x = [self preferredPopoverAnchorScreenX];
    if (x + width > NSMaxX(visible) - 8.0) x = MAX(NSMinX(visible) + 8.0, NSMaxX(visible) - 8.0 - width);
    if (x < NSMinX(visible) + 8.0) x = NSMinX(visible) + 8.0;

    CGFloat gap = 6.0;
    CGFloat belowY = NSMinY(parentFrame) - gap - totalHeight;
    CGFloat aboveY = NSMaxY(parentFrame) + gap;
    CGFloat y = belowY;
    if (belowY < NSMinY(visible) + 8.0 && (aboveY + totalHeight) <= NSMaxY(visible) - 8.0) {
        y = aboveY;
    } else if (belowY < NSMinY(visible) + 8.0) {
        y = MAX(NSMinY(visible) + 8.0, aboveY);
    }

    [self.skillMenuPanel setFrame:NSMakeRect(x, y, width, totalHeight) display:YES];
    self.skillMenuCategoryBar.hidden = !showCatBar;
    self.skillMenuCategoryDivider.hidden = !showCatBar;
    if (showCatBar) {
        self.skillMenuCategoryBar.frame = NSMakeRect(0, totalHeight - kSkillMenuCategoryBarHeight, width, kSkillMenuCategoryBarHeight);
        self.skillMenuCategoryDivider.frame = NSMakeRect(10.0, totalHeight - kSkillMenuCategoryBarHeight - 1.0, width - 20.0, 1.0);
    }
    self.skillMenuScroll.hidden = (skillCount == 0);
    self.skillMenuFooterDivider.hidden = (skillCount == 0);
    if (skillCount > 0) {
        self.skillMenuScroll.frame = NSMakeRect(0, kSkillMenuFooterHeight + 1.0, width, listHeight);
    }
    self.skillMenuFooterDivider.frame = NSMakeRect(10.0, kSkillMenuFooterHeight, width - 20.0, 1.0);
    self.skillMenuFooterRow.frame = NSMakeRect(0, 0, width, kSkillMenuFooterHeight);
}

- (void)rebuildCategoryTabViewsWithFamily:(NSString *)family {
    for (NSView *sub in [self.skillMenuCategoryBar.subviews copy]) {
        [sub removeFromSuperview];
    }
    NSArray<NSString *> *cats = self.availableSkillMenuCategories;
    if (cats.count <= 1) {
        self.skillMenuCategoryTabViews = @[];
        return;
    }
    NSColor *accent = [self currentAccentColor];
    NSColor *muted = (self.style == InputMirrorStyleGlass) ? NSColor.secondaryLabelColor : [self currentMutedColor];
    NSFont *measureFont = [NSFont systemFontOfSize:11.5 weight:NSFontWeightSemibold];
    NSDictionary *measureAttrs = @{ NSFontAttributeName: measureFont };

    NSMutableArray<InputMirrorCategoryTabView *> *tabs = [NSMutableArray arrayWithCapacity:cats.count];
    __weak InputMirrorController *weakSelf = self;
    CGFloat x = 10.0;
    for (NSString *key in cats) {
        NSString *label = IMCategoryDisplayName(key, family);
        CGFloat w = ceil([label sizeWithAttributes:measureAttrs].width) + 20.0;
        InputMirrorCategoryTabView *tab = [[InputMirrorCategoryTabView alloc] initWithFrame:NSMakeRect(x, 3.0, w, kSkillMenuCategoryBarHeight - 6.0)];
        tab.categoryKey = key;
        tab.titleText = label;
        tab.activeTab = [key isEqualToString:(self.activeSkillMenuCategoryKey ?: @"all")];
        tab.accentColor = accent;
        tab.mutedColor = muted;
        tab.onSelect = ^(NSString *selectedKey) {
            [weakSelf selectSkillMenuCategory:selectedKey];
        };
        [self.skillMenuCategoryBar addSubview:tab];
        [tabs addObject:tab];
        x += w + 4.0;
    }
    self.skillMenuCategoryTabViews = tabs;
}

static BOOL IMItemTriggersNativeHandoff(InputMirrorSkillItem *item) {
    if (item.itemKind == InputMirrorItemKindHistoryAction) return NO;
    if (item.isNativeHandoffAction) return YES;
    return item.requiresNativeHandoff && item.itemKind != InputMirrorItemKindSkill &&
        item.itemKind != InputMirrorItemKindWorkflow && item.itemKind != InputMirrorItemKindFile &&
        item.itemKind != InputMirrorItemKindFolder;
}

- (void)rebuildSkillMenuRowsWithFilteredSkills:(NSArray<InputMirrorSkillItem *> *)filtered query:(NSString *)query triggerChar:(unichar)triggerChar {
    NSString *family = IMSkillAppFamilyKey(self.targetBundleID, self.targetAppName);
    [self rebuildCategoryTabViewsWithFamily:family];

    NSString *appDisplay = self.targetAppName.length ? self.targetAppName : @"原应用";
    BOOL isMention = (triggerChar == '@');
    InputMirrorSkillItem *handoffItem = [[InputMirrorSkillItem alloc] init];
    handoffItem.isNativeHandoffAction = YES;
    handoffItem.itemKind = InputMirrorItemKindNativeHandoff;
    if (isMention) {
        handoffItem.name = query.length > 0
            ? [NSString stringWithFormat:@"在 %@ 原生 @ 菜单打开「@%@」…", appDisplay, query]
            : [NSString stringWithFormat:@"在 %@ 原生 @ 菜单浏览全部…", appDisplay];
    } else {
        handoffItem.name = query.length > 0
            ? [NSString stringWithFormat:@"在 %@ 原生菜单运行「%C%@」…", appDisplay, triggerChar, query]
            : [NSString stringWithFormat:@"在 %@ 原生菜单浏览全部…", appDisplay];
    }

    NSMutableArray<InputMirrorSkillItem *> *allItems = [NSMutableArray arrayWithArray:filtered];
    [allItems addObject:handoffItem];
    self.skillMenuItems = allItems;

    self.skillMenuFooterTitle.stringValue = [@"↗ 转原窗口 · " stringByAppendingString:appDisplay];
    self.skillMenuFooterRow.toolTip = handoffItem.name;
    self.skillMenuFooterHint.stringValue = (self.availableSkillMenuCategories.count > 1)
        ? @"↵/Tab 确认 · ⇧Tab 分类"
        : (isMention ? @"↵/Tab 确认 · ⇧⌘2 原生" : @"↵/Tab 确认 · ⌘/ 原生");
    self.skillMenuFooterRow.rowIndex = (NSInteger)filtered.count;

    for (NSView *sub in [self.skillMenuListContainer.subviews copy]) {
        [sub removeFromSuperview];
    }

    NSRect parentFrame = self.panel.frame;
    CGFloat width = MIN(MAX(NSWidth(parentFrame) * 0.86, 390.0), 540.0);
    CGFloat contentH = filtered.count * kSkillMenuRowHeight + 8.0;
    self.skillMenuListContainer.frame = NSMakeRect(0, 0, width, MAX(contentH, 1.0));

    NSColor *accent = [self currentAccentColor];
    NSColor *textColor = [self currentTextColor];
    NSColor *muted = (self.style == InputMirrorStyleGlass) ? NSColor.secondaryLabelColor : [self currentMutedColor];
    NSColor *selBg = [accent colorWithAlphaComponent:0.16];

    NSMutableArray<InputMirrorSkillRowView *> *rowViews = [NSMutableArray arrayWithCapacity:filtered.count + 1];
    __weak InputMirrorController *weakSelf = self;

    for (NSUInteger i = 0; i < filtered.count; i++) {
        InputMirrorSkillItem *item = filtered[i];
        CGFloat rowY = contentH - 4.0 - (i + 1) * kSkillMenuRowHeight;
        InputMirrorSkillRowView *row = [[InputMirrorSkillRowView alloc] initWithFrame:NSMakeRect(0, rowY, width, kSkillMenuRowHeight)];
        row.autoresizingMask = NSViewWidthSizable;
        row.rowIndex = (NSInteger)i;
        row.selectionColor = selBg;
        row.onClick = ^(NSInteger idx) {
            [weakSelf confirmSkillMenuItemAtIndex:idx];
        };

        // SF Symbol icon matching item kind (file, folder, command, skill, conversation, MCP)
        NSString *symName = item.symbolName.length ? item.symbolName : (isMention ? @"doc.text" : @"sparkles");
        NSImage *symImg = IMCachedSkillSymbolImage(symName);
        if (symImg) {
            NSImageView *iconView = [[NSImageView alloc] initWithFrame:NSMakeRect(13.0, 12.0, 18.0, 18.0)];
            iconView.image = symImg;
            iconView.contentTintColor = (item.itemKind == InputMirrorItemKindFile || item.itemKind == InputMirrorItemKindFolder) ? muted : accent;
            [row addSubview:iconView];
        }

        NSString *prefix = item.insertPrefix.length ? item.insertPrefix : (isMention ? @"@" : @"/");
        NSString *primaryTitle = item.displayTitle.length ? item.displayTitle : [NSString stringWithFormat:@"%@%@", prefix, item.name];
        NSMutableAttributedString *titleAttr = [[NSMutableAttributedString alloc] initWithString:primaryTitle attributes:@{
            NSFontAttributeName: [NSFont systemFontOfSize:13.0 weight:NSFontWeightSemibold],
            NSForegroundColorAttributeName: (item.itemKind == InputMirrorItemKindFile || item.itemKind == InputMirrorItemKindConversation) ? textColor : accent
        }];
        if (item.displayDetail.length > 0) {
            NSAttributedString *detailAttr = [[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"  %@", item.displayDetail] attributes:@{
                NSFontAttributeName: [NSFont systemFontOfSize:11.5 weight:NSFontWeightRegular],
                NSForegroundColorAttributeName: muted
            }];
            [titleAttr appendAttributedString:detailAttr];
        }

        NSTextField *nameLabel = [NSTextField labelWithAttributedString:titleAttr];
        nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        nameLabel.frame = NSMakeRect(36.0, 21.0, width - 118.0, 17.0);
        nameLabel.autoresizingMask = NSViewWidthSizable;
        [row addSubview:nameLabel];

        NSString *badgeText = item.sourceLabel ?: @"";
        if (item.autoConfirmOnNativeHandoff && [badgeText isEqualToString:@"命令"]) {
            badgeText = @"命令 ↵";
        }
        if (badgeText.length > 0) {
            NSTextField *badge = IMCreateLabel(row, badgeText, [NSFont systemFontOfSize:10.5 weight:NSFontWeightMedium],
                NSMakeRect(width - 80.0, 22.0, 66.0, 15.0), NSViewMinXMargin);
            badge.textColor = muted;
            badge.alignment = NSTextAlignmentRight;

        }

        NSString *fallbackDesc = isMention ? @"回车或 Tab 插入引用标签" : @"回车或 Tab 确认";
        NSString *desc = item.summary.length ? item.summary : fallbackDesc;
        NSTextField *descLabel = IMCreateLabel(row, desc, [NSFont systemFontOfSize:11.0 weight:NSFontWeightRegular],
            NSMakeRect(36.0, 4.0, width - 50.0, 15.0), NSViewWidthSizable);
        descLabel.textColor = [textColor colorWithAlphaComponent:0.66];
        descLabel.lineBreakMode = NSLineBreakByTruncatingTail;


        [self.skillMenuListContainer addSubview:row];
        [rowViews addObject:row];
    }

    [rowViews addObject:self.skillMenuFooterRow];
    self.skillMenuRowViews = rowViews;

    [self repositionSkillMenuPanel];
    if (filtered.count > 0) {
        CGFloat topY = MAX(0.0, NSHeight(self.skillMenuListContainer.frame) - NSHeight(self.skillMenuScroll.contentView.bounds));
        [self.skillMenuScroll.contentView scrollToPoint:NSMakePoint(0, topY)];
        [self.skillMenuScroll reflectScrolledClipView:self.skillMenuScroll.contentView];
    }
    self.skillMenuSelectionIsExplicit = NO;
    NSUInteger localIndex = [filtered indexOfObjectPassingTest:^BOOL(InputMirrorSkillItem *item, NSUInteger idx, BOOL *stop) {
        return !IMItemTriggersNativeHandoff(item);
    }];
    if (localIndex != NSNotFound) {
        [self selectSkillMenuRow:(NSInteger)localIndex scrollToVisible:localIndex > 0];
    } else {
        self.skillMenuSelectedIndex = -1;
        self.skillMenuFooterRow.selectedRow = NO;
    }
}

- (void)selectSkillMenuRow:(NSInteger)index scrollToVisible:(BOOL)scrollToVisible {
    if (!self.skillMenuRowViews.count) return;
    NSInteger count = (NSInteger)self.skillMenuRowViews.count;
    NSInteger clamped = ((index % count) + count) % count;
    self.skillMenuSelectedIndex = clamped;
    for (NSInteger i = 0; i < count; i++) {
        self.skillMenuRowViews[(NSUInteger)i].selectedRow = (i == clamped);
    }
    if (scrollToVisible && clamped < count - 1) {
        InputMirrorSkillRowView *targetRow = self.skillMenuRowViews[(NSUInteger)clamped];
        [self.skillMenuListContainer scrollRectToVisible:targetRow.frame];
    }
}

// When the caret is inside a larger literal, an empty prefix match is not an active picker.
- (BOOL)retainUnmatchedTrigger:(InputMirrorSkillTrigger)trigger candidates:(NSArray<InputMirrorSkillItem *> *)candidates {
    NSString *text = self.textView.string;
    NSUInteger end = NSMaxRange(trigger.tokenRange);
    if (end < text.length && !IMIsChipTokenTerminator([text characterAtIndex:end])) return NO;
    if ([self.confirmedChipSet containsObject:[text substringWithRange:trigger.tokenRange]]) return NO;
    if (trigger.triggerChar == '$') {
        if ([IMSkillAppFamilyKey(self.targetBundleID, self.targetAppName) isEqualToString:@"codex"]) return YES;
        for (InputMirrorSkillItem *item in candidates) if ([item.insertPrefix isEqualToString:@"$"]) return YES;
        return NO;
    }
    if (trigger.triggerChar == '/') {
        NSString *before = [text substringToIndex:trigger.tokenRange.location];
        return candidates.count && ![before stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length;
    }
    return YES;
}

- (void)refreshSkillMenuForCurrentText {
    if (!self.panel.visible || (!self.panel.isKeyWindow && !self.previewMode && !self.inPreviewSample)) {
        [self hideSkillMenu];
        return;
    }
    NSString *rawText = self.textView.string ?: @"";
    NSRange sel = self.textView.selectedRange;
    NSString *parseText = rawText;
    NSRange parseSel = sel;
    NSString *imeRawLatin = @"";

    // Keep the @ / / / $ popover smoothly open during Chinese Pinyin IME composition instead of flashing closed!
    if (self.textView.hasMarkedText) {
        NSRange marked = self.textView.markedRange;
        if (marked.location != NSNotFound && NSMaxRange(marked) <= rawText.length) {
            NSString *markedStr = [rawText substringWithRange:marked];
            NSMutableString *compact = [NSMutableString stringWithCapacity:markedStr.length];
            for (NSUInteger i = 0; i < markedStr.length; i++) {
                unichar c = [markedStr characterAtIndex:i];
                if (!IMIsTriggerBoundaryChar(c) && c != '\'' && c != 0x2019) {
                    [compact appendFormat:@"%C", c];
                }
            }
            imeRawLatin = compact;
            NSMutableString *committedOnly = [rawText mutableCopy];
            [committedOnly deleteCharactersInRange:marked];
            parseText = committedOnly;
            parseSel = NSMakeRange(marked.location, 0);
        } else {
            return;
        }
    }

    NSString *query = nil;
    InputMirrorSkillTrigger trigger = InputMirrorParseSkillTrigger(parseText, parseSel, &query);
    if (!trigger.active) {
        self.dismissedSkillTriggerLocation = NSNotFound;
        self.lastCategoryTriggerChar = 0;
        self.activeSkillMenuCategoryKey = @"all";
        [self hideSkillMenu];
        return;
    }
    if (self.dismissedSkillTriggerLocation == trigger.tokenRange.location) {
        return;
    }

    // Ignore clear literals even when an installed skill's description mentions them.
    BOOL currencyOrVariable = trigger.triggerChar == '$' && query.length &&
        (([query characterAtIndex:0] >= '0' && [query characterAtIndex:0] <= '9') ||
         (query.length >= 2 && [query rangeOfString:@"^[A-Z_][A-Z0-9_]*$" options:NSRegularExpressionSearch].location != NSNotFound));
    BOOL inlinePath = trigger.triggerChar == '/' && query.length && trigger.tokenRange.location > 0 &&
        [[parseText substringToIndex:trigger.tokenRange.location] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length &&
        [NSFileManager.defaultManager fileExistsAtPath:[parseText substringWithRange:trigger.tokenRange]];
    if (currencyOrVariable || inlinePath) {
        [self hideSkillMenu];
        return;
    }

    if (self.lastCategoryTriggerChar != trigger.triggerChar) {
        self.lastCategoryTriggerChar = trigger.triggerChar;
        self.activeSkillMenuCategoryKey = @"all";
    }

    NSArray<InputMirrorSkillItem *> *candidates = nil;
    if (trigger.triggerChar == '@') {
        candidates = [self mentionsForActiveApp];
    } else if (trigger.triggerChar == '$') {
        candidates = [self skillsForActiveApp];
    } else {
        candidates = [self slashAndSkillCandidatesForActiveApp];
    }

    self.availableSkillMenuCategories = [self categoriesForCandidates:candidates triggerChar:trigger.triggerChar];
    if (![self.availableSkillMenuCategories containsObject:(self.activeSkillMenuCategoryKey ?: @"all")]) {
        self.activeSkillMenuCategoryKey = @"all";
    }

    NSString *effectiveQuery = query ?: @"";
    NSArray<InputMirrorSkillItem *> *filtered = nil;
    if (imeRawLatin.length > 0) {
        NSString *tryCombined = [effectiveQuery stringByAppendingString:imeRawLatin];
        NSArray<InputMirrorSkillItem *> *imeFiltered = [self curateItems:candidates
                                                             forCategory:self.activeSkillMenuCategoryKey
                                                                   query:tryCombined
                                                             triggerChar:trigger.triggerChar];
        if (imeFiltered.count > 0) {
            filtered = imeFiltered;
            effectiveQuery = tryCombined;
        }
    }
    if (!filtered) {
        filtered = [self curateItems:candidates
                         forCategory:self.activeSkillMenuCategoryKey
                               query:effectiveQuery
                         triggerChar:trigger.triggerChar];
    }

    // Unmatched picker text remains editable until Escape. Ordinary literals keep Return-to-send.
    if (filtered.count == 0 && effectiveQuery.length > 0 && !self.textView.hasMarkedText &&
        !self.candidateLoadInFlight) {
        BOOL retain = [self retainUnmatchedTrigger:trigger candidates:candidates];
        [self hideSkillMenu];
        if (retain) {
            self.activeSkillTrigger = trigger;
            self.hasUnmatchedActiveSkillQuery = YES;
            [self updateHeaderSummaryLabelForText:rawText];
        }
        return;
    }

    if (self.hasUnmatchedActiveSkillQuery) {
        self.hasUnmatchedActiveSkillQuery = NO;
        [self updateHeaderSummaryLabelForText:rawText];
    }
    self.activeSkillTrigger = trigger;
    NSString *firstKey = filtered.firstObject.name ?: @"";
    NSString *lastKey = filtered.lastObject.name ?: @"";
    NSString *sig = [NSString stringWithFormat:@"%C|%@|%@|%lu|%@|%@|%@|%.0f|%lu",
                     trigger.triggerChar,
                     self.activeSkillMenuCategoryKey ?: @"all",
                     effectiveQuery,
                     (unsigned long)filtered.count,
                     firstKey,
                     lastKey,
                     self.targetAppName ?: @"",
                     NSWidth(self.panel.frame),
                     (unsigned long)self.availableSkillMenuCategories.count];
    if (self.skillMenuPanel.visible && [sig isEqualToString:self.lastRenderedSkillMenuSignature]) {
        [self repositionSkillMenuPanel];
        return;
    }
    self.lastRenderedSkillMenuSignature = sig;
    [self rebuildSkillMenuRowsWithFilteredSkills:filtered query:effectiveQuery triggerChar:trigger.triggerChar];
    if (!self.skillMenuPanel.visible) {
        [self.skillMenuPanel orderFrontRegardless];
    }
}

- (void)refreshSkillMenuAfterCandidateLoad {
    NSInteger index = self.skillMenuSelectedIndex;
    BOOL wasExplicit = self.skillMenuSelectionIsExplicit;
    BOOL hadUnselectedChoices = self.skillMenuPanel.visible && index < 0 && self.skillMenuItems.count > 1 &&
        [self.skillMenuItems indexOfObjectPassingTest:^BOOL(InputMirrorSkillItem *item, NSUInteger idx, BOOL *stop) {
            return !IMItemTriggersNativeHandoff(item);
        }] != NSNotFound;
    InputMirrorSkillItem *selected = self.skillMenuPanel.visible && index >= 0 && index < (NSInteger)self.skillMenuItems.count
        ? self.skillMenuItems[(NSUInteger)index] : nil;
    self.lastRenderedSkillMenuSignature = nil;
    [self refreshSkillMenuForCurrentText];
    if (!selected && !hadUnselectedChoices) return;
    for (NSUInteger i = 0; i < self.skillMenuItems.count; i++) {
        InputMirrorSkillItem *item = self.skillMenuItems[i];
        if (selected && item.itemKind == selected.itemKind && [item.name isEqualToString:selected.name] &&
            [(item.filePath ?: @"") isEqualToString:(selected.filePath ?: @"")] &&
            [(item.insertPrefix ?: @"") isEqualToString:(selected.insertPrefix ?: @"")]) {
            [self selectSkillMenuRow:(NSInteger)i scrollToVisible:YES];
            self.skillMenuSelectionIsExplicit = wasExplicit;
            return;
        }
    }
    // Never transfer a confirmation to another row (including a native command),
    // or to Submit, when a background scan removes the highlighted item.
    self.skillMenuSelectedIndex = -1;
    for (InputMirrorSkillRowView *row in self.skillMenuRowViews) row.selectedRow = NO;
    if (!self.skillMenuPanel.visible && !self.hasUnmatchedActiveSkillQuery) {
        self.skillConfirmationHint = @"候选已更新 · 回车继续编辑";
        [self updateHeaderSummaryLabelForText:self.textView.string];
    }
}

- (BOOL)handleSkillMenuKeyDown:(NSEvent *)event {
    if (self.historyPanel.visible) {
        return [self handleHistoryPanelKeyDown:event];
    }
    unsigned short keyCode = event.keyCode;
    NSEventModifierFlags mods = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
    BOOL hasCmd = (mods & NSEventModifierFlagCommand) != 0;
    BOOL hasOpt = (mods & NSEventModifierFlagOption) != 0;
    BOOL hasCtrl = (mods & NSEventModifierFlagControl) != 0;
    BOOL hasShift = (mods & NSEventModifierFlagShift) != 0;
    BOOL hasMods = (hasCmd || hasOpt || hasCtrl || hasShift);
    BOOL plainReturn = !hasMods && (keyCode == kVK_Return || keyCode == kVK_ANSI_KeypadEnter);
    if (plainReturn) {
        // A key queued before the editing window lost focus cannot authorize sending.
        if (!self.panel.visible || (!self.panel.isKeyWindow && !self.previewMode && !self.inPreviewSample)) return YES;
        BOOL wasVisible = self.skillMenuPanel.visible;
        if (!wasVisible && !self.hasUnmatchedActiveSkillQuery && self.skillConfirmationHint) {
            self.skillConfirmationHint = nil;
            self.syncStatusMessage = @"回车发送 · Shift+回车换行";
            [self updateHeaderSummaryLabelForText:self.textView.string];
            return YES;
        }
        // Recheck the actual editor value. If a focus transition hid the choices,
        // or the visible list no longer describes this token, present the new state first.
        NSString *shownSignature = self.lastRenderedSkillMenuSignature;
        [self refreshSkillMenuForCurrentText];
        if (wasVisible != self.skillMenuPanel.visible ||
            (wasVisible && ![shownSignature isEqualToString:self.lastRenderedSkillMenuSignature])) return YES;
    }
    if (!hasMods && self.hasUnmatchedActiveSkillQuery) {
        if (keyCode == kVK_Escape) {
            self.dismissedSkillTriggerLocation = self.activeSkillTrigger.tokenRange.location;
            self.skillConfirmationHint = nil;
            [self hideSkillMenu];
            [self resumeEditingAfterPopoverAction];
            return YES;
        }
        if (plainReturn || keyCode == kVK_Tab) return YES;
    }
    if (!self.skillMenuPanel.visible || !self.skillMenuItems.count) return NO;

    // Category filter tab switching: Shift+Tab, Ctrl+Tab, or Option+Left/Right
    if (self.availableSkillMenuCategories.count > 1) {
        if (keyCode == kVK_Tab && (hasShift || hasCtrl) && !hasCmd && !hasOpt) {
            [self cycleSkillMenuCategoryByDelta:(hasShift && !hasCtrl) ? -1 : 1];
            return YES;
        }
        if ((keyCode == kVK_RightArrow || keyCode == kVK_LeftArrow) && hasOpt && !hasCmd && !hasCtrl && !hasShift) {
            [self cycleSkillMenuCategoryByDelta:(keyCode == kVK_RightArrow) ? 1 : -1];
            return YES;
        }
    }

    if (keyCode == kVK_DownArrow && !hasMods) {
        self.skillMenuSelectionIsExplicit = YES;
        [self selectSkillMenuRow:self.skillMenuSelectedIndex + 1 scrollToVisible:YES];
        return YES;
    }
    if (keyCode == kVK_UpArrow && !hasMods) {
        self.skillMenuSelectionIsExplicit = YES;
        NSInteger index = self.skillMenuSelectedIndex < 0 ? (NSInteger)self.skillMenuItems.count - 1 : self.skillMenuSelectedIndex - 1;
        [self selectSkillMenuRow:index scrollToVisible:YES];
        return YES;
    }
    if ((keyCode == kVK_Return || keyCode == kVK_ANSI_KeypadEnter || keyCode == kVK_Tab) && !hasMods) {
        NSInteger index = self.skillMenuSelectedIndex;
        if (index < 0 || index >= (NSInteger)self.skillMenuItems.count ||
            (IMItemTriggersNativeHandoff(self.skillMenuItems[(NSUInteger)index]) && !self.skillMenuSelectionIsExplicit)) {
            self.skillMenuFooterHint.stringValue = @"↑↓ 选择 · Esc 退出选词";
            return YES;
        }
        [self confirmSkillMenuItemAtIndex:index];
        return YES;
    }
    if (keyCode == kVK_Escape && !hasMods) {
        self.dismissedSkillTriggerLocation = self.activeSkillTrigger.tokenRange.location;
        [self hideSkillMenu];
        [self resumeEditingAfterPopoverAction];
        return YES;
    }
    return NO;
}

- (BOOL)handleAtomicChipBackspace {
    if (self.skillMenuPanel.visible || !self.confirmedChipSet.count) return NO;
    NSRange sel = self.textView.selectedRange;
    if (sel.length != 0 || sel.location == 0) return NO;
    NSString *text = self.textView.string ?: @"";
    if (sel.location > text.length) return NO;

    NSUInteger caret = sel.location;
    NSUInteger tokenEnd = caret;
    if (tokenEnd > 0 && [text characterAtIndex:tokenEnd - 1] == ' ') {
        tokenEnd--;
    }
    if (tokenEnd == 0) return NO;

    NSInteger scan = (NSInteger)tokenEnd - 1;
    while (scan >= 0 && !IMIsChipTokenTerminator([text characterAtIndex:(NSUInteger)scan])) {
        unichar ch = [text characterAtIndex:(NSUInteger)scan];
        if (ch == '@' || ch == '$' || ch == '/') {
            if (scan == 0 || IMIsNativeChipPrefixBoundary([text characterAtIndex:(NSUInteger)(scan - 1)])) {
                NSUInteger start = (NSUInteger)scan;
                NSString *candidate = [text substringWithRange:NSMakeRange(start, tokenEnd - start)];
                if ([self.confirmedChipSet containsObject:candidate]) {
                    NSRange deleteRange = NSMakeRange(start, caret - start);
                    [self.textView applyUndoableReplacementInRange:deleteRange
                                                        withString:@""
                                                      newSelection:NSMakeRange(start, 0)];
                    return YES;
                }
            }
        }
        scan--;
    }
    return NO;
}

- (void)resumeEditingAfterPopoverAction {
    if (!self.panel.visible) return;
    if (!self.previewMode && !self.panel.isKeyWindow) [self.panel makeKeyWindow];
    [self.panel makeFirstResponder:self.textView];
}

- (void)confirmSkillMenuItemAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)self.skillMenuItems.count) return;
    InputMirrorSkillItem *item = self.skillMenuItems[(NSUInteger)index];
    if (item.itemKind == InputMirrorItemKindHistoryAction) {
        BOOL hadActiveTrigger = self.activeSkillTrigger.active;
        NSRange tokenRange = self.activeSkillTrigger.tokenRange;
        NSString *currentText = self.textView.string ?: @"";
        [self hideSkillMenu];
        if (hadActiveTrigger && NSMaxRange(tokenRange) <= currentText.length) {
            [self.textView applyUndoableReplacementInRange:tokenRange
                                                withString:@""
                                              newSelection:NSMakeRange(tokenRange.location, 0)];
        }
        [self showHistoryPanel];
        return;
    }
    if (item.isNativeHandoffAction) {
        if (self.activeSkillTrigger.triggerChar == '@') {
            [self handoffToNativeMentionMenu];
        } else {
            [self handoffToNativeSlashMenu];
        }
        return;
    }
    if (!self.activeSkillTrigger.active) return;

    NSRange tokenRange = self.activeSkillTrigger.tokenRange;
    NSString *currentText = self.textView.string ?: @"";
    if (NSMaxRange(tokenRange) > currentText.length) {
        [self hideSkillMenu];
        return;
    }

    // Ensure a clean whitespace boundary before '@', '$', or '/' when preceded by CJK text
    // so Codex & Antigravity's /(?:^|[\s([{])[@$/]/ parser always activates!
    BOOL needsLeadingSpace = (tokenRange.location > 0 &&
                              !IMIsNativeChipPrefixBoundary([currentText characterAtIndex:tokenRange.location - 1]));
    NSString *lead = needsLeadingSpace ? @" " : @"";

    NSString *fallbackPrefix = [NSString stringWithFormat:@"%C", self.activeSkillTrigger.triggerChar];
    NSString *prefix = item.insertPrefix.length ? item.insertPrefix : fallbackPrefix;
    unichar effectiveTrigChar = prefix.length ? [prefix characterAtIndex:0] : self.activeSkillTrigger.triggerChar;

    if (IMItemTriggersNativeHandoff(item)) {
        NSString *nativeToken = (item.itemKind == InputMirrorItemKindConversation || [item.sourceLabel isEqualToString:@"对话"])
            ? IMNativeMentionQueryToken(item.name)
            : item.name;
        NSString *core = [NSString stringWithFormat:@"%@%@", prefix, nativeToken.length ? nativeToken : item.name];
        NSString *insertion = [lead stringByAppendingString:core];
        NSUInteger resolvedTrigLoc = tokenRange.location + lead.length;
        [self hideSkillMenu];
        [self.textView applyUndoableReplacementInRange:tokenRange
                                            withString:insertion
                                          newSelection:NSMakeRange(tokenRange.location + insertion.length, 0)];
        [self handoffToNativeMenuWithTriggerChar:effectiveTrigChar
                         explicitTriggerLocation:resolvedTrigLoc
                            autoConfirmSelection:item.autoConfirmOnNativeHandoff];
        return;
    }

    NSString *chipToken = [NSString stringWithFormat:@"%@%@", prefix, item.name];
    [self.confirmedChipSet addObject:chipToken];
    [self rememberAliasesForChip:chipToken item:item];
    NSString *insertion = [NSString stringWithFormat:@"%@%@ ", lead, chipToken];
    [self hideSkillMenu];
    [self.textView applyUndoableReplacementInRange:tokenRange
                                        withString:insertion
                                      newSelection:NSMakeRange(tokenRange.location + insertion.length, 0)];
    self.skillConfirmationHint = @"已插入 · 续写或回车确认";
    [self updateHeaderSummaryLabelForText:self.textView.string];
    [self resumeEditingAfterPopoverAction];
}

- (void)rememberAliasesForChip:(NSString *)token item:(InputMirrorSkillItem *)item {
    if (!self.confirmedChipAliases) self.confirmedChipAliases = NSMutableDictionary.new;
    NSMutableSet *aliases = [NSMutableSet setWithObject:token];
    for (NSString *raw in @[item.name ?: @"", item.displayTitle ?: @""]) {
        NSString *label = raw;
        if ([label hasPrefix:@"@"] || [label hasPrefix:@"$"] || [label hasPrefix:@"/"]) label = [label substringFromIndex:1];
        if (label.length) {
            [aliases addObject:label];
            [aliases addObject:[NSString stringWithFormat:@"%C%@", [token characterAtIndex:0], label]];
        }
    }
    self.confirmedChipAliases[token] = aliases.allObjects;
}

- (void)handoffToNativeSlashMenu {
    [self handoffToNativeMenuWithTriggerChar:'/' explicitTriggerLocation:NSNotFound autoConfirmSelection:NO];
}

- (void)handoffToNativeMentionMenu {
    [self handoffToNativeMenuWithTriggerChar:'@' explicitTriggerLocation:NSNotFound autoConfirmSelection:NO];
}

- (void)handoffToNativeMenuWithTriggerChar:(unichar)defaultTriggerChar
                   explicitTriggerLocation:(NSUInteger)explicitTriggerLocation
                      autoConfirmSelection:(BOOL)autoConfirmSelection {
    [self beginTxDiagnosticEntry:@"native_handoff"];
    NSString *current = [self.textView.string copy] ?: @"";
    NSRange sel = self.textView.selectedRange;
    NSString *handoffText = current;
    BOOL wantsMention = (defaultTriggerChar == '@');
    NSUInteger resolvedTrigLoc = explicitTriggerLocation;

    if (resolvedTrigLoc == NSNotFound || resolvedTrigLoc >= current.length) {
        InputMirrorSkillTrigger trigger = InputMirrorParseSkillTrigger(current, sel, NULL);
        BOOL triggerMatches = trigger.active && (wantsMention ? (trigger.triggerChar == '@') : (trigger.triggerChar == '/' || trigger.triggerChar == '$'));
        if (triggerMatches) {
            if (trigger.tokenRange.location > 0 &&
                !IMIsNativeChipPrefixBoundary([current characterAtIndex:trigger.tokenRange.location - 1])) {
                NSMutableString *spaced = [current mutableCopy];
                [spaced insertString:@" " atIndex:trigger.tokenRange.location];
                handoffText = spaced;
                resolvedTrigLoc = trigger.tokenRange.location + 1;
                [self discardActiveMarkedTextIfNeeded];
                [self.textView setString:handoffText];
                [self.textView setSelectedRange:NSMakeRange(handoffText.length, 0)];
            } else {
                resolvedTrigLoc = trigger.tokenRange.location;
            }
        } else {
            NSString *trigStr = [NSString stringWithFormat:@"%C", defaultTriggerChar];
            if (current.length == 0) {
                resolvedTrigLoc = 0;
                handoffText = trigStr;
            } else if (IMIsTriggerBoundaryChar([current characterAtIndex:current.length - 1])) {
                resolvedTrigLoc = current.length;
                handoffText = [current stringByAppendingString:trigStr];
            } else {
                resolvedTrigLoc = current.length + 1;
                handoffText = [current stringByAppendingFormat:@" %@", trigStr];
            }
            [self discardActiveMarkedTextIfNeeded];
            [self.textView setString:handoffText];
            [self.textView setSelectedRange:NSMakeRange(handoffText.length, 0)];
        }
    }

    self.lastNativeHandoffAutoConfirmed = autoConfirmSelection;
    [self hideSkillMenu];
    [self.liveSyncTimer invalidate];
    self.liveSyncTimer = nil;
    self.hasLocalEditsPendingSync = YES;
    [self saveCurrentDraftIfNeeded];
    self.suppressResignSync = YES;
    self.inPreviewSample = NO;
    self.explicitlyDismissedUntilUserAction = NO;
    self.awaitingNativeMenuSelection = !autoConfirmSelection;
    self.sendCloseCooldownUntil = NSProcessInfo.processInfo.systemUptime + 1.0;
    [self clearDismissedElement];
    if (self.targetElement) {
        self.dismissedElement = (AXUIElementRef)CFRetain(self.targetElement);
        self.dismissedTextSnapshot = autoConfirmSelection ? @"" : handoffText;
    }
    [self hidePanel];
    self.suppressResignSync = NO;

    if (wantsMention && self.onNativeMentionHandoff) {
        self.onNativeMentionHandoff(handoffText);
        [self recordEarlyTxOutcome:@"COMMITTED_HANDOFF"];
        return;
    }
    if (self.onNativeSlashHandoff) {
        self.onNativeSlashHandoff(handoffText);
        [self recordEarlyTxOutcome:@"COMMITTED_HANDOFF"];
        return;
    }
    [self flushLocalEditsToTargetAndSend:NO
                    forceKeystrokeEvents:YES
                         triggerLocation:resolvedTrigLoc
                    autoConfirmSelection:autoConfirmSelection];
}

static BOOL IMSegmentsContainNativeChip(NSArray<InputMirrorSyncSegment *> *segments) {
    for (InputMirrorSyncSegment *seg in segments) {
        if (seg.isNativeChip) return YES;
    }
    return NO;
}

- (void)pushLiveEditsToTarget {
    InputMirrorDraft *owned = self.unsyncedDrafts[[self currentDraftKey] ?: @""];
    if (owned.unverifiedWritePending || owned.writeVerifiedRevisionID || owned.dispatchedElement) return;
    if (!self.targetElement || self.targetPID <= 0 || [self isSyncCurrentlyInFlight] || self.textView.hasMarkedText) return;
    if ([self pendingSubmissionForCurrentPayload]) return;
    if (![self syncInputIsFocused:self.targetElement pid:self.targetPID]) return;
    NSString *text = self.textView.string ?: @"";
    NSString *prev = self.lastSyncedToTargetText ?: @"";
    if ([text isEqualToString:prev]) {
        self.hasLocalEditsPendingSync = NO;
        [self clearDraftForKey:[self currentDraftKey]];
        return;
    }

    // Selected references remain local until one whole-message paste on send/dismiss.
    if (self.confirmedChipSet.count > 0 &&
        IMSegmentsContainNativeChip(InputMirrorBuildSyncSegments(text, self.confirmedChipSet))) {
        return;
    }
    // Codex owns editor state in its web composer; publish edits through native input events on flush.
    if ([IMSkillAppFamilyKey(self.targetBundleID, self.targetAppName) isEqualToString:@"codex"]) {
        self.targetSupportsLiveAXWrite = NO;
    }

    // Skip repeated synchronous AX IPC on every keystroke once we know this target (e.g. Electron/Chromium contenteditable)
    // does not accept unfocused AXValue writes; draft stays safely preserved in unsyncedDrafts and flushes on Enter/Close.
    if (!self.targetSupportsLiveAXWrite) {
        self.syncStatusMessage = @"待填入 · 回车发送";
        [self updateHeaderSummaryLabelForText:text];
        return;
    }
    AXUIElementSetMessagingTimeout(self.targetElement, kMirrorAXPollTimeoutSeconds);
    if (!IMAxIsAttributeSettable(self.targetElement, kAXValueAttribute)) {
        self.targetSupportsLiveAXWrite = NO;
        self.syncStatusMessage = @"待填入 · 回车发送";
        [self updateHeaderSummaryLabelForText:text];
        return;
    }

    AXError err = AXUIElementSetAttributeValue(self.targetElement, kAXValueAttribute, (__bridge CFStringRef)text);
    if (err == kAXErrorSuccess) {
        NSString *readBack = IMAxReadTextValue(self.targetElement, NULL);
        if ([readBack isEqualToString:text]) {
            self.lastSyncedToTargetText = text;
            self.hasLocalEditsPendingSync = NO;
            self.syncStatusMessage = nil;
            [self updateHeaderSummaryLabelForText:text];
            [self clearDraftForKey:[self currentDraftKey]];
            NSRange sel = self.textView.selectedRange;
            CFRange cfRange = CFRangeMake((CFIndex)sel.location, (CFIndex)sel.length);
            AXValueRef rangeVal = AXValueCreate(kAXValueCFRangeType, &cfRange);
            if (rangeVal) {
                AXUIElementSetAttributeValue(self.targetElement, kAXSelectedTextRangeAttribute, rangeVal);
                CFRelease(rangeVal);
            }
            return;
        }
    }
    if (err != kAXErrorCannotComplete) {
        self.targetSupportsLiveAXWrite = NO;
    }
    self.syncStatusMessage = @"待填入 · 回车发送";
    [self updateHeaderSummaryLabelForText:text];
}

static NSArray<NSDictionary<NSPasteboardType, NSData *> *> *IMSnapshotPasteboard(NSPasteboard *pb) {
    if (!pb) return @[];
    NSMutableArray<NSDictionary<NSPasteboardType, NSData *> *> *snap = [NSMutableArray array];
    for (NSPasteboardItem *item in pb.pasteboardItems) {
        NSMutableDictionary<NSPasteboardType, NSData *> *dict = [NSMutableDictionary dictionary];
        for (NSPasteboardType t in item.types) {
            NSData *d = [item dataForType:t];
            if (d) dict[t] = d;
        }
        if (dict.count) [snap addObject:dict];
    }
    return snap;
}

static void IMRestorePasteboardSnapshot(NSPasteboard *pb, NSArray<NSDictionary<NSPasteboardType, NSData *> *> *snap) {
    if (!pb) return;
    [pb clearContents];
    if (!snap.count) return;
    NSMutableArray<NSPasteboardItem *> *items = [NSMutableArray arrayWithCapacity:snap.count];
    for (NSDictionary<NSPasteboardType, NSData *> *dict in snap) {
        NSPasteboardItem *item = [[NSPasteboardItem alloc] init];
        for (NSPasteboardType t in dict) {
            [item setData:dict[t] forType:t];
        }
        [items addObject:item];
    }
    [pb writeObjects:items];
}

static NSMutableDictionary<NSString *, IMPasteboardLease *> *IMClipboardLeases(void) {
    static NSMutableDictionary *leases;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ leases = NSMutableDictionary.new; });
    return leases;
}

static void IMForgetClipboardLease(IMPasteboardLease *lease) {
    if (!lease) return;
    if (IMClipboardLeases()[lease.pasteboard.name] == lease)
        [IMClipboardLeases() removeObjectForKey:lease.pasteboard.name];
    lease.originalSnapshot = nil;
    lease.lastProvider.invalidated = YES;
    lease.lastProvider.payload = nil;
    lease.lastIssuedProvider = nil;
    lease.expectedTextPayload = nil;
    lease.window = nil;
    lease.element = nil;
}

// The change count is also checked before the very first synthetic write, which
// can occur after the snapshot. A newer user copy always owns the board.
static BOOL IMClipboardLeaseCurrent(IMPasteboardLease *lease) {
    if (!lease || IMClipboardLeases()[lease.pasteboard.name] != lease) return NO;
    NSInteger expected = lease.ownedChangeCount < 0 ? lease.baselineChangeCount : lease.ownedChangeCount;
    if (lease.pasteboard.changeCount == expected) return YES;
    IMForgetClipboardLease(lease);
    return NO;
}

static BOOL IMRestoreClipboardLease(IMPasteboardLease *lease, BOOL manual) {
    if (!IMClipboardLeaseCurrent(lease) || (!manual && lease.taintedByPriorUnsettledPaste)) return NO;
    if (lease.ownedChangeCount >= 0)
        IMRestorePasteboardSnapshot(lease.pasteboard, lease.originalSnapshot);
    IMForgetClipboardLease(lease);
    return YES;
}

static BOOL IMClipboardTargetMatches(IMPasteboardLease *lease, pid_t pid, id window, id element, NSString *scope, NSString *key);

// An old queued Cmd+V resolves the pasteboard when its target eventually runs.
// Publishing a second window's draft could therefore paste it into the first.
static BOOL IMMayPublishClipboard(IMAttachmentReplayContext *context, NSPasteboard *board) {
    if (!board) return NO;
    IMPasteboardLease *previous = IMClipboardLeases()[board.name];
    if (previous == context.lease || !IMClipboardLeaseCurrent(previous) ||
        (!previous.unsettled && !previous.taintedByPriorUnsettledPaste)) return YES;
    // Retrying a suspended paste is an explicit action on the exact original editor.
    // An invalidated event may still be queued, and empty bodies cannot identify attachments.
    if (context.explicitRecovery && !context.attachments.count && !previous.hasAttachments &&
        !previous.lastIssuedProvider.invalidated && context.txPayload.length &&
        [context.retainedElement isEqual:previous.element] && [context.txPayload isEqual:previous.expectedTextPayload] &&
        IMClipboardTargetMatches(previous, context.txPID, context.expectedWindow, context.retainedElement,
            context.txContextKey, context.draftKey)) return YES;
    context.owner.retainedClipboardLease = previous;
    IMNeutralizeClipboardLease(previous, YES);
    return NO;
}

static BOOL IMBindAttachmentReplay(IMAttachmentReplayContext *context, NSPasteboard *board) {
    if (!IMMayPublishClipboard(context, board)) return NO;
    IMPasteboardLease *previous = IMClipboardLeases()[board.name];
    BOOL inherited = IMClipboardLeaseCurrent(previous) && previous.ownedChangeCount >= 0;
    IMPasteboardLease *lease = IMPasteboardLease.new;
    lease.pasteboard = board;
    lease.baselineChangeCount = board.changeCount;
    lease.ownedChangeCount = inherited ? previous.ownedChangeCount : -1;
    lease.originalSnapshot = inherited ? previous.originalSnapshot : IMSnapshotPasteboard(board);
    lease.taintedByPriorUnsettledPaste = inherited && (previous.unsettled || previous.taintedByPriorUnsettledPaste);
    if (inherited) {
        lease.lastProvider = previous.lastProvider;
        previous.lastProvider = nil;
    }
    IMForgetClipboardLease(previous);
    IMClipboardLeases()[board.name] = lease;
    context.pasteboard = board;
    context.lease = lease;
    context.owner.retainedClipboardLease = lease;
    return YES;
}

static BOOL IMInstallClipboardProvider(IMPasteboardLease *lease, NSDictionary *payload, BOOL invalidated) {
    if (!payload.count || !IMClipboardLeaseCurrent(lease)) return NO;
    IMDeferredPasteboardProvider *provider = IMDeferredPasteboardProvider.new;
    provider.invalidated = invalidated;
    provider.payload = invalidated ? nil : payload;
    provider.advertisedTypes = payload.allKeys;
    NSPasteboardItem *item = NSPasteboardItem.new;
    if (![item setDataProvider:provider forTypes:provider.advertisedTypes]) return NO;
    NSPasteboard *board = lease.pasteboard;
    lease.ownedChangeCount = [board clearContents];
    lease.lastProvider = provider;
    if (![board writeObjects:@[item]]) return NO;
    lease.ownedChangeCount = board.changeCount;
    return YES;
}

static void IMNeutralizeClipboardLease(IMPasteboardLease *lease, BOOL leavingTarget) {
    if (!IMClipboardLeaseCurrent(lease)) return;
    IMDeferredPasteboardProvider *provider = lease.lastProvider;
    if (!provider) return;
    @synchronized (provider) {
        provider.invalidated = YES;
        provider.payload = nil;
    }
    if (leavingTarget && provider.providedPayload && lease.ownedChangeCount >= 0) {
        // A clipboard manager may already have cached any advertised type.
        NSMutableDictionary *empty = NSMutableDictionary.new;
        for (NSString *type in provider.advertisedTypes) empty[type] = NSData.data;
        if (!IMInstallClipboardProvider(lease, empty, YES) && IMClipboardLeaseCurrent(lease))
            lease.ownedChangeCount = [lease.pasteboard clearContents];
    }
}

static NSDictionary *IMAttachmentClipboardPayload(NSPasteboard *board, InputMirrorAttachment *attachment) {
    NSURL *url = attachment.fileURL;
    if (!url) return nil;
    if (attachment.isTemporaryFile || IMIsRasterImageExtension(url.pathExtension)) {
        NSData *png = IMPNGDataFromImage([[NSImage alloc] initWithContentsOfURL:url]);
        if (png.length) return @{ NSPasteboardTypePNG: png };
    }
    NSMutableDictionary *representations = NSMutableDictionary.new;
    for (NSPasteboardType type in [url writableTypesForPasteboard:board]) {
        id value = [url pasteboardPropertyListForType:type];
        if (value) representations[type] = value;
    }
    return representations;
}

static void IMIssueClipboardPaste(IMAttachmentReplayContext *context, pid_t pid, BOOL attachment, BOOL targetAlive) {
    if (pid <= 0) return;
    IMPasteboardLease *lease = context.lease;
    lease.issuedPasteCount++;
    lease.unsettled = YES;
    lease.lastIssuedAt = NSProcessInfo.processInfo.systemUptime;
    lease.lastIssuedProvider = lease.lastProvider;
    lease.targetPID = pid;
    lease.targetWasAlive |= targetAlive;
    lease.hasAttachments = context.attachments.count != 0;
    lease.issuedDraft = context.writeDraft;
    lease.issuedRevision = context.writeDraft.localRevisionID;
    if (attachment) lease.attachmentPastesIssued++;
    lease.issuedAttachmentPaste |= attachment;
    lease.draftKey = context.draftKey;
    lease.scope = context.txContextKey;
    lease.window = context.expectedWindow;
    lease.element = context.retainedElement;
    lease.expectedTextPayload = context.txPayload;
    lease.chips = context.writeDraft.confirmedChips;
    lease.chipAliases = context.writeDraft.confirmedChipAliases;
}

static BOOL IMClipboardTargetMatches(IMPasteboardLease *lease, pid_t pid, id window, id element, NSString *scope, NSString *key) {
    return IMClipboardLeaseCurrent(lease) && lease.unsettled && pid == lease.targetPID &&
        window && [window isEqual:lease.window] && [key isEqualToString:lease.draftKey] &&
        [(scope ?: @"") isEqualToString:lease.scope ?: @""] &&
        (IMDraftScopeStrengthForKey(scope) != IMDraftScopeWeak || (element && [element isEqual:lease.element]));
}

- (void)settleClipboardText:(NSString *)text pid:(pid_t)pid window:(id)window element:(id)element scope:(NSString *)scope key:(NSString *)key {
    IMPasteboardLease *lease = self.retainedClipboardLease;
    if (lease.issuedPasteCount != 1 || lease.hasAttachments || !lease.expectedTextPayload.length ||
        !IMClipboardTargetMatches(lease, pid, window, element, scope, key) ||
        !IMNativeChipTextMatches(lease.expectedTextPayload, text, lease.chips, lease.chipAliases)) return;
    // Matching text can come from an independent source even after a clipboard manager reads it.
    // Neutralize the pending event and keep the user's original representations for manual recovery.
    IMNeutralizeClipboardLease(lease, YES);
    lease.neutralizedMatchingText = YES;
}

- (void)neutralizeClipboardAfterNativeEvent:(NSTimeInterval)eventAt pid:(pid_t)pid window:(id)window element:(id)element scope:(NSString *)scope key:(NSString *)key {
    IMPasteboardLease *lease = self.retainedClipboardLease;
    // A real edit can overtake a posted paste. The target can still read the board later.
    if (eventAt > lease.lastIssuedAt && IMClipboardTargetMatches(lease, pid, window, element, scope, key))
        IMNeutralizeClipboardLease(lease, YES);
}

- (void)settleClipboardForConsumedAttachments:(InputMirrorDraft *)draft key:(NSString *)key {
    IMPasteboardLease *lease = self.retainedClipboardLease;
    if (draft.attachments.count && draft == lease.issuedDraft && draft.localRevisionID == lease.issuedRevision &&
        [draft.text isEqual:lease.expectedTextPayload] && lease.attachmentPastesIssued &&
        lease.targetAttachmentReceipts == lease.attachmentPastesIssued &&
        lease.issuedPasteCount == lease.attachmentPastesIssued && lease.lastIssuedProvider.providedPayload &&
        IMClipboardTargetMatches(lease, draft.dispatchedPID, draft.dispatchedWindow, draft.dispatchedElement, draft.contextKey, key))
        IMRestoreClipboardLease(lease, NO);
}

- (BOOL)syncTargetProcessIsAlive:(pid_t)pid {
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    return app && !app.isTerminated;
}
- (BOOL)syncTargetProcessIsTerminated:(pid_t)pid { return ![self syncTargetProcessIsAlive:pid]; }
- (void)checkRetainedClipboardTargetTermination {
    IMPasteboardLease *lease = self.retainedClipboardLease;
    if (lease.targetWasAlive && IMClipboardLeaseCurrent(lease) && [self syncTargetProcessIsTerminated:lease.targetPID])
        IMRestoreClipboardLease(lease, NO);
}
- (void)clipboardTargetDidTerminate:(NSNotification *)note {
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    if (app && app.processIdentifier == self.retainedClipboardLease.targetPID)
        [self checkRetainedClipboardTargetTermination];
}
- (BOOL)hasRetainedUserClipboardToRestore {
    IMPasteboardLease *lease = self.retainedClipboardLease;
    return IMClipboardLeaseCurrent(lease) && lease.ownedChangeCount >= 0 &&
        (lease.unsettled || lease.taintedByPriorUnsettledPaste);
}
- (BOOL)restoreRetainedUserClipboard {
    return self.hasRetainedUserClipboardToRestore && IMRestoreClipboardLease(self.retainedClipboardLease, YES);
}
- (void)contextRestoreRetainedClipboard:(id)sender { [self restoreRetainedUserClipboard]; }

static void IMDiscardTemporaryAttachments(NSArray<InputMirrorAttachment *> *attachments) {
    for (InputMirrorAttachment *att in attachments) if (att.isTemporaryFile && att.fileURL.isFileURL)
        [NSFileManager.defaultManager removeItemAtURL:att.fileURL error:NULL];
}
static void IMCleanupAttachmentReplay(IMAttachmentReplayContext *context) {
    if (!context || context.cleaned) return; context.cleaned=YES;
    context.onFailure = nil;
    IMPasteboardLease *lease = context.lease;
    if (IMClipboardLeaseCurrent(lease) && !lease.unsettled && !lease.taintedByPriorUnsettledPaste)
        IMRestoreClipboardLease(lease, NO);
    NSArray *discarded=[context.attachments filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(InputMirrorAttachment *att, NSDictionary *bindings) {
        return !context.shouldDiscardAttachment || context.shouldDiscardAttachment(att);
    }]];
    IMDiscardTemporaryAttachments(discarded);
}
static void IMScheduleSyncStep(IMAttachmentReplayContext *context, NSTimeInterval delay, BOOL (^isCurrent)(void), void (^step)(void)) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(delay*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        if(context.cleaned)return;
        if(!isCurrent()) {
            if(context.focusRetryPending && !context.cleaned) {
                context.focusRetryPending=NO;
                IMScheduleSyncStep(context,0.08,isCurrent,step);return;
            }
            IMCleanupAttachmentReplay(context);return;
        }
        step();
    });
}
static NSString *IMReadAttachmentEditor(IMAttachmentReplayContext *context) {
    AXError error = kAXErrorSuccess;
    NSString *value = [context.owner readSyncText:(__bridge AXUIElementRef)context.retainedElement error:&error];
    return error == kAXErrorSuccess ? (context.owner.syncReadWasPlaceholder ? @"" : value) : nil;
}

static BOOL IMTargetAddedAttachment(IMAttachmentReplayContext *context, NSString *baseline) {
    if (!baseline) return NO;
    NSString *current = IMReadAttachmentEditor(context);
    return [current isEqualToString:[baseline stringByAppendingString:@"\uFFFC"]] ||
        [current isEqualToString:[@"\uFFFC" stringByAppendingString:baseline]];
}

static BOOL IMReconcilePendingAttachment(IMAttachmentReplayContext *context) {
    InputMirrorDraft *draft = context.writeDraft;
    if (!draft.attachmentAwaitingReceipt) return YES;
    if ([context.attachments containsObject:draft.attachmentAwaitingReceipt]) {
        if (!draft.attachmentReceiptProvider.providedPayload || draft.attachmentReceiptProvider.invalidated ||
            !IMTargetAddedAttachment(context, draft.attachmentReceiptBaseline)) return NO;
        IMPasteboardLease *lease = context.owner.retainedClipboardLease;
        if (lease.lastIssuedProvider == draft.attachmentReceiptProvider)
            lease.targetAttachmentReceipts++;
    }
    draft.attachmentAwaitingReceipt = nil;
    draft.attachmentReceiptBaseline = nil;
    draft.attachmentReceiptProvider = nil;
    return YES;
}

static void IMWaitForAttachmentReader(IMAttachmentReplayContext *context, BOOL (^isCurrent)(void),
    NSTimeInterval deadline, void (^completion)(void)) {
    if (context.cleaned || !isCurrent()) { IMCleanupAttachmentReplay(context); return; }
    if (!IMClipboardLeaseCurrent(context.lease)) {
        if (context.onFailure) context.onFailure(@"剪贴板已更新，附件仍保留在草稿");
        IMCleanupAttachmentReplay(context);
        return;
    }
    NSTimeInterval remaining = deadline - NSProcessInfo.processInfo.systemUptime;
    IMDeferredPasteboardProvider *provider = context.lease.lastIssuedProvider;
    if (provider.providedPayload && provider.firstProvidedAt <= deadline &&
        IMReconcilePendingAttachment(context)) { completion(); return; }
    if (remaining <= 0) {
        context.writeDraft.unverifiedWritePending = YES;
        if (context.onFailure) context.onFailure(IMUnverifiedWriteMessage);
        IMCleanupAttachmentReplay(context);
        return;
    }
    IMScheduleSyncStep(context, MIN(0.05, remaining), isCurrent, ^{
        IMWaitForAttachmentReader(context, isCurrent, deadline, completion);
    });
}
static void IMReplayAttachmentsAtIndex(pid_t pid, NSArray<InputMirrorAttachment *> *attachments,
    NSUInteger index, IMAttachmentReplayContext *context, BOOL (^isCurrent)(void), void (^completion)(void)) {
    if (context.cleaned || !isCurrent()) { IMCleanupAttachmentReplay(context); return; }
    if (index>=attachments.count) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.24*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            if (isCurrent() && completion) completion();
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.26*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ if (!context.deferCleanup) IMCleanupAttachmentReplay(context); });
        });
        return;
    }
    // A user copy during a replay takes priority over another synthetic paste.
    if (!IMClipboardLeaseCurrent(context.lease)) {
        if (context.onFailure) context.onFailure(@"剪贴板已更新，附件仍保留在草稿");
        IMCleanupAttachmentReplay(context); return;
    }
    BOOL requiresTargetReceipt = pid > 0;
    NSString *baseline = requiresTargetReceipt ? IMReadAttachmentEditor(context) : nil;
    BOOL wrote = IMInstallClipboardProvider(context.lease, IMAttachmentClipboardPayload(context.pasteboard, attachments[index]), NO);
    if (!wrote) {
        if (context.onFailure) context.onFailure(@"附件填入失败，草稿已保留");
        IMCleanupAttachmentReplay(context); return;
    }
    if (pid > 0) {
        if (!context.owner) { IMCleanupAttachmentReplay(context); return; }
        IMIssueClipboardPaste(context, pid, YES, [context.owner syncTargetProcessIsAlive:pid]);
        if (requiresTargetReceipt) {
            context.writeDraft.attachmentAwaitingReceipt = attachments[index];
            context.writeDraft.attachmentReceiptBaseline = baseline;
            context.writeDraft.attachmentReceiptProvider = context.lease.lastIssuedProvider;
        }
        [context.owner postSyncKey:kVK_ANSI_V flags:kCGEventFlagMaskCommand pid:pid];
    }
    InputMirrorDraft *draft = context.writeDraft;
    if (draft) draft.replayedAttachments = [(draft.replayedAttachments ?: @[]) arrayByAddingObject:attachments[index]];
    NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + 0.88;
    IMScheduleSyncStep(context, 0.13, isCurrent, ^{
        void (^advance)(void) = ^{ IMReplayAttachmentsAtIndex(pid, attachments, index+1, context, isCurrent, completion); };
        if (pid > 0) IMWaitForAttachmentReader(context, isCurrent, deadline, advance);
        else advance();
    });
}
static void IMReplayAttachmentsToPid(pid_t pid, IMAttachmentReplayContext *context,
    BOOL (^isCurrent)(void), void (^completion)(void)) {
    if (context.cleaned || !isCurrent()) { IMCleanupAttachmentReplay(context); return; }
    if (pid<=0) { IMCleanupAttachmentReplay(context); return; }
    if (!context.attachments.count) { if (completion) completion(); if (!context.deferCleanup) IMCleanupAttachmentReplay(context); return; }
    // An issued paste is excluded from replay even if it arrived late. Sending still
    // requires the original receipt, including when the editor remounts between Returns.
    if (!IMReconcilePendingAttachment(context)) {
        context.writeDraft.unverifiedWritePending = YES;
        if (context.onFailure) context.onFailure(IMUnverifiedWriteMessage);
        IMCleanupAttachmentReplay(context);
        return;
    }
    NSMutableArray *remaining = [context.attachments mutableCopy];
    [remaining removeObjectsInArray:context.writeDraft.replayedAttachments ?: @[]];
    IMPasteboardLease *prior = context.owner.retainedClipboardLease;
    if (prior.issuedAttachmentPaste && !prior.lastIssuedProvider.provideCount &&
        IMClipboardTargetMatches(prior, pid, context.expectedWindow, context.retainedElement, context.txContextKey, context.draftKey)) {
        context.writeDraft.unverifiedWritePending = YES;
        if (context.onFailure) context.onFailure(IMUnverifiedWriteMessage);
        IMCleanupAttachmentReplay(context);
        return;
    }
    if (remaining.count && !context.pasteboard && !IMBindAttachmentReplay(context, [context.owner syncPasteboard])) {
        if (context.onFailure) context.onFailure(IMOutstandingClipboardMessage);
        IMCleanupAttachmentReplay(context);
        return;
    }
    IMReplayAttachmentsAtIndex(pid,remaining,0,context,isCurrent,completion);
}

- (void)handleCloseButton:(id)sender {
    [self dismissTemporarily];
}

- (void)dismissTemporarily {
    [self beginTxDiagnosticEntry:@"dismiss_flush"];
    [self.liveSyncTimer invalidate];
    self.liveSyncTimer = nil;
    [self.historySaveDebounceTimer invalidate];
    self.historySaveDebounceTimer = nil;
    [self discardActiveMarkedTextIfNeeded];
    NSString *text = self.textView.string ?: self.mirroredText ?: @"";
    if (!self.inPreviewSample && text.length > 0) {
        [self captureCurrentInputToHistoryAsSent:NO markUnreadAlert:NO endSession:YES];
    }
    NSArray<InputMirrorAttachment *> *attachmentsToFlush = [self.pendingAttachmentList copy];
    BOOL hadPending = self.hasLocalEditsPendingSync || attachmentsToFlush.count > 0 || ![text isEqualToString:(self.lastSyncedToTargetText ?: @"")];
    if (!hadPending) self.pendingTxDiagnostic = nil;
    InputMirrorDraft *owned = self.unsyncedDrafts[[self currentDraftKey] ?: @""];
    BOOL canFlush=!owned.unverifiedWritePending && !owned.writeVerifiedRevisionID && hadPending && ![self isSyncCurrentlyInFlight] && ![self pendingSubmissionForCurrentPayload] && self.targetElement && self.targetPID>0;
    if (hadPending) [self saveCurrentDraftIfNeeded];
    self.suppressResignSync = YES;
    self.inPreviewSample = NO;
    self.explicitlyDismissedUntilUserAction = YES;
    self.pendingRefocusFromExternalClick = NO;
    self.sendCloseCooldownUntil = NSProcessInfo.processInfo.systemUptime + 0.85;
    [self clearDismissedElement];
    if (self.targetElement) {
        self.dismissedElement = (AXUIElementRef)CFRetain(self.targetElement);
        self.dismissedTextSnapshot = text;
    }
    [self hidePanel];
    self.suppressResignSync = NO;
    if (canFlush && attachmentsToFlush.count > 0 && self.onSyncAttachmentsBack) {
        self.onSyncAttachmentsBack(attachmentsToFlush, NO);
    }
    if (canFlush) {
        [self flushLocalEditsToTargetAndSend:NO
                        forceKeystrokeEvents:NO
                             triggerLocation:NSNotFound
                        autoConfirmSelection:NO
                                 attachments:attachmentsToFlush];
    } else if (self.targetPID > 0 && !self.previewMode) {
        [self recordEarlyTxOutcome:!self.targetElement ? @"EARLY_NO_TARGET" : self.syncInFlight ? @"EARLY_IN_FLIGHT" : [self pendingSubmissionForCurrentPayload] ? @"EARLY_PENDING_RECHECK_KEPT" : @"EARLY_EMPTY_IGNORED"];
        NSRunningApplication *targetApp = [NSRunningApplication runningApplicationWithProcessIdentifier:self.targetPID];
        [targetApp activateWithOptions:NSApplicationActivateIgnoringOtherApps];
    } else [self recordEarlyTxOutcome:@"EARLY_NO_TARGET"];
}

- (BOOL)recoverUnverifiedEmptySync {
    InputMirrorDraft *draft = self.unsyncedDrafts[[self currentDraftKey] ?: @""];
    if (!draft.unverifiedWritePending) return NO;
    if ([self isSyncCurrentlyInFlight] || draft.dispatchedElement || draft.explicitRecoveryAttempted) return YES;
    if (![self syncTargetApplicationIsFrontmost:self.targetPID] ||
        ![self syncWindowMatches:draft.writeAttemptedWindow pid:self.targetPID]) return YES;
    self.explicitWriteRecoveryRequested = YES;
    [self flushLocalEditsToTargetAndSend:NO forceKeystrokeEvents:NO triggerLocation:NSNotFound
                    autoConfirmSelection:NO attachments:[self.pendingAttachmentList copy]];
    self.explicitWriteRecoveryRequested = NO;
    return YES;
}

- (void)syncAndSend {
    [self beginTxDiagnosticEntry:@"sync_and_send"];
    if ([self isSyncCurrentlyInFlight]) {
        self.syncStatusMessage=@"正在确认发送，草稿已保留…";
        [self updateHeaderSummaryLabelForText:self.textView.string];
        [self recordEarlyTxOutcome:@"EARLY_IN_FLIGHT"]; return;
    }
    if ([self pendingSubmissionForCurrentPayload]) {
        NSString *previousSource = self.ackTraceSource;
        self.ackTraceSource = @"manual_return_recheck";
        NSUInteger previousTx = self.ackTraceTxSeq; self.ackTraceTxSeq = self.pendingTxDiagnostic.txSeq;
        BOOL consumed = [self reconcileLateSubmission];
        self.ackTraceSource = previousSource; self.ackTraceTxSeq = previousTx;
        [self recordEarlyTxOutcome:consumed ? @"EARLY_PENDING_RECHECK_CONSUMED" : @"EARLY_PENDING_RECHECK_KEPT"];
        if (!consumed) {
            self.syncStatusMessage = IMUnconfirmedSubmissionMessage;
            [self updateHeaderSummaryLabelForText:self.textView.string];
        }
        return;
    }
    if(!IMTrimMeaningfulInputText(self.textView.string).length && !self.pendingAttachmentList.count){[self recordEarlyTxOutcome:@"EARLY_EMPTY_IGNORED"];return;}
    if (!self.onSyncBack && self.draftContextUnresolved) {
        [self recordEarlyTxOutcome:@"EARLY_CONTEXT_UNRESOLVED"];
        [self failSyncWithMessage:@"尚未识别当前对话，草稿已保留"];
        return;
    }
    if (!self.onSyncBack && (!self.targetElement || self.targetPID<=0)) {
        [self saveCurrentDraftIfNeeded];
        self.syncStatusMessage = @"未连接原输入框，草稿已保留";
        [self updateHeaderSummaryLabelForText:self.textView.string];
        [self recordEarlyTxOutcome:@"EARLY_NO_TARGET"];
        return;
    }
    [self.liveSyncTimer invalidate];
    self.liveSyncTimer = nil;
    [self.historySaveDebounceTimer invalidate];
    self.historySaveDebounceTimer = nil;
    NSString *text = [self.textView.string copy] ?: @"";
    if (!self.inPreviewSample && text.length > 0) {
        [self captureCurrentInputToHistoryAsSent:NO markUnreadAlert:NO endSession:NO];
    }
    NSArray<InputMirrorAttachment *> *attachmentsToFlush = [self.pendingAttachmentList copy];
    [self saveCurrentDraftIfNeeded];
    // Retain the editor and attachment owners until the actual target confirms the write.
    self.suppressResignSync = YES;
    self.inPreviewSample = NO;
    self.explicitlyDismissedUntilUserAction = NO;
    InputMirrorDraft *writeOwner = self.unsyncedDrafts[[self currentDraftKey] ?: @""];
    BOOL checkingWrite = writeOwner.unverifiedWritePending || writeOwner.writeVerifiedRevisionID;
    self.sendCloseCooldownUntil = checkingWrite ? 0 : NSProcessInfo.processInfo.systemUptime + 1.2;
    [self clearDismissedElement];
    if (!checkingWrite && self.targetElement) {
        self.dismissedElement = (AXUIElementRef)CFRetain(self.targetElement);
        self.dismissedTextSnapshot = @"";
    }
    if (!checkingWrite) [self hidePanel];
    self.suppressResignSync = NO;

    if (attachmentsToFlush.count > 0 && self.onSyncAttachmentsBack) {
        self.onSyncAttachmentsBack(attachmentsToFlush, YES);
    }
    if (self.onSyncBack) {
        // A custom attachment receiver owns its handed-off temporary files (legacy delegate contract).
        [self captureCurrentInputToHistoryAsSent:YES markUnreadAlert:NO endSession:YES];
        [self clearAttachmentsUpdatingLayout:NO];
        [self clearDraftForKey:[self currentDraftKey]];
        if (!self.onSyncAttachmentsBack) IMCleanupAttachmentReplay([self attachmentContextForAttachments:attachmentsToFlush]);
        [self resetEditorBufferAfterSend];
        [self clearTargetElement];
        self.onSyncBack(text, YES);
        [self recordEarlyTxOutcome:@"COMMITTED_HANDOFF"];
        return;
    }

    [self flushLocalEditsToTargetAndSend:YES
                    forceKeystrokeEvents:NO
                         triggerLocation:NSNotFound
                    autoConfirmSelection:NO
                             attachments:attachmentsToFlush];
}

- (void)flushLocalEditsToTargetAndSend:(BOOL)shouldSend {
    [self flushLocalEditsToTargetAndSend:shouldSend forceKeystrokeEvents:NO triggerLocation:NSNotFound autoConfirmSelection:NO attachments:@[]];
}

- (void)flushLocalEditsToTargetAndSend:(BOOL)shouldSend
                  forceKeystrokeEvents:(BOOL)forceKeystrokes
                       triggerLocation:(NSUInteger)triggerLocation
                  autoConfirmSelection:(BOOL)autoConfirmSelection {
    [self flushLocalEditsToTargetAndSend:shouldSend
                    forceKeystrokeEvents:forceKeystrokes
                         triggerLocation:triggerLocation
                    autoConfirmSelection:autoConfirmSelection
                             attachments:@[]];
}

// System operations stay behind these methods so isolated regression fixtures never post real input.
- (NSRunningApplication *)frontmostWorkspaceApplication { return NSWorkspace.sharedWorkspace.frontmostApplication; }
- (BOOL)canObserveExternalFocus { return AXIsProcessTrusted(); }
- (id)focusedSyncWindowForPID:(pid_t)pid {
    float timeout = self.syncInFlight ? kMirrorAXFlushTimeoutSeconds : kMirrorAXPollTimeoutSeconds;
    return IMAXFocusedWindowForPIDWithTimeout(pid, timeout, NULL);
}
- (BOOL)syncTargetApplicationIsFrontmost:(pid_t)pid { return [self frontmostWorkspaceApplication].processIdentifier==pid; }
- (BOOL)syncWindowMatches:(id)window pid:(pid_t)pid {
    if (!window) {
        IMAXAckReject(self.ackWindowDiagnostic, @"R_FOCUSED_WINDOW_NIL", kAXErrorSuccess);
        return NO;
    }
    NSMutableDictionary *record = self.ackWindowDiagnostic ?: NSMutableDictionary.new;
    BOOL matches = IMAXTargetWindowMatchesWithAck(pid, window, record);
    if (self.syncInFlight) self.syncAttachmentContext.txWindowCheck = record[@"window_check_code"];
    return matches;
}
- (BOOL)syncInputIsFocused:(AXUIElementRef)element pid:(pid_t)pid { return IMAXTargetInputIsFocused(pid, element); }
- (id)resolvedSyncInput:(id)element pid:(pid_t)pid window:(id)window {
    return CFBridgingRelease(IMAXCopyResolvedTargetInputInWorkspace(pid, (__bridge AXUIElementRef)element, window, self.targetDraftContextKey, self.cachedWorkspaceRoot));
}
- (IMAXSubmitResult)pressSyncSubmitButton:(AXUIElementRef)element pid:(pid_t)pid window:(id)window {
    NSMutableDictionary *metadata=NSMutableDictionary.new;
    IMAXSubmitResult result=IMAXPressSubmitButtonDetailed(pid,element,window,metadata);
    self.syncAttachmentContext.submitButtonMetadata=metadata;
    if(result==IMAXSubmitDispatched)self.syncAttachmentContext.submitRoute=metadata[@"submit_route"] ?: @"axpress-primary";
    return result;
}
- (BOOL)verifiedPayloadStillReadyToSubmit:(AXUIElementRef)element context:(IMAttachmentReplayContext *)context {
    // Attachment-only submissions have no text payload to compare.
    if (!context.txWriteVerified || !context.txPayload.length) return YES;
    AXError error = kAXErrorSuccess;
    NSString *native = [self readSyncText:element error:&error];
    BOOL sameRevision = [self.textView.string isEqualToString:context.txPayload] &&
        context.writeDraft.writeVerifiedRevisionID == context.writeDraft.localRevisionID;
    if (sameRevision && error == kAXErrorSuccess && !self.syncReadWasPlaceholder) {
        NSString *body = native;
        if (IMNativeChipTextMatches(context.txPayload, body, self.confirmedChipSet, self.confirmedChipAliases)) return YES;
        for (NSUInteger i = 0; i < context.attachments.count && body.length; ++i) {
            if ([body hasPrefix:@"\uFFFC"]) body = [body substringFromIndex:1];
            else if ([body hasSuffix:@"\uFFFC"]) body = [body substringToIndex:body.length - 1];
            else break;
            if (IMNativeChipTextMatches(context.txPayload, body, self.confirmedChipSet, self.confirmedChipAliases)) return YES;
        }
    }
    [self noteTxReadback:native error:error payload:context.txPayload context:context];
    context.txWriteVerified = NO;
    context.writeDraft.unverifiedWritePending = YES;
    context.writeDraft.writeVerifiedRevisionID = 0;
    [self failSyncWithMessage:IMConflictingWriteMessage];
    return NO;
}
- (IMAXSubmitResult)requestSyncSubmission:(AXUIElementRef)element pid:(pid_t)pid window:(id)window {
    if(self.syncAttachmentContext.submissionDispatched)return IMAXSubmitDispatched;
    // Establish weak-scope continuity while the verified composer still owns focus,
    // before AXPress can move focus to a button or the surrounding web area.
    if ([self syncWindowMatches:window pid:pid] && [self syncInputIsFocused:element pid:pid]) {
        self.weakScopeContinuity = YES;
        self.weakScopeContinuityLost = NO;
    }
    if (![self verifiedPayloadStillReadyToSubmit:element context:self.syncAttachmentContext]) return IMAXSubmitNotDispatched;
    IMAXSubmitResult result=[self pressSyncSubmitButton:element pid:pid window:window];
    [self recordSyncDiagnostic:@"submit-button-state" value:result];
    if(result==IMAXSubmitNotDispatched) {
        if(![self syncWindowMatches:window pid:pid] || ![self syncInputIsFocused:element pid:pid])return result;
        if (![self verifiedPayloadStillReadyToSubmit:element context:self.syncAttachmentContext]) return IMAXSubmitNotDispatched;
        self.syncAttachmentContext.submissionDispatched = YES;
        self.syncAttachmentContext.submitRoute = @"pid-return";
        [self postSyncKey:kVK_Return flags:0 pid:pid];
        result = IMAXSubmitDispatched;
    }
    if (result == IMAXSubmitDispatched) {
        self.syncAttachmentContext.submissionDispatched = YES;
        if (!self.syncAttachmentContext.submitRoute.length || [self.syncAttachmentContext.submitRoute isEqual:@"none"])
            self.syncAttachmentContext.submitRoute = @"axpress-primary";
    }
    if (self.syncAttachmentContext.submissionDispatched) {
        [self saveCurrentDraftIfNeeded];
        NSString *key = [self currentDraftKey];
        InputMirrorDraft *draft = key.length ? self.unsyncedDrafts[key] : nil;
        draft.dispatchedElement = (__bridge id)element;
        draft.dispatchedWindow = window;
        draft.dispatchedPID = pid;
        draft.dispatchedTxSeq = self.syncAttachmentContext.txSeq;
    }
    return result;
}
- (void)requestReadySyncSubmission:(id)element pid:(pid_t)pid window:(id)window
    context:(IMAttachmentReplayContext *)context isCurrent:(BOOL (^)(void))isCurrent
    polls:(NSUInteger)polls completion:(void (^)(IMAXSubmitResult))completion {
    if(context.cleaned)return;
    IMAXSubmitResult result=[self requestSyncSubmission:(__bridge AXUIElementRef)element pid:pid window:window];
    if (context.cleaned) return;
    if(result==IMAXSubmitDisabled && polls>0) {
        self.syncAttachmentContext.disabledSubmitPolls++;
        IMScheduleSyncStep(context, 0.06, isCurrent, ^{
            [self requestReadySyncSubmission:element pid:pid window:window context:context isCurrent:isCurrent polls:polls - 1 completion:completion];
        });
    } else completion(result);
}
// A missing optional count is common for web composers. A failed AX request, an
// unrelated value, and an actually empty AXValue are three different observations.
static BOOL IMSubmissionValueWasConsumed(NSString *submitted, id value, AXError valueError,
                                        id count, AXError countError, id placeholder, BOOL codexComposer) {
    if (!IMTrimMeaningfulInputText(submitted).length) return NO;
    BOOL noCount = countError == kAXErrorAttributeUnsupported || countError == kAXErrorNoValue;
    // Chromium exposes a cleared ProseMirror paragraph (<p><br></p>) as a single LF.
    // Count must describe either the empty document or that same layout character.
    if (codexComposer && valueError == kAXErrorSuccess && [value isEqual:@"\n"]) {
        return noCount || (countError == kAXErrorSuccess && ([count isEqual:@0] || [count isEqual:@1]));
    }
    if (!noCount && (countError != kAXErrorSuccess || ![count isKindOfClass:NSNumber.class] ||
                     [count integerValue] != 0)) return NO;
    if (valueError == kAXErrorAttributeUnsupported || valueError == kAXErrorNoValue) return !noCount;
    if (valueError != kAXErrorSuccess || ![value isKindOfClass:NSString.class]) return NO;
    if ([value isEqualToString:submitted]) return NO;
    return ![(NSString *)value length] || ([placeholder isKindOfClass:NSString.class] &&
                                           [value isEqualToString:placeholder]);
}

- (IMAXSubmissionReader *)submissionAXReader { return IMAXSubmissionReader.new; }

- (id)readbackElementForSubmission:(InputMirrorDraft *)draft reader:(IMAXSubmissionReader *)reader {
    if (!draft.dispatchedElement) {
        IMAXAckReject(reader.ackDiagnostic, @"R_NO_DISPATCHED_ELEMENT", kAXErrorSuccess);
        return nil;
    }
    if (!IMTrimMeaningfulInputText(draft.text).length) {
        IMAXAckReject(reader.ackDiagnostic, @"R_EMPTY_SUBMITTED_TEXT", kAXErrorSuccess);
        return nil;
    }
    if (self.nativeInputChanged) {
        IMAXAckReject(reader.ackDiagnostic, @"R_NATIVE_INPUT_CHANGED", kAXErrorSuccess);
        return nil;
    }
    NSMutableDictionary *previousWindowDiagnostic = self.ackWindowDiagnostic;
    self.ackWindowDiagnostic = reader.ackDiagnostic;
    BOOL matches = [self syncWindowMatches:draft.dispatchedWindow pid:draft.dispatchedPID];
    self.ackWindowDiagnostic = previousWindowDiagnostic;
    if (!matches) {
        // Production records from its existing window query. Overridden IO boundaries can supply it too.
        if (!reader.ackDiagnostic[@"reject_code"]) {
            NSString *code = @"R_TARGET_NOT_FRONTMOST";
            if ([self syncTargetApplicationIsFrontmost:draft.dispatchedPID]) {
                id window = [self focusedSyncWindowForPID:draft.dispatchedPID];
                code = window ? @"R_FOCUSED_WINDOW_MISMATCH" : @"R_FOCUSED_WINDOW_NIL";
            }
            IMAXAckReject(reader.ackDiagnostic, code, kAXErrorSuccess);
        }
        return nil;
    }
    return IMAXResolveSubmissionReadbackInput(draft.dispatchedPID, draft.dispatchedElement, draft.dispatchedWindow,
        draft.contextKey, self.cachedWorkspaceRoot, self.weakScopeContinuity && !self.weakScopeContinuityLost, reader);
}
- (BOOL)pendingSubmissionOwnsTargetFocus:(InputMirrorDraft *)draft {
    IMAXSubmissionReader *reader = [self submissionAXReader];
    reader.ackDiagnostic = [self newAckDiagnosticForDraft:draft source:@"fail_focus_probe"];
    BOOL result = [self readbackElementForSubmission:draft reader:reader] != nil;
    [self recordAckDiagnostic:reader.ackDiagnostic];
    return result;
}
- (BOOL)submissionWasConsumedForDraft:(InputMirrorDraft *)draft {
    IMAXSubmissionReader *reader = [self submissionAXReader];
    reader.ackDiagnostic = [self newAckDiagnosticForDraft:draft source:self.ackTraceSource];
    id candidate = [self readbackElementForSubmission:draft reader:reader];
    BOOL result = NO;
    if (candidate) result = [self ackElementWasConsumed:candidate submitted:draft.text
        codex:[IMSkillAppFamilyKey(draft.sourceBundleID, draft.sourceAppName) isEqual:@"codex"] reader:reader];
    [self recordAckDiagnostic:reader.ackDiagnostic];
    return result;
}
- (BOOL)syncSubmissionWasConsumed:(AXUIElementRef)element pid:(pid_t)pid window:(id)window {
    InputMirrorDraft *draft = [self pendingSubmissionForCurrentPayload];
    if (!draft || pid != draft.dispatchedPID || ![draft.dispatchedWindow isEqual:window]) return NO;
    return [self submissionWasConsumedForDraft:draft];
}

// A saved payload is acknowledged before either its editor or its scope is rebound.
- (void)completeAcknowledgedDraft:(InputMirrorDraft *)draft key:(NSString *)key returned:(BOOL)returned {
    [self settleClipboardForConsumedAttachments:draft key:key];
    if (returned) [self upsertHistoryText:draft.text appName:draft.sourceAppName bundleID:draft.sourceBundleID
        wasSent:YES timestamp:NSDate.date.timeIntervalSince1970 sessionID:draft.historyEntryID];
    else [self captureCurrentInputToHistoryAsSent:YES markUnreadAlert:NO endSession:YES];
    self.activeSessionHistoryID = nil;
    [self clearDraftForKey:key];
    [self clearAttachmentsUpdatingLayout:NO];
    IMCleanupAttachmentReplay([self attachmentContextForAttachments:draft.attachments]);
    [self resetEditorBufferAfterSend];
    self.explicitlyDismissedUntilUserAction = YES;
}

- (BOOL)reconcileReturnedSubmissionForKey:(NSString *)key {
    InputMirrorDraft *draft = self.unsyncedDrafts[key];
    if (!draft.dispatchedElement || self.syncInFlight) return NO;
    NSString *previousSource = self.ackTraceSource;
    self.ackTraceSource = @"returned_scope_reconcile";
    BOOL consumed = [self submissionWasConsumedForDraft:draft];
    self.ackTraceSource = previousSource;
    if (!consumed) return NO;
    [self completeAcknowledgedDraft:draft key:key returned:YES];
    return YES;
}

- (BOOL)reconcileLateSubmission {
    InputMirrorDraft *draft = [self pendingSubmissionForCurrentPayload];
    if (!draft || self.syncInFlight || self.targetPID != draft.dispatchedPID || ![self.targetWindow isEqual:draft.dispatchedWindow] ||
        ![self syncSubmissionWasConsumed:(__bridge AXUIElementRef)draft.dispatchedElement pid:draft.dispatchedPID window:draft.dispatchedWindow]) return NO;
    [self completeAcknowledgedDraft:draft key:[self currentDraftKey] returned:NO];
    self.suppressResignSync = YES;
    [self hidePanel];
    [self clearTargetElement];
    self.suppressResignSync = NO;
    [self stopLateSubmissionWatch];
    return YES;
}
- (void)activateSyncTarget:(AXUIElementRef)element pid:(pid_t)pid {
    [[NSRunningApplication runningApplicationWithProcessIdentifier:pid] activateWithOptions:NSApplicationActivateIgnoringOtherApps];
    AXUIElementSetAttributeValue(element, kAXFocusedAttribute, kCFBooleanTrue);
}
- (NSString *)readSyncText:(AXUIElementRef)element {
    return [self readSyncText:element error:NULL];
}
- (NSString *)readSyncText:(AXUIElementRef)element error:(AXError *)error {
    id current = [self resolvedSyncInput:(__bridge id)element pid:self.targetPID window:self.targetWindow];
    self.syncReadWasPlaceholder = NO;
    if (!current) {
        if (error) *error = kAXErrorInvalidUIElement;
        return nil;
    }
    IMAXSubmissionReader *reader = [self submissionAXReader];
    reader.codexComposer = [IMSkillAppFamilyKey(self.targetBundleID, self.targetAppName) isEqual:@"codex"];
    reader.submittedText = self.syncAttachmentContext.txPayload;
    BOOL placeholder = NO;
    NSString *text = [reader syncValueForElement:current placeholder:&placeholder error:error];
    self.syncReadWasPlaceholder = placeholder;
    return text;
}
- (BOOL)canWriteSyncValue:(AXUIElementRef)element {
    return IMAxIsAttributeSettable(element, kAXValueAttribute);
}
- (BOOL)canWriteSyncSelection:(AXUIElementRef)element {
    return IMAxIsAttributeSettable(element, kAXSelectedTextAttribute);
}
- (BOOL)selectCompleteSyncText:(NSString *)original element:(AXUIElementRef)element {
    if (!original.length) return YES;
    CFRange all = CFRangeMake(0, original.length);
    AXValueRef selection = AXValueCreate(kAXValueCFRangeType, &all);
    if (!selection) return NO;
    AXError error = AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute, selection);
    CFRelease(selection);
    if (error != kAXErrorSuccess) return NO;
    id observed = IMAxCopyAttribute(element, kAXSelectedTextRangeAttribute);
    CFRange range = CFRangeMake(-1, 0);
    return observed && CFGetTypeID((__bridge CFTypeRef)observed) == AXValueGetTypeID() &&
        AXValueGetValue((__bridge AXValueRef)observed, kAXValueCFRangeType, &range) &&
        range.location == 0 && range.length == all.length;
}
- (BOOL)writeSyncSelection:(NSString *)text element:(AXUIElementRef)element {
    return AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute, (__bridge CFStringRef)text) == kAXErrorSuccess;
}
- (BOOL)writeSyncText:(NSString *)text element:(AXUIElementRef)element {
    return AXUIElementSetAttributeValue(element, kAXValueAttribute, (__bridge CFStringRef)text) == kAXErrorSuccess;
}
- (void)postSyncKey:(CGKeyCode)key flags:(CGEventFlags)flags pid:(pid_t)pid { IMSendKeyToPid(pid, key, flags); }
- (void)postSyncText:(NSString *)text asKeyCodes:(BOOL)keyCodes pid:(pid_t)pid { IMSendUnicodeTextToPidEx(pid, text, keyCodes); }
- (NSPasteboard *)syncPasteboard { return NSPasteboard.generalPasteboard; }
// One short literal fits the existing Unicode event's UTF-16 buffer. Native command
// triggers, line breaks, control characters and active compositions need an AX whole-text write.
- (BOOL)canTypeSingleSyncLiteral:(NSString *)text {
    if (!text.length || text.length > 16 || self.textView.hasMarkedText || self.confirmedChipSet.count) return NO;
    static NSCharacterSet *excluded;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableCharacterSet *set = [NSCharacterSet.controlCharacterSet mutableCopy];
        [set formUnionWithCharacterSet:NSCharacterSet.newlineCharacterSet];
        // A zero-width joiner is part of a printable emoji such as 👩‍💻.
        [set removeCharactersInString:@"\u200D"];
        [set addCharactersInString:@"$/@"];
        excluded = set.copy;
    });
    return [text rangeOfCharacterFromSet:excluded].location == NSNotFound;
}

- (void)noteWriteAttempt:(IMAttachmentReplayContext *)context route:(NSString *)route payload:(BOOL)payload {
    InputMirrorDraft *draft = context.writeDraft;
    draft.unverifiedWritePending = YES;
    draft.writeVerifiedRevisionID = 0;
    draft.didIssuePrePasteClear = context.didIssuePrePasteClear;
    draft.payloadWriteAttempted = payload;
    draft.writeAttemptedRevisionID = draft.localRevisionID;
    draft.writeAttemptedPayload = context.txPayload;
    draft.writeAttemptedRoute = route;
    draft.writeAttemptedAt = NSProcessInfo.processInfo.systemUptime;
    draft.writeAttemptedElement = context.retainedElement;
    draft.writeAttemptedWindow = context.expectedWindow;
    draft.writeAttemptedPID = context.txPID;
    draft.prePasteBaselineText = context.prePasteText;
}

- (void)afterVerifiedClear:(IMAttachmentReplayContext *)context checks:(NSUInteger)checks
                 isCurrent:(BOOL (^)(void))isCurrent completion:(void (^)(void))completion {
    IMScheduleSyncStep(context, 0.05, isCurrent, ^{
        AXError error = kAXErrorSuccess;
        NSString *value = [self readSyncText:(__bridge AXUIElementRef)context.retainedElement error:&error];
        if (error == kAXErrorSuccess && value && !value.length) completion();
        else if (checks > 1) [self afterVerifiedClear:context checks:checks-1 isCurrent:isCurrent completion:completion];
        else [self failSyncWithMessage:IMConflictingWriteMessage];
    });
}

- (BOOL)pasteSyncText:(NSString *)text pid:(pid_t)pid context:(IMAttachmentReplayContext *)context {
    if (!text.length) return YES;
    if (!context.pasteboard && !IMBindAttachmentReplay(context, [self syncPasteboard])) {
        [self failSyncWithMessage:IMOutstandingClipboardMessage];
        return NO;
    }
    if (!IMClipboardLeaseCurrent(context.lease)) {
        [self failSyncWithMessage:@"剪贴板已更新，草稿已保留"];
        return NO;
    }
    BOOL wrote = IMInstallClipboardProvider(context.lease, @{ NSPasteboardTypeString: text }, NO);
    if (!wrote) { [self failSyncWithMessage:@"填入失败，草稿已保留"]; return NO; }
    if (context.explicitRecovery) {
        context.writeDraft.explicitRecoveryAttempted = YES;
        BOOL targetAlive = pid > 0 && [self syncTargetProcessIsAlive:pid];
        BOOL success = [self pasteSyncTextUsingMenu:text pid:pid context:context];
        if (success || context.menuPasteAttempted) {
            IMIssueClipboardPaste(context, pid, NO, targetAlive);
            context.pasteRoute = @"menu-paste";
            context.pasteAttemptPlan = @"explicit_menu_recovery";
            [self noteWriteAttempt:context route:context.pasteRoute payload:YES];
            return YES;
        }
        AXError error = kAXErrorSuccess;
        NSString *value = [self readSyncText:(__bridge AXUIElementRef)context.retainedElement error:&error];
        if (error != kAXErrorSuccess || !value || value.length || !IMClipboardLeaseCurrent(context.lease) ||
            ![self syncWindowMatches:context.expectedWindow pid:pid] ||
            ![self syncInputIsFocused:(__bridge AXUIElementRef)context.retainedElement pid:pid]) {
            [self failSyncWithMessage:IMConflictingWriteMessage];
            return NO;
        }
    }
    context.pidPasteAttempted = YES;
    context.pasteRoute = @"pid-paste";
    context.pasteAttemptPlan = context.explicitRecovery ? @"explicit_pid_recovery" : @"pid_only";
    [self noteWriteAttempt:context route:context.pasteRoute payload:YES];
    IMIssueClipboardPaste(context, pid, NO, pid > 0 && [self syncTargetProcessIsAlive:pid]);
    [self postSyncKey:kVK_ANSI_V flags:kCGEventFlagMaskCommand pid:pid];
    return YES;
}
- (BOOL)pasteSyncTextUsingMenu:(NSString *)text pid:(pid_t)pid context:(IMAttachmentReplayContext *)context {
    AXUIElementRef target = (__bridge AXUIElementRef)context.retainedElement;
    if (!context.explicitRecovery || !IMClipboardLeaseCurrent(context.lease) ||
        ![self syncWindowMatches:context.expectedWindow pid:pid] || ![self syncInputIsFocused:target pid:pid]) return NO;
    AXError error = kAXErrorSuccess;
    NSString *value = [self readSyncText:target error:&error];
    if (error != kAXErrorSuccess || !value || value.length) return NO;
    BOOL attempted = NO;
    BOOL success = IMAXPressEditMenuItemDetailed(pid, target, context.expectedWindow, YES, &attempted);
    context.menuPasteAttempted = attempted;
    return success;
}
- (void)failSyncWithMessage:(NSString *)message {
    IMAttachmentReplayContext *trace = self.syncAttachmentContext;
    trace.txOutcome = trace.submissionDispatched ? @"PARKED_UNCONFIRMED" :
        [message containsString:@"未定位"] ? @"FAIL_FOCUS_UNRESOLVED" : [message containsString:@"窗口"] ? @"FAIL_WINDOW_MISMATCH" :
        [message containsString:@"无法读取"] ? @"FAIL_PRE_PASTE_READ_ERROR" : [message containsString:@"剪贴板"] ? @"FAIL_CLIPBOARD_CHANGED" :
        [message containsString:@"发送按钮"] ? @"FAIL_SUBMIT_NOT_DISPATCHED" : [message isEqual:@"填入失败，草稿已保留"] ? @"FAIL_PASTEBOARD_WRITE" : @"FAIL_WRITE_UNVERIFIED";
    if (self.syncAttachmentContext.submissionDispatched && self.syncInFlight) message = IMUnconfirmedSubmissionMessage;
    self.explicitlyDismissedUntilUserAction = NO;
    self.sendCloseCooldownUntil = 0;
    [self clearDismissedElement];
    [self recordSyncDiagnostic:@"sync-failed" value:0];
    self.hasLocalEditsPendingSync = !self.syncAttachmentContext.submissionDispatched;
    if (trace.txWriteVerified && !trace.submissionDispatched && [message isEqual:IMUnverifiedWriteMessage])
        trace.writeDraft.unverifiedWritePending = YES;
    [self saveCurrentDraftIfNeeded];
    [self captureCurrentInputToHistoryAsSent:NO markUnreadAlert:NO endSession:NO];
    [self armLateSubmissionWatch];
    self.syncSessionGeneration++;
    InputMirrorDraft *draft = trace.writeDraft;
    if (draft.unverifiedWritePending && !trace.submissionDispatched &&
        ![message isEqual:IMOutstandingClipboardMessage] && ![message isEqual:IMManualHandoffMessage]) {
        message = [trace.txReadback isEqual:@"other_nonempty"] || [trace.txReadback isEqual:@"ax_error"] ||
            [message isEqual:IMConflictingWriteMessage] ? IMConflictingWriteMessage : IMUnverifiedWriteMessage;
    }
    self.syncStatusMessage = message;
    self.syncAttachmentContext.lastSyncFailureCode=[message isEqualToString:IMUnconfirmedSubmissionMessage]?@"submission-unconfirmed":
        [message containsString:@"窗口"]?@"target-window-changed":[message containsString:@"剪贴板"]?@"clipboard-changed":
        [message containsString:@"发送按钮"]?@"submit-disabled":[message containsString:@"填入"]?@"write-unconfirmed":@"sync-interrupted";
    [self recordSyncDiagnostic:@"fail-reason" value:0];
    [self updateHeaderSummaryLabelForText:self.textView.string];
    BOOL sameWindow = trace.expectedWindow && [self syncWindowMatches:trace.expectedWindow pid:self.targetPID];
    if ([self syncTargetApplicationIsFrontmost:self.targetPID] && sameWindow) {
        BOOL focus = trace.submissionDispatched ?
            [self pendingSubmissionOwnsTargetFocus:[self pendingSubmissionForCurrentPayload]] : !trace.txWriteVerified;
        self.lastInputSeenTime = NSProcessInfo.processInfo.systemUptime;
        if (focus && self.panel.visible) self.pendingRefocusFromExternalClick = YES;
        [self showPanelAndFocus:focus];
    } else {
        self.hasUnreadArchivedDraft = YES;
        [self refreshHistoryQuickPillAppearance];
    }
    IMSyncPhase phase = trace.submissionDispatched ? IMSyncParkedUnconfirmed :
        draft.unverifiedWritePending ? IMSyncFailedWriteUnverified : IMSyncFailedNotWritten;
    [self finalizeSyncTransaction:trace phase:phase];
}

- (void)flushLocalEditsToTargetAndSend:(BOOL)shouldSend
                  forceKeystrokeEvents:(BOOL)forceKeystrokes
                       triggerLocation:(NSUInteger)triggerLocation
                  autoConfirmSelection:(BOOL)autoConfirmSelection
                           attachments:(NSArray<InputMirrorAttachment *> *)attachments {
    IMAttachmentReplayContext *context = [self attachmentContextForAttachments:attachments];
    IMAttachmentReplayContext *trace = self.pendingTxDiagnostic ?: [self newTxDiagnosticForEntry:forceKeystrokes ? @"native_handoff" : shouldSend ? @"sync_and_send" : @"dismiss_flush"];
    context.txSeq = trace.txSeq; context.txPID = trace.txPID; context.txEntry = trace.txEntry; context.txScope = trace.txScope;
    context.txCodex = trace.txCodex; context.txTargetAlive = trace.txTargetAlive; context.txReadback = @"not_read";
    context.txContextKey = trace.txContextKey;
    context.txLocalOrigin = trace.txLocalOrigin;
    self.pendingTxDiagnostic = nil;
    if ([self isSyncCurrentlyInFlight]) { IMCleanupAttachmentReplay(context); [self recordTxTerminal:context outcome:@"EARLY_IN_FLIGHT"]; return; }
    self.syncAttachmentContext = context;
    context.deferCleanup = YES;
    __weak InputMirrorController *weakSelf = self;
    context.onFailure = ^(NSString *message) { [weakSelf failSyncWithMessage:message]; };
    context.generation = ++self.syncSessionGeneration;
    [self.liveSyncTimer invalidate];
    self.liveSyncTimer = nil;
    NSString *text = [self.textView.string copy] ?: @"";
    NSString *draftKey = [self currentDraftKey];
    context.draftKey = draftKey;
    context.explicitRecovery = self.explicitWriteRecoveryRequested;
    context.shouldSend = shouldSend;
    context.txPayload = text;
    [self recordSyncDiagnostic:@"sync-start" value:shouldSend];
    BOOL requiresNativePaste = [IMSkillAppFamilyKey(self.targetBundleID, self.targetAppName) isEqualToString:@"codex"];
    // ARC retains the exact AX element throughout the delayed replay.
    context.retainedElement = self.targetElement ? (__bridge id)self.targetElement : nil;
    AXUIElementRef element = (__bridge AXUIElementRef)context.retainedElement;
    pid_t pid = self.targetPID;
    if (!element || pid <= 0) {
        context.txOutcome = @"EARLY_NO_TARGET";
        self.hasLocalEditsPendingSync = YES;
        [self saveCurrentDraftIfNeeded];
        self.syncStatusMessage = @"未连接原输入框，草稿已保留";
        [self updateHeaderSummaryLabelForText:text];
        [self finalizeSyncTransaction:context phase:IMSyncFailedNotWritten];
        return;
    }
    id expectedWindow = self.targetWindow ?: IMAxCopyAttribute(element, kAXWindowAttribute);
    context.expectedWindow = expectedWindow;
    self.hasLocalEditsPendingSync = YES;
    [self saveCurrentDraftIfNeeded];
    context.writeDraft = self.unsyncedDrafts[draftKey];
    if (!context.writeDraft && draftKey.length) {
        InputMirrorDraft *draft = InputMirrorDraft.new;
        draft.text = text;
        draft.localRevisionID = self.localRevisionID ?: ++self.nextRevisionID;
        self.localRevisionID = draft.localRevisionID;
        draft.contextKey = self.targetDraftContextKey;
        draft.savedAt = NSProcessInfo.processInfo.systemUptime;
        self.unsyncedDrafts[draftKey] = draft;
        context.writeDraft = draft;
    }
    context.phase = IMSyncFocusing;
    [self updateObservationSchedule];
    self.syncAttachmentContext.startedAt = NSProcessInfo.processInfo.systemUptime;
    self.syncStatusMessage = @"正在填入原输入框…";
    [self updateHeaderSummaryLabelForText:text];
    BOOL (^isCurrent)(void) = ^BOOL {
        if (context.cleaned) return NO;
        if (context.generation != self.syncSessionGeneration || context != self.syncAttachmentContext) {
            [self finalizeSyncTransaction:context phase:IMSyncCancelled];
            return NO;
        }
        if (![self syncWindowMatches:expectedWindow pid:pid]) {
            [self failSyncWithMessage:@"目标窗口已切换，草稿已保留"];
            return NO;
        }
        return YES;
    };
    BOOL (^hasFocus)(void) = ^BOOL {
        if (!isCurrent()) return NO;
        id currentInput = [self resolvedSyncInput:context.retainedElement pid:pid window:expectedWindow];
        if (!currentInput) {
            if (context.phase == IMSyncFocusing && context.focusRetryCount++ < 2) {
                id candidate = IMAXResolveSyncTargetInput(pid, context.retainedElement, expectedWindow,
                    self.targetDraftContextKey, self.cachedWorkspaceRoot, [self submissionAXReader]);
                if (candidate) {
                    context.retainedElement = candidate;
                    [self activateSyncTarget:(__bridge AXUIElementRef)candidate pid:pid];
                }
                context.focusRetryPending = YES;
                return NO;
            }
            [self failSyncWithMessage:@"未定位到原输入框，草稿已保留"];
            return NO;
        }
        context.retainedElement = currentInput;
        if (!context.focusResolvedLogged) {
            context.focusResolvedLogged = YES;
            [self recordSyncDiagnostic:@"focus-resolved" value:1];
        }
        return YES;
    };
    void (^commit)(void) = ^{
        if (!isCurrent()) return;
        context.phase = IMSyncCommitted;
        [self captureCurrentInputToHistoryAsSent:shouldSend markUnreadAlert:NO endSession:YES];
        [self clearDraftForKey:draftKey];
        [self clearAttachmentsUpdatingLayout:NO];
        self.hasLocalEditsPendingSync = NO;
        self.dismissedTextSnapshot = shouldSend || autoConfirmSelection ? @"" : [self readSyncText:(__bridge AXUIElementRef)context.retainedElement];
        [self resetEditorBufferAfterSend];
        self.lastSyncedToTargetText = shouldSend ? @"" : text;
        if (shouldSend) {
            self.explicitlyDismissedUntilUserAction=YES;
            self.suppressResignSync = YES;
            [self hidePanel];
            self.suppressResignSync = NO;
            [self clearTargetElement];
        }
        [self finalizeSyncTransaction:context phase:IMSyncCommitted];
    };
    void (^finish)(void) = ^{
        context.writeDraft.unverifiedWritePending = NO;
        context.writeDraft.writeVerifiedRevisionID = context.writeDraft.localRevisionID;
        context.writeDraft.writeAttemptedElement = context.retainedElement;
        context.writeDraft.writeAttemptedWindow = expectedWindow;
        context.writeDraft.writeAttemptedPID = pid;
        if (context.explicitRecovery) {
            self.syncStatusMessage = @"已填入原框 · 回车发送";
            self.hasLocalEditsPendingSync = NO;
            self.lastSyncedToTargetText = text;
            [self updateHeaderSummaryLabelForText:text];
            [self showPanelAndFocus:YES];
            [self finalizeSyncTransaction:context phase:IMSyncCommitted];
            return;
        }
        context.phase = IMSyncReplayingAttachments;
        IMReplayAttachmentsToPid(pid, context, context.attachments.count?hasFocus:isCurrent, ^{
            IMScheduleSyncStep(context,0,hasFocus,^{
            if (shouldSend) {
                context.phase = IMSyncSubmitting;
                [self requestReadySyncSubmission:context.retainedElement pid:pid window:expectedWindow context:context isCurrent:hasFocus polls:4 completion:^(IMAXSubmitResult requested) {
                    if(requested!=IMAXSubmitDispatched) {
                        [self failSyncWithMessage:@"已填入原框 · 发送按钮未启用，草稿已保留"];
                        return;
                    }
                    context.phase = IMSyncConfirmingSend;
                    self.syncStatusMessage=@"已填入 · 确认发送中";
                    [self updateHeaderSummaryLabelForText:text];
                    [self confirmSyncSubmissionForElement:context.retainedElement pid:pid window:expectedWindow context:context isCurrent:isCurrent attempts:20 completion:commit];
                }];
            } else {
                commit();
            }
            });
        });
    };
    InputMirrorDraft *owner = context.writeDraft;
    if ((owner.unverifiedWritePending || owner.writeVerifiedRevisionID) &&
        (owner.writeAttemptedPID != pid || ![owner.writeAttemptedWindow isEqual:expectedWindow] ||
         ![self syncWindowMatches:expectedWindow pid:pid] ||
         (IMDraftScopeStrengthForKey(owner.contextKey) == IMDraftScopeWeak &&
          ![owner.writeAttemptedElement isEqual:context.retainedElement]))) {
        [self failSyncWithMessage:@"目标窗口已切换，草稿已保留"];
        return;
    }
    [self activateSyncTarget:element pid:pid];
    // Wait for the nonactivating mirror to relinquish the keyboard, then verify the exact input.
    IMScheduleSyncStep(context, 0.09, hasFocus, ^{
        context.phase = IMSyncWriting;
        AXUIElementRef target = (__bridge AXUIElementRef)context.retainedElement;
        AXUIElementSetMessagingTimeout(target, kMirrorAXFlushTimeoutSeconds);
        AXError readError = kAXErrorSuccess;
        context.prePasteText = [[self readSyncText:target error:&readError] copy];
        [self noteTxReadback:context.prePasteText error:readError payload:text context:context];
        context.txPrePasteBucket = context.txReadback;
        InputMirrorDraft *draft = context.writeDraft;
        if (readError != kAXErrorSuccess || !context.prePasteText) {
            [self failSyncWithMessage:draft.unverifiedWritePending ? IMConflictingWriteMessage : @"无法读取原输入框，草稿已保留"];
            return;
        }
        if ((draft.unverifiedWritePending || draft.writeVerifiedRevisionID) && (draft.writeAttemptedPID != pid ||
            ![draft.writeAttemptedWindow isEqual:expectedWindow] ||
            (IMDraftScopeStrengthForKey(draft.contextKey) == IMDraftScopeWeak &&
             ![draft.writeAttemptedElement isEqual:context.retainedElement]))) {
            [self failSyncWithMessage:IMConflictingWriteMessage];
            return;
        }
        NSPasteboard *sendBoard = [self syncPasteboard];
        IMPasteboardLease *prior = sendBoard ? IMClipboardLeases()[sendBoard.name] : nil;
        BOOL retainedPaste = IMClipboardLeaseCurrent(prior) && (prior.unsettled || prior.taintedByPriorUnsettledPaste);
        if (retainedPaste && !IMClipboardTargetMatches(prior, pid, expectedWindow, context.retainedElement,
                context.txContextKey, draftKey)) {
            self.retainedClipboardLease = prior;
            IMNeutralizeClipboardLease(prior, YES);
            [self failSyncWithMessage:IMOutstandingClipboardMessage];
            return;
        }
        if (retainedPaste) self.retainedClipboardLease = prior;
        if (!self.syncReadWasPlaceholder)
            [self settleClipboardText:context.prePasteText pid:pid window:expectedWindow element:context.retainedElement
                scope:context.txContextKey key:draftKey];
        if (context.attachments.count) {
            NSMutableArray *remaining = [context.attachments mutableCopy];
            [remaining removeObjectsInArray:draft.replayedAttachments ?: @[]];
            if (remaining.count && !IMMayPublishClipboard(context, [self syncPasteboard])) {
                [self failSyncWithMessage:IMOutstandingClipboardMessage];
                return;
            }
        }
        if (!self.syncReadWasPlaceholder && !forceKeystrokes && text.length && IMNativeChipTextMatches(text, context.prePasteText, self.confirmedChipSet, self.confirmedChipAliases)) {
            context.txWriteVerified = YES;
            context.txReadback = @"eq_payload";
            context.pasteRoute = @"existing-match";
            context.pasteAttemptPlan = @"existing_match";
            finish();
            return;
        }
        if (context.explicitRecovery && context.prePasteText.length) {
            [self failSyncWithMessage:IMConflictingWriteMessage];
            return;
        }
        if (draft.unverifiedWritePending || draft.writeVerifiedRevisionID) {
            BOOL drainedClear = !draft.payloadWriteAttempted && draft.didIssuePrePasteClear && !context.prePasteText.length;
            BOOL arrivedPrior = draft.payloadWriteAttempted && draft.localRevisionID != draft.writeAttemptedRevisionID &&
                [draft.writeAttemptedPayload isEqualToString:context.prePasteText];
            BOOL explicitEmpty = context.explicitRecovery && !context.prePasteText.length;
            if (!drainedClear && !arrivedPrior && !explicitEmpty) {
                context.pasteAttemptPlan = @"s1_reconcile_only";
                draft.s1ObservedNativeSnapshot = context.prePasteText;
                NSTimeInterval remain = draft.writeAttemptedAt + 0.88 - NSProcessInfo.processInfo.systemUptime;
                if (draft.payloadWriteAttempted && !context.prePasteText.length && remain > 0 &&
                    draft.localRevisionID == draft.writeAttemptedRevisionID) {
                    [self verifySyncText:text element:context.retainedElement context:context isCurrent:hasFocus
                                attempts:(NSUInteger)ceil(remain / 0.08) completion:^{
                        context.pasteRoute = @"existing-match";
                        context.pasteAttemptPlan = @"existing_match";
                        finish();
                    }];
                    return;
                }
                [self failSyncWithMessage:context.prePasteText.length ? IMConflictingWriteMessage : IMUnverifiedWriteMessage];
                return;
            }
        }
        BOOL targetedWrite = retainedPaste && prior.neutralizedMatchingText;
        if (targetedWrite) {
            BOOL newLocalDraft = draft.hasLocalRevision && draft.localRevisionID &&
                (draft != prior.issuedDraft || draft.localRevisionID != prior.issuedRevision) &&
                [self.latestLocalRevisionContextKey isEqual:context.txContextKey] &&
                ![self.localOriginMask isEqual:@"native_adopt"];
            if (!newLocalDraft || forceKeystrokes || context.attachments.count) {
                [self failSyncWithMessage:IMOutstandingClipboardMessage];
                return;
            }
        }
        // A mixed message must not leave a body Cmd+V queued when its first attachment is published.
        BOOL directBody = text.length && (targetedWrite || (context.attachments.count && !forceKeystrokes));
        if (!forceKeystrokes && (!requiresNativePaste || directBody) && !context.explicitRecovery && [self canWriteSyncValue:target]) {
            context.pasteRoute = @"ax-value";
            context.pasteAttemptPlan = @"ax_value";
            [self noteWriteAttempt:context route:context.pasteRoute payload:YES];
            [self writeSyncText:text element:target];
            [self verifySyncText:text element:context.retainedElement context:context isCurrent:hasFocus attempts:11 completion:finish];
            return;
        }
        if (directBody) {
            BOOL empty = !context.prePasteText.length || self.syncReadWasPlaceholder;
            BOOL selection = [self canWriteSyncSelection:target] &&
                [self selectCompleteSyncText:empty ? @"" : context.prePasteText element:target];
            BOOL literal = !selection && empty && [self canTypeSingleSyncLiteral:text] &&
                [(__bridge id)self.targetElement isEqual:context.retainedElement] &&
                (!targetedWrite || [prior.element isEqual:context.retainedElement]) && [self syncInputIsFocused:target pid:pid];
            if (!selection && !literal) {
                [self failSyncWithMessage:IMManualHandoffMessage];
                return;
            }
            context.pasteRoute = selection ? @"ax-value" : @"keystroke-handoff";
            context.pasteAttemptPlan = selection ? @"ax_value" : @"keystroke_handoff";
            [self noteWriteAttempt:context route:context.pasteRoute payload:YES];
            if (selection) [self writeSyncSelection:text element:target];
            else [self postSyncText:text asKeyCodes:NO pid:pid];
            [self verifySyncText:text element:context.retainedElement context:context isCurrent:hasFocus attempts:11 completion:finish];
            return;
        }
        if (!forceKeystrokes && text.length && !IMMayPublishClipboard(context, [self syncPasteboard])) {
            [self failSyncWithMessage:IMOutstandingClipboardMessage];
            return;
        }
        void (^writePayload)(void) = ^{
            if (!forceKeystrokes && text.length > 0) {
                // A single paste preserves Chinese, emoji, newlines and long text in Electron editors.
                if (![self pasteSyncText:text pid:pid context:context]) {
                    if (!context.cleaned) [self failSyncWithMessage:@"填入失败，草稿已保留"];
                    return;
                }
            } else if (forceKeystrokes) {
                context.pasteAttemptPlan = @"keystroke_handoff";
                [self noteWriteAttempt:context route:@"keystroke-handoff" payload:YES];
                NSUInteger loc = triggerLocation;
                if (loc == NSNotFound || loc >= text.length) {
                    InputMirrorSkillTrigger trigger = InputMirrorParseSkillTrigger(text, NSMakeRange(text.length, 0), NULL);
                    if (trigger.active) loc = trigger.tokenRange.location;
                }
                if (loc != NSNotFound && loc < text.length) {
                    [self postSyncText:[text substringToIndex:loc] asKeyCodes:NO pid:pid];
                    [self postSyncText:[text substringWithRange:NSMakeRange(loc, 1)] asKeyCodes:NO pid:pid];
                    IMScheduleSyncStep(context, 0.055, isCurrent, ^{
                        [self postSyncText:[text substringFromIndex:loc + 1] asKeyCodes:NO pid:pid];
                        IMScheduleSyncStep(context, 0.1, isCurrent, ^{
                            BOOL confirmed = autoConfirmSelection && loc + 1 < text.length;
                            void (^completeHandoff)(void) = ^{
                            if (confirmed) {
                                if (!hasFocus()) return;
                                [self postSyncKey:kVK_Return flags:0 pid:pid];
                                // Commands such as /new may replace the editor. Keep recovery history,
                                // but never auto-restore the submitted command into a new empty chat.
                                [self captureCurrentInputToHistoryAsSent:NO markUnreadAlert:NO endSession:YES];
                                [self clearDraftForKey:draftKey];
                                // Retain staged attachments, but never re-save the consumed command with them.
                                [self resetEditorBufferAfterSend];
                            }
                            [self finalizeSyncTransaction:context phase:IMSyncCommitted];
                            self.hasLocalEditsPendingSync = !confirmed;
                            self.syncStatusMessage = confirmed ? @"已交给原生菜单 · 历史可恢复" : @"已转到原输入框，草稿已保留";
                            [self updateHeaderSummaryLabelForText:text];
                            IMCleanupAttachmentReplay(context);
                            };
                            if (confirmed) {
                                [self verifySyncText:text element:context.retainedElement context:context isCurrent:hasFocus attempts:8 completion:completeHandoff];
                            } else completeHandoff();
                        });
                    });
                    return;
                }
            }
            // Read back after paste settles. Retry reads only; never replay a paste or Return blindly.
            [self verifySyncText:text element:context.retainedElement context:context isCurrent:hasFocus attempts:11 completion:finish];
        };
        if (context.prePasteText.length && !self.syncReadWasPlaceholder) {
            context.didIssuePrePasteClear = YES;
            [self noteWriteAttempt:context route:@"clear" payload:NO];
            [self postSyncKey:kVK_ANSI_A flags:kCGEventFlagMaskCommand pid:pid];
            IMScheduleSyncStep(context, 0.02, hasFocus, ^{
                [self postSyncKey:kVK_Delete flags:0 pid:pid];
                [self afterVerifiedClear:context checks:4 isCurrent:hasFocus completion:writePayload];
            });
        } else writePayload();
    });
}

- (void)verifySyncText:(NSString *)text element:(id)element context:(IMAttachmentReplayContext *)context
             isCurrent:(BOOL (^)(void))isCurrent attempts:(NSUInteger)attempts completion:(void (^)(void))completion {
    context.phase = IMSyncVerifyingWrite;
    IMScheduleSyncStep(context, 0.08, isCurrent, ^{
        AXError readError = kAXErrorSuccess;
        NSString *readBack = [self readSyncText:(__bridge AXUIElementRef)element error:&readError];
        [self noteTxReadback:readBack error:readError payload:text context:context];
        if (readError == kAXErrorSuccess && !self.syncReadWasPlaceholder && IMNativeChipTextMatches(text, readBack, self.confirmedChipSet, self.confirmedChipAliases)) {
            context.txWriteVerified = YES;
            self.lastObservedNativeInputText = readBack;
            self.lastObservedNativeInputContext = self.targetDraftContextKey;
            [self settleClipboardText:readBack pid:context.txPID window:context.expectedWindow element:element
                scope:context.txContextKey key:context.draftKey];
            [self recordSyncDiagnostic:@"write-verified" value:(NSInteger)readBack.length];
            completion(); return;
        }
        if (attempts > 1) {
            [self verifySyncText:text element:element context:context isCurrent:isCurrent attempts:attempts - 1 completion:completion];
        } else [self failSyncWithMessage:@"未确认填入成功，草稿已保留"];
    });
}

- (void)confirmSyncSubmissionForElement:(id)element pid:(pid_t)pid window:(id)window context:(IMAttachmentReplayContext *)context
                              isCurrent:(BOOL (^)(void))isCurrent attempts:(NSUInteger)attempts completion:(void (^)(void))completion {
    IMScheduleSyncStep(context, 0.08, isCurrent, ^{
        NSString *previousSource = self.ackTraceSource;
        self.ackTraceSource = @"confirm_poll";
        self.ackTraceAttempt = MIN(20, 21 - attempts);
        BOOL consumed = [self syncSubmissionWasConsumed:(__bridge AXUIElementRef)element pid:pid window:window];
        self.ackTraceSource = previousSource;
        self.ackTraceAttempt = 0;
        if (consumed) {
            if (context.shouldSend) [self settleClipboardForConsumedAttachments:[self pendingSubmissionForCurrentPayload] key:context.draftKey];
            [self recordSyncDiagnostic:@"submit-consumed" value:1];
            completion(); return;
        }
        if (attempts > 1) {
            [self confirmSyncSubmissionForElement:element pid:pid window:window context:context isCurrent:isCurrent attempts:attempts - 1 completion:completion];
        } else [self failSyncWithMessage:@"已填入但未确认发送，草稿已保留"];
    });
}

#pragma mark - 7-Day Persistent History Management, Cleanup & In-Box Popover

- (void)setHistoryStoragePath:(NSString *)historyStoragePath {
    if ([_historyStoragePath isEqualToString:historyStoragePath]) return;
    _historyStoragePath = [historyStoragePath copy];
    self.activeSessionHistoryID = nil;
    [self loadHistoryFromDisk];
    [self refreshHistoryQuickPillAppearance];
}

- (void)applicationWillTerminateFlushHistory:(NSNotification *)note {
    IMPasteboardLease *lease = self.retainedClipboardLease;
    IMNeutralizeClipboardLease(lease, YES);
    // The process will no longer be able to answer a delayed provider request.
    if (IMClipboardLeaseCurrent(lease) && lease.lastProvider.invalidated)
        for (NSString *type in lease.lastProvider.advertisedTypes) [lease.pasteboard dataForType:type];
    [self.historySaveDebounceTimer invalidate];
    self.historySaveDebounceTimer = nil;
    if (!self.inPreviewSample && self.textView.string.length > 0) {
        [self captureCurrentInputToHistoryAsSent:NO markUnreadAlert:NO endSession:YES];
    }
}

- (NSString * _Nullable)matchingUnsentHistoryIDForText:(NSString *)text bundleID:(NSString *)bundleID appName:(NSString *)appName {
    NSString *normTarget = IMCompactHistoryNoWhitespace(text);
    if (!normTarget.length) return nil;
    for (InputMirrorHistoryEntry *entry in self.mutableHistoryEntries) {
        if (entry.wasSent) continue;
        BOOL sameApp = YES;
        if (bundleID.length > 0 && entry.bundleID.length > 0) {
            sameApp = [bundleID.lowercaseString isEqualToString:entry.bundleID.lowercaseString];
        } else if (appName.length > 0 && entry.appName.length > 0) {
            sameApp = [appName.lowercaseString isEqualToString:entry.appName.lowercaseString];
        }
        if (!sameApp) continue;
        if ([IMCompactHistoryNoWhitespace(entry.text) isEqualToString:normTarget]) {
            return entry.identifier;
        }
    }
    return nil;
}

- (BOOL)deduplicateHistoryEntriesInPlace {
    self.historyStore.activeSessionID=self.activeSessionHistoryID;
    BOOL changed=[self.historyStore deduplicateHistoryEntriesInPlace];
    self.activeSessionHistoryID=self.historyStore.activeSessionID; return changed;
}
- (void)loadHistoryFromDisk {
    if (!self.historyStore || ![self.historyStore.path isEqual:self.historyStoragePath]) self.historyStore=[[InputMirrorHistoryStore alloc] initWithPath:self.historyStoragePath];
    [self.historyStore load]; self.mutableHistoryEntries=self.historyStore.entries;
}
- (void)saveHistoryToDisk {
    if (![self.historyStore save]) {
        self.countLabel.stringValue=@"输入历史保存失败，草稿仍保留在当前会话";
        self.countLabel.toolTip=self.historyStore.lastSaveError.localizedDescription;
        if (self.onHistorySaveError) self.onHistorySaveError(self.historyStore.lastSaveError);
    }
}
- (NSUInteger)pruneExpiredHistoryEntriesWithReferenceTime:(NSTimeInterval)nowEpoch {
    NSUInteger removed=[self.historyStore pruneWithReferenceTime:nowEpoch];
    if (removed) { [self saveHistoryToDisk]; [self refreshHistoryQuickPillAppearance]; if (self.historyPanel.visible) [self rebuildHistoryPanelRows]; }
    return removed;
}

- (InputMirrorHistoryEntry *)recordHistoryText:(NSString *)text
                                       appName:(NSString *)appName
                                      bundleID:(NSString *)bundleID
                                       wasSent:(BOOL)wasSent
                                     timestamp:(NSTimeInterval)timestamp {
    return [self upsertHistoryText:text
                           appName:appName
                          bundleID:bundleID
                           wasSent:wasSent
                         timestamp:timestamp
                         sessionID:nil];
}

- (InputMirrorHistoryEntry *)upsertHistoryText:(NSString *)text
                                       appName:(NSString *)appName
                                      bundleID:(NSString *)bundleID
                                       wasSent:(BOOL)wasSent
                                     timestamp:(NSTimeInterval)timestamp
                                     sessionID:(NSString *)sessionID {
    NSString *safeText = text ?: @"";
    if (!IMHasMeaningfulDraftText(safeText)) {
        return nil;
    }

    NSTimeInterval nowWall = NSDate.date.timeIntervalSince1970;
    NSTimeInterval ts = (timestamp > 0) ? timestamp : nowWall;
    if (timestamp <= 0) {
        [self pruneExpiredHistoryEntriesWithReferenceTime:nowWall];
    }

    NSString *resolvedApp = appName.length ? appName : (self.targetAppName.length ? self.targetAppName : @"镜像输入");
    NSString *resolvedBid = bundleID.length ? bundleID : (self.targetBundleID ?: @"");
    NSString *scope=IMDraftScopeStrengthForKey(self.targetDraftContextKey)==IMDraftScopeStrong &&
        [resolvedBid.lowercaseString isEqual:self.targetBundleID.lowercaseString] ? self.targetDraftContextKey : @"";
    NSString *strength=scope.length ? @"strong" : IMDraftScopeStrengthForKey(self.targetDraftContextKey)==IMDraftScopeMedium ? @"medium" : @"weak";
    BOOL manualOnly = !wasSent && self.syncAttachmentContext && !self.syncAttachmentContext.cleaned &&
        self.syncAttachmentContext.phase == IMSyncCommitted && !self.syncAttachmentContext.shouldSend;
    InputMirrorDraft *writeOwner = self.unsyncedDrafts[[self currentDraftKey] ?: @""];
    BOOL submitted = writeOwner.dispatchedElement != nil || (self.syncInFlight && self.syncAttachmentContext.submissionDispatched);
    if (!wasSent && !submitted && (writeOwner.unverifiedWritePending || writeOwner.writeVerifiedRevisionID)) manualOnly = YES;
    BOOL explicitRevision = [self.latestLocalRevisionContextKey isEqual:self.targetDraftContextKey] && self.targetDraftContextKey.length;


    InputMirrorHistoryEntry *entry = nil;
    // An explicit editing session wins; a previous sent entry cannot own a new write-only transfer.
    for (InputMirrorHistoryEntry *candidate in self.mutableHistoryEntries) {
        if (sessionID.length && [candidate.identifier isEqual:sessionID] &&
            [(candidate.scopeKey ?: @"") isEqual:scope] && !(manualOnly && candidate.wasSent)) {
            entry = candidate;
            break;
        }
    }
    if (!entry) {
        for (InputMirrorHistoryEntry *candidate in self.mutableHistoryEntries) {
            if ([candidate.text isEqual:safeText] && [(candidate.scopeKey ?: @"") isEqual:scope] &&
                [candidate.bundleID.lowercaseString isEqual:resolvedBid.lowercaseString] && !(manualOnly && candidate.wasSent)) {
                entry = candidate;
                break;
            }
        }
    }
    if (!entry) {
        entry = InputMirrorHistoryEntry.new;
        entry.identifier = NSUUID.UUID.UUIDString;
        entry.createdAt = ts;
        [self.mutableHistoryEntries insertObject:entry atIndex:0];
    }
    entry.text = safeText;
    entry.appName = resolvedApp;
    entry.bundleID = resolvedBid;
    entry.scopeKey = scope;
    entry.scopeStrength = strength;
    entry.updatedAt = ts;
    if (wasSent) entry.wasSent = YES;
    if (wasSent || submitted || manualOnly || explicitRevision) entry.manualRecoveryOnly = manualOnly;
    [self.mutableHistoryEntries sortUsingComparator:^NSComparisonResult(InputMirrorHistoryEntry *a, InputMirrorHistoryEntry *b) {
        return a.updatedAt > b.updatedAt ? NSOrderedAscending : a.updatedAt < b.updatedAt ? NSOrderedDescending : NSOrderedSame;
    }];
    [self deduplicateHistoryEntriesInPlace];
    if (self.mutableHistoryEntries.count > kMirrorHistoryMaxEntries)
        [self.mutableHistoryEntries removeObjectsInRange:NSMakeRange(kMirrorHistoryMaxEntries, self.mutableHistoryEntries.count - kMirrorHistoryMaxEntries)];
    [self saveHistoryToDisk];
    [self refreshHistoryQuickPillAppearance];
    if (self.historyPanel.visible) [self rebuildHistoryPanelRows];
    return entry;
}

- (void)captureCurrentInputToHistoryAsSent:(BOOL)wasSent markUnreadAlert:(BOOL)markAlert endSession:(BOOL)endSession {
    if (self.inPreviewSample) return;
    NSString *current = self.textView.string ?: self.mirroredText ?: @"";
    if (!IMHasMeaningfulDraftText(current)) {
        if (endSession) self.activeSessionHistoryID = nil;
        return;
    }
    // Avoid recording unchanged pre-existing external text when user never edited in mirror and didn't send
    if (!wasSent && !self.hasLocalEditsPendingSync && [current isEqualToString:(self.lastSyncedToTargetText ?: @"")] && !self.activeSessionHistoryID.length) {
        if (endSession) self.activeSessionHistoryID = nil;
        return;
    }
    InputMirrorHistoryEntry *recorded = [self upsertHistoryText:current
                                                        appName:self.targetAppName
                                                       bundleID:self.targetBundleID
                                                        wasSent:wasSent
                                                      timestamp:NSDate.date.timeIntervalSince1970
                                                      sessionID:self.activeSessionHistoryID];
    if (recorded) {
        self.activeSessionHistoryID = endSession ? nil : recorded.identifier;
        NSString *dk = [self currentDraftKey];
        if (dk.length && self.unsyncedDrafts[dk]) {
            self.unsyncedDrafts[dk].historyEntryID = recorded.identifier;
        }
        if (wasSent || recorded.wasSent) {
            self.hasUnreadArchivedDraft = NO;
        } else if (markAlert) {
            self.hasUnreadArchivedDraft = YES;
        }
        [self refreshHistoryQuickPillAppearance];
    } else if (endSession) {
        self.activeSessionHistoryID = nil;
    }
}

- (NSArray<InputMirrorHistoryEntry *> *)filteredHistoryEntries {
    NSString *filter = self.activeHistoryFilterKey ?: @"all";
    if ([filter isEqualToString:@"all"]) {
        return [self.mutableHistoryEntries copy] ?: @[];
    }
    BOOL wantSent = [filter isEqualToString:@"sent"];
    NSMutableArray<InputMirrorHistoryEntry *> *out = [NSMutableArray array];
    for (InputMirrorHistoryEntry *e in self.mutableHistoryEntries) {
        if (e.wasSent == wantSent) [out addObject:e];
    }
    return out;
}

- (void)selectHistoryFilter:(NSString *)filterKey {
    NSString *resolved = filterKey.length ? filterKey : @"all";
    if (![@[@"all", @"draft", @"sent"] containsObject:resolved]) resolved = @"all";
    self.activeHistoryFilterKey = resolved;
    self.historySelectedIndex = 0;
    if (self.historyPanel.visible) {
        [self rebuildHistoryPanelRows];
    }
}

- (void)cycleHistoryFilterByDelta:(NSInteger)delta {
    NSArray<NSString *> *filters = @[@"all", @"draft", @"sent"];
    NSUInteger cur = [filters indexOfObject:self.activeHistoryFilterKey ?: @"all"];
    if (cur == NSNotFound) cur = 0;
    NSInteger count = (NSInteger)filters.count;
    NSInteger next = (((NSInteger)cur + delta) % count + count) % count;
    [self selectHistoryFilter:filters[(NSUInteger)next]];
}

- (BOOL)copyHistoryEntryAtIndex:(NSUInteger)index {
    return [self copyHistoryEntryAtIndex:index toPasteboard:[self syncPasteboard]];
}

- (BOOL)copyHistoryEntryAtIndex:(NSUInteger)index toPasteboard:(NSPasteboard *)pasteboard {
    NSArray<InputMirrorHistoryEntry *> *items = [self filteredHistoryEntries];
    if (index >= items.count) return NO;
    InputMirrorHistoryEntry *entry = items[index];
    if (!entry.text.length) return NO;
    IMForgetClipboardLease(IMClipboardLeases()[pasteboard.name]);
    [pasteboard clearContents];
    BOOL ok = [pasteboard setString:entry.text forType:NSPasteboardTypeString];
    if (ok && index < self.historyRowViews.count) {
        InputMirrorHistoryRowView *row = self.historyRowViews[index];
        row.copiedFlash = YES;
        [row setNeedsDisplay:YES];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            row.copiedFlash = NO;
            [row setNeedsDisplay:YES];
        });
    }
    return ok;
}

- (BOOL)applyHistoryEntryAtIndex:(NSUInteger)index replaceExisting:(BOOL)replaceExisting {
    NSArray<InputMirrorHistoryEntry *> *items = [self filteredHistoryEntries];
    if (index >= items.count) return NO;
    InputMirrorHistoryEntry *entry = items[index];
    if (!entry.text.length) return NO;

    [self hideHistoryPanel];
    self.inPreviewSample = NO;
    NSString *existing = self.textView.string ?: @"";
    if (replaceExisting || existing.length == 0) {
        if (!entry.wasSent) {
            self.activeSessionHistoryID = entry.identifier;
        }
        NSRange fullRange = NSMakeRange(0, existing.length);
        [self.textView applyUndoableReplacementInRange:fullRange
                                            withString:entry.text
                                          newSelection:NSMakeRange(entry.text.length, 0)];
    } else {
        NSRange sel = self.textView.selectedRange;
        if (NSMaxRange(sel) > existing.length) sel = NSMakeRange(existing.length, 0);
        [self.textView applyUndoableReplacementInRange:sel
                                            withString:entry.text
                                          newSelection:NSMakeRange(sel.location + entry.text.length, 0)];
    }
    self.localOriginMask = @"draft_or_history_restore";
    if (entry.manualRecoveryOnly) {
        entry.manualRecoveryOnly = NO;
        [self saveHistoryToDisk];
    }
    [self resumeEditingAfterPopoverAction];
    return YES;
}

- (NSUInteger)removeHistoryMatching:(BOOL (^)(InputMirrorHistoryEntry *))matches {
    NSIndexSet *indexes = [self.mutableHistoryEntries indexesOfObjectsPassingTest:^BOOL(InputMirrorHistoryEntry *entry, NSUInteger index, BOOL *stop) {
        if (!matches(entry)) return NO;
        if ([entry.identifier isEqual:self.activeSessionHistoryID]) self.activeSessionHistoryID = nil;
        return YES;
    }];
    if (!indexes.count) return 0;
    [self.mutableHistoryEntries removeObjectsAtIndexes:indexes];
    [self saveHistoryToDisk];
    [self refreshHistoryQuickPillAppearance];
    if (self.historyPanel.visible) [self rebuildHistoryPanelRows];
    return indexes.count;
}

- (BOOL)removeHistoryEntryWithID:(NSString *)identifier {
    if (!identifier.length) return NO;
    __block BOOL found = NO;
    return [self removeHistoryMatching:^BOOL(InputMirrorHistoryEntry *entry) {
        if (found || ![entry.identifier isEqual:identifier]) return NO;
        found = YES;
        return YES;
    }] > 0;
}

- (NSUInteger)clearSentHistoryEntries {
    return [self removeHistoryMatching:^BOOL(InputMirrorHistoryEntry *entry) {
        return entry.wasSent;
    }];
}

- (NSUInteger)clearHistoryEntriesOlderThanInterval:(NSTimeInterval)ageSeconds referenceTime:(NSTimeInterval)nowEpoch {
    NSTimeInterval ref = nowEpoch > 0 ? nowEpoch : NSDate.date.timeIntervalSince1970;
    return [self removeHistoryMatching:^BOOL(InputMirrorHistoryEntry *entry) {
        return ref - entry.updatedAt > ageSeconds;
    }];
}

- (NSUInteger)clearAllHistoryEntries {
    NSUInteger removed = self.mutableHistoryEntries.count;
    [self.mutableHistoryEntries removeAllObjects];
    self.activeSessionHistoryID = nil;
    self.hasUnreadArchivedDraft = NO;
    [self saveHistoryToDisk];
    [self refreshHistoryQuickPillAppearance];
    if (self.historyPanel.visible) [self rebuildHistoryPanelRows];
    return removed;
}

- (void)layoutHistoryQuickPill {
    if (!self.historyQuickPill || !self.cardSurface) return;
    NSString *title = self.historyQuickPill.titleText ?: @"历史";
    NSDictionary *attrs = @{ NSFontAttributeName: [NSFont systemFontOfSize:11.0 weight:NSFontWeightSemibold] };
    CGFloat textW = ceil([title sizeWithAttributes:attrs].width);
    CGFloat pillW = MAX(54.0, textW + (self.historyQuickPill.highlightAlert ? 22.0 : 28.0));
    NSRect bounds = self.cardSurface.bounds;
    self.historyQuickPill.frame = NSMakeRect(MAX(14.0, NSWidth(bounds) - pillW - IMPaletteForStyle(self.style)->rightInset), 6.0, pillW, 21.0);
}

- (void)refreshHistoryQuickPillAppearance {
    if (!self.historyQuickPill) return;
    NSUInteger totalCount = self.mutableHistoryEntries.count;
    NSUInteger unsentCount = 0;
    for (InputMirrorHistoryEntry *entry in self.mutableHistoryEntries) {
        if (!entry.wasSent) unsentCount++;
    }
    if (unsentCount == 0 && self.hasUnreadArchivedDraft) {
        self.hasUnreadArchivedDraft = NO;
    }
    NSString *label = @"历史";
    if (self.hasUnreadArchivedDraft) {
        label = @"刚暂存草稿";
    } else if (totalCount > 0) {
        label = [NSString stringWithFormat:@"历史 · %lu", (unsigned long)totalCount];
    }
    self.historyQuickPill.titleText = label;
    self.historyQuickPill.highlightAlert = self.hasUnreadArchivedDraft;
    self.historyQuickPill.activeOpen = self.historyPanel.visible;
    self.historyQuickPill.subtleWhenEmpty = (totalCount == 0 && !self.hasUnreadArchivedDraft);

    NSColor *muted = (self.style == InputMirrorStyleGlass) ? NSColor.secondaryLabelColor : [self currentMutedColor];
    self.historyQuickPill.fillColor = [[self currentCodeBgColor] colorWithAlphaComponent:0.86];
    self.historyQuickPill.borderColor = [muted colorWithAlphaComponent:0.26];
    self.historyQuickPill.textColor = muted;
    self.historyQuickPill.accentColor = [self currentAccentColor];
    [self layoutHistoryQuickPill];
    [self.historyQuickPill setNeedsDisplay:YES];
}

- (NSMenu *)historyCleanupMenuWithTitle:(NSString *)title includeInfo:(BOOL)includeInfo {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:title];
    if (includeInfo) {
        NSMenuItem *info = [[NSMenuItem alloc] initWithTitle:@"超过 7 天的记录会自动清理" action:nil keyEquivalent:@""];
        info.enabled = NO;
        [menu addItem:info];
        [menu addItem:NSMenuItem.separatorItem];
    }
    NSArray *titles = @[@"清理已发送记录（保留未发送草稿）", @"清理 24 小时前的记录", @"清空全部历史记录"];
    SEL actions[] = {@selector(contextClearSentHistory:), @selector(contextClearOlderThan24hHistory:), @selector(contextClearAllHistory:)};
    for (NSUInteger i = 0; i < titles.count; i++) {
        if (i == 2) [menu addItem:NSMenuItem.separatorItem];
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:titles[i] action:actions[i] keyEquivalent:@""];
        item.target = self;
        [menu addItem:item];
    }
    return menu;
}

- (NSMenu *)buildInputContextMenuWithBaseMenu:(NSMenu *)baseMenu {
    NSMenu *menu = baseMenu ? [baseMenu copy] : [[NSMenu alloc] initWithTitle:@"镜像输入"];
    if (self.hasRetainedUserClipboardToRestore) {
        NSMenuItem *restore = [menu addItemWithTitle:@"恢复发送前剪贴板" action:@selector(contextRestoreRetainedClipboard:) keyEquivalent:@""];
        restore.target = self;
    }
    if (menu.numberOfItems > 0) {
        [menu addItem:[NSMenuItem separatorItem]];
    }
    NSUInteger count = self.mutableHistoryEntries.count;
    NSString *openTitle = count > 0
        ? [NSString stringWithFormat:@"查看历史内容与草稿（%lu 条）…", (unsigned long)count]
        : @"查看历史内容与草稿…";
    NSMenuItem *openItem = [[NSMenuItem alloc] initWithTitle:openTitle action:@selector(contextOpenHistory:) keyEquivalent:@"y"];
    openItem.keyEquivalentModifierMask = NSEventModifierFlagCommand;
    openItem.target = self;
    [menu addItem:openItem];

    if (count > 0) {
        NSMenuItem *copyLatest = [[NSMenuItem alloc] initWithTitle:@"复制最近一条历史内容" action:@selector(contextCopyLatestHistory:) keyEquivalent:@""];
        copyLatest.target = self;
        [menu addItem:copyLatest];

        NSMenu *cleanSub = [self historyCleanupMenuWithTitle:@"清理历史内容" includeInfo:NO];
        NSMenuItem *cleanRoot = [[NSMenuItem alloc] initWithTitle:@"清理历史记录" action:nil keyEquivalent:@""];
        cleanRoot.submenu = cleanSub;
        [menu addItem:cleanRoot];
    }
    if ([self latestAckDiagnosticSummary].length) {
        NSMenuItem *diagnostic = [[NSMenuItem alloc] initWithTitle:@"复制最近确认状态码" action:@selector(contextCopyAckDiagnostic:) keyEquivalent:@""];
        diagnostic.target = self;
        [menu addItem:diagnostic];
    }
    return menu;
}

- (void)contextOpenHistory:(id)sender { [self showHistoryPanel]; }
- (void)contextCopyLatestHistory:(id)sender {
    if (self.mutableHistoryEntries.count > 0) {
        NSPasteboard *pb = [self syncPasteboard];
        IMForgetClipboardLease(IMClipboardLeases()[pb.name]);
        [pb clearContents];
        [pb setString:self.mutableHistoryEntries.firstObject.text forType:NSPasteboardTypeString];
    }
}
- (void)contextClearSentHistory:(id)sender { [self clearSentHistoryEntries]; }
- (void)contextClearOlderThan24hHistory:(id)sender { [self clearHistoryEntriesOlderThanInterval:86400.0 referenceTime:NSDate.date.timeIntervalSince1970]; }
- (void)contextClearAllHistory:(id)sender { [self clearAllHistoryEntries]; }

static const CGFloat kHistoryHeaderHeight = 34.0;
static const CGFloat kHistoryFooterHeight = 30.0;
static const CGFloat kHistoryRowHeight = 56.0;
static const NSUInteger kHistoryMaxVisibleRows = 5;

- (void)buildHistoryPanel {
    NSRect frame = NSMakeRect(0, 0, 500.0, 240.0);
    PanelSurface *card;
    NSVisualEffectView *glass;
    InputMirrorSkillMenuPanel *hp = IMCreatePopover(frame, &card, &glass);
    self.historyCard = card;
    self.historyGlass = glass;

    NSView *headerBar = [[NSView alloc] initWithFrame:NSMakeRect(0, NSHeight(frame) - kHistoryHeaderHeight, NSWidth(frame), kHistoryHeaderHeight)];
    headerBar.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin;
    [card addSubview:headerBar];
    self.historyHeaderBar = headerBar;

    NSButton *cleanBtn = [NSButton buttonWithTitle:@"清理 ▾" target:self action:@selector(openHistoryCleanupMenu:)];
    cleanBtn.bordered = NO;
    cleanBtn.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightMedium];
    cleanBtn.frame = NSMakeRect(NSWidth(frame) - 70.0, 5.0, 58.0, 24.0);
    cleanBtn.autoresizingMask = NSViewMinXMargin;
    cleanBtn.toolTip = @"选择清理已发送记录、24 小时前记录或清空全部（超过 7 天自动清理）";
    [headerBar addSubview:cleanBtn];
    self.historyCleanupButton = cleanBtn;

    NSView *headerDiv = IMCreateLayeredView(card, NSMakeRect(10.0, NSHeight(frame) - kHistoryHeaderHeight - 1.0, NSWidth(frame) - 20.0, 1.0),
        NSViewWidthSizable | NSViewMinYMargin, 0);
    self.historyHeaderDivider = headerDiv;

    NSScrollView *scroll = IMCreateScrollView(card, NSMakeRect(0, kHistoryFooterHeight + 1.0, NSWidth(frame), NSHeight(frame) - kHistoryHeaderHeight - kHistoryFooterHeight - 2.0),
        NSViewWidthSizable | NSViewHeightSizable, YES);
    self.historyScroll = scroll;

    NSView *listContainer = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, NSWidth(frame), 10.0)];
    scroll.documentView = listContainer;
    self.historyListContainer = listContainer;

    NSTextField *emptyLabel = IMCreateLabel(card, @"最近 7 天暂无镜像输入记录\n在输入框打字或切换焦点时会自动暂存草稿", [NSFont systemFontOfSize:12.0 weight:NSFontWeightRegular],
        NSMakeRect(20.0, 58.0, NSWidth(frame) - 40.0, 38.0), NSViewWidthSizable);
    emptyLabel.alignment = NSTextAlignmentCenter;
    emptyLabel.maximumNumberOfLines = 2;
    emptyLabel.hidden = YES;

    self.historyEmptyLabel = emptyLabel;

    NSView *footerDiv = IMCreateLayeredView(card, NSMakeRect(10.0, kHistoryFooterHeight, NSWidth(frame) - 20.0, 1.0),
        NSViewWidthSizable | NSViewMaxYMargin, 0);
    self.historyFooterDivider = footerDiv;

    NSTextField *footerHint = IMCreateLabel(card, @"↵ 填入输入框 · ⌘C 复制 · ⌫ 删除单条", [NSFont systemFontOfSize:10.5 weight:NSFontWeightMedium],
        NSMakeRect(14.0, 6.0, NSWidth(frame) - 150.0, 16.0), NSViewWidthSizable | NSViewMaxYMargin);

    self.historyFooterHintLabel = footerHint;

    NSTextField *retentionLabel = IMCreateLabel(card, @"保留 7 天自动清理", [NSFont monospacedSystemFontOfSize:10.5 weight:NSFontWeightMedium],
        NSMakeRect(NSWidth(frame) - 134.0, 6.0, 120.0, 16.0), NSViewMinXMargin | NSViewMaxYMargin);
    retentionLabel.alignment = NSTextAlignmentRight;

    self.historyFooterRetentionLabel = retentionLabel;

    self.historyPanel = hp;
}

- (void)applyHistoryPanelStyle {
    if (!self.historyCard) return;
    IMStyleMirrorSurface(self.historyCard, self.historyGlass, self.style);
    NSColor *muted = (self.style == InputMirrorStyleGlass) ? NSColor.secondaryLabelColor : [self currentMutedColor];
    self.historyHeaderDivider.layer.backgroundColor = [muted colorWithAlphaComponent:0.18].CGColor;
    self.historyFooterDivider.layer.backgroundColor = [muted colorWithAlphaComponent:0.20].CGColor;
    self.historyCleanupButton.contentTintColor = muted;
    self.historyEmptyLabel.textColor = muted;
    self.historyFooterHintLabel.textColor = muted;
    self.historyFooterRetentionLabel.textColor = [muted colorWithAlphaComponent:0.82];
    [self.historyCard setNeedsDisplay:YES];
    if (self.historyPanel.visible) {
        [self rebuildHistoryPanelRows];
    }
}

- (void)openHistoryCleanupMenu:(id)sender {
    NSMenu *menu = [self historyCleanupMenuWithTitle:@"清理历史" includeInfo:YES];
    NSView *anchor = self.historyCleanupButton ?: self.historyHeaderBar;
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, NSHeight(anchor.bounds) + 2.0) inView:anchor];
}

- (void)toggleHistoryPanel:(id)sender {
    if (self.historyPanel.visible) {
        [self hideHistoryPanel];
        [self resumeEditingAfterPopoverAction];
    } else {
        [self showHistoryPanel];
    }
}

- (void)showHistoryPanel {
    if (!self.panel.visible) {
        [self showPanelAndFocus:YES];
    }
    [self hideSkillMenu];
    if (!self.inPreviewSample && self.textView.string.length > 0 && self.hasLocalEditsPendingSync) {
        [self captureCurrentInputToHistoryAsSent:NO markUnreadAlert:NO endSession:NO];
    }
    [self pruneExpiredHistoryEntriesWithReferenceTime:NSDate.date.timeIntervalSince1970];
    self.hasUnreadArchivedDraft = NO;
    self.historySelectedIndex = 0;
    [self rebuildHistoryPanelRows];
    [self resumeEditingAfterPopoverAction];
    [self.historyPanel orderFrontRegardless];
    [self refreshHistoryQuickPillAppearance];
}

- (void)hideHistoryPanel {
    if (self.historyPanel.visible) {
        [self.historyPanel orderOut:nil];
    }
    [self refreshHistoryQuickPillAppearance];
}

- (void)repositionHistoryPanel {
    if (!self.panel || !self.historyPanel) return;
    NSArray<InputMirrorHistoryEntry *> *items = [self filteredHistoryEntries];
    NSUInteger visibleRows = MIN(items.count, kHistoryMaxVisibleRows);
    CGFloat bodyHeight = (items.count == 0) ? 92.0 : (visibleRows * kHistoryRowHeight + 8.0);
    CGFloat totalHeight = kHistoryHeaderHeight + 1.0 + bodyHeight + 1.0 + kHistoryFooterHeight;

    NSRect parentFrame = self.panel.frame;
    CGFloat width = MIN(MAX(NSWidth(parentFrame) * 0.92, 420.0), 580.0);
    NSScreen *screen = self.panel.screen ?: NSScreen.mainScreen;
    NSRect visible = screen ? screen.visibleFrame : NSMakeRect(0, 0, 1440, 900);

    // Align right edge with mirror panel (directly anchored under the bottom-right quick entry pill!)
    CGFloat x = NSMaxX(parentFrame) - width;
    if (x < NSMinX(visible) + 8.0) x = NSMinX(visible) + 8.0;
    if (x + width > NSMaxX(visible) - 8.0) x = MAX(NSMinX(visible) + 8.0, NSMaxX(visible) - 8.0 - width);

    CGFloat gap = 6.0;
    CGFloat belowY = NSMinY(parentFrame) - gap - totalHeight;
    CGFloat aboveY = NSMaxY(parentFrame) + gap;
    CGFloat y = belowY;
    if (belowY < NSMinY(visible) + 8.0 && (aboveY + totalHeight) <= NSMaxY(visible) - 8.0) {
        y = aboveY;
    } else if (belowY < NSMinY(visible) + 8.0) {
        y = MAX(NSMinY(visible) + 8.0, aboveY);
    }

    [self.historyPanel setFrame:NSMakeRect(x, y, width, totalHeight) display:YES];
    self.historyHeaderBar.frame = NSMakeRect(0, totalHeight - kHistoryHeaderHeight, width, kHistoryHeaderHeight);
    self.historyCleanupButton.frame = NSMakeRect(width - 70.0, 5.0, 58.0, 24.0);
    self.historyHeaderDivider.frame = NSMakeRect(10.0, totalHeight - kHistoryHeaderHeight - 1.0, width - 20.0, 1.0);
    self.historyScroll.frame = NSMakeRect(0, kHistoryFooterHeight + 1.0, width, bodyHeight);
    self.historyEmptyLabel.frame = NSMakeRect(20.0, kHistoryFooterHeight + floor((bodyHeight - 36.0) * 0.5), width - 40.0, 36.0);
    self.historyFooterDivider.frame = NSMakeRect(10.0, kHistoryFooterHeight, width - 20.0, 1.0);
    self.historyFooterHintLabel.frame = NSMakeRect(14.0, 7.0, width - 154.0, 16.0);
    self.historyFooterRetentionLabel.frame = NSMakeRect(width - 134.0, 7.0, 120.0, 16.0);
}

- (void)rebuildHistoryPanelRows {
    if (!self.historyPanel) return;
    // Rebuild filter tabs in header bar (preserving cleanup button)
    for (NSView *sub in [self.historyHeaderBar.subviews copy]) {
        if (sub != self.historyCleanupButton) [sub removeFromSuperview];
    }

    NSUInteger allCount = self.mutableHistoryEntries.count;
    NSUInteger draftCount = 0, sentCount = 0;
    for (InputMirrorHistoryEntry *e in self.mutableHistoryEntries) {
        if (e.wasSent) sentCount++;
        else draftCount++;
    }
    self.historyCleanupButton.hidden = (allCount == 0);

    NSArray<NSDictionary *> *tabDefs = @[
        @{@"key": @"all",   @"title": [NSString stringWithFormat:@"全部 %lu", (unsigned long)allCount]},
        @{@"key": @"draft", @"title": [NSString stringWithFormat:@"未发送草稿 %lu", (unsigned long)draftCount]},
        @{@"key": @"sent",  @"title": [NSString stringWithFormat:@"已发送 %lu", (unsigned long)sentCount]},
    ];

    NSColor *accent = [self currentAccentColor];
    NSColor *muted = (self.style == InputMirrorStyleGlass) ? NSColor.secondaryLabelColor : [self currentMutedColor];
    NSColor *textColor = [self currentTextColor];
    NSDictionary *measureAttrs = @{ NSFontAttributeName: [NSFont systemFontOfSize:11.5 weight:NSFontWeightSemibold] };

    NSMutableArray<InputMirrorCategoryTabView *> *tabs = [NSMutableArray arrayWithCapacity:tabDefs.count];
    __weak InputMirrorController *weakSelf = self;
    CGFloat tx = 10.0;
    for (NSDictionary *def in tabDefs) {
        NSString *key = def[@"key"];
        NSString *title = def[@"title"];
        CGFloat w = ceil([title sizeWithAttributes:measureAttrs].width) + 18.0;
        InputMirrorCategoryTabView *tab = [[InputMirrorCategoryTabView alloc] initWithFrame:NSMakeRect(tx, 3.0, w, kHistoryHeaderHeight - 6.0)];
        tab.categoryKey = key;
        tab.titleText = title;
        tab.activeTab = [key isEqualToString:(self.activeHistoryFilterKey ?: @"all")];
        tab.accentColor = accent;
        tab.mutedColor = muted;
        tab.onSelect = ^(NSString *selectedKey) {
            [weakSelf selectHistoryFilter:selectedKey];
        };
        [self.historyHeaderBar addSubview:tab];
        [tabs addObject:tab];
        tx += w + 4.0;
    }
    self.historyFilterTabViews = tabs;

    for (NSView *sub in [self.historyListContainer.subviews copy]) {
        [sub removeFromSuperview];
    }

    NSArray<InputMirrorHistoryEntry *> *filtered = [self filteredHistoryEntries];
    [self repositionHistoryPanel];
    CGFloat width = NSWidth(self.historyPanel.frame);

    self.historyEmptyLabel.hidden = (filtered.count > 0);
    self.historyScroll.hidden = (filtered.count == 0);
    if (filtered.count == 0) {
        if ([self.activeHistoryFilterKey isEqualToString:@"draft"]) {
            self.historyEmptyLabel.stringValue = @"暂无未发送草稿\n切换输入框时未同步的文字会自动暂存在这里";
        } else if ([self.activeHistoryFilterKey isEqualToString:@"sent"]) {
            self.historyEmptyLabel.stringValue = @"最近 7 天暂无已发送记录";
        } else {
            self.historyEmptyLabel.stringValue = @"最近 7 天暂无镜像输入记录\n在输入框打字或切换焦点时会自动暂存草稿";
        }
        self.historyRowViews = @[];
        return;
    }

    CGFloat contentH = filtered.count * kHistoryRowHeight + 8.0;
    self.historyListContainer.frame = NSMakeRect(0, 0, width, contentH);
    NSColor *selBg = [accent colorWithAlphaComponent:0.15];
    NSColor *pillBg = [self currentCodeBgColor];

    NSMutableArray<InputMirrorHistoryRowView *> *rows = [NSMutableArray arrayWithCapacity:filtered.count];
    for (NSUInteger i = 0; i < filtered.count; i++) {
        InputMirrorHistoryEntry *entry = filtered[i];
        CGFloat rowY = contentH - 4.0 - (i + 1) * kHistoryRowHeight;
        InputMirrorHistoryRowView *row = [[InputMirrorHistoryRowView alloc] initWithFrame:NSMakeRect(0, rowY, width, kHistoryRowHeight)];
        row.autoresizingMask = NSViewWidthSizable;
        row.rowIndex = (NSInteger)i;
        row.entry = entry;
        row.selectionColor = selBg;
        row.textColor = textColor;
        row.mutedColor = muted;
        row.accentColor = accent;
        row.pillBgColor = pillBg;
        row.toolTip = entry.text;
        NSString *entryID = [entry.identifier copy];
        row.onHover = ^(NSInteger idx) {
            [weakSelf selectHistoryRow:idx scrollToVisible:NO];
        };
        row.onCopy = ^(NSInteger idx) {
            [weakSelf copyHistoryEntryAtIndex:(NSUInteger)idx];
        };
        row.onApply = ^(NSInteger idx) {
            BOOL optHeld = (NSEvent.modifierFlags & NSEventModifierFlagOption) != 0;
            [weakSelf applyHistoryEntryAtIndex:(NSUInteger)idx replaceExisting:!optHeld];
        };
        row.onDelete = ^(NSInteger idx) {
            (void)idx;
            [weakSelf removeHistoryEntryWithID:entryID];
        };
        [self.historyListContainer addSubview:row];
        [rows addObject:row];
    }
    self.historyRowViews = rows;

    CGFloat topY = MAX(0.0, NSHeight(self.historyListContainer.frame) - NSHeight(self.historyScroll.contentView.bounds));
    [self.historyScroll.contentView scrollToPoint:NSMakePoint(0, topY)];
    [self.historyScroll reflectScrolledClipView:self.historyScroll.contentView];
    NSInteger safeIdx = MIN(MAX(0, self.historySelectedIndex), (NSInteger)rows.count - 1);
    [self selectHistoryRow:safeIdx scrollToVisible:NO];
}

- (void)selectHistoryRow:(NSInteger)index scrollToVisible:(BOOL)scrollToVisible {
    if (!self.historyRowViews.count) return;
    NSInteger count = (NSInteger)self.historyRowViews.count;
    NSInteger clamped = ((index % count) + count) % count;
    self.historySelectedIndex = clamped;
    for (NSInteger i = 0; i < count; i++) {
        self.historyRowViews[(NSUInteger)i].selectedRow = (i == clamped);
    }
    if (scrollToVisible) {
        InputMirrorHistoryRowView *target = self.historyRowViews[(NSUInteger)clamped];
        [self.historyListContainer scrollRectToVisible:target.frame];
    }
}

- (BOOL)handleHistoryPanelKeyDown:(NSEvent *)event {
    if (!self.historyPanel.visible) return NO;
    unsigned short keyCode = event.keyCode;
    NSEventModifierFlags mods = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
    BOOL hasCmd = (mods & NSEventModifierFlagCommand) != 0;
    BOOL hasOpt = (mods & NSEventModifierFlagOption) != 0;
    BOOL hasCtrl = (mods & NSEventModifierFlagControl) != 0;
    BOOL hasShift = (mods & NSEventModifierFlagShift) != 0;
    BOOL hasMods = (hasCmd || hasOpt || hasCtrl || hasShift);

    if (keyCode == kVK_Escape && !hasMods) {
        [self hideHistoryPanel];
        [self resumeEditingAfterPopoverAction];
        return YES;
    }
    if (keyCode == kVK_Tab && (hasShift || hasCtrl) && !hasCmd && !hasOpt) {
        [self cycleHistoryFilterByDelta:(hasShift && !hasCtrl) ? -1 : 1];
        return YES;
    }
    if ((keyCode == kVK_RightArrow || keyCode == kVK_LeftArrow) && hasOpt && !hasCmd && !hasCtrl && !hasShift) {
        [self cycleHistoryFilterByDelta:(keyCode == kVK_RightArrow) ? 1 : -1];
        return YES;
    }
    if (keyCode == kVK_DownArrow && !hasMods) {
        [self selectHistoryRow:self.historySelectedIndex + 1 scrollToVisible:YES];
        return YES;
    }
    if (keyCode == kVK_UpArrow && !hasMods) {
        [self selectHistoryRow:self.historySelectedIndex - 1 scrollToVisible:YES];
        return YES;
    }
    if ((keyCode == kVK_Return || keyCode == kVK_ANSI_KeypadEnter) && (!hasMods || (hasOpt && !hasCmd && !hasCtrl && !hasShift))) {
        if (self.historyRowViews.count > 0) {
            [self applyHistoryEntryAtIndex:(NSUInteger)self.historySelectedIndex replaceExisting:!hasOpt];
        }
        return YES;
    }
    NSString *key = event.charactersIgnoringModifiers.lowercaseString;
    if (hasCmd && !hasOpt && !hasCtrl && !hasShift && [key isEqualToString:@"c"]) {
        if (self.historyRowViews.count > 0) {
            [self copyHistoryEntryAtIndex:(NSUInteger)self.historySelectedIndex];
            return YES;
        }
    }
    if ((keyCode == kVK_Delete || keyCode == kVK_ForwardDelete) && (!hasMods || (hasCmd && !hasOpt && !hasCtrl && !hasShift))) {
        NSArray<InputMirrorHistoryEntry *> *filtered = [self filteredHistoryEntries];
        if (self.historySelectedIndex >= 0 && (NSUInteger)self.historySelectedIndex < filtered.count) {
            [self removeHistoryEntryWithID:filtered[(NSUInteger)self.historySelectedIndex].identifier];
            return YES;
        }
    }
    return NO;
}

@end
