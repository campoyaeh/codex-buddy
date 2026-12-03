#import "Celebration.h"
#import "PanelTheme.h"
#import "InputMirrorTheme.h"
#import "WaitingForemanStage.h"

const CGFloat CelebrationArtworkCornerRadius = 36;
const NSInteger CelebrationRandomStyle = -1;
static const NSInteger FirstInteractiveStyle = 5;

NSArray<NSString *> *CelebrationStyleTitles(void) {
    return @[@"像素通关", @"金币到账", @"火箭交付", @"宝箱开箱", @"升级时刻",
        @"猫爪盖章", @"星座连线", @"气泡派对", @"纸飞机巡游", @"小鱼追光"];
}

static BOOL InteractiveStyle(NSInteger style) { return style >= FirstInteractiveStyle; }

NSInteger CelebrationPlaybackStyle(NSInteger selection, NSInteger previous) {
    if (selection != CelebrationRandomStyle) return selection;
    NSInteger count = (NSInteger)CelebrationStyleTitles().count;
    if (previous < 0 || previous >= count) return arc4random_uniform((uint32_t)count);
    NSInteger choice = arc4random_uniform((uint32_t)(count - 1));
    return choice >= previous ? choice + 1 : choice;
}

NSRect CelebrationOverlayFrame(NSRect visibleFrame) {
    CGFloat width = MIN(440, NSWidth(visibleFrame) * 0.85);
    CGFloat height = MIN(340, NSHeight(visibleFrame) * 0.85);
    CGFloat centerY = NSMaxY(visibleFrame) - NSHeight(visibleFrame) / 3;
    CGFloat y = MIN(centerY - height / 2, NSMaxY(visibleFrame) - height);
    return NSMakeRect(round(NSMidX(visibleFrame) - width / 2), round(y), round(width), round(height));
}

NSRect CelebrationFrameAvoidingWindows(NSRect visibleFrame, NSArray<NSValue *> *protectedFrames) {
    NSRect preferred = CelebrationOverlayFrame(visibleFrame);
    NSMutableArray<NSValue *> *obstacles = [NSMutableArray array];
    NSMutableArray<NSNumber *> *xs = [NSMutableArray arrayWithObjects:@(NSMinX(preferred)), @(NSMinX(visibleFrame)), @(NSMaxX(visibleFrame)-NSWidth(preferred)), nil];
    NSMutableArray<NSNumber *> *ys = [NSMutableArray arrayWithObjects:@(NSMinY(preferred)), @(NSMinY(visibleFrame)), @(NSMaxY(visibleFrame)-NSHeight(preferred)), nil];
    for (NSValue *window in protectedFrames) {
        if (NSIsEmptyRect(window.rectValue)) continue;
        NSRect exclusion = NSInsetRect(window.rectValue,-12,-12);
        if (!NSIntersectsRect(visibleFrame,exclusion)) continue;
        [obstacles addObject:[NSValue valueWithRect:exclusion]];
        [xs addObjectsFromArray:@[@(NSMinX(exclusion)-NSWidth(preferred)), @(NSMaxX(exclusion))]];
        [ys addObjectsFromArray:@[@(NSMinY(exclusion)-NSHeight(preferred)), @(NSMaxY(exclusion))]];
    }
    NSRect best = NSZeroRect;
    CGFloat bestDistance = CGFLOAT_MAX;
    for (NSNumber *x in xs) {
        for (NSNumber *y in ys) {
            NSRect candidate = NSMakeRect(x.doubleValue,y.doubleValue,NSWidth(preferred),NSHeight(preferred));
            if (!NSContainsRect(visibleFrame,candidate)) continue;
            BOOL overlaps = NO;
            for (NSValue *obstacle in obstacles) {
                if (NSIntersectsRect(candidate,obstacle.rectValue)) { overlaps = YES; break; }
            }
            CGFloat distance = hypot(NSMinX(candidate)-NSMinX(preferred),NSMinY(candidate)-NSMinY(preferred));
            if (!overlaps && distance < bestDistance) { best = candidate; bestDistance = distance; }
        }
    }
    return best;
}

@interface CelebrationPanel : NSPanel
@end
@implementation CelebrationPanel
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)canBecomeMainWindow { return NO; }
@end

NSArray<NSString *> *CelebrationMessages(void) {
    static NSArray<NSString *> *messages;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        messages = @[
            @"搞定，撒花！",
            @"这题，拿下！",
            @"叮！成果出炉",
            @"收工铃响啦",
            @"漂亮，这就成了",
            @"又一件事落地啦",
            @"进度条到站！",
            @"你的成果已送达",
            @"今天也有小胜利",
            @"好啦，轮到你看啦",
            @"小齿轮转出成果啦",
            @"灵感已落地",
            @"这一局，完成！",
            @"成功抵达终点",
            @"给这次完成鼓个掌",
            @"又翻过一座小山",
            @"待办清单瘦了一点",
            @"这颗星，点亮了",
            @"本轮顺利收尾",
            @"完成的快乐加一",
            @"新鲜成果，趁热看",
            @"这份成果刚出炉",
            @"叮咚，结果到门口",
            @"你的快递叫成果",
            @"签收一份小成就",
            @"成果已装盘",
            @"给你端上来啦",
            @"小小成果，请查收",
            @"这道菜可以上桌啦",
            @"结果热乎着呢",
            @"小旗子，插上了",
            @"又解锁一个完成",
            @"今天的勾勾加一",
            @"这格进度，点亮！",
            @"待办星球少颗石头",
            @"小目标已抵达",
            @"这一站，完成站",
            @"向前挪了一大步",
            @"你的进度长大了",
            @"小成就到账啦",
            @"脑洞已经变成果",
            @"想法有着落啦",
            @"把灵感接住了",
            @"这点子，落地啦",
            @"从想法走到结果",
            @"这一笔，画完啦",
            @"这块拼图拼好了",
            @"散落的线头收好啦",
            @"故事又写完一段",
            @"空白处长出成果啦",
            @"撒一把电子礼花",
            @"给努力比个耶",
            @"这次值得小庆祝",
            @"掌声可以响起来了",
            @"成就感冒泡啦",
            @"开心可以加一格",
            @"给今天添颗糖",
            @"完成的风吹来啦",
            @"小快乐已上线",
            @"这一刻，值得撒花",
            @"勤劳小引擎到站",
            @"小助手交卷啦",
            @"本轮忙碌已收尾",
            @"小齿轮可以歇歇啦",
            @"这趟旅程到站啦",
            @"任务小船靠岸啦",
            @"成果小火车进站啦",
            @"你的搭子交作业啦",
            @"这一棒，交给你啦",
            @"好了，等你来检阅",
            @"看，成果冒头了",
            @"刚刚又搞定一件事",
            @"这回可以打个勾啦",
            @"小事大事，搞定一件",
            @"来收一朵完成小花",
            @"给待办画个小句号",
            @"又多一件开心事",
            @"这份结果有啦",
            @"这一步，走完啦",
            @"一件件来，这件成啦",
            @"成果雷达有回音啦",
            @"完成信号已点亮",
            @"叮！收到完成信号",
            @"小灯亮了，快来看看",
            @"有结果啦，快来瞧瞧",
            @"成果在这里招手",
            @"这一份，准备好啦",
            @"结果等你来揭晓",
            @"你的成果闪亮登场",
            @"舞台交给成果啦",
            @"这颗待办摘下来啦",
            @"小山丘又越过一座",
            @"这一页，可以翻啦",
            @"小句号圆满落下",
            @"这块积木搭好啦",
            @"完成拼图又添一块",
            @"忙碌终于开出花啦",
            @"你点的成果上桌啦",
            @"又攒下一点成就感",
            @"叮，来领完成小红花",
            @"生命不息，牛马不停",
            @"这一单干完，先嚼口草",
            @"草料没涨，业务量涨了",
            @"牛马也有高光时刻",
            @"工牌还在，灵魂下班了",
            @"活干完了，人先放空",
            @"今日草料，靠这单换",
            @"缰绳松一格，喘口气",
            @"生产队的驴申请下线",
            @"工位耐力赛，又赢一局",
            @"干完了，奶茶续上",
            @"老板画饼，工头喵交卷",
            @"饼先放着，成果趁热",
            @"这单有结果，奖金再议",
            @"本轮交差，功德加一",
            @"已完成，离退休又近一步",
            @"钱包没鼓，进度条圆满了",
            @"工资按月，成就感按件",
            @"本单交付，精神奖金到账",
            @"今天的 KPI 可以喘气了",
            @"下班的风，吹了一秒",
            @"任务做完了，轮到鱼紧张了",
            @"忙里偷闲，偷到了三秒",
            @"工位局赢了，午休局待定",
            @"干完了，允许发呆十秒",
            @"咖啡见底，成果到手",
            @"活干完了，咖啡还在续命",
            @"一口冰美式，送走一件事",
            @"奶茶还没到，活先好了",
            @"这事终于不用带回梦里做",
            @"已交付，今天少叹一口气",
            @"待办少一条，头发保一根",
            @"脑袋冒烟，结果没糊",
            @"成果请查收，灵魂请稍候",
            @"交完了，祈祷没人回「再改改」",
            @"今日搬砖，砖已砌好",
            @"砖搬完了，腰还在",
            @"打工副本结算，掉落一杯奶茶",
            @"又活过一轮需求变更",
            @"这版能跑，先别碰它",
            @"终于轮到进度条下班",
            @"Bug 下班了，我再坐会儿",
            @"电脑说圆满完成，我说腿麻",
            @"上线平安，今晚能睡",
            @"工头喵已完工，尾巴申请休假",
            @"猫没摸鱼，猫只是盯着鱼",
            @"猫拍了拍你，交卷啦",
            @"收工，猫爪从键盘撤离",
            @"请给这只牛马一个罐头",
            @"今晚的梦，禁止开会",
        ];
    });
    return messages;
}

NSString *CelebrationRandomMessage(NSString *previous) {
    NSArray<NSString *> *messages = CelebrationMessages();
    NSUInteger previousIndex = previous ? [messages indexOfObject:previous] : NSNotFound;
    NSUInteger index = previousIndex == NSNotFound
        ? arc4random_uniform((uint32_t)messages.count)
        : (previousIndex+1+arc4random_uniform((uint32_t)messages.count-1))%messages.count;
    return messages[index];
}

static NSVisualEffectView *CelebrationGlass(NSRect frame, NSVisualEffectBlendingMode mode) {
    NSVisualEffectView *glass = [[NSVisualEffectView alloc] initWithFrame:frame];
    glass.material = NSVisualEffectMaterialHUDWindow;
    glass.blendingMode = mode;
    glass.state = NSVisualEffectStateActive;
    glass.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    glass.wantsLayer = YES;
    CGFloat radiusX = CelebrationArtworkCornerRadius*frame.size.width/600;
    CGFloat radiusY = CelebrationArtworkCornerRadius*frame.size.height/460;
    glass.layer.cornerRadius = MIN(radiusX,radiusY);
    glass.layer.masksToBounds = YES;
    // NSVisualEffectView composites its backdrop separately. Give it the same
    // rounded mask as the painted scene so blur cannot extend into the corners.
    glass.maskImage = [NSImage imageWithSize:frame.size flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [NSColor.whiteColor setFill];
        [[NSBezierPath bezierPathWithRoundedRect:rect xRadius:radiusX yRadius:radiusY] fill];
        return YES;
    }];
    return glass;
}

@interface CelebrationView ()
@property(strong) NSTrackingArea *pointerTracking;
@end

static NSPoint FollowPointer(NSPoint center, NSValue *pointer, CGFloat distance) {
    if (!pointer) return center;
    NSPoint target = pointer.pointValue;
    CGFloat dx = target.x - center.x, dy = target.y - center.y;
    return NSMakePoint(center.x + distance * tanh(dx/150), center.y + distance * 0.65 * tanh(dy/110));
}

static CGFloat UnitProgress(CGFloat value) { return MIN(1, MAX(0, value)); }
static CGFloat EaseOut(CGFloat value) { return 1 - pow(1 - UnitProgress(value), 3); }

static NSColor *PrintColor(unsigned rgb) {
    return [NSColor colorWithSRGBRed:((rgb >> 16) & 255)/255.0 green:((rgb >> 8) & 255)/255.0 blue:(rgb & 255)/255.0 alpha:1];
}

static void StrokeLine(NSPoint from, NSPoint to, CGFloat width, NSColor *color) {
    NSBezierPath *line = [NSBezierPath bezierPath];
    [line moveToPoint:from]; [line lineToPoint:to];
    line.lineWidth = width;
    [color setStroke]; [line stroke];
}

static void DrawFoilStar(NSPoint center, CGFloat radius, NSColor *color) {
    NSBezierPath *star = [NSBezierPath bezierPath];
    for (NSInteger tip = 0; tip < 8; tip++) {
        CGFloat angle = tip*M_PI_4, r = tip%2 ? radius*0.23 : radius;
        NSPoint point = NSMakePoint(center.x + r*cos(angle)*0.7, center.y + r*sin(angle));
        if (tip == 0) [star moveToPoint:point]; else [star lineToPoint:point];
    }
    [star closePath]; [color setFill]; [star fill];
}

@implementation CelebrationView
- (BOOL)isOpaque { return NO; }
- (NSString *)completionMessage { return self.message ?: CelebrationMessages().firstObject; }

// Reduce Motion and the settings resting frame both show a fully issued ticket.
- (CGFloat)progress {
    if (self.reducedMotion || self.stillFrame || self.duration <= 0) return 0.65;
    return UnitProgress((CACurrentMediaTime()-self.startTime)/self.duration);
}
- (NSColor *)accentColor {
    const unsigned warm[] = {0xffc16f,0xffce6b,0xffa87d,0xf7b76c,0xffc8a1,0xffb7ad,0xffcf95,0xffbfa0,0xffb991,0xffdc98};
    const unsigned cool[] = {0x8ee9c9,0xb6e9ce,0x9de5fb,0xaad9f2,0xb6d6ff,0xa4e2eb,0xb9cfff,0x95edda,0xa8e5f5,0x87dfdf};
    NSUInteger index = (NSUInteger)self.style % 10;
    return PrintColor(self.palette == 1 ? cool[index] : warm[index]);
}
- (NSColor *)inkColor { return PrintColor(self.palette == 1 ? 0xe7fff6 : 0xffedcf); }
- (NSColor *)fieldColor {
    const unsigned warm[] = {0x563544,0x75482e,0x67394d,0x5f4638,0x5b3958,0x673a43,0x493d61,0x693f48,0x694245,0x4b5150};
    const unsigned cool[] = {0x184e47,0x2b534b,0x264c60,0x2b4b59,0x354563,0x28515b,0x354565,0x245950,0x214e60,0x195457};
    return PrintColor((self.palette == 1 ? cool : warm)[(NSUInteger)self.style % 10]);
}
- (void)drawPrintedField:(NSPoint)center time:(CGFloat)t {
    NSColor *field = self.fieldColor;
    NSColor *shadow = [field blendedColorWithFraction:0.68 ofColor:PrintColor(0x141823)];
    NSGradient *gradient = [[NSGradient alloc] initWithStartingColor:[field colorWithAlphaComponent:0.97]
                                                         endingColor:[shadow colorWithAlphaComponent:0.97]];
    [gradient drawInRect:self.bounds relativeCenterPosition:NSMakePoint(0.04,0.28)];

    // Halftone along the two margins leaves the centre of the illustration clear.
    for (NSInteger row = 0; row < 18; row++) {
        for (NSInteger col = 0; col < 5; col++) {
            CGFloat x = 18 + col*9 + (row%2)*4, y = 175 + row*14;
            CGFloat radius = 1.65 - 0.25*col;
            NSColor *ink = [self.inkColor colorWithAlphaComponent:0.12 - col*0.015];
            [self drawEllipseAt:NSMakePoint(x,y) width:2*radius height:2*radius color:ink];
            [self drawEllipseAt:NSMakePoint(600-x,y) width:2*radius height:2*radius color:ink];
        }
    }
    CGFloat burst = EaseOut((t-0.04)/0.48);
    CGFloat density = MAX(0.4,self.intensity);
    for (NSInteger i = 0; i < 48; i++) {
        CGFloat angle = i*M_PI/24;
        CGFloat start = 81 + 12*sin(i*2.4) + 19*burst;
        CGFloat length = (i%4 == 0 ? 37 : 11) * density;
        CGFloat dx = cos(angle)*1.22, dy = sin(angle)*0.89;
        StrokeLine(NSMakePoint(center.x+dx*start,center.y+dy*start),
                   NSMakePoint(center.x+dx*(start+length*burst),center.y+dy*(start+length*burst)),
                   i%4 == 0 ? 1.55 : 1, [self.accentColor colorWithAlphaComponent:0.2 + 0.2*burst]);
    }
    const NSPoint sparks[] = {{93,340},{146,253},{490,356},{504,237},{448,395},{172,197}};
    for (NSUInteger i = 0; i < 6; i++) {
        CGFloat pulse = 0.8 + 0.2*sin((t*2+i*0.37)*M_PI);
        DrawFoilStar(sparks[i], (i%2 ? 6 : 12)*pulse*density, [self.inkColor colorWithAlphaComponent:0.78]);
    }
}
- (void)drawClassicBadge:(NSPoint)c time:(CGFloat)t {
    CGFloat arrival = EaseOut(t/0.32);
    [NSGraphicsContext saveGraphicsState];
    NSAffineTransform *transform = [NSAffineTransform transform];
    [transform translateXBy:c.x yBy:c.y - 24*(1-arrival)];
    [transform rotateByDegrees:(self.style == 2 ? -15 : -7)*(1-arrival)];
    [transform scaleBy:0.72 + 0.28*arrival];
    [transform concat];

    // An offset die impression and a fluted edge give the medal a printed profile.
    NSBezierPath *rim = [NSBezierPath bezierPath];
    for (NSInteger i=0; i<144; i++) {
        CGFloat angle = i*M_PI/72;
        CGFloat r = 79 + 1.6*cos(angle*36);
        NSPoint point = NSMakePoint(r*cos(angle),r*sin(angle));
        if (!i) [rim moveToPoint:point]; else [rim lineToPoint:point];
    }
    [rim closePath];
    [NSGraphicsContext saveGraphicsState];
    NSAffineTransform *offset = [NSAffineTransform transform];
    [offset translateXBy:0 yBy:-7]; [offset concat];
    [[self.accentColor blendedColorWithFraction:0.6 ofColor:self.fieldColor] setFill]; [rim fill];
    [NSGraphicsContext restoreGraphicsState];
    [self.accentColor setFill]; [rim fill];
    NSBezierPath *face = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(-69,-69,138,138)];
    [[self.inkColor colorWithAlphaComponent:0.5] setFill]; [face fill];
    [self.fieldColor setStroke]; face.lineWidth = 1.6; [face stroke];
    NSBezierPath *ring = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(-63,-63,126,126)];
    CGFloat dash[] = {2.5,5}; [ring setLineDash:dash count:2 phase:0];
    [[self.fieldColor colorWithAlphaComponent:0.55] setStroke]; ring.lineWidth = 1; [ring stroke];

    NSColor *ink = self.fieldColor;
    if (self.style == 0) {
        NSArray<NSString *> *rows = @[@"000000001", @"000000011", @"000000110", @"100001100", @"110011000", @"011110000", @"001100000"];
        CGFloat cut = EaseOut(t/0.4)*9;
        [ink setFill];
        for (NSUInteger row=0; row<rows.count; row++)
            for (NSUInteger column=0; column<9 && column<cut; column++)
                if ([rows[row] characterAtIndex:column]=='1') NSRectFill(NSMakeRect(-40.0+column*9.0,24.0-row*9.0,9,9));
    } else if (self.style == 2) {
        // The rocket climbs into the die impression and leaves a tapered exhaust.
        [NSGraphicsContext saveGraphicsState];
        NSAffineTransform *flight = [NSAffineTransform transform];
        CGFloat lift = 22*(1-EaseOut(t/0.48));
        [flight translateXBy:-lift yBy:-lift]; [flight rotateByDegrees:-34]; [flight concat];
        NSBezierPath *body = [NSBezierPath bezierPath];
        [body moveToPoint:NSMakePoint(0,49)];
        [body curveToPoint:NSMakePoint(17,-11) controlPoint1:NSMakePoint(15,37) controlPoint2:NSMakePoint(20,9)];
        [body lineToPoint:NSMakePoint(31,-35)]; [body lineToPoint:NSMakePoint(13,-28)];
        [body lineToPoint:NSMakePoint(-13,-28)]; [body lineToPoint:NSMakePoint(-31,-35)];
        [body lineToPoint:NSMakePoint(-17,-11)];
        [body curveToPoint:NSMakePoint(0,49) controlPoint1:NSMakePoint(-20,9) controlPoint2:NSMakePoint(-15,37)];
        [ink setFill]; [body fill];
        [self drawEllipseAt:NSMakePoint(0,13) width:14 height:14 color:self.inkColor];
        for (NSInteger i=-1; i<=1; i++) {
            CGFloat x = i*7;
            StrokeLine(NSMakePoint(x,-33),NSMakePoint(x,-43-(1-labs(i))*8),3,self.fieldColor);
        }
        [NSGraphicsContext restoreGraphicsState];
    } else if (self.style == 3) {
        CGFloat open = EaseOut((t-0.07)/0.35);
        [ink setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(-37,-30,74,36) xRadius:4 yRadius:4] fill];
        [NSGraphicsContext saveGraphicsState];
        NSAffineTransform *hinge = [NSAffineTransform transform];
        [hinge translateXBy:-37 yBy:9]; [hinge rotateByDegrees:open*14]; [hinge concat];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(0,0,74,18) xRadius:6 yRadius:6] fill];
        [NSGraphicsContext restoreGraphicsState];
        [self.inkColor setFill]; NSRectFill(NSMakeRect(-5,-10,10,12));
        DrawFoilStar(NSMakePoint(13,39),11*open,ink);
    } else {
        NSString *symbolName = self.style == 1 ? @"dollarsign.circle.fill" : @"star.fill";
        NSImage *symbol = [NSImage imageWithSystemSymbolName:symbolName accessibilityDescription:nil];
        NSImageSymbolConfiguration *config = [NSImageSymbolConfiguration configurationWithPointSize:68 weight:NSFontWeightSemibold];
        symbol = [symbol imageWithSymbolConfiguration:[config configurationByApplyingConfiguration:
            [NSImageSymbolConfiguration configurationWithHierarchicalColor:ink]]];
        NSSize size = symbol.size;
        CGFloat scale = 84/MAX(1,MAX(size.width,size.height));
        NSRect glyph = NSMakeRect(-size.width*scale/2,-size.height*scale/2,size.width*scale,size.height*scale);
        if (self.style == 1) {
            NSAffineTransform *flip = [NSAffineTransform transform];
            [flip scaleXBy:0.34+0.66*EaseOut(t/0.43) yBy:1]; [flip concat];
        }
        [symbol drawInRect:glyph];
    }
    [NSGraphicsContext restoreGraphicsState];
}
- (void)drawReceiptAtTime:(CGFloat)t {
    CGFloat reveal = EaseOut(t/0.36);
    [NSGraphicsContext saveGraphicsState];
    NSAffineTransform *feed = [NSAffineTransform transform];
    [feed translateXBy:0 yBy:-39*(1-reveal)];
    [feed concat];
    NSColor *stock = PrintColor(self.palette == 1 ? 0xe3f3ec : 0xffefd7);
    NSColor *ink = PrintColor(self.palette == 1 ? 0x173e40 : 0x422c2e);
    NSBezierPath *paper = [NSBezierPath bezierPath];
    [paper moveToPoint:NSMakePoint(0,-1)];
    [paper lineToPoint:NSMakePoint(0,150)];
    for (NSInteger x=0; x<600; x+=12) {
        [paper lineToPoint:NSMakePoint(x+6,146.5)];
        [paper lineToPoint:NSMakePoint(x+12,150)];
    }
    [paper lineToPoint:NSMakePoint(600,-1)]; [paper closePath];
    [stock setFill]; [paper fill];

    CGFloat inset = 36;
    NSDictionary *label = @{NSFontAttributeName:[NSFont systemFontOfSize:17 weight:NSFontWeightSemibold], NSForegroundColorAttributeName:ink};
    NSBezierPath *check = [NSBezierPath bezierPath];
    [check moveToPoint:NSMakePoint(inset,103)];
    [check lineToPoint:NSMakePoint(inset+5,98)]; [check lineToPoint:NSMakePoint(inset+15,110)];
    check.lineWidth = 2.8; check.lineJoinStyle=NSLineJoinStyleRound; check.lineCapStyle=NSLineCapStyleRound;
    [ink setStroke]; [check stroke];
    [@"任务完成" drawAtPoint:NSMakePoint(inset+24,92) withAttributes:label];
    NSString *title = [self completionMessage];
    NSFont *font = [NSFont systemFontOfSize:40 weight:NSFontWeightHeavy];
    CGFloat width = [title sizeWithAttributes:@{NSFontAttributeName:font}].width;
    if (width > 600-2*inset) font = [NSFont systemFontOfSize:font.pointSize*(600-2*inset)/width weight:NSFontWeightHeavy];
    [title drawAtPoint:NSMakePoint(inset,28) withAttributes:@{NSFontAttributeName:font, NSForegroundColorAttributeName:ink}];
    [NSGraphicsContext restoreGraphicsState];
}
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (self.pointerTracking) [self removeTrackingArea:self.pointerTracking];
    self.pointerTracking = [[NSTrackingArea alloc] initWithRect:NSZeroRect
        options:NSTrackingInVisibleRect|NSTrackingActiveInKeyWindow|NSTrackingMouseMoved|NSTrackingMouseEnteredAndExited
        owner:self userInfo:nil];
    [self addTrackingArea:self.pointerTracking];
}
- (void)redrawForPointer {
    if (InteractiveStyle(self.style) && !self.reducedMotion) [self setNeedsDisplay:YES];
}
- (void)mouseEntered:(NSEvent *)event { [self redrawForPointer]; }
- (void)mouseMoved:(NSEvent *)event { [self redrawForPointer]; }
- (void)mouseExited:(NSEvent *)event { [self redrawForPointer]; }
- (NSValue *)pointerInEffect {
    if (!self.window.visible) return nil;
    NSPoint inWindow = [self.window convertPointFromScreen:NSEvent.mouseLocation];
    NSPoint point = [self convertPoint:inWindow fromView:nil];
    return NSPointInRect(point, self.bounds) ? [NSValue valueWithPoint:point] : nil;
}
- (void)drawEllipseAt:(NSPoint)point width:(CGFloat)width height:(CGFloat)height color:(NSColor *)color {
    [color setFill];
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(point.x-width/2,point.y-height/2,width,height)] fill];
}
- (void)drawSparkleAt:(NSPoint)point size:(CGFloat)size color:(NSColor *)color {
    DrawFoilStar(point, size*3.5, color);
}
- (void)drawPawAt:(NSPoint)point scale:(CGFloat)scale color:(NSColor *)color {
    [self drawEllipseAt:point width:66*scale height:45*scale color:color];
    for (NSInteger i=0; i<4; i++) {
        CGFloat offset = i-1.5;
        NSPoint toe = NSMakePoint(point.x+offset*24*scale, point.y+(40-fabs(offset)*8)*scale);
        [self drawEllipseAt:toe width:19*scale height:26*scale color:color];
    }
}
- (void)drawPawStampAt:(NSPoint)center time:(CGFloat)time pointer:(NSValue *)pointer {
    NSColor *accent = self.accentColor;
    NSPoint stamp = FollowPointer(center, pointer, 105);
    for (NSInteger i=0; i<4; i++) {
        CGFloat x = center.x - 164 + i*108;
        CGFloat y = center.y + ((i%2) ? 48 : -48);
        CGFloat alpha = (0.2 + 0.12 * sin((time+i*0.13)*2*M_PI)) * self.intensity;
        [self drawPawAt:NSMakePoint(x,y) scale:0.43 color:[accent colorWithAlphaComponent:MIN(1,alpha)]];
    }
    CGFloat size = 102 + 10*sin(time*M_PI);
    NSBezierPath *ring = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(stamp.x-size/2,stamp.y-size*0.42,size,size)];
    ring.lineWidth = 2;
    [[accent colorWithAlphaComponent:pointer ? 0.92 : 0.4] setStroke];
    [ring stroke];
    [self drawPawAt:stamp scale:0.95 color:accent];
    [self drawSparkleAt:NSMakePoint(stamp.x+57,stamp.y+36) size:3 color:self.inkColor];
}
- (void)drawConstellationAt:(NSPoint)center time:(CGFloat)time pointer:(NSValue *)pointer {
    const CGFloat xs[] = {-167,-111,-58,0,61,112,167};
    const CGFloat ys[] = {-30,24,4,68,21,47,-33};
    NSPoint stars[7];
    NSBezierPath *lines = [NSBezierPath bezierPath];
    for (NSInteger i=0; i<7; i++) {
        NSPoint point = NSMakePoint(center.x+xs[i],center.y+ys[i]+sin(time*2*M_PI+i)*9);
        stars[i] = FollowPointer(point,pointer,i == 3 ? 78 : 20);
        if (i == 0) [lines moveToPoint:stars[i]];
        else [lines lineToPoint:stars[i]];
    }
    lines.lineWidth = 2;
    [[self.accentColor colorWithAlphaComponent:MIN(1,(pointer ? 0.78 : 0.43)*self.intensity)] setStroke];
    [lines stroke];
    for (NSInteger i=0; i<7; i++)
        [self drawSparkleAt:stars[i] size:i == 3 ? 7 : 3 color:i == 3 ? self.accentColor : self.inkColor];
}
- (void)drawBubblesAt:(NSPoint)center time:(CGFloat)time pointer:(NSValue *)pointer {
    for (NSInteger i=0; i<9; i++) {
        CGFloat x = center.x + (i-4)*39 + 14*sin(time*2*M_PI+i);
        CGFloat y = center.y - 58 + fmod(time*82+i*31,146);
        CGFloat radius = 13 + (i*11)%17;
        NSPoint mouse = pointer.pointValue;
        CGFloat proximity = pointer ? MAX(0, 1-hypot(mouse.x-x,mouse.y-y)/(radius+33)) : 0;
        CGFloat alpha = MIN(0.92, (0.46 + proximity*0.34)*self.intensity);
        NSColor *color = [self.accentColor colorWithAlphaComponent:alpha];
        CGFloat spread = radius*(1 + proximity*0.5);
        NSBezierPath *bubble = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x-spread,y-spread,2*spread,2*spread)];
        bubble.lineWidth = 2;
        [[color colorWithAlphaComponent:alpha*(1-proximity)] setStroke];
        [bubble stroke];
        [self drawEllipseAt:NSMakePoint(x-radius/3,y+radius/2) width:5 height:5 color:color];
        if (proximity > 0) {
            for (NSInteger spark=0; spark<4; spark++) {
                CGFloat angle = spark*M_PI_2 + M_PI_4;
                NSPoint point = NSMakePoint(x+cos(angle)*(spread+8),y+sin(angle)*(spread+8));
                [self drawSparkleAt:point size:1.5+2*proximity color:[color colorWithAlphaComponent:proximity]];
            }
        }
    }
}
- (void)drawPaperPlaneAt:(NSPoint)center time:(CGFloat)time pointer:(NSValue *)pointer {
    CGFloat angle = time*2*M_PI;
    NSPoint cruise = NSMakePoint(center.x + 112*sin(angle),center.y + 32*cos(angle));
    NSPoint plane = FollowPointer(cruise,pointer,120);
    for (NSInteger i=1; i<=12; i++) {
        CGFloat trail = angle - i*0.13;
        NSPoint point = FollowPointer(NSMakePoint(center.x+112*sin(trail),center.y+32*cos(trail)),pointer,120);
        [self drawEllipseAt:point width:6-i*0.3 height:6-i*0.3
            color:[self.accentColor colorWithAlphaComponent:MIN(0.9,(13-i)*0.065*self.intensity)]];
    }
    NSPoint target = pointer ? pointer.pointValue : NSMakePoint(plane.x+112*cos(angle),plane.y-32*sin(angle));
    [NSGraphicsContext saveGraphicsState];
    NSAffineTransform *transform = [NSAffineTransform transform];
    [transform translateXBy:plane.x yBy:plane.y];
    [transform rotateByRadians:atan2(target.y-plane.y,target.x-plane.x)];
    [transform concat];
    NSBezierPath *wing = [NSBezierPath bezierPath];
    [wing moveToPoint:NSMakePoint(53,0)];
    [wing lineToPoint:NSMakePoint(-40,31)];
    [wing lineToPoint:NSMakePoint(-22,0)];
    [wing lineToPoint:NSMakePoint(-40,-24)];
    [wing closePath];
    [self.accentColor setFill]; [wing fill];
    NSBezierPath *fold = [NSBezierPath bezierPath];
    [fold moveToPoint:NSMakePoint(-22,0)];
    [fold lineToPoint:NSMakePoint(45,0)];
    [self.inkColor setStroke];
    fold.lineWidth = 2; [fold stroke];
    [NSGraphicsContext restoreGraphicsState];
}
- (void)drawFishAt:(NSPoint)center time:(CGFloat)time pointer:(NSValue *)pointer {
    NSPoint drift = NSMakePoint(center.x + 48*sin(time*2*M_PI),center.y+10*cos(time*2*M_PI));
    NSPoint fish = FollowPointer(drift,pointer,115);
    CGFloat direction = (pointer ? pointer.pointValue.x >= fish.x : cos(time*2*M_PI) >= 0) ? 1 : -1;
    CGFloat tail = self.reducedMotion ? 0 : 6*sin(time*24);
    CGFloat x = fish.x, y = fish.y;
    NSColor *water = [NSColor colorWithSRGBRed:0.38 green:0.79 blue:0.90 alpha:1];
    for (NSInteger i=0; i<4; i++) {
        CGFloat radius = 12+i*13+4*sin(2*M_PI*time+i);
        NSBezierPath *wake = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x-direction*(i*21+50)-radius,y-radius/2,2*radius,radius)];
        [[water colorWithAlphaComponent:MIN(1,(0.55-i*0.1)*self.intensity)] setStroke];
        wake.lineWidth = 1.5; [wake stroke];
    }
    NSBezierPath *fin = [NSBezierPath bezierPath];
    [fin moveToPoint:NSMakePoint(x-direction*34,y)];
    [fin lineToPoint:NSMakePoint(x-direction*67,y+29+tail)];
    [fin lineToPoint:NSMakePoint(x-direction*64,y-29+tail)];
    [fin closePath];
    [self.accentColor setFill]; [fin fill];
    [self drawEllipseAt:fish width:91 height:56 color:self.accentColor];
    [self drawEllipseAt:NSMakePoint(x+direction*22,y+10) width:11 height:11 color:self.inkColor];
    [self drawEllipseAt:NSMakePoint(x+direction*24,y+10) width:5 height:5
        color:[NSColor colorWithWhite:0.14 alpha:1]];
    if (pointer) {
        NSPoint light = FollowPointer(fish,pointer,79);
        [self drawSparkleAt:light size:4 color:water];
    }
}
- (void)drawRect:(NSRect)dirtyRect {
    NSPoint center = NSMakePoint(300,295);
    CGFloat time = self.progress;
    NSValue *pointer = InteractiveStyle(self.style) && !self.reducedMotion ? [self pointerInEffect] : nil;
    [NSGraphicsContext saveGraphicsState];
    [[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:CelebrationArtworkCornerRadius yRadius:CelebrationArtworkCornerRadius] addClip];
    [self drawPrintedField:center time:time];
    switch (self.style) {
        case 5: [self drawPawStampAt:center time:time pointer:pointer]; break;
        case 6: [self drawConstellationAt:center time:time pointer:pointer]; break;
        case 7: [self drawBubblesAt:center time:time pointer:pointer]; break;
        case 8: [self drawPaperPlaneAt:center time:time pointer:pointer]; break;
        case 9: [self drawFishAt:center time:time pointer:pointer]; break;
        default: [self drawClassicBadge:center time:time]; break;
    }
    if (self.mascotID.length) {
        DrawMascot(self.mascotID,NSMakeRect(34,397,40,40),@"completed");
        NSString *name = MascotDefinition(self.mascotID)[@"name"];
        [name drawAtPoint:NSMakePoint(82,405) withAttributes:@{NSFontAttributeName:[NSFont systemFontOfSize:17 weight:NSFontWeightMedium],NSForegroundColorAttributeName:self.inkColor}];
    }
    NSString *styleName = CelebrationStyleTitles()[(NSUInteger)self.style % CelebrationStyleTitles().count];
    NSDictionary *type = @{NSFontAttributeName:[NSFont systemFontOfSize:16 weight:NSFontWeightMedium],
        NSForegroundColorAttributeName:self.accentColor};
    CGFloat width = [styleName sizeWithAttributes:type].width;
    [styleName drawAtPoint:NSMakePoint(563-width,405) withAttributes:type];
    [self drawReceiptAtTime:time];
    [NSGraphicsContext restoreGraphicsState];
}

@end

@interface CelebrationController () <NSPopoverDelegate>
@property(strong) NSPopover *partnerPreview;
@property(weak) WaitingForemanStage *partnerPreviewStage;
@property NSInteger lastStyle;
@property(strong) NSTextField *interactionHint;
@property(weak) NSPopUpButton *themeControl;
@end

@implementation CelebrationController
- (instancetype)initWithDirectory:(NSString *)directory {
    return [self initWithSettingsStore:[[SettingsStore alloc] initWithDirectory:directory]];
}
- (instancetype)initWithSettingsStore:(SettingsStore *)store {
    if ((self = [super init])) {
        MascotSetCustomAvatarDirectory(store.path.stringByDeletingLastPathComponent);
        self.settingsStore = store;
        self.settingsPath = self.settingsStore.path;
        self.settings = self.settingsStore.mutableSettings;
        MascotSetCustomAvatarName(self.settings[@"customAvatarName"]);
        self.settings[@"mascotID"] = MascotDefinition(self.settings[@"mascotID"])[@"id"];
        self.lastStyle = CelebrationRandomStyle;
        self.overlays = [NSMutableArray array];
    }
    return self;
}
- (void)showOnScreen:(NSScreen *)screen {
    if (![self.settings[@"enabled"] boolValue] || [self.settings[@"doNotDisturb"] boolValue] || self.overlays.count) return;
    NSArray *screens = [self.settings[@"allScreens"] boolValue] ? NSScreen.screens : (screen ? @[screen] : @[]);
    if (!screens.count) return;
    NSString *message = CelebrationRandomMessage(self.lastMessage);
    self.lastMessage = message;
    NSInteger style = CelebrationPlaybackStyle([self.settings[@"style"] integerValue], self.lastStyle);
    self.lastStyle = style;
    CFTimeInterval start = CACurrentMediaTime();
    NSArray<NSValue *> *protectedFrames = self.protectedWindowFrames ? self.protectedWindowFrames() : @[];
    for (NSScreen *display in screens) {
        NSRect frame = CelebrationFrameAvoidingWindows(display.visibleFrame, protectedFrames);
        if (NSIsEmptyRect(frame)) continue;
        NSPanel *overlay = [[CelebrationPanel alloc] initWithContentRect:frame styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
        overlay.backgroundColor = NSColor.clearColor;
        overlay.opaque = NO;
        overlay.alphaValue = 1;
        overlay.hasShadow = NO;
        overlay.ignoresMouseEvents = YES;
        overlay.hidesOnDeactivate = NO;
        overlay.releasedWhenClosed = NO;
        overlay.level = NSFloatingWindowLevel - 1;
        overlay.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces|NSWindowCollectionBehaviorFullScreenAuxiliary|NSWindowCollectionBehaviorIgnoresCycle;
        CelebrationView *view = [[CelebrationView alloc] initWithFrame:NSMakeRect(0,0,NSWidth(frame),NSHeight(frame))];
        [view setBoundsSize:NSMakeSize(600,460)];
        view.wantsLayer = YES;
        view.layer.cornerRadius = CelebrationArtworkCornerRadius;
        view.layer.masksToBounds = YES;
        view.message = message;
        view.mascotID = self.settings[@"mascotID"];
        view.startTime = start;
        view.duration = MIN(3.90, [self.settings[@"duration"] doubleValue]);
        view.intensity = [self.settings[@"intensity"] doubleValue];
        view.palette = [self.settings[@"palette"] integerValue];
        view.style = style;
        view.reducedMotion = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
        NSVisualEffectView *glass = CelebrationGlass(view.frame,NSVisualEffectBlendingModeBehindWindow);
        [glass addSubview:view];
        overlay.contentView = glass;
        [self.overlays addObject:overlay];
        [overlay orderFrontRegardless];
    }
    if (!self.overlays.count) return;
    __weak CelebrationController *weakSelf = self;
    self.animationTimer = [NSTimer timerWithTimeInterval:1.0/30 repeats:YES block:^(NSTimer *timer) {
        CelebrationController *owner = weakSelf;
        CelebrationView *first = (CelebrationView *)owner.overlays.firstObject.contentView.subviews.lastObject;
        if (!first || CACurrentMediaTime()-first.startTime >= first.duration) { [owner stop]; return; }
        for (NSPanel *overlay in owner.overlays) {
            CelebrationView *art = (CelebrationView *)overlay.contentView.subviews.lastObject;
            if (art.reducedMotion) continue;
            CFTimeInterval remaining = art.duration - (CACurrentMediaTime()-art.startTime);
            overlay.alphaValue = UnitProgress(remaining / MIN(0.24, art.duration*0.14));
            [art setNeedsDisplay:YES];
        }
    }];
    [NSRunLoop.mainRunLoop addTimer:self.animationTimer forMode:NSRunLoopCommonModes];
}
- (void)stopPreview {
    [self.previewTimer invalidate];
    self.previewTimer = nil;
}
- (void)stop {
    [self.animationTimer invalidate];
    self.animationTimer = nil;
    for (NSPanel *overlay in self.overlays) [overlay close];
    [self.overlays removeAllObjects];
}
- (void)changeSetting:(NSControl *)sender {
    NSArray *keys = @[@"enabled",@"palette",@"duration",@"intensity",@"allScreens",@"style",@"showStatusItem",@"inputMirrorEnabled",@"autoCollapsePanel",@"inputMirrorStyle",@"inputMirrorExcludeIDEs"];
    NSString *key = keys[sender.tag];
    if ([sender isKindOfClass:NSPopUpButton.class]) {
        NSInteger index = [(NSPopUpButton *)sender indexOfSelectedItem];
        if (index < 0) return;
        if ([key isEqual:@"inputMirrorStyle"]) self.settings[key] = @([(NSPopUpButton *)sender selectedTag]);
        else self.settings[key] = @([key isEqual:@"style"] ? index - 1 : index);
    }
    else if ([sender isKindOfClass:NSButton.class]) self.settings[key] = @([(NSButton *)sender state] == NSControlStateValueOn);
    else self.settings[key] = @(sender.doubleValue);
    self.durationLabel.stringValue = [NSString stringWithFormat:@"%.1f 秒",[self.settings[@"duration"] doubleValue]];
    [self saveChange:key];
    if ([@[@"style", @"palette", @"duration", @"intensity"] containsObject:key]) [self preview:sender];
}
- (void)saveChange:(NSString *)key { [self saveChange:key error:NULL]; }
- (BOOL)saveChange:(NSString *)key error:(NSError **)errorOut {
    [self stop];
    NSError *error = nil;
    BOOL saved = [self.settingsStore saveForKey:key error:&error];
    self.saveStatus.stringValue = saved ? @"设置已自动保存" : @"保存失败，请重新调整后重试";
    if (errorOut) *errorOut=error;
    if (self.settingDidChange) self.settingDidChange(key);
    if (!saved && self.settingSaveFailed) self.settingSaveFailed(error);
    return saved;
}
- (void)syncMascotChoicesUI {
    BOOL hasCustom = MascotHasCustomAvatar();
    if (self.customAvatarChoiceButton) {
        self.customAvatarChoiceButton.uploadPlaceholder = !hasCustom;
        NSDictionary *customDef = hasCustom ? MascotDefinition(@"custom") : @{@"name":@"上传头像", @"description":@"上传本地图片作为自定义头像，支持一键去除纯色或人像背景"};
        self.customAvatarChoiceButton.toolTip = [NSString stringWithFormat:@"%@\n%@", customDef[@"name"], customDef[@"description"]];
        self.customAvatarChoiceButton.accessibilityLabel = hasCustom ? [NSString stringWithFormat:@"选择%@", customDef[@"name"]] : @"上传自定义头像";
    }
    if (self.avatarClearButton) {
        self.avatarClearButton.hidden = !hasCustom || (self.settingsTabControl && self.settingsTabControl.selectedSegment != 0);
        self.avatarClearButton.enabled = hasCustom;
    }
    for (NSView *view in self.settingsWindow.contentView.subviews) if ([view isKindOfClass:MascotChoiceButton.class]) {
        MascotChoiceButton *choice = (MascotChoiceButton *)view;
        choice.chosen = (!choice.uploadPlaceholder && [choice.mascotID isEqual:self.settings[@"mascotID"]]);
        choice.accessibilityValue = choice.chosen ? @"已选择" : @"未选择";
        [choice setNeedsDisplay:YES];
    }
    self.mascotDescription.stringValue = MascotDefinition(self.settings[@"mascotID"])[@"description"];
}
- (void)changeMascot:(MascotChoiceButton *)sender {
    if ([sender.mascotID isEqual:@"custom"] && !MascotHasCustomAvatar()) {
        [self uploadCustomAvatar:sender];
        return;
    }
    self.settings[@"mascotID"] = MascotDefinition(sender.mascotID)[@"id"];
    [self syncMascotChoicesUI];
    [self saveChange:@"mascotID"];
    [self preview:sender];
}
- (BOOL)importCustomAvatarAtURL:(NSURL *)url {
    if (!url) return NO;
    BOOL removeBg = [self.settings[@"avatarRemoveBg"] boolValue];
    NSError *error = nil;
    if (!MascotImportCustomAvatarFromURL(url, removeBg, &error)) {
        self.saveStatus.stringValue = error.localizedDescription ?: @"头像导入失败，请选择有效的图片文件";
        return NO;
    }
    self.settings[@"customAvatarName"] = @"我的头像";
    MascotSetCustomAvatarName(self.settings[@"customAvatarName"]);
    self.settings[@"mascotID"] = @"custom";
    [self syncMascotChoicesUI];
    if (![self saveChange:@"mascotID" error:NULL]) return NO;
    self.saveStatus.stringValue = removeBg ? @"已导入自定义头像并自动去除背景" : @"已导入自定义头像";
    [self preview:nil];
    return YES;
}
- (void)uploadCustomAvatar:(id)sender {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = YES;
    panel.canChooseDirectories = NO;
    panel.allowsMultipleSelection = NO;
    panel.title = @"选择自定义头像图片";
    panel.prompt = @"设为头像";
    panel.message = [self.settings[@"avatarRemoveBg"] boolValue]
        ? @"支持 PNG / JPG / WebP / HEIC 等格式，将自动抠除背景"
        : @"支持 PNG / JPG / WebP / HEIC 等格式";
    #pragma clang diagnostic push
    #pragma clang diagnostic ignored "-Wdeprecated-declarations"
    panel.allowedFileTypes = @[@"png", @"jpg", @"jpeg", @"webp", @"heic", @"gif", @"tiff", @"bmp"];
    #pragma clang diagnostic pop
    if ([panel runModal] == NSModalResponseOK && panel.URL) {
        [self importCustomAvatarAtURL:panel.URL];
    }
}
- (void)toggleAvatarRemoveBg:(NSButton *)sender {
    BOOL removeBg = (sender.state == NSControlStateValueOn);
    self.settings[@"avatarRemoveBg"] = @(removeBg);
    if (MascotHasCustomAvatar()) {
        MascotReprocessCustomAvatar(removeBg, NULL);
        [self syncMascotChoicesUI];
        if (![self saveChange:@"mascotID" error:NULL]) return;
        self.saveStatus.stringValue = removeBg ? @"已为自定义头像开启自动去背景" : @"已恢复自定义头像原图裁剪";
        [self preview:sender];
    } else {
        [self saveChange:@"avatarRemoveBg"];
    }
}
- (void)clearCustomAvatar:(id)sender {
    MascotClearCustomAvatar();
    if ([self.settings[@"mascotID"] isEqual:@"custom"]) {
        self.settings[@"mascotID"] = @"foreman";
    }
    [self syncMascotChoicesUI];
    if (![self saveChange:@"mascotID" error:NULL]) return;
    self.saveStatus.stringValue = @"已移除自定义头像";
    [self preview:sender];
}
- (void)applyTheme {
    switch ([self.settings[@"theme"] integerValue]) {
        case PanelThemeLight: NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua]; break;
        case PanelThemeSystem: NSApp.appearance = nil; break;
        default: NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua]; break;
    }
}
- (void)changeTheme:(id)sender {
    NSInteger theme = [sender isKindOfClass:NSPopUpButton.class] ? [sender indexOfSelectedItem] : [sender tag];
    if (theme < PanelThemeDark || theme > PanelThemeSystem) return;
    self.settings[@"theme"] = @(theme);
    [self.themeControl selectItemAtIndex:theme];
    [self applyTheme];
    [self saveChange:@"theme"];
}
- (void)preview:(id)sender {
    [self stopPreview];
    if (!self.previewView) return;
    CelebrationView *view = self.previewView;
    view.duration = MIN(3.90,[self.settings[@"duration"] doubleValue]);
    view.startTime = CACurrentMediaTime();
    view.stillFrame = NO;
    view.style = CelebrationPlaybackStyle([self.settings[@"style"] integerValue], view.style);
    view.mascotID = self.settings[@"mascotID"];
    view.palette = [self.settings[@"palette"] integerValue];
    view.intensity = [self.settings[@"intensity"] doubleValue];
    view.alphaValue = 1;
    view.reducedMotion = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    self.interactionHint.hidden = !InteractiveStyle(view.style) || view.reducedMotion;
    view.message = CelebrationRandomMessage(self.lastMessage);
    self.lastMessage = view.message;
    [view setNeedsDisplay:YES];
    __weak CelebrationController *weakSelf = self;
    self.previewTimer = [NSTimer timerWithTimeInterval:1.0/30 repeats:YES block:^(NSTimer *timer) {
        CelebrationController *owner = weakSelf;
        CelebrationView *preview = owner.previewView;
        if (!owner) { [timer invalidate]; return; }
        if (!owner.settingsWindow.visible) { [owner stopPreview]; return; }
        if (CACurrentMediaTime()-preview.startTime >= preview.duration) {
            [owner stopPreview];
            preview.stillFrame = YES;
        }
        [preview setNeedsDisplay:YES];
    }];
    [NSRunLoop.mainRunLoop addTimer:self.previewTimer forMode:NSRunLoopCommonModes];
}
- (NSViewController *)buildPartnerPreviewController {
    NSViewController *controller = [NSViewController new];
    controller.view = [[NSView alloc] initWithFrame:NSMakeRect(0,0,384,156)];
    NSString *role = self.settings[@"mascotID"];
    CGFloat height = ForemanStageHeightForMascot(role);
    WaitingForemanStage *stage = [[WaitingForemanStage alloc]
        initWithFrame:NSMakeRect(12,10+(100-height)/2,360,height) mascotID:role];
    stage.settingsPreview = YES;
    self.partnerPreviewStage = stage;
    [controller.view addSubview:stage];

    NSTextField *label = [NSTextField labelWithString:@"预览伙伴"];
    label.frame = NSMakeRect(14,123,66,19);
    [controller.view addSubview:label];
    NSPopUpButton *picker = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(82,118,146,28) pullsDown:NO];
    for (NSDictionary *item in AllMascotCatalog()) {
        NSMenuItem *option = [[NSMenuItem alloc] initWithTitle:item[@"name"] action:NULL keyEquivalent:@""];
        option.representedObject = item[@"id"];
        [picker.menu addItem:option];
        if ([item[@"id"] isEqual:role]) [picker selectItem:option];
    }
    picker.accessibilityLabel = @"预览伙伴";
    picker.target = self;
    picker.action = @selector(changePreviewPartner:);
    [controller.view addSubview:picker];

    NSButton *next = [NSButton buttonWithTitle:@"下一个动作" target:stage action:@selector(nextPair:)];
    next.frame = NSMakeRect(257,118,114,28);
    [controller.view addSubview:next];
    return controller;
}
- (void)showPartnerPreview:(NSButton *)sender {
    if (self.partnerPreview.shown) {
        [self dismissPartnerPreview];
        return;
    }
    NSViewController *controller = [self buildPartnerPreviewController];
    NSPopover *popover = [NSPopover new];
    popover.contentViewController = controller;
    popover.behavior = NSPopoverBehaviorTransient;
    popover.delegate = self;
    self.partnerPreview = popover;
    [popover showRelativeToRect:sender.bounds ofView:sender preferredEdge:NSMinYEdge];
}
- (void)changePreviewPartner:(NSPopUpButton *)picker {
    NSString *role = picker.selectedItem.representedObject;
    CGFloat height = ForemanStageHeightForMascot(role);
    self.partnerPreviewStage.frame = NSMakeRect(12,10+(100-height)/2,360,height);
    self.partnerPreviewStage.mascotID = role;
}
- (void)popoverDidShow:(NSNotification *)notification {
    [self.partnerPreviewStage syncPlayback:nil];
}
- (void)dismissPartnerPreview {
    NSPopover *popover = self.partnerPreview;
    [self.partnerPreviewStage removeFromSuperview];
    self.partnerPreviewStage = nil;
    self.partnerPreview = nil;
    [popover close];
}
- (void)popoverDidClose:(NSNotification *)notification {
    if (notification.object != self.partnerPreview) return;
    [self.partnerPreviewStage removeFromSuperview];
    self.partnerPreviewStage = nil;
    self.partnerPreview = nil;
}
- (void)windowWillClose:(NSNotification *)notification {
    [self dismissPartnerPreview];
    [self stopPreview];
}
- (void)showSettings:(id)sender {
    if (self.settingsWindow) { [self.settingsWindow makeKeyAndOrderFront:nil]; [NSApp activateIgnoringOtherApps:YES]; [self preview:nil]; return; }
    [self buildSettings];
    [self.settingsWindow center]; [self.settingsWindow makeKeyAndOrderFront:nil]; [NSApp activateIgnoringOtherApps:YES];
    [self preview:nil];
}
static PanelSurface *SettingsCard(NSRect frame) {
    PanelSurface *card = [[PanelSurface alloc] initWithFrame:frame];
    card.wantsLayer = YES;
    card.layer.cornerRadius = 14.0;
    card.layer.borderWidth = 1.0;
    card.fillColor = PanelColor(0xffffff, 0x22262e, 1.0);
    card.outlineColor = PanelColor(0xe2e8f0, 0x313744, 1.0);
    return card;
}
static PanelSurface *SettingsRowDivider(CGFloat x, CGFloat y, CGFloat width) {
    PanelSurface *line = [[PanelSurface alloc] initWithFrame:NSMakeRect(x, y, width, 1.0)];
    line.fillColor = PanelColor(0xedf0f5, 0x2f3542, 0.9);
    return line;
}
- (void)registerTabView:(NSView *)view forTab:(NSInteger)tabIndex {
    if (!view || tabIndex < 0 || tabIndex >= (NSInteger)self.settingsTabGroups.count) return;
    [self.settingsTabGroups[tabIndex] addObject:view];
    view.hidden = (self.settingsTabControl.selectedSegment != tabIndex);
}
- (void)switchSettingsTab:(NSSegmentedControl *)sender {
    [self selectSettingsTab:sender.selectedSegment];
}
- (void)selectSettingsTab:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)self.settingsTabGroups.count) index = 0;
    if (index != 0) [self dismissPartnerPreview];
    self.settingsTabControl.selectedSegment = index;
    for (NSInteger t = 0; t < (NSInteger)self.settingsTabGroups.count; t++) {
        BOOL hidden = (t != index);
        for (NSView *v in self.settingsTabGroups[t]) v.hidden = hidden;
    }
    if (index == 2) {
        [self preview:nil];
    } else {
        [self stopPreview];
    }
    if (self.avatarClearButton) {
        self.avatarClearButton.hidden = (index != 0) || !MascotHasCustomAvatar();
    }
}
- (void)buildSettings {
    if (self.settingsWindow) return;
    self.settingsWindow = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,780,560) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
    self.settingsWindow.title = @"工头喵 · 主面板";
    self.settingsWindow.releasedWhenClosed = NO;
    self.settingsWindow.delegate = self;
    PanelSurface *root = [[PanelSurface alloc] initWithFrame:self.settingsWindow.contentView.frame];
    root.fillColor = PanelColor(0xf4f6fa,0x161920,1);
    self.settingsWindow.contentView = root;

    self.settingsTabGroups = @[[NSMutableArray array], [NSMutableArray array], [NSMutableArray array]];

    // Top Navigation Bar: Segmented Tabs (left) + Quick Utility Actions (added by TaskPanel on right)
    NSSegmentedControl *tabs = [NSSegmentedControl segmentedControlWithLabels:@[@"伙伴与外观", @"效率与浮窗", @"完成庆祝"]
                                                                 trackingMode:NSSegmentSwitchTrackingSelectOne
                                                                       target:self
                                                                       action:@selector(switchSettingsTab:)];
    tabs.segmentStyle = NSSegmentStyleAutomatic;
    tabs.frame = NSMakeRect(24, 510, 324, 28);
    tabs.selectedSegment = 0;
    [root addSubview:tabs];
    self.settingsTabControl = tabs;

    [root addSubview:SettingsRowDivider(24, 496, 732)];

    void (^addToTab)(NSView *, NSInteger) = ^(NSView *v, NSInteger tab) {
        [root addSubview:v];
        [self registerTabView:v forTab:tab];
    };

    // ==================== TAB 0: 伙伴与外观 ====================
    addToTab(SettingsCard(NSMakeRect(24, 250, 732, 234)), 0);
    addToTab(SettingsCard(NSMakeRect(24, 52, 732, 188)), 0);

    NSTextField *roleHeading = [NSTextField labelWithString:@"伙伴与自定义头像"];
    roleHeading.font = [NSFont systemFontOfSize:15.5 weight:NSFontWeightSemibold];
    roleHeading.frame = NSMakeRect(42, 452, 152, 22);
    addToTab(roleHeading, 0);

    NSTextField *roleSub = [NSTextField labelWithString:@"浮窗、菜单栏与庆祝动效同步切换"];
    roleSub.font = [NSFont systemFontOfSize:12];
    roleSub.textColor = NSColor.secondaryLabelColor;
    roleSub.frame = NSMakeRect(190, 453, 250, 18);
    addToTab(roleSub, 0);

    NSButton *removeBgToggle = [NSButton checkboxWithTitle:@"自动去背景" target:self action:@selector(toggleAvatarRemoveBg:)];
    removeBgToggle.font = [NSFont systemFontOfSize:12];
    removeBgToggle.frame = NSMakeRect(482, 452, 92, 22);
    removeBgToggle.toolTip = @"上传图片时自动识别主体并去除纯色/照片背景";
    removeBgToggle.state = [self.settings[@"avatarRemoveBg"] boolValue] ? NSControlStateValueOn : NSControlStateValueOff;
    addToTab(removeBgToggle, 0);
    self.avatarRemoveBgCheckbox = removeBgToggle;

    NSButton *uploadAvatarBtn = [NSButton buttonWithTitle:@"上传头像…" target:self action:@selector(uploadCustomAvatar:)];
    uploadAvatarBtn.bezelStyle = NSBezelStyleRounded;
    uploadAvatarBtn.controlSize = NSControlSizeSmall;
    uploadAvatarBtn.frame = NSMakeRect(580, 450, 92, 24);
    uploadAvatarBtn.toolTip = @"从本地选择 PNG / JPG 等图片作为专属头像";
    addToTab(uploadAvatarBtn, 0);
    self.avatarUploadButton = uploadAvatarBtn;

    NSButton *clearAvatarBtn = [NSButton buttonWithTitle:@"清除" target:self action:@selector(clearCustomAvatar:)];
    clearAvatarBtn.bezelStyle = NSBezelStyleRounded;
    clearAvatarBtn.controlSize = NSControlSizeSmall;
    clearAvatarBtn.frame = NSMakeRect(676, 450, 62, 24);
    clearAvatarBtn.toolTip = @"移除当前上传的自定义头像并恢复工头喵";
    addToTab(clearAvatarBtn, 0);
    self.avatarClearButton = clearAvatarBtn;

    // Row 1: 6 classic vector mascots (x=42..738, total width=696)
    NSInteger roleIndex = 0;
    for (NSDictionary *role in MascotCatalog()) {
        CGFloat x = 42.0 + (roleIndex++) * 117.6;
        MascotChoiceButton *choice = [[MascotChoiceButton alloc] initWithFrame:NSMakeRect(round(x), 366, 108, 78)];
        choice.mascotID = role[@"id"];
        choice.chosen = [role[@"id"] isEqual:self.settings[@"mascotID"]];
        choice.target = self; choice.action = @selector(changeMascot:);
        choice.bordered = NO;
        choice.toolTip = [NSString stringWithFormat:@"%@\n%@",role[@"name"],role[@"description"]];
        choice.accessibilityLabel = [NSString stringWithFormat:@"选择%@",role[@"name"]];
        choice.accessibilityValue = choice.chosen ? @"已选择" : @"未选择";
        addToTab(choice, 0);
    }

    // Row 2: 7 cutout preset avatars + 1 custom upload slot (8 cards across x=42..738)
    NSInteger presetIndex = 0;
    NSArray<NSDictionary *> *presets = PresetAvatarCatalog();
    NSInteger totalRow2 = (NSInteger)presets.count + 1;
    CGFloat row2CardW = 81.0;
    CGFloat row2Step = totalRow2 > 1 ? (696.0 - row2CardW) / (CGFloat)(totalRow2 - 1) : 0.0;
    for (NSDictionary *role in presets) {
        CGFloat x = 42.0 + (presetIndex++) * row2Step;
        MascotChoiceButton *choice = [[MascotChoiceButton alloc] initWithFrame:NSMakeRect(round(x), 280, row2CardW, 78)];
        choice.mascotID = role[@"id"];
        choice.chosen = [role[@"id"] isEqual:self.settings[@"mascotID"]];
        choice.target = self; choice.action = @selector(changeMascot:);
        choice.bordered = NO;
        choice.toolTip = [NSString stringWithFormat:@"%@\n%@",role[@"name"],role[@"description"]];
        choice.accessibilityLabel = [NSString stringWithFormat:@"选择%@",role[@"name"]];
        choice.accessibilityValue = choice.chosen ? @"已选择" : @"未选择";
        addToTab(choice, 0);
    }

    MascotChoiceButton *customChoice = [[MascotChoiceButton alloc] initWithFrame:NSMakeRect(round(42.0 + presetIndex * row2Step), 280, row2CardW, 78)];
    customChoice.mascotID = @"custom";
    customChoice.uploadPlaceholder = !MascotHasCustomAvatar();
    customChoice.chosen = (!customChoice.uploadPlaceholder && [@"custom" isEqual:self.settings[@"mascotID"]]);
    customChoice.target = self;
    customChoice.action = @selector(changeMascot:);
    customChoice.bordered = NO;
    NSMenu *customMenu = [NSMenu new];
    [customMenu addItemWithTitle:@"上传新头像…" action:@selector(uploadCustomAvatar:) keyEquivalent:@""].target = self;
    [customMenu addItemWithTitle:@"移除自定义头像" action:@selector(clearCustomAvatar:) keyEquivalent:@""].target = self;
    customChoice.menu = customMenu;
    addToTab(customChoice, 0);
    self.customAvatarChoiceButton = customChoice;

    self.mascotDescription = [NSTextField labelWithString:MascotDefinition(self.settings[@"mascotID"])[@"description"]];
    self.mascotDescription.textColor = NSColor.secondaryLabelColor;
    self.mascotDescription.font = [NSFont systemFontOfSize:12];
    self.mascotDescription.frame = NSMakeRect(44, 256, 545, 18);
    addToTab(self.mascotDescription, 0);
    NSButton *previewPartner = [NSButton buttonWithTitle:@"预览提示动画" target:self action:@selector(showPartnerPreview:)];
    previewPartner.controlSize = NSControlSizeSmall;
    previewPartner.frame = NSMakeRect(620,252,118,25);
    addToTab(previewPartner, 0);
    [self syncMascotChoicesUI];

    NSTextField *baseHeading = [NSTextField labelWithString:@"基础与外观"];
    baseHeading.font = [NSFont systemFontOfSize:15.5 weight:NSFontWeightSemibold];
    baseHeading.frame = NSMakeRect(44, 206, 200, 22);
    addToTab(baseHeading, 0);

    // Row 1: Theme
    NSTextField *themeLabel = [NSTextField labelWithString:@"界面主题"];
    themeLabel.font = [NSFont systemFontOfSize:13];
    themeLabel.frame = NSMakeRect(44, 170, 140, 22);
    addToTab(themeLabel, 0);
    NSPopUpButton *theme = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(564, 168, 172, 26) pullsDown:NO];
    [theme addItemsWithTitles:PanelThemeTitles()];
    [theme selectItemAtIndex:[self.settings[@"theme"] integerValue]];
    theme.accessibilityLabel = @"界面主题";
    theme.target = self;
    theme.action = @selector(changeTheme:);
    addToTab(theme, 0);
    self.themeControl = theme;

    addToTab(SettingsRowDivider(44, 156, 692), 0);

    // Row 2: Status bar & floating task panel
    NSTextField *panelRowLabel = [NSTextField labelWithString:@"菜单栏与任务浮窗"];
    panelRowLabel.font = [NSFont systemFontOfSize:13];
    panelRowLabel.frame = NSMakeRect(44, 122, 140, 22);
    addToTab(panelRowLabel, 0);
    NSButton *statusItem = [NSButton checkboxWithTitle:@"在状态栏显示任务数量" target:self action:@selector(changeSetting:)];
    statusItem.frame = NSMakeRect(384, 122, 194, 22);
    statusItem.tag = 6;
    statusItem.state = [self.settings[@"showStatusItem"] boolValue] ? NSControlStateValueOn : NSControlStateValueOff;
    addToTab(statusItem, 0);

    addToTab(SettingsRowDivider(44, 108, 692), 0);

    // Row 3: Launch at login & Accessibility (controls injected by TaskPanel on right)
    NSTextField *sysRowLabel = [NSTextField labelWithString:@"自启动与系统权限"];
    sysRowLabel.font = [NSFont systemFontOfSize:13];
    sysRowLabel.frame = NSMakeRect(44, 70, 140, 22);
    addToTab(sysRowLabel, 0);

    // ==================== TAB 1: 效率与浮窗 ====================
    addToTab(SettingsCard(NSMakeRect(24, 326, 732, 152)), 1);
    addToTab(SettingsCard(NSMakeRect(24, 52, 732, 258)), 1);

    // Card 1: Single-screen auto-collapse
    NSTextField *collapseHeading = [NSTextField labelWithString:@"单屏省空间 · 自动收起"];
    collapseHeading.font = [NSFont systemFontOfSize:15.5 weight:NSFontWeightSemibold];
    collapseHeading.frame = NSMakeRect(44, 444, 260, 22);
    addToTab(collapseHeading, 1);

    NSButton *autoCollapse = [NSButton checkboxWithTitle:@"开启单屏自动收起" target:self action:@selector(changeSetting:)];
    autoCollapse.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
    autoCollapse.frame = NSMakeRect(44, 408, 260, 22);
    autoCollapse.tag = 8;
    autoCollapse.state = [self.settings[@"autoCollapsePanel"] boolValue] ? NSControlStateValueOn : NSControlStateValueOff;
    addToTab(autoCollapse, 1);
    self.autoCollapseCheckbox = autoCollapse;

    NSTextField *collapseDesc = [NSTextField wrappingLabelWithString:@"• 默认保持小胶囊收起状态，不遮挡单屏编码视野\n• 鼠标移入自动展开、移出 1 秒后自动收缩；新任务或状态变更展开 10 秒后自动收缩"];
    collapseDesc.font = [NSFont systemFontOfSize:12];
    collapseDesc.textColor = NSColor.secondaryLabelColor;
    collapseDesc.frame = NSMakeRect(44, 344, 692, 52);
    addToTab(collapseDesc, 1);

    // Card 2: Multi-screen Input Mirror
    NSTextField *mirrorHeading = [NSTextField labelWithString:@"多屏防扭头 · 全局输入镜像"];
    mirrorHeading.font = [NSFont systemFontOfSize:15.5 weight:NSFontWeightSemibold];
    mirrorHeading.frame = NSMakeRect(44, 274, 280, 22);
    addToTab(mirrorHeading, 1);

    NSButton *mirrorClearHistory = [NSButton buttonWithTitle:@"清空历史" target:self action:@selector(triggerInputMirrorClearHistory:)];
    mirrorClearHistory.bezelStyle = NSBezelStyleRounded;
    mirrorClearHistory.frame = NSMakeRect(432, 270, 96, 28);
    mirrorClearHistory.toolTip = @"立即清空镜像输入的所有本地历史与未发送草稿（默认超过 7 天自动清理）";
    addToTab(mirrorClearHistory, 1);
    self.inputMirrorClearHistoryButton = mirrorClearHistory;

    NSButton *mirrorReset = [NSButton buttonWithTitle:@"重置位置" target:self action:@selector(triggerInputMirrorReset:)];
    mirrorReset.bezelStyle = NSBezelStyleRounded;
    mirrorReset.frame = NSMakeRect(536, 270, 96, 28);
    mirrorReset.toolTip = @"将输入镜像浮窗恢复到主屏幕默认居中位置";
    addToTab(mirrorReset, 1);
    self.inputMirrorResetButton = mirrorReset;

    NSButton *mirrorPreview = [NSButton buttonWithTitle:@"预览浮窗" target:self action:@selector(triggerInputMirrorPreview:)];
    mirrorPreview.bezelStyle = NSBezelStyleRounded;
    mirrorPreview.frame = NSMakeRect(640, 270, 96, 28);
    addToTab(mirrorPreview, 1);
    self.inputMirrorPreviewButton = mirrorPreview;

    NSButton *inputMirror = [NSButton checkboxWithTitle:@"开启全局输入镜像浮窗（快捷键 ⌥⌘M）" target:self action:@selector(changeSetting:)];
    inputMirror.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
    inputMirror.frame = NSMakeRect(44, 234, 320, 22);
    inputMirror.tag = 7;
    inputMirror.state = [self.settings[@"inputMirrorEnabled"] boolValue] ? NSControlStateValueOn : NSControlStateValueOff;
    addToTab(inputMirror, 1);
    self.inputMirrorCheckbox = inputMirror;

    NSButton *excludeIDEs = [NSButton checkboxWithTitle:@"忽略 IDE 编辑器（VS Code / Cursor 等）" target:self action:@selector(changeSetting:)];
    excludeIDEs.font = [NSFont systemFontOfSize:12.5];
    excludeIDEs.frame = NSMakeRect(390, 234, 346, 22);
    excludeIDEs.tag = 10;
    excludeIDEs.toolTip = @"避免在 VS Code、Cursor、Windsurf、TRAE、Qoder、CodeBuddy 的搜索框或代码编辑区误弹出";
    excludeIDEs.state = [self.settings[@"inputMirrorExcludeIDEs"] boolValue] ? NSControlStateValueOn : NSControlStateValueOff;
    addToTab(excludeIDEs, 1);
    self.inputMirrorExcludeIDEsCheckbox = excludeIDEs;

    addToTab(SettingsRowDivider(44, 214, 692), 1);

    NSTextField *mirrorStyleLabel = [NSTextField labelWithString:@"浮窗视觉样式"];
    mirrorStyleLabel.font = [NSFont systemFontOfSize:13];
    mirrorStyleLabel.frame = NSMakeRect(44, 174, 140, 22);
    addToTab(mirrorStyleLabel, 1);

    NSPopUpButton *mirrorStyle = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(546, 172, 190, 26) pullsDown:NO];
    [mirrorStyle addItemsWithTitles:InputMirrorStyleTitles()];
    NSArray<NSNumber *> *styleIDs = InputMirrorStyleIDs();
    for (NSInteger i = 0; i < mirrorStyle.numberOfItems; i++) {
        NSMenuItem *item = [mirrorStyle itemAtIndex:i];
        item.tag = styleIDs[i].integerValue;
        item.image = IMMirrorStyleSwatch((InputMirrorStyle)item.tag);
    }
    mirrorStyle.accessibilityLabel = @"浮窗视觉样式";
    NSInteger savedMirrorStyle = [self.settings[@"inputMirrorStyle"] integerValue];
    [mirrorStyle selectItemWithTag:IMResolvedMirrorStyle(savedMirrorStyle)];
    mirrorStyle.tag = 9;
    mirrorStyle.target = self;
    mirrorStyle.action = @selector(changeSetting:);
    addToTab(mirrorStyle, 1);
    self.inputMirrorStyleControl = mirrorStyle;

    addToTab(SettingsRowDivider(44, 156, 692), 1);

    NSTextField *mirrorHint = [NSTextField labelWithString:@"已关闭 · 仅对已支持的 AI 应用输入框生效"];
    mirrorHint.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
    mirrorHint.textColor = PanelColor(0x2563eb, 0x93c5fd, 1.0);
    mirrorHint.frame = NSMakeRect(44, 122, 692, 20);
    addToTab(mirrorHint, 1);
    self.inputMirrorHint = mirrorHint;

    NSTextField *mirrorDesc = [NSTextField wrappingLabelWithString:@"• 仅在 Codex、Antigravity、Cursor、Claude、千问、TRAE、CodeBuddy 等 AI 应用输入框弹出，不干扰其他软件\n• 支持 📎 附件、@ 与 / 联动、框内右下角「历史」草稿回溯与一键复制填入（本地保留 7 天，超期自动清理）"];
    mirrorDesc.font = [NSFont systemFontOfSize:12];
    mirrorDesc.textColor = NSColor.secondaryLabelColor;
    mirrorDesc.frame = NSMakeRect(44, 68, 692, 46);
    addToTab(mirrorDesc, 1);

    // ==================== TAB 2: 完成庆祝 ====================
    addToTab(SettingsCard(NSMakeRect(24, 52, 344, 426)), 2);
    addToTab(SettingsCard(NSMakeRect(384, 52, 372, 426)), 2);

    NSTextField *heading = [NSTextField labelWithString:@"任务完成庆祝"];
    heading.font = [NSFont systemFontOfSize:15.5 weight:NSFontWeightSemibold];
    heading.frame = NSMakeRect(44, 444, 200, 22);
    addToTab(heading, 2);

    NSButton *enabled = [NSButton checkboxWithTitle:@"任务完成时显示庆祝弹窗" target:self action:@selector(changeSetting:)];
    enabled.frame = NSMakeRect(44, 404, 300, 22); enabled.tag = 0;
    enabled.state = [self.settings[@"enabled"] boolValue] ? NSControlStateValueOn : NSControlStateValueOff;
    addToTab(enabled, 2);

    NSButton *screens = [NSButton checkboxWithTitle:@"在所有显示器上同时庆祝" target:self action:@selector(changeSetting:)];
    screens.frame = NSMakeRect(44, 372, 300, 22); screens.tag = 4;
    screens.state = [self.settings[@"allScreens"] boolValue] ? NSControlStateValueOn : NSControlStateValueOff;
    addToTab(screens, 2);

    addToTab(SettingsRowDivider(44, 352, 304), 2);

    NSTextField *styleLabel = [NSTextField labelWithString:@"动画效果"];
    styleLabel.frame = NSMakeRect(44, 310, 72, 22); addToTab(styleLabel, 2);
    NSPopUpButton *style = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(122, 308, 226, 26) pullsDown:NO];
    [style addItemWithTitle:@"随机"];
    [style addItemsWithTitles:CelebrationStyleTitles()];
    [style selectItemAtIndex:[self.settings[@"style"] integerValue] + 1];
    style.tag = 5; style.target = self; style.action = @selector(changeSetting:); addToTab(style, 2);

    NSTextField *paletteLabel = [NSTextField labelWithString:@"光效配色"];
    paletteLabel.frame = NSMakeRect(44, 258, 72, 22); addToTab(paletteLabel, 2);
    NSPopUpButton *palette = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(122, 256, 226, 26) pullsDown:NO];
    [palette addItemsWithTitles:@[@"暖光",@"冷光"]];
    [palette selectItemAtIndex:[self.settings[@"palette"] integerValue]];
    palette.tag = 1; palette.target = self; palette.action = @selector(changeSetting:); addToTab(palette, 2);

    NSTextField *durLabelTitle = [NSTextField labelWithString:@"持续时长"];
    durLabelTitle.frame = NSMakeRect(44, 204, 72, 22); addToTab(durLabelTitle, 2);
    NSSlider *duration = [NSSlider sliderWithValue:[self.settings[@"duration"] doubleValue] minValue:1 maxValue:4 target:self action:@selector(changeSetting:)];
    duration.continuous = NO;
    duration.frame = NSMakeRect(122, 204, 170, 24); duration.tag = 2; duration.accessibilityLabel = @"庆祝持续时间，1 至 4 秒"; addToTab(duration, 2);
    self.durationLabel = [NSTextField labelWithString:[NSString stringWithFormat:@"%.1f 秒",duration.doubleValue]];
    self.durationLabel.frame = NSMakeRect(298, 204, 52, 22); addToTab(self.durationLabel, 2);

    NSTextField *intLabelTitle = [NSTextField labelWithString:@"光效强度"];
    intLabelTitle.frame = NSMakeRect(44, 150, 72, 22); addToTab(intLabelTitle, 2);
    NSSlider *intensity = [NSSlider sliderWithValue:[self.settings[@"intensity"] doubleValue] minValue:0.4 maxValue:1.3 target:self action:@selector(changeSetting:)];
    intensity.continuous = NO;
    intensity.frame = NSMakeRect(122, 150, 226, 24); intensity.tag = 3; intensity.accessibilityLabel = @"光效强度"; addToTab(intensity, 2);

    // Right Card: Live Preview
    NSTextField *previewTitle = [NSTextField labelWithString:@"效果预览"];
    previewTitle.font = [NSFont systemFontOfSize:15.5 weight:NSFontWeightSemibold];
    previewTitle.frame = NSMakeRect(404, 444, 140, 22); addToTab(previewTitle, 2);
    NSButton *preview = [NSButton buttonWithTitle:@"预览效果" target:self action:@selector(preview:)];
    preview.bezelStyle = NSBezelStyleRounded; preview.frame = NSMakeRect(636, 440, 100, 28); addToTab(preview, 2);

    NSView *previewStage = [[NSView alloc] initWithFrame:NSMakeRect(402, 126, 336, 294)];
    addToTab(previewStage, 2);
    NSVisualEffectView *previewGlass = CelebrationGlass(NSMakeRect(0, 30, 336, 258), NSVisualEffectBlendingModeWithinWindow);
    [previewStage addSubview:previewGlass];
    self.previewView = [[CelebrationView alloc] initWithFrame:NSMakeRect(0, 0, 336, 258)];
    [self.previewView setBoundsSize:NSMakeSize(600, 460)];
    self.previewView.wantsLayer = YES;
    self.previewView.layer.cornerRadius = CelebrationArtworkCornerRadius;
    self.previewView.layer.masksToBounds = YES;
    [previewGlass addSubview:self.previewView];
    self.previewView.mascotID = self.settings[@"mascotID"];
    self.previewView.palette = [self.settings[@"palette"] integerValue];
    self.previewView.intensity = [self.settings[@"intensity"] doubleValue];
    self.previewView.style = CelebrationPlaybackStyle([self.settings[@"style"] integerValue], CelebrationRandomStyle);
    self.previewView.reducedMotion = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    self.previewView.stillFrame = YES;
    self.previewView.message = CelebrationMessages().firstObject;
    self.interactionHint = [NSTextField labelWithString:@"将指针移入预览区互动"];
    self.interactionHint.textColor = NSColor.secondaryLabelColor;
    self.interactionHint.font = [NSFont systemFontOfSize:12];
    self.interactionHint.frame = NSMakeRect(0, 4, 336, 20);
    self.interactionHint.hidden = !InteractiveStyle(self.previewView.style) || self.previewView.reducedMotion;
    [previewStage addSubview:self.interactionHint];

    // Bottom status bar (always visible across all tabs)
    self.saveStatus = [NSTextField labelWithString:@"设置自动保存 · 遵循系统减少动态效果设置"];
    self.saveStatus.font = [NSFont systemFontOfSize:11.5]; self.saveStatus.textColor = NSColor.secondaryLabelColor;
    self.saveStatus.frame = NSMakeRect(26, 18, 460, 18); [root addSubview:self.saveStatus];

    [self selectSettingsTab:0];
}
- (void)triggerInputMirrorPreview:(id)sender {
    if (self.previewInputMirror) self.previewInputMirror();
}
- (void)triggerInputMirrorReset:(id)sender {
    if (self.resetInputMirrorPosition) self.resetInputMirrorPosition();
}
- (void)triggerInputMirrorClearHistory:(id)sender {
    if (self.clearInputMirrorHistory) self.clearInputMirrorHistory();
}
@end
