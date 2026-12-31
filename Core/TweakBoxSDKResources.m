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
// 缓存完整性：关键头文件/链接描述缺一即视为损坏，重新解压自愈。
static BOOL SDKCacheComplete(NSString *destination, NSString *digest, NSString *version) {
    NSFileManager *fm = NSFileManager.defaultManager;
    if (![[NSString stringWithContentsOfFile:[destination stringByAppendingPathComponent:@".complete"]
                                    encoding:NSUTF8StringEncoding
                                       error:nil] isEqual:digest])
        return NO;
    NSDictionary *settings =
        [NSDictionary dictionaryWithContentsOfFile:[destination stringByAppendingPathComponent:@"SDKSettings.plist"]];
    if (![settings[@"Version"] isEqual:version])
        return NO;
    for (NSString *relative in @[
             @"usr/include/stdio.h", @"usr/include/objc/objc.h", @"usr/include/c++/v1/vector",
             @"usr/lib/libSystem.tbd", @"usr/lib/libobjc.tbd", @"usr/lib/libc++.tbd",
             @"System/Library/Frameworks/Foundation.framework/Foundation.tbd",
             @"System/Library/Frameworks/UIKit.framework/UIKit.tbd"
         ]) {
        NSDictionary *attrs =
            [fm attributesOfItemAtPath:[destination stringByAppendingPathComponent:relative] error:nil];
        if (![attrs[NSFileType] isEqual:NSFileTypeRegular] || ![attrs[NSFileSize] unsignedLongLongValue])
            return NO;
    }
    BOOL directory = NO;
    return [fm fileExistsAtPath:[destination stringByAppendingPathComponent:@"System/Library/PrivateFrameworks"]
                    isDirectory:&directory] &&
           directory;
}
NSString *TweakBoxPrepareSelectedSDK(NSBundle *bundle, NSString *cacheRoot, NSString *version, NSError **error) {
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
        if (!TweakBoxExtractArchive([NSURL fileURLWithPath:archive], [NSURL fileURLWithPath:staging], nil, nil, nil,
                                 error)) {
            [fm removeItemAtPath:staging error:nil];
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
