// TweakBox 回收站：文件页与项目共用同一存储与列表页。
// 删除统一移入 Documents/.TweakBoxTrash/<uuid>/，条目目录里
// 放本体与 .tweakbox-trash.json 记录（类型、原名、原父目录、
// 删除时间），保留 7 天，过期自动永久删除。
import SwiftUI

// MARK: - 模型

/// 回收站条目类型：项目容器、普通文件、文件夹（含应用包）。
enum TweakBoxTrashKind: String {
    case project, file, folder
}

/// 回收站一条：条目目录、本体、原名、原父目录与删除时间。
struct TweakBoxTrashEntry: Identifiable, Hashable {
    /// 条目目录（.TweakBoxTrash/<uuid>，旧项目条目即项目根目录）。
    let root: URL
    /// 本体位置：新条目在条目目录内，旧项目条目即条目目录本身。
    let payload: URL
    let kind: TweakBoxTrashKind
    let originalName: String
    /// 原父目录相对 Documents 的路径，空串表示 Documents 根目录。
    let parent: String
    let deletedAt: Date?
    /// 本体总大小（文件夹/项目递归合计）。
    let size: Int64

    var id: String { root.path }
    var isDirectory: Bool { kind != .file }
}

// MARK: - 存储

/// 共用回收站存储：移入、列出、恢复、永久删除、清空、过期清理。
/// 文件页删除与项目删除都走这里，不各写一套。
enum TweakBoxTrashStore {
    static var documentsURL: URL { TweakBoxProjectStore.documentsURL }
    static var trashURL: URL {
        documentsURL.appendingPathComponent(".TweakBoxTrash", isDirectory: true)
    }
    private static let metadataName = ".tweakbox-trash.json"
    private static let layoutMarker = ".tweakbox-project-layout"
    private static let retention: TimeInterval = 7 * 24 * 3600

    /// 把单个文件/文件夹移入回收站，记录原位置以便恢复回原处。
    /// 已在回收站内的不再重复移入。
    @discardableResult
    static func moveToTrash(_ url: URL) -> Error? {
        move(url, kind: isDirectory(url) ? .folder : .file)
    }

    /// 批量移入回收站，返回失败个数。
    @discardableResult
    static func moveToTrash(_ urls: [URL]) -> Int {
        urls.reduce(0) { $0 + (moveToTrash($1) == nil ? 0 : 1) }
    }

    /// 把项目容器移入回收站，并从最近项目里移除。
    @discardableResult
    static func moveProjectToTrash(_ project: TweakBoxProject) -> Error? {
        let root = project.container ?? project.root
        if let error = move(root, kind: .project) { return error }
        var recent = UserDefaults.standard.stringArray(
            forKey: TweakBoxProjectStore.recentKey) ?? []
        recent.removeAll { $0 == project.folderName }
        UserDefaults.standard.set(recent, forKey: TweakBoxProjectStore.recentKey)
        return nil
    }

    private static func move(_ url: URL, kind: TweakBoxTrashKind) -> Error? {
        let fm = FileManager.default
        let source = url.standardizedFileURL
        guard fm.fileExists(atPath: source.path), source.path != trashURL.path,
              !source.path.hasPrefix(trashURL.path + "/") else {
            return trashError("无法移入回收站")
        }
        let entry = trashURL.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try fm.createDirectory(at: entry, withIntermediateDirectories: true)
            let payload = entry.appendingPathComponent(source.lastPathComponent)
            try fm.moveItem(at: source, to: payload)
            let record: [String: Any] = [
                "kind": kind.rawValue,
                "originalName": source.lastPathComponent,
                "parent": relativeParent(of: source),
                "deletedAt": Date().timeIntervalSince1970,
                "payload": source.lastPathComponent,
            ]
            let data = try JSONSerialization.data(withJSONObject: record)
            try data.write(to: entry.appendingPathComponent(metadataName),
                           options: .atomic)
            return nil
        } catch {
            // 移入失败时把本体尽量移回原处，不留半截条目。
            let payload = entry.appendingPathComponent(source.lastPathComponent)
            if fm.fileExists(atPath: payload.path),
               !fm.fileExists(atPath: source.path) {
                try? fm.moveItem(at: payload, to: source)
            }
            try? fm.removeItem(at: entry)
            return error
        }
    }

    /// 全部条目，按删除时间倒序；顺带清理过期条目。
    /// 旧项目条目（记录写在项目根目录里、本体即条目目录）同样读出。
    static func load() -> [TweakBoxTrashEntry] {
        prune()
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: trashURL.path)
        else { return [] }
        var out: [TweakBoxTrashEntry] = []
        for name in names {
            let root = trashURL.appendingPathComponent(name)
            guard isDirectory(root) else { continue }
            let record = metadata(at: root)
            var payload = root
            var kind = TweakBoxTrashKind.project
            var originalName = name
            var parent = "Projects"
            var deletedAt: Date?
            if let record {
                if let stamp = record["deletedAt"] as? Double {
                    deletedAt = Date(timeIntervalSince1970: stamp)
                }
                if let value = record["originalName"] as? String {
                    originalName = value
                }
                if let value = record["parent"] as? String { parent = value }
                if let payloadName = record["payload"] as? String {
                    payload = root.appendingPathComponent(payloadName)
                    kind = TweakBoxTrashKind(
                        rawValue: record["kind"] as? String ?? "")
                        ?? (isDirectory(payload) ? .folder : .file)
                }
            }
            guard fm.fileExists(atPath: payload.path) else { continue }
            out.append(TweakBoxTrashEntry(
                root: root, payload: payload, kind: kind,
                originalName: originalName, parent: parent,
                deletedAt: deletedAt, size: totalSize(of: payload)))
        }
        return out.sorted {
            ($0.deletedAt ?? .distantPast) > ($1.deletedAt ?? .distantPast)
        }
    }

    /// 清理超过保留期的条目。
    static func prune() {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: trashURL.path)
        else { return }
        let cutoff = Date().addingTimeInterval(-retention)
        for name in names {
            let root = trashURL.appendingPathComponent(name)
            if let stamp = metadata(at: root)?["deletedAt"] as? Double,
               Date(timeIntervalSince1970: stamp) < cutoff {
                try? fm.removeItem(at: root)
            }
        }
    }

    /// 恢复回原父目录；原父目录不在了则重建，
    /// 重名不覆盖，自动加 (2)、(3) 后缀。
    @discardableResult
    static func restore(_ entry: TweakBoxTrashEntry) -> Error? {
        let fm = FileManager.default
        guard entry.root.deletingLastPathComponent().path == trashURL.path,
              fm.fileExists(atPath: entry.payload.path),
              TweakBoxProjectStore.isValidName(entry.originalName)
        else { return trashError("无法恢复此项") }
        let parentURL = destinationParent(for: entry)
        var dest = parentURL.appendingPathComponent(entry.originalName)
        var suffix = 2
        while fm.fileExists(atPath: dest.path) {
            dest = parentURL.appendingPathComponent(
                "\(entry.originalName.prefix(80)) (\(suffix))")
            suffix += 1
        }
        do {
            try fm.createDirectory(at: parentURL, withIntermediateDirectories: true)
            if entry.kind == .project, let source = projectSource(in: entry.payload) {
                try relocateProjectContainer(entry.payload, source: source,
                                             destination: dest)
            } else {
                try fm.moveItem(at: entry.payload, to: dest)
            }
            // 旧项目条目的记录在本体里，恢复后清掉；新条目删条目目录。
            try? fm.removeItem(at: dest.appendingPathComponent(metadataName))
            if entry.payload != entry.root {
                try? fm.removeItem(at: entry.root)
            }
            if entry.kind == .project {
                TweakBoxProjectStore.recordRecent(
                    TweakBoxProjectStore.prepareProjectRoot(dest))
            }
            return nil
        } catch { return error }
    }

    /// 永久删除一条，不可恢复。
    @discardableResult
    static func deletePermanently(_ entry: TweakBoxTrashEntry) -> Error? {
        do {
            try FileManager.default.removeItem(at: entry.root)
            return nil
        } catch { return error }
    }

    /// 清空回收站，返回失败个数。
    @discardableResult
    static func empty() -> Int {
        var failures = 0
        for entry in load() where deletePermanently(entry) != nil {
            failures += 1
        }
        return failures
    }

    // MARK: - 内部

    private static func metadata(at root: URL) -> [String: Any]? {
        guard let data = try? Data(
            contentsOf: root.appendingPathComponent(metadataName))
        else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private static func isDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
            && isDir.boolValue
    }

    /// 原父目录相对 Documents 的路径；不在 Documents 内时记为空串，
    /// 恢复时落回 Documents 根目录，不写到沙盒外。
    private static func relativeParent(of url: URL) -> String {
        let parent = url.deletingLastPathComponent().path
        let documents = documentsURL.path
        if parent == documents { return "" }
        if parent.hasPrefix(documents + "/") {
            return String(parent.dropFirst(documents.count + 1))
        }
        return ""
    }

    private static func destinationParent(for entry: TweakBoxTrashEntry) -> URL {
        // 旧项目条目的 parent 是 "Projects" / "Documents" 标记，
        // 与相对路径口径一致地落回对应目录。
        if entry.parent == "Documents" { return documentsURL }
        let parts = entry.parent.split(separator: "/").map(String.init)
        guard !parts.contains("..") else { return documentsURL }
        return parts.reduce(documentsURL) {
            $0.appendingPathComponent($1, isDirectory: true)
        }
    }

    private static func totalSize(of url: URL) -> Int64 {
        let fm = FileManager.default
        guard isDirectory(url) else {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
            return Int64(size ?? 0)
        }
        var total: Int64 = 0
        let enumerator = fm.enumerator(
            at: url, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
        while let child = enumerator?.nextObject() as? URL {
            let values = try? child.resourceValues(
                forKeys: [.fileSizeKey, .isRegularFileKey])
            if values?.isRegularFile == true {
                total += Int64(values?.fileSize ?? 0)
            }
        }
        return total
    }

    /// 项目容器内的源码目录（布局标记记录的名字），没有则为 nil。
    private static func projectSource(in container: URL) -> URL? {
        guard let name = try? String(
            contentsOf: container.appendingPathComponent(layoutMarker),
            encoding: .utf8),
              TweakBoxProjectStore.isValidName(name), !name.hasPrefix(".")
        else { return nil }
        let source = container.appendingPathComponent(name, isDirectory: true)
        return isDirectory(source) ? source : nil
    }

    /// 恢复项目容器且重名改名时，源码子目录与布局标记同步改名。
    private static func relocateProjectContainer(
        _ container: URL, source: URL, destination: URL) throws {
        let fm = FileManager.default
        let name = destination.lastPathComponent
        let oldName = source.lastPathComponent
        let stagedSource = container.appendingPathComponent(name)
        let marker = container.appendingPathComponent(layoutMarker)
        let nameChanged = name != oldName
        if nameChanged { try fm.moveItem(at: source, to: stagedSource) }
        do {
            if nameChanged { try name.write(to: marker, atomically: true,
                                            encoding: .utf8) }
            try fm.moveItem(at: container, to: destination)
        } catch {
            if nameChanged {
                try? fm.moveItem(at: stagedSource, to: source)
                try? oldName.write(to: marker, atomically: true, encoding: .utf8)
            }
            throw error
        }
    }

    private static func trashError(_ message: String) -> NSError {
        NSError(domain: "TweakBoxTrash", code: 1,
                userInfo: [NSLocalizedDescriptionKey: message.tweakBoxLocalized])
    }
}

// MARK: - 列表页

/// 共用回收站页：文件页与项目入口打开同一页。
/// 长按/左滑恢复或永久删除，顶栏可清空；保留 7 天。
struct TweakBoxTrashView: View {
    @State private var entries: [TweakBoxTrashEntry] = []
    @State private var menuEntry: TweakBoxTrashEntry?
    @State private var deleteEntry: TweakBoxTrashEntry?
    @State private var showEmptyConfirm = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            if entries.isEmpty {
                TweakBoxEmptyState(icon: "trash", title: "回收站是空的")
                    .tweakBoxListRow()
            } else {
                ForEach(entries) { entry in
                    TweakBoxListRow(
                        title: entry.originalName,
                        subtitle: subtitle(entry),
                        textSpacing: 4) {
                        if entry.kind == .project {
                            TweakBoxGlassFileIcon(
                                icon: "shippingbox.fill",
                                color: TweakBoxTheme.iconColor)
                        } else {
                            TweakBoxGlassFileIcon(
                                path: entry.originalName,
                                isDirectory: entry.isDirectory
                                    && !["app", "framework", "appex", "bundle"]
                                        .contains((entry.originalName as NSString)
                                            .pathExtension.lowercased()))
                        }
                    }
                    .tweakBoxLongPress { menuEntry = entry }
                    .tweakBoxSwipeActions(id: "trash:\(entry.id)", actions: [
                        TweakBoxSwipeAction("恢复", icon: "arrow.counterclockwise",
                                            kind: .prominent) { restore(entry) },
                        TweakBoxSwipeAction("永久删除", icon: "trash",
                                            kind: .destructive) {
                            deleteEntry = entry
                        },
                    ])
                    .tweakBoxListRow(vertical: 5)
                }
            }
        }
        .listStyle(.plain)
        .tweakBoxPageStyle()
        .navigationTitle("回收站")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !entries.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("清空") { showEmptyConfirm = true }
                        .tweakBoxGlassBarTextButton(destructive: true)
                }
            }
        }
        .tweakBoxGlassMenu(isPresented: Binding(
            get: { menuEntry != nil }, set: { if !$0 { menuEntry = nil } }),
            title: menuEntry?.originalName ?? "",
            subtitle: menuEntry.map { subtitle($0) } ?? "",
            items: menuEntry.map { entry in
                [
                    TweakBoxGlassMenuItem("恢复", icon: "arrow.counterclockwise") {
                        restore(entry)
                    },
                    TweakBoxGlassMenuItem("永久删除", icon: "trash",
                                          destructive: true,
                                          separatorBefore: true) {
                        deleteEntry = entry
                    },
                ]
            } ?? [])
        .tweakBoxConfirmDialog(
            title: "永久删除“%@”？".tweakBoxFormat(deleteEntry?.originalName ?? ""),
            message: "删除后无法恢复。", confirmTitle: "永久删除",
            destructive: true,
            isPresented: Binding(
                get: { deleteEntry != nil },
                set: { if !$0 { deleteEntry = nil } })) {
            if let entry = deleteEntry,
               let error = TweakBoxTrashStore.deletePermanently(entry) {
                errorMessage = error.localizedDescription
            }
            deleteEntry = nil
            reload()
        }
        .tweakBoxConfirmDialog(
            title: "清空回收站？",
            message: "回收站里的 %@ 项将永久删除，无法恢复。"
                .tweakBoxFormat("\(entries.count)"),
            confirmTitle: "清空", destructive: true,
            isPresented: $showEmptyConfirm) {
            let failures = TweakBoxTrashStore.empty()
            reload()
            if failures > 0 {
                errorMessage = "%@ 项删除失败".tweakBoxFormat("\(failures)")
            }
        }
        .tweakBoxMessageDialog(title: "操作未完成", message: $errorMessage)
        .onAppear(perform: reload)
    }

    /// 日期在前、大小在后，与文件页副标题同一口径。
    private func subtitle(_ entry: TweakBoxTrashEntry) -> String {
        let deleted = entry.deletedAt.flatMap {
            $0.tweakBoxIsValidFileTime ? $0 : nil
        } ?? entry.payload.tweakBoxDisplayDate
        return "删除于 %@ · %@ · 保留 7 天".tweakBoxFormat(
            TweakBoxProjectRow.savedLabel(deleted), entry.size.tweakBoxFileSize)
    }

    private func restore(_ entry: TweakBoxTrashEntry) {
        if let error = TweakBoxTrashStore.restore(entry) {
            errorMessage = error.localizedDescription
        }
        reload()
    }

    private func reload() { entries = TweakBoxTrashStore.load() }
}

/// 文件 Tab 回收站导航目的地，与项目侧打开同一共用页。
enum TweakBoxTrashDestination: Hashable {
    case trash
}
