// TweakBox 入口：文件、项目、设置三个 Tab，离线插件开发。
import SwiftUI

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

/// 语言：默认中文，手动切换中文 / English，不跟随系统。
enum TweakBoxLanguageOption: String, CaseIterable, Identifiable {
    case chinese = "zh-Hans"
    case english = "en"

    var id: String { rawValue }
    /// 选项名用各自语言显示，两种界面下都认得。
    var title: String { self == .chinese ? "中文" : "English" }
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

@main
struct TweakBoxApp: App {
    @AppStorage("TweakBoxAppearance") private var appearanceRaw = TweakBoxAppearance.system.rawValue
    @AppStorage("TweakBoxLanguage") private var languageRaw = TweakBoxLanguageOption.chinese.rawValue
    @State private var selection: TweakBoxTab = .files

    init() { TweakBoxTheme.configureNavigationBarAppearance() }

    var body: some Scene {
        WindowGroup {
            TabView(selection: $selection) {
                NavigationStack { TweakBoxFileManagerView() }
                    .tag(TweakBoxTab.files)
                    .toolbar(.hidden, for: .tabBar)
                TweakBoxProjectsTabView()
                    .tag(TweakBoxTab.projects)
                    .toolbar(.hidden, for: .tabBar)
                NavigationStack { TweakBoxSettingsView() }
                    .tag(TweakBoxTab.settings)
                    .toolbar(.hidden, for: .tabBar)
            }
            // 悬浮胶囊底栏走 safeAreaInset：内容自动底部留白防遮挡，
            // 页面内多选底栏等工具栏叠在胶囊上方，互不冲突。
            .safeAreaInset(edge: .bottom, spacing: 0) {
                TweakBoxFloatingTabBar(selection: $selection)
            }
            .tint(TweakBoxTheme.accent)
            .preferredColorScheme(TweakBoxAppearance(rawValue: appearanceRaw)?.colorScheme)
            .environment(\.locale, Locale(identifier: languageRaw))
            .onOpenURL { TweakBoxIncomingFile.receive($0) }
        }
    }
}

/// 悬浮胶囊底栏：左右留边、全胶囊圆角、液态玻璃材质加淡渐变透色，
/// 选中项胶囊高亮滑动切换。iOS 26 真玻璃，旧系统毛玻璃兜底。
struct TweakBoxFloatingTabBar: View {
    @Binding var selection: TweakBoxTab
    @Namespace private var highlight
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 4) {
            ForEach(TweakBoxTab.allCases, id: \.self) { tab in
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                        selection = tab
                    }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 20))
                        Text(tab.title.tweakBoxLocalized)
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(selection == tab
                                     ? TweakBoxTheme.accent
                                     : Color(.secondaryLabel))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background {
                        if selection == tab {
                            Capsule()
                                .fill(TweakBoxTheme.accent.opacity(scheme == .dark ? 0.28 : 0.16))
                                .matchedGeometryEffect(id: "tabHighlight", in: highlight)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(6)
        .background {
            // 淡渐变透色垫在玻璃材质下面，透过毛玻璃显出来。
            LinearGradient(
                colors: [Color.green.opacity(0.16), Color.pink.opacity(0.12),
                         Color.blue.opacity(0.12)],
                startPoint: .leading, endPoint: .trailing)
            .clipShape(Capsule())
        }
        .tweakBoxGlassCard(radius: 36)
        .shadow(color: .black.opacity(scheme == .dark ? 0.35 : 0.14),
                radius: 18, y: 6)
        .frame(maxWidth: 520)
        .padding(.horizontal, 18)
        .padding(.bottom, 8)
    }
}

/// 设置页：液态玻璃分组大卡片，构建设置在头文件导出之上。
struct TweakBoxSettingsView: View {
    @AppStorage("TweakBoxAppearance") private var appearanceRaw = TweakBoxAppearance.system.rawValue
    @AppStorage("TweakBoxLanguage") private var languageRaw = TweakBoxLanguageOption.chinese.rawValue
    @AppStorage("TweakBoxBackgroundRun") private var backgroundRun = true
    @AppStorage("TweakBoxTaskNotifications") private var taskNotifications = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                group("插件开发") {
                    NavigationLink { TweakBoxBuildPreferencesView() } label: {
                        row(icon: "hammer", title: "构建设置",
                            subtitle: "SDK、优化等级与打包方式", chevron: true)
                    }
                    divider
                    NavigationLink {
                        TweakBoxClassDumpHostView()
                            .navigationTitle("头文件导出")
                            .navigationBarTitleDisplayMode(.inline)
                    } label: {
                        row(icon: "doc.text.magnifyingglass", title: "头文件导出",
                            subtitle: "从 IPA / Mach-O 导出 class-dump 头文件", chevron: true)
                    }
                    divider
                    NavigationLink {
                        TweakBoxStorageHostView()
                            .navigationTitle("存储空间")
                            .navigationBarTitleDisplayMode(.inline)
                    } label: {
                        row(icon: "internaldrive", title: "存储空间",
                            subtitle: "SDK、项目与缓存占用", chevron: true)
                    }
                }
                group("通用") {
                    NavigationLink { TweakBoxAppearanceSettingsView() } label: {
                        row(icon: "paintpalette", title: "界面设置",
                            subtitle: TweakBoxAppearance(rawValue: appearanceRaw)?.title ?? "跟随系统",
                            chevron: true)
                    }
                    divider
                    NavigationLink { TweakBoxLanguageSettingsView() } label: {
                        row(icon: "globe", title: "语言",
                            subtitle: TweakBoxLanguageOption(rawValue: languageRaw)?.title ?? "中文",
                            chevron: true)
                    }
                    divider
                    toggleRow(icon: "moon.zzz", title: "后台运行",
                              subtitle: "编译、解压、压缩、导出切后台继续", isOn: $backgroundRun)
                    divider
                    toggleRow(icon: "bell", title: "任务通知",
                              subtitle: taskNotifications && !backgroundRun
                                  ? "后台运行已关闭，切后台后任务暂停，通知会延迟"
                                  : "长任务完成或失败时通知", isOn: $taskNotifications)
                    divider
                    row(icon: "shippingbox", title: "SDK",
                        subtitle: "iOS 26.0（已预置，离线可用）", chevron: false)
                }
            }
            .padding(.horizontal, TweakBoxTheme.pageInset)
            .padding(.vertical, 12)
            .frame(maxWidth: TweakBoxTheme.contentMaxWidth)
            .frame(maxWidth: .infinity)
        }
        .background(TweakBoxGlassBackground())
        .tweakBoxLargeTitle("设置")
        .onChange(of: taskNotifications) { _, on in
            if on { TweakBoxRequestNotificationAuthorization() }
        }
    }

    private func toggleRow(icon: String, title: String, subtitle: String,
                           isOn: Binding<Bool>) -> some View {
        HStack(spacing: TweakBoxTheme.rowSpacing) {
            TweakBoxIconBadge(icon)
            VStack(alignment: .leading, spacing: 2) {
                Text(title.tweakBoxLocalized)
                    .font(TweakBoxTheme.titleFont)
                    .foregroundStyle(TweakBoxTheme.primaryText)
                Text(subtitle.tweakBoxLocalized)
                    .font(TweakBoxTheme.secondaryFont)
                    .foregroundStyle(TweakBoxTheme.secondaryText)
            }
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .tint(TweakBoxTheme.accent)
        }
        .padding(.horizontal, TweakBoxTheme.cardPadding)
        .padding(.vertical, 12)
    }

    private var divider: some View {
        Divider().padding(.leading, 68)
    }

    private func group<Content: View>(_ title: String,
                                      @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.tweakBoxLocalized)
                .font(TweakBoxTheme.bodyFont.weight(.semibold))
                .foregroundStyle(TweakBoxTheme.secondaryText)
                .padding(.leading, 6)
            VStack(spacing: 0) { content() }
                .padding(.vertical, 6)
                .tweakBoxGlassCard()
        }
    }

    private func row(icon: String, title: String, subtitle: String, chevron: Bool) -> some View {
        HStack(spacing: TweakBoxTheme.rowSpacing) {
            TweakBoxIconBadge(icon)
            VStack(alignment: .leading, spacing: 2) {
                Text(title.tweakBoxLocalized)
                    .font(TweakBoxTheme.titleFont)
                    .foregroundStyle(TweakBoxTheme.primaryText)
                Text(subtitle.tweakBoxLocalized)
                    .font(TweakBoxTheme.secondaryFont)
                    .foregroundStyle(TweakBoxTheme.secondaryText)
            }
            Spacer()
            if chevron { TweakBoxChevron() }
        }
        .padding(.horizontal, TweakBoxTheme.cardPadding)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }
}

/// 界面设置子页：分组大卡片内竖着排列跟随系统 / 浅色模式 / 深色模式，选中打勾。
struct TweakBoxAppearanceSettingsView: View {
    @AppStorage("TweakBoxAppearance") private var appearanceRaw = TweakBoxAppearance.system.rawValue

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(Array(TweakBoxAppearance.allCases.enumerated()), id: \.element.id) { index, option in
                    if index > 0 { Divider().padding(.leading, 68) }
                    Button { appearanceRaw = option.rawValue } label: {
                        HStack(spacing: TweakBoxTheme.rowSpacing) {
                            TweakBoxIconBadge(option.icon)
                            Text(option.title.tweakBoxLocalized)
                                .font(TweakBoxTheme.titleFont)
                                .foregroundStyle(TweakBoxTheme.primaryText)
                            Spacer()
                            if appearanceRaw == option.rawValue {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 20))
                                    .foregroundStyle(TweakBoxTheme.accent)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 6)
            .tweakBoxGlassCard()
            .padding(.horizontal, TweakBoxTheme.pageInset)
            .padding(.vertical, 12)
            .frame(maxWidth: TweakBoxTheme.contentMaxWidth)
            .frame(maxWidth: .infinity)
        }
        .background(TweakBoxGlassBackground())
        .navigationTitle("界面设置")
        .navigationBarTitleDisplayMode(.inline)
        .tweakBoxGlassNavigationBar()
    }
}

/// 语言子页：分组大卡片内竖着排列中文 / English，选中打勾，切换即时生效。
struct TweakBoxLanguageSettingsView: View {
    @AppStorage("TweakBoxLanguage") private var languageRaw = TweakBoxLanguageOption.chinese.rawValue

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(Array(TweakBoxLanguageOption.allCases.enumerated()), id: \.element.id) { index, option in
                    if index > 0 { Divider().padding(.leading, 68) }
                    Button {
                        languageRaw = option.rawValue
                        TweakBoxSetLanguage(option.rawValue)
                    } label: {
                        HStack(spacing: TweakBoxTheme.rowSpacing) {
                            TweakBoxIconBadge("globe")
                            Text(option.title)
                                .font(TweakBoxTheme.titleFont)
                                .foregroundStyle(TweakBoxTheme.primaryText)
                            Spacer()
                            if languageRaw == option.rawValue {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 20))
                                    .foregroundStyle(TweakBoxTheme.accent)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 6)
            .tweakBoxGlassCard()
            .padding(.horizontal, TweakBoxTheme.pageInset)
            .padding(.vertical, 12)
            .frame(maxWidth: TweakBoxTheme.contentMaxWidth)
            .frame(maxWidth: .infinity)
        }
        .background(TweakBoxGlassBackground())
        .navigationTitle("语言")
        .navigationBarTitleDisplayMode(.inline)
        .tweakBoxGlassNavigationBar()
    }
}

struct TweakBoxClassDumpHostView: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIViewController {
        TweakBoxClassDumpController()
    }
    func updateUIViewController(_ vc: UIViewController, context: Context) {}
}

struct TweakBoxStorageHostView: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIViewController {
        TweakBoxStorageController()
    }
    func updateUIViewController(_ vc: UIViewController, context: Context) {}
}
