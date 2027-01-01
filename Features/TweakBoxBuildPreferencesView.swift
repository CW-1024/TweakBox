// TweakBox 构建设置：软件设置里全局生效，打包开关联动。
// 编译 SDK 固定 iOS 26.0、最低系统固定 iOS 15.0，不提供选择。
import SwiftUI

/// 构建设置：全局配置，对所有项目生效。
struct TweakBoxBuildPreferencesView: View {
    @TweakBoxLanguageWatch private var languageWatch

    @State private var cxxStandard = "gnu++17"
    @State private var exportDylib = true
    @State private var exportDeb = true
    @State private var schemes: Set<String> = ["rootless"]
    @State private var debPattern = ""
    @State private var dylibPattern = ""
    @State private var errorMessage: String?
    @State private var showCxxPicker = false
    @State private var loaded = false
    @FocusState private var focusedPattern: PatternKind?

    enum PatternKind {
        case deb, dylib
    }


    var body: some View {
        ScrollViewReader { proxy in
            settingsScroll
                .background(TweakBoxGlassBackground())
                .tweakBoxGlassNavigationBar(title: "构建设置")
                .fullScreenCover(isPresented: $showCxxPicker) { cxxPicker }
                .tweakBoxMessageDialog(title: "保存失败", message: $errorMessage)
                .onChange(of: focusedPattern) { new in
                    // 失焦时去掉首尾空白并保存；聚焦时滚动到输入框，避免键盘遮挡。
                    if new == nil { trimPattern(.deb); trimPattern(.dylib) }
                    if let new {
                        // 等键盘动画完成再滚动，否则有时仍被键盘遮挡。
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            withAnimation { proxy.scrollTo(new, anchor: .center) }
                        }
                    }
                }
                .onChange(of: debPattern) { _ in if loaded { save() } }
                .onChange(of: dylibPattern) { _ in if loaded { save() } }
                .onAppear { load() }
        }
    }

    // MARK: - 页面分组

    private var settingsScroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                compileGroup
                outputGroup
                schemeGroup
                patternGroup
                // 聚焦模板输入时留出键盘高度，确保能滚到键盘上方。
                if focusedPattern != nil { Color.clear.frame(height: 320) }
            }
            .padding(.horizontal, TweakBoxTheme.pageInset)
            .padding(.vertical, 10)
            .frame(maxWidth: TweakBoxTheme.contentMaxWidth)
            .frame(maxWidth: .infinity)
        }
    }

    private var compileGroup: some View {
        group("编译",
              footer: "编译 SDK 固定 iOS 26.0，最低系统固定 iOS 15.0。新 API 请用 @available 判断。SDK 26 的 C++ 使用 Clang 14 兼容标准库头文件。") {
            valueRow(icon: "chevron.left.forwardslash.chevron.right", title: "C++ 标准", value: cxxStandard) { showCxxPicker = true }
        }
    }

    private var outputGroup: some View {
        group("构建产物", footer: "dylib 是可单独导出的动态库；deb 是包含动态库的安装包。至少选择一项。") {
            toggleRow(icon: "shippingbox", "动态库 (.dylib)", isOn: exportDylibBinding)
                .onChange(of: exportDylib) { _ in outputChanged() }
            TweakBoxGlassDivider()
            toggleRow(icon: "archivebox", "Debian 包 (.deb)", isOn: exportDebBinding)
                .onChange(of: exportDeb) { _ in outputChanged() }
        }
    }

    /// 产物开关：至少保留一项开启，关掉最后一项不生效。
    private var exportDylibBinding: Binding<Bool> {
        Binding(get: { exportDylib },
                set: { if $0 || exportDeb { exportDylib = $0 } })
    }

    private var exportDebBinding: Binding<Bool> {
        Binding(get: { exportDeb },
                set: { if $0 || exportDylib { exportDeb = $0 } })
    }

    private var schemeGroup: some View {
        group("DEB 类型", footer: "开启 deb 后启用包类型，首次开启默认无根。可同时构建多种包。") {
            schemeTiles
        }
    }

    private var schemeTiles: some View {
        HStack(spacing: 10) {
            ForEach(TweakBoxBuildPreferencesView.schemeRows, id: \.id) { row in
                schemeTile(row)
            }
        }
        .padding(.vertical, 2)
    }

    private func schemeTile(_ row: (id: String, label: String)) -> some View {
        Button {
            TweakBoxHaptics.selection()
            if schemes.contains(row.id) {
                if schemes.count > 1 { schemes.remove(row.id) } else { return }
            } else { schemes.insert(row.id) }
            save()
        } label: {
            TweakBoxOptionTile(
                icon: "shippingbox",
                title: String(row.label.tweakBoxLocalized
                    .split(separator: "·").first ?? "")
                    .trimmingCharacters(in: .whitespaces),
                subtitle: String(row.label.tweakBoxLocalized
                    .split(separator: "·").last ?? "")
                    .trimmingCharacters(in: .whitespaces),
                selected: schemes.contains(row.id))
        }
        .buttonStyle(.plain)
        .disabled(!exportDeb)
        .opacity(!exportDeb ? 0.45 : 1)
    }

    private var patternGroup: some View {
        group("命名配置",
              footer: "预览使用示例元数据和本次打开设置的时间。支持 {name}、{product}、{version}、{platform}（iphoneos）、{packageArch}（arm / arm64 / arm64e）、{scheme}（rootless / rootful / roothide）、{arch}（CPU）、{date}、{time}、{package}、{author}。自动添加扩展名；DEB 重名时追加编号；独立 dylib 仅导出一个（首个所选包类型）。") {
            patternRow(kind: .deb, title: "Debian 包 (.deb)")
                .disabled(!exportDeb).opacity(exportDeb ? 1 : 0.45)
            TweakBoxGlassDivider()
            patternRow(kind: .dylib, title: "动态库 (.dylib)")
                .disabled(!exportDylib).opacity(exportDylib ? 1 : 0.45)
        }
    }

    // MARK: - C++ 标准选择页

    private var cxxPicker: some View {
        NavigationStack {
            cxxPickerScroll
                .background(TweakBoxGlassBackground())
                .tweakBoxGlassNavigationBar(title: "C++ 标准")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消".tweakBoxLocalized) { showCxxPicker = false }.tweakBoxGlassBarTextButton()
                    }
                }
        }
        .tweakBoxGlassFullScreen()
    }

    private var cxxPickerScroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                TweakBoxSectionTitle("C++ 标准")
                TweakBoxGlassGroupCard { cxxGrid }
                Text("GNU 方言支持 typeof 等扩展；项目中的显式 Makefile -std 设置优先导入。".tweakBoxLocalized)
                    .font(TweakBoxTheme.captionFont)
                    .foregroundStyle(TweakBoxTheme.secondaryText)
                    .padding(.horizontal, 6)
            }
            .padding(.horizontal, TweakBoxTheme.pageInset)
            .padding(.vertical, 12)
        }
    }

    private var cxxGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10),
                            GridItem(.flexible(), spacing: 10),
                            GridItem(.flexible(), spacing: 10)],
                  spacing: 10) {
            ForEach(cxxChoices, id: \.label) { choice in
                cxxTile(choice)
            }
        }
    }

    private func cxxTile(_ choice: (label: String, value: String)) -> some View {
        Button {
            TweakBoxHaptics.selection()
            pickCxxStandard(choice.value)
            showCxxPicker = false
        } label: {
            TweakBoxOptionTile(
                icon: "chevron.left.forwardslash.chevron.right",
                title: choice.label.tweakBoxLocalized,
                selected: choice.value == cxxStandard)
        }
        .buttonStyle(.plain)
    }

    // MARK: - 设置行

    private func valueRow(icon: String, title: String, value: String,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            TweakBoxListRow(icon: icon, title: title.tweakBoxLocalized, options: .init(style: .group, verticalPadding: 9)) {
                Text(value)
                    .font(TweakBoxTheme.bodyFont)
                    .foregroundStyle(TweakBoxTheme.secondaryText)
                TweakBoxChevron()
            }
        }
        .buttonStyle(.plain)
    }

    /// 设置分组：小标题加大圆角玻璃组卡，说明在卡下。
    private func group<Content: View>(_ title: String, footer: String,
                                      @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            TweakBoxSectionTitle(title)
            TweakBoxGlassGroupCard { content() }
            Text(footer.tweakBoxLocalized)
                .font(TweakBoxTheme.captionFont)
                .foregroundStyle(TweakBoxTheme.secondaryText)
                .padding(.horizontal, 6)
        }
    }

    private func toggleRow(icon: String, _ title: String, isOn: Binding<Bool>) -> some View {
        TweakBoxListRow(icon: icon, title: title.tweakBoxLocalized, options: .init(style: .group, verticalPadding: 9)) {
            Toggle("", isOn: isOn).labelsHidden().tweakBoxGlassToggle()
                .onChange(of: isOn.wrappedValue) { _ in TweakBoxHaptics.selection() }
        }
    }

    static let schemeRows: [(id: String, label: String)] = [
        ("rootless", "无根 · iphoneos-arm64"),
        ("rootful", "有根 · iphoneos-arm"),
        ("roothide", "隐根 · iphoneos-arm64e"),
    ]

    /// 产物文件名模板：框内直接输入，预览实时更新，输入即自动保存；
    /// 键盘回车键为「完成」，点完成收键盘（失焦去空白保存）。
    private func patternRow(kind: PatternKind, title: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.tweakBoxLocalized)
                .font(TweakBoxTheme.secondaryFont.weight(.semibold))
                .foregroundStyle(TweakBoxTheme.secondaryText)
            TextField("", text: kind == .deb ? $debPattern : $dylibPattern,
                      prompt: Text(placeholder(for: kind))
                          // prompt 要 Text，foregroundStyle 的 Text 版是 iOS 17+，
                          // 部署目标 iOS 16 用 foregroundColor。
                          .foregroundColor(TweakBoxTheme.secondaryText))
                .font(TweakBoxTheme.codeFont)
                .foregroundStyle(TweakBoxTheme.primaryText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .focused($focusedPattern, equals: kind)
                .onSubmit { focusedPattern = nil }
                .tweakBoxGlassField()
            Text(preview(for: kind))
                .font(TweakBoxTheme.captionFont)
                .foregroundStyle(TweakBoxTheme.secondaryText)
        }
        .padding(.horizontal, 6).padding(.vertical, 9)
        .id(kind)
    }

    private func trimPattern(_ kind: PatternKind) {
        if kind == .deb {
            debPattern = debPattern.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            dylibPattern = dylibPattern.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        save()
    }

    private func placeholder(for kind: PatternKind) -> String {
        kind == .deb ? "{name}_{version}_{architecture}" : "{name}"
    }

    // MARK: - C++ 标准选择

    /// C++ 标准选项。
    private var cxxChoices: [(label: String, value: String)] {
        ["c++14", "gnu++14", "c++17", "gnu++17", "c++20", "gnu++20"]
            .map { (label: $0, value: $0) }
    }

    private func pickCxxStandard(_ value: String) {
        cxxStandard = value
        save()
    }

    // MARK: - 读取与保存

    private func load() {
        let defaults = UserDefaults.standard
        cxxStandard = defaults.string(forKey: "TweakBoxCxxStandard") ?? "gnu++17"
        exportDeb = defaults.object(forKey: "TweakBoxPackageEnabled") as? Bool ?? true
        exportDylib = defaults.object(forKey: "TweakBoxExportDylib") as? Bool ?? true
        if !exportDeb, !exportDylib { exportDylib = true }
        schemes = Set(defaults.stringArray(forKey: "TweakBoxPackageSchemes") ?? ["rootless"])
        if schemes.isEmpty { schemes = ["rootless"] }
        debPattern = defaults.string(forKey: "TweakBoxOutputPattern-deb") ?? "{name}_{version}_{architecture}"
        dylibPattern = defaults.string(forKey: "TweakBoxOutputPattern-dylib") ?? "{name}"
        loaded = true
    }

    private func outputChanged() {
        // 最后一个开启的产物开关已禁用，无法全关；此处只做联动保存。
        if exportDeb, schemes.isEmpty { schemes = ["rootless"] }
        save()
    }

    private func save() {
        let defaults = UserDefaults.standard
        defaults.set(cxxStandard, forKey: "TweakBoxCxxStandard")
        defaults.set(exportDeb, forKey: "TweakBoxPackageEnabled")
        defaults.set(exportDylib, forKey: "TweakBoxExportDylib")
        defaults.set(Array(schemes), forKey: "TweakBoxPackageSchemes")
        defaults.set(debPattern, forKey: "TweakBoxOutputPattern-deb")
        defaults.set(dylibPattern, forKey: "TweakBoxOutputPattern-dylib")
    }

    // MARK: - 模板预览

    private func preview(for kind: PatternKind) -> String {
        let pattern = (kind == .deb ? debPattern : dylibPattern)
        let template = pattern.isEmpty ? placeholder(for: kind) : pattern
        let name = "我的插件".tweakBoxLocalized
        let product = "MyTweak"
        let version = "1.2.3"
        let now = Date()
        let dateFmt = DateFormatter(); dateFmt.dateFormat = "yyyyMMdd"
        let timeFmt = DateFormatter(); timeFmt.dateFormat = "HHmmss"
        let scheme = schemes.sorted().first ?? "rootless"
        let arch = scheme == "rootful" ? "arm" : scheme == "roothide" ? "arm64e" : "arm64"
        var result = template
        for (key, value) in [("{name}", name), ("{product}", product),
                             ("{version}", version), ("{platform}", "iphoneos"),
                             ("{packageArch}", arch), ("{scheme}", scheme),
                             ("{arch}", arch), ("{date}", dateFmt.string(from: now)),
                             ("{time}", timeFmt.string(from: now)),
                             ("{package}", "com.example.\(product.lowercased())"),
                             ("{author}", "DD"), ("{architecture}", arch)] {
            result = result.replacingOccurrences(of: key, with: value)
        }
        return result + (kind == .deb ? ".deb" : ".dylib")
    }

}

