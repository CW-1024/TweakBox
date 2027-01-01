import UIKit

/// 编辑器主题：GitHub 配色，深浅模式随系统切换。
/// 字号由编辑器设置驱动，改 font 后重新赋给 TextView 生效。
public final class DefaultTheme: Theme {
    public var font: UIFont
    public init(fontSize: CGFloat = 14) {
        font = .monospacedSystemFont(ofSize: fontSize, weight: .regular)
    }
    public var textColor: UIColor { TweakBoxCodePalette.foreground }
    public var gutterBackgroundColor: UIColor { TweakBoxCodePalette.gutterBackground }
    public var gutterHairlineColor: UIColor { TweakBoxCodePalette.separator }
    public var lineNumberColor: UIColor { TweakBoxCodePalette.lineNumber }
    public var lineNumberFont: UIFont { font }
    public var selectedLineBackgroundColor: UIColor { TweakBoxCodePalette.currentLine }
    public var selectedLinesLineNumberColor: UIColor { TweakBoxCodePalette.foreground }
    public var selectedLinesGutterBackgroundColor: UIColor { TweakBoxCodePalette.gutterBackground }
    public var invisibleCharactersColor: UIColor { TweakBoxCodePalette.invisible }
    public var pageGuideHairlineColor: UIColor { TweakBoxCodePalette.separator }
    public var pageGuideBackgroundColor: UIColor { TweakBoxCodePalette.currentLine }
    public var markedTextBackgroundColor: UIColor {
        TweakBoxCodePalette.cursor.withAlphaComponent(0.25)
    }

    /// tree-sitter 捕获名到 GitHub 配色的映射，
    /// 返回 nil 表示保持前景色（标点、普通变量等）。
    public func textColor(for highlightName: String) -> UIColor? {
        let head = highlightName.split(separator: ".").first.map(String.init) ?? highlightName
        switch head {
        case "keyword", "label", "escape", "tag":
            return TweakBoxCodePalette.keyword
        case "string", "character":
            return TweakBoxCodePalette.string
        case "comment":
            return TweakBoxCodePalette.comment
        case "number", "boolean", "constant", "property", "field":
            return TweakBoxCodePalette.number
        case "type", "constructor", "attribute", "module", "namespace":
            return TweakBoxCodePalette.type
        case "function", "method":
            return TweakBoxCodePalette.function
        case "variable":
            return highlightName.hasSuffix("builtin")
                ? TweakBoxCodePalette.keyword : nil
        default:
            return nil
        }
    }
}
