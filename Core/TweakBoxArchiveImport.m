// TweakBoxArchiveImport.m — 压缩包解压与项目导入实现。
#import "TweakBoxArchiveImport.h"
#import "TweakBoxTheosMakefile.h"
#import "archive.h"
#import "archive_entry.h"
#import <CoreFoundation/CoreFoundation.h>
#import <fcntl.h>
#import <unistd.h>
#import <errno.h>
#import <sys/stat.h>

#pragma mark - 解压

// zip 的 DOS 时间下限是 1980 年：包内没带时间时条目时间落在纪元/DOS
// 下限附近，那不是真实修改时间。解压统一用当前解压时间（见下），
// 压缩写包时源文件时间无效改写当前时刻，保证始终有真实日期。
static BOOL TweakBoxIsValidFileTime(time_t stamp) { return stamp > 315619200; }

// 解压不设条目数与展开大小上限，流式写盘；空间不足时写入失败，
// 失败会清掉整个目标目录，不留半截结果。

static NSError *ImportError(TweakBoxArchiveErrorCode code, NSString *message) {
    return [NSError errorWithDomain:@"com.tweakbox.archive" code:code userInfo:@{NSLocalizedDescriptionKey : message}];
}
static BOOL Fail(NSError **error, TweakBoxArchiveErrorCode code, NSString *message) {
    if (error)
        *error = ImportError(code, message);
    return NO;
}
static NSString *ArchiveFailure(struct archive *reader) {
    const char *raw = archive_error_string(reader);
    return raw ? ([NSString stringWithUTF8String:raw] ?: NSLocalizedString(@"压缩包读取失败", nil))
               : NSLocalizedString(@"压缩包已损坏或使用了尚未支持的压缩方式", nil);
}
// libarchive 英文报错归类：不支持的压缩/加密方式明确说明且不索要密码，
// 缺分卷/截断与校验失败给出可理解的提示，其余保留原始信息便于定位。
static TweakBoxArchiveErrorCode ArchiveErrorCode(NSString *message, BOOL encrypted) {
    NSString *lower = message.lowercaseString;
    if ([lower containsString:@"unsupported"] || [lower containsString:@"not supported"] ||
        [lower containsString:@"unavailable"] || [message containsString:@"尚未支持"])
        return TweakBoxArchiveInvalid;
    if (encrypted || [lower containsString:@"passphrase"] || [lower containsString:@"password"])
        return TweakBoxArchivePassword;
    return TweakBoxArchiveInvalid;
}
static NSString *ArchiveFailureMessage(struct archive *reader) {
    NSString *message = ArchiveFailure(reader);
    NSString *lower = message.lowercaseString;
    if ([lower containsString:@"unsupported"] || [lower containsString:@"not supported"] ||
        [lower containsString:@"unavailable"])
        return NSLocalizedString(@"压缩包使用了尚未支持的压缩或加密方式", nil);
    if ([lower containsString:@"truncated"] || [lower containsString:@"unexpected end"] ||
        [lower containsString:@"eof"])
        return NSLocalizedString(@"压缩包不完整，可能缺少分卷或下载未完成", nil);
    if ([lower containsString:@"crc"] || [lower containsString:@"checksum"])
        return NSLocalizedString(@"压缩包校验失败，文件可能已损坏", nil);
    if ([lower containsString:@"passphrase"] || [lower containsString:@"password"])
        return NSLocalizedString(@"密码不正确，或压缩包已损坏", nil);
    return message;
}
static NSString *EntryName(struct archive_entry *entry) {
    const char *raw = archive_entry_pathname_utf8(entry);
    if (raw) {
        NSString *name = [NSString stringWithUTF8String:raw];
        // 未带 UTF-8 标志的旧包（常见 GBK 文件名）转换后会出现
        // 替换字符，此时按 GB18030 重解原始字节，避免乱码落盘。
        if (name && [name containsString:@"\uFFFD"]) {
            const char *bytes = archive_entry_pathname(entry);
            if (bytes) {
                NSString *decoded = [[NSString alloc]
                    initWithBytes:bytes
                           length:strlen(bytes)
                         encoding:CFStringConvertEncodingToNSStringEncoding(kCFStringEncodingGB_18030_2000)];
                if (decoded.length && ![decoded containsString:@"\uFFFD"])
                    return decoded;
            }
        }
        return name;
    }
    raw = archive_entry_pathname(entry);
    if (!raw)
        return nil;
    NSString *name = [NSString stringWithUTF8String:raw];
    if (!name)
        name =
            [[NSString alloc] initWithBytes:raw
                                     length:strlen(raw)
                                   encoding:CFStringConvertEncodingToNSStringEncoding(kCFStringEncodingGB_18030_2000)];
    return name;
}
static NSString *CleanRelativePath(NSString *name) {
    if (!name.length || [name rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound)
        return nil;
    name = [name stringByReplacingOccurrencesOfString:@"\\" withString:@"/"];
    if ([name hasPrefix:@"/"] || [name rangeOfString:@":"].location != NSNotFound)
        return nil;
    NSMutableArray *parts = [NSMutableArray new];
    for (NSString *part in [name componentsSeparatedByString:@"/"]) {
        if ([part isEqual:@".."])
            return nil;
        if (part.length && ![part isEqual:@"."])
            [parts addObject:part];
    }
    return [parts componentsJoinedByString:@"/"];
}
static BOOL IgnoreMetadata(NSString *path) {
    for (NSString *part in path.pathComponents)
        if ([part isEqual:@"__MACOSX"] || [part isEqual:@".DS_Store"] || [part hasPrefix:@"._"])
            return YES;
    return NO;
}

// 分卷识别：.partN.rar、.rar + .r00/.r01…、.001/.002… 三种常见命名。
// 返回按序排列的全部分卷；单文件返回 nil；缺第一个分卷时报错并给出应有文件名。
// 点中任意一卷都能解压（自动从第一卷开始），其余分卷须在同一文件夹。
static NSArray<NSURL *> *ArchiveVolumes(NSURL *input, NSError **error) {
    NSString *name = input.lastPathComponent;
    NSString *lower = name.lowercaseString;
    NSString *folder = input.path.stringByDeletingLastPathComponent;
    NSArray<NSString *> *siblings = [NSFileManager.defaultManager contentsOfDirectoryAtPath:folder error:nil];
    if (!siblings.count)
        return nil;
    // 收集同组分卷：编号 -> 文件名。
    NSMutableDictionary<NSNumber *, NSString *> *parts = [NSMutableDictionary new];
    NSString *firstName = nil;
    NSRange partRange = [lower rangeOfString:@".part" options:NSBackwardsSearch];
    BOOL partStyle = NO;
    if (partRange.location != NSNotFound && [lower hasSuffix:@".rar"]) {
        NSString *digits = [lower substringWithRange:NSMakeRange(partRange.location + 5,
                                                                 lower.length - partRange.location - 5 - 4)];
        partStyle = digits.length && [digits rangeOfCharacterFromSet:
                                          NSCharacterSet.decimalDigitCharacterSet.invertedSet].location == NSNotFound;
        if (partStyle) {
            NSString *base = [name substringToIndex:partRange.location];
            firstName = [NSString stringWithFormat:@"%@.part1.rar", base];
            for (NSString *sibling in siblings) {
                NSString *siblingLower = sibling.lowercaseString;
                if (![siblingLower hasPrefix:[base.lowercaseString stringByAppendingString:@".part"]] ||
                    ![siblingLower hasSuffix:@".rar"])
                    continue;
                NSString *number = [siblingLower
                    substringWithRange:NSMakeRange(base.length + 5, siblingLower.length - base.length - 5 - 4)];
                if (number.length && [number rangeOfCharacterFromSet:
                                                 NSCharacterSet.decimalDigitCharacterSet.invertedSet].location == NSNotFound)
                    parts[@(number.integerValue)] = sibling;
            }
        }
    }
    if (!partStyle) {
        NSString *ext = lower.pathExtension;
        BOOL oldStyle = [ext isEqual:@"rar"] ||
                        (ext.length == 3 && [ext hasPrefix:@"r"] &&
                         [ext rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet
                                               options:0
                                                 range:NSMakeRange(1, 2)].location == NSNotFound);
        BOOL numericStyle = ext.length == 3 &&
                            [ext rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location ==
                                NSNotFound;
        if (!oldStyle && !numericStyle)
            return nil;
        NSString *base = name.stringByDeletingPathExtension;
        firstName = [base stringByAppendingPathExtension:oldStyle ? @"rar" : @"001"];
        for (NSString *sibling in siblings) {
            if (![sibling.stringByDeletingPathExtension.lowercaseString isEqual:base.lowercaseString])
                continue;
            NSString *siblingExt = sibling.pathExtension.lowercaseString;
            if (oldStyle && [siblingExt isEqual:@"rar"])
                parts[@0] = sibling;
            else if (oldStyle && siblingExt.length == 3 && [siblingExt hasPrefix:@"r"] &&
                     [siblingExt rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet
                                                  options:0
                                                    range:NSMakeRange(1, 2)].location == NSNotFound)
                parts[@([siblingExt substringFromIndex:1].integerValue + 1)] = sibling;
            else if (numericStyle && siblingExt.length == 3 &&
                     [siblingExt rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location ==
                         NSNotFound)
                parts[@(siblingExt.integerValue)] = sibling;
        }
        // 普通单个 .rar / .001 且无后续分卷：按单文件解压。
        if (parts.count <= 1 && ([ext isEqual:@"rar"] || [ext isEqual:@"001"]))
            return nil;
    }
    // 第一卷编号：.part1.rar 与 .001 记 1，旧式 .rar 记 0（.r00 记 1）。
    NSNumber *firstKey = (!partStyle && ([lower.pathExtension isEqual:@"rar"] ||
                                          [lower.pathExtension hasPrefix:@"r"]))
                             ? @0
                             : @1;
    if (!parts[firstKey]) {
        if (error)
            *error = ImportError(TweakBoxArchiveInvalid,
                                 [NSString stringWithFormat:NSLocalizedString(
                                                                @"缺少第一个分卷（%@），请把全部分卷放在同一文件夹后重试", nil),
                                                            firstName]);
        return @[];
    }
    if (parts.count <= 1)
        return nil;
    NSMutableArray<NSURL *> *volumes = [NSMutableArray new];
    for (NSNumber *key in [parts.allKeys sortedArrayUsingSelector:@selector(compare:)])
        [volumes addObject:[NSURL fileURLWithPath:[folder stringByAppendingPathComponent:parts[key]]]];
    return volumes;
}

void TweakBoxStampImportedTree(NSURL *root) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSDate *now = [NSDate date];
    NSDirectoryEnumerator<NSURL *> *enumerator =
        [fm enumeratorAtURL:root
            includingPropertiesForKeys:@[ NSURLIsSymbolicLinkKey ]
                               options:0
                          errorHandler:nil];
    for (NSURL *url in enumerator) {
        NSNumber *link = nil;
        [url getResourceValue:&link forKey:NSURLIsSymbolicLinkKey error:nil];
        // 链接不盖戳：setAttributes 会跟随到目标，避免改到导入范围外文件。
        if (!link.boolValue)
            [fm setAttributes:@{NSFileModificationDate : now} ofItemAtPath:url.path error:nil];
    }
    [fm setAttributes:@{NSFileModificationDate : now} ofItemAtPath:root.path error:nil];
}

BOOL TweakBoxExtractArchive(NSURL *input, NSURL *destination, NSString *password, NSProgress *cancellation,
                         TweakBoxArchiveProgress progress, NSError **outError) {
    NSError *failure = nil;
    NSFileManager *fm = NSFileManager.defaultManager;
    if ([fm fileExistsAtPath:destination.path])
        return Fail(outError, TweakBoxArchiveInvalid, NSLocalizedString(@"解压目标目录已存在", nil));
    if (![fm createDirectoryAtURL:destination withIntermediateDirectories:YES attributes:nil error:outError])
        return NO;
    struct archive *reader = archive_read_new();
    // 只用进程内过滤器，不让 libarchive 回退到子进程。
    archive_read_support_filter_none(reader);
    archive_read_support_filter_gzip(reader);
    archive_read_support_filter_bzip2(reader);
    archive_read_support_filter_xz(reader);
    archive_read_support_filter_lzma(reader);
    archive_read_support_filter_compress(reader);
    archive_read_support_filter_zstd(reader);
    archive_read_support_filter_lz4(reader);
    archive_read_support_format_zip(reader);
    archive_read_support_format_7zip(reader);
    archive_read_support_format_rar(reader);
    archive_read_support_format_rar5(reader);
    archive_read_support_format_tar(reader);
    archive_read_support_format_cpio(reader);
    archive_read_support_format_ar(reader);
    archive_read_support_format_xar(reader);
    archive_read_support_format_lha(reader);
    archive_read_support_format_cab(reader);
    archive_read_support_format_raw(reader);
    if (password.length)
        archive_read_add_passphrase(reader, password.UTF8String);
    BOOL ok = YES;
    // 解压出的文件与文件夹统一用当前解压时间，不保留包内旧时间/零时间，
    // 整批一致，文件页与项目里看到的都是解压日期。
    NSDate *extractedAt = [NSDate date];
    NSMutableSet<NSString *> *extractedDirectories = [NSMutableSet setWithObject:destination.path];
    NSUInteger count = 0;
    unsigned long long total = 0;
    unsigned long long declaredTotal = 0;
    NSNumber *available = nil;
    [destination getResourceValue:&available
                           forKey:NSURLVolumeAvailableCapacityForImportantUsageKey
                            error:nil];
    NSMutableSet *seen = [NSMutableSet new];
    NSMutableSet *seenDirectories = [NSMutableSet new];
    NSError *volumeError = nil;
    NSArray<NSURL *> *volumes = ArchiveVolumes(input, &volumeError);
    int openStatus;
    if (volumes && !volumes.count) {
        failure = volumeError;
        ok = NO;
        openStatus = ARCHIVE_FATAL;
    } else if (volumes) {
        const char **names = calloc(volumes.count + 1, sizeof(char *));
        for (NSUInteger i = 0; i < volumes.count; i++)
            names[i] = volumes[i].path.fileSystemRepresentation;
        openStatus = archive_read_open_filenames(reader, names, 262144);
        free(names);
    } else {
        openStatus = archive_read_open_filename(reader, input.path.fileSystemRepresentation, 262144);
    }
    if (ok && openStatus != ARCHIVE_OK) {
        NSString *message = ArchiveFailureMessage(reader);
        ok = Fail(&failure, ArchiveErrorCode(message, NO), message);
    }
    struct archive_entry *entry = NULL;
    int status = ARCHIVE_EOF;
    while (ok && (status = archive_read_next_header(reader, &entry)) != ARCHIVE_EOF) {
        @autoreleasepool {
            if (cancellation.cancelled) {
                ok = Fail(&failure, TweakBoxArchiveCancelled, NSLocalizedString(@"已取消解压", nil));
                break;
            }
            if (status < ARCHIVE_WARN) {
                NSString *message = ArchiveFailureMessage(reader);
                ok = Fail(&failure, ArchiveErrorCode(message, entry && archive_entry_is_encrypted(entry) > 0), message);
                break;
            }
            count++;
            NSString *name = EntryName(entry);
            NSString *relative = CleanRelativePath(name);
            if (!relative) {
                ok = Fail(&failure, TweakBoxArchiveInvalid, NSLocalizedString(@"压缩包包含越界路径或无效文件名", nil));
                break;
            }
            if (IgnoreMetadata(relative)) {
                if (archive_read_data_skip(reader) < ARCHIVE_WARN) {
                    ok = Fail(&failure, TweakBoxArchiveInvalid, ArchiveFailureMessage(reader));
                    break;
                }
                continue;
            }
            mode_t type = archive_entry_filetype(entry);
            if (archive_format(reader) == ARCHIVE_FORMAT_RAW) {
                if (archive_filter_code(reader, 0) == ARCHIVE_FILTER_NONE) {
                    ok = Fail(&failure, TweakBoxArchiveInvalid, NSLocalizedString(@"所选文件不是支持的压缩包", nil));
                    break;
                }
                relative = CleanRelativePath(input.lastPathComponent.stringByDeletingPathExtension);
                if (!relative.length) {
                    ok = Fail(&failure, TweakBoxArchiveInvalid, NSLocalizedString(@"压缩文件没有有效的文件名", nil));
                    break;
                }
            }
            // 部分 RAR 目录条目类型标成普通文件，靠名称末尾斜杠识别目录，
            // 否则会先建同名文件、后续子文件全部失败。
            BOOL directoryEntry = type == AE_IFDIR || [name hasSuffix:@"/"] || [name hasSuffix:@"\\"];
            if (archive_entry_symlink(entry) || archive_entry_hardlink(entry) ||
                !(type == AE_IFREG || type == AE_IFDIR)) {
                ok = Fail(
                    &failure, TweakBoxArchiveInvalid,
                    [NSString stringWithFormat:NSLocalizedString(
                                                   @"压缩包包含链接或特殊文件：%@。请使用普通源码文件重新压缩。", nil),
                                               relative]);
                break;
            }
            if (!relative.length) {
                if (directoryEntry)
                    continue;
                ok = Fail(&failure, TweakBoxArchiveInvalid, NSLocalizedString(@"压缩包包含空文件路径", nil));
                break;
            }
            NSString *target = [destination.path stringByAppendingPathComponent:relative];
            NSString *collision = relative.precomposedStringWithCanonicalMapping.lowercaseString;
            if (directoryEntry) {
                if ([seen containsObject:collision]) {
                    ok = Fail(&failure, TweakBoxArchiveInvalid,
                              [NSString stringWithFormat:NSLocalizedString(@"压缩包有重名文件：%@", nil), relative]);
                    break;
                }
                [seenDirectories addObject:collision];
                [extractedDirectories addObject:target];
                if (![fm createDirectoryAtPath:target withIntermediateDirectories:YES attributes:nil error:&failure] ||
                    archive_read_data_skip(reader) < ARCHIVE_WARN) {
                    if (!failure)
                        failure = ImportError(TweakBoxArchiveInvalid, ArchiveFailureMessage(reader));
                    ok = NO;
                    break;
                }
                continue;
            }
            if ([seen containsObject:collision] || [seenDirectories containsObject:collision]) {
                ok = Fail(&failure, TweakBoxArchiveInvalid,
                          [NSString stringWithFormat:NSLocalizedString(@"压缩包有重名文件：%@", nil), relative]);
                break;
            }
            [seen addObject:collision];
            la_int64_t declared = archive_entry_size(entry);
            // 单个文件名分量超过文件系统上限时明确报错，不落半截名。
            for (NSString *part in relative.pathComponents)
                if ([part lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 255) {
                    ok = Fail(&failure, TweakBoxArchiveInvalid,
                              NSLocalizedString(@"压缩包包含过长的文件名，无法解压", nil));
                    break;
                }
            if (!ok)
                break;
            // 展开大小超过可用空间时提前停，不写满磁盘才失败。
            if (declared > 0)
                declaredTotal += (unsigned long long)declared;
            if (available && declaredTotal > available.unsignedLongLongValue) {
                ok = Fail(&failure, TweakBoxArchiveInvalid,
                          NSLocalizedString(@"存储空间不足，无法解压此压缩包", nil));
                break;
            }
            [extractedDirectories addObject:target.stringByDeletingLastPathComponent];
            if (![fm createDirectoryAtPath:target.stringByDeletingLastPathComponent
                    withIntermediateDirectories:YES
                                     attributes:nil
                                          error:&failure]) {
                ok = NO;
                break;
            }
            int fd = open(target.fileSystemRepresentation, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0600);
            if (fd < 0) {
                ok = Fail(&failure, TweakBoxArchiveInvalid,
                          [NSString stringWithFormat:NSLocalizedString(@"创建解压文件失败：%@（%s）", nil), relative,
                                                     strerror(errno)]);
                break;
            }
            unsigned long long fileBytes = 0;
            char buffer[65536];
            la_ssize_t length;
            while ((length = archive_read_data(reader, buffer, sizeof(buffer))) > 0) {
                if (cancellation.cancelled) {
                    ok = Fail(&failure, TweakBoxArchiveCancelled, NSLocalizedString(@"已取消解压", nil));
                    break;
                }
                size_t written = 0;
                while (written < (size_t)length) {
                    ssize_t n = write(fd, buffer + written, (size_t)length - written);
                    if (n < 0 && errno == EINTR)
                        continue;
                    if (n <= 0) {
                        ok = Fail(&failure, TweakBoxArchiveInvalid,
                                  NSLocalizedString(@"写入解压文件失败，请检查剩余存储空间", nil));
                        break;
                    }
                    written += (size_t)n;
                }
                if (!ok)
                    break;
                fileBytes += (unsigned long long)length;
                total += (unsigned long long)length;
                if (progress)
                    progress(count, total);
            }
            if (length < 0 && ok) {
                NSString *message = ArchiveFailureMessage(reader);
                ok = Fail(&failure, ArchiveErrorCode(message, entry && archive_entry_is_encrypted(entry) > 0), message);
            }
            if (ok && archive_entry_size_is_set(entry) && declared >= 0 && fileBytes != (unsigned long long)declared)
                ok = Fail(&failure, TweakBoxArchiveInvalid,
                          NSLocalizedString(@"解压文件长度与记录不一致，压缩包可能已损坏", nil));
            if (close(fd) != 0 && ok)
                ok = Fail(&failure, TweakBoxArchiveInvalid, NSLocalizedString(@"保存解压文件失败", nil));
            if (ok) {
                // 解压出的文件只作数据，不执行其中脚本；修改时间统一
                // 设为当前解压时间，不保留包内时间。
                [fm setAttributes:@{
                    NSFilePosixPermissions : @(archive_entry_perm(entry) & 0111 ? 0700 : 0600),
                    NSFileModificationDate : extractedAt
                }
                     ofItemAtPath:target
                            error:nil];
                if (progress)
                    progress(count, total);
            }
        }
    }
    if (archive_read_free(reader) < ARCHIVE_WARN && ok)
        ok = Fail(&failure, TweakBoxArchiveInvalid, NSLocalizedString(@"压缩包校验失败", nil));
    if (cancellation.cancelled && ok)
        ok = Fail(&failure, TweakBoxArchiveCancelled, NSLocalizedString(@"已取消解压", nil));
    if (ok) {
        // 文件夹在子文件落盘后修改时间会被顶成落盘时刻，最后统一
        // 设回整批的解压时间（含隐式建出的中间目录与目标目录）。
        NSMutableSet<NSString *> *directories = [NSMutableSet new];
        for (NSString *directory in extractedDirectories) {
            NSString *path = directory;
            while ([path hasPrefix:destination.path]) {
                [directories addObject:path];
                if ([path isEqualToString:destination.path])
                    break;
                path = path.stringByDeletingLastPathComponent;
            }
        }
        for (NSString *directory in directories)
            [fm setAttributes:@{NSFileModificationDate : extractedAt} ofItemAtPath:directory error:nil];
    }
    if (!ok)
        [fm removeItemAtURL:destination error:nil];
    if (outError)
        *outError = failure;
    return ok;
}

BOOL TweakBoxExtractDebPackage(NSURL *input, NSURL *destination, NSProgress *cancellation, TweakBoxArchiveProgress progress,
                            NSError **outError) {
    NSFileManager *fm = NSFileManager.defaultManager;
    if ([fm fileExistsAtPath:destination.path])
        return Fail(outError, TweakBoxArchiveInvalid,
                    NSLocalizedString(@"解包目标已存在，未覆盖原有文件，请使用新目录", nil));
    NSFileHandle *header = [NSFileHandle fileHandleForReadingFromURL:input error:outError];
    if (!header)
        return NO;
    NSData *magic = [header readDataUpToLength:8 error:outError];
    [header closeFile];
    if (![magic isEqual:[@"!<arch>\n" dataUsingEncoding:NSASCIIStringEncoding]])
        return Fail(outError, TweakBoxArchiveInvalid, NSLocalizedString(@"不是有效的 Debian ar 包", nil));
    NSString *stage = [NSTemporaryDirectory()
        stringByAppendingPathComponent:[@"TweakBoxDeb-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    NSError *error = nil;
    BOOL ok = TweakBoxExtractArchive(input, [NSURL fileURLWithPath:stage], nil, cancellation, progress, &error);
    if (!ok) {
        if (outError)
            *outError = error;
        return NO;
    }
    NSArray *members = [fm contentsOfDirectoryAtPath:stage error:&error];
    NSString *dataArchive = nil, *controlArchive = nil;
    NSUInteger payloads = 0, controls = 0;
    for (NSString *name in members) {
        NSString *lower = name.lowercaseString;
        if ([lower hasPrefix:@"data.tar."] || [lower isEqual:@"data.tar"]) {
            dataArchive = name;
            payloads++;
        } else if ([lower hasPrefix:@"control.tar."] || [lower isEqual:@"control.tar"]) {
            controlArchive = name;
            controls++;
        }
    }
    NSData *version = [NSData dataWithContentsOfFile:[stage stringByAppendingPathComponent:@"debian-binary"]];
    if (payloads != 1 || controls != 1 || ![version isEqual:[@"2.0\n" dataUsingEncoding:NSASCIIStringEncoding]]) {
        [fm removeItemAtPath:stage error:nil];
        if (outError)
            *outError =
                ImportError(TweakBoxArchiveInvalid, NSLocalizedString(@"Debian 包缺少有效版本、唯一内容层或控制层", nil));
        return NO;
    }
    ok = [fm createDirectoryAtPath:destination.path.stringByDeletingLastPathComponent
        withIntermediateDirectories:YES
                         attributes:@{
                             NSFilePosixPermissions : @0700
                         }
                              error:&error];
    if (ok)
        ok = TweakBoxExtractArchive([NSURL fileURLWithPath:[stage stringByAppendingPathComponent:dataArchive]],
                                 destination, nil, cancellation, progress, &error);
    if (ok && controlArchive) {
        NSString *control = [destination.path stringByAppendingPathComponent:@"DEBIAN"];
        ok = TweakBoxExtractArchive([NSURL fileURLWithPath:[stage stringByAppendingPathComponent:controlArchive]],
                                 [NSURL fileURLWithPath:control], nil, cancellation, progress, &error);
    }
    [fm removeItemAtPath:stage error:nil];
    if (!ok)
        [fm removeItemAtURL:destination error:nil];
    if (outError)
        *outError = error;
    return ok;
}

#pragma mark - 压缩

// 待写入条目：[源路径, 包内相对路径, 是否目录, 大小, 修改时间, 权限]
typedef NSArray *TweakBoxZipEntry;

static NSString *ZipUniqueRelative(NSString *relative, NSMutableSet *seen) {
    NSString *candidate = relative;
    NSUInteger index = 2;
    while ([seen containsObject:candidate.precomposedStringWithCanonicalMapping.lowercaseString]) {
        NSString *folder = relative.stringByDeletingLastPathComponent;
        NSString *leaf = relative.lastPathComponent;
        NSString *base = leaf.stringByDeletingPathExtension;
        NSString *ext = leaf.pathExtension;
        // 包内重名与文件页同一风格：name (2)、name (3)…
        NSString *renamed = ext.length ? [NSString stringWithFormat:@"%@ (%lu).%@", base, (unsigned long)index, ext]
                                       : [NSString stringWithFormat:@"%@ (%lu)", leaf, (unsigned long)index];
        candidate = folder.length ? [folder stringByAppendingPathComponent:renamed] : renamed;
        index++;
    }
    [seen addObject:candidate.precomposedStringWithCanonicalMapping.lowercaseString];
    return candidate;
}

// 补齐中间目录条目，保证空目录与层级在解压后原样还原。
static void ZipEnsureParents(NSString *relative, time_t mtime, NSMutableArray *entries, NSMutableSet *seen) {
    NSArray<NSString *> *parts = relative.pathComponents;
    NSString *current = @"";
    for (NSUInteger i = 0; i + 1 < parts.count; i++) {
        current = current.length ? [current stringByAppendingPathComponent:parts[i]] : parts[i];
        if ([seen containsObject:current.precomposedStringWithCanonicalMapping.lowercaseString])
            continue;
        [seen addObject:current.precomposedStringWithCanonicalMapping.lowercaseString];
        [entries addObject:@[ @"", current, @YES, @0, @(mtime), @0755 ]];
    }
}

static BOOL ZipCollect(NSString *source, NSString *relative, NSMutableArray *entries, NSMutableSet *seen,
                       NSProgress *cancellation, NSError **error) {
    if (cancellation.cancelled)
        return Fail(error, TweakBoxArchiveCancelled, NSLocalizedString(@"已取消压缩", nil));
    struct stat info;
    if (lstat(source.fileSystemRepresentation, &info) != 0)
        return Fail(error, TweakBoxArchiveInvalid,
                    [NSString stringWithFormat:NSLocalizedString(@"压缩源文件不存在：%@", nil),
                                               source.lastPathComponent]);
    if (S_ISLNK(info.st_mode) && stat(source.fileSystemRepresentation, &info) != 0)
        return Fail(error, TweakBoxArchiveInvalid,
                    [NSString stringWithFormat:NSLocalizedString(@"包含链接指向不存在的文件：%@", nil),
                                               source.lastPathComponent]);
    // 相对路径只取安全分量，防 ../ 越出包内层级。
    NSMutableArray<NSString *> *parts = [NSMutableArray new];
    for (NSString *part in [relative componentsSeparatedByString:@"/"])
        if (part.length && ![part isEqual:@"."] && ![part isEqual:@".."])
            [parts addObject:part];
    if (!parts.count)
        return Fail(error, TweakBoxArchiveInvalid,
                    [NSString stringWithFormat:NSLocalizedString(@"压缩源文件不存在：%@", nil),
                                               source.lastPathComponent]);
    relative = [parts componentsJoinedByString:@"/"];
    ZipEnsureParents(relative, info.st_mtime, entries, seen);
    relative = ZipUniqueRelative(relative, seen);
    if (S_ISDIR(info.st_mode)) {
        [entries addObject:@[ source, relative, @YES, @0, @(info.st_mtime), @0755 ]];
        NSArray<NSString *> *children = [[NSFileManager.defaultManager contentsOfDirectoryAtPath:source error:error]
            sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
        if (!children)
            return NO;
        for (NSString *child in children)
            if (!ZipCollect([source stringByAppendingPathComponent:child],
                            [relative stringByAppendingPathComponent:child], entries, seen, cancellation, error))
                return NO;
        return YES;
    }
    if (!S_ISREG(info.st_mode))
        return Fail(error, TweakBoxArchiveInvalid,
                    [NSString stringWithFormat:NSLocalizedString(@"包含特殊文件，无法压缩：%@", nil),
                                               source.lastPathComponent]);
    [entries addObject:@[
        source, relative, @NO, @((unsigned long long)info.st_size), @(info.st_mtime),
        @((info.st_mode & 0111) ? 0755 : 0644)
    ]];
    return YES;
}

// 已压缩格式再 deflate 只耗电不省空间，直接存储。
static BOOL ZipStoreOnly(NSString *relative) {
    static NSSet *extensions;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        extensions = [NSSet setWithArray:@[
            @"zip", @"ipa", @"tipa", @"deb", @"jar", @"7z", @"rar", @"gz", @"bz2", @"xz", @"png", @"jpg", @"jpeg",
            @"gif", @"heic", @"heif", @"webp", @"mp3", @"mp4", @"mov", @"m4a", @"aac", @"flac", @"pdf", @"epub"
        ]];
    });
    return [extensions containsObject:relative.pathExtension.lowercaseString];
}

BOOL TweakBoxCreateArchive(NSArray<NSURL *> *sources, NSArray<NSString *> *relativePaths, NSURL *destination,
                           TweakBoxArchiveFormat format, TweakBoxArchiveLevel level, NSString *password,
                           NSProgress *cancellation, TweakBoxArchiveProgress progress, NSError **outError) {
    if (!sources.count || sources.count != relativePaths.count)
        return Fail(outError, TweakBoxArchiveInvalid, NSLocalizedString(@"没有可压缩的文件", nil));
    NSMutableArray *entries = [NSMutableArray new];
    NSMutableSet *seen = [NSMutableSet new];
    for (NSUInteger i = 0; i < sources.count; i++)
        if (!ZipCollect(sources[i].path, relativePaths[i], entries, seen, cancellation, outError))
            return NO;
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *folder = destination.path.stringByDeletingLastPathComponent;
    if (![fm createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:outError])
        return NO;
    // 先写同目录临时文件，全部成功才换到目标，失败/取消不留半成品。
    NSString *temporary = [folder stringByAppendingPathComponent:
                                      [NSString stringWithFormat:@".TweakBoxArchive-%@.tmp", NSUUID.UUID.UUIDString]];
    struct archive *writer = archive_write_new();
    // 三档级别映射到各格式的 compression-level：
    // zip/gzip 1/6/9，7z 1/5/9，zstd 1/3/10（更高档在手机上过慢）。
    const char *levelText = level == TweakBoxArchiveLevelFast ? "1"
                            : level == TweakBoxArchiveLevelMaximum
                                ? (format == TweakBoxArchiveFormatTarZstd ? "10" : "9")
                                : (format == TweakBoxArchiveFormatSevenZip ? "5"
                                   : format == TweakBoxArchiveFormatTarZstd ? "3" : "6");
    BOOL configured = YES;
    switch (format) {
    case TweakBoxArchiveFormatSevenZip:
        configured = archive_write_set_format_7zip(writer) == ARCHIVE_OK &&
                     archive_write_set_format_option(writer, "7zip", "compression-level", levelText) == ARCHIVE_OK;
        break;
    case TweakBoxArchiveFormatTarGzip:
        configured = archive_write_set_format_gnutar(writer) == ARCHIVE_OK &&
                     archive_write_add_filter_gzip(writer) == ARCHIVE_OK &&
                     archive_write_set_filter_option(writer, "gzip", "compression-level", levelText) == ARCHIVE_OK;
        break;
    case TweakBoxArchiveFormatTarZstd:
        configured = archive_write_set_format_gnutar(writer) == ARCHIVE_OK &&
                     archive_write_add_filter_zstd(writer) == ARCHIVE_OK &&
                     archive_write_set_filter_option(writer, "zstd", "compression-level", levelText) == ARCHIVE_OK;
        break;
    case TweakBoxArchiveFormatZip:
    default:
        archive_write_set_format_zip(writer);
        archive_write_set_format_option(writer, "zip", "compression", "deflate");
        archive_write_set_format_option(writer, "zip", "compression-level", levelText);
        // hdrcharset 保证中文文件名带 UTF-8 标志，Windows 解压不乱码；
        // zip64 保证单文件/总量超过 4 GB 与条目超过 65535 个都能写。
        archive_write_set_format_option(writer, "zip", "hdrcharset", "UTF-8");
        archive_write_set_format_option(writer, "zip", "zip64", "1");
        if (password.length) {
            // AES-256 加密：任一步不支持就明确报错，绝不静默生成无密码包。
            configured = archive_write_set_passphrase(writer, password.UTF8String) == ARCHIVE_OK &&
                         archive_write_set_format_option(writer, "zip", "encryption", "aes256") == ARCHIVE_OK;
            if (!configured) {
                archive_write_free(writer);
                return Fail(outError, TweakBoxArchiveInvalid,
                            NSLocalizedString(@"当前系统不支持 zip 加密，未生成压缩包", nil));
            }
        }
        break;
    }
    if (!configured) {
        archive_write_free(writer);
        return Fail(outError, TweakBoxArchiveInvalid,
                    NSLocalizedString(@"当前系统不支持所选压缩格式，未生成压缩包", nil));
    }
    BOOL ok = archive_write_open_filename(writer, temporary.fileSystemRepresentation) == ARCHIVE_OK;
    NSError *failure = nil;
    NSUInteger files = 0;
    unsigned long long bytes = 0;
    char buffer[65536];
    for (TweakBoxZipEntry entry in entries) {
        @autoreleasepool {
            if (!ok)
                break;
            if (cancellation.cancelled) {
                ok = Fail(&failure, TweakBoxArchiveCancelled, NSLocalizedString(@"已取消压缩", nil));
                break;
            }
            NSString *source = entry[0], *relative = entry[1];
            BOOL isDirectory = [entry[2] boolValue];
            unsigned long long size = [entry[3] unsignedLongLongValue];
            if (format == TweakBoxArchiveFormatZip) {
                if (isDirectory || ZipStoreOnly(relative))
                    archive_write_zip_set_compression_store(writer);
                else
                    archive_write_zip_set_compression_deflate(writer);
            }
            struct archive_entry *header = archive_entry_new();
            archive_entry_set_pathname_utf8(header,
                                            isDirectory ? [relative stringByAppendingString:@"/"].UTF8String
                                                        : relative.UTF8String);
            archive_entry_set_filetype(header, isDirectory ? AE_IFDIR : AE_IFREG);
            archive_entry_set_perm(header, [entry[5] intValue]);
            archive_entry_set_size(header, (la_int64_t)size);
            time_t stamp = [entry[4] longLongValue];
            archive_entry_set_mtime(header, TweakBoxIsValidFileTime(stamp) ? stamp : time(NULL), 0);
            ok = archive_write_header(writer, header) == ARCHIVE_OK;
            archive_entry_free(header);
            if (!ok || isDirectory)
                continue;
            int fd = open(source.fileSystemRepresentation, O_RDONLY);
            if (fd < 0) {
                ok = Fail(&failure, TweakBoxArchiveInvalid,
                          [NSString stringWithFormat:NSLocalizedString(@"读取文件失败：%@", nil),
                                                     source.lastPathComponent]);
                break;
            }
            unsigned long long written = 0;
            ssize_t length;
            while ((length = read(fd, buffer, sizeof(buffer))) > 0) {
                if (cancellation.cancelled) {
                    ok = Fail(&failure, TweakBoxArchiveCancelled, NSLocalizedString(@"已取消压缩", nil));
                    break;
                }
                if (archive_write_data(writer, buffer, (size_t)length) != length) {
                    ok = NO;
                    break;
                }
                written += (unsigned long long)length;
                bytes += (unsigned long long)length;
                if (progress)
                    progress(files, bytes);
            }
            close(fd);
            if (ok && (length < 0 || written != size))
                ok = Fail(&failure, TweakBoxArchiveInvalid,
                          [NSString stringWithFormat:NSLocalizedString(@"文件在压缩过程中发生变化：%@", nil),
                                                     source.lastPathComponent]);
            files++;
            if (ok && progress)
                progress(files, bytes);
        }
    }
    if (archive_write_close(writer) != ARCHIVE_OK)
        ok = NO;
    if (!ok && !failure) {
        const char *raw = archive_error_string(writer);
        NSString *detail = raw ? [NSString stringWithUTF8String:raw] : nil;
        failure = ImportError(TweakBoxArchiveInvalid,
                              detail.length ? [NSString stringWithFormat:NSLocalizedString(@"创建压缩包失败：%@", nil),
                                                                         detail]
                                            : NSLocalizedString(@"创建压缩包失败，请检查剩余存储空间", nil));
    }
    archive_write_free(writer);
    if (ok) {
        [fm removeItemAtPath:destination.path error:nil];
        ok = [fm moveItemAtPath:temporary toPath:destination.path error:&failure];
    }
    if (!ok)
        [fm removeItemAtPath:temporary error:nil];
    if (outError)
        *outError = failure;
    return ok;
}

BOOL TweakBoxCreateZipArchive(NSArray<NSURL *> *sources, NSArray<NSString *> *relativePaths, NSURL *destination,
                              NSProgress *cancellation, TweakBoxArchiveProgress progress, NSError **error) {
    return TweakBoxCreateArchive(sources, relativePaths, destination, TweakBoxArchiveFormatZip,
                                 TweakBoxArchiveLevelStandard, nil, cancellation, progress, error);
}

#pragma mark - 项目识别

static BOOL SkipDirectory(NSString *name) {
    return [@[
               @".git", @".svn", @".theos", @".build", @"build", @"DerivedData", @"packages", @"node_modules",
               @"__MACOSX", @"SDK", @"ClangInclude"
           ] containsObject:name] ||
           [@[ @"framework", @"xcframework", @"app", @"bundle", @"xcodeproj", @"xcworkspace" ]
               containsObject:name.pathExtension.lowercaseString];
}
static NSArray *SourceFiles(NSString *root, NSError **error) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSMutableArray *sources = [NSMutableArray new];
    NSDirectoryEnumerator *enumerator = [fm enumeratorAtPath:root];
    for (NSString *relative in enumerator) {
        NSDictionary *attributes = [enumerator fileAttributes];
        if ([attributes[NSFileType] isEqual:NSFileTypeDirectory]) {
            if (SkipDirectory(relative.lastPathComponent))
                [enumerator skipDescendants];
            continue;
        }
        if (![attributes[NSFileType] isEqual:NSFileTypeRegular])
            continue;
        if ([@[ @"x", @"xm", @"m", @"mm", @"c", @"cc", @"cpp", @"cxx" ] containsObject:relative.pathExtension.lowercaseString])
            [sources addObject:relative];
    }
    return [sources sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
}
static NSDictionary *ReadManifest(NSString *root, NSError **error) {
    NSData *data = [NSData dataWithContentsOfFile:[root stringByAppendingPathComponent:@"TweakBox.json"]
                                          options:0
                                            error:error];
    if (!data)
        return nil;
    id result = [NSJSONSerialization JSONObjectWithData:data options:0 error:error];
    if (![result isKindOfClass:NSDictionary.class]) {
        if (error)
            *error =
                ImportError(TweakBoxArchiveProjectInvalid, NSLocalizedString(@"TweakBox.json 应为 JSON 对象", nil));
        return nil;
    }
    return result;
}

NSArray<NSDictionary *> *TweakBoxArchiveProjects(NSString *root, NSProgress *cancellation, NSError **error) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSMutableArray *candidates = [NSMutableArray new];
    NSMutableArray *queue = [NSMutableArray arrayWithObject:root];
    while (queue.count) {
        if (cancellation.cancelled) {
            if (error)
                *error = ImportError(TweakBoxArchiveCancelled, NSLocalizedString(@"已取消工程识别", nil));
            return nil;
        }
        NSString *path = queue.firstObject;
        [queue removeObjectAtIndex:0];
        NSArray *names = [fm contentsOfDirectoryAtPath:path error:error];
        if (!names)
            return nil;
        BOOL manifest = [names containsObject:@"TweakBox.json"];
        BOOL marker = manifest || [names containsObject:@"control"] || [names containsObject:@"Makefile"] ||
                      [names containsObject:@"makefile"];
        if (marker) {
            NSArray *sources = SourceFiles(path, error);
            if (!sources)
                return nil;
            if (sources.count || manifest) {
                NSDictionary *config = manifest ? ReadManifest(path, nil) : nil;
                NSString *name =
                    [config[@"name"] isKindOfClass:NSString.class] ? config[@"name"] : path.lastPathComponent;
                [candidates addObject:@{
                    @"root" : path,
                    @"name" : name,
                    @"relative" : [path isEqual:root] ? NSLocalizedString(@"压缩包根目录", nil)
                                                      : [path substringFromIndex:root.length + 1],
                    @"sources" : @(sources.count)
                }];
                continue;
            }
        }
        for (NSString *name in [names sortedArrayUsingSelector:@selector(localizedStandardCompare:)]) {
            if (SkipDirectory(name))
                continue;
            NSString *child = [path stringByAppendingPathComponent:name];
            if ([[fm attributesOfItemAtPath:child error:nil][NSFileType] isEqual:NSFileTypeDirectory] &&
                [child substringFromIndex:root.length].pathComponents.count <= 32)
                [queue addObject:child];
        }
    }
    if (candidates.count)
        return candidates;
    NSArray *sources = SourceFiles(root, error);
    if (!sources)
        return nil;
    if (!sources.count) {
        if (error)
            *error = ImportError(TweakBoxArchiveProjectInvalid,
                                 NSLocalizedString(@"压缩包中没有识别到 Objective-C、C/C++ 或 Logos 源码工程", nil));
        return nil;
    }
    // 只去掉共同的包裹目录，源码旁的头文件与资源保留。
    NSString *project = root;
    while (YES) {
        NSMutableArray *useful = [NSMutableArray new];
        for (NSString *name in [fm contentsOfDirectoryAtPath:project error:nil])
            if (!IgnoreMetadata(name) && ![name hasPrefix:@"."])
                [useful addObject:name];
        if (useful.count != 1)
            break;
        NSString *child = [project stringByAppendingPathComponent:useful.firstObject];
        if (![[fm attributesOfItemAtPath:child error:nil][NSFileType] isEqual:NSFileTypeDirectory] ||
            SkipDirectory(child.lastPathComponent))
            break;
        project = child;
    }
    return @[ @{
        @"root" : project,
        @"name" : project.lastPathComponent,
        @"relative" : [project isEqual:root] ? NSLocalizedString(@"压缩包根目录", nil)
                                             : [project substringFromIndex:root.length + 1],
        @"sources" : @(sources.count)
    } ];
}

#pragma mark - 项目准备

NSDictionary *TweakBoxPrepareImportedProject(NSString *root, NSString *fallbackName, NSError **error) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *manifest = [root stringByAppendingPathComponent:@"TweakBox.json"];
    BOOL existing = [fm fileExistsAtPath:manifest];
    NSMutableDictionary *config = existing ? [ReadManifest(root, error) mutableCopy] : [NSMutableDictionary new];
    if (!config)
        return nil;
    for (NSString *key in @[
             @"packageSchemes", @"sources", @"includeDirectories", @"defines", @"warningFlags", @"frameworks",
             @"privateFrameworks", @"libraries", @"forcedIncludes", @"importNotes"
         ]) {
        id value = config[key];
        if (!value)
            continue;
        if (![value isKindOfClass:NSArray.class]) {
            if (error)
                *error = ImportError(TweakBoxArchiveProjectInvalid,
                                     [key stringByAppendingString:NSLocalizedString(@" 应为数组", nil)]);
            return nil;
        }
        for (id item in value)
            if (![item isKindOfClass:NSString.class]) {
                if (error)
                    *error = ImportError(TweakBoxArchiveProjectInvalid,
                                         [key stringByAppendingString:NSLocalizedString(@" 应只包含字符串", nil)]);
                return nil;
            }
    }
    for (NSString *key in @[
             @"name", @"productName", @"prefixHeader", @"logosGenerator",
             @"cxxStandard", @"cStandard", @"outputPattern-deb",
             @"outputPattern-dylib"
         ])
        if (config[key] && ![config[key] isKindOfClass:NSString.class]) {
            if (error)
                *error = ImportError(TweakBoxArchiveProjectInvalid,
                                     [key stringByAppendingString:NSLocalizedString(@" 应为字符串", nil)]);
            return nil;
        }
    if (config[@"packageSchemes"] && ![config[@"packageSchemes"] count]) {
        if (error)
            *error = ImportError(TweakBoxArchiveProjectInvalid, NSLocalizedString(@"packageSchemes 至少选择一项", nil));
        return nil;
    }
    for (NSString *scheme in config[@"packageSchemes"])
        if (![@[ @"rootless", @"rootful", @"roothide" ] containsObject:scheme]) {
            if (error)
                *error = ImportError(TweakBoxArchiveProjectInvalid, NSLocalizedString(@"packageSchemes 包类型无效", nil));
            return nil;
        }
    for (NSString *key in @[ @"packageScheme", @"cpuArchitecture" ]) {
        NSArray *allowed =
            [key isEqual:@"packageScheme"] ? @[ @"rootless", @"rootful", @"roothide" ] : @[ @"arm64", @"arm64e" ];
        if (config[key] && ![allowed containsObject:config[key]]) {
            if (error)
                *error = ImportError(TweakBoxArchiveProjectInvalid,
                                     [key stringByAppendingString:NSLocalizedString(@" 值不受支持", nil)]);
            return nil;
        }
    }
    for (NSString *key in @[ @"package", @"exportDylib", @"collectErrors", @"objcArc" ])
        if (config[key] && ![config[key] isKindOfClass:NSNumber.class]) {
            if (error)
                *error = ImportError(TweakBoxArchiveProjectInvalid,
                                     [key stringByAppendingString:NSLocalizedString(@" 应为布尔值", nil)]);
            return nil;
        }
    if (config[@"resources"]) {
        BOOL valid = [config[@"resources"] isKindOfClass:NSArray.class];
        if (valid)
            for (id resource in config[@"resources"])
                valid = valid && [resource isKindOfClass:NSDictionary.class] &&
                        [resource[@"source"] isKindOfClass:NSString.class] &&
                        [resource[@"destination"] isKindOfClass:NSString.class];
        if (!valid) {
            if (error)
                *error = ImportError(TweakBoxArchiveProjectInvalid,
                                     NSLocalizedString(@"resources 应为 source/destination 对象数组", nil));
            return nil;
        }
    }
    NSArray *sources = existing && config[@"sources"] ? config[@"sources"] : nil;
    NSDictionary *makeResult = existing
                                   ? @{@"settings" : @{},
                                       @"unresolved" : @{},
                                       @"notes" : @[]}
                                   : TweakBoxReadTheosMakefile(root, error);
    if (!makeResult)
        return nil;
    NSDictionary *make = makeResult[@"settings"], *unresolved = makeResult[@"unresolved"];
    NSArray *targets = make[@"TWEAK_NAME"] ?: make[@"LIBRARY_NAME"];
    NSString *target = targets.count == 1 ? targets.firstObject : nil;
    NSString *sourceKey = target ? [target stringByAppendingString:@"_FILES"] : nil;
    if ((sourceKey && unresolved[sourceKey]) || unresolved[@"TWEAK_NAME"] || unresolved[@"LIBRARY_NAME"]) {
        if (error)
            *error = ImportError(
                TweakBoxArchiveProjectInvalid,
                NSLocalizedString(
                    @"Makefile 源列表含尚未支持的表达式，请在 TweakBox.json 中明确配置 sources；未执行 shell 或自定义命令。",
                    nil));
        return nil;
    }
    if (([make[@"TWEAK_NAME"] count] && [make[@"LIBRARY_NAME"] count]) || targets.count > 1) {
        if (error)
            *error = ImportError(
                TweakBoxArchiveProjectInvalid,
                NSLocalizedString(@"Makefile 包含多个构建目标，请分别导入并配置 TweakBox.json。", nil));
        return nil;
    }
    NSArray *makeSources = sourceKey ? make[sourceKey] : nil;
    if (makeSources)
        sources = [NSOrderedSet orderedSetWithArray:makeSources].array;
    else if (!sources)
        sources = SourceFiles(root, error);
    if ([sources isKindOfClass:NSArray.class])
        sources = [NSOrderedSet orderedSetWithArray:sources].array;
    if (![sources isKindOfClass:NSArray.class] || !sources.count) {
        if (error)
            *error = ImportError(TweakBoxArchiveProjectInvalid, NSLocalizedString(@"工程没有配置可编译的源码文件", nil));
        return nil;
    }
    for (id source in sources) {
        NSString *relative = [source isKindOfClass:NSString.class] ? CleanRelativePath(source) : nil;
        NSDictionary *attributes =
            relative ? [fm attributesOfItemAtPath:[root stringByAppendingPathComponent:relative] error:nil] : nil;
        if (!relative.length || ![attributes[NSFileType] isEqual:NSFileTypeRegular] ||
            ![@[ @"x", @"xm", @"m", @"mm", @"c", @"cc", @"cpp", @"cxx" ] containsObject:relative.pathExtension.lowercaseString]) {
            if (error)
                *error =
                    ImportError(TweakBoxArchiveProjectInvalid,
                                [NSString stringWithFormat:NSLocalizedString(@"工程源码路径无效：%@", nil), source]);
            return nil;
        }
    }
    BOOL needsSourceList = existing && ![config[@"sources"] isEqual:sources];
    if (needsSourceList)
        config[@"sources"] = sources;
    if (!existing) {
        NSString *name = fallbackName.length ? fallbackName : root.lastPathComponent;
        config[@"name"] = name;
        config[@"sources"] = sources;
        NSMutableSet *includes = [NSMutableSet setWithObject:@"."];
        NSDirectoryEnumerator *files = [fm enumeratorAtPath:root];
        for (NSString *path in files) {
            if ([[files fileAttributes][NSFileType] isEqual:NSFileTypeDirectory]) {
                if (SkipDirectory(path.lastPathComponent))
                    [files skipDescendants];
                continue;
            }
            if ([@[ @"h", @"hpp" ] containsObject:path.pathExtension.lowercaseString])
                [includes addObject:path.stringByDeletingLastPathComponent.length
                                        ? path.stringByDeletingLastPathComponent
                                        : @"."];
        }
        config[@"includeDirectories"] = [includes.allObjects sortedArrayUsingSelector:@selector(compare:)];
        config[@"frameworks"] = @[ @"Foundation", @"UIKit" ];
        config[@"libraries"] = @[];
        if (target.length) {
            config[@"productName"] = target;
            NSArray *frameworks = [(make[@"ADDITIONAL_FRAMEWORKS"] ?: @[
            ]) arrayByAddingObjectsFromArray:make[[target stringByAppendingString:@"_FRAMEWORKS"]] ?: @[]];
            if (frameworks.count)
                config[@"frameworks"] = [@[ @"Foundation", @"UIKit" ] arrayByAddingObjectsFromArray:frameworks];
            NSArray *libraries = [(make[@"ADDITIONAL_LIBRARIES"] ?: @[
            ]) arrayByAddingObjectsFromArray:make[[target stringByAppendingString:@"_LIBRARIES"]] ?: @[]];
            if (libraries)
                config[@"libraries"] = libraries;
            NSMutableArray *defines = [NSMutableArray new], *warnings = [NSMutableArray new],
                           *forced = [NSMutableArray new];
            NSMutableArray *flags = [NSMutableArray new];
            for (NSString *suffix in @[ @"CFLAGS", @"CCFLAGS", @"OBJCFLAGS" ]) {
                [flags addObjectsFromArray:make[[@"ADDITIONAL_" stringByAppendingString:suffix]] ?: @[]];
                [flags addObjectsFromArray:make[[target stringByAppendingFormat:@"_%@", suffix]] ?: @[]];
            }
            for (NSUInteger i = 0; i < flags.count; i++) {
                NSString *flag = flags[i], *value = nil;
                if ([@[ @"-D", @"-I", @"-include" ] containsObject:flag]) {
                    if (i + 1 < flags.count)
                        value = flags[++i];
                }
                if ([flag isEqual:@"-D"] && value)
                    [defines addObject:value];
                else if ([flag hasPrefix:@"-D"] && flag.length > 2)
                    [defines addObject:[flag substringFromIndex:2]];
                else if ([flag isEqual:@"-I"] && value) {
                    NSString *relative = [value isEqual:@"."] ? @"." : CleanRelativePath(value);
                    if (relative)
                        [includes addObject:relative];
                } else if ([flag hasPrefix:@"-I"] && flag.length > 2) {
                    NSString *relative = CleanRelativePath([flag substringFromIndex:2]);
                    if (relative)
                        [includes addObject:relative];
                } else if ([flag isEqual:@"-include"] && value) {
                    NSString *relative = CleanRelativePath(value);
                    if (relative.length)
                        [forced addObject:relative];
                } else if ([flag hasPrefix:@"-W"] || [flag isEqual:@"-w"])
                    [warnings addObject:flag];
                else if ([flag isEqual:@"-fno-objc-arc"])
                    config[@"objcArc"] = @NO;
                else if ([flag isEqual:@"-fobjc-arc"])
                    config[@"objcArc"] = @YES;
                else if ([flag hasPrefix:@"-std="]) {
                    NSString *standard = [flag substringFromIndex:5];
                    if ([standard containsString:@"++"])
                        config[@"cxxStandard"] = standard;
                    else
                        config[@"cStandard"] = standard;
                }
            }
            config[@"defines"] = [NSOrderedSet orderedSetWithArray:defines].array;
            config[@"warningFlags"] = [NSOrderedSet orderedSetWithArray:warnings].array;
            config[@"includeDirectories"] = [includes.allObjects sortedArrayUsingSelector:@selector(compare:)];
            if (forced.count)
                config[@"forcedIncludes"] = [NSOrderedSet orderedSetWithArray:forced].array;
            NSArray *privateFrameworks =
                [(make[@"ADDITIONAL_PRIVATE_FRAMEWORKS"] ?: @[])
                    arrayByAddingObjectsFromArray:make[[target stringByAppendingString:@"_PRIVATE_FRAMEWORKS"]] ?: @[]];
            if (privateFrameworks.count) {
                config[@"privateFrameworks"] = [NSOrderedSet orderedSetWithArray:privateFrameworks].array;
                config[@"frameworks"] =
                    [NSOrderedSet orderedSetWithArray:[config[@"frameworks"]
                                                           arrayByAddingObjectsFromArray:privateFrameworks]]
                        .array;
            }
            NSMutableArray *linkFlags = [NSMutableArray new];
            [linkFlags addObjectsFromArray:make[@"ADDITIONAL_LDFLAGS"] ?: @[]];
            [linkFlags addObjectsFromArray:make[[target stringByAppendingString:@"_LDFLAGS"]] ?: @[]];
            NSMutableArray *linkLibraries = [config[@"libraries"] mutableCopy],
                           *linkFrameworks = [config[@"frameworks"] mutableCopy];
            for (NSUInteger i = 0; i < linkFlags.count; i++) {
                NSString *flag = linkFlags[i];
                if ([flag hasPrefix:@"-l"] && flag.length > 2)
                    [linkLibraries addObject:[flag substringFromIndex:2]];
                else if ([flag isEqual:@"-framework"] && i + 1 < linkFlags.count)
                    [linkFrameworks addObject:linkFlags[++i]];
            }
            config[@"frameworks"] = [NSOrderedSet orderedSetWithArray:linkFrameworks].array;
            config[@"libraries"] = [NSOrderedSet orderedSetWithArray:linkLibraries].array;
            NSString *generator = [make[@"LOGOS_DEFAULT_GENERATOR"] firstObject];
            if ([@[ @"internal", @"MobileSubstrate", @"libhooker" ] containsObject:generator])
                config[@"logosGenerator"] = generator;
        }
        if ([makeResult[@"present"] boolValue]) {
            NSMutableArray *notes = [makeResult[@"notes"] mutableCopy];
            [notes
                addObject:
                    NSLocalizedString(
                        @"已在本机解析常用 Make 变量、wildcard 和静态配置；SCHEME 按 rootless 选择。未执行 make、shell、配方或安装命令；未识别的编译/链接参数请核对。",
                        nil)];
            for (NSString *key in [unresolved.allKeys sortedArrayUsingSelector:@selector(compare:)])
                if (target && [key hasPrefix:[target stringByAppendingString:@"_"]])
                    [notes addObject:[NSLocalizedString(@"待手动补充的 Make 变量：", nil) stringByAppendingString:key]];
            config[@"importNotes"] = notes;
        }
        // Logos 默认 MobileSubstrate 生成器需要 CydiaSubstrate 链接；internal 不需要。
        // libhooker 未内置头文件与链接库：工程自带齐全才放行，否则明确拒绝。
        BOOL hasLogos = NO;
        for (NSString *source in sources)
            hasLogos = hasLogos || [@[ @"x", @"xm" ] containsObject:source.pathExtension.lowercaseString];
        NSString *generator = config[@"logosGenerator"];
        if (hasLogos && [generator isEqual:@"libhooker"]) {
            BOOL header = [fm fileExistsAtPath:[root stringByAppendingPathComponent:@"libhooker/libblackjack.h"]] ||
                          [fm fileExistsAtPath:[root stringByAppendingPathComponent:@"include/libhooker/libblackjack.h"]];
            BOOL library = NO;
            for (NSString *file in [fm contentsOfDirectoryAtPath:root error:nil])
                library = library || [file hasPrefix:@"libblackjack."];
            if (!header || !library) {
                if (error)
                    *error = ImportError(
                        TweakBoxArchiveProjectInvalid,
                        NSLocalizedString(
                            @"不支持 libhooker 生成器：未内置 libhooker/libblackjack.h 头文件与 libblackjack 链接库。"
                            @"请改用 MobileSubstrate 或 internal 生成器，或在工程根目录自备 libhooker/libblackjack.h 与 libblackjack 库后重试。",
                            nil));
                return nil;
            }
            config[@"libraries"] =
                [NSOrderedSet orderedSetWithArray:[(config[@"libraries"] ?: @[]) arrayByAddingObject:@"blackjack"]]
                    .array;
        } else if (hasLogos && ![generator isEqual:@"internal"]) {
            config[@"frameworks"] = [NSOrderedSet
                                        orderedSetWithArray:[(config[@"frameworks"] ?: @[ @"Foundation", @"UIKit" ])
                                                                arrayByAddingObject:@"CydiaSubstrate"]]
                                        .array;
        }
        // 元数据原样保留；纯源码包默认构建 dylib。
        NSUInteger filterCount = 0;
        for (NSString *file in [fm contentsOfDirectoryAtPath:root error:nil])
            if ([file.pathExtension.lowercaseString isEqual:@"plist"])
                filterCount++;
        BOOL pureLibrary = [make[@"LIBRARY_NAME"] count] && ![make[@"TWEAK_NAME"] count];
        config[@"package"] =
            pureLibrary ? @NO
                        : @([fm fileExistsAtPath:[root stringByAppendingPathComponent:@"control"]] && filterCount == 1);
        config[@"collectErrors"] = @YES;
    }
    if (!existing || needsSourceList) {
        NSData *data = [NSJSONSerialization dataWithJSONObject:config options:NSJSONWritingPrettyPrinted error:error];
        if (!data || ![data writeToFile:manifest options:NSDataWritingAtomic error:error])
            return nil;
    }
    return @{
        @"sources" : sources,
        @"name" : [config[@"name"] isKindOfClass:NSString.class] ? config[@"name"]
                                                                 : (fallbackName ?: root.lastPathComponent),
        @"generatedManifest" : @(!existing)
    };
}
