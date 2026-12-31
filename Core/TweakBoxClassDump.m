// TweakBoxClassDump.m — IPA/Mach-O 头文件导出与 ZIP 打包实现。
#import "TweakBoxDocumentPresentation.h"
#import "TweakBoxClassDump.h"
#import "TweakBoxClassDumpCore.h"
#import <stdatomic.h>
#import <errno.h>
#if __has_include(<UIKit/UIKit.h>)
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "TweakBoxTaskSupport.h"
#import "TweakBoxGlassSupport.h"
#endif
#import "archive.h"
#import "archive_entry.h"

#pragma mark - 声明解析

static atomic_uint StorageDumpCount;
BOOL TweakBoxClassDumpIsActive(void) {
    return atomic_load(&StorageDumpCount) > 0;
}
static NSError *Error(NSString *s) {
    return [NSError errorWithDomain:@"com.tweakbox.classdump" code:1 userInfo:@{NSLocalizedDescriptionKey : s}];
}
static NSString *SafeName(NSString *s) {
    NSMutableString *name = [NSMutableString new];
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        [name appendFormat:@"%C", (unichar)(([NSCharacterSet.alphanumericCharacterSet characterIsMember:c] ||
                                             (c < 128 && strchr("_.+-", c)))
                                                ? c
                                                : '_')];
    }
    if (!name.length || [name isEqual:@"."] || [name isEqual:@".."])
        return @"Unknown";
    NSData *utf8 = [name dataUsingEncoding:NSUTF8StringEncoding];
    if (utf8.length <= 180)
        return name;
    uint64_t hash = 14695981039346656037ULL;
    const unsigned char *bytes = utf8.bytes;
    for (NSUInteger i = 0; i < utf8.length; i++) {
        hash ^= bytes[i];
        hash *= 1099511628211ULL;
    }
    NSString *suffix = [NSString stringWithFormat:@"-%016llx", (unsigned long long)hash];
    NSUInteger budget = 180 - [suffix lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    NSMutableString *shortName = [NSMutableString new];
    [name enumerateSubstringsInRange:NSMakeRange(0, name.length)
                             options:NSStringEnumerationByComposedCharacterSequences
                          usingBlock:^(NSString *part, NSRange range, NSRange enclosing, BOOL *stop) {
                              if ([shortName lengthOfBytesUsingEncoding:NSUTF8StringEncoding] +
                                      [part lengthOfBytesUsingEncoding:NSUTF8StringEncoding] >
                                  budget) {
                                  *stop = YES;
                                  return;
                              }
                              [shortName appendString:part];
                          }];
    return [shortName stringByAppendingString:suffix];
}
static BOOL InvalidFileName(NSError *error) {
    for (NSError *e = error; e; e = e.userInfo[NSUnderlyingErrorKey])
        if (([e.domain isEqual:NSCocoaErrorDomain] && e.code == NSFileWriteInvalidFileNameError) ||
            ([e.domain isEqual:NSPOSIXErrorDomain] && e.code == ENAMETOOLONG))
            return YES;
    return NO;
}
static NSArray *Split(NSString *text) {
    NSMutableArray *out = [NSMutableArray new];
    NSMutableString *block = nil;
    NSString *name = nil, *category = nil;
    static NSRegularExpression *r;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        r = [NSRegularExpression regularExpressionWithPattern:@"^@interface\\s+([^\\s(;]+)(?:\\s*\\(([^)]*)\\))?"
                                                      options:0
                                                        error:nil];
    });
    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        NSTextCheckingResult *m = [r firstMatchInString:line options:0 range:NSMakeRange(0, line.length)];
        if (!block && m) {
            name = [line substringWithRange:[m rangeAtIndex:1]];
            NSRange cr = [m rangeAtIndex:2];
            category = cr.location == NSNotFound ? nil : [line substringWithRange:cr];
            block = [NSMutableString new];
        }
        if (block) {
            [block appendFormat:@"%@\n", line];
            if ([[line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] isEqual:@"@end"]) {
                NSString *original = category.length ? [NSString stringWithFormat:@"%@+%@", name, category] : name;
                NSString *file = SafeName(original);
                [out addObject:@{
                    @"filename" : [file stringByAppendingPathExtension:@"h"],
                    @"original_filename" : [original stringByAppendingPathExtension:@"h"],
                    @"content" : block,
                    @"category" : @(category.length > 0)
                }];
                block = nil;
            }
        }
    }
    return out;
}
static int ReceiveDeclaration(const unsigned char *bytes, size_t length, void *context) {
    @autoreleasepool {
        BOOL (^writer)(NSData *) = (__bridge id)context;
        return writer([NSData dataWithBytesNoCopy:(void *)bytes length:length freeWhenDone:NO]) ? 1 : 0;
    }
}
static NSDictionary *Dump(NSData *data, NSString *relative, NSString *out, NSUInteger *written, NSProgress *cancel,
                          NSError **error) {
    NSString *folder = [out stringByAppendingPathComponent:relative];
    if ([NSFileManager.defaultManager fileExistsAtPath:folder]) {
        if (error)
            *error = Error(NSLocalizedString(@"IPA 中有重复导出路径，已停止以避免覆盖", nil));
        return nil;
    }
    __block NSError *writeError = nil;
    __block NSUInteger count = 0, categories = 0;
    NSUInteger initial = *written;
    NSMutableArray *renamed = [NSMutableArray new], *skipped = [NSMutableArray new];
    NSMutableSet *seen = [NSMutableSet new];
    BOOL (^writer)(NSData *) = ^BOOL(NSData *bytes) {
        if (cancel.cancelled) {
            writeError = Error(NSLocalizedString(@"已取消头文件导出", nil));
            return NO;
        }
        NSString *text = [[NSString alloc] initWithData:bytes encoding:NSUTF8StringEncoding];
        NSArray *declarations = text ? Split(text) : nil;
        if (declarations.count != 1) {
            writeError = Error(NSLocalizedString(@"解析器返回了无效声明", nil));
            return NO;
        }
        NSDictionary *d = declarations.firstObject;
        NSString *filename = d[@"filename"], *stem = filename.stringByDeletingPathExtension;
        NSUInteger occurrence = 1;
        while ([seen containsObject:filename.lowercaseString])
            filename = [NSString stringWithFormat:@"%@-%lu.h", stem, (unsigned long)++occurrence];
        if (bytes.length > 512ULL * 1024 * 1024 || *written > 512ULL * 1024 * 1024 - bytes.length) {
            writeError = Error(NSLocalizedString(@"头文件总输出超过 512 MB", nil));
            return NO;
        }
        if (!count && ![NSFileManager.defaultManager createDirectoryAtPath:folder
                                               withIntermediateDirectories:YES
                                                                attributes:nil
                                                                     error:&writeError])
            return NO;
        NSError *itemError = nil;
        if (![bytes writeToFile:[folder stringByAppendingPathComponent:filename]
                        options:NSDataWritingAtomic
                          error:&itemError]) {
            if (InvalidFileName(itemError)) {
                [skipped addObject:@{
                    @"filename" : d[@"original_filename"],
                    @"reason" : NSLocalizedString(@"文件名无效或路径过长", nil)
                }];
                return YES;
            }
            writeError = itemError;
            return NO;
        }
        if (![d[@"original_filename"] isEqual:filename])
            [renamed addObject:@{@"original" : d[@"original_filename"], @"exported" : filename}];
        [seen addObject:filename.lowercaseString];
        *written += bytes.length;
        count++;
        categories += [d[@"category"] boolValue];
        return YES;
    };
    char *rawError = NULL;
    int success =
        tf_classdump_visit_bytes(data.bytes, data.length, (__bridge void *)writer, ReceiveDeclaration, &rawError);
    NSString *reason = rawError ? @(rawError) : NSLocalizedString(@"解析失败", nil);
    tf_classdump_free(rawError);
    if (!success) {
        [NSFileManager.defaultManager removeItemAtPath:folder error:nil];
        *written = initial;
        if (writeError) {
            if (error)
                *error = writeError;
            return nil;
        }
        return @{
            @"binary" : relative,
            @"status" : [reason hasPrefix:@"ENCRYPTED"] ? @"encrypted"
            : [reason hasPrefix:@"NO_OBJC_METADATA"]    ? @"no_objc_metadata"
                                                        : @"failed",
            @"message" : reason,
            @"headers" : @0
        };
    }
    return @{
        @"binary" : relative,
        @"status" : skipped.count ? @"partial" : @"success",
        @"headers" : @(count),
        @"classes" : @(count - categories),
        @"categories" : @(categories),
        @"protocols" : @0,
        @"renamed_headers" : renamed,
        @"skipped_headers" : skipped
    };
}
static NSData *ReadImage(struct archive *a, NSData *prefix, NSUInteger cap, NSProgress *cancel) {
    NSString *path = [NSTemporaryDirectory()
        stringByAppendingPathComponent:[@"TweakBoxClassDumpImage-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    FILE *f = fopen(path.fileSystemRepresentation, "wb");
    if (!f)
        return nil;
    BOOL ok = fwrite(prefix.bytes, 1, prefix.length, f) == prefix.length;
    NSUInteger written = prefix.length;
    char buffer[65536];
    la_ssize_t n = 0;
    while (ok && !cancel.cancelled && (n = archive_read_data(a, buffer, sizeof(buffer))) > 0) {
        if ((NSUInteger)n > cap - written) {
            ok = NO;
            break;
        }
        written += n;
        ok = fwrite(buffer, 1, n, f) == (size_t)n;
    }
    if (fclose(f) != 0)
        ok = NO;
    NSData *data = ok && !cancel.cancelled && n >= 0
                       ? [NSData dataWithContentsOfFile:path options:NSDataReadingMappedAlways error:nil]
                       : nil;
    [NSFileManager.defaultManager removeItemAtPath:path error:nil];
    return data;
}
static NSString *Clean(NSString *p) {
    if (p.isAbsolutePath || [p containsString:@"\\"] || [p.pathComponents containsObject:@".."] ||
        [p rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound)
        return nil;
    NSMutableArray *parts = [NSMutableArray new];
    for (NSString *s in p.pathComponents)
        if (![s isEqual:@"."] && s.length)
            [parts addObject:s];
    return [parts componentsJoinedByString:@"/"];
}
static BOOL Mach(NSData *d) {
    if (d.length < 4)
        return NO;
    uint32_t m;
    memcpy(&m, d.bytes, 4);
    return m == 0xfeedfacf || m == 0xbebafeca || m == 0xbfbafeca;
}
#pragma mark - 镜像遍历与导出

static NSDictionary *ClassDumpInternal(NSString *input, NSString *output, NSProgress *cancel,
                                       void (^progress)(double, NSString *), NSError *__strong *error) {
    NSError *systemError = nil;
    NSFileManager *fm = NSFileManager.defaultManager;
    NSDictionary *attrs = [fm attributesOfItemAtPath:input error:&systemError];
    BOOL bundleDirectory = [attrs[NSFileType] isEqual:NSFileTypeDirectory] &&
                           [@[ @"app", @"framework", @"appex", @"bundle" ]
                               containsObject:input.pathExtension.lowercaseString];
    if ((!bundleDirectory && ![attrs[NSFileType] isEqual:NSFileTypeRegular]) ||
        (!bundleDirectory &&
         [attrs[NSFileSize] unsignedLongLongValue] > 4ULL * 1024 * 1024 * 1024)) {
        if (error && !*error)
            *error = Error(NSLocalizedString(@"请选择 4 GB 内的 IPA / Mach-O 文件或应用包", nil));
        return nil;
    }
    if ([fm fileExistsAtPath:output]) {
        if (error)
            *error = Error(NSLocalizedString(@"输出目录已存在，请创建新的导出目录", nil));
        return nil;
    }
    if (![fm createDirectoryAtPath:output withIntermediateDirectories:YES attributes:nil error:&systemError]) {
        if (error && !*error)
            *error = systemError;
        return nil;
    }
    NSMutableArray *results = [NSMutableArray new];
    NSUInteger written = 0;
    BOOL ok = YES;
    unsigned long long total = 0;
    if ([@[ @"ipa", @"tipa" ] containsObject:input.pathExtension.lowercaseString]) {
        struct archive *a = archive_read_new();
        archive_read_support_format_zip(a);
        archive_read_support_filter_none(a);
        if (archive_read_open_filename(a, input.fileSystemRepresentation, 65536) != ARCHIVE_OK) {
            ok = NO;
            if (error)
                *error = Error(NSLocalizedString(@"IPA 压缩包损坏或读取失败", nil));
        }
        struct archive_entry *e;
        int state = ARCHIVE_EOF;
        NSUInteger entries = 0;
        while (ok && (state = archive_read_next_header(a, &e)) == ARCHIVE_OK) {
            @autoreleasepool {
                if (cancel.cancelled) {
                    ok = NO;
                    if (error)
                        *error = Error(NSLocalizedString(@"已取消头文件导出", nil));
                    break;
                }
                if (++entries > 200000) {
                    ok = NO;
                    if (error)
                        *error = Error(NSLocalizedString(@"IPA 项目数量超过 200000 上限", nil));
                    break;
                }
                const char *raw = archive_entry_pathname_utf8(e);
                if (!raw)
                    raw = archive_entry_pathname(e);
                NSString *path = raw ? [[NSString alloc] initWithUTF8String:raw] : nil;
                path = path ? Clean(path) : nil;
                if (!path) {
                    ok = NO;
                    if (error)
                        *error = Error(NSLocalizedString(@"IPA 含无效路径，已停止解析", nil));
                    break;
                }
                NSArray *parts = path.pathComponents;
                BOOL main = parts.count == 3 && [parts[0] isEqual:@"Payload"] && [parts[1] hasSuffix:@".app"];
                BOOL framework = parts.count == 5 && [parts[0] isEqual:@"Payload"] && [parts[1] hasSuffix:@".app"] &&
                                 [parts[2] isEqual:@"Frameworks"] && [parts[3] hasSuffix:@".framework"] &&
                                 [[parts[3] stringByDeletingPathExtension] isEqual:parts[4]];
                BOOL library = parts.count == 4 && [parts[0] isEqual:@"Payload"] && [parts[1] hasSuffix:@".app"] &&
                               [parts[2] isEqual:@"Frameworks"] && [parts[3] hasSuffix:@".dylib"];
                BOOL nested = parts.count > 3 && [parts[0] isEqual:@"Payload"] && [parts[1] hasSuffix:@".app"] &&
                              ([parts containsObject:@"Frameworks"] || [parts containsObject:@"PlugIns"] ||
                               [path.pathExtension.lowercaseString isEqual:@"dylib"]);
                if (!main && !framework && !library && !nested) {
                    archive_read_data_skip(a);
                    continue;
                }
                if (archive_entry_filetype(e) != AE_IFREG) {
                    archive_read_data_skip(a);
                    continue;
                }
                unsigned char prefix[4];
                la_ssize_t prefixSize = archive_read_data(a, prefix, 4);
                NSData *magic = prefixSize == 4 ? [NSData dataWithBytes:prefix length:4] : nil;
                if (!Mach(magic)) {
                    archive_read_data_skip(a);
                    continue;
                }
                la_int64_t size = archive_entry_size(e);
                if (size < 0 || size > 4ULL * 1024 * 1024 * 1024) {
                    if (main || framework || library) {
                        [results addObject:@{
                            @"binary" : path,
                            @"status" : @"skipped",
                            @"message" : NSLocalizedString(@"单个二进制超过 4 GB", nil),
                            @"headers" : @0
                        }];
                    }
                    archive_read_data_skip(a);
                    continue;
                }
                NSData *data = ReadImage(a, magic, 4ULL * 1024 * 1024 * 1024, cancel);
                if (!data) {
                    ok = NO;
                    if (error)
                        *error = Error(NSLocalizedString(@"IPA 条目读取失败、超出限制或已取消", nil));
                    break;
                }
                if (results.count >= 512 || total + data.length > 8ULL * 1024 * 1024 * 1024) {
                    ok = NO;
                    if (error)
                        *error = Error(NSLocalizedString(@"待解析镜像超过 512 个或合计 8 GB", nil));
                    break;
                }
                total += data.length;
                NSString *relative = main ? [@"Main" stringByAppendingPathComponent:SafeName(parts.lastObject)]
                                          : [@"Frameworks" stringByAppendingPathComponent:SafeName(parts[3])];
                if (!main && !framework && !library) {
                    relative = @"Images";
                    for (NSString *component in [parts subarrayWithRange:NSMakeRange(2, parts.count - 2)])
                        relative = [relative stringByAppendingPathComponent:SafeName(component)];
                }
                if (progress)
                    progress(
                        MIN(.95, (double)archive_filter_bytes(a, -1) / MAX(1, [attrs[NSFileSize] doubleValue])),
                        [NSString stringWithFormat:NSLocalizedString(@"正在解析 %@", nil), path.lastPathComponent]);
                NSDictionary *r = Dump(data, relative, output, &written, cancel, &systemError);
                if (!r) {
                    if (error)
                        *error = systemError;
                    ok = NO;
                    break;
                }
                [results addObject:r];
            }
        }
        if (ok && state != ARCHIVE_EOF) {
            ok = NO;
            if (error)
                *error = Error(NSLocalizedString(@"IPA 归档损坏，解析未完成", nil));
        }
        archive_read_free(a);
    } else if (bundleDirectory) {
        // bundle 目录（.app/.framework/.appex/.bundle）：递归找 Mach-O
        // 镜像（根目录主程序、嵌套 framework/appex 二进制、dylib），
        // 按相对路径导出；符号链接与非 Mach-O 文件跳过。
        NSMutableSet *usedRelatives = [NSMutableSet new];
        for (NSString *relativePath in [fm enumeratorAtPath:input]) {
            @autoreleasepool {
                if (cancel.cancelled) {
                    ok = NO;
                    if (error)
                        *error = Error(NSLocalizedString(@"已取消头文件导出", nil));
                    break;
                }
                NSString *full = [input stringByAppendingPathComponent:relativePath];
                if ([fm destinationOfSymbolicLinkAtPath:full error:nil])
                    continue;
                NSDictionary *fileAttrs = [fm attributesOfItemAtPath:full error:nil];
                if (![fileAttrs[NSFileType] isEqual:NSFileTypeRegular])
                    continue;
                // 只看无扩展名主程序与 dylib，魔数校验兜底，
                // 脚本与资源文件不会误入。
                NSString *ext = relativePath.pathExtension.lowercaseString;
                if (ext.length && ![ext isEqual:@"dylib"])
                    continue;
                unsigned long long fileSize = [fileAttrs[NSFileSize] unsignedLongLongValue];
                if (!fileSize || fileSize > 4ULL * 1024 * 1024 * 1024)
                    continue;
                NSFileHandle *handle = [NSFileHandle fileHandleForReadingAtPath:full];
                NSData *magic = [handle readDataOfLength:4];
                [handle closeFile];
                if (!Mach(magic))
                    continue;
                if (results.count >= 512 || total + fileSize > 8ULL * 1024 * 1024 * 1024) {
                    ok = NO;
                    if (error)
                        *error = Error(NSLocalizedString(@"待解析镜像超过 512 个或合计 8 GB", nil));
                    break;
                }
                NSData *data = [NSData dataWithContentsOfFile:full
                                                      options:NSDataReadingMappedIfSafe
                                                        error:&systemError];
                if (!data) {
                    ok = NO;
                    if (error)
                        *error = Error(NSLocalizedString(@"应用包条目读取失败或已取消", nil));
                    break;
                }
                total += data.length;
                NSString *relative;
                if (relativePath.pathComponents.count == 1) {
                    relative = [@"Main" stringByAppendingPathComponent:SafeName(relativePath)];
                } else {
                    relative = @"Images";
                    for (NSString *component in relativePath.pathComponents)
                        relative = [relative stringByAppendingPathComponent:SafeName(component)];
                }
                NSString *baseRelative = relative;
                NSUInteger occurrence = 1;
                while ([usedRelatives containsObject:relative.lowercaseString])
                    relative = [NSString stringWithFormat:@"%@-%lu", baseRelative, (unsigned long)++occurrence];
                [usedRelatives addObject:relative.lowercaseString];
                if (progress)
                    progress(.5, [NSString stringWithFormat:NSLocalizedString(@"正在解析 %@", nil),
                                                           relativePath.lastPathComponent]);
                NSDictionary *r = Dump(data, relative, output, &written, cancel, &systemError);
                if (!r) {
                    if (error)
                        *error = systemError;
                    ok = NO;
                    break;
                }
                [results addObject:r];
            }
        }
    } else {
        NSData *data = [NSData dataWithContentsOfFile:input options:NSDataReadingMappedIfSafe error:&systemError];
        if (!data || !Mach(data)) {
            ok = NO;
            if (error && !*error)
                *error = Error(NSLocalizedString(@"未识别为 ARM64 Mach-O 或 IPA", nil));
        } else {
            if (progress)
                progress(.3, NSLocalizedString(@"正在解析 Mach-O 元数据", nil));
            NSDictionary *r = Dump(data, [@"Main" stringByAppendingPathComponent:SafeName(input.lastPathComponent)],
                                   output, &written, cancel, &systemError);
            if (r)
                [results addObject:r];
            else
                ok = NO;
        }
    }
    NSUInteger headers = 0;
    for (NSDictionary *r in results)
        headers += [r[@"headers"] unsignedIntegerValue];
    if (ok && !headers) {
        ok = NO;
        if (error) {
            BOOL encrypted = NO;
            for (NSDictionary *r in results)
                encrypted |= [r[@"status"] isEqual:@"encrypted"];
            *error = Error(
                encrypted
                    ? NSLocalizedString(@"所选镜像含 cryptid 加密标记，请提供已解密的 IPA；本工具不解密应用。", nil)
                    : NSLocalizedString(
                          @"没有恢复出 Objective-C 声明；镜像可能仅含 Swift、已裁剪元数据，或架构不受支持。", nil));
        }
    }
    if (!ok) {
        [fm removeItemAtPath:output error:nil];
        {
            if (error && !*error)
                *error = systemError;
            return nil;
        }
    }
    NSUInteger incomplete = 0, skippedHeaders = 0;
    for (NSDictionary *r in results) {
        if ([@[ @"failed", @"skipped", @"encrypted", @"partial", @"no_objc_metadata" ] containsObject:r[@"status"]])
            incomplete++;
        skippedHeaders += [r[@"skipped_headers"] count];
    }
    NSDictionary *index = @{
        @"incompleteImages" : @(incomplete),
        @"partial" : @(incomplete > 0 || skippedHeaders > 0),
        @"backend" : @"TweakBox class-dump",
        @"parserRevision" : @97,
        @"input" : input.lastPathComponent,
        @"headers" : @(headers),
        @"skippedHeaders" : @(skippedHeaders),
        @"bytes" : @(written),
        @"binaries" : results,
        @"limitations" : NSLocalizedString(
            @"从 Objective-C 元数据恢复声明，不包含方法实现。独立 protocol 声明和纯 Swift 类型暂未导出；加密镜像会跳过。",
            nil),
        @"created" : @(NSDate.date.timeIntervalSince1970)
    };
    NSData *json = [NSJSONSerialization dataWithJSONObject:index options:NSJSONWritingPrettyPrinted error:&systemError];
    if (!json || ![json writeToFile:[output stringByAppendingPathComponent:@"index.json"]
                            options:NSDataWritingAtomic
                              error:&systemError]) {
        [fm removeItemAtPath:output error:nil];
        {
            if (error && !*error)
                *error = systemError;
            return nil;
        }
    }
    if (progress)
        progress(1, NSLocalizedString(@"头文件导出完成", nil));
    return index;
}
static NSDictionary *TweakBoxClassDumpFile(NSString *input, NSString *output, NSProgress *cancel,
                                 void (^progress)(double, NSString *), NSError **error) {
    atomic_fetch_add(&StorageDumpCount, 1);
    @try {
        NSError *failure = nil;
        NSDictionary *result = ClassDumpInternal(input, output, cancel, progress, &failure);
        if (error)
            *error = failure;
        return result;
    } @finally {
        atomic_fetch_sub(&StorageDumpCount, 1);
    }
}
#pragma mark - ZIP 打包

static BOOL TweakBoxClassDumpZip(NSString *directory, NSString *zip, NSError **error) {
    NSFileManager *fm = NSFileManager.defaultManager;
    if ([fm fileExistsAtPath:zip]) {
        if (error)
            *error = Error(NSLocalizedString(@"分享压缩包目标已存在", nil));
        return NO;
    }
    struct archive *a = archive_write_new();
    archive_write_set_format_zip(a);
    archive_write_set_format_option(a, "zip", "compression", "deflate");
    archive_write_set_format_option(a, "zip", "compression-level", "6");
    // 中文文件名带 UTF-8 标志；头文件超过 65535 个时靠 zip64 写条目数。
    archive_write_set_format_option(a, "zip", "hdrcharset", "UTF-8");
    archive_write_set_format_option(a, "zip", "zip64", "1");
    BOOL ok = archive_write_open_filename(a, zip.fileSystemRepresentation) == ARCHIVE_OK;
    char buffer[262144];
    for (NSString *rel in [fm enumeratorAtPath:directory]) {
        @autoreleasepool {
            if (!ok)
                break;
            BOOL hidden = NO;
            for (NSString *component in rel.pathComponents)
                hidden = hidden || [component hasPrefix:@"."];
            if (hidden)
                continue;
            NSString *full = [directory stringByAppendingPathComponent:rel];
            NSDictionary *attrs = [fm attributesOfItemAtPath:full error:nil];
            if (![attrs[NSFileType] isEqual:NSFileTypeRegular])
                continue;
            NSFileHandle *handle = [NSFileHandle fileHandleForReadingAtPath:full];
            if (!handle) {
                ok = NO;
                break;
            }
            struct archive_entry *e = archive_entry_new();
            archive_entry_set_pathname_utf8(e, rel.UTF8String);
            archive_entry_set_filetype(e, AE_IFREG);
            archive_entry_set_perm(e, 0644);
            archive_entry_set_size(e, (la_int64_t)[attrs[NSFileSize] unsignedLongLongValue]);
            archive_entry_set_mtime(e, (time_t)[attrs[NSFileModificationDate] timeIntervalSince1970], 0);
            ok = archive_write_header(a, e) == ARCHIVE_OK;
            archive_entry_free(e);
            NSData *chunk;
            while (ok && (chunk = [handle readDataOfLength:sizeof(buffer)]).length)
                ok = archive_write_data(a, chunk.bytes, chunk.length) == (la_ssize_t)chunk.length;
            [handle closeFile];
        }
    }
    if (archive_write_close(a) != ARCHIVE_OK)
        ok = NO;
    archive_write_free(a);
    if (!ok) {
        [fm removeItemAtPath:zip error:nil];
        if (error)
            *error = Error(NSLocalizedString(@"头文件 ZIP 创建失败", nil));
    }
    return ok;
}
static NSString *JobRoot(NSString *jobID) {
    if (!TweakBoxDocumentUUID(jobID))
        return nil;
    return [[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject]
        stringByAppendingPathComponent:[@"HeaderExport-" stringByAppendingString:jobID]];
}
#if __has_include(<UIKit/UIKit.h>)
#pragma mark - 头文件导出页面

@interface TweakBoxClassDumpViewController : UIViewController<UIDocumentPickerDelegate, UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) NSProgress *operation;
@property (nonatomic, strong) UIProgressView *bar;
@property (nonatomic, strong) UIVisualEffectView *barBox;
@property (nonatomic, strong) UILabel *status;
@property (nonatomic, strong) UIButton *pick;
@property (nonatomic, strong) UITableView *table;
@property (nonatomic, strong) NSDictionary *result;
@property (nonatomic, copy) NSString *jobID;
@property (nonatomic, strong) NSURL *initialURL;
- (void)startExportURL:(NSURL *)url;
@end
@implementation TweakBoxClassDumpViewController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = NSLocalizedString(@"头文件导出", nil);
    TweakBoxGlassInstallPageBackground(self.view);
    // 左上角关闭按钮在 viewWillAppear 按呈现方式决定：
    // 设置页推入时用系统返回（不手动 pop SwiftUI 导航栈），
    // 文件页弹窗根页才显示关闭。
    self.navigationItem.rightBarButtonItem =
        TweakBoxGlassBarIconButtonItem(@"square.and.arrow.up", self, @selector(share));
    self.navigationItem.rightBarButtonItem.accessibilityLabel = NSLocalizedString(@"分享", nil);
    TweakBoxGlassSetBarButtonEnabled(self.navigationItem.rightBarButtonItem, NO);
    // 说明、选择按钮、状态与进度放进玻璃组卡，与设置页同风格。
    UIView *card = TweakBoxGlassCardView(28);
    card.translatesAutoresizingMaskIntoConstraints = NO;
    UIStackView *cardStack = [[UIStackView alloc] init];
    cardStack.axis = UILayoutConstraintAxisVertical;
    cardStack.spacing = 12;
    cardStack.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:cardStack];
    [NSLayoutConstraint activateConstraints:@[
        [cardStack.topAnchor constraintEqualToAnchor:card.topAnchor constant:12],
        [cardStack.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:12],
        [cardStack.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-12],
        [cardStack.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-12]
    ]];
    UILabel *description = [UILabel new];
    description.text = NSLocalizedString(
        @"本机离线读取 IPA / tipa / 应用包中的 Objective-C 元数据，导出主程序和 Framework 的 .h 文件。不会执行所选程序，也不会上传整个包。加密镜像会跳过；纯 Swift 类型和独立 protocol 声明暂未导出。",
        nil);
    description.numberOfLines = 0;
    description.font = [UIFont systemFontOfSize:13];
    description.textColor = UIColor.secondaryLabelColor;
    [cardStack addArrangedSubview:description];
    self.pick = [UIButton buttonWithType:UIButtonTypeSystem];
    UIButtonConfiguration *pickConfiguration = [UIButtonConfiguration filledButtonConfiguration];
    pickConfiguration.baseBackgroundColor = TweakBoxAccentColor();
    pickConfiguration.baseForegroundColor = TweakBoxOnAccentColor();
    pickConfiguration.background.cornerRadius = 18;
    pickConfiguration.cornerStyle = UIButtonConfigurationCornerStyleFixed;
    pickConfiguration.contentInsets = NSDirectionalEdgeInsetsMake(11, 18, 11, 18);
    pickConfiguration.image = [UIImage systemImageNamed:@"doc.text.magnifyingglass"];
    pickConfiguration.imagePadding = 8;
    pickConfiguration.title = NSLocalizedString(@"选择 IPA / Mach-O / 应用包", nil);
    pickConfiguration.titleTextAttributesTransformer =
        ^NSDictionary<NSAttributedStringKey, id> *(NSDictionary<NSAttributedStringKey, id> *attributes) {
            NSMutableDictionary *result = [attributes mutableCopy];
            result[NSFontAttributeName] = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
            return result;
        };
    self.pick.configuration = pickConfiguration;
    [self.pick addTarget:self action:@selector(selectFile) forControlEvents:UIControlEventTouchUpInside];
    [cardStack addArrangedSubview:self.pick];
    self.status = [UILabel new];
    self.status.numberOfLines = 0;
    self.status.font = [UIFont systemFontOfSize:13];
    self.status.textColor = UIColor.secondaryLabelColor;
    self.status.hidden = YES;
    [cardStack addArrangedSubview:self.status];
    // 进度条置于玻璃胶囊内，轨道与系统进度条统一用次级填充色。
    self.barBox = TweakBoxGlassBlurView(10);
    self.barBox.translatesAutoresizingMaskIntoConstraints = NO;
    self.barBox.hidden = YES;
    self.bar = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    self.bar.progressTintColor = TweakBoxAccentColor();
    self.bar.trackTintColor = UIColor.secondarySystemFillColor;
    self.bar.translatesAutoresizingMaskIntoConstraints = NO;
    // 毛玻璃子视图加进 contentView，不直接加在 UIVisualEffectView 上。
    [self.barBox.contentView addSubview:self.bar];
    [NSLayoutConstraint activateConstraints:@[
        [self.barBox.heightAnchor constraintEqualToConstant:20],
        [self.bar.leadingAnchor constraintEqualToAnchor:self.barBox.contentView.leadingAnchor constant:12],
        [self.bar.trailingAnchor constraintEqualToAnchor:self.barBox.contentView.trailingAnchor constant:-12],
        [self.bar.centerYAnchor constraintEqualToAnchor:self.barBox.contentView.centerYAnchor]
    ]];
    [cardStack addArrangedSubview:self.barBox];
    self.table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    self.table.dataSource = self;
    self.table.delegate = self;
    self.table.translatesAutoresizingMaskIntoConstraints = NO;
    self.table.rowHeight = UITableViewAutomaticDimension;
    self.table.estimatedRowHeight = 60;
    TweakBoxGlassStyleTableView(self.table);
    // 说明卡左右各 16，结果表全宽、靠分组自身边距与说明卡对齐，不叠双重边距。
    [self.view addSubview:card];
    [self.view addSubview:self.table];
    [NSLayoutConstraint activateConstraints:@[
        [card.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:12],
        [card.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16],
        [card.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16],
        [self.table.topAnchor constraintEqualToAnchor:card.bottomAnchor constant:14],
        [self.table.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.table.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        // 底部给悬浮底栏留白，结果列表不被底栏盖住。
        [self.table.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-92]
    ]];
    [self refreshEmptyState];
    if (self.initialURL) {
        NSURL *url = self.initialURL;
        dispatch_async(dispatch_get_main_queue(), ^{
            [self startExportURL:url];
        });
    }
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    TweakBoxGlassApplyAppearancePreference(self);
    if (self.navigationController.viewControllers.count > 1) {
        self.navigationItem.leftBarButtonItem = nil;
    } else if (!self.navigationItem.leftBarButtonItem) {
        self.navigationItem.leftBarButtonItem =
            TweakBoxGlassBarIconButtonItem(@"xmark", self, @selector(close));
        self.navigationItem.leftBarButtonItem.accessibilityLabel = NSLocalizedString(@"关闭", nil);
    }
}
- (void)refreshEmptyState {
    self.table.backgroundView = [self.result[@"binaries"] count]
        ? nil
        : TweakBoxGlassEmptyBackgroundView(NSLocalizedString(@"暂无记录", nil),
                                           @"doc.text.magnifyingglass");
}
- (void)close {
    [self.operation cancel];
    [self dismissViewControllerAnimated:YES completion:nil];
}
- (void)selectFile {
    if (self.operation && !self.operation.finished)
        return;
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[ UTTypeData, UTTypeArchive, UTTypeFolder ] asCopy:YES];
    picker.delegate = self;
    picker.view.tintColor = TweakBoxAccentColor();
    picker.overrideUserInterfaceStyle = self.traitCollection.userInterfaceStyle;
    [self presentViewController:picker animated:YES completion:nil];
}
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (url)
        [self startExportURL:url];
}
- (void)startExportURL:(NSURL *)url {
    if (self.operation && !self.operation.finished)
        return;
    self.operation = [NSProgress progressWithTotalUnitCount:100];
    self.pick.enabled = NO;
    self.status.hidden = NO;
    self.barBox.hidden = NO;
    self.bar.progress = 0;
    self.status.text = NSLocalizedString(@"准备导入…", nil);
    self.result = nil;
    TweakBoxGlassSetBarButtonEnabled(self.navigationItem.rightBarButtonItem, NO);
    [self refreshEmptyState];
    [self.table reloadData];
    self.jobID = NSUUID.UUID.UUIDString;
    NSString *jobID = self.jobID, *out = JobRoot(jobID);
    NSProgress *op = self.operation;
    id task = TweakBoxTaskBegin(NSLocalizedString(@"头文件导出", nil));
    __weak typeof(self) weak = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL scoped = [url startAccessingSecurityScopedResource];
        NSString *temp = [NSTemporaryDirectory()
            stringByAppendingPathComponent:[@"HeaderExport-" stringByAppendingString:NSUUID.UUID.UUIDString]];
        __block NSError *error = nil;
        [NSFileManager.defaultManager createDirectoryAtPath:temp
                                withIntermediateDirectories:YES
                                                 attributes:nil
                                                      error:&error];
        NSString *documents = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES)
                                  .firstObject;
        BOOL inSandbox = [url.path hasPrefix:[documents stringByAppendingString:@"/"]];
        NSString *input = inSandbox ? url.path
                                    : [temp stringByAppendingPathComponent:url.lastPathComponent];
        if (!error && !inSandbox) {
            NSFileCoordinator *coordinator = [[NSFileCoordinator alloc] init];
            [coordinator coordinateReadingItemAtURL:url
                                            options:NSFileCoordinatorReadingWithoutChanges
                                              error:&error
                                         byAccessor:^(NSURL *newURL) {
                                             NSError *copyError = nil;
                                             if (![NSFileManager.defaultManager copyItemAtPath:newURL.path
                                                                                        toPath:input
                                                                                         error:&copyError])
                                                 error = copyError;
                                         }];
        }
        if (scoped)
            [url stopAccessingSecurityScopedResource];
        NSDictionary *result =
            error ? nil
                  : TweakBoxClassDumpFile(
                        input, out, op,
                        ^(double progress, NSString *message) {
                            dispatch_async(dispatch_get_main_queue(), ^{
                                weak.bar.progress = progress;
                                weak.status.text = [NSString stringWithFormat:@"%.0f%% · %@", progress * 100, message];
                            });
                        },
                        &error);
        __block NSString *publishWarning = nil;
        if (result) {
            TweakBoxDocumentHide(out);
            [[NSJSONSerialization
                dataWithJSONObject:@{@"name" : url.lastPathComponent ?: NSLocalizedString(@"应用", nil)}
                           options:0
                             error:nil]
                writeToFile:[out stringByAppendingPathComponent:@".tweakbox-display-name.json"]
                 atomically:YES];
            NSString *docs = out.stringByDeletingLastPathComponent,
                     *exports = [docs stringByAppendingPathComponent:@"HeaderExports"],
                     *zip = [exports stringByAppendingPathComponent:[jobID stringByAppendingPathExtension:@"zip"]];
            NSError *publishError = nil;
            BOOL published = TweakBoxDocumentUserDirectory(exports, &publishError) &&
                             TweakBoxClassDumpZip(out, zip, &publishError) &&
                             TweakBoxDocumentPublishHeaders(
                                 docs, jobID, url.lastPathComponent ?: NSLocalizedString(@"应用", nil), zip,
                                 &publishError);
            if (!published)
                publishWarning = [NSString
                    stringWithFormat:NSLocalizedString(@"发布到「头文件导出」失败：%@（头文件仍可通过右上角分享）", nil),
                                     publishError.localizedDescription
                                         ?: NSLocalizedString(@"未知错误", nil)];
        }
        [NSFileManager.defaultManager removeItemAtPath:temp error:nil];
        op.completedUnitCount = 100;
        TweakBoxTaskEnd(task, result != nil && !publishWarning,
                     publishWarning ?: (result ? NSLocalizedString(@"头文件导出完成", nil)
                                                : (error.localizedDescription
                                                       ?: NSLocalizedString(@"头文件导出失败", nil))));
        dispatch_async(dispatch_get_main_queue(), ^{
            typeof(self) strong = weak;
            if (!strong)
                return;
            strong.pick.enabled = YES;
            strong.result = result;
            strong.status.text =
                result
                    ? [NSString stringWithFormat:NSLocalizedString(@"已导出 %@ 个头文件 · %lu 个镜像%@", nil),
                                                 result[@"headers"], (unsigned long)[result[@"binaries"] count],
                                                 [result[@"skippedHeaders"] integerValue]
                                                     ? [NSString stringWithFormat:NSLocalizedString(
                                                                                      @" · 跳过 %@ 个无效文件名", nil),
                                                                                  result[@"skippedHeaders"]]
                                                     : @""]
                    : error.localizedDescription;
            if (result && publishWarning)
                strong.status.text = [strong.status.text stringByAppendingFormat:@"\n%@", publishWarning];
            TweakBoxGlassSetBarButtonEnabled(strong.navigationItem.rightBarButtonItem, result != nil);
            [strong refreshEmptyState];
            [strong.table reloadData];
        });
    });
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return [self.result[@"binaries"] count];
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = TweakBoxGlassSubtitleCell();
    NSDictionary *item = self.result[@"binaries"][indexPath.row];
    cell.textLabel.text = item[@"binary"];
    cell.textLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
    BOOL success = [item[@"status"] isEqual:@"success"], partial = [item[@"status"] isEqual:@"partial"];
    // 成功保持单色主文字色，失败与部分成功用动态次级色，不加彩色。
    cell.imageView.image = TweakBoxGlassBadgeImage(
        success ? @"checkmark.circle.fill" : @"exclamationmark.triangle.fill",
        success ? UIColor.labelColor : UIColor.secondaryLabelColor, self.traitCollection);
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.detailTextLabel.text =
        success || partial
            ? [NSString
                  stringWithFormat:NSLocalizedString(@"%@ 个类 · %@ 个分类 · %@ 个头文件%@", nil), item[@"classes"],
                                   item[@"categories"], item[@"headers"],
                                   partial
                                       ? [NSString stringWithFormat:NSLocalizedString(@" · 跳过 %lu 个无效文件名", nil),
                                                                    (unsigned long)[item[@"skipped_headers"] count]]
                                       : @""]
            : item[@"message"];
    cell.detailTextLabel.numberOfLines = 3;
    return cell;
}
- (void)share {
    if (!self.result)
        return;
    NSString *directory = JobRoot(self.jobID);
    // 每次分享用 UUID 临时目录，二次分享不因同名 ZIP 已存在而失败。
    NSString *shareDirectory = [NSTemporaryDirectory()
        stringByAppendingPathComponent:[@"TweakBoxHeaderShare-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    [NSFileManager.defaultManager createDirectoryAtPath:shareDirectory
                            withIntermediateDirectories:YES
                                             attributes:nil
                                                  error:nil];
    NSString *zip = [shareDirectory
        stringByAppendingPathComponent:[NSString
                                           stringWithFormat:NSLocalizedString(@"%@ · 头文件.zip", nil),
                                                            TweakBoxDocumentSafeName(
                                                                TweakBoxDocumentInputName(
                                                                    directory.stringByDeletingLastPathComponent,
                                                                    self.jobID)
                                                                    .stringByDeletingPathExtension)]];
    TweakBoxGlassSetBarButtonEnabled(self.navigationItem.rightBarButtonItem, NO);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        BOOL ok = TweakBoxClassDumpZip(directory, zip, &error);
        dispatch_async(dispatch_get_main_queue(), ^{
            TweakBoxGlassSetBarButtonEnabled(self.navigationItem.rightBarButtonItem, YES);
            // 打包期间已关页时不再从不在窗口层级的页面弹分享面板。
            if (!self.view.window)
                return;
            if (ok) {
                UIActivityViewController *share =
                    [[UIActivityViewController alloc] initWithActivityItems:@[ [NSURL fileURLWithPath:zip] ]
                                                      applicationActivities:nil];
                share.popoverPresentationController.barButtonItem = self.navigationItem.rightBarButtonItem;
                share.view.tintColor = TweakBoxAccentColor();
                share.overrideUserInterfaceStyle = self.traitCollection.userInterfaceStyle;
                [self presentViewController:share animated:YES completion:nil];
            } else
                self.status.text = error.localizedDescription;
        });
    });
}
@end
#pragma mark - 入口

UIViewController *TweakBoxClassDumpController(void) {
    return [TweakBoxClassDumpViewController new];
}
UIViewController *TweakBoxClassDumpControllerForURL(NSURL *url) {
    TweakBoxClassDumpViewController *controller = [TweakBoxClassDumpViewController new];
    controller.initialURL = url;
    return controller;
}
#endif
