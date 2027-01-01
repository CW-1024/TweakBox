// TweakBox 入口：文件、项目、设置三个 Tab，离线插件开发。
import SwiftUI
import UIKit

// MARK: - 外观与语言选项

/// 界面外观：跟随系统 / 浅色 / 深色，持久化在 AppStorage。
enum TweakBoxAppearance: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色模式"
        case .dark: return "深色模式"
        }
    }
    var icon: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max.fill"
        case .dark: return "moon.fill"
        }
    }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// 语言：默认简体中文，也可手动切换 English。
enum TweakBoxLanguageOption: String, CaseIterable, Identifiable {
    case chinese = "zh-Hans"
    case english = "en"

    var id: String { rawValue }
    static let storageKey = "TweakBoxLanguage"
    /// 存储值解析：无效值按默认简体中文。
    static func current(_ raw: String) -> TweakBoxLanguageOption {
        TweakBoxLanguageOption(rawValue: raw) ?? .chinese
    }
    /// 瓷砖上下两行：中文界面写中文名，英文界面用 A / Abc 图标。
    func tileTexts(interface: TweakBoxLanguageOption) -> (top: String, bottom: String) {
        if interface == .chinese {
            return self == .chinese ? ("中文", "简体中文") : ("英文", "English")
        }
        return self == .chinese ? ("A", "中文简体") : ("Abc", "English")
    }
}

/// 三个根 Tab，顺序：文件、项目、设置。
enum TweakBoxTab: Hashable, CaseIterable {
    case files, projects, settings

    var title: String {
        switch self {
        case .files: return "文件"
        case .projects: return "项目"
        case .settings: return "设置"
        }
    }
    var icon: String {
        switch self {
        case .files: return "folder.fill"
        case .projects: return "shippingbox.fill"
        case .settings: return "gearshape.fill"
        }
    }
}

/// 设置子页目的地：值式导航，点当前 Tab 清 path 回主设置页。
enum TweakBoxSettingsDestination: Hashable {
    case buildPreferences, optimization, storage
}

// MARK: - App 入口

@main
struct TweakBoxApp: App {
    @AppStorage("TweakBoxAppearance") private var appearanceRaw = TweakBoxAppearance.system.rawValue
    @AppStorage(TweakBoxLanguageOption.storageKey) private var languageRaw = TweakBoxLanguageOption.chinese.rawValue
    @State private var selection: TweakBoxTab = .files
    /// 三个 Tab 各自的导航 path：点当前 Tab 清空对应 path 回根页。
    @State private var filesPath = NavigationPath()
    @State private var projectsPath = NavigationPath()
    @State private var settingsPath = NavigationPath()
    @StateObject private var overlayState = TweakBoxOverlayState()
    @StateObject private var incomingCenter = TweakBoxIncomingCenter.shared
    @Environment(\.scenePhase) private var scenePhase
    /// 外部打开文件的导入结果提示（成功/失败都反馈，不静默）。
    /// 正在编辑/有弹窗或 modal 时先排队，空闲后再切到文件 Tab 提示，
    /// 不抢占当前界面；连续导入逐条提示不互相覆盖。
    @State private var incomingMessage: String?
    @State private var incomingQueue: [String] = []

    init() {
        TweakBoxTheme.configureNavigationBarAppearance()
        // 无效的语言存储值归一为默认简体中文。
        let storedLanguage = UserDefaults.standard.string(forKey: TweakBoxLanguageOption.storageKey)
        if TweakBoxLanguageOption(rawValue: storedLanguage ?? "") == nil {
            UserDefaults.standard.set(TweakBoxLanguageOption.chinese.rawValue,
                                      forKey: TweakBoxLanguageOption.storageKey)
        }
        // 启动即建 Documents/Projects：Info.plist 里文件共享与文档
        // 浏览器开启、原地打开关闭，系统「文件」App 在「我的
        // iPhone」下显示 TweakBox 文件夹，别的 App 分享进来的文件
        // 由系统先拷进 Documents/Inbox 再由接收逻辑取走；Documents
        // 为空时文件夹会被隐藏，先落一个可见目录保证稳定出现。
        _ = TweakBoxProjectStore.projectsURL
        // 启动清理不再使用的编辑器数据目录与开关值。
        if let support = FileManager.default.urls(for: .applicationSupportDirectory,
                                                  in: .userDomainMask).first {
            try? FileManager.default.removeItem(
                at: support.appendingPathComponent("TweakBoxEditor", isDirectory: true))
        }
        UserDefaults.standard.removeObject(forKey: "TweakBoxEditorAutoDraft")
        UserDefaults.standard.removeObject(forKey: "TweakBoxEditorBackup")
        TweakBoxIncomingDiag.logLaunch()
    }

    var body: some Scene {
        WindowGroup {
            // 每个 Tab 页面单独加底部留白（tweakBoxTabBarInset）：
            // 加在导航栈外层时栈内滚动内容吃不到，最后一项会被底栏压住。
            TabView(selection: $selection) {
                NavigationStack(path: $filesPath) {
                    TweakBoxFileManagerView(path: $filesPath)
                        .tweakBoxTabBarInset()
                        .navigationDestination(for: URL.self) { url in
                            TweakBoxFileManagerView(directory: url, path: $filesPath)
                                .tweakBoxTabBarInset()
                        }
                        .navigationDestination(for: TweakBoxTrashDestination.self) { _ in
                            TweakBoxTrashView()
                                .tweakBoxTabBarInset()
                        }
                }
                .tag(TweakBoxTab.files)
                .toolbar(.hidden, for: .tabBar)
                TweakBoxProjectsTabView(path: $projectsPath)
                    .tag(TweakBoxTab.projects)
                    .toolbar(.hidden, for: .tabBar)
                NavigationStack(path: $settingsPath) {
                    TweakBoxSettingsView()
                        .tweakBoxTabBarInset()
                        .navigationDestination(for: TweakBoxSettingsDestination.self) { destination in
                            switch destination {
                            case .buildPreferences:
                                TweakBoxBuildPreferencesView()
                                    .tweakBoxTabBarInset()
                            case .optimization:
                                TweakBoxOptimizationPickerView()
                                    .tweakBoxTabBarInset()
                            case .storage:
                                TweakBoxStorageHostView()
                                    .background(TweakBoxGlassBackground())
                                    .tweakBoxTabBarInset()
                                    .tweakBoxGlassNavigationBar()
                            }
                        }
                }
                .tag(TweakBoxTab.settings)
                .toolbar(.hidden, for: .tabBar)
            }
            // 悬浮胶囊底栏固定叠在各 Tab 预留的底部留白里：
            // 菜单面板排在底栏上方、弹窗/HUD 居中，底栏不躲开；
            // 只在键盘弹起时隐藏，不浮在键盘上方。
            .overlay(alignment: .bottom) {
                // 底栏常驻固定：浮层期间关掉点按，
                // 不让菜单/弹窗的点按穿到底栏切 Tab。
                TweakBoxFloatingTabBar(selection: $selection) { tab in
                    // 点当前 Tab 回该 Tab 主界面。
                    switch tab {
                    case .files: filesPath = NavigationPath()
                    case .projects: projectsPath = NavigationPath()
                    case .settings:
                        // 存储清理浏览器是 UIKit 直接 push 的，
                        // 清 path 弹不掉它，先把那条栈弹回根。
                        Self.popStorageStack()
                        settingsPath = NavigationPath()
                    }
                }
                .opacity(overlayState.hidesTabBar ? 0 : 1)
                .offset(y: overlayState.hidesTabBar ? 90 : 0)
                .allowsHitTesting(!overlayState.hidesTabBar && !overlayState.locksTabBar)
            }
            .animation(TweakBoxTheme.glassFade, value: overlayState.hidesTabBar)
            // 左滑展开后点任意空白处（列表、搜索栏、工具栏、底栏）自动还原。
            .tweakBoxCloseSwipeOnTap()
            // 分享/打开进来的文件统一进接收中心（与场景代理、
            // Inbox 扫描三路去重），结果逐条排队提示，不静默。
            .onOpenURL { url in
                TweakBoxIncomingDiag.log("入口 onOpenURL: \(url.absoluteString)")
                if url.scheme == "tweakbox" {
                    // 分享扩展打开主 App：扫共享容器取文件。
                    TweakBoxIncomingCenter.shared.sweepInbox()
                } else {
                    TweakBoxIncomingCenter.shared.receive(url)
                }
            }
            // 冷启动先扫 Inbox 再排空提示：分享冷启动时
            // scenePhase 初值不触发 onChange，只靠它会漏扫。
            .onAppear {
                TweakBoxIncomingCenter.shared.sweepInbox()
                drainIncoming()
            }
            .onChange(of: incomingCenter.messages) { _ in drainIncoming() }
            .onChange(of: scenePhase) { phase in
                if phase == .active {
                    TweakBoxIncomingDiag.log("scenePhase active，扫 Inbox")
                    TweakBoxIncomingCenter.shared.sweepInbox()
                }
            }
            .tweakBoxMessageDialog(title: "提示", message: $incomingMessage)
            .onChange(of: incomingMessage) { message in
                if message == nil { presentIncomingWhenFree() }
            }
            // 环境值放最外层：根层弹窗的浮层登记也要拿到
            // overlayState 与语言，挂在内层会因取不到而崩溃。
            .environmentObject(overlayState)
            // 全 App 不显示滚动条（横竖都隐藏），滚动本身不受影响。
            .scrollIndicators(.hidden)
            .tint(TweakBoxTheme.accent)
            .preferredColorScheme(TweakBoxAppearance(rawValue: appearanceRaw)?.colorScheme)
            .environment(\.locale, Locale(identifier: TweakBoxLanguageOption.current(languageRaw).rawValue))
        }
    }
    /// 取走接收中心缓冲的导入结果排队提示（冷启动先缓冲后排空）。
    private func drainIncoming() {
        incomingQueue.append(contentsOf: incomingCenter.takeMessages())
        presentIncomingWhenFree()
    }

    /// 界面空闲（无自绘浮层、无 modal 呈现）时才切到文件 Tab
    /// 呈现下一条导入提示；忙碌时稍后重试，不覆盖当前操作；
    /// 等太久仍忙就直接呈现，提示不能无限期压着不出现。
    private func presentIncomingWhenFree(retries: Int = 0) {
        guard incomingMessage == nil, !incomingQueue.isEmpty else { return }
        if retries < 6, overlayState.presentedCount > 0
            || Self.hasModalPresentation {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                presentIncomingWhenFree(retries: retries + 1)
            }
            return
        }
        selection = .files
        filesPath = NavigationPath()
        incomingMessage = incomingQueue.removeFirst()
        TweakBoxIncomingDiag.log("提示已呈现: \(incomingMessage ?? "")")
    }

    /// 存储页内部用 UIKit push 清理浏览器，SwiftUI 清 path
    /// 只认自己的目的地、弹不掉浏览器页：点底栏设置回根时
    /// 先把含存储页的导航栈弹到根，再清 path 同步状态。
    private static func popStorageStack() {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows where window.isKeyWindow {
                guard let root = window.rootViewController else { continue }
                popStorageStack(in: root)
            }
        }
    }

    private static func popStorageStack(in controller: UIViewController) {
        if let nav = controller as? UINavigationController,
           nav.viewControllers.contains(where: {
               String(describing: type(of: $0)).hasPrefix("TweakBoxStorage")
           }) {
            nav.popToRootViewController(animated: true)
            return
        }
        for child in controller.children {
            popStorageStack(in: child)
        }
    }

    private static var hasModalPresentation: Bool {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows where window.isKeyWindow {
                if window.rootViewController?.presentedViewController != nil {
                    return true
                }
            }
        }
        return false
    }
}

// MARK: - 外部文件接收兜底

/// 场景回调是外部文件接收的其中一路：原地打开关闭，
/// 分享文件由系统先拷进 Documents/Inbox，送达的 URL
/// 指向 Inbox 副本。场景代理在 Info.plist 的
/// UIApplicationSceneManifest 里注册，与 onOpenURL、
/// Inbox 扫描在接收中心按源路径去重，任一路送达即可。
/// 外部文件接收的场景入口：冷启动 URL 在连接选项里，
/// 热启动走 openURLContexts；Inbox 扫描由根视图启动/回前台统一做。
final class TweakBoxSceneDelegate: UIResponder, UIWindowSceneDelegate {
    override init() {
        super.init()
        // 诊断：SwiftUI 生命周期下场景代理是否真被实例化，看这行。
        TweakBoxIncomingDiag.log("入口 scene 代理已实例化")
    }

    func scene(
        _ scene: UIScene, willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        TweakBoxIncomingDiag.log("入口 scene willConnect urlContexts="
            + "\(connectionOptions.urlContexts.count) "
            + "userActivities=\(connectionOptions.userActivities.count) urls="
            + connectionOptions.urlContexts.map(\.url.absoluteString)
                .joined(separator: ", "))
        for context in connectionOptions.urlContexts {
            TweakBoxIncomingCenter.shared.receive(context.url)
        }
    }

    func scene(
        _ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>
    ) {
        TweakBoxIncomingDiag.log("入口 scene openURLContexts=\(URLContexts.count) urls="
            + URLContexts.map(\.url.absoluteString).joined(separator: ", "))
        for context in URLContexts {
            TweakBoxIncomingCenter.shared.receive(context.url)
        }
    }
}

// MARK: - 悬浮底栏

/// 悬浮胶囊底栏：左右留边、全胶囊圆角、液态玻璃材质加淡渐变透色，
/// 选中项胶囊高亮滑动切换。全系统同一套自绘毛玻璃，无双轨。
struct TweakBoxFloatingTabBar: View {
    @Binding var selection: TweakBoxTab
    /// 点已选中的 Tab 时回调（回该 Tab 主界面）。
    var onReselect: (TweakBoxTab) -> Void = { _ in }
    @Namespace private var highlight
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 4) {
            ForEach(TweakBoxTab.allCases, id: \.self) { tab in
                Button {
                    TweakBoxHaptics.selection()
                    if selection == tab {
                        onReselect(tab)
                    } else {
                        withAnimation(TweakBoxTheme.glassSpring) {
                            selection = tab
                        }
                    }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 19))
                        Text(tab.title.tweakBoxLocalized)
                            .font(TweakBoxTheme.footnoteFont.weight(.medium))
                    }
                    .foregroundStyle(selection == tab
                                     ? TweakBoxTheme.primaryText
                                     : TweakBoxTheme.secondaryText)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background {
                        if selection == tab {
                            Capsule()
                                .fill(Color.primary.opacity(
                                    TweakBoxTheme.selectionFillOpacity(
                                        dark: scheme == .dark)))
                                .matchedGeometryEffect(id: "tabHighlight", in: highlight)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(6)
        // 渐变垫底加毛玻璃加投影，与导航栏共用同一份栏体表面。
        .tweakBoxGlassBarSurface(radius: 36)
        .frame(maxWidth: 520)
        .padding(.horizontal, 18)
        .padding(.bottom, 8)
    }
}

// MARK: - 设置

/// 设置页：插件开发、编辑器、界面设置、通用、数据与存储五组，
/// 界面选项（外观、语言、长按菜单位置）直接在主界面分组里选。
struct TweakBoxSettingsView: View {
    @AppStorage("TweakBoxAppearance") private var appearanceRaw = TweakBoxAppearance.system.rawValue
    @AppStorage(TweakBoxLanguageOption.storageKey) private var languageRaw = TweakBoxLanguageOption.chinese.rawValue
    @AppStorage("TweakBoxHaptics") private var haptics = true
    @AppStorage("TweakBoxBackgroundRun") private var backgroundRun = true
    @AppStorage("TweakBoxTaskNotifications") private var taskNotifications = true
    @AppStorage("TweakBoxFont") private var editorFontSize = 14
    @AppStorage("TweakBoxEditorHighlight") private var editorHighlight = true
    @AppStorage("TweakBoxEditorAutoIndent") private var editorAutoIndent = true
    @AppStorage("TweakBoxEditorLineNumbers") private var editorLineNumbers = true
    @AppStorage("TweakBoxShowHiddenFiles") private var showHiddenFiles = false
    @AppStorage("TweakBoxOptimization") private var optimizationRaw = "release-speed"
    @AppStorage("TweakBoxLongPressMenuSide")
    private var menuSideRaw = TweakBoxLongPressMenuSide.right.rawValue
    /// 字号生效值：存储为 0 时按默认 14。
    private var effectiveFontSize: Int { editorFontSize == 0 ? 14 : editorFontSize }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                pluginGroup
                editorGroup
                interfaceGroup
                generalGroup
                storageGroup
            }
            .padding(.horizontal, TweakBoxTheme.pageInset)
            .padding(.vertical, 10)
            .frame(maxWidth: TweakBoxTheme.contentMaxWidth)
            .frame(maxWidth: .infinity)
        }
        .background(TweakBoxGlassBackground())
        .tweakBoxGlassNavigationBar(title: "设置")
        .onChange(of: taskNotifications) { on in
            if on { TweakBoxRequestNotificationAuthorization() }
        }
    }

    private var pluginGroup: some View {
        group("插件开发") {
            NavigationLink(value: TweakBoxSettingsDestination.buildPreferences) {
                row(icon: "hammer", title: "构建设置",
                    subtitle: "C++ 标准与产物", chevron: true)
            }
            TweakBoxGlassDivider()
            NavigationLink(value: TweakBoxSettingsDestination.optimization) {
                row(icon: "slider.horizontal.3", title: "优化方案",
                    subtitle: TweakBoxOptimizationPickerView.name(for: optimizationRaw), chevron: true)
            }
            TweakBoxGlassDivider()
            row(icon: "shippingbox", title: "SDK",
                subtitle: "iOS 26.0（已预置，离线可用）", chevron: false)
        }
    }
    private var editorGroup: some View {
        group("编辑器") {
            toggleRow(icon: "paintbrush", title: "语法高亮",
                      subtitle: "关键字、字符串、注释着色", isOn: $editorHighlight)
            TweakBoxGlassDivider()
            toggleRow(icon: "text.alignleft", title: "自动缩进",
                      subtitle: "回车沿用缩进，括号后加一级", isOn: $editorAutoIndent)
            TweakBoxGlassDivider()
            toggleRow(icon: "list.number", title: "显示行号",
                      subtitle: "代码左侧行号栏", isOn: $editorLineNumbers)
            TweakBoxGlassDivider()
            toggleRow(icon: "eye", title: "显示隐藏文件",
                      subtitle: "文件页显示以 . 开头的文件", isOn: $showHiddenFiles)
            TweakBoxGlassDivider()
            TweakBoxListRow(icon: "textformat.size",
                            title: "编辑器字号".tweakBoxLocalized,
                            subtitle: "\(effectiveFontSize)", options: .init(style: .group), trailing: {
                // 自绘玻璃步进器，与顶栏按钮同一胶囊效果，
                // 不用系统灰底 Stepper。
                HStack(spacing: 0) {
                    Button {
                        TweakBoxHaptics.selection()
                        editorFontSize = max(effectiveFontSize - 1, 10)
                    } label: {
                        Image(systemName: "minus")
                            .font(TweakBoxTheme.barTitleFont)
                            .frame(width: 44, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(effectiveFontSize <= 10)
                    .opacity(effectiveFontSize <= 10 ? TweakBoxTheme.disabledOpacity : 1)
                    Divider().frame(height: 20)
                    Button {
                        TweakBoxHaptics.selection()
                        editorFontSize = min(effectiveFontSize + 1, 24)
                    } label: {
                        Image(systemName: "plus")
                            .font(TweakBoxTheme.barTitleFont)
                            .frame(width: 44, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(effectiveFontSize >= 24)
                    .opacity(effectiveFontSize >= 24 ? TweakBoxTheme.disabledOpacity : 1)
                }
                .foregroundStyle(TweakBoxTheme.primaryText)
                .tweakBoxGlassCapsule()
                .accessibilityElement(children: .contain)
                .accessibilityLabel("编辑器字号".tweakBoxLocalized)
            })
        }
    }
    private var interfaceGroup: some View {
        group("界面设置") {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    tileLabel("外观")
                    tileRow(TweakBoxAppearance.allCases.map { option in
                        TileOption(id: option.id, icon: option.icon,
                                   title: option.title,
                                   selected: appearanceRaw == option.rawValue) {
                            appearanceRaw = option.rawValue
                        }
                    })
                }
                VStack(alignment: .leading, spacing: 8) {
                    tileLabel("语言")
                    tileRow(TweakBoxLanguageOption.allCases.map { option in
                        let texts = option.tileTexts(interface: TweakBoxLanguageOption.current(languageRaw))
                        return TileOption(id: option.id, icon: "", iconText: texts.top,
                                   title: texts.bottom, fixedTitle: true,
                                   selected: languageRaw == option.rawValue) {
                            languageRaw = option.rawValue
                        }
                    })
                }
                VStack(alignment: .leading, spacing: 8) {
                    tileLabel("长按菜单位置")
                    tileRow(TweakBoxLongPressMenuSide.allCases.map { option in
                        TileOption(id: option.id, icon: option.icon,
                                   title: option.title,
                                   selected: menuSideRaw == option.rawValue) {
                            menuSideRaw = option.rawValue
                        }
                    })
                }
            }
        }
    }
    private var generalGroup: some View {
        group("通用") {
            toggleRow(icon: "waveform", title: "触感反馈",
                      subtitle: "点按、长按与任务完成时震动", isOn: $haptics)
            TweakBoxGlassDivider()
            toggleRow(icon: "bolt", title: "后台运行",
                      subtitle: "切后台争取继续完成，系统可能挂起长任务", isOn: $backgroundRun)
            TweakBoxGlassDivider()
            toggleRow(icon: "bell", title: "任务通知",
                      subtitle: taskNotifications && !backgroundRun
                          ? "后台运行已关闭，切后台后任务暂停，通知会延迟"
                          : "长任务完成或失败时通知", isOn: $taskNotifications)
        }
    }
    private var storageGroup: some View {
        group("数据与存储") {
            NavigationLink(value: TweakBoxSettingsDestination.storage) {
                row(icon: "internaldrive", title: "存储空间",
                    subtitle: "SDK、项目与缓存占用", chevron: true)
            }
        }
    }

    /// 设置分组里的单选瓷砖一项：图标加文字，选中灰底。
    private struct TileOption: Identifiable {
        let id: String
        let icon: String
        var iconText: String = ""
        let title: String
        /// 固定文案不走本地化（语言瓷砖）。
        var fixedTitle: Bool = false
        let selected: Bool
        let action: () -> Void
    }

    /// 横向平铺单选瓷砖，点选即时生效并轻震一次。
    private func tileRow(_ options: [TileOption]) -> some View {
        HStack(spacing: 10) {
            ForEach(options) { option in
                Button {
                    TweakBoxHaptics.selection()
                    option.action()
                } label: {
                    TweakBoxOptionTile(icon: option.icon, iconText: option.iconText,
                                       title: option.fixedTitle ? option.title : option.title.tweakBoxLocalized,
                                       selected: option.selected)
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// 组卡内瓷砖上方的小分组字。
    private func tileLabel(_ title: String) -> some View {
        Text(title.tweakBoxLocalized)
            .font(TweakBoxTheme.captionFont)
            .foregroundStyle(TweakBoxTheme.secondaryText)
            .padding(.leading, 6)
    }

    private func toggleRow(icon: String, title: String, subtitle: String,
                           isOn: Binding<Bool>) -> some View {
        TweakBoxListRow(icon: icon, title: title.tweakBoxLocalized,
                        subtitle: subtitle.tweakBoxLocalized, options: .init(style: .group), trailing: {
            Toggle("", isOn: isOn)
                .labelsHidden()
                .tweakBoxGlassToggle()
                .onChange(of: isOn.wrappedValue) { _ in TweakBoxHaptics.selection() }
        })
    }

    private func group<Content: View>(_ title: String,
                                      @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            TweakBoxSectionTitle(title)
            TweakBoxGlassGroupCard { content() }
        }
    }

    private func row(icon: String, title: String, subtitle: String, chevron: Bool) -> some View {
        TweakBoxListRow(icon: icon, title: title.tweakBoxLocalized,
                        subtitle: subtitle.tweakBoxLocalized, options: .init(style: .group), trailing: {
            if chevron { TweakBoxChevron() }
        })
    }
}

// MARK: - UIKit 页面宿主

struct TweakBoxStorageHostView: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIViewController {
        TweakBoxStorageController()
    }
    func updateUIViewController(_ vc: UIViewController, context: Context) {}
}
