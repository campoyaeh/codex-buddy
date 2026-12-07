#import "InputMirrorInternal.h"
const CGFloat kMirrorDefaultWidth = 600.0;
const CGFloat kMirrorMinWidth = 380.0;
const CGFloat kMirrorMinHeight = 112.0;
const CGFloat kMirrorMaxHeight = 360.0;
const CGFloat kMirrorHeaderHeight = 34.0;
const CGFloat kMirrorAttachmentBarHeight = 46.0;
const CGFloat kMirrorBottomPadding = 12.0;
const CGFloat kMirrorBodyFontSize = 15.0;
const NSTimeInterval kMirrorPollInterval = 0.08;
const NSTimeInterval kMirrorHideGraceInterval = 0.22;


static NSDictionary<NSNumber *, NSString *> *IMStyleNames(void) {
    static NSDictionary *names;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        names = @{@(InputMirrorStyleGlass): @"毛玻璃极简",
                  @(InputMirrorStylePrinter): @"针式打印机",
                  @(InputMirrorStyleKraft): @"牛皮纸档案",
                  @(InputMirrorStyleBlueprint): @"工程蓝图",
                  @(InputMirrorStyleVinyl): @"黑胶唱片"};
    });
    return names;
}

NSArray<NSNumber *> *InputMirrorStyleIDs(void) {
    return [IMStyleNames().allKeys sortedArrayUsingSelector:@selector(compare:)];
}

NSArray<NSString *> *InputMirrorStyleTitles(void) {
    return [IMStyleNames() objectsForKeys:InputMirrorStyleIDs() notFoundMarker:@""];
}

InputMirrorStyle IMResolvedMirrorStyle(NSInteger savedID) {
    return IMStyleNames()[@(savedID)] ? (InputMirrorStyle)savedID : InputMirrorStyleGlass;
}

BOOL InputMirrorIsSupportedAIApp(NSString *bundleID, NSString *appName) {
    NSString *bid = bundleID.lowercaseString ?: @"";
    NSString *name = appName.lowercaseString ?: @"";
    if (!bid.length && !name.length) return NO;

    static NSArray<NSString *> *bundlePrefixes = nil;
    static NSArray<NSString *> *nameTokens = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        bundlePrefixes = @[
            @"com.openai.codex",
            @"com.openai.chat",
            @"com.anthropic.claude",
            @"com.todesktop.230313mzl4w4u92",
            @"com.cursor.",
            @"com.microsoft.vscode",
            @"com.google.antigravity",
            @"com.exafunction.windsurf",
            @"ai.devin.",
            @"ai.opencode.",
            @"com.trae.",
            @"cn.trae.",
            @"com.tencent.codebuddy",
            @"cn.tencent.codebuddy",
            @"com.codebuddy.",
            @"com.qoder.",
            @"com.alibaba.qoder",
            @"com.alibaba.lingma",
            @"com.alibaba.tongyi",
            @"com.alibaba.qianwen",
            @"com.deepseek.",
            @"com.minimax.",
            @"com.moonshot.kimi",
            @"ai.kimi."
        ];
        nameTokens = @[
            @"codex",
            @"chatgpt",
            @"claude",
            @"cursor",
            @"visual studio code",
            @"github copilot",
            @"antigravity",
            @"windsurf",
            @"devin",
            @"opencode",
            @"trae",
            @"codebuddy",
            @"qoder",
            @"lingma",
            @"qianwen",
            @"千问",
            @"deepseek",
            @"minimax",
            @"kimi"
        ];
    });

    for (NSString *prefix in bundlePrefixes) {
        if ([bid hasPrefix:prefix]) return YES;
    }
    for (NSString *token in nameTokens) {
        if ([name containsString:token]) return YES;
    }
    return NO;
}

BOOL InputMirrorIsIDEApp(NSString *bundleID, NSString *appName) {
    NSString *bid = bundleID.lowercaseString ?: @"";
    NSString *name = appName.lowercaseString ?: @"";
    static NSArray<NSString *> *idePrefixes = nil;
    static NSArray<NSString *> *ideTokens = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        idePrefixes = @[
            @"com.microsoft.vscode",
            @"com.todesktop.230313mzl4w4u92",
            @"com.cursor.",
            @"com.exafunction.windsurf",
            @"com.trae.",
            @"cn.trae.",
            @"com.qoder.",
            @"com.alibaba.qoder",
            @"com.alibaba.lingma",
            @"com.tencent.codebuddy",
            @"cn.tencent.codebuddy",
            @"com.codebuddy."
        ];
        ideTokens = @[
            @"visual studio code",
            @"cursor",
            @"windsurf",
            @"trae",
            @"qoder",
            @"lingma",
            @"codebuddy"
        ];
    });
    for (NSString *prefix in idePrefixes) {
        if ([bid hasPrefix:prefix]) return YES;
    }
    for (NSString *token in ideTokens) {
        if ([name containsString:token]) return YES;
    }
    return NO;
}

BOOL InputMirrorIsAppExcluded(NSString *bundleID, NSString *appName, BOOL excludeIDEs, NSSet<NSString *> *excludedTokens) {
    if (excludeIDEs && InputMirrorIsIDEApp(bundleID, appName)) return YES;
    if (!excludedTokens.count) return NO;
    NSString *bid = bundleID.lowercaseString ?: @"";
    NSString *name = appName.lowercaseString ?: @"";
    for (NSString *token in excludedTokens) {
        NSString *lower = token.lowercaseString;
        if (!lower.length) continue;
        if ([bid containsString:lower] || [name containsString:lower]) return YES;
    }
    return NO;
}

NSString *IMNormalizePlaceholderCandidate(NSString *s) {
    if (!s.length) return @"";
    NSMutableCharacterSet *trim = [NSMutableCharacterSet whitespaceAndNewlineCharacterSet];
    [trim addCharactersInString:@".…。"];
    return [[s stringByTrimmingCharactersInSet:trim] lowercaseString];
}

BOOL IMIsKnownComposerPlaceholder(NSString *text) {
    NSString *normalized = IMNormalizePlaceholderCandidate(text);
    static NSSet<NSString *> *knownPlaceholders = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        knownPlaceholders = [NSSet setWithArray:@[
            @"和 codex 一起工作",
            @"ask codex",
            @"ask codex anything",
            @"ask anything",
            @"ask anything, @ to mention, / for workflows",
            @"ask anything, @ to mention",
            @"ask antigravity",
            @"message claude",
            @"reply to claude",
            @"how can i help you today?",
            @"how can i help you today",
            @"plan, search, build anything",
            @"plan, @ for context, / for commands",
            @"ask cursor",
            @"ask windsurf",
            @"ask trae",
            @"ask codebuddy",
            @"ask qoder",
            @"输入消息",
            @"请输入消息",
            @"输入你的问题",
            @"请输入你的问题",
            @"发消息",
            @"给千问发消息",
            @"向千问提问",
            @"问点什么",
            @"随便问点什么"
        ]];
    });
    return [knownPlaceholders containsObject:normalized];
}

BOOL InputMirrorIsPlaceholderText(NSString *text,
                                  NSString *placeholderAttr,
                                  NSString *descriptionAttr,
                                  NSString *titleAttr,
                                  NSRange selection) {
    NSString *normText = IMNormalizePlaceholderCandidate(text);
    if (!normText.length) return NO;

    NSArray<NSString *> *attrs = @[
        placeholderAttr ?: @"",
        descriptionAttr ?: @"",
        titleAttr ?: @""
    ];
    for (NSString *attr in attrs) {
        NSString *normAttr = IMNormalizePlaceholderCandidate(attr);
        if (normAttr.length && [normText isEqualToString:normAttr]) {
            return YES;
        }
    }

    // Only apply the known composer fallback at the original empty-input cursor.
    if (selection.location == 0 && selection.length == 0) {
        return IMIsKnownComposerPlaceholder(normText);
    }
    return NO;
}

CGDirectDisplayID DisplayIDForScreen(NSScreen *screen) {
    NSNumber *number = screen.deviceDescription[@"NSScreenNumber"];
    return number ? (CGDirectDisplayID)number.unsignedIntValue : 0;
}

NSRect ClampRectToVisibleFrame(NSRect rect, NSRect visible) {
    if (NSIsEmptyRect(visible)) return rect;
    rect.size.width = MIN(MAX(rect.size.width, kMirrorMinWidth), MAX(kMirrorMinWidth, visible.size.width - 24.0));
    rect.size.height = MIN(MAX(rect.size.height, kMirrorMinHeight), MAX(kMirrorMinHeight, MIN(kMirrorMaxHeight, visible.size.height - 24.0)));
    CGFloat maxX = NSMaxX(visible) - rect.size.width;
    CGFloat maxY = NSMaxY(visible) - rect.size.height;
    rect.origin.x = MIN(MAX(rect.origin.x, NSMinX(visible)), MAX(NSMinX(visible), maxX));
    rect.origin.y = MIN(MAX(rect.origin.y, NSMinY(visible)), MAX(NSMinY(visible), maxY));
    return rect;
}

NSRect DefaultFrameForScreen(NSScreen *screen) {
    NSRect visible = screen ? screen.visibleFrame : NSMakeRect(0, 0, 1440, 900);
    CGFloat width = MIN(kMirrorDefaultWidth, MAX(kMirrorMinWidth, visible.size.width - 80.0));
    CGFloat height = kMirrorMinHeight;
    CGFloat x = NSMinX(visible) + floor((visible.size.width - width) * 0.5);
    CGFloat y = NSMinY(visible) + floor(visible.size.height * 0.24);
    return ClampRectToVisibleFrame(NSMakeRect(x, y, width, height), visible);
}

CGFloat InputMirrorTargetHeightForContentHeight(CGFloat contentHeight) {
    CGFloat desired = ceil(contentHeight) + kMirrorHeaderHeight + kMirrorBottomPadding + 22.0;
    return MIN(kMirrorMaxHeight, MAX(kMirrorMinHeight, desired));
}

BOOL InputMirrorIsSecureMetadata(NSString *role, NSString *subrole, NSString *roleDescription, BOOL isProtected) {
    if (isProtected) return YES;
    if ([role isEqualToString:@"AXSecureTextField"]) return YES;
    if ([subrole isEqualToString:@"AXSecureTextField"]) return YES;
    if (roleDescription.length) {
        NSString *lower = roleDescription.lowercaseString;
        if ([lower containsString:@"secure"] || [lower containsString:@"password"] || [lower containsString:@"密码"]) {
            return YES;
        }
    }
    return NO;
}

BOOL InputMirrorIsEditableMetadata(NSString *role,
                                   NSString *subrole,
                                   NSString *roleDescription,
                                   BOOL isProtected,
                                   BOOL editableAttr,
                                   BOOL valueSettable,
                                   BOOL hasSelectedRange) {
    if (InputMirrorIsSecureMetadata(role, subrole, roleDescription, isProtected)) return NO;
    if (!role.length) return NO;
    if ([role isEqualToString:(__bridge NSString *)kAXTextFieldRole] ||
        [role isEqualToString:(__bridge NSString *)kAXTextAreaRole] ||
        [role isEqualToString:(__bridge NSString *)kAXComboBoxRole] ||
        [role isEqualToString:@"AXSearchField"]) {
        return YES;
    }
    if ([subrole isEqualToString:(__bridge NSString *)kAXSearchFieldSubrole]) return YES;
    if (editableAttr) return YES;
    if (([role isEqualToString:(__bridge NSString *)kAXGroupRole] ||
         [role isEqualToString:@"AXWebArea"]) && valueSettable && hasSelectedRange) {
        return YES;
    }
    return NO;
}

NSRect InputMirrorRestoredFrame(NSRect savedFrame,
                                CGDirectDisplayID savedScreenID,
                                NSArray<NSScreen *> *screens,
                                NSScreen *fallbackScreen) {
    NSScreen *resolvedFallback = fallbackScreen ?: screens.firstObject;
    if (NSWidth(savedFrame) < 1.0 || NSHeight(savedFrame) < 1.0) {
        return DefaultFrameForScreen(resolvedFallback);
    }
    if (savedScreenID != 0) {
        for (NSScreen *screen in screens) {
            if (DisplayIDForScreen(screen) == savedScreenID) {
                return ClampRectToVisibleFrame(savedFrame, screen.visibleFrame);
            }
        }
    }
    for (NSScreen *screen in screens) {
        if (NSIntersectsRect(screen.visibleFrame, savedFrame)) {
            return ClampRectToVisibleFrame(savedFrame, screen.visibleFrame);
        }
    }
    if (!resolvedFallback) return savedFrame;
    NSRect visible = resolvedFallback.visibleFrame;
    NSRect moved = NSMakeRect(NSMinX(visible) + floor((visible.size.width - savedFrame.size.width) * 0.5),
                              NSMinY(visible) + floor(visible.size.height * 0.24),
                              savedFrame.size.width,
                              savedFrame.size.height);
    return ClampRectToVisibleFrame(moved, visible);
}

NSString *InputMirrorSummaryText(NSString *text) {
    NSString *value = text ?: @"";
    NSUInteger chars = value.length;
    NSUInteger lines = 1;
    for (NSUInteger i = 0; i < chars; i++) {
        if ([value characterAtIndex:i] == '\n') lines++;
    }
    return [NSString stringWithFormat:@"%lu 字 · %lu 行", (unsigned long)chars, (unsigned long)lines];
}


#pragma mark - Rich Text Formatting (Preserves Exact Character Indices)

NSAttributedStringKey const InputMirrorListBulletLevelAttributeName = @"InputMirrorListBulletLevel";
NSAttributedStringKey const InputMirrorListBulletColorAttributeName = @"InputMirrorListBulletColor";
NSAttributedStringKey const InputMirrorChipColorAttributeName = @"InputMirrorChipColor";
NSAttributedStringKey const InputMirrorChipFillColorAttributeName = @"InputMirrorChipFillColor";

NSRegularExpression *IMRegex(NSString *pattern) {
    if (!pattern.length) return nil;
    static NSMutableDictionary<NSString *, NSRegularExpression *> *cache = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ cache = [NSMutableDictionary dictionary]; });
    @synchronized (cache) {
        NSRegularExpression *re = cache[pattern];
        if (!re) {
            re = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil];
            if (re) cache[pattern] = re;
        }
        return re;
    }
}

const CGFloat kMirrorListTabInterval = 20.0;

NSUInteger IMIndentColumns(NSString *indent) {
    NSUInteger cols = 0;
    for (NSUInteger i = 0; i < indent.length; i++) {
        unichar c = [indent characterAtIndex:i];
        if (c == '\t') cols += 4;
        else if (c == 0x3000) cols += 2;
        else cols += 1;
    }
    return cols;
}

NSUInteger IMListNestingLevel(NSString *indent) {
    if (!indent.length) return 0;
    BOOL hasNonTab = NO;
    for (NSUInteger i = 0; i < indent.length; i++) {
        if ([indent characterAtIndex:i] != '\t') {
            hasNonTab = YES;
            break;
        }
    }
    if (!hasNonTab) return indent.length;
    NSUInteger cols = IMIndentColumns(indent);
    return (cols == 0) ? 0 : (cols + 1) / 2;
}

CGFloat IMLeadingFirstLineIndent(NSString *indent, NSFont *bodyFont) {
    if (!indent.length) return 0.0;
    // Literal tabs already advance by kMirrorListTabInterval; monospaced spaces already have full glyph width.
    if (bodyFont.isFixedPitch) return 0.0;
    CGFloat spaceCols = 0.0;
    for (NSUInteger i = 0; i < indent.length; i++) {
        unichar c = [indent characterAtIndex:i];
        if (c == '\t') continue;
        spaceCols += (c == 0x3000) ? 2.0 : 1.0;
    }
    return MIN(spaceCols * 4.5, 72.0);
}

CGFloat IMRenderedPrefixWidth(NSString *indentStr,
                                     NSArray<NSString *> *segments,
                                     NSArray<NSFont *> *segmentFonts,
                                     NSFont *bodyFont,
                                     CGFloat firstLineHeadIndent,
                                     CGFloat tabInterval) {
    CGFloat x = firstLineHeadIndent;
    NSDictionary *bodyAttrs = @{NSFontAttributeName: bodyFont};
    for (NSUInteger i = 0; i < indentStr.length; i++) {
        unichar c = [indentStr characterAtIndex:i];
        if (c == '\t') {
            x = (floor(x / tabInterval) + 1.0) * tabInterval;
        } else {
            NSString *ch = [indentStr substringWithRange:NSMakeRange(i, 1)];
            x += [ch sizeWithAttributes:bodyAttrs].width;
        }
    }
    NSUInteger segCount = MIN(segments.count, segmentFonts.count);
    for (NSUInteger s = 0; s < segCount; s++) {
        NSString *seg = segments[s];
        NSFont *segFont = segmentFonts[s] ?: bodyFont;
        NSDictionary *segAttrs = @{NSFontAttributeName: segFont};
        for (NSUInteger i = 0; i < seg.length; i++) {
            unichar c = [seg characterAtIndex:i];
            if (c == '\t') {
                x = (floor(x / tabInterval) + 1.0) * tabInterval;
            } else {
                NSString *ch = [seg substringWithRange:NSMakeRange(i, 1)];
                x += [ch sizeWithAttributes:segAttrs].width;
            }
        }
    }
    return ceil(x);
}

NSColor *IMBulletColorForLevel(NSUInteger level, NSColor *accentColor, NSColor *mutedColor) {
    if (level == 0) return accentColor;
    if (level == 1) return [accentColor colorWithAlphaComponent:0.80];
    if (level == 2) return [accentColor colorWithAlphaComponent:0.60];
    return mutedColor ?: [accentColor colorWithAlphaComponent:0.48];
}

// A mixed Unicode NSCharacterSet scan is ~3.7ms for a plain 16K paragraph.
// The fixed trigger vocabulary needs no per-character Objective-C dispatch.
static BOOL IMContainsFormattingTrigger(NSString *text) {
    CFStringInlineBuffer buffer;
    CFStringInitInlineBuffer((__bridge CFStringRef)text,&buffer,CFRangeMake(0,text.length));
    for(CFIndex i=0;i<(CFIndex)text.length;i++) {
        unichar c=CFStringGetCharacterFromInlineBuffer(&buffer,i);
        if(c>='0' && c<='9')return YES;
        switch(c){case '@':case '$':case '/':case '`':case '*':case '#':case '>':case '+':case '-':
            case 0x2022:case 0x25E6:case 0x25AA:case 0x25AB:case 0x25CF:case 0x25CB:case 0x25A0:case 0x25A1:
            case 0x2023:case 0x2043:case 0x00B7:case 0x2013:case 0x2014:return YES;default:break;}
    }
    return NO;
}

NSAttributedString *InputMirrorFormatAttributedText(NSString *text,
                                                    NSFont *baseFont,
                                                    NSColor *textColor,
                                                    NSColor *accentColor,
                                                    NSColor *mutedColor,
                                                    NSColor *codeBgColor,
                                                    NSRange mirrorSelection,
                                                    BOOL showMirrorSelection) {
    NSString *safeText = text ?: @"";
    NSFont *font = baseFont ?: [NSFont systemFontOfSize:kMirrorBodyFontSize weight:NSFontWeightRegular];
    CGFloat fontSize = font.pointSize;
    NSFont *semiboldFont = [NSFont systemFontOfSize:fontSize weight:NSFontWeightSemibold];
    NSFont *mediumFont = [NSFont systemFontOfSize:fontSize weight:NSFontWeightMedium];
    NSFont *monoAccentFont = [NSFont monospacedDigitSystemFontOfSize:fontSize weight:NSFontWeightSemibold];
    NSFont *codeFont = [NSFont monospacedSystemFontOfSize:MAX(13.0, fontSize - 1.5) weight:NSFontWeightRegular];

    NSMutableParagraphStyle *defaultPara = [[NSMutableParagraphStyle alloc] init];
    defaultPara.lineSpacing = 5.0;
    defaultPara.paragraphSpacing = 2.5;
    defaultPara.tabStops = @[];
    defaultPara.defaultTabInterval = kMirrorListTabInterval;

    NSDictionary *baseAttrs = @{
        NSFontAttributeName: font,
        NSForegroundColorAttributeName: textColor ?: NSColor.labelColor,
        NSParagraphStyleAttributeName: defaultPara
    };
    NSMutableAttributedString *attr = [[NSMutableAttributedString alloc] initWithString:safeText attributes:baseAttrs];
    if (!safeText.length) return attr;
    if(!showMirrorSelection && !IMContainsFormattingTrigger(safeText))return attr;

    NSRegularExpression *taskRe = IMRegex(@"^([ \\t\\u00A0\\u3000]*)([-*+•◦▪▫●○■□‣⁃·–—])([ \\t\\u00A0\\u3000]+)(\\[[ xX]\\])([ \\t\\u00A0\\u3000]+)");
    NSRegularExpression *ulRe = IMRegex(@"^([ \\t\\u00A0\\u3000]*)([-*+•◦▪▫●○■□‣⁃·–—])([ \\t\\u00A0\\u3000]+)");
    NSRegularExpression *olRe = IMRegex(@"^([ \\t\\u00A0\\u3000]*)(\\d+[.)、])([ \\t\\u00A0\\u3000]+)");
    NSRegularExpression *quoteRe = IMRegex(@"^([ \\t\\u00A0\\u3000]*)(>)([ \\t\\u00A0\\u3000]*)");
    NSRegularExpression *headingRe = IMRegex(@"^(#{1,3})([ \\t\\u00A0\\u3000]+)");
    NSRegularExpression *codeRe = IMRegex(@"`[^`\\n]+`");
    NSRegularExpression *boldRe = IMRegex(@"\\*\\*[^*\\n]+\\*\\*");
    NSRegularExpression *mentionRe = IMRegex(@"(?:^|(?<=[\\s(\\[{<,:;，。：、（）【\\p{Han}]))@[A-Za-z0-9_./\\-\\p{Han}]+");
    NSRegularExpression *skillTokenRe = IMRegex(@"(?:^|(?<=[\\s(\\[{]))\\$[A-Za-z_\\p{Han}][A-Za-z0-9_.\\-\\p{Han}]*");
    NSRegularExpression *slashCmdRe = IMRegex(@"(?:^|(?<=\\s))/[A-Za-z][A-Za-z0-9_.\\-]*(?=\\s|$)");

    NSUInteger pos = 0;
    NSUInteger len = safeText.length;
    while (pos < len) {
        NSRange lineRange = [safeText lineRangeForRange:NSMakeRange(pos, 0)];
        NSUInteger contentLen = lineRange.length;
        while (contentLen > 0) {
            unichar ch = [safeText characterAtIndex:lineRange.location + contentLen - 1];
            if (ch == '\n' || ch == '\r') contentLen--;
            else break;
        }
        NSRange contentRange = NSMakeRange(lineRange.location, contentLen);
        NSString *line = [safeText substringWithRange:contentRange];
        NSRange localAll = NSMakeRange(0, line.length);

        NSUInteger leading=0;
        while(leading<line.length && [[NSCharacterSet whitespaceCharacterSet] characterIsMember:[line characterAtIndex:leading]])leading++;
        unichar first=leading<line.length ? [line characterAtIndex:leading] : 0;
        BOOL bullet=[@"-*+•◦▪▫●○■□‣⁃·–—" rangeOfString:[NSString stringWithCharacters:&first length:1]].location!=NSNotFound;
        BOOL digit=first>='0' && first<='9';
        NSTextCheckingResult *match = nil;
        if (bullet && (match = [taskRe firstMatchInString:line options:0 range:localAll])) {
            NSString *indentStr = [line substringWithRange:[match rangeAtIndex:1]];
            NSRange bulletR = [match rangeAtIndex:2];
            NSString *bulletStr = [line substringWithRange:bulletR];
            NSString *midSpaceStr = [line substringWithRange:[match rangeAtIndex:3]];
            NSRange boxR = [match rangeAtIndex:4];
            NSString *boxStr = [line substringWithRange:boxR];
            NSString *afterSpaceStr = [line substringWithRange:[match rangeAtIndex:5]];
            BOOL checked = [boxStr containsString:@"x"] || [boxStr containsString:@"X"];

            NSUInteger level = IMListNestingLevel(indentStr);
            NSFont *bulletFont = (level == 0) ? semiboldFont : mediumFont;
            NSColor *bulletColor = IMBulletColorForLevel(level, accentColor, mutedColor);
            CGFloat firstIndent = IMLeadingFirstLineIndent(indentStr, font);
            CGFloat headIndent = IMRenderedPrefixWidth(indentStr,
                                                       @[bulletStr, midSpaceStr, boxStr, afterSpaceStr],
                                                       @[bulletFont, font, monoAccentFont, font],
                                                       font,
                                                       firstIndent,
                                                       kMirrorListTabInterval);
            NSMutableParagraphStyle *p = [defaultPara mutableCopy];
            p.firstLineHeadIndent = firstIndent;
            p.headIndent = MAX(firstIndent + 24.0, headIndent);
            if (level > 0) p.paragraphSpacing = 1.5;
            [attr addAttribute:NSParagraphStyleAttributeName value:p range:lineRange];

            [attr addAttribute:NSForegroundColorAttributeName value:bulletColor range:NSMakeRange(contentRange.location + bulletR.location, bulletR.length)];
            [attr addAttribute:NSFontAttributeName value:bulletFont range:NSMakeRange(contentRange.location + bulletR.location, bulletR.length)];
            [attr addAttribute:NSForegroundColorAttributeName value:(checked ? mutedColor : accentColor) range:NSMakeRange(contentRange.location + boxR.location, boxR.length)];
            [attr addAttribute:NSFontAttributeName value:monoAccentFont range:NSMakeRange(contentRange.location + boxR.location, boxR.length)];
            if (checked && match.range.length < contentRange.length) {
                NSRange rest = NSMakeRange(contentRange.location + match.range.length, contentRange.length - match.range.length);
                [attr addAttribute:NSForegroundColorAttributeName value:mutedColor range:rest];
                [attr addAttribute:NSStrikethroughStyleAttributeName value:@(NSUnderlineStyleSingle) range:rest];
            }
        } else if (bullet && (match = [ulRe firstMatchInString:line options:0 range:localAll])) {
            NSRange indentR = [match rangeAtIndex:1];
            NSString *indentStr = [line substringWithRange:indentR];
            NSRange bulletR = [match rangeAtIndex:2];
            NSString *bulletStr = [line substringWithRange:bulletR];
            NSRange afterSpaceR = [match rangeAtIndex:3];
            NSString *afterSpaceStr = [line substringWithRange:afterSpaceR];

            NSUInteger level = IMListNestingLevel(indentStr);
            BOOL hasTabIndent = [indentStr containsString:@"\t"];
            NSFont *bulletFont = (level == 0) ? semiboldFont : mediumFont;
            NSFont *tinyIndentFont = [NSFont systemFontOfSize:0.5 weight:NSFontWeightRegular];
            NSColor *bulletColor = IMBulletColorForLevel(level, accentColor, mutedColor);

            // Codex-style clean 20pt per-level nesting gutter:
            // Collapse literal leading spaces to 0.5pt clear glyphs so every nesting level aligns to an exact 20pt grid.
            CGFloat firstIndent = hasTabIndent ? 6.0 : MIN(6.0 + level * 20.0, 126.0);
            CGFloat afterSpaceKern = 3.5;
            CGFloat headIndent = IMRenderedPrefixWidth(hasTabIndent ? indentStr : @"",
                                                       @[bulletStr, afterSpaceStr],
                                                       @[bulletFont, font],
                                                       font,
                                                       firstIndent,
                                                       kMirrorListTabInterval) + afterSpaceKern;
            if (!hasTabIndent && indentR.length > 0) {
                NSRange absIndent = NSMakeRange(contentRange.location + indentR.location, indentR.length);
                [attr addAttribute:NSFontAttributeName value:tinyIndentFont range:absIndent];
                [attr addAttribute:NSForegroundColorAttributeName value:NSColor.clearColor range:absIndent];
            }

            NSMutableParagraphStyle *p = [defaultPara mutableCopy];
            p.firstLineHeadIndent = firstIndent;
            p.headIndent = MAX(firstIndent + 15.0, headIndent);
            if (level > 0) p.paragraphSpacing = 1.5;
            [attr addAttribute:NSParagraphStyleAttributeName value:p range:lineRange];

            // Hide raw ASCII/Unicode bullet glyph and attach vector bullet metadata for crisp Codex-style rendering in drawRect:
            NSRange absBullet = NSMakeRange(contentRange.location + bulletR.location, bulletR.length);
            [attr addAttribute:NSForegroundColorAttributeName value:NSColor.clearColor range:absBullet];
            [attr addAttribute:NSFontAttributeName value:bulletFont range:absBullet];
            [attr addAttribute:InputMirrorListBulletLevelAttributeName value:@(level) range:absBullet];
            if (bulletColor) {
                [attr addAttribute:InputMirrorListBulletColorAttributeName value:bulletColor range:absBullet];
            }
            if (afterSpaceR.length > 0) {
                NSRange absLastSpace = NSMakeRange(contentRange.location + NSMaxRange(afterSpaceR) - 1, 1);
                [attr addAttribute:NSKernAttributeName value:@(afterSpaceKern) range:absLastSpace];
            }
        } else if (digit && (match = [olRe firstMatchInString:line options:0 range:localAll])) {
            NSString *indentStr = [line substringWithRange:[match rangeAtIndex:1]];
            NSRange numR = [match rangeAtIndex:2];
            NSString *numStr = [line substringWithRange:numR];
            NSString *afterSpaceStr = [line substringWithRange:[match rangeAtIndex:3]];

            NSUInteger level = IMListNestingLevel(indentStr);
            NSColor *numColor = IMBulletColorForLevel(level, accentColor, mutedColor);
            CGFloat firstIndent = IMLeadingFirstLineIndent(indentStr, font);
            CGFloat headIndent = IMRenderedPrefixWidth(indentStr,
                                                       @[numStr, afterSpaceStr],
                                                       @[monoAccentFont, font],
                                                       font,
                                                       firstIndent,
                                                       kMirrorListTabInterval);
            NSMutableParagraphStyle *p = [defaultPara mutableCopy];
            p.firstLineHeadIndent = firstIndent;
            p.headIndent = MAX(firstIndent + 18.0, headIndent);
            if (level > 0) p.paragraphSpacing = 1.5;
            [attr addAttribute:NSParagraphStyleAttributeName value:p range:lineRange];

            NSRange absNum = NSMakeRange(contentRange.location + numR.location, numR.length);
            [attr addAttribute:NSForegroundColorAttributeName value:numColor range:absNum];
            [attr addAttribute:NSFontAttributeName value:monoAccentFont range:absNum];
        } else if (first=='>' && (match = [quoteRe firstMatchInString:line options:0 range:localAll])) {
            NSString *indentStr = [line substringWithRange:[match rangeAtIndex:1]];
            NSRange barR = [match rangeAtIndex:2];
            NSString *barStr = [line substringWithRange:barR];
            NSString *afterSpaceStr = [line substringWithRange:[match rangeAtIndex:3]];

            CGFloat firstIndent = IMLeadingFirstLineIndent(indentStr, font) + 10.0;
            CGFloat headIndent = IMRenderedPrefixWidth(indentStr,
                                                       @[barStr, afterSpaceStr],
                                                       @[semiboldFont, font],
                                                       font,
                                                       firstIndent,
                                                       kMirrorListTabInterval);
            NSMutableParagraphStyle *p = [defaultPara mutableCopy];
            p.firstLineHeadIndent = firstIndent;
            p.headIndent = MAX(firstIndent + 12.0, headIndent);
            [attr addAttribute:NSParagraphStyleAttributeName value:p range:lineRange];

            [attr addAttribute:NSForegroundColorAttributeName value:mutedColor range:contentRange];
            NSRange absBar = NSMakeRange(contentRange.location + barR.location, barR.length);
            [attr addAttribute:NSForegroundColorAttributeName value:accentColor range:absBar];
            [attr addAttribute:NSFontAttributeName value:semiboldFont range:absBar];
        } else if (first=='#' && (match = [headingRe firstMatchInString:line options:0 range:localAll])) {
            NSRange hashR = [match rangeAtIndex:1];
            CGFloat boost = (hashR.length == 1) ? 4.0 : (hashR.length == 2 ? 2.5 : 1.0);
            NSFont *hFont = [NSFont systemFontOfSize:fontSize + boost weight:NSFontWeightSemibold];
            [attr addAttribute:NSFontAttributeName value:hFont range:contentRange];
            [attr addAttribute:NSForegroundColorAttributeName value:mutedColor range:NSMakeRange(contentRange.location + hashR.location, hashR.length)];
        }

        NSColor *chipBorder = [accentColor colorWithAlphaComponent:0.38];
        NSColor *chipFill = [accentColor colorWithAlphaComponent:0.13];
        if ([line containsString:@"@"]) for (NSTextCheckingResult *mm in [mentionRe matchesInString:line options:0 range:localAll]) {
            NSRange absR = NSMakeRange(contentRange.location + mm.range.location, mm.range.length);
            [attr addAttribute:NSForegroundColorAttributeName value:accentColor range:absR];
            [attr addAttribute:NSFontAttributeName value:semiboldFont range:absR];
            if (mm.range.length >= 2) {
                [attr addAttribute:InputMirrorChipColorAttributeName value:chipBorder range:absR];
                [attr addAttribute:InputMirrorChipFillColorAttributeName value:chipFill range:absR];
            }
        }

        if ([line containsString:@"$"]) for (NSTextCheckingResult *sm in [skillTokenRe matchesInString:line options:0 range:localAll]) {
            NSRange absR = NSMakeRange(contentRange.location + sm.range.location, sm.range.length);
            [attr addAttribute:NSForegroundColorAttributeName value:accentColor range:absR];
            [attr addAttribute:NSFontAttributeName value:semiboldFont range:absR];
            [attr addAttribute:InputMirrorChipColorAttributeName value:chipBorder range:absR];
            [attr addAttribute:InputMirrorChipFillColorAttributeName value:chipFill range:absR];
        }

        if ([line containsString:@"/"]) for (NSTextCheckingResult *slm in [slashCmdRe matchesInString:line options:0 range:localAll]) {
            NSRange absR = NSMakeRange(contentRange.location + slm.range.location, slm.range.length);
            [attr addAttribute:NSForegroundColorAttributeName value:accentColor range:absR];
            [attr addAttribute:NSFontAttributeName value:semiboldFont range:absR];
            [attr addAttribute:InputMirrorChipColorAttributeName value:chipBorder range:absR];
            [attr addAttribute:InputMirrorChipFillColorAttributeName value:chipFill range:absR];
        }

        if ([line containsString:@"`"]) for (NSTextCheckingResult *cm in [codeRe matchesInString:line options:0 range:localAll]) {
            NSRange absR = NSMakeRange(contentRange.location + cm.range.location, cm.range.length);
            [attr addAttribute:NSFontAttributeName value:codeFont range:absR];
            if (codeBgColor) [attr addAttribute:NSBackgroundColorAttributeName value:codeBgColor range:absR];
        }

        if ([line containsString:@"**"]) for (NSTextCheckingResult *bm in [boldRe matchesInString:line options:0 range:localAll]) {
            NSRange absR = NSMakeRange(contentRange.location + bm.range.location, bm.range.length);
            [attr addAttribute:NSFontAttributeName value:semiboldFont range:absR];
            if (bm.range.length >= 4) {
                [attr addAttribute:NSForegroundColorAttributeName value:mutedColor range:NSMakeRange(absR.location, 2)];
                [attr addAttribute:NSForegroundColorAttributeName value:mutedColor range:NSMakeRange(NSMaxRange(absR) - 2, 2)];
            }
        }

        pos = NSMaxRange(lineRange);
        if (lineRange.length == 0) break;
    }

    if (showMirrorSelection && mirrorSelection.length > 0 && NSMaxRange(mirrorSelection) <= safeText.length) {
        [attr addAttribute:NSBackgroundColorAttributeName
                     value:[accentColor colorWithAlphaComponent:0.28]
                     range:mirrorSelection];
    }
    return attr;
}


@interface InputMirrorHistoryEntry ()
@property(nonatomic, copy) NSString *cachedCompactText;
@end
@implementation InputMirrorHistoryEntry
@synthesize text=_text;
- (void)setText:(NSString *)text {
    _text=[text copy];self.cachedCompactText=nil;
}
- (NSString *)compactHistoryText {
    if(!self.cachedCompactText)self.cachedCompactText=IMCompactHistoryNoWhitespace(self.text);
    return self.cachedCompactText;
}


- (NSDictionary<NSString *, id> *)toDictionary {
    return @{
        @"id": self.identifier ?: NSUUID.UUID.UUIDString,
        @"text": self.text ?: @"",
        @"appName": self.appName ?: @"",
        @"bundleID": self.bundleID ?: @"",
        @"createdAt": @(self.createdAt),
        @"updatedAt": @(self.updatedAt),
        @"wasSent": @(self.wasSent),
        @"manualRecoveryOnly": @(self.manualRecoveryOnly),
        @"scopeKey": [self.scopeStrength isEqual:@"strong"] && IMDraftScopeStrengthForKey(self.scopeKey)==IMDraftScopeStrong ? self.scopeKey : @"",
        @"scopeStrength": self.scopeStrength ?: @"weak",
    };
}

+ (nullable instancetype)fromDictionary:(NSDictionary *)dict {
    if (![dict isKindOfClass:NSDictionary.class]) return nil;
    NSString *text = [dict[@"text"] isKindOfClass:NSString.class] ? dict[@"text"] : @"";
    if (!text.length) return nil;
    InputMirrorHistoryEntry *entry = [[InputMirrorHistoryEntry alloc] init];
    NSString *ident = [dict[@"id"] isKindOfClass:NSString.class] ? dict[@"id"] : @"";
    entry.identifier = ident.length ? ident : NSUUID.UUID.UUIDString;
    entry.text = text;
    entry.appName = [dict[@"appName"] isKindOfClass:NSString.class] ? dict[@"appName"] : @"";
    entry.bundleID = [dict[@"bundleID"] isKindOfClass:NSString.class] ? dict[@"bundleID"] : @"";
    NSTimeInterval created = [dict[@"createdAt"] respondsToSelector:@selector(doubleValue)] ? [dict[@"createdAt"] doubleValue] : 0;
    NSTimeInterval updated = [dict[@"updatedAt"] respondsToSelector:@selector(doubleValue)] ? [dict[@"updatedAt"] doubleValue] : created;
    if (updated <= 0) updated = NSDate.date.timeIntervalSince1970;
    if (created <= 0) created = updated;
    entry.createdAt = created;
    entry.updatedAt = updated;
    entry.wasSent = [dict[@"wasSent"] respondsToSelector:@selector(boolValue)] ? [dict[@"wasSent"] boolValue] : NO;
    entry.manualRecoveryOnly = [dict[@"manualRecoveryOnly"] respondsToSelector:@selector(boolValue)] ? [dict[@"manualRecoveryOnly"] boolValue] : NO;
    entry.scopeStrength = [@[@"strong",@"medium",@"weak"] containsObject:dict[@"scopeStrength"]] ? dict[@"scopeStrength"] : @"weak";
    NSString *scope=[dict[@"scopeKey"] isKindOfClass:NSString.class] ? dict[@"scopeKey"] : @"";
    entry.scopeKey = [entry.scopeStrength isEqual:@"strong"] && IMDraftScopeStrengthForKey(scope)==IMDraftScopeStrong ? scope : @"";
    return entry;
}

@end
