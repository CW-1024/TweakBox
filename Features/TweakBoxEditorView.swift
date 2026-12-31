// TweakBox 项目编辑器：文件标签、代码编辑、构建入口；文件 Tab 文本编辑复用代码视图。
import SwiftUI
import UIKit

/// 编辑器字号：存储值为 0 时用默认 14。
private func tweakBoxCodeFontSize(_ stored: Int) -> CGFloat {
    CGFloat(stored == 0 ? 14 : stored)
}

// MARK: - 编辑器页面

struct TweakBoxEditorView: View {
    @AppStorage("TweakBoxFont") private var editorFontSize = 14
    @AppStorage("TweakBoxEditorHighlight") private var editorHighlight = true
    @AppStorage("TweakBoxEditorAutoIndent") private var editorAutoIndent = true
    @AppStorage("TweakBoxEditorLineNumbers") private var editorLineNumbers = true
    @AppStorage("TweakBoxEditorAutoDraft") private var editorAutoDraft = true
    @AppStorage("TweakBoxEditorBackup") private var editorBackup = true
    let project: TweakBoxProject

    @State private var files: [URL] = []
    @State private var sortNewestFirst = true
    @State private var fileSearch = ""
    @State private var opened: [URL] = []
    @State private var currentFile: URL?
    @State private var text = ""
    @State private var isDirty = false
    @State private var showFindReplace = false
    @State private var showLog = false
    @State private var showBuildResults = false
    @State private var showProjectSettings = false
    @State private var showNewFile = false
    @State private var newFileName = ""
    @State private var showRename = false
    @State private var renameText = ""
    @State private var showDiagnostics = false
    @State private var showBuild = false
    @State private var errorMessage: String?
    @State private var shareItems: TweakBoxShareItems?
    @State private var pendingJump: TweakBoxDiagnostic?
    @State private var showActionsMenu = false
    @State private var menuFile: URL?
    @State private var encoding: TweakBoxTextEncoding = .utf8
    @State private var loadedMTime: Date?
    @State private var showEncodingMenu = false
    @State private var pendingDraft: String?
    @State private var showRestoreDraft = false
    @State private var showConflict = false
    @State private var draftWork: DispatchWorkItem?
    /// 磁盘上已加载/已保存的内容，作草稿基准校验。
    @State private var loadedContent = ""
    /// 关闭标签后下一个文件加载失败：禁止保存，避免空内容覆盖原文件。
    @State private var loadFailed = false

    private var visibleFiles: [URL] {
        var list = files
        if !fileSearch.isEmpty {
            list = list.filter { $0.lastPathComponent.localizedCaseInsensitiveContains(fileSearch) }
        }
        if sortNewestFirst {
            list.sort { modificationDate(of: $0) > modificationDate(of: $1) }
        } else {
            list.sort { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        }
        return list
    }

    var body: some View {
        VStack(spacing: 0) {
            // 打开文件标签页。
            if !opened.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(opened, id: \.self) { file in
                            TweakBoxEditorTab(file: file, isCurrent: file == currentFile,
                                           isDirty: isDirty && file == currentFile) {
                                open(file)
                            } onClose: {
                                close(file)
                            }
                        }
                    }
                    .padding(.horizontal, TweakBoxTheme.pageInset)
                }
                .frame(height: 40)
            }
            if let current = currentFile {
                TweakBoxCodeTextView(text: $text, onChange: {
                                      guard !loadFailed else { return }
                                      isDirty = true; scheduleDraft()
                                  },
                                  fontSize: tweakBoxCodeFontSize(editorFontSize),
                                  pendingJump: pendingJump,
                                  highlight: editorHighlight,
                                  autoIndent: editorAutoIndent,
                                  showLineNumbers: editorLineNumbers)
                statusBar(for: current)
            } else {
                // 文件列表兼作空状态。
                fileList
            }
        }
        .background(TweakBoxGlassBackground())
        .tweakBoxGlassNavigationBar()
        .navigationTitle(currentFile?.lastPathComponent ?? project.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { showLog = true } label: {
                    Image(systemName: "scroll").tweakBoxGlassBarButton()
                }
                .accessibilityLabel("构建日志")
                Button {
                    if save() { showBuild = true }
                } label: {
                    Image(systemName: "hammer").tweakBoxGlassBarButton()
                }
                .accessibilityLabel("构建")
                Button { showActionsMenu = true } label: {
                    Image(systemName: "ellipsis").tweakBoxGlassBarButton()
                }
                .accessibilityLabel("工程操作")
            }
        }
        .fullScreenCover(isPresented: $showFindReplace) {
            NavigationStack {
                TweakBoxFindReplaceView(text: $text, onChanged: {
                    guard !loadFailed else { return }
                    isDirty = true; scheduleDraft()
                })
            }
        }
        .fullScreenCover(isPresented: $showLog) {
            NavigationStack { TweakBoxLogView(project: project) }
        }
        .fullScreenCover(isPresented: $showBuildResults) {
            NavigationStack { TweakBoxBuildResultsView(project: project) }
        }
        .fullScreenCover(isPresented: $showProjectSettings) {
            NavigationStack { TweakBoxProjectSettingsView(project: project) }
        }
        .fullScreenCover(isPresented: $showDiagnostics) {
            NavigationStack { TweakBoxDiagnosticsView(project: project) { jumpToDiagnostic($0) } }
        }
        .fullScreenCover(isPresented: $showBuild) {
            NavigationStack { TweakBoxProjectBuildSheet(project: project) }
        }
        .tweakBoxTextDialog(title: "新建文件", placeholder: "文件名，如 Tweak.m", text: $newFileName,
                         confirmTitle: "创建", isPresented: $showNewFile) { createFile() }
        .tweakBoxTextDialog(title: "重命名当前文件", placeholder: "新文件名", text: $renameText,
                         confirmTitle: "保存", isPresented: $showRename) { renameCurrentFile() }
        .tweakBoxMessageDialog(title: "操作未完成", message: $errorMessage)
        .tweakBoxGlassMenu(isPresented: $showEncodingMenu, title: "编码", items:
            TweakBoxTextEncoding.allCases.map { option in
                TweakBoxGlassMenuItem(option.rawValue, icon: "character",
                                      selected: option.kind == encoding.kind) {
                    switchEncoding(to: option)
                }
            })
        .tweakBoxConfirmDialog(title: "恢复未保存草稿？",
                               message: "检测到上次未保存的草稿，恢复后将覆盖当前内容。",
                               confirmTitle: "恢复", isPresented: $showRestoreDraft,
                               onCancel: {
                                   // 取消恢复即丢弃草稿，避免每次打开反复提示。
                                   if let file = currentFile { TweakBoxEditorStore.clearDraft(for: file) }
                                   pendingDraft = nil
                               }) {
            if let draft = pendingDraft {
                text = draft; isDirty = true; scheduleDraft()
            }
            pendingDraft = nil
        }
        .tweakBoxConfirmDialog(title: "文件已被外部修改",
                               message: "保存将覆盖外部修改，确定继续？",
                               confirmTitle: "覆盖保存", destructive: true,
                               isPresented: $showConflict) { _ = save(force: true) }
        .tweakBoxGlassMenu(isPresented: Binding(
            get: { menuFile != nil }, set: { if !$0 { menuFile = nil } }),
            title: menuFile?.lastPathComponent ?? "",
            items: menuFile.map { file in
                [
                    TweakBoxGlassMenuItem("打开", icon: "doc.text") { open(file) },
                    TweakBoxGlassMenuItem("分享当前源码", icon: "square.and.arrow.up") {
                        if file == currentFile, isDirty, !save() { return }
                        shareItems = TweakBoxShareItems(items: [file])
                    },
                ]
            } ?? [])
        .tweakBoxGlassMenu(isPresented: $showActionsMenu, title: "工程操作", items: [
            TweakBoxGlassMenuItem("新建文件", icon: "doc.badge.plus") {
                newFileName = ""; showNewFile = true
            },
            TweakBoxGlassMenuItem("重命名当前文件", icon: "pencil",
                                  disabled: currentFile == nil) {
                renameText = currentFile?.lastPathComponent ?? ""; showRename = true
            },
            TweakBoxGlassMenuItem("项目设置", icon: "gearshape") { showProjectSettings = true },
            TweakBoxGlassMenuItem("构建诊断", icon: "stethoscope") { showDiagnostics = true },
            TweakBoxGlassMenuItem("查找与替换", icon: "magnifyingglass",
                                  disabled: currentFile == nil || loadFailed) { showFindReplace = true },
            TweakBoxGlassMenuItem("分享当前源码", icon: "square.and.arrow.up",
                                  disabled: currentFile == nil,
                                  separatorBefore: true) { shareCurrentSource() },
            TweakBoxGlassMenuItem("分享构建结果", icon: "shippingbox") { showBuildResults = true },
        ])
        .sheet(item: $shareItems) { items in
            TweakBoxShareSheet(items: items.items)
        }
        .onAppear { reloadFiles() }
        .onDisappear { _ = save() }
    }

    // MARK: - 文件列表

    private var fileList: some View {
        VStack(spacing: 0) {
            Picker("排序", selection: $sortNewestFirst) {
                Text("最近修改").tag(true)
                Text("名称 A–Z").tag(false)
            }
            .pickerStyle(.segmented)
            .tweakBoxGlassSegmented()
            .padding(.horizontal, TweakBoxTheme.pageInset)
            .padding(.top, TweakBoxTheme.pageInset)
            .padding(.bottom, 8)
            TweakBoxGlassSearchBar(text: $fileSearch, prompt: "搜索文件")
                .padding(.horizontal, TweakBoxTheme.pageInset)
                .padding(.bottom, 8)
            List {
                if visibleFiles.isEmpty {
                    TweakBoxEmptyState(icon: fileSearch.isEmpty ? "doc" : "magnifyingglass",
                                    title: fileSearch.isEmpty ? "项目里还没有文件" : "没有匹配的文件")
                        .tweakBoxListRow()
                }
                ForEach(visibleFiles, id: \.self) { file in
                    HStack(spacing: 12) {
                        TweakBoxGlassFileIcon(path: file.path, size: 38)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(file.lastPathComponent).font(TweakBoxTheme.bodyFont)
                            Text(Self.fileDetail(file))
                                .font(TweakBoxTheme.secondaryFont)
                                .foregroundStyle(TweakBoxTheme.secondaryText)
                        }
                        Spacer()
                        TweakBoxChevron()
                    }
                    .tweakBoxGlassRow()
                    .tweakBoxListRow(insets: EdgeInsets(top: 5, leading: TweakBoxTheme.pageInset,
                                                         bottom: 5, trailing: TweakBoxTheme.pageInset))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        guard menuFile == nil,
                              !TweakBoxLongPressSuppressor.consume() else { return }
                        open(file)
                    }
                    .tweakBoxLongPress { menuFile = file }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }

    private func statusBar(for file: URL) -> some View {
        HStack {
            Text(file.lastPathComponent)
                .font(TweakBoxTheme.secondaryFont)
            Spacer()
            Button(encoding.rawValue) { showEncodingMenu = true }
                .tweakBoxGlassBarTextButton()
            Text(isDirty ? "未保存".tweakBoxLocalized : TweakBoxProjectRow.savedLabel(modificationDate(of: file)))
                .font(TweakBoxTheme.secondaryFont)
                .foregroundStyle(TweakBoxTheme.secondaryText)
            Button((isDirty ? "保存" : "已保存").tweakBoxLocalized) { _ = save() }
                .tweakBoxGlassBarTextButton(prominent: true)
                .disabled(!isDirty || loadFailed)
        }
        .padding(.horizontal, TweakBoxTheme.pageInset)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial)
    }

    // MARK: - 文件操作

    private func reloadFiles() {
        let root = project.root
        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey]) else { return }
            var found: [URL] = []
            for case let url as URL in enumerator {
                let values = try? url.resourceValues(forKeys: [.isDirectoryKey])
                // 隐藏目录（.git 等）不展开；隐藏配置文件（.clang-format 等）可编辑。
                if values?.isDirectory == true {
                    if url.lastPathComponent.hasPrefix(".") { enumerator.skipDescendants() }
                } else if url.lastPathComponent != ".DS_Store" {
                    found.append(url)
                }
            }
            DispatchQueue.main.async { files = found }
        }
    }

    private func modificationDate(of url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }

    static func fileDetail(_ file: URL) -> String {
        let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let size = ByteCountFormatter.string(fromByteCount: Int64(values?.fileSize ?? 0),
                                             countStyle: .file)
        return "\(size) · \(TweakBoxProjectRow.savedLabel(values?.contentModificationDate ?? Date()))"
    }

    private func open(_ file: URL) {
        if !save() { return }
        // 二进制拦截：扩展名、NUL 字节、可打印比例任一命中都不进文本编辑，
        // 避免把 dylib/图片等按 GB18030 硬解后保存损坏原文件。
        if let data = try? Data(contentsOf: file),
           !TweakBoxTextEncoding.looksBinary(data, pathExtension: file.pathExtension),
           let (detected, content) = TweakBoxTextEncoding.detect(data) {
            currentFile = file
            encoding = detected
            loadedMTime = modificationDate(of: file)
            text = content
            loadedContent = content
            loadFailed = false
            isDirty = false
            if !opened.contains(file) { opened.append(file) }
            TweakBoxProjectStore.recordRecent(project.root)
            if editorAutoDraft,
               let draft = TweakBoxEditorStore.loadDraft(for: file, currentContent: content),
               draft != content {
                pendingDraft = draft
                showRestoreDraft = true
            }
        } else {
            errorMessage = "无法以文本打开“%@”。".tweakBoxFormat(file.lastPathComponent)
        }
    }

    /// 草稿自动保存：停顿 2 秒后写入沙盒，不动原文件；
    /// 连同磁盘基准内容一起存，恢复时校验文件没被外部改过。
    private func scheduleDraft() {
        guard editorAutoDraft, let file = currentFile, !loadFailed else { return }
        draftWork?.cancel()
        let snapshot = text
        let baseline = loadedContent
        let work = DispatchWorkItem {
            TweakBoxEditorStore.saveDraft(snapshot, for: file, baseline: baseline)
        }
        draftWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }

    /// 手动切换编码：按新编码重新解码原文件（未保存修改会先保存），
    /// BOM 与字节序按文件实际字节保留，保存往返不翻转。
    private func switchEncoding(to option: TweakBoxTextEncoding) {
        guard let file = currentFile, option.kind != encoding.kind else { return }
        if isDirty, !save() { return }
        guard let data = try? Data(contentsOf: file) else {
            errorMessage = "无法以文本打开“%@”。".tweakBoxFormat(file.lastPathComponent)
            return
        }
        let variant = TweakBoxTextEncoding.variant(for: option.kind, in: data)
        guard let content = variant.decode(data) else {
            errorMessage = "无法以文本打开“%@”。".tweakBoxFormat(file.lastPathComponent)
            return
        }
        encoding = variant
        text = content
        loadedContent = content
        loadFailed = false
        isDirty = false
        loadedMTime = modificationDate(of: file)
    }

    private func close(_ file: URL) {
        if file == currentFile, !save() { return }
        opened.removeAll { $0 == file }
        if currentFile == file {
            currentFile = opened.last
            if let next = currentFile, let data = try? Data(contentsOf: next),
               !TweakBoxTextEncoding.looksBinary(data, pathExtension: next.pathExtension),
               let (detected, content) = TweakBoxTextEncoding.detect(data) {
                encoding = detected
                loadedMTime = modificationDate(of: next)
                text = content
                loadedContent = content
                loadFailed = false
                isDirty = false
            } else if currentFile != nil {
                // 下一个标签加载失败：内容清空但禁止保存，
                // 防止编辑后把空内容写回覆盖原文件。
                text = ""
                loadedContent = ""
                loadFailed = true
                isDirty = false
                errorMessage = "无法以文本打开“%@”。".tweakBoxFormat(
                    currentFile?.lastPathComponent ?? "")
            } else {
                text = ""
                loadedContent = ""
                loadFailed = false
                isDirty = false
            }
        }
    }

    /// 保存当前文件；失败返回 false，调用方据此阻止切换。
    @discardableResult
    private func save(force: Bool = false) -> Bool {
        // 加载失败的文件禁止写回；返回 true 让切换/关闭不被卡住，
        // 磁盘原文件保持不变。
        if loadFailed { return true }
        guard let file = currentFile, isDirty else { return true }
        // 冲突检测：打开后文件被外部改过，先确认再覆盖。
        if !force, let loaded = loadedMTime,
           modificationDate(of: file) > loaded.addingTimeInterval(1) {
            showConflict = true
            return false
        }
        guard let data = encoding.encode(text) else {
            errorMessage = "无法以文本打开“%@”。".tweakBoxFormat(file.lastPathComponent)
            return false
        }
        do {
            if editorBackup { TweakBoxEditorStore.backup(file) }
            try data.write(to: file, options: .atomic)
            isDirty = false
            loadedContent = text
            loadedMTime = modificationDate(of: file)
            // 取消待写草稿再清草稿，否则停顿计时到点会把已保存内容
            // 重新写成草稿，下次打开误提示恢复。
            draftWork?.cancel()
            draftWork = nil
            TweakBoxEditorStore.clearDraft(for: file)
            TweakBoxProjectStore.markSaved(project.root)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    private func createFile() {
        let name = newFileName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains("/"), !name.contains("\\") else {
            errorMessage = "请输入有效文件名。"
            return
        }
        let url = project.root.appendingPathComponent(name)
        guard !FileManager.default.fileExists(atPath: url.path) else {
            errorMessage = "同名文件已存在，请使用其他名称。"
            return
        }
        do {
            try "".write(to: url, atomically: true, encoding: .utf8)
            TweakBoxProjectStore.markSaved(project.root)
            reloadFiles()
            open(url)
        } catch { errorMessage = error.localizedDescription }
    }

    private func renameCurrentFile() {
        guard let file = currentFile else { return }
        let name = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains("/"), !name.contains("\\"),
              name != "TweakBox.json", name != "control" else {
            errorMessage = "此配置使用固定文件名，请保留名称并编辑内容。"
            return
        }
        let dest = file.deletingLastPathComponent().appendingPathComponent(name)
        let caseOnly = name.lowercased() == file.lastPathComponent.lowercased()
            && name != file.lastPathComponent
        guard caseOnly || !FileManager.default.fileExists(atPath: dest.path) else {
            errorMessage = "同名文件已存在，请使用其他名称。"
            return
        }
        do {
            // 配置里引用的路径（sources / forcedIncludes / prefixHeader）
            // 随文件一起改名，失败回滚。
            let oldRelative = file.path.replacingOccurrences(of: project.root.path + "/", with: "")
            // 子目录文件重命名保留目录前缀，manifest 里写完整相对路径，
            // 不能只写文件名导致 sources 指向不存在的根目录文件。
            let relativeDirectory = (oldRelative as NSString).deletingLastPathComponent
            let newRelative = relativeDirectory.isEmpty
                ? name : relativeDirectory + "/" + name
            let manifestURL = project.root.appendingPathComponent("TweakBox.json")
            var config = TweakBoxProjectStore.manifest(at: project.root)
            var changed = false
            for key in ["sources", "forcedIncludes"] {
                if let paths = config[key] as? [String] {
                    if paths.contains(oldRelative) { changed = true }
                    config[key] = paths.map { $0 == oldRelative ? newRelative : $0 }
                }
            }
            if (config["prefixHeader"] as? String) == oldRelative {
                changed = true
                config["prefixHeader"] = newRelative
            }
            let oldManifest = try? Data(contentsOf: manifestURL)
            if caseOnly {
                // 只改大小写经临时名中转，大小写不敏感文件系统上才生效。
                let staging = file.deletingLastPathComponent()
                    .appendingPathComponent(".tweakbox-rename-\(UUID().uuidString)")
                try FileManager.default.moveItem(at: file, to: staging)
                do {
                    try FileManager.default.moveItem(at: staging, to: dest)
                } catch {
                    try? FileManager.default.moveItem(at: staging, to: file)
                    throw error
                }
            } else {
                try FileManager.default.moveItem(at: file, to: dest)
            }
            if changed {
                do {
                    try TweakBoxProjectStore.writeManifest(config, at: project.root)
                } catch {
                    try? FileManager.default.moveItem(at: dest, to: file)
                    if let old = oldManifest { try? old.write(to: manifestURL) }
                    throw error
                }
            }
            TweakBoxProjectStore.markSaved(project.root)
            opened = opened.map { $0 == file ? dest : $0 }
            currentFile = dest
            // 保留内存内容与未保存状态，不按 UTF-8 重读覆盖
            // （非 UTF-8 或有未保存修改时重读会丢内容）。
            loadedMTime = modificationDate(of: dest)
            TweakBoxEditorStore.clearDraft(for: file)
            if isDirty { scheduleDraft() }
            reloadFiles()
        } catch { errorMessage = error.localizedDescription }
    }

    private func shareCurrentSource() {
        guard let file = currentFile, !loadFailed else { return }
        // 保存失败不分享旧版本冒充当前内容。
        guard save() else { return }
        shareItems = TweakBoxShareItems(items: [file])
    }

    /// 跳到诊断处：打开项目内文件，光标定位到行/列（UTF-8 字节转 UTF-16 偏移）。
    private func jumpToDiagnostic(_ diagnostic: TweakBoxDiagnostic) {
        guard !diagnostic.file.isEmpty else { return }
        let url = project.root.appendingPathComponent(diagnostic.file)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        open(url)
        // 偏移换算在代码文本视图里按待跳转诊断处理。
        pendingJump = diagnostic
    }
}

// MARK: - 分享内容

/// 分享内容包装，供 sheet(item:) 驱动。
struct TweakBoxShareItems: Identifiable {
    let id = UUID()
    let items: [Any]
}

// MARK: - 编辑器标签

struct TweakBoxEditorTab: View {
    let file: URL
    let isCurrent: Bool
    let isDirty: Bool
    var onSelect: () -> Void
    var onClose: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: TweakBoxTheme.fileSymbol(for: file.path))
                .font(.system(size: 11))
                .foregroundStyle(TweakBoxTheme.fileColor(for: file.path))
            Text(file.lastPathComponent)
                .font(TweakBoxTheme.secondaryFont)
                .lineLimit(1)
            if isDirty {
                Circle().fill(TweakBoxTheme.accent).frame(width: 6, height: 6)
            }
            Button(action: onClose) {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .foregroundStyle(isCurrent ? TweakBoxTheme.accent : TweakBoxTheme.secondaryText)
        .background(isCurrent ? TweakBoxTheme.accent.opacity(0.12) : Color.clear)
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(
            isCurrent ? TweakBoxTheme.accent.opacity(0.35) : Color.primary.opacity(0.10),
            lineWidth: 0.8))
        .onTapGesture(perform: onSelect)
    }
}

// MARK: - 代码文本视图（行号栏）

/// SwiftUI 包装的 UITextView，带随滚动的行号栏，等宽纯文本。
struct TweakBoxCodeTextView: UIViewRepresentable {
    @Binding var text: String
    var onChange: () -> Void
    var fontSize: CGFloat
    /// 待跳转的诊断，下次布局后定位光标。
    var pendingJump: TweakBoxDiagnostic? = nil
    /// 语法高亮、自动缩进、行号开关（设置里控制）。
    var highlight: Bool = true
    var autoIndent: Bool = true
    var showLineNumbers: Bool = true

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.showsVerticalScrollIndicator = true
        scroll.backgroundColor = .clear
        let gutter = UILabel()
        gutter.backgroundColor = UIColor.secondarySystemBackground.withAlphaComponent(0.55)
        gutter.numberOfLines = 0
        gutter.font = .monospacedSystemFont(ofSize: fontSize, weight: .regular)
        gutter.textColor = .secondaryLabel
        gutter.textAlignment = .right
        gutter.translatesAutoresizingMaskIntoConstraints = false
        let textView = UITextView()
        textView.font = .monospacedSystemFont(ofSize: fontSize, weight: .regular)
        textView.autocapitalizationType = .none
        textView.autocorrectionType = .no
        textView.smartQuotesType = .no
        textView.smartDashesType = .no
        // 外层 UIScrollView 负责滚动；文本视图按内容撑高，行号栏随之增长。
        textView.isScrollEnabled = false
        textView.backgroundColor = .clear
        textView.tintColor = TweakBoxTheme.accentUIColor
        textView.inputAccessoryView = context.coordinator.makeAccessoryBar()
        textView.delegate = context.coordinator
        textView.translatesAutoresizingMaskIntoConstraints = false
        textView.textContainerInset = UIEdgeInsets(top: 12, left: 8, bottom: 12, right: 12)
        textView.textContainer.lineFragmentPadding = 0
        let stack = UIStackView(arrangedSubviews: [gutter, textView])
        stack.axis = .horizontal
        stack.spacing = 8
        stack.alignment = .top
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: scroll.topAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.bottomAnchor),
            stack.widthAnchor.constraint(equalTo: scroll.widthAnchor),
        ])
        let gutterWidth = gutter.widthAnchor.constraint(equalToConstant: 44)
        gutterWidth.isActive = true
        context.coordinator.gutterWidth = gutterWidth
        context.coordinator.gutter = gutter
        context.coordinator.textView = textView
        return scroll
    }

    func updateUIView(_ scroll: UIScrollView, context: Context) {
        let coordinator = context.coordinator
        if let textView = coordinator.textView {
            if textView.font?.pointSize != fontSize {
                let font = UIFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
                textView.font = font
                coordinator.gutter?.font = font
            }
            if textView.text != text {
                textView.text = text
                coordinator.updateGutter()
                coordinator.scheduleHighlight()
            }
            coordinator.gutter?.isHidden = !showLineNumbers
            coordinator.gutterWidth?.constant = showLineNumbers ? 44 : 0
        }
        // 同一诊断只跳一次（updateUIView 会频繁重跑）。
        if let jump = pendingJump, coordinator.lastJumped != jump {
            coordinator.lastJumped = jump
            coordinator.jump(to: jump)
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: TweakBoxCodeTextView
        var lastJumped: TweakBoxDiagnostic?
        weak var gutter: UILabel?
        weak var textView: UITextView?
        var gutterWidth: NSLayoutConstraint?
        private var lastLineCount = -1
        private var highlightWork: DispatchWorkItem?
        private var bracketRanges: [NSRange] = []

        init(_ parent: TweakBoxCodeTextView) { self.parent = parent }

        /// 键盘附件栏：毛玻璃底，常用符号一键插入，撤销/重做。
        func makeAccessoryBar() -> UIToolbar {
            let bar = UIToolbar()
            bar.barStyle = .default
            bar.isTranslucent = true
            bar.tintColor = TweakBoxTheme.accentUIColor
            // 玻璃胶囊感附件栏：去系统底图，毛玻璃透出键盘上方内容。
            bar.setBackgroundImage(UIImage(), forToolbarPosition: .any, barMetrics: .default)
            bar.setShadowImage(UIImage(), forToolbarPosition: .any)
            bar.backgroundColor = UIColor.secondarySystemBackground.withAlphaComponent(0.55)
            func symbol(_ title: String, _ insert: String) -> UIBarButtonItem {
                let item = UIBarButtonItem(title: title, style: .plain,
                                           target: self, action: #selector(insertSymbol(_:)))
                item.accessibilityValue = insert
                return item
            }
            bar.items = [
                UIBarButtonItem(image: UIImage(systemName: "arrow.uturn.backward"),
                                style: .plain, target: self, action: #selector(undoEdit)),
                UIBarButtonItem(image: UIImage(systemName: "arrow.uturn.forward"),
                                style: .plain, target: self, action: #selector(redoEdit)),
                .flexibleSpace(),
                symbol("Tab", "\t"), symbol("{ }", "{}"), symbol("( )", "()"),
                symbol("[ ]", "[]"), symbol("\" \"", "\"\""), symbol(";", ";"),
                symbol(":", ":"), symbol(".", "."),
                .flexibleSpace(),
                UIBarButtonItem(image: UIImage(systemName: "keyboard.chevron.compact.down"),
                                style: .plain, target: self, action: #selector(dismissKeyboard)),
            ]
            bar.sizeToFit()
            return bar
        }

        @objc private func insertSymbol(_ sender: UIBarButtonItem) {
            guard let textView, let insert = sender.accessibilityValue else { return }
            textView.insertText(insert)
            // 成对符号把光标放回中间。
            if insert.count == 2 {
                let at = textView.selectedRange.location
                textView.selectedRange = NSRange(location: max(0, at - 1), length: 0)
            }
        }

        @objc private func undoEdit() { textView?.undoManager?.undo() }
        @objc private func redoEdit() { textView?.undoManager?.redo() }
        @objc private func dismissKeyboard() { textView?.resignFirstResponder() }

        func textViewDidChange(_ textView: UITextView) {
            parent.text = textView.text
            updateGutter()
            scheduleHighlight()
            parent.onChange()
        }

        /// 自动缩进：回车沿用当前行缩进，行尾是 { 时再加一级。
        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange,
                      replacementText replacement: String) -> Bool {
            guard parent.autoIndent, replacement == "\n" else { return true }
            let ns = textView.text as NSString
            let lineStart = ns.range(of: "\n", options: .backwards,
                                     range: NSRange(location: 0, length: range.location)).location
            let start = lineStart == NSNotFound ? 0 : lineStart + 1
            let line = ns.substring(with: NSRange(location: start, length: range.location - start))
            var indent = String(line.prefix { $0 == " " || $0 == "\t" })
            if line.trimmingCharacters(in: .whitespaces).hasSuffix("{") { indent += "    " }
            textView.insertText("\n" + indent)
            return false
        }

        /// 括号匹配：光标旁括号与配对括号同时标底色。
        func textViewDidChangeSelection(_ textView: UITextView) {
            let storage = textView.textStorage
            for old in bracketRanges where NSMaxRange(old) <= storage.length {
                storage.removeAttribute(.backgroundColor, range: old)
            }
            bracketRanges = []
            let ns = textView.text as NSString
            let pairs: [unichar: unichar] = [40: 41, 41: 40, 91: 93, 93: 91, 123: 125, 125: 123]
            let cursor = textView.selectedRange.location
            for at in [cursor - 1, cursor] where at >= 0 && at < ns.length {
                let ch = ns.character(at: at)
                guard let mate = pairs[ch] else { continue }
                let opening: Set<unichar> = [40, 91, 123]
                let step = opening.contains(ch) ? 1 : -1
                var depth = 0
                var i = at
                while i >= 0 && i < ns.length {
                    let c = ns.character(at: i)
                    if c == ch { depth += 1 }
                    if c == mate {
                        depth -= 1
                        if depth == 0 {
                            let color = UIColor.systemBlue.withAlphaComponent(0.25)
                            for r in [NSRange(location: at, length: 1), NSRange(location: i, length: 1)] {
                                storage.addAttribute(.backgroundColor, value: color, range: r)
                                bracketRanges.append(r)
                            }
                            return
                        }
                    }
                    i += step
                }
                return
            }
        }

        /// 语法高亮：防抖后整篇正则着色，保留光标；大文件跳过防卡。
        func scheduleHighlight() {
            highlightWork?.cancel()
            guard parent.highlight else { return }
            let work = DispatchWorkItem { [weak self] in self?.applyHighlight() }
            highlightWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
        }

        private func applyHighlight() {
            guard let textView, parent.highlight else { return }
            let text = textView.text ?? ""
            guard text.utf8.count <= 512 * 1024 else { return }
            let selected = textView.selectedRange
            let font = UIFont.monospacedSystemFont(ofSize: parent.fontSize, weight: .regular)
            let attributed = NSMutableAttributedString(
                string: text, attributes: [.font: font, .foregroundColor: UIColor.label])
            let full = NSRange(location: 0, length: attributed.length)
            func paint(_ pattern: String, _ color: UIColor) {
                guard let regex = try? NSRegularExpression(pattern: pattern) else { return }
                for match in regex.matches(in: text, range: full) {
                    attributed.addAttribute(.foregroundColor, value: color, range: match.range)
                }
            }
            // 顺序：数字、关键字、Logos 指令、预处理、字符串、注释（后者覆盖前者）。
            paint("\\b\\d[\\w.]*\\b", .systemOrange)
            paint("\\b(import|struct|class|enum|extension|func|var|let|return|if|else|for|while|switch|case|guard|self|nil|true|false|void|int|BOOL|id|static|const|@interface|@implementation|@end|@property|@synthesize|@autoreleasepool)\\b", .systemPurple)
            paint("%(hook|end|orig|new|ctor|group|init|log|c)\\b", .systemPink)
            paint("(?m)^\\s*#\\w+.*$", .systemTeal)
            paint("\"(?:\\\\.|[^\"\\\\])*\"", .systemRed)
            paint("//[^\n]*", .secondaryLabel)
            paint("/\\*[\\s\\S]*?\\*/", .secondaryLabel)
            textView.attributedText = attributed
            textView.selectedRange = selected
            bracketRanges = []
        }

        /// 增量行号：行数没变不重建，大文件按键不卡。
        func updateGutter() {
            guard let textView else { return }
            var lines = 1
            for byte in textView.text.utf8 where byte == 10 { lines += 1 }
            guard lines != lastLineCount else { return }
            lastLineCount = lines
            gutter?.text = (1...lines).map(String.init).joined(separator: "\n")
        }

        /// Clang 列号按 UTF-8 字节计，UITextView 按 UTF-16 单元计。
        func jump(to diagnostic: TweakBoxDiagnostic) {
            guard let textView else { return }
            let text = textView.text ?? ""
            let offset = TweakBoxEditorView.utf16Offset(in: text, line: diagnostic.line, column: diagnostic.column)
            let range = NSRange(location: min(offset, (text as NSString).length), length: 0)
            textView.selectedRange = range
            textView.scrollRangeToVisible(range)
        }
    }
}

extension TweakBoxEditorView {
    /// 诊断位置换算：逐行走，再按列消费 UTF-8 字节。
    static func utf16Offset(in text: String, line: Int, column: Int) -> Int {
        let ns = text as NSString
        var row = 1
        var at = 0
        while at < ns.length && row < line {
            if ns.character(at: at) == 10 { row += 1 }  // "\n"
            at += 1
        }
        var remaining = column > 0 ? column - 1 : 0
        while at < ns.length && remaining > 0 && ns.character(at: at) != 10 {
            let c = ns.character(at: at)
            var width = 1
            var bytes = c < 0x80 ? 1 : c < 0x800 ? 2 : 3
            if CFStringIsSurrogateHighCharacter(c), at + 1 < ns.length,
               CFStringIsSurrogateLowCharacter(ns.character(at: at + 1)) {
                width = 2; bytes = 4
            }
            if remaining < bytes { break }
            remaining -= bytes
            at += width
        }
        return at
    }
}

// MARK: - 查找替换

/// 查找下一个、替换并查找下一个、全部替换三种模式。
struct TweakBoxFindReplaceView: View {
    @Binding var text: String
    /// 内容被替换后回调一次：调用方置脏并安排草稿。
    var onChanged: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var replacement = ""
    @State private var message: String?
    @State private var searchOffset = 0

    var body: some View {
        Form {
            Section {
                TextField("查找", text: $query).tweakBoxGlassField()
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("替换为", text: $replacement).tweakBoxGlassField()
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            Section {
                TweakBoxGlassActionRow("查找下一个", icon: "magnifyingglass") { findNext() }
                TweakBoxGlassActionRow("替换并查找下一个", icon: "arrow.2.squarepath") { replaceAndFindNext() }
                TweakBoxGlassActionRow("全部替换", icon: "arrow.triangle.2.circlepath") { replaceAll() }
            }
            if let message {
                Section { Text(message.tweakBoxLocalized).font(TweakBoxTheme.secondaryFont).foregroundStyle(TweakBoxTheme.secondaryText) }
            }
        }
        .tweakBoxPageStyle()
        .navigationTitle("查找与替换")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("完成") { dismiss() }.tweakBoxGlassBarTextButton(prominent: true)
            }
        }
    }

    /// 从当前位置向后找下一个匹配；找不到时重置位置并提示。
    private func nextMatch() -> NSRange? {
        let ns = text as NSString
        let start = min(searchOffset, ns.length)
        let range = ns.range(of: query, options: [],
                             range: NSRange(location: start, length: ns.length - start))
        guard range.location != NSNotFound else {
            searchOffset = 0
            message = "没有匹配内容。"
            return nil
        }
        return range
    }

    private func findNext() {
        guard !query.isEmpty, let range = nextMatch() else { return }
        searchOffset = range.location + range.length
        message = "找到第 %@ 个字符处。".tweakBoxFormat("\(range.location + 1)")
    }

    private func replaceAndFindNext() {
        guard !query.isEmpty, let range = nextMatch() else { return }
        text = (text as NSString).replacingCharacters(in: range, with: replacement)
        onChanged()
        searchOffset = range.location + (replacement as NSString).length
        message = "已替换 1 处。"
    }

    private func replaceAll() {
        guard !query.isEmpty else { return }
        let count = text.components(separatedBy: query).count - 1
        guard count > 0 else { message = "没有匹配内容。"; return }
        text = text.replacingOccurrences(of: query, with: replacement)
        onChanged()
        message = "已替换 %@ 处，可在编辑工具中撤销。".tweakBoxFormat("\(count)")
    }
}

// MARK: - 构建面板

private struct TweakBoxProjectBuildSheet: View {
    let project: TweakBoxProject
    @Environment(\.dismiss) private var dismiss
    @State private var compiler = TweakBoxCompiler()
    @State private var started = false
    @State private var building = true
    @State private var status = "准备构建…"
    @State private var progress = 0.0
    @State private var hasOutput = false
    @State private var cancelling = false

    var body: some View {
        List {
            Section(project.name) {
                if building { ProgressView(value: progress).tweakBoxGlassProgress() }
                Text(status.tweakBoxLocalized).accessibilityIdentifier("project.build.status")
                if building {
                    Button("取消构建", role: .destructive) {
                        cancelling = true
                        compiler.cancel()
                    }
                    .tweakBoxGlassBarTextButton(destructive: true)
                    .disabled(cancelling)
                }
            }
            if hasOutput {
                Section {
                    NavigationLink { TweakBoxLogView(project: project) } label: {
                        HStack { TweakBoxIconBadge("scroll")
                            Text("构建日志").foregroundStyle(TweakBoxTheme.primaryText)
                            Spacer(); TweakBoxChevron() }.tweakBoxGlassRow()
                    }.tweakBoxListRow(insets: EdgeInsets(top: 5, leading: TweakBoxTheme.pageInset, bottom: 5, trailing: TweakBoxTheme.pageInset))
                    NavigationLink { TweakBoxBuildResultsView(project: project) } label: {
                        HStack { TweakBoxIconBadge("shippingbox")
                            Text("查看构建结果").foregroundStyle(TweakBoxTheme.primaryText)
                            Spacer(); TweakBoxChevron() }.tweakBoxGlassRow()
                    }.tweakBoxListRow(insets: EdgeInsets(top: 5, leading: TweakBoxTheme.pageInset, bottom: 5, trailing: TweakBoxTheme.pageInset))
                }
            }
        }
        .tweakBoxPageStyle()
        .navigationTitle("构建项目")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !building {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }.tweakBoxGlassBarTextButton(prominent: true)
                }
            }
        }
        .interactiveDismissDisabled(building)
        .task { await build() }
    }

    @MainActor private func build() async {
        guard !started else { return }
        started = true
        defer { building = false }
        #if targetEnvironment(simulator) && arch(arm64)
        status = "内嵌编译链目前仅支持真机和 x86_64 模拟器，请在 iPhone 或 iPad 上构建此项目。"
        #else
        guard !TweakBoxBuildIsRunning() else {
            status = "已有构建正在执行，请等待当前任务完成。"
            return
        }
        let token = TweakBoxTaskBegin("编译")
        let result = await compiler.build(project: project.root, options: .init(onProgress: { label, fraction in
            status = cancelling ? "正在停止构建…" : label
            progress = min(max(fraction, 0), 1)
        }))
        if let directory = result.buildDirectory,
           FileManager.default.fileExists(atPath: directory.appendingPathComponent("build.log").path) {
            UserDefaults.standard.set(directory.lastPathComponent, forKey: "TweakBoxBuild-\(project.folderName)")
            hasOutput = true
        }
        TweakBoxTaskEnd(token, result.success,
                     result.success ? "构建成功" : (cancelling ? "构建已取消" : "构建失败，请查看构建日志"))
        if result.success {
            status = "构建成功"
        } else if cancelling {
            status = "构建已取消"
        } else {
            status = result.report?["packageError"] as? String ?? "构建失败，请查看构建日志。"
        }
        #endif
    }
}

// MARK: - 文件 Tab 文本编辑

/// 文件 Tab 点开 txt/代码/配置文件的编辑页：复用项目编辑器代码视图，
/// 编码自动检测并按原编码保存，草稿防丢，未保存关闭需确认放弃。
struct TweakBoxTextFileEditorView: View {
    let item: TweakBoxFileItem
    var onSaved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage("TweakBoxFont") private var editorFontSize = 14
    @AppStorage("TweakBoxEditorHighlight") private var editorHighlight = true
    @AppStorage("TweakBoxEditorAutoIndent") private var editorAutoIndent = true
    @AppStorage("TweakBoxEditorLineNumbers") private var editorLineNumbers = true
    @AppStorage("TweakBoxEditorAutoDraft") private var editorAutoDraft = true
    @AppStorage("TweakBoxEditorBackup") private var editorBackup = true
    @State private var text = ""
    @State private var loaded = false
    @State private var encoding: TweakBoxTextEncoding = .utf8
    @State private var loadedMTime: Date?
    @State private var showEncodingMenu = false
    @State private var pendingDraft: String?
    @State private var showRestoreDraft = false
    @State private var showConflict = false
    @State private var draftWork: DispatchWorkItem?
    @State private var isDirty = false
    @State private var showFindReplace = false
    @State private var errorMessage: String?
    @State private var showDiscardConfirm = false
    /// 磁盘上已加载/已保存的内容，作草稿基准校验。
    @State private var loadedContent = ""


    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if loaded {
                    TweakBoxCodeTextView(text: $text,
                                      onChange: { isDirty = true; scheduleDraft() },
                                      fontSize: tweakBoxCodeFontSize(editorFontSize),
                                      highlight: editorHighlight,
                                      autoIndent: editorAutoIndent,
                                      showLineNumbers: editorLineNumbers)
                } else {
                    TweakBoxEmptyState(icon: "doc.text", title: "无法以文本打开“%@”。".tweakBoxFormat(item.name),
                                    detail: "文件不是可识别的文本编码，请用预览查看。")
                    Spacer()
                }
                HStack {
                    Text(item.name).font(TweakBoxTheme.secondaryFont).lineLimit(1)
                    Spacer()
                    Button(encoding.rawValue) { showEncodingMenu = true }
                        .tweakBoxGlassBarTextButton()
                        .disabled(!loaded)
                    Text(isDirty ? "未保存".tweakBoxLocalized : "已保存".tweakBoxLocalized)
                        .font(TweakBoxTheme.secondaryFont)
                        .foregroundStyle(TweakBoxTheme.secondaryText)
                }
                .padding(.horizontal, TweakBoxTheme.pageInset)
                .padding(.vertical, 8)
            }
            .background(TweakBoxGlassBackground())
            .tweakBoxGlassNavigationBar()
            .navigationTitle(item.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        if isDirty { showDiscardConfirm = true } else { dismiss() }
                    }
                    .tweakBoxGlassBarTextButton()
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { showFindReplace = true } label: {
                        Image(systemName: "magnifyingglass").tweakBoxGlassBarButton()
                    }
                    .accessibilityLabel("查找与替换")
                    .disabled(!loaded)
                    Button("保存") { save() }.tweakBoxGlassBarTextButton(prominent: true)
                        .font(TweakBoxTheme.bodyFont.weight(.semibold))
                        .disabled(!loaded || !isDirty)
                }
            }
            .fullScreenCover(isPresented: $showFindReplace) {
                NavigationStack {
                    TweakBoxFindReplaceView(text: $text, onChanged: {
                        isDirty = true; scheduleDraft()
                    })
                }
            }
            .tweakBoxConfirmDialog(title: "放弃未保存的修改？", message: "关闭后未保存内容将丢失。",
                                confirmTitle: "放弃", destructive: true,
                                isPresented: $showDiscardConfirm) {
                // 已明确放弃，草稿一并清除，避免下次打开又提示恢复。
                draftWork?.cancel()
                TweakBoxEditorStore.clearDraft(for: item.url)
                dismiss()
            }
            .tweakBoxMessageDialog(title: "操作未完成", message: $errorMessage)
            .tweakBoxGlassMenu(isPresented: $showEncodingMenu, title: "编码", items:
                TweakBoxTextEncoding.allCases.map { option in
                    TweakBoxGlassMenuItem(option.rawValue, icon: "character",
                                          selected: option.kind == encoding.kind) {
                        switchEncoding(to: option)
                    }
                })
            .tweakBoxConfirmDialog(title: "恢复未保存草稿？",
                                   message: "检测到上次未保存的草稿，恢复后将覆盖当前内容。",
                                   confirmTitle: "恢复", isPresented: $showRestoreDraft,
                                   onCancel: {
                                       TweakBoxEditorStore.clearDraft(for: item.url)
                                       pendingDraft = nil
                                   }) {
                if let draft = pendingDraft {
                    text = draft; isDirty = true; scheduleDraft()
                }
                pendingDraft = nil
            }
            .tweakBoxConfirmDialog(title: "文件已被外部修改",
                                   message: "保存将覆盖外部修改，确定继续？",
                                   confirmTitle: "覆盖保存", destructive: true,
                                   isPresented: $showConflict) { save(force: true) }
            .onAppear { load() }
        }
    }

    private func load() {
        // 大小详情未补齐时菜单先放行，这里按实际大小拦截超大文件。
        let fileSize = (try? item.url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard fileSize <= 10 * 1024 * 1024,
              let data = try? Data(contentsOf: item.url),
              !TweakBoxTextEncoding.looksBinary(data, pathExtension: item.url.pathExtension),
              let (detected, content) = TweakBoxTextEncoding.detect(data) else {
            errorMessage = "无法以文本打开“%@”。".tweakBoxFormat(item.name)
            return
        }
        encoding = detected
        loadedMTime = (try? item.url.resourceValues(forKeys: [.contentModificationDateKey])
            .contentModificationDate) ?? nil
        text = content
        loadedContent = content
        loaded = true
        isDirty = false
        if editorAutoDraft,
           let draft = TweakBoxEditorStore.loadDraft(for: item.url, currentContent: content),
           draft != content {
            pendingDraft = draft
            showRestoreDraft = true
        }
    }

    private func scheduleDraft() {
        guard editorAutoDraft, loaded else { return }
        draftWork?.cancel()
        let snapshot = text
        let baseline = loadedContent
        let url = item.url
        let work = DispatchWorkItem {
            TweakBoxEditorStore.saveDraft(snapshot, for: url, baseline: baseline)
        }
        draftWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }

    private func switchEncoding(to option: TweakBoxTextEncoding) {
        guard option.kind != encoding.kind else { return }
        if isDirty { save() }
        guard !isDirty, let data = try? Data(contentsOf: item.url) else {
            errorMessage = "无法以文本打开“%@”。".tweakBoxFormat(item.name)
            return
        }
        // BOM 与字节序按文件实际字节保留，保存往返不翻转。
        let variant = TweakBoxTextEncoding.variant(for: option.kind, in: data)
        guard let content = variant.decode(data) else {
            errorMessage = "无法以文本打开“%@”。".tweakBoxFormat(item.name)
            return
        }
        encoding = variant
        text = content
        loadedContent = content
        isDirty = false
        loadedMTime = (try? item.url.resourceValues(forKeys: [.contentModificationDateKey])
            .contentModificationDate) ?? nil
    }

    private func save(force: Bool = false) {
        guard loaded else { return }
        let mtime = (try? item.url.resourceValues(forKeys: [.contentModificationDateKey])
            .contentModificationDate) ?? nil
        if !force, let loaded = loadedMTime, let mtime,
           mtime > loaded.addingTimeInterval(1) {
            showConflict = true
            return
        }
        guard let data = encoding.encode(text) else {
            errorMessage = "保存失败：%@".tweakBoxFormat(encoding.rawValue)
            return
        }
        do {
            if editorBackup { TweakBoxEditorStore.backup(item.url) }
            try data.write(to: item.url, options: .atomic)
            isDirty = false
            loadedContent = text
            loadedMTime = (try? item.url.resourceValues(forKeys: [.contentModificationDateKey])
                .contentModificationDate) ?? nil
            // 取消待写草稿再清草稿，防停顿计时到点重写草稿。
            draftWork?.cancel()
            draftWork = nil
            TweakBoxEditorStore.clearDraft(for: item.url)
            onSaved()
        } catch {
            errorMessage = "保存失败：%@".tweakBoxFormat(error.localizedDescription)
        }
    }
}

// MARK: - 编码检测与草稿/备份

/// 文本编码：打开时自动检测（BOM → UTF-8 → GB18030 → Big5），
/// 保存保持原编码、BOM 与字节序，往返不翻转、不丢 BOM；
/// 也可在状态栏手动切换重新解码或转码保存。
struct TweakBoxTextEncoding: Equatable, Identifiable {
    enum Kind: String, CaseIterable {
        case utf8 = "UTF-8"
        case utf16 = "UTF-16"
        case utf32 = "UTF-32"
        case gb18030 = "GB18030"
        case big5 = "Big5"
    }

    var kind: Kind
    /// 原文件是否带 BOM，保存时原样写回。
    var hasBOM = false
    /// UTF-16/32 是否大端，保存时按原字节序写回。
    var bigEndian = false

    var id: String { rawValue }
    var rawValue: String {
        var name = kind.rawValue
        if (kind == .utf16 || kind == .utf32) && bigEndian { name += " BE" }
        if hasBOM { name += " BOM" }
        return name
    }

    static let utf8 = TweakBoxTextEncoding(kind: .utf8)
    /// 编码菜单选项（默认小端无 BOM，实际变体按文件字节确定）。
    static var allCases: [TweakBoxTextEncoding] {
        Kind.allCases.map { TweakBoxTextEncoding(kind: $0) }
    }

    private var nsEncoding: String.Encoding {
        switch kind {
        case .utf8: return .utf8
        case .utf16: return bigEndian ? .utf16BigEndian : .utf16LittleEndian
        case .utf32: return bigEndian ? .utf32BigEndian : .utf32LittleEndian
        case .gb18030:
            return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        case .big5:
            return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.big5.rawValue)))
        }
    }

    private var bomBytes: [UInt8] {
        switch kind {
        case .utf8: return [0xEF, 0xBB, 0xBF]
        case .utf16: return bigEndian ? [0xFE, 0xFF] : [0xFF, 0xFE]
        case .utf32: return bigEndian ? [0x00, 0x00, 0xFE, 0xFF]
                                      : [0xFF, 0xFE, 0x00, 0x00]
        case .gb18030, .big5: return []
        }
    }

    /// 按文件实际 BOM/字节序确定某编码的变体（手动切换编码时用）。
    static func variant(for kind: Kind, in data: Data) -> TweakBoxTextEncoding {
        switch kind {
        case .utf8:
            return TweakBoxTextEncoding(
                kind: kind, hasBOM: data.starts(with: [0xEF, 0xBB, 0xBF]))
        case .utf16:
            if data.starts(with: [0xFE, 0xFF]) {
                return TweakBoxTextEncoding(kind: kind, hasBOM: true, bigEndian: true)
            }
            return TweakBoxTextEncoding(
                kind: kind, hasBOM: data.starts(with: [0xFF, 0xFE]))
        case .utf32:
            if data.starts(with: [0x00, 0x00, 0xFE, 0xFF]) {
                return TweakBoxTextEncoding(kind: kind, hasBOM: true, bigEndian: true)
            }
            return TweakBoxTextEncoding(
                kind: kind, hasBOM: data.starts(with: [0xFF, 0xFE, 0x00, 0x00]))
        case .gb18030, .big5:
            return TweakBoxTextEncoding(kind: kind)
        }
    }

    func decode(_ data: Data) -> String? {
        var body = data
        // 只去掉与本编码匹配的 BOM，避免正文多出零宽字符，
        // 也不误吞其他编码开头的字节。
        let bom = bomBytes
        if !bom.isEmpty, body.starts(with: bom) {
            body = body.dropFirst(bom.count)
        }
        return String(data: body, encoding: nsEncoding)
    }

    func encode(_ text: String) -> Data? {
        guard let data = text.data(using: nsEncoding) else { return nil }
        // 原文件有 BOM 才写回 BOM，字节序与原文件一致。
        return hasBOM ? Data(bomBytes) + data : data
    }

    /// 自动检测：BOM 优先，其次严格 UTF-8，再 GB18030，最后 Big5。
    /// GBK 与 Big5 有重叠区，判错时用户可在状态栏手动切换。
    static func detect(_ data: Data) -> (TweakBoxTextEncoding, String)? {
        if data.starts(with: [0xFF, 0xFE, 0x00, 0x00])
            || data.starts(with: [0x00, 0x00, 0xFE, 0xFF]) {
            let variant = variant(for: .utf32, in: data)
            if let text = variant.decode(data) { return (variant, text) }
        }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            let variant = variant(for: .utf16, in: data)
            if let text = variant.decode(data) { return (variant, text) }
        }
        let utf8 = variant(for: .utf8, in: data)
        if let text = utf8.decode(data) { return (utf8, text) }
        let gb = TweakBoxTextEncoding(kind: .gb18030)
        if let text = gb.decode(data) { return (gb, text) }
        let big5 = TweakBoxTextEncoding(kind: .big5)
        if let text = big5.decode(data) { return (big5, text) }
        return nil
    }

    /// 二进制判定：已知二进制扩展名、样本含 NUL、或控制字节
    /// 比例过高（可打印比例过低）任一命中即视为二进制。
    /// 带 BOM 的 UTF-16/32 本身含 NUL，不误判。
    static func looksBinary(_ data: Data, pathExtension: String) -> Bool {
        let binaryExtensions: Set<String> = [
            "dylib", "deb", "ipa", "pkg", "zip", "tar", "gz", "tgz", "bz2",
            "xz", "7z", "rar", "cab", "cpio", "jar", "dmg", "o", "a", "so",
            "png", "jpg", "jpeg", "gif", "heic", "heif", "webp", "bmp",
            "tiff", "tif", "ico", "icns", "pdf", "mp3", "wav", "m4a", "aac",
            "flac", "mp4", "mov", "m4v", "ttf", "otf", "woff", "woff2",
            "p12", "cer", "mobileprovision", "bin", "dat", "db", "sqlite",
            "car", "nib", "storyboardc", "mom", "momd", "framework", "app",
        ]
        if binaryExtensions.contains(pathExtension.lowercased()) { return true }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF])
            || data.starts(with: [0x00, 0x00, 0xFE, 0xFF]) {
            return false
        }
        let sample = data.prefix(8192)
        guard !sample.isEmpty else { return false }
        var control = 0
        for byte in sample {
            if byte == 0 { return true }
            if byte < 0x09 || byte == 0x0B || byte == 0x0C
                || (0x0E...0x1F).contains(byte) || byte == 0x7F {
                control += 1
            }
        }
        return Double(control) / Double(sample.count) > 0.15
    }
}

/// 草稿与备份：草稿自动保存防闪退丢失，保存前留最近几版备份可回滚。
enum TweakBoxEditorStore {
    private static var base: URL {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return root.appendingPathComponent("TweakBoxEditor", isDirectory: true)
    }

    /// 路径哈希作文件名（稳定算法，不用随机种子 Hasher）。
    private static func key(for url: URL) -> String {
        var hash: UInt64 = 5381
        for byte in url.path.utf8 { hash = hash &* 33 &+ UInt64(byte) }
        return String(hash, radix: 16)
    }

    private static func draftURL(for url: URL) -> URL {
        base.appendingPathComponent("Drafts/\(key(for: url)).txt")
    }

    /// 草稿文件格式：草稿正文加磁盘基准内容哈希。
    private struct DraftRecord: Codable {
        var text: String
        var baselineHash: String
    }

    /// 基准哈希（FNV-1a，稳定算法）：校验草稿对应的磁盘内容
    /// 是否还是当前内容，外部已改过则草稿作废，不覆盖新文件。
    private static func baselineHash(_ content: String) -> String {
        var hash: UInt64 = 14695981039346656037
        for byte in content.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        return "\(content.utf8.count)-\(String(hash, radix: 16))"
    }

    static func saveDraft(_ text: String, for url: URL, baseline: String) {
        let draft = draftURL(for: url)
        try? FileManager.default.createDirectory(at: draft.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        let record = DraftRecord(text: text, baselineHash: baselineHash(baseline))
        if let data = try? JSONEncoder().encode(record) {
            try? data.write(to: draft, options: .atomic)
        }
    }

    /// 读草稿并校验基准：基准与当前磁盘内容不一致说明文件已被
    /// 外部修改，草稿作废并清除，不提示恢复覆盖新内容。
    /// 旧版纯文本草稿无基准信息，仍返回由用户确认是否恢复。
    static func loadDraft(for url: URL, currentContent: String) -> String? {
        guard let data = try? Data(contentsOf: draftURL(for: url)) else { return nil }
        if let record = try? JSONDecoder().decode(DraftRecord.self, from: data) {
            guard record.baselineHash == baselineHash(currentContent) else {
                clearDraft(for: url)
                return nil
            }
            return record.text
        }
        return String(data: data, encoding: .utf8)
    }

    static func clearDraft(for url: URL) {
        try? FileManager.default.removeItem(at: draftURL(for: url))
    }

    /// 保存前备份原文件，保留最近 5 版。
    static func backup(_ url: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return }
        let dir = base.appendingPathComponent("Backups/\(key(for: url))", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        // 同一秒多次保存也不能互相覆盖备份。
        let stamp = Int(Date().timeIntervalSince1970)
        let dest = dir.appendingPathComponent("\(stamp)-\(UUID().uuidString.prefix(8))-\(url.lastPathComponent)")
        try? fm.copyItem(at: url, to: dest)
        let old = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let sorted = old.sorted {
            let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return a > b
        }
        for extra in sorted.dropFirst(5) { try? fm.removeItem(at: extra) }
    }
}
