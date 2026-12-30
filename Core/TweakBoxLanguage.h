// TweakBoxLanguage.h — 手动语言切换：默认中文，可切 English，不跟随系统。
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 保存所选语言（"zh-Hans" 或 "en"），立即生效于后续文案查找。
void TweakBoxSetLanguage(NSString *code);
/// 按所选语言查 Localizable 表，查不到回退原文（中文键）。
NSString *TweakBoxLocalizedString(NSString *key);

NS_ASSUME_NONNULL_END
