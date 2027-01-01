// 分享扩展：系统分享面板里选 TweakBox 后，把文件拷进
// App Group 共享容器的 ShareInbox，再打开主 App 取走导入。
// 这条路不走文档打开机制，签名工具开文件共享也不影响接收。
// 打开主 App 不能用 extensionContext.open：它只对 Today
// 小组件有效，分享扩展里调用静默失败、App 不打开。
// iOS 18 起用 UIWindowScene.open（扩展里正式可用的打开
// 路径）；iOS 16/17 沿 responder 链找到 UIApplication
// 再运行时调用打开。
import UIKit
import UniformTypeIdentifiers

final class ShareViewController: UIViewController {
    // 诊断计数：拷贝在提供方回调队列上完成，串行队列保护。
    private let counterQueue = DispatchQueue(label: "TweakBoxShareDiag")
    private var copied = 0
    private var failed = 0

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        copySharedFiles()
    }

    private func copySharedFiles() {
        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? [])
            .flatMap { $0.attachments ?? [] }
        // 诊断：扩展是否被系统拉起、拿到几个提供方、容器在不在。
        // 容器不可达（entitlement 被签名剥掉）时也打开主 App
        // 把结果带回去记日志，不静默结束。
        Self.diagLog("扩展启动 bundleId=\(Bundle.main.bundleIdentifier ?? "无") "
            + "提供方=\(providers.count) 类型="
            + providers.map { $0.registeredTypeIdentifiers.joined(separator: "/") }
                .joined(separator: ", ")
            + " AppGroup候选=" + TweakBoxAppGroup.candidates.joined(separator: ","))
        guard let inbox = Self.shareInboxURL() else {
            Self.diagLog("扩展容器不可达（containerURL=nil）")
            finish(containerOK: false, providers: providers.count)
            return
        }
        do {
            try FileManager.default.createDirectory(
                at: inbox, withIntermediateDirectories: true)
        } catch {
            Self.diagLog("扩展建 ShareInbox 失败: \(error.localizedDescription)")
            finish(containerOK: false, providers: providers.count)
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
                    forTypeIdentifier: identifier) { [weak self] url, error in
                    defer { group.leave() }
                    guard let self else { return }
                    guard let url else {
                        self.count(ok: false)
                        Self.diagLog("扩展取文件失败 类型=\(identifier) "
                            + "错误=\(error?.localizedDescription ?? "无")")
                        return
                    }
                    let result = Self.copy(url, into: inbox)
                    self.count(ok: result == nil)
                    Self.diagLog(result == nil
                        ? "扩展已写入 ShareInbox: \(url.lastPathComponent)"
                        : "扩展写入失败 \(url.lastPathComponent): \(result ?? "")")
                }
            } else {
                count(ok: false)
                Self.diagLog("扩展无可用类型: "
                    + provider.registeredTypeIdentifiers.joined(separator: "/"))
            }
        }
        group.notify(queue: .main) { [weak self] in
            self?.finish(containerOK: true, providers: providers.count)
        }
    }

    private func count(ok: Bool) {
        counterQueue.sync {
            if ok { copied += 1 } else { failed += 1 }
        }
    }

    private static func containerURL() -> URL? {
        TweakBoxAppGroup.containerURL()
    }

    private static func shareInboxURL() -> URL? {
        containerURL()?.appendingPathComponent("ShareInbox", isDirectory: true)
    }

    /// 拷进 ShareInbox，同名自动加 (2)、(3) 后缀不覆盖。
    /// 返回 nil 为成功，否则为失败原因（诊断日志用）。
    private static func copy(_ source: URL, into inbox: URL) -> String? {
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
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// 诊断日志写共享容器根目录，主 App 扫 ShareInbox 时合并；
    /// 容器不可达时写不了，靠打开主 App 的 URL 参数带回结果。
    private static let diagLock = NSLock()

    private static func diagLog(_ line: String) {
        diagLock.lock()
        defer { diagLock.unlock() }
        guard let container = containerURL() else { return }
        let file = container.appendingPathComponent("TweakBox诊断日志-扩展.txt")
        let stamp = ISO8601DateFormatter().string(from: Date())
        let text = "[\(stamp)] \(line)\n"
        if let handle = try? FileHandle(forWritingTo: file) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(text.utf8))
        } else {
            try? Data(text.utf8).write(to: file)
        }
    }

    /// 打开主 App 让它扫 ShareInbox，结束扩展。
    /// 拷贝计数随 URL 带回，主 App 的 onOpenURL 日志里能看到
    /// 扩展到底写没写进去，容器不可达也不静默。
    /// iOS 18 起 UIWindowScene.open 是扩展里正式可用的
    /// 打开路径；低版本 UIApplication.open 标了扩展不可用、
    /// 直写编译不过，沿 responder 链找到 UIApplication
    /// 后用运行时调用。打开失败也结束扩展，文件已在
    /// ShareInbox，用户手动打开主 App 时启动扫描同样
    /// 导入，不丢文件。
    private func finish(containerOK: Bool, providers: Int) {
        let (copiedCount, failedCount) = counterQueue.sync { (copied, failed) }
        let url = URL(string: "tweakbox://share?container=\(containerOK ? 1 : 0)"
            + "&providers=\(providers)&copied=\(copiedCount)&failed=\(failedCount)")
        guard let url else {
            extensionContext?.completeRequest(returningItems: nil)
            return
        }
        Self.diagLog("扩展打开主 App: \(url.absoluteString)")
        if #available(iOS 18.0, *), let scene = view.window?.windowScene {
            scene.open(url, options: nil) { [weak self] success in
                Self.diagLog("扩展打开主 App 结果(scene): \(success)")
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
                open(current, selector, url as NSURL, [:]) { [weak self] success in
                    Self.diagLog("扩展打开主 App 结果: \(success)")
                    self?.extensionContext?.completeRequest(
                        returningItems: nil)
                }
                return
            }
            responder = current.next
        }
        Self.diagLog("扩展打开主 App 结果: responder 链无 UIApplication")
        extensionContext?.completeRequest(returningItems: nil)
    }
}
