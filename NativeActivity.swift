#if LIVE_ACTIVITIES
import ActivityKit
import SwiftUI

@available(macOS 27.3, *)
@MainActor
final class NativeActivity: ActivityManaging {
    private typealias Session = Activity<RouteAttributes>
    private let status: (ActivityStatus) -> Void
    private var trigger = ActivityTrigger()
    private var current: Session?
    private var latest = RouteCounts()
    private var presentation: Task<Void, Never>?
    private var notice: NSPanel?
    private var ending: Task<Void, Never>?

    init(status: @escaping (ActivityStatus) -> Void) {
        self.status = status
        // 重启后接管仍在显示的活动，避免重复创建。
        let existing = Session.activities
        current = existing.first
        for extra in existing.dropFirst() {
            Task { await extra.end(nil, dismissalPolicy: .immediate) }
        }
    }

    func sync(_ counts: RouteCounts, rule: ActivityRule, explicit: Bool) {
        latest = counts
        if let current, current.activityState == .dismissed || current.activityState == .ended {
            self.current = nil
            trigger.dismiss()
            status(.dismissed)
        }
        let action = trigger.evaluate(counts, rule: rule, now: ProcessInfo.processInfo.systemUptime,
                                      explicit: explicit || current != nil)
        if action == .stop {
            stop()
            status(.waiting)
            return
        }
        if let current {
            let old = current.content
            if old.state != counts || (old.staleDate?.timeIntervalSinceNow ?? 0) < 45 {
                let content = makeContent()
                Task { await current.update(content) }
            }
            status(.visible)
            return
        }
        if action == .wait {
            if !trigger.suppressed { status(.confirming) }
            return
        }
        guard presentation == nil else { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            trigger.dismiss()
            status(.denied)
            return
        }
        status(.confirming)
        // 从菜单栏后台自动启动时，先向用户展示路径变化。提示不会切换前台应用。
        if NSApp.keyWindow == nil {
            notice = Self.showNotice(counts)
        }
        presentation = Task {
            if notice != nil { try? await Task.sleep(for: .milliseconds(500)) }
            guard !Task.isCancelled else { return }
            do {
                current = try Session.request(attributes: RouteAttributes(), content: makeContent())
                status(.visible)
            } catch {
                NSLog("启动实时活动失败 %@", error.localizedDescription)
                trigger.dismiss()
                status(.failed)
            }
            if notice != nil { try? await Task.sleep(for: .seconds(2)) }
            guard !Task.isCancelled else { return }
            clearPresentation()
        }
    }

    private func makeContent() -> ActivityContent<RouteCounts> {
        ActivityContent(state: latest, staleDate: Date().addingTimeInterval(90))
    }

    private func clearPresentation() {
        presentation = nil
        notice?.orderOut(nil)
        notice = nil
    }

    private func stop() {
        presentation?.cancel()
        clearPresentation()
        if let current {
            self.current = nil
            ending = Task { await current.end(nil, dismissalPolicy: .immediate) }
        }
    }

    func finish() async {
        stop()
        await ending?.value
    }

    private static func showNotice(_ counts: RouteCounts) -> NSPanel? {
        guard let frame = NSScreen.main?.visibleFrame else { return nil }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 250, height: 64),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        let route = counts.priority
        panel.contentView = NSHostingView(rootView:
            HStack(spacing: 14) {
                RouteGlyph(route: route).fill(route.tint).frame(width: 26, height: 26)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Tailscale").font(.caption).foregroundStyle(.secondary)
                    Text("\(route.rawValue) · \(counts[route]) 台设备").font(.headline)
                }
                Spacer()
            }
            .padding(.horizontal, 18)
            .frame(width: 250, height: 64)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 17))
        )
        panel.setFrameTopLeftPoint(NSPoint(x: frame.maxX - 266, y: frame.maxY - 12))
        panel.orderFrontRegardless()
        return panel
    }
}
#endif
