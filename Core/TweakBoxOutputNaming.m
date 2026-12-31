// TweakBoxOutputNaming.m — 产物命名与构建选项解析实现。
#import "TweakBoxOutputNaming.h"
#import "TweakBoxDebPackage.h"

NSString *TweakBoxDefaultOutputPattern(NSString *extension) {
    return [extension isEqual:@"deb"] ? @"{name}_{version}_{platform}-{packageArch}" : @"{name}";
}
NSDictionary<NSString *, NSString *> *TweakBoxOutputContext(NSString *root, NSString *product, NSDate *date) {
    NSString *control = [NSString stringWithContentsOfFile:[root stringByAppendingPathComponent:@"control"]
                                                  encoding:NSUTF8StringEncoding
                                                     error:nil];
    NSMutableDictionary *meta = [NSMutableDictionary new];
    for (NSString *line in [control componentsSeparatedByString:@"\n"]) {
        NSRange colon = [line rangeOfString:@":"];
        if (colon.location != NSNotFound && ![line hasPrefix:@" "] && ![line hasPrefix:@"\t"])
            meta[[[line substringToIndex:colon.location] lowercaseString]] =
                [[line substringFromIndex:colon.location + 1]
                    stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    }
    NSData *data = [NSData dataWithContentsOfFile:[root stringByAppendingPathComponent:@"TweakBox.json"]];
    id value = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    NSDictionary *config = TweakBoxEffectiveBuildOptions([value isKindOfClass:NSDictionary.class] ? value : @{},
                                                      NSUserDefaults.standardUserDefaults);
    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.dateFormat = @"yyyyMMdd";
    NSString *day = [formatter stringFromDate:date];
    formatter.dateFormat = @"HHmmss";
    NSString *time = [formatter stringFromDate:date];
    NSString *name = [meta[@"name"] length]                           ? meta[@"name"]
                     : [config[@"name"] isKindOfClass:NSString.class] ? config[@"name"]
                                                                      : product;
    NSString *scheme = TweakBoxPackageScheme(config, control);
    NSString *packageArch = [scheme isEqual:@"rootful"]    ? @"iphoneos-arm"
                            : [scheme isEqual:@"roothide"] ? @"iphoneos-arm64e"
                                                           : @"iphoneos-arm64";
    return @{
        @"name" : name ?: product,
        @"product" : product,
        @"version" : [meta[@"version"] length] ? meta[@"version"] : @"unversioned",
        @"platform" : @"iphoneos",
        @"packageArch" : [packageArch componentsSeparatedByString:@"-"].lastObject,
        @"scheme" : scheme,
        @"architecture" : packageArch,
        @"arch" : [config[@"cpuArchitecture"] isEqual:@"arm64e"] ? @"arm64e" : @"arm64",
        @"date" : day,
        @"time" : time,
        @"package" : [meta[@"package"] length] ? meta[@"package"] : @"unpackaged",
        @"author" : [meta[@"author"] length] ? meta[@"author"]
        : [meta[@"maintainer"] length]       ? meta[@"maintainer"]
                                             : @"DD"
    };
}
static NSString *InvalidOutput(NSError **error, NSString *message) {
    if (error)
        *error = [NSError errorWithDomain:@"com.tweakbox.output" code:1 userInfo:@{NSLocalizedDescriptionKey : message}];
    return nil;
}
NSString *TweakBoxOutputFilename(NSString *pattern, NSString *extension, NSDictionary<NSString *, NSString *> *context,
                              NSError **error) {
    if (![pattern isKindOfClass:NSString.class] || !pattern.length)
        return InvalidOutput(error, NSLocalizedString(@"文件名模板不能为空", nil));
    NSMutableString *name = [pattern mutableCopy];
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:@"\\{([^{}]+)\\}"
                                                                           options:0
                                                                             error:nil];
    NSArray *matches = [regex matchesInString:pattern options:0 range:NSMakeRange(0, pattern.length)];
    NSMutableCharacterSet *unsafe = [[NSCharacterSet characterSetWithCharactersInString:@"/\\:"] mutableCopy];
    [unsafe formUnionWithCharacterSet:NSCharacterSet.controlCharacterSet];
    for (NSTextCheckingResult *match in matches.reverseObjectEnumerator) {
        NSString *key = [pattern substringWithRange:[match rangeAtIndex:1]], *value = context[key];
        if (!value)
            return InvalidOutput(error, [NSLocalizedString(@"未知模板参数：", nil) stringByAppendingString:key]);
        value = [[value componentsSeparatedByCharactersInSet:unsafe] componentsJoinedByString:@"_"];
        [name replaceCharactersInRange:match.range withString:value];
    }
    if ([name rangeOfCharacterFromSet:unsafe].location != NSNotFound || [name containsString:@"{"] ||
        [name containsString:@"}"])
        return InvalidOutput(error, NSLocalizedString(@"文件名模板含路径字符、控制符或未配对的大括号", nil));
    NSString *base = [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *suffix = [@"." stringByAppendingString:extension];
    if ([base.lowercaseString hasSuffix:suffix])
        base = [base substringToIndex:base.length - suffix.length];
    if (!base.length || [base hasPrefix:@"."] || [base lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 180)
        return InvalidOutput(error, NSLocalizedString(@"文件名应为可见名称，且展开后不超过180个UTF-8字节", nil));
    return [base stringByAppendingPathExtension:extension];
}

NSDictionary *TweakBoxEffectiveBuildOptions(NSDictionary *config, NSUserDefaults *defaults) {
    NSMutableDictionary *resolved = [config mutableCopy] ?: [NSMutableDictionary new];
    // 手改 TweakBox.json 类型写错时丢弃坏值，避免构建中途因类型不符崩溃。
    for (NSString *key in @[
             @"sources", @"includeDirectories", @"defines", @"warningFlags", @"frameworks", @"privateFrameworks",
             @"libraries", @"forcedIncludes", @"importNotes"
         ]) {
        id value = resolved[key];
        if (!value)
            continue;
        if (![value isKindOfClass:NSArray.class]) {
            [resolved removeObjectForKey:key];
            continue;
        }
        NSMutableArray *strings = [NSMutableArray new];
        for (id item in value)
            if ([item isKindOfClass:NSString.class] && ![strings containsObject:item])
                [strings addObject:item];
        resolved[key] = strings;
    }
    for (NSString *key in @[
             @"name", @"productName", @"prefixHeader", @"optimization", @"logosGenerator",
             @"cStandard", @"symbolPolicy", @"packageScheme", @"cpuArchitecture"
         ])
        if (resolved[key] && ![resolved[key] isKindOfClass:NSString.class])
            [resolved removeObjectForKey:key];
    for (NSString *key in @[ @"package", @"exportDylib", @"collectErrors", @"objcArc" ])
        if (resolved[key] && ![resolved[key] isKindOfClass:NSNumber.class])
            [resolved removeObjectForKey:key];
    if (resolved[@"resources"]) {
        BOOL valid = [resolved[@"resources"] isKindOfClass:NSArray.class];
        if (valid)
            for (id resource in resolved[@"resources"])
                valid = valid && [resource isKindOfClass:NSDictionary.class] &&
                        [resource[@"source"] isKindOfClass:NSString.class] &&
                        [resource[@"destination"] isKindOfClass:NSString.class];
        if (!valid)
            [resolved removeObjectForKey:@"resources"];
    }
    if (resolved[@"logosGenerator"] &&
        ![@[ @"internal", @"MobileSubstrate", @"libhooker" ] containsObject:resolved[@"logosGenerator"]])
        [resolved removeObjectForKey:@"logosGenerator"];
    if (resolved[@"cpuArchitecture"] && ![@[ @"arm64", @"arm64e" ] containsObject:resolved[@"cpuArchitecture"]])
        [resolved removeObjectForKey:@"cpuArchitecture"];
    id exportDefault = [defaults objectForKey:@"TweakBoxExportDylib"];
    resolved[@"exportDylib"] =
        resolved[@"exportDylib"] ?: ([exportDefault isKindOfClass:NSNumber.class] ? exportDefault : @YES);
    // SDK 与最低系统已固定，旧配置里的选择键不进入有效配置。
    [resolved removeObjectForKey:@"sdkVersion"];
    [resolved removeObjectForKey:@"deploymentTarget"];
    NSString *cxx = config[@"cxxStandard"] ?: [defaults stringForKey:@"TweakBoxCxxStandard"];
    NSArray *cxxStandards = @[
        @"c++98", @"gnu++98", @"c++11", @"gnu++11", @"c++14", @"gnu++14", @"c++17", @"gnu++17", @"c++20", @"gnu++20"
    ];
    resolved[@"cxxStandard"] = [cxxStandards containsObject:cxx] ? cxx : @"gnu++17";
    id packageDefault = [defaults objectForKey:@"TweakBoxPackageEnabled"];
    resolved[@"package"] =
        resolved[@"package"] ?: ([packageDefault isKindOfClass:NSNumber.class] ? packageDefault : @YES);
    if (![resolved[@"exportDylib"] boolValue] && ![resolved[@"package"] boolValue])
        resolved[@"exportDylib"] = @YES;
    NSArray *schemes = config[@"packageSchemes"];
    if (![schemes isKindOfClass:NSArray.class]) {
        NSString *legacy = [config[@"packageScheme"] isKindOfClass:NSString.class] ? config[@"packageScheme"] : nil;
        schemes = legacy ? @[ legacy ] : [defaults arrayForKey:@"TweakBoxPackageSchemes"] ?: @[ @"rootless" ];
    }
    NSMutableArray *valid = [NSMutableArray new];
    for (NSString *scheme in @[ @"rootless", @"rootful", @"roothide" ])
        if ([schemes containsObject:scheme])
            [valid addObject:scheme];
    if (!valid.count)
        [valid addObject:@"rootless"];
    resolved[@"packageSchemes"] = valid;
    resolved[@"packageScheme"] = valid.firstObject;
    for (NSString *ext in @[ @"deb", @"dylib" ]) {
        NSString *key = [@"outputPattern-" stringByAppendingString:ext];
        NSString *pattern = [config[key] isKindOfClass:NSString.class] ? config[key] : nil;
        resolved[key] = pattern.length ? pattern
                                       : ([defaults stringForKey:[@"TweakBoxOutputPattern-" stringByAppendingString:ext]]
                                              ?: TweakBoxDefaultOutputPattern(ext));
    }
    return resolved;
}

NSDictionary *TweakBoxNamingContextForScheme(NSDictionary *context, NSString *scheme) {
    NSMutableDictionary *c = [context mutableCopy];
    c[@"platform"] = @"iphoneos";
    c[@"packageArch"] = [scheme isEqual:@"rootful"] ? @"arm" : [scheme isEqual:@"roothide"] ? @"arm64e" : @"arm64";
    c[@"scheme"] = scheme;
    c[@"architecture"] = [NSString stringWithFormat:@"%@-%@", c[@"platform"], c[@"packageArch"]];
    return c;
}
NSString *TweakBoxVariantOutputFilename(NSString *pattern, NSString *extension, NSDictionary *context, NSArray *schemes,
                                     NSString *scheme, NSError **error) {
    NSMutableSet *used = [NSMutableSet new];
    for (NSString *item in schemes) {
        NSString *base = TweakBoxOutputFilename(pattern, extension, TweakBoxNamingContextForScheme(context, item), error);
        if (!base)
            return nil;
        NSString *name = base;
        NSUInteger number = 2;
        while ([used containsObject:name.lowercaseString]) {
            name = [[base.stringByDeletingPathExtension stringByAppendingFormat:@"-%lu", (unsigned long)number++]
                stringByAppendingPathExtension:extension];
        }
        if ([name lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 190)
            return InvalidOutput(error, NSLocalizedString(@"重名编号后的文件名过长", nil));
        [used addObject:name.lowercaseString];
        if ([item isEqual:scheme])
            return name;
    }
    return InvalidOutput(error, NSLocalizedString(@"构建包类型未包含当前目标", nil));
}
