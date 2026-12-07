#pragma once
#import <Foundation/Foundation.h>

typedef NS_ENUM(NSUInteger, IMObservationMode) {
    IMObservationStopped, IMObservationPausedMirrorKey, IMObservationPausedSync,
    IMObservationPausedParked, IMObservationLateAck, IMObservationActiveBurst, IMObservationIdleSlow
};

// Main-run-loop owner of all external observation wakeups. No AX, UI or draft state.
@interface InputMirrorObservationScheduler : NSObject
@property(nonatomic, readonly) IMObservationMode mode;
@property(nonatomic, strong) NSTimer *pollTimer;
@property(nonatomic, copy) void (^performPoll)(NSString *reason);
@property(nonatomic, copy, readonly) NSArray<NSDictionary *> *trace;
@property(nonatomic, readonly) BOOL permitsPolling;
- (void)updateMode:(IMObservationMode)mode;
- (void)schedulePollAfterDelay:(NSTimeInterval)delay reason:(NSString *)reason;
- (void)stop;
@end
