#import <objc/runtime.h>
#define BUDDY_NATIVE_TESTS 1
#import "../Sources/TaskPanel.m"
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wnullability-completeness"
#import "../Sources/InputMirror.m"
#pragma clang diagnostic pop
#import "MirrorDomainTests.m"
#import "MirrorPickerIntentTests.m"
#import "WaitingForemanTests.m"
#import "CompactPanelTests.m"
int RunNativeCoreTests(int argc,const char **argv);
int RunMirrorDomainTests(BOOL bench);
@interface CelebrationTestView : CelebrationView
@property(strong) NSValue *testPointer;
@end
@implementation CelebrationTestView
- (NSValue *)pointerInEffect { return self.testPointer; }
@end

static NSBitmapImageRep *RenderCelebration(CelebrationView *scene) {
    NSBitmapImageRep *card = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
        pixelsWide:NSWidth(scene.bounds) pixelsHigh:NSHeight(scene.bounds)
        bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
        colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:card];
    [scene drawRect:scene.bounds];
    [NSGraphicsContext restoreGraphicsState];
    return card;
}

#import "CelebrationArtworkTests.m"

@interface SnapshotReadPanel : PanelController
@end
@implementation SnapshotReadPanel
- (void)startMonitor {}
- (void)rebuild {}
- (BOOL)isDoNotDisturbEnabled { return YES; }
@end

static void CheckSnapshotRecovery(void) {
    NSCAssert(NSProcessInfo.processInfo.environment[@"TASK_PANEL_DATA_DIR"], @"isolated test directory required");
    [NSFileManager.defaultManager createDirectoryAtPath:DataDirectory() withIntermediateDirectories:YES attributes:nil error:NULL];
    NSString *path = [DataDirectory() stringByAppendingPathComponent:@"snapshot.json"];
    SnapshotReadPanel *panel = SnapshotReadPanel.new;
    panel.pythonAvailable = YES;
    for (NSString *bad in @[@"[]", @"{"]) {
        [bad writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        [panel refresh];
        NSCAssert(!panel.lastSnapshotInode && !panel.lastSnapshotSize, @"invalid snapshots must be retried");
    }
    NSDictionary *snapshot = @{@"tasks": @[@{@"id":@"sample", @"status":@"running", @"turn":@"t"}]};
    [[NSJSONSerialization dataWithJSONObject:snapshot options:0 error:NULL] writeToFile:path atomically:YES];
    [panel refresh];
    NSCAssert([panel.tasks.firstObject[@"id"] isEqual:@"sample"], @"the next valid snapshot restores the task");
    NSDictionary *child = @{@"id":@"child", @"title":@"needle"};
    NSDictionary *parent = @{@"id":@"parent", @"subtasks":@[@1, child, @{@"id":@"malformed", @"title":@[]} ]};
    NSDictionary *source = @{@"id":@"cursor", @"apps":@[@42, @"/synthetic.app"]};
    NSDictionary *mixed = @{@"tasks":@[@1, snapshot[@"tasks"][0]], @"history":@[@1, parent],
                            @"sources":@[@1, source, @{@"id":@"bad", @"state":@42}]};
    [[NSJSONSerialization dataWithJSONObject:mixed options:0 error:NULL] writeToFile:path atomically:YES];
    [panel refresh];
    panel.historyQuery = @"needle";
    NSCAssert(panel.tasks.count == 1 && panel.history.count == 1, @"mixed lists retain healthy tasks");
    NSArray *matches = [panel filteredHistory];
    NSCAssert(matches.count == 1 && [matches[0][@"subtasks"] isEqual:@[child]], @"history search skips bad nested records");
    NSArray *sources = SnapshotSources(ReadJSON(@"snapshot.json"));
    NSCAssert(sources.count == 1 && [sources[0][@"apps"] isEqual:@[@"/synthetic.app"]], @"integration and diagnostics source input");
    for (id invalid in @[@1, @"bad", @{}, NSNull.null]) {
        NSCAssert(SnapshotSources(@{@"sources":invalid}).count == 0, @"invalid source list");
        NSCAssert(SnapshotTasks(invalid).count == 0, @"invalid task list");
    }
    [NSFileManager.defaultManager removeItemAtPath:path error:NULL];
}

static void WriteMirrorPanelImage(NSWindow *window, NSString *directory, NSString *name) {
    NSView *view = window.contentView;
    [window displayIfNeeded];
    [view layoutSubtreeIfNeeded];
    [window.effectiveAppearance performAsCurrentDrawingAppearance:^{
        NSBitmapImageRep *rep = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
        [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
        NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        NSCAssert([png writeToFile:[directory stringByAppendingPathComponent:name] atomically:YES], @"Could not save %@", name);
    }];
}

static void CheckMirrorTypingMotion(NSString *directory) {
    NSString *data = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    InputMirrorController *mirror = [[InputMirrorController alloc] initWithDataDirectory:data];
    // Exercise the real editor without putting a key window in front of the user.
    mirror.previewMode = YES;
    mirror.panel.alphaValue = 0;
    [mirror.panel orderBack:nil];
    InputMirrorTextView *editor = mirror.textView;
    BOOL reduced = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    NSArray *names = @[@"glass", @"printer", @"kraft", @"blueprint", @"vinyl"];
    for (NSUInteger i = 0; i < names.count; i++) {
        InputMirrorStyle style = InputMirrorStyleIDs()[i].integerValue;
        mirror.style = style;
        NSString *seed = @"今天的记录";
        [mirror updateMirroredText:seed selection:NSMakeRange(seed.length, 0) appName:@"动效预览" appIcon:nil];
        [editor setMarkedText:@"gao" selectedRange:NSMakeRange(3, 0) replacementRange:NSMakeRange(NSNotFound, 0)];
        NSCAssert(!editor.typingOverlay.frameTimer, @"Composition is silent");
        [editor insertText:@"稿" replacementRange:NSMakeRange(NSNotFound, 0)];
        NSCAssert([editor.string isEqual:@"今天的记录稿"] && [mirror.mirroredText isEqual:editor.string], @"Commit must be immediate");
        BOOL animated = !reduced && (style == InputMirrorStylePrinter || style == InputMirrorStyleKraft);
        NSCAssert((editor.typingOverlay.frameTimer != nil) == animated, @"Only the two paper themes animate on commit");
        if (animated) {
            IMTypingOverlay *overlay = editor.typingOverlay;
            NSCAssert(overlay.isFlipped && [overlay hitTest:NSZeroPoint] == nil, @"Overlay must pass through events");
            for (NSNumber *fraction in @[@0.08, @0.35, @0.64, @0.9]) {
                overlay.started = CACurrentMediaTime() - overlay.duration * fraction.doubleValue;
                overlay.needsDisplay = YES;
                WriteMirrorPanelImage(mirror.panel, directory, [NSString stringWithFormat:@"typing-%@-%02d.png", names[i], (int)(100*fraction.doubleValue)]);
            }
            [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.36]];
            NSCAssert(!overlay.frameTimer && !overlay.superview, @"Idle motion stops and detaches");
        } else WriteMirrorPanelImage(mirror.panel, directory, [@"typing-" stringByAppendingFormat:@"%@-still.png",names[i]]);

        [mirror updateExternalText:@"今天的记录新稿" selection:NSMakeRange(6, 0) appName:@"动效预览" appIcon:nil continuing:YES];
        NSCAssert((editor.typingOverlay.frameTimer != nil) == animated, @"Same-target insertion animates");
        [mirror updateExternalText:@"今天的记录稿" selection:NSMakeRange(5, 0) appName:@"动效预览" appIcon:nil continuing:YES];
        NSCAssert(!editor.typingOverlay.frameTimer, @"Deletion stops the motion");
        [mirror updateExternalText:@"其他输入框" selection:NSMakeRange(5, 0) appName:@"动效预览" appIcon:nil continuing:NO];
        NSCAssert(!editor.typingOverlay.frameTimer, @"New targets stay quiet");
    }
    mirror.style = InputMirrorStylePrinter;
    [mirror updateMirroredText:@"" selection:NSMakeRange(0,0) appName:@"动效预览" appIcon:nil];
    [editor.undoManager removeAllActions];
    NSString *batch = @"012345678901234567890123456789👨‍👩‍👦";
    [editor insertText:batch replacementRange:NSMakeRange(NSNotFound,0)];
    NSCAssert([editor.string isEqual:batch] && (editor.typingOverlay.frameTimer != nil) == !reduced, @"Large insertion commits immediately");
    [editor breakUndoCoalescing];
    [editor.undoManager undo];
    NSCAssert(!editor.string.length && !editor.typingOverlay.frameTimer, @"One undo restores the buffer and dismisses motion");
    // Override only the accessibility getter in this isolated test process.
    Method preference = class_getInstanceMethod(NSWorkspace.class, @selector(accessibilityDisplayShouldReduceMotion));
    IMP forceReduced = imp_implementationWithBlock(^BOOL(id receiver) { return YES; });
    IMP original = method_setImplementation(preference, forceReduced);
    @try {
        [editor insertText:@"静" replacementRange:NSMakeRange(NSNotFound,0)];
        NSCAssert([editor.string isEqual:@"静"] && !editor.typingOverlay.frameTimer, @"Reduce Motion keeps the real edit silent");
    } @finally {
        method_setImplementation(preference, original);
        imp_removeBlock(forceReduced);
    }
    NSCAssert(IMInsertionEnd(@"aa", @"aaa", NSMakeRange(1,0)) == 1, @"Reported caret disambiguates repeated text");
    NSCAssert(IMInsertionEnd(@"old", @"other", NSMakeRange(5,0)) == NSNotFound, @"Bulk replacement is silent");
    [mirror hidePanel];
    [NSFileManager.defaultManager removeItemAtPath:data error:NULL];
}

static void CheckLongMirrorViewport(void) {
    [NSApplication sharedApplication];
    InputMirrorController *mirror = [InputMirrorController new];
    mirror.previewMode = YES;
    NSString *text = [@"一行用于自动换行测试的长文字。\n" stringByPaddingToLength:800
        withString:@"再写一段测试文字，然后换行。\n" startingAtIndex:0];
    [mirror updateMirroredText:text selection:NSMakeRange(text.length, 0) appName:@"测试" appIcon:nil];
    NSScrollView *scroll = mirror.scrollView;
    NSCAssert(NSMinY(scroll.frame) >= NSMaxY(mirror.historyQuickPill.frame), @"History must have its own space below the editor");

    mirror.syncStatusMessage = IMUnconfirmedSubmissionMessage;
    [mirror updateHeaderSummaryLabelForText:text];
    NSRect caret = [mirror.textView mirrorCaretRectAtIndex:text.length];
    NSCAssert(NSContainsRect(scroll.contentView.documentVisibleRect, caret), @"Showing the warning must keep the last line visible");

    [scroll.contentView scrollToPoint:NSMakePoint(0, 15)];
    [scroll reflectScrolledClipView:scroll.contentView];
    NSPoint readingPosition = scroll.contentView.bounds.origin;
    mirror.syncStatusMessage = nil;
    [mirror updateHeaderSummaryLabelForText:text];
    mirror.syncStatusMessage = IMUnconfirmedSubmissionMessage;
    [mirror updateHeaderSummaryLabelForText:text];
    NSCAssert(NSEqualPoints(scroll.contentView.bounds.origin, readingPosition), @"Relayout must preserve manual reading position");
    [mirror stop];
}

static void RenderMirrorStylePreviews(NSString *directory) {
    NSCAssert(directory.length, @"Set BUDDY_MIRROR_QA_DIRECTORY for preview images");
    NSFileManager *files = NSFileManager.defaultManager;
    NSCAssert([files createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:NULL], @"Cannot create snapshot directory");
    NSString *isolated = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    InputMirrorController *mirror = [[InputMirrorController alloc] initWithDataDirectory:isolated];
    mirror.previewMode = YES;
    mirror.inPreviewSample = YES;
    mirror.targetBundleID = @"com.openai.codex";
    mirror.targetAppName = @"Codex";
    [mirror.panel setContentSize:NSMakeSize(548, 144)];
    NSString *sample = @"$prod-rd 整理这次镜像输入的回归清单。\n先检查候选选择，再确认发送后的草稿状态。";
    [mirror.confirmedChipSet addObject:@"$prod-rd"];
    [mirror updateMirroredText:sample selection:NSMakeRange(sample.length, 0) appName:@"Codex"
                       appIcon:[NSImage imageWithSystemSymbolName:@"text.bubble" accessibilityDescription:nil]];
    NSArray *names = @[@"glass", @"printer", @"kraft", @"blueprint", @"vinyl"];
    NSArray<NSNumber *> *styleIDs = InputMirrorStyleIDs();
    NSCAssert(names.count == styleIDs.count, @"Every selectable style gets a visual proof");
    for (NSString *mode in @[@"light", @"dark"]) {
        NSAppearance *appearance = [NSAppearance appearanceNamed:[mode isEqual:@"dark"] ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
        mirror.panel.appearance = appearance;
        mirror.skillMenuPanel.appearance = appearance;
        mirror.historyPanel.appearance = appearance;
        [appearance performAsCurrentDrawingAppearance:^{
            for (NSUInteger i = 0; i < names.count; i++) {
                InputMirrorStyle style = styleIDs[i].integerValue;
                mirror.style = style;
                NSCAssert(mirror.style == style && [mirror.textView.string isEqualToString:sample], @"Theme selection must preserve input");
                WriteMirrorPanelImage(mirror.panel, directory, [NSString stringWithFormat:@"%@-%@.png", names[i], mode]);
            }
        }];
    }
    mirror.style = InputMirrorStyleBlueprint;
    mirror.syncStatusMessage = IMUnconfirmedSubmissionMessage;
    [mirror updateHeaderSummaryLabelForText:sample];
    NSCAssert(!mirror.sendWarningLabel.hidden && [mirror.sendWarningLabel.stringValue containsString:mirror.syncStatusMessage],
              @"The full warning must be visible without hovering");
    WriteMirrorPanelImage(mirror.panel, directory, @"send-unconfirmed.png");
    [mirror.panel setContentSize:NSMakeSize(kMirrorMinWidth, NSHeight(mirror.cardSurface.bounds))];
    InputMirrorAttachment *attachment = InputMirrorAttachment.new;
    attachment.displayName = @"回归清单.txt";
    attachment.sizeLabel = @"1 KB";
    [mirror.pendingAttachmentList addObject:attachment];
    [mirror rebuildAttachmentStripUI];
    [mirror adjustHeightToFitContentAnimated:NO];
    NSRect warningFrame = mirror.sendWarningLabel.frame;
    NSSize measured = [mirror.sendWarningLabel.cell cellSizeForBounds:NSMakeRect(0, 0, NSWidth(warningFrame), CGFLOAT_MAX)];
    NSCAssert(NSHeight(warningFrame) >= measured.height && NSMinY(warningFrame) >= NSMaxY(mirror.attachmentScrollView.frame)
              && NSMinY(mirror.attachmentScrollView.frame) >= NSMaxY(mirror.scrollView.frame)
              && NSMinY(warningFrame) > NSMaxY(mirror.historyQuickPill.frame), @"Warning must fit at minimum width above attachments, editor and history");
    WriteMirrorPanelImage(mirror.panel, directory, @"send-unconfirmed-compact.png");
    mirror.syncStatusMessage = nil;
    [mirror updateHeaderSummaryLabelForText:sample];
    NSCAssert(mirror.sendWarningLabel.hidden && [mirror sendWarningHeight] == 0, @"Editing must reclaim the warning space");
    [mirror.pendingAttachmentList removeAllObjects];
    [mirror rebuildAttachmentStripUI];
    [mirror.panel setContentSize:NSMakeSize(548, 144)];

    InputMirrorSkillItem *skill = InputMirrorSkillItem.new;
    skill.name = @"prod-rd";
    skill.displayTitle = @"产品研发";
    skill.summary = @"设计、开发与独立验收";
    skill.insertPrefix = @"$";
    skill.symbolName = @"sparkles";
    skill.itemKind = InputMirrorItemKindSkill;
    mirror.availableSkillMenuCategories = @[@"all", @"skills"];
    [mirror rebuildSkillMenuRowsWithFilteredSkills:@[skill] query:@"prod" triggerChar:'@'];
    WriteMirrorPanelImage(mirror.skillMenuPanel, directory, @"mention-picker.png");

    InputMirrorHistoryEntry *entry = InputMirrorHistoryEntry.new;
    entry.identifier = @"preview-draft";
    entry.text = sample;
    entry.appName = mirror.targetAppName;
    entry.bundleID = mirror.targetBundleID;
    entry.updatedAt = NSDate.date.timeIntervalSince1970;
    [mirror.mutableHistoryEntries addObject:entry];
    [mirror rebuildHistoryPanelRows];
    WriteMirrorPanelImage(mirror.historyPanel, directory, @"history.png");
    // Render transport states after the existing proofs, so their baselines remain independent.
    [mirror.panel setContentSize:NSMakeSize(kMirrorMinWidth, NSHeight(mirror.cardSurface.bounds))];
    [mirror.pendingAttachmentList addObject:attachment];
    [mirror rebuildAttachmentStripUI];
    NSArray<NSString *> *messages = @[@"无法读取原输入框，草稿已保留", IMUnverifiedWriteMessage, IMConflictingWriteMessage,
        IMManualHandoffMessage, IMOutstandingClipboardMessage];
    NSArray<NSString *> *imageNames = @[@"write-not-started.png", @"write-unverified-empty.png", @"write-unverified-conflict.png",
        @"write-manual-handoff.png", @"write-previous-paste.png"];
    for (NSUInteger i = 0; i < messages.count; ++i) {
        mirror.syncStatusMessage = messages[i];
        [mirror updateHeaderSummaryLabelForText:sample];
        [mirror adjustHeightToFitContentAnimated:NO];
        NSCAssert([mirror.countLabel.stringValue hasPrefix:@"!"] &&
                  mirror.countLabel.cell.cellSize.width <= NSWidth(mirror.countLabel.bounds),
                  @"Each recovery state has a short, readable title at minimum width");
        NSRect editor = mirror.scrollView.frame, attachments = mirror.attachmentScrollView.frame;
        NSRect warning = mirror.sendWarningLabel.frame;
        CGFloat measuredHeight = 0;
        NSCAssert(NSWidth(editor) > 0 && NSHeight(editor) > 0 &&
                  NSMinY(attachments) >= NSMaxY(editor) &&
                  NSMinY(editor) >= NSMaxY(mirror.historyQuickPill.frame), @"Editor and attachments remain accessible");
        if (i == 0) {
            NSCAssert(mirror.sendWarningLabel.hidden, @"No unverified-write warning before a write");
        } else {
            measuredHeight = [mirror.sendWarningLabel.cell cellSizeForBounds:NSMakeRect(0, 0, NSWidth(warning), CGFLOAT_MAX)].height;
            NSCAssert(!mirror.sendWarningLabel.hidden && [mirror.sendWarningLabel.stringValue containsString:messages[i]] &&
                      NSContainsRect(mirror.cardSurface.bounds, warning) &&
                      NSMinY(warning) >= NSMaxY(attachments) && NSHeight(warning) >= measuredHeight,
                      @"The entire recovery instruction fits above attachments and text");
        }
        printf("Recovery layout %s header=%.1f/%.1f warning=%.1f/%.1f editorH=%.1f attachmentGap=%.1f historyGap=%.1f\n",
               imageNames[i].UTF8String, mirror.countLabel.cell.cellSize.width, NSWidth(mirror.countLabel.bounds),
               measuredHeight, i ? NSHeight(warning) : 0, NSHeight(editor),
               NSMinY(attachments) - NSMaxY(editor), NSMinY(editor) - NSMaxY(mirror.historyQuickPill.frame));
        WriteMirrorPanelImage(mirror.panel, directory, imageNames[i]);
    }
    [mirror.pendingAttachmentList removeAllObjects];
    [mirror rebuildAttachmentStripUI];
    mirror.syncStatusMessage = nil;
    [mirror updateHeaderSummaryLabelForText:sample];
    CelebrationController *settings = [[CelebrationController alloc] initWithDirectory:isolated];
    settings.settings[@"inputMirrorStyle"] = @2;
    [settings buildSettings];
    NSPopUpButton *selector = settings.inputMirrorStyleControl;
    mirror.style = (InputMirrorStyle)2;
    NSCAssert(selector.selectedTag == InputMirrorStyleGlass && mirror.style == InputMirrorStyleGlass,
              @"Settings and editor agree on the fallback for a retired style");
    NSCAssert(selector.numberOfItems == (NSInteger)names.count, @"Settings must offer each rendered theme");
    for (NSInteger i = 0; i < selector.numberOfItems; i++) {
        [selector selectItemAtIndex:i];
        NSCAssert(selector.selectedItem.image && selector.selectedTag == styleIDs[i].integerValue &&
                  [selector.titleOfSelectedItem isEqual:InputMirrorStyleTitles()[i]],
                  @"Each theme must have its own menu title and swatch");
        [selector sendAction:selector.action to:selector.target];
        SettingsStore *reloaded = [[SettingsStore alloc] initWithDirectory:isolated];
        NSCAssert([reloaded.mutableSettings[@"inputMirrorStyle"] isEqual:styleIDs[i]], @"Persisted theme ID changed");
    }
    mirror.previewMode = NO;
    mirror.inPreviewSample = NO;
    mirror.hasLocalEditsPendingSync = YES;
    [mirror showPreviewSample];
    NSCAssert(!mirror.inPreviewSample && [mirror.textView.string isEqual:sample] && !mirror.visible,
              @"Previewing a theme must leave the hidden editor's pending draft in place");
    [files removeItemAtPath:isolated error:NULL];
}

static NSEvent *MirrorPickerKey(unsigned short code, NSString *characters) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0
                        windowNumber:0 context:nil characters:characters charactersIgnoringModifiers:characters isARepeat:NO keyCode:code];
}

// Window and keyboard routing are real; only the external app and its AX responses are fixtures.
@interface UnconfirmedWindowFixture : InputMirrorController
@end
@implementation UnconfirmedWindowFixture
// This retained R2 fixture tests key-window routing only, not AX acknowledgement.
- (BOOL)pendingSubmissionOwnsTargetFocus:(InputMirrorDraft *)draft { return YES; }
- (BOOL)syncTargetApplicationIsFrontmost:(pid_t)pid { return YES; }
- (BOOL)syncWindowMatches:(id)window pid:(pid_t)pid { return [window isEqual:self.targetWindow]; }
- (id)resolvedSyncInput:(id)element pid:(pid_t)pid window:(id)window { return element; }
- (BOOL)syncSubmissionWasConsumed:(AXUIElementRef)element pid:(pid_t)pid window:(id)window { return NO; }
@end

static void CheckUnconfirmedReturnRouting(void) {
    NSString *directory = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    UnconfirmedWindowFixture *mirror = [[UnconfirmedWindowFixture alloc] initWithDataDirectory:directory];
    mirror.defaultsKeyPrefix = @"MirrorUnconfirmedFixture";
    mirror.previewMode = YES;
    [mirror showPreviewSample];
    [mirror updateMirroredText:@"待确认消息" selection:NSMakeRange(5, 0) appName:@"Fixture" appIcon:nil];
    [mirror hidePanel];
    mirror.inPreviewSample = NO;
    mirror.previewMode = NO;
    mirror.targetPID = 999999;
    mirror.targetBundleID = @"invalid.local.unconfirmed";
    mirror.targetWindow = @"fixture-window";
    mirror.targetElement = AXUIElementCreateApplication(mirror.targetPID);
    mirror.hasLocalEditsPendingSync = YES;
    mirror.syncAttachmentContext = IMAttachmentReplayContext.new;
    mirror.syncAttachmentContext.expectedWindow = mirror.targetWindow;
    mirror.syncAttachmentContext.submissionDispatched = YES;
    mirror.syncAttachmentContext.phase = IMSyncFocusing;
    [mirror saveCurrentDraftIfNeeded];
    InputMirrorDraft *draft = mirror.unsyncedDrafts[[mirror currentDraftKey]];
    draft.dispatchedPID = mirror.targetPID;
    draft.dispatchedElement = (__bridge id)mirror.targetElement;
    draft.dispatchedWindow = mirror.targetWindow;
    __block BOOL resent = NO;
    mirror.onSyncBack = ^(NSString *text, BOOL send){ resent = YES; };
    [mirror failSyncWithMessage:@"未确认清空"];
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:0.5];
    while (!mirror.panel.isKeyWindow && deadline.timeIntervalSinceNow > 0) {
        [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    }
    NSCAssert(mirror.panel.isKeyWindow && mirror.panel.firstResponder == mirror.textView,
              @"A timed-out submission in the same composer must return the keyboard to the draft");
    NSEvent *nextReturn = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0
        timestamp:0 windowNumber:mirror.panel.windowNumber context:nil characters:@"\r"
        charactersIgnoringModifiers:@"\r" isARepeat:NO keyCode:kVK_Return];
    [mirror.panel sendEvent:nextReturn];
    NSCAssert(!resent && mirror.panel.visible && [mirror.textView.string isEqual:draft.text] &&
              [mirror.syncStatusMessage isEqualToString:IMUnconfirmedSubmissionMessage], @"Return may only recheck the existing send");
    [mirror hidePanel];
    [NSFileManager.defaultManager removeItemAtPath:directory error:NULL];
}

// Real AppKit presentation/scheduler/ACK/history; only external client IO is substituted.
@interface LateAckWindowFixture : InputMirrorController
@property(nonatomic, strong) FixtureSubmissionReader *reader;
@property(nonatomic, strong) R9ObservationFront *workspaceFront;
@property(nonatomic, strong) id focusedWindow;
@property(nonatomic) BOOL targetApplicationFrontmost;
@property(nonatomic) NSUInteger submissionRequests;
@property(nonatomic) NSUInteger returnKeys;
@property(nonatomic) NSUInteger externalWrites;
@end
@implementation LateAckWindowFixture
- (void)startMonitoring { self.monitoringInput = YES; }
- (BOOL)canObserveExternalFocus { return YES; }
- (void)attachObserverForFrontmostApp { }
- (NSRunningApplication *)frontmostWorkspaceApplication { return (id)self.workspaceFront; }
- (IMAXSubmissionReader *)submissionAXReader { return self.reader; }
- (BOOL)syncTargetApplicationIsFrontmost:(pid_t)pid { return self.targetApplicationFrontmost; }
- (id)focusedSyncWindowForPID:(pid_t)pid { return self.focusedWindow; }
- (BOOL)syncWindowMatches:(id)window pid:(pid_t)pid { return self.targetApplicationFrontmost && [window isEqual:self.focusedWindow]; }
- (void)warmCandidatesAsyncForBundleID:(NSString *)bundle appName:(NSString *)name pid:(pid_t)pid force:(BOOL)force { }
- (void)pushLiveEditsToTarget { self.externalWrites++; }
- (BOOL)writeSyncText:(NSString *)text element:(AXUIElementRef)element { self.externalWrites++; return NO; }
- (IMAXSubmitResult)pressSyncSubmitButton:(AXUIElementRef)element pid:(pid_t)pid window:(id)window { self.submissionRequests++; return IMAXSubmitNotDispatched; }
- (void)postSyncKey:(CGKeyCode)key flags:(CGEventFlags)flags pid:(pid_t)pid { self.externalWrites++; if (key == kVK_Return) self.returnKeys++; }
- (void)postSyncText:(NSString *)text asKeyCodes:(BOOL)codes pid:(pid_t)pid { self.externalWrites++; }
@end

// Exercise the real panel, editor, key routing and run loop. All target IO goes to this fixture.
@interface RecoveringWriteWindowFixture : LateAckWindowFixture
@property(nonatomic, strong) NSPasteboard *board;
@property(nonatomic, copy) NSString *nativeText;
@property(nonatomic) BOOL failInitialRead;
@property(nonatomic) NSUInteger pasteKeys;
@property(nonatomic) NSUInteger menuPastes;
@end

@implementation RecoveringWriteWindowFixture
- (BOOL)syncInputIsFocused:(AXUIElementRef)element pid:(pid_t)pid { return element == self.targetElement; }
- (id)resolvedSyncInput:(id)element pid:(pid_t)pid window:(id)window { return element; }
- (void)activateSyncTarget:(AXUIElementRef)element pid:(pid_t)pid { }
- (NSPasteboard *)syncPasteboard { return self.board; }
- (NSString *)readSyncText:(AXUIElementRef)element error:(AXError *)error {
    if (error) *error = self.failInitialRead ? kAXErrorCannotComplete : kAXErrorSuccess;
    return self.failInitialRead ? nil : self.nativeText;
}
- (void)postSyncKey:(CGKeyCode)key flags:(CGEventFlags)flags pid:(pid_t)pid {
    if (key == kVK_ANSI_V && (flags & kCGEventFlagMaskCommand)) self.pasteKeys++;
    else [super postSyncKey:key flags:flags pid:pid];
}
- (BOOL)pasteSyncTextUsingMenu:(NSString *)text pid:(pid_t)pid context:(IMAttachmentReplayContext *)context {
    self.menuPastes++;
    return NO;
}
- (IMAXSubmitResult)pressSyncSubmitButton:(AXUIElementRef)element pid:(pid_t)pid window:(id)window {
    self.submissionRequests++;
    self.nativeText = @"";
    SetAcknowledgementTarget((id)self, NO, @"editor", @"", @0);
    [self.reader node:(__bridge id)self.targetElement][@"AXSelectedTextRange"] = AckRange(0,0);
    return IMAXSubmitDispatched;
}
@end

static void CheckUnverifiedWriteWindowRouting(void) {
    for (NSUInteger mode = 0; mode < 3; ++mode) {
        NSString *directory = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        RecoveringWriteWindowFixture *mirror = [[RecoveringWriteWindowFixture alloc] initWithDataDirectory:directory];
        mirror.defaultsKeyPrefix = [@"MirrorWriteFixture-" stringByAppendingString:NSUUID.UUID.UUIDString];
        mirror.workspaceFront = R9Front(YES);
        mirror.targetApplicationFrontmost = YES;
        mirror.targetPID = mirror.workspaceFront.processIdentifier;
        mirror.focusedWindow = @"fixture-unverified-window";
        mirror.targetWindow = mirror.focusedWindow;
        mirror.targetElement = AXUIElementCreateApplication(mirror.targetPID);
        mirror.targetBundleID = @"com.openai.codex";
        mirror.targetAppName = @"Codex";
        mirror.targetDraftContextKey = @"v2|medium|com.openai.codex|pid:999999|title:isolated-write-window";
        mirror.cachedWorkspaceRoot = @"/isolated/FixtureWorkspace";
        mirror.reader = FixtureSubmissionReader.new;
        mirror.board = NSPasteboard.pasteboardWithUniqueName;
        mirror.nativeText = @"";
        mirror.failInitialRead = mode == 0;
        NSString *payload = @"保留镜像里的单份草稿";
        SetAcknowledgementTarget((id)mirror, NO, @"editor", @"", @0);
        [mirror updateMirroredText:payload selection:NSMakeRange(payload.length,0) appName:@"Codex" appIcon:nil];
        mirror.hasLocalEditsPendingSync = YES;
        mirror.enabled = YES;
        [mirror showPanelAndFocus:YES];
        NSCAssert(SpinUntil(.75, ^BOOL{ return mirror.panel.isKeyWindow && mirror.panel.firstResponder == mirror.textView; }),
                  @"The editor must own the first Return");
        [mirror.panel sendEvent:MirrorPickerKey(kVK_Return, @"\r")];
        if (mode == 2) {
            NSCAssert(mirror.syncInFlight && !mirror.pasteKeys, @"First Return queued without mutating the target yet");
            [mirror cancelSyncSessionForDiagnosticReason:@"CANCELLED_KEY_EVENT"];
            NSCAssert(!mirror.dismissedElement && !mirror.sendCloseCooldownUntil && !mirror.pasteKeys,
                      @"A pre-write cancellation releases the original empty composer immediately");
            NSCAssert(mirror.pollTimer.isValid, @"Supported foreground is being observed after cancellation");
            NSCAssert(SpinUntil(1.5, ^BOOL{ return mirror.panel.visible && mirror.panel.isKeyWindow; }) &&
                      [mirror.textView.string isEqual:payload] && !mirror.pasteKeys && !mirror.submissionRequests,
                      @"Refocusing the original empty editor reopens the retained draft without resubmission");
        } else {
            NSCAssert(SpinUntil(3, ^BOOL{
                return !mirror.syncInFlight && mirror.panel.isKeyWindow && [mirror.countLabel.stringValue hasPrefix:@"!"];
            }), @"A failed write must restore the keyboard to the actual draft");
            SetAcknowledgementTarget((id)mirror, NO, @"web", @"", @0);
            SpinFor(.45);
            NSCAssert(mirror.panel.visible && mirror.panel.isKeyWindow && mirror.panel.firstResponder == mirror.textView &&
                      [mirror.textView.string isEqual:payload] && !mirror.submissionRequests && !mirror.returnKeys,
                      @"Same-window web focus after 450ms retains an editable single draft without submitting");
            if (mode == 0) {
                NSCAssert(mirror.sendWarningLabel.hidden && !mirror.pasteKeys, @"S0 is a retryable pre-write failure");
            } else {
                NSCAssert(!mirror.sendWarningLabel.hidden && mirror.pasteKeys == 1 && !mirror.menuPastes,
                          @"S1 retains its warning and one pending paste");
                mirror.nativeText = payload;
                SetAcknowledgementTarget((id)mirror, NO, @"editor", payload, @(payload.length));
                [mirror.panel sendEvent:MirrorPickerKey(kVK_Return, @"\r")];
                NSCAssert(SpinUntil(2.5, ^BOOL{
                    return mirror.submissionRequests == 1 && !mirror.syncInFlight && !mirror.panel.visible;
                }), @"A late single copy can be submitted from the real editor");
                NSCAssert(mirror.pasteKeys == 1 && !mirror.menuPastes && !mirror.returnKeys && !mirror.unsyncedDrafts.count &&
                          !mirror.textView.string.length && mirror.historyEntries.firstObject.wasSent,
                          @"A verified late write is sent once, cleared and retained as sent history");
            }
        }
        [mirror stop];
        [mirror.board releaseGlobally];
        [NSUserDefaults.standardUserDefaults removeObjectForKey:[mirror frameDefaultsKey]];
        [NSUserDefaults.standardUserDefaults removeObjectForKey:[mirror screenDefaultsKey]];
        [NSFileManager.defaultManager removeItemAtPath:directory error:NULL];
    }
    puts("Recovery panel: S0/S1 visible across 450ms, first responder restored; late S1 has one paste, one submit, closed and reconciled.");
}

static void CheckUnconfirmedLateAckWhileKeyWindow(void) {
    NSString *root = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    for (NSUInteger mode = 0; mode < 5; mode++) {
        NSString *directory = [root stringByAppendingPathComponent:[NSString stringWithFormat:@"%lu", (unsigned long)mode]];
        LateAckWindowFixture *mirror = [[LateAckWindowFixture alloc] initWithDataDirectory:directory];
        mirror.defaultsKeyPrefix = [@"MirrorLateAckFixture-" stringByAppendingString:NSUUID.UUID.UUIDString];
        mirror.reader = FixtureSubmissionReader.new;
        mirror.workspaceFront = R9Front(mode != 0);
        mirror.enabled = YES;
        mirror.targetApplicationFrontmost = YES;
        mirror.targetPID = 999999;
        mirror.targetBundleID = @"com.openai.codex";
        mirror.targetAppName = @"Codex";
        mirror.targetDraftContextKey = @"v2|medium|com.openai.codex|pid:999999|title:isolated-late-ack";
        mirror.focusedWindow = @"fixture-late-window";
        mirror.targetWindow = mirror.focusedWindow;
        mirror.targetElement = AXUIElementCreateApplication(mirror.targetPID);
        mirror.cachedWorkspaceRoot = @"/isolated/FixtureWorkspace";
        NSString *payload = @"[MIRROR-TEST] async late acknowledgement";
        [mirror updateMirroredText:payload selection:NSMakeRange(payload.length,0) appName:@"Codex" appIcon:nil];
        mirror.hasLocalEditsPendingSync = YES;
        mirror.syncAttachmentContext = IMAttachmentReplayContext.new;
        mirror.syncAttachmentContext.expectedWindow = mirror.targetWindow;
        mirror.syncAttachmentContext.attachments = @[];
        mirror.syncAttachmentContext.startedAt = NSProcessInfo.processInfo.systemUptime;
        mirror.syncAttachmentContext.phase = IMSyncConfirmingSend;
        mirror.syncAttachmentContext.submissionDispatched = YES;
        [mirror saveCurrentDraftIfNeeded];
        [mirror captureCurrentInputToHistoryAsSent:NO markUnreadAlert:NO endSession:NO];
        InputMirrorDraft *draft = mirror.unsyncedDrafts[[mirror currentDraftKey]];
        draft.dispatchedPID = mirror.targetPID;
        draft.dispatchedElement = (__bridge id)mirror.targetElement;
        draft.dispatchedWindow = mirror.targetWindow;
        SetAcknowledgementTarget((id)mirror, NO, @"editor", payload, @(payload.length));
        [mirror confirmSyncSubmissionForElement:(__bridge id)mirror.targetElement pid:mirror.targetPID window:mirror.targetWindow
            context:mirror.syncAttachmentContext isCurrent:^BOOL { return YES; } attempts:1 completion:^{ NSCAssert(NO, @"Uncleared payload must time out first"); }];
        NSCAssert(SpinUntil(1, ^BOOL { return mirror.panel.isKeyWindow && !mirror.syncInFlight; }), @"Real timed-out mirror must acquire the keyboard");
        NSCAssert(mirror.syncAttachmentContext.phase == IMSyncParkedUnconfirmed && mirror.pollTimer.isValid,
                  @"Parked key-window draft keeps its bounded acknowledgement timer");
        NSCAssert(([mirror.ackTraceRecords filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"trigger_source == %@", @"fail_focus_probe"]].count &&
                  [mirror.ackTraceRecords filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"trigger_source == %@", @"schedule_state"]].count), @"Failure focus and pending scheduling are recorded end to end");
        NSCAssert(draft.lateAckWatchUntil > NSProcessInfo.processInfo.systemUptime + 9 &&
                  draft.lateAckWatchUntil <= NSProcessInfo.processInfo.systemUptime + 10, @"Watch is armed for ten seconds");
        if (mode == 4) {
            // A second local window relinquishes the editor keyboard while AX focus belongs
            // to a controlled same-window AXWebArea. Only the run loop can complete the ACK.
            SetAcknowledgementTarget((id)mirror, NO, @"web", payload, @(payload.length));
            NSPanel *other = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 8, 8)
                styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
            other.alphaValue = 0;
            [other makeKeyAndOrderFront:nil];
            NSCAssert(SpinUntil(.8, ^BOOL{ return !mirror.panel.isKeyWindow; }), @"The mirror relinquished the keyboard");
            SpinFor(.45);
            NSCAssert(mirror.pollTimer.isValid && [mirror hasActiveLateSubmissionWatch] &&
                      !mirror.weakScopeContinuityLost && !mirror.historyEntries.firstObject.wasSent,
                      @"Same-window web-area focus preserves the late watcher without acknowledging unchanged text");
            NSString *hint = @"Plan, search, build anything";
            SetAcknowledgementTarget((id)mirror, NO, @"web", hint, @(hint.length));
            [mirror.reader node:(__bridge id)mirror.targetElement][@"AXSelectedTextRange"] = AckRange(0,0);
            NSCAssert(SpinUntil(1.5, ^BOOL{ return !mirror.unsyncedDrafts.count && !mirror.panel.visible; }) &&
                      mirror.historyEntries.firstObject.wasSent && ![mirror hasActiveLateSubmissionWatch],
                      @"The same watch clears the acknowledged draft after the editor loses keyboard focus");
            [other orderOut:nil];
        } else if (mode < 2) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                NSString *hint = @"Plan, search, build anything";
                SetAcknowledgementTarget((id)mirror, NO, @"editor", hint, @(hint.length));
                [mirror.reader node:(__bridge id)mirror.targetElement][@"AXSelectedTextRange"] = AckRange(0,0);
            });
            NSCAssert(SpinUntil(1.5, ^BOOL { return !mirror.textView.string.length && !mirror.panel.visible; }), @"Actual timer must consume asynchronous empty proof without manual polling");
            if (mode == 0) {
            NSCAssert(!mirror.pollTimer && !mirror.unsyncedDrafts.count && mirror.historyEntries.firstObject.wasSent &&
                      !mirror.historyEntries.firstObject.manualRecoveryOnly, @"Successful late ACK clears draft and timer, persists sent history");
                NSCAssert(![mirror hasActiveLateSubmissionWatch] && !mirror.lateAckWatchWasActive, @"The late watch ended");
            } else {
                NSCAssert(!mirror.unsyncedDrafts.count && mirror.historyEntries.firstObject.wasSent && !mirror.historyEntries.firstObject.manualRecoveryOnly, @"Supported foreground still persists the sent draft");
                NSCAssert(![mirror hasActiveLateSubmissionWatch] && !mirror.lateAckWatchWasActive, @"Only ordinary observation may remain after ACK");
                NSCAssert(([mirror.ackTraceRecords filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"trigger_source == %@ AND reject_code == %@", @"late_poll", @"ACK_CONSUMED_OK"]].count), @"The real timer recorded consumption");
                NSCAssert(([mirror.ackTraceRecords filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"trigger_source == %@ AND poll_timer_active == %@", @"schedule_state", @0]].count), @"The watch recorded its stopped frame");
                NSCAssert(mirror.pollTimer.isValid && mirror.explicitlyDismissedUntilUserAction, @"Supported foreground retains only its ordinary observer");
                NSUInteger frames = mirror.ackTraceRecords.count;
                SpinFor(.15);
                NSCAssert(mirror.ackTraceRecords.count == frames && !mirror.panel.visible, @"Dismissed ordinary ticks do not recheck, reopen, or send");
                mirror.workspaceFront = R9Front(NO); [mirror updateObservationSchedule];
                NSCAssert(!mirror.pollTimer, @"Unsupported foreground stops ordinary observation");
            }
        } else if (mode == 2) {
            NSCAssert(SpinUntil(11, ^BOOL { return !mirror.pollTimer; }), @"Actual ten-second deadline stops the timer");
            NSCAssert(mirror.panel.isKeyWindow && mirror.unsyncedDrafts.count == 1 && [mirror.textView.string isEqual:payload] &&
                      [mirror.syncStatusMessage isEqual:IMUnconfirmedSubmissionMessage], @"Expiry preserves warning and payload");
            NSUInteger checks = [mirror.ackTraceRecords filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"trigger_source == %@", @"late_poll"]].count;
            NSCAssert(checks > 0 && checks <= 40, @"Bounded watch performs at most forty checks");
        } else {
            [mirror.textView setString:[payload stringByAppendingString:@" new revision"]];
            [mirror textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:mirror.textView]];
            NSCAssert(!mirror.pollTimer && ![mirror hasActiveLateSubmissionWatch] && [mirror.textView.string hasSuffix:@"new revision"], @"Local edit immediately exits watch and keeps new text");
            NSCAssert(![mirror pendingSubmissionForCurrentPayload] && mirror.unsyncedDrafts.count == 1 && !mirror.historyEntries.firstObject.wasSent,
                      @"New revision cannot acknowledge the previous payload");
        }
        NSCAssert(!mirror.submissionRequests && !mirror.returnKeys && !mirror.externalWrites, @"No sends or reverse writes during acknowledgement watch");
        [mirror stop];
        [NSUserDefaults.standardUserDefaults removeObjectForKey:[mirror frameDefaultsKey]];
        [NSUserDefaults.standardUserDefaults removeObjectForKey:[mirror screenDefaultsKey]];
    }
    [NSFileManager.defaultManager removeItemAtPath:root error:NULL];
    puts("Late ACK: key-window timeout, asynchronous consumption, ten-second expiry, new edit and same-window web-area defocus passed; zero external sends");
}

@interface PickerClipboardController : InputMirrorController
@property(nonatomic, strong) NSPasteboard *privateBoard;
@end

@implementation PickerClipboardController
- (BOOL)copyHistoryEntryAtIndex:(NSUInteger)index {
    return [self copyHistoryEntryAtIndex:index toPasteboard:self.privateBoard];
}
@end

@interface PickerClipboardTextView : InputMirrorTextView
@property(nonatomic, strong) NSPasteboard *privateBoard;
@end

@implementation PickerClipboardTextView
- (void)copy:(id)sender {
    [self.privateBoard clearContents];
    [self.privateBoard setString:[self.string substringWithRange:self.selectedRange] forType:NSPasteboardTypeString];
}
@end

static void CheckMirrorPickerContinuity(void) {
    NSString *directory = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    PickerClipboardController *picker = [[PickerClipboardController alloc] initWithDataDirectory:directory];
    picker.privateBoard = [NSPasteboard pasteboardWithUniqueName];
    picker.previewMode = YES;
    picker.defaultsKeyPrefix = @"InputMirrorPickerFixture";
    picker.targetBundleID = @"com.openai.codex";
    __block BOOL sentFlag = NO;
    __block NSString *mentionHandoffCaptured = nil;
    picker.onSyncBack = ^(NSString *text, BOOL send) { sentFlag = send; };
    picker.onNativeMentionHandoff = ^(NSString *text) { mentionHandoffCaptured = text; };
    picker.overrideSlashCommandsForTesting = @[];
    picker.overrideSkillsForTesting = @[];
    InputMirrorSkillItem *skill = InputMirrorSkillItem.new;
    skill.name = @"prod-rd";
    skill.insertPrefix = @"$";
    skill.itemKind = InputMirrorItemKindSkill;
    skill.requiresNativeHandoff = YES;
    picker.overrideMentionsForTesting = @[skill];
    [picker showPreviewSample];
    [picker updateMirroredText:@"@prod" selection:NSMakeRange(5, 0) appName:@"Codex" appIcon:nil];
    [picker textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:picker.textView]];
    NSEvent *plainReturn = MirrorPickerKey(kVK_Return, @"\r");
    NSEvent *tabKey = MirrorPickerKey(kVK_Tab, @"\t");
    NSEvent *escKey = MirrorPickerKey(kVK_Escape, @"\x1b");
    [picker.textView keyDown:plainReturn];
    NSCAssert(!sentFlag && [picker.textView.string isEqual:@"$prod-rd "], @"Selecting the highlighted skill must insert it without dispatching");
    NSEvent *repeatReturn = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0
        timestamp:0 windowNumber:0 context:nil characters:@"\r" charactersIgnoringModifiers:@"\r" isARepeat:YES keyCode:kVK_Return];
    sentFlag = NO;
    [picker.textView keyDown:repeatReturn];
    NSCAssert(!sentFlag && picker.visible && picker.panel.firstResponder == picker.textView,
              @"A held Return must not submit the newly selected chip");
    [picker.textView keyDown:plainReturn];
    NSCAssert(!sentFlag && picker.visible && [picker.textView.string isEqual:@"$prod-rd "],
              @"A separate confirmation press immediately after choosing a skill must keep the draft");
    [picker.textView insertText:@"继续" replacementRange:NSMakeRange(NSNotFound, 0)];
    NSCAssert([picker.textView.string isEqual:@"$prod-rd 继续"], @"Typing must continue immediately after the skill");

    InputMirrorSkillItem *secondSkill = InputMirrorSkillItem.new;
    secondSkill.name = @"prod-test";
    secondSkill.itemKind = InputMirrorItemKindSkill;
    secondSkill.insertPrefix = @"$";
    picker.overrideMentionsForTesting = @[skill, secondSkill];
    [picker updateMirroredText:@"@" selection:NSMakeRange(1, 0) appName:@"Codex" appIcon:nil];
    [picker refreshSkillMenuForCurrentText];
    [picker selectSkillMenuRow:1 scrollToVisible:YES];
    InputMirrorSkillItem *highlighted = picker.skillMenuItems[1];
    picker.overrideMentionsForTesting = @[secondSkill, skill];
    [picker refreshSkillMenuAfterCandidateLoad];
    NSCAssert(picker.skillMenuItems[(NSUInteger)picker.skillMenuSelectedIndex] == highlighted,
              @"A candidate reload must preserve the selected skill by identity");
    [picker hideSkillMenu];
    [picker.panel sendEvent:plainReturn];
    NSCAssert(picker.skillMenuVisible && !sentFlag, @"A focus transition must not turn a matching token into a submission");

    [picker updateMirroredText:@"@prod-test" selection:NSMakeRange(10, 0) appName:@"Codex" appIcon:nil];
    [picker refreshSkillMenuForCurrentText];
    NSCAssert(picker.skillMenuVisible && picker.skillMenuItems.firstObject == secondSkill, @"A matching reference must be visible before removal");
    picker.overrideMentionsForTesting = @[];
    [picker refreshSkillMenuAfterCandidateLoad];
    NSCAssert(!picker.skillMenuVisible, @"An expired candidate must leave the list");
    [picker.panel sendEvent:plainReturn];
    NSCAssert(!sentFlag && picker.visible && [picker.textView.string isEqual:@"@prod-test"],
              @"Confirming a candidate removed by a rescan must leave its literal draft intact");
    [picker.panel sendEvent:plainReturn];
    NSCAssert(!sentFlag && picker.visible, @"Repeated Return still belongs to the unmatched picker");
    [picker.panel sendEvent:escKey];
    [picker.panel sendEvent:plainReturn];
    NSCAssert(sentFlag && !picker.visible, @"Escape exits the picker so Return can submit the literal");
    sentFlag = NO;
    [picker updateMirroredText:@"后台草稿" selection:NSMakeRange(4, 0) appName:@"Codex" appIcon:nil];
    [picker.textView keyDown:plainReturn];
    NSCAssert(!sentFlag && [picker.textView.string isEqual:@"后台草稿"],
              @"A queued Return delivered after the editor disappears cannot submit");
    [picker showPreviewSample];
    picker.overrideMentionsForTesting = @[];
    picker.cachedSkills = @[secondSkill];
    picker.candidateLoadInFlight = YES;
    [picker updateMirroredText:@"@prod" selection:NSMakeRange(5, 0) appName:@"Codex" appIcon:nil];
    [picker refreshSkillMenuForCurrentText];
    [picker.panel sendEvent:plainReturn];
    NSCAssert(picker.skillMenuVisible && !sentFlag && [picker.textView.string isEqual:@"@prod"],
              @"An unrelated cached list cannot authorize submission while matching candidates are loading");
    picker.candidateLoadInFlight = NO;
    picker.overrideMentionsForTesting = @[skill];
    [picker refreshSkillMenuAfterCandidateLoad];
    [picker.panel sendEvent:plainReturn];
    NSCAssert(!sentFlag && [picker.textView.string isEqual:@"$prod-rd "], @"The first complete result can be confirmed normally");

    // A hovered footer never replaces the selected row. Click, keypad Enter and Tab
    // share the same typed chip path even for items also supported by the native menu.
    NSArray *kinds = @[@(InputMirrorItemKindSkill), @(InputMirrorItemKindWorkflow),
                       @(InputMirrorItemKindFolder), @(InputMirrorItemKindFile)];
    NSEvent *keypadEnter = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:NSEventModifierFlagNumericPad
        timestamp:0 windowNumber:0 context:nil characters:@"\x03" charactersIgnoringModifiers:@"\x03" isARepeat:NO keyCode:kVK_ANSI_KeypadEnter];
    for (NSNumber *kind in kinds) {
        InputMirrorSkillItem *ref = InputMirrorSkillItem.new;
        ref.name = @"fixture";
        ref.itemKind = kind.integerValue;
        ref.insertPrefix = ref.itemKind == InputMirrorItemKindSkill ? @"$" : ref.itemKind == InputMirrorItemKindWorkflow ? @"/" : @"@";
        ref.requiresNativeHandoff = YES;
        picker.overrideMentionsForTesting = @[ref];
        [picker updateMirroredText:@"@fix" selection:NSMakeRange(4, 0) appName:@"Codex" appIcon:nil];
        [picker textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:picker.textView]];
        NSEvent *hover = [NSEvent enterExitEventWithType:NSEventTypeMouseEntered location:NSZeroPoint modifierFlags:0
            timestamp:0 windowNumber:picker.skillMenuPanel.windowNumber context:nil eventNumber:1 trackingNumber:0 userData:NULL];
        [picker.skillMenuFooterRow mouseEntered:hover];
        NSCAssert(picker.skillMenuSelectedIndex == 0 && !picker.skillMenuFooterRow.selectedRow, @"Footer hover must preserve the keyboard selection");
        [picker.panel makeFirstResponder:nil];
        if (ref.itemKind == InputMirrorItemKindSkill || ref.itemKind == InputMirrorItemKindFolder) {
            InputMirrorSkillRowView *row = picker.skillMenuRowViews.firstObject;
            NSPoint labelPoint = NSMakePoint(NSMidX(row.frame), NSMidY(row.frame));
            NSView *hit = [row hitTest:labelPoint];
            NSCAssert(hit == row, @"The labels must share the entire row click target");
            NSEvent *click = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:[row.superview convertPoint:labelPoint toView:nil]
                modifierFlags:0 timestamp:0 windowNumber:picker.skillMenuPanel.windowNumber context:nil eventNumber:2 clickCount:1 pressure:1.0];
            [hit mouseDown:click];
        } else {
            [picker.textView keyDown:ref.itemKind == InputMirrorItemKindWorkflow ? keypadEnter : tabKey];
        }
        NSCAssert(picker.visible && !picker.skillMenuVisible && picker.panel.firstResponder == picker.textView &&
                  [picker.textView.string isEqual:[ref.insertPrefix stringByAppendingString:@"fixture "]] && !sentFlag && !mentionHandoffCaptured,
                  @"Keyboard and pointer must leave a local reference editable in the mirror");
        [picker.textView keyDown:keypadEnter];
        NSCAssert(!sentFlag && picker.visible, @"Confirming an inserted reference by keypad Enter must keep the draft");
    }
    [picker.panel sendEvent:plainReturn];
    NSCAssert(sentFlag && !picker.visible, @"A new deliberate Return can submit an unchanged confirmed reference");
    sentFlag = NO;
    [picker showPreviewSample];
    picker.overrideMentionsForTesting = @[skill];
    [picker updateMirroredText:@"@prod" selection:NSMakeRange(5, 0) appName:@"Codex" appIcon:nil];
    [picker refreshSkillMenuForCurrentText];
    [picker.panel sendEvent:plainReturn];
    [picker.textView insertText:@"检查" replacementRange:NSMakeRange(NSNotFound, 0)];
    [picker.panel sendEvent:plainReturn];
    NSCAssert(sentFlag && !picker.visible, @"Continuing the draft must restore normal one-press submission");
    sentFlag = NO;
    [picker showPreviewSample];
    picker.overrideMentionsForTesting = @[];
    [picker updateMirroredText:@"@" selection:NSMakeRange(1, 0) appName:@"Codex" appIcon:nil];
    [picker textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:picker.textView]];
    NSCAssert(picker.skillMenuVisible && picker.skillMenuSelectedIndex == -1, @"The only handoff row must not be preselected");
    [picker.textView keyDown:plainReturn];
    NSCAssert(picker.visible && !mentionHandoffCaptured && !sentFlag, @"Return in a footer-only menu must not hand off or submit");
    NSEvent *down = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0
        windowNumber:0 context:nil characters:@"" charactersIgnoringModifiers:@"" isARepeat:NO keyCode:kVK_DownArrow];
    [picker.textView keyDown:down];
    NSCAssert(picker.skillMenuFooterRow.selectedRow, @"Arrow navigation can explicitly choose the handoff row");
    [picker.textView keyDown:escKey];
    NSCAssert(picker.visible && !picker.skillMenuVisible && picker.panel.firstResponder == picker.textView,
              @"Escape from the picker must return to the editor");

    picker.overrideMentionsForTesting = @[skill];
    [picker updateMirroredText:@"选 @p" selection:NSMakeRange(4, 0) appName:@"Codex" appIcon:nil];
    [picker.textView setMarkedText:@"ro" selectedRange:NSMakeRange(2, 0) replacementRange:NSMakeRange(4, 0)];
    NSCAssert(picker.textView.hasMarkedText && picker.skillMenuVisible, @"The IME fixture must compose inside a visible picker");
    [picker.textView keyDown:plainReturn];
    NSCAssert(picker.visible && !sentFlag && !mentionHandoffCaptured && ![picker.textView.string containsString:@"$prod-rd"],
              @"Return while composing belongs to the input method");
    if (picker.textView.hasMarkedText) [picker.textView unmarkText];

    picker.overrideMentionsForTesting = @[];
    [picker updateMirroredText:@"转 @" selection:NSMakeRange(3, 0) appName:@"Codex" appIcon:nil];
    [picker textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:picker.textView]];
    [picker.textView keyDown:down];
    [picker.textView keyDown:plainReturn];
    NSCAssert([mentionHandoffCaptured isEqual:@"转 @"] && !picker.visible && !sentFlag,
              @"Explicit keyboard selection of the footer must still transfer to the native picker");

    [picker showPreviewSample];
    // History is keyboard-driven through the main editor even when opened by pointer.
    InputMirrorAttachment *attachment = InputMirrorAttachment.new;
    [picker.pendingAttachmentList addObject:attachment];
    [picker.confirmedChipSet addObject:@"$prod-rd"];
    [picker updateMirroredText:@"$prod-rd 继续" selection:NSMakeRange(11, 0) appName:@"Codex" appIcon:nil];
    NSString *draft = [picker.textView.string copy];
    [picker.panel makeFirstResponder:nil];
    [picker showHistoryPanel];
    NSCAssert(picker.historyPanel.visible && picker.panel.firstResponder == picker.textView, @"Opening history keeps the editor as first responder");
    [picker.panel makeFirstResponder:nil];
    [picker.textView keyDown:escKey];
    NSCAssert(!picker.historyPanel.visible && picker.panel.firstResponder == picker.textView && [draft isEqual:picker.textView.string] &&
              [picker.confirmedChipSet containsObject:@"$prod-rd"] && [picker.pendingAttachmentList containsObject:attachment],
              @"Esc returns to the intact editor from history");
    // Keep both possible copy actions on a named pasteboard, including the fallback if routing regresses.
    PickerClipboardTextView *copyEditor = [[PickerClipboardTextView alloc] initWithFrame:picker.textView.frame];
    copyEditor.privateBoard = picker.privateBoard;
    copyEditor.onSkillMenuKeyDown = picker.textView.onSkillMenuKeyDown;
    copyEditor.onSubmit = picker.textView.onSubmit;
    copyEditor.string = draft;
    picker.scrollView.documentView = copyEditor;
    picker.textView = copyEditor;
    copyEditor.delegate = picker;
    [picker.panel makeFirstResponder:copyEditor];
    NSEvent *cmdC = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:NSEventModifierFlagCommand
        timestamp:0 windowNumber:picker.panel.windowNumber context:nil characters:@"c" charactersIgnoringModifiers:@"c" isARepeat:NO keyCode:kVK_ANSI_C];
    NSString *historyText = @"选中的历史正文";
    [picker recordHistoryText:historyText appName:@"Codex" bundleID:picker.targetBundleID wasSent:YES timestamp:NSDate.date.timeIntervalSince1970];
    [picker selectHistoryFilter:@"sent"];
    [picker showHistoryPanel];
    NSCAssert([picker.textView performKeyEquivalent:cmdC] && [[picker.privateBoard stringForType:NSPasteboardTypeString] isEqual:historyText] &&
              picker.historyPanel.visible && [picker.textView.string isEqual:draft], @"Cmd+C in history copies the selected row and keeps the draft");
    [picker.textView keyDown:plainReturn];
    NSCAssert(!picker.historyPanel.visible && picker.panel.firstResponder == picker.textView &&
              [picker.textView.string isEqual:historyText] && [picker.pendingAttachmentList containsObject:attachment] && !sentFlag,
              @"Return restores the selected row into the same editor without sending");
    [picker.textView setSelectedRange:[historyText rangeOfString:@"历史"]];
    NSCAssert([picker.textView performKeyEquivalent:cmdC] && [[picker.privateBoard stringForType:NSPasteboardTypeString] isEqual:@"历史"],
              @"Cmd+C outside history copies the editor selection");
    [picker.privateBoard releaseGlobally];
    [picker stop];
    [NSFileManager.defaultManager removeItemAtPath:directory error:NULL];
    puts("Mirror picker continuity checks passed.");
}

static void CheckCelebrationWhileEditing(PanelController *controller) {
    InputMirrorController *mirror = controller.inputMirror;
    mirror.defaultsKeyPrefix = @"MirrorCelebrationFixture";
    mirror.overrideSlashCommandsForTesting = @[];
    mirror.overrideSkillsForTesting = @[];
    InputMirrorSkillItem *skill = [InputMirrorSkillItem new];
    skill.name = @"fixture";
    skill.insertPrefix = @"$";
    skill.itemKind = InputMirrorItemKindSkill;
    mirror.overrideMentionsForTesting = @[skill];
    [mirror showPreviewSample];
    [mirror.panel makeKeyAndOrderFront:nil];
    [mirror.panel makeFirstResponder:mirror.textView];
    NSScreen *screen = mirror.panel.screen;
    NSRect original = CelebrationOverlayFrame(screen.visibleFrame);
    [mirror.panel setFrameOrigin:NSMakePoint(NSMidX(original) - NSWidth(mirror.panel.frame) / 2,
                                              NSMidY(original) - NSHeight(mirror.panel.frame) / 2)];
    NSString *draft = @"检查 @fix";
    [mirror updateMirroredText:draft selection:NSMakeRange(draft.length, 0) appName:@"Fixture" appIcon:nil];
    [mirror refreshSkillMenuForCurrentText];
    NSCAssert(mirror.skillMenuVisible && NSIntersectsRect(original, mirror.panel.frame), @"Test needs an open picker overlapping the usual celebration position");
    CelebrationController *celebration = controller.celebration;
    NSArray<NSValue *> *editorAndPicker = celebration.protectedWindowFrames();
    NSCAssert(editorAndPicker.count == 2 && [editorAndPicker containsObject:[NSValue valueWithRect:mirror.skillMenuPanel.frame]], @"Protect the editor and its open picker");
    celebration.settings[@"allScreens"] = @NO;
    celebration.settings[@"enabled"] = @YES;
    celebration.settings[@"duration"] = @1;
    celebration.settings[@"doNotDisturb"] = @NO;
    [celebration showOnScreen:screen];
    NSPanel *overlay = celebration.overlays.firstObject;
    NSCAssert(overlay && overlay.visible && overlay.level < mirror.panel.level &&
              !overlay.canBecomeKeyWindow && !overlay.canBecomeMainWindow, @"Completion needs its own visible, non-key window below the editor");
    for (NSValue *protected in editorAndPicker) {
        NSCAssert(!NSIntersectsRect(overlay.frame, protected.rectValue), @"Neither the draft nor its choices may be covered");
    }
    NSCAssert(mirror.panel.isKeyWindow && mirror.panel.firstResponder == mirror.textView && mirror.skillMenuVisible &&
              [mirror.textView.string isEqual:draft], @"Starting a completion must preserve the active draft and picker");
    NSRange caret = mirror.textView.selectedRange;
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:2];
    while (celebration.overlays.count && deadline.timeIntervalSinceNow > 0) {
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
        NSCAssert(mirror.visible && mirror.skillMenuVisible && mirror.panel.isKeyWindow && mirror.panel.firstResponder == mirror.textView &&
                  NSEqualRanges(caret, mirror.textView.selectedRange), @"The draft and its responder must survive playback and dismissal");
    }
    NSCAssert(!celebration.overlays.count, @"Celebration must finish naturally");
    [mirror.textView insertText:@"t" replacementRange:NSMakeRange(NSNotFound, 0)];
    NSCAssert([mirror.textView.string isEqual:@"检查 @fixt"], @"Input continues at the same caret after the celebration");
    [mirror showHistoryPanel];
    NSArray *editorAndHistory = celebration.protectedWindowFrames();
    NSCAssert(editorAndHistory.count == 2 && [editorAndHistory containsObject:[NSValue valueWithRect:mirror.historyPanel.frame]], @"History replaces the picker in the protected regions");
    celebration.settings[@"allScreens"] = @YES;
    [celebration showOnScreen:screen];
    for (NSScreen *display in NSScreen.screens) {
        BOOL shouldFit = !NSIsEmptyRect(CelebrationFrameAvoidingWindows(display.visibleFrame, editorAndHistory));
        BOOL didShow = NO;
        for (NSWindow *window in celebration.overlays) {
            if (window.screen != display) continue;
            didShow = YES;
            for (NSValue *region in editorAndHistory) {
                NSCAssert(!NSIntersectsRect(window.frame, region.rectValue), @"All-screen playback also protects the history list");
            }
        }
        NSCAssert(didShow == shouldFit, @"Every display with enough room receives its own celebration");
    }
    [celebration stop];
    [mirror hidePanel];
    NSCAssert(!celebration.protectedWindowFrames().count, @"Hidden windows reserve no screen space");
    [NSUserDefaults.standardUserDefaults removeObjectForKey:[mirror frameDefaultsKey]];
    [NSUserDefaults.standardUserDefaults removeObjectForKey:[mirror screenDefaultsKey]];
    puts("Completion preserved the open editor, picker, caret and keyboard through playback and natural dismissal.");
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSArray *args = NSProcessInfo.processInfo.arguments;
        if ([args containsObject:@"--panel-ui-test"]) {
            [NSApplication sharedApplication];
            [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
            CheckCompactPanel();
            return 0;
        }
        if ([args containsObject:@"--partner-preview-test"]) {
            [NSApplication sharedApplication];
            [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
            [NSApp finishLaunching];
            return CheckSettingsPartnerPreview() ? 0 : 77;
        }
        if ([args containsObject:@"--domain-tests"]) {
            CheckLongMirrorViewport();
            CheckWaitingForeman();
            CheckCelebrationPlacement();
            CheckSnapshotRecovery();
            int status=RunNativeCoreTests(argc-1,argv+1); return status ?: RunMirrorDomainTests(NO);
        }
        if ([args containsObject:@"--celebration-art-test"]) {
            [NSApplication sharedApplication];
            CheckCelebrationPlacement();
            CheckCelebrationArtwork(NSProcessInfo.processInfo.environment[@"BUDDY_CELEBRATION_PROOF"]);
            return 0;
        }
        if ([args containsObject:@"--mirror-picker-test"]) {
            [NSApplication sharedApplication];
            // This fixture owns the key window, so run it before any other window tests.
            CheckUnconfirmedReturnRouting();
            CheckUnconfirmedLateAckWhileKeyWindow();
            CheckUnverifiedWriteWindowRouting();
            CheckMirrorPickerContinuity();
            CheckMirrorPickerIntent();
            return 0;
        }
        if ([args containsObject:@"--bench-history"]) return RunMirrorDomainTests(YES);

        if ([args containsObject:@"--mirror-style-proof"]) {
            [NSApplication sharedApplication];
            RenderMirrorStylePreviews(NSProcessInfo.processInfo.environment[@"BUDDY_MIRROR_QA_DIRECTORY"]);
            CheckMirrorTypingMotion(NSProcessInfo.processInfo.environment[@"BUDDY_MIRROR_QA_DIRECTORY"]);
            return 0;
        }

        // Legacy notify invocations are consumed by the shared event monitor.
        if (args.count > 1 && ![args[1] isEqual:@"--watch"] && ![args[1] isEqual:@"--preview"] && ![args[1] hasPrefix:@"-psn_"]) return 0;
        NSString *codexDirectory = [NSHomeDirectory() stringByAppendingPathComponent:@".codex"];
        [NSFileManager.defaultManager createDirectoryAtPath:codexDirectory withIntermediateDirectories:YES attributes:nil error:NULL];
        int lock = open([[codexDirectory stringByAppendingPathComponent:@"task-complete-popup-watch.lock"] fileSystemRepresentation], O_CREAT|O_RDWR,0600);
        if (![args containsObject:@"--preview"] && (lock < 0 || flock(lock,LOCK_EX|LOCK_NB) != 0)) return 0;
        [NSApplication sharedApplication];
        PanelController *controller = [PanelController new];
        controller.preview = args.count > 1 && [args[1] isEqual:@"--preview"];
        controller.launchedInteractively = !controller.preview && ![args containsObject:@"--watch"];
        NSApp.delegate = controller;
        if (controller.preview) {
            [NSFileManager.defaultManager createDirectoryAtPath:DataDirectory() withIntermediateDirectories:YES attributes:nil error:NULL];
            if ([args containsObject:@"--quit-ui-test"]) {
                [[NSNotificationCenter defaultCenter] addObserverForName:NSApplicationDidFinishLaunchingNotification
                    object:NSApp queue:nil usingBlock:^(NSNotification *notification) {
                        dispatch_async(dispatch_get_main_queue(), ^{
                            NSMenuItem *quit = [controller statusMenu].itemArray.lastObject;
                            if (![NSApp sendAction:quit.action to:quit.target from:quit]) exit(1);
                        });
                    }];
                [NSApp run];
                return 1;
            }
            [controller applicationDidFinishLaunching:[NSNotification notificationWithName:NSApplicationDidFinishLaunchingNotification object:NSApp]];
            if ([args containsObject:@"--mirror-celebration-test"]) {
                CheckCelebrationWhileEditing(controller);
                return 0;
            }
            controller.collapsed = NO;
            controller.tasks = @[
                @{@"id":@"preview-input",@"turn":@"one",@"status":@"waiting",@"title":@"确认运营平台销售功能清单",@"project":@"Tuntas SmartBiz",@"detail":@"需要确认功能范围，请打开聊天选择。"},
                @{@"id":@"preview-running",@"turn":@"two",@"status":@"running",@"title":@"优化全局任务浮窗",@"project":@"Codex任务管理器",@"detail":@"正在整合任务状态与紧凑提醒。"},
                @{@"id":@"preview-done",@"turn":@"three",@"status":@"completed",@"title":@"更新移动端页面",@"project":@"Tuntas Mobile",@"detail":@"页面更新已完成，等待你确认。"}
            ];
            if ([args containsObject:@"--current"]) controller.tasks = ReadJSON(@"snapshot.json")[@"tasks"] ?: @[];
            if ([args containsObject:@"--history"]) {
                controller.history = ReadJSON(@"snapshot.json")[@"history"] ?: @[];
                controller.showingHistory = YES;
            }
            if ([args containsObject:@"--collapsed"]) controller.collapsed = YES;
            if ([args containsObject:@"--empty"]) controller.tasks = @[];
            NSUInteger mascotArgument = [args indexOfObject:@"--mascot"];
            if (mascotArgument != NSNotFound && mascotArgument+1 < args.count)
                controller.celebration.settings[@"mascotID"] = MascotDefinition(args[mascotArgument+1])[@"id"];
            [controller rebuild];
            if ([args containsObject:@"--mascot-sheet"] || [args containsObject:@"--settings-preview"]) {
                NSView *view;
                if ([args containsObject:@"--mascot-sheet"]) view = [[MascotGalleryView alloc] initWithFrame:NSMakeRect(0,0,900,620)];
                else {
                    [controller.celebration buildSettings];
                    [controller addMainPanelActions];
                    [controller updateFloatingVisibilityButton];
                    [controller.celebration.settingsWindow display];
                    view = controller.celebration.settingsWindow.contentView;
                }
                NSBitmapImageRep *rep = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
                [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
                [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:args[2] atomically:YES];
                return 0;
            }
            if ([args containsObject:@"--history-ui-test"]) {
                NSMutableArray *history = [NSMutableArray array];
                for (NSInteger index = 0; index < 25; index++)
                    [history addObject:@{@"id":[NSString stringWithFormat:@"history-%ld",(long)index],@"turn":@"old",@"status":@"completed",@"title":[NSString stringWithFormat:@"历史对话 %ld",(long)index+1],@"updated":@(1794960000-index)}];
                controller.history = history;
                TaskButton *tab = [TaskButton new]; tab.tag = 1;
                [controller selectList:tab];
                NSScrollView *(^list)(void) = ^{
                    for (NSView *view in controller.panel.contentView.subviews)
                        if ([view isKindOfClass:NSScrollView.class]) return (NSScrollView *)view;
                    return (NSScrollView *)nil;
                };
                MascotAvatarView *avatar = nil;
                NSMutableArray *tabs = [NSMutableArray array];
                NSTextField *name = nil;
                NSString *expectedName = MascotDefinition(controller.celebration.settings[@"mascotID"])[@"name"];
                for (NSView *view in controller.panel.contentView.subviews) {
                    if ([view isKindOfClass:NSTextField.class] && [((NSTextField *)view).stringValue isEqual:expectedName]) name = (NSTextField *)view;
                    if ([view isKindOfClass:MascotAvatarView.class]) avatar = (MascotAvatarView *)view;
                    if ([view isKindOfClass:TaskButton.class] && [@[@"当前",@"历史"] containsObject:((TaskButton *)view).title]) [tabs addObject:view];
                }
                NSCAssert(avatar && name && !name.hidden && tabs.count == 2, @"Header shows the cat, its full name and two short tab labels");
                NSCAssert(NSMinX(name.frame) > NSMaxX(avatar.frame), @"The cat name appears next to the avatar");
                for (NSView *button in tabs)
                    NSCAssert(NSMinX(button.frame) > NSMaxX(name.frame) && fabs(NSMidY(button.frame)-NSMidY(avatar.frame)) < 1, @"Tabs sit to the right of the cat name on the same line");
                NSCAssert(controller.panel.frame.size.height == 308, @"History shows eight rows plus the header and search bar");
                NSCAssert(controller.showingHistory && !controller.collapsed && list().documentView.subviews.count == 11, @"History defaults to ten rows plus load more");
                controller.historyQuery = @"历史对话 25"; [controller rebuild];
                NSCAssert(list().documentView.subviews.count == 1, @"History search must filter matching entries");
                controller.historyQuery = @""; [controller rebuild];
                [controller loadMoreHistory:nil];
                NSCAssert(list().documentView.subviews.count == 21, @"Load more adds ten rows");
                [controller loadMoreHistory:nil];
                NSCAssert(list().documentView.subviews.count == 25, @"Last page hides load more");
                TaskButton *open = nil;
                for (NSView *view in list().documentView.subviews.firstObject.subviews)
                    if ([view isKindOfClass:TaskButton.class]) open = (TaskButton *)view;
                [open performClick:nil];
                NSCAssert(controller.history.count == 25, @"Opening history retains the conversation");
                controller.tasks = @[];
                [controller selectList:tab];
                NSCAssert(!controller.collapsed && list().documentView.subviews.count == 11, @"History remains available without active tasks and resets to ten");
                controller.history = @[]; [controller rebuild];
                NSCAssert(!controller.collapsed && !list(), @"Empty history displays an expanded empty state");
                puts("History UI passed: default ten, pagination, navigation, reset and empty state");
                return 0;
            }
            if ([args containsObject:@"--mascot-ui-test"]) {
                CelebrationController *owner = controller.celebration;
                [owner buildSettings];
                NSMutableSet *identifiers = [NSMutableSet set], *artwork = [NSMutableSet set];
                NSArray<NSDictionary *> *builtInRoles = [MascotCatalog() arrayByAddingObjectsFromArray:PresetAvatarCatalog()];
                for (NSDictionary *role in builtInRoles) {
                    [identifiers addObject:role[@"id"]];
                    NSCAssert([role[@"name"] length] && [role[@"description"] length], @"Every role must have a name and personality");
                    MascotChoiceButton *choice = nil;
                    for (NSView *view in owner.settingsWindow.contentView.subviews)
                        if ([view isKindOfClass:MascotChoiceButton.class] && [((MascotChoiceButton *)view).mascotID isEqual:role[@"id"]]) choice = (MascotChoiceButton *)view;
                    NSCAssert(choice, @"Every role must have a selectable card");
                    [choice performClick:nil];
                    CelebrationController *restored = [[CelebrationController alloc] initWithDirectory:DataDirectory()];
                    NSCAssert([restored.settings[@"mascotID"] isEqual:role[@"id"]] && [owner.previewView.mascotID isEqual:role[@"id"]], @"Selection must persist and update the preview immediately");
                    NSInteger selected = 0;
                    for (NSView *view in owner.settingsWindow.contentView.subviews) if ([view isKindOfClass:MascotChoiceButton.class] && ((MascotChoiceButton *)view).chosen) selected++;
                    NSCAssert(selected == 1, @"Exactly one role must be selected");
                    NSCAssert([controller.statusItem.button.toolTip containsString:role[@"name"]] && controller.statusItem.button.image, @"Menu bar identity must follow selection");
                    NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:128 pixelsHigh:128 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
                    [NSGraphicsContext saveGraphicsState]; NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap];
                    DrawMascot(role[@"id"],NSMakeRect(0,0,128,128),@"idle"); [NSGraphicsContext restoreGraphicsState];
                    NSData *png = [bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
                    NSCAssert(png.length > 200, @"Rendered mascot/avatar PNG must be non-empty");
                    [artwork addObject:png];
                }
                NSCAssert(identifiers.count == 13 && artwork.count == 13, @"All 13 built-in mascots and cutout avatars must have distinct identifiers and artwork");

                // Test custom avatar import + automatic solid-background removal + persistence + clear
                NSString *syntheticSrc = [DataDirectory() stringByAppendingPathComponent:@"synthetic-upload.png"];
                NSBitmapImageRep *srcRep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:128 pixelsHigh:128 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
                [NSGraphicsContext saveGraphicsState];
                NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:srcRep];
                [NSColor.blackColor setFill];
                NSRectFill(NSMakeRect(0, 0, 128, 128));
                [[NSColor colorWithSRGBRed:0.95 green:0.55 blue:0.20 alpha:1.0] setFill];
                [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(24, 24, 80, 80)] fill];
                [NSGraphicsContext restoreGraphicsState];
                [[srcRep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:syntheticSrc atomically:YES];

                NSCAssert([owner importCustomAvatarAtURL:[NSURL fileURLWithPath:syntheticSrc]], @"Custom avatar import must succeed");
                NSCAssert(MascotHasCustomAvatar() && [owner.settings[@"mascotID"] isEqual:@"custom"], @"Importing custom avatar must activate custom mascotID");
                CelebrationController *restoredCustom = [[CelebrationController alloc] initWithDirectory:DataDirectory()];
                NSCAssert([restoredCustom.settings[@"mascotID"] isEqual:@"custom"], @"Custom avatar selection must persist across reload");
                NSBitmapImageRep *cutRep = [NSBitmapImageRep imageRepWithData:[NSData dataWithContentsOfFile:[DataDirectory() stringByAppendingPathComponent:@"custom-avatar.png"]]];
                NSCAssert(cutRep && [cutRep colorAtX:0 y:0].alphaComponent < 0.05 && [cutRep colorAtX:cutRep.pixelsWide/2 y:cutRep.pixelsHigh/2].alphaComponent > 0.9,
                          @"Automatic background removal must strip black exterior corners while preserving centered subject");
                [owner clearCustomAvatar:nil];
                NSCAssert(!MascotHasCustomAvatar() && [owner.settings[@"mascotID"] isEqual:@"foreman"], @"Clearing custom avatar must fall back cleanly to foreman");

                controller.collapsed = YES; [controller rebuild];
                NSCAssert(controller.panel.frame.size.width == 168 && controller.panel.frame.size.height == 32, @"Identity changes preserve the active capsule geometry");
                puts("Mascots passed: 13 built-in designs, custom upload with auto background removal, persistence, menu and preview updates, and compact layout");
                return 0;
            }
            if ([args containsObject:@"--integration-ui-test"]) {
                NSString *uuid = @"01234567-89ab-cdef-0123-456789abcdef";
                NSString *antigravityTask = [@"antigravity:" stringByAppendingString:uuid.uppercaseString];
                NSCAssert([AntigravityConversationID(antigravityTask) isEqual:uuid] && !AntigravityConversationID(@"antigravity:malformed"), @"Antigravity must use the canonical conversation UUID from existing task records");
                NSString *path = [@"/c/" stringByAppendingString:uuid];
                NSURL *localConversation = [NSURL URLWithString:[@"https://127.0.0.1:50000" stringByAppendingFormat:@"%@?project=sample",path]];
                NSURL *externalConversation = [NSURL URLWithString:[@"https://example.com:50000" stringByAppendingString:path]];
                NSCAssert(AntigravityMatchesConversationURL(localConversation,uuid) &&
                    !AntigravityMatchesConversationURL(externalConversation,uuid) &&
                    !AntigravityMatchesConversationURL(localConversation,@"01234567-89ab-cdef-0123-456789abcdff"),
                    @"Acknowledge only a local Antigravity view displaying the exact target conversation");
                // Failed Antigravity navigation or missing AX permission must preserve reminders instead of dismissing.
                NSDictionary *agDoneTask = @{@"id":antigravityTask,@"provider":@"antigravity",@"source":@"Antigravity",@"turn":@"ag-turn-1",@"status":@"completed",@"title":@"反重力任务",@"navigation":@"application",@"app":@"Antigravity"};
                controller.tasks = @[agDoneTask];
                controller.collapsed = NO;
                [controller rebuild];
                [controller handleAntigravityNavigationResult:NO task:agDoneTask row:nil needsPermission:YES];
                NSCAssert(controller.tasks.count == 1 && !controller.removingTasks.count && !ReadJSON(@"dismissed.json")[antigravityTask] &&
                    controller.antigravityNeedsPermission && controller.antigravityNotice.length > 0,
                    @"Antigravity navigation failure must keep the reminder undismissed when exact navigation did not succeed");
                [controller handleAntigravityNavigationResult:YES task:agDoneTask row:nil needsPermission:NO];
                NSCAssert([controller.removingTasks containsObject:antigravityTask], @"Verified Antigravity navigation must dismiss the reminder");
                [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.3]];
                NSCAssert(!controller.tasks.count && [ReadJSON(@"dismissed.json")[antigravityTask] isEqual:DismissalKey(agDoneTask)],
                    @"Verified Antigravity navigation must persist dismissal for that turn");
                NSCAssert(!controller.antigravityNotice && !controller.antigravityNoticeTimer, @"Success clears pending navigation hints");
                for (NSString *provider in @[@"claude",@"cursor",@"copilot",@"antigravity",@"gemini",@"windsurf",@"opencode",@"trae",@"codebuddy",@"qoder",@"qwencode",@"qianwen",@"deepseek",@"minimax",@"kimi"]) {
                    for (NSString *status in @[@"running",@"waiting",@"completed"]) {
                        NSString *taskID = [NSString stringWithFormat:@"%@:test-%@",provider,status];
                        NSDictionary *task = @{@"id":taskID,@"provider":provider,@"source":provider,@"turn":@"round",@"status":status,@"title":@"其他软件任务",@"navigation":@"application",@"app":@"Test"};
                        controller.tasks = @[task];
                        controller.collapsed = NO;
                        [controller rebuild];
                        TaskButton *button = [TaskButton new]; button.threadID = taskID;
                        [controller openTask:button];
                        if ([status isEqual:@"running"]) {
                            NSCAssert(controller.tasks.count == 1 && !controller.removingTasks.count && !ReadJSON(@"dismissed.json")[taskID], @"Opening a running app task must retain it");
                        } else {
                            NSCAssert([controller.removingTasks containsObject:taskID], @"Successful app navigation must animate reminder removal");
                            [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.3]];
                            NSCAssert(!controller.tasks.count && [ReadJSON(@"dismissed.json")[taskID] isEqual:DismissalKey(task)], @"App navigation must persist a per-turn acknowledgement");
                            PanelController *restored = [PanelController new];
                            restored.dismissed = [ReadJSON(@"dismissed.json") mutableCopy];
                            restored.removingTasks = [NSMutableSet set];
                            NSDictionary *snapshot = @{@"tasks":@[task]};
                            [[NSJSONSerialization dataWithJSONObject:snapshot options:0 error:NULL] writeToFile:[DataDirectory() stringByAppendingPathComponent:@"snapshot.json"] atomically:YES];
                            [restored refresh];
                            NSCAssert(!restored.tasks.count, @"A stale snapshot after restart must not restore an acknowledged reminder");
                        }
                    }
                }
                NSDictionary *pending = @{@"id":@"launch:test",@"turn":@"one",@"status":@"completed",@"title":@"打开失败重试"};
                controller.tasks = @[pending];
                [controller.openingTasks addObject:pending[@"id"]];
                [controller finishOpeningTask:pending row:nil opened:NO];
                NSCAssert(controller.tasks.count == 1 && !controller.removingTasks.count && !controller.openingTasks.count && !ReadJSON(@"dismissed.json")[pending[@"id"]], @"Failed launches must retain the reminder and permit retry");
                NSDictionary *nextTurn = @{@"id":@"launch:test",@"turn":@"two",@"status":@"completed",@"title":@"后续任务"};
                controller.tasks = @[nextTurn];
                [controller finishOpeningTask:pending row:nil opened:YES];
                NSCAssert(controller.tasks.count == 1 && !controller.removingTasks.count && !ReadJSON(@"dismissed.json")[pending[@"id"]], @"A delayed launch callback must not acknowledge a newer turn");
                NSMenuItem *read = [NSMenuItem new]; read.representedObject = pending[@"id"];
                [controller markTaskRead:read];
                [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.3]];
                NSCAssert(!controller.tasks.count && [ReadJSON(@"dismissed.json")[pending[@"id"]] isEqual:@"two:completed"], @"Explicit mark-read must still persist");
                puts("Multi-client UI passed: 15 app sources, navigation acknowledgement, running retention, restart filtering, failed launch retry, late callbacks and manual read state");
                return 0;
            }
            if ([args containsObject:@"--integrations-preview"]) {
                controller.integrationsWindow = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,720,650) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
                [controller updateIntegrations];
                [controller.integrationsWindow display];
                NSView *view = controller.integrationsWindow.contentView;
                NSBitmapImageRep *rep = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
                [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
                [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:args[2] atomically:YES];
                return 0;
            }
            if ([args containsObject:@"--celebration-preview"]) {
                CelebrationView *art = [[CelebrationView alloc] initWithFrame:NSMakeRect(0,0,600,460)];
                art.duration = 4; art.startTime = CACurrentMediaTime()-1.0; art.intensity = 0.8;
                art.style = CelebrationPlaybackStyle([controller.celebration.settings[@"style"] integerValue], CelebrationRandomStyle);
                art.mascotID = controller.celebration.settings[@"mascotID"];
                NSUInteger styleArgument = [args indexOfObject:@"--style"];
                if (styleArgument != NSNotFound && styleArgument+1 < args.count) art.style = [args[styleArgument+1] integerValue];
                art.message = CelebrationRandomMessage(nil);
                NSUInteger messageArgument = [args indexOfObject:@"--message-index"];
                if (messageArgument != NSNotFound && messageArgument+1 < args.count)
                    art.message = CelebrationMessages()[(NSUInteger)[args[messageArgument+1] integerValue]%CelebrationMessages().count];
                art.reducedMotion = [args containsObject:@"--reduced-motion"];
                if ([args containsObject:@"--cool"] || [args containsObject:@"--warm"]) art.palette = 1;
                BOOL global = [args containsObject:@"--global"];
                NSSize canvasSize = global ? NSMakeSize(1200,800) : art.bounds.size;
                NSRect canvasBounds = NSMakeRect(0,0,canvasSize.width,canvasSize.height);
                NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:canvasSize.width pixelsHigh:canvasSize.height bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
                [NSGraphicsContext saveGraphicsState];
                NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap];
                [[NSColor colorWithCalibratedRed:0.12 green:0.14 blue:0.18 alpha:1] setFill];
                NSRectFill(canvasBounds);
                if ([args containsObject:@"--busy-background"]) {
                    [[NSColor colorWithWhite:0.96 alpha:1] setFill]; NSRectFill(canvasBounds);
                    NSDictionary *textAttributes = @{NSFontAttributeName:[NSFont systemFontOfSize:16], NSForegroundColorAttributeName:NSColor.blackColor};
                    for (NSInteger row=0;row<25;row++)
                        [@"背景文档  项目进度  正在处理的内容  1234567890  Background document" drawAtPoint:NSMakePoint(180,row*32) withAttributes:textAttributes];
                }
                CGContextRef previewContext = NSGraphicsContext.currentContext.CGContext;
                CGContextBeginTransparencyLayer(previewContext,NULL);
                if (global) {
                    NSRect overlayFrame = CelebrationOverlayFrame(canvasBounds);
                    NSAffineTransform *placement = [NSAffineTransform transform];
                    [placement translateXBy:NSMinX(overlayFrame) yBy:NSMinY(overlayFrame)];
                    [placement scaleXBy:NSWidth(overlayFrame)/NSWidth(art.bounds) yBy:NSHeight(overlayFrame)/NSHeight(art.bounds)];
                    [placement concat];
                }
                [art drawRect:art.bounds];
                CGContextEndTransparencyLayer(previewContext);
                [NSGraphicsContext restoreGraphicsState];
                [[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:args[2] atomically:YES];
                return 0;
            }
            if ([args containsObject:@"--input-mirror-ui-test"]) {
                // 1. Default OFF
                NSCAssert(![controller.celebration.settings[@"inputMirrorEnabled"] boolValue], @"Input mirror must be disabled by default");
                NSCAssert(!controller.inputMirror.enabled && !controller.inputMirror.visible, @"Input mirror must start inactive and hidden");

                // 2. Supported AI app allowlist, password exclusion & editable input classification
                NSCAssert(InputMirrorIsSupportedAIApp(@"com.google.antigravity", @"Antigravity"), @"Antigravity must be supported");
                NSCAssert(InputMirrorIsSupportedAIApp(@"com.openai.codex", @"Codex"), @"Codex must be supported");
                NSCAssert(InputMirrorIsSupportedAIApp(@"com.todesktop.230313mzl4w4u92", @"Cursor"), @"Cursor must be supported");
                NSCAssert(InputMirrorIsSupportedAIApp(@"com.alibaba.tongyi", @"千问"), @"Qianwen must be supported");
                NSCAssert(!InputMirrorIsSupportedAIApp(@"com.apple.Safari", @"Safari"), @"Non-AI browser Safari must be ignored");
                NSCAssert(!InputMirrorIsSupportedAIApp(@"com.tencent.xinWeChat", @"WeChat"), @"Non-AI app WeChat must be ignored");
                NSCAssert(!InputMirrorIsSupportedAIApp(@"com.apple.finder", @"Finder"), @"Non-AI app Finder must be ignored");
                NSCAssert(InputMirrorIsPlaceholderText(@"和 Codex 一起工作", nil, nil, nil, NSMakeRange(0, 0)), @"Codex placeholder must be filtered out when empty");
                NSCAssert(InputMirrorIsPlaceholderText(@"Ask anything...", nil, @"Ask anything…", nil, NSMakeRange(0, 0)), @"Description-matching placeholder must be filtered out");
                NSCAssert(!InputMirrorIsPlaceholderText(@"和 Codex 一起工作，帮我写测试", nil, nil, nil, NSMakeRange(14, 0)), @"Real user text must never be filtered out");
                NSCAssert(InputMirrorIsSecureMetadata(@"AXSecureTextField", nil, nil, NO), @"AXSecureTextField role must be excluded");
                NSCAssert(InputMirrorIsSecureMetadata(@"AXTextField", @"AXSecureTextField", nil, NO), @"AXSecureTextField subrole must be excluded");
                NSCAssert(InputMirrorIsSecureMetadata(@"AXTextField", nil, @"secure text field", NO), @"Secure role description must be excluded");
                NSCAssert(InputMirrorIsSecureMetadata(@"AXTextField", nil, nil, YES), @"Protected field must be excluded");
                NSCAssert(!InputMirrorIsEditableMetadata(@"AXTextField", @"AXSecureTextField", nil, NO, YES, YES, YES), @"Secure text field must never be mirrored");
                NSCAssert(InputMirrorIsEditableMetadata(@"AXTextField", nil, nil, NO, NO, YES, YES), @"Standard AXTextField must be mirrored");
                NSCAssert(InputMirrorIsEditableMetadata(@"AXTextArea", nil, nil, NO, NO, YES, YES), @"Standard AXTextArea must be mirrored");
                NSCAssert(InputMirrorIsEditableMetadata(@"AXGroup", nil, nil, NO, YES, NO, YES), @"Editable contenteditable AXGroup must be mirrored");
                NSCAssert(!InputMirrorIsEditableMetadata(@"AXButton", nil, nil, NO, NO, NO, NO), @"Non-editable AXButton must not be mirrored");

                // 3. Control panel toggle & persistence
                [controller showMainPanel:nil];
                NSCAssert(controller.celebration.inputMirrorCheckbox != nil, @"Main panel must show input mirror checkbox");
                NSCAssert(controller.celebration.inputMirrorCheckbox.state == NSControlStateValueOff, @"Checkbox must start unchecked");
                controller.celebration.inputMirrorCheckbox.state = NSControlStateValueOn;
                [controller.celebration changeSetting:controller.celebration.inputMirrorCheckbox];
                NSCAssert(controller.inputMirror.enabled, @"Enabling checkbox must enable input mirror");
                CelebrationController *reloaded = [[CelebrationController alloc] initWithDirectory:DataDirectory()];
                NSCAssert([reloaded.settings[@"inputMirrorEnabled"] boolValue], @"Input mirror enabled state must persist");

                // 4. Mirror display, rich list formatting, larger typography & direct interactivity
                controller.inputMirror.defaultsKeyPrefix = @"InputMirrorUITest";
                [controller.inputMirror resetSavedPosition];
                NSString *formattedSample = @"1. 有序列表一\n2. 有序列表二\n- 一级无序列表与 `代码`\n  ◦ 二级无序列表\n    ▪ 三级无序列表\n\t+ Tab 缩进二级\n\t\t* Tab 缩进三级";
                [controller.inputMirror updateMirroredText:formattedSample selection:NSMakeRange(3, 2) appName:@"Codex" appIcon:nil];
                [controller.inputMirror showPreviewSample];
                NSCAssert(controller.inputMirror.visible, @"Preview must display input mirror panel");
                NSCAssert(controller.inputMirror.panel.becomesKeyOnlyIfNeeded, @"Panel must only become key when user interacts with text view");
                NSCAssert(controller.inputMirror.textView.editable && controller.inputMirror.textView.selectable, @"Mirror text view must support direct deletion, newline and cursor movement without an Edit button");
                NSCAssert(controller.inputMirror.textView.font.pointSize == 15.0, @"Body font must be comfortable 15pt size");
                NSCAssert([InputMirrorSummaryText(@"第一行\n第二行") isEqualToString:@"7 字 · 2 行"], @"Summary must count characters and lines");
                NSAttributedString *rich = InputMirrorFormatAttributedText(formattedSample,
                                                                           [NSFont systemFontOfSize:17.0],
                                                                           NSColor.labelColor,
                                                                           NSColor.systemBlueColor,
                                                                           NSColor.secondaryLabelColor,
                                                                           NSColor.quaternaryLabelColor,
                                                                           NSMakeRange(0, 0),
                                                                           NO);
                NSCAssert([rich.string isEqualToString:formattedSample], @"Rich formatting must preserve exact string length and indices");
                NSParagraphStyle *olPara = [rich attribute:NSParagraphStyleAttributeName atIndex:0 effectiveRange:NULL];
                NSUInteger ul1Index = [formattedSample rangeOfString:@"- 一级"].location;
                NSUInteger ul2Index = [formattedSample rangeOfString:@"  ◦ 二级"].location;
                NSUInteger ul3Index = [formattedSample rangeOfString:@"    ▪ 三级"].location;
                NSUInteger tab2Index = [formattedSample rangeOfString:@"\t+ Tab"].location;
                NSUInteger tab3Index = [formattedSample rangeOfString:@"\t\t* Tab"].location;
                NSParagraphStyle *ul1Para = [rich attribute:NSParagraphStyleAttributeName atIndex:ul1Index effectiveRange:NULL];
                NSParagraphStyle *ul2Para = [rich attribute:NSParagraphStyleAttributeName atIndex:ul2Index effectiveRange:NULL];
                NSParagraphStyle *ul3Para = [rich attribute:NSParagraphStyleAttributeName atIndex:ul3Index effectiveRange:NULL];
                NSParagraphStyle *tab2Para = [rich attribute:NSParagraphStyleAttributeName atIndex:tab2Index effectiveRange:NULL];
                NSParagraphStyle *tab3Para = [rich attribute:NSParagraphStyleAttributeName atIndex:tab3Index effectiveRange:NULL];
                NSCAssert(olPara.headIndent > olPara.firstLineHeadIndent && ul1Para.headIndent > ul1Para.firstLineHeadIndent, @"Ordered and unordered lists must render with hanging indentation");
                NSCAssert(ul2Para.firstLineHeadIndent > ul1Para.firstLineHeadIndent && ul3Para.firstLineHeadIndent > ul2Para.firstLineHeadIndent, @"Nested unordered lists must progressively increase first-line indentation");
                NSCAssert(ul2Para.headIndent > ul1Para.headIndent && ul3Para.headIndent > ul2Para.headIndent, @"Nested unordered lists must progressively increase hanging indentation");
                NSCAssert(tab2Para.headIndent > ul1Para.headIndent && tab3Para.headIndent > tab2Para.headIndent, @"Tab-indented nested unordered lists must progressively increase hanging indentation");
                NSColor *ul1Color = [rich attribute:InputMirrorListBulletColorAttributeName atIndex:ul1Index effectiveRange:NULL];
                NSColor *ul2Color = [rich attribute:InputMirrorListBulletColorAttributeName atIndex:ul2Index + 2 effectiveRange:NULL];
                NSColor *ul3Color = [rich attribute:InputMirrorListBulletColorAttributeName atIndex:ul3Index + 4 effectiveRange:NULL];
                NSCAssert(ul1Color.alphaComponent > ul2Color.alphaComponent && ul2Color.alphaComponent > ul3Color.alphaComponent, @"Nested unordered list bullets must visually step down in emphasis by level");

                // 5. Cross-screen drag memory & unplug fallback
                NSRect customFrame = NSMakeRect(NSMinX(NSScreen.mainScreen.visibleFrame) + 90,
                                                NSMinY(NSScreen.mainScreen.visibleFrame) + 120,
                                                600, 216);
                [controller.inputMirror.panel setFrame:customFrame display:YES];
                [controller.inputMirror windowDidMove:[NSNotification notificationWithName:NSWindowDidMoveNotification object:controller.inputMirror.panel]];
                NSString *savedFrameStr = [NSUserDefaults.standardUserDefaults stringForKey:@"InputMirrorUITestFrame"];
                NSCAssert(savedFrameStr.length > 0 && NSEqualRects(NSRectFromString(savedFrameStr), customFrame), @"Moved frame must be persisted");
                NSRect offscreenSaved = NSMakeRect(-99999, -99999, 600, 216);
                NSRect recovered = InputMirrorRestoredFrame(offscreenSaved, 999999, NSScreen.screens, NSScreen.mainScreen);
                NSCAssert(NSIntersectsRect(NSScreen.mainScreen.visibleFrame, recovered), @"Disconnected screen frame must fall back to visible main screen");

                // 6. Direct Shift+Enter newline, Backspace deletion & Enter send-to-auto-close
                __block NSString *syncedText = nil;
                __block BOOL sentFlag = NO;
                controller.inputMirror.onSyncBack = ^(NSString *text, BOOL shouldSend) {
                    syncedText = text;
                    sentFlag = shouldSend;
                };
                [controller.inputMirror updateMirroredText:@"Hello!" selection:NSMakeRange(6, 0) appName:@"Codex" appIcon:nil];
                [controller.inputMirror.textView setSelectedRange:NSMakeRange(6, 0)];
                [controller.inputMirror.textView deleteBackward:nil];
                NSCAssert([controller.inputMirror.textView.string isEqualToString:@"Hello"], @"Direct deletion must work inside floating input");
                NSEvent *shiftReturn = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:NSEventModifierFlagShift timestamp:0 windowNumber:0 context:nil characters:@"\r" charactersIgnoringModifiers:@"\r" isARepeat:NO keyCode:36];
                [controller.inputMirror.textView keyDown:shiftReturn];
                NSCAssert([controller.inputMirror.textView.string isEqualToString:@"Hello\n"] && !sentFlag, @"Shift+Enter must insert newline without sending");
                NSEvent *plainReturn = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil characters:@"\r" charactersIgnoringModifiers:@"\r" isARepeat:NO keyCode:36];
                [controller.inputMirror.textView keyDown:plainReturn];
                NSCAssert(sentFlag && [syncedText isEqualToString:@"Hello\n"], @"Enter must sync text and trigger send");
                NSCAssert(!controller.inputMirror.visible, @"Mirror panel must automatically close after send");

                // 6b. Smart multi-level list editing (Shift+Enter continue/outdent/exit, Tab/Shift+Tab indent/outdent, Backspace outdent/exit)
                NSEvent *tabKey = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil characters:@"\t" charactersIgnoringModifiers:@"\t" isARepeat:NO keyCode:48];
                NSEvent *shiftTabKey = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:NSEventModifierFlagShift timestamp:0 windowNumber:0 context:nil characters:@"\x19" charactersIgnoringModifiers:@"\t" isARepeat:NO keyCode:48];
                NSEvent *deleteKey = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil characters:@"\x7f" charactersIgnoringModifiers:@"\x7f" isARepeat:NO keyCode:51];

                // Unordered list: continue -> Tab indent x2 -> Backspace outdent x2 -> exit list
                [controller.inputMirror updateMirroredText:@"- 第一项" selection:NSMakeRange(5, 0) appName:@"Codex" appIcon:nil];
                [controller.inputMirror.textView setSelectedRange:NSMakeRange(5, 0)];
                [controller.inputMirror.textView keyDown:shiftReturn];
                NSCAssert([controller.inputMirror.textView.string isEqualToString:@"- 第一项\n- "], @"Shift+Enter on unordered list must continue unordered list");
                [controller.inputMirror.textView keyDown:tabKey];
                NSCAssert([controller.inputMirror.textView.string isEqualToString:@"- 第一项\n  - "], @"Tab must indent to level-2 unordered list");
                [controller.inputMirror.textView keyDown:tabKey];
                NSCAssert([controller.inputMirror.textView.string isEqualToString:@"- 第一项\n    - "], @"Second Tab must indent to level-3 unordered list");
                [controller.inputMirror.textView keyDown:deleteKey];
                NSCAssert([controller.inputMirror.textView.string isEqualToString:@"- 第一项\n  - "], @"Backspace at level-3 prefix must outdent to level-2");
                [controller.inputMirror.textView keyDown:deleteKey];
                NSCAssert([controller.inputMirror.textView.string isEqualToString:@"- 第一项\n- "], @"Backspace at level-2 prefix must outdent to level-1");
                [controller.inputMirror.textView keyDown:deleteKey];
                NSCAssert([controller.inputMirror.textView.string isEqualToString:@"- 第一项\n"], @"Backspace at level-1 prefix must exit unordered list");

                // Unicode bullet cycling (• -> ◦ -> ▪) on Tab / Shift+Tab
                [controller.inputMirror updateMirroredText:@"• 主项" selection:NSMakeRange(4, 0) appName:@"Codex" appIcon:nil];
                [controller.inputMirror.textView setSelectedRange:NSMakeRange(4, 0)];
                [controller.inputMirror.textView keyDown:shiftReturn];
                NSCAssert([controller.inputMirror.textView.string isEqualToString:@"• 主项\n• "], @"Shift+Enter must preserve Unicode bullet");
                [controller.inputMirror.textView keyDown:tabKey];
                NSCAssert([controller.inputMirror.textView.string isEqualToString:@"• 主项\n  ◦ "], @"Tab on • must cycle to level-2 ◦");
                [controller.inputMirror.textView keyDown:tabKey];
                NSCAssert([controller.inputMirror.textView.string isEqualToString:@"• 主项\n    ▪ "], @"Second Tab on ◦ must cycle to level-3 ▪");
                [controller.inputMirror.textView keyDown:shiftTabKey];
                NSCAssert([controller.inputMirror.textView.string isEqualToString:@"• 主项\n  ◦ "], @"Shift+Tab on ▪ must outdent back to ◦");

                // Non-empty nested item Backspace at prefix boundary preserves item text while outdenting
                [controller.inputMirror updateMirroredText:@"  - 子项" selection:NSMakeRange(4, 0) appName:@"Codex" appIcon:nil];
                [controller.inputMirror.textView setSelectedRange:NSMakeRange(4, 0)];
                [controller.inputMirror.textView keyDown:deleteKey];
                NSCAssert([controller.inputMirror.textView.string isEqualToString:@"- 子项"] && controller.inputMirror.textView.selectedRange.location == 2, @"Backspace at nested prefix boundary must outdent while keeping text");
                [controller.inputMirror.textView keyDown:deleteKey];
                NSCAssert([controller.inputMirror.textView.string isEqualToString:@"子项"] && controller.inputMirror.textView.selectedRange.location == 0, @"Backspace at top-level prefix boundary must exit list while keeping text");

                // Empty nested item Shift+Enter outdents then exits
                [controller.inputMirror updateMirroredText:@"  - " selection:NSMakeRange(4, 0) appName:@"Codex" appIcon:nil];
                [controller.inputMirror.textView setSelectedRange:NSMakeRange(4, 0)];
                [controller.inputMirror.textView keyDown:shiftReturn];
                NSCAssert([controller.inputMirror.textView.string isEqualToString:@"- "], @"Shift+Enter on empty nested item must outdent");
                [controller.inputMirror.textView keyDown:shiftReturn];
                NSCAssert([controller.inputMirror.textView.string isEqualToString:@""], @"Shift+Enter on empty top-level item must exit list");

                // Ordered list & task list smart continuation + indent/outdent renumbering
                [controller.inputMirror updateMirroredText:@"1. 第一步" selection:NSMakeRange(6, 0) appName:@"Codex" appIcon:nil];
                [controller.inputMirror.textView setSelectedRange:NSMakeRange(6, 0)];
                [controller.inputMirror.textView keyDown:shiftReturn];
                NSCAssert([controller.inputMirror.textView.string isEqualToString:@"1. 第一步\n2. "], @"Shift+Enter on ordered list must auto-increment number");
                [controller.inputMirror.textView keyDown:tabKey];
                NSCAssert([controller.inputMirror.textView.string isEqualToString:@"1. 第一步\n  1. "], @"Tab on ordered list must start sub-list at 1.");
                [controller.inputMirror.textView keyDown:shiftTabKey];
                NSCAssert([controller.inputMirror.textView.string isEqualToString:@"1. 第一步\n2. "], @"Shift+Tab on ordered list must restore parent sequence number");

                [controller.inputMirror updateMirroredText:@"- [x] 已完成" selection:NSMakeRange(9, 0) appName:@"Codex" appIcon:nil];
                [controller.inputMirror.textView setSelectedRange:NSMakeRange(9, 0)];
                [controller.inputMirror.textView keyDown:shiftReturn];
                NSCAssert([controller.inputMirror.textView.string isEqualToString:@"- [x] 已完成\n- [ ] "], @"Shift+Enter on checked task item must create unchecked next task");

                // 7. Task jump suppression until next external mouse click
                [controller.inputMirror showPreviewSample];
                NSCAssert(controller.inputMirror.visible, @"Panel visible before task jump");
                [controller.inputMirror suppressAutoPopupUntilNextClick];
                NSCAssert(!controller.inputMirror.visible && controller.inputMirror.awaitingUserClickAfterJump, @"Task jump must hide mirror and suppress auto-popup until next click");
                [controller.inputMirror handleExternalMouseClick];
                NSCAssert(!controller.inputMirror.awaitingUserClickAfterJump, @"External mouse click must clear jump suppression");

                // 7b. IME placeholder hiding, auto-height growth clamp, Cmd+A select-all & 4 designer styles
                [controller.inputMirror updateMirroredText:@"" selection:NSMakeRange(0, 0) appName:@"Codex" appIcon:nil];
                NSCAssert(controller.inputMirror.textView.showingMirrorPlaceholder, @"Placeholder must show when empty");
                [controller.inputMirror.textView setMarkedText:@"nihao" selectedRange:NSMakeRange(5, 0) replacementRange:NSMakeRange(0, 0)];
                NSCAssert(!controller.inputMirror.textView.showingMirrorPlaceholder, @"Placeholder must hide immediately during Pinyin/IME composition");
                [controller.inputMirror.textView unmarkText];

                NSCAssert(InputMirrorTargetHeightForContentHeight(20) == 112.0, @"Short text must use compact min height");
                NSCAssert(InputMirrorTargetHeightForContentHeight(200) > 180.0 && InputMirrorTargetHeightForContentHeight(200) < 360.0, @"Multi-line text must grow height adaptively");
                NSCAssert(InputMirrorTargetHeightForContentHeight(900) == 360.0, @"Tall text must clamp to max height");

                [controller.inputMirror updateMirroredText:@"Select me all" selection:NSMakeRange(0, 0) appName:@"Codex" appIcon:nil];
                NSEvent *cmdA = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:NSEventModifierFlagCommand timestamp:0 windowNumber:0 context:nil characters:@"a" charactersIgnoringModifiers:@"a" isARepeat:NO keyCode:0];
                BOOL handledCmdA = [controller.inputMirror.textView performKeyEquivalent:cmdA];
                NSCAssert(handledCmdA && NSEqualRanges(controller.inputMirror.textView.selectedRange, NSMakeRange(0, 13)), @"Cmd+A must select all text in accessory app");

                NSCAssert(controller.celebration.inputMirrorStyleControl.numberOfItems == 5, @"All five mirror styles must be selectable");
                [controller.celebration.inputMirrorStyleControl selectItemWithTag:InputMirrorStyleKraft];
                [controller.celebration changeSetting:controller.celebration.inputMirrorStyleControl];
                NSCAssert(controller.inputMirror.style == InputMirrorStyleKraft, @"Style selector must update mirror style");
                CelebrationController *styleReloaded = [[CelebrationController alloc] initWithDirectory:DataDirectory()];
                NSCAssert([styleReloaded.settings[@"inputMirrorStyle"] integerValue] == InputMirrorStyleKraft, @"Selected input mirror style must persist");

                // 7c. Slash / dollar skill autocomplete & native menu handoff
                NSString *parsedQuery = nil;
                InputMirrorSkillTrigger trig1 = InputMirrorParseSkillTrigger(@"/git", NSMakeRange(4, 0), &parsedQuery);
                NSCAssert(trig1.active && trig1.triggerChar == '/' && NSEqualRanges(trig1.tokenRange, NSMakeRange(0, 4)) && [parsedQuery isEqualToString:@"git"], @"Leading /query must trigger skill picker");
                InputMirrorSkillTrigger trig2 = InputMirrorParseSkillTrigger(@"请用 /prd 帮我写", NSMakeRange(7, 0), &parsedQuery);
                NSCAssert(trig2.active && trig2.triggerChar == '/' && NSEqualRanges(trig2.tokenRange, NSMakeRange(3, 4)) && [parsedQuery isEqualToString:@"prd"], @"Mid-sentence /query after space must trigger skill picker");
                InputMirrorSkillTrigger trig3 = InputMirrorParseSkillTrigger(@"https://example.com", NSMakeRange(19, 0), &parsedQuery);
                NSCAssert(!trig3.active, @"URL must not trigger skill picker");
                InputMirrorSkillTrigger trig4 = InputMirrorParseSkillTrigger(@"/Users/yeah", NSMakeRange(11, 0), &parsedQuery);
                NSCAssert(!trig4.active, @"File path must not trigger skill picker");
                InputMirrorSkillTrigger trig5 = InputMirrorParseSkillTrigger(@"$m5", NSMakeRange(3, 0), &parsedQuery);
                NSCAssert(trig5.active && trig5.triggerChar == '$' && [parsedQuery isEqualToString:@"m5"], @"Dollar trigger must activate skill picker");

                // Temp directory SKILL.md scanning & fuzzy/Chinese filtering
                NSString *tmpSkillHome = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"im-skill-test-%d", getpid()]];
                NSString *tmpGitSkillDir = [tmpSkillHome stringByAppendingPathComponent:@".codex/skills/git-sync"];
                NSString *tmpSysSkillDir = [tmpSkillHome stringByAppendingPathComponent:@".codex/skills/.system/imagegen"];
                [NSFileManager.defaultManager createDirectoryAtPath:tmpGitSkillDir withIntermediateDirectories:YES attributes:nil error:nil];
                [NSFileManager.defaultManager createDirectoryAtPath:tmpSysSkillDir withIntermediateDirectories:YES attributes:nil error:nil];
                [@"---\nname: git-sync\ndescription: 同步 GitHub 仓库与分支\n---\nBody" writeToFile:[tmpGitSkillDir stringByAppendingPathComponent:@"SKILL.md"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
                [@"---\nname: \"imagegen\"\ndescription: \"Generate bitmap visuals\"\n---\n" writeToFile:[tmpSysSkillDir stringByAppendingPathComponent:@"SKILL.md"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
                NSArray<InputMirrorSkillItem *> *loadedSkills = InputMirrorLoadSkillsForApp(@"com.openai.codex", @"Codex", tmpSkillHome);
                NSCAssert(loadedSkills.count == 2, @"Must scan user and .system Codex skills");
                NSArray<InputMirrorSkillItem *> *fuzzyHits = InputMirrorFilterSkills(loadedSkills, @"gs");
                NSCAssert(fuzzyHits.count == 1 && [fuzzyHits.firstObject.name isEqualToString:@"git-sync"], @"Subsequence fuzzy match must find git-sync");
                NSArray<InputMirrorSkillItem *> *zhHits = InputMirrorFilterSkills(loadedSkills, @"仓库");
                NSCAssert(zhHits.count == 1 && [zhHits.firstObject.name isEqualToString:@"git-sync"], @"Chinese description search must match git-sync");
                [NSFileManager.defaultManager removeItemAtPath:tmpSkillHome error:nil];

                // Interactive popover selection, Esc dismissal & native handoff
                controller.inputMirror.overrideSkillsForTesting = loadedSkills;
                __block NSString *handoffCaptured = nil;
                controller.inputMirror.onNativeSlashHandoff = ^(NSString *text) {
                    handoffCaptured = text;
                };
                [controller.inputMirror showPreviewSample];
                [controller.inputMirror updateMirroredText:@"帮我 /git" selection:NSMakeRange(7, 0) appName:@"Codex" appIcon:nil];
                [controller.inputMirror textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:controller.inputMirror.textView]];
                NSCAssert(controller.inputMirror.skillMenuVisible, @"Typing /git must display skill picker popover");
                // Esc closes ONLY skill popover, not mirror panel
                NSEvent *escKey = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil characters:@"\x1b" charactersIgnoringModifiers:@"\x1b" isARepeat:NO keyCode:53];
                [controller.inputMirror.textView keyDown:escKey];
                NSCAssert(!controller.inputMirror.skillMenuVisible && controller.inputMirror.visible, @"Esc must close only skill menu while keeping input mirror open");

                // Re-trigger and confirm with Enter -> inserts "$git-sync "
                [controller.inputMirror updateMirroredText:@"帮我 /g" selection:NSMakeRange(5, 0) appName:@"Codex" appIcon:nil];
                [controller.inputMirror textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:controller.inputMirror.textView]];
                [controller.inputMirror.textView setSelectedRange:NSMakeRange(5, 0)];
                [controller.inputMirror.textView insertText:@"i" replacementRange:NSMakeRange(NSNotFound, 0)];
                NSCAssert(controller.inputMirror.skillMenuVisible, @"Typing /gi must open skill menu");
                [controller.inputMirror.textView keyDown:plainReturn];
                NSCAssert([controller.inputMirror.textView.string isEqualToString:@"帮我 $git-sync "], @"Enter on skill menu must replace /gi with $git-sync ");
                NSCAssert(!controller.inputMirror.skillMenuVisible && controller.inputMirror.visible, @"Confirming skill must close popover and keep panel open");

                // No matching candidate: close the picker and let Enter send the entire literal through the safe receiver.
                syncedText=nil;sentFlag=NO;handoffCaptured=nil;
                NSCAssert(controller.inputMirror.onSyncBack!=nil, @"Unmatched-command regression must use the safe test receiver");
                [controller.inputMirror updateMirroredText:@"/model" selection:NSMakeRange(6, 0) appName:@"Codex" appIcon:nil];
                [controller.inputMirror textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:controller.inputMirror.textView]];
                NSCAssert(!controller.inputMirror.skillMenuVisible, @"Unmatched /command must close the candidate picker");
                [controller.inputMirror.textView keyDown:plainReturn];
                if (!sentFlag) {
                    NSCAssert(controller.inputMirror.visible, @"Unmatched query must remain in the editor");
                    [controller.inputMirror.textView keyDown:escKey];
                    [controller.inputMirror.textView keyDown:plainReturn];
                }
                NSCAssert(sentFlag && [syncedText isEqualToString:@"/model"] && handoffCaptured==nil && !controller.inputMirror.visible, @"Enter on an unmatched command must send its full literal without native handoff");

                // Price like $100 must NOT open skill menu
                [controller.inputMirror showPreviewSample];
                [controller.inputMirror updateMirroredText:@"价格 $100" selection:NSMakeRange(7, 0) appName:@"Codex" appIcon:nil];
                [controller.inputMirror textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:controller.inputMirror.textView]];
                NSCAssert(!controller.inputMirror.skillMenuVisible, @"Unmatched $100 must not open skill popover");

                // Cmd+/ shortcut directly triggers native slash handoff with appended /
                handoffCaptured = nil;
                [controller.inputMirror updateMirroredText:@"请检查" selection:NSMakeRange(3, 0) appName:@"Codex" appIcon:nil];
                NSEvent *cmdSlash = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:NSEventModifierFlagCommand timestamp:0 windowNumber:0 context:nil characters:@"/" charactersIgnoringModifiers:@"/" isARepeat:NO keyCode:44];
                BOOL handledCmdSlash = [controller.inputMirror.textView performKeyEquivalent:cmdSlash];
                NSCAssert(handledCmdSlash && [handoffCaptured isEqualToString:@"请检查 /"], @"Cmd+/ must hand off to native slash menu with trailing /");
                controller.inputMirror.overrideSkillsForTesting = nil;
                controller.inputMirror.onNativeSlashHandoff = nil;

                // 7d. @ mention parsing, multi-app compatibility, workspace file discovery & native @ handoff
                InputMirrorSkillTrigger atTrig1 = InputMirrorParseSkillTrigger(@"@Input", NSMakeRange(6, 0), &parsedQuery);
                NSCAssert(atTrig1.active && atTrig1.triggerChar == '@' && NSEqualRanges(atTrig1.tokenRange, NSMakeRange(0, 6)) && [parsedQuery isEqualToString:@"Input"], @"Leading @query must trigger mention picker");
                InputMirrorSkillTrigger atTrig2 = InputMirrorParseSkillTrigger(@"帮我看看 @Sources/Input", NSMakeRange(19, 0), &parsedQuery);
                NSCAssert(atTrig2.active && atTrig2.triggerChar == '@' && NSEqualRanges(atTrig2.tokenRange, NSMakeRange(5, 14)) && [parsedQuery isEqualToString:@"Sources/Input"], @"@path/to/file with inner slash must trigger mention picker");
                InputMirrorSkillTrigger atTrig3 = InputMirrorParseSkillTrigger(@"帮我看看@Task", NSMakeRange(9, 0), &parsedQuery);
                NSCAssert(atTrig3.active && atTrig3.triggerChar == '@' && NSEqualRanges(atTrig3.tokenRange, NSMakeRange(4, 5)) && [parsedQuery isEqualToString:@"Task"], @"Chinese text followed directly by @query must trigger mention picker");
                InputMirrorSkillTrigger atTrigEmail = InputMirrorParseSkillTrigger(@"user@example.com", NSMakeRange(16, 0), &parsedQuery);
                NSCAssert(!atTrigEmail.active, @"Email address must not trigger @ mention picker");
                InputMirrorSkillTrigger atTrigEmail2 = InputMirrorParseSkillTrigger(@"foo.bar@test.io", NSMakeRange(15, 0), &parsedQuery);
                NSCAssert(!atTrigEmail2.active, @"Dotted email address must not trigger @ mention picker");

                // Multi-app built-in @ mentions & workspace file scanning
                NSString *tmpWsRoot = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"im-mention-ws-%d", getpid()]];
                NSString *tmpSrcDir = [tmpWsRoot stringByAppendingPathComponent:@"Sources"];
                [NSFileManager.defaultManager createDirectoryAtPath:tmpSrcDir withIntermediateDirectories:YES attributes:nil error:nil];
                [@"int main() { return 0; }\n" writeToFile:[tmpSrcDir stringByAppendingPathComponent:@"InputMirror.m"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
                [@"# Readme\n" writeToFile:[tmpWsRoot stringByAppendingPathComponent:@"README.md"] atomically:YES encoding:NSUTF8StringEncoding error:nil];

                NSArray<InputMirrorSkillItem *> *cursorMentions = InputMirrorLoadMentionsForApp(@"com.todesktop.230313mzl4w4u92", @"Cursor", tmpWsRoot);
                NSCAssert(InputMirrorFilterSkills(cursorMentions, @"Codebase").count >= 1, @"Cursor must provide built-in @Codebase mention");
                NSArray<InputMirrorSkillItem *> *fileHits = InputMirrorFilterSkills(cursorMentions, @"Input");
                NSCAssert(fileHits.count >= 1 && [fileHits.firstObject.name isEqualToString:@"Sources/InputMirror.m"] && [fileHits.firstObject.insertPrefix isEqualToString:@"@"], @"Basename prefix search must rank Sources/InputMirror.m first");

                NSArray<InputMirrorSkillItem *> *vscodeMentions = InputMirrorLoadMentionsForApp(@"com.microsoft.vscode", @"Visual Studio Code", tmpWsRoot);
                NSCAssert(InputMirrorFilterSkills(vscodeMentions, @"workspace").count >= 1, @"VS Code must provide built-in @workspace mention");
                NSArray<InputMirrorSkillItem *> *windsurfMentions = InputMirrorLoadMentionsForApp(@"com.exafunction.windsurf", @"Windsurf", tmpWsRoot);
                NSCAssert(InputMirrorFilterSkills(windsurfMentions, @"mcp").count >= 1, @"Windsurf must provide built-in @mcp mention");
                NSArray<InputMirrorSkillItem *> *traeMentions = InputMirrorLoadMentionsForApp(@"com.trae.app", @"TRAE", tmpWsRoot);
                NSCAssert(InputMirrorFilterSkills(traeMentions, @"Builder").count >= 1, @"TRAE must provide built-in @Builder mention");
                NSArray<InputMirrorSkillItem *> *codebuddyMentions = InputMirrorLoadMentionsForApp(@"com.tencent.codebuddy", @"CodeBuddy", tmpWsRoot);
                NSCAssert(InputMirrorFilterSkills(codebuddyMentions, @"codebase").count >= 1, @"CodeBuddy must provide built-in @codebase mention");
                NSArray<InputMirrorSkillItem *> *qoderMentions = InputMirrorLoadMentionsForApp(@"com.alibaba.qoder", @"Qoder", tmpWsRoot);
                NSCAssert(InputMirrorFilterSkills(qoderMentions, @"workspace").count >= 1, @"Qoder must provide built-in @workspace mention");
                NSArray<InputMirrorSkillItem *> *opencodeMentions = InputMirrorLoadMentionsForApp(@"ai.opencode.desktop", @"OpenCode", tmpWsRoot);
                NSCAssert(InputMirrorFilterSkills(opencodeMentions, @"explore").count >= 1, @"OpenCode must provide built-in @explore mention");
                NSArray<InputMirrorSkillItem *> *agMentions = InputMirrorLoadMentionsForApp(@"com.google.antigravity", @"Antigravity", tmpWsRoot);
                NSCAssert(InputMirrorFilterSkills(agMentions, @"README").count >= 1 && InputMirrorFilterSkills(agMentions, @"terminal").count >= 1, @"Antigravity must provide workspace files and @terminal mention without fake @Files text");
                NSArray<InputMirrorSkillItem *> *codexMentions = InputMirrorLoadMentionsForApp(@"com.openai.codex", @"Codex", tmpWsRoot);
                NSArray<InputMirrorSkillItem *> *codexImHits = InputMirrorFilterSkills(codexMentions, @"im");
                NSCAssert(codexImHits.count >= 1 && [codexImHits.firstObject.name isEqualToString:@"Sources/InputMirror.m"] && [codexImHits.firstObject.displayTitle isEqualToString:@"InputMirror.m"] && [codexImHits.firstObject.displayDetail isEqualToString:@"Sources/"], @"Codex @ mention must support camelCase acronym 'im' -> InputMirror.m with clean filename + directory detail");

                // Workspace root resolution from Codex global state & VSCode-style storage.json
                NSString *tmpResolverHome = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"im-ws-resolve-%d", getpid()]];
                NSString *tmpCodexDir = [tmpResolverHome stringByAppendingPathComponent:@".codex"];
                NSString *tmpCursorStorageDir = [tmpResolverHome stringByAppendingPathComponent:@"Library/Application Support/Cursor/User/globalStorage"];
                [NSFileManager.defaultManager createDirectoryAtPath:tmpCodexDir withIntermediateDirectories:YES attributes:nil error:nil];
                [NSFileManager.defaultManager createDirectoryAtPath:tmpCursorStorageDir withIntermediateDirectories:YES attributes:nil error:nil];
                NSDictionary *codexState = @{
                    @"electron-owner-value:selected-project:test": @{ @"type": @"local", @"projectId": @"proj-1" },
                    @"local-projects": @{ @"proj-1": @{ @"id": @"proj-1", @"rootPaths": @[tmpWsRoot] } }
                };
                NSData *codexStateData = [NSJSONSerialization dataWithJSONObject:codexState options:0 error:nil];
                [codexStateData writeToFile:[tmpCodexDir stringByAppendingPathComponent:@".codex-global-state.json"] atomically:YES];
                NSDictionary *cursorStorage = @{
                    @"windowsState": @{ @"lastActiveWindow": @{ @"folder": [NSURL fileURLWithPath:tmpWsRoot].absoluteString } }
                };
                NSData *cursorStorageData = [NSJSONSerialization dataWithJSONObject:cursorStorage options:0 error:nil];
                [cursorStorageData writeToFile:[tmpCursorStorageDir stringByAppendingPathComponent:@"storage.json"] atomically:YES];
                NSString *resolvedCodexWs = InputMirrorResolveWorkspaceRootForApp(@"com.openai.codex", @"Codex", tmpResolverHome);
                NSString *resolvedCursorWs = InputMirrorResolveWorkspaceRootForApp(@"com.todesktop.230313mzl4w4u92", @"Cursor", tmpResolverHome);
                NSCAssert([resolvedCodexWs isEqualToString:tmpWsRoot], @"Must resolve Codex active workspace root from .codex-global-state.json");
                NSCAssert([resolvedCursorWs isEqualToString:tmpWsRoot], @"Must resolve Cursor active workspace root from storage.json");

                // Also verify live .codex-global-state.sqlite takes priority over stale .codex-global-state.json
                NSString *tmpLiveWsRoot = [tmpResolverHome stringByAppendingPathComponent:@"live-codex-ws"];
                [NSFileManager.defaultManager createDirectoryAtPath:tmpLiveWsRoot withIntermediateDirectories:YES attributes:nil error:nil];
                NSString *sqliteStatePath = [tmpCodexDir stringByAppendingPathComponent:@".codex-global-state.sqlite"];
                sqlite3 *testStateDB = NULL;
                if (sqlite3_open(sqliteStatePath.fileSystemRepresentation, &testStateDB) == SQLITE_OK && testStateDB) {
                    sqlite3_exec(testStateDB, "CREATE TABLE settings (scope TEXT NOT NULL, key TEXT NOT NULL, value TEXT NOT NULL, PRIMARY KEY (scope, key)) WITHOUT ROWID;", NULL, NULL, NULL);
                    NSString *selVal = @"{\"type\":\"local\",\"projectId\":\"live-proj\"}";
                    NSString *lpVal = [NSString stringWithFormat:@"{\"live-proj\":{\"id\":\"live-proj\",\"rootPaths\":[\"%@\"]}}", tmpLiveWsRoot];
                    NSString *insSql = [NSString stringWithFormat:@"INSERT INTO settings VALUES ('global','electron-owner-value:selected-project:u1','%@'),('global','local-projects','%@');", selVal, lpVal];
                    sqlite3_exec(testStateDB, insSql.UTF8String, NULL, NULL, NULL);
                    sqlite3_close(testStateDB);
                }
                NSString *resolvedLiveCodexWs = InputMirrorResolveWorkspaceRootForApp(@"com.openai.codex", @"ChatGPT", tmpResolverHome);
                NSCAssert([resolvedLiveCodexWs isEqualToString:tmpLiveWsRoot], @"Live .codex-global-state.sqlite must override stale .codex-global-state.json");
                [NSFileManager.defaultManager removeItemAtPath:tmpResolverHome error:nil];
                [NSFileManager.defaultManager removeItemAtPath:tmpWsRoot error:nil];

                CheckMirrorPickerContinuity();
                // Interactive @ selection, zero-match literal send and explicit Cmd+Shift+2 handoff
                controller.inputMirror.overrideMentionsForTesting = codexMentions;
                __block NSString *mentionHandoffCaptured = nil;
                controller.inputMirror.onNativeMentionHandoff = ^(NSString *text) {
                    mentionHandoffCaptured = text;
                };
                [controller.inputMirror showPreviewSample];
                [controller.inputMirror updateMirroredText:@"请检查 @Input" selection:NSMakeRange(10, 0) appName:@"Codex" appIcon:nil];
                [controller.inputMirror textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:controller.inputMirror.textView]];
                NSCAssert(controller.inputMirror.skillMenuVisible, @"Typing @Input must display mention picker popover");
                [controller.inputMirror.textView keyDown:plainReturn];
                NSCAssert([controller.inputMirror.textView.string isEqualToString:@"请检查 @Sources/InputMirror.m "], @"Enter on @ mention menu must replace @Input with @Sources/InputMirror.m ");
                NSCAssert(!controller.inputMirror.skillMenuVisible && controller.inputMirror.visible, @"Confirming @ mention must close popover and keep panel open");

                // Codex skill selection stays in the mirror; native binding happens on final submission.
                InputMirrorSkillItem *deferredSkill=InputMirrorSkillItem.new;
                deferredSkill.name=@"prod-rd";deferredSkill.displayTitle=@"产品研发";deferredSkill.searchKeywords=@"prd prod-rd 产品研发";
                deferredSkill.insertPrefix=@"$";deferredSkill.itemKind=InputMirrorItemKindSkill;deferredSkill.requiresNativeHandoff=YES;
                NSString *previousSkillBundle=controller.inputMirror.targetBundleID;
                controller.inputMirror.targetBundleID=@"com.openai.codex";
                controller.inputMirror.overrideMentionsForTesting=@[deferredSkill];mentionHandoffCaptured=nil;
                [controller.inputMirror updateMirroredText:@"@prd" selection:NSMakeRange(4,0) appName:@"Codex" appIcon:nil];
                [controller.inputMirror textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:controller.inputMirror.textView]];
                [controller.inputMirror.textView keyDown:plainReturn];
                NSCAssert(controller.inputMirror.visible && !controller.inputMirror.skillMenuVisible && mentionHandoffCaptured==nil, @"Choosing a Codex skill must keep the mirror open");
                NSCAssert([controller.inputMirror.textView.string isEqualToString:@"$prod-rd "] && [controller.inputMirror.confirmedChipSet containsObject:@"$prod-rd"], @"Selected skill must remain editable and retain its native binding token");
                NSCAssert([controller.inputMirror.confirmedChipAliases[@"$prod-rd"] containsObject:@"产品研发"], @"Skill display label must be retained for native readback validation");
                controller.inputMirror.overrideMentionsForTesting=codexMentions;
                controller.inputMirror.targetBundleID=previousSkillBundle;

                // An unmatched @query follows the same zero-candidate send path; it never hijacks Enter for a handoff.
                syncedText=nil;sentFlag=NO;mentionHandoffCaptured=nil;
                NSCAssert(controller.inputMirror.onSyncBack!=nil, @"Unmatched-mention regression must use the safe test receiver");
                [controller.inputMirror updateMirroredText:@"引用 @未命中项" selection:NSMakeRange(8, 0) appName:@"Antigravity" appIcon:nil];
                [controller.inputMirror textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:controller.inputMirror.textView]];
                NSCAssert(!controller.inputMirror.skillMenuVisible, @"Unmatched @query must close the candidate picker");
                [controller.inputMirror.textView keyDown:plainReturn];
                if (!sentFlag) {
                    NSCAssert(controller.inputMirror.visible, @"Unmatched query must remain in the editor");
                    [controller.inputMirror.textView keyDown:escKey];
                    [controller.inputMirror.textView keyDown:plainReturn];
                }
                NSCAssert(sentFlag && [syncedText isEqualToString:@"引用 @未命中项"] && mentionHandoffCaptured==nil && !controller.inputMirror.visible, @"Enter on an unmatched mention must send its full literal without native handoff");

                // Cmd+Shift+2 (Cmd+@) shortcut directly triggers native @ handoff with appended @
                mentionHandoffCaptured = nil;
                [controller.inputMirror showPreviewSample];
                [controller.inputMirror updateMirroredText:@"请检查" selection:NSMakeRange(3, 0) appName:@"Cursor" appIcon:nil];
                NSEvent *cmdAt = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:(NSEventModifierFlagCommand | NSEventModifierFlagShift) timestamp:0 windowNumber:0 context:nil characters:@"@" charactersIgnoringModifiers:@"2" isARepeat:NO keyCode:19];
                BOOL handledCmdAt = [controller.inputMirror.textView performKeyEquivalent:cmdAt];
                NSCAssert(handledCmdAt && [mentionHandoffCaptured isEqualToString:@"请检查 @"], @"Cmd+Shift+2 must hand off to native @ menu with trailing @");

                // Conversation @ mentions loaded from snapshot.json trigger native @ handoff on Enter
                NSString *tmpConvHome = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"im-conv-test-%d", getpid()]];
                NSString *tmpTaskMgrDir = [tmpConvHome stringByAppendingPathComponent:@".codex/task-manager"];
                [NSFileManager.defaultManager createDirectoryAtPath:tmpTaskMgrDir withIntermediateDirectories:YES attributes:nil error:nil];
                NSDictionary *snapPayload = @{
                    @"tasks": @[
                        @{ @"provider": @"antigravity", @"title": @"修复登录超时问题", @"project": @"Codex任务管理器", @"updated": @(2000.0) },
                        @{ @"provider": @"codex", @"title": @"Codex 独立会话", @"project": @"other", @"updated": @(3000.0) }
                    ],
                    @"history": @[
                        @{ @"provider": @"antigravity", @"title": @"优化输入镜像浮窗", @"project": @"Codex任务管理器", @"updated": @(1500.0) }
                    ]
                };
                NSData *snapData = [NSJSONSerialization dataWithJSONObject:snapPayload options:0 error:nil];
                [snapData writeToFile:[tmpTaskMgrDir stringByAppendingPathComponent:@"snapshot.json"] atomically:YES];
                // This fixture has its own snapshot; do not inherit the process-wide test data directory.
                NSArray<InputMirrorSkillItem *> *agConvs = IMLoadConversationMentions(@"com.google.antigravity", @"Antigravity", tmpConvHome, tmpTaskMgrDir);
                [NSFileManager.defaultManager removeItemAtPath:tmpConvHome error:nil];
                NSCAssert(agConvs.count == 2 && [agConvs.firstObject.name isEqualToString:@"修复登录超时问题"] && agConvs.firstObject.requiresNativeHandoff && [agConvs.firstObject.sourceLabel isEqualToString:@"对话"], @"Must load provider-filtered conversation mentions sorted by recency with requiresNativeHandoff");
                mentionHandoffCaptured = nil;
                controller.inputMirror.overrideMentionsForTesting = agConvs;
                [controller.inputMirror showPreviewSample];
                [controller.inputMirror updateMirroredText:@"请参考 @登录" selection:NSMakeRange(7, 0) appName:@"Antigravity" appIcon:nil];
                [controller.inputMirror textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:controller.inputMirror.textView]];
                NSCAssert(controller.inputMirror.skillMenuVisible, @"Typing @登录 must match conversation mention");
                [controller.inputMirror.textView keyDown:MirrorPickerKey(kVK_DownArrow, @"")];
                [controller.inputMirror.textView keyDown:plainReturn];
                NSCAssert([mentionHandoffCaptured isEqualToString:@"请参考 @修复登录超时问题"] && !controller.inputMirror.visible, @"Selecting a conversation mention must hand off @<title> to native @ picker");

                // Conversation title with spaces must extract a space-free native query token without appending duplicate @
                InputMirrorSkillItem *spacedConv = [[InputMirrorSkillItem alloc] init];
                spacedConv.name = @"App Mention Feature Compatibility";
                spacedConv.summary = @"对话 · Codex任务管理器 · 回车在原应用绑定";
                spacedConv.insertPrefix = @"@";
                spacedConv.sourceLabel = @"对话";
                spacedConv.itemKind = InputMirrorItemKindConversation;
                spacedConv.requiresNativeHandoff = YES;
                mentionHandoffCaptured = nil;
                controller.inputMirror.overrideMentionsForTesting = @[spacedConv];
                [controller.inputMirror showPreviewSample];
                [controller.inputMirror updateMirroredText:@"请参考 @Mention" selection:NSMakeRange(12, 0) appName:@"Antigravity" appIcon:nil];
                [controller.inputMirror textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:controller.inputMirror.textView]];
                NSCAssert(controller.inputMirror.skillMenuVisible, @"Typing @Mention must match spaced conversation title");
                [controller.inputMirror.textView keyDown:MirrorPickerKey(kVK_DownArrow, @"")];
                [controller.inputMirror.textView keyDown:plainReturn];
                NSCAssert([mentionHandoffCaptured isEqualToString:@"请参考 @Compatibility"] && !controller.inputMirror.visible, @"Spaced conversation title must hand off a single space-free query token without duplicate @");

                controller.inputMirror.overrideMentionsForTesting = nil;
                controller.inputMirror.overrideWorkspaceRootForTesting = nil;
                controller.inputMirror.onNativeMentionHandoff = nil;

                // 7d-extra. Deep Codex & Antigravity @ and / parity: official slash commands, ~/.agents/skills, category tabs, CJK auto-space, capsule chips, atomic chip backspace & structured native segment replay
                NSArray<InputMirrorSkillItem *> *codexSlashCmds = InputMirrorLoadSlashCommandsForApp(@"com.openai.codex", @"Codex");
                NSCAssert(codexSlashCmds.count >= 20 && [InputMirrorFilterSkills(codexSlashCmds, @"审查").firstObject.name isEqualToString:@"review"] && [InputMirrorFilterSkills(codexSlashCmds, @"压缩").firstObject.name isEqualToString:@"compact"], @"Codex must expose official slash commands with Chinese keyword search");
                NSArray<InputMirrorSkillItem *> *agSlashCmds = InputMirrorLoadSlashCommandsForApp(@"com.google.antigravity", @"Antigravity");
                NSCAssert(agSlashCmds.count >= 10 && [InputMirrorFilterSkills(agSlashCmds, @"规划").firstObject.name isEqualToString:@"plan"] && [InputMirrorFilterSkills(agSlashCmds, @"浏览器").firstObject.name isEqualToString:@"browser"], @"Antigravity must expose official slash commands with Chinese keyword search");

                // ~/.agents/skills & workspace .agent/workflows discovery + Chinese display_name (agents/openai.yaml & # H1)
                NSString *tmpAgentsHome = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"im-agents-home-%d", getpid()]];
                NSString *tmpProdSkillDir = [tmpAgentsHome stringByAppendingPathComponent:@".agents/skills/prod-rd"];
                NSString *tmpProdAgentsDir = [tmpProdSkillDir stringByAppendingPathComponent:@"agents"];
                NSString *tmpTuntasSkillDir = [tmpAgentsHome stringByAppendingPathComponent:@".gemini/config/skills/tuntas-testing"];
                NSString *tmpAgWfDir = [tmpAgentsHome stringByAppendingPathComponent:@"ws/.agent/workflows"];
                [NSFileManager.defaultManager createDirectoryAtPath:tmpProdAgentsDir withIntermediateDirectories:YES attributes:nil error:nil];
                [NSFileManager.defaultManager createDirectoryAtPath:tmpTuntasSkillDir withIntermediateDirectories:YES attributes:nil error:nil];
                [NSFileManager.defaultManager createDirectoryAtPath:tmpAgWfDir withIntermediateDirectories:YES attributes:nil error:nil];
                [@"---\nname: prod-rd\ndescription: 生产研发全流程技能\n---\n# 多agent协同\n" writeToFile:[tmpProdSkillDir stringByAppendingPathComponent:@"SKILL.md"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
                [@"interface:\n  display_name: \"多agent协同\"\n  short_description: \"Antigravity 定方案，Codex 实施\"\n" writeToFile:[tmpProdAgentsDir stringByAppendingPathComponent:@"openai.yaml"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
                [@"---\nname: tuntas-testing\ndescription: 自动化回归测试\n---\n\n# Tuntas 日常功能回归测试技能\n" writeToFile:[tmpTuntasSkillDir stringByAppendingPathComponent:@"SKILL.md"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
                [@"---\ndescription: 发布工作流\n---\n# 线上发布核验\nSteps" writeToFile:[tmpAgWfDir stringByAppendingPathComponent:@"deploy-check.md"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
                NSArray<InputMirrorSkillItem *> *codexSharedSkills = InputMirrorLoadSkillsForAppInWorkspace(@"com.openai.codex", @"Codex", nil, tmpAgentsHome);
                NSCAssert(codexSharedSkills.count == 1 && [codexSharedSkills.firstObject.name isEqualToString:@"prod-rd"] && [codexSharedSkills.firstObject.displayTitle isEqualToString:@"多agent协同"] && [codexSharedSkills.firstObject.displayDetail isEqualToString:@"$prod-rd"] && [codexSharedSkills.firstObject.insertPrefix isEqualToString:@"$"], @"Codex must parse Chinese display_name from agents/openai.yaml alongside $slug");
                NSCAssert([InputMirrorFilterSkills(codexSharedSkills, @"多agent").firstObject.name isEqualToString:@"prod-rd"] && [InputMirrorFilterSkills(codexSharedSkills, @"协同").firstObject.name isEqualToString:@"prod-rd"], @"Chinese display_name prefix and substring search must rank prod-rd first");
                NSArray<InputMirrorSkillItem *> *agWfSkills = InputMirrorLoadSkillsForAppInWorkspace(@"com.google.antigravity", @"Antigravity", [tmpAgentsHome stringByAppendingPathComponent:@"ws"], tmpAgentsHome);
                InputMirrorSkillItem *wfHit = InputMirrorFilterSkills(agWfSkills, @"线上发布").firstObject;
                InputMirrorSkillItem *tuntasHit = InputMirrorFilterSkills(agWfSkills, @"回归测试").firstObject;
                NSCAssert(wfHit != nil && [wfHit.name isEqualToString:@"deploy-check"] && [wfHit.displayTitle isEqualToString:@"线上发布核验"] && [wfHit.sourceLabel isEqualToString:@"工作流"], @"Antigravity must extract Chinese # H1 title for workflows");
                NSCAssert(tuntasHit != nil && [tuntasHit.name isEqualToString:@"tuntas-testing"] && [tuntasHit.displayTitle isEqualToString:@"Tuntas 日常功能回归测试技能"], @"Antigravity must extract Chinese # H1 title for SKILL.md without openai.yaml");
                [NSFileManager.defaultManager removeItemAtPath:tmpAgentsHome error:nil];

                // Category tabs on Codex '/' (commands + skills), auto-confirmed command handoff vs inline $skill chip
                controller.inputMirror.overrideSlashCommandsForTesting = codexSlashCmds;
                controller.inputMirror.overrideSkillsForTesting = codexSharedSkills;
                __block NSString *slashExecCaptured = nil;
                controller.inputMirror.onNativeSlashHandoff = ^(NSString *text) {
                    slashExecCaptured = text;
                };
                [controller.inputMirror reconcileExternalFocusText:@"" selection:NSMakeRange(0, 0) bundleID:@"com.openai.codex" appName:@"Codex" pid:42001 appIcon:nil sameTarget:NO];
                [controller.inputMirror showPreviewSample];
                [controller.inputMirror updateMirroredText:@"/" selection:NSMakeRange(1, 0) appName:@"Codex" appIcon:nil];
                [controller.inputMirror textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:controller.inputMirror.textView]];
                NSArray<NSString *> *slashCats = controller.inputMirror.availableSkillMenuCategories;
                NSCAssert(controller.inputMirror.skillMenuVisible && [slashCats containsObject:@"commands"] && [slashCats containsObject:@"skills"], @"Codex '/' menu must expose commands and skills category tabs");
                NSEvent *optRight = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:NSEventModifierFlagOption timestamp:0 windowNumber:0 context:nil characters:@"" charactersIgnoringModifiers:@"" isARepeat:NO keyCode:124];
                [controller.inputMirror.textView keyDown:optRight];
                NSCAssert([controller.inputMirror.activeSkillMenuCategoryKey isEqualToString:@"commands"], @"Option+Right must switch category tab to commands");
                [controller.inputMirror.textView keyDown:optRight];
                NSCAssert([controller.inputMirror.activeSkillMenuCategoryKey isEqualToString:@"skills"], @"Second Option+Right must switch category tab to skills");
                [controller.inputMirror.textView keyDown:plainReturn];
                NSCAssert([controller.inputMirror.textView.string isEqualToString:@"$prod-rd "] && [controller.inputMirror.confirmedChipTokens containsObject:@"$prod-rd"], @"Confirming skill under '/' in Codex must insert $prod-rd chip and keep mirror open");

                // Confirming Codex built-in '/compact' command triggers auto-confirmed native handoff
                [controller.inputMirror updateMirroredText:@"/compact" selection:NSMakeRange(8, 0) appName:@"Codex" appIcon:nil];
                [controller.inputMirror textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:controller.inputMirror.textView]];
                [controller.inputMirror.textView keyDown:MirrorPickerKey(kVK_DownArrow, @"")];
                [controller.inputMirror.textView keyDown:plainReturn];
                NSCAssert([slashExecCaptured isEqualToString:@"/compact"] && controller.inputMirror.lastNativeHandoffAutoConfirmed && !controller.inputMirror.visible, @"Selecting Codex /compact command must trigger auto-confirmed native execution");
                controller.inputMirror.overrideSlashCommandsForTesting = nil;
                controller.inputMirror.overrideSkillsForTesting = nil;
                controller.inputMirror.onNativeSlashHandoff = nil;

                // CJK auto-spacing before @chip, capsule chip attributes, atomic chip backspace & multi-chip sync segments
                InputMirrorSkillItem *mockFileItem = [[InputMirrorSkillItem alloc] init];
                mockFileItem.name = @"Sources/InputMirror.m";
                mockFileItem.displayTitle = @"InputMirror.m";
                mockFileItem.displayDetail = @"Sources/";
                mockFileItem.insertPrefix = @"@";
                mockFileItem.sourceLabel = @"文件";
                mockFileItem.categoryKey = @"files";
                mockFileItem.itemKind = InputMirrorItemKindFile;
                controller.inputMirror.overrideMentionsForTesting = @[mockFileItem];
                [controller.inputMirror showPreviewSample];
                [controller.inputMirror updateMirroredText:@"请检查@Input" selection:NSMakeRange(9, 0) appName:@"Codex" appIcon:nil];
                [controller.inputMirror textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:controller.inputMirror.textView]];
                [controller.inputMirror.textView keyDown:tabKey];
                NSCAssert([controller.inputMirror.textView.string isEqualToString:@"请检查 @Sources/InputMirror.m "], @"Tab on CJK-adjacent @Input must auto-insert a space before @Sources/InputMirror.m chip");
                NSColor *chipAttr = [controller.inputMirror.textView.textStorage attribute:InputMirrorChipColorAttributeName atIndex:5 effectiveRange:NULL];
                NSCAssert(chipAttr != nil, @"Confirmed @ mention must carry capsule chip border styling");

                // Verify structured sync segments with both $skill and @file chips
                NSSet<NSString *> *testChipTokens = [NSSet setWithArray:@[@"$prod-rd", @"@Sources/InputMirror.m"]];
                NSArray<InputMirrorSyncSegment *> *segs = InputMirrorBuildSyncSegments(@"请用 $prod-rd 检查 @Sources/InputMirror.m 的逻辑", testChipTokens);
                NSCAssert(segs.count == 5 && !segs[0].isNativeChip && [segs[0].text isEqualToString:@"请用 "] &&
                          segs[1].isNativeChip && segs[1].triggerChar == '$' && [segs[1].text isEqualToString:@"prod-rd"] && segs[1].consumesTrailingSpace &&
                          !segs[2].isNativeChip && [segs[2].text isEqualToString:@"检查 "] &&
                          segs[3].isNativeChip && segs[3].triggerChar == '@' && [segs[3].text isEqualToString:@"Sources/InputMirror.m"] && segs[3].consumesTrailingSpace &&
                          !segs[4].isNativeChip && [segs[4].text isEqualToString:@"的逻辑"],
                          @"Sync segment builder must split plain text and native @/$ chips while consuming auto-inserted trailing space");

                // Atomic single-Backspace deletion of confirmed @Sources/InputMirror.m chip
                [controller.inputMirror.textView keyDown:deleteKey];
                NSCAssert([controller.inputMirror.textView.string isEqualToString:@"请检查 "], @"Single Backspace after confirmed @chip must atomically delete the entire chip");
                controller.inputMirror.overrideMentionsForTesting = nil;

                // 7e. Draft protection across Space switch, focus loss, multi-app switching & false likelySent prevention
                controller.inputMirror.onSyncBack = nil;
                BOOL sent0 = [controller.inputMirror reconcileExternalFocusText:@""
                                                                      selection:NSMakeRange(0, 0)
                                                                       bundleID:@"com.openai.codex"
                                                                        appName:@"Codex"
                                                                            pid:41001
                                                                        appIcon:nil
                                                                     sameTarget:NO];
                NSCAssert(!sent0, @"Initial empty focus must not be treated as sent");
                [controller.inputMirror.panel orderFrontRegardless];
                [controller.inputMirror.textView setString:@"这是一段很长的输入内容，切桌面绝对不能丢"];
                [controller.inputMirror.textView setSelectedRange:NSMakeRange(8, 0)];
                [controller.inputMirror textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:controller.inputMirror.textView]];
                NSCAssert(controller.inputMirror.hasUnsyncedEdits, @"Typing in mirror must mark unsynced edits");
                NSCAssert([[controller.inputMirror savedDraftTextForBundleID:@"com.openai.codex" appName:@"Codex" pid:41001] isEqualToString:@"这是一段很长的输入内容，切桌面绝对不能丢"], @"Typing in mirror must immediately persist draft for target app");

                // Losing key focus (e.g. clicking outside) must NOT wipe text or falsely trigger likelySent on empty AX read
                [controller.inputMirror windowDidResignKey:[NSNotification notificationWithName:NSWindowDidResignKeyNotification object:controller.inputMirror.panel]];
                BOOL sentAfterResign = [controller.inputMirror reconcileExternalFocusText:@""
                                                                              selection:NSMakeRange(0, 0)
                                                                               bundleID:@"com.openai.codex"
                                                                                appName:@"Codex"
                                                                                    pid:41001
                                                                                appIcon:nil
                                                                             sameTarget:YES];
                NSCAssert(!sentAfterResign, @"Empty AX read while unsynced draft exists must NEVER trigger likelySent");
                NSCAssert([controller.inputMirror.textView.string isEqualToString:@"这是一段很长的输入内容，切桌面绝对不能丢"], @"Resign + empty AX poll must preserve typed text");

                // Desktop / Space switch hides panel cleanly but preserves draft; returning to AI app restores exact text & cursor
                [controller.inputMirror handleActiveSpaceChange];
                NSCAssert(!controller.inputMirror.visible, @"Space switch must hide floating mirror cleanly");
                NSCAssert([[controller.inputMirror savedDraftTextForBundleID:@"com.openai.codex" appName:@"Codex" pid:41001] isEqualToString:@"这是一段很长的输入内容，切桌面绝对不能丢"], @"Space switch must preserve unsynced draft");
                BOOL sentAfterSpace = [controller.inputMirror reconcileExternalFocusText:@""
                                                                             selection:NSMakeRange(0, 0)
                                                                              bundleID:@"com.openai.codex"
                                                                               appName:@"Codex"
                                                                                   pid:41001
                                                                               appIcon:nil
                                                                            sameTarget:NO];
                NSCAssert(!sentAfterSpace && [controller.inputMirror.textView.string isEqualToString:@"这是一段很长的输入内容，切桌面绝对不能丢"] && controller.inputMirror.textView.selectedRange.location == 8 && controller.inputMirror.hasUnsyncedEdits, @"Returning after Space switch must restore exact draft, cursor position, and pending sync flag");

                // Multi-app isolation: switching to Antigravity keeps Codex draft intact and maintains Antigravity's own draft
                [controller.inputMirror reconcileExternalFocusText:@""
                                                         selection:NSMakeRange(0, 0)
                                                          bundleID:@"com.google.antigravity"
                                                           appName:@"Antigravity"
                                                               pid:41002
                                                           appIcon:nil
                                                        sameTarget:NO];
                NSCAssert([controller.inputMirror.textView.string isEqualToString:@""], @"Switching to a different AI app without a draft must start clean");
                [controller.inputMirror.textView setString:@"Antigravity 独立草稿"];
                [controller.inputMirror.textView setSelectedRange:NSMakeRange(16, 0)];
                [controller.inputMirror textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:controller.inputMirror.textView]];
                // Switch back to Codex -> Codex draft restored
                [controller.inputMirror reconcileExternalFocusText:@""
                                                         selection:NSMakeRange(0, 0)
                                                          bundleID:@"com.openai.codex"
                                                           appName:@"Codex"
                                                               pid:41001
                                                           appIcon:nil
                                                        sameTarget:NO];
                NSCAssert([controller.inputMirror.textView.string isEqualToString:@"这是一段很长的输入内容，切桌面绝对不能丢"], @"Switching back to Codex must restore Codex draft");
                // Switch back to Antigravity -> Antigravity draft restored
                [controller.inputMirror reconcileExternalFocusText:@""
                                                         selection:NSMakeRange(0, 0)
                                                          bundleID:@"com.google.antigravity"
                                                           appName:@"Antigravity"
                                                               pid:41002
                                                           appIcon:nil
                                                        sameTarget:NO];
                NSCAssert([controller.inputMirror.textView.string isEqualToString:@"Antigravity 独立草稿"], @"Switching back to Antigravity must restore Antigravity draft");

                // Deliberately deleting all text clears the draft (must not resurrect deleted text)
                [controller.inputMirror.textView setString:@""];
                [controller.inputMirror textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:controller.inputMirror.textView]];
                NSCAssert([controller.inputMirror savedDraftTextForBundleID:@"com.google.antigravity" appName:@"Antigravity" pid:41002] == nil, @"Clearing all text in mirror must clear saved draft");

                // Sending via Enter clears Codex draft
                [controller.inputMirror reconcileExternalFocusText:@""
                                                         selection:NSMakeRange(0, 0)
                                                          bundleID:@"com.openai.codex"
                                                           appName:@"Codex"
                                                               pid:41001
                                                           appIcon:nil
                                                        sameTarget:NO];
                __block NSString *draftSentText = nil;
                controller.inputMirror.onSyncBack = ^(NSString *text, BOOL shouldSend) {
                    if (shouldSend) draftSentText = text;
                };
                [controller.inputMirror syncAndSend];
                NSCAssert([draftSentText isEqualToString:@"这是一段很长的输入内容，切桌面绝对不能丢"], @"Enter after draft restore must send the full restored draft");
                NSCAssert([controller.inputMirror savedDraftTextForBundleID:@"com.openai.codex" appName:@"Codex" pid:41001] == nil, @"Sending must clear saved draft");
                controller.inputMirror.onSyncBack = nil;

                // 7f. Attachment upload, screenshot paste, deduplication, Space/app draft preservation & sync flush
                NSString *tmpAttDoc = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"mirror-att-doc-%d.pdf", getpid()]];
                [@"PDF-MOCK-DATA" writeToFile:tmpAttDoc atomically:YES encoding:NSUTF8StringEncoding error:nil];
                NSImage *mockShot = [NSImage imageWithSize:NSMakeSize(48, 48) flipped:NO drawingHandler:^BOOL(NSRect rect) {
                    [[NSColor colorWithSRGBRed:0.2 green:0.6 blue:0.95 alpha:1.0] setFill];
                    NSRectFill(rect);
                    return YES;
                }];
                [controller.inputMirror reconcileExternalFocusText:@"" selection:NSMakeRange(0, 0) bundleID:@"com.openai.codex" appName:@"Codex" pid:43001 appIcon:nil sameTarget:NO];
                [controller.inputMirror showPreviewSample];
                [controller.inputMirror updateMirroredText:@"请分析附件" selection:NSMakeRange(5, 0) appName:@"Codex" appIcon:nil];
                CGFloat baseMirrorH = NSHeight(controller.inputMirror.panel.frame);
                NSCAssert([controller.inputMirror addAttachmentFromFileURL:[NSURL fileURLWithPath:tmpAttDoc]], @"Must attach local PDF file");
                NSCAssert([controller.inputMirror addAttachmentFromFileURL:[NSURL fileURLWithPath:tmpAttDoc]] && controller.inputMirror.pendingAttachments.count == 1, @"Duplicate file path must be deduplicated");
                NSCAssert([controller.inputMirror addAttachmentFromImage:mockShot suggestedName:@"截图1.png"] && controller.inputMirror.pendingAttachments.count == 2, @"Must attach clipboard screenshot PNG");
                NSCAssert(controller.inputMirror.pendingAttachments[1].isImage && controller.inputMirror.pendingAttachments[1].thumbnail != nil, @"Image attachment must generate a preview thumbnail");
                NSCAssert(NSHeight(controller.inputMirror.panel.frame) >= baseMirrorH + 40.0, @"Adding attachments must expand InputMirror height to show thumbnail strip");

                // Removing first attachment leaves 1; Space switch preserves staged attachment per app
                [controller.inputMirror removeAttachmentAtIndex:0];
                NSCAssert(controller.inputMirror.pendingAttachments.count == 1 && [controller.inputMirror.pendingAttachments.firstObject.displayName isEqualToString:@"截图1.png"], @"Removing attachment 0 must keep remaining screenshot");
                [controller.inputMirror reconcileExternalFocusText:@"请分析附件" selection:NSMakeRange(5, 0) bundleID:@"com.openai.codex" appName:@"Codex" pid:43001 appIcon:nil sameTarget:YES];
                [controller.inputMirror addAttachmentFromImage:mockShot suggestedName:@"截图1.png"];
                NSCAssert(controller.inputMirror.pendingAttachments.count == 1, @"Active session must hold 1 screenshot attachment");
                [controller.inputMirror handleActiveSpaceChange];
                [controller.inputMirror reconcileExternalFocusText:@"" selection:NSMakeRange(0, 0) bundleID:@"com.openai.codex" appName:@"Codex" pid:43001 appIcon:nil sameTarget:NO];
                NSCAssert(controller.inputMirror.pendingAttachments.count == 1, @"Space switch must preserve pending attachments in draft");

                __block NSString *attSentText = nil;
                __block NSArray<InputMirrorAttachment *> *attSentItems = nil;
                controller.inputMirror.onSyncBack = ^(NSString *text, BOOL shouldSend) {
                    if (shouldSend) attSentText = text;
                };
                controller.inputMirror.onSyncAttachmentsBack = ^(NSArray<InputMirrorAttachment *> *attachments, BOOL shouldSend) {
                    if (shouldSend) attSentItems = attachments;
                };
                [controller.inputMirror syncAndSend];
                NSCAssert([attSentText isEqualToString:@"请分析附件"] && attSentItems.count == 1 && [attSentItems.firstObject.displayName isEqualToString:@"截图1.png"] && controller.inputMirror.pendingAttachments.count == 0,
                          @"syncAndSend must deliver both text and staged attachments and clear pending list");
                for (InputMirrorAttachment *att in attSentItems) {
                    if (att.isTemporaryFile && att.fileURL) [NSFileManager.defaultManager removeItemAtURL:att.fileURL error:nil];
                }
                [NSFileManager.defaultManager removeItemAtPath:tmpAttDoc error:nil];
                controller.inputMirror.onSyncBack = nil;
                controller.inputMirror.onSyncAttachmentsBack = nil;

                // 7g. Anti-freeze regression: 2,400-file '@d' query row cap, view deduplication, broad-dir protection & explicit close lock
                NSMutableArray<InputMirrorSkillItem *> *hugeMentions = [NSMutableArray arrayWithCapacity:2400];
                for (NSUInteger idx = 0; idx < 2400; idx++) {
                    InputMirrorSkillItem *fi = [[InputMirrorSkillItem alloc] init];
                    fi.name = [NSString stringWithFormat:@"src/modules/data_detail_%lu.ts", (unsigned long)idx];
                    fi.displayTitle = [NSString stringWithFormat:@"data_detail_%lu.ts", (unsigned long)idx];
                    fi.displayDetail = @"src/modules/";
                    fi.insertPrefix = @"@";
                    fi.sourceLabel = @"文件";
                    fi.categoryKey = @"files";
                    fi.symbolName = @"chevron.left.forwardslash.chevron.right";
                    fi.itemKind = InputMirrorItemKindFile;
                    [hugeMentions addObject:fi];
                }
                controller.inputMirror.overrideMentionsForTesting = hugeMentions;
                [controller.inputMirror showPreviewSample];
                NSTimeInterval stressStart = NSProcessInfo.processInfo.systemUptime;
                [controller.inputMirror updateMirroredText:@"@d" selection:NSMakeRange(2, 0) appName:@"Codex" appIcon:nil];
                [controller.inputMirror textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:controller.inputMirror.textView]];
                NSTimeInterval stressElapsed = NSProcessInfo.processInfo.systemUptime - stressStart;
                NSCAssert(controller.inputMirror.skillMenuVisible, @"Typing @d on a 2400-file repo must open mention menu");
                NSCAssert(controller.inputMirror.visibleSkillMenuRowCount <= 49, @"Popover row views must be capped (<= 48 items + 1 footer) instead of building 2400 views");
                NSCAssert(stressElapsed < 0.25, @"Filtering and rendering @d across 2400 files must stay fast (<250ms) on main thread");
                controller.inputMirror.overrideMentionsForTesting = nil;

                // Broad system directories ($HOME, ~/Documents, /) must never be scanned as workspace file trees
                NSArray<InputMirrorSkillItem *> *homeMentions = InputMirrorLoadMentionsForApp(@"com.openai.codex", @"Codex", NSHomeDirectory());
                BOOL leakedHomeFile = NO;
                for (InputMirrorSkillItem *hm in homeMentions) {
                    if (hm.itemKind == InputMirrorItemKindFile || hm.itemKind == InputMirrorItemKindFolder) {
                        leakedHomeFile = YES;
                        break;
                    }
                }
                NSCAssert(!leakedHomeFile, @"Home directory must never be recursively scanned as a workspace root");

                // Explicit close (× / Esc) must stay dismissed until next user action and clear on external click
                [controller.inputMirror showPreviewSample];
                [controller.inputMirror updateMirroredText:@"@d" selection:NSMakeRange(2, 0) appName:@"Codex" appIcon:nil];
                [controller.inputMirror dismissTemporarily];
                NSCAssert(!controller.inputMirror.visible && controller.inputMirror.explicitlyDismissed, @"Closing mirror on @d must mark explicitlyDismissed so flush bounce never reopens it");
                [controller.inputMirror handleExternalMouseClick];
                NSCAssert(!controller.inputMirror.explicitlyDismissed, @"External mouse click must clear explicitlyDismissed state");

                // 7h. 7-day persistent input history, intra-app focus-switch draft rescue, in-box quick entry (not in top bar), copy/apply & multi-mode cleanup
                [controller.inputMirror reconcileExternalFocusText:@"" selection:NSMakeRange(0, 0) bundleID:@"com.openai.codex" appName:@"Codex" pid:44001 appIcon:nil sameTarget:NO];
                [controller.inputMirror clearAllHistoryEntries];
                NSCAssert(controller.inputMirror.historyEntries.count == 0, @"clearAllHistoryEntries must empty history");
                NSCAssert(controller.inputMirror.historyQuickEntryView != nil &&
                          controller.inputMirror.historyQuickEntryView.superview == controller.inputMirror.panel.contentView &&
                          NSMinY(controller.inputMirror.historyQuickEntryView.frame) < 30.0,
                          @"Quick history entry must live inside the bottom of the mirror input box rather than the top header bar");

                // Simulate typing a long message in Codex Input Box 1, then switching to Codex Input Box 2 containing "@"
                [controller.inputMirror.panel orderFrontRegardless];
                NSString *longLostDraft = @"我刚刚在镜像输入框打了一大段话，关于 WeKnora 知识库联调与自动回复规则，切换输入框绝对不能丢！";
                [controller.inputMirror.textView insertText:longLostDraft replacementRange:NSMakeRange(0, 0)];
                [controller.inputMirror.textView.undoManager endUndoGrouping];
                // Switch to another input box in the same app that already has "@" -> draft is displaced from unsyncedDrafts, MUST be rescued into history!
                [controller.inputMirror reconcileExternalFocusText:@"@" selection:NSMakeRange(1, 0) bundleID:@"com.openai.codex" appName:@"Codex" pid:44001 appIcon:nil sameTarget:NO];
                NSCAssert([controller.inputMirror.textView.string isEqualToString:@"@"], @"New input box displays its native '@' content");
                NSCAssert(controller.inputMirror.hasUnreadArchivedDraft, @"Displaced unsent draft must light up unread archived draft indicator on in-box quick pill");
                NSCAssert(controller.inputMirror.historyEntries.count >= 1 &&
                          [controller.inputMirror.historyEntries.firstObject.text isEqualToString:longLostDraft] &&
                          !controller.inputMirror.historyEntries.firstObject.wasSent,
                          @"Switching to another input box must automatically archive unsent text into persistent history");

                // Verify Cmd+Z after external focus text replacement NEVER throws out-of-bounds NSRangeException
                NSEvent *cmdZ = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:NSEventModifierFlagCommand timestamp:0 windowNumber:0 context:nil characters:@"z" charactersIgnoringModifiers:@"z" isARepeat:NO keyCode:6];
                [controller.inputMirror.textView performKeyEquivalent:cmdZ];

                // Verify disk persistence across fresh controller reload + automatic 7-day retention pruning
                NSTimeInterval nowEpoch = NSDate.date.timeIntervalSince1970;
                [controller.inputMirror recordHistoryText:@"2天前的已发送记录，应当保留在7天窗口内"
                                                  appName:@"Antigravity"
                                                 bundleID:@"com.google.antigravity"
                                                  wasSent:YES
                                                timestamp:(nowEpoch - 2.0 * 86400.0)];
                [controller.inputMirror recordHistoryText:@"8天前的过期历史记录，应当被7天规则自动清理"
                                                  appName:@"Codex"
                                                 bundleID:@"com.openai.codex"
                                                  wasSent:YES
                                                timestamp:(nowEpoch - 8.2 * 86400.0)];
                InputMirrorController *reloadedHistoryMirror = [[InputMirrorController alloc] initWithDataDirectory:DataDirectory()];
                BOOL foundExpired8d = NO, foundValid2d = NO, foundRescuedDraft = NO;
                for (InputMirrorHistoryEntry *he in reloadedHistoryMirror.historyEntries) {
                    if ([he.text containsString:@"8天前的过期历史记录"]) foundExpired8d = YES;
                    if ([he.text containsString:@"2天前的已发送记录"]) foundValid2d = YES;
                    if ([he.text isEqualToString:longLostDraft] && !he.wasSent) foundRescuedDraft = YES;
                }
                NSCAssert(!foundExpired8d && foundValid2d && foundRescuedDraft, @"Reloading history must automatically purge >7-day entries while keeping <=7-day drafts and sent items");
                [reloadedHistoryMirror stop];
                [controller.inputMirror pruneExpiredHistoryEntriesWithReferenceTime:nowEpoch];

                // Open history popover via Cmd+Y shortcut inside input box, test filter tabs, Copy to clipboard & Apply back into input box
                NSPasteboard *historyBoard = [NSPasteboard pasteboardWithUniqueName];
                NSEvent *cmdY = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:NSEventModifierFlagCommand timestamp:0 windowNumber:0 context:nil characters:@"y" charactersIgnoringModifiers:@"y" isARepeat:NO keyCode:16];
                NSCAssert([controller.inputMirror.textView performKeyEquivalent:cmdY] && controller.inputMirror.historyPanelVisible && !controller.inputMirror.hasUnreadArchivedDraft,
                          @"Cmd+Y inside mirror input must open history popover and clear unread badge");
                [controller.inputMirror selectHistoryFilter:@"draft"];
                NSCAssert(controller.inputMirror.filteredHistoryEntries.count == 1 && [controller.inputMirror.filteredHistoryEntries.firstObject.text isEqualToString:longLostDraft],
                          @"Draft filter must isolate unsent drafts");
                NSCAssert([controller.inputMirror copyHistoryEntryAtIndex:0 toPasteboard:historyBoard] &&
                          [[historyBoard stringForType:NSPasteboardTypeString] isEqualToString:longLostDraft],
                          @"One-click Copy must place the complete history text on the pasteboard");
                [historyBoard releaseGlobally];
                NSCAssert([controller.inputMirror applyHistoryEntryAtIndex:0 replaceExisting:YES] &&
                          !controller.inputMirror.historyPanelVisible &&
                          [controller.inputMirror.textView.string isEqualToString:longLostDraft],
                          @"One-click Apply must restore full history text into mirror input box and close popover");

                // Built-in '/history' slash action inside input box opens history popover cleanly
                [controller.inputMirror selectHistoryFilter:@"all"];
                [controller.inputMirror updateMirroredText:@"/history" selection:NSMakeRange(8, 0) appName:@"Codex" appIcon:nil];
                [controller.inputMirror textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:controller.inputMirror.textView]];
                NSCAssert(controller.inputMirror.skillMenuVisible, @"Typing /history must open slash menu with built-in history action");
                [controller.inputMirror.textView keyDown:plainReturn];
                NSCAssert(controller.inputMirror.historyPanelVisible && [controller.inputMirror.textView.string isEqualToString:@""],
                          @"Confirming /history must strip trigger token and open history popover");
                NSCAssert(controller.inputMirror.panel.firstResponder == controller.inputMirror.textView, @"Opening history must preserve editor focus");
                [controller.inputMirror.panel makeFirstResponder:nil];
                [controller.inputMirror.textView keyDown:escKey];
                NSCAssert(!controller.inputMirror.historyPanelVisible && controller.inputMirror.visible &&
                          controller.inputMirror.panel.firstResponder == controller.inputMirror.textView,
                          @"Esc closes history and returns to the editor");

                // Verify multiple manual cleanup methods: 24h cleanup, clearSentHistoryEntries (preserving drafts), single delete, and settings clear button
                NSUInteger removed24h = [controller.inputMirror clearHistoryEntriesOlderThanInterval:86400.0 referenceTime:nowEpoch];
                NSCAssert(removed24h == 1, @"24h cleanup must remove the 2-day-old entry while keeping today's draft");
                [controller.inputMirror recordHistoryText:@"刚刚发送的一条指令" appName:@"Codex" bundleID:@"com.openai.codex" wasSent:YES timestamp:nowEpoch];
                NSUInteger removedSent = [controller.inputMirror clearSentHistoryEntries];
                NSCAssert(removedSent == 1 && controller.inputMirror.historyEntries.count >= 1 && !controller.inputMirror.historyEntries.firstObject.wasSent,
                          @"clearSentHistoryEntries must delete sent items while keeping unsent drafts");
                NSString *firstID = controller.inputMirror.historyEntries.firstObject.identifier;
                NSCAssert([controller.inputMirror removeHistoryEntryWithID:firstID], @"Single-entry delete must remove target entry");
                [controller.inputMirror recordHistoryText:@"待设置页清空的记录" appName:@"Codex" bundleID:@"com.openai.codex" wasSent:NO timestamp:nowEpoch];
                NSCAssert(controller.celebration.inputMirrorClearHistoryButton != nil, @"Settings panel must expose clear history button");
                [controller.celebration.inputMirrorClearHistoryButton performClick:nil];
                NSCAssert(controller.inputMirror.historyEntries.count == 0, @"Clicking settings Clear History button must remove all history entries");

                // 7i. Smart draft deduplication: app-switch continuation, progressive middle-rewrite -> final send absorption, and distinct/truncation safety
                [controller.inputMirror reconcileExternalFocusText:@"" selection:NSMakeRange(0, 0) bundleID:@"com.google.antigravity" appName:@"Antigravity" pid:45001 appIcon:nil sameTarget:NO];
                [controller.inputMirror.panel orderFrontRegardless];
                NSString *stage1Draft = @"我对第一个阶段有一个小疑惑，因为本地聊天内容同步到服务器有延迟，比如要回答用户最新的一个问题，但是没有到服务器，这个时候怎么办，所以我想分四个阶段，第一个阶段是直接把本地的聊天记录去调用知识库回复，只是中间加了一层AI意图判断总结\n\n第二阶段再做知识卡片";
                [controller.inputMirror.textView insertText:stage1Draft replacementRange:NSMakeRange(0, 0)];
                // Switch to another app to copy text, then switch back to Antigravity and append more text
                [controller.inputMirror reconcileExternalFocusText:@"" selection:NSMakeRange(0, 0) bundleID:@"com.openai.codex" appName:@"Codex" pid:45002 appIcon:nil sameTarget:NO];
                [controller.inputMirror reconcileExternalFocusText:@"" selection:NSMakeRange(0, 0) bundleID:@"com.google.antigravity" appName:@"Antigravity" pid:45001 appIcon:nil sameTarget:NO];
                [controller.inputMirror.textView insertText:@"等复杂功能，请重新给帮我输出计划" replacementRange:NSMakeRange(controller.inputMirror.textView.string.length, 0)];
                NSCAssert(controller.inputMirror.historyEntries.count == 1 && !controller.inputMirror.historyEntries.firstObject.wasSent,
                          @"Switching apps mid-draft and continuing to type must update the single draft in place without creating duplicates");

                // Switch out again, rewrite middle phrase ('知识卡片' -> '动态记忆卡 + 意图理解与指代消解改写层 + 开源知识库混合检索二开') & send!
                NSString *stage3FinalSent = @"我对第一个阶段有一个小疑惑，因为本地聊天内容同步到服务器有延迟，比如要回答用户最新的一个问题，但是没有到服务器，这个时候怎么办，所以我想分四个阶段，第一个阶段是直接把本地的聊天记录去调用知识库回复，只是中间加了一层AI意图判断总结\n\n第二阶段再做动态记忆卡 + 意图理解与指代消解改写层 + 开源知识库混合检索二开等复杂功能，请重新给帮我输出计划";
                [controller.inputMirror recordHistoryText:stage3FinalSent appName:@"Antigravity" bundleID:@"com.google.antigravity" wasSent:YES timestamp:(nowEpoch + 10.0)];
                [controller.inputMirror selectHistoryFilter:@"draft"];
                NSCAssert(controller.inputMirror.filteredHistoryEntries.count == 0 && controller.inputMirror.historyEntries.count == 1 && controller.inputMirror.historyEntries.firstObject.wasSent,
                          @"Sending a rewritten/expanded version of an unsent draft must absorb intermediate unsent drafts into the single sent item");

                // Verify genuinely distinct drafts AND accidental massive truncation are NEVER falsely merged
                [controller.inputMirror recordHistoryText:@"帮我排查印尼环境登录接口偶发超时的问题并输出日志分析" appName:@"Antigravity" bundleID:@"com.google.antigravity" wasSent:NO timestamp:(nowEpoch + 20.0)];
                [controller.inputMirror recordHistoryText:@"帮我设计一套优惠券自动发放与风控拦截的数据库表结构" appName:@"Antigravity" bundleID:@"com.google.antigravity" wasSent:NO timestamp:(nowEpoch + 21.0)];
                [controller.inputMirror recordHistoryText:@"帮我设计" appName:@"Antigravity" bundleID:@"com.google.antigravity" wasSent:NO timestamp:(nowEpoch + 22.0)];
                [controller.inputMirror selectHistoryFilter:@"draft"];
                NSCAssert(controller.inputMirror.filteredHistoryEntries.count == 3,
                          @"Distinct drafts and accidental short truncations must all be preserved without false deduplication");
                [controller.inputMirror clearAllHistoryEntries];

                // 7j. Empty / whitespace / cleared / just-sent input boxes must NEVER falsely trigger '刚暂存草稿'
                // The preceding history-only assertions leave a live draft; start this scenario with a clean editor.
                [controller.inputMirror resetEditorBufferAfterSend];
                [controller.inputMirror.unsyncedDrafts removeAllObjects];
                [controller.inputMirror clearAllHistoryEntries];
                [controller.inputMirror reconcileExternalFocusText:@"" selection:NSMakeRange(0, 0) bundleID:@"com.openai.codex" appName:@"Codex" pid:46001 appIcon:nil sameTarget:NO];
                [controller.inputMirror.panel orderFrontRegardless];
                // Empty box -> switch to another box (empty or with '@') -> never show unread draft alert
                [controller.inputMirror reconcileExternalFocusText:@"@" selection:NSMakeRange(1, 0) bundleID:@"com.openai.codex" appName:@"Codex" pid:46001 appIcon:nil sameTarget:NO];
                NSCAssert(!controller.inputMirror.hasUnreadArchivedDraft, @"Empty input box must never trigger '刚暂存草稿'");
                // Whitespace / zero-width chars -> switch box -> never show unread draft alert
                [controller.inputMirror reconcileExternalFocusText:@"" selection:NSMakeRange(0, 0) bundleID:@"com.openai.codex" appName:@"Codex" pid:46001 appIcon:nil sameTarget:NO];
                [controller.inputMirror.textView setString:@"  \n\u200B\uFEFF  "];
                [controller.inputMirror textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:controller.inputMirror.textView]];
                [controller.inputMirror reconcileExternalFocusText:@"@" selection:NSMakeRange(1, 0) bundleID:@"com.openai.codex" appName:@"Codex" pid:46001 appIcon:nil sameTarget:NO];
                NSCAssert(!controller.inputMirror.hasUnreadArchivedDraft && controller.inputMirror.historyEntries.count == 0,
                          @"Whitespace or zero-width input must be treated as empty and never prompt '刚暂存草稿'");
                // Type text then delete everything back to empty -> switch box -> never show unread draft alert
                [controller.inputMirror reconcileExternalFocusText:@"" selection:NSMakeRange(0, 0) bundleID:@"com.openai.codex" appName:@"Codex" pid:46001 appIcon:nil sameTarget:NO];
                [controller.inputMirror.textView insertText:@"临时打几个字又全部删空" replacementRange:NSMakeRange(0, 0)];
                [controller.inputMirror.textView setString:@""];
                [controller.inputMirror textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:controller.inputMirror.textView]];
                [controller.inputMirror reconcileExternalFocusText:@"@" selection:NSMakeRange(1, 0) bundleID:@"com.openai.codex" appName:@"Codex" pid:46001 appIcon:nil sameTarget:NO];
                NSCAssert(!controller.inputMirror.hasUnreadArchivedDraft,
                          @"Deleting all text so input box is empty must never prompt '刚暂存草稿' on focus switch");
                // Send message via syncAndSend -> focus a brand-new empty input box -> must clear editor buffer and never prompt '刚暂存草稿'
                [controller.inputMirror reconcileExternalFocusText:@"" selection:NSMakeRange(0, 0) bundleID:@"com.openai.codex" appName:@"Codex" pid:46001 appIcon:nil sameTarget:NO];
                [controller.inputMirror.panel orderFrontRegardless];
                [controller.inputMirror.textView insertText:@"这条消息已经发送出去了" replacementRange:NSMakeRange(0, 0)];
                controller.inputMirror.onSyncBack = ^(NSString *text, BOOL shouldSend) { (void)text; (void)shouldSend; };
                [controller.inputMirror syncAndSend];
                controller.inputMirror.onSyncBack = nil;
                NSCAssert([controller.inputMirror.textView.string isEqualToString:@""] && !controller.inputMirror.hasUnreadArchivedDraft,
                          @"syncAndSend must immediately reset mirror buffer to empty");
                [controller.inputMirror reconcileExternalFocusText:@"" selection:NSMakeRange(0, 0) bundleID:@"com.openai.codex" appName:@"Codex" pid:46001 appIcon:nil sameTarget:NO];
                NSCAssert(!controller.inputMirror.hasUnreadArchivedDraft && [controller.inputMirror.textView.string isEqualToString:@""],
                          @"Focusing an empty input box after sending must never prompt '刚暂存草稿'");
                [controller.inputMirror clearAllHistoryEntries];

                // 8. Auto-collapse (single-screen mode): default OFF, hover expand, 10s idle collapse, task change expand
                NSCAssert(![controller isAutoCollapseEnabled], @"Auto-collapse must be disabled by default");
                NSCAssert(controller.celebration.autoCollapseCheckbox != nil && controller.celebration.autoCollapseCheckbox.state == NSControlStateValueOff, @"Auto-collapse checkbox must be present and unchecked by default");
                controller.autoCollapseDelay = 0.08;
                controller.hoverExitCollapseDelay = 0.05;
                controller.collapsed = NO;
                controller.celebration.autoCollapseCheckbox.state = NSControlStateValueOn;
                [controller.celebration changeSetting:controller.celebration.autoCollapseCheckbox];
                NSCAssert([controller isAutoCollapseEnabled] && controller.collapsed, @"Enabling auto-collapse must collapse the panel by default");
                CelebrationController *autoCollapseReloaded = [[CelebrationController alloc] initWithDirectory:DataDirectory()];
                NSCAssert([autoCollapseReloaded.settings[@"autoCollapsePanel"] boolValue], @"Auto-collapse setting must persist");

                // Hover enter expands, hover exit shrinks after idle delay
                [controller panelPointerDidEnter];
                NSCAssert(!controller.collapsed && controller.pointerInsidePanel, @"Pointer enter must expand the list");
                [controller panelPointerDidExit];
                NSCAssert(!controller.collapsed && !controller.pointerInsidePanel, @"Pointer exit must keep list open during idle grace period");
                NSDate *collapseDeadline1 = [NSDate dateWithTimeIntervalSinceNow:0.5];
                while (!controller.collapsed && collapseDeadline1.timeIntervalSinceNow > 0) [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
                NSCAssert(controller.collapsed, @"Panel must automatically collapse after idle timeout");

                // Task status change expands and collapses again after idle timeout
                NSString *snapPath = [DataDirectory() stringByAppendingPathComponent:@"snapshot.json"];
                NSDictionary *snap1 = @{@"tasks":@[@{@"id":@"t1",@"turn":@"1",@"status":@"running",@"title":@"Task 1"}],@"history":@[]};
                [[NSJSONSerialization dataWithJSONObject:snap1 options:0 error:NULL] writeToFile:snapPath atomically:YES];
                controller.signature = nil;
                controller.preview = NO; [controller refresh]; controller.preview = YES;
                NSCAssert(controller.collapsed, @"Initial snapshot in auto-collapse mode must remain collapsed");
                NSDictionary *snap2 = @{@"tasks":@[@{@"id":@"t1",@"turn":@"1",@"status":@"waiting",@"title":@"Task 1"}],@"history":@[]};
                [[NSJSONSerialization dataWithJSONObject:snap2 options:0 error:NULL] writeToFile:snapPath atomically:YES];
                controller.preview = NO; [controller refresh]; controller.preview = YES;
                NSCAssert(!controller.collapsed, @"Task status change must automatically expand the list");
                NSDate *collapseDeadline2 = [NSDate dateWithTimeIntervalSinceNow:0.5];
                while (!controller.collapsed && collapseDeadline2.timeIntervalSinceNow > 0) [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
                NSCAssert(controller.collapsed, @"Panel must automatically collapse again after task-change idle timeout");

                // Cleanup test defaults
                [NSUserDefaults.standardUserDefaults removeObjectForKey:@"InputMirrorUITestFrame"];
                [NSUserDefaults.standardUserDefaults removeObjectForKey:@"InputMirrorUITestScreenID"];
                [controller.inputMirror stop];
                NSString *mirrorQADirectory = NSProcessInfo.processInfo.environment[@"BUDDY_MIRROR_QA_DIRECTORY"];
                if (mirrorQADirectory.length) {
                    RenderMirrorStylePreviews(mirrorQADirectory);
                    [controller.inputMirror showPreviewSample];
                    [controller.inputMirror updateMirroredText:@"" selection:NSMakeRange(0, 0) appName:@"Codex" appIcon:nil];
                    NSCAssert([controller.inputMirror.textView.mirrorPlaceholder isEqualToString:@"在这里输入，回车发送 · Shift+Enter 换行"], @"Input hint must explain send and newline concisely");
                    for (NSString *status in @[@"", @"待填入 · 回车发送", @"未确认填入成功，草稿已保留"]) {
                        controller.inputMirror.syncStatusMessage=status;
                        [controller.inputMirror updateHeaderSummaryLabelForText:@""];
                        NSView *view=controller.inputMirror.panel.contentView;
                        NSBitmapImageRep *rep=[view bitmapImageRepForCachingDisplayInRect:view.bounds];
                        [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
                        NSString *filename=status.length ? [status stringByAppendingString:@".png"] : @"输入提示.png";
                        NSCAssert([[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[mirrorQADirectory stringByAppendingPathComponent:filename] atomically:YES], @"Mirror QA image must render");
                    }
                    [controller.inputMirror hidePanel];
                }
                [controller.celebration.settingsWindow orderOut:nil];
                [controller.panel orderOut:nil];
                puts("Input mirror UI passed: default OFF, secure exclusion, settings toggle persistence, rich list formatting, direct delete/newline/cursor, cross-screen position memory and auto-close on send");
                return 0;
            }
            if ([args containsObject:@"--ui-test"]) {
                NSCAssert([controller.celebration.settings[@"enabled"] boolValue] && [controller.celebration.settings[@"style"] integerValue] == CelebrationRandomStyle, @"New installs must enable random effects by default");
                NSCAssert([controller.celebration.settings[@"theme"] integerValue] == PanelThemeDark &&
                    PanelIsDark(controller.panel.effectiveAppearance), @"New installs must use dark appearance");
                NSInteger styleCount = (NSInteger)CelebrationStyleTitles().count;
                NSCAssert(styleCount == 10, @"Offer five new interactions alongside the original effects");
                NSString *legacyDirectory = [DataDirectory() stringByAppendingPathComponent:@"legacy-settings"];
                [NSFileManager.defaultManager createDirectoryAtPath:legacyDirectory withIntermediateDirectories:YES attributes:nil error:NULL];
                NSDictionary *legacySettings = @{@"style":@5,@"duration":@4,@"opacity":@0.9,@"showStatusItem":@NO};
                NSString *legacyPath = [legacyDirectory stringByAppendingPathComponent:@"settings.json"];
                [[NSJSONSerialization dataWithJSONObject:legacySettings options:0 error:NULL] writeToFile:legacyPath atomically:YES];
                CelebrationController *migrated = [[CelebrationController alloc] initWithDirectory:legacyDirectory];
                NSCAssert([migrated.settings[@"style"] integerValue] == CelebrationRandomStyle && ![migrated.settings[@"showStatusItem"] boolValue], @"Unsupported effects use random playback and preserve visibility settings");
                for (NSNumber *oldStyle in @[@0,@2]) {
                    NSDictionary *versionTwo = @{@"style":oldStyle,@"styleVersion":@2};
                    [[NSJSONSerialization dataWithJSONObject:versionTwo options:0 error:NULL] writeToFile:legacyPath atomically:YES];
                    migrated = [[CelebrationController alloc] initWithDirectory:legacyDirectory];
                    NSInteger expected = oldStyle.integerValue == 0 ? CelebrationRandomStyle : oldStyle.integerValue;
                    NSCAssert([migrated.settings[@"style"] integerValue] == expected, @"Migrate the old default while retaining explicitly selected non-default styles");
                }
                NSRect smallDisplay = NSMakeRect(-700,-150,510,320);
                NSCAssert(NSContainsRect(smallDisplay, CelebrationOverlayFrame(smallDisplay)), @"Keep the raised overlay inside small displays with an offset origin");
                NSArray<NSString *> *messages = CelebrationMessages();
                NSCAssert(messages.count == 150 && [NSSet setWithArray:messages].count == 150, @"Completion copy must contain exactly 150 unique reminders");
                NSString *previousMessage = nil;
                for (NSInteger i=0;i<1000;i++) {
                    NSString *message = CelebrationRandomMessage(previousMessage);
                    NSCAssert([messages containsObject:message] && ![message isEqual:previousMessage], @"Random reminders must be valid and avoid adjacent repeats");
                    previousMessage = message;
                }
                for (NSInteger style=0;style<styleCount;style++) {
                    CelebrationTestView *scene = [[CelebrationTestView alloc] initWithFrame:NSMakeRect(0,0,600,460)];
                    scene.duration = 4; scene.stillFrame = YES; scene.style = style;
                    scene.intensity = 0.8; scene.message = messages[73];
                    NSBitmapImageRep *card = RenderCelebration(scene);
                    NSColor *surface = [[card colorAtX:100 y:100] colorUsingColorSpace:NSColorSpace.deviceRGBColorSpace];
                    NSCAssert(surface.alphaComponent > 0.95 && [card colorAtX:0 y:0].alphaComponent < 0.01, @"Printed scenes have a legible stock and clear rounded corners");
                    for (NSValue *corner in @[[NSValue valueWithPoint:NSMakePoint(2,2)],[NSValue valueWithPoint:NSMakePoint(597,2)],[NSValue valueWithPoint:NSMakePoint(2,457)],[NSValue valueWithPoint:NSMakePoint(597,457)]]) {
                        NSPoint point = corner.pointValue;
                        NSCAssert([card colorAtX:point.x y:point.y].alphaComponent < 0.01, @"All four rendered corners must be transparent");
                    }
                    NSCAssert([card colorAtX:0 y:230].alphaComponent > 0.88 && [card colorAtX:300 y:0].alphaComponent > 0.88, @"Rounded clipping must retain the straight edge midpoints");
                    if (style >= 5) {
                        NSData *idle = [card representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
                        // The ticket moves the scene above its paper footer. Exercise the left bubble in the settled frame.
                        scene.testPointer = [NSValue valueWithPoint:NSMakePoint(156,255)];
                        NSData *hover = [RenderCelebration(scene) representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
                        NSCAssert(![idle isEqual:hover], @"Style %ld must react to a pointer within its artwork", (long)style);
                        scene.reducedMotion = YES;
                        NSData *staticHover = [RenderCelebration(scene) representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
                        scene.testPointer = nil;
                        NSData *staticIdle = [RenderCelebration(scene) representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
                        NSCAssert([staticHover isEqual:staticIdle], @"Reduced motion must suppress pointer-driven motion");
                    }
                }
                puts("Ten scenes passed drawing checks. Five new scenes respond to the pointer and respect reduced motion.");
                NSCAssert(controller.tasks.count == 3, @"All three states must be visible");
                CGFloat initialHeight = controller.panel.frame.size.height;
                NSScrollView *scroll = nil;
                for (NSView *view in controller.panel.contentView.subviews) if ([view isKindOfClass:NSScrollView.class]) scroll = (NSScrollView *)view;
                NSView *row = scroll.documentView.subviews.firstObject;
                TaskButton *button = nil;
                for (NSView *view in row.subviews) if ([view isKindOfClass:TaskButton.class]) button = (TaskButton *)view;
                NSCAssert([button.taskStatus isEqual:@"waiting"] && row.subviews.count == 1 && NSMinX(button.frame)==0,
                          @"The title and symbol share the full click target");
                for (NSView *taskRow in scroll.documentView.subviews) {
                    for (NSView *view in taskRow.subviews) {
                        if ([view isKindOfClass:TaskButton.class] && [((TaskButton *)view).threadID isEqual:@"preview-running"]) button = (TaskButton *)view;
                    }
                }
                [button performClick:nil];
                NSCAssert(controller.tasks.count == 3 && !controller.removingTasks.count, @"Running tasks must remain after navigation");
                NSCAssert(!ReadJSON(@"dismissed.json")[@"preview-running"], @"Running navigation must not persist a dismissal");
                NSCAssert(controller.panel.frame.size.height == initialHeight, @"Running navigation must preserve panel height");
                NSUInteger expectedCount = 3;
                for (NSString *threadID in @[@"preview-input", @"preview-done"]) {
                    for (NSView *view in controller.panel.contentView.subviews) if ([view isKindOfClass:NSScrollView.class]) scroll = (NSScrollView *)view;
                    button = nil;
                    for (NSView *taskRow in scroll.documentView.subviews) {
                        for (NSView *view in taskRow.subviews) {
                            if ([view isKindOfClass:TaskButton.class] && [((TaskButton *)view).threadID isEqual:threadID]) button = (TaskButton *)view;
                        }
                    }
                    NSCAssert(button, @"Task must be available for navigation");
                    [button performClick:nil];
                    NSCAssert([controller.removingTasks containsObject:threadID], @"Waiting and completed navigation must start disappearance animation");
                    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:2];
                    while (controller.removingTasks.count && deadline.timeIntervalSinceNow > 0) [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
                    expectedCount--;
                    NSCAssert(controller.tasks.count == expectedCount, @"Waiting and completed navigation must remove the clicked row");
                }
                NSCAssert(controller.panel.frame.size.height < initialHeight, @"Panel must shrink after removal");
                NSCAssert([ReadJSON(@"dismissed.json")[@"preview-input"] isEqual:@"one"], @"Waiting dismissal must persist");
                NSCAssert([ReadJSON(@"dismissed.json")[@"preview-done"] isEqual:@"three:completed"], @"Completed dismissal must persist");
                controller.tasks = @[]; [controller rebuild];
                NSCAssert(!controller.collapsed, @"An explicitly expanded empty panel must keep history reachable");
                controller.collapsed = YES; [controller rebuild];
                controller.tasks = @[@{@"id":@"new", @"status":@"running", @"title":@"新任务"}];
                [controller toggleCollapsed:nil];
                NSCAssert(!controller.collapsed, @"Tasks can expand");
                [controller toggleCollapsed:nil];
                NSCAssert(controller.panel.frame.size.height == 32, @"Collapsed height");
                NSDictionary *incoming = @{@"tasks":@[@{@"id":@"fresh",@"turn":@"next",@"status":@"running",@"title":@"新任务"}]};
                NSData *snapshot = [NSJSONSerialization dataWithJSONObject:incoming options:0 error:NULL];
                [snapshot writeToFile:[DataDirectory() stringByAppendingPathComponent:@"snapshot.json"] atomically:YES];
                controller.dismissed[@"fresh"] = @"next";
                controller.preview = NO;
                [controller refresh];
                NSCAssert(!controller.collapsed && controller.tasks.count == 1, @"New activity must automatically expand");
                controller.preview = YES;
                NSDictionary *completed = @{@"tasks":@[@{@"id":@"fresh",@"turn":@"next",@"status":@"completed",@"title":@"新任务"}]};
                [[NSJSONSerialization dataWithJSONObject:completed options:0 error:NULL] writeToFile:[DataDirectory() stringByAppendingPathComponent:@"snapshot.json"] atomically:YES];
                controller.celebration.settings[@"enabled"] = @YES;
                controller.celebration.settings[@"duration"] = @1;
                NSWindow *previousKey = NSApp.keyWindow;
                controller.preview = NO; [controller refresh]; controller.preview = YES;
                NSCAssert(controller.celebration.overlays.count == 1, @"Completion transition must launch celebration");
                NSPanel *overlay = controller.celebration.overlays.firstObject;
                NSCAssert(fabs(overlay.alphaValue-1) < 0.001, @"Completion window must be fully opaque");
                NSCAssert(overlay.ignoresMouseEvents && !overlay.opaque, @"Artwork must be transparent and click-through");
                NSRect displayFrame = (controller.panel.screen ?: NSScreen.mainScreen).visibleFrame;
                CGFloat targetY = NSMaxY(displayFrame) - NSHeight(displayFrame) / 3;
                NSCAssert(fabs(NSMidX(overlay.frame)-NSMidX(displayFrame)) < 1 && fabs(NSMidY(overlay.frame)-targetY) < 1, @"Celebration must sit one third down the visible display");
                NSCAssert(overlay.frame.size.width <= 440 && overlay.frame.size.height <= 340, @"Completion must use a compact panel");
                CelebrationView *artwork = (CelebrationView *)overlay.contentView.subviews.lastObject;
                NSCAssert([overlay.contentView isKindOfClass:NSVisualEffectView.class] && ((NSVisualEffectView *)overlay.contentView).blendingMode == NSVisualEffectBlendingModeBehindWindow, @"Live completion must use the system frosted background");
                NSVisualEffectView *glass = (NSVisualEffectView *)overlay.contentView;
                NSCAssert(glass.maskImage && glass.layer.cornerRadius >= 25 && artwork.layer.cornerRadius == CelebrationArtworkCornerRadius, @"Backdrop and artwork must share prominent scaled rounded corners");
                NSCAssert(artwork.frame.size.width <= 600 && artwork.frame.size.height <= 460, @"Main artwork must stay compact");
                NSCAssert(artwork.alphaValue == 1, @"Artwork must remain fully opaque");
                NSCAssert([CelebrationMessages() containsObject:artwork.message], @"Completion must draw a random reminder");
                NSString *completionMessage = artwork.message;
                NSInteger firstStyle = artwork.style;
                NSCAssert(firstStyle >= 0 && firstStyle < styleCount, @"A random celebration must resolve to a playable effect");
                NSCAssert(NSApp.keyWindow == previousKey, @"Celebration must preserve keyboard focus");
                controller.preview = NO; [controller refresh]; controller.preview = YES;
                NSCAssert(controller.celebration.overlays.firstObject == overlay, @"Duplicate refresh must not restart celebration");
                NSCAssert([artwork.message isEqual:completionMessage] && artwork.style == firstStyle, @"Redraws and duplicate events must keep the same reminder and effect");
                NSDate *effectDeadline = [NSDate dateWithTimeIntervalSinceNow:1.3];
                while (controller.celebration.overlays.count && effectDeadline.timeIntervalSinceNow > 0) [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
                NSCAssert(!controller.celebration.overlays.count && !controller.celebration.animationTimer, @"Celebration must release windows and timer at deadline");
                [controller.celebration showOnScreen:NSScreen.mainScreen];
                CelebrationView *nextArtwork = (CelebrationView *)controller.celebration.overlays.firstObject.contentView.subviews.lastObject;
                NSCAssert(nextArtwork && nextArtwork.style != firstStyle, @"Consecutive random celebrations must use different effects");
                [controller.celebration stop];
                controller.celebration.settings[@"enabled"] = @NO;
                [controller.celebration showOnScreen:NSScreen.mainScreen];
                NSCAssert(!controller.celebration.overlays.count, @"Disabled celebration must stay hidden");
                BOOL wasPanelVisible = controller.panel.visible;
                [controller.statusItem.button performClick:nil];
                NSCAssert(controller.celebration.settingsWindow.visible && [controller.celebration.settingsWindow.title containsString:@"主面板"], @"Menu bar click opens the main panel");
                NSCAssert(controller.panel.visible == wasPanelVisible, @"Opening the control panel preserves the floating panel visibility");
                NSMenu *statusMenu = [controller statusMenu];
                NSCAssert(statusMenu.numberOfItems >= 4, @"Status menu must expose main panel, quick toggles, update check and quit");
                NSCAssert(statusMenu.itemArray.firstObject.action == @selector(showMainPanel:) && statusMenu.itemArray.lastObject.action == @selector(quitApplication:), @"Status menu must start with main panel and end with quit");
                NSPopUpButton *themeControl = nil;
                for (NSView *view in controller.celebration.settingsWindow.contentView.subviews) {
                    if ([view isKindOfClass:NSPopUpButton.class] && [(NSPopUpButton *)view action] == @selector(changeTheme:))
                        themeControl = (NSPopUpButton *)view;
                }
                NSCAssert(themeControl.numberOfItems == 3 && themeControl.indexOfSelectedItem == PanelThemeDark, @"The main panel initially selects dark from all three themes");
                [themeControl selectItemAtIndex:PanelThemeLight];
                [themeControl sendAction:themeControl.action to:themeControl.target];
                NSCAssert(!PanelIsDark(controller.panel.effectiveAppearance) &&
                    !PanelIsDark(controller.celebration.settingsWindow.effectiveAppearance), @"Light applies to both windows immediately");
                NSMenu *themeMenu = [controller.panel.contentView.menu itemWithTitle:@"界面主题"].submenu;
                NSCAssert(themeMenu.itemArray[PanelThemeLight].state == NSControlStateValueOn, @"The floating menu tracks selection in the main panel");
                NSMenuItem *systemTheme = themeMenu.itemArray[PanelThemeSystem];
                [NSApp sendAction:systemTheme.action to:systemTheme.target from:systemTheme];
                CelebrationController *themeRestored = [[CelebrationController alloc] initWithDirectory:DataDirectory()];
                NSCAssert(NSApp.appearance == nil && themeControl.indexOfSelectedItem == PanelThemeSystem &&
                    [themeRestored.settings[@"theme"] integerValue] == PanelThemeSystem, @"System theme follows macOS and persists from the floating menu");
                [themeControl selectItemAtIndex:PanelThemeDark];
                [themeControl sendAction:themeControl.action to:themeControl.target];
                NSButton *statusControl = nil;
                NSButton *historyButton = nil;
                NSButton *integrationsButton = nil;
                NSButton *antigravityButton = nil;
                NSButton *quitButton = nil;
                for (NSView *view in controller.celebration.settingsWindow.contentView.subviews) {
                    if ([view isKindOfClass:NSButton.class] && view.tag == 6) statusControl = (NSButton *)view;
                    if (![view isKindOfClass:NSButton.class]) continue;
                    NSButton *button = (NSButton *)view;
                    if (button.action == @selector(showHistory:)) historyButton = button;
                    if (button.action == @selector(showIntegrations:)) integrationsButton = button;
                    if (button.action == @selector(requestAntigravityAccess:)) antigravityButton = button;
                    if (button.action == @selector(quitApplication:)) quitButton = button;
                }
                NSCAssert(controller.floatingVisibilityButton && historyButton && integrationsButton && quitButton, @"The main panel must expose the functionality directly");
                NSCAssert([antigravityButton.title hasPrefix:@"辅助功能"] && antigravityButton.enabled &&
                          NSContainsRect(antigravityButton.superview.bounds,antigravityButton.frame),
                          @"The main panel must show the unified accessibility authorization button with live status");
                [historyButton performClick:nil];
                NSCAssert(controller.panel.visible && controller.showingHistory && !controller.collapsed, @"History opens an expanded visible list");
                [controller.floatingVisibilityButton performClick:nil];
                NSCAssert(!controller.panel.visible, @"The main panel can hide the floating task list");
                [controller.floatingVisibilityButton performClick:nil];
                NSCAssert(controller.panel.visible, @"The main panel can restore the floating task list");
                [integrationsButton performClick:nil];
                NSCAssert(controller.integrationsWindow.visible, @"Compatibility is accessible from the main panel");
                BOOL hasAntigravityAccess = NO;
                for (NSView *view in controller.integrationsWindow.contentView.subviews) {
                    if ([view isKindOfClass:NSButton.class] && [(NSButton *)view action] == @selector(requestAntigravityAccess:)) hasAntigravityAccess = YES;
                }
                NSCAssert(hasAntigravityAccess, @"Compatibility must offer the same Antigravity authorization action");
                [controller.integrationsWindow orderOut:nil];
                NSCAssert(statusControl && controller.statusItem, @"Status item must be enabled by default and configurable");
                statusControl.state = NSControlStateValueOff;
                [controller.celebration changeSetting:statusControl];
                NSCAssert(!controller.statusItem, @"Disabling status entry must remove it immediately");
                NSCAssert(!controller.floatingVisibilityButton.enabled && controller.panel.visible, @"Keep a route to the main panel when the menu icon is hidden");
                CelebrationController *hiddenStatus = [[CelebrationController alloc] initWithDirectory:DataDirectory()];
                NSCAssert(![hiddenStatus.settings[@"showStatusItem"] boolValue], @"Hidden status setting must survive restart");
                [controller rebuild];
                NSCAssert(!controller.statusItem, @"Task refresh must respect hidden status entry");
                NSMenuItem *fallbackSettings = controller.panel.contentView.menu.itemArray.firstObject;
                NSCAssert(controller.panel.contentView.menu.numberOfItems >= 6 && fallbackSettings.target == controller && fallbackSettings.action == @selector(showMainPanel:), @"Floating panel background provides main panel, theme selector, quick toggles and quit");
                NSCAssert(UpdaterCompareVersions(@"0.4.0", @"0.3.8") == NSOrderedDescending && UpdaterCompareVersions(@"0.3.8", @"0.3.8") == NSOrderedSame, @"Updater semantic version comparison must work");
                statusControl.state = NSControlStateValueOn;
                [controller.celebration changeSetting:statusControl];
                NSCAssert(controller.statusItem && controller.statusItem.button.target == controller, @"Enabling status entry must restore working controls");
                NSStatusItem *restoredItem = controller.statusItem;
                [controller updateStatusItemVisibility];
                NSCAssert(controller.statusItem == restoredItem, @"Repeated updates must reuse the status entry");
                CelebrationController *visibleStatus = [[CelebrationController alloc] initWithDirectory:DataDirectory()];
                NSCAssert([visibleStatus.settings[@"showStatusItem"] boolValue], @"Visible status setting must persist");
                puts("Status item passed default visibility, immediate toggling, persistence, refresh and floating-panel settings access");
                NSCAssert(!controller.celebration.settings[@"opacity"], @"Legacy opacity must be ignored");
                NSSlider *durationControl = nil;
                for (NSView *view in controller.celebration.settingsWindow.contentView.subviews) if ([view isKindOfClass:NSSlider.class] && view.tag == 2) durationControl = (NSSlider *)view;
                durationControl.doubleValue = 4;
                [controller.celebration changeSetting:durationControl];
                CelebrationView *durationPreview = controller.celebration.previewView;
                NSCAssert(durationControl.maxValue == 4 && fabs(durationPreview.duration-3.90) < 0.001, @"Duration control and automatic preview must support four seconds");
                CelebrationController *restored = [[CelebrationController alloc] initWithDirectory:DataDirectory()];
                NSCAssert([restored.settings[@"duration"] doubleValue] == 4 && ![restored.settings[@"enabled"] boolValue], @"Settings must persist and restore");
                NSCAssert([restored.settings[@"style"] integerValue] == CelebrationRandomStyle, @"Random selection must persist");
                NSPopUpButton *styleControl = nil;
                for (NSView *view in controller.celebration.settingsWindow.contentView.subviews)
                    if ([view isKindOfClass:NSPopUpButton.class] && view.tag == 5) styleControl = (NSPopUpButton *)view;
                NSCAssert(styleControl.numberOfItems == styleCount + 1 && [styleControl.titleOfSelectedItem isEqual:@"随机"], @"Settings must default to random and list each fixed effect");
                controller.celebration.settings[@"duration"] = @1;
                for (NSInteger style=0;style<styleCount;style++) {
                    NSString *previousMessage = controller.celebration.previewView.message;
                    NSWindow *keyBeforeEffect = NSApp.keyWindow;
                    [styleControl selectItemAtIndex:style + 1];
                    [controller.celebration changeSetting:styleControl];
                    CelebrationController *selection = [[CelebrationController alloc] initWithDirectory:DataDirectory()];
                    NSCAssert([selection.settings[@"style"] integerValue] == style, @"Every effect must survive settings reload");
                    CelebrationView *preview = controller.celebration.previewView;
                    NSCAssert(!controller.celebration.overlays.count && controller.celebration.previewTimer && preview.style == style, @"Settings must preview inline without opening desktop overlays");
                    NSCAssert(![preview.message isEqual:previousMessage] && ![selection.settings[@"enabled"] boolValue], @"Preview must draw fresh copy and preserve the completion switch");
                    NSCAssert(NSApp.keyWindow == keyBeforeEffect, @"Settings preview must preserve focus");
                    NSCAssert(preview.layer.cornerRadius == CelebrationArtworkCornerRadius && ((NSVisualEffectView *)preview.superview).maskImage, @"Inline preview must use the same rounded mask as live playback");
                    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:1.2];
                    while (controller.celebration.previewTimer && deadline.timeIntervalSinceNow > 0)
                        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.005]];
                    NSCAssert(!controller.celebration.previewTimer && preview.stillFrame, @"Inline preview must stop its timer and retain a visible final frame");
                }
                controller.celebration.settings[@"enabled"] = @YES;
                [controller.celebration showOnScreen:NSScreen.mainScreen];
                CelebrationView *fixedArtwork = (CelebrationView *)controller.celebration.overlays.firstObject.contentView.subviews.lastObject;
                NSCAssert(fixedArtwork && fixedArtwork.style == styleCount - 1, @"A fixed choice must be used for live playback");
                [styleControl selectItemAtIndex:0];
                [controller.celebration changeSetting:styleControl];
                NSInteger previewStyle = controller.celebration.previewView.style;
                [controller.celebration preview:nil];
                NSCAssert(controller.celebration.previewView.style != previewStyle, @"Replaying a random preview must draw a different effect");
                puts("Random and fixed effects passed selection, persistence, preview and live playback");
                [controller.celebration.settingsWindow orderOut:nil];
                [controller.panel orderOut:nil];
                controller.showingHistory = NO;
                controller.signature = nil;
                controller.tasks = @[];
                controller.preview = NO; [controller refresh]; controller.preview = YES;
                NSCAssert(!controller.celebration.overlays.count, @"Restored completed tasks must not celebrate at startup");
                controller.celebration.settings[@"enabled"] = @YES;
                controller.celebration.settings[@"allScreens"] = @YES;
                controller.celebration.settings[@"duration"] = @4;
                [controller.celebration showOnScreen:NSScreen.mainScreen];
                NSCAssert(controller.celebration.overlays.count == NSScreen.screens.count, @"All-screen setting must cover each connected screen");
                CelebrationView *firstArtwork = (CelebrationView *)controller.celebration.overlays.firstObject.contentView.subviews.lastObject;
                for (NSPanel *displayOverlay in controller.celebration.overlays) {
                    CelebrationView *view = (CelebrationView *)displayOverlay.contentView.subviews.lastObject;
                    NSCAssert([view.message isEqual:firstArtwork.message] && view.style == firstArtwork.style, @"All screens must share the same reminder and effect for one completion");
                }
                CFTimeInterval fullStart = CACurrentMediaTime();
                NSDate *fullDeadline = [NSDate dateWithTimeIntervalSinceNow:4.15];
                while (controller.celebration.overlays.count && fullDeadline.timeIntervalSinceNow > 0) [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.005]];
                NSCAssert(!controller.celebration.overlays.count && CACurrentMediaTime()-fullStart < 4, @"Maximum duration must clean up within four seconds");
                printf("Maximum-duration playback cleaned up in %.3f seconds across %lu screen(s)\n", CACurrentMediaTime()-fullStart, (unsigned long)NSScreen.screens.count);
                puts("Celebration passed: completion transition, compact frosted panel, upper-third placement, click-through, focus preservation, duplicate suppression, timed cleanup, disabled mode and persistent settings");
                puts("Native UI passed: three status symbols, navigation animation, persistent removal, auto collapse and expansion");
                [controller.panel orderOut:nil];
                return 0;
            }
            NSBitmapImageRep *rep = [controller.panel.contentView bitmapImageRepForCachingDisplayInRect:controller.panel.contentView.bounds];
            [controller.panel.contentView cacheDisplayInRect:controller.panel.contentView.bounds toBitmapImageRep:rep];
            NSString *path = args.count > 2 ? args[2] : @"/tmp/task-panel-preview.png";
            [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES];
            [controller.panel orderOut:nil];
            return 0;
        }
        [NSApp run];
    }
    return 0;
}
