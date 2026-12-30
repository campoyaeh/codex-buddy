#import "WaitingForemanStage.h"
#import "WaitingForemanCatalog.h"
#import "Mascot.h"
#import "PanelTheme.h"
#import <QuartzCore/QuartzCore.h>
#import <ImageIO/ImageIO.h>

static BOOL IsHumanPartner(NSString *mascotID) {
    NSArray *people = @[@"avatar_thumbsup", @"avatar_sunny", @"avatar_aloha",
                        @"avatar_bear", @"avatar_polo", @"avatar_knitboy"];
    return mascotID && [people containsObject:mascotID];
}

CGFloat ForemanStageHeightForMascot(NSString *mascotID) {
    return IsHumanPartner(mascotID) ? 100 : 62;
}
// The settings preview uses the original 360 pt stage. Scale only smaller hosts.
static CGFloat StageScale(CGFloat width) {
    return MIN(1, width / 360.0);
}
CGFloat ForemanStageHeightForWidth(NSString *mascotID, CGFloat width) {
    return ceil(ForemanStageHeightForMascot(mascotID) * StageScale(width));
}
static NSArray<NSValue *> *MotionFrameRects(NSDictionary *spec) {
    NSUInteger columns=[spec[@"cols"] unsignedIntegerValue], rows=[spec[@"rows"] unsignedIntegerValue];
    NSArray *schedule=PartnerPlaybackSchedule(spec);
    NSUInteger ticks=schedule ? schedule.count : columns*rows;
    NSMutableArray *values=[NSMutableArray arrayWithCapacity:ticks];
    for (NSUInteger i=0;i<ticks;i++) {
        NSUInteger frame=schedule ? [schedule[i] unsignedIntegerValue] : i;
        NSUInteger rowFromBottom=rows-1-frame/columns;
        CGRect rect=CGRectMake((CGFloat)(frame%columns)/columns,(CGFloat)rowFromBottom/rows,1.0/columns,1.0/rows);
        [values addObject:[NSValue valueWithRect:rect]];
    }
    return values;
}

static id DecodeMotionImage(NSString *name) {
    NSString *path = MascotArtworkPath([name stringByAppendingPathExtension:@"webp"]);
    if (!path) return nil;
    NSURL *url = [NSURL fileURLWithPath:path];
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
    if (!source) return nil;
    NSDictionary *options = @{(__bridge NSString *)kCGImageSourceShouldCacheImmediately:@YES};
    CGImageRef image = CGImageSourceCreateImageAtIndex(source, 0, (__bridge CFDictionaryRef)options);
    CFRelease(source);
    return CFBridgingRelease(image);
}

static NSCache<NSString *, id> *PartnerFirstFrames(void) {
    static NSCache *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [NSCache new];
        cache.countLimit = 16;
        cache.totalCostLimit = 4 * 1024 * 1024;
    });
    return cache;
}

// Redraw the top-left cell so a cached placeholder never retains its parent atlas.
static id CacheFirstFrame(NSString *clip, id sheet, NSUInteger columns, NSUInteger rows) {
    id cached = [PartnerFirstFrames() objectForKey:clip];
    if (cached || !sheet || !columns || !rows) return cached;
    CGImageRef atlas = (__bridge CGImageRef)sheet;
    CGRect cell = CGRectMake(0, 0, CGImageGetWidth(atlas) / columns, CGImageGetHeight(atlas) / rows);
    CGImageRef tile = CGImageCreateWithImageInRect(atlas, cell);
    if (!tile) return nil;
    const size_t width = 250, height = 200;
    CGColorSpaceRef color = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef bitmap = CGBitmapContextCreate(NULL, width, height, 8, width * 4, color,
                                                  (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(color);
    if (bitmap) {
        CGContextDrawImage(bitmap, CGRectMake(0, 0, width, height), tile);
        cached = CFBridgingRelease(CGBitmapContextCreateImage(bitmap));
        CGContextRelease(bitmap);
        if (cached) [PartnerFirstFrames() setObject:cached forKey:clip cost:width * height * 4];
    }
    CGImageRelease(tile);
    return cached;
}

@interface WaitingForemanStage ()
@property(nonatomic,readwrite,copy) NSString *message;
@property(nonatomic,copy) NSString *clip;
@property(nonatomic,copy) NSString *displayedClip;
@property(nonatomic,strong) CALayer *spriteLayer;
@property(nonatomic,copy) NSDictionary *displayedSpec;
@end

@implementation WaitingForemanStage {
    ForemanShuffleBag *_poses, *_messages;
    NSTimer *_timer;
    NSString *_upcomingClip;
    BOOL _showingIntro;
    CFTimeInterval _clipStart;
    NSOperationQueue *_decoder, *_introDecoder;
    NSArray<NSValue *> *_frameRects;
    NSCache<NSString *, id> *_images;
    NSUInteger _loadGeneration;
    BOOL _manualChange;
}
- (instancetype)initWithFrame:(NSRect)frame {
    return [self initWithFrame:frame mascotID:@"foreman"];
}
- (instancetype)initWithFrame:(NSRect)frame mascotID:(NSString *)mascotID {
    if ((self = [super initWithFrame:frame])) {
        _decoder = [NSOperationQueue new];
        _decoder.maxConcurrentOperationCount = 1;
        _decoder.qualityOfService = NSQualityOfServiceUserInitiated;
        _introDecoder = [NSOperationQueue new];
        _introDecoder.maxConcurrentOperationCount = 1;
        _introDecoder.qualityOfService = NSQualityOfServiceUserInitiated;
        _images = [NSCache new];
        _images.countLimit = 2;
        _images.totalCostLimit = 52 * 1024 * 1024;
        self.wantsLayer = YES;
        _spriteLayer = [CALayer layer];
        _spriteLayer.contentsScale = 2;
        _spriteLayer.contentsGravity = kCAGravityResize;
        _spriteLayer.actions = @{@"contents":[NSNull null], @"contentsRect":[NSNull null]};
        [self.layer addSublayer:_spriteLayer];
        _messages = [[ForemanShuffleBag alloc] initWithCount:ForemanWaitingMessages().count random:nil];
        self.mascotID = mascotID;
        self.accessibilityElement = YES;
        self.accessibilityRole = NSAccessibilityStaticTextRole;
        [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self selector:@selector(syncPlayback:) name:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification object:nil];
    }
    return self;
}
- (void)layoutActor {
    CGFloat scale = StageScale(NSWidth(self.bounds));
    CGFloat height = ForemanStageHeightForWidth(self.mascotID,NSWidth(self.bounds));
    CGFloat width = height * 1.25;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _spriteLayer.frame = CGRectMake(MAX(2,61.75 * scale - width / 2),0,width,height);
    [CATransaction commit];
}
- (void)setFrameSize:(NSSize)size {
    [super setFrameSize:size];
    if (_spriteLayer) [self layoutActor];
}
- (void)setMascotID:(NSString *)mascotID {
    NSString *role = PartnerMotionCatalog()[mascotID ?: @""] ? mascotID : @"foreman";
    if ([_mascotID isEqual:role]) return;
    _mascotID = [role copy];
    [self layoutActor];
    _poses = [[ForemanShuffleBag alloc] initWithCount:[PartnerMotionCatalog()[role] count] random:nil];
    _upcomingClip = nil;
    self.displayedClip = nil;
    _showingIntro = NO;
    _clipStart = 0;
    [_spriteLayer removeAllAnimations];
    _spriteLayer.contents = nil;
    [self nextPair:nil];
}
- (NSString *)drawClip {
    NSString *name = PartnerMotionCatalog()[self.mascotID][[_poses nextIndex]];
    return [NSString stringWithFormat:@"motion-%@-%@",self.mascotID,name];
}
- (void)nextPair:(id)sender {
    _manualChange = YES;
    [self advancePair];
}
- (NSDictionary *)clipSpecForClip:(NSString *)clip { return PartnerClipSpec(clip); }
- (BOOL)legacyPatrol {
    return [self.displayedClip isEqual:@"motion-foreman-patrol"] && !self.displayedSpec[@"schedule"] &&
        [self.displayedSpec[@"fps"] integerValue] == 60;
}
- (NSTimeInterval)clipDuration {
    NSDictionary *spec=self.displayedSpec ?: PartnerClipSpec(nil);
    NSUInteger ticks = _frameRects.count ?: [spec[@"cols"] unsignedIntegerValue] * [spec[@"rows"] unsignedIntegerValue];
    return (double)ticks/[spec[@"fps"] doubleValue];
}
- (NSTimeInterval)pairDuration {
    NSTimeInterval cycle = self.clipDuration;
    NSUInteger repeats = [(self.displayedSpec ?: PartnerClipSpec(self.displayedClip))[@"cyclesPerPair"] unsignedIntegerValue];
    BOOL fiveSecondStory = [self.displayedSpec[@"fps"] isEqual:@48] && _frameRects.count == 240;
    if (self.displayedSpec[@"schedule"] && !fiveSecondStory) repeats = MAX(repeats, (NSUInteger)ceil(8.0 / cycle));
    return cycle * repeats;
}
- (void)automaticPair:(NSTimer *)timer {
    [_timer invalidate]; _timer = nil;
    NSTimeInterval cycle = self.clipDuration * (self.legacyPatrol ? 2 : 1);
    NSTimeInterval elapsed = [_spriteLayer convertTime:CACurrentMediaTime() fromLayer:nil] - _clipStart;
    NSTimeInterval phase = fmod(MAX(0,elapsed),cycle);
    // Main-thread work can deliver a timer late. Preserve the current gesture
    // and wait for its next neutral boundary instead of cutting at that delay.
    if (_clipStart && phase > 1.0/60 && cycle-phase > 1.0/60) {
        [self schedulePairAfter:cycle-phase];
        return;
    }
    // Keep playing complete cycles when the prefetch is late. Never freeze the
    // last intro frame or replace an actor halfway through its performance.
    if (![_images objectForKey:_upcomingClip]) {
        [self enqueueSheet:_upcomingClip forPlayback:NO];
        [self schedulePairAfter:self.clipDuration * (self.legacyPatrol ? 2 : 1)];
        return;
    }
    _manualChange = NO;
    [self advancePair];
}
- (void)advancePair {
    NSString *current = _upcomingClip ?: [self drawClip];
    _upcomingClip = [self drawClip];
    [self loadClip:current];
    self.message = PartnerWaitingMessages(self.mascotID)[[_messages nextIndex]];
    self.accessibilityLabel = [NSString stringWithFormat:@"%@提醒。%@",MascotDefinition(self.mascotID)[@"name"],self.message];
    self.needsDisplay = YES;
}
- (void)loadClip:(NSString *)clip {
    [_timer invalidate]; _timer = nil;
    self.clip = clip;
    _loadGeneration++;
    [_decoder cancelAllOperations];
    [_introDecoder cancelAllOperations];
    id cached = [_images objectForKey:clip];
    if (cached) {
        [self showSheet:cached];
    } else {
        if (IsHumanPartner(self.mascotID) && !_spriteLayer.contents) [self loadIntroForClip:clip];
        [self enqueueSheet:clip forPlayback:YES];
    }
    [self enqueueSheet:_upcomingClip forPlayback:NO];
}
- (void)showIntro:(id)frame forClip:(NSString *)clip generation:(NSUInteger)generation {
    if (!frame || _loadGeneration != generation || ![self.clip isEqual:clip] ||
        self.displayedClip || _spriteLayer.contents) return;
    _showingIntro = YES;
    _spriteLayer.contentsRect = CGRectMake(0, 0, 1, 1);
    _spriteLayer.contents = frame;
}
- (void)loadIntroForClip:(NSString *)clip {
    NSUInteger generation = _loadGeneration;
    id cached = [PartnerFirstFrames() objectForKey:clip];
    if (cached) {
        [self showIntro:cached forClip:clip generation:generation];
        return;
    }
    NSUInteger columns = [[self clipSpecForClip:clip][@"cols"] unsignedIntegerValue];
    __weak typeof(self) weakSelf = self;
    [_introDecoder addOperationWithBlock:^{
        id intro = DecodeMotionImage([clip stringByAppendingString:@"-intro"]);
        id frame = CacheFirstFrame(clip, intro, columns, 1);
        if (frame) [NSOperationQueue.mainQueue addOperationWithBlock:^{
            [weakSelf showIntro:frame forClip:clip generation:generation];
        }];
    }];
}
- (void)enqueueSheet:(NSString *)clip forPlayback:(BOOL)play {
    if (!clip.length) return;
    NSUInteger generation = _loadGeneration;
    NSCache *cache = _images;
    if (!play && [cache objectForKey:clip]) return;
    BOOL human = IsHumanPartner(self.mascotID);
    __weak typeof(self) weakSelf = self;
    [_decoder addOperationWithBlock:^{
        // A previous prefetch may have finished while the current request waited.
        id sheet = [cache objectForKey:clip];
        if (!sheet) {
            sheet = DecodeMotionImage(clip);
            if (!sheet) return;
            CGImageRef image = (__bridge CGImageRef)sheet;
            [cache setObject:sheet forKey:clip cost:CGImageGetBytesPerRow(image)*CGImageGetHeight(image)];
        }
        if (human && ![PartnerFirstFrames() objectForKey:clip]) {
            NSDictionary *spec = PartnerClipSpec(clip);
            CacheFirstFrame(clip, sheet, [spec[@"cols"] unsignedIntegerValue], [spec[@"rows"] unsignedIntegerValue]);
        }
        if (!play) return;
        [[NSOperationQueue mainQueue] addOperationWithBlock:^{
            WaitingForemanStage *owner = weakSelf;
            if (owner && owner->_loadGeneration == generation && [owner.clip isEqual:clip]) [owner showSheet:sheet];
        }];
    }];
}
- (void)showSheet:(id)sheet {
    NSUInteger generation = _loadGeneration;
    if (_manualChange && self.displayedClip && self.window.visible && ![self reduceMotion]) {
        // Fade the old actor completely before exposing the new one. A normal
        // cross-dissolve superimposes two faces/sets of limbs.
        CABasicAnimation *out = [CABasicAnimation animationWithKeyPath:@"opacity"];
        out.fromValue = @1; out.toValue = @0; out.duration = .07;
        out.fillMode = kCAFillModeForwards; out.removedOnCompletion = NO;
        [_spriteLayer addAnimation:out forKey:@"change-out"];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 70 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            if (self->_loadGeneration != generation) return;
            [self installSheet:sheet];
            if ([self reduceMotion]) return;
            CABasicAnimation *in = [CABasicAnimation animationWithKeyPath:@"opacity"];
            in.fromValue = @0; in.toValue = @1; in.duration = .07;
            [self.spriteLayer addAnimation:in forKey:@"change-in"];
        });
    } else [self installSheet:sheet];
}
- (void)installSheet:(id)sheet {
    [_timer invalidate]; _timer = nil;
    _clipStart = 0;
    [_spriteLayer removeAllAnimations];
    _showingIntro = NO;
    self.displayedClip = self.clip;
    self.displayedSpec = [self clipSpecForClip:self.clip];
    _frameRects = MotionFrameRects(self.displayedSpec);
    _spriteLayer.contentsRect = _frameRects.firstObject.rectValue;
    _spriteLayer.contents = sheet;
    [self syncPlayback:nil];
}
- (void)startFrames {
    if (!self.displayedClip || _showingIntro || !_spriteLayer.contents || [_spriteLayer animationForKey:@"frames"]) return;
    NSArray *rects = _frameRects;
    CAKeyframeAnimation *frames = [CAKeyframeAnimation animationWithKeyPath:@"contentsRect"];
    frames.values = [rects arrayByAddingObject:rects.firstObject];
    frames.calculationMode = kCAAnimationDiscrete;
    frames.duration = self.clipDuration;
    if (!_clipStart) _clipStart = [_spriteLayer convertTime:CACurrentMediaTime() fromLayer:nil];
    frames.beginTime = _clipStart;
    frames.repeatCount = HUGE_VALF;
    float fps = [self.displayedSpec[@"fps"] floatValue];
    frames.preferredFrameRateRange = CAFrameRateRangeMake(fps,MAX(fps,60),fps);
    NSMutableArray *times = [NSMutableArray arrayWithCapacity:frames.values.count];
    for (NSUInteger i=0; i<frames.values.count; i++) [times addObject:@((double)i/rects.count)];
    frames.keyTimes = times;
    [_spriteLayer addAnimation:frames forKey:@"frames"];
    if (self.legacyPatrol) {
        CAKeyframeAnimation *travel = [CAKeyframeAnimation animationWithKeyPath:@"position.x"];
        CGFloat s = StageScale(NSWidth(self.bounds));
        travel.values = @[@(61.75*s),@(82*s),@(82*s),@(61.75*s),@(40*s),@(40*s),@(61.75*s)];
        travel.keyTimes = @[@0,@.22,@.28,@.5,@.72,@.78,@1];
        travel.calculationMode = kCAAnimationCubic;
        travel.duration = self.clipDuration*2; travel.beginTime = _clipStart; travel.repeatCount = HUGE_VALF;
        [_spriteLayer addAnimation:travel forKey:@"patrol"];
        CAKeyframeAnimation *turn = [CAKeyframeAnimation animationWithKeyPath:@"transform.rotation.y"];
        turn.values = @[@0,@0,@(M_PI),@(M_PI),@(M_PI*2),@(M_PI*2)];
        turn.keyTimes = @[@0,@.22,@.28,@.72,@.78,@1];
        turn.duration = self.clipDuration*2; turn.beginTime = _clipStart; turn.repeatCount = HUGE_VALF;
        [_spriteLayer addAnimation:turn forKey:@"turn"];
    }
}
- (CGFloat)bubbleOriginX {
    return MAX(ceil(127 * StageScale(NSWidth(self.bounds))), CGRectGetMaxX(_spriteLayer.frame) + 12);
}
- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    // A small speech bubble is the only opaque surface above the window.
    CGFloat fontSize = StageScale(NSWidth(self.bounds)) < 1 ? 11 : 12;
    NSDictionary *attrs = @{NSFontAttributeName:[NSFont systemFontOfSize:fontSize weight:NSFontWeightMedium],
        NSForegroundColorAttributeName:PanelColor(0x34291C,0xF9F0DA,1)};
    CGFloat bubbleX = self.bubbleOriginX;
    CGFloat maxWidth = MAX(1,NSWidth(self.bounds)-bubbleX-24);
    CGFloat textWidth = MIN(maxWidth,ceil([self.message sizeWithAttributes:attrs].width)+1);
    NSStringDrawingOptions options = NSStringDrawingUsesLineFragmentOrigin|NSStringDrawingUsesFontLeading;
    CGFloat textHeight = ceil([self.message boundingRectWithSize:NSMakeSize(textWidth,100) options:options attributes:attrs].size.height);
    NSRect bubble = NSMakeRect(bubbleX,round((NSHeight(self.bounds)-textHeight-14)*.5),textWidth+18,textHeight+14);
    NSColor *paper = PanelColor(0xFCF8EC,0x302E29,1);
    NSBezierPath *shape = [NSBezierPath bezierPathWithRoundedRect:bubble xRadius:9 yRadius:9];
    [paper setFill]; [shape fill];
    [PanelColor(0xBAA883,0x736B59,1) setStroke]; shape.lineWidth = .7; [shape stroke];
    NSBezierPath *tail = [NSBezierPath bezierPath];
    CGFloat mid = NSMidY(bubble);
    [tail moveToPoint:NSMakePoint(bubbleX+1,mid+3)]; [tail lineToPoint:NSMakePoint(bubbleX-6,mid-2)];
    [tail lineToPoint:NSMakePoint(bubbleX+1,mid-4)]; [paper setFill]; [tail fill]; [tail stroke];
    [self.message drawWithRect:NSInsetRect(bubble,9,7) options:options attributes:attrs];
}
- (void)viewWillMoveToWindow:(NSWindow *)window {
    [NSNotificationCenter.defaultCenter removeObserver:self name:NSWindowDidChangeOcclusionStateNotification object:self.window];
    [self stopPlayback];
    [super viewWillMoveToWindow:window];
}
- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    if (self.window) [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(syncPlayback:) name:NSWindowDidChangeOcclusionStateNotification object:self.window];
    [self syncPlayback:nil];
}
- (BOOL)reduceMotion { return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion; }
- (void)syncPlayback:(NSNotification *)notification {
    if ((!self.settingsPreview && !self.window.parentWindow.visible) || !self.window.visible ||
        !(self.window.occlusionState & NSWindowOcclusionStateVisible) || [self reduceMotion]) {
        [self stopPlayback];
        return;
    }
    [self startFrames];
    if (_timer || !self.displayedClip || _showingIntro) return;
    [self schedulePairAfter:self.pairDuration];
}
- (void)schedulePairAfter:(NSTimeInterval)delay {
    [_timer invalidate];
    __weak typeof(self) weakSelf = self;
    _timer = [NSTimer timerWithTimeInterval:delay repeats:NO block:^(NSTimer *timer) { [weakSelf automaticPair:timer]; }];
    _timer.tolerance = .001;
    [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
}
- (void)stopPlayback {
    _clipStart = 0;
    [_timer invalidate]; _timer = nil;
    [_spriteLayer removeAllAnimations];
}
- (void)dealloc {
    [_timer invalidate];
    [_decoder cancelAllOperations];
    [_introDecoder cancelAllOperations];
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
    [NSNotificationCenter.defaultCenter removeObserver:self];
}
@end
