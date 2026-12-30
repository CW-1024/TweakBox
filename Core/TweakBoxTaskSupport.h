// TweakBoxTaskSupport — 长任务后台保活与完成通知，设置开关控制。
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 设置键，默认开启。
extern NSString *const TweakBoxBackgroundRunKey;
extern NSString *const TweakBoxTaskNotificationsKey;

BOOL TweakBoxBackgroundRunEnabled(void);
BOOL TweakBoxTaskNotificationsEnabled(void);
/// 通知开关打开时请求权限；已授权/已拒绝时系统自动忽略。
void TweakBoxRequestNotificationAuthorization(void);

/// 长任务开始：按开关申请后台保活并按需请求通知权限，返回令牌。
id TweakBoxTaskBegin(NSString *name);
/// 长任务结束：释放保活；通知开启且 App 不在前台时发本地通知，避免前台重复弹。
void TweakBoxTaskEnd(id _Nullable token, BOOL success, NSString *_Nullable message);
/// 是否有长任务（编译/导入/压缩/解压/头文件导出）正在执行。
BOOL TweakBoxTaskIsActive(void);

/// 深绿强调色，和 SwiftUI 主题一致，深浅自适应。
UIColor *TweakBoxAccentColor(void);

NS_ASSUME_NONNULL_END
