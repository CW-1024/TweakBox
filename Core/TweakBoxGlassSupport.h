// TweakBoxGlassSupport.h — 自绘液态玻璃导航与弹窗（全系统同一套毛玻璃，无双轨）。
#import <UIKit/UIKit.h>

@interface TweakBoxNavigationController : UINavigationController
@end

/// UIKit 页统一玻璃样式：与 SwiftUI 页同一套暖米灰绿渐变底、毛玻璃卡片、
/// 半透明分组行和单色图标，头文件导出/存储空间/导入列表共用。
void TweakBoxGlassInstallPageBackground(UIView *view);
UIView *TweakBoxGlassPageBackgroundView(void);
/// 渐变底加居中空状态文字，列表无内容时作 backgroundView。
UIView *TweakBoxGlassEmptyBackgroundView(NSString *text);
UIVisualEffectView *TweakBoxGlassCardView(CGFloat radius);
void TweakBoxGlassStyleTableView(UITableView *tableView);
void TweakBoxGlassStyleCell(UITableViewCell *cell);
/// 已套玻璃样式的副标题单元格，UIKit 列表共用。
UITableViewCell *TweakBoxGlassSubtitleCell(void);
void TweakBoxGlassStyleHeaderFooter(UIView *view);

/// 自绘玻璃弹窗呈现器：替代系统 UIAlertController 外观，
/// 大圆角毛玻璃卡、点外关闭、危险操作红色，全系统同效果。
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
               destructive:(BOOL)destructive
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
