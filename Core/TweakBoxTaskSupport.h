// TweakBoxTaskSupport.h — 长任务后台保活与完成通知，设置开关控制。
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 通知开关打开时请求权限；已授权/已拒绝时系统自动忽略。
void TweakBoxRequestNotificationAuthorization(void);
/// 注册后台处理任务（BGProcessingTask），App 启动时调用一次；
/// 长任务开始时提交请求，系统授予后台窗口时延长运行时间。
/// iOS 26 起长任务另走 BGContinuedProcessingTask，切后台
/// 由系统 Live Activity 显示进度，用户可取消。
void TweakBoxRegisterBackgroundTasks(void);
/// 长任务开始：按开关申请后台保活并按需请求通知权限，返回令牌。
id TweakBoxTaskBegin(NSString *name);
/// 长任务结束：释放保活；通知开启且 App 不在前台时发本地通知，避免前台重复弹。
void TweakBoxTaskEnd(id _Nullable token, BOOL success, NSString *_Nullable message);
/// 是否有长任务（编译/导入/压缩/解压/头文件导出）正在执行。
BOOL TweakBoxTaskIsActive(void);
/// 深炭黑强调色，和 SwiftUI 主题一致，深浅自适应。
UIColor *TweakBoxAccentColor(void);
/// 强调色底上的文字色：浅色白字，深色炭黑字。
UIColor *TweakBoxOnAccentColor(void);

NS_ASSUME_NONNULL_END
