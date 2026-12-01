// Test-only integration runner. Every AX/input target is the hard-allowlisted receiver below.
// Uses the production controller, reconciliation and history code; no transport overrides.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wnullability-completeness"
#import "../Sources/InputMirror.m"
#pragma clang diagnostic pop

static NSString *const QAReceiverID = @"org.foreman.tests.MirrorQAHost";
static NSString *const QADriverID = @"org.foreman.tests.MirrorTransportProbe";
static const NSUInteger QARequiredRuns = 20;
static NSString *qaDirectory;
static pid_t qaPID;
static NSUInteger commandSequence;
static NSMutableArray<NSDictionary *> *observations, *priorAttempts;
static NSString *currentScenario, *currentPhase;
static NSUInteger currentRun;
static NSTimeInterval currentStart;
static BOOL currentTrialActive, currentControllerExecuted;
static InputMirrorController *activeMirror;
static NSArray *initialClipboardSnapshot, *trialClipboardSnapshot;
static NSInteger ownedClipboardChangeCount = -1;

static NSArray<NSString *> *QAScenarios(void) {
    return @[@"codex-fixture-160", @"dual-button-queue", @"strong-context-reconcile",
             @"weak-empty-isolation", @"clipboard-full-restore", @"single-paste-literals"];
}
static void Pump(NSTimeInterval seconds) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:seconds];
    do { [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.005]]; }
    while (end.timeIntervalSinceNow > 0);
}
static BOOL SaveJSON(id value, NSString *path) {
    NSData *data=[NSJSONSerialization dataWithJSONObject:value options:NSJSONWritingPrettyPrinted error:NULL];
    return data && [data writeToFile:path options:NSDataWritingAtomic error:NULL];
}
static NSDictionary *ReadJSONFile(NSString *path) {
    NSData *data=[NSData dataWithContentsOfFile:path];
    id value=data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    return [value isKindOfClass:NSDictionary.class] ? value : nil;
}
static void Fail(NSString *name, NSString *reason) {
    @throw [NSException exceptionWithName:name reason:reason userInfo:nil];
}
static NSDictionary *FrontMetadata(void) {
    NSUInteger completed=0;
    for (NSDictionary *row in observations)
        if ([row[@"scenario"] isEqual:currentScenario] && [row[@"trial_completed"] boolValue]) completed++;
    return @{@"front_pid":@(NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier),
             @"driver_pid":@(NSProcessInfo.processInfo.processIdentifier), @"receiver_pid":@(qaPID),
             @"current_scenario":currentScenario ?: @"startup", @"current_run":@(currentRun),
             @"current_scenario_completed":@(completed), @"phase":currentPhase ?: @"startup"};
}
static void RequireOwnedForeground(void) {
    pid_t front=NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
    if (front!=qaPID && front!=NSProcessInfo.processInfo.processIdentifier)
        Fail(@"QAUserInterrupted",@"Foreground changed outside the two test processes; stopped without retaking focus");
}
static void RequireReceiver(BOOL front) {
    NSRunningApplication *app=qaPID>0 ? [NSRunningApplication runningApplicationWithProcessIdentifier:qaPID] : nil;
    if (!app || ![app.bundleIdentifier isEqual:QAReceiverID])
        Fail(@"QAReceiverGuard",@"The fixed test receiver is unavailable; no input was posted");
    if (front && NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier!=qaPID)
        Fail(@"QAUserInterrupted",@"Test receiver is no longer foreground; stopped without retaking focus");
}
static void GuardedPump(NSTimeInterval seconds) { Pump(seconds); RequireOwnedForeground(); }
static NSDictionary *Command(NSDictionary *fields) {
    RequireReceiver(NO); RequireOwnedForeground();
    NSMutableDictionary *command=[fields mutableCopy];
    command[@"id"]=[NSString stringWithFormat:@"%lu",(unsigned long)++commandSequence];
    if (!SaveJSON(command,[qaDirectory stringByAppendingPathComponent:@"command.json"])) Fail(@"QAHostIPC",@"Cannot write test command");
    NSTimeInterval deadline=NSProcessInfo.processInfo.systemUptime+4;
    do {
        GuardedPump(0.015);
        NSDictionary *result=ReadJSONFile([qaDirectory stringByAppendingPathComponent:@"response.json"]);
        if ([result[@"id"] isEqual:command[@"id"]]) {
            if ([result[@"error"] length]) Fail(@"QAHostJS",@"The isolated receiver returned a JavaScript error");
            return [result[@"value"] isKindOfClass:NSDictionary.class] ? result[@"value"] : @{};
        }
    } while (NSProcessInfo.processInfo.systemUptime<deadline);
    Fail(@"QAHostTimeout",@"Test receiver IPC timed out"); return nil;
}
static NSDictionary *Snapshot(void) { return Command(@{@"action":@"snapshot"}); }
static id FocusedInput(void) {
    RequireReceiver(YES);
    AXUIElementRef app=IMAxCreateApplication(qaPID,0.12);
    id node=IMAxCopyAttribute(app,kAXFocusedUIElementAttribute);
    if(app)CFRelease(app);
    for(NSUInteger depth=0;node && depth<6;depth++) {
        if(IMAxIsEditableElement((__bridge AXUIElementRef)node))return node;
        node=IMAxCopyAttribute((__bridge AXUIElementRef)node,kAXParentAttribute);
    }
    return nil;
}
static void ActivateReceiverFromOwnProcess(void) {
    RequireOwnedForeground(); RequireReceiver(NO);
    if(NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier==qaPID)return;
    // The only automatic focus handoff is from this driver to its own allowlisted receiver.
    [[NSRunningApplication runningApplicationWithProcessIdentifier:qaPID] activateWithOptions:NSApplicationActivateIgnoringOtherApps];
    NSTimeInterval deadline=NSProcessInfo.processInfo.systemUptime+0.5;
    do { GuardedPump(0.02); } while(NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier!=qaPID && NSProcessInfo.processInfo.systemUptime<deadline);
    RequireReceiver(YES);
}
static id Prepare(NSDictionary *configuration) {
    currentPhase=@"prepare";
    ActivateReceiverFromOwnProcess();
    NSMutableDictionary *command=[configuration mutableCopy];command[@"action"]=@"setup";
    Command(command);
    // First configuration/navigation may transfer focus between the two test apps once.
    ActivateReceiverFromOwnProcess();
    Command(@{@"action":@"focus"});
    id input=nil;
    for(NSUInteger attempt=0;attempt<5 && !input;attempt++) { GuardedPump(0.025);input=FocusedInput(); }
    if(!input)Fail(@"QAFixtureInputMissing",@"No editable test receiver input was exposed");
    return input;
}
static NSDictionary *InputSource(void) {
    TISInputSourceRef source=TISCopyCurrentKeyboardInputSource();
    if(!source)return @{};
    NSString *identifier=(__bridge NSString *)TISGetInputSourceProperty(source,kTISPropertyInputSourceID);
    NSString *name=(__bridge NSString *)TISGetInputSourceProperty(source,kTISPropertyLocalizedName);
    NSDictionary *result=@{@"id":identifier ?: @"unknown",@"name":name ?: @""};
    CFRelease(source);return result;
}
static BOOL IsWeChatPinyin(NSDictionary *source) {
    NSString *identifier=[source[@"id"] lowercaseString], *name=source[@"name"];
    return [identifier containsString:@"wetype"] || [identifier containsString:@"weixin"] ||
           [identifier containsString:@"wechat"] || [name containsString:@"微信"];
}
static void SeedClipboard(void) {
    NSPasteboard *board=NSPasteboard.generalPasteboard;
    if(ownedClipboardChangeCount>=0 && board.changeCount!=ownedClipboardChangeCount) {
        ownedClipboardChangeCount=-1;
        Fail(@"QAUserClipboardChanged",@"Clipboard changed outside the trial; preserved the newer contents");
    }
    NSPasteboardItem *first=NSPasteboardItem.new,*second=NSPasteboardItem.new;
    [first setString:@"T6 original first item" forType:NSPasteboardTypeString];
    [first setData:[@"<b>T6 original HTML</b>" dataUsingEncoding:NSUTF8StringEncoding] forType:NSPasteboardTypeHTML];
    [first setData:[NSData dataWithBytes:"\0\1\2\3" length:4] forType:@"org.foreman.tests.original-binary"];
    [second setString:@"T6 original second item" forType:NSPasteboardTypeString];
    [second setData:[@"second opaque type" dataUsingEncoding:NSUTF8StringEncoding] forType:@"org.foreman.tests.second-type"];
    [board clearContents];
    if(![board writeObjects:@[first,second]])Fail(@"QAClipboardWrite",@"Cannot seed isolated clipboard fixture");
    ownedClipboardChangeCount=board.changeCount;
    trialClipboardSnapshot=IMSnapshotPasteboard(board);
}
static BOOL VerifyTrialClipboard(void) {
    NSArray *actual=IMSnapshotPasteboard(NSPasteboard.generalPasteboard);
    BOOL equal=[actual isEqual:trialClipboardSnapshot];
    if(equal)ownedClipboardChangeCount=NSPasteboard.generalPasteboard.changeCount;
    else {
        ownedClipboardChangeCount=-1;
        Fail(@"QAClipboardChanged",@"Complete clipboard fixture was not restored; stopped without overwriting it");
    }
    return equal;
}
static InputMirrorController *NewMirror(void) {
    NSString *directory=[qaDirectory stringByAppendingPathComponent:[@"mirror-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    InputMirrorController *mirror=[[InputMirrorController alloc] initWithDataDirectory:directory];
    mirror.defaultsKeyPrefix=@"MirrorT6Probe";
    mirror.overrideSkillsForTesting=@[];mirror.overrideMentionsForTesting=@[];mirror.overrideSlashCommandsForTesting=@[];
    mirror.overrideWorkspaceRootForTesting=[qaDirectory stringByAppendingPathComponent:@"workspace-fixture"];
    mirror.targetAppName=@"Codex compatibility fixture (MirrorQAHost)";
    activeMirror=mirror;return mirror;
}
static NSString *BindMirror(InputMirrorController *mirror,id input) {
    RequireReceiver(YES);
    NSString *key=IMAXDraftContextKey(qaPID,(__bridge AXUIElementRef)input);
    if(!key.length)Fail(@"QAScopeUnavailable",@"Receiver did not expose a scope key");
    NSString *native=IMAxReadTextValue((__bridge AXUIElementRef)input,NULL) ?: @"";
    BOOL same=mirror.targetElement && CFEqual(mirror.targetElement,(__bridge CFTypeRef)input);
    mirror.incomingDraftContextKey=key;
    [mirror reconcileExternalFocusText:native selection:NSMakeRange(native.length,0)
        bundleID:QAReceiverID appName:@"Codex compatibility fixture (MirrorQAHost)" pid:qaPID appIcon:nil sameTarget:same];
    if(mirror.targetElement)CFRelease(mirror.targetElement);
    mirror.targetElement=(AXUIElementRef)CFRetain((__bridge CFTypeRef)input);
    mirror.targetWindow=IMAXFocusedWindowForPID(qaPID);mirror.weakScopeContinuityLost=NO;
    return key;
}
static void StageLocal(InputMirrorController *mirror,NSString *text) {
    mirror.textView.string=text;
    [mirror.textView setSelectedRange:NSMakeRange(text.length,0)];
    [mirror textDidChange:[NSNotification notificationWithName:NSTextDidChangeNotification object:mirror.textView]];
}
static void FinishMirror(void) {
    if(!activeMirror)return;
    // Cancelling can restore the production context's clipboard synchronously. Transfer
    // that known ownership only when it still held our exact seeded fixture beforehand.
    IMAttachmentReplayContext *replay=activeMirror.syncAttachmentContext;
    NSPasteboard *board=NSPasteboard.generalPasteboard;
    BOOL ownedReplay=replay && !replay.cleaned && replay.pasteboard==board &&
        replay.ownedChangeCount>=0 && board.changeCount==replay.ownedChangeCount &&
        [replay.snapshot isEqual:trialClipboardSnapshot];
    [activeMirror.liveSyncTimer invalidate];activeMirror.liveSyncTimer=nil;
    [activeMirror cancelSyncSession];[activeMirror.panel orderOut:nil];[activeMirror clearTargetElement];
    if(ownedReplay && [IMSnapshotPasteboard(board) isEqual:trialClipboardSnapshot])
        ownedClipboardChangeCount=board.changeCount;
    activeMirror=nil;
}
static BOOL HasUnsentHistory(InputMirrorController *mirror,NSString *text,NSString *scope,BOOL persisted) {
    if(!persisted) {
        for(InputMirrorHistoryEntry *entry in mirror.historyEntries)
            if([entry.text isEqual:text] && !entry.wasSent && (!scope || [entry.scopeKey isEqual:scope]))return YES;
        return NO;
    }
    NSDictionary *stored=ReadJSONFile(mirror.historyStoragePath);
    for(NSDictionary *entry in stored[@"entries"])
        if([entry[@"text"] isEqual:text] && ![entry[@"wasSent"] boolValue] &&
           (!scope || [entry[@"scopeKey"] isEqual:scope]))return YES;
    return NO;
}
static NSDictionary *ControllerTrial(NSString *scenario) {
    BOOL dual=[scenario isEqual:@"dual-button-queue"];
    BOOL literal=[scenario isEqual:@"single-paste-literals"];
    NSDictionary *source=InputSource();
    if(literal && !IsWeChatPinyin(source))Fail(@"QAInputSourceMismatch",@"Literal group requires the existing WeChat Pinyin source; no source was changed");
    NSString *text=literal ? @"请使用 $qa-skill 检查 @fixtures/input.md，保留中文与 Emoji 👨‍💻 🐱\n- 第一项\n* 第二项\n+ 第三项\n最后一行。"
                          : @"中文🙂 镜像发送验证\n- 第一项\n第二行保持完整。";
    id input=Prepare(@{@"chat":@"controller-A",@"text":@"old receiver fixture",@"delay":@160,@"dual":@(dual)});
    SeedClipboard();
    InputMirrorController *mirror=NewMirror();BindMirror(mirror,input);StageLocal(mirror,text);
    if(literal) {
        [mirror.confirmedChipSet addObjectsFromArray:@[@"$qa-skill",@"@fixtures/input.md"]];
        mirror.confirmedChipAliases[@"$qa-skill"]=@[@"qa-skill"];
        mirror.confirmedChipAliases[@"@fixtures/input.md"]=@[@"fixtures/input.md"];
    }
    [mirror.panel makeKeyAndOrderFront:nil];GuardedPump(0.03);
    currentPhase=@"production-controller";currentControllerExecuted=YES;
    [mirror syncAndSend];
    NSTimeInterval deadline=NSProcessInfo.processInfo.systemUptime+8;
    do { GuardedPump(0.02); } while(mirror.syncInFlight && NSProcessInfo.processInfo.systemUptime<deadline);
    BOOL timedOut=mirror.syncInFlight;
    NSDictionary *snapshot=Snapshot();NSArray *sent=snapshot[@"submissions"] ?: @[];
    BOOL content=sent.count==1 && IMNormalizedSyncTextMatches(text,sent[0][@"text"],NSSet.set,@{});
    BOOL onlyOne=sent.count==1 && [snapshot[@"submissionAttempts"] unsignedIntegerValue]==1 &&
        [snapshot[@"blockedSubmissions"] unsignedIntegerValue]==0;
    BOOL singlePaste=[snapshot[@"pasteCount"] unsignedIntegerValue]==1 && [snapshot[@"lastPasteText"] isEqual:text];
    BOOL queue=!dual || [sent.firstObject[@"source"] isEqual:@"Queue"];
    BOOL clear=!mirror.hasUnsyncedEdits && mirror.textView.string.length==0;
    NSDictionary *diagnostics=[mirror.syncDiagnostics copy];
    FinishMirror();currentPhase=@"clipboard-verification";
    BOOL clipboard=VerifyTrialClipboard();
    BOOL passed=!timedOut && content && onlyOne && singlePaste && queue && clear && clipboard;
    return @{@"passed":@(passed),@"controller_executed":@YES,@"submission_count":@(sent.count),
        @"submission_attempts":snapshot[@"submissionAttempts"] ?: @0,@"blocked_submissions":snapshot[@"blockedSubmissions"] ?: @0,
        @"paste_count":snapshot[@"pasteCount"] ?: @0,@"single_literal_paste":@(singlePaste),
        @"content_equal":@(content),@"queue_selected":@(queue),@"mirror_cleared":@(clear),
        @"clipboard_full_snapshot_restored":@(clipboard),@"clipboard_items":@(trialClipboardSnapshot.count),
        @"timed_out":@(timedOut),@"input_source":source,@"diagnostics":diagnostics ?: @{}};
}
static NSDictionary *StrongScopeTrial(void) {
    id before=Prepare(@{@"chat":@"scope-A",@"text":@"A native v1",@"rebuild":@YES});
    NSUInteger beforeNavigation=[Snapshot()[@"hostNavigationSerial"] unsignedIntegerValue];
    InputMirrorController *mirror=NewMirror();NSString *keyA=BindMirror(mirror,before);
    NSString *v2=@"A本地最新v2：跨文档切换后必须完整恢复 🐱";
    StageLocal(mirror,v2);[mirror saveCurrentDraftIfNeeded];
    id middle=Prepare(@{@"chat":@"scope-B",@"text":@"B native independent"});
    NSString *keyB=BindMirror(mirror,middle);
    BOOL bRespected=[mirror.textView.string isEqual:@"B native independent"] && [Snapshot()[@"text"] isEqual:@"B native independent"];
    id after=Prepare(@{@"chat":@"scope-A",@"text":@"A native v1"});
    NSString *keyAfter=BindMirror(mirror,after);
    NSUInteger afterNavigation=[Snapshot()[@"hostNavigationSerial"] unsignedIntegerValue];
    BOOL strength=IMDraftScopeStrengthForKey(keyA)==IMDraftScopeStrong && IMDraftScopeStrengthForKey(keyB)==IMDraftScopeStrong;
    BOOL identities=[keyA isEqual:keyAfter] && ![keyA isEqual:keyB];
    BOOL restored=[mirror.textView.string isEqual:v2] && mirror.hasUnsyncedEdits;
    BOOL history=HasUnsentHistory(mirror,v2,keyA,YES);
    BOOL remount=afterNavigation>=beforeNavigation+2 && !CFEqual((__bridge CFTypeRef)before,(__bridge CFTypeRef)after);
    NSDictionary *result=@{@"passed":@(strength && identities && restored && history && bRespected && remount),
        @"controller_executed":@NO,@"production_reconcile":@YES,@"strong_scope":@(strength),
        @"same_a_scope_after_remount":@(identities),@"document_remounted":@(remount),
        @"navigation_count":@(afterNavigation-beforeNavigation),@"latest_v2_restored":@(restored),
        @"other_chat_native_respected":@(bRespected),@"real_history_persisted":@(history)};
    FinishMirror();return result;
}
static NSDictionary *WeakScopeTrial(void) {
    id before=Prepare(@{@"chat":@"weak-A",@"scope":@"weak",@"text":@"",@"rebuild":@YES});
    NSUInteger beforeNavigation=[Snapshot()[@"hostNavigationSerial"] unsignedIntegerValue];
    InputMirrorController *mirror=NewMirror();NSString *keyA=BindMirror(mirror,before);
    NSString *v2=@"未命名A的未发送正文：绝不能填入新空会话B";
    StageLocal(mirror,v2);[mirror saveCurrentDraftIfNeeded];
    id after=Prepare(@{@"chat":@"weak-B",@"scope":@"weak",@"text":@""});
    NSString *keyB=BindMirror(mirror,after);
    NSUInteger afterNavigation=[Snapshot()[@"hostNavigationSerial"] unsignedIntegerValue];
    BOOL weak=IMDraftScopeStrengthForKey(keyA)==IMDraftScopeWeak && IMDraftScopeStrengthForKey(keyB)==IMDraftScopeWeak;
    BOOL untouched=mirror.textView.string.length==0 && !mirror.hasUnsyncedEdits && [Snapshot()[@"text"] length]==0;
    BOOL archived=HasUnsentHistory(mirror,v2,nil,YES) && mirror.hasUnreadArchivedDraft;
    BOOL runtimeKey=[keyA isEqual:keyB];
    BOOL remount=afterNavigation>beforeNavigation && !CFEqual((__bridge CFTypeRef)before,(__bridge CFTypeRef)after);
    BOOL noPersistentScope=YES;
    for(NSDictionary *entry in ReadJSONFile(mirror.historyStoragePath)[@"entries"])
        if([entry[@"text"] isEqual:v2] && [entry[@"scopeKey"] length])noPersistentScope=NO;
    NSDictionary *result=@{@"passed":@(weak && untouched && archived && runtimeKey && remount && noPersistentScope),
        @"controller_executed":@NO,@"production_reconcile":@YES,@"weak_scope":@(weak),
        @"same_runtime_weak_bucket":@(runtimeKey),@"document_remounted":@(remount),
        @"new_empty_chat_untouched":@(untouched),@"real_unsent_history":@(archived),
        @"no_weak_scope_persisted":@(noPersistentScope),@"archive_hint_visible":@(mirror.hasUnreadArchivedDraft)};
    FinishMirror();return result;
}
static void RecordTrial(NSString *scenario,NSUInteger run,NSDictionary *details,BOOL completed) {
    NSMutableDictionary *row=[@{@"scenario":scenario,@"run":@(run),@"trial_completed":@(completed),
        @"passed":@NO,@"controller_executed":@(currentControllerExecuted),
        @"elapsed_ms":@((NSProcessInfo.processInfo.systemUptime-currentStart)*1000)} mutableCopy];
    [row addEntriesFromDictionary:details ?: @{}];[observations addObject:row];currentTrialActive=NO;
}
static NSDictionary *Summaries(void) {
    NSMutableDictionary *summary=NSMutableDictionary.new;
    for(NSString *scenario in QAScenarios()) {
        NSUInteger attempts=0,completed=0,successes=0,controllers=0;NSMutableArray *times=NSMutableArray.new;
        for(NSDictionary *row in observations)if([row[@"scenario"] isEqual:scenario]) {
            attempts++;controllers += [row[@"controller_executed"] boolValue];
            if([row[@"trial_completed"] boolValue]){completed++;successes += [row[@"passed"] boolValue];[times addObject:row[@"elapsed_ms"] ?: @0];}
        }
        [times sortUsingSelector:@selector(compare:)];
        summary[scenario]=@{@"required":@(QARequiredRuns),@"attempts_started":@(attempts),@"runs_completed":@(completed),
            @"controller_executions":@(controllers),@"successes":@(successes),@"passed_20_of_20":@(completed==QARequiredRuns && successes==QARequiredRuns),
            @"p95_ms":times.count ? times[(NSUInteger)ceil(times.count*.95)-1] : NSNull.null};
    }
    return summary;
}

@interface MirrorTransportProbe : NSObject <NSApplicationDelegate>
@property NSWindow *window;
@property NSTextField *label;
@property NSButton *button;
@property NSTask *host;
@property NSString *reportPath;
@end
@implementation MirrorTransportProbe
- (void)applicationDidFinishLaunching:(NSNotification *)note {
    self.window=[[NSWindow alloc] initWithContentRect:NSMakeRect(860,200,490,190)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
    self.window.title=@"Mirror T6 Regression Probe";
    NSMenu *menu=NSMenu.new;NSMenuItem *app=NSMenuItem.new;[menu addItem:app];app.submenu=NSMenu.new;
    [app.submenu addItemWithTitle:@"Quit Mirror Transport Probe" action:@selector(terminate:) keyEquivalent:@"q"];NSApp.mainMenu=menu;
    self.label=[NSTextField wrappingLabelWithString:@"20 trials per selected group, only against MirrorQAHost. Requires existing test accessibility authorization. Literal group uses the current WeChat Pinyin source."];
    self.label.frame=NSMakeRect(20,72,450,100);[self.window.contentView addSubview:self.label];
    self.button=[NSButton buttonWithTitle:@"Run selected T6 groups" target:self action:@selector(runProbe:)];
    self.button.frame=NSMakeRect(20,20,260,36);[self.window.contentView addSubview:self.button];
    [self.window makeKeyAndOrderFront:nil];[NSApp activateIgnoringOtherApps:YES];
}
- (void)runProbe:(id)sender {
    if(!self.button.enabled)return;
    self.button.enabled=NO;observations=NSMutableArray.new;priorAttempts=NSMutableArray.new;
    currentTrialActive=NO;currentScenario=@"startup";currentPhase=@"configuration";currentRun=0;qaPID=0;commandSequence=0;
    qaDirectory=[NSTemporaryDirectory() stringByAppendingPathComponent:[@"foreman-mirror-t6-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    [NSFileManager.defaultManager createDirectoryAtPath:[qaDirectory stringByAppendingPathComponent:@"workspace-fixture"] withIntermediateDirectories:YES attributes:nil error:NULL];
    NSDictionary *config=ReadJSONFile([NSBundle.mainBundle pathForResource:@"probe-config" ofType:@"json"]);
    self.reportPath=config[@"report_path"];
    NSMutableDictionary *extra=NSMutableDictionary.new;
    NSArray *selected=[config[@"scenarios"] isKindOfClass:NSArray.class] ? config[@"scenarios"] : QAScenarios();
    initialClipboardSnapshot=nil;trialClipboardSnapshot=nil;ownedClipboardChangeCount=-1;
    @try {
        if(![NSBundle.mainBundle.bundleIdentifier isEqual:QADriverID])Fail(@"QADriverGuard",@"Unexpected probe bundle");
        if(!self.reportPath.length || [self.reportPath.lastPathComponent hasPrefix:@"M1-"])Fail(@"QAConfig",@"A new T6 report path is required");
        if(![config[@"source_hash"] length] || [config[@"required_runs"] unsignedIntegerValue]!=QARequiredRuns)Fail(@"QAConfig",@"Source manifest or fixed 20-trial contract is missing");
        for(id scenario in selected)if(![QAScenarios() containsObject:scenario])Fail(@"QAConfig",@"Unknown scenario in signed configuration");
        [NSFileManager.defaultManager createDirectoryAtPath:self.reportPath.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL];
        NSDictionary *previous=ReadJSONFile(self.reportPath);
        if(previous && [config[@"resume"] boolValue] && [previous[@"source_hash"] isEqual:config[@"source_hash"]]) {
            [observations addObjectsFromArray:previous[@"observations"] ?: @[]];
            [priorAttempts addObjectsFromArray:previous[@"prior_attempts"] ?: @[]];
        } else if(previous) {
            NSString *archive=[self.reportPath stringByAppendingFormat:@".previous-%@.json",NSUUID.UUID.UUIDString];
            SaveJSON(previous,archive);extra[@"previous_report_archive"]=archive;
        }
        // Preserve only complete same-source 20/20 groups. Retried partial/failed groups remain raw evidence.
        NSDictionary *previousSummary=Summaries();
        for(NSString *scenario in selected)if(![previousSummary[scenario][@"passed_20_of_20"] boolValue]) {
            NSArray *rows=[observations filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *row,NSDictionary *bindings){return [row[@"scenario"] isEqual:scenario];}]];
            [priorAttempts addObjectsFromArray:rows];[observations removeObjectsInArray:rows];
        }
        extra[@"accessibility_trusted_at_start"]=@(AXIsProcessTrusted());
        if(!AXIsProcessTrusted())Fail(@"QAAccessibilityRequired",@"Test probe accessibility is off; no permission request was made");
        initialClipboardSnapshot=IMSnapshotPasteboard(NSPasteboard.generalPasteboard);
        ownedClipboardChangeCount=NSPasteboard.generalPasteboard.changeCount;
        NSString *hostExecutable=config[@"host_executable"];
        NSBundle *hostBundle=[NSBundle bundleWithPath:[[hostExecutable stringByDeletingLastPathComponent] stringByDeletingLastPathComponent].stringByDeletingLastPathComponent];
        if(![hostBundle.bundleIdentifier isEqual:QAReceiverID])Fail(@"QAReceiverGuard",@"Configured executable is not the fixed test host");
        self.host=NSTask.new;self.host.executableURL=[NSURL fileURLWithPath:hostExecutable];
        NSMutableDictionary *environment=[NSProcessInfo.processInfo.environment mutableCopy];environment[@"MIRROR_QA_DIRECTORY"]=qaDirectory;self.host.environment=environment;
        NSError *launchError=nil;
        if(![self.host launchAndReturnError:&launchError])Fail(@"QAHostLaunch",@"Cannot launch the isolated receiver");
        qaPID=self.host.processIdentifier;
        NSTimeInterval readyDeadline=NSProcessInfo.processInfo.systemUptime+8;NSDictionary *ready=nil;
        do {GuardedPump(0.025);ready=ReadJSONFile([qaDirectory stringByAppendingPathComponent:@"host-ready.json"]);}while(!ready && NSProcessInfo.processInfo.systemUptime<readyDeadline);
        if([ready[@"pid"] intValue]!=qaPID || ![ready[@"bundle"] isEqual:QAReceiverID])Fail(@"QAReceiverGuard",@"Receiver readiness did not match the launched process");
        RequireReceiver(NO);
        AXUIElementRef hostAX=IMAxCreateApplication(qaPID,0.12);
        if(hostAX){AXUIElementSetAttributeValue(hostAX,CFSTR("AXManualAccessibility"),kCFBooleanTrue);CFRelease(hostAX);}
        for(NSString *scenario in selected) {
            if([Summaries()[scenario][@"passed_20_of_20"] boolValue])continue;
            for(NSUInteger run=1;run<=QARequiredRuns;run++) {
                currentScenario=scenario;currentRun=run;currentStart=NSProcessInfo.processInfo.systemUptime;
                currentPhase=@"prepare";currentControllerExecuted=NO;currentTrialActive=YES;
                self.label.stringValue=[NSString stringWithFormat:@"%@ · %lu/20",scenario,(unsigned long)run];
                RequireOwnedForeground();
                NSDictionary *details=[scenario isEqual:@"strong-context-reconcile"] ? StrongScopeTrial() :
                    [scenario isEqual:@"weak-empty-isolation"] ? WeakScopeTrial() : ControllerTrial(scenario);
                RecordTrial(scenario,run,details,YES);
                NSMutableDictionary *checkpoint=[@{@"schema":@2,@"source_version":config[@"source_version"] ?: @"",
                    @"source_hash":config[@"source_hash"],@"source_manifest":config[@"source_manifest"] ?: @{},
                    @"observations":observations,@"prior_attempts":priorAttempts,@"summary":Summaries(),@"checkpoint":@YES} mutableCopy];
                SaveJSON(checkpoint,self.reportPath);
            }
        }
    } @catch(NSException *exception) {
        extra[@"blocked"]=@{@"name":exception.name,@"reason":exception.reason ?: @"",@"foreground":FrontMetadata()};
        if(currentTrialActive)RecordTrial(currentScenario,currentRun,@{@"interrupted":@YES,@"phase":currentPhase ?: @"unknown",@"front_state":FrontMetadata()},NO);
    } @finally {
        FinishMirror();
        BOOL clipboardRestored=NO;
        if(initialClipboardSnapshot && ownedClipboardChangeCount>=0 && NSPasteboard.generalPasteboard.changeCount==ownedClipboardChangeCount) {
            IMRestorePasteboardSnapshot(NSPasteboard.generalPasteboard,initialClipboardSnapshot);
            clipboardRestored=[IMSnapshotPasteboard(NSPasteboard.generalPasteboard) isEqual:initialClipboardSnapshot];
        }
        if(self.host.running){[self.host terminate];}
        NSDictionary *summary=Summaries();BOOL passed=YES;
        for(NSString *scenario in QAScenarios())passed=passed && [summary[scenario][@"passed_20_of_20"] boolValue];
        NSMutableDictionary *report=[@{@"schema":@2,@"phase":@"T6",@"receiver_bundle":QAReceiverID,@"driver_bundle":QADriverID,
            @"receiver_pid":@(qaPID),@"driver_pid":@(NSProcessInfo.processInfo.processIdentifier),
            @"source_version":config[@"source_version"] ?: @"",@"source_hash":config[@"source_hash"] ?: @"",
            @"source_manifest":config[@"source_manifest"] ?: @{},@"required_runs_per_group":@(QARequiredRuns),
            @"selected_scenarios":selected,@"observations":observations,@"prior_attempts":priorAttempts,@"summary":summary,
            @"all_required_groups_passed":@(passed),@"real_codex_accessed":@NO,@"input_source_changed":@NO,
            @"input_source":InputSource(),@"initial_clipboard_fully_restored":@(clipboardRestored),
            @"test_data_directory":qaDirectory,@"signing_identity":config[@"signing_identity"] ?: @"",
            @"limitations":@[@"Real WKWebView receiver, not Electron or real Codex",
                @"Literal delivery does not establish real Codex skill or file-reference activation",
                @"No physical hardware key-repeat trial and no permission requests",
                @"Current input source only; user foreground changes stop the run without retaking focus"]} mutableCopy];
        [report addEntriesFromDictionary:extra];
        BOOL saved=self.reportPath.length && SaveJSON(report,self.reportPath);
        self.label.stringValue=extra[@"blocked"] ? [NSString stringWithFormat:@"Stopped safely: %@",extra[@"blocked"][@"name"]] :
            [NSString stringWithFormat:@"Selected groups finished. All required 20/20 groups: %@. Report %@.",passed ? @"PASS" : @"incomplete",saved ? @"saved" : @"not saved"];
        self.button.enabled=YES;
        // Do not activate the driver after a user/system foreground change.
        pid_t front=NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
        if(front==NSProcessInfo.processInfo.processIdentifier || front==qaPID)[self.window orderFront:nil];
    }
}
@end
int main(void){@autoreleasepool{
    [NSApplication sharedApplication];[NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    MirrorTransportProbe *probe=MirrorTransportProbe.new;NSApp.delegate=probe;[NSApp run];
}return 0;}
