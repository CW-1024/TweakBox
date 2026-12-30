// TweakBoxOutputNaming.h — 产物命名模板展开。
#import <Foundation/Foundation.h>

FOUNDATION_EXPORT NSDictionary<NSString *, NSString *> *TweakBoxOutputContext(NSString *root, NSString *product,
                                                                           NSDate *date);
FOUNDATION_EXPORT NSString *TweakBoxOutputFilename(NSString *pattern, NSString *extension,
                                                NSDictionary<NSString *, NSString *> *context, NSError **error);
FOUNDATION_EXPORT NSString *TweakBoxDefaultOutputPattern(NSString *extension);

FOUNDATION_EXPORT NSDictionary *TweakBoxEffectiveBuildOptions(NSDictionary *config, NSUserDefaults *defaults);
FOUNDATION_EXPORT NSDictionary *TweakBoxNamingContextForScheme(NSDictionary *context, NSString *scheme);
FOUNDATION_EXPORT NSString *TweakBoxVariantOutputFilename(NSString *pattern, NSString *extension, NSDictionary *context,
                                                       NSArray *schemes, NSString *scheme, NSError **error);
