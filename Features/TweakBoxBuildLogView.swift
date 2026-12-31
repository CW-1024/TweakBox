// TweakBox 构建日志与结果查看。
import SwiftUI
import UIKit

struct TweakBoxDiagnostic: Hashable {
    let file: String
    let line: Int
    let column: Int
    let message: String
    let severity: String
}

// MARK: - 日志读取

enum TweakBoxBuildLog {
    /// 项目最近一次构建目录：记录为相对 Documents 的路径
    /// （Projects/<项目>/Builds/Build-<uuid>）；旧记录只有目录名，
    /// 按容器 Builds、主文件夹隐藏区、文件根目录依次找，
    /// 记录丢失时取容器 Builds 里最新一次。
    static func buildDirectory(for project: TweakBoxProject) -> URL? {
        let fm = FileManager.default
        let docs = TweakBoxProjectStore.documentsURL
        if let saved = UserDefaults.standard.string(forKey: "TweakBoxBuild-\(project.folderName)") {
            var candidates = [docs.appendingPathComponent(saved)]
            let name = (saved as NSString).lastPathComponent
            if let container = project.container {
                candidates.append(container
                    .appendingPathComponent(TweakBoxProjectStore.buildsDirectory, isDirectory: true)
                    .appendingPathComponent(name, isDirectory: true))
            }
            candidates.append(TweakBoxProjectStore.projectsURL
                .appendingPathComponent(TweakBoxProjectStore.orphanBuildsDirectory, isDirectory: true)
                .appendingPathComponent(name, isDirectory: true))
            candidates.append(docs.appendingPathComponent(name, isDirectory: true))
            if let found = candidates.first(where: { fm.fileExists(atPath: $0.path) }) {
                return found
            }
        }
        guard let container = project.container else { return nil }
        let builds = container.appendingPathComponent(TweakBoxProjectStore.buildsDirectory,
                                                      isDirectory: true)
        let entries = (try? fm.contentsOfDirectory(
            at: builds, includingPropertiesForKeys: nil)) ?? []
        return entries
            .filter { $0.lastPathComponent.hasPrefix("Build-") }
            .max { $0.tweakBoxDisplayDate < $1.tweakBoxDisplayDate }
    }

    static func logText(for project: TweakBoxProject) -> String {
        guard let dir = buildDirectory(for: project),
              let text = try? String(contentsOf: dir.appendingPathComponent("build.log"), encoding: .utf8)
        else {
            return "准备就绪。构建后可在这里查看和分享日志。产物请从“查看构建结果”导出。"
        }
        return text
    }

    static func report(for project: TweakBoxProject) -> [String: Any]? {
        guard let dir = buildDirectory(for: project),
              let data = try? Data(contentsOf: dir.appendingPathComponent("report.json")),
              let value = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return value
    }

    /// 日志行是否报错；过滤时额外认 package error。
    static func isErrorLine(_ line: String, includePackageError: Bool = false) -> Bool {
        line.contains("error:") || line.contains("构建失败") || line.contains("BUILD FAILED")
            || (includePackageError && line.contains("package error"))
    }

    /// 从日志解析诊断："文件:行:列: error:/warning: 信息"。
    static func diagnostics(for project: TweakBoxProject) -> [TweakBoxDiagnostic] {
        var out: [TweakBoxDiagnostic] = []
        for line in logText(for: project).components(separatedBy: "\n") {
            let severity: String
            if isErrorLine(line) { severity = "error" }
            else if line.contains("warning:") { severity = "warning" }
            else { continue }
            // 按冒号切分，行号/列号取倒数第二、第三段，文件路径里的冒号不受影响。
            let parts = line.components(separatedBy: ":")
            guard parts.count >= 4,
                  let lineNo = Int(parts[parts.count - 3].trimmingCharacters(in: .whitespaces)),
                  let colNo = Int(parts[parts.count - 2].trimmingCharacters(in: .whitespaces)) else {
                out.append(TweakBoxDiagnostic(file: "", line: 0, column: 0, message: line, severity: severity))
                continue
            }
            let file = parts.dropLast(3).joined(separator: ":")
            let message = parts.last ?? ""
            out.append(TweakBoxDiagnostic(file: file, line: max(1, lineNo), column: max(1, colNo),
                                       message: message.trimmingCharacters(in: .whitespaces), severity: severity))
        }
        return out
    }
}

// MARK: - 日志查看

struct TweakBoxLogView: View {
    let project: TweakBoxProject
    @Environment(\.dismiss) private var dismiss
    @State private var filter: LogFilter = .all
    @State private var logText: String = ""
    @State private var displayedText: String = ""
    @State private var showCopied = false
    @State private var showActionsMenu = false

    enum LogFilter: Int, CaseIterable {
        case all = 0, errors = 1, warnings = 2
        var label: String {
            switch self { case .all: return "全部"; case .errors: return "错误"; case .warnings: return "警告" }
        }
    }

    private func refreshDisplayed() {
        switch filter {
        case .all: displayedText = logText
        case .errors, .warnings:
            var lines: [String] = []
            var context = 0
            for line in logText.components(separatedBy: "\n") {
                let match = filter == .errors
                    ? TweakBoxBuildLog.isErrorLine(line, includePackageError: true)
                    : line.contains("warning:")
                if match { context = 3 }
                if context > 0 { lines.append(line); context -= 1 }
            }
            displayedText = lines.isEmpty ? "当前没有匹配的诊断" : lines.joined(separator: "\n")
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            TweakBoxGlassSegmentedPicker(
                options: LogFilter.allCases.map { ($0, $0.label) },
                selection: $filter)
            .padding(.horizontal, TweakBoxTheme.pageInset)
            .padding(.top, 8)
            .padding(.bottom, 4)
            TweakBoxColoredLogText(text: displayedText)
        }
        .background(TweakBoxGlassBackground())
        .tweakBoxGlassNavigationBar()
        .navigationTitle("构建日志")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("完成") { dismiss() }.tweakBoxGlassBarTextButton(prominent: true)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showActionsMenu = true } label: {
                    Image(systemName: "square.and.arrow.up").tweakBoxGlassBarButton()
                }
            }
        }
        .tweakBoxMessageDialog(title: "已复制", message: "", isPresented: $showCopied)
        .tweakBoxGlassMenu(isPresented: $showActionsMenu, title: "构建日志", aboveTabBar: false,
                          anchor: .topTrailing, items: [
            TweakBoxGlassMenuItem("复制全部日志", icon: "doc.on.doc") {
                UIPasteboard.general.string = displayedText
                showCopied = true
            },
        ])
        .onAppear { logText = TweakBoxBuildLog.logText(for: project); refreshDisplayed() }
        .onChange(of: filter) { _ in refreshDisplayed() }
    }
}

/// 构建日志文本，带状态配色，滚动显示。
struct TweakBoxColoredLogText: View {
    let text: String
    @State private var attributed = AttributedString()

    var body: some View {
        ScrollView {
            Text(attributed)
                .font(TweakBoxTheme.logFont)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(TweakBoxTheme.pageInset)
                .textSelection(.enabled)
        }
        .tweakBoxGlassCard(radius: TweakBoxTheme.glassRadius)
        .clipShape(RoundedRectangle(cornerRadius: TweakBoxTheme.glassRadius,
                                    style: .continuous))
        .padding(.horizontal, TweakBoxTheme.pageInset)
        .padding(.vertical, 8)
        .onAppear { attributed = Self.makeAttributed(text) }
        .onChange(of: text) { attributed = Self.makeAttributed($0) }
    }

    private static func makeAttributed(_ text: String) -> AttributedString {
        let result = NSMutableAttributedString()
        for line in text.components(separatedBy: "\n") {
            let color: UIColor
            if line.contains("BUILD SUCCEEDED") || line.contains("构建成功") || line.contains("生成文件：") {
                color = .systemGreen
            } else if TweakBoxBuildLog.isErrorLine(line) {
                color = .systemRed
            } else if line.contains("warning:") {
                color = .systemOrange
            } else if line.hasPrefix("[") {
                color = .secondaryLabel
            } else {
                color = .label
            }
            var attributes: [NSAttributedString.Key: Any] = [.foregroundColor: color]
            if line.contains("构建成功") || line.contains("构建失败") || line.contains("生成文件：") || line.contains("签名状态：") {
                attributes[.font] = UIFont.monospacedSystemFont(ofSize: 13, weight: .semibold)
            }
            result.append(NSAttributedString(string: line + "\n", attributes: attributes))
        }
        return AttributedString(result)
    }
}

// MARK: - 诊断列表

struct TweakBoxDiagnosticsView: View {
    let project: TweakBoxProject
    var onJump: (TweakBoxDiagnostic) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var diagnostics: [TweakBoxDiagnostic] = []

    var body: some View {
        List {
            if diagnostics.isEmpty {
                TweakBoxEmptyState(icon: "checkmark.circle", title: "当前没有诊断",
                                detail: "构建后，错误与警告会列在这里。")
                    .tweakBoxListRow()
            } else {
                ForEach(Array(diagnostics.enumerated()), id: \.offset) { _, diagnostic in
                    Button {
                        dismiss()
                        onJump(diagnostic)
                    } label: {
                        HStack(spacing: TweakBoxTheme.rowSpacing) {
                            // 诊断等级用语义色图标区分：错误红、警告橙。
                            TweakBoxGlassFileIcon(
                                icon: diagnostic.severity == "error"
                                    ? "xmark.octagon.fill" : "exclamationmark.triangle.fill",
                                color: diagnostic.severity == "error" ? Color.red : Color.orange)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(diagnostic.message.isEmpty ? diagnostic.severity : diagnostic.message)
                                    .font(TweakBoxTheme.titleFont)
                                    .foregroundStyle(diagnostic.severity == "error"
                                        ? Color.red : TweakBoxTheme.primaryText)
                                if !diagnostic.file.isEmpty {
                                    Text("\(diagnostic.file):\(diagnostic.line):\(diagnostic.column)")
                                        .font(TweakBoxTheme.logFont)
                                        .foregroundStyle(TweakBoxTheme.secondaryText)
                                }
                            }
                            Spacer()
                            TweakBoxChevron()
                        }
                        .tweakBoxGlassRow()
                    }
                    .buttonStyle(.plain)
                    .tweakBoxListRow(vertical: 5)
                }
            }
        }
        .listStyle(.plain)
        .tweakBoxPageStyle()
        .navigationTitle("构建诊断")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("完成") { dismiss() }.tweakBoxGlassBarTextButton(prominent: true)
            }
        }
        .onAppear { diagnostics = TweakBoxBuildLog.diagnostics(for: project) }
    }
}

// MARK: - 构建结果

struct TweakBoxBuildResultsView: View {
    let project: TweakBoxProject
    @Environment(\.dismiss) private var dismiss
    @State private var summary: [(String, String)] = []
    @State private var files: [(name: String, url: URL, bytes: Int64, date: Date)] = []
    @State private var preview: TweakBoxTextPreview?
    @State private var shareItems: TweakBoxShareItems?
    /// 长按菜单目标（与文件页同一套吸附菜单，不直接弹分享）。
    @State private var menuFile: (name: String, url: URL, bytes: Int64, date: Date)?

    var body: some View {
        List {
            Section {
                ForEach(summary, id: \.0) { row in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.0.tweakBoxLocalized).font(TweakBoxTheme.secondaryFont).foregroundStyle(TweakBoxTheme.secondaryText)
                        Text(row.1.tweakBoxLocalized).font(TweakBoxTheme.bodyFont)
                            .foregroundStyle(TweakBoxTheme.primaryText)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .tweakBoxGlassRow()
                    .tweakBoxListRow(vertical: 5)
                }
            } header: {
                TweakBoxSectionTitle("本次构建")
            }
            Section {
                if files.isEmpty {
                    TweakBoxEmptyState(icon: "shippingbox", title: "暂无构建结果",
                                    detail: "完成构建后，这里会列出产物、日志和报告。")
                        .tweakBoxListRow()
                } else {
                    ForEach(files, id: \.url) { file in
                        Button { openFile(file) } label: {
                            HStack(spacing: TweakBoxTheme.rowSpacing) {
                                TweakBoxGlassFileIcon(path: file.name)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(file.name).font(TweakBoxTheme.titleFont)
                                        .foregroundStyle(TweakBoxTheme.primaryText).lineLimit(2)
                                    Text("\(Self.dateString(file.date)) · \(file.bytes.tweakBoxFileSize)")
                                        .font(TweakBoxTheme.secondaryFont)
                                        .foregroundStyle(TweakBoxTheme.secondaryText)
                                }
                                Spacer()
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .tweakBoxGlassRow()
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .tweakBoxLongPress { menuFile = file }
                        .tweakBoxListRow(vertical: 5)
                    }
                }
            } header: {
                TweakBoxSectionTitle("产物与构建记录")
            } footer: {
                if !files.isEmpty {
                    TweakBoxSectionFooter("显示产物、日志、报告及修改时间。文本可打开阅读，长按文件可分享；清理构建缓存会同时移除这些结果。".tweakBoxLocalized)
                }
            }
        }
        .listStyle(.plain)
        .tweakBoxPageStyle()
        .navigationTitle("构建结果")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("完成") { dismiss() }.tweakBoxGlassBarTextButton(prominent: true)
            }
            // 没有产物时不显示分享，与多选栏未选不显示一致。
            if !files.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { shareItems = TweakBoxShareItems(items: files.map(\.url)) } label: {
                        Image(systemName: "square.and.arrow.up").tweakBoxGlassBarButton()
                    }
                }
            }
        }
        .sheet(item: $shareItems) { items in TweakBoxShareSheet(items: items.items) }
        .tweakBoxGlassMenu(isPresented: Binding(
            get: { menuFile != nil }, set: { if !$0 { menuFile = nil } }),
            title: menuFile?.name ?? "",
            subtitle: menuFile.map {
                "\(Self.dateString($0.date)) · \($0.bytes.tweakBoxFileSize)"
            } ?? "",
            aboveTabBar: false,
            items: menuFile.map { file in
                [
                    TweakBoxGlassMenuItem("打开", icon: "doc.text") { openFile(file) },
                    TweakBoxGlassMenuItem("分享", icon: "square.and.arrow.up") {
                        shareItems = TweakBoxShareItems(items: [file.url])
                    },
                ]
            } ?? [])
        .fullScreenCover(item: $preview) { preview in
            NavigationStack {
                ScrollView {
                    Text(preview.content)
                        .font(TweakBoxTheme.codeFont)
                        .foregroundStyle(TweakBoxTheme.primaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(TweakBoxTheme.pageInset)
                        .tweakBoxGlassCard(radius: TweakBoxTheme.glassRadius)
                        .padding(.horizontal, TweakBoxTheme.pageInset)
                        .padding(.vertical, 12)
                        .textSelection(.enabled)
                }
                .background(TweakBoxGlassBackground())
                .tweakBoxGlassNavigationBar()
                .navigationTitle(preview.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("完成") { self.preview = nil }.tweakBoxGlassBarTextButton(prominent: true)
                    }
                }
            }
            .tweakBoxGlassFullScreen()
        }
        .onAppear(perform: reload)
    }

    private struct TweakBoxTextPreview: Identifiable {
        let id = UUID()
        let title: String
        let content: String
    }

    private static func dateString(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f.string(from: date)
    }

    private func reload() {
        summary = []
        files = []
        guard let dir = TweakBoxBuildLog.buildDirectory(for: project) else {
            summary = [("项目", project.name), ("状态", "暂无构建结果")]
            return
        }
        let fm = FileManager.default
        let report = TweakBoxBuildLog.report(for: project)
        var rows: [(String, String)] = [("项目", project.name)]
        if let report {
            let success = report["success"] as? Bool ?? false
            rows.append(("状态", success ? "构建通过 · 运行待验证" : "构建失败，请查看日志和报告"))
            if let provenance = report["provenance"] as? [String: Any], !provenance.isEmpty {
                rows.append(("方案 / 优化", "\(provenance["profile"] as? String ?? "") · \(provenance["optimization"] as? String ?? "")"))
                rows.append(("编译器 / SDK", "\(provenance["compiler"] as? String ?? "") · \(provenance["sdk"] as? String ?? "")"))
            }
            if let stamp = report["startedAt"] as? Double,
               Date(timeIntervalSince1970: stamp).tweakBoxIsValidFileTime {
                rows.append(("开始时间", Self.dateString(Date(timeIntervalSince1970: stamp))))
            }
            if let stamp = report["finishedAt"] as? Double,
               Date(timeIntervalSince1970: stamp).tweakBoxIsValidFileTime {
                rows.append(("完成时间", Self.dateString(Date(timeIntervalSince1970: stamp))))
            } else {
                // 报告没带有效完成时间戳时用报告文件本身的日期。
                let reportDate = dir.appendingPathComponent("report.json").tweakBoxDisplayDate
                rows.append(("完成时间", Self.dateString(reportDate)))
            }
            if let seconds = report["durationSeconds"] as? Double {
                rows.append(("构建耗时", String(format: "%.2f 秒", seconds)))
            } else {
                let reportDate = dir.appendingPathComponent("report.json").tweakBoxDisplayDate
                rows.append(("报告修改时间", Self.dateString(reportDate)))
            }
        } else {
            rows.append(("状态", "构建报告缺失"))
        }
        var found: [(name: String, url: URL, bytes: Int64, date: Date)] = []
        if let enumerator = fm.enumerator(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey]) {
            for case let url as URL in enumerator {
                if url.lastPathComponent.hasPrefix(".") || url.lastPathComponent == "DebugSymbols" {
                    enumerator.skipDescendants(); continue
                }
                if url.pathExtension.lowercased() == "o" { continue }
                let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
                guard values?.isDirectory == false else { continue }
                // 枚举器返回 /private 前缀路径而 dir 是 /var 前缀，
                // 先统一解析符号链接再剥前缀，否则文件名带 /private。
                let base = dir.resolvingSymlinksInPath().path
                let full = url.resolvingSymlinksInPath().path
                let relative = full.hasPrefix(base + "/")
                    ? String(full.dropFirst(base.count + 1)) : url.lastPathComponent
                found.append((name: relative, url: url,
                              bytes: Int64(values?.fileSize ?? 0),
                              date: url.tweakBoxDisplayDate))
            }
        }
        found.sort {
            let order = ["dylib", "deb"]
            let l = order.firstIndex(of: $0.name.pathExtension.lowercased()) ?? 2
            let r = order.firstIndex(of: $1.name.pathExtension.lowercased()) ?? 2
            if l != r { return l < r }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        let totalBytes = found.reduce(0) { $0 + $1.bytes }
        rows.append(("文件合计", "%@ 个 · %@".tweakBoxFormat("\(found.count)", totalBytes.tweakBoxFileSize)))
        summary = rows
        files = found
    }

    private func openFile(_ file: (name: String, url: URL, bytes: Int64, date: Date)) {
        // 长按分享松手时抑制随后的点按打开。
        guard !TweakBoxLongPressSuppressor.consume() else { return }
        let textTypes: Set<String> = ["log", "json", "m", "mm", "xm", "h", "c", "cc", "cpp", "cxx", "plist", "txt"]
        let isText = textTypes.contains(file.name.pathExtension.lowercased())
            || (file.name as NSString).lastPathComponent == "control"
        if isText, file.bytes <= 2 * 1024 * 1024,
           let content = try? String(contentsOf: file.url, encoding: .utf8) {
            preview = TweakBoxTextPreview(title: file.name, content: content)
        } else {
            shareItems = TweakBoxShareItems(items: [file.url])
        }
    }
}

private extension String {
    var pathExtension: String { (self as NSString).pathExtension }
}
