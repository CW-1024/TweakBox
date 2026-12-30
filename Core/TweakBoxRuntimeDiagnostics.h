// 运行时诊断信息收集。
#import <Foundation/Foundation.h>
NSDictionary *TweakBoxBinaryIndex(NSData *data);
NSDictionary *TweakBoxBuildProvenance(NSString *root, NSArray *sources, NSDictionary *config, NSString *build);
NSArray *TweakBoxRuntimeRisks(NSString *root);
NSString *TweakBoxCrashAnalysis(NSData *data, NSString *documents);
NSString *TweakBoxResolvedOptimization(NSDictionary *config);

BOOL TweakBoxShouldStripSymbols(NSDictionary *config);
NSDictionary *TweakBoxReleaseSymbolIndex(NSData *debug, NSData *release, NSError **error);
