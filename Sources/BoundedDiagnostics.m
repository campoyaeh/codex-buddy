#import "BoundedDiagnostics.h"
#include <errno.h>
#include <fcntl.h>
#include <unistd.h>

@implementation BoundedDiagnostics {
    NSPipe *_pipe;
    NSMutableData *_tail;
    NSUInteger _bytes;
}
- (instancetype)init { if ((self=[super init])) _tail=NSMutableData.new; return self; }

// Caller serializes reads with stop. A descendant can keep the writer open after
// the monitored process exits, so even final collection must never wait for EOF.
- (BOOL)drainHandle:(NSFileHandle *)handle {
    uint8_t buffer[4096];
    NSUInteger remaining = 65536;
    while (remaining) {
        ssize_t count = read(handle.fileDescriptor, buffer, MIN(sizeof(buffer), remaining));
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) return count == 0;
        _bytes += count;
        [_tail appendBytes:buffer length:count];
        if (_tail.length > sizeof(buffer))
            [_tail replaceBytesInRange:NSMakeRange(0, _tail.length-sizeof(buffer)) withBytes:NULL length:0];
        remaining -= count;
    }
    return NO;
}

- (void)attachToTask:(NSTask *)task {
    _pipe=NSPipe.pipe;
    NSFileHandle *reader = _pipe.fileHandleForReading;
    int fd = reader.fileDescriptor;
    int flags = fcntl(fd, F_GETFL);
    if (flags < 0 || fcntl(fd, F_SETFL, flags | O_NONBLOCK) < 0) {
        _pipe = nil;
        task.standardOutput = task.standardError = NSFileHandle.fileHandleWithNullDevice;
        return;
    }
    task.standardOutput=_pipe; task.standardError=_pipe;
    __weak BoundedDiagnostics *weakSelf=self;
    reader.readabilityHandler=^(NSFileHandle *handle) {
        BoundedDiagnostics *owner=weakSelf;
        if (!owner) return;
        @synchronized(owner) {
            if (owner->_pipe.fileHandleForReading != handle) return;
            if ([owner drainHandle:handle]) handle.readabilityHandler = nil;
        }
    };
}
- (NSDictionary *)summary {
    @synchronized(self) {
        NSString *text=[[NSString alloc] initWithData:_tail encoding:NSISOLatin1StringEncoding];
        NSMutableArray *codes=NSMutableArray.new;
        for (NSString *code in @[@"ModuleNotFoundError",@"PermissionError",@"FileNotFoundError",@"JSONDecodeError",@"SyntaxError",@"ValueError",@"OSError",@"KeyError",@"TypeError",@"AttributeError"])
            if ([text containsString:code]) [codes addObject:code];
        return @{@"output_bytes":@(_bytes),@"retained_bytes":@(_tail.length),@"error_kinds":codes};
    }
}
- (void)stop {
    NSPipe *pipe;
    @synchronized(self) {
        pipe = _pipe;
        _pipe = nil;
    }
    if (!pipe) return;
    NSFileHandle *reader = pipe.fileHandleForReading;
    reader.readabilityHandler = nil;
    @synchronized(self) { [self drainHandle:reader]; }
    [reader closeFile];
}
- (void)dealloc { [self stop]; }
@end
