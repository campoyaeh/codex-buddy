#import "InputMirrorInternal.h"
#pragma mark - Accessibility Helpers

const float kMirrorAXPollTimeoutSeconds = 0.12f;
const float kMirrorAXFlushTimeoutSeconds = 0.25f;
const int64_t kInputMirrorSyntheticEventMarker = 0x464D4D4952524F52;

AXUIElementRef IMAxCreateApplication(pid_t pid, float timeoutSeconds) {
    if (pid <= 0) return NULL;
    AXUIElementRef app = AXUIElementCreateApplication(pid);
    if (app && timeoutSeconds > 0.0f) {
        AXUIElementSetMessagingTimeout(app, timeoutSeconds);
    }
    return app;
}

id IMAxCopyAttributeEx(AXUIElementRef element, CFStringRef attribute, AXError *outError) {
    if (outError) *outError = kAXErrorIllegalArgument;
    if (!element) return nil;
    CFTypeRef value = NULL;
    AXError err = AXUIElementCopyAttributeValue(element, attribute, &value);
    if (outError) *outError = err;
    if (err != kAXErrorSuccess) return nil;
    return CFBridgingRelease(value);
}

id IMAxCopyAttribute(AXUIElementRef element, CFStringRef attribute) {
    return IMAxCopyAttributeEx(element, attribute, NULL);
}

BOOL IMAxIsAttributeSettable(AXUIElementRef element, CFStringRef attribute) {
    if (!element) return NO;
    Boolean settable = false;
    if (AXUIElementIsAttributeSettable(element, attribute, &settable) != kAXErrorSuccess) return NO;
    return settable ? YES : NO;
}

BOOL IMAxReadSelectedRange(AXUIElementRef element, NSRange *outRange) {
    if (!element) return NO;
    id raw = IMAxCopyAttribute(element, kAXSelectedTextRangeAttribute);
    if (!raw || CFGetTypeID((__bridge CFTypeRef)raw) != AXValueGetTypeID()) return NO;
    CFRange cfRange = CFRangeMake(0, 0);
    if (!AXValueGetValue((__bridge AXValueRef)raw, kAXValueCFRangeType, &cfRange)) return NO;
    if (outRange) {
        NSUInteger loc = cfRange.location >= 0 ? (NSUInteger)cfRange.location : 0;
        NSUInteger len = cfRange.length >= 0 ? (NSUInteger)cfRange.length : 0;
        *outRange = NSMakeRange(loc, len);
    }
    return YES;
}

NSString *IMTrimWhitespaceAndNBSP(NSString *s) {
    if (!s.length) return @"";
    static NSCharacterSet *trimSet = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableCharacterSet *set = [NSMutableCharacterSet whitespaceAndNewlineCharacterSet];
        [set addCharactersInString:@"\u00A0\u200B\uFEFF"];
        trimSet = [set copy];
    });
    return [s stringByTrimmingCharactersInSet:trimSet];
}

NSUInteger IMAxExtraIndentLevel(AXUIElementRef element) {
    if (!element) return 0;
    id classes = IMAxCopyAttribute(element, CFSTR("AXDOMClassList"));
    if ([classes isKindOfClass:NSArray.class]) {
        for (id cls in (NSArray *)classes) {
            if (![cls isKindOfClass:NSString.class]) continue;
            NSString *c = (NSString *)cls;
            if ([c hasPrefix:@"ql-indent-"]) {
                NSInteger lvl = [[c substringFromIndex:10] integerValue];
                if (lvl > 0 && lvl <= 8) return (NSUInteger)lvl;
            }
        }
    }
    return 0;
}

BOOL IMAxHasListChildrenBounded(AXUIElementRef element, NSUInteger depth, NSUInteger *budget) {
    if (!element || depth > 2 || !budget || *budget == 0) return NO;
    (*budget)--;
    NSArray *children = IMAxCopyAttribute(element, kAXChildrenAttribute);
    if (![children isKindOfClass:NSArray.class] || !children.count) return NO;
    NSUInteger limit = MIN(children.count, (NSUInteger)12);
    for (NSUInteger i = 0; i < limit; i++) {
        if (*budget == 0) break;
        (*budget)--;
        AXUIElementRef child = (__bridge AXUIElementRef)children[i];
        id roleObj = IMAxCopyAttribute(child, kAXRoleAttribute);
        NSString *role = [roleObj isKindOfClass:NSString.class] ? roleObj : nil;
        if ([role isEqualToString:@"AXList"] || [role isEqualToString:@"AXListMarker"]) {
            return YES;
        }
        if (depth < 2 && ([role isEqualToString:@"AXGroup"] || [role isEqualToString:@"AXWebArea"])) {
            if (IMAxHasListChildrenBounded(child, depth + 1, budget)) return YES;
        }
    }
    return NO;
}

BOOL IMAxHasListChildren(AXUIElementRef element, NSUInteger depth) {
    NSUInteger budget = 24;
    return IMAxHasListChildrenBounded(element, depth, &budget);
}

BOOL IMAxNodeLooksLikePlaceholder(AXUIElementRef element) {
    if (!element) return NO;
    id classes = IMAxCopyAttribute(element, CFSTR("AXDOMClassList"));
    if ([classes isKindOfClass:NSArray.class]) {
        for (id cls in (NSArray *)classes) {
            if ([cls isKindOfClass:NSString.class]) {
                NSString *lower = [(NSString *)cls lowercaseString];
                if ([lower containsString:@"placeholder"] || [lower isEqualToString:@"is-empty"] || [lower isEqualToString:@"is-editor-empty"]) {
                    return YES;
                }
            }
        }
    }
    return NO;
}

void IMAxCollectStructuredText(AXUIElementRef element, NSUInteger depth, NSUInteger *nodeBudget, NSMutableArray<NSString *> *lines) {
    if (!element || depth > 16 || !nodeBudget || *nodeBudget == 0) return;
    if (IMAxNodeLooksLikePlaceholder(element)) return;
    (*nodeBudget)--;

    id roleObj = IMAxCopyAttribute(element, kAXRoleAttribute);
    NSString *role = [roleObj isKindOfClass:NSString.class] ? roleObj : @"";

    if ([role isEqualToString:@"AXStaticText"]) {
        id val = IMAxCopyAttribute(element, kAXValueAttribute);
        if ([val isKindOfClass:NSString.class] && [(NSString *)val length] > 0) {
            [lines addObject:(NSString *)val];
        }
        return;
    }

    NSArray *children = IMAxCopyAttribute(element, kAXChildrenAttribute);
    if (![children isKindOfClass:NSArray.class] || !children.count) {
        id val = IMAxCopyAttribute(element, kAXValueAttribute);
        if ([val isKindOfClass:NSString.class] && [(NSString *)val length] > 0) {
            [lines addObject:(NSString *)val];
        }
        return;
    }

    if ([role isEqualToString:@"AXList"]) {
        for (id childObj in children) {
            if (*nodeBudget == 0) break;
            AXUIElementRef item = (__bridge AXUIElementRef)childObj;
            id itemRoleObj = IMAxCopyAttribute(item, kAXRoleAttribute);
            NSString *itemRole = [itemRoleObj isKindOfClass:NSString.class] ? itemRoleObj : @"";
            if ([itemRole isEqualToString:@"AXList"]) {
                // Direct nested AXList inside AXList (e.g. Lexical / rich web editors)
                NSMutableArray<NSString *> *nested = [NSMutableArray array];
                IMAxCollectStructuredText(item, depth + 1, nodeBudget, nested);
                for (NSString *nl in nested) {
                    [lines addObject:[@"  " stringByAppendingString:nl]];
                }
                continue;
            }
            NSUInteger extraLevels = IMAxExtraIndentLevel(item);
            NSString *extraPrefix = extraLevels > 0 ? [@"" stringByPaddingToLength:(extraLevels * 2) withString:@" " startingAtIndex:0] : @"";

            NSMutableArray<NSString *> *parts = [NSMutableArray array];
            NSArray *itemChildren = IMAxCopyAttribute(item, kAXChildrenAttribute);
            if ([itemChildren isKindOfClass:NSArray.class] && itemChildren.count) {
                for (id subObj in itemChildren) {
                    if (*nodeBudget == 0) break;
                    AXUIElementRef sub = (__bridge AXUIElementRef)subObj;
                    id subRoleObj = IMAxCopyAttribute(sub, kAXRoleAttribute);
                    NSString *subRole = [subRoleObj isKindOfClass:NSString.class] ? subRoleObj : @"";
                    if ([subRole isEqualToString:@"AXListMarker"]) {
                        id m = IMAxCopyAttribute(sub, kAXValueAttribute) ?: IMAxCopyAttribute(sub, kAXTitleAttribute);
                        if ([m isKindOfClass:NSString.class] && [(NSString *)m length] > 0) {
                            NSString *marker = IMTrimWhitespaceAndNBSP((NSString *)m);
                            if (marker.length) [parts addObject:[marker stringByAppendingString:@" "]];
                        }
                    } else if ([subRole isEqualToString:@"AXList"]) {
                        if (parts.count) {
                            [lines addObject:[extraPrefix stringByAppendingString:[parts componentsJoinedByString:@""]]];
                            [parts removeAllObjects];
                        }
                        NSMutableArray<NSString *> *nested = [NSMutableArray array];
                        IMAxCollectStructuredText(sub, depth + 1, nodeBudget, nested);
                        for (NSString *nl in nested) {
                            [lines addObject:[extraPrefix stringByAppendingString:[@"  " stringByAppendingString:nl]]];
                        }
                    } else if (IMAxHasListChildren(sub, 0)) {
                        // Wrapper AXGroup inside <li> containing item text plus nested AXList(s)
                        NSMutableArray<NSString *> *subLines = [NSMutableArray array];
                        IMAxCollectStructuredText(sub, depth + 1, nodeBudget, subLines);
                        for (NSUInteger idx = 0; idx < subLines.count; idx++) {
                            NSString *sl = subLines[idx];
                            if (idx == 0 && parts.count > 0) {
                                [parts addObject:sl];
                                [lines addObject:[extraPrefix stringByAppendingString:[parts componentsJoinedByString:@""]]];
                                [parts removeAllObjects];
                            } else {
                                if (parts.count) {
                                    [lines addObject:[extraPrefix stringByAppendingString:[parts componentsJoinedByString:@""]]];
                                    [parts removeAllObjects];
                                }
                                [lines addObject:[extraPrefix stringByAppendingString:[@"  " stringByAppendingString:sl]]];
                            }
                        }
                    } else {
                        NSMutableArray<NSString *> *subParts = [NSMutableArray array];
                        IMAxCollectStructuredText(sub, depth + 1, nodeBudget, subParts);
                        if (subParts.count) [parts addObject:[subParts componentsJoinedByString:@""]];
                    }
                }
            } else {
                IMAxCollectStructuredText(item, depth + 1, nodeBudget, parts);
            }
            if (parts.count) {
                [lines addObject:[extraPrefix stringByAppendingString:[parts componentsJoinedByString:@""]]];
            }
        }
        return;
    }

    for (id childObj in children) {
        if (*nodeBudget == 0) break;
        AXUIElementRef child = (__bridge AXUIElementRef)childObj;
        id childRoleObj = IMAxCopyAttribute(child, kAXRoleAttribute);
        NSString *childRole = [childRoleObj isKindOfClass:NSString.class] ? childRoleObj : @"";
        if ([childRole isEqualToString:@"AXList"] || IMAxHasListChildren(child, 0)) {
            IMAxCollectStructuredText(child, depth + 1, nodeBudget, lines);
        } else if ([childRole isEqualToString:@"AXGroup"] || [childRole isEqualToString:@"AXHeading"]) {
            NSMutableArray<NSString *> *inlineParts = [NSMutableArray array];
            IMAxCollectStructuredText(child, depth + 1, nodeBudget, inlineParts);
            if (inlineParts.count) {
                [lines addObject:[inlineParts componentsJoinedByString:@""]];
            }
        } else {
            IMAxCollectStructuredText(child, depth + 1, nodeBudget, lines);
        }
    }
}

static NSString *IMAXStringAttribute(AXUIElementRef element, CFStringRef attribute) {
    id value = IMAxCopyAttribute(element, attribute);
    if ([value isKindOfClass:NSURL.class]) return [value absoluteString];
    return [value isKindOfClass:NSString.class] ? value : @"";
}

static NSString *IMAXDOMClasses(AXUIElementRef element) {
    id value = IMAxCopyAttribute(element, CFSTR("AXDOMClassList"));
    if (![value isKindOfClass:NSArray.class]) return @"";
    NSMutableArray *classes = NSMutableArray.new;
    for (id item in value) if ([item isKindOfClass:NSString.class]) [classes addObject:item];
    return [classes componentsJoinedByString:@" "];
}

static NSString *IMAXNativeChipLabel(AXUIElementRef element, NSString *label) {
    if ([label hasPrefix:@"@"] || [label hasPrefix:@"$"] || [label hasPrefix:@"/"]) return label;
    NSString *url = IMAXStringAttribute(element, kAXURLAttribute);
    NSString *path = [NSURL URLWithString:url].path ?: url;
    // The installed Codex schema stores $name separately from the visible displayName.
    // Only a real skill path supplies a canonical name; a translated label cannot do so.
    if ([path.lastPathComponent caseInsensitiveCompare:@"SKILL.md"] == NSOrderedSame &&
        [path.pathComponents containsObject:@"skills"]) {
        NSString *name = path.stringByDeletingLastPathComponent.lastPathComponent;
        if (name.length) return [@"$" stringByAppendingString:name];
    }
    // AX may expose a chip's prompt link as a URL. Its fragment is never a token name.
    if ([url hasPrefix:@"plugin://"] && [NSURL URLWithString:url].host.length)
        return [@"@" stringByAppendingString:[NSURL URLWithString:url].host];
    // Codex renders skill/plugin chips as spans, with displayName as their leaf text.
    // Unknown display labels stay intact rather than inventing an @ prefix for a skill.
    return label;
}

static NSString *IMAXInlineLabelText(AXUIElementRef element, NSUInteger depth) {
    if (!element || depth > 3) return @"";
    NSString *text = IMAXStringAttribute(element, kAXTitleAttribute);
    if (!text.length) text = IMAXStringAttribute(element, kAXValueAttribute);
    if (!text.length) text = IMAXStringAttribute(element, kAXDescriptionAttribute);
    if (text.length) return IMTrimWhitespaceAndNBSP(text);
    id children = IMAxCopyAttribute(element, kAXChildrenAttribute);
    if (![children isKindOfClass:NSArray.class]) return @"";
    NSMutableString *joined = NSMutableString.new;
    NSUInteger limit = MIN([children count], (NSUInteger)8);
    for (NSUInteger i = 0; i < limit; i++) {
        AXUIElementRef child = (__bridge AXUIElementRef)children[i];
        NSString *role = IMAXStringAttribute(child, kAXRoleAttribute);
        if ([role isEqualToString:@"AXImage"] || [role isEqualToString:@"AXButton"]) continue;
        [joined appendString:IMAXInlineLabelText(child, depth + 1)];
    }
    return IMTrimWhitespaceAndNBSP(joined);
}

void IMAxCollectInlineChipLabels(AXUIElementRef element, NSUInteger depth, NSUInteger *budget, NSMutableArray<NSString *> *labels) {
    if (!element || depth > 10 || !budget || *budget == 0) return;
    (*budget)--;
    id roleObj = IMAxCopyAttribute(element, kAXRoleAttribute);
    NSString *role = [roleObj isKindOfClass:NSString.class] ? roleObj : @"";
    NSString *classes = IMAXDOMClasses(element).lowercaseString;
    BOOL inlineMention = [classes containsString:@"inline-mention"] || [classes containsString:@"mention-"];
    id editable=IMAxCopyAttribute(element,CFSTR("AXEditable"));
    BOOL noneditableInlineGroup=[role isEqual:@"AXGroup"] && [editable isKindOfClass:NSNumber.class] && ![editable boolValue];
    if (inlineMention || noneditableInlineGroup || [role isEqualToString:@"AXButton"] || [role isEqualToString:@"AXLink"]) {
        NSString *label = IMAXInlineLabelText(element, 0);
        if (label.length > 0) {
            [labels addObject:IMAXNativeChipLabel(element, label)];
            return;
        }
    }
    NSArray *children = IMAxCopyAttribute(element, kAXChildrenAttribute);
    if (![children isKindOfClass:NSArray.class]) return;
    for (id child in children) {
        if (*budget == 0) break;
        IMAxCollectInlineChipLabels((__bridge AXUIElementRef)child, depth + 1, budget, labels);
    }
}

NSString *IMReplaceObjectReplacementWithChipLabels(NSString *raw, AXUIElementRef element) {
    if (!raw.length || [raw rangeOfString:@"\uFFFC"].location == NSNotFound) return raw;
    NSMutableArray<NSString *> *labels = [NSMutableArray array];
    NSUInteger budget = 240;
    IMAxCollectInlineChipLabels(element, 0, &budget, labels);
    NSMutableString *rebuilt = [NSMutableString stringWithCapacity:raw.length + 32];
    NSUInteger labelIdx = 0;
    for (NSUInteger i = 0; i < raw.length; i++) {
        unichar c = [raw characterAtIndex:i];
        if (c == 0xFFFC) {
            if (labelIdx < labels.count) {
                [rebuilt appendString:labels[labelIdx++]];
            } else [rebuilt appendString:@"\uFFFC"];
        } else {
            [rebuilt appendFormat:@"%C", c];
        }
    }
    return rebuilt;
}

NSString *IMAxReadTextValueEx(AXUIElementRef element,
                                     BOOL *outUsedStructuredList,
                                     NSRange *outSelectedRange,
                                     BOOL *outHasSelectedRange) {
    if (outUsedStructuredList) *outUsedStructuredList = NO;
    if (outSelectedRange) *outSelectedRange = NSMakeRange(0, 0);
    if (outHasSelectedRange) *outHasSelectedRange = NO;
    if (!element) return @"";

    NSRange sel = NSMakeRange(0, 0);
    BOOL hasSel = IMAxReadSelectedRange(element, &sel);
    if (outSelectedRange) *outSelectedRange = sel;
    if (outHasSelectedRange) *outHasSelectedRange = hasSel;

    // If AXNumberOfCharacters is explicitly 0 on a contenteditable/text input, any AXValue string is a CSS ::before placeholder!
    id charCountObj = IMAxCopyAttribute(element, kAXNumberOfCharactersAttribute);
    if ([charCountObj isKindOfClass:NSNumber.class] && [charCountObj integerValue] == 0) {
        return @"";
    }

    id placeholderObj = IMAxCopyAttribute(element, kAXPlaceholderValueAttribute);
    id descObj = IMAxCopyAttribute(element, kAXDescriptionAttribute);
    id titleObj = IMAxCopyAttribute(element, kAXTitleAttribute);
    NSString *placeholder = [placeholderObj isKindOfClass:NSString.class] ? placeholderObj : nil;
    NSString *desc = [descObj isKindOfClass:NSString.class] ? descObj : nil;
    NSString *title = [titleObj isKindOfClass:NSString.class] ? titleObj : nil;

    if (IMAxHasListChildren(element, 0)) {
        NSUInteger budget = 480;
        NSMutableArray<NSString *> *lines = [NSMutableArray array];
        IMAxCollectStructuredText(element, 0, &budget, lines);
        if (lines.count > 0) {
            NSString *joined = [lines componentsJoinedByString:@"\n"];
            if (InputMirrorIsPlaceholderText(joined, placeholder, desc, title, sel)) return @"";
            if (joined.length > 0) {
                if (outUsedStructuredList) *outUsedStructuredList = YES;
                return IMReplaceObjectReplacementWithChipLabels(joined, element);
            }
        }
    }

    id value = IMAxCopyAttribute(element, kAXValueAttribute);
    if ([value isKindOfClass:NSString.class]) {
        NSString *str = (NSString *)value;
        if (InputMirrorIsPlaceholderText(str, placeholder, desc, title, sel)) return @"";
        if (str.length > 0) {
            if ([str rangeOfString:@"\uFFFC"].location != NSNotFound && outUsedStructuredList) {
                *outUsedStructuredList = YES;
            }
            return IMReplaceObjectReplacementWithChipLabels(str, element);
        }
    }
    if ([charCountObj isKindOfClass:NSNumber.class]) {
        NSInteger count = [charCountObj integerValue];
        if (count > 0 && count < 200000) {
            CFRange range = CFRangeMake(0, count);
            AXValueRef rangeVal = AXValueCreate(kAXValueCFRangeType, &range);
            if (rangeVal) {
                CFTypeRef outStr = NULL;
                AXError err = AXUIElementCopyParameterizedAttributeValue(
                    element, kAXStringForRangeParameterizedAttribute, rangeVal, &outStr);
                CFRelease(rangeVal);
                if (err == kAXErrorSuccess && outStr) {
                    id bridged = CFBridgingRelease(outStr);
                    if ([bridged isKindOfClass:NSString.class]) {
                        NSString *s = (NSString *)bridged;
                        if (InputMirrorIsPlaceholderText(s, placeholder, desc, title, sel)) return @"";
                        if ([s rangeOfString:@"\uFFFC"].location != NSNotFound && outUsedStructuredList) {
                            *outUsedStructuredList = YES;
                        }
                        return IMReplaceObjectReplacementWithChipLabels(s, element);
                    }
                }
            }
        }
    }
    if ([value isKindOfClass:NSString.class]) {
        NSString *str = (NSString *)value;
        if (InputMirrorIsPlaceholderText(str, placeholder, desc, title, sel)) return @"";
        return IMReplaceObjectReplacementWithChipLabels(str, element);
    }
    return @"";
}

NSString *IMAxReadTextValue(AXUIElementRef element, BOOL *outUsedStructuredList) {
    return IMAxReadTextValueEx(element, outUsedStructuredList, NULL, NULL);
}

BOOL IMAxIsEditableElement(AXUIElementRef element) {
    if (!element) return NO;
    id roleObj = IMAxCopyAttribute(element, kAXRoleAttribute);
    id subroleObj = IMAxCopyAttribute(element, kAXSubroleAttribute);
    id descObj = IMAxCopyAttribute(element, kAXRoleDescriptionAttribute);
    id protectedObj = IMAxCopyAttribute(element, CFSTR("AXProtected"));
    id editableObj = IMAxCopyAttribute(element, CFSTR("AXEditable"));
    NSString *role = [roleObj isKindOfClass:NSString.class] ? roleObj : nil;
    NSString *subrole = [subroleObj isKindOfClass:NSString.class] ? subroleObj : nil;
    NSString *desc = [descObj isKindOfClass:NSString.class] ? descObj : nil;
    BOOL isProtected = [protectedObj isKindOfClass:NSNumber.class] && [protectedObj boolValue];
    BOOL editableAttr = [editableObj isKindOfClass:NSNumber.class] && [editableObj boolValue];
    BOOL valueSettable = IMAxIsAttributeSettable(element, kAXValueAttribute);
    BOOL hasSelectedRange = IMAxReadSelectedRange(element, NULL);
    return InputMirrorIsEditableMetadata(role, subrole, desc, isProtected, editableAttr, valueSettable, hasSelectedRange);
}

void IMSendKeyToPid(pid_t pid, CGKeyCode keyCode, CGEventFlags flags) {
    if (pid <= 0) return;
    CGEventSourceRef source = CGEventSourceCreate(kCGEventSourceStatePrivate);
    for (int down = 1; down >= 0; down--) {
        CGEventRef event = CGEventCreateKeyboardEvent(source, keyCode, down != 0);
        if (!event) continue;
        CGEventSetFlags(event, flags);
        CGEventSetIntegerValueField(event, kCGEventSourceUserData, kInputMirrorSyntheticEventMarker);
        CGEventPostToPid(pid, event);
        CFRelease(event);
    }
    if (source) CFRelease(source);
}

void IMSendUnicodeTextToPidEx(pid_t pid, NSString *text, BOOL sendTriggerAsKeyCode) {
    if (pid <= 0 || !text.length) return;
    CGEventSourceRef source = CGEventSourceCreate(kCGEventSourceStatePrivate);
    NSUInteger len = text.length;
    NSUInteger i = 0;
    while (i < len) {
        unichar ch = [text characterAtIndex:i];
        if (ch == '\r') { i++; continue; }
        if (ch == '\n') {
            IMSendKeyToPid(pid, kVK_Return, kCGEventFlagMaskShift);
            i++;
            continue;
        }
        if (sendTriggerAsKeyCode && (ch == '/' || ch == '$' || ch == '@')) {
            CGKeyCode code = (ch == '/') ? kVK_ANSI_Slash : ((ch == '$') ? kVK_ANSI_4 : kVK_ANSI_2);
            CGEventFlags flags = (ch == '/') ? 0 : kCGEventFlagMaskShift;
            UniChar single = ch;
            for (int down = 1; down >= 0; down--) {
                CGEventRef event = CGEventCreateKeyboardEvent(source, code, down != 0);
                if (!event) continue;
                CGEventSetFlags(event, flags);
                CGEventSetIntegerValueField(event, kCGEventSourceUserData, kInputMirrorSyntheticEventMarker);
                CGEventKeyboardSetUnicodeString(event, 1, &single);
                CGEventPostToPid(pid, event);
                CFRelease(event);
            }
            i++;
            continue;
        }
        NSUInteger start = i;
        while (i < len && (i - start) < 16) {
            unichar c = [text characterAtIndex:i];
            if (c == '\n' || c == '\r') break;
            if (sendTriggerAsKeyCode && (c == '/' || c == '$' || c == '@')) break;
            // Avoid splitting a UTF-16 surrogate pair (e.g. Emoji) across chunk boundaries
            if ((i - start) == 15 && c >= 0xD800 && c <= 0xDBFF) break;
            i++;
        }
        NSUInteger chunkLen = i - start;
        if (chunkLen == 0) { i++; continue; }
        UniChar buf[16];
        [text getCharacters:buf range:NSMakeRange(start, chunkLen)];
        for (int down = 1; down >= 0; down--) {
            CGEventRef event = CGEventCreateKeyboardEvent(source, 0, down != 0);
            if (!event) continue;
            CGEventSetFlags(event, 0);
            CGEventSetIntegerValueField(event, kCGEventSourceUserData, kInputMirrorSyntheticEventMarker);
            CGEventKeyboardSetUnicodeString(event, (UniCharCount)chunkLen, buf);
            CGEventPostToPid(pid, event);
            CFRelease(event);
        }
    }
    if (source) CFRelease(source);
}


NSDictionary *IMAXNotificationResults(AXError (^registrar)(CFStringRef)) {
    NSMutableDictionary *result=NSMutableDictionary.new; NSUInteger supported=0;
    NSArray *names=@[(__bridge NSString *)kAXFocusedUIElementChangedNotification,(__bridge NSString *)kAXValueChangedNotification,(__bridge NSString *)kAXSelectedTextChangedNotification,(__bridge NSString *)kAXFocusedWindowChangedNotification];
    for (NSString *name in names) { AXError status=registrar((__bridge CFStringRef)name); result[name]=@(status); if (status==kAXErrorSuccess) supported++; }
    result[@"supported_count"]=@(supported); return result;
}
NSDictionary *IMAXRegisterNotifications(AXObserverRef observer, AXUIElementRef app, void *context) {
    return IMAXNotificationResults(^AXError(CFStringRef name) { return AXObserverAddNotification(observer,app,name,context); });
}

id IMAXFocusedWindowForPID(pid_t pid) {
    if (pid<=0) return nil;
    AXUIElementRef app=IMAxCreateApplication(pid,kMirrorAXPollTimeoutSeconds); if (!app) return nil;
    id window=IMAxCopyAttribute(app,kAXFocusedWindowAttribute); CFRelease(app); return window;
}
BOOL IMAXTargetWindowMatches(pid_t pid, id expectedWindow) {
    if (pid<=0 || NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier!=pid) return NO;
    if (!expectedWindow) return YES;
    id current=IMAXFocusedWindowForPID(pid);
    return current && CFEqual((__bridge CFTypeRef)expectedWindow,(__bridge CFTypeRef)current);
}

static BOOL IMAXIsElement(id value) {
    return value && CFGetTypeID((__bridge CFTypeRef)value) == AXUIElementGetTypeID();
}

static id IMAXWindowForElement(AXUIElementRef element) {
    id cursor = element ? (__bridge id)element : nil;
    for (NSUInteger depth = 0; IMAXIsElement(cursor) && depth < 12; depth++) {
        AXUIElementRef node = (__bridge AXUIElementRef)cursor;
        if ([IMAXStringAttribute(node, kAXRoleAttribute) isEqualToString:@"AXWindow"]) return cursor;
        id window = IMAxCopyAttribute(node, kAXWindowAttribute);
        if (IMAXIsElement(window)) return window;
        cursor = IMAxCopyAttribute(node, kAXParentAttribute);
    }
    return nil;
}

static BOOL IMAXReadFrame(AXUIElementRef element, CGRect *frame) {
    id position = IMAxCopyAttribute(element, kAXPositionAttribute);
    id size = IMAxCopyAttribute(element, kAXSizeAttribute);
    if (!position || !size || CFGetTypeID((__bridge CFTypeRef)position) != AXValueGetTypeID() ||
        CFGetTypeID((__bridge CFTypeRef)size) != AXValueGetTypeID()) return NO;
    CGPoint point = CGPointZero; CGSize dimensions = CGSizeZero;
    if (!AXValueGetValue((__bridge AXValueRef)position, kAXValueCGPointType, &point) ||
        !AXValueGetValue((__bridge AXValueRef)size, kAXValueCGSizeType, &dimensions) ||
        !isfinite(point.x) || !isfinite(point.y) || !isfinite(dimensions.width) || !isfinite(dimensions.height) ||
        dimensions.width <= 0 || dimensions.height <= 0) return NO;
    if (frame) *frame = (CGRect){point, dimensions};
    return YES;
}

static NSString *IMAXElementIdentifier(AXUIElementRef element) {
    NSString *identifier = IMAXStringAttribute(element, kAXIdentifierAttribute);
    return identifier.length ? identifier : IMAXStringAttribute(element, CFSTR("AXDOMIdentifier"));
}

static NSString *IMAXThreadURLIdentity(NSString *url) {
    NSURLComponents *parts = [NSURLComponents componentsWithString:url];
    NSString *scheme = parts.scheme.lowercaseString;
    if (!scheme.length || [scheme isEqualToString:@"file"]) return nil;
    NSString *path = parts.path ?: @"";
    NSString *fragment = parts.fragment ?: @"";
    // A workspace document or bundle index identifies more than one conversation.
    NSString *route = [path stringByAppendingFormat:@"/%@", fragment];
    NSString *thread = nil;
    NSRegularExpression *routePattern = IMRegex(@"(?:^|/)(?:thread|conversation|chat|c)/([^/?#]+)");
    NSTextCheckingResult *match = [routePattern firstMatchInString:route options:0 range:NSMakeRange(0, route.length)];
    if (match) thread = [route substringWithRange:[match rangeAtIndex:1]];
    for (NSURLQueryItem *item in parts.queryItems) {
        NSString *name = item.name.lowercaseString;
        if (!thread.length && item.value.length && [@[@"threadid", @"thread_id", @"conversationid", @"conversation_id"] containsObject:name]) thread = item.value;
    }
    if (!thread.length) return nil;
    return [NSString stringWithFormat:@"%@://%@|thread:%@", scheme, parts.host.lowercaseString ?: @"", thread];
}

IMDraftScopeStrength IMDraftScopeStrengthForKey(NSString *key) {
    if ([key hasPrefix:@"v2|strong|"]) return IMDraftScopeStrong;
    if ([key hasPrefix:@"v2|medium|"]) return IMDraftScopeMedium;
    return key.length && ![key hasPrefix:@"v2|"] ? IMDraftScopeMedium : IMDraftScopeWeak;
}
NSString *IMAXDraftContextKeyInWorkspace(pid_t pid, AXUIElementRef element, NSString *workspace) {
    if(pid<=0 || !element)return nil;
    NSTimeInterval deadline=NSProcessInfo.processInfo.systemUptime+0.18;
    id window=IMAXWindowForElement(element); if(!window)return nil;
    NSString *document=IMAXStringAttribute((__bridge AXUIElementRef)window,kAXDocumentAttribute);
    NSString *windowTitle=IMAXStringAttribute((__bridge AXUIElementRef)window,kAXTitleAttribute);
    NSString *webURL=@"", *webTitle=@"";
    id cursor=(__bridge id)element;
    for(NSUInteger depth=0;IMAXIsElement(cursor)&&depth<10;depth++) {
        if(NSProcessInfo.processInfo.systemUptime>=deadline)return nil;
        AXUIElementRef node=(__bridge AXUIElementRef)cursor;
        NSString *role=IMAXStringAttribute(node,kAXRoleAttribute);
        if([role isEqual:@"AXWebArea"]) {
            webURL=IMAXStringAttribute(node,kAXURLAttribute);
            webTitle=IMAXStringAttribute(node,kAXTitleAttribute); break;
        }
        if([role isEqual:@"AXWindow"])break;
        cursor=IMAxCopyAttribute(node,kAXParentAttribute);
    }
    NSString *bundle=[NSRunningApplication runningApplicationWithProcessIdentifier:pid].bundleIdentifier.lowercaseString ?: @"unknown-app";
    NSString *thread=IMAXThreadURLIdentity(webURL) ?: IMAXThreadURLIdentity(document);
    if(thread.length)return [NSString stringWithFormat:@"v2|strong|%@|%@",bundle,thread];
    NSString *projectName=workspace.lastPathComponent.lowercaseString;
    NSString *documentName=[NSURL URLWithString:document].path.lastPathComponent.lowercaseString;
    for(NSString *raw in @[webTitle ?: @"",windowTitle ?: @""]) {
        NSString *title=[IMTrimWhitespaceAndNBSP(raw) precomposedStringWithCanonicalMapping];
        NSString *lower=title.lowercaseString;
        if(!lower.length || [@[@"codex",@"chatgpt",@"claude",@"new chat",@"untitled",@"新聊天",@"新建对话",@"新对话"] containsObject:lower] ||
           (projectName.length && [lower isEqual:projectName]) || (documentName.length && [lower isEqual:documentName]))continue;
        return [NSString stringWithFormat:@"v2|medium|%@|pid:%d|title:%@",bundle,pid,title];
    }
    return [NSString stringWithFormat:@"v2|weak|%@|pid:%d",bundle,pid];
}
NSString *IMAXDraftContextKey(pid_t pid, AXUIElementRef element) { return IMAXDraftContextKeyInWorkspace(pid,element,nil); }

static BOOL IMAXIsWithinInput(AXUIElementRef child, AXUIElementRef ancestor) {
    id cursor = child ? (__bridge id)child : nil;
    for (NSUInteger depth = 0; IMAXIsElement(cursor) && depth < 5; depth++) {
        if (CFEqual((__bridge CFTypeRef)cursor, ancestor)) return YES;
        AXUIElementRef node = (__bridge AXUIElementRef)cursor;
        NSString *role = IMAXStringAttribute(node, kAXRoleAttribute);
        if ([role isEqualToString:@"AXWebArea"] || [role isEqualToString:@"AXWindow"]) break;
        cursor = IMAxCopyAttribute(node, kAXParentAttribute);
    }
    return NO;
}

AXUIElementRef IMAXCopyResolvedTargetInput(pid_t pid, AXUIElementRef expectedElement, id expectedWindow, NSString *expectedContextKey) {
    if(pid<=0 || !expectedElement || !expectedWindow || !IMAXTargetWindowMatches(pid,expectedWindow))return NULL;
    AXUIElementRef app=IMAxCreateApplication(pid,kMirrorAXPollTimeoutSeconds);
    id cursor=IMAxCopyAttribute(app,kAXFocusedUIElementAttribute); if(app)CFRelease(app);
    for(NSUInteger depth=0;IMAXIsElement(cursor)&&depth<5;depth++) {
        AXUIElementRef candidate=(__bridge AXUIElementRef)cursor;
        NSString *role=IMAXStringAttribute(candidate,kAXRoleAttribute);
        if([role isEqual:@"AXWindow"] || [role isEqual:@"AXWebArea"])break;
        if(IMAxIsEditableElement(candidate)) {
            id window=IMAXWindowForElement(candidate);
            if(!window || !CFEqual((__bridge CFTypeRef)window,(__bridge CFTypeRef)expectedWindow))return NULL;
            if(expectedContextKey.length && IMDraftScopeStrengthForKey(expectedContextKey)!=IMDraftScopeWeak) {
                if(![IMAXDraftContextKey(pid,candidate) isEqual:expectedContextKey])return NULL;
                return (AXUIElementRef)CFRetain(candidate);
            }
            if(CFEqual(candidate,expectedElement)||IMAXIsWithinInput(candidate,expectedElement)||IMAXIsWithinInput(expectedElement,candidate))return (AXUIElementRef)CFRetain(candidate);
            return NULL;
        }
        cursor=IMAxCopyAttribute(candidate,kAXParentAttribute);
    }
    return NULL;
}

BOOL IMAXTargetInputIsFocused(pid_t pid, AXUIElementRef expectedElement) {
    id window = IMAXWindowForElement(expectedElement);
    // Ordinary equality/ancestor checks need no URL/geometry traversal on every live keystroke.
    AXUIElementRef resolved = IMAXCopyResolvedTargetInput(pid, expectedElement, window, nil);
    if (!resolved) resolved = IMAXCopyResolvedTargetInput(pid, expectedElement, window, IMAXDraftContextKey(pid, expectedElement));
    if (resolved) CFRelease(resolved);
    return resolved != NULL;
}

NSInteger IMAXSubmitButtonKindForMetadata(NSString *label, NSString *identifier, NSString *classes) {
    NSString *name=IMTrimWhitespaceAndNBSP(label).lowercaseString;
    if([@[@"send",@"send message",@"发送",@"发送消息",@"傳送",@"傳送訊息"] containsObject:name])return 1;
    if([@[@"queue",@"排队",@"加入队列"] containsObject:name])return 2;
    if([@[@"steer",@"引导"] containsObject:name])return 3;
    NSString *metadata=[NSString stringWithFormat:@"%@ %@ %@",name,identifier ?: @"",classes ?: @""].lowercaseString;
    for(NSString *excluded in @[@"stop",@"cancel",@"queue",@"steer",@"voice",@"attach",@"audio"])
        if([metadata containsString:excluded])return 0;
    return [IMRegex(@"(?:^|[\\s_-])(?:send|submit)(?:$|[\\s_-])") firstMatchInString:metadata options:0 range:NSMakeRange(0,metadata.length)] ? 1:0;
}
NSInteger IMAXPreferredSubmitButtonIndex(NSArray<NSNumber *> *kinds) {
    for(NSNumber *kind in @[@1,@2,@3]) {
        NSMutableArray *indexes=NSMutableArray.new;
        for(NSUInteger i=0;i<kinds.count;i++)if([kinds[i] isEqual:kind])[indexes addObject:@(i)];
        if(indexes.count)return indexes.count==1 ? [indexes[0] integerValue] : NSNotFound;
    }
    return NSNotFound;
}
IMAXSubmitResult IMAXSubmitResultForAXError(AXError error) {
    switch(error) {
        case kAXErrorActionUnsupported: case kAXErrorAttributeUnsupported: case kAXErrorInvalidUIElement:
        case kAXErrorAPIDisabled: case kAXErrorNoValue: case kAXErrorIllegalArgument: return IMAXSubmitNotDispatched;
        default:return IMAXSubmitDispatched; // Includes success, CannotComplete and ambiguous Failure.
    }
}

static void IMAXCollectComposerButtons(AXUIElementRef node, AXUIElementRef input, CGRect inputFrame,
    NSUInteger depth, NSUInteger *budget, NSUInteger *inputCount, BOOL *truncated, NSMutableArray *buttons, NSTimeInterval deadline) {
    if (!node || depth > 7 || *budget == 0 || NSProcessInfo.processInfo.systemUptime >= deadline) { *truncated = YES; return; }
    (*budget)--;
    NSString *role = IMAXStringAttribute(node, kAXRoleAttribute);
    if ([role isEqualToString:@"AXWindow"] || [role isEqualToString:@"AXWebArea"] ||
        [role isEqualToString:@"AXDialog"] || [role isEqualToString:@"AXMenu"]) return;
    if (CFEqual(node, input) || [role isEqualToString:@"AXTextArea"] || [role isEqualToString:@"AXTextField"] || [role isEqualToString:@"AXComboBox"]) {
        CGRect frame = CGRectZero;
        if (CFEqual(node, input) || IMAXReadFrame(node, &frame)) (*inputCount)++;
        return;
    }
    if ([role isEqualToString:@"AXButton"]) {
        NSString *name = IMAXStringAttribute(node, kAXTitleAttribute);
        if (!name.length) name = IMAXStringAttribute(node, kAXDescriptionAttribute);
        if (!name.length) name = IMAXStringAttribute(node, kAXHelpAttribute);
        CGRect frame = CGRectZero;
        NSInteger kind=IMAXSubmitButtonKindForMetadata(name,IMAXElementIdentifier(node),IMAXDOMClasses(node));
        if (kind && IMAXReadFrame(node, &frame) &&
            CGRectGetWidth(frame) <= 180 && CGRectGetHeight(frame) <= 90 &&
            CGRectGetMidX(frame) >= CGRectGetMinX(inputFrame) - 80 && CGRectGetMidX(frame) <= CGRectGetMaxX(inputFrame) + 80 &&
            CGRectGetMidY(frame) >= CGRectGetMinY(inputFrame) - 90 && CGRectGetMidY(frame) <= CGRectGetMaxY(inputFrame) + 150)
            [buttons addObject:@{@"element":(__bridge id)node,@"kind":@(kind)}];
        return;
    }
    id children = IMAxCopyAttribute(node, kAXChildrenAttribute);
    if (![children isKindOfClass:NSArray.class]) return;
    if ([children count] > *budget) { *truncated = YES; return; }
    for (id child in children) {
        if (*inputCount > 1) return;
        if (IMAXIsElement(child)) IMAXCollectComposerButtons((__bridge AXUIElementRef)child, input, inputFrame, depth + 1, budget, inputCount, truncated, buttons, deadline);
    }
}

IMAXSubmitResult IMAXPressSubmitButtonDetailed(pid_t pid, AXUIElementRef expectedElement, id expectedWindow, NSMutableDictionary *diagnostic) {
    diagnostic[@"ax_button_count"]=@0;diagnostic[@"ax_button_enabled"]=@NO;
    NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + 0.25;
    if (pid <= 0 || !expectedElement || !expectedWindow || !IMAXTargetWindowMatches(pid, expectedWindow) ||
        !IMAXTargetInputIsFocused(pid, expectedElement)) return IMAXSubmitUnavailable;
    CGRect inputFrame = CGRectZero;
    if (!IMAXReadFrame(expectedElement, &inputFrame)) return IMAXSubmitUnavailable;
    id scope = IMAxCopyAttribute(expectedElement, kAXParentAttribute);
    NSUInteger budget = 160;
    for (NSUInteger level = 0; IMAXIsElement(scope) && level < 7; level++) {
        if (NSProcessInfo.processInfo.systemUptime >= deadline) return IMAXSubmitUnavailable;
        AXUIElementRef root = (__bridge AXUIElementRef)scope;
        NSString *role = IMAXStringAttribute(root, kAXRoleAttribute);
        if ([role isEqualToString:@"AXWebArea"] || [role isEqualToString:@"AXWindow"] || [role isEqualToString:@"AXApplication"]) break;
        CGRect scopeFrame = CGRectZero;
        BOOL hasScopeFrame = IMAXReadFrame(root, &scopeFrame);
        // Do not expand from a compact composer into its surrounding transcript or another chat pane.
        if (hasScopeFrame && (CGRectGetHeight(scopeFrame) > CGRectGetHeight(inputFrame) + 320 ||
            CGRectGetWidth(scopeFrame) > CGRectGetWidth(inputFrame) + 420)) return IMAXSubmitUnavailable;
        BOOL composerClass = [IMAXDOMClasses(root).lowercaseString containsString:@"composer"] ||
            [IMAXElementIdentifier(root).lowercaseString containsString:@"composer"];
        if (!hasScopeFrame && !composerClass) { scope = IMAxCopyAttribute(root, kAXParentAttribute); continue; }
        NSUInteger inputs = 0; BOOL truncated = NO;
        NSMutableArray *buttons = NSMutableArray.new;
        IMAXCollectComposerButtons(root, expectedElement, inputFrame, 0, &budget, &inputs, &truncated, buttons, deadline);
        // Never expand into a sibling composer or choose between two possible submit controls.
        if (inputs > 1 || truncated) return IMAXSubmitNotDispatched;
        diagnostic[@"ax_button_count"]=@(buttons.count);
        NSInteger chosen=IMAXPreferredSubmitButtonIndex([buttons valueForKey:@"kind"]);
        if (inputs == 1 && chosen != NSNotFound) {
            AXUIElementRef button = (__bridge AXUIElementRef)buttons[(NSUInteger)chosen][@"element"];
            id enabled = IMAxCopyAttribute(button, kAXEnabledAttribute);
            diagnostic[@"ax_button_enabled"]=[enabled isKindOfClass:NSNumber.class] ? enabled:@NO;
            diagnostic[@"submit_route"]=[buttons[(NSUInteger)chosen][@"kind"] integerValue]==2 ? @"axpress-queue":@"axpress-primary";
            if ([enabled isKindOfClass:NSNumber.class] && ![enabled boolValue]) return IMAXSubmitDisabled;
            if (![enabled isKindOfClass:NSNumber.class]) return IMAXSubmitUnavailable;
            CFArrayRef actions = NULL;
            BOOL pressable = AXUIElementCopyActionNames(button, &actions) == kAXErrorSuccess && actions &&
                CFArrayContainsValue(actions, CFRangeMake(0, CFArrayGetCount(actions)), kAXPressAction);
            if (actions) CFRelease(actions);
            if (!pressable) return IMAXSubmitUnavailable;
            if (NSProcessInfo.processInfo.systemUptime >= deadline) return IMAXSubmitUnavailable;
            if (!IMAXTargetWindowMatches(pid, expectedWindow) || !IMAXTargetInputIsFocused(pid, expectedElement)) return IMAXSubmitUnavailable;
            AXError result = AXUIElementPerformAction(button, kAXPressAction);
            // A timeout can happen after delivery. The caller must check consumption instead of submitting twice.
            return IMAXSubmitResultForAXError(result);
        }
        scope = IMAxCopyAttribute(root, kAXParentAttribute);
    }
    return IMAXSubmitUnavailable;
}

BOOL IMAXPressEditMenuItem(pid_t pid, AXUIElementRef input, id window, BOOL paste) {
    if(!IMAXTargetWindowMatches(pid,window) || !IMAXTargetInputIsFocused(pid,input))return NO;
    NSTimeInterval deadline=NSProcessInfo.processInfo.systemUptime+0.15;
    AXUIElementRef app=IMAxCreateApplication(pid,kMirrorAXPollTimeoutSeconds);
    id menu=IMAxCopyAttribute(app,kAXMenuBarAttribute); if(app)CFRelease(app);
    NSMutableArray *queue=menu ? [NSMutableArray arrayWithObject:menu] : NSMutableArray.new;
    for(NSUInteger count=0;queue.count && count<100 && NSProcessInfo.processInfo.systemUptime<deadline;count++) {
        id node=queue.firstObject;[queue removeObjectAtIndex:0];
        NSString *role=IMAxCopyAttribute((__bridge AXUIElementRef)node,kAXRoleAttribute);
        NSString *name=IMAxCopyAttribute((__bridge AXUIElementRef)node,kAXTitleAttribute);
        NSString *key=IMAxCopyAttribute((__bridge AXUIElementRef)node,CFSTR("AXMenuItemCmdChar"));
        NSNumber *modifiers=IMAxCopyAttribute((__bridge AXUIElementRef)node,CFSTR("AXMenuItemCmdModifiers"));
        BOOL shortcut=[key.lowercaseString isEqual:paste?@"v":@"a"] && [modifiers isKindOfClass:NSNumber.class] && modifiers.integerValue==0;
        BOOL title=[(paste?@[@"Paste",@"粘贴",@"貼上"]:@[@"Select All",@"全选",@"全選"]) containsObject:name ?: @""];
        if([role isEqual:@"AXMenuItem"] && (shortcut||title)) {
            if(!IMAXTargetWindowMatches(pid,window) || !IMAXTargetInputIsFocused(pid,input))return NO;
            return AXUIElementPerformAction((__bridge AXUIElementRef)node,kAXPressAction)==kAXErrorSuccess;
        }
        NSArray *children=IMAxCopyAttribute((__bridge AXUIElementRef)node,kAXChildrenAttribute);
        if([children isKindOfClass:NSArray.class])[queue addObjectsFromArray:children];
    }
    return NO;
}

IMAXSubmitResult IMAXPressSubmitButton(pid_t pid, AXUIElementRef input, id window) { return IMAXPressSubmitButtonDetailed(pid,input,window,nil); }
