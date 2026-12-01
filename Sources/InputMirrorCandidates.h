#pragma once
#import "InputMirror.h"
@interface IMCandidateRequestGate : NSObject
@property(nonatomic, readonly) NSUInteger generation;
- (NSDictionary *)beginForBundleID:(NSString *)bundleID pid:(pid_t)pid family:(NSString *)family;
- (void)invalidate;
- (BOOL)accept:(NSDictionary *)ticket bundleID:(NSString *)bundleID pid:(pid_t)pid
     workspace:(NSString *)workspace family:(NSString *)family enabled:(BOOL)enabled dismissed:(BOOL)dismissed;
@end
