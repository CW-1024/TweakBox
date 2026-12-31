// TweakBox 项目编辑器：文件标签、代码编辑、构建入口；文件 Tab 文本编辑复用代码视图。
import SwiftUI
import UIKit

/// 编辑器字号：存储值为 0 时用默认 14。
func tweakBoxCodeFontSize(_ stored: Int) -> CGFloat {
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
    @State private var findQuery = ""
    @State private var findCurrent: NSRange?
    /// 底部控制台展开的日志面板、构建结果与项目设置底部面板。
    @State private var showConsole = false
    @State private var showBuildResults = false
    @State private var showProjectSettings = false
    /// 构建状态住在编辑器层：控制台条显示进度/结果，不跳全屏。
    @State private var compiler = TweakBoxCompiler()
    @State private var building = false
    @State private var cancelling = false
    @State private var buildStatus: String?
    @State private var buildProgress = 0.0
    /// 最近一次构建诊断：行号打点与底部提示共用。
    @State private var diagnostics: [TweakBoxDiagnostic] = []
    @State private var keyboardVisible = false
    @State private var showNewFile = false
    @State private var newFileName = ""
    @State private var renameText = ""
    @State private var showDiagnostics = false
    @State private var errorMessage: String?
    /// 文件长按菜单与操作共用实现（与文件页同一套）。
    @StateObject private var actions = TweakBoxFileActionCenter()
    /// 待重命名的文件（文件长按菜单与工程操作菜单共用）。
    @State private var renameFile: URL?
    @State private var pendingJump: TweakBoxDiagnostic?
    @State private var showActionsMenu = false
    @State private var menuFile: URL?
    /// 待确认删除的文件（文件长按菜单与工程操作菜单共用）。
    @State private var deleteFile: URL?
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
    /// 打开文件后切回文件列表（保留已打开标签）。
    @State private var showFileList = false
    /// 保存冲突确认后要续跑的原动作（构建/切换/关闭/分享等）。
    @State private var pendingConflictAction: (() -> Void)?

    private var visibleFiles: [URL] {
        var list = files
        if !fileSearch.isEmpty {
            list = list.filter { $0.lastPathComponent.localizedCaseInsensitiveContains(fileSearch) }
        }
        if sortNewestFirst {
            list.sort { $0.tweakBoxDisplayDate > $1.tweakBoxDisplayDate }
        } else {
            list.sort { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        }
        return list
    }

    var body: some View { presented }

    /// 主内容、全屏页、弹窗菜单链拆段，避免单个 body 表达式
    /// 过大触发类型检查超时；行为与原来一整条链一致。
    private var presented: some View {
        covered
        .tweakBoxTextDialog(title: "新建文件", placeholder: "文件名，如 Tweak.m", text: $newFileName,
                         confirmTitle: "创建", isPresented: $showNewFile) { createFile() }
        .tweakBoxTextDialog(title: "重命名", placeholder: "新文件名", text: $renameText,
                         confirmTitle: "保存", isPresented: Binding(
                            get: { renameFile != nil },
                            set: { if !$0 { renameFile = nil } })) {
            if let file = renameFile { rename(file) }
            renameFile = nil
        }
        .tweakBoxMessageDialog(title: "操作未完成", message: $errorMessage)
        .tweakBoxGlassMenu(isPresented: $showEncodingMenu,
                           items: TweakBoxTextEncoding.menuItems(current: encoding) {
                               switchEncoding(to: $0)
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
                               confirmTitle: "覆盖保存",
                               isPresented: $showConflict,
                               onCancel: { pendingConflictAction = nil }) {
            if save(force: true) { pendingConflictAction?() }
            pendingConflictAction = nil
        }
        .tweakBoxConfirmDialog(title: "删除文件“%@”？".tweakBoxFormat(
                                   deleteFile?.lastPathComponent ?? ""),
                               message: "将移入回收站，可随时恢复。", confirmTitle: "删除",
                               isPresented: Binding(
                                   get: { deleteFile != nil },
                                   set: { if !$0 { deleteFile = nil } })) {
            if let file = deleteFile { performDelete(file) }
            deleteFile = nil
        }
        // 项目内文件长按菜单与文件页同一套：样式、功能、顺序一致，
        // 只有移动到/导入为项目不给（会把文件移出项目或重复导入，
        // 破坏项目结构）；压缩/解压/复制副本落在文件所在目录。
        .tweakBoxGlassMenu(isPresented: Binding(
            get: { menuFile != nil }, set: { if !$0 { menuFile = nil } }),
            items: menuFile.map { file in
                actions.menuItems(
                    for: TweakBoxFileItem(url: file),
                    in: file.deletingLastPathComponent(),
                    mediaSiblings: files.filter { TweakBoxMediaKind.isMedia($0) }.sorted {
                        $0.lastPathComponent.localizedStandardCompare(
                            $1.lastPathComponent) == .orderedAscending
                    },
                    onOpenText: { open($0.url) },
                    onRename: {
                        renameText = $0.name
                        renameFile = $0.url
                    },
                    onDelete: { deleteFile = $0.url },
                    onShare: { shareProjectFile($0.url) },
                    onChanged: {
                        TweakBoxProjectStore.markSaved(project.root)
                        reloadFiles()
                    })
            } ?? [])
        .tweakBoxGlassMenu(isPresented: $showActionsMenu,
                          anchor: .topTrailing, items: actionMenuItems)
        .tweakBoxFileActions(actions) {
            TweakBoxProjectStore.markSaved(project.root)
            reloadFiles()
        }
        .onAppear { reloadFiles(); refreshDiagnostics() }
        .onDisappear { saveForExit() }
    }

    /// 底部面板链：控制台日志、构建结果、项目设置、诊断
    /// 都是半屏起步可上拉的玻璃面板，不再跳全屏页。
    private var covered: some View {
        content
        .tweakBoxBottomPanel(isPresented: $showConsole) {
            TweakBoxLogView(project: project)
        }
        .tweakBoxBottomPanel(isPresented: $showBuildResults) {
            NavigationStack { TweakBoxBuildResultsView(project: project) }
        }
        .tweakBoxBottomPanel(isPresented: $showProjectSettings) {
            NavigationStack { TweakBoxProjectSettingsView(project: project) }
        }
        .tweakBoxBottomPanel(isPresented: $showDiagnostics) {
            TweakBoxDiagnosticsView(project: project) { jumpToDiagnostic($0) }
        }
    }

    private var content: some View {
        ZStack {
            VStack(spacing: 0) {
                tabBar
                if currentFile != nil {
                    editorPane
                    if showFindReplace, !loadFailed {
                        TweakBoxFindReplaceBar(
                            text: $text, query: $findQuery,
                            currentMatch: $findCurrent,
                            onChanged: {
                                guard !loadFailed else { return }
                                isDirty = true; scheduleDraft()
                            },
                            onClose: { showFindReplace = false })
                    }
                    statusBar()
                } else {
                    // 没打开文件时文件列表兼作空状态，整页显示。
                    fileList
                }
                // 键盘弹出时收起控制台与诊断提示，代码区不被挤没；
                // 查找条要打字，保持显示。没打开文件构建时条也可见。
                if !keyboardVisible {
                    diagnosticHintBar
                    consoleBar
                }
            }
            fileDrawer
        }
        .background(TweakBoxGlassBackground())
        .tweakBoxGlassNavigationBar()
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { showActionsMenu = true } label: {
                    Image(systemName: "ellipsis").tweakBoxGlassBarButton()
                }
                .accessibilityLabel("工程操作")
            }
        }
        .onReceive(NotificationCenter.default.publisher(
            for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(
            for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardVisible = false
        }
    }

    /// 文件列表抽屉：从左侧滑出盖在编辑器上（搜索+排序在抽屉内），
    /// 点文件切换并收起，点右侧遮罩收起，不整页替换代码区。
    @ViewBuilder
    private var fileDrawer: some View {
        if showFileList, currentFile != nil {
            ZStack(alignment: .leading) {
                Color.black.opacity(0.12)
                    .ignoresSafeArea()
                    .onTapGesture { showFileList = false }
                fileList
                    .frame(width: 320)
                    .frame(maxHeight: .infinity)
                    .background(TweakBoxGlassBackground())
                    .tweakBoxGlassCard(radius: TweakBoxTheme.glassRadius)
                    .clipShape(RoundedRectangle(
                        cornerRadius: TweakBoxTheme.glassRadius,
                        style: .continuous))
                    .padding(.leading, 8)
                    .padding(.vertical, 8)
                    .shadow(color: .black.opacity(0.14), radius: 18, y: 6)
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
            .animation(.easeInOut(duration: 0.22), value: showFileList)
        }
    }

    /// 底部控制台条：构建进度与结果写在条上，点条展开日志面板；
    /// 构建中可取消，结束后可关掉。没构建过不显示。
    @ViewBuilder
    private var consoleBar: some View {
        if let buildStatus {
            HStack(spacing: 10) {
                Image(systemName: "hammer")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(TweakBoxTheme.primaryText)
                VStack(alignment: .leading, spacing: 3) {
                    Text(buildStatus.tweakBoxLocalized)
                        .font(TweakBoxTheme.secondaryFont.weight(.semibold))
                        .foregroundStyle(TweakBoxTheme.primaryText)
                        .lineLimit(1)
                    if building {
                        ProgressView(value: buildProgress)
                            .tint(TweakBoxTheme.accent)
                    }
                }
                Spacer()
                if building {
                    Button("取消构建".tweakBoxLocalized) { cancelBuild() }
                        .font(TweakBoxTheme.secondaryFont.weight(.semibold))
                        .foregroundStyle(TweakBoxTheme.primaryText)
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .tweakBoxGlassCard(radius: 15)
                        .disabled(cancelling)
                } else {
                    Button {
                        self.buildStatus = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(TweakBoxTheme.secondaryText)
                            .frame(width: 30, height: 30)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("关闭")
                }
                Image(systemName: "chevron.up")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(TweakBoxTheme.secondaryText)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .tweakBoxGlassBarSurface(radius: 22)
            .padding(.horizontal, 18)
            .padding(.top, 2)
            .padding(.bottom, 8)
            .contentShape(Rectangle())
            .onTapGesture { showConsole = true }
        }
    }

    /// 诊断提示条：构建有错误/警告时在代码区下方提示，
    /// 点开底部面板列全部诊断，点一条跳行。
    @ViewBuilder
    private var diagnosticHintBar: some View {
        let errors = diagnostics.filter { $0.severity == "error" }.count
        let warnings = diagnostics.count - errors
        if !diagnostics.isEmpty {
            HStack(spacing: 10) {
                Image(systemName: errors > 0
                      ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(errors > 0 ? Color.red : Color.orange)
                Text("%@ 个错误 · %@ 个警告".tweakBoxFormat(
                        "\(errors)", "\(warnings)"))
                    .font(TweakBoxTheme.secondaryFont.weight(.semibold))
                    .foregroundStyle(TweakBoxTheme.primaryText)
                Spacer()
                Image(systemName: "chevron.up")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(TweakBoxTheme.secondaryText)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .tweakBoxGlassBarSurface(radius: 22)
            .padding(.horizontal, 18)
            .padding(.top, 2)
            .padding(.bottom, 8)
            .contentShape(Rectangle())
            .onTapGesture { showDiagnostics = true }
        }
    }

    /// 打开文件标签页。
    @ViewBuilder
    private var tabBar: some View {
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
    }

    /// 代码编辑区。
    private var editorPane: some View {
        TweakBoxCodeTextView(text: $text, onChange: {
                              guard !loadFailed else { return }
                              isDirty = true; scheduleDraft()
                          },
                          fontSize: tweakBoxCodeFontSize(editorFontSize),
                          pendingJump: pendingJump,
                          onJumpDone: { pendingJump = nil },
                          findQuery: showFindReplace ? findQuery : "",
                          findCurrent: showFindReplace ? findCurrent : nil,
                          diagnosticLines: currentDiagnosticLines,
                          isEditable: !loadFailed,
                          highlight: editorHighlight,
                          autoIndent: editorAutoIndent,
                          showLineNumbers: editorLineNumbers)
            .tweakBoxGlassCard(radius: TweakBoxTheme.glassRadius)
            .clipShape(RoundedRectangle(cornerRadius: TweakBoxTheme.glassRadius,
                                        style: .continuous))
            .padding(.horizontal, TweakBoxTheme.pageInset)
            .padding(.vertical, 8)
    }


    /// 工程操作菜单：当前没有打开文件时，重命名/查找/分享/删除
    /// 用不了，直接不显示，不灰显占位。
    private var actionMenuItems: [TweakBoxGlassMenuItem] {
        var items = [
            // 插件构建置顶：先保存未保存内容再在控制台条构建，
            // 保存冲突时挂起，确认覆盖后自动续跑。
            TweakBoxGlassMenuItem("插件构建", icon: "hammer") {
                saveThen { startBuild() }
            },
            TweakBoxGlassMenuItem("文件列表", icon: "folder") {
                showFileList = true
                reloadFiles()
            },
            TweakBoxGlassMenuItem("新建文件", icon: "doc.badge.plus") {
                newFileName = ""; showNewFile = true
            },
            // 文件列表排序：选中项变深加粗，与文件页排序菜单同一选中态。
            TweakBoxGlassMenuItem("最近修改", icon: "arrow.up.arrow.down",
                                  selected: sortNewestFirst,
                                  groupBreak: true) {
                sortNewestFirst = true
            },
            TweakBoxGlassMenuItem("名称 A–Z", icon: "arrow.up.arrow.down",
                                  selected: !sortNewestFirst) {
                sortNewestFirst = false
            },
        ]
        if currentFile != nil {
            items.append(TweakBoxGlassMenuItem("重命名当前文件", icon: "pencil",
                                               groupBreak: true) {
                renameText = currentFile?.lastPathComponent ?? ""
                renameFile = currentFile
            })
        }
        items.append(TweakBoxGlassMenuItem("项目设置", icon: "gearshape",
                                           groupBreak: currentFile == nil) {
            showProjectSettings = true
        })
        items.append(TweakBoxGlassMenuItem("构建诊断", icon: "stethoscope") {
            refreshDiagnostics()
            showDiagnostics = true
        })
        if currentFile != nil, !loadFailed {
            items.append(TweakBoxGlassMenuItem("查找与替换", icon: "magnifyingglass") {
                showFindReplace = true
            })
        }
        if currentFile != nil {
            items.append(TweakBoxGlassMenuItem("分享", icon: "square.and.arrow.up",
                                               groupBreak: true) { shareCurrentFile() })
        }
        items.append(TweakBoxGlassMenuItem("构建日志", icon: "scroll",
                                           groupBreak: currentFile == nil) {
            showConsole = true
        })
        items.append(TweakBoxGlassMenuItem("分享构建结果", icon: "shippingbox") {
            showBuildResults = true
        })
        if currentFile != nil {
            items.append(TweakBoxGlassMenuItem("删除", icon: "trash",
                                               groupBreak: true) { deleteFile = currentFile })
        }
        return items
    }

    // MARK: - 文件列表

    private var fileList: some View {
        VStack(spacing: 0) {
            TweakBoxGlassSearchBar(text: $fileSearch, prompt: "搜索文件")
                .padding(.horizontal, TweakBoxTheme.pageInset)
                .padding(.top, TweakBoxTheme.pageInset)
                .padding(.bottom, 8)
            List {
                if visibleFiles.isEmpty {
                    TweakBoxEmptyState(icon: fileSearch.isEmpty ? "doc" : "magnifyingglass",
                                    title: fileSearch.isEmpty ? "项目里还没有文件" : "没有匹配的文件")
                        .tweakBoxListRow()
                }
                ForEach(visibleFiles, id: \.self) { file in
                    TweakBoxListRow(title: file.lastPathComponent,
                                    subtitle: Self.fileDetail(file)) {
                        TweakBoxGlassFileIcon(path: file.path)
                    }
                    .tweakBoxListRow(vertical: 5)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        guard menuFile == nil,
                              !TweakBoxLongPressSuppressor.consume() else { return }
                        openOrMenu(file)
                    }
                    .tweakBoxLongPress { menuFile = file }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.immediately)
        }
    }

    private func statusBar() -> some View {
        HStack(spacing: 10) {
            Circle()
                .fill(isDirty ? Color.orange : TweakBoxTheme.accent)
                .frame(width: 7, height: 7)
            Text(isDirty ? "未保存".tweakBoxLocalized : "已保存".tweakBoxLocalized)
                .font(TweakBoxTheme.secondaryFont)
                .foregroundStyle(TweakBoxTheme.secondaryText)
            Spacer()
            Button(encoding.rawValue) { showEncodingMenu = true }
                .font(TweakBoxTheme.secondaryFont.weight(.semibold))
                .foregroundStyle(TweakBoxTheme.primaryText)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .tweakBoxGlassCard(radius: 15)
            if isDirty {
                Button("保存".tweakBoxLocalized) { _ = save() }
                    .font(TweakBoxTheme.secondaryFont.weight(.semibold))
                    .foregroundStyle(TweakBoxTheme.accent)
                    .padding(.horizontal, 14)
                    .frame(height: 30)
                    .tweakBoxGlassCard(radius: 15)
                    .disabled(loadFailed)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .tweakBoxGlassBarSurface(radius: 22)
        .padding(.horizontal, 18)
        .padding(.top, 2)
        .padding(.bottom, 8)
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

    /// 项目文件副标题：日期 · 大小，与文件页一致。
    static func fileDetail(_ file: URL) -> String {
        let values = try? file.resourceValues(forKeys: [.fileSizeKey])
        let size = Int64(values?.fileSize ?? 0).tweakBoxFileSize
        return "\(TweakBoxProjectRow.savedLabel(file.tweakBoxDisplayDate)) · \(size)"
    }

    /// 把文件载入编辑区；二进制拦截：扩展名、NUL 字节、可打印比例任一命中
    /// 都不进文本编辑，避免把 dylib/图片等按 GB18030 硬解后保存损坏原文件。
    /// 失败时不改动当前内容，返回 nil。
    private func loadCurrent(_ file: URL) -> String? {
        guard let data = try? Data(contentsOf: file),
              !TweakBoxTextEncoding.looksBinary(data, pathExtension: file.pathExtension),
              let (detected, content) = TweakBoxTextEncoding.detect(data) else { return nil }
        currentFile = file
        encoding = detected
        loadedMTime = modificationDate(of: file)
        text = content
        loadedContent = content
        loadFailed = false
        isDirty = false
        return content
    }

    private func open(_ file: URL) {
        saveThen { _ = performOpen(file) }
    }

    /// 文件列表点按：文本直接打开；无直接打开方式的
    /// （deb/二进制/媒体等）弹长按同款菜单，不报错不进占位页。
    private func openOrMenu(_ file: URL) {
        saveThen {
            if !performOpen(file, quiet: true) { menuFile = file }
        }
    }

    @discardableResult
    private func performOpen(_ file: URL, quiet: Bool = false) -> Bool {
        if let content = loadCurrent(file) {
            showFileList = false
            if !opened.contains(file) { opened.append(file) }
            TweakBoxProjectStore.recordRecent(project.root)
            if editorAutoDraft,
               let draft = TweakBoxEditorStore.loadDraft(for: file, currentContent: content),
               draft != content {
                pendingDraft = draft
                showRestoreDraft = true
            }
            return true
        }
        if !quiet {
            errorMessage = "无法以文本打开“%@”。".tweakBoxFormat(file.lastPathComponent)
        }
        return false
    }

    /// 先保存再执行动作；保存冲突时挂起动作，
    /// 用户确认覆盖后自动续跑，不用再点一次。
    private func saveThen(_ action: @escaping () -> Void) {
        if save() {
            action()
        } else if showConflict {
            pendingConflictAction = action
        }
    }

    /// 离开工作区时保存；有外部修改冲突时不弹无人看的弹窗，
    /// 改存草稿保留未保存内容，下次打开提示恢复。
    private func saveForExit() {
        guard let file = currentFile, isDirty, !loadFailed else { return }
        if hasConflict {
            draftWork?.cancel()
            TweakBoxEditorStore.saveDraft(text, for: file, baseline: loadedContent)
        } else {
            _ = save()
        }
    }

    private var hasConflict: Bool {
        guard let file = currentFile, let loaded = loadedMTime else { return false }
        return modificationDate(of: file) > loaded.addingTimeInterval(1)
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
        if isDirty {
            saveThen { switchEncoding(to: option) }
            return
        }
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
        if file == currentFile {
            saveThen { performClose(file) }
        } else {
            performClose(file)
        }
    }

    private func performClose(_ file: URL) {
        opened.removeAll { $0 == file }
        if currentFile == file {
            currentFile = opened.last
            if let next = currentFile, loadCurrent(next) != nil {
                showFileList = false
            } else if currentFile != nil {
                // 下一个标签加载失败：内容清空但禁止编辑与保存，
                // 防止输入被静默丢弃或空内容写回覆盖原文件。
                text = ""
                loadedContent = ""
                loadFailed = true
                isDirty = false
                showFileList = false
                errorMessage = "无法以文本打开“%@”。".tweakBoxFormat(
                    currentFile?.lastPathComponent ?? "")
            } else {
                text = ""
                loadedContent = ""
                loadFailed = false
                isDirty = false
                showFileList = false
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
        if !force, hasConflict {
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

    /// 重命名项目内文件（长按菜单与工程操作菜单共用）：
    /// 配置引用、已打开标签、草稿、待粘贴路径同步更新。
    /// TweakBox.json/control 是固定名配置，不改名也不改成该名。
    private func rename(_ file: URL) {
        let name = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains("/"), !name.contains("\\"),
              file.lastPathComponent != "TweakBox.json",
              file.lastPathComponent != "control",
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
            TweakBoxFileClipboard.shared.rename(from: file, to: dest)
            if currentFile == file {
                currentFile = dest
                // 保留内存内容与未保存状态，不按 UTF-8 重读覆盖
                // （非 UTF-8 或有未保存修改时重读会丢内容）。
                loadedMTime = modificationDate(of: dest)
            }
            TweakBoxEditorStore.clearDraft(for: file)
            if isDirty { scheduleDraft() }
            reloadFiles()
        } catch { errorMessage = error.localizedDescription }
    }

    private func shareCurrentFile() {
        guard let file = currentFile, !loadFailed else { return }
        shareProjectFile(file)
    }

    /// 分享项目内文件：当前文件有未保存修改时先保存再分享，
    /// 不分享旧版本冒充当前内容；冲突确认后自动续跑。
    private func shareProjectFile(_ file: URL) {
        if file == currentFile, isDirty {
            saveThen { actions.shareURLs([file]) }
        } else {
            actions.shareURLs([file])
        }
    }

    /// 删除项目内文件：移入共用回收站（与文件页同一套），
    /// 配置里引用的路径一并移除，已打开的标签关闭，
    /// 草稿清除，不保存已删内容。
    private func performDelete(_ file: URL) {
        if let error = TweakBoxTrashStore.moveToTrash(file) {
            errorMessage = error.localizedDescription
            return
        }
        let relative = file.path.replacingOccurrences(of: project.root.path + "/", with: "")
        let manifestURL = project.root.appendingPathComponent("TweakBox.json")
        if file.path != manifestURL.path,
           FileManager.default.fileExists(atPath: manifestURL.path) {
            var config = TweakBoxProjectStore.manifest(at: project.root)
            var changed = false
            for key in ["sources", "forcedIncludes"] {
                if let paths = config[key] as? [String], paths.contains(relative) {
                    config[key] = paths.filter { $0 != relative }
                    changed = true
                }
            }
            if (config["prefixHeader"] as? String) == relative {
                config["prefixHeader"] = nil
                changed = true
            }
            if changed {
                do {
                    try TweakBoxProjectStore.writeManifest(config, at: project.root)
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
        }
        TweakBoxEditorStore.clearDraft(for: file)
        TweakBoxFileClipboard.shared.remove([file])
        if file == currentFile {
            draftWork?.cancel()
            draftWork = nil
            isDirty = false
            performClose(file)
        } else {
            opened.removeAll { $0 == file }
        }
        TweakBoxProjectStore.markSaved(project.root)
        reloadFiles()
    }

    // MARK: - 构建与诊断（编辑器同界面）

    /// 当前文件诊断行：日志里文件是相对项目根的路径，
    /// 按相对路径或文件名匹配，错误优先于同行警告。
    private var currentDiagnosticLines: [Int: String] {
        guard let currentFile else { return [:] }
        let relative = currentFile.path.replacingOccurrences(
            of: project.root.path + "/", with: "")
        var lines: [Int: String] = [:]
        for diagnostic in diagnostics where diagnostic.line > 0 {
            guard diagnostic.file == relative
                    || diagnostic.file.hasSuffix("/" + relative)
                    || (diagnostic.file as NSString).lastPathComponent
                        == currentFile.lastPathComponent else { continue }
            if lines[diagnostic.line] != "error" {
                lines[diagnostic.line] = diagnostic.severity
            }
        }
        return lines
    }

    private func refreshDiagnostics() {
        diagnostics = TweakBoxBuildLog.diagnostics(for: project)
    }

    /// 插件构建：不跳页，进度与结果写进底部控制台条，
    /// 点条展开完整日志；构建中菜单再点构建不重复启动。
    private func startBuild() {
        guard !building else { return }
        building = true
        cancelling = false
        buildProgress = 0
        buildStatus = "准备构建…"
        Task { await runBuild() }
    }

    private func cancelBuild() {
        cancelling = true
        // 立刻给反馈，不等下一次进度回调才变字。
        buildStatus = "正在停止构建…"
        compiler.cancel()
    }

    @MainActor private func runBuild() async {
        defer {
            building = false
            refreshDiagnostics()
            reloadFiles()
        }
        #if targetEnvironment(simulator) && arch(arm64)
        buildStatus = "内嵌编译链目前仅支持真机和 x86_64 模拟器，请在 iPhone 或 iPad 上构建此项目。"
        #else
        guard !TweakBoxBuildIsRunning() else {
            buildStatus = "已有构建正在执行，请等待当前任务完成。"
            return
        }
        let token = TweakBoxTaskBegin("编译")
        let result = await compiler.build(project: project.root, options: .init(onProgress: { label, fraction in
            buildStatus = cancelling ? "正在停止构建…" : label
            buildProgress = min(max(fraction, 0), 1)
        }))
        if let directory = result.buildDirectory,
           FileManager.default.fileExists(atPath: directory.appendingPathComponent("build.log").path) {
            // 记录相对 Documents 的路径，构建目录在项目容器内也能找回。
            let documents = TweakBoxProjectStore.documentsURL.path + "/"
            let saved = directory.path.hasPrefix(documents)
                ? String(directory.path.dropFirst(documents.count))
                : directory.lastPathComponent
            UserDefaults.standard.set(saved, forKey: "TweakBoxBuild-\(project.folderName)")
        }
        TweakBoxTaskEnd(token, result.success,
                     result.success ? "构建成功" : (cancelling ? "构建已取消" : "构建失败，请查看构建日志"))
        if result.success {
            buildStatus = "构建成功"
            buildProgress = 1
        } else if cancelling {
            buildStatus = "构建已取消"
        } else {
            buildStatus = result.report?["packageError"] as? String ?? "构建失败，请查看构建日志。"
        }
        #endif
    }

    /// 跳到诊断处：打开项目内文件，光标定位到行/列（UTF-8 字节转 UTF-16 偏移）。
    private func jumpToDiagnostic(_ diagnostic: TweakBoxDiagnostic) {
        showDiagnostics = false
        guard !diagnostic.file.isEmpty else { return }
        let url = project.root.appendingPathComponent(diagnostic.file)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        if url == currentFile {
            showFileList = false
            pendingJump = diagnostic
        } else {
            // 打开成功才挂跳转，失败不把光标跳到错误文件。
            saveThen {
                if performOpen(url) { pendingJump = diagnostic }
            }
        }
    }
}

// MARK: - 编辑器标签

struct TweakBoxEditorTab: View {
    @Environment(\.colorScheme) private var scheme
    let file: URL
    let isCurrent: Bool
    let isDirty: Bool
    var onSelect: () -> Void
    var onClose: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: TweakBoxTheme.fileSymbol(for: file.path))
                .font(.system(size: 13))
                .foregroundStyle(TweakBoxTheme.fileColor(for: file.path))
            Text(file.lastPathComponent)
                .font(TweakBoxTheme.secondaryFont.weight(isCurrent ? .semibold : .regular))
                .lineLimit(1)
            if isDirty {
                Circle().fill(TweakBoxTheme.accent).frame(width: 6, height: 6)
            }
            Button(action: onClose) {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭".tweakBoxLocalized)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        // 选中标签：底栏同档灰底加主色半粗，与选择行同一套选中态，胶囊形状不变。
        .foregroundStyle(isCurrent ? TweakBoxTheme.primaryText : TweakBoxTheme.secondaryText)
        .background(isCurrent
            ? Color.primary.opacity(TweakBoxTheme.selectionFillOpacity(
                dark: scheme == .dark))
            : Color.clear)
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(
            TweakBoxTheme.glassStroke(dark: scheme == .dark),
            lineWidth: 0.8))
        .onTapGesture(perform: onSelect)
    }
}

// MARK: - 键盘符号条

/// 键盘上方符号条：与编辑器状态栏同一套悬浮玻璃胶囊
/// （左右留边 18、高 44、圆角 22、栏体渐变加毛玻璃加细白描边加投影），
/// 容器透明，胶囊浮在键盘上方；深浅模式随材质与动态色自适应。
private final class TweakBoxKeyboardAccessoryBar: UIView {
    private let capsule = UIView()
    private let clip = UIView()
    private let gradient = CAGradientLayer()

    init(buttons: [UIButton]) {
        super.init(frame: CGRect(x: 0, y: 0, width: 0, height: 56))
        autoresizingMask = [.flexibleWidth]
        backgroundColor = .clear
        capsule.translatesAutoresizingMaskIntoConstraints = false
        capsule.layer.cornerRadius = 22
        capsule.layer.cornerCurve = .continuous
        capsule.layer.shadowColor = UIColor.black.cgColor
        capsule.layer.shadowRadius = 18
        capsule.layer.shadowOffset = CGSize(width: 0, height: 6)
        addSubview(capsule)
        clip.translatesAutoresizingMaskIntoConstraints = false
        clip.layer.cornerRadius = 22
        clip.layer.cornerCurve = .continuous
        clip.layer.borderWidth = 0.8
        clip.clipsToBounds = true
        capsule.addSubview(clip)
        let effect = UIVisualEffectView(
            effect: UIBlurEffect(style: .systemUltraThinMaterial))
        effect.translatesAutoresizingMaskIntoConstraints = false
        clip.addSubview(effect)
        // 栏体淡渐变与状态栏 glassBarGradient 同一份参数。
        gradient.colors = [
            UIColor(red: 0.85, green: 0.80, blue: 0.72, alpha: 0.20).cgColor,
            UIColor(red: 0.62, green: 0.68, blue: 0.60, alpha: 0.18).cgColor,
            UIColor(red: 0.62, green: 0.68, blue: 0.60, alpha: 0.22).cgColor,
        ]
        gradient.startPoint = CGPoint(x: 0, y: 0.5)
        gradient.endPoint = CGPoint(x: 1, y: 0.5)
        clip.layer.addSublayer(gradient)
        // 鼠尾草透色与玻璃卡 cardTint 同一档，动态色随深浅模式切换。
        let tint = UIView()
        tint.backgroundColor = UIColor { traits in
            UIColor(red: 0.55, green: 0.60, blue: 0.55,
                    alpha: traits.userInterfaceStyle == .dark ? 0.14 : 0.12)
        }
        tint.translatesAutoresizingMaskIntoConstraints = false
        clip.addSubview(tint)
        let stack = UIStackView(arrangedSubviews: buttons)
        stack.axis = .horizontal
        stack.distribution = .fillEqually
        stack.alignment = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        capsule.addSubview(stack)
        NSLayoutConstraint.activate([
            capsule.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            capsule.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            capsule.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            capsule.heightAnchor.constraint(equalToConstant: 44),
            clip.topAnchor.constraint(equalTo: capsule.topAnchor),
            clip.leadingAnchor.constraint(equalTo: capsule.leadingAnchor),
            clip.trailingAnchor.constraint(equalTo: capsule.trailingAnchor),
            clip.bottomAnchor.constraint(equalTo: capsule.bottomAnchor),
            effect.topAnchor.constraint(equalTo: clip.topAnchor),
            effect.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            effect.trailingAnchor.constraint(equalTo: clip.trailingAnchor),
            effect.bottomAnchor.constraint(equalTo: clip.bottomAnchor),
            tint.topAnchor.constraint(equalTo: clip.topAnchor),
            tint.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            tint.trailingAnchor.constraint(equalTo: clip.trailingAnchor),
            tint.bottomAnchor.constraint(equalTo: clip.bottomAnchor),
            stack.topAnchor.constraint(equalTo: capsule.topAnchor),
            stack.leadingAnchor.constraint(equalTo: capsule.leadingAnchor, constant: 6),
            stack.trailingAnchor.constraint(equalTo: capsule.trailingAnchor, constant: -6),
            stack.bottomAnchor.constraint(equalTo: capsule.bottomAnchor),
        ])
        updateAppearance()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        gradient.frame = clip.bounds
        capsule.layer.shadowPath = UIBezierPath(
            roundedRect: capsule.bounds, cornerRadius: 22).cgPath
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previous) {
            updateAppearance()
        }
    }

    /// 描边与投影随深浅模式取档，与玻璃栏表面一致。
    private func updateAppearance() {
        let dark = traitCollection.userInterfaceStyle == .dark
        clip.layer.borderColor = UIColor.white
            .withAlphaComponent(dark ? 0.18 : 0.60).cgColor
        capsule.layer.shadowOpacity = dark ? 0.35 : 0.14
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
    var onJumpDone: (() -> Void)? = nil
    /// 查找条的查找词与当前匹配：代码区实时高亮全部匹配，
    /// 当前匹配底色更深并滚动到可见处。
    var findQuery: String = ""
    var findCurrent: NSRange? = nil
    /// 当前文件诊断行（行号 → error/warning）：行号旁打点。
    var diagnosticLines: [Int: String] = [:]
    var isEditable = true
    /// 语法高亮、自动缩进、行号开关（设置里控制）。
    var highlight: Bool = true
    var autoIndent: Bool = true
    var showLineNumbers: Bool = true

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.showsVerticalScrollIndicator = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.backgroundColor = .clear
        let gutter = UITextView()
        gutter.backgroundColor = TweakBoxTheme.cardTintUIColor
        // 行号栏细描边，与代码玻璃卡描边同色。
        gutter.layer.borderWidth = 0.8
        gutter.layer.borderColor = UIColor { traits in
            UIColor(TweakBoxTheme.glassStroke(
                dark: traits.userInterfaceStyle == .dark))
        }.cgColor
        gutter.font = .monospacedSystemFont(ofSize: fontSize, weight: .regular)
        gutter.textColor = .secondaryLabel
        gutter.textAlignment = .right
        gutter.isEditable = false
        gutter.isSelectable = false
        gutter.isScrollEnabled = false
        // 与正文相同的顶部内边距，行号和代码行对齐。
        gutter.textContainerInset = UIEdgeInsets(top: 12, left: 0, bottom: 12, right: 8)
        gutter.textContainer.lineFragmentPadding = 0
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
        stack.alignment = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: scroll.topAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.bottomAnchor),
            stack.widthAnchor.constraint(equalTo: scroll.widthAnchor),
            // 内容短时也撑满可视高度，行号栏底色不半截。
            stack.heightAnchor.constraint(greaterThanOrEqualTo: scroll.heightAnchor),
        ])
        let gutterWidth = gutter.widthAnchor.constraint(equalToConstant: 44)
        gutterWidth.isActive = true
        context.coordinator.gutterWidth = gutterWidth
        context.coordinator.gutter = gutter
        context.coordinator.textView = textView
        context.coordinator.scrollView = scroll
        return scroll
    }

    func updateUIView(_ scroll: UIScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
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
            textView.isEditable = isEditable
            coordinator.gutter?.isHidden = !showLineNumbers
            coordinator.gutterWidth?.constant = showLineNumbers
                ? (diagnosticLines.isEmpty ? 44 : 56) : 0
            if coordinator.lastFindQuery != findQuery
                || coordinator.lastFindCurrent != findCurrent {
                coordinator.lastFindQuery = findQuery
                coordinator.lastFindCurrent = findCurrent
                coordinator.scheduleHighlight()
                if let findCurrent { coordinator.scrollTo(range: findCurrent) }
            }
            if coordinator.lastDiagnosticLines != diagnosticLines {
                coordinator.lastDiagnosticLines = diagnosticLines
                coordinator.updateGutter(force: true)
            }
        }
        // 跳转后清空待跳转状态，同一诊断可重复点击跳转。
        if let jump = pendingJump {
            coordinator.jump(to: jump)
            DispatchQueue.main.async { onJumpDone?() }
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: TweakBoxCodeTextView
        weak var gutter: UITextView?
        weak var textView: UITextView?
        weak var scrollView: UIScrollView?
        var gutterWidth: NSLayoutConstraint?
        private var lastLineCount = -1
        var lastFindQuery = ""
        var lastFindCurrent: NSRange?
        var lastDiagnosticLines: [Int: String] = [:]
        private var highlightWork: DispatchWorkItem?
        private var bracketRanges: [NSRange] = []

        init(_ parent: TweakBoxCodeTextView) { self.parent = parent }

        /// 键盘符号条：与状态栏同款悬浮玻璃胶囊，常用符号一键插入，撤销/重做。
        func makeAccessoryBar() -> UIView {
            func button(image: String? = nil, title: String? = nil,
                        insert: String? = nil, action: Selector) -> UIButton {
                let button = UIButton(type: .system)
                button.tintColor = TweakBoxTheme.accentUIColor
                if let image {
                    button.setImage(UIImage(
                        systemName: image,
                        withConfiguration: UIImage.SymbolConfiguration(
                            pointSize: 16, weight: .regular)), for: .normal)
                }
                if let title {
                    button.setTitle(title, for: .normal)
                    button.setTitleColor(TweakBoxTheme.accentUIColor, for: .normal)
                    button.titleLabel?.font = .systemFont(ofSize: 16)
                }
                button.accessibilityValue = insert
                button.addTarget(self, action: action, for: .touchUpInside)
                return button
            }
            func symbol(_ title: String, _ insert: String) -> UIButton {
                button(title: title, insert: insert, action: #selector(insertSymbol(_:)))
            }
            return TweakBoxKeyboardAccessoryBar(buttons: [
                button(image: "arrow.uturn.backward", action: #selector(undoEdit)),
                button(image: "arrow.uturn.forward", action: #selector(redoEdit)),
                symbol("Tab", "\t"), symbol("{ }", "{}"), symbol("( )", "()"),
                symbol("[ ]", "[]"), symbol("\" \"", "\"\""), symbol(";", ";"),
                symbol(":", ":"), symbol(".", "."),
                button(image: "keyboard.chevron.compact.down",
                       action: #selector(dismissKeyboard)),
            ])
        }

        @objc private func insertSymbol(_ sender: UIButton) {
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
                            let color = TweakBoxTheme.accentUIColor.withAlphaComponent(0.22)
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
            let work = DispatchWorkItem { [weak self] in self?.applyHighlight() }
            highlightWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
        }

        private func applyHighlight() {
            guard let textView else { return }
            // 中文输入法组字期间不碰文本，防抖后重试，
            // 避免打断拼音组字或清掉撤销栈。
            if textView.markedTextRange != nil {
                scheduleHighlight()
                return
            }
            let text = textView.text ?? ""
            guard text.utf8.count <= 512 * 1024 else { return }
            let font = UIFont.monospacedSystemFont(ofSize: parent.fontSize, weight: .regular)
            let storage = textView.textStorage
            let full = NSRange(location: 0, length: storage.length)
            // 只改属性不替换整篇 attributedText：光标、选区、
            // 撤销栈与括号底色都不受影响。
            storage.beginEditing()
            storage.addAttributes([.font: font, .foregroundColor: UIColor.label],
                                  range: full)
            storage.removeAttribute(.backgroundColor, range: full)
            bracketRanges = []
            func paint(_ pattern: String, _ color: UIColor) {
                guard let regex = try? NSRegularExpression(pattern: pattern) else { return }
                for match in regex.matches(in: text, range: full) {
                    storage.addAttribute(.foregroundColor, value: color, range: match.range)
                }
            }
            // 顺序：数字、关键字、Logos 指令、预处理、字符串、注释（后者覆盖前者）。
            if parent.highlight {
            paint("\\b\\d[\\w.]*\\b", .systemOrange)
            paint("\\b(import|struct|class|enum|extension|func|var|let|return|if|else|for|while|switch|case|guard|self|nil|true|false|void|int|BOOL|id|static|const|@interface|@implementation|@end|@property|@synthesize|@autoreleasepool)\\b", .systemPurple)
            paint("%(hook|end|orig|new|ctor|group|init|log|c)\\b", .systemPink)
            paint("(?m)^\\s*#\\w+.*$", .systemTeal)
            paint("\"(?:\\\\.|[^\"\\\\])*\"", .systemRed)
            paint("//[^\n]*", .secondaryLabel)
            paint("/\\*[\\s\\S]*?\\*/", .secondaryLabel)
            }
            // 查找匹配高亮盖在语法色之上：全部匹配淡底、当前匹配深底。
            if !parent.findQuery.isEmpty {
                let ns = text as NSString
                var at = 0
                while at < ns.length {
                    let match = ns.range(of: parent.findQuery, options: [],
                                         range: NSRange(location: at,
                                                        length: ns.length - at))
                    guard match.location != NSNotFound else { break }
                    let isCurrent = parent.findCurrent == match
                    storage.addAttribute(
                        .backgroundColor,
                        value: TweakBoxTheme.accentUIColor
                            .withAlphaComponent(isCurrent ? 0.42 : 0.20),
                        range: match)
                    at = match.location + max(match.length, 1)
                }
            }
            storage.endEditing()
        }

        /// 增量行号：行数没变不重建，大文件按键不卡。
        /// 诊断行在行号旁打点（错误红、警告橙），与原版 gutter 一致。
        func updateGutter(force: Bool = false) {
            guard let textView else { return }
            var lines = 1
            for byte in textView.text.utf8 where byte == 10 { lines += 1 }
            guard force || lines != lastLineCount else { return }
            lastLineCount = lines
            let font = UIFont.monospacedSystemFont(
                ofSize: parent.fontSize, weight: .regular)
            let result = NSMutableAttributedString()
            for line in 1...lines {
                if line > 1 { result.append(NSAttributedString(string: "\n")) }
                if let severity = parent.diagnosticLines[line] {
                    result.append(NSAttributedString(
                        string: "●",
                        attributes: [.font: font,
                                     .foregroundColor: severity == "error"
                                        ? UIColor.systemRed : UIColor.systemOrange]))
                }
                result.append(NSAttributedString(
                    string: String(line),
                    attributes: [.font: font,
                                 .foregroundColor: UIColor.secondaryLabel]))
            }
            gutter?.attributedText = result
        }

        /// 滚动到指定范围可见处（查找当前匹配用，不抢光标焦点）。
        func scrollTo(range: NSRange) {
            guard let textView, let scrollView,
                  let position = textView.position(
                    from: textView.beginningOfDocument, offset: range.location)
            else { return }
            let caret = textView.caretRect(for: position)
            let target = textView.convert(caret, to: scrollView)
            let y = min(max(0, target.minY - 80),
                        max(0, scrollView.contentSize.height
                            - scrollView.bounds.height))
            scrollView.setContentOffset(CGPoint(x: 0, y: y), animated: true)
        }

        /// Clang 列号按 UTF-8 字节计，UITextView 按 UTF-16 单元计。
        func jump(to diagnostic: TweakBoxDiagnostic) {
            guard let textView else { return }
            let text = textView.text ?? ""
            let offset = TweakBoxEditorView.utf16Offset(in: text, line: diagnostic.line, column: diagnostic.column)
            let range = NSRange(location: min(offset, (text as NSString).length), length: 0)
            textView.selectedRange = range
            // 内层文本视图不滚动，滚外层到光标矩形处。
            if let scrollView,
               let position = textView.position(from: textView.beginningOfDocument,
                                                offset: range.location) {
                let caret = textView.caretRect(for: position)
                let target = textView.convert(caret, to: scrollView)
                let y = min(max(0, target.minY - 80),
                            max(0, scrollView.contentSize.height
                                - scrollView.bounds.height))
                scrollView.setContentOffset(CGPoint(x: 0, y: y), animated: true)
            }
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
