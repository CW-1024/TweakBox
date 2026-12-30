#import "TweakBoxDocumentPresentation.h"
#import "TweakBoxClassDump.h"
#import <math.h>
#import <stdatomic.h>
#import <errno.h>
static atomic_uint StorageDumpCount;
BOOL TweakBoxClassDumpIsActive(void) {
    return atomic_load(&StorageDumpCount) > 0;
}
#import "archive.h"
#import "archive_entry.h"
extern int tf_classdump_visit_bytes(const unsigned char *, size_t, void *,
                                    int (*)(const unsigned char *, size_t, void *), char **);
extern void tf_classdump_free(char *);
static NSError *Error(NSString *s) {
    return [NSError errorWithDomain:@"TweakBox.ClassDump" code:1 userInfo:@{NSLocalizedDescriptionKey : s}];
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
        stringByAppendingPathComponent:[@"classdump-image-" stringByAppendingString:NSUUID.UUID.UUIDString]];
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
static NSDictionary *ClassDumpInternal(NSString *input, NSString *output, NSProgress *cancel,
                                       void (^progress)(double, NSString *), NSError *__strong *error) {
    NSError *systemError = nil;
    NSFileManager *fm = NSFileManager.defaultManager;
    NSDictionary *attrs = [fm attributesOfItemAtPath:input error:&systemError];
    if (![attrs[NSFileType] isEqual:NSFileTypeRegular] ||
        [attrs[NSFileSize] unsignedLongLongValue] > 4ULL * 1024 * 1024 * 1024) {
        if (error && !*error)
            *error = Error(NSLocalizedString(@"请选择 4 GB 内的普通 IPA / Mach-O 文件", nil));
        {
            if (error && !*error)
                *error = systemError;
            return nil;
        }
    }
    if ([fm fileExistsAtPath:output]) {
        if (error)
            *error = Error(NSLocalizedString(@"输出目录已存在，请创建新的导出目录", nil));
        {
            if (error && !*error)
                *error = systemError;
            return nil;
        }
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
    if ([input.pathExtension.lowercaseString isEqual:@"ipa"]) {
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
                if (!Mach(data))
                    continue;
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
        if ([@[ @"failed", @"skipped", @"encrypted", @"partial" ] containsObject:r[@"status"]])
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
NSDictionary *TweakBoxClassDumpFile(NSString *input, NSString *output, NSProgress *cancel,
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
BOOL TweakBoxClassDumpZip(NSString *directory, NSString *zip, NSError **error) {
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
    BOOL ok = archive_write_open_filename(a, zip.fileSystemRepresentation) == ARCHIVE_OK;
    for (NSString *rel in [fm enumeratorAtPath:directory]) {
        @autoreleasepool {
            if (!ok)
                break;
            NSString *full = [directory stringByAppendingPathComponent:rel];
            NSDictionary *attrs = [fm attributesOfItemAtPath:full error:nil];
            if (![attrs[NSFileType] isEqual:NSFileTypeRegular])
                continue;
            NSData *data = [NSData dataWithContentsOfFile:full];
            if (!data) {
                ok = NO;
                break;
            }
            struct archive_entry *e = archive_entry_new();
            archive_entry_set_pathname(e, rel.UTF8String);
            archive_entry_set_filetype(e, AE_IFREG);
            archive_entry_set_perm(e, 0644);
            archive_entry_set_size(e, data.length);
            ok = archive_write_header(a, e) == ARCHIVE_OK &&
                 archive_write_data(a, data.bytes, data.length) == (la_ssize_t)data.length;
            archive_entry_free(e);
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
    if (![jobID isKindOfClass:NSString.class] || ![[NSUUID alloc] initWithUUIDString:jobID])
        return nil;
    return [[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject]
        stringByAppendingPathComponent:[@"ClassDump-" stringByAppendingString:jobID]];
}
static BOOL RegularInside(NSString *root, NSString *relative, BOOL directory) {
    NSString *clean = Clean(relative);
    if (!clean.length || ![clean isEqual:relative])
        return NO;
    NSString *p = root;
    NSArray *parts = clean.pathComponents;
    for (NSUInteger i = 0; i < parts.count; i++) {
        p = [p stringByAppendingPathComponent:parts[i]];
        NSDictionary *a = [NSFileManager.defaultManager attributesOfItemAtPath:p error:nil];
        NSString *expected = i + 1 == parts.count && !directory ? NSFileTypeRegular : NSFileTypeDirectory;
        if (![a[NSFileType] isEqual:expected])
            return NO;
    }
    return YES;
}
__attribute__((unused)) static NSDictionary *BrowseHeaders(NSString *action, NSDictionary *args, NSString *path, NSString *root,
                                   NSString *jobID, NSError **error) {
    if (![action isEqual:@"list"] && ![action isEqual:@"search"]) {
        if (error)
            *error = Error(NSLocalizedString(@"操作应为 list、read 或 search", nil));
        return nil;
    }
    BOOL search = [action isEqual:@"search"];
    NSString *query = [args[@"query"] isKindOfClass:NSString.class] ? args[@"query"] : @"";
    if (search && (!query.length || query.length > 256)) {
        if (error)
            *error = Error(NSLocalizedString(@"搜索文字需要 1–256 个字符", nil));
        return nil;
    }
    if (path.length && !RegularInside(root, path, YES)) {
        if (error)
            *error = Error(NSLocalizedString(@"目录不存在", nil));
        return nil;
    }
    NSMutableArray *items = [NSMutableArray new];
    BOOL limited = NO;
    NSUInteger scanned = 0, offset = MIN(200000, MAX(0, [args[@"offset"] integerValue])), visited = 0, searchNextLine = 1;
    NSString *base = path.length ? [root stringByAppendingPathComponent:path] : root;
    NSDirectoryEnumerator *enumerator = [NSFileManager.defaultManager enumeratorAtPath:base];
    for (NSString *rel in enumerator) {
        NSString *fullrel = path.length ? [path stringByAppendingPathComponent:rel] : rel;
        NSDictionary *a = [NSFileManager.defaultManager attributesOfItemAtPath:[root stringByAppendingPathComponent:fullrel]
                                                                         error:nil];
        if ([a[NSFileType] isEqual:NSFileTypeSymbolicLink]) {
            [enumerator skipDescendants];
            continue;
        }
        if (![rel.pathExtension isEqual:@"h"] && ![fullrel isEqual:@"index.json"])
            continue;
        if (!RegularInside(root, fullrel, NO))
            continue;
        if (visited++ < offset)
            continue;
        if (++scanned > 5000) {
            limited = YES;
            visited--;
            break;
        }
        if (!search) {
            [items addObject:@{@"path" : fullrel, @"bytes" : a[NSFileSize] ?: @0}];
            if (items.count >= 1000) {
                limited = YES;
                break;
            }
        } else {
            NSString *text = [NSString stringWithContentsOfFile:[root stringByAppendingPathComponent:fullrel]
                                                       encoding:NSUTF8StringEncoding
                                                          error:nil];
            NSUInteger line = 0;
            for (NSString *s in [text componentsSeparatedByString:@"\n"]) {
                line++;
                if (visited == offset + 1 && line < MAX(1, [args[@"start_line"] integerValue]))
                    continue;
                if ([s rangeOfString:query options:NSCaseInsensitiveSearch].location != NSNotFound) {
                    [items addObject:@{
                        @"path" : fullrel,
                        @"line" : @(line),
                        @"text" : s.length > 500 ? [s substringToIndex:500] : s
                    }];
                    if (items.count >= 100) {
                        limited = YES;
                        visited--;
                        searchNextLine = line + 1;
                        break;
                    }
                }
            }
            if (limited)
                break;
        }
    }
    return @{
        @"jobID" : jobID,
        @"items" : items,
        @"limited" : @(limited),
        @"scanned_files" : @(scanned),
        @"next_offset" : @(visited),
        @"next_line" : @(searchNextLine)
    };
    }
#if __has_include(<UIKit/UIKit.h>)
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "TweakBoxTaskSupport.h"
@interface TweakBoxClassDumpViewController : UIViewController<UIDocumentPickerDelegate, UITableViewDataSource>
@property (nonatomic, copy) void (^completion)(NSDictionary *);
@property (nonatomic, strong) NSProgress *operation;
@property (nonatomic, strong) UIProgressView *bar;
@property (nonatomic, strong) UILabel *status;
@property (nonatomic, strong) UIButton *pick;
@property (nonatomic, strong) UITableView *table;
@property (nonatomic, strong) NSDictionary *result;
@property (nonatomic, copy) NSString *jobID;
@end
@implementation TweakBoxClassDumpViewController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = NSLocalizedString(@"头文件导出", nil);
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose
                                                      target:self
                                                      action:@selector(close)];
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAction
                                                      target:self
                                                      action:@selector(share)];
    self.navigationItem.rightBarButtonItem.enabled = NO;
    UIStackView *stack = [[UIStackView alloc] init];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 14;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:stack];
    UILabel *description = [UILabel new];
    description.text = NSLocalizedString(
        @"本机离线读取 IPA 中的 Objective-C 元数据，导出主程序和 Framework 的 .h 文件。不会执行所选程序，也不会上传整个 IPA。加密镜像会跳过；纯 Swift 类型和独立 protocol 声明暂未导出。",
        nil);
    description.numberOfLines = 0;
    description.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    description.textColor = UIColor.secondaryLabelColor;
    [stack addArrangedSubview:description];
    self.pick = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.pick setTitle:NSLocalizedString(@"选择 IPA / Mach-O", nil) forState:UIControlStateNormal];
    [self.pick addTarget:self action:@selector(selectFile) forControlEvents:UIControlEventTouchUpInside];
    [stack addArrangedSubview:self.pick];
    self.status = [UILabel new];
    self.status.numberOfLines = 0;
    self.status.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    [stack addArrangedSubview:self.status];
    self.bar = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    self.bar.progressTintColor = TweakBoxAccentColor();
    self.bar.trackTintColor = [TweakBoxAccentColor() colorWithAlphaComponent:0.18];
    self.pick.tintColor = TweakBoxAccentColor();
    [stack addArrangedSubview:self.bar];
    self.table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    self.table.dataSource = self;
    [stack addArrangedSubview:self.table];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:16],
        [stack.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16],
        [stack.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16],
        [stack.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-12]
    ]];
}
- (void)close {
    [self.operation cancel];
    if (self.navigationController.viewControllers.count > 1)
        [self.navigationController popViewControllerAnimated:YES];
    else
        [self dismissViewControllerAnimated:YES completion:nil];
}
- (void)selectFile {
    if (self.operation && !self.operation.finished)
        return;
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[ UTTypeData, UTTypeArchive ] asCopy:YES];
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url)
        return;
    self.operation = [NSProgress progressWithTotalUnitCount:100];
    self.pick.enabled = NO;
    self.status.text = NSLocalizedString(@"准备导入…", nil);
    self.result = nil;
    self.navigationItem.rightBarButtonItem.enabled = NO;
    [self.table reloadData];
    self.jobID = NSUUID.UUID.UUIDString;
    NSString *jobID = self.jobID, *out = JobRoot(jobID);
    NSProgress *op = self.operation;
    id task = TweakBoxTaskBegin(NSLocalizedString(@"头文件导出", nil));
    __weak typeof(self) weak = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL scoped = [url startAccessingSecurityScopedResource];
        NSString *temp = [NSTemporaryDirectory()
            stringByAppendingPathComponent:[@"ClassDump-" stringByAppendingString:NSUUID.UUID.UUIDString]];
        __block NSError *error = nil;
        [NSFileManager.defaultManager createDirectoryAtPath:temp
                                withIntermediateDirectories:YES
                                                 attributes:nil
                                                      error:&error];
        NSString *input = [temp stringByAppendingPathComponent:url.lastPathComponent];
        if (!error) {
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
        if (result) {
            TweakBoxDocumentHide(out);
            [[NSJSONSerialization
                dataWithJSONObject:@{@"name" : url.lastPathComponent ?: NSLocalizedString(@"应用", nil)}
                           options:0
                             error:nil]
                writeToFile:[out stringByAppendingPathComponent:@".tweakbox-display-name.json"]
                 atomically:YES];
            NSString *docs = out.stringByDeletingLastPathComponent,
                     *exports = [docs stringByAppendingPathComponent:@"ClassDumpExports"],
                     *zip = [exports stringByAppendingPathComponent:[jobID stringByAppendingPathExtension:@"zip"]];
            if (TweakBoxDocumentUserDirectory(exports, nil) && TweakBoxClassDumpZip(out, zip, nil))
                TweakBoxDocumentPublishHeaders(docs, jobID, url.lastPathComponent ?: NSLocalizedString(@"应用", nil), zip,
                                            nil);
        }
        [NSFileManager.defaultManager removeItemAtPath:temp error:nil];
        op.completedUnitCount = 100;
        TweakBoxTaskEnd(task, result != nil,
                     result ? NSLocalizedString(@"头文件导出完成", nil)
                            : (error.localizedDescription ?: NSLocalizedString(@"头文件导出失败", nil)));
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
            strong.navigationItem.rightBarButtonItem.enabled = result != nil;
            [strong.table reloadData];
            if (result && strong.completion) {
                NSMutableDictionary *manifest = [result mutableCopy];
                manifest[@"jobID"] = jobID;
                manifest[@"outputDirectory"] = out;
                strong.completion(manifest);
            }
        });
    });
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return [self.result[@"binaries"] count];
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    NSDictionary *item = self.result[@"binaries"][indexPath.row];
    cell.textLabel.text = item[@"binary"];
    cell.textLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
    BOOL success = [item[@"status"] isEqual:@"success"], partial = [item[@"status"] isEqual:@"partial"];
    cell.imageView.image = [UIImage systemImageNamed:success ? @"checkmark.circle.fill" : @"exclamationmark.triangle"];
    cell.imageView.tintColor = success ? TweakBoxAccentColor() : UIColor.systemOrangeColor;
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
    NSString
        *directory = JobRoot(self.jobID),
        *zip = [NSTemporaryDirectory()
            stringByAppendingPathComponent:[NSString
                                               stringWithFormat:NSLocalizedString(@"%@ · 头文件.zip", nil),
                                                                TweakBoxDocumentSafeName(
                                                                    TweakBoxDocumentInputName(
                                                                        directory.stringByDeletingLastPathComponent,
                                                                        self.jobID)
                                                                        .stringByDeletingPathExtension)]];
    self.navigationItem.rightBarButtonItem.enabled = NO;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        BOOL ok = TweakBoxClassDumpZip(directory, zip, &error);
        dispatch_async(dispatch_get_main_queue(), ^{
            self.navigationItem.rightBarButtonItem.enabled = YES;
            if (ok) {
                UIActivityViewController *share =
                    [[UIActivityViewController alloc] initWithActivityItems:@[ [NSURL fileURLWithPath:zip] ]
                                                      applicationActivities:nil];
                share.popoverPresentationController.barButtonItem = self.navigationItem.rightBarButtonItem;
                [self presentViewController:share animated:YES completion:nil];
            } else
                self.status.text = error.localizedDescription;
        });
    });
}
@end
UIViewController *TweakBoxClassDumpControllerWithCompletion(void (^completion)(NSDictionary *)) {
    TweakBoxClassDumpViewController *controller = [TweakBoxClassDumpViewController new];
    controller.completion = completion;
    return controller;
}
UIViewController *TweakBoxClassDumpController(void) {
    return TweakBoxClassDumpControllerWithCompletion(nil);
}
#endif
