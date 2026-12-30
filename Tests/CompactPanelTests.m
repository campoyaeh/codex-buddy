// Included only by NativeTests. Exercise the real controls without launching clients.
static TaskButton *PanelAction(NSView *root, SEL action, NSString *title) {
    if ([root isKindOfClass:TaskButton.class]) {
        TaskButton *button = (id)root;
        if (button.action == action && (!title || [title isEqual:button.title])) return button;
    }
    for (NSView *child in root.subviews) {
        TaskButton *match = PanelAction(child,action,title);
        if (match) return match;
    }
    return nil;
}

@interface CompactPanelTestController : PanelController
@property(strong) NSPasteboard *testPasteboard;
@end
@implementation CompactPanelTestController
- (NSPasteboard *)conversationPasteboard { return self.testPasteboard; }
@end

static void CheckCompactPanel(void) {
    NSString *proof = NSProcessInfo.processInfo.environment[@"PANEL_PROOF"];
    NSCAssert(NSProcessInfo.processInfo.environment[@"TASK_PANEL_DATA_DIR"].length &&
              ![NSFileManager.defaultManager fileExistsAtPath:DataDirectory()], @"Use a new isolated test directory");
    NSCAssert([NSFileManager.defaultManager createDirectoryAtPath:DataDirectory() withIntermediateDirectories:YES
        attributes:nil error:NULL], @"Create isolated panel store");
    printf("AppKit preview version %s\n",UpdaterCurrentVersion().UTF8String);
    CompactPanelTestController *owner = CompactPanelTestController.new;
    owner.preview = YES;
    [owner applicationDidFinishLaunching:[NSNotification notificationWithName:NSApplicationDidFinishLaunchingNotification object:NSApp]];
    [owner.timer invalidate];
    FloatingPanel *panel = owner.panel;
    NSScrollView *(^list)(void) = ^{
        for (NSView *child in panel.contentView.subviews)
            if ([child isKindOfClass:NSScrollView.class]) return (NSScrollView *)child;
        return (NSScrollView *)nil;
    };
    void (^capture)(NSString *) = ^(NSString *name) {
        NSCAssert(NSEqualSizes(panel.contentView.bounds.size,panel.frame.size), @"Panel fits the window");
        if (proof.length) SaveForemanView(panel.contentView,[proof stringByAppendingPathComponent:[name stringByAppendingString:@".png"]]);
    };
    void (^press)(SEL,NSString *) = ^(SEL action, NSString *title) {
        TaskButton *button = PanelAction(panel.contentView,action,title);
        NSCAssert(button && button.enabled, @"Missing action %@ %@",NSStringFromSelector(action),title);
        [button performClick:nil];
    };
    NSDictionary *(^task)(NSString *,NSString *,NSString *) = ^(NSString *key,NSString *status,NSString *title) {
        return @{@"id":key,@"turn":@"turn",@"status":status,@"title":title,@"provider":@"codex",@"source":@"Codex"};
    };
    NSMutableDictionary *parent = [task(@"parent",@"running",@"整理项目文档与交付清单") mutableCopy];
    parent[@"subtasks"] = @[task(@"ask",@"waiting",@"确认发布范围"),task(@"test",@"completed",@"回归验证"),
                            task(@"scan",@"running",@"检查安装包签名和版本")];
    owner.tasks = @[task(@"input",@"waiting",@"确认首页改版方案"),task(@"done",@"completed",@"修复消息列表滚动问题"),parent];
    owner.collapsed = NO;
    panel.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    [owner rebuild];
    puts("Q1 load mixed tasks with a folded waiting child");
    NSCAssert(NSEqualSizes(panel.frame.size,NSMakeSize(264,130)) && !panel.canBecomeKeyWindow, @"Compact three-row frame");
    NSMutableSet *symbols = [NSMutableSet set];
    for (NSDictionary *entry in owner.tasks) {
        TaskButton *button = PanelAction(panel.contentView,@selector(openTask:),entry[@"title"]);
        NSCAssert([button.taskStatus isEqual:entry[@"status"]] && [button.accessibilityLabel containsString:StatusTitle(button.taskStatus)] &&
                  [button.toolTip containsString:StatusTitle(button.taskStatus)] && StatusIcon(button.taskStatus) &&
                  button.font.pointSize == 11 && NSHeight(button.frame) == 27 && NSMinX(button.frame) == 0, @"Accessible status icon and title");
        [symbols addObject:StatusSymbol(button.taskStatus)];
        for (NSView *other in button.superview.subviews) if (other != button)
            NSCAssert(!NSIntersectsRect(button.frame,other.frame), @"Title does not cover another control");
    }
    TaskButton *folded = PanelAction(panel.contentView,@selector(toggleSubtasks:),nil);
    NSCAssert(symbols.count == 3 && [folded.title isEqual:@"▸ 3"] && [folded.taskStatus isEqual:@"waiting"] &&
              [folded.toolTip containsString:@"待输入 1"] &&
              [owner.firstWaitingID isEqual:@"input"], @"Folded waiting detail and first waiting route");
    capture(@"Q1");
    printf("Q1 readback %.0fx%.0f waiting completed running, first=%s folded waiting=1\n",NSWidth(panel.frame),NSHeight(panel.frame),owner.firstWaitingID.UTF8String);

    panel.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    press(@selector(toggleSubtasks:),nil);
    puts("Q2 expand children in light appearance");
    for (NSDictionary *child in parent[@"subtasks"]) {
        TaskButton *button = PanelAction(panel.contentView,@selector(openTask:),child[@"title"]);
        NSCAssert([button.taskStatus isEqual:child[@"status"]] && NSHeight(button.frame) == 24, @"Child state");
    }
    NSCAssert(NSHeight(panel.frame)==210 && list().hasVerticalScroller == NO, @"Expanded geometry");
    capture(@"Q2");
    printf("Q2 readback child rows waiting completed running, height %.0f\n",NSHeight(panel.frame));

    press(@selector(toggleCollapsed:),nil);
    puts("Q3 collapse with mixed parent and child tasks");
    NSMutableArray *counts = NSMutableArray.array;
    for (NSTextField *label in panel.contentView.subviews) if ([label isKindOfClass:NSTextField.class]) {
        NSCAssert([label.stringValue isEqual:@"2"], @"Capsule only prints numbers");
        [counts addObject:label.accessibilityLabel];
    }
    NSCAssert(([counts isEqual:@[@"待输入 2",@"已完成 2",@"进行中 2"]]) && !owner.firstWaitingID &&
              NSEqualSizes(panel.frame.size,NSMakeSize(168,32)), @"Capsule includes every child once");
    capture(@"Q3");
    printf("Q3 readback %.0fx%.0f %s\n",NSWidth(panel.frame),NSHeight(panel.frame),[counts componentsJoinedByString:@" "].UTF8String);
    press(@selector(toggleCollapsed:),nil);
    NSCAssert([owner.expandedTasks containsObject:@"parent"], @"Retain disclosure state");
    press(@selector(toggleSubtasks:),nil);
    press(@selector(openTask:),parent[@"title"]);
    press(@selector(openTask:),@"修复消息列表滚动问题");
    PumpPartnerPreview(0.5);
    puts("Q4 open running then completed tasks in preview");
    NSCAssert(!ReadJSON(@"dismissed.json")[@"parent"] && [ReadJSON(@"dismissed.json")[@"done"] isEqual:@"turn:completed"] &&
              owner.tasks.count==2 && NSHeight(panel.frame)==100, @"Only completed is acknowledged");
    capture(@"Q4");
    printf("Q4 readback persisted done=%s, running retained, rows=%lu\n",[ReadJSON(@"dismissed.json")[@"done"] UTF8String],(unsigned long)owner.tasks.count);

    NSMutableArray *many = [NSMutableArray arrayWithArray:owner.tasks];
    for (NSUInteger i=0;i<10;i++) {
        NSString *key = [NSString stringWithFormat:@"长标题示例 %lu · 检查项目中所有界面状态和兼容性",(unsigned long)i];
        [many addObject:task(key,@"running",key)];
    }
    owner.tasks = many;
    [owner rebuild];
    NSCAssert(NSHeight(panel.frame)==280 && list().hasVerticalScroller, @"Eight rows before scrolling");
    NSView *last = list().documentView.subviews.lastObject;
    [last scrollRectToVisible:last.bounds];
    puts("Q5 scroll 12 rows to the last long title");
    NSCAssert(NSContainsRect(list().documentVisibleRect,last.frame) && NSMinY(list().documentVisibleRect)>0, @"Last row reachable");
    capture(@"Q5");
    printf("Q5 readback visible bottom %.0f last row bottom %.0f\n",NSMaxY(list().documentVisibleRect),NSMaxY(last.frame));

    owner.history = @[task(@"old",@"completed",@"查看归档对话")];
    press(@selector(selectList:),@"历史");
    puts("Q6 switch to history");
    TaskButton *history = PanelAction(panel.contentView,@selector(openTask:),@"查看归档对话");
    NSCAssert(history && !history.taskStatus && !owner.firstWaitingID && owner.historySearchField.superview, @"Neutral history with search");
    capture(@"Q6");
    puts("Q6 readback neutral history, search visible, no waiting action");
    owner.historySearchField.stringValue = @"无匹配";
    [owner controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:owner.historySearchField]];
    puts("Q7 search history for missing text");
    NSCAssert(!list() && owner.historyQuery.length, @"Empty search");
    capture(@"Q7");
    printf("Q7 readback query %s, zero rows\n",owner.historyQuery.UTF8String);
    owner.tasks = @[parent];
    press(@selector(selectList:),@"当前");
    owner.testPasteboard = [NSPasteboard pasteboardWithUniqueName];
    [owner.testPasteboard clearContents];
    [owner.testPasteboard setString:@"保留内容" forType:NSPasteboardTypeString];
    NSInteger initialChange = owner.testPasteboard.changeCount;
    NSString *uuid = @"01234567-89ab-cdef-0123-456789abcdef";
    NSString *target = [@"antigravity:" stringByAppendingString:uuid];
    NSDictionary *ag = @{@"id":target,@"provider":@"antigravity",@"status":@"completed",@"turn":@"a",@"title":@"检查项目计划"};
    NSCAssert(![PanelAction(panel.contentView,@selector(openTask:),parent[@"title"]).menu itemWithTitle:@"复制会话 ID"],
              @"Other providers cannot copy an Antigravity ID");
    owner.tasks = @[ag,parent];
    [owner handleAntigravityNavigationResult:NO task:ag row:nil needsPermission:YES];
    puts("Q8 return to current and simulate missing accessibility permission");
    NSCAssert(!owner.historyQuery.length && [owner.firstWaitingID isEqual:@"ask"] &&
              PanelAction(panel.contentView,@selector(requestAntigravityAccess:),nil) &&
              owner.antigravityNoticeTimer.valid && ![owner.antigravityNotice containsString:@"已复制"] &&
              owner.testPasteboard.changeCount == initialChange && !ReadJSON(@"dismissed.json")[target], @"No automatic copy or dismissal");
    capture(@"Q8");
    [owner.antigravityNoticeTimer fire];
    [owner handleAntigravityNavigationResult:NO task:ag row:nil needsPermission:YES];
    NSCAssert(!owner.antigravityNotice && !owner.antigravityNoticeTimer && NSHeight(panel.frame)==100, @"Permission hint does not return");
    printf("Q8 readback timed permission hint cleared on retry, clipboard unchanged, first=%s\n",owner.firstWaitingID.UTF8String);

    puts("Q13 simulate an unconfirmed result with permission and retry after timeout");
    [owner handleAntigravityNavigationResult:NO task:ag row:nil needsPermission:NO];
    NSCAssert([owner.antigravityNotice containsString:@"未定位"] && !owner.antigravityNeedsPermission, @"Search fallback");
    capture(@"Q13");
    PumpPartnerPreview(3.2);
    NSCAssert(!owner.antigravityNotice && !owner.antigravityNoticeTimer, @"Notice expires without user action");
    [owner handleAntigravityNavigationResult:NO task:ag row:nil needsPermission:NO];
    NSCAssert(!owner.antigravityNotice && !ReadJSON(@"dismissed.json")[target] &&
              owner.testPasteboard.changeCount == initialChange, @"No repeated hint, clipboard write or dismissal");
    puts("Q13 readback auto-expired, unconfirmed task retained, no repeated hint or clipboard change");
    puts("Q14 invoke the explicit copy item on the main task and let confirmation expire");
    NSMenu *menu = PanelAction(panel.contentView,@selector(openTask:),ag[@"title"]).menu;
    NSMenuItem *copy = [menu itemWithTitle:@"复制会话 ID"];
    NSCAssert(copy && copy.action == @selector(copyAntigravitySearchID:), @"Menu action");
    [NSApp sendAction:copy.action to:copy.target from:copy];
    NSCAssert([[owner.testPasteboard stringForType:NSPasteboardTypeString] isEqual:uuid] && [owner.toastMessage containsString:@"已复制"] &&
              !owner.antigravityNotice && !ReadJSON(@"dismissed.json")[target], @"Copy only on demand");
    capture(@"Q14");
    PumpPartnerPreview(2.2);
    NSCAssert(!owner.toastMessage && NSHeight(panel.frame)==100, @"Copy confirmation expires");
    puts("Q14 readback isolated clipboard contains target ID, task not marked read, confirmation expired");
    puts("Q15 check folded child and history copy routing, suppression and malformed IDs");
    NSDictionary *child = @{@"id":@"antigravity:child",@"navigation_id":target,@"provider":@"antigravity",
                            @"turn":@"a",@"status":@"waiting",@"title":@"核对交付内容"};
    NSMutableDictionary *group = [ag mutableCopy];
    group[@"subtasks"] = @[child];
    owner.tasks = @[group];
    owner.history = @[group];
    [owner rebuild];
    press(@selector(toggleSubtasks:),nil);
    for (NSUInteger i=0; i<2; i++) {
        if (i) press(@selector(selectList:),@"历史");
        TaskButton *sub = PanelAction(panel.contentView,@selector(openTask:),child[@"title"]);
        NSCAssert([[sub.menu itemWithTitle:@"复制会话 ID"].representedObject isEqual:uuid], @"Child uses the parent's canonical ID");
        NSCAssert([[PanelAction(panel.contentView,@selector(openTask:),ag[@"title"]).menu itemWithTitle:@"复制会话 ID"].representedObject isEqual:uuid], @"Main task has copy action");
    }
    press(@selector(selectList:),@"当前");
    NSMenu *invalid = [NSMenu new];
    [owner addAntigravityCopyItemToMenu:invalid task:@{@"provider":@"antigravity",@"id":@"antigravity:bad"}];
    NSCAssert(!invalid.numberOfItems, @"Invalid ID has no copy action");
    owner.didHintAntigravityPermission = NO;
    [owner handleAntigravityNavigationResult:NO task:ag row:nil needsPermission:YES];
    press(@selector(dismissAntigravityNotice:),nil);
    owner.didHintAntigravityPermission = NO;
    [owner handleAntigravityNavigationResult:NO task:ag row:nil needsPermission:YES];
    NSCAssert(!owner.antigravityNotice && !owner.antigravityNoticeTimer &&
              [ReadJSON(@"settings.json")[@"suppressAntigravityPermissionPrompt"] boolValue], @"Explicit suppression persists");
    capture(@"Q15");
    puts("Q15 readback parent and child menu targets match in both lists, invalid ID excluded, suppression persisted");
    [owner.testPasteboard releaseGlobally];
    owner.tasks = @[parent];
    [owner rebuild];
    press(@selector(openFirstWaitingTask:),nil);
    PumpPartnerPreview(0.5);
    NSCAssert([ReadJSON(@"dismissed.json")[@"ask"] isEqual:@"turn"] && !owner.firstWaitingID, @"Acknowledge folded child");
    owner.tasks = @[];
    [owner rebuild];
    capture(@"empty");
    press(@selector(toggleCollapsed:),nil);
    puts("Q9 open folded input in preview then collapse empty list");
    NSCAssert(NSEqualSizes(panel.frame.size,NSMakeSize(148,32)) && !list(), @"Idle capsule");
    capture(@"Q9");
    printf("Q9 readback input=%s idle %.0fx%.0f\n",[ReadJSON(@"dismissed.json")[@"ask"] UTF8String],NSWidth(panel.frame),NSHeight(panel.frame));

    panel.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    owner.settingsStore.mutableSettings[@"doNotDisturb"] = @YES;
    [many removeAllObjects];
    for (NSUInteger i=0;i<111;i++) {
        NSString *status = i < 100 ? @"waiting" : i < 110 ? @"completed" : @"running";
        [many addObject:task(@(i).stringValue,status,@"后台任务")];
    }
    owner.tasks = many;
    [owner rebuild];
    puts("Q10 collapse 111 tasks in do not disturb mode");
    [counts removeAllObjects];
    for (NSTextField *field in panel.contentView.subviews) if ([field isKindOfClass:NSTextField.class]) {
        NSCAssert([field.stringValue sizeWithAttributes:@{NSFontAttributeName:field.font}].width <= NSWidth(field.frame),
                  @"Counts must not be truncated");
        [counts addObject:field.accessibilityLabel];
    }
    NSCAssert(([counts isEqual:@[@"待输入 100",@"已完成 10",@"进行中 1"]]), @"Accessible totals retain large counts");
    capture(@"Q10");
    printf("Q10 readback totals %s\n",[counts componentsJoinedByString:@" "].UTF8String);

    owner.tasks = @[parent];
    owner.collapsed = NO;
    owner.settingsStore.mutableSettings[@"doNotDisturb"] = @NO;
    [owner rebuild];
    // Keep the preview off screen while exercising the host's actual window sizing.
    panel.alphaValue = 0;
    panel.ignoresMouseEvents = YES;
    owner.foremanWindow = [[FloatingPanel alloc] initWithContentRect:owner.foremanStage.bounds
        styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
    owner.foremanWindow.alphaValue = 0;
    owner.foremanWindow.ignoresMouseEvents = YES;
    owner.foremanWindow.contentView = owner.foremanStage;
    [panel orderBack:nil];
    for (NSString *role in @[@"foreman",@"avatar_sunny"]) {
        owner.settingsStore.mutableSettings[@"mascotID"] = role;
        [owner rebuild];
        BOOL cat = [role isEqual:@"foreman"];
        NSString *key = cat ? @"Q11" : @"Q12";
        printf("%s switch to %s on compact panel\n",key.UTF8String,role.UTF8String);
        WaitingForemanStage *stage = owner.foremanStage;
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:3];
        while (![stage valueForKey:@"displayedClip"] && deadline.timeIntervalSinceNow>0) PumpPartnerPreview(.01);
        CALayer *actor = [stage valueForKey:@"spriteLayer"];
        NSCAssert(actor.contents && NSContainsRect(stage.bounds,actor.frame) && NSHeight(actor.frame)==(cat ? 46 : 74) &&
                  NSWidth(stage.bounds)==264 && NSMinY(stage.window.frame)==NSMaxY(panel.frame), @"Fitted partner");
        if (proof.length) SaveForemanView(stage,[proof stringByAppendingPathComponent:[key stringByAppendingString:@".png"]]);
        printf("%s readback partner %.0fx%.0f frame fits, attached above list\n",key.UTF8String,NSWidth(stage.bounds),NSHeight(stage.bounds));
    }
    [panel orderOut:nil];
}
