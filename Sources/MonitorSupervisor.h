#import <Foundation/Foundation.h>
@interface MonitorSupervisor : NSObject
@property(nonatomic, readonly) NSTask *task;
@property(nonatomic, readonly) NSUInteger failures;
@property(nonatomic, readonly) NSTimeInterval nextRetryAt;
@property(nonatomic, readonly) int lastExitStatus;
@property(nonatomic, readonly) NSString *diagnostic;
@property(nonatomic, copy) NSTimeInterval (^clock)(void);
@property(nonatomic, copy) NSString *diagnosticPath;
- (instancetype)initWithExecutable:(NSString *)path arguments:(NSArray<NSString *> *)arguments;
- (void)tick;
- (void)stop;
FOUNDATION_EXPORT NSTimeInterval MonitorRetryDelay(NSUInteger failures);
@end
