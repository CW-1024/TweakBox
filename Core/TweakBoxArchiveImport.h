// TweakBoxArchiveImport.h — 压缩包解压与项目导入识别，支持带密码包。
#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, TweakBoxArchiveErrorCode) {
    TweakBoxArchiveInvalid = 1,
    TweakBoxArchivePassword = 2,
    TweakBoxArchiveCancelled = 3,
    TweakBoxArchiveProjectInvalid = 5,
};

typedef void (^TweakBoxArchiveProgress)(NSUInteger files, unsigned long long bytes);

// 导入落盘（分享/选择器复制、项目源码导入）统一把文件与文件夹
// 修改时间设为当前导入时间，与解压口径一致。
void TweakBoxStampImportedTree(NSURL *root);
// 解压到新建的私有目录，不执行外部命令或包内代码。
// 同目录分卷（.partN.rar、.rar+.rNN、.001 起）自动按序合并读取。
BOOL TweakBoxExtractArchive(NSURL *input, NSURL *destination, NSString *password, NSProgress *cancellation,
                         TweakBoxArchiveProgress progress, NSError **error);
typedef NS_ENUM(NSInteger, TweakBoxArchiveFormat) {
    TweakBoxArchiveFormatZip = 0,
    TweakBoxArchiveFormatSevenZip,
    TweakBoxArchiveFormatTarGzip,
    TweakBoxArchiveFormatTarZstd,
};
typedef NS_ENUM(NSInteger, TweakBoxArchiveLevel) {
    TweakBoxArchiveLevelFast = 0,
    TweakBoxArchiveLevelStandard,
    TweakBoxArchiveLevelMaximum,
};
// 流式压缩：逐文件读取写入，不复制暂存，大文件与多文件不占双倍空间；
// 失败不留半成品目标文件。zip 为 zip64、UTF-8 文件名，可选 AES-256
// 密码（password 非空时仅 zip 生效，不支持时明确报错不生成无密码包）。
// sources 与 relativePaths 一一对应，文件夹递归展开并保留空目录与隐藏文件。
BOOL TweakBoxCreateArchive(NSArray<NSURL *> *sources, NSArray<NSString *> *relativePaths, NSURL *destination,
                           TweakBoxArchiveFormat format, TweakBoxArchiveLevel level, NSString *password,
                           NSProgress *cancellation, TweakBoxArchiveProgress progress, NSError **error);
BOOL TweakBoxCreateZipArchive(NSArray<NSURL *> *sources, NSArray<NSString *> *relativePaths, NSURL *destination,
                              NSProgress *cancellation, TweakBoxArchiveProgress progress, NSError **error);
BOOL TweakBoxExtractDebPackage(NSURL *input, NSURL *destination, NSProgress *cancellation, TweakBoxArchiveProgress progress,
                            NSError **error);
NSArray<NSDictionary *> *TweakBoxArchiveProjects(NSString *root, NSProgress *cancellation, NSError **error);
// 保留已有清单；纯源码/Theos 目录则生成清单。
NSDictionary *TweakBoxPrepareImportedProject(NSString *root, NSString *fallbackName, NSError **error);
