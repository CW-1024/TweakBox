// TweakBoxGlassSupport.h — 自绘液态玻璃导航、弹窗与菜单（全系统同一套毛玻璃，无双轨）。
#import <UIKit/UIKit.h>

@interface TweakBoxNavigationController : UINavigationController
@end

/// 自绘菜单一项：图标加文字，危险操作红色。
@interface TweakBoxGlassAction : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *icon;
@property (nonatomic) BOOL destructive;
@property (nonatomic, copy) void (^handler)(void);
+ (instancetype)actionWithTitle:(NSString *)title
                           icon:(NSString *)icon
                    destructive:(BOOL)destructive
                        handler:(void (^)(void))handler;
@end

/// 自绘玻璃弹窗/菜单呈现器：替代系统 UIAlertController 外观，
/// 大圆角毛玻璃卡、点外关闭、危险操作红色，全系统同效果。
@interface TweakBoxGlassPresenter : NSObject
+ (void)presentMenuFrom:(UIViewController *)host
                  title:(NSString *)title
                message:(NSString *)message
                actions:(NSArray<TweakBoxGlassAction *> *)actions;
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
