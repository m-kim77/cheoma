import AppKit
import Combine
import SwiftUI

@MainActor
final class NotchWindowController {
    private let model: NotchModel
    private let panel = OverlayPanel(size: .zero)
    /// panel의 크기와 자리를 지금 그리는 모양에 맞춘다
    private let fitter: NotchPanelFitter
    /// 누를 수 있는 알림(새 버전)이 떠 있는 동안만 귀 위에 놓는 작은 창.
    /// 노치 창은 닫혀 있는 동안 클릭을 뒤로 통과시키므로, 알림 모양만큼만 따로 클릭을 받는다
    private let alertClickPanel = OverlayPanel(size: .zero)
    private var screen: NSScreen?
    private var monitors: [Any] = []
    private var cancellables = Set<AnyCancellable>()

    init(model: NotchModel, stats: StatsStore, fans: FanController, agents: AgentStore) {
        self.model = model
        let hosting = FirstMouseHostingView(rootView: NotchView(model: model, stats: stats, fans: fans, agents: agents))
        hosting.sizingOptions = []
        fitter = NotchPanelFitter(model: model, panel: panel, canvas: hosting)
        // 메뉴바보다 위에 그려야 노치 영역을 덮을 수 있음
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
        panel.ignoresMouseEvents = true

        // 닫혀 있을 땐 클릭이 뒤의 메뉴바로 통과하도록
        model.$isOpen
            .sink { [weak panel] isOpen in panel?.ignoresMouseEvents = !isOpen }
            .store(in: &cancellables)

        alertClickPanel.level = NSWindow.Level(rawValue: panel.level.rawValue + 1)
        alertClickPanel.ignoresMouseEvents = false
        // 이 창 위에서도 마우스 움직임을 받아야 노치에 다가가면 펼쳐진다
        alertClickPanel.acceptsMouseMovedEvents = true
        let clickView = AlertClickView()
        clickView.onClick = { [weak self] in self?.alertClicked() }
        alertClickPanel.contentView = clickView
        // 값이 바뀌기 직전에 불리므로 넘어온 값으로 판단한다. 받아쓰는 동안은 귀가 받아쓰기 것이라 누를 수 없다
        model.$alert.combineLatest(model.$isOpen, model.$dictation)
            .map { alert, isOpen, dictation in !isOpen && dictation == nil && alert?.url != nil }
            .removeDuplicates()
            .sink { [weak self] clickable in self?.setAlertClickable(clickable) }
            .store(in: &cancellables)

        // 에이전트 탭이 펼쳐져 있는 동안만 키 창이 될 수 있다 (답 입력). 닫히거나 다른 탭으로 가면 키보드를 원래 앱에 돌려준다
        model.$isOpen.combineLatest(model.$tab)
            .map { isOpen, tab in isOpen && tab == .agents }
            .removeDuplicates()
            .sink { [weak self] allowed in self?.setKeyFocusAllowed(allowed) }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: OverlayPanel.requestKeyFocusNotification)
            .sink { [weak panel] _ in panel?.takeKeyFocus() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: OverlayPanel.releaseKeyFocusNotification)
            .sink { [weak panel] _ in panel?.giveUpKeyFocus() }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in self?.layout() }
            .store(in: &cancellables)
        // 전체화면 앱으로 들어가거나 나오면 메뉴바가 숨거나 나타난다
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)
            .merge(with: workspace.publisher(for: NSWorkspace.didActivateApplicationNotification))
            // 공간이 바뀌는 애니메이션이 끝난 뒤에 메뉴바 상태가 맞아진다
            .debounce(for: .seconds(0.6), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.updateVirtualNotch() }
            .store(in: &cancellables)

        let handler: (NSEvent) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.handleMouseMoved() }
        }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: handler) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { handler($0); return $0 }) {
            monitors.append(local)
        }

        layout()
        panel.orderFrontRegardless()
    }

    private func setKeyFocusAllowed(_ allowed: Bool) {
        panel.acceptsKeyFocus = allowed
        guard !allowed else { return }
        model.keepsOpen = false
        panel.giveUpKeyFocus()
    }

    private func setAlertClickable(_ clickable: Bool) {
        guard clickable, let screen else {
            alertClickPanel.orderOut(nil)
            return
        }
        alertClickPanel.setFrame(Self.topCenterRect(in: screen, size: model.shapeSize(for: .alert)), display: false)
        alertClickPanel.orderFrontRegardless()
    }

    private func alertClicked() {
        guard let url = model.alert?.url else { return }
        NSWorkspace.shared.open(url)
        model.dismissAlert()
    }

    private func layout() {
        guard let screen = Self.preferredScreen() else { return }
        self.screen = screen
        model.notchSize = Self.notchSize(of: screen)
        model.screenSize = screen.frame.size
        model.fitAgentsToScreen()
        fitter.place(on: screen.frame)
        updateVirtualNotch()
    }

    /// 노치 없는 화면에서는 메뉴바 가운데에 검은 가상 노치를 그린다. 메뉴바가 숨으면(전체화면 영상 등)
    /// 그 알약만 화면 위에 떠 보이므로 닫혀 있는 동안은 그리지 않는다 (마우스를 올리면 그대로 펼쳐진다)
    private func updateVirtualNotch() {
        guard let screen else { return }
        let hides = !Self.hasNotch(screen) && !Self.isMenuBarVisible(on: screen)
        guard model.hidesVirtualNotch != hides else { return }
        model.hidesVirtualNotch = hides
        fitter.refit()
    }

    private func handleMouseMoved() {
        guard let screen else { return }
        let mouse = NSEvent.mouseLocation
        let hot = Self.topCenterRect(in: screen, size: model.notchSize).insetBy(dx: -10, dy: -6)
        let open = Self.topCenterRect(in: screen, size: model.openSize).insetBy(dx: -16, dy: -16)
        model.updateMouse(inHotZone: hot.contains(mouse), inOpenZone: open.contains(mouse))
    }

    private static func topCenterRect(in screen: NSScreen, size: CGSize) -> CGRect {
        CGRect(x: screen.frame.midX - size.width / 2,
               y: screen.frame.maxY - size.height,
               width: size.width,
               height: size.height)
    }

    /// 노치가 있는 내장 디스플레이 우선, 없으면 주 화면(메뉴바가 처음 놓이는 화면).
    /// NSScreen.main은 지금 키 윈도우가 있는 화면이라 앱을 오갈 때마다 바뀐다
    private static func preferredScreen() -> NSScreen? {
        NSScreen.screens.first(where: hasNotch) ?? NSScreen.screens.first
    }

    private static func hasNotch(_ screen: NSScreen) -> Bool {
        screen.safeAreaInsets.top > 0 && screen.auxiliaryTopLeftArea != nil && screen.auxiliaryTopRightArea != nil
    }

    /// 이 화면에 메뉴바 창(Window Server의 "Menubar")이 지금 떠 있는지. 창 이름과 위치는 화면 기록 권한 없이 읽힌다.
    /// 메뉴바 창을 하나도 못 찾으면(macOS가 바뀌었을 때) 보이는 것으로 친다
    private static func isMenuBarVisible(on screen: NSScreen) -> Bool {
        let level = Int(CGWindowLevelForKey(.mainMenuWindow))
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        let menuBars = windows.compactMap { window -> CGRect? in
            guard window[kCGWindowName as String] as? String == "Menubar",
                  window[kCGWindowLayer as String] as? Int == level,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary else { return nil }
            return CGRect(dictionaryRepresentation: bounds)
        }
        guard !menuBars.isEmpty else { return true }
        // 창 목록은 주 화면 왼쪽 위가 원점이고 아래로 갈수록 y가 커진다
        let primaryTop = NSScreen.screens.first?.frame.maxY ?? screen.frame.maxY
        let top = primaryTop - screen.frame.maxY
        return menuBars.contains { abs($0.minY - top) < 2 && $0.midX > screen.frame.minX && $0.midX < screen.frame.maxX }
    }

    private static func notchSize(of screen: NSScreen) -> CGSize {
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea,
           screen.safeAreaInsets.top > 0 {
            return CGSize(width: screen.frame.width - left.width - right.width,
                          height: screen.safeAreaInsets.top)
        }
        // 노치 없는 모니터: 메뉴바 높이에 맞춘 가상 노치
        return CGSize(width: 185, height: NSStatusBar.system.thickness)
    }
}

/// 알림 귀 위의 투명한 클릭 받이. 키 창이 아니어도 첫 클릭을 바로 받는다
private final class AlertClickView: NSView {
    var onClick: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onClick?() }

    // 완전히 투명한 곳은 클릭이 뒤로 통과할 수 있어서 보이지 않을 만큼만 칠한다 (검은 귀 위라 안 보인다)
    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.01).setFill()
        dirtyRect.fill()
    }
}
