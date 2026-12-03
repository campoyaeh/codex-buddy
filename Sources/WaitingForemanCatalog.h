#import <Foundation/Foundation.h>

NSArray<NSString *> *ForemanWaitingMessages(void);

// Draw every index once per bag, including a no-repeat guard at bag boundaries.
@interface ForemanShuffleBag : NSObject
- (instancetype)initWithCount:(NSUInteger)count random:(uint32_t (^)(uint32_t upperBound))random;
- (NSUInteger)nextIndex;
@end

// Clip names are in presentation order in the built-in partner catalog.
NSDictionary<NSString *, NSArray<NSString *> *> *PartnerMotionCatalog(void);
NSArray<NSString *> *PartnerWaitingMessages(NSString *mascotID);
// Atlas dimensions and exposure sheet. Missing/invalid entries use legacy playback.
NSDictionary *PartnerClipSpec(NSString *clip);
NSDictionary *ValidatedPartnerClipSpec(id raw, NSString *clip);
// Runtime exposures retain the authored poses and shorten repeated holds.
NSArray<NSNumber *> *PartnerPlaybackSchedule(NSDictionary *spec);
