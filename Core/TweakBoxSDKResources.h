// TweakBoxSDKResources.h — 内置 SDK 解压校验与构建设置。
#import <Foundation/Foundation.h>

// 校验 SDK 与最低系统版本设置，非法时返回 nil 并置 error。
NSDictionary *TweakBoxSDKBuildSettings(NSDictionary *config, NSUserDefaults *defaults, NSError **error);
// 在构建工作线程调用：解压校验内置 SDK，返回可用目录。
// cancellation 取消时中止解压/修复并返回 nil；progress 回报已解压文件数。
NSString *TweakBoxPrepareSelectedSDK(NSBundle *bundle, NSString *cacheRoot, NSString *version,
                                     NSProgress *cancellation,
                                     void (^progress)(NSUInteger files), NSError **error);
