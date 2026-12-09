#include <math.h>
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
        if ([str isEqualToString:@"\n"] && (!hasSel || (sel.location == 0 && sel.length == 0))) return @"";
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
                        if ([s isEqualToString:@"\n"] && (!hasSel || (sel.location == 0 && sel.length == 0))) return @"";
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
        if ([str isEqualToString:@"\n"] && (!hasSel || (sel.location == 0 && sel.length == 0))) return @"";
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

id IMAXFocusedWindowForPIDWithTimeout(pid_t pid, float timeout, AXError *error) {
    if (error) *error = kAXErrorIllegalArgument;
    if (pid <= 0) return nil;
    AXUIElementRef app = IMAxCreateApplication(pid, timeout);
    if (!app) return nil;
    id window = IMAxCopyAttributeEx(app, kAXFocusedWindowAttribute, error);
    CFRelease(app);
    return window;
}
id IMAXFocusedWindowForPID(pid_t pid) {
    return IMAXFocusedWindowForPIDWithTimeout(pid, kMirrorAXPollTimeoutSeconds, NULL);
}
BOOL IMAXWindowQueryMatches(id expectedWindow, id current, AXError windowError,
                            id focus, id elementWindow, AXError elementError,
                            NSMutableDictionary *record) {
    if (!expectedWindow) {
        record[@"window_check_code"] = @"window_nil";
        IMAXAckReject(record, @"R_FOCUSED_WINDOW_NIL", kAXErrorSuccess);
        return NO;
    }
    if (current) {
        if (windowError != kAXErrorSuccess) {
            record[@"window_check_code"] = @"window_ax_error";
            IMAXAckReject(record, @"R_FOCUS_WINDOW_AX_ERROR", windowError);
            return NO;
        }
        BOOL same = CFEqual((__bridge CFTypeRef)expectedWindow, (__bridge CFTypeRef)current);
        record[@"window_check_code"] = same ? @"ok" : @"window_mismatch";
        if (!same) IMAXAckReject(record, @"R_FOCUSED_WINDOW_MISMATCH", kAXErrorSuccess);
        return same;
    }
    BOOL mayFallback = IMAxErrorIsAllowedMissing(windowError) || windowError == kAXErrorCannotComplete;
    if (mayFallback && focus && elementWindow && elementError == kAXErrorSuccess) {
        BOOL same = CFEqual((__bridge CFTypeRef)expectedWindow, (__bridge CFTypeRef)elementWindow);
        record[@"window_check_code"] = same ? @"fallback_element_window" : @"window_mismatch";
        if (!same) IMAXAckReject(record, @"R_FOCUSED_WINDOW_MISMATCH", kAXErrorSuccess);
        return same;
    }
    AXError failure = !mayFallback ? windowError :
        (!IMAxErrorIsAllowedMissing(elementError) ? elementError : windowError);
    BOOL failed = !IMAxErrorIsAllowedMissing(failure);
    record[@"window_check_code"] = failed ? @"window_ax_error" : @"window_nil";
    IMAXAckReject(record, failed ? @"R_FOCUS_WINDOW_AX_ERROR" : @"R_FOCUSED_WINDOW_NIL", failure);
    return NO;
}
BOOL IMAXTargetWindowMatchesWithAck(pid_t pid, id expectedWindow, NSMutableDictionary *record) {
    if (pid<=0 || NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier!=pid) {
        record[@"window_check_code"] = @"not_frontmost";
        IMAXAckReject(record, @"R_TARGET_NOT_FRONTMOST", kAXErrorSuccess);
        return NO;
    }
    if (!expectedWindow) return YES;
    AXError windowError = kAXErrorSuccess, elementError = kAXErrorSuccess;
    id current = IMAXFocusedWindowForPIDWithTimeout(pid, kMirrorAXFlushTimeoutSeconds, &windowError);
    id focus = nil, elementWindow = nil;
    if (!current && (IMAxErrorIsAllowedMissing(windowError) || windowError == kAXErrorCannotComplete)) {
        IMAXSubmissionReader *reader = IMAXSubmissionReader.new;
        focus = [reader focusedElementForPID:pid error:&elementError];
        if (focus && elementError == kAXErrorSuccess)
            elementWindow = [reader windowForElement:focus error:&elementError];
    }
    return IMAXWindowQueryMatches(expectedWindow, current, windowError, focus, elementWindow, elementError, record);
}
BOOL IMAXTargetWindowMatches(pid_t pid, id expectedWindow) { return IMAXTargetWindowMatchesWithAck(pid, expectedWindow, nil); }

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
NSString *IMAXDraftContextKeyForMetadata(NSString *bundle, pid_t pid, NSString *document, NSString *windowTitle, NSString *webURL, NSString *webTitle, NSString *workspace) {
    bundle = bundle.lowercaseString ?: @"unknown-app";
    document = document ?: @"";
    webURL = webURL ?: @"";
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
NSString *IMAXDraftContextKeyInWorkspace(pid_t pid, AXUIElementRef element, NSString *workspace) {
    if (pid <= 0 || !element) return nil;
    AXError error = kAXErrorSuccess;
    return [IMAXSubmissionReader.new contextForElement:(__bridge id)element pid:pid workspace:workspace error:&error];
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

static AXUIElementRef IMAXCopyFocusedTargetInputInWorkspace(pid_t pid, AXUIElementRef expectedElement, id expectedWindow, NSString *expectedContextKey, NSString *workspace) {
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
            if (expectedContextKey.length) {
                if (CFEqual(candidate, expectedElement) ||
                    IMAXIsWithinInput(candidate, expectedElement) ||
                    IMAXIsWithinInput(expectedElement, candidate)) {
                    if (IMDraftScopeStrengthForKey(expectedContextKey) != IMDraftScopeWeak &&
                        ![IMAXDraftContextKeyInWorkspace(pid, candidate, workspace) isEqual:expectedContextKey]) return NULL;
                    return (AXUIElementRef)CFRetain(candidate);
                }
                id replacement = IMAXResolveSyncTargetInput(pid, (__bridge id)expectedElement, expectedWindow,
                    expectedContextKey, workspace, IMAXSubmissionReader.new);
                return [replacement isEqual:(__bridge id)candidate] ? (AXUIElementRef)CFRetain(candidate) : NULL;
            }
            if (CFEqual(candidate,expectedElement) || IMAXIsWithinInput(candidate,expectedElement) || IMAXIsWithinInput(expectedElement,candidate))
                return (AXUIElementRef)CFRetain(candidate);
            return NULL;
        }
        cursor=IMAxCopyAttribute(candidate,kAXParentAttribute);
    }
    return NULL;
}

AXUIElementRef IMAXCopyResolvedTargetInputInWorkspace(pid_t pid, AXUIElementRef expectedElement, id expectedWindow, NSString *expectedContextKey, NSString *workspace) {
    AXUIElementRef focused = IMAXCopyFocusedTargetInputInWorkspace(pid, expectedElement, expectedWindow, expectedContextKey, workspace);
    if (focused) return focused;
    id remounted = IMAXResolveSyncTargetInput(pid, (__bridge id)expectedElement, expectedWindow,
                                            expectedContextKey, workspace, IMAXSubmissionReader.new);
    return remounted ? (AXUIElementRef)CFRetain((__bridge CFTypeRef)remounted) : NULL;
}

AXUIElementRef IMAXCopyResolvedTargetInput(pid_t pid, AXUIElementRef expectedElement, id expectedWindow, NSString *expectedContextKey) {
    return IMAXCopyResolvedTargetInputInWorkspace(pid, expectedElement, expectedWindow, expectedContextKey, nil);
}

BOOL IMAXTargetInputIsFocused(pid_t pid, AXUIElementRef expectedElement) {
    id window = IMAXWindowForElement(expectedElement);
    // Ordinary equality/ancestor checks need no URL/geometry traversal on every live keystroke.
    AXUIElementRef resolved = IMAXCopyFocusedTargetInputInWorkspace(pid, expectedElement, window, nil, nil);
    if (!resolved) resolved = IMAXCopyFocusedTargetInputInWorkspace(pid, expectedElement, window, IMAXDraftContextKey(pid, expectedElement), nil);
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
BOOL IMAXFocusIsSubmitForReadback(pid_t pid, AXUIElementRef input, id window, NSString *contextKey, NSString *workspace) {
    if (!input || !window || !contextKey.length || ![IMAXWindowForElement(input) isEqual:window] ||
        !IMAxIsEditableElement(input) || ![IMAXDraftContextKeyInWorkspace(pid, input, workspace) isEqual:contextKey]) return NO;
    AXUIElementRef app = IMAxCreateApplication(pid, kMirrorAXPollTimeoutSeconds);
    if (!app) return NO;
    id focus = IMAxCopyAttribute(app, kAXFocusedUIElementAttribute);
    CFRelease(app);
    if (!IMAXIsElement(focus)) return NO;
    AXUIElementRef button = (__bridge AXUIElementRef)focus;
    if (![IMAXStringAttribute(button, kAXRoleAttribute) isEqual:@"AXButton"] ||
        ![IMAXWindowForElement(button) isEqual:window]) return NO;
    NSString *label = IMAXStringAttribute(button, kAXTitleAttribute);
    if (!label.length) label = IMAXStringAttribute(button, kAXDescriptionAttribute);
    return IMAXSubmitButtonKindForMetadata(label, IMAXElementIdentifier(button), IMAXDOMClasses(button)) > 0;
}

// Diagnostic data never contains values from AX or draft identities.
static NSDictionary<NSString *, NSSet *> *IMAXAckEnumFields(void) {
    static NSDictionary *fields;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSSet *strength = [NSSet setWithArray:@[@"weak", @"medium", @"strong"]];
        fields = @{
            @"trigger_source": [NSSet setWithArray:@[@"confirm_poll", @"fail_focus_probe", @"late_poll", @"manual_return_recheck", @"returned_scope_reconcile", @"passive_empty_focus_probe", @"schedule_state"]],
            @"reject_code": [NSSet setWithArray:@[
                @"R_NO_DISPATCHED_ELEMENT", @"R_EMPTY_SUBMITTED_TEXT", @"R_NATIVE_INPUT_CHANGED", @"R_TARGET_NOT_FRONTMOST", @"R_FOCUSED_WINDOW_NIL", @"R_FOCUSED_WINDOW_MISMATCH",
                @"R_FOCUS_QUERY_AX_ERROR", @"R_FOCUS_WINDOW_AX_ERROR", @"R_FOCUS_OTHER_WINDOW", @"R_FOCUS_EDITABLE_AX_ERROR", @"R_ORIGINAL_WINDOW_AX_ERROR", @"R_ORIGINAL_EDITABLE_AX_ERROR", @"R_WITHIN_AX_ERROR", @"R_ALIVE_OTHER_FOCUSED_INPUT", @"R_ALIVE_CONTEXT_AX_ERROR", @"R_ALIVE_CONTEXT_CHANGED", @"R_WEAK_CONTINUITY_LOST", @"R_WEAK_FOCUS_ROLE_AX_ERROR", @"R_WEAK_FOCUS_NIL", @"R_WEAK_FOCUS_UNSUPPORTED_ROLE", @"R_WEAK_BUTTON_NOT_ACTION", @"R_WEAK_BUTTON_OUTSIDE_IMMEDIATE_PARENT",
                @"R_REMOUNT_WEAK_FORBIDDEN", @"R_REMOUNT_SCAN_AX_OR_BUDGET", @"R_REMOUNT_SCAN_NONE", @"R_REMOUNT_SCAN_MULTIPLE", @"R_REMOUNT_SEARCH_INPUT", @"R_REMOUNT_CANDIDATE_WINDOW", @"R_REMOUNT_CONTEXT_AX_ERROR", @"R_REMOUNT_CONTEXT_CHANGED",
                @"R_VALUE_OR_COUNT_AX_ERROR", @"R_VALUE_EQUALS_SUBMITTED", @"R_VALUE_UNCONSUMED_TUPLE", @"R_PLACEHOLDER_AX_ERROR", @"R_BLOCKING_AX_OR_BUDGET", @"R_BLOCKING_CHILD_ROLE", @"R_BLOCKING_CHILD_VALUE", @"R_TEXT_READER_AX_ERROR", @"R_TEXT_READER_UNCONSUMED", @"ACK_CONSUMED_OK"]],
            @"scope_strength": strength,
            @"new_scope_strength": [strength setByAddingObject:@"none"],
            @"url_scheme_class": [NSSet setWithArray:@[@"none", @"http_https", @"file", @"custom"]],
            @"title_class": [NSSet setWithArray:@[@"empty", @"generic", @"workspace_or_doc", @"custom"]],
            @"focus_role_code": [NSSet setWithArray:@[@"none", @"editable", @"web_area", @"window", @"button", @"group", @"other"]],
            @"value_shape": [NSSet setWithArray:@[@"nil", @"empty", @"single_lf", @"eq_ax_placeholder", @"eq_desc_or_title", @"known_composer_placeholder", @"eq_submitted", @"other_nonempty"]],
            @"count_bucket": [NSSet setWithArray:@[@"missing", @"0", @"1", @"gt1"]],
            @"blocking_reason": [NSSet setWithArray:@[@"none", @"role_list", @"role_link", @"role_button", @"role_image", @"role_token", @"child_dom_placeholder", @"child_known_placeholder", @"child_eq_desc_or_title", @"child_other_value", @"budget_96", @"deadline_80ms", @"ax_error"]],
            @"root_sel_class": [NSSet setWithArray:@[@"missing",@"origin_0_0",@"nonzero",@"invalid_or_error"]],
            @"block_node_role": [NSSet setWithArray:@[@"static_text",@"group",@"editable",@"other"]],
            @"block_node_hidden": [NSSet setWithArray:@[@"0",@"1",@"missing"]],
            @"block_dom_class": [NSSet setWithArray:@[@"none",@"placeholder_or_empty",@"other_classes"]],
            @"block_match_class": [NSSet setWithArray:@[@"none",@"eq_submitted_exact_or_norm",@"part_of_submitted",@"eq_root_placeholder",@"eq_root_desc_or_title",@"eq_node_placeholder_desc_title",@"known_placeholder",@"unmatched_other"]],
            @"block_len_bucket": [NSSet setWithArray:@[@"0",@"1",@"2_to_64",@"gt64"]],
            @"block_leaf_bucket": [NSSet setWithArray:@[@"0",@"1",@"gt1"]],
            @"block_depth_bucket": [NSSet setWithArray:@[@"1",@"2_to_3",@"gt3"]],
            @"readback_shape": [NSSet setWithArray:@[@"not_reached", @"empty", @"single_lf", @"nil", @"fffc", @"nonempty"]]
        };
    });
    return fields;
}
NSDictionary *IMAXAckSanitize(NSDictionary *record) {
    NSMutableDictionary *safe = NSMutableDictionary.new;
    [IMAXAckEnumFields() enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSSet *values, BOOL *stop) {
        id value = record[key];
        if ([value isKindOfClass:NSString.class] && [values containsObject:value]) safe[key] = value;
    }];
    NSSet *booleans = [NSSet setWithArray:@[@"same_context", @"matched_thread_route", @"original_alive", @"weak_continuity", @"weak_continuity_lost", @"codex_family", @"panel_is_key", @"poll_timer_active", @"root_placeholder_present", @"block_multiline", @"block_has_fffc"]];
    for (NSString *key in @[@"tx_seq", @"root_placeholder_present", @"block_multiline", @"block_has_fffc", @"seq", @"uptime_ms", @"attempt", @"ax_error", @"ax_notif_count", @"same_context", @"matched_thread_route", @"original_alive", @"weak_continuity", @"weak_continuity_lost", @"codex_family", @"panel_is_key", @"poll_timer_active"]) {
        id value = record[key];
        if (![value isKindOfClass:NSNumber.class]) continue;
        double d = [value doubleValue]; if (!isfinite(d) || d < -25299 || d >= 9223372036854775808.0 || trunc(d) != d) continue;
        long long number = [value longLongValue];
        if ([value doubleValue] != (double)number) continue;
        if ([key isEqual:@"ax_error"]) {
            if (number > 0 || number < -25299) continue;
        } else if (number < 0 || ([booleans containsObject:key] && number > 1) ||
                   ([key isEqual:@"tx_seq"] && number > 1000000) || ([key isEqual:@"attempt"] && number > 20) || ([key isEqual:@"ax_notif_count"] && number > 4)) continue;
        safe[key] = @(number);
    }
    return safe;
}
NSString *IMAXAckSummary(NSDictionary *record) {
    NSDictionary *safe = IMAXAckSanitize(record);
    if (!safe[@"reject_code"]) return nil;
    return [NSString stringWithFormat:@"R7:%@#%lld:%@:%@:err=%lld:%@", safe[@"trigger_source"] ?: @"late_poll",
        [safe[@"attempt"] longLongValue], safe[@"reject_code"], safe[@"blocking_reason"] ?: @"none",
        [safe[@"ax_error"] longLongValue], safe[@"scope_strength"] ?: @"weak"];
}
static NSDictionary<NSString *, NSSet *> *IMAXTxEnumFields(void) {
    static NSDictionary *fields; static dispatch_once_t once;
    dispatch_once(&once, ^{ fields = @{
        @"tx_entry": [NSSet setWithArray:@[@"sync_and_send", @"dismiss_flush", @"native_handoff", @"tx_settle_300ms"]],
        @"scope_strength": [NSSet setWithArray:@[@"weak", @"medium", @"strong"]],
        @"tx_outcome": [NSSet setWithArray:@[@"EARLY_IN_FLIGHT", @"EARLY_PENDING_RECHECK_CONSUMED", @"EARLY_PENDING_RECHECK_KEPT", @"EARLY_EMPTY_IGNORED", @"EARLY_CONTEXT_UNRESOLVED", @"EARLY_NO_TARGET", @"FAIL_WINDOW_MISMATCH", @"FAIL_FOCUS_UNRESOLVED", @"FAIL_PRE_PASTE_READ_ERROR", @"FAIL_CLIPBOARD_CHANGED", @"FAIL_PASTEBOARD_WRITE", @"FAIL_WRITE_UNVERIFIED", @"FAIL_SUBMIT_NOT_DISPATCHED", @"CANCELLED_KEY_EVENT", @"CANCELLED_MOUSE_CLICK", @"CANCELLED_WINDOW_CHANGE", @"CANCELLED_APP_SWITCH", @"CANCELLED_SPACE_CHANGE", @"CANCELLED_TEXT_EDIT", @"CANCELLED_TIMEOUT_5S", @"CANCELLED_STOP", @"COMMITTED_SEND_ACKED", @"COMMITTED_WRITE_ONLY", @"COMMITTED_HANDOFF", @"PARKED_UNCONFIRMED", @"SETTLE_SNAPSHOT"]],
        @"focus_role_at_end": [NSSet setWithArray:@[@"none", @"editable", @"web_area", @"window", @"button", @"group", @"other"]],
        @"paste_route": [NSSet setWithArray:@[@"none", @"existing_match", @"ax_value", @"pid_paste", @"menu_paste", @"keystroke_handoff"]],
        @"paste_attempt_plan": [NSSet setWithArray:@[@"none", @"existing_match", @"ax_value", @"pid_only", @"s1_reconcile_only", @"explicit_menu_recovery", @"explicit_pid_recovery", @"keystroke_handoff", @"clear_unverified"]],
        @"pre_paste_bucket": [NSSet setWithArray:@[@"not_read", @"ax_error", @"empty", @"placeholder", @"eq_payload", @"other_nonempty"]],
        @"local_origin_mask": [NSSet setWithArray:@[@"none", @"typed_only", @"single_paste", @"multi_paste", @"ime_or_insert_multi", @"draft_or_history_restore", @"native_adopt", @"mixed"]],
        @"window_check_code": [NSSet setWithArray:@[@"ok", @"not_frontmost", @"window_nil", @"window_ax_error", @"window_mismatch", @"fallback_element_window"]],
        @"submit_fallback_reason": [NSSet setWithArray:@[@"none", @"frame_invalid", @"scope_oversized", @"no_matching_button", @"stop_only_present", @"multiple_inputs_or_truncated", @"button_disabled", @"not_pressable"]],
        @"last_ack_reject_code": [IMAXAckEnumFields()[@"reject_code"] setByAddingObject:@"none"],
        @"submit_route": [NSSet setWithArray:@[@"none", @"axpress_primary", @"axpress_queue", @"pid_return"]],
        @"readback_bucket_at_end": [NSSet setWithArray:@[@"not_read", @"ax_error", @"empty", @"placeholder", @"eq_payload", @"other_nonempty"]]
    }; }); return fields;
}
NSDictionary *IMAXTxSanitize(NSDictionary *record) {
    NSMutableDictionary *safe = NSMutableDictionary.new;
    if (![record isKindOfClass:NSDictionary.class]) return safe;
    [IMAXTxEnumFields() enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSSet *values, BOOL *stop) {
        id value = record[key]; if ([value isKindOfClass:NSString.class] && [values containsObject:value]) safe[key] = value;
    }];
    NSSet *booleans = [NSSet setWithArray:@[@"codex_family", @"target_alive_at_start", @"settle_target_alive", @"write_verified", @"submit_dispatched", @"panel_visible_at_end", @"panel_key_at_end", @"dismissed_lock_active", @"draft_retained"]];
    for (NSString *key in @[@"seq", @"tx_seq", @"uptime_ms", @"focus_retries", @"codex_family", @"target_alive_at_start", @"settle_target_alive", @"write_verified", @"submit_dispatched", @"panel_visible_at_end", @"panel_key_at_end", @"dismissed_lock_active", @"draft_retained"]) {
        id value = record[key]; if (![value isKindOfClass:NSNumber.class]) continue;
        double d = [value doubleValue]; if (!isfinite(d) || d < 0 || d >= 9223372036854775808.0 || trunc(d) != d) continue;
        long long n = [value longLongValue];
        if (([key isEqual:@"tx_seq"] && n > 1000000) || ([key isEqual:@"focus_retries"] && n > 3) || ([booleans containsObject:key] && n > 1)) continue;
        safe[key] = @(n);
    } return safe;
}
NSString *IMAXTxSummary(NSDictionary *record) {
    NSDictionary *s = IMAXTxSanitize(record); if (!s[@"tx_outcome"]) return nil;
    return [NSString stringWithFormat:@"TX:%lld:%@:%@:paste=%@:write=%lld:submit=%lld:visible=%lld:key=%lld:lock=%lld:draft=%lld", [s[@"tx_seq"] longLongValue], s[@"tx_entry"] ?: @"sync_and_send", s[@"tx_outcome"], s[@"paste_route"] ?: @"none", [s[@"write_verified"] longLongValue], [s[@"submit_dispatched"] longLongValue], [s[@"panel_visible_at_end"] longLongValue], [s[@"panel_key_at_end"] longLongValue], [s[@"dismissed_lock_active"] longLongValue], [s[@"draft_retained"] longLongValue]];
}

void IMAXAckReject(NSMutableDictionary *record, NSString *code, AXError error) {
    record[@"reject_code"] = code;
    record[@"ax_error"] = @(error);
}
NSString *IMAXAckCountBucket(id count) {
    if (![count isKindOfClass:NSNumber.class]) return @"missing";
    return [count isEqual:@0] ? @"0" : [count isEqual:@1] ? @"1" : @"gt1";
}
NSString *IMAXAckValueShape(id value, id count, id placeholder, NSString *submitted) {
    if (!value) return @"nil";
    if (![value isKindOfClass:NSString.class]) return @"other_nonempty";
    if (![value length]) return @"empty";
    if ([value isEqual:@"\n"]) return @"single_lf";
    if (placeholder && [value isEqual:placeholder]) return @"eq_ax_placeholder";
    if (IMIsKnownComposerPlaceholder(value)) return @"known_composer_placeholder";
    if (submitted.length && [value isEqual:submitted]) return @"eq_submitted";
    return @"other_nonempty";
}
NSString *IMAXAckScopeName(NSString *key) {
    IMDraftScopeStrength strength = IMDraftScopeStrengthForKey(key);
    return strength == IMDraftScopeStrong ? @"strong" : strength == IMDraftScopeMedium ? @"medium" : @"weak";
}
static id IMAXAckRejectInput(IMAXSubmissionReader *reader, NSString *code, AXError error) {
    IMAXAckReject(reader.ackDiagnostic, code, error);
    return nil;
}
static NSString *IMAXAckRoleName(NSString *role) {
    if (!role.length) return @"none";
    return @{@"AXWebArea": @"web_area", @"AXWindow": @"window", @"AXButton": @"button", @"AXGroup": @"group"}[role] ?: @"other";
}

// Extra shape hints run only in the passive, non-submitting probe, after policy has rejected.
NSString *IMAXAckRefineValueShape(IMAXSubmissionReader *reader, id element, id value, NSString *shape) {
    if (![reader.ackDiagnostic[@"trigger_source"] isEqual:@"passive_empty_focus_probe"] ||
        ![shape isEqual:@"other_nonempty"] || ![value isKindOfClass:NSString.class]) return shape;
    for (NSString *attribute in @[@"AXDescription", @"AXTitle"]) {
        AXError error = kAXErrorSuccess;
        id hint = [reader attribute:(__bridge CFStringRef)attribute ofElement:element error:&error];
        if (IMAxErrorIsAllowedMissing(error) && [hint isKindOfClass:NSString.class] && [value isEqual:hint]) return @"eq_desc_or_title";
    }
    return shape;
}
// Read-only acknowledgement keeps missing attributes distinct from failed AX queries.
BOOL IMAxErrorIsAllowedMissing(AXError error) {
    return error == kAXErrorSuccess || error == kAXErrorNoValue || error == kAXErrorAttributeUnsupported;
}
static void IMSubmissionMergeError(AXError *error, AXError observed) {
    if (error && IMAxErrorIsAllowedMissing(*error) && !IMAxErrorIsAllowedMissing(observed)) *error = observed;
}
static id IMSubmissionRead(IMAXSubmissionReader *reader, id element, CFStringRef attribute, AXError *error) {
    if (!element || (error && !IMAxErrorIsAllowedMissing(*error))) return nil;
    AXError observed = kAXErrorSuccess;
    id value = [reader attribute:attribute ofElement:element error:&observed];
    IMSubmissionMergeError(error, observed);
    return IMAxErrorIsAllowedMissing(observed) ? value : nil;
}
static NSString *IMSubmissionString(IMAXSubmissionReader *reader, id element, CFStringRef attribute, AXError *error) {
    id value = IMSubmissionRead(reader, element, attribute, error);
    if ([value isKindOfClass:NSURL.class] && (CFEqual(attribute, kAXURLAttribute) || CFEqual(attribute, kAXDocumentAttribute))) return [value absoluteString];
    if (value && ![value isKindOfClass:NSString.class]) { IMSubmissionMergeError(error, kAXErrorFailure); return nil; }
    return value;
}
static BOOL IMSubmissionInputIsSearch(id node, IMAXSubmissionReader *reader, AXError *error);
static BOOL IMAXPlaceholderSingleLine(NSString *value) {
    NSString *trimmed = [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return trimmed.length && [value rangeOfString:@"\uFFFC"].location == NSNotFound &&
        [trimmed rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location == NSNotFound;
}
static BOOL IMAXPlaceholderMatchesSubmitted(NSString *value, NSString *submitted) {
    return submitted.length && ([value isEqual:submitted] || IMNormalizedSyncTextMatches(submitted, value, NSSet.set, @{}) ||
        [IMNormalizePlaceholderCandidate(value) isEqual:IMNormalizePlaceholderCandidate(submitted)]);
}
static BOOL IMAXPlaceholderDOM(IMAXSubmissionReader *reader, id node, AXError *error) {
    id classes = IMSubmissionRead(reader, node, CFSTR("AXDOMClassList"), error);
    if (!classes) return NO;
    if (![classes isKindOfClass:NSArray.class]) { IMSubmissionMergeError(error, kAXErrorFailure); return NO; }
    BOOL found = NO;
    for (id item in classes) {
        if (![item isKindOfClass:NSString.class]) { IMSubmissionMergeError(error, kAXErrorFailure); return NO; }
        NSString *lower = [item lowercaseString];
        if ([lower containsString:@"placeholder"] || [@[@"is-empty", @"is-editor-empty"] containsObject:lower]) found = YES;
    }
    return found;
}
static void IMAXPlaceholderSelection(IMAXSubmissionReader *reader, id node, AXError *error, BOOL *atOrigin, BOOL *nonzero) {
    AXError observed = kAXErrorSuccess;
    id selection = [reader attribute:kAXSelectedTextRangeAttribute ofElement:node error:&observed];
    IMSubmissionMergeError(error, observed);
    if (!selection || !IMAxErrorIsAllowedMissing(observed)) return;
    CFRange range = CFRangeMake(0, 0);
    if (CFGetTypeID((__bridge CFTypeRef)selection) != AXValueGetTypeID() ||
        AXValueGetType((__bridge AXValueRef)selection) != kAXValueCFRangeType ||
        !AXValueGetValue((__bridge AXValueRef)selection, kAXValueCFRangeType, &range) || range.location < 0 || range.length < 0) {
        IMSubmissionMergeError(error, kAXErrorFailure);
        return;
    }
    if (nonzero) *nonzero = range.location != 0 || range.length != 0;
    if (atOrigin) *atOrigin = observed == kAXErrorSuccess && range.location == 0 && range.length == 0;
}
static BOOL IMAXDescendantPlaceholderDOM(IMAXSubmissionReader *reader, id root, NSString *value, AXError *error) {
    NSMutableArray *queue = [NSMutableArray arrayWithObject:@{@"node": root, @"marker": @NO}];
    NSUInteger budget = 96;
    NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + 0.08;
    while (queue.count && IMAxErrorIsAllowedMissing(*error)) {
        if (!budget-- || NSProcessInfo.processInfo.systemUptime >= deadline) {
            IMSubmissionMergeError(error, kAXErrorCannotComplete);
            return NO;
        }
        NSDictionary *frame = queue.lastObject;
        [queue removeLastObject];
        id node = frame[@"node"];
        BOOL ownMarker = IMAXPlaceholderDOM(reader, node, error);
        BOOL marker = ownMarker || [frame[@"marker"] boolValue];
        NSString *text = IMSubmissionString(reader, node, kAXValueAttribute, error);
        if (!IMAxErrorIsAllowedMissing(*error)) return NO;
        if (node != root && marker && text.length && ([text isEqual:value] ||
            [IMNormalizePlaceholderCandidate(text) isEqual:IMNormalizePlaceholderCandidate(value)])) return YES;
        id children = IMSubmissionRead(reader, node, kAXChildrenAttribute, error);
        if (children && ![children isKindOfClass:NSArray.class]) { IMSubmissionMergeError(error, kAXErrorFailure); return NO; }
        if ([children count] > budget) { IMSubmissionMergeError(error, kAXErrorCannotComplete); return NO; }
        for (id child in children) [queue addObject:@{@"node": child, @"marker": @(marker)}];
    }
    return NO;
}
// Diagnostic reads run after the rejection is frozen; their errors never reach policy.
static id IMAXProfileRead(IMAXSubmissionReader *reader, id node, CFStringRef attribute, NSTimeInterval deadline, BOOL *ok) {
    if (ok) *ok = NO;
    if (!node || NSProcessInfo.processInfo.systemUptime >= deadline) return nil;
    AXError error = kAXErrorSuccess; id value = [reader attribute:attribute ofElement:node error:&error];
    if (!IMAxErrorIsAllowedMissing(error)) return nil;
    if (ok) *ok = YES; return value;
}
static NSString *IMAXProfileString(IMAXSubmissionReader *reader, id node, CFStringRef attribute, NSTimeInterval deadline, BOOL *ok) {
    id value = IMAXProfileRead(reader,node,attribute,deadline,ok);
    if (value && ![value isKindOfClass:NSString.class]) { if(ok)*ok=NO; return nil; } return value;
}
static BOOL IMAXProfileEqual(NSString *a, NSString *b) {
    return a.length && b.length && ([a isEqual:b] || [IMNormalizePlaceholderCandidate(a) isEqual:IMNormalizePlaceholderCandidate(b)]);
}
static NSString *IMAXProfileSelection(IMAXSubmissionReader *reader, id root, NSTimeInterval deadline) {
    BOOL ok=NO; id value=IMAXProfileRead(reader,root,kAXSelectedTextRangeAttribute,deadline,&ok);
    if(!ok)return @"invalid_or_error"; if(!value)return @"missing";
    CFRange range=CFRangeMake(0,0);
    if(CFGetTypeID((__bridge CFTypeRef)value)!=AXValueGetTypeID() || AXValueGetType((__bridge AXValueRef)value)!=kAXValueCFRangeType ||
       !AXValueGetValue((__bridge AXValueRef)value,kAXValueCFRangeType,&range) || range.location<0 || range.length<0) return @"invalid_or_error";
    return range.location==0 && range.length==0 ? @"origin_0_0" : @"nonzero";
}
static NSString *IMAXProfileLeaves(IMAXSubmissionReader *reader,id root,NSTimeInterval deadline,NSUInteger budget) {
    NSMutableArray *queue=[NSMutableArray arrayWithObject:@{@"node":root,@"path":@[root]}], *leaves=NSMutableArray.new;
    while(queue.count) {
        if(!budget || NSProcessInfo.processInfo.systemUptime>=deadline)return @"gt1"; budget--;
        NSDictionary *frame=queue.lastObject;[queue removeLastObject];id node=frame[@"node"];BOOL ok=NO;
        NSString *value=IMAXProfileString(reader,node,kAXValueAttribute,deadline,&ok);if(!ok)return @"gt1";
        if(node!=root && [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length) {
            NSArray *path=frame[@"path"];NSMutableArray *ancestors=NSMutableArray.new;BOOL descendant=NO;
            for(NSArray *prior in leaves) {
                BOOL prefix=YES;for(NSUInteger i=0;i<MIN(prior.count,path.count);i++)if(![prior[i] isEqual:path[i]]){prefix=NO;break;}
                if(prefix && prior.count<=path.count)[ancestors addObject:prior]; else if(prefix)descendant=YES;
            }
            [leaves removeObjectsInArray:ancestors];if(!descendant)[leaves addObject:path];if(leaves.count>1)return @"gt1";
        }
        id children=IMAXProfileRead(reader,node,kAXChildrenAttribute,deadline,&ok);
        if(!ok || (children && ![children isKindOfClass:NSArray.class]) || [children count]>budget)return @"gt1";
        for(id child in children)[queue addObject:@{@"node":child,@"path":[frame[@"path"] arrayByAddingObject:child]}];
    } return leaves.count ? @"1" : @"0";
}
NSDictionary *IMAXAckBlockingProfile(IMAXSubmissionReader *reader,id root,IMAXSubmissionEmptyState *state,id node,NSString *value,NSString *role,NSArray *path,NSTimeInterval deadline,NSUInteger budget) {
    NSMutableDictionary *p=NSMutableDictionary.new;
    p[@"root_placeholder_present"]=@(state.rawPlaceholder.length>0);p[@"root_sel_class"]=IMAXProfileSelection(reader,root,deadline);
    p[@"block_node_role"]=[role isEqual:@"AXStaticText"]?@"static_text":[role isEqual:@"AXGroup"]?@"group":[@[@"AXTextArea",@"AXTextField",@"AXComboBox",@"AXSearchField"] containsObject:role?:@""]?@"editable":@"other";
    NSUInteger length=value.length,depth=path.count>1?path.count-1:1;
    p[@"block_len_bucket"]=!length?@"0":length==1?@"1":length<=64?@"2_to_64":@"gt64";
    p[@"block_multiline"]=@([value rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location!=NSNotFound);
    p[@"block_has_fffc"]=@([value rangeOfString:@"\uFFFC"].location!=NSNotFound);
    p[@"block_depth_bucket"]=depth==1?@"1":depth<=3?@"2_to_3":@"gt3";
    BOOL hidden=NO,hiddenComplete=path.count>0,domComplete=path.count>0,anyClasses=NO,marker=NO,nodeMarker=NO;
    for(NSUInteger i=0;i<path.count;i++) {
        if(!budget || NSProcessInfo.processInfo.systemUptime>=deadline){hiddenComplete=domComplete=NO;break;} budget--;
        BOOL ok=NO;id h=IMAXProfileRead(reader,path[i],CFSTR("AXHidden"),deadline,&ok);
        if(!ok || ![h isKindOfClass:NSNumber.class])hiddenComplete=NO;else if([h boolValue])hidden=YES;
        id classes=IMAXProfileRead(reader,path[i],CFSTR("AXDOMClassList"),deadline,&ok);
        if(!ok || (classes && ![classes isKindOfClass:NSArray.class])){domComplete=NO;continue;}
        for(id item in classes){if(![item isKindOfClass:NSString.class]){domComplete=NO;continue;}anyClasses=YES;NSString *lower=[item lowercaseString];
            BOOL hit=[lower containsString:@"placeholder"] || [@[@"is-empty",@"is-editor-empty"] containsObject:lower];marker|=hit;if(i+1==path.count)nodeMarker|=hit;}
    }
    p[@"block_node_hidden"]=hidden?@"1":hiddenComplete?@"0":@"missing";
    if(marker)p[@"block_dom_class"]=@"placeholder_or_empty";else if(domComplete)p[@"block_dom_class"]=anyClasses?@"other_classes":@"none";
    BOOL complete=YES,ok=NO;
    NSString *rd=IMAXProfileString(reader,root,kAXDescriptionAttribute,deadline,&ok);complete&=ok;
    NSString *rt=IMAXProfileString(reader,root,kAXTitleAttribute,deadline,&ok);complete&=ok;
    NSString *np=IMAXProfileString(reader,node,kAXPlaceholderValueAttribute,deadline,&ok);complete&=ok;
    NSString *nd=IMAXProfileString(reader,node,kAXDescriptionAttribute,deadline,&ok);complete&=ok;
    NSString *nt=IMAXProfileString(reader,node,kAXTitleAttribute,deadline,&ok);complete&=ok;
    BOOL nodeHint=IMAXProfileEqual(value,np)||IMAXProfileEqual(value,nd)||IMAXProfileEqual(value,nt);
    NSString *trimmed=IMTrimWhitespaceAndNBSP(value),*match=@"none";
    if(length){
        if(IMAXPlaceholderMatchesSubmitted(value,reader.submittedText))match=@"eq_submitted_exact_or_norm";
        else if(reader.submittedText.length && trimmed.length>=2 && [reader.submittedText rangeOfString:trimmed].location!=NSNotFound)match=@"part_of_submitted";
        else if(IMAXProfileEqual(value,state.rawPlaceholder))match=@"eq_root_placeholder";
        else if(IMAXProfileEqual(value,rd)||IMAXProfileEqual(value,rt))match=@"eq_root_desc_or_title";
        else if(nodeHint)match=@"eq_node_placeholder_desc_title";
        else if(IMIsKnownComposerPlaceholder(value))match=@"known_placeholder";
        else if(complete)match=@"unmatched_other";
    }
    p[@"block_match_class"]=match;
    p[@"blocking_reason"]=nodeMarker?@"child_dom_placeholder":nodeHint?@"child_eq_desc_or_title":IMIsKnownComposerPlaceholder(value)?@"child_known_placeholder":@"child_other_value";
    p[@"block_leaf_bucket"]=IMAXProfileLeaves(reader,root,deadline,budget);
    return p;
}

@implementation IMAXSubmissionEmptyState
@end
@implementation IMAXSubmissionReader
- (BOOL)isSubmitElement:(id)element { return IMAXIsElement(element); }
- (BOOL)submitWindowMatches:(id)window pid:(pid_t)pid { return IMAXTargetWindowMatches(pid, window); }
- (BOOL)submitInputIsFocused:(id)element pid:(pid_t)pid { return IMAXTargetInputIsFocused(pid, (__bridge AXUIElementRef)element); }
- (NSArray *)submitActionsForElement:(id)element error:(AXError *)error {
    CFArrayRef actions = NULL;
    AXError status = AXUIElementCopyActionNames((__bridge AXUIElementRef)element, &actions);
    if (error) *error = status;
    return CFBridgingRelease(actions);
}
- (AXError)performSubmitPress:(id)element { return AXUIElementPerformAction((__bridge AXUIElementRef)element, kAXPressAction); }
- (id)attribute:(CFStringRef)attribute ofElement:(id)element error:(AXError *)error {
    return IMAxCopyAttributeEx((__bridge AXUIElementRef)element, attribute, error);
}
- (id)focusedElementForPID:(pid_t)pid error:(AXError *)error {
    AXError status = kAXErrorSuccess;
    AXUIElementRef app = IMAxCreateApplication(pid, kMirrorAXPollTimeoutSeconds);
    id focus = app ? IMSubmissionRead(self, (__bridge id)app, kAXFocusedUIElementAttribute, &status) : nil;
    if (!app) status = kAXErrorIllegalArgument;
    if (app) CFRelease(app);
    if (IMAXIsElement(focus)) AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)focus, kMirrorAXPollTimeoutSeconds);
    if (error) *error = status;
    return focus;
}
- (id)windowForElement:(id)element error:(AXError *)error {
    AXError status = kAXErrorSuccess;
    id cursor = element, window = nil;
    for (NSUInteger depth = 0; cursor && depth < 12; depth++) {
        NSString *role = IMSubmissionString(self, cursor, kAXRoleAttribute, &status);
        if (!IMAxErrorIsAllowedMissing(status)) break;
        if ([role isEqual:@"AXWindow"]) { window = cursor; break; }
        window = IMSubmissionRead(self, cursor, kAXWindowAttribute, &status);
        if (window || !IMAxErrorIsAllowedMissing(status)) break;
        cursor = IMSubmissionRead(self, cursor, kAXParentAttribute, &status);
    }
    if (error) *error = status;
    return IMAxErrorIsAllowedMissing(status) ? window : nil;
}
- (BOOL)isEditable:(id)element error:(AXError *)error {
    AXError status = kAXErrorSuccess;
    NSString *role = IMSubmissionString(self, element, kAXRoleAttribute, &status);
    NSString *subrole = IMSubmissionString(self, element, kAXSubroleAttribute, &status);
    NSString *description = IMSubmissionString(self, element, kAXRoleDescriptionAttribute, &status);
    id protected = IMSubmissionRead(self, element, CFSTR("AXProtected"), &status);
    id editable = IMSubmissionRead(self, element, CFSTR("AXEditable"), &status);
    BOOL secure = [protected isKindOfClass:NSNumber.class] && [protected boolValue];
    BOOL declaredEditable = [editable isKindOfClass:NSNumber.class] && [editable boolValue];
    BOOL result = InputMirrorIsEditableMetadata(role, subrole, description, secure, declaredEditable, NO, NO);
    if (!result && !secure && IMAxErrorIsAllowedMissing(status) && [@[@"AXGroup", @"AXWebArea"] containsObject:role]) {
        Boolean settable = false;
        AXError observed = AXUIElementIsAttributeSettable((__bridge AXUIElementRef)element, kAXValueAttribute, &settable);
        IMSubmissionMergeError(&status, observed);
        id range = IMSubmissionRead(self, element, kAXSelectedTextRangeAttribute, &status);
        BOOL hasRange = range && CFGetTypeID((__bridge CFTypeRef)range) == AXValueGetTypeID();
        result = InputMirrorIsEditableMetadata(role, subrole, description, secure, declaredEditable, settable, hasRange);
    }
    if (error) *error = status;
    return IMAxErrorIsAllowedMissing(status) && result;
}
- (NSString *)contextForElement:(id)element pid:(pid_t)pid workspace:(NSString *)workspace error:(AXError *)error {
    AXError status = kAXErrorSuccess;
    NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + 0.18;
    id window = [self windowForElement:element error:&status];
    NSString *document = IMSubmissionString(self, window, kAXDocumentAttribute, &status);
    NSString *windowTitle = IMSubmissionString(self, window, kAXTitleAttribute, &status);
    NSString *webURL = nil, *webTitle = nil;
    id cursor = element;
    for (NSUInteger depth = 0; window && cursor && depth < 10 && IMAxErrorIsAllowedMissing(status); depth++) {
        if (NSProcessInfo.processInfo.systemUptime >= deadline) { status = kAXErrorCannotComplete; break; }
        NSString *role = IMSubmissionString(self, cursor, kAXRoleAttribute, &status);
        if ([role isEqual:@"AXWebArea"]) {
            webURL = IMSubmissionString(self, cursor, kAXURLAttribute, &status);
            webTitle = IMSubmissionString(self, cursor, kAXTitleAttribute, &status); break;
        }
        if ([role isEqual:@"AXWindow"]) break;
        cursor = IMSubmissionRead(self, cursor, kAXParentAttribute, &status);
    }
    if (self.ackDiagnostic) {
        NSString *url = webURL.length ? webURL : document;
        NSString *scheme = [NSURLComponents componentsWithString:url ?: @""].scheme.lowercaseString;
        self.ackDiagnostic[@"url_scheme_class"] = !scheme.length ? @"none" : [scheme isEqual:@"file"] ? @"file" :
            [@[@"http", @"https"] containsObject:scheme] ? @"http_https" : @"custom";
        self.ackDiagnostic[@"matched_thread_route"] = @((IMAXThreadURLIdentity(webURL ?: @"") ?: IMAXThreadURLIdentity(document ?: @"")).length > 0);
        NSString *title = IMTrimWhitespaceAndNBSP(webTitle.length ? webTitle : windowTitle).lowercaseString;
        NSString *project = workspace.lastPathComponent.lowercaseString;
        NSString *docName = [NSURL URLWithString:document ?: @""].path.lastPathComponent.lowercaseString;
        self.ackDiagnostic[@"title_class"] = !title.length ? @"empty" :
            [@[@"codex", @"chatgpt", @"claude", @"new chat", @"untitled", @"新聊天", @"新建对话", @"新对话"] containsObject:title] ? @"generic" :
            ((project.length && [title isEqual:project]) || (docName.length && [title isEqual:docName])) ? @"workspace_or_doc" : @"custom";
    }
    if (error) *error = status;
    if (!window || pid <= 0 || !IMAxErrorIsAllowedMissing(status)) return nil;
    NSString *bundle = [NSRunningApplication runningApplicationWithProcessIdentifier:pid].bundleIdentifier ?: @"unknown-app";
    return IMAXDraftContextKeyForMetadata(bundle, pid, document, windowTitle, webURL, webTitle, workspace);
}
- (IMAXSubmissionEmptyState *)emptyStateForElement:(id)element {
    return [self emptyStateForElement:element allowAttributedText:NO];
}
- (IMAXSubmissionEmptyState *)emptyStateForElement:(id)element allowAttributedText:(BOOL)allowAttributed {
    IMAXSubmissionEmptyState *state = IMAXSubmissionEmptyState.new;
    state.rejectCode = @"R_VALUE_UNCONSUMED_TUPLE";
    AXError valueError = kAXErrorSuccess, countError = kAXErrorSuccess, status = kAXErrorSuccess;
    state.rawValue = [self attribute:kAXValueAttribute ofElement:element error:&valueError];
    if (allowAttributed && [state.rawValue isKindOfClass:NSAttributedString.class])
        state.rawValue = [(NSAttributedString *)state.rawValue string];
    state.rawCharacterCount = [self attribute:kAXNumberOfCharactersAttribute ofElement:element error:&countError];
    IMSubmissionMergeError(&status, valueError);
    IMSubmissionMergeError(&status, countError);
    if ((state.rawValue && ![state.rawValue isKindOfClass:NSString.class]) || (state.rawCharacterCount && ![state.rawCharacterCount isKindOfClass:NSNumber.class]))
        IMSubmissionMergeError(&status, kAXErrorFailure);
    if (!IMAxErrorIsAllowedMissing(status)) {
        state.axError = status;
        state.rejectCode = @"R_VALUE_OR_COUNT_AX_ERROR";
        return state;
    }
    state.rawPlaceholder = IMSubmissionString(self, element, kAXPlaceholderValueAttribute, &status);
    if (!IMAxErrorIsAllowedMissing(status)) {
        state.axError = status;
        state.rejectCode = @"R_PLACEHOLDER_AX_ERROR";
        return state;
    }
    BOOL noCount = countError == kAXErrorAttributeUnsupported || countError == kAXErrorNoValue;
    BOOL zeroCount = countError == kAXErrorSuccess && [state.rawCharacterCount isEqual:@0];
    if (valueError == kAXErrorAttributeUnsupported || valueError == kAXErrorNoValue) {
        state.consumed = !noCount && zeroCount;
        return state;
    }
    if (valueError != kAXErrorSuccess || ![state.rawValue isKindOfClass:NSString.class]) return state;
    NSString *value = state.rawValue;
    if (!value.length) {
        state.consumed = noCount || zeroCount;
        if (state.consumed && IMAXPlaceholderSingleLine(state.rawPlaceholder) &&
            !IMAXPlaceholderMatchesSubmitted(state.rawPlaceholder, self.submittedText))
            state.acceptedPlaceholder = state.rawPlaceholder;
        return state;
    }
    if (self.codexComposer && [value isEqual:@"\n"]) {
        state.consumed = noCount || (countError == kAXErrorSuccess && (zeroCount || [state.rawCharacterCount isEqual:@1]));
        if (state.consumed && IMAXPlaceholderSingleLine(state.rawPlaceholder) &&
            !IMAXPlaceholderMatchesSubmitted(state.rawPlaceholder, self.submittedText))
            state.acceptedPlaceholder = state.rawPlaceholder;
        return state;
    }
    if (IMAXPlaceholderMatchesSubmitted(value, self.submittedText)) {
        state.rejectCode = @"R_VALUE_EQUALS_SUBMITTED";
        return state;
    }
    if (!IMAXPlaceholderSingleLine(value)) return state;
    BOOL known = IMIsKnownComposerPlaceholder(value);
    BOOL singleTrailingLF = self.codexComposer && [value hasSuffix:@"\n"] && ![[value substringToIndex:value.length - 1] hasSuffix:@"\n"];
    BOOL explicitMatch = state.rawPlaceholder.length && ([value isEqual:state.rawPlaceholder] ||
        (singleTrailingLF && [[value substringToIndex:value.length - 1] isEqual:state.rawPlaceholder]) ||
        (known && [IMNormalizePlaceholderCandidate(value) isEqual:IMNormalizePlaceholderCandidate(state.rawPlaceholder)]));
    if ((state.rawPlaceholder.length && !explicitMatch) || (!state.rawPlaceholder.length && !known)) return state;
    if (!noCount && (countError != kAXErrorSuccess || ![state.rawCharacterCount isKindOfClass:NSNumber.class] ||
        [state.rawCharacterCount doubleValue] < 0 || (!zeroCount && ![state.rawCharacterCount isEqual:@(value.length)] &&
        !(singleTrailingLF && [state.rawCharacterCount isEqual:@(value.length - 1)])))) return state;
    BOOL origin = NO, nonzero = NO;
    IMAXPlaceholderSelection(self, element, &status, &origin, &nonzero);
    NSString *description = IMSubmissionString(self, element, kAXDescriptionAttribute, &status);
    NSString *title = IMSubmissionString(self, element, kAXTitleAttribute, &status);
    BOOL marker = IMAXPlaceholderDOM(self, element, &status);
    BOOL search = IMSubmissionInputIsSearch(element, self, &status);
    if (!IMAxErrorIsAllowedMissing(status)) {
        state.axError = status;
        state.rejectCode = @"R_PLACEHOLDER_AX_ERROR";
        return state;
    }
    if (nonzero || search) return state;
    BOOL sameDescription = description.length && [IMNormalizePlaceholderCandidate(value) isEqual:IMNormalizePlaceholderCandidate(description)];
    BOOL sameTitle = title.length && [IMNormalizePlaceholderCandidate(value) isEqual:IMNormalizePlaceholderCandidate(title)];
    BOOL positive = explicitMatch || zeroCount || origin || sameDescription || sameTitle || marker;
    if (!positive) positive = IMAXDescendantPlaceholderDOM(self, element, value, &status);
    if (!IMAxErrorIsAllowedMissing(status)) {
        state.axError = status;
        state.rejectCode = @"R_BLOCKING_AX_OR_BUDGET";
        return state;
    }
    if (positive) { state.consumed = YES; state.acceptedPlaceholder = value; }
    return state;
}
// Transmission reads retain the root tuple for the empty/child check. A presentation
// fallback that fails to read a value must never manufacture an empty writable editor.
- (NSString *)syncValueForElement:(id)element placeholder:(BOOL *)placeholder error:(AXError *)error {
    if (placeholder) *placeholder = NO;
    IMAXSubmissionEmptyState *state = [self emptyStateForElement:element allowAttributedText:YES];
    AXError status = state.axError;
    NSString *value = state.rawValue;
    NSNumber *count = state.rawCharacterCount;
    if (IMAxErrorIsAllowedMissing(status) && count) {
        double d = count.doubleValue;
        if (!isfinite(d) || d < 0 || trunc(d) != d || d >= (double)NSIntegerMax ||
            CFGetTypeID((__bridge CFTypeRef)count) == CFBooleanGetTypeID()) status = kAXErrorFailure;
    }
    NSString *text = nil;
    if (IMAxErrorIsAllowedMissing(status)) {
        if (state.consumed) {
            // A submit acknowledgement may recognize rendered placeholder text even
            // when Electron reports its length. Skipping a clear before a write
            // needs independent evidence (zero count, Codex empty paragraph LF, or
            // an explicit AXPlaceholderValue match) that no user characters will be appended to.
            BOOL codexEmptyLF = self.codexComposer && [value isEqual:@"\n"] &&
                (!count || [count isEqual:@0] || [count isEqual:@1]);
            BOOL emptyCount = !value.length || [count isEqual:@0];
            BOOL explicitPlaceholder = state.rawPlaceholder.length > 0 && state.acceptedPlaceholder.length > 0;
            if ((emptyCount || codexEmptyLF || explicitPlaceholder) &&
                ![self hasBlockingContent:element state:state error:&status] &&
                IMAxErrorIsAllowedMissing(status)) {
                text = codexEmptyLF ? @"" : (value ?: @"");
                if (placeholder) *placeholder = !codexEmptyLF && text.length != 0;
            }
        } else if (!self.codexComposer && [value isEqual:@"\n"] &&
                   (!count || [count isEqual:@0] || [count isEqual:@1])) {
            // Non-Codex Chromium/Electron contenteditable composers (e.g. Antigravity, Lexical, ProseMirror)
            // represent an empty paragraph (<p><br></p>) as a single LF with count 0/1 and caret at {0,0}.
            // Before a clear, require explicit DOM evidence and origin selection; after a clear,
            // accept origin or unavailable selection while still rejecting nonzero selection and hard AX errors.
            BOOL origin = NO, nonzero = NO;
            AXError selStatus = kAXErrorSuccess;
            IMAXPlaceholderSelection(self, element, &selStatus, &origin, &nonzero);
            if (!IMAxErrorIsAllowedMissing(selStatus)) {
                status = selStatus;
            } else if (!nonzero) {
                BOOL webDOM = NO;
                if (!self.allowNonCodexEmptyParagraphLF) {
                    AXError domStatus = kAXErrorSuccess;
                    id domClasses = [self attribute:CFSTR("AXDOMClassList") ofElement:element error:&domStatus];
                    if (!IMAxErrorIsAllowedMissing(domStatus)) {
                        status = domStatus;
                    } else if (domStatus == kAXErrorSuccess && domClasses) {
                        if (![domClasses isKindOfClass:NSArray.class]) {
                            status = kAXErrorFailure;
                        } else {
                            BOOL validItems = YES;
                            for (id item in (NSArray *)domClasses) {
                                if (![item isKindOfClass:NSString.class]) { validItems = NO; break; }
                            }
                            if (!validItems) status = kAXErrorFailure;
                            else webDOM = YES;
                        }
                    }
                    if (IMAxErrorIsAllowedMissing(status) && !webDOM) {
                        AXError idStatus = kAXErrorSuccess;
                        id domIdentifier = [self attribute:CFSTR("AXDOMIdentifier") ofElement:element error:&idStatus];
                        if (!IMAxErrorIsAllowedMissing(idStatus)) {
                            status = idStatus;
                        } else if (idStatus == kAXErrorSuccess && domIdentifier) {
                            if (![domIdentifier isKindOfClass:NSString.class]) status = kAXErrorFailure;
                            else webDOM = YES;
                        }
                    }
                }
                if (IMAxErrorIsAllowedMissing(status)) {
                    BOOL emptyLF = self.allowNonCodexEmptyParagraphLF || (webDOM && origin);
                    if (emptyLF) {
                        state.emptyParagraphLF = YES;
                        if (![self hasBlockingContent:element state:state error:&status] &&
                            IMAxErrorIsAllowedMissing(status)) {
                            text = @"";
                        }
                    } else {
                        text = value;
                    }
                }
            } else {
                text = value;
            }
        } else if (value.length && (!count || count.integerValue > 0)) {
            // Keep U+FFFC from the editor. Only confirmed chip positions may match it.
            text = value;
        } else if (!value.length && count.integerValue > 0 && count.integerValue < 200000) {
            text = [self stringForRangeOfElement:element count:count.unsignedIntegerValue error:&status];
            if (text.length != count.unsignedIntegerValue) text = nil;
        }
    }
    if (!IMAxErrorIsAllowedMissing(status)) text = nil;
    if (text.length && IMAXIsElement(element))
        text = IMReplaceObjectReplacementWithChipLabels(text, (__bridge AXUIElementRef)element);
    if (error) *error = !IMAxErrorIsAllowedMissing(status) ? status : text ? kAXErrorSuccess : kAXErrorFailure;
    return text;
}
- (NSString *)stringForRangeOfElement:(id)element count:(NSUInteger)count error:(AXError *)error {
    CFRange range = CFRangeMake(0, (CFIndex)count);
    AXValueRef parameter = AXValueCreate(kAXValueCFRangeType, &range);
    CFTypeRef result = NULL;
    AXError status = parameter ? AXUIElementCopyParameterizedAttributeValue((__bridge AXUIElementRef)element,
        kAXStringForRangeParameterizedAttribute, parameter, &result) : kAXErrorFailure;
    if (parameter) CFRelease(parameter);
    id value = CFBridgingRelease(result);
    if (error) *error = status;
    return status == kAXErrorSuccess && [value isKindOfClass:NSString.class] ? value : nil;
}
- (NSString *)textForElement:(id)element error:(AXError *)error {
    IMAXSubmissionEmptyState *state = [self emptyStateForElement:element];
    if (error) *error = state.axError;
    if (!IMAxErrorIsAllowedMissing(state.axError)) return nil;
    if (!state.consumed) return [state.rawValue isKindOfClass:NSString.class] && [state.rawValue length] ? state.rawValue : nil;
    AXError status = kAXErrorSuccess;
    BOOL blocked = [self hasBlockingContent:element error:&status];
    if (error) *error = status;
    if (blocked || !IMAxErrorIsAllowedMissing(status)) return nil;
    return self.codexComposer && [state.rawValue isEqual:@"\n"] ? @"\n" : @"";
}
- (BOOL)hasBlockingContent:(id)element error:(AXError *)error {
    return [self hasBlockingContent:element state:[self emptyStateForElement:element] error:error];
}
- (BOOL)hasBlockingContent:(id)element state:(IMAXSubmissionEmptyState *)state error:(AXError *)error {
    AXError status = state.axError;
    BOOL blocked = !element || (!state.consumed && !state.emptyParagraphLF);
    BOOL origin = NO, nonzero = NO;
    if (!blocked) {
        AXError selErr = kAXErrorSuccess;
        IMAXPlaceholderSelection(self, element, &selErr, &origin, &nonzero);
        if (state.emptyParagraphLF) {
            if (!IMAxErrorIsAllowedMissing(selErr)) {
                IMSubmissionMergeError(&status, selErr);
            } else if (nonzero || (!self.allowNonCodexEmptyParagraphLF && !origin)) {
                blocked = YES;
            }
        } else if (selErr == kAXErrorFailure) {
            // Unfocused Chromium/Electron composers can report kAXErrorFailure or {-1,0} for AXSelectedTextRange.
            // Treat selection as unavailable/nonzero so placeholder-only child proofs stay conservative without failing an empty root.
            nonzero = YES;
        } else {
            IMSubmissionMergeError(&status, selErr);
        }
    }
    NSMutableArray *queue = element ? [NSMutableArray arrayWithObject:@{@"node": element, @"path": @[element], @"marker": @NO}] : NSMutableArray.new;
    NSMutableArray<NSArray *> *textLeafPaths = NSMutableArray.new;
    NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + 0.08;
    NSUInteger budget = 96;
    id blockedNode = nil;
    NSString *blockedValue = nil;
    NSArray *blockedPath = nil; NSString *blockedRole = nil;
    self.ackDiagnostic[@"blocking_reason"] = @"none";
    while (queue.count && !blocked && IMAxErrorIsAllowedMissing(status)) {
        BOOL exhausted = budget == 0;
        if (!budget-- || NSProcessInfo.processInfo.systemUptime >= deadline) {
            status = kAXErrorCannotComplete;
            self.ackDiagnostic[@"blocking_reason"] = exhausted ? @"budget_96" : @"deadline_80ms";
            break;
        }
        NSDictionary *frame = queue.lastObject;
        [queue removeLastObject];
        id node = frame[@"node"];
        NSString *role = IMSubmissionString(self, node, kAXRoleAttribute, &status);
        // Electron can expose composer controls below an empty text area. A button
        // role alone is not text residue. Only known toolbar controls under a
        // verified empty root qualify; unknown content and IO errors still block.
        NSString *controlLabel = [role isEqual:@"AXButton"] ? nil : frame[@"controlLabel"];
        if (node != element && self.codexComposer && [role isEqual:@"AXButton"] &&
            state.consumed) {
            NSString *label = IMSubmissionString(self, node, kAXTitleAttribute, &status);
            if (!label.length) label = IMSubmissionString(self, node, kAXDescriptionAttribute, &status);
            NSString *identifier = IMSubmissionString(self, node, kAXIdentifierAttribute, &status);
            id classes = IMSubmissionRead(self, node, CFSTR("AXDOMClassList"), &status);
            if (classes && ![classes isKindOfClass:NSArray.class]) IMSubmissionMergeError(&status, kAXErrorFailure);
            NSMutableString *metadata = [NSMutableString stringWithFormat:@"%@ %@", identifier ?: @"", label ?: @""];
            for (id item in [classes isKindOfClass:NSArray.class] ? classes : @[]) {
                if (![item isKindOfClass:NSString.class]) { IMSubmissionMergeError(&status, kAXErrorFailure); break; }
                [metadata appendFormat:@" %@", item];
            }
            NSString *lower = metadata.lowercaseString;
            BOOL chip = NO;
            for (NSString *marker in @[@"mention", @"chip", @"token", @"attachment-preview", @"attachment-chip", @"file-preview", @"remove file", @"删除附件", @"移除附件"])
                if ([lower containsString:marker]) chip = YES;
            BOOL payload = [self.submittedControlLabels containsObject:label ?: @""];
            // Only semantic toolbar controls qualify. Unknown buttons can be native
            // chips or extensionless attachments and remain content until proven otherwise.
            NSString *name = IMTrimWhitespaceAndNBSP(label).lowercaseString;
            BOOL action = [@[@"send", @"send message", @"submit", @"发送", @"发送消息", @"傳送", @"傳送訊息", @"提交",
                @"queue", @"排队", @"加入队列", @"steer", @"引导", @"stop", @"stop generating", @"停止", @"停止生成",
                @"dictate", @"start dictation", @"voice input", @"语音输入", @"听写"] containsObject:name] ||
                IMAXSubmitButtonKindForMetadata(nil, identifier, [classes isKindOfClass:NSArray.class] ? [classes componentsJoinedByString:@" "] : @"") > 0;
            BOOL namedFile = [@[@"png", @"jpg", @"jpeg", @"gif", @"webp", @"heic", @"bmp", @"tif", @"tiff", @"svg",
                @"pdf", @"txt", @"md", @"csv", @"json", @"xml", @"html", @"zip", @"mov", @"mp4", @"mp3", @"wav", @"m4a",
                @"doc", @"docx", @"xls", @"xlsx", @"ppt", @"pptx"] containsObject:name.pathExtension];
            BOOL setting = [IMRegex(@"^(?:gpt|o[134]|claude|gemini|deepseek)(?:[- ][a-z0-9]+(?:\\.[0-9]+)*)*$") firstMatchInString:name ?: @"" options:0 range:NSMakeRange(0,name.length)] != nil ||
                [@[@"low", @"medium", @"high", @"extra high", @"minimal", @"低", @"中", @"高", @"极高"] containsObject:name];
            if (IMAxErrorIsAllowedMissing(status) && (action || setting) && !namedFile && !chip && !payload) controlLabel = label;
        }
        if (node != element && [@[@"AXList", @"AXLink", @"AXButton", @"AXImage", @"AXToken"] containsObject:role] &&
            !([role isEqual:@"AXButton"] && controlLabel.length)) {
            self.ackDiagnostic[@"blocking_reason"] = @{@"AXList": @"role_list", @"AXLink": @"role_link", @"AXButton": @"role_button", @"AXImage": @"role_image", @"AXToken": @"role_token"}[role];
            blocked = YES;
            break;
        }
        AXError domErr = kAXErrorSuccess;
        BOOL ownMarker = IMAXPlaceholderDOM(self, node, &domErr);
        if (state.emptyParagraphLF || domErr != kAXErrorFailure) IMSubmissionMergeError(&status, domErr);
        BOOL chainMarker = [frame[@"marker"] boolValue] || ownMarker;
        if (node != element) {
            AXError valErr = kAXErrorSuccess;
            id rawChildVal = [self attribute:kAXValueAttribute ofElement:node error:&valErr];
            NSString *value = nil;
            BOOL textRole = [@[@"AXStaticText", @"AXTextArea", @"AXTextField", @"AXComboBox", @"AXSearchField"] containsObject:role ?: @""];
            if (IMAxErrorIsAllowedMissing(valErr)) {
                if ([rawChildVal isKindOfClass:NSString.class]) value = rawChildVal;
                else if ([rawChildVal isKindOfClass:NSAttributedString.class]) value = [(NSAttributedString *)rawChildVal string];
                else if (rawChildVal && textRole) IMSubmissionMergeError(&status, kAXErrorFailure);
            } else if (state.emptyParagraphLF || !(valErr == kAXErrorFailure && !textRole)) {
                IMSubmissionMergeError(&status, valErr);
            }
            if (!IMAxErrorIsAllowedMissing(status)) break;
            if ([value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length &&
                !(controlLabel.length && [value isEqual:controlLabel])) {
                BOOL samePlaceholder = state.acceptedPlaceholder.length && ([value isEqual:state.acceptedPlaceholder] ||
                    [IMNormalizePlaceholderCandidate(value) isEqual:IMNormalizePlaceholderCandidate(state.acceptedPlaceholder)]);
                BOOL emptyRoot = [state.rawValue isKindOfClass:NSString.class] && (![state.rawValue length] || ((self.codexComposer || state.emptyParagraphLF) && [state.rawValue isEqual:@"\n"]));
                BOOL markedKnown = emptyRoot && !nonzero && chainMarker && IMIsKnownComposerPlaceholder(value) &&
                    !IMAXPlaceholderMatchesSubmitted(value, self.submittedText);
                if (!IMAXPlaceholderSingleLine(value) || (!samePlaceholder && !markedKnown)) {
                    blocked = YES; blockedNode = node; blockedValue = value; blockedPath = frame[@"path"]; blockedRole = role; break;
                }
                NSArray *path = frame[@"path"];
                NSMutableArray *ancestors = NSMutableArray.new;
                BOOL hasDescendant = NO;
                for (NSArray *prior in textLeafPaths) {
                    NSUInteger common = MIN(prior.count, path.count);
                    BOOL prefix = YES;
                    for (NSUInteger i = 0; i < common; i++) if (![prior[i] isEqual:path[i]]) { prefix = NO; break; }
                    if (prefix && prior.count <= path.count) [ancestors addObject:prior];
                    else if (prefix) hasDescendant = YES;
                }
                [textLeafPaths removeObjectsInArray:ancestors];
                if (!hasDescendant) [textLeafPaths addObject:path];
                if (textLeafPaths.count > 1) { blocked = YES; blockedNode = node; blockedValue = value; blockedPath = frame[@"path"]; blockedRole = role; break; }
            }
        }
        id children = IMSubmissionRead(self, node, kAXChildrenAttribute, &status);
        if (children && ![children isKindOfClass:NSArray.class]) { status = kAXErrorFailure; break; }
        if ([children count] > budget) {
            status = kAXErrorCannotComplete;
            self.ackDiagnostic[@"blocking_reason"] = @"budget_96";
            break;
        }
        for (id child in children) [queue addObject:@{@"node": child, @"path": [frame[@"path"] arrayByAddingObject:child], @"marker": @(chainMarker), @"controlLabel": controlLabel ?: @""}];
    }
    BOOL result = blocked || !IMAxErrorIsAllowedMissing(status);
    if (!IMAxErrorIsAllowedMissing(status) && [self.ackDiagnostic[@"blocking_reason"] isEqual:@"none"]) self.ackDiagnostic[@"blocking_reason"] = @"ax_error";
    if (error) *error = status;
    if (blockedNode && self.ackDiagnostic) [self.ackDiagnostic addEntriesFromDictionary:IMAXAckBlockingProfile(self, element, state, blockedNode, blockedValue, blockedRole, blockedPath, deadline, budget)];
    return result;
}
@end

static BOOL IMSubmissionNodeIsWithin(id child, id ancestor, IMAXSubmissionReader *reader, AXError *error) {
    for (NSUInteger depth = 0; child && depth < 6 && IMAxErrorIsAllowedMissing(*error); depth++) {
        if ([child isEqual:ancestor]) return YES;
        NSString *role = IMSubmissionString(reader, child, kAXRoleAttribute, error);
        if ([role isEqual:@"AXWindow"] || [role isEqual:@"AXWebArea"]) break;
        child = IMSubmissionRead(reader, child, kAXParentAttribute, error);
    }
    return NO;
}
static BOOL IMSubmissionPromptIsSearch(NSString *text) {
    NSString *prompt = IMNormalizePlaceholderCandidate(text);
    if (IMIsKnownComposerPlaceholder(prompt)) return NO;
    for (NSString *prefix in @[@"ask ", @"message ", @"reply ", @"plan, ", @"输入消息", @"请输入消息", @"发消息", @"问点什么"]) {
        if ([prompt hasPrefix:prefix]) return NO;
    }
    for (NSString *word in @[@"search", @"find", @"filter"]) {
        if ([prompt isEqual:word] || [prompt hasPrefix:[word stringByAppendingString:@" "]]) return YES;
    }
    for (NSString *prefix in @[@"搜索", @"查找", @"筛选", @"过滤"]) {
        if ([prompt hasPrefix:prefix]) return YES;
    }
    return NO;
}
static BOOL IMSubmissionInputIsSearch(id node, IMAXSubmissionReader *reader, AXError *error) {
    NSString *role = IMSubmissionString(reader, node, kAXRoleAttribute, error);
    NSString *subrole = IMSubmissionString(reader, node, kAXSubroleAttribute, error);
    NSString *identifier = IMSubmissionString(reader, node, CFSTR("AXIdentifier"), error);
    NSString *roleDescription = IMSubmissionString(reader, node, kAXRoleDescriptionAttribute, error);
    NSString *placeholder = IMSubmissionString(reader, node, kAXPlaceholderValueAttribute, error);
    NSString *description = IMSubmissionString(reader, node, kAXDescriptionAttribute, error);
    NSString *title = IMSubmissionString(reader, node, kAXTitleAttribute, error);
    if (!IMAxErrorIsAllowedMissing(*error)) return YES;
    if ([role.lowercaseString containsString:@"search"] || [subrole.lowercaseString containsString:@"search"] ||
        [identifier.lowercaseString containsString:@"search"]) return YES;
    NSString *roleHint = roleDescription.lowercaseString;
    if ([roleHint containsString:@"search"] || [roleHint containsString:@"搜索"] || [roleHint containsString:@"查找"]) return YES;
    for (NSString *prompt in @[placeholder ?: @"", description ?: @"", title ?: @""]) {
        if (IMSubmissionPromptIsSearch(prompt)) return YES;
    }
    return NO;
}
static id IMSubmissionFocusedInput(id focus, IMAXSubmissionReader *reader, AXError *error) {
    for (NSUInteger depth = 0; focus && depth < 5; depth++) {
        AXError observed = kAXErrorSuccess;
        BOOL editable = [reader isEditable:focus error:&observed]; IMSubmissionMergeError(error, observed);
        if (!IMAxErrorIsAllowedMissing(*error)) return nil;
        if (editable) {
            reader.ackDiagnostic[@"focus_role_code"] = @"editable";
            return focus;
        }
        NSString *role = IMSubmissionString(reader, focus, kAXRoleAttribute, error);
        reader.ackDiagnostic[@"focus_role_code"] = IMAXAckRoleName(role);
        if ([@[@"AXWebArea", @"AXWindow"] containsObject:role]) break;
        focus = IMSubmissionRead(reader, focus, kAXParentAttribute, error);
    }
    return nil;
}
static id IMSubmissionUniqueInput(id window, IMAXSubmissionReader *reader, AXError *error) {
    NSMutableArray *queue = [NSMutableArray arrayWithObject:window];
    id found = nil;
    NSUInteger budget = 256;
    NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + 0.12;
    while (queue.count) {
        if (!budget-- || NSProcessInfo.processInfo.systemUptime >= deadline) {
            IMSubmissionMergeError(error, kAXErrorCannotComplete);
            return IMAXAckRejectInput(reader, @"R_REMOUNT_SCAN_AX_OR_BUDGET", *error);
        }
        id node = queue.lastObject; [queue removeLastObject];
        AXError observed = kAXErrorSuccess;
        BOOL editable = [reader isEditable:node error:&observed]; IMSubmissionMergeError(error, observed);
        if (!IMAxErrorIsAllowedMissing(*error)) return IMAXAckRejectInput(reader, @"R_REMOUNT_SCAN_AX_OR_BUDGET", *error);
        if (editable) {
            if (found) return IMAXAckRejectInput(reader, @"R_REMOUNT_SCAN_MULTIPLE", kAXErrorSuccess);
            if (IMSubmissionInputIsSearch(node, reader, error))
                return IMAXAckRejectInput(reader, IMAxErrorIsAllowedMissing(*error) ? @"R_REMOUNT_SEARCH_INPUT" : @"R_REMOUNT_SCAN_AX_OR_BUDGET", *error);
            found = node; continue;
        }
        id children = IMSubmissionRead(reader, node, kAXChildrenAttribute, error);
        if (!IMAxErrorIsAllowedMissing(*error)) return IMAXAckRejectInput(reader, @"R_REMOUNT_SCAN_AX_OR_BUDGET", *error);
        if (children && ![children isKindOfClass:NSArray.class]) {
            IMSubmissionMergeError(error, kAXErrorFailure);
            return IMAXAckRejectInput(reader, @"R_REMOUNT_SCAN_AX_OR_BUDGET", *error);
        }
        if ([children count] > budget) {
            IMSubmissionMergeError(error, kAXErrorCannotComplete);
            return IMAXAckRejectInput(reader, @"R_REMOUNT_SCAN_AX_OR_BUDGET", *error);
        }
        if (children) [queue addObjectsFromArray:children];
    }
    if (!found) IMAXAckReject(reader.ackDiagnostic, @"R_REMOUNT_SCAN_NONE", kAXErrorSuccess);
    return found;
}
id IMAXResolveSubmissionReadbackInput(pid_t pid, id original, id window, NSString *contextKey,
                                      NSString *workspace, BOOL weakContinuity, IMAXSubmissionReader *reader) {
    if (pid <= 0 || !original || !window) return IMAXAckRejectInput(reader, @"R_NO_DISPATCHED_ELEMENT", kAXErrorSuccess);
    reader.ackDiagnostic[@"scope_strength"] = IMAXAckScopeName(contextKey);
    reader.ackDiagnostic[@"weak_continuity"] = @(weakContinuity);
    reader.ackDiagnostic[@"focus_role_code"] = @"none";
    AXError error = kAXErrorSuccess;
    id focus = [reader focusedElementForPID:pid error:&error];
    if (!IMAxErrorIsAllowedMissing(error)) return IMAXAckRejectInput(reader, @"R_FOCUS_QUERY_AX_ERROR", error);
    if (focus) {
        id focusedWindow = [reader windowForElement:focus error:&error];
        if (!IMAxErrorIsAllowedMissing(error)) return IMAXAckRejectInput(reader, @"R_FOCUS_WINDOW_AX_ERROR", error);
        if (![focusedWindow isEqual:window]) return IMAXAckRejectInput(reader, @"R_FOCUS_OTHER_WINDOW", error);
    }
    id focusedInput = IMSubmissionFocusedInput(focus, reader, &error);
    if (!IMAxErrorIsAllowedMissing(error)) return IMAXAckRejectInput(reader, @"R_FOCUS_EDITABLE_AX_ERROR", error);
    // InvalidUIElement is a remount signal only for the retained original, never a transient error.
    AXError originalError = kAXErrorSuccess;
    id originalWindow = [reader windowForElement:original error:&originalError];
    if (!IMAxErrorIsAllowedMissing(originalError) && originalError != kAXErrorInvalidUIElement)
        return IMAXAckRejectInput(reader, @"R_ORIGINAL_WINDOW_AX_ERROR", originalError);
    BOOL originalAlive = NO;
    if (originalError != kAXErrorInvalidUIElement && [originalWindow isEqual:window]) {
        originalAlive = [reader isEditable:original error:&originalError];
        if (!IMAxErrorIsAllowedMissing(originalError) && originalError != kAXErrorInvalidUIElement)
            return IMAXAckRejectInput(reader, @"R_ORIGINAL_EDITABLE_AX_ERROR", originalError);
        if (originalError == kAXErrorInvalidUIElement) originalAlive = NO;
    }
    reader.ackDiagnostic[@"original_alive"] = @(originalAlive);
    BOOL sameInput = originalAlive && focusedInput && (IMSubmissionNodeIsWithin(focusedInput, original, reader, &error) || IMSubmissionNodeIsWithin(original, focusedInput, reader, &error));
    if (!IMAxErrorIsAllowedMissing(error)) return IMAXAckRejectInput(reader, @"R_WITHIN_AX_ERROR", error);
    BOOL weak = IMDraftScopeStrengthForKey(contextKey) == IMDraftScopeWeak;
    if (originalAlive) {
        if (focusedInput && !sameInput) return IMAXAckRejectInput(reader, @"R_ALIVE_OTHER_FOCUSED_INPUT", error);
        if (!weak) {
            NSString *context = [reader contextForElement:original pid:pid workspace:workspace error:&error];
            reader.ackDiagnostic[@"new_scope_strength"] = context.length ? IMAXAckScopeName(context) : @"none";
            reader.ackDiagnostic[@"same_context"] = @([context isEqual:contextKey]);
            if (!IMAxErrorIsAllowedMissing(error)) return IMAXAckRejectInput(reader, @"R_ALIVE_CONTEXT_AX_ERROR", error);
            return [context isEqual:contextKey] ? original : IMAXAckRejectInput(reader, @"R_ALIVE_CONTEXT_CHANGED", error);
        }
        if (!weakContinuity) return IMAXAckRejectInput(reader, @"R_WEAK_CONTINUITY_LOST", error);
        if (sameInput) return original;
        NSString *role = IMSubmissionString(reader, focus, kAXRoleAttribute, &error);
        reader.ackDiagnostic[@"focus_role_code"] = IMAXAckRoleName(role);
        if (!IMAxErrorIsAllowedMissing(error)) return IMAXAckRejectInput(reader, @"R_WEAK_FOCUS_ROLE_AX_ERROR", error);
        if ([@[@"AXWebArea", @"AXWindow"] containsObject:role]) return original;
        if ([role isEqual:@"AXButton"]) {
            NSString *label = IMSubmissionString(reader, focus, kAXTitleAttribute, &error);
            if (!label.length) label = IMSubmissionString(reader, focus, kAXDescriptionAttribute, &error);
            BOOL action = IMAXSubmitButtonKindForMetadata(label, nil, nil) > 0 ||
                [@[@"stop", @"stop generating", @"停止", @"停止生成"] containsObject:label.lowercaseString];
            id parent = IMSubmissionRead(reader, original, kAXParentAttribute, &error);
            NSString *parentRole = IMSubmissionString(reader, parent, kAXRoleAttribute, &error);
            BOOL within = parent && IMSubmissionNodeIsWithin(focus, parent, reader, &error);
            if (IMAxErrorIsAllowedMissing(error) && action && within && ![@[@"AXWindow", @"AXWebArea", @"AXApplication"] containsObject:parentRole]) return original;
            return IMAXAckRejectInput(reader, !IMAxErrorIsAllowedMissing(error) ? @"R_WEAK_FOCUS_ROLE_AX_ERROR" :
                !action ? @"R_WEAK_BUTTON_NOT_ACTION" : @"R_WEAK_BUTTON_OUTSIDE_IMMEDIATE_PARENT", error);
        }
        return IMAXAckRejectInput(reader, focus ? @"R_WEAK_FOCUS_UNSUPPORTED_ROLE" : @"R_WEAK_FOCUS_NIL", error);
    }
    if (weak) return IMAXAckRejectInput(reader, @"R_REMOUNT_WEAK_FORBIDDEN", error);
    id candidate = focusedInput ?: IMSubmissionUniqueInput(window, reader, &error);
    if (!candidate || !IMAxErrorIsAllowedMissing(error)) return nil;
    if (IMSubmissionInputIsSearch(candidate, reader, &error))
        return IMAXAckRejectInput(reader, IMAxErrorIsAllowedMissing(error) ? @"R_REMOUNT_SEARCH_INPUT" : @"R_REMOUNT_SCAN_AX_OR_BUDGET", error);
    id candidateWindow = [reader windowForElement:candidate error:&error];
    if (!IMAxErrorIsAllowedMissing(error) || ![candidateWindow isEqual:window]) return IMAXAckRejectInput(reader, @"R_REMOUNT_CANDIDATE_WINDOW", error);
    NSString *candidateContext = [reader contextForElement:candidate pid:pid workspace:workspace error:&error];
    reader.ackDiagnostic[@"new_scope_strength"] = candidateContext.length ? IMAXAckScopeName(candidateContext) : @"none";
    reader.ackDiagnostic[@"same_context"] = @([candidateContext isEqual:contextKey]);
    if (!IMAxErrorIsAllowedMissing(error)) return IMAXAckRejectInput(reader, @"R_REMOUNT_CONTEXT_AX_ERROR", error);
    return [candidateContext isEqual:contextKey] ? candidate : IMAXAckRejectInput(reader, @"R_REMOUNT_CONTEXT_CHANGED", error);
}

id IMAXResolveSyncTargetInput(pid_t pid, id original, id window, NSString *contextKey,
                              NSString *workspace, IMAXSubmissionReader *reader) {
    if (pid <= 0 || !original || !window || !contextKey.length ||
        IMDraftScopeStrengthForKey(contextKey) == IMDraftScopeWeak) return nil;
    AXError error = kAXErrorSuccess;
    id focus = [reader focusedElementForPID:pid error:&error];
    if (!focus || error != kAXErrorSuccess) return nil;
    NSString *role = IMSubmissionString(reader, focus, kAXRoleAttribute, &error);
    if (!IMAxErrorIsAllowedMissing(error)) return nil;
    BOOL containerFocus = [@[@"AXWebArea", @"AXWindow"] containsObject:role];
    if (!containerFocus && (![reader isEditable:focus error:&error] || !IMAxErrorIsAllowedMissing(error))) return nil;
    id focusWindow = [reader windowForElement:focus error:&error];
    if (error != kAXErrorSuccess || ![focusWindow isEqual:window]) return nil;

    AXError originalError = kAXErrorSuccess;
    id originalWindow = [reader windowForElement:original error:&originalError];
    if (!IMAxErrorIsAllowedMissing(originalError) && originalError != kAXErrorInvalidUIElement) return nil;
    if (originalWindow && ![originalWindow isEqual:window]) return nil;
    if (originalError != kAXErrorInvalidUIElement) {
        BOOL alive = [reader isEditable:original error:&originalError];
        if (alive || (!IMAxErrorIsAllowedMissing(originalError) && originalError != kAXErrorInvalidUIElement)) return nil;
    }
    id candidate = IMSubmissionUniqueInput(window, reader, &error);
    if (!candidate || !IMAxErrorIsAllowedMissing(error) || (!containerFocus && ![focus isEqual:candidate]) ||
        IMSubmissionInputIsSearch(candidate, reader, &error) || !IMAxErrorIsAllowedMissing(error)) return nil;
    id candidateWindow = [reader windowForElement:candidate error:&error];
    if (error != kAXErrorSuccess || ![candidateWindow isEqual:window]) return nil;
    NSString *candidateContext = [reader contextForElement:candidate pid:pid workspace:workspace error:&error];
    return error == kAXErrorSuccess && [candidateContext isEqual:contextKey] ? candidate : nil;
}

BOOL IMAXFocusPreservesSubmissionContinuity(id focus, id original, id window,
                                            IMAXSubmissionReader *reader) {
    if (!focus || !window) return NO;
    AXError error = kAXErrorSuccess;
    id focusWindow = [reader windowForElement:focus error:&error];
    if (error != kAXErrorSuccess || ![focusWindow isEqual:window]) return NO;
    NSString *role = IMSubmissionString(reader, focus, kAXRoleAttribute, &error);
    if (!IMAxErrorIsAllowedMissing(error)) return NO;
    if ([@[@"AXWebArea", @"AXWindow"] containsObject:role]) return YES;
    if (![role isEqual:@"AXButton"] || !original) return NO;
    NSString *label = IMSubmissionString(reader, focus, kAXTitleAttribute, &error);
    if (!label.length) label = IMSubmissionString(reader, focus, kAXDescriptionAttribute, &error);
    BOOL action = IMAXSubmitButtonKindForMetadata(label, nil, nil) > 0 ||
        [@[@"stop", @"stop generating", @"停止", @"停止生成"] containsObject:label.lowercaseString];
    id parent = IMSubmissionRead(reader, original, kAXParentAttribute, &error);
    NSString *parentRole = IMSubmissionString(reader, parent, kAXRoleAttribute, &error);
    BOOL within = parent && IMSubmissionNodeIsWithin(focus, parent, reader, &error);
    return IMAxErrorIsAllowedMissing(error) && action && within &&
        ![@[@"AXWindow", @"AXWebArea", @"AXApplication"] containsObject:parentRole];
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

BOOL IMAXComposerComboIsEditable(id editable, id selection) {
    if ([editable isKindOfClass:NSNumber.class]) return [editable boolValue];
    if (!selection || CFGetTypeID((__bridge CFTypeRef)selection) != AXValueGetTypeID() ||
        AXValueGetType((__bridge AXValueRef)selection) != kAXValueCFRangeType) return NO;
    CFRange range = CFRangeMake(-1, 0);
    return AXValueGetValue((__bridge AXValueRef)selection, kAXValueCFRangeType, &range) && range.location >= 0 && range.length >= 0;
}

// All AX transport stays in the reader. Fixtures replace IO, never the scanner.
static BOOL IMAXSubmitFrame(id node, IMAXSubmissionReader *reader, CGRect *frame, AXError *error) {
    id position = IMSubmissionRead(reader,node,kAXPositionAttribute,error);
    id size = IMSubmissionRead(reader,node,kAXSizeAttribute,error);
    if (!position || !size || !IMAxErrorIsAllowedMissing(*error) ||
        CFGetTypeID((__bridge CFTypeRef)position) != AXValueGetTypeID() ||
        CFGetTypeID((__bridge CFTypeRef)size) != AXValueGetTypeID()) return NO;
    CGPoint point=CGPointZero; CGSize dimensions=CGSizeZero;
    if (!AXValueGetValue((__bridge AXValueRef)position,kAXValueCGPointType,&point) ||
        !AXValueGetValue((__bridge AXValueRef)size,kAXValueCGSizeType,&dimensions) ||
        !isfinite(point.x) || !isfinite(point.y) || !isfinite(dimensions.width) || !isfinite(dimensions.height) ||
        dimensions.width<=0 || dimensions.height<=0) return NO;
    if(frame)*frame=(CGRect){point,dimensions}; return YES;
}
static NSString *IMAXSubmitIdentifier(id node,IMAXSubmissionReader *reader,AXError *error) {
    NSString *value=IMSubmissionString(reader,node,kAXIdentifierAttribute,error);
    return value.length ? value : IMSubmissionString(reader,node,CFSTR("AXDOMIdentifier"),error);
}
static NSString *IMAXSubmitClasses(id node,IMAXSubmissionReader *reader,AXError *error) {
    id classes=IMSubmissionRead(reader,node,CFSTR("AXDOMClassList"),error);
    if(!classes)return @"";
    if(![classes isKindOfClass:NSArray.class]){IMSubmissionMergeError(error,kAXErrorFailure);return @"";}
    for(id value in classes)if(![value isKindOfClass:NSString.class]){IMSubmissionMergeError(error,kAXErrorFailure);return @"";}
    return [classes componentsJoinedByString:@" "];
}
static void IMAXCollectComposerButtons(id node,id input,CGRect inputFrame,IMAXSubmissionReader *reader,
    NSUInteger depth,BOOL insideInput,NSUInteger *budget,NSUInteger *inputs,BOOL *truncated,BOOL *sawStop,
    NSMutableArray *buttons,NSTimeInterval deadline,AXError *error) {
    if(!node || depth>7 || !*budget || NSProcessInfo.processInfo.systemUptime>=deadline){*truncated=YES;return;}
    (*budget)--;
    NSString *role=IMSubmissionString(reader,node,kAXRoleAttribute,error);
    if(!IMAxErrorIsAllowedMissing(*error)){*truncated=YES;return;}
    if([@[@"AXWindow",@"AXWebArea",@"AXDialog",@"AXMenu"] containsObject:role ?: @""])return;
    BOOL combo=NO;
    if([role isEqual:@"AXComboBox"]){
        id editable=IMSubmissionRead(reader,node,CFSTR("AXEditable"),error);
        id selection=[editable isKindOfClass:NSNumber.class] ? nil : IMSubmissionRead(reader,node,kAXSelectedTextRangeAttribute,error);
        if(!IMAxErrorIsAllowedMissing(*error)){*truncated=YES;return;}
        combo=IMAXComposerComboIsEditable(editable,selection);
    }
    if([node isEqual:input]) {
        (*inputs)++;insideInput=YES;
        // Some Electron versions put their toolbar inside the text area's AX
        // subtree. Count this editor once, while still visiting its controls.
    } else if(([role isEqual:@"AXTextArea"] && !insideInput) || [role isEqual:@"AXTextField"] || combo) {
        CGRect frame=CGRectZero;
        if(IMAXSubmitFrame(node,reader,&frame,error))(*inputs)++;
        if(!IMAxErrorIsAllowedMissing(*error))*truncated=YES;
        return;
    }
    if([role isEqual:@"AXButton"]){
        NSString *name=IMSubmissionString(reader,node,kAXTitleAttribute,error);
        if(!name.length)name=IMSubmissionString(reader,node,kAXDescriptionAttribute,error);
        if(!name.length)name=IMSubmissionString(reader,node,kAXHelpAttribute,error);
        if([@[@"stop",@"stop generating",@"停止",@"停止生成"] containsObject:name.lowercaseString ?: @""])*sawStop=YES;
        NSString *identifier=IMAXSubmitIdentifier(node,reader,error), *classes=IMAXSubmitClasses(node,reader,error);
        NSString *metadata=[NSString stringWithFormat:@"%@ %@",identifier ?: @"",classes ?: @""].lowercaseString;
        BOOL chip=[metadata containsString:@"mention"] || [metadata containsString:@"chip"] || [metadata containsString:@"token"];
        NSInteger kind=chip ? 0 : IMAXSubmitButtonKindForMetadata(name,identifier,classes);
        CGRect frame=CGRectZero;
        if(kind && IMAXSubmitFrame(node,reader,&frame,error) && CGRectGetWidth(frame)<=180 && CGRectGetHeight(frame)<=90 &&
            CGRectGetMidX(frame)>=CGRectGetMinX(inputFrame)-80 && CGRectGetMidX(frame)<=CGRectGetMaxX(inputFrame)+80 &&
            CGRectGetMidY(frame)>=CGRectGetMinY(inputFrame)-90 && CGRectGetMidY(frame)<=CGRectGetMaxY(inputFrame)+150)
            [buttons addObject:@{@"element":node,@"kind":@(kind)}];
        if(!IMAxErrorIsAllowedMissing(*error))*truncated=YES;
        return;
    }
    id children=IMSubmissionRead(reader,node,kAXChildrenAttribute,error);
    if((children && ![children isKindOfClass:NSArray.class]) || !IMAxErrorIsAllowedMissing(*error) || [children count]>*budget){*truncated=YES;return;}
    for(id child in children){
        if(*inputs>1 || *truncated)return;
        if(![reader isSubmitElement:child]){*truncated=YES;return;}
        IMAXCollectComposerButtons(child,input,inputFrame,reader,depth+1,insideInput,budget,inputs,truncated,sawStop,buttons,deadline,error);
    }
}
IMAXSubmitResult IMAXPressSubmitButtonUsingReader(pid_t pid,id input,id window,IMAXSubmissionReader *reader,NSMutableDictionary *diagnostic) {
    diagnostic[@"ax_button_count"]=@0;diagnostic[@"ax_button_enabled"]=@NO;diagnostic[@"submit_fallback_reason"]=@"none";
    NSTimeInterval deadline=NSProcessInfo.processInfo.systemUptime+0.25;
    if(pid<=0 || !input || !window || ![reader submitWindowMatches:window pid:pid] || ![reader submitInputIsFocused:input pid:pid])return IMAXSubmitUnavailable;
    AXError error=kAXErrorSuccess;CGRect inputFrame=CGRectZero;
    if(!IMAXSubmitFrame(input,reader,&inputFrame,&error)){diagnostic[@"submit_fallback_reason"]=@"frame_invalid";return IMAXSubmitUnavailable;}
    id scope=IMSubmissionRead(reader,input,kAXParentAttribute,&error);BOOL sawStop=NO;
    for(NSUInteger level=0;[reader isSubmitElement:scope] && level<7;level++){
        if(!IMAxErrorIsAllowedMissing(error) || NSProcessInfo.processInfo.systemUptime>=deadline)return IMAXSubmitUnavailable;
        NSString *role=IMSubmissionString(reader,scope,kAXRoleAttribute,&error);
        if([@[@"AXWebArea",@"AXWindow",@"AXApplication"] containsObject:role ?: @""])break;
        CGRect frame=CGRectZero;BOOL hasFrame=IMAXSubmitFrame(scope,reader,&frame,&error);
        if(hasFrame && (CGRectGetHeight(frame)>CGRectGetHeight(inputFrame)+320 || CGRectGetWidth(frame)>CGRectGetWidth(inputFrame)+420)){
            diagnostic[@"submit_fallback_reason"]=@"scope_oversized";return IMAXSubmitUnavailable;
        }
        BOOL composer=[IMAXSubmitClasses(scope,reader,&error).lowercaseString containsString:@"composer"] ||
            [IMAXSubmitIdentifier(scope,reader,&error).lowercaseString containsString:@"composer"];
        if(!IMAxErrorIsAllowedMissing(error))return IMAXSubmitUnavailable;
        if(!hasFrame && !composer){scope=IMSubmissionRead(reader,scope,kAXParentAttribute,&error);continue;}
        NSUInteger budget=160,inputs=0;BOOL truncated=NO;NSMutableArray *buttons=NSMutableArray.new;
        IMAXCollectComposerButtons(scope,input,inputFrame,reader,0,NO,&budget,&inputs,&truncated,&sawStop,buttons,deadline,&error);
        if(inputs>1 || truncated || !IMAxErrorIsAllowedMissing(error)){
            diagnostic[@"submit_fallback_reason"]=@"multiple_inputs_or_truncated";return IMAXSubmitNotDispatched;
        }
        diagnostic[@"ax_button_count"]=@(buttons.count);
        NSInteger chosen=IMAXPreferredSubmitButtonIndex([buttons valueForKey:@"kind"]);
        if(inputs==1 && chosen!=NSNotFound){
            id button=buttons[(NSUInteger)chosen][@"element"];
            id enabled=IMSubmissionRead(reader,button,kAXEnabledAttribute,&error);
            diagnostic[@"ax_button_enabled"]=[enabled isKindOfClass:NSNumber.class] ? enabled : @NO;
            diagnostic[@"submit_route"]=[buttons[(NSUInteger)chosen][@"kind"] integerValue]==2 ? @"axpress-queue" : @"axpress-primary";
            if(!IMAxErrorIsAllowedMissing(error) || ![enabled isKindOfClass:NSNumber.class])return IMAXSubmitUnavailable;
            if(![enabled boolValue]){diagnostic[@"submit_fallback_reason"]=@"button_disabled";return IMAXSubmitDisabled;}
            AXError actionError=kAXErrorSuccess;NSArray *actions=[reader submitActionsForElement:button error:&actionError];
            if(actionError!=kAXErrorSuccess || ![actions containsObject:(__bridge NSString *)kAXPressAction]){
                diagnostic[@"submit_fallback_reason"]=@"not_pressable";return IMAXSubmitUnavailable;
            }
            if(NSProcessInfo.processInfo.systemUptime>=deadline || ![reader submitWindowMatches:window pid:pid] || ![reader submitInputIsFocused:input pid:pid])return IMAXSubmitUnavailable;
            return IMAXSubmitResultForAXError([reader performSubmitPress:button]);
        }
        scope=IMSubmissionRead(reader,scope,kAXParentAttribute,&error);
    }
    diagnostic[@"submit_fallback_reason"]=sawStop ? @"stop_only_present" : @"no_matching_button";return IMAXSubmitUnavailable;
}
IMAXSubmitResult IMAXPressSubmitButtonDetailed(pid_t pid,AXUIElementRef input,id window,NSMutableDictionary *diagnostic) {
    return IMAXPressSubmitButtonUsingReader(pid,(__bridge id)input,window,IMAXSubmissionReader.new,diagnostic);
}

static void IMAXCollectComposerAttachmentNodes(AXUIElementRef node, AXUIElementRef input, NSUInteger depth,
    NSUInteger *budget, NSUInteger *inputCount, NSUInteger *mediaNodes, BOOL *truncated, NSTimeInterval deadline) {
    if (!node || depth > 7 || *budget == 0 || NSProcessInfo.processInfo.systemUptime >= deadline) { *truncated = YES; return; }
    (*budget)--;
    NSString *role = IMAXStringAttribute(node, kAXRoleAttribute);
    if ([role isEqualToString:@"AXWindow"] || [role isEqualToString:@"AXWebArea"] ||
        [role isEqualToString:@"AXDialog"] || [role isEqualToString:@"AXMenu"]) return;
    // Select-only model/effort comboboxes are composer controls, not sibling editors.
    BOOL comboEditor = [role isEqual:@"AXComboBox"] && IMAXComposerComboIsEditable(
        IMAxCopyAttribute(node, CFSTR("AXEditable")), IMAxCopyAttribute(node, kAXSelectedTextRangeAttribute));
    if (CFEqual(node, input) || [role isEqualToString:@"AXTextArea"] || [role isEqualToString:@"AXTextField"] || comboEditor) {
        CGRect frame = CGRectZero;
        if (CFEqual(node, input) || IMAXReadFrame(node, &frame)) (*inputCount)++;
        return;
    }
    if ([role isEqualToString:@"AXImage"] || [role isEqualToString:@"AXButton"] ||
        [role isEqualToString:@"AXStaticText"] || [role isEqualToString:@"AXLink"] ||
        [role isEqualToString:@"AXToken"]) {
        (*mediaNodes)++;
    }
    id children = IMAxCopyAttribute(node, kAXChildrenAttribute);
    if (![children isKindOfClass:NSArray.class]) return;
    if ([children count] > *budget) { *truncated = YES; return; }
    for (id child in children) {
        if (*inputCount > 1) return;
        if (IMAXIsElement(child)) {
            IMAXCollectComposerAttachmentNodes((__bridge AXUIElementRef)child, input, depth + 1, budget, inputCount, mediaNodes, truncated, deadline);
        }
    }
}

NSInteger IMAXComposerAttachmentNodeCount(AXUIElementRef expectedElement) {
    if (!expectedElement) return -1;
    CGRect inputFrame = CGRectZero;
    if (!IMAXReadFrame(expectedElement, &inputFrame)) return -1;
    NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + 0.12;
    id scope = IMAxCopyAttribute(expectedElement, kAXParentAttribute);
    NSInteger bestCount = -1;
    for (NSUInteger level = 0; IMAXIsElement(scope) && level < 7; level++) {
        if (NSProcessInfo.processInfo.systemUptime >= deadline) break;
        AXUIElementRef root = (__bridge AXUIElementRef)scope;
        NSString *role = IMAXStringAttribute(root, kAXRoleAttribute);
        if ([role isEqualToString:@"AXWebArea"] || [role isEqualToString:@"AXWindow"] || [role isEqualToString:@"AXApplication"]) break;
        CGRect scopeFrame = CGRectZero;
        BOOL hasScopeFrame = IMAXReadFrame(root, &scopeFrame);
        if (hasScopeFrame && (CGRectGetHeight(scopeFrame) > CGRectGetHeight(inputFrame) + 320 ||
            CGRectGetWidth(scopeFrame) > CGRectGetWidth(inputFrame) + 420)) break;
        BOOL composerClass = [IMAXDOMClasses(root).lowercaseString containsString:@"composer"] ||
            [IMAXElementIdentifier(root).lowercaseString containsString:@"composer"];
        if (!hasScopeFrame && !composerClass) { scope = IMAxCopyAttribute(root, kAXParentAttribute); continue; }
        NSUInteger budget = 140, inputs = 0, mediaNodes = 0;
        BOOL truncated = NO;
        IMAXCollectComposerAttachmentNodes(root, expectedElement, 0, &budget, &inputs, &mediaNodes, &truncated, deadline);
        if (inputs > 1 || truncated) break;
        if (inputs == 1) bestCount = (NSInteger)mediaNodes;
        scope = IMAxCopyAttribute(root, kAXParentAttribute);
    }
    return bestCount;
}

BOOL IMAXPressEditMenuItemDetailed(pid_t pid, AXUIElementRef input, id window, BOOL paste, BOOL *attempted) {
    if (attempted) *attempted = NO;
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
            id enabled = IMAxCopyAttribute((__bridge AXUIElementRef)node, kAXEnabledAttribute);
            if (![enabled isKindOfClass:NSNumber.class] || ![enabled boolValue]) return NO;
            if (attempted) *attempted = YES;
            return AXUIElementPerformAction((__bridge AXUIElementRef)node,kAXPressAction)==kAXErrorSuccess;
        }
        NSArray *children=IMAxCopyAttribute((__bridge AXUIElementRef)node,kAXChildrenAttribute);
        if([children isKindOfClass:NSArray.class])[queue addObjectsFromArray:children];
    }
    return NO;
}

BOOL IMAXPressEditMenuItem(pid_t pid, AXUIElementRef input, id window, BOOL paste) {
    return IMAXPressEditMenuItemDetailed(pid, input, window, paste, NULL);
}

IMAXSubmitResult IMAXPressSubmitButton(pid_t pid, AXUIElementRef input, id window) { return IMAXPressSubmitButtonDetailed(pid,input,window,nil); }
