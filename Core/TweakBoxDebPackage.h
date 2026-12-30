// TweakBoxDebPackage.h — deb 打包：包类型与元数据组装。
#import <Foundation/Foundation.h>

NSString *TweakBoxPackageScheme(NSDictionary *config, NSString *control);
NSString *TweakBoxControlForScheme(NSString *control, NSString *scheme);
NSData *TweakBoxMakeDebPackageWithResources(NSData *dylib, NSString *name, NSData *filterPlist, NSString *control,
                                         NSString *root, NSString *scheme, NSDictionary *config, NSError **error);
NSData *TweakBoxMakeDebPackageForProject(NSData *dylib, NSString *name, NSString *bundleID, NSString *scheme,
                                      NSString *root, NSDictionary *config, NSError **error);
