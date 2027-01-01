// TweakBox 文件详情：自绘阅览、目标文件夹、属性、压缩、分享与证书信息。
import SwiftUI
import QuickLook
import UniformTypeIdentifiers
import Security
import CryptoKit
import PDFKit
import Photos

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
            Group {
                if TweakBoxImageViewerView.isImage(url) {
                    TweakBoxImageViewerView(url: url)
                } else if url.pathExtension.lowercased() == "pdf" {
                    TweakBoxPDFViewerView(url: url)
                } else {
                    TweakBoxQuickLookContent(url: url)
                }
            }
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


// MARK: - 图片查看器

/// 图片查看：双指缩放/拖动、左右滑同目录图片、长按保存/分享。
struct TweakBoxImageViewerView: View {
    let url: URL
    @State private var urls: [URL] = []
    @State private var index = 0
    @State private var share: TweakBoxShareItems?
    @State private var message: String?

    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "heic", "heics", "heif", "webp",
        "bmp", "tiff", "tif", "avif", "ico", "icns",
    ]
    static func isImage(_ url: URL) -> Bool {
        imageExtensions.contains(url.pathExtension.lowercased())
    }

    var body: some View {
        TabView(selection: $index) {
            ForEach(Array(urls.enumerated()), id: \.offset) { offset, file in
                TweakBoxZoomableImage(url: file)
                    .tag(offset)
                    .onLongPressGesture { saveOrShare(file) }
            }
        }
        .tabViewStyle(.page(indexDisplayMode: urls.count > 1 ? .automatic : .never))
        .onAppear {
            let directory = url.deletingLastPathComponent()
            let siblings = ((try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: nil)) ?? [])
                .filter { Self.isImage($0) }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            urls = siblings.isEmpty ? [url] : siblings
            index = urls.firstIndex(of: url) ?? 0
        }
        .sheet(item: $share) { TweakBoxShareSheet(items: $0.items) }
        .tweakBoxMessageDialog(title: "提示", message: $message)
    }

    /// 长按：保存到相册并可分享（先请求相册添加权限）。
    private func saveOrShare(_ file: URL) {
        guard let image = UIImage(contentsOfFile: file.path) else {
            share = TweakBoxShareItems(items: [file])
            return
        }
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            DispatchQueue.main.async {
                guard status == .authorized || status == .limited else {
                    share = TweakBoxShareItems(items: [file])
                    return
                }
                PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.creationRequestForAsset(from: image)
                } completionHandler: { success, _ in
                    DispatchQueue.main.async {
                        message = success
                            ? "已保存到相册".tweakBoxLocalized
                            : "保存失败".tweakBoxLocalized
                    }
                }
            }
        }
    }
}

/// 单图缩放：双指捏合缩放、拖动平移、双击复位。
private struct TweakBoxZoomableImage: View {
    let url: URL
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        Group {
            if let image = UIImage(contentsOfFile: url.path) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(scale)
                    .offset(offset)
                    .gesture(MagnificationGesture()
                        .onChanged { value in
                            scale = min(max(lastScale * value, 1), 8)
                        }
                        .onEnded { _ in
                            lastScale = scale
                            if scale <= 1 { offset = .zero; lastOffset = .zero }
                        })
                    .simultaneousGesture(DragGesture()
                        .onChanged { value in
                            guard scale > 1 else { return }
                            offset = CGSize(
                                width: lastOffset.width + value.translation.width,
                                height: lastOffset.height + value.translation.height)
                        }
                        .onEnded { _ in lastOffset = offset })
                    .onTapGesture(count: 2) {
                        withAnimation {
                            scale = scale > 1 ? 1 : 2.5
                            lastScale = scale
                            offset = .zero
                            lastOffset = .zero
                        }
                    }
            } else {
                TweakBoxEmptyState(icon: "photo", title: "无法打开图片",
                                   detail: url.lastPathComponent)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }
}

// MARK: - PDF 查看器

/// PDF 查看：PDFKit 渲染，搜索、目录、页码跳转。
struct TweakBoxPDFViewerView: View {
    let url: URL
    @State private var document: PDFDocument?
    @State private var pageIndex = 0
    @State private var query = ""
    @State private var matches: [PDFSelection] = []
    @State private var matchIndex = 0
    @State private var showOutline = false
    @State private var jumpText = ""
    private let pdfView = PDFView()

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                TextField("搜索".tweakBoxLocalized, text: $query)
                    .textFieldStyle(.roundedBorder)
                    .submitLabel(.search)
                    .onSubmit { search() }
                if !matches.isEmpty {
                    Text("\(matchIndex + 1)/\(matches.count)")
                        .font(TweakBoxTheme.captionFont)
                    Button { stepMatch(-1) } label: {
                        Image(systemName: "chevron.up")
                    }
                    Button { stepMatch(1) } label: {
                        Image(systemName: "chevron.down")
                    }
                }
                Button { showOutline = true } label: {
                    Image(systemName: "list.bullet")
                }
                .accessibilityLabel("目录".tweakBoxLocalized)
            }
            TweakBoxPDFKitView(pdfView: pdfView, document: document)
            HStack(spacing: 8) {
                Button { go(to: pageIndex - 1) } label: {
                    Image(systemName: "chevron.left")
                }
                TextField("\(pageIndex + 1)", text: $jumpText)
                    .frame(width: 56)
                    .multilineTextAlignment(.center)
                    .keyboardType(.numberPad)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        if let page = Int(jumpText) { go(to: page - 1) }
                        jumpText = ""
                    }
                Text("/ \(document?.pageCount ?? 0)")
                    .font(TweakBoxTheme.captionFont)
                    .foregroundStyle(TweakBoxTheme.secondaryText)
                Button { go(to: pageIndex + 1) } label: {
                    Image(systemName: "chevron.right")
                }
            }
            .font(TweakBoxTheme.secondaryFont)
        }
        .padding(TweakBoxTheme.pageInset)
        .onAppear { document = PDFDocument(url: url) }
        .sheet(isPresented: $showOutline) {
            NavigationStack {
                List(outlineEntries, id: \.title) { entry in
                    Button(entry.title) {
                        showOutline = false
                        if let page = entry.page { go(to: page) }
                    }
                }
                .scrollContentBackground(.hidden)
                .background(TweakBoxGlassBackground())
                .tweakBoxGlassNavigationBar(title: "目录")
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showOutline = false } label: {
                            Image(systemName: "xmark").tweakBoxGlassBarButton()
                        }
                        .accessibilityLabel("关闭".tweakBoxLocalized)
                    }
                }
            }
        }
    }

    private var outlineEntries: [(title: String, page: Int?)] {
        guard let root = document?.outlineRoot else { return [] }
        var entries: [(String, Int?)] = []
        func walk(_ node: PDFOutline, depth: Int) {
            for index in 0..<node.numberOfChildren {
                guard let child = node.child(at: index) else { continue }
                let page = child.destination?.page.flatMap {
                    document?.index(for: $0)
                }
                entries.append((String(repeating: "　", count: depth)
                                + (child.label ?? ""), page))
                walk(child, depth: depth + 1)
            }
        }
        walk(root, depth: 0)
        return entries
    }

    private func go(to page: Int) {
        guard let document, document.pageCount > 0 else { return }
        pageIndex = min(max(page, 0), document.pageCount - 1)
        if let target = document.page(at: pageIndex) {
            pdfView.go(to: target)
        }
    }
    private func search() {
        matches = document?.findString(query, withOptions: .caseInsensitive) ?? []
        matchIndex = 0
        showMatch()
    }
    private func stepMatch(_ delta: Int) {
        guard !matches.isEmpty else { return }
        matchIndex = (matchIndex + delta + matches.count) % matches.count
        showMatch()
    }
    private func showMatch() {
        guard matches.indices.contains(matchIndex) else { return }
        let selection = matches[matchIndex]
        pdfView.setCurrentSelection(selection, animate: true)
        if let page = selection.pages.first {
            pageIndex = document?.index(for: page) ?? pageIndex
            pdfView.go(to: selection)
        }
    }
}

private struct TweakBoxPDFKitView: UIViewRepresentable {
    let pdfView: PDFView
    let document: PDFDocument?
    func makeUIView(context: Context) -> PDFView {
        pdfView.autoScales = true
        pdfView.displayMode = .singlePageContinuous
        pdfView.displayDirection = .vertical
        return pdfView
    }
    func updateUIView(_ view: PDFView, context: Context) {
        if view.document !== document { view.document = document }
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
    @State private var md5: String?
    @State private var sha256: String?
    @AppStorage("TweakBoxShowHiddenFiles") private var showHidden = false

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
                if !item.isDirectory {
                    hashRow(title: "MD5", value: md5)
                    hashRow(title: "SHA-256", value: sha256)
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

    /// 校验值行：等宽小字可选中复制，计算中先占位。
    private func hashRow(title: String, value: String?) -> some View {
        TweakBoxListRow(icon: "number", title: title,
                        subtitle: value ?? "计算中…".tweakBoxLocalized,
                        options: .init(titleFont: TweakBoxTheme.bodyFont,
                                       subtitleFont: TweakBoxTheme.logFont,
                                       textSpacing: 4, subtitleSelectable: true))
        .tweakBoxListRow(vertical: 5)
    }

    private func computeFolderSize() {
        let values = try? item.url.resourceValues(forKeys: [.fileSizeKey])
        freshSize = Int64(values?.fileSize ?? 0)
        freshModified = item.url.tweakBoxDisplayDate
        let root = item.url
        let hidden = showHidden
        DispatchQueue.global(qos: .utility).async {
            if item.isDirectory {
                // 递归统计总大小与文件数；隐藏文件口径与文件页开关一致，
                // 关时隐藏文件与隐藏文件夹整棵不计。
                var total: Int64 = 0
                var count = 0
                if let enumerator = FileManager.default.enumerator(
                    at: root, includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey]) {
                    for case let url as URL in enumerator {
                        if !hidden, url.lastPathComponent.hasPrefix(".") {
                            if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                                enumerator.skipDescendants()
                            }
                            continue
                        }
                        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
                        if values?.isDirectory != true {
                            total += Int64(values?.fileSize ?? 0)
                            count += 1
                        }
                    }
                }
                DispatchQueue.main.async { folderSize = total; fileCount = count }
            } else {
                // MD5 与 SHA-256 一次流式读完，大文件不整读内存。
                var md5Hasher = Insecure.MD5()
                var shaHasher = SHA256()
                if let handle = try? FileHandle(forReadingFrom: root) {
                    defer { try? handle.close() }
                    while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty {
                        md5Hasher.update(data: chunk)
                        shaHasher.update(data: chunk)
                    }
                }
                let md5Text = md5Hasher.finalize().map { String(format: "%02x", $0) }.joined()
                let shaText = shaHasher.finalize().map { String(format: "%02x", $0) }.joined()
                DispatchQueue.main.async { md5 = md5Text; sha256 = shaText }
            }
        }
    }
}

// MARK: - 压缩

/// 压缩格式与级别（与底层枚举一一对应）。
enum TweakBoxCompressFormat: CaseIterable {
    case zip, sevenZip, tarGzip, tarZstd
    var title: String {
        switch self {
        case .zip: return "zip"
        case .sevenZip: return "7z"
        case .tarGzip: return "tar.gz"
        case .tarZstd: return "tar.zst"
        }
    }
    var fileExtension: String { title }
    var archiveFormat: TweakBoxArchiveFormat {
        switch self {
        case .zip: return .zip
        case .sevenZip: return .sevenZip
        case .tarGzip: return .tarGzip
        case .tarZstd: return .tarZstd
        }
    }
}

enum TweakBoxCompressLevel: CaseIterable {
    case fast, standard, maximum
    var title: String {
        switch self {
        case .fast: return "快速"
        case .standard: return "标准"
        case .maximum: return "最高"
        }
    }
    var archiveLevel: TweakBoxArchiveLevel {
        switch self {
        case .fast: return .fast
        case .standard: return .standard
        case .maximum: return .maximum
        }
    }
}

enum TweakBoxFileZip {
    /// 按所选格式/级别流式压缩；password 仅 zip 生效（AES-256）。
    static func makeArchive(urls: [URL], to destination: URL,
                            format: TweakBoxCompressFormat,
                            level: TweakBoxCompressLevel,
                            password: String?,
                            cancellation: Progress? = nil,
                            progress: ((Int, UInt64) -> Void)? = nil) -> String? {
        var error: NSError?
        let report: TweakBoxArchiveProgress? = progress.map { report in
            { files, bytes in report(Int(files), bytes) }
        }
        let ok = TweakBoxCreateArchive(
            urls, urls.map(\.lastPathComponent), destination,
            format.archiveFormat, level.archiveLevel,
            password?.isEmpty == false ? password : nil,
            cancellation, report, &error)
        return ok ? nil : (error?.localizedDescription ?? "压缩失败".tweakBoxLocalized)
    }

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

/// 压缩选项页：格式、级别、zip 密码，整体自绘玻璃风格。
struct TweakBoxCompressOptionsView: View {
    @TweakBoxLanguageWatch private var languageWatch
    let baseName: String
    let onCancel: () -> Void
    let onConfirm: (TweakBoxCompressFormat, TweakBoxCompressLevel, String?) -> Void
    @State private var format: TweakBoxCompressFormat = .zip
    @State private var level: TweakBoxCompressLevel = .standard
    @State private var password = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    group("格式") {
                        HStack(spacing: 10) {
                            ForEach(TweakBoxCompressFormat.allCases, id: \.title) { option in
                                tile(title: option.title, selected: format == option) {
                                    format = option
                                }
                            }
                        }
                    }
                    group("压缩级别") {
                        HStack(spacing: 10) {
                            ForEach(TweakBoxCompressLevel.allCases, id: \.title) { option in
                                tile(title: option.title.tweakBoxLocalized,
                                     selected: level == option) {
                                    level = option
                                }
                            }
                        }
                    }
                    if format == .zip {
                        group("密码（可选）") {
                            SecureField("不设密码留空".tweakBoxLocalized, text: $password)
                                .font(TweakBoxTheme.bodyFont)
                                .foregroundStyle(TweakBoxTheme.primaryText)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .tweakBoxGlassField()
                                .padding(.horizontal, 6).padding(.vertical, 9)
                        }
                    }
                    Text("将生成 %@".tweakBoxFormat("\(baseName).\(format.fileExtension)"))
                        .font(TweakBoxTheme.captionFont)
                        .foregroundStyle(TweakBoxTheme.secondaryText)
                        .padding(.leading, 6)
                }
                .padding(.horizontal, TweakBoxTheme.pageInset)
                .padding(.vertical, 10)
                .frame(maxWidth: TweakBoxTheme.contentMaxWidth)
                .frame(maxWidth: .infinity)
            }
            .scrollContentBackground(.hidden)
            .background(TweakBoxGlassBackground())
            .tweakBoxGlassNavigationBar(title: "压缩")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消".tweakBoxLocalized, action: onCancel)
                        .tweakBoxGlassBarTextButton()
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("压缩".tweakBoxLocalized) {
                        onConfirm(format, level,
                                  format == .zip && !password.isEmpty ? password : nil)
                    }
                    .tweakBoxGlassBarTextButton(prominent: true)
                }
            }
        }
    }

    private func group<Content: View>(_ title: String,
                                      @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            TweakBoxSectionTitle(title)
            TweakBoxGlassGroupCard { content().padding(10) }
        }
    }

    private func tile(title: String, selected: Bool,
                      action: @escaping () -> Void) -> some View {
        Button {
            TweakBoxHaptics.selection()
            action()
        } label: {
            TweakBoxOptionTile(icon: "archivebox", title: title, selected: selected)
        }
        .buttonStyle(.plain)
    }
}

struct TweakBoxShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items,
                                                  applicationActivities: nil)
        // 分享用的临时压缩包（TweakBoxShare-<uuid>/）在面板关闭后删除，
        // 不积压在临时目录；真实文件不在此列，不会被误删。
        let temporary = items.compactMap { $0 as? URL }.filter {
            $0.deletingLastPathComponent().lastPathComponent.hasPrefix("TweakBoxShare-")
        }
        if !temporary.isEmpty {
            controller.completionWithItemsHandler = { _, _, _, _ in
                for url in temporary {
                    try? FileManager.default.removeItem(
                        at: url.deletingLastPathComponent())
                }
            }
        }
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

/// 分享扩展导入中心：扩展把文件拷进 App Group 共享容器的
/// TweakBoxShareInbox 并打开主 App，主 App 启动、回前台或被
/// 扩展打开时扫一遍拷入 Documents 根目录，同名自动改名。
/// 目录名独有：签名工具把多个 App 的 App Group 换到同一组池，
/// 通用名会把别的 App 残留文件误导入。拷贝成功才删源文件，
/// 失败留源下次扫描重试，同一文件只提示一次失败；每条结果
/// 进 messages 队列由入口逐条提示，冷启动先缓冲，不静默。
/// 全部在主线程调用。
final class TweakBoxIncomingCenter: ObservableObject {
    static let shared = TweakBoxIncomingCenter()
    /// 待提示的导入结果，入口取走后清空。
    @Published private(set) var messages: [String] = []
    /// 已提示过失败的源路径：失败文件留待重试，
    /// 不在每次扫描时重复弹失败提示。
    private var reportedFailures: Set<String> = []

    private init() {}

    func takeMessages() -> [String] {
        defer { messages = [] }
        return messages
    }

    /// 扫共享容器独有目录逐个导入；extensionFailures 是扩展
    /// 带回的失败数（容器不可达或拷贝失败），在此一并提示。
    func sweep(extensionFailures: Int = 0) {
        if extensionFailures > 0 {
            messages.append("%@ 个文件导入失败"
                .tweakBoxFormat(extensionFailures))
        }
        let fm = FileManager.default
        guard let container = TweakBoxAppGroup.containerURL()
        else { return }
        let inbox = container.appendingPathComponent(
            "TweakBoxShareInbox", isDirectory: true)
        guard let items = try? fm.contentsOfDirectory(
            at: inbox, includingPropertiesForKeys: nil)
        else { return }
        let documents = fm.urls(
            for: .documentDirectory, in: .userDomainMask)[0]
        for item in items.sorted(by: {
            $0.lastPathComponent < $1.lastPathComponent
        }) {
            // 系统附带的 .DS_Store 不是用户分享的文件，清掉不导入。
            if item.lastPathComponent == ".DS_Store" {
                try? fm.removeItem(at: item)
            } else {
                importItem(item, into: documents)
            }
        }
    }

    /// 拷入 Documents 根目录：成功后删源文件不重复导入；
    /// 失败删掉半成品、留源文件等下次扫描重试。
    private func importItem(_ source: URL, into documents: URL) {
        let fm = FileManager.default
        let destination = TweakBoxUniqueURL.make(
            in: documents, name: source.lastPathComponent)
        do {
            try fm.copyItem(at: source, to: destination)
        } catch {
            try? fm.removeItem(at: destination)
            if reportedFailures.insert(source.path).inserted {
                messages.append("导入“%@”失败：%@".tweakBoxFormat(
                    source.lastPathComponent,
                    error.localizedDescription))
            }
            return
        }
        try? fm.removeItem(at: source)
        reportedFailures.remove(source.path)
        // 导入落盘统一当前时间，文件页看到的是导入日期。
        TweakBoxStampImportedTree(destination)
        NotificationCenter.default.post(
            name: .tweakBoxIncomingFile, object: destination)
        messages.append("已导入“%@”，在文件 Tab 查看"
            .tweakBoxFormat(destination.lastPathComponent))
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
