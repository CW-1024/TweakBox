// TweakBoxCompiler.swift — Swift 构建接口，封装 ObjC 构建引擎。
// 界面只调用这一层；引擎内部与 dlopen 工具链留在 ObjC 侧。
// 线程：build 在主 actor 调用，引擎在后台队列工作，进度/完成回调回主线程；
// cancel 可在任意线程调用，只置引擎的 atomic 取消标志。

import Foundation

/// 单次构建选项；sourceURL 覆盖入口源文件。
public struct TweakBoxBuildOptions {
    public var sourceURL: URL?
    /// 保留兼容字段：当前不复用已编译对象，每次构建完整重新编译，不支持检查点续跑。
    public var checkpointCacheDirectory: URL?
    /// 主线程回调，fraction 为已完成命令占比。
    public var onProgress: ((String, Double) -> Void)?

    public init(sourceURL: URL? = nil,
                checkpointCacheDirectory: URL? = nil,
                onProgress: ((String, Double) -> Void)? = nil) {
        self.sourceURL = sourceURL
        self.checkpointCacheDirectory = checkpointCacheDirectory
        self.onProgress = onProgress
    }
}

public struct TweakBoxBuildResult {
    public let success: Bool
    /// Build-<uuid> 目录，含 build.log、report.json 与产物。
    public let buildDirectory: URL?
    /// 主方案 deb 路径，未打包时为 nil。
    public let packagePath: URL?
    /// 写入 report.json 的同一字典，构建前失败时为 nil。
    public let report: [String: Any]?

    public init(success: Bool, buildDirectory: URL?, packagePath: URL?, report: [String: Any]?) {
        self.success = success
        self.buildDirectory = buildDirectory
        self.packagePath = packagePath
        self.report = report
    }
}

@MainActor
public final class TweakBoxCompiler {
    private var engine: TweakBoxCompilerEngine?

    public init() {}

    /// 构建项目，引擎完成回调后返回；已有构建在执行时立即返回失败。
    public func build(project: URL, options: TweakBoxBuildOptions = TweakBoxBuildOptions()) async -> TweakBoxBuildResult {
        if TweakBoxBuildIsRunning() {
            return TweakBoxBuildResult(success: false, buildDirectory: nil, packagePath: nil, report: nil)
        }
        let engine = TweakBoxCompilerEngine()
        self.engine = engine
        engine.importedProject = project.path
        if let source = options.sourceURL { engine.importedSource = source.path }
        if let cache = options.checkpointCacheDirectory {
            engine.checkpointCacheDirectory = cache.path
        }
        let onProgress = options.onProgress
        engine.buildProgress = { label, fraction in
            // 引擎已切回主线程，可直接更新界面。
            onProgress?(label ?? "", fraction)
        }
        engine.statusTextHandler = { _ in /* 控制台文本由界面层处理 */ }
        // 防重复 resume：完成回调只应触发一次。
        final class ResumedBox: @unchecked Sendable { var value = false }
        let resumed = ResumedBox()
        let result = await withCheckedContinuation { (continuation: CheckedContinuation<TweakBoxBuildResult, Never>) in
            engine.buildCompletion = { success in
                guard !resumed.value else { return }
                resumed.value = true
                let report = engine.lastReport as? [String: Any]
                continuation.resume(returning: TweakBoxBuildResult(
                    success: success,
                    buildDirectory: engine.lastBuild.map { URL(fileURLWithPath: $0) },
                    packagePath: engine.lastPackage.map { URL(fileURLWithPath: $0) },
                    report: report))
            }
            engine.build()
        }
        return result
    }

    /// 请求取消正在执行的构建，任意线程可调用。
    public nonisolated func cancel() {
        Task { @MainActor in
            self.engine?.cancelRequested = true
        }
    }
}
