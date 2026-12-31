// TweakBoxGlassSupport.m — 导航控制器外观实现。
#import "TweakBoxGlassSupport.h"

// MARK: - UIKit 页玻璃样式

/// 页面渐变底：中性灰白加淡蓝光晕，与 SwiftUI 的 TweakBoxGlassBackground 一致，
/// 深浅模式切换时按当前 trait 重新取色。
@interface TweakBoxGlassBackgroundView : UIView
@end
@implementation TweakBoxGlassBackgroundView
+ (Class)layerClass { return CAGradientLayer.class; }
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        CAGradientLayer *gradient = (CAGradientLayer *)self.layer;
        gradient.startPoint = CGPointMake(0, 0);
        gradient.endPoint = CGPointMake(1, 1);
        [self refreshColors];
    }
    return self;
}
- (void)refreshColors {
    BOOL dark = self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    NSArray<UIColor *> *colors = dark
        ? @[ [UIColor colorWithRed:0.13 green:0.13 blue:0.14 alpha:1],
             [UIColor colorWithRed:0.11 green:0.11 blue:0.12 alpha:1],
             [UIColor colorWithRed:0.10 green:0.12 blue:0.16 alpha:1] ]
        : @[ [UIColor colorWithRed:0.93 green:0.94 blue:0.95 alpha:1],
             [UIColor colorWithRed:0.96 green:0.96 blue:0.96 alpha:1],
             [UIColor colorWithRed:0.90 green:0.93 blue:0.97 alpha:1] ];
    NSMutableArray *cgColors = [NSMutableArray new];
    for (UIColor *color in colors)
        [cgColors addObject:(id)color.CGColor];
    ((CAGradientLayer *)self.layer).colors = cgColors;
    self.backgroundColor = colors[1];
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

UIVisualEffectView *TweakBoxGlassCardView(CGFloat radius) {
    UIVisualEffectView *card = [[UIVisualEffectView alloc]
        initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterial]];
    card.layer.cornerRadius = radius;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.layer.masksToBounds = YES;
    card.layer.borderWidth = 0.8;
    card.layer.borderColor = [UIColor.whiteColor colorWithAlphaComponent:0.45].CGColor;
    card.contentView.backgroundColor = [UIColor.labelColor colorWithAlphaComponent:0.045];
    return card;
}

void TweakBoxGlassStyleTableView(UITableView *tableView) {
    tableView.backgroundColor = UIColor.clearColor;
    tableView.separatorColor = [UIColor.labelColor colorWithAlphaComponent:0.10];
    tableView.tintColor = UIColor.labelColor;
}

void TweakBoxGlassStyleCell(UITableViewCell *cell) {
    // 半透明行底透出页面渐变，与 SwiftUI 玻璃组卡同效果；
    // 分组圆角仍由表格绘制，不用 backgroundView 以免切掉圆角。
    cell.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return traits.userInterfaceStyle == UIUserInterfaceStyleDark
                   ? [UIColor.whiteColor colorWithAlphaComponent:0.07]
                   : [UIColor.whiteColor colorWithAlphaComponent:0.55];
    }];
    UIView *selected = [UIView new];
    selected.backgroundColor = [UIColor.labelColor colorWithAlphaComponent:0.08];
    cell.selectedBackgroundView = selected;
    cell.textLabel.font = [UIFont systemFontOfSize:15];
    cell.textLabel.textColor = UIColor.labelColor;
    cell.detailTextLabel.font = [UIFont systemFontOfSize:13];
    cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    cell.imageView.tintColor = UIColor.labelColor;
}

void TweakBoxGlassStyleHeaderFooter(UIView *view) {
    if (![view isKindOfClass:UITableViewHeaderFooterView.class])
        return;
    UITableViewHeaderFooterView *header = (UITableViewHeaderFooterView *)view;
    header.contentView.backgroundColor = UIColor.clearColor;
    header.backgroundView = [UIView new];
    header.textLabel.font = [UIFont systemFontOfSize:13];
    header.textLabel.textColor = UIColor.secondaryLabelColor;
}

static UINavigationBarAppearance *TweakBoxTransparentBarAppearance(void) {
    UINavigationBarAppearance *bar = [UINavigationBarAppearance new];
    [bar configureWithTransparentBackground];
    bar.backgroundEffect = nil;
    bar.backgroundColor = UIColor.clearColor;
    bar.shadowColor = UIColor.clearColor;
    // 与 SwiftUI 页同一套标题字号：大标题 28pt 粗体（系统 34pt 改小一档），
    // 小标题 17pt 半粗，按当前动态字体档位缩放。
    bar.titleTextAttributes = @{
        NSForegroundColorAttributeName : UIColor.labelColor,
        NSFontAttributeName : [[UIFontMetrics metricsForTextStyle:UIFontTextStyleHeadline]
            scaledFontForFont:[UIFont systemFontOfSize:17 weight:UIFontWeightSemibold]],
    };
    bar.largeTitleTextAttributes = @{
        NSForegroundColorAttributeName : UIColor.labelColor,
        NSFontAttributeName : [[UIFontMetrics metricsForTextStyle:UIFontTextStyleTitle1]
            scaledFontForFont:[UIFont systemFontOfSize:28 weight:UIFontWeightBold]],
    };
    return bar;
}
@implementation TweakBoxNavigationController
- (void)applyAppearance {
    NSString *theme = [NSUserDefaults.standardUserDefaults stringForKey:@"TweakBoxAppearance"];
    self.overrideUserInterfaceStyle = [theme isEqual:@"dark"]    ? UIUserInterfaceStyleDark
                                      : [theme isEqual:@"light"] ? UIUserInterfaceStyleLight
                                                                 : UIUserInterfaceStyleUnspecified;
    UINavigationBarAppearance *bar = TweakBoxTransparentBarAppearance();
    self.navigationBar.standardAppearance = bar;
    self.navigationBar.scrollEdgeAppearance = bar;
    self.navigationBar.compactAppearance = bar;
    self.navigationBar.compactScrollEdgeAppearance = bar;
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
    // 前景色用语义色，深浅外观下都可读。
    self.navigationBar.tintColor = UIColor.labelColor;
}
@end

@implementation TweakBoxGlassAction
+ (instancetype)actionWithTitle:(NSString *)title
                           icon:(NSString *)icon
                    destructive:(BOOL)destructive
                        handler:(void (^)(void))handler {
    TweakBoxGlassAction *action = [self new];
    action.title = title;
    action.icon = icon;
    action.destructive = destructive;
    action.handler = handler;
    return action;
}
@end

/// 自绘玻璃弹窗控制器：淡遮罩点外关闭，大圆角毛玻璃卡贴底/居中，
/// 菜单行图标加文字，确认弹窗按钮并排，危险操作红色。
@interface TweakBoxGlassDialogController : UIViewController
@property (nonatomic, copy) NSString *dialogTitle;
@property (nonatomic, copy) NSString *dialogMessage;
@property (nonatomic, strong) NSArray<TweakBoxGlassAction *> *actions;
@property (nonatomic, copy) NSString *placeholder;
@property (nonatomic) BOOL secure;
@property (nonatomic) BOOL textMode;
@property (nonatomic, copy) NSString *confirmTitle;
@property (nonatomic) BOOL destructive;
@property (nonatomic, copy) void (^cancelHandler)(void);
@property (nonatomic, copy) void (^confirmHandler)(NSString *text);
@property (nonatomic, strong) UITextField *textField;
@property (nonatomic, strong) UIView *card;
@end

@implementation TweakBoxGlassDialogController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:0.24];
    UITapGestureRecognizer *tap =
        [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(dismissOutside)];
    [self.view addGestureRecognizer:tap];

    UIVisualEffectView *card = [[UIVisualEffectView alloc]
        initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterial]];
    card.layer.cornerRadius = 30;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.layer.masksToBounds = YES;
    card.layer.borderWidth = 0.8;
    card.layer.borderColor = [UIColor.whiteColor colorWithAlphaComponent:0.45].CGColor;
    card.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:card];
    self.card = card;
    // 点卡内不关闭。
    [card addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self
                                                                       action:@selector(ignoreTap)]];

    UIStackView *stack = [UIStackView new];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 10;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [card.contentView addSubview:stack];

    UIView *grabber = [UIView new];
    grabber.backgroundColor = [UIColor.labelColor colorWithAlphaComponent:0.22];
    grabber.layer.cornerRadius = 2.5;
    grabber.translatesAutoresizingMaskIntoConstraints = NO;
    [stack addArrangedSubview:grabber];
    [NSLayoutConstraint activateConstraints:@[
        [grabber.widthAnchor constraintEqualToConstant:40],
        [grabber.heightAnchor constraintEqualToConstant:5],
        [grabber.centerXAnchor constraintEqualToAnchor:stack.centerXAnchor],
    ]];

    if (self.dialogTitle.length) {
        UILabel *title = [UILabel new];
        title.text = self.dialogTitle;
        title.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
        title.textColor = UIColor.labelColor;
        title.textAlignment = NSTextAlignmentCenter;
        title.numberOfLines = 0;
        [stack addArrangedSubview:title];
    }
    if (self.dialogMessage.length) {
        UILabel *message = [UILabel new];
        message.text = self.dialogMessage;
        message.font = [UIFont systemFontOfSize:13];
        message.textColor = UIColor.secondaryLabelColor;
        message.textAlignment = self.actions.count ? NSTextAlignmentCenter : NSTextAlignmentLeft;
        message.numberOfLines = 0;
        [stack addArrangedSubview:message];
    }

    if (self.textMode) {
        UITextField *field = [UITextField new];
        field.placeholder = self.placeholder;
        field.secureTextEntry = self.secure;
        field.font = [UIFont systemFontOfSize:15];
        field.backgroundColor = [UIColor.labelColor colorWithAlphaComponent:0.06];
        field.layer.cornerRadius = 16;
        field.layer.cornerCurve = kCACornerCurveContinuous;
        field.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 14, 1)];
        field.leftViewMode = UITextFieldViewModeAlways;
        field.translatesAutoresizingMaskIntoConstraints = NO;
        [field.heightAnchor constraintEqualToConstant:46].active = YES;
        self.textField = field;
        [stack addArrangedSubview:field];
    }

    if (self.actions.count) {
        for (TweakBoxGlassAction *action in self.actions) {
            UIButton *row = [UIButton buttonWithType:UIButtonTypeSystem];
            UIImage *image = action.icon.length
                ? [UIImage systemImageNamed:action.icon] : nil;
            [row setImage:image forState:UIControlStateNormal];
            [row setTitle:[@"  " stringByAppendingString:action.title ?: @""]
                 forState:UIControlStateNormal];
            row.titleLabel.font = [UIFont systemFontOfSize:15];
            row.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
            row.tintColor = action.destructive ? UIColor.systemRedColor : UIColor.labelColor;
            [row setTitleColor:row.tintColor forState:UIControlStateNormal];
            row.tag = [self.actions indexOfObject:action];
            [row addTarget:self action:@selector(actionTapped:)
                forControlEvents:UIControlEventTouchUpInside];
            row.translatesAutoresizingMaskIntoConstraints = NO;
            [row.heightAnchor constraintEqualToConstant:50].active = YES;
            [stack addArrangedSubview:row];
        }
    } else {
        UIStackView *buttons = [UIStackView new];
        buttons.axis = UILayoutConstraintAxisHorizontal;
        buttons.spacing = 12;
        buttons.distribution = UIStackViewDistributionFillEqually;
        if (self.cancelHandler) {
            UIButton *cancel = [self dialogButton:NSLocalizedString(@"取消", nil)
                                       background:[UIColor.labelColor colorWithAlphaComponent:0.08]
                                            color:UIColor.labelColor
                                         selector:@selector(cancelTapped)];
            [buttons addArrangedSubview:cancel];
        }
        UIColor *accent = [UIColor colorWithRed:0.00 green:0.48 blue:1.00 alpha:1];
        UIButton *confirm = [self dialogButton:self.confirmTitle ?: NSLocalizedString(@"好", nil)
                                    background:self.destructive ? UIColor.systemRedColor : accent
                                         color:UIColor.whiteColor
                                      selector:@selector(confirmTapped)];
        [buttons addArrangedSubview:confirm];
        [stack addArrangedSubview:buttons];
    }

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    BOOL bottom = self.actions.count > 0;
    NSLayoutConstraint *leading =
        [card.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:14];
    leading.priority = UILayoutPriorityDefaultHigh;
    NSLayoutConstraint *trailing =
        [card.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-14];
    trailing.priority = UILayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[
        leading, trailing,
        [card.widthAnchor constraintLessThanOrEqualToConstant:430],
        [card.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [stack.leadingAnchor constraintEqualToAnchor:card.contentView.leadingAnchor constant:20],
        [stack.trailingAnchor constraintEqualToAnchor:card.contentView.trailingAnchor constant:-20],
        [stack.topAnchor constraintEqualToAnchor:card.contentView.topAnchor constant:12],
        [stack.bottomAnchor constraintEqualToAnchor:card.contentView.bottomAnchor constant:-16],
        [card.heightAnchor constraintLessThanOrEqualToAnchor:safe.heightAnchor multiplier:0.82],
    ]];
    if (bottom) {
        [card.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-10].active = YES;
    } else {
        [card.centerYAnchor constraintEqualToAnchor:self.view.centerYAnchor].active = YES;
    }
}

- (UIButton *)dialogButton:(NSString *)title
                background:(UIColor *)background
                     color:(UIColor *)color
                  selector:(SEL)selector {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:title forState:UIControlStateNormal];
    [button setTitleColor:color forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    button.backgroundColor = background;
    button.layer.cornerRadius = 20;
    button.layer.cornerCurve = kCACornerCurveContinuous;
    [button addTarget:self action:selector forControlEvents:UIControlEventTouchUpInside];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [button.heightAnchor constraintEqualToConstant:46].active = YES;
    return button;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (self.textMode)
        [self.textField becomeFirstResponder];
}

- (void)ignoreTap {}
- (void)dismissOutside {
    void (^cancel)(void) = self.cancelHandler;
    [self dismissViewControllerAnimated:YES completion:cancel];
}
- (void)cancelTapped {
    void (^cancel)(void) = self.cancelHandler;
    [self dismissViewControllerAnimated:YES completion:cancel];
}
- (void)confirmTapped {
    void (^confirm)(NSString *) = self.confirmHandler;
    NSString *text = self.textField.text ?: @"";
    [self dismissViewControllerAnimated:YES completion:^{
        if (confirm)
            confirm(text);
    }];
}
- (void)actionTapped:(UIButton *)sender {
    TweakBoxGlassAction *action = self.actions[sender.tag];
    void (^handler)(void) = action.handler;
    [self dismissViewControllerAnimated:YES completion:handler];
}
@end

@implementation TweakBoxGlassPresenter

+ (void)present:(TweakBoxGlassDialogController *)dialog from:(UIViewController *)host {
    if (!host)
        return;
    dialog.modalPresentationStyle = UIModalPresentationOverFullScreen;
    dialog.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
    UIViewController *presenter = host;
    while (presenter.presentedViewController)
        presenter = presenter.presentedViewController;
    [presenter presentViewController:dialog animated:YES completion:nil];
}

+ (void)presentMenuFrom:(UIViewController *)host
                  title:(NSString *)title
                message:(NSString *)message
                actions:(NSArray<TweakBoxGlassAction *> *)actions {
    TweakBoxGlassDialogController *dialog = [TweakBoxGlassDialogController new];
    dialog.dialogTitle = title;
    dialog.dialogMessage = message;
    dialog.actions = actions;
    [self present:dialog from:host];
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
               destructive:(BOOL)destructive
             cancelHandler:(void (^)(void))cancelHandler
            confirmHandler:(void (^)(void))confirmHandler {
    TweakBoxGlassDialogController *dialog = [TweakBoxGlassDialogController new];
    dialog.dialogTitle = title;
    dialog.dialogMessage = message;
    dialog.confirmTitle = confirmTitle;
    dialog.destructive = destructive;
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
