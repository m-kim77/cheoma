import AppKit
import SwiftUI

/// 작업 중인 세션의 점. 2초에 한 번 숨 쉬듯 흐려졌다 돌아온다 (기호 효과 `.pulse`와 같은 모양 · 같은 움직임).
///
/// `.symbolEffect(.pulse, options: .repeating)`이나 `repeatForever`로 움직이면 SwiftUI가 화면이 새로 그려질 때마다
/// 노치 전체를 다시 배치한다 (초당 120번 이상, 일하는 세션이 있는 동안 CPU 4~16%). 그래서 점은 그대로 SwiftUI로 그리되
/// 작은 호스팅 뷰에 따로 담고, 흐려지는 것만 Core Animation에 맡긴다. 창 서버가 움직이므로 앱은 처음 한 번만 그린다
struct AgentWorkingDot: View {
    let color: Color
    @Environment(\.agentsScale) private var scale

    #if DEBUG
    /// `--render`용: ImageRenderer는 AppKit 뷰를 그리지 못해서 멈춘 점으로 그린다
    static var drawsStill = false
    #endif

    var body: some View {
        let dot = Dot(color: color, size: 5 * scale)
        #if DEBUG
        if Self.drawsStill { dot } else { fading(dot) }
        #else
        fading(dot)
        #endif
    }

    /// 자리는 보이지 않는 점이 잡고, 그 위에 움직이는 점을 겹친다
    private func fading(_ dot: Dot) -> some View {
        dot.hidden()
            .overlay { FadingDot(dot: dot) }
            // 점을 눌러도 그 줄이 눌리게 한다
            .allowsHitTesting(false)
    }
}

private struct Dot: View {
    let color: Color
    let size: CGFloat

    var body: some View {
        Image(systemName: "circle.fill")
            .font(.system(size: size))
            .foregroundStyle(color)
    }
}

private struct FadingDot: NSViewRepresentable {
    let dot: Dot

    func makeNSView(context: Context) -> NSHostingView<Dot> {
        let view = NSHostingView(rootView: dot)
        // 크기는 겹친 자리가 정한다
        view.sizingOptions = []
        view.wantsLayer = true
        view.layer?.add(Self.fade, forKey: "fade")
        return view
    }

    func updateNSView(_ view: NSHostingView<Dot>, context: Context) {
        view.rootView = dot
    }

    /// 기호 효과를 창 서버의 그림에서 재면 1초 동안 30%까지 흐려졌다가 1초 동안 돌아오는 코사인 곡선이다
    private static var fade: CAAnimation {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0.3
        fade.duration = 1
        fade.autoreverses = true
        fade.repeatCount = .infinity
        // 코사인 곡선에 가장 가까운 베지에 곡선
        fade.timingFunction = CAMediaTimingFunction(controlPoints: 0.3642, 0, 0.6358, 1)
        // 창 서버도 이 점 때문에 화면을 새로 그린다 (다른 움직임이 없을 때 120Hz면 코어의 30%쯤, 30Hz면 14%쯤 더 쓴다).
        // 천천히 흐려지는 작은 점은 초당 30번이면 똑같아 보인다
        fade.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 30, preferred: 30)
        return fade
    }
}
