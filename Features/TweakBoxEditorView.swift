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
                .background(.ultraThinMaterial)
            }
            if let current = currentFile {
                TweakBoxCodeTextView(text: $text, onChange: { isDirty = true },
                                  fontSize: tweakBoxCodeFontSize(editorFontSize),
                                  pendingJump: pendingJump)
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
                TweakBoxFindReplaceView(text: $text, onReplaceAll: { isDirty = true })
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
        .tweakBoxGlassMenu(isPresented: Binding(
            get: { menuFile != nil }, set: { if !$0 { menuFile = nil } }),
            title: menuFile?.lastPathComponent ?? "",
            items: menuFile.map { file in
                [
                    TweakBoxGlassMenuItem("打开", icon: "doc.text") { open(file) },
                    TweakBoxGlassMenuItem("分享当前源码", icon: "square.and.arrow.up") {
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
                                  disabled: currentFile == nil) { showFindReplace = true },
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
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { open(file) }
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
            Text(isDirty ? "未保存".tweakBoxLocalized : TweakBoxProjectRow.savedLabel(modificationDate(of: file)))
                .font(TweakBoxTheme.secondaryFont)
                .foregroundStyle(TweakBoxTheme.secondaryText)
            Button((isDirty ? "保存" : "已保存").tweakBoxLocalized) { _ = save() }
                .disabled(!isDirty)
                .font(TweakBoxTheme.secondaryFont)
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
        if let data = try? Data(contentsOf: file),
           let content = String(data: data, encoding: .utf8) {
            currentFile = file
            text = content
            isDirty = false
            if !opened.contains(file) { opened.append(file) }
            TweakBoxProjectStore.recordRecent(project.root)
        } else {
            errorMessage = "无法以文本打开“%@”。".tweakBoxFormat(file.lastPathComponent)
        }
    }

    private func close(_ file: URL) {
        if file == currentFile, !save() { return }
        opened.removeAll { $0 == file }
        if currentFile == file {
            currentFile = opened.last
            if let next = currentFile, let data = try? Data(contentsOf: next) {
                text = String(data: data, encoding: .utf8) ?? ""
                isDirty = false
            } else {
                text = ""
            }
        }
    }

    /// 保存当前文件；失败返回 false，调用方据此阻止切换。
    @discardableResult
    private func save() -> Bool {
        guard let file = currentFile, isDirty else { return true }
        do {
            try text.write(to: file, atomically: true, encoding: .utf8)
            isDirty = false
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
        guard !FileManager.default.fileExists(atPath: dest.path) else {
            errorMessage = "同名文件已存在，请使用其他名称。"
            return
        }
        do {
            // 配置里引用的路径（sources / forcedIncludes / prefixHeader）
            // 随文件一起改名，失败回滚。
            let oldRelative = file.path.replacingOccurrences(of: project.root.path + "/", with: "")
            let manifestURL = project.root.appendingPathComponent("TweakBox.json")
            var config = TweakBoxProjectStore.manifest(at: project.root)
            var changed = false
            for key in ["sources", "forcedIncludes"] {
                if let paths = config[key] as? [String] {
                    if paths.contains(oldRelative) { changed = true }
                    config[key] = paths.map { $0 == oldRelative ? name : $0 }
                }
            }
            if (config["prefixHeader"] as? String) == oldRelative {
                changed = true
                config["prefixHeader"] = name
            }
            let oldManifest = try? Data(contentsOf: manifestURL)
            try FileManager.default.moveItem(at: file, to: dest)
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
            text = (try? String(contentsOf: dest, encoding: .utf8)) ?? text
            reloadFiles()
        } catch { errorMessage = error.localizedDescription }
    }

    private func shareCurrentSource() {
        guard let file = currentFile else { return }
        _ = save()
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
            gutter.widthAnchor.constraint(equalToConstant: 44),
        ])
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
            }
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
            parent.onChange()
        }

        func updateGutter() {
            guard let textView else { return }
            let lines = max(1, textView.text.components(separatedBy: "\n").count)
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
    var onReplaceAll: () -> Void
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
                Button("查找下一个") { findNext() }
                Button("替换并查找下一个") { replaceAndFindNext() }
                Button("全部替换") { replaceAll() }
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
                Button("完成") { dismiss() }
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
        searchOffset = range.location + (replacement as NSString).length
        message = "已替换 1 处。"
    }

    private func replaceAll() {
        guard !query.isEmpty else { return }
        let count = text.components(separatedBy: query).count - 1
        guard count > 0 else { message = "没有匹配内容。"; return }
        text = text.replacingOccurrences(of: query, with: replacement)
        onReplaceAll()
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
                    .disabled(cancelling)
                }
            }
            if hasOutput {
                Section {
                    NavigationLink("构建日志") { TweakBoxLogView(project: project) }
                    NavigationLink("查看构建结果") { TweakBoxBuildResultsView(project: project) }
                }
            }
        }
        .tweakBoxPageStyle()
        .navigationTitle("构建项目")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !building {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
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
/// UTF-8 读写，保存失败弹窗提示，未保存关闭需确认放弃。
struct TweakBoxTextFileEditorView: View {
    let item: TweakBoxFileItem
    var onSaved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage("TweakBoxFont") private var editorFontSize = 14
    @State private var text = ""
    @State private var loaded = false
    @State private var isDirty = false
    @State private var showFindReplace = false
    @State private var errorMessage: String?
    @State private var showDiscardConfirm = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if loaded {
                    TweakBoxCodeTextView(text: $text, onChange: { isDirty = true },
                                      fontSize: tweakBoxCodeFontSize(editorFontSize))
                } else {
                    TweakBoxEmptyState(icon: "doc.text", title: "无法以文本打开“%@”。".tweakBoxFormat(item.name),
                                    detail: "文件不是 UTF-8 文本，请用预览查看。")
                    Spacer()
                }
                HStack {
                    Text(item.name).font(TweakBoxTheme.secondaryFont).lineLimit(1)
                    Spacer()
                    Text(isDirty ? "未保存".tweakBoxLocalized : "已保存".tweakBoxLocalized)
                        .font(TweakBoxTheme.secondaryFont)
                        .foregroundStyle(TweakBoxTheme.secondaryText)
                }
                .padding(.horizontal, TweakBoxTheme.pageInset)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial)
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
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { showFindReplace = true } label: {
                        Image(systemName: "magnifyingglass").tweakBoxGlassBarButton()
                    }
                    .accessibilityLabel("查找与替换")
                    .disabled(!loaded)
                    Button("保存") { save() }
                        .font(TweakBoxTheme.bodyFont.weight(.semibold))
                        .disabled(!loaded || !isDirty)
                }
            }
            .fullScreenCover(isPresented: $showFindReplace) {
                NavigationStack {
                    TweakBoxFindReplaceView(text: $text, onReplaceAll: { isDirty = true })
                }
            }
            .tweakBoxConfirmDialog(title: "放弃未保存的修改？", message: "关闭后未保存内容将丢失。",
                                confirmTitle: "放弃", destructive: true,
                                isPresented: $showDiscardConfirm) { dismiss() }
            .tweakBoxMessageDialog(title: "操作未完成", message: $errorMessage)
            .onAppear { load() }
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: item.url),
              let content = String(data: data, encoding: .utf8) else {
            errorMessage = "无法以文本打开“%@”。".tweakBoxFormat(item.name)
            return
        }
        text = content
        loaded = true
        isDirty = false
    }

    private func save() {
        do {
            try text.write(to: item.url, atomically: true, encoding: .utf8)
            isDirty = false
            onSaved()
        } catch {
            errorMessage = "保存失败：%@".tweakBoxFormat(error.localizedDescription)
        }
    }
}
