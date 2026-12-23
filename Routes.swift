import SwiftUI
#if LIVE_ACTIVITIES
import ActivityKit
#endif

// 共享给 WidgetKit 的数据只有三项计数，不含设备名称、IP 或凭证。
struct RouteCounts: Codable, Hashable, Sendable {
    var direct = 0
    var relay = 0
    var derp = 0

    var total: Int { direct + relay + derp }
    var priority: Route { derp > 0 ? .derp : relay > 0 ? .relay : direct > 0 ? .direct : .idle }

    var badgeCount: Int? { total > 1 ? self[priority] : nil }

    subscript(route: Route) -> Int {
        switch route {
        case .direct: direct
        case .relay: relay
        case .derp: derp
        case .idle: 0
        }
    }
}

enum ActivityRule: String, CaseIterable {
    case off = "关闭"
    case derp = "仅 DERP"
    case relayed = "任意中继"
    case all = "所有连接"

    func matches(_ counts: RouteCounts) -> Bool {
        switch self {
        case .off: false
        case .derp: counts.derp > 0
        case .relayed: counts.derp + counts.relay > 0
        case .all: counts.total > 0
        }
    }
}

// 只在连续的有效采样中计时。用户关闭活动后，等本轮条件解除再允许重开。
struct ActivityTrigger {
    enum Action: Equatable { case wait, show, stop }

    private var since: TimeInterval?
    private(set) var suppressed = false

    mutating func dismiss() { suppressed = true }

    mutating func evaluate(_ counts: RouteCounts, rule: ActivityRule, now: TimeInterval,
                           explicit: Bool = false) -> Action {
        guard rule.matches(counts) else {
            self = ActivityTrigger()
            return .stop
        }
        if explicit {
            suppressed = false
            since = now - 5
        }
        if since == nil { since = now }
        guard !suppressed, let since, now - since >= 5 else { return .wait }
        return .show
    }
}

enum Route: String {
    case direct = "直连"
    case relay = "UDP 中继"
    case derp = "DERP 中继"
    case idle = "暂无活跃连接"

    static let paths: [Route] = [.direct, .relay, .derp]

    var tint: Color {
        switch self {
        case .direct: .green
        case .relay: .blue
        case .derp: .orange
        case .idle: .secondary
        }
    }
}

// 菜单栏、设置和实时活动都使用同一套 18 pt 矢量轮廓。y 轴向下。
struct RouteGlyph: Shape {
    let route: Route

    func path(in rect: CGRect) -> Path {
        var shape = Path()
        func node(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, hollow: Bool = false) {
            let r = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
            if hollow {
                shape.addPath(Path(ellipseIn: r.insetBy(dx: 0.9, dy: 0.9)).strokedPath(.init(lineWidth: 1.8)))
            } else {
                shape.addEllipse(in: r)
            }
        }
        switch route {
        case .idle:
            node(9, 4.5, 3.5, hollow: true)
            node(3.5, 13.5, 3, hollow: true)
            node(14.5, 13.5, 3, hollow: true)
        case .direct:
            node(3.5, 9, 3.5)
            node(14.5, 9, 3.5)
            shape.addRect(CGRect(x: 3, y: 8, width: 12, height: 2))
        case .relay:
            node(9, 4.5, 3.5, hollow: true)
            node(3.5, 13.5, 3)
            node(14.5, 13.5, 3)
            var edges = Path()
            edges.move(to: CGPoint(x: 3.5, y: 13.5))
            edges.addLine(to: CGPoint(x: 7.5, y: 7))
            edges.move(to: CGPoint(x: 10.5, y: 7))
            edges.addLine(to: CGPoint(x: 14.5, y: 13.5))
            shape = shape.union(edges.strokedPath(.init(lineWidth: 2)))
        case .derp:
            node(4, 11, 4)
            node(9, 8, 5)
            node(14, 11, 4)
            shape.addRect(CGRect(x: 4, y: 10, width: 10, height: 5))
        }
        let scale = min(rect.width, rect.height) / 18
        return shape.applying(CGAffineTransform(translationX: rect.midX - 9 * scale,
                                               y: rect.midY - 9 * scale).scaledBy(x: scale, y: scale))
    }
}

struct RouteBreakdown: View {
    let counts: RouteCounts

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Route.paths, id: \.self) { path in
                VStack(spacing: 6) {
                    HStack(spacing: 7) {
                        RouteGlyph(route: path).fill(path.tint).frame(width: 19, height: 19)
                        Text("\(counts[path])").font(.title3.weight(.semibold)).monospacedDigit()
                    }
                    Text(path.rawValue).font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(path.rawValue) \(counts[path]) 台")
            }
        }
    }
}

#if LIVE_ACTIVITIES
@available(macOS 27.3, *)
struct RouteAttributes: ActivityAttributes {
    typealias ContentState = RouteCounts
}
#endif
