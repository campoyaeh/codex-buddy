#import "InputMirrorInternal.h"
#pragma mark - Skill Discovery, Trigger Parsing & Filtering

@implementation InputMirrorSkillItem
- (instancetype)init {
    if ((self = [super init])) {
        _name = @"";
        _displayTitle = @"";
        _displayDetail = @"";
        _summary = @"";
        _insertPrefix = @"/";
        _sourceLabel = @"";
        _categoryKey = @"skills";
        _searchKeywords = @"";
        _symbolName = @"sparkles";
    }
    return self;
}
@end

@implementation InputMirrorSyncSegment
- (instancetype)init {
    if ((self = [super init])) {
        _text = @"";
    }
    return self;
}
@end

BOOL IMIsTriggerBoundaryChar(unichar c) {
    return c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == 0x00A0 || c == 0x3000 ||
        [@"，。：；！？、）》”’!?:,;)" rangeOfString:[NSString stringWithFormat:@"%C",c]].location!=NSNotFound;
}

BOOL IMIsNativeChipPrefixBoundary(unichar c) {
    return IMIsTriggerBoundaryChar(c) || c == '(' || c == '[' || c == '{';
}

BOOL IMIsChipTokenTerminator(unichar c) {
    return IMIsTriggerBoundaryChar(c) || c == ')' || c == ']' || c == '}' || c == ',' || c == ';' ||
           c == 0x3001 || c == 0x3002 || c == 0xFF0C || c == 0xFF1B || c == 0xFF09 || c == 0x3011;
}

NSArray<InputMirrorSyncSegment *> *InputMirrorBuildSyncSegments(NSString *text,
                                                                NSSet<NSString *> *confirmedChipTokens) {
    NSString *safeText = text ?: @"";
    if (!safeText.length) return @[];
    if (!confirmedChipTokens.count) {
        InputMirrorSyncSegment *plain = [[InputMirrorSyncSegment alloc] init];
        plain.isNativeChip = NO;
        plain.text = safeText;
        return @[plain];
    }

    NSMutableArray<InputMirrorSyncSegment *> *segments = [NSMutableArray array];
    NSUInteger len = safeText.length;
    NSUInteger plainStart = 0;
    NSUInteger i = 0;

    while (i < len) {
        unichar ch = [safeText characterAtIndex:i];
        BOOL canTrigger = (ch == '@' || ch == '$' || ch == '/') &&
                          (i == 0 || IMIsNativeChipPrefixBoundary([safeText characterAtIndex:i - 1]));
        if (canTrigger) {
            NSUInteger end = i + 1;
            while (end < len && !IMIsChipTokenTerminator([safeText characterAtIndex:end])) {
                end++;
            }
            if (end > i + 1) {
                NSString *candidate = [safeText substringWithRange:NSMakeRange(i, end - i)];
                if ([confirmedChipTokens containsObject:candidate]) {
                    if (i > plainStart) {
                        InputMirrorSyncSegment *plain = [[InputMirrorSyncSegment alloc] init];
                        plain.isNativeChip = NO;
                        plain.text = [safeText substringWithRange:NSMakeRange(plainStart, i - plainStart)];
                        [segments addObject:plain];
                    }
                    InputMirrorSyncSegment *chip = [[InputMirrorSyncSegment alloc] init];
                    chip.isNativeChip = YES;
                    chip.triggerChar = ch;
                    chip.text = [candidate substringFromIndex:1];
                    if (end < len && [safeText characterAtIndex:end] == ' ') {
                        chip.consumesTrailingSpace = YES;
                        end += 1;
                    }
                    [segments addObject:chip];
                    i = end;
                    plainStart = end;
                    continue;
                }
            }
        }
        i++;
    }

    if (plainStart < len) {
        InputMirrorSyncSegment *tail = [[InputMirrorSyncSegment alloc] init];
        tail.isNativeChip = NO;
        tail.text = [safeText substringFromIndex:plainStart];
        [segments addObject:tail];
    }
    return segments;
}

static BOOL IMIsCJKPunctuation(unichar c) {
    return (c >= 0x3000 && c <= 0x303F) ||
           (c >= 0xFF01 && c <= 0xFF65 && [NSCharacterSet.punctuationCharacterSet characterIsMember:c]);
}

BOOL IMIsAtTriggerBoundaryChar(unichar c) {
    if (IMIsTriggerBoundaryChar(c) || IMIsCJKPunctuation(c)) return YES;
    if (c == '(' || c == '[' || c == '{' || c == '<' || c == ',' || c == ';' || c == ':') return YES;
    return (c >= 0x3400 && c <= 0x9FFF) || (c >= 0x3040 && c <= 0x30FF) ||
           (c >= 0xAC00 && c <= 0xD7A3);
}

static BOOL IMExactChipTextMatches(NSString *expected, NSString *actual, NSSet<NSString *> *tokens,
                             NSDictionary<NSString *, NSArray<NSString *> *> *aliases) {
    if ([expected isEqualToString:actual]) return YES;
    if (!tokens.count || !actual) return NO;
    NSUInteger position = 0;
    for (InputMirrorSyncSegment *segment in InputMirrorBuildSyncSegments(expected, tokens)) {
        if (!segment.isNativeChip) {
            if (position + segment.text.length > actual.length ||
                ![[actual substringWithRange:NSMakeRange(position, segment.text.length)] isEqualToString:segment.text]) return NO;
            position += segment.text.length;
            continue;
        }
        NSString *token = [NSString stringWithFormat:@"%C%@", segment.triggerChar, segment.text];
        NSMutableSet *choices = [NSMutableSet setWithArray:aliases[token] ?: @[]];
        [choices addObject:token];
        [choices addObject:@"\uFFFC"];
        // Only explicitly selected chip aliases may differ; surrounding message text stays exact.
        NSArray *ordered = [choices.allObjects sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
            return a.length > b.length ? NSOrderedAscending : a.length < b.length ? NSOrderedDescending : NSOrderedSame;
        }];
        NSString *matched = nil;
        for (NSString *choice in ordered) {
            if (choice.length && position + choice.length <= actual.length &&
                [[actual substringWithRange:NSMakeRange(position, choice.length)] isEqualToString:choice]) { matched = choice; break; }
        }
        if (!matched) return NO;
        position += matched.length;
        if (segment.consumesTrailingSpace && position < actual.length && [actual characterAtIndex:position] == ' ') position++;
    }
    return position == actual.length;
}

static NSString *IMNormalizeSyncReadback(NSString *text) {
    NSString *value=[(text ?: @"") stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
    value=[value stringByReplacingOccurrencesOfString:@"\r" withString:@"\n"];
    value=[value stringByReplacingOccurrencesOfString:@"\u00A0" withString:@" "];
    value=[value stringByReplacingOccurrencesOfString:@"\u200B" withString:@""];
    return [value hasPrefix:@"\uFEFF"] ? [value substringFromIndex:1] : value;
}
BOOL IMNormalizedSyncTextMatches(NSString *expected, NSString *actual, NSSet<NSString *> *tokens,
                               NSDictionary<NSString *,NSArray<NSString *> *> *aliases) {
    if (!actual) return NO;
    NSString *left=IMNormalizeSyncReadback(expected), *right=IMNormalizeSyncReadback(actual);
    NSMutableDictionary *normalizedAliases=NSMutableDictionary.new;
    for(NSString *token in aliases) {
        NSMutableArray *values=NSMutableArray.new;
        for(NSString *alias in aliases[token]) [values addObject:IMNormalizeSyncReadback(alias)];
        normalizedAliases[IMNormalizeSyncReadback(token)]=values;
    }
    NSMutableArray *lines=[[left componentsSeparatedByString:@"\n"] mutableCopy];
    NSArray *observed=[right componentsSeparatedByString:@"\n"];
    for(NSUInteger line=0;line<MIN(lines.count,observed.count);line++) {
        NSString *a=lines[line], *b=observed[line]; NSUInteger i=0;
        while(i<a.length && ([a characterAtIndex:i]==' ' || [a characterAtIndex:i]=='\t'))i++;
        if(i+1<a.length && i+1<b.length && [@"-*+" rangeOfString:[a substringWithRange:NSMakeRange(i,1)]].location!=NSNotFound &&
           [a characterAtIndex:i+1]==' ' && [b characterAtIndex:i]==0x2022 && [b characterAtIndex:i+1]==' ' &&
           [[a substringToIndex:i] isEqual:[b substringToIndex:i]])
            lines[line]=[a stringByReplacingCharactersInRange:NSMakeRange(i,1) withString:@"•"];
    }
    left=[lines componentsJoinedByString:@"\n"];
    if(IMExactChipTextMatches(left,right,tokens,normalizedAliases))return YES;
    return [right hasSuffix:@"\n"] && IMExactChipTextMatches(left,[right substringToIndex:right.length-1],tokens,normalizedAliases);
}
BOOL IMNativeChipTextMatches(NSString *expected, NSString *actual, NSSet<NSString *> *tokens,
                            NSDictionary<NSString *,NSArray<NSString *> *> *aliases) {
    return IMNormalizedSyncTextMatches(expected,actual,tokens,aliases);
}

InputMirrorSkillTrigger InputMirrorParseSkillTrigger(NSString *text,
                                                     NSRange selection,
                                                     NSString **outQuery) {
    InputMirrorSkillTrigger result = { NO, NSMakeRange(NSNotFound, 0), 0 };
    if (outQuery) *outQuery = @"";
    if (!text.length || selection.length != 0 || selection.location == 0 || selection.location > text.length) {
        return result;
    }

    NSUInteger caret = selection.location;
    NSUInteger minScan = (caret > 96) ? (caret - 96) : 0;
    BOOL sawInnerSlash = NO;
    for (NSInteger idx = (NSInteger)caret - 1; idx >= (NSInteger)minScan; idx--) {
        unichar c = [text characterAtIndex:(NSUInteger)idx];
        if (IMIsTriggerBoundaryChar(c)) {
            return result;
        }
        if (c == '@') {
            if (idx > 0 && !IMIsAtTriggerBoundaryChar([text characterAtIndex:(NSUInteger)(idx - 1)])) {
                return result;
            }
            NSUInteger tokenLoc = (NSUInteger)idx;
            NSUInteger tokenLen = caret - tokenLoc;
            result.active = YES;
            result.tokenRange = NSMakeRange(tokenLoc, tokenLen);
            result.triggerChar = '@';
            if (outQuery) {
                *outQuery = (tokenLen > 1) ? [text substringWithRange:NSMakeRange(tokenLoc + 1, tokenLen - 1)] : @"";
            }
            return result;
        }
        if (c == '/' || c == '$') {
            unichar previous = idx > 0 ? [text characterAtIndex:(NSUInteger)idx - 1] : 0;
            BOOL boundary = c == '$' ? IMIsAtTriggerBoundaryChar(previous)
                                     : IMIsTriggerBoundaryChar(previous) || IMIsCJKPunctuation(previous);
            if (!sawInnerSlash && (idx == 0 || boundary)) {
                NSUInteger tokenLoc = (NSUInteger)idx;
                NSUInteger tokenLen = caret - tokenLoc;
                result.active = YES;
                result.tokenRange = NSMakeRange(tokenLoc, tokenLen);
                result.triggerChar = c;
                if (outQuery) {
                    *outQuery = (tokenLen > 1) ? [text substringWithRange:NSMakeRange(tokenLoc + 1, tokenLen - 1)] : @"";
                }
                return result;
            }
            if (c == '/') {
                // Keep scanning backwards in case this is a path inside an @ mention (e.g. "@Sources/InputMirror.m")
                sawInnerSlash = YES;
                continue;
            }
            return result;
        }
    }
    return result;
}

NSString *IMStripYAMLQuotes(NSString *raw) {
    NSString *trimmed = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (trimmed.length >= 2) {
        unichar first = [trimmed characterAtIndex:0];
        unichar last = [trimmed characterAtIndex:trimmed.length - 1];
        if ((first == '"' && last == '"') || (first == '\'' && last == '\'')) {
            trimmed = [trimmed substringWithRange:NSMakeRange(1, trimmed.length - 2)];
        }
    }
    return [trimmed stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

BOOL IMStringContainsCJK(NSString *str) {
    for (NSUInteger i = 0; i < str.length; i++) {
        unichar c = [str characterAtIndex:i];
        if ((c >= 0x4E00 && c <= 0x9FFF) || (c >= 0x3400 && c <= 0x4DBF)) {
            return YES;
        }
    }
    return NO;
}

void IMParseOpenAIYamlMetadata(NSString *skillDirPath,
                                      NSString **outDisplayName,
                                      NSString **outShortDescription) {
    NSString *displayName = @"";
    NSString *shortDesc = @"";
    if (skillDirPath.length > 0) {
        NSString *yamlPath = [[skillDirPath stringByAppendingPathComponent:@"agents"] stringByAppendingPathComponent:@"openai.yaml"];
        NSData *data = [NSData dataWithContentsOfFile:yamlPath];
        if (data.length > 0) {
            NSString *content = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
            for (NSString *line in [content componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
                NSString *trimmed = [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
                NSString *lower = trimmed.lowercaseString;
                if ([lower hasPrefix:@"display_name:"]) {
                    NSString *val = IMStripYAMLQuotes([trimmed substringFromIndex:13]);
                    if (val.length > 0) displayName = val;
                } else if ([lower hasPrefix:@"short_description:"]) {
                    NSString *val = IMStripYAMLQuotes([trimmed substringFromIndex:18]);
                    if (val.length > 0) shortDesc = val;
                }
            }
        }
    }
    if (outDisplayName) *outDisplayName = displayName;
    if (outShortDescription) *outShortDescription = shortDesc;
}

void IMParseSkillMarkdownFileEx(NSString *mdPath,
                                       NSString *fallbackName,
                                       NSString **outName,
                                       NSString **outDisplayName,
                                       NSString **outSummary) {
    NSString *resolvedName = fallbackName ?: @"";
    NSString *resolvedDisplayName = @"";
    NSString *resolvedSummary = @"";
    NSString *firstH1 = @"";

    NSFileHandle *fh = [NSFileHandle fileHandleForReadingAtPath:mdPath];
    NSData *data = nil;
    if (fh) {
        data = [fh readDataOfLength:8192];
        [fh closeFile];
    }
    if (data.length > 0) {
        NSString *content = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (!content) {
            content = [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
        }
        if (content.length > 0) {
            NSArray<NSString *> *lines = [content componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet];
            BOOL inFrontmatter = NO;
            BOOL finishedFrontmatter = NO;
            BOOL collectingDesc = NO;
            NSMutableArray<NSString *> *descParts = [NSMutableArray array];
            for (NSUInteger i = 0; i < lines.count; i++) {
                NSString *line = lines[i];
                NSString *trimmed = [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
                if (i == 0 && [trimmed isEqualToString:@"---"]) {
                    inFrontmatter = YES;
                    continue;
                }
                if (inFrontmatter) {
                    if ([trimmed isEqualToString:@"---"]) {
                        inFrontmatter = NO;
                        finishedFrontmatter = YES;
                        collectingDesc = NO;
                        continue;
                    }
                    if (collectingDesc) {
                        BOOL isIndented = (line.length > 0 && ([line characterAtIndex:0] == ' ' || [line characterAtIndex:0] == '\t'));
                        if (isIndented && trimmed.length > 0) {
                            [descParts addObject:trimmed];
                            continue;
                        } else if (!isIndented && trimmed.length > 0) {
                            collectingDesc = NO;
                        }
                    }
                    NSString *lower = trimmed.lowercaseString;
                    if ([lower hasPrefix:@"name:"]) {
                        NSString *val = IMStripYAMLQuotes([trimmed substringFromIndex:5]);
                        if (val.length > 0) resolvedName = val;
                    } else if ([lower hasPrefix:@"display_name:"]) {
                        NSString *val = IMStripYAMLQuotes([trimmed substringFromIndex:13]);
                        if (val.length > 0) resolvedDisplayName = val;
                    } else if ([lower hasPrefix:@"title:"]) {
                        NSString *val = IMStripYAMLQuotes([trimmed substringFromIndex:6]);
                        if (val.length > 0) resolvedDisplayName = val;
                    } else if ([lower hasPrefix:@"description:"]) {
                        NSString *rawVal = [[trimmed substringFromIndex:12] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
                        if ([rawVal isEqualToString:@">"] || [rawVal isEqualToString:@"|"] ||
                            [rawVal isEqualToString:@">-"] || [rawVal isEqualToString:@"|-"] ||
                            rawVal.length == 0) {
                            collectingDesc = YES;
                        } else {
                            [descParts addObject:IMStripYAMLQuotes(rawVal)];
                            collectingDesc = YES;
                        }
                    }
                } else {
                    if (!firstH1.length && [trimmed hasPrefix:@"# "] && trimmed.length > 2) {
                        firstH1 = [[trimmed substringFromIndex:2] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
                        if (!finishedFrontmatter && resolvedSummary.length > 0) break;
                        if (finishedFrontmatter) break;
                        continue;
                    }
                    // Fallback: grab first non-heading prose line if no YAML frontmatter
                    if (!finishedFrontmatter && !resolvedSummary.length && trimmed.length > 0 && ![trimmed hasPrefix:@"#"] && ![trimmed hasPrefix:@"---"]) {
                        resolvedSummary = trimmed;
                        if (firstH1.length > 0) break;
                    }
                }
            }
            if (descParts.count > 0) {
                resolvedSummary = [descParts componentsJoinedByString:@" "];
            }
        }
    }

    if (!resolvedDisplayName.length && firstH1.length > 0 && firstH1.length <= 36 && IMStringContainsCJK(firstH1)) {
        resolvedDisplayName = firstH1;
    }
    if (!resolvedDisplayName.length && resolvedSummary.length > 0) {
        NSRange colonRange = [resolvedSummary rangeOfString:@"："];
        if (colonRange.location != NSNotFound && colonRange.location >= 2 && colonRange.location <= 22) {
            NSString *prefix = [resolvedSummary substringToIndex:colonRange.location];
            if (IMStringContainsCJK(prefix) && ![prefix containsString:@" "]) {
                resolvedDisplayName = prefix;
            }
        }
    }

    if (resolvedSummary.length > 140) {
        resolvedSummary = [[resolvedSummary substringToIndex:139] stringByAppendingString:@"…"];
    }
    if (outName) *outName = resolvedName;
    if (outDisplayName) *outDisplayName = resolvedDisplayName;
    if (outSummary) *outSummary = resolvedSummary;
}

void IMConfigureSkillOrWorkflowItem(InputMirrorSkillItem *item,
                                           NSString *name,
                                           NSString *humanTitle,
                                           NSString *shortSummary,
                                           NSString *fullSummary,
                                           NSString *insertPrefix,
                                           NSString *sourceLabel,
                                           NSString *filePath,
                                           BOOL isWorkflow) {
    NSString *safeName = name ?: @"";
    NSString *pref = insertPrefix ?: @"/";
    NSString *tokenLabel = [NSString stringWithFormat:@"%@%@", pref, safeName];
    BOOL hasDistinctHumanTitle = (humanTitle.length > 0 && ![humanTitle.lowercaseString isEqualToString:safeName.lowercaseString]);

    item.name = safeName;
    item.displayTitle = hasDistinctHumanTitle ? humanTitle : tokenLabel;
    item.displayDetail = hasDistinctHumanTitle ? tokenLabel : @"";
    item.summary = shortSummary.length ? shortSummary : (fullSummary ?: @"");
    item.searchKeywords = [NSString stringWithFormat:@"%@ %@ %@", humanTitle ?: @"", fullSummary ?: @"", shortSummary ?: @""];
    item.insertPrefix = pref;
    item.sourceLabel = sourceLabel ?: (isWorkflow ? @"工作流" : @"技能");
    item.categoryKey = @"skills";
    item.symbolName = isWorkflow ? @"arrow.triangle.branch" : @"sparkles";
    item.filePath = filePath;
    item.itemKind = isWorkflow ? InputMirrorItemKindWorkflow : InputMirrorItemKindSkill;
}

void IMScanSkillDirectoryEx(NSString *dirPath,
                                   NSString *sourceLabel,
                                   NSString *insertPrefix,
                                   NSInteger maxSubdirDepth,
                                   BOOL treatLooseMarkdownAsWorkflow,
                                   NSMutableDictionary<NSString *, InputMirrorSkillItem *> *seen,
                                   NSMutableArray<InputMirrorSkillItem *> *outItems) {
    NSFileManager *fm = [[NSFileManager alloc] init];
    BOOL isDir = NO;
    if (!dirPath.length || ![fm fileExistsAtPath:dirPath isDirectory:&isDir] || !isDir) return;

    NSArray<NSString *> *entries = [fm contentsOfDirectoryAtPath:dirPath error:nil];
    if (!entries.count) return;
    entries = [entries sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];

    for (NSString *entry in entries) {
        if ([entry hasPrefix:@"."]) continue;
        NSString *fullPath = [dirPath stringByAppendingPathComponent:entry];
        NSString *resolvedPath = [fullPath stringByResolvingSymlinksInPath];
        BOOL entryIsDir = NO;
        if (![fm fileExistsAtPath:resolvedPath isDirectory:&entryIsDir]) continue;

        if (entryIsDir) {
            NSString *skillMd = [resolvedPath stringByAppendingPathComponent:@"SKILL.md"];
            if ([fm fileExistsAtPath:skillMd]) {
                NSString *name = nil;
                NSString *mdDisplayName = nil;
                NSString *summary = nil;
                IMParseSkillMarkdownFileEx(skillMd, entry, &name, &mdDisplayName, &summary);
                NSString *yamlDisplayName = nil;
                NSString *yamlShortDesc = nil;
                IMParseOpenAIYamlMetadata(resolvedPath, &yamlDisplayName, &yamlShortDesc);
                NSString *humanTitle = yamlDisplayName.length ? yamlDisplayName : mdDisplayName;
                NSString *key = name.lowercaseString;
                if (name.length > 0 && !seen[key]) {
                    InputMirrorSkillItem *item = [[InputMirrorSkillItem alloc] init];
                    IMConfigureSkillOrWorkflowItem(item, name, humanTitle, yamlShortDesc, summary, insertPrefix, sourceLabel, skillMd, NO);
                    seen[key] = item;
                    [outItems addObject:item];
                }
            } else if (maxSubdirDepth > 0) {
                IMScanSkillDirectoryEx(resolvedPath, sourceLabel, insertPrefix, maxSubdirDepth - 1, treatLooseMarkdownAsWorkflow, seen, outItems);
            }
        } else if ([entry.pathExtension.lowercaseString isEqualToString:@"md"] &&
                   ![entry.lowercaseString isEqualToString:@"readme.md"]) {
            NSString *fallback = [entry stringByDeletingPathExtension];
            NSString *name = nil;
            NSString *mdDisplayName = nil;
            NSString *summary = nil;
            IMParseSkillMarkdownFileEx(resolvedPath, fallback, &name, &mdDisplayName, &summary);
            NSString *key = name.lowercaseString;
            if (name.length > 0 && !seen[key]) {
                InputMirrorSkillItem *item = [[InputMirrorSkillItem alloc] init];
                IMConfigureSkillOrWorkflowItem(item, name, mdDisplayName, nil, summary, insertPrefix, sourceLabel, resolvedPath, treatLooseMarkdownAsWorkflow);
                seen[key] = item;
                [outItems addObject:item];
            }
        }
    }
}

void IMScanSkillDirectory(NSString *dirPath,
                                 NSString *sourceLabel,
                                 NSString *insertPrefix,
                                 NSInteger maxSubdirDepth,
                                 NSMutableDictionary<NSString *, InputMirrorSkillItem *> *seen,
                                 NSMutableArray<InputMirrorSkillItem *> *outItems) {
    IMScanSkillDirectoryEx(dirPath, sourceLabel, insertPrefix, maxSubdirDepth, NO, seen, outItems);
}

NSString *IMSkillAppFamilyKey(NSString *bundleID, NSString *appName) {
    NSString *bid = bundleID.lowercaseString ?: @"";
    NSString *name = appName.lowercaseString ?: @"";
    if ([bid hasPrefix:@"com.openai.codex"] || [name containsString:@"codex"]) return @"codex";
    if ([bid hasPrefix:@"com.google.antigravity"] || [name containsString:@"antigravity"]) return @"antigravity";
    if ([bid hasPrefix:@"com.anthropic.claude"] || [name containsString:@"claude"]) return @"claude";
    if ([bid hasPrefix:@"com.todesktop.230313mzl4w4u92"] || [bid hasPrefix:@"com.cursor."] || [name containsString:@"cursor"]) return @"cursor";
    if ([bid hasPrefix:@"com.microsoft.vscode"] || [name containsString:@"visual studio code"] || [name containsString:@"github copilot"]) return @"vscode";
    if ([bid hasPrefix:@"com.exafunction.windsurf"] || [bid hasPrefix:@"ai.devin."] || [name containsString:@"windsurf"] || [name containsString:@"devin"]) return @"windsurf";
    if ([bid hasPrefix:@"com.trae."] || [bid hasPrefix:@"cn.trae."] || [name containsString:@"trae"]) return @"trae";
    if ([bid hasPrefix:@"com.tencent.codebuddy"] || [bid hasPrefix:@"cn.tencent.codebuddy"] || [bid hasPrefix:@"com.codebuddy."] || [name containsString:@"codebuddy"]) return @"codebuddy";
    if ([bid hasPrefix:@"com.qoder."] || [bid hasPrefix:@"com.alibaba.qoder"] || [bid hasPrefix:@"com.alibaba.lingma"] || [name containsString:@"qoder"] || [name containsString:@"lingma"]) return @"qoder";
    if ([bid hasPrefix:@"ai.opencode."] || [name containsString:@"opencode"]) return @"opencode";
    if ([bid hasPrefix:@"com.openai.chat"] || [name containsString:@"chatgpt"]) return @"chatgpt";
    if ([bid hasPrefix:@"com.alibaba.tongyi"] || [bid hasPrefix:@"com.alibaba.qianwen"] || [name containsString:@"qianwen"] || [name containsString:@"千问"]) return @"qianwen";
    if ([bid hasPrefix:@"com.deepseek."] || [name containsString:@"deepseek"]) return @"deepseek";
    if ([bid hasPrefix:@"com.minimax."] || [name containsString:@"minimax"]) return @"minimax";
    if ([bid hasPrefix:@"com.moonshot.kimi"] || [bid hasPrefix:@"ai.kimi."] || [name containsString:@"kimi"]) return @"kimi";
    return @"generic";
}

InputMirrorSkillItem *IMMakeSlashCommand(NSString *name,
                                                NSString *detailTitle,
                                                NSString *summary,
                                                NSString *keywords,
                                                NSString *symbolName,
                                                BOOL requiresNativeHandoff,
                                                BOOL autoConfirm) {
    InputMirrorSkillItem *item = [[InputMirrorSkillItem alloc] init];
    item.name = name;
    item.displayTitle = [@"/" stringByAppendingString:name];
    item.displayDetail = detailTitle ?: @"";
    item.summary = summary ?: @"";
    item.insertPrefix = @"/";
    item.sourceLabel = @"命令";
    item.categoryKey = @"commands";
    item.searchKeywords = keywords ?: @"";
    item.symbolName = symbolName.length ? symbolName : @"terminal";
    item.itemKind = InputMirrorItemKindSlashCommand;
    item.requiresNativeHandoff = requiresNativeHandoff;
    item.autoConfirmOnNativeHandoff = autoConfirm;
    return item;
}

NSArray<InputMirrorSkillItem *> *InputMirrorLoadSlashCommandsForApp(NSString *bundleID,
                                                                     NSString *appName) {
    NSString *family = IMSkillAppFamilyKey(bundleID, appName);
    if ([family isEqualToString:@"codex"]) {
        // Official Codex Desktop composer slash commands (executes or opens native submenu in Codex)
        return @[
            IMMakeSlashCommand(@"review", @"代码审查", @"审查当前工作区或分支的代码变更", @"review cr diff 代码审查 检视", @"magnifyingglass", YES, YES),
            IMMakeSlashCommand(@"plan", @"计划模式", @"开启或关闭 Plan 规划模式", @"plan mode 计划 规划 方案", @"list.bullet.clipboard", YES, YES),
            IMMakeSlashCommand(@"compact", @"压缩上下文", @"压缩当前对话上下文，释放窗口空间", @"compact summarize 压缩 总结 上下文", @"arrow.down.right.and.arrow.up.left", YES, YES),
            IMMakeSlashCommand(@"fast", @"快速模式", @"切换高速推理档位与标准速度", @"fast speed 快速 加速 速度", @"bolt", YES, YES),
            IMMakeSlashCommand(@"model", @"切换模型", @"选择或切换当前对话使用的模型", @"model 模型 切换 gpt codex o3", @"cpu", YES, YES),
            IMMakeSlashCommand(@"reasoning", @"推理强度", @"调整模型思考与推理深度档位", @"reasoning effort 推理 思考 深度", @"brain", YES, YES),
            IMMakeSlashCommand(@"new", @"新建对话", @"在当前工作区开启空白新对话", @"new chat 新建 新对话 清空", @"plus.bubble", YES, YES),
            IMMakeSlashCommand(@"fork", @"分支对话", @"从当前对话创建分支或隔离 Worktree 对话", @"fork branch 分支 派生", @"arrow.triangle.branch", YES, YES),
            IMMakeSlashCommand(@"worktree", @"Worktree 模式", @"切换在独立 Git Worktree 中运行当前对话", @"worktree git 隔离 分支目录", @"folder.badge.gearshape", YES, YES),
            IMMakeSlashCommand(@"local", @"本地运行", @"切换在当前本地工作区直接运行对话", @"local 本地 工作区", @"laptopcomputer", YES, YES),
            IMMakeSlashCommand(@"status", @"会话状态", @"查看会话 ID、上下文占用与速率限制", @"status token context 状态 额度 上下文", @"chart.bar", YES, YES),
            IMMakeSlashCommand(@"mcp", @"MCP 状态", @"查看已连接的 MCP 服务与工具状态", @"mcp server tools 工具 服务", @"server.rack", YES, YES),
            IMMakeSlashCommand(@"memories", @"对话记忆", @"管理当前对话的记忆读取与生成开关", @"memories memory 记忆", @"memorychip", YES, YES),
            IMMakeSlashCommand(@"init", @"初始化指引", @"扫描仓库并生成 AGENTS.md 项目指引文件", @"init agents.md 初始化", @"doc.badge.plus", YES, YES),
            IMMakeSlashCommand(@"goal", @"持续目标", @"设定让 Codex 持续追踪推进的目标任务", @"goal 目标 巡航", @"target", YES, YES),
            IMMakeSlashCommand(@"side", @"侧边对话", @"开启不打断主线程的侧边快速问答窗口", @"side chat 侧边 副对话 旁路", @"sidebar.right", YES, YES),
            IMMakeSlashCommand(@"ide", @"IDE 上下文", @"开关自动附带 IDE 当前选中代码与打开文件", @"ide context vscode cursor 编辑器 选中", @"curlybraces", YES, YES),
            IMMakeSlashCommand(@"rename", @"重命名对话", @"修改当前对话标题", @"rename title 重命名 改名", @"pencil", YES, YES),
            IMMakeSlashCommand(@"pin", @"置顶对话", @"将当前对话固定在侧边栏顶部", @"pin star 置顶 收藏", @"pin", YES, YES),
            IMMakeSlashCommand(@"archive", @"归档对话", @"归档当前对话", @"archive 归档", @"archivebox", YES, YES),
            IMMakeSlashCommand(@"pet", @"桌面宠物", @"唤醒或收起 Codex 桌面宠物", @"pet 宠物", @"pawprint", YES, YES),
            IMMakeSlashCommand(@"usage", @"用量与账单", @"打开用量统计与账单设置", @"usage billing 用量 额度 账单", @"gauge.medium", YES, YES),
        ];
    } else if ([family isEqualToString:@"antigravity"]) {
        // Official Antigravity slash workflows & commands
        return @[
            IMMakeSlashCommand(@"plan", @"分步规划", @"先输出可审阅的分步实施计划再执行", @"plan 计划 规划 方案", @"list.bullet.clipboard", NO, NO),
            IMMakeSlashCommand(@"goal", @"目标巡航", @"长时深度执行复杂任务直至目标达成", @"goal 目标 巡航 挂机 长任务", @"target", NO, NO),
            IMMakeSlashCommand(@"compact", @"压缩上下文", @"总结并压缩当前对话上下文以释放窗口空间", @"compact 压缩 总结 上下文", @"arrow.down.right.and.arrow.up.left", YES, YES),
            IMMakeSlashCommand(@"browser", @"浏览器代理", @"启动内置浏览器访问网页、调试本地端口或自动化操作", @"browser web 浏览器 网页 自动化", @"safari", NO, NO),
            IMMakeSlashCommand(@"grill-me", @"方案拷问", @"通过结构化追问压测需求与架构假设，对齐关键决策", @"grill 拷问 追问 评审 决策", @"questionmark.bubble", NO, NO),
            IMMakeSlashCommand(@"boost", @"深度增强", @"多视角深度思考、策略拆解与严格验证", @"boost 深度 增强 思考 验证", @"bolt.shield", NO, NO),
            IMMakeSlashCommand(@"teamwork", @"多智能体协作", @"组建自主协作子代理团队并行推进大型任务", @"teamwork team 协作 团队 多代理", @"person.3", NO, NO),
            IMMakeSlashCommand(@"swarm", @"Swarm 蜂群", @"启动共享消息板的多 Worker 蜂群会话", @"swarm 蜂群 并发", @"point.3.connected.trianglepath.dotted", NO, NO),
            IMMakeSlashCommand(@"schedule", @"定时执行", @"设置周期性计划任务或一次性倒计时提醒", @"schedule cron timer 定时 计划", @"clock.arrow.circlepath", NO, NO),
            IMMakeSlashCommand(@"automation", @"后台自动化", @"交互式创建定时运行的后台自动化工作流", @"automation 自动化 后台 每天", @"gearshape.2", NO, NO),
            IMMakeSlashCommand(@"learn", @"沉淀记忆", @"将本次纠正或配置经验持久化为长期规则与技能", @"learn 记忆 学习 沉淀 规则", @"book.closed", NO, NO),
            IMMakeSlashCommand(@"plugin", @"插件管理", @"启用、禁用、安装或打包 Antigravity 插件", @"plugin 插件 市场 扩展", @"puzzlepiece.extension", NO, NO),
        ];
    } else if ([family isEqualToString:@"claude"]) {
        return @[
            IMMakeSlashCommand(@"compact", @"压缩上下文", @"压缩当前会话上下文", @"compact 压缩 上下文", @"arrow.down.right.and.arrow.up.left", YES, YES),
            IMMakeSlashCommand(@"clear", @"清空会话", @"清空当前对话历史重新开始", @"clear reset 清空 新建", @"trash", YES, YES),
            IMMakeSlashCommand(@"review", @"代码审查", @"审查当前变更或 PR", @"review 审查 代码", @"magnifyingglass", NO, NO),
            IMMakeSlashCommand(@"init", @"初始化 CLAUDE.md", @"分析仓库并生成 CLAUDE.md 指引文件", @"init claude.md 初始化", @"doc.badge.plus", YES, YES),
            IMMakeSlashCommand(@"model", @"切换模型", @"切换 Claude 模型", @"model 模型", @"cpu", YES, YES),
            IMMakeSlashCommand(@"mcp", @"MCP 状态", @"查看和管理 MCP 服务连接", @"mcp 工具 服务", @"server.rack", YES, YES),
            IMMakeSlashCommand(@"memory", @"编辑记忆", @"查看或编辑 CLAUDE.md 记忆文件", @"memory 记忆", @"memorychip", YES, YES),
            IMMakeSlashCommand(@"cost", @"用量统计", @"查看当前会话 Token 消耗与费用", @"cost usage 费用 用量", @"gauge.medium", YES, YES),
        ];
    }
    return @[];
}

NSArray<InputMirrorSkillItem *> *InputMirrorLoadSkillsForAppInWorkspace(NSString *bundleID,
                                                                         NSString *appName,
                                                                         NSString *workspaceRoot,
                                                                         NSString *homeDirOverride) {
    NSString *home = homeDirOverride.length ? homeDirOverride : NSHomeDirectory();
    NSString *family = IMSkillAppFamilyKey(bundleID, appName);
    NSMutableDictionary<NSString *, InputMirrorSkillItem *> *seen = [NSMutableDictionary dictionary];
    NSMutableArray<InputMirrorSkillItem *> *items = [NSMutableArray array];
    NSFileManager *fm = [[NSFileManager alloc] init];

    if ([family isEqualToString:@"codex"]) {
        if (workspaceRoot.length > 0) {
            IMScanSkillDirectory([workspaceRoot stringByAppendingPathComponent:@".agents/skills"], @"项目", @"$", 1, seen, items);
            IMScanSkillDirectory([workspaceRoot stringByAppendingPathComponent:@".codex/skills"], @"项目", @"$", 1, seen, items);
        }
        IMScanSkillDirectory([home stringByAppendingPathComponent:@".agents/skills"], @"通用", @"$", 1, seen, items);
        NSString *codexSkills = [home stringByAppendingPathComponent:@".codex/skills"];
        IMScanSkillDirectory(codexSkills, @"Codex", @"$", 1, seen, items);
        NSString *codexPluginCache = [home stringByAppendingPathComponent:@".codex/plugins/cache"];
        for (NSString *mkt in [fm contentsOfDirectoryAtPath:codexPluginCache error:nil]) {
            if ([mkt hasPrefix:@"."]) continue;
            NSString *mktDir = [codexPluginCache stringByAppendingPathComponent:mkt];
            for (NSString *plug in [fm contentsOfDirectoryAtPath:mktDir error:nil]) {
                if ([plug hasPrefix:@"."]) continue;
                NSString *plugDir = [mktDir stringByAppendingPathComponent:plug];
                IMScanSkillDirectory([plugDir stringByAppendingPathComponent:@"skills"], @"插件", @"$", 1, seen, items);
                for (NSString *ver in [fm contentsOfDirectoryAtPath:plugDir error:nil]) {
                    if ([ver hasPrefix:@"."]) continue;
                    IMScanSkillDirectory([[plugDir stringByAppendingPathComponent:ver] stringByAppendingPathComponent:@"skills"], @"插件", @"$", 1, seen, items);
                }
            }
        }
        IMScanSkillDirectory([codexSkills stringByAppendingPathComponent:@".system"], @"系统", @"$", 0, seen, items);
    } else if ([family isEqualToString:@"antigravity"]) {
        if (workspaceRoot.length > 0) {
            IMScanSkillDirectoryEx([workspaceRoot stringByAppendingPathComponent:@".agent/workflows"], @"工作流", @"/", 1, YES, seen, items);
            IMScanSkillDirectoryEx([workspaceRoot stringByAppendingPathComponent:@".agents/workflows"], @"工作流", @"/", 1, YES, seen, items);
            IMScanSkillDirectory([workspaceRoot stringByAppendingPathComponent:@".agents/skills"], @"项目", @"/", 1, seen, items);
            IMScanSkillDirectory([workspaceRoot stringByAppendingPathComponent:@".agent/skills"], @"项目", @"/", 1, seen, items);
        }
        IMScanSkillDirectoryEx([home stringByAppendingPathComponent:@".gemini/antigravity/global_workflows"], @"工作流", @"/", 1, YES, seen, items);
        IMScanSkillDirectory([home stringByAppendingPathComponent:@".gemini/config/skills"], @"自定义", @"/", 1, seen, items);
        IMScanSkillDirectory([home stringByAppendingPathComponent:@".agents/skills"], @"通用", @"/", 1, seen, items);
        NSString *pluginsRoot = [home stringByAppendingPathComponent:@".gemini/config/plugins"];
        for (NSString *plugin in [fm contentsOfDirectoryAtPath:pluginsRoot error:nil]) {
            if ([plugin hasPrefix:@"."]) continue;
            NSString *pluginSkills = [[pluginsRoot stringByAppendingPathComponent:plugin] stringByAppendingPathComponent:@"skills"];
            IMScanSkillDirectory(pluginSkills, @"插件", @"/", 1, seen, items);
        }
        IMScanSkillDirectory([home stringByAppendingPathComponent:@".gemini/antigravity/skills"], @"Antigravity", @"/", 1, seen, items);
        IMScanSkillDirectory([home stringByAppendingPathComponent:@".gemini/antigravity/builtin/skills"], @"内置", @"/", 1, seen, items);
    } else if ([family isEqualToString:@"claude"]) {
        if (workspaceRoot.length > 0) {
            IMScanSkillDirectory([workspaceRoot stringByAppendingPathComponent:@".claude/commands"], @"项目命令", @"/", 1, seen, items);
            IMScanSkillDirectory([workspaceRoot stringByAppendingPathComponent:@".claude/skills"], @"项目", @"/", 1, seen, items);
        }
        IMScanSkillDirectory([home stringByAppendingPathComponent:@".claude/skills"], @"Claude", @"/", 1, seen, items);
        IMScanSkillDirectory([home stringByAppendingPathComponent:@".claude/commands"], @"命令", @"/", 1, seen, items);
        IMScanSkillDirectory([home stringByAppendingPathComponent:@".agents/skills"], @"通用", @"/", 1, seen, items);
    } else if ([family isEqualToString:@"cursor"]) {
        if (workspaceRoot.length > 0) {
            IMScanSkillDirectory([workspaceRoot stringByAppendingPathComponent:@".cursor/commands"], @"项目", @"/", 1, seen, items);
            IMScanSkillDirectory([workspaceRoot stringByAppendingPathComponent:@".cursor/skills"], @"项目", @"/", 1, seen, items);
        }
        IMScanSkillDirectory([home stringByAppendingPathComponent:@".cursor/commands"], @"Cursor", @"/", 1, seen, items);
        IMScanSkillDirectory([home stringByAppendingPathComponent:@".cursor/skills"], @"Cursor", @"/", 1, seen, items);
    } else if ([family isEqualToString:@"codebuddy"]) {
        IMScanSkillDirectory([home stringByAppendingPathComponent:@".codebuddy/skills"], @"CodeBuddy", @"/", 1, seen, items);
        IMScanSkillDirectory([home stringByAppendingPathComponent:@".codebuddy/commands"], @"命令", @"/", 1, seen, items);
    } else if ([family isEqualToString:@"qoder"]) {
        IMScanSkillDirectory([home stringByAppendingPathComponent:@".qoder/skills"], @"Qoder", @"/", 1, seen, items);
        IMScanSkillDirectory([home stringByAppendingPathComponent:@".qoder-cn/skills"], @"Qoder", @"/", 1, seen, items);
    } else {
        IMScanSkillDirectory([home stringByAppendingPathComponent:@".agents/skills"], @"通用", @"/", 1, seen, items);
        IMScanSkillDirectory([home stringByAppendingPathComponent:@".codex/skills"], @"Codex", @"/", 1, seen, items);
        IMScanSkillDirectory([home stringByAppendingPathComponent:@".claude/skills"], @"Claude", @"/", 1, seen, items);
        IMScanSkillDirectory([home stringByAppendingPathComponent:@".gemini/config/skills"], @"技能", @"/", 1, seen, items);
    }
    return items;
}

NSArray<InputMirrorSkillItem *> *InputMirrorLoadSkillsForApp(NSString *bundleID,
                                                             NSString *appName,
                                                             NSString *homeDirOverride) {
    return InputMirrorLoadSkillsForAppInWorkspace(bundleID, appName, nil, homeDirOverride);
}

InputMirrorSkillItem *IMAddMentionItemEx(NSString *name,
                                                NSString *displayTitle,
                                                NSString *displayDetail,
                                                NSString *summary,
                                                NSString *sourceLabel,
                                                NSString *categoryKey,
                                                NSString *symbolName,
                                                InputMirrorItemKind kind,
                                                NSMutableDictionary<NSString *, InputMirrorSkillItem *> *seen,
                                                NSMutableArray<InputMirrorSkillItem *> *outItems) {
    if (!name.length) return nil;
    NSString *key = name.lowercaseString;
    if (seen[key]) return seen[key];
    InputMirrorSkillItem *item = [[InputMirrorSkillItem alloc] init];
    item.name = name;
    item.displayTitle = displayTitle.length ? displayTitle : [@"@" stringByAppendingString:name];
    item.displayDetail = displayDetail ?: @"";
    item.summary = summary ?: @"";
    item.insertPrefix = @"@";
    item.sourceLabel = sourceLabel ?: @"引用";
    item.categoryKey = categoryKey ?: @"context";
    item.symbolName = symbolName ?: @"at";
    item.itemKind = kind;
    seen[key] = item;
    [outItems addObject:item];
    return item;
}

void IMAddMentionItem(NSString *name,
                             NSString *summary,
                             NSString *sourceLabel,
                             NSMutableDictionary<NSString *, InputMirrorSkillItem *> *seen,
                             NSMutableArray<InputMirrorSkillItem *> *outItems) {
    IMAddMentionItemEx(name, [@"@" stringByAppendingString:name], @"", summary, sourceLabel, @"context", @"sparkles.rectangle.stack", InputMirrorItemKindContext, seen, outItems);
}

NSSet<NSString *> *IMIgnoredWorkspaceDirs(void) {
    static NSSet<NSString *> *ignored = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        ignored = [NSSet setWithArray:@[
            @".git", @".hg", @".svn", @"node_modules", @"build", @"dist", @".build",
            @"deriveddata", @"__pycache__", @".venv", @"venv", @"target", @".next",
            @".nuxt", @"pods", @"backups", @"coverage", @".cache", @".turbo", @"vendor"
        ]];
    });
    return ignored;
}

BOOL IMShouldIgnoreRelativeFile(NSString *relPath, NSSet<NSString *> *ignoredDirs) {
    if (!relPath.length) return YES;
    NSString *lower = relPath.lowercaseString;
    if ([lower hasSuffix:@".ds_store"] || [lower hasSuffix:@".dmg"] || [lower hasSuffix:@".zip"] ||
        [lower hasSuffix:@".o"] || [lower hasSuffix:@".pyc"] || [lower hasSuffix:@".icns"] ||
        [lower hasSuffix:@".asar"]) {
        return YES;
    }
    NSArray<NSString *> *parts = [relPath componentsSeparatedByString:@"/"];
    for (NSUInteger i = 0; i < parts.count; i++) {
        NSString *comp = parts[i];
        if (!comp.length) continue;
        if ([comp hasPrefix:@"."] && ![comp isEqualToString:@".github"] && ![comp isEqualToString:@".gitignore"] && ![comp isEqualToString:@".env.example"]) {
            return YES;
        }
        if (i + 1 < parts.count && [ignoredDirs containsObject:comp.lowercaseString]) {
            return YES;
        }
    }
    return NO;
}

NSString *IMFileSymbolForExtension(NSString *ext) {
    NSString *e = ext.lowercaseString ?: @"";
    if ([e isEqualToString:@"m"] || [e isEqualToString:@"mm"] || [e isEqualToString:@"h"] ||
        [e isEqualToString:@"c"] || [e isEqualToString:@"cpp"] || [e isEqualToString:@"swift"] ||
        [e isEqualToString:@"py"] || [e isEqualToString:@"js"] || [e isEqualToString:@"ts"] ||
        [e isEqualToString:@"tsx"] || [e isEqualToString:@"jsx"] || [e isEqualToString:@"go"] ||
        [e isEqualToString:@"rs"] || [e isEqualToString:@"java"] || [e isEqualToString:@"sh"]) {
        return @"chevron.left.forwardslash.chevron.right";
    }
    if ([e isEqualToString:@"md"] || [e isEqualToString:@"txt"] || [e isEqualToString:@"rst"]) {
        return @"doc.text";
    }
    if ([e isEqualToString:@"json"] || [e isEqualToString:@"yaml"] || [e isEqualToString:@"yml"] ||
        [e isEqualToString:@"toml"] || [e isEqualToString:@"plist"]) {
        return @"gearshape";
    }
    return @"doc";
}

BOOL IMIsBroadNonWorkspaceDirectory(NSString *rawPath) {
    if (!rawPath.length) return YES;
    NSString *std = [[rawPath stringByExpandingTildeInPath] stringByStandardizingPath];
    if (!std.length || [std isEqualToString:@"/"] || [std isEqualToString:@"/Users"] ||
        [std isEqualToString:@"/tmp"] || [std isEqualToString:@"/private/tmp"] || [std isEqualToString:@"/var"]) {
        return YES;
    }
    NSString *home = [NSHomeDirectory() stringByStandardizingPath];
    if ([std isEqualToString:home]) return YES;
    for (NSString *sub in @[@"Documents", @"Desktop", @"Downloads", @"Library", @"Movies", @"Pictures", @"Music"]) {
        if ([std isEqualToString:[home stringByAppendingPathComponent:sub]]) return YES;
    }
    return NO;
}

NSArray<NSString *> *IMGitListWorkspaceFiles(NSString *workspaceRoot) {
    if (IMIsBroadNonWorkspaceDirectory(workspaceRoot)) return nil;
    NSFileManager *fm = [[NSFileManager alloc] init];
    if (![fm fileExistsAtPath:[workspaceRoot stringByAppendingPathComponent:@".git"]]) return nil;
    if (![fm isExecutableFileAtPath:@"/usr/bin/git"]) return nil;

    NSTask *task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/git"];
    task.arguments = @[@"--no-optional-locks", @"-C", workspaceRoot, @"ls-files", @"-co", @"--exclude-standard"];
    NSPipe *outPipe = [NSPipe pipe];
    task.standardOutput = outPipe;
    task.standardError = NSFileHandle.fileHandleWithNullDevice;

    NSError *err = nil;
    if (![task launchAndReturnError:&err]) return nil;

    __block NSData *data = nil;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    NSFileHandle *readHandle = outPipe.fileHandleForReading;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        @try {
            data = [readHandle readDataToEndOfFile];
        } @catch (__unused NSException *ex) {
            data = nil;
        }
        dispatch_semaphore_signal(sem);
    });

    long waitRes = dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)));
    if (waitRes != 0) {
        if (task.running) [task terminate];
        return nil;
    }
    [task waitUntilExit];
    if (task.terminationStatus != 0 || !data.length) return nil;

    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!text.length) return nil;
    return [text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet];
}

void IMScanWorkspaceMentions(NSString *workspaceRoot,
                                    NSMutableDictionary<NSString *, InputMirrorSkillItem *> *seen,
                                    NSMutableArray<InputMirrorSkillItem *> *outItems) {
    if (!workspaceRoot.length || IMIsBroadNonWorkspaceDirectory(workspaceRoot)) return;
    NSFileManager *fm = [[NSFileManager alloc] init];
    BOOL isDir = NO;
    if (![fm fileExistsAtPath:workspaceRoot isDirectory:&isDir] || !isDir) return;

    NSSet<NSString *> *ignoredDirs = IMIgnoredWorkspaceDirs();
    const NSUInteger kMaxFiles = 2400;
    NSMutableArray<InputMirrorSkillItem *> *fileItems = [NSMutableArray array];
    NSMutableArray<InputMirrorSkillItem *> *folderItems = [NSMutableArray array];
    NSMutableSet<NSString *> *seenFolders = [NSMutableSet set];

    NSArray<NSString *> *gitFiles = IMGitListWorkspaceFiles(workspaceRoot);
    NSUInteger statBudget = 120;

    if (gitFiles.count > 0) {
        for (NSString *rawRel in gitFiles) {
            if (fileItems.count >= kMaxFiles) break;
            if (!rawRel.length || IMShouldIgnoreRelativeFile(rawRel, ignoredDirs)) continue;
            NSString *absPath = [workspaceRoot stringByAppendingPathComponent:rawRel];

            // Collect top 2 directory levels as mentionable folders (just like Codex & Antigravity)
            NSArray<NSString *> *comps = [rawRel componentsSeparatedByString:@"/"];
            if (comps.count >= 2) {
                NSString *d1 = [comps[0] stringByAppendingString:@"/"];
                if (![seenFolders containsObject:d1.lowercaseString]) {
                    [seenFolders addObject:d1.lowercaseString];
                    InputMirrorSkillItem *fItem = [[InputMirrorSkillItem alloc] init];
                    fItem.name = d1;
                    fItem.displayTitle = d1;
                    fItem.displayDetail = @"工作区目录";
                    fItem.summary = [NSString stringWithFormat:@"引用目录 · %@", d1];
                    fItem.insertPrefix = @"@";
                    fItem.sourceLabel = @"目录";
                    fItem.categoryKey = @"files";
                    fItem.symbolName = @"folder";
                    fItem.filePath = [workspaceRoot stringByAppendingPathComponent:comps[0]];
                    fItem.itemKind = InputMirrorItemKindFolder;
                    [folderItems addObject:fItem];
                }
                if (comps.count >= 3 && folderItems.count < 60) {
                    NSString *d2 = [NSString stringWithFormat:@"%@/%@/", comps[0], comps[1]];
                    if (![seenFolders containsObject:d2.lowercaseString]) {
                        [seenFolders addObject:d2.lowercaseString];
                        InputMirrorSkillItem *fItem2 = [[InputMirrorSkillItem alloc] init];
                        fItem2.name = d2;
                        fItem2.displayTitle = [comps[1] stringByAppendingString:@"/"];
                        fItem2.displayDetail = [comps[0] stringByAppendingString:@"/"];
                        fItem2.summary = [NSString stringWithFormat:@"引用子目录 · %@", d2];
                        fItem2.insertPrefix = @"@";
                        fItem2.sourceLabel = @"目录";
                        fItem2.categoryKey = @"files";
                        fItem2.symbolName = @"folder";
                        fItem2.filePath = [[workspaceRoot stringByAppendingPathComponent:comps[0]] stringByAppendingPathComponent:comps[1]];
                        fItem2.itemKind = InputMirrorItemKindFolder;
                        [folderItems addObject:fItem2];
                    }
                }
            }

            NSString *baseName = rawRel.lastPathComponent ?: rawRel;
            NSString *parentRel = [rawRel stringByDeletingLastPathComponent];
            InputMirrorSkillItem *item = [[InputMirrorSkillItem alloc] init];
            item.name = rawRel;
            item.displayTitle = baseName;
            item.displayDetail = parentRel.length ? [parentRel stringByAppendingString:@"/"] : @"根目录";
            item.summary = parentRel.length ? [NSString stringWithFormat:@"%@/", parentRel] : @"工作区根目录文件";
            item.insertPrefix = @"@";
            item.sourceLabel = @"文件";
            item.categoryKey = @"files";
            item.symbolName = IMFileSymbolForExtension(baseName.pathExtension);
            item.filePath = absPath;
            item.itemKind = InputMirrorItemKindFile;
            if (statBudget > 0) {
                statBudget--;
                struct stat st;
                if (stat(absPath.fileSystemRepresentation, &st) == 0) {
                    item.recencyScore = (double)st.st_mtimespec.tv_sec + (double)st.st_mtimespec.tv_nsec * 1e-9;
                }
            }
            [fileItems addObject:item];
        }
    } else {
        const NSUInteger kMaxDepth = 5;
        NSMutableArray<NSDictionary *> *queue = [NSMutableArray arrayWithObject:@{
            @"abs": workspaceRoot,
            @"rel": @"",
            @"depth": @(0)
        }];
        NSUInteger cursor = 0;
        while (cursor < queue.count && (fileItems.count + folderItems.count) < kMaxFiles) {
            NSDictionary *node = queue[cursor++];
            NSString *absDir = node[@"abs"];
            NSString *relDir = node[@"rel"];
            NSUInteger depth = [node[@"depth"] unsignedIntegerValue];

            NSArray<NSString *> *entries = [fm contentsOfDirectoryAtPath:absDir error:nil];
            if (!entries.count) continue;
            entries = [entries sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];

            for (NSString *entry in entries) {
                if ((fileItems.count + folderItems.count) >= kMaxFiles) break;
                if ([entry hasPrefix:@"."]) continue;
                NSString *lower = entry.lowercaseString;
                NSString *fullPath = [absDir stringByAppendingPathComponent:entry];
                BOOL entryIsDir = NO;
                if (![fm fileExistsAtPath:fullPath isDirectory:&entryIsDir]) continue;
                if (entryIsDir && [ignoredDirs containsObject:lower]) continue;
                if (!entryIsDir && ([lower isEqualToString:@".ds_store"] || [lower hasSuffix:@".dmg"] || [lower hasSuffix:@".zip"])) continue;

                NSString *relPath = relDir.length ? [relDir stringByAppendingPathComponent:entry] : entry;
                if (entryIsDir) {
                    if (depth <= 1) {
                        NSString *dirName = [relPath stringByAppendingString:@"/"];
                        InputMirrorSkillItem *fItem = [[InputMirrorSkillItem alloc] init];
                        fItem.name = dirName;
                        fItem.displayTitle = [entry stringByAppendingString:@"/"];
                        fItem.displayDetail = relDir.length ? [relDir stringByAppendingString:@"/"] : @"工作区目录";
                        fItem.summary = [NSString stringWithFormat:@"引用目录 · %@", dirName];
                        fItem.insertPrefix = @"@";
                        fItem.sourceLabel = @"目录";
                        fItem.categoryKey = @"files";
                        fItem.symbolName = @"folder";
                        fItem.filePath = fullPath;
                        fItem.itemKind = InputMirrorItemKindFolder;
                        [folderItems addObject:fItem];
                    }
                    if (depth < kMaxDepth) {
                        [queue addObject:@{ @"abs": fullPath, @"rel": relPath, @"depth": @(depth + 1) }];
                    }
                } else {
                    InputMirrorSkillItem *item = [[InputMirrorSkillItem alloc] init];
                    item.name = relPath;
                    item.displayTitle = entry;
                    item.displayDetail = relDir.length ? [relDir stringByAppendingString:@"/"] : @"根目录";
                    item.summary = relDir.length ? [NSString stringWithFormat:@"%@/", relDir] : @"工作区根目录文件";
                    item.insertPrefix = @"@";
                    item.sourceLabel = @"文件";
                    item.categoryKey = @"files";
                    item.symbolName = IMFileSymbolForExtension(entry.pathExtension);
                    item.filePath = fullPath;
                    item.itemKind = InputMirrorItemKindFile;
                    if (statBudget > 0) {
                        statBudget--;
                        struct stat st;
                        if (stat(fullPath.fileSystemRepresentation, &st) == 0) {
                            item.recencyScore = (double)st.st_mtimespec.tv_sec + (double)st.st_mtimespec.tv_nsec * 1e-9;
                        }
                    }
                    [fileItems addObject:item];
                }
            }
        }
    }

    // Sort files by recent modification time descending so empty '@' immediately surfaces active files (just like Codex & Antigravity)
    [fileItems sortUsingComparator:^NSComparisonResult(InputMirrorSkillItem *a, InputMirrorSkillItem *b) {
        if (a.recencyScore > b.recencyScore) return NSOrderedAscending;
        if (a.recencyScore < b.recencyScore) return NSOrderedDescending;
        return [a.name localizedCaseInsensitiveCompare:b.name];
    }];

    for (InputMirrorSkillItem *fi in fileItems) {
        NSString *k = fi.name.lowercaseString;
        if (k.length && !seen[k]) {
            seen[k] = fi;
            [outItems addObject:fi];
        }
    }
    for (InputMirrorSkillItem *di in folderItems) {
        NSString *k = di.name.lowercaseString;
        if (k.length && !seen[k]) {
            seen[k] = di;
            [outItems addObject:di];
        }
    }
}

NSString *IMExistingDirectoryPathFromURIOrPath(NSString *raw) {
    if (!raw.length) return nil;
    NSString *candidate = raw;
    if ([raw hasPrefix:@"file://"]) {
        NSURL *url = [NSURL URLWithString:raw];
        if (url && url.isFileURL && url.path.length) {
            candidate = url.path;
        }
    }
    candidate = [candidate stringByExpandingTildeInPath];
    BOOL isDir = NO;
    if ([NSFileManager.defaultManager fileExistsAtPath:candidate isDirectory:&isDir] && isDir) {
        return candidate;
    }
    return nil;
}

NSString *IMQuerySingleSQLiteText(NSString *dbPath, const char *sql) {
    if (!dbPath.length || ![NSFileManager.defaultManager fileExistsAtPath:dbPath]) return nil;
    sqlite3 *db = NULL;
    if (sqlite3_open_v2(dbPath.fileSystemRepresentation, &db, SQLITE_OPEN_READONLY, NULL) != SQLITE_OK || !db) {
        if (db) sqlite3_close(db);
        return nil;
    }
    sqlite3_busy_timeout(db, 80);
    sqlite3_stmt *stmt = NULL;
    NSString *result = nil;
    if (sqlite3_prepare_v2(db, sql, -1, &stmt, NULL) == SQLITE_OK && stmt) {
        if (sqlite3_step(stmt) == SQLITE_ROW) {
            const unsigned char *txt = sqlite3_column_text(stmt, 0);
            if (txt) result = [NSString stringWithUTF8String:(const char *)txt];
        }
        sqlite3_finalize(stmt);
    }
    sqlite3_close(db);
    return result;
}

NSString *IMResolveVSCodeStorageWorkspace(NSString *home, NSArray<NSString *> *appSupportNames) {
    NSString *appSupport = [home stringByAppendingPathComponent:@"Library/Application Support"];
    for (NSString *appDir in appSupportNames) {
        NSString *storagePath = [[appSupport stringByAppendingPathComponent:appDir]
                                 stringByAppendingPathComponent:@"User/globalStorage/storage.json"];
        NSData *data = [NSData dataWithContentsOfFile:storagePath];
        if (!data.length) continue;
        id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if (![obj isKindOfClass:NSDictionary.class]) continue;
        NSDictionary *winState = [obj[@"windowsState"] isKindOfClass:NSDictionary.class] ? obj[@"windowsState"] : nil;
        if (!winState) continue;

        NSMutableArray<NSDictionary *> *candidates = [NSMutableArray array];
        if ([winState[@"lastActiveWindow"] isKindOfClass:NSDictionary.class]) {
            [candidates addObject:winState[@"lastActiveWindow"]];
        }
        if ([winState[@"openedWindows"] isKindOfClass:NSArray.class]) {
            for (id w in (NSArray *)winState[@"openedWindows"]) {
                if ([w isKindOfClass:NSDictionary.class]) [candidates addObject:w];
            }
        }
        for (NSDictionary *win in candidates) {
            id folder = win[@"folder"];
            if ([folder isKindOfClass:NSString.class]) {
                NSString *dir = IMExistingDirectoryPathFromURIOrPath((NSString *)folder);
                if (dir.length) return dir;
            }
            id wsIdent = win[@"workspaceIdentifier"];
            if ([wsIdent isKindOfClass:NSDictionary.class]) {
                id configURI = ((NSDictionary *)wsIdent)[@"configURIPath"];
                if ([configURI isKindOfClass:NSString.class]) {
                    NSString *uriPath = IMExistingDirectoryPathFromURIOrPath([(NSString *)configURI stringByDeletingLastPathComponent]);
                    if (uriPath.length) return uriPath;
                }
            }
        }
    }
    return nil;
}

NSString *IMQueryBoundSQLiteText(NSString *dbPath, const char *sql, NSString *param1) {
    if (!dbPath.length || !param1.length || ![NSFileManager.defaultManager fileExistsAtPath:dbPath]) return nil;
    sqlite3 *db = NULL;
    if (sqlite3_open_v2(dbPath.fileSystemRepresentation, &db, SQLITE_OPEN_READONLY, NULL) != SQLITE_OK || !db) {
        if (db) sqlite3_close(db);
        return nil;
    }
    sqlite3_busy_timeout(db, 80);
    sqlite3_stmt *stmt = NULL;
    NSString *result = nil;
    if (sqlite3_prepare_v2(db, sql, -1, &stmt, NULL) == SQLITE_OK && stmt) {
        sqlite3_bind_text(stmt, 1, param1.UTF8String, -1, SQLITE_TRANSIENT);
        if (sqlite3_step(stmt) == SQLITE_ROW) {
            const unsigned char *txt = sqlite3_column_text(stmt, 0);
            if (txt) result = [NSString stringWithUTF8String:(const char *)txt];
        }
        sqlite3_finalize(stmt);
    }
    sqlite3_close(db);
    return result;
}

NSString *InputMirrorResolveWorkspaceRootForApp(NSString *bundleID,
                                                NSString *appName,
                                                NSString *homeDirOverride) {
    NSString *home = homeDirOverride.length ? homeDirOverride : NSHomeDirectory();
    NSString *family = IMSkillAppFamilyKey(bundleID, appName);

    if ([family isEqualToString:@"codex"]) {
        NSString *codexStateDB = [home stringByAppendingPathComponent:@".codex/.codex-global-state.sqlite"];
        NSString *codexDB = [home stringByAppendingPathComponent:@".codex/state_5.sqlite"];

        // 1. Live Codex SQLite global state (.codex-global-state.sqlite -> selected-project -> local-projects or state_5.project_roots)
        NSString *selJson = IMQuerySingleSQLiteText(codexStateDB, "SELECT value FROM settings WHERE scope = 'global' AND key LIKE 'electron-owner-value:selected-project:%' LIMIT 1;");
        if (selJson.length) {
            id selObj = [NSJSONSerialization JSONObjectWithData:[selJson dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
            if ([selObj isKindOfClass:NSDictionary.class]) {
                NSString *projId = [((NSDictionary *)selObj)[@"projectId"] isKindOfClass:NSString.class] ? ((NSDictionary *)selObj)[@"projectId"] : nil;
                if (projId.length) {
                    NSString *lpJson = IMQuerySingleSQLiteText(codexStateDB, "SELECT value FROM settings WHERE scope = 'global' AND key = 'local-projects' LIMIT 1;");
                    if (lpJson.length) {
                        id lpObj = [NSJSONSerialization JSONObjectWithData:[lpJson dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
                        NSDictionary *proj = ([lpObj isKindOfClass:NSDictionary.class] && [((NSDictionary *)lpObj)[projId] isKindOfClass:NSDictionary.class]) ? ((NSDictionary *)lpObj)[projId] : nil;
                        NSArray *roots = [proj[@"rootPaths"] isKindOfClass:NSArray.class] ? proj[@"rootPaths"] : nil;
                        for (id r in roots) {
                            if ([r isKindOfClass:NSString.class]) {
                                NSString *dir = IMExistingDirectoryPathFromURIOrPath((NSString *)r);
                                if (dir.length) return dir;
                            }
                        }
                    }
                    NSString *projRoot = IMQueryBoundSQLiteText(codexDB, "SELECT path FROM project_roots WHERE project_id = ? ORDER BY position ASC LIMIT 1;", projId);
                    NSString *resolvedRoot = IMExistingDirectoryPathFromURIOrPath(projRoot);
                    if (resolvedRoot.length) return resolvedRoot;
                }
            }
        }
        NSString *activeRootsJson = IMQuerySingleSQLiteText(codexStateDB, "SELECT value FROM settings WHERE scope = 'global' AND key LIKE 'electron-owner-value:active-workspace-roots:%' LIMIT 1;");
        if (activeRootsJson.length) {
            id rootsObj = [NSJSONSerialization JSONObjectWithData:[activeRootsJson dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
            if ([rootsObj isKindOfClass:NSArray.class]) {
                for (id r in (NSArray *)rootsObj) {
                    if ([r isKindOfClass:NSString.class]) {
                        NSString *dir = IMExistingDirectoryPathFromURIOrPath((NSString *)r);
                        if (dir.length) return dir;
                    }
                }
            }
        }

        // 2. Legacy JSON state (.codex-global-state.json)
        NSString *statePath = [home stringByAppendingPathComponent:@".codex/.codex-global-state.json"];
        NSData *data = [NSData dataWithContentsOfFile:statePath];
        if (data.length) {
            id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if ([obj isKindOfClass:NSDictionary.class]) {
                NSDictionary *dict = (NSDictionary *)obj;
                NSDictionary *localProjects = [dict[@"local-projects"] isKindOfClass:NSDictionary.class] ? dict[@"local-projects"] : nil;
                for (NSString *k in dict) {
                    if ([k hasPrefix:@"electron-owner-value:selected-project:"]) {
                        id sel = dict[k];
                        if ([sel isKindOfClass:NSDictionary.class]) {
                            NSString *projId = [sel[@"projectId"] isKindOfClass:NSString.class] ? sel[@"projectId"] : nil;
                            NSDictionary *proj = (projId.length && [localProjects[projId] isKindOfClass:NSDictionary.class]) ? localProjects[projId] : nil;
                            NSArray *roots = [proj[@"rootPaths"] isKindOfClass:NSArray.class] ? proj[@"rootPaths"] : nil;
                            for (id r in roots) {
                                if ([r isKindOfClass:NSString.class]) {
                                    NSString *dir = IMExistingDirectoryPathFromURIOrPath((NSString *)r);
                                    if (dir.length) return dir;
                                }
                            }
                        }
                    }
                }
                for (NSString *k in dict) {
                    if ([k hasPrefix:@"electron-owner-value:active-workspace-roots:"]) {
                        id roots = dict[k];
                        if ([roots isKindOfClass:NSArray.class]) {
                            for (id r in (NSArray *)roots) {
                                if ([r isKindOfClass:NSString.class]) {
                                    NSString *dir = IMExistingDirectoryPathFromURIOrPath((NSString *)r);
                                    if (dir.length) return dir;
                                }
                            }
                        }
                    }
                }
            }
        }
        // 3. Fallback: most recently updated thread cwd in ~/.codex/state_5.sqlite
        NSString *cwd = IMQuerySingleSQLiteText(codexDB, "SELECT cwd FROM threads WHERE cwd IS NOT NULL AND cwd != '' ORDER BY updated_at DESC LIMIT 1;");
        NSString *dir = IMExistingDirectoryPathFromURIOrPath(cwd);
        if (dir.length) return dir;
    } else if ([family isEqualToString:@"antigravity"]) {
        NSString *agDB = [home stringByAppendingPathComponent:@".gemini/antigravity/conversation_summaries.db"];
        NSString *urisJson = IMQuerySingleSQLiteText(agDB, "SELECT workspace_uris FROM conversation_summaries WHERE workspace_uris IS NOT NULL AND workspace_uris != '' AND workspace_uris != '[]' ORDER BY last_modified_time DESC LIMIT 1;");
        if (urisJson.length) {
            id arr = [NSJSONSerialization JSONObjectWithData:[urisJson dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
            if ([arr isKindOfClass:NSArray.class]) {
                for (id uri in (NSArray *)arr) {
                    if ([uri isKindOfClass:NSString.class]) {
                        NSString *dir = IMExistingDirectoryPathFromURIOrPath((NSString *)uri);
                        if (dir.length) return dir;
                    }
                }
            }
        }
    } else if ([family isEqualToString:@"cursor"]) {
        return IMResolveVSCodeStorageWorkspace(home, @[@"Cursor"]);
    } else if ([family isEqualToString:@"vscode"]) {
        return IMResolveVSCodeStorageWorkspace(home, @[@"Code", @"Code - Insiders"]);
    } else if ([family isEqualToString:@"windsurf"]) {
        return IMResolveVSCodeStorageWorkspace(home, @[@"Windsurf"]);
    } else if ([family isEqualToString:@"trae"]) {
        return IMResolveVSCodeStorageWorkspace(home, @[@"Trae CN", @"Trae"]);
    } else if ([family isEqualToString:@"codebuddy"]) {
        return IMResolveVSCodeStorageWorkspace(home, @[@"CodeBuddy CN", @"CodeBuddy"]);
    } else if ([family isEqualToString:@"qoder"]) {
        return IMResolveVSCodeStorageWorkspace(home, @[@"Qoder CN", @"Qoder"]);
    }
    return nil;
}

NSString *IMSnapshotProviderForFamily(NSString *family) {
    if ([family isEqualToString:@"vscode"]) return @"copilot";
    if ([family isEqualToString:@"chatgpt"] || [family isEqualToString:@"generic"]) return nil;
    return family;
}

NSString *IMCleanConversationTitle(NSString *raw) {
    if (!raw.length) return @"";
    NSArray<NSString *> *parts = [raw componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSMutableArray<NSString *> *nonEmpty = [NSMutableArray array];
    for (NSString *p in parts) {
        if (p.length) [nonEmpty addObject:p];
    }
    NSString *joined = [nonEmpty componentsJoinedByString:@" "];
    if (joined.length > 48) {
        joined = [joined substringToIndex:48];
    }
    return joined;
}

NSString *IMNativeMentionQueryToken(NSString *rawTitle) {
    NSString *clean = IMCleanConversationTitle(rawTitle);
    if (!clean.length) return @"";
    if (![clean containsString:@" "]) {
        return (clean.length > 24) ? [clean substringToIndex:24] : clean;
    }
    NSArray<NSString *> *parts = [clean componentsSeparatedByString:@" "];
    NSString *best = @"";
    for (NSString *part in parts) {
        if (part.length > best.length) best = part;
    }
    if (!best.length) best = clean;
    return (best.length > 24) ? [best substringToIndex:24] : best;
}

void IMLoadAntigravityDBConversations(NSString *home,
                                             NSUInteger maxCount,
                                             NSMutableDictionary<NSString *, InputMirrorSkillItem *> *seen,
                                             NSMutableArray<InputMirrorSkillItem *> *items) {
    NSString *dbPath = [home stringByAppendingPathComponent:@".gemini/antigravity/conversation_summaries.db"];
    const char *sql = "SELECT title, workspace_uris FROM conversation_summaries WHERE title IS NOT NULL AND title != '' AND (parent_conversation_id IS NULL OR parent_conversation_id = '') ORDER BY last_modified_time DESC LIMIT 35;";
    sqlite3 *db = NULL;
    if (![NSFileManager.defaultManager fileExistsAtPath:dbPath] ||
        sqlite3_open_v2(dbPath.fileSystemRepresentation, &db, SQLITE_OPEN_READONLY, NULL) != SQLITE_OK || !db) {
        if (db) sqlite3_close(db);
        return;
    }
    sqlite3_busy_timeout(db, 80);
    sqlite3_stmt *stmt = NULL;
    if (sqlite3_prepare_v2(db, sql, -1, &stmt, NULL) == SQLITE_OK && stmt) {
        while (sqlite3_step(stmt) == SQLITE_ROW && items.count < maxCount) {
            const unsigned char *txt = sqlite3_column_text(stmt, 0);
            if (!txt) continue;
            NSString *title = IMCleanConversationTitle([NSString stringWithUTF8String:(const char *)txt]);
            if (title.length < 2) continue;
            NSString *dedupKey = title.lowercaseString;
            if (seen[dedupKey]) continue;

            NSString *project = @"";
            const unsigned char *uriTxt = sqlite3_column_text(stmt, 1);
            if (uriTxt) {
                NSString *uriJson = [NSString stringWithUTF8String:(const char *)uriTxt];
                if (uriJson.length > 2) {
                    id arr = [NSJSONSerialization JSONObjectWithData:[uriJson dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
                    if ([arr isKindOfClass:NSArray.class] && [(NSArray *)arr count] > 0) {
                        id first = [(NSArray *)arr firstObject];
                        if ([first isKindOfClass:NSString.class]) {
                            NSURL *u = [NSURL URLWithString:(NSString *)first];
                            NSString *p = (u && u.isFileURL) ? u.path : (NSString *)first;
                            if (p.length) project = p.lastPathComponent ?: @"";
                        }
                    }
                }
            }
            InputMirrorSkillItem *item = [[InputMirrorSkillItem alloc] init];
            item.name = title;
            item.displayTitle = title;
            item.displayDetail = project ?: @"";
            item.summary = project.length
                ? [NSString stringWithFormat:@"历史对话 · %@ · 回车在原应用绑定", project]
                : @"历史对话 · 回车在原应用绑定";
            item.insertPrefix = @"@";
            item.sourceLabel = @"对话";
            item.categoryKey = @"chats";
            item.symbolName = @"bubble.left.and.bubble.right";
            item.itemKind = InputMirrorItemKindConversation;
            item.requiresNativeHandoff = YES;
            seen[dedupKey] = item;
            [items addObject:item];
        }
        sqlite3_finalize(stmt);
    }
    sqlite3_close(db);
}

void IMLoadCodexDBConversations(NSString *home,
                                       NSUInteger maxCount,
                                       NSMutableDictionary<NSString *, InputMirrorSkillItem *> *seen,
                                       NSMutableArray<InputMirrorSkillItem *> *items) {
    NSString *dbPath = [home stringByAppendingPathComponent:@".codex/state_5.sqlite"];
    const char *sql = "SELECT COALESCE(NULLIF(name,''), title), cwd FROM threads WHERE archived = 0 AND COALESCE(NULLIF(name,''), title) != '' ORDER BY updated_at DESC LIMIT 35;";
    sqlite3 *db = NULL;
    if (![NSFileManager.defaultManager fileExistsAtPath:dbPath] ||
        sqlite3_open_v2(dbPath.fileSystemRepresentation, &db, SQLITE_OPEN_READONLY, NULL) != SQLITE_OK || !db) {
        if (db) sqlite3_close(db);
        return;
    }
    sqlite3_busy_timeout(db, 80);
    sqlite3_stmt *stmt = NULL;
    if (sqlite3_prepare_v2(db, sql, -1, &stmt, NULL) == SQLITE_OK && stmt) {
        while (sqlite3_step(stmt) == SQLITE_ROW && items.count < maxCount) {
            const unsigned char *txt = sqlite3_column_text(stmt, 0);
            if (!txt) continue;
            NSString *title = IMCleanConversationTitle([NSString stringWithUTF8String:(const char *)txt]);
            if (title.length < 2) continue;
            NSString *dedupKey = title.lowercaseString;
            if (seen[dedupKey]) continue;

            NSString *project = @"";
            const unsigned char *cwdTxt = sqlite3_column_text(stmt, 1);
            if (cwdTxt) {
                NSString *cwd = [NSString stringWithUTF8String:(const char *)cwdTxt];
                if (cwd.length) project = cwd.lastPathComponent ?: @"";
            }
            InputMirrorSkillItem *item = [[InputMirrorSkillItem alloc] init];
            item.name = title;
            item.displayTitle = title;
            item.displayDetail = project ?: @"";
            item.summary = project.length
                ? [NSString stringWithFormat:@"Codex 对话 · %@ · 回车在原应用绑定", project]
                : @"Codex 历史对话 · 回车在原应用绑定";
            item.insertPrefix = @"@";
            item.sourceLabel = @"对话";
            item.categoryKey = @"chats";
            item.symbolName = @"bubble.left.and.bubble.right";
            item.itemKind = InputMirrorItemKindConversation;
            item.requiresNativeHandoff = YES;
            seen[dedupKey] = item;
            [items addObject:item];
        }
        sqlite3_finalize(stmt);
    }
    sqlite3_close(db);
}

NSArray<InputMirrorSkillItem *> *IMLoadConversationMentions(NSString *bundleID,
                                                                           NSString *appName,
                                                                           NSString *homeDirOverride, NSString *dataDirectory) {
    NSString *home = homeDirOverride.length ? homeDirOverride : NSHomeDirectory();
    NSString *family = IMSkillAppFamilyKey(bundleID, appName);
    NSString *targetProvider = IMSnapshotProviderForFamily(family);
    NSMutableDictionary<NSString *, InputMirrorSkillItem *> *seen = [NSMutableDictionary dictionary];
    NSMutableArray<InputMirrorSkillItem *> *items = [NSMutableArray array];
    const NSUInteger kMaxConversations = 25;

    // Prefer native conversation/thread databases FIRST for Antigravity & Codex
    // (snapshot.json stores raw first-turn prompts which do not match native @ chat search titles).
    if ([family isEqualToString:@"antigravity"]) {
        IMLoadAntigravityDBConversations(home, kMaxConversations, seen, items);
        if (items.count > 0) return items;
    } else if ([family isEqualToString:@"codex"]) {
        IMLoadCodexDBConversations(home, kMaxConversations, seen, items);
        if (items.count > 0) return items;
    }

    NSString *directory = dataDirectory.length ? dataDirectory : (NSProcessInfo.processInfo.environment[@"TASK_PANEL_DATA_DIR"] ?: [home stringByAppendingPathComponent:@".codex/task-manager"]);
    NSString *snapPath = [directory stringByAppendingPathComponent:@"snapshot.json"];
    NSData *data = [NSData dataWithContentsOfFile:snapPath];
    if (data.length) {
        id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if ([obj isKindOfClass:NSDictionary.class]) {
            NSMutableArray<NSDictionary *> *records = [NSMutableArray array];
            for (NSString *key in @[@"tasks", @"history"]) {
                id arr = ((NSDictionary *)obj)[key];
                if (![arr isKindOfClass:NSArray.class]) continue;
                for (id entry in (NSArray *)arr) {
                    if (![entry isKindOfClass:NSDictionary.class]) continue;
                    NSDictionary *rec = (NSDictionary *)entry;
                    if (targetProvider.length) {
                        NSString *prov = [rec[@"provider"] isKindOfClass:NSString.class] ? [rec[@"provider"] lowercaseString] : @"";
                        if (![prov isEqualToString:targetProvider]) continue;
                    }
                    [records addObject:rec];
                }
            }
            [records sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
                double ta = [a[@"updated"] isKindOfClass:NSNumber.class] ? [a[@"updated"] doubleValue] : 0.0;
                double tb = [b[@"updated"] isKindOfClass:NSNumber.class] ? [b[@"updated"] doubleValue] : 0.0;
                if (ta > tb) return NSOrderedAscending;
                if (ta < tb) return NSOrderedDescending;
                return NSOrderedSame;
            }];
            for (NSDictionary *rec in records) {
                if (items.count >= kMaxConversations) break;
                NSString *rawTitle = [rec[@"title"] isKindOfClass:NSString.class] ? rec[@"title"] : @"";
                NSString *title = IMCleanConversationTitle(rawTitle);
                if (title.length < 2) continue;
                NSString *dedupKey = title.lowercaseString;
                if (seen[dedupKey]) continue;
                NSString *project = [rec[@"project"] isKindOfClass:NSString.class] ? rec[@"project"] : @"";
                InputMirrorSkillItem *item = [[InputMirrorSkillItem alloc] init];
                item.name = title;
                item.displayTitle = title;
                item.displayDetail = project ?: @"";
                item.summary = project.length
                    ? [NSString stringWithFormat:@"对话 · %@ · 回车在原应用绑定", project]
                    : @"历史对话 · 回车在原应用绑定";
                item.insertPrefix = @"@";
                item.sourceLabel = @"对话";
                item.categoryKey = @"chats";
                item.symbolName = @"bubble.left.and.bubble.right";
                item.itemKind = InputMirrorItemKindConversation;
                item.requiresNativeHandoff = YES;
                seen[dedupKey] = item;
                [items addObject:item];
            }
        }
    }
    return items;
}

NSArray<InputMirrorSkillItem *> *InputMirrorLoadExtraMentionsForApp(NSString *bundleID,
                                                                    NSString *appName,
                                                                    NSString *workspaceRoot,
                                                                    NSString *homeDirOverride) {
    NSString *home = homeDirOverride.length ? homeDirOverride : NSHomeDirectory();
    NSString *family = IMSkillAppFamilyKey(bundleID, appName);
    NSMutableDictionary<NSString *, InputMirrorSkillItem *> *seen = [NSMutableDictionary dictionary];
    NSMutableArray<InputMirrorSkillItem *> *items = [NSMutableArray array];
    NSFileManager *fm = [[NSFileManager alloc] init];

    if ([family isEqualToString:@"codex"]) {
        // 1. Parse MCP servers & enabled plugins from ~/.codex/config.toml
        NSString *tomlPath = [home stringByAppendingPathComponent:@".codex/config.toml"];
        NSString *toml = [NSString stringWithContentsOfFile:tomlPath encoding:NSUTF8StringEncoding error:nil];
        if (toml.length > 0) {
            NSRegularExpression *mcpRe = IMRegex(@"^\\[mcp_servers\\.\"?([A-Za-z0-9_.-]+)\"?\\]$");
            NSRegularExpression *plugRe = IMRegex(@"^\\[plugins\\.\"([A-Za-z0-9_.-]+)@([^\"]+)\"\\]$");
            for (NSString *rawLine in [toml componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
                NSString *line = [rawLine stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
                if (!line.length || [line characterAtIndex:0] != '[') continue;
                NSTextCheckingResult *mm = [mcpRe firstMatchInString:line options:0 range:NSMakeRange(0, line.length)];
                if (mm) {
                    NSString *srv = [line substringWithRange:[mm rangeAtIndex:1]];
                    InputMirrorSkillItem *it = IMAddMentionItemEx(srv, [@"@" stringByAppendingString:srv], @"MCP 服务", [NSString stringWithFormat:@"引用 MCP 服务 · %@（回车打开原生资源选择）", srv], @"MCP", @"mcp", @"server.rack", InputMirrorItemKindMCP, seen, items);
                    it.requiresNativeHandoff = YES;
                    continue;
                }
                NSTextCheckingResult *pm = [plugRe firstMatchInString:line options:0 range:NSMakeRange(0, line.length)];
                if (pm) {
                    NSString *plugName = [line substringWithRange:[pm rangeAtIndex:1]];
                    NSString *mkt = [line substringWithRange:[pm rangeAtIndex:2]];
                    if ([plugName isEqualToString:@"codex-app-tools"] || [plugName isEqualToString:@"unified-computer-use"]) continue;
                    InputMirrorSkillItem *it = IMAddMentionItemEx(plugName, [@"@" stringByAppendingString:plugName], mkt, [NSString stringWithFormat:@"Codex 插件能力 · %@", plugName], @"插件", @"mcp", @"puzzlepiece.extension", InputMirrorItemKindMCP, seen, items);
                    it.requiresNativeHandoff = YES;
                }
            }
        }
        // 2. Recent named subagents from state_5.sqlite
        NSString *dbPath = [home stringByAppendingPathComponent:@".codex/state_5.sqlite"];
        sqlite3 *db = NULL;
        if ([fm fileExistsAtPath:dbPath] && sqlite3_open_v2(dbPath.fileSystemRepresentation, &db, SQLITE_OPEN_READONLY, NULL) == SQLITE_OK && db) {
            sqlite3_busy_timeout(db, 60);
            sqlite3_stmt *stmt = NULL;
            const char *sql = "SELECT DISTINCT agent_nickname, COALESCE(agent_role, '') FROM threads WHERE agent_nickname IS NOT NULL AND agent_nickname != '' ORDER BY updated_at DESC LIMIT 10;";
            if (sqlite3_prepare_v2(db, sql, -1, &stmt, NULL) == SQLITE_OK && stmt) {
                while (sqlite3_step(stmt) == SQLITE_ROW) {
                    const unsigned char *nickTxt = sqlite3_column_text(stmt, 0);
                    if (!nickTxt) continue;
                    NSString *nick = [NSString stringWithUTF8String:(const char *)nickTxt];
                    const unsigned char *roleTxt = sqlite3_column_text(stmt, 1);
                    NSString *role = roleTxt ? [NSString stringWithUTF8String:(const char *)roleTxt] : @"";
                    InputMirrorSkillItem *it = IMAddMentionItemEx(nick, [@"@" stringByAppendingString:nick], role, role.length ? [NSString stringWithFormat:@"子代理 · %@", role] : @"Codex 子代理", @"智能体", @"mcp", @"cpu", InputMirrorItemKindAgent, seen, items);
                    it.requiresNativeHandoff = YES;
                }
                sqlite3_finalize(stmt);
            }
            sqlite3_close(db);
        }
    } else if ([family isEqualToString:@"antigravity"]) {
        // 1. MCP Servers from ~/.gemini/config/mcp_config.json
        NSString *mcpPath = [home stringByAppendingPathComponent:@".gemini/config/mcp_config.json"];
        NSData *mcpData = [NSData dataWithContentsOfFile:mcpPath];
        if (mcpData.length > 0) {
            id obj = [NSJSONSerialization JSONObjectWithData:mcpData options:0 error:nil];
            if ([obj isKindOfClass:NSDictionary.class]) {
                NSDictionary *servers = [((NSDictionary *)obj)[@"mcpServers"] isKindOfClass:NSDictionary.class] ? ((NSDictionary *)obj)[@"mcpServers"] : nil;
                for (NSString *srv in [servers.allKeys sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)]) {
                    InputMirrorSkillItem *it = IMAddMentionItemEx(srv, [@"@" stringByAppendingString:srv], @"MCP 服务", [NSString stringWithFormat:@"引用 MCP 服务工具与上下文 · %@", srv], @"MCP", @"mcp", @"server.rack", InputMirrorItemKindMCP, seen, items);
                    it.requiresNativeHandoff = YES;
                }
            }
        }
        // 2. Rules (Workspace & Global GEMINI.md / .agents/rules)
        if (workspaceRoot.length > 0) {
            for (NSString *ruleRel in @[@"GEMINI.md", @"AGENTS.md", @".cursorrules"]) {
                NSString *absRule = [workspaceRoot stringByAppendingPathComponent:ruleRel];
                if ([fm fileExistsAtPath:absRule]) {
                    IMAddMentionItemEx(ruleRel, ruleRel, @"项目规则", [NSString stringWithFormat:@"引用项目规则文件 · %@", ruleRel], @"规则", @"mcp", @"doc.badge.gearshape", InputMirrorItemKindRule, seen, items);
                }
            }
            for (NSString *rulesSub in @[@".agents/rules", @".agent/rules"]) {
                NSString *rDir = [workspaceRoot stringByAppendingPathComponent:rulesSub];
                for (NSString *entry in [fm contentsOfDirectoryAtPath:rDir error:nil]) {
                    if ([entry hasPrefix:@"."]) continue;
                    NSString *rel = [rulesSub stringByAppendingPathComponent:entry];
                    IMAddMentionItemEx(rel, entry, rulesSub, @"项目自定义规则", @"规则", @"mcp", @"doc.badge.gearshape", InputMirrorItemKindRule, seen, items);
                }
            }
        }
        if ([fm fileExistsAtPath:[home stringByAppendingPathComponent:@".gemini/GEMINI.md"]]) {
            InputMirrorSkillItem *gRule = IMAddMentionItemEx(@"GEMINI.md", @"GEMINI.md", @"全局规则", @"全局 Antigravity 规则 · ~/.gemini/GEMINI.md", @"规则", @"mcp", @"doc.badge.gearshape", InputMirrorItemKindRule, seen, items);
            gRule.requiresNativeHandoff = YES;
        }
        // 3. Terminal context handoff
        InputMirrorSkillItem *termItem = IMAddMentionItemEx(@"terminal", @"@terminal", @"终端会话", @"在 Antigravity 原生 @ 菜单中选择活跃终端会话上下文", @"终端", @"mcp", @"terminal", InputMirrorItemKindContext, seen, items);
        termItem.searchKeywords = @"terminal shell 终端 命令行";
        termItem.requiresNativeHandoff = YES;
    }
    return items;
}

NSArray<InputMirrorSkillItem *> *InputMirrorLoadMentionsForApp(NSString *bundleID,
                                                               NSString *appName,
                                                               NSString *workspaceRoot) {
    NSString *family = IMSkillAppFamilyKey(bundleID, appName);
    NSMutableDictionary<NSString *, InputMirrorSkillItem *> *seen = [NSMutableDictionary dictionary];
    NSMutableArray<InputMirrorSkillItem *> *items = [NSMutableArray array];

    if ([family isEqualToString:@"cursor"]) {
        IMAddMentionItem(@"Files", @"引用工作区文件", @"上下文", seen, items);
        IMAddMentionItem(@"Folders", @"引用目录结构与内容", @"上下文", seen, items);
        IMAddMentionItem(@"Code", @"引用函数、类或代码符号", @"上下文", seen, items);
        IMAddMentionItem(@"Codebase", @"检索整个代码库上下文", @"上下文", seen, items);
        IMAddMentionItem(@"Docs", @"引用已索引文档", @"上下文", seen, items);
        IMAddMentionItem(@"Git", @"引用 Git 提交与变更差异", @"上下文", seen, items);
        IMAddMentionItem(@"Web", @"联网搜索最新资料", @"上下文", seen, items);
        IMAddMentionItem(@"Rules", @"引用项目或全局规则", @"上下文", seen, items);
        IMAddMentionItem(@"Past Chats", @"引用历史对话上下文", @"上下文", seen, items);
    } else if ([family isEqualToString:@"vscode"]) {
        IMAddMentionItem(@"workspace", @"查询当前工作区代码与结构", @"参与者", seen, items);
        IMAddMentionItem(@"vscode", @"查询 VS Code 设置与命令", @"参与者", seen, items);
        IMAddMentionItem(@"terminal", @"引用终端命令与输出", @"参与者", seen, items);
        IMAddMentionItem(@"github", @"查询 GitHub 仓库、Issue 与 PR", @"参与者", seen, items);
    } else if ([family isEqualToString:@"windsurf"]) {
        IMAddMentionItem(@"codebase", @"检索整个代码库上下文", @"上下文", seen, items);
        IMAddMentionItem(@"web", @"联网搜索网页资料", @"上下文", seen, items);
        IMAddMentionItem(@"docs", @"引用技术文档", @"上下文", seen, items);
        IMAddMentionItem(@"diff", @"引用当前未提交变更差异", @"上下文", seen, items);
        IMAddMentionItem(@"terminal", @"引用终端输出内容", @"上下文", seen, items);
        IMAddMentionItem(@"mcp", @"引用 MCP 工具与资源", @"上下文", seen, items);
    } else if ([family isEqualToString:@"trae"]) {
        IMAddMentionItem(@"Builder", @"调用 Builder 智能体执行开发任务", @"智能体", seen, items);
        IMAddMentionItem(@"Chat", @"切换到通用问答对话模式", @"智能体", seen, items);
        IMAddMentionItem(@"Codebase", @"检索整个代码库上下文", @"上下文", seen, items);
        IMAddMentionItem(@"Web", @"联网搜索参考信息", @"上下文", seen, items);
    } else if ([family isEqualToString:@"codebuddy"]) {
        IMAddMentionItem(@"codebase", @"检索当前代码库上下文", @"上下文", seen, items);
        IMAddMentionItem(@"git", @"引用 Git 变更与提交记录", @"上下文", seen, items);
        IMAddMentionItem(@"terminal", @"引用终端命令输出", @"上下文", seen, items);
        IMAddMentionItem(@"docs", @"引用参考文档", @"上下文", seen, items);
    } else if ([family isEqualToString:@"qoder"]) {
        IMAddMentionItem(@"workspace", @"检索当前工作区上下文", @"上下文", seen, items);
        IMAddMentionItem(@"terminal", @"引用终端命令输出", @"上下文", seen, items);
        IMAddMentionItem(@"git", @"引用 Git 变更差异", @"上下文", seen, items);
    } else if ([family isEqualToString:@"opencode"]) {
        IMAddMentionItem(@"general", @"委派给通用子代理处理复杂任务", @"智能体", seen, items);
        IMAddMentionItem(@"explore", @"委派给代码探索子代理检索仓库", @"智能体", seen, items);
    }

    if (workspaceRoot.length > 0) {
        IMScanWorkspaceMentions(workspaceRoot, seen, items);
    }
    if ([family isEqualToString:@"antigravity"] || [family isEqualToString:@"codex"]) {
        for (InputMirrorSkillItem *extra in InputMirrorLoadExtraMentionsForApp(bundleID, appName, workspaceRoot, nil)) {
            NSString *k = extra.name.lowercaseString;
            if (k.length && !seen[k]) {
                seen[k] = extra;
                [items addObject:extra];
            }
        }
    }
    return items;
}

BOOL IMIsSubsequenceMatch(NSString *haystack, NSString *needle) {
    if (!needle.length) return YES;
    NSUInteger hLen = haystack.length;
    NSUInteger nLen = needle.length;
    if (nLen > hLen) return NO;
    NSUInteger ni = 0;
    for (NSUInteger hi = 0; hi < hLen && ni < nLen; hi++) {
        if ([haystack characterAtIndex:hi] == [needle characterAtIndex:ni]) {
            ni++;
        }
    }
    return ni == nLen;
}

NSString *IMIdentifierAcronym(NSString *raw) {
    if (!raw.length) return @"";
    NSMutableString *out = [NSMutableString string];
    BOOL prevBoundary = YES;
    for (NSUInteger i = 0; i < raw.length; i++) {
        unichar c = [raw characterAtIndex:i];
        if (c == '-' || c == '_' || c == '.' || c == '/' || c == ' ') {
            prevBoundary = YES;
            continue;
        }
        BOOL isUpper = (c >= 'A' && c <= 'Z');
        if (prevBoundary || isUpper) {
            unichar lower = isUpper ? (unichar)(c + 32) : c;
            [out appendFormat:@"%C", lower];
        }
        prevBoundary = NO;
    }
    return out;
}

NSInteger IMScoreSkillItemForQuery(InputMirrorSkillItem *item, NSString *q) {
    NSString *nameRaw = item.name ?: @"";
    NSString *nameLower = nameRaw.lowercaseString;
    NSString *trimmedSlash = [nameLower hasSuffix:@"/"] ? [nameLower substringToIndex:nameLower.length - 1] : nameLower;
    NSString *baseRaw = (nameRaw.lastPathComponent ?: nameRaw);
    NSString *baseLower = trimmedSlash.lastPathComponent ?: trimmedSlash;
    NSString *stemLower = [baseLower stringByDeletingPathExtension];
    NSString *titleRaw = item.displayTitle ?: @"";
    if ([titleRaw hasPrefix:@"@"] || [titleRaw hasPrefix:@"/"] || [titleRaw hasPrefix:@"$"]) {
        titleRaw = [titleRaw substringFromIndex:1];
    }
    NSString *titleLower = titleRaw.lowercaseString;
    NSString *detailLower = item.displayDetail.lowercaseString ?: @"";
    NSString *keywordsLower = item.searchKeywords.lowercaseString ?: @"";
    NSString *summaryLower = item.summary.lowercaseString ?: @"";

    NSInteger lengthPenalty = (NSInteger)MIN((NSUInteger)40, baseLower.length);
    NSInteger titlePenalty = (NSInteger)MIN((NSUInteger)36, titleLower.length);
    if ([baseLower isEqualToString:q] || [stemLower isEqualToString:q] || [trimmedSlash isEqualToString:q] ||
        (titleLower.length && [titleLower isEqualToString:q])) {
        return 1000 - MIN(lengthPenalty, titlePenalty > 0 ? titlePenalty : lengthPenalty);
    }
    if (titleLower.length && [titleLower hasPrefix:q]) {
        return 900 - titlePenalty;
    }
    if (baseLower.length && [baseLower hasPrefix:q]) {
        return 880 - lengthPenalty;
    }
    if ([trimmedSlash hasPrefix:q]) {
        return 840 - (NSInteger)MIN((NSUInteger)50, trimmedSlash.length);
    }
    if (titleLower.length && [titleLower containsString:q]) {
        return 760 - titlePenalty;
    }
    NSString *acronym = IMIdentifierAcronym([baseRaw stringByDeletingPathExtension]);
    if (acronym.length >= 2 && [acronym hasPrefix:q]) {
        return 740 - lengthPenalty;
    }
    if (baseLower.length && [baseLower containsString:q]) {
        return 620 - lengthPenalty;
    }
    if ([nameLower containsString:q]) {
        return 500 - (NSInteger)MIN((NSUInteger)60, nameLower.length);
    }
    if (q.length >= 2 && ((baseLower.length && IMIsSubsequenceMatch(baseLower, q)) ||
                          (titleLower.length && IMIsSubsequenceMatch(titleLower, q)))) {
        return 380 - lengthPenalty;
    }
    if (q.length >= 2 && IMIsSubsequenceMatch(nameLower, q)) {
        return 320 - (NSInteger)MIN((NSUInteger)60, nameLower.length);
    }
    if ((keywordsLower.length && [keywordsLower containsString:q]) ||
        (detailLower.length && [detailLower containsString:q])) {
        return 260;
    }
    if (summaryLower.length && [summaryLower containsString:q]) {
        return 200;
    }
    return 0;
}

NSArray<InputMirrorSkillItem *> *InputMirrorFilterSkills(NSArray<InputMirrorSkillItem *> *skills,
                                                         NSString *query) {
    if (!skills.count) return @[];
    NSString *q = [[query ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] lowercaseString];
    if (!q.length) return skills;

    NSMutableArray<NSDictionary *> *scored = [NSMutableArray arrayWithCapacity:skills.count];
    for (NSUInteger idx = 0; idx < skills.count; idx++) {
        InputMirrorSkillItem *item = skills[idx];
        NSInteger score = IMScoreSkillItemForQuery(item, q);
        if (score > 0) {
            [scored addObject:@{ @"item": item, @"score": @(score), @"idx": @(idx) }];
        }
    }
    [scored sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        NSInteger sa = [a[@"score"] integerValue];
        NSInteger sb = [b[@"score"] integerValue];
        if (sa != sb) return (sa > sb) ? NSOrderedAscending : NSOrderedDescending;
        InputMirrorSkillItem *ia = a[@"item"];
        InputMirrorSkillItem *ib = b[@"item"];
        if (ia.recencyScore != ib.recencyScore) {
            return (ia.recencyScore > ib.recencyScore) ? NSOrderedAscending : NSOrderedDescending;
        }
        return [a[@"idx"] compare:b[@"idx"]];
    }];

    NSMutableArray<InputMirrorSkillItem *> *result = [NSMutableArray arrayWithCapacity:scored.count];
    for (NSDictionary *entry in scored) {
        [result addObject:entry[@"item"]];
    }
    return result;
}


NSString *IMFindProjectRootFromPath(NSString *path) {
    if (!path.length) return nil;
    NSFileManager *fm = [[NSFileManager alloc] init];
    NSString *expanded = [path stringByExpandingTildeInPath];
    BOOL isDir = NO;
    if (![fm fileExistsAtPath:expanded isDirectory:&isDir]) return nil;
    NSString *dir = isDir ? expanded : [expanded stringByDeletingLastPathComponent];
    NSString *home = NSHomeDirectory();
    static NSArray<NSString *> *markers = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        markers = @[@".git", @"package.json", @"Cargo.toml", @"pyproject.toml", @"go.mod", @"Package.swift"];
    });
    NSString *cursor = dir;
    for (NSUInteger depth = 0; depth < 8; depth++) {
        if (!cursor.length || [cursor isEqualToString:@"/"] || [cursor isEqualToString:home]) break;
        for (NSString *marker in markers) {
            if ([fm fileExistsAtPath:[cursor stringByAppendingPathComponent:marker]]) {
                return cursor;
            }
        }
        NSString *parent = [cursor stringByDeletingLastPathComponent];
        if ([parent isEqualToString:cursor]) break;
        cursor = parent;
    }
    return IMIsBroadNonWorkspaceDirectory(dir) ? nil : dir;
}
NSString *IMResolveWorkspaceRootFromSnapshot(NSString *bundleID,
                                            NSString *appName,
                                            NSString *document,
                                            NSString *title) {
    // Snapshot parsing is safe on the candidate queue: only files and read-only SQLite are used.
    if ([document isKindOfClass:NSString.class] && document.length > 0) {
        NSURL *url = [NSURL URLWithString:document];
        NSString *path = (url && url.isFileURL) ? url.path : document;
        NSString *root = IMFindProjectRootFromPath(path);
        if (root.length) return root;
    }
    if ([title isKindOfClass:NSString.class] && title.length > 0) {
        NSArray<NSString *> *parts = [title componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"—–|"]];
        for (NSString *part in parts) {
            NSString *trimmed = [part stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if ([trimmed hasPrefix:@"/"] || [trimmed hasPrefix:@"~/"]) {
                NSString *root = IMFindProjectRootFromPath(trimmed);
                if (root.length) return root;
            }
        }
        NSString *family = IMSkillAppFamilyKey(bundleID, appName);
        if ([family isEqualToString:@"codex"]) {
            NSString *cleanWinTitle = [title stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (cleanWinTitle.length >= 2 &&
                ![cleanWinTitle.lowercaseString isEqualToString:@"codex"] &&
                ![cleanWinTitle.lowercaseString isEqualToString:@"chatgpt"]) {
                NSString *codexDB = [NSHomeDirectory() stringByAppendingPathComponent:@".codex/state_5.sqlite"];
                NSString *matchedCwd = IMQueryBoundSQLiteText(codexDB, "SELECT cwd FROM threads WHERE (name = ?1 OR title = ?1) AND cwd IS NOT NULL AND cwd != '' ORDER BY updated_at DESC LIMIT 1;", cleanWinTitle);
                NSString *dir = IMExistingDirectoryPathFromURIOrPath(matchedCwd);
                if (dir.length && !IMIsBroadNonWorkspaceDirectory(dir)) return dir;
            }
        }
    }
    NSString *fallback = InputMirrorResolveWorkspaceRootForApp(bundleID, appName, nil);
    return IMIsBroadNonWorkspaceDirectory(fallback) ? nil : fallback;
}

NSString *IMResolveActiveWorkspaceRootSync(NSString *bundleID,
                                          NSString *appName,
                                          pid_t pid,
                                          BOOL trustedAX) {
    NSString *document = nil;
    NSString *title = nil;
    // Legacy callers may still use this entry point; background calls must never perform AX IPC.
    if (pid > 0 && trustedAX && NSThread.isMainThread) {
        AXUIElementRef appElem = IMAxCreateApplication(pid, kMirrorAXPollTimeoutSeconds);
        if (appElem) {
            id winObj = IMAxCopyAttribute(appElem, kAXFocusedWindowAttribute) ?: IMAxCopyAttribute(appElem, kAXMainWindowAttribute);
            CFRelease(appElem);
            if (winObj) {
                AXUIElementRef win = (__bridge AXUIElementRef)winObj;
                AXUIElementSetMessagingTimeout(win, kMirrorAXPollTimeoutSeconds);
                id docObj = IMAxCopyAttribute(win, kAXDocumentAttribute);
                id titleObj = IMAxCopyAttribute(win, kAXTitleAttribute);
                if ([docObj isKindOfClass:NSString.class]) document = [docObj copy];
                if ([titleObj isKindOfClass:NSString.class]) title = [titleObj copy];
            }
        }
    }
    return IMResolveWorkspaceRootFromSnapshot(bundleID, appName, document, title);
}
NSArray<InputMirrorSkillItem *> *IMMergeMentionCandidates(NSArray<InputMirrorSkillItem *> *baseMentions,
                                                                 NSArray<InputMirrorSkillItem *> *convMentions,
                                                                 NSArray<InputMirrorSkillItem *> *codexSkills) {
    NSMutableArray<InputMirrorSkillItem *> *merged = [NSMutableArray arrayWithCapacity:baseMentions.count + convMentions.count + codexSkills.count];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];

    // 1. Workspace files & directories FIRST (aligned with Codex & Antigravity '@' behavior!)
    for (InputMirrorSkillItem *item in baseMentions) {
        if (!(item.itemKind == InputMirrorItemKindFile || item.itemKind == InputMirrorItemKindFolder ||
              [item.sourceLabel isEqualToString:@"文件"] || [item.sourceLabel isEqualToString:@"目录"])) continue;
        NSString *key = [NSString stringWithFormat:@"file:%@", item.name.lowercaseString ?: @""];
        if (![seen containsObject:key]) {
            [seen addObject:key];
            [merged addObject:item];
        }
    }
    // 2. Built-in context / MCP / Rules / Agents
    for (InputMirrorSkillItem *item in baseMentions) {
        if (item.itemKind == InputMirrorItemKindFile || item.itemKind == InputMirrorItemKindFolder ||
            [item.sourceLabel isEqualToString:@"文件"] || [item.sourceLabel isEqualToString:@"目录"]) continue;
        NSString *key = [NSString stringWithFormat:@"ctx:%@", item.name.lowercaseString ?: @""];
        if (![seen containsObject:key]) {
            [seen addObject:key];
            [merged addObject:item];
        }
    }
    // 3. Codex '@' also searches Skills (inserting $skill chip just like Codex's native composer.atMentionList.skills)
    for (InputMirrorSkillItem *sk in codexSkills) {
        NSString *key = [NSString stringWithFormat:@"skill:%@", sk.name.lowercaseString ?: @""];
        if (![seen containsObject:key]) {
            [seen addObject:key];
            [merged addObject:sk];
        }
    }
    // 4. Clean conversation / thread mentions
    for (InputMirrorSkillItem *item in convMentions) {
        NSString *key = [NSString stringWithFormat:@"chat:%@", item.name.lowercaseString ?: @""];
        if (![seen containsObject:key]) {
            [seen addObject:key];
            [merged addObject:item];
        }
    }
    return merged;
}

NSArray<InputMirrorSkillItem *> *InputMirrorLoadConversationMentionsForApp(NSString *bid, NSString *name, NSString *home) {
    return IMLoadConversationMentions(bid,name,home,nil);
}
#import "InputMirrorCandidates.h"
@implementation IMCandidateRequestGate
- (NSDictionary *)beginForBundleID:(NSString *)bid pid:(pid_t)pid family:(NSString *)family {
    _generation++; return @{@"generation":@(_generation),@"bundleID":bid ?: @"",@"pid":@(pid),@"family":family ?: @""};
}
- (void)invalidate { _generation++; }
- (BOOL)accept:(NSDictionary *)ticket bundleID:(NSString *)bid pid:(pid_t)pid workspace:(NSString *)workspace family:(NSString *)family enabled:(BOOL)enabled dismissed:(BOOL)dismissed {
    return enabled && !dismissed && [ticket[@"generation"] unsignedIntegerValue]==_generation &&
        [ticket[@"bundleID"] isEqual:bid ?: @""] && [ticket[@"pid"] intValue]==pid &&
        [ticket[@"family"] isEqual:family ?: @""] && [ticket[@"workspace"] isEqual:workspace ?: @""];
}
@end
