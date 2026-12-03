#import "InputMirrorInternal.h"
#import "InputMirrorHistoryStore.h"
const NSTimeInterval InputMirrorHistoryRetentionSeconds=7.0*86400.0;
const NSUInteger kMirrorHistoryMaxEntries=200;
NSString *IMCompactHistoryNoWhitespace(NSString *raw) {
    static NSCharacterSet *ignored;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableCharacterSet *set = [NSCharacterSet.whitespaceAndNewlineCharacterSet mutableCopy];
        [set addCharactersInString:@"\u00A0\u200B"];
        ignored = set;
    });
    return [[raw ?: @"" componentsSeparatedByCharactersInSet:ignored] componentsJoinedByString:@""];
}

BOOL IMContainsOnlyRepeatedCopies(NSString *value, NSString *unit) {
    if (!unit.length || value.length <= unit.length || value.length % unit.length) return NO;
    for (NSUInteger start = 0; start < value.length; start += unit.length) {
        if ([value compare:unit options:NSLiteralSearch range:NSMakeRange(start, unit.length)] != NSOrderedSame) return NO;
    }
    return YES;
}

static BOOL IMHistoryEntriesSameSource(InputMirrorHistoryEntry *a, InputMirrorHistoryEntry *b) {
    if (a.manualRecoveryOnly != b.manualRecoveryOnly) return NO;
    if ((a.scopeKey.length || b.scopeKey.length) && ![(a.scopeKey ?: @"") isEqual:(b.scopeKey ?: @"")]) return NO;
    if (a.bundleID.length > 0 && b.bundleID.length > 0) {
        return [a.bundleID.lowercaseString isEqualToString:b.bundleID.lowercaseString];
    }
    if (a.appName.length > 0 && b.appName.length > 0) {
        return [a.appName.lowercaseString isEqualToString:b.appName.lowercaseString];
    }
    return YES;
}

// Determines whether a newer entry (unsent continuation OR final sent prompt) supersedes an older intermediate unsent draft
// of the same prompt (including middle insertions/rewrites), while NEVER absorbing a much longer draft into an accidental truncation.
static BOOL IMShouldAbsorbOlderUnsentDraft(InputMirrorHistoryEntry *newer, InputMirrorHistoryEntry *olderDraft) {
    if (!newer || !olderDraft || olderDraft.wasSent) return NO;
    if (!IMHistoryEntriesSameSource(newer, olderDraft)) return NO;
    if (fabs(newer.updatedAt - olderDraft.updatedAt) > 12.0 * 3600.0) return NO;

    NSString *normNew = IMCompactHistoryNoWhitespace(newer.text);
    NSString *normOld = IMCompactHistoryNoWhitespace(olderDraft.text);
    if (!normNew.length || !normOld.length) return NO;
    if ([normNew isEqualToString:normOld]) return YES;
    if (!newer.wasSent && normOld.length >= 8 && IMContainsOnlyRepeatedCopies(normNew, normOld)) return NO;

    // Never let an accidental massive deletion overwrite a longer draft!
    double minRatio = newer.wasSent ? 0.65 : 0.75;
    if (normNew.length < (NSUInteger)ceil((double)normOld.length * minRatio)) {
        return NO;
    }

    // 1. Direct append / prepend / minor trim of the exact same draft
    if ([normNew containsString:normOld]) return YES;
    if (normNew.length >= 8 && [normOld containsString:normNew]) return YES;

    // 2. Middle insertion or partial rewrite (shared prefix + suffix envelope)
    NSUInteger minLen = MIN(normNew.length, normOld.length);
    NSUInteger prefixLen = 0;
    while (prefixLen < minLen && [normNew characterAtIndex:prefixLen] == [normOld characterAtIndex:prefixLen]) {
        prefixLen++;
    }
    NSUInteger suffixLen = 0;
    NSUInteger maxSuffix = minLen - prefixLen;
    while (suffixLen < maxSuffix &&
           [normNew characterAtIndex:(normNew.length - 1 - suffixLen)] == [normOld characterAtIndex:(normOld.length - 1 - suffixLen)]) {
        suffixLen++;
    }

    if (minLen >= 10 && (double)(prefixLen + suffixLen) / (double)minLen >= 0.62) {
        return YES;
    }
    // 3. Shared substantial opening paragraph (>= 22 non-whitespace chars and >= 50% of shorter draft)
    if (prefixLen >= 22 && (double)prefixLen / (double)minLen >= 0.50) {
        return YES;
    }
    return NO;
}


@implementation InputMirrorHistoryStore
- (instancetype)initWithPath:(NSString *)path { if ((self=[super init])) { _path=[path copy]; _entries=NSMutableArray.new; } return self; }
- (BOOL)deduplicateHistoryEntriesInPlace {
    if (self.entries.count <= 1) return NO;
    BOOL changed = NO;
    NSUInteger i = 0;
    while (i < self.entries.count) {
        InputMirrorHistoryEntry *newer = self.entries[i];
        NSUInteger j = i + 1;
        while (j < self.entries.count) {
            InputMirrorHistoryEntry *older = self.entries[j];
            BOOL exactSame = [IMCompactHistoryNoWhitespace(newer.text) isEqualToString:IMCompactHistoryNoWhitespace(older.text)] &&
                             IMHistoryEntriesSameSource(newer, older);
            BOOL absorbDraft = (!older.wasSent && IMShouldAbsorbOlderUnsentDraft(newer, older));
            if (exactSame || absorbDraft) {
                if (older.wasSent) newer.wasSent = YES;
                if (older.createdAt > 0 && (newer.createdAt <= 0 || older.createdAt < newer.createdAt)) {
                    newer.createdAt = older.createdAt;
                }
                if ([self.activeSessionID isEqualToString:older.identifier]) {
                    self.activeSessionID = newer.identifier;
                }
                [self.entries removeObjectAtIndex:j];
                changed = YES;
            } else {
                j++;
            }
        }
        i++;
    }
    return changed;
}

- (void)load {
    [self.entries removeAllObjects];
    if (!self.path.length) return;
    NSData *data = [NSData dataWithContentsOfFile:self.path];
    if (!data.length) return;
    id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    NSArray *rawItems = nil;
    if ([root isKindOfClass:NSDictionary.class]) {
        id arr = ((NSDictionary *)root)[@"entries"];
        if ([arr isKindOfClass:NSArray.class]) rawItems = arr;
    } else if ([root isKindOfClass:NSArray.class]) {
        rawItems = (NSArray *)root;
    }
    if (!rawItems.count) return;
    for (id obj in rawItems) {
        InputMirrorHistoryEntry *entry = [InputMirrorHistoryEntry fromDictionary:obj];
        if (entry) [self.entries addObject:entry];
    }
    [self.entries sortUsingComparator:^NSComparisonResult(InputMirrorHistoryEntry *a, InputMirrorHistoryEntry *b) {
        if (a.updatedAt > b.updatedAt) return NSOrderedAscending;
        if (a.updatedAt < b.updatedAt) return NSOrderedDescending;
        return NSOrderedSame;
    }];
    BOOL deduped = [self deduplicateHistoryEntriesInPlace];
    // Automatically purge entries older than 7 days on startup/load
    NSUInteger pruned = [self pruneWithReferenceTime:NSDate.date.timeIntervalSince1970];
    if (deduped || pruned > 0) {
        [self save];
    }
}

- (NSUInteger)pruneWithReferenceTime:(NSTimeInterval)nowEpoch {
    NSTimeInterval ref = (nowEpoch > 0) ? nowEpoch : NSDate.date.timeIntervalSince1970;
    NSUInteger beforeCount = self.entries.count;
    NSMutableIndexSet *toRemove = [NSMutableIndexSet indexSet];
    for (NSUInteger i = 0; i < self.entries.count; i++) {
        InputMirrorHistoryEntry *entry = self.entries[i];
        NSString *trimmed = [entry.text ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (trimmed.length == 0 || (ref - entry.updatedAt) > InputMirrorHistoryRetentionSeconds) {
            [toRemove addIndex:i];
        }
    }
    if (toRemove.count > 0) {
        [self.entries removeObjectsAtIndexes:toRemove];
    }
    if (self.entries.count > kMirrorHistoryMaxEntries) {
        [self.entries removeObjectsInRange:NSMakeRange(kMirrorHistoryMaxEntries, self.entries.count - kMirrorHistoryMaxEntries)];
    }
    NSUInteger removed = beforeCount - self.entries.count;
    return removed;
}

- (BOOL)save {
    NSError *error=nil;
    BOOL ok=[NSFileManager.defaultManager createDirectoryAtPath:self.path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0700} error:&error];
    NSMutableArray *entries=NSMutableArray.new;
    for (InputMirrorHistoryEntry *entry in self.entries) [entries addObject:[entry toDictionary]];
    NSData *json=ok ? [NSJSONSerialization dataWithJSONObject:@{@"version":@1,@"retentionDays":@7,@"entries":entries} options:NSJSONWritingPrettyPrinted error:&error] : nil;
    ok=json && [json writeToFile:self.path options:NSDataWritingAtomic error:&error];
    if (ok) [NSFileManager.defaultManager setAttributes:@{NSFilePosixPermissions:@0600} ofItemAtPath:self.path error:NULL];
    self.lastSaveError=error; return ok;
}

@end
