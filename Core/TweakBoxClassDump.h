// TweakBoxClassDump.h — 头文件导出界面入口。
#import <Foundation/Foundation.h>

// 是否有头文件导出正在执行。
BOOL TweakBoxClassDumpIsActive(void);
#if __has_include(<UIKit/UIKit.h>)
#import <UIKit/UIKit.h>
UIViewController *TweakBoxClassDumpController(void);
#endif
