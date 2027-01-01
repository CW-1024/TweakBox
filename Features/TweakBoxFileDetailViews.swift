// TweakBox 文件详情：自绘阅览、目标文件夹、属性、压缩、分享与证书信息。
import SwiftUI
import QuickLook
import UniformTypeIdentifiers
import Security
import CryptoKit

// MARK: - 自绘阅览（玻璃外框，内容渲染保留多格式支持）

struct TweakBoxPreviewTarget: Identifiable {
    let url: URL
    var id: String { url.path }
}

/// 自绘阅览页：微透顶栏（关闭/分享）加圆角玻璃内容卡，
/// 不用系统 QuickLook 全屏外观；全系统同效果。
struct TweakBoxGlassPreviewView: View {
    @TweakBoxLanguageWatch private var languageWatch
    let url: URL
    let onClose: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var share: TweakBoxShareItems?
    var body: some View {
        VStack(spacing: 0) {
            TweakBoxGlassChromeBar(title: url.lastPathComponent, onClose: onClose,
                                   trailingIcon: "square.and.arrow.up") {
                share = TweakBoxShareItems(items: [url])
            }
            TweakBoxQuickLookContent(url: url)
                .clipShape(RoundedRectangle(cornerRadius: TweakBoxTheme.glassRadius,
                                            style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: TweakBoxTheme.glassRadius,
                                          style: .continuous)
                    .strokeBorder(TweakBoxTheme.glassStroke(dark: scheme == .dark),
                                  lineWidth: 0.8))
                .padding(TweakBoxTheme.pageInset)
        }
        .background(TweakBoxGlassBackground())
        .sheet(item: $share) { TweakBoxShareSheet(items: $0.items) }
    }
}

/// QuickLook 内容渲染桥接（仅渲染文件内容，外框自绘）。
private struct TweakBoxQuickLookContent: UIViewControllerRepresentable {
    let url: URL
    func makeCoordinator() -> Coordinator { Coordinator(url: url) }
    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        controller.view.backgroundColor = .clear
        return controller
    }
    func updateUIViewController(_ controller: QLPreviewController, context: Context) {}
    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController,
                               previewItemAt index: Int) -> QLPreviewItem {
            url as NSURL
        }
    }
}

// MARK: - 目标文件夹选择（移动/复制）

struct TweakBoxFolderPickerView: View {
    @TweakBoxLanguageWatch private var languageWatch
    let directory: URL
    /// 移动时禁选的源文件夹（自身与子目录不能作目标）。
    var excluded: [URL] = []
    var onCancel: (() -> Void)?
    let onSelect: (URL) -> Void
    @AppStorage("TweakBoxShowHiddenFiles") private var showHidden = false
    @State private var folders: [URL] = []
    @State private var didLoad = false
    /// 各子文件夹直属内容个数（不含隐藏项，与选择器可见口径一致）。
    @State private var itemCounts: [String: Int] = [:]
    @State private var nextFolder: URL?
    /// 顶栏标题：根目录「选择目标文件夹」，子文件夹跟随文件夹名。
    private var isDocumentsRoot: Bool {
        directory.standardizedFileURL
            == FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].standardizedFileURL
    }
    private var barTitle: String {
        isDocumentsRoot ? "选择目标文件夹" : directory.lastPathComponent
    }

    init(directory: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0],
         excluded: [URL] = [], onCancel: (() -> Void)? = nil,
         onSelect: @escaping (URL) -> Void) {
        self.directory = directory
        self.excluded = excluded
        self.onCancel = onCancel
        self.onSelect = onSelect
    }

    private var isExcluded: Bool {
        let path = directory.standardizedFileURL.path
        return excluded.contains {
            let source = $0.standardizedFileURL.path
            return path == source || path.hasPrefix(source + "/")
        }
    }

    var body: some View {
        List {
            Button { onSelect(directory) } label: {
                TweakBoxListRow(title: (isExcluded ? "不能移动到源文件夹内" : "选择此文件夹")
                                    .tweakBoxLocalized) {
                    TweakBoxGlassFileIcon(path: "", isDirectory: true)
                }
            }
            .buttonStyle(.plain)
            .disabled(isExcluded)
            .opacity(isExcluded ? TweakBoxTheme.disabledOpacity : 1)
            .tweakBoxListRow(vertical: 5)
            if didLoad && folders.isEmpty {
                TweakBoxEmptyState(icon: "folder", title: "没有子文件夹",
                                detail: "可直接选择当前文件夹。")
                    .tweakBoxListRow()
            }
            ForEach(folders, id: \.path) { folder in
                Button { nextFolder = folder } label: {
                    TweakBoxListRow(
                        title: folder.lastPathComponent,
                        subtitle: itemCounts[folder.path].map {
                            "%@ 项".tweakBoxFormat("\($0)")
                        } ?? "", options: .init(textSpacing: 3)) {
                        TweakBoxGlassFileIcon(path: "", isDirectory: true)
                    } trailing: {
                        TweakBoxChevron()
                    }
                }
                .buttonStyle(.plain)
                .tweakBoxListRow(vertical: 5)
            }
        }
        .tweakBoxNavigationDestination(item: $nextFolder) { folder in
            TweakBoxFolderPickerView(directory: folder, excluded: excluded,
                                     onCancel: onCancel, onSelect: onSelect)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(TweakBoxGlassBackground())
        .tweakBoxGlassNavigationBar(title: barTitle, localized: isDocumentsRoot)
        .toolbar {
            if let onCancel {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消".tweakBoxLocalized, action: onCancel).tweakBoxGlassBarTextButton()
                }
            }
        }
        .onAppear {
            let folder = directory
            let hidden = showHidden
            DispatchQueue.global(qos: .userInitiated).async {
                let urls = (try? FileManager.default.contentsOfDirectory(
                    at: folder, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
                let loaded = urls.filter {
                    (hidden || !$0.lastPathComponent.hasPrefix("."))
                        && ((try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false)
                }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
                var counts: [String: Int] = [:]
                for folder in loaded {
                    let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
                    counts[folder.path] = hidden ? names.count
                        : names.filter { !$0.hasPrefix(".") }.count
                }
                DispatchQueue.main.async { folders = loaded; itemCounts = counts; didLoad = true }
            }
        }
    }
}

// MARK: - 属性

struct TweakBoxFilePropertiesView: View {
    @TweakBoxLanguageWatch private var languageWatch
    @Environment(\.dismiss) private var dismiss
    let item: TweakBoxFileItem
    @State private var folderSize: Int64?
    @State private var fileCount: Int?
    /// 打开时现读大小/日期，不用列表未补齐的快照（0 字节/远古日期）。
    @State private var freshSize: Int64?
    @State private var freshModified: Date?

    var body: some View {
        NavigationStack {
            Form {
                // 文件图标头：类型底块加名称与类型。
                TweakBoxListRow(
                    title: item.name,
                    subtitle: item.isDirectory ? "文件夹".tweakBoxLocalized
                        : (UTType(filenameExtension: item.url.pathExtension)?
                            .localizedDescription ?? "文件".tweakBoxLocalized), options: .init(titleLineLimit: 2)) {
                    TweakBoxGlassFileIcon(path: item.name, isDirectory: item.isDirectory)
                }
                .tweakBoxListRow(vertical: 5)
                propertyRow(icon: "textformat", title: "名称", value: item.name)
                propertyRow(icon: "doc", title: "类型",
                            value: item.isDirectory ? "文件夹".tweakBoxLocalized
                                : (UTType(filenameExtension: item.url.pathExtension)?
                                    .localizedDescription ?? "文件".tweakBoxLocalized))
                if item.isDirectory {
                    propertyRow(icon: "internaldrive", title: "大小",
                                value: folderSize?.tweakBoxFileSize
                                    ?? "计算中…".tweakBoxLocalized)
                    propertyRow(icon: "folder", title: "包含",
                                value: fileCount.map {
                                    "%@ 个文件".tweakBoxFormat("\($0)")
                                } ?? "计算中…".tweakBoxLocalized)
                } else {
                    propertyRow(icon: "internaldrive", title: "大小",
                                value: (freshSize ?? item.size).tweakBoxFileSize)
                }
                propertyRow(icon: "calendar", title: "修改日期",
                            value: (freshModified ?? item.url.tweakBoxDisplayDate)
                                .formatted(date: .long, time: .shortened))
                TweakBoxListRow(icon: "link", title: "路径".tweakBoxLocalized,
                                subtitle: item.url.path,
                                options: .init(titleFont: TweakBoxTheme.bodyFont, subtitleFont: TweakBoxTheme.captionFont, textSpacing: 4, subtitleSelectable: true))
                .tweakBoxListRow(vertical: 5)
            }
            .scrollContentBackground(.hidden)
            .background(TweakBoxGlassBackground())
            .tweakBoxGlassNavigationBar(title: "属性")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成".tweakBoxLocalized) { dismiss() }.tweakBoxGlassBarTextButton(prominent: true)
                }
            }
            .onAppear { computeFolderSize() }
        }
    }

    /// 属性行：行首底块加名称与值。
    private func propertyRow(icon: String, title: String, value: String) -> some View {
        TweakBoxListRow(icon: icon, title: title.tweakBoxLocalized, options: .init(titleFont: TweakBoxTheme.bodyFont)) {
            Text(value)
                .font(TweakBoxTheme.bodyFont)
                .foregroundStyle(TweakBoxTheme.secondaryText)
                .multilineTextAlignment(.trailing)
        }
        .tweakBoxListRow(vertical: 5)
    }

    private func computeFolderSize() {
        let values = try? item.url.resourceValues(forKeys: [.fileSizeKey])
        freshSize = Int64(values?.fileSize ?? 0)
        freshModified = item.url.tweakBoxDisplayDate
        guard item.isDirectory else { return }
        let root = item.url
        DispatchQueue.global(qos: .utility).async {
            var total: Int64 = 0
            var count = 0
            if let enumerator = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey]) {
                for case let url as URL in enumerator {
                    let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
                    if values?.isDirectory != true {
                        total += Int64(values?.fileSize ?? 0)
                        count += 1
                    }
                }
            }
            DispatchQueue.main.async { folderSize = total; fileCount = count }
        }
    }
}

// MARK: - zip 压缩

enum TweakBoxFileZip {
    /// 把一个或多个文件/文件夹流式压成 zip 写到 destination。
    /// 成功返回 nil，失败返回可直接展示的原因（含取消）。
    /// 不复制暂存：大文件不占双倍空间，多文件/空目录/隐藏文件原样保留，
    /// zip64 与 UTF-8 文件名由写入层保证。
    static func makeZip(urls: [URL], to destination: URL,
                        cancellation: Progress? = nil,
                        progress: ((Int, UInt64) -> Void)? = nil) -> String? {
        makeZip(entries: urls.map { ($0, $0.lastPathComponent) }, to: destination,
                cancellation: cancellation, progress: progress)
    }

    /// 按指定相对路径压 zip，保留子目录结构，不把文件压扁到根部。
    static func makeZip(entries: [(url: URL, relativePath: String)],
                        to destination: URL,
                        cancellation: Progress? = nil,
                        progress: ((Int, UInt64) -> Void)? = nil) -> String? {
        var error: NSError?
        let report: TweakBoxArchiveProgress? = progress.map { report in
            { files, bytes in report(Int(files), bytes) }
        }
        let ok = TweakBoxCreateZipArchive(
            entries.map { $0.url }, entries.map { $0.relativePath },
            destination, cancellation, report, &error)
        return ok ? nil : (error?.localizedDescription ?? "压缩失败".tweakBoxLocalized)
    }
}

struct TweakBoxShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items,
                                                  applicationActivities: nil)
        // iPad 上分享面板以 popover 呈现，没有锚点会直接崩溃；
        // 锚到自身视图中心、不显示箭头，iPhone 上无影响。
        if let popover = controller.popoverPresentationController {
            popover.sourceView = controller.view
            popover.sourceRect = CGRect(x: controller.view.bounds.midX,
                                        y: controller.view.bounds.midY,
                                        width: 0, height: 0)
            popover.permittedArrowDirections = []
        }
        return controller
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {
        // 布局后 bounds 才有实际尺寸，锚点跟随视图中心更新。
        if let popover = vc.popoverPresentationController,
           !vc.view.bounds.isEmpty {
            popover.sourceView = vc.view
            popover.sourceRect = CGRect(x: vc.view.bounds.midX,
                                        y: vc.view.bounds.midY,
                                        width: 0, height: 0)
            popover.permittedArrowDirections = []
        }
    }
}

extension Notification.Name {
    /// 外部文件已落到 Documents，文件列表收到后刷新。
    static let tweakBoxIncomingFile = Notification.Name("TweakBoxIncomingFile")
}

/// 其他 App 分享/打开进来的文件接收中心：落到 Documents 根目录，
/// 同名自动改名。入口有三路——场景回调（冷启动连接选项与
/// 热启动 openURLContexts）、SwiftUI onOpenURL、启动/回前台扫
/// Inbox 兜底；场景生命周期下 AppDelegate 收不到文件 URL。
/// 三路同一次分享可能重复送达，按源路径短时去重只处理一次；
/// 每条结果（成功/失败及原因）都进 messages 队列由入口逐条提示，
/// 冷启动时界面未就绪先缓冲，不静默。全部在主线程调用。

// MARK: - 分享导入一次性诊断（定位后整块删除）

/// 一次性诊断：接收链路每步追加写 Documents 根目录日志，
/// 用户分享一次后在文件页打开日志即可定位断在哪一环。
/// 启动时记录签名后实际生效的配置：三个文件共享键、bundle id、
/// 文档类型、URL scheme、包内扩展是否还在、App Group 容器
/// 是否可达可写、Documents/Inbox/ShareInbox 实际内容——
/// 对比签名工具开/关文件访问两次启动的日志，即可看出
/// 开关改写了什么、沙盒为何只在开启时出现在系统文件 App。
/// 分享扩展把自己的日志写进共享容器，主 App 扫到时合并进来。
/// 定位完成后整块删除，并删各入口的 log 调用与扩展侧日志。
enum TweakBoxIncomingDiag {
    private static let lock = NSLock()

    static func logLaunch() {
        let fm = FileManager.default
        let info = Bundle.main.infoDictionary ?? [:]
        log("App 启动；bundleId=\(Bundle.main.bundleIdentifier ?? "无") "
            + "显示名=\(info["CFBundleDisplayName"] ?? info["CFBundleName"] ?? "无") "
            + "版本=\(info["CFBundleShortVersionString"] ?? "?")(\(info["CFBundleVersion"] ?? "?"))")
        log("三键实际值 UIFileSharingEnabled=\(describe(info["UIFileSharingEnabled"])) "
            + "LSSupportsOpeningDocumentsInPlace=\(describe(info["LSSupportsOpeningDocumentsInPlace"])) "
            + "UISupportsDocumentBrowser=\(describe(info["UISupportsDocumentBrowser"]))")
        // 签名工具可能增删/改写共享相关键：把沾边的键全列出来对比。
        let related = info.keys.filter {
            $0.contains("File") || $0.contains("Document")
                || $0.contains("Supports") || $0.contains("InPlace")
                || $0.contains("Browser") || $0.contains("Sharing")
        }.sorted()
        log("共享相关键: " + (related.isEmpty ? "无" : related.map {
            "\($0)=\(describe(info[$0]))"
        }.joined(separator: " ")))
        if let types = info["CFBundleDocumentTypes"] as? [[String: Any]] {
            for type in types {
                log("文档类型 内容=\(type["LSItemContentTypes"] ?? "无") "
                    + "角色=\(type["CFBundleTypeRole"] ?? "无") "
                    + "rank=\(type["LSHandlerRank"] ?? "无")")
            }
        } else {
            log("文档类型: 无（CFBundleDocumentTypes 缺失）")
        }
        let schemes = (info["CFBundleURLTypes"] as? [[String: Any]] ?? [])
            .flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        log("URL scheme: \(schemes.isEmpty ? "无" : schemes.joined(separator: ","))")
        // 包内扩展与描述文件：签名工具剥掉扩展/换描述文件时这里看得出。
        let bundle = Bundle.main.bundleURL
        log("包内 PlugIns: \(listing(bundle.appendingPathComponent("PlugIns")))")
        log("embedded.mobileprovision 存在="
            + "\(fm.fileExists(atPath: bundle.appendingPathComponent("embedded.mobileprovision").path))")
        let documents = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        log("Documents=\(documents.path)")
        log("Documents 内容: \(listing(documents))")
        log("Inbox 内容: \(listing(documents.appendingPathComponent("Inbox")))")
        logGroupContainer()
        mergeExtensionLog()
    }

    /// App Group 容器可达性：entitlement 被签名剥掉、或签名
    /// 改了 bundle id 与 group 前缀对不上时 containerURL 为 nil，
    /// 分享扩展写的文件主 App 就取不到。
    static func logGroupContainer() {
        let fm = FileManager.default
        guard let container = fm.containerURL(
            forSecurityApplicationGroupIdentifier: "group.com.tweakbox.app")
        else {
            log("App Group 容器: 不可达（containerURL=nil，entitlement 缺失或被剥）")
            return
        }
        let probe = container.appendingPathComponent(".tweakbox-diag-probe")
        var writable = "可写"
        do {
            try Data("probe".utf8).write(to: probe)
            try fm.removeItem(at: probe)
        } catch {
            writable = "不可写: \(error.localizedDescription)"
        }
        log("App Group 容器: \(container.path) \(writable)")
        log("ShareInbox 内容: \(listing(container.appendingPathComponent("ShareInbox")))")
    }

    /// 分享扩展日志在共享容器根目录：合并进主日志后删源文件，
    /// 扩展没运行/容器不可达时这里没有新行，本身就是证据。
    static func mergeExtensionLog() {
        let fm = FileManager.default
        guard let container = fm.containerURL(
            forSecurityApplicationGroupIdentifier: "group.com.tweakbox.app")
        else { return }
        let file = container.appendingPathComponent("TweakBox诊断日志-扩展.txt")
        guard let text = try? String(contentsOf: file, encoding: .utf8),
              !text.isEmpty else { return }
        for line in text.split(separator: "\n") {
            log("[扩展] \(line)")
        }
        try? fm.removeItem(at: file)
    }

    /// 目录内容清单（最多 30 项）：不存在与为空分开记录。
    static func listing(_ url: URL) -> String {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return "不存在" }
        guard let items = try? fm.contentsOfDirectory(atPath: url.path)
        else { return "存在但读不了" }
        if items.isEmpty { return "空" }
        let names = items.sorted().prefix(30).joined(separator: ", ")
        return "\(items.count) 项: \(names)"
    }

    private static func describe(_ value: Any?) -> String {
        guard let value else { return "缺失" }
        if let number = value as? NSNumber {
            return number.boolValue ? "true" : "false"
        }
        return String(describing: value)
    }

    static func log(_ line: String) {
        lock.lock()
        defer { lock.unlock() }
        let documents = FileManager.default.urls(
            for: .documentDirectory, in: .userDomainMask)[0]
        let file = documents.appendingPathComponent("TweakBox诊断日志.txt")
        let stamp = ISO8601DateFormatter().string(from: Date())
        let text = "[\(stamp)] \(line)\n"
        if let handle = try? FileHandle(forWritingTo: file) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(text.utf8))
        } else {
            try? Data(text.utf8).write(to: file)
        }
    }
}

final class TweakBoxIncomingCenter: ObservableObject {
    static let shared = TweakBoxIncomingCenter()
    /// 待提示的导入结果，入口取走后清空。
    @Published private(set) var messages: [String] = []
    /// 近期处理过的源路径：多路重复送达只认第一次，
    /// 记录结果供同名重复送达时压掉多余的失败提示。
    private var handled: [String: (date: Date, name: String, ok: Bool)] = [:]

    private init() {}

    func takeMessages() -> [String] {
        defer { messages = [] }
        return messages
    }

    /// 系统拷贝模式（原地打开关闭）分享落 Documents/Inbox：
    /// 启动与回前台扫一遍移到根目录，送达事件丢了也不丢文件。
    func sweepInbox() {
        sweepShareInbox()
        let fm = FileManager.default
        let inbox = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Inbox")
        guard let items = try? fm.contentsOfDirectory(
            at: inbox, includingPropertiesForKeys: nil) else {
            TweakBoxIncomingDiag.log(
                "扫 Inbox：\(TweakBoxIncomingDiag.listing(inbox))")
            return
        }
        TweakBoxIncomingDiag.log("扫 Inbox：\(items.count) 项 "
            + items.map(\.lastPathComponent).joined(separator: ", "))
        for item in items {
            // 系统附带的 .DS_Store 不是用户分享的文件，清掉不导入。
            if item.lastPathComponent == ".DS_Store" {
                try? fm.removeItem(at: item)
            } else {
                receive(item)
            }
        }
    }

    /// 分享扩展把文件拷进 App Group 共享容器 ShareInbox：
    /// 启动/回前台扫一遍导入 Documents，取走后删源文件，
    /// 不重复导入。无 App Group 权限时容器为空，静默跳过。
    private func sweepShareInbox() {
        let fm = FileManager.default
        TweakBoxIncomingDiag.mergeExtensionLog()
        guard let container = fm.containerURL(
            forSecurityApplicationGroupIdentifier: "group.com.tweakbox.app")
        else {
            TweakBoxIncomingDiag.log("扫 ShareInbox：容器不可达（containerURL=nil）")
            return
        }
        let inbox = container.appendingPathComponent("ShareInbox")
        guard let items = try? fm.contentsOfDirectory(
            at: inbox, includingPropertiesForKeys: nil), !items.isEmpty
        else {
            TweakBoxIncomingDiag.log(
                "扫 ShareInbox：\(TweakBoxIncomingDiag.listing(inbox))")
            return
        }
        TweakBoxIncomingDiag.log("扫 ShareInbox：\(items.count) 项 "
            + items.map(\.lastPathComponent).joined(separator: ", "))
        for item in items {
            if item.lastPathComponent == ".DS_Store" {
                try? fm.removeItem(at: item)
            } else {
                receive(item)
                try? fm.removeItem(at: item)
            }
        }
    }

    func receive(_ url: URL) {
        TweakBoxIncomingDiag.log("receive: \(url.absoluteString)")
        guard url.isFileURL else {
            TweakBoxIncomingDiag.log("判定：不是文件链接")
            messages.append("导入“%@”失败：%@".tweakBoxFormat(
                url.lastPathComponent, "不是文件链接".tweakBoxLocalized))
            return
        }
        let fm = FileManager.default
        let documents = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        // 路径规范化再比对与去重：/var 与 /private/var 是同一目录，
        // 文件已被另一路移走时符号链接解析不再生效，
        // 只靠 resolvingSymlinksInPath 会对不上、重复处理并误报失败。
        let sourcePath = Self.canonicalPath(url)
        let documentsPath = Self.canonicalPath(documents)
        let inboxPath = Self.canonicalPath(
            documents.appendingPathComponent("Inbox"))
        let inInbox = sourcePath.hasPrefix(inboxPath + "/")
        let now = Date()
        handled = handled.filter { now.timeIntervalSince($0.value.date) < 10 }
        if let previous = handled[sourcePath] {
            // Inbox 里的文件处理成功后已被移走：同路径又出现
            // 文件只能是刚分享进来的新一份（同名连发），
            // 不能按重复送达吞掉，否则文件卡在 Inbox 无提示。
            let isNewArrival = inInbox && previous.ok
                && fm.fileExists(atPath: url.path)
            guard isNewArrival else {
                TweakBoxIncomingDiag.log("判定：去重跳过 \(sourcePath)")
                // 上次处理失败的文件还留在 Inbox：去重窗口
                // 过后自动再扫一次重试，不等下次回前台。
                if inInbox, !previous.ok,
                   fm.fileExists(atPath: url.path) {
                    let wait = 10.5 - now.timeIntervalSince(previous.date)
                    DispatchQueue.main.asyncAfter(
                        deadline: .now() + max(wait, 0.5)) { [weak self] in
                        self?.sweepInbox()
                    }
                }
                return
            }
            handled[sourcePath] = nil
        }
        let name = url.lastPathComponent
        TweakBoxIncomingDiag.log("源路径=\(sourcePath) 存在=\(fm.fileExists(atPath: url.path)) 安全作用域=\(scoped)")
        guard fm.fileExists(atPath: url.path) else {
            // 同一分享的另一路已成功导入（源已被移走）：
            // 这是重复送达，不再补一条失败提示。
            let duplicate = handled.values.contains {
                $0.ok && $0.name == name
            }
            handled[sourcePath] = (now, name, duplicate)
            if !duplicate {
                messages.append("导入“%@”失败：%@".tweakBoxFormat(
                    name, "源文件不存在".tweakBoxLocalized))
            }
            return
        }
        // 已在 Documents 里（含子文件夹）不复制一份副本；
        // 系统分享落的 Inbox 副本除外，移到根目录不留双份。
        if sourcePath.hasPrefix(documentsPath + "/"), !inInbox {
            TweakBoxIncomingDiag.log("判定：已在 Documents 内，不拷贝")
            handled[sourcePath] = (now, name, true)
            NotificationCenter.default.post(
                name: .tweakBoxIncomingFile, object: url)
            messages.append("已导入“%@”，在文件 Tab 查看"
                .tweakBoxFormat(name))
            return
        }
        let destination = TweakBoxUniqueURL.make(
            in: documents, name: name)
        do {
            // 文件、文件夹、包目录同走 copy/move，不按扩展名过滤格式。
            if inInbox {
                try fm.moveItem(at: url, to: destination)
            } else {
                // 沙盒外文件/文件夹/包：安全作用域内拷贝进来。
                // 直拷失败先走文件协调读（等对方写完/物化，
                // 有沙盒的 App 的 Documents 内文件常需协调），
                // 再逐项递归拷贝兜底，不只打开 App 没文件。
                do { try fm.copyItem(at: url, to: destination) }
                catch {
                    try? fm.removeItem(at: destination)
                    do { try coordinatedCopy(from: url, to: destination) }
                    catch {
                        try? fm.removeItem(at: destination)
                        try copyTree(from: url, to: destination)
                    }
                }
            }
        } catch {
            TweakBoxIncomingDiag.log("拷贝失败: \(error.localizedDescription)")
            try? fm.removeItem(at: destination)
            handled[sourcePath] = (now, name, false)
            messages.append("导入“%@”失败：%@".tweakBoxFormat(
                name, error.localizedDescription))
            return
        }
        TweakBoxIncomingDiag.log("拷贝成功 -> \(destination.path)")
        handled[sourcePath] = (now, name, true)
        // 导入落盘统一当前时间，文件页看到的是导入日期。
        TweakBoxStampImportedTree(destination)
        NotificationCenter.default.post(
            name: .tweakBoxIncomingFile, object: destination)
        messages.append("已导入“%@”，在文件 Tab 查看"
            .tweakBoxFormat(destination.lastPathComponent))
    }

    /// 路径规范化：解析符号链接后把 /var、/tmp 等统一成
    /// /private 前缀写法，文件不存在时解析不生效也对得上。
    private static func canonicalPath(_ url: URL) -> String {
        var path = url.resolvingSymlinksInPath().standardizedFileURL.path
        for prefix in ["/var/", "/tmp/", "/etc/"]
        where path.hasPrefix(prefix) {
            path = "/private" + path
        }
        return path
    }

    /// 文件协调拷贝：协调读源文件再拷贝，失败抛协调或拷贝错误。
    private func coordinatedCopy(from source: URL,
                                 to destination: URL) throws {
        var coordinateError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(
            readingItemAt: source, options: [],
            error: &coordinateError) { coordinatedURL in
            do {
                try FileManager.default.copyItem(
                    at: coordinatedURL, to: destination)
            } catch { copyError = error }
        }
        if let coordinateError { throw coordinateError }
        if let copyError { throw copyError }
    }

    /// 逐项递归拷贝目录树（文件、子文件夹、包目录），符号链接按链接本身复制。
    private func copyTree(from source: URL, to destination: URL) throws {
        let fm = FileManager.default
        let values = try source.resourceValues(
            forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        if values.isSymbolicLink == true || values.isDirectory != true {
            try fm.copyItem(at: source, to: destination)
            return
        }
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        for child in try fm.contentsOfDirectory(
            at: source, includingPropertiesForKeys: nil) {
            try copyTree(from: child,
                         to: destination.appendingPathComponent(
                            child.lastPathComponent))
        }
    }
}

// MARK: - 证书 / 描述文件只读属性

struct TweakBoxCertificateTarget: Identifiable {
    let item: TweakBoxFileItem
    let object: Any
    var id: String { item.id }
}

/// 本地解析证书与描述文件供只读查看：描述文件取内嵌 plist，
/// 证书取名称/序列号/指纹，p12 无密码能开才显示证书，
/// 需要密码时明确说明，不索取、不保存密码。
enum TweakBoxCertificateInfo {
    static func parse(url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        switch url.pathExtension.lowercased() {
        case "mobileprovision":
            return provisioning(data)
        case "p12":
            return pkcs12(data)
        case "pem", "key":
            return pem(data)
        default:
            return certificate(data)
        }
    }

    /// 描述文件是 CMS 签名包，内嵌 XML plist 在 <?xml 与 </plist> 之间。
    private static func provisioning(_ data: Data) -> [String: Any]? {
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8)),
              end.upperBound > start.lowerBound,
              let object = try? PropertyListSerialization.propertyList(
                from: data[start.lowerBound..<end.upperBound], options: [], format: nil),
              let dict = object as? [String: Any] else { return nil }
        return dict
    }

    private static func pkcs12(_ data: Data) -> [String: Any]? {
        var items: CFArray?
        let options = [kSecImportExportPassphrase as String: ""] as CFDictionary
        let status = SecPKCS12Import(data as CFData, options, &items)
        guard status == errSecSuccess,
              let entries = items as? [NSDictionary],
              let identity = entries.first?[kSecImportItemIdentity as String] else {
            return ["说明".tweakBoxLocalized:
                        "需要密码才能查看证书内容".tweakBoxLocalized]
        }
        var certificate: SecCertificate?
        SecIdentityCopyCertificate(identity as! SecIdentity, &certificate)
        guard let certificate else { return nil }
        return fields(certificate)
    }

    private static func pem(_ data: Data) -> [String: Any]? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        if text.contains("PRIVATE KEY") {
            return ["说明".tweakBoxLocalized: "私钥文件".tweakBoxLocalized]
        }
        let base64 = text.components(separatedBy: .newlines)
            .filter { !$0.hasPrefix("-----") }
            .joined()
        guard let der = Data(base64Encoded: base64) else { return nil }
        return certificate(der)
    }

    private static func certificate(_ data: Data) -> [String: Any]? {
        guard let certificate = SecCertificateCreateWithData(nil, data as CFData)
        else { return nil }
        return fields(certificate)
    }

    private static func fields(_ certificate: SecCertificate) -> [String: Any] {
        var result: [String: Any] = [:]
        if let summary = SecCertificateCopySubjectSummary(certificate) as String? {
            result["名称".tweakBoxLocalized] = summary
        }
        var error: Unmanaged<CFError>?
        if let serial = SecCertificateCopySerialNumberData(certificate, &error) as Data? {
            result["序列号".tweakBoxLocalized] = hex(serial)
        }
        let der = SecCertificateCopyData(certificate) as Data
        result["SHA-1 指纹".tweakBoxLocalized] =
            hex(Data(Insecure.SHA1.hash(data: der)))
        return result
    }

    private static func hex(_ data: Data) -> String {
        data.map { String(format: "%02X", $0) }.joined(separator: ":")
    }
}
