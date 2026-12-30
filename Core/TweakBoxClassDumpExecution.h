// 头文件导出任务执行与结果管理。
#import <Foundation/Foundation.h>
NSDictionary *TweakBoxClassDumpStage(NSURL *url, NSError **error);
NSDictionary *TweakBoxClassDumpExecute(NSString *inputID, NSProgress *cancel, void (^progress)(double, NSString *),
                                    NSError **error);
NSURL *TweakBoxClassDumpExportURL(NSString *jobID);
