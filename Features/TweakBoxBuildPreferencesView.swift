// TweakBox 构建设置：全局默认与项目覆盖，打包开关联动。
import SwiftUI

/// 构建设置：project 为 nil 时编辑全局默认，否则编辑该项目的覆盖配置。
struct TweakBoxBuildPreferencesView: View {
    let project: TweakBoxProject?

    init(project: TweakBoxProject? = nil) { self.project = project }

    @State private var sdkVersion = "26.0"
    @State private var deploymentTarget = "15.0"
    @State private var cxxStandard = "gnu++17"
    @State private var exportDylib = true
    @State private var exportDeb = true
    @State private var schemes: Set<String> = ["rootless"]
    @State private var debPattern = ""
    @State private var dylibPattern = ""
    @State private var inheritOutput = false
    @State private var inheritSchemes = false
    @State private var errorMessage: String?
    @State private var showMissingSDK: String?
    @State private var editingPattern: PatternKind?
    @State private var pendingPicker: PickerKind?

    enum PatternKind: Identifiable {
        case deb, dylib
        var id: String { self == .deb ? "deb" : "dylib" }
    }

    private var isGlobal: Bool { project == nil }

    private var effective: [String: Any] {
        let defaults = UserDefaults.standard
        var base: [String: Any] = [
            "deploymentTarget": defaults.string(forKey: "TweakBoxDeploymentTarget") ?? "15.0",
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
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                group("SDK 与兼容系统",
                      footer: "SDK 决定可使用的接口；最低系统版本决定产物运行要求。选择后自动保存。新 API 请用 @available 判断。最低支持 iOS 15.0；SDK 26 的 C++ 使用 Clang 14 兼容标准库头文件。") {
                    sdkRow(icon: "shippingbox", title: "编译 SDK", value: sdkVersion) { showSDKPicker(kind: .sdk) }
                    TweakBoxGlassDivider()
                    sdkRow(icon: "iphone", title: "最低系统", value: deploymentTarget) { showSDKPicker(kind: .deployment) }
                    TweakBoxGlassDivider()
                    sdkRow(icon: "chevron.left.forwardslash.chevron.right", title: "C++ 标准", value: cxxStandard) { showSDKPicker(kind: .cxx) }
                }
                group("构建产物", footer: "dylib 是可单独导出的动态库；deb 是包含动态库的安装包。至少选择一项。") {
                    if project != nil {
                        toggleRow(icon: "arrow.triangle.branch", "输出跟随全局", isOn: $inheritOutput)
                            .onChange(of: inheritOutput) { _ in applyOutputInheritance() }
                        TweakBoxGlassDivider()
                    }
                    toggleRow(icon: "shippingbox", "动态库 (.dylib)", isOn: Binding(
                        get: { exportDylib },
                        set: { if $0 || exportDeb { exportDylib = $0 } }))
                        .onChange(of: exportDylib) { _ in outputChanged() }
                        .disabled(inheritOutput)
                    TweakBoxGlassDivider()
                    toggleRow(icon: "archivebox", "Debian 包 (.deb)", isOn: Binding(
                        get: { exportDeb },
                        set: { if $0 || exportDylib { exportDeb = $0 } }))
                        .onChange(of: exportDeb) { _ in outputChanged() }
                        .disabled(inheritOutput)
                }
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
                    HStack(spacing: 10) {
                        ForEach(TweakBoxBuildPreferencesView.schemeRows, id: \.id) { row in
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
                    }
                    .padding(.vertical, 2)
                }
                group("自定义产物昵称 / 文件名模板",
                      footer: "留空跟随全局。预览使用本项目元数据和本次打开设置的时间。支持 {name}、{product}、{version}、{platform}（iphoneos）、{packageArch}（arm / arm64 / arm64e）、{scheme}（rootless / rootful / roothide）、{arch}（CPU）、{date}、{time}、{package}、{author}。自动添加扩展名；DEB 重名时追加编号；独立 dylib 仅导出一个（首个所选包类型）。") {
                    patternRow(kind: .deb, title: "Debian 包 (.deb)", pattern: debPattern)
                        .disabled(!exportDeb).opacity(exportDeb ? 1 : 0.45)
                    TweakBoxGlassDivider()
                    patternRow(kind: .dylib, title: "动态库 (.dylib)", pattern: dylibPattern)
                        .disabled(!exportDylib).opacity(exportDylib ? 1 : 0.45)
                }
            }
            .padding(.horizontal, TweakBoxTheme.pageInset)
            .padding(.vertical, 10)
            .frame(maxWidth: TweakBoxTheme.contentMaxWidth)
            .frame(maxWidth: .infinity)
        }
        .background(TweakBoxGlassBackground())
        .tweakBoxGlassNavigationBar()
        .navigationTitle((project == nil ? "默认构建设置" : "项目构建设置").tweakBoxLocalized)
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $editingPattern) { kind in
            NavigationStack {
                TweakBoxPatternEditor(kind: kind, debPattern: $debPattern, dylibPattern: $dylibPattern) { save() }
            }
        }
        .fullScreenCover(item: $pendingPicker) { kind in
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        TweakBoxSectionTitle(kind == .sdk ? "编译 SDK"
                                             : kind == .deployment ? "最低系统版本" : "C++ 标准")
                        TweakBoxGlassGroupCard {
                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10),
                                                GridItem(.flexible(), spacing: 10),
                                                GridItem(.flexible(), spacing: 10)],
                                      spacing: 10) {
                                ForEach(pickerChoices(for: kind), id: \.label) { choice in
                                    Button {
                                        TweakBoxHaptics.selection()
                                        pickSDKValue(choice.value, kind: kind)
                                        pendingPicker = nil
                                    } label: {
                                        TweakBoxOptionTile(
                                            icon: kind == .sdk ? "shippingbox"
                                                : kind == .deployment ? "iphone" : "chevron.left.forwardslash.chevron.right",
                                            title: choice.label.tweakBoxLocalized,
                                            selected: isPickerChoiceSelected(choice.value, kind: kind))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        Text(kind == .sdk ? "iOS 26.0 SDK 已预置，离线可用。"
                             : kind == .deployment ? "仅改变插件产物的最低运行版本，不修改手机系统。"
                             : "GNU 方言支持 typeof 等扩展；项目中的显式 Makefile -std 设置优先导入。")
                            .font(TweakBoxTheme.captionFont)
                            .foregroundStyle(TweakBoxTheme.secondaryText)
                            .padding(.horizontal, 6)
                    }
                    .padding(.horizontal, TweakBoxTheme.pageInset)
                    .padding(.vertical, 12)
                }
                .background(TweakBoxGlassBackground())
                .tweakBoxGlassNavigationBar()
                .navigationTitle((kind == .sdk ? "编译 SDK" : kind == .deployment ? "最低系统版本" : "C++ 标准").tweakBoxLocalized)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { pendingPicker = nil }.tweakBoxGlassBarTextButton()
                    }
                }
            }
            .tweakBoxGlassFullScreen()
        }
        .tweakBoxMessageDialog(title: "SDK 尚未安装",
                            message: "iOS %@ SDK 当前未安装。安装后可返回这里选择。".tweakBoxFormat(showMissingSDK ?? ""),
                            isPresented: Binding(
                                get: { showMissingSDK != nil }, set: { if !$0 { showMissingSDK = nil } }))
        .tweakBoxMessageDialog(title: "保存失败", message: $errorMessage)
        .onAppear { load() }
    }

    // MARK: - 设置行

    private func sdkRow(icon: String, title: String, value: String,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: TweakBoxTheme.rowSpacing) {
                TweakBoxIconBadge(icon)
                Text(title.tweakBoxLocalized)
                    .font(TweakBoxTheme.titleFont)
                    .foregroundStyle(TweakBoxTheme.primaryText)
                Spacer(minLength: 12)
                Text(value)
                    .font(TweakBoxTheme.bodyFont)
                    .foregroundStyle(TweakBoxTheme.secondaryText)
                TweakBoxChevron()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6).padding(.vertical, 9)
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
        HStack(spacing: TweakBoxTheme.rowSpacing) {
            TweakBoxIconBadge(icon)
            Text(title.tweakBoxLocalized)
                .font(TweakBoxTheme.titleFont)
                .foregroundStyle(TweakBoxTheme.primaryText)
            Spacer()
            Toggle("", isOn: isOn).labelsHidden().tweakBoxGlassToggle()
                .onChange(of: isOn.wrappedValue) { _ in TweakBoxHaptics.selection() }
        }
        .padding(.horizontal, 6).padding(.vertical, 9)
    }

    static let schemeRows: [(id: String, label: String)] = [
        ("rootless", "无根 · iphoneos-arm64"),
        ("rootful", "有根 · iphoneos-arm"),
        ("roothide", "隐根 · iphoneos-arm64e"),
    ]

    private func patternRow(kind: PatternKind, title: String, pattern: String) -> some View {
        Button { editingPattern = kind } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(title.tweakBoxLocalized)
                    .font(TweakBoxTheme.secondaryFont.weight(.semibold))
                    .foregroundStyle(TweakBoxTheme.secondaryText)
                HStack(spacing: TweakBoxTheme.rowSpacing) {
                    Text(pattern.isEmpty ? placeholder(for: kind) : pattern)
                        .font(TweakBoxTheme.codeFont)
                        .foregroundStyle(pattern.isEmpty ? TweakBoxTheme.secondaryText : TweakBoxTheme.primaryText)
                        .lineLimit(2)
                    Spacer()
                    Image(systemName: "pencil")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(TweakBoxTheme.secondaryText)
                }
                .tweakBoxGlassField()
                Text(preview(for: kind))
                    .font(TweakBoxTheme.captionFont)
                    .foregroundStyle(TweakBoxTheme.secondaryText)
                Text("点击输入框编辑文件名模板")
                    .font(TweakBoxTheme.footnoteFont)
                    .foregroundStyle(TweakBoxTheme.secondaryText)
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6).padding(.vertical, 9)
    }

    private func placeholder(for kind: PatternKind) -> String {
        kind == .deb ? "{name}_{version}_{architecture}" : "{name}"
    }

    // MARK: - 选择器

    private enum PickerKind: String, Identifiable {
        case sdk, deployment, cxx
        var id: String { rawValue }
    }

    private func showSDKPicker(kind: PickerKind) { pendingPicker = kind }

    /// SDK 与 C++ 标准选项。
    /// 部署目标不超过所选 SDK。
    private func pickerChoices(for kind: PickerKind) -> [(label: String, value: String?)] {
        var rows: [(String, String?)] = []
        if project != nil {
            rows.append((kind == .cxx ? "跟随全局（gnu++17）" : "跟随全局", nil))
        }
        switch kind {
        case .sdk:
            rows.append(("iOS 26.0", "26.0"))
        case .deployment:
            for value in ["15.0", "16.0", "16.4", "17.0", "18.0", "26.0"]
            where value.compare(sdkVersion, options: .numeric) != .orderedDescending {
                rows.append(("iOS \(value)", value))
            }
        case .cxx:
            for value in ["c++14", "gnu++14", "c++17", "gnu++17", "c++20", "gnu++20"] {
                rows.append((value, value))
            }
        }
        return rows
    }

    private func isPickerChoiceSelected(_ value: String?, kind: PickerKind) -> Bool {
        // 跟随全局瓷砖：项目未写覆盖键时选中。
        guard let value else {
            guard let project else { return false }
            let key: String
            switch kind {
            case .sdk: key = "sdkVersion"
            case .deployment: key = "deploymentTarget"
            case .cxx: key = "cxxStandard"
            }
            return TweakBoxProjectStore.manifest(at: project.root)[key] == nil
        }
        switch kind {
        case .sdk: return value == sdkVersion
        case .deployment: return value == deploymentTarget
        case .cxx: return value == cxxStandard
        }
    }

    private func pickSDKValue(_ value: String?, kind: PickerKind) {
        // value 为 nil 表示跟随全局：清除项目覆盖。
        if value == nil, let project {
            let key: String
            switch kind {
            case .sdk: key = "sdkVersion"
            case .deployment: key = "deploymentTarget"
            case .cxx: key = "cxxStandard"
            }
            updateManifest(project) { $0.removeValue(forKey: key) }
            load()
            return
        }
        guard let value else { return }
        switch kind {
        case .sdk:
            guard isSDKInstalled(value) else { showMissingSDK = value; return }
            sdkVersion = value
        case .deployment:
            deploymentTarget = value
        case .cxx:
            cxxStandard = value
        }
        save()
    }

    // MARK: - 读取与保存

    private func load() {
        let eff = effective
        sdkVersion = "26.0"
        deploymentTarget = eff["deploymentTarget"] as? String ?? "15.0"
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
            defaults.set(sdkVersion, forKey: "TweakBoxSDKVersion")
            defaults.set(deploymentTarget, forKey: "TweakBoxDeploymentTarget")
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

    // MARK: - SDK 可用性

    /// SDK 26.0 预置在包内（SDK26.zip），离线可用。
    private func isSDKInstalled(_ version: String) -> Bool {
        version == "26.0" && Bundle.main.url(forResource: "SDK26", withExtension: "zip") != nil
    }
}

// MARK: - 命名模板编辑

/// 命名模板编辑框（半屏等宽字体）。
struct TweakBoxPatternEditor: View {
    let kind: TweakBoxBuildPreferencesView.PatternKind
    @Binding var debPattern: String
    @Binding var dylibPattern: String
    var onSave: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("留空跟随全局。支持 {name}、{version}、{platform}、{packageArch}、{scheme} 等模板参数；点完成后自动保存。")
                .font(TweakBoxTheme.captionFont)
                .foregroundStyle(TweakBoxTheme.secondaryText)
            TextEditor(text: $text)
                .font(TweakBoxTheme.codeFont)
                .foregroundStyle(TweakBoxTheme.primaryText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(EdgeInsets(top: 14, leading: 12, bottom: 14, trailing: 12))
                .scrollContentBackground(.hidden)
                .tweakBoxGlassCard(radius: TweakBoxTheme.glassRadius)
                .clipShape(RoundedRectangle(cornerRadius: TweakBoxTheme.glassRadius,
                                            style: .continuous))
            Spacer()
        }
        .padding(.horizontal, TweakBoxTheme.pageInset)
        .padding(.top, 16)
        .frame(maxWidth: TweakBoxTheme.contentMaxWidth)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TweakBoxGlassBackground())
        .tweakBoxGlassNavigationBar()
        .navigationTitle((kind == .deb ? "DEB 文件名" : "动态库文件名").tweakBoxLocalized)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") { dismiss() }.tweakBoxGlassBarTextButton()
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("完成") {
                    let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if kind == .deb { debPattern = value } else { dylibPattern = value }
                    onSave()
                    dismiss()
                }
                .tweakBoxGlassBarTextButton(prominent: true)
            }
        }
        .onAppear {
            text = kind == .deb ? debPattern : dylibPattern
        }
    }
}
