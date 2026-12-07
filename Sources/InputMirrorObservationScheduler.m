#import "InputMirrorObservationScheduler.h"

@implementation InputMirrorObservationScheduler {
    NSTimer *_coalescedWakeTimer;
    NSTimeInterval _wakeDeadline;
    NSMutableArray *_trace;
}
- (BOOL)permitsPolling { return self.mode >= IMObservationLateAck; }
- (NSArray *)trace { return [_trace copy] ?: @[]; }
- (void)updateMode:(IMObservationMode)mode {
    if (_mode != mode) {
        _mode=mode;
        if (!_trace) _trace=NSMutableArray.new;
        [_trace addObject:@{@"mode":@(mode),@"uptime_ms":@((long long)(NSProcessInfo.processInfo.systemUptime*1000))}];
        if (_trace.count>64) [_trace removeObjectAtIndex:0];
    }
    NSTimeInterval interval=!self.permitsPolling ? 0 : mode==IMObservationActiveBurst ? .08 : .35;
    if (!interval) {
        [self.pollTimer invalidate];self.pollTimer=nil;
        [_coalescedWakeTimer invalidate];_coalescedWakeTimer=nil;_wakeDeadline=0;
        return;
    }
    if (self.pollTimer.isValid && self.pollTimer.timeInterval==interval) return;
    [self.pollTimer invalidate];
    __weak typeof(self) weakSelf=self;
    self.pollTimer=[NSTimer timerWithTimeInterval:interval repeats:YES block:^(NSTimer *timer) {
        typeof(self) owner=weakSelf;
        if (owner.pollTimer==timer && owner.permitsPolling && owner.performPoll) owner.performPoll(@"timer");
    }];
    [NSRunLoop.mainRunLoop addTimer:self.pollTimer forMode:NSRunLoopCommonModes];
}
- (void)schedulePollAfterDelay:(NSTimeInterval)delay reason:(NSString *)reason {
    if (!self.permitsPolling) return;
    NSTimeInterval deadline=NSProcessInfo.processInfo.systemUptime+MAX(0,delay);
    if (_coalescedWakeTimer.isValid && _wakeDeadline<=deadline) return;
    [_coalescedWakeTimer invalidate];_wakeDeadline=deadline;
    __weak typeof(self) weakSelf=self;
    _coalescedWakeTimer=[NSTimer timerWithTimeInterval:MAX(0,delay) repeats:NO block:^(NSTimer *timer) {
        typeof(self) owner=weakSelf;
        if (!owner || owner->_coalescedWakeTimer!=timer) return;
        owner->_coalescedWakeTimer=nil;owner->_wakeDeadline=0;
        if (owner.permitsPolling && owner.performPoll) owner.performPoll(reason);
    }];
    [NSRunLoop.mainRunLoop addTimer:_coalescedWakeTimer forMode:NSRunLoopCommonModes];
}
- (void)stop { [self updateMode:IMObservationStopped]; }
- (void)dealloc { [_pollTimer invalidate];[_coalescedWakeTimer invalidate]; }
@end
