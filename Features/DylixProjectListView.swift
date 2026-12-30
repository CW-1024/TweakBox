// 项目列表与全部项目、回收站、创建、导入、分享。

import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 项目 Tab 列表。导航 path 由 DylixProjectsTabView 持有。
struct DylixProjectListView: View {
    @Binding var path: NavigationPath
    @State private var projects: [DylixProject] = []
    @State private var searchText = ""
    @State private var showCreate = false
    @State private var showFileImport = false
    @State private var importer = DylixCompilerController()
    @State private var projectToDelete: DylixProject?
    @State private var projectToRename: DylixProject?
    @State private var renameText = ""
    @State private var errorMessage: String?

    private var visibleProjects: [DylixProject] {
        guard !searchText.isEmpty else { return projects }
        return projects.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
    }

    var body: some View {
        List {
            if projects.isEmpty {
                DylixEmptyState(icon: "shippingbox", title: "还没有项目",
                                detail: "点右上角 + 创建或导入第一个插件。")
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets())
            } else {
                ForEach(visibleProjects) { project in
                    DylixProjectRow(project: project)
                        .contentShape(Rectangle())
                        .onTapGesture { path.append(DylixProjectDestination.workspace(project)) }
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 6, leading: DylixTheme.pageInset, bottom: 6, trailing: DylixTheme.pageInset))
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) { projectToDelete = project } label: {
                                Label("删除", systemImage: "trash")
                            }
                            Button { renameText = project.name; projectToRename = project } label: {
                                Label("编辑", systemImage: "pencil")
                            }
                            .tint(.orange)
                            Button { shareProject(project) } label: {
                                Label("分享", systemImage: "square.and.arrow.up")
                            }
                            .tint(DylixTheme.accent)
                        }
                }
            }
        }
        .listStyle(.plain)
        .background(DylixGlassBackground())
        .scrollContentBackground(.hidden)
        .dylixLargeTitle("项目")
        .searchable(text: $searchText, prompt: "搜索项目")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Menu {
                    Button { path.append(DylixProjectDestination.allProjects) } label: {
                        Label("全部项目", systemImage: "list.bullet")
                    }
                    Button { path.append(DylixProjectDestination.trash) } label: {
                        Label("回收站", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 16, weight: .semibold))
                        .dylixGlassBarButton()
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { showCreate = true } label: {
                        Label("创建项目", systemImage: "plus.square")
                    }
                    Button { path.append(DylixProjectDestination.importFiles) } label: {
                        Label("系统文件", systemImage: "doc.badge.plus")
                    }
                    Button { showFileImport = true } label: {
                        Label("从文件管理器选择", systemImage: "folder")
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 17, weight: .semibold))
                        .dylixGlassBarButton()
                }
            }
        }
        .sheet(isPresented: $showCreate) {
            NavigationStack { DylixCreateProjectView { root in
                reload()
                DylixProjectDestination.open(root, in: &path)
            } }
        }
        .sheet(isPresented: $showFileImport) {
            NavigationStack {
                DylixFileManagerView { urls in
                    showFileImport = false
                    importPicked(urls)
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { showFileImport = false }
                    }
                }
            }
        }
        .background(DylixImporterHost(importer: importer) { root in
            reload()
            DylixProjectDestination.open(root, in: &path)
        }.allowsHitTesting(false))
        .dylixConfirmDialog(title: "确认删除项目？",
                            message: "项目“%@”将移入回收站保留 7 天，过期后永久删除。".dylixFormat(projectToDelete?.name ?? ""),
                            confirmTitle: "删除", destructive: true, isPresented: Binding(
                                get: { projectToDelete != nil }, set: { if !$0 { projectToDelete = nil } })) {
            if let project = projectToDelete,
               let error = DylixProjectStore.moveToTrash(project) {
                errorMessage = error.localizedDescription
            }
            projectToDelete = nil
            reload()
        }
        .dylixTextDialog(title: "重命名项目", placeholder: "新项目名称", text: $renameText,
                         confirmTitle: "保存", isPresented: Binding(
                            get: { projectToRename != nil }, set: { if !$0 { projectToRename = nil } })) {
            if let project = projectToRename,
               let error = DylixProjectStore.rename(project, to: renameText) {
                errorMessage = error.localizedDescription
            }
            projectToRename = nil
            reload()
        }
        .dylixMessageDialog(title: "操作未完成", message: errorMessage ?? "", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }))
        .onAppear(perform: reload)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in reload() }
    }

    private func reload() {
        projects = DylixProjectStore.loadProjects()
    }

    /// 从文件 Tab 选中的文件导入：单个压缩包走解压导入，其余按源码导入。
    private func importPicked(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        if urls.count == 1, ["zip", "tar", "gz", "tgz", "bz2", "tbz", "tbz2", "xz", "txz", "7z", "rar"].contains(urls[0].pathExtension.lowercased()) {
            importer.importArchiveURL(urls[0])
        } else {
            importer.import(urls)
        }
    }

    /// 分享项目：源码 ZIP 与完整归档 ZIP 在分享页选择。
    private func shareProject(_ project: DylixProject) {
        path.append(DylixProjectDestination.shareProject(project))
    }
}

// MARK: - 导航目的地

/// 项目 Tab 导航目的地，根视图持有 path 以便工作区打开时管理底栏。
enum DylixProjectDestination: Hashable {
    case workspace(DylixProject)
    case allProjects
    case trash
    case shareProject(DylixProject)
    case importFiles

    @MainActor
    static func open(_ root: String, in path: inout NavigationPath) {
        let url = DylixProjectStore.prepareProjectRoot(URL(fileURLWithPath: root))
        DylixProjectStore.recordRecent(url)
        guard let project = DylixProjectStore.loadProjects().first(where: { $0.root.standardizedFileURL.path == url.path }) else {
            return
        }
        path.append(DylixProjectDestination.workspace(project))
    }
}

// MARK: - 项目行

struct DylixProjectRow: View {
    let project: DylixProject

    var body: some View {
        HStack(spacing: DylixTheme.rowSpacing) {
            Image(systemName: "shippingbox.fill")
                .font(.system(size: 26))
                .foregroundStyle(.white)
                .frame(width: DylixTheme.projectIconBox, height: DylixTheme.projectIconBox)
                .background(DylixTheme.accent)
                .clipShape(RoundedRectangle(cornerRadius: DylixTheme.iconRadius + 3, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(project.name)
                    .font(DylixTheme.titleFont)
                    .foregroundStyle(DylixTheme.primaryText)
                    .lineLimit(1)
                Text(Self.subtitle(for: project))
                    .font(DylixTheme.secondaryFont)
                    .foregroundStyle(DylixTheme.secondaryText)
                    .lineLimit(1)
            }
            Spacer()
            DylixChevron()
        }
        .padding(.horizontal, DylixTheme.cardPadding)
        .padding(.vertical, DylixTheme.cardPadding)
        .background(DylixTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: DylixTheme.cardRadius, style: .continuous))
    }

    static func subtitle(for project: DylixProject) -> String {
        var parts: [String] = []
        if project.isImported { parts.append("导入工程".dylixLocalized) }
        parts.append("%@ 个文件".dylixFormat("\(project.fileCount)"))
        if let date = project.lastSaved {
            parts.append(Self.savedLabel(date))
        } else {
            parts.append("暂无记录".dylixLocalized)
        }
        return parts.joined(separator: " · ")
    }

    /// 保存时间标签： 刚刚 / n 分钟前 / n 小时前 / MM-dd HH:mm.
    static func savedLabel(_ date: Date) -> String {
        let age = Date().timeIntervalSince(date)
        if age < 0 { return Self.dateString(date, withYear: false) }
        if age < 60 { return "刚刚".dylixLocalized }
        if age < 3600 { return "%@分钟前".dylixFormat("\(Int(age / 60))") }
        if age < 86400 { return "%@小时前".dylixFormat("\(Int(age / 3600))") }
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
struct DylixAllProjectsView: View {
    @State private var projects: [DylixProject] = []
    @State private var searchText = ""
    @State private var selection = Set<String>()
    @State private var selectionMode = false
    @State private var showDeleteConfirm = false
    @State private var projectToDelete: DylixProject?
    @State private var errorMessage: String?
    @Binding var path: NavigationPath

    private var visible: [DylixProject] {
        searchText.isEmpty ? projects : projects.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
    }

    var body: some View {
        List(selection: selectionMode ? $selection : .constant(Set<String>())) {
            if visible.isEmpty {
                DylixEmptyState(icon: searchText.isEmpty ? "shippingbox" : "magnifyingglass",
                                title: searchText.isEmpty ? "还没有项目" : "没有匹配的项目")
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets())
            } else {
                ForEach(visible) { project in
                    DylixProjectRow(project: project)
                        .tag(project.id)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 6, leading: DylixTheme.pageInset, bottom: 6, trailing: DylixTheme.pageInset))
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if selectionMode {
                                if selection.contains(project.id) { selection.remove(project.id) }
                                else { selection.insert(project.id) }
                            } else {
                                path.append(DylixProjectDestination.workspace(project))
                            }
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) { projectToDelete = project } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                }
            }
        }
        .listStyle(.plain)
        .dylixPageStyle()
        .navigationTitle("全部项目（%@）".dylixFormat("\(projects.count)"))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "搜索项目")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                HStack(spacing: 16) {
                    Button((selectionMode ? "取消" : "多选").dylixLocalized) {
                        selectionMode.toggle()
                        selection.removeAll()
                    }
                    if !selectionMode {
                        Button("回收站") { path.append(DylixProjectDestination.trash) }
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if selectionMode {
                HStack {
                    Button("全选") { selection = Set(visible.map(\.id)) }
                        .disabled(visible.isEmpty)
                    Spacer()
                    Text("已选 %@ 项".dylixFormat("\(selection.count)"))
                        .font(DylixTheme.secondaryFont)
                        .foregroundStyle(DylixTheme.secondaryText)
                    Spacer()
                    Button("删除（%@）".dylixFormat("\(selection.count)"), role: .destructive) { showDeleteConfirm = true }
                        .disabled(selection.isEmpty)
                }
                .dylixSelectionBar()
            }
        }
        .dylixConfirmDialog(title: "确认删除所选项目？",
                            message: "将删除所选的 %@ 个项目。".dylixFormat("\(selection.count)"),
                            confirmTitle: "删除", destructive: true, isPresented: $showDeleteConfirm) {
            for id in selection {
                if let p = projects.first(where: { $0.id == id }) { _ = DylixProjectStore.moveToTrash(p) }
            }
            selection.removeAll()
            selectionMode = false
            reload()
        }
        .dylixConfirmDialog(title: "确认删除项目？",
                            message: "项目“%@”将移入回收站保留 7 天，过期后永久删除。".dylixFormat(projectToDelete?.name ?? ""),
                            confirmTitle: "删除", destructive: true, isPresented: Binding(
                                get: { projectToDelete != nil }, set: { if !$0 { projectToDelete = nil } })) {
            if let project = projectToDelete { _ = DylixProjectStore.moveToTrash(project) }
            projectToDelete = nil
            reload()
        }
        .onAppear(perform: reload)
    }

    private func reload() { projects = DylixProjectStore.loadProjects() }
}

/// 项目回收站：保留 7 天，左滑恢复。
struct DylixTrashView: View {
    @State private var entries: [(project: DylixProject, deletedAt: Date?, originalName: String, parent: String)] = []
    @State private var errorMessage: String?

    var body: some View {
        List {
            if entries.isEmpty {
                DylixEmptyState(icon: "trash", title: "回收站是空的")
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets())
            } else {
                ForEach(entries, id: \.project.id) { entry in
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(entry.originalName).font(DylixTheme.titleFont)
                            Text("删除于 %@ · 保留 7 天".dylixFormat(entry.deletedAt.map { DylixProjectRow.savedLabel($0) } ?? "未知时间".dylixLocalized))
                                .font(DylixTheme.secondaryFont)
                                .foregroundStyle(DylixTheme.secondaryText)
                        }
                        Spacer()
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button { restore(entry) } label: { Label("恢复", systemImage: "arrow.counterclockwise") }
                            .tint(DylixTheme.accent)
                    }
                }
            }
        }
        .listStyle(.plain)
        .dylixPageStyle()
        .navigationTitle("项目回收站")
        .navigationBarTitleDisplayMode(.inline)
        .dylixMessageDialog(title: "恢复未完成", message: errorMessage ?? "", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }))
        .onAppear { entries = DylixProjectStore.loadTrash() }
    }

    private func restore(_ entry: (project: DylixProject, deletedAt: Date?, originalName: String, parent: String)) {
        if let error = DylixProjectStore.restoreFromTrash(root: entry.project.root, originalName: entry.originalName, parent: entry.parent) {
            errorMessage = error.localizedDescription
        }
        entries = DylixProjectStore.loadTrash()
    }
}

// MARK: - 创建项目

/// 创建项目表单：名称、包标识、作者、版本、目标 Bundle ID，类型可选 Objective-C / Logos / 纯动态库。
struct DylixCreateProjectView: View {
    var onCreated: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = "HelloPocket"
    @State private var package = "com.example.hellopocket"
    @State private var author = "Developer"
    @State private var version = "1.0.0"
    @State private var target = "com.example.target"
    @State private var kind: DylixProjectStore.ProjectKind = .objc
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Section("项目信息") {
                field("项目名称", text: $name)
                field("包标识", text: $package)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                field("作者", text: $author)
                field("版本", text: $version)
                field("目标 Bundle ID", text: $target)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            Section("类型") {
                Picker("类型", selection: $kind) {
                    ForEach(DylixProjectStore.ProjectKind.allCases, id: \.self) { kind in
                        Text(kind.rawValue.dylixLocalized).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
            }
        }
        .dylixPageStyle()
        .navigationTitle("创建项目")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("创建") {
                    switch DylixProjectStore.createProject(name: name, package: package, author: author, version: version, target: target, kind: kind) {
                    case .success(let root):
                        dismiss()
                        onCreated(root.path)
                    case .failure(let error):
                        errorMessage = error.localizedDescription
                    }
                }
            }
        }
        .dylixMessageDialog(title: "创建失败", message: errorMessage ?? "", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }))
    }

    private func field(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(DylixTheme.secondaryFont).foregroundStyle(DylixTheme.secondaryText)
                .accessibilityHidden(true)
            TextField(title, text: text)
                .accessibilityLabel(title)
        }
        .padding(.vertical, 4)
    }
}

// MARK: - 项目导入与接收

struct DylixProjectImportView: View {
    let open: (String) -> Void
    @State private var importer = DylixCompilerController()
    @State private var showArchivePicker = false
    @State private var showSourcePicker = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            Button { showArchivePicker = true } label: {
                Label("选择压缩包", systemImage: "archivebox")
            }
            Button { showSourcePicker = true } label: {
                Label("选择源码及配置文件", systemImage: "doc.on.doc")
            }
            Button { importer.loadDocumentsProject() } label: {
                Label("从 App 内工程目录载入", systemImage: "folder")
            }
        }
        .dylixPageStyle()
        .navigationTitle("导入项目")
        .navigationBarTitleDisplayMode(.inline)
        .background(DylixImporterHost(importer: importer, open: open).allowsHitTesting(false))
        // 两个导入入口分开挂 modifier，取消后立即切换也能弹对选择器。
        .sheet(isPresented: $showArchivePicker) {
            DylixDocumentImportPicker(contentTypes: [.item]) { urls in
                showArchivePicker = false
                guard let url = urls.first else { return }
                importer.importArchiveURL(url)
            } onCancel: {
                showArchivePicker = false
            }
        }
        .sheet(isPresented: $showSourcePicker) {
            DylixDocumentImportPicker(contentTypes: [.item], allowsMultipleSelection: true) { urls in
                showSourcePicker = false
                importer.import(urls)
            } onCancel: {
                showSourcePicker = false
            }
        }
        .dylixMessageDialog(title: "无法读取所选文件", message: errorMessage ?? "", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }))
    }
}

struct DylixImporterHost: UIViewControllerRepresentable {
    let importer: DylixCompilerController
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
struct DylixDocumentImportPicker: UIViewControllerRepresentable {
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

/// 项目 Tab 根视图：持有导航 path 并接好全部目的地。
struct DylixProjectsTabView: View {
    @State private var path = NavigationPath()
    @State private var editorController = DylixEditorController()
    @State private var diagnosticJump: DylixDiagnostic?

    var body: some View {
        NavigationStack(path: $path) {
            DylixProjectListView(path: $path)
                .navigationDestination(for: DylixProjectDestination.self) { destination in
                    switch destination {
                    case .workspace(let project):
                        DylixEditorView(project: project, controller: editorController,
                                        diagnosticJump: $diagnosticJump)
                    case .allProjects:
                        DylixAllProjectsView(path: $path)
                    case .trash:
                        DylixTrashView()
                    case .shareProject(let project):
                        DylixProjectShareView(project: project)
                    case .importFiles:
                        DylixProjectImportView { root in openImported(root) }
                    }
                }
        }
    }

    private func openImported(_ root: String) {
        DylixProjectDestination.open(root, in: &path)
    }
}

/// 分享项目：源码 ZIP / 完整归档 ZIP，压缩后走系统分享面板。
struct DylixProjectShareView: View {
    let project: DylixProject
    @State private var share: DylixShareURLs?
    @State private var working = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            Button { makeShare(sourceOnly: true) } label: {
                Label("分享源码 ZIP", systemImage: "doc.text")
            }
            Button { makeShare(sourceOnly: false) } label: {
                Label("分享完整归档 ZIP", systemImage: "archivebox")
            }
            if working { ProgressView("正在压缩…") }
        }
        .dylixPageStyle()
        .navigationTitle("分享项目")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $share) { DylixShareSheet(items: $0.urls) }
        .dylixMessageDialog(title: "分享失败", message: errorMessage ?? "", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }))
    }

    private func makeShare(sourceOnly: Bool) {
        working = true
        let root = project.root
        let name = project.name
        DispatchQueue.global(qos: .userInitiated).async {
            let files = DylixProjectStore.shareableFiles(at: root, sourceOnly: sourceOnly)
            let destination = FileManager.default.temporaryDirectory
                .appendingPathComponent("\(name).zip")
            try? FileManager.default.removeItem(at: destination)
            // shareableFiles 是扁平文件清单，逐个压会丢目录层级；
            // 完整归档直接压项目根目录，源码包同样压根目录但先剔除清单外文件不现实，
            // 故源码包按清单文件压（保留文件名），完整包压整个目录。
            let ok = sourceOnly
                ? DylixFileZip.makeZip(urls: files, to: destination)
                : DylixFileZip.makeZip(urls: [root], to: destination)
            DispatchQueue.main.async {
                working = false
                if ok { share = DylixShareURLs(urls: [destination]) }
                else { errorMessage = "压缩失败" }
            }
        }
    }
}
