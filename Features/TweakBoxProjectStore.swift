// TweakBox 项目存储：扫描、创建、重命名、回收站、分享清单。
import Foundation

// MARK: - 模型

/// 一个项目源码目录（Documents/Projects/<name>/<name>，旧扁平布局扫描时升级）。
public struct TweakBoxProject: Identifiable, Hashable {
    public let root: URL
    public var id: String { root.path }
    /// 显示名优先级：control 的 Name > TweakBox.json 的 name > 文件夹名。
    public let name: String
    /// 是否为导入项目目录。
    public let isImported: Bool
    /// 目录内最新修改时间（或状态文件记录的保存时间）。
    public let lastSaved: Date?
    /// 文件数（不含隐藏文件和符号链接）。
    public let fileCount: Int

    public var folderName: String { root.lastPathComponent }
    var container: URL? { TweakBoxProjectStore.container(for: root) }
}

/// 回收站条目：项目及记录的原始名称、父目录和删除时间。
public struct TweakBoxTrashEntry {
    public let project: TweakBoxProject
    public let deletedAt: Date?
    public let originalName: String
    public let parent: String
}

// MARK: - 存储

/// 读取磁盘上的项目集合，不缓存；列表出现和回前台时重新扫描。
public enum TweakBoxProjectStore {

    public static var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
    }
    public static var projectsURL: URL {
        let url = documentsURL.appendingPathComponent("Projects", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    public static var trashURL: URL { documentsURL.appendingPathComponent(".TweakBoxTrash", isDirectory: true) }

    /// 最近项目文件夹名存储键，最多 20 个。
    public static let recentKey = "TweakBoxRecent"

    public static func isValidName(_ name: String) -> Bool {
        guard !name.isEmpty, name.count < 100,
              !name.contains("/"), !name.contains("\\"),
              name != ".", name != ".." else { return false }
        return !name.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }

    /// control 文件的 Name 行，没有则为 nil。
    public static func controlName(at root: URL) -> String? {
        guard let text = try? String(contentsOf: root.appendingPathComponent("control"), encoding: .utf8) else { return nil }
        for line in text.components(separatedBy: "\n") where line.hasPrefix("Name:") {
            let name = line.dropFirst(5).trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { return name }
        }
        return nil
    }

    /// 解析后的 TweakBox.json，缺失或损坏时为空字典。
    public static func manifest(at root: URL) -> [String: Any] {
        guard let data = try? Data(contentsOf: root.appendingPathComponent("TweakBox.json")),
              let value = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return value
    }

    /// 把配置写回 TweakBox.json（原子写）。
    public static func writeManifest(_ manifest: [String: Any], at root: URL) throws {
        let data = try JSONSerialization.data(withJSONObject: manifest, options: .prettyPrinted)
        try data.write(to: root.appendingPathComponent("TweakBox.json"), options: .atomic)
    }

    /// 读出配置、改完写回并刷新保存时间，设置页改单项共用。
    public static func updateManifest(at root: URL, _ mutate: (inout [String: Any]) -> Void) throws {
        var manifest = manifest(at: root)
        mutate(&manifest)
        try writeManifest(manifest, at: root)
        markSaved(root)
    }

    public static func displayName(at root: URL) -> String {
        if let control = controlName(at: root) { return control }
        if let name = manifest(at: root)["name"] as? String, !name.isEmpty { return name }
        if root.lastPathComponent.hasPrefix("Imported-") { return "导入工程" }
        return root.lastPathComponent
    }

    /// 最后保存时间与文件数。
    public static func lastSavedAndCount(at root: URL) -> (Date?, Int) {
        var latest: Date?
        if let data = try? Data(contentsOf: root.appendingPathComponent(".tweakbox-state.json")),
           let state = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let stamp = state["lastSaved"] as? Double {
            let saved = Date(timeIntervalSince1970: stamp)
            if saved.tweakBoxIsValidFileTime { latest = saved }
        }
        var count = 0
        let fm = FileManager.default
        if let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]) {
            for case let url as URL in enumerator {
                let name = url.lastPathComponent
                if name.hasPrefix(".") { enumerator.skipDescendants(); continue }
                let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                if values?.isSymbolicLink == true { enumerator.skipDescendants(); continue }
                if values?.isDirectory == true { continue }
                count += 1
                let date = url.tweakBoxDisplayDate
                if latest == nil || date > latest! { latest = date }
            }
        }
        return (latest ?? root.tweakBoxDisplayDate, count)
    }

    static let buildsDirectory = "Builds"
    static let attachmentsDirectory = "Attachments"
    /// 无归属构建与导入暂存都收在主文件夹 Projects 的隐藏区，
    /// 文件根目录只留 Projects 一个项目主文件夹。
    static let orphanBuildsDirectory = ".tweakbox-builds"
    static let importStagingPrefix = ".tweakbox-import-"
    private static let layoutMarker = ".tweakbox-project-layout"
    private static let migrationPrefix = ".tweakbox-project-migrate-"
    private static let layoutLock = NSRecursiveLock()

    private static func realDirectory(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else { return false }
        return values.isDirectory == true && values.isSymbolicLink != true
    }

    static func container(for root: URL) -> URL? {
        let parent = root.deletingLastPathComponent()
        guard TweakBoxProjectSourceRoot(parent.path) == root.path else { return nil }
        return parent
    }

    private static func folderStem(_ name: String, fallback: String) -> String {
        let reserved = [buildsDirectory.lowercased(), attachmentsDirectory.lowercased()]
        guard isValidName(name), !name.hasPrefix("."), !reserved.contains(name.lowercased()) else {
            return isValidName(fallback) && !fallback.hasPrefix(".") && !reserved.contains(fallback.lowercased())
                ? fallback : "项目"
        }
        return name
    }

    private static let attachmentOnlyMarker = ".tweakbox-project-attachment-owner"

    /// 仅当源目录已移入暂存区时恢复事务；空暂存区不持有项目数据。
    private static func finishMigration(_ stage: URL) throws -> URL? {
        let fm = FileManager.default
        let marker = stage.appendingPathComponent(layoutMarker)
        guard let name = try? String(contentsOf: marker, encoding: .utf8),
              folderStem(name, fallback: "") == name else { return nil }
        let stagedSource = stage.appendingPathComponent(name, isDirectory: true)
        guard realDirectory(stagedSource) else { return nil }
        let destination = projectsURL.appendingPathComponent(name, isDirectory: true)
        try fm.moveItem(at: stage, to: destination)
        return destination.appendingPathComponent(name, isDirectory: true)
    }

    /// 同卷重命名升级扁平项目；先写标记再移动，含隐藏文件，下次扫描可续跑。
    @discardableResult
    static func prepareProjectRoot(_ input: URL) -> URL {
        layoutLock.lock(); defer { layoutLock.unlock() }
        let fm = FileManager.default
        let input = input.standardizedFileURL
        if let source = TweakBoxProjectSourceRoot(input.path) {
            return URL(fileURLWithPath: source, isDirectory: true)
        }
        if container(for: input) != nil { return input }
        let parent = input.deletingLastPathComponent().path
        let managed = parent == projectsURL.path
            || (parent == documentsURL.path && input.lastPathComponent.hasPrefix("Imported-"))
        guard managed, realDirectory(input), !input.lastPathComponent.hasPrefix(".") else { return input }
        // 损坏或恢复一半的布局不包装成源码。
        if fm.fileExists(atPath: input.appendingPathComponent(layoutMarker).path) { return input }
        let stem = folderStem(displayName(at: input), fallback: input.lastPathComponent)
        var name = stem
        var suffix = 2
        while true {
            let destination = projectsURL.appendingPathComponent(name, isDirectory: true)
            let sameItem = parent == projectsURL.path && (try? fm.attributesOfItem(atPath: input.path)[.systemFileNumber] as? NSNumber).flatMap { inode in
                (try? fm.attributesOfItem(atPath: destination.path)[.systemFileNumber] as? NSNumber) == inode
            } == true
            if sameItem || !fm.fileExists(atPath: destination.path) { break }
            name = "\(String(stem.prefix(80))) (\(suffix))"
            suffix += 1
        }
        // 在旧位置仍存在时准备 UUID。
        let stage = projectsURL.appendingPathComponent(migrationPrefix + UUID().uuidString, isDirectory: true)
        var moved = false
        do {
            try fm.createDirectory(at: stage.appendingPathComponent(buildsDirectory), withIntermediateDirectories: true)
            try fm.createDirectory(at: stage.appendingPathComponent(attachmentsDirectory), withIntermediateDirectories: false)
            try name.write(to: stage.appendingPathComponent(layoutMarker), atomically: true, encoding: .utf8)
            try fm.moveItem(at: input, to: stage.appendingPathComponent(name, isDirectory: true))
            moved = true
            if let root = try finishMigration(stage) { return root }
        } catch {
            NSLog("TweakBox project layout migration %@: %@", input.lastPathComponent, error.localizedDescription)
        }
        if moved {
            let stagedSource = stage.appendingPathComponent(name, isDirectory: true)
            if (try? fm.moveItem(at: stagedSource, to: input)) == nil { return stagedSource }
        }
        try? fm.removeItem(at: stage)
        return input
    }

    /// 把散在文件根目录的旧构建目录收进主文件夹：最近一次构建归入
    /// 对应项目容器的 Builds，其余进隐藏区；正在构建的暂不移动。
    /// 顺带清掉超过一天的导入暂存（崩溃残留）。
    private static func collectLegacyBuilds(roots: [URL]) {
        let fm = FileManager.default
        let cutoff = Date().addingTimeInterval(-24 * 3600)
        for entry in (try? fm.contentsOfDirectory(at: projectsURL, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        where entry.lastPathComponent.hasPrefix(importStagingPrefix) && realDirectory(entry) {
            let modified = (try? entry.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let modified, modified < cutoff { try? fm.removeItem(at: entry) }
        }
        var referenced: [String: URL] = [:]
        for root in roots {
            guard let container = container(for: root),
                  let saved = UserDefaults.standard.string(forKey: "TweakBoxBuild-\(root.lastPathComponent)")
            else { continue }
            referenced[(saved as NSString).lastPathComponent] = container
        }
        for entry in (try? fm.contentsOfDirectory(at: documentsURL, includingPropertiesForKeys: nil)) ?? [] {
            let name = entry.lastPathComponent
            guard name.hasPrefix("Build-"), UUID(uuidString: String(name.dropFirst(6))) != nil,
                  realDirectory(entry) else { continue }
            let report = entry.appendingPathComponent("report.json")
            if !fm.fileExists(atPath: report.path) {
                let marker = entry.appendingPathComponent(".build-in-progress.json")
                let modified = (try? marker.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                if let modified, modified >= cutoff { continue }
            }
            let parent = referenced[name]?.appendingPathComponent(buildsDirectory, isDirectory: true)
                ?? projectsURL.appendingPathComponent(orphanBuildsDirectory, isDirectory: true)
            let destination = parent.appendingPathComponent(name, isDirectory: true)
            guard !fm.fileExists(atPath: destination.path) else { continue }
            try? fm.createDirectory(at: parent, withIntermediateDirectories: true)
            try? fm.moveItem(at: entry, to: destination)
        }
    }

    static func projectRoots() -> [URL] {
        layoutLock.lock(); defer { layoutLock.unlock() }
        let fm = FileManager.default
        let stages = (try? fm.contentsOfDirectory(at: projectsURL, includingPropertiesForKeys: nil)) ?? []
        var roots: [URL] = []
        for stage in stages where stage.lastPathComponent.hasPrefix(migrationPrefix) && realDirectory(stage) {
            do { _ = try finishMigration(stage) }
            catch {
                if let name = try? String(contentsOf: stage.appendingPathComponent(layoutMarker), encoding: .utf8),
                   folderStem(name, fallback: "") == name {
                    let source = stage.appendingPathComponent(name, isDirectory: true)
                    if realDirectory(source) { roots.append(source) }
                }
                NSLog("TweakBox could not resume project migration: %@", error.localizedDescription)
            }
        }
        for parent in [projectsURL, documentsURL] {
            let candidates = (try? fm.contentsOfDirectory(at: parent, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles])) ?? []
            for candidate in candidates.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where realDirectory(candidate) {
                if parent.path == documentsURL.path && !candidate.lastPathComponent.hasPrefix("Imported-") { continue }
                if fm.fileExists(atPath: candidate.appendingPathComponent(attachmentOnlyMarker).path) { continue }
                let root = prepareProjectRoot(candidate)
                if root != candidate || !fm.fileExists(atPath: candidate.appendingPathComponent(layoutMarker).path) {
                    roots.append(root)
                }
            }
        }
        var seen: Set<String> = []
        let unique = roots.filter { seen.insert($0.path).inserted }
        collectLegacyBuilds(roots: unique)
        return unique
    }

    /// 全部项目，按最后保存时间排序。
    public static func loadProjects() -> [TweakBoxProject] {
        let roots = projectRoots()
        var projects = roots.map { root -> TweakBoxProject in
            let (date, count) = lastSavedAndCount(at: root)
            return TweakBoxProject(root: root, name: displayName(at: root),
                                isImported: root.lastPathComponent.hasPrefix("Imported-"),
                                lastSaved: date, fileCount: count)
        }
        projects.sort {
            switch ($0.lastSaved, $1.lastSaved) {
            case let (a?, b?): return a != b ? a > b : $0.name.localizedStandardCompare($1.name) == .orderedAscending
            case (_?, nil): return true
            case (nil, _?): return false
            default: return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
        }
        return projects
    }

    /// 回收站项目及记录的原始名称、父目录和删除时间。
    public static func loadTrash() -> [TweakBoxTrashEntry] {
        let fm = FileManager.default
        pruneTrash()
        guard let names = try? fm.contentsOfDirectory(atPath: trashURL.path) else { return [] }
        var out: [TweakBoxTrashEntry] = []
        for name in names {
            let root = trashURL.appendingPathComponent(name)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: root.path, isDirectory: &isDir), isDir.boolValue else { continue }
            var deletedAt: Date?; var originalName = name; var parent = "Projects"
            if let entry = trashEntry(at: root) {
                if let stamp = entry["deletedAt"] as? Double { deletedAt = Date(timeIntervalSince1970: stamp) }
                if let n = entry["originalName"] as? String { originalName = n }
                if let p = entry["parent"] as? String { parent = p }
            }
            let (date, count) = lastSavedAndCount(at: root)
            out.append(TweakBoxTrashEntry(
                project: TweakBoxProject(root: root, name: originalName, isImported: false,
                                         lastSaved: date, fileCount: count),
                deletedAt: deletedAt, originalName: originalName, parent: parent))
        }
        return out.sorted { ($0.deletedAt ?? .distantPast) > ($1.deletedAt ?? .distantPast) }
    }

    /// 清理超过 7 天的回收站条目。
    public static func pruneTrash() {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: trashURL.path) else { return }
        let cutoff = Date().addingTimeInterval(-7 * 24 * 3600)
        for name in names {
            let root = trashURL.appendingPathComponent(name)
            if let stamp = trashEntry(at: root)?["deletedAt"] as? Double,
               Date(timeIntervalSince1970: stamp) < cutoff {
                try? fm.removeItem(at: root)
            }
        }
    }

    private static func trashEntry(at root: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: root.appendingPathComponent(".tweakbox-trash.json"))
        else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    // MARK: - 最近项目

    public static func recordRecent(_ root: URL) {
        var recent = UserDefaults.standard.stringArray(forKey: recentKey) ?? []
        recent.removeAll { $0 == root.lastPathComponent }
        recent.insert(root.lastPathComponent, at: 0)
        if recent.count > 20 { recent.removeLast(recent.count - 20) }
        UserDefaults.standard.set(recent, forKey: recentKey)
    }

    // MARK: - 删除与恢复

    /// 移入回收站，保留 7 天。
    @discardableResult
    public static func moveToTrash(_ project: TweakBoxProject) -> Error? {
        layoutLock.lock(); defer { layoutLock.unlock() }
        let fm = FileManager.default
        let root = project.container ?? project.root
        do {
            try fm.createDirectory(at: trashURL, withIntermediateDirectories: true)
            let parent = root.deletingLastPathComponent()
            let parentName = parent == projectsURL ? "Projects" : "Documents"
            let entry: [String: Any] = ["originalName": root.lastPathComponent, "parent": parentName,
                                        "deletedAt": Date().timeIntervalSince1970]
            let data = try JSONSerialization.data(withJSONObject: entry)
            try data.write(to: root.appendingPathComponent(".tweakbox-trash.json"), options: .atomic)
            let dest = trashURL.appendingPathComponent(UUID().uuidString)
            do {
                try fm.moveItem(at: root, to: dest)
            } catch {
                // 移动失败时清掉刚写入的回收站记录，不污染原项目。
                try? fm.removeItem(at: root.appendingPathComponent(".tweakbox-trash.json"))
                throw error
            }
            var recent = UserDefaults.standard.stringArray(forKey: recentKey) ?? []
            recent.removeAll { $0 == project.folderName }
            UserDefaults.standard.set(recent, forKey: recentKey)
            return nil
        } catch { return error }
    }

    /// 把回收站项目恢复到记录的父目录。
    @discardableResult
    public static func restoreFromTrash(root: URL, originalName: String, parent: String) -> Error? {
        layoutLock.lock(); defer { layoutLock.unlock() }
        let fm = FileManager.default
        guard root.deletingLastPathComponent().path == trashURL.path, realDirectory(root),
              isValidName(originalName), !originalName.hasPrefix(".") else { return layoutError("无法恢复此项目") }
        let source = trashSource(in: root)
        let parentURL = source != nil || parent == "Projects" ? projectsURL : documentsURL
        var dest = parentURL.appendingPathComponent(originalName)
        var suffix = 2
        while fm.fileExists(atPath: dest.path) {
            dest = parentURL.appendingPathComponent("\(originalName.prefix(80)) (\(suffix))")
            suffix += 1
        }
        do {
            if let source {
                try relocateContainer(root, source: source, destination: dest)
            } else {
                try fm.moveItem(at: root, to: dest)
            }
            try? fm.removeItem(at: dest.appendingPathComponent(".tweakbox-trash.json"))
            recordRecent(prepareProjectRoot(dest))
            return nil
        } catch { return error }
    }

    private static func trashSource(in root: URL) -> URL? {
        guard let name = try? String(contentsOf: root.appendingPathComponent(layoutMarker), encoding: .utf8),
              folderStem(name, fallback: "") == name else { return nil }
        let source = root.appendingPathComponent(name, isDirectory: true)
        return realDirectory(source) ? source : nil
    }

    private static func layoutError(_ message: String, code: Int = 1) -> NSError {
        NSError(domain: "TweakBoxProject", code: code,
                userInfo: [NSLocalizedDescriptionKey: message])
    }

    private static func relocateContainer(_ container: URL, source: URL, destination: URL) throws {
        let fm = FileManager.default
        let name = destination.lastPathComponent
        let oldName = source.lastPathComponent
        let stagedSource = container.appendingPathComponent(name)
        let marker = container.appendingPathComponent(layoutMarker)
        let nameChanged = name != oldName
        if nameChanged { try fm.moveItem(at: source, to: stagedSource) }
        do {
            if nameChanged { try name.write(to: marker, atomically: true, encoding: .utf8) }
            try fm.moveItem(at: container, to: destination)
        } catch {
            if nameChanged {
                try? fm.moveItem(at: stagedSource, to: source)
                try? oldName.write(to: marker, atomically: true, encoding: .utf8)
            }
            throw error
        }
    }

    // MARK: - 重命名

    /// 重命名项目显示名：同步写 TweakBox.json 与 control，失败回滚。
    @discardableResult
    public static func rename(_ project: TweakBoxProject, to name: String) -> Error? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        layoutLock.lock(); defer { layoutLock.unlock() }
        guard folderStem(trimmed, fallback: "") == trimmed else {
            return layoutError("项目名称不应包含路径字符")
        }
        let fm = FileManager.default
        let container = project.container
        let destination = projectsURL.appendingPathComponent(trimmed, isDirectory: true)
        let move = container.map { $0.lastPathComponent != trimmed } ?? false
        if move, fm.fileExists(atPath: destination.path) { return layoutError("同名项目已存在") }
        let manifestURL = project.root.appendingPathComponent("TweakBox.json")
        let controlURL = project.root.appendingPathComponent("control")
        let oldManifest = try? Data(contentsOf: manifestURL)
        let oldControl = try? String(contentsOf: controlURL, encoding: .utf8)
        do {
            var config = manifest(at: project.root)
            config["name"] = trimmed
            try writeManifest(config, at: project.root)
            if let control = oldControl {
                var lines = control.components(separatedBy: "\n")
                var found = false
                for i in lines.indices where lines[i].hasPrefix("Name:") {
                    lines[i] = "Name: \(trimmed)"; found = true
                }
                if !found { lines.insert("Name: \(trimmed)", at: 0) }
                do {
                    try lines.joined(separator: "\n").write(to: controlURL, atomically: true, encoding: .utf8)
                } catch {
                    if let old = oldManifest { try? old.write(to: manifestURL) }
                    else { try? FileManager.default.removeItem(at: manifestURL) }
                    return error
                }
            }
            if let container, move {
                try relocateContainer(container, source: project.root, destination: destination)
                let source = destination.appendingPathComponent(trimmed, isDirectory: true)
                // 最近构建记录随容器改名，构建日志继续指向同一目录。
                let defaults = UserDefaults.standard
                if let saved = defaults.string(forKey: "TweakBoxBuild-\(project.folderName)") {
                    defaults.set(saved.replacingOccurrences(
                        of: "Projects/\(project.folderName)/",
                        with: "Projects/\(trimmed)/"),
                                 forKey: "TweakBoxBuild-\(trimmed)")
                    defaults.removeObject(forKey: "TweakBoxBuild-\(project.folderName)")
                }
                markSaved(source)
                recordRecent(source)
            } else {
                markSaved(project.root)
            }
            return nil
        } catch {
            if let oldManifest { try? oldManifest.write(to: manifestURL, options: .atomic) }
            else { try? fm.removeItem(at: manifestURL) }
            if let oldControl { try? oldControl.write(to: controlURL, atomically: true, encoding: .utf8) }
            return error
        }
    }

    // MARK: - 保存时间

    public static func markSaved(_ root: URL) {
        let data = try? JSONSerialization.data(withJSONObject: ["lastSaved": Date().timeIntervalSince1970])
        try? data?.write(to: root.appendingPathComponent(".tweakbox-state.json"), options: .atomic)
    }

    // MARK: - 创建

    public enum ProjectKind: String, CaseIterable {
        case objc = "Objective-C"
        case logos = "Logos"
        case pureDylib = "纯动态库"
    }

    /// 创建项目：主文件夹内临时目录写模板后升级为
    /// Documents/Projects/<name>/<name> 容器布局。
    public static func createProject(name: String, package: String, author: String,
                                     version: String, target: String,
                                     kind: ProjectKind) -> Result<URL, Error> {
        func fail(_ message: String) -> Result<URL, Error> {
            .failure(layoutError(message, code: 2))
        }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard folderStem(trimmedName, fallback: "") == trimmedName else { return fail("请输入有效项目名称。") }
        let idPattern = "^[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)+$"
        let idRegex = try? NSRegularExpression(pattern: idPattern)
        func idOK(_ s: String) -> Bool {
            guard let r = idRegex else { return false }
            return r.numberOfMatches(in: s, range: NSRange(s.startIndex..., in: s)) > 0
        }
        guard idOK(package), !author.isEmpty, !version.isEmpty,
              !version.contains(where: { $0.isWhitespace }),
              !author.contains("\n"), idOK(target) else {
            return fail("请填写有效包标识、目标 ID、作者及无空白字符的版本号。")
        }
        let fm = FileManager.default
        let root = projectsURL.appendingPathComponent(trimmedName)
        guard !fm.fileExists(atPath: root.path) else { return fail("同名项目已存在，请使用其他名称，已有文件会保留。") }
        let temp = projectsURL.appendingPathComponent(".tweakbox-creating-\(UUID().uuidString)")
        do {
            try fm.createDirectory(at: temp, withIntermediateDirectories: true)
            let isLogos = kind == .logos
            let isLib = kind == .pureDylib
            let source = isLogos ? "Tweak.xm" : "Tweak.m"
            let code = isLogos
                ? "#import <UIKit/UIKit.h>\n\n%hook UIViewController\n- (void)viewDidAppear:(BOOL)animated {\n    %orig;\n    NSLog(@\"Built on iPhone\");\n}\n%end\n"
                : "#import <Foundation/Foundation.h>\n\n@interface TweakGreeting : NSObject\n+ (NSString *)message;\n@end\n\n@implementation TweakGreeting\n+ (NSString *)message {\n    return @\"Hello from iPhone\";\n}\n@end\n"
            try code.write(to: temp.appendingPathComponent(source), atomically: true, encoding: .utf8)
            let product = package.components(separatedBy: ".").last ?? package
            var config: [String: Any] = [
                "name": trimmedName,
                "productName": String(product.prefix(24)),
                "sources": [source],
                "frameworks": isLogos ? ["Foundation", "UIKit", "CydiaSubstrate"] : ["Foundation", "UIKit"],
                "package": !isLib,
                "optimization": UserDefaults.standard.string(forKey: "TweakBoxOptimization") ?? "release-speed",
            ]
            try writeManifest(config, at: temp)
            if !isLib {
                let filter: [String: Any] = ["Filter": ["Bundles": [target]]]
                let filterData = try PropertyListSerialization.data(fromPropertyList: filter, format: .xml, options: 0)
                try filterData.write(to: temp.appendingPathComponent("\(trimmedName).plist"), options: .atomic)
                let control = "Package: \(package)\nName: \(trimmedName)\nVersion: \(version)\nArchitecture: iphoneos-arm64\nDescription: Built with TweakBox\nMaintainer: \(author)\nAuthor: \(author)\nSection: Tweaks\n"
                try control.write(to: temp.appendingPathComponent("control"), atomically: true, encoding: .utf8)
            }
            try fm.moveItem(at: temp, to: root)
            let projectRoot = prepareProjectRoot(root)
            markSaved(projectRoot)
            recordRecent(projectRoot)
            return .success(projectRoot)
        } catch {
            try? fm.removeItem(at: temp)
            return .failure(error)
        }
    }

    // MARK: - 分享

    /// 分享源码 ZIP 的文件清单（排除 Git 历史、本地状态、密钥与构建缓存）；完整归档含全部文件。
    public static func shareableFiles(at root: URL, sourceOnly: Bool) -> [URL] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey]) else { return [] }
        var files: [URL] = []
        let excluded: Set<String> = [".git", ".tweakbox-state.json", ".tweakbox-trash.json", "build", "DerivedData", ".DS_Store"]
        for case let url as URL in enumerator {
            let name = url.lastPathComponent
            if sourceOnly && (excluded.contains(name) || name.hasPrefix(".")) {
                enumerator.skipDescendants(); continue
            }
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey])
            if values?.isDirectory == true { continue }
            files.append(url)
        }
        return files
    }
}
