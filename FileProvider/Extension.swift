// 文件提供者扩展：把项目目录暴露给系统「文件」App 与其他 App。
// 后备存储是 App Group 容器的 Projects，主 App 的
// Documents/Projects 是指向它的符号链接，两边读写同一份文件。
import FileProvider
import UniformTypeIdentifiers

final class FileProviderExtension: NSObject, NSFileProviderReplicatedExtension {
    let domain: NSFileProviderDomain
    private let manager: NSFileProviderManager

    required init(domain: NSFileProviderDomain) {
        self.domain = domain
        manager = NSFileProviderManager(for: domain)!
        super.init()
        try? FileManager.default.createDirectory(
            at: Self.projectsURL, withIntermediateDirectories: true)
    }

    func invalidate() {}

    /// App Group 容器里的项目目录；组不可达时退回扩展沙盒，
    /// 域名仍可打开但看不到主 App 项目（签名剥掉组时如此）。
    static var projectsURL: URL {
        let base = TweakBoxAppGroup.containerURL()
            ?? FileManager.default.urls(
                for: .documentDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Projects", isDirectory: true)
    }

    /// 标识即相对路径，根容器为 .rootContainer。
    private func url(for identifier: NSFileProviderItemIdentifier) -> URL {
        identifier == .rootContainer
            ? Self.projectsURL
            : Self.projectsURL.appendingPathComponent(identifier.rawValue)
    }
    private func itemIdentifier(for url: URL) -> NSFileProviderItemIdentifier {
        let root = Self.projectsURL.path
        guard url.path.hasPrefix(root + "/") else { return .rootContainer }
        return NSFileProviderItemIdentifier(
            String(url.path.dropFirst(root.count + 1)))
    }

    func item(
        for identifier: NSFileProviderItemIdentifier,
        request: NSFileProviderRequest,
        completionHandler: @escaping (NSFileProviderItem?, Error?) -> Void
    ) -> Progress {
        let url = url(for: identifier)
        guard FileManager.default.fileExists(atPath: url.path) else {
            completionHandler(nil, NSFileProviderError(.noSuchItem))
            return Progress()
        }
        completionHandler(FileProviderItem(url: url, identifier: itemIdentifier(for: url)), nil)
        return Progress()
    }

    func fetchContents(
        for itemIdentifier: NSFileProviderItemIdentifier,
        version requestedVersion: NSFileProviderItemVersion?,
        request: NSFileProviderRequest,
        completionHandler: @escaping (URL?, NSFileProviderItem?, Error?) -> Void
    ) -> Progress {
        let url = url(for: itemIdentifier)
        guard FileManager.default.fileExists(atPath: url.path) else {
            completionHandler(nil, nil, NSFileProviderError(.noSuchItem))
            return Progress()
        }
        completionHandler(url, FileProviderItem(url: url, identifier: itemIdentifier), nil)
        return Progress()
    }

    func createItem(
        basedOn itemTemplate: NSFileProviderItem,
        fields: NSFileProviderItemFields,
        contents url: URL?,
        options: NSFileProviderCreateItemOptions = [],
        request: NSFileProviderRequest,
        completionHandler: @escaping (NSFileProviderItem?, NSFileProviderItemFields, Bool, Error?) -> Void
    ) -> Progress {
        let parent = self.url(for: itemTemplate.parentItemIdentifier)
        let destination = parent.appendingPathComponent(itemTemplate.filename)
        do {
            if itemTemplate.contentType == .folder {
                try FileManager.default.createDirectory(
                    at: destination, withIntermediateDirectories: true)
            } else if let url {
                try FileManager.default.copyItem(at: url, to: destination)
            } else {
                FileManager.default.createFile(atPath: destination.path, contents: nil)
            }
            completionHandler(
                FileProviderItem(url: destination, identifier: itemIdentifier(for: destination)),
                [], false, nil)
        } catch {
            completionHandler(nil, fields, false, error)
        }
        return Progress()
    }

    func modifyItem(
        _ item: NSFileProviderItem,
        baseVersion version: NSFileProviderItemVersion,
        changedFields: NSFileProviderItemFields,
        contents newContents: URL?,
        options: NSFileProviderModifyItemOptions = [],
        request: NSFileProviderRequest,
        completionHandler: @escaping (NSFileProviderItem?, NSFileProviderItemFields, Bool, Error?) -> Void
    ) -> Progress {
        let current = url(for: item.itemIdentifier)
        var destination = current
        do {
            if changedFields.contains(.parentItemIdentifier)
                || changedFields.contains(.filename) {
                destination = url(for: item.parentItemIdentifier)
                    .appendingPathComponent(item.filename)
                if destination.path != current.path {
                    try FileManager.default.moveItem(at: current, to: destination)
                }
            }
            if changedFields.contains(.contents), let newContents {
                _ = try FileManager.default.replaceItemAt(
                    destination, withItemAt: newContents)
            }
            completionHandler(
                FileProviderItem(url: destination, identifier: itemIdentifier(for: destination)),
                [], false, nil)
        } catch {
            completionHandler(nil, changedFields, false, error)
        }
        return Progress()
    }

    func deleteItem(
        identifier: NSFileProviderItemIdentifier,
        baseVersion version: NSFileProviderItemVersion,
        options: NSFileProviderDeleteItemOptions = [],
        request: NSFileProviderRequest,
        completionHandler: @escaping (Error?) -> Void
    ) -> Progress {
        do {
            try FileManager.default.removeItem(at: url(for: identifier))
            completionHandler(nil)
        } catch {
            completionHandler(error)
        }
        return Progress()
    }

    func enumerator(
        for containerItemIdentifier: NSFileProviderItemIdentifier,
        request: NSFileProviderRequest
    ) throws -> NSFileProviderEnumerator {
        FileProviderEnumerator(
            container: containerItemIdentifier,
            url: url(for: containerItemIdentifier),
            root: Self.projectsURL)
    }
}

/// 目录枚举：直属子项一次给全；变化枚举返回当前锚点，
/// 主 App 变更后 signalEnumerator 触发系统重新枚举。
final class FileProviderEnumerator: NSObject, NSFileProviderEnumerator {
    private let container: NSFileProviderItemIdentifier
    private let url: URL
    private let root: URL

    init(container: NSFileProviderItemIdentifier, url: URL, root: URL) {
        self.container = container
        self.url = url
        self.root = root
    }

    func invalidate() {}

    func enumerateItems(
        for observer: NSFileProviderEnumerationObserver,
        startingAt page: NSFileProviderPage
    ) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
        let items = names.sorted().map { name -> FileProviderItem in
            let child = url.appendingPathComponent(name)
            let relative = String(child.path.dropFirst(root.path.count + 1))
            return FileProviderItem(
                url: child, identifier: NSFileProviderItemIdentifier(relative))
        }
        observer.didEnumerate(items)
        observer.finishEnumerating(upTo: nil)
    }

    func enumerateChanges(
        for observer: NSFileProviderChangeObserver,
        from anchor: NSFileProviderSyncAnchor
    ) {
        observer.finishEnumeratingChanges(upTo: anchor, moreComing: false)
    }

    func currentSyncAnchor(
        completionHandler: @escaping (NSFileProviderSyncAnchor?) -> Void
    ) {
        completionHandler(NSFileProviderSyncAnchor(Data([1])))
    }
}

/// 文件/文件夹条目：属性直接读后备存储。
final class FileProviderItem: NSObject, NSFileProviderItem {
    private let url: URL
    let itemIdentifier: NSFileProviderItemIdentifier

    init(url: URL, identifier: NSFileProviderItemIdentifier) {
        self.url = url
        itemIdentifier = identifier
    }

    var parentItemIdentifier: NSFileProviderItemIdentifier {
        let parent = url.deletingLastPathComponent()
        let root = FileProviderExtension.projectsURL
        guard parent.path.hasPrefix(root.path + "/") else { return .rootContainer }
        return NSFileProviderItemIdentifier(
            String(parent.path.dropFirst(root.path.count + 1)))
    }
    var filename: String {
        itemIdentifier == .rootContainer ? "TweakBox" : url.lastPathComponent
    }
    private var values: URLResourceValues? {
        try? url.resourceValues(forKeys: [
            .isDirectoryKey, .fileSizeKey, .contentModificationDateKey,
            .creationDateKey])
    }
    var contentType: UTType {
        if values?.isDirectory == true { return .folder }
        return UTType(filenameExtension: url.pathExtension) ?? .data
    }
    var capabilities: NSFileProviderItemCapabilities {
        [.allowsReading, .allowsWriting, .allowsRenaming, .allowsDeleting,
         .allowsReparenting, .allowsAddingSubItems]
    }
    var documentSize: NSNumber? {
        values?.fileSize.map { NSNumber(value: $0) }
    }
    var contentModificationDate: Date? { values?.contentModificationDate }
    var creationDate: Date? { values?.creationDate }
    var itemVersion: NSFileProviderItemVersion {
        let stamp = values?.contentModificationDate?.timeIntervalSince1970 ?? 0
        return NSFileProviderItemVersion(
            contentVersion: Data("\(stamp)".utf8), metadataVersion: Data([1]))
    }
}
