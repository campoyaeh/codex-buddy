#import "InputMirror.h"
#import "PanelTheme.h"

NS_ASSUME_NONNULL_BEGIN

typedef struct {
    uint32_t light;
    uint32_t dark;
} IMMirrorInk;

typedef struct {
    IMMirrorInk paper;
    IMMirrorInk border;
    IMMirrorInk text;
    IMMirrorInk accent;
    IMMirrorInk muted;
    IMMirrorInk code;
    CGFloat radius;
    CGFloat leftInset;
    CGFloat rightInset;
} IMMirrorPalette;

const IMMirrorPalette *IMPaletteForStyle(InputMirrorStyle style);
NSColor *IMMirrorColor(IMMirrorInk ink);
NSFont *IMMirrorBodyFont(InputMirrorStyle style, CGFloat size);
NSFont *IMMirrorTitleFont(InputMirrorStyle style);
void IMStyleMirrorSurface(PanelSurface *surface, NSVisualEffectView *glass, InputMirrorStyle style);
void IMDrawMirrorStationery(InputMirrorStyle style, NSRect bounds, CGFloat headerHeight);
NSImage *IMMirrorStyleSwatch(InputMirrorStyle style);

NS_ASSUME_NONNULL_END

void DrawInputMirrorPrinterMotion(NSRect bounds, NSRect caret, CGFloat progress);
void DrawInputMirrorWritingMotion(NSRect bounds, NSRect caret, CGFloat progress);
