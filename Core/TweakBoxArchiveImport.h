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
// 同目录分卷（.partN.rar、.rar+.rNN、.001 起）自动按序合并读取。
// 导入落盘（分享/选择器复制、项目源码导入）统一把文件与文件夹
// 修改时间设为当前导入时间，与解压口径一致，不带入外部旧时间。
void TweakBoxStampImportedTree(NSURL *root);
BOOL TweakBoxExtractArchive(NSURL *input, NSURL *destination, NSString *password, NSProgress *cancellation,
                         TweakBoxArchiveProgress progress, NSError **error);
// 流式压缩为 zip（zip64、UTF-8 文件名）：逐文件读取写入，不复制暂存，
// 大文件与多文件不占双倍空间；失败不留半成品目标文件。
// sources 与 relativePaths 一一对应，文件夹递归展开并保留空目录与隐藏文件。
BOOL TweakBoxCreateZipArchive(NSArray<NSURL *> *sources, NSArray<NSString *> *relativePaths, NSURL *destination,
                              NSProgress *cancellation, TweakBoxArchiveProgress progress, NSError **error);
BOOL TweakBoxExtractDebPackage(NSURL *input, NSURL *destination, NSProgress *cancellation, TweakBoxArchiveProgress progress,
                            NSError **error);
NSArray<NSDictionary *> *TweakBoxArchiveProjects(NSString *root, NSProgress *cancellation, NSError **error);
// 保留已有清单；纯源码/Theos 目录则生成清单。
NSDictionary *TweakBoxPrepareImportedProject(NSString *root, NSString *fallbackName, NSError **error);
