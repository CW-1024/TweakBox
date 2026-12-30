// 头文件导出：IPA 解析与 ZIP 打包。
#import <Foundation/Foundation.h>
// Import a selected IPA or ARM64 Mach-O, recover ObjC declarations in-process.
// Creates a new output directory; never modifies the input or existing projects.
NSDictionary *DylixClassDumpFile(NSString *input, NSString *output, NSProgress *cancel,
                                 void (^progress)(double, NSString *), NSError **error);
BOOL DylixClassDumpZip(NSString *directory, NSString *zip, NSError **error);
#if __has_include(<UIKit/UIKit.h>)
#import <UIKit/UIKit.h>
UIViewController *DylixClassDumpController(void);
#endif
#if __has_include(<UIKit/UIKit.h>)
UIViewController *DylixClassDumpControllerWithCompletion(void (^completion)(NSDictionary *));
#endif
