#import "InputMirrorInternal.h"
#import "InputMirrorHistoryStore.h"
#include <unistd.h>
#include <errno.h>
#include <stdio.h>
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

    NSString *normNew = [newer compactHistoryText];
    NSString *normOld = [olderDraft compactHistoryText];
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


// The main thread freezes values; this queue never sees model objects or AppKit views.
static id IMFreezeJSON(id value) {
    if([value isKindOfClass:NSDictionary.class]){NSMutableDictionary *result=NSMutableDictionary.new;for(NSString *key in value)result[[key copy]]=IMFreezeJSON(value[key]);return [result copy];}
    if([value isKindOfClass:NSArray.class]){NSMutableArray *result=NSMutableArray.new;for(id item in value)[result addObject:IMFreezeJSON(item)];return [result copy];}
    return [value conformsToProtocol:@protocol(NSCopying)] ? [value copy] : NSNull.null;
}
// Keep the existing 0600 temporary-file contract, including before the rename.
static BOOL IMWritePrivateSnapshot(NSData *data,NSString *path,NSError **error) {
    char *temporary=strdup([[path stringByAppendingString:@".XXXXXX"] fileSystemRepresentation]);
    int descriptor=mkstemp(temporary);int failure=descriptor<0 ? errno : 0;
    if(!failure && fchmod(descriptor,0600)!=0)failure=errno;
    const unsigned char *bytes=data.bytes;NSUInteger remaining=data.length;
    while(!failure && remaining){
        ssize_t count=write(descriptor,bytes,remaining);
        if(count<0 && errno==EINTR)continue;
        if(count<=0){failure=count<0 ? errno : EIO;break;}
        bytes+=count;remaining-=(NSUInteger)count;
    }
    if(!failure && fsync(descriptor)!=0)failure=errno;
    if(descriptor>=0 && close(descriptor)!=0 && !failure)failure=errno;
    if(!failure && rename(temporary,path.fileSystemRepresentation)!=0)failure=errno;
    if(failure){unlink(temporary);if(error)*error=[NSError errorWithDomain:NSPOSIXErrorDomain code:failure userInfo:nil];}
    free(temporary);return failure==0;
}
@interface IMHistorySnapshotWriter : NSObject
@property(strong) dispatch_queue_t queue;
@property(strong) NSMutableDictionary *latest;
@property(strong) NSMutableDictionary *errors;
@property uint64_t generation;
- (BOOL)writeSnapshot:(NSDictionary *)snapshot path:(NSString *)path;
- (void)enqueue:(NSDictionary *)snapshot path:(NSString *)path completion:(void (^)(NSError *))completion;
- (NSError *)flushForPath:(NSString *)path;
@end
@implementation IMHistorySnapshotWriter
- (instancetype)init {if((self=[super init])){_queue=dispatch_queue_create("com.campoyaeh.input-mirror-storage",dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,QOS_CLASS_UTILITY,0));_latest=NSMutableDictionary.new;_errors=NSMutableDictionary.new;}return self;}
- (NSError *)write:(NSDictionary *)snapshot path:(NSString *)path generation:(uint64_t)generation {
    @synchronized(self){if([self.latest[path] unsignedLongLongValue]!=generation)return nil;}
    NSError *error=nil;
    NSData *data=[NSJSONSerialization dataWithJSONObject:snapshot options:NSJSONWritingPrettyPrinted error:&error];
    @synchronized(self){if([self.latest[path] unsignedLongLongValue]!=generation)return nil;}
    BOOL ok=data && [NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0700} error:&error];
    if(ok)ok=IMWritePrivateSnapshot(data,path,&error);
    @synchronized(self){self.errors[path]=error ?: NSNull.null;}
    return error;
}
- (uint64_t)nextForPath:(NSString *)path { @synchronized(self){uint64_t generation=++self.generation;self.latest[path]=@(generation);return generation;} }
- (BOOL)writeSnapshot:(NSDictionary *)snapshot path:(NSString *)path {
    if(!path.length)return NO;
    NSDictionary *frozen=IMFreezeJSON(snapshot);uint64_t generation=[self nextForPath:path];__block NSError *error;
    dispatch_sync(self.queue,^{error=[self write:frozen path:path generation:generation];});return error==nil;
}
- (void)enqueue:(NSDictionary *)snapshot path:(NSString *)path completion:(void (^)(NSError *))completion {
    if(!path.length)return;
    NSDictionary *frozen=IMFreezeJSON(snapshot);uint64_t generation=[self nextForPath:path];
    dispatch_async(self.queue,^{
        NSError *error=[self write:frozen path:path generation:generation];
        if(completion)dispatch_async(dispatch_get_main_queue(),^{
            @synchronized(self){if([self.latest[path] unsignedLongLongValue]!=generation)return;}
            completion(error);
        });
    });
}
- (NSError *)flushForPath:(NSString *)path {
    dispatch_sync(self.queue,^{});id error;@synchronized(self){error=self.errors[path];}
    return [error isKindOfClass:NSError.class] ? error : nil;
}
@end
@interface InputMirrorHistoryStore ()
@property(strong) IMHistorySnapshotWriter *writer;
@end
@implementation InputMirrorHistoryStore
- (instancetype)initWithPath:(NSString *)path { if ((self=[super init])) { _path=[path copy]; _entries=NSMutableArray.new; _writer=IMHistorySnapshotWriter.new; } return self; }
- (BOOL)deduplicateHistoryEntriesInPlace {
    if (self.entries.count <= 1) return NO;
    BOOL changed = NO;
    NSUInteger i = 0;
    while (i < self.entries.count) {
        InputMirrorHistoryEntry *newer = self.entries[i];
        NSUInteger j = i + 1;
        while (j < self.entries.count) {
            InputMirrorHistoryEntry *older = self.entries[j];
            BOOL exactSame = [[newer compactHistoryText] isEqualToString:[older compactHistoryText]] &&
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

- (NSDictionary *)snapshot {
    NSMutableArray *entries=NSMutableArray.new;
    for(InputMirrorHistoryEntry *entry in self.entries)[entries addObject:[entry toDictionary]];
    return @{@"version":@1,@"retentionDays":@7,@"entries":[entries copy]};
}
- (BOOL)save {
    BOOL ok=[self.writer writeSnapshot:[self snapshot] path:self.path];
    self.lastSaveError=[self.writer flushForPath:self.path];return ok;
}
- (void)saveAsynchronouslyWithCompletion:(void (^)(NSError *))completion {
    __weak typeof(self) weakSelf=self;
    [self.writer enqueue:[self snapshot] path:self.path completion:^(NSError *error){
        weakSelf.lastSaveError=error;if(completion)completion(error);
    }];
}
- (void)enqueueSnapshot:(NSDictionary *)snapshot atPath:(NSString *)path completion:(void (^)(NSError *))completion {
    [self.writer enqueue:snapshot path:path completion:completion];
}
- (void)flushPendingWritesAndWait { self.lastSaveError=[self.writer flushForPath:self.path]; }

@end
