import SwiftUI

@main
struct RoutesTests {
    static func main() throws {
        let idle = RouteCounts()
        let direct = RouteCounts(direct: 1)
        let relay = RouteCounts(relay: 1)
        let derp = RouteCounts(derp: 1)
        let mixed = RouteCounts(direct: 2, relay: 1, derp: 3)
        let samples = [idle, direct, relay, derp, mixed]

        precondition(samples.map(\.priority) == [.idle, .direct, .relay, .derp, .derp])
        precondition(RouteCounts(direct: 2, relay: 1).priority == .relay)
        precondition(idle.badgeCount == nil && direct.badgeCount == nil && derp.badgeCount == nil)
        precondition(RouteCounts(direct: 2, derp: 1).badgeCount == 1)
        precondition(mixed.badgeCount == 3)
        precondition(mixed.total == 6 && mixed[.derp] == 3)
        precondition(samples.filter(ActivityRule.off.matches).isEmpty)
        precondition(samples.filter(ActivityRule.derp.matches) == [derp, mixed])
        precondition(samples.filter(ActivityRule.relayed.matches) == [relay, derp, mixed])
        precondition(samples.filter(ActivityRule.all.matches) == [direct, relay, derp, mixed])
        let fields = try JSONSerialization.jsonObject(with: JSONEncoder().encode(mixed)) as? [String: Int]
        precondition(fields == ["direct": 2, "relay": 1, "derp": 3])

        var gate = ActivityTrigger()
        func sample(_ counts: RouteCounts, _ time: Double, rule: ActivityRule = .derp,
                    explicit: Bool = false) -> ActivityTrigger.Action {
            gate.evaluate(counts, rule: rule, now: time, explicit: explicit)
        }
        precondition(sample(derp, 0) == .wait)
        precondition(sample(direct, 3) == .stop)
        precondition(sample(derp, 4) == .wait)
        precondition(sample(mixed, 8.9) == .wait)
        precondition(sample(mixed, 9) == .show)
        precondition(sample(derp, 12) == .show)
        gate.dismiss()
        precondition(sample(derp, 100) == .wait)
        precondition(sample(relay, 102) == .stop)
        precondition(sample(derp, 104) == .wait)
        precondition(sample(derp, 110) == .show)
        precondition(sample(mixed, 111, rule: .off) == .stop)
        precondition(sample(direct, 112, rule: .all, explicit: true) == .show)
        gate.dismiss()
        precondition(sample(direct, 115, rule: .all, explicit: true) == .show)
        precondition(sample(idle, 116, rule: .all) == .stop)

        let rect = CGRect(x: 0, y: 0, width: 18, height: 18)
        let offline = RouteGlyph(route: .idle).path(in: rect)
        let udp = RouteGlyph(route: .relay).path(in: rect)
        for center in [CGPoint(x: 3.5, y: 13.5), CGPoint(x: 14.5, y: 13.5)] {
            precondition(!offline.contains(center) && udp.contains(center))
        }
        precondition(!udp.contains(CGPoint(x: 9, y: 4.5)))
        print("通过：路径优先级、显示规则、延时与结束、手动关闭、共享数据、节点图形")
    }
}
