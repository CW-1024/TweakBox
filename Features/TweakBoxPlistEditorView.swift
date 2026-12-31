// TweakBox plist 属性编辑：树形键值增删改、改类型，
// 二进制与 XML plist 都支持，保存保持原格式；文本编辑入口在文件菜单保留。
import SwiftUI

// MARK: - 节点模型

enum TweakBoxPlistKind: String, CaseIterable {
    case string = "字符串"
    case number = "数字"
    case bool = "布尔"
    case array = "数组"
    case dict = "字典"
    case data = "数据"
    case date = "日期"

    var isContainer: Bool { self == .array || self == .dict }

    /// 树行行首图标（单色底块内）。
    var icon: String {
        switch self {
        case .string: return "textformat"
        case .number: return "number"
        case .bool: return "checkmark.circle"
        case .array: return "list.number"
        case .dict: return "list.bullet.rectangle"
        case .data: return "shippingbox"
        case .date: return "calendar"
        }
    }
}

/// plist 树节点（引用类型，原地增删改，发布变化刷新对应行不折叠展开状态）。
final class TweakBoxPlistNode: Identifiable, ObservableObject {
    let id = UUID()
    @Published var kind: TweakBoxPlistKind
    @Published var stringValue = ""
    @Published var numberText = "0"
    @Published var boolValue = false
    @Published var dataValue = Data()
    @Published var dateValue = Date()
    @Published var dictChildren: [(key: String, node: TweakBoxPlistNode)] = []
    @Published var arrayChildren: [TweakBoxPlistNode] = []

    init(kind: TweakBoxPlistKind) { self.kind = kind }

    /// 从 PropertyListSerialization 解析结果建树，键按名称排序显示。
    convenience init(object: Any) {
        if let dict = object as? [String: Any] {
            self.init(kind: .dict)
            dictChildren = dict.keys.sorted().map { ($0, TweakBoxPlistNode(object: dict[$0]!)) }
        } else if let array = object as? [Any] {
            self.init(kind: .array)
            arrayChildren = array.map { TweakBoxPlistNode(object: $0) }
        } else if let string = object as? String {
            self.init(kind: .string)
            stringValue = string
        } else if let data = object as? Data {
            self.init(kind: .data)
            dataValue = data
        } else if let date = object as? Date {
            self.init(kind: .date)
            dateValue = date
        } else if let number = object as? NSNumber {
            // 布尔与数字同为 NSNumber，靠 CF 类型区分。
            if CFGetTypeID(number as CFTypeRef) == CFBooleanGetTypeID() {
                self.init(kind: .bool)
                boolValue = number.boolValue
            } else {
                self.init(kind: .number)
                numberText = number.stringValue
            }
        } else {
            self.init(kind: .string)
            stringValue = "\(object)"
        }
    }

    /// 转回 Foundation 对象供序列化；数字整数优先。
    var object: Any {
        switch kind {
        case .string: return stringValue
        case .number:
            if let int = Int64(numberText) { return NSNumber(value: int) }
            return NSNumber(value: Double(numberText) ?? 0)
        case .bool: return NSNumber(value: boolValue)
        case .data: return dataValue
        case .date: return dateValue
        case .array: return arrayChildren.map(\.object)
        case .dict:
            var dict: [String: Any] = [:]
            for child in dictChildren { dict[child.key] = child.node.object }
            return dict
        }
    }

    var childCount: Int {
        kind == .dict ? dictChildren.count : kind == .array ? arrayChildren.count : 0
    }

    /// 行尾值预览。
    var preview: String {
        switch kind {
        case .string: return stringValue
        case .number: return numberText
        case .bool: return boolValue ? "true" : "false"
        case .data:
            return "%@ 字节".tweakBoxFormat("\(dataValue.count)")
        case .date: return dateValue.formatted(date: .numeric, time: .shortened)
        case .array, .dict:
            return "%@ 项".tweakBoxFormat("\(childCount)")
        }
    }

    /// 改类型：标量值尽量保留转换，容器互转保留子项外壳。
    func convert(to newKind: TweakBoxPlistKind) {
        guard newKind != kind else { return }
        let oldKind = kind
        let oldPreview = preview
        let oldObject = object
        kind = newKind
        switch newKind {
        case .string:
            stringValue = oldKind.isContainer ? "" : oldPreview
        case .number:
            numberText = Double(oldPreview) != nil ? oldPreview : "0"
        case .bool:
            boolValue = ["true", "1", "yes"].contains(oldPreview.lowercased())
        case .data:
            dataValue = oldKind == .string ? Data(stringValue.utf8) : Data()
        case .date:
            dateValue = Date()
        case .array:
            arrayChildren = oldKind.isContainer ? [] : [TweakBoxPlistNode(object: oldObject)]
        case .dict:
            dictChildren = oldKind.isContainer ? []
                : [("键".tweakBoxLocalized, TweakBoxPlistNode(object: oldObject))]
        }
        if newKind != .array { arrayChildren = [] }
        if newKind != .dict { dictChildren = [] }
    }

    /// 给容器加一个子项（字典自动生成不重名的新键）。
    func addChild() {
        if kind == .array {
            arrayChildren.append(TweakBoxPlistNode(kind: .string))
        } else if kind == .dict {
            let base = "新键".tweakBoxLocalized
            var key = base
            var index = 2
            while dictChildren.contains(where: { $0.key == key }) {
                key = "\(base) \(index)"
                index += 1
            }
            dictChildren.append((key, TweakBoxPlistNode(kind: .string)))
        }
    }
}

// MARK: - 编辑器

struct TweakBoxPlistEditorView: View {
    @Environment(\.dismiss) private var dismiss
    let item: TweakBoxFileItem
    var onSaved: () -> Void = {}
    /// 只读查看（描述文件/证书属性）：不保存、不增删改。
    var readOnly = false
    /// 预解析对象（描述文件内嵌 plist、证书字段），非空时不读文件本身。
    var initialObject: Any?

    @State private var root: TweakBoxPlistNode?
    @State private var format: PropertyListSerialization.PropertyListFormat = .xml
    @State private var isDirty = false
    @State private var message: String?
    @State private var confirmClose = false
    @State private var saving = false
    /// 编辑修订号：异步保存完成时与保存快照比对，
    /// 保存期间的新修改不被误清为已保存。
    @State private var editRevision = 0

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let root {
                    List {
                        TweakBoxPlistRow(label: "根".tweakBoxLocalized, node: root, isRoot: true,
                                      onRename: nil, existingKeys: [], onDelete: nil,
                                      readOnly: readOnly, onChanged: markChanged)
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                } else {
                    Spacer()
                    TweakBoxEmptyState(icon: "slider.horizontal.3", title: "无法解析 plist",
                                    detail: "文件不是有效的属性列表，请用文本或 Hex 查看。")
                    Spacer()
                }
                HStack(spacing: 12) {
                    Text(item.name).font(TweakBoxTheme.secondaryFont)
                        .foregroundStyle(TweakBoxTheme.primaryText).lineLimit(1)
                    Spacer()
                    Text(readOnly ? "只读".tweakBoxLocalized
                         : format == .binary ? "二进制 plist".tweakBoxLocalized : "XML plist")
                        .font(TweakBoxTheme.secondaryFont)
                        .foregroundStyle(TweakBoxTheme.secondaryText)
                    Text(readOnly ? "".tweakBoxLocalized
                         : isDirty ? "未保存".tweakBoxLocalized : "已保存".tweakBoxLocalized)
                        .font(TweakBoxTheme.secondaryFont)
                        .foregroundStyle(TweakBoxTheme.secondaryText)
                }
                .padding(.horizontal, TweakBoxTheme.pageInset)
                .padding(.vertical, 10)
                .tweakBoxGlassBarSurface(radius: 24)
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
                        if isDirty { confirmClose = true } else { dismiss() }
                    }
                    .tweakBoxGlassBarTextButton()
                    .disabled(saving)
                }
                if !readOnly {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("保存") { save() }.tweakBoxGlassBarTextButton(prominent: true)
                            .disabled(root == nil || !isDirty || saving)
                    }
                }
            }
            .tweakBoxConfirmDialog(title: "放弃未保存的修改？", message: "关闭后未保存内容将丢失。",
                                confirmTitle: "放弃", destructive: true,
                                isPresented: $confirmClose) { dismiss() }
            .tweakBoxMessageDialog(title: "提示", message: $message)
            .onAppear { load() }
        }
    }

    private func markChanged() {
        isDirty = true
        editRevision += 1
    }

    private func load() {
        guard root == nil else { return }
        if let initialObject {
            root = TweakBoxPlistNode(object: initialObject)
            return
        }
        let url = item.url
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let data = try Data(contentsOf: url)
                var parsedFormat = PropertyListSerialization.PropertyListFormat.xml
                let object = try PropertyListSerialization.propertyList(
                    from: data, options: [], format: &parsedFormat)
                let node = TweakBoxPlistNode(object: object)
                DispatchQueue.main.async {
                    format = parsedFormat
                    root = node
                }
            } catch {
                DispatchQueue.main.async {
                    message = "无法解析 plist：%@".tweakBoxFormat(error.localizedDescription)
                }
            }
        }
    }

    /// 保存保持原格式（二进制仍二进制，XML 仍 XML）。
    /// 快照对象与修订号一起捕获；完成时修订号已变说明保存期间
    /// 又有新修改，只通知已落盘部分，不清未保存标记。
    private func save() {
        guard let root, !saving else { return }
        saving = true
        let object = root.object
        let snapshotRevision = editRevision
        let format = format
        let url = item.url
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let data = try PropertyListSerialization.data(
                    fromPropertyList: object, format: format, options: 0)
                try data.write(to: url, options: .atomic)
                DispatchQueue.main.async {
                    saving = false
                    if editRevision == snapshotRevision {
                        isDirty = false
                    }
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

// MARK: - 树行

struct TweakBoxPlistRow: View {
    let label: String
    @ObservedObject var node: TweakBoxPlistNode
    var isRoot = false
    var onRename: ((String) -> Void)?
    var existingKeys: [String] = []
    var onDelete: (() -> Void)?
    var readOnly = false
    /// 树深度：子行按深度缩进，玻璃行卡仍独立成行。
    var depth = 0
    let onChanged: () -> Void

    @State private var expanded: Bool
    @State private var editing = false
    @State private var showMenu = false

    init(label: String, node: TweakBoxPlistNode, isRoot: Bool = false,
         onRename: ((String) -> Void)?, existingKeys: [String],
         onDelete: (() -> Void)?, readOnly: Bool = false,
         onChanged: @escaping () -> Void) {
        self.label = label
        self.node = node
        self.isRoot = isRoot
        self.onRename = onRename
        self.existingKeys = existingKeys
        self.onDelete = onDelete
        self.readOnly = readOnly
        self.onChanged = onChanged
        _expanded = State(initialValue: isRoot)
    }

    var body: some View {
        Group {
            rowLabel
            if node.kind.isContainer, expanded {
                children
                if !readOnly {
                    Button {
                        node.addChild()
                        expanded = true
                        onChanged()
                    } label: {
                        HStack(spacing: TweakBoxTheme.rowSpacing) {
                            TweakBoxIconBadge("plus")
                            Text("添加子项".tweakBoxLocalized)
                                .font(TweakBoxTheme.bodyFont)
                                .foregroundStyle(TweakBoxTheme.primaryText)
                            Spacer()
                        }
                        .tweakBoxGlassRow()
                        .padding(.leading, CGFloat(depth + 1) * 18)
                    }
                    .buttonStyle(.plain)
                    .tweakBoxListRow(vertical: 5)
                }
            }
        }
    }

    /// 自绘长按菜单：编辑、添加子项、删除。
    private var menuItems: [TweakBoxGlassMenuItem] {
        var items = [TweakBoxGlassMenuItem("编辑", icon: "pencil") { editing = true }]
        if node.kind.isContainer {
            items.append(TweakBoxGlassMenuItem("添加子项", icon: "plus") {
                node.addChild(); expanded = true; onChanged()
            })
        }
        if let onDelete {
            items.append(TweakBoxGlassMenuItem("删除", icon: "trash", destructive: true,
                                               separatorBefore: true) { onDelete() })
        }
        return items
    }

    @ViewBuilder
    private var children: some View {
        if node.kind == .dict {
            ForEach(Array(node.dictChildren.enumerated()), id: \.element.node.id) { index, child in
                TweakBoxPlistRow(
                    label: child.key, node: child.node,
                    onRename: { node.dictChildren[index].key = $0 },
                    existingKeys: node.dictChildren.map(\.key),
                    onDelete: {
                        node.dictChildren.remove(at: index)
                        onChanged()
                    },
                    readOnly: readOnly, depth: depth + 1,
                    onChanged: onChanged)
            }
        } else {
            ForEach(Array(node.arrayChildren.enumerated()), id: \.element.id) { index, child in
                TweakBoxPlistRow(
                    label: "项目 %@".tweakBoxFormat("\(index)"), node: child,
                    onRename: nil, existingKeys: [],
                    onDelete: {
                        node.arrayChildren.remove(at: index)
                        onChanged()
                    },
                    readOnly: readOnly, depth: depth + 1,
                    onChanged: onChanged)
            }
        }
    }

    private var rowLabel: some View {
        HStack(spacing: TweakBoxTheme.rowSpacing) {
            TweakBoxIconBadge(node.kind.icon)
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(TweakBoxTheme.titleFont)
                    .foregroundStyle(TweakBoxTheme.primaryText)
                    .lineLimit(1)
                Text(node.preview)
                    .font(TweakBoxTheme.secondaryFont)
                    .foregroundStyle(TweakBoxTheme.secondaryText)
                    .lineLimit(1)
            }
            Spacer()
            Text(node.kind.rawValue.tweakBoxLocalized)
                .font(TweakBoxTheme.footnoteFont)
                .foregroundStyle(TweakBoxTheme.secondaryText)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.primary.opacity(0.06))
                .clipShape(Capsule())
            if node.kind.isContainer {
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(.tertiaryLabel))
            } else if !readOnly {
                TweakBoxChevron()
            }
        }
        .tweakBoxGlassRow()
        .padding(.leading, CGFloat(depth) * 18)
        .tweakBoxListRow(vertical: 5)
        .contentShape(Rectangle())
        // 长按只挂行标签本身：挂在含子树的 Group 上会让
        // 祖先行与子行同时弹出多层菜单。
        .tweakBoxLongPress(enabled: !readOnly) { showMenu = true }
        .onTapGesture {
            // 长按菜单刚弹出时抑制松手点按误触；只读不进编辑。
            guard !showMenu, !TweakBoxLongPressSuppressor.consume() else { return }
            if node.kind.isContainer {
                // 容器行点按展开/收起，编辑走长按菜单。
                withAnimation(TweakBoxTheme.glassSpring) { expanded.toggle() }
            } else if !readOnly {
                editing = true
            }
        }
        // 菜单与编辑页只挂本行，不挂含子树的 Group，避免子行重复呈现。
        .tweakBoxGlassMenu(isPresented: $showMenu, title: label,
                           subtitle: node.preview, aboveTabBar: false, items: menuItems)
        .fullScreenCover(isPresented: $editing) {
            TweakBoxPlistNodeEditor(label: label, node: node, onRename: onRename,
                                 existingKeys: existingKeys, onDelete: onDelete,
                                 onChanged: onChanged)
        }
    }
}

// MARK: - 节点编辑（键、类型、值）

struct TweakBoxPlistNodeEditor: View {
    @Environment(\.dismiss) private var dismiss
    let label: String
    let node: TweakBoxPlistNode
    var onRename: ((String) -> Void)?
    var existingKeys: [String] = []
    var onDelete: (() -> Void)?
    let onChanged: () -> Void

    @State private var keyText = ""
    @State private var kind: TweakBoxPlistKind = .string
    @State private var valueText = ""
    @State private var boolValue = false
    @State private var dateValue = Date()
    @State private var message: String?
    @State private var showKindMenu = false

    var body: some View {
        NavigationStack {
            Form {
                if onRename != nil {
                    Section {
                        TextField("键名", text: $keyText).tweakBoxGlassField()
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .tweakBoxListRow(vertical: 5)
                    } header: {
                        TweakBoxSectionTitle("键")
                    }
                }
                Section {
                    Button { showKindMenu = true } label: {
                        HStack(spacing: TweakBoxTheme.rowSpacing) {
                            TweakBoxIconBadge(kind.icon)
                            Text("类型".tweakBoxLocalized)
                                .font(TweakBoxTheme.bodyFont)
                                .foregroundStyle(TweakBoxTheme.primaryText)
                            Spacer()
                            Text(kind.rawValue.tweakBoxLocalized)
                                .font(TweakBoxTheme.bodyFont)
                                .foregroundStyle(TweakBoxTheme.secondaryText)
                            TweakBoxChevron()
                        }
                        .tweakBoxGlassRow()
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .tweakBoxListRow(vertical: 5)
                } header: {
                    TweakBoxSectionTitle("类型")
                }
                Section {
                    switch kind {
                    case .string:
                        TextField("字符串值", text: $valueText, axis: .vertical)
                            .tweakBoxGlassField()
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .tweakBoxListRow(vertical: 5)
                    case .number:
                        TextField("数字值", text: $valueText).tweakBoxGlassField()
                            .keyboardType(.numbersAndPunctuation)
                            .tweakBoxListRow(vertical: 5)
                    case .bool:
                        HStack(spacing: TweakBoxTheme.rowSpacing) {
                            TweakBoxIconBadge(TweakBoxPlistKind.bool.icon)
                            Toggle("布尔值".tweakBoxLocalized, isOn: $boolValue)
                                .font(TweakBoxTheme.bodyFont)
                                .foregroundStyle(TweakBoxTheme.primaryText)
                                .tweakBoxGlassToggle()
                                .onChange(of: boolValue) { _ in TweakBoxHaptics.selection() }
                        }
                        .tweakBoxGlassRow()
                        .tweakBoxListRow(vertical: 5)
                    case .data:
                        TextField("Base64 数据", text: $valueText, axis: .vertical)
                            .tweakBoxGlassField()
                            .font(TweakBoxTheme.codeFont)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .tweakBoxListRow(vertical: 5)
                    case .date:
                        HStack(spacing: TweakBoxTheme.rowSpacing) {
                            TweakBoxIconBadge(TweakBoxPlistKind.date.icon)
                            DatePicker("日期值".tweakBoxLocalized, selection: $dateValue)
                                .font(TweakBoxTheme.bodyFont)
                                .foregroundStyle(TweakBoxTheme.primaryText)
                                .tint(TweakBoxTheme.accent)
                        }
                        .tweakBoxGlassRow()
                        .tweakBoxListRow(vertical: 5)
                    case .array, .dict:
                        HStack(spacing: TweakBoxTheme.rowSpacing) {
                            TweakBoxIconBadge(kind.icon)
                            Text("%@ 项".tweakBoxFormat("\(node.childCount)"))
                                .font(TweakBoxTheme.bodyFont)
                                .foregroundStyle(TweakBoxTheme.primaryText)
                            Spacer()
                        }
                        .tweakBoxGlassRow()
                        .tweakBoxListRow(vertical: 5)
                    }
                } header: {
                    TweakBoxSectionTitle("值")
                } footer: {
                    if kind == .data {
                        Text("%@ 字节".tweakBoxFormat(
                            "\(Data(base64Encoded: valueText)?.count ?? 0)"))
                            .font(TweakBoxTheme.captionFont)
                            .foregroundStyle(TweakBoxTheme.secondaryText)
                    }
                }
                if let onDelete {
                    Section {
                        Button(role: .destructive) {
                            onDelete()
                            dismiss()
                        } label: {
                            HStack(spacing: TweakBoxTheme.rowSpacing) {
                                TweakBoxIconBadge("trash")
                                Text("删除此项".tweakBoxLocalized)
                                    .font(TweakBoxTheme.bodyFont)
                                    .foregroundStyle(Color.red)
                                Spacer()
                            }.tweakBoxGlassRow()
                        }
                        .buttonStyle(.plain)
                        .tweakBoxListRow(vertical: 5)
                    }
                }
            }
            .tweakBoxPageStyle()
            .navigationTitle(label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.tweakBoxGlassBarTextButton()
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { apply() }.tweakBoxGlassBarTextButton(prominent: true)
                }
            }
            .tweakBoxMessageDialog(title: "提示", message: $message)
            .tweakBoxGlassMenu(isPresented: $showKindMenu, title: "类型", aboveTabBar: false,
                               items: TweakBoxPlistKind.allCases.map { option in
                TweakBoxGlassMenuItem(option.rawValue, icon: "slider.horizontal.3",
                                      selected: kind == option) { kind = option }
            })
            .onAppear { load() }
            .onChange(of: kind) { newKind in adaptValue(to: newKind) }
        }
    }

    private func load() {
        keyText = label
        kind = node.kind
        boolValue = node.boolValue
        dateValue = node.dateValue
        switch node.kind {
        case .string: valueText = node.stringValue
        case .number: valueText = node.numberText
        case .data: valueText = node.dataValue.base64EncodedString()
        case .bool: valueText = node.boolValue ? "true" : "false"
        case .date, .array, .dict: valueText = node.preview
        }
    }

    /// 切换类型时把值文本适配成新类型可用的形式。
    private func adaptValue(to newKind: TweakBoxPlistKind) {
        switch newKind {
        case .number:
            if Double(valueText) == nil { valueText = "0" }
        case .bool:
            boolValue = ["true", "1", "yes"].contains(valueText.lowercased())
        case .data:
            if Data(base64Encoded: valueText) == nil {
                valueText = Data(valueText.utf8).base64EncodedString()
            }
        case .string, .date, .array, .dict:
            break
        }
    }

    private func apply() {
        let key = keyText.trimmingCharacters(in: .whitespacesAndNewlines)
        if onRename != nil {
            guard !key.isEmpty else {
                message = "键名不能为空"
                return
            }
            if key != label && existingKeys.contains(key) {
                message = "键名已存在：%@".tweakBoxFormat(key)
                return
            }
        }
        if kind == .number && Double(valueText) == nil {
            message = "数字格式不正确：%@".tweakBoxFormat(valueText)
            return
        }
        var data = Data()
        if kind == .data && !valueText.isEmpty {
            guard let decoded = Data(base64Encoded: valueText) else {
                message = "Base64 数据格式不正确"
                return
            }
            data = decoded
        }
        node.convert(to: kind)
        switch kind {
        case .string: node.stringValue = valueText
        case .number: node.numberText = valueText
        case .bool: node.boolValue = boolValue
        case .data: node.dataValue = data
        case .date: node.dateValue = dateValue
        case .array, .dict: break
        }
        if key != label { onRename?(key) }
        onChanged()
        dismiss()
    }
}
