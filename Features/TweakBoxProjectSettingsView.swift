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

    private var canSave: Bool { validationError == nil }

    var body: some View {
        Form {
            if let validationError {
                Section {
                    Text(validationError.tweakBoxLocalized)
                        .foregroundStyle(Color.red)
                        .font(TweakBoxTheme.bodyFont)
                } header: {
                    Text("请先修正工程配置")
                }
            }
            Section("工程元数据") {
                TextField("项目名称", text: $name).tweakBoxGlassField()
                TextField("产物名称", text: $productName).tweakBoxGlassField()
                TextField("包标识", text: $package).tweakBoxGlassField()
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("版本", text: $version).tweakBoxGlassField()
                TextField("作者", text: $author).tweakBoxGlassField()
                TextField("维护者", text: $maintainer).tweakBoxGlassField()
                TextField("描述", text: $description).tweakBoxGlassField()
            }
            Section("目标过滤") {
                if ambiguousFilter {
                    Text("发现多个 .plist 文件，无法确定目标过滤文件。")
                        .foregroundStyle(TweakBoxTheme.secondaryText)
                        .font(TweakBoxTheme.bodyFont)
                } else if let filterName {
                    TextField("目标 Bundle ID（多个用逗号分隔）", text: $filterBundles).tweakBoxGlassField()
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Text("过滤文件：%@".tweakBoxFormat(filterName))
                        .font(TweakBoxTheme.captionFont)
                        .foregroundStyle(TweakBoxTheme.secondaryText)
                } else {
                    Text("未找到 .plist 过滤文件。")
                        .foregroundStyle(TweakBoxTheme.secondaryText)
                }
            }
            Section("构建") {
                NavigationLink { TweakBoxBuildPreferencesView(project: project) } label: {
                    buildRow(title: "构建设置", detail: "SDK、最低系统与产物".tweakBoxLocalized)
                }
                .tweakBoxListRow(insets: EdgeInsets(top: 5, leading: TweakBoxTheme.pageInset, bottom: 5, trailing: TweakBoxTheme.pageInset))
                NavigationLink { TweakBoxOptimizationPickerView(project: project) } label: {
                    buildRow(title: "优化方案",
                             detail: optimization.isEmpty
                                 ? "跟随全局 · %@".tweakBoxFormat(
                                     TweakBoxOptimizationPickerView.globalName())
                                 : TweakBoxOptimizationPickerView.name(for: optimization))
                }
                .tweakBoxListRow(insets: EdgeInsets(top: 5, leading: TweakBoxTheme.pageInset, bottom: 5, trailing: TweakBoxTheme.pageInset))
            }
        }
        .tweakBoxPageStyle()
        .navigationTitle("项目设置")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") { save() }
                    .disabled(!canSave)
            }
        }
        .tweakBoxMessageDialog(title: "保存失败", message: $errorMessage)
        .onAppear(perform: load)
    }

    private func buildRow(title: String, detail: String) -> some View {
        HStack {
            Text(title.tweakBoxLocalized)
            Spacer()
            Text(detail)
                .font(TweakBoxTheme.secondaryFont)
                .foregroundStyle(TweakBoxTheme.secondaryText)
            TweakBoxChevron()
        }
        .tweakBoxGlassRow()
    }

    // MARK: - 读取与保存

    private func load() {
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
        for key in ["packageSchemes", "sources", "includeDirectories", "defines", "warningFlags", "frameworks", "libraries", "forcedIncludes"] {
            guard let value = manifest[key] else { continue }
            guard let array = value as? [Any], array.allSatisfy({ $0 is String }) else {
                return "%@ 只能包含字符串".tweakBoxFormat(key)
            }
        }
        for key in ["name", "productName", "prefixHeader", "optimization", "logosGenerator", "sdkVersion", "deploymentTarget", "cxxStandard", "outputPattern-deb", "outputPattern-dylib"] {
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
        return nil
    }

    private func save() {
        var manifest = TweakBoxProjectStore.manifest(at: project.root)
        manifest["name"] = name.trimmingCharacters(in: .whitespacesAndNewlines)
        manifest["productName"] = productName.trimmingCharacters(in: .whitespacesAndNewlines)
        if optimization.isEmpty { manifest.removeValue(forKey: "optimization") }
        else { manifest["optimization"] = optimization }
        if let error = Self.validate(manifest: manifest) {
            errorMessage = error
            return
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
            if !lines.isEmpty {
                try lines.joined(separator: "\n").write(to: controlURL, atomically: true, encoding: .utf8)
            }
            if let filterName, !ambiguousFilter {
                let bundles = filterBundles.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                let plist: [String: Any] = ["Filter": ["Bundles": bundles]]
                let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                try data.write(to: project.root.appendingPathComponent(filterName), options: .atomic)
            }
            TweakBoxProjectStore.markSaved(project.root)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
