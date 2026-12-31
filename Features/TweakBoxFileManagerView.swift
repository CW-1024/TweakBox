// TweakBox 文件管理：浏览沙盒 Documents，一般文件管理器操作；
// 也可作选择模式（onPick 非空）供项目导入从文件 Tab 选文件。
import SwiftUI
import QuickLook
import UniformTypeIdentifiers

struct TweakBoxFileItem: Identifiable {
    let url: URL
    let isDirectory: Bool
    var size: Int64
    var modified: Date
    /// 大小/日期是否已后台补齐（先显示文件名，详情延迟刷新）。
    var detailsLoaded = true
    var id: String { url.path }
    var name: String { url.lastPathComponent }
    /// 可导入为项目的压缩包扩展名（ipa/pkg/deb 等安装包不算项目源码包）。
    static let projectArchiveExtensions: Set<String> = [
        "zip", "tar", "gz", "tgz", "bz2", "tbz", "tbz2", "xz", "txz", "7z", "rar",
    ]
    /// 可解压的压缩包（libarchive 实际支持的格式；ipa/pkg/jar 本质 zip/xar）。
    var isArchive: Bool {
        Self.projectArchiveExtensions
            .union(["cab", "cpio", "deb", "ipa", "pkg", "jar"])
            .contains(url.pathExtension.lowercased())
    }
    var canImportProject: Bool {
        Self.projectArchiveExtensions.contains(url.pathExtension.lowercased())
    }
    var isDeb: Bool { url.pathExtension.lowercased() == "deb" }
    var isDylib: Bool { url.pathExtension.lowercased() == "dylib" }
    /// 音视频点开进播放器（同目录列表），长按菜单保留 QuickLook 预览。
    var isMedia: Bool { !isDirectory && TweakBoxMediaKind.isMedia(url) }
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
enum TweakBoxUniqueURL {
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

struct TweakBoxShareURLs: Identifiable {
    let id = UUID()
    let urls: [URL]
}

struct TweakBoxTransfer: Identifiable {
    let id = UUID()
    let items: [TweakBoxFileItem]
    let isMove: Bool
}

struct TweakBoxFileManagerView: View {
    let directory: URL
    var onPick: (([URL]) -> Void)?

    @State private var items: [TweakBoxFileItem] = []
    @State private var searchText = ""
    @State private var sort: Sort = .name
    @State private var selecting = false
    @State private var selection = Set<String>()
    @State private var share: TweakBoxShareURLs?
    @State private var previewURL: URL?
    @State private var editingItem: TweakBoxFileItem?
    @State private var hexItem: TweakBoxFileItem?
    @State private var machOItem: TweakBoxFileItem?
    @State private var plistItem: TweakBoxFileItem?
    @State private var mediaSelection: TweakBoxMediaSelection?
    @State private var message: String?
    @State private var taskState: TweakBoxTaskState?
    @State private var showNewFolder = false
    @State private var newFolderName = ""
    @State private var showNewFile = false
    @State private var newFileName = ""
    @State private var showImporter = false
    @AppStorage("TweakBoxShowHiddenFiles") private var showHidden = false
    @State private var renameItem: TweakBoxFileItem?
    @State private var renameText = ""
    @State private var deleteItems: [TweakBoxFileItem] = []
    @State private var transfer: TweakBoxTransfer?
    @State private var propertiesItem: TweakBoxFileItem?
    @State private var passwordItem: TweakBoxFileItem?
    @State private var passwordText = ""
    @State private var importer = TweakBoxCompilerController()
    @State private var isLoading = false
    @State private var visibleItems: [TweakBoxFileItem] = []
    @State private var displayLimit = 200
    @State private var loadGeneration = 0
    /// 文件名搜索索引：小写文件名 -> 条目 id 集合，搜索查索引不遍历磁盘；
    /// reload 时按新旧条目差异增量更新。
    @State private var searchIndex: [String: Set<String>] = [:]
    /// 自绘长按菜单目标与工具栏自绘菜单开关（不用系统 Menu/contextMenu 外观）。
    @State private var menuItem: TweakBoxFileItem?
    @State private var showCreateMenu = false
    @State private var showSelectionMenu = false

    enum Sort: String, CaseIterable {
        case name = "名称", date = "日期", size = "大小"
    }

    init(directory: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0],
         onPick: (([URL]) -> Void)? = nil) {
        self.directory = directory
        self.onPick = onPick
    }

    private var isPicking: Bool { onPick != nil }
    private var selectedItems: [TweakBoxFileItem] { items.filter { selection.contains($0.id) } }

    /// 分页显示：先 200 条，滚动到底部行出现时加载下一批。
    private var paged: [TweakBoxFileItem] { Array(visibleItems.prefix(displayLimit)) }

    /// 按当前搜索/排序重算可见列表；搜索走文件名索引。
    private func refreshVisible() {
        var list: [TweakBoxFileItem]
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
    private func updateIndex(from old: [TweakBoxFileItem], to new: [TweakBoxFileItem]) {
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

    private var loadingRow: some View {
        HStack(spacing: 10) {
            ProgressView().tint(TweakBoxTheme.accent)
            Text("正在加载…").foregroundStyle(TweakBoxTheme.secondaryText)
        }
        .frame(maxWidth: .infinity)
        .tweakBoxListRow(insets: nil)
    }

    var body: some View {
        List {
            if isLoading && items.isEmpty {
                loadingRow
            } else if visibleItems.isEmpty {
                TweakBoxEmptyState(icon: searchText.isEmpty ? "folder" : "magnifyingglass",
                                title: searchText.isEmpty ? "文件夹是空的" : "没有匹配的文件")
                    .tweakBoxListRow()
            }
            ForEach(paged) { item in
                row(item)
                    .tweakBoxListRow(insets: EdgeInsets(top: 5, leading: TweakBoxTheme.pageInset,
                                                         bottom: 5, trailing: TweakBoxTheme.pageInset))
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if !selecting {
                            Button(role: .destructive) { deleteItems = [item] } label: {
                                Label("删除", systemImage: "trash")
                            }
                            Button { share = TweakBoxShareURLs(urls: [item.url]) } label: {
                                Label("分享", systemImage: "square.and.arrow.up")
                            }.tint(TweakBoxTheme.accent)
                            Button { renameText = item.name; renameItem = item } label: {
                                Label("重命名", systemImage: "pencil")
                            }.tint(.orange)
                        }
                    }
                    .tweakBoxLongPress(enabled: !selecting) { menuItem = item }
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
        .tweakBoxGlassNavigationBar()
        .navigationTitle(isPicking ? "选择要导入的文件"
            : directory.lastPathComponent == "Documents" ? "文件" : directory.lastPathComponent)
        .navigationBarTitleDisplayMode(.large)
        .safeAreaInset(edge: .top) {
            TweakBoxGlassSearchBar(text: $searchText, prompt: "搜索文件")
                .padding(.horizontal, TweakBoxTheme.pageInset)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial)
        }
        .refreshable { reload() }
        .onAppear { reload() }
        .onChange(of: searchText) { _ in displayLimit = 200; refreshVisible() }
        .onChange(of: sort) { _ in displayLimit = 200; refreshVisible() }
        .toolbar { toolbar }
        .safeAreaInset(edge: .bottom) { if selecting { selectionBar } }
        .fullScreenCover(item: Binding(
            get: { previewURL.map { TweakBoxPreviewTarget(url: $0) } },
            set: { previewURL = $0?.url })) { target in
            TweakBoxGlassPreviewView(url: target.url) { previewURL = nil }
        }
        .tweakBoxTaskOverlay(taskState) { taskState = nil }
        .sheet(item: $share) { TweakBoxShareSheet(items: $0.urls) }
        .fullScreenCover(item: $transfer) { transfer in
            NavigationStack {
                TweakBoxFolderPickerView { destination in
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
        .fullScreenCover(item: $propertiesItem) { TweakBoxFilePropertiesView(item: $0).tweakBoxGlassFullScreen() }
        .fullScreenCover(item: $editingItem) { item in
            TweakBoxTextFileEditorView(item: item) { reload() }.tweakBoxGlassFullScreen()
        }
        .fullScreenCover(item: $hexItem) { item in
            TweakBoxHexEditorView(item: item) { reload() }.tweakBoxGlassFullScreen()
        }
        .fullScreenCover(item: $machOItem) { item in
            TweakBoxMachOEditorView(item: item) { reload() }.tweakBoxGlassFullScreen()
        }
        .fullScreenCover(item: $plistItem) { item in
            TweakBoxPlistEditorView(item: item) { reload() }.tweakBoxGlassFullScreen()
        }
        .fullScreenCover(item: $mediaSelection) { selection in
            TweakBoxMediaPlayerView(selection: selection).tweakBoxGlassFullScreen()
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
        .tweakBoxConfirmDialog(title: "删除所选 %@ 项？".tweakBoxFormat("\(deleteItems.count)"),
                            message: "删除后无法恢复。", confirmTitle: "删除", destructive: true,
                            isPresented: Binding(
                                get: { !deleteItems.isEmpty }, set: { if !$0 { deleteItems = [] } })) {
            delete(deleteItems)
        }
        .tweakBoxMessageDialog(title: "提示", message: $message)
        .tweakBoxTextDialog(title: "输入解压密码", placeholder: "密码", text: $passwordText,
                         confirmTitle: "解压", isPresented: Binding(
                            get: { passwordItem != nil },
                            set: { if !$0 { passwordItem = nil } }), secure: true) {
            if let item = passwordItem { unzip(item, password: passwordText) }
            passwordText = ""
        }
        .tweakBoxGlassMenu(isPresented: Binding(
            get: { menuItem != nil }, set: { if !$0 { menuItem = nil } }),
            title: menuItem?.name ?? "",
            subtitle: menuItem.map { subtitle($0) } ?? "",
            items: menuItem.map { menuItems($0) } ?? [])
        .tweakBoxGlassMenu(isPresented: $showCreateMenu, title: "新建", items: createMenuItems)
        .tweakBoxGlassMenu(isPresented: $showSelectionMenu, title: "所选文件",
                           subtitle: "%@ 项".tweakBoxFormat("\(selection.count)"),
                           items: selectionMenuItems)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if selecting {
            ToolbarItem(placement: .topBarLeading) {
                Button((selection.count == visibleItems.count && !visibleItems.isEmpty ? "取消全选" : "全选").tweakBoxLocalized) {
                    selection = selection.count == visibleItems.count ? [] : Set(visibleItems.map(\.id))
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("完成") { selecting = false; selection.removeAll() }
            }
        } else {
            ToolbarItem(placement: .topBarLeading) {
                Button { selecting = true } label: {
                    Text("选择")
                        .font(TweakBoxTheme.bodyFont.weight(.medium))
                        .padding(.horizontal, 14)
                        .frame(height: 36)
                        .tweakBoxGlassCard(radius: 18)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showCreateMenu = true } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 17, weight: .semibold))
                        .tweakBoxGlassBarButton()
                }
            }
        }
    }

    private var selectionBar: some View {
        HStack(spacing: 0) {
            Spacer()
            if isPicking {
                Spacer()
                Button("导入所选（%@）".tweakBoxFormat("\(selection.count)")) {
                    onPick?(selectedItems.map(\.url))
                }
                .font(TweakBoxTheme.bodyFont.weight(.semibold))
                .disabled(selection.isEmpty)
                Spacer()
            } else {
                barButton("square.and.arrow.up") {
                    share = TweakBoxShareURLs(urls: selectedItems.map(\.url))
                }
                Spacer()
                barButton("doc.on.doc") {
                    transfer = TweakBoxTransfer(items: selectedItems, isMove: false)
                }
                Spacer()
                barButton("arrow.up.forward.square") {
                    transfer = TweakBoxTransfer(items: selectedItems, isMove: true)
                }
                Spacer()
                barButton("trash", destructive: true) { deleteItems = selectedItems }
                Spacer()
                Button { showSelectionMenu = true } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 18))
                        .foregroundStyle(selection.isEmpty ? Color.secondary : TweakBoxTheme.accent)
                }
                .disabled(selection.isEmpty)
                Spacer()
            }
        }
        .tweakBoxSelectionBar()
    }

    private func barButton(_ icon: String, destructive: Bool = false,
                           action: @escaping () -> Void) -> some View {
        Button(role: destructive ? .destructive : nil, action: action) {
            Image(systemName: icon)
                .font(.system(size: 19))
                .foregroundStyle(selection.isEmpty ? Color.secondary
                    : destructive ? Color.red : TweakBoxTheme.accent)
        }
        .disabled(selection.isEmpty)
    }

    @ViewBuilder
    private func row(_ item: TweakBoxFileItem) -> some View {
        let style = iconStyle(item)
        let label = HStack(spacing: 12) {
            if selecting {
                if selection.contains(item.id) {
                    TweakBoxSelectionCheck()
                } else {
                    Circle().strokeBorder(Color.secondary, lineWidth: 1.5)
                        .frame(width: 26, height: 26)
                }
            }
            TweakBoxGlassFileIcon(icon: style.icon, color: style.color)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).font(TweakBoxTheme.bodyFont.weight(.medium)).lineLimit(1)
                Text(subtitle(item)).font(TweakBoxTheme.secondaryFont).foregroundStyle(TweakBoxTheme.secondaryText)
            }
            Spacer()
            if item.isDirectory && !selecting {
                TweakBoxChevron()
            }
        }
        .tweakBoxGlassRow(selected: selecting && selection.contains(item.id))
        if item.isDirectory && !selecting {
            NavigationLink { TweakBoxFileManagerView(directory: item.url, onPick: onPick) } label: { label }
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

    /// 自绘长按菜单项：覆盖原长按全部操作，功能不变。
    private func menuItems(_ item: TweakBoxFileItem) -> [TweakBoxGlassMenuItem] {
        if isPicking {
            return [TweakBoxGlassMenuItem("导入为项目", icon: "folder.badge.plus") {
                onPick?([item.url])
            }]
        }
        var items: [TweakBoxGlassMenuItem] = []
        if item.isPlist {
            items.append(TweakBoxGlassMenuItem("属性编辑", icon: "slider.horizontal.3") { plistItem = item })
            if item.size <= 2 * 1024 * 1024 {
                items.append(TweakBoxGlassMenuItem("文本编辑", icon: "doc.text") { editingItem = item })
            }
        } else if item.isTextFile {
            items.append(TweakBoxGlassMenuItem("编辑", icon: "pencil") { editingItem = item })
        }
        if item.isMedia {
            items.append(TweakBoxGlassMenuItem("播放", icon: "play.fill") { openPlayer(item) })
        }
        if !item.isDirectory {
            items.append(TweakBoxGlassMenuItem("预览", icon: "eye") { previewURL = item.url })
            items.append(TweakBoxGlassMenuItem("Hex 查看", icon: "number") { hexItem = item })
            if item.isDylib {
                items.append(TweakBoxGlassMenuItem("Mach-O 依赖", icon: "link") { machOItem = item })
            }
        }
        items.append(TweakBoxGlassMenuItem("分享导出", icon: "square.and.arrow.up",
                                           separatorBefore: !items.isEmpty) {
            share = TweakBoxShareURLs(urls: [item.url])
        })
        items.append(TweakBoxGlassMenuItem("重命名", icon: "pencil") {
            renameText = item.name; renameItem = item
        })
        items.append(TweakBoxGlassMenuItem("复制副本", icon: "plus.square.on.square") { duplicate(item) })
        items.append(TweakBoxGlassMenuItem("复制到…", icon: "doc.on.doc") {
            transfer = TweakBoxTransfer(items: [item], isMove: false)
        })
        items.append(TweakBoxGlassMenuItem("移动到…", icon: "folder") {
            transfer = TweakBoxTransfer(items: [item], isMove: true)
        })
        items.append(TweakBoxGlassMenuItem("压缩为 zip", icon: "archivebox") { zip([item]) })
        if item.isArchive {
            items.append(TweakBoxGlassMenuItem("解压", icon: "archivebox.fill") { unzip(item) })
        }
        if item.canImportProject || item.isDirectory {
            items.append(TweakBoxGlassMenuItem("导入为项目", icon: "folder.badge.plus") {
                importAsProject(item)
            })
        }
        items.append(TweakBoxGlassMenuItem("属性", icon: "info.circle") { propertiesItem = item })
        items.append(TweakBoxGlassMenuItem("删除", icon: "trash", destructive: true,
                                           separatorBefore: true) { deleteItems = [item] })
        return items
    }

    /// 工具栏 + 自绘菜单：新建、排序（选中对勾）、显示隐藏文件。
    private var createMenuItems: [TweakBoxGlassMenuItem] {
        var items: [TweakBoxGlassMenuItem] = [
            TweakBoxGlassMenuItem("文件夹", icon: "folder.badge.plus") {
                newFolderName = ""; showNewFolder = true
            },
            TweakBoxGlassMenuItem("空文件", icon: "doc.badge.plus") {
                newFileName = ""; showNewFile = true
            },
            TweakBoxGlassMenuItem("导入文件", icon: "square.and.arrow.down") { showImporter = true },
        ]
        for (index, option) in Sort.allCases.enumerated() {
            items.append(TweakBoxGlassMenuItem(
                "排序".tweakBoxLocalized + " · " + option.rawValue.tweakBoxLocalized, icon: "arrow.up.arrow.down",
                selected: sort == option, separatorBefore: index == 0) { sort = option })
        }
        items.append(TweakBoxGlassMenuItem(
            showHidden ? "隐藏隐藏文件" : "显示隐藏文件",
            icon: showHidden ? "eye.slash" : "eye", separatorBefore: true) {
            showHidden.toggle(); reload()
        })
        return items
    }

    /// 多选底栏自绘菜单：压缩、导入为项目。
    private var selectionMenuItems: [TweakBoxGlassMenuItem] {
        [
            TweakBoxGlassMenuItem("压缩为 zip", icon: "archivebox") { zip(selectedItems) },
            TweakBoxGlassMenuItem("导入为项目", icon: "folder.badge.plus") {
                for item in selectedItems where item.canImportProject || item.isDirectory {
                    importAsProject(item)
                }
            },
        ]
    }

    /// 图标与分色：文件夹深绿、包橙黄、文本蓝、源码紫、图片粉、音视频红、其他灰。
    private func iconStyle(_ item: TweakBoxFileItem) -> (icon: String, color: Color) {
        if item.isDirectory { return ("folder.fill", TweakBoxTheme.accent) }
        let package = Color(red: 0.85, green: 0.58, blue: 0.10)
        let text = Color(red: 0.20, green: 0.45, blue: 0.85)
        let source = Color(red: 0.52, green: 0.32, blue: 0.85)
        let image = Color(red: 0.88, green: 0.35, blue: 0.55)
        let media = Color(red: 0.85, green: 0.30, blue: 0.35)
        let other = Color(red: 0.45, green: 0.45, blue: 0.48)
        switch item.url.pathExtension.lowercased() {
        case "deb", "ipa", "dylib": return ("shippingbox.fill", package)
        case "zip", "tar", "gz", "tgz", "bz2", "tbz", "tbz2", "xz", "txz", "7z", "rar",
             "cab", "cpio", "pkg", "jar": return ("archivebox.fill", package)
        case "png", "jpg", "jpeg", "gif", "heic", "heif", "webp", "bmp", "tiff", "tif",
             "svg": return ("photo.fill", image)
        case "pdf": return ("doc.richtext.fill", other)
        case "mp3", "wav", "m4a", "aac", "flac", "aiff", "aif", "caf":
            return ("music.note", media)
        case "mp4", "mov", "m4v": return ("film.fill", media)
        case "m", "mm", "h", "swift", "xm", "x", "c", "cpp", "cc", "hpp":
            return ("chevron.left.forwardslash.chevron.right", source)
        case "plist": return ("slider.horizontal.3", text)
        case "txt", "md", "log", "srt": return ("doc.text.fill", text)
        case "json", "xml", "xcstrings", "entitlements": return ("slider.horizontal.3", text)
        case "doc", "docx", "pages", "rtf": return ("doc.richtext.fill", text)
        case "xls", "xlsx", "numbers", "csv", "tsv": return ("tablecells.fill", Color(red: 0.15, green: 0.60, blue: 0.35))
        case "ppt", "pptx", "key": return ("rectangle.on.rectangle.angled.fill", Color(red: 0.90, green: 0.45, blue: 0.15))
        case "epub": return ("book.fill", text)
        case "ttf", "otf", "woff", "woff2": return ("textformat", other)
        case "cer", "crt", "p12", "pem", "key", "mobileprovision": return ("lock.fill", other)
        case "dmg", "xcarchive": return ("archivebox.fill", package)
        case "app", "framework", "bundle": return ("shippingbox.fill", package)
        default: return ("doc.fill", other)
        }
    }

    private func subtitle(_ item: TweakBoxFileItem) -> String {
        guard item.detailsLoaded else {
            return item.isDirectory ? "文件夹".tweakBoxLocalized : "计算中…".tweakBoxLocalized
        }
        let date = item.modified.formatted(date: .numeric, time: .shortened)
        if item.isDirectory { return "%@ · 文件夹".tweakBoxFormat(date) }
        return "\(date) · \(ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))"
    }

    /// 打开播放器：同目录全部音视频按名称排序成播放列表。
    private func openPlayer(_ item: TweakBoxFileItem) {
        let media = items.filter(\.isMedia).sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        let urls = media.isEmpty ? [item.url] : media.map(\.url)
        let start = media.firstIndex { $0.id == item.id } ?? 0
        mediaSelection = TweakBoxMediaSelection(urls: urls, startIndex: start)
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
        TweakBoxUniqueURL.make(in: folder, name: name)
    }

    private func createFolder() {
        let name = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains("/") else { return }
        do {
            try FileManager.default.createDirectory(
                at: uniqueURL(in: directory, name: name), withIntermediateDirectories: false)
            reload()
        } catch { message = "创建失败：%@".tweakBoxFormat(error.localizedDescription) }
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
        if failures > 0 { message = "%@ 个文件导入失败".tweakBoxFormat(failures) }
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
        } catch { message = "重命名失败：%@".tweakBoxFormat(error.localizedDescription) }
    }

    private func duplicate(_ item: TweakBoxFileItem) {
        let base = item.url.deletingPathExtension().lastPathComponent
        let ext = item.url.pathExtension
        let name = ext.isEmpty ? "%@ 副本".tweakBoxFormat(base) : "%@ 副本.%@".tweakBoxFormat(base, ext)
        do {
            try FileManager.default.copyItem(at: item.url, to: uniqueURL(in: directory, name: name))
            reload()
        } catch { message = "复制失败：%@".tweakBoxFormat(error.localizedDescription) }
    }

    private func performTransfer(_ transfer: TweakBoxTransfer, to destination: URL) {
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
        if failures > 0 { message = "%@ 项%@失败".tweakBoxFormat("\(failures)", (transfer.isMove ? "移动" : "复制").tweakBoxLocalized) }
    }

    private func delete(_ targets: [TweakBoxFileItem]) {
        for item in targets { try? FileManager.default.removeItem(at: item.url) }
        deleteItems = []
        selecting = false
        selection.removeAll()
        reload()
    }

    private func zip(_ targets: [TweakBoxFileItem]) {
        let name = targets.count == 1
            ? targets[0].url.deletingPathExtension().lastPathComponent + ".zip"
            : "归档.zip"
        let destination = uniqueURL(in: directory, name: name)
        taskState = TweakBoxTaskState(title: "正在压缩…", detail: name)
        let token = TweakBoxTaskBegin("压缩")
        DispatchQueue.global(qos: .userInitiated).async {
            let ok = TweakBoxFileZip.makeZip(urls: targets.map(\.url), to: destination)
            DispatchQueue.main.async {
                selecting = false
                selection.removeAll()
                let text = ok ? "已压缩为 %@".tweakBoxFormat(destination.lastPathComponent) : "压缩失败".tweakBoxLocalized
                finishTask(token: token, ok: ok,
                           title: ok ? "压缩完成" : "压缩失败", text: text)
            }
        }
    }

    private func unzip(_ item: TweakBoxFileItem, password: String? = nil) {
        let destination = uniqueURL(in: directory,
            name: item.url.deletingPathExtension().lastPathComponent)
        taskState = TweakBoxTaskState(title: "正在解压…", detail: item.name)
        let token = TweakBoxTaskBegin("解压")
        DispatchQueue.global(qos: .userInitiated).async {
            var error: NSError?
            let ok = item.isDeb
                ? TweakBoxExtractDebPackage(item.url, destination, nil, nil, &error)
                : TweakBoxExtractArchive(item.url, destination, password, nil, nil, &error)
            DispatchQueue.main.async {
                if !ok, !item.isDeb, let error,
                   error.domain == "com.tweakbox.archive", error.code == 2 {
                    taskState = nil
                    passwordText = ""
                    passwordItem = item
                    reload()
                    return
                }
                let text = ok ? "已解压到 %@".tweakBoxFormat(destination.lastPathComponent)
                              : "解压失败：%@".tweakBoxFormat(error?.localizedDescription ?? "未知错误".tweakBoxLocalized)
                finishTask(token: token, ok: ok,
                           title: ok ? "解压完成" : "解压失败", text: text)
            }
        }
    }

    /// 长任务收尾：更新 HUD、发通知、刷新列表，成功提示短暂停留后自动消失。
    private func finishTask(token: Any, ok: Bool, title: String, text: String) {
        taskState = TweakBoxTaskState(title: title, detail: text, result: ok)
        TweakBoxTaskEnd(token, ok, text)
        reload()
        if ok { dismissTaskSoon() }
    }

    /// 成功提示短暂停留后自动消失，失败保留等点按确认。
    private func dismissTaskSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            if taskState?.result == true { taskState = nil }
        }
    }

    private func importAsProject(_ item: TweakBoxFileItem) {
        if item.isArchive { importer.importArchiveURL(item.url) }
        else { importer.import([item.url]) }
        message = "已提交导入，在项目 Tab 查看"
    }
}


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
    @State private var share: TweakBoxShareURLs?
    var body: some View {
        VStack(spacing: 0) {
            TweakBoxGlassChromeBar(title: url.lastPathComponent, onClose: onClose,
                                   trailingIcon: "square.and.arrow.up") {
                share = TweakBoxShareURLs(urls: [url])
            }
            TweakBoxQuickLookContent(url: url)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.45), lineWidth: 0.8))
                .padding(TweakBoxTheme.pageInset)
        }
        .background(TweakBoxGlassBackground())
        .sheet(item: $share) { TweakBoxShareSheet(items: $0.urls) }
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
                HStack(spacing: TweakBoxTheme.rowSpacing) {
                    TweakBoxGlassFileIcon(path: "", isDirectory: true)
                    Text("选择此文件夹").font(TweakBoxTheme.titleFont)
                        .foregroundStyle(TweakBoxTheme.primaryText)
                    Spacer()
                    TweakBoxSelectionCheck()
                }
                .tweakBoxGlassRow(selected: true)
            }
            .buttonStyle(.plain)
            .tweakBoxListRow(insets: EdgeInsets(top: 5, leading: TweakBoxTheme.pageInset, bottom: 5, trailing: TweakBoxTheme.pageInset))
            ForEach(folders, id: \.path) { folder in
                NavigationLink {
                    TweakBoxFolderPickerView(directory: folder, onSelect: onSelect)
                } label: {
                    HStack(spacing: TweakBoxTheme.rowSpacing) {
                        TweakBoxGlassFileIcon(path: "", isDirectory: true)
                        Text(folder.lastPathComponent).font(TweakBoxTheme.titleFont)
                            .foregroundStyle(TweakBoxTheme.primaryText)
                        Spacer()
                        TweakBoxChevron()
                    }
                    .tweakBoxGlassRow()
                }
                .tweakBoxListRow(insets: EdgeInsets(top: 5, leading: TweakBoxTheme.pageInset, bottom: 5, trailing: TweakBoxTheme.pageInset))
            }
        }
        .scrollContentBackground(.hidden)
        .background(TweakBoxGlassBackground())
        .tweakBoxGlassNavigationBar()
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

struct TweakBoxFilePropertiesView: View {
    @Environment(\.dismiss) private var dismiss
    let item: TweakBoxFileItem
    @State private var folderSize: Int64?
    @State private var fileCount: Int?

    var body: some View {
        NavigationStack {
            Form {
                LabeledContent("名称".tweakBoxLocalized, value: item.name).tweakBoxGlassListRow()
                LabeledContent("类型".tweakBoxLocalized, value: item.isDirectory ? "文件夹".tweakBoxLocalized
                    : (UTType(filenameExtension: item.url.pathExtension)?.localizedDescription ?? "文件".tweakBoxLocalized))
                    .tweakBoxGlassListRow()
                if item.isDirectory {
                    LabeledContent("大小".tweakBoxLocalized, value: folderSize.map {
                        ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)
                    } ?? "计算中…".tweakBoxLocalized).tweakBoxGlassListRow()
                    LabeledContent("包含".tweakBoxLocalized, value: fileCount.map { "%@ 个文件".tweakBoxFormat("\($0)") } ?? "计算中…".tweakBoxLocalized).tweakBoxGlassListRow()
                } else {
                    LabeledContent("大小".tweakBoxLocalized,
                        value: ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file)).tweakBoxGlassListRow()
                }
                LabeledContent("修改日期".tweakBoxLocalized,
                    value: item.modified.formatted(date: .long, time: .shortened)).tweakBoxGlassListRow()
                VStack(alignment: .leading, spacing: 4) {
                    Text("路径").foregroundStyle(TweakBoxTheme.secondaryText)
                    Text(item.url.path).font(TweakBoxTheme.captionFont).textSelection(.enabled)
                }
                .tweakBoxGlassListRow()
            }
            .scrollContentBackground(.hidden)
            .background(TweakBoxGlassBackground())
            .tweakBoxGlassNavigationBar()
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

// MARK: - 原生 zip 压缩

enum TweakBoxFileZip {
    /// 把一个或多个文件/文件夹压成 zip 写到 destination，成功返回 true。
    static func makeZip(urls: [URL], to destination: URL) -> Bool {
        let fm = FileManager.default
        var source = urls.first
        var staging: URL?
        if urls.count > 1 {
            let folder = fm.temporaryDirectory
                .appendingPathComponent("TweakBoxZip-\(UUID().uuidString)")
            do {
                try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                for url in urls {
                    try fm.copyItem(at: url, to: TweakBoxUniqueURL.make(in: folder, name: url.lastPathComponent))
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

struct TweakBoxShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

/// 其他 App 分享/打开进来的文件落到 Documents，同名自动改名。
enum TweakBoxIncomingFile {
    static func receive(_ url: URL) {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let destination = TweakBoxUniqueURL.make(in: documents, name: url.lastPathComponent)
        try? FileManager.default.copyItem(at: url, to: destination)
    }
}
