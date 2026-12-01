#import "Updater.h"
#import <unistd.h>
#import <CommonCrypto/CommonDigest.h>
#ifndef APP_FALLBACK_VERSION
#define APP_FALLBACK_VERSION "0.0.0"
#endif

static NSString * const kGitHubLatestReleaseAPI = @"https://api.github.com/repos/campoyaeh/codex-buddy/releases/latest";
static NSString * const kGitHubReleasesPage = @"https://github.com/campoyaeh/codex-buddy/releases/latest";
static NSString * const kFallbackVersion = @APP_FALLBACK_VERSION;

static NSString *StripVersionPrefix(NSString *raw) {
    NSString *trimmed = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([trimmed hasPrefix:@"v"] || [trimmed hasPrefix:@"V"]) {
        trimmed = [trimmed substringFromIndex:1];
    }
    return trimmed ?: @"";
}

NSString *UpdaterCurrentVersion(void) {
    NSString *v = NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"];
    if ([v isKindOfClass:NSString.class] && v.length > 0) {
        return StripVersionPrefix(v);
    }
    return kFallbackVersion;
}

NSComparisonResult UpdaterCompareVersions(NSString *a, NSString *b) {
    NSArray<NSString *> *partsA = [StripVersionPrefix(a) componentsSeparatedByString:@"."];
    NSArray<NSString *> *partsB = [StripVersionPrefix(b) componentsSeparatedByString:@"."];
    NSUInteger count = MAX(partsA.count, partsB.count);
    for (NSUInteger i = 0; i < count; i++) {
        NSInteger va = i < partsA.count ? partsA[i].integerValue : 0;
        NSInteger vb = i < partsB.count ? partsB[i].integerValue : 0;
        if (va < vb) return NSOrderedAscending;
        if (va > vb) return NSOrderedDescending;
    }
    return NSOrderedSame;
}

static BOOL UpdateError(NSError **out, NSString *message) {
    if (out) *out = [NSError errorWithDomain:@"CodexBuddy.Update" code:1 userInfo:@{NSLocalizedDescriptionKey:message}];
    return NO;
}
static BOOL ValidVersion(NSString *version) {
    return [version isKindOfClass:NSString.class] && [version rangeOfString:@"^[0-9]+\\.[0-9]+\\.[0-9]+$" options:NSRegularExpressionSearch].location != NSNotFound;
}
NSURL *UpdaterValidatedDownloadURL(NSString *text) {
    if (![text isKindOfClass:NSString.class] || !text.length) return nil;
    NSURL *url=[NSURL URLWithString:text];
    return [url.scheme.lowercaseString isEqual:@"https"] && url.host.length ? url : nil;
}
BOOL UpdaterVerifySHA256File(NSString *path, NSString *expectedText, NSError **error) {
    NSString *text = [expectedText stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *expected = [text componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].firstObject.lowercaseString;
    if (![expected isKindOfClass:NSString.class] || [expected rangeOfString:@"^[0-9a-f]{64}$" options:NSRegularExpressionSearch].location == NSNotFound)
        return UpdateError(error, @"Missing or malformed SHA-256");
    NSInputStream *stream = [NSInputStream inputStreamWithFileAtPath:path];
    [stream open];
    CC_SHA256_CTX context; CC_SHA256_Init(&context);
    uint8_t buffer[65536]; NSInteger count;
    while ((count = [stream read:buffer maxLength:sizeof(buffer)]) > 0) CC_SHA256_Update(&context, buffer, (CC_LONG)count);
    BOOL failed = count < 0 || stream.streamStatus == NSStreamStatusError;
    [stream close];
    if (failed) return UpdateError(error, @"Cannot read update payload");
    unsigned char digest[CC_SHA256_DIGEST_LENGTH]; CC_SHA256_Final(digest, &context);
    NSMutableString *actual = [NSMutableString string];
    for (NSUInteger i=0; i<sizeof(digest); i++) [actual appendFormat:@"%02x", digest[i]];
    return [actual isEqual:expected] ?: UpdateError(error, @"SHA-256 mismatch");
}
static NSString *RunCodeSign(NSArray *arguments, int *status) {
    NSTask *task = [NSTask new]; task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/codesign"]; task.arguments = arguments;
    NSPipe *pipe = NSPipe.pipe; task.standardOutput = pipe; task.standardError = pipe;
    if (![task launchAndReturnError:NULL]) { if (status) *status = -1; return @""; }
    NSData *data = [pipe.fileHandleForReading readDataToEndOfFile]; [task waitUntilExit];
    if (status) *status = task.terminationStatus;
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
}
static NSString *TeamID(NSString *path) {
    NSString *output = RunCodeSign(@[@"-dv", @"--verbose=4", path], NULL);
    for (NSString *line in [output componentsSeparatedByString:@"\n"]) if ([line hasPrefix:@"TeamIdentifier="]) {
        NSString *team = [line substringFromIndex:15];
        return [team isEqual:@"not set"] ? @"" : team;
    }
    return @"";
}
BOOL UpdaterValidateAppBundle(NSString *candidate, NSString *current, NSString *expected, NSError **error) {
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[candidate stringByAppendingPathComponent:@"Contents/Info.plist"]];
    NSDictionary *old = [NSDictionary dictionaryWithContentsOfFile:[current stringByAppendingPathComponent:@"Contents/Info.plist"]];
    NSString *version = info[@"CFBundleShortVersionString"], *oldVersion = old[@"CFBundleShortVersionString"] ?: UpdaterCurrentVersion();
    if (![info[@"CFBundleIdentifier"] isEqual:@"com.campoyaeh.codex-buddy"] || ![info[@"CFBundleExecutable"] isEqual:@"codex-task-complete-popup"])
        return UpdateError(error, @"Unexpected application identity");
    if (!ValidVersion(version) || !ValidVersion(oldVersion) || !ValidVersion(expected) ||
        UpdaterCompareVersions(version, oldVersion) != NSOrderedDescending || UpdaterCompareVersions(version, expected) == NSOrderedAscending)
        return UpdateError(error, @"Unexpected application version");
    NSString *binary = [candidate stringByAppendingPathComponent:@"Contents/MacOS/codex-task-complete-popup"];
    if (![NSFileManager.defaultManager isExecutableFileAtPath:binary]) return UpdateError(error, @"Missing application executable");
    int status; RunCodeSign(@[@"--verify", @"--deep", @"--strict", candidate], &status);
    if (status) return UpdateError(error, @"Application signature verification failed");
    NSString *team = TeamID(current);
    if (team.length && ![team isEqual:TeamID(candidate)]) return UpdateError(error, @"Application signing team changed");
    return YES;
}
NSDictionary *UpdaterReleaseAssets(NSArray *assets) {
    for (NSDictionary *asset in assets) {
        if (![asset isKindOfClass:NSDictionary.class]) continue;
        NSString *name = asset[@"name"], *url = asset[@"browser_download_url"];
        if (![name isKindOfClass:NSString.class] || ![name hasSuffix:@".dmg"] || ![url isKindOfClass:NSString.class]) continue;
        for (NSDictionary *hash in assets) if ([hash isKindOfClass:NSDictionary.class] && [hash[@"name"] isEqual:[name stringByAppendingString:@".sha256"]] && [hash[@"browser_download_url"] isKindOfClass:NSString.class])
            if (UpdaterValidatedDownloadURL(url) && UpdaterValidatedDownloadURL(hash[@"browser_download_url"])) return @{@"dmg":url, @"sha256":hash[@"browser_download_url"]};
    }
    return @{};
}
void UpdaterAcknowledgeStartup(void) {
    NSArray *args = NSProcessInfo.processInfo.arguments;
    NSUInteger i = [args indexOfObject:@"--update-confirm"], j = [args indexOfObject:@"--update-token"];
    if (i == NSNotFound || j == NSNotFound || i+1>=args.count || j+1>=args.count) return;
    NSString *path = args[i+1], *token = args[j+1];
    if (token.length != 32 || ![path.lastPathComponent isEqual:[@"update-confirm-" stringByAppendingFormat:@"%@.json",token]]) return;
    NSDictionary *ack = @{@"token":token, @"version":UpdaterCurrentVersion(), @"bundle":NSBundle.mainBundle.bundlePath.stringByResolvingSymlinksInPath, @"pid":@(getpid())};
    NSData *data = [NSJSONSerialization dataWithJSONObject:ack options:0 error:NULL];
    [data writeToFile:path options:NSDataWritingAtomic error:NULL];
}

static void ReleaseUpdateResources(NSString *mount, NSString *root) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0), ^{
        if (mount.length) { NSTask *detach=NSTask.new; detach.executableURL=[NSURL fileURLWithPath:@"/usr/bin/hdiutil"]; detach.arguments=@[@"detach",mount,@"-quiet"]; detach.standardOutput=NSFileHandle.fileHandleWithNullDevice;detach.standardError=NSFileHandle.fileHandleWithNullDevice;if([detach launchAndReturnError:NULL]) [detach waitUntilExit]; }
        if (root.length) [NSFileManager.defaultManager removeItemAtPath:root error:NULL];
    });
}

@interface AppUpdater ()
@property(nonatomic, readwrite) BOOL checking;
@property(nonatomic, readwrite) BOOL downloading;
@property(nonatomic, copy, readwrite, nullable) NSString *latestVersion;
@property(nonatomic, copy, readwrite, nullable) NSString *releaseURL;
@property(nonatomic, copy, readwrite, nullable) NSString *dmgURL;
@property(nonatomic, copy, readwrite, nullable) NSString *sha256URL;
@property(nonatomic, copy, readwrite, nullable) NSString *releaseNotes;
@end

@implementation AppUpdater

- (void)notifyStatus:(NSString *)status {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.onStatusChange) self.onStatusChange(status);
    });
}

- (void)checkForUpdatesInteractive:(BOOL)interactive
                        completion:(void (^ _Nullable)(BOOL hasUpdate, NSString * _Nullable latestVersion, NSString * _Nullable message))completion {
    if (self.checking || self.downloading) {
        if (completion) completion(NO, self.latestVersion, @"正在检查或下载更新…");
        return;
    }
    self.checking = YES;
    [self notifyStatus:@"正在检查更新…"];

    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:kGitHubLatestReleaseAPI]];
    req.timeoutInterval = 12.0;
    [req setValue:@"application/vnd.github+json" forHTTPHeaderField:@"Accept"];
    [req setValue:[NSString stringWithFormat:@"CodexBuddy/%@", UpdaterCurrentVersion()] forHTTPHeaderField:@"User-Agent"];

    __weak AppUpdater *weakSelf = self;
    NSURLSessionDataTask *task = [NSURLSession.sharedSession dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            AppUpdater *owner = weakSelf;
            if (!owner) return;
            owner.checking = NO;
            NSHTTPURLResponse *http = [response isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse *)response : nil;
            if (error || !data || (http && http.statusCode != 200)) {
                NSString *msg = http.statusCode == 403
                    ? @"GitHub 接口请求受限，请稍后再试或前往发布页查看"
                    : @"检查更新失败，请检查网络连接";
                [owner notifyStatus:msg];
                if (interactive) {
                    NSAlert *alert = [NSAlert new];
                    alert.messageText = @"无法检查更新";
                    alert.informativeText = msg;
                    [alert addButtonWithTitle:@"打开 GitHub 发布页"];
                    [alert addButtonWithTitle:@"好"];
                    if ([alert runModal] == NSAlertFirstButtonReturn) {
                        [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:kGitHubReleasesPage]];
                    }
                }
                if (completion) completion(NO, nil, msg);
                return;
            }

            NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
            if (![json isKindOfClass:NSDictionary.class] || ![json[@"tag_name"] isKindOfClass:NSString.class]) {
                NSString *msg = @"未解析到有效版本信息";
                [owner notifyStatus:msg];
                if (completion) completion(NO, nil, msg);
                return;
            }

            NSString *latest = StripVersionPrefix(json[@"tag_name"]);
            NSString *current = UpdaterCurrentVersion();
            owner.latestVersion = latest;
            owner.releaseURL = [json[@"html_url"] isKindOfClass:NSString.class] ? json[@"html_url"] : kGitHubReleasesPage;
            owner.releaseNotes = [json[@"body"] isKindOfClass:NSString.class] ? json[@"body"] : @"";
            owner.dmgURL = nil;
            owner.sha256URL = nil;

            NSArray *assets = [json[@"assets"] isKindOfClass:NSArray.class] ? json[@"assets"] : @[];
            NSDictionary *pair = UpdaterReleaseAssets(assets);
            owner.dmgURL = pair[@"dmg"]; owner.sha256URL = pair[@"sha256"];

            BOOL hasUpdate = UpdaterCompareVersions(latest, current) == NSOrderedDescending;
            if (!hasUpdate) {
                NSString *msg = [NSString stringWithFormat:@"已是最新版本（v%@）", current];
                [owner notifyStatus:msg];
                if (interactive) {
                    NSAlert *alert = [NSAlert new];
                    alert.messageText = @"当前已是最新版本";
                    alert.informativeText = [NSString stringWithFormat:@"工头喵 v%@ 已是最新版。", current];
                    [alert addButtonWithTitle:@"好"];
                    [alert runModal];
                }
                if (completion) completion(NO, latest, msg);
                return;
            }

            NSString *msg = [NSString stringWithFormat:@"发现新版本 v%@（当前 v%@）", latest, current];
            [owner notifyStatus:msg];
            if (interactive) {
                [owner promptUserToInstallUpdate];
            }
            if (completion) completion(YES, latest, msg);
        });
    }];
    [task resume];
}

- (void)promptUserToInstallUpdate {
    NSString *notes = self.releaseNotes.length > 0 ? self.releaseNotes : @"包含体验优化与问题修复。";
    if (notes.length > 520) {
        notes = [[notes substringToIndex:520] stringByAppendingString:@"…"];
    }
    NSAlert *alert = [NSAlert new];
    alert.messageText = [NSString stringWithFormat:@"发现新版本 v%@", self.latestVersion ?: @""];
    alert.informativeText = [NSString stringWithFormat:@"当前版本：v%@\n\n更新内容：\n%@", UpdaterCurrentVersion(), notes];
    if (self.dmgURL.length) {
        [alert addButtonWithTitle:@"立即自动更新"];
        [alert addButtonWithTitle:@"前往 GitHub 下载"];
        [alert addButtonWithTitle:@"稍后提醒"];
        NSModalResponse resp = [alert runModal];
        if (resp == NSAlertFirstButtonReturn) {
            [self installAvailableUpdate];
        } else if (resp == NSAlertSecondButtonReturn) {
            [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:self.releaseURL ?: kGitHubReleasesPage]];
        }
    } else {
        [alert addButtonWithTitle:@"前往 GitHub 下载"];
        [alert addButtonWithTitle:@"稍后提醒"];
        if ([alert runModal] == NSAlertFirstButtonReturn) {
            [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:self.releaseURL ?: kGitHubReleasesPage]];
        }
    }
}

- (void)installAvailableUpdate {
    if (self.downloading) return;
    NSURL *dmgURL=UpdaterValidatedDownloadURL(self.dmgURL);
    NSURL *shaURL=UpdaterValidatedDownloadURL(self.sha256URL);
    if (!dmgURL || !shaURL) {
        [self notifyStatus:@"缺少完整更新校验资料，请前往发布页手动下载"]; return;
    }
    self.downloading = YES;
    [self notifyStatus:[NSString stringWithFormat:@"正在下载 v%@ 安装包…", self.latestVersion ?: @""]];

    __weak AppUpdater *weakSelf = self;
    NSURLSessionDownloadTask *dl = [NSURLSession.sharedSession downloadTaskWithURL:dmgURL completionHandler:^(NSURL *location, NSURLResponse *response, NSError *error) {
        AppUpdater *owner = weakSelf;
        if (!owner) return;
        NSHTTPURLResponse *http = [response isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse *)response : nil;
        if (error || !location || (http && http.statusCode != 200)) {
            dispatch_async(dispatch_get_main_queue(), ^{
                owner.downloading = NO;
                [owner notifyStatus:@"下载更新失败，请重试或前往 GitHub 下载"];
                NSAlert *alert = [NSAlert new];
                alert.messageText = @"下载更新失败";
                alert.informativeText = error.localizedDescription ?: @"网络连接中断，是否打开 GitHub 发布页手动下载？";
                [alert addButtonWithTitle:@"打开 GitHub 发布页"];
                [alert addButtonWithTitle:@"取消"];
                if ([alert runModal] == NSAlertFirstButtonReturn) {
                    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:owner.releaseURL ?: kGitHubReleasesPage]];
                }
            });
            return;
        }

        NSString *tempRoot = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"codex-buddy-update-%@", NSUUID.UUID.UUIDString]];
        NSFileManager *fm = NSFileManager.defaultManager;
        [fm createDirectoryAtPath:tempRoot withIntermediateDirectories:YES attributes:nil error:NULL];
        NSString *dmgPath = [tempRoot stringByAppendingPathComponent:@"update.dmg"];
        NSError *moveErr = nil;
        if (![fm moveItemAtPath:location.path toPath:dmgPath error:&moveErr]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                owner.downloading = NO;
                [owner notifyStatus:@"保存安装包失败"];
            });
            return;
        }

        // Fail closed: an unavailable checksum never authorizes replacement.
        { // Unconditional checksum verification after both URLs passed validation.
            NSString *shaText = [NSString stringWithContentsOfURL:shaURL encoding:NSUTF8StringEncoding error:NULL];
            if (!UpdaterVerifySHA256File(dmgPath, shaText, NULL)) {
                [fm removeItemAtPath:tempRoot error:NULL];
                dispatch_async(dispatch_get_main_queue(), ^{
                    owner.downloading = NO;
                    [owner notifyStatus:@"安装包校验失败，已取消更新"];
                    NSAlert *alert = [NSAlert new];
                    alert.messageText = @"安装包校验失败";
                    alert.informativeText = @"下载的 DMG SHA-256 校验未通过，为安全起见已取消自动安装。";
                    [alert addButtonWithTitle:@"好"];
                    [alert runModal];
                });
                return;
            }
        }

        [owner notifyStatus:@"正在解压并验证安装包…"];
        NSString *mountPoint = [tempRoot stringByAppendingPathComponent:@"mount"];
        [fm createDirectoryAtPath:mountPoint withIntermediateDirectories:YES attributes:nil error:NULL];
        NSTask *attach = [NSTask new];
        attach.executableURL = [NSURL fileURLWithPath:@"/usr/bin/hdiutil"];
        attach.arguments = @[@"attach", @"-nobrowse", @"-readonly", @"-mountpoint", mountPoint, dmgPath];
        attach.standardOutput = NSFileHandle.fileHandleWithNullDevice;
        attach.standardError = NSFileHandle.fileHandleWithNullDevice;
        if (![attach launchAndReturnError:NULL]) {
            ReleaseUpdateResources(mountPoint,tempRoot);
            dispatch_async(dispatch_get_main_queue(), ^{
                owner.downloading = NO;
                [owner notifyStatus:@"挂载 DMG 失败"];
            });
            return;
        }
        [attach waitUntilExit];

        NSString *sourceApp = [mountPoint stringByAppendingPathComponent:@"工头喵.app"];
        if (attach.terminationStatus != 0 || ![fm fileExistsAtPath:sourceApp]) {
            ReleaseUpdateResources(mountPoint,tempRoot);
            dispatch_async(dispatch_get_main_queue(), ^{
                owner.downloading = NO;
                [owner notifyStatus:@"安装包中未找到工头喵.app"];
            });
            return;
        }

        NSString *currentBundle = NSBundle.mainBundle.bundlePath;
        BOOL isAppBundle = [currentBundle hasSuffix:@".app"];
        NSString *parentDir = currentBundle.stringByDeletingLastPathComponent;
        BOOL canReplaceInPlace = isAppBundle && [fm isWritableFileAtPath:parentDir] && [fm isWritableFileAtPath:currentBundle];

        if (!canReplaceInPlace) {
            // Fall back to opening the DMG so the user can drag into /Applications
            NSTask *detach = [NSTask new];
            detach.executableURL = [NSURL fileURLWithPath:@"/usr/bin/hdiutil"];
            detach.arguments = @[@"detach", mountPoint, @"-quiet"];
            [detach launchAndReturnError:NULL];
            [detach waitUntilExit];
            dispatch_async(dispatch_get_main_queue(), ^{
                owner.downloading = NO;
                [owner notifyStatus:@"已下载 DMG，请在打开的窗口中拖入「应用程序」"];
                [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:dmgPath]];
            });
            return;
        }

        NSError *validationError = nil;
        if (!UpdaterValidateAppBundle(sourceApp, currentBundle, owner.latestVersion, &validationError)) {
            ReleaseUpdateResources(mountPoint,tempRoot);
            dispatch_async(dispatch_get_main_queue(), ^{ owner.downloading = NO; [owner notifyStatus:validationError.localizedDescription]; });
            return;
        }
        NSString *helperSource = [NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"update_apply.py"];
        NSString *helper = [tempRoot stringByAppendingPathComponent:@"update_apply.py"];
        if (![fm copyItemAtPath:helperSource toPath:helper error:NULL]) {
            ReleaseUpdateResources(mountPoint,tempRoot);
            dispatch_async(dispatch_get_main_queue(), ^{ owner.downloading = NO; [owner notifyStatus:@"缺少更新事务程序，请手动下载"]; }); return;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            NSTask *apply = [NSTask new]; apply.executableURL = [NSURL fileURLWithPath:@"/usr/bin/python3"];
            apply.arguments = @[helper, sourceApp, currentBundle, [NSString stringWithFormat:@"%d",getpid()], mountPoint, tempRoot];
            apply.standardOutput = NSFileHandle.fileHandleWithNullDevice; apply.standardError = NSFileHandle.fileHandleWithNullDevice;
            owner.downloading = NO;
            if ([apply launchAndReturnError:NULL]) { [owner notifyStatus:@"正在安装更新并等待启动确认…"]; [NSApp terminate:nil]; }
            else { ReleaseUpdateResources(mountPoint,tempRoot); [owner notifyStatus:@"启动更新事务失败"]; }
        });

    }];
    [dl resume];
}

@end
