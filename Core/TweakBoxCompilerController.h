// TweakBoxCompilerController.h — 编译器界面外壳：导入、构建进度与结果导出。
// 构建流水线在 TweakBoxCompilerEngine。
#import <UIKit/UIKit.h>

@interface TweakBoxCompilerController
    : UIViewController<UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate>
@property (nonatomic, weak) UIViewController *presentationHost;
@property (nonatomic, copy) void (^importCompletion)(NSString *path);
- (void)loadDocumentsProject;
- (void)importArchiveURL:(NSURL *)url;
- (void)importURLs:(NSArray<NSURL *> *)urls;
@end
