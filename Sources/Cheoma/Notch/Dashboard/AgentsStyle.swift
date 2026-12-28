import SwiftUI

/// 에이전트 탭이 같이 쓰는 모양: 에이전트 표시, 상태 색, 시간 · 금액 글자
enum AgentsStyle {
    static func glyph(_ kind: AgentKind) -> AgentGlyph {
        switch kind {
        case .claude: .text("✻")
        case .codex: .text(">_")
        case .opencode: .symbol("square")
        case .pi: .text("π")
        case .hermes: .text("☤")
        case .antigravity: .arch
        case .gemini: .text("✦")
        case .aider: .symbol("wrench.and.screwdriver")
        }
    }

    static func color(_ kind: AgentKind) -> Color {
        switch kind {
        case .claude: Color(red: 0.88, green: 0.52, blue: 0.38)
        case .codex: Color(red: 0.55, green: 0.82, blue: 0.78)
        case .opencode: Color(red: 0.70, green: 0.62, blue: 0.95)
        case .pi: Color(red: 0.95, green: 0.82, blue: 0.45)
        case .hermes: Color(red: 0.92, green: 0.58, blue: 0.78)
        case .antigravity: Color(red: 0.45, green: 0.80, blue: 0.95)
        case .gemini: Color(red: 0.50, green: 0.68, blue: 1.0)
        case .aider: Color(red: 0.55, green: 0.85, blue: 0.50)
        }
    }

    /// 로컬 모델 서버 표시
    static let localSymbol = "cpu"
    static let localColor = Color(red: 0.62, green: 0.74, blue: 0.90)

    /// "http://127.0.0.1:11434" → "localhost:11434"
    static func abbreviatedAddress(_ address: String) -> String {
        address.replacingOccurrences(of: "http://", with: "").replacingOccurrences(of: "127.0.0.1", with: "localhost")
    }

    /// 모델 메모리 ("5.2GB", "820MB")
    static func bytes(_ value: Int64) -> String {
        let megabytes = Double(value) / 1_048_576
        return megabytes < 1023.5 ? String(format: "%.0fMB", megabytes) : String(format: "%.1fGB", megabytes / 1024)
    }

    static func color(_ state: AgentState) -> Color {
        switch state {
        case .working: .blue
        case .needsChoice: .orange
        case .needsInput: .green
        case .exited, .unknown: .gray
        }
    }

    /// "방금", "3분", "2시간", "1일"
    static func elapsed(since date: Date, now: Date = Date()) -> String {
        let seconds = max(now.timeIntervalSince(date), 0)
        switch seconds {
        case ..<60: return "방금"
        case ..<3_600: return "\(Int(seconds / 60))분"
        case ..<86_400: return "\(Int(seconds / 3_600))시간"
        default: return "\(Int(seconds / 86_400))일"
        }
    }

    /// "방금", "5분 전"
    static func ago(_ date: Date, now: Date = Date()) -> String {
        let text = elapsed(since: date, now: now)
        return text == "방금" ? text : text + " 전"
    }

    /// "40분 뒤", "3시간 뒤", "5일 뒤"
    static func until(_ date: Date, now: Date = Date()) -> String {
        // 가까운 단위로 반올림한다 (2시간 59분 → "3시간 뒤")
        let seconds = max(date.timeIntervalSince(now), 0)
        switch seconds {
        case ..<3_570: return "\(max(Int((seconds / 60).rounded()), 1))분 뒤"
        case ..<84_600: return "\(Int((seconds / 3_600).rounded()))시간 뒤"
        default: return "\(Int((seconds / 86_400).rounded()))일 뒤"
        }
    }

    static func cost(_ usd: Double) -> String {
        usd >= 100 ? String(format: "$%.0f", usd) : String(format: "$%.2f", usd)
    }

    static func tokens(_ count: Int) -> String {
        switch count {
        case 1_000_000...: String(format: "%.1fM", Double(count) / 1_000_000)
        case 1_000...: String(format: "%.0fK", Double(count) / 1_000)
        default: "\(count)"
        }
    }

    /// 한도 이름: "5시간", "주간", 모델 하나에만 걸린 한도면 "Fable 주간"
    static func windowName(_ window: UsageWindow) -> String {
        [window.scope, windowName(minutes: window.windowMinutes)].compactMap { $0 }.joined(separator: " ")
    }

    /// 사용 한도 구간 이름: 300분 → "5시간", 1주 → "주간"
    static func windowName(minutes: Int) -> String {
        switch minutes {
        case ...0: "한도"
        case 10_080: "주간"
        case 1_440: "하루"
        case let m where m % 1_440 == 0: "\(m / 1_440)일"
        case let m where m % 60 == 0: "\(m / 60)시간"
        default: "\(minutes)분"
        }
    }

    /// "39%". 초기화 시각이 지나 지금 값을 모르면 "–"
    static func percent(_ value: Double?) -> String {
        value.map { "\(Int($0.rounded()))%" } ?? "–"
    }

    /// "5시간 39% · 주간 23% · Fable 주간 5%"
    static func limitSummary(_ windows: [UsageWindow], now: Date = Date()) -> String {
        windows.map { "\(windowName($0)) \(percent($0.percent(at: now)))" }.joined(separator: " · ")
    }

    /// 단추에 붙이는 한도: 계정 전체 한도 중 가장 많이 찬 것 ("주간 61%"). 한도를 모르면 nil
    static func tightestLimit(_ windows: [UsageWindow], now: Date = Date()) -> String? {
        windows.accountWide.tightest(at: now).map { limitSummary([$0], now: now) }
    }

    static func usageColor(_ percent: Double) -> Color {
        switch percent {
        case 90...: .red
        case 70...: .orange
        case 50...: .yellow
        default: .green
        }
    }

    /// 설정 폴더 이름을 짧게: ".claude" → "기본", ".claude-account2" → "account2"
    static func accountName(_ folder: String) -> String {
        if folder == ".claude" || folder == ".codex" { return "기본" }
        if folder.hasPrefix(".claude-") { return String(folder.dropFirst(".claude-".count)) }
        if folder.hasPrefix(".codex-") { return String(folder.dropFirst(".codex-".count)) }
        return folder.hasPrefix(".") ? String(folder.dropFirst()) : folder
    }

    /// 로그인이 풀린 계정에서 할 일
    static func signInHelp(_ kind: AgentKind, dir: String) -> String {
        let command = AgentResume.launchCommand(kind, configDir: dir)
        return "터미널에서 실행하여 로그인: \(command) \(kind == .claude ? "auth login" : "login")"
    }

    /// 홈 폴더를 ~로 줄인다
    static func abbreviated(_ path: String) -> String {
        let home = NSHomeDirectory()
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

    /// 다른 탭과 같은 카드 바탕
    static let cardFill = Color.white.opacity(0.07)
}

/// 에이전트 종류 표시 (작은 둥근 네모 안의 기호)
/// 에이전트 표시. 그 에이전트가 터미널 화면에서 스스로 쓰는 기호를 쓴다 (상표 로고 대신):
/// Claude Code "✻", Codex ">_", OpenCode 블록 글자 "o", pi "π", Hermes "☤", Antigravity 아치, Gemini CLI "✦"
enum AgentGlyph: Equatable {
    case text(String)
    case symbol(String)
    /// Antigravity CLI 시작 화면의 아치 모양
    case arch
}

struct AgentMark: View {
    let glyph: AgentGlyph
    let color: Color
    let label: String
    var size: CGFloat = 22
    @Environment(\.agentsScale) private var scale

    init(kind: AgentKind, size: CGFloat = 22) {
        self.init(glyph: AgentsStyle.glyph(kind), color: AgentsStyle.color(kind), label: kind.displayName, size: size)
    }

    init(symbol: String, color: Color, label: String, size: CGFloat = 22) {
        self.init(glyph: .symbol(symbol), color: color, label: label, size: size)
    }

    init(glyph: AgentGlyph, color: Color, label: String, size: CGFloat = 22) {
        self.glyph = glyph
        self.color = color
        self.label = label
        self.size = size
    }

    var body: some View {
        let size = size * scale
        mark(size: size)
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(color.opacity(0.17), in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
            .accessibilityElement()
            .accessibilityLabel(label)
    }

    @ViewBuilder
    private func mark(size: CGFloat) -> some View {
        switch glyph {
        case .symbol(let name):
            Image(systemName: name).font(.system(size: size * 0.48, weight: .bold))
        case .text(let text):
            // 기호마다 글꼴 안 크기가 달라서 따로 맞춘다 (✻ ☤ ✦는 작게 그려지는 글자)
            let scale: CGFloat = switch text {
            case ">_": 0.46
            case "✻": 0.82
            case "☤": 0.78
            case "✦": 0.7
            default: 0.62
            }
            Text(text)
                .font(.system(size: size * scale, weight: .bold, design: text == ">_" ? .monospaced : .default))
                .minimumScaleFactor(0.5)
                .lineLimit(1)
        case .arch:
            AgentArch()
                .stroke(style: StrokeStyle(lineWidth: size * 0.1, lineCap: .round, lineJoin: .round))
                .frame(width: size * 0.5, height: size * 0.46)
        }
    }
}

/// Antigravity 아치: 위가 뾰족하고 아래로 벌어지는 산 모양
struct AgentArch: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.midX, y: rect.minY), control: CGPoint(x: rect.minX + rect.width * 0.18, y: rect.minY + rect.height * 0.1))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.maxY), control: CGPoint(x: rect.maxX - rect.width * 0.18, y: rect.minY + rect.height * 0.1))
        return path
    }
}

/// 상태 이름표. 작업 중이면 작은 점이 숨 쉬듯 깜빡인다 (기호 효과라 가볍다)
struct AgentStateChip: View {
    let state: AgentState

    var body: some View {
        let color = AgentsStyle.color(state)
        HStack(spacing: 3) {
            if state == .working {
                Image(systemName: "circle.fill")
                    .agentsFont(size: 5)
                    .symbolEffect(.pulse, options: .repeating)
            }
            Text(state.title)
                .lineLimit(1)
                .fixedSize()
        }
        .agentsFont(size: 9.5, weight: .semibold)
        .foregroundStyle(state == .exited || state == .unknown ? Color.white.opacity(0.6) : color)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(color.opacity(state == .exited || state == .unknown ? 0.18 : 0.22), in: Capsule())
    }
}

/// 작은 캡슐 버튼 (헤더 · 설정 줄)
struct AgentsCapsuleButton: View {
    let title: String
    var symbol: String?
    var tint: Color = .white
    var prominent = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let symbol {
                    Image(systemName: symbol)
                        .agentsFont(size: 9, weight: .bold)
                }
                Text(title)
                    .lineLimit(1)
                    .fixedSize()
            }
            .agentsFont(size: 10.5, weight: .semibold)
            .foregroundStyle(prominent ? Color.black : tint)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(prominent ? AnyShapeStyle(Color.white.opacity(0.9)) : AnyShapeStyle(tint.opacity(0.13)), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 글자 크기

/// 에이전트 탭 글자 크기 배율 (설정 창에서 고른다). 글자와 함께 아이콘 · 줄 높이 · 목록 폭도 같이 커진다
enum AgentsTextScale: Double, CaseIterable {
    case normal = 1
    case large = 1.15
    case larger = 1.3
    case largest = 1.5

    static let defaultsKey = "agents.textScale"

    var title: String {
        switch self {
        case .normal: "보통"
        case .large: "크게"
        case .larger: "더 크게"
        case .largest: "가장 크게"
        }
    }

    var percent: String { "\(Int((rawValue * 100).rounded()))%" }
}

/// 터미널 미리보기 글자 크기 (pt). 탭 글자 크기와 따로 고른다
enum AgentsScreenTextSize {
    static let defaultsKey = "agents.screenTextSize"
    /// 가장 긴 줄이 폭에 들어가게 맞춘다 (8~10pt × 탭 글자 배율)
    static let fit: Double = 0
    static let steps: [Double] = [fit, 11, 12, 13, 14, 16, 18, 20]

    static func title(_ size: Double) -> String {
        size == fit ? "맞춤" : "\(Int(size))pt"
    }
}

private struct AgentsScaleKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1
}

extension EnvironmentValues {
    /// 에이전트 탭 안의 글자 · 고정 크기에 곱하는 배율
    var agentsScale: CGFloat {
        get { self[AgentsScaleKey.self] }
        set { self[AgentsScaleKey.self] = newValue }
    }
}

/// 배율을 곱한 시스템 글꼴
private struct AgentsFont: ViewModifier {
    @Environment(\.agentsScale) private var scale
    let size: CGFloat
    let weight: Font.Weight
    let design: Font.Design

    func body(content: Content) -> some View {
        content.font(.system(size: size * scale, weight: weight, design: design))
    }
}

/// 배율을 곱한 고정 크기
private struct AgentsFrame: ViewModifier {
    @Environment(\.agentsScale) private var scale
    let width: CGFloat?
    let height: CGFloat?
    let alignment: Alignment

    func body(content: Content) -> some View {
        content.frame(width: width.map { $0 * scale }, height: height.map { $0 * scale }, alignment: alignment)
    }
}

extension View {
    /// 에이전트 탭 글꼴: 크기에 글자 크기 배율을 곱한다
    func agentsFont(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> some View {
        modifier(AgentsFont(size: size, weight: weight, design: design))
    }

    /// 에이전트 탭 고정 크기: 글자 크기 배율을 곱한다
    func agentsFrame(width: CGFloat? = nil, height: CGFloat? = nil, alignment: Alignment = .center) -> some View {
        modifier(AgentsFrame(width: width, height: height, alignment: alignment))
    }
}
