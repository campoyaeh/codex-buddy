#import "InputMirrorEditor.h"
NSArray<NSURL *> *IMExtractDroppedOrPastedFileURLs(NSPasteboard *pb) {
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
NSUInteger IMInsertionEnd(NSString *old, NSString *text, NSRange selection) {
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

- (void)recordEditorEvent:(NSString *)source event:(NSEvent *)event delta:(NSInteger)delta {
    if (self.onInputDiagnostic) self.onInputDiagnostic(@{@"source":source,
        @"key_class":event ? IMInputKeyClass(event) : @"other", @"is_repeat":@(event.isARepeat),
        @"has_marked":@(self.hasMarkedText), @"panel_is_key":@(self.window.isKeyWindow),
        @"len_delta_clamped":@(MAX(-4096,MIN(4096,delta)))});
}
- (BOOL)shouldChangeTextInRange:(NSRange)range replacementString:(NSString *)replacement {
    if (![super shouldChangeTextInRange:range replacementString:replacement]) return NO;
    NSUInteger newLength=self.string.length-range.length+replacement.length;
    NSRange dirty=NSMakeRange(MIN(range.location,newLength),replacement.length);
    if (self.hasPendingFormattingRange) {
        NSUInteger end=MIN(newLength,NSMaxRange(self.pendingFormattingRange));
        dirty=NSUnionRange(NSMakeRange(MIN(self.pendingFormattingRange.location,newLength),end-MIN(self.pendingFormattingRange.location,newLength)),dirty);
    }
    self.pendingFormattingRange=dirty;self.hasPendingFormattingRange=YES;return YES;
}
- (NSRange)consumeFormattingRange {
    if (!self.hasPendingFormattingRange) return NSMakeRange(0,self.string.length);
    NSRange range=self.pendingFormattingRange;self.hasPendingFormattingRange=NO;
    range.location=MIN(range.location,self.string.length);range.length=MIN(range.length,self.string.length-range.location);
    // Include both sides of a split/join and the adjacent list continuation paragraph.
    if(range.location>0){range.location--;range.length++;}
    if(NSMaxRange(range)<self.string.length)range.length++;
    return [self.string paragraphRangeForRange:range];
}
- (void)resetFormattingRange { self.hasPendingFormattingRange=NO; }
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    [self recordEditorEvent:@"mirror_key_equiv" event:event delta:0];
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
    [self recordEditorEvent:@"mirror_set_marked" event:nil delta:0];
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
    [self recordEditorEvent:@"mirror_insert_text" event:nil delta:(NSInteger)self.string.length-(NSInteger)before];
    // AppKit has committed the edit and delivered textDidChange (including relayout).
    if (animate && inserted.length && replaced.location <= before && replaced.length <= before - replaced.location &&
        self.string.length == before - replaced.length + inserted.length &&
        [self.string compare:inserted options:NSLiteralSearch range:NSMakeRange(replaced.location, inserted.length)] == NSOrderedSame)
        [self playTypingMotionAtIndex:replaced.location + inserted.length];
}

- (void)didChangeText {
    [super didChangeText];
    // TextKit invalidates changed glyphs; repainting the window amplifies every edit.
}

- (void)keyDown:(NSEvent *)event {
    [self recordEditorEvent:@"mirror_keydown" event:event delta:0];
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


NSDictionary *IMInputEventSanitize(NSDictionary *record) {
    static NSSet *sources,*classes;static dispatch_once_t once;
    dispatch_once(&once,^{sources=[NSSet setWithArray:@[@"mirror_keydown",@"mirror_key_equiv",@"mirror_set_marked",@"mirror_insert_text",@"global_key_monitor",@"poll_adopt",@"focus_handoff",@"sync_post"]];
        classes=[NSSet setWithArray:@[@"printable",@"space",@"return",@"tab",@"backspace",@"escape",@"arrow",@"cmd_v",@"cmd_shortcut",@"other"]];});
    NSMutableDictionary *safe=NSMutableDictionary.new;
    if([sources containsObject:record[@"source"]])safe[@"source"]=record[@"source"];
    if([classes containsObject:record[@"key_class"]])safe[@"key_class"]=record[@"key_class"];
    for(NSString *key in @[@"seq",@"uptime_ms",@"is_repeat",@"has_marked",@"panel_is_key",@"poll_timer_active",@"len_delta_clamped"])
        if([record[key] isKindOfClass:NSNumber.class])safe[key]=@([record[key] longLongValue]);
    return [safe copy];
}
NSString *IMInputKeyClass(NSEvent *event) {
    if(event.modifierFlags & NSEventModifierFlagCommand)return event.keyCode==kVK_ANSI_V ? @"cmd_v" : @"cmd_shortcut";
    switch(event.keyCode){case kVK_Return:case kVK_ANSI_KeypadEnter:return @"return";case kVK_Tab:return @"tab";
        case kVK_Delete:case kVK_ForwardDelete:return @"backspace";case kVK_Escape:return @"escape";case kVK_Space:return @"space";
        case kVK_LeftArrow:case kVK_RightArrow:case kVK_UpArrow:case kVK_DownArrow:return @"arrow";default:break;}
    return event.characters.length ? @"printable" : @"other";
}
@implementation IMInputEventJournal { NSMutableArray *_records;NSUInteger _sequence; }
- (NSArray *)records { return [_records copy] ?: @[]; }
- (void)append:(NSDictionary *)record {
    if(!_records)_records=NSMutableArray.new;
    NSMutableDictionary *safe=[IMInputEventSanitize(record) mutableCopy];
    safe[@"seq"]=@(++_sequence);safe[@"uptime_ms"]=@((long long)(NSProcessInfo.processInfo.systemUptime*1000));
    [_records addObject:[safe copy]];if(_records.count>64)[_records removeObjectAtIndex:0];
}
@end
void IMApplyEditorFormatting(InputMirrorTextView *view,NSString *text,NSFont *font,NSColor *textColor,
        NSColor *accent,NSColor *muted,NSColor *code,NSRange selection,BOOL showSelection,BOOL replaceString) {
    NSTextStorage *storage=view.textStorage;
    BOOL changed=![storage.string isEqualToString:text];
    BOOL full=replaceString || changed || showSelection;
    NSRange range=full ? NSMakeRange(0,text.length) : [view consumeFormattingRange];
    NSString *fragment=[text substringWithRange:range];
    NSRange localSelection=showSelection ? selection : NSMakeRange(0,0);
    NSAttributedString *formatted=InputMirrorFormatAttributedText(fragment,font,textColor,accent,muted,code,localSelection,showSelection);
    if(replaceString || changed) {
        [storage beginEditing];[storage setAttributedString:formatted];[storage endEditing];
    } else if(range.length) {
        NSMutableArray *changes=NSMutableArray.new;
        [formatted enumerateAttributesInRange:NSMakeRange(0,formatted.length) options:0 usingBlock:^(NSDictionary *target,NSRange local,BOOL *stop){
            NSRange absolute=NSMakeRange(range.location+local.location,local.length);
            [storage enumerateAttributesInRange:absolute options:0 usingBlock:^(NSDictionary *existing,NSRange subrange,BOOL *innerStop){
                if(![existing isEqualToDictionary:target])[changes addObject:@{@"range":[NSValue valueWithRange:subrange],@"attributes":target}];
            }];
        }];
        if(changes.count){
            [storage beginEditing];
            for(NSDictionary *change in changes)[storage setAttributes:change[@"attributes"] range:[change[@"range"] rangeValue]];
            [storage endEditing];
        }
    }
    [view resetFormattingRange];
    if(replaceString && changed)[view.undoManager removeAllActions];
}
