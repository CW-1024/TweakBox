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

/// 自绘阅览页：玻璃顶栏（关闭/文件名/分享）加圆角玻璃内容卡，
/// 不用系统 QuickLook 全屏外观；全系统同效果。
struct TweakBoxGlassPreviewView: View {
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
                HStack(spacing: TweakBoxTheme.rowSpacing) {
                    TweakBoxGlassFileIcon(path: "", isDirectory: true)
                    Text(isExcluded ? "不能移动到源文件夹内" : "选择此文件夹")
                        .font(TweakBoxTheme.titleFont)
                        .foregroundStyle(TweakBoxTheme.primaryText)
                    Spacer()
                }
                .tweakBoxGlassRow()
            }
            .buttonStyle(.plain)
            .disabled(isExcluded)
            .opacity(isExcluded ? 0.45 : 1)
            .tweakBoxListRow(vertical: 5)
            if didLoad && folders.isEmpty {
                TweakBoxEmptyState(icon: "folder", title: "没有子文件夹",
                                detail: "可直接选择当前文件夹。")
                    .tweakBoxListRow()
            }
            ForEach(folders, id: \.path) { folder in
                Button { nextFolder = folder } label: {
                    HStack(spacing: TweakBoxTheme.rowSpacing) {
                        TweakBoxGlassFileIcon(path: "", isDirectory: true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(folder.lastPathComponent).font(TweakBoxTheme.titleFont)
                                .foregroundStyle(TweakBoxTheme.primaryText)
                            if let count = itemCounts[folder.path] {
                                Text("%@ 项".tweakBoxFormat("\(count)"))
                                    .font(TweakBoxTheme.secondaryFont)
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
        .tweakBoxNavigationDestination(item: $nextFolder) { folder in
            TweakBoxFolderPickerView(directory: folder, excluded: excluded,
                                     onCancel: onCancel, onSelect: onSelect)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(TweakBoxGlassBackground())
        .tweakBoxGlassNavigationBar()
        .navigationTitle(directory.lastPathComponent == "Documents" ? "文件" : directory.lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let onCancel {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: onCancel).tweakBoxGlassBarTextButton()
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
                HStack(spacing: TweakBoxTheme.rowSpacing) {
                    TweakBoxGlassFileIcon(path: item.name, isDirectory: item.isDirectory)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .font(TweakBoxTheme.titleFont)
                            .foregroundStyle(TweakBoxTheme.primaryText)
                            .lineLimit(2)
                        Text(item.isDirectory ? "文件夹".tweakBoxLocalized
                            : (UTType(filenameExtension: item.url.pathExtension)?
                                .localizedDescription ?? "文件".tweakBoxLocalized))
                            .font(TweakBoxTheme.secondaryFont)
                            .foregroundStyle(TweakBoxTheme.secondaryText)
                    }
                    Spacer()
                }
                .tweakBoxGlassRow()
                .tweakBoxListRow(vertical: 5)
                propertyRow(icon: "textformat", title: "名称", value: item.name)
                propertyRow(icon: "doc", title: "类型",
                            value: item.isDirectory ? "文件夹".tweakBoxLocalized
                                : (UTType(filenameExtension: item.url.pathExtension)?
                                    .localizedDescription ?? "文件".tweakBoxLocalized))
                if item.isDirectory {
                    propertyRow(icon: "internaldrive", title: "大小",
                                value: folderSize.map {
                                    ByteCountFormatter.string(fromByteCount: $0,
                                                              countStyle: .file)
                                } ?? "计算中…".tweakBoxLocalized)
                    propertyRow(icon: "folder", title: "包含",
                                value: fileCount.map {
                                    "%@ 个文件".tweakBoxFormat("\($0)")
                                } ?? "计算中…".tweakBoxLocalized)
                } else {
                    propertyRow(icon: "internaldrive", title: "大小",
                                value: ByteCountFormatter.string(
                                    fromByteCount: freshSize ?? item.size,
                                    countStyle: .file))
                }
                propertyRow(icon: "calendar", title: "修改日期",
                            value: (freshModified ?? item.modified).tweakBoxHasKnownTime
                                ? (freshModified ?? item.modified)
                                    .formatted(date: .long, time: .shortened)
                                : "未知时间".tweakBoxLocalized)
                HStack(spacing: TweakBoxTheme.rowSpacing) {
                    TweakBoxIconBadge("link")
                    VStack(alignment: .leading, spacing: 4) {
                        Text("路径".tweakBoxLocalized)
                            .font(TweakBoxTheme.bodyFont)
                            .foregroundStyle(TweakBoxTheme.primaryText)
                        Text(item.url.path)
                            .font(TweakBoxTheme.captionFont)
                            .foregroundStyle(TweakBoxTheme.secondaryText)
                            .textSelection(.enabled)
                    }
                    Spacer()
                }
                .tweakBoxGlassRow()
                .tweakBoxListRow(vertical: 5)
            }
            .scrollContentBackground(.hidden)
            .background(TweakBoxGlassBackground())
            .tweakBoxGlassNavigationBar()
            .navigationTitle("属性")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }.tweakBoxGlassBarTextButton(prominent: true)
                }
            }
            .onAppear { computeFolderSize() }
        }
    }

    /// 属性行：行首底块加名称与值。
    private func propertyRow(icon: String, title: String, value: String) -> some View {
        HStack(spacing: TweakBoxTheme.rowSpacing) {
            TweakBoxIconBadge(icon)
            Text(title.tweakBoxLocalized)
                .font(TweakBoxTheme.bodyFont)
                .foregroundStyle(TweakBoxTheme.primaryText)
            Spacer()
            Text(value)
                .font(TweakBoxTheme.bodyFont)
                .foregroundStyle(TweakBoxTheme.secondaryText)
                .multilineTextAlignment(.trailing)
        }
        .tweakBoxGlassRow()
        .tweakBoxListRow(vertical: 5)
    }

    private func computeFolderSize() {
        let values = try? item.url.resourceValues(
            forKeys: [.fileSizeKey, .contentModificationDateKey])
        freshSize = Int64(values?.fileSize ?? 0)
        freshModified = values?.contentModificationDate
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

/// 其他 App 分享/打开进来的文件落到 Documents，同名自动改名。
/// 返回落盘位置供入口给用户反馈；失败返回 nil，不假装已导入。
enum TweakBoxIncomingFile {
    @discardableResult
    static func receive(_ url: URL) -> URL? {
        guard url.isFileURL else { return nil }
        let fm = FileManager.default
        let documents = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard fm.fileExists(atPath: url.path) else { return nil }
        let sourcePath = url.standardizedFileURL.path
        let documentsPath = documents.standardizedFileURL.path
        // 已在 Documents 里（原地打开，含子文件夹）不复制一份副本；
        // 系统分享落的 Inbox 副本除外，移到根目录不留双份。
        let inboxPath = documents.appendingPathComponent("Inbox").standardizedFileURL.path
        if sourcePath.hasPrefix(documentsPath + "/"), !sourcePath.hasPrefix(inboxPath + "/") {
            NotificationCenter.default.post(name: .tweakBoxIncomingFile, object: url)
            return url
        }
        let destination = TweakBoxUniqueURL.make(in: documents, name: url.lastPathComponent)
        do {
            // 文件、文件夹、包目录同走 copy/move，不按扩展名过滤格式。
            if sourcePath.hasPrefix(inboxPath + "/") {
                try fm.moveItem(at: url, to: destination)
            } else {
                try fm.copyItem(at: url, to: destination)
            }
        } catch { return nil }
        NotificationCenter.default.post(name: .tweakBoxIncomingFile, object: destination)
        return destination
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
