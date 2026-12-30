// deb 打包：三种包类型与元数据组装。
#import <Foundation/Foundation.h>
NSData *DylixMakeDebPackage(NSData *dylib, NSString *name, NSString *bundleID, NSError **error);
NSData *DylixMakeDebPackageWithMetadata(NSData *dylib, NSString *name, NSData *filterPlist, NSString *control,
                                        NSError **error);

NSString *DylixPackageScheme(NSDictionary *config, NSString *control);
NSString *DylixControlForScheme(NSString *control, NSString *scheme);
NSData *DylixMakeDebPackageForScheme(NSData *dylib, NSString *name, NSString *bundleID, NSString *scheme,
                                     NSError **error);

NSData *DylixMakeDebPackageWithResources(NSData *dylib, NSString *name, NSData *filterPlist, NSString *control,
                                         NSString *root, NSString *scheme, NSDictionary *config, NSError **error);

NSData *DylixMakeDebPackageForProject(NSData *dylib, NSString *name, NSString *bundleID, NSString *scheme,
                                      NSString *root, NSDictionary *config, NSError **error);
