// TweakBox 项目编辑器：文件标签、代码编辑、构建入口；文件 Tab 文本编辑复用代码视图。
import SwiftUI
import UIKit

/// 编辑器字号：存储值为 0 时用默认 14。
func tweakBoxCodeFontSize(_ stored: Int) -> CGFloat {
    CGFloat(stored == 0 ? 14 : stored)
}

// MARK: - 编辑器页面

struct TweakBoxEditorView: View {
    @TweakBoxLanguageWatch private var languageWatch
    @AppStorage("TweakBoxFont") private var editorFontSize = 14
    @AppStorage("TweakBoxEditorHighlight") private var editorHighlight = true
    @AppStorage("TweakBoxEditorAutoIndent") private var editorAutoIndent = true
    @AppStorage("TweakBoxEditorLineNumbers") private var editorLineNumbers = true
    @AppStorage("TweakBoxShowHiddenFiles") private var showHiddenFiles = false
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
    /// 底部控制台展开的日志面板、构建结果与项目配置底部面板。
    @State private var showConsole = false
    @State private var showBuildResults = false
    @State private var showProjectSettings = false
    /// 构建状态住在编辑器层：控制台条显示进度/结果，不跳全屏。
    @State private var compiler = TweakBoxCompiler()
    @State private var building = false
    @State private var cancelling = false
    @State private var buildStatus: String?
    @State private var buildProgress = 0.0
    /// 最近一次构建诊断：行号旁打点用。
    @State private var diagnostics: [TweakBoxDiagnostic] = []
    @State private var keyboardVisible = false
    @State private var showNewFile = false
    @State private var newFileName = ""
    @State private var renameText = ""
    @State private var errorMessage: String?
    /// 文件长按菜单与操作共用实现（与文件页同一套）。
    @StateObject private var actions = TweakBoxFileActionCenter()
    /// 待重命名的文件（文件长按菜单与工程操作菜单共用）。
    @State private var renameFile: URL?
    @State private var showActionsMenu = false
    @State private var menuFile: URL?
    /// 待确认删除的文件（文件长按菜单与工程操作菜单共用）。
    @State private var deleteFile: URL?
    @State private var encoding: TweakBoxTextEncoding = .utf8
    @State private var loadedMTime: Date?
    @State private var showEncodingMenu = false
    @State private var showConflict = false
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

    /// 主内容、弹窗、全屏页与菜单链拆段，避免单条表达式过大触发类型检查超时。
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
        .onChange(of: showHiddenFiles) { _ in reloadFiles() }
        .onDisappear { saveForExit() }
    }

    /// 底部面板链：控制台日志、构建结果、项目配置
    /// 都是半屏起步可上拉的玻璃面板。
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
                                isDirty = true
                            },
                            onClose: { showFindReplace = false })
                    }
                    statusBar()
                } else {
                    // 没打开文件时文件列表兼作空状态，整页显示。
                    fileList
                }
                // 键盘弹出时收起控制台，代码区不被挤没；
                // 查找条要打字，保持显示。没打开文件构建时条也可见。
                if !keyboardVisible {
                    consoleBar
                }
            }
            fileDrawer
        }
        .background(TweakBoxGlassBackground())
        .tweakBoxGlassNavigationBar(title: project.name, localized: false)
        .toolbar {
            // 保存紧挨返回，仅有未保存修改时显示，保存成功后消失。
            if isDirty {
                ToolbarItem(placement: .topBarLeading) {
                    Button("保存".tweakBoxLocalized) { _ = save() }
                        .tweakBoxGlassBarTextButton(prominent: true)
                        .disabled(loadFailed)
                }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { showActionsMenu = true } label: {
                    Image(systemName: "ellipsis").tweakBoxGlassBarButton()
                }
                .accessibilityLabel("工程操作".tweakBoxLocalized)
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
                    .accessibilityLabel("关闭".tweakBoxLocalized)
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

    /// 打开文件标签页。
    @ViewBuilder
    private var tabBar: some View {
        if !opened.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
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
            .frame(height: 32)
        }
    }

    /// 代码编辑区。
    private var editorPane: some View {
        TweakBoxCodeTextView(text: $text, onChange: {
                              guard !loadFailed else { return }
                              isDirty = true
                          },
                          fontSize: tweakBoxCodeFontSize(editorFontSize),
                          findQuery: showFindReplace ? findQuery : "",
                          findCurrent: showFindReplace ? findCurrent : nil,
                          diagnosticLines: currentDiagnosticLines,
                          isEditable: !loadFailed,
                          onFind: { showFindReplace = true },
                          highlight: editorHighlight,
                          fileName: currentFile?.lastPathComponent ?? "",
                          autoIndent: editorAutoIndent,
                          showLineNumbers: editorLineNumbers)
            .tweakBoxCodePane()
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
            TweakBoxGlassMenuItem("新建文件", icon: "doc.badge.plus") {
                newFileName = ""; showNewFile = true
            },
            // 文件列表排序：选中项变深加粗，与文件页排序菜单同一选中态。
            TweakBoxGlassMenuItem("排序".tweakBoxLocalized + " · " + "日期".tweakBoxLocalized, icon: "arrow.up.arrow.down",
                                  selected: sortNewestFirst) {
                sortNewestFirst = true
            },
            TweakBoxGlassMenuItem("排序".tweakBoxLocalized + " · " + "名称".tweakBoxLocalized, icon: "arrow.up.arrow.down",
                                  selected: !sortNewestFirst) {
                sortNewestFirst = false
            },
        ]
        // 已在文件列表（整页列表或抽屉已打开）时不再显示「文件列表」，
        // 编辑器里才需要它打开抽屉。
        if currentFile != nil, !showFileList {
            items.insert(TweakBoxGlassMenuItem("文件列表", icon: "folder") {
                showFileList = true
                reloadFiles()
            }, at: 1)
        }
        if currentFile != nil {
            items.append(TweakBoxGlassMenuItem("重命名当前文件", icon: "pencil") {
                renameText = currentFile?.lastPathComponent ?? ""
                renameFile = currentFile
            })
        }
        items.append(TweakBoxGlassMenuItem("项目配置", icon: "gearshape") {
            showProjectSettings = true
        })
        if currentFile != nil, !loadFailed {
            items.append(TweakBoxGlassMenuItem("查找与替换", icon: "magnifyingglass") {
                showFindReplace = true
            })
        }
        if currentFile != nil {
            items.append(TweakBoxGlassMenuItem("分享", icon: "square.and.arrow.up") { shareCurrentFile() })
        }
        items.append(TweakBoxGlassMenuItem("构建日志", icon: "scroll") {
            showConsole = true
        })
        items.append(TweakBoxGlassMenuItem("分享构建结果", icon: "shippingbox") {
            showBuildResults = true
        })
        if currentFile != nil {
            items.append(TweakBoxGlassMenuItem("删除", icon: "trash") { deleteFile = currentFile })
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
        let showHidden = showHiddenFiles
        DispatchQueue.global(qos: .userInitiated).async {
            let fm = FileManager.default
            guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey]) else { return }
            var found: [URL] = []
            for case let url as URL in enumerator {
                let values = try? url.resourceValues(forKeys: [.isDirectoryKey])
                // 隐藏目录随「显示隐藏文件」开关展开，.git 永远排除
                // （内部文件成千上万且多为二进制）；隐藏配置文件
                // （.clang-format 等）一直可编辑。
                if values?.isDirectory == true {
                    if url.lastPathComponent == ".git"
                        || (!showHidden && url.lastPathComponent.hasPrefix(".")) {
                        enumerator.skipDescendants()
                    }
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
    /// 也不覆盖外部修改，未保存内容随离开丢弃。
    private func saveForExit() {
        guard currentFile != nil, isDirty, !loadFailed, !hasConflict else { return }
        _ = save()
    }

    private var hasConflict: Bool {
        guard let file = currentFile, let loaded = loadedMTime else { return false }
        return modificationDate(of: file) > loaded.addingTimeInterval(1)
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
                loadFailed = true
                isDirty = false
                showFileList = false
                errorMessage = "无法以文本打开“%@”。".tweakBoxFormat(
                    currentFile?.lastPathComponent ?? "")
            } else {
                text = ""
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
            try data.write(to: file, options: .atomic)
            isDirty = false
            loadedMTime = modificationDate(of: file)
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
    /// 配置引用、已打开标签、待粘贴路径同步更新。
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
    /// 不保存已删内容。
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
        TweakBoxFileClipboard.shared.remove([file])
        if file == currentFile {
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
        for diagnostic in diagnostics {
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

}

// MARK: - 编辑器标签

struct TweakBoxEditorTab: View {
    @TweakBoxLanguageWatch private var languageWatch
    @Environment(\.colorScheme) private var scheme
    let file: URL
    let isCurrent: Bool
    let isDirty: Bool
    var onSelect: () -> Void
    var onClose: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: TweakBoxTheme.fileSymbol(for: file.path))
                .font(.system(size: 11))
                .foregroundStyle(TweakBoxTheme.fileColor(for: file.path))
            Text(file.lastPathComponent)
                .font(.system(size: 12).weight(isCurrent ? .semibold : .regular))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 130, alignment: .leading)
            if isDirty {
                Circle().fill(TweakBoxTheme.accent).frame(width: 5, height: 5)
            }
            Button(action: onClose) {
                Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭".tweakBoxLocalized)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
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

// MARK: - GitHub 式代码配色

/// 代码区配色照 GitHub 编辑器：深色深底浅字、浅色白底深字，
/// 行号栏、当前行、语法色、符号浮条同一套色板随深浅模式切换；
/// 页面其余部分仍是应用整体玻璃风格，只有代码区用这套。
enum TweakBoxCodePalette {
    private static func rgb(_ hex: UInt32) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
    private static func dynamic(dark: UInt32, light: UInt32) -> UIColor {
        UIColor { $0.userInterfaceStyle == .dark ? rgb(dark) : rgb(light) }
    }
    static var background: UIColor { dynamic(dark: 0x0D1117, light: 0xFFFFFF) }
    static var gutterBackground: UIColor { dynamic(dark: 0x0D1117, light: 0xF6F8FA) }
    static var foreground: UIColor { dynamic(dark: 0xE6EDF3, light: 0x1F2328) }
    static var lineNumber: UIColor { dynamic(dark: 0x6E7681, light: 0x6E7781) }
    static var separator: UIColor { dynamic(dark: 0x21262D, light: 0xD1D9E0) }
    static var currentLine: UIColor { dynamic(dark: 0x161B22, light: 0xEFF1F3) }
    static var cursor: UIColor { dynamic(dark: 0x2F81F7, light: 0x0969DA) }
    static var keyword: UIColor { dynamic(dark: 0xFF7B72, light: 0xCF222E) }
    static var string: UIColor { dynamic(dark: 0xA5D6FF, light: 0x0A3069) }
    static var comment: UIColor { dynamic(dark: 0x8B949E, light: 0x59636E) }
    static var number: UIColor { dynamic(dark: 0x79C0FF, light: 0x0550AE) }
    static var type: UIColor { dynamic(dark: 0xFFA657, light: 0x953800) }
    static var function: UIColor { dynamic(dark: 0xD2A8FF, light: 0x8250DF) }
    static var invisible: UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? rgb(0x484F58).withAlphaComponent(0.85)
                : rgb(0xB7C0C8)
        }
    }
    static var findBackground: UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? rgb(0xBB8009).withAlphaComponent(0.40)
                : rgb(0xFFD43B).withAlphaComponent(0.45)
        }
    }
    static var accessoryBackground: UIColor { dynamic(dark: 0x161B22, light: 0xF6F8FA) }
    static var accessoryButton: UIColor { dynamic(dark: 0x21262D, light: 0xFFFFFF) }
    static var accessoryBorder: UIColor { dynamic(dark: 0x30363D, light: 0xD1D9E0) }
    static var backgroundColor: Color { Color(background) }
    static var separatorColor: Color { Color(separator) }

    /// 代码行段落：行高放宽到 GitHub 档，自动换行的续行与行首对齐。
    static var paragraphStyle: NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineHeightMultiple = 1.35
        style.lineBreakMode = .byWordWrapping
        return style
    }
}

extension View {
    /// 代码区外框：GitHub 底色整幅铺开，上下各一条细分隔线，
    /// 项目编辑器与文件文本编辑共用。
    func tweakBoxCodePane() -> some View {
        background(TweakBoxCodePalette.backgroundColor)
            .overlay(alignment: .top) {
                Rectangle().fill(TweakBoxCodePalette.separatorColor)
                    .frame(height: 0.5)
            }
            .overlay(alignment: .bottom) {
                Rectangle().fill(TweakBoxCodePalette.separatorColor)
                    .frame(height: 0.5)
            }
    }
}

/// 空白符可见：空格画小点、Tab 画箭头、换行画 ↵，与 GitHub 一致；
/// 只在绘制层画，不改文本本身。大文件跳过（上限与语法高亮同为 512K，分别按 UTF-16 单元/UTF-8 字节计）。
private final class TweakBoxCodeLayoutManager: NSLayoutManager {
    var codeFont = UIFont.monospacedSystemFont(ofSize: 14, weight: .regular)
    /// 空白符标记的字体、属性与宽度按字号缓存：绘制只发生在
    /// 可见区，但每个空格都量一次文本宽度会拖慢滚动帧率。
    private var cachedFontSize: CGFloat = 0
    private var cachedFont = UIFont.monospacedSystemFont(
        ofSize: 14, weight: .regular)
    private var cachedAttributes: [NSAttributedString.Key: Any] = [:]
    private var cachedAdvance: CGFloat = 0
    private var cachedMarkWidths: [String: CGFloat] = [:]

    private func markStyle() -> (font: UIFont,
                                  attributes: [NSAttributedString.Key: Any]) {
        if cachedFontSize != codeFont.pointSize {
            cachedFontSize = codeFont.pointSize
            cachedFont = UIFont.monospacedSystemFont(
                ofSize: codeFont.pointSize, weight: .regular)
            cachedAttributes = [
                .font: cachedFont,
                .foregroundColor: TweakBoxCodePalette.invisible,
            ]
            cachedAdvance = (" " as NSString)
                .size(withAttributes: cachedAttributes).width
            cachedMarkWidths = Dictionary(
                uniqueKeysWithValues: ["·", "→", "↵"].map {
                    ($0, ($0 as NSString)
                        .size(withAttributes: cachedAttributes).width)
                })
        }
        return (cachedFont, cachedAttributes)
    }

    override func drawBackground(forGlyphRange glyphsToShow: NSRange,
                                 at origin: CGPoint) {
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
        guard let storage = textStorage, storage.length <= 512 * 1024 else { return }
        let chars = characterRange(forGlyphRange: glyphsToShow,
                                   actualGlyphRange: nil)
        guard chars.length > 0 else { return }
        let ns = storage.string as NSString
        let (font, attributes) = markStyle()
        // 可见区字符一次批量取出，不逐字跨桥查询。
        var buffer = [unichar](repeating: 0, count: chars.length)
        ns.getCharacters(&buffer, range: chars)
        for (offsetInRange, character) in buffer.enumerated() {
            let index = chars.location + offsetInRange
            let mark: String
            switch character {
            case 32: mark = "·"
            case 9: mark = "→"
            case 10: mark = "↵"
            default: continue
            }
            let glyph = glyphRange(
                forCharacterRange: NSRange(location: index, length: 1),
                actualCharacterRange: nil).location
            let fragment = lineFragmentRect(forGlyphAt: glyph,
                                            effectiveRange: nil)
            let location = location(forGlyphAt: glyph)
            let markWidth = cachedMarkWidths[mark] ?? 0
            var x = origin.x + fragment.minX + location.x
            if mark == "↵" {
                // 换行符画在上一字形之后的行尾，不落到下一行行首。
                if index > 0 {
                    let previousGlyph = glyphRange(
                        forCharacterRange: NSRange(
                            location: index - 1, length: 1),
                        actualCharacterRange: nil).location
                    if let container = textContainer(
                        forGlyphAt: previousGlyph, effectiveRange: nil) {
                        x = origin.x + boundingRect(
                            forGlyphRange: NSRange(
                                location: previousGlyph, length: 1),
                            in: container).maxX + 2
                    }
                }
            } else if mark == "·" {
                // 空格是等宽字形，宽度已知，不逐个查包围盒；
                // Tab 宽度随制表位变化，才需要查实际包围盒。
                x += max(0, (cachedAdvance - markWidth) / 2)
            } else if let container = textContainer(
                forGlyphAt: glyph, effectiveRange: nil) {
                let width = boundingRect(
                    forGlyphRange: NSRange(location: glyph, length: 1),
                    in: container).width
                x += max(0, (width - markWidth) / 2)
            }
            let y = origin.y + fragment.minY + location.y - font.ascender
            (mark as NSString).draw(at: CGPoint(x: x, y: y),
                                    withAttributes: attributes)
        }
    }
}

// MARK: - 键盘符号条

/// 键盘上方符号条：照 GitHub 分组（撤销/重做、Tab 与符号、查找/收键盘），
/// 但整条做成悬浮胶囊、按钮做成胶囊块，底色与描边走 GitHub 色板
/// 随深浅模式切换；按钮多时条内横滑，不挤压变形，无滚动条。
private final class TweakBoxKeyboardAccessoryBar: UIView {
    private let capsule = UIView()

    init(groups: [[UIButton]]) {
        super.init(frame: CGRect(x: 0, y: 0, width: 0, height: 60))
        autoresizingMask = [.flexibleWidth]
        backgroundColor = .clear
        capsule.translatesAutoresizingMaskIntoConstraints = false
        capsule.backgroundColor = TweakBoxCodePalette.accessoryBackground
        capsule.layer.cornerRadius = 24
        capsule.layer.cornerCurve = .continuous
        capsule.layer.borderWidth = 0.5
        capsule.layer.borderColor = TweakBoxCodePalette.accessoryBorder.cgColor
        capsule.layer.shadowColor = UIColor.black.cgColor
        capsule.layer.shadowRadius = 18
        capsule.layer.shadowOffset = CGSize(width: 0, height: 6)
        capsule.layer.shadowOpacity = 0.18
        addSubview(capsule)
        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.alwaysBounceHorizontal = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        capsule.addSubview(scroll)
        let groupStacks = groups.map { buttons -> UIStackView in
            for button in buttons {
                button.widthAnchor.constraint(equalToConstant: 40).isActive = true
                button.heightAnchor.constraint(equalToConstant: 36).isActive = true
            }
            let stack = UIStackView(arrangedSubviews: buttons)
            stack.axis = .horizontal
            stack.spacing = 6
            stack.alignment = .center
            return stack
        }
        let stack = UIStackView(arrangedSubviews: groupStacks)
        stack.axis = .horizontal
        stack.spacing = 16
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            capsule.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            capsule.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            capsule.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            capsule.heightAnchor.constraint(equalToConstant: 48),
            scroll.topAnchor.constraint(equalTo: capsule.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: capsule.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: capsule.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: capsule.bottomAnchor),
            stack.leadingAnchor.constraint(
                equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 6),
            stack.trailingAnchor.constraint(
                equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -6),
            stack.topAnchor.constraint(
                equalTo: scroll.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(
                equalTo: scroll.contentLayoutGuide.bottomAnchor),
            stack.heightAnchor.constraint(
                equalTo: scroll.frameLayoutGuide.heightAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        capsule.layer.shadowPath = UIBezierPath(
            roundedRect: capsule.bounds, cornerRadius: 24).cgPath
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previous) {
            // 动态色本身会切换，CGColor 描边要手动刷新（胶囊与按钮）。
            capsule.layer.borderColor =
                TweakBoxCodePalette.accessoryBorder.cgColor
            func refreshBorders(in view: UIView) {
                if view is UIButton {
                    view.layer.borderColor =
                        TweakBoxCodePalette.accessoryBorder.cgColor
                }
                view.subviews.forEach(refreshBorders)
            }
            refreshBorders(in: capsule)
        }
    }
}

// MARK: - 代码文本视图（行号栏）

/// SwiftUI 包装的 UITextView，带随滚动的行号栏，等宽纯文本。
struct TweakBoxCodeTextView: UIViewRepresentable {
    @Binding var text: String
    var onChange: () -> Void
    var fontSize: CGFloat
    /// 查找条的查找词与当前匹配：代码区实时高亮全部匹配，
    /// 当前匹配底色更深并滚动到可见处。
    var findQuery: String = ""
    var findCurrent: NSRange? = nil
    /// 当前文件诊断行（行号 → error/warning）：行号旁打点。
    var diagnosticLines: [Int: String] = [:]
    var isEditable = true
    /// 符号条查找按钮：打开调用方的查找替换条。
    var onFind: (() -> Void)? = nil
    /// 语法高亮、自动缩进、行号开关（设置里控制）。
    var highlight: Bool = true
    /// 当前文件名：决定 tree-sitter 高亮语言，不支持的走通用正则。
    var fileName: String = ""
    var autoIndent: Bool = true
    var showLineNumbers: Bool = true

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        // 代码视图自身滚动、行号栏同步偏移：TextKit 只布局绘制
        // 可见区，长文件滚动不背整篇高度的图层。
        let containerView = UIView()
        containerView.backgroundColor = TweakBoxCodePalette.background
        let gutter = UITextView()
        gutter.backgroundColor = TweakBoxCodePalette.gutterBackground
        gutter.font = .monospacedSystemFont(ofSize: fontSize, weight: .regular)
        gutter.textColor = TweakBoxCodePalette.lineNumber
        gutter.textAlignment = .right
        gutter.isEditable = false
        gutter.isSelectable = false
        gutter.isUserInteractionEnabled = false
        gutter.showsVerticalScrollIndicator = false
        gutter.showsHorizontalScrollIndicator = false
        // 与正文相同的顶部内边距，行号和代码行对齐。
        gutter.textContainerInset = UIEdgeInsets(top: 12, left: 0, bottom: 12, right: 10)
        gutter.textContainer.lineFragmentPadding = 0
        gutter.translatesAutoresizingMaskIntoConstraints = false
        // 行号栏与代码之间的细分隔线，GitHub 式。
        let separator = UIView()
        separator.backgroundColor = TweakBoxCodePalette.separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        separator.widthAnchor.constraint(equalToConstant: 0.5).isActive = true
        // 自定义布局管理器画空白符小点/换行符，文本本身不动。
        let storage = NSTextStorage()
        let layout = TweakBoxCodeLayoutManager()
        layout.codeFont = .monospacedSystemFont(ofSize: fontSize, weight: .regular)
        storage.addLayoutManager(layout)
        let container = NSTextContainer()
        container.widthTracksTextView = true
        layout.addTextContainer(container)
        let textView = UITextView(frame: .zero, textContainer: container)
        textView.font = .monospacedSystemFont(ofSize: fontSize, weight: .regular)
        textView.autocapitalizationType = .none
        textView.autocorrectionType = .no
        textView.smartQuotesType = .no
        textView.smartDashesType = .no
        textView.showsVerticalScrollIndicator = false
        textView.showsHorizontalScrollIndicator = false
        textView.backgroundColor = TweakBoxCodePalette.background
        textView.textColor = TweakBoxCodePalette.foreground
        textView.tintColor = TweakBoxCodePalette.cursor
        textView.typingAttributes = [
            .font: UIFont.monospacedSystemFont(ofSize: fontSize, weight: .regular),
            .foregroundColor: TweakBoxCodePalette.foreground,
            .paragraphStyle: TweakBoxCodePalette.paragraphStyle,
        ]
        textView.inputAccessoryView = context.coordinator.makeAccessoryBar()
        textView.delegate = context.coordinator
        textView.translatesAutoresizingMaskIntoConstraints = false
        textView.textContainerInset = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        textView.textContainer.lineFragmentPadding = 0
        let stack = UIStackView(arrangedSubviews: [gutter, separator, textView])
        stack.axis = .horizontal
        stack.spacing = 0
        stack.alignment = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        containerView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: containerView.topAnchor),
            stack.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
        ])
        let gutterWidth = gutter.widthAnchor.constraint(equalToConstant: 52)
        gutterWidth.isActive = true
        context.coordinator.gutterWidth = gutterWidth
        context.coordinator.gutter = gutter
        context.coordinator.gutterSeparator = separator
        context.coordinator.layoutManager = layout
        context.coordinator.textView = textView
        return containerView
    }

    /// 代码区占满父级给的空间，不按内容高度撑高。
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIView,
                      context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 0, height: proposal.height ?? 0)
    }

    func updateUIView(_ containerView: UIView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        if let textView = coordinator.textView {
            if textView.font?.pointSize != fontSize {
                let font = UIFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
                textView.font = font
                coordinator.gutter?.font = font
                coordinator.layoutManager?.codeFont = font
                textView.typingAttributes = [
                    .font: font,
                    .foregroundColor: TweakBoxCodePalette.foreground,
                    .paragraphStyle: TweakBoxCodePalette.paragraphStyle,
                ]
                // 字号变化才需要整篇换字体/段落（低频操作）。
                let storage = textView.textStorage
                if storage.length > 0 {
                    storage.addAttributes([
                        .font: font,
                        .paragraphStyle: TweakBoxCodePalette.paragraphStyle,
                    ], range: NSRange(location: 0, length: storage.length))
                }
                coordinator.updateGutter(force: true)
                coordinator.scheduleHighlight()
            }
            if textView.text != text {
                // 外部换文本（切文件/替换全部/切编码）：带基础
                // 属性一次落盘，高亮只改颜色；
                // 当前行与括号状态随旧文本一并清掉。
                textView.attributedText = NSAttributedString(
                    string: text,
                    attributes: [
                        .font: UIFont.monospacedSystemFont(
                            ofSize: fontSize, weight: .regular),
                        .foregroundColor: TweakBoxCodePalette.foreground,
                        .paragraphStyle: TweakBoxCodePalette.paragraphStyle,
                    ])
                coordinator.resetForNewText()
                coordinator.updateGutter(force: true)
                coordinator.scheduleHighlight()
            }
            textView.isEditable = isEditable
            coordinator.gutter?.isHidden = !showLineNumbers
            coordinator.gutterSeparator?.isHidden = !showLineNumbers
            let gutterTargetWidth: CGFloat = showLineNumbers
                ? (diagnosticLines.isEmpty ? 52 : 64) : 0
            if coordinator.gutterWidth?.constant != gutterTargetWidth {
                coordinator.gutterWidth?.constant = gutterTargetWidth
                // 代码区宽度随之变化，布局落定后按新宽度重算占位。
                DispatchQueue.main.async { [weak coordinator] in
                    coordinator?.updateGutter(force: true)
                }
            }
            if coordinator.lastShowLineNumbers != showLineNumbers {
                coordinator.lastShowLineNumbers = showLineNumbers
                if showLineNumbers { coordinator.updateGutter(force: true) }
            }
            // 宽度变化（旋转/分屏）后换行位置变了，行号占位
            // 要按新宽度重算；等布局落定再算。
            let width = containerView.bounds.width
            if width > 0, abs(width - coordinator.lastContainerWidth) > 1 {
                let firstLayout = coordinator.lastContainerWidth == 0
                coordinator.lastContainerWidth = width
                if !firstLayout {
                    DispatchQueue.main.async { [weak coordinator] in
                        coordinator?.updateGutter(force: true)
                    }
                }
            }
            coordinator.refreshAccessory()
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
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        coordinator.dismissSymbolPopup()
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: TweakBoxCodeTextView
        weak var gutter: UITextView?
        weak var gutterSeparator: UIView?
        fileprivate var layoutManager: TweakBoxCodeLayoutManager?
        weak var textView: UITextView?
        private weak var undoButton: UIButton?
        private weak var redoButton: UIButton?
        private var currentLine = 1
        private var currentLineRange: NSRange?
        var gutterWidth: NSLayoutConstraint?
        private var lastLineCount = -1
        var lastFindQuery = ""
        var lastFindCurrent: NSRange?
        var lastDiagnosticLines: [Int: String] = [:]
        var lastShowLineNumbers = true
        var lastContainerWidth: CGFloat = 0
        private var highlightWork: DispatchWorkItem?
        private var bracketRanges: [NSRange] = []
        /// 语法高亮正则只编译一次，顺序与 applyHighlight 的
        /// 配色顺序一一对应（后者覆盖前者）。
        private static let highlightRegexes: [NSRegularExpression] = [
            "\\b\\d[\\w.]*\\b",
            "\\b[A-Z][A-Za-z0-9_]*\\b",
            "\\b[a-z_][A-Za-z0-9_]*(?=\\s*\\()",
            "\\b(import|struct|class|enum|extension|func|var|let|return|if|else|for|while|switch|case|guard|self|nil|true|false|void|int|BOOL|id|static|const|@interface|@implementation|@end|@property|@synthesize|@autoreleasepool)\\b",
            "%(hook|end|orig|new|ctor|group|init|log|c)\\b",
            "(?m)^\\s*#\\w+",
            "(?m)^\\s*#(?:import|include)\\s*<[^>\\n]+>",
            "\"(?:\\\\.|[^\"\\\\])*\"",
            "//[^\n]*",
            "/\\*[\\s\\S]*?\\*/",
        ].compactMap { try? NSRegularExpression(pattern: $0) }
        /// 行首偏移索引：文本变化时重建一次，光标行号二分查找，
        /// 选区变化时二分查找，不从头数换行。附带最长行与宽字符标记，
        /// 行号栏判断是否需要全量换行片段计算。
        private var lineStarts: [Int] = [0]
        private var indexedLength = -1
        private var maxLineLength = 0
        private var hasWideOrTab = false
        /// 行号栏里每行数字的范围：当前行变亮只改两行属性，
        /// 不整栏重建。
        private var gutterNumberRanges: [Int: NSRange] = [:]

        /// 外部换文本后清旧文本相关的行/括号/索引状态。
        func resetForNewText() {
            currentLine = 1
            currentLineRange = nil
            bracketRanges = []
            lastLineCount = -1
            indexedLength = -1
        }

        /// 重建行首索引（文本变化时调用，选区变化不重建）。
        private func rebuildLineIndexIfNeeded() {
            guard let textView else { return }
            let ns = textView.text as NSString
            guard indexedLength != ns.length else { return }
            indexedLength = ns.length
            lineStarts = [0]
            var searchFrom = 0
            while searchFrom < ns.length {
                let found = ns.range(
                    of: "\n",
                    range: NSRange(location: searchFrom,
                                   length: ns.length - searchFrom))
                guard found.location != NSNotFound else { break }
                lineStarts.append(found.location + 1)
                searchFrom = found.location + 1
            }
            maxLineLength = 0
            for index in lineStarts.indices {
                let end = index + 1 < lineStarts.count
                    ? lineStarts[index + 1] - 1 : ns.length
                maxLineLength = max(maxLineLength, end - lineStarts[index])
            }
            // Tab 展开宽度与宽字符都会让等宽估算失效，标记后
            // 行号栏走全量片段计算，保证续行占位准确。
            let wide = CharacterSet(charactersIn: "\t")
                .union(CharacterSet(
                    charactersIn: UnicodeScalar(128)!...UnicodeScalar(0xFFFF)!))
            hasWideOrTab = ns.rangeOfCharacter(from: wide).location
                != NSNotFound
        }

        /// 偏移所在行号（1 起），二分查找行首索引。
        private func lineNumber(forOffset offset: Int) -> Int {
            rebuildLineIndexIfNeeded()
            var low = 0
            var high = lineStarts.count - 1
            while low < high {
                let mid = (low + high + 1) / 2
                if lineStarts[mid] <= offset { low = mid } else { high = mid - 1 }
            }
            return low + 1
        }

        /// 代码滚动时行号栏同步偏移，两栏始终对齐。
        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard scrollView === textView else { return }
            gutter?.contentOffset.y = scrollView.contentOffset.y
        }

        /// 符号条长按浮层：Tab 长按出方向键移光标，其余符号键长按出
        /// 相关常用符号；浮层胶囊走 GitHub 色板随深浅模式切换。
        private enum SymbolPopupAction {
            case insert(String)
            case moveRight, moveLeft, moveUp, moveDown
        }
        private struct SymbolPopupItem {
            let title: String
            let action: SymbolPopupAction
            init(_ title: String, _ insert: String) {
                self.title = title
                action = .insert(insert)
            }
            init(title: String, action: SymbolPopupAction) {
                self.title = title
                self.action = action
            }
        }
        private var popupVariants: [ObjectIdentifier: [SymbolPopupItem]] = [:]
        private var popupPointer: UIView?
        private var popupCapsule: UIView?
        private var popupItemButtons: [UIButton] = []
        private var popupItems: [SymbolPopupItem] = []
        private var popupHighlight: Int?
        /// 被长按按钮在窗口里的位置，滑动选择的有效区由此与浮层拼出。
        private var popupAnchorFrame: CGRect = .zero
        private weak var popupScrollView: UIScrollView?
        /// 长按松手时按钮自身的点按要吞掉，避免浮层之外又插入原符号。
        private var suppressedTapButton: UIButton?
        private var suppressedTapTime: Date?

        init(_ parent: TweakBoxCodeTextView) { self.parent = parent }

        /// 键盘符号条：GitHub 分组胶囊浮条，撤销/重做、Tab 与符号、
        /// 查找/收键盘；没有对应功能的设置齿轮不加假按钮。
        func makeAccessoryBar() -> UIView {
            func button(image: String? = nil, title: String? = nil,
                        insert: String? = nil, label: String? = nil,
                        action: Selector) -> UIButton {
                let button = UIButton(type: .system)
                button.tintColor = TweakBoxCodePalette.foreground
                button.backgroundColor = TweakBoxCodePalette.accessoryButton
                button.layer.cornerRadius = 18
                button.layer.cornerCurve = .continuous
                button.layer.borderWidth = 0.5
                button.layer.borderColor =
                    TweakBoxCodePalette.accessoryBorder.cgColor
                if let image {
                    button.setImage(UIImage(
                        systemName: image,
                        withConfiguration: UIImage.SymbolConfiguration(
                            pointSize: 16, weight: .regular)), for: .normal)
                }
                if let title {
                    button.setTitle(title, for: .normal)
                    button.setTitleColor(TweakBoxCodePalette.foreground,
                                         for: .normal)
                    button.titleLabel?.font = .monospacedSystemFont(
                        ofSize: 15, weight: .regular)
                }
                button.accessibilityValue = insert
                button.accessibilityLabel = label
                button.addTarget(self, action: action, for: .touchUpInside)
                return button
            }
            func symbol(_ title: String, _ insert: String,
                        variants: [SymbolPopupItem]) -> UIButton {
                let item = button(title: title, insert: insert,
                                  action: #selector(insertSymbol(_:)))
                popupVariants[ObjectIdentifier(item)] = variants
                let longPress = UILongPressGestureRecognizer(
                    target: self, action: #selector(symbolLongPressed(_:)))
                longPress.minimumPressDuration = 0.35
                // 移动超过一点就让横滑接管，长按与条内横滑不冲突。
                longPress.allowableMovement = 12
                item.addGestureRecognizer(longPress)
                return item
            }
            func variants(_ pairs: [(String, String)]) -> [SymbolPopupItem] {
                pairs.map { SymbolPopupItem($0.0, $0.1) }
            }
            let undo = button(image: "arrow.uturn.backward", label: "撤销".tweakBoxLocalized,
                              action: #selector(undoEdit))
            let redo = button(image: "arrow.uturn.forward", label: "重做".tweakBoxLocalized,
                              action: #selector(redoEdit))
            undoButton = undo
            redoButton = redo
            // 逐条 append 构建，不写巨型嵌套数组字面量，
            // 避免类型检查器在符号表上超时。
            var symbols: [UIButton] = []
            let tabVariants: [SymbolPopupItem] = [
                SymbolPopupItem(title: "→", action: .moveRight),
                SymbolPopupItem(title: "←", action: .moveLeft),
                SymbolPopupItem(title: "↑", action: .moveUp),
                SymbolPopupItem(title: "↓", action: .moveDown),
            ]
            symbols.append(symbol("⇥", "\t", variants: tabVariants))
            symbols.append(symbol("(", "()", variants: variants([
                ("()", "()"), ("(", "("), (")", ")"),
                ("<>", "<>"), ("<", "<"), (">", ">")])))
            symbols.append(symbol("{", "{}", variants: variants([
                ("{}", "{}"), ("{", "{"), ("}", "}")])))
            symbols.append(symbol("[", "[]", variants: variants([
                ("[]", "[]"), ("[", "["), ("]", "]")])))
            symbols.append(symbol("\"", "\"\"", variants: variants([
                ("\"\"", "\"\""), ("''", "''"), ("``", "``"),
                ("\"", "\""), ("'", "'"), ("`", "`")])))
            symbols.append(symbol(";", ";", variants: variants([
                (";", ";"), (",", ","), ("?", "?")])))
            symbols.append(symbol(":", ":", variants: variants([
                (":", ":"), ("::", "::"), ("?.", "?."),
                ("?", "?")])))
            symbols.append(symbol(".", ".", variants: variants([
                (".", "."), (",", ","), ("->", "->"),
                ("...", "...")])))
            symbols.append(symbol("=", "=", variants: variants([
                ("=", "="), ("==", "=="), ("!=", "!="),
                ("<=", "<="), (">=", ">="), ("+=", "+="),
                ("-=", "-=")])))
            symbols.append(symbol("#", "#", variants: variants([
                ("#", "#"), ("@", "@"), ("$", "$"), ("%", "%"),
                ("&", "&"), ("*", "*"), ("+", "+"), ("-", "-"),
                ("/", "/"), ("\\", "\\"), ("|", "|"), ("~", "~"),
                ("^", "^"), ("!", "!")])))
            let find = button(image: "magnifyingglass", label: "查找与替换".tweakBoxLocalized,
                              action: #selector(openFind))
            let dismiss = button(
                image: "keyboard.chevron.compact.down",
                label: "收起键盘".tweakBoxLocalized,
                action: #selector(dismissKeyboard))
            let groups: [[UIButton]] = [[undo, redo], symbols, [find, dismiss]]
            return TweakBoxKeyboardAccessoryBar(groups: groups)
        }

        /// 撤销/重做无可撤销时变淡，与 GitHub 一致。
        func refreshAccessory() {
            let manager = textView?.undoManager
            undoButton?.alpha = manager?.canUndo == true ? 1 : 0.35
            redoButton?.alpha = manager?.canRedo == true ? 1 : 0.35
        }

        @objc private func insertSymbol(_ sender: UIButton) {
            // 长按松手触发的点按吞掉，只走浮层选择。
            if sender === suppressedTapButton,
               let at = suppressedTapTime, Date().timeIntervalSince(at) < 0.6 {
                suppressedTapButton = nil
                suppressedTapTime = nil
                return
            }
            guard let insert = sender.accessibilityValue else { return }
            insertIntoEditor(insert)
        }

        private func insertIntoEditor(_ insert: String) {
            guard let textView else { return }
            textView.insertText(insert)
            // 成对符号把光标放回中间。
            if ["()", "{}", "[]", "<>", "\"\"", "''", "``"].contains(insert) {
                let at = textView.selectedRange.location
                textView.selectedRange = NSRange(location: max(0, at - 1), length: 0)
            }
            refreshAccessory()
        }

        // MARK: 符号条长按浮层

        /// 长按出浮层，照 GitHub 交互：手指不松开滑动，高亮跟随；
        /// 松手选中高亮项执行/插入，滑出有效区高亮消失、松手取消。
        /// 原地松手选默认高亮的第一项（Tab 为 →，符号键为原符号）。
        /// 浮层开着时条内横滑暂停，松手恢复。
        @objc private func symbolLongPressed(_ gesture: UILongPressGestureRecognizer) {
            guard let button = gesture.view as? UIButton else { return }
            switch gesture.state {
            case .began:
                suppressedTapButton = button
                suppressedTapTime = Date()
                showSymbolPopup(for: button)
            case .changed:
                guard let capsule = popupCapsule else { return }
                let point = gesture.location(in: button.window)
                // 有效区：浮层与被长按按钮拼起再外扩一点，
                // 手指还在按钮上微动时高亮不丢，滑远了才取消。
                let zone = capsule.frame.union(popupAnchorFrame)
                    .insetBy(dx: -24, dy: -24)
                guard zone.contains(point) else {
                    setPopupHighlight(nil, haptic: true)
                    return
                }
                // 取离手指最近的一项，滑动时高亮平滑跟随。
                var found: Int?
                var nearest = CGFloat.greatestFiniteMagnitude
                for (index, item) in popupItemButtons.enumerated() {
                    let center = item.convert(
                        CGPoint(x: item.bounds.midX, y: item.bounds.midY),
                        to: button.window)
                    let distance = hypot(point.x - center.x,
                                         point.y - center.y)
                    if distance < nearest {
                        nearest = distance
                        found = index
                    }
                }
                setPopupHighlight(found, haptic: true)
            case .ended:
                if let popupHighlight, popupItems.indices.contains(popupHighlight) {
                    performPopupItem(popupItems[popupHighlight])
                }
                dismissSymbolPopup()
            case .cancelled, .failed:
                dismissSymbolPopup()
            default:
                break
            }
        }

        private func showSymbolPopup(for button: UIButton) {
            dismissSymbolPopup()
            guard let window = button.window,
                  let items = popupVariants[ObjectIdentifier(button)],
                  !items.isEmpty else { return }
            popupItems = items
            var ancestor: UIView? = button
            while let view = ancestor {
                if let scroll = view as? UIScrollView {
                    popupScrollView = scroll
                    scroll.isScrollEnabled = false
                    break
                }
                ancestor = view.superview
            }
            // 胶囊尺寸按内容算，符号多时折行，不超出屏幕。
            let font = UIFont.monospacedSystemFont(ofSize: 16, weight: .regular)
            let widths = items.map {
                max(CGFloat(44), ($0.title as NSString).size(
                    withAttributes: [.font: font]).width + 24)
            }
            let spacing: CGFloat = 4
            let padding: CGFloat = 6
            let itemHeight: CGFloat = 44
            let maxContentWidth = window.bounds.width - 24 - padding * 2
            var rows: [[Int]] = [[]]
            var rowWidth: CGFloat = 0
            for index in items.indices {
                let add = rows[rows.count - 1].isEmpty
                    ? widths[index] : widths[index] + spacing
                if rowWidth + add > maxContentWidth,
                   !rows[rows.count - 1].isEmpty {
                    rows.append([index])
                    rowWidth = widths[index]
                } else {
                    rows[rows.count - 1].append(index)
                    rowWidth += add
                }
            }
            let contentWidth = rows.map { row in
                row.reduce(CGFloat(0)) { $0 + widths[$1] }
                    + spacing * CGFloat(max(0, row.count - 1))
            }.max() ?? 0
            let capsuleWidth = contentWidth + padding * 2
            let capsuleHeight = CGFloat(rows.count) * itemHeight
                + spacing * CGFloat(max(0, rows.count - 1)) + padding * 2
            let anchor = button.convert(button.bounds, to: window)
            popupAnchorFrame = anchor
            let x = min(max(12, anchor.midX - capsuleWidth / 2),
                        max(12, window.bounds.width - 12 - capsuleWidth))
            let y = max(window.safeAreaInsets.top + 8,
                        anchor.minY - capsuleHeight - 10)
            let capsule = UIView(frame: CGRect(
                x: x, y: y, width: capsuleWidth, height: capsuleHeight))
            capsule.backgroundColor = TweakBoxCodePalette.accessoryBackground
            capsule.layer.cornerRadius = 20
            capsule.layer.cornerCurve = .continuous
            capsule.layer.borderWidth = 0.5
            capsule.layer.borderColor = TweakBoxCodePalette.accessoryBorder.cgColor
            capsule.layer.shadowColor = UIColor.black.cgColor
            capsule.layer.shadowRadius = 18
            capsule.layer.shadowOffset = CGSize(width: 0, height: 6)
            capsule.layer.shadowOpacity = 0.22
            capsule.layer.shadowPath = UIBezierPath(
                roundedRect: capsule.bounds, cornerRadius: 20).cgPath
            // 指向被长按按钮的小尖角，与胶囊同底同描边。
            let pointer = UIView(frame: CGRect(
                x: anchor.midX - 6, y: y + capsuleHeight - 7,
                width: 12, height: 12))
            pointer.backgroundColor = TweakBoxCodePalette.accessoryBackground
            pointer.layer.borderWidth = 0.5
            pointer.layer.borderColor = TweakBoxCodePalette.accessoryBorder.cgColor
            pointer.transform = CGAffineTransform(rotationAngle: .pi / 4)
            window.addSubview(pointer)
            popupPointer = pointer
            window.addSubview(capsule)
            popupCapsule = capsule
            popupItemButtons = []
            for (rowIndex, row) in rows.enumerated() {
                let width = row.reduce(CGFloat(0)) { $0 + widths[$1] }
                    + spacing * CGFloat(max(0, row.count - 1))
                var itemX = (capsuleWidth - width) / 2
                for index in row {
                    let item = UIButton(type: .system)
                    item.frame = CGRect(
                        x: itemX,
                        y: padding + CGFloat(rowIndex) * (itemHeight + spacing),
                        width: widths[index], height: itemHeight)
                    item.layer.cornerRadius = 14
                    item.layer.cornerCurve = .continuous
                    item.setTitle(items[index].title, for: .normal)
                    item.titleLabel?.font = font
                    item.accessibilityLabel = items[index].title
                    // 只作高亮展示，滑动选择走长按手势本身。
                    item.isUserInteractionEnabled = false
                    capsule.addSubview(item)
                    popupItemButtons.append(item)
                    itemX += widths[index] + spacing
                }
            }
            // 默认高亮第一项，与 GitHub 长按 Tab 高亮 → 一致。
            setPopupHighlight(0, haptic: false)
            capsule.alpha = 0
            pointer.alpha = 0
            capsule.transform = CGAffineTransform(scaleX: 0.92, y: 0.92)
            UIView.animate(withDuration: 0.15) {
                capsule.alpha = 1
                pointer.alpha = 1
                capsule.transform = .identity
            }
            TweakBoxHaptics.light()
        }

        private func setPopupHighlight(_ index: Int?, haptic: Bool) {
            guard index != popupHighlight || haptic == false else { return }
            if haptic, index != nil, index != popupHighlight {
                TweakBoxHaptics.selection()
            }
            popupHighlight = index
            for (itemIndex, item) in popupItemButtons.enumerated() {
                let selected = itemIndex == index
                item.backgroundColor = selected
                    ? TweakBoxCodePalette.cursor : .clear
                item.setTitleColor(selected
                    ? .white : TweakBoxCodePalette.foreground, for: .normal)
            }
        }

        func dismissSymbolPopup() {
            popupScrollView?.isScrollEnabled = true
            popupScrollView = nil
            popupPointer?.removeFromSuperview()
            popupCapsule?.removeFromSuperview()
            popupPointer = nil
            popupCapsule = nil
            popupItemButtons = []
            popupItems = []
            popupHighlight = nil
        }

        private func performPopupItem(_ item: SymbolPopupItem) {
            switch item.action {
            case .insert(let insert):
                insertIntoEditor(insert)
            case .moveRight, .moveLeft, .moveUp, .moveDown:
                moveCursor(item.action)
            }
        }

        /// 方向键移光标：左右按字形走，有选区先收拢到选区两端；
        /// 上下按行走并尽量保持列位置。
        private func moveCursor(_ action: SymbolPopupAction) {
            guard let textView else { return }
            let ns = textView.text as NSString
            let selection = textView.selectedRange
            let cursor = selection.location
            var target = cursor
            switch action {
            case .moveRight:
                if selection.length > 0 {
                    target = NSMaxRange(selection)
                } else if cursor < ns.length {
                    target = NSMaxRange(
                        ns.rangeOfComposedCharacterSequence(at: cursor))
                }
            case .moveLeft:
                if selection.length > 0 {
                    target = cursor
                } else if cursor > 0 {
                    target = ns.rangeOfComposedCharacterSequence(
                        at: cursor - 1).location
                }
            case .moveUp:
                let line = ns.lineRange(
                    for: NSRange(location: cursor, length: 0))
                if line.location > 0 {
                    let previous = ns.lineRange(
                        for: NSRange(location: line.location - 1, length: 0))
                    target = previous.location + min(
                        cursor - line.location, lineLength(ns, previous))
                }
            case .moveDown:
                let line = ns.lineRange(
                    for: NSRange(location: cursor, length: 0))
                if NSMaxRange(line) < ns.length {
                    let next = ns.lineRange(
                        for: NSRange(location: NSMaxRange(line), length: 0))
                    target = next.location + min(
                        cursor - line.location, lineLength(ns, next))
                }
            case .insert(_):
                return
            }
            textView.selectedRange = NSRange(location: target, length: 0)
            if let position = textView.position(
                   from: textView.beginningOfDocument, offset: target) {
                let caret = textView.caretRect(for: position)
                let visible = CGRect(origin: textView.contentOffset,
                                     size: textView.bounds.size)
                if caret.minY < visible.minY + 40
                    || caret.maxY > visible.maxY - 40 {
                    scrollTo(range: NSRange(location: target, length: 0))
                }
            }
            refreshAccessory()
        }

        /// 行内容长度（不含行尾换行），上下移光标算列位置用。
        private func lineLength(_ ns: NSString, _ line: NSRange) -> Int {
            var length = line.length
            if length > 0, ns.character(at: NSMaxRange(line) - 1) == 10 {
                length -= 1
            }
            return length
        }

        @objc private func undoEdit() {
            textView?.undoManager?.undo()
            refreshAccessory()
        }
        @objc private func redoEdit() {
            textView?.undoManager?.redo()
            refreshAccessory()
        }
        @objc private func openFind() {
            dismissSymbolPopup()
            parent.onFind?()
        }
        @objc private func dismissKeyboard() {
            dismissSymbolPopup()
            textView?.resignFirstResponder()
        }

        func textViewDidChange(_ textView: UITextView) {
            parent.text = textView.text
            indexedLength = -1
            updateGutter()
            scheduleHighlight()
            refreshAccessory()
            parent.onChange()
        }

        /// 当前行：整行铺 GitHub 当前行底色，行号同步变亮；
        /// 只动底色属性，不碰文本、光标与撤销栈。
        private func refreshCurrentLine() {
            guard let textView else { return }
            let storage = textView.textStorage
            if let old = currentLineRange,
               NSMaxRange(old) <= storage.length {
                storage.removeAttribute(.backgroundColor, range: old)
            }
            currentLineRange = nil
            let ns = textView.text as NSString
            let cursor = min(textView.selectedRange.location, ns.length)
            let range = ns.lineRange(for: NSRange(location: cursor, length: 0))
            if range.length > 0 {
                storage.addAttribute(.backgroundColor,
                                     value: TweakBoxCodePalette.currentLine,
                                     range: range)
                currentLineRange = range
            }
            let line = lineNumber(forOffset: cursor)
            if line != currentLine {
                let previous = currentLine
                currentLine = line
                updateGutterCurrentLine(from: previous, to: line)
            }
        }

        /// 当前行行号变亮/还原：只改行号栏里新旧两行数字的
        /// 属性，不整栏重建、不全量布局。
        private func updateGutterCurrentLine(from previous: Int, to line: Int) {
            guard parent.showLineNumbers, let gutter else { return }
            let storage = gutter.textStorage
            func restyle(_ number: Int, current: Bool) {
                guard let range = gutterNumberRanges[number],
                      NSMaxRange(range) <= storage.length else { return }
                storage.addAttributes([
                    .font: UIFont.monospacedSystemFont(
                        ofSize: parent.fontSize,
                        weight: current ? .semibold : .regular),
                    .foregroundColor: current
                        ? TweakBoxCodePalette.foreground
                        : TweakBoxCodePalette.lineNumber,
                ], range: range)
            }
            restyle(previous, current: false)
            restyle(line, current: true)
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
            // 先清括号底色再铺当前行，避免清出缺口；括号随后盖回。
            refreshCurrentLine()
            refreshAccessory()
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
                // 分块批量取字符扫描：不配对的括号要扫到文件
                // 另一端，逐字跨桥查询在长文件里会卡选区变化。
                while i >= 0 && i < ns.length {
                    let chunkStart = step > 0 ? i : max(0, i - 8191)
                    let chunkLength = step > 0
                        ? min(8192, ns.length - i)
                        : i - chunkStart + 1
                    var buffer = [unichar](
                        repeating: 0, count: chunkLength)
                    ns.getCharacters(
                        &buffer,
                        range: NSRange(location: chunkStart,
                                       length: chunkLength))
                    var j = i
                    while j >= chunkStart
                            && j < chunkStart + chunkLength {
                        let c = buffer[j - chunkStart]
                        if c == ch { depth += 1 }
                        if c == mate {
                            depth -= 1
                            if depth == 0 {
                                let color = TweakBoxCodePalette.cursor
                                    .withAlphaComponent(0.30)
                                for r in [NSRange(location: at, length: 1),
                                          NSRange(location: j, length: 1)] {
                                    storage.addAttribute(
                                        .backgroundColor, value: color,
                                        range: r)
                                    bracketRanges.append(r)
                                }
                                return
                            }
                        }
                        j += step
                    }
                    i = j
                }
                return
            }
        }

        /// tree-sitter 捕获名到 GitHub 配色的映射，
        /// 返回 nil 表示保持前景色（标点、普通变量等）。
        private static func captureColor(_ capture: String) -> UIColor? {
            let head = capture.split(separator: ".").first.map(String.init) ?? capture
            switch head {
            case "keyword", "label", "escape", "tag":
                return TweakBoxCodePalette.keyword
            case "string", "character":
                return TweakBoxCodePalette.string
            case "comment":
                return TweakBoxCodePalette.comment
            case "number", "boolean", "constant", "property", "field":
                return TweakBoxCodePalette.number
            case "type", "constructor", "attribute", "module", "namespace":
                return TweakBoxCodePalette.type
            case "function", "method":
                return TweakBoxCodePalette.function
            case "variable":
                return capture.hasSuffix("builtin")
                    ? TweakBoxCodePalette.keyword : nil
            default:
                return nil
            }
        }

        /// 语法高亮：防抖后整篇着色，保留光标；大文件跳过防卡。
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
            // 只改颜色属性不替换整篇 attributedText：光标、选区、
            // 撤销栈不受影响，排版也不因每次高亮整篇失效。
            // 字体/段落只在确有异样（粘贴富文本带入）时才整篇
            // 归一，平时跳过，避免长文件每次停顿都全量重排。
            var needsBaseStyle = false
            if storage.length > 0 {
                storage.enumerateAttribute(.font, in: full) { value, _, stop in
                    let existing = value as? UIFont
                    if existing?.pointSize != font.pointSize
                        || existing?.fontName != font.fontName {
                        needsBaseStyle = true
                        stop.pointee = true
                    }
                }
            }
            storage.beginEditing()
            if needsBaseStyle {
                storage.addAttributes([
                    .font: font,
                    .paragraphStyle: TweakBoxCodePalette.paragraphStyle,
                ], range: full)
            }
            storage.addAttribute(
                .foregroundColor, value: TweakBoxCodePalette.foreground,
                range: full)
            storage.removeAttribute(.backgroundColor, range: full)
            bracketRanges = []
            currentLineRange = nil
            // GitHub 配色，顺序：数字、类型、函数、关键字、Logos 指令、
            // 预处理、字符串、注释（后者覆盖前者）。
            if parent.highlight,
               let language = TweakBoxTreeSitter.language(forFileName: parent.fileName) {
                // tree-sitter 真解析高亮：捕获名映射 GitHub 配色。
                for item in TweakBoxTreeSitter.highlights(forText: text,
                                                         language: language) {
                    if let color = Self.captureColor(item.capture) {
                        storage.addAttribute(.foregroundColor, value: color,
                                             range: item.range)
                    }
                }
                // Logos 指令不在 ObjC 语法里，叠一层小规则。
                if ["x", "xm"].contains(
                    (parent.fileName as NSString).pathExtension.lowercased()) {
                    let logos = try? NSRegularExpression(
                        pattern: "%(hook|end|orig|new|ctor|group|init|log|c)\\b")
                    for match in logos?.matches(in: text, range: full) ?? [] {
                        storage.addAttribute(.foregroundColor,
                                             value: TweakBoxCodePalette.keyword,
                                             range: match.range)
                    }
                }
            } else if parent.highlight {
                let colors = [
                    TweakBoxCodePalette.number, TweakBoxCodePalette.type,
                    TweakBoxCodePalette.function, TweakBoxCodePalette.keyword,
                    TweakBoxCodePalette.keyword, TweakBoxCodePalette.keyword,
                    TweakBoxCodePalette.string, TweakBoxCodePalette.string,
                    TweakBoxCodePalette.comment, TweakBoxCodePalette.comment,
                ]
                for (regex, color) in zip(Self.highlightRegexes, colors) {
                    for match in regex.matches(in: text, range: full) {
                        storage.addAttribute(
                            .foregroundColor, value: color,
                            range: match.range)
                    }
                }
            }
            // 当前行底色先铺，查找匹配再盖在其上。
            refreshCurrentLine()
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
                        value: TweakBoxCodePalette.findBackground
                            .withAlphaComponent(isCurrent ? 0.85 : 0.45),
                        range: match)
                    at = match.location + max(match.length, 1)
                }
            }
            storage.endEditing()
            // 高亮不改变行数与换行，行号栏不用跟着重建。
        }

        /// 增量行号：行数没变不重建，大文件按键不卡。
        /// 诊断行在行号旁打点（错误红、警告橙），与 GitHub gutter 一致。
        func updateGutter(force: Bool = false) {
            guard let textView else { return }
            rebuildLineIndexIfNeeded()
            let lines = lineStarts.count
            guard force || lines != lastLineCount else { return }
            lastLineCount = lines
            // 行号关着时不构建，重新打开时由 updateUIView 强制重建。
            guard parent.showLineNumbers else { return }
            let font = UIFont.monospacedSystemFont(
                ofSize: parent.fontSize, weight: .regular)
            // 自动换行续行在行号栏留空行占位，行号与代码行始终对齐。
            // 纯 ASCII 且最长行放得下时不可能换行，跳过全量布局与
            // 片段枚举；有宽字符/Tab 或长行才走全量计算。
            var fragmentsPerLine: [Int: Int] = [:]
            if let layoutManager, let container = layoutManager.textContainers.first,
               container.size.width > 0, textView.textStorage.length > 0,
               textView.text.utf8.count <= 256 * 1024 {
                let advance = (" " as NSString).size(
                    withAttributes: [.font: font]).width
                let capacity = advance > 0
                    ? Int(container.size.width / advance) : 0
                if hasWideOrTab || maxLineLength > capacity {
                    layoutManager.ensureLayout(for: container)
                    var line = 1
                    var nextLineStart = 1
                    layoutManager.enumerateLineFragments(
                        forGlyphRange: NSRange(
                            location: 0,
                            length: layoutManager.numberOfGlyphs)) {
                            _, _, _, glyphRange, _ in
                        // 末尾空行片段可能没有字形，按最后一行计。
                        guard glyphRange.location
                                < layoutManager.numberOfGlyphs else {
                            fragmentsPerLine[lines, default: 0] += 1
                            return
                        }
                        let charIndex = layoutManager.characterRange(
                            forGlyphRange: NSRange(
                                location: glyphRange.location, length: 1),
                            actualGlyphRange: nil).location
                        while nextLineStart < self.lineStarts.count,
                              self.lineStarts[nextLineStart] <= charIndex {
                            line += 1
                            nextLineStart += 1
                        }
                        fragmentsPerLine[line, default: 0] += 1
                    }
                }
            }
            // 整串一次成型、基础属性一次铺满，再点当前行与诊断点，
            // 不逐行拼带属性的片段（行数多时差距明显）。
            var segments: [String] = []
            segments.reserveCapacity(lines)
            var numberRanges: [Int: NSRange] = [:]
            var dotRanges: [(NSRange, String)] = []
            var offset = 0
            for line in 1...lines {
                var segment = ""
                if let severity = parent.diagnosticLines[line] {
                    dotRanges.append(
                        (NSRange(location: offset, length: 1), severity))
                    segment += "●"
                }
                let number = String(line)
                numberRanges[line] = NSRange(
                    location: offset + segment.count, length: number.count)
                segment += number
                segment += String(
                    repeating: "\n",
                    count: max(1, fragmentsPerLine[line] ?? 1) - 1)
                segments.append(segment)
                offset += segment.count + 1
            }
            let result = NSMutableAttributedString(
                string: segments.joined(separator: "\n"),
                attributes: [
                    .font: font,
                    .foregroundColor: TweakBoxCodePalette.lineNumber,
                    .paragraphStyle: TweakBoxCodePalette.paragraphStyle,
                ])
            // 当前行行号变亮加粗，其余 GitHub 灰。
            if let range = numberRanges[currentLine] {
                result.addAttributes([
                    .font: UIFont.monospacedSystemFont(
                        ofSize: parent.fontSize, weight: .semibold),
                    .foregroundColor: TweakBoxCodePalette.foreground,
                ], range: range)
            }
            for (range, severity) in dotRanges {
                result.addAttribute(
                    .foregroundColor,
                    value: severity == "error"
                        ? UIColor.systemRed : UIColor.systemOrange,
                    range: range)
            }
            gutterNumberRanges = numberRanges
            gutter?.attributedText = result
            // 重建行号文本会重置其滚动偏移，恢复与代码对齐。
            gutter?.contentOffset.y = textView.contentOffset.y
        }

        /// 滚动到指定范围可见处（查找当前匹配用，不抢光标焦点）。
        func scrollTo(range: NSRange) {
            guard let textView,
                  let position = textView.position(
                    from: textView.beginningOfDocument, offset: range.location)
            else { return }
            let caret = textView.caretRect(for: position)
            let maxY = max(0, textView.contentSize.height
                           - textView.bounds.height
                           + textView.adjustedContentInset.bottom)
            let y = min(max(-textView.adjustedContentInset.top,
                            caret.minY - 80), maxY)
            textView.setContentOffset(CGPoint(x: 0, y: y), animated: true)
        }
    }
}

