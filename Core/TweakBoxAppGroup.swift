// App Group 共享容器定位，主 App 与分享扩展共用。
// 签名工具重签时会改写 bundle id 并把 App Group 换成
// 签名账号名下的组，写死的组名对不上、容器取不到，
// 所以按顺序动态发现，第一个可达的即实际生效的组：
// 1. Info.plist 的 ALTAppGroups（AltStore 系签名工具写入
//    的实际组名列表）；
// 2. 本进程 entitlement 里 com.apple.security.application-groups
//    的实际值（SecTaskCopyValueForEntitlement 读取，签名
//    改写后这里就是生效值；该函数不在 iOS 公开 SDK 头
//    文件里，运行时 dlsym 取）；
// 3. 工程里写死的组名（未被改写时命中）。
import Darwin
import Foundation

enum TweakBoxAppGroup {
    /// 工程 entitlements 里写死的组名，未重签改写时生效。
    private static let declared = "group.com.tweakbox.app"

    /// 候选组名（去重保序），进程内只发现一次。
    private static let candidates: [String] = {
        var seen = Set<String>()
        return (altAppGroups + entitlementGroups + [declared])
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }()

    /// 第一个可达候选组的共享容器；全不可达返回 nil
    /// （entitlement 被签名剥掉时如此）。
    static func containerURL() -> URL? {
        for group in candidates {
            if let url = FileManager.default.containerURL(
                forSecurityApplicationGroupIdentifier: group) {
                return url
            }
        }
        return nil
    }

    /// Info.plist 里签名工具写入的实际组名列表。
    private static var altAppGroups: [String] {
        Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups")
            as? [String] ?? []
    }

    /// 本进程 entitlement 里实际生效的组名列表。
    private static var entitlementGroups: [String] {
        typealias CreateTask = @convention(c) (
            UnsafeRawPointer?) -> UnsafeMutableRawPointer?
        typealias CopyEntitlement = @convention(c) (
            UnsafeMutableRawPointer, CFString,
            UnsafeMutablePointer<Unmanaged<CFError>?>?)
            -> Unmanaged<CFTypeRef>?
        let handle = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        guard let createSymbol = dlsym(handle, "SecTaskCreateFromSelf"),
              let copySymbol = dlsym(
                handle, "SecTaskCopyValueForEntitlement")
        else { return [] }
        let createTask = unsafeBitCast(createSymbol, to: CreateTask.self)
        let copyEntitlement = unsafeBitCast(
            copySymbol, to: CopyEntitlement.self)
        // SecTask 进程内只创建一次，不手动释放
        // （CFRelease 在 Swift 中不可用）。
        guard let task = createTask(nil) else { return [] }
        guard let value = copyEntitlement(
            task, "com.apple.security.application-groups" as CFString, nil)?
            .takeRetainedValue()
        else { return [] }
        if let groups = value as? [String] { return groups }
        if let group = value as? String { return [group] }
        return []
    }
}
