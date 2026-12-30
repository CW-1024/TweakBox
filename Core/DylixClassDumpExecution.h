// 头文件导出任务执行与结果管理。
#import <Foundation/Foundation.h>
NSDictionary *DylixClassDumpStage(NSURL *url, NSError **error);
NSDictionary *DylixClassDumpExecute(NSString *inputID, NSProgress *cancel, void (^progress)(double, NSString *),
                                    NSError **error);
NSURL *DylixClassDumpExportURL(NSString *jobID);
