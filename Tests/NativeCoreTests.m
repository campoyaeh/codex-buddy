#import <AppKit/AppKit.h>
#import "Updater.h"
#import "StateContract.h"
#import "MonitorSupervisor.h"
#include <fcntl.h>
#define CHECK(x) do { if (!(x)) { fprintf(stderr,"FAILED %s:%d %s\n",__FILE__,__LINE__,#x); exit(1); } count++; } while(0)
static NSUInteger count;
static void Run(NSString *exe, NSArray *args) {
    NSTask *task = NSTask.new; task.executableURL = [NSURL fileURLWithPath:exe]; task.arguments = args;
    task.standardOutput = NSFileHandle.fileHandleWithNullDevice; task.standardError = NSFileHandle.fileHandleWithNullDevice;
    CHECK([task launchAndReturnError:NULL]); [task waitUntilExit]; CHECK(task.terminationStatus == 0);
}
static void WriteApp(NSString *path, NSString *version, NSString *identifier) {
    NSString *bin = [path stringByAppendingPathComponent:@"Contents/MacOS"];
    CHECK([NSFileManager.defaultManager createDirectoryAtPath:bin withIntermediateDirectories:YES attributes:nil error:NULL]);
    NSString *exe = [bin stringByAppendingPathComponent:@"codex-task-complete-popup"];
    CHECK([NSFileManager.defaultManager copyItemAtPath:@"/usr/bin/true" toPath:exe error:NULL]);
    NSDictionary *info = @{@"CFBundleIdentifier":identifier, @"CFBundleExecutable":@"codex-task-complete-popup", @"CFBundleShortVersionString":version, @"CFBundleVersion":version};
    CHECK([info writeToFile:[path stringByAppendingPathComponent:@"Contents/Info.plist"] atomically:YES]);
    Run(@"/usr/bin/codesign", @[@"--force", @"--sign", @"-", path]);
}
static NSUInteger OpenDescriptorCount(void) {
    NSUInteger count = 0;
    for (int fd = 0; fd < getdtablesize(); fd++) {
        if (fcntl(fd, F_GETFD) >= 0) count++;
    }
    return count;
}
static void CheckDiagnosticExit(NSString *root) {
    NSString *dir = [root stringByAppendingPathComponent:@"diagnostics"];
    NSString *path = [dir stringByAppendingPathComponent:@"monitor.log"];
    NSString *script = @"import os; os.write(2, ('界'*2000+'KeyError').encode())";
    MonitorSupervisor *monitor = [[MonitorSupervisor alloc] initWithExecutable:@"/usr/bin/python3" arguments:@[@"-c", script]];
    monitor.diagnosticPath = path;
    __block double now = 0;
    monitor.clock = ^{ return now; };
    NSUInteger descriptors = 0;
    for (int attempt = 0; attempt < 4; attempt++) { @autoreleasepool {
        [monitor tick];
        CHECK(monitor.task != nil);
        [monitor.task waitUntilExit];
        [monitor tick];
        CHECK([monitor.diagnostic containsString:@"KeyError"]);
        CHECK(![monitor.diagnostic containsString:@"界"]);
        CHECK([NSFileManager.defaultManager attributesOfItemAtPath:path error:NULL].filePosixPermissions == 0600);
        CHECK([NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:NULL].count == 1);
        now = monitor.nextRetryAt;
    }
        NSUInteger current = OpenDescriptorCount();
        if (!attempt) descriptors = current;
        CHECK(current <= descriptors + 1);
    }
}
int RunNativeCoreTests(int argc, const char **argv) { @autoreleasepool {
    NSString *root = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    CHECK([NSFileManager.defaultManager createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:NULL]);
    CheckDiagnosticExit(root);
    NSString *file = [root stringByAppendingPathComponent:@"payload"];
    CHECK([[@"abc" dataUsingEncoding:NSUTF8StringEncoding] writeToFile:file atomically:YES]);
    CHECK(UpdaterVerifySHA256File(file,@"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad  payload",NULL));
    CHECK(!UpdaterVerifySHA256File(file,nil,NULL)); CHECK(!UpdaterVerifySHA256File(file,@"broken",NULL));
    CHECK(!UpdaterVerifySHA256File(file,[@"x" stringByPaddingToLength:64 withString:@"x" startingAtIndex:0],NULL));
    CHECK(!UpdaterVerifySHA256File(file,[@"0" stringByPaddingToLength:64 withString:@"0" startingAtIndex:0],NULL));
    CHECK(!UpdaterVerifySHA256File([file stringByAppendingString:@"missing"],@"e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",NULL));
    NSString *old = [root stringByAppendingPathComponent:@"old.app"], *new = [root stringByAppendingPathComponent:@"new ' $(id);.app"];
    WriteApp(old,@"1.0.0",@"com.campoyaeh.codex-buddy"); WriteApp(new,@"2.0.0",@"com.campoyaeh.codex-buddy");
    CHECK(UpdaterValidateAppBundle(new,old,@"2.0.0",NULL));
    CHECK(!UpdaterValidateAppBundle(new,old,@"3.0.0",NULL));
    CHECK(!UpdaterValidateAppBundle(old,old,@"1.0.0",NULL));
    CHECK([[@"tampered" dataUsingEncoding:NSUTF8StringEncoding] writeToFile:[new stringByAppendingPathComponent:@"Contents/MacOS/codex-task-complete-popup"] atomically:YES]);
    CHECK([NSFileManager.defaultManager setAttributes:@{NSFilePosixPermissions:@0755} ofItemAtPath:[new stringByAppendingPathComponent:@"Contents/MacOS/codex-task-complete-popup"] error:NULL]);
    CHECK([NSFileManager.defaultManager isExecutableFileAtPath:[new stringByAppendingPathComponent:@"Contents/MacOS/codex-task-complete-popup"]]);
    CHECK(!UpdaterValidateAppBundle(new,old,@"2.0.0",NULL));
    NSString *wrong=[root stringByAppendingPathComponent:@"wrong.app"];WriteApp(wrong,@"2.0.0",@"other.app");
    CHECK(!UpdaterValidateAppBundle(wrong,old,@"2.0.0",NULL));
    CHECK(UpdaterReleaseAssets(@[@{@"name":@"a.dmg",@"browser_download_url":@"https://example.invalid/a"},@{@"name":@"b.dmg.sha256",@"browser_download_url":@"https://example.invalid/wrong"}]).count==0);
    NSDictionary *pair = UpdaterReleaseAssets(@[@{@"name":@"a.dmg",@"browser_download_url":@"https://example.invalid/a"},@{@"name":@"b.dmg.sha256",@"browser_download_url":@"https://example.invalid/wrong"},@{@"name":@"a.dmg.sha256",@"browser_download_url":@"https://example.invalid/right"}]);
    CHECK([pair[@"sha256"] isEqual:@"https://example.invalid/right"]);
    CHECK(UpdaterValidatedDownloadURL(@"https://example.invalid/a.sha256")!=nil);
    for (NSString *invalid in @[@"not a url",@"https://[broken",@"https:",@"file:///tmp/hash",@"http://example.invalid/hash",@""]) CHECK(UpdaterValidatedDownloadURL(invalid)==nil);
    CHECK(UpdaterReleaseAssets(@[@{@"name":@"a.dmg",@"browser_download_url":@"https://example.invalid/a"},@{@"name":@"a.dmg.sha256",@"browser_download_url":@"not a url"}]).count==0);
    AppUpdater *invalidUpdater=AppUpdater.new;[invalidUpdater setValue:@"https://example.invalid/a" forKey:@"dmgURL"];[invalidUpdater setValue:@"not a url" forKey:@"sha256URL"];
    [invalidUpdater installAvailableUpdate];CHECK(!invalidUpdater.downloading);
    NSString *fixtures = argc > 1 ? [NSString stringWithUTF8String:argv[1]] : @"Tests/fixtures/contract_vectors.json";
    NSDictionary *vectors = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:fixtures] options:0 error:NULL]; CHECK(vectors);
    for (NSDictionary *v in vectors[@"dismissal"]) CHECK([TaskDismissalKey(v[@"turn"],v[@"status"]) isEqual:v[@"expected"]]);
    for (NSDictionary *v in vectors[@"timestamps"]) CHECK(fabs(TaskParseTimestamp(v[@"input"]) - [v[@"expected"] doubleValue]) < 0.001);
    CHECK([NSFileManager.defaultManager removeItemAtPath:root error:NULL]);
    printf("Native core: %lu checks passed (no application windows or real client IO)\n",(unsigned long)count);
    return 0;
} }
