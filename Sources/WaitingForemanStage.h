#import <AppKit/AppKit.h>

CGFloat ForemanStageHeightForMascot(NSString *mascotID);
CGFloat ForemanStageHeightForWidth(NSString *mascotID, CGFloat width);

@interface WaitingForemanStage : NSView
- (instancetype)initWithFrame:(NSRect)frame mascotID:(NSString *)mascotID;
@property(nonatomic,copy) NSString *mascotID;
@property(nonatomic,readonly,copy) NSString *message;
@property(nonatomic) BOOL settingsPreview;
- (void)nextPair:(id)sender;
- (void)syncPlayback:(NSNotification *)notification;
@end
