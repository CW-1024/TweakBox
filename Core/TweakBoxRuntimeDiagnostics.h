// TweakBoxRuntimeDiagnostics.h — 构建诊断与符号索引。
#import <Foundation/Foundation.h>

NSDictionary *TweakBoxBinaryIndex(NSData *data);
NSDictionary *TweakBoxBuildProvenance(NSString *root, NSArray *sources, NSDictionary *config, NSString *build);
NSString *TweakBoxResolvedOptimization(NSDictionary *config);
BOOL TweakBoxShouldStripSymbols(NSDictionary *config);
NSDictionary *TweakBoxReleaseSymbolIndex(NSData *debug, NSData *release, NSError **error);
