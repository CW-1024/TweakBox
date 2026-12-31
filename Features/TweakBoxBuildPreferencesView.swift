// TweakBox 构建设置：全局默认与项目覆盖，打包开关联动。
// 编译 SDK 固定 iOS 26.0、最低系统固定 iOS 15.0，不提供选择。
import SwiftUI

/// 构建设置：project 为 nil 时编辑全局默认，否则编辑该项目的覆盖配置。
struct TweakBoxBuildPreferencesView: View {
    let project: TweakBoxProject?

    init(project: TweakBoxProject? = nil) { self.project = project }

    @State private var cxxStandard = "gnu++17"
    @State private var exportDylib = true
    @State private var exportDeb = true
    @State private var schemes: Set<String> = ["rootless"]
    @State private var debPattern = ""
    @State private var dylibPattern = ""
    @State private var inheritOutput = false
    @State private var inheritSchemes = false
    @State private var errorMessage: String?
    @State private var showCxxPicker = false
    @State private var loaded = false
    @FocusState private var focusedPattern: PatternKind?

    enum PatternKind {
        case deb, dylib
    }

    private var isGlobal: Bool { project == nil }

    private var effective: [String: Any] {
        let defaults = UserDefaults.standard
        var base: [String: Any] = [
            "cxxStandard": defaults.string(forKey: "TweakBoxCxxStandard") ?? "gnu++17",
            "package": defaults.object(forKey: "TweakBoxPackageEnabled") as? Bool ?? true,
            "exportDylib": defaults.object(forKey: "TweakBoxExportDylib") as? Bool ?? true,
            "packageSchemes": defaults.stringArray(forKey: "TweakBoxPackageSchemes") ?? ["rootless"],
            "outputPattern-deb": defaults.string(forKey: "TweakBoxOutputPattern-deb") ?? "{name}_{version}_{architecture}",
            "outputPattern-dylib": defaults.string(forKey: "TweakBoxOutputPattern-dylib") ?? "{name}",
        ]
        if let project {
            for (key, value) in TweakBoxProjectStore.manifest(at: project.root) { base[key] = value }
        }
        return base
    }

    var body: some View {
        ScrollViewReader { proxy in
            settingsScroll
                .background(TweakBoxGlassBackground())
                .tweakBoxGlassNavigationBar()
                .navigationTitle((project == nil ? "构建设置" : "项目构建设置").tweakBoxLocalized)
                .navigationBarTitleDisplayMode(.inline)
                .fullScreenCover(isPresented: $showCxxPicker) { cxxPicker }
                .tweakBoxMessageDialog(title: "保存失败", message: $errorMessage)
                // 模板输入完成条自绘悬浮，不用系统键盘工具条（其底色无法隐藏）；
                // safeAreaInset 随键盘升降，聚焦任一模板框时出现，切换焦点不闪烁。
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if focusedPattern != nil { patternDoneBar }
                }
                .animation(.easeInOut(duration: 0.25), value: focusedPattern == nil)
                .onChange(of: focusedPattern) { new in
                    // 失焦时去掉首尾空白并保存；聚焦时滚动到输入框，避免键盘遮挡。
                    if new == nil { trimPattern(.deb); trimPattern(.dylib) }
                    if let new {
                        withAnimation { proxy.scrollTo(new, anchor: .center) }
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
            if project != nil {
                toggleRow(icon: "arrow.triangle.branch", "输出跟随全局", isOn: $inheritOutput)
                    .onChange(of: inheritOutput) { _ in applyOutputInheritance() }
                TweakBoxGlassDivider()
            }
            toggleRow(icon: "shippingbox", "动态库 (.dylib)", isOn: exportDylibBinding)
                .onChange(of: exportDylib) { _ in outputChanged() }
                .disabled(inheritOutput)
            TweakBoxGlassDivider()
            toggleRow(icon: "archivebox", "Debian 包 (.deb)", isOn: exportDebBinding)
                .onChange(of: exportDeb) { _ in outputChanged() }
                .disabled(inheritOutput)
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
        group("DEB 类型 · 可多选", footer: "开启 deb 后启用包类型，首次开启默认无根。可同时构建多种包。") {
            if project != nil {
                toggleRow(icon: "arrow.triangle.branch", "包类型跟随全局", isOn: $inheritSchemes)
                    .onChange(of: inheritSchemes) { on in
                        if on {
                            schemes = Set((UserDefaults.standard.stringArray(forKey: "TweakBoxPackageSchemes") ?? ["rootless"]))
                            if schemes.isEmpty { schemes = ["rootless"] }
                        }
                        save()
                    }
                    .disabled(!exportDeb)
                TweakBoxGlassDivider()
            }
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
                title: String(row.label.split(separator: "·").first ?? "")
                    .trimmingCharacters(in: .whitespaces).tweakBoxLocalized,
                subtitle: String(row.label.split(separator: "·").last ?? "")
                    .trimmingCharacters(in: .whitespaces),
                selected: schemes.contains(row.id))
        }
        .buttonStyle(.plain)
        .disabled(!exportDeb || inheritSchemes)
        .opacity(!exportDeb || inheritSchemes ? 0.45 : 1)
    }

    private var patternGroup: some View {
        group("自定义产物昵称 / 文件名模板",
              footer: "留空跟随全局。预览使用本项目元数据和本次打开设置的时间。支持 {name}、{product}、{version}、{platform}（iphoneos）、{packageArch}（arm / arm64 / arm64e）、{scheme}（rootless / rootful / roothide）、{arch}（CPU）、{date}、{time}、{package}、{author}。自动添加扩展名；DEB 重名时追加编号；独立 dylib 仅导出一个（首个所选包类型）。") {
            patternRow(kind: .deb, title: "Debian 包 (.deb)", pattern: debPattern)
                .disabled(!exportDeb).opacity(exportDeb ? 1 : 0.45)
            TweakBoxGlassDivider()
            patternRow(kind: .dylib, title: "动态库 (.dylib)", pattern: dylibPattern)
                .disabled(!exportDylib).opacity(exportDylib ? 1 : 0.45)
        }
    }

    /// 模板输入完成条：与编辑器符号条同款悬浮玻璃胶囊
    /// （左右留边 18、高 44、圆角 22、栏体渐变加毛玻璃加细白描边加投影），
    /// 浮在键盘上方，完成在右侧，点击收键盘并保存（失焦去空白保存）。
    private var patternDoneBar: some View {
        HStack {
            Spacer()
            Button("完成") { focusedPattern = nil }
                .tweakBoxGlassBarTextButton(prominent: true)
        }
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .padding(.vertical, 4)
        .tweakBoxGlassBarSurface(radius: 22)
        .padding(.horizontal, 18)
        .padding(.top, 4)
        .padding(.bottom, 8)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    // MARK: - C++ 标准选择页

    private var cxxPicker: some View {
        NavigationStack {
            cxxPickerScroll
                .background(TweakBoxGlassBackground())
                .tweakBoxGlassNavigationBar()
                .navigationTitle("C++ 标准".tweakBoxLocalized)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { showCxxPicker = false }.tweakBoxGlassBarTextButton()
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

    private func cxxTile(_ choice: (label: String, value: String?)) -> some View {
        Button {
            TweakBoxHaptics.selection()
            pickCxxStandard(choice.value)
            showCxxPicker = false
        } label: {
            TweakBoxOptionTile(
                icon: "chevron.left.forwardslash.chevron.right",
                title: choice.label.tweakBoxLocalized,
                selected: isCxxChoiceSelected(choice.value))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 设置行

    private func valueRow(icon: String, title: String, value: String,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            TweakBoxListRow(icon: icon, title: title.tweakBoxLocalized,
                            style: .group, verticalPadding: 9) {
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
        TweakBoxListRow(icon: icon, title: title.tweakBoxLocalized,
                        style: .group, verticalPadding: 9) {
            Toggle("", isOn: isOn).labelsHidden().tweakBoxGlassToggle()
                .onChange(of: isOn.wrappedValue) { _ in TweakBoxHaptics.selection() }
        }
    }

    static let schemeRows: [(id: String, label: String)] = [
        ("rootless", "无根 · iphoneos-arm64"),
        ("rootful", "有根 · iphoneos-arm"),
        ("roothide", "隐根 · iphoneos-arm64e"),
    ]

    /// 产物文件名模板：框内直接输入，预览实时更新，输入即自动保存。
    private func patternRow(kind: PatternKind, title: String, pattern: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.tweakBoxLocalized)
                .font(TweakBoxTheme.secondaryFont.weight(.semibold))
                .foregroundStyle(TweakBoxTheme.secondaryText)
            TextField("", text: kind == .deb ? $debPattern : $dylibPattern,
                      prompt: Text(placeholder(for: kind))
                          // prompt 要 Text，foregroundStyle 的 Text 版是 iOS 17+，
                          // 部署目标 iOS 16 用 foregroundColor。
                          .foregroundColor(TweakBoxTheme.secondaryText),
                      axis: .vertical)
                .font(TweakBoxTheme.codeFont)
                .foregroundStyle(TweakBoxTheme.primaryText)
                .lineLimit(2)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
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

    /// C++ 标准选项；项目可跟随全局（value 为 nil 清除覆盖）。
    private var cxxChoices: [(label: String, value: String?)] {
        var rows: [(String, String?)] = []
        if project != nil { rows.append(("跟随全局（gnu++17）", nil)) }
        for value in ["c++14", "gnu++14", "c++17", "gnu++17", "c++20", "gnu++20"] {
            rows.append((value, value))
        }
        return rows
    }

    private func isCxxChoiceSelected(_ value: String?) -> Bool {
        // 跟随全局瓷砖：项目未写覆盖键时选中。
        guard let value else {
            guard let project else { return false }
            return TweakBoxProjectStore.manifest(at: project.root)["cxxStandard"] == nil
        }
        return value == cxxStandard
    }

    private func pickCxxStandard(_ value: String?) {
        // value 为 nil 表示跟随全局：清除项目覆盖。
        if value == nil, let project {
            updateManifest(project) { $0.removeValue(forKey: "cxxStandard") }
            load()
            return
        }
        guard let value else { return }
        cxxStandard = value
        save()
    }

    // MARK: - 读取与保存

    private func load() {
        let eff = effective
        cxxStandard = eff["cxxStandard"] as? String ?? "gnu++17"
        exportDeb = eff["package"] as? Bool ?? true
        exportDylib = eff["exportDylib"] as? Bool ?? true
        if !exportDeb, !exportDylib { exportDylib = true }
        schemes = Set((eff["packageSchemes"] as? [String]) ?? ["rootless"])
        if schemes.isEmpty { schemes = ["rootless"] }
        if let project {
            let manifest = TweakBoxProjectStore.manifest(at: project.root)
            debPattern = manifest["outputPattern-deb"] as? String ?? ""
            dylibPattern = manifest["outputPattern-dylib"] as? String ?? ""
            inheritOutput = manifest["package"] == nil && manifest["exportDylib"] == nil
            inheritSchemes = manifest["packageSchemes"] == nil && manifest["packageScheme"] == nil
        } else {
            debPattern = eff["outputPattern-deb"] as? String ?? ""
            dylibPattern = eff["outputPattern-dylib"] as? String ?? ""
        }
        loaded = true
    }

    private func outputChanged() {
        // 最后一个开启的产物开关已禁用，无法全关；此处只做联动保存。
        if exportDeb, schemes.isEmpty { schemes = ["rootless"] }
        save()
    }

    private func applyOutputInheritance() {
        if inheritOutput, let project {
            updateManifest(project) {
                $0.removeValue(forKey: "package")
                $0.removeValue(forKey: "exportDylib")
            }
            load()
        } else {
            save()
        }
    }

    private func updateManifest(_ project: TweakBoxProject,
                                _ mutate: (inout [String: Any]) -> Void) {
        do { try TweakBoxProjectStore.updateManifest(at: project.root, mutate) }
        catch { errorMessage = error.localizedDescription }
    }

    private func save() {
        if isGlobal {
            let defaults = UserDefaults.standard
            // SDK 与最低系统已固定，旧版本写入的选择键一并清掉。
            defaults.removeObject(forKey: "TweakBoxSDKVersion")
            defaults.removeObject(forKey: "TweakBoxDeploymentTarget")
            defaults.set(cxxStandard, forKey: "TweakBoxCxxStandard")
            defaults.set(exportDeb, forKey: "TweakBoxPackageEnabled")
            defaults.set(exportDylib, forKey: "TweakBoxExportDylib")
            defaults.set(Array(schemes), forKey: "TweakBoxPackageSchemes")
            defaults.set(debPattern, forKey: "TweakBoxOutputPattern-deb")
            defaults.set(dylibPattern, forKey: "TweakBoxOutputPattern-dylib")
            return
        }
        guard let project else { return }
        // 保存前校验包类型非空（合法值由开关保证）。
        if exportDeb, schemes.isEmpty {
            errorMessage = "packageSchemes 至少选择一项".tweakBoxLocalized
            return
        }
        updateManifest(project) { manifest in
            // SDK 与最低系统已固定，旧项目配置里的选择键一并清掉。
            manifest.removeValue(forKey: "sdkVersion")
            manifest.removeValue(forKey: "deploymentTarget")
            if !inheritOutput {
                manifest["package"] = exportDeb
                manifest["exportDylib"] = exportDylib
            }
            if !inheritSchemes {
                manifest["packageSchemes"] = Array(schemes)
            } else {
                manifest.removeValue(forKey: "packageSchemes")
            }
            if debPattern.isEmpty { manifest.removeValue(forKey: "outputPattern-deb") }
            else { manifest["outputPattern-deb"] = debPattern }
            if dylibPattern.isEmpty { manifest.removeValue(forKey: "outputPattern-dylib") }
            else { manifest["outputPattern-dylib"] = dylibPattern }
        }
    }

    // MARK: - 模板预览

    private func preview(for kind: PatternKind) -> String {
        let pattern = (kind == .deb ? debPattern : dylibPattern)
        let template = pattern.isEmpty ? placeholder(for: kind) : pattern
        let name = project.map { TweakBoxProjectStore.displayName(at: $0.root) } ?? "我的插件"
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

