// TweakBoxGlassSupport.m — 导航控制器外观实现。
#import "TweakBoxGlassSupport.h"
static UINavigationBarAppearance *TweakBoxTransparentBarAppearance(void) {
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
