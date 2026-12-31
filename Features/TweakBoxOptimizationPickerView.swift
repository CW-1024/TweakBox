// TweakBox 优化方案与符号策略选择。
import SwiftUI

struct TweakBoxOptimizationPickerView: View {
    let project: TweakBoxProject?

    init(project: TweakBoxProject? = nil) { self.project = project }

    @State private var selected: String = ""
    @State private var symbolPolicy = "auto"
    @State private var symbolFollowGlobal = false
    @State private var advancedExpanded = false

    /// 优化方案表：常用三项在前，高级三项在后；名称/图标/说明同源。
    static let options: [(value: String, name: String, detail: String, icon: String)] = [
        ("release-speed", "默认均衡 · -O2", "日常推荐，兼顾运行效率与代码体积。", "slider.horizontal.3"),
        ("release-size", "体积优先 · -Os", "更注重体积，接近 Theos 正式构建的默认级别。",
         "arrow.down.right.and.arrow.up.left"),
        ("debug", "调试排错 · -O0", "关闭常规优化，便于定位问题。", "ladybug"),
        ("-O1", "基础优化 · -O1", "基础优化，适合功能测试。", "dial.low"),
        ("-O3", "激进优化 · -O3", "更激进，可能增大体积，需实测收益。", "bolt"),
        ("-Oz", "极限体积 · -Oz", "进一步缩小代码，可能牺牲运行效率。", "arrow.down.to.line"),
    ]
    static var presets: ArraySlice<(value: String, name: String, detail: String, icon: String)> {
        options.prefix(3)
    }
    static var advanced: ArraySlice<(value: String, name: String, detail: String, icon: String)> {
        options.suffix(3)
    }

    /// 旧版直接存 -O0/-O2/-Os，读入时映射回方案名（导入兼容）。
    static func preset(for value: String) -> String {
        ["-O0": "debug", "-O2": "release-speed", "-Os": "release-size"][value] ?? value
    }

    static func name(for value: String) -> String {
        options.first { $0.value == preset(for: value) }?.name ?? value
    }

    static func globalName() -> String { name(for: globalValue()) }

    static func globalValue() -> String {
        let value = UserDefaults.standard.string(forKey: "TweakBoxOptimization") ?? "release-speed"
        return options.contains { $0.value == preset(for: value) } ? value : "release-speed"
    }

    var body: some View {
        ScrollView {
          VStack(alignment: .leading, spacing: 18) {
            if project != nil {
                section("配置来源", footer: "未单独指定时，跟随软件设置中的方案。") {
                    Button {
                        clearProjectOverride()
                    } label: {
                        HStack(spacing: TweakBoxTheme.rowSpacing) {
                            TweakBoxIconBadge("arrow.triangle.branch")
                            VStack(alignment: .leading, spacing: 2) {
                                Text("跟随全局").font(TweakBoxTheme.titleFont)
                                    .foregroundStyle(TweakBoxTheme.primaryText)
                                Text(Self.globalName().tweakBoxLocalized)
                                    .font(TweakBoxTheme.secondaryFont)
                                    .foregroundStyle(TweakBoxTheme.secondaryText)
                            }
                            Spacer()
                        }
                        .tweakBoxGlassRow(selected: selected.isEmpty)
                    }
                    .buttonStyle(.plain)
                }
            }
            section("常用方案", footer: project == nil ? "默认使用 -O2；项目单独指定的方案优先。" : "选择后自动保存到当前项目。") {
                ForEach(Self.presets, id: \.value) { row in
                    optionRow(value: row.value, detail: row.detail, icon: row.icon)
                }
                Button {
                    advancedExpanded.toggle()
                } label: {
                    HStack(spacing: TweakBoxTheme.rowSpacing) {
                        TweakBoxIconBadge("slider.horizontal.3")
                        VStack(alignment: .leading, spacing: 2) {
                            Text("高级选项").font(TweakBoxTheme.titleFont)
                                .foregroundStyle(TweakBoxTheme.primaryText)
                            Text((advancedExpanded ? "收起其他编译参数" : "-O1、-O3、-Oz")
                                    .tweakBoxLocalized)
                                .font(TweakBoxTheme.secondaryFont)
                                .foregroundStyle(TweakBoxTheme.secondaryText)
                        }
                        Spacer()
                        Image(systemName: advancedExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(TweakBoxTheme.secondaryText)
                    }
                    .tweakBoxGlassRow()
                }
                .buttonStyle(.plain)
                if advancedExpanded {
                    ForEach(Self.advanced, id: \.value) { row in
                        optionRow(value: row.value, detail: row.detail, icon: row.icon)
                    }
                }
            }
            section("符号处理", footer: "自动模式下，调试排错（-O0）保留完整符号；其他方案裁剪发布副本，同时保存完整调试副本与离线符号索引。") {
                if project != nil {
                    symbolRow(value: "", title: "跟随全局",
                              detail: (UserDefaults.standard.string(forKey: "TweakBoxSymbolPolicy") == "keep") ? "当前全局：保留完整符号" : "当前全局：自动裁剪",
                              icon: "arrow.triangle.branch")
                }
                symbolRow(value: "auto", title: "自动裁剪 · 推荐",
                          detail: "发布产物更小，完整副本另存本机。", icon: "scissors")
                symbolRow(value: "keep", title: "保留完整符号",
                          detail: "导出的 dylib 与 deb 使用未裁剪产物。", icon: "doc.text.magnifyingglass")
            }
          }
          .padding(.horizontal, TweakBoxTheme.pageInset)
          .padding(.vertical, 10)
          .frame(maxWidth: TweakBoxTheme.contentMaxWidth)
          .frame(maxWidth: .infinity)
        }
        .background(TweakBoxGlassBackground())
        .tweakBoxGlassNavigationBar()
        .navigationTitle("优化方案")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: load)
    }

    private func section<Content: View>(_ title: String, footer: String,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            TweakBoxSectionTitle(title)
            VStack(spacing: 8) { content() }
            Text(footer.tweakBoxLocalized)
                .font(TweakBoxTheme.captionFont)
                .foregroundStyle(TweakBoxTheme.secondaryText)
                .padding(.leading, 6)
        }
    }

    private func load() {
        let manifest = project.map { TweakBoxProjectStore.manifest(at: $0.root) }
        selected = manifest?["optimization"] as? String ?? (project == nil ? Self.globalValue() : "")
        if let project, let value = manifest?["symbolPolicy"] as? String {
            symbolPolicy = value
            symbolFollowGlobal = false
        } else {
            symbolPolicy = UserDefaults.standard.string(forKey: "TweakBoxSymbolPolicy") ?? "auto"
            symbolFollowGlobal = project != nil
        }
        advancedExpanded = Self.advanced.contains { $0.value == Self.preset(for: selected) }
    }

    private func optionRow(value: String, detail: String, icon: String) -> some View {
        Button {
            selected = value
            if let project {
                try? TweakBoxProjectStore.updateManifest(at: project.root) { $0["optimization"] = value }
            } else {
                UserDefaults.standard.set(value, forKey: "TweakBoxOptimization")
            }
        } label: {
            checkRow(icon: icon, title: Self.name(for: value), detail: detail,
                     checked: Self.preset(for: selected) == value)
        }
        .buttonStyle(.plain)
    }

    private func checkRow(icon: String, title: String, detail: String,
                          checked: Bool) -> some View {
        HStack(spacing: TweakBoxTheme.rowSpacing) {
            TweakBoxIconBadge(icon)
            VStack(alignment: .leading, spacing: 2) {
                Text(title.tweakBoxLocalized).font(TweakBoxTheme.titleFont)
                    .foregroundStyle(TweakBoxTheme.primaryText)
                Text(detail.tweakBoxLocalized).font(TweakBoxTheme.secondaryFont)
                    .foregroundStyle(TweakBoxTheme.secondaryText)
            }
            Spacer()
        }
        .tweakBoxGlassRow(selected: checked)
    }

    private func symbolRow(value: String, title: String, detail: String, icon: String) -> some View {
        Button {
            if value.isEmpty {
                symbolFollowGlobal = true
                if let project {
                    try? TweakBoxProjectStore.updateManifest(at: project.root) {
                        $0.removeValue(forKey: "symbolPolicy")
                    }
                }
            } else {
                symbolFollowGlobal = false
                symbolPolicy = value
                if let project {
                    try? TweakBoxProjectStore.updateManifest(at: project.root) { $0["symbolPolicy"] = value }
                } else {
                    UserDefaults.standard.set(value, forKey: "TweakBoxSymbolPolicy")
                }
            }
        } label: {
            checkRow(icon: icon, title: title, detail: detail,
                     checked: (value.isEmpty && symbolFollowGlobal)
                         || (!value.isEmpty && !symbolFollowGlobal && symbolPolicy == value))
        }
        .buttonStyle(.plain)
    }

    private func clearProjectOverride() {
        guard let project else { return }
        selected = ""
        try? TweakBoxProjectStore.updateManifest(at: project.root) { $0.removeValue(forKey: "optimization") }
    }
}
