// TweakBox 项目列表与全部项目、回收站、创建、导入、分享。
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 项目 Tab 列表。导航 path 由 App 持有，点当前 Tab 清 path 回主界面。
struct TweakBoxProjectListView: View {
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
    /// 多选含压缩包时待确认的第一个压缩包与其余数量（一次只导入一个项目）。
    @State private var pendingArchiveImport: URL?
    @State private var pendingArchiveSkipped = 0

    private var visibleProjects: [TweakBoxProject] {
        guard !searchText.isEmpty else { return projects }
        return projects.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
    }

    var body: some View {
        List {
            if visibleProjects.isEmpty {
                TweakBoxEmptyState(
                    icon: searchText.isEmpty ? "shippingbox" : "magnifyingglass",
                    title: searchText.isEmpty ? "还没有项目" : "没有匹配的项目",
                    detail: searchText.isEmpty
                        ? "点右上角 + 创建或导入第一个插件。" : "")
                    .tweakBoxListRow()
            } else {
                ForEach(visibleProjects) { project in
                    TweakBoxProjectRow(project: project)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            // 长按菜单刚弹出时抑制松手点按误开项目。
                            guard menuProject == nil,
                                  !TweakBoxLongPressSuppressor.consume() else { return }
                            NotificationCenter.default.post(
                                name: .tweakBoxSwipeOpened, object: "")
                            path.append(TweakBoxProjectDestination.workspace(project))
                        }
                        .tweakBoxLongPress { menuProject = project }
                        .tweakBoxSwipeActions(id: "project:\(project.id)", actions: [
                            TweakBoxSwipeAction("编辑", icon: "pencil") {
                                renameText = project.name; projectToRename = project
                            },
                            TweakBoxSwipeAction("分享", icon: "square.and.arrow.up",
                                                kind: .prominent) {
                                path.append(TweakBoxProjectDestination.shareProject(project))
                            },
                            TweakBoxSwipeAction("删除", icon: "trash", kind: .destructive) {
                                projectToDelete = project
                            },
                        ])
                        .tweakBoxListRow(vertical: 5)
                }
            }
        }
        .listStyle(.plain)
        .background(TweakBoxGlassBackground())
        .scrollContentBackground(.hidden)
        .tweakBoxRootTitle("项目")
        .safeAreaInset(edge: .top) {
            TweakBoxGlassSearchBar(text: $searchText, prompt: "搜索项目")
                .padding(.horizontal, TweakBoxTheme.pageInset)
                .padding(.vertical, 8)
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { showListMenu = true } label: {
                    Image(systemName: "list.bullet")
                        .tweakBoxGlassBarButton()
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showCreateMenu = true } label: {
                    Image(systemName: "plus")
                        .tweakBoxGlassBarButton()
                }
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
                        Button("取消") { showFileImport = false }.tweakBoxGlassBarTextButton()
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
        .scrollDismissesKeyboard(.immediately)
        .onAppear(perform: reload)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in reload() }
        .tweakBoxGlassMenu(isPresented: Binding(
            get: { menuProject != nil }, set: { if !$0 { menuProject = nil } }),
            title: menuProject?.name ?? "",
            subtitle: menuProject.map { TweakBoxProjectRow.subtitle(for: $0) } ?? "",
            items: menuProject.map { projectMenuItems($0) } ?? [])
        .tweakBoxGlassMenu(isPresented: $showListMenu, title: "项目",
                          anchor: .topLeading, items: [
            TweakBoxGlassMenuItem("全部项目", icon: "list.bullet") {
                path.append(TweakBoxProjectDestination.allProjects)
            },
            TweakBoxGlassMenuItem("回收站", icon: "trash") {
                path.append(TweakBoxProjectDestination.trash)
            },
        ])
        .tweakBoxGlassMenu(isPresented: $showCreateMenu, title: "新建项目",
                          anchor: .topTrailing, items: [
            TweakBoxGlassMenuItem("创建项目", icon: "plus.square") { showCreate = true },
            TweakBoxGlassMenuItem("系统文件", icon: "doc.badge.plus") {
                path.append(TweakBoxProjectDestination.importFiles)
            },
            TweakBoxGlassMenuItem("从文件管理器选择", icon: "folder") { showFileImport = true },
        ])
    }

    /// 项目长按自绘菜单：打开、编辑、分享、删除（与左滑操作一致）。
    private func projectMenuItems(_ project: TweakBoxProject) -> [TweakBoxGlassMenuItem] {
        [
            TweakBoxGlassMenuItem("打开", icon: "shippingbox.fill") {
                path.append(TweakBoxProjectDestination.workspace(project))
            },
            TweakBoxGlassMenuItem("编辑", icon: "pencil") {
                renameText = project.name; projectToRename = project
            },
            TweakBoxGlassMenuItem("分享", icon: "square.and.arrow.up") {
                path.append(TweakBoxProjectDestination.shareProject(project))
            },
            TweakBoxGlassMenuItem("删除", icon: "trash", destructive: true,
                                  separatorBefore: true) { projectToDelete = project },
        ]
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

// MARK: - 导航目的地

/// 项目 Tab 导航目的地，根视图持有 path 以便工作区打开时管理底栏。
enum TweakBoxProjectDestination: Hashable {
    case workspace(TweakBoxProject)
    case allProjects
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
    let project: TweakBoxProject
    /// 多选模式与选中态：与文件页同一套勾选圈加选中行底色。
    var selecting = false
    var selected = false

    var body: some View {
        HStack(spacing: TweakBoxTheme.rowSpacing) {
            if selecting {
                if selected {
                    TweakBoxSelectionCheck()
                } else {
                    Circle().strokeBorder(TweakBoxTheme.secondaryText, lineWidth: 1.5)
                        .frame(width: 24, height: 24)
                }
            }
            TweakBoxGlassFileIcon(icon: "shippingbox.fill",
                                  color: TweakBoxTheme.iconColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(project.name)
                    .font(TweakBoxTheme.titleFont)
                    .foregroundStyle(TweakBoxTheme.primaryText)
                    .lineLimit(1)
                Text(Self.subtitle(for: project))
                    .font(TweakBoxTheme.secondaryFont)
                    .foregroundStyle(TweakBoxTheme.secondaryText)
                    .lineLimit(1)
            }
            Spacer()
            if !selecting { TweakBoxChevron() }
        }
        .tweakBoxGlassRow(selected: selecting && selected)
    }

    static func subtitle(for project: TweakBoxProject) -> String {
        var parts: [String] = []
        if project.isImported { parts.append("导入工程".tweakBoxLocalized) }
        parts.append("%@ 个文件".tweakBoxFormat("\(project.fileCount)"))
        if let date = project.lastSaved {
            parts.append(Self.savedLabel(date))
        } else {
            parts.append("暂无记录".tweakBoxLocalized)
        }
        return parts.joined(separator: " · ")
    }

    /// 保存时间标签： 刚刚 / n 分钟前 / n 小时前 / MM-dd HH:mm.
    static func savedLabel(_ date: Date) -> String {
        // 解压出的文件修改时间可能是纪元 0，显示未知而不是 1979 年。
        guard date.timeIntervalSince1970 > 86400 else { return "未知时间".tweakBoxLocalized }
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

// MARK: - 全部项目与回收站

/// 全部项目页：搜索、多选删除、工具栏。
struct TweakBoxAllProjectsView: View {
    @State private var projects: [TweakBoxProject] = []
    @State private var searchText = ""
    @State private var selection = Set<String>()
    @State private var selectionMode = false
    @State private var showDeleteConfirm = false
    @State private var projectToDelete: TweakBoxProject?
    @State private var projectToRename: TweakBoxProject?
    @State private var renameText = ""
    @State private var menuProject: TweakBoxProject?
    @State private var errorMessage: String?
    @Binding var path: NavigationPath

    private var visible: [TweakBoxProject] {
        searchText.isEmpty ? projects : projects.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
    }

    var body: some View {
        List {
            if visible.isEmpty {
                TweakBoxEmptyState(icon: searchText.isEmpty ? "shippingbox" : "magnifyingglass",
                                title: searchText.isEmpty ? "还没有项目" : "没有匹配的项目")
                    .tweakBoxListRow()
            } else {
                ForEach(visible) { project in
                    TweakBoxProjectRow(project: project, selecting: selectionMode,
                                       selected: selection.contains(project.id))
                        .contentShape(Rectangle())
                        .onTapGesture {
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
                        // 左滑与长按菜单与项目主页同一套：编辑、分享、删除。
                        .tweakBoxSwipeActions(id: "all:\(project.id)",
                                              enabled: !selectionMode, actions: [
                            TweakBoxSwipeAction("编辑", icon: "pencil") {
                                renameText = project.name; projectToRename = project
                            },
                            TweakBoxSwipeAction("分享", icon: "square.and.arrow.up",
                                                kind: .prominent) {
                                path.append(TweakBoxProjectDestination.shareProject(project))
                            },
                            TweakBoxSwipeAction("删除", icon: "trash", kind: .destructive) {
                                projectToDelete = project
                            },
                        ])
                        .tweakBoxListRow(vertical: 5)
                }
            }
        }
        .listStyle(.plain)
        .tweakBoxPageStyle()
        .navigationTitle("全部项目（%@）".tweakBoxFormat("\(projects.count)"))
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .top) {
            TweakBoxGlassSearchBar(text: $searchText, prompt: "搜索项目")
                .padding(.horizontal, TweakBoxTheme.pageInset)
                .padding(.vertical, 8)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                HStack(spacing: 16) {
                    if selectionMode {
                        // 全选放顶栏：底部操作栏未选任何项时不显示，
                        // 全选入口不能跟着一起藏掉；全选后不切换成取消全选。
                        Button("全选") {
                            selection = Set(visible.map(\.id))
                        }
                        .tweakBoxGlassBarTextButton()
                        .disabled(visible.isEmpty)
                    }
                    Button((selectionMode ? "取消" : "多选").tweakBoxLocalized) {
                        selectionMode.toggle()
                        selection.removeAll()
                    }
                    .tweakBoxGlassBarTextButton()
                    if !selectionMode {
                        Button("回收站") { path.append(TweakBoxProjectDestination.trash) }.tweakBoxGlassBarTextButton()
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // 未选任何项不显示操作栏，与文件页多选一致。
            if selectionMode, !selection.isEmpty {
                HStack {
                    Text("已选 %@ 项".tweakBoxFormat("\(selection.count)"))
                        .font(TweakBoxTheme.secondaryFont)
                        .foregroundStyle(TweakBoxTheme.secondaryText)
                    Spacer()
                    Button("删除（%@）".tweakBoxFormat("\(selection.count)"), role: .destructive) { showDeleteConfirm = true }.tweakBoxGlassBarTextButton(destructive: true, height: 30)
                }
                .tweakBoxSelectionBar()
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(TweakBoxTheme.glassSpring, value: selection.isEmpty)
        .animation(TweakBoxTheme.glassSpring, value: selectionMode)
        .scrollDismissesKeyboard(.immediately)
        .onChange(of: searchText) { _ in
            // 被搜索过滤掉的已选项目同步取消，不连隐藏的一起删。
            selection.formIntersection(Set(visible.map(\.id)))
        }
        .tweakBoxConfirmDialog(title: "确认删除所选项目？",
                            message: "将删除所选的 %@ 个项目。".tweakBoxFormat("\(selection.count)"),
                            confirmTitle: "删除", destructive: true, isPresented: $showDeleteConfirm) {
            var failures = 0
            for id in selection {
                if let p = projects.first(where: { $0.id == id }),
                   TweakBoxProjectStore.moveToTrash(p) != nil {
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
        .tweakBoxDeleteProjectDialog($projectToDelete, errorMessage: $errorMessage) { reload() }
        .tweakBoxTextDialog(title: "重命名项目", placeholder: "新项目名称", text: $renameText,
                         confirmTitle: "保存", isPresented: Binding(
                            get: { projectToRename != nil },
                            set: { if !$0 { projectToRename = nil } })) {
            if let project = projectToRename,
               let error = TweakBoxProjectStore.rename(project, to: renameText) {
                errorMessage = error.localizedDescription
            }
            projectToRename = nil
            reload()
        }
        .tweakBoxMessageDialog(title: "操作未完成", message: $errorMessage)
        .onAppear(perform: reload)
        .tweakBoxGlassMenu(isPresented: Binding(
            get: { menuProject != nil }, set: { if !$0 { menuProject = nil } }),
            title: menuProject?.name ?? "",
            subtitle: menuProject.map { TweakBoxProjectRow.subtitle(for: $0) } ?? "",
            items: menuProject.map { project in
                [
                    TweakBoxGlassMenuItem("打开", icon: "shippingbox.fill") {
                        path.append(TweakBoxProjectDestination.workspace(project))
                    },
                    TweakBoxGlassMenuItem("编辑", icon: "pencil") {
                        renameText = project.name; projectToRename = project
                    },
                    TweakBoxGlassMenuItem("分享", icon: "square.and.arrow.up") {
                        path.append(TweakBoxProjectDestination.shareProject(project))
                    },
                    TweakBoxGlassMenuItem("删除", icon: "trash", destructive: true,
                                          separatorBefore: true) { projectToDelete = project },
                ]
            } ?? [])
    }

    private func reload() { projects = TweakBoxProjectStore.loadProjects() }
}

/// 项目回收站：保留 7 天，左滑恢复。
struct TweakBoxTrashView: View {
    @State private var entries: [TweakBoxTrashEntry] = []
    @State private var menuEntry: TweakBoxTrashEntry?
    @State private var errorMessage: String?

    var body: some View {
        List {
            if entries.isEmpty {
                TweakBoxEmptyState(icon: "trash", title: "回收站是空的")
                    .tweakBoxListRow()
            } else {
                ForEach(entries, id: \.project.id) { entry in
                    HStack(spacing: TweakBoxTheme.rowSpacing) {
                        TweakBoxGlassFileIcon(icon: "shippingbox.fill",
                                              color: TweakBoxTheme.iconColor)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(entry.originalName).font(TweakBoxTheme.titleFont)
                                .foregroundStyle(TweakBoxTheme.primaryText)
                            Text("删除于 %@ · 保留 7 天".tweakBoxFormat(entry.deletedAt.map { TweakBoxProjectRow.savedLabel($0) } ?? "未知时间".tweakBoxLocalized))
                                .font(TweakBoxTheme.secondaryFont)
                                .foregroundStyle(TweakBoxTheme.secondaryText)
                        }
                        Spacer()
                    }
                    .tweakBoxGlassRow()
                    .tweakBoxLongPress { menuEntry = entry }
                    .tweakBoxSwipeActions(id: "trash:\(entry.project.id)", actions: [
                        TweakBoxSwipeAction("恢复", icon: "arrow.counterclockwise",
                                            kind: .prominent) { restore(entry) },
                    ])
                    .tweakBoxListRow(vertical: 5)
                }
            }
        }
        .listStyle(.plain)
        .tweakBoxPageStyle()
        .navigationTitle("项目回收站")
        .navigationBarTitleDisplayMode(.inline)
        .tweakBoxGlassMenu(isPresented: Binding(
            get: { menuEntry != nil }, set: { if !$0 { menuEntry = nil } }),
            title: menuEntry?.originalName ?? "",
            items: menuEntry.map { entry in
                [TweakBoxGlassMenuItem("恢复", icon: "arrow.counterclockwise") {
                    restore(entry)
                }]
            } ?? [])
        .tweakBoxMessageDialog(title: "恢复未完成", message: $errorMessage)
        .onAppear { entries = TweakBoxProjectStore.loadTrash() }
    }

    private func restore(_ entry: TweakBoxTrashEntry) {
        if let error = TweakBoxProjectStore.restoreFromTrash(root: entry.project.root, originalName: entry.originalName, parent: entry.parent) {
            errorMessage = error.localizedDescription
        }
        entries = TweakBoxProjectStore.loadTrash()
    }
}

// MARK: - 创建项目

/// 创建项目表单：名称、包标识、作者、版本、目标 Bundle ID，类型可选 Objective-C / Logos / 纯动态库。
struct TweakBoxCreateProjectView: View {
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
                field("项目名称", text: $name)
                field("包标识", text: $package)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                field("作者", text: $author)
                field("版本", text: $version)
                field("目标 Bundle ID", text: $target)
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
        .tweakBoxPageStyle()
        .navigationTitle("创建项目")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") { dismiss() }.tweakBoxGlassBarTextButton()
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("创建") {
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

    private func field(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.tweakBoxLocalized)
                .font(TweakBoxTheme.secondaryFont)
                .foregroundStyle(TweakBoxTheme.secondaryText)
                .accessibilityHidden(true)
            TextField(title, text: text)
                .tweakBoxGlassField()
                .accessibilityLabel(title)
        }
        .padding(.vertical, 4)
        .tweakBoxListRow(vertical: 5)
    }
}

// MARK: - 项目导入与接收

struct TweakBoxProjectImportView: View {
    let open: (String) -> Void
    @State private var importer = TweakBoxCompilerController()
    @State private var showArchivePicker = false
    @State private var showSourcePicker = false

    var body: some View {
        List {
            TweakBoxGlassActionRow("选择压缩包", icon: "archivebox") { showArchivePicker = true }
            TweakBoxGlassActionRow("选择源码及配置文件", icon: "doc.on.doc") { showSourcePicker = true }
            TweakBoxGlassActionRow("从 App 内工程目录载入", icon: "folder") { importer.loadDocumentsProject() }
        }
        .tweakBoxPageStyle()
        .navigationTitle("导入项目")
        .navigationBarTitleDisplayMode(.inline)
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
                    case .allProjects:
                        TweakBoxAllProjectsView(path: $path)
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
    let project: TweakBoxProject
    @State private var share: TweakBoxShareItems?
    @State private var working = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            TweakBoxGlassActionRow("分享源码 ZIP", icon: "doc.text") { makeShare(sourceOnly: true) }
            TweakBoxGlassActionRow("分享完整归档 ZIP", icon: "archivebox") { makeShare(sourceOnly: false) }
            if working {
                HStack(spacing: TweakBoxTheme.rowSpacing) {
                    ProgressView().tint(TweakBoxTheme.accent)
                    Text("正在压缩…".tweakBoxLocalized)
                        .font(TweakBoxTheme.bodyFont)
                        .foregroundStyle(TweakBoxTheme.primaryText)
                    Spacer()
                }
                .tweakBoxGlassRow()
                .tweakBoxListRow(vertical: 5)
            }
        }
        .listStyle(.plain)
        .tweakBoxPageStyle()
        .navigationTitle("分享项目")
        .navigationBarTitleDisplayMode(.inline)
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
    /// 删除项目确认：移入回收站保留 7 天，失败时把错误写入 errorMessage。
    func tweakBoxDeleteProjectDialog(_ project: Binding<TweakBoxProject?>,
                                     errorMessage: Binding<String?>? = nil,
                                     onFinish: @escaping () -> Void) -> some View {
        tweakBoxConfirmDialog(
            title: "确认删除项目？",
            message: "项目“%@”将移入回收站保留 7 天，过期后永久删除。"
                .tweakBoxFormat(project.wrappedValue?.name ?? ""),
            confirmTitle: "删除", destructive: true,
            isPresented: Binding(get: { project.wrappedValue != nil },
                                 set: { if !$0 { project.wrappedValue = nil } })) {
            if let target = project.wrappedValue,
               let error = TweakBoxProjectStore.moveToTrash(target) {
                errorMessage?.wrappedValue = error.localizedDescription
            }
            project.wrappedValue = nil
            onFinish()
        }
    }
}
