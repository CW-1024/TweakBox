// TweakBoxCompilerController.h — 项目导入控制器：压缩包与源码导入、工程目录载入。
#import <UIKit/UIKit.h>

@interface TweakBoxCompilerController : UIViewController
@property (nonatomic, weak) UIViewController *presentationHost;
@property (nonatomic, copy) void (^importCompletion)(NSString *path);
- (void)loadDocumentsProject;
- (void)importArchiveURL:(NSURL *)url;
- (void)importURLs:(NSArray<NSURL *> *)urls;
@end
