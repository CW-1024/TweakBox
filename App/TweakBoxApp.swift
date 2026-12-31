// TweakBox 入口：文件、项目、设置三个 Tab，离线插件开发。
import SwiftUI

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

/// 语言：默认跟随系统，也可手动切换中文 / English。
/// 跟随系统时按系统语言偏好匹配：中文显示中文，其他显示英文。
enum TweakBoxLanguageOption: String, CaseIterable, Identifiable {
    case system
    case chinese = "zh-Hans"
    case english = "en"

    var id: String { rawValue }
    /// 跟随系统用当前界面语言显示；中文 / English 用各自语言显示。
    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .chinese: return "中文"
        case .english: return "English"
        }
    }
    var icon: String {
        switch self {
        case .system: return "globe"
        case .chinese: return "character"
        case .english: return "textformat.abc"
        }
    }
    /// 实际生效的语言标识：跟随系统时取系统偏好里第一个中文或英文。
    var effectiveLocaleIdentifier: String {
        switch self {
        case .chinese, .english: return rawValue
        case .system:
            for language in Locale.preferredLanguages {
                if language.hasPrefix("zh") { return "zh-Hans" }
                if language.hasPrefix("en") { return "en" }
            }
            return "en"
        }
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
    case buildPreferences, classDump, storage, appearance, language
}

// MARK: - App 入口

@main
struct TweakBoxApp: App {
    @AppStorage("TweakBoxAppearance") private var appearanceRaw = TweakBoxAppearance.system.rawValue
    @AppStorage("TweakBoxLanguage") private var languageRaw = TweakBoxLanguageOption.system.rawValue
    @State private var selection: TweakBoxTab = .files
    /// 三个 Tab 各自的导航 path：点当前 Tab 清空对应 path 回根页。
    @State private var filesPath = NavigationPath()
    @State private var projectsPath = NavigationPath()
    @State private var settingsPath = NavigationPath()
    @StateObject private var overlayState = TweakBoxOverlayState()
    /// 外部打开文件的导入结果提示（成功/失败都反馈，不静默）。
    @State private var incomingMessage: String?

    init() { TweakBoxTheme.configureNavigationBarAppearance() }

    var body: some Scene {
        WindowGroup {
            TabView(selection: $selection) {
                NavigationStack(path: $filesPath) {
                    TweakBoxFileManagerView(path: $filesPath)
                        .navigationDestination(for: URL.self) { url in
                            TweakBoxFileManagerView(directory: url, path: $filesPath)
                        }
                }
                .tweakBoxTabBarInset()
                .tag(TweakBoxTab.files)
                .toolbar(.hidden, for: .tabBar)
                TweakBoxProjectsTabView(path: $projectsPath)
                    .tweakBoxTabBarInset()
                    .tag(TweakBoxTab.projects)
                    .toolbar(.hidden, for: .tabBar)
                NavigationStack(path: $settingsPath) {
                    TweakBoxSettingsView()
                        .navigationDestination(for: TweakBoxSettingsDestination.self) { destination in
                            switch destination {
                            case .buildPreferences:
                                TweakBoxBuildPreferencesView()
                            case .classDump:
                                TweakBoxClassDumpHostView()
                                    .tweakBoxGlassNavigationBar()
                                    .navigationTitle("头文件导出")
                                    .navigationBarTitleDisplayMode(.inline)
                            case .storage:
                                TweakBoxStorageHostView()
                                    .tweakBoxGlassNavigationBar()
                                    .navigationTitle("存储空间")
                                    .navigationBarTitleDisplayMode(.inline)
                            case .appearance:
                                TweakBoxAppearanceSettingsView()
                            case .language:
                                TweakBoxLanguageSettingsView()
                            }
                        }
                }
                .tweakBoxTabBarInset()
                .tag(TweakBoxTab.settings)
                .toolbar(.hidden, for: .tabBar)
            }
            // 悬浮胶囊底栏叠在各 Tab 预留的底部留白里；
            // 自绘菜单/弹窗/HUD 呈现或键盘弹起时隐藏，
            // 不盖菜单底部、不浮在键盘上方。
            .overlay(alignment: .bottom) {
                if !overlayState.hidesTabBar {
                    TweakBoxFloatingTabBar(selection: $selection) { tab in
                        // 点当前 Tab 回该 Tab 主界面。
                        switch tab {
                        case .files: filesPath = NavigationPath()
                        case .projects: projectsPath = NavigationPath()
                        case .settings: settingsPath = NavigationPath()
                        }
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(TweakBoxTheme.glassFade, value: overlayState.hidesTabBar)
            .environmentObject(overlayState)
            .tint(TweakBoxTheme.accent)
            .preferredColorScheme(TweakBoxAppearance(rawValue: appearanceRaw)?.colorScheme)
            .environment(\.locale, Locale(identifier: (TweakBoxLanguageOption(rawValue: languageRaw) ?? .system).effectiveLocaleIdentifier))
            .onOpenURL { url in
                guard url.isFileURL else { return }
                // 切到文件 Tab 并刷新列表（receive 内发通知），
                // 结果明确提示，失败不假装已导入。
                selection = .files
                filesPath = NavigationPath()
                if let received = TweakBoxIncomingFile.receive(url) {
                    incomingMessage = "已导入“%@”，在文件 Tab 查看"
                        .tweakBoxFormat(received.lastPathComponent)
                } else {
                    incomingMessage = "导入“%@”失败"
                        .tweakBoxFormat(url.lastPathComponent)
                }
            }
            .tweakBoxMessageDialog(title: "提示", message: $incomingMessage)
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
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(selection == tab
                                     ? TweakBoxTheme.primaryText
                                     : Color(.secondaryLabel))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background {
                        if selection == tab {
                            Capsule()
                                .fill(Color.primary.opacity(scheme == .dark ? 0.22 : 0.13))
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

/// 设置页：插件开发、编辑器、通用、数据与存储四组。
struct TweakBoxSettingsView: View {
    @AppStorage("TweakBoxAppearance") private var appearanceRaw = TweakBoxAppearance.system.rawValue
    @AppStorage("TweakBoxLanguage") private var languageRaw = TweakBoxLanguageOption.system.rawValue
    @AppStorage("TweakBoxShowHiddenFiles") private var showHiddenFiles = false
    @AppStorage("TweakBoxHaptics") private var haptics = true
    @AppStorage("TweakBoxBackgroundRun") private var backgroundRun = true
    @AppStorage("TweakBoxTaskNotifications") private var taskNotifications = true
    @AppStorage("TweakBoxFont") private var editorFontSize = 14
    @AppStorage("TweakBoxEditorHighlight") private var editorHighlight = true
    @AppStorage("TweakBoxEditorAutoIndent") private var editorAutoIndent = true
    @AppStorage("TweakBoxEditorLineNumbers") private var editorLineNumbers = true
    @AppStorage("TweakBoxEditorAutoDraft") private var editorAutoDraft = true
    @AppStorage("TweakBoxEditorBackup") private var editorBackup = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                group("插件开发") {
                    NavigationLink(value: TweakBoxSettingsDestination.buildPreferences) {
                        row(icon: "hammer", title: "构建设置",
                            subtitle: "SDK、优化等级与打包方式", chevron: true)
                    }
                    TweakBoxGlassDivider()
                    NavigationLink(value: TweakBoxSettingsDestination.classDump) {
                        row(icon: "doc.text.magnifyingglass", title: "头文件导出",
                            subtitle: "从 IPA / Mach-O 导出 class-dump 头文件", chevron: true)
                    }
                    TweakBoxGlassDivider()
                    row(icon: "shippingbox", title: "SDK",
                        subtitle: "iOS 26.0（已预置，离线可用）", chevron: false)
                }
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
                    toggleRow(icon: "doc.badge.clock", title: "草稿自动保存",
                              subtitle: "编辑停顿后存草稿，闪退可恢复", isOn: $editorAutoDraft)
                    TweakBoxGlassDivider()
                    toggleRow(icon: "clock.arrow.circlepath", title: "保存备份",
                              subtitle: "保存前备份原文件，保留最近 5 版", isOn: $editorBackup)
                    TweakBoxGlassDivider()
                    HStack(spacing: TweakBoxTheme.rowSpacing) {
                        TweakBoxSettingsRow(icon: "textformat.size", title: "编辑器字号",
                                            subtitle: "\(editorFontSize == 0 ? 14 : editorFontSize)")
                        // 自绘玻璃步进器，与顶栏按钮同一胶囊效果，
                        // 不用系统灰底 Stepper。
                        HStack(spacing: 0) {
                            Button {
                                TweakBoxHaptics.selection()
                                editorFontSize = max((editorFontSize == 0 ? 14 : editorFontSize) - 1, 10)
                            } label: {
                                Image(systemName: "minus")
                                    .font(.system(size: 15, weight: .semibold))
                                    .frame(width: 44, height: 36)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled((editorFontSize == 0 ? 14 : editorFontSize) <= 10)
                            .opacity((editorFontSize == 0 ? 14 : editorFontSize) <= 10 ? 0.35 : 1)
                            Divider().frame(height: 20)
                            Button {
                                TweakBoxHaptics.selection()
                                editorFontSize = min((editorFontSize == 0 ? 14 : editorFontSize) + 1, 24)
                            } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 15, weight: .semibold))
                                    .frame(width: 44, height: 36)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled((editorFontSize == 0 ? 14 : editorFontSize) >= 24)
                            .opacity((editorFontSize == 0 ? 14 : editorFontSize) >= 24 ? 0.35 : 1)
                        }
                        .foregroundStyle(TweakBoxTheme.primaryText)
                        .tweakBoxGlassCapsule()
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel("编辑器字号".tweakBoxLocalized)
                    }
                    .padding(.trailing, 6)
                }
                group("通用") {
                    NavigationLink(value: TweakBoxSettingsDestination.appearance) {
                        row(icon: "paintpalette", title: "界面设置",
                            subtitle: TweakBoxAppearance(rawValue: appearanceRaw)?.title ?? "跟随系统",
                            chevron: true)
                    }
                    TweakBoxGlassDivider()
                    NavigationLink(value: TweakBoxSettingsDestination.language) {
                        row(icon: "globe", title: "语言",
                            subtitle: TweakBoxLanguageOption(rawValue: languageRaw)?.title ?? "跟随系统",
                            chevron: true)
                    }
                    TweakBoxGlassDivider()
                    toggleRow(icon: "waveform", title: "触感反馈",
                              subtitle: "点按、长按与任务完成时震动", isOn: $haptics)
                    TweakBoxGlassDivider()
                    toggleRow(icon: "eye", title: "显示隐藏文件",
                              subtitle: "文件页显示以 . 开头的文件", isOn: $showHiddenFiles)
                    TweakBoxGlassDivider()
                    toggleRow(icon: "bolt", title: "后台运行",
                              subtitle: "切后台争取继续完成，系统可能挂起长任务", isOn: $backgroundRun)
                    TweakBoxGlassDivider()
                    toggleRow(icon: "bell", title: "任务通知",
                              subtitle: taskNotifications && !backgroundRun
                                  ? "后台运行已关闭，切后台后任务暂停，通知会延迟"
                                  : "长任务完成或失败时通知", isOn: $taskNotifications)
                }
                group("数据与存储") {
                    NavigationLink(value: TweakBoxSettingsDestination.storage) {
                        row(icon: "internaldrive", title: "存储空间",
                            subtitle: "SDK、项目与缓存占用", chevron: true)
                    }
                }
            }
            .padding(.horizontal, TweakBoxTheme.pageInset)
            .padding(.vertical, 10)
            .frame(maxWidth: TweakBoxTheme.contentMaxWidth)
            .frame(maxWidth: .infinity)
        }
        .background(TweakBoxGlassBackground())
        .tweakBoxLargeTitle("设置")
        .onChange(of: taskNotifications) { on in
            if on { TweakBoxRequestNotificationAuthorization() }
        }
    }

    private func toggleRow(icon: String, title: String, subtitle: String,
                           isOn: Binding<Bool>) -> some View {
        HStack(spacing: TweakBoxTheme.rowSpacing) {
            TweakBoxSettingsRow(icon: icon, title: title, subtitle: subtitle)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .tweakBoxGlassToggle()
                .onChange(of: isOn.wrappedValue) { _ in TweakBoxHaptics.selection() }
        }
        .padding(.trailing, 6)
    }

    private func group<Content: View>(_ title: String,
                                      @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            TweakBoxSectionTitle(title)
            TweakBoxGlassGroupCard { content() }
        }
    }

    private func row(icon: String, title: String, subtitle: String, chevron: Bool) -> some View {
        TweakBoxSettingsRow(icon: icon, title: title, subtitle: subtitle, chevron: chevron)
    }
}

/// 单选子页：分组小标题加大圆角玻璃组卡，选项横向平铺瓷砖，
/// 图标在上文字在下，选中灰底加描边，全系统同效果。
private struct TweakBoxOptionListView: View {
    struct Option: Identifiable {
        let id: String
        let icon: String
        let title: String
        let selected: Bool
        let action: () -> Void
    }
    let groupTitle: String
    let options: [Option]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                TweakBoxSectionTitle(groupTitle)
                TweakBoxGlassGroupCard {
                    HStack(spacing: 10) {
                        ForEach(options) { option in
                            Button {
                                TweakBoxHaptics.selection()
                                option.action()
                            } label: {
                                TweakBoxOptionTile(icon: option.icon, title: option.title,
                                                   selected: option.selected)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, TweakBoxTheme.pageInset)
            .padding(.vertical, 10)
            .frame(maxWidth: TweakBoxTheme.contentMaxWidth)
            .frame(maxWidth: .infinity)
        }
        .background(TweakBoxGlassBackground())
        .navigationBarTitleDisplayMode(.inline)
        .tweakBoxGlassNavigationBar()
    }
}

/// 界面设置子页：跟随系统 / 浅色模式 / 深色模式。
struct TweakBoxAppearanceSettingsView: View {
    @AppStorage("TweakBoxAppearance") private var appearanceRaw = TweakBoxAppearance.system.rawValue

    var body: some View {
        TweakBoxOptionListView(groupTitle: "外观", options: TweakBoxAppearance.allCases.map { option in
            .init(id: option.id, icon: option.icon,
                  title: option.title.tweakBoxLocalized,
                  selected: appearanceRaw == option.rawValue) {
                appearanceRaw = option.rawValue
            }
        })
        .navigationTitle("界面设置")
    }
}

/// 语言子页：跟随系统 / 中文 / English，横向三瓷砖，切换即时生效。
struct TweakBoxLanguageSettingsView: View {
    @AppStorage("TweakBoxLanguage") private var languageRaw = TweakBoxLanguageOption.system.rawValue

    var body: some View {
        TweakBoxOptionListView(groupTitle: "语言", options: TweakBoxLanguageOption.allCases.map { option in
            .init(id: option.id, icon: option.icon, title: option.title.tweakBoxLocalized,
                  selected: languageRaw == option.rawValue) {
                languageRaw = option.rawValue
                TweakBoxSetLanguage(option.rawValue)
            }
        })
        .navigationTitle("语言")
    }
}

// MARK: - UIKit 页面宿主

struct TweakBoxClassDumpHostView: UIViewControllerRepresentable {
    var url: URL?
    func makeUIViewController(context: Context) -> UIViewController {
        url.map { TweakBoxClassDumpControllerForURL($0) } ?? TweakBoxClassDumpController()
    }
    func updateUIViewController(_ vc: UIViewController, context: Context) {}
}

struct TweakBoxStorageHostView: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIViewController {
        TweakBoxStorageController()
    }
    func updateUIViewController(_ vc: UIViewController, context: Context) {}
}
