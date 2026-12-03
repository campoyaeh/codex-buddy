#import "SettingsStore.h"
#import "InputMirror.h"
#include <math.h>
NSNotificationName const SettingsStoreDidChangeNotification = @"CodexBuddy.SettingsStoreDidChange";
@implementation SettingsStore
- (instancetype)initWithDirectory:(NSString *)directory {
    if ((self = [super init])) {
        _path = [directory stringByAppendingPathComponent:@"settings.json"];
        _mutableSettings = [@{@"enabled":@YES,@"duration":@4,@"intensity":@0.8,@"palette":@0,@"allScreens":@NO,
            @"style":@(-1),@"styleVersion":@3,@"showStatusItem":@YES,@"mascotID":@"foreman",@"avatarRemoveBg":@YES,
            @"customAvatarName":@"我的头像",@"theme":@0,@"suppressAntigravityPermissionPrompt":@NO,
            @"inputMirrorEnabled":@NO,@"inputMirrorStyle":@(InputMirrorStylePrinter),@"inputMirrorExcludeIDEs":@NO,@"autoCollapsePanel":@NO,
            @"doNotDisturb":@NO,@"hideUninstalledSources":@NO,@"disabledProviders":@[],@"settingsSchemaVersion":@1} mutableCopy];
        NSData *data = [NSData dataWithContentsOfFile:_path];
        NSDictionary *saved = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
        if (![saved isKindOfClass:NSDictionary.class]) saved = @{};
        // Preserve unknown additive keys while validating the established keys by type.
        for (NSString *key in saved) if (!_mutableSettings[key]) _mutableSettings[key] = saved[key];
        for (NSString *key in _mutableSettings.allKeys) {
            id current = _mutableSettings[key], value = saved[key];
            if (([current isKindOfClass:NSNumber.class] && [value isKindOfClass:NSNumber.class]) ||
                ([current isKindOfClass:NSString.class] && [value isKindOfClass:NSString.class] && [value length])) _mutableSettings[key] = value;
        }
        if ([saved[@"disabledProviders"] isKindOfClass:NSArray.class]) {
            NSPredicate *strings = [NSPredicate predicateWithBlock:^BOOL(id value, NSDictionary *bindings) { return [value isKindOfClass:NSString.class]; }];
            _mutableSettings[@"disabledProviders"] = [saved[@"disabledProviders"] filteredArrayUsingPredicate:strings];
        }
        double duration = [_mutableSettings[@"duration"] doubleValue], intensity = [_mutableSettings[@"intensity"] doubleValue];
        _mutableSettings[@"duration"] = @(isfinite(duration) ? MIN(4,MAX(1,duration)) : 4);
        _mutableSettings[@"intensity"] = @(isfinite(intensity) ? MIN(1.3,MAX(0.4,intensity)) : 0.8);
        _mutableSettings[@"palette"] = @([_mutableSettings[@"palette"] integerValue] == 1 ? 1 : 0);
        NSInteger version = [saved[@"styleVersion"] respondsToSelector:@selector(integerValue)] ? [saved[@"styleVersion"] integerValue] : 0;
        NSInteger style = [_mutableSettings[@"style"] integerValue];
        _mutableSettings[@"style"] = @((style>=0 && style<10 && (version==3 || (version==2 && style>0 && style<5))) ? style : -1);
        _mutableSettings[@"styleVersion"] = @3; _mutableSettings[@"settingsSchemaVersion"] = @1;
        NSInteger theme = [_mutableSettings[@"theme"] integerValue];
        if (theme<0 || theme>2) _mutableSettings[@"theme"] = @0;
    }
    return self;
}
- (BOOL)saveForKey:(NSString *)key error:(NSError **)error {
    NSError *failure = nil;
    BOOL ok = [NSFileManager.defaultManager createDirectoryAtPath:_path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0700} error:&failure];
    NSData *data = ok ? [NSJSONSerialization dataWithJSONObject:_mutableSettings options:NSJSONWritingPrettyPrinted error:&failure] : nil;
    ok = data && [data writeToFile:_path options:NSDataWritingAtomic error:&failure];
    if (ok) [NSFileManager.defaultManager setAttributes:@{NSFilePosixPermissions:@0600} ofItemAtPath:_path error:NULL];
    _lastSaveError = failure;
    if (error) *error = failure;
    if (ok) [NSNotificationCenter.defaultCenter postNotificationName:SettingsStoreDidChangeNotification object:self userInfo:@{@"key":key ?: @""}];
    return ok;
}
@end
