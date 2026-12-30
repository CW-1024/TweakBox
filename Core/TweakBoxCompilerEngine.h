// TweakBoxCompilerEngine.h — 离线构建引擎，负责完整流水线：
// dlopen of the embedded toolchain, cc1/lld invocation, Logos (Perl),
// SDK selection (prebundled 26.0), link, symbol
// stripping, ad-hoc signature verification, three-scheme .deb packaging —
// and reports progress/completion through blocks. It never touches UIKit:
// status text goes out through statusTextHandler, progress through
// buildProgress, the final report lands in lastReport (same dict as
// report.json). Call -build on the main thread; the work runs on a
// QOS_CLASS_USER_INITIATED 队列。

#import <Foundation/Foundation.h>

// main.m:83 — main-thread build-state guard. The controller checks this
// before wiring a build; the engine checks it again inside -build.
FOUNDATION_EXPORT BOOL TweakBoxBuildIsRunning(void);

// Formerly static in main.m (projectConfig/sourcePaths, :135/:140), renamed
// and made visible so the thin controller can share project parsing.
FOUNDATION_EXPORT NSDictionary *TweakBoxCompilerProjectConfig(NSString *root);
FOUNDATION_EXPORT NSArray<NSString *> *TweakBoxCompilerSourcePaths(NSString *root);

@interface TweakBoxCompilerEngine : NSObject

// 构建输入。
@property (nonatomic, copy) NSString *importedSource;
@property (nonatomic, copy) NSString *importedProject;
// nil 使用手动构建的检查点命名空间。
@property (nonatomic, copy) NSString *checkpointCacheDirectory;

// Outputs / callbacks. buildProgress and statusTextHandler are always
// invoked on the main queue; buildCompletion is invoked once per build,
// on the main queue, except when a build is already running — then -build
// returns immediately through statusTextHandler and never calls it
// 此时直接返回。
@property (nonatomic, copy) void (^buildProgress)(NSString *label, double fraction);
@property (nonatomic, copy) void (^buildCompletion)(BOOL success);
@property (nonatomic, copy) void (^statusTextHandler)(NSString *text);

// 任意线程可设（atomic）；工作循环在 Logos 前、每条命令和每个打包方案前轮询。
@property (atomic) BOOL cancelRequested;

// State after a build. lastBuild is the Build-<uuid> directory,
// lastPackage the .deb path of the primary scheme (nil when unpackaged),
// lastReport the exact dictionary written to report.json.
@property (nonatomic, copy) NSString *lastBuild;
@property (nonatomic, copy) NSString *lastPackage;
@property (nonatomic) BOOL hasBuilt;
@property (nonatomic, copy) NSDictionary *lastReport;

// Starts a build. Safe to call only from the main thread.
- (void)build;

@end
