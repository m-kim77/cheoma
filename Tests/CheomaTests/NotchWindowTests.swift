import AppKit
import Combine
import SwiftUI
import XCTest
@testable import Cheoma

/// 노치 창의 크기. 닫혀 있는 동안 창이 펼친 크기로 남아 있으면, 그 자리에 어떤 앱의 창이 있는지 보고 누르는 도구가 Cheoma에 막힌다.
/// 진짜 화면에 그리지 않도록 모든 모니터에서 먼 자리를 화면으로 친다
@MainActor
final class NotchWindowTests: XCTestCase {
    private static let screen = CGRect(x: -9000, y: -9000, width: 1512, height: 982)
    private nonisolated static let notchSize = CGSize(width: 220, height: 38)
    /// 애니메이션이 끝났다고 보는 시간. 짧게 줄여서 빨리 확인한다
    private nonisolated static let shortSettle: TimeInterval = 0.12
    /// 끝나기 전에 무엇을 확인할 때. 맥이 바빠서 조금 늦어도 순서가 뒤집히지 않을 만큼 길게
    private nonisolated static let longSettle: TimeInterval = 0.4
    /// 센서를 여는 데 1초 가까이 걸려서 하나를 같이 쓴다 (재지는 않는다)
    private static let stats = StatsStore(savesHistory: false)
    private static let savedKeys = ["agents.baseSize", "agents.size", AgentsTextScale.defaultsKey, "dashboardTab", "notchTheme"]

    private let alert = NotchAlert(symbol: "bolt.fill", tint: .green, text: "충전 중")
    private let listening = DictationIndicator(stage: .listening, handsFree: true)
    private var savedDefaults: [String: Any] = [:]
    private var openPanels: [OverlayPanel] = []

    override func setUp() async throws {
        _ = NSApplication.shared
        try XCTSkipIf(NSScreen.screens.isEmpty, "WindowServer가 있어야 창 크기를 확인할 수 있다")
        let defaults = UserDefaults.standard
        savedDefaults = Self.savedKeys.reduce(into: [:]) { $0[$1] = defaults.object(forKey: $1) }
        Self.savedKeys.forEach { defaults.removeObject(forKey: $0) }
    }

    override func tearDown() async throws {
        openPanels.forEach { $0.orderOut(nil) }
        openPanels = []
        for key in Self.savedKeys { UserDefaults.standard.set(savedDefaults[key], forKey: key) }
    }

    // MARK: 닫혀 있을 때

    func testClosedWindowIsOnlyAsLargeAsTheNotch() {
        let notch = makeNotch()
        XCTAssertEqual(notch.panel.frame, topCenter(Self.notchSize))
    }

    /// 알림 · 받아쓰기 귀가 나올 때는 바로 귀만큼 커지고, 들어가면 애니메이션이 끝난 뒤 노치만큼 줄어든다
    func testWindowFollowsTheEars() {
        let notch = makeNotch()
        let alertEars = topCenter(CGSize(width: 220 + NotchModel.earWidth * 2, height: 38))
        let dictationEars = topCenter(CGSize(width: 220 + NotchModel.dictationEarWidth * 2, height: 38))

        notch.model.show(alert, duration: 60)
        XCTAssertEqual(notch.panel.frame, alertEars)
        notch.model.dictation = listening
        XCTAssertEqual(notch.panel.frame, dictationEars)
        settle()
        XCTAssertEqual(notch.panel.frame, dictationEars)

        // 받아쓰기가 끝나면 기다리던 알림 귀로 줄어든다
        notch.model.dictation = nil
        XCTAssertEqual(notch.panel.frame, dictationEars)
        settle()
        XCTAssertEqual(notch.panel.frame, alertEars)
        notch.model.dismissAlert()
        settle()
        XCTAssertEqual(notch.panel.frame, topCenter(Self.notchSize))
    }

    /// 마우스가 가까이 와도 펼친 크기로 커지지 않는다. 메뉴바로 지나가기만 할 때가 많다
    func testHoverOnlyAddsTheBump() {
        let notch = makeNotch()
        notch.model.updateMouse(inHotZone: true, inOpenZone: true)
        XCTAssertEqual(notch.model.phase, .hovering)
        XCTAssertEqual(notch.panel.frame, topCenter(CGSize(width: 238, height: 42)))
        notch.model.updateMouse(inHotZone: false, inOpenZone: false)
        settle()
        XCTAssertEqual(notch.panel.frame, topCenter(Self.notchSize))
    }

    /// 모델이 말하는 크기가 아니라 실제로 그려진 곳과 창이 같은지 본다 (두 테마 모두 닫힌 모양은 같다)
    func testClosedWindowMatchesWhatIsDrawn() throws {
        for theme in NotchTheme.allCases {
            let notch = makeNotch(theme: theme, settleDelay: NotchView.settlingDuration, drawsNotch: true)
            settle(0)
            try assertEqual(drawnArea(of: notch), notch.panel.frame, accuracy: 1, "\(theme) 닫힘")
            guard theme == .basic else { continue }
            notch.model.show(alert, duration: 60)
            settle(NotchView.settlingDuration)
            try assertEqual(drawnArea(of: notch), notch.panel.frame, accuracy: 1, "알림")
            notch.model.dictation = listening
            settle(NotchView.settlingDuration)
            try assertEqual(drawnArea(of: notch), notch.panel.frame, accuracy: 1, "받아쓰기")
        }
    }

    /// 화면 자동화 도구처럼 창 목록에서 읽는다
    func testWindowListShowsTheSmallFrame() throws {
        let notch = makeNotch()
        // 띄운 창은 다음 차례에 창 목록에 들어간다
        settle(0)
        XCTAssertEqual(try windowListFrame(of: notch.panel), topCenter(Self.notchSize))
        notch.model.previewOpen(.overview)
        settle()
        XCTAssertTrue(try windowListFrame(of: notch.panel).contains(topCenter(notch.model.openSize)))
        notch.model.previewClose()
        settle()
        XCTAssertEqual(try windowListFrame(of: notch.panel), topCenter(Self.notchSize))
    }

    /// 노치 없는 화면에서 메뉴바가 숨으면(전체화면) 아무것도 그리지 않으므로 창도 자리를 차지하지 않는다
    func testHiddenVirtualNotchTakesNoRoom() throws {
        let notch = makeNotch(notchSize: CGSize(width: 185, height: 24), drawsNotch: true)
        notch.model.hidesVirtualNotch = true
        notch.fitter.refit()
        XCTAssertEqual(notch.panel.frame.size, .zero)

        // 마우스를 올리면 그대로 나타난다
        notch.model.updateMouse(inHotZone: true, inOpenZone: true)
        XCTAssertEqual(notch.panel.frame, topCenter(CGSize(width: 203, height: 28), widenedBy: 1))
        // 0.18초가 지나면 펼쳐지므로 그 전에 본다
        settle(0.08, slack: 0)
        XCTAssertFalse(try drawnArea(of: notch).isEmpty)
        notch.model.updateMouse(inHotZone: false, inOpenZone: false)
        settle()
        XCTAssertEqual(notch.panel.frame.size, .zero)

        notch.model.hidesVirtualNotch = false
        notch.fitter.refit()
        XCTAssertEqual(notch.panel.frame, topCenter(CGSize(width: 185, height: 24), widenedBy: 1))
    }

    // MARK: 펼치고 닫을 때

    /// SwiftUI가 펼쳐진다는 것을 알기 전에 창이 먼저 커져 있어야 한다. 안 그러면 펼쳐지는 모양이 작은 창에 잘린다
    func testWindowGrowsBeforeTheNotchOpens() {
        for theme in NotchTheme.allCases {
            let notch = makeNotch(theme: theme)
            notch.model.tab = .agents
            var frames: [CGRect] = []
            let observation = notch.model.objectWillChange.sink { frames.append(notch.panel.frame) }
            notch.model.previewOpen(.agents)
            observation.cancel()
            XCTAssertTrue(try XCTUnwrap(frames.last).contains(topCenter(notch.model.openSize)), "\(theme)")
        }
    }

    func testWindowShrinksOnlyAfterTheClosingAnimation() {
        let notch = makeNotch(settleDelay: Self.longSettle)
        notch.model.previewOpen(.agents)
        let opened = notch.panel.frame
        XCTAssertTrue(opened.contains(topCenter(notch.model.openSize)))

        notch.model.previewClose()
        XCTAssertEqual(notch.panel.frame, opened)
        settle(Self.longSettle * 0.5, slack: 0)
        XCTAssertEqual(notch.panel.frame, opened)
        settle(Self.longSettle * 0.5)
        XCTAssertEqual(notch.panel.frame, topCenter(Self.notchSize))
    }

    /// 닫자마자 다시 펼치면 앞에 잡아 둔 줄이기가 펼쳐지는 노치를 자르지 않는다
    func testReopeningWhileClosingKeepsTheWindow() {
        let notch = makeNotch()
        notch.model.previewOpen(.agents)
        settle()
        let opened = notch.panel.frame
        notch.model.previewClose()
        settle(Self.shortSettle * 0.5, slack: 0)
        notch.model.previewOpen(.agents)
        for _ in 0..<6 {
            settle(Self.shortSettle * 0.5, slack: 0)
            XCTAssertEqual(notch.panel.frame, opened)
        }
    }

    /// 닫자마자 펼쳤다가 또 닫으면 마지막에 닫은 때부터 기다린다
    func testClosingAgainWaitsForTheLastAnimation() {
        let notch = makeNotch(settleDelay: Self.longSettle)
        notch.model.previewOpen(.agents)
        let opened = notch.panel.frame
        notch.model.previewClose()
        settle(Self.longSettle * 0.3, slack: 0)
        notch.model.previewOpen(.agents)
        settle(Self.longSettle * 0.4, slack: 0)
        notch.model.previewClose()
        // 처음 닫을 때 잡은 줄이기의 시각은 지났고, 마지막 것은 아직이다
        settle(Self.longSettle * 0.5, slack: 0)
        XCTAssertEqual(notch.panel.frame, opened)
        settle(Self.longSettle * 0.5)
        XCTAssertEqual(notch.panel.frame, topCenter(Self.notchSize))
    }

    /// 애니메이션이 시작하기 전에 창 서버도 큰 창을 알고, 커지는 동안의 투명함도 풀려 있어야 한다. 런루프를 돌리지 않고 바로 본다.
    /// 안 그러면 대시보드를 만드느라 바쁜 동안 귀가 사라졌다 나타난다
    func testWindowServerKnowsTheOpenWindowRightAway() throws {
        let notch = makeNotch()
        settle(0)
        notch.model.previewOpen(.overview)
        XCTAssertTrue(try windowListFrame(of: notch.panel).contains(topCenter(notch.model.openSize)))
        XCTAssertEqual(try XCTUnwrap(windowListEntry(of: notch.panel)[kCGWindowAlpha as String] as? Double), 1)
    }

    /// 닫는 시간은 노치 스프링이 멎을 때까지다
    func testClosingAnimationIsOverWhenTheWindowShrinks() throws {
        let notch = makeNotch(settleDelay: NotchView.settlingDuration, drawsNotch: true)
        notch.model.previewOpen(.agents)
        settle(NotchView.settlingDuration)
        notch.model.previewClose()
        // 줄이기 조금 전
        settle(NotchView.settlingDuration - 0.12, slack: 0)
        XCTAssertNotEqual(notch.panel.frame, topCenter(Self.notchSize))
        try assertEqual(drawnArea(of: notch), topCenter(Self.notchSize), accuracy: 1, "줄이기 전에 모양이 다 닫혔다")
    }

    /// 창이 커지고 줄어도 그림판과 모양은 화면 위 가운데에서 움직이지 않는다. 그림판이 창을 따라 커지면 모양이 옆에서 미끄러져 들어온다
    func testShapeStaysPutWhileTheWindowChanges() throws {
        for theme in NotchTheme.allCases {
            let notch = makeNotch(theme: theme, drawsNotch: true)
            let canvas = canvasOnScreen(notch)
            let steps: [() -> Void] = [
                { notch.model.show(self.alert, duration: 60) }, { notch.model.previewOpen(.overview) },
                { notch.model.previewClose() }, { notch.model.dismissAlert() },
            ]
            for step in steps {
                step()
                for _ in 0..<3 {
                    XCTAssertEqual(canvasOnScreen(notch), canvas)
                    // 카메라 높이의 띠에는 검은 모양만 있다. 그 아래에서는 닫는 동안 글자가 모양보다 늦게 사라져서, 재는 순간에 따라 글자의 폭이 나온다
                    XCTAssertEqual(try drawnArea(of: notch, opaque: true, height: Self.notchSize.height).midX, Self.screen.midX, accuracy: 1, "\(theme)")
                    settle(0.05, slack: 0)
                }
            }
        }
    }

    /// 펼쳤다 닫고 창이 줄어든 뒤에는 배치가 이어지지 않는다 (대기 중 CPU)
    func testNoLayoutLoopAtRest() {
        let notch = makeNotch(settleDelay: NotchView.settlingDuration, drawsNotch: true)
        notch.model.previewOpen(.overview)
        settle(NotchView.settlingDuration)
        notch.model.previewClose()
        settle(NotchView.settlingDuration + 0.3)
        XCTAssertEqual(notch.panel.frame, topCenter(Self.notchSize))
        let layouts = HostingLayoutCounter.count
        settle(0.5)
        XCTAssertLessThanOrEqual(HostingLayoutCounter.count - layouts, 1)
    }

    // MARK: 펼친 동안

    /// 커진 창에서 버튼이 제자리에서 눌린다
    func testTabButtonWorksAfterTheWindowGrew() throws {
        let notch = makeNotch(settleDelay: NotchView.settlingDuration, drawsNotch: true)
        notch.model.previewOpen(.agents)
        notch.panel.ignoresMouseEvents = false
        settle(0.6)
        // `--click-test`의 "탭: 개요" 자리 (창 왼쪽 위 기준)
        try click(at: CGPoint(x: 420, y: notch.panel.frame.height - 63), in: notch.panel)
        settle(0.1)
        XCTAssertEqual(notch.model.tab, .overview)
    }

    /// 에이전트 탭 크기를 끌어 키우면 창도 같이 커지고, 끄는 동안 줄어들지 않는다
    func testDraggingTheHandleGrowsTheOpenWindow() throws {
        for theme in NotchTheme.allCases {
            let notch = makeNotch(theme: theme, drawsNotch: true)
            notch.model.previewOpen(.agents)
            notch.panel.ignoresMouseEvents = false
            settle(0.4)
            let start = gripCenter(notch), opened = notch.panel.frame
            try send(.leftMouseDown, at: start, in: notch.panel)
            XCTAssertTrue(notch.model.isResizing, "\(theme)")
            // 끄는 거리는 화면 좌표로 잰다. 창이 커져도 마우스는 화면의 같은 자리에 있다
            let target = notch.panel.convertPoint(toScreen: CGPoint(x: start.x + 150, y: start.y - 180))
            for _ in 0..<3 {
                try send(.leftMouseDragged, at: notch.panel.convertPoint(fromScreen: target), in: notch.panel)
                settle(0.05)
                XCTAssertTrue(notch.panel.frame.contains(topCenter(notch.model.openSize)), "\(theme)")
            }
            XCTAssertEqual(notch.model.agentsSize.width, 1060, accuracy: 1, "\(theme)")
            XCTAssertGreaterThan(notch.panel.frame.width, opened.width, "\(theme)")
            // 마우스가 밖으로 나가도 끄는 동안은 닫히지 않는다
            notch.model.updateMouse(inHotZone: false, inOpenZone: false)
            try send(.leftMouseUp, at: notch.panel.convertPoint(fromScreen: target), in: notch.panel)
            XCTAssertFalse(notch.model.isResizing)
            notch.model.updateMouse(inHotZone: false, inOpenZone: false)
            settle()
            XCTAssertEqual(notch.panel.frame, topCenter(Self.notchSize), "\(theme)")
            notch.model.resetAgentsSize()
        }
    }

    /// 닫힌 채로 탭 크기가 바뀌면(설정 창의 글자 크기 · 기본 크기로) 그림판만 커지고 창은 그대로다
    func testAgentsSizeOnlyChangesTheCanvasWhileClosed() {
        let notch = makeNotch()
        notch.model.resizeAgents(to: CGSize(width: 1200, height: 700))
        settle()
        XCTAssertEqual(notch.panel.frame, topCenter(Self.notchSize))
        XCTAssertTrue(canvasOnScreen(notch).contains(topCenter(notch.model.largestOpenSize)))
        notch.model.previewOpen(.agents)
        XCTAssertTrue(notch.panel.frame.contains(topCenter(CGSize(width: 1200, height: 700))))
    }

    // MARK: 화면

    /// 창은 정수 자리에만 놓인다. 바깥쪽으로 넓히되 가운데는 화면 가운데 그대로여야 모양이 반 포인트 밀리지 않는다
    func testFramesFallOnWholePointsAroundTheCentre() {
        for (screen, size) in [(CGRect(x: 0, y: 0, width: 1512, height: 982), CGSize(width: 185, height: 32)),
                               (CGRect(x: 0, y: 0, width: 1147, height: 745), CGSize(width: 184, height: 32)),
                               (CGRect(x: -1147, y: 300, width: 1147, height: 745), CGSize(width: 185.5, height: 24.5))] {
            let frame = NotchPanelFitter.topCenter(size, in: screen)
            XCTAssertEqual(frame, frame.integral)
            XCTAssertEqual(frame.midX, screen.midX)
            XCTAssertEqual(frame.maxY, screen.maxY)
            XCTAssertGreaterThanOrEqual(frame.width, size.width)
            XCTAssertLessThan(frame.width, size.width + 2)
            XCTAssertGreaterThanOrEqual(frame.height, size.height)
            XCTAssertLessThan(frame.height, size.height + 1)
        }
    }

    /// 화면이 바뀌면(덮개를 닫아 외장 모니터로) 움직이는 중이어도 새 화면으로 옮긴다
    func testMovesToAnotherScreen() {
        let notch = makeNotch()
        let other = CGRect(x: -12000, y: -12000, width: 1920, height: 1080)
        notch.model.show(alert, duration: 60)
        notch.model.notchSize = CGSize(width: 186, height: 24)
        notch.fitter.place(on: other)
        XCTAssertEqual(notch.panel.frame.midX, other.midX)
        XCTAssertEqual(notch.panel.frame.maxY, other.maxY)
        settle()
        XCTAssertEqual(notch.panel.frame, NotchPanelFitter.topCenter(notch.model.shapeSize, in: other))
        XCTAssertEqual(notch.model.shapeSize, CGSize(width: 386, height: 24))
    }

    /// 펼치려고 커지는 순간만 투명해지고 원래 투명도로 돌아온다 (`--bench`는 창을 1%로 띄운다).
    /// 펼친 채로 크기를 끌 때까지 투명해지면 대시보드가 깜빡인다
    func testWindowIsTransparentOnlyWhileGrowingToOpen() {
        let notch = makeNotch()
        notch.panel.alphaValue = 0.5
        var alphas: [CGFloat] = []
        let observation = notch.panel.observe(\.alphaValue) { panel, _ in alphas.append(panel.alphaValue) }
        defer { observation.invalidate() }
        notch.model.show(alert, duration: 60)
        XCTAssertEqual(alphas, [])
        notch.model.previewOpen(.agents)
        XCTAssertEqual(alphas, [0, 0.5])
        let opened = notch.panel.frame
        notch.model.resizeAgents(to: CGSize(width: 1200, height: 700))
        settle()
        XCTAssertGreaterThan(notch.panel.frame.width, opened.width)
        notch.model.previewClose()
        settle()
        XCTAssertEqual(alphas, [0, 0.5])
    }

    // MARK: 도구

    private struct Notch {
        let model: NotchModel
        let panel: OverlayPanel
        let canvas: NSView
        let fitter: NotchPanelFitter
    }

    private func makeNotch(notchSize: CGSize = NotchWindowTests.notchSize, theme: NotchTheme = .basic,
                           settleDelay: TimeInterval = NotchWindowTests.shortSettle, drawsNotch: Bool = false) -> Notch {
        let model = NotchModel()
        model.theme = theme
        model.notchSize = notchSize
        let canvas: NSView
        if drawsNotch {
            let hosting = FirstMouseHostingView(rootView: NotchView(model: model, stats: Self.stats, fans: FanController(), agents: .preview()))
            hosting.sizingOptions = []
            canvas = hosting
        } else {
            canvas = NSView()
        }
        let panel = OverlayPanel(size: .zero)
        // macOS 26은 창을 띄울 때 98%에서 키운다. 그동안은 창 목록의 크기도 작게 나온다
        panel.animationBehavior = .none
        let fitter = NotchPanelFitter(model: model, panel: panel, canvas: canvas, settleDelay: settleDelay)
        fitter.place(on: Self.screen)
        panel.orderFrontRegardless()
        openPanels.append(panel)
        return Notch(model: model, panel: panel, canvas: canvas, fitter: fitter)
    }

    /// `delay`가 지나고 그때 잡혀 있던 일까지 끝날 때까지 앱과 같은 방식으로 기다린다
    private func settle(_ delay: TimeInterval = NotchWindowTests.shortSettle, slack: TimeInterval = 0.06) {
        AppEventLoop.run(for: delay + slack)
    }

    private func topCenter(_ size: CGSize, widenedBy extra: CGFloat = 0) -> CGRect {
        let width = size.width + extra
        return CGRect(x: Self.screen.midX - width / 2, y: Self.screen.maxY - size.height, width: width, height: size.height)
    }

    private func canvasOnScreen(_ notch: Notch) -> CGRect {
        notch.panel.convertToScreen(notch.canvas.convert(notch.canvas.bounds, to: nil))
    }

    /// 그림판 전체(창 밖으로 나간 곳까지)에서 조금이라도 그려진 곳의 화면 자리.
    /// `opaque`면 진하게 칠한 곳만 (그림자, 한 픽셀보다 얇은 처마 끝은 빼고). `height`를 주면 맨 위에서 그만큼만
    private func drawnArea(of notch: Notch, opaque: Bool = false, height limit: CGFloat = .infinity) throws -> CGRect {
        let threshold: UInt8 = opaque ? 128 : 0
        let bounds = notch.canvas.bounds
        let rep = try XCTUnwrap(notch.canvas.bitmapImageRepForCachingDisplay(in: bounds))
        notch.canvas.cacheDisplay(in: bounds, to: rep)
        // 1pt에 1픽셀인 투명도만 뽑아서 잰다
        let width = Int(bounds.width), height = Int(bounds.height)
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue))
        context.draw(try XCTUnwrap(rep.cgImage), in: CGRect(x: 0, y: 0, width: width, height: height))
        let alpha = UnsafeBufferPointer(start: try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self), count: width * height)
        var left = width, right = 0, top = height, bottom = 0
        for y in 0..<Int(min(CGFloat(height), limit)) {
            let row = alpha[(y * width)..<((y + 1) * width)]
            guard let first = row.firstIndex(where: { $0 > threshold }), let last = row.lastIndex(where: { $0 > threshold }) else { continue }
            left = min(left, first - row.startIndex)
            right = max(right, last - row.startIndex + 1)
            top = min(top, y)
            bottom = y + 1
        }
        guard left < right else { return .zero }
        let canvas = canvasOnScreen(notch)
        return CGRect(x: canvas.minX + CGFloat(left), y: canvas.maxY - CGFloat(bottom), width: CGFloat(right - left), height: CGFloat(bottom - top))
    }

    /// 창 서버가 보는 자리. 창 목록은 주 화면 왼쪽 위가 원점이고 아래로 갈수록 y가 커진다
    private func windowListFrame(of panel: NSWindow) throws -> CGRect {
        let bounds = try XCTUnwrap(windowListEntry(of: panel)[kCGWindowBounds as String] as? NSDictionary)
        let rect = try XCTUnwrap(CGRect(dictionaryRepresentation: bounds))
        let primaryTop = try XCTUnwrap(NSScreen.screens.first).frame.maxY
        return CGRect(x: rect.minX, y: primaryTop - rect.maxY, width: rect.width, height: rect.height)
    }

    private func windowListEntry(of panel: NSWindow) throws -> [String: Any] {
        let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(panel.windowNumber)) as? [[String: Any]]
        return try XCTUnwrap(list?.first)
    }

    private func assertEqual(_ drawn: CGRect, _ frame: CGRect, accuracy: CGFloat, _ message: String) {
        for (a, b) in [(drawn.minX, frame.minX), (drawn.maxX, frame.maxX), (drawn.minY, frame.minY), (drawn.maxY, frame.maxY)] {
            XCTAssertEqual(a, b, accuracy: accuracy, "\(message): 그린 곳 \(drawn), 창 \(frame)")
        }
    }

    /// 에이전트 탭의 크기 조절 손잡이 가운데 (창 좌표)
    private func gripCenter(_ notch: Notch) -> CGPoint {
        let size = notch.model.dashboardSize
        let top = notch.model.theme == .basic ? 0 : Gwanghwamun.contentTop(content: size)
        return CGPoint(x: notch.panel.frame.width / 2 + size.width / 2 - NotchShape.openEave - 12 - 44,
                       y: notch.panel.frame.height - top - size.height + 4 + 14)
    }

    private func click(at point: CGPoint, in panel: NSPanel) throws {
        try send(.leftMouseDown, at: point, in: panel)
        try send(.leftMouseUp, at: point, in: panel)
    }

    private func send(_ type: NSEvent.EventType, at point: CGPoint, in panel: NSPanel) throws {
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                                     timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                                     context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
        panel.sendEvent(event)
    }
}
