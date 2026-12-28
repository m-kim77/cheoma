import AppKit
import SwiftUI
import XCTest
@testable import Cheoma

/// SwiftUI가 노치 창을 다시 배치하는 횟수. 화면이 새로 그려지는 것보다 자주 배치하면 그만큼 CPU를 버린다.
/// 앱처럼 `NSApp.run()`으로 기다린다 (AppEventLoop). 런루프만 돌리면 앱에 없는 배치가 초당 수만 번 생긴다
@MainActor
final class NotchLayoutTests: XCTestCase {
    /// 모든 모니터에서 먼 자리를 화면으로 친다
    private static let screen = CGRect(x: -9000, y: -9000, width: 1512, height: 982)
    /// SwiftUI는 스프링이 멎은 뒤에도 0.3초쯤 더 배치한다
    private static let settled: TimeInterval = NotchView.settlingDuration + 0.6
    /// 센서를 여는 데 1초 가까이 걸려서 하나를 같이 쓴다 (재지는 않는다)
    private static let stats = StatsStore(savesHistory: false)
    private static let savedKeys = ["agents.baseSize", "agents.size", AgentsTextScale.defaultsKey, "dashboardTab", "notchTheme"]

    private var savedDefaults: [String: Any] = [:]
    private var notches: [Notch] = []

    override func setUp() async throws {
        _ = NSApplication.shared
        try XCTSkipIf(NSScreen.screens.isEmpty || CGDisplayIsAsleep(CGMainDisplayID()) != 0, "켜진 화면이 있어야 창을 그린다")
        let defaults = UserDefaults.standard
        savedDefaults = Self.savedKeys.reduce(into: [:]) { $0[$1] = defaults.object(forKey: $1) }
        Self.savedKeys.forEach { defaults.removeObject(forKey: $0) }
    }

    override func tearDown() async throws {
        notches.forEach { $0.panel.orderOut(nil) }
        notches = []
        for key in Self.savedKeys { UserDefaults.standard.set(savedDefaults[key], forKey: key) }
    }

    /// 화면이 새로 그려지는 횟수. 예전 방식(SDK 26 전으로 링크한 앱)은 붙어 있는 모든 모니터의 주사율에 맞춰 깨어난다
    private var refreshesPerSecond: Double {
        Double(NSScreen.screens.map(\.maximumFramesPerSecond).reduce(0, +))
    }

    // MARK: 움직일 때

    func testOpeningAndClosingLaysOutOncePerRefresh() {
        for theme in NotchTheme.allCases {
            let notch = makeNotch(theme: theme)
            for tab in [DashboardTab.overview, .agents] {
                let opening = layoutsPerSecond(for: 0.6) { notch.model.previewOpen(tab) }
                XCTAssertGreaterThan(opening, 10, "\(theme) \(tab): 펼치는 애니메이션이 돌지 않았다")
                XCTAssertLessThan(opening, refreshesPerSecond * 1.5, "\(theme) \(tab) 펼치기")
                let closing = layoutsPerSecond(for: 0.6) { notch.model.previewClose() }
                XCTAssertGreaterThan(closing, 10, "\(theme) \(tab): 닫는 애니메이션이 돌지 않았다")
                XCTAssertLessThan(closing, refreshesPerSecond * 1.5, "\(theme) \(tab) 닫기")
            }
        }
    }

    func testPassingMouseLaysOutOncePerRefresh() {
        let notch = makeNotch()
        let hovering = layoutsPerSecond(for: 0.1) { notch.model.updateMouse(inHotZone: true, inOpenZone: true) }
        // 0.18초가 지나면 펼쳐지므로 그 전에 떠난다
        let leaving = layoutsPerSecond(for: 0.6) { notch.model.updateMouse(inHotZone: false, inOpenZone: false) }
        XCTAssertEqual(notch.model.phase, .closed)
        XCTAssertGreaterThan(hovering, 10, "마우스에 맞춰 커지는 애니메이션이 돌지 않았다")
        XCTAssertGreaterThan(leaving, 10, "돌아가는 애니메이션이 돌지 않았다")
        XCTAssertLessThan(hovering, refreshesPerSecond * 1.5)
        XCTAssertLessThan(leaving, refreshesPerSecond * 1.5)
    }

    // MARK: 가만히 있을 때

    /// 일하는 세션이 있어도 가만히 있는 탭은 다시 배치하지 않는다 (점이 깜빡이는 동안 초당 120번 배치해서 CPU를 4~16% 썼다)
    func testWorkingSessionDoesNotLayOutTheDashboard() {
        let notch = makeNotch()
        XCTAssertTrue(notch.agents.sessions.contains { $0.state == .working })
        notch.model.previewOpen(.agents)
        AppEventLoop.run(for: Self.settled)
        XCTAssertNotNil(notch.hosting.firstAnimatingDescendant, "작업 중 점이 없다")
        XCTAssertLessThan(layoutsPerSecond(for: 1) {}, 5)
    }

    // MARK: 도구

    private struct Notch {
        let model: NotchModel
        let agents: AgentStore
        let panel: OverlayPanel
        let hosting: NSView
        let fitter: NotchPanelFitter
    }

    /// 앱과 같은 노치 창 (닫힌 채로)
    private func makeNotch(theme: NotchTheme = .basic) -> Notch {
        let model = NotchModel()
        model.theme = theme
        model.notchSize = CGSize(width: 220, height: 38)
        let agents = AgentStore.preview()
        let hosting = FirstMouseHostingView(rootView: NotchView(model: model, stats: Self.stats, fans: FanController(), agents: agents))
        hosting.sizingOptions = []
        let panel = OverlayPanel(size: .zero)
        panel.animationBehavior = .none
        let fitter = NotchPanelFitter(model: model, panel: panel, canvas: hosting)
        fitter.place(on: Self.screen)
        panel.orderFrontRegardless()
        let notch = Notch(model: model, agents: agents, panel: panel, hosting: hosting, fitter: fitter)
        notches.append(notch)
        AppEventLoop.run(for: 0.3)
        return notch
    }

    private func layoutsPerSecond(for seconds: TimeInterval, during change: () -> Void) -> Double {
        let count = HostingLayoutCounter.count, start = Date()
        change()
        AppEventLoop.run(for: seconds)
        return Double(HostingLayoutCounter.count - count) / Date().timeIntervalSince(start)
    }
}
