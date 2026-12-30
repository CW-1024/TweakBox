// DylixLanguage — 手动语言切换实现。
#import "DylixLanguage.h"
#import <objc/runtime.h>

NSString *const DylixLanguageKey = @"DylixLanguage";

NSString *DylixCurrentLanguage(void) {
    NSString *code = [NSUserDefaults.standardUserDefaults stringForKey:DylixLanguageKey];
    return [code isEqualToString:@"en"] ? @"en" : @"zh-Hans";
}

void DylixSetLanguage(NSString *code) {
    [NSUserDefaults.standardUserDefaults setObject:code forKey:DylixLanguageKey];
}

/// 所选语言的 .lproj 子包，语言变化时重建。
static NSBundle *DylixLanguageBundle(void) {
    static NSBundle *bundle;
    static NSString *cachedCode;
    NSString *code = DylixCurrentLanguage();
    if (![cachedCode isEqualToString:code]) {
        NSString *path = [NSBundle.mainBundle pathForResource:code ofType:@"lproj"];
        bundle = path ? [NSBundle bundleWithPath:path] : nil;
        cachedCode = code;
    }
    return bundle;
}

NSString *DylixLocalizedString(NSString *key) {
    NSBundle *bundle = DylixLanguageBundle();
    if (!bundle)
        return key;
    return [bundle localizedStringForKey:key value:key table:nil];
}

/// 把主包的本地化查找重定向到所选语言子包，
/// 这样 ObjC 侧既有 NSLocalizedString 全部跟随手动选择，不跟随系统。
@interface NSBundle (DylixLanguage)
@end

@implementation NSBundle (DylixLanguage)

+ (void)load {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Method original = class_getInstanceMethod(self, @selector(localizedStringForKey:value:table:));
        Method swizzled = class_getInstanceMethod(self, @selector(dylix_localizedStringForKey:value:table:));
        method_exchangeImplementations(original, swizzled);
    });
}

- (NSString *)dylix_localizedStringForKey:(NSString *)key value:(NSString *)value table:(NSString *)table {
    if (self == NSBundle.mainBundle && (!table || [table isEqualToString:@"Localizable"])) {
        NSBundle *bundle = DylixLanguageBundle();
        if (bundle) {
            // 子包不是主包，走交换后的原实现，不会递归。
            return [bundle dylix_localizedStringForKey:key value:value ?: key table:table];
        }
    }
    return [self dylix_localizedStringForKey:key value:value table:table];
}

@end
