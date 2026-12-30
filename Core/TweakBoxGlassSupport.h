// UIKit 液态玻璃材质与导航控制器外观。
#import <UIKit/UIKit.h>
UIVisualEffect *TweakBoxGlassEffect(BOOL interactive);
UIButtonConfiguration *TweakBoxButtonConfiguration(BOOL prominent);
// 透明导航栏外观，UIKit 托管页共用。
UINavigationBarAppearance *TweakBoxTransparentBarAppearance(void);
@interface TweakBoxNavigationController : UINavigationController
@end
