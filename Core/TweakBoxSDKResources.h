// TweakBoxSDKResources.h — 内置 SDK 解压校验与固定构建版本。
#import <Foundation/Foundation.h>

// 固定构建版本：编译 SDK iOS 26.0、最低系统 iOS 15.0，不读配置与存储键。
NSDictionary *TweakBoxSDKBuildSettings(void);
// 在构建工作线程调用：解压校验内置 SDK，返回可用目录。
// cancellation 取消时中止解压/修复并返回 nil；progress 回报已解压文件数。
NSString *TweakBoxPrepareSelectedSDK(NSBundle *bundle, NSString *cacheRoot, NSString *version,
                                     NSProgress *cancellation,
                                     void (^progress)(NSUInteger files), NSError **error);
