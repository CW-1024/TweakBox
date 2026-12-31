// TweakBox 文件管理：浏览沙盒 Documents，一般文件管理器操作；
// 也可作选择模式（onPick 非空）供项目导入从文件 Tab 选文件。
import SwiftUI
import QuickLook
import UniformTypeIdentifiers
import Security
import CryptoKit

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
    ]
    /// 可解压的压缩包（libarchive 实际支持的格式；ipa/tipa/pkg/jar 本质 zip/xar）。
    static let archiveExtensions = projectArchiveExtensions
        .union(["cab", "cpio", "deb", "ipa", "tipa", "pkg", "jar"])
    var isArchive: Bool { Self.archiveExtensions.contains(url.pathExtension.lowercased()) }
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
    /// 文本编辑大小口径：详情未补齐时先放行，编辑器加载时再按
    /// 实际大小拦截，避免刚进目录长按源码没有「编辑」。
    var canTextEdit: Bool {
        !isDirectory && (!detailsLoaded || size <= 10 * 1024 * 1024)
    }
    /// 音视频点开进播放器（同目录列表），长按菜单保留 QuickLook 预览。
    var isMedia: Bool { !isDirectory && TweakBoxMediaKind.isMedia(url) }
    /// plist 点开走属性编辑，长按菜单保留文本编辑二选一。
    var isPlist: Bool { !isDirectory && url.pathExtension.lowercased() == "plist" }
    /// 可文本编辑：常见代码/文本/配置扩展名，或无扩展名的 Makefile/control，
    /// 且大小在 10 MB 内（超大文件走 QuickLook 预览防卡顿）。
    var isTextFile: Bool {
        guard canTextEdit else { return false }
        let ext = url.pathExtension.lowercased()
        if ext.isEmpty {
            return Self.textFileNames.contains(name.lowercased()) || name.hasPrefix(".")
        }
        return Self.textFileExtensions.contains(ext)
    }
    static let textFileNames: Set<String> = [
        "makefile", "control", "license", "readme", "changelog",
        "dockerfile", "gemfile", "podfile", "cartfile", "cmakelists",
    ]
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
        "xcprivacy",
    ]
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

/// 分享内容包装，供 sheet(item:) 驱动。
struct TweakBoxShareItems: Identifiable {
    let id = UUID()
    let items: [URL]
}

struct TweakBoxTransfer: Identifiable {
    let id = UUID()
    let items: [TweakBoxFileItem]
    let isMove: Bool
}

struct TweakBoxFileManagerView: View {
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
    @State private var share: TweakBoxShareItems?
    @State private var previewURL: URL?
    @State private var editingItem: TweakBoxFileItem?
    @State private var hexItem: TweakBoxFileItem?
    @State private var machOItem: TweakBoxFileItem?
    @State private var plistItem: TweakBoxFileItem?
    @State private var classDumpItem: TweakBoxFileItem?
    @State private var certificateTarget: TweakBoxCertificateTarget?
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
    /// 自绘长按菜单目标与工具栏自绘菜单开关（不用系统 Menu/contextMenu 外观）。
    @State private var menuItem: TweakBoxFileItem?
    @State private var showCreateMenu = false
    @State private var showSelectionMenu = false
    /// 多选导入为项目时待确认的第一个可导入项与其余数量（一次只导入一个）。
    @State private var pendingImport: TweakBoxFileItem?
    @State private var pendingImportSkipped = 0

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
                    .tweakBoxListRow(vertical: 5)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        if !selecting && !isPicking {
                            Button(role: .destructive) { deleteItems = [item] } label: {
                                Label("删除", systemImage: "trash")
                            }
                            Button { shareURLs([item.url]) } label: {
                                Label("分享", systemImage: "square.and.arrow.up")
                            }.tint(TweakBoxTheme.accent)
                            Button { renameText = item.name; renameItem = item } label: {
                                Label("重命名", systemImage: "pencil")
                            }.tint(Color(.darkGray))
                        }
                    }
                    .tweakBoxLongPress(enabled: !selecting && (!isPicking || item.canImportProject)) { menuItem = item }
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
        }
        .refreshable { reload() }
        .onAppear { reload() }
        .onReceive(NotificationCenter.default.publisher(for: .tweakBoxIncomingFile)) { _ in
            reload()
        }
        .onChange(of: searchText) { _ in displayLimit = 200; refreshVisible() }
        .onChange(of: sort) { _ in displayLimit = 200; refreshVisible() }
        .onChange(of: showHidden) { _ in reload() }
        .toolbar { toolbar }
        .safeAreaInset(edge: .bottom) { if selecting { selectionBar } }
        .fullScreenCover(item: Binding(
            get: { previewURL.map { TweakBoxPreviewTarget(url: $0) } },
            set: { previewURL = $0?.url })) { target in
            TweakBoxGlassPreviewView(url: target.url) { previewURL = nil }
        }
        .tweakBoxTaskOverlay(taskState) { taskState = nil }
        .sheet(item: $share) { TweakBoxShareSheet(items: $0.items) }
        .fullScreenCover(item: $transfer) { transfer in
            NavigationStack {
                TweakBoxFolderPickerView { destination in
                    performTransfer(transfer, to: destination)
                    self.transfer = nil
                }
                .tweakBoxGlassNavigationBar()
                .navigationTitle(transfer.isMove ? "移动到" : "复制到")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { self.transfer = nil }.tweakBoxGlassBarTextButton()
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
        .fullScreenCover(item: $classDumpItem) { item in
            NavigationStack { TweakBoxClassDumpHostView(url: item.url).tweakBoxGlassNavigationBar() }
                .tweakBoxGlassFullScreen()
        }
        .fullScreenCover(item: $certificateTarget) { target in
            TweakBoxPlistEditorView(item: target.item, readOnly: true,
                                    initialObject: target.object)
                .tweakBoxGlassFullScreen()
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
        .tweakBoxConfirmDialog(title: "一次只能导入一个项目",
                            message: "已选 %@ 个可导入项，将只导入第一个“%@”，其余请逐个导入。"
                                .tweakBoxFormat("\(pendingImportSkipped + 1)", pendingImport?.name ?? ""),
                            confirmTitle: "导入第一个",
                            isPresented: Binding(
                                get: { pendingImport != nil },
                                set: { if !$0 { pendingImport = nil } })) {
            if let item = pendingImport { importAsProject(item) }
            pendingImport = nil
        }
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
                .tweakBoxGlassBarTextButton()
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("完成") { selecting = false; selection.removeAll() }.tweakBoxGlassBarTextButton(prominent: true)
            }
        } else {
            ToolbarItem(placement: .topBarLeading) {
                Button { selecting = true } label: {
                    Text("选择")
                        .tweakBoxGlassBarTextButton()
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
                    if selectedItems.contains(where: {
                        ($0.isArchive && !$0.canImportProject) || $0.isBundleDirectory
                    }) {
                        message = "所选包含不能导入为项目的文件，请取消选择后重试"
                    } else {
                        onPick?(selectedItems.map(\.url))
                    }
                }
                .tweakBoxGlassBarTextButton(prominent: true)
                .disabled(selection.isEmpty)
                Spacer()
            } else {
                barButton("square.and.arrow.up") {
                    shareURLs(selectedItems.map(\.url))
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
        let label = HStack(spacing: TweakBoxTheme.rowSpacing) {
            if selecting {
                if selection.contains(item.id) {
                    TweakBoxSelectionCheck()
                } else {
                    Circle().strokeBorder(Color.secondary, lineWidth: 1.5)
                        .frame(width: 24, height: 24)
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
        // 目录也走点按统一处理：长按菜单刚弹出时抑制随后的点按误触，
        // 避免松手同时导航进文件夹。
        label.onTapGesture {
            guard menuItem == nil, !TweakBoxLongPressSuppressor.consume() else { return }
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
                openCertificate(item)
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

    /// 自绘长按菜单项：按文件类型给专属操作，通用操作在后。
    private func menuItems(_ item: TweakBoxFileItem) -> [TweakBoxGlassMenuItem] {
        if isPicking {
            // 选择模式只给与多选导入一致的入口：可导入项才显示，
            // 其余文件长按不误导（点按仍可多选源码文件）。
            guard item.canImportProject else { return [] }
            return [TweakBoxGlassMenuItem("导入为项目", icon: "folder.badge.plus") {
                onPick?([item.url])
            }]
        }
        var items: [TweakBoxGlassMenuItem] = []
        if item.isPlist {
            items.append(TweakBoxGlassMenuItem("属性编辑", icon: "slider.horizontal.3") { plistItem = item })
            if item.canTextEdit {
                items.append(TweakBoxGlassMenuItem("文本编辑", icon: "doc.text") { editingItem = item })
            }
        } else if item.isCertificate {
            items.append(TweakBoxGlassMenuItem("属性查看", icon: "lock.shield") { openCertificate(item) })
        } else if item.isTextFile {
            items.append(TweakBoxGlassMenuItem("编辑", icon: "doc.text") { editingItem = item })
        }
        if item.isMedia {
            items.append(TweakBoxGlassMenuItem("播放", icon: "play.fill") { openPlayer(item) })
        }
        if item.canExportHeaders {
            items.append(TweakBoxGlassMenuItem("导出头文件", icon: "doc.text.magnifyingglass") {
                classDumpItem = item
            })
        }
        if !item.isDirectory {
            // 安装包/压缩包 QuickLook 基本空白，不给预览；其余保留。
            if !item.isArchive && !item.isCertificate {
                items.append(TweakBoxGlassMenuItem("预览", icon: "eye") { previewURL = item.url })
            }
            items.append(TweakBoxGlassMenuItem("Hex 查看", icon: "number") { hexItem = item })
            if item.isMachO {
                items.append(TweakBoxGlassMenuItem("Mach-O 依赖", icon: "link") { machOItem = item })
            }
        }
        items.append(TweakBoxGlassMenuItem("分享导出", icon: "square.and.arrow.up",
                                           separatorBefore: !items.isEmpty) {
            shareURLs([item.url])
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
        // 已是压缩包/安装包再压 zip 无意义，不给。
        if !item.isArchive {
            items.append(TweakBoxGlassMenuItem("压缩为 zip", icon: "archivebox") { zip([item]) })
        }
        if item.isArchive {
            items.append(TweakBoxGlassMenuItem("解压", icon: "archivebox.fill") { unzip(item) })
        }
        if item.canImportProject {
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

    /// 多选底栏自绘菜单：压缩；有可导入项时才给导入为项目。
    private var selectionMenuItems: [TweakBoxGlassMenuItem] {
        var items = [TweakBoxGlassMenuItem("压缩为 zip", icon: "archivebox") { zip(selectedItems) }]
        if selectedItems.contains(where: \.canImportProject) {
            items.append(TweakBoxGlassMenuItem("导入为项目", icon: "folder.badge.plus") {
                importSelectedAsProjects()
            })
        }
        return items
    }

    /// 图标单色：文件夹与文本黑/深灰，包深灰，图片音视频灰，其他次级灰。
    private func iconStyle(_ item: TweakBoxFileItem) -> (icon: String, color: Color) {
        if item.isBundleDirectory { return ("shippingbox.fill", Color(.darkGray)) }
        if item.isDirectory { return ("folder.fill", TweakBoxTheme.iconColor) }
        let package = Color(.darkGray)
        let text = Color(.label)
        let source = Color(.label)
        let image = Color(.gray)
        let media = Color(.gray)
        let other = Color(.secondaryLabel)
        switch item.url.pathExtension.lowercased() {
        case "deb", "ipa", "tipa", "dylib": return ("shippingbox.fill", package)
        case "zip", "tar", "gz", "tgz", "bz2", "tbz", "tbz2", "xz", "txz", "7z", "rar",
             "cab", "cpio", "pkg", "jar": return ("archivebox.fill", package)
        case "png", "jpg", "jpeg", "gif", "heic", "heif", "webp", "bmp", "tiff", "tif",
             "svg": return ("photo.fill", image)
        case "pdf": return ("doc.richtext.fill", other)
        case "mp3", "wav", "m4a", "aac", "flac", "aiff", "aif", "caf":
            return ("music.note", media)
        case "mp4", "mov", "m4v": return ("film.fill", media)
        case "m", "mm", "h", "swift", "xm", "x", "c", "cpp", "cc", "hpp",
             "tbd", "swiftinterface", "mk", "hxx", "hh":
            return ("chevron.left.forwardslash.chevron.right", source)
        case "plist": return ("slider.horizontal.3", text)
        case "txt", "md", "log", "srt": return ("doc.text.fill", text)
        case "json", "xml", "xcstrings", "entitlements": return ("slider.horizontal.3", text)
        case "doc", "docx", "pages", "rtf": return ("doc.richtext.fill", text)
        case "xls", "xlsx", "numbers", "csv", "tsv": return ("tablecells.fill", Color(.label))
        case "ppt", "pptx", "key": return ("rectangle.on.rectangle.angled.fill", Color(.label))
        case "epub": return ("book.fill", text)
        case "ttf", "otf", "woff", "woff2": return ("textformat", other)
        case "cer", "crt", "p12", "pem", "key", "mobileprovision": return ("lock.fill", other)
        case "dmg", "xcarchive": return ("archivebox.fill", package)
        case "app", "framework", "appex", "bundle": return ("shippingbox.fill", package)
        default: return ("doc.fill", other)
        }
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
        return "\(date) · \(ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))"
    }

    /// 读文件头魔数判定 Mach-O（无扩展名主程序、dylib、.o 等）；
    /// 已知文本/媒体/压缩包扩展名不读，省大目录开销。
    private static func isMachOFile(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        guard ["", "dylib", "o", "a", "so"].contains(ext),
              let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let magic = [UInt8](handle.readData(ofLength: 4))
        return magic == [0xCF, 0xFA, 0xED, 0xFE] || magic == [0xCE, 0xFA, 0xED, 0xFE]
            || magic == [0xFE, 0xED, 0xFA, 0xCF] || magic == [0xFE, 0xED, 0xFA, 0xCE]
            || magic == [0xCA, 0xFE, 0xBA, 0xBE] || magic == [0xCA, 0xFE, 0xBA, 0xBF]
    }

    /// 打开证书/描述文件只读属性：后台解析，失败给提示不假装成功。
    private func openCertificate(_ item: TweakBoxFileItem) {
        DispatchQueue.global(qos: .userInitiated).async {
            let object = TweakBoxCertificateInfo.parse(url: item.url)
            DispatchQueue.main.async {
                if let object {
                    certificateTarget = TweakBoxCertificateTarget(item: item, object: object)
                } else {
                    message = "无法解析证书或描述文件"
                }
            }
        }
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
                                     modified: .distantPast,
                                     isMachO: !isDir && Self.isMachOFile(url),
                                     detailsLoaded: false)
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
    private func loadDetails(generation: Int, showHidden: Bool) {
        let entries = items.map { ($0.url, $0.isDirectory) }
        DispatchQueue.global(qos: .utility).async {
            var details: [String: (Int64, Date, Int?)] = [:]
            for (url, isDirectory) in entries {
                let values = try? url.resourceValues(
                    forKeys: [.fileSizeKey, .contentModificationDateKey])
                var count: Int?
                if isDirectory {
                    let names = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
                    count = showHidden ? names.count
                        : names.filter { !$0.hasPrefix(".") }.count
                }
                details[url.path] = (Int64(values?.fileSize ?? 0),
                                     values?.contentModificationDate ?? .distantPast,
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
            let fm = FileManager.default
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
                try fm.moveItem(at: item.url, to: uniqueURL(in: directory, name: name))
            }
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
        var skipped = 0
        let destinationPath = destination.standardizedFileURL.path
        let selectedDirectories = transfer.items.filter(\.isDirectory)
            .map { $0.url.standardizedFileURL.path }
        for item in transfer.items {
            let itemPath = item.url.standardizedFileURL.path
            // 父文件夹已在所选中时，子项随父项一起走，不重复处理。
            if selectedDirectories.contains(where: {
                $0 != itemPath && itemPath.hasPrefix($0 + "/")
            }) { continue }
            // 不能把文件夹移动/复制进它自己或其子目录里面。
            if item.isDirectory
                && (destinationPath == itemPath
                    || destinationPath.hasPrefix(itemPath + "/")) {
                failures += 1
                continue
            }
            // 已在目标文件夹中：无操作，不生成带后缀的副本。
            if item.url.deletingLastPathComponent().standardizedFileURL.path
                == destinationPath {
                skipped += 1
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
        if failures > 0 {
            message = "%@ 项%@失败".tweakBoxFormat("\(failures)", (transfer.isMove ? "移动" : "复制").tweakBoxLocalized)
        } else if skipped > 0, skipped == transfer.items.count {
            message = "已在目标文件夹中，无需%@".tweakBoxFormat(
                (transfer.isMove ? "移动" : "复制").tweakBoxLocalized)
        }
    }

    private func delete(_ targets: [TweakBoxFileItem]) {
        var failures = 0
        for item in targets {
            do { try FileManager.default.removeItem(at: item.url) }
            catch { failures += 1 }
        }
        deleteItems = []
        selecting = false
        selection.removeAll()
        reload()
        if failures > 0 {
            message = "%@ 项删除失败".tweakBoxFormat("\(failures)")
        }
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
                    // 转入等密码分支也要结束后台令牌，否则保活与
                    // 活跃任务计数一直挂着。
                    TweakBoxTaskEnd(token, false, "需要输入解压密码".tweakBoxLocalized)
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

    /// 单个导入：结果由导入器自己的 HUD/提示呈现，这里不预先报成功，
    /// 避免导入实际失败时先给假成功提示。
    private func importAsProject(_ item: TweakBoxFileItem) {
        if item.isArchive { importer.importArchiveURL(item.url) }
        else { importer.import([item.url]) }
    }

    /// 多选导入为项目：导入器同一时间只处理一个，
    /// 多个时明确限制为只导入第一个，其余提示逐个导入，
    /// 不并发提交后被静默丢弃还报成功。
    private func importSelectedAsProjects() {
        let eligible = selectedItems.filter(\.canImportProject)
        guard let first = eligible.first else {
            message = "所选没有可导入为项目的压缩包或文件夹"
            return
        }
        selecting = false
        selection.removeAll()
        if eligible.count == 1 {
            importAsProject(first)
        } else {
            pendingImportSkipped = eligible.count - 1
            pendingImport = first
        }
    }

    /// 分享：含文件夹时先压成 zip 再分享，文件夹本身直接分享
    /// 多数目标接不住；纯文件直接分享。
    private func shareURLs(_ urls: [URL]) {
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
        DispatchQueue.global(qos: .userInitiated).async {
            try? FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            let ok = TweakBoxFileZip.makeZip(urls: urls, to: destination)
            DispatchQueue.main.async {
                if ok {
                    taskState = nil
                    TweakBoxTaskEnd(token, true, nil)
                    share = TweakBoxShareItems(items: [destination])
                } else {
                    finishTask(token: token, ok: false,
                               title: "压缩失败", text: "压缩失败".tweakBoxLocalized)
                }
            }
        }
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
    @State private var share: TweakBoxShareItems?
    var body: some View {
        VStack(spacing: 0) {
            TweakBoxGlassChromeBar(title: url.lastPathComponent, onClose: onClose,
                                   trailingIcon: "square.and.arrow.up") {
                share = TweakBoxShareItems(items: [url])
            }
            TweakBoxQuickLookContent(url: url)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.45), lineWidth: 0.8))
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
    let onSelect: (URL) -> Void
    @State private var folders: [URL] = []
    /// 各子文件夹直属内容个数（不含隐藏项，与选择器可见口径一致）。
    @State private var itemCounts: [String: Int] = [:]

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
            .tweakBoxListRow(vertical: 5)
            ForEach(folders, id: \.path) { folder in
                NavigationLink {
                    TweakBoxFolderPickerView(directory: folder, onSelect: onSelect)
                } label: {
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
                .tweakBoxListRow(vertical: 5)
            }
        }
        .listStyle(.plain)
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
                var counts: [String: Int] = [:]
                for folder in loaded {
                    let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
                    counts[folder.path] = names.filter { !$0.hasPrefix(".") }.count
                }
                DispatchQueue.main.async { folders = loaded; itemCounts = counts }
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
                    Button("完成") { dismiss() }.tweakBoxGlassBarTextButton(prominent: true)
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
    /// NSFileCoordinator 的 forUploading 只对目录生成 zip，
    /// 单文件直接协调只会拿到原文件副本（假 zip），
    /// 所以一律先把条目复制到暂存目录再协调暂存目录。
    static func makeZip(urls: [URL], to destination: URL) -> Bool {
        makeZip(entries: urls.map { ($0, $0.lastPathComponent) }, to: destination)
    }

    /// 按指定相对路径压 zip：暂存目录内按相对路径建目录层级，
    /// 项目分享靠这个保留子目录结构，不把文件压扁到根部。
    static func makeZip(entries: [(url: URL, relativePath: String)],
                        to destination: URL) -> Bool {
        guard !entries.isEmpty else { return false }
        let fm = FileManager.default
        let staging = fm.temporaryDirectory
            .appendingPathComponent("TweakBoxZip-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: staging) }
        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            for entry in entries {
                // 相对路径只取安全分量，防 ../ 越出暂存目录。
                let parts = entry.relativePath.split(separator: "/")
                    .map(String.init)
                    .filter { !$0.isEmpty && $0 != "." && $0 != ".." }
                guard let leaf = parts.last else { return false }
                let folder = parts.dropLast().reduce(staging) {
                    $0.appendingPathComponent($1)
                }
                try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                try fm.copyItem(at: entry.url,
                                to: TweakBoxUniqueURL.make(in: folder, name: leaf))
            }
        } catch { return false }
        var result = false
        var coordinatorError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: staging, options: .forUploading,
                                       error: &coordinatorError) { zipURL in
            // 协调给出的 zip 在暂存区，复制到目标；目标已存在先删，
            // 避免 copyItem 因同名失败被误报压缩失败。
            try? fm.removeItem(at: destination)
            result = (try? fm.copyItem(at: zipURL, to: destination)) != nil
        }
        return result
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
