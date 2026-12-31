// TweakBox 项目设置：工程元数据、目标过滤，构建偏好覆盖全局。
import SwiftUI

struct TweakBoxProjectSettingsView: View {
    let project: TweakBoxProject
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var productName = ""
    @State private var package = ""
    @State private var version = ""
    @State private var author = ""
    @State private var maintainer = ""
    @State private var description = ""
    @State private var filterBundles = ""
    @State private var filterName: String?
    @State private var ambiguousFilter = false
    @State private var optimization = ""
    @State private var validationError: String?
    @State private var errorMessage: String?
    @State private var loaded = false
    @State private var destination: Destination?
    @FocusState private var focusedField: Field?
    private enum Destination: Hashable { case build, optimization }
    /// 单行字段焦点链：键盘回车「下一个」逐项下移，末项「完成」收键盘
    /// （保存仍走顶栏保存按钮，回车不直接保存）。
    private enum Field: Hashable {
        case name, productName, package, version, author, maintainer, description, filterBundles
    }

    private var canSave: Bool { validationError == nil }

    var body: some View {
        Form {
            if let validationError {
                Section {
                    TweakBoxListRow(title: validationError.tweakBoxLocalized,
                                    titleFont: TweakBoxTheme.bodyFont,
                                    titleColor: Color.red) {
                        TweakBoxGlassFileIcon(icon: "exclamationmark.triangle.fill",
                                              color: Color.red)
                    }
                    .tweakBoxListRow(vertical: 5)
                } header: {
                    TweakBoxSectionTitle("请先修正工程配置")
                }
            }
            Section {
                TextField("项目名称", text: $name).tweakBoxGlassField()
                    .focused($focusedField, equals: .name)
                    .submitLabel(.next)
                    .onSubmit { focusedField = .productName }
                    .tweakBoxListRow(vertical: 5)
                TextField("产物名称", text: $productName).tweakBoxGlassField()
                    .focused($focusedField, equals: .productName)
                    .submitLabel(.next)
                    .onSubmit { focusedField = .package }
                    .tweakBoxListRow(vertical: 5)
                TextField("包标识", text: $package).tweakBoxGlassField()
                    .focused($focusedField, equals: .package)
                    .submitLabel(.next)
                    .onSubmit { focusedField = .version }
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .tweakBoxListRow(vertical: 5)
                TextField("版本", text: $version).tweakBoxGlassField()
                    .focused($focusedField, equals: .version)
                    .submitLabel(.next)
                    .onSubmit { focusedField = .author }
                    .tweakBoxListRow(vertical: 5)
                TextField("作者", text: $author).tweakBoxGlassField()
                    .focused($focusedField, equals: .author)
                    .submitLabel(.next)
                    .onSubmit { focusedField = .maintainer }
                    .tweakBoxListRow(vertical: 5)
                TextField("维护者", text: $maintainer).tweakBoxGlassField()
                    .focused($focusedField, equals: .maintainer)
                    .submitLabel(.next)
                    .onSubmit { focusedField = .description }
                    .tweakBoxListRow(vertical: 5)
                TextField("描述", text: $description).tweakBoxGlassField()
                    .focused($focusedField, equals: .description)
                    .submitLabel(ambiguousFilter ? .done : .next)
                    .onSubmit { focusedField = ambiguousFilter ? nil : .filterBundles }
                    .tweakBoxListRow(vertical: 5)
            } header: {
                TweakBoxSectionTitle("工程元数据")
            }
            Section {
                if ambiguousFilter {
                    TweakBoxListRow(title: "发现多个 .plist 文件，无法确定目标过滤文件。".tweakBoxLocalized,
                                    titleFont: TweakBoxTheme.bodyFont) {
                        TweakBoxGlassFileIcon(icon: "exclamationmark.triangle.fill",
                                              color: Color.orange)
                    }
                    .tweakBoxListRow(vertical: 5)
                } else {
                    TextField("目标 Bundle ID（多个用逗号分隔）", text: $filterBundles)
                        .focused($focusedField, equals: .filterBundles)
                        .submitLabel(.done)
                        .onSubmit { focusedField = nil }
                        .tweakBoxGlassField()
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .tweakBoxListRow(vertical: 5)
                }
            } header: {
                TweakBoxSectionTitle("目标过滤")
            } footer: {
                if !ambiguousFilter {
                    TweakBoxSectionFooter(filterName.map { "过滤文件：%@".tweakBoxFormat($0) }
                            ?? "未找到 .plist 过滤文件，保存时将按产物名称生成。".tweakBoxLocalized)
                }
            }
            Section {
                Button { destination = .build } label: {
                    buildRow(icon: "hammer", title: "构建设置",
                             detail: "C++ 标准与产物".tweakBoxLocalized)
                }
                .buttonStyle(.plain)
                .tweakBoxListRow(vertical: 5)
                Button { destination = .optimization } label: {
                    buildRow(icon: "slider.horizontal.3", title: "优化方案",
                             detail: optimization.isEmpty
                                 ? "跟随全局 · %@".tweakBoxFormat(
                                     TweakBoxOptimizationPickerView.globalName())
                                 : TweakBoxOptimizationPickerView.name(for: optimization))
                }
                .tweakBoxListRow(vertical: 5)
            } header: {
                TweakBoxSectionTitle("构建")
            }
        }
        .tweakBoxPageStyle()
        .navigationTitle("项目设置")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") { dismiss() }.tweakBoxGlassBarTextButton()
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") { save() }.tweakBoxGlassBarTextButton(prominent: true)
                    .disabled(!canSave)
            }
        }
        .tweakBoxNavigationDestination(item: $destination) { destination in
            switch destination {
            case .build: TweakBoxBuildPreferencesView(project: project)
            case .optimization: TweakBoxOptimizationPickerView(project: project)
            }
        }
        .tweakBoxMessageDialog(title: "保存失败", message: $errorMessage)
        .onAppear(perform: load)
    }

    private func buildRow(icon: String, title: String, detail: String) -> some View {
        TweakBoxListRow(icon: icon, title: title.tweakBoxLocalized,
                        subtitle: detail) {
            TweakBoxChevron()
        }
    }

    // MARK: - 读取与保存

    private func load() {
        // 只首次全量读取：进出构建设置/优化方案子页返回时
        // 不冲掉未保存的元数据修改，只刷新优化方案摘要。
        if loaded {
            let manifest = TweakBoxProjectStore.manifest(at: project.root)
            optimization = manifest["optimization"] as? String ?? ""
            return
        }
        loaded = true
        let manifest = TweakBoxProjectStore.manifest(at: project.root)
        validationError = TweakBoxProjectSettingsView.validate(manifest: manifest)
        name = manifest["name"] as? String ?? TweakBoxProjectStore.displayName(at: project.root)
        productName = manifest["productName"] as? String ?? ""
        optimization = manifest["optimization"] as? String ?? ""
        var meta: [String: String] = [:]
        if let control = try? String(contentsOf: project.root.appendingPathComponent("control"), encoding: .utf8) {
            for line in control.components(separatedBy: "\n") {
                if let colon = line.firstIndex(of: ":") {
                    meta[String(line[..<colon])] = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                }
            }
        }
        package = meta["Package"] ?? ""
        version = meta["Version"] ?? ""
        author = meta["Author"] ?? "DD"
        maintainer = meta["Maintainer"] ?? "DD"
        description = meta["Description"] ?? ""
        let fm = FileManager.default
        let plists = (try? fm.contentsOfDirectory(atPath: project.root.path).filter { $0.hasSuffix(".plist") }) ?? []
        if plists.count > 1 {
            ambiguousFilter = true
        } else if let first = plists.first {
            filterName = first
            if let data = try? Data(contentsOf: project.root.appendingPathComponent(first)),
               let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
               let filter = plist["Filter"] as? [String: Any],
               let bundles = filter["Bundles"] as? [String] {
                filterBundles = bundles.joined(separator: ", ")
            }
        }
    }

    /// 校验 TweakBox.json：数组须为字符串数组，字符串/布尔键类型须对，
    /// packageSchemes 非空且只能是 rootless/rootful/roothide。
    static func validate(manifest: [String: Any]) -> String? {
        for key in ["packageSchemes", "sources", "includeDirectories", "defines", "warningFlags", "frameworks", "privateFrameworks", "libraries", "forcedIncludes", "importNotes"] {
            guard let value = manifest[key] else { continue }
            guard let array = value as? [Any], array.allSatisfy({ $0 is String }) else {
                return "%@ 只能包含字符串".tweakBoxFormat(key)
            }
        }
        for key in ["name", "productName", "prefixHeader", "optimization", "logosGenerator", "cxxStandard", "cStandard", "symbolPolicy", "packageScheme", "cpuArchitecture", "outputPattern-deb", "outputPattern-dylib"] {
            if manifest[key] != nil, !(manifest[key] is String) { return "%@ 应为字符串".tweakBoxFormat(key) }
        }
        if let schemes = manifest["packageSchemes"] as? [String] {
            if schemes.isEmpty { return "packageSchemes 至少选择一项" }
            for scheme in schemes where !["rootless", "rootful", "roothide"].contains(scheme) {
                return "包类型无效"
            }
        }
        if let name = manifest["name"] as? String, !TweakBoxProjectStore.isValidName(name) {
            return "项目名称不应包含路径字符"
        }
        for key in ["package", "exportDylib", "collectErrors", "objcArc"] {
            if manifest[key] != nil, !(manifest[key] is Bool) { return "%@ 应为布尔值".tweakBoxFormat(key) }
        }
        if let sources = manifest["sources"] as? [String], sources.isEmpty {
            return "sources 不能为空"
        }
        if let generator = manifest["logosGenerator"] as? String,
           !["internal", "MobileSubstrate", "libhooker"].contains(generator) {
            return "logosGenerator 值不受支持"
        }
        if let cpu = manifest["cpuArchitecture"] as? String, !["arm64", "arm64e"].contains(cpu) {
            return "cpuArchitecture 值不受支持"
        }
        if let resources = manifest["resources"] {
            guard let list = resources as? [Any],
                  list.allSatisfy({ ($0 as? [String: Any])?["source"] is String
                      && ($0 as? [String: Any])?["destination"] is String }) else {
                return "resources 应为 source/destination 对象数组"
            }
        }
        return nil
    }

    private func save() {
        var manifest = TweakBoxProjectStore.manifest(at: project.root)
        manifest["name"] = name.trimmingCharacters(in: .whitespacesAndNewlines)
        manifest["productName"] = productName.trimmingCharacters(in: .whitespacesAndNewlines)
        // SDK 与最低系统已固定，旧项目配置里的选择键一并清掉。
        manifest.removeValue(forKey: "sdkVersion")
        manifest.removeValue(forKey: "deploymentTarget")
        if optimization.isEmpty { manifest.removeValue(forKey: "optimization") }
        else { manifest["optimization"] = optimization }
        if let sources = manifest["sources"] as? [String] {
            var seen: Set<String> = []
            manifest["sources"] = sources.filter { seen.insert($0).inserted }
        }
        if let error = Self.validate(manifest: manifest) {
            errorMessage = error
            return
        }
        // 校验前置：打包项目在写任何文件前先核对元数据与目标，缺失直接报错。
        let packaging = (manifest["package"] as? Bool) ?? true
        let bundles = filterBundles.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if packaging {
            let trimmedPackage = package.trimmingCharacters(in: .whitespacesAndNewlines)
            let packageOK = trimmedPackage.range(
                of: "^[a-z0-9][a-z0-9+.-]*$", options: .regularExpression) != nil
            if !packageOK {
                errorMessage = "包标识只能用小写字母、数字、+、-、. 且不能含下划线"
                return
            }
            if version.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || maintainer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                errorMessage = "打包需要填写版本、维护者与描述"
                return
            }
            if ambiguousFilter {
                errorMessage = "发现多个 .plist 文件，无法确定目标过滤文件，请只保留一个后重试"
                return
            }
            let bundleOK = !bundles.isEmpty && bundles.allSatisfy {
                $0.range(of: "^[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)+$", options: .regularExpression) != nil
            }
            if !bundleOK {
                errorMessage = "请填写有效的目标 Bundle ID（多个用逗号分隔）"
                return
            }
        }
        do {
            try TweakBoxProjectStore.writeManifest(manifest, at: project.root)
            // 重写 control 文件，未知行保留。
            let controlURL = project.root.appendingPathComponent("control")
            var lines = (try? String(contentsOf: controlURL, encoding: .utf8))?.components(separatedBy: "\n") ?? []
            let values: [String: String] = [
                "Package": package.trimmingCharacters(in: .whitespacesAndNewlines),
                "Name": name.trimmingCharacters(in: .whitespacesAndNewlines),
                "Version": version.trimmingCharacters(in: .whitespacesAndNewlines),
                "Maintainer": maintainer.trimmingCharacters(in: .whitespacesAndNewlines),
                "Author": author.trimmingCharacters(in: .whitespacesAndNewlines),
                "Description": description.trimmingCharacters(in: .whitespacesAndNewlines),
            ]
            for (key, value) in values {
                if let index = lines.firstIndex(where: { $0.hasPrefix("\(key):") }) {
                    lines[index] = "\(key): \(value)"
                } else if !value.isEmpty {
                    lines.insert("\(key): \(value)", at: 0)
                }
            }
            if packaging, !lines.contains(where: { $0.lowercased().hasPrefix("architecture:") }) {
                lines.append("Architecture: iphoneos-arm64")
            }
            if packaging, !lines.contains(where: { $0.lowercased().hasPrefix("section:") }) {
                lines.append("Section: Tweaks")
            }
            if !lines.isEmpty, packaging || FileManager.default.fileExists(atPath: controlURL.path) {
                try lines.joined(separator: "\n").write(to: controlURL, atomically: true, encoding: .utf8)
            }
            if packaging, !ambiguousFilter {
                // 无过滤文件时按产物/项目名称生成，有则更新。
                let stem = [productName, name]
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .first { !$0.isEmpty && !$0.contains("/") && !$0.contains("\\") } ?? "Tweak"
                let targetFilter = filterName ?? "\(stem).plist"
                let plist: [String: Any] = ["Filter": ["Bundles": bundles]]
                let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                try data.write(to: project.root.appendingPathComponent(targetFilter), options: .atomic)
            }
            TweakBoxProjectStore.markSaved(project.root)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
