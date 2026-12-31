// TweakBox 二进制工具：Hex 查看/编辑字节、Mach-O 依赖查看/改名。
// 大文件窗口加载，不整文件读入内存；改名只在命令预留空间内原地写入。
import SwiftUI

// MARK: - Hex 查看与编辑

struct TweakBoxHexEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    let item: TweakBoxFileItem
    var onSaved: () -> Void = {}

    private let pageSize: Int64 = 1024
    @State private var fileSize: Int64 = 0
    @State private var windowStart: Int64 = 0
    @State private var bytes: [UInt8] = []
    @State private var edits: [Int64: UInt8] = [:]
    @State private var selected: Int64?
    @State private var editText = ""
    @State private var showEdit = false
    @State private var searchText = ""
    @State private var showSearch = false
    @State private var jumpText = ""
    @State private var showJump = false
    @State private var searching = false
    @State private var searchProgress: Progress?
    @State private var saving = false
    /// 窗口加载代次与目标页：快速翻页以目标为准，旧结果不覆盖新页。
    @State private var loadGeneration = 0
    @State private var targetStart: Int64 = 0
    @State private var message: String?
    @State private var confirmClose = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if fileSize == 0 && bytes.isEmpty {
                    Spacer()
                    TweakBoxEmptyState(icon: "doc", title: "文件为空")
                    Spacer()
                } else {
                    ScrollViewReader { proxy in
                        ScrollView([.vertical, .horizontal]) {
                            LazyVStack(alignment: .leading, spacing: 2) {
                                ForEach(rows, id: \.self) { rowStart in
                                    row(rowStart).id(rowStart)
                                }
                            }
                            .padding(12)
                        }
                        .onChange(of: windowStart) { start in
                            // 翻页/跳转/搜索命中后滚到选中行所在行，
                            // 不停留在上一页的滚动位置。
                            let selectedRow = selected.map { $0 - $0 % 16 }
                            let target = selectedRow.flatMap {
                                ($0 >= start && $0 < start + Int64(bytes.count))
                                    ? $0 : nil
                            } ?? start
                            proxy.scrollTo(target, anchor: .top)
                        }
                    }
                    .tweakBoxGlassCard(radius: TweakBoxTheme.glassRadius)
                    .clipShape(RoundedRectangle(cornerRadius: TweakBoxTheme.glassRadius,
                                                style: .continuous))
                    .padding(.horizontal, TweakBoxTheme.pageInset)
                    .padding(.vertical, 8)
                }
                bottomBar
            }
            .background(TweakBoxGlassBackground())
            .tweakBoxGlassNavigationBar()
            .navigationTitle(item.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        if edits.isEmpty { dismiss() } else { confirmClose = true }
                    }
                    .tweakBoxGlassBarTextButton()
                    .disabled(saving)
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { jumpText = ""; showJump = true } label: {
                        Image(systemName: "arrow.right.to.line").tweakBoxGlassBarButton()
                    }
                    Button { searchText = ""; showSearch = true } label: {
                        Image(systemName: "magnifyingglass").tweakBoxGlassBarButton()
                    }
                    Button("保存") { save() }.tweakBoxGlassBarTextButton(prominent: true)
                        .disabled(edits.isEmpty || saving)
                }
            }
            .onAppear { loadWindow(start: 0) }
            .tweakBoxTextDialog(title: "编辑字节", placeholder: "00-FF", text: $editText,
                             confirmTitle: "保存", isPresented: $showEdit) { applyEdit() }
            .tweakBoxTextDialog(title: "搜索字节", placeholder: "例如 DE AD BE EF",
                             text: $searchText, confirmTitle: "搜索",
                             isPresented: $showSearch) { search() }
            .tweakBoxTextDialog(title: "跳转偏移", placeholder: "例如 0x1000",
                             text: $jumpText, confirmTitle: "跳转",
                             isPresented: $showJump) { jump() }
            .tweakBoxConfirmDialog(title: "放弃未保存的修改？", confirmTitle: "放弃",
                                destructive: true, isPresented: $confirmClose) { dismiss() }
            .tweakBoxMessageDialog(title: "提示", message: $message)
            .tweakBoxTaskOverlay(
                searching ? TweakBoxTaskState(title: "正在搜索…") : nil,
                onCancel: { searchProgress?.cancel() })
        }
    }

    private var rows: [Int64] {
        stride(from: windowStart, to: windowStart + Int64(bytes.count), by: 16).map { $0 }
    }

    private func byte(at offset: Int64) -> UInt8 {
        edits[offset] ?? bytes[Int(offset - windowStart)]
    }

    private func row(_ rowStart: Int64) -> some View {
        let count = min(16, bytes.count - Int(rowStart - windowStart))
        return HStack(spacing: 0) {
            Text(String(format: "%08llX", rowStart))
                .font(TweakBoxTheme.logFont)
                .foregroundStyle(TweakBoxTheme.accent)
                .frame(width: 72, alignment: .leading)
            ForEach(0..<count, id: \.self) { index in
                let offset = rowStart + Int64(index)
                Button {
                    selected = offset
                    editText = String(format: "%02X", byte(at: offset))
                    showEdit = true
                } label: {
                    Text(String(format: "%02X", byte(at: offset)))
                        .font(selected == offset
                            ? TweakBoxTheme.logFont.weight(.semibold)
                            : TweakBoxTheme.logFont)
                        // 已改字节橙色，选中字节浅灰底加炭黑描边，两者可区分。
                        .foregroundStyle(edits[offset] != nil
                            ? Color.orange : TweakBoxTheme.primaryText)
                        .frame(width: 26, height: 22)
                        .background(selected == offset
                            ? Color.primary.opacity(TweakBoxTheme.selectionFillOpacity(
                                dark: scheme == .dark))
                            : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(selected == offset
                                ? TweakBoxTheme.accent : Color.clear,
                                lineWidth: TweakBoxTheme.selectedStrokeWidth))
                }
                .buttonStyle(.plain)
            }
            if count < 16 {
                Spacer().frame(width: CGFloat(16 - count) * 26)
            }
            Text(ascii(rowStart, count: count))
                .font(TweakBoxTheme.logFont)
                .foregroundStyle(TweakBoxTheme.secondaryText)
                .padding(.leading, 10)
        }
    }

    private func ascii(_ rowStart: Int64, count: Int) -> String {
        String((0..<count).map { index -> Character in
            let value = byte(at: rowStart + Int64(index))
            return (32...126).contains(value) ? Character(UnicodeScalar(value)) : "."
        })
    }

    private var bottomBar: some View {
        HStack(spacing: 12) {
            Button { loadWindow(start: max(0, targetStart - pageSize)) } label: {
                Label("上一页", systemImage: "chevron.left").tweakBoxGlassBarTextButton()
            }
            .disabled(targetStart <= 0)
            Spacer()
            Text(String(format: "0x%llX / 0x%llX", windowStart, fileSize))
                .font(TweakBoxTheme.logFont)
                .foregroundStyle(TweakBoxTheme.secondaryText)
            if !edits.isEmpty {
                Text("%@ 处修改".tweakBoxFormat("\(edits.count)"))
                    .font(TweakBoxTheme.captionFont)
                    .foregroundStyle(Color.orange)
            }
            Spacer()
            Button { loadWindow(start: targetStart + pageSize) } label: {
                Label("下一页", systemImage: "chevron.right").tweakBoxGlassBarTextButton()
            }
            .disabled(targetStart + pageSize >= fileSize)
        }
        .padding(.horizontal, TweakBoxTheme.pageInset)
        .padding(.vertical, 10)
        .tweakBoxGlassBarSurface(radius: 24)
        .padding(.horizontal, 18)
        .padding(.top, 4)
        .padding(.bottom, 8)
    }

    /// 窗口加载：只读当前页字节，大文件不全读。
    private func loadWindow(start: Int64) {
        targetStart = max(0, start - start % pageSize)
        loadGeneration += 1
        let generation = loadGeneration
        let url = item.url
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let handle = try FileHandle(forReadingFrom: url)
                defer { try? handle.close() }
                let size = Int64(try handle.seekToEnd())
                let clamped = min(max(0, start), max(0, size - 1))
                let aligned = size == 0 ? 0 : clamped - clamped % pageSize
                try handle.seek(toOffset: UInt64(aligned))
                let data = try handle.read(upToCount: Int(pageSize)) ?? Data()
                DispatchQueue.main.async {
                    guard generation == loadGeneration else { return }
                    fileSize = size
                    windowStart = aligned
                    targetStart = aligned
                    bytes = [UInt8](data)
                }
            } catch {
                DispatchQueue.main.async {
                    guard generation == loadGeneration else { return }
                    message = "读取失败：%@".tweakBoxFormat(error.localizedDescription)
                }
            }
        }
    }

    private func applyEdit() {
        guard let selected else { return }
        let cleaned = editText.trimmingCharacters(in: .whitespaces)
        guard cleaned.count == 2, let value = UInt8(cleaned, radix: 16) else {
            message = "请输入两位十六进制（00-FF）"
            return
        }
        edits[selected] = value
    }

    private func jump() {
        let cleaned = jumpText.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "0x", with: "")
            .replacingOccurrences(of: "0X", with: "")
        guard let offset = Int64(cleaned, radix: 16), offset >= 0 else {
            message = "偏移无效"
            return
        }
        selected = min(offset, max(0, fileSize - 1))
        loadWindow(start: offset)
    }

    /// 流式搜索字节序列：分块扫描带重叠，从当前位置向后找，找不到绕回开头。
    private func search() {
        let cleaned = searchText.replacingOccurrences(of: " ", with: "")
        guard !cleaned.isEmpty, cleaned.count % 2 == 0 else {
            message = "请输入十六进制字节，例如 DE AD BE EF"
            return
        }
        var pattern: [UInt8] = []
        var index = cleaned.startIndex
        while index < cleaned.endIndex {
            let next = cleaned.index(index, offsetBy: 2)
            guard let value = UInt8(cleaned[index..<next], radix: 16) else {
                message = "请输入十六进制字节，例如 DE AD BE EF"
                return
            }
            pattern.append(value)
            index = next
        }
        searching = true
        let progress = Progress(totalUnitCount: 1)
        searchProgress = progress
        let url = item.url
        let from = (selected ?? windowStart) + 1
        DispatchQueue.global(qos: .userInitiated).async {
            let found = Self.scan(url: url, pattern: pattern, from: from,
                                  cancellation: progress)
                ?? (progress.isCancelled ? nil
                    : Self.scan(url: url, pattern: pattern, from: 0, limit: from,
                                cancellation: progress))
            DispatchQueue.main.async {
                searching = false
                searchProgress = nil
                if progress.isCancelled {
                    return
                } else if let found {
                    selected = found
                    loadWindow(start: found)
                } else {
                    message = "未找到"
                }
            }
        }
    }

    private static func scan(url: URL, pattern: [UInt8], from: Int64,
                             limit: Int64? = nil,
                             cancellation: Progress? = nil) -> Int64? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let chunkSize = 1 << 20
        var position = from
        var carry: [UInt8] = []
        while true {
            if cancellation?.isCancelled == true { return nil }
            try? handle.seek(toOffset: UInt64(position))
            guard let data = try? handle.read(upToCount: chunkSize), !data.isEmpty else {
                return nil
            }
            var buffer = carry
            buffer.append(contentsOf: data)
            let base = position - Int64(carry.count)
            if buffer.count >= pattern.count {
                for start in 0...(buffer.count - pattern.count) {
                    let offset = base + Int64(start)
                    if offset < from { continue }
                    if let limit, offset >= limit { return nil }
                    if Array(buffer[start..<(start + pattern.count)]) == pattern {
                        return offset
                    }
                }
            }
            carry = Array(buffer.suffix(max(0, pattern.count - 1)))
            position += Int64(data.count)
            if data.count < chunkSize { return nil }
        }
    }

    private func save() {
        guard !saving else { return }
        saving = true
        // 快照本次要写的修改；异步写盘期间的新编辑不在快照内，
        // 完成时逐项比对，只清掉已落盘且未再改的条目。
        let pending = edits
        let url = item.url
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let handle = try FileHandle(forUpdating: url)
                defer { try? handle.close() }
                for (offset, value) in pending {
                    try handle.seek(toOffset: UInt64(offset))
                    try handle.write(contentsOf: Data([value]))
                }
                DispatchQueue.main.async {
                    saving = false
                    for (offset, value) in pending where edits[offset] == value {
                        edits[offset] = nil
                    }
                    message = edits.isEmpty
                        ? "已保存"
                        : "已保存，仍有 %@ 处未保存修改".tweakBoxFormat("\(edits.count)")
                    loadWindow(start: windowStart)
                    onSaved()
                }
            } catch {
                DispatchQueue.main.async {
                    saving = false
                    message = "保存失败：%@".tweakBoxFormat(error.localizedDescription)
                }
            }
        }
    }
}

// MARK: - Mach-O 依赖编辑

struct TweakBoxMachOEntry: Identifiable {
    let id: String
    let kind: String
    let value: String
    let capacity: Int
    let stringOffset: Int64
}

struct TweakBoxMachOSlice {
    let arch: String
    let signed: Bool
    let entries: [TweakBoxMachOEntry]
}

enum TweakBoxMachO {
    /// 解析 thin/fat（32/64 位、大小端）Mach-O 的依赖类加载命令。
    static func parse(url: URL) -> [TweakBoxMachOSlice]? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              data.count >= 4 else { return nil }
        let magic = [UInt8](data.prefix(4))
        if magic == [0xCA, 0xFE, 0xBA, 0xBE] || magic == [0xCA, 0xFE, 0xBA, 0xBF] {
            let is64 = magic[3] == 0xBF
            guard data.count >= 8 else { return nil }
            let count = Int(read32(data, 4, bigEndian: true))
            var slices: [TweakBoxMachOSlice] = []
            var cursor = 8
            for index in 0..<count {
                let entrySize = is64 ? 32 : 20
                guard cursor + entrySize <= data.count else { return nil }
                let cpu = read32(data, cursor, bigEndian: true)
                let subtype = read32(data, cursor + 4, bigEndian: true)
                let offset: Int64
                if is64 {
                    offset = Int64(read64(data, cursor + 8, bigEndian: true))
                } else {
                    offset = Int64(read32(data, cursor + 8, bigEndian: true))
                }
                guard let slice = parseSlice(data, base: Int(offset), index: index,
                                             cpu: cpu, subtype: subtype) else { return nil }
                slices.append(slice)
                cursor += entrySize
            }
            return slices.isEmpty ? nil : slices
        }
        let cpu = data.count >= 8 ? read32(data, 4, bigEndian: isBigEndian(magic)) : 0
        let subtype = data.count >= 12 ? read32(data, 8, bigEndian: isBigEndian(magic)) : 0
        guard let slice = parseSlice(data, base: 0, index: 0, cpu: cpu, subtype: subtype)
        else { return nil }
        return [slice]
    }

    private static func isBigEndian(_ magic: [UInt8]) -> Bool {
        magic == [0xFE, 0xED, 0xFA, 0xCF] || magic == [0xFE, 0xED, 0xFA, 0xCE]
    }

    private static func parseSlice(_ data: Data, base: Int, index: Int,
                                   cpu: UInt32, subtype: UInt32) -> TweakBoxMachOSlice? {
        guard base + 4 <= data.count else { return nil }
        let magic = [UInt8](data[base..<(base + 4)])
        let is64 = magic == [0xFE, 0xED, 0xFA, 0xCF] || magic == [0xCF, 0xFA, 0xED, 0xFE]
        let is32 = magic == [0xFE, 0xED, 0xFA, 0xCE] || magic == [0xCE, 0xFA, 0xED, 0xFE]
        guard is64 || is32 else { return nil }
        let bigEndian = isBigEndian(magic)
        let headerSize = is64 ? 32 : 28
        guard base + headerSize <= data.count else { return nil }
        let commandCount = Int(read32(data, base + 16, bigEndian: bigEndian))
        let commandsSize = Int(read32(data, base + 20, bigEndian: bigEndian))
        let arch = archName(cpu: cpu, subtype: subtype)
        var entries: [TweakBoxMachOEntry] = []
        var signed = false
        var cursor = base + headerSize
        let commandsEnd = min(data.count, cursor + commandsSize)
        for commandIndex in 0..<commandCount {
            guard cursor + 8 <= commandsEnd else { break }
            let command = read32(data, cursor, bigEndian: bigEndian)
            let commandSize = Int(read32(data, cursor + 4, bigEndian: bigEndian))
            guard commandSize >= 8, cursor + commandSize <= data.count else { break }
            if command == 0x1d { signed = true } // LC_CODE_SIGNATURE
            if let kind = kindName(command), commandSize >= 12 {
                let nameOffset = Int(read32(data, cursor + 8, bigEndian: bigEndian))
                if nameOffset >= 12, nameOffset < commandSize {
                    let start = cursor + nameOffset
                    let limit = cursor + commandSize
                    var end = start
                    while end < limit, data[end] != 0 { end += 1 }
                    let value = String(bytes: data[start..<end], encoding: .utf8) ?? ""
                    entries.append(TweakBoxMachOEntry(
                        id: "\(index)-\(commandIndex)",
                        kind: kind, value: value,
                        capacity: commandSize - nameOffset - 1,
                        stringOffset: Int64(start)))
                }
            }
            cursor += commandSize
        }
        return TweakBoxMachOSlice(arch: arch, signed: signed, entries: entries)
    }

    private static func kindName(_ command: UInt32) -> String? {
        switch command {
        case 0x0d: return "安装名"            // LC_ID_DYLIB
        case 0x0c: return "依赖库"            // LC_LOAD_DYLIB
        case 0x8000_0018: return "弱依赖"     // LC_LOAD_WEAK_DYLIB
        case 0x1f: return "重新导出"          // LC_REEXPORT_DYLIB
        case 0x8000_0023: return "上行依赖"   // LC_LOAD_UPWARD_DYLIB
        case 0x26: return "依赖库"            // LC_LOADFV_DYLIB
        case 0x8000_001c: return "运行路径"   // LC_RPATH
        default: return nil
        }
    }

    private static func archName(cpu: UInt32, subtype: UInt32) -> String {
        switch cpu {
        case 0x0100_000c: return subtype == 2 ? "arm64e" : "arm64"
        case 0x0100_0007: return "x86_64"
        case 7: return "i386"
        case 12: return "arm"
        case 0x0100_0009: return "arm64_32"
        default: return String(format: "cpu 0x%X", cpu)
        }
    }

    private static func read32(_ data: Data, _ offset: Int, bigEndian: Bool) -> UInt32 {
        guard offset + 4 <= data.count else { return 0 }
        let bytes = [UInt8](data[offset..<(offset + 4)])
        if bigEndian {
            return UInt32(bytes[0]) << 24 | UInt32(bytes[1]) << 16
                | UInt32(bytes[2]) << 8 | UInt32(bytes[3])
        }
        return UInt32(bytes[3]) << 24 | UInt32(bytes[2]) << 16
            | UInt32(bytes[1]) << 8 | UInt32(bytes[0])
    }

    private static func read64(_ data: Data, _ offset: Int, bigEndian: Bool) -> UInt64 {
        let high = read32(data, offset, bigEndian: bigEndian)
        let low = read32(data, offset + 4, bigEndian: bigEndian)
        return bigEndian ? UInt64(high) << 32 | UInt64(low)
                         : UInt64(low) << 32 | UInt64(high)
    }
}

struct TweakBoxMachOEditorView: View {
    @Environment(\.dismiss) private var dismiss
    let item: TweakBoxFileItem
    var onSaved: () -> Void = {}

    @State private var slices: [TweakBoxMachOSlice] = []
    @State private var loaded = false
    @State private var edits: [String: String] = [:]
    @State private var editing: TweakBoxMachOEntry?
    @State private var editText = ""
    @State private var message: String?
    @State private var confirmSave = false
    @State private var confirmClose = false
    @State private var saving = false

    private var anySigned: Bool { slices.contains { $0.signed } }

    var body: some View {
        NavigationStack {
            Group {
                if loaded && slices.isEmpty {
                    VStack {
                        Spacer()
                        TweakBoxEmptyState(icon: "shippingbox", title: "不是有效的 Mach-O 文件")
                        Spacer()
                    }
                } else {
                    List {
                        Section {
                            HStack(spacing: TweakBoxTheme.rowSpacing) {
                                TweakBoxIconBadge("link")
                                Text("点击条目修改路径，只能在预留空间内改名。".tweakBoxLocalized)
                                    .font(TweakBoxTheme.bodyFont)
                                    .foregroundStyle(TweakBoxTheme.primaryText)
                                Spacer()
                            }
                            .tweakBoxGlassRow()
                            .tweakBoxListRow(vertical: 5)
                            if anySigned {
                                HStack(spacing: TweakBoxTheme.rowSpacing) {
                                    TweakBoxGlassFileIcon(
                                        icon: "exclamationmark.triangle.fill",
                                        color: Color.orange)
                                    Text("已签名，修改后签名失效，需重新签名。".tweakBoxLocalized)
                                        .font(TweakBoxTheme.bodyFont)
                                        .foregroundStyle(Color.orange)
                                    Spacer()
                                }
                                .tweakBoxGlassRow()
                                .tweakBoxListRow(vertical: 5)
                            }
                        }
                        ForEach(Array(slices.enumerated()), id: \.offset) { _, slice in
                            Section {
                                ForEach(slice.entries) { entry in
                                    Button {
                                        editing = entry
                                        editText = edits[entry.id] ?? entry.value
                                    } label: {
                                        HStack(spacing: TweakBoxTheme.rowSpacing) {
                                            TweakBoxIconBadge(
                                                entry.kind == "运行路径"
                                                    ? "arrow.triangle.branch"
                                                    : entry.kind == "安装名"
                                                        ? "shippingbox" : "link")
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(entry.kind.tweakBoxLocalized)
                                                    .font(TweakBoxTheme.captionFont.weight(.semibold))
                                                    .foregroundStyle(TweakBoxTheme.secondaryText)
                                                Text(edits[entry.id] ?? entry.value)
                                                    .font(TweakBoxTheme.logFont)
                                                    .foregroundStyle(edits[entry.id] != nil
                                                        ? Color.orange : TweakBoxTheme.primaryText)
                                                    .multilineTextAlignment(.leading)
                                                Text("最多 %@ 字节".tweakBoxFormat("\(entry.capacity)"))
                                                    .font(TweakBoxTheme.footnoteFont)
                                                    .foregroundStyle(TweakBoxTheme.secondaryText)
                                            }
                                            Spacer()
                                            TweakBoxChevron()
                                        }
                                        .tweakBoxGlassRow()
                                    }
                                    .buttonStyle(.plain)
                                    .tweakBoxListRow(vertical: 5)
                                }
                            } header: {
                                TweakBoxSectionTitle(
                                    "架构 %@".tweakBoxFormat(slice.arch))
                            }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .background(TweakBoxGlassBackground())
            .tweakBoxGlassNavigationBar()
            .navigationTitle("Mach-O 依赖")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        if edits.isEmpty { dismiss() } else { confirmClose = true }
                    }
                    .tweakBoxGlassBarTextButton()
                    .disabled(saving)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        if anySigned { confirmSave = true } else { save() }
                    }
                    .tweakBoxGlassBarTextButton(prominent: true)
                    .disabled(edits.isEmpty || saving)
                }
            }
            .onAppear { reload() }
            .tweakBoxTextDialog(title: editing?.kind ?? "编辑", placeholder: "路径",
                             text: $editText, confirmTitle: "保存", isPresented: Binding(
                                get: { editing != nil },
                                set: { if !$0 { editing = nil } })) { applyEdit() }
            .tweakBoxConfirmDialog(title: "放弃未保存的修改？", confirmTitle: "放弃",
                                destructive: true, isPresented: $confirmClose) { dismiss() }
            .tweakBoxConfirmDialog(title: "修改后签名将失效，继续保存？",
                                message: "保存后需要重新签名才能使用。",
                                confirmTitle: "保存", isPresented: $confirmSave) { save() }
            .tweakBoxMessageDialog(title: "提示", message: $message)
        }
    }

    private func reload() {
        let url = item.url
        DispatchQueue.global(qos: .userInitiated).async {
            let parsed = TweakBoxMachO.parse(url: url) ?? []
            DispatchQueue.main.async {
                slices = parsed
                loaded = true
            }
        }
    }

    private func applyEdit() {
        guard let editing else { return }
        let value = editText.trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty else {
            message = "路径不能为空"
            return
        }
        guard value.utf8.count <= editing.capacity else {
            message = "新路径超过预留空间，最多 %@ 字节".tweakBoxFormat("\(editing.capacity)")
            return
        }
        if value == editing.value { edits[editing.id] = nil }
        else { edits[editing.id] = value }
    }

    /// 原地写入：新路径加 NUL，剩余预留空间清零，不改变文件结构。
    /// 快照本次修改，异步写盘期间的新编辑完成时逐项比对保留。
    private func save() {
        guard !saving else { return }
        saving = true
        let pending = edits
        let allEntries = slices.flatMap(\.entries)
        let url = item.url
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let handle = try FileHandle(forUpdating: url)
                defer { try? handle.close() }
                for entry in allEntries {
                    guard let value = pending[entry.id] else { continue }
                    var bytes = [UInt8](value.utf8)
                    bytes.append(0)
                    bytes.append(contentsOf: [UInt8](
                        repeating: 0, count: entry.capacity + 1 - bytes.count))
                    try handle.seek(toOffset: UInt64(entry.stringOffset))
                    try handle.write(contentsOf: Data(bytes))
                }
                DispatchQueue.main.async {
                    saving = false
                    for (id, value) in pending where edits[id] == value {
                        edits[id] = nil
                    }
                    message = edits.isEmpty
                        ? "已保存"
                        : "已保存，仍有 %@ 处未保存修改".tweakBoxFormat("\(edits.count)")
                    reload()
                    onSaved()
                }
            } catch {
                DispatchQueue.main.async {
                    saving = false
                    message = "保存失败：%@".tweakBoxFormat(error.localizedDescription)
                }
            }
        }
    }
}
