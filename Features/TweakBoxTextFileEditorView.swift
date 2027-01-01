// TweakBox 文本编辑：查找替换内嵌条、文件 Tab 文本编辑与编码。
import SwiftUI
import UIKit

// MARK: - 查找替换内嵌条

/// 状态栏上方的玻璃查找条：查找/替换框、上一个下一个、替换、
/// 全部替换都在编辑器本页完成，匹配在代码区实时高亮，
/// 当前匹配滚动到可见处；项目编辑器与文件 Tab 文本编辑共用。
struct TweakBoxFindReplaceBar: View {
    @TweakBoxLanguageWatch private var languageWatch
    @Binding var text: String
    /// 查找词与当前匹配由调用方持有，传给代码视图画高亮。
    @Binding var query: String
    @Binding var currentMatch: NSRange?
    /// 内容被替换后回调一次：调用方置脏。
    var onChanged: () -> Void
    var onClose: () -> Void
    @State private var replacement = ""
    @State private var message: String?
    @State private var searchOffset = 0
    @FocusState private var focusedField: Field?
    private enum Field: Hashable { case find, replace }

    private var matchCount: Int {
        query.isEmpty ? 0 : text.components(separatedBy: query).count - 1
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                TextField("查找", text: $query).tweakBoxGlassField()
                    .submitLabel(.search)
                    .focused($focusedField, equals: .find)
                    .onSubmit { findNext() }
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !query.isEmpty {
                    Text("\(matchCount)")
                        .font(TweakBoxTheme.secondaryFont)
                        .foregroundStyle(TweakBoxTheme.secondaryText)
                }
                Button(action: onClose) {
                    Image(systemName: "xmark").tweakBoxGlassBarButton()
                }
                .accessibilityLabel("关闭".tweakBoxLocalized)
            }
            HStack(spacing: 8) {
                TextField("替换为", text: $replacement).tweakBoxGlassField()
                    .submitLabel(.done)
                    .focused($focusedField, equals: .replace)
                    .onSubmit { focusedField = nil }
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                barButton("chevron.up", label: "上一个") { findPrevious() }
                barButton("chevron.down", label: "下一个") { findNext() }
                textButton("替换") { replaceAndFindNext() }
                textButton("全部替换") { replaceAll() }
            }
            if let message {
                Text(message.tweakBoxLocalized)
                    .font(TweakBoxTheme.secondaryFont)
                    .foregroundStyle(TweakBoxTheme.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .tweakBoxGlassBarSurface(radius: 22)
        .padding(.horizontal, 18)
        .padding(.top, 2)
        .padding(.bottom, 8)
        .onAppear { focusedField = .find }
        .onChange(of: query) { _ in
            // 换关键词从头找，不停在旧位置漏掉前面的匹配；
            // 当前匹配先落到第一处，高亮随输入实时更新。
            searchOffset = 0
            message = nil
            currentMatch = firstMatch()
        }
    }

    private func barButton(_ icon: String, label: String,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).tweakBoxGlassBarButton()
        }
        .accessibilityLabel(label.tweakBoxLocalized)
    }

    private func textButton(_ title: String,
                            action: @escaping () -> Void) -> some View {
        Button(title.tweakBoxLocalized, action: action)
            .font(TweakBoxTheme.secondaryFont.weight(.semibold))
            .foregroundStyle(TweakBoxTheme.primaryText)
            .padding(.horizontal, 12)
            .frame(height: 36)
            .tweakBoxGlassCard(radius: 18)
            .fixedSize()
    }

    private func firstMatch() -> NSRange? {
        guard !query.isEmpty else { return nil }
        let range = (text as NSString).range(of: query)
        return range.location == NSNotFound ? nil : range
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
        guard let range = nextMatch() else { currentMatch = nil; return }
        searchOffset = range.location + range.length
        currentMatch = range
        message = nil
    }

    /// 向前找上一个匹配；到开头绕回末尾继续找。
    private func findPrevious() {
        guard !query.isEmpty else {
            message = "请输入查找内容。"
            return
        }
        let ns = text as NSString
        let end = min(max(searchOffset - (query as NSString).length, 0), ns.length)
        var range = ns.range(of: query, options: .backwards,
                             range: NSRange(location: 0, length: end))
        if range.location == NSNotFound, end < ns.length {
            range = ns.range(of: query, options: .backwards,
                             range: NSRange(location: end, length: ns.length - end))
        }
        guard range.location != NSNotFound else {
            message = "没有匹配内容。"
            currentMatch = nil
            return
        }
        searchOffset = range.location + range.length
        currentMatch = range
        message = nil
    }

    private func replaceAndFindNext() {
        guard !query.isEmpty else {
            message = "请输入查找内容。"
            return
        }
        guard let range = nextMatch() else { currentMatch = nil; return }
        text = (text as NSString).replacingCharacters(in: range, with: replacement)
        onChanged()
        searchOffset = range.location + (replacement as NSString).length
        message = "已替换 1 处。"
        currentMatch = nextMatch()
        if let currentMatch {
            searchOffset = currentMatch.location + currentMatch.length
        }
    }

    private func replaceAll() {
        guard !query.isEmpty else {
            message = "请输入查找内容。"
            return
        }
        let count = matchCount
        guard count > 0 else { message = "没有匹配内容。"; return }
        text = text.replacingOccurrences(of: query, with: replacement)
        onChanged()
        searchOffset = 0
        currentMatch = nil
        message = "已替换 %@ 处。".tweakBoxFormat("\(count)")
    }
}

// MARK: - 文件 Tab 文本编辑

/// 文件 Tab 点开 txt/代码/配置文件的编辑页：复用项目编辑器代码视图，
/// 编码自动检测并按原编码保存，未保存关闭需确认放弃。
struct TweakBoxTextFileEditorView: View {
    @TweakBoxLanguageWatch private var languageWatch
    let item: TweakBoxFileItem
    var onSaved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage("TweakBoxFont") private var editorFontSize = 14
    @AppStorage("TweakBoxEditorHighlight") private var editorHighlight = true
    @AppStorage("TweakBoxEditorAutoIndent") private var editorAutoIndent = true
    @AppStorage("TweakBoxEditorLineNumbers") private var editorLineNumbers = true
    @State private var text = ""
    @State private var loaded = false
    @State private var encoding: TweakBoxTextEncoding = .utf8
    @State private var loadedMTime: Date?
    @State private var showEncodingMenu = false
    @State private var showConflict = false
    @State private var isDirty = false
    @State private var showFindReplace = false
    @State private var findQuery = ""
    @State private var findCurrent: NSRange?
    @State private var errorMessage: String?
    @State private var showDiscardConfirm = false
    @State private var pendingConflictAction: (() -> Void)?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if loaded {
                    TweakBoxCodeTextView(text: $text,
                                      onChange: { isDirty = true },
                                      fontSize: tweakBoxCodeFontSize(editorFontSize),
                                      findQuery: showFindReplace ? findQuery : "",
                                      findCurrent: showFindReplace ? findCurrent : nil,
                                      onFind: { showFindReplace = true },
                                      highlight: editorHighlight,
                                      fileName: item.name,
                                      autoIndent: editorAutoIndent,
                                      showLineNumbers: editorLineNumbers)
                    .tweakBoxCodePane()
                    .padding(.vertical, 8)
                } else {
                    Spacer()
                    TweakBoxEmptyState(icon: "doc.text", title: "无法以文本打开“%@”。".tweakBoxFormat(item.name),
                                    detail: "文件不是可识别的文本编码，请用预览查看。")
                    Spacer()
                }
                if showFindReplace, loaded {
                    TweakBoxFindReplaceBar(
                        text: $text, query: $findQuery, currentMatch: $findCurrent,
                        onChanged: { isDirty = true },
                        onClose: { showFindReplace = false })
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
            .tweakBoxGlassNavigationBar(title: item.name, localized: false)
            .toolbar {
                ToolbarItemGroup(placement: .cancellationAction) {
                    Button("关闭".tweakBoxLocalized) {
                        if isDirty { showDiscardConfirm = true } else { dismiss() }
                    }
                    .tweakBoxGlassBarTextButton()
                    // 保存紧挨关闭，仅有未保存修改时显示，保存成功后消失。
                    if loaded && isDirty {
                        Button("保存".tweakBoxLocalized) { save() }.tweakBoxGlassBarTextButton(prominent: true)
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { showFindReplace = true } label: {
                        Image(systemName: "magnifyingglass").tweakBoxGlassBarButton()
                    }
                    .accessibilityLabel("查找与替换".tweakBoxLocalized)
                    .disabled(!loaded)
                }
            }
            .tweakBoxConfirmDialog(title: "放弃未保存的修改？", message: "关闭后未保存内容将丢失。",
                                confirmTitle: "放弃",
                                isPresented: $showDiscardConfirm) {
                dismiss()
            }
            .tweakBoxMessageDialog(title: "操作未完成", message: $errorMessage)
            .tweakBoxGlassMenu(isPresented: $showEncodingMenu, aboveTabBar: false,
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
            .onAppear { load() }
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: item.url),
              !TweakBoxTextEncoding.looksBinary(data, pathExtension: item.url.pathExtension),
              let (detected, content) = TweakBoxTextEncoding.detect(data) else {
            errorMessage = "无法以文本打开“%@”。".tweakBoxFormat(item.name)
            return
        }
        encoding = detected
        loadedMTime = (try? item.url.resourceValues(forKeys: [.contentModificationDateKey])
            .contentModificationDate) ?? nil
        text = content
        loaded = true
        isDirty = false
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
            try data.write(to: item.url, options: .atomic)
            isDirty = false
            loadedMTime = (try? item.url.resourceValues(forKeys: [.contentModificationDateKey])
                .contentModificationDate) ?? nil
            onSaved()
            return true
        } catch {
            errorMessage = "保存失败：%@".tweakBoxFormat(error.localizedDescription)
            return false
        }
    }
}

// MARK: - 编码检测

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
