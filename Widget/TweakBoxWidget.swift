// Widget 扩展：长任务实时活动的锁屏与灵动岛界面，
// 深色玻璃卡与 App 主题一致（炭黑底、暖米字）。
import ActivityKit
import SwiftUI
import WidgetKit

@main
struct TweakBoxWidgetBundle: WidgetBundle {
    var body: some Widget {
        TweakBoxTaskLiveActivity()
    }
}

struct TweakBoxTaskLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TweakBoxTaskAttributes.self) { context in
            // 锁屏 / 横幅
            HStack(spacing: 12) {
                Image(systemName: context.state.finished
                      ? (context.state.success ? "checkmark.circle.fill" : "xmark.circle.fill")
                      : "hammer.fill")
                    .font(.title2)
                    .foregroundStyle(Color(red: 0.92, green: 0.92, blue: 0.90))
                VStack(alignment: .leading, spacing: 4) {
                    Text(context.attributes.name)
                        .font(.headline)
                    Text(context.state.stage)
                        .font(.caption)
                        .opacity(0.75)
                        .lineLimit(1)
                    ProgressView(value: context.state.progress)
                        .tint(Color(red: 0.92, green: 0.92, blue: 0.90))
                }
                Text(timerInterval: context.attributes.startedAt...Date.distantFuture,
                     countsDown: false)
                    .font(.caption.monospacedDigit())
                    .frame(width: 44)
            }
            .padding()
            .activityBackgroundTint(Color(red: 0.16, green: 0.16, blue: 0.16))
            .activitySystemActionForegroundColor(
                Color(red: 0.92, green: 0.92, blue: 0.90))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: "hammer.fill")
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("\(Int(context.state.progress * 100))%")
                        .font(.caption.monospacedDigit())
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(context.attributes.name).font(.headline)
                        Text(context.state.stage)
                            .font(.caption).opacity(0.75).lineLimit(1)
                        ProgressView(value: context.state.progress)
                    }
                }
            } compactLeading: {
                Image(systemName: context.state.finished
                      ? "checkmark.circle.fill" : "hammer.fill")
            } compactTrailing: {
                Text("\(Int(context.state.progress * 100))%")
                    .font(.caption2.monospacedDigit())
            } minimal: {
                Image(systemName: "hammer.fill")
            }
        }
    }
}
