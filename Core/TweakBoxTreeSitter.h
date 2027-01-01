// TweakBoxTreeSitter.h — tree-sitter 语法高亮桥接。
// 把代码解析成语法树，按官方高亮查询返回着色范围，
// 编辑器只负责把捕获名映射到 GitHub 配色。
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 一段着色范围：range 为 UTF-16 偏移（与 NSString 一致），
/// capture 为查询捕获名，如 keyword / string / function.call。
@interface TweakBoxTSHighlight : NSObject
@property (nonatomic) NSRange range;
@property (nonatomic, copy) NSString *capture;
@end

@interface TweakBoxTreeSitter : NSObject

/// 文件名对应的高亮语言（objc / c / cpp / swift），
/// 不支持返回 nil，编辑器回退到通用正则高亮。
+ (nullable NSString *)languageForFileName:(NSString *)fileName;

/// 解析全文并返回着色范围，按“大范围先、小范围后、
/// 查询顺序后者覆盖前者”排好，依次上色即可。
/// 解析失败返回空数组。
+ (NSArray<TweakBoxTSHighlight *> *)highlightsForText:(NSString *)text
                                             language:(NSString *)language;

@end

NS_ASSUME_NONNULL_END
