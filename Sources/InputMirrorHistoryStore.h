#pragma once
#import "InputMirror.h"
FOUNDATION_EXPORT const NSUInteger kMirrorHistoryMaxEntries;
@interface InputMirrorHistoryStore : NSObject
@property(nonatomic, copy) NSString *path;
@property(nonatomic, strong, readonly) NSMutableArray<InputMirrorHistoryEntry *> *entries;
@property(nonatomic, copy) NSString *activeSessionID;
@property(nonatomic, strong) NSError *lastSaveError;
- (instancetype)initWithPath:(NSString *)path;
- (void)load;
- (BOOL)save;
- (void)saveAsynchronouslyWithCompletion:(void (^)(NSError *error))completion;
- (void)enqueueSnapshot:(NSDictionary *)snapshot atPath:(NSString *)path completion:(void (^)(NSError *error))completion;
- (void)flushPendingWritesAndWait;
- (BOOL)deduplicateHistoryEntriesInPlace;
- (NSUInteger)pruneWithReferenceTime:(NSTimeInterval)reference;
@end
