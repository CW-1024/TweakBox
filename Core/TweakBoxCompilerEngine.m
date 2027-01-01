// TweakBoxCompilerEngine.m — 离线构建引擎：编译、链接与打包。
#import "TweakBoxCompilerEngine.h"
#import <ios_system/ios_system.h>
#import <mach-o/loader.h>
#import <dlfcn.h>
#import <pthread.h>
#import "TweakBoxDylibSignature.h"
#import "TweakBoxSDKResources.h"
#import "TweakBoxDebPackage.h"
#import "TweakBoxPackageLinking.h"
#import "TweakBoxOutputNaming.h"
#import "TweakBoxRuntimeDiagnostics.h"
#import "TweakBoxDependencies.h"
#import <CommonCrypto/CommonDigest.h>

#pragma mark - 增量编译缓存

/// 文件内容 SHA-256（流式读，大文件不整读内存）。
static NSString *TweakBoxFileHash(NSString *path) {
    NSFileHandle *handle = [NSFileHandle fileHandleForReadingAtPath:path];
    if (!handle)
        return nil;
    CC_SHA256_CTX context;
    CC_SHA256_Init(&context);
    NSData *chunk;
    while ((chunk = [handle readDataOfLength:1 << 20]).length)
        CC_SHA256_Update(&context, chunk.bytes, (CC_LONG)chunk.length);
    [handle closeFile];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(digest, &context);
    NSMutableString *hex = [NSMutableString stringWithCapacity:64];
    for (NSUInteger i = 0; i < sizeof(digest); i++)
        [hex appendFormat:@"%02x", digest[i]];
    return hex;
}

/// 字符串 SHA-256。
static NSString *TweakBoxStringHash(NSString *text) {
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(text.UTF8String, (CC_LONG)[text lengthOfBytesUsingEncoding:NSUTF8StringEncoding], digest);
    NSMutableString *hex = [NSMutableString stringWithCapacity:64];
    for (NSUInteger i = 0; i < sizeof(digest); i++)
        [hex appendFormat:@"%02x", digest[i]];
    return hex;
}

/// 解析 clang -dependency-file 的 make 格式依赖列表（处理续行与转义空格）。
static NSArray<NSString *> *TweakBoxDependencyPaths(NSString *depFile) {
    NSString *text = [NSString stringWithContentsOfFile:depFile encoding:NSUTF8StringEncoding error:nil];
    if (!text)
        return @[];
    text = [text stringByReplacingOccurrencesOfString:@"\\\n" withString:@" "];
    NSRange colon = [text rangeOfString:@": "];
    if (colon.location == NSNotFound)
        return @[];
    text = [text substringFromIndex:colon.location + 2];
    NSMutableArray<NSString *> *paths = [NSMutableArray new];
    NSMutableString *current = [NSMutableString new];
    for (NSUInteger i = 0; i < text.length; i++) {
        unichar c = [text characterAtIndex:i];
        if (c == '\\' && i + 1 < text.length) {
            [current appendFormat:@"%C", [text characterAtIndex:++i]];
        } else if (c == ' ' || c == '\n' || c == '\t') {
            if (current.length)
                [paths addObject:current.copy];
            [current setString:@""];
        } else {
            [current appendFormat:@"%C", c];
        }
    }
    if (current.length)
        [paths addObject:current.copy];
    return paths;
}

/// 缓存条目是否仍可用：依赖文件（源文件与全部头文件）内容哈希逐一未变。
static BOOL TweakBoxObjectCacheValid(NSString *cacheObject, NSString *cacheMeta) {
    NSFileManager *fm = NSFileManager.defaultManager;
    if (![fm fileExistsAtPath:cacheObject])
        return NO;
    NSData *data = [NSData dataWithContentsOfFile:cacheMeta];
    NSDictionary *meta = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    NSDictionary *deps = [meta[@"deps"] isKindOfClass:NSDictionary.class] ? meta[@"deps"] : nil;
    if (!deps.count)
        return NO;
    for (NSString *path in deps)
        if (![TweakBoxFileHash(path) isEqual:deps[path]])
            return NO;
    return YES;
}

#pragma mark - 工具进程

/// 日志 %s 参数判空：Darwin printf 遇 NULL 直接崩，错误对象未赋值时也不能带走构建。
#define TBUTF8(text) ((text).UTF8String ?: "unknown")

static void TweakBoxLog(FILE *stream, const char *format, ...) {
    if (!stream)
        return;
    va_list args;
    va_start(args, format);
    char *buffer = NULL;
    int count = vasprintf(&buffer, format, args);
    va_end(args);
    NSString *message = count >= 0 ? [[NSString alloc] initWithBytes:buffer
                                                              length:(NSUInteger)count
                                                            encoding:NSUTF8StringEncoding]
                                   : nil;
    free(buffer);
    if (!message)
        message = NSLocalizedString(@"日志编码错误", nil);
    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.dateFormat = @"HH:mm:ss.SSS";
    NSString *stamp = [formatter stringFromDate:NSDate.date];
    [message enumerateSubstringsInRange:NSMakeRange(0, message.length)
                                options:NSStringEnumerationByLines
                             usingBlock:^(NSString *line, NSRange range, NSRange enclosing, BOOL *stop) {
                                 fprintf(stream, "[%s] %s\n", stamp.UTF8String, line.UTF8String);
                             }];
    fflush(stream);
}

/// 构建报告统一写构建目录的 report.json。
static void TweakBoxWriteBuildReport(NSString *build, NSDictionary *report) {
    [[NSJSONSerialization dataWithJSONObject:report options:NSJSONWritingPrettyPrinted error:nil]
        writeToFile:[build stringByAppendingPathComponent:@"report.json"] atomically:YES];
}

// LLVM 14 的 ArrayRef 为指针+长度聚合；直接调用 cc1 入口，避免 driver 的
// InitLLVM 析构使进程级 pass 注册表在源码间失效。
typedef struct {
    const char *const *data;
    size_t size;
} TweakBoxLLVM14Argv;
typedef struct {
    int (*entry)(int, char **);
    int (*toolMain)(int, char **);
    bool resetLLVMOptions;
    int (*cc1)(TweakBoxLLVM14Argv, const char *, void *);
    bool (*macho)(TweakBoxLLVM14Argv, bool, void *, void *);
    void *llvmOut;
    void *llvmErr;
    int argc;
    char **argv;
    FILE *input;
    FILE *log;
    FILE *errors;
    int status;
} ToolInvocation;
static void FinishTool(void *opaque) {
    ToolInvocation *call = opaque;
    if (call->status == -999)
        call->status = ios_getCommandStatus();
    fflush(call->log);
}
static void *InvokeTool(void *opaque) {
    ToolInvocation *call = opaque;
    @autoreleasepool {
        ios_switchSession(call);
        ios_setStreams(call->input, call->log, call->errors);
        thread_stdin = call->input;
        thread_stdout = call->log;
        thread_stderr = call->errors;
        ios_setenv("SYSROOT", NSBundle.mainBundle.bundlePath.fileSystemRepresentation, 1);
        ios_setenv("APPDIR", NSBundle.mainBundle.bundlePath.fileSystemRepresentation, 1);
        ios_setenv("PERL5LIB",
                   [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"Perl"].fileSystemRepresentation, 1);
        pthread_cleanup_push(FinishTool, call);
        if (call->toolMain) {
            if (call->resetLLVMOptions) {
                void (*resetOptions)(void) = dlsym(RTLD_DEFAULT, "_ZN4llvm2cl25ResetAllOptionOccurrencesEv");
                if (resetOptions)
                    resetOptions();
            }
            call->status = call->toolMain(call->argc, call->argv);
        } else if (call->cc1) {
            void (*resetOptions)(void) = dlsym(RTLD_DEFAULT, "_ZN4llvm2cl25ResetAllOptionOccurrencesEv");
            void (*removeHandler)(void) = dlsym(RTLD_DEFAULT, "_ZN4llvm26remove_fatal_error_handlerEv");
            if (resetOptions)
                resetOptions();
            TweakBoxLLVM14Argv arguments = {(const char *const *)(call->argv + 1), (size_t)call->argc - 1};
            call->status = call->cc1(arguments, call->argv[0], (void *)call->cc1);
            if (removeHandler)
                removeHandler();
        } else if (call->macho) {
            TweakBoxLLVM14Argv arguments = {(const char *const *)call->argv, (size_t)call->argc};
            call->status = call->macho(arguments, false, call->llvmOut, call->llvmErr) ? 0 : 1;
        } else
            call->status = call->entry(call->argc, call->argv);
        pthread_cleanup_pop(1);
        fflush(call->log);
    }
    return NULL;
}
static BOOL TweakBoxBuildRunning = NO;
BOOL TweakBoxBuildIsRunning(void) {
    NSCAssert(NSThread.isMainThread, @"Main-thread build state");
    return TweakBoxBuildRunning;
}

static int RunToolOutput(NSArray<NSString *> *arguments, FILE *input, FILE *log, FILE *errors) {
#if TARGET_OS_SIMULATOR
    // 模拟器用宿主生成的 Logos 样本走真实流水线；真机走内置 Perl。
    if ([arguments.firstObject isEqual:@"perl"] &&
        [NSProcessInfo.processInfo.arguments containsObject:@"--test-logos-preprocessed"]) {
        NSData *fixture =
            [NSData dataWithContentsOfFile:[arguments.lastObject stringByAppendingString:@".preprocessed"]];
        fprintf(errors, "SIMULATOR TEST: Logos text preprocessed by macOS Perl\n");
        return fixture && fwrite(fixture.bytes, 1, fixture.length, log) == fixture.length ? 0 : 74;
    }
#endif
    NSString *name = [arguments.firstObject isEqualToString:@"clang"]
                         ? @"clang"
                         : ([arguments.firstObject isEqualToString:@"perl"] ? @"perl" : @"lld");
    NSString *path = [NSBundle.mainBundle.privateFrameworksPath
        stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.framework/%@", name, name]];
    void *handle = dlopen(path.fileSystemRepresentation, RTLD_NOW | RTLD_GLOBAL);
    if (!handle) {
        TweakBoxLog(log, "%s\n", dlerror() ?: "unknown error");
        return 127;
    }
    ToolInvocation call = {.entry = dlsym(handle, "main"),
                           .argc = (int)arguments.count,
                           .input = input,
                           .log = log,
                           .errors = errors,
                           .status = -999};
    if ([name isEqualToString:@"clang"]) {
        call.toolMain = dlsym(handle, "tweakbox_clang_main");
        call.resetLLVMOptions = call.toolMain != NULL;
        if (!call.toolMain)
            call.cc1 = dlsym(handle, "_Z8cc1_mainN4llvm8ArrayRefIPKcEES2_Pv");
        if (!call.toolMain && !call.cc1) {
            fprintf(errors, "Missing clang entry: %s\n", dlerror() ?: "unknown error");
            return 127;
        }
        fprintf(errors, "clang entry: %s\n", call.toolMain ? "tweakbox_clang_main" : "cc1_main (LLVM 14)");
    }
    if ([name isEqualToString:@"lld"]) {
        call.toolMain = dlsym(handle, "tweakbox_lld_main");
        if (!call.toolMain) {
            call.macho = dlsym(handle, "_ZN3lld5macho4linkEN4llvm8ArrayRefIPKcEEbRNS1_11raw_ostreamES7_");
            void *(*outs)(void) = dlsym(RTLD_DEFAULT, "_ZN4llvm4outsEv");
            void *(*errs)(void) = dlsym(RTLD_DEFAULT, "_ZN4llvm4errsEv");
            if (!call.macho || !outs || !errs) {
                fprintf(errors, "Missing Mach-O linker entry\n");
                return 127;
            }
            call.llvmOut = outs();
            call.llvmErr = errs();
        }
        fprintf(errors, "lld entry: %s\n", call.toolMain ? "tweakbox_lld_main" : "macho::link (LLVM 14)");
    }
    if (!call.entry && !call.toolMain && !call.cc1 && !call.macho) {
        fprintf(errors, "Missing compiler entry: %s\n", dlerror() ?: "unknown error");
        return 127;
    }
    call.argv = calloc(arguments.count + 1, sizeof(char *));
    for (NSUInteger i = 0; i < arguments.count; i++)
        call.argv[i] = strdup(arguments[i].UTF8String);
    // 内嵌 clang/lld/perl 递归深，次线程默认栈（约 512 KB）容易溢出闪退；
    // 工具线程单独给大栈，虚拟内存按需提交，不常驻占用。
    pthread_attr_t attributes;
    pthread_attr_init(&attributes);
    pthread_attr_setstacksize(&attributes, 64 * 1024 * 1024);
    pthread_t worker;
    int creation = pthread_create(&worker, &attributes, InvokeTool, &call);
    pthread_attr_destroy(&attributes);
    if (creation == 0)
        pthread_join(worker, NULL);
    else
        call.status = creation;
    for (NSUInteger i = 0; i < arguments.count; i++)
        free(call.argv[i]);
    free(call.argv);
    return call.status;
}
static int RunTool(NSArray<NSString *> *arguments, FILE *input, FILE *log) {
    return RunToolOutput(arguments, input, log, log);
}

/// 项目内相对路径：标准化后按前缀截取，不在项目内时退回文件名，
/// 避免根目录带尾斜杠或含符号链接时按长度截取越界。
static NSString *RelativeProjectPath(NSString *root, NSString *path) {
    NSString *base = root.stringByStandardizingPath;
    NSString *full = path.stringByStandardizingPath;
    if ([full hasPrefix:[base stringByAppendingString:@"/"]])
        return [full substringFromIndex:base.length + 1];
    return path.lastPathComponent;
}
static NSString *ProjectPath(NSString *root, NSString *relative) {
    if (![relative isKindOfClass:NSString.class] || relative.isAbsolutePath)
        return nil;
    NSString *base = root.stringByStandardizingPath;
    NSString *path = [root stringByAppendingPathComponent:relative].stringByStandardizingPath;
    return [path hasPrefix:[base stringByAppendingString:@"/"]] ? path : nil;
}
#include "TweakBoxSymbolProcessing.inc"
#pragma mark - 项目配置与源码

NSDictionary *TweakBoxCompilerProjectConfig(NSString *root) {
    NSData *data = [NSData dataWithContentsOfFile:[root stringByAppendingPathComponent:@"TweakBox.json"]];
    id value = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    return [value isKindOfClass:NSDictionary.class] ? value : @{};
}
NSArray<NSString *> *TweakBoxCompilerSourcePaths(NSString *root) {
    NSDictionary *config = TweakBoxCompilerProjectConfig(root);
    NSMutableArray *paths = [NSMutableArray array];
    NSArray *names = [config[@"sources"] isKindOfClass:NSArray.class]
                         ? config[@"sources"]
                         : [[NSFileManager.defaultManager contentsOfDirectoryAtPath:root error:nil]
                               sortedArrayUsingSelector:@selector(compare:)];
    NSMutableSet *seen = [NSMutableSet new];
    for (id name in names) {
        NSString *path = [name isKindOfClass:NSString.class] ? ProjectPath(root, name) : nil;
        if (!path ||
            ![@[ @"x", @"xm", @"m", @"mm", @"c", @"cc", @"cpp", @"cxx" ]
                containsObject:path.pathExtension.lowercaseString] ||
            [seen containsObject:path])
            continue;
        BOOL directory = NO;
        if ([NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&directory] && !directory) {
            [seen addObject:path];
            [paths addObject:path];
        }
    }
    return paths;
}

#pragma mark - 构建引擎

/// 阶段进度回主线程：准备阶段（校验、Logos、SDK 解压）也要让界面
/// 看得出在动，不能只在执行编译命令时才更新。
static void TweakBoxReportStage(TweakBoxCompilerEngine *engine, NSString *label) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (engine.statusTextHandler)
            engine.statusTextHandler(label);
        if (engine.buildProgress)
            engine.buildProgress(label, 0);
    });
}

/// 取消收尾：写报告、关日志、回主线程完成回调，与失败路径同规格。
static void TweakBoxFinishCancelled(TweakBoxCompilerEngine *engine, NSString *build, FILE *log,
                                    FILE *input, NSTimeInterval startedAt,
                                    NSTimeInterval startedUptime, NSUInteger sourceCount) {
    TweakBoxLog(log, "BUILD CANCELLED\n");
    NSDictionary *report = @{
        @"success" : @NO,
        @"cancelled" : @YES,
        @"execution" : @"embedded iOS frameworks",
        @"commands" : @[],
        @"packageError" : NSLocalizedString(@"构建已取消；不复用已编译对象，下次构建将完整重新编译。", nil),
        @"sourceCount" : @(sourceCount),
        @"startedAt" : @(startedAt),
        @"finishedAt" : @(NSDate.date.timeIntervalSince1970),
        @"durationSeconds" : @(NSProcessInfo.processInfo.systemUptime - startedUptime)
    };
    TweakBoxWriteBuildReport(build, report);
    engine.lastReport = report;
    fclose(input);
    fclose(log);
    dispatch_async(dispatch_get_main_queue(), ^{
        TweakBoxBuildRunning = NO;
        TweakBoxScreenAwakeSet(NO);
        if (engine.statusTextHandler)
            engine.statusTextHandler(NSLocalizedString(@"构建已取消", nil));
        if (engine.buildCompletion)
            engine.buildCompletion(NO);
    });
}

@implementation TweakBoxCompilerEngine

- (void)build {
    if (TweakBoxBuildRunning) {
        if (self.statusTextHandler)
            self.statusTextHandler(NSLocalizedString(@"已有构建正在执行，请等待当前任务完成。", nil));
        return;
    }
    // 不清 cancelRequested：启动前点下的取消要保留到工作线程检查。
    TweakBoxBuildRunning = YES;
    self.lastPackage = nil;
    TweakBoxScreenAwakeSet(YES);
    if (self.statusTextHandler)
        self.statusTextHandler(NSLocalizedString(@"执行 IPA 内嵌编译器…\n", nil));

    // 构建目录收进项目主文件夹：容器项目的 Builds 子目录；
    // 无容器（冒烟构建等）进主文件夹隐藏区，文件根目录不散落构建文件夹。
    NSString *documents = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    NSString *projects = [documents stringByAppendingPathComponent:@"Projects"];
    NSString *container = self.importedProject.stringByDeletingLastPathComponent;
    NSString *builds = container && [TweakBoxProjectSourceRoot(container) isEqual:self.importedProject]
        ? [container stringByAppendingPathComponent:@"Builds"]
        : [projects stringByAppendingPathComponent:@".tweakbox-builds"];
    self.lastBuild =
        [builds stringByAppendingPathComponent:[@"Build-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    NSString *build = self.lastBuild;
    NSError *directoryError = nil;
    if (![NSFileManager.defaultManager createDirectoryAtPath:build
                                 withIntermediateDirectories:YES
                                                  attributes:nil
                                                       error:&directoryError]) {
        TweakBoxBuildRunning = NO;
        TweakBoxScreenAwakeSet(NO);
        if (self.statusTextHandler)
            self.statusTextHandler([NSLocalizedString(@"创建构建目录失败：", nil)
                stringByAppendingString:directoryError.localizedDescription]);
        if (self.buildCompletion)
            self.buildCompletion(NO);
        return;
    }
    NSDictionary *running = @{@"startedAt" : @(NSDate.date.timeIntervalSince1970)};
    [[NSJSONSerialization dataWithJSONObject:running options:0 error:nil]
        writeToFile:[build stringByAppendingPathComponent:@".build-in-progress.json"]
         atomically:YES];
    NSString *globalDebPattern = [NSUserDefaults.standardUserDefaults stringForKey:@"TweakBoxOutputPattern-deb"]
                                     ?: TweakBoxDefaultOutputPattern(@"deb");
    NSString *globalDylibPattern = [NSUserDefaults.standardUserDefaults stringForKey:@"TweakBoxOutputPattern-dylib"]
                                       ?: TweakBoxDefaultOutputPattern(@"dylib");
    NSTimeInterval startedAt = NSDate.date.timeIntervalSince1970;
    NSTimeInterval startedUptime = NSProcessInfo.processInfo.systemUptime;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        [[NSFileManager defaultManager] createDirectoryAtPath:build
                                  withIntermediateDirectories:YES
                                                   attributes:nil
                                                        error:nil];
        NSString *source = self.importedSource;
        if (!self.importedProject && !source) {
            source = [build stringByAppendingPathComponent:@"smoke.m"];
            [@"#import <Foundation/Foundation.h>\n@interface MobileSmoke : NSObject\n-(NSString*)message;\n@end\n@implementation MobileSmoke\n-(NSString*)message { return @\"Built inside iOS\"; }\n@end\n"
                writeToFile:source
                 atomically:YES
                   encoding:NSUTF8StringEncoding
                      error:nil];
        }
        NSString *projectDirectory = self.importedProject ?: source.stringByDeletingLastPathComponent;
        NSMutableDictionary *config =
            [TweakBoxEffectiveBuildOptions(TweakBoxCompilerProjectConfig(projectDirectory),
                                           NSUserDefaults.standardUserDefaults) mutableCopy];
        if (!self.importedProject) { // 内置冒烟源码只编 dylib，不打包
            config[@"package"] = @NO;
            config[@"exportDylib"] = @YES;
        }
        NSString *debPattern = config[@"outputPattern-deb"] ?: globalDebPattern,
                 *dylibPattern = [config[@"exportDylib"] boolValue]
                                     ? (config[@"outputPattern-dylib"] ?: globalDylibPattern)
                                     : @"{product}";
        NSMutableArray<NSString *> *projectSources = [TweakBoxCompilerSourcePaths(projectDirectory) mutableCopy];
        NSMutableArray *logosResults = [NSMutableArray array];
        NSArray *originalSources = projectSources.copy;
        NSDictionary *provenance = TweakBoxBuildProvenance(projectDirectory, originalSources, config, build);
        [[NSJSONSerialization dataWithJSONObject:provenance options:NSJSONWritingPrettyPrinted error:nil]
            writeToFile:[build stringByAppendingPathComponent:@"provenance.json"]
             atomically:YES];
        NSString *logPath = [build stringByAppendingPathComponent:@"build.log"];
        FILE *log = fopen(logPath.fileSystemRepresentation, "w+");
        TweakBoxLog(log, "BUILD STARTED — %s\n", NSDate.date.description.UTF8String);
        TweakBoxLog(log, "CACHE POLICY — incremental: unchanged sources reuse cached objects "
                         "(content + arguments + header dependencies hashed)\n");
        FILE *input = fopen("/dev/null", "r");
        if (!log || !input) {
            if (log)
                fclose(log);
            if (input)
                fclose(input);
            NSDictionary *failure = @{
                @"success" : @NO,
                @"commands" : @[],
                @"packageError" : NSLocalizedString(@"创建构建日志失败，请检查可用存储空间", nil)
            };
            TweakBoxWriteBuildReport(build, failure);
            self.lastReport = failure;
            dispatch_async(dispatch_get_main_queue(), ^{
                TweakBoxBuildRunning = NO;
                TweakBoxScreenAwakeSet(NO);
                if (self.statusTextHandler)
                    self.statusTextHandler(failure[@"packageError"]);
                if (self.buildCompletion)
                    self.buildCompletion(NO);
            });
            return;
        }
        TweakBoxReportStage(self, NSLocalizedString(@"校验工程…", nil));
        // 前置校验：空源码、libhooker 缺头文件/库、无元数据打包都在编译前明确报错。
        NSString *preflightError = nil;
        if (!projectSources.count)
            preflightError =
                NSLocalizedString(@"工程没有可编译的源码文件，请检查 TweakBox.json 的 sources 配置。", nil);
        BOOL hasLogosSource = NO;
        for (NSString *path in originalSources)
            hasLogosSource = hasLogosSource || [@[ @"x", @"xm" ] containsObject:path.pathExtension.lowercaseString];
        if (!preflightError && hasLogosSource && [config[@"logosGenerator"] isEqual:@"libhooker"]) {
            NSFileManager *fm = NSFileManager.defaultManager;
            BOOL header =
                [fm fileExistsAtPath:[projectDirectory stringByAppendingPathComponent:@"libhooker/libblackjack.h"]] ||
                [fm fileExistsAtPath:[projectDirectory
                                         stringByAppendingPathComponent:@"include/libhooker/libblackjack.h"]];
            BOOL library = NO;
            for (NSString *file in [fm contentsOfDirectoryAtPath:projectDirectory error:nil])
                library = library || [file hasPrefix:@"libblackjack."];
            if (!header || !library)
                preflightError = NSLocalizedString(
                    @"不支持 libhooker 生成器：未内置 libhooker/libblackjack.h 头文件与 libblackjack 链接库。"
                    @"请改用 MobileSubstrate 或 internal 生成器，或在工程根目录自备 libhooker/libblackjack.h 与 libblackjack 库后重试。",
                    nil);
            else if (![config[@"libraries"] containsObject:@"blackjack"])
                config[@"libraries"] = [(config[@"libraries"] ?: @[]) arrayByAddingObject:@"blackjack"];
        }
        // ios_system 初始化必读命令字典，缺失会让命令表为 nil 并在日志处抛异常闪退；
        // 资源不全时在编译前明确报错，不进工具链。
        if (!preflightError &&
            (![NSBundle.mainBundle pathForResource:@"commandDictionary" ofType:@"plist"] ||
             ![NSBundle.mainBundle pathForResource:@"commands" ofType:@"plist"]))
            preflightError = NSLocalizedString(@"构建资源不完整，请重新安装应用后再试。", nil);
        if (!preflightError && [config[@"package"] boolValue]) {
            NSUInteger plistCount = 0;
            for (NSString *file in [NSFileManager.defaultManager contentsOfDirectoryAtPath:projectDirectory
                                                                                     error:nil])
                plistCount += [file.pathExtension.lowercaseString isEqual:@"plist"];
            BOOL hasControl =
                [NSFileManager.defaultManager fileExistsAtPath:[projectDirectory stringByAppendingPathComponent:@"control"]];
            if (!hasControl || plistCount != 1)
                preflightError = NSLocalizedString(
                    @"打包需要 control 与唯一过滤 plist（目标 Bundle ID）；当前元数据不完整，已拒绝使用假目标打包。"
                    @"请在项目配置填写包标识与目标 Bundle ID 并保存，或关闭 deb 打包只构建 dylib。",
                    nil);
        }
        if (preflightError) {
            TweakBoxLog(log, "BUILD FAILED — preflight: %s\n", preflightError.UTF8String);
            NSDictionary *failure = @{
                @"success" : @NO,
                @"execution" : @"embedded iOS frameworks",
                @"commands" : @[],
                @"packageError" : preflightError,
                @"sourceCount" : @(projectSources.count),
                @"startedAt" : @(startedAt),
                @"finishedAt" : @(NSDate.date.timeIntervalSince1970)
            };
            TweakBoxWriteBuildReport(build, failure);
            self.lastReport = failure;
            fclose(input);
            fclose(log);
            dispatch_async(dispatch_get_main_queue(), ^{
                TweakBoxBuildRunning = NO;
                TweakBoxScreenAwakeSet(NO);
                if (self.statusTextHandler)
                    self.statusTextHandler(preflightError);
                if (self.buildCompletion)
                    self.buildCompletion(NO);
            });
            return;
        }
        if (self.cancelRequested) {
            TweakBoxFinishCancelled(self, build, log, input, startedAt, startedUptime,
                                    projectSources.count);
            return;
        }
        initializeEnvironment();
        setenv("SYSROOT", NSBundle.mainBundle.bundlePath.fileSystemRepresentation, 1);
        NSString *perlLib = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"Perl"];
        setenv("APPDIR", NSBundle.mainBundle.bundlePath.fileSystemRepresentation, 1);
        setenv("PERL5LIB", perlLib.UTF8String, 1);
        chdir(build.fileSystemRepresentation);
        joinMainThread = true;
        ios_switchSession((__bridge const void *)self);
        ios_setStreams(input, log, log);
        NSError *registrationError = addCommandList([[NSBundle mainBundle] pathForResource:@"commands"
                                                                                    ofType:@"plist"]);
        TweakBoxLog(log, "registration: %s\n",
                    registrationError ? TBUTF8(registrationError.description) : "OK");
        for (NSString *name in @[ @"libLLVM", @"clang", @"lld" ]) {
            NSString *path = [NSBundle.mainBundle.privateFrameworksPath
                stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.framework/%@", name, name]];
            void *handle = dlopen(path.fileSystemRepresentation, RTLD_NOW | RTLD_GLOBAL);
            TweakBoxLog(log, "%s: %s\n", name.UTF8String, handle ? "loaded" : (dlerror() ?: "unknown error"));
        }
        @try {
            TweakBoxLog(log, "commands=%s\n", TBUTF8(commandsAsString()));
        } @catch (NSException *exception) {
            TweakBoxLog(log, "commands=(unavailable: %s)\n", TBUTF8(exception.reason));
        }
        fflush(log);
        for (NSUInteger logosIndex = 0; logosIndex < originalSources.count; logosIndex++) {
            if (self.cancelRequested) {
                TweakBoxFinishCancelled(self, build, log, input, startedAt, startedUptime,
                                        projectSources.count);
                return;
            }
            NSString *original = originalSources[logosIndex];
            if (![@[ @"x", @"xm" ] containsObject:original.pathExtension.lowercaseString])
                continue;
            TweakBoxReportStage(self, [NSString stringWithFormat:NSLocalizedString(@"处理 Logos：%@", nil),
                                                                 original.lastPathComponent]);
            source = original;
            NSString *extension = [original.pathExtension.lowercaseString isEqual:@"x"] ? @"m" : @"mm";
            NSString *generated =
                [build stringByAppendingPathComponent:[NSString stringWithFormat:@"logos-%03lu.%@",
                                                                                 (unsigned long)logosIndex, extension]];
            FILE *output = fopen(generated.fileSystemRepresentation, "w");
            NSString *logos = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"logos/bin/logos.pl"];
            TweakBoxLog(log, "Perl runtime: 5.34.0; bundled iOS modules: %s\n", perlLib.UTF8String);
            // Logos 源码走 stdout、诊断走 stderr，输出文件分开。
            NSMutableArray *arguments = [NSMutableArray arrayWithObjects:@"perl", logos, nil];
            NSString *generator = config[@"logosGenerator"];
            if ([@[ @"internal", @"MobileSubstrate", @"libhooker" ] containsObject:generator])
                [arguments addObjectsFromArray:@[ @"-c", [@"generator=" stringByAppendingString:generator] ]];
            [arguments addObject:source];
            int status = output ? RunToolOutput(arguments, input, output, log) : 74;
            if (output)
                fclose(output);
            TweakBoxLog(log, "Logos exit=%d\n", status);
            NSString *originalRelative = RelativeProjectPath(projectDirectory, original);
            [logosResults addObject:@{
                @"source" : originalRelative,
                @"generated" : generated.lastPathComponent,
                @"exit" : @(status)
            }];
            if (status == 0)
                projectSources[logosIndex] = generated;
            else {
                NSDictionary *failure = @{
                    @"execution" : @"embedded iOS frameworks",
                    @"logos" : logosResults,
                    @"commands" : @[],
                    @"success" : @NO,
                    @"startedAt" : @(startedAt),
                    @"finishedAt" : @(NSDate.date.timeIntervalSince1970),
                    @"durationSeconds" : @(NSProcessInfo.processInfo.systemUptime - startedUptime)
                };
                TweakBoxWriteBuildReport(build, failure);
                TweakBoxLog(log, "BUILD FAILED — Logos exit=%d; duration=%.2fs\n", status,
                         NSProcessInfo.processInfo.systemUptime - startedUptime);
                fflush(log);
                dispatch_async(dispatch_get_main_queue(), ^{
                    TweakBoxBuildRunning = NO;
                    if (self.buildCompletion)
                        self.buildCompletion(NO);
                    if (self.statusTextHandler)
                        self.statusTextHandler(
                            NSLocalizedString(@"Logos 执行失败，请点击导出结果，保存 build.log 以便排查。", nil));
                    TweakBoxScreenAwakeSet(NO);
                });
                fclose(input);
                fclose(log);
                return;
            }
        }
        TweakBoxLog(log, NSLocalizedString(@"准备本地 SDK（首次构建或缓存清理后需要解压）\n", nil).UTF8String);
        TweakBoxReportStage(self, NSLocalizedString(@"准备 SDK（首次构建需要解压）…", nil));
        NSError *sdkError = nil;
        NSDictionary *sdkSettings = TweakBoxSDKBuildSettings();
        NSString *sdkVersion = sdkSettings[@"sdkVersion"], *minimum = sdkSettings[@"deploymentTarget"];
        NSProgress *sdkCancellation = [NSProgress progressWithTotalUnitCount:1];
        __block NSUInteger sdkReportedFiles = 0;
        NSString *sdk = TweakBoxPrepareSelectedSDK(
            NSBundle.mainBundle,
            NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject,
            sdkVersion, sdkCancellation,
                              ^(NSUInteger files) {
                                  // 解压回调很密：取消要立刻生效，
                                  // 界面文案每 100 个文件更新一次即可。
                                  if (self.cancelRequested)
                                      [sdkCancellation cancel];
                                  if (files - sdkReportedFiles >= 100) {
                                      sdkReportedFiles = files;
                                      TweakBoxReportStage(
                                          self,
                                          [NSString stringWithFormat:NSLocalizedString(
                                                                         @"解压 SDK…已处理 %lu 个文件", nil),
                                                                     (unsigned long)files]);
                                  }
            },
            &sdkError);
        if (!sdk && self.cancelRequested) {
            TweakBoxFinishCancelled(self, build, log, input, startedAt, startedUptime,
                                    projectSources.count);
            return;
        }
        NSString *cppSDK = sdk;
        BOOL hasCxxSource = NO;
        for (NSString *source in originalSources)
            hasCxxSource = hasCxxSource ||
                           [@[ @"mm", @"cc", @"cpp", @"cxx", @"xm" ]
                               containsObject:source.pathExtension.lowercaseString];
        NSString *cppSubset = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"SDK16.4"];
        if (sdk && hasCxxSource &&
            [NSFileManager.defaultManager
                fileExistsAtPath:[cppSubset stringByAppendingPathComponent:@"usr/include/c++/v1/vector"]]) {
            cppSDK = cppSubset;
            TweakBoxLog(log, "C++ headers: bundled iOS 16.4 libc++ subset\n");
        } else if (sdk && hasCxxSource) {
            // 无 16.4 libc++ 子集时不假装兼容：SDK 26 头文件配 Clang 14 有明确风险。
            TweakBoxLog(
                log,
                "warning: no bundled iOS 16.4 libc++ header subset; C++ sources will use SDK 26.0 libc++ headers "
                "with embedded Clang 14. Those headers may require a newer compiler/language features or a newer "
                "deployment target and can fail to compile or mismatch the target iOS version; compatibility is "
                "not guaranteed.\n");
        }
        if (!sdk) {
                        TweakBoxLog(log, "BUILD FAILED — SDK: %s\n", TBUTF8(sdkError.localizedDescription));
                        NSDictionary *failure = @{
                            @"success" : @NO,
                            @"execution" : @"embedded iOS frameworks",
                            @"error" : sdkError.localizedDescription ?: @"SDK preparation failed",
                            @"commands" : @[],
                            @"startedAt" : @(startedAt),
                            @"finishedAt" : @(NSDate.date.timeIntervalSince1970)
                        };
                        TweakBoxWriteBuildReport(build, failure);
                        self.lastReport = failure;
                        fclose(input);
                        fclose(log);
                        dispatch_async(dispatch_get_main_queue(), ^{
                            TweakBoxBuildRunning = NO;
                            TweakBoxScreenAwakeSet(NO);
                            if (self.statusTextHandler)
                                self.statusTextHandler(sdkError.localizedDescription);
                            if (self.buildCompletion)
                                self.buildCompletion(NO);
                        });
                        return;
        }
        TweakBoxLog(log,"SDK=%s; deployment target=%s; embedded Clang/LLD 14\n",sdkVersion.UTF8String,minimum.UTF8String);
        NSString *headers = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"ClangInclude"];
        NSString *include = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"Include"];
        NSString *vendorFrameworks = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"VendorFrameworks"];
        NSMutableArray *projectPlists = [NSMutableArray array];
        for (NSString *file in [NSFileManager.defaultManager contentsOfDirectoryAtPath:projectDirectory error:nil]) {
                        if ([file.pathExtension.lowercaseString isEqualToString:@"plist"])
                            [projectPlists addObject:file];
        }
        NSString *controlPath = [projectDirectory stringByAppendingPathComponent:@"control"];
        BOOL hasControl = [NSFileManager.defaultManager fileExistsAtPath:controlPath];
        BOOL customMetadata = hasControl || projectPlists.count > 0;
        NSString *tweakName = [config[@"productName"] isKindOfClass:NSString.class] ? config[@"productName"] : [config[@"name"] isKindOfClass:NSString.class] ? config[@"name"] : projectPlists.count == 1 ? [projectPlists.firstObject stringByDeletingPathExtension] : @"MobileTweak";
        NSString *packageControl=[NSString stringWithContentsOfFile:controlPath encoding:NSUTF8StringEncoding error:nil];
        NSArray *packageSchemes=config[@"packageSchemes"];BOOL multipleSchemes=[config[@"package"] boolValue]&&packageSchemes.count>1;NSString *packageScheme=TweakBoxPackageScheme(config,packageControl);NSString *cpu=[config[@"cpuArchitecture"] isEqual:@"arm64e"]?@"arm64e":@"arm64";
        NSDictionary *namingContext=TweakBoxOutputContext(projectDirectory,tweakName,[NSDate dateWithTimeIntervalSince1970:startedAt]);
        NSError *namingError=nil;NSString *dylibName=TweakBoxOutputFilename(dylibPattern,@"dylib",namingContext,&namingError);NSString *debName=[config[@"package"] boolValue]?TweakBoxOutputFilename(debPattern,@"deb",namingContext,&namingError):@"unused.deb";
        if(multipleSchemes&&[config[@"package"] boolValue]){
                        debName = TweakBoxVariantOutputFilename(debPattern, @"deb", namingContext, packageSchemes,
                                                             packageScheme, &namingError);}
        if(!dylibName||!debName){
                        TweakBoxLog(log, "output naming error: %s\n", TBUTF8(namingError.localizedDescription));
                        TweakBoxLog(log, "BUILD FAILED — output naming; duration=%.2fs\n",
                                 NSProcessInfo.processInfo.systemUptime - startedUptime);
                        fflush(log);
                        fclose(input);
                        fclose(log);
                        NSDictionary *failure = @{
                            @"execution" : @"embedded iOS frameworks",
                            @"success" : @NO,
                            @"commands" : @[],
                            @"outputNamingError" : namingError.localizedDescription
                                ?: NSLocalizedString(@"文件名模板有误", nil),
                            @"startedAt" : @(startedAt),
                            @"finishedAt" : @(NSDate.date.timeIntervalSince1970),
                            @"durationSeconds" : @(NSProcessInfo.processInfo.systemUptime - startedUptime)
                        };
                        TweakBoxWriteBuildReport(build, failure);
                        self.lastReport = failure;
                        dispatch_async(dispatch_get_main_queue(), ^{
                            TweakBoxBuildRunning = NO;
                            TweakBoxScreenAwakeSet(NO);
                            if (self.statusTextHandler)
                                self.statusTextHandler(namingError.localizedDescription);
                            if (self.buildCompletion)
                                self.buildCompletion(NO);
                        });
                        return;
        }
        TweakBoxLog(log,"metadata: %s; internal product: %s; output dylib: %s; output deb: %s\n",customMetadata?"project control/plist":"no package metadata (dylib only)",tweakName.UTF8String,dylibName.UTF8String,debName.UTF8String);
        TweakBoxLog(log,"package scheme=%s; CPU=%s; package enabled=%s\n",packageScheme.UTF8String,cpu.UTF8String,[config[@"package"] isEqual:@NO]?"no":"yes");
        NSMutableArray<NSArray<NSString *> *> *commands = [NSMutableArray array];
        NSMutableArray *objects = [NSMutableArray array];
        NSMutableArray *compileSources = [NSMutableArray array];
        // 增量缓存：Builds/.object-cache，存储页清项目构建结果时一并清掉。
        NSString *objectCache = [builds stringByAppendingPathComponent:@".object-cache"];
        [NSFileManager.defaultManager createDirectoryAtPath:objectCache
                               withIntermediateDirectories:YES
                                                attributes:nil
                                                     error:nil];
        NSMutableArray<NSString *> *cacheKeys = [NSMutableArray array];
        NSMutableArray<NSNumber *> *reusedObjects = [NSMutableArray array];
        NSUInteger reusedCount = 0;
        for (NSUInteger index = 0; index < projectSources.count; index++) {
                        NSString *inputSource = projectSources[index];
                        NSString *ext = inputSource.pathExtension.lowercaseString;
                        BOOL cpp = [@[ @"mm", @"cc", @"cpp", @"cxx" ] containsObject:ext];
                        BOOL objc = [@[ @"m", @"mm" ] containsObject:ext];
                        NSString *language = objc ? (cpp ? @"objective-c++" : @"objective-c") : (cpp ? @"c++" : @"c");
                        NSString *object =
                            [build stringByAppendingPathComponent:[NSString stringWithFormat:@"source-%03lu.o",
                                                                                             (unsigned long)index]];
                        NSMutableArray *arguments = [@[
                            @"clang",
                            @"-cc1",
                            @"-fdiagnostics-parseable-fixits",
                            // 日志是纯文本文件，关掉诊断颜色转义码。
                            @"-fno-color-diagnostics",
                            @"-triple",
                            [NSString stringWithFormat:@"%@-apple-ios%@", cpu, minimum],
                            @"-emit-obj",
                            @"-target-cpu",
                            [cpu isEqual:@"arm64e"] ? @"apple-a12" : @"apple-a7",
                            @"-target-feature",
                            @"+neon",
                            @"-target-feature",
                            @"+fp-armv8",
                            @"-target-abi",
                            @"darwinpcs",
                            @"-fgnuc-version=4.2.1",
                            @"-mrelocation-model",
                            @"pic",
                            @"-pic-level",
                            @"2",
                            @"-fblocks",
                            @"-isysroot",
                            sdk,
                            @"-internal-isystem",
                            headers,
                            @"-internal-isystem",
                            [sdk stringByAppendingPathComponent:@"usr/include"],
                            @"-I",
                            include,
                            @"-I",
                            projectDirectory,
                            @"-F",
                            projectDirectory,
                            @"-F",
                            [sdk stringByAppendingPathComponent:@"System/Library/Frameworks"],
                            @"-F",
                            [sdk stringByAppendingPathComponent:@"System/Library/PrivateFrameworks"]
                        ] mutableCopy];
                        // 直接调用 cc1 绕过 Darwin driver 默认值；保留帧指针与异常，
                        // 避免内置 LLD 14 错置 DWARF FDE。
                        [arguments addObjectsFromArray:@[ @"-mframe-pointer=non-leaf", @"-funwind-tables=1" ]];
                        // SDK 26 目标自动检测与内置 Clang 14 不同，显式声明 iOS 设备平台；
                        // SubFrameworks 含 UIKit 公开头引用的 UIUtilities 头文件。
                        if ([sdkVersion isEqual:@"26.0"])
                            [arguments addObjectsFromArray:@[
                                @"-DTARGET_OS_IPHONE=1", @"-DTARGET_OS_IOS=1", @"-DTARGET_OS_MAC=1",
                                @"-DTARGET_OS_OSX=0", @"-DTARGET_OS_MACCATALYST=0", @"-F",
                                [sdk stringByAppendingPathComponent:@"System/Library/SubFrameworks"]
                            ]];
                        [arguments addObjectsFromArray:@[
                            @"-I", [originalSources[index] stringByDeletingLastPathComponent], @"-I",
                            inputSource.stringByDeletingLastPathComponent, @"-internal-isystem",
                            [sdk stringByAppendingPathComponent:@"usr/include/libxml2"]
                        ]];
                        for (NSString *relative in config[@"includeDirectories"]) {
                            NSString *path = [relative isEqualToString:@"."] ? projectDirectory
                                                                             : ProjectPath(projectDirectory, relative);
                            if (path)
                                [arguments addObjectsFromArray:@[ @"-I", path ]];
                        }
                        for (NSString *define in config[@"defines"])
                            if ([define isKindOfClass:NSString.class])
                                [arguments addObjectsFromArray:@[ @"-D", define ]];
                        for (NSString *flag in config[@"warningFlags"])
                            if ([flag isKindOfClass:NSString.class] && ([flag hasPrefix:@"-W"] || [flag isEqual:@"-w"]))
                                [arguments addObject:flag];
                        NSString *prefix = ProjectPath(projectDirectory, config[@"prefixHeader"]);
                        if (prefix)
                            [arguments addObjectsFromArray:@[ @"-include", prefix ]];
                        for (NSString *relative in config[@"forcedIncludes"]) {
                            NSString *forced = ProjectPath(projectDirectory, relative);
                            if (forced)
                                [arguments addObjectsFromArray:@[ @"-include", forced ]];
                        }
                        NSString *optimization = TweakBoxResolvedOptimization(config);
                        [arguments addObjectsFromArray:@[
                            @"-debug-info-kind=standalone", @"-dwarf-version=4", @"-main-file-name",
                            inputSource.lastPathComponent
                        ]];
                        [arguments addObject:optimization];
                        if (objc) {
                            if (![config[@"objcArc"] isEqual:@NO])
                                [arguments addObject:@"-fobjc-arc"];
                            [arguments addObjectsFromArray:@[
                                [@"-fobjc-runtime=ios-" stringByAppendingString:minimum], @"-fobjc-exceptions",
                                @"-fexceptions"
                            ]];
                        }
                        NSArray *cStandards =
                            @[ @"c89", @"gnu89", @"c99", @"gnu99", @"c11", @"gnu11", @"c17", @"gnu17" ];
                        if (!cpp && [cStandards containsObject:config[@"cStandard"]])
                            [arguments addObject:[@"-std=" stringByAppendingString:config[@"cStandard"]]];
                        if (cpp) {
                            NSArray *standards = @[
                                @"c++98", @"gnu++98", @"c++11", @"gnu++11", @"c++14", @"gnu++14", @"c++17", @"gnu++17",
                                @"c++20", @"gnu++20", @"c++23", @"gnu++23"
                            ];
                            NSString *standard =
                                [standards containsObject:config[@"cxxStandard"]] ? config[@"cxxStandard"] : @"gnu++17";
                            [arguments addObjectsFromArray:@[
                                [@"-std=" stringByAppendingString:standard], @"-fcxx-exceptions", @"-fexceptions"
                            ]];
                            [arguments insertObjects:@[
                                @"-internal-isystem", [cppSDK stringByAppendingPathComponent:@"usr/include/c++/v1"]
                            ]
                                           atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(2, 2)]];
                        }
                        NSString *depFile = [object stringByAppendingString:@".d"];
                        [arguments addObjectsFromArray:@[
                            @"-dependency-file", depFile, @"-MT", object, @"-x", language, inputSource,
                            @"-o", object
                        ]];
                        // 缓存键：编译参数（去掉本次构建目录路径）+ 源文件内容。
                        // 参数含优化级别/标准/宏/SDK 路径，任一变化键就变、自动失效。
                        NSMutableArray<NSString *> *keyParts = [NSMutableArray array];
                        for (NSString *argument in arguments)
                            [keyParts addObject:[argument stringByReplacingOccurrencesOfString:build
                                                                                     withString:@"<build>"]];
                        [keyParts addObject:TweakBoxFileHash(inputSource) ?: @""];
                        NSString *cacheKey =
                            TweakBoxStringHash([keyParts componentsJoinedByString:@"\n"]);
                        [cacheKeys addObject:cacheKey];
                        NSString *cacheObject =
                            [objectCache stringByAppendingPathComponent:[cacheKey stringByAppendingString:@".o"]];
                        NSString *cacheMeta =
                            [objectCache stringByAppendingPathComponent:[cacheKey stringByAppendingString:@".json"]];
                        BOOL reuse = TweakBoxObjectCacheValid(cacheObject, cacheMeta);
                        [reusedObjects addObject:@(reuse)];
                        if (reuse)
                            reusedCount++;
                        [commands addObject:arguments];
                        [objects addObject:object];
                        [compileSources
                            addObject:RelativeProjectPath(projectDirectory, originalSources[index])];
        }
        NSMutableArray *link = [@[@"ld64.lld", @"--color-diagnostics=never", @"-dylib", @"-arch", cpu, @"-platform_version", @"ios", minimum, sdkVersion, @"-syslibroot", sdk, @"-lSystem", @"-lobjc", @"-lc++", @"-framework", @"Foundation", @"-framework", @"UIKit", @"-F", projectDirectory, @"-F", vendorFrameworks, @"-F", [sdk stringByAppendingPathComponent:@"System/Library/Frameworks"], @"-F", [sdk stringByAppendingPathComponent:@"System/Library/PrivateFrameworks"], @"-L", projectDirectory, @"-L", [sdk stringByAppendingPathComponent:@"usr/lib"], @"-rpath", [packageScheme isEqual:@"rootless"]?@"/var/jb/Library/Frameworks":[packageScheme isEqual:@"roothide"]?@"@loader_path/.jbroot/Library/Frameworks":@"/Library/Frameworks", @"-undefined", @"dynamic_lookup", @"-install_name", [NSString stringWithFormat:[packageScheme isEqual:@"roothide"]?@"@loader_path/.jbroot/Library/MobileSubstrate/DynamicLibraries/%@.dylib":@"@rpath/%@.dylib", tweakName]] mutableCopy];
        link = [TweakBoxPackageLinkArguments(link, packageScheme, vendorFrameworks, tweakName) mutableCopy];
        NSMutableArray *linkFrameworks = [NSMutableArray arrayWithArray:config[@"frameworks"] ?: @[]];
        for (NSString *framework in config[@"privateFrameworks"] ?: @[])
            if (![linkFrameworks containsObject:framework])
                [linkFrameworks addObject:framework];
        // Logos（MobileSubstrate 生成器，含默认）自动补 CydiaSubstrate 链接。
        if (hasLogosSource && ![config[@"logosGenerator"] isEqual:@"internal"] &&
            ![config[@"logosGenerator"] isEqual:@"libhooker"] && ![linkFrameworks containsObject:@"CydiaSubstrate"])
            [linkFrameworks addObject:@"CydiaSubstrate"];
        NSMutableSet *linkedFrameworks = [NSMutableSet setWithArray:@[ @"Foundation", @"UIKit" ]];
        for (NSString *framework in linkFrameworks) {
            if (![framework isKindOfClass:NSString.class] || !framework.length ||
                [linkedFrameworks containsObject:framework])
                continue;
            [linkedFrameworks addObject:framework];
            [link addObjectsFromArray:@[ @"-framework", framework ]];
        }
        NSMutableSet *linkedLibraries = [NSMutableSet new];
        for (NSString *library in config[@"libraries"] ?: @[]) {
            if (![library isKindOfClass:NSString.class] || !library.length ||
                [linkedLibraries containsObject:library])
                continue;
            [linkedLibraries addObject:library];
            [link addObject:[@"-l" stringByAppendingString:library]];
        }
        [link addObjectsFromArray:objects];
        [link addObjectsFromArray:@[@"-o", [build stringByAppendingPathComponent:dylibName]]];
        [commands addObject:link];
        TweakBoxLog(log, "source count=%lu; reused %lu cached objects, recompiling %lu, then link once\n",
                    (unsigned long)projectSources.count, (unsigned long)reusedCount,
                    (unsigned long)(projectSources.count - reusedCount));
        NSMutableArray *results = [NSMutableArray array];
        BOOL compileFailed = NO;
        for (NSArray<NSString *> *arguments in commands) {
                        if (self.cancelRequested) {
                            compileFailed = YES;
                            TweakBoxLog(log, "BUILD CANCELLED at command boundary\n");
                            break;
                        }
                        if ([arguments.firstObject isEqualToString:@"ld64.lld"] && compileFailed)
                            break;
                        NSUInteger progress = results.count;
                        NSString *label = progress < compileSources.count
                                              ? [NSString stringWithFormat:NSLocalizedString(@"编译 %lu/%lu：%@", nil),
                                                                           (unsigned long)progress + 1,
                                                                           (unsigned long)compileSources.count,
                                                                           compileSources[progress]]
                                              : NSLocalizedString(@"正在链接所有对象…", nil);
                        dispatch_async(dispatch_get_main_queue(), ^{
                            if (self.statusTextHandler)
                                self.statusTextHandler(label);
                            if (self.buildProgress)
                                self.buildProgress(label, (double)progress / MAX(1, commands.count));
                        });
                        NSString *command = [arguments componentsJoinedByString:@" "];
                        NSUInteger commandIndex = results.count;
                        BOOL reuse = commandIndex < reusedObjects.count &&
                                     reusedObjects[commandIndex].boolValue;
                        int status;
                        if (reuse) {
                            NSString *cacheObject = [objectCache
                                stringByAppendingPathComponent:[cacheKeys[commandIndex]
                                                                   stringByAppendingString:@".o"]];
                            [NSFileManager.defaultManager removeItemAtPath:objects[commandIndex] error:nil];
                            BOOL copied = [NSFileManager.defaultManager copyItemAtPath:cacheObject
                                                                               toPath:objects[commandIndex]
                                                                                error:nil];
                            status = copied ? 0 : 1;
                            TweakBoxLog(log, "\n$ %s\n(reused cached object)\n", command.UTF8String);
                        } else {
                            TweakBoxLog(log, "\n$ %s\n", command.UTF8String);
                            fflush(log);
                            status = RunTool(arguments, input, log);
                            if (status == 0 && commandIndex < cacheKeys.count) {
                                // 编译成功才写缓存：对象加依赖文件内容哈希清单。
                                NSString *cacheObject = [objectCache
                                    stringByAppendingPathComponent:[cacheKeys[commandIndex]
                                                                       stringByAppendingString:@".o"]];
                                NSString *cacheMeta = [objectCache
                                    stringByAppendingPathComponent:[cacheKeys[commandIndex]
                                                                       stringByAppendingString:@".json"]];
                                NSMutableDictionary *deps = [NSMutableDictionary dictionary];
                                for (NSString *dep in TweakBoxDependencyPaths(
                                         [objects[commandIndex] stringByAppendingString:@".d"])) {
                                    NSString *hash = TweakBoxFileHash(dep);
                                    if (hash)
                                        deps[dep] = hash;
                                }
                                [NSFileManager.defaultManager removeItemAtPath:cacheObject error:nil];
                                if (deps.count &&
                                    [NSFileManager.defaultManager copyItemAtPath:objects[commandIndex]
                                                                         toPath:cacheObject
                                                                          error:nil]) {
                                    [[NSJSONSerialization dataWithJSONObject:@{@"deps" : deps}
                                                                     options:0
                                                                       error:nil]
                                        writeToFile:cacheMeta atomically:YES];
                                }
                            }
                        }
                        TweakBoxLog(log, "\nexit=%d\n", status);
                        fflush(log);
                        NSUInteger step = results.count;
                        [results addObject:@{
                            @"command" : command,
                            @"exit" : @(status),
                            @"reusedCheckpoint" : @(reuse),
                            @"stage" : step < compileSources.count ? @"compile" : @"link",
                            @"source" : step < compileSources.count ? compileSources[step] : @"all objects"
                        }];
                        [[NSJSONSerialization dataWithJSONObject:@{
                            @"schema" : @1,
                            @"inputFingerprint" : @"unavailable",
                            @"completedCommands" : results,
                            @"cancelRequested" : @(self.cancelRequested),
                            @"objectReuse" : @(reusedCount),
                            @"note" : @"Incremental object cache in Builds/.object-cache."
                        }
                                                         options:NSJSONWritingPrettyPrinted
                                                           error:nil]
                            writeToFile:[build stringByAppendingPathComponent:@"checkpoint.json"]
                             atomically:YES];
                        if (status != 0) {
                            compileFailed = YES;
                            if (![config[@"collectErrors"] isEqual:@YES])
                                break;
                        }
        }
        // 校验链接产物确为 arm64e（旧链接器会降为 arm64），不对则拒绝打包。
        if(!compileFailed&&[cpu isEqual:@"arm64e"]){
                        NSData *linked =
                            [NSData dataWithContentsOfFile:[build stringByAppendingPathComponent:dylibName]];
                        struct mach_header_64 mh = {0};
                        if (linked.length >= sizeof(mh))
                            [linked getBytes:&mh length:sizeof(mh)];
                        if ((mh.cpusubtype & 0xffffff) != 2) {
                            compileFailed = YES;
                            TweakBoxLog(
                                log,
                                NSLocalizedString(
                                    @"error: 链接器将 arm64e 输出为 arm64，已停止打包。请在项目配置选择 arm64。\n",
                                    nil)
                                    .UTF8String);
                            [NSFileManager.defaultManager
                                removeItemAtPath:[build stringByAppendingPathComponent:dylibName]
                                           error:nil];
                        }}
        BOOL toolSuccess = !self.cancelRequested && !compileFailed && projectSources.count > 0 && results.count == commands.count && [results.lastObject[@"exit"] intValue] == 0;
        NSMutableDictionary *releaseIndexes=[NSMutableDictionary new];NSMutableArray *symbolProcessing=[NSMutableArray new];NSError *symbolError=nil;
        BOOL stripSymbols=TweakBoxShouldStripSymbols(config);
        if(toolSuccess&&stripSymbols){
                        toolSuccess = TweakBoxProcessReleaseSymbols(link, dylibName, packageScheme, build, input, log,
                                                                 releaseIndexes, symbolProcessing, &symbolError);
                        if (!toolSuccess)
                            [NSFileManager.defaultManager
                                removeItemAtPath:[build stringByAppendingPathComponent:dylibName]
                                           error:nil];}
        if(toolSuccess && !TweakBoxValidateDylibSignature([NSData dataWithContentsOfFile:[build stringByAppendingPathComponent:dylibName]], &symbolError)) {
                        toolSuccess = NO;
                        TweakBoxLog(log, NSLocalizedString(@"签名验证失败：%s\n", nil).UTF8String,
                                 TBUTF8(symbolError.localizedDescription));
                        [NSFileManager.defaultManager removeItemAtPath:[build stringByAppendingPathComponent:dylibName]
                                                                 error:nil]; }
        NSMutableDictionary *report = [@{@"execution": @"embedded iOS frameworks", @"commands": results, @"logos":logosResults, @"sourceCount":@(projectSources.count), @"success":@NO, @"projectName":tweakName,@"packageScheme":packageScheme,@"cpuArchitecture":cpu,@"sdkVersion":sdkVersion,@"deploymentTarget":minimum} mutableCopy];
        report[@"signatureVerified"]=@(toolSuccess);
        report[@"cachePolicy"]=@"incremental";report[@"objectReuse"]=@(reusedCount);report[@"stripSymbols"]=@(stripSymbols);report[@"symbolProcessing"]=symbolProcessing;if(symbolError)report[@"packageError"]=symbolError.localizedDescription;
        NSMutableArray *artifacts = [NSMutableArray arrayWithObject:dylibName];
        for (NSString *object in objects) [artifacts addObject:object.lastPathComponent];
        for (NSString *name in artifacts) {
                        NSData *data = [NSData dataWithContentsOfFile:[build stringByAppendingPathComponent:name]];
                        if (data.length >= sizeof(struct mach_header_64)) {
                            struct mach_header_64 header;
                            [data getBytes:&header length:sizeof(header)];
                            report[name] = @{
                                @"bytes" : @(data.length),
                                @"magic" : @(header.magic),
                                @"cputype" : @(header.cputype),
                                @"cpusubtype" : @(header.cpusubtype),
                                @"filetype" : @(header.filetype)
                            };
                        }
        }
        config[@"deploymentTarget"] = minimum;
        BOOL shouldPackage=[config[@"package"] boolValue];
        NSMutableArray *namedArtifacts=[NSMutableArray new],*packages=[NSMutableArray new],*variantReports=[NSMutableArray new];
        if(toolSuccess&&!shouldPackage){
                        report[@"success"] = @YES;
                        report[@"packageSkipped"] = @"Dynamic library build requested";
                        [namedArtifacts addObject:dylibName];}
        if(toolSuccess&&shouldPackage){
                        BOOL allPassed = YES;
                        for (NSString *scheme in packageSchemes) {
                            if (self.cancelRequested) {
                                allPassed = NO;
                                break;
                            }
                            NSDictionary *context = TweakBoxNamingContextForScheme(namingContext, scheme);
                            NSError *error = nil;
                            NSString *variantDylib = TweakBoxVariantOutputFilename(dylibPattern, @"dylib", context,
                                                                                packageSchemes, scheme, &error),
                                     *variantDeb = TweakBoxVariantOutputFilename(debPattern, @"deb", context,
                                                                              packageSchemes, scheme, &error);
                            if (![scheme isEqual:packageScheme]) {
                                NSString *cache = [build stringByAppendingPathComponent:@".package-link-cache"];
                                [NSFileManager.defaultManager createDirectoryAtPath:cache
                                                        withIntermediateDirectories:YES
                                                                         attributes:nil
                                                                              error:nil];
                                variantDylib = [@".package-link-cache"
                                    stringByAppendingPathComponent:[scheme stringByAppendingPathExtension:@"dylib"]];
                            } else
                                variantDylib = dylibName;
                            if (!variantDylib || !variantDeb) {
                                allPassed = NO;
                                report[@"outputNamingError"] =
                                    error.localizedDescription ?: NSLocalizedString(@"文件名无效", nil);
                                break;
                            }
                            TweakBoxLog(log, NSLocalizedString(@"\n打包目标：%s\n", nil).UTF8String, scheme.UTF8String);
                            NSMutableArray *variantLink =
                                [TweakBoxPackageLinkArguments(link, scheme, vendorFrameworks, tweakName) mutableCopy];
                            if (![scheme isEqual:packageScheme]) {
                                NSUInteger pathIndex = [variantLink indexOfObject:@"-rpath"],
                                           installIndex = [variantLink indexOfObject:@"-install_name"],
                                           outputIndex = [variantLink indexOfObject:@"-o"];
                                if (pathIndex == NSNotFound || installIndex == NSNotFound ||
                                    outputIndex == NSNotFound ||
                                    MAX(MAX(pathIndex, installIndex), outputIndex) + 1 >= variantLink.count) {
                                    allPassed = NO;
                                    report[@"packageError"] =
                                        NSLocalizedString(@"链接参数不完整", nil);
                                    break;
                                }
                                variantLink[pathIndex + 1] =
                                    [scheme isEqual:@"rootless"]   ? @"/var/jb/Library/Frameworks"
                                    : [scheme isEqual:@"roothide"] ? @"@loader_path/.jbroot/Library/Frameworks"
                                                                   : @"/Library/Frameworks";
                                variantLink[installIndex + 1] = [NSString
                                    stringWithFormat:
                                        [scheme isEqual:@"roothide"]
                                            ? @"@loader_path/.jbroot/Library/MobileSubstrate/DynamicLibraries/%@.dylib"
                                            : @"@rpath/%@.dylib",
                                        tweakName];
                                variantLink[outputIndex + 1] = [build stringByAppendingPathComponent:variantDylib];
                                TweakBoxLog(log, "$ %s\n", [variantLink componentsJoinedByString:@" "].UTF8String);
                                int status = RunTool(variantLink, input, log);
                                TweakBoxLog(log, "exit=%d\n", status);
                                [results addObject:@{
                                    @"command" : [variantLink componentsJoinedByString:@" "],
                                    @"exit" : @(status),
                                    @"stage" : [@"link-" stringByAppendingString:scheme],
                                    @"source" : @"all objects"
                                }];
                                if (status) {
                                    allPassed = NO;
                                    report[@"packageError"] =
                                        [NSLocalizedString(@"链接失败：", nil) stringByAppendingString:scheme];
                                    break;
                                }
                            }
                            if (![scheme isEqual:packageScheme] && stripSymbols &&
                                !TweakBoxProcessReleaseSymbols(variantLink, variantDylib, scheme, build, input, log,
                                                            releaseIndexes, symbolProcessing, &error)) {
                                allPassed = NO;
                                report[@"packageError"] =
                                    error.localizedDescription ?: NSLocalizedString(@"发布裁剪失败", nil);
                                [NSFileManager.defaultManager
                                    removeItemAtPath:[build stringByAppendingPathComponent:variantDylib]
                                               error:nil];
                                break;
                            }
                            NSData *dylib =
                                [NSData dataWithContentsOfFile:[build stringByAppendingPathComponent:variantDylib]];
                            if (!TweakBoxValidateDylibSignature(dylib, &error)) {
                                allPassed = NO;
                                report[@"packageError"] = error.localizedDescription;
                                TweakBoxLog(log, NSLocalizedString(@"签名验证失败：%s\n", nil).UTF8String,
                                         TBUTF8(error.localizedDescription));
                                [NSFileManager.defaultManager
                                    removeItemAtPath:[build stringByAppendingPathComponent:variantDylib]
                                               error:nil];
                                break;
                            }
                            if ([scheme isEqual:@"roothide"] && !TweakBoxNativeRootHideImage(dylib, &error)) {
                                allPassed = NO;
                                report[@"packageError"] = error.localizedDescription;
                                TweakBoxLog(log, "package error: %s\n", TBUTF8(error.localizedDescription));
                                break;
                            }
                            if (dylib && [scheme isEqual:packageScheme])
                                [namedArtifacts addObject:variantDylib];
                            NSData *deb = nil;
                            if (hasControl && projectPlists.count == 1) {
                                NSString *control = [NSString stringWithContentsOfFile:controlPath
                                                                              encoding:NSUTF8StringEncoding
                                                                                 error:&error];
                                NSData *filter = [NSData
                                    dataWithContentsOfFile:[projectDirectory
                                                               stringByAppendingPathComponent:projectPlists.firstObject]
                                                   options:0
                                                     error:&error];
                                if (control && filter) {
                                    NSString *adjusted = TweakBoxControlForScheme(control, scheme);
                                    deb = TweakBoxMakeDebPackageWithResources(dylib, tweakName, filter, adjusted,
                                                                           projectDirectory, scheme, config, &error);
                                    [adjusted writeToFile:[build stringByAppendingPathComponent:
                                                                     multipleSchemes
                                                                         ? [@"control-" stringByAppendingString:scheme]
                                                                         : @"control"]
                                               atomically:YES
                                                 encoding:NSUTF8StringEncoding
                                                    error:nil];
                                    [filter writeToFile:[build stringByAppendingPathComponent:@"filter.plist"]
                                             atomically:YES];
                                }
                            } else
                                error = [NSError
                                    errorWithDomain:@"com.tweakbox.compiler"
                                               code:5
                                           userInfo:@{
                                               NSLocalizedDescriptionKey : NSLocalizedString(
                                                   @"请在项目配置填写目标 Bundle ID，并保存 control 和过滤 plist 后构建。",
                                                   nil)
                                           }];
                            NSString *path = [build stringByAppendingPathComponent:variantDeb];
                            BOOL success = deb && [deb writeToFile:path options:NSDataWritingAtomic error:&error];
                            [variantReports addObject:@{
                                @"scheme" : scheme,
                                @"success" : @(success),
                                @"dylib" : variantDylib,
                                @"deb" : variantDeb,
                                @"signatureVerified" : @YES
                            }];
                            if (success) {
                                if ([scheme isEqual:packageScheme])
                                    self.lastPackage = path;
                                NSDictionary *entry =
                                    @{@"name" : variantDeb,
                                      @"bytes" : @(deb.length),
                                      @"scheme" : scheme};
                                [packages addObject:entry];
                                [namedArtifacts addObject:variantDeb];
                                TweakBoxLog(log, "Debian package generated: %s (%lu bytes)\n", path.UTF8String,
                                         (unsigned long)deb.length);
                            } else {
                                allPassed = NO;
                                report[@"packageError"] =
                                    error.localizedDescription ?: NSLocalizedString(@"打包失败", nil);
                                TweakBoxLog(log, "package error: %s\n", [report[@"packageError"] UTF8String]);
                                break;
                            }
                        }
                        report[@"success"] =
                            @(allPassed && packages.count == packageSchemes.count && packages.count > 0);
        }
        for (NSDictionary *entry in packages)
            if ([entry[@"scheme"] isEqual:packageScheme])
                report[@"package"] = entry;
        if (!report[@"package"] && packages.count)
            report[@"package"] = packages.firstObject;report[@"packages"]=packages;report[@"variants"]=variantReports;report[@"packageSchemes"]=packageSchemes;
        report[@"outputNaming"]=@{@"debPattern":debPattern,@"dylibPattern":dylibPattern,@"context":namingContext,@"dylib":dylibName,@"deb":debName};
        if(self.cancelRequested){
                        report[@"success"] = @NO;
                        report[@"packageError"] = NSLocalizedString(@"构建已取消；不复用已编译对象，下次构建将完整重新编译。", nil);}
        report[@"cancelled"]=@(self.cancelRequested);report[@"checkpoint"]=@"checkpoint.json";
        report[@"provenance"]=provenance;
        report[@"runtimeVerified"]=@NO;report[@"sdkSettings"]=sdkSettings;
        NSMutableArray *symbolImages=[NSMutableArray new];
        NSMutableOrderedSet *imagePaths=[NSMutableOrderedSet orderedSetWithObject:dylibName];
        for(NSDictionary *variant in variantReports)if(variant[@"dylib"])[imagePaths addObject:variant[@"dylib"]];
        for(NSString *imagePath in imagePaths){
                        NSMutableDictionary *index =
                            [(releaseIndexes[imagePath]
                                  ?: TweakBoxBinaryIndex([NSData
                                         dataWithContentsOfFile:[build stringByAppendingPathComponent:imagePath]]))
                                mutableCopy];
                        if ([index[@"uuid"] length]) {
                            index[@"file"] = imagePath;
                            [symbolImages addObject:index];
                        }}
        report[@"binaryImages"]=symbolImages;
        NSData *symbolData=[NSJSONSerialization dataWithJSONObject:@{@"schema":@1,@"images":symbolImages,@"provenance":report[@"provenance"]} options:NSJSONWritingPrettyPrinted error:nil];
        [symbolData writeToFile:[build stringByAppendingPathComponent:@"symbols.json"] atomically:YES];
        TweakBoxLog(log, NSLocalizedString(@"运行验证：尚未在宿主中验证；构建通过不代表运行无误。\n", nil).UTF8String);
        BOOL exportDylib=[config[@"exportDylib"] boolValue];report[@"exportDylib"]=@(exportDylib);
        if(!exportDylib&&shouldPackage&&[report[@"success"] boolValue]){
                        for (NSString *name in [namedArtifacts copy])
                            if ([name.pathExtension isEqual:@"dylib"]) {
                                [NSFileManager.defaultManager
                                    removeItemAtPath:[build stringByAppendingPathComponent:name]
                                               error:nil];
                                [namedArtifacts removeObject:name];
                            }
                        TweakBoxLog(log, NSLocalizedString(@"仅导出 DEB：动态库已包含在安装包中。\n", nil).UTF8String);}
        if(!exportDylib&&!shouldPackage){
                        report[@"success"] = @NO;
                        report[@"packageError"] = NSLocalizedString(@"请在构建设置至少勾选 dylib 或 deb。", nil);
                        for (NSString *name in [namedArtifacts copy]) {
                            [NSFileManager.defaultManager removeItemAtPath:[build stringByAppendingPathComponent:name]
                                                                     error:nil];
                        }
                        [namedArtifacts removeAllObjects];}
        report[@"namedArtifacts"]=namedArtifacts;
        report[@"startedAt"]=@(startedAt);
        report[@"finishedAt"]=@(NSDate.date.timeIntervalSince1970);
        report[@"durationSeconds"]=@(NSProcessInfo.processInfo.systemUptime-startedUptime);
        TweakBoxLog(log, NSLocalizedString(@"%s · %lu 个源码 · 耗时 %.2f 秒\n", nil).UTF8String,[report[@"success"] boolValue]?NSLocalizedString(@"构建成功",nil).UTF8String:NSLocalizedString(@"构建失败",nil).UTF8String,(unsigned long)projectSources.count,[report[@"durationSeconds"] doubleValue]);
        for(NSString *artifact in namedArtifacts){
                        NSDictionary *a = [NSFileManager.defaultManager
                            attributesOfItemAtPath:[build stringByAppendingPathComponent:artifact]
                                             error:nil];
                        TweakBoxLog(log, NSLocalizedString(@"生成文件：%s · %s\n", nil).UTF8String, artifact.UTF8String,
                                 [NSByteCountFormatter stringFromByteCount:a.fileSize
                                                                countStyle:NSByteCountFormatterCountStyleFile]
                                     .UTF8String);}
        TweakBoxLog(log, NSLocalizedString(@"签名状态：所有成功导出的动态库均已通过 ad-hoc 签名页哈希验证；设备加载仍需目标环境实测。\n", nil).UTF8String);
        self.lastReport = [report copy];
        TweakBoxWriteBuildReport(build, report);
        fflush(log);
        fclose(input); fclose(log);
        dispatch_async(dispatch_get_main_queue(), ^{
            TweakBoxScreenAwakeSet(NO);
            if (self.statusTextHandler) {
                self.statusTextHandler([NSString
                    stringWithFormat:NSLocalizedString(@"%@ · %lu 个源码\n日志与产物已保存，可导出完整文件。", nil),
                                     [report[@"success"] boolValue] ? NSLocalizedString(@"构建成功", nil)
                                                                    : NSLocalizedString(@"构建失败", nil),
                                     (unsigned long)projectSources.count]);
            }
            TweakBoxBuildRunning = NO;
            if (self.buildCompletion)
                self.buildCompletion([report[@"success"] boolValue]);
        });
    });
}
@end
