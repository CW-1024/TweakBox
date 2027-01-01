// 分享扩展：系统分享面板里选 TweakBox 后，把文件拷进
// App Group 共享容器的 TweakBoxShareInbox，再打开主 App
// 取走导入。目录名独有：签名工具把多个 App 的 App Group
// 换到同一组池，通用名会串进别的 App 的残留文件。
// 打开主 App 不能用 extensionContext.open：它只对 Today
// 小组件有效，分享扩展里调用静默失败、App 不打开。
// iOS 18 起用 UIWindowScene.open（扩展里正式可用的打开
// 路径）；iOS 16/17 沿 responder 链找到 UIApplication
// 再运行时调用打开。
import UIKit
import UniformTypeIdentifiers

final class ShareViewController: UIViewController {
    // 失败计数：拷贝在提供方回调队列上完成，串行队列保护。
    private let counterQueue = DispatchQueue(label: "TweakBoxShareCounter")
    private var failed = 0

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        copySharedFiles()
    }

    private func copySharedFiles() {
        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? [])
            .flatMap { $0.attachments ?? [] }
        // 容器不可达（entitlement 被签名剥掉）时也打开主 App
        // 把失败数带回去提示，不静默结束。
        guard let inbox = Self.shareInboxURL() else {
            finish(failed: providers.count)
            return
        }
        do {
            try FileManager.default.createDirectory(
                at: inbox, withIntermediateDirectories: true)
        } catch {
            finish(failed: providers.count)
            return
        }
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
                    forTypeIdentifier: identifier) { [weak self] url, _ in
                    defer { group.leave() }
                    guard let self else { return }
                    guard let url, Self.copy(url, into: inbox) else {
                        self.countFailure()
                        return
                    }
                }
            } else {
                countFailure()
            }
        }
        group.notify(queue: .main) { [weak self] in
            guard let self else { return }
            finish(failed: counterQueue.sync { self.failed })
        }
    }

    private func countFailure() {
        counterQueue.sync { failed += 1 }
    }

    private static func shareInboxURL() -> URL? {
        TweakBoxAppGroup.containerURL()?.appendingPathComponent(
            "TweakBoxShareInbox", isDirectory: true)
    }

    /// 拷进 TweakBoxShareInbox，同名自动加 (2)、(3) 后缀不覆盖。
    private static func copy(_ source: URL, into inbox: URL) -> Bool {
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
        do {
            try fm.copyItem(at: source, to: destination)
            return true
        } catch {
            return false
        }
    }

    /// 打开主 App 让它扫 TweakBoxShareInbox，结束扩展。
    /// 失败数随 URL 带回，主 App 提示导入失败，不静默。
    /// iOS 18 起 UIWindowScene.open 是扩展里正式可用的
    /// 打开路径；低版本 UIApplication.open 标了扩展不可用、
    /// 直写编译不过，沿 responder 链找到 UIApplication
    /// 后用运行时调用。打开失败也结束扩展，文件已在
    /// TweakBoxShareInbox，用户手动打开主 App 时启动
    /// 扫描同样导入，不丢文件。
    private func finish(failed: Int) {
        guard let url = URL(string: "tweakbox://share?failed=\(failed)")
        else {
            extensionContext?.completeRequest(returningItems: nil)
            return
        }
        if #available(iOS 18.0, *), let scene = view.window?.windowScene {
            scene.open(url, options: nil) { [weak self] _ in
                self?.extensionContext?.completeRequest(returningItems: nil)
            }
            return
        }
        let selector = NSSelectorFromString(
            "openURL:options:completionHandler:")
        var responder: UIResponder? = self
        while let current = responder {
            if current is UIApplication,
               let method = class_getInstanceMethod(
                   type(of: current), selector) {
                typealias Open = @convention(c) (
                    AnyObject, Selector, NSURL, NSDictionary,
                    @convention(block) (Bool) -> Void) -> Void
                let open = unsafeBitCast(
                    method_getImplementation(method), to: Open.self)
                open(current, selector, url as NSURL, [:]) { [weak self] _ in
                    self?.extensionContext?.completeRequest(
                        returningItems: nil)
                }
                return
            }
            responder = current.next
        }
        extensionContext?.completeRequest(returningItems: nil)
    }
}
