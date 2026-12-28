import AppKit
import SwiftUI
import XCTest
@testable import Cheoma

extension NSView {
    /// 레이어 애니메이션이 도는 첫 하위 뷰 (노치에서는 작업 중인 세션의 점)
    var firstAnimatingDescendant: NSView? {
        if layer?.animationKeys()?.isEmpty == false { return self }
        return subviews.lazy.compactMap(\.firstAnimatingDescendant).first
    }
}

/// 작업 중인 세션의 점: 기호를 그대로 그리고 흐려지는 것만 Core Animation이 맡는다.
/// 모양과 움직임이 기호 효과 `.pulse`와 같은지, 움직이는 동안 SwiftUI가 다시 배치하지 않는지 본다
@MainActor
final class AgentWorkingDotTests: XCTestCase {
    private var panels: [NSPanel] = []

    override func setUp() async throws {
        _ = NSApplication.shared
        try XCTSkipIf(NSScreen.screens.isEmpty || CGDisplayIsAsleep(CGMainDisplayID()) != 0, "켜진 화면이 있어야 창을 그린다")
    }

    override func tearDown() async throws {
        panels.forEach { $0.orderOut(nil) }
        panels = []
    }

    // MARK: 모양

    /// 글자 크기마다 기호와 한 픽셀도 다르지 않다
    func testLooksLikeTheSymbol() throws {
        for scale in AgentsTextScale.allCases.map({ CGFloat($0.rawValue) }) {
            let symbol = Image(systemName: "circle.fill").font(.system(size: 5 * scale)).foregroundStyle(.blue)
            let expected = try pixels(of: Sample(dot: symbol, scale: scale))
            let drawn = try pixels(of: Sample(dot: AgentWorkingDot(color: .blue), scale: scale))
            XCTAssertEqual(drawn, expected, "배율 \(scale)")
            // 점이 빠졌거나 자리만 잡고 있어도 알아채는지
            let empty = try pixels(of: Sample(dot: symbol.hidden(), scale: scale))
            XCTAssertNotEqual(empty, expected, "배율 \(scale)")
        }
    }

    /// 기호 효과를 창 서버의 그림에서 재면 1초 동안 30%까지 흐려졌다가 1초 동안 돌아오는 코사인 곡선이다
    func testFadesLikeThePulseEffect() throws {
        let hosting = show(Sample(dot: AgentWorkingDot(color: .blue), scale: 1))
        AppEventLoop.run(for: 0.2)
        let layer = try XCTUnwrap(hosting.firstAnimatingDescendant?.layer)
        let fade = try XCTUnwrap(layer.animationKeys()?.first.flatMap(layer.animation(forKey:)))
        XCTAssertLessThanOrEqual(fade.preferredFrameRateRange.maximum, 30, "창 서버가 이 점 때문에 화면을 더 자주 그린다")
        let layouts = HostingLayoutCounter.count
        for _ in 0..<20 {
            AppEventLoop.run(for: 0.1)
            let time = layer.convertTime(CACurrentMediaTime(), from: nil) - fade.beginTime
            let opacity = try XCTUnwrap(layer.presentation()).opacity
            XCTAssertEqual(Double(opacity), 0.65 + 0.35 * cos(.pi * time), accuracy: 0.03, "\(time)초")
        }
        XCTAssertEqual(HostingLayoutCounter.count, layouts, "흐려지는 동안 다시 배치했다")
    }

    // MARK: 노치 안에서

    /// 답을 보내고 나면 키보드를 돌려주려고 창을 내렸다 올린다 (OverlayPanel.giveUpKeyFocus). 그 뒤에도 멈추지 않는다
    func testKeepsFadingAfterTheWindowIsReordered() throws {
        let hosting = show(Sample(dot: AgentWorkingDot(color: .blue), scale: 1))
        AppEventLoop.run(for: 0.2)
        let panel = try XCTUnwrap(hosting.window)
        panel.orderOut(nil)
        AppEventLoop.run(for: 0.1)
        panel.orderFrontRegardless()
        AppEventLoop.run(for: 0.1)
        try assertFading(hosting)
    }

    /// 세션은 최근에 움직인 차례로 자리를 바꾼다. 줄이 옮겨 가도, 목록이 길어져 스크롤로 바뀌어도 멈추지 않는다
    func testKeepsFadingAfterTheRowMoves() throws {
        let sessions = AgentStore.preview().sessions
        let list = ListModel(sessions: sessions)
        let hosting = show(MovableList(model: list).frame(width: AgentsTab.listWidth, height: 160))
        AppEventLoop.run(for: 0.2)
        let place = try dotPlace(in: hosting)
        list.sessions = sessions.reversed()
        AppEventLoop.run(for: 0.2)
        XCTAssertNotEqual(try dotPlace(in: hosting), place)
        try assertFading(hosting)

        list.sessions = (0..<4).flatMap { copy in
            sessions.map { session in
                var session = session
                session.id += "-\(copy)"
                return session
            }
        }
        AppEventLoop.run(for: 0.2)
        try assertFading(hosting)
    }

    /// 점 위를 눌러도 그 줄의 세션이 골라진다 (AppKit 뷰가 클릭을 가로채지 않는다)
    func testClickOnTheDotSelectsTheSession() throws {
        let store = AgentStore.preview()
        let working = try XCTUnwrap(store.sessions.first { $0.state == .working })
        XCTAssertNotEqual(store.selectedID, working.id)
        let hosting = show(AgentsSessionList(sessions: store.sessions, recorded: [], selectedID: store.selectedID, selectedRecordID: nil,
                                             onSelect: { store.select($0) }, onSelectRecord: { _ in })
            .frame(width: AgentsTab.listWidth, height: 200))
        AppEventLoop.run(for: 0.2)
        let dot = try XCTUnwrap(hosting.firstAnimatingDescendant)
        let center = dot.convert(CGPoint(x: dot.bounds.midX, y: dot.bounds.midY), to: nil)
        XCTAssertTrue(hosting.hitTest(center) === hosting)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let panel = try XCTUnwrap(hosting.window)
            panel.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: center, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)))
        }
        AppEventLoop.run(for: 0.1)
        XCTAssertEqual(store.selectedID, working.id)
    }

    // MARK: 도구

    private final class ListModel: ObservableObject {
        @Published var sessions: [AgentSession]
        init(sessions: [AgentSession]) { self.sessions = sessions }
    }

    private struct MovableList: View {
        @ObservedObject var model: ListModel

        var body: some View {
            AgentsSessionList(sessions: model.sessions, recorded: [], selectedID: nil, selectedRecordID: nil, onSelect: { _ in }, onSelectRecord: { _ in })
        }
    }

    private func dotPlace(in hosting: NSView) throws -> CGRect {
        let dot = try XCTUnwrap(hosting.firstAnimatingDescendant)
        return dot.convert(dot.bounds, to: hosting)
    }

    /// 투명도가 실제로 움직이는지 1초 동안 본다
    private func assertFading(_ hosting: NSView, line: UInt = #line) throws {
        let layer = try XCTUnwrap(hosting.firstAnimatingDescendant?.layer, "흐려지는 애니메이션이 사라졌다", line: line)
        var opacities: [Float] = []
        for _ in 0..<10 {
            AppEventLoop.run(for: 0.1)
            opacities.append(try XCTUnwrap(layer.presentation(), line: line).opacity)
        }
        XCTAssertGreaterThan(try XCTUnwrap(opacities.max()) - XCTUnwrap(opacities.min()), 0.3, line: line)
    }

    /// 상태 이름표처럼 글자 옆에 놓인 점
    private struct Sample<Dot: View>: View {
        let dot: Dot
        let scale: CGFloat

        var body: some View {
            HStack(spacing: 3) {
                dot
                Text("작업 중").font(.system(size: 9.5 * scale)).fixedSize()
            }
            .padding(6)
            .background(.black)
            .environment(\.agentsScale, scale)
            .environment(\.colorScheme, .dark)
        }
    }

    /// 모든 모니터에서 먼 자리에 띄운다
    private func show<V: View>(_ view: V) -> NSView {
        let hosting = FirstMouseHostingView(rootView: view)
        let panel = OverlayPanel(size: hosting.fittingSize)
        panel.contentView = hosting
        // 시스템이 밝은 모드여도 에이전트 탭은 어두운 색을 쓴다
        panel.appearance = NSAppearance(named: .aqua)
        panel.setFrameOrigin(CGPoint(x: -9000, y: -9000))
        panel.orderFrontRegardless()
        panels.append(panel)
        return hosting
    }

    private func pixels<V: View>(of view: V) throws -> Data {
        let hosting = show(view)
        AppEventLoop.run(for: 0.1)
        let rep = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        return try XCTUnwrap(rep.tiffRepresentation)
    }
}
