#import "TweakBoxSDKResources.h"
#import "TweakBoxArchiveImport.h"
#import <CommonCrypto/CommonDigest.h>

static NSError *SDKError(NSString *message) {
    return [NSError errorWithDomain:@"TweakBoxSDK" code:4 userInfo:@{NSLocalizedDescriptionKey : message}];
}
NSDictionary *TweakBoxSDKBuildSettings(NSDictionary *config, NSUserDefaults *defaults, NSError **error) {
    id sdk = config[@"sdkVersion"] ?: [defaults objectForKey:@"TweakBoxSDKVersion"] ?: @"26.0";
    id minimum = config[@"deploymentTarget"] ?: [defaults objectForKey:@"TweakBoxDeploymentTarget"] ?: @"15.0";
    if (![sdk isKindOfClass:NSString.class] || ![sdk isEqual:@"26.0"]) {
        if (error)
            *error = SDKError(NSLocalizedString(@"SDK 仅支持 iOS 26.0（已预置）", nil));
        return nil;
    }
    NSRegularExpression *versionPattern =
        [NSRegularExpression regularExpressionWithPattern:@"^[0-9]{1,2}\\.[0-9]{1,2}(?:\\.[0-9]{1,2})?$"
                                                  options:0
                                                    error:nil];
    if (![minimum isKindOfClass:NSString.class] ||
        ![versionPattern firstMatchInString:minimum options:0 range:NSMakeRange(0, [minimum length])]) {
        if (error)
            *error = SDKError(NSLocalizedString(@"最低系统版本格式如 15.0、16.4 或 26.0", nil));
        return nil;
    }
    if ([minimum compare:@"15.0" options:NSNumericSearch] == NSOrderedAscending ||
        [minimum compare:sdk options:NSNumericSearch] == NSOrderedDescending) {
        if (error)
            *error = SDKError([NSString
                stringWithFormat:NSLocalizedString(@"最低系统版本应在 15.0 到 %@ 之间；这是当前内嵌工具链支持范围。",
                                                   nil),
                                 sdk]);
        return nil;
    }
    return @{@"sdkVersion" : sdk, @"deploymentTarget" : minimum};
}
NSString *TweakBoxPrepareSDK(NSBundle *bundle, NSString *cacheRoot, NSError **error) {
    return TweakBoxPrepareSelectedSDK(bundle, cacheRoot, @"26.0", error);
}
NSString *TweakBoxPrepareSelectedSDK(NSBundle *bundle, NSString *cacheRoot, NSString *version, NSError **error) {
    if (![version isEqual:@"26.0"]) {
        if (error)
            *error = SDKError(NSLocalizedString(@"内置 SDK 版本不受支持", nil));
        return nil;
    }
    @synchronized(NSBundle.class) {
        NSFileManager *fm = NSFileManager.defaultManager;
        NSString *stem = @"SDK26";
        NSString *archive = [bundle.bundlePath stringByAppendingPathComponent:[stem stringByAppendingString:@".zip"]];
        BOOL optional = NO;
        NSDictionary *manifest = [NSDictionary
            dictionaryWithContentsOfFile:
                [bundle.bundlePath stringByAppendingPathComponent:[stem stringByAppendingString:@"Resource.plist"]]];
        NSString *digest = manifest[@"sha256"];
        if (![digest isKindOfClass:NSString.class] || digest.length != 64 ||
            [digest rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"]
                                                .invertedSet]
                    .location != NSNotFound) {
            if (error)
                *error = [NSError errorWithDomain:@"TweakBoxSDK"
                                             code:1
                                         userInfo:@{
                                             NSLocalizedDescriptionKey :
                                                 NSLocalizedString(@"内置 SDK 清单损坏，请重新安装软件。", nil)
                                         }];
            return nil;
        }
        NSString *root = [cacheRoot stringByAppendingPathComponent:@"TweakBoxSDK"];
        NSString *destination = [root stringByAppendingPathComponent:digest];
        NSString *marker = [destination stringByAppendingPathComponent:@".complete"];
        if ([[NSString stringWithContentsOfFile:marker encoding:NSUTF8StringEncoding error:nil] isEqual:digest] &&
            [fm fileExistsAtPath:[destination stringByAppendingPathComponent:@"usr/include/stdio.h"]])
            return destination;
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
                *error = [NSError errorWithDomain:@"TweakBoxSDK"
                                             code:2
                                         userInfo:@{
                                             NSLocalizedDescriptionKey :
                                                 NSLocalizedString(@"内置 SDK 校验失败，请重新安装软件。", nil)
                                         }];
            return nil;
        }
        if (![fm createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:error])
            return nil;
        NSString *staging =
            [root stringByAppendingPathComponent:[@"preparing-" stringByAppendingString:NSUUID.UUID.UUIDString]];
        if (!TweakBoxExtractArchive([NSURL fileURLWithPath:archive], [NSURL fileURLWithPath:staging], nil, nil, nil,
                                 error)) {
            [fm removeItemAtPath:staging error:nil];
            return nil;
        }
        NSDictionary *settings =
            [NSDictionary dictionaryWithContentsOfFile:[staging stringByAppendingPathComponent:@"SDKSettings.plist"]];
        BOOL ok = [settings[@"Version"] isEqual:version] &&
                  [fm fileExistsAtPath:[staging stringByAppendingPathComponent:@"usr/include/stdio.h"]];
        if (!ok && error)
            *error = [NSError
                errorWithDomain:@"TweakBoxSDK"
                           code:3
                       userInfo:@{NSLocalizedDescriptionKey : NSLocalizedString(@"内置 SDK 缺少必要头文件。", nil)}];
        if (ok)
            ok = [digest writeToFile:[staging stringByAppendingPathComponent:@".complete"]
                          atomically:YES
                            encoding:NSUTF8StringEncoding
                               error:error];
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

BOOL TweakBoxSDKIsInstalled(NSBundle *bundle, NSString *cacheRoot, NSString *version) {
    if (![version isEqual:@"26.0"])
        return NO;
    NSString *stem = @"SDK26";
    // Bundled SDKs are ready offline; extracted optional SDKs need a matching marker.
    if ([NSFileManager.defaultManager
            fileExistsAtPath:[bundle.bundlePath stringByAppendingPathComponent:[stem stringByAppendingString:@".zip"]]])
        return YES;
    NSDictionary *m = [NSDictionary
        dictionaryWithContentsOfFile:
            [bundle.bundlePath stringByAppendingPathComponent:[stem stringByAppendingString:@"Resource.plist"]]];
    NSString *digest = m[@"sha256"];
    if (digest.length != 64)
        return NO;
    for (NSString *base in @[ [cacheRoot stringByAppendingPathComponent:@"TweakBoxSDK"] ]) {
        NSString *root = [base stringByAppendingPathComponent:digest];
        if ([[NSString stringWithContentsOfFile:[root stringByAppendingPathComponent:@".complete"]
                                       encoding:NSUTF8StringEncoding
                                          error:nil] isEqual:digest] &&
            [NSFileManager.defaultManager
                fileExistsAtPath:[root stringByAppendingPathComponent:@"usr/include/stdio.h"]])
            return YES;
    }
    return NO;
}

BOOL TweakBoxSDKIsAvailable(NSBundle *bundle, NSString *cacheRoot, NSString *version) {
    return TweakBoxSDKIsInstalled(bundle, cacheRoot, version);
}
