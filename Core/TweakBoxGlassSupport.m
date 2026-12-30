#import "TweakBoxGlassSupport.h"
#import <objc/message.h>
UIVisualEffect *TweakBoxGlassEffect(BOOL interactive) {
    if (UIAccessibilityIsReduceTransparencyEnabled())
        return nil;
    if (@available(iOS 26.0, *)) {
        Class cls = NSClassFromString(@"UIGlassEffect");
        SEL factory = NSSelectorFromString(@"effectWithStyle:");
        if ([cls respondsToSelector:factory]) {
            UIVisualEffect *effect = ((id (*)(id, SEL, NSInteger))objc_msgSend)(cls, factory, 0);
            SEL setter = NSSelectorFromString(@"setInteractive:");
            if ([effect respondsToSelector:setter])
                ((void (*)(id, SEL, BOOL))objc_msgSend)(effect, setter,
                                                        interactive && !UIAccessibilityIsReduceMotionEnabled());
            return effect;
        }
    }
    return [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial];
}
UIButtonConfiguration *TweakBoxButtonConfiguration(BOOL prominent) {
    if (@available(iOS 26.0, *))
        if (!UIAccessibilityIsReduceTransparencyEnabled()) {
            SEL factory =
                NSSelectorFromString(prominent ? @"prominentGlassButtonConfiguration" : @"glassButtonConfiguration");
            if ([UIButtonConfiguration respondsToSelector:factory])
                return ((id (*)(id, SEL))objc_msgSend)(UIButtonConfiguration.class, factory);
        }
    return prominent ? UIButtonConfiguration.filledButtonConfiguration
                     : UIButtonConfiguration.tintedButtonConfiguration;
}
UINavigationBarAppearance *TweakBoxTransparentBarAppearance(void) {
    UINavigationBarAppearance *bar = [UINavigationBarAppearance new];
    [bar configureWithTransparentBackground];
    bar.backgroundEffect = nil;
    bar.backgroundColor = UIColor.clearColor;
    bar.shadowColor = UIColor.clearColor;
    bar.titleTextAttributes = @{NSForegroundColorAttributeName : UIColor.labelColor};
    bar.largeTitleTextAttributes = @{NSForegroundColorAttributeName : UIColor.labelColor};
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
}
- (void)appearancePreferenceChanged:(NSNotification *)notification {
    [self applyAppearance];
}
- (void)notifyWorkspaceNavigation {
    [[NSNotificationCenter defaultCenter] postNotificationName:@"TweakBoxWorkspaceNavigationChanged" object:self];
    id<UIViewControllerTransitionCoordinator> transition = self.transitionCoordinator;
    if (transition)
        [transition animateAlongsideTransition:nil
                                    completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
                                        [[NSNotificationCenter defaultCenter]
                                            postNotificationName:@"TweakBoxWorkspaceNavigationChanged"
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
    // Semantic foreground stays legible in light/dark appearance and sheets.
    self.navigationBar.tintColor = UIColor.labelColor;
}
@end
