// 压缩包解压与项目导入识别，支持带密码包。
#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, TweakBoxArchiveErrorCode) {
    TweakBoxArchiveInvalid = 1,
    TweakBoxArchivePassword = 2,
    TweakBoxArchiveCancelled = 3,
    TweakBoxArchiveLimit = 4,
    TweakBoxArchiveProjectInvalid = 5,
};

typedef void (^TweakBoxArchiveProgress)(NSUInteger files, unsigned long long bytes);

// Extracts into a new, private directory. No external commands or code execution.
BOOL TweakBoxExtractArchive(NSURL *input, NSURL *destination, NSString *password, NSProgress *cancellation,
                         TweakBoxArchiveProgress progress, NSError **error);
BOOL TweakBoxExtractDebPackage(NSURL *input, NSURL *destination, NSProgress *cancellation, TweakBoxArchiveProgress progress,
                            NSError **error);
NSArray<NSDictionary *> *TweakBoxArchiveProjects(NSString *root, NSProgress *cancellation, NSError **error);
// Preserves an existing manifest; creates one for a plain source/Theos directory.
NSDictionary *TweakBoxPrepareImportedProject(NSString *root, NSString *fallbackName, NSError **error);
