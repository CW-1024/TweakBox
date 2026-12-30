// 存储空间统计与安全清理。
#import <Foundation/Foundation.h>
// Explicit roots keep scanning/test fixtures separate from the user's projects.
NSDictionary *TweakBoxStorageScan(NSString *documents, NSString *library, NSString *temporary, NSString *bundle);
NSDictionary *TweakBoxStorageClean(NSDictionary *snapshot, NSSet<NSString *> *categories, NSError **error);
NSArray<NSDictionary *> *TweakBoxStorageChildren(NSDictionary *snapshot, NSString *category, NSString *directory,
                                              NSError **error);
NSDictionary *TweakBoxStorageCleanItems(NSDictionary *snapshot, NSArray<NSDictionary *> *items, NSError **error);
#if __has_include(<UIKit/UIKit.h>)
#import <UIKit/UIKit.h>
UIViewController *TweakBoxStorageController(void);
#endif
