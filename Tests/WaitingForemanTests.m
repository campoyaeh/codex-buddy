// Included by the isolated native test host, which owns the TaskPanel entry point.
#import "WaitingForemanCatalog.h"

@interface WaitingForemanStage (TimingTests)
- (NSTimeInterval)pairDuration;
- (NSTimeInterval)clipDuration;
- (void)showIntro:(id)frame forClip:(NSString *)clip generation:(NSUInteger)generation;
- (void)automaticPair:(NSTimer *)timer;
- (NSDictionary *)clipSpecForClip:(NSString *)clip;
- (void)installSheet:(id)sheet;
@end
@interface CelebrationController (OffscreenPartnerPreviewTests)
- (NSViewController *)buildPartnerPreviewController;
- (void)changePreviewPartner:(NSPopUpButton *)picker;
@end

@interface ForemanTestPanel : FloatingPanel
@property BOOL playbackVisible;
@end
@implementation ForemanTestPanel
- (BOOL)isVisible { return self.playbackVisible; }
- (void)orderWindow:(NSWindowOrderingMode)mode relativeTo:(NSInteger)windowNumber {
    self.playbackVisible = mode != NSWindowOut;
    if (self.orderingChanged) self.orderingChanged();
}
- (void)orderOut:(id)sender { [self orderWindow:NSWindowOut relativeTo:0]; }
- (NSWindowOcclusionState)occlusionState { return self.playbackVisible ? NSWindowOcclusionStateVisible : 0; }
@end
@interface ForemanTestStage : WaitingForemanStage
@property BOOL reduced;
@end
@implementation ForemanTestStage
- (BOOL)reduceMotion { return self.reduced; }
@end
@interface ForemanStoryTestStage : ForemanTestStage
@property(copy) NSDictionary *storySpec;
@end
@implementation ForemanStoryTestStage
- (NSDictionary *)clipSpecForClip:(NSString *)clip {
    return self.storySpec ?: [super clipSpecForClip:clip];
}
@end
@interface ForemanTestController : PanelController
@property(copy) NSString *opened;
@end
@implementation ForemanTestController
- (void)openTaskWithID:(NSString *)threadID row:(NSView *)row { self.opened = threadID; }
@end

static void SaveForemanView(NSView *view, NSString *path) {
    [view displayIfNeeded];
    [(view.window.effectiveAppearance ?: NSAppearance.currentAppearance) performAsCurrentDrawingAppearance:^{
        NSBitmapImageRep *rep = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
        [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
        NSCAssert([[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES], @"save offscreen artwork");
    }];
}

static NSData *ForemanTilePixels(CGImageRef sheet, NSUInteger index, NSUInteger cols, NSUInteger width, NSUInteger height) {
    CGImageRef tile=CGImageCreateWithImageInRect(sheet,CGRectMake((index%cols)*width,(index/cols)*height,width,height));
    NSMutableData *pixels=[NSMutableData dataWithLength:width*height*4];
    CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx=CGBitmapContextCreate(pixels.mutableBytes,width,height,8,width*4,space,kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    NSCAssert(tile && ctx,@"story pixel decode");
    CGContextDrawImage(ctx,CGRectMake(0,0,width,height),tile);CGContextRelease(ctx);CGImageRelease(tile);
    return pixels;
}
static void CheckStoryPixels(CGImageRef sheet, NSDictionary *spec, NSString *clip, BOOL human) {
    NSUInteger width=human ? 250 : 160, height=human ? 200 : 128, cols=[spec[@"cols"] unsignedIntegerValue];
    NSArray *schedule=spec[@"schedule"];
    NSCAssert(schedule.count==240 && [schedule.firstObject unsignedIntegerValue]==0,@"story starts on canonical first exposure");
    NSData *first=ForemanTilePixels(sheet,0,cols,width,height);
    NSData *last=ForemanTilePixels(sheet,[schedule.lastObject unsignedIntegerValue],cols,width,height);
    NSCAssert([first isEqual:last],@"%@ has a pixel-identical loop seam",clip);
    NSMutableSet *seen=[NSMutableSet set];
    for (NSNumber *index in schedule) {
        if ([seen containsObject:index]) continue;
        [seen addObject:index];
        NSData *data=ForemanTilePixels(sheet,index.unsignedIntegerValue,cols,width,height);
        const uint8_t *bytes=data.bytes;NSUInteger haze=0;
        for (NSInteger y=2;y<(NSInteger)height-2;y++) for (NSInteger x=2;x<(NSInteger)width-2;x++) {
            uint8_t alpha=bytes[(y*width+x)*4+3];
            if (alpha<40 || alpha>=190) continue;
            BOOL solid=NO;
            for (NSInteger dy=-2;dy<=2 && !solid;dy++) for (NSInteger dx=-2;dx<=2;dx++)
                if(bytes[((y+dy)*width+x+dx)*4+3]>=190) { solid=YES;break; }
            if(!solid) haze++;
        }
        NSCAssert(haze<80,@"%@ cell %@ detached translucent ghost (%lu pixels)",clip,index,(unsigned long)haze);
    }
    NSCAssert(seen.count>=(human ? 32u : 25u),@"%@ contains the authored minimum of different story exposures",clip);
    if(human) {
        NSString *path=MascotArtworkPath([clip stringByAppendingString:@"-intro.webp"]);
        CGImageSourceRef source=CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path],NULL);
        CGImageRef intro=source ? CGImageSourceCreateImageAtIndex(source,0,NULL) : NULL;
        NSCAssert(intro && CGImageGetWidth(intro)==4000 && CGImageGetHeight(intro)==200,@"human cold intro is one row");
        NSCAssert([first isEqual:ForemanTilePixels(intro,0,16,width,height)],@"%@ intro matches first story exposure",clip);
        if(intro) CGImageRelease(intro);if(source) CFRelease(source);
    }
}

static NSArray *PoseChanges(NSArray *schedule) {
    NSMutableArray *changes = [NSMutableArray new];
    for (NSNumber *cell in schedule)
        if (![changes.lastObject isEqual:cell]) [changes addObject:cell];
    return changes;
}
static void CheckWaitingForeman(void) {
    NSArray *example = @[@0,@0,@0,@1,@1,@2,@2,@2,@2,@2,@3,@0,@0,@0,@0,@0,@0,@0];
    NSArray *expected = @[@0,@0,@1,@1,@2,@2,@2,@3,@0,@0,@0,@0,@0,@0];
    NSCAssert([PartnerPlaybackSchedule(@{@"schedule":example}) isEqual:expected], @"compress long holds and preserve short actions");
    NSCAssert(PartnerPlaybackSchedule(@{})==nil, @"legacy atlas has no exposure schedule");
    NSMutableArray *fiveBeats = [NSMutableArray new];
    for (NSUInteger i=0; i<240; i++) [fiveBeats addObject:@(((i+4)/8)%30)];
    NSDictionary *authored = @{@"fps":@24, @"cyclesPerPair":@1, @"schedule":fiveBeats};
    NSCAssert([PartnerPlaybackSchedule(authored) isEqual:fiveBeats], @"preserve all five authored two-second beats");
    NSMutableArray *badHold = [fiveBeats mutableCopy];
    for (NSUInteger i=48; i<68; i++) badHold[i]=@1;
    NSCAssert(PartnerPlaybackSchedule(@{@"schedule":badHold}).count<240, @"abnormal 20-frame rest still receives pacing protection");

    [NSApplication sharedApplication];
    NSDictionary *legacySpec=PartnerClipSpec(nil);
    for (id invalid in @[@[], @{@"cols":@0}, @{@"cols":@16,@"rows":@8,@"fps":@24,@"cyclesPerPair":@2,@"schedule":@[@128]},
        @{@"cols":@16,@"rows":@8,@"fps":@0,@"cyclesPerPair":@2},
        @{@"cols":@16,@"rows":@8,@"fps":@YES,@"cyclesPerPair":@2},
        @{@"cols":@16,@"rows":@8,@"fps":@24,@"cyclesPerPair":@2,@"schedule":@[@1,@0]},
        @{@"cols":@16,@"rows":@8,@"fps":@24,@"cyclesPerPair":@2,@"schedule":@[@0,@YES]}])
        NSCAssert([ValidatedPartnerClipSpec(invalid,nil) isEqual:legacySpec], @"invalid story data uses safe legacy playback");
    WaitingForemanStage *cold = [[WaitingForemanStage alloc] initWithFrame:NSMakeRect(0,0,360,100) mascotID:@"avatar_sunny"];
    CALayer *coldSprite = [cold valueForKey:@"spriteLayer"];
    NSCAssert(![coldSprite animationForKey:@"frames"] && ![cold valueForKey:@"timer"], @"first-frame placeholder is stationary");
    [(NSOperationQueue *)[cold valueForKey:@"decoder"] waitUntilAllOperationsAreFinished];
    WaitingForemanStage *warm = [[WaitingForemanStage alloc] initWithFrame:cold.frame mascotID:@"avatar_sunny"];
    CALayer *warmSprite = [warm valueForKey:@"spriteLayer"];
    id placeholder = warmSprite.contents;
    CGImageRef intro = (__bridge CGImageRef)placeholder;
    NSCAssert(intro && CGImageGetWidth(intro)==250 && CGImageGetHeight(intro)==200 &&
              CGRectEqualToRect(warmSprite.contentsRect,CGRectMake(0,0,1,1)), @"warm start immediately displays the detached first cell");
    NSDate *ready = [NSDate dateWithTimeIntervalSinceNow:3];
    while (![warm valueForKey:@"displayedClip"] && ready.timeIntervalSinceNow>0)
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.005]];
    id sheet = warmSprite.contents;
    NSCAssert(sheet != placeholder && [warm valueForKey:@"displayedClip"] &&
              [ForemanTilePixels(intro,0,1,250,200) isEqual:ForemanTilePixels((__bridge CGImageRef)sheet,0,16,250,200)], @"full sheet and placeholder have the same opening pixels");
    [warm showIntro:placeholder forClip:[warm valueForKey:@"clip"] generation:[[warm valueForKey:@"loadGeneration"] unsignedIntegerValue]];
    NSCAssert(warmSprite.contents == sheet, @"late intro cannot overwrite the installed sheet");
    NSString *upcoming = [cold valueForKey:@"upcomingClip"];
    [cold nextPair:nil];
    NSCAssert([[cold valueForKey:@"displayedClip"] isEqual:upcoming], @"prefetched action switches in the same event");
    NSArray *messages = ForemanWaitingMessages();
    NSCAssert(messages.count == 100 && [NSSet setWithArray:messages].count == 100, @"100 unique reminders");
    for (NSString *s in messages) NSCAssert(s.length >= 12 && s.length <= 28, @"compact reminder");
    for (NSNumber *size in @[@2, @([PartnerMotionCatalog()[@"foreman"] count]), @(messages.count)]) {
        ForemanShuffleBag *bag = [[ForemanShuffleBag alloc] initWithCount:size.unsignedIntegerValue random:^uint32_t(uint32_t n) { return n-1; }];
        NSUInteger last = NSNotFound;
        for (int round=0; round<3; round++) {
            NSMutableSet *draws = [NSMutableSet set];
            for (int i=0; i<size.intValue; i++) {
                NSUInteger n = [bag nextIndex];
                NSCAssert(last != n && n<size.unsignedIntegerValue, @"no adjacent duplicate across cycles");
                [draws addObject:@(n)]; last = n;
            }
            NSCAssert(draws.count == size.unsignedIntegerValue, @"each bag covers every entry");
        }
    }
    ForemanTestController *owner = [ForemanTestController new];
    owner.preview = YES;
    ForemanTestPanel *panel = [[ForemanTestPanel alloc] initWithContentRect:NSMakeRect(0,0,360,180) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    owner.panel = panel;
    owner.settingsStore = [[SettingsStore alloc] initWithDirectory:DataDirectory()];
    owner.foremanStage = [[ForemanTestStage alloc] initWithFrame:NSMakeRect(0,0,360,ForemanStageHeightForMascot(@"foreman"))];
    ForemanTestStage *stage = (id)owner.foremanStage;
    ForemanTestPanel *roof = [[ForemanTestPanel alloc] initWithContentRect:stage.bounds styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    roof.contentView = stage;
    roof.opaque = NO; roof.backgroundColor = NSColor.clearColor;
    owner.foremanWindow = roof;
    panel.playbackVisible = YES;
    [owner rebuild];
    NSCAssert(!roof.parentWindow, @"no waiting tasks");
    NSDictionary *child = @{@"id":@"child",@"title":@"选择图标颜色",@"status":@"waiting"};
    NSDictionary *parent = @{@"id":@"parent",@"title":@"绘制桌面图标",@"status":@"running",@"subtasks":@[child]};
    NSDictionary *other = @{@"id":@"other",@"title":@"确认清单顺序",@"status":@"waiting"};
    owner.tasks = @[parent,other]; [owner rebuild];
    NSCAssert(roof.parentWindow == panel && ![stage isDescendantOf:panel.contentView], @"independent rooftop");
    NSCAssert(NSMinY(roof.frame) == NSMaxY(panel.frame) && NSMinX(roof.frame)==NSMinX(panel.frame), @"paws above panel top");
    NSCAssert(NSEqualSizes(panel.frame.size, NSMakeSize(264,100)) && NSWidth(roof.frame)==264 &&
              !panel.canBecomeKeyWindow, @"two compact rows, matching rooftop and no keyboard focus");
    NSButton *count = nil, *change = nil;
    for (NSView *view in panel.contentView.subviews) if ([view isKindOfClass:NSButton.class]) {
        NSButton *button = (id)view;
        if (button.action == @selector(openFirstWaitingTask:)) count = button;
        if (button.action == @selector(nextPair:)) change = button;
    }
    NSCAssert([count.accessibilityLabel containsString:@"待输入 2"] && [count.title isEqual:@"2 ›"], @"count includes folded child");
    [NSApp sendAction:count.action to:count.target from:count];
    NSCAssert([owner.opened isEqual:@"child"], @"opens first waiting child");
    NSString *old = stage.message;
    [NSApp sendAction:change.action to:change.target from:change];
    NSCAssert(![stage.message isEqual:old], @"avatar changes pair");
    old = stage.message; [owner rebuild];
    NSCAssert([stage.message isEqual:old], @"refresh preserves pair");
    NSDate *playbackDeadline = [NSDate dateWithTimeIntervalSinceNow:3];
    while ((![[stage valueForKey:@"displayedClip"] isEqual:[stage valueForKey:@"clip"]] || ![stage valueForKey:@"timer"]) && playbackDeadline.timeIntervalSinceNow>0)
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.005]];
    [(NSOperationQueue *)[stage valueForKey:@"decoder"] waitUntilAllOperationsAreFinished];
    NSCAssert([[stage valueForKey:@"timer"] isValid], @"animates when full sheet is ready and visible");
    NSCAssert(fabs(stage.pairDuration-5)<.0001 && fabs(stage.clipDuration-5)<.0001, @"automatic changes align to one five-second story");
    CALayer *timingSprite = [stage valueForKey:@"spriteLayer"];
    [stage setValue:@([timingSprite convertTime:CACurrentMediaTime() fromLayer:nil]-.5) forKey:@"clipStart"];
    [stage automaticPair:nil];
    NSCAssert([stage.message isEqual:old] && [[stage valueForKey:@"timer"] isValid], @"late timer waits for neutral boundary");
    [stage setValue:@([timingSprite convertTime:CACurrentMediaTime() fromLayer:nil]-stage.pairDuration) forKey:@"clipStart"];
    [(NSTimer *)[stage valueForKey:@"timer"] fire];
    NSCAssert(![stage.message isEqual:old], @"cycles on the full-loop deadline");
    stage.reduced = YES;
    [NSWorkspace.sharedWorkspace.notificationCenter postNotificationName:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification object:nil];
    NSCAssert(![stage valueForKey:@"timer"], @"reduced motion stops playback");
    stage.reduced = NO;
    [panel orderOut:nil];
    NSCAssert(!roof.parentWindow && !roof.visible && ![stage valueForKey:@"timer"], @"order-out detaches stage");
    [panel orderWindow:NSWindowAbove relativeTo:0];
    NSCAssert(roof.parentWindow == panel && roof.visible, @"reopens on same parent");
    NSMutableSet *allIDs = [NSMutableSet set];
    NSMutableArray *partners = [MascotCatalog() mutableCopy]; [partners addObjectsFromArray:PresetAvatarCatalog()];
    NSString *proof = NSProcessInfo.processInfo.environment[@"FOREMAN_PROOF_DIR"];
    NSSet *propActions = [NSSet setWithArray:@[@"stamp",@"trophy",@"pompom",@"podium",@"flamingo",@"chair",@"net",@"returnkey",@"slalom",@"paddle",@"parcels",@"scarf"]];
    NSMutableSet *playedProps = [NSMutableSet set];
    NSUInteger clips = 0;
    stage.mascotID = @"avatar_sunny"; // Start the catalog check with a fresh foreman shuffle bag.
    for (NSDictionary *partner in partners) {
        NSString *role = partner[@"id"];
        [allIDs addObject:role];
        NSString *portrait = partner[@"artwork"] ?: partner[@"image"];
        NSString *path = MascotArtworkPath(portrait);
        NSData *original = [NSData dataWithContentsOfFile:[@"assets/avatars" stringByAppendingPathComponent:portrait]];
        NSCAssert([path.stringByDeletingLastPathComponent.lastPathComponent isEqual:@"avatars"] &&
                  original && [original isEqual:[NSData dataWithContentsOfFile:path]],
                  @"%@ resolves the original single portrait, including in standalone previews", role);
        owner.settingsStore.mutableSettings[@"mascotID"] = role;
        [owner rebuild];
        NSCAssert([stage.mascotID isEqual:role], @"settings selection reaches rooftop");
        BOOL human = partner[@"image"] && ![role isEqual:@"avatar_foldcat"];
        CGFloat expectedHeight = human ? 74 : 46;
        CALayer *actor = [stage valueForKey:@"spriteLayer"];
        CGFloat bubbleX = [[stage valueForKey:@"bubbleOriginX"] doubleValue];
        NSCAssert(bubbleX == (human ? 106.5 : 94), @"speech bubble follows the selected actor");
        NSCAssert(NSHeight(roof.frame) == expectedHeight && NSHeight(stage.bounds) == expectedHeight &&
                  NSHeight(actor.frame) == expectedHeight && NSWidth(actor.frame) == expectedHeight * 1.25 &&
                  NSContainsRect(stage.bounds, actor.frame) && NSMaxX(actor.frame) < bubbleX - 6,
                  @"%@ has a proportional full-body frame inside the rooftop and clear of the speech bubble", role);
        NSArray *lines = PartnerWaitingMessages(role);
        NSCAssert(lines.count == 100 && [NSSet setWithArray:lines].count == 100, @"hundred distinct messages per partner");
        for (NSString *line in lines) {
            NSSize maxSize = NSMakeSize(NSWidth(stage.bounds)-bubbleX-24,100);
            CGFloat textHeight = ceil([line boundingRectWithSize:maxSize
                options:NSStringDrawingUsesLineFragmentOrigin|NSStringDrawingUsesFontLeading
                attributes:@{NSFontAttributeName:[NSFont systemFontOfSize:11 weight:NSFontWeightMedium]}].size.height);
            NSCAssert(textHeight + 14 <= NSHeight(stage.bounds), @"Compact bubble fits %@ message %@",role,line);
        }
        NSMutableSet *seen = [NSMutableSet set];
        NSUInteger count = PartnerMotionCatalog()[role].count;
        NSCAssert(count == ([role isEqual:@"foreman"] ? 3 : 2), @"role has its own motions");
        for (NSUInteger i=0;i<count;i++) {
            NSString *clip = [stage valueForKey:@"clip"];
            [seen addObject:clip];
            if (human) {
                NSString *prefix = [NSString stringWithFormat:@"motion-%@-",role];
                NSCAssert([clip hasPrefix:prefix], @"waiting action uses the selected actor");
                [playedProps addObject:[clip substringFromIndex:prefix.length]];
            }
            // Let the actual off-main decoder publish the selected sheet.
            NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:2];
            CALayer *sprite = [stage valueForKey:@"spriteLayer"];
            while (![[stage valueForKey:@"displayedClip"] isEqual:clip] && deadline.timeIntervalSinceNow>0)
                [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.005]];
            NSCAssert([[stage valueForKey:@"displayedClip"] isEqual:clip], @"decoded current clip %@", clip);
            CAKeyframeAnimation *frames = (id)[sprite animationForKey:@"frames"];
            NSDictionary *spec=PartnerClipSpec(clip);NSArray *schedule=spec[@"schedule"];
            NSUInteger cols=[spec[@"cols"] unsignedIntegerValue], rows=[spec[@"rows"] unsignedIntegerValue];
            NSArray *playback = PartnerPlaybackSchedule(spec);
            NSCAssert(schedule.count==240 && [playback isEqual:schedule] && frames.values.count==241 &&
                      fabs(frames.duration-5)<.0001 && fabs(stage.pairDuration-5)<.0001,
                      @"all five one-second phases play once before the next story");
            NSCAssert([PoseChanges(playback) isEqual:PoseChanges(schedule)] && [playback.firstObject isEqual:@0] &&
                      [playback.lastObject isEqual:@0], @"every authored pose change survives in the same order");
            NSUInteger longest = 0, head = 0, tail = 0, run = 0; NSNumber *previousCell = nil;
            for (NSNumber *cell in playback) {
                run = [previousCell isEqual:cell] ? run+1 : 1;
                longest = MAX(longest,run);
                previousCell = cell;
            }
            while (head<playback.count && [playback[head] isEqual:@0]) head++;
            while (tail<playback.count && [playback[playback.count-1-tail] isEqual:@0]) tail++;
            NSCAssert(longest<=8 && head+tail<=8, @"all holds including the loop seam fit eight ticks");
            NSCAssert([spec[@"fps"] integerValue]==48 && cols==16 && rows>=1 && rows<=8 && [spec[@"cyclesPerPair"] integerValue]==1,@"formal story metadata");
            for(NSUInteger tick=0;tick<playback.count;tick++) {
                NSUInteger index=[playback[tick] unsignedIntegerValue];
                NSRect expected=NSMakeRect((double)(index%cols)/cols,(double)(rows-1-index/cols)/rows,1./cols,1./rows);
                NSCAssert(NSEqualRects([frames.values[tick] rectValue],expected),@"story schedule maps authored top-down atlas cells");
            }
            CGImageRef sheet = (__bridge CGImageRef)sprite.contents;
            NSCAssert(sheet && CGImageGetWidth(sheet)==(human ? 250 : 160)*cols && CGImageGetHeight(sheet)==(human ? 200 : 128)*rows, @"full-body story atlas %@",clip);
            CheckStoryPixels(sheet,spec,clip,human);
            if (proof.length) {
                [sprite removeAllAnimations];
                sprite.contentsRect = [frames.values[(frames.values.count-1)*3/8] rectValue];
                [CATransaction flush];
                SaveForemanView(stage,[proof stringByAppendingPathComponent:[clip stringByAppendingPathExtension:@"png"]]);
                SaveForemanView(panel.contentView,[proof stringByAppendingPathComponent:[role stringByAppendingString:@"-panel.png"]]);
            }
            if (i+1<count) [stage nextPair:nil];
        }
        NSCAssert(seen.count==count, @"all clips in shuffle cycle");
        clips+=count;
    }
    NSCAssert([playedProps isEqualToSet:propActions], @"waiting rotation covers the twelve prop stories");
    NSCAssert(allIDs.count==13 && clips==27, @"all built-in partners");
    stage.mascotID = @"custom";
    NSCAssert([stage.mascotID isEqual:@"foreman"], @"uploaded portrait uses default full-body actor");
    owner.showingHistory = YES; [owner rebuild]; NSCAssert(!roof.parentWindow, @"history hides actor");
    owner.showingHistory = NO; owner.collapsed = YES; [owner rebuild];
    NSCAssert(!roof.parentWindow && NSEqualSizes(panel.frame.size,NSMakeSize(168,32)), @"active capsule hides the rooftop");
    owner.collapsed = NO; owner.tasks = @[other]; [owner rebuild];
    NSCAssert([owner.firstWaitingID isEqual:@"other"], @"one main task");
    owner.tasks = @[parent]; [owner rebuild];
    NSCAssert([owner.firstWaitingID isEqual:@"child"], @"only a waiting folded child");
    owner.tasks = @[]; [owner rebuild];
    NSCAssert(!roof.parentWindow && !roof.visible && ![stage valueForKey:@"timer"], @"zero waiting stops external stage");
    ForemanStoryTestStage *story=[[ForemanStoryTestStage alloc] initWithFrame:NSMakeRect(0,0,360,100) mascotID:@"avatar_sunny"];
    [(NSOperationQueue *)[story valueForKey:@"decoder"] waitUntilAllOperationsAreFinished];
    NSMutableArray *exposures=[NSMutableArray array];
    for (int i=0;i<128;i++) [exposures addObject:@((i/2)%32)];
    story.storySpec=ValidatedPartnerClipSpec(@{@"cols":@16,@"rows":@8,@"fps":@24,@"cyclesPerPair":@2,@"schedule":exposures},nil);
    ForemanTestPanel *storyWindow=[[ForemanTestPanel alloc] initWithContentRect:story.bounds styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    story.settingsPreview=YES;storyWindow.playbackVisible=YES;storyWindow.contentView=story;
    [story installSheet:coldSprite.contents];
    CAKeyframeAnimation *storyFrames=[[(CALayer *)[story valueForKey:@"spriteLayer"] animationForKey:@"frames"] copy];
    NSCAssert(storyFrames.values.count==129 && fabs(storyFrames.duration-128./24)<.0001 && fabs(story.pairDuration-256./24)<.0001, @"24fps story uses a 128 tick exposure sheet and two full cycles");
    NSCAssert(storyFrames.preferredFrameRateRange.preferred==24 && storyFrames.preferredFrameRateRange.minimum==24, @"24fps story requests matching display cadence");
    NSCAssert([storyFrames.values[0] isEqual:storyFrames.values[1]] && ![storyFrames.values[1] isEqual:storyFrames.values[2]] &&
              [storyFrames.values[0] isEqual:storyFrames.values[128]], @"exposures reuse cells and close on frame zero");
    NSCAssert(fabs([storyFrames.keyTimes[2] doubleValue]-2./128)<.0001, @"exposure timing is independent of unique cell count");
    story.storySpec=ValidatedPartnerClipSpec(@{@"cols":@16,@"rows":@2,@"fps":@24,@"cyclesPerPair":@1,@"schedule":fiveBeats},nil);
    [story installSheet:coldSprite.contents];
    CAKeyframeAnimation *fiveBeatAnimation=(id)[[story valueForKey:@"spriteLayer"] animationForKey:@"frames"];
    NSCAssert(fiveBeatAnimation.values.count==241 && fabs(fiveBeatAnimation.duration-10)<.0001 &&
              fabs(story.pairDuration-10)<.0001, @"five two-second beats finish before switching once");
    NSString *storyFixtures=NSProcessInfo.processInfo.environment[@"FOREMAN_STORY_FIXTURES"];
    if (storyFixtures.length) {
        NSData *data=[NSData dataWithContentsOfFile:[storyFixtures stringByAppendingPathComponent:@"motion-manifest.json"]];
        NSDictionary *fixtures=[NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
        NSCAssert(fixtures.count>0,@"complete story fixture clips");
        for (NSString *clip in fixtures) {
            story.storySpec=ValidatedPartnerClipSpec(fixtures[clip],clip);
            NSURL *url=[NSURL fileURLWithPath:[storyFixtures stringByAppendingPathComponent:[clip stringByAppendingPathExtension:@"webp"]]];
            CGImageSourceRef source=CGImageSourceCreateWithURL((__bridge CFURLRef)url,NULL);
            CGImageRef image=source ? CGImageSourceCreateImageAtIndex(source,0,NULL) : NULL;
            if (source) CFRelease(source);
            NSCAssert(image,@"story fixture decodes in ImageIO");
            NSUInteger cellWidth=([clip containsString:@"avatar_"] && ![clip containsString:@"avatar_foldcat"]) ? 250 : 160;
            NSCAssert(CGImageGetWidth(image)==cellWidth*[story.storySpec[@"cols"] unsignedIntegerValue] &&
                      CGImageGetHeight(image)==(cellWidth*4/5)*[story.storySpec[@"rows"] unsignedIntegerValue],@"story image dimensions match ClipSpec");
            [story setValue:clip forKey:@"clip"];
            [story installSheet:CFBridgingRelease(image)];
            CAKeyframeAnimation *a=[(CALayer *)[story valueForKey:@"spriteLayer"] animationForKey:@"frames"];
            NSArray *playback = PartnerPlaybackSchedule(story.storySpec);
            NSCAssert(a.values.count==playback.count+1 && fabs(a.duration-playback.count/[story.storySpec[@"fps"] doubleValue])<.0001,@"actual story follows its playback exposure table");
            if ([story.storySpec[@"cyclesPerPair"] isEqual:@1]) {
                NSCAssert([playback isEqual:story.storySpec[@"schedule"]] && playback.count==240 &&
                          a.preferredFrameRateRange.preferred==[story.storySpec[@"fps"] floatValue] &&
                          fabs(story.pairDuration-a.duration)<.0001, @"the staged story completes one cycle in its normal player");
            }
            for (NSUInteger tick=0; tick<playback.count; tick++) {
                NSUInteger index=[playback[tick] unsignedIntegerValue];
                NSUInteger cols=[story.storySpec[@"cols"] unsignedIntegerValue], rows=[story.storySpec[@"rows"] unsignedIntegerValue];
                NSRect expected=NSMakeRect((double)(index%cols)/cols,(double)(rows-1-index/cols)/rows,1./cols,1./rows);
                NSCAssert(NSEqualRects([a.values[tick] rectValue],expected),@"story exposure samples the correct authored cell");
            }
        }
        puts("Story fixtures passed: ImageIO decode, complete authored scheduling and per-tick atlas correspondence");
    }
    NSCAssert(!PartnerClipSpec(@"motion-foreman-jump")[@"schedule"] &&
              [PartnerClipSpec(@"motion-foreman-patrol-legacy")[@"fps"] integerValue]==60,
              @"unregistered historical assets use 16x8 at 60fps");
    NSDictionary *legacyPatrol=ValidatedPartnerClipSpec(nil,@"motion-foreman-patrol");
    NSCAssert([legacyPatrol[@"cyclesPerPair"] integerValue]==4,@"legacy patrol keeps four complete cycles");
    story.storySpec=legacyPatrol;[story setValue:@"motion-foreman-patrol" forKey:@"clip"];
    NSURL *legacyURL=[NSURL fileURLWithPath:MascotArtworkPath(@"motion-foreman-jump.webp")];
    CGImageSourceRef legacySource=CGImageSourceCreateWithURL((__bridge CFURLRef)legacyURL,NULL);
    CGImageRef legacyImage=CGImageSourceCreateImageAtIndex(legacySource,0,NULL);CFRelease(legacySource);
    NSCAssert(CGImageGetWidth(legacyImage)==2560 && CGImageGetHeight(legacyImage)==1024,@"retired source atlas preserved");
    [story installSheet:CFBridgingRelease(legacyImage)];
    CAKeyframeAnimation *legacyFrames=[(CALayer *)[story valueForKey:@"spriteLayer"] animationForKey:@"frames"];
    NSCAssert(legacyFrames.values.count==129 && fabs(legacyFrames.duration-128./60.)<.0001 && fabs(story.pairDuration-512./60.)<.0001,@"legacy exposure and patrol timing preserved independently");
    story.reduced=YES;[story syncPlayback:nil];
    NSCAssert(![story valueForKey:@"timer"] && ![[(CALayer *)[story valueForKey:@"spriteLayer"] animationKeys] count], @"story reduce-motion keeps a static first frame");
    [story removeFromSuperview];
    if(proof.length) {
        // Exercise the same preview builder as the popover, without ordering a
        // window or stealing focus from the user's running application.
        CelebrationController *previewOwner=[[CelebrationController alloc] initWithDirectory:DataDirectory()];
        previewOwner.settings[@"mascotID"]=@"avatar_sunny";
        NSViewController *content=[previewOwner buildPartnerPreviewController];
        ForemanTestPanel *host=[[ForemanTestPanel alloc] initWithContentRect:content.view.bounds styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
        host.playbackVisible=YES;host.contentView=content.view;
        host.appearance=[NSAppearance appearanceNamed:NSAppearanceNameAqua];
        WaitingForemanStage *preview=[previewOwner valueForKey:@"partnerPreviewStage"];
        NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:3];
        while(![preview valueForKey:@"displayedClip"] && deadline.timeIntervalSinceNow>0)
            [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.005]];
        CALayer *actor=[preview valueForKey:@"spriteLayer"];
        CAKeyframeAnimation *animation=(id)[actor animationForKey:@"frames"];
        NSUInteger ticks = PartnerPlaybackSchedule(PartnerClipSpec([preview valueForKey:@"displayedClip"])).count;
        NSCAssert(animation.values.count==ticks+1 && fabs(animation.duration-ticks/48.)<.0001,@"real settings preview builder uses story player");
        [actor removeAllAnimations];actor.contentsRect=[animation.values[(animation.values.count-1)*2/3] rectValue];
        SaveForemanView(content.view,[proof stringByAppendingPathComponent:@"设置动画预览离屏.png"]);
        NSPopUpButton *picker=nil;
        for(NSView *v in content.view.subviews) if([v isKindOfClass:NSPopUpButton.class]) picker=(id)v;
        NSCAssert(picker.numberOfItems==13,@"preview contains all partners");
        [picker selectItemAtIndex:[picker indexOfItemWithRepresentedObject:@"avatar_bear"]];
        [previewOwner changePreviewPartner:picker];
        NSCAssert([preview.mascotID isEqual:@"avatar_bear"] && [previewOwner.settings[@"mascotID"] isEqual:@"avatar_sunny"],@"offscreen preview selection remains temporary");
        [preview removeFromSuperview];
    }
    puts("Foreman rooftop passed: exterior geometry, compact list height, folded tasks, selection, 13 actors, 27 authored stories, 240 ticks at 48fps + historical fallback, timer and hide/show");
}

static void PumpPartnerPreview(NSTimeInterval duration) {
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:duration];
    while (until.timeIntervalSinceNow > 0) {
        NSEvent *event = [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:until inMode:NSDefaultRunLoopMode dequeue:YES];
        if (event) [NSApp sendEvent:event];
        [NSApp updateWindows];
    }
}
static BOOL CheckSettingsPartnerPreview(void) {
    CelebrationController *owner = [[CelebrationController alloc] initWithDirectory:DataDirectory()];
    owner.settings[@"mascotID"] = @"avatar_sunny";
    [owner buildSettings];
    [owner.settingsWindow center];
    [owner.settingsWindow orderFrontRegardless];
    PumpPartnerPreview(.15);
    NSButton *open = nil;
    for (NSView *v in owner.settingsWindow.contentView.subviews)
        if ([v isKindOfClass:NSButton.class] && [[(NSButton *)v title] isEqual:@"预览提示动画"]) open = (id)v;
    NSCAssert(open && !open.hidden, @"partner tab has preview");
    [open performClick:nil];
    PumpPartnerPreview(.5);
    NSPopover *popover = [owner valueForKey:@"partnerPreview"];
    WaitingForemanStage *stage = [owner valueForKey:@"partnerPreviewStage"];
    NSPopUpButton *picker = nil; NSButton *next = nil;
    for (NSView *v in popover.contentViewController.view.subviews) {
        if ([v isKindOfClass:NSPopUpButton.class]) picker = (id)v;
        if ([v isKindOfClass:NSButton.class] && [(NSButton *)v action]==@selector(nextPair:)) next = (id)v;
    }
    NSCAssert(popover.shown && next && picker.numberOfItems==13 &&
              [stage.mascotID isEqual:@"avatar_sunny"] && [picker.selectedItem.representedObject isEqual:stage.mascotID],
              @"preview opens at the actual selected partner");
    CALayer *sprite = [stage valueForKey:@"spriteLayer"];
    NSDate *readyDeadline=[NSDate dateWithTimeIntervalSinceNow:3];
    while((![stage valueForKey:@"displayedClip"] ||
           (!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion && ![sprite animationForKey:@"frames"])) &&
          readyDeadline.timeIntervalSinceNow>0) PumpPartnerPreview(.02);
    if(!(stage.window.occlusionState & NSWindowOcclusionStateVisible)) {
        NSCAssert(![sprite animationForKey:@"frames"],@"a genuinely occluded preview pauses animation");
        [owner.settingsWindow close];
        puts("Settings visible preview SKIPPED: WindowServer reports this test window occluded in the current Space; expected pause verified, visible interaction not accepted");
        return NO;
    }
    NSCAssert([stage valueForKey:@"displayedClip"] &&
              (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion || [sprite animationForKey:@"frames"]),
              @"visible settings preview uses the real player (clip %@, displayed %@, visible %d, occlusion %lu, queue %lu)",
              [stage valueForKey:@"clip"],[stage valueForKey:@"displayedClip"],stage.window.visible,
              (unsigned long)stage.window.occlusionState,(unsigned long)[(NSOperationQueue *)[stage valueForKey:@"decoder"] operationCount]);
    NSString *previous = [stage valueForKey:@"clip"];
    [next performClick:nil]; PumpPartnerPreview(.2);
    NSCAssert(![previous isEqual:[stage valueForKey:@"clip"]], @"next action");
    [picker selectItemAtIndex:[picker indexOfItemWithRepresentedObject:@"avatar_bear"]];
    [NSApp sendAction:picker.action to:picker.target from:picker]; PumpPartnerPreview(.3);
    readyDeadline=[NSDate dateWithTimeIntervalSinceNow:3];
    while(![[stage valueForKey:@"displayedClip"] hasPrefix:@"motion-avatar_bear-"] && readyDeadline.timeIntervalSinceNow>0) PumpPartnerPreview(.02);
    NSCAssert([[stage valueForKey:@"displayedClip"] hasPrefix:@"motion-avatar_bear-"] &&
              [owner.settings[@"mascotID"] isEqual:@"avatar_sunny"], @"browsing a different actor is temporary");
    NSString *proof = NSProcessInfo.processInfo.environment[@"FOREMAN_PROOF_DIR"];
    if (proof.length) SaveForemanView(popover.contentViewController.view,[proof stringByAppendingPathComponent:@"设置动画预览.png"]);
    [owner selectSettingsTab:1]; PumpPartnerPreview(.35);
    NSCAssert(![owner valueForKey:@"partnerPreview"] && ![stage valueForKey:@"timer"] && open.hidden, @"leaving stops playback");
    [owner selectSettingsTab:0]; [open performClick:nil]; PumpPartnerPreview(.2);
    [owner.settingsWindow close]; PumpPartnerPreview(.3);
    NSCAssert(![owner valueForKey:@"partnerPreview"], @"closing settings dismisses preview");
    puts("Settings preview passed: open, animated frames, next action, independent role selection, tab exit and window close");
    return YES;
}
