// TweakBoxDebPackage.m — deb 打包实现。
#import "TweakBoxDebPackage.h"
#import "archive.h"
#import "archive_entry.h"

static NSError *DebError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:@"com.tweakbox.compiler" code:code userInfo:@{NSLocalizedDescriptionKey : message}];
}

static void Octal(char *field, size_t length, unsigned long long value) {
    snprintf(field, length, "%0*llo", (int)length - 1, value);
}
static void TarRecord(NSMutableData *tar, NSString *path, NSData *contents, BOOL executable, BOOL directory) {
    char header[512] = {0};
    NSString *leaf = path;
    if ([path lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 100) {
        leaf = path.lastPathComponent;
        strncpy(header + 345, path.stringByDeletingLastPathComponent.UTF8String, 154);
    }
    strncpy(header, leaf.UTF8String, 100);
    Octal(header + 100, 8, directory || executable ? 0755 : 0644);
    Octal(header + 108, 8, 0);
    Octal(header + 116, 8, 0);
    Octal(header + 124, 12, contents.length);
    Octal(header + 136, 12, 0);
    memset(header + 148, ' ', 8);
    header[156] = directory ? '5' : '0';
    memcpy(header + 257, "ustar", 5);
    memcpy(header + 263, "00", 2);
    memcpy(header + 265, "root", 4);
    memcpy(header + 297, "wheel", 5);
    unsigned checksum = 0;
    for (size_t i = 0; i < sizeof(header); i++)
        checksum += (unsigned char)header[i];
    snprintf(header + 148, 8, "%06o", checksum);
    header[155] = ' ';
    [tar appendBytes:header length:sizeof(header)];
    [tar appendData:contents];
    NSUInteger padding = (512 - contents.length % 512) % 512;
    [tar increaseLengthBy:padding];
}
static void TarEntry(NSMutableData *tar, NSString *path, NSData *contents, BOOL executable, NSMutableSet *directories) {
    // 包管理器需要显式父目录条目（父在前）；目录去重，避免重复发出。
    NSString *parent = @".";
    if (![directories containsObject:parent]) {
        TarRecord(tar, @"./", NSData.data, NO, YES);
        [directories addObject:parent];
    }
    for (NSString *component in path.stringByDeletingLastPathComponent.pathComponents) {
        if ([component isEqual:@"."])
            continue;
        parent = [parent stringByAppendingPathComponent:component];
        if (![directories containsObject:parent]) {
            // 类型 '5' 为目录；不加尾随斜杠，保证资源根目录以 ".bundle" 结尾。
            TarRecord(tar, parent, NSData.data, NO, YES);
            [directories addObject:parent];
        }
    }
    TarRecord(tar, path, contents, executable, NO);
}
static la_ssize_t GzipWrite(struct archive *archive, void *context, const void *bytes, size_t length) {
    [(__bridge NSMutableData *)context appendBytes:bytes length:length];
    return (la_ssize_t)length;
}
static NSData *GzipTar(NSData *tar, NSError **error) {
    // 用已链接的系统 libarchive 压缩，不起子进程。
    NSMutableData *compressed = [NSMutableData data];
    struct archive *writer = archive_write_new();
    struct archive_entry *entry = archive_entry_new();
    BOOL ok = writer && entry;
    if (ok)
        ok = archive_write_set_format_raw(writer) == ARCHIVE_OK &&
             archive_write_add_filter_gzip(writer) == ARCHIVE_OK &&
             archive_write_set_filter_option(writer, "gzip", "compression-level", "6") == ARCHIVE_OK &&
             archive_write_set_bytes_per_block(writer, 0) == ARCHIVE_OK &&
             archive_write_open(writer, (__bridge void *)compressed, NULL, GzipWrite, NULL) == ARCHIVE_OK;
    if (ok) {
        archive_entry_set_pathname(entry, "archive.tar");
        archive_entry_set_filetype(entry, AE_IFREG);
        archive_entry_set_perm(entry, 0644);
        archive_entry_set_size(entry, (la_int64_t)tar.length);
        ok = archive_write_header(writer, entry) == ARCHIVE_OK;
        NSUInteger offset = 0;
        while (ok && offset < tar.length) {
            NSUInteger count = MIN((NSUInteger)65536, tar.length - offset);
            la_ssize_t written = archive_write_data(writer, (const char *)tar.bytes + offset, count);
            if (written <= 0 || (NSUInteger)written > count)
                ok = NO;
            else
                offset += (NSUInteger)written;
        }
        if (ok)
            ok = archive_write_finish_entry(writer) == ARCHIVE_OK;
        if (ok)
            ok = archive_write_close(writer) == ARCHIVE_OK;
    }
    if (!ok && error)
        *error = DebError(7, NSLocalizedString(@"DEB gzip 压缩失败，未生成安装包", nil));
    if (entry)
        archive_entry_free(entry);
    if (writer)
        archive_write_free(writer);
    return ok ? compressed : nil;
}
static void ArEntry(NSMutableData *ar, const char *name, NSData *contents) {
    char header[61];
    snprintf(header, sizeof(header), "%-16s%-12d%-6d%-6d%-8o%-10llu`\n", name, 0, 0, 0, 0644,
             (unsigned long long)contents.length);
    [ar appendBytes:header length:60];
    [ar appendData:contents];
    if (contents.length % 2)
        [ar appendBytes:"\n" length:1];
}
NSString *TweakBoxPackageScheme(NSDictionary *config, NSString *control) {
    if ([@[ @"rootless", @"rootful", @"roothide" ] containsObject:config[@"packageScheme"]])
        return config[@"packageScheme"];
    for (NSString *line in [control componentsSeparatedByString:@"\n"]) {
        NSArray *parts = [line componentsSeparatedByString:@":"];
        if (parts.count == 2 && [parts[0] caseInsensitiveCompare:@"Architecture"] == NSOrderedSame) {
            NSString *arch = [parts[1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            if ([arch isEqual:@"iphoneos-arm"])
                return @"rootful";
            if ([arch isEqual:@"iphoneos-arm64e"])
                return @"roothide";
        }
    }
    return @"rootless";
}
// 规范化 control：字段名大小写/冒号前空格统一，Architecture 按方案重写且只保留一行。
NSString *TweakBoxControlForScheme(NSString *control, NSString *scheme) {
    NSString *arch = [scheme isEqual:@"rootful"]    ? @"iphoneos-arm"
                     : [scheme isEqual:@"roothide"] ? @"iphoneos-arm64e"
                                                    : @"iphoneos-arm64";
    NSDictionary *canonical = @{
        @"package" : @"Package", @"name" : @"Name", @"version" : @"Version",
        @"architecture" : @"Architecture", @"maintainer" : @"Maintainer", @"author" : @"Author",
        @"section" : @"Section", @"depends" : @"Depends", @"description" : @"Description",
        @"pre-depends" : @"Pre-Depends", @"conflicts" : @"Conflicts", @"replaces" : @"Replaces",
        @"provides" : @"Provides", @"installed-size" : @"Installed-Size", @"homepage" : @"Homepage",
        @"depiction" : @"Depiction", @"icon" : @"Icon", @"tag" : @"Tag", @"priority" : @"Priority",
        @"essential" : @"Essential", @"sileodepiction" : @"SileoDepiction"
    };
    NSMutableArray *lines = [NSMutableArray new];
    NSString *normalized = [[control ?: @"" stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"]
        stringByReplacingOccurrencesOfString:@"\r" withString:@"\n"];
    for (NSString *line in [normalized componentsSeparatedByString:@"\n"]) {
        if (!line.length)
            continue;
        if ([line hasPrefix:@" "] || [line hasPrefix:@"\t"]) { // 描述续行原样保留
            [lines addObject:line];
            continue;
        }
        NSRange colon = [line rangeOfString:@":"];
        if (colon.location == NSNotFound) {
            [lines addObject:line];
            continue;
        }
        NSString *key = [[line substringToIndex:colon.location]
            stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        NSString *value = [[line substringFromIndex:colon.location + 1]
            stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if ([key.lowercaseString isEqual:@"architecture"])
            continue; // 末尾按方案统一写入，避免重复或大小写不一致
        [lines addObject:[NSString stringWithFormat:@"%@: %@", canonical[key.lowercaseString] ?: key, value]];
    }
    [lines addObject:[@"Architecture: " stringByAppendingString:arch]];
    return [[lines componentsJoinedByString:@"\n"] stringByAppendingString:@"\n"];
}
// Depends 的 firmware 下限至少跟随 deploymentTarget（已有更高要求时保留）。
static NSString *ControlWithFirmware(NSString *control, NSDictionary *config) {
    id target = config[@"deploymentTarget"];
    if (![target isKindOfClass:NSString.class] ||
        ![target rangeOfString:@"^[0-9]{1,2}\\.[0-9]{1,2}(\\.[0-9]{1,2})?$" options:NSRegularExpressionSearch].length)
        target = [NSUserDefaults.standardUserDefaults stringForKey:@"TweakBoxDeploymentTarget"] ?: @"15.0";
    NSRegularExpression *firmware = [NSRegularExpression
        regularExpressionWithPattern:@"firmware\\s*\\(\\s*>=\\s*([0-9]+(?:\\.[0-9]+)*)\\s*\\)"
                             options:NSRegularExpressionCaseInsensitive
                               error:nil];
    NSTextCheckingResult *match =
        [firmware firstMatchInString:control options:0 range:NSMakeRange(0, control.length)];
    if (match) {
        NSString *existing = [control substringWithRange:[match rangeAtIndex:1]];
        if ([existing compare:target options:NSNumericSearch] != NSOrderedAscending)
            return control;
        return [control stringByReplacingCharactersInRange:match.range
                                                 withString:[NSString stringWithFormat:@"firmware (>= %@)", target]];
    }
    NSMutableArray *lines = [[control componentsSeparatedByString:@"\n"] mutableCopy];
    for (NSUInteger i = 0; i < lines.count; i++) {
        if ([lines[i] hasPrefix:@"Depends:"]) {
            NSString *value = [[lines[i] substringFromIndex:@"Depends:".length]
                stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            lines[i] = value.length
                           ? [NSString stringWithFormat:@"Depends: %@, firmware (>= %@)", value, target]
                           : [NSString stringWithFormat:@"Depends: firmware (>= %@)", target];
            return [lines componentsJoinedByString:@"\n"];
        }
    }
    [lines insertObject:[NSString stringWithFormat:@"Depends: firmware (>= %@)", target] atIndex:0];
    return [lines componentsJoinedByString:@"\n"];
}
NSData *TweakBoxMakeDebPackageForProject(NSData *dylib, NSString *name, NSString *bundleID, NSString *scheme,
                                      NSString *root, NSDictionary *config, NSError **error) {
    // 无真实目标 Bundle ID 时拒绝打包，不生成假目标过滤。
    if (![bundleID isKindOfClass:NSString.class] || !bundleID.length ||
        [bundleID rangeOfString:@"^[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)+$" options:NSRegularExpressionSearch].length !=
            bundleID.length) {
        if (error)
            *error = DebError(5, NSLocalizedString(
                                     @"缺少有效的目标 Bundle ID，已拒绝打包；请在项目设置填写目标并保存 control 与过滤 plist。",
                                     nil));
        return nil;
    }
    NSString *control = [NSString
        stringWithFormat:
            @"Package: local.tweakbox.%@\nName: %@\nVersion: 1.0.0\nArchitecture: iphoneos-arm64\nMaintainer: DD\nAuthor: DD\nSection: Tweaks\nDepends: mobilesubstrate\nDescription: Built with TweakBox\n",
            name.lowercaseString, name];
    NSDictionary *filter = @{@"Filter" : @{@"Bundles" : @[ bundleID ]}};
    NSData *plist = [NSPropertyListSerialization dataWithPropertyList:filter
                                                               format:NSPropertyListXMLFormat_v1_0
                                                              options:0
                                                                error:error];
    return TweakBoxMakeDebPackageWithResources(dylib, name, plist, TweakBoxControlForScheme(control, scheme), root, scheme,
                                            config, error);
}
NSData *TweakBoxMakeDebPackageWithResources(NSData *dylib, NSString *name, NSData *filterPlist, NSString *control,
                                         NSString *root, NSString *scheme, NSDictionary *config, NSError **error) {
    NSCharacterSet *bad = [[NSCharacterSet
        characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_+-."]
        invertedSet];
    if (!dylib.length || !name.length || name.length > 64 ||
        [name rangeOfCharacterFromSet:bad].location != NSNotFound) {
        if (error)
            *error = DebError(1, NSLocalizedString(@"包名或产物无效", nil));
        return nil;
    }
    id filter = filterPlist ? [NSPropertyListSerialization propertyListWithData:filterPlist
                                                                        options:NSPropertyListImmutable
                                                                         format:nil
                                                                          error:error]
                            : nil;
    if (![filter isKindOfClass:NSDictionary.class] || ![filter[@"Filter"] isKindOfClass:NSDictionary.class] ||
        ![filter[@"Filter"] count]) {
        if (error)
            *error = DebError(2, NSLocalizedString(@"过滤 plist 需要非空的 Filter 字典", nil));
        return nil;
    }
    control = ControlWithFirmware(TweakBoxControlForScheme(control ?: @"", scheme), config);
    NSMutableDictionary *fields = [NSMutableDictionary dictionary];
    for (NSString *line in [control componentsSeparatedByString:@"\n"]) {
        NSRange colon = [line rangeOfString:@":"];
        if (colon.location != NSNotFound && ![line hasPrefix:@" "] && ![line hasPrefix:@"\t"]) {
            fields[[[line substringToIndex:colon.location] lowercaseString]] =
                [[line substringFromIndex:colon.location + 1]
                    stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        }
    }
    for (NSString *key in @[ @"package", @"version", @"architecture", @"maintainer", @"description" ]) {
        if (![fields[key] length]) {
            if (error)
                *error = DebError(3, [NSLocalizedString(@"control 缺少字段：", nil) stringByAppendingString:key]);
            return nil;
        }
    }
    if ([fields[@"package"] containsString:@"_"] ||
        [fields[@"package"] rangeOfString:@"^[a-z0-9][a-z0-9+.-]*$" options:NSRegularExpressionSearch].length !=
            [fields[@"package"] length]) {
        if (error)
            *error = DebError(3, NSLocalizedString(
                                     @"control 的 Package 只能用小写字母、数字、+、-、. 且不能含下划线，请修正后重试。",
                                     nil));
        return nil;
    }
    if (![@[ @"iphoneos-arm64", @"iphoneos-arm", @"iphoneos-arm64e" ] containsObject:fields[@"architecture"]]) {
        if (error)
            *error = DebError(4, NSLocalizedString(@"Architecture 需为 iphoneos-arm64（无根）、iphoneos-arm（有根）或 iphoneos-arm64e（隐根）", nil));
        return nil;
    }
    if (![control hasSuffix:@"\n"])
        control = [control stringByAppendingString:@"\n"];
    NSMutableData *controlTar = [NSMutableData data];
    NSMutableSet *controlDirectories = [NSMutableSet set], *dataDirectories = [NSMutableSet set];
    TarEntry(controlTar, @"./control", [control dataUsingEncoding:NSUTF8StringEncoding], NO, controlDirectories);
    NSMutableData *dataTar = [NSMutableData data];
    NSString *directory = [fields[@"architecture"] isEqual:@"iphoneos-arm64"]
                              ? @"./var/jb/Library/MobileSubstrate/DynamicLibraries/"
                              : @"./Library/MobileSubstrate/DynamicLibraries/";
    NSString *base = [directory stringByAppendingString:name];
    TarEntry(dataTar, [base stringByAppendingString:@".dylib"], dylib, YES, dataDirectories);
    TarEntry(dataTar, [base stringByAppendingString:@".plist"], filterPlist, NO, dataDirectories);
    NSMutableSet *destinations = [NSMutableSet
        setWithArray:@[ [base stringByAppendingString:@".dylib"], [base stringByAppendingString:@".plist"] ]];
    NSMutableArray *entries = [NSMutableArray new];
    NSString *layout = [root stringByAppendingPathComponent:@"layout"];
    if (root && [NSFileManager.defaultManager fileExistsAtPath:layout]) {
        NSDirectoryEnumerator *enumerator = [NSFileManager.defaultManager enumeratorAtPath:layout];
        for (NSString *relative in enumerator) {
            NSDictionary *a =
                [NSFileManager.defaultManager attributesOfItemAtPath:[layout stringByAppendingPathComponent:relative]
                                                               error:nil];
            if ([a[NSFileType] isEqual:NSFileTypeDirectory])
                continue;
            [entries addObject:@{
                @"source" : [@"layout" stringByAppendingPathComponent:relative],
                @"destination" : relative
            }];
        }
    }
    id resources = config[@"resources"];
    if (resources && ![resources isKindOfClass:NSArray.class]) {
        if (error)
            *error = DebError(6, NSLocalizedString(@"resources 应为 source/destination 对象数组", nil));
        return nil;
    }
    for (id resource in resources) {
        if (![resource isKindOfClass:NSDictionary.class] || ![resource[@"source"] isKindOfClass:NSString.class] ||
            ![resource[@"destination"] isKindOfClass:NSString.class]) {
            if (error)
                *error = DebError(6, NSLocalizedString(@"资源需明确 source 和 destination", nil));
            return nil;
        }
        NSString *source = resource[@"source"], *target = resource[@"destination"],
                 *full = [root stringByAppendingPathComponent:source];
        BOOL directory = NO;
        if (![NSFileManager.defaultManager fileExistsAtPath:full isDirectory:&directory]) {
            if (error)
                *error = DebError(6, [NSLocalizedString(@"资源不存在：", nil) stringByAppendingString:source]);
            return nil;
        }
        if (directory) {
            for (NSString *relative in [NSFileManager.defaultManager enumeratorAtPath:full]) {
                NSString *f = [full stringByAppendingPathComponent:relative];
                if (![[NSFileManager.defaultManager attributesOfItemAtPath:f error:nil][NSFileType]
                        isEqual:NSFileTypeDirectory])
                    [entries addObject:@{
                        @"source" : [source stringByAppendingPathComponent:relative],
                        @"destination" : [target stringByAppendingPathComponent:relative]
                    }];
            }
        } else
            [entries addObject:resource];
    }
    unsigned long long total = 0;
    for (NSDictionary *entry in entries) {
        NSString *source = entry[@"source"], *destination = entry[@"destination"],
                 *full = [root stringByAppendingPathComponent:source];
        BOOL safe = root.length && !source.isAbsolutePath && !destination.isAbsolutePath &&
                    ![source.pathComponents containsObject:@".."] &&
                    ![destination.pathComponents containsObject:@".."] && destination.length &&
                    [full.stringByResolvingSymlinksInPath
                        hasPrefix:[root.stringByResolvingSymlinksInPath stringByAppendingString:@"/"]];
        NSDictionary *a = safe ? [NSFileManager.defaultManager attributesOfItemAtPath:full error:nil] : nil;
        if (!safe || ![a[NSFileType] isEqual:NSFileTypeRegular]) {
            if (error)
                *error = DebError(6, NSLocalizedString(@"资源路径含链接、特殊文件或超出项目", nil));
            return nil;
        }
        BOOL script = [destination hasPrefix:@"DEBIAN/"];
        if (script && [destination isEqual:@"DEBIAN/control"])
            continue;
        if (script &&
            ![@[ @"preinst", @"postinst", @"prerm", @"postrm", @"extrainst_", @"config", @"triggers", @"conffiles" ]
                containsObject:[destination substringFromIndex:7]]) {
            if (error)
                *error = DebError(6, NSLocalizedString(@"DEBIAN 中含未支持的维护文件", nil));
            return nil;
        }
        if ([destination hasPrefix:@"var/jb/"])
            destination = [destination substringFromIndex:7];
        NSString *path =
            script
                ? [@"./" stringByAppendingString:destination.lastPathComponent]
                : [([fields[@"architecture"] isEqual:@"iphoneos-arm64"] ? @"./var/jb/"
                                                                        : @"./") stringByAppendingString:destination];
        NSString *key = script ? [@"control:" stringByAppendingString:path] : path;
        NSMutableSet *directories = script ? controlDirectories : dataDirectories;
        BOOL pathConflict = [directories containsObject:path];
        for (NSString *parent = path.stringByDeletingLastPathComponent; parent.length && ![parent isEqual:@"."];
             parent = parent.stringByDeletingLastPathComponent) {
            if ([destinations containsObject:script ? [@"control:" stringByAppendingString:parent] : parent]) {
                pathConflict = YES;
                break;
            }
        }
        unsigned long long size = [a[NSFileSize] unsignedLongLongValue];
        total += size;
        if (pathConflict || [destinations containsObject:key] || size > 64 * 1024 * 1024 || total > 128 * 1024 * 1024 ||
            [path.lastPathComponent lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 100 ||
            [path.stringByDeletingLastPathComponent lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 154) {
            if (error)
                *error = DebError(6, NSLocalizedString(@"资源重复、目录与文件冲突、路径过长或超过打包限制（单文件 64 MB / 总计 128 MB）", nil));
            return nil;
        }
        [destinations addObject:key];
        NSData *contents = [NSData dataWithContentsOfFile:full options:0 error:error];
        if (!contents)
            return nil;
        TarEntry(script ? controlTar : dataTar, path, contents,
                 script || ([a[NSFilePosixPermissions] unsignedIntegerValue] & 0111),
                 script ? controlDirectories : dataDirectories);
    }
    [controlTar increaseLengthBy:1024];
    [dataTar increaseLengthBy:1024];
    NSData *controlGzip = GzipTar(controlTar, error);
    if (!controlGzip)
        return nil;
    NSData *dataGzip = GzipTar(dataTar, error);
    if (!dataGzip)
        return nil;
    NSMutableData *deb = [NSMutableData dataWithBytes:"!<arch>\n" length:8];
    ArEntry(deb, "debian-binary", [@"2.0\n" dataUsingEncoding:NSASCIIStringEncoding]);
    ArEntry(deb, "control.tar.gz", controlGzip);
    ArEntry(deb, "data.tar.gz", dataGzip);
    return deb;
}
