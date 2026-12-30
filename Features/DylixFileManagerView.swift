// TweakBox 文件管理：浏览沙盒 Documents，一般文件管理器操作；
// 也可作选择模式（onPick 非空）供项目导入从文件 Tab 选文件。
import SwiftUI
import QuickLook
import UniformTypeIdentifiers

struct DylixFileItem: Identifiable {
    let url: URL
    let isDirectory: Bool
    var size: Int64
    var modified: Date
    /// 大小/日期是否已后台补齐（先显示文件名，详情延迟刷新）。
    var detailsLoaded = true
    var id: String { url.path }
    var name: String { url.lastPathComponent }
    /// 可解压的压缩包（libarchive 实际支持的格式；ipa/pkg/jar 本质 zip/xar）。
    var isArchive: Bool {
        ["zip", "tar", "gz", "tgz", "bz2", "tbz", "tbz2", "xz", "txz",
         "7z", "rar", "cab", "cpio", "deb", "ipa", "pkg", "jar"]
            .contains(url.pathExtension.lowercased())
    }
    /// 可导入为项目的压缩包（ipa/pkg/deb 等安装包不算项目源码包）。
    var canImportProject: Bool {
        ["zip", "tar", "gz", "tgz", "bz2", "tbz", "tbz2", "xz", "txz", "7z", "rar"]
            .contains(url.pathExtension.lowercased())
    }
    var isDeb: Bool { url.pathExtension.lowercased() == "deb" }
    var isDylib: Bool { url.pathExtension.lowercased() == "dylib" }
    /// 音视频点开进播放器（同目录列表），长按菜单保留 QuickLook 预览。
    var isMedia: Bool { !isDirectory && DylixMediaKind.isMedia(url) }
    /// plist 点开走属性编辑，长按菜单保留文本编辑二选一。
    var isPlist: Bool { !isDirectory && url.pathExtension.lowercased() == "plist" }
    /// 可文本编辑：常见代码/文本/配置扩展名，或无扩展名的 Makefile/control，
    /// 且大小在 2 MB 内（大文件走 QuickLook 预览防卡顿）。
    var isTextFile: Bool {
        guard !isDirectory, detailsLoaded, size <= 2 * 1024 * 1024 else { return false }
        let ext = url.pathExtension.lowercased()
        if ext.isEmpty {
            return ["makefile", "control", "license", "readme", "changelog",
                    "dockerfile", "gemfile", "podfile", "cartfile"].contains(name.lowercased())
                || name.hasPrefix(".")
        }
        return ["txt", "md", "log", "srt", "csv", "tsv", "m", "mm", "h", "hpp", "swift",
                "xm", "x", "c", "cpp", "cc", "cxx", "java", "kt", "kts", "py", "rb", "php",
                "go", "rs", "lua", "pl", "pm", "sql", "js", "ts", "jsx", "tsx", "vue",
                "json", "xcstrings", "xml", "storyboard", "xib", "entitlements", "strings",
                "yml", "yaml", "toml", "ini", "cfg", "conf", "properties", "env",
                "sh", "zsh", "bash", "fish", "bat", "ps1", "css", "scss", "less",
                "html", "htm", "svg", "xcconfig", "modulemap", "pbxproj", "gradle",
                "metal", "glsl", "proto", "graphql", "s", "asm", "def", "list"].contains(ext)
    }
}

/// 同名自动改名：name、name-1、name-2…（文件操作、压缩暂存、分享接收共用）。
enum DylixUniqueURL {
    static func make(in folder: URL, name: String) -> URL {
        var destination = folder.appendingPathComponent(name)
        var index = 1
        while FileManager.default.fileExists(atPath: destination.path) {
            let base = (name as NSString).deletingPathExtension
            let ext = (name as NSString).pathExtension
            destination = folder.appendingPathComponent(
                ext.isEmpty ? "\(base)-\(index)" : "\(base)-\(index).\(ext)")
            index += 1
        }
        return destination
    }
}

struct DylixShareURLs: Identifiable {
    let id = UUID()
    let urls: [URL]
}

struct DylixTransfer: Identifiable {
    let id = UUID()
    let items: [DylixFileItem]
    let isMove: Bool
}

struct DylixFileManagerView: View {
    let directory: URL
    var onPick: (([URL]) -> Void)?

    @State private var items: [DylixFileItem] = []
    @State private var searchText = ""
    @State private var sort: Sort = .name
    @State private var selecting = false
    @State private var selection = Set<String>()
    @State private var share: DylixShareURLs?
    @State private var previewURL: URL?
    @State private var editingItem: DylixFileItem?
    @State private var hexItem: DylixFileItem?
    @State private var machOItem: DylixFileItem?
    @State private var plistItem: DylixFileItem?
    @State private var mediaSelection: DylixMediaSelection?
    @State private var message: String?
    @State private var taskState: DylixTaskState?
    @State private var showNewFolder = false
    @State private var newFolderName = ""
    @State private var showNewFile = false
    @State private var newFileName = ""
    @State private var showImporter = false
    @AppStorage("DylixShowHiddenFiles") private var showHidden = false
    @State private var renameItem: DylixFileItem?
    @State private var renameText = ""
    @State private var deleteItems: [DylixFileItem] = []
    @State private var transfer: DylixTransfer?
    @State private var propertiesItem: DylixFileItem?
    @State private var passwordItem: DylixFileItem?
    @State private var passwordText = ""
    @State private var importer = DylixCompilerController()
    @State private var isLoading = false
    @State private var visibleItems: [DylixFileItem] = []
    @State private var displayLimit = 200
    @State private var loadGeneration = 0
    /// 文件名搜索索引：小写文件名 -> 条目 id 集合，搜索查索引不遍历磁盘；
    /// reload 时按新旧条目差异增量更新。
    @State private var searchIndex: [String: Set<String>] = [:]

    enum Sort: String, CaseIterable {
        case name = "名称", date = "日期", size = "大小"
    }

    init(directory: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0],
         onPick: (([URL]) -> Void)? = nil) {
        self.directory = directory
        self.onPick = onPick
    }

    private var isPicking: Bool { onPick != nil }
    private var selectedItems: [DylixFileItem] { items.filter { selection.contains($0.id) } }

    private var visible: [DylixFileItem] { visibleItems }
    /// 分页显示：先 200 条，滚动到底部行出现时加载下一批。
    private var paged: [DylixFileItem] { Array(visibleItems.prefix(displayLimit)) }

    /// 按当前搜索/排序重算可见列表；搜索走文件名索引。
    private func refreshVisible() {
        var list: [DylixFileItem]
        if searchText.isEmpty {
            list = items
        } else {
            let query = searchText.lowercased()
            var matched = Set<String>()
            for (name, ids) in searchIndex where name.contains(query) {
                matched.formUnion(ids)
            }
            list = items.filter { matched.contains($0.id) }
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

    /// 索引增量更新：只增删新旧条目差异，不整表重建。
    private func updateIndex(from old: [DylixFileItem], to new: [DylixFileItem]) {
        let oldIDs = Set(old.map(\.id)), newIDs = Set(new.map(\.id))
        for item in old where !newIDs.contains(item.id) {
            let key = item.name.lowercased()
            searchIndex[key]?.remove(item.id)
            if searchIndex[key]?.isEmpty == true { searchIndex[key] = nil }
        }
        for item in new where !oldIDs.contains(item.id) {
            searchIndex[item.name.lowercased(), default: []].insert(item.id)
        }
    }

    var body: some View {
        List {
            if isLoading && items.isEmpty {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("正在加载…").foregroundStyle(DylixTheme.secondaryText)
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else if visible.isEmpty {
                DylixEmptyState(icon: searchText.isEmpty ? "folder" : "magnifyingglass",
                                title: searchText.isEmpty ? "文件夹是空的" : "没有匹配的文件")
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets())
            }
            ForEach(paged) { item in
                row(item)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 5, leading: DylixTheme.pageInset, bottom: 5, trailing: DylixTheme.pageInset))
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if !selecting {
                            Button(role: .destructive) { deleteItems = [item] } label: {
                                Label("删除", systemImage: "trash")
                            }
                            Button { share = DylixShareURLs(urls: [item.url]) } label: {
                                Label("分享", systemImage: "square.and.arrow.up")
                            }.tint(DylixTheme.accent)
                            Button { renameText = item.name; renameItem = item } label: {
                                Label("重命名", systemImage: "pencil")
                            }.tint(.orange)
                        }
                    }
                    .contextMenu { if !selecting { menu(item) } }
                    .onAppear {
                        if item.id == paged.last?.id, displayLimit < visible.count {
                            displayLimit += 200
                        }
                    }
            }
            if displayLimit < visible.count {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("正在加载…").foregroundStyle(DylixTheme.secondaryText)
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .background(DylixGlassBackground())
        .scrollContentBackground(.hidden)
        .dylixGlassNavigationBar()
        .navigationTitle(isPicking ? "选择要导入的文件"
            : directory.lastPathComponent == "Documents" ? "文件" : directory.lastPathComponent)
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $searchText, prompt: "搜索文件")
        .refreshable { reload() }
        .onAppear { reload() }
        .onChange(of: searchText) { _ in displayLimit = 200; refreshVisible() }
        .onChange(of: sort) { _ in displayLimit = 200; refreshVisible() }
        .toolbar { toolbar }
        .safeAreaInset(edge: .bottom) { if selecting { selectionBar } }
        .quickLookPreview($previewURL)
        .dylixTaskOverlay(taskState) { taskState = nil }
        .sheet(item: $share) { DylixShareSheet(items: $0.urls) }
        .sheet(item: $transfer) { transfer in
            NavigationStack {
                DylixFolderPickerView { destination in
                    performTransfer(transfer, to: destination)
                    self.transfer = nil
                }
                .navigationTitle(transfer.isMove ? "移动到" : "复制到")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { self.transfer = nil }
                    }
                }
            }
        }
        .sheet(item: $propertiesItem) { DylixFilePropertiesView(item: $0) }
        .sheet(item: $editingItem) { item in
            DylixTextFileEditorView(item: item) { reload() }
        }
        .sheet(item: $hexItem) { item in
            DylixHexEditorView(item: item) { reload() }
        }
        .sheet(item: $machOItem) { item in
            DylixMachOEditorView(item: item) { reload() }
        }
        .sheet(item: $plistItem) { item in
            DylixPlistEditorView(item: item) { reload() }
        }
        .sheet(item: $mediaSelection) { selection in
            DylixMediaPlayerView(selection: selection)
        }
        .sheet(isPresented: $showImporter) {
            DylixDocumentImportPicker(contentTypes: [.item], allowsMultipleSelection: true) { urls in
                showImporter = false
                importFiles(urls)
            } onCancel: { showImporter = false }
        }
        .dylixTextDialog(title: "新建空文件", placeholder: "文件名称", text: $newFileName,
                         confirmTitle: "创建", isPresented: $showNewFile) { createFile() }
        .dylixTextDialog(title: "新建文件夹", placeholder: "文件夹名称", text: $newFolderName,
                         confirmTitle: "创建", isPresented: $showNewFolder) { createFolder() }
        .dylixTextDialog(title: "重命名", placeholder: "新名称", text: $renameText,
                         confirmTitle: "保存", isPresented: Binding(
                            get: { renameItem != nil }, set: { if !$0 { renameItem = nil } })) { rename() }
        .dylixConfirmDialog(title: "删除所选 %@ 项？".dylixFormat("\(deleteItems.count)"),
                            message: "删除后无法恢复。", confirmTitle: "删除", destructive: true,
                            isPresented: Binding(
                                get: { !deleteItems.isEmpty }, set: { if !$0 { deleteItems = [] } })) {
            delete(deleteItems)
        }
        .dylixMessageDialog(title: "提示", message: message ?? "", isPresented: Binding(
            get: { message != nil }, set: { if !$0 { message = nil } }))
        .dylixTextDialog(title: "输入解压密码", placeholder: "密码", text: $passwordText,
                         confirmTitle: "解压", secure: true, isPresented: Binding(
                            get: { passwordItem != nil },
                            set: { if !$0 { passwordItem = nil } })) {
            if let item = passwordItem { unzip(item, password: passwordText) }
            passwordText = ""
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if selecting {
            ToolbarItem(placement: .topBarLeading) {
                Button((selection.count == visible.count && !visible.isEmpty ? "取消全选" : "全选").dylixLocalized) {
                    selection = selection.count == visible.count ? [] : Set(visible.map(\.id))
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("完成") { selecting = false; selection.removeAll() }
            }
        } else {
            ToolbarItem(placement: .topBarLeading) {
                Button { selecting = true } label: {
                    Text("选择")
                        .font(DylixTheme.bodyFont.weight(.medium))
                        .padding(.horizontal, 14)
                        .frame(height: 36)
                        .dylixGlassCard(radius: 18)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Section("新建") {
                        Button { newFolderName = ""; showNewFolder = true } label: {
                            Label("文件夹", systemImage: "folder.badge.plus")
                        }
                        Button { newFileName = ""; showNewFile = true } label: {
                            Label("空文件", systemImage: "doc.badge.plus")
                        }
                        Button { showImporter = true } label: {
                            Label("导入文件", systemImage: "square.and.arrow.down")
                        }
                    }
                    Menu {
                        ForEach(Sort.allCases, id: \.self) { option in
                            Button { sort = option } label: {
                                if sort == option {
                                    Label(option.rawValue.dylixLocalized, systemImage: "checkmark")
                                } else {
                                    Text(option.rawValue.dylixLocalized)
                                }
                            }
                        }
                    } label: {
                        Label("排序", systemImage: "arrow.up.arrow.down")
                    }
                    Button {
                        showHidden.toggle()
                        reload()
                    } label: {
                        Label(showHidden ? "隐藏隐藏文件" : "显示隐藏文件",
                              systemImage: showHidden ? "eye.slash" : "eye")
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 17, weight: .semibold))
                        .dylixGlassBarButton()
                }
            }
        }
    }

    private var selectionBar: some View {
        HStack(spacing: 0) {
            Spacer()
            if isPicking {
                Spacer()
                Button("导入所选（%@）".dylixFormat("\(selection.count)")) {
                    onPick?(selectedItems.map(\.url))
                }
                .font(DylixTheme.bodyFont.weight(.semibold))
                .disabled(selection.isEmpty)
                Spacer()
            } else {
                barButton("square.and.arrow.up") {
                    share = DylixShareURLs(urls: selectedItems.map(\.url))
                }
                Spacer()
                barButton("doc.on.doc") {
                    transfer = DylixTransfer(items: selectedItems, isMove: false)
                }
                Spacer()
                barButton("arrow.up.forward.square") {
                    transfer = DylixTransfer(items: selectedItems, isMove: true)
                }
                Spacer()
                barButton("trash", destructive: true) { deleteItems = selectedItems }
                Spacer()
                Menu {
                    Button { zip(selectedItems) } label: {
                        Label("压缩为 zip", systemImage: "archivebox")
                    }
                    Button {
                        for item in selectedItems where item.canImportProject || item.isDirectory {
                            importAsProject(item)
                        }
                    } label: {
                        Label("导入为项目", systemImage: "folder.badge.plus")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 18))
                        .foregroundStyle(selection.isEmpty ? Color.secondary : DylixTheme.accent)
                }
                .disabled(selection.isEmpty)
                Spacer()
            }
        }
        .dylixSelectionBar()
    }

    private func barButton(_ icon: String, destructive: Bool = false,
                           action: @escaping () -> Void) -> some View {
        Button(role: destructive ? .destructive : nil, action: action) {
            Image(systemName: icon)
                .font(.system(size: 19))
                .foregroundStyle(selection.isEmpty ? Color.secondary
                    : destructive ? Color.red : DylixTheme.accent)
        }
        .disabled(selection.isEmpty)
    }

    @ViewBuilder
    private func row(_ item: DylixFileItem) -> some View {
        let label = HStack(spacing: 12) {
            if selecting {
                Image(systemName: selection.contains(item.id) ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22))
                    .foregroundStyle(selection.contains(item.id) ? DylixTheme.accent : Color.secondary)
            }
            Image(systemName: icon(item))
                .font(.system(size: 19))
                .foregroundStyle(iconColor(item))
                .frame(width: DylixTheme.fileIconBox, height: DylixTheme.fileIconBox)
                .background(iconColor(item).opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: DylixTheme.iconRadius, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).font(DylixTheme.bodyFont.weight(.medium)).lineLimit(1)
                Text(subtitle(item)).font(DylixTheme.secondaryFont).foregroundStyle(DylixTheme.secondaryText)
            }
            Spacer()
            if item.isDirectory && !selecting {
                DylixChevron()
            }
        }
        .contentShape(Rectangle())
        if item.isDirectory && !selecting {
            NavigationLink { DylixFileManagerView(directory: item.url, onPick: onPick) } label: { label }
        } else {
            label.onTapGesture {
                if selecting {
                    if selection.contains(item.id) { selection.remove(item.id) }
                    else { selection.insert(item.id) }
                } else if let onPick {
                    onPick([item.url])
                } else if item.isMedia {
                    openPlayer(item)
                } else if item.isPlist {
                    plistItem = item
                } else if item.isTextFile {
                    editingItem = item
                } else {
                    previewURL = item.url
                }
            }
        }
    }

    @ViewBuilder
    private func menu(_ item: DylixFileItem) -> some View {
        if isPicking {
            Button { onPick?([item.url]) } label: {
                Label("导入为项目", systemImage: "folder.badge.plus")
            }
        } else {
            if item.isPlist {
                Button { plistItem = item } label: {
                    Label("属性编辑", systemImage: "slider.horizontal.3")
                }
                if item.size <= 2 * 1024 * 1024 {
                    Button { editingItem = item } label: {
                        Label("文本编辑", systemImage: "doc.text")
                    }
                }
            } else if item.isTextFile {
                Button { editingItem = item } label: { Label("编辑", systemImage: "pencil") }
            }
            if item.isMedia {
                Button { openPlayer(item) } label: { Label("播放", systemImage: "play.fill") }
            }
            if !item.isDirectory {
                Button { previewURL = item.url } label: { Label("预览", systemImage: "eye") }
                Button { hexItem = item } label: { Label("Hex 查看", systemImage: "number") }
                if item.isDylib {
                    Button { machOItem = item } label: {
                        Label("Mach-O 依赖", systemImage: "link")
                    }
                }
            }
            Button { share = DylixShareURLs(urls: [item.url]) } label: {
                Label("分享导出", systemImage: "square.and.arrow.up")
            }
            Button { renameText = item.name; renameItem = item } label: {
                Label("重命名", systemImage: "pencil")
            }
            Button { duplicate(item) } label: { Label("复制副本", systemImage: "plus.square.on.square") }
            Button { transfer = DylixTransfer(items: [item], isMove: false) } label: {
                Label("复制到…", systemImage: "doc.on.doc")
            }
            Button { transfer = DylixTransfer(items: [item], isMove: true) } label: {
                Label("移动到…", systemImage: "folder")
            }
            Button { zip([item]) } label: { Label("压缩为 zip", systemImage: "archivebox") }
            if item.isArchive {
                Button { unzip(item) } label: { Label("解压", systemImage: "archivebox.fill") }
            }
            if item.canImportProject || item.isDirectory {
                Button { importAsProject(item) } label: {
                    Label("导入为项目", systemImage: "folder.badge.plus")
                }
            }
            Button { propertiesItem = item } label: { Label("属性", systemImage: "info.circle") }
            Divider()
            Button(role: .destructive) { deleteItems = [item] } label: {
                Label("删除", systemImage: "trash")
            }
        }
    }

    private func icon(_ item: DylixFileItem) -> String {
        if item.isDirectory { return "folder.fill" }
        switch item.url.pathExtension.lowercased() {
        case "deb", "ipa", "dylib": return "shippingbox.fill"
        case "zip", "tar", "gz", "tgz", "bz2", "tbz", "tbz2", "xz", "txz", "7z", "rar", "cab", "cpio", "pkg", "jar": return "archivebox.fill"
        case "png", "jpg", "jpeg", "gif", "heic", "heif", "webp", "bmp", "tiff", "tif", "svg": return "photo.fill"
        case "pdf": return "doc.richtext.fill"
        case "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key", "rtf": return "doc.fill"
        case "mp3", "wav", "m4a", "aac", "flac", "aiff", "aif", "caf": return "music.note"
        case "mp4", "mov", "m4v": return "film.fill"
        case "m", "mm", "h", "swift", "xm", "x", "c", "cpp", "cc", "hpp": return "chevron.left.forwardslash.chevron.right"
        case "plist": return "slider.horizontal.3"
        case "txt", "md", "log", "srt": return "doc.text.fill"
        default: return "doc.fill"
        }
    }

    /// 图标分色：文件夹深绿、包橙黄、文本蓝、源码紫、图片粉、其他灰。
    private func iconColor(_ item: DylixFileItem) -> Color {
        if item.isDirectory { return DylixTheme.accent }
        switch item.url.pathExtension.lowercased() {
        case "deb", "ipa", "dylib", "zip", "tar", "gz", "tgz", "bz2", "tbz", "tbz2", "xz", "txz", "7z", "rar", "cab", "cpio", "pkg", "jar":
            return Color(red: 0.85, green: 0.58, blue: 0.10)
        case "txt", "md", "log", "srt", "json", "plist", "xml":
            return Color(red: 0.20, green: 0.45, blue: 0.85)
        case "m", "mm", "h", "swift", "xm", "x", "c", "cpp", "cc", "hpp":
            return Color(red: 0.52, green: 0.32, blue: 0.85)
        case "png", "jpg", "jpeg", "gif", "heic", "heif", "webp", "bmp", "tiff", "tif", "svg":
            return Color(red: 0.88, green: 0.35, blue: 0.55)
        case "mp3", "wav", "m4a", "aac", "flac", "aiff", "aif", "caf",
             "mp4", "mov", "m4v":
            return Color(red: 0.85, green: 0.30, blue: 0.35)
        default:
            return Color(red: 0.45, green: 0.45, blue: 0.48)
        }
    }

    private func subtitle(_ item: DylixFileItem) -> String {
        guard item.detailsLoaded else {
            return item.isDirectory ? "文件夹".dylixLocalized : "计算中…".dylixLocalized
        }
        let date = item.modified.formatted(date: .numeric, time: .shortened)
        if item.isDirectory { return "%@ · 文件夹".dylixFormat(date) }
        return "\(date) · \(ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))"
    }

    /// 打开播放器：同目录全部音视频按名称排序成播放列表。
    private func openPlayer(_ item: DylixFileItem) {
        let media = items.filter(\.isMedia).sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        let urls = media.isEmpty ? [item.url] : media.map(\.url)
        let start = media.firstIndex { $0.id == item.id } ?? 0
        mediaSelection = DylixMediaSelection(urls: urls, startIndex: start)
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
            let loaded: [DylixFileItem] = urls.compactMap { url in
                guard hidden || !url.lastPathComponent.hasPrefix(".") else { return nil }
                let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                return DylixFileItem(url: url, isDirectory: isDir, size: 0,
                                     modified: .distantPast, detailsLoaded: false)
            }
            DispatchQueue.main.async {
                guard generation == loadGeneration else { return }
                updateIndex(from: items, to: loaded)
                items = loaded
                selection.formIntersection(Set(items.map(\.id)))
                displayLimit = 200
                isLoading = false
                refreshVisible()
                loadDetails(generation: generation)
            }
        }
    }

    /// 后台补齐大小/日期，完成后一次性刷新（按大小/日期排序时重排）。
    private func loadDetails(generation: Int) {
        let urls = items.map(\.url)
        DispatchQueue.global(qos: .utility).async {
            var details: [String: (Int64, Date)] = [:]
            for url in urls {
                let values = try? url.resourceValues(
                    forKeys: [.fileSizeKey, .contentModificationDateKey])
                details[url.path] = (Int64(values?.fileSize ?? 0),
                                     values?.contentModificationDate ?? .distantPast)
            }
            DispatchQueue.main.async {
                guard generation == loadGeneration else { return }
                items = items.map { item in
                    guard let detail = details[item.id] else { return item }
                    var updated = item
                    updated.size = detail.0
                    updated.modified = detail.1
                    updated.detailsLoaded = true
                    return updated
                }
                refreshVisible()
            }
        }
    }

    private func uniqueURL(in folder: URL, name: String) -> URL {
        DylixUniqueURL.make(in: folder, name: name)
    }

    private func createFolder() {
        let name = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains("/") else { return }
        do {
            try FileManager.default.createDirectory(
                at: uniqueURL(in: directory, name: name), withIntermediateDirectories: false)
            reload()
        } catch { message = "创建失败：%@".dylixFormat(error.localizedDescription) }
    }

    private func createFile() {
        let name = newFileName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains("/") else { return }
        if FileManager.default.createFile(
            atPath: uniqueURL(in: directory, name: name).path, contents: nil) {
            reload()
        } else {
            message = "创建失败"
        }
    }

    /// 从系统文件导入到当前文件夹，同名自动改名。
    private func importFiles(_ urls: [URL]) {
        var failures = 0
        for url in urls {
            do {
                try FileManager.default.copyItem(
                    at: url, to: uniqueURL(in: directory, name: url.lastPathComponent))
            } catch { failures += 1 }
        }
        reload()
        if failures > 0 { message = "%@ 个文件导入失败".dylixFormat(failures) }
    }

    private func rename() {
        guard let item = renameItem else { return }
        let name = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        renameItem = nil
        guard !name.isEmpty, !name.contains("/"), name != item.name else { return }
        do {
            try FileManager.default.moveItem(
                at: item.url, to: uniqueURL(in: directory, name: name))
            reload()
        } catch { message = "重命名失败：%@".dylixFormat(error.localizedDescription) }
    }

    private func duplicate(_ item: DylixFileItem) {
        let base = item.url.deletingPathExtension().lastPathComponent
        let ext = item.url.pathExtension
        let name = ext.isEmpty ? "%@ 副本".dylixFormat(base) : "%@ 副本.%@".dylixFormat(base, ext)
        do {
            try FileManager.default.copyItem(at: item.url, to: uniqueURL(in: directory, name: name))
            reload()
        } catch { message = "复制失败：%@".dylixFormat(error.localizedDescription) }
    }

    private func performTransfer(_ transfer: DylixTransfer, to destination: URL) {
        var failures = 0
        for item in transfer.items {
            // 不能把文件夹移动/复制进它自己里面
            if item.isDirectory && destination.path.hasPrefix(item.url.path + "/") {
                failures += 1
                continue
            }
            let target = uniqueURL(in: destination, name: item.name)
            do {
                if transfer.isMove {
                    try FileManager.default.moveItem(at: item.url, to: target)
                } else {
                    try FileManager.default.copyItem(at: item.url, to: target)
                }
            } catch { failures += 1 }
        }
        selecting = false
        selection.removeAll()
        reload()
        if failures > 0 { message = "%@ 项%@失败".dylixFormat("\(failures)", (transfer.isMove ? "移动" : "复制").dylixLocalized) }
    }

    private func delete(_ targets: [DylixFileItem]) {
        for item in targets { try? FileManager.default.removeItem(at: item.url) }
        deleteItems = []
        selecting = false
        selection.removeAll()
        reload()
    }

    private func zip(_ targets: [DylixFileItem]) {
        let name = targets.count == 1
            ? targets[0].url.deletingPathExtension().lastPathComponent + ".zip"
            : "归档.zip"
        let destination = uniqueURL(in: directory, name: name)
        taskState = DylixTaskState(title: "正在压缩…", detail: name)
        let token = DylixTaskBegin("压缩")
        DispatchQueue.global(qos: .userInitiated).async {
            let ok = DylixFileZip.makeZip(urls: targets.map(\.url), to: destination)
            DispatchQueue.main.async {
                selecting = false
                selection.removeAll()
                let text = ok ? "已压缩为 %@".dylixFormat(destination.lastPathComponent) : "压缩失败".dylixLocalized
                taskState = DylixTaskState(title: ok ? "压缩完成" : "压缩失败",
                                           detail: text, result: ok)
                DylixTaskEnd(token, ok, text)
                reload()
                if ok { dismissTaskSoon() }
            }
        }
    }

    private func unzip(_ item: DylixFileItem, password: String? = nil) {
        let destination = uniqueURL(in: directory,
            name: item.url.deletingPathExtension().lastPathComponent)
        taskState = DylixTaskState(title: "正在解压…", detail: item.name)
        let token = DylixTaskBegin("解压")
        DispatchQueue.global(qos: .userInitiated).async {
            var error: NSError?
            let ok = item.isDeb
                ? DylixExtractDebPackage(item.url, destination, nil, nil, &error)
                : DylixExtractArchive(item.url, destination, password, nil, nil, &error)
            DispatchQueue.main.async {
                if !ok, !item.isDeb, let error,
                   error.domain == "DylixArchive", error.code == 2 {
                    taskState = nil
                    passwordText = ""
                    passwordItem = item
                    reload()
                    return
                }
                let text = ok ? "已解压到 %@".dylixFormat(destination.lastPathComponent)
                              : "解压失败：%@".dylixFormat(error?.localizedDescription ?? "未知错误".dylixLocalized)
                taskState = DylixTaskState(title: ok ? "解压完成" : "解压失败",
                                           detail: text, result: ok)
                DylixTaskEnd(token, ok, text)
                reload()
                if ok { dismissTaskSoon() }
            }
        }
    }

    /// 成功提示短暂停留后自动消失，失败保留等点按确认。
    private func dismissTaskSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            if taskState?.result == true { taskState = nil }
        }
    }

    private func importAsProject(_ item: DylixFileItem) {
        if item.isArchive { importer.importArchiveURL(item.url) }
        else { importer.import([item.url]) }
        message = "已提交导入，在项目 Tab 查看"
    }
}

// MARK: - 目标文件夹选择（移动/复制）

struct DylixFolderPickerView: View {
    let directory: URL
    let onSelect: (URL) -> Void
    @State private var folders: [URL] = []

    init(directory: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0],
         onSelect: @escaping (URL) -> Void) {
        self.directory = directory
        self.onSelect = onSelect
    }

    var body: some View {
        List {
            Button { onSelect(directory) } label: {
                Label("选择此文件夹", systemImage: "checkmark.circle.fill")
            }
            ForEach(folders, id: \.path) { folder in
                NavigationLink {
                    DylixFolderPickerView(directory: folder, onSelect: onSelect)
                } label: {
                    Label(folder.lastPathComponent, systemImage: "folder.fill")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(DylixGlassBackground())
        .dylixGlassNavigationBar()
        .navigationTitle(directory.lastPathComponent == "Documents" ? "文件" : directory.lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            let folder = directory
            DispatchQueue.global(qos: .userInitiated).async {
                let urls = (try? FileManager.default.contentsOfDirectory(
                    at: folder, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
                let loaded = urls.filter {
                    !$0.lastPathComponent.hasPrefix(".")
                        && ((try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false)
                }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
                DispatchQueue.main.async { folders = loaded }
            }
        }
    }
}

// MARK: - 属性

struct DylixFilePropertiesView: View {
    @Environment(\.dismiss) private var dismiss
    let item: DylixFileItem
    @State private var folderSize: Int64?
    @State private var fileCount: Int?

    var body: some View {
        NavigationStack {
            Form {
                LabeledContent("名称".dylixLocalized, value: item.name)
                LabeledContent("类型".dylixLocalized, value: item.isDirectory ? "文件夹".dylixLocalized
                    : (UTType(filenameExtension: item.url.pathExtension)?.localizedDescription ?? "文件".dylixLocalized))
                if item.isDirectory {
                    LabeledContent("大小".dylixLocalized, value: folderSize.map {
                        ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)
                    } ?? "计算中…".dylixLocalized)
                    LabeledContent("包含".dylixLocalized, value: fileCount.map { "%@ 个文件".dylixFormat("\($0)") } ?? "计算中…".dylixLocalized)
                } else {
                    LabeledContent("大小".dylixLocalized,
                        value: ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))
                }
                LabeledContent("修改日期".dylixLocalized,
                    value: item.modified.formatted(date: .long, time: .shortened))
                VStack(alignment: .leading, spacing: 4) {
                    Text("路径").foregroundStyle(DylixTheme.secondaryText)
                    Text(item.url.path).font(DylixTheme.captionFont).textSelection(.enabled)
                }
            }
            .scrollContentBackground(.hidden)
            .background(DylixGlassBackground())
            .dylixGlassNavigationBar()
            .navigationTitle("属性")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear { computeFolderSize() }
        }
    }

    private func computeFolderSize() {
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

// MARK: - 原生 zip 压缩（NSFileCoordinator forUploading，系统标准 zip 标准压缩级别）

enum DylixFileZip {
    /// 把一个或多个文件/文件夹压成 zip 写到 destination，成功返回 true。
    static func makeZip(urls: [URL], to destination: URL) -> Bool {
        let fm = FileManager.default
        var source = urls.first
        var staging: URL?
        if urls.count > 1 {
            let folder = fm.temporaryDirectory
                .appendingPathComponent("DylixZip-\(UUID().uuidString)")
            do {
                try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                for url in urls {
                    try fm.copyItem(at: url, to: DylixUniqueURL.make(in: folder, name: url.lastPathComponent))
                }
            } catch { return false }
            staging = folder
            source = folder
        }
        guard let source else { return false }
        defer { if let staging { try? fm.removeItem(at: staging) } }
        var result = false
        var coordinatorError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: source, options: .forUploading,
                                       error: &coordinatorError) { zipURL in
            result = (try? fm.copyItem(at: zipURL, to: destination)) != nil
        }
        return result
    }
}

struct DylixShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

/// 其他 App 分享/打开进来的文件落到 Documents，同名自动改名。
enum DylixIncomingFile {
    static func receive(_ url: URL) {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let destination = DylixUniqueURL.make(in: documents, name: url.lastPathComponent)
        try? FileManager.default.copyItem(at: url, to: destination)
    }
}
