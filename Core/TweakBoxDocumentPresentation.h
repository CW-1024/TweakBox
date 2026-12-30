// 文档副本发布：接收文件、构建产物、头文件导出的可见目录。
#import <Foundation/Foundation.h>
#import <sys/stat.h>

// 内部目录保持稳定路径；文件 App 里显示具名副本，工作目录不外露。
static inline BOOL TweakBoxRegularDocument(NSString *path, BOOL directory) {
    struct stat st;
    return path.length && lstat(path.fileSystemRepresentation, &st) == 0 &&
           (directory ? S_ISDIR(st.st_mode) : S_ISREG(st.st_mode));
}
static inline BOOL TweakBoxDocumentUUID(id value) {
    return [value isKindOfClass:NSString.class] && [[NSUUID alloc] initWithUUIDString:value] != nil;
}
static inline NSDictionary *TweakBoxDocumentJSON(NSString *path) {
    if (!TweakBoxRegularDocument(path, NO))
        return @{};
    NSDictionary *a = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
    if ([a[NSFileSize] unsignedLongLongValue] > 1024 * 1024)
        return @{};
    id v = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:path] ?: NSData.data
                                           options:0
                                             error:nil];
    return [v isKindOfClass:NSDictionary.class] ? v : @{};
}
static inline NSString *TweakBoxDocumentSafeName(NSString *name) {
    if (![name isKindOfClass:NSString.class])
        name = @"";
    NSMutableString *out = [NSMutableString new];
    [name
        enumerateSubstringsInRange:NSMakeRange(0, name.length)
                           options:NSStringEnumerationByComposedCharacterSequences
                        usingBlock:^(NSString *s, NSRange a, NSRange b, BOOL *stop) {
                            if ([out lengthOfBytesUsingEncoding:NSUTF8StringEncoding] +
                                    [s lengthOfBytesUsingEncoding:NSUTF8StringEncoding] >
                                100) {
                                *stop = YES;
                                return;
                            }
                            if ([s rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location == NSNotFound &&
                                ![s containsString:@"/"] && ![s containsString:@"\\"] && ![s containsString:@":"])
                                [out appendString:s];
                        }];
    NSString *clean =
        [out stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" .\n\t"]];
    return clean.length ? clean : NSLocalizedString(@"未命名文件", nil);
}
static inline BOOL TweakBoxDocumentHide(NSString *path) {
    if (!TweakBoxRegularDocument(path, YES) && !TweakBoxRegularDocument(path, NO))
        return NO;
    return [[NSURL fileURLWithPath:path] setResourceValue:@YES forKey:NSURLIsHiddenKey error:nil];
}
static inline BOOL TweakBoxDocumentWorkspace(NSString *name) {
    if ([@[ @"AIClassDumpInputs", @"Incoming", @"ClassDumpExports" ] containsObject:name])
        return YES;
    for (NSString *prefix in @[ @"Build-", @"Snapshot-", @"Imported-", @"ClassDump-" ])
        if ([name hasPrefix:prefix]) {
            NSString *suffix = [name substringFromIndex:prefix.length];
            if (TweakBoxDocumentUUID(suffix))
                return YES;
            if ([prefix isEqual:@"ClassDump-"] && suffix.length == 82 &&
                TweakBoxDocumentUUID([suffix substringToIndex:36]) &&
                [[suffix substringFromIndex:36] hasPrefix:@".previous-"] &&
                TweakBoxDocumentUUID([suffix substringFromIndex:46]))
                return YES;
        }
    return NO;
}
static inline BOOL TweakBoxDocumentUserDirectory(NSString *path, NSError **error) {
    if ([NSFileManager.defaultManager fileExistsAtPath:path] && !TweakBoxRegularDocument(path, YES))
        return NO;
    NSString *expected =
        [path.stringByStandardizingPath.stringByDeletingLastPathComponent.stringByResolvingSymlinksInPath
            stringByAppendingPathComponent:path.lastPathComponent];
    if (![path.stringByResolvingSymlinksInPath isEqual:expected])
        return NO;
    return [NSFileManager.defaultManager createDirectoryAtPath:path
                                   withIntermediateDirectories:YES
                                                    attributes:nil
                                                         error:error] &&
           TweakBoxRegularDocument(path, YES);
}
static inline NSString *TweakBoxDocumentStamp(NSString *path) {
    NSDate *date = [NSFileManager.defaultManager attributesOfItemAtPath:path
                                                                  error:nil][NSFileCreationDate] ?: NSDate.date;
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
    f.dateFormat = @"yyyy-MM-dd HHmmss";
    return [f stringFromDate:date];
}
static inline NSString *TweakBoxDocumentProjectName(NSString *root) {
    if (!TweakBoxRegularDocument(root, YES))
        return nil;
    NSString *name = TweakBoxDocumentJSON([root stringByAppendingPathComponent:@"MobileCompiler.json"])[@"name"];
    if ([name isKindOfClass:NSString.class] && name.length)
        return name;
    NSString *control = [root stringByAppendingPathComponent:@"control"];
    NSDictionary *a = [NSFileManager.defaultManager attributesOfItemAtPath:control error:nil];
    if (TweakBoxRegularDocument(control, NO) && [a[NSFileSize] unsignedLongLongValue] < 65536)
        for (NSString *line in [[NSString stringWithContentsOfFile:control encoding:NSUTF8StringEncoding
                                                             error:nil] componentsSeparatedByString:@"\n"])
            if ([line hasPrefix:@"Name:"])
                return
                    [[line substringFromIndex:5] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    return [root.lastPathComponent hasPrefix:@"Imported-"] ? NSLocalizedString(@"导入项目", nil)
                                                           : root.lastPathComponent;
}
static inline NSString *TweakBoxDocumentInputName(NSString *docs, NSString *identifier) {
    NSDictionary *meta = TweakBoxDocumentJSON([[[docs stringByAppendingPathComponent:@"AIClassDumpInputs"]
        stringByAppendingPathComponent:identifier] stringByAppendingPathComponent:@"metadata.json"]);
    NSString *name = meta[@"name"];
    if ([name isKindOfClass:NSString.class] && name.length)
        return name;
    meta = TweakBoxDocumentJSON([[docs stringByAppendingPathComponent:[@"ClassDump-" stringByAppendingString:identifier]]
        stringByAppendingPathComponent:@".tweakbox-display-name.json"]);
    name = meta[@"name"];
    if ([name isKindOfClass:NSString.class] && name.length)
        return name;
    NSString *support =
        NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
    meta = TweakBoxDocumentJSON([[[support stringByAppendingPathComponent:@"TweakBox/Binaries"]
        stringByAppendingPathComponent:identifier] stringByAppendingPathComponent:@"metadata.json"]);
    name = meta[@"name"];
    return [name isKindOfClass:NSString.class] && name.length ? name : NSLocalizedString(@"应用", nil);
}
static inline NSString *TweakBoxDocumentDisplayName(NSString *path) {
    NSString *raw = path.lastPathComponent;
    NSDictionary *meta = TweakBoxDocumentJSON([path stringByAppendingPathComponent:@"receipt.json"]);
    NSString *name = meta[@"name"];
    if ([name isKindOfClass:NSString.class] && name.length)
        return name;
    meta = TweakBoxDocumentJSON([path stringByAppendingPathComponent:@"metadata.json"]);
    name = meta[@"name"];
    if ([name isKindOfClass:NSString.class] && name.length)
        return name;
    if ([raw hasPrefix:@"Build-"] && TweakBoxDocumentUUID([raw substringFromIndex:6])) {
        meta = TweakBoxDocumentJSON([path stringByAppendingPathComponent:@".studio-cache-owner.json"]);
        name = TweakBoxDocumentProjectName(meta[@"project"]);
        return [NSString stringWithFormat:NSLocalizedString(@"%@ · 构建 · %@", nil),
                                          name ?: NSLocalizedString(@"项目", nil), TweakBoxDocumentStamp(path)];
    }
    if ([raw hasPrefix:@"Snapshot-"] && TweakBoxDocumentUUID([raw substringFromIndex:9]))
        return [NSString stringWithFormat:NSLocalizedString(@"%@ · 源码快照 · %@", nil),
                                          TweakBoxDocumentProjectName(path) ?: NSLocalizedString(@"项目", nil),
                                          TweakBoxDocumentStamp(path)];
    if ([raw hasPrefix:@"Imported-"] && TweakBoxDocumentUUID([raw substringFromIndex:9]))
        return [NSString stringWithFormat:@"%@ · %@",
                                          TweakBoxDocumentProjectName(path) ?: NSLocalizedString(@"导入项目", nil),
                                          TweakBoxDocumentStamp(path)];
    if ([raw hasPrefix:@"ClassDump-"] && raw.length >= 46) {
        NSString *identifier = [raw substringWithRange:NSMakeRange(10, 36)];
        if (TweakBoxDocumentUUID(identifier))
            return
                [NSString stringWithFormat:NSLocalizedString(@"%@ · 头文件 · %@", nil),
                                           TweakBoxDocumentInputName(path.stringByDeletingLastPathComponent, identifier),
                                           TweakBoxDocumentStamp(path)];
    }
    if (TweakBoxDocumentUUID(raw.stringByDeletingPathExtension) &&
        [path.stringByDeletingLastPathComponent.lastPathComponent isEqual:@"ClassDumpExports"])
        return [NSString stringWithFormat:NSLocalizedString(@"%@ · 头文件.zip", nil),
                                          TweakBoxDocumentInputName(
                                              path.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent,
                                              raw.stringByDeletingPathExtension)];
    return raw;
}
static inline NSDictionary *TweakBoxDocumentPresentIncoming(NSString *docs, NSDictionary *record, NSError **error) {
    @synchronized(NSFileManager.class) {
        NSString *identifier = record[@"id"], *file = record[@"path"], *name = record[@"name"];
        if (!TweakBoxDocumentUUID(identifier) || ![file isKindOfClass:NSString.class] ||
            ![name isKindOfClass:NSString.class] || ![name isEqual:name.lastPathComponent] ||
            ![file.lastPathComponent isEqual:name])
            return nil;
        NSFileManager *fm = NSFileManager.defaultManager;
        NSString *old = [[[docs stringByAppendingPathComponent:@"Incoming"] stringByAppendingPathComponent:identifier]
            stringByStandardizingPath];
        if (![fm fileExistsAtPath:old]) {
            NSString *existing = [docs stringByAppendingPathComponent:NSLocalizedString(@"接收文件", nil)];
            if (TweakBoxRegularDocument(existing, YES))
                for (NSString *entry in [fm contentsOfDirectoryAtPath:existing error:nil]) {
                    NSString *directory = [existing stringByAppendingPathComponent:entry];
                    if (!TweakBoxRegularDocument(directory, YES))
                        continue;
                    NSDictionary *saved = TweakBoxDocumentJSON([directory stringByAppendingPathComponent:@"receipt.json"]);
                    if ([saved[@"id"] isEqual:identifier] && [saved[@"name"] isEqual:name] &&
                        [saved[@"path"] isEqual:[directory stringByAppendingPathComponent:name]] &&
                        TweakBoxRegularDocument(saved[@"path"], NO))
                        return saved;
                }
            return nil;
        }
        if (![file.stringByDeletingLastPathComponent isEqual:old] || !TweakBoxRegularDocument(old, YES) ||
            !TweakBoxRegularDocument(file, NO) ||
            ![old.stringByResolvingSymlinksInPath
                isEqual:[docs.stringByResolvingSymlinksInPath
                            stringByAppendingPathComponent:[@"Incoming" stringByAppendingPathComponent:identifier]]])
            return nil;
        NSString *parent = [docs stringByAppendingPathComponent:NSLocalizedString(@"接收文件", nil)];
        if (!TweakBoxDocumentUserDirectory(parent, error))
            return nil;
        NSString *folder = [NSString stringWithFormat:@"%@ · %@ · %@", TweakBoxDocumentSafeName(name),
                                                      TweakBoxDocumentStamp(old), [identifier substringToIndex:8]],
                 *dest = [parent stringByAppendingPathComponent:folder];
        if ([fm fileExistsAtPath:dest])
            return nil;
        if (![fm moveItemAtPath:old toPath:dest error:error])
            return nil;
        NSMutableDictionary *updated = [record mutableCopy];
        updated[@"path"] = [dest stringByAppendingPathComponent:name];
        NSData *data = [NSJSONSerialization dataWithJSONObject:updated options:NSJSONWritingPrettyPrinted error:error];
        if (!data || ![data writeToFile:[dest stringByAppendingPathComponent:@"receipt.json"]
                                options:NSDataWritingAtomic
                                  error:error]) {
            [fm moveItemAtPath:dest toPath:old error:nil];
            return nil;
        }
        TweakBoxDocumentHide([dest stringByAppendingPathComponent:@"receipt.json"]);
        return updated;
    }
}
static inline BOOL TweakBoxDocumentCopyOnce(NSString *source, NSString *target, NSError **error) {
    NSFileManager *fm = NSFileManager.defaultManager;
    if (!TweakBoxRegularDocument(source, NO))
        return NO;
    if ([fm fileExistsAtPath:target])
        return TweakBoxRegularDocument(target, NO);
    NSString *staging = [target.stringByDeletingLastPathComponent
        stringByAppendingPathComponent:[@".tweakBox-export-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    if (![fm copyItemAtPath:source toPath:staging error:error]) {
        [fm removeItemAtPath:staging error:nil];
        return NO;
    }
    BOOL ok = [fm moveItemAtPath:staging toPath:target error:error];
    if (!ok)
        [fm removeItemAtPath:staging error:nil];
    return ok;
}
static inline BOOL TweakBoxDocumentPublishProjectBuild(NSString *build, NSString *container, NSError **error) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *parent = [container stringByAppendingPathComponent:@"Builds"];
    NSString *key = build.lastPathComponent;
    if (!TweakBoxRegularDocument(parent, YES) || ![key hasPrefix:@"Build-"] ||
        !TweakBoxDocumentUUID([key substringFromIndex:6]) ||
        !TweakBoxRegularDocument([build stringByAppendingPathComponent:@"report.json"], NO))
        return NO;
    NSString *destination = [parent stringByAppendingPathComponent:TweakBoxDocumentStamp(build)];
    destination = [destination stringByAppendingFormat:@" · %@", [key substringFromIndex:6]];
    if ([fm fileExistsAtPath:destination])
        return TweakBoxRegularDocument(destination, YES);
    NSString *stage =
        [parent stringByAppendingPathComponent:[@".export-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    if (![fm createDirectoryAtPath:stage withIntermediateDirectories:NO attributes:nil error:error])
        return NO;
    BOOL ok = YES;
    for (NSString *file in [fm contentsOfDirectoryAtPath:build error:nil]) {
        if (![@[ @"deb", @"dylib" ] containsObject:file.pathExtension.lowercaseString] &&
            ![@[ @"build.log", @"report.json" ] containsObject:file])
            continue;
        NSString *source = [build stringByAppendingPathComponent:file];
        if (TweakBoxRegularDocument(source, NO) && ![fm copyItemAtPath:source
                                                             toPath:[stage stringByAppendingPathComponent:file]
                                                              error:error]) {
            ok = NO;
            break;
        }
    }
    if (ok)
        ok = [fm moveItemAtPath:stage toPath:destination error:error];
    if (!ok)
        [fm removeItemAtPath:stage error:nil];
    return ok;
}
static inline BOOL TweakBoxDocumentPublishBuild(NSString *docs, NSString *build, NSError **error) {
    @synchronized(NSFileManager.class) {
        NSString *id = build.lastPathComponent;
        if (![build.stringByDeletingLastPathComponent isEqual:docs] || ![id hasPrefix:@"Build-"] ||
            !TweakBoxDocumentUUID([id substringFromIndex:6]) || !TweakBoxRegularDocument(build, YES))
            return NO;
        TweakBoxDocumentHide(build);
        if (!TweakBoxRegularDocument([build stringByAppendingPathComponent:@"report.json"], NO))
            return NO;
        NSFileManager *fm = NSFileManager.defaultManager;
        NSMutableArray *files = [NSMutableArray new];
        for (NSString *file in [fm contentsOfDirectoryAtPath:build error:nil])
            if ([@[ @"deb", @"dylib" ] containsObject:file.pathExtension.lowercaseString] &&
                TweakBoxRegularDocument([build stringByAppendingPathComponent:file], NO))
                [files addObject:file];
        // Failed builds remain inspectable in the App; don't create empty public folders.
        if (!files.count)
            return YES;
        NSDictionary *owner = TweakBoxDocumentJSON([build stringByAppendingPathComponent:@".studio-cache-owner.json"]);
        NSString *name = TweakBoxDocumentProjectName(owner[@"project"]);
        if (!name.length)
            name = [files.firstObject stringByDeletingPathExtension];
        NSString *parent = [docs stringByAppendingPathComponent:NSLocalizedString(@"构建产物", nil)];
        if (!TweakBoxDocumentUserDirectory(parent, error))
            return NO;
        NSString *saved =
            TweakBoxDocumentJSON([build stringByAppendingPathComponent:@".tweakBox-published-name.json"])[@"name"];
        if (![saved isKindOfClass:NSString.class] || ![saved isEqual:saved.lastPathComponent] || [saved hasPrefix:@"."])
            saved = nil;
        NSString *visible = saved
                                ?: [NSString stringWithFormat:@"%@ · %@ · %@", TweakBoxDocumentSafeName(name),
                                                              TweakBoxDocumentStamp(build),
                                                              [[id substringFromIndex:6] substringToIndex:8]],
                 *dest = [parent stringByAppendingPathComponent:visible];
        if (saved && ![fm fileExistsAtPath:dest])
            return YES; // A user-removed export must not grow back on every launch.
        if (!TweakBoxDocumentUserDirectory(dest, error))
            return NO;
        for (NSString *file in [files arrayByAddingObjectsFromArray:@[ @"build.log", @"report.json" ]]) {
            NSString *source = [build stringByAppendingPathComponent:file],
                     *target = [dest stringByAppendingPathComponent:[@{
                                         @"build.log" : NSLocalizedString(@"构建日志.txt", nil),
                                         @"report.json" : NSLocalizedString(@"构建报告.json", nil)
                                     } objectForKey:file]
                                                                        ?: file];
            if (!TweakBoxRegularDocument(source, NO))
                continue;
            if ([fm fileExistsAtPath:target]) {
                if (!TweakBoxRegularDocument(target, NO))
                    return NO;
                continue;
            }
            if (!TweakBoxDocumentCopyOnce(source, target, error))
                return NO;
        }
        [[NSJSONSerialization dataWithJSONObject:@{@"name" : visible} options:0 error:nil]
            writeToFile:[build stringByAppendingPathComponent:@".tweakBox-published-name.json"]
             atomically:YES];
        return YES;
    }
}
static inline BOOL TweakBoxDocumentPublishHeaders(NSString *docs, NSString *identifier, NSString *name, NSString *zip,
                                               NSError **error) {
    @synchronized(NSFileManager.class) {
        if (!TweakBoxDocumentUUID(identifier) || !TweakBoxRegularDocument(zip, NO) ||
            ![zip.stringByDeletingLastPathComponent isEqual:[docs stringByAppendingPathComponent:@"ClassDumpExports"]])
            return NO;
        TweakBoxDocumentHide(zip.stringByDeletingLastPathComponent);
        TweakBoxDocumentHide([docs stringByAppendingPathComponent:[@"ClassDump-" stringByAppendingString:identifier]]);
        NSString *parent = [docs stringByAppendingPathComponent:NSLocalizedString(@"头文件导出", nil)];
        if (!TweakBoxDocumentUserDirectory(parent, error))
            return NO;
        NSString *marker = [zip stringByAppendingString:@".published.json"],
                 *saved = TweakBoxDocumentJSON(marker)[@"name"];
        if (![saved isKindOfClass:NSString.class] || ![saved isEqual:saved.lastPathComponent] ||
            ![saved.pathExtension isEqual:@"zip"] || [saved hasPrefix:@"."])
            saved = nil;
        NSString *file = saved
                             ?: [[NSString stringWithFormat:NSLocalizedString(@"%@ · 头文件 · %@ · %@", nil),
                                                            TweakBoxDocumentSafeName(name.stringByDeletingPathExtension),
                                                            TweakBoxDocumentStamp(zip), [identifier substringToIndex:8]]
                                    stringByAppendingPathExtension:@"zip"],
                 *target = [parent stringByAppendingPathComponent:file];
        if (saved && ![NSFileManager.defaultManager fileExistsAtPath:target])
            return YES;
        BOOL ok = TweakBoxDocumentCopyOnce(zip, target, error);
        if (ok)
            [[NSJSONSerialization dataWithJSONObject:@{@"name" : file} options:0
                                               error:nil] writeToFile:marker atomically:YES];
        return ok;
    }
}
static inline void TweakBoxPrepareDocumentPresentation(NSString *docs) {
    NSFileManager *fm = NSFileManager.defaultManager;
    for (NSString *name in [fm contentsOfDirectoryAtPath:docs error:nil]) {
        if (TweakBoxDocumentWorkspace(name)) {
            NSString *path = [docs stringByAppendingPathComponent:name];
            if (TweakBoxRegularDocument(path, YES))
                TweakBoxDocumentHide(path);
            if ([name hasPrefix:@"Build-"])
                TweakBoxDocumentPublishBuild(docs, path, nil);
        }
    }
    NSString *incoming = [docs stringByAppendingPathComponent:@"Incoming"];
    if (TweakBoxRegularDocument(incoming, YES) &&
        [incoming.stringByResolvingSymlinksInPath
            isEqual:[docs.stringByResolvingSymlinksInPath stringByAppendingPathComponent:@"Incoming"]])
        for (NSString *id in [fm contentsOfDirectoryAtPath:incoming error:nil])
            if (TweakBoxDocumentUUID(id)) {
                NSDictionary *record = TweakBoxDocumentJSON(
                    [[incoming stringByAppendingPathComponent:id] stringByAppendingPathComponent:@"receipt.json"]);
                if ([record[@"id"] isEqual:id])
                    TweakBoxDocumentPresentIncoming(docs, record, nil);
            }
    NSString *exports = [docs stringByAppendingPathComponent:@"ClassDumpExports"];
    if (TweakBoxRegularDocument(exports, YES))
        for (NSString *file in [fm contentsOfDirectoryAtPath:exports error:nil])
            if ([file.pathExtension isEqual:@"zip"] && TweakBoxDocumentUUID(file.stringByDeletingPathExtension))
                TweakBoxDocumentPublishHeaders(docs, file.stringByDeletingPathExtension,
                                            TweakBoxDocumentInputName(docs, file.stringByDeletingPathExtension),
                                            [exports stringByAppendingPathComponent:file], nil);
    NSString *readme = [docs stringByAppendingPathComponent:NSLocalizedString(@"文件分类说明.txt", nil)];
    if (![fm fileExistsAtPath:readme])
        [NSLocalizedString(
            @"TweakBox 文件分类\n\nProjects：项目源码。\n接收文件：收到的原文件，按原文件名、时间归档。\n构建产物：按项目、时间整理的 deb、dylib 和构建记录。\n头文件导出：按原应用名称整理的头文件 ZIP。\n\n内部工作目录不在文件列表显示，可在设置 → 存储空间中查看或清理。\n",
            nil) writeToFile:readme
                  atomically:YES
                    encoding:NSUTF8StringEncoding
                       error:nil];
}
