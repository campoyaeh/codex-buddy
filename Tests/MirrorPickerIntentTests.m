// The panel dispatches AppKit events in its normal editing mode. Only the catalog
// and outbound channels are fixtures, so even a regression cannot send a message.
static void CheckMirrorPickerIntent(void) {
    NSString *directory = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    InputMirrorController *m = [[InputMirrorController alloc] initWithDataDirectory:directory];
    m.defaultsKeyPrefix = @"MirrorPickerIntentFixture";
    m.targetPID = 999999;
    m.targetBundleID = @"com.openai.codex";
    m.panel.alphaValue = 0;
    m.skillMenuPanel.alphaValue = 0;
    InputMirrorSkillItem *skill = InputMirrorSkillItem.new;
    skill.name = @"prod-rd"; skill.displayTitle = @"多agent协同"; skill.insertPrefix = @"$";
    skill.itemKind = InputMirrorItemKindSkill; skill.summary = @"Test host uses $HOME and /tmp.";
    InputMirrorSkillItem *chat = InputMirrorSkillItem.new;
    chat.name = @"多agent"; chat.displayTitle = chat.name; chat.insertPrefix = @"@";
    chat.categoryKey = @"chats"; chat.itemKind = InputMirrorItemKindConversation; chat.requiresNativeHandoff = YES;
    m.overrideSkillsForTesting = @[skill];
    m.overrideMentionsForTesting = @[chat, skill];
    m.overrideSlashCommandsForTesting = @[];
    __block NSUInteger sends = 0, handoffs = 0;
    __block NSString *targetText = @"原框草稿";
    m.onSyncBack = ^(NSString *s, BOOL send) { targetText = [s copy]; if (send) sends++; };
    m.onNativeMentionHandoff = ^(NSString *s) { targetText = [s copy]; handoffs++; };

    void (^edit)(NSString *) = ^(NSString *query) {
        [m hidePanel];
        m.dismissedSkillTriggerLocation = NSNotFound;
        [m.panel makeKeyAndOrderFront:nil];
        [m.panel makeFirstResponder:m.textView];
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:1.0];
        while (!m.panel.isKeyWindow && deadline.timeIntervalSinceNow > 0) {
            [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        }
        NSCAssert(!m.previewMode && !m.inPreviewSample && m.panel.isKeyWindow, @"Real mirror editing focus required");
        [m updateMirroredText:query selection:NSMakeRange(query.length, 0) appName:@"Fixture" appIcon:nil];
        [m refreshSkillMenuForCurrentText];
        sends = handoffs = 0; targetText = @"原框草稿";
    };
    void (^key)(NSUInteger, NSString *) = ^(NSUInteger code, NSString *characters) {
        NSEvent *event = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0
            windowNumber:m.panel.windowNumber context:nil characters:characters charactersIgnoringModifiers:characters isARepeat:NO keyCode:code];
        [m.panel sendEvent:event];
    };
    for (NSString *query in @[@"@多agent", @"前文@多agent", @"前文$prod-rd"]) {
        edit(query);
        NSCAssert(m.skillMenuSelectedIndex >= 0 && m.skillMenuItems[m.skillMenuSelectedIndex] == skill, @"Select a local match");
        NSEvent *hover = [NSEvent enterExitEventWithType:NSEventTypeMouseEntered location:NSZeroPoint modifierFlags:0
            timestamp:0 windowNumber:m.skillMenuPanel.windowNumber context:nil eventNumber:1 trackingNumber:0 userData:NULL];
        [m.skillMenuRowViews.firstObject mouseEntered:hover];
        BOOL tab = [query hasPrefix:@"前文@"];
        key(tab ? kVK_Tab : kVK_Return, tab ? @"\t" : @"\r");
        NSString *expected = [query hasPrefix:@"前文"] ? @"前文 $prod-rd " : @"$prod-rd ";
        NSCAssert(m.visible && !m.skillMenuVisible && m.panel.firstResponder == m.textView &&
                  [m.textView.string isEqual:expected] && !sends && !handoffs && [targetText isEqual:@"原框草稿"], @"Local selection must retain draft and focus");
    }
    edit(@"@多agent");
    key(kVK_UpArrow, @""); [m refreshSkillMenuAfterCandidateLoad]; key(kVK_Return, @"\r");
    NSCAssert(handoffs == 1 && !sends, @"Preserve deliberately selected native row on refresh");
    m.overrideMentionsForTesting = @[chat];
    edit(@"@多agent"); key(kVK_ANSI_KeypadEnter, @"\x03"); key(kVK_Tab, @"\t");
    NSCAssert(m.visible && !sends && !handoffs && [targetText isEqual:@"原框草稿"], @"Native-only choices need explicit selection");
    key(kVK_DownArrow, @""); key(kVK_Return, @"\r");
    NSCAssert(handoffs == 1 && !sends, @"Keyboard native handoff");
    edit(@"@多agent"); m.skillMenuRowViews.firstObject.onClick(0);
    NSCAssert(handoffs == 1 && !sends, @"Pointer native handoff");

    for (NSString *query in @[@"$qzxvnonexist", @"前文$不存在", @"@prod-test"]) {
        edit(query); key(kVK_Return, @"\r"); key(kVK_ANSI_KeypadEnter, @"\x03"); key(kVK_Tab, @"\t");
        NSCAssert(m.visible && !sends && !handoffs && [targetText isEqual:@"原框草稿"], @"Unmatched query stays editable");
        key(kVK_Escape, @"\x1b");
        NSCAssert(m.visible && !sends, @"Escape exits the query");
        key(kVK_Return, @"\r");
        NSCAssert(sends == 1 && !handoffs && [targetText isEqual:query], @"Explicit literal submission");
    }
    for (NSString *literal in @[@"普通正文", @"$100", @"预算$99.5", @"$HOME", @"user@example.com", @"/Users/a/b.m", @"请查看 /tmp", @"属于产品/研发"]) {
        edit(literal); key(kVK_Return, @"\r");
        NSCAssert(sends == 1 && !handoffs && [targetText isEqual:literal], @"Literal retains ordinary Return (%@)", literal);
    }
    m.targetBundleID = @"com.openai.chat"; m.overrideSkillsForTesting = @[];
    edit(@"$foo"); key(kVK_Return, @"\r"); NSCAssert(sends == 1 && !handoffs, @"No dollar skills for this client");

    m.targetBundleID = @"com.openai.codex"; m.overrideSkillsForTesting = @[skill]; m.overrideMentionsForTesting = @[skill];
    edit(@"@");
    [m.textView setMarkedText:@"duo" selectedRange:NSMakeRange(3, 0) replacementRange:NSMakeRange(1, 0)];
    NSCAssert(m.textView.hasMarkedText, @"IME preedit active");
    key(kVK_Return, @"\r");
    NSCAssert(m.visible && !sends && !handoffs && [targetText isEqual:@"原框草稿"], @"IME Return stays in the editor");
    [m.textView insertText:@"@多agent" replacementRange:NSMakeRange(0, m.textView.string.length)];
    key(kVK_Return, @"\r");
    NSCAssert(m.visible && [m.textView.string isEqual:@"$prod-rd "] && !sends && !handoffs, @"Commit then confirm locally");
    [m stop];
    [NSFileManager.defaultManager removeItemAtPath:directory error:NULL];
    puts("Non-preview picker passed: collisions, pointer, explicit handoff, reload, empty results, CJK, literals and marked text.");
}
