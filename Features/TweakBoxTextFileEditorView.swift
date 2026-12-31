// TweakBox 文本编辑：查找替换、构建面板、文件 Tab 文本编辑、编码与草稿。
import SwiftUI
import UIKit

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
    @FocusState private var fieldFocused: Bool

    var body: some View {
        Form {
            Section {
                TextField("查找", text: $query).tweakBoxGlassField()
                    .submitLabel(.search)
                    .focused($fieldFocused)
                    .onSubmit { findNext() }
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .tweakBoxListRow(vertical: 5)
                TextField("替换为", text: $replacement).tweakBoxGlassField()
                    .submitLabel(.done)
                    .focused($fieldFocused)
                    .onSubmit { fieldFocused = false }
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .tweakBoxListRow(vertical: 5)
            } header: {
                TweakBoxSectionTitle("查找与替换")
            }
            Section {
                Button { findNext() } label: {
                    TweakBoxListRow(icon: "magnifyingglass", title: "查找下一个".tweakBoxLocalized) {
                        TweakBoxChevron()
                    }
                }
                .buttonStyle(.plain)
                .tweakBoxListRow(vertical: 4)
                Button { replaceAndFindNext() } label: {
                    TweakBoxListRow(icon: "arrow.2.squarepath", title: "替换并查找下一个".tweakBoxLocalized) {
                        TweakBoxChevron()
                    }
                }
                .buttonStyle(.plain)
                .tweakBoxListRow(vertical: 4)
                Button { replaceAll() } label: {
                    TweakBoxListRow(icon: "arrow.triangle.2.circlepath", title: "全部替换".tweakBoxLocalized) {
                        TweakBoxChevron()
                    }
                }
                .buttonStyle(.plain)
                .tweakBoxListRow(vertical: 4)
            }
            if let message {
                Section {
                    TweakBoxListRow(icon: "info.circle",
                                    title: message.tweakBoxLocalized,
                                    titleFont: TweakBoxTheme.bodyFont)
                    .tweakBoxListRow(vertical: 5)
                }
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
        .onChange(of: query) { _ in
            // 换关键词从头找，不停在旧位置漏掉前面的匹配。
            searchOffset = 0
            message = nil
        }
    }

    /// 从当前位置向后找下一个匹配；到末尾绕回开头继续找。
    private func nextMatch() -> NSRange? {
        let ns = text as NSString
        let start = min(searchOffset, ns.length)
        let range = ns.range(of: query, options: [],
                             range: NSRange(location: start, length: ns.length - start))
        if range.location == NSNotFound, start > 0 {
            let wrapped = ns.range(of: query, options: [],
                                   range: NSRange(location: 0, length: start))
            if wrapped.location != NSNotFound { return wrapped }
        }
        guard range.location != NSNotFound else {
            searchOffset = 0
            message = "没有匹配内容。"
            return nil
        }
        return range
    }

    private func findNext() {
        guard !query.isEmpty else {
            message = "请输入查找内容。"
            return
        }
        guard let range = nextMatch() else { return }
        searchOffset = range.location + range.length
        message = "找到第 %@ 个字符处。".tweakBoxFormat("\(range.location + 1)")
    }

    private func replaceAndFindNext() {
        guard !query.isEmpty else {
            message = "请输入查找内容。"
            return
        }
        guard let range = nextMatch() else { return }
        text = (text as NSString).replacingCharacters(in: range, with: replacement)
        onChanged()
        searchOffset = range.location + (replacement as NSString).length
        message = "已替换 1 处。"
    }

    private func replaceAll() {
        guard !query.isEmpty else {
            message = "请输入查找内容。"
            return
        }
        let count = text.components(separatedBy: query).count - 1
        guard count > 0 else { message = "没有匹配内容。"; return }
        text = text.replacingOccurrences(of: query, with: replacement)
        onChanged()
        message = "已替换 %@ 处。".tweakBoxFormat("\(count)")
    }
}

// MARK: - 构建面板

struct TweakBoxProjectBuildSheet: View {
    let project: TweakBoxProject
    @Environment(\.dismiss) private var dismiss
    @State private var compiler = TweakBoxCompiler()
    @State private var started = false
    @State private var building = true
    @State private var status = "准备构建…"
    @State private var progress = 0.0
    @State private var hasOutput = false
    @State private var cancelling = false
    @State private var destination: Destination?
    private enum Destination: Hashable { case log, results }

    var body: some View {
        List {
            Section {
                if building {
                    ProgressView(value: progress).tweakBoxGlassProgress()
                        .tweakBoxListRow(vertical: 5)
                }
                TweakBoxListRow {
                    TweakBoxIconBadge("hammer")
                } content: {
                    Text(status.tweakBoxLocalized)
                        .font(TweakBoxTheme.bodyFont)
                        .foregroundStyle(TweakBoxTheme.primaryText)
                        .accessibilityIdentifier("project.build.status")
                } trailing: {
                    EmptyView()
                }
                .tweakBoxListRow(vertical: 5)
                if building {
                    Button("取消构建", role: .destructive) {
                        cancelling = true
                        // 立刻给反馈，不等下一次进度回调才变字。
                        status = "正在停止构建…"
                        compiler.cancel()
                    }
                    .tweakBoxGlassBarTextButton(destructive: true)
                    .disabled(cancelling)
                    .tweakBoxListRow(vertical: 5)
                }
            } header: {
                TweakBoxSectionTitle(project.name)
            }
            if hasOutput {
                Section {
                    Button { destination = .log } label: {
                        TweakBoxListRow(icon: "scroll", title: "构建日志".tweakBoxLocalized,
                                        titleFont: TweakBoxTheme.bodyFont) {
                            TweakBoxChevron()
                        }
                    }.buttonStyle(.plain).tweakBoxListRow(vertical: 5)
                    Button { destination = .results } label: {
                        TweakBoxListRow(icon: "shippingbox", title: "查看构建结果".tweakBoxLocalized,
                                        titleFont: TweakBoxTheme.bodyFont) {
                            TweakBoxChevron()
                        }
                    }.buttonStyle(.plain).tweakBoxListRow(vertical: 5)
                } header: {
                    TweakBoxSectionTitle("构建输出")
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
        .tweakBoxNavigationDestination(item: $destination) { destination in
            switch destination {
            case .log: TweakBoxLogView(project: project)
            case .results: TweakBoxBuildResultsView(project: project)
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
            // 记录相对 Documents 的路径，构建目录在项目容器内也能找回。
            let documents = TweakBoxProjectStore.documentsURL.path + "/"
            let saved = directory.path.hasPrefix(documents)
                ? String(directory.path.dropFirst(documents.count))
                : directory.lastPathComponent
            UserDefaults.standard.set(saved, forKey: "TweakBoxBuild-\(project.folderName)")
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
    @State private var pendingConflictAction: (() -> Void)?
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
                    .tweakBoxGlassCard(radius: TweakBoxTheme.glassRadius)
                    .clipShape(RoundedRectangle(cornerRadius: TweakBoxTheme.glassRadius,
                                                style: .continuous))
                    .padding(.horizontal, TweakBoxTheme.pageInset)
                    .padding(.vertical, 8)
                } else {
                    Spacer()
                    TweakBoxEmptyState(icon: "doc.text", title: "无法以文本打开“%@”。".tweakBoxFormat(item.name),
                                    detail: "文件不是可识别的文本编码，请用预览查看。")
                    Spacer()
                }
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
                        .disabled(!loaded)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .tweakBoxGlassBarSurface(radius: 22)
                .padding(.horizontal, 18)
                .padding(.top, 4)
                .padding(.bottom, 8)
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
            .tweakBoxGlassMenu(isPresented: $showEncodingMenu, title: "编码", aboveTabBar: false,
                               items: TweakBoxTextEncoding.menuItems(current: encoding) {
                                   switchEncoding(to: $0)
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
                                   isPresented: $showConflict,
                               onCancel: { pendingConflictAction = nil }) {
                if save(force: true) { pendingConflictAction?() }
                pendingConflictAction = nil
            }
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
        if isDirty {
            // 保存冲突确认覆盖后自动续跑切编码。
            if save() {
                switchEncoding(to: option)
            } else if showConflict {
                pendingConflictAction = { switchEncoding(to: option) }
            }
            return
        }
        guard let data = try? Data(contentsOf: item.url) else {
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

    @discardableResult
    private func save(force: Bool = false) -> Bool {
        guard loaded else { return false }
        let mtime = (try? item.url.resourceValues(forKeys: [.contentModificationDateKey])
            .contentModificationDate) ?? nil
        if !force, let loaded = loadedMTime, let mtime,
           mtime > loaded.addingTimeInterval(1) {
            showConflict = true
            return false
        }
        guard let data = encoding.encode(text) else {
            errorMessage = "保存失败：%@".tweakBoxFormat(encoding.rawValue)
            return false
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
            return true
        } catch {
            errorMessage = "保存失败：%@".tweakBoxFormat(error.localizedDescription)
            return false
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

    /// 编码选择菜单项（项目编辑器与文件页文本编辑共用）。
    static func menuItems(current: TweakBoxTextEncoding,
                          onSelect: @escaping (TweakBoxTextEncoding) -> Void)
        -> [TweakBoxGlassMenuItem] {
        allCases.map { option in
            TweakBoxGlassMenuItem(option.rawValue, icon: "character",
                                  selected: option.kind == current.kind) {
                onSelect(option)
            }
        }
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
    static let binaryExtensions: Set<String> = [
        "dylib", "deb", "ipa", "pkg", "zip", "tar", "gz", "tgz", "bz2",
        "xz", "7z", "rar", "cab", "cpio", "jar", "dmg", "o", "a", "so",
        "png", "jpg", "jpeg", "gif", "heic", "heif", "webp", "bmp",
        "tiff", "tif", "ico", "icns", "pdf", "mp3", "wav", "m4a", "aac",
        "flac", "mp4", "mov", "m4v", "ttf", "otf", "woff", "woff2",
        "p12", "cer", "mobileprovision", "bin", "dat", "db", "sqlite",
        "car", "nib", "storyboardc", "mom", "momd", "framework", "app",
    ]

    static func looksBinary(_ data: Data, pathExtension: String) -> Bool {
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
    static func loadDraft(for url: URL, currentContent: String) -> String? {
        guard let data = try? Data(contentsOf: draftURL(for: url)),
              let record = try? JSONDecoder().decode(DraftRecord.self, from: data) else { return nil }
        guard record.baselineHash == baselineHash(currentContent) else {
            clearDraft(for: url)
            return nil
        }
        return record.text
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
