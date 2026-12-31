// TweakBox 主题与统一组件：液态玻璃、空状态、HUD、弹窗、本地化入口。
import SwiftUI

/// 本地化：中文原文作键，Localizable.xcstrings 提供英文，
/// 语言在设置里手动切换（默认中文），不跟随系统。
public extension String {
    var tweakBoxLocalized: String { TweakBoxLocalizedString(self) }
    func tweakBoxFormat(_ args: CVarArg...) -> String {
        String(format: tweakBoxLocalized, arguments: args)
    }
}

/// 全局视觉令牌：深绿强调色、米白底、大圆角卡片，深浅模式自适应。
public enum TweakBoxTheme {

    /// 深绿强调色。浅色 #175C4C，深色 #5FB8A2。
    public static var accentUIColor: UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.37, green: 0.72, blue: 0.64, alpha: 1)
                : UIColor(red: 0.09, green: 0.36, blue: 0.30, alpha: 1)
        }
    }
    public static var accent: Color { Color(accentUIColor) }

    /// 白底卡片面，深色模式用次级分组底。
    public static var cardBackground: Color {
        Color(UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? .secondarySystemGroupedBackground : .white
        })
    }
    /// 米白页面底，深色模式用系统分组底。
    public static var pageBackground: Color {
        Color(UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? .systemGroupedBackground
                : UIColor(red: 0.95, green: 0.94, blue: 0.92, alpha: 1)
        })
    }

    public static var primaryText: Color { Color(.label) }
    public static var secondaryText: Color { Color(.secondaryLabel) }

    /// 标准卡片圆角；液态玻璃分组卡片大一号。
    public static let cardRadius: CGFloat = 22
    public static let glassRadius: CGFloat = 28
    /// 选择列表行大圆角（参考液态玻璃选择面板，行与行独立成卡）。
    public static let rowRadius: CGFloat = 24
    /// 小图标块圆角（设置行、文件行统一）。
    public static let iconRadius: CGFloat = 11
    /// 页面左右边距、卡片内边距、行内间距。
    public static let pageInset: CGFloat = 16
    public static let cardPadding: CGFloat = 16
    public static let rowSpacing: CGFloat = 14
    /// 图标块尺寸：设置行 / 文件行 / 项目行。
    public static let iconBox: CGFloat = 38
    public static let fileIconBox: CGFloat = 46
    public static let projectIconBox: CGFloat = 58
    /// iPad 上内容最大宽度，避免卡片拉满横屏。
    public static let contentMaxWidth: CGFloat = 760

    // 字号阶梯：17 / 15 / 13，说明文字 12 / 11。
    public static let titleFont: Font = .system(size: 17, weight: .semibold)
    public static let bodyFont: Font = .system(size: 15)
    public static let secondaryFont: Font = .system(size: 13)
    public static let captionFont: Font = .system(size: 12)
    public static let footnoteFont: Font = .system(size: 11)
    /// 编辑器等宽字体，日志小一号。
    public static let codeFont: Font = .system(size: 13, weight: .regular, design: .monospaced)
    public static let logFont: Font = .system(size: 12, weight: .regular, design: .monospaced)

    /// 文件行按扩展名分色。
    public static func fileColor(for path: String) -> Color {
        let ext = (path as NSString).pathExtension.lowercased()
        let name = (path as NSString).lastPathComponent
        switch ext {
        case "m", "mm": return .blue
        case "h", "hpp": return .teal
        case "xm", "x": return .purple
        case "c", "cpp", "cc": return .indigo
        case "json", "plist", "xml": return .orange
        default:
            if name == "control" || name == "Makefile" { return .green }
            return .primary
        }
    }

    /// 文件行按扩展名选 SF Symbol。
    public static func fileSymbol(for path: String) -> String {
        let ext = (path as NSString).pathExtension.lowercased()
        switch ext {
        case "m", "mm", "c", "cpp", "xm", "h", "hpp": return "chevron.left.forwardslash.chevron.right"
        case "json", "plist", "xml": return "slider.horizontal.3"
        default: return "doc.text"
        }
    }
}

// MARK: - 液态玻璃

/// 页面背景：灰白底加淡粉、淡绿渐变光晕，毛玻璃卡片透出底色。
/// 静态渐变，长列表滚动不增加绘制负担。
public struct TweakBoxGlassBackground: View {
    @Environment(\.colorScheme) private var scheme
    public init() {}
    public var body: some View {
        ZStack {
            TweakBoxTheme.pageBackground
            LinearGradient(
                colors: scheme == .dark
                    ? [Color.pink.opacity(0.10), Color.clear, Color.green.opacity(0.10)]
                    : [Color.pink.opacity(0.14), Color.clear, Color.green.opacity(0.14)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
            LinearGradient(
                colors: [Color.clear, Color.blue.opacity(scheme == .dark ? 0.06 : 0.08)],
                startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
    }
}

public extension View {
    /// 毛玻璃卡片：iOS 26 用 glassEffect 真液态玻璃，
    /// 旧系统用 ultraThinMaterial 加细白描边兜底。
    func tweakBoxGlassCard(radius: CGFloat = TweakBoxTheme.glassRadius) -> some View {
        modifier(TweakBoxGlassCard(radius: radius))
    }
    /// 根页面大标题加液态玻璃顶栏。
    func tweakBoxLargeTitle(_ title: String) -> some View {
        self.navigationTitle(title.tweakBoxLocalized)
            .navigationBarTitleDisplayMode(.large)
            .tweakBoxGlassNavigationBar()
    }
    /// 顶栏和底栏同风格：毛玻璃材质常驻显示，淡透色加细分隔线。
    /// iOS 26 系统导航栏本身即液态玻璃，材质层与之叠合；
    /// 旧系统 ultraThinMaterial 兜底。系统材质滚动性能可接受。
    func tweakBoxGlassNavigationBar() -> some View {
        self.toolbarBackground(.ultraThinMaterial, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
    }
    /// 顶栏按钮玻璃胶囊圆底，和悬浮底栏同材质。
    func tweakBoxGlassBarButton() -> some View {
        self.frame(width: 36, height: 36)
            .tweakBoxGlassCard(radius: 18)
    }
    /// 子页统一页面样式：液态玻璃背景加毛玻璃顶栏，
    /// Form/List 隐藏系统滚动底色透出渐变。
    func tweakBoxPageStyle() -> some View {
        self.scrollContentBackground(.hidden)
            .background(TweakBoxGlassBackground())
            .tweakBoxGlassNavigationBar()
    }
    /// 弹窗/预览容器统一玻璃底：毛玻璃背景加大圆角，
    /// 旧系统（16.4 以下）保持系统 sheet 外观，内容仍是玻璃卡。
    @ViewBuilder
    func tweakBoxGlassSheet() -> some View {
        if #available(iOS 16.4, *) {
            self.presentationBackground(.ultraThinMaterial)
                .presentationCornerRadius(28)
        } else {
            self
        }
    }
    /// 多选底栏统一悬浮胶囊：和悬浮 Tab 栏同材质同边距，
    /// 叠在 Tab 栏上方不遮挡内容（走 safeAreaInset 调用）。
    func tweakBoxSelectionBar() -> some View {
        self.padding(.horizontal, TweakBoxTheme.pageInset)
            .padding(.vertical, 12)
            .tweakBoxGlassCard(radius: 26)
            .shadow(color: .black.opacity(0.14), radius: 16, y: 5)
            .padding(.horizontal, 18)
            .padding(.bottom, 8)
    }
    /// 列表行统一样式：透明底、无分隔线，insets 为 nil 时保留系统边距。
    @ViewBuilder
    func tweakBoxListRow(insets: EdgeInsets? = EdgeInsets()) -> some View {
        let row = listRowBackground(Color.clear).listRowSeparator(.hidden)
        if let insets { row.listRowInsets(insets) } else { row }
    }
    /// 液态玻璃选择行：每行独立大圆角毛玻璃卡，选中行底色加深。
    /// 旧系统 ultraThinMaterial 叠灰透色实现同外观，不依赖 iOS 26。
    func tweakBoxGlassRow(selected: Bool = false) -> some View {
        modifier(TweakBoxGlassRow(selected: selected))
    }
    /// Form/List 内的玻璃选择行：行卡加透明行底与行间距。
    func tweakBoxGlassListRow(selected: Bool = false) -> some View {
        tweakBoxGlassRow(selected: selected)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 5, leading: TweakBoxTheme.pageInset,
                                      bottom: 5, trailing: TweakBoxTheme.pageInset))
    }
}

/// 液态玻璃选择行底：毛玻璃加灰透色，选中更深，细白描边。
private struct TweakBoxGlassRow: ViewModifier {
    let selected: Bool
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                let shape = RoundedRectangle(cornerRadius: TweakBoxTheme.rowRadius,
                                             style: .continuous)
                shape.fill(.ultraThinMaterial)
                    .overlay(shape.fill(Color.primary.opacity(
                        selected ? (scheme == .dark ? 0.22 : 0.13)
                                 : (scheme == .dark ? 0.10 : 0.055))))
                    .overlay(shape.strokeBorder(
                        Color.white.opacity(scheme == .dark ? 0.16 : 0.50), lineWidth: 0.8))
            }
            .contentShape(RoundedRectangle(cornerRadius: TweakBoxTheme.rowRadius,
                                           style: .continuous))
    }
}

/// 选中标记：深色圆底白对勾（深色模式反转），与参考图一致。
public struct TweakBoxSelectionCheck: View {
    public init() {}
    public var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(Color(UIColor.systemBackground))
            .frame(width: 26, height: 26)
            .background(Circle().fill(Color.primary))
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
                .font(.system(size: 34))
                .foregroundStyle(TweakBoxTheme.accent.opacity(0.55))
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
        .padding(.vertical, 36)
        .padding(.horizontal, TweakBoxTheme.pageInset)
    }
}

/// 行首统一图标：裸图标无底框，与液态玻璃选择面板一致。
public struct TweakBoxIconBadge: View {
    let icon: String
    public init(_ icon: String) { self.icon = icon }
    public var body: some View {
        Image(systemName: icon)
            .font(.system(size: 20))
            .foregroundStyle(TweakBoxTheme.primaryText)
            .frame(width: 30)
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

private struct TweakBoxGlassCard: ViewModifier {
    let radius: CGFloat
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        } else {
            content
                .background(.ultraThinMaterial,
                            in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(Color.white.opacity(scheme == .dark ? 0.18 : 0.55),
                                      lineWidth: 0.8))
        }
    }
}

public extension TweakBoxTheme {
    /// 全局导航栏外观：覆盖 SwiftUI 页和 UIKit 托管页（头文件导出、
    /// 存储空间、编辑器），返回按钮和标题样式统一。毛玻璃模糊加
    /// 中性淡透色，底部细分隔线，深浅模式随系统材质自适应，旧系统同效果。
    static func configureNavigationBarAppearance() {
        let appearance = UINavigationBarAppearance()
        appearance.configureWithDefaultBackground()
        appearance.backgroundEffect = UIBlurEffect(style: .systemUltraThinMaterial)
        appearance.backgroundColor = UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor.white.withAlphaComponent(0.08)
                : UIColor.white.withAlphaComponent(0.35)
        }
        appearance.shadowColor = UIColor.separator.withAlphaComponent(0.35)
        appearance.titleTextAttributes = [.foregroundColor: UIColor.label]
        appearance.largeTitleTextAttributes = [.foregroundColor: UIColor.label]
        let bar = UINavigationBar.appearance()
        bar.standardAppearance = appearance
        bar.scrollEdgeAppearance = appearance
        bar.compactAppearance = appearance
        bar.tintColor = accentUIColor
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
    public var body: some View {
        VStack(spacing: 12) {
            if let result = state.result {
                Image(systemName: result ? "checkmark" : "exclamationmark")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(result ? Color.primary : Color.orange))
            } else if let progress = state.progress {
                ProgressView(value: min(max(progress, 0), 1))
                    .progressViewStyle(.linear)
                    .tint(TweakBoxTheme.accent)
                    .frame(width: 180)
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
        .padding(24)
        .frame(maxWidth: 300)
        .tweakBoxGlassCard()
        .shadow(color: .black.opacity(0.16), radius: 24, y: 8)
        .onTapGesture { if state.result != nil { onDismiss?() } }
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
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: state)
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
        VStack(spacing: 14) {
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
                    .onSubmit(onConfirm)
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                    .background(Color.primary.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.8))
            }
            HStack(spacing: 12) {
                if showCancel {
                    Button("取消", action: onCancel)
                        .font(TweakBoxTheme.bodyFont.weight(.medium))
                        .foregroundStyle(TweakBoxTheme.primaryText)
                        .frame(maxWidth: .infinity).frame(height: 46)
                        .background(Color.primary.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                Button(confirmTitle.tweakBoxLocalized, action: onConfirm)
                    .font(TweakBoxTheme.bodyFont.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 46)
                    .background(destructive ? Color.red : TweakBoxTheme.accent)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
        }
        .padding(22)
        .frame(maxWidth: 340)
        .tweakBoxGlassCard()
        .shadow(color: .black.opacity(0.18), radius: 28, y: 10)
        .padding(.horizontal, 28)
        .onAppear { if text != nil { focused = true } }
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
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: isPresented.wrappedValue)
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
                            onConfirm: @escaping () -> Void) -> some View {
        tweakBoxDialogOverlay(isPresented: isPresented, dismissOnTap: false) {
            TweakBoxDialogCard(title: title, message: message,
                            confirmTitle: confirmTitle, destructive: destructive,
                            onCancel: { isPresented.wrappedValue = false },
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
