// 运行时诊断信息收集。
#import <Foundation/Foundation.h>
NSDictionary *DylixBinaryIndex(NSData *data);
NSDictionary *DylixBuildProvenance(NSString *root, NSArray *sources, NSDictionary *config, NSString *build);
NSArray *DylixRuntimeRisks(NSString *root);
NSString *DylixCrashAnalysis(NSData *data, NSString *documents);
NSString *DylixResolvedOptimization(NSDictionary *config);

BOOL DylixShouldStripSymbols(NSDictionary *config);
NSDictionary *DylixReleaseSymbolIndex(NSData *debug, NSData *release, NSError **error);
