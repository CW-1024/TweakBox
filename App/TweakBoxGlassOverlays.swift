// TweakBox 玻璃浮层：长任务 HUD、统一弹窗、长按菜单与左滑操作。
import SwiftUI

// MARK: - 限高滚动区

/// 内容按实际高度显示，超过上限才在限高内滚动。
/// ScrollView 本身没有固有高度，只加 maxHeight 时会撑满
/// 上限，短消息、少项菜单上下留一大片空白；先量内容
/// 实际高度，滚动区高度取实际值与上限的较小者，卡片
/// 因此与重命名等紧凑弹窗同高，长内容仍限高滚动。
private struct TweakBoxCappedScroll<Content: View>: View {
    let maxHeight: CGFloat
    @ViewBuilder let content: () -> Content
    @State private var contentHeight: CGFloat = 0
    var body: some View {
        ScrollView {
            content()
                .background {
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: TweakBoxContentHeightKey.self,
                            value: proxy.size.height)
                    }
                }
        }
        .scrollIndicators(.hidden)
        .frame(height: contentHeight > 0
               ? min(contentHeight, maxHeight) : nil)
        .onPreferenceChange(TweakBoxContentHeightKey.self) {
            contentHeight = $0
        }
    }
}

/// 内容实际高度回传键，供限高滚动区收紧卡片。
private struct TweakBoxContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

// MARK: - 长任务 HUD

/// 长任务状态：进行中（可选进度）/ 成功 / 失败，液态玻璃卡片统一呈现。
struct TweakBoxTaskState: Equatable {
    var title: String
    var detail: String
    var progress: Double?
    var result: Bool?
    init(title: String, detail: String = "", progress: Double? = nil, result: Bool? = nil) {
        self.title = title; self.detail = detail; self.progress = progress; self.result = result
    }
}

struct TweakBoxTaskHUD: View {
    @TweakBoxLanguageWatch private var languageWatch
    let state: TweakBoxTaskState
    var onDismiss: (() -> Void)?
    var onCancel: (() -> Void)?
    init(state: TweakBoxTaskState, onDismiss: (() -> Void)? = nil,
                onCancel: (() -> Void)? = nil) {
        self.state = state; self.onDismiss = onDismiss; self.onCancel = onCancel
    }
    /// 长任务出结果时轻震一次。
    private func notifyResult(_ result: Bool?) {
        guard result != nil else { return }
        TweakBoxHaptics.light()
    }
    var body: some View {
        VStack(spacing: 12) {
            if let result = state.result {
                Image(systemName: result ? "checkmark" : "exclamationmark")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(result ? TweakBoxTheme.onAccent : Color.white)
                    .frame(width: TweakBoxTheme.fileIconBox,
                           height: TweakBoxTheme.fileIconBox)
                    .background(Circle().fill(result ? TweakBoxTheme.accent : Color.red))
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
                TweakBoxCappedScroll(maxHeight: 160) {
                    Text(state.detail.tweakBoxLocalized)
                        .font(TweakBoxTheme.secondaryFont)
                        .foregroundStyle(TweakBoxTheme.secondaryText)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                }
            }
            if state.result == false, let onDismiss {
                hudButton("好", action: onDismiss)
            }
            if state.result == nil, let onCancel {
                hudButton("取消", action: onCancel)
            }
        }
        .padding(20)
        .frame(maxWidth: 300)
        .tweakBoxGlassCard(radius: TweakBoxTheme.glassRadius)
        .shadow(color: .black.opacity(0.18), radius: 24, y: 8)
        .onTapGesture { if state.result != nil { onDismiss?() } }
        .onAppear { notifyResult(state.result) }
        .onChange(of: state.result) { notifyResult($0) }
    }

    /// HUD 操作按钮：玻璃胶囊底加半粗主色字，与顶栏文字按钮同一效果。
    private func hudButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title.tweakBoxLocalized)
                .font(TweakBoxTheme.bodyFont.weight(.semibold))
                .foregroundStyle(TweakBoxTheme.primaryText)
                .padding(.horizontal, 18)
                .frame(height: 36)
                .tweakBoxGlassCapsule()
        }
        .buttonStyle(.plain)
    }
}

extension View {
    /// 长任务 HUD 居中浮层，带淡遮罩；state 为 nil 时不显示。
    func tweakBoxTaskOverlay(_ state: TweakBoxTaskState?, onDismiss: (() -> Void)? = nil,
                             onCancel: (() -> Void)? = nil) -> some View {
        overlay {
            if let state {
                ZStack {
                    Color.black.opacity(0.18).ignoresSafeArea()
                    TweakBoxTaskHUD(state: state, onDismiss: onDismiss, onCancel: onCancel)
                }
                .tweakBoxTrackOverlay(resignKeyboard: true)
                .zIndex(30)
                .transition(.opacity)
            }
        }
        .animation(TweakBoxTheme.glassFade, value: state)
    }
}

// MARK: - 统一弹窗

/// 全 App 统一液态玻璃卡片弹窗：重命名、删除确认、新建、错误提示共用，
/// 替代系统 alert 的不一致外观。深浅模式随材质自适应。
struct TweakBoxDialogCard: View {
    @TweakBoxLanguageWatch private var languageWatch
    let title: String
    var message: String = ""
    var text: Binding<String>?
    var placeholder: String = ""
    var confirmTitle: String
    var showCancel = true
    var secure = false
    let onCancel: () -> Void
    let onConfirm: () -> Void
    @FocusState private var focused: Bool

    init(title: String, message: String = "", text: Binding<String>? = nil,
                placeholder: String = "", confirmTitle: String,
                showCancel: Bool = true, secure: Bool = false,
                onCancel: @escaping () -> Void, onConfirm: @escaping () -> Void) {
        self.title = title; self.message = message; self.text = text
        self.placeholder = placeholder; self.confirmTitle = confirmTitle
        self.showCancel = showCancel; self.secure = secure
        self.onCancel = onCancel; self.onConfirm = onConfirm
    }

    var body: some View {
        VStack(spacing: 12) {
            Text(title.tweakBoxLocalized)
                .font(TweakBoxTheme.titleFont)
                .foregroundStyle(TweakBoxTheme.primaryText)
                .multilineTextAlignment(.center)
            if !message.isEmpty {
                // 短消息按实际高度显示；长错误信息限高滚动，
                // 按钮不被顶出屏幕。
                TweakBoxCappedScroll(maxHeight: 220) {
                    Text(message.tweakBoxLocalized)
                        .font(TweakBoxTheme.secondaryFont)
                        .foregroundStyle(TweakBoxTheme.secondaryText)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                }
            }
            if let text {
                Group {
                    if secure {
                        SecureField(placeholder.tweakBoxLocalized, text: text)
                    } else {
                        TextField(placeholder.tweakBoxLocalized, text: text)
                    }
                }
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
                    Button(action: onCancel) {
                        Text("取消".tweakBoxLocalized)
                            .font(TweakBoxTheme.bodyFont.weight(.medium))
                            .foregroundStyle(TweakBoxTheme.primaryText)
                            .frame(maxWidth: .infinity).frame(height: 44)
                            .tweakBoxGlassCard(radius: TweakBoxTheme.tileRadius)
                    }
                    .buttonStyle(.plain)
                }
                Button(confirmTitle.tweakBoxLocalized, action: confirm)
                    .font(TweakBoxTheme.bodyFont.weight(.semibold))
                    .foregroundStyle(TweakBoxTheme.onAccent)
                    .frame(maxWidth: .infinity).frame(height: 44)
                    .background(TweakBoxTheme.accent)
                    .clipShape(RoundedRectangle(cornerRadius: TweakBoxTheme.tileRadius,
                                                style: .continuous))
            }
        }
        .padding(20)
        .frame(maxWidth: 340)
        .tweakBoxGlassCard(radius: TweakBoxTheme.glassRadius)
        .shadow(color: .black.opacity(0.18), radius: 24, y: 8)
        .padding(.horizontal, 28)
        .onAppear { if text != nil { focused = true } }
    }

    /// 确认时标准轻反馈。
    private func confirm() {
        TweakBoxHaptics.light()
        onConfirm()
    }
}

extension View {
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
                .zIndex(20)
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

    /// 确认弹窗（删除等，确认按钮与普通确认同色）。
    func tweakBoxConfirmDialog(title: String, message: String = "", confirmTitle: String,
                            isPresented: Binding<Bool>,
                            onCancel: (() -> Void)? = nil,
                            onConfirm: @escaping () -> Void) -> some View {
        tweakBoxDialogOverlay(isPresented: isPresented, dismissOnTap: false) {
            TweakBoxDialogCard(title: title, message: message,
                            confirmTitle: confirmTitle,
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

/// 自绘菜单一项：图标加文字单色，可带选中态。
struct TweakBoxGlassMenuItem: Identifiable {
    let id = UUID()
    let title: String
    let icon: String
    var selected = false
    let action: () -> Void
    init(_ title: String, icon: String,
                selected: Bool = false,
                action: @escaping () -> Void) {
        self.title = title; self.icon = icon
        self.selected = selected
        self.action = action
    }
}

/// 长按菜单吸附侧：吸附在屏幕底部左侧或右侧（底栏上方），
/// 在设置主界面的界面设置分组里选择，默认右侧，切换即时生效。
enum TweakBoxLongPressMenuSide: String, CaseIterable, Identifiable {
    case left, right

    var id: String { rawValue }
    var title: String {
        switch self {
        case .left: return "左侧"
        case .right: return "右侧"
        }
    }
    var icon: String {
        switch self {
        case .left: return "sidebar.left"
        case .right: return "sidebar.right"
        }
    }
}

/// 菜单吸附位置：长按菜单吸附在屏幕底部一侧（左右在设置里选）；
/// 顶栏按钮的菜单吸附在按钮下方对应一侧展开，
/// 都不再占满整宽从底部升起。
enum TweakBoxGlassMenuAnchor {
    case bottom, topLeading, topTrailing
}

/// 自绘菜单卡：窄卡毛玻璃、无把手、无标题，直接从第一项开始，
/// 每行独立浅灰胶囊底，行首图标用与设置行相同的圆角描边底块
/// （菜单行紧凑，底块小一档），选中/按压加深，删除项与普通项同色。
/// 长按菜单与顶栏吸附菜单同一样式；长列表在卡内滚动（不显示
/// 滚动指示条），行间隔统一、不画分隔线，点行先关菜单再执行动作。
struct TweakBoxGlassMenuCard: View {
    @TweakBoxLanguageWatch private var languageWatch
    let items: [TweakBoxGlassMenuItem]
    let onDismiss: () -> Void
    /// 行区最大高度，由浮层按可用空间传入。
    var maxHeight: CGFloat = 400
    @Environment(\.colorScheme) private var scheme
    init(items: [TweakBoxGlassMenuItem], maxHeight: CGFloat = 400,
                onDismiss: @escaping () -> Void) {
        self.items = items; self.maxHeight = maxHeight
        self.onDismiss = onDismiss
    }
    var body: some View {
        // 少项菜单按行数实际高度显示，不留空白；
        // 多项时限高滚动，底部删除滑得出来。
        TweakBoxCappedScroll(maxHeight: maxHeight) {
            VStack(spacing: 5) {
                ForEach(items) { item in
                    Button {
                        TweakBoxHaptics.selection()
                        onDismiss()
                        DispatchQueue.main.async { item.action() }
                    } label: {
                        TweakBoxListRow(
                            title: item.title.tweakBoxLocalized,
                            options: .init(style: .menu, titleFont: item.selected
                                ? .system(size: 14, weight: .semibold)
                                : .system(size: 14), titleLineLimit: 1)) {
                            TweakBoxIconBadge(item.icon, size: 32)
                        }
                    }
                    .buttonStyle(TweakBoxGlassMenuRowStyle(
                        // 每行常驻浅灰胶囊底，选中再加深一档。
                        baseOpacity: scheme == .dark ? 0.10 : 0.07,
                        selectedOpacity: item.selected
                            ? TweakBoxTheme.selectionFillOpacity(
                                dark: scheme == .dark) : 0,
                        inset: 10))
                }
            }
            .padding(.vertical, 8)
        }
        // 吸附下拉菜单窄卡宽度，长按与顶栏菜单共用。
        .frame(maxWidth: 236)
        .tweakBoxGlassCard(radius: TweakBoxTheme.glassRadius)
        .shadow(color: .black.opacity(0.18), radius: 24, y: 8)
        .padding(.horizontal, 14)
    }
}

/// 菜单行底色：常驻胶囊底 / 选中底 / 按压加深，
/// 三档同一灰透色圆角底，自绘反馈。
private struct TweakBoxGlassMenuRowStyle: ButtonStyle {
    var baseOpacity: Double = 0
    var selectedOpacity: Double = 0
    var inset: CGFloat = 8
    func makeBody(configuration: Configuration) -> some View {
        let resting = max(baseOpacity, selectedOpacity)
        return configuration.label
            .background(
                RoundedRectangle(cornerRadius: TweakBoxTheme.tileRadius, style: .continuous)
                    .fill(Color.primary.opacity(
                        configuration.isPressed ? max(resting + 0.06, 0.12) : resting))
                    .padding(.horizontal, inset))
    }
}

/// 玻璃菜单浮层：按吸附位置摆放菜单卡，长按菜单的左右侧
/// 读设置持久化值，切换后下一次长按即按新侧吸附。
private struct TweakBoxGlassMenuOverlay: ViewModifier {
    @Binding var isPresented: Bool
    var aboveTabBar: Bool = true
    var anchor: TweakBoxGlassMenuAnchor = .bottom
    let items: [TweakBoxGlassMenuItem]
    @AppStorage("TweakBoxLongPressMenuSide")
    private var sideRaw = TweakBoxLongPressMenuSide.right.rawValue

    private var side: TweakBoxLongPressMenuSide {
        TweakBoxLongPressMenuSide(rawValue: sideRaw) ?? .right
    }
    private var alignment: Alignment {
        switch anchor {
        case .bottom: return side == .left ? .bottomLeading : .bottomTrailing
        case .topLeading: return .topLeading
        case .topTrailing: return .topTrailing
        }
    }
    private var scaleAnchor: UnitPoint {
        switch anchor {
        case .bottom: return side == .left ? .bottomLeading : .bottomTrailing
        case .topLeading: return .topLeading
        case .topTrailing: return .topTrailing
        }
    }

    func body(content: Content) -> some View {
        content
            .overlay {
                if isPresented {
                    GeometryReader { geometry in
                        ZStack(alignment: alignment) {
                            Color.black.opacity(0.12)
                                .ignoresSafeArea()
                                .onTapGesture { isPresented = false }
                            TweakBoxGlassMenuCard(
                                items: items,
                                maxHeight: maxHeight(in: geometry.size.height)) {
                                isPresented = false
                            }
                            .padding(.top, anchor == .bottom ? 0 : 8)
                            // 底栏页的宿主已用 tweakBoxTabBarInset 预留底栏占高，
                            // 浮层几何区底部即底栏上方约 8pt 处，
                            // 这里只再留几 pt，不重复叠加 clearance。
                            .padding(.bottom, anchor == .bottom
                                     ? aboveTabBar ? 4 : 18
                                     : 0)
                            .transition(.scale(scale: 0.92, anchor: scaleAnchor)
                                .combined(with: .opacity))
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity,
                               alignment: alignment)
                    }
                    .tweakBoxTrackOverlay(resignKeyboard: true)
                    .zIndex(10)
                    .onDisappear { TweakBoxLongPressSuppressor.clear() }
                }
            }
            .animation(TweakBoxTheme.glassSpring, value: isPresented)
    }

    /// 行区限高：顶栏菜单最多 480、底部吸附菜单最多 450，
    /// 菜单整体更矮；小屏按可用高度收紧，卡内滚动、底部删除不被裁。
    /// 几何区高度已扣除宿主的底栏留白，不再重复减 clearance。
    private func maxHeight(in height: CGFloat) -> CGFloat {
        anchor == .bottom
            ? min(450, max(192, height - 110))
            : min(480, max(192, height - 24))
    }
}

/// 底部面板外观：玻璃渐变背景加分组大卡圆角，深浅模式
/// 随 TweakBoxGlassBackground 同步；iOS 16.4 以下没有
/// presentationBackground/CornerRadius，背景靠内容层铺满，
/// 圆角用系统默认。拖拽条与 detents 不变。
private struct TweakBoxBottomPanelStyle: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 16.4, *) {
            content
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationBackground { TweakBoxGlassBackground() }
                .presentationCornerRadius(TweakBoxTheme.groupRadius)
        } else {
            content
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .background(TweakBoxGlassBackground())
        }
    }
}

extension View {
    /// 自绘玻璃菜单浮层：淡遮罩点外关闭，与弹窗、通知 HUD
    /// 同一套毛玻璃风格，全系统同效果。
    /// anchor 为 bottom 时卡片吸附在屏幕底部一侧（长按菜单，
    /// 左右在设置里选、默认右侧），从吸附角缩放淡入；
    /// aboveTabBar 时排在固定悬浮底栏上方（底栏不躲开），
    /// 全屏页没有底栏则贴安全区底部。
    /// anchor 为 topLeading / topTrailing 时卡片吸附在顶栏
    /// 对应按钮下方展开（顶栏菜单），位置不变。
    /// 不忽略底部安全区：忽略后浮层整体下移，
    /// 卡片底部会被推出屏幕、最后一项被裁切。
    func tweakBoxGlassMenu(isPresented: Binding<Bool>,
                           aboveTabBar: Bool = true,
                           anchor: TweakBoxGlassMenuAnchor = .bottom,
                           items: [TweakBoxGlassMenuItem]) -> some View {
        modifier(TweakBoxGlassMenuOverlay(
            isPresented: isPresented,
            aboveTabBar: aboveTabBar, anchor: anchor, items: items))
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
                    // 长按开菜单前收起已展开的左滑，不与菜单同时存在。
                    NotificationCenter.default.post(
                        name: .tweakBoxSwipeOpened, object: "")
                    TweakBoxLongPressSuppressor.begin()
                    TweakBoxHaptics.light()
                    action()
                })
    }

    /// 底部玻璃面板：半屏起步、上拉近全屏、下滑关闭，
    /// 编辑器控制台日志、项目配置、构建结果共用；
    /// 面板背景与圆角和整体一致（暖奶油/鼠尾草玻璃渐变、
    /// 分组大卡圆角），不露系统 sheet 白底小圆角。
    func tweakBoxBottomPanel<Content: View>(
        isPresented: Binding<Bool>,
        @ViewBuilder content: @escaping () -> Content) -> some View {
        sheet(isPresented: isPresented) {
            content()
                .modifier(TweakBoxBottomPanelStyle())
        }
    }

    /// 自绘全屏玻璃容器：阅览/编辑页不用系统 sheet 卡片外观，
    /// 全屏呈现加液态玻璃背景，内容自带微透顶栏，全系统同效果。
    func tweakBoxGlassFullScreen() -> some View {
        background(TweakBoxGlassBackground())
    }
}

/// 自绘阅览/编辑顶栏：玻璃胶囊关闭按钮、中央胶囊标题与可选右侧按钮，
/// 替代系统导航栏外观，全系统同效果。标题跟随打开的文件名。
struct TweakBoxGlassChromeBar: View {
    @TweakBoxLanguageWatch private var languageWatch
    var title: String?
    let onClose: () -> Void
    var trailingIcon: String?
    var onTrailing: (() -> Void)?
    init(title: String? = nil, onClose: @escaping () -> Void,
                trailingIcon: String? = nil, onTrailing: (() -> Void)? = nil) {
        self.title = title
        self.onClose = onClose
        self.trailingIcon = trailingIcon; self.onTrailing = onTrailing
    }
    var body: some View {
        HStack(spacing: 12) {
            closeButton
            Spacer()
            titleView
            Spacer()
            trailingButton
        }
        .padding(.horizontal, TweakBoxTheme.pageInset)
        .padding(.vertical, 8)
        // 与系统导航栏同一层微透垫底，按钮胶囊浮在其上。
        .background { TweakBoxTopBarBackdrop() }
    }

    private var closeButton: some View {
        Button(action: onClose) {
            Image(systemName: "xmark")
                .tweakBoxGlassBarButton()
        }
        .accessibilityLabel("关闭".tweakBoxLocalized)
    }

    @ViewBuilder
    private var titleView: some View {
        if let title, !title.isEmpty {
            TweakBoxGlassBarTitle(title: title, localized: false)
        }
    }

    @ViewBuilder
    private var trailingButton: some View {
        if let trailingIcon, let onTrailing {
            Button(action: onTrailing) {
                Image(systemName: trailingIcon)
                    .tweakBoxGlassBarButton()
            }
        }
    }
}

/// 长按后点按抑制：长按菜单弹出后，松手触发的点按应被吞掉一次。
/// 行点按处理在动作前调用 consume()，返回 true 时直接返回；
/// 标记只吞一次且短时过期，不影响之后正常点按。
/// 菜单打开期间的点按另由各页按菜单状态拦截（长按久持松手也覆盖）。
enum TweakBoxLongPressSuppressor {
    private static var suppressUntil: Date = .distantPast

    static func begin() {
        suppressUntil = Date().addingTimeInterval(0.8)
    }

    /// 菜单关闭后清标记，之后的第一下正常点按不被吞。
    static func clear() {
        suppressUntil = .distantPast
    }

    static func consume() -> Bool {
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
/// 普通操作单色、主要操作炭黑，删除与普通操作同色，不用系统方块色块。
struct TweakBoxSwipeAction: Identifiable {
    enum Kind { case normal, prominent }
    let id = UUID()
    let title: String
    let icon: String
    var kind: Kind = .normal
    let action: () -> Void
    init(_ title: String, icon: String, kind: Kind = .normal,
                action: @escaping () -> Void) {
        self.title = title; self.icon = icon; self.kind = kind; self.action = action
    }
}

extension View {
    /// 左滑展开后点列表空白处（或任意行）自动还原：
    /// 与行点按并行识别，不拦截行本身的点按与操作块按钮。
    func tweakBoxCloseSwipeOnTap() -> some View {
        simultaneousGesture(TapGesture().onEnded {
            NotificationCenter.default.post(name: .tweakBoxSwipeOpened, object: "")
        })
    }

    /// 自绘左滑：行卡左移露出圆角玻璃操作块，替代系统 swipeActions
    /// 的全高方块色块（与玻璃行卡圆角、边距、语义色都不搭）。
    /// id 区分行，展开一行收起其他行；
    /// enabled 为 false（多选/选择模式）时不响应并收起。
    func tweakBoxSwipeActions(id: String, enabled: Bool = true,
                              actions: [TweakBoxSwipeAction]) -> some View {
        modifier(TweakBoxSwipeActions(id: id, enabled: enabled, actions: actions))
    }
}

private struct TweakBoxSwipeActions: ViewModifier {
    @TweakBoxLanguageWatch private var languageWatch
    let id: String
    let enabled: Bool
    let actions: [TweakBoxSwipeAction]
    @State private var offset: CGFloat = 0
    @State private var dragBase: CGFloat?
    @State private var horizontal: Bool?
    /// 手势进行中标记走 GestureState：手势被系统取消（滚动接管、
    /// 来电打断等）时自动复位，不像普通 State 那样残留，
    /// 残留的方向判定会让之后每次左滑都静默无反应。
    @GestureState private var dragActive = false
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject private var overlay: TweakBoxOverlayState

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
                    if offset < -4 {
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
        .onChange(of: dragActive) { active in
            // 手势取消时 onEnded 不触发：拖拽状态还残留就说明是
            // 取消而非正常结束，按当前位置吸附展开/收起并清状态，
            // 下一次左滑从干净状态重新判定方向。
            guard !active, dragBase != nil else { return }
            let target: CGFloat = offset < -totalWidth * 0.45
                ? -totalWidth : 0
            dragBase = nil
            horizontal = nil
            withAnimation(TweakBoxTheme.glassSpring) { offset = target }
            if target != 0 {
                NotificationCenter.default.post(
                    name: .tweakBoxSwipeOpened, object: id)
            }
        }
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
            .updating($dragActive) { _, state, _ in state = true }
            .onChanged { value in
                // 菜单/弹窗/HUD 打开后手指继续拖动不再滑行。
                guard enabled, !actions.isEmpty,
                      overlay.presentedCount == 0 else {
                    if offset != 0 { close() }
                    return
                }
                if dragBase == nil { dragBase = offset }
                if horizontal == nil {
                    // 方向等位移明显偏向一轴再定：首个位移常带
                    // 竖向抖动，按首帧定方向会把斜着的左滑误判
                    // 成滚动，整段手势都不响应。竖向是列表滚动，
                    // 不抢手势，并顺手收起已展开的左滑。
                    let width = abs(value.translation.width)
                    let height = abs(value.translation.height)
                    if width > height * 1.25 {
                        horizontal = true
                    } else if height > width * 1.25
                                || max(width, height) > 44 {
                        horizontal = width >= height
                        if horizontal == false {
                            NotificationCenter.default.post(
                                name: .tweakBoxSwipeOpened, object: "")
                        }
                    } else {
                        return
                    }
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
                // 方向未定/竖向、或取消吸附已处理过：不重复动作。
                guard horizontal == true else { return }
                guard enabled, overlay.presentedCount == 0 else {
                    if offset != 0 { close() }
                    return
                }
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
        // 非拖拽中收起时一并清拖拽状态，不留残留影响下一次左滑；
        // 拖拽中被通知收起（如竖滑滚动）不清，当前手势还要用。
        if !dragActive { dragBase = nil; horizontal = nil }
        guard offset != 0 else { return }
        withAnimation(TweakBoxTheme.glassSpring) { offset = 0 }
    }

    private func tile(_ action: TweakBoxSwipeAction) -> some View {
        let color: Color = switch action.kind {
        case .normal: TweakBoxTheme.primaryText
        case .prominent: TweakBoxTheme.accent
        }
        return Button {
            TweakBoxHaptics.selection()
            close()
            DispatchQueue.main.async { action.action() }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: action.icon)
                    .font(.system(size: 18))
                    .tweakBoxFixedSymbol()
                Text(action.title.tweakBoxLocalized)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(color)
            .frame(width: Self.tileSize, height: Self.tileSize)
            .tweakBoxGlassCard(
                radius: TweakBoxTheme.tileRadius,
                tint: action.kind == .normal
                    ? nil
                    : color.opacity(scheme == .dark ? 0.24 : 0.14))
            .contentShape(RoundedRectangle(cornerRadius: TweakBoxTheme.tileRadius,
                                           style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
