#import "WaitingForemanCatalog.h"
#import "Mascot.h"
#import <math.h>

NSArray<NSNumber *> *PartnerPlaybackSchedule(NSDictionary *spec) {
    NSArray<NSNumber *> *source = spec[@"schedule"];
    if (!source) return nil;
    BOOL authoredStory = source.count >= 228 && source.count <= 252 &&
        (!spec[@"fps"] || [spec[@"fps"] isEqual:@24] ||
         ([spec[@"fps"] isEqual:@48] && source.count == 240)) &&
        (!spec[@"cyclesPerPair"] || [spec[@"cyclesPerPair"] isEqual:@1]) &&
        [source.firstObject isEqual:@0] && [source.lastObject isEqual:@0];
    NSUInteger firstHold = 0;
    NSMutableArray *playback = [NSMutableArray arrayWithCapacity:source.count];
    for (NSUInteger start = 0; start < source.count;) {
        NSNumber *cell = source[start];
        NSUInteger end = start + 1;
        while (end < source.count && [cell isEqual:source[end]]) end++;
        NSUInteger length = end - start;
        if (start == 0) firstHold = length;
        if (length > 8 || (end == source.count && firstHold + length > 8)) authoredStory = NO;
        NSUInteger hold = length;
        if (length == source.count) hold = MIN(length, 6);
        else if (start == 0 && cell.unsignedIntegerValue == 0) hold = MIN(length, 2);
        else if (end == source.count && cell.unsignedIntegerValue == 0) hold = MIN(length, 6);
        else if (length > 2) hold = MIN(8, 2 + (length - 2) / 3);
        for (NSUInteger tick = 0; tick < hold; tick++) [playback addObject:cell];
        start = end;
    }
    return authoredStory ? source : [playback copy];
}

NSDictionary *ValidatedPartnerClipSpec(id raw, NSString *clip) {
    NSDictionary *legacy = @{@"cols":@16, @"rows":@8, @"fps":@60,
        @"cyclesPerPair":@([clip isEqual:@"motion-foreman-patrol"] ? 4 : 3)};
    if (![raw isKindOfClass:NSDictionary.class]) return legacy;
    for (NSString *key in @[@"cols",@"rows",@"fps",@"cyclesPerPair"])
        if (![raw[key] isKindOfClass:NSNumber.class] || !isfinite([raw[key] doubleValue]) ||
            CFGetTypeID((__bridge CFTypeRef)raw[key]) == CFBooleanGetTypeID() ||
            floor([raw[key] doubleValue]) != [raw[key] doubleValue]) return legacy;
    NSInteger cols=[raw[@"cols"] integerValue], rows=[raw[@"rows"] integerValue];
    NSInteger fps=[raw[@"fps"] integerValue], cycles=[raw[@"cyclesPerPair"] integerValue];
    if (cols<1 || cols>16 || rows<1 || rows>8 || fps<1 || fps>60 || cycles<1 || cycles>4) return legacy;
    id schedule=raw[@"schedule"];
    if (schedule) {
        if (![schedule isKindOfClass:NSArray.class] || ![schedule count] || [schedule count]>1440) return legacy;
        for (id frame in schedule)
            if (![frame isKindOfClass:NSNumber.class] || !isfinite([frame doubleValue]) ||
                CFGetTypeID((__bridge CFTypeRef)frame) == CFBooleanGetTypeID() ||
                floor([frame doubleValue]) != [frame doubleValue] || [frame integerValue]<0 || [frame integerValue]>=cols*rows) return legacy;
        if ([schedule[0] integerValue] != 0) return legacy;
    }
    NSMutableDictionary *spec=[@{@"cols":@(cols),@"rows":@(rows),@"fps":@(fps),@"cyclesPerPair":@(cycles)} mutableCopy];
    if (schedule) spec[@"schedule"]=[schedule copy];
    return [spec copy];
}

NSDictionary *PartnerClipSpec(NSString *clip) {
    static NSDictionary *manifest;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *path=MascotArtworkPath(@"motion-manifest.json");
        NSData *data=path ? [NSData dataWithContentsOfFile:path] : nil;
        id value=data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
        manifest=[value isKindOfClass:NSDictionary.class] ? value : @{};
    });
    return ValidatedPartnerClipSpec(manifest[clip ?: @""],clip);
}

@implementation ForemanShuffleBag {
    NSMutableArray<NSNumber *> *_remaining;
    NSUInteger _count, _previous;
    uint32_t (^_random)(uint32_t);
}
- (instancetype)initWithCount:(NSUInteger)count random:(uint32_t (^)(uint32_t))random {
    if ((self = [super init])) {
        NSParameterAssert(count > 0 && count <= UINT32_MAX);
        _count = count;
        _previous = NSNotFound;
        _remaining = [NSMutableArray arrayWithCapacity:count];
        _random = random ?: ^uint32_t(uint32_t limit) { return arc4random_uniform(limit); };
    }
    return self;
}
- (NSUInteger)nextIndex {
    if (!_remaining.count) {
        for (NSUInteger i = 0; i < _count; i++) [_remaining addObject:@(i)];
        for (NSUInteger n = _count; n > 1; n--)
            [_remaining exchangeObjectAtIndex:n-1 withObjectAtIndex:_random((uint32_t)n)];
        if (_count > 1 && _remaining.lastObject.unsignedIntegerValue == _previous)
            [_remaining exchangeObjectAtIndex:_count-1 withObjectAtIndex:_random((uint32_t)_count-1)];
    }
    _previous = _remaining.lastObject.unsignedIntegerValue;
    [_remaining removeLastObject];
    return _previous;
}
@end

static NSArray *WaitingLines(void) {
    static NSArray *messages;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        messages = @[
            @[@"安全帽戴正了，这一锤等你来敲。", @"开工前请你看一眼，这一锤往哪敲？"],
            @"图纸我摊开了，你来指指往哪挖。",
            @[@"猫爪印只能算旁听，还缺你的意见。", @"我在旁听席就位了，这票还得你来投。"],
            @"我把问号扶稳了，轮到你来点名。",
            @[@"工地来了道选择题，我先把爪收好。", @"这道选择题有点意思，轮到你出手。"],
            @[@"帽檐都敲出节奏了，来看看这单？", @"我已敲过三下桌沿，来看看这单？"],
            @[@"鱼干可以对半分，这个决定得你来。", @"点心可以对半分，主意还得你拿。"],
            @"施工队在路口，导航想听你的。",
            @[@"我数过三遍胡须，还是等你拍板。", @"我连表都对过三遍了，就等你的意见。"],
            @"小旗举得笔直，就等你指个方向。",
            @"卷尺拉到了底，也量不出你的主意。",
            @"工牌刷过了，这道题得刷你的脸熟。",
            @[@"清单翻到这一页，猫爪自动刹车。", @"清单翻到这一页，铅笔突然刹车了。"],
            @[@"猫砂能自己埋，方案得请你来挑。", @"咖啡可以续杯，这一步想听听你的。"],
            @"对讲机试音完毕，轮到指挥席发言。",
            @"我蹲在问号旁边，给你占了个座。",
            @"扳手都排好队了，队头有个问题。",
            @[@"这张图纸有岔路，猫爪投票弃权。", @"路口有两块指示牌，你想跟哪一块？"],
            @"小推车已靠边，等你看看装哪箱。",
            @[@"确认单压在爪下，风吹不走，放心。", @"我把确认单按住了，等你来画个勾。"],
            @"板凳搬到前排了，请总指挥开麦。",
            @[@"今天的猫步，停在一个选择题前。", @"今天的步数，停在一道选择题前。"],
            @[@"工头喵递上铅笔，答案留给你写。", @"给你递支铅笔，答案留给你写。"],
            @"这道工序很讲究，得你说了算。",
            @"我能看懂脚印，看不懂你的心思。",
            @"茶泡好了，这个问号也泡开了。",
            @"进度条伸了个懒腰，等你接一棒。",
            @[@"猫爪悬在半空，等你示意再落地。", @"我把手悬在按钮上，先听听你的。"],
            @"步骤排成一列，头一个想跟你聊聊。",
            @"问号举手半天了，我帮它喊个到。",
            @"我把耳朵调成了接收指令模式。",
            @[@"猫掌盖章容易，替你拿主意可难。", @"印章可以随时盖，主意还得你来拿。"],
            @"工具箱里啥都有，唯独没装你的答案。",
            @"这段轨道铺到岔口，请你扳个道岔。",
            @"施工日志差一行，你说我来记。",
            @"水泥还没搅，正好听听你的想法。",
            @[@"给我一条路线，剩下的交给猫步。", @"我把草稿摊平了，这一格请你填。"],
            @"我把唢呐收好了，轻声问句怎么走。",
            @[@"桌上有份待办，猫已经替你暖好了。", @"零食收好了，专心等你讲下一步。"],
            @[@"问号不是猫尾巴，得你来捋一捋。", @"我认得去茶水间的路，这道岔口呢？"],
            @"巡场一圈回来了，那道题还在原位。",
            @[@"这页不能用肉垫翻，得你过目。", @"指北针已经备好，下一站你说了算。"],
            @"我拿标准尺比过了，还差一个决定。",
            @"路牌有两个箭头，你想往哪边走？",
            @"小铃只响一声，把话筒递给你。",
            @"油漆还没开桶，先请你选个颜色。",
            @[@"猫眼已对焦，请把主意放到画面里。", @"今天的举手名额，先给这道问题。"],
            @"我把会议缩成了一句话，你怎么看？",
            @"这单走到检票口，请你看一眼票根。",
            @"工头会踩梅花印，不会替你选路线。",
            @"起重机钩住个问号，往哪儿放呀？",
            @"小本子翻好了，空白处留给你。",
            @"我把草稿捋平了，方便你挑挑刺。",
            @[@"猫尾巴可以指北，这一步你指挥。", @"进度仪表亮了一格，等你点个头。"],
            @"待办站在斑马线，等你亮个灯。",
            @"这锅主意还缺盐，请你尝一口。",
            @"我先扶好梯子，你来挑上哪一级。",
            @"图钉钉好四个角，中间留给你圈。",
            @"工地广播换班啦，现在请你播报。",
            @"这道题想找主人，我认得你的脚步。",
            @[@"我的胡须雷达，扫到一项待确认。", @"我把最后这票留好了，请你入场。"],
            @"铅笔削得刚刚好，来勾一个选项。",
            @"自动驾驶到站啦，接下来请你选站台。",
            @"暂停键被问号坐住了，来瞧瞧？",
            @"排班表留了个位，职位叫拿主意。",
            @[@"这边有人举爪提问，点名想听你的。", @"我把桌面腾出来了，欢迎你的答案。"],
            @"验收笔已交接，你来看看合不合意。",
            @"我守着这扇门，钥匙是你的一句话。",
            @[@"工程猫有九条命，这道题只有你能定。", @"胶带卷走两圈了，这单还在等裁判。"],
            @[@"键盘没被猫占，放心进来拿主意。", @"今天我当跑腿的，你来担任导航。"],
            @"任务拐了个弯，等你画下一段线。",
            @"我扶住路标了，箭头交给你写。",
            @"窗边的麻雀下班了，问号还在值班。",
            @[@"猫爪刚洗干净，专程来递确认单。", @"这是个需签收的问号，请当面拆封。"],
            @"这项待办没迷路，它在等领队。",
            @"盒盖先别封，你还有机会挑一挑。",
            @"我能盯紧激光点，也能替你守住这单。",
            @[@"工头喵敲了敲帽檐，请你过个目。", @"你挑一条路，我已经系好鞋带。"],
            @[@"这张选票没沾猫毛，交到你手上。", @"我能盯住秒针，也能替你守好这单。"],
            @"问号排好队，今天按你的顺序来。",
            @"我把放大镜擦亮了，请你看看细节。",
            @[@"猫猫快递到了，签收的是一道题。", @"我敲了敲便签，提醒你来过个目。"],
            @"我已就位当副手，主意还请你出。",
            @"这班车停得稳，你定方向我发车。",
            @"卷宗翻到折角处，这一页请你看。",
            @[@"猫咪会抓线团，最后的线头给你。", @"这张选票刚出炉，现在交到你手上。"],
            @"我把候选项摆齐了，哪位先上场？",
            @"小鼓敲到休止符，下一拍听你的。",
            @"给你留了把椅子，坐下看看这单。",
            @"进度停在十字路口，等你给个手势。",
            @[@"猫没偷按回车，决定权还在你手里。", @"有一份小快递，拆开正好是道题。"],
            @[@"确认单有点轻，我用肉垫压着呢。", @"线团绕到最后，还剩你手上这头。"],
            @"这页有个小问号，正在向你招手。",
            @"我把便签贴正了，歪的是我的脑袋。",
            @"老规矩，你挑路线，我负责跑腿。",
            @[@"小鱼干先放一边，来瞄一眼这个问题。", @"回车键还好好的，决定权在你手里。"],
            @[@"工头喵递来粉笔，请你画条起跑线。", @"文件夹已经夹好，风吹不走你的单。"],
            @"我连点头都练好了，等你先开个口。",
            @[@"计划书摊在桌上，猫只占了一个角。", @"点心留到茶歇，先来看看这个问题。"],
            @"我把下一步圈出来了，你来定夺。",
        ];
    });
    return messages;
}

NSDictionary<NSString *, NSArray<NSString *> *> *PartnerMotionCatalog(void) {
    static NSDictionary *clips;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        clips = @{
            @"foreman": @[@"patrol", @"bell", @"paper"],
            @"inspector": @[@"glasses", @"review"], @"fisher": @[@"hug", @"nudge"],
            @"electric": @[@"sprint", @"listen"], @"fortune": @[@"beckon", @"coin"],
            @"cosmic": @[@"float", @"inspect"],
            @"avatar_thumbsup": @[@"stamp", @"trophy"], @"avatar_sunny": @[@"pompom", @"podium"],
            @"avatar_aloha": @[@"flamingo", @"chair"], @"avatar_bear": @[@"net", @"returnkey"],
            @"avatar_polo": @[@"slalom", @"paddle"], @"avatar_knitboy": @[@"parcels", @"scarf"],
            @"avatar_foldcat": @[@"yarn", @"stretch"],
        };
    });
    return clips;
}

NSArray<NSString *> *PartnerWaitingMessages(NSString *mascotID) {
    static NSArray *foreman, *partners;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray *catLines = [NSMutableArray array], *sharedLines = [NSMutableArray array];
        for (id entry in WaitingLines()) {
            BOOL alternate = [entry isKindOfClass:NSArray.class];
            [catLines addObject:alternate ? [entry firstObject] : entry];
            [sharedLines addObject:alternate ? [entry lastObject] : entry];
        }
        foreman = [catLines copy];
        partners = [sharedLines copy];
    });
    return [mascotID isEqual:@"foreman"] ? foreman : partners;
}

NSArray<NSString *> *ForemanWaitingMessages(void) {
    return PartnerWaitingMessages(@"foreman");
}
