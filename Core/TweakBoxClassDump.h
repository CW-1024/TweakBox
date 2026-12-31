// TweakBoxClassDump.h — 头文件导出界面入口。
#import <Foundation/Foundation.h>

// 是否有头文件导出正在执行。
BOOL TweakBoxClassDumpIsActive(void);
#if __has_include(<UIKit/UIKit.h>)
#import <UIKit/UIKit.h>
UIViewController *TweakBoxClassDumpController(void);
// 带初始文件（ipa/tipa/dylib/Mach-O/bundle 目录）打开即开始导出，
// 供文件页长按「导出头文件」直达，不必再去设置页手动选文件。
UIViewController *TweakBoxClassDumpControllerForURL(NSURL *url);
#endif
