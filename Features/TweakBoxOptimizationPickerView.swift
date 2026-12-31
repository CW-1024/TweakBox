// TweakBox 优化方案与符号策略选择：软件设置里全局生效。
import SwiftUI

struct TweakBoxOptimizationPickerView: View {
    @TweakBoxLanguageWatch private var languageWatch
    @State private var selected = ""
    @State private var symbolPolicy = "auto"

    /// 优化方案表：名称/图标/说明同源。
    static let options: [(value: String, name: String, detail: String, icon: String)] = [
        ("release-speed", "默认均衡 · -O2", "日常推荐，兼顾运行效率与代码体积。", "slider.horizontal.3"),
        ("release-size", "体积优先 · -Os", "更注重体积，接近 Theos 正式构建的默认级别。",
         "arrow.down.right.and.arrow.up.left"),
        ("debug", "调试排错 · -O0", "关闭常规优化，便于定位问题。", "ladybug"),
    ]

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
            section("优化方案", footer: "默认使用 -O2，修改后对所有项目生效。") {
                ForEach(Self.options, id: \.value) { row in
                    optionRow(value: row.value, detail: row.detail, icon: row.icon)
                }
            }
            section("符号处理", footer: "自动模式下，调试排错（-O0）保留完整符号；其他方案裁剪发布副本，同时保存完整调试副本与离线符号索引。") {
                symbolRow(value: "auto", title: "自动裁剪",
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
        .tweakBoxGlassNavigationBar(title: "优化方案")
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
        selected = Self.globalValue()
        symbolPolicy = UserDefaults.standard.string(forKey: "TweakBoxSymbolPolicy") ?? "auto"
    }

    private func optionRow(value: String, detail: String, icon: String) -> some View {
        Button {
            selected = value
            UserDefaults.standard.set(value, forKey: "TweakBoxOptimization")
        } label: {
            checkRow(icon: icon, title: Self.name(for: value), detail: detail,
                     checked: Self.preset(for: selected) == value)
        }
        .buttonStyle(.plain)
    }

    private func checkRow(icon: String, title: String, detail: String,
                          checked: Bool) -> some View {
        TweakBoxListRow(icon: icon, title: title.tweakBoxLocalized,
                        subtitle: detail.tweakBoxLocalized, options: .init(selected: checked))
    }

    private func symbolRow(value: String, title: String, detail: String, icon: String) -> some View {
        Button {
            symbolPolicy = value
            UserDefaults.standard.set(value, forKey: "TweakBoxSymbolPolicy")
        } label: {
            checkRow(icon: icon, title: title, detail: detail,
                     checked: symbolPolicy == value)
        }
        .buttonStyle(.plain)
    }
}
