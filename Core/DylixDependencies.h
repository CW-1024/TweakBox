// DylixDependencies.h — engine dependency declarations for TweakBox.
// 实现见 DylixDependencies.m。
#import <Foundation/Foundation.h>

FOUNDATION_EXPORT void DylixScreenAwakeSet(NSString *reason, BOOL active);
FOUNDATION_EXPORT NSString *DylixBuildInputFingerprint(NSString *root, NSDictionary *config);
FOUNDATION_EXPORT BOOL DylixBuildRestoreObject(NSString *fingerprint, NSArray *arguments, NSString *root,
                                               NSString *build, NSString *object, NSString *cache);
FOUNDATION_EXPORT void DylixBuildSaveObject(NSString *fingerprint, NSArray *arguments, NSString *root, NSString *build,
                                            NSString *object, NSString *cache);

FOUNDATION_EXPORT NSString *_Nullable DylixProjectSourceRoot(NSString *container);
