// TweakBox 项目列表与回收站、创建、导入、分享。
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 项目 Tab 列表。导航 path 由 App 持有，点当前 Tab 清 path 回主界面。
struct TweakBoxProjectListView: View {
    @TweakBoxLanguageWatch private var languageWatch
    @Binding var path: NavigationPath
    @State private var projects: [TweakBoxProject] = []
    @State private var searchText = ""
    @State private var showCreate = false
    @State private var showFileImport = false
    /// 文件导入选择页自己的导航 path（子文件夹进出）。
    @State private var fileImportPath = NavigationPath()
    @State private var importer = TweakBoxCompilerController()
    @State private var projectToDelete: TweakBoxProject?
    @State private var projectToRename: TweakBoxProject?
    @State private var renameText = ""
    @State private var errorMessage: String?
    /// 自绘长按/工具栏菜单（不用系统 Menu 外观）。
    @State private var menuProject: TweakBoxProject?
    @State private var showListMenu = false
    @State private var showCreateMenu = false
    /// 多选与排序：左上列表菜单进入，排序默认日期，与文件页同一构成。
    @State private var selectionMode = false
    @State private var selection = Set<String>()
    @State private var showDeleteConfirm = false
    @State private var sort: Sort = .date

    enum Sort: String, CaseIterable {
        case name = "名称", date = "日期", size = "大小"
    }

    /// 多选含压缩包时待确认的第一个压缩包与其余数量（一次只导入一个项目）。
    @State private var pendingArchiveImport: URL?
    @State private var pendingArchiveSkipped = 0

    private var visibleProjects: [TweakBoxProject] {
        var list = searchText.isEmpty ? projects
            : projects.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
        // 与文件页一致：名称升序、日期新到旧、大小大到小。
        switch sort {
        case .name:
            list.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .date:
            list.sort {
                switch ($0.lastSaved, $1.lastSaved) {
                case let (a?, b?): return a != b ? a > b : $0.name.localizedStandardCompare($1.name) == .orderedAscending
                case (_?, nil): return true
                case (nil, _?): return false
                default: return $0.name.localizedStandardCompare($1.name) == .orderedAscending
                }
            }
        case .size:
            list.sort { $0.size != $1.size ? $0.size > $1.size
                : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        return list
    }

    var body: some View { presented }

    /// 主内容、弹窗、全屏页与菜单链拆段，避免单个 body 表达式
    /// 避免单条表达式过大触发类型检查超时。
    private var presented: some View {
        covered
        .scrollDismissesKeyboard(.immediately)
        .onAppear(perform: reload)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in reload() }
        .tweakBoxGlassMenu(isPresented: Binding(
            get: { menuProject != nil }, set: { if !$0 { menuProject = nil } }),
            items: menuProject.map { projectMenuItems($0) } ?? [])
        .tweakBoxGlassMenu(isPresented: $showListMenu,
                          anchor: .topLeading, items: listMenuItems)
        .tweakBoxGlassMenu(isPresented: $showCreateMenu,
                          anchor: .topTrailing, items: [
            TweakBoxGlassMenuItem("创建项目", icon: "plus.square") { showCreate = true },
            TweakBoxGlassMenuItem("系统文件", icon: "doc.badge.plus") {
                path.append(TweakBoxProjectDestination.importFiles)
            },
            TweakBoxGlassMenuItem("文件管理器", icon: "folder") { showFileImport = true },
        ])
    }

    private var covered: some View {
        content
        .tweakBoxConfirmDialog(title: "确认删除所选项目？",
                            message: "所选的 %@ 个项目将移入回收站，可随时恢复。".tweakBoxFormat("\(selection.count)"),
                            confirmTitle: "删除", isPresented: $showDeleteConfirm) {
            var failures = 0
            for id in selection {
                if let project = projects.first(where: { $0.id == id }),
                   TweakBoxTrashStore.moveProjectToTrash(project) != nil {
                    failures += 1
                }
            }
            selection.removeAll()
            selectionMode = false
            reload()
            if failures > 0 {
                errorMessage = "%@ 个项目删除失败".tweakBoxFormat("\(failures)")
            }
        }
        .fullScreenCover(isPresented: $showCreate) {
            NavigationStack { TweakBoxCreateProjectView { root in
                reload()
                TweakBoxProjectDestination.open(root, in: &path)
            } }
        }
        .fullScreenCover(isPresented: $showFileImport) {
            NavigationStack(path: $fileImportPath) {
                TweakBoxFileManagerView(onPick: { urls in
                    showFileImport = false
                    importPicked(urls)
                }, path: $fileImportPath)
                .navigationDestination(for: URL.self) { url in
                    TweakBoxFileManagerView(directory: url, onPick: { urls in
                        showFileImport = false
                        importPicked(urls)
                    }, path: $fileImportPath)
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消".tweakBoxLocalized) { showFileImport = false }.tweakBoxGlassBarTextButton()
                    }
                }
            }
        }
        .background(TweakBoxImporterHost(importer: importer) { root in
            reload()
            TweakBoxProjectDestination.open(root, in: &path)
        }.allowsHitTesting(false))
        .tweakBoxDeleteProjectDialog($projectToDelete, errorMessage: $errorMessage) {
            reload()
        }
        .tweakBoxTextDialog(title: "重命名项目", placeholder: "新项目名称", text: $renameText,
                         confirmTitle: "保存", isPresented: Binding(
                            get: { projectToRename != nil }, set: { if !$0 { projectToRename = nil } })) {
            if let project = projectToRename,
               let error = TweakBoxProjectStore.rename(project, to: renameText) {
                errorMessage = error.localizedDescription
            }
            projectToRename = nil
            reload()
        }
        .tweakBoxMessageDialog(title: "操作未完成", message: $errorMessage)
        .tweakBoxConfirmDialog(title: "一次只能导入一个项目",
                            message: "已选 %@ 个文件，将只导入压缩包“%@”，其余请逐个导入。"
                                .tweakBoxFormat("\(pendingArchiveSkipped + 1)",
                                                pendingArchiveImport?.lastPathComponent ?? ""),
                            confirmTitle: "导入压缩包",
                            isPresented: Binding(
                                get: { pendingArchiveImport != nil },
                                set: { if !$0 { pendingArchiveImport = nil } })) {
            if let url = pendingArchiveImport { importer.importArchiveURL(url) }
            pendingArchiveImport = nil
        }
    }

    private var content: some View {
        List {
            if visibleProjects.isEmpty {
                TweakBoxEmptyState(
                    icon: searchText.isEmpty ? "shippingbox" : "magnifyingglass",
                    title: searchText.isEmpty ? "还没有项目" : "没有匹配的项目",
                    detail: searchText.isEmpty
                        ? "点右上角 … 创建或导入第一个插件。" : "")
                    .tweakBoxListRow()
            } else {
                ForEach(visibleProjects) { project in
                    TweakBoxProjectRow(project: project, selecting: selectionMode,
                                       selected: selection.contains(project.id))
                        .contentShape(Rectangle())
                        .onTapGesture {
                            // 长按菜单刚弹出时抑制松手点按误开项目。
                            guard menuProject == nil,
                                  !TweakBoxLongPressSuppressor.consume() else { return }
                            NotificationCenter.default.post(
                                name: .tweakBoxSwipeOpened, object: "")
                            if selectionMode {
                                TweakBoxHaptics.selection()
                                if selection.contains(project.id) { selection.remove(project.id) }
                                else { selection.insert(project.id) }
                            } else {
                                path.append(TweakBoxProjectDestination.workspace(project))
                            }
                        }
                        .tweakBoxLongPress(enabled: !selectionMode) { menuProject = project }
                        .tweakBoxSwipeActions(id: "project:\(project.id)", enabled: !selectionMode,
                                              actions: TweakBoxProjectMenu.swipeActions(
                            rename: { renameText = project.name; projectToRename = project },
                            share: { path.append(TweakBoxProjectDestination.shareProject(project)) },
                            delete: { projectToDelete = project }))
                        .tweakBoxListRow(vertical: 5)
                }
            }
        }
        .listStyle(.plain)
        .background(TweakBoxGlassBackground())
        .scrollContentBackground(.hidden)
        .tweakBoxGlassNavigationBar(title: "项目")
        .safeAreaInset(edge: .top) {
            TweakBoxGlassSearchBar(text: $searchText, prompt: "搜索项目")
                .padding(.horizontal, TweakBoxTheme.pageInset)
                .padding(.vertical, 8)
        }
        .toolbar { toolbar }
        .safeAreaInset(edge: .bottom, spacing: 0) { selectionBottomBar }
        .animation(TweakBoxTheme.glassSpring, value: selection.isEmpty)
        .animation(TweakBoxTheme.glassSpring, value: selectionMode)
        .onChange(of: searchText) { _ in
            // 被搜索过滤掉的已选项目同步取消，不连隐藏的一起删。
            selection.formIntersection(Set(visibleProjects.map(\.id)))
        }
    }

    /// 项目长按自绘菜单：打开、编辑、分享、删除（与左滑操作一致）。
    private func projectMenuItems(_ project: TweakBoxProject) -> [TweakBoxGlassMenuItem] {
        TweakBoxProjectMenu.items(
            open: { path.append(TweakBoxProjectDestination.workspace(project)) },
            rename: { renameText = project.name; projectToRename = project },
            share: { path.append(TweakBoxProjectDestination.shareProject(project)) },
            delete: { projectToDelete = project })
    }


    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if selectionMode {
            ToolbarItem(placement: .topBarLeading) {
                // 全选后不切换成取消全选：要退出多选点右上角取消，
                // 与文件页多选一致；底部操作栏未选时不显示，
                // 全选入口不能跟着一起藏掉。
                Button("全选".tweakBoxLocalized) { selection = Set(visibleProjects.map(\.id)) }
                    .tweakBoxGlassBarTextButton()
                    .disabled(visibleProjects.isEmpty)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("取消".tweakBoxLocalized) {
                    selectionMode = false
                    selection.removeAll()
                }
                .tweakBoxGlassBarTextButton(prominent: true)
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
                .accessibilityLabel("新建项目".tweakBoxLocalized)
            }
        }
    }

    /// 多选底部栏：未选任何项不显示，与文件页多选一致。
    @ViewBuilder
    private var selectionBottomBar: some View {
        if selectionMode, !selection.isEmpty {
            HStack {
                Text("已选 %@ 项".tweakBoxFormat("\(selection.count)"))
                    .font(TweakBoxTheme.secondaryFont)
                    .foregroundStyle(TweakBoxTheme.secondaryText)
                Spacer()
                Button("删除（%@）".tweakBoxFormat("\(selection.count)")) {
                    showDeleteConfirm = true
                }
                    .tweakBoxGlassBarTextButton(height: 30)
            }
            .tweakBoxSelectionBar()
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    /// 左上列表菜单：选择、回收站、排序（选中态），与文件页同一构成；
    /// 没有项目时不显示选择。
    private var listMenuItems: [TweakBoxGlassMenuItem] {
        var items: [TweakBoxGlassMenuItem] = []
        if !visibleProjects.isEmpty {
            items.append(TweakBoxGlassMenuItem("选择", icon: "checkmark.circle") {
                selectionMode = true
                selection.removeAll()
            })
        }
        items.append(TweakBoxGlassMenuItem("回收站", icon: "trash") {
            path.append(TweakBoxProjectDestination.trash)
        })
        for option in Sort.allCases {
            items.append(TweakBoxGlassMenuItem(
                "排序".tweakBoxLocalized + " · " + option.rawValue.tweakBoxLocalized,
                icon: "arrow.up.arrow.down",
                selected: sort == option) { sort = option })
        }
        return items
    }

    private func reload() {
        projects = TweakBoxProjectStore.loadProjects()
    }

    /// 从文件 Tab 选中的文件导入：单个压缩包走解压导入，多个源码
    /// 合成一个项目导入；多选里混有压缩包时一次只导入第一个压缩包，
    /// 明确提示其余未导入，不把压缩包当源码提交后假报成功。
    private func importPicked(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let archives = urls.filter {
            TweakBoxFileItem.projectArchiveExtensions
                .contains($0.pathExtension.lowercased())
        }
        if urls.count == 1, let archive = archives.first {
            importer.importArchiveURL(archive)
        } else if let archive = archives.first {
            pendingArchiveSkipped = urls.count - 1
            pendingArchiveImport = archive
        } else {
            importer.import(urls)
        }
    }
}


/// 项目长按菜单与左滑操作共用构建：同一套
/// 打开/编辑/分享/删除（删除在最后），不各写一份。
private enum TweakBoxProjectMenu {
    static func items(open: @escaping () -> Void,
                      rename: @escaping () -> Void,
                      share: @escaping () -> Void,
                      delete: @escaping () -> Void) -> [TweakBoxGlassMenuItem] {
        [
            TweakBoxGlassMenuItem("打开", icon: "shippingbox.fill", action: open),
            TweakBoxGlassMenuItem("编辑", icon: "pencil", action: rename),
            TweakBoxGlassMenuItem("分享", icon: "square.and.arrow.up", action: share),
            TweakBoxGlassMenuItem("删除", icon: "trash",
                                  action: delete),
        ]
    }

    static func swipeActions(rename: @escaping () -> Void,
                             share: @escaping () -> Void,
                             delete: @escaping () -> Void) -> [TweakBoxSwipeAction] {
        [
            TweakBoxSwipeAction("编辑", icon: "pencil", action: rename),
            TweakBoxSwipeAction("分享", icon: "square.and.arrow.up",
                                kind: .prominent, action: share),
            TweakBoxSwipeAction("删除", icon: "trash", action: delete),
        ]
    }
}

// MARK: - 导航目的地

/// 项目 Tab 导航目的地，根视图持有 path 以便工作区打开时管理底栏。
enum TweakBoxProjectDestination: Hashable {
    case workspace(TweakBoxProject)
    case trash
    case shareProject(TweakBoxProject)
    case importFiles

    @MainActor
    static func open(_ root: String, in path: inout NavigationPath) {
        let url = TweakBoxProjectStore.prepareProjectRoot(URL(fileURLWithPath: root))
        TweakBoxProjectStore.recordRecent(url)
        guard let project = TweakBoxProjectStore.loadProjects().first(where: { $0.root.standardizedFileURL.path == url.path }) else {
            return
        }
        path.append(TweakBoxProjectDestination.workspace(project))
    }
}

// MARK: - 项目行

struct TweakBoxProjectRow: View {
    @TweakBoxLanguageWatch private var languageWatch
    let project: TweakBoxProject
    /// 多选模式与选中态：与文件页同一套勾选圈加选中行底色。
    var selecting = false
    var selected = false

    var body: some View {
        TweakBoxListRow(title: project.name,
                        subtitle: Self.subtitle(for: project),
                        options: .init(selected: selecting && selected, titleLineLimit: 1, subtitleLineLimit: 1)) {
            if selecting {
                if selected {
                    TweakBoxSelectionCheck()
                } else {
                    Circle().strokeBorder(TweakBoxTheme.secondaryText, lineWidth: 1.5)
                        .frame(width: 22, height: 22)
                }
            }
            TweakBoxGlassFileIcon(icon: "shippingbox.fill",
                                  color: TweakBoxTheme.iconColor)
        } trailing: {
            if !selecting { TweakBoxChevron() }
        }
    }

    static func subtitle(for project: TweakBoxProject) -> String {
        var parts: [String] = []
        if project.isImported { parts.append("导入工程".tweakBoxLocalized) }
        if let date = project.lastSaved {
            parts.append(Self.savedLabel(date))
        }
        parts.append("%@ 个文件".tweakBoxFormat("\(project.fileCount)"))
        return parts.joined(separator: " · ")
    }

    /// 保存时间标签： 刚刚 / n 分钟前 / n 小时前 / MM-dd HH:mm.
    static func savedLabel(_ date: Date) -> String {
        let age = Date().timeIntervalSince(date)
        if age < 0 { return Self.dateString(date, withYear: false) }
        if age < 60 { return "刚刚".tweakBoxLocalized }
        if age < 3600 { return "%@分钟前".tweakBoxFormat("\(Int(age / 60))") }
        if age < 86400 { return "%@小时前".tweakBoxFormat("\(Int(age / 3600))") }
        return Self.dateString(date, withYear: !Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year))
    }

    private static func dateString(_ date: Date, withYear: Bool) -> String {
        let f = DateFormatter()
        f.dateFormat = withYear ? "yyyy-MM-dd HH:mm" : "MM-dd HH:mm"
        return f.string(from: date)
    }
}

// MARK: - 创建项目

/// 创建项目表单：名称、包标识、作者、版本、目标 Bundle ID，类型可选 Objective-C / Logos / 纯动态库。
struct TweakBoxCreateProjectView: View {
    @TweakBoxLanguageWatch private var languageWatch
    var onCreated: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = "HelloTweak"
    @State private var package = "com.example.hellotweak"
    @State private var author = "DD"
    @State private var version = "1.0.0"
    @State private var target = "com.example.target"
    @State private var kind: TweakBoxProjectStore.ProjectKind = .objc
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Section {
                field("项目名称", text: $name, focus: .name, next: .package)
                field("包标识", text: $package, focus: .package, next: .author)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                field("作者", text: $author, focus: .author, next: .version)
                field("版本", text: $version, focus: .version, next: .target)
                field("目标 Bundle ID", text: $target, focus: .target, next: nil)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                TweakBoxSectionTitle("项目信息")
            }
            Section {
                TweakBoxGlassSegmentedPicker(
                    options: TweakBoxProjectStore.ProjectKind.allCases.map {
                        ($0, $0.rawValue)
                    },
                    selection: $kind)
                    .tweakBoxListRow(vertical: 5)
            } header: {
                TweakBoxSectionTitle("类型")
            }
        }
        .tweakBoxPageStyle(title: "创建项目")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消".tweakBoxLocalized) { dismiss() }.tweakBoxGlassBarTextButton()
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("创建".tweakBoxLocalized) {
                    switch TweakBoxProjectStore.createProject(name: name, package: package, author: author, version: version, target: target, kind: kind) {
                    case .success(let root):
                        dismiss()
                        onCreated(root.path)
                    case .failure(let error):
                        errorMessage = error.localizedDescription
                    }
                }
                .tweakBoxGlassBarTextButton(prominent: true)
            }
        }
        .tweakBoxMessageDialog(title: "创建失败", message: $errorMessage)
    }

    /// 单行字段焦点链：键盘回车「下一个」逐项下移，末项「完成」收键盘
    /// （创建仍走顶栏创建按钮，回车不直接创建）。
    private enum Field: Hashable { case name, package, author, version, target }
    @FocusState private var focusedField: Field?

    private func field(_ title: String, text: Binding<String>,
                       focus: Field, next: Field?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.tweakBoxLocalized)
                .font(TweakBoxTheme.secondaryFont)
                .foregroundStyle(TweakBoxTheme.secondaryText)
                .accessibilityHidden(true)
            TextField(title.tweakBoxLocalized, text: text)
                .focused($focusedField, equals: focus)
                .submitLabel(next == nil ? .done : .next)
                .onSubmit { focusedField = next }
                .tweakBoxGlassField()
                .accessibilityLabel(title.tweakBoxLocalized)
        }
        .padding(.vertical, 4)
        .tweakBoxListRow(vertical: 5)
    }
}

// MARK: - 项目导入与接收

struct TweakBoxProjectImportView: View {
    @TweakBoxLanguageWatch private var languageWatch
    let open: (String) -> Void
    @State private var importer = TweakBoxCompilerController()
    @State private var showArchivePicker = false
    @State private var showSourcePicker = false

    var body: some View {
        List {
            Button { showArchivePicker = true } label: {
                TweakBoxListRow(icon: "archivebox", title: "选择压缩包".tweakBoxLocalized) {
                    TweakBoxChevron()
                }
            }
            .buttonStyle(.plain)
            .tweakBoxListRow(vertical: 4)
            Button { showSourcePicker = true } label: {
                TweakBoxListRow(icon: "doc.on.doc", title: "选择源码及配置文件".tweakBoxLocalized) {
                    TweakBoxChevron()
                }
            }
            .buttonStyle(.plain)
            .tweakBoxListRow(vertical: 4)
            Button { importer.loadDocumentsProject() } label: {
                TweakBoxListRow(icon: "folder", title: "从 App 内工程目录载入".tweakBoxLocalized) {
                    TweakBoxChevron()
                }
            }
            .buttonStyle(.plain)
            .tweakBoxListRow(vertical: 4)
        }
        .tweakBoxPageStyle(title: "导入项目")
        .listStyle(.plain)
        .background(TweakBoxImporterHost(importer: importer, open: open).allowsHitTesting(false))
        // 两个导入入口分开挂 modifier，取消后立即切换也能弹对选择器。
        .sheet(isPresented: $showArchivePicker) {
            TweakBoxDocumentImportPicker(contentTypes: [.item]) { urls in
                showArchivePicker = false
                guard let url = urls.first else { return }
                importer.importArchiveURL(url)
            } onCancel: {
                showArchivePicker = false
            }
        }
        .sheet(isPresented: $showSourcePicker) {
            TweakBoxDocumentImportPicker(contentTypes: [.item], allowsMultipleSelection: true) { urls in
                showSourcePicker = false
                importer.import(urls)
            } onCancel: {
                showSourcePicker = false
            }
        }
    }
}

struct TweakBoxImporterHost: UIViewControllerRepresentable {
    let importer: TweakBoxCompilerController
    let open: (String) -> Void

    func makeUIViewController(context: Context) -> UIViewController { UIViewController() }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        controller.view.backgroundColor = .clear
        importer.presentationHost = controller
        importer.importCompletion = { root in
            if let root { open(root) }
        }
    }
}

/// 系统文件选择器桥接：返回 App 本地副本，避免安全作用域失效影响异步导入。
struct TweakBoxDocumentImportPicker: UIViewControllerRepresentable {
    let contentTypes: [UTType]
    var allowsMultipleSelection = false
    let onPick: ([URL]) -> Void
    let onCancel: () -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: contentTypes, asCopy: true)
        picker.allowsMultipleSelection = allowsMultipleSelection
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick, onCancel: onCancel) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: ([URL]) -> Void
        let onCancel: () -> Void
        init(onPick: @escaping ([URL]) -> Void, onCancel: @escaping () -> Void) {
            self.onPick = onPick
            self.onCancel = onCancel
        }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onPick(urls)
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onCancel()
        }
    }
}

// MARK: - 项目 Tab 根视图

/// 项目 Tab 根视图：path 由 App 持有（点当前 Tab 清 path 回根），
/// 这里接好全部目的地。
struct TweakBoxProjectsTabView: View {
    @TweakBoxLanguageWatch private var languageWatch
    @Binding var path: NavigationPath

    var body: some View {
        NavigationStack(path: $path) {
            // 根页与每个子页单独加底部留白，最后一项不被悬浮底栏压住。
            TweakBoxProjectListView(path: $path)
                .tweakBoxTabBarInset()
                .navigationDestination(for: TweakBoxProjectDestination.self) { destination in
                    switch destination {
                    case .workspace(let project):
                        TweakBoxEditorView(project: project)
                            .tweakBoxTabBarInset()
                    case .trash:
                        TweakBoxTrashView()
                            .tweakBoxTabBarInset()
                    case .shareProject(let project):
                        TweakBoxProjectShareView(project: project)
                            .tweakBoxTabBarInset()
                    case .importFiles:
                        TweakBoxProjectImportView { root in openImported(root) }
                            .tweakBoxTabBarInset()
                    }
                }
        }
    }

    private func openImported(_ root: String) {
        TweakBoxProjectDestination.open(root, in: &path)
    }
}

/// 分享项目：源码 ZIP / 完整归档 ZIP，压缩后走系统分享面板。
struct TweakBoxProjectShareView: View {
    @TweakBoxLanguageWatch private var languageWatch
    let project: TweakBoxProject
    @State private var share: TweakBoxShareItems?
    @State private var working = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            Button { makeShare(sourceOnly: true) } label: {
                TweakBoxListRow(icon: "doc.text", title: "分享源码 ZIP".tweakBoxLocalized) {
                    TweakBoxChevron()
                }
            }
            .buttonStyle(.plain)
            .tweakBoxListRow(vertical: 4)
            Button { makeShare(sourceOnly: false) } label: {
                TweakBoxListRow(icon: "archivebox", title: "分享完整归档 ZIP".tweakBoxLocalized) {
                    TweakBoxChevron()
                }
            }
            .buttonStyle(.plain)
            .tweakBoxListRow(vertical: 4)
            if working {
                TweakBoxListRow(title: "正在压缩…".tweakBoxLocalized, options: .init(titleFont: TweakBoxTheme.bodyFont)) {
                    ProgressView().tint(TweakBoxTheme.accent)
                }
                .tweakBoxListRow(vertical: 5)
            }
        }
        .listStyle(.plain)
        .tweakBoxPageStyle(title: "分享项目")
        .sheet(item: $share) { TweakBoxShareSheet(items: $0.items) }
        .tweakBoxMessageDialog(title: "分享失败", message: $errorMessage)
    }

    private func makeShare(sourceOnly: Bool) {
        guard !working else { return }
        working = true
        let root = project.root
        let name = project.name
        DispatchQueue.global(qos: .userInitiated).async {
            let destination = FileManager.default.temporaryDirectory
                .appendingPathComponent("TweakBoxShare-\(UUID().uuidString)")
                .appendingPathComponent("\(name).zip")
            try? FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            // 按相对路径流式压缩，保留项目目录层级：
            // 源码包只含清单文件但子目录结构不压扁，
            // 完整归档含整个项目目录。
            let failure: String?
            if sourceOnly {
                let files = TweakBoxProjectStore.shareableFiles(at: root, sourceOnly: true)
                let rootPath = root.standardizedFileURL.path
                let entries: [(url: URL, relativePath: String)] = files.map { file in
                    let path = file.standardizedFileURL.path
                    let relative = path.hasPrefix(rootPath + "/")
                        ? String(path.dropFirst(rootPath.count + 1))
                        : file.lastPathComponent
                    return (file, name + "/" + relative)
                }
                failure = TweakBoxFileZip.makeZip(entries: entries, to: destination)
            } else {
                failure = TweakBoxFileZip.makeZip(
                    entries: [(root, name)], to: destination)
            }
            DispatchQueue.main.async {
                working = false
                if let failure { errorMessage = failure }
                else { share = TweakBoxShareItems(items: [destination]) }
            }
        }
    }
}

private extension View {
    /// 删除项目确认：移入回收站，失败时把错误写入 errorMessage。
    func tweakBoxDeleteProjectDialog(_ project: Binding<TweakBoxProject?>,
                                     errorMessage: Binding<String?>? = nil,
                                     onFinish: @escaping () -> Void) -> some View {
        tweakBoxConfirmDialog(
            title: "确认删除项目？",
            message: "项目“%@”将移入回收站，可随时恢复。"
                .tweakBoxFormat(project.wrappedValue?.name ?? ""),
            confirmTitle: "删除",
            isPresented: Binding(get: { project.wrappedValue != nil },
                                 set: { if !$0 { project.wrappedValue = nil } })) {
            if let target = project.wrappedValue,
               let error = TweakBoxTrashStore.moveProjectToTrash(target) {
                errorMessage?.wrappedValue = error.localizedDescription
            }
            project.wrappedValue = nil
            onFinish()
        }
    }
}
