// TweakBoxGlassSupport.h — UIKit 页液态玻璃基础层与自绘弹窗。
#import <UIKit/UIKit.h>

@interface TweakBoxNavigationController : UINavigationController
@end

/// 分隔线左缩进：与页边距 16 加 42pt 图标底块加 12pt 间距后的文字左缘对齐（共 70），
/// 列表行统一使用，特殊行在此基础上加自身偏移。
extern CGFloat const TweakBoxGlassSeparatorLeadingInset;

/// 卡片灰绿透色（RGB 0.55/0.60/0.55，浅色 α0.12、深色 α0.14），
/// 毛玻璃卡、行底与输入框共用，与 SwiftUI 主题同一份数值。
UIColor *TweakBoxGlassCardTintColor(void);
/// 玻璃细白描边色（浅色 α0.60、深色 α0.18）。
UIColor *TweakBoxGlassBorderColor(void);
/// 设置里选择的外观（跟随系统时为 Unspecified），UIKit 页统一读取。
UIUserInterfaceStyle TweakBoxGlassPreferredInterfaceStyle(void);
/// 把设置外观套到页面上，页面出现时调用，与导航栏保持一致。
void TweakBoxGlassApplyAppearancePreference(UIViewController *controller);

/// 页面渐变底：暖米底加暖沙、灰绿光晕，与 SwiftUI 背景同一套数值。
UIView *TweakBoxGlassPageBackgroundView(void);
void TweakBoxGlassInstallPageBackground(UIView *view);
/// 渐变底加居中玻璃空状态卡（图标加文字），列表无内容时作 backgroundView。
UIView *TweakBoxGlassEmptyBackgroundView(NSString *text, NSString *symbol);
/// 毛玻璃卡：灰绿透色加细白描边加投影，内容直接加到返回的视图上。
UIView *TweakBoxGlassCardView(CGFloat radius);
/// 毛玻璃面：同上但无投影且裁剪内容，输入框、胶囊托底用。
UIVisualEffectView *TweakBoxGlassBlurView(CGFloat radius);
/// 调整玻璃卡投影（弹窗、HUD 等需要更重投影时）。
void TweakBoxGlassSetCardShadow(UIView *card, CGFloat opacity, CGFloat radius, CGFloat yOffset);
/// 符号的 filled 变体名，无 filled 变体时原样返回。
NSString *TweakBoxGlassFilledSymbolName(NSString *symbol);
/// 行首图标底块图：42×42、圆角 13、浅底白描边，内含 19pt medium 单色符号，
/// 直接赋给 cell.imageView；color 与 traits 决定符号色与深浅底色。
UIImage *TweakBoxGlassBadgeImage(NSString *symbol, UIColor *_Nullable color,
                                 UITraitCollection *_Nullable traits);
/// 玻璃圆底转圈：36×36 毛玻璃圆加炭黑转圈，顶栏与加载占位共用。
UIView *TweakBoxGlassSpinnerView(void);
/// 顶栏中央胶囊标题：与 SwiftUI 胶囊标题同高同材质，长名中间截断限宽。
UIView *TweakBoxGlassBarTitleView(NSString *title);
/// 顶栏文字按钮：玻璃胶囊底、15pt 半粗，prominent 用炭黑字，其余单色。
UIBarButtonItem *TweakBoxGlassBarTextButtonItem(NSString *title, BOOL prominent,
                                                id target, SEL action);
/// 顶栏图标按钮：36×36 玻璃圆底，单色符号。
UIBarButtonItem *TweakBoxGlassBarIconButtonItem(NSString *symbol, id target, SEL action);
/// 同步顶栏按钮的启用状态（自定义视图按钮需要一并设置）。
void TweakBoxGlassSetBarButtonEnabled(UIBarButtonItem *item, BOOL enabled);
/// 返回玻璃圆按钮：装到页面导航项最左侧、藏系统返回，点按走系统 pop，
/// 侧滑返回显式放行；与顶栏图标按钮同款定宽 36，不拉伸不变色。
/// 已装时只校正位置不重建，重复调用无副作用；根页不要调用。
void TweakBoxGlassInstallBackButton(UIViewController *controller);

void TweakBoxGlassStyleTableView(UITableView *tableView);
void TweakBoxGlassStyleCell(UITableViewCell *cell);
/// 已套玻璃样式的副标题单元格，UIKit 列表共用。
UITableViewCell *TweakBoxGlassSubtitleCell(void);
/// 分组标题：15pt 半粗、主文字色 α0.72。
void TweakBoxGlassStyleHeaderView(UIView *view);

/// 自绘玻璃弹窗呈现器：替代系统 UIAlertController 外观，
/// 大圆角毛玻璃卡、点外关闭，确认按钮与普通确认同色，全系统同效果。
@interface TweakBoxGlassPresenter : NSObject
+ (void)presentMessageFrom:(UIViewController *)host
                     title:(NSString *)title
                   message:(NSString *)message
              confirmTitle:(NSString *)confirmTitle
                   handler:(void (^)(void))handler;
+ (void)presentConfirmFrom:(UIViewController *)host
                     title:(NSString *)title
                   message:(NSString *)message
              confirmTitle:(NSString *)confirmTitle
             cancelHandler:(void (^)(void))cancelHandler
            confirmHandler:(void (^)(void))confirmHandler;
+ (void)presentTextDialogFrom:(UIViewController *)host
                        title:(NSString *)title
                      message:(NSString *)message
                  placeholder:(NSString *)placeholder
                       secure:(BOOL)secure
                 confirmTitle:(NSString *)confirmTitle
                cancelHandler:(void (^)(void))cancelHandler
               confirmHandler:(void (^)(NSString *text))confirmHandler;
@end
