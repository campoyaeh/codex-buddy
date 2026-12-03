// Included by NativeTests.m after its offscreen AppKit bitmap renderer.
@interface CelebrationView (SceneClock)
- (CGFloat)progress;
@end

@interface TimedCelebrationTestView : CelebrationTestView
@property CGFloat sampleTime;
@end
@implementation TimedCelebrationTestView
- (CGFloat)progress { return self.reducedMotion ? [super progress] : self.sampleTime; }
@end

static void CheckCelebrationPlacement(void) {
    NSRect display = NSMakeRect(-1200,100,1200,800);
    NSRect original = CelebrationOverlayFrame(display);
    NSCAssert(NSEqualRects(original,CelebrationFrameAvoidingWindows(display,@[])), @"Preserve preferred placement on an empty display");
    NSRect otherDisplay = NSMakeRect(30,70,450,360);
    NSCAssert(NSEqualRects(original,CelebrationFrameAvoidingWindows(display,@[[NSValue valueWithRect:otherDisplay]])), @"Ignore other displays");
    NSArray *obstacles = @[[NSValue valueWithRect:original], [NSValue valueWithRect:NSMakeRect(-1200,100,230,800)]];
    NSRect relocated = CelebrationFrameAvoidingWindows(display,obstacles);
    NSCAssert(!NSIsEmptyRect(relocated) && NSContainsRect(display,relocated), @"Choose a visible position on the same display");
    for (NSValue *obstacle in obstacles)
        NSCAssert(!NSIntersectsRect(relocated,NSInsetRect(obstacle.rectValue,-12,-12)), @"Protect all editor and candidate windows, including their margin");
    NSCAssert(NSIsEmptyRect(CelebrationFrameAvoidingWindows(display,@[[NSValue valueWithRect:display]])), @"Skip a display with no unobstructed space");
}

static void CheckCelebrationArtwork(NSString *directory) {
    TimedCelebrationTestView *scene = [[TimedCelebrationTestView alloc] initWithFrame:NSMakeRect(0,0,600,460)];
    scene.duration = 2;
    scene.intensity = 0.8;
    scene.message = @"灵感已落地";
    scene.mascotID = @"foreman";
    if (directory.length) [NSFileManager.defaultManager createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:NULL];
    NSMutableSet<NSData *> *styles = [NSMutableSet set];
    for (NSInteger i=0; i<(NSInteger)CelebrationStyleTitles().count; i++) {
        @autoreleasepool {
            scene.style = i;
            scene.palette = i%2;
            scene.sampleTime = 0;
            NSData *(^render)(void) = ^{ return [RenderCelebration(scene) representationUsingType:NSBitmapImageFileTypePNG properties:@{}]; };
            NSData *entrance = render();
            scene.sampleTime = 0.06;
            NSData *feed = render();
            scene.sampleTime = 0.65;
            NSData *rest = render();
            NSCAssert(![entrance isEqual:feed] && ![feed isEqual:rest], @"Artwork animates across entrance, paper feed and settled result");
            [styles addObject:rest];
            if (i >= 5) {
                scene.testPointer = [NSValue valueWithPoint:NSMakePoint(156,255)];
                NSCAssert(![rest isEqual:render()], @"Interactive scenes track the pointer");
            }
            scene.reducedMotion = YES;
            scene.sampleTime = 0.02;
            NSData *still = render();
            scene.testPointer = nil;
            scene.sampleTime = 0.99;
            NSCAssert([still isEqual:render()], @"Reduce Motion holds one stable frame independent of time and pointer");
            scene.reducedMotion = NO;
            if (directory.length) {
                NSString *file = [NSString stringWithFormat:@"scene-%02ld.png",(long)i];
                NSCAssert([rest writeToFile:[directory stringByAppendingPathComponent:file] atomically:YES], @"Save offscreen proof");
            }
        }
    }
    NSCAssert(styles.count == CelebrationStyleTitles().count, @"Every preserved selection has its own illustration");
    puts("Completion artwork passed staged playback, ten distinct scenes, interactive pointer response and static Reduce Motion.");
}
