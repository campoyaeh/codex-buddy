#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#import <sys/file.h>
#import <unistd.h>
#import <sqlite3.h>
#import "Celebration.h"
#import "PanelTheme.h"
#import "WaitingForemanStage.h"
#import "AntigravityNavigation.h"
#import "InputMirror.h"
#import "Updater.h"
#import "StateContract.h"
#import "MonitorSupervisor.h"
#import "BoundedDiagnostics.h"

static const CGFloat TaskPanelWidth = 264;
static const CGFloat TaskPanelHeader = 36;
static const CGFloat TaskRowPitch = 30;
static const CGFloat SubtaskRowPitch = 26;

static NSString *DataDirectory(void) { return NSProcessInfo.processInfo.environment[@"TASK_PANEL_DATA_DIR"] ?: [NSHomeDirectory() stringByAppendingPathComponent:@".codex/task-manager"]; }
static BOOL IsBuddyBundle(void) { return [NSBundle.mainBundle.bundleIdentifier isEqual:@"com.campoyaeh.codex-buddy"]; }
static NSString *PanelScriptsDirectory(void) {
    NSString *resources = NSBundle.mainBundle.resourcePath;
    if (resources.length && [NSFileManager.defaultManager fileExistsAtPath:[resources stringByAppendingPathComponent:@"task_monitor.py"]]) {
        return resources;
    }
    if (IsBuddyBundle()) return [NSHomeDirectory() stringByAppendingPathComponent:@".codex/bin"];
    return NSProcessInfo.processInfo.arguments.firstObject.stringByDeletingLastPathComponent;
}
static NSString *LaunchAgentLabel(void) { return @"com.openai.codex-task-complete-popup.watch"; }
static NSString *LaunchAgentPlistPath(void) {
    return [NSHomeDirectory() stringByAppendingPathComponent:[@"Library/LaunchAgents" stringByAppendingPathComponent:[LaunchAgentLabel() stringByAppendingPathExtension:@"plist"]]];
}
static BOOL IsLaunchAtLoginEnabled(void) {
    return [NSFileManager.defaultManager fileExistsAtPath:LaunchAgentPlistPath()];
}
static BOOL SetLaunchAtLoginEnabled(BOOL enabled, NSError **errorOut) {
    NSString *plistPath = LaunchAgentPlistPath();
    NSString *domain = [NSString stringWithFormat:@"gui/%u", getuid()];
    NSString *service = [NSString stringWithFormat:@"%@/%@", domain, LaunchAgentLabel()];
    if (!enabled) {
        NSTask *bootout = [NSTask new];
        bootout.executableURL = [NSURL fileURLWithPath:@"/bin/launchctl"];
        bootout.arguments = @[@"bootout", service];
        bootout.standardOutput = NSFileHandle.fileHandleWithNullDevice;
        bootout.standardError = NSFileHandle.fileHandleWithNullDevice;
        [bootout launchAndReturnError:NULL];
        [bootout waitUntilExit];
        if ([NSFileManager.defaultManager fileExistsAtPath:plistPath]) {
            return [NSFileManager.defaultManager removeItemAtPath:plistPath error:errorOut];
        }
        return YES;
    }
    NSString *agentsDir = plistPath.stringByDeletingLastPathComponent;
    if (![NSFileManager.defaultManager createDirectoryAtPath:agentsDir withIntermediateDirectories:YES attributes:nil error:errorOut]) {
        return NO;
    }
    NSString *codexDir = [NSHomeDirectory() stringByAppendingPathComponent:@".codex"];
    [NSFileManager.defaultManager createDirectoryAtPath:codexDir withIntermediateDirectories:YES attributes:nil error:NULL];
    NSString *executable = NSBundle.mainBundle.executablePath ?: NSProcessInfo.processInfo.arguments.firstObject;
    NSString *logPath = [codexDir stringByAppendingPathComponent:@"task-complete-popup-watch.log"];
    NSDictionary *plist = @{
        @"Label": LaunchAgentLabel(),
        @"ProgramArguments": @[executable, @"--watch"],
        @"RunAtLoad": @YES,
        @"KeepAlive": @{@"SuccessfulExit": @NO},
        @"ProcessType": @"Interactive",
        @"LimitLoadToSessionType": @"Aqua",
        @"ThrottleInterval": @5,
        @"StandardOutPath": logPath,
        @"StandardErrorPath": logPath,
    };
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:plist format:NSPropertyListXMLFormat_v1_0 options:0 error:errorOut];
    if (!data || ![data writeToFile:plistPath options:NSDataWritingAtomic error:errorOut]) return NO;
    NSTask *bootstrap = [NSTask new];
    bootstrap.executableURL = [NSURL fileURLWithPath:@"/bin/launchctl"];
    bootstrap.arguments = @[@"bootstrap", domain, plistPath];
    bootstrap.standardOutput = NSFileHandle.fileHandleWithNullDevice;
    bootstrap.standardError = NSFileHandle.fileHandleWithNullDevice;
    [bootstrap launchAndReturnError:NULL];
    [bootstrap waitUntilExit];
    return YES;
}
static BOOL HasSystemPython3(void) {
    if (![NSFileManager.defaultManager isExecutableFileAtPath:@"/usr/bin/python3"]) return NO;
    NSTask *check = [NSTask new];
    check.executableURL = [NSURL fileURLWithPath:@"/usr/bin/xcode-select"];
    check.arguments = @[@"-p"];
    check.standardOutput = NSFileHandle.fileHandleWithNullDevice;
    check.standardError = NSFileHandle.fileHandleWithNullDevice;
    if (![check launchAndReturnError:NULL]) return NO;
    [check waitUntilExit];
    return check.terminationStatus == 0;
}
static NSDictionary *ReadJSON(NSString *name) {
    NSData *data = [NSData dataWithContentsOfFile:[DataDirectory() stringByAppendingPathComponent:name]];
    id value = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    return [value isKindOfClass:NSDictionary.class] ? value : nil;
}
// Validate each record independently so one broken row cannot hide its siblings.
static BOOL SnapshotRowHasTextFields(id row, NSArray<NSString *> *keys) {
    if (![row isKindOfClass:NSDictionary.class] || ![row[@"id"] isKindOfClass:NSString.class] || ![row[@"id"] length]) return NO;
    for (NSString *key in keys) {
        if (row[key] && ![row[key] isKindOfClass:NSString.class]) return NO;
    }
    return YES;
}

static NSArray *SnapshotTasks(id rows) {
    if (![rows isKindOfClass:NSArray.class]) return @[];
    NSArray *textFields = @[@"title",@"turn",@"status",@"provider",@"source",@"app",@"project",@"bundle_id",
                            @"navigation",@"navigation_id",@"open_url",@"resume_command",@"waiting_kind"];
    NSMutableArray *tasks = [NSMutableArray arrayWithCapacity:[rows count]];
    for (NSDictionary *row in rows) {
        if (!SnapshotRowHasTextFields(row, textFields)) continue;
        if (row[@"updated"] && ![row[@"updated"] respondsToSelector:@selector(doubleValue)]) continue;
        if (row[@"subtasks"]) {
            NSMutableDictionary *parent = [row mutableCopy];
            parent[@"subtasks"] = SnapshotTasks(row[@"subtasks"]);
            [tasks addObject:parent];
        } else {
            [tasks addObject:row];
        }
    }
    return tasks;
}

static NSArray *SnapshotSources(NSDictionary *snapshot) {
    id rows = snapshot[@"sources"];
    if (![rows isKindOfClass:NSArray.class]) return @[];
    NSArray *textFields = @[@"name",@"state",@"mode",@"detail",@"error",@"error_code",@"setup_error"];
    NSMutableArray *sources = [NSMutableArray arrayWithCapacity:[rows count]];
    for (NSDictionary *row in rows) {
        if (!SnapshotRowHasTextFields(row, textFields)) continue;
        if (row[@"disabled"] && ![row[@"disabled"] respondsToSelector:@selector(boolValue)]) continue;
        if (row[@"apps"]) {
            NSMutableArray *paths = [NSMutableArray array];
            if ([row[@"apps"] isKindOfClass:NSArray.class]) {
                for (id path in row[@"apps"]) if ([path isKindOfClass:NSString.class]) [paths addObject:path];
            }
            NSMutableDictionary *source = [row mutableCopy];
            source[@"apps"] = paths;
            [sources addObject:source];
        } else {
            [sources addObject:row];
        }
    }
    return sources;
}

static NSString *MonitorUserFacingError(BOOL pythonAvailable, BOOL stale, NSString *snapshotError, BOOL retrying) {
    if (!pythonAvailable) return @"缺少 Python 3，请在终端运行 xcode-select --install";
    if ([snapshotError isKindOfClass:NSString.class] && snapshotError.length) return snapshotError;
    if (retrying) return @"采集程序重试中，可查看本地诊断记录";
    return stale ? @"正在连接任务状态…" : @"";
}
@interface CenteredLabel : NSTextField
@end
@implementation CenteredLabel
- (void)drawRect:(NSRect)dirtyRect {
    NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
    style.alignment = self.alignment;
    style.lineBreakMode = NSLineBreakByTruncatingTail;
    NSDictionary *attributes = @{NSFontAttributeName:self.font, NSForegroundColorAttributeName:self.textColor, NSParagraphStyleAttributeName:style};
    CGFloat height = [self.stringValue sizeWithAttributes:attributes].height;
    [self.stringValue drawInRect:NSMakeRect(0,(self.bounds.size.height-height)/2,self.bounds.size.width,height) withAttributes:attributes];
}
@end
static NSTextField *Label(NSString *text, CGFloat size, NSColor *color) {
    NSTextField *field = [CenteredLabel labelWithString:text ?: @""];
    field.font = [NSFont systemFontOfSize:size];
    field.textColor = color;
    field.lineBreakMode = NSLineBreakByTruncatingTail;
    return field;
}
static NSString *DismissalKey(NSDictionary *task) { return TaskDismissalKey(task[@"turn"], task[@"status"]); }

static NSColor *StatusColor(NSString *status) {
    if ([status isEqual:@"waiting"]) return NSColor.systemYellowColor;
    if ([status isEqual:@"completed"]) return NSColor.systemBlueColor;
    return NSColor.systemGreenColor;
}
static NSString *StatusTitle(NSString *status) {
    if ([status isEqual:@"waiting"]) return @"待输入";
    if ([status isEqual:@"completed"]) return @"已完成";
    return @"进行中";
}
// Preserve contrast for small symbols in both appearances.
static NSColor *StatusInk(NSString *status) {
    if ([status isEqual:@"waiting"]) return PanelColor(0x88500C,0xFFCA72,1);
    if ([status isEqual:@"completed"]) return PanelColor(0x215CA8,0x83BAFF,1);
    return PanelColor(0x13673E,0x77D7A1,1);
}
static NSString *StatusSymbol(NSString *status) {
    if ([status isEqual:@"waiting"]) return @"exclamationmark.circle.fill";
    if ([status isEqual:@"completed"]) return @"checkmark.circle.fill";
    if ([status isEqual:@"running"]) return @"play.circle.fill";
    return @"clock";
}

static NSImage *StatusIcon(NSString *status) {
    NSImage *symbol = [NSImage imageWithSystemSymbolName:StatusSymbol(status)
                              accessibilityDescription:status ? StatusTitle(status) : @"历史"];
    // The foreground and disc are separate SF Symbol layers.
    NSArray<NSColor *> *palette = status ? @[PanelColor(0xFFFFFF,0x19212B,1),StatusInk(status)] : @[NSColor.secondaryLabelColor];
    return [symbol imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPaletteColors:palette]];
}
static void ApplyWaitingRowAnimation(PanelSurface *row, NSAppearance *appearance) {
    NSColor *amber = PanelColor(0xe5a000, 0xffd60a, 1.0);
    row.fillColor = [amber colorWithAlphaComponent:0.08];
    row.outlineColor = [amber colorWithAlphaComponent:0.28];
    row.layer.borderWidth = 0.75;
    if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) return;
    CFTimeInterval duration = 1.8;
    CFTimeInterval phase = fmod(CACurrentMediaTime(), duration);
    CAMediaTimingFunction *ease = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    [(appearance ?: row.effectiveAppearance) performAsCurrentDrawingAppearance:^{
        id lowBg = (id)[amber colorWithAlphaComponent:0.05].CGColor;
        id highBg = (id)[amber colorWithAlphaComponent:0.155].CGColor;
        id lowBorder = (id)[amber colorWithAlphaComponent:0.14].CGColor;
        id highBorder = (id)[amber colorWithAlphaComponent:0.52].CGColor;
        CAKeyframeAnimation *bgPulse = [CAKeyframeAnimation animationWithKeyPath:@"backgroundColor"];
        bgPulse.values = @[lowBg, highBg, lowBg];
        bgPulse.keyTimes = @[@0.0, @0.5, @1.0];
        bgPulse.timingFunctions = @[ease, ease];
        CAKeyframeAnimation *borderPulse = [CAKeyframeAnimation animationWithKeyPath:@"borderColor"];
        borderPulse.values = @[lowBorder, highBorder, lowBorder];
        borderPulse.keyTimes = @[@0.0, @0.5, @1.0];
        borderPulse.timingFunctions = @[ease, ease];
        CAAnimationGroup *rowGroup = [CAAnimationGroup animation];
        rowGroup.animations = @[bgPulse, borderPulse];
        rowGroup.duration = duration;
        rowGroup.repeatCount = HUGE_VALF;
        rowGroup.removedOnCompletion = NO;
        rowGroup.timeOffset = phase;
        [row.layer addAnimation:rowGroup forKey:@"waitingRowPulse"];
    }];
}
static NSImage *SourceIcon(NSDictionary *task) {
    static NSCache<NSString *, NSImage *> *cache;
    if (!cache) cache = [NSCache new];
    NSString *provider = task[@"provider"] ?: @"";
    NSString *key = [NSString stringWithFormat:@"%@:%@:%@",provider,task[@"bundle_id"] ?: @"",task[@"app"] ?: @""];
    NSImage *cached = [cache objectForKey:key];
    if (cached) return cached;
    NSURL *application = nil;
    if ([provider isEqual:@"codex"])
        application = [NSWorkspace.sharedWorkspace URLForApplicationToOpenURL:[NSURL URLWithString:@"codex://threads/"]];
    if (!application && [task[@"bundle_id"] length])
        application = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:task[@"bundle_id"]];
    if (!application && [task[@"app"] length]) {
        for (NSString *root in @[@"/Applications",[NSHomeDirectory() stringByAppendingPathComponent:@"Applications"]]) {
            NSString *path = [root stringByAppendingPathComponent:[task[@"app"] stringByAppendingPathExtension:@"app"]];
            if ([NSFileManager.defaultManager fileExistsAtPath:path]) { application = [NSURL fileURLWithPath:path]; break; }
        }
    }
    if (!application && ![provider isEqual:@"codex"]) {
        for (NSDictionary *source in SnapshotSources(ReadJSON(@"snapshot.json"))) {
            if (![source[@"id"] isEqual:provider]) continue;
            for (NSString *path in source[@"apps"]) {
                if ([NSFileManager.defaultManager fileExistsAtPath:path]) { application = [NSURL fileURLWithPath:path]; break; }
            }
            break;
        }
    }
    NSImage *icon = application ? [NSWorkspace.sharedWorkspace iconForFile:application.path] : nil;
    if (!icon) {
        BOOL terminal = [@[@"qwencode",@"gemini",@"copilot",@"opencode"] containsObject:provider];
        icon = [NSImage imageWithSystemSymbolName:terminal ? @"terminal" : @"app.dashed" accessibilityDescription:task[@"source"]];
    }
    if (icon && application) [cache setObject:icon forKey:key];
    return icon;
}
@interface TaskButton : NSButton
@property(copy) NSString *threadID;
@property(copy) NSString *taskStatus;
@end
@implementation TaskButton
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (void)drawRect:(NSRect)dirtyRect {
    if (self.bordered) {
        NSColor *fill = self.highlighted ? PanelColor(0xdce3eb,0x4d4d4d,1) : PanelColor(0xe8edf4,0x383838,1);
        [fill setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds,1,1) xRadius:6 yRadius:6] fill];
    }
    if (self.action == @selector(toggleCollapsed:)) {
        CGFloat direction = [self.title isEqual:@"展开"] ? 1 : -1;
        NSPoint center = NSMakePoint(NSMidX(self.bounds), NSMidY(self.bounds));
        NSBezierPath *chevron = [NSBezierPath bezierPath];
        [chevron moveToPoint:NSMakePoint(center.x-3.5,center.y-direction*1.5)];
        [chevron lineToPoint:NSMakePoint(center.x,center.y+direction*2)];
        [chevron lineToPoint:NSMakePoint(center.x+3.5,center.y-direction*1.5)];
        chevron.lineWidth = 1.4;
        chevron.lineCapStyle = NSLineCapStyleRound;
        [NSColor.secondaryLabelColor setStroke];
        [chevron stroke];
        return;
    }
    NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
    style.alignment = self.alignment;
    style.lineBreakMode = NSLineBreakByTruncatingTail;
    CGFloat textX = 3;
    if (self.taskStatus || self.action == @selector(openTask:)) {
        // Draw inside the button so the symbol and title share one click target.
        BOOL row = self.action == @selector(openTask:);
        CGFloat size = row ? 13 : 12;
        CGFloat x = row ? 6 : 4;
        NSRect icon = NSMakeRect(x, floor((NSHeight(self.bounds)-size)/2), size, size);
        [StatusIcon(self.taskStatus) drawInRect:icon fromRect:NSZeroRect operation:NSCompositingOperationSourceOver
                                      fraction:1 respectFlipped:YES hints:nil];
        textX = NSMaxX(icon) + (row ? 5 : 1);
    }
    NSDictionary *attributes = @{NSFontAttributeName:self.font ?: [NSFont systemFontOfSize:12], NSForegroundColorAttributeName:self.contentTintColor ?: NSColor.labelColor, NSParagraphStyleAttributeName:style};
    CGFloat textHeight = [self.title sizeWithAttributes:attributes].height;
    [self.title drawInRect:NSMakeRect(textX,(self.bounds.size.height-textHeight)/2,self.bounds.size.width-textX-3,textHeight) withAttributes:attributes];
}
@end
@interface FlippedDocument : NSView
@end
@implementation FlippedDocument
- (BOOL)isFlipped { return YES; }
@end
@interface PanelScroller : NSScroller
@end
@implementation PanelScroller
+ (BOOL)isCompatibleWithOverlayScrollers { return self == PanelScroller.class; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (void)drawKnob {
    NSRect knob = [self rectForPart:NSScrollerKnob];
    if (!self.enabled || NSIsEmptyRect(knob)) return;
    CGFloat width = MIN(4, NSWidth(knob));
    knob = NSInsetRect(knob, (NSWidth(knob) - width) / 2, 0);
    BOOL highContrast = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldIncreaseContrast;
    [PanelColor(0x172131,0xffffff,highContrast ? 0.72 : 0.42) setFill];
    [[NSBezierPath bezierPathWithRoundedRect:knob xRadius:width / 2 yRadius:width / 2] fill];
}
- (void)drawKnobSlotInRect:(NSRect)slot highlight:(BOOL)highlight {
    if (!self.enabled || NSIsEmptyRect(slot)) return;
    NSRect rail = NSMakeRect(NSMidX([self rectForPart:NSScrollerKnob]) - 1, NSMinY(slot), 2, NSHeight(slot));
    [PanelColor(0x172131,0xffffff,highlight ? 0.15 : 0.07) setFill];
    [[NSBezierPath bezierPathWithRoundedRect:rail xRadius:1 yRadius:1] fill];
}
@end

static NSScrollView *PanelScrollView(NSRect frame, CGFloat documentHeight) {
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:frame];
    scroll.drawsBackground = NO;
    if (documentHeight > NSHeight(frame)) {
        PanelScroller *scroller = [[PanelScroller alloc] initWithFrame:NSMakeRect(0,0,12,NSHeight(frame))];
        scroller.controlSize = NSControlSizeSmall;
        scroll.verticalScroller = scroller;
        scroll.hasVerticalScroller = YES;
    }
    NSView *document = [[FlippedDocument alloc] initWithFrame:NSMakeRect(0,0,scroll.contentSize.width,documentHeight)];
    document.autoresizingMask = NSViewWidthSizable;
    scroll.documentView = document;
    return scroll;
}

@interface HoverPanelSurface : PanelSurface
@property(nonatomic, copy) void (^onMouseEntered)(void);
@property(nonatomic, copy) void (^onMouseExited)(void);
@end
@implementation HoverPanelSurface {
    NSTrackingArea *_hoverArea;
}
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_hoverArea) [self removeTrackingArea:_hoverArea];
    _hoverArea = [[NSTrackingArea alloc] initWithRect:self.bounds
                                              options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                owner:self
                                             userInfo:nil];
    [self addTrackingArea:_hoverArea];
}
- (void)mouseEntered:(NSEvent *)event {
    if (self.onMouseEntered) self.onMouseEntered();
}
- (void)mouseExited:(NSEvent *)event {
    if (self.onMouseExited) self.onMouseExited();
}
@end

@interface FloatingPanel : NSPanel
@property BOOL allowKeyWindow;
@property(copy) void (^orderingChanged)(void);
@end
@implementation FloatingPanel
- (BOOL)canBecomeKeyWindow { return self.allowKeyWindow; }
- (BOOL)canBecomeMainWindow { return NO; }
- (void)orderWindow:(NSWindowOrderingMode)place relativeTo:(NSInteger)number {
    [super orderWindow:place relativeTo:number];
    if (self.orderingChanged) self.orderingChanged();
}
- (void)orderFrontRegardless {
    [super orderFrontRegardless];
    if (self.orderingChanged) self.orderingChanged();
}
@end
@interface PanelController : NSObject <NSApplicationDelegate, NSWindowDelegate, NSSearchFieldDelegate>
@property(strong) FloatingPanel *panel;
@property(strong) FloatingPanel *foremanWindow;
@property(strong) WaitingForemanStage *foremanStage;
@property(copy) NSString *firstWaitingID;
@property(strong) CelebrationController *celebration;
@property(strong) SettingsStore *settingsStore;
@property(strong) InputMirrorController *inputMirror;
@property(strong) AppUpdater *updater;
@property(strong) NSStatusItem *statusItem;
@property(strong) NSTask *monitor;
@property(strong) MonitorSupervisor *monitorSupervisor;
@property BOOL pythonAvailable;
@property(copy) BOOL (^pythonAvailabilityProbe)(void);
@property(strong) NSTimer *timer;
@property(copy) NSArray *tasks;
@property(copy) NSArray *history;
@property BOOL showingHistory;
@property NSUInteger historyLimit;
@property(copy) NSString *historyQuery;
@property(strong) NSSearchField *historySearchField;
@property(copy) NSString *signature;
@property(strong) NSNumber *lastSnapshotInode;
@property(strong) NSNumber *lastSnapshotSize;
@property(strong) NSDate *lastDismissedMtime;
@property(copy) NSString *monitorError;
@property(copy) NSString *toastMessage;
@property BOOL toastIsError;
@property(strong) NSTimer *toastTimer;
@property BOOL collapsed;
@property BOOL preview;
@property BOOL launchedInteractively;
@property BOOL rebuilding;
@property BOOL animateResize;
@property BOOL completionPulse;
@property(strong) NSMutableSet *removingTasks;
@property(strong) NSMutableSet *openingTasks;
@property(strong) NSMutableSet *expandedTasks;
@property(strong) NSMutableDictionary *dismissed;
@property(strong) NSWindow *integrationsWindow;
@property(strong) NSTask *integrationSetup;
@property(strong) BoundedDiagnostics *integrationDiagnostics;
@property(copy) NSString *sourcesSignature;
@property(weak) NSButton *floatingVisibilityButton;
@property(weak) NSButton *launchAtLoginButton;
@property(weak) NSButton *accessibilityButton;
@property(weak) NSButton *integrationsAccessibilityButton;
@property(weak) NSButton *updateCheckButton;
@property BOOL navigatingAntigravity;
@property(copy) NSString *antigravityNotice;
@property BOOL antigravityNeedsPermission;
@property(strong) NSTimer *antigravityNoticeTimer;
@property BOOL didHintAntigravityPermission;
@property BOOL didHintAntigravitySearch;
@property(strong) NSTimer *autoCollapseTimer;
@property BOOL pointerInsidePanel;
@property NSTimeInterval autoCollapseDelay;
@property NSTimeInterval hoverExitCollapseDelay;
@property EventHotKeyRef mirrorHotKeyRef;
@property EventHandlerRef mirrorHotKeyHandler;
- (void)refresh;
- (void)rebuild;
- (void)updateStatusItemVisibility;
- (BOOL)isAutoCollapseEnabled;
- (BOOL)isDoNotDisturbEnabled;
- (void)showToast:(NSString *)message isError:(BOOL)isError duration:(NSTimeInterval)duration;
- (void)panelPointerDidEnter;
- (void)panelPointerDidExit;
- (void)scheduleAutoCollapseTimer;
- (void)scheduleAutoCollapseAfterDelay:(NSTimeInterval)delay;
- (void)cancelAutoCollapseTimer;
- (void)toggleInputMirrorFromMenu:(id)sender;
@end

static OSStatus MirrorHotKeyCallback(EventHandlerCallRef nextHandler, EventRef theEvent, void *userData) {
    PanelController *controller = (__bridge PanelController *)userData;
    dispatch_async(dispatch_get_main_queue(), ^{
        [controller toggleInputMirrorFromMenu:nil];
        BOOL enabled = [controller.settingsStore.mutableSettings[@"inputMirrorEnabled"] boolValue];
        if (controller.settingsStore.lastSaveError) return;
        [controller showToast:enabled ? @"已开启全局输入镜像（⌥⌘M）" : @"已关闭全局输入镜像（⌥⌘M）" isError:NO duration:2.2];
    });
    return noErr;
}
@implementation PanelController
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    self.removingTasks = [NSMutableSet set];
    self.openingTasks = [NSMutableSet set];
    self.expandedTasks = [NSMutableSet set];
    self.dismissed = [ReadJSON(@"dismissed.json") mutableCopy] ?: [NSMutableDictionary dictionary];
    self.collapsed = YES;
    self.historyLimit = 10;
    self.autoCollapseDelay = 10.0;
    self.hoverExitCollapseDelay = 1.0;
    self.settingsStore = [[SettingsStore alloc] initWithDirectory:DataDirectory()];
    self.celebration = [[CelebrationController alloc] initWithSettingsStore:self.settingsStore];
    [self.celebration applyTheme];
    self.inputMirror = [[InputMirrorController alloc] initWithDataDirectory:DataDirectory()];
    self.inputMirror.previewMode = self.preview;
    self.inputMirror.style = (InputMirrorStyle)[self.settingsStore.mutableSettings[@"inputMirrorStyle"] integerValue];
    self.inputMirror.excludeIDEs = [self.settingsStore.mutableSettings[@"inputMirrorExcludeIDEs"] boolValue];
    self.inputMirror.enabled = [self.settingsStore.mutableSettings[@"inputMirrorEnabled"] boolValue];
    self.updater = [[AppUpdater alloc] init];
    __weak PanelController *weakSelf = self;
    self.celebration.protectedWindowFrames = ^NSArray<NSValue *> *{
        return weakSelf.inputMirror.visibleWindowFrames ?: @[];
    };
    self.inputMirror.onHistorySaveError = ^(NSError *error) { [weakSelf showToast:@"输入历史保存失败，当前草稿仍保留" isError:YES duration:3]; };
    self.celebration.settingSaveFailed = ^(NSError *error) { [weakSelf reportSettingsSaveFailure:error]; };
    self.updater.onStatusChange = ^(NSString *status) {
        if (weakSelf.celebration.saveStatus) weakSelf.celebration.saveStatus.stringValue = status;
        if (weakSelf.updater.latestVersion.length && UpdaterCompareVersions(weakSelf.updater.latestVersion, UpdaterCurrentVersion()) == NSOrderedDescending) {
            weakSelf.updateCheckButton.title = [NSString stringWithFormat:@"更新至 v%@", weakSelf.updater.latestVersion];
            weakSelf.updateCheckButton.contentTintColor = NSColor.systemBlueColor;
        }
    };
    self.celebration.settingDidChange = ^(NSString *key) {
        if ([key isEqual:@"showStatusItem"]) [weakSelf updateStatusItemVisibility];
        if ([key isEqual:@"mascotID"] || [key isEqual:@"theme"] || [key isEqual:@"doNotDisturb"]) [weakSelf rebuild];
        if ([key isEqual:@"inputMirrorEnabled"]) [weakSelf applyInputMirrorSettingFromUser:YES];
        if ([key isEqual:@"inputMirrorExcludeIDEs"]) {
            weakSelf.inputMirror.excludeIDEs = [weakSelf.settingsStore.mutableSettings[@"inputMirrorExcludeIDEs"] boolValue];
        }
        if ([key isEqual:@"inputMirrorStyle"]) {
            weakSelf.inputMirror.style = (InputMirrorStyle)[weakSelf.settingsStore.mutableSettings[@"inputMirrorStyle"] integerValue];
            if (!weakSelf.preview) [weakSelf.inputMirror showPreviewSample];
        }
        if ([key isEqual:@"autoCollapsePanel"]) [weakSelf applyAutoCollapseSetting];
    };
    self.celebration.previewInputMirror = ^{
        [weakSelf.inputMirror showPreviewSample];
    };
    self.celebration.resetInputMirrorPosition = ^{
        [weakSelf.inputMirror resetSavedPosition];
        if (!weakSelf.preview) [weakSelf.inputMirror showPreviewSample];
        if (weakSelf.celebration.saveStatus) weakSelf.celebration.saveStatus.stringValue = @"输入镜像浮窗位置已重置";
    };
    self.celebration.clearInputMirrorHistory = ^{
        NSUInteger cleared = [weakSelf.inputMirror clearAllHistoryEntries];
        NSString *msg = cleared > 0
            ? [NSString stringWithFormat:@"已清空 %lu 条镜像输入历史（超过 7 天会自动清理）", (unsigned long)cleared]
            : @"当前暂无镜像输入历史记录（超过 7 天会自动清理）";
        if (weakSelf.celebration.saveStatus) weakSelf.celebration.saveStatus.stringValue = msg;
        [weakSelf showToast:msg isError:NO duration:2.2];
    };
    self.panel = [[FloatingPanel alloc] initWithContentRect:NSMakeRect(0,0,TaskPanelWidth,80)
        styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
    self.panel.becomesKeyOnlyIfNeeded = YES;
    self.panel.delegate = self;
    self.panel.level = NSFloatingWindowLevel;
    self.panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary;
    self.panel.backgroundColor = NSColor.clearColor;
    self.panel.opaque = NO;
    self.panel.hasShadow = YES;
    self.panel.hidesOnDeactivate = NO;
    self.panel.movableByWindowBackground = YES;
    self.panel.releasedWhenClosed = NO;
    [self updateStatusItemVisibility];
    NSRect screen = NSScreen.mainScreen.visibleFrame;
    NSString *saved = [[NSUserDefaults standardUserDefaults] stringForKey:@"TaskPanelFrame"];
    if (!saved && IsBuddyBundle()) {
        saved = [NSUserDefaults.standardUserDefaults persistentDomainForName:@"codex-task-complete-popup"][@"TaskPanelFrame"];
    }
    NSRect initialFrame = NSMakeRect(NSMaxX(screen)-TaskPanelWidth-20, NSMaxY(screen)-110,TaskPanelWidth,80);
    NSRect frame = saved ? NSRectFromString(saved) : initialFrame;
    BOOL onScreen = NO;
    for (NSScreen *display in NSScreen.screens) if (NSIntersectsRect(display.visibleFrame, frame)) onScreen = YES;
    if (!onScreen) frame = initialFrame;
    [self.panel setFrame:frame display:NO];
    if (!self.preview) {
        self.pythonAvailable=HasSystemPython3();
        if (self.pythonAvailable) {
            [self startMonitor];
            NSString *integrationsPath = [DataDirectory() stringByAppendingPathComponent:@"integrations.json"];
            if (![NSFileManager.defaultManager fileExistsAtPath:integrationsPath]) {
                [self setupIntegrations:nil];
            }
        } else {
            self.monitorError = @"缺少 Python 3，请在终端运行 xcode-select --install";
        }
    }
    [self refresh];
    if (!self.preview) [self.panel orderFrontRegardless];
    if (self.launchedInteractively && !self.preview) {
        [self showMainPanel:nil];
        if (!self.pythonAvailable) {
            NSAlert *alert = [NSAlert new];
            alert.messageText = @"需要安装 Python 3 运行环境";
            alert.informativeText = @"工头喵依赖系统 Python 3 来读取本地任务状态。请在「终端」运行：\n\nxcode-select --install\n\n安装完成后重新打开工头喵即可。";
            [alert addButtonWithTitle:@"好"];
            [alert runModal];
        }
    }
    self.timer = [NSTimer scheduledTimerWithTimeInterval:1 target:self selector:@selector(refresh) userInfo:nil repeats:YES];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(screenChanged:) name:NSApplicationDidChangeScreenParametersNotification object:nil];
    if (!self.preview) {
        [self registerMirrorHotKey];
        // Silent background update check at most once every 24 hours
        NSTimeInterval lastCheck = [NSUserDefaults.standardUserDefaults doubleForKey:@"LastUpdateCheckTime"];
        if (NSDate.date.timeIntervalSince1970 - lastCheck > 86400) {
            [NSUserDefaults.standardUserDefaults setDouble:NSDate.date.timeIntervalSince1970 forKey:@"LastUpdateCheckTime"];
            [self.updater checkForUpdatesInteractive:NO completion:nil];
        }
    }
    if (!self.preview) UpdaterAcknowledgeStartup();
}
- (void)registerMirrorHotKey {
    EventTypeSpec spec = { kEventClassKeyboard, kEventHotKeyPressed };
    EventHandlerRef handler = NULL;
    if (InstallApplicationEventHandler(&MirrorHotKeyCallback, 1, &spec, (__bridge void *)self, &handler) == noErr) {
        self.mirrorHotKeyHandler = handler;
        EventHotKeyID hotKeyID = { 'CBIM', 1 };
        EventHotKeyRef ref = NULL;
        // Option + Command + M
        if (RegisterEventHotKey(kVK_ANSI_M, cmdKey | optionKey, hotKeyID, GetApplicationEventTarget(), 0, &ref) == noErr) {
            self.mirrorHotKeyRef = ref;
        }
    }
}
- (void)unregisterMirrorHotKey {
    if (self.mirrorHotKeyRef) {
        UnregisterEventHotKey(self.mirrorHotKeyRef);
        self.mirrorHotKeyRef = NULL;
    }
    if (self.mirrorHotKeyHandler) {
        RemoveEventHandler(self.mirrorHotKeyHandler);
        self.mirrorHotKeyHandler = NULL;
    }
}
- (void)startMonitor {
    if (!self.pythonAvailable || (self.monitorSupervisor.failures && !self.monitorSupervisor.task.running))
        self.pythonAvailable=self.pythonAvailabilityProbe ? self.pythonAvailabilityProbe() : HasSystemPython3();
    if (!self.pythonAvailable) { self.monitorError=MonitorUserFacingError(NO,YES,nil,NO); return; }
    if ([self.monitorError hasPrefix:@"缺少 Python 3"]) self.monitorError=nil;

    if (!self.monitorSupervisor) {
        self.monitorSupervisor = [[MonitorSupervisor alloc] initWithExecutable:@"/usr/bin/python3" arguments:@[[PanelScriptsDirectory() stringByAppendingPathComponent:@"task_monitor.py"], @"--parent", [NSString stringWithFormat:@"%d",getpid()]]];
        self.monitorSupervisor.diagnosticPath = [DataDirectory() stringByAppendingPathComponent:@"monitor-diagnostic.log"];
    }
    [self.monitorSupervisor tick]; self.monitor = self.monitorSupervisor.task;
    if (!self.monitor.running && self.monitorSupervisor.failures) self.monitorError = @"采集程序重试中，可查看本地诊断记录";
}
- (void)refresh {
    if (self.integrationsWindow.visible) {
        [self updateIntegrations];
        [self updateAccessibilityButtons];
    }
    if (self.celebration.settingsWindow.visible) {
        [self applyInputMirrorSettingFromUser:NO];
        [self updateAccessibilityButtons];
    }
    if (self.preview || self.removingTasks.count) return;
    [self startMonitor];
    NSString *snapshotPath = [DataDirectory() stringByAppendingPathComponent:@"snapshot.json"];
    NSString *dismissedPath = [DataDirectory() stringByAppendingPathComponent:@"dismissed.json"];
    NSDictionary *attrs = [NSFileManager.defaultManager attributesOfItemAtPath:snapshotPath error:NULL];
    NSDictionary *dismissedAttrs = [NSFileManager.defaultManager attributesOfItemAtPath:dismissedPath error:NULL];
    BOOL snapshotStale = (!attrs || [attrs.fileModificationDate timeIntervalSinceNow] < -8);
    NSNumber *inode = attrs[NSFileSystemFileNumber];
    NSNumber *fileSize = attrs[NSFileSize];
    NSDate *dismissedMtime = dismissedAttrs.fileModificationDate;
    // Fast path: skip parsing large snapshot.json when only heartbeat mtime changed
    if (self.signature && !snapshotStale && !self.monitorError.length &&
        inode && [inode isEqual:self.lastSnapshotInode] &&
        fileSize && [fileSize isEqual:self.lastSnapshotSize] &&
        ((!dismissedMtime && !self.lastDismissedMtime) || [dismissedMtime isEqual:self.lastDismissedMtime])) {
        return;
    }
    self.lastSnapshotInode = inode;
    self.lastSnapshotSize = fileSize;
    self.lastDismissedMtime = dismissedMtime;
    NSDictionary *snapshot = ReadJSON(@"snapshot.json");
    if (!snapshot) {
        self.lastSnapshotInode = nil;
        self.lastSnapshotSize = nil;
    }
    NSArray *incoming = SnapshotTasks(snapshot[@"tasks"]);
    NSArray *history = SnapshotTasks(snapshot[@"history"]);
    NSMutableArray *tasks = [NSMutableArray array];
    for (NSDictionary *task in incoming) {
        BOOL active = [@[@"running", @"waiting", @"completed"] containsObject:task[@"status"]];
        BOOL dismissed = [self.dismissed[task[@"id"]] isEqual:DismissalKey(task)];
        if (!active || dismissed) continue;
        NSArray *rawSubs = [task[@"subtasks"] isKindOfClass:NSArray.class] ? task[@"subtasks"] : nil;
        if (rawSubs.count) {
            NSMutableArray *filteredSubs = [NSMutableArray array];
            for (NSDictionary *sub in rawSubs) {
                BOOL subActive = [@[@"running", @"waiting", @"completed"] containsObject:sub[@"status"]];
                BOOL subDismissed = [self.dismissed[sub[@"id"]] isEqual:DismissalKey(sub)];
                if (subActive && !subDismissed) [filteredSubs addObject:sub];
            }
            if (filteredSubs.count != rawSubs.count) {
                NSMutableDictionary *copy = [task mutableCopy];
                if (filteredSubs.count) copy[@"subtasks"] = filteredSubs;
                else [copy removeObjectForKey:@"subtasks"];
                [tasks addObject:copy];
                continue;
            }
        }
        [tasks addObject:task];
    }
    NSString *error = MonitorUserFacingError(self.pythonAvailable,!snapshot || snapshotStale,snapshot[@"error"],self.monitorSupervisor.failures && !self.monitorSupervisor.task.running);
    NSData *data = [NSJSONSerialization dataWithJSONObject:@[tasks,history,error] options:NSJSONWritingSortedKeys error:NULL];
    NSString *signature = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if ([self.signature isEqual:signature]) return;
    self.completionPulse = NO;
    for (NSDictionary *task in tasks) {
        if (![task[@"status"] isEqual:@"completed"]) continue;
        BOOL alreadyCompleted = NO;
        for (NSDictionary *previous in self.tasks) {
            if ([previous[@"id"] isEqual:task[@"id"]] && [previous[@"turn"] isEqual:task[@"turn"]] && [previous[@"status"] isEqual:@"completed"]) alreadyCompleted = YES;
        }
        if (self.signature && !alreadyCompleted) self.completionPulse = YES;
    }
    BOOL hadTasks = self.tasks.count > 0;
    BOOL hasNewActivity = NO;
    for (NSDictionary *task in tasks) {
        BOOL known = NO;
        for (NSDictionary *previous in self.tasks) {
            if ([previous[@"id"] isEqual:task[@"id"]] && [previous[@"turn"] isEqual:task[@"turn"]] && [previous[@"status"] isEqual:task[@"status"]]) known = YES;
        }
        if (!known) hasNewActivity = YES;
    }
    BOOL dnd = [self isDoNotDisturbEnabled];
    BOOL autoCollapse = [self isAutoCollapseEnabled];
    if (autoCollapse) {
        if (!self.signature) {
            self.collapsed = YES;
        } else if (!tasks.count && !self.showingHistory) {
            self.collapsed = YES;
            [self cancelAutoCollapseTimer];
        } else if (hasNewActivity && !dnd) {
            self.collapsed = NO;
            [self scheduleAutoCollapseTimer];
        }
    } else {
        if (!tasks.count && !self.showingHistory) self.collapsed = YES;
        else if ((!hadTasks || hasNewActivity) && !dnd) self.collapsed = NO;
    }
    self.animateResize = self.signature != nil;
    self.signature = signature;
    self.tasks = tasks;
    self.history = history;
    self.monitorError = error;
    [self rebuild];
    if (self.completionPulse && !dnd) [self.celebration showOnScreen:self.panel.screen ?: NSScreen.mainScreen];
    self.animateResize = NO;
    self.completionPulse = NO;
}
- (void)updateStatusItemVisibility {
    if (![self.settingsStore.mutableSettings[@"showStatusItem"] boolValue]) {
        if (self.statusItem) {
            [NSStatusBar.systemStatusBar removeStatusItem:self.statusItem];
            self.statusItem = nil;
            // Keep the floating panel reachable when its menu-bar entry is removed.
            if (!self.preview) [self.panel orderFrontRegardless];
        }
        [self updateFloatingVisibilityButton];
        return;
    }
    if (self.statusItem) return;
    self.statusItem = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    self.statusItem.button.image = MascotImage(self.settingsStore.mutableSettings[@"mascotID"],20);
    self.statusItem.button.imagePosition = NSImageLeft;
    self.statusItem.button.title = [NSString stringWithFormat:@" %lu", (unsigned long)self.tasks.count];
    self.statusItem.button.toolTip = @"点击进入主面板，右键显示菜单";
    self.statusItem.button.target = self;
    self.statusItem.button.action = @selector(statusClicked:);
    [self.statusItem.button sendActionOn:NSEventMaskLeftMouseUp|NSEventMaskRightMouseUp];
    [self updateFloatingVisibilityButton];
}
- (NSMenu *)statusMenu {
    NSMenu *menu = [NSMenu new];
    [menu addItemWithTitle:@"进入主面板" action:@selector(showMainPanel:) keyEquivalent:@""].target = self;
    [menu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *collapseItem = [menu addItemWithTitle:@"单屏自动收起" action:@selector(toggleAutoCollapseFromMenu:) keyEquivalent:@""];
    collapseItem.target = self;
    collapseItem.state = [self isAutoCollapseEnabled] ? NSControlStateValueOn : NSControlStateValueOff;
    NSMenuItem *mirrorItem = [menu addItemWithTitle:@"全局输入镜像（⌥⌘M）" action:@selector(toggleInputMirrorFromMenu:) keyEquivalent:@""];
    mirrorItem.target = self;
    mirrorItem.state = [self.settingsStore.mutableSettings[@"inputMirrorEnabled"] boolValue] ? NSControlStateValueOn : NSControlStateValueOff;
    NSMenuItem *dndItem = [menu addItemWithTitle:@"勿扰模式（暂停庆祝与弹出）" action:@selector(toggleDoNotDisturbFromMenu:) keyEquivalent:@""];
    dndItem.target = self;
    dndItem.state = [self isDoNotDisturbEnabled] ? NSControlStateValueOn : NSControlStateValueOff;
    [menu addItem:[NSMenuItem separatorItem]];
    [menu addItemWithTitle:@"检查更新…" action:@selector(checkForUpdates:) keyEquivalent:@""].target = self;
    [menu addItemWithTitle:@"退出应用" action:@selector(quitApplication:) keyEquivalent:@""].target = self;
    NSMenuItem *diagnostics = [menu insertItemWithTitle:@"导出诊断信息…" action:@selector(exportDiagnostics:) keyEquivalent:@"" atIndex:MAX(0,(NSInteger)menu.numberOfItems-1)]; diagnostics.target=self;
    return menu;
}
- (void)exportDiagnostics:(id)sender {
    NSSavePanel *panel=NSSavePanel.savePanel; panel.nameFieldStringValue=@"codex-buddy-diagnostics.json";
    if ([panel runModal]!=NSModalResponseOK) return;
    NSMutableArray *sources=NSMutableArray.new;
    for (NSDictionary *source in SnapshotSources(ReadJSON(@"snapshot.json"))) {
        NSMutableDictionary *item=NSMutableDictionary.new;
        for (NSString *key in @[@"id",@"state",@"error_code",@"last_success"]) if (source[key]) item[key]=source[key];
        [sources addObject:item];
    }
    NSDictionary *payload=@{@"version":UpdaterCurrentVersion(),@"sources":sources,@"monitor":self.monitorSupervisor.diagnostic ?: @"",@"integration":self.integrationDiagnostics.summary ?: @{},@"ax_notifications":self.inputMirror.axNotificationDiagnostics ?: @{},@"input_mirror":self.inputMirror.syncDiagnostics ?: @{}};
    NSError *error=nil; NSData *data=[NSJSONSerialization dataWithJSONObject:payload options:NSJSONWritingPrettyPrinted error:&error];
    BOOL ok=data && [data writeToURL:panel.URL options:NSDataWritingAtomic error:&error];
    [self showToast:ok?@"已导出诊断信息（不含输入正文）":@"诊断导出失败" isError:!ok duration:3];
}
- (BOOL)isDoNotDisturbEnabled {
    return [self.settingsStore.mutableSettings[@"doNotDisturb"] boolValue];
}
- (void)toggleDoNotDisturbFromMenu:(id)sender {
    BOOL next = ![self isDoNotDisturbEnabled];
    self.settingsStore.mutableSettings[@"doNotDisturb"] = @(next);
    BOOL saved=[self.celebration saveChange:@"doNotDisturb" error:NULL];
    if (saved) [self showToast:next ? @"已开启勿扰模式（暂停庆祝与自动弹出）" : @"已关闭勿扰模式" isError:NO duration:2.4];
}
- (void)checkForUpdates:(id)sender {
    [self.updater checkForUpdatesInteractive:YES completion:nil];
}
- (void)reportSettingsSaveFailure:(NSError *)error {
    self.collapsed=NO;
    [self.panel orderFrontRegardless]; // Non-activating panel: make the failure visible even when settings are closed.
    [self showToast:@"设置保存失败，重启后可能恢复原值，请重试" isError:YES duration:4];
}
- (void)showToast:(NSString *)message isError:(BOOL)isError duration:(NSTimeInterval)duration {
    [self.toastTimer invalidate];
    self.toastTimer = nil;
    self.toastMessage = message;
    self.toastIsError = isError;
    [self rebuild];
    if (duration > 0) {
        __weak PanelController *weakSelf = self;
        self.toastTimer = [NSTimer scheduledTimerWithTimeInterval:duration repeats:NO block:^(NSTimer *timer) {
            PanelController *owner = weakSelf;
            if (!owner) return;
            owner.toastMessage = nil;
            owner.toastIsError = NO;
            owner.toastTimer = nil;
            [owner rebuild];
        }];
    }
}
- (BOOL)isAutoCollapseEnabled {
    return [self.settingsStore.mutableSettings[@"autoCollapsePanel"] boolValue];
}
- (void)toggleAutoCollapseFromMenu:(id)sender {
    BOOL next = ![self isAutoCollapseEnabled];
    self.settingsStore.mutableSettings[@"autoCollapsePanel"] = @(next);
    self.celebration.autoCollapseCheckbox.state = next ? NSControlStateValueOn : NSControlStateValueOff;
    [self.celebration saveChange:@"autoCollapsePanel"];
}
- (void)applyAutoCollapseSetting {
    if (![self isAutoCollapseEnabled]) {
        [self cancelAutoCollapseTimer];
        return;
    }
    if (!self.pointerInsidePanel && !self.collapsed) {
        self.collapsed = YES;
        self.animateResize = !self.preview;
        [self rebuild];
        self.animateResize = NO;
    }
}
- (void)cancelAutoCollapseTimer {
    [self.autoCollapseTimer invalidate];
    self.autoCollapseTimer = nil;
}
- (void)scheduleAutoCollapseTimer {
    NSTimeInterval delay = self.autoCollapseDelay > 0 ? self.autoCollapseDelay : 10.0;
    [self scheduleAutoCollapseAfterDelay:delay];
}
- (void)scheduleAutoCollapseAfterDelay:(NSTimeInterval)delay {
    [self cancelAutoCollapseTimer];
    if (![self isAutoCollapseEnabled] || self.pointerInsidePanel || self.collapsed) return;
    __weak PanelController *weakSelf = self;
    self.autoCollapseTimer = [NSTimer timerWithTimeInterval:delay repeats:NO block:^(NSTimer *timer) {
        PanelController *owner = weakSelf;
        if (!owner || ![owner isAutoCollapseEnabled] || owner.pointerInsidePanel || owner.collapsed) return;
        owner.collapsed = YES;
        owner.animateResize = !owner.preview;
        [owner rebuild];
        owner.animateResize = NO;
    }];
    [NSRunLoop.mainRunLoop addTimer:self.autoCollapseTimer forMode:NSRunLoopCommonModes];
}
- (void)panelPointerDidEnter {
    self.pointerInsidePanel = YES;
    [self cancelAutoCollapseTimer];
    if ([self isAutoCollapseEnabled] && self.collapsed) {
        self.collapsed = NO;
        self.animateResize = !self.preview;
        [self rebuild];
        self.animateResize = NO;
    }
}
- (void)panelPointerDidExit {
    self.pointerInsidePanel = NO;
    if ([self isAutoCollapseEnabled] && !self.collapsed) {
        NSTimeInterval exitDelay = self.hoverExitCollapseDelay > 0 ? self.hoverExitCollapseDelay : 1.0;
        [self scheduleAutoCollapseAfterDelay:exitDelay];
    }
}
- (void)toggleInputMirrorFromMenu:(id)sender {
    BOOL next = ![self.settingsStore.mutableSettings[@"inputMirrorEnabled"] boolValue];
    self.settingsStore.mutableSettings[@"inputMirrorEnabled"] = @(next);
    self.celebration.inputMirrorCheckbox.state = next ? NSControlStateValueOn : NSControlStateValueOff;
    [self.celebration saveChange:@"inputMirrorEnabled"];
}
- (void)applyInputMirrorSettingFromUser:(BOOL)fromUser {
    BOOL enabled = [self.settingsStore.mutableSettings[@"inputMirrorEnabled"] boolValue];
    self.inputMirror.enabled = enabled;
    if (!enabled) {
        self.celebration.inputMirrorHint.stringValue = @"已关闭 · 开启后仅对已支持的 AI 应用输入框生效";
        return;
    }
    if (!self.preview && !AXIsProcessTrusted()) {
        if (fromUser) {
            NSDictionary *options = @{(__bridge NSString *)kAXTrustedCheckOptionPrompt: @YES};
            AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)options);
        }
        self.celebration.inputMirrorHint.stringValue = @"需在「系统设置 → 隐私与安全性 → 辅助功能」勾选工头喵后生效";
    } else {
        self.celebration.inputMirrorHint.stringValue = @"已开启 · 仅对已支持的 AI 应用输入框生效，支持跨屏拖动记忆";
    }
}
- (void)statusClicked:(id)sender {
    if (NSApp.currentEvent.type == NSEventTypeRightMouseUp) {
        [[self statusMenu] popUpMenuPositioningItem:nil atLocation:NSMakePoint(0,self.statusItem.button.bounds.size.height) inView:self.statusItem.button];
        return;
    }
    [self showMainPanel:sender];
}
- (void)updateAccessibilityButtons {
    BOOL trusted = AXIsProcessTrusted();
    NSString *title = trusted ? @"辅助功能 · 已授权" : @"辅助功能 · 未授权";
    NSColor *tint = trusted ? NSColor.systemGreenColor : NSColor.systemOrangeColor;
    if (self.accessibilityButton) {
        self.accessibilityButton.title = title;
        self.accessibilityButton.contentTintColor = tint;
    }
    if (self.integrationsAccessibilityButton) {
        self.integrationsAccessibilityButton.title = title;
        self.integrationsAccessibilityButton.contentTintColor = tint;
    }
}
- (void)addMainPanelActions {
    if (self.floatingVisibilityButton) return;
    NSView *root = self.celebration.settingsWindow.contentView;
    // Top-right persistent utility actions (visible across all tabs)
    // Add extra gap before "退出应用" and tint it red so users don't misclick quit.
    NSButton *integrations = [NSButton buttonWithTitle:@"兼容与接入" target:self action:@selector(showIntegrations:)];
    integrations.frame = NSMakeRect(442,508,100,28);
    [root addSubview:integrations];
    NSButton *history = [NSButton buttonWithTitle:@"历史对话" target:self action:@selector(showHistory:)];
    history.frame = NSMakeRect(548,508,86,28);
    [root addSubview:history];
    NSButton *quit = [NSButton buttonWithTitle:@"退出应用" target:self action:@selector(quitApplication:)];
    quit.frame = NSMakeRect(666,508,90,28);
    quit.contentTintColor = NSColor.systemRedColor;
    [root addSubview:quit];

    // Bottom-right version & update check (visible across all tabs)
    NSTextField *versionLabel = [NSTextField labelWithString:[NSString stringWithFormat:@"v%@", UpdaterCurrentVersion()]];
    versionLabel.font = [NSFont systemFontOfSize:11.5];
    versionLabel.textColor = NSColor.tertiaryLabelColor;
    versionLabel.alignment = NSTextAlignmentRight;
    versionLabel.frame = NSMakeRect(548, 18, 96, 18);
    [root addSubview:versionLabel];
    NSButton *updateBtn = [NSButton buttonWithTitle:@"检查更新" target:self action:@selector(checkForUpdates:)];
    updateBtn.bezelStyle = NSBezelStyleRounded;
    updateBtn.controlSize = NSControlSizeSmall;
    updateBtn.frame = NSMakeRect(652, 15, 104, 24);
    [root addSubview:updateBtn];
    self.updateCheckButton = updateBtn;

    // Tab 0 (伙伴与外观) — Row 2 right: Floating task panel visibility
    NSButton *floating = [NSButton buttonWithTitle:@"显示任务浮窗" target:self action:@selector(toggleVisible:)];
    floating.frame = NSMakeRect(592,119,144,28);
    [root addSubview:floating];
    [self.celebration registerTabView:floating forTab:0];
    self.floatingVisibilityButton = floating;

    // Tab 0 (伙伴与外观) — Row 3 right: Launch at login + Accessibility permission
    NSButton *launchAtLogin = [NSButton checkboxWithTitle:@"登录时自动启动" target:self action:@selector(toggleLaunchAtLogin:)];
    launchAtLogin.frame = NSMakeRect(384,70,194,22);
    launchAtLogin.state = IsLaunchAtLoginEnabled() ? NSControlStateValueOn : NSControlStateValueOff;
    [root addSubview:launchAtLogin];
    [self.celebration registerTabView:launchAtLogin forTab:0];
    self.launchAtLoginButton = launchAtLogin;

    NSButton *antigravity = [NSButton buttonWithTitle:@"辅助功能授权" target:self action:@selector(requestAntigravityAccess:)];
    antigravity.toolTip = @"在系统设置中允许「工头喵」使用辅助功能（Antigravity 跳转与全局输入镜像）";
    antigravity.frame = NSMakeRect(592,67,144,28);
    [root addSubview:antigravity];
    [self.celebration registerTabView:antigravity forTab:0];
    self.accessibilityButton = antigravity;
    [self updateAccessibilityButtons];
}
- (void)toggleLaunchAtLogin:(NSButton *)sender {
    BOOL enable = sender.state == NSControlStateValueOn;
    NSError *error = nil;
    if (!SetLaunchAtLoginEnabled(enable, &error)) {
        sender.state = enable ? NSControlStateValueOff : NSControlStateValueOn;
        [self showToast:error.localizedDescription ?: @"更新登录自启动设置失败" isError:YES duration:3.0];
    }
}
- (void)showMainPanel:(id)sender {
    [self.celebration showSettings:sender];
    [self addMainPanelActions];
    [self updateFloatingVisibilityButton];
    [self updateAccessibilityButtons];
    [self applyInputMirrorSettingFromUser:NO];
}
- (void)quitApplication:(id)sender { [NSApp terminate:sender]; }
- (void)updateFloatingVisibilityButton {
    self.floatingVisibilityButton.title = self.panel.visible ? @"隐藏任务浮窗" : @"显示任务浮窗";
    self.floatingVisibilityButton.enabled = self.statusItem != nil || !self.panel.visible;
    self.floatingVisibilityButton.toolTip = self.floatingVisibilityButton.enabled ? nil : @"开启菜单栏入口后可隐藏浮窗";
}
- (void)toggleVisible:(id)sender {
    if (self.panel.visible && !self.statusItem) return;
    if (self.panel.visible) [self.panel orderOut:nil];
    else [self.panel orderFrontRegardless];
    [self updateFloatingVisibilityButton];
}
- (void)showHistory:(id)sender {
    [self showListWithHistory:YES];
    [self.panel orderFrontRegardless];
    [self updateFloatingVisibilityButton];
}
- (void)toggleCollapsed:(id)sender {
    self.collapsed = !self.collapsed;
    self.animateResize = YES;
    [self rebuild];
    self.animateResize = NO;
}
- (void)selectList:(NSButton *)sender {
    [self showListWithHistory:sender.tag == 1];
}
- (void)showListWithHistory:(BOOL)showHistory {
    self.showingHistory = showHistory;
    self.historyLimit = 10;
    if (!showHistory) {
        self.historyQuery = @"";
        self.historySearchField.stringValue = @"";
    }
    self.collapsed = NO;
    [self rebuild];
}
- (NSArray *)filteredHistory {
    NSString *q = [self.historyQuery stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].lowercaseString;
    if (!q.length) return self.history ?: @[];
    NSMutableArray *matches = [NSMutableArray array];
    for (NSDictionary *entry in self.history) {
        NSString *title = [entry[@"title"] isKindOfClass:NSString.class] ? [entry[@"title"] lowercaseString] : @"";
        NSString *project = [entry[@"project"] isKindOfClass:NSString.class] ? [entry[@"project"] lowercaseString] : @"";
        NSString *source = [entry[@"source"] isKindOfClass:NSString.class] ? [entry[@"source"] lowercaseString] : @"";
        NSString *provider = [entry[@"provider"] isKindOfClass:NSString.class] ? [entry[@"provider"] lowercaseString] : @"";
        BOOL matched = ([title containsString:q] || [project containsString:q] || [source containsString:q] || [provider containsString:q]);
        if (!matched && [entry[@"subtasks"] isKindOfClass:NSArray.class]) {
            for (NSDictionary *sub in entry[@"subtasks"]) {
                NSString *st = [sub[@"title"] isKindOfClass:NSString.class] ? [sub[@"title"] lowercaseString] : @"";
                NSString *sp = [sub[@"project"] isKindOfClass:NSString.class] ? [sub[@"project"] lowercaseString] : @"";
                NSString *ss = [sub[@"source"] isKindOfClass:NSString.class] ? [sub[@"source"] lowercaseString] : @"";
                NSString *sv = [sub[@"provider"] isKindOfClass:NSString.class] ? [sub[@"provider"] lowercaseString] : @"";
                if ([st containsString:q] || [sp containsString:q] || [ss containsString:q] || [sv containsString:q]) {
                    matched = YES;
                    break;
                }
            }
        }
        if (matched) [matches addObject:entry];
    }
    return matches;
}
- (NSDictionary *)findTaskByID:(NSString *)threadID inList:(NSArray *)list {
    if (!threadID.length) return nil;
    for (NSDictionary *entry in list) {
        if ([entry[@"id"] isEqual:threadID]) return entry;
        NSArray *subs = [entry[@"subtasks"] isKindOfClass:NSArray.class] ? entry[@"subtasks"] : nil;
        for (NSDictionary *sub in subs) {
            if ([sub[@"id"] isEqual:threadID]) return sub;
        }
    }
    return nil;
}
- (void)toggleSubtasks:(TaskButton *)sender {
    NSString *threadID = sender.threadID;
    if (!threadID.length) return;
    if ([self.expandedTasks containsObject:threadID]) [self.expandedTasks removeObject:threadID];
    else [self.expandedTasks addObject:threadID];
    self.animateResize = YES;
    [self rebuild];
    self.animateResize = NO;
}
- (void)controlTextDidChange:(NSNotification *)obj {
    if (obj.object == self.historySearchField) {
        self.historyQuery = self.historySearchField.stringValue ?: @"";
        self.historyLimit = 10;
        [self rebuild];
    }
}
- (void)loadMoreHistory:(id)sender {
    self.historyLimit += 10;
    [self rebuild];
}
- (void)showNavigationError:(NSString *)message {
    [self showToast:message isError:YES duration:3.0];
}

- (void)clearAntigravityNotice {
    [self.antigravityNoticeTimer invalidate];
    self.antigravityNoticeTimer = nil;
    self.antigravityNotice = nil;
    self.antigravityNeedsPermission = NO;
}

- (void)showAntigravityNotice:(NSString *)message permission:(BOOL)permission {
    [self clearAntigravityNotice];
    self.antigravityNotice = message;
    self.antigravityNeedsPermission = permission;
    __weak PanelController *weakSelf = self;
    self.antigravityNoticeTimer = [NSTimer scheduledTimerWithTimeInterval:permission ? 6 : 3 repeats:NO block:^(NSTimer *timer) {
        PanelController *owner = weakSelf;
        if (owner.antigravityNoticeTimer != timer) return;
        [owner clearAntigravityNotice];
        [owner rebuild];
    }];
    [self rebuild];
}

- (void)dismissAntigravityNotice:(id)sender {
    if (self.antigravityNeedsPermission) {
        self.settingsStore.mutableSettings[@"suppressAntigravityPermissionPrompt"] = @YES;
        [self.celebration saveChange:@"suppressAntigravityPermissionPrompt"];
    }
    [self clearAntigravityNotice];
    [self rebuild];
}

- (void)requestAntigravityAccess:(id)sender {
    if ([self.settingsStore.mutableSettings[@"suppressAntigravityPermissionPrompt"] boolValue]) {
        self.settingsStore.mutableSettings[@"suppressAntigravityPermissionPrompt"] = @NO;
        [self.celebration saveChange:@"suppressAntigravityPermissionPrompt"];
    }
    NSDictionary *options = @{(__bridge NSString *)kAXTrustedCheckOptionPrompt: @YES};
    BOOL trusted = AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)options);
    [self clearAntigravityNotice];
    self.didHintAntigravityPermission = NO;
    if (!trusted) [self showAntigravityNotice:@"请在系统设置中允许\n工头喵使用辅助功能" permission:YES];
    else [self rebuild];
    NSURL *accessibility = [NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"];
    [NSWorkspace.sharedWorkspace openURL:accessibility];
}

static NSString *AntigravityTargetID(NSDictionary *task) {
    if (![task[@"provider"] isEqual:@"antigravity"]) return nil;
    return AntigravityConversationID(task[@"navigation_id"]) ?: AntigravityConversationID(task[@"id"]);
}

- (BOOL)addAntigravityCopyItemToMenu:(NSMenu *)menu task:(NSDictionary *)task {
    NSString *conversationID = AntigravityTargetID(task);
    if (!conversationID) return NO;
    NSMenuItem *copy = [menu addItemWithTitle:@"复制会话 ID" action:@selector(copyAntigravitySearchID:) keyEquivalent:@""];
    copy.target = self;
    copy.representedObject = conversationID;
    return YES;
}

- (NSPasteboard *)conversationPasteboard { return NSPasteboard.generalPasteboard; }

- (void)copyAntigravitySearchID:(NSMenuItem *)sender {
    NSString *conversationID = sender.representedObject;
    if (![conversationID isKindOfClass:NSString.class] || ![[NSUUID alloc] initWithUUIDString:conversationID]) return;
    [self clearAntigravityNotice];
    NSPasteboard *clipboard = self.conversationPasteboard;
    [clipboard clearContents];
    BOOL copied = [clipboard setString:conversationID forType:NSPasteboardTypeString];
    [self showToast:copied ? @"已复制，按 ⌘K 粘贴搜索" : @"复制失败，请重试" isError:!copied duration:2];
}

- (void)handleAntigravityNavigationResult:(BOOL)opened task:(NSDictionary *)task row:(NSView *)row needsPermission:(BOOL)needsPermission {
    [self clearAntigravityNotice];
    if (opened) {
        [self finishOpeningTask:task row:row opened:YES];
        if (!self.removingTasks.count) [self rebuild];
        return;
    }
    // Opening the app alone never acknowledges a reminder or writes to the clipboard.
    if (needsPermission) {
        if (!self.didHintAntigravityPermission && ![self.settingsStore.mutableSettings[@"suppressAntigravityPermissionPrompt"] boolValue]) {
            self.didHintAntigravityPermission = YES;
            [self showAntigravityNotice:@"授权后可直达会话\n也可右键复制会话 ID" permission:YES];
            return;
        }
    } else if (!self.didHintAntigravitySearch) {
        self.didHintAntigravitySearch = YES;
        [self showAntigravityNotice:@"未定位到会话，可右键复制会话 ID" permission:NO];
        return;
    }
    [self rebuild];
}

- (void)openAntigravityTask:(NSDictionary *)task row:(NSView *)row {
    if (self.navigatingAntigravity) return;
    NSString *conversationID = AntigravityTargetID(task);
    if (!conversationID) {
        [self showAntigravityNotice:@"会话 ID 无效，无法定位" permission:NO];
        return;
    }
    NSURL *application = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:AntigravityBundleID];
    if (!application) {
        [self showAntigravityNotice:@"未找到 Antigravity 桌面应用" permission:NO];
        return;
    }
    [self clearAntigravityNotice];
    self.navigatingAntigravity = YES;
    [self.openingTasks addObject:task[@"id"]];
    void (^finish)(void) = ^{
        self.navigatingAntigravity = NO;
        [self.openingTasks removeObject:task[@"id"]];
    };
    [NSWorkspace.sharedWorkspace openApplicationAtURL:application configuration:NSWorkspaceOpenConfiguration.configuration
        completionHandler:^(NSRunningApplication *app, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!app || error) {
                    finish();
                    [self showAntigravityNotice:@"无法打开 Antigravity，请重试" permission:NO];
                    return;
                }
                if (!AXIsProcessTrusted()) {
                    finish();
                    [self handleAntigravityNavigationResult:NO task:task row:row needsPermission:YES];
                    return;
                }
                OpenAntigravityConversation(app,conversationID,^(BOOL opened) {
                    finish();
                    [self handleAntigravityNavigationResult:opened task:task row:row needsPermission:!AXIsProcessTrusted()];
                });
            });
        }];
}
- (void)openTask:(TaskButton *)sender {
    [self openTaskWithID:sender.threadID row:sender.superview];
}
- (void)openTaskWithID:(NSString *)threadID row:(NSView *)row {
    if ([self.removingTasks containsObject:threadID] || [self.openingTasks containsObject:threadID]) return;
    NSDictionary *task = [self findTaskByID:threadID inList:self.showingHistory ? self.history : self.tasks];
    if (!task) return;
    [self.inputMirror suppressAutoPopupUntilNextClick];
    if (!self.preview && [task[@"provider"] isEqual:@"antigravity"]) {
        [self openAntigravityTask:task row:row];
        return;
    }
    NSString *link = task[@"open_url"];
    if (!task[@"provider"]) link = [@"codex://threads/" stringByAppendingString:threadID];
    BOOL opened = self.preview;
    if (!self.preview && [task[@"provider"] isEqual:@"qianwen"] && [task[@"navigation"] isEqual:@"session"]) {
        NSURL *url = [NSURL URLWithString:link ?: @""];
        NSURL *application = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:@"com.alibaba.tongyi"];
        if (!application || ![url.scheme isEqual:@"https"] || ![url.host isEqual:@"www.qianwen.com"] ||
            ![url.path isEqual:@"/chat/workbench"]) {
            [self finishOpeningTask:task row:row opened:NO];
            return;
        }
        [self.openingTasks addObject:threadID];
        [NSWorkspace.sharedWorkspace openURLs:@[url] withApplicationAtURL:application
            configuration:NSWorkspaceOpenConfiguration.configuration completionHandler:^(NSRunningApplication *app, NSError *error) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [self finishOpeningTask:task row:row opened:app != nil && error == nil];
                });
            }];
        return;
    }
    if (!self.preview && link.length) {
        NSURL *url = [NSURL URLWithString:link];
        if (url) opened = [NSWorkspace.sharedWorkspace openURL:url];
    } else if (!self.preview) {
        NSURL *application = task[@"bundle_id"] ? [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:task[@"bundle_id"]] : nil;
        NSString *app = task[@"app"];
        if (!application && app.length) {
            for (NSString *root in @[@"/Applications",[NSHomeDirectory() stringByAppendingPathComponent:@"Applications"]]) {
                NSString *path = [root stringByAppendingPathComponent:[app stringByAppendingPathExtension:@"app"]];
                if ([NSFileManager.defaultManager fileExistsAtPath:path]) { application = [NSURL fileURLWithPath:path]; break; }
            }
        }
        if (application) {
            [self.openingTasks addObject:threadID];
            [NSWorkspace.sharedWorkspace openApplicationAtURL:application configuration:NSWorkspaceOpenConfiguration.configuration completionHandler:^(NSRunningApplication *app, NSError *error) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [self finishOpeningTask:task row:row opened:app != nil && error == nil];
                });
            }];
            return;
        } else if ([task[@"resume_command"] length]) {
            NSPasteboard *pasteboard = NSPasteboard.generalPasteboard;
            [pasteboard clearContents];
            [pasteboard setString:task[@"resume_command"] forType:NSPasteboardTypeString];
            [self showToast:@"已复制会话恢复命令，请粘贴到终端运行" isError:NO duration:2.8];
            [self finishOpeningTask:task row:row opened:YES];
            return;
        }
    }
    [self finishOpeningTask:task row:row opened:opened];
}
- (void)finishOpeningTask:(NSDictionary *)task row:(NSView *)row opened:(BOOL)opened {
    [self.openingTasks removeObject:task[@"id"]];
    if (!opened) {
        [self showNavigationError:@"打开聊天失败，请重试"];
        return;
    }
    if ([task[@"status"] isEqual:@"running"]) return;
    // A successful jump acknowledges this panel's reminder, including app-only
    // navigation. A later turn or status must survive a delayed launch callback.
    NSDictionary *current = [self findTaskByID:task[@"id"] inList:self.tasks];
    if (current && [current[@"turn"] isEqual:task[@"turn"]] && [current[@"status"] isEqual:task[@"status"]]) {
        [self dismissEntry:current row:row];
        return;
    }
}
- (void)markTaskRead:(NSMenuItem *)sender {
    NSDictionary *task = [self findTaskByID:sender.representedObject inList:self.tasks];
    if (task) [self dismissEntry:task row:nil allowRunning:YES];
}
- (void)copyResume:(NSMenuItem *)sender {
    [NSPasteboard.generalPasteboard clearContents];
    [NSPasteboard.generalPasteboard setString:sender.representedObject forType:NSPasteboardTypeString];
    [self showToast:@"已复制会话恢复命令" isError:NO duration:2.2];
}
- (void)showIntegrations:(id)sender {
    if (!self.integrationsWindow) {
        self.integrationsWindow = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,720,650)
            styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
        self.integrationsWindow.title = @"工头喵 · 兼容与接入";
        self.integrationsWindow.releasedWhenClosed = NO;
        [self.integrationsWindow center];
    }
    self.sourcesSignature = nil;
    [self updateIntegrations];
    [self.integrationsWindow makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
}
static NSInteger SourceSortRank(NSDictionary *source) {
    NSString *state = source[@"state"] ?: @"";
    if ([@[@"已连接", @"已收到任务"] containsObject:state]) return 0;
    if ([state hasPrefix:@"已配置"] || [source[@"error"] length] || [source[@"setup_error"] length]) return 1;
    if ([state hasPrefix:@"已安装"]) return 2;
    if ([state isEqual:@"已屏蔽"]) return 3;
    return 4;
}
- (void)toggleHideUninstalledSources:(NSButton *)sender {
    self.settingsStore.mutableSettings[@"hideUninstalledSources"] = @(sender.state == NSControlStateValueOn);
    [self.celebration saveChange:@"hideUninstalledSources"];
    self.sourcesSignature = nil;
    [self updateIntegrations];
}
- (void)toggleProviderEnabled:(NSButton *)sender {
    NSString *providerID = sender.identifier;
    if (!providerID.length) return;
    NSMutableArray *disabled = [NSMutableArray arrayWithArray:[self.settingsStore.mutableSettings[@"disabledProviders"] isKindOfClass:NSArray.class] ? self.settingsStore.mutableSettings[@"disabledProviders"] : @[]];
    BOOL enabled = sender.state == NSControlStateValueOn;
    if (enabled) [disabled removeObject:providerID];
    else if (![disabled containsObject:providerID]) [disabled addObject:providerID];
    self.settingsStore.mutableSettings[@"disabledProviders"] = disabled;
    [self.celebration saveChange:@"disabledProviders"];
    self.sourcesSignature = nil;
    [self updateIntegrations];
}
- (void)updateIntegrations {
    NSDictionary *snapshot = ReadJSON(@"snapshot.json");
    NSArray *rawSources = SnapshotSources(snapshot);
    BOOL hideUninstalled = [self.settingsStore.mutableSettings[@"hideUninstalledSources"] boolValue];
    NSArray *disabledList = [self.settingsStore.mutableSettings[@"disabledProviders"] isKindOfClass:NSArray.class] ? self.settingsStore.mutableSettings[@"disabledProviders"] : @[];
    NSString *signature = [NSString stringWithFormat:@"%@|%d|%@", [rawSources description], hideUninstalled, [disabledList description]];
    if ([signature isEqual:self.sourcesSignature]) return;
    self.sourcesSignature = signature;

    NSInteger activeCount = 0;
    for (NSDictionary *source in rawSources) {
        NSString *st = source[@"state"] ?: @"";
        if ([@[@"已连接", @"已收到任务"] containsObject:st] || [st hasPrefix:@"已配置"]) activeCount++;
    }
    NSArray *sortedSources = [rawSources sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        NSInteger ra = SourceSortRank(a), rb = SourceSortRank(b);
        if (ra != rb) return ra < rb ? NSOrderedAscending : NSOrderedDescending;
        return [(a[@"name"] ?: @"") compare:(b[@"name"] ?: @"")];
    }];
    NSMutableArray *sources = [NSMutableArray array];
    for (NSDictionary *source in sortedSources) {
        if (hideUninstalled && [source[@"state"] isEqual:@"未检测到客户端"]) continue;
        [sources addObject:source];
    }

    PanelSurface *root = [[PanelSurface alloc] initWithFrame:NSMakeRect(0,0,720,650)];
    root.fillColor = PanelColor(0xf7f8fb,0x171a1f,1);
    self.integrationsWindow.contentView = root;
    NSTextField *title = Label(@"让不同 AI 助手的任务汇集到同一个浮窗",18,NSColor.labelColor);
    title.font = [NSFont systemFontOfSize:18 weight:NSFontWeightSemibold];
    title.frame = NSMakeRect(22,602,520,28); [root addSubview:title];
    NSButton *hideToggle = [NSButton checkboxWithTitle:@"隐藏未安装客户端" target:self action:@selector(toggleHideUninstalledSources:)];
    hideToggle.frame = NSMakeRect(558,604,142,22);
    hideToggle.state = hideUninstalled ? NSControlStateValueOn : NSControlStateValueOff;
    [root addSubview:hideToggle];
    NSString *summary = [NSString stringWithFormat:@"已接入 %ld / %lu 款助手 · 配置事件接入后，请在对应客户端开启新会话（取消勾选可屏蔽该端任务）。", (long)activeCount, (unsigned long)rawSources.count];
    NSTextField *help = Label(summary,11,NSColor.secondaryLabelColor);
    help.frame = NSMakeRect(22,575,676,24); [root addSubview:help];
    NSScrollView *scroll = PanelScrollView(NSMakeRect(18,124,684,440), MAX(440,sources.count*38));
    NSView *document = scroll.documentView;
    [root addSubview:scroll];
    NSInteger index = 0;
    for (NSDictionary *source in sources) {
        CGFloat y = (index++) * 38;
        NSString *providerID = source[@"id"] ?: @"";
        BOOL isDisabled = [disabledList containsObject:providerID] || [source[@"disabled"] boolValue];
        NSButton *toggle = [NSButton checkboxWithTitle:@"" target:self action:@selector(toggleProviderEnabled:)];
        toggle.identifier = providerID;
        toggle.state = isDisabled ? NSControlStateValueOff : NSControlStateValueOn;
        toggle.toolTip = isDisabled ? @"已屏蔽该客户端的任务提醒，勾选以恢复" : @"取消勾选可单独屏蔽该客户端的任务提醒";
        toggle.frame = NSMakeRect(4,y+9,20,20);
        [document addSubview:toggle];
        BOOL connected = [@[@"已连接",@"已收到任务"] containsObject:source[@"state"]];
        NSColor *color = isDisabled ? NSColor.tertiaryLabelColor : ([source[@"error"] length] || [source[@"setup_error"] length] ? NSColor.systemOrangeColor : (connected ? NSColor.systemGreenColor : ([source[@"state"] hasPrefix:@"已配置"] ? NSColor.systemBlueColor : NSColor.secondaryLabelColor)));
        NSTextField *name = Label(source[@"name"],12,isDisabled ? NSColor.tertiaryLabelColor : NSColor.labelColor);
        name.frame = NSMakeRect(28,y,204,38); [document addSubview:name];
        NSString *displayState = isDisabled ? @"已屏蔽" : (source[@"state"] ?: @"");
        NSTextField *state = Label(displayState,11,color);
        state.frame = NSMakeRect(236,y,252,38);
        state.toolTip = [NSString stringWithFormat:@"%@\n%@\n%@",source[@"detail"] ?: @"",source[@"error"] ?: @"",source[@"setup_error"] ?: @""];
        [document addSubview:state];
        NSTextField *mode = Label(source[@"mode"],11,NSColor.tertiaryLabelColor);
        mode.frame = NSMakeRect(490,y,174,38); [document addSubview:mode];
    }
    NSTextField *note = Label(@"Antigravity 自动跳转与全局输入镜像需要在系统设置中允许「工头喵」使用辅助功能。临时签名版更新后可能需重新授权。",11,NSColor.secondaryLabelColor);
    note.frame = NSMakeRect(22,89,676,25); [root addSubview:note];
    NSButton *setup = [NSButton buttonWithTitle:self.integrationSetup.running ? @"正在接入…" : @"接入已安装客户端" target:self action:@selector(setupIntegrations:)];
    setup.frame = NSMakeRect(22,35,168,32); setup.enabled = !self.integrationSetup.running; [root addSubview:setup];
    NSButton *antigravity = [NSButton buttonWithTitle:@"辅助功能授权" target:self action:@selector(requestAntigravityAccess:)];
    antigravity.frame = NSMakeRect(198,35,170,32); [root addSubview:antigravity];
    self.integrationsAccessibilityButton = antigravity;
    [self updateAccessibilityButtons];
    NSButton *remove = [NSButton buttonWithTitle:@"移除接入配置" target:self action:@selector(removeIntegrations:)];
    remove.frame = NSMakeRect(376,35,130,32); remove.enabled = !self.integrationSetup.running;
    remove.toolTip = @"仅移除工头喵添加的观察事件，保留客户端原有配置";
    [root addSubview:remove];
    NSButton *refresh = [NSButton buttonWithTitle:@"刷新" target:self action:@selector(refreshIntegrations:)];
    refresh.frame = NSMakeRect(608,35,88,32); [root addSubview:refresh];
}
- (void)refreshIntegrations:(id)sender { self.sourcesSignature = nil; [self updateIntegrations]; }
- (void)runIntegrationScriptWithArgs:(NSArray<NSString *> *)extraArgs {
    if (self.integrationSetup.running) return;
    NSString *directory = PanelScriptsDirectory();
    NSMutableArray *arguments = [NSMutableArray arrayWithObjects:[directory stringByAppendingPathComponent:@"integrations.py"], @"--data-dir", DataDirectory(), nil];
    if (extraArgs.count) [arguments addObjectsFromArray:extraArgs];
    self.integrationSetup = [NSTask new];
    self.integrationSetup.executableURL = [NSURL fileURLWithPath:@"/usr/bin/python3"];
    self.integrationSetup.arguments = arguments;
    BoundedDiagnostics *diagnostics=BoundedDiagnostics.new;
    self.integrationDiagnostics=diagnostics; [diagnostics attachToTask:self.integrationSetup];
    __weak PanelController *weakSelf = self;
    self.integrationSetup.terminationHandler = ^(NSTask *task) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [diagnostics stop];
            NSString *line = [NSString stringWithFormat:@"integration_exit=%d %@\n",task.terminationStatus,diagnostics.summary];
            [line writeToFile:[DataDirectory() stringByAppendingPathComponent:@"integration-diagnostic.log"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
            if (task.terminationStatus != 0) [weakSelf showToast:@"接入程序失败，请查看兼容与接入中的来源错误" isError:YES duration:3];
            weakSelf.sourcesSignature = nil; [weakSelf updateIntegrations];
        });
    };
    NSError *error = nil;
    if (![self.integrationSetup launchAndReturnError:&error]) {
        [diagnostics stop];
        self.monitorError = @"接入程序启动失败，请检查 Python 3 是否已安装";
        [self rebuild];
    }
    self.sourcesSignature = nil; [self updateIntegrations];
}
- (void)setupIntegrations:(id)sender { [self runIntegrationScriptWithArgs:nil]; }
- (void)removeIntegrations:(id)sender { [self runIntegrationScriptWithArgs:@[@"--remove"]]; }
- (void)dismissEntry:(NSDictionary *)task row:(NSView *)row {
    [self dismissEntry:task row:row allowRunning:NO];
}
- (void)dismissEntry:(NSDictionary *)task row:(NSView *)row allowRunning:(BOOL)allowRunning {
    if ((!allowRunning && [task[@"status"] isEqual:@"running"]) || [self.removingTasks containsObject:task[@"id"]]) return;
    NSString *threadID = task[@"id"];
    NSMutableDictionary *dismissed = [ReadJSON(@"dismissed.json") mutableCopy] ?: [NSMutableDictionary dictionary];
    dismissed[threadID] = DismissalKey(task);
    NSArray *childTasks = [task[@"subtasks"] isKindOfClass:NSArray.class] ? task[@"subtasks"] : nil;
    for (NSDictionary *sub in childTasks) {
        if (allowRunning || ![sub[@"status"] isEqual:@"running"]) {
            dismissed[sub[@"id"]] = DismissalKey(sub);
        }
    }
    NSData *data = [NSJSONSerialization dataWithJSONObject:dismissed options:0 error:NULL];
    NSError *error;
    if (![data writeToFile:[DataDirectory() stringByAppendingPathComponent:@"dismissed.json"] options:NSDataWritingAtomic error:&error]) {
        [self showToast:@"保存跳转状态失败，请重试" isError:YES duration:3.0];
        return;
    }
    self.dismissed = dismissed;
    [self.removingTasks addObject:threadID];
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.duration = 0.2;
        context.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseIn];
        row.animator.alphaValue = 0;
        [row.animator setFrame:NSOffsetRect(row.frame, 18, 0)];
    } completionHandler:^{
        NSMutableArray *remaining = [NSMutableArray array];
        for (NSDictionary *entry in self.tasks) {
            if ([entry[@"id"] isEqual:threadID] && [DismissalKey(entry) isEqual:DismissalKey(task)]) {
                continue;
            }
            NSArray *subs = [entry[@"subtasks"] isKindOfClass:NSArray.class] ? entry[@"subtasks"] : nil;
            if (subs.count) {
                NSMutableArray *keptSubs = [NSMutableArray array];
                for (NSDictionary *sub in subs) {
                    if ([sub[@"id"] isEqual:threadID] && [DismissalKey(sub) isEqual:DismissalKey(task)]) continue;
                    [keptSubs addObject:sub];
                }
                if (keptSubs.count != subs.count) {
                    NSMutableDictionary *copy = [entry mutableCopy];
                    if (keptSubs.count) copy[@"subtasks"] = keptSubs;
                    else [copy removeObjectForKey:@"subtasks"];
                    [remaining addObject:copy];
                    continue;
                }
            }
            [remaining addObject:entry];
        }
        self.tasks = remaining;
        if (!remaining.count && !self.showingHistory) self.collapsed = YES;
        [self.removingTasks removeObject:threadID];
        self.animateResize = YES;
        [self rebuild];
        self.animateResize = NO;
    }];
}
- (void)syncForemanWindow {
    NSWindow *window = self.foremanWindow;
    if (!self.firstWaitingID || !self.panel.visible) {
        if (window.parentWindow) [window.parentWindow removeChildWindow:window];
        if (window.visible) [window orderOut:nil];
        [self.foremanStage syncPlayback:nil];
        return;
    }
    CGFloat roofHeight = ForemanStageHeightForWidth(self.foremanStage.mascotID,NSWidth(self.panel.frame));
    if (!window) {
        self.foremanWindow = [[FloatingPanel alloc] initWithContentRect:NSMakeRect(0,0,NSWidth(self.panel.frame),roofHeight)
            styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
        window = self.foremanWindow;
        window.backgroundColor = NSColor.clearColor;
        window.opaque = NO;
        window.hasShadow = NO;
        window.ignoresMouseEvents = YES;
        window.hidesOnDeactivate = NO;
        window.collectionBehavior = self.panel.collectionBehavior;
        window.level = self.panel.level;
        window.contentView = self.foremanStage;
    }
    window.appearance = self.panel.appearance;
    NSRect parent = self.panel.frame;
    NSRect roof = NSMakeRect(NSMinX(parent),NSMaxY(parent),NSWidth(parent),roofHeight);
    if (!NSEqualRects(window.frame,roof)) [window setFrame:roof display:YES];
    if (window.parentWindow != self.panel) [self.panel addChildWindow:window ordered:NSWindowAbove];
    if (!window.visible) [window orderWindow:NSWindowAbove relativeTo:self.panel.windowNumber];
    [self.foremanStage syncPlayback:nil];
}
- (void)windowDidMove:(NSNotification *)notification {
    if (self.rebuilding) return;
    if (self.firstWaitingID && self.panel.screen) {
        CGFloat ceiling = NSMaxY(self.panel.screen.visibleFrame)-ForemanStageHeightForWidth(self.foremanStage.mascotID,NSWidth(self.panel.frame))-2;
        if (NSMaxY(self.panel.frame) > ceiling) {
            self.rebuilding = YES;
            [self.panel setFrameTopLeftPoint:NSMakePoint(NSMinX(self.panel.frame),ceiling)];
            self.rebuilding = NO;
        }
    }
    if (!self.preview) [[NSUserDefaults standardUserDefaults] setObject:NSStringFromRect(self.panel.frame) forKey:@"TaskPanelFrame"];
}
- (void)openFirstWaitingTask:(id)sender {
    if (self.firstWaitingID) [self openTaskWithID:self.firstWaitingID row:nil];
}
- (void)screenChanged:(NSNotification *)notification { [self.celebration stop]; [self rebuild]; }
- (void)rebuild {
    self.tasks = [self.tasks filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *task, NSDictionary *bindings) {
        return [@[@"running", @"waiting", @"completed"] containsObject:task[@"status"]];
    }]];
    NSInteger waiting = 0, running = 0, finished = 0;
    NSString *firstWaitingID = nil;
    for (NSDictionary *task in self.tasks) {
        if ([task[@"status"] isEqual:@"waiting"]) {
            waiting++;
            if (!firstWaitingID) firstWaitingID = task[@"id"];
        } else if ([task[@"status"] isEqual:@"running"]) running++;
        else if ([task[@"status"] isEqual:@"completed"]) finished++;
        NSArray *subs = [task[@"subtasks"] isKindOfClass:NSArray.class] ? task[@"subtasks"] : nil;
        for (NSDictionary *sub in subs) {
            if ([sub[@"status"] isEqual:@"waiting"]) {
                waiting++;
                if (!firstWaitingID) firstWaitingID = sub[@"id"];
            } else if ([sub[@"status"] isEqual:@"running"]) running++;
            else if ([sub[@"status"] isEqual:@"completed"]) finished++;
        }
    }
    self.statusItem.button.image = MascotImage(self.settingsStore.mutableSettings[@"mascotID"],20);
    self.statusItem.button.imagePosition = NSImageLeft;
    BOOL dnd = [self isDoNotDisturbEnabled];
    self.statusItem.button.title = dnd
        ? [NSString stringWithFormat:@" 🌙 %lu", (unsigned long)self.tasks.count]
        : [NSString stringWithFormat:@" %lu", (unsigned long)self.tasks.count];
    NSString *roleName = MascotDefinition(self.settingsStore.mutableSettings[@"mascotID"])[@"name"];
    self.statusItem.button.toolTip = [NSString stringWithFormat:@"%@%@\n点击进入主面板，右键显示菜单",roleName, dnd ? @"（勿扰中）" : @""];
    NSScreen *screen = self.panel.screen ?: NSScreen.mainScreen;
    NSArray *historyPool = self.showingHistory ? [self filteredHistory] : @[];
    NSArray *displayed = self.showingHistory ? [historyPool subarrayWithRange:NSMakeRange(0,MIN(self.historyLimit,historyPool.count))] : self.tasks;
    BOOL hasMore = self.showingHistory && historyPool.count > displayed.count;
    BOOL showCounts = self.collapsed && self.tasks.count;
    CGFloat width = self.collapsed ? (showCounts ? 168 : 148) : TaskPanelWidth;
    CGFloat rowsHeight = 0;
    for (NSDictionary *task in displayed) {
        rowsHeight += TaskRowPitch;
        NSArray *subs = [task[@"subtasks"] isKindOfClass:NSArray.class] ? task[@"subtasks"] : nil;
        if (subs.count && [self.expandedTasks containsObject:task[@"id"]]) {
            rowsHeight += subs.count * SubtaskRowPitch + 2;
        }
    }
    if (hasMore) rowsHeight += TaskRowPitch;
    CGFloat searchHeight = (!self.collapsed && self.showingHistory) ? 28 : 0;
    CGFloat toastHeight = (!self.collapsed && self.toastMessage.length) ? 30 : 0;
    CGFloat noticeHeight = self.antigravityNotice.length ? (self.antigravityNeedsPermission ? 46 : 30) : 0;
    CGFloat bottomInset = toastHeight + noticeHeight;
    self.firstWaitingID = !self.collapsed && !self.showingHistory ? firstWaitingID : nil;
    CGFloat roofHeight = self.firstWaitingID ? ForemanStageHeightForWidth(self.settingsStore.mutableSettings[@"mascotID"],width) : 0;
    CGFloat listHeight = MIN(rowsHeight, MIN(8 * TaskRowPitch, MAX(0, screen.visibleFrame.size.height - 100 - bottomInset - searchHeight - roofHeight)));
    CGFloat listInset = 4;
    CGFloat height = self.collapsed ? 32 : TaskPanelHeader + listInset + searchHeight + bottomInset + (displayed.count ? listHeight : 26);
    self.panel.allowKeyWindow = (!self.collapsed && self.showingHistory);
    BOOL keepSearchFocus = (self.historySearchField && self.panel.firstResponder == self.historySearchField.currentEditor);
    NSRect old = self.panel.frame;
    NSRect frame = NSMakeRect(NSMaxX(old)-width, NSMaxY(old)-height, width, height);
    frame.origin.x = MIN(MAX(frame.origin.x, NSMinX(screen.visibleFrame)+8), NSMaxX(screen.visibleFrame)-width-8);
    frame.origin.y = MIN(MAX(frame.origin.y, NSMinY(screen.visibleFrame)+8), NSMaxY(screen.visibleFrame)-height-8-roofHeight);
    self.rebuilding = YES;
    [self.panel setFrame:frame display:YES animate:self.animateResize];
    self.rebuilding = NO;
    HoverPanelSurface *root = [[HoverPanelSurface alloc] initWithFrame:NSMakeRect(0,0,width,height)];
    __weak PanelController *weakHover = self;
    root.onMouseEntered = ^{ [weakHover panelPointerDidEnter]; };
    root.onMouseExited = ^{ [weakHover panelPointerDidExit]; };
    root.fillColor = PanelColor(0xf8faff,0x1a1c21,0.98);
    root.layer.cornerRadius = self.collapsed ? height / 2 : 13;
    root.layer.masksToBounds = YES;
    root.layer.borderWidth = 0.5;
    root.outlineColor = [NSColor.separatorColor colorWithAlphaComponent:0.5];
    CGFloat previousScroll = 0;
    for (NSView *view in self.panel.contentView.subviews) if ([view isKindOfClass:NSScrollView.class]) previousScroll = ((NSScrollView *)view).contentView.bounds.origin.y;
    NSMenu *panelMenu = [NSMenu new];
    [panelMenu addItemWithTitle:@"进入主面板" action:@selector(showMainPanel:) keyEquivalent:@""].target = self;
    NSMenuItem *themesItem = [panelMenu addItemWithTitle:@"界面主题" action:NULL keyEquivalent:@""];
    NSMenu *themes = [[NSMenu alloc] initWithTitle:themesItem.title];
    NSArray<NSString *> *themeTitles = PanelThemeTitles();
    for (NSInteger index = 0; index < (NSInteger)themeTitles.count; index++) {
        NSMenuItem *item = [themes addItemWithTitle:themeTitles[index] action:@selector(changeTheme:) keyEquivalent:@""];
        item.target = self.celebration;
        item.tag = index;
        item.state = index == [self.settingsStore.mutableSettings[@"theme"] integerValue] ? NSControlStateValueOn : NSControlStateValueOff;
    }
    themesItem.submenu = themes;
    [panelMenu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *collapseMenuItem = [panelMenu addItemWithTitle:@"单屏自动收起" action:@selector(toggleAutoCollapseFromMenu:) keyEquivalent:@""];
    collapseMenuItem.target = self;
    collapseMenuItem.state = [self isAutoCollapseEnabled] ? NSControlStateValueOn : NSControlStateValueOff;
    NSMenuItem *mirrorMenuItem = [panelMenu addItemWithTitle:@"全局输入镜像（⌥⌘M）" action:@selector(toggleInputMirrorFromMenu:) keyEquivalent:@""];
    mirrorMenuItem.target = self;
    mirrorMenuItem.state = [self.settingsStore.mutableSettings[@"inputMirrorEnabled"] boolValue] ? NSControlStateValueOn : NSControlStateValueOff;
    NSMenuItem *dndMenuItem = [panelMenu addItemWithTitle:@"勿扰模式" action:@selector(toggleDoNotDisturbFromMenu:) keyEquivalent:@""];
    dndMenuItem.target = self;
    dndMenuItem.state = dnd ? NSControlStateValueOn : NSControlStateValueOff;
    [panelMenu addItem:[NSMenuItem separatorItem]];
    if (self.statusItem) {
        [panelMenu addItemWithTitle:@"隐藏任务浮窗" action:@selector(toggleVisible:) keyEquivalent:@""].target = self;
    }
    [panelMenu addItemWithTitle:@"退出应用" action:@selector(quitApplication:) keyEquivalent:@""].target = self;
    root.menu = panelMenu;
    self.panel.contentView = root;
    NSString *summaryStatus = waiting ? @"waiting" : (running || !finished ? @"running" : @"completed");
    CGFloat headerY = height - TaskPanelHeader / 2;
    CGFloat tabsX = width - 112;
    NSString *heading = self.collapsed && dnd ? [roleName stringByAppendingString:@" · 勿扰"] : roleName;
    NSString *hint = self.monitorError.length ? [NSString stringWithFormat:@"%@\n%@",heading,self.monitorError] : heading;
    NSTextField *title = nil;
    if (showCounts) {
        NSArray *statuses = @[@"waiting",@"completed",@"running"];
        NSArray<NSNumber *> *counts = @[@(waiting),@(finished),@(running)];
        for (NSUInteger i = 0; i < statuses.count; i++) {
            NSString *status = statuses[i];
            NSInteger n = [counts[i] integerValue];
            NSString *full = [NSString stringWithFormat:@"%@ %ld",StatusTitle(status),(long)n];
            NSString *text = n > 99 ? @"99+" : counts[i].stringValue;
            NSImageView *icon = [[NSImageView alloc] initWithFrame:NSMakeRect(31 + 37*i,10,12,12)];
            icon.image = StatusIcon(status);
            icon.imageScaling = NSImageScaleProportionallyUpOrDown;
            icon.alphaValue = n ? 1 : 0.5;
            icon.toolTip = full;
            icon.accessibilityElement = NO;
            [root addSubview:icon];
            NSTextField *field = Label(text,10,n ? StatusInk(status) : NSColor.secondaryLabelColor);
            field.font = [NSFont monospacedDigitSystemFontOfSize:10 weight:NSFontWeightSemibold];
            field.frame = NSMakeRect(45 + 37*i,0,22,height);
            field.toolTip = [NSString stringWithFormat:@"%@\n%@（含协同子任务）",hint,full];
            field.accessibilityLabel = full;
            [root addSubview:field];
        }
    } else {
        CGFloat fontSize = self.collapsed ? 11 : 12;
        title = Label(heading,fontSize,self.monitorError.length ? NSColor.systemOrangeColor : NSColor.labelColor);
        title.font = [NSFont systemFontOfSize:fontSize weight:NSFontWeightSemibold];
        title.frame = self.collapsed ? NSMakeRect(36,0,width-66,height) : NSMakeRect(38,headerY-12,tabsX-42,24);
        title.toolTip = hint;
        [root addSubview:title];
    }
    MascotAvatarView *mascot = [[MascotAvatarView alloc] initWithFrame:self.collapsed ? NSMakeRect(6,5,22,22) : NSMakeRect(8,headerY-12,24,24)];
    mascot.mascotID = self.settingsStore.mutableSettings[@"mascotID"];
    mascot.state = summaryStatus;
    mascot.toolTip = hint;
    mascot.accessibilityElement = YES; mascot.accessibilityLabel = hint;
    [root addSubview:mascot];
    if (!self.panel.orderingChanged) self.panel.orderingChanged = ^{ [weakHover syncForemanWindow]; };
    if (self.firstWaitingID) {
        if (!self.foremanStage) self.foremanStage = [[WaitingForemanStage alloc] initWithFrame:NSMakeRect(0,0,width,roofHeight) mascotID:mascot.mascotID];
        self.foremanStage.mascotID = mascot.mascotID;
        NSString *total = waiting > 99 ? @"99+" : @(waiting).stringValue;
        TaskButton *count = [TaskButton buttonWithTitle:[total stringByAppendingString:@" ›"] target:self action:@selector(openFirstWaitingTask:)];
        count.taskStatus = @"waiting";
        count.bordered = NO;
        count.font = [NSFont systemFontOfSize:11 weight:NSFontWeightSemibold];
        count.contentTintColor = StatusInk(@"waiting");
        CGFloat badgeWidth = ceil([count.title sizeWithAttributes:@{NSFontAttributeName:count.font}].width)+24;
        count.frame = NSMakeRect(tabsX-5-badgeWidth,headerY-12,badgeWidth,24);
        title.frame = NSMakeRect(38,headerY-12,NSMinX(count.frame)-42,24);
        count.toolTip = [NSString stringWithFormat:@"待输入 %ld，打开第一项（含审批和协同子任务）",(long)waiting];
        count.accessibilityLabel = count.toolTip;
        [root addSubview:count];
        TaskButton *change = [TaskButton buttonWithTitle:@"" target:self.foremanStage action:@selector(nextPair:)];
        change.bordered = NO;
        change.frame = mascot.frame;
        change.toolTip = @"换个伙伴动作和提醒";
        change.accessibilityLabel = change.toolTip;
        [root addSubview:change];
    }
    [self syncForemanWindow];
    if (showCounts && dnd) {
        NSImageView *moon = [[NSImageView alloc] initWithFrame:NSMakeRect(19,3,11,11)];
        moon.image = [NSImage imageWithSystemSymbolName:@"moon.fill" accessibilityDescription:@"勿扰"];
        moon.contentTintColor = StatusInk(@"waiting");
        moon.toolTip = @"勿扰模式";
        [root addSubview:moon];
    }
    TaskButton *collapse = [TaskButton buttonWithTitle:self.collapsed ? @"展开" : @"收起" target:self action:@selector(toggleCollapsed:)];
    collapse.bordered = NO;
    collapse.frame = NSMakeRect(width-(self.collapsed ? 25 : 29),(self.collapsed ? height/2 : headerY)-12,24,24);
    collapse.toolTip = self.collapsed ? @"展开任务" : @"收起任务";
    collapse.accessibilityLabel = collapse.toolTip;
    [root addSubview:collapse];
    if (self.completionPulse && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        self.statusItem.button.wantsLayer = YES;
        CABasicAnimation *bounce = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
        bounce.fromValue = @1;
        bounce.toValue = @1.16;
        bounce.duration = 0.22;
        bounce.autoreverses = YES;
        bounce.repeatCount = 2;
        [self.statusItem.button.layer addAnimation:bounce forKey:@"taskCompleted"];
    }
    if (self.collapsed) return;
    if (noticeHeight) {
        NSTextField *notice = self.antigravityNeedsPermission ? [NSTextField wrappingLabelWithString:self.antigravityNotice] :
            Label(self.antigravityNotice,11,NSColor.secondaryLabelColor);
        notice.font = [NSFont systemFontOfSize:11];
        notice.textColor = NSColor.labelColor;
        notice.frame = NSMakeRect(12,5,width - (self.antigravityNeedsPermission ? 110 : 46),noticeHeight-12);
        [root addSubview:notice];
        if (self.antigravityNeedsPermission) {
            NSButton *authorize = [TaskButton buttonWithTitle:@"去授权" target:self action:@selector(requestAntigravityAccess:)];
            authorize.frame = NSMakeRect(width-96,12,62,26);
            [root addSubview:authorize];
        }
        TaskButton *dismiss = [TaskButton buttonWithTitle:@"×" target:self action:@selector(dismissAntigravityNotice:)];
        dismiss.bordered = NO;
        dismiss.font = [NSFont systemFontOfSize:14 weight:NSFontWeightMedium];
        dismiss.contentTintColor = NSColor.secondaryLabelColor;
        dismiss.accessibilityLabel = @"关闭提示";
        dismiss.toolTip = self.antigravityNeedsPermission ? @"关闭并不再提示授权" : @"关闭提示";
        dismiss.frame = NSMakeRect(width-30,noticeHeight/2-12,22,24);
        [root addSubview:dismiss];
    }
    if (toastHeight) {
        PanelSurface *toastBar = [[PanelSurface alloc] initWithFrame:NSMakeRect(7, 6 + noticeHeight, width - 14, 24)];
        NSColor *accent = self.toastIsError ? NSColor.systemOrangeColor : NSColor.systemBlueColor;
        toastBar.fillColor = [accent colorWithAlphaComponent:0.16];
        toastBar.outlineColor = [accent colorWithAlphaComponent:0.42];
        toastBar.layer.borderWidth = 0.75;
        toastBar.layer.cornerRadius = 7;
        NSTextField *toastLabel = Label(self.toastMessage, 11, self.toastIsError ? StatusInk(@"waiting") : NSColor.labelColor);
        toastLabel.frame = NSMakeRect(8, 0, width - 30, 24);
        toastLabel.toolTip = self.toastMessage;
        [toastBar addSubview:toastLabel];
        [root addSubview:toastBar];
    }
    if (searchHeight) {
        if (!self.historySearchField) {
            self.historySearchField = [[NSSearchField alloc] initWithFrame:NSZeroRect];
            self.historySearchField.controlSize = NSControlSizeSmall;
            self.historySearchField.font = [NSFont systemFontOfSize:11];
            self.historySearchField.placeholderString = @"搜索历史（标题 / 项目 / 应用）";
            self.historySearchField.sendsWholeSearchString = NO;
            self.historySearchField.sendsSearchStringImmediately = YES;
            self.historySearchField.delegate = self;
        }
        self.historySearchField.frame = NSMakeRect(8,height-TaskPanelHeader-22,width-16,22);
        [root addSubview:self.historySearchField];
        if (keepSearchFocus) {
            [self.panel makeFirstResponder:self.historySearchField];
            NSText *editor = self.historySearchField.currentEditor;
            if (editor) editor.selectedRange = NSMakeRange(self.historySearchField.stringValue.length, 0);
        }
    }
    for (NSInteger tab = 0; tab < 2; tab++) {
        TaskButton *button = [TaskButton buttonWithTitle:tab ? @"历史" : @"当前" target:self action:@selector(selectList:)];
        button.tag = tab;
        button.bordered = self.showingHistory == (tab == 1);
        button.font = [NSFont systemFontOfSize:11 weight:NSFontWeightMedium];
        button.contentTintColor = button.bordered ? NSColor.labelColor : NSColor.secondaryLabelColor;
        button.frame = NSMakeRect(tabsX + tab * 40,headerY-12,38,24);
        [root addSubview:button];
    }
    if (!displayed.count) {
        NSString *emptyText = self.showingHistory
            ? (self.historyQuery.length ? @"没有匹配的历史对话" : @"暂无历史对话")
            : @"当前没有任务";
        NSTextField *empty = Label(emptyText,11,NSColor.secondaryLabelColor);
        empty.frame = NSMakeRect(12,9+bottomInset,width-24,20);
        [root addSubview:empty];
        return;
    }
    NSScrollView *scroll = PanelScrollView(NSMakeRect(6,listInset+bottomInset,width-12,listHeight),rowsHeight);
    NSView *document = scroll.documentView;
    // Reserve the hit area even when macOS overlays the scroller on the document.
    CGFloat scrollerGutter = scroll.hasVerticalScroller ? MAX(
        [PanelScroller scrollerWidthForControlSize:NSControlSizeSmall scrollerStyle:NSScrollerStyleOverlay],
        [PanelScroller scrollerWidthForControlSize:NSControlSizeSmall scrollerStyle:NSScrollerStyleLegacy]) : 0;
    CGFloat rowWidth = NSWidth(scroll.frame) - scrollerGutter;
    [scroll.contentView scrollToPoint:NSMakePoint(0,MIN(previousScroll,MAX(0,rowsHeight-listHeight)))];
    [scroll reflectScrolledClipView:scroll.contentView];
    [root addSubview:scroll];
    CGFloat y = 0;
    for (NSDictionary *task in displayed) {
        BOOL needsInput = [task[@"status"] isEqual:@"waiting"];
        BOOL completed = [task[@"status"] isEqual:@"completed"];
        NSArray *subtasks = [task[@"subtasks"] isKindOfClass:NSArray.class] ? task[@"subtasks"] : nil;
        BOOL hasSubtasks = subtasks.count > 0;
        BOOL isExpanded = hasSubtasks && [self.expandedTasks containsObject:task[@"id"]];
        NSColor *color = self.showingHistory ? NSColor.secondaryLabelColor : StatusColor(task[@"status"]);
        CGFloat rowHeight = TaskRowPitch - 3;
        PanelSurface *row = [[PanelSurface alloc] initWithFrame:NSMakeRect(0,y,rowWidth,rowHeight)];
        row.fillColor = [color colorWithAlphaComponent:0.055];
        row.layer.cornerRadius = 7;
        NSMenu *rowMenu = [NSMenu new];
        if (!self.showingHistory) {
            NSString *title = [@"running" isEqual:task[@"status"]] ? @"移出列表" : @"标为已读";
            NSMenuItem *read = [rowMenu addItemWithTitle:title action:@selector(markTaskRead:) keyEquivalent:@""];
            read.target = self; read.representedObject = task[@"id"];
        }
        if ([task[@"resume_command"] length]) {
            NSMenuItem *resume = [rowMenu addItemWithTitle:@"复制会话恢复命令" action:@selector(copyResume:) keyEquivalent:@""];
            resume.target = self; resume.representedObject = task[@"resume_command"];
        }
        BOOL canCopyID = [self addAntigravityCopyItemToMenu:rowMenu task:task];
        row.menu = rowMenu;
        [document addSubview:row];
        if (!self.showingHistory && needsInput) {
            ApplyWaitingRowAnimation(row, self.panel.effectiveAppearance);
        }
        TaskButton *open = [TaskButton buttonWithTitle:task[@"title"] ?: @"Codex 任务" target:self action:@selector(openTask:)];
        open.threadID = task[@"id"];
        open.bordered = NO;
        open.alignment = NSTextAlignmentLeft;
        open.font = [NSFont systemFontOfSize:11 weight:NSFontWeightMedium];
        open.taskStatus = self.showingHistory ? nil : task[@"status"];
        BOOL hasSource = [task[@"source"] length] > 0;
        CGFloat titleEnd = rowWidth - (hasSource ? 26 : 5);
        open.toolTip = [NSString stringWithFormat:@"%@%@%@",task[@"source"] ?: @"Codex",@" · ",task[@"title"] ?: @""];
        if ([task[@"navigation"] isEqual:@"application"]) open.toolTip = [open.toolTip stringByAppendingString:[task[@"status"] isEqual:@"running"] ? @"\n点击返回应用；运行中任务继续保留" : @"\n点击返回应用并标为已读"];
        if (self.showingHistory) {
            NSDate *date = [NSDate dateWithTimeIntervalSince1970:[task[@"updated"] doubleValue]];
            NSString *updated = [task[@"updated"] doubleValue] > 0 ? [NSDateFormatter localizedStringFromDate:date dateStyle:NSDateFormatterShortStyle timeStyle:NSDateFormatterShortStyle] : @"";
            open.toolTip = [NSString stringWithFormat:@"%@ · %@\n%@",task[@"source"] ?: @"Codex",task[@"title"] ?: @"",updated];
        }
        if (canCopyID) {
            open.toolTip = [NSString stringWithFormat:@"%@ · %@\n点击打开对应对话，右键可复制会话 ID",task[@"source"] ?: @"Antigravity",task[@"title"] ?: @""];
        }
        if (open.taskStatus) open.toolTip = [NSString stringWithFormat:@"%@ · %@",StatusTitle(open.taskStatus),open.toolTip];
        open.menu = rowMenu;
        open.accessibilityLabel = [NSString stringWithFormat:@"%@，打开聊天 %@", self.showingHistory ? @"历史对话" : StatusTitle(open.taskStatus), open.title];
        if (hasSubtasks) {
            NSInteger subWaiting = 0;
            NSInteger subRunning = 0;
            for (NSDictionary *sub in subtasks) {
                if ([sub[@"status"] isEqual:@"waiting"]) subWaiting++;
                else if ([sub[@"status"] isEqual:@"running"]) subRunning++;
            }
            BOOL showWaiting = !self.showingHistory && !isExpanded && subWaiting;
            NSString *pillTitle = [NSString stringWithFormat:@"%@ %@",isExpanded ? @"▾" : @"▸",
                                   subtasks.count > 99 ? @"99+" : @(subtasks.count).stringValue];
            NSFont *pillFont = [NSFont monospacedDigitSystemFontOfSize:10 weight:NSFontWeightMedium];
            CGFloat pillWidth = MAX(32,ceil([pillTitle sizeWithAttributes:@{NSFontAttributeName:pillFont}].width)+12) + (showWaiting ? 14 : 0);
            PanelSurface *pill = [[PanelSurface alloc] initWithFrame:NSMakeRect(titleEnd-pillWidth,(rowHeight-21)/2,pillWidth,21)];
            titleEnd = NSMinX(pill.frame) - 2;
            NSColor *pillTint = (!self.showingHistory && subWaiting) ? NSColor.systemOrangeColor : NSColor.secondaryLabelColor;
            pill.fillColor = [pillTint colorWithAlphaComponent:(!self.showingHistory && subWaiting) ? 0.18 : 0.10];
            pill.layer.cornerRadius = 10;
            [row addSubview:pill];
            TaskButton *toggle = [TaskButton buttonWithTitle:pillTitle target:self action:@selector(toggleSubtasks:)];
            toggle.threadID = task[@"id"];
            toggle.taskStatus = showWaiting ? @"waiting" : nil;
            toggle.bordered = NO;
            toggle.alignment = NSTextAlignmentCenter;
            toggle.font = pillFont;
            toggle.contentTintColor = (!self.showingHistory && subWaiting) ? StatusInk(@"waiting") : NSColor.secondaryLabelColor;
            toggle.frame = pill.bounds;
            NSString *subDetail = self.showingHistory ? @"" :
                [NSString stringWithFormat:@"（待输入 %ld，已完成 %ld，进行中 %ld）",(long)subWaiting,(long)subtasks.count-subWaiting-subRunning,(long)subRunning];
            toggle.toolTip = [NSString stringWithFormat:@"%lu 个协同子任务%@，点击%@", (unsigned long)subtasks.count, subDetail, isExpanded ? @"收起" : @"展开"];
            toggle.accessibilityLabel = toggle.toolTip;
            [pill addSubview:toggle];
        }
        open.frame = NSMakeRect(0,0,titleEnd,rowHeight);
        [row addSubview:open];
        if (hasSource) {
            NSImageView *source = [[NSImageView alloc] initWithFrame:NSMakeRect(rowWidth-22,(rowHeight-16)/2,16,16)];
            source.image = SourceIcon(task);
            source.imageScaling = NSImageScaleProportionallyUpOrDown;
            source.contentTintColor = NSColor.secondaryLabelColor;
            source.toolTip = task[@"source"];
            source.accessibilityElement = YES;
            source.accessibilityLabel = [NSString stringWithFormat:@"应用：%@",task[@"source"]];
            [row addSubview:source];
        }
        if (!self.showingHistory && completed && self.completionPulse && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
            CABasicAnimation *flash = [CABasicAnimation animationWithKeyPath:@"backgroundColor"];
            [row.effectiveAppearance performAsCurrentDrawingAppearance:^{
                flash.fromValue = (id)[color colorWithAlphaComponent:0.28].CGColor;
            }];
            flash.toValue = (id)row.layer.backgroundColor;
            flash.duration = 0.8;
            [row.layer addAnimation:flash forKey:@"completionHighlight"];
        }
        y += TaskRowPitch;
        if (isExpanded) {
            CGFloat childX = 16;
            CGFloat childWidth = rowWidth - childX;
            CGFloat childHeight = SubtaskRowPitch - 2;
            PanelSurface *connector = [[PanelSurface alloc] initWithFrame:NSMakeRect(9,y-3,1.5,subtasks.count * SubtaskRowPitch - 11)];
            connector.fillColor = [NSColor.separatorColor colorWithAlphaComponent:0.45];
            connector.layer.cornerRadius = 0.75;
            [document addSubview:connector];
            for (NSDictionary *sub in subtasks) {
                BOOL subNeedsInput = [sub[@"status"] isEqual:@"waiting"];
                NSColor *subColor = self.showingHistory ? NSColor.secondaryLabelColor : StatusColor(sub[@"status"]);
                PanelSurface *subRow = [[PanelSurface alloc] initWithFrame:NSMakeRect(childX,y,childWidth,childHeight)];
                subRow.fillColor = [subColor colorWithAlphaComponent:0.045];
                subRow.layer.cornerRadius = 6;
                NSMenu *subMenu = [NSMenu new];
                if (!self.showingHistory) {
                    NSString *subMenuTitle = [@"running" isEqual:sub[@"status"]] ? @"移出列表" : @"标为已读";
                    NSMenuItem *subRead = [subMenu addItemWithTitle:subMenuTitle action:@selector(markTaskRead:) keyEquivalent:@""];
                    subRead.target = self; subRead.representedObject = sub[@"id"];
                }
                if ([sub[@"resume_command"] length]) {
                    NSMenuItem *subResume = [subMenu addItemWithTitle:@"复制会话恢复命令" action:@selector(copyResume:) keyEquivalent:@""];
                    subResume.target = self; subResume.representedObject = sub[@"resume_command"];
                }
                BOOL canCopyChildID = [self addAntigravityCopyItemToMenu:subMenu task:sub];
                subRow.menu = subMenu;
                [document addSubview:subRow];
                if (!self.showingHistory && subNeedsInput) {
                    ApplyWaitingRowAnimation(subRow, self.panel.effectiveAppearance);
                }
                TaskButton *subOpen = [TaskButton buttonWithTitle:sub[@"title"] ?: @"协同子任务" target:self action:@selector(openTask:)];
                subOpen.threadID = sub[@"id"];
                subOpen.bordered = NO;
                subOpen.alignment = NSTextAlignmentLeft;
                subOpen.font = [NSFont systemFontOfSize:10.5 weight:NSFontWeightRegular];
                subOpen.taskStatus = self.showingHistory ? nil : sub[@"status"];
                BOOL subHasSource = [sub[@"source"] length] > 0;
                subOpen.frame = NSMakeRect(0,0,childWidth-(subHasSource ? 24 : 5),childHeight);
                subOpen.toolTip = [NSString stringWithFormat:@"协同子任务 · %@ · %@", sub[@"source"] ?: @"", sub[@"title"] ?: @""];
                if (canCopyChildID) {
                    subOpen.toolTip = [subOpen.toolTip stringByAppendingString:@"\n点击打开对应对话，右键可复制会话 ID"];
                }
                if (subOpen.taskStatus) subOpen.toolTip = [NSString stringWithFormat:@"%@ · %@",StatusTitle(subOpen.taskStatus),subOpen.toolTip];
                subOpen.menu = subMenu;
                subOpen.accessibilityLabel = [NSString stringWithFormat:@"协同子任务，%@，%@", self.showingHistory ? @"历史" : StatusTitle(subOpen.taskStatus), subOpen.title];
                [subRow addSubview:subOpen];
                if (subHasSource) {
                    NSImageView *subSource = [[NSImageView alloc] initWithFrame:NSMakeRect(childWidth-20,(childHeight-14)/2,14,14)];
                    subSource.image = SourceIcon(sub);
                    subSource.imageScaling = NSImageScaleProportionallyUpOrDown;
                    subSource.contentTintColor = NSColor.secondaryLabelColor;
                    subSource.toolTip = sub[@"source"];
                    subSource.accessibilityElement = YES;
                    subSource.accessibilityLabel = [NSString stringWithFormat:@"应用：%@", sub[@"source"]];
                    [subRow addSubview:subSource];
                }
                y += SubtaskRowPitch;
            }
            y += 2;
        }
    }
    if (hasMore) {
        TaskButton *more = [TaskButton buttonWithTitle:@"再显示 10 条" target:self action:@selector(loadMoreHistory:)];
        more.bordered = NO;
        more.font = [NSFont systemFontOfSize:11];
        more.frame = NSMakeRect(0,y,rowWidth,TaskRowPitch-3);
        [document addSubview:more];
    }
}
- (void)applicationWillTerminate:(NSNotification *)notification {
    [self unregisterMirrorHotKey];
    [self.celebration stop];
    [self.monitorSupervisor stop];
}
@end
#ifndef BUDDY_NATIVE_TESTS
int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSArray *args=NSProcessInfo.processInfo.arguments;
        BOOL preview=[args containsObject:@"--preview"];
        if (args.count>1 && !preview && ![args[1] isEqual:@"--watch"] && ![args[1] hasPrefix:@"-psn_"]) return 0;
        if (!preview) {
            NSString *directory=[NSHomeDirectory() stringByAppendingPathComponent:@".codex"];
            [NSFileManager.defaultManager createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:NULL];
            int lock=open([[directory stringByAppendingPathComponent:@"task-complete-popup-watch.lock"] fileSystemRepresentation],O_CREAT|O_RDWR,0600);
            if (lock<0 || flock(lock,LOCK_EX|LOCK_NB)!=0) return 0;
        }
        [NSApplication sharedApplication];
        PanelController *controller=PanelController.new; controller.preview=preview;
        controller.launchedInteractively=!preview && ![args containsObject:@"--watch"]; NSApp.delegate=controller;
        if (preview) {
            [controller applicationDidFinishLaunching:[NSNotification notificationWithName:NSApplicationDidFinishLaunchingNotification object:NSApp]];
            controller.tasks=@[@{@"id":@"demo",@"turn":@"one",@"title":@"工头喵预览",@"status":@"running"}];
            controller.collapsed=[args containsObject:@"--collapsed"]; [controller rebuild]; [controller.panel orderFrontRegardless];
        }
        [NSApp run]; return 0;
    }
}
#endif
