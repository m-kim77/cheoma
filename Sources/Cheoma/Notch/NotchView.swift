import SwiftUI

struct NotchView: View {
    @ObservedObject var model: NotchModel
    let stats: StatsStore
    let fans: FanController
    let agents: AgentStore

    private nonisolated static let springResponse = 0.42
    private nonisolated static let springDamping = 0.78
    private static let spring = Animation.spring(response: springResponse, dampingFraction: springDamping)
    /// 모양이 바뀌기 시작한 뒤 스프링이 완전히 멎을 때까지. 노치 창은 이만큼 기다렸다가 줄어든다 (NotchPanelFitter)
    nonisolated static let settlingDuration = Spring(response: springResponse, dampingRatio: springDamping).settlingDuration

    var body: some View {
        ZStack(alignment: .top) {
            if model.theme == .gwanghwamun && model.phase == .open {
                gwanghwamun
            } else {
                basic
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.agentsScale, model.agentsTextScale.rawValue)
        .animation(Self.spring, value: model.phase)
        .animation(Self.spring, value: model.alert)
        .animation(Self.spring, value: model.dictation)
        .animation(Self.spring, value: model.tab)
    }

    /// 광화문 테마로 펼친 모양: 노치에서 지붕이 내려오며 커지고, 석축 안에 대시보드가 나타난다
    @ViewBuilder
    private var gwanghwamun: some View {
        let content = model.dashboardSize
        let size = Gwanghwamun.frameSize(content: content)
        GwanghwamunBackground()
            .frame(width: size.width, height: size.height)
            .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
            .transition(.scale(scale: 0.3, anchor: .top).combined(with: .opacity))
        DashboardView(topInset: Gwanghwamun.dashboardTopInset, stats: stats, fans: fans, agents: agents, model: model,
                      tab: $model.tab, theme: $model.theme)
            .frame(width: content.width, height: content.height, alignment: .top)
            .padding(.top, Gwanghwamun.contentTop(content: content))
            .transition(Self.dashboardTransition)
        // 지붕 위로는 흰 글이 안 보이니 귀 모양의 검은 바탕을 깐다
        if let dictation = model.dictation {
            NotchShape.alert.fill(Color.black)
                .frame(width: dictationBandWidth, height: model.notchSize.height)
                .overlay { dictationEars(dictation) }
                .transition(.opacity)
        }
    }

    /// 펼친 대시보드에서도 받아쓰기 귀를 카메라 양옆 띠에 띄운다 (듣는 중인지 · 옮긴 결과가 보이게)
    private var dictationBandWidth: CGFloat {
        model.notchSize.width + NotchModel.dictationEarWidth * 2
    }

    private func dictationEars(_ dictation: DictationIndicator) -> some View {
        DictationEars(indicator: dictation, live: model.dictationLive, notchWidth: model.notchSize.width)
            .frame(width: dictationBandWidth, height: model.notchSize.height)
    }

    /// 기본 테마, 그리고 모든 테마의 닫힘·마우스 가까이·알림
    @ViewBuilder
    private var basic: some View {
        let size = model.shapeSize
        let shape: NotchShape = switch model.phase {
        case .open: .open
        case .alert, .dictation: .alert
        case .closed, .hovering: .closed
        }

        // 내용은 처음부터 다 펼친 크기로 그려 두고, 커지는 검은 모양으로 잘라서 보여준다.
        // 내용이 모양과 같이 커지면 펼치는 동안 카드가 찌그러진 회색 상자로 보인다
        shape.fill(Color.black)
            .frame(width: size.width, height: size.height)
            .overlay(alignment: .top) {
                content
                    .frame(width: targetSize.width, height: targetSize.height, alignment: .top)
            }
            // 받아쓰기 귀는 닫힌 모양 · 펼친 대시보드에서 한 뷰로 그린다 (펼치거나 닫을 때 깜빡이거나 움직이지 않게).
            // 받아쓰는 중이면 단계는 늘 dictation이나 open이다
            .overlay(alignment: .top) {
                if let dictation = model.dictation {
                    dictationEars(dictation)
                        .transition(.opacity.combined(with: .scale(scale: 0.6)))
                }
            }
            .clipShape(shape)
            // 그림자는 검은 모양에만 단다. 내용 전체에 달면 그래프가 바뀔 때마다 창 전체 그림자를 다시 계산해서 CPU를 많이 쓴다
            .background {
                shape.fill(Color.black)
                    .shadow(color: .black.opacity(model.phase == .open ? 0.45 : 0), radius: 14, y: 6)
            }
            .opacity(model.phase == .closed && model.hidesVirtualNotch ? 0 : 1)
    }

    /// 모양이 커지는 중에도 내용은 다 펼쳤을 때의 크기로 둔다
    private var targetSize: CGSize {
        model.phase == .open ? model.openSize : model.shapeSize
    }

    /// 펼칠 때는 모양이 거의 다 커진 뒤에 내용이 나타나고, 닫을 때는 모양이 줄기 전에 먼저 사라진다
    private static let dashboardTransition = AnyTransition.asymmetric(
        insertion: .opacity.combined(with: .offset(y: -6))
            .animation(.easeOut(duration: 0.2).delay(0.12)),
        removal: .opacity.animation(.easeIn(duration: 0.08)))

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .alert:
            if let alert = model.alert {
                AlertContent(alert: alert, notchWidth: model.notchSize.width)
                    .id(alert.id)
                    .transition(.opacity.combined(with: .scale(scale: 0.6)))
            }
        case .open:
            // 대시보드 위쪽의 빈 띠(카메라 양옆)에는 basic이 받아쓰기 귀를 띄운다
            DashboardView(topInset: model.notchSize.height, stats: stats, fans: fans, agents: agents, model: model,
                          tab: $model.tab, theme: $model.theme)
                .transition(Self.dashboardTransition)
        case .closed, .hovering, .dictation:
            EmptyView()
        }
    }
}

/// 카메라가 있는 가운데는 비워두고 왼쪽 귀에 아이콘, 오른쪽 귀에 텍스트.
private struct AlertContent: View {
    let alert: NotchAlert
    let notchWidth: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            Image(systemName: alert.symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(alert.tint)
                .modifier(ChimeSwing(trigger: alert.id))
                .frame(width: NotchModel.earWidth)
            Spacer(minLength: notchWidth)
            Text(alert.text)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: NotchModel.earWidth - 12)
                .padding(.trailing, 12)
        }
        .frame(maxHeight: .infinity)
    }
}

/// 처마 끝 풍경처럼 위를 축으로 몇 번 흔들리다 멈춘다
struct ChimeSwing<Trigger: Equatable>: ViewModifier {
    let trigger: Trigger

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: 0.0, trigger: trigger) { view, angle in
            view.rotationEffect(.degrees(angle), anchor: .top)
        } keyframes: { _ in
            SpringKeyframe(16, duration: 0.16)
            SpringKeyframe(-11, duration: 0.22)
            SpringKeyframe(7, duration: 0.22)
            SpringKeyframe(-3, duration: 0.2)
            SpringKeyframe(0, duration: 0.24)
        }
    }
}
