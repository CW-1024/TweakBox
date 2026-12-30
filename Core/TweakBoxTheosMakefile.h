// TweakBoxTheosMakefile.h — Theos Makefile 解析。
#import <Foundation/Foundation.h>

// 进程内解析 Make 语法子集，不执行配方或 shell。
NSDictionary *TweakBoxReadTheosMakefile(NSString *root, NSError **error);
