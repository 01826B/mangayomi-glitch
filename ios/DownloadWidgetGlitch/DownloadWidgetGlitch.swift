import ActivityKit
import SwiftUI
import WidgetKit

struct DownloadWidgetGlitch: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: DownloadActivityAttributesGlitch.self) { context in
      DownloadActivityContentGlitch(state: context.state, stale: context.isStale)
        .activityBackgroundTint(nil)
        .activitySystemActionForegroundColor(DownloadActivityPresentationGlitch.tint(context.state))
    } dynamicIsland: { context in
      let tint = DownloadActivityPresentationGlitch.tint(context.state)
      return DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          Gauge(value: context.state.fraction) {
            EmptyView()
          } currentValueLabel: {
            Image(systemName: DownloadActivityPresentationGlitch.symbol(context.state))
              .font(.system(size: 14, weight: .semibold))
          }
          .gaugeStyle(.accessoryCircularCapacity).tint(tint)
          .frame(width: 44, height: 44)
          .padding(.leading, 4).padding(.top, 2)
        }
        DynamicIslandExpandedRegion(.center) {
          DownloadActivityTitlesGlitch(state: context.state)
            .padding(.horizontal, 6).padding(.top, 4)
        }
        DynamicIslandExpandedRegion(.trailing) {
          DownloadActivityCountGlitch(state: context.state)
            .padding(.trailing, 4).padding(.top, 4)
        }
        DynamicIslandExpandedRegion(.bottom) {
          DownloadActivityContentGlitch(state: context.state, stale: context.isStale, island: true)
        }
      } compactLeading: {
        Image(systemName: DownloadActivityPresentationGlitch.symbol(context.state))
          .font(.system(size: 13, weight: .semibold)).foregroundStyle(tint)
      } compactTrailing: {
        HStack(spacing: 4) {
          DownloadActivityRingGlitch(state: context.state, size: 14)
          Text("\(context.state.percent)%").font(.caption2).monospacedDigit()
            .contentTransition(.numericText())
        }
      } minimal: {
        DownloadActivityRingGlitch(state: context.state, size: 16)
      }
      .keylineTint(tint)
    }
  }
}
