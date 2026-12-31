// TweakBox 源码快照：精选源码随包提供，释放到 Documents 离线编辑、导出与恢复。
import SwiftUI

/// 源码快照操作：随包 zip 只读，释放副本可编辑，用户修改不被覆盖。
enum TweakBoxSourceSnapshot {
    /// 释放目录：Documents/TweakBox源码，文件页可见可编辑。
    static var directory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TweakBox源码", isDirectory: true)
    }

    static var isReleased: Bool {
        FileManager.default.fileExists(atPath: directory.path)
    }

    /// 释放或恢复：先解压到暂存目录，成功后再替换，避免失败丢修改。
    /// 已释放且非恢复时直接返回，保留用户修改。
    static func release(restore: Bool) -> Bool {
        if isReleased && !restore { return true }
        guard let zip = Bundle.main.url(forResource: "TweakBoxSource", withExtension: "zip")
        else { return false }
        let fm = FileManager.default
        let staging = fm.temporaryDirectory
            .appendingPathComponent("TweakBoxSource-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: staging) }
        var error: NSError?
        guard TweakBoxExtractArchive(zip, staging, nil, nil, nil, &error) else { return false }
        // 快照 zip 内含顶层 TweakBox 目录，释放时去掉这一层。
        let inner = staging.appendingPathComponent("TweakBox", isDirectory: true)
        let source = fm.fileExists(atPath: inner.path) ? inner : staging
        do {
            if isReleased { try fm.removeItem(at: directory) }
            try fm.moveItem(at: source, to: directory)
            return true
        } catch { return false }
    }

    /// 导出当前源码目录为 zip，返回临时文件供分享。
    static func exportZip() -> URL? {
        guard isReleased else { return nil }
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("TweakBox源码.zip")
        try? FileManager.default.removeItem(at: destination)
        return TweakBoxFileZip.makeZip(urls: [directory], to: destination) ? destination : nil
    }
}

/// 设置子页：释放源码、打开编辑、导出 ZIP、恢复原始。
struct TweakBoxSourceView: View {
    @State private var released = TweakBoxSourceSnapshot.isReleased
    @State private var taskState: TweakBoxTaskState?
    @State private var share: TweakBoxShareURLs?
    @State private var showRestoreConfirm = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                TweakBoxSectionTitle("源码")
                TweakBoxGlassGroupCard {
                    row(icon: "shippingbox", title: released ? "已释放到文件" : "释放源码",
                        subtitle: "Documents/TweakBox源码，离线编辑",
                        chevron: false) { run(restore: false) }
                    TweakBoxGlassDivider()
                    NavigationLink {
                        TweakBoxFileManagerView(directory: TweakBoxSourceSnapshot.directory)
                            .navigationTitle("TweakBox源码")
                            .navigationBarTitleDisplayMode(.inline)
                    } label: {
                        TweakBoxSettingsRow(icon: "folder", title: "打开源码目录",
                                        subtitle: "查看与编辑源码文件", chevron: true)
                    }
                    .disabled(!released)
                    .opacity(released ? 1 : 0.45)
                    TweakBoxGlassDivider()
                    row(icon: "square.and.arrow.up", title: "导出源码 ZIP",
                        subtitle: "分享当前源码（含你的修改）", chevron: false) { export() }
                    TweakBoxGlassDivider()
                    row(icon: "arrow.counterclockwise", title: "恢复原始源码",
                        subtitle: "覆盖释放副本，修改将丢失", chevron: false) {
                        showRestoreConfirm = true
                    }
                }
                Text("源码快照含自有源码、工程与许可证；SDK 与工具链复用 App 内置资源。改完导出 ZIP 后用 Mac 或云端打包。")
                    .font(TweakBoxTheme.secondaryFont)
                    .foregroundStyle(TweakBoxTheme.secondaryText)
                    .padding(.horizontal, 4)
            }
            .padding(.horizontal, TweakBoxTheme.pageInset)
            .padding(.vertical, 12)
            .frame(maxWidth: TweakBoxTheme.contentMaxWidth)
            .frame(maxWidth: .infinity)
        }
        .background(TweakBoxGlassBackground())
        .navigationTitle("TweakBox 源码")
        .navigationBarTitleDisplayMode(.inline)
        .tweakBoxGlassNavigationBar()
        .tweakBoxTaskOverlay(taskState) { taskState = nil }
        .tweakBoxConfirmDialog(title: "恢复原始源码",
                              message: "释放副本将被原始快照覆盖，你的修改会丢失。",
                              confirmTitle: "恢复", destructive: true,
                              isPresented: $showRestoreConfirm) { run(restore: true) }
        .sheet(item: $share) { TweakBoxShareSheet(items: $0.urls) }
        .onAppear { released = TweakBoxSourceSnapshot.isReleased }
    }

    private func row(icon: String, title: String, subtitle: String, chevron: Bool,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            TweakBoxSettingsRow(icon: icon, title: title, subtitle: subtitle, chevron: chevron)
        }
        .buttonStyle(.plain)
        .disabled(taskState != nil)
    }

    private func run(restore: Bool) {
        taskState = TweakBoxTaskState(title: restore ? "正在恢复源码…" : "正在释放源码…")
        let token = TweakBoxTaskBegin(restore ? "恢复源码" : "释放源码")
        DispatchQueue.global(qos: .userInitiated).async {
            let ok = TweakBoxSourceSnapshot.release(restore: restore)
            DispatchQueue.main.async {
                released = TweakBoxSourceSnapshot.isReleased
                let text = ok ? "源码在 Documents/TweakBox源码" : "操作失败"
                taskState = TweakBoxTaskState(
                    title: ok ? (restore ? "已恢复原始源码" : "源码已释放")
                              : (restore ? "恢复失败" : "释放失败"),
                    detail: text, result: ok)
                TweakBoxTaskEnd(token, ok, text.tweakBoxLocalized)
                if ok { dismissSoon() }
            }
        }
    }

    private func export() {
        taskState = TweakBoxTaskState(title: "正在导出源码…")
        let token = TweakBoxTaskBegin("导出源码")
        DispatchQueue.global(qos: .userInitiated).async {
            let url = TweakBoxSourceSnapshot.exportZip()
            DispatchQueue.main.async {
                let ok = url != nil
                taskState = ok ? nil
                    : TweakBoxTaskState(title: "导出失败", detail: "请先释放源码", result: false)
                TweakBoxTaskEnd(token, ok, ok ? "源码 ZIP 已生成".tweakBoxLocalized
                                              : "导出失败".tweakBoxLocalized)
                if let url { share = TweakBoxShareURLs(urls: [url]) }
            }
        }
    }

    private func dismissSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            if taskState?.result == true { taskState = nil }
        }
    }
}
