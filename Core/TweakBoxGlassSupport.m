// TweakBoxGlassSupport.m — 液态玻璃基础层、导航外观与玻璃弹窗实现。
#import "TweakBoxGlassSupport.h"
#import <objc/runtime.h>
#import "TweakBoxTaskSupport.h"

CGFloat const TweakBoxGlassSeparatorLeadingInset = 70;

UIColor *TweakBoxGlassCardTintColor(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return [UIColor colorWithRed:0.55
                               green:0.60
                                blue:0.55
                               alpha:traits.userInterfaceStyle == UIUserInterfaceStyleDark ? 0.14 : 0.12];
    }];
}

UIColor *TweakBoxGlassBorderColor(void) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return [UIColor.whiteColor
            colorWithAlphaComponent:traits.userInterfaceStyle == UIUserInterfaceStyleDark ? 0.18 : 0.60];
    }];
}

UIUserInterfaceStyle TweakBoxGlassPreferredInterfaceStyle(void) {
    NSString *theme = [NSUserDefaults.standardUserDefaults stringForKey:@"TweakBoxAppearance"];
    return [theme isEqual:@"dark"]    ? UIUserInterfaceStyleDark
           : [theme isEqual:@"light"] ? UIUserInterfaceStyleLight
                                      : UIUserInterfaceStyleUnspecified;
}

void TweakBoxGlassApplyAppearancePreference(UIViewController *controller) {
    controller.overrideUserInterfaceStyle = TweakBoxGlassPreferredInterfaceStyle();
}

#pragma mark - 页面渐变底

/// 页面渐变底：暖米（深色深灰绿）底色上叠两层线性渐变光晕——
/// 左上暖沙到右下灰绿的对角层，加自上而下渐强的灰绿层，
/// 与 SwiftUI 背景同一套数值，深浅切换时按 trait 重新取色。
@interface TweakBoxGlassBackgroundView : UIView
@property (nonatomic, strong) CAGradientLayer *diagonal;
@property (nonatomic, strong) CAGradientLayer *vertical;
@end

@implementation TweakBoxGlassBackgroundView
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.diagonal = [CAGradientLayer layer];
        self.diagonal.startPoint = CGPointMake(0, 0);
        self.diagonal.endPoint = CGPointMake(1, 1);
        self.diagonal.locations = @[ @0, @0.5, @1 ];
        [self.layer addSublayer:self.diagonal];
        self.vertical = [CAGradientLayer layer];
        self.vertical.startPoint = CGPointMake(0.5, 0);
        self.vertical.endPoint = CGPointMake(0.5, 1);
        [self.layer addSublayer:self.vertical];
        [self refreshColors];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.diagonal.frame = self.bounds;
    self.vertical.frame = self.bounds;
    [CATransaction commit];
}
- (void)refreshColors {
    BOOL dark = self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    self.backgroundColor = dark ? [UIColor colorWithRed:0.09 green:0.10 blue:0.09 alpha:1]
                                : [UIColor colorWithRed:0.96 green:0.94 blue:0.91 alpha:1];
    NSArray<UIColor *> *diagonal = dark
        ? @[ [UIColor colorWithRed:0.45 green:0.40 blue:0.32 alpha:0.16], UIColor.clearColor,
             [UIColor colorWithRed:0.35 green:0.42 blue:0.35 alpha:0.18] ]
        : @[ [UIColor colorWithRed:0.93 green:0.87 blue:0.79 alpha:0.55], UIColor.clearColor,
             [UIColor colorWithRed:0.78 green:0.84 blue:0.76 alpha:0.55] ];
    NSArray<UIColor *> *vertical = @[
        UIColor.clearColor,
        [UIColor colorWithRed:0.62 green:0.68 blue:0.60 alpha:dark ? 0.10 : 0.16]
    ];
    NSMutableArray *diagonalCG = [NSMutableArray new];
    for (UIColor *color in diagonal)
        [diagonalCG addObject:(id)color.CGColor];
    self.diagonal.colors = diagonalCG;
    NSMutableArray *verticalCG = [NSMutableArray new];
    for (UIColor *color in vertical)
        [verticalCG addObject:(id)color.CGColor];
    self.vertical.colors = verticalCG;
}
- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    [super traitCollectionDidChange:previous];
    [self refreshColors];
}
@end

UIView *TweakBoxGlassPageBackgroundView(void) {
    TweakBoxGlassBackgroundView *view = [TweakBoxGlassBackgroundView new];
    view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    view.userInteractionEnabled = NO;
    return view;
}

void TweakBoxGlassInstallPageBackground(UIView *view) {
    UIView *background = TweakBoxGlassPageBackgroundView();
    background.frame = view.bounds;
    [view insertSubview:background atIndex:0];
}

#pragma mark - 毛玻璃面与卡片

/// 毛玻璃面：ultraThinMaterial 加灰绿透色加细白描边，
/// 描边色随深浅外观刷新（图层颜色不吃动态色）。
@interface TweakBoxGlassSurfaceView : UIVisualEffectView
@property (nonatomic) CGFloat glassRadius;
- (instancetype)initWithRadius:(CGFloat)radius;
@end

@implementation TweakBoxGlassSurfaceView
- (instancetype)initWithRadius:(CGFloat)radius {
    self = [super initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterial]];
    if (self) {
        _glassRadius = radius;
        self.contentView.backgroundColor = TweakBoxGlassCardTintColor();
        [self refreshBorder];
    }
    return self;
}
- (void)refreshBorder {
    self.layer.cornerRadius = self.glassRadius;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    self.layer.masksToBounds = YES;
    self.layer.borderWidth = 0.8;
    self.layer.borderColor =
        [TweakBoxGlassBorderColor() resolvedColorWithTraitCollection:self.traitCollection].CGColor;
}
- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    [super traitCollectionDidChange:previous];
    [self refreshBorder];
}
@end

UIVisualEffectView *TweakBoxGlassBlurView(CGFloat radius) {
    return [[TweakBoxGlassSurfaceView alloc] initWithRadius:radius];
}

/// 玻璃卡容器：投影在容器层、裁剪在毛玻璃面层，两者分离，
/// 圆角投影完整露出；内容加在容器上、位于毛玻璃面之上。
@interface TweakBoxGlassCardContainerView : UIView
@property (nonatomic, strong) TweakBoxGlassSurfaceView *surface;
@property (nonatomic) CGFloat glassRadius;
@property (nonatomic) BOOL customShadow;
@property (nonatomic) CGFloat shadowOpacityValue;
@property (nonatomic) CGFloat shadowRadiusValue;
@property (nonatomic) CGFloat shadowYOffsetValue;
- (instancetype)initWithRadius:(CGFloat)radius;
- (void)refreshShadow;
@end

@implementation TweakBoxGlassCardContainerView
- (instancetype)initWithRadius:(CGFloat)radius {
    if ((self = [super initWithFrame:CGRectZero])) {
        _glassRadius = radius;
        _surface = [[TweakBoxGlassSurfaceView alloc] initWithRadius:radius];
        _surface.translatesAutoresizingMaskIntoConstraints = NO;
        _surface.userInteractionEnabled = NO;
        [self addSubview:_surface];
        [NSLayoutConstraint activateConstraints:@[
            [_surface.topAnchor constraintEqualToAnchor:self.topAnchor],
            [_surface.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
            [_surface.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
            [_surface.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        ]];
        self.layer.shadowColor = UIColor.blackColor.CGColor;
        [self refreshShadow];
    }
    return self;
}
- (void)refreshShadow {
    BOOL dark = self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    self.layer.shadowOpacity = self.customShadow ? (float)self.shadowOpacityValue : (dark ? 0.30f : 0.10f);
    self.layer.shadowRadius = self.customShadow ? self.shadowRadiusValue : 14;
    self.layer.shadowOffset = CGSizeMake(0, self.customShadow ? self.shadowYOffsetValue : 5);
}
- (void)layoutSubviews {
    [super layoutSubviews];
    self.layer.shadowPath =
        [UIBezierPath bezierPathWithRoundedRect:self.bounds cornerRadius:self.glassRadius].CGPath;
}
- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    [super traitCollectionDidChange:previous];
    [self refreshShadow];
}
@end

UIView *TweakBoxGlassCardView(CGFloat radius) {
    return [[TweakBoxGlassCardContainerView alloc] initWithRadius:radius];
}

void TweakBoxGlassSetCardShadow(UIView *card, CGFloat opacity, CGFloat radius, CGFloat yOffset) {
    if (![card isKindOfClass:TweakBoxGlassCardContainerView.class])
        return;
    TweakBoxGlassCardContainerView *container = (TweakBoxGlassCardContainerView *)card;
    container.customShadow = YES;
    container.shadowOpacityValue = opacity;
    container.shadowRadiusValue = radius;
    container.shadowYOffsetValue = yOffset;
    [container refreshShadow];
}

UIView *TweakBoxGlassEmptyBackgroundView(NSString *text, NSString *symbol) {
    UIView *background = TweakBoxGlassPageBackgroundView();
    UIView *card = TweakBoxGlassCardView(24);
    card.translatesAutoresizingMaskIntoConstraints = NO;
    [background addSubview:card];
    UIImageView *icon = [[UIImageView alloc]
        initWithImage:[UIImage systemImageNamed:symbol ?: @"tray"
                              withConfiguration:[UIImageSymbolConfiguration
                                                    configurationWithPointSize:30
                                                                        weight:UIImageSymbolWeightRegular]]];
    icon.tintColor = [UIColor.secondaryLabelColor colorWithAlphaComponent:0.75];
    icon.contentMode = UIViewContentModeScaleAspectFit;
    UILabel *label = [UILabel new];
    label.text = text;
    label.numberOfLines = 0;
    label.textAlignment = NSTextAlignmentCenter;
    label.textColor = UIColor.secondaryLabelColor;
    label.font = [UIFont systemFontOfSize:15];
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[ icon, label ]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.alignment = UIStackViewAlignmentCenter;
    stack.spacing = 8;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:stack];
    NSLayoutConstraint *width = [card.widthAnchor constraintLessThanOrEqualToConstant:560];
    NSLayoutConstraint *preferredWidth =
        [card.widthAnchor constraintEqualToAnchor:background.widthAnchor constant:-32];
    preferredWidth.priority = UILayoutPriorityDefaultHigh;
    // 左右边距降一档优先级：空状态在表格零尺寸时先赋值，
    // required 约束不可满足会被系统永久移除、卡片长期偏位。
    NSLayoutConstraint *leading =
        [card.leadingAnchor constraintGreaterThanOrEqualToAnchor:background.leadingAnchor constant:16];
    leading.priority = UILayoutPriorityRequired - 1;
    NSLayoutConstraint *trailing =
        [card.trailingAnchor constraintLessThanOrEqualToAnchor:background.trailingAnchor constant:-16];
    trailing.priority = UILayoutPriorityRequired - 1;
    [NSLayoutConstraint activateConstraints:@[
        [card.centerXAnchor constraintEqualToAnchor:background.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:background.centerYAnchor],
        leading, trailing,
        width, preferredWidth,
        [stack.topAnchor constraintEqualToAnchor:card.topAnchor constant:20],
        [stack.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],
        [stack.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16],
        [stack.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-20],
    ]];
    return background;
}

UIView *TweakBoxGlassSpinnerView(void) {
    UIView *card = TweakBoxGlassCardView(18);
    card.translatesAutoresizingMaskIntoConstraints = NO;
    UIActivityIndicatorView *spinner =
        [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    spinner.color = TweakBoxAccentColor();
    [spinner startAnimating];
    spinner.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:spinner];
    [NSLayoutConstraint activateConstraints:@[
        [card.widthAnchor constraintEqualToConstant:36],
        [card.heightAnchor constraintEqualToConstant:36],
        [spinner.centerXAnchor constraintEqualToAnchor:card.centerXAnchor],
        [spinner.centerYAnchor constraintEqualToAnchor:card.centerYAnchor],
    ]];
    return card;
}

UIView *TweakBoxGlassBarTitleView(NSString *title) {
    UIView *card = TweakBoxGlassCardView(18);
    card.translatesAutoresizingMaskIntoConstraints = NO;
    UILabel *label = [UILabel new];
    label.text = title;
    label.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    label.textColor = UIColor.labelColor;
    label.textAlignment = NSTextAlignmentCenter;
    label.lineBreakMode = NSLineBreakByTruncatingMiddle;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:label];
    // 宽度按文字实测加左右内边距、上限 190 写死：只给上限时
    // titleView 会被系统撑满左右按钮之间的空位，胶囊忽大忽小。
    CGFloat measured = ceil([title sizeWithAttributes:
        @{NSFontAttributeName: label.font}].width);
    [NSLayoutConstraint activateConstraints:@[
        [card.heightAnchor constraintEqualToConstant:36],
        [card.widthAnchor constraintEqualToConstant:MIN(190, measured + 36)],
        [label.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:18],
        [label.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-18],
        [label.centerYAnchor constraintEqualToAnchor:card.centerYAnchor],
    ]];
    return card;
}

#pragma mark - 图标底块

NSString *TweakBoxGlassFilledSymbolName(NSString *symbol) {
    if (!symbol.length || [symbol hasSuffix:@".fill"])
        return symbol;
    NSString *filled = [symbol stringByAppendingString:@".fill"];
    return [UIImage systemImageNamed:filled] ? filled : symbol;
}

UIImage *TweakBoxGlassBadgeImage(NSString *symbol, UIColor *color, UITraitCollection *traits) {
    traits = traits ?: UITraitCollection.currentTraitCollection;
    BOOL dark = traits.userInterfaceStyle == UIUserInterfaceStyleDark;
    UIColor *resolved = [(color ?: UIColor.labelColor) resolvedColorWithTraitCollection:traits];
    static NSCache<NSString *, UIImage *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [NSCache new];
    });
    NSString *key = [NSString stringWithFormat:@"%@|%d|%.0f|%@", symbol ?: @"", dark,
                                               traits.displayScale, resolved];
    UIImage *cached = [cache objectForKey:key];
    if (cached)
        return cached;
    UIImageSymbolConfiguration *configuration =
        [UIImageSymbolConfiguration configurationWithPointSize:19 weight:UIImageSymbolWeightMedium];
    UIImage *glyph = [UIImage systemImageNamed:symbol withConfiguration:configuration]
                         ?: [UIImage systemImageNamed:@"doc.fill" withConfiguration:configuration];
    glyph = [glyph imageWithTintColor:resolved renderingMode:UIImageRenderingModeAlwaysOriginal];
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    format.opaque = NO;
    if (traits.displayScale > 0)
        format.scale = traits.displayScale;
    UIGraphicsImageRenderer *renderer =
        [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(42, 42) format:format];
    UIImage *image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(CGRectMake(0, 0, 42, 42), 0.4, 0.4)
                                                        cornerRadius:12.6];
        [[UIColor.whiteColor colorWithAlphaComponent:dark ? 0.06 : 0.28] setFill];
        [path fill];
        [[TweakBoxGlassCardTintColor() resolvedColorWithTraitCollection:traits] setFill];
        [path fill];
        [[TweakBoxGlassBorderColor() resolvedColorWithTraitCollection:traits] setStroke];
        path.lineWidth = 0.8;
        [path stroke];
        CGSize size = glyph.size;
        [glyph drawInRect:CGRectMake((42 - size.width) / 2, (42 - size.height) / 2, size.width, size.height)];
    }];
    image = [image imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
    [cache setObject:image forKey:key];
    return image;
}

#pragma mark - 顶栏玻璃按钮

/// 顶栏玻璃按钮：毛玻璃胶囊或圆底加单色文字/符号，
/// 按下整体变淡到 0.6、禁用整体变淡到 0.45，
/// 与 SwiftUI 顶栏按钮同一档（pressedOpacity/disabledOpacity）。
@interface TweakBoxGlassBarButton : UIButton
@property (nonatomic, strong) UIVisualEffectView *backdrop;
@end

@implementation TweakBoxGlassBarButton
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.translatesAutoresizingMaskIntoConstraints = NO;
        _backdrop = TweakBoxGlassBlurView(18);
        _backdrop.userInteractionEnabled = NO;
        _backdrop.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:_backdrop];
        [NSLayoutConstraint activateConstraints:@[
            [_backdrop.topAnchor constraintEqualToAnchor:self.topAnchor],
            [_backdrop.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
            [_backdrop.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
            [_backdrop.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
            [self.heightAnchor constraintEqualToConstant:36],
        ]];
        self.layer.shadowColor = UIColor.blackColor.CGColor;
        self.layer.shadowOpacity = 0.10;
        self.layer.shadowRadius = 8;
        self.layer.shadowOffset = CGSizeMake(0, 3);
        self.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    [self sendSubviewToBack:self.backdrop];
    self.layer.shadowPath =
        [UIBezierPath bezierPathWithRoundedRect:self.bounds cornerRadius:18].CGPath;
}
- (CGSize)intrinsicContentSize {
    CGSize size = [super intrinsicContentSize];
    // 文字按钮左右各留 14pt 胶囊内边距，图标按钮由宽度约束定为 36。
    if ([self titleForState:UIControlStateNormal].length)
        size.width += 28;
    size.height = 36;
    return size;
}
- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    [self updateAlpha];
}
- (void)setEnabled:(BOOL)enabled {
    [super setEnabled:enabled];
    [self updateAlpha];
}
/// 整体变淡合并计算：禁用优先于按下，两档与 SwiftUI 一致，
/// 0.12 秒渐变与 SwiftUI 反馈动画同节奏。
- (void)updateAlpha {
    CGFloat alpha = !self.enabled ? 0.45 : self.highlighted ? 0.6 : 1;
    [UIView animateWithDuration:0.12
                          delay:0
                        options:UIViewAnimationOptionBeginFromCurrentState |
                                UIViewAnimationOptionAllowUserInteraction
                     animations:^{ self.alpha = alpha; }
                     completion:nil];
}
@end

UIBarButtonItem *TweakBoxGlassBarTextButtonItem(NSString *title, BOOL prominent,
                                                id target, SEL action) {
    TweakBoxGlassBarButton *button = [TweakBoxGlassBarButton buttonWithType:UIButtonTypeCustom];
    [button setTitle:title forState:UIControlStateNormal];
    [button setTitleColor:prominent ? TweakBoxAccentColor() : UIColor.labelColor
                 forState:UIControlStateNormal];
    [button addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    return [[UIBarButtonItem alloc] initWithCustomView:button];
}

UIBarButtonItem *TweakBoxGlassBarIconButtonItem(NSString *symbol, id target, SEL action) {
    TweakBoxGlassBarButton *button = [TweakBoxGlassBarButton buttonWithType:UIButtonTypeCustom];
    UIImage *image = [UIImage systemImageNamed:symbol
                             withConfiguration:[UIImageSymbolConfiguration
                                                   configurationWithPointSize:16
                                                                       weight:UIImageSymbolWeightSemibold]];
    [button setImage:image forState:UIControlStateNormal];
    button.tintColor = UIColor.labelColor;
    [button.widthAnchor constraintEqualToConstant:36].active = YES;
    [button addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    return [[UIBarButtonItem alloc] initWithCustomView:button];
}

void TweakBoxGlassSetBarButtonEnabled(UIBarButtonItem *item, BOOL enabled) {
    item.enabled = enabled;
    if ([item.customView isKindOfClass:UIControl.class])
        ((UIControl *)item.customView).enabled = enabled;
}

#pragma mark - 列表样式

void TweakBoxGlassStyleTableView(UITableView *tableView) {
    // 全 App 不显示滚动条，横竖都隐藏。
    tableView.showsVerticalScrollIndicator = NO;
    tableView.showsHorizontalScrollIndicator = NO;
    tableView.backgroundColor = UIColor.clearColor;
    tableView.separatorColor = [UIColor.labelColor colorWithAlphaComponent:0.10];
    tableView.separatorInset = UIEdgeInsetsMake(0, TweakBoxGlassSeparatorLeadingInset, 0, 0);
    tableView.tintColor = TweakBoxAccentColor();
}

void TweakBoxGlassStyleCell(UITableViewCell *cell) {
    // 灰绿透色行底透出页面渐变，与玻璃组卡同一色系、白度压低；
    // 分组圆角仍由表格绘制，不用 backgroundView 以免切掉圆角。
    cell.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return [UIColor colorWithRed:0.55
                               green:0.60
                                blue:0.55
                               alpha:traits.userInterfaceStyle == UIUserInterfaceStyleDark ? 0.18 : 0.22];
    }];
    UIView *selected = [UIView new];
    selected.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        // 与悬浮底栏选中胶囊同一档灰底。
        return [UIColor.labelColor
            colorWithAlphaComponent:traits.userInterfaceStyle == UIUserInterfaceStyleDark ? 0.22 : 0.13];
    }];
    cell.selectedBackgroundView = selected;
    cell.separatorInset = UIEdgeInsetsMake(0, TweakBoxGlassSeparatorLeadingInset, 0, 0);
    cell.tintColor = TweakBoxAccentColor();
    cell.textLabel.font = [UIFont systemFontOfSize:15];
    cell.textLabel.textColor = UIColor.labelColor;
    cell.detailTextLabel.font = [UIFont systemFontOfSize:13];
    cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    cell.imageView.tintColor = UIColor.labelColor;
}

UITableViewCell *TweakBoxGlassSubtitleCell(void) {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    TweakBoxGlassStyleCell(cell);
    return cell;
}

void TweakBoxGlassStyleHeaderView(UIView *view) {
    if (![view isKindOfClass:UITableViewHeaderFooterView.class])
        return;
    UITableViewHeaderFooterView *header = (UITableViewHeaderFooterView *)view;
    header.contentView.backgroundColor = UIColor.clearColor;
    header.backgroundView = [UIView new];
    header.textLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    header.textLabel.textColor = [UIColor.labelColor colorWithAlphaComponent:0.72];
}

#pragma mark - 导航栏外观

/// 侧滑返回放行：自绘返回按钮藏掉系统返回后，系统默认关侧滑手势，
/// 这里显式放行；浮层锁导航栏时一并挡住，与锁的开关保持一致。
@interface TweakBoxGlassBackGestureDelegate : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, weak) UINavigationController *navigationController;
@end
@implementation TweakBoxGlassBackGestureDelegate
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    UINavigationController *navigation = self.navigationController;
    return navigation.viewControllers.count > 1 &&
           navigation.navigationBar.isUserInteractionEnabled &&
           !navigation.transitionCoordinator &&
           !navigation.topViewController.presentedViewController;
}
@end

void TweakBoxGlassInstallBackButton(UIViewController *controller) {
    UINavigationItem *item = controller.navigationItem;
    NSMutableArray<UIBarButtonItem *> *items =
        [(item.leftBarButtonItems ?: @[]) mutableCopy];
    UIBarButtonItem *back = nil;
    for (UIBarButtonItem *candidate in items)
        if ([candidate.customView.accessibilityIdentifier
                isEqual:@"TweakBoxGlassBack"])
            back = candidate;
    if (!back) {
        TweakBoxGlassBarButton *button =
            [TweakBoxGlassBarButton buttonWithType:UIButtonTypeCustom];
        UIImage *image = [UIImage systemImageNamed:@"chevron.left"
                                 withConfiguration:[UIImageSymbolConfiguration
                                       configurationWithPointSize:16
                                                           weight:UIImageSymbolWeightSemibold]];
        [button setImage:image forState:UIControlStateNormal];
        button.tintColor = UIColor.labelColor;
        button.accessibilityIdentifier = @"TweakBoxGlassBack";
        button.accessibilityLabel = NSLocalizedString(@"返回", nil);
        button.accessibilityTraits = UIAccessibilityTraitButton;
        [button.widthAnchor constraintEqualToConstant:36].active = YES;
        __weak UIViewController *weakController = controller;
        [button addAction:[UIAction actionWithHandler:^(UIAction *action) {
            [weakController.navigationController popViewControllerAnimated:YES];
        }] forControlEvents:UIControlEventTouchUpInside];
        back = [[UIBarButtonItem alloc] initWithCustomView:button];
    }
    [items removeObject:back];
    [items insertObject:back atIndex:0];
    item.hidesBackButton = YES;
    if (![items isEqual:item.leftBarButtonItems])
        item.leftBarButtonItems = items;
    UINavigationController *navigation = controller.navigationController;
    UIGestureRecognizer *gesture = navigation.interactivePopGestureRecognizer;
    if (gesture && ![gesture.delegate
                        isKindOfClass:TweakBoxGlassBackGestureDelegate.class]) {
        TweakBoxGlassBackGestureDelegate *delegate =
            [TweakBoxGlassBackGestureDelegate new];
        delegate.navigationController = navigation;
        // 手势的 delegate 是弱引用，挂到导航控制器上保活。
        objc_setAssociatedObject(navigation, TweakBoxGlassInstallBackButton, delegate,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        gesture.delegate = delegate;
    }
    gesture.enabled = navigation.navigationBar.isUserInteractionEnabled;
}

/// 导航栏微透：毛玻璃模糊加暖米灰绿极淡透色，与自绘微透顶栏同一档，
/// 无圆角无底部分隔线；系统标题留空，中央走自绘胶囊。
/// 返回走自绘玻璃圆按钮（TweakBoxGlassInstallBackButton），外观不换图。
static UINavigationBarAppearance *TweakBoxGlassBarAppearance(void) {
    UINavigationBarAppearance *bar = [UINavigationBarAppearance new];
    [bar configureWithDefaultBackground];
    bar.backgroundEffect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterial];
    bar.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return traits.userInterfaceStyle == UIUserInterfaceStyleDark
            ? [UIColor colorWithRed:0.35 green:0.40 blue:0.35 alpha:0.12]
            : [UIColor colorWithRed:0.90 green:0.90 blue:0.84 alpha:0.16];
    }];
    bar.shadowColor = UIColor.clearColor;
    return bar;
}

@implementation TweakBoxNavigationController
- (void)applyAppearance {
    self.overrideUserInterfaceStyle = TweakBoxGlassPreferredInterfaceStyle();
    UINavigationBarAppearance *bar = TweakBoxGlassBarAppearance();
    self.navigationBar.standardAppearance = bar;
    self.navigationBar.scrollEdgeAppearance = bar;
    self.navigationBar.compactAppearance = bar;
    self.navigationBar.compactScrollEdgeAppearance = bar;
    self.navigationBar.tintColor = TweakBoxAccentColor();
}
- (void)appearancePreferenceChanged:(NSNotification *)notification {
    [self applyAppearance];
}
- (void)notifyWorkspaceNavigation {
    [[NSNotificationCenter defaultCenter] postNotificationName:@"com.tweakbox.workspaceNavigationChanged" object:self];
    id<UIViewControllerTransitionCoordinator> transition = self.transitionCoordinator;
    if (transition)
        [transition animateAlongsideTransition:nil
                                    completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
                                        [[NSNotificationCenter defaultCenter]
                                            postNotificationName:@"com.tweakbox.workspaceNavigationChanged"
                                                          object:self];
                                    }];
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self notifyWorkspaceNavigation];
}
- (UIViewController *)popViewControllerAnimated:(BOOL)animated {
    UIViewController *v = [super popViewControllerAnimated:animated];
    [self notifyWorkspaceNavigation];
    return v;
}
- (NSArray *)popToRootViewControllerAnimated:(BOOL)animated {
    NSArray *v = [super popToRootViewControllerAnimated:animated];
    [self notifyWorkspaceNavigation];
    return v;
}
- (NSArray *)popToViewController:(UIViewController *)controller animated:(BOOL)animated {
    NSArray *v = [super popToViewController:controller animated:animated];
    [self notifyWorkspaceNavigation];
    return v;
}
- (void)setViewControllers:(NSArray<UIViewController *> *)controllers animated:(BOOL)animated {
    for (UIViewController *v in controllers)
        if (self.tabBarController)
            v.hidesBottomBarWhenPushed = NO;
    [super setViewControllers:controllers animated:animated];
    [self notifyWorkspaceNavigation];
}
- (void)viewDidLoad {
    [super viewDidLoad];
    [self applyAppearance];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(appearancePreferenceChanged:)
                                                 name:NSUserDefaultsDidChangeNotification
                                               object:nil];
}
@end

#pragma mark - 玻璃弹窗

/// 自绘玻璃弹窗控制器：淡遮罩点外关闭，居中大圆角毛玻璃卡，
/// 确认弹窗按钮并排，确认按钮炭黑底。
@interface TweakBoxGlassPresenter (Queue)
+ (void)dialogDismissed;
@end

@interface TweakBoxGlassDialogController : UIViewController <UIGestureRecognizerDelegate, UITextFieldDelegate>
@property (nonatomic, copy) NSString *dialogTitle;
@property (nonatomic, copy) NSString *dialogMessage;
@property (nonatomic, copy) NSString *placeholder;
@property (nonatomic) BOOL secure;
@property (nonatomic) BOOL textMode;
@property (nonatomic, copy) NSString *confirmTitle;
@property (nonatomic, copy) void (^cancelHandler)(void);
@property (nonatomic, copy) void (^confirmHandler)(NSString *text);
@property (nonatomic, strong) UITextField *textField;
@property (nonatomic, strong) UIView *card;
@property (nonatomic, strong) NSLayoutConstraint *centerY;
@property (nonatomic, strong) id keyboardObserver;
@end

@implementation TweakBoxGlassDialogController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:0.22];
    UITapGestureRecognizer *tap =
        [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(cancelTapped)];
    tap.delegate = self;
    [self.view addGestureRecognizer:tap];

    UIView *card = TweakBoxGlassCardView(24);
    TweakBoxGlassSetCardShadow(card, 0.18, 28, 10);
    card.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:card];
    self.card = card;
    // 点卡内不关闭由根手势的 delegate 按触摸视图过滤。

    UIStackView *stack = [UIStackView new];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 12;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:stack];

    if (self.dialogTitle.length) {
        UILabel *title = [UILabel new];
        title.text = self.dialogTitle;
        title.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
        title.textColor = UIColor.labelColor;
        title.textAlignment = NSTextAlignmentCenter;
        title.numberOfLines = 0;
        [stack addArrangedSubview:title];
    }
    if (self.dialogMessage.length) {
        // 消息居中，长错误信息限高滚动，按钮不被顶出屏幕。
        UILabel *message = [UILabel new];
        message.text = self.dialogMessage;
        message.font = [UIFont systemFontOfSize:13];
        message.textColor = UIColor.secondaryLabelColor;
        message.textAlignment = NSTextAlignmentCenter;
        message.numberOfLines = 0;
        message.translatesAutoresizingMaskIntoConstraints = NO;
        UIScrollView *scroll = [UIScrollView new];
        scroll.showsVerticalScrollIndicator = NO;
        scroll.showsHorizontalScrollIndicator = NO;
        scroll.translatesAutoresizingMaskIntoConstraints = NO;
        [scroll addSubview:message];
        [NSLayoutConstraint activateConstraints:@[
            [message.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor],
            [message.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor],
            [message.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor],
            [message.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor],
            [message.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor],
            [scroll.heightAnchor constraintLessThanOrEqualToConstant:220],
        ]];
        NSLayoutConstraint *fitHeight =
            [scroll.heightAnchor constraintEqualToAnchor:message.heightAnchor];
        fitHeight.priority = UILayoutPriorityDefaultHigh;
        fitHeight.active = YES;
        [stack addArrangedSubview:scroll];
    }

    if (self.textMode) {
        // 输入框毛玻璃底：灰绿透色加细白描边，圆角 14。
        UIView *fieldBox = [UIView new];
        fieldBox.translatesAutoresizingMaskIntoConstraints = NO;
        UIVisualEffectView *fieldGlass = TweakBoxGlassBlurView(14);
        fieldGlass.translatesAutoresizingMaskIntoConstraints = NO;
        [fieldBox addSubview:fieldGlass];
        UITextField *field = [UITextField new];
        field.placeholder = self.placeholder;
        field.secureTextEntry = self.secure;
        // 键盘回车键「完成」直接确认，与 SwiftUI 弹窗一致。
        field.returnKeyType = UIReturnKeyDone;
        field.delegate = self;
        field.font = [UIFont systemFontOfSize:15];
        field.textColor = UIColor.labelColor;
        field.tintColor = TweakBoxAccentColor();
        field.backgroundColor = UIColor.clearColor;
        field.borderStyle = UITextBorderStyleNone;
        field.translatesAutoresizingMaskIntoConstraints = NO;
        [fieldBox addSubview:field];
        [NSLayoutConstraint activateConstraints:@[
            [fieldBox.heightAnchor constraintEqualToConstant:44],
            [fieldGlass.topAnchor constraintEqualToAnchor:fieldBox.topAnchor],
            [fieldGlass.leadingAnchor constraintEqualToAnchor:fieldBox.leadingAnchor],
            [fieldGlass.trailingAnchor constraintEqualToAnchor:fieldBox.trailingAnchor],
            [fieldGlass.bottomAnchor constraintEqualToAnchor:fieldBox.bottomAnchor],
            [field.leadingAnchor constraintEqualToAnchor:fieldBox.leadingAnchor constant:12],
            [field.trailingAnchor constraintEqualToAnchor:fieldBox.trailingAnchor constant:-12],
            [field.centerYAnchor constraintEqualToAnchor:fieldBox.centerYAnchor],
        ]];
        self.textField = field;
        [stack addArrangedSubview:fieldBox];
    }

    UIStackView *buttons = [UIStackView new];
    buttons.axis = UILayoutConstraintAxisHorizontal;
    buttons.spacing = 12;
    buttons.distribution = UIStackViewDistributionFillEqually;
    if (self.cancelHandler) {
        UIButton *cancel = [self dialogButton:NSLocalizedString(@"取消", nil)
                                   background:[UIColor.labelColor colorWithAlphaComponent:0.08]
                          highlightedBackground:[UIColor.labelColor colorWithAlphaComponent:0.16]
                                        color:UIColor.labelColor
                                       weight:UIFontWeightMedium
                                     selector:@selector(cancelTapped)];
        [buttons addArrangedSubview:cancel];
    }
    UIButton *confirm = [self dialogButton:self.confirmTitle ?: NSLocalizedString(@"好", nil)
                                background:TweakBoxAccentColor()
                       highlightedBackground:[TweakBoxAccentColor() colorWithAlphaComponent:0.85]
                                     color:TweakBoxOnAccentColor()
                                    weight:UIFontWeightSemibold
                                  selector:@selector(confirmTapped)];
    [buttons addArrangedSubview:confirm];
    [stack addArrangedSubview:buttons];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    NSLayoutConstraint *preferredWidth = [card.widthAnchor constraintEqualToConstant:340];
    preferredWidth.priority = UILayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[
        [card.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [card.widthAnchor constraintLessThanOrEqualToConstant:340],
        preferredWidth,
        [card.leadingAnchor constraintGreaterThanOrEqualToAnchor:safe.leadingAnchor constant:28],
        [card.trailingAnchor constraintLessThanOrEqualToAnchor:safe.trailingAnchor constant:-28],
        [stack.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:20],
        [stack.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-20],
        [stack.topAnchor constraintEqualToAnchor:card.topAnchor constant:20],
        [stack.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-20],
        [card.heightAnchor constraintLessThanOrEqualToAnchor:safe.heightAnchor multiplier:0.82],
    ]];
    self.centerY = [card.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor];
    self.centerY.active = YES;
    // 键盘弹起时卡片上移避让，确认按钮不被键盘盖住。
    __weak typeof(self) weakSelf = self;
    self.keyboardObserver = [NSNotificationCenter.defaultCenter
        addObserverForName:UIKeyboardWillChangeFrameNotification
                    object:nil
                     queue:NSOperationQueue.mainQueue
                usingBlock:^(NSNotification *note) {
                    CGRect frame = [note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
                    CGFloat overlap = MAX(0, weakSelf.view.bounds.size.height - frame.origin.y);
                    weakSelf.centerY.constant = -overlap / 2;
                    [UIView animateWithDuration:0.25 animations:^{
                        [weakSelf.view layoutIfNeeded];
                    }];
                }];
    // 入场初态与 SwiftUI 弹窗一致：微缩放；
    // 减弱动态效果开启时不做位移，只保留系统淡入淡出。
    if (!UIAccessibilityIsReduceMotionEnabled())
        card.transform = CGAffineTransformMakeScale(0.96, 0.96);
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // 与 SwiftUI 玻璃弹簧同一参数（response 0.34、damping 0.88）。
    [UIView animateWithDuration:0.34
                          delay:0
         usingSpringWithDamping:0.88
          initialSpringVelocity:0
                        options:UIViewAnimationOptionCurveEaseOut
                     animations:^{
                         self.card.transform = CGAffineTransformIdentity;
                     }
                     completion:nil];
}

- (UIButton *)dialogButton:(NSString *)title
                background:(UIColor *)background
     highlightedBackground:(UIColor *)highlightedBackground
                     color:(UIColor *)color
                    weight:(UIFontWeight)weight
                  selector:(SEL)selector {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    UIButtonConfiguration *configuration = [UIButtonConfiguration filledButtonConfiguration];
    configuration.baseBackgroundColor = background;
    configuration.baseForegroundColor = color;
    configuration.background.cornerRadius = 18;
    configuration.cornerStyle = UIButtonConfigurationCornerStyleFixed;
    configuration.contentInsets = NSDirectionalEdgeInsetsMake(0, 12, 0, 12);
    configuration.title = title;
    configuration.titleTextAttributesTransformer =
        ^NSDictionary<NSAttributedStringKey, id> *(NSDictionary<NSAttributedStringKey, id> *attributes) {
            NSMutableDictionary *result = [attributes mutableCopy];
            result[NSFontAttributeName] = [UIFont systemFontOfSize:15 weight:weight];
            return result;
        };
    button.configuration = configuration;
    // 按下时底色加深，与 SwiftUI 弹窗按钮的按压反馈一致。
    button.configurationUpdateHandler = ^(UIButton *sender) {
        UIButtonConfiguration *updated = sender.configuration;
        updated.baseBackgroundColor = sender.highlighted ? highlightedBackground : background;
        sender.configuration = updated;
    };
    [button addTarget:self action:selector forControlEvents:UIControlEventTouchUpInside];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [button.heightAnchor constraintEqualToConstant:44].active = YES;
    return button;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (self.textMode)
        [self.textField becomeFirstResponder];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
       shouldReceiveTouch:(UITouch *)touch {
    return touch.view == self.view;
}
- (void)dealloc {
    if (self.keyboardObserver)
        [NSNotificationCenter.defaultCenter removeObserver:self.keyboardObserver];
}
- (void)cancelTapped {
    void (^cancel)(void) = self.cancelHandler;
    [self dismissViewControllerAnimated:YES completion:^{
        [TweakBoxGlassPresenter dialogDismissed];
        if (cancel)
            cancel();
    }];
}
- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [self confirmTapped];
    return YES;
}

- (void)confirmTapped {
    void (^confirm)(NSString *) = self.confirmHandler;
    NSString *text = self.textField.text ?: @"";
    [self dismissViewControllerAnimated:YES completion:^{
        [TweakBoxGlassPresenter dialogDismissed];
        if (confirm)
            confirm(text);
    }];
}
@end

#pragma mark - 弹窗呈现

@implementation TweakBoxGlassPresenter

/// 同一时刻只呈现一个玻璃弹窗：连点或异步回调叠加时排队，
/// 不叠多层、不重复执行确认动作。
static BOOL TweakBoxGlassPresenting;
static NSMutableArray<void (^)(void)> *TweakBoxGlassQueue;

+ (void)dialogDismissed {
    TweakBoxGlassPresenting = NO;
    if (!TweakBoxGlassQueue.count)
        return;
    void (^next)(void) = TweakBoxGlassQueue.firstObject;
    [TweakBoxGlassQueue removeObjectAtIndex:0];
    next();
}

+ (void)present:(TweakBoxGlassDialogController *)dialog from:(UIViewController *)host {
    [self present:dialog from:host attempts:0];
}

+ (void)present:(TweakBoxGlassDialogController *)dialog
           from:(UIViewController *)host
       attempts:(NSInteger)attempts {
    if (!host) {
        if (dialog.cancelHandler)
            dialog.cancelHandler();
        return;
    }
    if (TweakBoxGlassPresenting) {
        if (!TweakBoxGlassQueue)
            TweakBoxGlassQueue = [NSMutableArray new];
        __weak UIViewController *weakHost = host;
        [TweakBoxGlassQueue addObject:^{
            [self present:dialog from:weakHost attempts:0];
        }];
        return;
    }
    dialog.modalPresentationStyle = UIModalPresentationOverFullScreen;
    dialog.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
    UIViewController *presenter = host;
    while (presenter.presentedViewController)
        presenter = presenter.presentedViewController;
    // 宿主转场中或不在窗口层级时直接 present 会被系统静默丢弃，
    // 稍后重试；多次仍不行则走取消回调，不让调用方逻辑悬空。
    if (!presenter.view.window || presenter.isBeingPresented ||
        presenter.isBeingDismissed || presenter.transitionCoordinator) {
        if (attempts >= 8) {
            if (dialog.cancelHandler)
                dialog.cancelHandler();
            return;
        }
        __weak UIViewController *weakHost = host;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
                           [self present:dialog from:weakHost attempts:attempts + 1];
                       });
        return;
    }
    TweakBoxGlassPresenting = YES;
    [presenter presentViewController:dialog animated:YES completion:nil];
}

+ (void)presentMessageFrom:(UIViewController *)host
                     title:(NSString *)title
                   message:(NSString *)message
              confirmTitle:(NSString *)confirmTitle
                   handler:(void (^)(void))handler {
    TweakBoxGlassDialogController *dialog = [TweakBoxGlassDialogController new];
    dialog.dialogTitle = title;
    dialog.dialogMessage = message;
    dialog.confirmTitle = confirmTitle;
    dialog.confirmHandler = ^(NSString *text) {
        if (handler)
            handler();
    };
    [self present:dialog from:host];
}

+ (void)presentConfirmFrom:(UIViewController *)host
                     title:(NSString *)title
                   message:(NSString *)message
              confirmTitle:(NSString *)confirmTitle
             cancelHandler:(void (^)(void))cancelHandler
            confirmHandler:(void (^)(void))confirmHandler {
    TweakBoxGlassDialogController *dialog = [TweakBoxGlassDialogController new];
    dialog.dialogTitle = title;
    dialog.dialogMessage = message;
    dialog.confirmTitle = confirmTitle;
    dialog.cancelHandler = cancelHandler ?: ^{};
    dialog.confirmHandler = ^(NSString *text) {
        if (confirmHandler)
            confirmHandler();
    };
    [self present:dialog from:host];
}

+ (void)presentTextDialogFrom:(UIViewController *)host
                        title:(NSString *)title
                      message:(NSString *)message
                  placeholder:(NSString *)placeholder
                       secure:(BOOL)secure
                 confirmTitle:(NSString *)confirmTitle
                cancelHandler:(void (^)(void))cancelHandler
               confirmHandler:(void (^)(NSString *text))confirmHandler {
    TweakBoxGlassDialogController *dialog = [TweakBoxGlassDialogController new];
    dialog.dialogTitle = title;
    dialog.dialogMessage = message;
    dialog.placeholder = placeholder;
    dialog.secure = secure;
    dialog.textMode = YES;
    dialog.confirmTitle = confirmTitle;
    dialog.cancelHandler = cancelHandler ?: ^{};
    dialog.confirmHandler = confirmHandler;
    [self present:dialog from:host];
}
@end
