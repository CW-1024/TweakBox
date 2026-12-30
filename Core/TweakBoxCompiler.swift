// TweakBoxCompiler.swift — Swift wrapper over TweakBoxCompilerEngine (ObjC).
// Swift UI calls only this layer; engine internals and the dlopen
// toolchain stay on the ObjC side.
//
// Threading:
//  - build(project:options:) must be called from the main actor. It creates
//    the engine and starts it; the engine itself moves the work onto a
//    background queue and always calls progress/completion back on the main
//    thread, so onProgress may update UI directly.
//  - cancel() may be called from any thread; it only flips the engine's
//    atomic cancelRequested flag, which the worker loop polls.

import Foundation

/// Options for one build. project is the imported project directory
/// (MobileCompiler.json + sources); source overrides the entry source file
/// project 为 nil 时作为入口源文件。
public struct TweakBoxBuildOptions {
    public var sourceURL: URL?
    /// nil keeps the manual-build checkpoint policy.
    public var checkpointCacheDirectory: URL?
    /// Called on the main thread (fraction = step / total commands).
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
    /// Build-<uuid> directory (contains build.log, report.json, artifacts).
    public let buildDirectory: URL?
    /// .deb path of the primary scheme, nil when packaging was off.
    public let packagePath: URL?
    /// The exact dictionary written to report.json (nil on pre-build failure).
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

    /// Builds the project. Returns when the engine calls buildCompletion.
    /// If a build is already running, returns success=false immediately
    /// without starting another one.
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
            // Already on the main thread (engine dispatches here); calling
            // the handler directly keeps UI updates on the main actor.
            onProgress?(label ?? "", fraction)
        }
        engine.statusTextHandler = { _ in /* console text stays with the UI shell */ }
        // Guard against a double resume: the engine calls buildCompletion
        // exactly once per build, but never trust a callback contract twice.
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

    /// Requests cancellation of a running build. Safe from any thread.
    public nonisolated func cancel() {
        Task { @MainActor in
            self.engine?.cancelRequested = true
        }
    }
}
