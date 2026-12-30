// TweakBoxDocumentPresentation.h — 头文件导出副本发布与文档目录辅助。
#import <Foundation/Foundation.h>
#import <sys/stat.h>

// 内部目录保持稳定路径；文件 App 里只显示具名副本。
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
