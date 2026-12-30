// TweakBoxArchiveImport.h — 压缩包解压与项目导入识别，支持带密码包。
#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, TweakBoxArchiveErrorCode) {
    TweakBoxArchiveInvalid = 1,
    TweakBoxArchivePassword = 2,
    TweakBoxArchiveCancelled = 3,
    TweakBoxArchiveLimit = 4,
    TweakBoxArchiveProjectInvalid = 5,
};

typedef void (^TweakBoxArchiveProgress)(NSUInteger files, unsigned long long bytes);

// 解压到新建的私有目录，不执行外部命令或包内代码。
BOOL TweakBoxExtractArchive(NSURL *input, NSURL *destination, NSString *password, NSProgress *cancellation,
                         TweakBoxArchiveProgress progress, NSError **error);
BOOL TweakBoxExtractDebPackage(NSURL *input, NSURL *destination, NSProgress *cancellation, TweakBoxArchiveProgress progress,
                            NSError **error);
NSArray<NSDictionary *> *TweakBoxArchiveProjects(NSString *root, NSProgress *cancellation, NSError **error);
// 保留已有清单；纯源码/Theos 目录则生成清单。
NSDictionary *TweakBoxPrepareImportedProject(NSString *root, NSString *fallbackName, NSError **error);
