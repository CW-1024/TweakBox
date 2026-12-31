// TweakBox 主题与统一组件：液态玻璃、空状态、HUD、弹窗、本地化入口。
import SwiftUI

/// 全局浮层状态：自绘菜单 / 弹窗 / HUD 呈现或键盘弹起时隐藏悬浮底栏，
/// 避免底栏盖住菜单底部、浮在键盘上方。浮层出现/消失时计数增减，
/// 嵌套浮层（如菜单里再弹确认框）全部关闭后才恢复底栏。
public final class TweakBoxOverlayState: ObservableObject {
    @Published public private(set) var presentedCount = 0
    @Published public private(set) var keyboardVisible = false
    public var hidesTabBar: Bool { presentedCount > 0 || keyboardVisible }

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

    func begin() { presentedCount += 1 }
    func end() { presentedCount = max(0, presentedCount - 1) }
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

/// 浮层登记：出现时计数加一、消失时减一，底栏据此隐藏/恢复。
private struct TweakBoxOverlayTracker: ViewModifier {
    @EnvironmentObject private var overlay: TweakBoxOverlayState
    @State private var tracked = false

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard !tracked else { return }
                tracked = true
                overlay.begin()
            }
            .onDisappear {
                guard tracked else { return }
                tracked = false
                overlay.end()
            }
    }
}

/// 内容底部留白：给悬浮底栏预留高度，滚动内容不被底栏盖住；
/// 浮层/键盘期间底栏隐藏，留白同步收起，不留空白带。
private struct TweakBoxTabBarInset: ViewModifier {
    @EnvironmentObject private var overlay: TweakBoxOverlayState

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear.frame(height: overlay.hidesTabBar ? 0 : 76)
        }
    }
}

public extension View {
    func tweakBoxTrackOverlay() -> some View { modifier(TweakBoxOverlayTracker()) }
    func tweakBoxTabBarInset() -> some View { modifier(TweakBoxTabBarInset()) }
}

/// 本地化：中文原文作键，Localizable.xcstrings 提供英文，
/// 语言在设置里选择（默认跟随系统，也可手动切换中文 / English）。
public extension String {
    var tweakBoxLocalized: String { TweakBoxLocalizedString(self) }
    func tweakBoxFormat(_ args: CVarArg...) -> String {
        String(format: tweakBoxLocalized, arguments: args)
    }
}

/// 全局视觉令牌：蓝色强调色、中性灰底、大圆角卡片，深浅模式自适应。
public enum TweakBoxTheme {

    /// 过渡动画统一参数：菜单/底栏高亮用同一弹簧，弹窗/HUD/底栏显隐用同一淡入淡出。
    public static let glassSpring = Animation.spring(response: 0.34, dampingFraction: 0.88)
    public static let glassFade = Animation.easeInOut(duration: 0.2)

    /// 蓝色强调色（选中描边、开关、滑杆）。浅色 #007AFF，深色 #0A84FF。
    public static var accentUIColor: UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.04, green: 0.52, blue: 1.00, alpha: 1)
                : UIColor(red: 0.00, green: 0.48, blue: 1.00, alpha: 1)
        }
    }
    /// 图标单色：黑/深灰裸图标，深色模式自动反转。
    public static var iconColor: Color { Color(.label) }
    public static var accent: Color { Color(accentUIColor) }

    /// 栏体淡渐变透色：悬浮底栏的标志效果，导航栏、多选底栏共用同一份，
    /// 垫在毛玻璃材质下透出来，顶底两栏看起来是同一块玻璃。
    public static var glassBarGradient: LinearGradient {
        LinearGradient(
            colors: [Color.gray.opacity(0.14), Color.blue.opacity(0.10),
                     Color.blue.opacity(0.12)],
            startPoint: .leading, endPoint: .trailing)
    }

    /// 中性灰白页面底，深色模式用系统分组底。
    public static var pageBackground: Color {
        Color(UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? .systemGroupedBackground
                : UIColor(red: 0.96, green: 0.96, blue: 0.96, alpha: 1)
        })
    }

    public static var primaryText: Color { Color(.label) }
    public static var secondaryText: Color { Color(.secondaryLabel) }

    /// 标准卡片圆角；液态玻璃分组卡片大一号。
    public static let cardRadius: CGFloat = 22
    public static let glassRadius: CGFloat = 24
    /// 选择列表行大圆角（参考液态玻璃选择面板，行与行独立成卡）。
    public static let rowRadius: CGFloat = 20
    /// 小图标块圆角（设置行、文件行统一）。
    public static let iconRadius: CGFloat = 10
    /// 页面左右边距、卡片内边距、行内间距。
    public static let pageInset: CGFloat = 16
    public static let cardPadding: CGFloat = 12
    public static let rowSpacing: CGFloat = 12
    /// 图标块尺寸：设置行 / 文件行 / 项目行。
    public static let fileIconBox: CGFloat = 40
    public static let projectIconBox: CGFloat = 48
    /// iPad 上内容最大宽度，避免卡片拉满横屏。
    public static let contentMaxWidth: CGFloat = 760

    // 字号阶梯：16 / 15 / 13，说明文字 12 / 11。
    public static let titleFont: Font = .system(size: 16, weight: .semibold)
    public static let bodyFont: Font = .system(size: 15)
    public static let secondaryFont: Font = .system(size: 13)
    public static let captionFont: Font = .system(size: 12)
    public static let footnoteFont: Font = .system(size: 11)
    /// 编辑器等宽字体，日志小一号。
    public static let codeFont: Font = .system(size: 13, weight: .regular, design: .monospaced)
    public static let logFont: Font = .system(size: 12, weight: .regular, design: .monospaced)

    /// 文件类型图标单色：黑/深灰弱分层，整体中性灰和谐。
    public static func fileColor(for path: String) -> Color {
        let ext = (path as NSString).pathExtension.lowercased()
        switch ext {
        case "deb", "ipa", "tipa", "dylib", "zip", "tar", "gz", "tgz", "bz2", "tbz", "tbz2",
             "xz", "txz", "7z", "rar", "cab", "cpio", "pkg", "jar", "dmg", "xcarchive":
            return Color(.darkGray)
        case "png", "jpg", "jpeg", "gif", "heic", "heif", "webp", "bmp", "tiff", "tif", "svg",
             "mp3", "wav", "m4a", "aac", "flac", "aiff", "aif", "caf", "mp4", "mov", "m4v":
            return Color(.gray)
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

/// 页面背景：中性灰白底加淡灰、淡蓝渐变光晕，毛玻璃卡片透出底色。
/// 静态渐变，长列表滚动不增加绘制负担。
public struct TweakBoxGlassBackground: View {
    @Environment(\.colorScheme) private var scheme
    public init() {}
    public var body: some View {
        ZStack {
            TweakBoxTheme.pageBackground
            LinearGradient(
                colors: scheme == .dark
                    ? [Color.gray.opacity(0.10), Color.clear, Color.blue.opacity(0.08)]
                    : [Color.gray.opacity(0.12), Color.clear, Color.blue.opacity(0.10)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
            LinearGradient(
                colors: [Color.clear, Color.blue.opacity(scheme == .dark ? 0.06 : 0.08)],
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
    /// 根页面大标题加液态玻璃顶栏。
    func tweakBoxLargeTitle(_ title: String) -> some View {
        self.navigationTitle(title.tweakBoxLocalized)
            .navigationBarTitleDisplayMode(.large)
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
    /// 顶栏按钮玻璃胶囊圆底，和悬浮底栏同材质同投影。
    func tweakBoxGlassBarButton() -> some View {
        self.frame(width: 36, height: 36)
            .tweakBoxGlassCard(radius: 18)
            .shadow(color: .black.opacity(0.10), radius: 8, y: 3)
    }
    /// 顶栏文字按钮玻璃胶囊：取消/完成/保存/多选等全 App 同一样式，
    /// 不再是裸蓝色文字。确认类用蓝色字，删除类用红色字。
    func tweakBoxGlassBarTextButton(destructive: Bool = false,
                                    prominent: Bool = false) -> some View {
        modifier(TweakBoxGlassBarTextButton(destructive: destructive,
                                            prominent: prominent))
    }
    /// 子页统一页面样式：液态玻璃背景加毛玻璃顶栏，
    /// Form/List 隐藏系统滚动底色透出渐变。
    func tweakBoxPageStyle() -> some View {
        self.scrollContentBackground(.hidden)
            .background(TweakBoxGlassBackground())
            .tweakBoxGlassNavigationBar()
    }
    /// 多选底栏统一悬浮胶囊：和悬浮 Tab 栏同材质同边距，
    /// 叠在 Tab 栏上方不遮挡内容（走 safeAreaInset 调用）。
    func tweakBoxSelectionBar() -> some View {
        self.padding(.horizontal, TweakBoxTheme.pageInset)
            .padding(.vertical, 10)
            .tweakBoxGlassBarSurface(radius: 24)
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
    /// 液态玻璃选择行：每行独立大圆角毛玻璃卡，选中行底色加深。
    /// 全系统同一套 ultraThinMaterial 叠灰透色，无版本分支。
    func tweakBoxGlassRow(selected: Bool = false) -> some View {
        modifier(TweakBoxGlassRow(selected: selected))
    }
    /// Form/List 内的玻璃选择行：行卡加透明行底与行间距。
    func tweakBoxGlassListRow(selected: Bool = false) -> some View {
        tweakBoxGlassRow(selected: selected).tweakBoxListRow(vertical: 4)
    }
    /// 玻璃胶囊底：搜索栏、分段控件、进度条共用，全系统同效果。
    func tweakBoxGlassCapsule() -> some View {
        modifier(TweakBoxGlassCapsule())
    }
    /// 输入框玻璃底：毛玻璃加大圆角细描边，弹窗与表单共用。
    func tweakBoxGlassField() -> some View {
        self.listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background {
                let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
                shape.fill(.ultraThinMaterial)
                    .overlay(shape.fill(Color.primary.opacity(0.05)))
                    .overlay(shape.strokeBorder(Color.white.opacity(0.45), lineWidth: 0.8))
            }
    }
    /// 开关统一蓝色开启色，与液态玻璃行底色协调。
    func tweakBoxGlassToggle() -> some View { tint(TweakBoxTheme.accent) }
    /// 分段控件玻璃胶囊托底，选中段由系统材质呈现。
    func tweakBoxGlassSegmented() -> some View {
        self.padding(4).tweakBoxGlassCapsule()
    }
    /// 进度条统一蓝色，线性进度置于玻璃胶囊内。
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
                    .overlay(Capsule().fill(Color.primary.opacity(scheme == .dark ? 0.10 : 0.055)))
                    .overlay(Capsule().strokeBorder(
                        Color.white.opacity(scheme == .dark ? 0.16 : 0.50), lineWidth: 0.8))
            }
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
private struct TweakBoxGlassBarBackdrop: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: 0, bottomLeadingRadius: 24,
            bottomTrailingRadius: 24, topTrailingRadius: 0, style: .continuous)
        shape.fill(.ultraThinMaterial)
            .overlay(shape.fill(TweakBoxTheme.glassBarGradient))
            .overlay(shape.fill(Color.primary.opacity(0.045)))
            .overlay(shape.strokeBorder(
                Color.white.opacity(scheme == .dark ? 0.18 : 0.55), lineWidth: 0.8))
            .shadow(color: .black.opacity(scheme == .dark ? 0.35 : 0.14),
                    radius: 18, y: 6)
    }
}

/// 导航栏统一效果：隐藏系统顶栏背景，自绘垫底覆盖状态栏与导航栏
/// 区域（高度取内容顶部安全区，大标题展开/收起时随之变化），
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
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Color(.tertiaryLabel))
                }
                .accessibilityLabel("清除搜索".tweakBoxLocalized)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 40)
        .tweakBoxGlassCapsule()
    }
}

/// 液态玻璃选择行底：毛玻璃加灰透色，选中更深，细白描边。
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
                    .overlay(shape.fill(Color.primary.opacity(
                        selected ? (scheme == .dark ? 0.26 : 0.17)
                                 : (scheme == .dark ? 0.10 : 0.055))))
                    .overlay(shape.strokeBorder(
                        selected ? TweakBoxTheme.accent
                                 : Color.white.opacity(scheme == .dark ? 0.16 : 0.50),
                        lineWidth: selected ? 1.6 : 0.8))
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
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View {
        VStack(spacing: 0) { content }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
                shape.fill(.ultraThinMaterial)
                    .overlay(shape.fill(Color.primary.opacity(0.045)))
                    .overlay(shape.strokeBorder(Color.white.opacity(0.45), lineWidth: 0.8))
            }
    }
}

/// 组卡内分隔线：与行首图标对齐缩进。
public struct TweakBoxGlassDivider: View {
    public init() {}
    public var body: some View {
        Divider().padding(.leading, 46).padding(.vertical, 1)
    }
}

/// 横向选项瓷砖：图标在上、文字在下。单选（外观/语言/SDK 等）与
/// 多选（DEB 类型）共用同一套选中反馈：加深底色、蓝色描边、
/// 右上角蓝色对勾，选中标题加粗，不因只剩一项而变淡。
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
                    .foregroundStyle(selected ? TweakBoxTheme.primaryText.opacity(0.75)
                                              : TweakBoxTheme.secondaryText)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12).padding(.horizontal, 6)
        .background {
            let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
            shape.fill(Color.primary.opacity(selected ? (scheme == .dark ? 0.26 : 0.17)
                                                      : (scheme == .dark ? 0.08 : 0.045)))
                .overlay(shape.strokeBorder(
                    selected ? TweakBoxTheme.accent
                             : Color.primary.opacity(0.10),
                    lineWidth: selected ? 1.6 : 0.8))
        }
        .overlay(alignment: .topTrailing) {
            if selected {
                TweakBoxSelectionCheck(size: 20).padding(6)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// 选中标记：蓝色圆底白对勾。单选行、多选行、选项瓷砖、菜单共用，
/// 与选中描边、开关同一强调色，反馈强度一致。
public struct TweakBoxSelectionCheck: View {
    var size: CGFloat = 24
    public init(size: CGFloat = 24) { self.size = size }
    public var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: size * 0.5, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Circle().fill(TweakBoxTheme.accent))
    }
}

/// 分组小标题：灰色小字，左对齐，与选择面板分组一致。
public struct TweakBoxSectionTitle: View {
    let title: String
    public init(_ title: String) { self.title = title }
    public var body: some View {
        Text(title.tweakBoxLocalized)
            .font(TweakBoxTheme.secondaryFont)
            .foregroundStyle(TweakBoxTheme.secondaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 6)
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
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 30))
                .foregroundStyle(TweakBoxTheme.secondaryText.opacity(0.75))
            Text(title.tweakBoxLocalized)
                .font(TweakBoxTheme.bodyFont)
                .foregroundStyle(TweakBoxTheme.secondaryText)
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
        .tweakBoxGlassCard(radius: 24)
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
    @Environment(\.isEnabled) private var isEnabled
    func body(content: Content) -> some View {
        content
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(destructive ? Color.red
                             : prominent ? TweakBoxTheme.accent
                             : TweakBoxTheme.primaryText)
            .padding(.horizontal, 14)
            .frame(height: 36)
            .tweakBoxGlassCard(radius: 18)
            .shadow(color: .black.opacity(0.10), radius: 8, y: 3)
            .opacity(isEnabled ? 1 : 0.4)
    }
}

/// 玻璃操作行：导入/分享等列表入口统一玻璃行加单色图标加箭头。
public struct TweakBoxGlassActionRow: View {
    let title: String
    let icon: String
    let action: () -> Void
    public init(_ title: String, icon: String, action: @escaping () -> Void) {
        self.title = title; self.icon = icon; self.action = action
    }
    public var body: some View {
        Button(action: action) {
            HStack(spacing: TweakBoxTheme.rowSpacing) {
                TweakBoxIconBadge(icon)
                Text(title.tweakBoxLocalized)
                    .font(TweakBoxTheme.bodyFont)
                    .foregroundStyle(TweakBoxTheme.primaryText)
                Spacer()
                TweakBoxChevron()
            }
            .tweakBoxGlassRow()
        }
        .buttonStyle(.plain)
        .tweakBoxListRow(vertical: 4)
    }
}

/// 行首统一图标：裸图标无底框，与液态玻璃选择面板一致。
public struct TweakBoxIconBadge: View {
    let icon: String
    public init(_ icon: String) { self.icon = icon }
    public var body: some View {
        Image(systemName: icon)
            .font(.system(size: 18))
            .foregroundStyle(TweakBoxTheme.primaryText)
            .frame(width: 28)
    }
}

/// 文件/文件夹类型图标：统一单色玻璃底块加单色图标，
/// 文件页、文件夹选择、编辑器文件列表、构建结果共用，全系统同效果。
public struct TweakBoxGlassFileIcon: View {
    let icon: String
    let color: Color
    var size: CGFloat = TweakBoxTheme.fileIconBox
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
                let shape = RoundedRectangle(cornerRadius: size * 0.30, style: .continuous)
                shape.fill(.ultraThinMaterial)
                    .overlay(shape.fill(Color.primary.opacity(0.06)))
                    .overlay(shape.strokeBorder(Color.white.opacity(0.45), lineWidth: 0.8))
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

/// 设置类行：图标加标题副标题，设置页共用。
public struct TweakBoxSettingsRow: View {
    let icon: String
    let title: String
    let subtitle: String
    var chevron = false
    public init(icon: String, title: String, subtitle: String, chevron: Bool = false) {
        self.icon = icon; self.title = title; self.subtitle = subtitle; self.chevron = chevron
    }
    public var body: some View {
        HStack(spacing: TweakBoxTheme.rowSpacing) {
            TweakBoxIconBadge(icon)
            VStack(alignment: .leading, spacing: 2) {
                Text(title.tweakBoxLocalized)
                    .font(TweakBoxTheme.bodyFont.weight(.semibold))
                    .foregroundStyle(TweakBoxTheme.primaryText)
                Text(subtitle.tweakBoxLocalized)
                    .font(TweakBoxTheme.secondaryFont)
                    .foregroundStyle(TweakBoxTheme.secondaryText)
            }
            Spacer()
            if chevron { TweakBoxChevron() }
        }
        .padding(.horizontal, 6).padding(.vertical, 9)
        .contentShape(Rectangle())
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
                    .overlay(shape.fill(Color.primary.opacity(0.045)))
                    .overlay(shape.strokeBorder(
                        Color.white.opacity(scheme == .dark ? 0.18 : 0.55), lineWidth: 0.8))
            }
    }
}

public extension TweakBoxTheme {
    /// 全局导航栏外观：覆盖 SwiftUI 页和 UIKit 托管页（头文件导出、
    /// 存储空间、编辑器），返回按钮和标题样式统一。毛玻璃模糊加
    /// 中性淡透色，无底部分隔线，深浅模式随系统材质自适应，全系统同效果。
    static func configureNavigationBarAppearance() {
        let appearance = UINavigationBarAppearance()
        appearance.configureWithDefaultBackground()
        appearance.backgroundEffect = UIBlurEffect(style: .systemUltraThinMaterial)
        // 蓝灰透色与悬浮底栏渐变同色系，毛玻璃模糊下呈现同一效果。
        appearance.backgroundColor = UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.30, green: 0.40, blue: 0.55, alpha: 0.22)
                : UIColor(red: 0.80, green: 0.86, blue: 0.94, alpha: 0.42)
        }
        appearance.shadowColor = .clear
        // 标题字号全 App 统一：大标题（文件/项目/设置等根页）由系统
        // 34pt 改小一档为 28pt 粗体，子页小标题 17pt 半粗；
        // 按当前动态字体档位缩放，启动时生效。
        appearance.titleTextAttributes = [
            .foregroundColor: UIColor.label,
            .font: UIFontMetrics(forTextStyle: .headline)
                .scaledFont(for: .systemFont(ofSize: 17, weight: .semibold)),
        ]
        appearance.largeTitleTextAttributes = [
            .foregroundColor: UIColor.label,
            .font: UIFontMetrics(forTextStyle: .title1)
                .scaledFont(for: .systemFont(ofSize: 28, weight: .bold)),
        ]
        let bar = UINavigationBar.appearance()
        bar.standardAppearance = appearance
        bar.scrollEdgeAppearance = appearance
        bar.compactAppearance = appearance
        bar.compactScrollEdgeAppearance = appearance
        bar.tintColor = accentUIColor
        // 剩余 UIKit 控件统一：开关/分段/进度/滑杆蓝色，工具栏毛玻璃，
        // 覆盖 UIKit 托管页与键盘附件栏，全系统同效果。
        UISwitch.appearance().onTintColor = accentUIColor
        let segmented = UISegmentedControl.appearance()
        segmented.selectedSegmentTintColor = accentUIColor
        segmented.setTitleTextAttributes([.foregroundColor: UIColor.white], for: .selected)
        segmented.setTitleTextAttributes([.foregroundColor: UIColor.label], for: .normal)
        UIProgressView.appearance().progressTintColor = accentUIColor
        UIProgressView.appearance().trackTintColor = UIColor.secondarySystemFill
        UISlider.appearance().minimumTrackTintColor = accentUIColor
        UITextField.appearance().tintColor = accentUIColor
        let toolbar = UIToolbar.appearance()
        toolbar.isTranslucent = true
        toolbar.tintColor = accentUIColor
        toolbar.setBackgroundImage(UIImage(), forToolbarPosition: .any, barMetrics: .default)
        toolbar.setShadowImage(UIImage(), forToolbarPosition: .any)
    }
}

// MARK: - 长任务 HUD

/// 长任务状态：进行中（可选进度）/ 成功 / 失败，液态玻璃卡片统一呈现。
public struct TweakBoxTaskState: Equatable {
    public var title: String
    public var detail: String
    public var progress: Double?
    public var result: Bool?
    public init(title: String, detail: String = "", progress: Double? = nil, result: Bool? = nil) {
        self.title = title; self.detail = detail; self.progress = progress; self.result = result
    }
}

public struct TweakBoxTaskHUD: View {
    public let state: TweakBoxTaskState
    public var onDismiss: (() -> Void)?
    public init(state: TweakBoxTaskState, onDismiss: (() -> Void)? = nil) {
        self.state = state; self.onDismiss = onDismiss
    }
    /// 长任务出结果时轻震一次。
    private func notifyResult(_ result: Bool?) {
        guard result != nil else { return }
        TweakBoxHaptics.light()
    }
    public var body: some View {
        VStack(spacing: 12) {
            if let result = state.result {
                Image(systemName: result ? "checkmark" : "exclamationmark")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(result ? Color.primary : Color(.darkGray)))
            } else if let progress = state.progress {
                ProgressView(value: min(max(progress, 0), 1))
                    .progressViewStyle(.linear)
                    .frame(width: 180)
                    .tweakBoxGlassProgress()
            } else {
                ProgressView()
                    .controlSize(.large)
                    .tint(TweakBoxTheme.accent)
            }
            Text(state.title.tweakBoxLocalized)
                .font(TweakBoxTheme.titleFont)
                .foregroundStyle(TweakBoxTheme.primaryText)
                .multilineTextAlignment(.center)
            if !state.detail.isEmpty {
                Text(state.detail.tweakBoxLocalized)
                    .font(TweakBoxTheme.secondaryFont)
                    .foregroundStyle(TweakBoxTheme.secondaryText)
                    .multilineTextAlignment(.center)
            }
            if state.result == false, let onDismiss {
                Button("好", action: onDismiss)
                    .font(TweakBoxTheme.bodyFont.weight(.semibold))
                    .foregroundStyle(TweakBoxTheme.accent)
            }
        }
        .padding(20)
        .frame(maxWidth: 300)
        .tweakBoxGlassCard(radius: 26)
        .shadow(color: .black.opacity(0.16), radius: 24, y: 8)
        .onTapGesture { if state.result != nil { onDismiss?() } }
        .onAppear { notifyResult(state.result) }
        .onChange(of: state.result) { notifyResult($0) }
    }
}

public extension View {
    /// 长任务 HUD 居中浮层，带淡遮罩；state 为 nil 时不显示。
    func tweakBoxTaskOverlay(_ state: TweakBoxTaskState?, onDismiss: (() -> Void)? = nil) -> some View {
        overlay {
            if let state {
                ZStack {
                    Color.black.opacity(0.18).ignoresSafeArea()
                    TweakBoxTaskHUD(state: state, onDismiss: onDismiss)
                }
                .tweakBoxTrackOverlay()
                .transition(.opacity)
            }
        }
        .animation(TweakBoxTheme.glassFade, value: state)
    }
}

// MARK: - 统一弹窗

/// 全 App 统一液态玻璃卡片弹窗：重命名、删除确认、新建、错误提示共用，
/// 替代系统 alert 的不一致外观。深浅模式随材质自适应。
public struct TweakBoxDialogCard: View {
    let title: String
    var message: String = ""
    var text: Binding<String>?
    var placeholder: String = ""
    var confirmTitle: String
    var destructive = false
    var showCancel = true
    var secure = false
    let onCancel: () -> Void
    let onConfirm: () -> Void
    @FocusState private var focused: Bool

    public init(title: String, message: String = "", text: Binding<String>? = nil,
                placeholder: String = "", confirmTitle: String,
                destructive: Bool = false, showCancel: Bool = true, secure: Bool = false,
                onCancel: @escaping () -> Void, onConfirm: @escaping () -> Void) {
        self.title = title; self.message = message; self.text = text
        self.placeholder = placeholder; self.confirmTitle = confirmTitle
        self.destructive = destructive; self.showCancel = showCancel; self.secure = secure
        self.onCancel = onCancel; self.onConfirm = onConfirm
    }

    public var body: some View {
        VStack(spacing: 12) {
            Text(title.tweakBoxLocalized)
                .font(TweakBoxTheme.titleFont)
                .foregroundStyle(TweakBoxTheme.primaryText)
                .multilineTextAlignment(.center)
            if !message.isEmpty {
                Text(message.tweakBoxLocalized)
                    .font(TweakBoxTheme.secondaryFont)
                    .foregroundStyle(TweakBoxTheme.secondaryText)
                    .multilineTextAlignment(.center)
            }
            if let text {
                Group {
                    if secure {
                        SecureField(placeholder.tweakBoxLocalized, text: text)
                    } else {
                        TextField(placeholder.tweakBoxLocalized, text: text)
                    }
                }
                    .font(TweakBoxTheme.bodyFont)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit(confirm)
                    .frame(minHeight: 24)
                    .tweakBoxGlassField()
            }
            HStack(spacing: 12) {
                if showCancel {
                    Button("取消", action: onCancel)
                        .font(TweakBoxTheme.bodyFont.weight(.medium))
                        .foregroundStyle(TweakBoxTheme.primaryText)
                        .frame(maxWidth: .infinity).frame(height: 44)
                        .background(Color.primary.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                Button(confirmTitle.tweakBoxLocalized, action: confirm)
                    .font(TweakBoxTheme.bodyFont.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 44)
                    .background(destructive ? Color.red : TweakBoxTheme.accent)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
        .padding(20)
        .frame(maxWidth: 340)
        .tweakBoxGlassCard(radius: 26)
        .shadow(color: .black.opacity(0.18), radius: 28, y: 10)
        .padding(.horizontal, 28)
        .onAppear { if text != nil { focused = true } }
    }

    /// 确认时标准轻反馈。
    private func confirm() {
        TweakBoxHaptics.light()
        onConfirm()
    }
}

public extension View {
    /// 弹窗统一浮层：淡遮罩加卡片，dismissOnTap 时点遮罩关闭。
    private func tweakBoxDialogOverlay<Content: View>(
        isPresented: Binding<Bool>, dismissOnTap: Bool,
        @ViewBuilder content: @escaping () -> Content) -> some View {
        overlay {
            if isPresented.wrappedValue {
                ZStack {
                    Color.black.opacity(0.22).ignoresSafeArea()
                        .onTapGesture {
                            if dismissOnTap { isPresented.wrappedValue = false }
                        }
                    content()
                }
                .tweakBoxTrackOverlay()
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .animation(TweakBoxTheme.glassFade, value: isPresented.wrappedValue)
    }

    /// 输入弹窗（重命名、新建文件夹/空文件）。
    func tweakBoxTextDialog(title: String, placeholder: String, text: Binding<String>,
                         confirmTitle: String, isPresented: Binding<Bool>, secure: Bool = false,
                         onConfirm: @escaping () -> Void) -> some View {
        tweakBoxDialogOverlay(isPresented: isPresented, dismissOnTap: true) {
            TweakBoxDialogCard(title: title, text: text, placeholder: placeholder,
                            confirmTitle: confirmTitle, secure: secure,
                            onCancel: { isPresented.wrappedValue = false },
                            onConfirm: { onConfirm(); isPresented.wrappedValue = false })
        }
    }

    /// 确认弹窗（删除等，destructive 时确认按钮红色）。
    func tweakBoxConfirmDialog(title: String, message: String = "", confirmTitle: String,
                            destructive: Bool = false, isPresented: Binding<Bool>,
                            onCancel: (() -> Void)? = nil,
                            onConfirm: @escaping () -> Void) -> some View {
        tweakBoxDialogOverlay(isPresented: isPresented, dismissOnTap: false) {
            TweakBoxDialogCard(title: title, message: message,
                            confirmTitle: confirmTitle, destructive: destructive,
                            onCancel: { onCancel?(); isPresented.wrappedValue = false },
                            onConfirm: { onConfirm(); isPresented.wrappedValue = false })
        }
    }

    /// 提示弹窗（错误/结果，单按钮）。
    func tweakBoxMessageDialog(title: String, message: String,
                            isPresented: Binding<Bool>) -> some View {
        tweakBoxDialogOverlay(isPresented: isPresented, dismissOnTap: true) {
            TweakBoxDialogCard(title: title, message: message, confirmTitle: "好",
                            showCancel: false,
                            onCancel: { isPresented.wrappedValue = false },
                            onConfirm: { isPresented.wrappedValue = false })
        }
    }

    /// 提示弹窗：message 非空时显示，关闭时清空。
    func tweakBoxMessageDialog(title: String, message: Binding<String?>) -> some View {
        tweakBoxMessageDialog(title: title, message: message.wrappedValue ?? "",
                              isPresented: Binding(
                                get: { message.wrappedValue != nil },
                                set: { if !$0 { message.wrappedValue = nil } }))
    }
}

// MARK: - 自绘液态玻璃菜单（长按 / 工具栏共用，不用系统 Menu 外观）

/// 自绘菜单一项：图标加文字，危险操作红色，可带分隔线与选中对勾。
public struct TweakBoxGlassMenuItem: Identifiable {
    public let id = UUID()
    public let title: String
    public let icon: String
    public var destructive = false
    public var disabled = false
    public var selected = false
    public var separatorBefore = false
    public let action: () -> Void
    public init(_ title: String, icon: String, destructive: Bool = false,
                disabled: Bool = false, selected: Bool = false,
                separatorBefore: Bool = false, action: @escaping () -> Void) {
        self.title = title; self.icon = icon; self.destructive = destructive
        self.disabled = disabled; self.selected = selected
        self.separatorBefore = separatorBefore; self.action = action
    }
}

/// 自绘菜单卡：大圆角毛玻璃、图标文字行、分隔线，全系统同效果。
/// 长列表在卡内滚动，点行先关菜单再执行动作。
public struct TweakBoxGlassMenuCard: View {
    let title: String
    var subtitle: String = ""
    let items: [TweakBoxGlassMenuItem]
    let onDismiss: () -> Void
    @Environment(\.colorScheme) private var scheme
    public init(title: String, subtitle: String = "",
                items: [TweakBoxGlassMenuItem], onDismiss: @escaping () -> Void) {
        self.title = title; self.subtitle = subtitle
        self.items = items; self.onDismiss = onDismiss
    }
    public var body: some View {
        VStack(spacing: 0) {
            Capsule().fill(Color.primary.opacity(0.22))
                .frame(width: 40, height: 5)
                .padding(.top, 10).padding(.bottom, 6)
            if !title.isEmpty {
                VStack(spacing: 2) {
                    Text(title.tweakBoxLocalized)
                        .font(TweakBoxTheme.titleFont)
                        .foregroundStyle(TweakBoxTheme.primaryText)
                        .lineLimit(1)
                    if !subtitle.isEmpty {
                        Text(subtitle.tweakBoxLocalized)
                            .font(TweakBoxTheme.secondaryFont)
                            .foregroundStyle(TweakBoxTheme.secondaryText)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 18).padding(.vertical, 6)
            }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(items) { item in
                        if item.separatorBefore {
                            Divider().padding(.leading, 50).padding(.vertical, 3)
                        }
                        Button {
                            TweakBoxHaptics.selection()
                            onDismiss()
                            DispatchQueue.main.async { item.action() }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: item.icon)
                                    .font(.system(size: 17))
                                    .frame(width: 26)
                                Text(item.title.tweakBoxLocalized)
                                    .font(TweakBoxTheme.bodyFont)
                                    .lineLimit(1)
                                Spacer()
                                if item.selected { TweakBoxSelectionCheck() }
                            }
                            .foregroundStyle(item.destructive ? Color.red
                                             : TweakBoxTheme.primaryText)
                            .padding(.horizontal, 18)
                            .frame(height: 48)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(TweakBoxGlassMenuRowStyle())
                        .disabled(item.disabled)
                        .opacity(item.disabled ? 0.38 : 1)
                    }
                }
                .padding(.vertical, 6)
            }
            .frame(maxHeight: 400)
        }
        .frame(maxWidth: 430)
        .background {
            let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
            shape.fill(.ultraThinMaterial)
                .overlay(shape.fill(Color.primary.opacity(scheme == .dark ? 0.12 : 0.06)))
                .overlay(shape.strokeBorder(
                    Color.white.opacity(scheme == .dark ? 0.18 : 0.55), lineWidth: 0.8))
        }
        .shadow(color: .black.opacity(0.20), radius: 28, y: 12)
        .padding(.horizontal, 14)
    }
}

/// 菜单行按压态：灰透色圆角底，自绘反馈。
private struct TweakBoxGlassMenuRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.12 : 0))
                    .padding(.horizontal, 8))
    }
}

public extension View {
    /// 自绘玻璃菜单浮层：淡遮罩点外关闭，卡片贴底弹出，
    /// 与弹窗、通知 HUD 同一套毛玻璃风格，全系统同效果。
    func tweakBoxGlassMenu(isPresented: Binding<Bool>, title: String,
                           subtitle: String = "",
                           items: [TweakBoxGlassMenuItem]) -> some View {
        overlay {
            if isPresented.wrappedValue {
                ZStack(alignment: .bottom) {
                    Color.black.opacity(0.24).ignoresSafeArea()
                        .onTapGesture { isPresented.wrappedValue = false }
                    TweakBoxGlassMenuCard(title: title, subtitle: subtitle, items: items) {
                        isPresented.wrappedValue = false
                    }
                    .padding(.bottom, 18)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                .tweakBoxTrackOverlay()
                .ignoresSafeArea(.container, edges: .bottom)
            }
        }
        .animation(TweakBoxTheme.glassSpring, value: isPresented.wrappedValue)
    }

    /// 自绘长按触发：与点按/导航并行识别，长按震动后弹出自绘菜单，
    /// 不用系统 contextMenu 外观。enabled 为 false 时不触发。
    /// 触发时登记抑制标记，行点按处理先 consume() 检查，
    /// 避免长按松手时点按同时生效（误开文件/误导航）。
    func tweakBoxLongPress(enabled: Bool = true,
                           action: @escaping () -> Void) -> some View {
        simultaneousGesture(
            LongPressGesture(minimumDuration: 0.45)
                .onEnded { _ in
                    guard enabled else { return }
                    TweakBoxLongPressSuppressor.begin()
                    TweakBoxHaptics.light()
                    action()
                })
    }

    /// 自绘全屏玻璃容器：阅览/编辑页不用系统 sheet 卡片外观，
    /// 全屏呈现加液态玻璃背景，内容自带玻璃顶栏，全系统同效果。
    func tweakBoxGlassFullScreen() -> some View {
        background(TweakBoxGlassBackground())
    }
}

/// 自绘阅览/编辑顶栏：玻璃胶囊关闭按钮加标题加可选右侧按钮，
/// 替代系统导航栏外观，全系统同效果。
public struct TweakBoxGlassChromeBar: View {
    let title: String
    var subtitle: String = ""
    let onClose: () -> Void
    var trailingIcon: String?
    var onTrailing: (() -> Void)?
    public init(title: String, subtitle: String = "", onClose: @escaping () -> Void,
                trailingIcon: String? = nil, onTrailing: (() -> Void)? = nil) {
        self.title = title; self.subtitle = subtitle; self.onClose = onClose
        self.trailingIcon = trailingIcon; self.onTrailing = onTrailing
    }
    public var body: some View {
        HStack(spacing: 12) {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .tweakBoxGlassBarButton()
            }
            .accessibilityLabel("关闭".tweakBoxLocalized)
            VStack(alignment: .leading, spacing: 1) {
                Text(title.tweakBoxLocalized)
                    .font(TweakBoxTheme.titleFont)
                    .foregroundStyle(TweakBoxTheme.primaryText)
                    .lineLimit(1)
                if !subtitle.isEmpty {
                    Text(subtitle.tweakBoxLocalized)
                        .font(TweakBoxTheme.captionFont)
                        .foregroundStyle(TweakBoxTheme.secondaryText)
                        .lineLimit(1)
                }
            }
            Spacer()
            if let trailingIcon, let onTrailing {
                Button(action: onTrailing) {
                    Image(systemName: trailingIcon)
                        .font(.system(size: 16, weight: .semibold))
                        .tweakBoxGlassBarButton()
                }
            }
        }
        .padding(.horizontal, TweakBoxTheme.pageInset)
        .padding(.vertical, 8)
        // 与导航栏、悬浮底栏同一套渐变玻璃垫底。
        .background { TweakBoxGlassBarBackdrop() }
    }
}

/// 长按后点按抑制：长按菜单弹出后，松手触发的点按应被吞掉一次。
/// 行点按处理在动作前调用 consume()，返回 true 时直接返回；
/// 标记只吞一次且短时过期，不影响之后正常点按。
/// 菜单打开期间的点按另由各页按菜单状态拦截（长按久持松手也覆盖）。
public enum TweakBoxLongPressSuppressor {
    private static var suppressUntil: Date = .distantPast

    public static func begin() {
        suppressUntil = Date().addingTimeInterval(0.8)
    }

    public static func consume() -> Bool {
        guard Date() < suppressUntil else { return false }
        suppressUntil = .distantPast
        return true
    }
}

// MARK: - 自绘左滑操作

extension Notification.Name {
    /// 某行左滑展开：其他已展开的行收到后自动收起，全列表只开一行。
    static let tweakBoxSwipeOpened = Notification.Name("TweakBoxSwipeOpened")
}

/// 左滑一项：图标加文字玻璃块，与长按菜单同一语义色：
/// 普通操作单色、主要操作蓝色、危险操作红色，不用系统方块色块。
public struct TweakBoxSwipeAction: Identifiable {
    public enum Kind { case normal, prominent, destructive }
    public let id = UUID()
    public let title: String
    public let icon: String
    public var kind: Kind = .normal
    public let action: () -> Void
    public init(_ title: String, icon: String, kind: Kind = .normal,
                action: @escaping () -> Void) {
        self.title = title; self.icon = icon; self.kind = kind; self.action = action
    }
}

public extension View {
    /// 自绘左滑：行卡左移露出圆角玻璃操作块，替代系统 swipeActions
    /// 的全高方块色块（与玻璃行卡圆角、边距、语义色都不搭，
    /// 且根 tint 会把删除的红色盖成蓝色）。id 区分行，展开一行收起其他行；
    /// enabled 为 false（多选/选择模式）时不响应并收起。
    func tweakBoxSwipeActions(id: String, enabled: Bool = true,
                              actions: [TweakBoxSwipeAction]) -> some View {
        modifier(TweakBoxSwipeActions(id: id, enabled: enabled, actions: actions))
    }
}

private struct TweakBoxSwipeActions: ViewModifier {
    let id: String
    let enabled: Bool
    let actions: [TweakBoxSwipeAction]
    @State private var offset: CGFloat = 0
    @State private var dragBase: CGFloat?
    @State private var horizontal: Bool?
    @Environment(\.colorScheme) private var scheme

    private static let tileSize: CGFloat = 60
    private static let tileSpacing: CGFloat = 8
    private var totalWidth: CGFloat {
        CGFloat(actions.count) * Self.tileSize
            + CGFloat(max(actions.count - 1, 0)) * Self.tileSpacing
    }

    func body(content: Content) -> some View {
        ZStack(alignment: .trailing) {
            if offset < -1 {
                HStack(spacing: Self.tileSpacing) {
                    ForEach(actions) { tile($0) }
                }
                .opacity(min(1, -offset / 48))
            }
            content
                // 展开后点行卡先收起，不误开文件/项目。
                .overlay {
                    if offset <= -totalWidth + 2 {
                        Color.clear.contentShape(Rectangle())
                            .onTapGesture { close() }
                    }
                }
                .offset(x: offset)
        }
        .simultaneousGesture(drag)
        .onReceive(NotificationCenter.default.publisher(for: .tweakBoxSwipeOpened)) { note in
            if (note.object as? String) != id { close() }
        }
        .onChange(of: enabled) { if !$0 { close() } }
        .onDisappear { offset = 0; dragBase = nil; horizontal = nil }
        // VoiceOver 自定义操作：左滑块手势不可达时仍可触发同一批操作。
        .accessibilityActions {
            if enabled {
                ForEach(actions) { action in
                    Button(action.title.tweakBoxLocalized) { action.action() }
                }
            }
        }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 14)
            .onChanged { value in
                guard enabled, !actions.isEmpty else { return }
                if dragBase == nil {
                    // 首个位移定方向：竖向是列表滚动，不抢手势；
                    // 在已展开行上竖滑滚动时顺手收起。
                    horizontal = abs(value.translation.width) >= abs(value.translation.height)
                    dragBase = offset
                    if horizontal == false { close() }
                }
                guard horizontal == true, let base = dragBase else { return }
                let proposed = base + value.translation.width
                // 右滑不露底；左滑过头橡皮筋回弹。
                offset = proposed > 0 ? 0
                    : proposed < -totalWidth
                        ? -totalWidth + (proposed + totalWidth) * 0.22
                        : proposed
            }
            .onEnded { value in
                defer { dragBase = nil; horizontal = nil }
                guard enabled, horizontal == true else { return }
                let shouldOpen = offset < -totalWidth * 0.45
                    || value.predictedEndTranslation.width < -totalWidth * 0.8
                let target: CGFloat = shouldOpen ? -totalWidth : 0
                if target != 0, offset > -totalWidth + 2 {
                    TweakBoxHaptics.selection()
                }
                withAnimation(TweakBoxTheme.glassSpring) { offset = target }
                if target != 0 {
                    NotificationCenter.default.post(name: .tweakBoxSwipeOpened, object: id)
                }
            }
    }

    private func close() {
        guard offset != 0 else { return }
        withAnimation(TweakBoxTheme.glassSpring) { offset = 0 }
    }

    private func tile(_ action: TweakBoxSwipeAction) -> some View {
        let color: Color = switch action.kind {
        case .normal: TweakBoxTheme.primaryText
        case .prominent: TweakBoxTheme.accent
        case .destructive: Color.red
        }
        return Button {
            TweakBoxHaptics.selection()
            close()
            DispatchQueue.main.async { action.action() }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: action.icon)
                    .font(.system(size: 18))
                Text(action.title.tweakBoxLocalized)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(color)
            .frame(width: Self.tileSize, height: Self.tileSize)
            .background {
                let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
                shape.fill(.ultraThinMaterial)
                    .overlay(shape.fill(action.kind == .normal
                        ? Color.primary.opacity(scheme == .dark ? 0.12 : 0.06)
                        : color.opacity(scheme == .dark ? 0.24 : 0.14)))
                    .overlay(shape.strokeBorder(
                        Color.white.opacity(scheme == .dark ? 0.18 : 0.55), lineWidth: 0.8))
            }
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
