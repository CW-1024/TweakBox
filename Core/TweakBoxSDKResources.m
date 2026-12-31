// TweakBoxSDKResources.m — 内置 SDK 准备与构建设置实现。
#import "TweakBoxSDKResources.h"
#import "TweakBoxArchiveImport.h"
#import <CommonCrypto/CommonDigest.h>

static NSError *SDKError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:@"com.tweakbox.sdk" code:code userInfo:@{NSLocalizedDescriptionKey : message}];
}
NSDictionary *TweakBoxSDKBuildSettings(NSDictionary *config, NSUserDefaults *defaults, NSError **error) {
    id sdk = config[@"sdkVersion"] ?: [defaults objectForKey:@"TweakBoxSDKVersion"] ?: @"26.0";
    id minimum = config[@"deploymentTarget"] ?: [defaults objectForKey:@"TweakBoxDeploymentTarget"] ?: @"15.0";
    if (![sdk isKindOfClass:NSString.class] || ![sdk isEqual:@"26.0"]) {
        if (error)
            *error = SDKError(4, NSLocalizedString(@"SDK 仅支持 iOS 26.0（已预置）", nil));
        return nil;
    }
    NSRegularExpression *versionPattern =
        [NSRegularExpression regularExpressionWithPattern:@"^[0-9]{1,2}\\.[0-9]{1,2}(?:\\.[0-9]{1,2})?$"
                                                  options:0
                                                    error:nil];
    if (![minimum isKindOfClass:NSString.class] ||
        ![versionPattern firstMatchInString:minimum options:0 range:NSMakeRange(0, [minimum length])]) {
        if (error)
            *error = SDKError(4, NSLocalizedString(@"最低系统版本格式如 15.0、16.4 或 26.0", nil));
        return nil;
    }
    if ([minimum compare:@"15.0" options:NSNumericSearch] == NSOrderedAscending ||
        [minimum compare:sdk options:NSNumericSearch] == NSOrderedDescending) {
        if (error)
            *error = SDKError(4, [NSString
                stringWithFormat:NSLocalizedString(@"最低系统版本应在 15.0 到 %@ 之间；这是当前内嵌工具链支持范围。",
                                                   nil),
                                 sdk]);
        return nil;
    }
    return @{@"sdkVersion" : sdk, @"deploymentTarget" : minimum};
}
// 内置 SDK 压缩包里的符号链接丢了链接类型：链接文件是只写着
// 目标相对路径的普通小文件（如 libSystem.tbd 里只有
// "libSystem.B.tbd"），链接器读到会报 unhandled file type，
// 头文件链接同理会让编译读到路径文本。解压后把这类文件还原为
// 指向目标的符号链接（目录链接同理，不整树复制大框架），
// 链式链接（libm -> libSystem -> libSystem.B）由系统逐级解析。
static NSString *SDKLinkStubTarget(NSString *path, NSString *root) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSDictionary *attrs = [fm attributesOfItemAtPath:path error:nil];
    if (![attrs[NSFileType] isEqual:NSFileTypeRegular])
        return nil;
    unsigned long long size = [attrs[NSFileSize] unsignedLongLongValue];
    if (!size || size > 512)
        return nil;
    NSString *ext = path.pathExtension.lowercaseString;
    if (ext.length && ![ext isEqual:@"tbd"] && ![ext isEqual:@"h"] && ![ext isEqual:@"framework"])
        return nil;
    NSString *content =
        [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    NSString *target =
        [content stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!target.length)
        return nil;
    static NSCharacterSet *allowed;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        allowed = [NSCharacterSet characterSetWithCharactersInString:
                                      @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_.-+/@"];
    });
    if ([target rangeOfCharacterFromSet:allowed.invertedSet].location != NSNotFound)
        return nil;
    NSString *resolved = [[path.stringByDeletingLastPathComponent
        stringByAppendingPathComponent:target] stringByStandardizingPath];
    if (![resolved hasPrefix:[root.stringByStandardizingPath stringByAppendingString:@"/"]] ||
        [resolved isEqual:path])
        return nil;
    // 目标与链接互为祖先会复制出环，不当链接处理。
    if ([resolved hasPrefix:[path stringByAppendingString:@"/"]] ||
        [path hasPrefix:[resolved stringByAppendingString:@"/"]])
        return nil;
    return [fm fileExistsAtPath:resolved] ? resolved : nil;
}
static BOOL RepairSDKLinks(NSString *root, NSProgress *cancellation) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSMutableArray<NSString *> *stubs = [NSMutableArray array];
    for (NSString *relative in [fm enumeratorAtPath:root]) {
        if (cancellation.cancelled)
            return NO;
        NSString *path = [root stringByAppendingPathComponent:relative];
        if (SDKLinkStubTarget(path, root))
            [stubs addObject:path];
    }
    for (NSString *stub in stubs) {
        if (cancellation.cancelled)
            return NO;
        NSString *linkText =
            [[NSString stringWithContentsOfFile:stub encoding:NSUTF8StringEncoding error:nil]
                stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!linkText.length || ![fm removeItemAtPath:stub error:nil] ||
            ![fm createSymbolicLinkAtPath:stub withDestinationPath:linkText error:nil])
            return NO;
    }
    return YES;
}
// 缓存身份：完成标记与版本对得上，内容才值得就地修复链接。
static BOOL SDKCacheIdentityMatches(NSString *destination, NSString *digest, NSString *version) {
    if (![[NSString stringWithContentsOfFile:[destination stringByAppendingPathComponent:@".complete"]
                                    encoding:NSUTF8StringEncoding
                                       error:nil] isEqual:digest])
        return NO;
    NSDictionary *settings =
        [NSDictionary dictionaryWithContentsOfFile:[destination stringByAppendingPathComponent:@"SDKSettings.plist"]];
    return [settings[@"Version"] isEqual:version];
}
// 缓存完整性：关键头文件/链接描述缺一即视为损坏，重新解压自愈。
// 链接描述还须是真 tbd 内容、pthread.h 须已还原，
// 旧缓存里未还原的链接文件先就地修复，不整包重解压。
static BOOL SDKCacheComplete(NSString *destination, NSString *digest, NSString *version) {
    NSFileManager *fm = NSFileManager.defaultManager;
    if (!SDKCacheIdentityMatches(destination, digest, version))
        return NO;
    for (NSString *relative in @[
             @"usr/include/stdio.h", @"usr/include/objc/objc.h", @"usr/include/c++/v1/vector",
             @"usr/lib/libSystem.tbd", @"usr/lib/libobjc.tbd", @"usr/lib/libc++.tbd",
             @"System/Library/Frameworks/Foundation.framework/Foundation.tbd",
             @"System/Library/Frameworks/UIKit.framework/UIKit.tbd"
         ]) {
        NSString *path = [destination stringByAppendingPathComponent:relative];
        NSDictionary *attrs = [fm attributesOfItemAtPath:path error:nil];
        if (![attrs[NSFileType] isEqual:NSFileTypeRegular] || ![attrs[NSFileSize] unsignedLongLongValue])
            return NO;
        if ([relative.pathExtension isEqual:@"tbd"]) {
            NSFileHandle *handle = [NSFileHandle fileHandleForReadingAtPath:path];
            NSData *head = [handle readDataOfLength:64];
            [handle closeFile];
            NSString *prefix = [[NSString alloc] initWithData:head encoding:NSUTF8StringEncoding];
            if (![prefix hasPrefix:@"--- !tapi-tbd"])
                return NO;
        }
    }
    NSDictionary *pthreadAttrs = [fm
        attributesOfItemAtPath:[destination stringByAppendingPathComponent:@"usr/include/pthread.h"]
                         error:nil];
    if ([pthreadAttrs[NSFileSize] unsignedLongLongValue] <= 512)
        return NO;
    BOOL directory = NO;
    return [fm fileExistsAtPath:[destination stringByAppendingPathComponent:@"System/Library/PrivateFrameworks"]
                    isDirectory:&directory] &&
           directory;
}
NSString *TweakBoxPrepareSelectedSDK(NSBundle *bundle, NSString *cacheRoot, NSString *version,
                                     NSProgress *cancellation,
                                     void (^progress)(NSUInteger files), NSError **error) {
    if (![version isEqual:@"26.0"]) {
        if (error)
            *error = SDKError(4, NSLocalizedString(@"内置 SDK 版本不受支持", nil));
        return nil;
    }
    @synchronized(NSBundle.class) {
        NSFileManager *fm = NSFileManager.defaultManager;
        NSString *stem = @"SDK26";
        NSString *archive = [bundle.bundlePath stringByAppendingPathComponent:[stem stringByAppendingString:@".zip"]];
        NSDictionary *manifest = [NSDictionary
            dictionaryWithContentsOfFile:
                [bundle.bundlePath stringByAppendingPathComponent:[stem stringByAppendingString:@"Resource.plist"]]];
        NSString *digest = manifest[@"sha256"];
        if (![digest isKindOfClass:NSString.class] || digest.length != 64 ||
            [digest rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"]
                                                .invertedSet]
                    .location != NSNotFound) {
            if (error)
                *error = SDKError(1, NSLocalizedString(@"内置 SDK 清单损坏，请重新安装软件。", nil));
            return nil;
        }
        NSString *root = [cacheRoot stringByAppendingPathComponent:@"com.tweakbox.sdk"];
        NSString *destination = [root stringByAppendingPathComponent:digest];
        if (SDKCacheComplete(destination, digest, version))
            return destination;
        // 身份对得上只是链接未还原：就地修复旧缓存，
        // 不为几十个链接文件整包重解压。
        if (SDKCacheIdentityMatches(destination, digest, version) &&
            RepairSDKLinks(destination, cancellation) &&
            SDKCacheComplete(destination, digest, version))
            return destination;
        if (cancellation.cancelled) {
            if (error)
                *error = SDKError(5, NSLocalizedString(@"构建已取消", nil));
            return nil;
        }
        // 关键文件缺失或标记不符：不沿用损坏缓存，下方重新解压并整体替换。
        NSData *data = [NSData dataWithContentsOfFile:archive options:NSDataReadingMappedIfSafe error:error];
        if (!data)
            return nil;
        unsigned char hash[CC_SHA256_DIGEST_LENGTH];
        CC_SHA256(data.bytes, (CC_LONG)data.length, hash);
        NSMutableString *actual = [NSMutableString new];
        for (NSUInteger i = 0; i < sizeof(hash); i++)
            [actual appendFormat:@"%02x", hash[i]];
        if (![actual isEqual:digest]) {
            if (error)
                *error = SDKError(2, NSLocalizedString(@"内置 SDK 校验失败，请重新安装软件。", nil));
            return nil;
        }
        if (![fm createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:error])
            return nil;
        NSString *staging =
            [root stringByAppendingPathComponent:[@".preparing-" stringByAppendingString:NSUUID.UUID.UUIDString]];
        if (!TweakBoxExtractArchive([NSURL fileURLWithPath:archive], [NSURL fileURLWithPath:staging], nil,
                                 cancellation,
                                 ^(NSUInteger files, unsigned long long bytes) {
                                     if (progress)
                                         progress(files);
                                 },
                                 error)) {
            [fm removeItemAtPath:staging error:nil];
            return nil;
        }
        if (!RepairSDKLinks(staging, cancellation)) {
            [fm removeItemAtPath:staging error:nil];
            if (error)
                *error = SDKError(3, NSLocalizedString(@"内置 SDK 缺少必要头文件。", nil));
            return nil;
        }
        BOOL ok = [digest writeToFile:[staging stringByAppendingPathComponent:@".complete"]
                           atomically:YES
                             encoding:NSUTF8StringEncoding
                                error:error] &&
                  SDKCacheComplete(staging, digest, version);
        if (!ok && error)
            *error = SDKError(3, NSLocalizedString(@"内置 SDK 缺少必要头文件。", nil));
        if (ok) {
            [fm removeItemAtPath:destination error:nil];
            ok = [fm moveItemAtPath:staging toPath:destination error:error];
        }
        if (!ok) {
            [fm removeItemAtPath:staging error:nil];
            return nil;
        }
        return destination;
    }
}
