// 分享扩展：系统分享面板里选 TweakBox 后，把文件拷进
// App Group 共享容器的 ShareInbox，再打开主 App 取走导入。
// 这条路不走文档打开机制，签名工具开文件共享也不影响接收。
import UIKit
import UniformTypeIdentifiers

final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        copySharedFiles()
    }

    private func copySharedFiles() {
        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? [])
            .flatMap { $0.attachments ?? [] }
        guard let inbox = Self.shareInboxURL() else {
            finish(openApp: false)
            return
        }
        try? FileManager.default.createDirectory(
            at: inbox, withIntermediateDirectories: true)
        let group = DispatchGroup()
        for provider in providers {
            // 按提供方登记的类型取文件表示，文件、文件夹、包都覆盖。
            if let identifier = provider.registeredTypeIdentifiers.first(where: {
                guard let type = UTType($0) else { return false }
                return type.conforms(to: .data) || type.conforms(to: .folder)
                    || type.conforms(to: .package)
            }) {
                group.enter()
                provider.loadFileRepresentation(
                    forTypeIdentifier: identifier) { url, _ in
                    defer { group.leave() }
                    guard let url else { return }
                    Self.copy(url, into: inbox)
                }
            }
        }
        group.notify(queue: .main) { [weak self] in
            self?.finish(openApp: true)
        }
    }

    private static func shareInboxURL() -> URL? {
        FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: "group.com.tweakbox.app")?
            .appendingPathComponent("ShareInbox", isDirectory: true)
    }

    /// 拷进 ShareInbox，同名自动加 (2)、(3) 后缀不覆盖。
    private static func copy(_ source: URL, into inbox: URL) {
        let fm = FileManager.default
        let name = source.lastPathComponent
        var destination = inbox.appendingPathComponent(name)
        if fm.fileExists(atPath: destination.path) {
            let base = (name as NSString).deletingPathExtension
            let ext = (name as NSString).pathExtension
            var index = 2
            repeat {
                let candidate = ext.isEmpty
                    ? "\(base) (\(index))"
                    : "\(base) (\(index)).\(ext)"
                destination = inbox.appendingPathComponent(candidate)
                index += 1
            } while fm.fileExists(atPath: destination.path)
        }
        try? fm.copyItem(at: source, to: destination)
    }

    /// 打开主 App 让它扫 ShareInbox，结束扩展。
    private func finish(openApp: Bool) {
        guard openApp, let url = URL(string: "tweakbox://share") else {
            extensionContext?.completeRequest(returningItems: nil)
            return
        }
        extensionContext?.open(url) { [weak self] _ in
            self?.extensionContext?.completeRequest(returningItems: nil)
        }
    }
}
