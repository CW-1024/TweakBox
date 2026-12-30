// TweakBoxCompilerController.h — 编译器 UI 外壳：导入、构建进度与结果导出。
// 构建流水线在 TweakBoxCompilerEngine.m。

#import <UIKit/UIKit.h>
@class MBProgressHUD;
@interface TweakBoxCompilerController
    : UIViewController<UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate>
@property (nonatomic) UITextView *console;
@property (nonatomic) NSString *importedSource;
@property (nonatomic) NSString *importedProject;
@property (nonatomic, copy) NSString *projectOutputID;
@property (nonatomic) UIDocumentPickerViewController *activePicker;
@property (nonatomic, weak) UIViewController *presentationHost;
@property (nonatomic) BOOL importInProgress;
@property (nonatomic) BOOL pickingArchive;
@property (nonatomic) NSProgress *archiveProgress;
@property (nonatomic) MBProgressHUD *archiveHUD;
@property (nonatomic) NSString *archiveWorkRoot;
@property (nonatomic) NSString *archiveInputPath;
@property (nonatomic) NSString *archiveProjectName;

@property (nonatomic) NSString *lastPackage;
@property (nonatomic) NSString *lastBuild;
@property (nonatomic) BOOL hasBuilt;
@property (atomic) BOOL cancelRequested;
@property (nonatomic, copy) void (^buildProgress)(NSString *, double);
// nil 使用手动构建的检查点命名空间。
@property (nonatomic, copy) NSString *checkpointCacheDirectory;
@property (nonatomic) NSString *pendingImportedProject;
@property (nonatomic, copy) void (^importCompletion)(NSString *path);
@property (nonatomic, copy) void (^buildCompletion)(BOOL success);
- (void)importSource;
- (void)openFilePicker;
- (void)openArchivePicker;
- (void)loadDocumentsProject;
- (void)importArchiveURL:(NSURL *)url;
- (void)importURLs:(NSArray<NSURL *> *)urls;
- (void)runProof;
- (void)exportResult;
@end
