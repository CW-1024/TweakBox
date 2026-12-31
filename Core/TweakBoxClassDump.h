// TweakBoxClassDump.h — 头文件导出入口（文件页长按 ipa/tipa、Mach-O、
// 应用包直接导出，结果弹窗展示，不再有单独的导出页面）。
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// 是否有头文件导出正在执行。
BOOL TweakBoxClassDumpIsActive(void);

// 导出进度：0~1 与当前阶段说明，回调在导出所在队列。
typedef void (^TweakBoxClassDumpProgress)(double progress, NSString *message);

// 同步导出（调用方放后台队列）：解析镜像、写头文件、打包 ZIP 并发布
// 具名副本到 Documents/头文件导出/。成功返回汇总（headers、binaries、
// skippedHeaders、zipPath，发布失败时另带 publishWarning）；
// 失败返回 nil 并填 error，取消时 error 为「已取消头文件导出」。
NSDictionary *_Nullable TweakBoxClassDumpExport(NSURL *url, NSProgress *cancel,
                                                TweakBoxClassDumpProgress _Nullable progress,
                                                NSError **error);

NS_ASSUME_NONNULL_END
