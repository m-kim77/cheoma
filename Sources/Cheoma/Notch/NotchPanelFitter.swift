import AppKit
import Combine

/// 노치 창을 지금 그리는 모양에 맞춘다: 닫혀 있으면 모양(노치 · 마우스 가까이 · 귀)만큼만, 펼치면 펼친 크기로.
///
/// 닫힌 창은 마우스를 통과시키지만, 그 자리에 어떤 앱의 창이 있는지 보고 누르는 도구(화면 자동화)는 창 목록만 본다.
/// 펼친 크기 그대로 두면 화면 위 가운데가 모두 Cheoma에 막힌 것으로 보인다.
///
/// 그림판(SwiftUI 뷰)은 늘 펼친 크기로 화면 위 가운데에 붙어 있고, 창은 그중 필요한 만큼만 보여 준다.
/// 그림판이 창을 따라 커지면 그 변화까지 애니메이션이 되어 모양이 옆에서 미끄러져 들어온다.
@MainActor
final class NotchPanelFitter {
    /// 펼친 모양 둘레에 그림자와 스프링이 넘치는 만큼 두는 여유 (양옆 합, 아래)
    private static let canvasMargin = CGSize(width: 60, height: 40)

    private let model: NotchModel
    private let panel: OverlayPanel
    private let canvas: NSView
    private let settleDelay: TimeInterval
    /// 노치를 그리는 화면의 자리
    private var screen: CGRect?
    /// 모양이 움직이는 동안 잡혀 있는, 끝나면 창을 줄이는 일
    private var settleWork: DispatchWorkItem?
    private var cancellables = Set<AnyCancellable>()

    init(model: NotchModel, panel: OverlayPanel, canvas: NSView, settleDelay: TimeInterval = NotchView.settlingDuration) {
        self.model = model
        self.panel = panel
        self.canvas = canvas
        self.settleDelay = settleDelay

        let content = NSView()
        // 그림판 자리는 창 크기를 따라가지 않고 show가 정한다
        content.autoresizesSubviews = false
        content.addSubview(canvas)
        panel.contentView = content

        model.phaseWillChange
            .sink { [weak self] phase in self?.shapeWillChange(to: phase) }
            .store(in: &cancellables)
        // 에이전트 탭 크기가 바뀌면 그림판도, 펼쳐져 있으면 창도 맞춘다
        model.$agentsSize
            .removeDuplicates()
            .sink { [weak self] _ in
                // 값이 바뀐 다음 차례에 (sink는 바뀌기 직전에 불린다)
                DispatchQueue.main.async { [weak self] in self?.refit() }
            }
            .store(in: &cancellables)
    }

    /// 화면이 정해지거나 바뀌었을 때
    func place(on screen: CGRect) {
        self.screen = screen
        refit()
    }

    /// 단계는 그대로인데 모양이 바뀌었을 때 (노치 크기 · 가상 노치 숨김 · 에이전트 탭 크기)
    func refit() {
        fit(to: model.phase)
    }

    /// 화면 위 가운데에 붙인 자리. AppKit은 창을 정수 자리에만 두므로(원점은 내리고 크기는 올린다) 미리 바깥쪽 정수로 넓힌다.
    /// 가운데는 그대로 지켜서 모양이 반 포인트 밀리지 않게 한다
    static func topCenter(_ size: CGSize, in screen: CGRect) -> CGRect {
        let minX = (screen.midX - size.width / 2).rounded(.down)
        let minY = (screen.maxY - size.height).rounded(.down)
        return CGRect(x: minX, y: minY, width: (screen.midX - minX) * 2, height: screen.maxY - minY)
    }

    /// 커질 때는 애니메이션이 시작하기 전에, 줄 때는 다 끝난 뒤에 창을 바꾼다
    private func shapeWillChange(to phase: NotchModel.Phase) {
        settleWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.settleWork = nil
            self?.refit()
        }
        settleWork = work
        fit(to: phase, isOpening: phase == .open)
        DispatchQueue.main.asyncAfter(deadline: .now() + settleDelay, execute: work)
    }

    private func fit(to phase: NotchModel.Phase, isOpening: Bool = false) {
        guard let screen else { return }
        let open = model.largestOpenSize
        let canvasFrame = Self.topCenter(CGSize(width: open.width + Self.canvasMargin.width, height: open.height + Self.canvasMargin.height),
                                         in: screen)
        guard phase != .open else {
            show(canvasFrame, of: canvasFrame, hidingChange: isOpening)
            return
        }
        // 가상 노치를 숨겼으면 아무것도 그리지 않으므로 자리도 차지하지 않는다.
        // 귀가 나오는 스프링은 끝에서 3pt쯤 넘어갔다 돌아오지만, 귀 끝은 한 픽셀보다 얇은 곡선이라 거기까지 넓히지 않아도 보이는 것은 같다
        let isHidden = phase == .closed && model.hidesVirtualNotch
        var size = isHidden ? .zero : model.shapeSize(for: phase)
        // 움직이는 동안은 줄이지 않는다
        if settleWork != nil {
            size = CGSize(width: max(size.width, panel.frame.width), height: max(size.height, panel.frame.height))
        }
        show(Self.topCenter(size, in: screen), of: canvasFrame)
    }

    /// 창은 `frame`에 두고, 그림판은 화면의 `canvasFrame` 자리에 그대로 있게 한다.
    ///
    /// 창 서버는 창 크기를 먼저 받고 그림 자리는 조금(1ms 안쪽) 뒤에 받는다. 그 사이에 화면이 그려지면 예전 그림이 새 창의
    /// 왼쪽 아래 구석에 보이므로, 펼칠 때(`hidingChange`)는 그동안 창을 투명하게 한다. 귀가 나올 때와 줄어들 때도 한 장면이
    /// 어긋날 수 있지만, 창이 새 모양보다 크지 않아서 그 밖에 그려지지는 않으므로 그대로 둔다
    private func show(_ frame: CGRect, of canvasFrame: CGRect, hidingChange: Bool = false) {
        let canvasInPanel = canvasFrame.offsetBy(dx: -frame.minX, dy: -frame.minY)
        guard panel.frame != frame || canvas.frame != canvasInPanel else { return }
        let alpha = panel.alphaValue
        if hidingChange { panel.alphaValue = 0 }
        panel.setFrame(frame, display: false)
        canvas.frame = canvasInPanel
        sendToWindowServer()
        guard hidingChange else { return }
        // 바로 보내지 않으면 대시보드를 만드느라 바쁜 동안(20~30ms) 투명한 채로 남는다
        panel.alphaValue = alpha
        sendToWindowServer()
    }

    private func sendToWindowServer() {
        panel.displayIfNeeded()
        CATransaction.flush()
    }
}
