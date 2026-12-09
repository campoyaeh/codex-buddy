// Included in NativeTests after the production Controller implementation for white-box lifecycle checks.
#import "SettingsStore.h"
#import "MonitorSupervisor.h"
#import "InputMirrorHistoryStore.h"
#import "InputMirrorCandidates.h"
@interface NativeMonitorCounter : MonitorSupervisor
@property(nonatomic) NSUInteger ticks;
@end
@implementation NativeMonitorCounter
- (void)tick { self.ticks++; }
@end
@interface NativePanelProbe : PanelController
@property(nonatomic, strong) NSMutableArray *messages;
@end
@implementation NativePanelProbe
- (void)rebuild { }
- (void)showToast:(NSString *)message isError:(BOOL)isError duration:(NSTimeInterval)duration {
    if (!self.messages) self.messages=NSMutableArray.new;[self.messages addObject:@{@"message":message,@"error":@(isError)}];
}
@end
@interface NativeMirrorProbe : InputMirrorController
@end
@implementation NativeMirrorProbe
- (void)hidePanel { }
@end
// Only external AX IO is substituted. The resolver, content guards and acknowledgement run unchanged.
@interface FixtureSubmissionReader : IMAXSubmissionReader
@property(nonatomic, strong) NSMutableDictionary *nodes;
@property(nonatomic, strong) id focus;
@property(nonatomic, copy) NSString *observedWorkspace;
@property(nonatomic) pid_t observedPID;
@property(nonatomic) AXError focusError;
@end
@implementation FixtureSubmissionReader
- (instancetype)init { if ((self=[super init])) self.nodes=NSMutableDictionary.new; return self; }
- (NSMutableDictionary *)node:(id)element { return self.nodes[[NSValue valueWithPointer:(__bridge void *)element]]; }
- (void)setNode:(NSDictionary *)data element:(id)element { self.nodes[[NSValue valueWithPointer:(__bridge void *)element]]=[data mutableCopy]; }
- (id)attribute:(CFStringRef)attribute ofElement:(id)element error:(AXError *)error {
    if(CFEqual(attribute,kAXFocusedUIElementAttribute)){if(error)*error=self.focusError;return IMAxErrorIsAllowedMissing(self.focusError) ? self.focus : nil;}
    NSDictionary *node=[self node:element];NSString *key=(__bridge NSString *)attribute;
    NSNumber *failure=node[[key stringByAppendingString:@"Error"]];
    id value=node[key];if(error)*error=failure ? failure.intValue : value ? kAXErrorSuccess : kAXErrorAttributeUnsupported;
    return failure && failure.intValue!=kAXErrorSuccess ? nil : value;
}
- (id)focusedElementForPID:(pid_t)pid error:(AXError *)error { if(error)*error=self.focusError;return self.focus; }
- (id)windowForElement:(id)element error:(AXError *)error { if(error)*error=[[self node:element][@"windowError"] intValue];return [self node:element][@"window"]; }
- (BOOL)isEditable:(id)element error:(AXError *)error { if(error)*error=[[self node:element][@"editableError"] intValue];return [[self node:element][@"editable"] boolValue]; }
- (NSString *)contextForElement:(id)element pid:(pid_t)pid workspace:(NSString *)workspace error:(AXError *)error {
    if(error)*error=[[self node:element][@"contextError"] intValue];
    self.observedWorkspace=workspace;self.observedPID=pid;return [self node:element][@"context"];
}
- (NSString *)textForElement:(id)element error:(AXError *)error {
    if(error)*error=[[self node:element][@"textError"] intValue];
    if([[self node:element][@"nilText"] boolValue])return nil;
    if ([self node:element][@"textError"]) return [self node:element][@"AXValue"] ?: @"";
    if ([self node:element][@"readback"]) return [self node:element][@"readback"];
    return [super textForElement:element error:error];
}
@end

@interface FixtureRawSubmissionReader : FixtureSubmissionReader
@end
@implementation FixtureRawSubmissionReader
- (id)focusedElementForPID:(pid_t)pid error:(AXError *)error {
    id (*production)(id,SEL,pid_t,AXError *)=(void *)[IMAXSubmissionReader instanceMethodForSelector:_cmd];
    return production(self,_cmd,pid,error);
}
- (id)windowForElement:(id)element error:(AXError *)error {
    id (*production)(id,SEL,id,AXError *)=(void *)[IMAXSubmissionReader instanceMethodForSelector:_cmd];
    return production(self,_cmd,element,error);
}
- (BOOL)isEditable:(id)element error:(AXError *)error {
    BOOL (*production)(id,SEL,id,AXError *)=(void *)[IMAXSubmissionReader instanceMethodForSelector:_cmd];
    return production(self,_cmd,element,error);
}
- (NSString *)contextForElement:(id)element pid:(pid_t)pid workspace:(NSString *)workspace error:(AXError *)error {
    id (*production)(id,SEL,id,pid_t,id,AXError *)=(void *)[IMAXSubmissionReader instanceMethodForSelector:_cmd];
    return production(self,_cmd,element,pid,workspace,error);
}
- (NSString *)textForElement:(id)element error:(AXError *)error {
    id (*production)(id,SEL,id,AXError *)=(void *)[IMAXSubmissionReader instanceMethodForSelector:_cmd];
    return production(self,_cmd,element,error);
}
@end

@interface FixtureDelayedAckReader : FixtureRawSubmissionReader
@property(nonatomic) BOOL delayNextRole;
@end
@implementation FixtureDelayedAckReader
- (id)attribute:(CFStringRef)attribute ofElement:(id)element error:(AXError *)error {
    if (self.delayNextRole && CFEqual(attribute, kAXRoleAttribute)) {
        self.delayNextRole = NO;
        usleep(90000);
    }
    return [super attribute:attribute ofElement:element error:error];
}
@end

// No AppKit windows or real input events: exercise the production sync state machine
// against a controllable editor and a private pasteboard, including delayed readback.
@interface NativeEditorProbe : NSObject {
    NSMutableString *_backingText;
}
@property(nonatomic, copy) NSString *string;
@property(nonatomic) NSRange selectedRange;
@property(nonatomic) BOOL hasMarkedText;
@end
@implementation NativeEditorProbe
- (void)setNeedsDisplay:(BOOL)display { }
- (void)applyUndoableReplacementInRange:(NSRange)range withString:(NSString *)text newSelection:(NSRange)selection {
    self.string = [self.string stringByReplacingCharactersInRange:range withString:text];
    self.selectedRange = selection;
}
- (id)typingOverlay { return nil; }
- (BOOL)typingMotionEnabled { return NO; }
// NSTextView exposes mutable text storage; setString mutates that same object.
// Snapshot the setter argument first so self-assignment and immutable fixture input stay safe.
- (NSString *)string { return _backingText; }
- (void)setString:(NSString *)string {
    NSString *snapshot=[string copy] ?: @"";
    if (!_backingText) _backingText=[snapshot mutableCopy];
    else [_backingText setString:snapshot];
}
@end
@interface NativeInjectionProbe : NativeMirrorProbe
@property(nonatomic, strong) NSPasteboard *privateBoard;
@property(nonatomic, strong) id focusedWindow;
@property(nonatomic, copy) NSString *nativeValue;
@property(nonatomic) BOOL acceptsAXWrite;
@property(nonatomic) AXError readError;
@property(nonatomic) AXError readErrorAfterPaste;
@property(nonatomic) BOOL acceptsPaste;
@property(nonatomic) BOOL acceptsTextEvents;
@property(nonatomic) NSUInteger textEvents;
@property(nonatomic) NSUInteger triggerTextEvents;
@property(nonatomic) NSUInteger readsAfterText;
@property(nonatomic) NSUInteger delayedTextReads;
@property(nonatomic) BOOL inputFocused;
@property(nonatomic) BOOL targetApplicationFrontmost;
@property(nonatomic) NSUInteger activationCount;
@property(nonatomic) NSUInteger allKeys;
@property(nonatomic) NSUInteger selectionKeys;
@property(nonatomic) NSUInteger pasteKeys;
@property(nonatomic) NSUInteger deleteKeys;
@property(nonatomic) NSUInteger returnKeys;
@property(nonatomic) NSUInteger sentRecords;
@property(nonatomic) NSUInteger unsentRecords;
@property(nonatomic) NSUInteger failurePresentations;
@property(nonatomic) BOOL failureReceivedKeyboard;
@property(nonatomic) BOOL sentBeforeReadback;
@property(nonatomic) NSUInteger readsAfterPaste;
@property(nonatomic) NSUInteger delayedPasteReads;
@property(nonatomic) IMAXSubmitResult submissionResult;
@property(nonatomic) BOOL consumesSubmission;
@property(nonatomic) BOOL usesProductionReadback;
@property(nonatomic) BOOL usesProductionSyncRead;
@property(nonatomic, copy) void (^onPostKey)(CGKeyCode key, CGEventFlags flags);
@property(nonatomic) NSUInteger delayedConsumptionChecks;
@property(nonatomic) NSUInteger consumptionChecks;
@property(nonatomic) NSUInteger submissionRequests;
@property(nonatomic) NSUInteger dispatchedPresses;
@property(nonatomic) NSUInteger menuPasteRequests;
@property(nonatomic) BOOL acceptsMenuPaste;
@property(nonatomic) BOOL silentAXWriteNoop;
@property(nonatomic, copy) NSString *nativeValueAfterPIDPaste;
@property(nonatomic, copy) NSArray<NSNumber *> *submissionResults;
@property(nonatomic, strong) NSMutableArray<NSNumber *> *submissionAttemptTimes;
@end
@implementation NativeInjectionProbe
- (BOOL)canWriteSyncValue:(AXUIElementRef)element { return self.acceptsAXWrite; }
- (BOOL)canWriteSyncSelection:(AXUIElementRef)element { return NO; }
- (id)focusedSyncWindowForPID:(pid_t)pid { return self.focusedWindow; }
- (BOOL)syncWindowMatches:(id)window pid:(pid_t)pid { return self.targetApplicationFrontmost && window && [window isEqual:self.focusedWindow]; }
- (BOOL)syncTargetApplicationIsFrontmost:(pid_t)pid { return self.targetApplicationFrontmost; }
- (BOOL)syncInputIsFocused:(AXUIElementRef)element pid:(pid_t)pid { return self.inputFocused; }
- (void)activateSyncTarget:(AXUIElementRef)element pid:(pid_t)pid { self.activationCount++; }
- (NSString *)readSyncText:(AXUIElementRef)element {
    if (self.pasteKeys && self.readsAfterPaste++ < self.delayedPasteReads) return @"stale value";
    if (self.textEvents && self.readsAfterText++ < self.delayedTextReads) return @"stale native query";
    return self.nativeValue;
}
- (NSString *)readSyncText:(AXUIElementRef)element error:(AXError *)error {
    if (self.usesProductionSyncRead) return [super readSyncText:element error:error];
    AXError status = self.pasteKeys && self.readErrorAfterPaste ? self.readErrorAfterPaste : self.readError;
    if (error) *error = status;
    return status == kAXErrorSuccess ? ([self readSyncText:element] ?: @"") : nil;
}
- (BOOL)writeSyncText:(NSString *)text element:(AXUIElementRef)element {
    if (self.acceptsAXWrite && !self.silentAXWriteNoop) self.nativeValue=text;
    return self.acceptsAXWrite;
}
- (void)postSyncKey:(CGKeyCode)key flags:(CGEventFlags)flags pid:(pid_t)pid {
    self.allKeys++;
    if (key==kVK_ANSI_A && (flags & kCGEventFlagMaskCommand)) self.selectionKeys++;
    if (key==kVK_Delete) { self.deleteKeys++;self.nativeValue=@""; }
    if (key==kVK_ANSI_V && (flags & kCGEventFlagMaskCommand)) {
        self.pasteKeys++;
        if (self.acceptsPaste) self.nativeValue=self.nativeValueAfterPIDPaste ?: [self.privateBoard stringForType:NSPasteboardTypeString] ?: @"";
    }
    if (key==kVK_Return) {
        self.returnKeys++;
        self.sentBeforeReadback = ![self.nativeValue isEqualToString:self.textView.string];
    }
    if (self.onPostKey) self.onPostKey(key, flags);
}
- (void)postSyncText:(NSString *)text asKeyCodes:(BOOL)keyCodes pid:(pid_t)pid {
    self.textEvents++;
    if (keyCodes) self.triggerTextEvents++;
    if (self.acceptsTextEvents) self.nativeValue=[self.nativeValue stringByAppendingString:text];
}
- (id)resolvedSyncInput:(id)element pid:(pid_t)pid window:(id)window { return self.inputFocused ? element : nil; }
- (IMAXSubmitResult)pressSyncSubmitButton:(AXUIElementRef)element pid:(pid_t)pid window:(id)window {
    if (!self.submissionAttemptTimes) self.submissionAttemptTimes=NSMutableArray.new;
    [self.submissionAttemptTimes addObject:@(NSProcessInfo.processInfo.systemUptime)];
    NSUInteger index=self.submissionRequests++;
    IMAXSubmitResult result=index<self.submissionResults.count ? self.submissionResults[index].integerValue : self.submissionResult;
    if (result==IMAXSubmitDispatched) {
        self.dispatchedPresses++;
        self.sentBeforeReadback=!IMNormalizedSyncTextMatches(self.textView.string,self.nativeValue,self.confirmedChipSet,self.confirmedChipAliases);
    }
    return result;
}
- (IMAXSubmissionReader *)submissionAXReader {
    FixtureSubmissionReader *reader=FixtureSubmissionReader.new;
    id element=(__bridge id)self.targetElement;
    if (element) [reader setNode:@{@"window":self.targetWindow ?: @"missing",@"editable":@YES,@"AXRole":@"AXTextArea",@"context":self.targetDraftContextKey ?: @""} element:element];
    reader.focus=self.inputFocused ? element : nil;
    return reader;
}
- (BOOL)syncSubmissionWasConsumed:(AXUIElementRef)element pid:(pid_t)pid window:(id)window {
    if (self.usesProductionReadback) return [super syncSubmissionWasConsumed:element pid:pid window:window];
    self.consumptionChecks++;
    return self.consumesSubmission && self.consumptionChecks>self.delayedConsumptionChecks;
}
- (BOOL)pasteSyncTextUsingMenu:(NSString *)text pid:(pid_t)pid context:(IMAttachmentReplayContext *)context {
    self.menuPasteRequests++;
    if (self.acceptsMenuPaste) self.nativeValue=text;
    return self.acceptsMenuPaste;
}
- (NSPasteboard *)syncPasteboard { return self.privateBoard; }
- (void)showPanelAndFocus:(BOOL)focus { self.failurePresentations++; self.failureReceivedKeyboard = focus; }
- (void)updateHeaderSummaryLabelForText:(NSString *)text { }
- (void)updatePlaceholderVisibility { }
- (void)refreshHistoryQuickPillAppearance { }
- (void)rebuildAttachmentStripUI { }
- (void)adjustHeightToFitContentAnimated:(BOOL)animated { }
- (void)captureCurrentInputToHistoryAsSent:(BOOL)sent markUnreadAlert:(BOOL)alert endSession:(BOOL)end {
    if (sent) self.sentRecords++; else self.unsentRecords++;
}
@end
@interface NativeNilEmptyProbe : NativeInjectionProbe
@end
@implementation NativeNilEmptyProbe
- (NSString *)readSyncText:(AXUIElementRef)element {
    NSString *value = [super readSyncText:element];
    return value.length ? value : nil;
}
@end
@interface NativePasteFailureProbe : NativeInjectionProbe
@end
@implementation NativePasteFailureProbe
- (BOOL)pasteSyncText:(NSString *)text pid:(pid_t)pid context:(IMAttachmentReplayContext *)context { return NO; }
@end

@interface NativeChipInjectionProbe : NativeInjectionProbe
@property(nonatomic) BOOL replaceNextPaste;
@property(nonatomic) NSUInteger boundChips;
@end
@implementation NativeChipInjectionProbe
- (void)postSyncKey:(CGKeyCode)key flags:(CGEventFlags)flags pid:(pid_t)pid {
    if (key==kVK_ANSI_A && (flags & kCGEventFlagMaskCommand)) self.replaceNextPaste=YES;
    if (key==kVK_ANSI_V && (flags & kCGEventFlagMaskCommand)) {
        self.allKeys++;self.pasteKeys++;
        NSString *pasted=[self.privateBoard stringForType:NSPasteboardTypeString] ?: @"";
        self.nativeValue=self.replaceNextPaste ? pasted : [self.nativeValue stringByAppendingString:pasted];
        self.replaceNextPaste=NO;return;
    }
    [super postSyncKey:key flags:flags pid:pid];
    if (key==kVK_Tab) {
        if ([self.nativeValue containsString:@"$prod-rd"]) {
            self.nativeValue=[self.nativeValue stringByReplacingOccurrencesOfString:@"$prod-rd" withString:@"产品研发 "];
            self.boundChips++;
        }
    }
    if (key==kVK_Return) self.sentBeforeReadback=!IMNativeChipTextMatches(self.textView.string,self.nativeValue,self.confirmedChipSet,self.confirmedChipAliases);
}
@end
@interface NativeAttachmentOnlyProbe : NativeInjectionProbe
@end
@implementation NativeAttachmentOnlyProbe
- (BOOL)syncSubmissionWasConsumed:(AXUIElementRef)element pid:(pid_t)pid window:(id)window {
    // Exercise the production empty-before-submit guard before any AX IO can run.
    SEL selector=@selector(syncSubmissionWasConsumed:pid:window:);
    BOOL (*production)(id,SEL,AXUIElementRef,pid_t,id)=(void *)[InputMirrorController instanceMethodForSelector:selector];
    return production(self,selector,element,pid,window);
}
@end
static NativeInjectionProbe *InjectionFixtureForClass(Class fixtureClass, NSString *text) {
    NativeInjectionProbe *probe=[fixtureClass alloc];
    NativeEditorProbe *editor=NativeEditorProbe.new;editor.string=text;editor.selectedRange=NSMakeRange(text.length,0);
    probe.textView=(id)editor;
    probe.pendingAttachmentList=NSMutableArray.new;probe.unsyncedDrafts=NSMutableDictionary.new;
    probe.confirmedChipSet=NSMutableSet.new;probe.confirmedChipAliases=NSMutableDictionary.new;probe.candidateGate=IMCandidateRequestGate.new;
    probe.targetBundleID=@"invalid.local.injection-fixture";probe.targetAppName=@"Isolated editor";
    probe.targetPID=999999;probe.targetElement=AXUIElementCreateApplication(probe.targetPID);
    probe.targetWindow=@"original-window";probe.focusedWindow=probe.targetWindow;
    probe.inputFocused=YES;probe.weakScopeContinuity=YES;probe.targetApplicationFrontmost=YES;probe.nativeValue=@"";probe.lastSyncedToTargetText=@"";
    probe.syncAttachmentContext = IMAttachmentReplayContext.new;
    probe.syncAttachmentContext.phase = IMSyncCommitted;
    probe.syncAttachmentContext.cleaned = YES;
    probe.hasLocalEditsPendingSync=YES;probe.acceptsPaste=YES;probe.acceptsTextEvents=YES;
    probe.submissionResult=IMAXSubmitDispatched;probe.consumesSubmission=YES;
    probe.privateBoard=NSPasteboard.pasteboardWithUniqueName;
    [probe.privateBoard clearContents];[probe.privateBoard setString:@"original user clipboard" forType:NSPasteboardTypeString];
    return probe;
}
static NativeInjectionProbe *InjectionFixture(NSString *text) { return InjectionFixtureForClass(NativeInjectionProbe.class,text); }
@interface NativeAcknowledgementProbe : NativeInjectionProbe
@property(nonatomic, strong) FixtureSubmissionReader *reader;
@property(nonatomic, copy) void (^onDispatch)(NativeAcknowledgementProbe *);
@end
@implementation NativeAcknowledgementProbe
- (void)startMonitoring { }
- (void)stopMonitoring { }
- (IMAXSubmissionReader *)submissionAXReader { return self.reader; }
- (IMAXSubmitResult)pressSyncSubmitButton:(AXUIElementRef)element pid:(pid_t)pid window:(id)window {
    IMAXSubmitResult result=[super pressSyncSubmitButton:element pid:pid window:window];
    if(result==IMAXSubmitDispatched && self.onDispatch)self.onDispatch(self);
    return result;
}
- (InputMirrorHistoryEntry *)upsertHistoryText:(NSString *)text appName:(NSString *)appName bundleID:(NSString *)bundleID
    wasSent:(BOOL)sent timestamp:(NSTimeInterval)timestamp sessionID:(NSString *)sessionID {
    if(sent)self.sentRecords++;
    InputMirrorHistoryEntry *entry=InputMirrorHistoryEntry.new;entry.text=text;entry.wasSent=sent;return entry;
}
@end
static void SetAcknowledgementTarget(NativeAcknowledgementProbe *probe, BOOL remount, NSString *focusKind, NSString *value, NSNumber *count) {
    FixtureSubmissionReader *r=probe.reader;
    id original=(__bridge id)probe.targetElement, window=probe.focusedWindow;
    id current=remount ? @"replacement-editor" : original;
    NSString *context=probe.targetDraftContextKey ?: @"";
    [r setNode:@{@"AXRole":@"AXWindow",@"window":window,@"AXChildren":@[@"web-area"]} element:window];
    [r setNode:@{@"AXRole":@"AXWebArea",@"window":window,@"AXParent":window,@"AXChildren":@[@"composer-group"]} element:@"web-area"];
    [r setNode:@{@"AXRole":@"AXGroup",@"window":window,@"AXParent":@"web-area",@"AXChildren":@[current,@"stop-button"]} element:@"composer-group"];
    [r setNode:@{@"AXRole":@"AXButton",@"AXTitle":@"Stop",@"window":window,@"AXParent":@"composer-group"} element:@"stop-button"];
    if(remount)[r setNode:@{@"AXRole":@"AXUnknown",@"editable":@NO} element:original];
    NSMutableDictionary *node=[@{@"AXRole":@"AXTextArea",@"window":window,@"editable":@YES,@"context":context,
        @"AXParent":@"composer-group",@"AXChildren":@[],@"AXValue":value} mutableCopy];
    if(count)node[@"AXNumberOfCharacters"]=count;
    [r setNode:node element:current];
    r.focus=[focusKind isEqual:@"editor"] ? current : [focusKind isEqual:@"stop"] ? @"stop-button" : [focusKind isEqual:@"web"] ? @"web-area" : nil;
}
static NativeAcknowledgementProbe *AcknowledgementFixture(NSString *scope) {
    NativeAcknowledgementProbe *probe=(id)InjectionFixtureForClass(NativeAcknowledgementProbe.class,@"隔离回车确认：中文 emoji 👩‍💻\n第二行");
    probe.usesProductionReadback=YES;probe.reader=FixtureSubmissionReader.new;
    probe.targetBundleID=@"com.openai.codex";probe.targetAppName=@"Codex";probe.targetDraftContextKey=scope;
    probe.cachedWorkspaceRoot=@"/isolated/ExampleWorkspace";
    SetAcknowledgementTarget(probe,NO,@"editor",probe.textView.string,@(probe.textView.string.length));
    return probe;
}

@interface NativeDraftPanelProbe : NSObject
@property(nonatomic, getter=isVisible) BOOL visible;
@end
@implementation NativeDraftPanelProbe
- (BOOL)isKeyWindow { return NO; }
@end
@interface NativeDraftProbe : NativeInjectionProbe
@property(nonatomic, strong) NSMutableArray<NSDictionary *> *draftArchives;
@end
@implementation NativeDraftProbe
- (void)updateMirroredText:(NSString *)text selection:(NSRange)selection appName:(NSString *)name appIcon:(NSImage *)icon {
    NSString *snapshot=[text copy];
    self.mirroredText=snapshot;self.mirroredSelection=selection;self.targetAppName=name;
    [self.textView setString:snapshot];[self.textView setSelectedRange:selection];
}
- (InputMirrorHistoryEntry *)recordHistoryText:(NSString *)text appName:(NSString *)name bundleID:(NSString *)bundleID wasSent:(BOOL)sent timestamp:(NSTimeInterval)timestamp {
    if (!self.draftArchives) self.draftArchives=NSMutableArray.new;
    [self.draftArchives addObject:@{@"text":[text copy] ?: @"",@"app":name ?: @"",@"bundle":bundleID ?: @"",@"sent":@(sent)}];
    InputMirrorHistoryEntry *entry=InputMirrorHistoryEntry.new;entry.identifier=NSUUID.UUID.UUIDString;
    entry.text=text;entry.appName=name;entry.bundleID=bundleID;entry.wasSent=sent;return entry;
}
- (void)captureCurrentInputToHistoryAsSent:(BOOL)sent markUnreadAlert:(BOOL)alert endSession:(BOOL)end {
    [super captureCurrentInputToHistoryAsSent:sent markUnreadAlert:alert endSession:end];
    if (self.textView.string.length) {
        InputMirrorHistoryEntry *entry=[self recordHistoryText:self.textView.string appName:self.targetAppName bundleID:self.targetBundleID wasSent:sent timestamp:0];
        self.activeSessionHistoryID=end ? nil : entry.identifier;
        InputMirrorDraft *draft=self.unsyncedDrafts[[self currentDraftKey]];if (draft) draft.historyEntryID=entry.identifier;
    } else if (end) self.activeSessionHistoryID=nil;
}
@end
@interface NativeStoredDraftProbe : NativeDraftProbe
@end
@implementation NativeStoredDraftProbe
- (void)resumeEditingAfterPopoverAction { }
- (InputMirrorHistoryEntry *)recordHistoryText:(NSString *)text appName:(NSString *)name bundleID:(NSString *)bundleID wasSent:(BOOL)sent timestamp:(NSTimeInterval)timestamp {
    SEL selector=@selector(recordHistoryText:appName:bundleID:wasSent:timestamp:);
    InputMirrorHistoryEntry *(*production)(id,SEL,NSString *,NSString *,NSString *,BOOL,NSTimeInterval)=(void *)[InputMirrorController instanceMethodForSelector:selector];
    return production(self,selector,text,name,bundleID,sent,timestamp);
}
- (void)captureCurrentInputToHistoryAsSent:(BOOL)sent markUnreadAlert:(BOOL)alert endSession:(BOOL)end {
    SEL selector=@selector(captureCurrentInputToHistoryAsSent:markUnreadAlert:endSession:);
    void (*production)(id,SEL,BOOL,BOOL,BOOL)=(void *)[InputMirrorController instanceMethodForSelector:selector];
    production(self,selector,sent,alert,end);
}
@end
static NativeDraftProbe *DraftFixtureForClass(Class fixtureClass, NSString *text, NSString *context) {
    NativeDraftProbe *probe=(id)InjectionFixtureForClass(fixtureClass,text);
    probe.targetBundleID=@"com.openai.codex";probe.targetAppName=@"Codex";
    probe.targetDraftContextKey=context;probe.mirroredText=text;
    NativeDraftPanelProbe *panel=NativeDraftPanelProbe.new;panel.visible=YES;probe.panel=(id)panel;
    return probe;
}
static NativeDraftProbe *DraftFixture(NSString *text, NSString *context) { return DraftFixtureForClass(NativeDraftProbe.class,text,context); }
static NativeStoredDraftProbe *StoredDraftFixture(NSString *text, NSString *context, NSString *path) {
    NativeStoredDraftProbe *probe=(id)DraftFixtureForClass(NativeStoredDraftProbe.class,text,context);
    [probe setHistoryStoragePath:path];return probe;
}
static BOOL ReconcileDraft(NativeDraftProbe *probe, NSString *nativeText, NSString *context, BOOL sameElement) {
    probe.incomingDraftContextKey=context;
    return [probe reconcileExternalFocusText:nativeText selection:NSMakeRange(nativeText.length,0)
        bundleID:probe.targetBundleID appName:probe.targetAppName pid:probe.targetPID appIcon:nil sameTarget:sameElement];
}
// Persisted-history integration uses production capture/upsert, not the counter-only receiver.
@interface NativeAckEditorProbe : NativeEditorProbe
@end
@implementation NativeAckEditorProbe
- (void)setNeedsDisplay:(BOOL)display { }
@end
@interface NativeStoredAcknowledgementProbe : NativeStoredDraftProbe
@property(nonatomic, strong) FixtureSubmissionReader *reader;
@property(nonatomic, copy) void (^onDispatch)(NativeAcknowledgementProbe *);
@property(nonatomic) NSUInteger flushRequests;
@property(nonatomic) NSUInteger resignWrites;
@end
@implementation NativeStoredAcknowledgementProbe
- (void)startMonitoring { }
- (void)stopMonitoring { }
- (void)wakeInputObservation { }
- (IMAXSubmissionReader *)submissionAXReader { return self.reader; }
- (IMAXSubmitResult)pressSyncSubmitButton:(AXUIElementRef)element pid:(pid_t)pid window:(id)window {
    IMAXSubmitResult result = [super pressSyncSubmitButton:element pid:pid window:window];
    if (result == IMAXSubmitDispatched && self.onDispatch) self.onDispatch((id)self);
    return result;
}
- (void)pushLiveEditsToTarget { self.resignWrites++; }
- (void)flushLocalEditsToTargetAndSend:(BOOL)send forceKeystrokeEvents:(BOOL)force
                    triggerLocation:(NSUInteger)location autoConfirmSelection:(BOOL)confirm
                        attachments:(NSArray<InputMirrorAttachment *> *)attachments {
    self.flushRequests++;
    [super flushLocalEditsToTargetAndSend:send forceKeystrokeEvents:force triggerLocation:location autoConfirmSelection:confirm attachments:attachments];
}
@end
static NativeStoredAcknowledgementProbe *StoredAcknowledgementFixture(NSString *scope, NSString *path) {
    NativeStoredAcknowledgementProbe *probe = (id)DraftFixtureForClass(NativeStoredAcknowledgementProbe.class, @"[MIRROR-TEST] R5 persisted acknowledgement", scope);
    NativeAckEditorProbe *editor = NativeAckEditorProbe.new;
    editor.string = probe.textView.string;
    editor.selectedRange = probe.textView.selectedRange;
    probe.textView = (id)editor;
    probe.panel = nil;
    probe.usesProductionReadback = YES;
    probe.reader = FixtureSubmissionReader.new;
    probe.cachedWorkspaceRoot = @"/isolated/ExampleWorkspace";
    [probe setHistoryStoragePath:path];
    SetAcknowledgementTarget((id)probe, NO, @"editor", probe.textView.string, @(probe.textView.string.length));
    return probe;
}

@interface NativeCandidateCacheProbe : InputMirrorController
@property(nonatomic) NSUInteger refreshRequests;
@end
@implementation NativeCandidateCacheProbe
- (void)warmCandidatesAsyncForBundleID:(NSString *)bundleID appName:(NSString *)appName pid:(pid_t)pid force:(BOOL)force {
    self.refreshRequests++;
}
@end
@interface NativeStatusProbe : NSObject
@property(nonatomic, copy) NSString *stringValue;
@property(nonatomic) NSInteger state;
@end
@implementation NativeStatusProbe
@end
@interface CelebrationController (NativeDomainPrivateAPI)
- (void)toggleAvatarRemoveBg:(NSButton *)sender;
@end
@interface NativeCelebrationProbe : CelebrationController
@property(nonatomic) NSUInteger previews;
@end
@implementation NativeCelebrationProbe
- (void)preview:(id)sender { self.previews++; }
- (void)syncMascotChoicesUI { }
@end
static IMAttachmentReplayContext *IMBeginAttachmentReplay(NSPasteboard *pasteboard, NSArray *attachments) {
    IMAttachmentReplayContext *context=IMPrepareAttachmentReplay(attachments);
    IMBindAttachmentReplay(context,pasteboard); return context;
}
static NSUInteger domainChecks;
#define VERIFY(x) do { if (!(x)) { fprintf(stderr,"FAILED domain %d %s\n",__LINE__,#x); return 1; } domainChecks++; } while(0)
static void SpinFor(double seconds) { NSDate *end=[NSDate dateWithTimeIntervalSinceNow:seconds]; while (end.timeIntervalSinceNow>0) [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.005]]; }
static BOOL SpinUntil(double seconds, BOOL (^finished)(void)) {
    NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:seconds];
    while (!finished() && deadline.timeIntervalSinceNow>0) SpinFor(0.005);
    return finished();
}
static int CheckMirrorReliability(NSString *root) {
    for (NSUInteger mode = 0; mode < 2; mode++) {
        NativeInjectionProbe *p = InjectionFixtureForClass(mode ? NativeNilEmptyProbe.class : NativeInjectionProbe.class, @"[MIRROR-TEST] 中文 👨‍👩‍👧‍👦\n菜单兜底");
        p.nativeValue = mode ? @"" : @"old native text";
        p.acceptsPaste = NO;
        p.acceptsMenuPaste = YES;
        [p flushLocalEditsToTargetAndSend:NO];
        VERIFY(SpinUntil(1.5, ^BOOL { return !p.syncInFlight; }));
        VERIFY(!p.menuPasteRequests && p.pasteKeys == 1 && p.textView.string.length);
        VERIFY(p.hasLocalEditsPendingSync && p.unsyncedDrafts.count == 1 && !p.submissionRequests);
        VERIFY([[p.privateBoard stringForType:NSPasteboardTypeString] isEqual:p.textView.string]);
        VERIFY([p hasRetainedUserClipboardToRestore] && [p restoreRetainedUserClipboard]);
        VERIFY([[p.privateBoard stringForType:NSPasteboardTypeString] isEqual:@"original user clipboard"]);
        [p.privateBoard releaseGlobally];
    }
    for (NSNumber *error in @[@(kAXErrorCannotComplete), @(kAXErrorAPIDisabled), @(kAXErrorInvalidUIElement)]) {
        NativeInjectionProbe *p = InjectionFixture(@"[MIRROR-TEST] 读取失败保稿");
        p.acceptsPaste = NO;
        p.acceptsMenuPaste = YES;
        p.readErrorAfterPaste = error.intValue;
        [p flushLocalEditsToTargetAndSend:NO];
        VERIFY(SpinUntil(1.5, ^BOOL { return !p.syncInFlight; }));
        VERIFY(!p.menuPasteRequests && p.textView.string.length && p.unsyncedDrafts.count == 1);
        VERIFY(p.syncAttachmentContext.phase == IMSyncFailedWriteUnverified);
        [p.privateBoard releaseGlobally];
    }
    NativeInjectionProbe *failed = InjectionFixtureForClass(NativePasteFailureProbe.class, @"[MIRROR-TEST] immediate failure");
    [failed flushLocalEditsToTargetAndSend:NO];
    VERIFY(SpinUntil(.4, ^BOOL { return !failed.syncInFlight; }));
    VERIFY(failed.syncAttachmentContext.cleaned && failed.hasUnsyncedEdits && failed.unsyncedDrafts.count == 1);
    [failed.privateBoard releaseGlobally];
    NativeInjectionProbe *slow = InjectionFixture(@"[MIRROR-TEST] delayed focus");
    slow.inputFocused = NO;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(.14 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ slow.inputFocused = YES; });
    [slow flushLocalEditsToTargetAndSend:NO];
    VERIFY(SpinUntil(1.0, ^BOOL { return !slow.syncInFlight; }));
    VERIFY(!slow.textView.string.length && !slow.hasLocalEditsPendingSync && slow.pasteKeys == 1 && slow.activationCount >= 2);
    [slow.privateBoard releaseGlobally];
    // Electron/WebView fake AXValue writability must detect unchanged readback and fall back to PID paste.
    NativeInjectionProbe *fakeAX = InjectionFixture(@"[MIRROR-TEST] electron fake ax write");
    fakeAX.targetBundleID = @"com.google.antigravity";
    fakeAX.targetAppName = @"Antigravity";
    fakeAX.acceptsAXWrite = YES;
    fakeAX.silentAXWriteNoop = YES;
    [fakeAX syncAndSend];
    VERIFY(SpinUntil(1.8, ^BOOL { return !fakeAX.syncInFlight; }));
    VERIFY(!fakeAX.targetSupportsLiveAXWrite && fakeAX.targetRejectedAXDirectWrite && fakeAX.pasteKeys == 1 && fakeAX.submissionRequests == 1);
    VERIFY(!fakeAX.textView.string.length && !fakeAX.unsyncedDrafts.count);
    VERIFY([fakeAX.txTraceRecords.lastObject[@"tx_outcome"] isEqual:@"COMMITTED_SEND_ACKED"]);
    [fakeAX.privateBoard releaseGlobally];
    // Conflicting write message must not be misclassified as FAIL_WINDOW_MISMATCH, and Esc after a failed dismiss_flush must dismiss cleanly.
    NativeInjectionProbe *conflict = InjectionFixture(@"[MIRROR-TEST] conflict message classification");
    conflict.targetBundleID = @"com.openai.codex";
    conflict.syncAttachmentContext = [conflict newTxDiagnosticForEntry:@"dismiss_flush"];
    [conflict failSyncWithMessage:IMConflictingWriteMessage];
    VERIFY([conflict.syncAttachmentContext.txOutcome isEqual:@"FAIL_WRITE_UNVERIFIED"]);
    NSUInteger txBeforeDismiss = conflict.txTraceRecords.count;
    [conflict dismissTemporarily];
    VERIFY(!conflict.syncInFlight && conflict.unsyncedDrafts.count == 1 && conflict.txTraceRecords.count == txBeforeDismiss + 1);
    VERIFY([conflict.txTraceRecords.lastObject[@"tx_outcome"] isEqual:@"EARLY_EMPTY_IGNORED"]);
    [conflict.privateBoard releaseGlobally];
    NSString *key = @"v2|strong|com.openai.codex|thread:write-only-cold";
    NSString *path = [root stringByAppendingPathComponent:@"write-only-cold.json"];
    NativeStoredDraftProbe *handed = StoredDraftFixture(@"[MIRROR-TEST] 已交给原框的正文", key, path);
    [handed recordHistoryText:@"Earlier unrelated draft stays available manually" appName:@"Codex" bundleID:@"com.openai.codex" wasSent:NO timestamp:NSDate.date.timeIntervalSince1970 - 30];
    handed.latestLocalRevisionContextKey = key;
    [handed flushLocalEditsToTargetAndSend:NO];
    VERIFY(SpinUntil(1.5, ^BOOL { return !handed.syncInFlight; }));
    [handed saveCurrentDraftIfNeeded];
    VERIFY(!handed.textView.string.length && !handed.unsyncedDrafts.count && !handed.latestLocalRevisionContextKey);
    InputMirrorHistoryEntry *entry = handed.historyEntries.firstObject;
    VERIFY(entry.manualRecoveryOnly && !entry.wasSent && [entry.scopeKey isEqual:key]);
    NSDictionary *encoded = [entry toDictionary];
    VERIFY([InputMirrorHistoryEntry fromDictionary:encoded].manualRecoveryOnly);
    NSMutableDictionary *legacy = encoded.mutableCopy;
    [legacy removeObjectForKey:@"manualRecoveryOnly"];
    VERIFY(![InputMirrorHistoryEntry fromDictionary:legacy].manualRecoveryOnly);
    [handed.historyStore flushPendingWritesAndWait];
    NativeStoredDraftProbe *restarted = StoredDraftFixture(@"", key, path);
    restarted.hasLocalEditsPendingSync = NO;
    VERIFY(!ReconcileDraft(restarted, @"", key, NO));
    VERIFY(!restarted.textView.string.length && !restarted.unsyncedDrafts.count && restarted.historyEntries.count == 2);
    VERIFY([restarted applyHistoryEntryAtIndex:0 replaceExisting:YES]);
    VERIFY([restarted.textView.string isEqual:entry.text] && !restarted.historyEntries.firstObject.manualRecoveryOnly);
    restarted.textView.string = @"[MIRROR-TEST] 新的主动修订D3";
    restarted.latestLocalRevisionContextKey = key;
    restarted.hasLocalEditsPendingSync = YES;
    [restarted saveCurrentDraftIfNeeded];
    [restarted captureCurrentInputToHistoryAsSent:NO markUnreadAlert:NO endSession:NO];
    [restarted.historyStore flushPendingWritesAndWait];
    NativeStoredDraftProbe *newRevision = StoredDraftFixture(@"", key, path);
    newRevision.hasLocalEditsPendingSync = NO;
    VERIFY(!ReconcileDraft(newRevision, @"", key, NO));
    VERIFY([newRevision.textView.string isEqual:@"[MIRROR-TEST] 新的主动修订D3"] && newRevision.hasUnsyncedEdits);
    for (NativeStoredDraftProbe *p in @[handed, restarted, newRevision]) [p.privateBoard releaseGlobally];
    NativeStoredDraftProbe *cleanup = StoredDraftFixture(@"", key, [root stringByAppendingPathComponent:@"cleanup-contract.json"]);
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    InputMirrorHistoryEntry *sent = [cleanup recordHistoryText:@"committed solar telemetry" appName:@"Codex" bundleID:@"com.openai.codex" wasSent:YES timestamp:now];
    [cleanup recordHistoryText:@"waiting peninsula data" appName:@"Codex" bundleID:@"com.openai.codex" wasSent:NO timestamp:now - 100];
    InputMirrorHistoryEntry *fresh = [cleanup recordHistoryText:@"fresh botanical note" appName:@"Codex" bundleID:@"com.openai.codex" wasSent:NO timestamp:now];
    cleanup.activeSessionHistoryID = sent.identifier;
    VERIFY([cleanup clearSentHistoryEntries] == 1 && !cleanup.activeSessionHistoryID && cleanup.historyEntries.count == 2);
    VERIFY([cleanup clearHistoryEntriesOlderThanInterval:50 referenceTime:now] == 1 && cleanup.historyEntries.count == 1);
    VERIFY([cleanup removeHistoryEntryWithID:fresh.identifier] && cleanup.historyEntries.count == 0);
    VERIFY(![cleanup removeHistoryEntryWithID:fresh.identifier]);
    [cleanup.privateBoard releaseGlobally];
    printf("Mirror reliability: cleared/nil fallback, typed read failures, immediate finalization, slow focus, write-only ownership, persisted manual-only boundary and new revision recovery passed\n");
    return 0;
}

static int CheckAckDiagnostics(NSString *root) {
    NSString *secret = @"PRIVATE_ACK_SENTINEL_97c41";
    NSString *strong = [@"v2|strong|com.openai.codex|thread:" stringByAppendingString:secret];
    NSArray *resolverCases = @[
        @[@"success", @""], @[@"focus-query", @"R_FOCUS_QUERY_AX_ERROR"], @[@"focus-window", @"R_FOCUS_WINDOW_AX_ERROR"],
        @[@"focus-other-window", @"R_FOCUS_OTHER_WINDOW"], @[@"focus-editable", @"R_FOCUS_EDITABLE_AX_ERROR"],
        @[@"original-window", @"R_ORIGINAL_WINDOW_AX_ERROR"], @[@"original-editable", @"R_ORIGINAL_EDITABLE_AX_ERROR"],
        @[@"within", @"R_WITHIN_AX_ERROR"], @[@"other-editor", @"R_ALIVE_OTHER_FOCUSED_INPUT"],
        @[@"context-error", @"R_ALIVE_CONTEXT_AX_ERROR"], @[@"context-changed", @"R_ALIVE_CONTEXT_CHANGED"],
        @[@"weak-lost", @"R_WEAK_CONTINUITY_LOST"], @[@"weak-nil", @"R_WEAK_FOCUS_NIL"],
        @[@"weak-role", @"R_WEAK_FOCUS_UNSUPPORTED_ROLE"], @[@"weak-button-action", @"R_WEAK_BUTTON_NOT_ACTION"],
        @[@"weak-button-parent", @"R_WEAK_BUTTON_OUTSIDE_IMMEDIATE_PARENT"], @[@"weak-button-error", @"R_WEAK_FOCUS_ROLE_AX_ERROR"],
        @[@"remount-weak", @"R_REMOUNT_WEAK_FORBIDDEN"], @[@"remount-search", @"R_REMOUNT_SEARCH_INPUT"],
        @[@"remount-multiple", @"R_REMOUNT_SCAN_MULTIPLE"], @[@"remount-none", @"R_REMOUNT_SCAN_NONE"],
        @[@"remount-budget", @"R_REMOUNT_SCAN_AX_OR_BUDGET"], @[@"remount-error", @"R_REMOUNT_SCAN_AX_OR_BUDGET"],
        @[@"remount-window", @"R_REMOUNT_CANDIDATE_WINDOW"], @[@"remount-context", @"R_REMOUNT_CONTEXT_CHANGED"],
        @[@"remount-context-error", @"R_REMOUNT_CONTEXT_AX_ERROR"]];
    for (NSArray *entry in resolverCases) {
        NSString *kind = entry[0];
        BOOL weak = [kind hasPrefix:@"weak-"] || [kind isEqual:@"remount-weak"];
        NSString *scope = weak ? @"v2|weak|com.openai.codex|pid:999999" : strong;
        NativeAcknowledgementProbe *p = AcknowledgementFixture(scope);
        BOOL remount = [kind hasPrefix:@"remount-"];
        SetAcknowledgementTarget(p, remount, @"editor", @"", @0);
        FixtureSubmissionReader *r = p.reader;
        id original = (__bridge id)p.targetElement, window = p.focusedWindow;
        id current = remount ? @"replacement-editor" : original;
        NSMutableDictionary *node = [r node:current];
        if ([kind isEqual:@"focus-query"]) r.focusError = kAXErrorCannotComplete;
        if ([kind isEqual:@"focus-window"]) node[@"windowError"] = @(kAXErrorAPIDisabled);
        if ([kind isEqual:@"focus-other-window"]) node[@"window"] = @"different-window";
        if ([kind isEqual:@"focus-editable"]) node[@"editableError"] = @(kAXErrorCannotComplete);
        if ([kind isEqual:@"original-window"]) { r.focus = nil; node[@"windowError"] = @(kAXErrorCannotComplete); }
        if ([kind isEqual:@"original-editable"]) { r.focus = @"web-area"; node[@"editableError"] = @(kAXErrorAPIDisabled); }
        if ([@[@"within", @"other-editor"] containsObject:kind]) {
            [r setNode:@{@"AXRole": @"AXTextArea", @"window": window, @"editable": @YES,
                @"AXParentError": [kind isEqual:@"within"] ? @(kAXErrorCannotComplete) : @(kAXErrorNoValue)} element:@"other-editor"];
            r.focus = @"other-editor";
        }
        if ([kind isEqual:@"context-error"]) node[@"contextError"] = @(kAXErrorCannotComplete);
        if ([kind isEqual:@"context-changed"]) node[@"context"] = @"v2|strong|com.openai.codex|thread:different";
        if ([kind isEqual:@"weak-nil"]) r.focus = nil;
        if ([kind isEqual:@"weak-role"]) r.focus = @"composer-group";
        if ([kind hasPrefix:@"weak-button-"]) {
            r.focus = @"stop-button";
            if ([kind isEqual:@"weak-button-action"]) [r node:r.focus][@"AXTitle"] = @"Attach";
            if ([kind isEqual:@"weak-button-parent"]) [r node:r.focus][@"AXParent"] = @"different-parent";
            if ([kind isEqual:@"weak-button-error"]) [r node:r.focus][@"AXTitleError"] = @(kAXErrorCannotComplete);
        }
        if ([kind isEqual:@"remount-search"]) node[@"AXPlaceholderValue"] = @"Search";
        if ([@[@"remount-multiple", @"remount-none", @"remount-budget", @"remount-error", @"remount-window"] containsObject:kind]) {
            r.focus = @"web-area";
            if ([kind isEqual:@"remount-none"]) [r node:@"composer-group"][@"AXChildren"] = @[];
            if ([kind isEqual:@"remount-multiple"]) {
                [r setNode:@{@"editable": @YES} element:@"second-editor"];
                [r node:@"composer-group"][@"AXChildren"] = @[current, @"second-editor"];
            }
            if ([kind isEqual:@"remount-budget"]) {
                NSMutableArray *many = NSMutableArray.new;
                for (NSUInteger i = 0; i < 300; i++) [many addObject:@"no-editable-node"];
                [r node:@"composer-group"][@"AXChildren"] = many;
            }
            if ([kind isEqual:@"remount-error"]) node[@"editableError"] = @(kAXErrorCannotComplete);
            if ([kind isEqual:@"remount-window"]) node[@"window"] = @"different-window";
        }
        if ([kind isEqual:@"remount-context"]) node[@"context"] = @"v2|strong|com.openai.codex|thread:different";
        if ([kind isEqual:@"remount-context-error"]) node[@"contextError"] = @(kAXErrorCannotComplete);
        BOOL continuity = ![kind isEqual:@"weak-lost"];
        r.ackDiagnostic = nil;
        id plain = IMAXResolveSubmissionReadbackInput(p.targetPID, original, window, scope, secret, continuity, r);
        r.ackDiagnostic = [@{@"trigger_source": @"returned_scope_reconcile"} mutableCopy];
        id traced = IMAXResolveSubmissionReadbackInput(p.targetPID, original, window, scope, secret, continuity, r);
        VERIFY(plain == traced || [plain isEqual:traced]);
        VERIFY([(r.ackDiagnostic[@"reject_code"] ?: @"") isEqual:entry[1]]);
        if ([kind isEqual:@"success"]) VERIFY(traced == original);
        else VERIFY(!traced);
        NSString *wire = [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:IMAXAckSanitize(r.ackDiagnostic) options:0 error:NULL] encoding:NSUTF8StringEncoding];
        VERIFY(![wire containsString:secret]);
        [p.privateBoard releaseGlobally];
    }
    InputMirrorController *owner = [[InputMirrorController alloc] initWithDataDirectory:[root stringByAppendingPathComponent:@"ack-records"]];
    NSString *submitted = [@"private body " stringByAppendingString:secret];
    for (NSArray *entry in @[@[@"missing", @"R_NO_DISPATCHED_ELEMENT"], @[@"empty", @"R_EMPTY_SUBMITTED_TEXT"],
                            @[@"native", @"R_NATIVE_INPUT_CHANGED"], @[@"front", @"R_TARGET_NOT_FRONTMOST"],
                            @[@"window-nil", @"R_FOCUSED_WINDOW_NIL"], @[@"window-other", @"R_FOCUSED_WINDOW_MISMATCH"]]) {
        NativeAcknowledgementProbe *p = AcknowledgementFixture(strong);
        SetAcknowledgementTarget(p, NO, @"editor", @"", @0);
        InputMirrorDraft *draft = InputMirrorDraft.new;
        draft.dispatchedElement = (__bridge id)p.targetElement;
        draft.dispatchedWindow = p.focusedWindow;
        draft.dispatchedPID = p.targetPID;
        draft.contextKey = strong;
        draft.text = submitted;
        NSString *kind = entry[0];
        if ([kind isEqual:@"missing"]) draft.dispatchedElement = nil;
        if ([kind isEqual:@"empty"]) draft.text = @"";
        if ([kind isEqual:@"native"]) p.nativeInputChanged = YES;
        if ([kind isEqual:@"front"]) p.targetApplicationFrontmost = NO;
        if ([kind isEqual:@"window-nil"]) p.focusedWindow = nil;
        if ([kind isEqual:@"window-other"]) p.focusedWindow = @"other-window";
        p.reader.ackDiagnostic = NSMutableDictionary.new;
        VERIFY(![p readbackElementForSubmission:draft reader:p.reader]);
        VERIFY([p.reader.ackDiagnostic[@"reject_code"] isEqual:entry[1]]);
        [p.privateBoard releaseGlobally];
    }
    for (NSArray *entry in @[@[@"nil", @"R_TEXT_READER_AX_ERROR"], @[@"error", @"R_TEXT_READER_AX_ERROR"],
                            @[@"object", @"R_TEXT_READER_UNCONSUMED"], @[@"nonempty", @"R_TEXT_READER_UNCONSUMED"]]) {
        FixtureSubmissionReader *r = FixtureSubmissionReader.new;
        NSMutableDictionary *node = [@{@"AXRole": @"AXTextArea", @"AXValue": @"", @"AXNumberOfCharacters": @0, @"AXChildren": @[]} mutableCopy];
        if ([entry[0] isEqual:@"nil"]) node[@"nilText"] = @YES;
        if ([entry[0] isEqual:@"error"]) node[@"textError"] = @(kAXErrorCannotComplete);
        if ([entry[0] isEqual:@"object"]) node[@"readback"] = @"\uFFFC";
        if ([entry[0] isEqual:@"nonempty"]) node[@"readback"] = secret;
        [r setNode:node element:@"editor"];
        r.ackDiagnostic = [@{@"trigger_source": @"late_poll"} mutableCopy];
        VERIFY(![owner ackElementWasConsumed:@"editor" submitted:submitted codex:YES reader:r]);
        VERIFY([r.ackDiagnostic[@"reject_code"] isEqual:entry[1]]);
        [owner recordAckDiagnostic:r.ackDiagnostic];
    }
    NativeStoredAcknowledgementProbe *passive = StoredAcknowledgementFixture(strong, [root stringByAppendingPathComponent:@"passive-history.json"]);
    passive.dataDirectory = [root stringByAppendingPathComponent:@"passive-diagnostics"];
    SetAcknowledgementTarget((id)passive, NO, @"editor", @"", @0);
    id passiveElement = (__bridge id)passive.targetElement;
    NSString *buffer = [passive.textView.string copy];
    NSUInteger drafts = passive.unsyncedDrafts.count;
    [passive probeEmptyAckElement:passiveElement context:strong pid:12345 bundleID:@"com.openai.codex" appName:@"Codex"];
    VERIFY(passive.reader.observedPID == 12345);
    VERIFY(passive.ackTraceRecords.count == 1);
    VERIFY([passive.ackTraceRecords.lastObject[@"reject_code"] isEqual:@"ACK_CONSUMED_OK"]);
    VERIFY([passive.textView.string isEqual:buffer] && passive.unsyncedDrafts.count == drafts);
    VERIFY(passive.submissionRequests == 0 && passive.dispatchedPresses == 0 && passive.returnKeys == 0 && passive.sentRecords == 0);
    [passive probeEmptyAckElement:passiveElement context:strong pid:12345 bundleID:@"com.openai.codex" appName:@"Codex"];
    VERIFY(passive.ackTraceRecords.count == 1);
    [passive.privateBoard releaseGlobally];
    NSArray *tupleCases = @[
        @[@"empty", @"ACK_CONSUMED_OK"], @[@"submitted", @"R_VALUE_EQUALS_SUBMITTED"],
        @[@"known", @"R_VALUE_UNCONSUMED_TUPLE"], @[@"description", @"R_VALUE_UNCONSUMED_TUPLE"],
        @[@"value-error", @"R_VALUE_OR_COUNT_AX_ERROR"], @[@"count-error", @"R_VALUE_OR_COUNT_AX_ERROR"],
        @[@"placeholder-error", @"R_PLACEHOLDER_AX_ERROR"], @[@"child", @"R_BLOCKING_CHILD_VALUE"],
        @[@"dom-child", @"R_BLOCKING_CHILD_VALUE"], @[@"known-child", @"R_BLOCKING_CHILD_VALUE"],
        @[@"description-child", @"R_BLOCKING_CHILD_VALUE"], @[@"role-child", @"R_BLOCKING_CHILD_ROLE"],
        @[@"children-error", @"R_BLOCKING_AX_OR_BUDGET"], @[@"budget", @"R_BLOCKING_AX_OR_BUDGET"]];
    for (NSArray *entry in tupleCases) {
        NSString *kind = entry[0];
        FixtureRawSubmissionReader *r = FixtureRawSubmissionReader.new;
        NSMutableDictionary *node = [@{@"AXRole": @"AXTextArea", @"AXValue": @"", @"AXNumberOfCharacters": @0, @"AXChildren": @[]} mutableCopy];
        if ([kind isEqual:@"submitted"]) node[@"AXValue"] = submitted;
        if ([kind isEqual:@"known"]) {
            node[@"AXValue"] = @"Plan, search, build anything";
            node[@"AXNumberOfCharacters"] = @([node[@"AXValue"] length]);
        }
        if ([kind isEqual:@"description"]) { node[@"AXValue"] = secret; node[@"AXDescription"] = secret; }
        if ([kind isEqual:@"value-error"]) node[@"AXValueError"] = @(kAXErrorCannotComplete);
        if ([kind isEqual:@"count-error"]) node[@"AXNumberOfCharactersError"] = @(kAXErrorAPIDisabled);
        if ([kind isEqual:@"placeholder-error"]) node[@"AXPlaceholderValueError"] = @(kAXErrorCannotComplete);
        if ([kind containsString:@"child"]) {
            node[@"AXChildren"] = @[@"child"];
            NSMutableDictionary *child = [@{@"AXRole": @"AXStaticText", @"AXValue": secret} mutableCopy];
            if ([kind isEqual:@"dom-child"]) child[@"AXDOMClassList"] = @[@"is-editor-empty"];
            if ([kind isEqual:@"known-child"]) child[@"AXValue"] = @"Ask Codex anything";
            if ([kind isEqual:@"description-child"]) child[@"AXTitle"] = secret;
            if ([kind isEqual:@"role-child"]) child[@"AXRole"] = @"AXButton";
            [r setNode:child element:@"child"];
        }
        if ([kind isEqual:@"children-error"]) node[@"AXChildrenError"] = @(kAXErrorCannotComplete);
        if ([kind isEqual:@"budget"]) {
            NSMutableArray *many = NSMutableArray.new;
            for (NSUInteger i = 0; i < 100; i++) [many addObject:@"child"];
            node[@"AXChildren"] = many;
        }
        [r setNode:node element:@"editor"];
        r.ackDiagnostic = nil;
        BOOL plain = [owner ackElementWasConsumed:@"editor" submitted:submitted codex:YES reader:r];
        r.ackDiagnostic = [@{@"trigger_source": @"passive_empty_focus_probe", @"scope_strength": @"strong"} mutableCopy];
        BOOL traced = [owner ackElementWasConsumed:@"editor" submitted:submitted codex:YES reader:r];
        VERIFY(plain == traced);
        VERIFY(traced == [kind isEqual:@"empty"]);
        VERIFY([r.ackDiagnostic[@"reject_code"] isEqual:entry[1]]);
        if ([kind isEqual:@"dom-child"]) VERIFY([r.ackDiagnostic[@"blocking_reason"] isEqual:@"child_dom_placeholder"]);
        if ([kind isEqual:@"description"]) VERIFY([r.ackDiagnostic[@"value_shape"] isEqual:@"eq_desc_or_title"]);
        if ([kind isEqual:@"description-child"]) VERIFY([r.ackDiagnostic[@"blocking_reason"] isEqual:@"child_eq_desc_or_title"]);
        if ([kind isEqual:@"budget"]) VERIFY([r.ackDiagnostic[@"blocking_reason"] isEqual:@"budget_96"]);
        if ([kind isEqual:@"children-error"]) VERIFY([r.ackDiagnostic[@"blocking_reason"] isEqual:@"ax_error"]);
        [owner recordAckDiagnostic:r.ackDiagnostic];
    }
    FixtureDelayedAckReader *slow = FixtureDelayedAckReader.new;
    [slow setNode:@{@"AXRole": @"AXTextArea", @"AXValue": @"", @"AXNumberOfCharacters": @0, @"AXChildren": @[@"child"]} element:@"editor"];
    [slow setNode:@{@"AXRole": @"AXStaticText", @"AXValue": @""} element:@"child"];
    slow.delayNextRole = YES;
    slow.ackDiagnostic = [@{@"trigger_source": @"late_poll"} mutableCopy];
    VERIFY(![owner ackElementWasConsumed:@"editor" submitted:submitted codex:YES reader:slow]);
    VERIFY([slow.ackDiagnostic[@"reject_code"] isEqual:@"R_BLOCKING_AX_OR_BUDGET"]);
    VERIFY([slow.ackDiagnostic[@"blocking_reason"] isEqual:@"deadline_80ms"]);
    VERIFY([slow.ackDiagnostic[@"ax_error"] intValue] == kAXErrorCannotComplete);
    // Unfocused remounted empty Codex composer returning kAXErrorFailure (-25200) on AXSelectedTextRange / AXDOMClassList / non-text AXValue must still confirm empty.
    FixtureSubmissionReader *unfocusedEmpty = FixtureSubmissionReader.new;
    [unfocusedEmpty setNode:@{@"AXRole": @"AXTextArea", @"AXValue": @"", @"AXNumberOfCharacters": @0,
        @"AXSelectedTextRangeError": @(kAXErrorFailure), @"AXDOMClassListError": @(kAXErrorFailure),
        @"AXChildren": @[@"group-child"]} element:@"editor"];
    [unfocusedEmpty setNode:@{@"AXRole": @"AXGroup", @"AXValue": @0, @"AXDOMClassListError": @(kAXErrorFailure)} element:@"group-child"];
    unfocusedEmpty.ackDiagnostic = NSMutableDictionary.new;
    VERIFY([owner ackElementWasConsumed:@"editor" submitted:submitted codex:YES reader:unfocusedEmpty]);
    VERIFY([unfocusedEmpty.ackDiagnostic[@"reject_code"] isEqual:@"ACK_CONSUMED_OK"]);
    // Exercise the real raw context reader with private route/title/workspace markers.
    FixtureRawSubmissionReader *metadata = FixtureRawSubmissionReader.new;
    [metadata setNode:@{@"AXRole": @"AXWindow", @"AXTitle": secret, @"AXDocument": [@"file:///" stringByAppendingString:secret]} element:@"window"];
    [metadata setNode:@{@"AXRole": @"AXWebArea", @"AXWindow": @"window", @"AXURL": [@"https://example.invalid/thread/" stringByAppendingString:secret], @"AXTitle": secret} element:@"web"];
    [metadata setNode:@{@"AXRole": @"AXTextArea", @"AXWindow": @"window", @"AXParent": @"web"} element:@"editor"];
    metadata.ackDiagnostic = [@{@"trigger_source": @"passive_empty_focus_probe", @"reject_code": @"ACK_CONSUMED_OK"} mutableCopy];
    AXError error = kAXErrorSuccess;
    VERIFY([metadata contextForElement:@"editor" pid:999999 workspace:[@"/private/" stringByAppendingString:secret] error:&error].length);
    VERIFY([metadata.ackDiagnostic[@"url_scheme_class"] isEqual:@"http_https"]);
    VERIFY([metadata.ackDiagnostic[@"matched_thread_route"] isEqual:@1]);
    [owner recordAckDiagnostic:metadata.ackDiagnostic];
    NSString *metadataPath = [owner.dataDirectory stringByAppendingPathComponent:@"input-mirror-ack-diagnostics.json"];
    [owner.historyStore flushPendingWritesAndWait];
    NSData *metadataData = [NSData dataWithContentsOfFile:metadataPath];
    NSDictionary *metadataDisk = [NSJSONSerialization JSONObjectWithData:metadataData options:0 error:NULL];
    NSDictionary *metadataRecord = [metadataDisk[@"records"] lastObject];
    VERIFY([metadataRecord[@"url_scheme_class"] isEqual:@"http_https"] && [metadataRecord[@"matched_thread_route"] isEqual:@1]);
    VERIFY([metadataRecord[@"title_class"] isEqual:@"workspace_or_doc"]);
    VERIFY(![[[NSString alloc] initWithData:metadataData encoding:NSUTF8StringEncoding] containsString:secret]);
    NSUInteger idleRecords = owner.ackTraceRecords.count;
    [owner recordAckObservationState]; [owner updateObservationSchedule]; [owner recordAckObservationState];
    VERIFY(owner.ackTraceRecords.count == idleRecords);
    NSMutableDictionary *hostile = [@{@"trigger_source": @"late_poll", @"reject_code": @"R_NATIVE_INPUT_CHANGED", @"ax_error": @(kAXErrorCannotComplete), @"scope_strength": @"strong"} mutableCopy];
    for (NSString *key in @[@"text", @"window_title", @"url", @"contextKey", @"scope_hash", @"local_len", @"value_shape", @"focus_role_code"]) hostile[key] = secret;
    for (NSUInteger i = 0; i < 40; i++) [owner recordAckDiagnostic:hostile];
    NSString *path = [owner.dataDirectory stringByAppendingPathComponent:@"input-mirror-ack-diagnostics.json"];
    [owner.historyStore flushPendingWritesAndWait];
    NSData *data = [NSData dataWithContentsOfFile:path];
    NSString *wire = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    VERIFY(data.length && ![wire containsString:secret] && ![wire containsString:submitted]);
    VERIFY(![wire containsString:@"scope_hash"] && ![wire containsString:@"local_len"] && ![wire containsString:@"contextKey"]);
    NSDictionary *disk = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    VERIFY([disk[@"records"] count] == 32);
    NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:path error:NULL];
    VERIFY(([attributes[NSFilePosixPermissions] unsignedIntegerValue] & 0777) == 0600);
    VERIFY([[disk[@"records"] lastObject][@"ax_error"] intValue] == kAXErrorCannotComplete);
    VERIFY(![[owner latestAckDiagnosticSummary] containsString:secret]);
    VERIFY([[owner latestAckDiagnosticSummary] hasPrefix:@"R7:late_poll#"]);
    NSMenu *menu = [owner buildInputContextMenuWithBaseMenu:nil];
    VERIFY([menu itemWithTitle:@"复制最近确认状态码"].action == @selector(contextCopyAckDiagnostic:));
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:owner.dataDirectory error:NULL]) VERIFY(![name hasPrefix:@".input-mirror-ack."]);
    printf("Ack diagnostics: resolver/tuple parity, rejection codes, raw placeholder shapes, route buckets, private atomic ring and zero content serialization passed\n");
    return 0;
}

// Mutate only external IO immediately before C6; its production reader must resample.
@interface FixtureChangingReadbackReader : FixtureSubmissionReader
@property(nonatomic, strong) NSDictionary *nextReadback;
@end
@implementation FixtureChangingReadbackReader
- (NSString *)textForElement:(id)element error:(AXError *)error {
    [[self node:element] addEntriesFromDictionary:self.nextReadback];
    return [super textForElement:element error:error];
}
@end

static id AckRange(CFIndex location, CFIndex length) {
    CFRange range = CFRangeMake(location, length);
    return CFBridgingRelease(AXValueCreate(kAXValueCFRangeType, &range));
}
@interface FixtureSubmitScannerReader : FixtureSubmissionReader
@property(nonatomic) NSUInteger presses;
@property(nonatomic) AXError pressError;
@end
@implementation FixtureSubmitScannerReader
- (BOOL)isSubmitElement:(id)element { return element && [self node:element] != nil; }
- (BOOL)submitWindowMatches:(id)window pid:(pid_t)pid { return [window isEqual:@"window"]; }
- (BOOL)submitInputIsFocused:(id)element pid:(pid_t)pid { return [self.focus isEqual:element]; }
- (NSArray *)submitActionsForElement:(id)element error:(AXError *)error { if(error)*error=kAXErrorSuccess;return @[(id)kAXPressAction]; }
- (AXError)performSubmitPress:(id)element { self.presses++;return self.pressError; }
@end
static NSDictionary *SubmitNode(NSString *role, CGRect rect, NSArray *children, NSString *parent) {
    CGPoint point=rect.origin;CGSize size=rect.size;
    NSMutableDictionary *n=[@{@"AXRole":role,@"AXPosition":CFBridgingRelease(AXValueCreate(kAXValueCGPointType,&point)),
        @"AXSize":CFBridgingRelease(AXValueCreate(kAXValueCGSizeType,&size)),@"AXChildren":children ?: @[]} mutableCopy];
    if(parent)n[@"AXParent"]=parent;return n;
}
static int CheckProductionSubmitScanner(void) {
    for(NSString *kind in @[@"readonly",@"editable",@"combo-error",@"ancestor-budget",@"oversize",@"ambiguous-action",@"disabled",@"ambiguous-ipc",@"in-editor-controls"]){
        FixtureSubmitScannerReader *r=FixtureSubmitScannerReader.new;r.focus=@"input";
        [r setNode:SubmitNode(@"AXTextArea",CGRectMake(20,100,600,60),nil,@"inner") element:@"input"];
        NSMutableDictionary *combo=[SubmitNode(@"AXComboBox",CGRectMake(20,170,80,25),nil,@"inner") mutableCopy];
        combo[@"AXEditable"]=[kind isEqual:@"editable"] ? @YES : @NO;combo[@"AXSelectedTextRange"]=AckRange(0,0);
        if([kind isEqual:@"combo-error"])combo[@"AXEditableError"]=@(kAXErrorCannotComplete);
        [r setNode:combo element:@"combo"];
        NSMutableDictionary *send=[SubmitNode(@"AXButton",CGRectMake(560,170,40,30),nil,@"inner") mutableCopy];
        send[@"AXTitle"]=@"Send";send[@"AXEnabled"]=@(![kind isEqual:@"disabled"]);[r setNode:send element:@"send"];
        NSMutableArray *children=[@[@"input",@"combo"] mutableCopy];
        if([@[@"ancestor-budget",@"oversize"] containsObject:kind]){
            for(NSUInteger i=0;i<([kind isEqual:@"oversize"] ? 170 : 82);i++){
                NSString *key=[NSString stringWithFormat:@"leaf-%lu",(unsigned long)i];[children addObject:key];
                [r setNode:SubmitNode(@"AXStaticText",CGRectMake(20,100,1,1),nil,@"inner") element:key];
            }
        }
        if(![kind isEqual:@"ancestor-budget"])[children addObject:@"send"];
        [r setNode:SubmitNode(@"AXGroup",CGRectMake(10,90,620,120),children,@"middle") element:@"inner"];
        [r setNode:SubmitNode(@"AXGroup",CGRectMake(10,90,620,120),@[@"inner"],@"outer") element:@"middle"];
        [r setNode:SubmitNode(@"AXGroup",CGRectMake(10,90,620,120),@[@"middle",@"send"],@"window") element:@"outer"];
        [r setNode:@{@"AXRole":@"AXWindow"} element:@"window"];
        if([kind isEqual:@"ambiguous-action"]){[r node:@"inner"][@"AXChildren"]=[children arrayByAddingObject:@"send2"];[r setNode:send element:@"send2"];}
        if([kind isEqual:@"in-editor-controls"]){
            [r node:@"input"][@"AXChildren"]=@[@"send"];
            [r node:@"inner"][@"AXChildren"]=@[@"input",@"combo"];
        }
        if([kind isEqual:@"ambiguous-ipc"])r.pressError=kAXErrorCannotComplete;
        NSMutableDictionary *d=NSMutableDictionary.new;
        IMAXSubmitResult result=IMAXPressSubmitButtonUsingReader(999999,@"input",@"window",r,d);
        BOOL dispatch=[@[@"readonly",@"ancestor-budget",@"ambiguous-ipc",@"in-editor-controls"] containsObject:kind];
        VERIFY(result==([kind isEqual:@"disabled"] ? IMAXSubmitDisabled : dispatch ? IMAXSubmitDispatched : IMAXSubmitNotDispatched));
        VERIFY(r.presses==(dispatch ? 1 : 0));
        if(dispatch)VERIFY([d[@"submit_route"] isEqual:@"axpress-primary"]);
    }
    puts("Production submit scanner: readonly combobox + range, >160 cumulative ancestor visits, editable/error/truncated/duplicate/disabled/ambiguous IPC paths passed; real traversal, isolated AX IO.");
    return 0;
}

// The reported Codex empty composer contains toolbar buttons. Exercise the
// production resolver/ACK/history path, substituting only external AX attributes.
static int CheckEmptyComposerControls(NSString *root) {
    VERIFY(!IMAXComposerComboIsEditable(@NO, nil));
    VERIFY(!IMAXComposerComboIsEditable(@NO, AckRange(0,0)));
    VERIFY(!IMAXComposerComboIsEditable(nil, nil));
    VERIFY(IMAXComposerComboIsEditable(@YES, nil));
    VERIFY(IMAXComposerComboIsEditable(nil, AckRange(0,0)));
    VERIFY(!IMAXComposerComboIsEditable(@NO, @"invalid-range"));
    for (NSString *kind in @[@"toolbar", @"label-child", @"residue", @"chip", @"file", @"media", @"error", @"missing-count", @"payload-button", @"alias-button", @"contains-send", @"only-send", @"model-setting", @"lf-one", @"plain-chip", @"plain-chip-send", @"file-model", @"file-send", @"payload-button-send", @"file-model-exe", @"model-codex"]) {
        NativeStoredAcknowledgementProbe *p = StoredAcknowledgementFixture(@"v2|medium|com.openai.codex|pid:999999|title:empty-controls",
            [root stringByAppendingPathComponent:[kind stringByAppendingString:@"-controls.json"]]);
        if ([@[@"contains-send",@"payload-button-send"] containsObject:kind]) p.textView.string=@"Send the report";
        if ([kind isEqual:@"only-send"]) p.textView.string=@"Send";
        if ([kind isEqual:@"alias-button"]) p.confirmedChipAliases[@"$example"] = @[@"Translated skill"];
        p.onDispatch = ^(NativeAcknowledgementProbe *x) {
            SetAcknowledgementTarget(x, NO, @"web", [kind isEqual:@"lf-one"] ? @"\n" : @"", [kind isEqual:@"missing-count"] ? nil : [kind isEqual:@"lf-one"] ? @1 : @0);
            id original = (__bridge id)x.targetElement;
            [x.reader node:original][@"AXChildren"] = @[@"control"];
            NSMutableDictionary *button = [@{@"AXRole":@"AXButton", @"AXTitle":@"Send", @"AXChildren":@[]} mutableCopy];
            if ([@[@"payload-button",@"payload-button-send"] containsObject:kind]) button[@"AXTitle"] = x.textView.string;
            if ([kind isEqual:@"alias-button"]) button[@"AXTitle"] = @"Translated skill";
            if ([kind isEqual:@"chip"]) button[@"AXDOMClassList"] = @[@"inline-mention"];
            if ([kind isEqual:@"file"]) button[@"AXTitle"] = @"report.pdf";
            if ([kind isEqual:@"plain-chip"]) button[@"AXTitle"] = @"产品研发";
            if ([kind isEqual:@"plain-chip-send"]) button[@"AXTitle"] = @"Send the report";
            if ([kind isEqual:@"file-model"]) button[@"AXTitle"] = @"GPT-5.2.png";
            if ([kind isEqual:@"file-model-exe"]) button[@"AXTitle"] = @"GPT-5.2.exe";
            if ([kind isEqual:@"model-codex"]) button[@"AXTitle"] = @"GPT-5.2-Codex";
            if ([kind isEqual:@"file-send"]) button[@"AXTitle"] = @"Send report.pdf";
            if ([kind isEqual:@"model-setting"]) button[@"AXTitle"] = @"GPT-5.2";
            if ([kind isEqual:@"error"]) button[@"AXTitleError"] = @(kAXErrorCannotComplete);
            if ([@[@"label-child",@"residue",@"media"] containsObject:kind]) {
                button[@"AXChildren"] = @[@"leaf"];
                [x.reader setNode:@{@"AXRole":[kind isEqual:@"media"] ? @"AXImage" : @"AXStaticText",
                    @"AXValue":[kind isEqual:@"residue"] ? @"actual unsent content" : @"Send"} element:@"leaf"];
            }
            [x.reader setNode:button element:@"control"];
        };
        if ([@[@"contains-send",@"only-send",@"model-setting"] containsObject:kind]) {
            id input=(__bridge id)p.targetElement;
            [p.reader setNode:@{@"AXRole":@"AXTextArea",@"AXValue":@"",@"AXNumberOfCharacters":@0,@"AXChildren":@[@"pre-control"]} element:input];
            [p.reader setNode:@{@"AXRole":@"AXButton",@"AXTitle":[kind isEqual:@"model-setting"] ? @"GPT-5.2" : @"Send"} element:@"pre-control"];
            p.reader.codexComposer=YES;p.reader.submittedText=p.textView.string;
            AXError error=kAXErrorSuccess;BOOL placeholder=NO;
            VERIFY([[p.reader syncValueForElement:input placeholder:&placeholder error:&error] isEqual:@""] && IMAxErrorIsAllowedMissing(error));
        }
        if ([@[@"plain-chip-send",@"file-model",@"file-send",@"payload-button-send",@"file-model-exe"] containsObject:kind]) {
            id input=(__bridge id)p.targetElement;
            NSString *label=[kind isEqual:@"file-model"] ? @"GPT-5.2.png" : [kind isEqual:@"file-model-exe"] ? @"GPT-5.2.exe" : [kind isEqual:@"file-send"] ? @"Send report.pdf" : @"Send the report";
            [p.reader setNode:@{@"AXRole":@"AXTextArea",@"AXValue":@"",@"AXNumberOfCharacters":@0,@"AXChildren":@[@"pre-content"]} element:input];
            [p.reader setNode:@{@"AXRole":@"AXButton",@"AXTitle":label} element:@"pre-content"];
            p.reader.codexComposer=YES;p.reader.submittedText=p.textView.string;
            AXError error=kAXErrorSuccess;BOOL placeholder=NO;
            VERIFY([p.reader syncValueForElement:input placeholder:&placeholder error:&error] == nil);
        }
        [p syncAndSend];
        VERIFY(SpinUntil(3., ^BOOL { return !p.syncInFlight; }));
        BOOL accepted = [@[@"toolbar",@"label-child",@"missing-count",@"contains-send",@"only-send",@"model-setting",@"model-codex",@"lf-one"] containsObject:kind];
        VERIFY(p.dispatchedPresses == 1 && p.returnKeys == 0 && p.pasteKeys == 1);
        VERIFY(p.historyEntries.firstObject.wasSent == accepted);
        VERIFY((p.textView.string.length == 0) == accepted);
        VERIFY((p.unsyncedDrafts.count == 0) == accepted);
        if (accepted) {
            [p reconcileScopedFocusText:@"" selection:NSMakeRange(0,0) bundleID:@"com.openai.codex" appName:@"Codex"
                pid:999999 appIcon:nil contextKey:@"v2|medium|com.openai.codex|pid:999999|title:empty-controls"];
            VERIFY(!p.textView.string.length);
        }
        [p.privateBoard releaseGlobally];
    }
    puts("Empty composer controls: single submit, durable ACK and no refill; chips/files/media/IO errors retained.");
    return 0;
}

static int CheckVerifiedPlaceholderAcknowledgement(NSString *root) {
    NSString *hint = @"Plan, search, build anything";
    InputMirrorController *owner = [[InputMirrorController alloc] initWithDataDirectory:[root stringByAppendingPathComponent:@"r8-matrix"]];
    NSArray *positives = @[@"explicit", @"explicit-lf", @"zero", @"description", @"title", @"dom", @"origin", @"missing-count", @"descendant-dom", @"aggregate", @"empty-root-dom", @"lf"];
    NSArray *negatives = @[@"bare", @"mismatching-placeholder", @"count-conflict", @"negative-count", @"selection-end", @"selection-span", @"unknown", @"unknown-dom", @"object", @"two-leaves", @"unrelated-marker", @"search"];
    for (NSString *kind in [positives arrayByAddingObjectsFromArray:negatives]) {
        FixtureSubmissionReader *r = FixtureSubmissionReader.new;
        NSMutableDictionary *node = [@{@"AXRole": @"AXTextArea", @"AXValue": hint, @"AXNumberOfCharacters": @(hint.length), @"AXChildren": @[]} mutableCopy];
        if (![kind isEqual:@"bare"] && ![kind isEqual:@"unrelated-marker"]) node[@"AXSelectedTextRange"] = AckRange(0, 0);
        if ([kind hasPrefix:@"explicit"]) node[@"AXPlaceholderValue"] = hint;
        if ([kind isEqual:@"explicit-lf"]) node[@"AXValue"] = [hint stringByAppendingString:@"\n"];
        if ([kind isEqual:@"zero"]) { [node removeObjectForKey:@"AXSelectedTextRange"]; node[@"AXNumberOfCharacters"] = @0; }
        if ([kind isEqual:@"description"]) { [node removeObjectForKey:@"AXSelectedTextRange"]; node[@"AXDescription"] = hint; }
        if ([kind isEqual:@"title"]) { [node removeObjectForKey:@"AXSelectedTextRange"]; node[@"AXTitle"] = hint; }
        if ([kind isEqual:@"dom"]) { [node removeObjectForKey:@"AXSelectedTextRange"]; node[@"AXDOMClassList"] = @[@"is-editor-empty"]; }
        if ([kind isEqual:@"missing-count"]) [node removeObjectForKey:@"AXNumberOfCharacters"];
        if ([kind isEqual:@"mismatching-placeholder"]) node[@"AXPlaceholderValue"] = @"Ask something else";
        if ([kind isEqual:@"count-conflict"]) node[@"AXNumberOfCharacters"] = @2;
        if ([kind isEqual:@"negative-count"]) node[@"AXNumberOfCharacters"] = @(-1);
        if ([kind hasPrefix:@"selection-"]) {
            node[@"AXSelectedTextRange"] = AckRange([kind isEqual:@"selection-end"] ? hint.length : 0, [kind isEqual:@"selection-span"] ? 4 : 0);
            node[@"AXPlaceholderValue"] = hint; node[@"AXDescription"] = hint; node[@"AXDOMClassList"] = @[@"is-editor-empty"];
        }
        if ([kind hasPrefix:@"unknown"]) { node[@"AXValue"] = @"opaque unmatched text"; node[@"AXNumberOfCharacters"] = @21; node[@"AXDescription"] = node[@"AXValue"]; }
        if ([kind isEqual:@"unknown-dom"]) node[@"AXDOMClassList"] = @[@"is-editor-empty"];
        if ([kind isEqual:@"object"]) { node[@"AXValue"] = @"\uFFFC"; node[@"AXNumberOfCharacters"] = @1; }
        if ([kind isEqual:@"search"]) node[@"AXSubrole"] = @"AXSearchField";
        if ([@[@"descendant-dom", @"aggregate", @"empty-root-dom", @"two-leaves", @"unrelated-marker"] containsObject:kind]) {
            node[@"AXChildren"] = @[@"p"];
            NSMutableDictionary *p = [@{@"AXRole": @"AXStaticText", @"AXValue": hint, @"AXDOMClassList": @[@"is-editor-empty"]} mutableCopy];
            if ([kind isEqual:@"descendant-dom"]) [node removeObjectForKey:@"AXSelectedTextRange"];
            if ([kind isEqual:@"empty-root-dom"]) { node[@"AXValue"] = @""; node[@"AXNumberOfCharacters"] = @0; }
            if ([kind isEqual:@"aggregate"]) { p[@"AXChildren"] = @[@"leaf"]; [r setNode:@{@"AXRole": @"AXStaticText", @"AXValue": hint} element:@"leaf"]; }
            if ([kind isEqual:@"two-leaves"]) { node[@"AXChildren"] = @[@"p", @"p2"]; [r setNode:p element:@"p2"]; }
            if ([kind isEqual:@"unrelated-marker"]) p[@"AXValue"] = @"";
            [r setNode:p element:@"p"];
        }
        if ([kind isEqual:@"lf"]) { node[@"AXValue"] = @"\n"; node[@"AXNumberOfCharacters"] = @1; }
        [r setNode:node element:@"editor"];
        r.ackDiagnostic = [@{@"trigger_source": @"confirm_poll"} mutableCopy];
        BOOL result = [owner ackElementWasConsumed:@"editor" submitted:@"[MIRROR-TEST] sent payload" codex:YES reader:r];
        VERIFY(result == [positives containsObject:kind]);
        if (result) VERIFY([r.ackDiagnostic[@"reject_code"] isEqual:@"ACK_CONSUMED_OK"]);
        if ([kind isEqual:@"explicit"]) VERIFY([r.ackDiagnostic[@"value_shape"] isEqual:@"eq_ax_placeholder"]);
        if ([kind isEqual:@"missing-count"]) VERIFY([r.ackDiagnostic[@"count_bucket"] isEqual:@"missing"]);
        if ([kind isEqual:@"origin"]) VERIFY([r.ackDiagnostic[@"count_bucket"] isEqual:@"gt1"]);
        if ([kind isEqual:@"lf"]) VERIFY([r.ackDiagnostic[@"readback_shape"] isEqual:@"single_lf"]);
    }
    for (NSString *submitted in @[hint, [@"  " stringByAppendingString:hint], [hint stringByAppendingString:@"\n"]]) {
        FixtureSubmissionReader *r = FixtureSubmissionReader.new;
        [r setNode:@{@"AXRole": @"AXTextArea", @"AXValue": hint, @"AXNumberOfCharacters": @(hint.length), @"AXSelectedTextRange": AckRange(0,0), @"AXPlaceholderValue": hint} element:@"editor"];
        r.ackDiagnostic = NSMutableDictionary.new;
        VERIFY(![owner ackElementWasConsumed:@"editor" submitted:submitted codex:YES reader:r]);
        VERIFY([r.ackDiagnostic[@"reject_code"] isEqual:@"R_VALUE_EQUALS_SUBMITTED"]);
    }
    for (NSString *attribute in @[@"AXValue", @"AXNumberOfCharacters", @"AXPlaceholderValue", @"AXSelectedTextRange", @"AXDescription", @"AXTitle", @"AXDOMClassList"]) {
        for (id failure in @[@(kAXErrorCannotComplete), @(kAXErrorAPIDisabled), @"wrong-type"]) {
            FixtureSubmissionReader *r = FixtureSubmissionReader.new;
            NSMutableDictionary *node = [@{@"AXRole": @"AXTextArea", @"AXValue": hint, @"AXNumberOfCharacters": @(hint.length), @"AXSelectedTextRange": AckRange(0,0)} mutableCopy];
            if ([failure isKindOfClass:NSNumber.class]) node[[attribute stringByAppendingString:@"Error"]] = failure;
            else node[attribute] = [attribute isEqual:@"AXNumberOfCharacters"] ? (id)@"bad" : @42;
            [r setNode:node element:@"editor"];
            VERIFY(![owner ackElementWasConsumed:@"editor" submitted:@"sent payload" codex:YES reader:r]);
        }
    }
    NSDictionary *roleReasons = @{@"AXList": @"role_list", @"AXLink": @"role_link", @"AXButton": @"role_button", @"AXImage": @"role_image", @"AXToken": @"role_token"};
    for (NSString *role in roleReasons) {
        FixtureSubmissionReader *r = FixtureSubmissionReader.new;
        [r setNode:@{@"AXRole": @"AXTextArea", @"AXValue": @"", @"AXNumberOfCharacters": @0, @"AXChildren": @[@"child"]} element:@"editor"];
        [r setNode:@{@"AXRole": role} element:@"child"];
        r.ackDiagnostic = NSMutableDictionary.new;
        VERIFY(![owner ackElementWasConsumed:@"editor" submitted:@"sent payload" codex:YES reader:r]);
        VERIFY([r.ackDiagnostic[@"blocking_reason"] isEqual:roleReasons[role]]);
    }
    for (NSDictionary *mutation in @[@{@"AXValue": @"new user body", @"AXNumberOfCharacters": @13}, @{@"AXValue": @"\uFFFC", @"AXNumberOfCharacters": @1}, @{@"AXValueError": @(kAXErrorCannotComplete)}]) {
        FixtureChangingReadbackReader *r = FixtureChangingReadbackReader.new;
        [r setNode:@{@"AXRole": @"AXTextArea", @"AXValue": hint, @"AXNumberOfCharacters": @(hint.length), @"AXSelectedTextRange": AckRange(0,0)} element:@"editor"];
        r.nextReadback = mutation; r.ackDiagnostic = NSMutableDictionary.new;
        VERIFY(![owner ackElementWasConsumed:@"editor" submitted:@"sent payload" codex:YES reader:r]);
        VERIFY([r.ackDiagnostic[@"reject_code"] isEqual:mutation[@"AXValueError"] ? @"R_TEXT_READER_AX_ERROR" : @"R_TEXT_READER_UNCONSUMED"]);
    }
    // All four lifecycle entry points use the production C4/C5/C6 and real isolated history.
    for (NSUInteger mode = 0; mode < 4; mode++) {
        NSString *scope = @"v2|medium|com.openai.codex|pid:999999|title:isolated-r8";
        NSString *path = [root stringByAppendingPathComponent:[NSString stringWithFormat:@"r8-history-%lu.json", (unsigned long)mode]];
        NativeStoredAcknowledgementProbe *p = StoredAcknowledgementFixture(scope, path);
        p.onDispatch = ^(NativeAcknowledgementProbe *x) {
            SetAcknowledgementTarget(x, NO, @"editor", mode ? @"opaque unmatched text" : hint, mode ? @21 : @(hint.length));
            [x.reader node:(__bridge id)x.targetElement][@"AXSelectedTextRange"] = AckRange(0,0);
        };
        [p syncAndSend];
        VERIFY(SpinUntil(3, ^BOOL { return !p.syncInFlight; }));
        if (mode) {
            VERIFY(p.unsyncedDrafts.count == 1 && !p.historyEntries.firstObject.wasSent);
            SetAcknowledgementTarget((id)p, NO, @"editor", hint, @(hint.length));
            [p.reader node:(__bridge id)p.targetElement][@"AXSelectedTextRange"] = AckRange(0,0);
            if (mode == 1) { p.ackTraceSource = @"late_poll"; VERIFY([p reconcileLateSubmission]); }
            if (mode == 2) [p syncAndSend];
            if (mode == 3) VERIFY([p reconcileReturnedSubmissionForKey:[p currentDraftKey]]);
        }
        NSString *source = @[@"confirm_poll", @"late_poll", @"manual_return_recheck", @"returned_scope_reconcile"][mode];
        VERIFY(([p.ackTraceRecords filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"trigger_source == %@ AND reject_code == %@", source, @"ACK_CONSUMED_OK"]].count));
        VERIFY(!p.textView.string.length && !p.unsyncedDrafts.count && p.historyEntries.count == 1);
        VERIFY(p.historyEntries.firstObject.wasSent && !p.historyEntries.firstObject.manualRecoveryOnly);
        VERIFY(p.submissionRequests == 1 && !p.returnKeys && !p.resignWrites);
        [p.historyStore flushPendingWritesAndWait];
        NativeStoredDraftProbe *again = StoredDraftFixture(@"", scope, path); again.hasLocalEditsPendingSync = NO;
        VERIFY(!ReconcileDraft(again, @"", scope, NO));
        VERIFY(!again.textView.string.length && !again.unsyncedDrafts.count);
        [p.privateBoard releaseGlobally]; [again.privateBoard releaseGlobally];
    }
    puts("Verified placeholders: production C4/C5/C6 proof matrix, same-name/selection/error vetoes and four persisted lifecycle paths passed");
    return 0;
}

static int CheckBlockingProfiles(NSString *root) {
    NSString *payload=@"[PRIVATE_R9] alpha beta payload", *hint=@"A custom private hint";
    for(NSString *source in @[@"confirm_poll",@"late_poll",@"manual_return_recheck",@"returned_scope_reconcile",@"passive_empty_focus_probe"]) {
        for(NSString *kind in @[@"exact",@"part",@"single",@"root-placeholder",@"root-title",@"node-title",@"known",@"unknown",@"hidden",@"visible",@"dom-parent",@"dom-other",@"hidden-error",@"two-leaves",@"selected",@"selection-missing",@"role-group",@"role-editable",@"role-other",@"selection-error",@"multiline",@"fffc",@"long"]) {
            FixtureSubmissionReader *r=FixtureSubmissionReader.new;
            NSMutableDictionary *node=[@{@"AXRole":@"AXTextArea",@"AXValue":@"",@"AXNumberOfCharacters":@0,@"AXChildren":@[@"parent"],@"AXSelectedTextRange":AckRange(0,0)} mutableCopy];
            NSMutableDictionary *parent=[@{@"AXRole":@"AXGroup",@"AXChildren":@[@"child"]} mutableCopy];
            NSMutableDictionary *child=[@{@"AXRole":@"AXStaticText",@"AXValue":@"unmatched text"} mutableCopy];
            NSString *match=@"unmatched_other";
            if([kind isEqual:@"exact"]){child[@"AXValue"]=payload;match=@"eq_submitted_exact_or_norm";}
            if([kind isEqual:@"part"]){child[@"AXValue"]=@"alpha";match=@"part_of_submitted";}
            if([kind isEqual:@"single"])child[@"AXValue"]=@"z";
            if([kind isEqual:@"root-placeholder"]){child[@"AXValue"]=hint;node[@"AXPlaceholderValue"]=hint;match=@"eq_root_placeholder";}
            if([kind isEqual:@"root-title"]){child[@"AXValue"]=hint;node[@"AXTitle"]=hint;match=@"eq_root_desc_or_title";}
            if([kind isEqual:@"node-title"]){child[@"AXValue"]=hint;child[@"AXTitle"]=hint;match=@"eq_node_placeholder_desc_title";}
            if([kind isEqual:@"known"]){child[@"AXValue"]=@"Plan, search, build anything";match=@"known_placeholder";}
            if([kind isEqual:@"hidden"])parent[@"AXHidden"]=@YES;
            if([kind isEqual:@"visible"]){node[@"AXHidden"]=@NO;parent[@"AXHidden"]=@NO;child[@"AXHidden"]=@NO;}
            if([kind isEqual:@"dom-other"])parent[@"AXDOMClassList"]=@[@"ordinary-editor-node"];
            if([kind isEqual:@"selection-missing"])[node removeObjectForKey:@"AXSelectedTextRange"];
            if([kind isEqual:@"role-group"])child[@"AXRole"]=@"AXGroup";
            if([kind isEqual:@"role-editable"])child[@"AXRole"]=@"AXTextArea";
            if([kind isEqual:@"role-other"])child[@"AXRole"]=@"AXUnknown";
            if([kind isEqual:@"dom-parent"])parent[@"AXDOMClassList"]=@[@"is-editor-empty"];
            if([kind isEqual:@"hidden-error"])child[@"AXHiddenError"]=@(kAXErrorCannotComplete);
            if([kind isEqual:@"two-leaves"]){parent[@"AXChildren"]=@[@"child",@"second"];[r setNode:child element:@"second"];}
            if([kind isEqual:@"selected"])node[@"AXSelectedTextRange"]=AckRange(2,0);
            if([kind isEqual:@"selection-error"])node[@"AXSelectedTextRangeError"]=@(kAXErrorCannotComplete);
            if([kind isEqual:@"multiline"])child[@"AXValue"]=@"first\nsecond";
            if([kind isEqual:@"fffc"])child[@"AXValue"]=@"\uFFFC";
            if([kind isEqual:@"long"])child[@"AXValue"]=[@"x" stringByPaddingToLength:65 withString:@"x" startingAtIndex:0];
            [r setNode:node element:@"editor"];[r setNode:parent element:@"parent"];[r setNode:child element:@"child"];
            r.submittedText=payload;r.codexComposer=YES;r.ackDiagnostic=nil;AXError plainError=kAXErrorSuccess,traceError=kAXErrorSuccess;
            BOOL plain=[r hasBlockingContent:@"editor" error:&plainError];
            r.ackDiagnostic=[@{@"trigger_source":source} mutableCopy];BOOL traced=[r hasBlockingContent:@"editor" error:&traceError];
            VERIFY(plain==traced && plainError==traceError);
            if ([kind isEqual:@"root-placeholder"]) {
                VERIFY(!traced && traceError == kAXErrorSuccess);
                // The explicit placeholder is admissible, but the profiler must still classify it accurately.
                IMAXSubmissionEmptyState *state = [r emptyStateForElement:@"editor"];
                NSDictionary *profile = IMAXAckBlockingProfile(r, @"editor", state, @"child", hint, @"AXStaticText",
                    @[@"editor", @"parent", @"child"], NSProcessInfo.processInfo.systemUptime + .08, 96);
                VERIFY([profile[@"block_match_class"] isEqual:@"eq_root_placeholder"] &&
                       [profile[@"root_placeholder_present"] isEqual:@1]);
                continue;
            }
            VERIFY(traced);
            if([kind isEqual:@"selection-error"]){VERIFY(traceError==kAXErrorCannotComplete);continue;}
            VERIFY([r.ackDiagnostic[@"block_match_class"] isEqual:match]);
            VERIFY([r.ackDiagnostic[@"block_node_role"] isEqual:[kind isEqual:@"role-group"]?@"group":[kind isEqual:@"role-editable"]?@"editable":[kind isEqual:@"role-other"]?@"other":@"static_text"]);
            VERIFY([r.ackDiagnostic[@"block_depth_bucket"] isEqual:@"2_to_3"]);
            VERIFY([r.ackDiagnostic[@"block_leaf_bucket"] isEqual:[kind isEqual:@"two-leaves"]?@"gt1":@"1"]);
            VERIFY(([r.ackDiagnostic[@"block_len_bucket"] isEqual:[kind isEqual:@"long"]?@"gt64":[@[@"single",@"fffc"] containsObject:kind]?@"1":@"2_to_64"]));
            VERIFY([r.ackDiagnostic[@"root_placeholder_present"] isEqual:[kind isEqual:@"root-placeholder"]?@1:@0]);
            VERIFY([r.ackDiagnostic[@"block_multiline"] isEqual:[kind isEqual:@"multiline"]?@1:@0]);
            VERIFY([r.ackDiagnostic[@"block_has_fffc"] isEqual:[kind isEqual:@"fffc"]?@1:@0]);
            VERIFY([r.ackDiagnostic[@"block_dom_class"] isEqual:[kind isEqual:@"dom-parent"]?@"placeholder_or_empty":[kind isEqual:@"dom-other"]?@"other_classes":@"none"]);
            VERIFY([r.ackDiagnostic[@"root_sel_class"] isEqual:[kind isEqual:@"selection-missing"]?@"missing":[kind isEqual:@"selected"]?@"nonzero":@"origin_0_0"]);
            if([kind isEqual:@"visible"])VERIFY([r.ackDiagnostic[@"block_node_hidden"] isEqual:@"0"]);
            if([kind isEqual:@"dom-other"])VERIFY([r.ackDiagnostic[@"block_dom_class"] isEqual:@"other_classes"]);
            if([kind isEqual:@"selection-missing"])VERIFY([r.ackDiagnostic[@"root_sel_class"] isEqual:@"missing"]);
            if([kind isEqual:@"hidden"])VERIFY([r.ackDiagnostic[@"block_node_hidden"] isEqual:@"1"]);
            if([kind isEqual:@"hidden-error"])VERIFY([r.ackDiagnostic[@"block_node_hidden"] isEqual:@"missing"]);
            if([kind isEqual:@"dom-parent"])VERIFY([r.ackDiagnostic[@"block_dom_class"] isEqual:@"placeholder_or_empty"]);
            if([kind isEqual:@"selected"])VERIFY([r.ackDiagnostic[@"root_sel_class"] isEqual:@"nonzero"]);
            NSString *json=[[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:IMAXAckSanitize(r.ackDiagnostic) options:0 error:NULL] encoding:NSUTF8StringEncoding];
            VERIFY(![json containsString:payload] && ![json containsString:hint] && ![json containsString:@"unmatched text"]);
        }
    }
    // Exhausted diagnostic budget is never reported as a proven single leaf.
    FixtureSubmissionReader *r=FixtureSubmissionReader.new;[r setNode:@{@"AXValue":@"",@"AXNumberOfCharacters":@0} element:@"root"];
    IMAXSubmissionEmptyState *state=[r emptyStateForElement:@"root"];
    NSDictionary *profile=IMAXAckBlockingProfile(r,@"root",state,@"child",@"",@"AXStaticText",@[@"root",@"child"],NSProcessInfo.processInfo.systemUptime,0);
    VERIFY([profile[@"block_leaf_bucket"] isEqual:@"gt1"] && [profile[@"root_sel_class"] isEqual:@"invalid_or_error"]);
    VERIFY([profile[@"block_len_bucket"] isEqual:@"0"] && [profile[@"block_match_class"] isEqual:@"none"]);
    // Complete empty snapshots can prove zero leaves; expired or incomplete reads cannot.
    [r setNode:@{@"AXValue":@"",@"AXNumberOfCharacters":@0,@"AXSelectedTextRange":AckRange(0,0),@"AXChildren":@[@"child"]} element:@"root"];
    [r setNode:@{@"AXValue":@"",@"AXChildren":@[]} element:@"child"];
    state=[r emptyStateForElement:@"root"];
    for(NSArray *path in @[@[@"root",@"child"],@[@"root",@"a",@"b",@"c",@"child"]]) {
        NSDictionary *complete=IMAXAckBlockingProfile(r,@"root",state,@"child",@"",@"AXStaticText",path,NSProcessInfo.processInfo.systemUptime+1.0,32);
        VERIFY([complete[@"block_leaf_bucket"] isEqual:@"0"]);
        VERIFY([complete[@"block_len_bucket"] isEqual:@"0"] && [complete[@"block_match_class"] isEqual:@"none"]);
        VERIFY([complete[@"block_depth_bucket"] isEqual:path.count==2?@"1":@"gt3"]);
        VERIFY([complete[@"root_sel_class"] isEqual:@"origin_0_0"]);
    }
    // Exercise actual malformed/AX-error selections with a future deadline, not timeout.
    for(NSDictionary *selection in @[@{@"AXSelectedTextRange":@42},@{@"AXSelectedTextRange":AckRange(-1,0)},@{@"AXSelectedTextRange":AckRange(0,-1)},@{@"AXSelectedTextRangeError":@(kAXErrorCannotComplete)}]) {
        NSMutableDictionary *node=[@{@"AXValue":@"",@"AXNumberOfCharacters":@0,@"AXChildren":@[@"child"]} mutableCopy];
        [node addEntriesFromDictionary:selection];[r setNode:node element:@"root"];
        NSDictionary *invalid=IMAXAckBlockingProfile(r,@"root",state,@"child",@"",@"AXStaticText",@[@"root",@"child"],NSProcessInfo.processInfo.systemUptime+1.0,32);
        VERIFY([invalid[@"root_sel_class"] isEqual:@"invalid_or_error"]);
        VERIFY([invalid[@"block_leaf_bucket"] isEqual:@"0"]);
    }
    puts("R9 blocking profiles: all confirmation sources, relation enums, ancestor DOM/hidden, conservative budgets, policy parity and no raw values passed");
    return 0;
}

@interface R9ObservationFront : NSObject
@property(nonatomic) pid_t processIdentifier;
@property(nonatomic,copy) NSString *bundleIdentifier;
@property(nonatomic,copy) NSString *localizedName;
@property(nonatomic,strong) NSImage *icon;
@end
@implementation R9ObservationFront
@end
static R9ObservationFront *R9Front(BOOL supported) {
    R9ObservationFront *front=R9ObservationFront.new;front.processIdentifier=supported?999999:888888;
    front.bundleIdentifier=supported?@"com.openai.codex":@"com.apple.finder";front.localizedName=supported?@"Codex":@"Finder";return front;
}
@interface NativeObservationParity : NativeStoredAcknowledgementProbe
@property(nonatomic,strong) R9ObservationFront *workspaceFront;
@property(nonatomic) BOOL withoutDiagnostics;
@end
@implementation NativeObservationParity
- (NSRunningApplication *)frontmostWorkspaceApplication { return (id)self.workspaceFront; }
- (IMAttachmentReplayContext *)newTxDiagnosticForEntry:(NSString *)entry { return self.withoutDiagnostics?nil:[super newTxDiagnosticForEntry:entry]; }
- (NSMutableDictionary *)newAckDiagnosticForDraft:(InputMirrorDraft *)draft source:(NSString *)source { return self.withoutDiagnostics?nil:[super newAckDiagnosticForDraft:draft source:source]; }
@end

@interface NativeDiagnosticParityProbe : NativeInjectionProbe
@property(nonatomic) BOOL diagnosticsDisabled;
@end
@implementation NativeDiagnosticParityProbe
- (IMAttachmentReplayContext *)newTxDiagnosticForEntry:(NSString *)entry { return self.diagnosticsDisabled ? nil : [super newTxDiagnosticForEntry:entry]; }
- (void)recordAckDiagnostic:(NSDictionary *)record { if (!self.diagnosticsDisabled) [super recordAckDiagnostic:record]; }
@end

@interface FixtureSyncValueReader : FixtureSubmissionReader
@property(nonatomic) NSUInteger valueReads;
@property(nonatomic) NSUInteger countReads;
@property(nonatomic) NSUInteger selectionReads;
@property(nonatomic, copy) NSArray *selectionSequence;
@property(nonatomic) AXError rangeError;
@property(nonatomic, copy) NSString *rangeText;
@end
@implementation FixtureSyncValueReader
- (id)attribute:(CFStringRef)attribute ofElement:(id)element error:(AXError *)error {
    if ([element isEqual:@"editor"]) {
        if (CFEqual(attribute, kAXValueAttribute)) self.valueReads++;
        if (CFEqual(attribute, kAXNumberOfCharactersAttribute)) self.countReads++;
        if (self.valueReads > 1 || self.countReads > 1) {
            if (error) *error = kAXErrorCannotComplete;
            return nil;
        }
        if (CFEqual(attribute, kAXSelectedTextRangeAttribute) && self.selectionSequence.count) {
            NSUInteger idx = MIN(self.selectionReads++, self.selectionSequence.count - 1);
            id item = self.selectionSequence[idx];
            if ([item isKindOfClass:NSNumber.class]) {
                if (error) *error = (AXError)[item intValue];
                return nil;
            }
            if (error) *error = kAXErrorSuccess;
            return item;
        }
    }
    return [super attribute:attribute ofElement:element error:error];
}
- (NSString *)stringForRangeOfElement:(id)element count:(NSUInteger)count error:(AXError *)error {
    if (error) *error = self.rangeError;
    return self.rangeError == kAXErrorSuccess ? self.rangeText : nil;
}
@end

static int CheckTransmissionReadback(void) {
    NSString *hint = @"Plan, search, build anything";
    NSArray *cases = @[
        @[@"text", @{@"AXValue":@"正常正文", @"AXNumberOfCharacters":@4}, @"正常正文"],
        @[@"styled", @{@"AXValue":[[NSAttributedString alloc] initWithString:@"A\nB"], @"AXNumberOfCharacters":@3}, @"A\nB"],
        @[@"chip", @{@"AXValue":@"上下文\uFFFC", @"AXNumberOfCharacters":@4}, @"上下文\uFFFC"],
        @[@"range", @{@"AXNumberOfCharacters":@3}, @"a中c"],
        @[@"range-short", @{@"AXNumberOfCharacters":@4}, NSNull.null],
        @[@"range-failed", @{@"AXNumberOfCharacters":@3}, NSNull.null],
        @[@"no-evidence", @{}, NSNull.null],
        @[@"strict-empty", @{@"AXValue":@""}, @""],
        @[@"missing-value-zero", @{@"AXNumberOfCharacters":@0}, @""],
        @[@"count-with-body", @{@"AXNumberOfCharacters":@0, @"AXValue":@"unknown body"}, NSNull.null],
        @[@"value-error", @{@"AXNumberOfCharacters":@0, @"AXValueError":@(kAXErrorCannotComplete)}, NSNull.null],
        @[@"count-error", @{@"AXValue":@"present", @"AXNumberOfCharactersError":@(kAXErrorCannotComplete)}, NSNull.null],
        @[@"invalid-count", @{@"AXValue":@"present", @"AXNumberOfCharacters":@(-1)}, NSNull.null],
        @[@"boolean-count", @{@"AXValue":@"", @"AXNumberOfCharacters":@NO}, NSNull.null],
        @[@"wrong-value-type", @{@"AXNumberOfCharacters":@0, @"AXValue":@3}, NSNull.null],
        @[@"placeholder", @{@"AXValue":hint, @"AXNumberOfCharacters":@0, @"AXPlaceholderValue":hint}, hint],
        @[@"explicit-placeholder-with-count", @{@"AXValue":hint, @"AXNumberOfCharacters":@(hint.length), @"AXPlaceholderValue":hint}, hint],
        @[@"codex-empty-lf-count1", @{@"AXValue":@"\n", @"AXNumberOfCharacters":@1}, @""],
        @[@"codex-empty-lf-nocount", @{@"AXValue":@"\n"}, @""],
        @[@"ambiguous-hint-count", @{@"AXValue":hint, @"AXNumberOfCharacters":@(hint.length)}, NSNull.null],
        @[@"ambiguous-hint-no-count", @{@"AXValue":hint}, NSNull.null],
        @[@"intentional-hint", @{@"AXValue":hint, @"AXNumberOfCharacters":@(hint.length)}, hint],
        @[@"same-as-payload-zero", @{@"AXValue":hint, @"AXNumberOfCharacters":@0}, NSNull.null],
        @[@"attachment", @{@"AXValue":@"", @"AXNumberOfCharacters":@0, @"AXChildren":@[@"object"]}, NSNull.null],
        @[@"subtree-error", @{@"AXValue":@"", @"AXNumberOfCharacters":@0, @"AXChildrenError":@(kAXErrorCannotComplete)}, NSNull.null]
    ];
    for (NSArray *entry in cases) {
        FixtureSyncValueReader *r = FixtureSyncValueReader.new;
        NSString *kind = entry[0];
        r.codexComposer = YES; r.submittedText = ([kind isEqual:@"intentional-hint"] || [kind isEqual:@"same-as-payload-zero"]) ? hint : @"其他稿件";
        r.rangeText = @"a中c";
        if ([kind isEqual:@"range-failed"]) r.rangeError = kAXErrorCannotComplete;
        NSMutableDictionary *node = [@{@"AXRole":@"AXTextArea", @"AXSelectedTextRange":AckRange(0,0)} mutableCopy];
        [node addEntriesFromDictionary:entry[1]]; [r setNode:node element:@"editor"];
        [r setNode:@{@"AXRole":@"AXImage"} element:@"object"];
        AXError status = kAXErrorSuccess; BOOL placeholder = NO;
        NSString *text = [r syncValueForElement:@"editor" placeholder:&placeholder error:&status];
        VERIFY(r.valueReads == 1 && r.countReads == 1);
        if (entry[2] == NSNull.null) { VERIFY(!text && status != kAXErrorSuccess && !placeholder); }
        else {
            VERIFY(status == kAXErrorSuccess && [text isEqual:entry[2]]);
            VERIFY(placeholder == ([kind isEqual:@"placeholder"] || [kind isEqual:@"explicit-placeholder-with-count"]));
            if (placeholder) VERIFY(text.length > 0);
        }
    }
    // Non-Codex empty paragraph LF: pre-clear requires DOM evidence + {0,0} selection;
    // post-clear (allowNonCodexEmptyParagraphLF) accepts {0,0} or missing selection while rejecting
    // nonzero selection, blocking children, count mismatches, and hard AX errors.
    NSArray *nonCodexCases = @[
        @[@"dom-class-lf-count1", @NO, @{@"AXValue":@"\n", @"AXNumberOfCharacters":@1, @"AXSelectedTextRange":AckRange(0,0), @"AXDOMClassList":@[@"ProseMirror"]}, @""],
        @[@"dom-class-lf-count0", @NO, @{@"AXValue":@"\n", @"AXNumberOfCharacters":@0, @"AXSelectedTextRange":AckRange(0,0), @"AXDOMClassList":@[@"ProseMirror"]}, @""],
        @[@"dom-class-lf-nocount", @NO, @{@"AXValue":@"\n", @"AXSelectedTextRange":AckRange(0,0), @"AXDOMClassList":@[]}, @""],
        @[@"dom-id-lf-count1", @NO, @{@"AXValue":@"\n", @"AXNumberOfCharacters":@1, @"AXSelectedTextRange":AckRange(0,0), @"AXDOMIdentifier":@"composer"}, @""],
        @[@"dom-placeholder-child-lf", @NO, @{@"AXValue":@"\n", @"AXNumberOfCharacters":@1, @"AXSelectedTextRange":AckRange(0,0), @"AXDOMClassList":@[@"lexical-editor"], @"AXChildren":@[@"ph-child"]}, @""],
        @[@"dom-attachment-child-lf", @NO, @{@"AXValue":@"\n", @"AXNumberOfCharacters":@1, @"AXSelectedTextRange":AckRange(0,0), @"AXDOMClassList":@[@"ProseMirror"], @"AXChildren":@[@"object"]}, NSNull.null],
        @[@"dom-unknown-child-lf", @NO, @{@"AXValue":@"\n", @"AXNumberOfCharacters":@1, @"AXSelectedTextRange":AckRange(0,0), @"AXDOMClassList":@[@"ProseMirror"], @"AXChildren":@[@"text-child"]}, NSNull.null],
        @[@"dom-bad-class-type-with-id", @NO, @{@"AXValue":@"\n", @"AXNumberOfCharacters":@1, @"AXSelectedTextRange":AckRange(0,0), @"AXDOMClassList":@42, @"AXDOMIdentifier":@"composer"}, NSNull.null],
        @[@"dom-bad-class-member", @NO, @{@"AXValue":@"\n", @"AXNumberOfCharacters":@1, @"AXSelectedTextRange":AckRange(0,0), @"AXDOMClassList":@[@7]}, NSNull.null],
        @[@"dom-bad-id-type", @NO, @{@"AXValue":@"\n", @"AXNumberOfCharacters":@1, @"AXSelectedTextRange":AckRange(0,0), @"AXDOMIdentifier":@99}, NSNull.null],
        @[@"native-no-dom-lf-preclear", @NO, @{@"AXValue":@"\n", @"AXNumberOfCharacters":@1, @"AXSelectedTextRange":AckRange(0,0)}, @"\n"],
        @[@"dom-nonzero-sel-lf", @NO, @{@"AXValue":@"\n", @"AXNumberOfCharacters":@1, @"AXSelectedTextRange":AckRange(1,0), @"AXDOMClassList":@[@"ProseMirror"]}, @"\n"],
        @[@"dom-count2-lf", @NO, @{@"AXValue":@"\n", @"AXNumberOfCharacters":@2, @"AXSelectedTextRange":AckRange(0,0), @"AXDOMClassList":@[@"ProseMirror"]}, @"\n"],
        @[@"dom-sel-error-lf", @NO, @{@"AXValue":@"\n", @"AXNumberOfCharacters":@1, @"AXSelectedTextRangeError":@(kAXErrorCannotComplete), @"AXDOMClassList":@[@"ProseMirror"]}, NSNull.null],
        @[@"dom-class-error-lf", @NO, @{@"AXValue":@"\n", @"AXNumberOfCharacters":@1, @"AXSelectedTextRange":AckRange(0,0), @"AXDOMClassListError":@(kAXErrorCannotComplete)}, NSNull.null],
        @[@"post-clear-lf-origin", @YES, @{@"AXValue":@"\n", @"AXNumberOfCharacters":@1, @"AXSelectedTextRange":AckRange(0,0)}, @""],
        @[@"post-clear-lf-missing-sel", @YES, @{@"AXValue":@"\n", @"AXNumberOfCharacters":@1}, @""],
        @[@"post-clear-lf-nonzero-sel", @YES, @{@"AXValue":@"\n", @"AXNumberOfCharacters":@1, @"AXSelectedTextRange":AckRange(1,0)}, @"\n"],
        @[@"post-clear-lf-dom-failure", @YES, @{@"AXValue":@"\n", @"AXNumberOfCharacters":@1, @"AXSelectedTextRange":AckRange(0,0), @"AXDOMClassListError":@(kAXErrorFailure)}, NSNull.null],
        @[@"post-clear-lf-attachment", @YES, @{@"AXValue":@"\n", @"AXNumberOfCharacters":@1, @"AXSelectedTextRange":AckRange(0,0), @"AXChildren":@[@"object"]}, NSNull.null],
        @[@"post-clear-nonempty", @YES, @{@"AXValue":@"still there", @"AXNumberOfCharacters":@11, @"AXSelectedTextRange":AckRange(0,0)}, @"still there"]
    ];
    for (NSArray *entry in nonCodexCases) {
        FixtureSyncValueReader *r = FixtureSyncValueReader.new;
        r.codexComposer = NO;
        r.allowNonCodexEmptyParagraphLF = [entry[1] boolValue];
        r.submittedText = @"其他稿件";
        NSMutableDictionary *node = [@{@"AXRole":@"AXTextArea"} mutableCopy];
        [node addEntriesFromDictionary:entry[2]];
        [r setNode:node element:@"editor"];
        [r setNode:@{@"AXRole":@"AXImage"} element:@"object"];
        [r setNode:@{@"AXRole":@"AXStaticText", @"AXValue":@"Ask anything", @"AXDOMClassList":@[@"placeholder"]} element:@"ph-child"];
        [r setNode:@{@"AXRole":@"AXStaticText", @"AXValue":@"unsent text"} element:@"text-child"];
        AXError status = kAXErrorSuccess; BOOL placeholder = NO;
        NSString *text = [r syncValueForElement:@"editor" placeholder:&placeholder error:&status];
        VERIFY(r.valueReads == 1 && r.countReads == 1);
        if (entry[3] == NSNull.null) { VERIFY(!text && status != kAXErrorSuccess && !placeholder); }
        else { VERIFY(status == kAXErrorSuccess && [text isEqual:entry[3]] && !placeholder); }
    }
    // Second selection read drift ({0,0} -> {1,0} or {0,0} -> kAXErrorFailure) must fail closed,
    // and enabling allowNonCodexEmptyParagraphLF must never relax submission acknowledgement.
    for (NSArray *seq in @[@[AckRange(0,0), AckRange(1,0)], @[AckRange(0,0), @(kAXErrorFailure)]]) {
        for (NSNumber *postClear in @[@NO, @YES]) {
            FixtureSyncValueReader *r = FixtureSyncValueReader.new;
            r.codexComposer = NO; r.allowNonCodexEmptyParagraphLF = postClear.boolValue; r.submittedText = @"其他稿件";
            r.selectionSequence = seq;
            [r setNode:@{@"AXRole":@"AXTextArea", @"AXValue":@"\n", @"AXNumberOfCharacters":@1, @"AXDOMClassList":@[@"ProseMirror"]} element:@"editor"];
            AXError status = kAXErrorSuccess; BOOL placeholder = NO;
            NSString *text = [r syncValueForElement:@"editor" placeholder:&placeholder error:&status];
            VERIFY(!text && status != kAXErrorSuccess && !placeholder && r.selectionReads == 2);
        }
    }
    {
        FixtureSubmissionReader *ackReader = FixtureSubmissionReader.new;
        ackReader.codexComposer = NO; ackReader.allowNonCodexEmptyParagraphLF = YES; ackReader.submittedText = @"其他稿件";
        [ackReader setNode:@{@"AXRole":@"AXTextArea", @"AXValue":@"\n", @"AXNumberOfCharacters":@1, @"AXSelectedTextRange":AckRange(0,0), @"AXDOMClassList":@[@"ProseMirror"]} element:@"editor"];
        VERIFY(![ackReader emptyStateForElement:@"editor"].consumed);
        AXError ackErr = kAXErrorSuccess;
        VERIFY([[ackReader textForElement:@"editor" error:&ackErr] isEqual:@"\n"] && ackErr == kAXErrorSuccess);
    }
    // End-to-end non-Codex (e.g. Antigravity) empty-paragraph LF send, clear-to-placeholder, and post-clear recovery.
    for (NSString *scenario in @[@"dom-empty-lf", @"clear-to-lf", @"clear-to-placeholder", @"clear-stuck"]) {
        NativeAcknowledgementProbe *p = AcknowledgementFixture(@"v2|medium|com.google.antigravity|pid:999999|title:Chat");
        p.targetBundleID = @"com.google.antigravity";
        p.targetAppName = @"Antigravity";
        p.usesProductionSyncRead = YES;
        p.acceptsAXWrite = YES;
        p.silentAXWriteNoop = YES;
        id input = (__bridge id)p.targetElement;
        BOOL isDomEmpty = [scenario isEqual:@"dom-empty-lf"];
        BOOL isClearToLF = [scenario isEqual:@"clear-to-lf"];
        BOOL isClearToPlaceholder = [scenario isEqual:@"clear-to-placeholder"];
        SetAcknowledgementTarget(p, NO, @"editor", isDomEmpty ? @"\n" : @"old text", isDomEmpty ? @1 : @8);
        [p.reader node:input][@"AXSelectedTextRange"] = AckRange(0, 0);
        if (isDomEmpty) [p.reader node:input][@"AXDOMClassList"] = @[@"ProseMirror"];
        __weak NativeAcknowledgementProbe *wp = p;
        p.onPostKey = ^(CGKeyCode key, CGEventFlags flags) {
            NativeAcknowledgementProbe *s = wp; if (!s) return;
            if (key == kVK_Delete && isClearToLF) {
                [s.reader node:input][@"AXValue"] = @"\n";
                [s.reader node:input][@"AXNumberOfCharacters"] = @1;
                [s.reader node:input][@"AXSelectedTextRange"] = AckRange(0, 0);
            } else if (key == kVK_Delete && isClearToPlaceholder) {
                [s.reader node:input][@"AXValue"] = @"Ask anything";
                [s.reader node:input][@"AXPlaceholderValue"] = @"Ask anything";
                [s.reader node:input][@"AXNumberOfCharacters"] = @12;
                [s.reader node:input][@"AXSelectedTextRange"] = AckRange(0, 0);
            }
            if (key == kVK_ANSI_V && (flags & kCGEventFlagMaskCommand)) {
                NSString *pasted = [s.privateBoard stringForType:NSPasteboardTypeString] ?: @"";
                [s.reader node:input][@"AXValue"] = pasted;
                [s.reader node:input][@"AXNumberOfCharacters"] = @(pasted.length);
            }
        };
        p.onDispatch = ^(NativeAcknowledgementProbe *x) {
            SetAcknowledgementTarget(x, NO, @"editor", @"", @0);
        };
        [p syncAndSend];
        VERIFY(SpinUntil(3, ^BOOL { return !p.syncInFlight; }));
        if ([scenario isEqual:@"clear-stuck"]) {
            VERIFY(p.deleteKeys == 1 && p.pasteKeys == 0 && p.submissionRequests == 0 && p.sentRecords == 0);
            VERIFY([p.txTraceRecords.lastObject[@"tx_outcome"] isEqual:@"FAIL_WRITE_UNVERIFIED"]);
            VERIFY([p.txTraceRecords.lastObject[@"paste_attempt_plan"] isEqual:@"clear_unverified"]);
        } else {
            VERIFY(p.pasteKeys == 1 && p.dispatchedPresses == 1 && p.sentRecords == 1);
            VERIFY(p.deleteKeys == (isDomEmpty ? 0 : 1));
            VERIFY(p.textView.string.length == 0 && p.unsyncedDrafts.count == 0);
        }
        [p.privateBoard releaseGlobally];
    }
    puts("R11 transmission readback: single root tuple, plain/rich text, chips, range fallback, strict empty, non-Codex empty paragraph LF, placeholders and error vetoes passed");
    return 0;
}

static int CheckWriteScopeAndReadback(NSString *root) {
    if (CheckTransmissionReadback()) return 1;
    NSMutableDictionary *windowTrace = NSMutableDictionary.new;
    for (NSNumber *emptyWindow in @[@(kAXErrorNoValue), @(kAXErrorAttributeUnsupported), @(kAXErrorCannotComplete)]) {
        VERIFY(IMAXWindowQueryMatches(@"window", nil, emptyWindow.intValue, @"focus", @"window", kAXErrorSuccess, windowTrace));
        VERIFY([windowTrace[@"window_check_code"] isEqual:@"fallback_element_window"]);
    }
    VERIFY(!IMAXWindowQueryMatches(@"window", @"other", kAXErrorSuccess, @"focus", @"window", kAXErrorSuccess, windowTrace));
    VERIFY([windowTrace[@"window_check_code"] isEqual:@"window_mismatch"]);
    VERIFY(!IMAXWindowQueryMatches(@"window", nil, kAXErrorNoValue, @"focus", @"window", kAXErrorInvalidUIElement, windowTrace));
    VERIFY(!IMAXWindowQueryMatches(@"window", nil, kAXErrorAPIDisabled, @"focus", @"window", kAXErrorSuccess, windowTrace));
    for (NSString *strength in @[@"strong", @"medium", @"weak"]) {
        NSString *scope = [NSString stringWithFormat:@"v2|%@|com.openai.codex|thread:r11-scope", strength];
        NativeAcknowledgementProbe *p = AcknowledgementFixture(scope);
        id original = (__bridge id)p.targetElement;
        for (NSString *state in @[@"web", @"editor", @"alive", @"two", @"search", @"window", @"context", @"error"]) {
            SetAcknowledgementTarget(p, YES, [state isEqual:@"editor"] ? @"editor" : @"web", @"", @0);
            NSMutableDictionary *candidate = [p.reader node:@"replacement-editor"];
            if ([state isEqual:@"alive"]) [p.reader node:original][@"editable"] = @YES;
            if ([state isEqual:@"two"]) {
                [p.reader setNode:candidate element:@"second-editor"];
                [p.reader node:@"composer-group"][@"AXChildren"] = @[@"second-editor", @"replacement-editor"];
            }
            if ([state isEqual:@"search"]) candidate[@"AXSubrole"] = @"AXSearchField";
            if ([state isEqual:@"window"]) candidate[@"window"] = @"other-window";
            if ([state isEqual:@"context"]) candidate[@"context"] = @"other-thread";
            if ([state isEqual:@"error"]) candidate[@"AXPlaceholderValueError"] = @(kAXErrorCannotComplete);
            id result = IMAXResolveSyncTargetInput(p.targetPID, original, p.focusedWindow, scope, p.cachedWorkspaceRoot, p.reader);
            BOOL accept = ![strength isEqual:@"weak"] && ([state isEqual:@"web"] || [state isEqual:@"editor"]);
            VERIFY(accept ? [result isEqual:@"replacement-editor"] : !result);
        }
        SetAcknowledgementTarget(p, NO, @"web", @"", @0);
        VERIFY(IMAXFocusPreservesSubmissionContinuity(@"web-area", original, p.focusedWindow, p.reader));
        VERIFY(IMAXFocusPreservesSubmissionContinuity(p.focusedWindow, original, p.focusedWindow, p.reader));
        VERIFY(IMAXFocusPreservesSubmissionContinuity(@"stop-button", original, p.focusedWindow, p.reader));
        [p.reader node:@"stop-button"][@"window"] = @"different-window";
        VERIFY(!IMAXFocusPreservesSubmissionContinuity(@"stop-button", original, p.focusedWindow, p.reader));
        [p.privateBoard releaseGlobally];
    }
    FixtureSubmissionReader *reader = FixtureSubmissionReader.new;
    reader.codexComposer = YES; reader.submittedText = @"submitted content";
    for (NSString *raw in @[@"", @"\n"]) {
        for (NSString *hint in @[@"unique empty composer", reader.submittedText, @"two\nlines"]) {
            [reader setNode:@{@"AXRole":@"AXTextArea", @"AXValue":raw, @"AXNumberOfCharacters":@0,
                @"AXPlaceholderValue":hint, @"AXChildren":@[@"leaf"]} element:@"editor"];
            [reader setNode:@{@"AXRole":@"AXStaticText", @"AXValue":hint, @"AXChildren":@[]} element:@"leaf"];
            IMAXSubmissionEmptyState *state = [reader emptyStateForElement:@"editor"];
            BOOL admissible = [hint isEqual:@"unique empty composer"];
            VERIFY(state.consumed && (admissible ? [state.acceptedPlaceholder isEqual:hint] : !state.acceptedPlaceholder));
            AXError e = kAXErrorSuccess;
            VERIFY([reader hasBlockingContent:@"editor" error:&e] == !admissible);
        }
    }
    InputMirrorController *owner = [[InputMirrorController alloc] initWithDataDirectory:[root stringByAppendingPathComponent:@"r11-transport"]];
    owner.unsyncedDrafts[@"pending"] = InputMirrorDraft.new;
    NSUInteger count = owner.ackTraceRecords.count;
    for (NSUInteger i = 0; i < 40; i++) VERIFY(![owner reconcileReturnedSubmissionForKey:@"pending"]);
    VERIFY(owner.ackTraceRecords.count == count);
    NSDictionary *allowed = @{@"tx_outcome":@"SETTLE_SNAPSHOT", @"settle_target_alive":@0, @"pre_paste_bucket":@"ax_error",
        @"paste_attempt_plan":@"s1_reconcile_only", @"local_origin_mask":@"multi_paste",
        @"window_check_code":@"fallback_element_window", @"submit_fallback_reason":@"frame_invalid",
        @"last_ack_reject_code":@"R_FOCUS_QUERY_AX_ERROR", @"paste_route":@"existing_match"};
    VERIFY([IMAXTxSanitize(allowed) isEqual:allowed]);
    NSString *secret = @"private-invalid-field-value";
    NSMutableDictionary *bad = NSMutableDictionary.new;
    for (NSString *key in allowed) bad[key] = secret;
    VERIFY(!IMAXTxSanitize(bad).count);
    bad[@"tx_outcome"] = @"SETTLE_SNAPSHOT";
    bad[@"tx_entry"] = @"tx_settle_300ms";
    [owner recordTxDiagnosticRecord:bad];
    NSString *path = [owner.dataDirectory stringByAppendingPathComponent:@"input-mirror-ack-diagnostics.json"];
    [owner.historyStore flushPendingWritesAndWait];
    NSString *wire = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL];
    VERIFY(wire.length && ![wire containsString:secret]);
    puts("R11 write scope: window identity, unique remount, retained focus, explicit placeholder, zero empty-transaction churn and private diagnostic whitelist passed");
    return 0;
}

static int CheckTxDiagnostics(NSString *root) {
    if (CheckWriteScopeAndReadback(root)) return 1;
    NSString *sentinel = @"PRIVATE_R9_SENTINEL_1a78";
    InputMirrorController *owner = [[InputMirrorController alloc] initWithDataDirectory:[root stringByAppendingPathComponent:@"r9-double-ring"]];
    NSDictionary *tx = @{@"tx_seq": @7, @"tx_entry": @"sync_and_send", @"tx_outcome": @"FAIL_FOCUS_UNRESOLVED", @"panel_visible_at_end": @0,
        @"dismissed_lock_active": @1, @"scope_strength": @"medium"};
    [owner recordTxDiagnosticRecord:tx];
    NSArray *beforeTx = owner.txTraceRecords.copy;
    for (NSUInteger i = 0; i < 40; i++) [owner recordAckDiagnostic:@{@"trigger_source": @"late_poll", @"reject_code": @"R_BLOCKING_CHILD_VALUE", @"tx_seq": @7}];
    VERIFY(owner.ackTraceRecords.count == 32 && [owner.txTraceRecords isEqual:beforeTx]);
    NSArray *beforeAck = owner.ackTraceRecords.copy;
    for (NSUInteger i = 0; i < 30; i++) [owner recordTxDiagnosticRecord:tx];
    VERIFY(owner.txTraceRecords.count == 24 && [owner.ackTraceRecords isEqual:beforeAck]);
    NSString *path = [owner.dataDirectory stringByAppendingPathComponent:@"input-mirror-ack-diagnostics.json"];
    [owner.historyStore flushPendingWritesAndWait];
    NSDictionary *disk = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:path] options:0 error:NULL];
    VERIFY([disk[@"records"] count] == 32 && [disk[@"tx_records"] count] == 24);
    NSDictionary *diskTx=[disk[@"tx_records"] lastObject];
    VERIFY([diskTx[@"dismissed_lock_active"] isEqual:@1]);
    VERIFY(([owner latestAckDiagnosticSummary] && [[owner latestAckDiagnosticSummary] containsString:@" | TX:"]));
    for (id bad in @[@(-1), @1000001, @0.5, @"1", @(NAN), @(INFINITY)]) {
        VERIFY(!IMAXTxSanitize(@{@"tx_seq": bad})[@"tx_seq"]);
        VERIFY(!IMAXAckSanitize(@{@"tx_seq": bad})[@"tx_seq"]);
    }
    VERIFY([IMAXTxSanitize(@{@"tx_seq": @1000000})[@"tx_seq"] isEqual:@1000000]);
    NSMutableDictionary *hostile = [tx mutableCopy];
    for (NSString *key in @[@"text", @"scope_hash", @"local_len", @"url", @"workspace", @"contextKey", @"placeholder", @"child_value", @"tx_outcome", @"paste_route"]) hostile[key] = sentinel;
    [owner recordTxDiagnosticRecord:hostile];
    [owner.historyStore flushPendingWritesAndWait];
    NSString *wire = [[NSString alloc] initWithData:[NSData dataWithContentsOfFile:path] encoding:NSUTF8StringEncoding];
    VERIFY(![wire containsString:sentinel] && ![wire containsString:@"scope_hash"] && ![wire containsString:@"local_len"]);
    VERIFY(![[owner latestAckDiagnosticSummary] containsString:sentinel]);
    NSData *idleBytes = [NSData dataWithContentsOfFile:path];
    NSDate *mtime = [NSFileManager.defaultManager attributesOfItemAtPath:path error:NULL][NSFileModificationDate];
    [owner recordAckObservationState]; [owner updateObservationSchedule];
    VERIFY([[NSData dataWithContentsOfFile:path] isEqual:idleBytes]);
    VERIFY([mtime isEqual:[NSFileManager.defaultManager attributesOfItemAtPath:path error:NULL][NSFileModificationDate]]);
    NativeInjectionProbe *idle = InjectionFixture(@""); idle.dataDirectory = owner.dataDirectory;
    idle.hasLocalEditsPendingSync = NO; idle.previewMode = YES;
    [idle dismissTemporarily];
    VERIFY([[NSData dataWithContentsOfFile:path] isEqual:idleBytes]);
    VERIFY([mtime isEqual:[NSFileManager.defaultManager attributesOfItemAtPath:path error:NULL][NSFileModificationDate]]);
    VERIFY(!idle.txTraceRecords.count); [idle.privateBoard releaseGlobally];
    // Production terminal hooks and 300ms snapshots use only fixture IO.
    for (NSString *kind in @[@"success", @"focus", @"write", @"cancel", @"parked", @"write-only", @"handoff"]) {
        NativeInjectionProbe *p = InjectionFixture(@"[MIRROR-TEST] R9 diagnostic lifecycle");
        if ([kind isEqual:@"focus"]) p.inputFocused = NO;
        if ([kind isEqual:@"write"]) { p.targetBundleID = @"com.openai.codex"; p.nativeValueAfterPIDPaste = @"different body"; p.acceptsMenuPaste = NO; }
        if ([kind isEqual:@"parked"]) p.consumesSubmission = NO;
        if ([kind isEqual:@"write-only"]) [p flushLocalEditsToTargetAndSend:NO];
        else if ([kind isEqual:@"handoff"]) [p flushLocalEditsToTargetAndSend:NO forceKeystrokeEvents:YES triggerLocation:0 autoConfirmSelection:NO];
        else [p syncAndSend];
        if ([kind isEqual:@"cancel"]) [p cancelSyncSessionForDiagnosticReason:@"CANCELLED_KEY_EVENT"];
        VERIFY(SpinUntil(3, ^BOOL { return !p.syncInFlight; }));
        NSString *expected = @{@"success": @"COMMITTED_SEND_ACKED", @"focus": @"FAIL_FOCUS_UNRESOLVED", @"write": @"FAIL_WRITE_UNVERIFIED",
            @"cancel": @"CANCELLED_KEY_EVENT", @"parked": @"PARKED_UNCONFIRMED", @"write-only": @"COMMITTED_WRITE_ONLY", @"handoff": @"COMMITTED_HANDOFF"}[kind];
        VERIFY(p.txTraceRecords.count == 1);
        VERIFY([p.txTraceRecords.firstObject[@"tx_outcome"] isEqual:expected]);
        if ([kind isEqual:@"cancel"]) {
            VERIFY([p.txTraceRecords.firstObject[@"dismissed_lock_active"] isEqual:@0]);
            VERIFY([p.txTraceRecords.firstObject[@"panel_visible_at_end"] isEqual:@0]);
            VERIFY([p.txTraceRecords.firstObject[@"draft_retained"] isEqual:@1]);
        }
        if ([@[@"focus", @"write", @"cancel", @"parked"] containsObject:kind]) {
            NSUInteger keys = p.allKeys, submits = p.submissionRequests, drafts = p.unsyncedDrafts.count;
            VERIFY(SpinUntil(.6, ^BOOL { return p.txTraceRecords.count == 2; }));
            VERIFY([p.txTraceRecords.lastObject[@"tx_outcome"] isEqual:@"SETTLE_SNAPSHOT"]);
            VERIFY([p.txTraceRecords.lastObject[@"tx_seq"] isEqual:p.txTraceRecords.firstObject[@"tx_seq"]]);
            VERIFY(p.allKeys == keys && p.submissionRequests == submits && p.unsyncedDrafts.count == drafts);
            VERIFY([p.txTraceRecords.lastObject[@"dismissed_lock_active"] isEqual:@0]);
            if ([kind isEqual:@"cancel"]) {
                VERIFY([p.txTraceRecords.lastObject[@"panel_visible_at_end"] isEqual:@0]);
                VERIFY([p.txTraceRecords.lastObject[@"draft_retained"] isEqual:@1]);
            }
        }
        [p.privateBoard releaseGlobally];
    }
    for (NSString *kind in @[@"success", @"focus", @"write", @"cancel", @"parked", @"write-only"]) {
        NSMutableArray *snapshots = NSMutableArray.new;
        for (NSUInteger disabled = 0; disabled < 2; disabled++) {
            NativeDiagnosticParityProbe *p = (id)InjectionFixtureForClass(NativeDiagnosticParityProbe.class,@"[MIRROR-TEST] R9 parity");
            p.diagnosticsDisabled = disabled;
            if ([kind isEqual:@"focus"]) p.inputFocused = NO;
            if ([kind isEqual:@"write"]) { p.targetBundleID = @"com.openai.codex"; p.nativeValueAfterPIDPaste = @"different body"; p.acceptsMenuPaste = NO; }
            if ([kind isEqual:@"parked"]) p.consumesSubmission = NO;
            if ([kind isEqual:@"write-only"]) [p flushLocalEditsToTargetAndSend:NO]; else [p syncAndSend];
            if ([kind isEqual:@"cancel"]) [p cancelSyncSessionForDiagnosticReason:@"CANCELLED_KEY_EVENT"];
            VERIFY(SpinUntil(3, ^BOOL { return !p.syncInFlight; })); SpinFor(.32);
            [snapshots addObject:@{@"text": [p.textView.string copy], @"drafts": @(p.unsyncedDrafts.count), @"phase": @(p.syncAttachmentContext.phase),
                @"submit": @(p.submissionRequests), @"press": @(p.dispatchedPresses), @"return": @(p.returnKeys), @"paste": @(p.pasteKeys),
                @"menu": @(p.menuPasteRequests), @"sent": @(p.sentRecords), @"unsent": @(p.unsentRecords), @"presentations": @(p.failurePresentations)}];
            [p.privateBoard releaseGlobally];
        }
        VERIFY([snapshots[0] isEqual:snapshots[1]]);
    }
    puts("R9 transaction diagnostics: independent 24+32 rings, bounded sanitizers, privacy, terminal outcomes, 300ms read-only settlement and transport parity passed");
    return 0;
}

@interface NativeStoredAckWithoutDiagnostics : NativeStoredAcknowledgementProbe
@end
@implementation NativeStoredAckWithoutDiagnostics
- (IMAttachmentReplayContext *)newTxDiagnosticForEntry:(NSString *)entry { return nil; }
- (NSMutableDictionary *)newAckDiagnosticForDraft:(InputMirrorDraft *)draft source:(NSString *)source { return nil; }
@end
static NativeStoredAcknowledgementProbe *R9StoredParityFixture(Class cls, NSString *scope, NSString *path) {
    NativeStoredAcknowledgementProbe *p=(id)DraftFixtureForClass(cls,@"[MIRROR-TEST] R9 production parity",scope);
    NativeAckEditorProbe *editor=NativeAckEditorProbe.new;editor.string=p.textView.string;editor.selectedRange=p.textView.selectedRange;
    p.textView=(id)editor;p.panel=nil;p.usesProductionReadback=YES;p.reader=FixtureSubmissionReader.new;p.cachedWorkspaceRoot=@"/isolated/ExampleWorkspace";
    [p setHistoryStoragePath:path];SetAcknowledgementTarget((id)p,NO,@"editor",p.textView.string,@(p.textView.string.length));return p;
}
static int CheckProductionDiagnosticParity(NSString *root) {
    for(NSUInteger blocked=0;blocked<2;blocked++) {
        NSMutableArray *snapshots=NSMutableArray.new;
        for(NSUInteger disabled=0;disabled<2;disabled++) {
            NSString *path=[root stringByAppendingPathComponent:[NSString stringWithFormat:@"r9-parity-%lu-%lu.json",(unsigned long)blocked,(unsigned long)disabled]];
            NativeStoredAcknowledgementProbe *p=R9StoredParityFixture(disabled?NativeStoredAckWithoutDiagnostics.class:NativeStoredAcknowledgementProbe.class,@"v2|strong|com.openai.codex|thread:r9-parity",path);
            p.onDispatch=^(NativeAcknowledgementProbe *x){
                SetAcknowledgementTarget(x,NO,@"editor",@"",@0);
                if(blocked){[x.reader node:(__bridge id)x.targetElement][@"AXChildren"]=@[@"leftover"];[x.reader setNode:@{@"AXRole":@"AXStaticText",@"AXValue":@"unconsumed content"} element:@"leftover"];}
            };
            [p syncAndSend];VERIFY(SpinUntil(3,^BOOL{return !p.syncInFlight;}));SpinFor(.32);
            if(!disabled){
                VERIFY(p.txTraceRecords.count==(blocked?2:1));
                VERIFY([p.txTraceRecords.firstObject[@"readback_bucket_at_end"] isEqual:blocked?@"other_nonempty":@"empty"]);
            }
            [snapshots addObject:@{@"text":[p.textView.string copy],@"drafts":@(p.unsyncedDrafts.count),@"phase":@(p.syncAttachmentContext.phase),@"submit":@(p.submissionRequests),@"return":@(p.returnKeys),@"paste":@(p.pasteKeys),@"history":@(p.historyEntries.count),@"sent":@(p.historyEntries.firstObject.wasSent),@"manual":@(p.historyEntries.firstObject.manualRecoveryOnly)}];
            [p.privateBoard releaseGlobally];
        }
        VERIFY([snapshots[0] isEqual:snapshots[1]]);
    }
    NativeInjectionProbe *p=InjectionFixture(@"[MIRROR-TEST] R9 old settlement");p.inputFocused=NO;[p syncAndSend];
    VERIFY(SpinUntil(1,^BOOL{return !p.syncInFlight;}));IMAttachmentReplayContext *old=p.syncAttachmentContext;NSUInteger oldTx=old.txSeq;
    p.inputFocused=YES;[p syncAndSend];VERIFY(SpinUntil(1,^BOOL{return !p.syncInFlight;}));
    NSUInteger presses=p.submissionRequests,keys=p.allKeys;VERIFY(p.syncAttachmentContext.txSeq!=oldTx);
    NSUInteger newTx=p.syncAttachmentContext.txSeq;
    VERIFY(SpinUntil(.6,^BOOL{return p.txTraceRecords.count==3;}));
    // The old 300ms settlement may precede the new commit; identity is the contract.
    NSArray *oldSettles=[p.txTraceRecords filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"tx_seq == %@ AND tx_outcome == %@",@(oldTx),@"SETTLE_SNAPSHOT"]];
    NSArray *oldFailures=[p.txTraceRecords filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"tx_seq == %@ AND tx_outcome == %@",@(oldTx),@"FAIL_FOCUS_UNRESOLVED"]];
    NSArray *newRecords=[p.txTraceRecords filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"tx_seq == %@",@(newTx)]];
    VERIFY(oldSettles.count==1 && oldFailures.count==1 && newRecords.count==1);
    VERIFY([newRecords.firstObject[@"tx_outcome"] isEqual:@"COMMITTED_SEND_ACKED"]);
    NSDictionary *settle=oldSettles.firstObject;
    VERIFY([settle[@"tx_outcome"] isEqual:@"SETTLE_SNAPSHOT"] && [settle[@"tx_seq"] unsignedIntegerValue]==oldTx);
    VERIFY([settle[@"paste_route"] isEqual:@"none"] && ![settle[@"write_verified"] boolValue] && ![settle[@"submit_dispatched"] boolValue]);
    VERIFY(old.txPID==999999 && p.submissionRequests==presses && p.allKeys==keys && p.syncAttachmentContext.phase==IMSyncCommitted);
    VERIFY(p.submissionRequests==1 && p.dispatchedPresses==1 && p.pasteKeys==1 && p.allKeys==1);
    VERIFY(!p.returnKeys && !p.menuPasteRequests && !p.textEvents);
    [p.privateBoard releaseGlobally];
    puts("R9 production diagnostics parity: real C4/C5/C6 and persisted history; frozen old transaction settlement does not contaminate the next transaction passed");
    return 0;
}

static int CheckObservationWorkspaceParity(NSString *root) {
    for(NSUInteger supported=0;supported<2;supported++) {
        NSMutableArray *tuples=NSMutableArray.new;
        for(NSUInteger disabled=0;disabled<2;disabled++) {
            NSString *path=[root stringByAppendingPathComponent:[NSString stringWithFormat:@"r9-observation-%lu-%lu.json",(unsigned long)supported,(unsigned long)disabled]];
            NativeObservationParity *p=(id)R9StoredParityFixture(NativeObservationParity.class,@"v2|strong|com.openai.codex|thread:r9-observation",path);
            p.workspaceFront=R9Front(supported);p.withoutDiagnostics=disabled;
            p.onDispatch=^(NativeAcknowledgementProbe *x){SetAcknowledgementTarget(x,NO,@"editor",@"",@0);};
            [p syncAndSend];VERIFY(SpinUntil(2,^BOOL{return !p.syncInFlight;}));
            p.enabled=YES;p.monitoringInput=YES;p.explicitlyDismissedUntilUserAction=YES;
            [p updateObservationSchedule];
            NSDictionary *tuple=@{@"timer_present":@(p.pollTimer!=nil),@"timer_valid":@(p.pollTimer.isValid),@"watch_active":@([p hasActiveLateSubmissionWatch]),@"watch_flag":@(p.lateAckWatchWasActive),@"dismissed":@(p.explicitlyDismissedUntilUserAction),@"drafts":@(p.unsyncedDrafts.count),@"sent":@(p.historyEntries.firstObject.wasSent),@"manual":@(p.historyEntries.firstObject.manualRecoveryOnly),@"submit":@(p.submissionRequests),@"return":@(p.returnKeys)};
            [tuples addObject:tuple];VERIFY(p.pollTimer.isValid==(BOOL)supported && ![p hasActiveLateSubmissionWatch] && !p.lateAckWatchWasActive);
            [p.pollTimer invalidate];p.pollTimer=nil;p.monitoringInput=NO;[p.privateBoard releaseGlobally];
        }
        VERIFY([tuples[0] isEqual:tuples[1]]);
    }
    puts("R9 workspace IO parity: supported and unsupported frontends produce identical legacy state tuples with or without diagnostic recording");return 0;
}


// R11-MU3 anchor: transport IO is synthetic; delayed external delivery outlives cancellation.
// TASK_PANEL_MIRROR_R11_ANCHOR_ONLY=1 selects this block in --domain-tests.
@interface NativeR11PanelProbe : NSObject
@property(nonatomic, getter=isVisible) BOOL visible;
@property(nonatomic) BOOL key;
@end
@implementation NativeR11PanelProbe
- (BOOL)isKeyWindow { return self.key; }
@end
@interface NativeR11S1Probe : NativeInjectionProbe
@property(nonatomic) NSTimeInterval payloadDelay;
@property(nonatomic) NSTimeInterval firstPayloadIssuedAt;
@property(nonatomic) BOOL delayedPayloadApplied;
@property(nonatomic) BOOL injectTransientFailure;
@property(nonatomic) NSUInteger axWriteAttempts;
@property(nonatomic) NSUInteger hideCalls;
@property(nonatomic, strong) NSMutableArray<NSDictionary *> *emptySamples;
@end
@implementation NativeR11S1Probe
- (void)hidePanel {
    self.hideCalls++;
    NativeR11PanelProbe *panel=(id)self.panel;panel.visible=NO;panel.key=NO;
}
- (void)showPanelAndFocus:(BOOL)focus {
    [super showPanelAndFocus:focus];
    NativeR11PanelProbe *panel=(id)self.panel;panel.visible=YES;panel.key=focus;
}
- (BOOL)writeSyncText:(NSString *)text element:(AXUIElementRef)element {
    self.axWriteAttempts++;return [super writeSyncText:text element:element];
}
- (void)postSyncKey:(CGKeyCode)key flags:(CGEventFlags)flags pid:(pid_t)pid {
    [super postSyncKey:key flags:flags pid:pid];
    if (key!=kVK_ANSI_V || !(flags&kCGEventFlagMaskCommand)) return;
    NSString *payload=[[self.privateBoard stringForType:NSPasteboardTypeString] copy] ?: @"";
    BOOL first=!self.firstPayloadIssuedAt;
    if(first)self.firstPayloadIssuedAt=NSProcessInfo.processInfo.systemUptime;
    __weak NativeR11S1Probe *weakSelf=self;
    if(first && self.payloadDelay==.80) {
        for(NSNumber *offset in @[@.56,@.60]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(offset.doubleValue*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
                NativeR11S1Probe *p=weakSelf;if(!p)return;
                [p.emptySamples addObject:@{@"at":offset,@"empty":@(!p.nativeValue.length),@"paste":@(p.pasteKeys),
                    @"menu":@(p.menuPasteRequests),@"submit":@(p.submissionRequests)}];
            });
        }
    }
    // Never bind this delivery to context.cleaned or the current sync generation.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(self.payloadDelay*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        NativeR11S1Probe *p=weakSelf;if(!p)return;
        p.nativeValue=[p.nativeValue stringByAppendingString:payload];p.delayedPayloadApplied=YES;
    });
    if(first && self.injectTransientFailure) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.01*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            NativeR11S1Probe *p=weakSelf;
            if(p.syncInFlight)[p failSyncWithMessage:@"无法读取原输入框，草稿已保留"];
        });
    }
}
- (BOOL)pasteSyncTextUsingMenu:(NSString *)text pid:(pid_t)pid context:(IMAttachmentReplayContext *)context {
    self.menuPasteRequests++;
    if(self.acceptsMenuPaste)self.nativeValue=[self.nativeValue stringByAppendingString:text];
    return self.acceptsMenuPaste;
}
@end
static NativeR11S1Probe *R11S1Fixture(NSString *text,NSTimeInterval delay) {
    NativeR11S1Probe *p=(id)InjectionFixtureForClass(NativeR11S1Probe.class,text);
    p.targetBundleID=@"com.openai.codex";p.targetAppName=@"Codex";
    p.targetDraftContextKey=@"v2|strong|com.openai.codex|thread:r11-s1-anchor";
    p.acceptsPaste=NO;p.acceptsMenuPaste=YES;p.payloadDelay=delay;p.emptySamples=NSMutableArray.new;
    NativeR11PanelProbe *panel=NativeR11PanelProbe.new;panel.visible=YES;panel.key=YES;p.panel=(id)panel;
    return p;
}
static BOOL R11DraftFlag(InputMirrorDraft *draft,NSString *name) {
    return draft && [draft respondsToSelector:NSSelectorFromString(name)] && [[draft valueForKey:name] boolValue];
}
static int CheckR11S1Anchor(NSString *root) {
    (void)root;
    // TC-S1.1: the first PID paste is empty at .56/.60s, applies only at .80s,
    // and may be verified/submitted once without an automatic menu fallback.
    NSString *payload=@"[MIRROR-TEST] R11 late .80s 中文 👩‍💻";
    NativeR11S1Probe *late=R11S1Fixture(payload,.80);
    [late syncAndSend];
    VERIFY(SpinUntil(3,^BOOL{return late.delayedPayloadApplied && !late.syncInFlight;}));
    VERIFY(late.emptySamples.count==2);
    for(NSDictionary *sample in late.emptySamples) {
        VERIFY([sample[@"empty"] boolValue] && [sample[@"paste"] unsignedIntegerValue]==1);
        VERIFY(![sample[@"menu"] unsignedIntegerValue] && ![sample[@"submit"] unsignedIntegerValue]);
    }
    VERIFY([late.nativeValue isEqual:payload] && late.pasteKeys==1 && !late.menuPasteRequests);
    VERIFY(late.submissionRequests==1 && late.dispatchedPresses==1 && !late.returnKeys && late.sentRecords==1);
    VERIFY(!late.axWriteAttempts && !late.textEvents && !late.textView.string.length && !late.unsyncedDrafts.count);
    VERIFY([late.txTraceRecords.lastObject[@"paste_attempt_plan"] isEqual:@"pid_only"]);
    [late.privateBoard releaseGlobally];
    puts("R11-MU3 ANCHOR TC-S1.1 PASS: late .80s exact one PID paste, zero menu, one submit");
    // TC-S1.2: the transient failure terminates only the local transaction, never
    // its queued payload. Rechecks before delivery have zero new mutations/submits.
    for(NSNumber *delay in @[@.80,@2.0]) {
        NativeR11S1Probe *p=R11S1Fixture(payload,delay.doubleValue);p.injectTransientFailure=YES;
        NSString *key=[p currentDraftKey];[p syncAndSend];
        VERIFY(SpinUntil(1,^BOOL{return p.firstPayloadIssuedAt>0 && !p.syncInFlight;}));
        InputMirrorDraft *draft=p.unsyncedDrafts[key];
        VERIFY(R11DraftFlag(draft,@"unverifiedWritePending") && R11DraftFlag(draft,@"payloadWriteAttempted"));
        VERIFY(p.pasteKeys==1 && !p.menuPasteRequests && !p.submissionRequests && [p.textView.string isEqual:payload]);
        for(NSNumber *at in @[@.56,@.60,@1.20]) {
            VERIFY(SpinUntil(2,^BOOL{return NSProcessInfo.processInfo.systemUptime-p.firstPayloadIssuedAt>=at.doubleValue;}));
            BOOL notYetApplied=!p.delayedPayloadApplied;NSUInteger pasteBefore=p.pasteKeys,menuBefore=p.menuPasteRequests;
            [p syncAndSend];
            VERIFY(p.pasteKeys==pasteBefore && p.menuPasteRequests==menuBefore);
            if(notYetApplied)VERIFY(!p.submissionRequests);
        }
        VERIFY(SpinUntil(3,^BOOL{return p.delayedPayloadApplied && !p.syncInFlight;}));
        if(!p.submissionRequests)[p syncAndSend];
        VERIFY(SpinUntil(2,^BOOL{return !p.syncInFlight && p.submissionRequests==1;}));
        VERIFY([p.nativeValue isEqual:payload] && p.pasteKeys==1 && !p.menuPasteRequests && !p.selectionKeys && !p.deleteKeys);
        VERIFY(p.dispatchedPresses==1 && !p.returnKeys && p.sentRecords==1 && !p.axWriteAttempts && !p.textEvents);
        VERIFY(!p.textView.string.length && !p.unsyncedDrafts.count);
        [p.privateBoard releaseGlobally];
    }
    puts("R11-MU3 ANCHOR TC-S1.2 PASS: .80/2.0s queued payload survives failure; Return adds zero writes and at most one submit");
    return 0;
}

// This fixture replaces only native editor / window presentation and clipboard IO.
@interface NativeRecoveryProbe : NativeInjectionProbe
@property(nonatomic) BOOL ignoreDelete;
@property(nonatomic) BOOL menuIssuedWithoutEffect;
@end
@implementation NativeRecoveryProbe
- (void)postSyncKey:(CGKeyCode)key flags:(CGEventFlags)flags pid:(pid_t)pid {
    if (key == kVK_Delete && self.ignoreDelete) {
        self.allKeys++;
        self.deleteKeys++;
        return;
    }
    [super postSyncKey:key flags:flags pid:pid];
}
- (BOOL)pasteSyncTextUsingMenu:(NSString *)text pid:(pid_t)pid context:(IMAttachmentReplayContext *)context {
    context.menuPasteAttempted = self.menuIssuedWithoutEffect || self.acceptsMenuPaste;
    return [super pasteSyncTextUsingMenu:text pid:pid context:context];
}
- (void)updateMirroredText:(NSString *)text selection:(NSRange)selection appName:(NSString *)name appIcon:(NSImage *)icon {
    self.mirroredText = text;
    self.textView.string = text;
    self.textView.selectedRange = selection;
}
- (void)refreshSkillMenuForCurrentText { }
- (void)applyFormattedText:(NSString *)text selection:(NSRange)selection showMirrorSelection:(BOOL)show replaceString:(BOOL)replace {
    if (replace) self.textView.string = text;
    self.textView.selectedRange = selection;
}
@end

static NativeRecoveryProbe *R11Recovery(NSString *text) {
    NativeRecoveryProbe *p = (id)InjectionFixtureForClass(NativeRecoveryProbe.class, text);
    p.targetBundleID = @"com.openai.codex";
    p.targetAppName = @"Codex";
    p.targetDraftContextKey = @"v2|medium|com.openai.codex|window:fixture";
    p.latestLocalRevisionContextKey = p.targetDraftContextKey;
    p.acceptsPaste = NO;
    return p;
}
static BOOL R11WaitForSync(NativeInjectionProbe *p) {
    return SpinUntil(3, ^BOOL { return !p.syncInFlight; });
}
static void R11ReturnNativeFocus(NativeRecoveryProbe *p) {
    [p reconcileScopedFocusText:p.nativeValue selection:NSMakeRange(p.nativeValue.length, 0)
                      bundleID:p.targetBundleID appName:p.targetAppName pid:p.targetPID
                       appIcon:nil contextKey:p.targetDraftContextKey];
}

static int CheckR11WriteRecovery(void) {
    NSString *payload = @"[MIRROR-TEST] 中文草稿 Hello";
    for (NSString *mode in @[@"menu", @"missing", @"ambiguous", @"already-arrived", @"changed", @"read-error"]) {
        NativeRecoveryProbe *p = R11Recovery(payload);
        [p syncAndSend];
        VERIFY(R11WaitForSync(p));
        VERIFY(p.unsyncedDrafts[p.currentDraftKey].unverifiedWritePending && p.pasteKeys == 1);
        for (NSUInteger i = 0; i < 2; ++i) {
            [p syncAndSend]; VERIFY(R11WaitForSync(p));
            VERIFY(p.pasteKeys == 1 && !p.menuPasteRequests && !p.submissionRequests && !p.sentRecords);
        }
        if ([mode isEqual:@"already-arrived"]) p.nativeValue = payload;
        if ([mode isEqual:@"changed"]) p.nativeValue = [payload stringByAppendingString:payload];
        if ([mode isEqual:@"read-error"]) p.readErrorAfterPaste = kAXErrorCannotComplete;
        p.menuIssuedWithoutEffect = [mode isEqual:@"ambiguous"];
        p.acceptsMenuPaste = [mode isEqual:@"menu"];
        p.acceptsPaste = [mode isEqual:@"missing"];
        VERIFY([p recoverUnverifiedEmptySync] && R11WaitForSync(p));
        BOOL menuProbed = p.acceptsMenuPaste || p.acceptsPaste || p.menuIssuedWithoutEffect;
        VERIFY(p.menuPasteRequests == (menuProbed ? 1 : 0));
        VERIFY(p.pasteKeys == (p.acceptsPaste ? 2 : 1));
        VERIFY(!p.selectionKeys && !p.deleteKeys && !p.submissionRequests && !p.sentRecords);
        if (p.acceptsMenuPaste || p.acceptsPaste || [mode isEqual:@"already-arrived"]) {
            VERIFY([p.nativeValue isEqual:payload] && p.unsyncedDrafts[p.currentDraftKey].writeVerifiedRevisionID);
            NSUInteger keys = p.pasteKeys, menus = p.menuPasteRequests;
            [p syncAndSend]; VERIFY(R11WaitForSync(p));
            VERIFY(p.pasteKeys == keys && p.menuPasteRequests == menus && p.sentRecords == 1 &&
                   p.submissionRequests == 1 && !p.returnKeys);
        } else {
            VERIFY(p.unsyncedDrafts[p.currentDraftKey].unverifiedWritePending);
            VERIFY([p.textView.string isEqual:payload]);
        }
        [p.privateBoard releaseGlobally];
    }
    NativeRecoveryProbe *p = R11Recovery(payload);
    p.readError = kAXErrorCannotComplete;
    [p syncAndSend]; VERIFY(R11WaitForSync(p));
    VERIFY(!p.unsyncedDrafts[p.currentDraftKey].unverifiedWritePending && !p.allKeys);
    p.readError = kAXErrorSuccess; p.nativeValue = @"previous text"; p.ignoreDelete = YES;
    [p syncAndSend]; VERIFY(R11WaitForSync(p));
    InputMirrorDraft *draft = p.unsyncedDrafts[p.currentDraftKey];
    VERIFY(draft.unverifiedWritePending && draft.didIssuePrePasteClear && !draft.payloadWriteAttempted &&
           !p.pasteKeys && !p.submissionRequests && p.deleteKeys == 1);
    VERIFY([p.txTraceRecords.lastObject[@"paste_attempt_plan"] isEqual:@"clear_unverified"]);
    p.nativeValue = @""; p.acceptsPaste = YES;
    [p syncAndSend]; VERIFY(R11WaitForSync(p));
    VERIFY(p.pasteKeys == 1 && p.sentRecords == 1 && p.deleteKeys == 1);
    [p.privateBoard releaseGlobally];

    for (NSString *reason in @[@"CANCELLED_MOUSE_CLICK", @"CANCELLED_WINDOW_CHANGE", @"CANCELLED_TIMEOUT_5S"]) {
        p = R11Recovery(payload);
        [p syncAndSend];
        VERIFY(SpinUntil(1, ^BOOL { return p.pasteKeys == 1; }));
        [p cancelSyncSessionForDiagnosticReason:reason];
        [p saveCurrentDraftIfNeeded];
        draft = p.unsyncedDrafts[p.currentDraftKey];
        VERIFY(draft.unverifiedWritePending && draft.payloadWriteAttempted && [draft.text isEqual:payload]);
        VERIFY(!p.dismissedElement && !p.sendCloseCooldownUntil && !p.syncInFlight);
        VERIFY([p.txTraceRecords.lastObject[@"tx_outcome"] isEqual:reason]);
        [p.privateBoard releaseGlobally];
    }

    p = R11Recovery(payload);
    [p syncAndSend]; VERIFY(R11WaitForSync(p));
    NSUInteger oldRevision = p.unsyncedDrafts[p.currentDraftKey].writeAttemptedRevisionID;
    NSString *edited = [payload stringByAppendingString:@" world"];
    p.textView.string = edited; p.textView.selectedRange = NSMakeRange(edited.length, 0);
    [p textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:p.textView]];
    draft = p.unsyncedDrafts[p.currentDraftKey];
    VERIFY(draft.localRevisionID > oldRevision && draft.unverifiedWritePending &&
           [draft.writeAttemptedPayload isEqual:payload] && [draft.text isEqual:edited]);
    [p syncAndSend]; VERIFY(R11WaitForSync(p));
    VERIFY(p.pasteKeys == 1 && !p.selectionKeys && !p.submissionRequests);
    p.nativeValue = [p.privateBoard stringForType:NSPasteboardTypeString]; p.acceptsAXWrite = YES;
    [p syncAndSend]; VERIFY(R11WaitForSync(p));
    VERIFY(p.pasteKeys == 1 && !p.selectionKeys && !p.deleteKeys && !p.textEvents &&
           p.submissionRequests == 1 && [p.nativeValue isEqual:edited] && [p hasRetainedUserClipboardToRestore]);
    [p.privateBoard releaseGlobally];

    for (NSString *state in @[@"empty", @"match", @"conflict", @"delete", @"verified", @"dispatched"]) {
        p = R11Recovery(payload);
        BOOL verified = [state isEqual:@"verified"], dispatched = [state isEqual:@"dispatched"];
        p.acceptsPaste = verified || dispatched;
        if (verified) p.submissionResult = IMAXSubmitDisabled;
        if (dispatched) p.consumesSubmission = NO;
        [p syncAndSend]; VERIFY(R11WaitForSync(p));
        draft = p.unsyncedDrafts[p.currentDraftKey];
        VERIFY(draft != nil);
        NSUInteger keys = p.allKeys, menus = p.menuPasteRequests, submits = p.submissionRequests;
        [p dismissTemporarily];
        [p windowDidResignKey:[NSNotification notificationWithName:NSWindowDidResignKeyNotification object:p.panel]];
        [p pushLiveEditsToTarget];
        VERIFY(!p.syncInFlight && p.allKeys == keys && p.menuPasteRequests == menus && p.submissionRequests == submits);
        VERIFY([p.unsyncedDrafts[p.currentDraftKey].text isEqual:payload]);
        if (!dispatched && !verified) {
            if ([state isEqual:@"match"]) p.nativeValue = payload;
            if ([state isEqual:@"conflict"] || [state isEqual:@"delete"])
                p.nativeValue = [payload stringByAppendingString:payload];
            R11ReturnNativeFocus(p); draft = p.unsyncedDrafts[p.currentDraftKey];
            VERIFY(draft && [draft.text isEqual:payload] && [p.textView.string isEqual:payload]);
            if ([state isEqual:@"match"]) VERIFY(!draft.unverifiedWritePending && draft.writeVerifiedRevisionID);
            else VERIFY(draft.unverifiedWritePending && draft.payloadWriteAttempted);
            if ([state isEqual:@"delete"]) {
                p.lastObservedNativeInputText = p.nativeValue;
                p.lastObservedNativeInputContext = p.targetDraftContextKey;
                [p noteNativeInputChange]; p.lastNativeDeleteTime = NSProcessInfo.processInfo.systemUptime;
                p.nativeValue = @"";
                R11ReturnNativeFocus(p); draft = p.unsyncedDrafts[p.currentDraftKey];
                VERIFY(draft && !draft.unverifiedWritePending && [draft.text isEqual:payload] && [p.textView.string isEqual:payload]);
            }
        }
        VERIFY(p.allKeys == keys && p.menuPasteRequests == menus);
        [p.privateBoard releaseGlobally];
    }
    // The same weak context key and identical text do not identify a remounted composer.
    for (NSNumber *differentWindow in @[@YES, @NO]) {
        p = R11Recovery(payload);
        p.targetDraftContextKey = @"v2|weak|com.openai.codex|untitled";
        p.latestLocalRevisionContextKey = p.targetDraftContextKey;
        [p syncAndSend]; VERIFY(R11WaitForSync(p) && p.pasteKeys == 1);
        if (differentWindow.boolValue) {
            p.targetWindow = @"other-window";
            p.focusedWindow = p.targetWindow;
        } else {
            CFRelease(p.targetElement);
            p.targetElement = AXUIElementCreateApplication(999998); // Distinct fixture handle, with no real process.
        }
        p.weakScopeContinuity = NO;
        p.weakScopeContinuityLost = YES;
        p.nativeValue = payload;
        R11ReturnNativeFocus(p);
        [p syncAndSend]; VERIFY(R11WaitForSync(p));
        VERIFY(p.pasteKeys == 1 && !p.menuPasteRequests && !p.selectionKeys && !p.deleteKeys &&
               !p.submissionRequests && !p.returnKeys && !p.sentRecords);
        [p.privateBoard releaseGlobally];
    }
    puts("R11 TC-S1.3..8: explicit fill, clear, cancellation, edit, close and scoped reopen passed");
    return 0;
}

@interface R11ShortcutProbe : InputMirrorTextView
@property(nonatomic) BOOL tryReentry;
@property(nonatomic) NSUInteger pasteDeliveries;
@property(nonatomic, strong) NSMutableString *buffer;
@end
@implementation R11ShortcutProbe
// Substitute the source clipboard only. The shortcut and paste: reentry guard are production.
- (void)pasteMirrorSelection:(id)sender {
    self.pasteDeliveries++;
    [self.buffer appendString:@"一段文字"];
    if (self.tryReentry) { self.tryReentry = NO; [self paste:nil]; }
}
@end
static NSEvent *R11PasteKey(NSTimeInterval timestamp, BOOL repeated) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:NSEventModifierFlagCommand
                          timestamp:timestamp windowNumber:0 context:nil characters:@"v" charactersIgnoringModifiers:@"v"
                          isARepeat:repeated keyCode:kVK_ANSI_V];
}
static int CheckR11EditorAndHistory(NSString *directory) {
    R11ShortcutProbe *editor = [[R11ShortcutProbe alloc] initWithFrame:NSMakeRect(0, 0, 240, 40)];
    editor.buffer = NSMutableString.new; editor.tryReentry = YES;
    VERIFY([editor performKeyEquivalent:R11PasteKey(1, NO)] && editor.pasteDeliveries == 1);
    VERIFY([editor performKeyEquivalent:R11PasteKey(1.1, YES)] && editor.pasteDeliveries == 1);
    VERIFY([editor performKeyEquivalent:R11PasteKey(1.2, NO)] && editor.pasteDeliveries == 2);
    VERIFY([editor.buffer isEqual:@"一段文字一段文字"]);
    NSString *clean = @"保留未发送的完整草稿";
    NSString *doubled = [clean stringByAppendingString:clean];
    InputMirrorHistoryStore *store = [[InputMirrorHistoryStore alloc] initWithPath:[directory stringByAppendingPathComponent:@"r11-history.json"]];
    for (NSString *text in @[doubled, clean]) {
        InputMirrorHistoryEntry *item = InputMirrorHistoryEntry.new;
        item.identifier = NSUUID.UUID.UUIDString; item.text = text; item.bundleID = @"com.openai.codex";
        item.scopeKey = @"v2|strong|com.openai.codex|thread:repeated"; item.updatedAt = NSDate.date.timeIntervalSince1970;
        [store.entries addObject:item];
    }
    VERIFY(![store deduplicateHistoryEntriesInPlace] && store.entries.count == 2);
    VERIFY([store.entries.firstObject.text isEqual:doubled] && [store.entries.lastObject.text isEqual:clean]);
    puts("R11 editor and history: hardware repeat suppressed, two intentional pastes retained, duplicate/clean drafts coexist");
    return 0;
}

@interface NativeDeferredBoardProbe : NativeInjectionProbe
@property(nonatomic) BOOL delivered;
@end
@implementation NativeDeferredBoardProbe
- (void)postSyncKey:(CGKeyCode)key flags:(CGEventFlags)flags pid:(pid_t)pid {
    [super postSyncKey:key flags:flags pid:pid];
    if (key != kVK_ANSI_V || !(flags & kCGEventFlagMaskCommand)) return;
    // Target reads the clipboard when handling event, long after posting. Only privateBoard is used.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 450 * NSEC_PER_MSEC),dispatch_get_main_queue(), ^{
        NSString *actual = [self.privateBoard stringForType:NSPasteboardTypeString];
        self.nativeValue = [self.nativeValue stringByAppendingString:actual ?: @""];
        self.delivered = YES;
    });
}
@end

static int CheckLateClipboardAndSubmit(void) {
    NSString *draft = @"[MIRROR-TEST] authored synthetic message";
    NSString *privateSentinel = @"[MIRROR-TEST] original-user-board-sentinel";
    NativeDeferredBoardProbe *p = (id)InjectionFixtureForClass(NativeDeferredBoardProbe.class, draft);
    p.targetBundleID=@"com.openai.codex"; p.acceptsPaste=NO;
    [p.privateBoard clearContents]; [p.privateBoard setString:privateSentinel forType:NSPasteboardTypeString];
    [p syncAndSend];
    VERIFY(SpinUntil(.5,^BOOL{ return p.pasteKeys == 1; }));
    [p cancelSyncSessionForDiagnosticReason:@"CANCELLED_WINDOW_CHANGE"];
    VERIFY(SpinUntil(1, ^BOOL { return p.delivered; }));
    BOOL leaked = [p.nativeValue isEqualToString:privateSentinel];
    printf("queued_paste_read_original_board=%u submitted_after_cancel=%lu\n", leaked, (unsigned long)p.dispatchedPresses);
    [p.privateBoard releaseGlobally];
    // Confirmed payload changes between the first disabled check and the retry.
    NativeInjectionProbe *q = InjectionFixture(draft);
    q.targetBundleID=@"com.openai.codex"; q.submissionResults=@[@(IMAXSubmitDisabled), @(IMAXSubmitDispatched)];
    [q syncAndSend]; VERIFY(SpinUntil(1, ^BOOL { return q.submissionRequests == 1; }));
    q.nativeValue = [draft stringByAppendingString:privateSentinel];
    VERIFY(SpinUntil(1, ^BOOL { return !q.syncInFlight; }));
    BOOL mismatchSent = q.dispatchedPresses && q.sentBeforeReadback;
    printf("mismatch_after_disabled_dispatched=%u count=%lu\n", mismatchSent,(unsigned long)q.dispatchedPresses);
    [q.privateBoard releaseGlobally];
    VERIFY(!leaked && !p.nativeValue.length && !p.dispatchedPresses && !mismatchSent && !q.dispatchedPresses);
    for (NSString *suffix in @[@"", @"\n"]) {
        NativeRecoveryProbe *r = R11Recovery(draft);
        [r syncAndSend]; VERIFY(R11WaitForSync(r));
        r.lastObservedNativeInputText = @"";
        r.lastObservedNativeInputContext = r.targetDraftContextKey;
        [r noteNativeInputChange];
        NSString *doubleEcho = [[draft stringByAppendingString:draft] stringByAppendingString:suffix];
        r.nativeValue = doubleEcho;
        R11ReturnNativeFocus(r);
        VERIFY([r.textView.string isEqual:draft] && [r.nativeValue isEqual:doubleEcho]);
        [r.privateBoard releaseGlobally];
    }
    printf("TC-MU4.1 prior_duplicated_payload_adopted_after_key=0 (plain and trailing LF)\n");
    return 0;
}

@interface NativeClipboardLeaseProbe : NativeRecoveryProbe
@property(nonatomic) BOOL claimedAlive;
@property(nonatomic) BOOL claimedTerminated;
@property(nonatomic) BOOL readAttachments;
@property(nonatomic) BOOL externalAttachmentStrip;
@property(nonatomic) NSInteger composerAttachmentNodes;
@property(nonatomic) NSUInteger managerOnlyAttachment;
@property(nonatomic) NSUInteger managerReads;
@property(nonatomic, strong) NSMutableArray<NSString *> *attachmentTypes;
@property(nonatomic, strong) NSMutableArray<NSData *> *deliveredAttachments;
@end
@implementation NativeClipboardLeaseProbe
- (NSInteger)composerAttachmentNodeCountForElement:(id)element {
    return self.externalAttachmentStrip ? self.composerAttachmentNodes : -1;
}
- (BOOL)pasteSyncTextUsingMenu:(NSString *)text pid:(pid_t)pid context:(IMAttachmentReplayContext *)context {
    BOOL issued = [super pasteSyncTextUsingMenu:text pid:pid context:context];
    if (issued) self.nativeValue = [self.privateBoard stringForType:NSPasteboardTypeString];
    return issued;
}
- (BOOL)syncTargetProcessIsAlive:(pid_t)pid { return self.claimedAlive && pid == self.targetPID; }
- (BOOL)syncTargetProcessIsTerminated:(pid_t)pid { return self.claimedTerminated && pid == self.targetPID; }
- (void)postSyncKey:(CGKeyCode)key flags:(CGEventFlags)flags pid:(pid_t)pid {
    if (key == kVK_ANSI_V && (flags & kCGEventFlagMaskCommand)) {
        NSString *type = [self.privateBoard availableTypeFromArray:@[NSPasteboardTypePNG, NSPasteboardTypeFileURL]];
        if (type) {
            self.allKeys++; self.pasteKeys++;
            [self.attachmentTypes addObject:type];
            if (self.attachmentTypes.count == self.managerOnlyAttachment) {
                if ([self.privateBoard dataForType:type].length) self.managerReads++;
            } else if (self.readAttachments) {
                NSData *data = [self.privateBoard dataForType:type];
                if (data.length) {
                    [self.deliveredAttachments addObject:data];
                    if (self.externalAttachmentStrip) self.composerAttachmentNodes++;
                    else self.nativeValue = [self.nativeValue stringByAppendingString:@"\uFFFC"];
                }
            }
            return;
        }
    }
    [super postSyncKey:key flags:flags pid:pid];
}
@end

static NativeClipboardLeaseProbe *ClipboardFixture(NSString *text) {
    NativeClipboardLeaseProbe *p = (id)InjectionFixtureForClass(NativeClipboardLeaseProbe.class, text);
    p.targetBundleID = @"com.openai.codex";
    p.targetAppName = @"Codex";
    p.targetDraftContextKey = @"v2|medium|com.openai.codex|window:lease-fixture";
    p.latestLocalRevisionContextKey = p.targetDraftContextKey;
    p.acceptsPaste = NO;
    p.attachmentTypes = NSMutableArray.new;
    p.deliveredAttachments = NSMutableArray.new;
    return p;
}

static NSString *BoardText(NativeInjectionProbe *p) {
    return [p.privateBoard stringForType:NSPasteboardTypeString];
}

static NSMenuItem *ClipboardRestoreItem(NativeInjectionProbe *p) {
    return [[p buildInputContextMenuWithBaseMenu:nil] itemWithTitle:@"恢复发送前剪贴板"];
}

static int CheckClipboardReadRaces(void) {
    NSString *draft = @"[MIRROR-TEST] slow target payload";
    for (NSNumber *delay in @[@0.45, @1.2]) {
        for (NSString *delivery in @[@"target", @"independent", @"cancel"]) {
            NativeClipboardLeaseProbe *p = ClipboardFixture(draft);
            [p syncAndSend]; VERIFY(SpinUntil(.6, ^BOOL { return p.pasteKeys == 1; }));
            NSTimeInterval posted = NSProcessInfo.processInfo.systemUptime;
            IMDeferredPasteboardProvider *provider = p.retainedClipboardLease.lastIssuedProvider;
            SpinFor(.05);
            VERIFY(provider && !provider.provideCount && [BoardText(p) isEqual:draft]);
            VERIFY(provider.provideCount == 1 && !p.dispatchedPresses && [p hasRetainedUserClipboardToRestore]);
            BOOL cancel = [delivery isEqual:@"cancel"], nativePaste = [delivery isEqual:@"target"];
            if (cancel) {
                SpinFor(.03);
                [p cancelSyncSessionForDiagnosticReason:@"CANCELLED_WINDOW_CHANGE"];
            }
            SpinFor(MAX(0., delay.doubleValue - (NSProcessInfo.processInfo.systemUptime - posted)));
            if (!cancel) {
                VERIFY(p.syncInFlight == (delay.doubleValue < 1.));
                // A prior reader cached the item. Both target paths now expose exactly the same AX text.
                p.nativeValue = nativePaste ? BoardText(p) : [draft copy];
                VERIFY([p.nativeValue isEqual:draft] && provider.provideCount == 1);
                if (!p.syncInFlight) { R11ReturnNativeFocus(p); [p syncAndSend]; }
                VERIFY(R11WaitForSync(p));
            }
            VERIFY(p.pasteKeys == 1 && !p.menuPasteRequests && !p.returnKeys);
            VERIFY(p.dispatchedPresses == (cancel ? 0 : 1) && p.sentRecords == p.dispatchedPresses);
            // If the target has not consumed the posted paste, it can still read the board right now.
            VERIFY([BoardText(p) isEqual:@""] && [p hasRetainedUserClipboardToRestore]);
            VERIFY([p restoreRetainedUserClipboard] && [BoardText(p) isEqual:@"original user clipboard"]);
            VERIFY(![p restoreRetainedUserClipboard]);
            [p.privateBoard releaseGlobally];
        }
    }
    printf("R12 clipboard origin: active and expired, target or independent matching text and cancellation, safe late reads and explicit restore passed\n");
    return 0;
}

@interface NativeQueuedPasteProbe : NativeClipboardLeaseProbe
@property(nonatomic) BOOL deliverDuringWrite;
@property(nonatomic) BOOL deliverAfterWrite;
@property(nonatomic) NSUInteger oldPasteReads;
@property(nonatomic) NSUInteger recipientWrites;
@property(nonatomic) BOOL acceptsSelectionWrite;
@property(nonatomic) BOOL readNonemptyOldPaste;
@property(nonatomic, strong) NSMutableArray<NSString *> *submittedBodies;
@end
@implementation NativeQueuedPasteProbe
- (void)deliverOldPaste {
    NSString *queued = BoardText(self);
    self.oldPasteReads++;
    self.readNonemptyOldPaste |= ![queued isEqual:@""];
    self.nativeValue = [self.nativeValue stringByAppendingString:queued ?: @""];
}
- (void)beforeDelivery {
    self.recipientWrites++;
    if (self.deliverDuringWrite && !self.deliverAfterWrite) [self deliverOldPaste];
}
- (void)afterDelivery {
    if (self.deliverDuringWrite && self.deliverAfterWrite) [self deliverOldPaste];
}
- (void)postSyncKey:(CGKeyCode)key flags:(CGEventFlags)flags pid:(pid_t)pid {
    if (self.deliverDuringWrite && key == kVK_ANSI_V && (flags & kCGEventFlagMaskCommand)) {
        // The new Cmd+V and the previous one can both run before the next AX observation.
        [self beforeDelivery]; self.pasteKeys++; self.allKeys++;
        self.nativeValue = [self.nativeValue stringByAppendingString:BoardText(self) ?: @""];
        [self afterDelivery]; return;
    }
    [super postSyncKey:key flags:flags pid:pid];
}
- (void)postSyncText:(NSString *)text asKeyCodes:(BOOL)keyCodes pid:(pid_t)pid {
    [self beforeDelivery]; [super postSyncText:text asKeyCodes:keyCodes pid:pid]; [self afterDelivery];
}
- (BOOL)writeSyncText:(NSString *)text element:(AXUIElementRef)element {
    [self beforeDelivery]; BOOL result = [super writeSyncText:text element:element]; [self afterDelivery];
    return result;
}
- (BOOL)canWriteSyncSelection:(AXUIElementRef)element { return self.acceptsSelectionWrite; }
- (BOOL)writeSyncSelection:(NSString *)text element:(AXUIElementRef)element {
    [self beforeDelivery]; self.nativeValue = text; [self afterDelivery];
    return self.acceptsSelectionWrite;
}
- (IMAXSubmitResult)pressSyncSubmitButton:(AXUIElementRef)element pid:(pid_t)pid window:(id)window {
    IMAXSubmitResult result = [super pressSyncSubmitButton:element pid:pid window:window];
    if (result == IMAXSubmitDispatched) [self.submittedBodies addObject:[self.nativeValue copy]];
    return result;
}
@end

static int CheckConsecutiveClipboardWrites(void) {
    NSString *first = @"[MIRROR-TEST] first message";
    for (NSString *mode in @[@"AX-before", @"AX-after", @"selection-before", @"selection-after",
                             @"text-before", @"text-after", @"manual-multiline", @"other-window",
                             @"cross-AX-before", @"cross-AX-after", @"scope-AX-before", @"scope-AX-after",
                             @"cross-selection-before", @"cross-selection-after"]) {
        NSString *second = [mode hasPrefix:@"text"] ? @"第二条🐱" : @"[MIRROR-TEST] 第二条 🐱\n保留完整的第二行";
        NativeQueuedPasteProbe *p = (id)InjectionFixtureForClass(NativeQueuedPasteProbe.class, first);
        p.targetBundleID = @"com.openai.codex"; p.targetAppName = @"Codex";
        p.targetDraftContextKey = @"v2|medium|com.openai.codex|window:consecutive";
        p.latestLocalRevisionContextKey = p.targetDraftContextKey;
        p.acceptsPaste = NO; p.submittedBodies = NSMutableArray.new;
        [p textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:p.textView]];
        id originalElement = (__bridge id)p.targetElement;
        id firstWindow = p.targetWindow;
        [p syncAndSend]; VERIFY(SpinUntil(.7, ^BOOL { return p.pasteKeys == 1; }));
        VERIFY([BoardText(p) isEqual:first]); // A clipboard manager, not the queued Cmd+V.
        p.nativeValue = first;
        VERIFY(R11WaitForSync(p) && p.sentRecords == 1 && p.targetElement == NULL);
        VERIFY([p hasRetainedUserClipboardToRestore] && [BoardText(p) isEqual:@""]);
        BOOL crossTarget = [mode isEqual:@"other-window"] || [mode hasPrefix:@"cross-"];
        p.targetElement = (AXUIElementRef)CFRetain((__bridge CFTypeRef)originalElement);
        p.targetWindow = crossTarget ? @"another fixture window" : firstWindow; p.focusedWindow = p.targetWindow;
        if (crossTarget) p.targetDraftContextKey = @"v2|medium|com.openai.codex|window:other";
        if ([mode hasPrefix:@"scope-"]) p.targetDraftContextKey = @"v2|weak|com.openai.codex|pid:999999";
        p.nativeValue = @""; p.textView.string = second;
        p.textView.selectedRange = NSMakeRange(second.length, 0);
        [p textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:p.textView]];
        NSUInteger baseWrites = p.recipientWrites;
        p.deliverDuringWrite = YES; p.deliverAfterWrite = [mode hasSuffix:@"after"];
        p.acceptsAXWrite = [mode containsString:@"AX"]; p.acceptsSelectionWrite = [mode containsString:@"selection"];
        p.acceptsPaste = YES; p.acceptsTextEvents = YES;
        [p syncAndSend]; VERIFY(R11WaitForSync(p));
        if ([mode isEqual:@"other-window"] || [mode isEqual:@"manual-multiline"]) {
            VERIFY(p.recipientWrites == baseWrites && p.pasteKeys == 1 && p.dispatchedPresses == 1);
            VERIFY(!p.selectionKeys && !p.deleteKeys && !p.returnKeys && [p.textView.string isEqual:second] &&
                   [p.unsyncedDrafts[p.currentDraftKey].text isEqual:second]);
            [p deliverOldPaste];
            VERIFY(!p.nativeValue.length);
        } else {
            VERIFY(p.recipientWrites == baseWrites + 1 && p.pasteKeys == 1);
            VERIFY(p.textEvents == ([mode hasPrefix:@"text"] ? 1 : 0));
            VERIFY(([p.submittedBodies isEqual:@[first,second]]) && p.sentRecords == 2 && !p.returnKeys);
            VERIFY([p.nativeValue isEqual:second] && !p.textView.string.length);
        }
        VERIFY(p.oldPasteReads == 1 && !p.readNonemptyOldPaste && [BoardText(p) isEqual:@""]);
        if ([mode isEqual:@"manual-multiline"]) {
            [p.privateBoard clearContents];
            [p.privateBoard setString:second forType:NSPasteboardTypeString];
            p.lastObservedNativeInputText = @""; p.lastObservedNativeInputContext = p.targetDraftContextKey;
            [p noteNativeInputChange];
            p.nativeValue = BoardText(p);
            R11ReturnNativeFocus(p);
            // The key monitor snapshots the last native value before recording a physical Return.
            p.lastObservedNativeInputText = p.nativeValue; p.lastObservedNativeInputContext = p.targetDraftContextKey;
            [p noteNativeInputChange]; p.lastExternalReturnTime = NSProcessInfo.processInfo.systemUptime;
            p.nativeValue = @""; R11ReturnNativeFocus(p); R11ReturnNativeFocus(p);
            printf("R12 manual handoff: reopened_old_text=%d pending_draft=%d tool_submit_count=%lu\n",
                   p.textView.string.length > 0, p.unsyncedDrafts[p.currentDraftKey] != nil, (unsigned long)p.dispatchedPresses);
            VERIFY(!p.textView.string.length && !p.unsyncedDrafts[p.currentDraftKey] && p.dispatchedPresses == 1);
            VERIFY(![p restoreRetainedUserClipboard] && [BoardText(p) isEqual:second]);
        } else {
            VERIFY([p hasRetainedUserClipboardToRestore] && [p restoreRetainedUserClipboard]);
            VERIFY([BoardText(p) isEqual:@"original user clipboard"]);
        }
        [p.privateBoard releaseGlobally];
    }
    printf("R12 consecutive sends: queued old reads remain empty before/after direct writes, including changed scope/window; fresh clipboard publication blocked\n");
    return 0;
}

static int CheckExpiredClipboardIsolation(void) {
    NSString *first = @"[MIRROR-TEST] completed first message";
    NSString *second = @"[MIRROR-TEST] 第二条 🐱\n完整换行正文";
    for (NSString *mode in @[@"same", @"weak-scope", @"other-window", @"AX-only", @"new-owner", @"unmatched"]) {
        NativeClipboardLeaseProbe *p = ClipboardFixture(first);
        BOOL unmatched = [mode isEqual:@"unmatched"];
        p.acceptsPaste = !unmatched;
        id original = (__bridge id)p.targetElement, originalWindow = p.targetWindow;
        [p syncAndSend]; VERIFY(R11WaitForSync(p));
        IMPasteboardLease *lease = p.retainedClipboardLease;
        VERIFY(p.pasteKeys == 1 && p.sentRecords == (unmatched ? 0 : 1));
        VERIFY(lease.neutralizedMatchingText == !unmatched && !lease.hasAttachments);
        lease.lastIssuedAt = NSProcessInfo.processInfo.systemUptime - 20.;
        BOOL newOwner = [mode isEqual:@"new-owner"];
        if (newOwner) {
            NativeClipboardLeaseProbe *next = ClipboardFixture(second);
            [next.privateBoard releaseGlobally]; next.privateBoard = p.privateBoard;
            p = next; original = (__bridge id)p.targetElement; originalWindow = p.targetWindow;
        }
        [p clearTargetElement];
        p.targetElement = (AXUIElementRef)CFRetain((__bridge CFTypeRef)original);
        p.targetWindow = [mode isEqual:@"other-window"] ? @"expired second window" : originalWindow;
        p.focusedWindow = p.targetWindow;
        if (![mode isEqual:@"same"]) p.targetDraftContextKey = @"v2|weak|com.openai.codex|pid:999999";
        p.nativeValue = @""; p.textView.string = second;
        p.textView.selectedRange = NSMakeRange(second.length, 0);
        [p textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:p.textView]];
        p.acceptsAXWrite = [mode isEqual:@"AX-only"] || newOwner;
        p.acceptsPaste = YES;
        NSUInteger sent = p.sentRecords, submitted = p.dispatchedPresses;
        [p syncAndSend]; VERIFY(R11WaitForSync(p));
        if (unmatched) {
            VERIFY(p.sentRecords == sent && p.pasteKeys == 1 && !p.selectionKeys && !p.deleteKeys);
            VERIFY([p.textView.string isEqual:second] && [p.syncStatusMessage isEqual:IMOutstandingClipboardMessage]);
        } else {
            VERIFY(p.sentRecords == sent + 1 && p.dispatchedPresses == submitted + 1 && !p.returnKeys);
            VERIFY(p.pasteKeys == (newOwner ? 0 : [mode isEqual:@"AX-only"] ? 1 : 2));
            VERIFY([p.nativeValue isEqual:second] && !p.textView.string.length && !p.sentBeforeReadback);
        }
        VERIFY([p hasRetainedUserClipboardToRestore] && [BoardText(p) isEqual:@""]);
        VERIFY([p restoreRetainedUserClipboard] && [BoardText(p) isEqual:@"original user clipboard"]);
        [p.privateBoard releaseGlobally];
    }
    printf("Clipboard isolation expiry: completed paste -> 20s -> same/weak/changed-window next send; AX-only preserves original snapshot; unmatched paste stays blocked\n");
    return 0;
}

static int CheckClipboardTransfers(void) {
    NSString *draft = @"[MIRROR-TEST] first queued payload";
    for (NSString *mode in @[@"late", @"menu", @"other-pid", @"other-window", @"other-thread"]) {
        NativeClipboardLeaseProbe *p = ClipboardFixture(draft);
        VERIFY(!ClipboardRestoreItem(p));
        [p syncAndSend]; VERIFY(R11WaitForSync(p));
        VERIFY([p hasRetainedUserClipboardToRestore] && [BoardText(p) isEqual:draft]);
        NativeClipboardLeaseProbe *owner = p;
        if ([mode hasPrefix:@"other-"]) {
            NativeClipboardLeaseProbe *q = ClipboardFixture(@"[MIRROR-TEST] different target window");
            [q.privateBoard releaseGlobally]; q.privateBoard = p.privateBoard;
            [q clearTargetElement]; q.targetPID = [mode isEqual:@"other-pid"] ? 999998 : p.targetPID;
            q.targetElement = AXUIElementCreateApplication(q.targetPID);
            q.targetWindow = [mode isEqual:@"other-thread"] ? p.targetWindow : @"second fixture window"; q.focusedWindow = q.targetWindow;
            q.targetDraftContextKey = @"v2|medium|com.openai.codex|window:second-fixture";
            q.latestLocalRevisionContextKey = q.targetDraftContextKey;
            q.acceptsPaste = YES;
            [q syncAndSend]; VERIFY(R11WaitForSync(q));
            VERIFY(!q.pasteKeys && !q.menuPasteRequests && !q.submissionRequests && !q.sentRecords);
            VERIFY([q.textView.string isEqual:@"[MIRROR-TEST] different target window"] &&
                   [q.unsyncedDrafts[q.currentDraftKey].text isEqual:q.textView.string]);
            // The old target now handles its previously posted paste.
            VERIFY([BoardText(p) isEqual:@""] && [p hasRetainedUserClipboardToRestore]);
            owner = q;
        } else {
            if ([mode isEqual:@"late"]) p.nativeValue = BoardText(p);
            else p.acceptsMenuPaste = YES;
            VERIFY([p recoverUnverifiedEmptySync] && R11WaitForSync(p));
            VERIFY(p.menuPasteRequests == ([mode isEqual:@"menu"] ? 1 : 0) && p.pasteKeys == 1);
            VERIFY([p.nativeValue isEqual:draft] && !p.dispatchedPresses);
        }
        VERIFY([owner hasRetainedUserClipboardToRestore] && ![BoardText(owner) isEqual:@"original user clipboard"]);
        NSMenuItem *item = ClipboardRestoreItem(owner);
        VERIFY(item && item.target == owner && item.action);
        void (*restoreAction)(id,SEL,id) = (void *)[item.target methodForSelector:item.action];
        restoreAction(item.target,item.action,item);
        VERIFY([BoardText(owner) isEqual:@"original user clipboard"] && ![owner restoreRetainedUserClipboard] && !ClipboardRestoreItem(owner));
        VERIFY(![p restoreRetainedUserClipboard]);
        [p.privateBoard releaseGlobally];
    }
    NativeClipboardLeaseProbe *unread = ClipboardFixture(draft);
    [unread syncAndSend]; VERIFY(R11WaitForSync(unread) && unread.pasteKeys == 1);
    VERIFY(unread.retainedClipboardLease.lastIssuedProvider.provideCount == 0);
    unread.nativeValue = draft; // The original window acquired identical text independently.
    [unread syncAndSend]; VERIFY(R11WaitForSync(unread));
    VERIFY(unread.sentRecords == 1 && unread.dispatchedPresses == 1 && unread.pasteKeys == 1);
    VERIFY([BoardText(unread) isEqual:@""] && [unread hasRetainedUserClipboardToRestore]);
    VERIFY([unread restoreRetainedUserClipboard] && [BoardText(unread) isEqual:@"original user clipboard"]);
    [unread.privateBoard releaseGlobally];

    NativeClipboardLeaseProbe *revised = ClipboardFixture(draft);
    [revised syncAndSend]; VERIFY(R11WaitForSync(revised) && revised.pasteKeys == 1);
    NSString *edit = [draft stringByAppendingString:@" new revision"];
    revised.textView.string = edit; revised.textView.selectedRange = NSMakeRange(edit.length, 0);
    [revised textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:revised.textView]];
    // Matching visible text alone cannot prove that this queued Cmd+V has read the pasteboard.
    revised.nativeValue = draft; revised.acceptsPaste = YES;
    [revised syncAndSend]; VERIFY(R11WaitForSync(revised));
    VERIFY(revised.pasteKeys == 1 && !revised.selectionKeys && !revised.deleteKeys && !revised.submissionRequests);
    VERIFY([revised.textView.string isEqual:edit] && [revised.nativeValue isEqual:draft]);
    VERIFY([BoardText(revised) isEqual:@""] && [revised restoreRetainedUserClipboard]);
    [revised.privateBoard releaseGlobally];
    printf("TC-MU4.3 cross-PID handoff, explicit recovery, explicit clipboard menu passed\n");
    return 0;
}

static int CheckClipboardNewUserCopy(void) {
    NSString *draft = @"[MIRROR-TEST] user copy takes priority";
    for (NSString *origin in @[@"external", @"mirror"]) {
        for (NSString *finish in @[@"late", @"cancel"]) {
            NativeClipboardLeaseProbe *p = ClipboardFixture(draft);
            [p syncAndSend]; VERIFY(R11WaitForSync(p));
            VERIFY([p hasRetainedUserClipboardToRestore]);
            if ([origin isEqual:@"mirror"]) {
                InputMirrorHistoryEntry *entry = InputMirrorHistoryEntry.new; entry.text = @"user-fresh-copy";
                p.mutableHistoryEntries = [@[entry] mutableCopy];
                [p contextCopyLatestHistory:nil];
            } else {
                [p.privateBoard clearContents];
                [p.privateBoard setString:@"user-fresh-copy" forType:NSPasteboardTypeString];
            }
            if ([finish isEqual:@"late"]) {
                p.nativeValue = draft; R11ReturnNativeFocus(p); [p syncAndSend]; VERIFY(R11WaitForSync(p));
            } else [p cancelSyncSessionForDiagnosticReason:@"CANCELLED_WINDOW_CHANGE"];
            VERIFY([BoardText(p) isEqual:@"user-fresh-copy"] && ![p restoreRetainedUserClipboard] && !ClipboardRestoreItem(p));
            [p.privateBoard releaseGlobally];
        }
    }
    printf("TC-MU4.4 user copy from mirror and external source survives late evidence and cancel\n");
    return 0;
}

static int CheckClipboardTermination(void) {
    NSString *draft = @"[MIRROR-TEST] process lifecycle";
    for (NSString *mode in @[@"unknown", @"known", @"own-exit"]) {
        NativeClipboardLeaseProbe *p = ClipboardFixture(draft);
        p.claimedAlive = [mode isEqual:@"known"];
        [p syncAndSend]; VERIFY(R11WaitForSync(p));
        if ([mode isEqual:@"own-exit"]) {
            [p applicationWillTerminateFlushHistory:nil];
            VERIFY([BoardText(p) isEqual:@""]);
        } else {
            p.claimedAlive = NO; p.claimedTerminated = YES;
            [p checkRetainedClipboardTargetTermination];
            VERIFY([BoardText(p) isEqual:[mode isEqual:@"unknown"] ? draft : @"original user clipboard"]);
            VERIFY([p hasRetainedUserClipboardToRestore] == [mode isEqual:@"unknown"]);
            if ([mode isEqual:@"unknown"]) VERIFY([p restoreRetainedUserClipboard]);
        }
        [p.privateBoard releaseGlobally];
    }
    for (NSString *mode in @[@"physical-edit", @"physical-delete", @"no-event", @"echo"]) {
        NativeClipboardLeaseProbe *p = ClipboardFixture(draft);
        [p syncAndSend]; VERIFY(R11WaitForSync(p));
        VERIFY([p hasRetainedUserClipboardToRestore] && [BoardText(p) isEqual:draft]);
        BOOL deleted = [mode isEqual:@"physical-delete"], echoed = [mode isEqual:@"echo"];
        p.lastObservedNativeInputText = deleted ? @"earlier native text" : @"";
        p.lastObservedNativeInputContext = p.targetDraftContextKey;
        if (![mode isEqual:@"no-event"]) [p noteNativeInputChange];
        if (deleted) p.lastNativeDeleteTime = NSProcessInfo.processInfo.systemUptime;
        p.nativeValue = deleted ? @"" : echoed ? [draft stringByAppendingString:draft] : @"independent native edit";
        R11ReturnNativeFocus(p);
        // The physical edit may arrive before a paste that was posted on a different input connection.
        NSString *queuedRead = BoardText(p);
        VERIFY([queuedRead isEqual:[mode hasPrefix:@"physical-"] ? @"" : draft]);
        VERIFY([p hasRetainedUserClipboardToRestore] && [p restoreRetainedUserClipboard]);
        VERIFY([BoardText(p) isEqual:@"original user clipboard"]);
        [p.privateBoard releaseGlobally];
    }
    printf("TC-MU4.5 known process terminates, unknown PID and physical edits preserve the private snapshot\n");
    return 0;
}

static InputMirrorAttachment *ClipboardAttachment(NSString *root, NSUInteger width) {
    NSString *name = width ? [NSString stringWithFormat:@"lease-%lu.png", (unsigned long)width] : @"lease-file.txt";
    NSURL *url = [NSURL fileURLWithPath:[root stringByAppendingPathComponent:name]];
    if (width) {
        NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:width
            pixelsHigh:1 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace
            bytesPerRow:width * 4 bitsPerPixel:32];
        memset(bitmap.bitmapData, 0xFF, width * 4);
        [[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToURL:url atomically:YES];
    } else [@"fixture" writeToURL:url atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    InputMirrorAttachment *attachment = InputMirrorAttachment.new;
    attachment.fileURL = url; attachment.displayName = name; attachment.isImage = width > 0;
    return attachment;
}

static int CheckClipboardAttachments(NSString *root) {
    InputMirrorAttachment *first = ClipboardAttachment(root, 2), *second = ClipboardAttachment(root, 3);
    InputMirrorAttachment *file = ClipboardAttachment(root, 0);
    // An expired completed text paste must not force manual recovery before a mixed message.
    NativeClipboardLeaseProbe *mixedNext = ClipboardFixture(@"[MIRROR-TEST] preceding text");
    mixedNext.acceptsPaste = YES;
    id original = (__bridge id)mixedNext.targetElement, originalWindow = mixedNext.targetWindow;
    [mixedNext syncAndSend]; VERIFY(R11WaitForSync(mixedNext) && mixedNext.sentRecords == 1);
    VERIFY(mixedNext.retainedClipboardLease.neutralizedMatchingText);
    mixedNext.retainedClipboardLease.lastIssuedAt = NSProcessInfo.processInfo.systemUptime - 20.;
    mixedNext.targetElement = (AXUIElementRef)CFRetain((__bridge CFTypeRef)original);
    mixedNext.targetWindow = originalWindow; mixedNext.focusedWindow = originalWindow;
    mixedNext.targetDraftContextKey = @"v2|weak|com.openai.codex|pid:999999";
    mixedNext.nativeValue = @""; mixedNext.textView.string = @"[MIRROR-TEST] next image and text";
    [mixedNext textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:mixedNext.textView]];
    mixedNext.acceptsAXWrite = YES; mixedNext.readAttachments = YES;
    [mixedNext.pendingAttachmentList addObject:first];
    [mixedNext syncAndSend]; VERIFY(R11WaitForSync(mixedNext));
    VERIFY(mixedNext.sentRecords == 2 && mixedNext.dispatchedPresses == 2 && mixedNext.deliveredAttachments.count == 1);
    VERIFY(!mixedNext.pendingAttachmentList.count && !mixedNext.textView.string.length && !mixedNext.returnKeys);
    VERIFY(![mixedNext hasRetainedUserClipboardToRestore] && [BoardText(mixedNext) isEqual:@"original user clipboard"]);
    [mixedNext.privateBoard releaseGlobally];
    for (NSString *mode in @[@"unread", @"manager-first", @"manager-last", @"only", @"single-manager", @"single-mixed", @"mixed", @"mixed-file"]) {
        BOOL only = [mode isEqual:@"only"], unread = [mode isEqual:@"unread"], withFile = [mode isEqual:@"mixed-file"];
        NSUInteger count = only || [mode hasPrefix:@"single-"] ? 1 : 2;
        NSString *body = only || unread ? @"" : @"[MIRROR-TEST] accompanied text";
        NativeClipboardLeaseProbe *p = ClipboardFixture(body);
        p.acceptsPaste = YES;
        p.acceptsAXWrite = body.length > 0;
        p.readAttachments = !unread;
        if ([mode isEqual:@"manager-first"] || [mode isEqual:@"single-manager"]) p.managerOnlyAttachment = 1;
        if ([mode isEqual:@"manager-last"]) p.managerOnlyAttachment = 2;
        p.consumesSubmission = !only;
        [p.pendingAttachmentList addObject:first];
        if (count == 2) [p.pendingAttachmentList addObject:withFile ? file : second];
        [p syncAndSend]; VERIFY(SpinUntil(5., ^BOOL { return !p.syncInFlight; }));
        if (unread) {
            VERIFY(p.attachmentTypes.count == 1 && p.deliveredAttachments.count == 0 && !p.submissionRequests && !p.sentRecords);
            VERIFY(p.pendingAttachmentList.count == 2 && p.unsyncedDrafts[p.currentDraftKey].attachments.count == 2);
            VERIFY([p hasRetainedUserClipboardToRestore]);
            NSData *untouched = [p.privateBoard dataForType:NSPasteboardTypePNG];
            VERIFY([NSBitmapImageRep imageRepWithData:untouched].pixelsWide == 2);
            p.retainedClipboardLease.lastIssuedAt = NSProcessInfo.processInfo.systemUptime - 20.;
            NativeClipboardLeaseProbe *next = ClipboardFixture(@"[MIRROR-TEST] next target after unresolved image");
            [next.privateBoard releaseGlobally]; next.privateBoard = p.privateBoard;
            next.targetWindow = @"unresolved image next window"; next.focusedWindow = next.targetWindow;
            next.targetDraftContextKey = @"v2|medium|com.openai.codex|window:unresolved-image-next";
            next.latestLocalRevisionContextKey = next.targetDraftContextKey;
            next.acceptsPaste = YES;
            [next syncAndSend]; VERIFY(R11WaitForSync(next));
            VERIFY(!next.pasteKeys && !next.selectionKeys && !next.deleteKeys && !next.submissionRequests);
            VERIFY([next.syncStatusMessage isEqual:IMOutstandingClipboardMessage] && next.textView.string.length);
        } else if (p.managerOnlyAttachment) {
            NSUInteger consumedByTarget = p.managerOnlyAttachment - 1;
            VERIFY(p.managerReads == 1 && p.attachmentTypes.count == p.managerOnlyAttachment);
            VERIFY(p.deliveredAttachments.count == consumedByTarget && !p.submissionRequests && !p.sentRecords);
            NSString *native = consumedByTarget ? [body stringByAppendingString:@"\uFFFC"] : body;
            VERIFY([p.nativeValue isEqual:native] && p.pendingAttachmentList.count == count);
            VERIFY(p.unsyncedDrafts[p.currentDraftKey].attachments.count == count && [p hasRetainedUserClipboardToRestore]);
            NSData *queued = [p.privateBoard dataForType:NSPasteboardTypePNG];
            VERIFY([NSBitmapImageRep imageRepWithData:queued].pixelsWide == (consumedByTarget ? 3 : 2));
            if (p.managerOnlyAttachment == 2) {
                p.nativeValue = body; // The replacement native editor exposes only the text.
                [p syncAndSend]; VERIFY(R11WaitForSync(p));
                VERIFY(p.attachmentTypes.count == 2 && !p.submissionRequests && !p.sentRecords);
                VERIFY(p.pendingAttachmentList.count == 2 && p.unsyncedDrafts[p.currentDraftKey].attachments.count == 2);
            }
        } else if (only) {
            VERIFY(p.attachmentTypes.count == 1 && p.deliveredAttachments.count == 1);
            VERIFY(p.dispatchedPresses == 1 && !p.sentRecords && p.pendingAttachmentList.count == 1);
            VERIFY([p hasRetainedUserClipboardToRestore]);
            [p syncAndSend];
            VERIFY(p.dispatchedPresses == 1 && !p.returnKeys);
        } else {
            VERIFY(p.attachmentTypes.count == count && p.deliveredAttachments.count == count);
            VERIFY([p.attachmentTypes[0] isEqual:NSPasteboardTypePNG]);
            VERIFY([NSBitmapImageRep imageRepWithData:p.deliveredAttachments[0]].pixelsWide == 2);
            if (withFile) {
                VERIFY([p.attachmentTypes[1] isEqual:NSPasteboardTypeFileURL]);
                NSString *raw = [[NSString alloc] initWithData:p.deliveredAttachments[1] encoding:NSUTF8StringEncoding];
                VERIFY([[NSURL URLWithString:raw].path isEqual:file.fileURL.path]);
            } else if (count == 2) VERIFY([NSBitmapImageRep imageRepWithData:p.deliveredAttachments[1]].pixelsWide == 3);
            VERIFY(p.dispatchedPresses == 1 && p.sentRecords == 1 && !p.pendingAttachmentList.count);
            VERIFY(![p hasRetainedUserClipboardToRestore] && [BoardText(p) isEqual:@"original user clipboard"]);
        }
        if (unread || only || p.managerOnlyAttachment) VERIFY([p restoreRetainedUserClipboard]);
        [p.privateBoard releaseGlobally];
    }
    // Validate both boundary object markers with a verified revision and reject extra/medial markers and placeholders.
    for (NSString *shape in @[@"\uFFFCxy\uFFFC", @"\uFFFC\uFFFCxy\uFFFC", @"x\uFFFCy", @"xy"]) {
        NativeClipboardLeaseProbe *p = ClipboardFixture(@"xy");
        IMAttachmentReplayContext *c = IMPrepareAttachmentReplay(@[first, second]);
        c.txPayload = @"xy"; c.txWriteVerified = YES; InputMirrorDraft *d = InputMirrorDraft.new;
        d.localRevisionID = 1; d.writeVerifiedRevisionID = 1; c.writeDraft = d;
        p.nativeValue = shape; p.syncReadWasPlaceholder = [shape isEqual:@"xy"];
        VERIFY([p verifiedPayloadStillReadyToSubmit:p.targetElement context:c] == [shape isEqual:@"\uFFFCxy\uFFFC"]);
        [p.privateBoard releaseGlobally];
    }
    // External attachment strip (e.g. Antigravity): no \uFFFC in AXValue; container node count confirms receipt.
    for (NSNumber *managerOnly in @[@NO, @YES]) {
        NativeClipboardLeaseProbe *p = ClipboardFixture(@"[MIRROR-TEST] screenshot");
        p.targetBundleID = @"com.google.antigravity"; p.targetAppName = @"Antigravity";
        p.acceptsPaste = YES; p.acceptsAXWrite = YES; p.readAttachments = YES;
        p.externalAttachmentStrip = YES; p.composerAttachmentNodes = 3;
        if (managerOnly.boolValue) p.managerOnlyAttachment = 1;
        [p.pendingAttachmentList addObject:first];
        [p syncAndSend]; VERIFY(SpinUntil(5., ^BOOL { return !p.syncInFlight; }));
        if (managerOnly.boolValue) {
            VERIFY(p.managerReads == 1 && !p.sentRecords && !p.submissionRequests && p.pendingAttachmentList.count == 1);
            VERIFY([p restoreRetainedUserClipboard]);
        } else {
            VERIFY(p.deliveredAttachments.count == 1 && p.composerAttachmentNodes == 4);
            VERIFY(p.dispatchedPresses == 1 && p.sentRecords == 1 && !p.pendingAttachmentList.count);
            VERIFY(![p hasRetainedUserClipboardToRestore] && [BoardText(p) isEqual:@"original user clipboard"]);
        }
        [p.privateBoard releaseGlobally];
    }
    // Stale mouse-down before sync started must not cancel; explicit recovery works after invalidated unread cancel drains.
    {
        NativeClipboardLeaseProbe *p = ClipboardFixture(@"[MIRROR-TEST] stale mouse");
        p.acceptsPaste = NO;
        [p syncAndSend];
        VERIFY(SpinUntil(1., ^BOOL { return p.pasteKeys == 1 && p.syncInFlight; }));
        NSTimeInterval staleTime = p.syncAttachmentContext.startedAt - 0.05;
        NSEvent *staleClick = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:NSZeroPoint modifierFlags:0
            timestamp:staleTime windowNumber:0 context:nil eventNumber:1 clickCount:1 pressure:1.0];
        [p handleExternalMouseDownEvent:staleClick];
        VERIFY(p.syncInFlight);
        [p cancelSyncSessionForDiagnosticReason:@"CANCELLED_MOUSE_CLICK"];
        VERIFY(!p.syncInFlight && p.retainedClipboardLease.lastIssuedProvider.invalidated);
        p.retainedClipboardLease.lastIssuedAt = NSProcessInfo.processInfo.systemUptime - 1.0;
        p.acceptsMenuPaste = YES;
        VERIFY([p recoverUnverifiedEmptySync] && R11WaitForSync(p));
        VERIFY(p.menuPasteRequests == 1 && [p.nativeValue isEqual:@"[MIRROR-TEST] stale mouse"]);
        VERIFY([p restoreRetainedUserClipboard]);
        [p.privateBoard releaseGlobally];
    }
    printf("TC-MU4.6 unread first PNG, manager-only first/final PNG, ordered PNG/file URL, attachment-only ACK boundary, mixed P2, external strip, stale mouse and payload guard passed\n");
    return 0;
}

static int CheckClipboardMatrix(NSString *root) {
    return CheckLateClipboardAndSubmit() || CheckClipboardReadRaces() || CheckConsecutiveClipboardWrites() || CheckExpiredClipboardIsolation() || CheckClipboardTransfers() ||
           CheckClipboardNewUserCopy() || CheckClipboardTermination() || CheckClipboardAttachments(root);
}

@interface NativeExternalKeyProbe : NativeInjectionProbe
@property(nonatomic,strong) R9ObservationFront *workspaceFront;
@property(nonatomic) NSUInteger wakeCalls;
@property(nonatomic) NSUInteger scheduledPolls;
@property(nonatomic) NSUInteger windowChecks;
@property(nonatomic) NSUInteger focusChecks;
@property(nonatomic,copy) NSString *cancellationReason;
@end
@implementation NativeExternalKeyProbe
- (void)startMonitoring { } // This fixture never registers desktop/global input observers.
- (NSRunningApplication *)frontmostWorkspaceApplication { return (id)self.workspaceFront; }
- (void)wakeInputObservation { self.wakeCalls++; [super wakeInputObservation]; }
- (void)schedulePollAfterDelay:(NSTimeInterval)delay reason:(NSString *)reason {
    self.scheduledPolls++; [super schedulePollAfterDelay:delay reason:reason];
}
- (BOOL)syncWindowMatches:(id)window pid:(pid_t)pid {
    self.windowChecks++; return [super syncWindowMatches:window pid:pid];
}
- (BOOL)syncInputIsFocused:(AXUIElementRef)element pid:(pid_t)pid {
    self.focusChecks++; return [super syncInputIsFocused:element pid:pid];
}
- (void)cancelSyncSessionForDiagnosticReason:(NSString *)reason {
    self.cancellationReason=reason; [super cancelSyncSessionForDiagnosticReason:reason];
}
@end
static NSEvent *ExternalFixtureKey(NSString *text, unsigned short code, BOOL repeat) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0
        timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:0 context:nil characters:text
        charactersIgnoringModifiers:text isARepeat:repeat keyCode:code];
}
static NativeExternalKeyProbe *ExternalKeyFixture(BOOL key) {
    NativeExternalKeyProbe *p=(id)InjectionFixtureForClass(NativeExternalKeyProbe.class,@"retained mirror draft");
    NativeR11PanelProbe *panel=NativeR11PanelProbe.new;panel.visible=YES;panel.key=key;p.panel=(id)panel;
    p.workspaceFront=R9Front(YES);p.enabled=YES;p.monitoringInput=YES;
    p.targetDraftContextKey=@"v2|strong|com.openai.codex|thread:external-key";
    InputMirrorDraft *draft=InputMirrorDraft.new;draft.unverifiedWritePending=YES;
    draft.writeAttemptedWindow=p.targetWindow;p.unsyncedDrafts[[p currentDraftKey]]=draft;
    p.syncAttachmentContext=IMAttachmentReplayContext.new;
    p.syncAttachmentContext.phase=IMSyncFocusing;p.syncAttachmentContext.startedAt=NSProcessInfo.processInfo.systemUptime;
    [p updateObservationSchedule];
    return p;
}
static int CheckExternalKeyBookkeeping(void) {
    // Directly inject already-filtered external events. No visible/key window or external process is used.
    NSArray *keys=@[@[@"a",@(kVK_ANSI_A),@YES],@[@"\r",@(kVK_Return),@YES],
        @[@"\177",@(kVK_Delete),@YES],@[@"\uF702",@(kVK_LeftArrow),@NO]];
    for (NSNumber *key in @[@YES,@NO]) for (NSArray *entry in keys) {
        NativeExternalKeyProbe *p=ExternalKeyFixture(key.boolValue);
        VERIFY(p.syncInFlight);
        [p handleExternalKeyDownEvent:ExternalFixtureKey(entry[0],[entry[1] unsignedShortValue],NO)];
        VERIFY(!p.syncInFlight && [p.cancellationReason isEqual:@"CANCELLED_KEY_EVENT"]);
        VERIFY(p.nativeInputChanged==[entry[2] boolValue]);
        if (![entry[2] boolValue]) VERIFY(p.refreshDraftContext);
        if (key.boolValue) {
            VERIFY(!p.wakeCalls && !p.scheduledPolls && !p.windowChecks && !p.focusChecks);
            VERIFY(!p.observationScheduler.pollTimer);
            if ([entry[1] unsignedShortValue]==kVK_Return) VERIFY(p.lastExternalReturnTime>0);
        } else {
            VERIFY(p.wakeCalls==1 && p.scheduledPolls>=1);
            VERIFY(p.windowChecks==([entry[2] boolValue]?1:0) && p.focusChecks==p.windowChecks);
            VERIFY(p.observationScheduler.pollTimer.isValid);
        }
        [p stopMonitoring];[p.privateBoard releaseGlobally];
    }
    for (NSArray *entry in @[@[@"\r",@(kVK_Return)],@[@"\t",@(kVK_Tab)],@[@"\e",@(kVK_Escape)]]) {
        NativeExternalKeyProbe *p=ExternalKeyFixture(YES);
        p.syncAttachmentContext.phase=IMSyncCommitted;p.syncAttachmentContext.cleaned=YES;
        p.awaitingNativeMenuSelection=YES;p.sendCloseCooldownUntil=1000;
        [p handleExternalKeyDownEvent:ExternalFixtureKey(entry[0],[entry[1] unsignedShortValue],NO)];
        VERIFY(!p.awaitingNativeMenuSelection && !p.sendCloseCooldownUntil && p.nativeInputChanged);
        VERIFY(!p.wakeCalls && !p.scheduledPolls && !p.windowChecks && !p.focusChecks && !p.pollTimer);
        [p stopMonitoring];[p.privateBoard releaseGlobally];
    }
    NativeExternalKeyProbe *repeated=ExternalKeyFixture(YES);
    [repeated handleExternalKeyDownEvent:ExternalFixtureKey(@"\r",kVK_Return,YES)];
    VERIFY(repeated.syncInFlight && !repeated.nativeInputChanged && !repeated.cancellationReason);
    [repeated handleExternalKeyDownEvent:ExternalFixtureKey(@"a",kVK_ANSI_A,YES)];
    VERIFY(!repeated.syncInFlight && repeated.nativeInputChanged);
    VERIFY(!repeated.wakeCalls && !repeated.scheduledPolls && !repeated.windowChecks && !repeated.focusChecks && !repeated.pollTimer);
    [repeated stopMonitoring];[repeated.privateBoard releaseGlobally];
    NativeExternalKeyProbe *other=ExternalKeyFixture(YES);other.workspaceFront=R9Front(NO);
    [other handleExternalKeyDownEvent:ExternalFixtureKey(@"a",kVK_ANSI_A,NO)];
    VERIFY(other.syncInFlight && !other.nativeInputChanged && !other.cancellationReason);
    [other stopMonitoring];[other.privateBoard releaseGlobally];
    puts("External key bookkeeping: stale mirror key cancels sync/tracks edits without AX/wake; non-key routing and narrow Return repeat guard preserved");
    return 0;
}

static int CheckRebuiltInputPipeline(NSString *root) {
    if (CheckExternalKeyBookkeeping()) return 1;
    IMInputEventJournal *journal=IMInputEventJournal.new;
    for(NSUInteger i=0;i<80;i++)[journal append:@{@"source":@"mirror_keydown",@"key_class":@"printable",@"is_repeat":@NO,@"text":@"PRIVATE",@"window_title":@"PRIVATE"}];
    VERIFY(journal.records.count==64);
    VERIFY([journal.records.firstObject[@"seq"] unsignedIntegerValue]==17);
    for(NSDictionary *record in journal.records)VERIFY(!record[@"text"] && !record[@"window_title"]);
    VERIFY(!IMInputEventSanitize(@{@"source":@"PRIVATE",@"key_class":@"PRIVATE",@"seq":@"PRIVATE"}).count);
    InputMirrorObservationScheduler *scheduler=InputMirrorObservationScheduler.new;
    __block NSUInteger polls=0;scheduler.performPoll=^(NSString *reason){polls++;};
    [scheduler updateMode:IMObservationActiveBurst];VERIFY(scheduler.pollTimer.isValid);
    [scheduler schedulePollAfterDelay:0 reason:@"one"];
    [scheduler schedulePollAfterDelay:.02 reason:@"two"];
    [scheduler schedulePollAfterDelay:.03 reason:@"three"];
    VERIFY(SpinUntil(.05,^BOOL{return polls==1;}));
    [scheduler updateMode:IMObservationPausedMirrorKey];VERIFY(!scheduler.pollTimer && !scheduler.permitsPolling);
    [scheduler schedulePollAfterDelay:0 reason:@"ignored"];
    NSDate *until=[NSDate dateWithTimeIntervalSinceNow:.02];
    while(until.timeIntervalSinceNow>0)[NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:until];
    VERIFY(polls==1);[scheduler stop];
    NSString *path=[root stringByAppendingPathComponent:@"async-snapshot.json"];
    InputMirrorHistoryStore *store=[[InputMirrorHistoryStore alloc] initWithPath:path];
    NSString *diagnostic=[root stringByAppendingPathComponent:@"async-diagnostic.json"];
    for(NSUInteger i=0;i<100;i++){
        NSMutableDictionary *snapshot=[@{@"generation":@(i),@"values":[NSMutableArray arrayWithObject:@(i)]} mutableCopy];
        [store enqueueSnapshot:snapshot atPath:diagnostic completion:nil];
        snapshot[@"generation"]=@999;[snapshot[@"values"] addObject:@999];
    }
    InputMirrorHistoryEntry *entry=InputMirrorHistoryEntry.new;entry.identifier=@"entry";entry.text=@"a b";
    VERIFY([[entry compactHistoryText] isEqual:@"ab"]);entry.text=@"c d";VERIFY([[entry compactHistoryText] isEqual:@"cd"]);
    entry.updatedAt=NSDate.date.timeIntervalSince1970;entry.createdAt=entry.updatedAt;[store.entries addObject:entry];
    [store saveAsynchronouslyWithCompletion:nil];[store flushPendingWritesAndWait];
    NSDictionary *disk=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:diagnostic] options:0 error:NULL];
    VERIFY([disk[@"generation"] isEqual:@99] && [disk[@"values"] isEqual:@[@99]]);
    VERIFY(([[NSFileManager.defaultManager attributesOfItemAtPath:diagnostic error:NULL][NSFilePosixPermissions] unsignedIntegerValue]&0777)==0600);
    InputMirrorHistoryStore *reloaded=[[InputMirrorHistoryStore alloc] initWithPath:path];[reloaded load];VERIFY([reloaded.entries.firstObject.text isEqual:@"c d"]);
    __weak InputMirrorController *weak;
    @autoreleasepool {
        InputMirrorController *owner=[[InputMirrorController alloc] initWithDataDirectory:[root stringByAppendingPathComponent:@"lifecycle-stop"]];
        owner.textView.string=@"final lifecycle snapshot";owner.hasLocalEditsPendingSync=YES;
        [owner stop];[owner stop];weak=owner;
    }
    VERIFY(weak==nil);
    @autoreleasepool {
        InputMirrorController *owner=[[InputMirrorController alloc] initWithDataDirectory:[root stringByAppendingPathComponent:@"lifecycle-direct"]];
        [owner recordHistoryText:@"already enqueued snapshot" appName:@"fixture" bundleID:@"fixture" wasSent:NO timestamp:0];weak=owner;
    }
    VERIFY(weak==nil);
    InputMirrorTextView *view=[[InputMirrorTextView alloc] initWithFrame:NSMakeRect(0,0,400,300)];
    NSFont *font=[NSFont systemFontOfSize:15];NSColor *ink=NSColor.labelColor,*accent=NSColor.systemBlueColor,*muted=NSColor.secondaryLabelColor,*code=NSColor.windowBackgroundColor;
    IMApplyEditorFormatting(view,@"plain paragraph",font,ink,accent,muted,code,NSMakeRange(0,0),NO,YES);
    __block NSUInteger attributeEdits=0;
    id observer=[NSNotificationCenter.defaultCenter addObserverForName:NSTextStorageDidProcessEditingNotification object:view.textStorage queue:nil usingBlock:^(NSNotification *note){if(view.textStorage.editedMask & NSTextStorageEditedAttributes)attributeEdits++;}];
    IMApplyEditorFormatting(view,view.string,font,ink,accent,muted,code,NSMakeRange(0,0),NO,NO);
    VERIFY(attributeEdits==0);[NSNotificationCenter.defaultCenter removeObserver:observer];
    for(NSString *text in @[@"1. one\n2. two",@"- bullet\nplain",@"# heading\n**bold** and `code`",@"text 123-456 /tmp/test @alpha $skill",@"  ◦ nested\n> quote"]){
        IMApplyEditorFormatting(view,text,font,ink,accent,muted,code,NSMakeRange(0,0),NO,YES);
        view.selectedRange=NSMakeRange(view.string.length,0);[view insertText:@"a" replacementRange:NSMakeRange(NSNotFound,0)];
        IMApplyEditorFormatting(view,view.string,font,ink,accent,muted,code,view.selectedRange,NO,NO);
        VERIFY([view.textStorage isEqualToAttributedString:InputMirrorFormatAttributedText(view.string,font,ink,accent,muted,code,NSMakeRange(0,0),NO)]);
    }
    puts("Input pipeline: coalesced/paused observation, immutable latest snapshots and flush, lifecycle cleanup, incremental attributes, zero-content diagnostics passed");
    return 0;
}

int RunMirrorDomainTests(BOOL bench) { @autoreleasepool {
    NSString *root=[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    [NSFileManager.defaultManager createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:NULL];
    if (bench) {
        for (NSNumber *size in @[@0,@100,@200,@1000]) {
            InputMirrorHistoryStore *store=[[InputMirrorHistoryStore alloc] initWithPath:[root stringByAppendingPathComponent:@"history.json"]];
            CFTimeInterval start=CFAbsoluteTimeGetCurrent();
            for (NSUInteger i=0;i<size.unsignedIntegerValue;i++) {
                InputMirrorHistoryEntry *entry=InputMirrorHistoryEntry.new; entry.identifier=NSUUID.UUID.UUIDString;
                entry.text=[NSString stringWithFormat:@"entry-%lu %@",(unsigned long)i,[@"text " stringByPaddingToLength:500 withString:@"text " startingAtIndex:0]];
                entry.updatedAt=NSDate.date.timeIntervalSince1970; entry.createdAt=entry.updatedAt; [store.entries addObject:entry];
            }
            NSUInteger removed=[store pruneWithReferenceTime:0];
            CFTimeInterval prepared=CFAbsoluteTimeGetCurrent(); VERIFY([store save]);
            printf("{\"input\":%lu,\"retained\":%lu,\"removed\":%lu,\"prepare_ms\":%.3f,\"save_ms\":%.3f}\n",size.unsignedLongValue,(unsigned long)store.entries.count,(unsigned long)removed,(prepared-start)*1000,(CFAbsoluteTimeGetCurrent()-prepared)*1000);
        }
        [NSFileManager.defaultManager removeItemAtPath:root error:NULL]; return 0;
    }
    if ([NSProcessInfo.processInfo.environment[@"TASK_PANEL_MIRROR_SEND_RECOVERY_ONLY"] isEqual:@"1"]) {
        int status = CheckProductionSubmitScanner() ?: CheckEmptyComposerControls(root);
        [NSFileManager.defaultManager removeItemAtPath:root error:NULL]; return status;
    }
    if ([NSProcessInfo.processInfo.environment[@"TASK_PANEL_MIRROR_MU4_ONLY"] isEqual:@"1"]) {
        int status = CheckClipboardMatrix(root);
        [NSFileManager.defaultManager removeItemAtPath:root error:NULL];
        return status;
    }
    if ([NSProcessInfo.processInfo.environment[@"TASK_PANEL_MIRROR_R11_ANCHOR_ONLY"] isEqual:@"1"]) {
        int status=CheckR11S1Anchor(root);
        [NSFileManager.defaultManager removeItemAtPath:root error:NULL];return status;
    }
    if (CheckRebuiltInputPipeline(root)) return 1;
    BOOL recoveryOnly = [NSProcessInfo.processInfo.environment[@"TASK_PANEL_MIRROR_R11_RECOVERY_ONLY"] isEqual:@"1"];
    if (!recoveryOnly && CheckR11S1Anchor(root)) return 1;
    if (CheckR11WriteRecovery() || CheckR11EditorAndHistory(root)) return 1;
    if (CheckClipboardMatrix(root)) return 1;
    if (recoveryOnly) {
        [NSFileManager.defaultManager removeItemAtPath:root error:NULL]; return 0;
    }
    if (CheckMirrorReliability(root)) return 1;
    if (CheckAckDiagnostics(root)) return 1;
    if (CheckVerifiedPlaceholderAcknowledgement(root) || CheckProductionSubmitScanner() || CheckEmptyComposerControls(root)) return 1;
    if (CheckTxDiagnostics(root)) return 1;
    if (CheckBlockingProfiles(root)) return 1;
    if (CheckProductionDiagnosticParity(root)) return 1;
    if (CheckObservationWorkspaceParity(root)) return 1;
    NSArray *expectedStyleIDs = @[@0, @4, @5, @6, @7];
    NSArray *expectedStyleTitles = @[@"毛玻璃极简", @"针式打印机", @"牛皮纸档案", @"工程蓝图", @"黑胶唱片"];
    VERIFY([InputMirrorStyleIDs() isEqual:expectedStyleIDs]);
    VERIFY([InputMirrorStyleTitles() isEqual:expectedStyleTitles]);
    for (NSNumber *styleID in expectedStyleIDs) VERIFY(IMResolvedMirrorStyle(styleID.integerValue) == styleID.integerValue);
    for (NSNumber *oldID in @[@(-1), @1, @2, @3, @8, @(NSIntegerMax)]) {
        VERIFY(IMResolvedMirrorStyle(oldID.integerValue) == InputMirrorStyleGlass);
        VERIFY(IMPaletteForStyle(oldID.integerValue) == IMPaletteForStyle(InputMirrorStyleGlass));
    }
    IMCandidateRequestGate *gate=IMCandidateRequestGate.new;
    NSMutableDictionary *(^ticket)(NSString *,int,NSString *)=^NSMutableDictionary *(NSString *bid,int pid,NSString *ws) {
        NSMutableDictionary *t=[[gate beginForBundleID:bid pid:pid family:@"codex"] mutableCopy];t[@"workspace"]=ws;return t;
    };
    NSDictionary *a=ticket(@"com.openai.codex",1,@"/a"), *b=ticket(@"com.openai.codex",2,@"/b"), *again=ticket(@"com.openai.codex",1,@"/a");
    VERIFY(![gate accept:a bundleID:@"com.openai.codex" pid:1 workspace:@"/a" family:@"codex" enabled:YES dismissed:NO]);
    VERIFY(![gate accept:b bundleID:@"com.openai.codex" pid:2 workspace:@"/b" family:@"codex" enabled:YES dismissed:NO]);
    VERIFY([gate accept:again bundleID:@"com.openai.codex" pid:1 workspace:@"/a" family:@"codex" enabled:YES dismissed:NO]);
    VERIFY(![gate accept:again bundleID:@"com.openai.codex" pid:1 workspace:@"/b" family:@"codex" enabled:YES dismissed:NO]);
    VERIFY(![gate accept:again bundleID:@"com.openai.codex" pid:2 workspace:@"/a" family:@"codex" enabled:YES dismissed:NO]);
    VERIFY(![gate accept:again bundleID:@"com.openai.codex" pid:1 workspace:@"/a" family:@"codex" enabled:NO dismissed:NO]);
    VERIFY(![gate accept:again bundleID:@"com.openai.codex" pid:1 workspace:@"/a" family:@"codex" enabled:YES dismissed:YES]);
    [gate invalidate]; VERIFY(![gate accept:again bundleID:@"com.openai.codex" pid:1 workspace:@"/a" family:@"codex" enabled:YES dismissed:NO]);
    SettingsStore *freshSettings = [[SettingsStore alloc] initWithDirectory:root];
    VERIFY([freshSettings.mutableSettings[@"inputMirrorStyle"] integerValue] == InputMirrorStylePrinter);
    NSString *settingsPath=[root stringByAppendingPathComponent:@"settings.json"];
    [@{@"duration":@8,@"theme":@99,@"style":@0,@"styleVersion":@2,@"disabledProviders":@[@"cursor",@1],@"extensionKey":@"kept"} writeToFile:[root stringByAppendingPathComponent:@"unused.plist"] atomically:YES];
    NSData *old=[NSJSONSerialization dataWithJSONObject:@{@"duration":@8,@"theme":@99,@"style":@0,@"styleVersion":@2,@"disabledProviders":@[@"cursor",@1],@"extensionKey":@"kept"} options:0 error:NULL]; [old writeToFile:settingsPath atomically:YES];
    SettingsStore *settings=[[SettingsStore alloc] initWithDirectory:root];
    VERIFY([settings.mutableSettings[@"inputMirrorStyle"] integerValue] == InputMirrorStylePrinter);
    VERIFY([settings.mutableSettings[@"duration"] doubleValue]==4); VERIFY([settings.mutableSettings[@"theme"] intValue]==0);
    VERIFY([settings.mutableSettings[@"style"] intValue]==-1); VERIFY([settings.mutableSettings[@"styleVersion"] intValue]==3);
    VERIFY([settings.mutableSettings[@"disabledProviders"] isEqual:@[@"cursor"]]); VERIFY([settings.mutableSettings[@"extensionKey"] isEqual:@"kept"]);
    VERIFY(![settings.mutableSettings[@"inputMirrorEnabled"] boolValue]); VERIFY([settings saveForKey:@"duration" error:NULL]);
    NSString *blocker=[root stringByAppendingPathComponent:@"blocked"]; [@"file" writeToFile:blocker atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    SettingsStore *bad=[[SettingsStore alloc] initWithDirectory:blocker]; NSError *error=nil; VERIFY(![bad saveForKey:@"x" error:&error]); VERIFY(error!=nil);
    InputMirrorHistoryStore *history=[[InputMirrorHistoryStore alloc] initWithPath:[root stringByAppendingPathComponent:@"history.json"]];
    for (int i=0;i<2;i++) { InputMirrorHistoryEntry *entry=InputMirrorHistoryEntry.new;entry.identifier=[NSString stringWithFormat:@"%d",i];entry.text=@"same prompt";entry.bundleID=@"com.openai.codex";entry.updatedAt=NSDate.date.timeIntervalSince1970-i;entry.createdAt=entry.updatedAt;entry.wasSent=(i==1);[history.entries addObject:entry]; }
    history.activeSessionID=@"1"; VERIFY([history deduplicateHistoryEntriesInPlace]); VERIFY(history.entries.count==1);VERIFY(history.entries[0].wasSent);VERIFY([history.activeSessionID isEqual:@"0"]);VERIFY([history save]);
    InputMirrorHistoryStore *reload=[[InputMirrorHistoryStore alloc] initWithPath:history.path];[reload load];VERIFY(reload.entries.count==1);VERIFY(reload.entries[0].wasSent);
    for (int i=0;i<250;i++) { InputMirrorHistoryEntry *e=InputMirrorHistoryEntry.new;e.text=[NSString stringWithFormat:@"unique-%d",i];e.updatedAt=NSDate.date.timeIntervalSince1970;[reload.entries addObject:e]; }
    VERIFY([reload pruneWithReferenceTime:0]==51); VERIFY(reload.entries.count==200);
    InputMirrorHistoryStore *broken=[[InputMirrorHistoryStore alloc] initWithPath:[blocker stringByAppendingPathComponent:@"history.json"]];VERIFY(![broken save]);VERIFY(broken.lastSaveError!=nil);
    __block double clock=0;
    MonitorSupervisor *supervisor=[[MonitorSupervisor alloc] initWithExecutable:@"/usr/bin/false" arguments:@[]];supervisor.clock=^{return clock;};
    NSArray *expectedDelays=@[@1,@2,@5,@15,@30];
    for (int i=1;i<=5;i++) {
        [supervisor tick]; VERIFY(supervisor.task!=nil); [supervisor.task waitUntilExit]; [supervisor tick];
        VERIFY(supervisor.failures==(NSUInteger)i); VERIFY(supervisor.nextRetryAt-clock==[expectedDelays[i-1] doubleValue]);
        [supervisor tick];VERIFY(supervisor.task==nil);clock=supervisor.nextRetryAt;
    }
    [supervisor setValue:@"/bin/sleep" forKey:@"executable"];[supervisor setValue:@[@"60"] forKey:@"arguments"];
    [supervisor tick];VERIFY(supervisor.task.running);clock+=31;[supervisor tick];VERIFY(supervisor.failures==0);[supervisor stop];
    VERIFY(supervisor.diagnostic.length<=4096);VERIFY([supervisor.diagnostic containsString:@"monitor_exit"]);
    MonitorSupervisor *missing=[[MonitorSupervisor alloc] initWithExecutable:[root stringByAppendingPathComponent:@"missing-executable"] arguments:@[]];missing.clock=^{return clock;};[missing tick];VERIFY(missing.failures==1);VERIFY(missing.task==nil);VERIFY(missing.nextRetryAt==clock+1);[missing stop];
    BoundedDiagnostics *capture=BoundedDiagnostics.new;NSTask *noisy=NSTask.new;noisy.executableURL=[NSURL fileURLWithPath:@"/usr/bin/python3"];noisy.arguments=@[@"-c",@"import sys; sys.stderr.write('synthetic-private-input'*1000+'PermissionError')"];
    [capture attachToTask:noisy];VERIFY([noisy launchAndReturnError:NULL]);[noisy waitUntilExit];SpinFor(0.1);NSDictionary *summary=capture.summary;
    VERIFY([summary[@"output_bytes"] unsignedIntegerValue]>4096);VERIFY([summary[@"retained_bytes"] unsignedIntegerValue]<=4096);VERIFY([summary[@"error_kinds"] containsObject:@"PermissionError"]);VERIFY(![summary.description containsString:@"synthetic-private-input"]);[capture stop];
    // Exercise the production delayed-step guard with actual replay contexts, without posting an input event.
    __block BOOL current=YES; __block NSUInteger completions=0;
    IMAttachmentReplayContext *canceledStep=IMPrepareAttachmentReplay(@[]);
    IMScheduleSyncStep(canceledStep,0.02,^BOOL{return current;},^{completions++;});
    current=NO;SpinFor(0.06);VERIFY(completions==0 && canceledStep.cleaned);
    __block NSUInteger activeGeneration=2;
    NSUInteger acceptedGeneration=activeGeneration;
    IMAttachmentReplayContext *acceptedStep=IMPrepareAttachmentReplay(@[]);
    IMScheduleSyncStep(acceptedStep,0.02,^BOOL{return acceptedGeneration==activeGeneration;},^{completions++;IMCleanupAttachmentReplay(acceptedStep);});
    SpinFor(0.06);VERIFY(completions==1 && acceptedStep.cleaned);SpinFor(0.03);VERIFY(completions==1);
    IMAttachmentReplayContext *obsoleteStep=IMPrepareAttachmentReplay(@[]);
    IMScheduleSyncStep(obsoleteStep,0.02,^BOOL{return acceptedGeneration==activeGeneration;},^{completions++;});
    activeGeneration++;SpinFor(0.06);VERIFY(completions==1 && obsoleteStep.cleaned);
    // Canceled replay must clean temporary attachments without restoring over a later user copy.
    for (NSNumber *userCopy in @[@NO,@YES]) {
        NSPasteboard *pb=[NSPasteboard pasteboardWithUniqueName]; [pb clearContents];[pb setString:@"before" forType:NSPasteboardTypeString];
        NSString *attachmentPath=[root stringByAppendingPathComponent:@"temporary-attachment.txt"]; [@"fixture" writeToFile:attachmentPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        InputMirrorAttachment *att=InputMirrorAttachment.new;att.fileURL=[NSURL fileURLWithPath:attachmentPath];att.isTemporaryFile=YES;
        IMAttachmentReplayContext *context=IMBeginAttachmentReplay(pb,@[att]);
        current=YES;IMReplayAttachmentsAtIndex(0,@[att],0,context,^BOOL{return current;},^{});
        if (userCopy.boolValue) { [pb clearContents];[pb setString:@"user-copy" forType:NSPasteboardTypeString]; }
        current=NO;SpinFor(0.2);VERIFY(context.cleaned);VERIFY(![NSFileManager.defaultManager fileExistsAtPath:attachmentPath]);
        VERIFY([[pb stringForType:NSPasteboardTypeString] isEqual:userCopy.boolValue?@"user-copy":@"before"]);
        [pb releaseGlobally];
    }
    // Fast consecutive successful sends transfer the original clipboard ownership, not the prior attachment URL.
    NSPasteboard *chainBoard=NSPasteboard.pasteboardWithUniqueName;[chainBoard clearContents];[chainBoard setString:@"original-copy" forType:NSPasteboardTypeString];
    NSMutableArray *chainAttachments=NSMutableArray.new;
    for(int i=0;i<2;i++) { NSString *path=[root stringByAppendingPathComponent:[NSString stringWithFormat:@"chain-%d.txt",i]];[@"fixture" writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];InputMirrorAttachment *a=InputMirrorAttachment.new;a.fileURL=[NSURL fileURLWithPath:path];a.isTemporaryFile=YES;[chainAttachments addObject:a]; }
    IMAttachmentReplayContext *firstChain=IMBeginAttachmentReplay(chainBoard,@[chainAttachments[0]]);
    __block IMAttachmentReplayContext *secondChain=nil;
    IMReplayAttachmentsAtIndex(0,firstChain.attachments,0,firstChain,^BOOL{return YES;},^{ secondChain=IMBeginAttachmentReplay(chainBoard,@[chainAttachments[1]]);IMReplayAttachmentsAtIndex(0,secondChain.attachments,0,secondChain,^BOOL{return YES;},^{}); });
    SpinFor(1.2);VERIFY(firstChain.cleaned && secondChain.cleaned);VERIFY([[chainBoard stringForType:NSPasteboardTypeString] isEqual:@"original-copy"]);VERIFY(IMClipboardLeases()[chainBoard.name]==nil);[chainBoard releaseGlobally];
    NSPasteboard *handoffBoard=NSPasteboard.pasteboardWithUniqueName;[handoffBoard clearContents];[handoffBoard setString:@"original-before-cancel" forType:NSPasteboardTypeString];
    IMAttachmentReplayContext *priorOwner=IMBeginAttachmentReplay(handoffBoard,@[]);[handoffBoard clearContents];[handoffBoard setString:@"first-attachment" forType:NSPasteboardTypeString];priorOwner.lease.ownedChangeCount=handoffBoard.changeCount;
    IMAttachmentReplayContext *canceledOwner=IMBeginAttachmentReplay(handoffBoard,@[]);IMCleanupAttachmentReplay(canceledOwner);IMCleanupAttachmentReplay(priorOwner);VERIFY([[handoffBoard stringForType:NSPasteboardTypeString] isEqual:@"original-before-cancel"]);[handoffBoard releaseGlobally];
    // The owner exists before any delayed step or pasteboard binding. Cancel at each nested fallback depth.
    for (NSNumber *cancelAt in @[@0,@1,@2]) {
        NSString *path=[root stringByAppendingPathComponent:[NSString stringWithFormat:@"pre-replay-%@.png",cancelAt]];
        [@"synthetic-image" writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        InputMirrorAttachment *att=InputMirrorAttachment.new;att.fileURL=[NSURL fileURLWithPath:path];att.isTemporaryFile=YES;
        IMAttachmentReplayContext *owner=IMPrepareAttachmentReplay(@[att]);
        NSPasteboard *board=NSPasteboard.pasteboardWithUniqueName;[board clearContents];[board setString:@"unmodified-copy" forType:NSPasteboardTypeString];
        NSInteger beforeCount=board.changeCount;__block NSUInteger steps=0;__block BOOL active=YES;
        IMScheduleSyncStep(owner,0.01,^BOOL{return active;},^{
            steps++;if(cancelAt.intValue==1) active=NO;
            IMScheduleSyncStep(owner,0.01,^BOOL{return active;},^{
                steps++;if(cancelAt.intValue==2) active=NO;
                IMScheduleSyncStep(owner,0.01,^BOOL{return active;},^{steps++;});
            });
        });
        if(cancelAt.intValue==0) active=NO;
        SpinFor(0.07);VERIFY(steps==cancelAt.unsignedIntegerValue);VERIFY(owner.cleaned);VERIFY(owner.pasteboard==nil);
        VERIFY(![NSFileManager.defaultManager fileExistsAtPath:path]);VERIFY(board.changeCount==beforeCount);VERIFY([[board stringForType:NSPasteboardTypeString] isEqual:@"unmodified-copy"]);
        IMCleanupAttachmentReplay(owner);[board releaseGlobally];
    }
    InputMirrorAttachment *(^temporary)(NSString *)=^InputMirrorAttachment *(NSString *name) {
        NSString *path=[root stringByAppendingPathComponent:name];[@"fixture" writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        InputMirrorAttachment *att=InputMirrorAttachment.new;att.fileURL=[NSURL fileURLWithPath:path];att.isTemporaryFile=YES;return att;
    };
    NativeMirrorProbe *session=[NativeMirrorProbe alloc];session.pendingAttachmentList=NSMutableArray.new;session.unsyncedDrafts=NSMutableDictionary.new;
    session.targetBundleID=@"com.openai.codex";session.targetAppName=@"Codex";session.targetPID=123;
    InputMirrorAttachment *noTarget=temporary(@"no-target.txt");
    [session flushLocalEditsToTargetAndSend:YES forceKeystrokeEvents:NO triggerLocation:NSNotFound autoConfirmSelection:NO attachments:@[noTarget]];
    VERIFY(![NSFileManager.defaultManager fileExistsAtPath:noTarget.fileURL.path]);VERIFY(!session.syncAttachmentContext || session.syncAttachmentContext.cleaned);
    InputMirrorAttachment *pending=temporary(@"retained-pending.txt");[session.pendingAttachmentList addObject:pending];
    [session syncAndSend];VERIFY(session.pendingAttachments.count==1);VERIFY([NSFileManager.defaultManager fileExistsAtPath:pending.fileURL.path]);VERIFY(session.unsyncedDrafts.count==1);
    IMAttachmentReplayContext *borrowed=[session attachmentContextForAttachments:@[pending]];IMCleanupAttachmentReplay(borrowed);
    VERIFY([NSFileManager.defaultManager fileExistsAtPath:pending.fileURL.path]);
    [session.pendingAttachmentList removeAllObjects];IMCleanupAttachmentReplay([session attachmentContextForAttachments:@[pending]]);
    VERIFY([NSFileManager.defaultManager fileExistsAtPath:pending.fileURL.path]); // The saved draft still owns it.
    [session.unsyncedDrafts removeAllObjects];
    InputMirrorAttachment *persistent=temporary(@"persistent-history.txt");persistent.isTemporaryFile=NO;
    IMCleanupAttachmentReplay(IMPrepareAttachmentReplay(@[persistent]));VERIFY([NSFileManager.defaultManager fileExistsAtPath:persistent.fileURL.path]);
    InputMirrorAttachment *cancelled=temporary(@"session-cancel.txt");session.syncAttachmentContext=[session attachmentContextForAttachments:@[cancelled]];
    session.syncAttachmentContext=session.syncAttachmentContext ?: IMAttachmentReplayContext.new;session.syncAttachmentContext.phase=IMSyncFocusing;session.syncAttachmentContext.startedAt=NSProcessInfo.processInfo.systemUptime;
    [session cancelSyncSession];VERIFY(!session.syncInFlight);VERIFY(![NSFileManager.defaultManager fileExistsAtPath:cancelled.fileURL.path]);
    InputMirrorAttachment *timedOut=temporary(@"session-timeout.txt");session.syncAttachmentContext=[session attachmentContextForAttachments:@[timedOut]];
    session.syncAttachmentContext=session.syncAttachmentContext ?: IMAttachmentReplayContext.new;session.syncAttachmentContext.phase=IMSyncFocusing;session.syncAttachmentContext.startedAt=NSProcessInfo.processInfo.systemUptime-6;
    VERIFY(![session isSyncCurrentlyInFlight]);VERIFY(![NSFileManager.defaultManager fileExistsAtPath:timedOut.fileURL.path]);
    InputMirrorAttachment *stopped=temporary(@"session-stop.txt");session.syncAttachmentContext=[session attachmentContextForAttachments:@[stopped]];
    [session stopMonitoring];VERIFY(![NSFileManager.defaultManager fileExistsAtPath:stopped.fileURL.path]);
    InputMirrorAttachment *busyPending=temporary(@"busy-pending.txt");[session.pendingAttachmentList addObject:busyPending];
    session.previewMode=YES;session.targetElement=AXUIElementCreateApplication(123);session.syncAttachmentContext=session.syncAttachmentContext ?: IMAttachmentReplayContext.new;session.syncAttachmentContext.phase=IMSyncFocusing;session.syncAttachmentContext.startedAt=NSProcessInfo.processInfo.systemUptime;
    [session dismissTemporarily];VERIFY(session.pendingAttachments.count==1);VERIFY(session.unsyncedDrafts.count==1);VERIFY([NSFileManager.defaultManager fileExistsAtPath:busyPending.fileURL.path]);
    InputMirrorAttachment *rejected=temporary(@"rejected-detached.txt");
    [session flushLocalEditsToTargetAndSend:YES forceKeystrokeEvents:NO triggerLocation:NSNotFound autoConfirmSelection:NO attachments:@[rejected]];
    VERIFY(![NSFileManager.defaultManager fileExistsAtPath:rejected.fileURL.path]);VERIFY([NSFileManager.defaultManager fileExistsAtPath:busyPending.fileURL.path]);
    [session cancelSyncSession];[session clearTargetElement];[session clearDismissedElement];
    // A late old cleanup must not remove a temporary file now owned by the next accepted session.
    InputMirrorAttachment *shared=temporary(@"next-session.txt");
    IMAttachmentReplayContext *oldSession=[session attachmentContextForAttachments:@[shared]];
    IMAttachmentReplayContext *nextSession=[session attachmentContextForAttachments:@[shared]];session.syncAttachmentContext=nextSession;
    IMCleanupAttachmentReplay(oldSession);VERIFY([NSFileManager.defaultManager fileExistsAtPath:shared.fileURL.path]);VERIFY(!nextSession.cleaned);
    IMCleanupAttachmentReplay(nextSession);VERIFY(![NSFileManager.defaultManager fileExistsAtPath:shared.fileURL.path]);
    // No-attachment fallback still completes; no pasteboard binding is needed on this path.
    __block NSUInteger emptyCompletions=0;IMAttachmentReplayContext *empty=IMPrepareAttachmentReplay(@[]);
    IMReplayAttachmentsToPid(1,empty,^BOOL{return !empty.cleaned;},^{emptyCompletions++;});VERIFY(emptyCompletions==1);VERIFY(empty.cleaned);VERIFY(empty.pasteboard==nil);
    // A rejected attachment never reaches completion; another user copy aborts a later paste.
    NSPasteboard *attachmentBoard=NSPasteboard.pasteboardWithUniqueName;
    [attachmentBoard clearContents];[attachmentBoard setString:@"before attachments" forType:NSPasteboardTypeString];
    InputMirrorAttachment *invalidAttachment=InputMirrorAttachment.new;
    IMAttachmentReplayContext *invalidReplay=IMBeginAttachmentReplay(attachmentBoard,@[invalidAttachment]);
    __block NSUInteger attachmentFailures=0, attachmentCompletions=0;
    invalidReplay.onFailure=^(NSString *message) { attachmentFailures++; };
    IMReplayAttachmentsAtIndex(0,invalidReplay.attachments,0,invalidReplay,^BOOL{return YES;},^{attachmentCompletions++;});
    VERIFY(attachmentFailures==1 && attachmentCompletions==0 && invalidReplay.cleaned);
    VERIFY([[attachmentBoard stringForType:NSPasteboardTypeString] isEqualToString:@"before attachments"]);
    IMAttachmentReplayContext *interruptedReplay=IMBeginAttachmentReplay(attachmentBoard,@[invalidAttachment]);
    [attachmentBoard clearContents];[attachmentBoard setString:@"synthetic text" forType:NSPasteboardTypeString];
    interruptedReplay.lease.ownedChangeCount=attachmentBoard.changeCount;
    [attachmentBoard clearContents];[attachmentBoard setString:@"new copy before attachment" forType:NSPasteboardTypeString];
    interruptedReplay.onFailure=^(NSString *message) { attachmentFailures++; };
    IMReplayAttachmentsAtIndex(0,interruptedReplay.attachments,0,interruptedReplay,^BOOL{return YES;},^{attachmentCompletions++;});
    VERIFY(attachmentFailures==2 && attachmentCompletions==0 && interruptedReplay.cleaned);
    VERIFY([[attachmentBoard stringForType:NSPasteboardTypeString] isEqualToString:@"new copy before attachment"]);
    [attachmentBoard releaseGlobally];
    // G1: suppress only an unmodified physical Return autorepeat in the first 300ms.
    // These real NSEvent objects stay in memory and are never posted to the system.
    NSEvent *(^repeatKey)(CGKeyCode,NSEventModifierFlags,BOOL)=^NSEvent *(CGKeyCode code,NSEventModifierFlags modifiers,BOOL repeat) {
        NSString *characters=code==kVK_ANSI_A ? @"a" : code==kVK_Tab ? @"\t" : code==kVK_Delete ? @"\x7f" : @"\r";
        return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:modifiers timestamp:0
            windowNumber:0 context:nil characters:characters charactersIgnoringModifiers:characters isARepeat:repeat keyCode:code];
    };
    NSEvent *ordinaryReturn=repeatKey(kVK_Return,0,NO);
    NSEvent *repeatReturn=repeatKey(kVK_Return,0,YES);
    NSEvent *repeatKeypad=repeatKey(kVK_ANSI_KeypadEnter,0,YES);
    VERIFY(ordinaryReturn!=nil && repeatReturn.isARepeat && repeatKeypad.keyCode==kVK_ANSI_KeypadEnter);
    VERIFY(!IMShouldIgnoreSyncReturnRepeat(ordinaryReturn,0.10));
    VERIFY(IMShouldIgnoreSyncReturnRepeat(repeatReturn,0));
    VERIFY(IMShouldIgnoreSyncReturnRepeat(repeatReturn,0.299999));
    VERIFY(IMShouldIgnoreSyncReturnRepeat(repeatReturn,0.30));
    VERIFY(IMShouldIgnoreSyncReturnRepeat(repeatKeypad,0.20));
    VERIFY(!IMShouldIgnoreSyncReturnRepeat(repeatReturn,0.300001));
    VERIFY(!IMShouldIgnoreSyncReturnRepeat(repeatKeypad,0.31));
    VERIFY(!IMShouldIgnoreSyncReturnRepeat(repeatReturn,-0.000001));
    for (NSNumber *modifier in @[@(NSEventModifierFlagShift),@(NSEventModifierFlagCommand),@(NSEventModifierFlagOption),@(NSEventModifierFlagControl)])
        VERIFY(!IMShouldIgnoreSyncReturnRepeat(repeatKey(kVK_Return,modifier.unsignedIntegerValue,YES),0.10));
    for (NSNumber *code in @[@(kVK_ANSI_A),@(kVK_Tab),@(kVK_Delete)])
        VERIFY(!IMShouldIgnoreSyncReturnRepeat(repeatKey(code.unsignedShortValue,0,YES),0.10));
    // G3: only the agreed finite text equivalences are allowed. Significant format characters and body stay exact.
    NSArray<NSArray *> *equivalentText=@[
        @[@"中文 空格",@"中文\u00A0空格"], @[@"第一行\n第二行\n第三行",@"第一行\r\n第二行\r第三行"],
        @[@"正文",@"正\u200B文"], @[@"正文",@"\uFEFF正文"], @[@"正文",@"正文\n"],
        @[@"- 第一项\n  * 第二项\n+ 第三项",@"• 第一项\n  • 第二项\n• 第三项"]
    ];
    for (NSArray *pair in equivalentText) VERIFY(IMNormalizedSyncTextMatches(pair[0],pair[1],NSSet.set,@{}));
    NSArray<NSArray *> *differentText=@[
        @[@"👨‍💻",@"👨💻"], @[@"می\u200Cخواهم",@"میخواهم"], @[@"a\u2060b",@"ab"],
        @[@"✈\uFE0F",@"✈"], @[@"✈\uFE0E",@"✈"], @[@"a  b",@"a b"],
        @[@"a\u3000b",@"a b"], @[@"a\tb",@"a b"], @[@"a\uFEFFb",@"ab"],
        @[@"正文",@"前缀正文"], @[@"正文",@"正文后缀"], @[@"正文",@"正文\n\n"], @[@"正文",@"\n正文"],
        @[@"  - 列表",@" • 列表"], @[@"段内 - 文字",@"段内 • 文字"], @[@"- 甲",@"• 乙"]
    ];
    for (NSArray *pair in differentText) VERIFY(!IMNormalizedSyncTextMatches(pair[0],pair[1],NSSet.set,@{}));
    NSSet *normalizedTokens=[NSSet setWithObject:@"$prod-rd"];
    NSDictionary *normalizedAliases=@{@"$prod-rd":@[@"产品研发"]};
    VERIFY(IMNormalizedSyncTextMatches(@"用 $prod-rd 修复正文",@"用 产品研发\u00A0修复正文\n",normalizedTokens,normalizedAliases));
    VERIFY(IMNormalizedSyncTextMatches(@"用 $prod-rd 修复正文",@"用 \uFFFC 修复正文",normalizedTokens,normalizedAliases));
    VERIFY(!IMNormalizedSyncTextMatches(@"用 $prod-rd 修复正文",@"用 \uFFFC 改写正文",normalizedTokens,normalizedAliases));
    VERIFY(!IMNormalizedSyncTextMatches(@"用 $prod-rd 修复正文",@"用 \uFFFC 修复正文",NSSet.set,normalizedAliases));
    VERIFY(!IMNormalizedSyncTextMatches(@"正文",@"正\uFFFC文",normalizedTokens,normalizedAliases));
    // G2: only certifiably undispatched errors permit one Return fallback; ambiguous IPC errors cannot double-send.
    for (NSNumber *error in @[@(kAXErrorActionUnsupported),@(kAXErrorAttributeUnsupported),@(kAXErrorInvalidUIElement),@(kAXErrorAPIDisabled),@(kAXErrorNoValue),@(kAXErrorIllegalArgument)])
        VERIFY(IMAXSubmitResultForAXError(error.intValue)==IMAXSubmitNotDispatched);
    for (NSNumber *error in @[@(kAXErrorSuccess),@(kAXErrorCannotComplete),@(kAXErrorFailure),@(kAXErrorNotImplemented)])
        VERIFY(IMAXSubmitResultForAXError(error.intValue)==IMAXSubmitDispatched);
    VERIFY(IMAXSubmitUnavailable==IMAXSubmitNotDispatched && IMAXSubmitRequested==IMAXSubmitDispatched);
    VERIFY(IMAXSubmitButtonKindForMetadata(@"Send",@"",@"")==1);
    VERIFY(IMAXSubmitButtonKindForMetadata(@"发送消息",@"",@"")==1);
    VERIFY(IMAXSubmitButtonKindForMetadata(@"Queue",@"",@"")==2);
    VERIFY(IMAXSubmitButtonKindForMetadata(@"Steer",@"",@"")==3);
    VERIFY(IMAXSubmitButtonKindForMetadata(@"",@"composer-submit",@"")==1);
    VERIFY(IMAXSubmitButtonKindForMetadata(@"Stop",@"stop-button",@"")==0);
    VERIFY(IMAXSubmitButtonKindForMetadata(@"Stop",@"composer-submit",@"send-button")==0);
    VERIFY(IMAXSubmitButtonKindForMetadata(@"",@"voice-send",@"attachment")==0);
    VERIFY(IMAXPreferredSubmitButtonIndex(@[@2,@3])==0);
    VERIFY(IMAXPreferredSubmitButtonIndex(@[@3,@2])==1);
    VERIFY(IMAXPreferredSubmitButtonIndex(@[@2,@1,@3])==1);
    VERIFY(IMAXPreferredSubmitButtonIndex(@[@3])==0);
    VERIFY(IMAXPreferredSubmitButtonIndex(@[@1,@1])==NSNotFound);
    VERIFY(IMAXPreferredSubmitButtonIndex(@[@2,@2,@3])==NSNotFound);
    VERIFY(IMAXPreferredSubmitButtonIndex(@[@0,@0])==NSNotFound);
    // Public send entry: retain long Chinese/multiline/emoji drafts until delayed native readback succeeds.
    NSDictionary *chipAliases=@{@"$prod-rd":@[@"$prod-rd",@"产品研发",@"$产品研发"]};
    NSSet *chipTokens=[NSSet setWithObject:@"$prod-rd"];
    VERIFY(IMNativeChipTextMatches(@"用 $prod-rd 修复正文",@"用 产品研发 修复正文",chipTokens,chipAliases));
    VERIFY(IMNativeChipTextMatches(@"用 $prod-rd 修复正文",@"用 $产品研发 修复正文",chipTokens,chipAliases));
    VERIFY(!IMNativeChipTextMatches(@"用 $prod-rd 修复正文",@"用 产品研发 修改正文",chipTokens,chipAliases));
    VERIFY(!IMNativeChipTextMatches(@"用 $prod-rd 修复正文",@"用 其他技能 修复正文",chipTokens,chipAliases));
    VERIFY(!IMNativeChipTextMatches(@"用 $prod-rd 修复正文",@"用 修复正文",chipTokens,chipAliases));
    NativeChipInjectionProbe *chipSend=(id)InjectionFixtureForClass(NativeChipInjectionProbe.class,@"请使用 $prod-rd 帮我检查中文正文 🐱\n保留第二行");
    [chipSend.confirmedChipSet addObject:@"$prod-rd"];
    [chipSend.confirmedChipAliases addEntriesFromDictionary:chipAliases];
    [chipSend syncAndSend];VERIFY(SpinUntil(2.5,^BOOL{return !chipSend.syncInFlight;}));
    VERIFY(chipSend.boundChips==0 && chipSend.triggerTextEvents==0 && chipSend.pasteKeys==1 && chipSend.returnKeys==0);
    VERIFY(chipSend.sentRecords==1 && chipSend.submissionRequests==1 && chipSend.dispatchedPresses==1 && !chipSend.sentBeforeReadback);
    VERIFY([chipSend.nativeValue isEqualToString:@"请使用 $prod-rd 帮我检查中文正文 🐱\n保留第二行"]);
    VERIFY(chipSend.textView.string.length==0 && chipSend.unsyncedDrafts.count==0);
    VERIFY([BoardText(chipSend) isEqual:@""] && [chipSend hasRetainedUserClipboardToRestore]);
    VERIFY([chipSend restoreRetainedUserClipboard]);
    VERIFY([[chipSend.privateBoard stringForType:NSPasteboardTypeString] isEqualToString:@"original user clipboard"]);
    [chipSend.privateBoard releaseGlobally];
    NSString *longDraft=[@"请检查同步内容：中文与 emoji 🐱🚀\n第二行保留换行。\n" stringByPaddingToLength:4096 withString:@"长文本🌏\n" startingAtIndex:0];
    NativeInjectionProbe *successful=InjectionFixture(longDraft);successful.delayedPasteReads=2;
    [successful syncAndSend];
    VERIFY(successful.syncInFlight);VERIFY([successful.textView.string isEqualToString:longDraft]);VERIFY(successful.sentRecords==0);
    VERIFY(successful.unsyncedDrafts.count==1);VERIFY(!successful.explicitlyDismissedUntilUserAction);
    VERIFY(SpinUntil(1.5,^BOOL{return !successful.syncInFlight;}));
    VERIFY([successful.nativeValue isEqualToString:longDraft]);VERIFY(successful.pasteKeys==1);VERIFY(successful.selectionKeys==0 && successful.deleteKeys==0);
    VERIFY(successful.returnKeys==0 && successful.dispatchedPresses==1 && successful.sentRecords==1 && !successful.sentBeforeReadback);
    VERIFY(successful.textView.string.length==0 && successful.unsyncedDrafts.count==0 && successful.targetElement==NULL);
    VERIFY(successful.explicitlyDismissedUntilUserAction);
    VERIFY([BoardText(successful) isEqual:@""] && [successful hasRetainedUserClipboardToRestore]);
    VERIFY([successful restoreRetainedUserClipboard]);
    VERIFY([[successful.privateBoard stringForType:NSPasteboardTypeString] isEqualToString:@"original user clipboard"]);
    [successful.privateBoard releaseGlobally];
    NativeInjectionProbe *privateDiagnostic=InjectionFixture(@"synthetic-private-new-input");
    for (NSUInteger i=0;i<55;i++) [privateDiagnostic recordSyncDiagnostic:@"fixture-state" value:i];
    NSData *diagnosticJSON=[NSJSONSerialization dataWithJSONObject:privateDiagnostic.syncDiagnostics options:0 error:NULL];
    VERIFY([privateDiagnostic.syncDiagnostics[@"events"] count]==50);
    VERIFY([[[NSString alloc] initWithData:diagnosticJSON encoding:NSUTF8StringEncoding] rangeOfString:@"synthetic-private-new-input"].location==NSNotFound);
    [privateDiagnostic.privateBoard releaseGlobally];
    // Match NSTextView's aliased mutable getter and preserve a send snapshot across reset.
    NSString *customExpected=@"自定义接收器仍应收到原始中文全文 🐱\n第二行内容";
    NativeInjectionProbe *custom=InjectionFixture(customExpected);
    NSString *aliasedGetter=custom.textView.string;
    VERIFY([aliasedGetter isKindOfClass:NSMutableString.class] && aliasedGetter==custom.textView.string);
    __block NSString *customDelivered=nil;__block BOOL customShouldSend=NO;__block NSUInteger customCalls=0;
    custom.onSyncBack=^(NSString *text, BOOL shouldSend) {
        customCalls++;customDelivered=[text copy];customShouldSend=shouldSend;
    };
    [custom syncAndSend];
    VERIFY(customCalls==1 && customShouldSend && [customDelivered isEqualToString:customExpected]);
    VERIFY(custom.textView.string.length==0 && aliasedGetter.length==0 && [customExpected hasPrefix:@"自定义接收器"]);
    VERIFY(custom.unsyncedDrafts.count==0 && custom.targetElement==NULL && custom.sentRecords==1);
    VERIFY(custom.allKeys==0 && custom.textEvents==0);
    [custom.privateBoard releaseGlobally];
    // A direct AX write uses the same verified commit path without touching the pasteboard.
    NativeInjectionProbe *direct=InjectionFixture(@"AX 写入成功");direct.acceptsAXWrite=YES;
    NSInteger directClipboardCount=direct.privateBoard.changeCount;[direct syncAndSend];
    VERIFY(SpinUntil(1,^BOOL{return !direct.syncInFlight;}));VERIFY(direct.returnKeys==0 && direct.dispatchedPresses==1 && direct.sentRecords==1);
    VERIFY(direct.pasteKeys==0 && direct.selectionKeys==0 && direct.privateBoard.changeCount==directClipboardCount);
    [direct.privateBoard releaseGlobally];
    VERIFY(IMSubmissionValueWasConsumed(@"test",@"",kAXErrorSuccess,@0,kAXErrorSuccess,nil,YES));
    VERIFY(IMSubmissionValueWasConsumed(@"给我看看效果",@"\n",kAXErrorSuccess,@1,kAXErrorSuccess,nil,YES));
    VERIFY(IMSubmissionValueWasConsumed(@"test",@"",kAXErrorSuccess,nil,kAXErrorAttributeUnsupported,nil,YES));
    VERIFY(IMSubmissionValueWasConsumed(@"test",@"输入消息",kAXErrorSuccess,nil,kAXErrorNoValue,@"输入消息",YES));
    VERIFY(!IMSubmissionValueWasConsumed(@"输入消息",@"输入消息",kAXErrorSuccess,nil,kAXErrorNoValue,@"输入消息",YES));
    VERIFY(!IMSubmissionValueWasConsumed(@"test",@"",kAXErrorSuccess,@2,kAXErrorSuccess,nil,YES));
    VERIFY(!IMSubmissionValueWasConsumed(@"test",nil,kAXErrorCannotComplete,@0,kAXErrorSuccess,nil,YES));
    VERIFY(!IMSubmissionValueWasConsumed(@"test",nil,kAXErrorNoValue,nil,kAXErrorAttributeUnsupported,nil,YES));
    VERIFY(!IMSubmissionValueWasConsumed(@"",@"",kAXErrorSuccess,@0,kAXErrorSuccess,nil,YES));
    VERIFY(IMSubmissionValueWasConsumed(@"给我看看效果",@"\n",kAXErrorSuccess,@0,kAXErrorSuccess,nil,YES));
    VERIFY(IMSubmissionValueWasConsumed(@"给我看看效果",@"\n",kAXErrorSuccess,nil,kAXErrorAttributeUnsupported,nil,YES));
    VERIFY(!IMSubmissionValueWasConsumed(@"给我看看效果",@"\n",kAXErrorSuccess,@2,kAXErrorSuccess,nil,YES));
    VERIFY(!IMSubmissionValueWasConsumed(@"给我看看效果",@"\n",kAXErrorSuccess,nil,kAXErrorCannotComplete,nil,YES));
    VERIFY(!IMSubmissionValueWasConsumed(@"给我看看效果",@"\n",kAXErrorCannotComplete,@1,kAXErrorSuccess,nil,YES));
    VERIFY(!IMSubmissionValueWasConsumed(@"给我看看效果",@"\n",kAXErrorSuccess,@1,kAXErrorSuccess,nil,NO));
    VERIFY(!IMSubmissionValueWasConsumed(@"给我看看效果",@"给我看看效果\n",kAXErrorSuccess,@7,kAXErrorSuccess,nil,YES));
    VERIFY(!IMSubmissionValueWasConsumed(@"给我看看效果",@"\uFFFC",kAXErrorSuccess,@1,kAXErrorSuccess,nil,YES));
    VERIFY(!IMSubmissionValueWasConsumed(@"给我看看效果",@"\n\n",kAXErrorSuccess,@2,kAXErrorSuccess,nil,YES));
    VERIFY(!IMSubmissionValueWasConsumed(@"",@"\n",kAXErrorSuccess,@1,kAXErrorSuccess,nil,YES));
    // Run the real production resolver/AX content policy and public send/late-ack lifecycle.
    for(NSString *scope in @[@"v2|strong|com.openai.codex|thread:ack",@"v2|medium|com.openai.codex|pid:999999|title:Example"]){
        for(NSUInteger mode=0;mode<6;mode++){
            NativeAcknowledgementProbe *p=AcknowledgementFixture(scope);
            p.onDispatch=^(NativeAcknowledgementProbe *x){SetAcknowledgementTarget(x,YES,mode<4 ? @"editor" : mode==4 ? @"stop" : @"web",mode==0 ? @"" : @"\n",mode==1 ? nil : mode==2 ? @0 : mode==0 ? @0 : @1);};
            [p syncAndSend];VERIFY(SpinUntil(2,^BOOL{return !p.syncInFlight;}));
            VERIFY(p.sentRecords==1 && p.textView.string.length==0 && p.unsyncedDrafts.count==0);
            VERIFY(p.submissionRequests==1 && p.dispatchedPresses==1 && p.returnKeys==0);
            VERIFY([p.reader.observedWorkspace isEqual:p.cachedWorkspaceRoot]);
            [p.privateBoard releaseGlobally];
        }
    }
    for(NSString *focus in @[@"stop",@"web",@"none"]){
        NativeAcknowledgementProbe *p=AcknowledgementFixture(@"v2|strong|com.openai.codex|thread:focus");
        p.onDispatch=^(NativeAcknowledgementProbe *x){SetAcknowledgementTarget(x,NO,focus,@"\n",@1);};
        [p syncAndSend];VERIFY(SpinUntil(2,^BOOL{return !p.syncInFlight;}));
        VERIFY(p.sentRecords==1 && !p.textView.string.length && p.submissionRequests==1 && !p.returnKeys);
        [p.privateBoard releaseGlobally];
    }
    for(NSString *focus in @[@"stop",@"web"]){
        NativeAcknowledgementProbe *p=AcknowledgementFixture(@"v2|weak|com.openai.codex|pid:999999");
        p.onDispatch=^(NativeAcknowledgementProbe *x){SetAcknowledgementTarget(x,NO,focus,@"\n",@1);[x.reader node:(__bridge id)x.targetElement][@"context"]=@"v2|strong|com.openai.codex|thread:newly-created";};
        [p syncAndSend];VERIFY(SpinUntil(2,^BOOL{return !p.syncInFlight;}));
        VERIFY(p.sentRecords==1 && !p.textView.string.length && p.submissionRequests==1 && !p.returnKeys);
        [p.privateBoard releaseGlobally];
    }
    for(NSUInteger lateMode=0;lateMode<3;lateMode++){
        NativeAcknowledgementProbe *p=AcknowledgementFixture(@"v2|strong|com.openai.codex|thread:late");
        [p syncAndSend];VERIFY(SpinUntil(3,^BOOL{return !p.syncInFlight;}));
        VERIFY(p.sentRecords==0 && p.textView.string.length && [p pendingSubmissionForCurrentPayload]);
        SetAcknowledgementTarget(p,YES,@"web",@"\n",@1);
        [p.confirmedChipSet addObject:@"$isolated-skill"];p.confirmedChipAliases[@"$isolated-skill"]=@[@"Isolated skill"];
        if(lateMode==0){p.enabled=YES;[p pollFocusedInput];}
        else if(lateMode==1)[p syncAndSend];
        else {
            p.targetPID=0;p.targetWindow=nil;
            BOOL closed=[p reconcileScopedFocusText:@"\n" selection:NSMakeRange(0,0) bundleID:@"com.openai.codex" appName:@"Codex"
                pid:999999 appIcon:nil contextKey:@"v2|strong|com.openai.codex|thread:late"];
            VERIFY(closed);
        }
        if (p.sentRecords!=1 || p.textView.string.length || p.unsyncedDrafts.count) fprintf(stderr,"late mode=%lu sent=%lu text=%lu drafts=%lu\n",(unsigned long)lateMode,(unsigned long)p.sentRecords,(unsigned long)p.textView.string.length,(unsigned long)p.unsyncedDrafts.count);
        VERIFY(p.sentRecords==1 && !p.textView.string.length && !p.unsyncedDrafts.count);
        VERIFY(!p.confirmedChipSet.count && !p.confirmedChipAliases.count);
        VERIFY(p.submissionRequests==1 && p.dispatchedPresses==1 && !p.returnKeys);
        [p.privateBoard releaseGlobally];
    }
    for(NSUInteger failure=0;failure<17;failure++){
        NSString *scope=failure<2 ? @"v2|weak|com.openai.codex|pid:999999" : @"v2|strong|com.openai.codex|thread:preserve";
        NativeAcknowledgementProbe *p=AcknowledgementFixture(scope);
        p.onDispatch=^(NativeAcknowledgementProbe *x){
            BOOL remount=failure==0 || failure==4;
            SetAcknowledgementTarget(x,remount,failure==4 ? @"web" : @"editor",@"",@0);
            id current=remount ? @"replacement-editor" : (__bridge id)x.targetElement;
            NSMutableDictionary *node=[x.reader node:current];
            if(failure==1)x.weakScopeContinuity=NO;
            if(failure==2)node[@"context"]=@"v2|strong|com.openai.codex|thread:other";
            if(failure==3)x.focusedWindow=@"different-window";
            if(failure==4 || failure==5){
                [x.reader setNode:@{@"AXRole":@"AXTextField",@"AXSubrole":@"AXSearchField",@"editable":@YES,@"window":x.targetWindow,@"context":scope,@"AXValue":@"",@"AXNumberOfCharacters":@0} element:@"search-editor"];
                [x.reader node:@"composer-group"][@"AXChildren"]=@[current,@"search-editor"];
                if(failure==5)x.reader.focus=@"search-editor";
            }
            if(failure==6)x.nativeInputChanged=YES;
            if(failure>=7 && failure<=9)node[@"AXValueError"]=@(failure==7 ? kAXErrorInvalidUIElement : failure==8 ? kAXErrorCannotComplete : kAXErrorAPIDisabled);
            if(failure==10)node[@"AXValue"]=@"\uFFFC";
            if(failure==11 || failure==12){
                [x.reader setNode:@{@"AXRole":failure==11 ? @"AXList" : @"AXButton",@"AXValue":@"residual content"} element:@"residual-child"];
                node[@"AXChildren"]=@[@"residual-child"];
            }
            if(failure==13)node[@"AXNumberOfCharacters"]=@2;
            if(failure==14){node[@"AXValue"]=x.textView.string;node[@"AXNumberOfCharacters"]=@(x.textView.string.length);}
            if(failure==15)node[@"AXChildrenError"]=@(kAXErrorCannotComplete);
            if(failure==16){[x.reader setNode:@{@"AXRole":@"AXStaticText",@"AXValue":@"residual text despite count=0"} element:@"residual-text"];node[@"AXChildren"]=@[@"residual-text"];}
        };
        VERIFY([p requestSyncSubmission:p.targetElement pid:p.targetPID window:p.targetWindow]==IMAXSubmitDispatched);
        VERIFY(![p syncSubmissionWasConsumed:p.targetElement pid:p.targetPID window:p.targetWindow]);
        [p syncAndSend];[p syncAndSend];
        VERIFY(!p.sentRecords && p.textView.string.length && p.unsyncedDrafts.count==1);
        VERIFY(p.submissionRequests==1 && p.dispatchedPresses==1 && !p.returnKeys);
        [p.privateBoard releaseGlobally];
    }

    // R4: failures at every AX boundary must remain failures, even if a value is also returned.
    VERIFY(IMAxErrorIsAllowedMissing(kAXErrorSuccess) && IMAxErrorIsAllowedMissing(kAXErrorNoValue) && IMAxErrorIsAllowedMissing(kAXErrorAttributeUnsupported));
    VERIFY(!IMAxErrorIsAllowedMissing(kAXErrorCannotComplete) && !IMAxErrorIsAllowedMissing(kAXErrorAPIDisabled) && !IMAxErrorIsAllowedMissing(kAXErrorInvalidUIElement));
    NSArray *failureLayers=@[@"focus",@"original-window",@"original-editable",@"focused-window",@"focused-editable",@"context",@"text",@"role",@"subrole",@"identifier",@"placeholder",@"parent",@"scan-children",@"nil-text",@"role-search",@"candidate-window",@"scan-editable",@"candidate-context"];
    for(NSString *scope in @[@"v2|strong|com.openai.codex|thread:error",@"v2|medium|com.openai.codex|pid:999999|title:Error"]){
        for(NSString *layer in failureLayers){
            for(NSNumber *fault in @[@(kAXErrorCannotComplete),@(kAXErrorAPIDisabled)]){
                NativeAcknowledgementProbe *p=AcknowledgementFixture(scope);
                p.onDispatch=^(NativeAcknowledgementProbe *x){
                    BOOL remount=[@[@"original-window",@"original-editable",@"subrole",@"identifier",@"scan-children",@"role-search",@"candidate-window",@"scan-editable",@"candidate-context"] containsObject:layer];
                    SetAcknowledgementTarget(x,remount,[@[@"scan-children",@"candidate-window",@"scan-editable",@"candidate-context"] containsObject:layer] ? @"web" : [layer isEqual:@"parent"] ? @"stop" : @"editor",@"",@0);
                    id original=(__bridge id)x.targetElement,current=remount ? @"replacement-editor" : original;
                    NSMutableDictionary *node=[x.reader node:current];
                    if([layer isEqual:@"focus"]){x.reader.focus=nil;x.reader.focusError=fault.intValue;}
                    if([layer isEqual:@"original-window"])[x.reader node:original][@"windowError"]=fault;
                    if([layer isEqual:@"original-editable"]){[x.reader node:original][@"window"]=x.targetWindow;[x.reader node:original][@"editableError"]=fault;}
                    if([layer isEqual:@"focused-window"])node[@"windowError"]=fault;
                    if([layer isEqual:@"focused-editable"])node[@"editableError"]=fault;
                    if([layer isEqual:@"context"])node[@"contextError"]=fault;
                    if([layer isEqual:@"text"]){node[@"readback"]=@"";node[@"textError"]=fault;}
                    if([layer isEqual:@"role"])node[@"AXRoleError"]=fault;
                    if([layer isEqual:@"subrole"])node[@"AXSubroleError"]=fault;
                    if([layer isEqual:@"identifier"])node[@"AXIdentifierError"]=fault;
                    if([layer isEqual:@"placeholder"])node[@"AXPlaceholderValueError"]=fault;
                    if([layer isEqual:@"parent"])[x.reader node:@"stop-button"][@"AXParentError"]=fault;
                    if([layer isEqual:@"scan-children"])[x.reader node:x.targetWindow][@"AXChildrenError"]=fault;
                    if([layer isEqual:@"nil-text"])node[@"nilText"]=@YES;
                    if([layer isEqual:@"role-search"])node[@"AXRole"]=@"AXSearchField";
                    if([layer isEqual:@"candidate-window"])node[@"windowError"]=fault;
                    if([layer isEqual:@"scan-editable"])node[@"editableError"]=fault;
                    if([layer isEqual:@"candidate-context"])node[@"contextError"]=fault;
                };
                VERIFY([p requestSyncSubmission:p.targetElement pid:p.targetPID window:p.targetWindow]==IMAXSubmitDispatched);
                VERIFY(![p syncSubmissionWasConsumed:p.targetElement pid:p.targetPID window:p.targetWindow]);
                [p syncAndSend];[p syncAndSend];
                VERIFY(!p.sentRecords && p.textView.string.length && p.unsyncedDrafts.count==1);
                VERIFY(p.submissionRequests==1 && p.dispatchedPresses==1 && p.returnKeys==0);
                [p.privateBoard releaseGlobally];
            }
        }
    }
    printf("R4 production acknowledgement: focus/window/editability/context/text/role/subrole/identifier/placeholder/parent/children errors and nil text preserve drafts; zero repeated dispatch.\n");
    // Q2: an explicitly focused same-scope replacement may coexist with a search box;
    // a non-editor focus requires exactly one editable candidate throughout the bounded scan.
    for(NSUInteger mode=0;mode<4;mode++){
        NativeAcknowledgementProbe *p=AcknowledgementFixture(@"v2|strong|com.openai.codex|thread:multiple");
        p.onDispatch=^(NativeAcknowledgementProbe *x){
            SetAcknowledgementTarget(x,YES,mode<2 ? @"editor" : mode==2 ? @"web" : @"stop",@"",@0);
            [x.reader node:(__bridge id)x.targetElement][@"windowError"]=@(kAXErrorInvalidUIElement);
            [x.reader setNode:@{@"AXRole":@"AXTextField",@"AXSubrole":mode==3 ? @"AXTextField" : @"AXSearchField",@"window":x.targetWindow,@"editable":@YES,
                @"context":x.targetDraftContextKey,@"AXValue":@"",@"AXNumberOfCharacters":@0} element:@"second-editor"];
            [x.reader node:@"composer-group"][@"AXChildren"]=@[@"replacement-editor",@"second-editor"];
            if(mode==1)x.reader.focus=@"second-editor";
        };
        VERIFY([p requestSyncSubmission:p.targetElement pid:p.targetPID window:p.targetWindow]==IMAXSubmitDispatched);
        [p syncAndSend];[p syncAndSend];
        VERIFY(mode==0 ? p.sentRecords==1 && !p.textView.string.length && !p.unsyncedDrafts.count : !p.sentRecords && p.textView.string.length && p.unsyncedDrafts.count==1);
        VERIFY(p.submissionRequests==1 && p.returnKeys==0);
        [p.privateBoard releaseGlobally];
    }
    for(NSNumber *missing in @[@(kAXErrorSuccess),@(kAXErrorNoValue),@(kAXErrorAttributeUnsupported)]){
        NativeAcknowledgementProbe *p=AcknowledgementFixture(@"v2|strong|com.openai.codex|thread:missing-focus");
        p.onDispatch=^(NativeAcknowledgementProbe *x){SetAcknowledgementTarget(x,NO,@"none",@"",@0);x.reader.focusError=missing.intValue;};
        VERIFY([p requestSyncSubmission:p.targetElement pid:p.targetPID window:p.targetWindow]==IMAXSubmitDispatched);
        [p syncAndSend];VERIFY(p.sentRecords==1 && !p.textView.string.length && p.submissionRequests==1 && !p.returnKeys);
        [p.privateBoard releaseGlobally];
    }
    NativeAcknowledgementProbe *uncleared=AcknowledgementFixture(@"v2|strong|com.openai.codex|thread:uncleared");
    uncleared.onDispatch=^(NativeAcknowledgementProbe *x){
        SetAcknowledgementTarget(x,NO,@"editor",x.textView.string,@(x.textView.string.length));
        [x.reader setNode:@{@"AXRole":@"AXTextField",@"AXSubrole":@"AXSearchField",@"window":x.targetWindow,@"editable":@YES,
            @"context":x.targetDraftContextKey,@"AXValue":@"",@"AXNumberOfCharacters":@0} element:@"empty-search"];
        x.reader.focus=@"empty-search";
    };
    VERIFY([uncleared requestSyncSubmission:uncleared.targetElement pid:uncleared.targetPID window:uncleared.targetWindow]==IMAXSubmitDispatched);
    [uncleared syncAndSend];VERIFY(!uncleared.sentRecords && uncleared.textView.string.length && uncleared.submissionRequests==1 && !uncleared.returnKeys);
    [uncleared.privateBoard releaseGlobally];
    NativeAcknowledgementProbe *attachmentsOnly=AcknowledgementFixture(@"v2|strong|com.openai.codex|thread:attachments");
    attachmentsOnly.textView.string=@"";
    InputMirrorAttachment *onlyAttachment=InputMirrorAttachment.new;onlyAttachment.displayName=@"isolated-attachment.txt";
    [attachmentsOnly.pendingAttachmentList addObject:onlyAttachment];
    attachmentsOnly.onDispatch=^(NativeAcknowledgementProbe *x){SetAcknowledgementTarget(x,NO,@"editor",@"",@0);};
    VERIFY([attachmentsOnly requestSyncSubmission:attachmentsOnly.targetElement pid:attachmentsOnly.targetPID window:attachmentsOnly.targetWindow]==IMAXSubmitDispatched);
    [attachmentsOnly syncAndSend];[attachmentsOnly syncAndSend];
    VERIFY(!attachmentsOnly.sentRecords && attachmentsOnly.pendingAttachmentList.count==1 && attachmentsOnly.unsyncedDrafts.count==1 && attachmentsOnly.submissionRequests==1 && !attachmentsOnly.returnKeys);
    [attachmentsOnly.privateBoard releaseGlobally];
    printf("R4 boundary regressions: focused replacement plus search accepted; non-editor focus with multiple editors, uncleared original plus search, and attachment-only payload retained.\n");
    // Exercise the default reader's composition against raw AX attributes, not precomputed keys/text.
    FixtureRawSubmissionReader *raw=FixtureRawSubmissionReader.new;
    raw.codexComposer = YES;
    NSString *rawInput=@"raw-input",*rawWindow=@"raw-window",*rawWeb=@"raw-web";
    [raw setNode:@{@"AXRole":@"AXTextArea",@"AXWindow":rawWindow,@"AXParent":rawWeb,@"AXValue":@"",@"AXNumberOfCharacters":@0,@"AXChildren":@[]} element:rawInput];
    [raw setNode:@{@"AXRole":@"AXWindow",@"AXTitle":@"ExampleWorkspace",@"AXDocument":@""} element:rawWindow];
    [raw setNode:@{@"AXRole":@"AXWebArea",@"AXWindow":rawWindow,@"AXParent":rawWindow,@"AXTitle":@"ExampleWorkspace",@"AXURL":@""} element:rawWeb];
    AXError rawError=kAXErrorSuccess;
    VERIFY([[raw windowForElement:rawInput error:&rawError] isEqual:rawWindow] && rawError==kAXErrorSuccess);
    VERIFY([raw isEditable:rawInput error:&rawError] && rawError==kAXErrorSuccess);
    NSString *workspace=@"/isolated/ExampleWorkspace";
    NSString *weakKey=[raw contextForElement:rawInput pid:999999 workspace:workspace error:&rawError];
    VERIFY([weakKey isEqual:@"v2|weak|unknown-app|pid:999999"] && rawError==kAXErrorSuccess);
    [raw node:rawWeb][@"AXTitle"]=@"Specific task";
    VERIFY([[raw contextForElement:rawInput pid:999999 workspace:workspace error:&rawError] isEqual:@"v2|medium|unknown-app|pid:999999|title:Specific task"] && rawError==kAXErrorSuccess);
    [raw node:rawWeb][@"AXTitle"]=@"ExampleWorkspace";
    [raw node:rawWeb][@"AXURL"]=@"https://example.invalid/thread/isolated-id";
    VERIFY(IMDraftScopeStrengthForKey([raw contextForElement:rawInput pid:999999 workspace:workspace error:&rawError])==IMDraftScopeStrong && rawError==kAXErrorSuccess);
    [raw node:rawWeb][@"AXURL"]=[NSURL URLWithString:@"https://example.invalid/thread/isolated-id"];
    VERIFY(IMDraftScopeStrengthForKey([raw contextForElement:rawInput pid:999999 workspace:workspace error:&rawError])==IMDraftScopeStrong && rawError==kAXErrorSuccess);
    [[raw node:rawWeb] removeObjectForKey:@"AXURL"];
    [raw node:rawWindow][@"AXDocument"]=[NSURL URLWithString:@"https://example.invalid/thread/document-id"];
    VERIFY(IMDraftScopeStrengthForKey([raw contextForElement:rawInput pid:999999 workspace:workspace error:&rawError])==IMDraftScopeStrong && rawError==kAXErrorSuccess);
    [raw node:rawWindow][@"AXDocument"]=@"";[raw node:rawWeb][@"AXURL"]=@"https://example.invalid/thread/isolated-id";
    VERIFY([[raw textForElement:rawInput error:&rawError] isEqual:@""] && rawError==kAXErrorSuccess);
    [raw node:rawInput][@"AXNumberOfCharacters"]=@2;
    VERIFY(![raw textForElement:rawInput error:&rawError] && rawError==kAXErrorSuccess);
    [raw node:rawInput][@"AXNumberOfCharacters"]=@1;[raw node:rawInput][@"AXValue"]=@"\n";
    VERIFY([[raw textForElement:rawInput error:&rawError] isEqual:@"\n"] && rawError==kAXErrorSuccess);
    [raw node:rawInput][@"AXNumberOfCharacters"]=@0;[raw node:rawInput][@"AXValue"]=@"";
    for(NSString *attribute in @[@"AXRole",@"AXWindow",@"AXEditable",@"AXTitle",@"AXURL",@"AXValue",@"AXChildren",@"AXPlaceholderValue"]){
        id node=([@[@"AXTitle",@"AXURL"] containsObject:attribute]) ? rawWeb : rawInput;
        NSString *errorKey=[attribute stringByAppendingString:@"Error"];
        [raw node:node][errorKey]=@(kAXErrorCannotComplete);
        if([attribute isEqual:@"AXWindow"]){VERIFY(![raw windowForElement:rawInput error:&rawError] && rawError==kAXErrorCannotComplete);}
        else if([attribute isEqual:@"AXEditable"]){VERIFY(![raw isEditable:rawInput error:&rawError] && rawError==kAXErrorCannotComplete);}
        else if([@[@"AXTitle",@"AXURL"] containsObject:attribute]){VERIFY(![raw contextForElement:rawInput pid:999999 workspace:workspace error:&rawError] && rawError==kAXErrorCannotComplete);}
        else {VERIFY(![raw textForElement:rawInput error:&rawError] && rawError==kAXErrorCannotComplete);}
        [[raw node:node] removeObjectForKey:errorKey];
    }
    raw.focusError=kAXErrorCannotComplete;
    VERIFY(![raw focusedElementForPID:999999 error:&rawError] && rawError==kAXErrorCannotComplete);
    printf("R4 default AX reader: raw attribute failures propagate; actual context derivation excludes workspace-equal titles and preserves explicit thread routes.\n");

    // R5 search semantics: exercise public acknowledgement in both remount routes.
    VERIFY(IMIsKnownComposerPlaceholder(@" Plan, search, build anything... "));
    VERIFY(IMIsKnownComposerPlaceholder(@"Ask Codex anything"));
    VERIFY(!IMIsKnownComposerPlaceholder(@"Search threads"));
    VERIFY(!InputMirrorIsPlaceholderText(@"Plan, search, build anything", nil, nil, nil, NSMakeRange(7,0)));
    VERIFY(InputMirrorIsPlaceholderText(@"Plan, search, build anything", nil, nil, nil, NSMakeRange(0,0)));
    VERIFY(InputMirrorIsPlaceholderText(@"custom placeholder", @"custom placeholder", nil, nil, NSMakeRange(7,0)));
    for (NSString *scope in @[@"v2|strong|com.openai.codex|thread:r5-search", @"v2|medium|com.openai.codex|pid:999999|title:R5"]) {
        for (NSString *field in @[@"AXPlaceholderValue", @"AXDescription", @"AXTitle", @"AXRoleDescription"]) {
            NSArray *hints = [field isEqual:@"AXRoleDescription"] ? @[@"search text field", @"搜索文本框", @"查找框"] :
                @[@"Search", @" Search... ", @"Search threads", @"搜索会话", @"Find in page", @"Filter chats", @"查找...", @"筛选项目"];
            for (NSString *hint in hints) {
                for (NSString *focus in @[@"editor", @"web"]) {
                    NativeAcknowledgementProbe *p = AcknowledgementFixture(scope);
                    p.onDispatch = ^(NativeAcknowledgementProbe *x) {
                        SetAcknowledgementTarget(x, YES, focus, @"", @0);
                        [x.reader node:(__bridge id)x.targetElement][@"windowError"] = @(kAXErrorInvalidUIElement);
                        NSMutableDictionary *node = [x.reader node:@"replacement-editor"];
                        node[@"AXRole"] = @"AXTextField";
                        node[field] = hint;
                    };
                    VERIFY([p requestSyncSubmission:p.targetElement pid:p.targetPID window:p.targetWindow] == IMAXSubmitDispatched);
                    [p syncAndSend];
                    [p syncAndSend];
                    VERIFY(!p.sentRecords && p.textView.string.length && p.unsyncedDrafts.count == 1);
                    VERIFY(p.submissionRequests == 1 && p.returnKeys == 0);
                    [p.privateBoard releaseGlobally];
                }
            }
        }
    }
    for (NSString *hint in @[@"Plan, search, build anything", @"Ask Codex anything", @"Message Claude", @"输入消息", @"请输入消息", @"Ask to search the project"]) {
        for (NSString *focus in @[@"editor", @"web"]) {
            NativeAcknowledgementProbe *p = AcknowledgementFixture(@"v2|strong|com.openai.codex|thread:r5-composer");
            p.onDispatch = ^(NativeAcknowledgementProbe *x) {
                SetAcknowledgementTarget(x, YES, focus, @"", @0);
                [x.reader node:(__bridge id)x.targetElement][@"windowError"] = @(kAXErrorInvalidUIElement);
                [x.reader node:@"replacement-editor"][@"AXPlaceholderValue"] = hint;
                if ([focus isEqual:@"editor"]) {
                    [x.reader setNode:@{@"AXRole":@"AXTextField", @"AXSubrole":@"AXSearchField", @"editable":@YES, @"window":x.targetWindow} element:@"side-search"];
                    [x.reader node:@"composer-group"][@"AXChildren"] = @[@"replacement-editor", @"side-search"];
                }
            };
            VERIFY([p requestSyncSubmission:p.targetElement pid:p.targetPID window:p.targetWindow] == IMAXSubmitDispatched);
            [p syncAndSend];
            VERIFY(p.sentRecords == 1 && !p.textView.string.length && !p.unsyncedDrafts.count);
            VERIFY(p.submissionRequests == 1 && p.returnKeys == 0);
            [p.privateBoard releaseGlobally];
        }
    }
    for (NSString *field in @[@"AXRoleDescription", @"AXPlaceholderValue", @"AXDescription", @"AXTitle"]) {
        for (NSNumber *error in @[@(kAXErrorCannotComplete), @(kAXErrorAPIDisabled)]) {
            for (NSUInteger mode = 0; mode < 4; mode++) {
                NativeAcknowledgementProbe *p = AcknowledgementFixture(@"v2|strong|com.openai.codex|thread:r5-io");
                p.onDispatch = ^(NativeAcknowledgementProbe *x) {
                    SetAcknowledgementTarget(x, YES, mode == 0 ? @"editor" : @"web", @"", @0);
                    [x.reader node:(__bridge id)x.targetElement][@"windowError"] = @(kAXErrorInvalidUIElement);
                    [x.reader node:@"replacement-editor"][@"AXPlaceholderValue"] = @"Plan, search, build anything";
                    NSString *node = @"replacement-editor";
                    if (mode >= 2) {
                        node = @"sibling-editor";
                        [x.reader setNode:@{@"AXRole":@"AXTextField", @"editable":@YES, @"window":x.targetWindow} element:node];
                        [x.reader node:@"composer-group"][@"AXChildren"] = mode == 2 ? @[@"replacement-editor", node] : @[node, @"replacement-editor"];
                    }
                    [x.reader node:node][[field stringByAppendingString:@"Error"]] = error;
                };
                VERIFY([p requestSyncSubmission:p.targetElement pid:p.targetPID window:p.targetWindow] == IMAXSubmitDispatched);
                [p syncAndSend];
                [p syncAndSend];
                VERIFY(!p.sentRecords && p.textView.string.length && p.unsyncedDrafts.count == 1);
                VERIFY(p.submissionRequests == 1 && p.returnKeys == 0);
                [p.privateBoard releaseGlobally];
            }
        }
    }
    printf("R5 search: constrained role/placeholder/description/title cases preserve drafts; normal composer hints pass; own/sibling IO errors abort both remount routes.\n");
    for (NSString *focus in @[@"editor", @"web"]) {
        NSString *scope = @"v2|strong|com.openai.codex|thread:r5-parked";
        NativeStoredAcknowledgementProbe *p = StoredAcknowledgementFixture(scope, [root stringByAppendingPathComponent:[focus stringByAppendingString:@"-parked.json"]]);
        p.onDispatch = ^(NativeAcknowledgementProbe *x) {
            SetAcknowledgementTarget(x, YES, focus, @"", @0);
            [x.reader node:(__bridge id)x.targetElement][@"windowError"] = @(kAXErrorInvalidUIElement);
            [x.reader node:@"replacement-editor"][@"AXPlaceholderValue"] = @"Search";
        };
        [p syncAndSend];
        VERIFY(SpinUntil(3, ^BOOL { return !p.syncInFlight; }));
        VERIFY(p.syncAttachmentContext.phase == IMSyncParkedUnconfirmed && !p.hasLocalEditsPendingSync && p.hasUnsyncedEdits);
        VERIFY(p.historyEntries.count == 1 && !p.historyEntries.firstObject.wasSent && !p.historyEntries.firstObject.manualRecoveryOnly);
        NSUInteger writes = p.flushRequests;
        NSUInteger pastes = p.pasteKeys;
        p.previewMode = YES; // No actual app activation on the close compatibility path.
        [p dismissTemporarily];
        [p windowDidResignKey:[NSNotification notificationWithName:NSWindowDidResignKeyNotification object:nil]];
        [p syncAndSend];
        SpinFor(.05);
        VERIFY(p.flushRequests == writes && !p.resignWrites && p.pasteKeys == pastes);
        VERIFY(p.submissionRequests == 1 && !p.returnKeys && p.unsyncedDrafts.count == 1);
        VERIFY(!p.historyEntries.firstObject.wasSent && !p.historyEntries.firstObject.manualRecoveryOnly);
        [p.privateBoard releaseGlobally];
    }
    for (NSUInteger mode = 0; mode < 3; mode++) {
        NSString *scope = @"v2|strong|com.openai.codex|thread:r5-history";
        NSString *path = [root stringByAppendingPathComponent:[NSString stringWithFormat:@"r5-history-%lu.json", (unsigned long)mode]];
        NativeStoredAcknowledgementProbe *p = StoredAcknowledgementFixture(scope, path);
        p.onDispatch = ^(NativeAcknowledgementProbe *x) {
            SetAcknowledgementTarget(x, YES, @"editor", mode ? x.textView.string : @"", mode ? @(x.textView.string.length) : @0);
            [x.reader node:(__bridge id)x.targetElement][@"windowError"] = @(kAXErrorInvalidUIElement);
            [x.reader node:@"replacement-editor"][@"AXPlaceholderValue"] = @"Plan, search, build anything";
        };
        [p syncAndSend];
        VERIFY(SpinUntil(3, ^BOOL { return !p.syncInFlight; }));
        if (mode == 0) {
            VERIFY(p.syncAttachmentContext.phase == IMSyncCommitted);
        } else {
            VERIFY(p.syncAttachmentContext.phase == IMSyncParkedUnconfirmed);
            SetAcknowledgementTarget((id)p, YES, @"web", @"", @0);
            [p.reader node:(__bridge id)p.targetElement][@"windowError"] = @(kAXErrorInvalidUIElement);
            [p.reader node:@"replacement-editor"][@"AXPlaceholderValue"] = @"Plan, search, build anything";
            if (mode == 1) {
                VERIFY([p reconcileLateSubmission]);
            } else {
                [p clearTargetElement];
                p.targetPID = 0;
                VERIFY([p reconcileScopedFocusText:@"" selection:NSMakeRange(0,0) bundleID:@"com.openai.codex" appName:@"Codex" pid:999999 appIcon:nil contextKey:scope]);
            }
        }
        VERIFY(!p.textView.string.length && !p.unsyncedDrafts.count && p.historyEntries.count == 1);
        VERIFY(p.historyEntries.firstObject.wasSent && !p.historyEntries.firstObject.manualRecoveryOnly);
        VERIFY(p.submissionRequests == 1 && !p.returnKeys);
        [p.historyStore flushPendingWritesAndWait];
        NativeStoredDraftProbe *restarted = StoredDraftFixture(@"", scope, path);
        restarted.hasLocalEditsPendingSync = NO;
        VERIFY(!ReconcileDraft(restarted, @"", scope, NO));
        VERIFY(!restarted.textView.string.length && !restarted.unsyncedDrafts.count && restarted.historyEntries.firstObject.wasSent);
        [p.privateBoard releaseGlobally];
        [restarted.privateBoard releaseGlobally];
    }
    printf("R5 integration: parked search draft has no reverse flush or manual-only marker; immediate/late/returned acknowledgements persist sent history and never restore old text.\n");

    // Submission requests are not delivery acknowledgements. Wait for native consumption before committing.
    NativeInjectionProbe *acknowledged=InjectionFixture(@"等待原生接收后才清草稿");acknowledged.delayedConsumptionChecks=3;
    [acknowledged syncAndSend];VERIFY(SpinUntil(1.5,^BOOL{return acknowledged.submissionRequests==1;}));
    VERIFY(acknowledged.sentRecords==0 && acknowledged.textView.string.length>0 && acknowledged.unsyncedDrafts.count==1);
    VERIFY(SpinUntil(2,^BOOL{return !acknowledged.syncInFlight;}));
    VERIFY(acknowledged.consumptionChecks>=4 && acknowledged.returnKeys==0 && acknowledged.submissionRequests==1 && acknowledged.dispatchedPresses==1);
    VERIFY(acknowledged.sentRecords==1 && acknowledged.textView.string.length==0 && acknowledged.unsyncedDrafts.count==0);
    [acknowledged.privateBoard releaseGlobally];
    NativeInjectionProbe *unacknowledged=InjectionFixture(@"请求发送但原生未接收，全文仍要保留");unacknowledged.consumesSubmission=NO;
    [unacknowledged syncAndSend];VERIFY(SpinUntil(3.5,^BOOL{return !unacknowledged.syncInFlight;}));
    VERIFY(unacknowledged.submissionRequests==1 && unacknowledged.returnKeys==0 && unacknowledged.dispatchedPresses==1 && unacknowledged.sentRecords==0);
    VERIFY([unacknowledged.textView.string isEqualToString:@"请求发送但原生未接收，全文仍要保留"]);
    VERIFY(unacknowledged.hasUnsyncedEdits && unacknowledged.unsyncedDrafts.count==1);
    VERIFY([unacknowledged.syncStatusMessage containsString:@"发送待确认"] && [unacknowledged.syncStatusMessage containsString:@"镜像内回车仅复查"]);
    VERIFY(!unacknowledged.explicitlyDismissedUntilUserAction && unacknowledged.sendCloseCooldownUntil==0 && unacknowledged.dismissedElement==NULL);
    VERIFY(unacknowledged.failureReceivedKeyboard);
    [unacknowledged syncAndSend];
    VERIFY(!unacknowledged.syncInFlight && unacknowledged.submissionRequests==1);
    unacknowledged.consumesSubmission=YES;
    [unacknowledged syncAndSend];
    VERIFY(unacknowledged.sentRecords==1 && unacknowledged.textView.string.length==0 && unacknowledged.submissionRequests==1);
    [unacknowledged.privateBoard releaseGlobally];
    NativeInjectionProbe *disabled=InjectionFixture(@"发送按钮禁用时禁止盲发回车");disabled.submissionResult=IMAXSubmitDisabled;
    [disabled syncAndSend];VERIFY(SpinUntil(3.,^BOOL{return !disabled.syncInFlight;}));
    VERIFY((disabled.submissionRequests>=2 && disabled.submissionRequests<=21) && disabled.returnKeys==0 && disabled.dispatchedPresses==0 && disabled.sentRecords==0 && disabled.consumptionChecks==0);
    VERIFY([disabled.textView.string isEqualToString:@"发送按钮禁用时禁止盲发回车"] && disabled.unsyncedDrafts.count==1);
    VERIFY(disabled.submissionAttemptTimes.lastObject.doubleValue-disabled.submissionAttemptTimes.firstObject.doubleValue>=0.18);
    VERIFY(disabled.submissionAttemptTimes.lastObject.doubleValue-disabled.submissionAttemptTimes.firstObject.doubleValue<=1.3);
    VERIFY(!disabled.explicitlyDismissedUntilUserAction);VERIFY(disabled.failurePresentations==1 && !disabled.failureReceivedKeyboard);
    [disabled.privateBoard releaseGlobally];
    NativeInjectionProbe *enabling=InjectionFixture(@"按钮异步启用后只提交一次");
    enabling.submissionResults=@[@(IMAXSubmitDisabled),@(IMAXSubmitDisabled),@(IMAXSubmitDisabled),@(IMAXSubmitDispatched)];
    [enabling syncAndSend];VERIFY(SpinUntil(1.5,^BOOL{return !enabling.syncInFlight;}));
    VERIFY(enabling.submissionRequests==4 && enabling.dispatchedPresses==1 && enabling.returnKeys==0 && enabling.sentRecords==1);
    VERIFY(enabling.submissionAttemptTimes.lastObject.doubleValue-enabling.submissionAttemptTimes.firstObject.doubleValue>=0.12);
    [enabling.privateBoard releaseGlobally];
    NativeInjectionProbe *slowEnable=InjectionFixture(@"发送按钮在原等待上限后启用");
    slowEnable.submissionResults=@[@(IMAXSubmitDisabled),@(IMAXSubmitDisabled),@(IMAXSubmitDisabled),@(IMAXSubmitDisabled),@(IMAXSubmitDisabled),@(IMAXSubmitDisabled),@(IMAXSubmitDispatched)];
    [slowEnable syncAndSend];VERIFY(SpinUntil(2.,^BOOL{return !slowEnable.syncInFlight;}));
    VERIFY(slowEnable.submissionRequests==7 && slowEnable.dispatchedPresses==1 && slowEnable.returnKeys==0 && slowEnable.pasteKeys==1 && slowEnable.sentRecords==1);
    [slowEnable.privateBoard releaseGlobally];
    NativeInjectionProbe *notDispatched=InjectionFixture(@"明确未投递时仅回退一次回车");notDispatched.submissionResult=IMAXSubmitNotDispatched;
    [notDispatched syncAndSend];VERIFY(SpinUntil(1.5,^BOOL{return !notDispatched.syncInFlight;}));
    VERIFY(notDispatched.submissionRequests==1 && notDispatched.dispatchedPresses==0 && notDispatched.returnKeys==1 && notDispatched.sentRecords==1);
    [notDispatched.privateBoard releaseGlobally];
    NativeRecoveryProbe *delayedNotConsumed=R11Recovery(@"再次回车不得重入发送");delayedNotConsumed.acceptsPaste=YES;delayedNotConsumed.consumesSubmission=NO;
    [delayedNotConsumed syncAndSend];VERIFY(SpinUntil(1,^BOOL{return delayedNotConsumed.submissionRequests==1;}));
    [delayedNotConsumed syncAndSend];[delayedNotConsumed syncAndSend];
    VERIFY(SpinUntil(3,^BOOL{return !delayedNotConsumed.syncInFlight;}));
    VERIFY(delayedNotConsumed.pasteKeys==1 && delayedNotConsumed.submissionRequests==1 && delayedNotConsumed.dispatchedPresses==1 && delayedNotConsumed.returnKeys==0);
    VERIFY(delayedNotConsumed.sentRecords==0 && delayedNotConsumed.textView.string.length>0);
    delayedNotConsumed.textView.string=@"修改后的新消息";
    [delayedNotConsumed textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:delayedNotConsumed.textView]];
    delayedNotConsumed.acceptsAXWrite=YES; delayedNotConsumed.consumesSubmission=YES;
    [delayedNotConsumed syncAndSend];
    VERIFY(SpinUntil(2,^BOOL{return !delayedNotConsumed.syncInFlight;}));
    VERIFY(delayedNotConsumed.submissionRequests==2 && delayedNotConsumed.sentRecords==1);
    [delayedNotConsumed.privateBoard releaseGlobally];
    // PID paste may fall back to menu once only if the first route left text entirely unchanged.
    NativeInjectionProbe *menuRecovery=InjectionFixture(@"菜单回退只允许一次");menuRecovery.acceptsPaste=NO;menuRecovery.acceptsMenuPaste=YES;
    [menuRecovery syncAndSend];VERIFY(SpinUntil(1.5,^BOOL{return !menuRecovery.syncInFlight;}));
    VERIFY(menuRecovery.pasteKeys==1 && !menuRecovery.menuPasteRequests && !menuRecovery.sentRecords && menuRecovery.unsyncedDrafts.count==1);
    VERIFY([[menuRecovery.privateBoard stringForType:NSPasteboardTypeString] isEqual:menuRecovery.textView.string]);
    VERIFY([menuRecovery hasRetainedUserClipboardToRestore] && [menuRecovery restoreRetainedUserClipboard]);
    VERIFY([[menuRecovery.privateBoard stringForType:NSPasteboardTypeString] isEqualToString:@"original user clipboard"]);
    [menuRecovery.privateBoard releaseGlobally];
    NativeInjectionProbe *partialPaste=InjectionFixture(@"正文变化后禁止菜单二次拼贴");partialPaste.nativeValueAfterPIDPaste=@"正文变化";partialPaste.acceptsMenuPaste=YES;
    [partialPaste syncAndSend];VERIFY(SpinUntil(1.5,^BOOL{return !partialPaste.syncInFlight;}));
    VERIFY(partialPaste.pasteKeys==1 && partialPaste.menuPasteRequests==0 && partialPaste.submissionRequests==0 && partialPaste.sentRecords==0);
    VERIFY([partialPaste.textView.string isEqualToString:@"正文变化后禁止菜单二次拼贴"]);
    [partialPaste.privateBoard releaseGlobally];
    NativeInjectionProbe *backgroundFailure=InjectionFixture(@"切离原应用时仅留稿不抢回前台");backgroundFailure.targetApplicationFrontmost=NO;
    [backgroundFailure syncAndSend];VERIFY(SpinUntil(1,^BOOL{return !backgroundFailure.syncInFlight;}));
    VERIFY(backgroundFailure.allKeys==0 && backgroundFailure.failurePresentations==0 && backgroundFailure.unsyncedDrafts.count==1);
    VERIFY(!backgroundFailure.explicitlyDismissedUntilUserAction && [backgroundFailure.textView.string isEqualToString:@"切离原应用时仅留稿不抢回前台"]);
    [backgroundFailure.privateBoard releaseGlobally];
    NativeAttachmentOnlyProbe *emptySubmission=(id)InjectionFixtureForClass(NativeAttachmentOnlyProbe.class,@"");
    [emptySubmission syncAndSend];
    VERIFY(!emptySubmission.syncInFlight && emptySubmission.submissionRequests==0 && emptySubmission.allKeys==0 && emptySubmission.sentRecords==0);
    VERIFY(![emptySubmission syncSubmissionWasConsumed:emptySubmission.targetElement pid:emptySubmission.targetPID window:emptySubmission.targetWindow]);
    [emptySubmission.privateBoard releaseGlobally];
    // Failed paste must never forward Return, mark sent, or clear the editor; a later copy wins over restoration.
    NativeInjectionProbe *failed=InjectionFixture(longDraft);failed.acceptsPaste=NO;
    [failed syncAndSend];VERIFY(SpinUntil(1,^BOOL{return failed.pasteKeys==1;}));
    [failed.privateBoard clearContents];[failed.privateBoard setString:@"new user copy" forType:NSPasteboardTypeString];
    VERIFY(SpinUntil(1.5,^BOOL{return !failed.syncInFlight;}));
    VERIFY(failed.returnKeys==0 && failed.sentRecords==0);VERIFY([failed.textView.string isEqualToString:longDraft]);
    VERIFY(failed.hasUnsyncedEdits && failed.unsyncedDrafts.count==1 && failed.targetElement!=NULL);
    VERIFY([failed.syncStatusMessage isEqual:IMUnverifiedWriteMessage] && failed.failurePresentations==1);
    VERIFY([[failed.privateBoard stringForType:NSPasteboardTypeString] isEqualToString:@"new user copy"]);
    [failed.privateBoard releaseGlobally];
    // Same window, wrong input: abort before any Select All/Delete/Paste/Return.
    NativeInjectionProbe *wrongInput=InjectionFixture(@"不能写到搜索框");wrongInput.inputFocused=NO;
    InputMirrorAttachment *wrongInputAttachment=temporary(@"wrong-input-retained.txt");[wrongInput.pendingAttachmentList addObject:wrongInputAttachment];
    [wrongInput syncAndSend];VERIFY(SpinUntil(1,^BOOL{return !wrongInput.syncInFlight;}));
    VERIFY(wrongInput.allKeys==0 && wrongInput.sentRecords==0);VERIFY([wrongInput.textView.string isEqualToString:@"不能写到搜索框"]);
    VERIFY(wrongInput.pendingAttachments.count==1 && wrongInput.unsyncedDrafts.count==1);
    VERIFY([NSFileManager.defaultManager fileExistsAtPath:wrongInputAttachment.fileURL.path]);
    [wrongInput.privateBoard releaseGlobally];
    // Focus can move after Select All but before the delayed paste: no later input is allowed.
    NativeInjectionProbe *midPasteFocus=InjectionFixture(@"选择后切换焦点");
    midPasteFocus.nativeValue=@"原框已有文字";midPasteFocus.lastSyncedToTargetText=midPasteFocus.nativeValue;
    [midPasteFocus syncAndSend];VERIFY(SpinUntil(1,^BOOL{return midPasteFocus.selectionKeys==1;}));
    midPasteFocus.inputFocused=NO;VERIFY(SpinUntil(1,^BOOL{return !midPasteFocus.syncInFlight;}));
    VERIFY(midPasteFocus.pasteKeys==0 && midPasteFocus.returnKeys==0 && midPasteFocus.sentRecords==0);
    VERIFY([midPasteFocus.textView.string isEqualToString:@"选择后切换焦点"] && midPasteFocus.unsyncedDrafts.count==1);
    VERIFY([[midPasteFocus.privateBoard stringForType:NSPasteboardTypeString] isEqualToString:@"original user clipboard"]);
    [midPasteFocus.privateBoard releaseGlobally];
    // Closing also preserves attachment ownership if target focus cannot be recovered.
    NativeInjectionProbe *closed=InjectionFixture(@"关闭时待填入");closed.inputFocused=NO;
    InputMirrorAttachment *closeAttachment=temporary(@"close-failure-retained.txt");[closed.pendingAttachmentList addObject:closeAttachment];
    [closed dismissTemporarily];VERIFY(SpinUntil(1,^BOOL{return !closed.syncInFlight;}));
    VERIFY(closed.pendingAttachments.count==1 && closed.unsyncedDrafts.count==1 && closed.allKeys==0);
    VERIFY([NSFileManager.defaultManager fileExistsAtPath:closeAttachment.fileURL.path]);[closed.privateBoard releaseGlobally];
    // Activation can notify the same window: leave the transaction intact. Actual window switches cancel it.
    NativeInjectionProbe *windowSwitch=InjectionFixture(@"原窗口草稿");
    [windowSwitch syncAndSend];NSUInteger sameWindowGeneration=windowSwitch.syncSessionGeneration;
    [windowSwitch handleFocusedWindowChange];VERIFY(windowSwitch.syncInFlight && windowSwitch.syncSessionGeneration==sameWindowGeneration);
    windowSwitch.focusedWindow=@"other-window";[windowSwitch handleFocusedWindowChange];
    VERIFY(!windowSwitch.syncInFlight && windowSwitch.syncSessionGeneration>sameWindowGeneration);
    SpinFor(0.15);VERIFY(windowSwitch.allKeys==0 && windowSwitch.sentRecords==0);
    VERIFY(windowSwitch.unsyncedDrafts.count==1 && [windowSwitch.textView.string isEqualToString:@"原窗口草稿"]);
    [windowSwitch.privateBoard releaseGlobally];
    // Native /new handoff verifies the replayed query before confirming the picker.
    // It archives recovery history without marking a message sent or restoring /new into a new chat.
    NativeInjectionProbe *nativeCommand=InjectionFixture(@"/new");nativeCommand.delayedTextReads=2;
    nativeCommand.targetDraftContextKey=@"command-scope";nativeCommand.latestLocalRevisionContextKey=@"command-scope";
    NSString *nativeDraftKey=[nativeCommand currentDraftKey];
    [nativeCommand flushLocalEditsToTargetAndSend:NO forceKeystrokeEvents:YES triggerLocation:0 autoConfirmSelection:YES attachments:@[]];
    VERIFY(nativeCommand.unsyncedDrafts.count==1 && nativeCommand.sentRecords==0 && nativeCommand.returnKeys==0);
    VERIFY(SpinUntil(1.5,^BOOL{return !nativeCommand.syncInFlight;}));
    VERIFY(nativeCommand.textEvents==3 && nativeCommand.triggerTextEvents==0 && nativeCommand.readsAfterText>=3);
    VERIFY([nativeCommand.nativeValue isEqualToString:@"/new"] && nativeCommand.returnKeys==1 && !nativeCommand.sentBeforeReadback);
    VERIFY(nativeCommand.sentRecords==0 && nativeCommand.unsentRecords>=1);
    VERIFY(!nativeCommand.hasUnsyncedEdits && nativeCommand.unsyncedDrafts.count==0);
    VERIFY([nativeCommand validDraftForKey:nativeDraftKey currentTargetText:@""]==nil);
    [nativeCommand saveCurrentDraftIfNeeded];
    VERIFY(nativeCommand.unsyncedDrafts.count==0 && nativeCommand.latestLocalRevisionContextKey.length==0);
    VERIFY(nativeCommand.pasteKeys==0);
    [nativeCommand.privateBoard releaseGlobally];
    NativeDraftProbe *commandWithAttachment=(id)InjectionFixtureForClass(NativeDraftProbe.class,@"/new");
    commandWithAttachment.targetDraftContextKey=@"command-attachment-scope";
    commandWithAttachment.latestLocalRevisionContextKey=commandWithAttachment.targetDraftContextKey;
    InputMirrorAttachment *commandAttachment=temporary(@"native-command-retained.txt");
    [commandWithAttachment.pendingAttachmentList addObject:commandAttachment];
    [commandWithAttachment flushLocalEditsToTargetAndSend:NO forceKeystrokeEvents:YES triggerLocation:0 autoConfirmSelection:YES attachments:@[]];
    VERIFY(SpinUntil(1.5,^BOOL{return !commandWithAttachment.syncInFlight;}));
    [commandWithAttachment saveCurrentDraftIfNeeded];
    VERIFY(commandWithAttachment.textView.string.length==0 && commandWithAttachment.pendingAttachments.count==1);
    VERIFY([NSFileManager.defaultManager fileExistsAtPath:commandAttachment.fileURL.path]);
    VERIFY(!ReconcileDraft(commandWithAttachment,@"",@"command-attachment-scope",NO));
    VERIFY(commandWithAttachment.textView.string.length==0 && commandWithAttachment.pendingAttachments.count==1);
    [commandWithAttachment.privateBoard releaseGlobally];
    // A native query with unverified keystrokes retains its draft and reports the uncertain write.
    NativeInjectionProbe *nativeFailure=InjectionFixture(@"/new");nativeFailure.acceptsTextEvents=NO;
    NSString *failedNativeDraftKey=[nativeFailure currentDraftKey];
    [nativeFailure flushLocalEditsToTargetAndSend:NO forceKeystrokeEvents:YES triggerLocation:0 autoConfirmSelection:YES attachments:@[]];
    VERIFY(SpinUntil(1.5,^BOOL{return !nativeFailure.syncInFlight;}));
    VERIFY(nativeFailure.textEvents==3 && nativeFailure.returnKeys==0 && nativeFailure.sentRecords==0);
    VERIFY(nativeFailure.hasUnsyncedEdits && nativeFailure.unsyncedDrafts.count==1);
    VERIFY([nativeFailure.textView.string isEqualToString:@"/new"]);
    VERIFY([nativeFailure validDraftForKey:failedNativeDraftKey currentTargetText:@""]!=nil);
    VERIFY([nativeFailure.syncStatusMessage isEqual:IMUnverifiedWriteMessage]);
    VERIFY(nativeFailure.unsyncedDrafts[failedNativeDraftKey].payloadWriteAttempted);
    [nativeFailure.privateBoard releaseGlobally];
    // A remounted AX element in the same conversation must restore the newest local draft,
    // even though the original native editor still contains an older revision.
    NativeDraftProbe *remounted=DraftFixture(@"本地最新v3：补充后的中文全文 🐱",@"v2|strong|com.openai.codex|chat:A");
    remounted.lastSyncedToTargetText=@"原生旧v1";
    [remounted.confirmedChipSet addObject:@"$helper"];remounted.confirmedChipAliases[@"$helper"]=@[@"中文助手",@"helper"];
    [remounted saveCurrentDraftIfNeeded];[remounted captureCurrentInputToHistoryAsSent:NO markUnreadAlert:NO endSession:NO];
    NSString *remountedKey=[remounted currentDraftKey];NSString *newest=[remounted.textView.string copy];
    VERIFY(!ReconcileDraft(remounted,@"原生旧v1",@"v2|strong|com.openai.codex|chat:A",NO));
    VERIFY([remounted.textView.string isEqualToString:newest] && remounted.hasUnsyncedEdits);
    VERIFY([remounted.unsyncedDrafts[remountedKey].text isEqualToString:newest]);
    VERIFY([remounted.draftArchives.lastObject[@"text"] isEqualToString:newest]);
    VERIFY([remounted.activeSessionHistoryID isEqualToString:remounted.unsyncedDrafts[remountedKey].historyEntryID]);
    // A delayed intermediate native value is not a human edit and cannot roll local v3 back to v2.
    VERIFY(!ReconcileDraft(remounted,@"原生迟到v2",@"v2|strong|com.openai.codex|chat:A",YES));
    VERIFY([remounted.textView.string isEqualToString:newest] && remounted.hasUnsyncedEdits);
    VERIFY([remounted.unsyncedDrafts[remountedKey].text isEqualToString:newest]);
    // A new editor/context in the same process owns its own draft; returning to either context restores it.
    remounted.syncStatusMessage=@"上一个会话失败，草稿已保留";
    VERIFY(!ReconcileDraft(remounted,@"B原生内容",@"v2|strong|com.openai.codex|chat:B",NO));
    VERIFY([remounted.textView.string isEqualToString:@"B原生内容"] && remounted.syncStatusMessage.length==0);
    VERIFY(remounted.confirmedChipSet.count==0 && remounted.confirmedChipAliases.count==0);
    VERIFY(remounted.activeSessionHistoryID==nil && [remounted.unsyncedDrafts[remountedKey].text isEqualToString:newest]);
    [remounted.textView setString:@"B独立最新草稿"];remounted.hasLocalEditsPendingSync=YES;
    [remounted saveCurrentDraftIfNeeded];NSString *secondKey=[remounted currentDraftKey];
    VERIFY(![secondKey isEqualToString:remountedKey]);
    VERIFY(!ReconcileDraft(remounted,@"原生旧v1",@"v2|strong|com.openai.codex|chat:A",NO));
    VERIFY([remounted.textView.string isEqualToString:newest]);
    VERIFY([remounted.confirmedChipSet containsObject:@"$helper"] && [remounted.confirmedChipAliases[@"$helper"] containsObject:@"中文助手"]);
    VERIFY([remounted.unsyncedDrafts[secondKey].text isEqualToString:@"B独立最新草稿"]);
    VERIFY(!ReconcileDraft(remounted,@"B原生内容",@"v2|strong|com.openai.codex|chat:B",NO));
    VERIFY([remounted.textView.string isEqualToString:@"B独立最新草稿"]);
    // A real native edit in this same context supersedes local text while preserving it in recovery history.
    remounted.nativeInputChanged=YES;
    VERIFY(!ReconcileDraft(remounted,@"B用户在原生框重新编辑",@"v2|strong|com.openai.codex|chat:B",YES));
    VERIFY([remounted.textView.string isEqualToString:@"B用户在原生框重新编辑"] && !remounted.hasUnsyncedEdits);
    VERIFY(remounted.unsyncedDrafts[secondKey]==nil && !remounted.nativeInputChanged);
    VERIFY([remounted.draftArchives.lastObject[@"text"] isEqualToString:@"B独立最新草稿"]);
    // Native clear is also an explicit edit; it must not resurrect the archived local draft.
    [remounted.textView setString:@"B再次编辑后待同步"];remounted.hasLocalEditsPendingSync=YES;[remounted saveCurrentDraftIfNeeded];
    remounted.nativeInputChanged=YES;
    VERIFY(!ReconcileDraft(remounted,@"",@"v2|strong|com.openai.codex|chat:B",YES));
    VERIFY(remounted.textView.string.length==0 && remounted.unsyncedDrafts[secondKey]==nil);
    VERIFY([remounted.draftArchives.lastObject[@"text"] isEqualToString:@"B再次编辑后待同步"]);
    // A native deletion of already synced text is not a send just because the editor became empty.
    [remounted.textView setString:@"此前已同步的内容"];remounted.lastSyncedToTargetText=@"此前已同步的内容";
    remounted.hasLocalEditsPendingSync=NO;remounted.nativeInputChanged=YES;remounted.lastExternalReturnTime=0;
    NSUInteger sentBeforeNativeClear=remounted.sentRecords;
    VERIFY(!ReconcileDraft(remounted,@"",@"v2|strong|com.openai.codex|chat:B",YES));
    VERIFY(remounted.textView.string.length==0 && remounted.sentRecords==sentBeforeNativeClear);
    [remounted.privateBoard releaseGlobally];
    // Verified live sync retains a recovery snapshot, not a pending-send blocker.
    NativeDraftProbe *recovery=DraftFixture(@"已验证写入的本地v3",@"v2|strong|com.openai.codex|chat:C");
    recovery.latestLocalRevisionContextKey=recovery.targetDraftContextKey;
    recovery.lastSyncedToTargetText=@"已验证写入的本地v3";recovery.hasLocalEditsPendingSync=NO;
    [recovery saveCurrentDraftIfNeeded];NSString *recoveryKey=[recovery currentDraftKey];
    VERIFY(recovery.unsyncedDrafts[recoveryKey].hasLocalRevision && recovery.unsyncedDrafts[recoveryKey].recoveryOnly);
    VERIFY(!ReconcileDraft(recovery,@"客户端重建后回退v2",@"v2|strong|com.openai.codex|chat:C",NO));
    VERIFY([recovery.textView.string isEqualToString:@"已验证写入的本地v3"] && recovery.hasUnsyncedEdits);
    // Once native text catches up, a user cursor movement remains visible and recovery stays nonpending.
    recovery.incomingDraftContextKey=@"v2|strong|com.openai.codex|chat:C";
    VERIFY(![recovery reconcileExternalFocusText:@"已验证写入的本地v3" selection:NSMakeRange(1,0) bundleID:recovery.targetBundleID appName:recovery.targetAppName pid:recovery.targetPID appIcon:nil sameTarget:YES]);
    VERIFY(recovery.textView.selectedRange.location==1 && !recovery.hasUnsyncedEdits);
    // An empty remounted composer without a submit event is a stale observation, not delivery evidence.
    NSUInteger sentBeforeEmptyRemount=recovery.sentRecords;recovery.lastExternalReturnTime=0;
    VERIFY(!ReconcileDraft(recovery,@"",@"v2|strong|com.openai.codex|chat:C",NO));
    VERIFY([recovery.textView.string isEqualToString:@"已验证写入的本地v3"] && recovery.hasUnsyncedEdits);
    VERIFY(recovery.sentRecords==sentBeforeEmptyRemount && recovery.unsyncedDrafts[recoveryKey]!=nil);
    VERIFY(!ReconcileDraft(recovery,@"已验证写入的本地v3",@"v2|strong|com.openai.codex|chat:C",YES));
    VERIFY(!recovery.hasUnsyncedEdits);
    // Empty native input after a genuine Return consumes the recovery snapshot and does not restore v3.
    [recovery.confirmedChipSet addObject:@"$old"];
    recovery.confirmedChipAliases[@"$old"]=@[@"old"];
    recovery.lastExternalReturnTime=NSProcessInfo.processInfo.systemUptime;
    VERIFY(ReconcileDraft(recovery,@"",@"v2|strong|com.openai.codex|chat:C",YES));
    VERIFY(recovery.textView.string.length==0 && recovery.unsyncedDrafts[recoveryKey]==nil && recovery.latestLocalRevisionContextKey.length==0);
    VERIFY(recovery.confirmedChipSet.count==0 && recovery.confirmedChipAliases.count==0);
    [recovery.privateBoard releaseGlobally];
    // An explicit local clear is itself the newest revision and cannot resurrect a lagging native value.
    NativeDraftProbe *localClear=DraftFixture(@"",@"v2|strong|com.openai.codex|chat:D");
    localClear.latestLocalRevisionContextKey=localClear.targetDraftContextKey;localClear.lastSyncedToTargetText=@"删除前的原生文字";
    [localClear saveCurrentDraftIfNeeded];NSString *clearKey=[localClear currentDraftKey];
    VERIFY(localClear.unsyncedDrafts[clearKey].hasLocalRevision && !localClear.unsyncedDrafts[clearKey].recoveryOnly);
    VERIFY(!ReconcileDraft(localClear,@"删除前的原生文字",@"v2|strong|com.openai.codex|chat:D",NO));
    VERIFY(localClear.textView.string.length==0 && localClear.hasUnsyncedEdits);
    [localClear.privateBoard releaseGlobally];
    // Initial native contents, without a local-edit marker, are never frozen by the recovery policy.
    NativeDraftProbe *nativeOnly=DraftFixture(@"原生初始v1",@"v2|strong|com.openai.codex|chat:E");
    nativeOnly.lastSyncedToTargetText=@"原生初始v1";nativeOnly.hasLocalEditsPendingSync=NO;
    VERIFY(!ReconcileDraft(nativeOnly,@"原生更新v2",@"v2|strong|com.openai.codex|chat:E",YES));
    VERIFY([nativeOnly.textView.string isEqualToString:@"原生更新v2"] && nativeOnly.unsyncedDrafts.count==0);
    [nativeOnly.privateBoard releaseGlobally];
    // A real native key event can precede the AX update: observing the unchanged baseline
    // must keep the local v3 and leave the event pending until the native edit actually appears.
    NativeDraftProbe *delayedNative=DraftFixture(@"镜像最新v3",@"v2|strong|com.openai.codex|chat:F");
    delayedNative.latestLocalRevisionContextKey=delayedNative.targetDraftContextKey;
    delayedNative.lastSyncedToTargetText=@"原生事件前v1";[delayedNative saveCurrentDraftIfNeeded];
    NSString *delayedNativeKey=[delayedNative currentDraftKey];
    [delayedNative noteNativeInputChange];
    VERIFY([delayedNative.nativeInputChangeBaselineText isEqualToString:@"原生事件前v1"]);
    VERIFY(!ReconcileDraft(delayedNative,@"原生事件前v1",@"v2|strong|com.openai.codex|chat:F",YES));
    VERIFY([delayedNative.textView.string isEqualToString:@"镜像最新v3"] && delayedNative.nativeInputChanged);
    VERIFY(delayedNative.unsyncedDrafts[delayedNativeKey]!=nil && delayedNative.draftArchives.count==0);
    [delayedNative noteNativeInputChange]; // Consecutive keys retain the original event baseline.
    VERIFY([delayedNative.nativeInputChangeBaselineText isEqualToString:@"原生事件前v1"]);
    VERIFY(!ReconcileDraft(delayedNative,@"用户原生输入真正生效v4",@"v2|strong|com.openai.codex|chat:F",YES));
    VERIFY([delayedNative.textView.string isEqualToString:@"用户原生输入真正生效v4"] && !delayedNative.nativeInputChanged);
    VERIFY(delayedNative.unsyncedDrafts[delayedNativeKey]==nil && delayedNative.latestLocalRevisionContextKey.length==0);
    VERIFY([delayedNative.draftArchives.lastObject[@"text"] isEqualToString:@"镜像最新v3"]);
    VERIFY(delayedNative.nativeInputChangeBaselineText==nil && delayedNative.nativeInputChangeContextKey==nil);
    [delayedNative.privateBoard releaseGlobally];
    // An event producing no observable change may expire, but expiration never authorizes replacing local text.
    NativeDraftProbe *noNativeChange=DraftFixture(@"没有变化也要保留的最新草稿",@"v2|strong|com.openai.codex|chat:G");
    noNativeChange.latestLocalRevisionContextKey=noNativeChange.targetDraftContextKey;
    noNativeChange.lastSyncedToTargetText=@"仍未变化的原生值";[noNativeChange noteNativeInputChange];
    noNativeChange.nativeInputChangeRecordedAt=NSProcessInfo.processInfo.systemUptime-2;
    VERIFY(!ReconcileDraft(noNativeChange,@"仍未变化的原生值",@"v2|strong|com.openai.codex|chat:G",YES));
    VERIFY([noNativeChange.textView.string isEqualToString:@"没有变化也要保留的最新草稿"] && !noNativeChange.nativeInputChanged);
    VERIFY(noNativeChange.unsyncedDrafts.count==1 && noNativeChange.draftArchives.count==0);
    // A pending event belongs to its captured scope and cannot supersede another conversation on focus change.
    [noNativeChange noteNativeInputChange];NSString *pendingOldKey=[noNativeChange currentDraftKey];
    VERIFY(!ReconcileDraft(noNativeChange,@"另一个会话的原生文字",@"v2|strong|com.openai.codex|chat:H",NO));
    VERIFY([noNativeChange.textView.string isEqualToString:@"另一个会话的原生文字"] && !noNativeChange.nativeInputChanged);
    VERIFY([noNativeChange.unsyncedDrafts[pendingOldKey].text isEqualToString:@"没有变化也要保留的最新草稿"]);
    [noNativeChange.privateBoard releaseGlobally];
    // G4: strength is explicit. Only strong scope identity survives process changes automatically.
    NSString *strongA=@"v2|strong|com.openai.codex|chat:scope-A";
    NSString *strongB=@"v2|strong|com.openai.codex|chat:scope-B";
    NSString *mediumA=@"v2|medium|com.openai.codex|pid:999999|title:同名会话";
    NSString *weakA=@"v2|weak|com.openai.codex|pid:999999";
    VERIFY(IMDraftScopeStrengthForKey(strongA)==2 && IMDraftScopeStrengthForKey(mediumA)==1 && IMDraftScopeStrengthForKey(weakA)==0);
    NativeDraftProbe *strongStable=DraftFixture(@"同一强会话草稿",strongA);[strongStable saveCurrentDraftIfNeeded];
    NSString *beforeRestartKey=[strongStable currentDraftKey];strongStable.targetPID=888888;
    VERIFY([[strongStable currentDraftKey] isEqualToString:beforeRestartKey] && [beforeRestartKey isEqualToString:strongA]);
    [strongStable.privateBoard releaseGlobally];
    NativeDraftProbe *mediumDraft=DraftFixture(@"中强度本地最新正文",mediumA);mediumDraft.lastSyncedToTargetText=@"原生 旧基线";
    [mediumDraft saveCurrentDraftIfNeeded];
    VERIFY(!ReconcileDraft(mediumDraft,@"原生\u00A0旧基线",mediumA,NO));
    VERIFY([mediumDraft.textView.string isEqualToString:@"中强度本地最新正文"] && mediumDraft.hasUnsyncedEdits);
    VERIFY(!ReconcileDraft(mediumDraft,@"",mediumA,NO));
    VERIFY([mediumDraft.textView.string isEqualToString:@"中强度本地最新正文"]);
    VERIFY(!ReconcileDraft(mediumDraft,@"同名但另一会话已有原生内容",mediumA,NO));
    VERIFY([mediumDraft.textView.string isEqualToString:@"同名但另一会话已有原生内容"] && !mediumDraft.hasUnsyncedEdits);
    VERIFY(mediumDraft.hasUnreadArchivedDraft && [mediumDraft.draftArchives.lastObject[@"text"] isEqualToString:@"中强度本地最新正文"]);
    [mediumDraft.privateBoard releaseGlobally];
    NativeDraftProbe *weakLive=DraftFixture(@"未命名当前框未发正文",weakA);weakLive.lastSyncedToTargetText=@"";
    [weakLive saveCurrentDraftIfNeeded];
    VERIFY(!ReconcileDraft(weakLive,@"",weakA,YES));
    VERIFY([weakLive.textView.string isEqualToString:@"未命名当前框未发正文"] && weakLive.hasUnsyncedEdits);
    [weakLive.privateBoard releaseGlobally];
    NativeDraftProbe *weakRebuilt=DraftFixture(@"A空白会话未发v2全文",weakA);weakRebuilt.lastSyncedToTargetText=@"";
    [weakRebuilt saveCurrentDraftIfNeeded];NSString *weakDraftKey=[weakRebuilt currentDraftKey];
    VERIFY(!ReconcileDraft(weakRebuilt,@"",weakA,NO));
    VERIFY(weakRebuilt.textView.string.length==0 && weakRebuilt.unsyncedDrafts[weakDraftKey]==nil);
    VERIFY(weakRebuilt.hasUnreadArchivedDraft && [weakRebuilt.syncStatusMessage containsString:@"历史"]);
    VERIFY([weakRebuilt.draftArchives.lastObject[@"text"] isEqualToString:@"A空白会话未发v2全文"]);
    VERIFY(![weakRebuilt.draftArchives.lastObject[@"sent"] boolValue]);
    [weakRebuilt.privateBoard releaseGlobally];
    NativeDraftProbe *weakBaseline=DraftFixture(@"基线对应的最新本地正文",weakA);weakBaseline.lastSyncedToTargetText=@"原框 相同基线";
    [weakBaseline saveCurrentDraftIfNeeded];
    VERIFY(!ReconcileDraft(weakBaseline,@"原框\u00A0相同基线",weakA,NO));
    VERIFY([weakBaseline.textView.string isEqualToString:@"基线对应的最新本地正文"] && weakBaseline.hasUnsyncedEdits);
    [weakBaseline.privateBoard releaseGlobally];
    // Optional history fields remain backward compatible and never persist medium/weak runtime identities.
    NSTimeInterval scopeNow=NSDate.date.timeIntervalSince1970;
    InputMirrorHistoryEntry *(^scopeEntry)(NSString *,NSString *,NSString *,NSString *,BOOL)=^InputMirrorHistoryEntry *(NSString *identifier,NSString *text,NSString *scope,NSString *strength,BOOL sent) {
        InputMirrorHistoryEntry *entry=InputMirrorHistoryEntry.new;entry.identifier=identifier;entry.text=text;
        entry.appName=@"Codex";entry.bundleID=@"com.openai.codex";entry.createdAt=scopeNow;entry.updatedAt=scopeNow;
        entry.wasSent=sent;entry.scopeKey=scope;entry.scopeStrength=strength;return entry;
    };
    InputMirrorHistoryEntry *legacyEntry=[InputMirrorHistoryEntry fromDictionary:@{@"id":@"legacy-without-scope",@"text":@"旧版历史保持可读",@"updated":@(scopeNow),@"wasSent":@NO}];
    VERIFY(legacyEntry!=nil && legacyEntry.scopeKey.length==0 && (legacyEntry.scopeStrength.length==0 || [legacyEntry.scopeStrength isEqualToString:@"weak"]));
    InputMirrorHistoryEntry *strongEntry=scopeEntry(@"strong-A",@"共同正文但属于A",strongA,@"strong",NO);
    NSDictionary *strongJSON=[strongEntry toDictionary];
    VERIFY([strongJSON[@"scopeKey"] isEqualToString:strongA] && [strongJSON[@"scopeStrength"] isEqualToString:@"strong"]);
    InputMirrorHistoryEntry *strongDecoded=[InputMirrorHistoryEntry fromDictionary:strongJSON];
    VERIFY([strongDecoded.scopeKey isEqualToString:strongA] && [strongDecoded.scopeStrength isEqualToString:@"strong"]);
    for (NSString *strength in @[@"medium",@"weak"]) {
        InputMirrorHistoryEntry *runtimeEntry=scopeEntry(@"runtime-only",@"只允许历史手动恢复",[strength isEqual:@"medium"] ? mediumA : weakA,strength,NO);
        NSDictionary *runtimeJSON=[runtimeEntry toDictionary];
        VERIFY([runtimeJSON[@"scopeKey"] length]==0 && [runtimeJSON[@"scopeStrength"] isEqualToString:strength]);
    }
    // Exact duplicate text and minor revisions must not absorb records from a different strong conversation.
    InputMirrorHistoryStore *scopedStore=[[InputMirrorHistoryStore alloc] initWithPath:[root stringByAppendingPathComponent:@"scoped-history.json"]];
    InputMirrorHistoryEntry *scopeExactA=scopeEntry(@"exact-A",@"同样内容仍属于两个独立会话",strongA,@"strong",NO);
    InputMirrorHistoryEntry *scopeExactB=scopeEntry(@"exact-B",@"同样内容仍属于两个独立会话",strongB,@"strong",NO);
    [scopedStore.entries addObjectsFromArray:@[scopeExactA,scopeExactB]];
    VERIFY(![scopedStore deduplicateHistoryEntriesInPlace] && scopedStore.entries.count==2);
    [scopedStore.entries removeAllObjects];
    [scopedStore.entries addObjectsFromArray:@[scopeEntry(@"revision-A",@"共同的很长中文开头用于验证同一产品的功能设计，这是A新增内容",strongA,@"strong",NO),scopeEntry(@"revision-B",@"共同的很长中文开头用于验证同一产品的功能设计，这是B新增内容",strongB,@"strong",NO)]];
    VERIFY(![scopedStore deduplicateHistoryEntriesInPlace] && scopedStore.entries.count==2);
    VERIFY([scopedStore save]);
    InputMirrorHistoryStore *scopedReload=[[InputMirrorHistoryStore alloc] initWithPath:scopedStore.path];[scopedReload load];
    VERIFY(scopedReload.entries.count==2 && [scopedReload.entries[0].scopeKey hasPrefix:@"v2|strong|"] && [scopedReload.entries[1].scopeKey hasPrefix:@"v2|strong|"]);
    // Run production archive/write/read methods without constructing windows or touching the user data directory.
    NSString *weakHistoryPath=[root stringByAppendingPathComponent:@"weak-archival-production.json"];
    NativeStoredDraftProbe *persistentWeak=StoredDraftFixture(@"弱会话重建必须完整保存的未发正文 🐱",weakA,weakHistoryPath);
    persistentWeak.lastSyncedToTargetText=@"";[persistentWeak saveCurrentDraftIfNeeded];
    VERIFY(!ReconcileDraft(persistentWeak,@"",weakA,NO));
    VERIFY(persistentWeak.textView.string.length==0 && persistentWeak.hasUnreadArchivedDraft);
    VERIFY(persistentWeak.historyEntries.count==1 && [persistentWeak.historyEntries.firstObject.text isEqualToString:@"弱会话重建必须完整保存的未发正文 🐱"]);
    VERIFY(!persistentWeak.historyEntries.firstObject.wasSent && persistentWeak.historyEntries.firstObject.scopeKey.length==0 && [persistentWeak.historyEntries.firstObject.scopeStrength isEqualToString:@"weak"]);
    [persistentWeak.historyStore flushPendingWritesAndWait];
    InputMirrorHistoryStore *weakDisk=[[InputMirrorHistoryStore alloc] initWithPath:weakHistoryPath];[weakDisk load];
    VERIFY(weakDisk.entries.count==1 && [weakDisk.entries.firstObject.text isEqualToString:persistentWeak.historyEntries.firstObject.text]);
    [persistentWeak.privateBoard releaseGlobally];
    NSString *strongHistoryPath=[root stringByAppendingPathComponent:@"strong-production-cold.json"];
    NativeStoredDraftProbe *persistentStrong=StoredDraftFixture(@"生产历史保存的强会话最新v2",strongA,strongHistoryPath);
    persistentStrong.latestLocalRevisionContextKey=strongA;[persistentStrong saveCurrentDraftIfNeeded];
    [persistentStrong captureCurrentInputToHistoryAsSent:NO markUnreadAlert:NO endSession:NO];
    VERIFY(persistentStrong.historyEntries.count==1 && [persistentStrong.historyEntries.firstObject.scopeKey isEqualToString:strongA]);
    NSString *persistedStrongID=[persistentStrong.historyEntries.firstObject.identifier copy];
    [persistentStrong.privateBoard releaseGlobally];
    [persistentStrong.historyStore flushPendingWritesAndWait];
    NativeStoredDraftProbe *restartedStrong=StoredDraftFixture(@"",strongA,strongHistoryPath);
    restartedStrong.targetPID=543210;restartedStrong.hasLocalEditsPendingSync=NO;
    VERIFY(!ReconcileDraft(restartedStrong,@"",strongA,NO));
    VERIFY([restartedStrong.textView.string isEqualToString:@"生产历史保存的强会话最新v2"] && [restartedStrong.activeSessionHistoryID isEqualToString:persistedStrongID]);
    VERIFY(restartedStrong.hasUnsyncedEdits && restartedStrong.unsyncedDrafts.count==1);
    [restartedStrong.privateBoard releaseGlobally];
    // Cold memory restores only the nearest matching unsent strong history, never another strong scope or a sent record.
    InputMirrorHistoryEntry *coldLatest=scopeEntry(@"cold-latest",@"持久化强会话最新v2完整内容",strongA,@"strong",NO);
    InputMirrorHistoryEntry *coldOther=scopeEntry(@"cold-other",@"另一个强会话内容",strongB,@"strong",NO);coldOther.updatedAt=scopeNow+1;
    InputMirrorHistoryEntry *coldSent=scopeEntry(@"cold-sent",@"同会话已经发送过的内容",strongA,@"strong",YES);coldSent.updatedAt=scopeNow+2;
    NativeDraftProbe *coldStrong=DraftFixture(@"",strongA);coldStrong.targetPID=777777;coldStrong.hasLocalEditsPendingSync=NO;
    coldStrong.mutableHistoryEntries=[@[coldSent,coldOther,coldLatest] mutableCopy];
    VERIFY(!ReconcileDraft(coldStrong,@"",strongA,NO));
    VERIFY(coldStrong.textView.string.length==0 && !coldStrong.hasUnsyncedEdits && coldStrong.unsyncedDrafts.count==0);
    VERIFY([coldStrong.mutableHistoryEntries containsObject:coldLatest]);
    [coldStrong.privateBoard releaseGlobally];
    NativeDraftProbe *coldPrefix=DraftFixture(@"",strongA);coldPrefix.hasLocalEditsPendingSync=NO;coldPrefix.mutableHistoryEntries=[@[coldLatest] mutableCopy];
    VERIFY(!ReconcileDraft(coldPrefix,@"持久化强会话最新v2",strongA,NO));
    VERIFY([coldPrefix.textView.string isEqualToString:coldLatest.text]);[coldPrefix.privateBoard releaseGlobally];
    for (NSString *runtimeScope in @[mediumA,weakA]) {
        NativeDraftProbe *coldRuntime=DraftFixture(@"",runtimeScope);coldRuntime.hasLocalEditsPendingSync=NO;
        coldRuntime.mutableHistoryEntries=[@[scopeEntry(@"manual-only",@"中弱作用域仅手动恢复",nil,[runtimeScope isEqual:mediumA] ? @"medium" : @"weak",NO)] mutableCopy];
        VERIFY(!ReconcileDraft(coldRuntime,@"",runtimeScope,NO));
        VERIFY(coldRuntime.textView.string.length==0 && coldRuntime.unsyncedDrafts.count==0 && coldRuntime.activeSessionHistoryID==nil);
        VERIFY(coldRuntime.mutableHistoryEntries.count==1);[coldRuntime.privateBoard releaseGlobally];
    }
    // Conflict archival uses the draft's owning app, even while another app is currently bound.
    NativeDraftProbe *sourceOwner=DraftFixture(@"Codex自己的草稿",@"codex/chat");
    sourceOwner.lastSyncedToTargetText=@"旧Codex值";[sourceOwner saveCurrentDraftIfNeeded];NSString *ownerKey=[sourceOwner currentDraftKey];
    sourceOwner.targetBundleID=@"com.google.antigravity";sourceOwner.targetAppName=@"Antigravity";sourceOwner.targetDraftContextKey=nil;
    // Legacy conflict semantics remain compatible, with corrected source metadata.
    sourceOwner.unsyncedDrafts[ownerKey].contextKey=@"";
    VERIFY([sourceOwner validDraftForKey:ownerKey currentTargetText:@"原生新内容"]==nil);
    VERIFY([sourceOwner.draftArchives.lastObject[@"bundle"] isEqualToString:@"com.openai.codex"]);
    VERIFY([sourceOwner.draftArchives.lastObject[@"app"] isEqualToString:@"Codex"]);
    [sourceOwner.privateBoard releaseGlobally];
    // Alloc-only fixtures avoid building windows or touching real application state.
    NativeCandidateCacheProbe *controller=[NativeCandidateCacheProbe alloc];controller.candidateGate=IMCandidateRequestGate.new;
    controller.targetBundleID=@"com.openai.codex";controller.targetAppName=@"Codex";controller.targetPID=2;
    controller.cachedSkills=@[InputMirrorSkillItem.new];controller.cachedSkillsCacheKey=@"codex|/old";
    controller.cachedWorkspaceAppKey=@"codex|1";controller.candidateLoadInFlight=YES;controller.candidateLoadInFlightKey=@"codex|com.openai.codex|2|0";
    VERIFY([controller skillsForActiveApp].count==0);
    controller.cachedWorkspaceAppKey=@"codex|com.openai.codex|2|0";controller.cachedWorkspaceRoot=@"/old";
    controller.cachedSkillsLoadedAt=NSProcessInfo.processInfo.systemUptime;controller.cachedWorkspaceResolvedAt=controller.cachedSkillsLoadedAt;
    controller.overrideWorkspaceRootForTesting=@"/new";VERIFY([controller skillsForActiveApp].count==1);
    controller.cachedMentions=@[InputMirrorSkillItem.new];
    controller.cachedSkillsLoadedAt=NSProcessInfo.processInfo.systemUptime-120;
    controller.cachedMentionsLoadedAt=controller.cachedSkillsLoadedAt;controller.cachedWorkspaceResolvedAt=controller.cachedSkillsLoadedAt;
    VERIFY([controller skillsForActiveApp].count==1 && [controller mentionsForActiveApp].count==1);
    VERIFY(controller.refreshRequests>=3); // Refresh was requested while usable stale data remained visible.
    controller.targetBundleID=@"com.google.antigravity";controller.targetAppName=@"Antigravity";
    VERIFY([controller skillsForActiveApp].count==0 && [controller mentionsForActiveApp].count==0);
    controller.syncSessionGeneration=7;controller.syncAttachmentContext=controller.syncAttachmentContext ?: IMAttachmentReplayContext.new;controller.syncAttachmentContext.phase=IMSyncFocusing;[controller handleActiveSpaceChange];VERIFY(controller.syncSessionGeneration>7);VERIFY(!controller.syncInFlight);
    __block NSUInteger registrations=0;
    NSDictionary *notificationStatus=IMAXNotificationResults(^AXError(CFStringRef name) { return registrations++==0 ? kAXErrorSuccess : kAXErrorNotificationUnsupported; });
    VERIFY(registrations==4);VERIFY([notificationStatus[@"supported_count"] intValue]==1);
    // Public domain behavior survives the split.
    VERIFY(InputMirrorIsSupportedAIApp(@"com.openai.codex",@"Codex"));VERIFY(!InputMirrorIsSupportedAIApp(@"com.apple.finder",@"Finder"));
    VERIFY(InputMirrorIsSecureMetadata(@"AXSecureTextField",nil,nil,NO));
    VERIFY(([InputMirrorHistoryEntry fromDictionary:@{@"text":@"旧格式",@"wasSent":@NO}]!=nil));
    NSArray *mentions=IMLoadConversationMentions(@"com.openai.codex",@"Codex",root,root);VERIFY(mentions!=nil);
    NativePanelProbe *panel=NativePanelProbe.new;panel.settingsStore=settings;panel.celebration=[[CelebrationController alloc] initWithSettingsStore:settings];
    __weak NativePanelProbe *weakPanel=panel;panel.celebration.settingSaveFailed=^(NSError *error) { [weakPanel reportSettingsSaveFailure:error]; };
    NSData *before=[NSData dataWithContentsOfFile:settings.path];VERIFY(before!=nil);
    VERIFY([NSFileManager.defaultManager setAttributes:@{NSFilePosixPermissions:@0555} ofItemAtPath:root error:NULL]);
    @try {
        [panel toggleDoNotDisturbFromMenu:nil];VERIFY(panel.messages.count==1);VERIFY([panel.messages.lastObject[@"error"] boolValue]);VERIFY(!panel.collapsed);VERIFY([before isEqual:[NSData dataWithContentsOfFile:settings.path]]);
        [panel toggleInputMirrorFromMenu:nil];VERIFY(panel.messages.count==2);VERIFY([panel.messages.lastObject[@"error"] boolValue]);VERIFY([before isEqual:[NSData dataWithContentsOfFile:settings.path]]);
    } @finally { [NSFileManager.defaultManager setAttributes:@{NSFilePosixPermissions:@0700} ofItemAtPath:root error:NULL]; }
    [panel toggleDoNotDisturbFromMenu:nil];VERIFY(panel.messages.count==3);VERIFY(![panel.messages.lastObject[@"error"] boolValue]);VERIFY(settings.lastSaveError==nil);
    NativePanelProbe *environment=NativePanelProbe.new;NativeMonitorCounter *counter=[[NativeMonitorCounter alloc] initWithExecutable:@"/not-executed" arguments:@[]];environment.monitorSupervisor=counter;
    __block BOOL pythonReady=NO;environment.pythonAvailabilityProbe=^BOOL { return pythonReady; };
    [environment refresh];VERIFY(counter.ticks==0);VERIFY([environment.monitorError containsString:@"xcode-select --install"]);
    pythonReady=YES;[environment refresh];VERIFY(counter.ticks==1);VERIFY(![environment.monitorError containsString:@"缺少 Python"]);
    VERIFY([MonitorUserFacingError(NO,YES,@"other",YES) containsString:@"xcode-select --install"]);
    // Avatar asset IO succeeds in an isolated directory, while settings.json-as-directory forces only the save to fail.
    NSString *avatarRoot=[root stringByAppendingPathComponent:@"avatar-fixture"];
    [NSFileManager.defaultManager createDirectoryAtPath:avatarRoot withIntermediateDirectories:YES attributes:nil error:NULL];
    SettingsStore *avatarSettings=[[SettingsStore alloc] initWithDirectory:avatarRoot];
    [NSFileManager.defaultManager createDirectoryAtPath:avatarSettings.path withIntermediateDirectories:NO attributes:nil error:NULL];
    NativeCelebrationProbe *avatar=[[NativeCelebrationProbe alloc] initWithSettingsStore:avatarSettings];
    NativeStatusProbe *avatarStatus=NativeStatusProbe.new;avatar.saveStatus=(id)avatarStatus;
    NativeStatusProbe *toggle=NativeStatusProbe.new;toggle.state=NSControlStateValueOff;
    NSBitmapImageRep *pixels=[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:2 pixelsHigh:2 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:8 bitsPerPixel:32];
    memset(pixels.bitmapData,255,16);NSURL *avatarURL=[NSURL fileURLWithPath:[root stringByAppendingPathComponent:@"avatar-source.png"]];
    VERIFY([[pixels representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToURL:avatarURL atomically:YES]);
    __block NSUInteger avatarFailures=0;avatar.settingSaveFailed=^(NSError *error){avatarFailures++;};
    VERIFY(![avatar importCustomAvatarAtURL:avatarURL]);VERIFY(MascotHasCustomAvatar());VERIFY([avatarStatus.stringValue hasPrefix:@"保存失败"]);VERIFY(avatar.previews==0);
    [avatar toggleAvatarRemoveBg:(id)toggle];VERIFY([avatarStatus.stringValue hasPrefix:@"保存失败"]);VERIFY(avatar.previews==0);
    [avatar clearCustomAvatar:nil];VERIFY([avatarStatus.stringValue hasPrefix:@"保存失败"]);VERIFY(avatar.previews==0);VERIFY(avatarFailures==3);
    [NSFileManager.defaultManager removeItemAtPath:avatarSettings.path error:NULL];
    VERIFY([avatar importCustomAvatarAtURL:avatarURL]);VERIFY([avatarStatus.stringValue hasPrefix:@"已导入"]);VERIFY(avatar.previews==1);
    [avatar toggleAvatarRemoveBg:(id)toggle];VERIFY([avatarStatus.stringValue hasPrefix:@"已恢复"]);VERIFY(avatar.previews==2);
    [avatar clearCustomAvatar:nil];VERIFY([avatarStatus.stringValue isEqual:@"已移除自定义头像"]);VERIFY(avatar.previews==3);
    [NSFileManager.defaultManager removeItemAtPath:root error:NULL];
    printf("Native domains: %lu checks passed; no visible windows, real clients, or input events\n",(unsigned long)domainChecks); return 0;
} }
