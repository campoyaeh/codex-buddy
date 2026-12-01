#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString *UpdaterCurrentVersion(void);
FOUNDATION_EXPORT NSComparisonResult UpdaterCompareVersions(NSString *a, NSString *b);

FOUNDATION_EXPORT NSURL * _Nullable UpdaterValidatedDownloadURL(NSString * _Nullable text);
FOUNDATION_EXPORT BOOL UpdaterVerifySHA256File(NSString *filePath, NSString * _Nullable text, NSError **error);
FOUNDATION_EXPORT BOOL UpdaterValidateAppBundle(NSString *candidate, NSString *current, NSString *expected, NSError **error);
FOUNDATION_EXPORT NSDictionary *UpdaterReleaseAssets(NSArray *assets);
FOUNDATION_EXPORT void UpdaterAcknowledgeStartup(void);

@interface AppUpdater : NSObject
@property(nonatomic, readonly) BOOL checking;
@property(nonatomic, readonly) BOOL downloading;
@property(nonatomic, copy, readonly, nullable) NSString *latestVersion;
@property(nonatomic, copy, readonly, nullable) NSString *releaseURL;
@property(nonatomic, copy, readonly, nullable) NSString *dmgURL;
@property(nonatomic, copy, readonly, nullable) NSString *sha256URL;
@property(nonatomic, copy, readonly, nullable) NSString *releaseNotes;
@property(nonatomic, copy, nullable) void (^onStatusChange)(NSString *status);

- (void)checkForUpdatesInteractive:(BOOL)interactive
                        completion:(void (^ _Nullable)(BOOL hasUpdate, NSString * _Nullable latestVersion, NSString * _Nullable message))completion;
- (void)installAvailableUpdate;
@end

NS_ASSUME_NONNULL_END
