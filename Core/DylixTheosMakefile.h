// Theos Makefile 解析与生成。
#import <Foundation/Foundation.h>

// A bounded, in-process subset of Make syntax. Never executes recipes or shell.
NSDictionary *DylixReadTheosMakefile(NSString *root, NSError **error);
NSArray<NSString *> *DylixMakeWords(NSString *value);
