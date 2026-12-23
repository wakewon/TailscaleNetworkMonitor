import ActivityKit
import SwiftUI
import WidgetKit

@main
struct RouteWidgets: WidgetBundle {
    var body: some Widget { RouteWidget() }
}

private struct RouteWidget: Widget {
    private let settings = URL(string: "tnm-route://settings")

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RouteAttributes.self) { context in
            VStack(spacing: 12) {
                Text(context.isStale ? "正在等待路径更新" : "Tailscale · \(context.state.total) 台设备")
                    .font(.headline)
                if !context.isStale { RouteBreakdown(counts: context.state) }
            }
            .padding()
            .widgetURL(settings)
        } dynamicIsland: { context in
            let counts = context.state
            let route: Route = context.isStale ? .idle : counts.priority
            // 系统可能单独折叠较窄的尾部区域。把数字与路径作为一个整体排版。
            let badge = HStack(spacing: 3) {
                RouteGlyph(route: route).fill(route.tint).frame(width: 17, height: 17)
                if !context.isStale, let count = counts.badgeCount {
                    Text(verbatim: String(count)).monospacedDigit().lineLimit(1)
                }
            }
            .fixedSize()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(context.isStale ? "等待更新" : "\(route.rawValue) \(counts[route]) 台")
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Text("Tailscale").font(.headline)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.isStale ? "等待更新" : "\(counts.total) 台设备").foregroundStyle(.secondary)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if !context.isStale { RouteBreakdown(counts: counts).padding(.vertical, 6) }
                }
            } compactLeading: {
                badge
            } compactTrailing: {
                EmptyView()
            } minimal: {
                badge
            }
            .keylineTint(route.tint)
            .widgetURL(settings)
        }
    }
}
