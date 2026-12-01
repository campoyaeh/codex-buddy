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
@property(nonatomic) BOOL sentBeforeReadback;
@property(nonatomic) NSUInteger readsAfterPaste;
@property(nonatomic) NSUInteger delayedPasteReads;
@property(nonatomic) IMAXSubmitResult submissionResult;
@property(nonatomic) BOOL consumesSubmission;
@property(nonatomic) NSUInteger delayedConsumptionChecks;
@property(nonatomic) NSUInteger consumptionChecks;
@property(nonatomic) NSUInteger submissionRequests;
@property(nonatomic) NSUInteger dispatchedPresses;
@property(nonatomic) NSUInteger menuPasteRequests;
@property(nonatomic) BOOL acceptsMenuPaste;
@property(nonatomic, copy) NSString *nativeValueAfterPIDPaste;
@property(nonatomic, copy) NSArray<NSNumber *> *submissionResults;
@property(nonatomic, strong) NSMutableArray<NSNumber *> *submissionAttemptTimes;
@end
@implementation NativeInjectionProbe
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
- (BOOL)writeSyncText:(NSString *)text element:(AXUIElementRef)element {
    if (self.acceptsAXWrite) self.nativeValue=text;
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
- (BOOL)syncSubmissionWasConsumed:(AXUIElementRef)element pid:(pid_t)pid window:(id)window {
    self.consumptionChecks++;
    return self.consumesSubmission && self.consumptionChecks>self.delayedConsumptionChecks;
}
- (BOOL)pasteSyncTextUsingMenu:(NSString *)text pid:(pid_t)pid context:(IMAttachmentReplayContext *)context {
    self.menuPasteRequests++;
    if (self.acceptsMenuPaste) self.nativeValue=text;
    return self.acceptsMenuPaste;
}
- (NSPasteboard *)syncPasteboard { return self.privateBoard; }
- (void)showPanelAndFocus:(BOOL)focus { self.failurePresentations++; NSCAssert(!focus,@"Failure must not steal keyboard focus"); }
- (void)updateHeaderSummaryLabelForText:(NSString *)text { }
- (void)updatePlaceholderVisibility { }
- (void)refreshHistoryQuickPillAppearance { }
- (void)rebuildAttachmentStripUI { }
- (void)adjustHeightToFitContentAnimated:(BOOL)animated { }
- (void)captureCurrentInputToHistoryAsSent:(BOOL)sent markUnreadAlert:(BOOL)alert endSession:(BOOL)end {
    if (sent) self.sentRecords++; else self.unsentRecords++;
}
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
    probe.inputFocused=YES;probe.targetApplicationFrontmost=YES;probe.nativeValue=@"";probe.lastSyncedToTargetText=@"";
    probe.hasLocalEditsPendingSync=YES;probe.acceptsPaste=YES;probe.acceptsTextEvents=YES;
    probe.submissionResult=IMAXSubmitDispatched;probe.consumesSubmission=YES;
    probe.privateBoard=NSPasteboard.pasteboardWithUniqueName;
    [probe.privateBoard clearContents];[probe.privateBoard setString:@"original user clipboard" forType:NSPasteboardTypeString];
    return probe;
}
static NativeInjectionProbe *InjectionFixture(NSString *text) { return InjectionFixtureForClass(NativeInjectionProbe.class,text); }
@interface NativeDraftPanelProbe : NSObject
@property(nonatomic, getter=isVisible) BOOL visible;
@end
@implementation NativeDraftPanelProbe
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
    NSString *settingsPath=[root stringByAppendingPathComponent:@"settings.json"];
    [@{@"duration":@8,@"theme":@99,@"style":@0,@"styleVersion":@2,@"disabledProviders":@[@"cursor",@1],@"extensionKey":@"kept"} writeToFile:[root stringByAppendingPathComponent:@"unused.plist"] atomically:YES];
    NSData *old=[NSJSONSerialization dataWithJSONObject:@{@"duration":@8,@"theme":@99,@"style":@0,@"styleVersion":@2,@"disabledProviders":@[@"cursor",@1],@"extensionKey":@"kept"} options:0 error:NULL]; [old writeToFile:settingsPath atomically:YES];
    SettingsStore *settings=[[SettingsStore alloc] initWithDirectory:root];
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
        IMAttachmentReplayContext *context=IMAttachmentReplayContext.new;context.pasteboard=pb;context.snapshot=IMSnapshotPasteboard(pb);context.attachments=@[att];context.ownedChangeCount=-1;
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
    SpinFor(1.2);VERIFY(firstChain.cleaned && secondChain.cleaned);VERIFY([[chainBoard stringForType:NSPasteboardTypeString] isEqual:@"original-copy"]);VERIFY(IMActiveAttachmentReplays()[chainBoard.name]==nil);[chainBoard releaseGlobally];
    NSPasteboard *handoffBoard=NSPasteboard.pasteboardWithUniqueName;[handoffBoard clearContents];[handoffBoard setString:@"original-before-cancel" forType:NSPasteboardTypeString];
    IMAttachmentReplayContext *priorOwner=IMBeginAttachmentReplay(handoffBoard,@[]);[handoffBoard clearContents];[handoffBoard setString:@"first-attachment" forType:NSPasteboardTypeString];priorOwner.ownedChangeCount=handoffBoard.changeCount;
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
    session.syncInFlight=YES;session.syncInFlightStartedAt=NSProcessInfo.processInfo.systemUptime;
    [session cancelSyncSession];VERIFY(!session.syncInFlight);VERIFY(![NSFileManager.defaultManager fileExistsAtPath:cancelled.fileURL.path]);
    InputMirrorAttachment *timedOut=temporary(@"session-timeout.txt");session.syncAttachmentContext=[session attachmentContextForAttachments:@[timedOut]];
    session.syncInFlight=YES;session.syncInFlightStartedAt=NSProcessInfo.processInfo.systemUptime-6;
    VERIFY(![session isSyncCurrentlyInFlight]);VERIFY(![NSFileManager.defaultManager fileExistsAtPath:timedOut.fileURL.path]);
    InputMirrorAttachment *stopped=temporary(@"session-stop.txt");session.syncAttachmentContext=[session attachmentContextForAttachments:@[stopped]];
    [session stopMonitoring];VERIFY(![NSFileManager.defaultManager fileExistsAtPath:stopped.fileURL.path]);
    InputMirrorAttachment *busyPending=temporary(@"busy-pending.txt");[session.pendingAttachmentList addObject:busyPending];
    session.previewMode=YES;session.targetElement=AXUIElementCreateApplication(123);session.syncInFlight=YES;session.syncInFlightStartedAt=NSProcessInfo.processInfo.systemUptime;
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
    interruptedReplay.ownedChangeCount=attachmentBoard.changeCount;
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
    VERIFY([unacknowledged.syncStatusMessage containsString:@"未确认清空"] && [unacknowledged.syncStatusMessage containsString:@"避免重发"]);
    VERIFY(!unacknowledged.explicitlyDismissedUntilUserAction && unacknowledged.sendCloseCooldownUntil==0 && unacknowledged.dismissedElement==NULL);
    [unacknowledged.privateBoard releaseGlobally];
    NativeInjectionProbe *disabled=InjectionFixture(@"发送按钮禁用时禁止盲发回车");disabled.submissionResult=IMAXSubmitDisabled;
    [disabled syncAndSend];VERIFY(SpinUntil(1.5,^BOOL{return !disabled.syncInFlight;}));
    VERIFY(disabled.submissionRequests==5 && disabled.returnKeys==0 && disabled.dispatchedPresses==0 && disabled.sentRecords==0 && disabled.consumptionChecks==0);
    VERIFY([disabled.textView.string isEqualToString:@"发送按钮禁用时禁止盲发回车"] && disabled.unsyncedDrafts.count==1);
    VERIFY(disabled.submissionAttemptTimes.lastObject.doubleValue-disabled.submissionAttemptTimes.firstObject.doubleValue>=0.18);
    VERIFY(!disabled.explicitlyDismissedUntilUserAction);VERIFY(disabled.failurePresentations==1);
    [disabled.privateBoard releaseGlobally];
    NativeInjectionProbe *enabling=InjectionFixture(@"按钮异步启用后只提交一次");
    enabling.submissionResults=@[@(IMAXSubmitDisabled),@(IMAXSubmitDisabled),@(IMAXSubmitDisabled),@(IMAXSubmitDispatched)];
    [enabling syncAndSend];VERIFY(SpinUntil(1.5,^BOOL{return !enabling.syncInFlight;}));
    VERIFY(enabling.submissionRequests==4 && enabling.dispatchedPresses==1 && enabling.returnKeys==0 && enabling.sentRecords==1);
    VERIFY(enabling.submissionAttemptTimes.lastObject.doubleValue-enabling.submissionAttemptTimes.firstObject.doubleValue>=0.12);
    [enabling.privateBoard releaseGlobally];
    NativeInjectionProbe *notDispatched=InjectionFixture(@"明确未投递时仅回退一次回车");notDispatched.submissionResult=IMAXSubmitNotDispatched;
    [notDispatched syncAndSend];VERIFY(SpinUntil(1.5,^BOOL{return !notDispatched.syncInFlight;}));
    VERIFY(notDispatched.submissionRequests==1 && notDispatched.dispatchedPresses==0 && notDispatched.returnKeys==1 && notDispatched.sentRecords==1);
    [notDispatched.privateBoard releaseGlobally];
    NativeInjectionProbe *delayedNotConsumed=InjectionFixture(@"再次回车不得重入发送");delayedNotConsumed.consumesSubmission=NO;
    [delayedNotConsumed syncAndSend];VERIFY(SpinUntil(1,^BOOL{return delayedNotConsumed.submissionRequests==1;}));
    [delayedNotConsumed syncAndSend];[delayedNotConsumed syncAndSend];
    VERIFY(SpinUntil(3,^BOOL{return !delayedNotConsumed.syncInFlight;}));
    VERIFY(delayedNotConsumed.pasteKeys==1 && delayedNotConsumed.submissionRequests==1 && delayedNotConsumed.dispatchedPresses==1 && delayedNotConsumed.returnKeys==0);
    VERIFY(delayedNotConsumed.sentRecords==0 && delayedNotConsumed.textView.string.length>0);
    [delayedNotConsumed.privateBoard releaseGlobally];
    // PID paste may fall back to menu once only if the first route left text entirely unchanged.
    NativeInjectionProbe *menuRecovery=InjectionFixture(@"菜单回退只允许一次");menuRecovery.acceptsPaste=NO;menuRecovery.acceptsMenuPaste=YES;
    [menuRecovery syncAndSend];VERIFY(SpinUntil(1.5,^BOOL{return !menuRecovery.syncInFlight;}));
    VERIFY(menuRecovery.pasteKeys==1 && menuRecovery.menuPasteRequests==1 && menuRecovery.sentRecords==1);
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
    VERIFY([failed.syncStatusMessage containsString:@"草稿已保留"] && failed.failurePresentations==1);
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
    // Native query injection failure leaves a retryable draft and never confirms with Return.
    NativeInjectionProbe *nativeFailure=InjectionFixture(@"/new");nativeFailure.acceptsTextEvents=NO;
    NSString *failedNativeDraftKey=[nativeFailure currentDraftKey];
    [nativeFailure flushLocalEditsToTargetAndSend:NO forceKeystrokeEvents:YES triggerLocation:0 autoConfirmSelection:YES attachments:@[]];
    VERIFY(SpinUntil(1.5,^BOOL{return !nativeFailure.syncInFlight;}));
    VERIFY(nativeFailure.textEvents==3 && nativeFailure.returnKeys==0 && nativeFailure.sentRecords==0);
    VERIFY(nativeFailure.hasUnsyncedEdits && nativeFailure.unsyncedDrafts.count==1);
    VERIFY([nativeFailure.textView.string isEqualToString:@"/new"]);
    VERIFY([nativeFailure validDraftForKey:failedNativeDraftKey currentTargetText:@""]!=nil);
    VERIFY([nativeFailure.syncStatusMessage containsString:@"草稿已保留"]);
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
    recovery.lastExternalReturnTime=NSProcessInfo.processInfo.systemUptime;
    VERIFY(ReconcileDraft(recovery,@"",@"v2|strong|com.openai.codex|chat:C",YES));
    VERIFY(recovery.textView.string.length==0 && recovery.unsyncedDrafts[recoveryKey]==nil && recovery.latestLocalRevisionContextKey.length==0);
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
    VERIFY([coldStrong.textView.string isEqualToString:coldLatest.text] && [coldStrong.activeSessionHistoryID isEqualToString:coldLatest.identifier]);
    VERIFY(coldStrong.hasUnsyncedEdits && coldStrong.unsyncedDrafts.count==1);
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
    controller.syncSessionGeneration=7;controller.syncInFlight=YES;[controller handleActiveSpaceChange];VERIFY(controller.syncSessionGeneration>7);VERIFY(!controller.syncInFlight);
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
