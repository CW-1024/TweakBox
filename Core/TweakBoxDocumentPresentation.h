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
