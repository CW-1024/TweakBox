// TweakBoxLanguage.m — 语言选择实现：跟随系统或手动切换。
#import "TweakBoxLanguage.h"
#import <objc/runtime.h>

static NSString *const TweakBoxLanguageKey = @"TweakBoxLanguage";

static NSString *TweakBoxCurrentLanguage(void) {
    NSString *code = [NSUserDefaults.standardUserDefaults stringForKey:TweakBoxLanguageKey];
    if ([code isEqualToString:@"en"] || [code isEqualToString:@"zh-Hans"])
        return code;
    // 默认跟随系统：按系统语言偏好匹配，中文显示中文，其他显示英文。
    for (NSString *language in NSLocale.preferredLanguages) {
        if ([language hasPrefix:@"zh"])
            return @"zh-Hans";
        if ([language hasPrefix:@"en"])
            return @"en";
    }
    return @"en";
}

void TweakBoxSetLanguage(NSString *code) {
    [NSUserDefaults.standardUserDefaults setObject:code forKey:TweakBoxLanguageKey];
}

/// 所选语言的 .lproj 子包，语言变化时重建。
static NSBundle *TweakBoxLanguageBundle(void) {
    static NSBundle *bundle;
    static NSString *cachedCode;
    NSString *code = TweakBoxCurrentLanguage();
    if (![cachedCode isEqualToString:code]) {
        NSString *path = [NSBundle.mainBundle pathForResource:code ofType:@"lproj"];
        bundle = path ? [NSBundle bundleWithPath:path] : nil;
        cachedCode = code;
    }
    return bundle;
}

NSString *TweakBoxLocalizedString(NSString *key) {
    NSBundle *bundle = TweakBoxLanguageBundle();
    if (!bundle)
        return key;
    return [bundle localizedStringForKey:key value:key table:nil];
}

/// 把主包的本地化查找重定向到所选语言子包，
/// 这样 ObjC 侧既有 NSLocalizedString 全部跟随语言选择（默认跟随系统）。
@interface NSBundle (TweakBoxLanguage)
@end

@implementation NSBundle (TweakBoxLanguage)

+ (void)load {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Method original = class_getInstanceMethod(self, @selector(localizedStringForKey:value:table:));
        Method swizzled = class_getInstanceMethod(self, @selector(tweakBox_localizedStringForKey:value:table:));
        method_exchangeImplementations(original, swizzled);
    });
}

- (NSString *)tweakBox_localizedStringForKey:(NSString *)key value:(NSString *)value table:(NSString *)table {
    if (self == NSBundle.mainBundle && (!table || [table isEqualToString:@"Localizable"])) {
        NSBundle *bundle = TweakBoxLanguageBundle();
        if (bundle) {
            // 子包不是主包，走交换后的原实现，不会递归。
            return [bundle tweakBox_localizedStringForKey:key value:value ?: key table:table];
        }
    }
    return [self tweakBox_localizedStringForKey:key value:value table:table];
}

@end
