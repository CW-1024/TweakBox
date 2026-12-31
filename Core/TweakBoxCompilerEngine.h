// TweakBoxCompilerEngine.h — 离线构建引擎接口。
// 流水线：dlopen 内置工具链、cc1/lld、Logos（Perl）、内置 SDK 26.0、链接、
// 符号裁剪、ad-hoc 签名校验、三方案 deb 打包。不接触 UIKit：状态走
// statusTextHandler，进度走 buildProgress，报告落 lastReport（同 report.json）。
// -build 在主线程调用，工作在 QOS_CLASS_USER_INITIATED 队列执行。
#import <Foundation/Foundation.h>

// 是否已有构建在执行；界面接线前与引擎 -build 内各查一次。
FOUNDATION_EXPORT BOOL TweakBoxBuildIsRunning(void);
// 项目配置与源码路径解析，供界面层共用。
FOUNDATION_EXPORT NSDictionary *TweakBoxCompilerProjectConfig(NSString *root);
FOUNDATION_EXPORT NSArray<NSString *> *TweakBoxCompilerSourcePaths(NSString *root);

@interface TweakBoxCompilerEngine : NSObject

// 构建输入。
@property (nonatomic, copy) NSString *importedSource;
@property (nonatomic, copy) NSString *importedProject;
// 保留兼容字段：当前不复用已编译对象，每次构建完整重新编译，不支持检查点续跑。
@property (nonatomic, copy) NSString *checkpointCacheDirectory;

// 输出与回调，均在主队列调用；已有构建在执行时 -build 直接经
// statusTextHandler 返回，不调用 buildCompletion。
@property (nonatomic, copy) void (^buildProgress)(NSString *label, double fraction);
@property (nonatomic, copy) void (^buildCompletion)(BOOL success);
@property (nonatomic, copy) void (^statusTextHandler)(NSString *text);

// 任意线程可设（atomic）；工作循环在 Logos 前、每条命令和每个打包方案前轮询。
@property (atomic) BOOL cancelRequested;

// 构建后状态：lastBuild 为 Build-<uuid> 目录，lastPackage 为主方案 deb 路径
// （未打包时 nil），lastReport 为写入 report.json 的同一字典。
@property (nonatomic, copy) NSString *lastBuild;
@property (nonatomic, copy) NSString *lastPackage;
@property (nonatomic) BOOL hasBuilt;
@property (nonatomic, copy) NSDictionary *lastReport;

// 启动构建，仅可在主线程调用。
- (void)build;

@end
