#import <Foundation/Foundation.h>
FOUNDATION_EXPORT NSNotificationName const SettingsStoreDidChangeNotification;
@interface SettingsStore : NSObject
@property(nonatomic, readonly) NSMutableDictionary *mutableSettings;
@property(nonatomic, readonly) NSString *path;
@property(nonatomic, readonly) NSError *lastSaveError;
- (instancetype)initWithDirectory:(NSString *)directory;
- (BOOL)saveForKey:(NSString *)key error:(NSError **)error;
@end
