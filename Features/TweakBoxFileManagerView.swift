// TweakBox 文件管理：浏览沙盒 Documents，一般文件管理器操作；
// 也可作选择模式（onPick 非空）供项目导入从文件 Tab 选文件。
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 文件条目与传输

struct TweakBoxFileItem: Identifiable {
    let url: URL
    let isDirectory: Bool
    var size: Int64
    var modified: Date
    /// 文件夹直属内容个数（文件与子文件夹合计，后台补齐；
    /// 与进入文件夹后看到的条目数一致，隐藏文件跟随显示开关）。
    var itemCount: Int?
    /// 是否 Mach-O 镜像（后台读文件头魔数判定，无扩展名主程序也认）。
    var isMachO = false
    /// 大小/日期是否已后台补齐（先显示文件名，详情延迟刷新）。
    var detailsLoaded = true
    var id: String { url.path }
    var name: String { url.lastPathComponent }
    /// 可导入为项目的压缩包扩展名（ipa/pkg/deb 等安装包不算项目源码包）。
    static let projectArchiveExtensions: Set<String> = [
        "zip", "tar", "gz", "tgz", "bz2", "tbz", "tbz2", "xz", "txz", "7z", "rar",
        "zst", "lz4",
    ]
    /// 可解压的压缩包（libarchive 实际支持的格式；ipa/tipa/pkg/jar 本质 zip/xar）。
    static let archiveExtensions = projectArchiveExtensions
        .union(["cab", "cpio", "deb", "ipa", "tipa", "pkg", "jar", "lha", "xar"])
    var isArchive: Bool {
        let ext = url.pathExtension.lowercased()
        if Self.archiveExtensions.contains(ext) { return true }
        // 分卷：旧式 .r00/.r01… 与数字分卷 .001/.002…，点任意一卷可解压。
        guard ext.count == 3 else { return false }
        let digits = ext.hasPrefix("r") ? String(ext.dropFirst()) : ext
        return digits.allSatisfy(\.isNumber)
    }
    /// 应用包目录：长按走导出头文件，不当普通文件夹导入项目。
    var isBundleDirectory: Bool {
        isDirectory && ["app", "framework", "appex", "bundle"]
            .contains(url.pathExtension.lowercased())
    }
    var canImportProject: Bool {
        Self.projectArchiveExtensions.contains(url.pathExtension.lowercased())
            || (isDirectory && !isBundleDirectory)
    }
    var isDeb: Bool { url.pathExtension.lowercased() == "deb" }
    /// 可导出头文件：ipa/tipa、Mach-O 镜像、应用包目录。
    var canExportHeaders: Bool {
        isBundleDirectory
            || ["ipa", "tipa"].contains(url.pathExtension.lowercased())
            || (!isDirectory && isMachO)
    }
    /// 证书/描述文件：长按与点按走只读属性查看。
    var isCertificate: Bool {
        !isDirectory && ["p12", "mobileprovision", "cer", "crt", "der", "pem", "key"]
            .contains(url.pathExtension.lowercased())
    }
    /// 无扩展名文件内容嗅探：文件头无 NUL 且可按 UTF-8 解码视为文本，
    /// 无扩展名脚本/配置也能直接编辑；Mach-O 已单独判定不走这里。
    var isTextContent = false
    static func sniffTextFile(_ url: URL) -> Bool {
        guard url.pathExtension.isEmpty,
              let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let data = handle.readData(ofLength: 4096)
        guard !data.isEmpty, !data.contains(0) else { return false }
        return String(data: data, encoding: .utf8) != nil
    }
    /// 非目录文件都可尝试文本编辑，不设大小上限。
    var canTextEdit: Bool { !isDirectory }
    /// 音视频点开进播放器（同目录列表），长按菜单保留 QuickLook 预览。
    var isMedia: Bool { !isDirectory && TweakBoxMediaKind.isMedia(url) }
    /// plist 点开走属性编辑，长按菜单保留文本编辑二选一。
    var isPlist: Bool { !isDirectory && url.pathExtension.lowercased() == "plist" }
    /// QuickLook 能真正渲染的类型（图片/PDF/办公文档等）才给预览；
    /// deb/ipa/压缩包/二进制/未知类型预览只有占位页，不给。
    var canPreview: Bool {
        !isDirectory && Self.previewExtensions.contains(url.pathExtension.lowercased())
    }
    static let previewExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "heic", "heif", "heics", "webp", "bmp",
        "tiff", "tif", "ico", "icns", "avif", "pdf", "rtf", "doc", "docx",
        "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key",
        "epub", "svg", "ttf", "otf",
        "mp4", "mov", "m4v", "mp3", "m4a", "aac", "wav", "flac", "aiff", "aif", "caf",
    ]
    /// 可文本编辑：常见代码/文本/配置扩展名，或无扩展名的 Makefile/control。
    var isTextFile: Bool {
        guard canTextEdit else { return false }
        let ext = url.pathExtension.lowercased()
        if ext.isEmpty {
            return Self.textFileNames.contains(name.lowercased()) || name.hasPrefix(".")
                || isTextContent
        }
        return Self.textFileExtensions.contains(ext)
    }
    static let textFileNames: Set<String> = [
        "makefile", "control", "license", "readme", "changelog",
        "dockerfile", "gemfile", "podfile", "cartfile", "cmakelists",
    ]
    /// 读文件头魔数判定 Mach-O（无扩展名主程序、dylib、.o 等）；
    /// 已知文本/媒体/压缩包扩展名不读，省大目录开销。
    static func isMachOFile(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        guard ["", "dylib", "o", "a", "so"].contains(ext),
              let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let magic = [UInt8](handle.readData(ofLength: 4))
        return magic == [0xCF, 0xFA, 0xED, 0xFE] || magic == [0xCE, 0xFA, 0xED, 0xFE]
            || magic == [0xFE, 0xED, 0xFA, 0xCF] || magic == [0xFE, 0xED, 0xFA, 0xCE]
            || magic == [0xCA, 0xFE, 0xBA, 0xBE] || magic == [0xCA, 0xFE, 0xBA, 0xBF]
    }

    static let textFileExtensions: Set<String> = [
        "txt", "md", "log", "srt", "csv", "tsv", "m", "mm", "h", "hpp", "swift",
        "xm", "x", "c", "cpp", "cc", "cxx", "java", "kt", "kts", "py", "rb", "php",
        "go", "rs", "lua", "pl", "pm", "sql", "js", "ts", "jsx", "tsx", "vue",
        "json", "xcstrings", "xml", "storyboard", "xib", "entitlements", "strings",
        "yml", "yaml", "toml", "ini", "cfg", "conf", "properties", "env",
        "sh", "zsh", "bash", "fish", "bat", "ps1", "css", "scss", "less",
        "html", "htm", "svg", "xcconfig", "modulemap", "pbxproj", "gradle",
        "metal", "glsl", "proto", "graphql", "s", "asm", "def", "list",
        "inc", "inl", "tpp", "tbd", "swiftinterface", "mk", "hxx", "hh",
        "xcprivacy", "json5", "jsonc", "mjs", "cjs", "mts", "cts", "pyi",
        "cu", "cuh", "vert", "frag", "wgsl", "dart", "zig", "nim", "hs",
        "scala", "groovy", "lock", "gitignore", "gitattributes",
    ]
}

extension TweakBoxFileItem {
    /// 按 URL 现读条目（项目内长按菜单用）：大小/日期/Mach-O 一并判定。
    /// 放在 extension 里，保留结构体的成员初始化器供列表加载用。
    init(url: URL) {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
        let directory = values?.isDirectory ?? false
        self.init(url: url, isDirectory: directory,
                  size: Int64(values?.fileSize ?? 0),
                  modified: url.tweakBoxDisplayDate,
                  isMachO: !directory && Self.isMachOFile(url),
                  detailsLoaded: true,
                  isTextContent: !directory && Self.sniffTextFile(url))
    }
}

/// 同名自动改名：name、name (2)、name (3)…，与项目/回收站同一风格
/// （文件操作、压缩暂存、分享接收共用）。
enum TweakBoxUniqueURL {
    static func make(in folder: URL, name: String) -> URL {
        var destination = folder.appendingPathComponent(name)
        var index = 2
        while FileManager.default.fileExists(atPath: destination.path) {
            let base = (name as NSString).deletingPathExtension
            let ext = (name as NSString).pathExtension
            destination = folder.appendingPathComponent(
                ext.isEmpty ? "\(base) (\(index))" : "\(base) (\(index)).\(ext)")
            index += 1
        }
        return destination
    }
}

/// 分享内容包装，供 sheet(item:) 驱动。
struct TweakBoxShareItems: Identifiable {
    let id = UUID()
    let items: [URL]
}

/// 头文件导出结果弹窗内容：汇总文案与可分享的 ZIP。
struct TweakBoxHeaderExportResult {
    let message: String
    let zipURL: URL?
}

/// 待确认的压缩请求：选项页确认后按格式/级别/密码执行。
struct TweakBoxCompressRequest: Identifiable {
    let id = UUID()
    let targets: [TweakBoxFileItem]
    let folder: URL
    let onChanged: () -> Void
    let onSuccess: (() -> Void)?
    var baseName: String {
        targets.count == 1
            ? targets[0].url.deletingPathExtension().lastPathComponent
            : "归档"
    }
}

struct TweakBoxTransfer: Identifiable {
    let id = UUID()
    let items: [TweakBoxFileItem]
    let isMove: Bool
}

/// 复制/剪切待粘贴内容：跨文件夹导航共享同一份，
/// 在一个文件夹复制/剪切后，换到别的文件夹点粘贴按钮放下。
/// 复制粘贴后保留（可粘贴到多处，点关闭清除），
/// 剪切粘贴成功后清除；源文件被删/被移走时同步剔除。
final class TweakBoxFileClipboard: ObservableObject {
    static let shared = TweakBoxFileClipboard()
    @Published private(set) var urls: [URL] = []
    @Published private(set) var isCut = false

    func stage(_ urls: [URL], isCut: Bool) {
        self.urls = urls
        self.isCut = isCut
    }

    func clear() {
        urls = []
        isCut = false
    }

    /// 源文件或其父文件夹改名：待粘贴路径同步重映射，
    /// 不指向已不存在的旧路径。
    func rename(from old: URL, to new: URL) {
        let oldPath = old.standardizedFileURL.path
        urls = urls.map { url in
            let path = url.standardizedFileURL.path
            if path == oldPath { return new }
            if path.hasPrefix(oldPath + "/") {
                return URL(fileURLWithPath: new.standardizedFileURL.path
                           + String(path.dropFirst(oldPath.count)))
            }
            return url
        }
    }

    /// 源文件已删除或已移走：剔除对应条目（含被删文件夹内的子项），
    /// 避免粘贴时才报一串失败。
    func remove(_ removed: [URL]) {
        guard !urls.isEmpty, !removed.isEmpty else { return }
        let paths = removed.map { $0.standardizedFileURL.path }
        urls.removeAll { url in
            let path = url.standardizedFileURL.path
            return paths.contains { path == $0 || path.hasPrefix($0 + "/") }
        }
        if urls.isEmpty { isCut = false }
    }
}

// MARK: - 文件长按菜单与操作（文件页与项目内共用）

/// 文件长按菜单的共用实现：菜单项构建、类型专属打开方式、
/// 分享/复制副本/复制到/压缩/解压/导出头文件/属性等操作
/// 与其弹窗、HUD 呈现，文件页与项目内文件列表走同一套，
/// 只有文本打开、重命名、删除、移动、导入为项目等
/// 带页面语义的动作由宿主页面注入。
final class TweakBoxFileActionCenter: ObservableObject {
    @Published var share: TweakBoxShareItems?
    @Published var previewURL: URL?
    @Published var hexItem: TweakBoxFileItem?
    @Published var machOItem: TweakBoxFileItem?
    @Published var plistItem: TweakBoxFileItem?
    @Published var headerExportResult: TweakBoxHeaderExportResult?
    @Published var certificateTarget: TweakBoxCertificateTarget?
    @Published var mediaSelection: TweakBoxMediaSelection?
    @Published var propertiesItem: TweakBoxFileItem?
    @Published var message: String?
    @Published var taskState: TweakBoxTaskState?
    @Published var transfer: TweakBoxTransfer?
    @Published var passwordItem: TweakBoxFileItem?
    @Published var compressRequest: TweakBoxCompressRequest?
    @Published var passwordText = ""
    /// 解压目标文件夹（密码重试时仍落回原文件夹）。
    private var passwordFolder: URL?
    private var passwordChanged: (() -> Void)?
    /// 正在压缩/解压的取消句柄，HUD 取消按钮用；无任务时为 nil。
    var taskProgress: Progress?
    private var transferCompletion: ((Bool, [URL],
        (failures: Int, skipped: Int, failedURLs: [URL], skippedURLs: [URL])) -> Void)?

    /// 按文件类型组装长按菜单：类型专属操作在前，通用操作在后，
    /// 与文件页同一顺序。onMoveTo/onImportProject 为空时不显示
    /// 对应项（项目内移动/导入为项目会破坏项目结构，不给）。
    /// mediaSiblings 是播放列表的同目录音视频，空时只播当前文件。
    func menuItems(for item: TweakBoxFileItem, in folder: URL,
                   mediaSiblings: [URL] = [],
                   onOpenText: @escaping (TweakBoxFileItem) -> Void,
                   onRename: @escaping (TweakBoxFileItem) -> Void,
                   onDelete: @escaping (TweakBoxFileItem) -> Void,
                   onShare: ((TweakBoxFileItem) -> Void)? = nil,
                   onMoveTo: ((TweakBoxFileItem) -> Void)? = nil,
                   onImportProject: ((TweakBoxFileItem) -> Void)? = nil,
                   onChanged: @escaping () -> Void) -> [TweakBoxGlassMenuItem] {
        var items: [TweakBoxGlassMenuItem] = []
        if item.isPlist {
            items.append(TweakBoxGlassMenuItem("属性编辑", icon: "slider.horizontal.3") {
                self.plistItem = item
            })
            if item.canTextEdit {
                items.append(TweakBoxGlassMenuItem("文本编辑", icon: "doc.text") {
                    onOpenText(item)
                })
            }
        } else if item.isCertificate {
            items.append(TweakBoxGlassMenuItem("属性查看", icon: "lock.shield") {
                self.openCertificate(item)
            })
        } else if item.isTextFile {
            items.append(TweakBoxGlassMenuItem("编辑", icon: "doc.text") {
                onOpenText(item)
            })
        }
        if item.isMedia {
            items.append(TweakBoxGlassMenuItem("播放", icon: "play.fill") {
                self.openPlayer(item, siblings: mediaSiblings)
            })
        }
        if item.canExportHeaders {
            items.append(TweakBoxGlassMenuItem("导出头文件", icon: "doc.text.magnifyingglass") {
                self.exportHeaders(item, onChanged: onChanged)
            })
        }
        if !item.isDirectory {
            // 只有 QuickLook 能渲染的类型给预览，
            // 安装包/压缩包/二进制预览只有占位页，不给。
            if item.canPreview {
                items.append(TweakBoxGlassMenuItem("预览", icon: "eye") {
                    self.previewURL = item.url
                })
            }
            items.append(TweakBoxGlassMenuItem("Hex 查看", icon: "number") {
                self.hexItem = item
            })
            if item.isMachO {
                items.append(TweakBoxGlassMenuItem("Mach-O 依赖", icon: "link") {
                    self.machOItem = item
                })
            }
        }
        items.append(TweakBoxGlassMenuItem("分享", icon: "square.and.arrow.up") {
            if let onShare { onShare(item) } else { self.shareURLs([item.url]) }
        })
        items.append(TweakBoxGlassMenuItem("重命名", icon: "pencil") { onRename(item) })
        items.append(TweakBoxGlassMenuItem("复制副本", icon: "plus.square.on.square") {
            self.duplicate(item, in: folder, onChanged: onChanged)
        })
        items.append(TweakBoxGlassMenuItem("复制到…", icon: "doc.on.doc") {
            self.presentTransfer(TweakBoxTransfer(items: [item], isMove: false)) { _, _, result in
                onChanged()
                if result.failures > 0 {
                    self.message = "%@ 项%@失败".tweakBoxFormat(
                        "\(result.failures)", "复制".tweakBoxLocalized)
                } else if result.skipped > 0 {
                    self.message = "已在目标文件夹中，无需%@".tweakBoxFormat(
                        "复制".tweakBoxLocalized)
                }
            }
        })
        if let onMoveTo {
            items.append(TweakBoxGlassMenuItem("移动到…", icon: "folder") { onMoveTo(item) })
        }
        // 已是压缩包/安装包再压缩无意义，不给。
        if !item.isArchive {
            items.append(TweakBoxGlassMenuItem("压缩…", icon: "archivebox") {
                self.presentCompress([item], in: folder, onChanged: onChanged)
            })
        }
        if item.isArchive {
            items.append(TweakBoxGlassMenuItem("解压", icon: "archivebox.fill") {
                self.unzip(item, in: folder, onChanged: onChanged)
            })
        }
        if let onImportProject, item.canImportProject {
            items.append(TweakBoxGlassMenuItem("导入为项目", icon: "folder.badge.plus") {
                onImportProject(item)
            })
        }
        items.append(TweakBoxGlassMenuItem("属性", icon: "info.circle") {
            self.propertiesItem = item
        })
        items.append(TweakBoxGlassMenuItem("删除", icon: "trash") { onDelete(item) })
        return items
    }

    /// 打开证书/描述文件只读属性：后台解析，失败给提示不假装成功。
    func openCertificate(_ item: TweakBoxFileItem) {
        // 解析期间 HUD 模态拦截，避免与菜单/其他 cover 同时呈现
        // 导致证书页被丢弃或叠在菜单上。
        runFileTask("正在解析 %@".tweakBoxFormat(item.name)) {
            TweakBoxCertificateInfo.parse(url: item.url)
        } completion: { object in
            if let object {
                self.certificateTarget = TweakBoxCertificateTarget(item: item, object: object)
            } else {
                self.message = "无法解析证书或描述文件"
            }
        }
    }

    /// 打开播放器：同目录全部音视频按名称排序成播放列表。
    func openPlayer(_ item: TweakBoxFileItem, siblings: [URL]) {
        let urls = siblings.isEmpty ? [item.url] : siblings
        let start = urls.firstIndex { $0.path == item.url.path } ?? 0
        mediaSelection = TweakBoxMediaSelection(urls: urls, startIndex: start)
    }

    /// 后台文件任务统一入口：HUD 模态呈现，完成后回主线程收尾。
    func runFileTask<T>(_ title: String, work: @escaping () -> T,
                        completion: @escaping (T) -> Void) {
        taskState = TweakBoxTaskState(title: title)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = work()
            DispatchQueue.main.async { [weak self] in
                self?.taskState = nil
                completion(result)
            }
        }
    }

    /// 成功结果 HUD：短暂停留后自动消失。
    func showSuccess(_ title: String) {
        taskState = TweakBoxTaskState(title: title, result: true)
        dismissTaskSoon()
    }

    /// 复制副本到同一文件夹，同名自动改名；后台执行带 HUD。
    func duplicate(_ item: TweakBoxFileItem, in folder: URL,
                   onChanged: @escaping () -> Void) {
        let base = item.url.deletingPathExtension().lastPathComponent
        let ext = item.url.pathExtension
        let name = ext.isEmpty ? "%@ 副本".tweakBoxFormat(base)
            : "%@ 副本.%@".tweakBoxFormat(base, ext)
        let source = item.url
        runFileTask("正在复制…") { () -> String? in
            do {
                try FileManager.default.copyItem(
                    at: source,
                    to: TweakBoxUniqueURL.make(in: folder, name: name))
                return nil
            } catch {
                return error.localizedDescription
            }
        } completion: { failure in
            if let failure {
                self.message = "复制失败：%@".tweakBoxFormat(failure)
            } else {
                onChanged()
            }
        }
    }

    /// 呈现目标文件夹选择器（复制到/移动到），完成后回调结果。
    func presentTransfer(
        _ transfer: TweakBoxTransfer,
        completion: @escaping (Bool, [URL],
            (failures: Int, skipped: Int, failedURLs: [URL], skippedURLs: [URL])) -> Void) {
        transferCompletion = completion
        self.transfer = transfer
    }

    func performTransfer(_ transfer: TweakBoxTransfer, to destination: URL) {
        let urls = transfer.items.map(\.url)
        let isMove = transfer.isMove
        let completion = transferCompletion
        transferCompletion = nil
        runFileTask(isMove ? "正在移动…" : "正在复制…") {
            Self.transferURLs(urls, isMove: isMove, to: destination,
                              allowSameFolderCopy: false)
        } completion: { result in
            completion?(isMove, urls, result)
        }
    }

    /// 移动/复制一批文件到目标文件夹，移到选择器与粘贴共用。
    /// allowSameFolderCopy 为真时（粘贴复制）同文件夹生成带后缀副本，
    /// 为假时（选择器复制）同文件夹跳过不生成副本。
    static func transferURLs(_ urls: [URL], isMove: Bool, to destination: URL,
                             allowSameFolderCopy: Bool)
        -> (failures: Int, skipped: Int, failedURLs: [URL], skippedURLs: [URL]) {
        var failures = 0
        var skipped = 0
        var failedURLs: [URL] = []
        var skippedURLs: [URL] = []
        let destinationPath = destination.standardizedFileURL.path
        let isDirectory = { (url: URL) in
            (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        }
        let selectedDirectories = urls.filter(isDirectory)
            .map { $0.standardizedFileURL.path }
        for url in urls {
            let itemPath = url.standardizedFileURL.path
            // 父文件夹已在所选中时，子项随父项一起走，不重复处理。
            if selectedDirectories.contains(where: {
                $0 != itemPath && itemPath.hasPrefix($0 + "/")
            }) { continue }
            // 不能把文件夹移动/复制进它自己或其子目录里面。
            if isDirectory(url)
                && (destinationPath == itemPath
                    || destinationPath.hasPrefix(itemPath + "/")) {
                failures += 1
                failedURLs.append(url)
                continue
            }
            // 已在目标文件夹中：移动无操作；复制按调用方口径跳过或生成副本。
            if url.deletingLastPathComponent().standardizedFileURL.path == destinationPath,
               isMove || !allowSameFolderCopy {
                skipped += 1
                skippedURLs.append(url)
                continue
            }
            let target = TweakBoxUniqueURL.make(in: destination, name: url.lastPathComponent)
            do {
                if isMove {
                    try FileManager.default.moveItem(at: url, to: target)
                } else {
                    try FileManager.default.copyItem(at: url, to: target)
                }
            } catch {
                failures += 1
                failedURLs.append(url)
            }
        }
        return (failures, skipped, failedURLs, skippedURLs)
    }

    /// 压缩/解压进度回调：节流后更新 HUD 明细（条目数与已处理大小）。
    private func taskProgressReporter(name: String, title: String) -> (Int, UInt64) -> Void {
        var updated = Date.distantPast
        return { [weak self] files, bytes in
            let now = Date()
            guard now.timeIntervalSince(updated) > 0.15 else { return }
            updated = now
            let detail = name + " · " + "%lu 个条目 · %@".tweakBoxFormat(
                files, Int64(bytes).tweakBoxFileSize)
            DispatchQueue.main.async {
                if self?.taskState?.result == nil {
                    self?.taskState = TweakBoxTaskState(title: title, detail: detail)
                }
            }
        }
    }

    /// 导出头文件：HUD 显示进度（可取消），完成后弹窗展示
    /// 汇总并可直接分享 ZIP，副本同时发布到「头文件导出」文件夹。
    func exportHeaders(_ item: TweakBoxFileItem, onChanged: @escaping () -> Void) {
        taskState = TweakBoxTaskState(title: "正在导出头文件…", detail: item.name)
        let token = TweakBoxTaskBegin("头文件导出")
        let progress = Progress(totalUnitCount: 100)
        taskProgress = progress
        DispatchQueue.global(qos: .userInitiated).async {
            var error: NSError?
            let result = TweakBoxClassDumpExport(item.url, progress, { [weak self] value, text in
                DispatchQueue.main.async {
                    if self?.taskState?.result == nil {
                        self?.taskState = TweakBoxTaskState(
                            title: "正在导出头文件…", detail: text, progress: value)
                    }
                }
            }, &error)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                taskProgress = nil
                guard let result else {
                    finishTask(token: token, ok: false,
                               title: progress.isCancelled ? "已取消" : "头文件导出失败",
                               text: error?.localizedDescription
                                   ?? "未知错误".tweakBoxLocalized,
                               onChanged: onChanged)
                    return
                }
                var lines = ["已导出 %@ 个头文件 · %@ 个镜像".tweakBoxFormat(
                    "\(result["headers"] ?? 0)",
                    "\((result["binaries"] as? [Any])?.count ?? 0)")]
                if let skipped = result["skippedHeaders"] as? Int, skipped > 0 {
                    lines.append("跳过 %@ 个无效文件名".tweakBoxFormat("\(skipped)"))
                }
                if let warning = result["publishWarning"] as? String {
                    lines.append(warning)
                } else {
                    lines.append("已保存到「头文件导出」文件夹。".tweakBoxLocalized)
                }
                taskState = nil
                TweakBoxTaskEnd(token, true, lines.joined(separator: "\n"))
                onChanged()
                headerExportResult = TweakBoxHeaderExportResult(
                    message: lines.joined(separator: "\n"),
                    zipURL: (result["zipPath"] as? String)
                        .map { URL(fileURLWithPath: $0) })
            }
        }
    }

    /// 压缩入口：先弹选项页选格式/级别/密码，确认后执行。
    func presentCompress(_ targets: [TweakBoxFileItem], in folder: URL,
                         onChanged: @escaping () -> Void,
                         onSuccess: (() -> Void)? = nil) {
        compressRequest = TweakBoxCompressRequest(
            targets: targets, folder: folder,
            onChanged: onChanged, onSuccess: onSuccess)
    }

    /// 按选项压缩落到指定文件夹（文件页为当前目录，项目内为文件所在目录），
    /// 文件名按格式扩展名生成、重名自动追加编号。
    func performCompress(_ request: TweakBoxCompressRequest,
                         format: TweakBoxCompressFormat,
                         level: TweakBoxCompressLevel, password: String?) {
        let targets = request.targets
        let base = targets.count == 1
            ? targets[0].url.deletingPathExtension().lastPathComponent
            : "归档"
        let name = "\(base).\(format.fileExtension)"
        let destination = TweakBoxUniqueURL.make(in: request.folder, name: name)
        taskState = TweakBoxTaskState(title: "正在压缩…", detail: name)
        let token = TweakBoxTaskBegin("压缩")
        let progress = Progress(totalUnitCount: 1)
        taskProgress = progress
        let report = taskProgressReporter(name: name, title: "正在压缩…")
        DispatchQueue.global(qos: .userInitiated).async {
            let failure = TweakBoxFileZip.makeArchive(
                urls: targets.map(\.url), to: destination,
                format: format, level: level, password: password,
                cancellation: progress, progress: report)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                // 取消/失败保留多选勾选，可直接重试；成功才清。
                if failure == nil { request.onSuccess?() }
                taskProgress = nil
                if let failure {
                    finishTask(token: token, ok: false,
                               title: progress.isCancelled ? "已取消" : "压缩失败",
                               text: failure, onChanged: request.onChanged)
                } else {
                    finishTask(token: token, ok: true, title: "压缩完成",
                               text: "已压缩为 %@".tweakBoxFormat(destination.lastPathComponent),
                               onChanged: request.onChanged)
                }
            }
        }
    }

    /// 解压目标文件夹名：去掉复合扩展名与分卷后缀，
    /// 如 a.tar.gz -> a、a.part1.rar -> a、a.r00 -> a。
    private func archiveBaseName(_ item: TweakBoxFileItem) -> String {
        var name = item.name
        let lower = name.lowercased()
        for suffix in [".tar.gz", ".tar.bz2", ".tar.xz", ".tar.lzma"] where lower.hasSuffix(suffix) {
            name = String(name.dropLast(suffix.count))
            return name.isEmpty ? item.name : name
        }
        if lower.hasSuffix(".rar"), let range = lower.range(of: ".part", options: .backwards) {
            let digits = lower[range.upperBound...].dropLast(4)
            if !digits.isEmpty, digits.allSatisfy(\.isNumber) {
                name = String(name[..<range.lowerBound])
                return name.isEmpty ? item.name : name
            }
        }
        name = item.url.deletingPathExtension().lastPathComponent
        return name.isEmpty ? item.name : name
    }

    /// 解压到指定文件夹下的同名子文件夹（文件页为当前目录，
    /// 项目内为文件所在目录）；落盘日期由解压层统一为当前时间。
    func unzip(_ item: TweakBoxFileItem, in folder: URL, password: String? = nil,
               onChanged: @escaping () -> Void) {
        let destination = TweakBoxUniqueURL.make(in: folder, name: archiveBaseName(item))
        taskState = TweakBoxTaskState(title: "正在解压…", detail: item.name)
        let token = TweakBoxTaskBegin("解压")
        let progress = Progress(totalUnitCount: 1)
        taskProgress = progress
        let report = taskProgressReporter(name: item.name, title: "正在解压…")
        DispatchQueue.global(qos: .userInitiated).async {
            var error: NSError?
            let reportBlock: TweakBoxArchiveProgress = { files, bytes in
                report(Int(files), bytes)
            }
            let ok = item.isDeb
                ? TweakBoxExtractDebPackage(item.url, destination, progress, reportBlock, &error)
                : TweakBoxExtractArchive(item.url, destination, password, progress, reportBlock, &error)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                taskProgress = nil
                if !ok, !item.isDeb, let error,
                   error.domain == "com.tweakbox.archive", error.code == 2 {
                    // 转入等密码分支也要结束后台令牌，否则保活与
                    // 活跃任务计数一直挂着。
                    TweakBoxTaskEnd(token, false, "需要输入解压密码".tweakBoxLocalized)
                    taskState = nil
                    passwordText = ""
                    passwordFolder = folder
                    passwordChanged = onChanged
                    passwordItem = item
                    onChanged()
                    return
                }
                if ok {
                    finishTask(token: token, ok: true, title: "解压完成",
                               text: "已解压到 %@".tweakBoxFormat(destination.lastPathComponent),
                               onChanged: onChanged)
                } else {
                    finishTask(token: token, ok: false,
                               title: progress.isCancelled ? "已取消" : "解压失败",
                               text: "解压失败：%@".tweakBoxFormat(
                                   error?.localizedDescription ?? "未知错误".tweakBoxLocalized),
                               onChanged: onChanged)
                }
            }
        }
    }

    /// 密码弹窗确认：空密码提示，填了按原文件夹重试解压。
    func confirmPassword() {
        if passwordText.isEmpty {
            message = "请输入解压密码"
        } else if let item = passwordItem, let folder = passwordFolder {
            unzip(item, in: folder, password: passwordText,
                  onChanged: passwordChanged ?? {})
        }
        passwordText = ""
        passwordItem = nil
    }

    /// 长任务收尾：更新 HUD、发通知、刷新列表，成功提示短暂停留后自动消失。
    private func finishTask(token: Any, ok: Bool, title: String, text: String,
                            onChanged: () -> Void) {
        taskState = TweakBoxTaskState(title: title, detail: text, result: ok)
        TweakBoxTaskEnd(token, ok, text)
        onChanged()
        if ok { dismissTaskSoon() }
    }

    /// 成功提示短暂停留后自动消失，失败保留等点按确认。
    private func dismissTaskSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            if self?.taskState?.result == true { self?.taskState = nil }
        }
    }

    /// 分享：含文件夹时先压成 zip 再分享，文件夹本身直接分享
    /// 多数目标接不住；纯文件直接分享。
    func shareURLs(_ urls: [URL], onFailure: (() -> Void)? = nil) {
        guard !urls.isEmpty else { return }
        let hasDirectory = urls.contains {
            (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        }
        guard hasDirectory else {
            share = TweakBoxShareItems(items: urls)
            return
        }
        let name = urls.count == 1
            ? urls[0].deletingPathExtension().lastPathComponent + ".zip"
            : "归档.zip"
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("TweakBoxShare-\(UUID().uuidString)")
            .appendingPathComponent(name)
        taskState = TweakBoxTaskState(title: "正在压缩…", detail: name)
        let token = TweakBoxTaskBegin("压缩")
        let progress = Progress(totalUnitCount: 1)
        taskProgress = progress
        let report = taskProgressReporter(name: name, title: "正在压缩…")
        DispatchQueue.global(qos: .userInitiated).async {
            try? FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            let failure = TweakBoxFileZip.makeZip(urls: urls, to: destination,
                                                  cancellation: progress, progress: report)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                taskProgress = nil
                if let failure {
                    onFailure?()
                    finishTask(token: token, ok: false,
                               title: progress.isCancelled ? "已取消" : "压缩失败",
                               text: failure, onChanged: {})
                } else {
                    taskState = nil
                    TweakBoxTaskEnd(token, true, nil)
                    share = TweakBoxShareItems(items: [destination])
                }
            }
        }
    }
}

/// 文件操作呈现层：预览/编辑器/属性/播放/证书全屏页、分享面板、
/// 目标文件夹选择、任务 HUD 与结果/密码弹窗，文件页与项目内共用。
private struct TweakBoxFileActionHost: ViewModifier {
    @ObservedObject var center: TweakBoxFileActionCenter
    let onChanged: () -> Void

    func body(content: Content) -> some View {
        content
            .fullScreenCover(item: Binding(
                get: { center.previewURL.map { TweakBoxPreviewTarget(url: $0) } },
                set: { center.previewURL = $0?.url })) { target in
                TweakBoxGlassPreviewView(url: target.url) { center.previewURL = nil }
            }
            .tweakBoxTaskOverlay(center.taskState, onDismiss: { center.taskState = nil },
                                 onCancel: center.taskProgress.map { progress in
                                     { progress.cancel() }
                                 })
            .sheet(item: $center.share) { TweakBoxShareSheet(items: $0.items) }
            .fullScreenCover(item: $center.compressRequest) { request in
                TweakBoxCompressOptionsView(
                    baseName: request.baseName,
                    onCancel: { center.compressRequest = nil },
                    onConfirm: { format, level, password in
                        center.compressRequest = nil
                        center.performCompress(request, format: format,
                                               level: level, password: password)
                    })
                .tweakBoxGlassFullScreen()
            }
            .fullScreenCover(item: $center.transfer) { transfer in
                NavigationStack {
                    TweakBoxFolderPickerView(
                        excluded: transfer.isMove ? transfer.items.map(\.url) : [],
                        onCancel: { center.transfer = nil }) { destination in
                        center.performTransfer(transfer, to: destination)
                        center.transfer = nil
                    }
                }
            }
            .fullScreenCover(item: $center.propertiesItem) {
                TweakBoxFilePropertiesView(item: $0).tweakBoxGlassFullScreen()
            }
            .fullScreenCover(item: $center.hexItem) { item in
                TweakBoxHexEditorView(item: item) { onChanged() }.tweakBoxGlassFullScreen()
            }
            .fullScreenCover(item: $center.machOItem) { item in
                TweakBoxMachOEditorView(item: item) { onChanged() }.tweakBoxGlassFullScreen()
            }
            .fullScreenCover(item: $center.plistItem) { item in
                TweakBoxPlistEditorView(item: item) { onChanged() }.tweakBoxGlassFullScreen()
            }
            .fullScreenCover(item: $center.mediaSelection) { selection in
                TweakBoxMediaPlayerView(selection: selection).tweakBoxGlassFullScreen()
            }
            .fullScreenCover(item: $center.certificateTarget) { target in
                TweakBoxPlistEditorView(item: target.item, readOnly: true,
                                        initialObject: target.object)
                    .tweakBoxGlassFullScreen()
            }
            .tweakBoxMessageDialog(title: "提示", message: $center.message)
            // 头文件导出结果弹窗：汇总加分享，不进单独页面。
            .tweakBoxConfirmDialog(
                title: "头文件导出完成",
                message: center.headerExportResult?.message ?? "",
                confirmTitle: center.headerExportResult?.zipURL == nil ? "好" : "分享",
                isPresented: Binding(
                    get: { center.headerExportResult != nil },
                    set: { if !$0 { center.headerExportResult = nil } })) {
                    if let zipURL = center.headerExportResult?.zipURL {
                        center.share = TweakBoxShareItems(items: [zipURL])
                    }
                }
            .tweakBoxTextDialog(title: "输入解压密码", placeholder: "密码",
                                text: $center.passwordText,
                                confirmTitle: "解压", isPresented: Binding(
                                    get: { center.passwordItem != nil },
                                    set: { if !$0 { center.passwordItem = nil } }),
                                secure: true) {
                center.confirmPassword()
            }
    }
}

extension View {
    /// 挂上文件操作呈现层（预览/分享/HUD/弹窗），
    /// onChanged 在文件被改动后刷新宿主列表。
    func tweakBoxFileActions(_ center: TweakBoxFileActionCenter,
                             onChanged: @escaping () -> Void) -> some View {
        modifier(TweakBoxFileActionHost(center: center, onChanged: onChanged))
    }
}

// MARK: - 文件页

struct TweakBoxFileManagerView: View {
    @TweakBoxLanguageWatch private var languageWatch
    let directory: URL
    var onPick: (([URL]) -> Void)?
    /// 所在导航栈的 path：进子文件夹 append 目录 URL，
    /// 点当前 Tab 清 path 即可回文件主界面。
    @Binding var path: NavigationPath

    @State private var items: [TweakBoxFileItem] = []
    @State private var searchText = ""
    @State private var sort: Sort = .name
    @State private var selecting = false
    @State private var selection = Set<String>()
    @State private var editingItem: TweakBoxFileItem?
    @State private var message: String?
    /// 文件长按菜单与操作共用实现（与项目内同一套）。
    @StateObject private var actions = TweakBoxFileActionCenter()
    @State private var showNewFolder = false
    @State private var newFolderName = ""
    @State private var showNewFile = false
    @State private var newFileName = ""
    @State private var showImporter = false
    @AppStorage("TweakBoxShowHiddenFiles") private var showHidden = false
    @State private var renameItem: TweakBoxFileItem?
    @State private var renameText = ""
    @State private var showBatchRename = false
    @State private var batchPrefix = ""
    @State private var deleteItems: [TweakBoxFileItem] = []
    @State private var importer = TweakBoxCompilerController()
    @State private var isLoading = false
    @State private var visibleItems: [TweakBoxFileItem] = []
    @State private var displayLimit = 200
    @State private var loadGeneration = 0
    /// 自绘长按菜单目标与工具栏自绘菜单开关（不用系统 Menu/contextMenu 外观）。
    @State private var menuItem: TweakBoxFileItem?
    @State private var showCreateMenu = false
    @State private var showListMenu = false
    /// 复制/剪切待粘贴内容（跨文件夹共享，粘贴按钮据此显隐）。
    @ObservedObject private var clipboard = TweakBoxFileClipboard.shared
    /// 菜单/弹窗/HUD 呈现时隐藏多选/粘贴栏，不与面板叠在一起。
    @EnvironmentObject private var overlayState: TweakBoxOverlayState
    /// 多选分享面板关闭后才清选择，取消分享不丢勾选。
    @State private var shareClearsSelection = false

    enum Sort: String, CaseIterable {
        case name = "名称", date = "日期", size = "大小"
    }

    init(directory: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0],
         onPick: (([URL]) -> Void)? = nil,
         path: Binding<NavigationPath>) {
        self.directory = directory
        self.onPick = onPick
        self._path = path
    }

    private var isPicking: Bool { onPick != nil }
    /// 是否 Documents 根目录：根目录标题「文件」，子文件夹跟随文件夹名。
    private var isDocumentsRoot: Bool {
        directory.standardizedFileURL
            == FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].standardizedFileURL
    }
    /// 顶栏标题：根目录「文件」，子文件夹跟随文件夹名。
    private var barTitle: String { isDocumentsRoot ? "文件" : directory.lastPathComponent }
    private var selectedItems: [TweakBoxFileItem] { items.filter { selection.contains($0.id) } }

    /// 分页显示：先 200 条，滚动到底部行出现时加载下一批。
    private var paged: [TweakBoxFileItem] { Array(visibleItems.prefix(displayLimit)) }

    /// 按当前搜索/排序重算可见列表；搜索按文件名过滤当前目录条目。
    private func refreshVisible() {
        var list = items
        if !searchText.isEmpty {
            let query = searchText.lowercased()
            list = items.filter { $0.name.lowercased().contains(query) }
        }
        list.sort {
            if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
            switch sort {
            case .name: return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            case .date: return $0.modified > $1.modified
            case .size: return $0.size > $1.size
            }
        }
        visibleItems = list
    }

    private var loadingRow: some View {
        TweakBoxListRow(title: "正在加载…".tweakBoxLocalized, options: .init(titleFont: TweakBoxTheme.bodyFont)) {
            ProgressView().tint(TweakBoxTheme.accent)
        }
        .tweakBoxListRow(vertical: 5)
    }

    var body: some View { presented }

    /// 主内容、弹窗、全屏页与菜单链拆段，避免单条表达式过大触发类型检查超时。
    private var presented: some View {
        covered
        .tweakBoxGlassMenu(isPresented: Binding(
            get: { menuItem != nil }, set: { if !$0 { menuItem = nil } }),
            aboveTabBar: !isPicking,
            items: menuItem.map { item in
                if isPicking {
                    // 选择模式只给与多选导入一致的入口：可导入项才显示，
                    // 其余文件长按不误导（点按仍可多选源码文件）。
                    guard item.canImportProject else { return [] }
                    return [TweakBoxGlassMenuItem("导入为项目", icon: "folder.badge.plus") {
                        onPick?([item.url])
                    }]
                }
                return actions.menuItems(
                    for: item, in: directory,
                    mediaSiblings: items.filter(\.isMedia).sorted {
                        $0.name.localizedStandardCompare($1.name) == .orderedAscending
                    }.map(\.url),
                    onOpenText: { editingItem = $0 },
                    onRename: { renameText = $0.name; renameItem = $0 },
                    onDelete: { deleteItems = [$0] },
                    onMoveTo: { target in
                        actions.presentTransfer(
                            TweakBoxTransfer(items: [target], isMove: true)) { _, urls, result in
                            // 已移走的源文件不再是待粘贴内容，同步剔除。
                            clipboard.remove(urls)
                            reload()
                            if result.failures > 0 {
                                message = "%@ 项%@失败".tweakBoxFormat(
                                    "\(result.failures)", "移动".tweakBoxLocalized)
                            } else if result.skipped > 0 {
                                message = "已在目标文件夹中，无需%@".tweakBoxFormat(
                                    "移动".tweakBoxLocalized)
                            }
                        }
                    },
                    onImportProject: { importAsProject($0) },
                    onChanged: { reload() })
            } ?? [])
        .tweakBoxGlassMenu(isPresented: $showCreateMenu,
                           aboveTabBar: !isPicking, anchor: .topTrailing,
                           items: createMenuItems)
        .tweakBoxGlassMenu(isPresented: $showListMenu,
                           aboveTabBar: !isPicking, anchor: .topLeading,
                           items: listMenuItems)
    }

    private var covered: some View {
        content
        .fullScreenCover(item: $editingItem) { item in
            TweakBoxTextFileEditorView(item: item) { reload() }.tweakBoxGlassFullScreen()
        }
        .tweakBoxFileActions(actions) { reload() }
        .onChange(of: actions.share?.id) { id in
            if id == nil, shareClearsSelection {
                shareClearsSelection = false
                selecting = false
                selection.removeAll()
            }
        }
        .sheet(isPresented: $showImporter) {
            TweakBoxDocumentImportPicker(contentTypes: [.item], allowsMultipleSelection: true) { urls in
                showImporter = false
                importFiles(urls)
            } onCancel: { showImporter = false }
        }
        .tweakBoxTextDialog(title: "新建空文件", placeholder: "文件名称", text: $newFileName,
                         confirmTitle: "创建", isPresented: $showNewFile) { createFile() }
        .tweakBoxTextDialog(title: "新建文件夹", placeholder: "文件夹名称", text: $newFolderName,
                         confirmTitle: "创建", isPresented: $showNewFolder) { createFolder() }
        .tweakBoxTextDialog(title: "重命名", placeholder: "新名称", text: $renameText,
                         confirmTitle: "保存", isPresented: Binding(
                            get: { renameItem != nil }, set: { if !$0 { renameItem = nil } })) { rename() }
        .tweakBoxTextDialog(title: "批量重命名", placeholder: "统一前缀", text: $batchPrefix,
                         confirmTitle: "重命名", isPresented: $showBatchRename) { batchRename() }
        .tweakBoxConfirmDialog(title: "删除所选 %@ 项？".tweakBoxFormat("\(deleteItems.count)"),
                            message: "将移入回收站，可随时恢复。", confirmTitle: "删除",
                            isPresented: Binding(
                                get: { !deleteItems.isEmpty }, set: { if !$0 { deleteItems = [] } })) {
            delete(deleteItems)
        }
        .tweakBoxMessageDialog(title: "提示", message: $message)
    }

    private var content: some View {
        List {
            if isLoading && items.isEmpty {
                loadingRow
            } else if visibleItems.isEmpty {
                TweakBoxEmptyState(icon: searchText.isEmpty ? "folder" : "magnifyingglass",
                                title: searchText.isEmpty ? "文件夹是空的" : "没有匹配的文件",
                                detail: searchText.isEmpty ? "点右上角 … 导入和创建一个文件" : "")
                    .tweakBoxListRow()
            }
            ForEach(paged) { item in
                row(item)
                    .tweakBoxLongPress(enabled: !selecting && (!isPicking || item.canImportProject)) { menuItem = item }
                    .tweakBoxSwipeActions(id: "file:\(item.id)",
                                          enabled: !selecting && !isPicking, actions: [
                        TweakBoxSwipeAction("重命名", icon: "pencil") {
                            renameText = item.name; renameItem = item
                        },
                        TweakBoxSwipeAction("分享", icon: "square.and.arrow.up",
                                            kind: .prominent) { actions.shareURLs([item.url]) },
                        TweakBoxSwipeAction("删除", icon: "trash") {
                            deleteItems = [item]
                        },
                    ])
                    .tweakBoxListRow(vertical: 5)
                    .onAppear {
                        if item.id == paged.last?.id, displayLimit < visibleItems.count {
                            displayLimit += 200
                        }
                    }
            }
            if displayLimit < visibleItems.count {
                loadingRow
            }
        }
        .listStyle(.plain)
        .background(TweakBoxGlassBackground())
        .scrollContentBackground(.hidden)
        .tweakBoxGlassNavigationBar(title: barTitle, localized: isDocumentsRoot)
        .safeAreaInset(edge: .top) {
            TweakBoxGlassSearchBar(text: $searchText, prompt: "搜索文件")
                .padding(.horizontal, TweakBoxTheme.pageInset)
                .padding(.vertical, 8)
        }
        .scrollDismissesKeyboard(.immediately)
        .refreshable { reload() }
        .onAppear { reload() }
        .onReceive(NotificationCenter.default.publisher(for: .tweakBoxIncomingFile)) { _ in
            reload()
        }
        .onChange(of: searchText) { _ in
            displayLimit = 200
            refreshVisible()
            // 被搜索过滤掉的已选项同步取消，不批量操作看不见的文件。
            selection.formIntersection(Set(visibleItems.map(\.id)))
        }
        .onChange(of: sort) { _ in displayLimit = 200; refreshVisible() }
        .onChange(of: showHidden) { _ in reload() }
        .toolbar { toolbar }
        // 悬浮操作栏走底部安全区内嵌：文件 Tab 的底部留白在它外层，
        // 操作栏叠在悬浮底栏上方；导入选择弹窗没有底栏，贴底显示。
        .safeAreaInset(edge: .bottom, spacing: 0) {
            bottomBar
                .animation(TweakBoxTheme.glassSpring, value: selection.isEmpty)
                .animation(TweakBoxTheme.glassSpring, value: selecting)
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if selecting {
            ToolbarItem(placement: .topBarLeading) {
                // 全选后不切换成取消全选：要退出多选点右上角取消。
                Button("全选".tweakBoxLocalized) {
                    selection = Set(visibleItems.map(\.id))
                }
                .tweakBoxGlassBarTextButton()
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("取消".tweakBoxLocalized) { selecting = false; selection.removeAll() }.tweakBoxGlassBarTextButton(prominent: true)
            }
        } else {
            ToolbarItem(placement: .topBarLeading) {
                Button { showListMenu = true } label: {
                    Image(systemName: "list.bullet")
                        .tweakBoxGlassBarButton()
                }
                .accessibilityLabel("选择".tweakBoxLocalized)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showCreateMenu = true } label: {
                    Image(systemName: "ellipsis")
                        .tweakBoxGlassBarButton()
                }
                .accessibilityLabel("新建".tweakBoxLocalized)
            }
        }
    }

    /// 底部悬浮栏：多选且已选了项时是六项操作栏，未选任何项不显示；
    /// 复制/剪切后换成右侧小粘贴按钮，两者都在悬浮底栏上方同一位置。
    /// 选择模式（导入项目）只给导入按钮，同样未选不显示。
    @ViewBuilder
    private var bottomBar: some View {
        if overlayState.presentedCount > 0 {
            EmptyView()
        } else if selecting, !selection.isEmpty {
            selectionBar
                .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if !selecting, !isPicking, !clipboard.urls.isEmpty {
            pasteBar
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    /// 多选操作栏：复制、剪切、移到、压缩、分享、删除从左到右并排，
    /// 删除放最后。每项图标加文字横向排，整栏与编辑器状态栏同高。
    /// 只在已选了项时出现。
    private var selectionBar: some View {
        Group {
            if isPicking {
                // 导入选择与项目多选同一栏式：左已选数、右导入。
                HStack {
                    Text("已选 %@ 项".tweakBoxFormat("\(selection.count)"))
                        .font(TweakBoxTheme.secondaryFont)
                        .foregroundStyle(TweakBoxTheme.secondaryText)
                    Spacer()
                    Button("导入".tweakBoxLocalized) {
                        if selectedItems.contains(where: {
                            ($0.isArchive && !$0.canImportProject) || $0.isBundleDirectory
                        }) {
                            message = "所选包含不能导入为项目的文件，请取消选择后重试"
                        } else {
                            onPick?(selectedItems.map(\.url))
                        }
                    }
                    .tweakBoxGlassBarTextButton(prominent: true, height: 30)
                }
            } else {
                HStack(spacing: 4) {
                    barButton("复制", icon: "doc.on.doc") { stageClipboard(isCut: false) }
                    barButton("剪切", icon: "scissors") { stageClipboard(isCut: true) }
                    barButton("移到", icon: "folder") {
                        actions.presentTransfer(
                            TweakBoxTransfer(items: selectedItems, isMove: true)) { _, urls, result in
                            clipboard.remove(urls)
                            reload()
                            if result.failures > 0 {
                                // 失败保留多选勾选（已成功项随 reload 自动剔除），可重试。
                                message = "%@ 项%@失败".tweakBoxFormat(
                                    "\(result.failures)", "移动".tweakBoxLocalized)
                            } else {
                                selecting = false
                                selection.removeAll()
                                if result.skipped > 0, result.skipped == urls.count {
                                    message = "已在目标文件夹中，无需%@".tweakBoxFormat(
                                        "移动".tweakBoxLocalized)
                                }
                            }
                        }
                    }
                    barButton("重命名", icon: "pencil") {
                        batchPrefix = ""
                        showBatchRename = true
                    }
                    barButton("压缩", icon: "archivebox") {
                        actions.presentCompress(selectedItems, in: directory,
                                    onChanged: { reload() },
                                    onSuccess: {
                                        selecting = false
                                        selection.removeAll()
                                    })
                    }
                    barButton("分享", icon: "square.and.arrow.up") {
                        shareClearsSelection = true
                        actions.shareURLs(selectedItems.map(\.url)) {
                            shareClearsSelection = false
                        }
                    }
                    barButton("删除", icon: "trash") {
                        deleteItems = selectedItems
                    }
                }
            }
        }
        .tweakBoxSelectionBar()
    }

    private func barButton(_ title: String, icon: String,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .medium))
                Text(title.tweakBoxLocalized)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(TweakBoxTheme.accent)
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            // 每项独立玻璃胶囊描边，与状态栏编码胶囊同一套效果。
            .tweakBoxGlassCapsule()
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    /// 粘贴按钮：复制/剪切后出现在底栏上方右侧的小胶囊，
    /// 图标区分复制/剪切并带项数，点按粘贴到当前文件夹，
    /// 右侧小叉取消。整栏高 44，与多选操作栏、编辑器状态栏一致。
    private var pasteBar: some View {
        HStack {
            Spacer()
            HStack(spacing: 0) {
                Button { pasteClipboard() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: clipboard.isCut ? "scissors" : "doc.on.clipboard")
                            .font(.system(size: 16, weight: .medium))
                        Text("粘贴".tweakBoxLocalized + " \(clipboard.urls.count)")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(TweakBoxTheme.accent)
                    .padding(.leading, 14)
                    .padding(.trailing, 10)
                    .frame(height: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Divider().frame(height: 20)
                Button {
                    TweakBoxHaptics.selection()
                    withAnimation(TweakBoxTheme.glassSpring) { clipboard.clear() }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(TweakBoxTheme.secondaryText)
                        .frame(width: 34, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("取消粘贴".tweakBoxLocalized)
            }
            .tweakBoxGlassBarSurface(radius: 22)
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 8)
    }

    /// 复制/剪切：记下所选并退出多选，粘贴按钮随即出现在右下，
    /// 换到目标文件夹点它即可放下。
    private func stageClipboard(isCut: Bool) {
        guard !selectedItems.isEmpty else { return }
        TweakBoxHaptics.light()
        withAnimation(TweakBoxTheme.glassSpring) {
            clipboard.stage(selectedItems.map(\.url), isCut: isCut)
            selecting = false
            selection.removeAll()
        }
    }

    /// 粘贴到当前文件夹：后台执行带 HUD，大文件不卡界面；
    /// 剪切成功后清除待粘贴，复制保留可多处粘贴；
    /// 部分失败只保留失败项，方便换个地方重试，不重复复制已成功项。
    private func pasteClipboard() {
        let urls = clipboard.urls
        let isCut = clipboard.isCut
        let destination = directory
        guard !urls.isEmpty else { return }
        TweakBoxHaptics.light()
        actions.runFileTask(isCut ? "正在移动…" : "正在复制…") {
            TweakBoxFileActionCenter.transferURLs(urls, isMove: isCut, to: destination,
                              allowSameFolderCopy: true)
        } completion: { result in
            reload()
            if result.failures > 0 {
                clipboard.stage(result.failedURLs + result.skippedURLs, isCut: isCut)
                message = "%@ 项%@失败".tweakBoxFormat(
                    "\(result.failures)", (isCut ? "移动" : "复制").tweakBoxLocalized)
            } else if result.skipped == urls.count {
                message = "已在目标文件夹中，无需%@".tweakBoxFormat(
                    (isCut ? "移动" : "复制").tweakBoxLocalized)
            } else {
                if isCut {
                    withAnimation(TweakBoxTheme.glassSpring) { clipboard.clear() }
                }
                reveal(urls.map(\.lastPathComponent))
                actions.showSuccess(isCut ? "移动完成" : "复制完成")
            }
        }
    }

    /// 操作结果被当前搜索词过滤看不见时清搜索词，
    /// 避免以为没生效而重复操作堆副本。
    private func reveal(_ names: [String]) {
        guard !searchText.isEmpty else { return }
        let query = searchText.lowercased()
        if !names.contains(where: { $0.lowercased().contains(query) }) {
            searchText = ""
        }
    }

    @ViewBuilder
    private func row(_ item: TweakBoxFileItem) -> some View {
        let label = TweakBoxListRow(
            title: item.name, subtitle: subtitle(item),
            options: .init(selected: selecting && selection.contains(item.id), textSpacing: 3, titleLineLimit: 1)) {
            if selecting {
                if selection.contains(item.id) {
                    TweakBoxSelectionCheck()
                } else {
                    Circle().strokeBorder(TweakBoxTheme.secondaryText, lineWidth: 1.5)
                        .frame(width: 22, height: 22)
                }
            }
            // 图标分类走主题 fileSymbol/fileColor；应用包按包名取 shippingbox。
            TweakBoxGlassFileIcon(path: item.name,
                                  isDirectory: item.isDirectory && !item.isBundleDirectory)
        } trailing: {
            if item.isDirectory && !selecting {
                TweakBoxChevron()
            }
        }
        // 目录也走点按统一处理：长按菜单刚弹出时抑制随后的点按误触，
        // 避免松手同时导航进文件夹。
        label.onTapGesture {
            guard menuItem == nil, !TweakBoxLongPressSuppressor.consume() else { return }
            NotificationCenter.default.post(name: .tweakBoxSwipeOpened, object: "")
            if selecting {
                TweakBoxHaptics.selection()
                if selection.contains(item.id) { selection.remove(item.id) }
                else { selection.insert(item.id) }
            } else if item.isDirectory {
                path.append(item.url)
            } else if let onPick {
                if (item.isArchive && !item.canImportProject) || item.isBundleDirectory {
                    message = "该文件不能导入为项目"
                } else {
                    onPick([item.url])
                }
            } else if item.isCertificate {
                actions.openCertificate(item)
            } else if item.isMedia {
                actions.openPlayer(item, siblings: items.filter(\.isMedia).sorted {
                    $0.name.localizedStandardCompare($1.name) == .orderedAscending
                }.map(\.url))
            } else if item.isPlist {
                actions.plistItem = item
            } else if item.isTextFile {
                editingItem = item
            } else if item.canPreview {
                actions.previewURL = item.url
            } else {
                // 无直接打开方式（deb/ipa/压缩包/二进制等）：
                // 点按直接弹长按同款菜单，不进预览占位页。
                menuItem = item
            }
        }
    }

    /// 右上 … 自绘菜单：只留新建类（回收站与排序在左上列表菜单）。
    private var createMenuItems: [TweakBoxGlassMenuItem] {
        [
            TweakBoxGlassMenuItem("文件夹", icon: "folder.badge.plus") {
                newFolderName = ""; showNewFolder = true
            },
            TweakBoxGlassMenuItem("空文件", icon: "doc.badge.plus") {
                newFileName = ""; showNewFile = true
            },
            TweakBoxGlassMenuItem("导入文件", icon: "square.and.arrow.down") { showImporter = true },
        ]
    }

    /// 左上列表菜单：选择、回收站、排序（选中态），与项目页同一构成；
    /// 没有文件时不显示选择，导入选择模式没有回收站入口。
    private var listMenuItems: [TweakBoxGlassMenuItem] {
        var items: [TweakBoxGlassMenuItem] = []
        if !visibleItems.isEmpty {
            items.append(TweakBoxGlassMenuItem("选择", icon: "checkmark.circle") { selecting = true })
        }
        if !isPicking {
            items.append(TweakBoxGlassMenuItem("回收站", icon: "trash") {
                path.append(TweakBoxTrashDestination.trash)
            })
        }
        for option in Sort.allCases {
            items.append(TweakBoxGlassMenuItem(
                "排序".tweakBoxLocalized + " · " + option.rawValue.tweakBoxLocalized,
                icon: "arrow.up.arrow.down",
                selected: sort == option) { sort = option })
        }
        return items
    }

    private func subtitle(_ item: TweakBoxFileItem) -> String {
        guard item.detailsLoaded else {
            return item.isDirectory ? "文件夹".tweakBoxLocalized : "计算中…".tweakBoxLocalized
        }
        let date = item.modified.formatted(date: .numeric, time: .shortened)
        if item.isBundleDirectory { return "%@ · 应用包".tweakBoxFormat(date) }
        if item.isDirectory {
            return "\(date) · " + "%@ 项".tweakBoxFormat("\(item.itemCount ?? 0)")
        }
        return "\(date) · \(item.size.tweakBoxFileSize)"
    }

    // MARK: - 文件操作

    /// 后台读目录：先只取文件名和是否文件夹快速上屏，
    /// 大小/日期再后台补齐刷新；代次号防旧结果覆盖新目录。
    private func reload() {
        loadGeneration += 1
        let generation = loadGeneration
        let folder = directory, hidden = showHidden
        if items.isEmpty { isLoading = true }
        DispatchQueue.global(qos: .userInitiated).async {
            let urls = (try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
            let loaded: [TweakBoxFileItem] = urls.compactMap { url in
                guard hidden || !url.lastPathComponent.hasPrefix(".") else { return nil }
                let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                return TweakBoxFileItem(url: url, isDirectory: isDir, size: 0,
                                     modified: .distantPast,
                                     isMachO: !isDir && TweakBoxFileItem.isMachOFile(url),
                                     detailsLoaded: false,
                                     isTextContent: !isDir && TweakBoxFileItem.sniffTextFile(url))
            }
            DispatchQueue.main.async {
                guard generation == loadGeneration else { return }
                items = loaded
                selection.formIntersection(Set(items.map(\.id)))
                displayLimit = 200
                isLoading = false
                refreshVisible()
                loadDetails(generation: generation, showHidden: hidden)
            }
        }
    }

    /// 后台补齐大小/日期与文件夹直属个数，完成后一次性刷新
    /// （按大小/日期排序时重排）。个数只数直属内容不递归，
    /// 大文件夹也不拖慢列表；递归总数在属性页看。
    /// 文件夹直属个数缓存：键含文件夹修改时间与隐藏口径，
    /// 目录内容变化修改时间随之变化，旧缓存自动失效不重算遍历。
    private static var itemCountCache: [String: Int] = [:]
    private static let itemCountCacheLock = NSLock()

    private func loadDetails(generation: Int, showHidden: Bool) {
        let entries = items.map { ($0.url, $0.isDirectory) }
        DispatchQueue.global(qos: .utility).async {
            var details: [String: (Int64, Date, Int?)] = [:]
            for (url, isDirectory) in entries {
                let values = try? url.resourceValues(forKeys: [.fileSizeKey])
                var count: Int?
                if isDirectory {
                    let stamp = url.tweakBoxDisplayDate.timeIntervalSince1970
                    let key = "\(url.path)|\(stamp)|\(showHidden)"
                    Self.itemCountCacheLock.lock()
                    count = Self.itemCountCache[key]
                    Self.itemCountCacheLock.unlock()
                    if count == nil {
                        let names = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
                        count = showHidden ? names.count
                            : names.filter { !$0.hasPrefix(".") }.count
                        Self.itemCountCacheLock.lock()
                        if Self.itemCountCache.count > 4096 { Self.itemCountCache.removeAll() }
                        Self.itemCountCache[key] = count
                        Self.itemCountCacheLock.unlock()
                    }
                }
                details[url.path] = (Int64(values?.fileSize ?? 0),
                                     url.tweakBoxDisplayDate,
                                     count)
            }
            DispatchQueue.main.async {
                guard generation == loadGeneration else { return }
                items = items.map { item in
                    guard let detail = details[item.id] else { return item }
                    var updated = item
                    updated.size = detail.0
                    updated.modified = detail.1
                    updated.itemCount = detail.2
                    updated.detailsLoaded = true
                    return updated
                }
                refreshVisible()
            }
        }
    }

    private func uniqueURL(in folder: URL, name: String) -> URL {
        TweakBoxUniqueURL.make(in: folder, name: name)
    }

    private func createFolder() {
        let name = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains("/") else {
            message = "请输入有效文件名。"
            return
        }
        do {
            try FileManager.default.createDirectory(
                at: uniqueURL(in: directory, name: name), withIntermediateDirectories: false)
            reveal([name])
            reload()
        } catch { message = "创建失败：%@".tweakBoxFormat(error.localizedDescription) }
    }

    private func createFile() {
        let name = newFileName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains("/") else {
            message = "请输入有效文件名。"
            return
        }
        if FileManager.default.createFile(
            atPath: uniqueURL(in: directory, name: name).path, contents: nil) {
            reveal([name])
            reload()
        } else {
            message = "创建失败"
        }
    }

    /// 从系统文件导入到当前文件夹，同名自动改名；后台执行带 HUD。
    private func importFiles(_ urls: [URL]) {
        let destination = directory
        actions.runFileTask("正在导入…") {
            var failures = 0
            for url in urls {
                do {
                    let target = TweakBoxUniqueURL.make(in: destination,
                                                         name: url.lastPathComponent)
                    try FileManager.default.copyItem(at: url, to: target)
                    // 导入落盘统一当前时间，列表看到的是导入日期。
                    TweakBoxStampImportedTree(target)
                } catch { failures += 1 }
            }
            return failures
        } completion: { failures in
            reveal(urls.map(\.lastPathComponent))
            reload()
            if failures > 0 {
                message = "%@ 个文件导入失败".tweakBoxFormat(failures)
            }
        }
    }

    private func rename() {
        guard let item = renameItem else { return }
        let name = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        renameItem = nil
        guard !name.isEmpty, !name.contains("/") else {
            message = "请输入有效文件名。"
            return
        }
        guard name != item.name else { return }
        do {
            let fm = FileManager.default
            let destination = name.lowercased() == item.name.lowercased()
                ? directory.appendingPathComponent(name)
                : uniqueURL(in: directory, name: name)
            if name.lowercased() == item.name.lowercased() {
                // 只改大小写：大小写不敏感文件系统上目标即自身，
                // 先移到临时名再移回，改名才真正生效。
                let staging = uniqueURL(in: directory,
                                        name: ".tweakbox-rename-\(UUID().uuidString)")
                try fm.moveItem(at: item.url, to: staging)
                do {
                    try fm.moveItem(at: staging,
                                    to: directory.appendingPathComponent(name))
                } catch {
                    try? fm.moveItem(at: staging, to: item.url)
                    throw error
                }
            } else {
                try fm.moveItem(at: item.url, to: destination)
            }
            // 待粘贴源路径随改名重映射；新名被搜索过滤时清搜索词。
            clipboard.rename(from: item.url, to: destination)
            reveal([destination.lastPathComponent])
            reload()
        } catch { message = "重命名失败：%@".tweakBoxFormat(error.localizedDescription) }
    }

    /// 批量重命名：所选按名称排序，统一前缀加序号、保留扩展名
    /// （文件夹整名替换）。两段式先移临时名再落目标名，
    /// 所选内部互撞不覆盖；与未选文件重名自动追加编号。
    private func batchRename() {
        let prefix = batchPrefix.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prefix.isEmpty, !prefix.contains("/") else {
            message = "请输入有效文件名。"
            return
        }
        let targets = selectedItems.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        guard !targets.isEmpty else { return }
        let folder = directory
        actions.runFileTask("正在重命名…") { () -> (Int, [String]) in
            let fm = FileManager.default
            var staged: [(staging: URL, name: String)] = []
            var failures = 0
            for (index, item) in targets.enumerated() {
                let ext = item.isDirectory ? "" : item.url.pathExtension
                let name = ext.isEmpty ? "\(prefix)\(index + 1)"
                    : "\(prefix)\(index + 1).\(ext)"
                let staging = folder.appendingPathComponent(
                    ".tweakbox-rename-\(UUID().uuidString)")
                do {
                    try fm.moveItem(at: item.url, to: staging)
                    staged.append((staging, name))
                } catch { failures += 1 }
            }
            var names: [String] = []
            for entry in staged {
                let destination = TweakBoxUniqueURL.make(in: folder, name: entry.name)
                do {
                    try fm.moveItem(at: entry.staging, to: destination)
                    names.append(destination.lastPathComponent)
                } catch { failures += 1 }
            }
            return (failures, names)
        } completion: { result in
            reveal(result.1)
            reload()
            if result.0 > 0 {
                message = "%@ 项重命名失败".tweakBoxFormat("\(result.0)")
            } else {
                selecting = false
                selection.removeAll()
            }
        }
    }

    private func delete(_ targets: [TweakBoxFileItem]) {
        let urls = targets.map(\.url)
        deleteItems = []
        actions.runFileTask("正在删除…") {
            // 删除统一移入共用回收站（与项目同一套），可随时恢复。
            var failures = 0
            var deleted: [URL] = []
            for url in urls {
                if TweakBoxTrashStore.moveToTrash(url) == nil {
                    deleted.append(url)
                } else { failures += 1 }
            }
            return (failures, deleted)
        } completion: { result in
            // 已删文件若在待粘贴内容里，同步剔除。
            clipboard.remove(result.1)
            reload()
            if result.0 > 0 {
                // 部分失败保留多选与未删项勾选，可重试。
                message = "%@ 项删除失败".tweakBoxFormat("\(result.0)")
            } else {
                selecting = false
                selection.removeAll()
            }
        }
    }

    /// 单个导入：结果由导入器自己的 HUD/提示呈现，这里不预先报成功，
    /// 避免导入实际失败时先给假成功提示。
    private func importAsProject(_ item: TweakBoxFileItem) {
        if item.isArchive { importer.importArchiveURL(item.url) }
        else { importer.import([item.url]) }
    }

}
