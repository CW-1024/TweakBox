// 产物命名模板展开。
#import <Foundation/Foundation.h>

FOUNDATION_EXPORT NSDictionary<NSString *, NSString *> *DylixOutputContext(NSString *root, NSString *product,
                                                                           NSDate *date);
FOUNDATION_EXPORT NSString *DylixOutputFilename(NSString *pattern, NSString *extension,
                                                NSDictionary<NSString *, NSString *> *context, NSError **error);
FOUNDATION_EXPORT NSString *DylixDefaultOutputPattern(NSString *extension);

FOUNDATION_EXPORT NSDictionary *DylixEffectiveBuildOptions(NSDictionary *config, NSUserDefaults *defaults);
FOUNDATION_EXPORT NSDictionary *DylixNamingContextForScheme(NSDictionary *context, NSString *scheme);
FOUNDATION_EXPORT NSString *DylixVariantOutputFilename(NSString *pattern, NSString *extension, NSDictionary *context,
                                                       NSArray *schemes, NSString *scheme, NSError **error);
