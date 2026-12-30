// deb 打包：三种包类型与元数据组装。
#import <Foundation/Foundation.h>
NSData *TweakBoxMakeDebPackage(NSData *dylib, NSString *name, NSString *bundleID, NSError **error);
NSData *TweakBoxMakeDebPackageWithMetadata(NSData *dylib, NSString *name, NSData *filterPlist, NSString *control,
                                        NSError **error);

NSString *TweakBoxPackageScheme(NSDictionary *config, NSString *control);
NSString *TweakBoxControlForScheme(NSString *control, NSString *scheme);
NSData *TweakBoxMakeDebPackageForScheme(NSData *dylib, NSString *name, NSString *bundleID, NSString *scheme,
                                     NSError **error);

NSData *TweakBoxMakeDebPackageWithResources(NSData *dylib, NSString *name, NSData *filterPlist, NSString *control,
                                         NSString *root, NSString *scheme, NSDictionary *config, NSError **error);

NSData *TweakBoxMakeDebPackageForProject(NSData *dylib, NSString *name, NSString *bundleID, NSString *scheme,
                                      NSString *root, NSDictionary *config, NSError **error);
