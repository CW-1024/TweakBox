// TweakBoxDependencies.h — 构建引擎依赖接口。
#import <Foundation/Foundation.h>

FOUNDATION_EXPORT void TweakBoxScreenAwakeSet(NSString *reason, BOOL active);
FOUNDATION_EXPORT NSString *TweakBoxBuildInputFingerprint(NSString *root, NSDictionary *config);
FOUNDATION_EXPORT BOOL TweakBoxBuildRestoreObject(NSString *fingerprint, NSArray *arguments, NSString *root,
                                               NSString *build, NSString *object, NSString *cache);
FOUNDATION_EXPORT void TweakBoxBuildSaveObject(NSString *fingerprint, NSArray *arguments, NSString *root, NSString *build,
                                            NSString *object, NSString *cache);
FOUNDATION_EXPORT NSString *_Nullable TweakBoxProjectSourceRoot(NSString *container);
