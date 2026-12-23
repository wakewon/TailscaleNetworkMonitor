import AppKit
import SwiftUI

@MainActor
protocol ActivityManaging: AnyObject {
    func sync(_ counts: RouteCounts, rule: ActivityRule, explicit: Bool)
    func finish() async
}

enum ActivityStatus: Equatable {
    case unavailable, waiting, confirming, visible, dismissed, denied, failed

    var label: String {
        switch self {
        case .unavailable: "此版本无法使用实时活动"
        case .waiting: "等待符合条件的连接"
        case .confirming: "正在确认连接路径…"
        case .visible: "正在显示"
        case .dismissed: "本次已结束"
        case .denied: "系统已关闭实时活动"
        case .failed: "未能启动实时活动"
        }
    }

    var canRetry: Bool { self == .failed || self == .dismissed || self == .denied }
}

@MainActor @objc(RouteController)
public final class RouteController: NSObject, ObservableObject {
    private var window: NSWindow?
    private var activity: ActivityManaging?
    @Published private(set) var counts = RouteCounts()
    @Published private(set) var message: String? = "正在读取 Tailscale 状态…"
    @Published private(set) var status = ActivityStatus.unavailable

    @objc public var visibilityChanged: (() -> Void)?
    @objc @Published public var showIdle = !UserDefaults.standard.bool(forKey: "HideWhenIdle") {
        didSet {
            UserDefaults.standard.set(!showIdle, forKey: "HideWhenIdle")
            visibilityChanged?()
        }
    }

    @Published var rule = ActivityRule(rawValue: UserDefaults.standard.string(forKey: "ActivityRule") ?? "") ?? .derp {
        didSet {
            guard rule != oldValue else { return }
            UserDefaults.standard.set(rule.rawValue, forKey: "ActivityRule")
            applyRule()
        }
    }

    @objc public override init() {
        super.init()
        #if LIVE_ACTIVITIES
        if #available(macOS 27.3, *) {
            status = .waiting
            activity = NativeActivity { [weak self] value in
                if self?.status != value { self?.status = value }
            }
        }
        #endif
    }

    @objc(updateDirect:relay:derp:message:)
    public func update(direct: Int, relay: Int, derp: Int, message: String?) {
        let next = RouteCounts(direct: direct, relay: relay, derp: derp)
        if counts != next { counts = next }
        if self.message != message { self.message = message }
        activity?.sync(next, rule: rule, explicit: false)
    }

    func applyRule() {
        activity?.sync(counts, rule: rule, explicit: true)
    }

    @objc(finish:)
    public func finish(_ done: @escaping () -> Void) {
        Task {
            await activity?.finish()
            done()
        }
    }

    @objc(drawGlyph:x:)
    public static func drawGlyph(_ index: Int, x: CGFloat) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let route: Route = Route.paths.indices.contains(index) ? Route.paths[index] : .idle
        context.saveGState()
        context.translateBy(x: x, y: 18)
        context.scaleBy(x: 1, y: -1)
        context.setFillColor(NSColor.black.cgColor)
        context.addPath(RouteGlyph(route: route).path(in: CGRect(x: 0, y: 0, width: 18, height: 18)).cgPath)
        context.fillPath()
        context.restoreGState()
    }

    @objc public func showSettings() {
        if window == nil {
            let panel = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: self)))
            panel.title = "Tailscale 路径监控"
            panel.styleMask = [.titled, .closable, .miniaturizable]
            panel.isReleasedWhenClosed = false
            panel.center()
            window = panel
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

private struct SettingsView: View {
    @ObservedObject var model: RouteController

    private var explanation: String {
        if model.status == .unavailable {
            #if LIVE_ACTIVITIES
            return "实时活动需要 macOS 27.3 或更高版本。"
            #else
            return "当前构建未包含实时活动，需要使用 macOS 27.3 或更高版本的 SDK 编译。"
            #endif
        }
        switch model.rule {
        case .off: return "仅在菜单栏查看连接路径。"
        case .derp: return "有设备经 DERP 中继时显示。没有 DERP 连接时自动收起。"
        case .relayed: return "有设备经 UDP 或 DERP 中继时显示。没有中继连接时自动结束。"
        case .all: return "有活跃连接时显示。优先显示 DERP，其次是 UDP 中继。"
        }
    }

    var body: some View {
        Form {
            Section {
                RouteBreakdown(counts: model.counts).padding(.vertical, 5)
            } header: {
                HStack {
                    Text("当前路径")
                    Spacer()
                    Text(model.message ?? "\(model.counts.total) 台活跃设备")
                        .foregroundStyle(.secondary).fontWeight(.regular)
                }
            }
            Section("菜单栏") {
                Toggle(isOn: $model.showIdle) {
                    HStack(spacing: 8) {
                        RouteGlyph(route: .idle).frame(width: 18, height: 18)
                        Text("无活跃连接时也显示图标")
                    }
                }
                .toggleStyle(.switch)
            }
            Section {
                Picker("显示条件", selection: $model.rule) {
                    ForEach(ActivityRule.allCases, id: \.self) { rule in
                        Text(rule.rawValue).tag(rule)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: .infinity)
                .disabled(model.status == .unavailable)
                if model.status.canRetry && model.rule != .off {
                    HStack {
                        Text(model.status == .dismissed ? "再次显示本次连接" : "可在系统设置中检查实时活动权限")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("重试") { model.applyRule() }
                    }
                }
            } header: {
                HStack {
                    Text("实时活动")
                    Spacer()
                    if model.rule != .off && model.status != .unavailable {
                        Text(model.status.label).foregroundStyle(.secondary).fontWeight(.regular)
                    }
                }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(explanation)
                    if model.rule != .off && model.status != .unavailable {
                        Text("路径稳定约 5 秒后短暂提示。多台时，数字表示该路径的设备数。")
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 415)
    }
}
