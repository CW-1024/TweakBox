// 压缩包解压与项目导入识别，支持带密码包。
#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, DylixArchiveErrorCode) {
    DylixArchiveInvalid = 1,
    DylixArchivePassword = 2,
    DylixArchiveCancelled = 3,
    DylixArchiveLimit = 4,
    DylixArchiveProjectInvalid = 5,
};

typedef void (^DylixArchiveProgress)(NSUInteger files, unsigned long long bytes);

// Extracts into a new, private directory. No external commands or code execution.
BOOL DylixExtractArchive(NSURL *input, NSURL *destination, NSString *password, NSProgress *cancellation,
                         DylixArchiveProgress progress, NSError **error);
BOOL DylixExtractDebPackage(NSURL *input, NSURL *destination, NSProgress *cancellation, DylixArchiveProgress progress,
                            NSError **error);
NSArray<NSDictionary *> *DylixArchiveProjects(NSString *root, NSProgress *cancellation, NSError **error);
// Preserves an existing manifest; creates one for a plain source/Theos directory.
NSDictionary *DylixPrepareImportedProject(NSString *root, NSString *fallbackName, NSError **error);
