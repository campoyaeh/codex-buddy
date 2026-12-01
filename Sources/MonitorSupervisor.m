#import "MonitorSupervisor.h"
#import "BoundedDiagnostics.h"
#include <errno.h>
#include <sys/stat.h>
#include <unistd.h>

static void WritePrivateDiagnostic(NSString *path, NSString *message) {
    NSString *pattern = [path stringByAppendingString:@".XXXXXX"];
    char *temporary = strdup(pattern.fileSystemRepresentation);
    if (!temporary) return;
    int fd = mkstemp(temporary);
    if (fd >= 0) {
        NSData *data = [message dataUsingEncoding:NSUTF8StringEncoding];
        BOOL ok = data != nil && fchmod(fd, 0600) == 0;
        const uint8_t *bytes = data.bytes;
        NSUInteger offset = 0;
        while (ok && offset < data.length) {
            ssize_t n = write(fd, bytes + offset, data.length - offset);
            if (n < 0 && errno == EINTR) continue;
            if (n <= 0) ok = NO;
            else offset += n;
        }
        if (close(fd) != 0 || !ok || rename(temporary, path.fileSystemRepresentation) != 0) unlink(temporary);
    }
    free(temporary);
}

NSTimeInterval MonitorRetryDelay(NSUInteger failures) {
    static const double delays[] = {1,2,5,15,30}; return delays[MIN(failures ? failures-1 : 0,4)];
}
@interface MonitorSupervisor ()
@property(nonatomic, readwrite) NSTask *task;
@property(nonatomic, readwrite) NSUInteger failures;
@property(nonatomic, readwrite) NSTimeInterval nextRetryAt;
@property(nonatomic, readwrite) int lastExitStatus;
@property(nonatomic) NSTimeInterval launchedAt;
@property(nonatomic) BOOL stopping;
@property(nonatomic) BoundedDiagnostics *output;
@property(nonatomic, copy) NSString *executable;
@property(nonatomic, copy) NSArray *arguments;
@property(nonatomic, readwrite, copy) NSString *diagnostic;
@end
@implementation MonitorSupervisor
- (instancetype)initWithExecutable:(NSString *)path arguments:(NSArray<NSString *> *)arguments {
    if ((self=[super init])) { _executable=path; _arguments=[arguments copy]; _clock=^{return NSProcessInfo.processInfo.systemUptime;}; _diagnostic=@""; }
    return self;
}
- (void)recordExit:(int)status launchFailure:(BOOL)launchFailure {
    self.lastExitStatus=status;
    self.failures++;
    self.nextRetryAt=self.clock()+MonitorRetryDelay(self.failures);
    // Codes and bounded metadata only: a child traceback may contain user content.
    NSString *line=[NSString stringWithFormat:@"%@ exit=%d retry=%.0fs\n",launchFailure?@"launch_error":@"monitor_exit",status,MonitorRetryDelay(self.failures)];
    [self.output stop];
    if (self.output) line=[line stringByAppendingFormat:@"%@\n",self.output.summary];
    self.output=nil;
    self.diagnostic=[self.diagnostic stringByAppendingString:line];
    if (self.diagnostic.length>4096) self.diagnostic=[self.diagnostic substringFromIndex:self.diagnostic.length-4096];
    if (self.diagnosticPath.length) {
        [NSFileManager.defaultManager createDirectoryAtPath:self.diagnosticPath.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0700} error:NULL];
        WritePrivateDiagnostic(self.diagnosticPath, self.diagnostic);
    }
}
- (void)tick {
    if (self.stopping) return;
    NSTimeInterval now=self.clock();
    if (self.task) {
        if (self.task.running) { if (now-self.launchedAt>=30) self.failures=0; return; }
        if (now-self.launchedAt>=30) self.failures=0;
        [self recordExit:self.task.terminationStatus launchFailure:NO]; self.task=nil;
    }
    if (now<self.nextRetryAt) return;
    NSTask *task=NSTask.new; task.executableURL=[NSURL fileURLWithPath:self.executable]; task.arguments=self.arguments;
    self.output=BoundedDiagnostics.new; [self.output attachToTask:task];
    NSError *error=nil;
    if (![task launchAndReturnError:&error]) { [self recordExit:(int)error.code launchFailure:YES]; return; }
    self.task=task; self.launchedAt=now;
}
- (void)stop { [self.output stop]; self.output=nil; self.stopping=YES; if (self.task.running) [self.task terminate]; self.task=nil; }
- (void)dealloc { [self stop]; }
@end
