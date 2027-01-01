// 长任务实时活动：灵动岛与锁屏显示任务名、进度与完成状态。
// 属性定义主 App 与 Widget 扩展共用；中心类供 ObjC 任务层调用。
import ActivityKit
import Foundation

struct TweakBoxTaskAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// 0...1 进度；未知进度时用已用时推进的估算值。
        var progress: Double
        var stage: String
        var finished: Bool
        var success: Bool
    }
    var name: String
    var startedAt: Date
}

@objc final class TweakBoxLiveActivityCenter: NSObject {
    /// 开始实时活动，返回活动标识；系统未授权/不支持返回空串。
    @objc static func start(name: String) -> String {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return "" }
        let attributes = TweakBoxTaskAttributes(name: name, startedAt: Date())
        let state = TweakBoxTaskAttributes.ContentState(
            progress: 0.05, stage: name, finished: false, success: false)
        do {
            let activity = try Activity.request(
                attributes: attributes,
                content: ActivityContent(state: state, staleDate: nil))
            return activity.id
        } catch {
            return ""
        }
    }

    /// 更新进度（0...1）与阶段文案。
    @objc static func update(id: String, progress: Double, stage: String) {
        guard !id.isEmpty else { return }
        Task {
            for activity in Activity<TweakBoxTaskAttributes>.activities
            where activity.id == id {
                await activity.update(ActivityContent(
                    state: .init(progress: min(max(progress, 0), 1),
                                 stage: stage, finished: false, success: false),
                    staleDate: nil))
            }
        }
    }

    /// 结束：先显示完成状态，稍后由系统收起。
    @objc static func end(id: String, success: Bool, message: String) {
        guard !id.isEmpty else { return }
        Task {
            for activity in Activity<TweakBoxTaskAttributes>.activities
            where activity.id == id {
                await activity.end(ActivityContent(
                    state: .init(progress: 1, stage: message,
                                 finished: true, success: success),
                    staleDate: nil),
                    dismissalPolicy: .after(Date().addingTimeInterval(30)))
            }
        }
    }
}
