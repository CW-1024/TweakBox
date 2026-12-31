// TweakBox 主题与统一组件：液态玻璃、空状态、本地化与触感入口。
import SwiftUI

// MARK: - 浮层状态与触感

/// 全局浮层状态：悬浮底栏固定不动，自绘菜单面板排在底栏上方，
/// 弹窗 / HUD 居中呈现，底栏只在键盘弹起时隐藏（不浮在键盘上方）。
/// 浮层期间底栏关掉点按，菜单点按不穿到底栏切 Tab；
/// 浮层出现/消失时计数增减，嵌套浮层全部关闭后才恢复点按。
public final class TweakBoxOverlayState: ObservableObject {
    @Published public private(set) var presentedCount = 0
    @Published public private(set) var keyboardVisible = false
    public var hidesTabBar: Bool { keyboardVisible }
    /// 浮层呈现期间底栏保持可见但不可点。
    public var locksTabBar: Bool { presentedCount > 0 }

    public init() {
        let center = NotificationCenter.default
        center.addObserver(forName: UIResponder.keyboardWillShowNotification,
                           object: nil, queue: .main) { [weak self] _ in
            self?.keyboardVisible = true
        }
        center.addObserver(forName: UIResponder.keyboardWillHideNotification,
                           object: nil, queue: .main) { [weak self] _ in
            self?.keyboardVisible = false
        }
    }

    func begin() {
        presentedCount += 1
        applyNavigationLock()
    }
    func end() {
        presentedCount = max(0, presentedCount - 1)
        applyNavigationLock()
    }

    /// 自绘浮层只盖页面内容，系统导航栏在它之上仍可点：
    /// 浮层期间锁住所有导航栏与侧滑返回，避免返回/工具栏
    /// 在浮层下再开一层或把浮层留在旧页。底栏固定可见、由 locksTabBar 关点按。
    private func applyNavigationLock() {
        let locked = presentedCount > 0
        DispatchQueue.main.async {
            for scene in UIApplication.shared.connectedScenes {
                guard let windowScene = scene as? UIWindowScene else { continue }
                for window in windowScene.windows {
                    Self.lockNavigation(in: window.rootViewController, locked: locked)
                }
            }
        }
    }

    private static func lockNavigation(in controller: UIViewController?, locked: Bool) {
        guard let controller else { return }
        if let navigation = controller as? UINavigationController {
            navigation.navigationBar.isUserInteractionEnabled = !locked
            navigation.interactivePopGestureRecognizer?.isEnabled = !locked
        }
        for child in controller.children {
            lockNavigation(in: child, locked: locked)
        }
        lockNavigation(in: controller.presentedViewController, locked: locked)
    }
}

/// 触感反馈：设置「通用」开关控制，默认开启。
/// 关键操作触发：底栏切换、长按菜单、菜单/选项选择、开关、
/// 弹窗确认、长任务成功/失败；普通点按不震，避免打扰。
public enum TweakBoxHaptics {
    public static var enabled: Bool {
        UserDefaults.standard.object(forKey: "TweakBoxHaptics") as? Bool ?? true
    }
    private static let selectionGenerator = UISelectionFeedbackGenerator()
    private static let lightGenerator = UIImpactFeedbackGenerator(style: .light)

    /// 选择变化：底栏、菜单项、选项、开关、多选勾选。
    public static func selection() {
        guard enabled else { return }
        selectionGenerator.selectionChanged()
    }
    /// 标准轻反馈：长按菜单、弹窗确认、长任务出结果，别太重。
    public static func light() {
        guard enabled else { return }
        lightGenerator.impactOccurred()
    }
}

/// 浮层登记：出现时计数加一、消失时减一，底栏据此关/恢复点按。
private struct TweakBoxOverlayTracker: ViewModifier {
    @EnvironmentObject private var overlay: TweakBoxOverlayState
    var resignKeyboard = false
    @State private var tracked = false

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard !tracked else { return }
                tracked = true
                overlay.begin()
                // 菜单/HUD 贴底或居中，搜索键盘不收会把它们挤变形；
                // 输入弹窗不收，它的输入框要弹键盘。
                if resignKeyboard {
                    UIApplication.shared.sendAction(
                        #selector(UIResponder.resignFirstResponder),
                        to: nil, from: nil, for: nil)
                }
            }
            .onDisappear {
                guard tracked else { return }
                tracked = false
                overlay.end()
            }
    }
}

/// 内容底部留白：给悬浮底栏预留高度，滚动内容不被底栏盖住。
/// 必须加在导航栈内的每个 Tab 页面上：加在导航栈外层时，
/// 栈内滚动内容吃不到这份留白，最后一项会被底栏压住滚不出来。
/// 全屏弹窗页不加，弹窗盖住底栏，加了只会多一条空白带。
private struct TweakBoxTabBarInset: ViewModifier {
    @EnvironmentObject private var overlay: TweakBoxOverlayState

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            // 只在键盘弹起时收留白（底栏同时隐藏）；
            // 菜单/弹窗期间保持高度，列表与多选栏不上下跳位。
            Color.clear.frame(height: overlay.keyboardVisible
                               ? 0 : TweakBoxTheme.tabBarClearance)
        }
    }
}

/// 可选目标导航：目标非空时推入子页、返回时清空目标。
/// 最低系统 iOS 16，用 isPresented 形式实现；返回动画期间
/// 保留上一目标渲染子页，页面不闪空白。
private struct TweakBoxItemNavigationDestination<Item: Equatable,
                                                 Destination: View>: ViewModifier {
    @Binding var item: Item?
    let destination: (Item) -> Destination
    @State private var presented: Item?

    func body(content: Content) -> some View {
        content
            .navigationDestination(isPresented: Binding(
                get: { item != nil },
                set: { if !$0 { item = nil } })) {
                if let value = item ?? presented { destination(value) }
            }
            .onChange(of: item) { value in
                if let value { presented = value }
            }
    }
}

public extension View {
    func tweakBoxTrackOverlay(resignKeyboard: Bool = false) -> some View {
        modifier(TweakBoxOverlayTracker(resignKeyboard: resignKeyboard))
    }
    func tweakBoxTabBarInset() -> some View { modifier(TweakBoxTabBarInset()) }
    /// 可选目标导航，见 TweakBoxItemNavigationDestination。
    func tweakBoxNavigationDestination<Item: Equatable, Destination: View>(
        item: Binding<Item?>,
        @ViewBuilder destination: @escaping (Item) -> Destination
    ) -> some View {
        modifier(TweakBoxItemNavigationDestination(item: item,
                                                   destination: destination))
    }
}

/// 本地化：中文原文作键，Localizable.xcstrings 提供英文，
/// 语言在设置里选择（默认跟随系统，也可手动切换中文 / English）。
public extension Date {
    /// zip 的 DOS 时间下限是 1980 年：包内没带时间时条目时间落在
    /// 纪元/DOS 下限附近，那不是真实修改时间，按无效处理。
    var tweakBoxIsValidFileTime: Bool { timeIntervalSince1970 > 315619200 }
}

public extension URL {
    /// 显示用日期：修改时间有效用修改时间；无效（旧解压落下的纪元时间）
    /// 用创建日期，即导入/解压落盘那天；两者都无效时把修改时间修为
    /// 现在并显示，保证每个文件都有真实日期。
    var tweakBoxDisplayDate: Date {
        let values = try? resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey])
        if let modified = values?.contentModificationDate, modified.tweakBoxIsValidFileTime {
            return modified
        }
        if let created = values?.creationDate, created.tweakBoxIsValidFileTime {
            return created
        }
        let now = Date()
        try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: path)
        return now
    }
}

public extension Int64 {
    /// 文件大小文案（文件页/项目/构建结果/属性共用同一口径）。
    var tweakBoxFileSize: String {
        ByteCountFormatter.string(fromByteCount: self, countStyle: .file)
    }
}

public extension String {
    var tweakBoxLocalized: String { TweakBoxLocalizedString(self) }
    func tweakBoxFormat(_ args: CVarArg...) -> String {
        String(format: tweakBoxLocalized, arguments: args)
    }
}

// MARK: - 主题常量

/// 全局视觉令牌：深炭黑强调色、暖米灰绿底、大圆角卡片，深浅模式自适应。
public enum TweakBoxTheme {

    /// 过渡动画统一参数：菜单/底栏高亮用同一弹簧，弹窗/HUD/底栏显隐用同一淡入淡出。
    public static let glassSpring = Animation.spring(response: 0.34, dampingFraction: 0.88)
    public static let glassFade = Animation.easeInOut(duration: 0.2)

    /// 深炭黑强调色（滑杆、加号与文字按钮）：
    /// 浅色深炭黑，深色反转为暖浅灰。
    public static var accentUIColor: UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.92, green: 0.92, blue: 0.90, alpha: 1)
                : UIColor(red: 0.20, green: 0.20, blue: 0.20, alpha: 1)
        }
    }
    /// 开关开启轨色：浅色深炭黑，深色深灰轨配白钮，不反转成浅灰。
    public static var switchOnUIColor: UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.23, green: 0.23, blue: 0.24, alpha: 1)
                : UIColor(red: 0.20, green: 0.20, blue: 0.20, alpha: 1)
        }
    }
    public static var switchOn: Color { Color(switchOnUIColor) }
    /// 强调色底上的文字/图标色：浅色白字，深色炭黑字。
    public static var onAccentUIColor: UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.16, green: 0.16, blue: 0.16, alpha: 1)
                : .white
        }
    }
    public static var onAccent: Color { Color(onAccentUIColor) }
    /// 选中底色透明度：与悬浮底栏选中胶囊同一档灰底、无描边，
    /// 单选、多选、分段、菜单、底栏共用；各控件形状保持原样。
    public static func selectionFillOpacity(dark: Bool) -> Double {
        dark ? 0.22 : 0.13
    }

    /// 图标单色：黑/深灰裸图标，深色模式自动反转。
    public static var iconColor: Color { Color(.label) }
    public static var accent: Color { Color(accentUIColor) }

    /// 栏体淡渐变透色：悬浮底栏的标志效果，导航栏、多选底栏共用同一份，
    /// 垫在毛玻璃材质下透出来，顶底两栏看起来是同一块玻璃。
    public static var glassBarGradient: LinearGradient {
        LinearGradient(
            colors: [Color(red: 0.85, green: 0.80, blue: 0.72).opacity(0.20),
                     Color(red: 0.62, green: 0.68, blue: 0.60).opacity(0.18),
                     Color(red: 0.62, green: 0.68, blue: 0.60).opacity(0.22)],
            startPoint: .leading, endPoint: .trailing)
    }

    /// 暖米色页面底，深色模式用深灰绿色。
    public static var pageBackground: Color {
        Color(UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.09, green: 0.10, blue: 0.09, alpha: 1)
                : UIColor(red: 0.96, green: 0.94, blue: 0.91, alpha: 1)
        })
    }
    /// 卡片灰绿透色：毛玻璃卡、行、胶囊共用同一层，
    /// 浅色透出灰绿，深色透出深灰绿，与页面底同色系。
    public static func cardTint(dark: Bool) -> Color {
        Color(red: 0.55, green: 0.60, blue: 0.55).opacity(dark ? 0.14 : 0.12)
    }
    /// 同上，UIKit 页（编辑器行号栏、系统工具栏外观）用。
    public static var cardTintUIColor: UIColor {
        UIColor { traits in
            UIColor(red: 0.55, green: 0.60, blue: 0.55,
                    alpha: traits.userInterfaceStyle == .dark ? 0.30 : 0.22)
        }
    }

    /// 玻璃细白描边：卡、行、胶囊、图标底块共用同一档，深色弱一档。
    public static func glassStroke(dark: Bool) -> Color {
        Color.white.opacity(dark ? 0.18 : 0.60)
    }

    public static var primaryText: Color { Color(.label) }
    public static var secondaryText: Color { Color(.secondaryLabel) }

    /// 圆角阶梯：分组大卡 28、玻璃卡 24、选择行 20、选项瓷砖与按钮 18、
    /// 输入框 14、图标底块 13，全 App 按层级取同一档。
    public static let groupRadius: CGFloat = 28
    public static let glassRadius: CGFloat = 24
    public static let rowRadius: CGFloat = 20
    public static let tileRadius: CGFloat = 18
    public static let fieldRadius: CGFloat = 14
    public static let badgeRadius: CGFloat = 13
    /// 项目图标圆角（图标块内嵌图片用）。
    /// 页面左右边距、卡片内边距、行内间距。
    public static let pageInset: CGFloat = 16
    public static let cardPadding: CGFloat = 12
    public static let rowSpacing: CGFloat = 12
    /// 图标块尺寸：设置行 / 文件行 / 项目行。
    public static let fileIconBox: CGFloat = 42
    /// iPad 上内容最大宽度，避免卡片拉满横屏。
    public static let contentMaxWidth: CGFloat = 760
    /// 悬浮底栏占高：栏体约 67 加底部边距 8，留白再多给几 pt，
    /// 页面最后一项滚到底时完整露在底栏上方。
    public static let tabBarClearance: CGFloat = 84

    // 字号阶梯：16 / 15 / 13，说明文字 12 / 11。
    public static let titleFont: Font = .system(size: 16, weight: .semibold)
    public static let bodyFont: Font = .system(size: 15)
    public static let secondaryFont: Font = .system(size: 13)
    public static let captionFont: Font = .system(size: 12)
    public static let footnoteFont: Font = .system(size: 11)
    /// 导航栏标题与顶栏文字按钮（选择/取消/完成等）共用字号字重。
    public static let barTitleFont: Font = .system(size: 15, weight: .semibold)
    /// 编辑器等宽字体，日志小一号。
    public static let codeFont: Font = .system(size: 13, weight: .regular, design: .monospaced)
    public static let logFont: Font = .system(size: 12, weight: .regular, design: .monospaced)

    /// 文件类型图标单色：动态黑/灰分层，包与代码最深、媒体次之，
    /// 深浅模式自适应，整体中性灰和谐。
    public static func fileColor(for path: String) -> Color {
        let ext = (path as NSString).pathExtension.lowercased()
        switch ext {
        case "deb", "ipa", "tipa", "dylib", "zip", "tar", "gz", "tgz", "bz2", "tbz", "tbz2",
             "xz", "txz", "7z", "rar", "cab", "cpio", "pkg", "jar", "dmg", "xcarchive":
            return Color(.label)
        case "png", "jpg", "jpeg", "gif", "heic", "heif", "webp", "bmp", "tiff", "tif", "svg",
             "mp3", "wav", "m4a", "aac", "flac", "aiff", "aif", "caf", "mp4", "mov", "m4v":
            return Color(.secondaryLabel)
        default:
            return Color(.label)
        }
    }

    /// 文件类型 SF Symbol：与文件页分类一致。
    public static func fileSymbol(for path: String) -> String {
        let ext = (path as NSString).pathExtension.lowercased()
        switch ext {
        case "deb", "ipa", "tipa", "dylib", "app", "framework", "appex", "bundle": return "shippingbox.fill"
        case "zip", "tar", "gz", "tgz", "bz2", "tbz", "tbz2", "xz", "txz", "7z", "rar",
             "cab", "cpio", "pkg", "jar", "dmg", "xcarchive": return "archivebox.fill"
        case "png", "jpg", "jpeg", "gif", "heic", "heif", "webp", "bmp", "tiff", "tif", "svg":
            return "photo.fill"
        case "pdf", "doc", "docx", "pages", "rtf": return "doc.richtext.fill"
        case "xls", "xlsx", "numbers", "csv", "tsv": return "tablecells.fill"
        case "ppt", "pptx", "key": return "rectangle.on.rectangle.angled.fill"
        case "epub": return "book.fill"
        case "mp3", "wav", "m4a", "aac", "flac", "aiff", "aif", "caf": return "music.note"
        case "mp4", "mov", "m4v": return "film.fill"
        case "m", "mm", "h", "hpp", "swift", "xm", "x", "c", "cpp", "cc", "cxx":
            return "chevron.left.forwardslash.chevron.right"
        case "plist", "json", "xml", "xcstrings", "entitlements": return "slider.horizontal.3"
        case "ttf", "otf", "woff", "woff2": return "textformat"
        case "cer", "crt", "p12", "pem", "key", "mobileprovision": return "lock.fill"
        case "txt", "md", "log", "srt": return "doc.text.fill"
        default: return "doc.fill"
        }
    }
}

// MARK: - 液态玻璃

/// 页面背景：暖米底加暖沙、灰绿渐变光晕，毛玻璃卡片透出底色。
/// 静态渐变，长列表滚动不增加绘制负担。
public struct TweakBoxGlassBackground: View {
    @Environment(\.colorScheme) private var scheme
    public init() {}
    public var body: some View {
        ZStack {
            TweakBoxTheme.pageBackground
            LinearGradient(
                colors: scheme == .dark
                    ? [Color(red: 0.45, green: 0.40, blue: 0.32).opacity(0.16), Color.clear,
                       Color(red: 0.35, green: 0.42, blue: 0.35).opacity(0.18)]
                    : [Color(red: 0.93, green: 0.87, blue: 0.79).opacity(0.55), Color.clear,
                       Color(red: 0.78, green: 0.84, blue: 0.76).opacity(0.55)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
            LinearGradient(
                colors: [Color.clear,
                         Color(red: 0.62, green: 0.68, blue: 0.60)
                            .opacity(scheme == .dark ? 0.10 : 0.16)],
                startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
    }
}

public extension View {
    /// 自绘毛玻璃卡片：全系统同一套 ultraThinMaterial 加细白描边，无双轨。
    func tweakBoxGlassCard(radius: CGFloat = TweakBoxTheme.glassRadius) -> some View {
        modifier(TweakBoxGlassCard(radius: radius))
    }
    /// 根页面标题：居中小字与左右按钮同行，不占大标题高度；
    /// 文字与顶栏文字按钮同一效果（15pt 半粗、主文字色，见导航栏外观）。
    func tweakBoxRootTitle(_ title: String) -> some View {
        self.navigationTitle(title.tweakBoxLocalized)
            .navigationBarTitleDisplayMode(.inline)
            .tweakBoxGlassNavigationBar()
    }
    /// 导航栏与悬浮底栏同一效果：淡渐变透色垫底加毛玻璃加细白描边
    /// 加投影，下沿大圆角。系统顶栏背景隐藏（材质顶栏会自带发丝线），
    /// 自绘垫底盖住状态栏与导航栏区域，滚动内容从其下穿过被模糊，
    /// 标题与按钮在垫底之上；无底部分割线。
    func tweakBoxGlassNavigationBar() -> some View {
        modifier(TweakBoxGlassNavigationBar())
    }
    /// 栏体表面：渐变垫底加毛玻璃卡加投影，悬浮底栏、多选底栏共用，
    /// 与导航栏垫底同一套参数，顶底两栏效果一致。
    func tweakBoxGlassBarSurface(radius: CGFloat) -> some View {
        modifier(TweakBoxGlassBarSurface(radius: radius))
    }
    /// 顶栏按钮玻璃胶囊圆底，和悬浮底栏同材质同投影；
    /// 图标统一 16 半粗主色，调用方不再自设字号字色。
    func tweakBoxGlassBarButton() -> some View {
        self.font(.system(size: 16, weight: .semibold))
            .foregroundStyle(TweakBoxTheme.primaryText)
            .frame(width: 36, height: 36)
            .tweakBoxGlassCard(radius: TweakBoxTheme.tileRadius)
            .shadow(color: .black.opacity(0.10), radius: 8, y: 3)
    }
    /// 顶栏文字按钮玻璃胶囊：取消/完成/保存/多选等全 App 同一样式，
    /// 不再是裸彩色文字。确认类用炭黑字，删除类用红色字。
    func tweakBoxGlassBarTextButton(destructive: Bool = false,
                                    prominent: Bool = false,
                                    height: CGFloat = 36) -> some View {
        modifier(TweakBoxGlassBarTextButton(destructive: destructive,
                                            prominent: prominent, height: height))
    }
    /// 子页统一页面样式：液态玻璃背景加毛玻璃顶栏，
    /// Form/List 隐藏系统滚动底色透出渐变。
    func tweakBoxPageStyle() -> some View {
        self.scrollContentBackground(.hidden)
            .background(TweakBoxGlassBackground())
            .tweakBoxGlassNavigationBar()
    }
    /// 多选底栏统一悬浮胶囊：与编辑器状态栏同尺寸同材质，
    /// 内边距 14/7、圆角 22，内容高 30 时整栏高 44；
    /// 叠在 Tab 栏上方不遮挡内容（走 safeAreaInset 调用）。
    func tweakBoxSelectionBar() -> some View {
        self.padding(.horizontal, 14)
            .padding(.vertical, 7)
            .tweakBoxGlassBarSurface(radius: 22)
            .padding(.horizontal, 18)
            .padding(.bottom, 8)
    }
    /// 列表行统一样式：透明底、无分隔线，insets 为 nil 时保留系统边距。
    @ViewBuilder
    func tweakBoxListRow(insets: EdgeInsets? = EdgeInsets()) -> some View {
        let row = listRowBackground(Color.clear).listRowSeparator(.hidden)
        if let insets { row.listRowInsets(insets) } else { row }
    }
    /// 同上，左右统一页边距，只给上下间距。
    func tweakBoxListRow(vertical: CGFloat) -> some View {
        tweakBoxListRow(insets: EdgeInsets(top: vertical, leading: TweakBoxTheme.pageInset,
                                           bottom: vertical, trailing: TweakBoxTheme.pageInset))
    }
    /// 共用列表行卡片样式的底：独立大圆角毛玻璃卡，选中行底色加深，
    /// 全系统同一套 ultraThinMaterial 叠灰透色，无版本分支。
    /// 只供 TweakBoxListRow 内部使用，各页不再直接拼行。
    fileprivate func tweakBoxGlassRow(selected: Bool = false) -> some View {
        modifier(TweakBoxGlassRow(selected: selected))
    }

    /// 玻璃胶囊底：搜索栏、分段控件、进度条共用，全系统同效果。
    func tweakBoxGlassCapsule() -> some View {
        modifier(TweakBoxGlassCapsule())
    }
    /// 输入框玻璃底：毛玻璃加大圆角细描边，弹窗与表单共用。
    func tweakBoxGlassField() -> some View {
        modifier(TweakBoxGlassField())
    }
    fileprivate func tweakBoxGlassFieldBody(dark: Bool) -> some View {
        self.font(TweakBoxTheme.bodyFont)
            .foregroundStyle(TweakBoxTheme.primaryText)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background {
                let shape = RoundedRectangle(cornerRadius: TweakBoxTheme.fieldRadius,
                                             style: .continuous)
                shape.fill(.ultraThinMaterial)
                    .overlay(shape.fill(TweakBoxTheme.cardTint(dark: dark)))
                    .overlay(shape.strokeBorder(
                        TweakBoxTheme.glassStroke(dark: dark), lineWidth: 0.8))
            }
    }
    /// 开关统一开启轨色：浅色深炭黑，深色深灰轨白钮。
    func tweakBoxGlassToggle() -> some View { tint(TweakBoxTheme.switchOn) }
    /// 进度条统一深炭黑，线性进度置于玻璃胶囊内。
    func tweakBoxGlassProgress() -> some View {
        self.tint(TweakBoxTheme.accent)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .tweakBoxGlassCapsule()
    }
}

/// 玻璃胶囊底实现：全系统同一套 ultraThinMaterial 加灰透色与细白描边。
private struct TweakBoxGlassCapsule: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content
            .background {
                Capsule().fill(.ultraThinMaterial)
                    .overlay(Capsule().fill(TweakBoxTheme.cardTint(dark: scheme == .dark)))
                    .overlay(Capsule().strokeBorder(
                        TweakBoxTheme.glassStroke(dark: scheme == .dark), lineWidth: 0.8))
            }
    }
}

/// 输入框玻璃底实现：按深浅模式取灰绿透色与描边。
private struct TweakBoxGlassField: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content.tweakBoxGlassFieldBody(dark: scheme == .dark)
    }
}

/// 栏体表面实现：淡渐变透色垫在毛玻璃卡下，投影与悬浮底栏一致。
private struct TweakBoxGlassBarSurface: ViewModifier {
    let radius: CGFloat
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content
            .background {
                TweakBoxTheme.glassBarGradient
                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            }
            .tweakBoxGlassCard(radius: radius)
            .shadow(color: .black.opacity(scheme == .dark ? 0.35 : 0.14),
                    radius: 18, y: 6)
    }
}

/// 导航栏垫底：与悬浮底栏同一套渐变加毛玻璃加描边加投影，
/// 仅下沿大圆角、顶沿贴屏幕顶，滚动内容从其下穿过被模糊。
struct TweakBoxGlassBarBackdrop: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: 0, bottomLeadingRadius: TweakBoxTheme.glassRadius,
            bottomTrailingRadius: TweakBoxTheme.glassRadius, topTrailingRadius: 0,
            style: .continuous)
        shape.fill(.ultraThinMaterial)
            .overlay(shape.fill(TweakBoxTheme.glassBarGradient))
            .overlay(shape.fill(Color.primary.opacity(0.045)))
            .overlay(shape.strokeBorder(
                TweakBoxTheme.glassStroke(dark: scheme == .dark), lineWidth: 0.8))
            .shadow(color: .black.opacity(scheme == .dark ? 0.35 : 0.14),
                    radius: 18, y: 6)
    }
}

/// 导航栏统一效果：隐藏系统顶栏背景，自绘垫底覆盖状态栏与导航栏
/// 区域（高度取内容顶部安全区，随顶栏与搜索栏变化），
/// 不拦截触摸，标题、返回与工具栏按钮仍由系统排布在垫底之上。
private struct TweakBoxGlassNavigationBar: ViewModifier {
    func body(content: Content) -> some View {
        content
            .toolbarBackground(.hidden, for: .navigationBar)
            .overlay(alignment: .top) {
                GeometryReader { geo in
                    TweakBoxGlassBarBackdrop()
                        .frame(height: geo.safeAreaInsets.top)
                        .offset(y: -geo.safeAreaInsets.top)
                }
                .allowsHitTesting(false)
            }
    }
}

/// 液态玻璃搜索栏：放大镜加输入框加清除按钮，玻璃胶囊底，
/// 替代系统 searchable 的灰底样式，全系统同效果。
public struct TweakBoxGlassSearchBar: View {
    @Binding var text: String
    let prompt: String
    @FocusState private var focused: Bool
    public init(text: Binding<String>, prompt: String) {
        self._text = text; self.prompt = prompt
    }
    public var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(TweakBoxTheme.secondaryText)
            TextField(prompt.tweakBoxLocalized, text: $text)
                .font(TweakBoxTheme.bodyFont)
                .foregroundStyle(TweakBoxTheme.primaryText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($focused)
                .onSubmit { focused = false }
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Color(.tertiaryLabel))
                }
                .accessibilityLabel("清除搜索".tweakBoxLocalized)
            }
            if focused {
                Button {
                    text = ""
                    focused = false
                } label: {
                    Text("取消".tweakBoxLocalized)
                        .font(TweakBoxTheme.secondaryFont.weight(.semibold))
                        .foregroundStyle(TweakBoxTheme.primaryText)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .tweakBoxGlassCapsule()
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 40)
        .tweakBoxGlassCapsule()
    }
}

/// 自绘玻璃分段控件：玻璃胶囊托底，选中段灰底（与底栏选中同档）加半粗字，
/// 未选次级色，替代系统分段控件外观，全 App 同一效果。
public struct TweakBoxGlassSegmentedPicker<Option: Hashable>: View {
    let options: [(Option, String)]
    @Binding var selection: Option
    @Environment(\.colorScheme) private var scheme
    public init(options: [(Option, String)], selection: Binding<Option>) {
        self.options = options; self._selection = selection
    }
    public var body: some View {
        HStack(spacing: 4) {
            ForEach(options.indices, id: \.self) { index in
                let option = options[index]
                let selected = option.0 == selection
                Button {
                    guard !selected else { return }
                    TweakBoxHaptics.selection()
                    withAnimation(TweakBoxTheme.glassSpring) { selection = option.0 }
                } label: {
                    Text(option.1.tweakBoxLocalized)
                        .font(TweakBoxTheme.secondaryFont
                            .weight(selected ? .semibold : .regular))
                        .foregroundStyle(selected ? TweakBoxTheme.primaryText
                                                  : TweakBoxTheme.secondaryText)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .frame(height: 28)
                        .background {
                            if selected {
                                Capsule()
                                    .fill(Color.primary.opacity(
                                        TweakBoxTheme.selectionFillOpacity(
                                            dark: scheme == .dark)))
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .tweakBoxGlassCapsule()
    }
}

/// 液态玻璃选择行底：毛玻璃加灰绿透色，选中换底栏同档灰底，
/// 单选行与多选行同一效果。
private struct TweakBoxGlassRow: ViewModifier {
    let selected: Bool
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                let shape = RoundedRectangle(cornerRadius: TweakBoxTheme.rowRadius,
                                             style: .continuous)
                shape.fill(.ultraThinMaterial)
                    .overlay(shape.fill(selected
                        ? Color.primary.opacity(
                            TweakBoxTheme.selectionFillOpacity(dark: scheme == .dark))
                        : TweakBoxTheme.cardTint(dark: scheme == .dark)))
                    .overlay(shape.strokeBorder(
                        TweakBoxTheme.glassStroke(dark: scheme == .dark),
                        lineWidth: 0.8))
            }
            .contentShape(RoundedRectangle(cornerRadius: TweakBoxTheme.rowRadius,
                                           style: .continuous))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

/// 设置分组大卡：分组小标题下的一整块大圆角玻璃卡，
/// 行、开关、滑杆都在卡内以分隔线区分，全系统同效果。
public struct TweakBoxGlassGroupCard<Content: View>: View {
    let content: Content
    @Environment(\.colorScheme) private var scheme
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View {
        VStack(spacing: 0) { content }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                let shape = RoundedRectangle(cornerRadius: TweakBoxTheme.groupRadius,
                                             style: .continuous)
                shape.fill(.ultraThinMaterial)
                    .overlay(shape.fill(TweakBoxTheme.cardTint(dark: scheme == .dark)))
                    .overlay(shape.strokeBorder(
                        TweakBoxTheme.glassStroke(dark: scheme == .dark), lineWidth: 0.8))
            }
    }
}

/// 组卡内分隔线：与行首图标对齐缩进。
public struct TweakBoxGlassDivider: View {
    public init() {}
    public var body: some View {
        Divider().padding(.leading, 60).padding(.vertical, 1)
    }
}

/// 横向选项瓷砖：图标在上、文字在下。单选（外观/语言/SDK 等）与
/// 多选（DEB 类型）共用同一套选中反馈：底栏同档灰底、标题加粗，形状不变。
public struct TweakBoxOptionTile: View {
    let icon: String
    let title: String
    var subtitle: String = ""
    let selected: Bool
    @Environment(\.colorScheme) private var scheme
    public init(icon: String, title: String, subtitle: String = "", selected: Bool) {
        self.icon = icon; self.title = title; self.subtitle = subtitle; self.selected = selected
    }
    public var body: some View {
        VStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 21))
                .foregroundStyle(TweakBoxTheme.primaryText)
            Text(title)
                .font(selected ? TweakBoxTheme.bodyFont.weight(.semibold)
                               : TweakBoxTheme.bodyFont)
                .foregroundStyle(TweakBoxTheme.primaryText)
                .lineLimit(1).minimumScaleFactor(0.8)
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(TweakBoxTheme.footnoteFont)
                    .foregroundStyle(TweakBoxTheme.secondaryText)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12).padding(.horizontal, 6)
        .background {
            let shape = RoundedRectangle(cornerRadius: TweakBoxTheme.tileRadius,
                                         style: .continuous)
            shape.fill(selected
                ? Color.primary.opacity(
                    TweakBoxTheme.selectionFillOpacity(dark: scheme == .dark))
                : TweakBoxTheme.cardTint(dark: scheme == .dark))
                .overlay(shape.strokeBorder(
                    TweakBoxTheme.glassStroke(dark: scheme == .dark),
                    lineWidth: 0.8))
        }
        .contentShape(RoundedRectangle(cornerRadius: TweakBoxTheme.tileRadius,
                                       style: .continuous))
    }
}

/// 多选勾选圈：炭黑圆底对勾，用于文件/项目多选模式的勾选框。
public struct TweakBoxSelectionCheck: View {
    var size: CGFloat = 24
    public init(size: CGFloat = 24) { self.size = size }
    public var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: size * 0.5, weight: .bold))
            .foregroundStyle(TweakBoxTheme.onAccent)
            .frame(width: size, height: size)
            .background(Circle().fill(TweakBoxTheme.accent))
    }
}

/// 分组小标题：深灰半粗小字，左对齐，与设置分组一致。
/// 用在 List 分组头时清掉系统白底，透出页面玻璃渐变；
/// 用在滚动视图里时列表修饰不生效。
public struct TweakBoxSectionTitle: View {
    let title: String
    public init(_ title: String) { self.title = title }
    public var body: some View {
        Text(title.tweakBoxLocalized)
            .font(TweakBoxTheme.barTitleFont)
            .foregroundStyle(TweakBoxTheme.primaryText.opacity(0.72))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 6)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

/// List 分组脚注：小字说明，清掉系统白底透出页面玻璃渐变。
/// 文案由调用方本地化后传入。
public struct TweakBoxSectionFooter: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View {
        Text(text)
            .font(TweakBoxTheme.captionFont)
            .foregroundStyle(TweakBoxTheme.secondaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 6)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

/// 全 App 统一空状态：图标加标题加可选说明，居中。
public struct TweakBoxEmptyState: View {
    let icon: String
    let title: String
    var detail: String = ""
    public init(icon: String, title: String, detail: String = "") {
        self.icon = icon; self.title = title; self.detail = detail
    }
    public var body: some View {
        VStack(spacing: 10) {
            TweakBoxIconBadge(icon)
            Text(title.tweakBoxLocalized)
                .font(TweakBoxTheme.titleFont)
                .foregroundStyle(TweakBoxTheme.primaryText)
                .multilineTextAlignment(.center)
            if !detail.isEmpty {
                Text(detail.tweakBoxLocalized)
                    .font(TweakBoxTheme.secondaryFont)
                    .foregroundStyle(TweakBoxTheme.secondaryText)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
        .padding(.horizontal, TweakBoxTheme.pageInset)
        .tweakBoxGlassCard(radius: TweakBoxTheme.glassRadius)
        .padding(.horizontal, TweakBoxTheme.pageInset)
        .padding(.vertical, 10)
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }
}

/// 顶栏文字按钮实现：玻璃胶囊底加语义字色，禁用时变淡。
private struct TweakBoxGlassBarTextButton: ViewModifier {
    let destructive: Bool
    let prominent: Bool
    let height: CGFloat
    @Environment(\.isEnabled) private var isEnabled
    func body(content: Content) -> some View {
        content
            .font(TweakBoxTheme.barTitleFont)
            .foregroundStyle(destructive ? Color.red
                             : prominent ? TweakBoxTheme.accent
                             : TweakBoxTheme.primaryText)
            .padding(.horizontal, 14)
            .frame(height: height)
            .tweakBoxGlassCard(radius: height / 2)
            .shadow(color: .black.opacity(0.10), radius: 8, y: 3)
            .opacity(isEnabled ? 1 : 0.4)
    }
}

/// 行首统一图标：单色图标加圆角描边底块，设置行、各列表入口
/// 与菜单行共用同一效果；菜单卡较窄，传小一档尺寸，图标与
/// 圆角随底块等比缩放。color 只给菜单危险项的红色图标用。
public struct TweakBoxIconBadge: View {
    let icon: String
    var size: CGFloat = TweakBoxTheme.fileIconBox
    var color: Color?
    @Environment(\.colorScheme) private var scheme
    public init(_ icon: String, size: CGFloat = TweakBoxTheme.fileIconBox,
                color: Color? = nil) {
        self.icon = icon; self.size = size; self.color = color
    }
    public var body: some View {
        Image(systemName: icon)
            .font(.system(size: size * 19 / TweakBoxTheme.fileIconBox,
                          weight: .medium))
            .foregroundStyle(color ?? TweakBoxTheme.primaryText.opacity(0.85))
            .frame(width: size, height: size)
            .background {
                let shape = RoundedRectangle(
                    cornerRadius: TweakBoxTheme.badgeRadius
                        * size / TweakBoxTheme.fileIconBox,
                    style: .continuous)
                shape.fill(Color.white.opacity(scheme == .dark ? 0.06 : 0.28))
                    .overlay(shape.fill(TweakBoxTheme.cardTint(dark: scheme == .dark)))
                    .overlay(shape.strokeBorder(
                        TweakBoxTheme.glassStroke(dark: scheme == .dark), lineWidth: 0.8))
            }
    }
}

/// 文件/文件夹类型图标：统一单色玻璃底块加单色图标，
/// 文件页、文件夹选择、编辑器文件列表、构建结果共用，全系统同效果。
public struct TweakBoxGlassFileIcon: View {
    let icon: String
    let color: Color
    var size: CGFloat = TweakBoxTheme.fileIconBox
    @Environment(\.colorScheme) private var scheme
    public init(icon: String, color: Color, size: CGFloat = TweakBoxTheme.fileIconBox) {
        self.icon = icon; self.color = color; self.size = size
    }
    /// 按路径分类（文件）；文件夹传 isDirectory 用单色 folder.fill。
    public init(path: String, isDirectory: Bool = false,
                size: CGFloat = TweakBoxTheme.fileIconBox) {
        self.icon = isDirectory ? "folder.fill" : TweakBoxTheme.fileSymbol(for: path)
        self.color = isDirectory ? TweakBoxTheme.iconColor : TweakBoxTheme.fileColor(for: path)
        self.size = size
    }
    public var body: some View {
        Image(systemName: icon)
            .font(.system(size: size * 0.46, weight: .medium))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background {
                let shape = RoundedRectangle(cornerRadius: TweakBoxTheme.badgeRadius,
                                             style: .continuous)
                shape.fill(.ultraThinMaterial)
                    .overlay(shape.fill(Color.white.opacity(scheme == .dark ? 0.06 : 0.28)))
                    .overlay(shape.strokeBorder(
                        TweakBoxTheme.glassStroke(dark: scheme == .dark), lineWidth: 0.8))
            }
    }
}

/// 行尾统一箭头。
public struct TweakBoxChevron: View {
    public init() {}
    public var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color(.tertiaryLabel))
    }
}

/// 共用列表行样式：独立玻璃卡、组卡内行、菜单胶囊行，
/// 三种外观同一套排布，形状与内边距按样式取既有档位。
public enum TweakBoxListRowStyle {
    case card   // 独立大圆角玻璃卡，选中时换底栏同档灰底
    case group  // 分组大卡内的行，无独立底，靠分隔线区分
    case menu   // 吸附菜单内的胶囊行，底色由菜单按钮样式绘制
}

/// 列表行标题与副标题：标题 16 半粗、副标题 13 次级色为默认档，
/// 特殊行（属性值、诊断、路径）按需换字号字色与行距。
public struct TweakBoxListRowText: View {
    let title: String
    var subtitle = ""
    var titleFont = TweakBoxTheme.titleFont
    var titleColor = TweakBoxTheme.primaryText
    var subtitleFont = TweakBoxTheme.secondaryFont
    var subtitleColor = TweakBoxTheme.secondaryText
    var spacing: CGFloat = 2
    var titleLineLimit: Int?
    var subtitleLineLimit: Int?
    var subtitleSelectable = false
    public init(title: String, subtitle: String = "",
                titleFont: Font = TweakBoxTheme.titleFont,
                titleColor: Color = TweakBoxTheme.primaryText,
                subtitleFont: Font = TweakBoxTheme.secondaryFont,
                subtitleColor: Color = TweakBoxTheme.secondaryText,
                spacing: CGFloat = 2, titleLineLimit: Int? = nil,
                subtitleLineLimit: Int? = nil, subtitleSelectable: Bool = false) {
        self.title = title; self.subtitle = subtitle
        self.titleFont = titleFont; self.titleColor = titleColor
        self.subtitleFont = subtitleFont; self.subtitleColor = subtitleColor
        self.spacing = spacing; self.titleLineLimit = titleLineLimit
        self.subtitleLineLimit = subtitleLineLimit
        self.subtitleSelectable = subtitleSelectable
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            Text(title).font(titleFont).foregroundStyle(titleColor)
                .lineLimit(titleLineLimit)
            if !subtitle.isEmpty {
                if subtitleSelectable {
                    Text(subtitle).font(subtitleFont)
                        .foregroundStyle(subtitleColor)
                        .lineLimit(subtitleLineLimit).textSelection(.enabled)
                } else {
                    Text(subtitle).font(subtitleFont)
                        .foregroundStyle(subtitleColor)
                        .lineLimit(subtitleLineLimit)
                }
            }
        }
    }
}

/// 全 App 共用列表行：左件加标题副标题（或自定义内容）加右件。
/// 文件、项目、设置、构建、plist、菜单等所有列表行走这一套，
/// 左件放图标底块/文件图标/勾选圈，右件放箭头/开关/值/勾选，
/// 选中、缩进（plist 树）、危险色由参数控制，不再各页手写排布。
/// 标题副标题按原文显示，本地化由调用方传入前完成。
public struct TweakBoxListRow<Leading: View, Content: View, Trailing: View>: View {
    let style: TweakBoxListRowStyle
    var selected = false
    var indent: CGFloat = 0
    var verticalPadding: CGFloat = 10  // 组卡内行上下内边距：设置行 10，构建设置行 9
    let leading: Leading
    let content: Content
    let trailing: Trailing
    public init(style: TweakBoxListRowStyle = .card, selected: Bool = false,
                indent: CGFloat = 0, verticalPadding: CGFloat = 10,
                @ViewBuilder leading: () -> Leading,
                @ViewBuilder content: () -> Content,
                @ViewBuilder trailing: () -> Trailing) {
        self.style = style; self.selected = selected
        self.indent = indent; self.verticalPadding = verticalPadding
        self.leading = leading(); self.content = content(); self.trailing = trailing()
    }
    public var body: some View { styled.padding(.leading, indent) }
    @ViewBuilder
    private var styled: some View {
        // 无左/右件时不占位也不留间距；无右件时不加 Spacer，
        // 开关、日期选择等内容槽控件保持自身拉伸排布。
        let row = HStack(spacing: TweakBoxTheme.rowSpacing) {
            if Leading.self != EmptyView.self { leading }
            content
            if Trailing.self != EmptyView.self { Spacer(); trailing }
        }
        switch style {
        case .card:
            row.tweakBoxGlassRow(selected: selected)
        case .group:
            // 无右件时也要撑满组卡宽度，行首对齐、整行可点。
            row.padding(.horizontal, 6).padding(.vertical, verticalPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        case .menu:
            // 行高只比图标底块多留几 pt，十项菜单仍一屏放完；
            // 撑满菜单卡宽度，每项胶囊等宽整行，不按文字长短缩。
            row.padding(.horizontal, 20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 48)
                .contentShape(Rectangle())
        }
    }
}

public extension TweakBoxListRow where Content == TweakBoxListRowText {
    /// 标题副标题行：左件与右件由调用方拼（图标、勾选、箭头、开关等）。
    init(title: String, subtitle: String = "",
         style: TweakBoxListRowStyle = .card, selected: Bool = false,
         indent: CGFloat = 0, verticalPadding: CGFloat = 10,
         titleFont: Font = TweakBoxTheme.titleFont,
         titleColor: Color = TweakBoxTheme.primaryText,
         subtitleFont: Font = TweakBoxTheme.secondaryFont,
         subtitleColor: Color = TweakBoxTheme.secondaryText,
         textSpacing: CGFloat = 2, titleLineLimit: Int? = nil,
         subtitleLineLimit: Int? = nil, subtitleSelectable: Bool = false,
         @ViewBuilder leading: () -> Leading,
         @ViewBuilder trailing: () -> Trailing) {
        self.init(style: style, selected: selected, indent: indent,
                  verticalPadding: verticalPadding, leading: leading,
                  content: { TweakBoxListRowText(
                      title: title, subtitle: subtitle, titleFont: titleFont,
                      titleColor: titleColor, subtitleFont: subtitleFont,
                      subtitleColor: subtitleColor, spacing: textSpacing,
                      titleLineLimit: titleLineLimit,
                      subtitleLineLimit: subtitleLineLimit,
                      subtitleSelectable: subtitleSelectable) },
                  trailing: trailing)
    }
}

public extension TweakBoxListRow
where Leading == TweakBoxIconBadge, Content == TweakBoxListRowText {
    /// 图标底块行：设置、优化、属性等行首统一图标的行。
    init(icon: String, title: String, subtitle: String = "",
         style: TweakBoxListRowStyle = .card, selected: Bool = false,
         indent: CGFloat = 0, verticalPadding: CGFloat = 10,
         titleFont: Font = TweakBoxTheme.titleFont,
         titleColor: Color = TweakBoxTheme.primaryText,
         subtitleFont: Font = TweakBoxTheme.secondaryFont,
         subtitleColor: Color = TweakBoxTheme.secondaryText,
         textSpacing: CGFloat = 2, titleLineLimit: Int? = nil,
         subtitleLineLimit: Int? = nil, subtitleSelectable: Bool = false,
         @ViewBuilder trailing: () -> Trailing) {
        self.init(title: title, subtitle: subtitle, style: style,
                  selected: selected, indent: indent,
                  verticalPadding: verticalPadding, titleFont: titleFont,
                  titleColor: titleColor, subtitleFont: subtitleFont,
                  subtitleColor: subtitleColor, textSpacing: textSpacing,
                  titleLineLimit: titleLineLimit,
                  subtitleLineLimit: subtitleLineLimit,
                  subtitleSelectable: subtitleSelectable,
                  leading: { TweakBoxIconBadge(icon) }, trailing: trailing)
    }
}

public extension TweakBoxListRow
where Leading == TweakBoxIconBadge, Content == TweakBoxListRowText,
      Trailing == EmptyView {
    /// 图标底块行，无右件。
    init(icon: String, title: String, subtitle: String = "",
         style: TweakBoxListRowStyle = .card, selected: Bool = false,
         indent: CGFloat = 0, verticalPadding: CGFloat = 10,
         titleFont: Font = TweakBoxTheme.titleFont,
         titleColor: Color = TweakBoxTheme.primaryText,
         subtitleFont: Font = TweakBoxTheme.secondaryFont,
         subtitleColor: Color = TweakBoxTheme.secondaryText,
         textSpacing: CGFloat = 2, titleLineLimit: Int? = nil,
         subtitleLineLimit: Int? = nil, subtitleSelectable: Bool = false) {
        self.init(icon: icon, title: title, subtitle: subtitle, style: style,
                  selected: selected, indent: indent,
                  verticalPadding: verticalPadding, titleFont: titleFont,
                  titleColor: titleColor, subtitleFont: subtitleFont,
                  subtitleColor: subtitleColor, textSpacing: textSpacing,
                  titleLineLimit: titleLineLimit,
                  subtitleLineLimit: subtitleLineLimit,
                  subtitleSelectable: subtitleSelectable,
                  trailing: { EmptyView() })
    }
}

public extension TweakBoxListRow
where Content == TweakBoxListRowText, Trailing == EmptyView {
    /// 标题副标题行，无右件。
    init(title: String, subtitle: String = "",
         style: TweakBoxListRowStyle = .card, selected: Bool = false,
         indent: CGFloat = 0, verticalPadding: CGFloat = 10,
         titleFont: Font = TweakBoxTheme.titleFont,
         titleColor: Color = TweakBoxTheme.primaryText,
         subtitleFont: Font = TweakBoxTheme.secondaryFont,
         subtitleColor: Color = TweakBoxTheme.secondaryText,
         textSpacing: CGFloat = 2, titleLineLimit: Int? = nil,
         subtitleLineLimit: Int? = nil, subtitleSelectable: Bool = false,
         @ViewBuilder leading: () -> Leading) {
        self.init(title: title, subtitle: subtitle, style: style,
                  selected: selected, indent: indent,
                  verticalPadding: verticalPadding, titleFont: titleFont,
                  titleColor: titleColor, subtitleFont: subtitleFont,
                  subtitleColor: subtitleColor, textSpacing: textSpacing,
                  titleLineLimit: titleLineLimit,
                  subtitleLineLimit: subtitleLineLimit,
                  subtitleSelectable: subtitleSelectable,
                  leading: leading, trailing: { EmptyView() })
    }
}

public extension TweakBoxListRow
where Leading == EmptyView, Content == TweakBoxListRowText, Trailing == EmptyView {
    /// 纯标题副标题行（构建汇总等无图标行）。
    init(title: String, subtitle: String = "",
         style: TweakBoxListRowStyle = .card, selected: Bool = false,
         indent: CGFloat = 0, verticalPadding: CGFloat = 10,
         titleFont: Font = TweakBoxTheme.titleFont,
         titleColor: Color = TweakBoxTheme.primaryText,
         subtitleFont: Font = TweakBoxTheme.secondaryFont,
         subtitleColor: Color = TweakBoxTheme.secondaryText,
         textSpacing: CGFloat = 2, titleLineLimit: Int? = nil,
         subtitleLineLimit: Int? = nil, subtitleSelectable: Bool = false) {
        self.init(title: title, subtitle: subtitle, style: style,
                  selected: selected, indent: indent,
                  verticalPadding: verticalPadding, titleFont: titleFont,
                  titleColor: titleColor, subtitleFont: subtitleFont,
                  subtitleColor: subtitleColor, textSpacing: textSpacing,
                  titleLineLimit: titleLineLimit,
                  subtitleLineLimit: subtitleLineLimit,
                  subtitleSelectable: subtitleSelectable,
                  leading: { EmptyView() }, trailing: { EmptyView() })
    }
}

private struct TweakBoxGlassCard: ViewModifier {
    let radius: CGFloat
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content
            .background {
                let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
                shape.fill(.ultraThinMaterial)
                    .overlay(shape.fill(TweakBoxTheme.cardTint(dark: scheme == .dark)))
                    .overlay(shape.strokeBorder(
                        TweakBoxTheme.glassStroke(dark: scheme == .dark), lineWidth: 0.8))
            }
    }
}

public extension TweakBoxTheme {
    /// 全局导航栏外观：覆盖 SwiftUI 页和 UIKit 托管页（存储空间、
    /// 编辑器），返回按钮和标题样式统一。毛玻璃模糊加
    /// 中性淡透色，无底部分隔线，深浅模式随系统材质自适应，全系统同效果。
    static func configureNavigationBarAppearance() {
        let appearance = UINavigationBarAppearance()
        appearance.configureWithDefaultBackground()
        appearance.backgroundEffect = UIBlurEffect(style: .systemUltraThinMaterial)
        // 暖米灰绿透色与悬浮底栏渐变同色系，毛玻璃模糊下呈现同一效果。
        appearance.backgroundColor = UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.35, green: 0.40, blue: 0.35, alpha: 0.28)
                : UIColor(red: 0.90, green: 0.90, blue: 0.84, alpha: 0.45)
        }
        appearance.shadowColor = .clear
        // 标题全 App 统一居中小字：与顶栏文字按钮（选择等）同一
        // 15pt 半粗、主文字色；按当前动态字体档位缩放，启动时生效。
        appearance.titleTextAttributes = [
            .foregroundColor: UIColor.label,
            .font: UIFontMetrics(forTextStyle: .headline)
                .scaledFont(for: .systemFont(ofSize: 15, weight: .semibold)),
        ]
        let bar = UINavigationBar.appearance()
        bar.standardAppearance = appearance
        bar.scrollEdgeAppearance = appearance
        bar.compactAppearance = appearance
        bar.compactScrollEdgeAppearance = appearance
        bar.tintColor = accentUIColor
        // 剩余 UIKit 控件统一：开关深轨白钮开、灰轨关，分段选中浅灰底，
        // 进度/滑杆炭黑，工具栏毛玻璃，覆盖 UIKit 托管页的系统工具栏，
        // 与自绘玻璃组件同一效果，全系统同效果。
        let toggle = UISwitch.appearance()
        toggle.onTintColor = switchOnUIColor
        toggle.thumbTintColor = .white
        toggle.tintColor = .secondarySystemFill
        let segmented = UISegmentedControl.appearance()
        segmented.backgroundColor = .secondarySystemFill
        segmented.selectedSegmentTintColor = UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(white: 0.30, alpha: 1)
                : UIColor(white: 0.88, alpha: 1)
        }
        segmented.setTitleTextAttributes([.foregroundColor: UIColor.label], for: .selected)
        segmented.setTitleTextAttributes([.foregroundColor: UIColor.secondaryLabel],
                                         for: .normal)
        UIProgressView.appearance().progressTintColor = accentUIColor
        UIProgressView.appearance().trackTintColor = cardTintUIColor
        let slider = UISlider.appearance()
        slider.minimumTrackTintColor = accentUIColor
        slider.maximumTrackTintColor = .secondarySystemFill
        slider.thumbTintColor = accentUIColor
        UITextField.appearance().tintColor = accentUIColor
        let toolbarAppearance = UIToolbarAppearance()
        toolbarAppearance.configureWithDefaultBackground()
        toolbarAppearance.backgroundEffect = UIBlurEffect(style: .systemUltraThinMaterial)
        toolbarAppearance.backgroundColor = cardTintUIColor
        toolbarAppearance.shadowColor = .clear
        let toolbar = UIToolbar.appearance()
        toolbar.isTranslucent = true
        toolbar.tintColor = accentUIColor
        toolbar.standardAppearance = toolbarAppearance
        toolbar.scrollEdgeAppearance = toolbarAppearance
        toolbar.compactAppearance = toolbarAppearance
        toolbar.compactScrollEdgeAppearance = toolbarAppearance
    }
}
