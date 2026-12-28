import SwiftUI

/// 에이전트 탭 맨 위: Codex · Claude · Antigravity 계정별 사용 한도(Claude는 API 환산 비용으로 바꿀 수 있다), 새 에이전트 · 연결 설정 버튼
struct AgentsUsageStrip: View {
    let usage: AgentUsage
    @Binding var pane: AgentsPane
    @AppStorage(ClaudeUsageDisplay.defaultsKey) private var display = ClaudeUsageDisplay.limits
    static let height: CGFloat = 38

    /// 자리가 모자랄 때 줄이는 단계 하나
    private struct Layout {
        var limits = LimitsDensity.bars
        /// 가장 많이 찬 한도 하나만 보여줄 에이전트
        var tightestOnly: Set<AgentKind> = []
        /// Codex 계정이 하나면 초기화 시각까지 보이는 큰 막대
        var isCodexWide = false
        var isCostCompact = true
        var hasCompactButtons = true
        /// 로컬 모델은 구독이 아니라서 자리가 모자라면 요약하고, 더 모자라면 뺀다
        var local = LocalStyle.hidden
        var scrolls = false

        func density(_ kind: AgentKind) -> LimitsDensity { tightestOnly.contains(kind) ? .tightest : limits }
    }

    private enum LocalStyle { case full, summary, hidden }

    var body: some View {
        // 단추 → 로컬 카드 → 막대 순서로 줄여서 5시간 · 주간 숫자를 끝까지 남긴다. 그래도 모자라면 Antigravity → Codex → Claude 순서로
        // 가장 많이 찬 한도 하나만 남기고, 그것도 안 들어가면 카드들을 옆으로 스크롤한다
        ViewThatFits(in: .horizontal) {
            row(Layout(isCodexWide: true, isCostCompact: false, hasCompactButtons: false, local: .full))
            row(Layout(isCostCompact: false, hasCompactButtons: false, local: .full))
            row(Layout(isCostCompact: false, local: .full))
            row(Layout(local: .full))
            row(Layout(local: .summary))
            row(Layout(limits: .numbers, local: .summary))
            row(Layout(limits: .numbers))
            row(Layout(limits: .numbers, tightestOnly: [.antigravity]))
            row(Layout(limits: .numbers, tightestOnly: [.antigravity, .codex]))
            row(Layout(limits: .numbers, tightestOnly: [.antigravity, .codex, .claude]))
            row(Layout(limits: .numbers, scrolls: true))
        }
        .agentsFrame(height: Self.height)
    }

    private func row(_ layout: Layout) -> some View {
        let cards = cards(layout)
            // 사용량 카드를 누르면 계정 한눈에 보기
            .contentShape(Rectangle())
            .onTapGesture { pane = pane == .accounts ? .session : .accounts }
        return HStack(spacing: 8) {
            if layout.scrolls {
                ScrollView(.horizontal, showsIndicators: false) { cards }
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                cards
                Spacer(minLength: 0)
            }
            buttons(compact: layout.hasCompactButtons)
        }
    }

    private func cards(_ layout: Layout) -> some View {
        let codex = Self.signedIn(usage.codex.filter { $0.login != nil || !$0.windows.isEmpty }, isSignedOut: \.isSignedOut)
        let claude = Self.signedIn(usage.claude, isSignedOut: \.isSignedOut)
        let local = usage.local.filter { !$0.models.isEmpty }
        return HStack(spacing: 8) {
            // 계정이 하나면 큰 막대, 여럿이면 Claude처럼 한 카드에 계정마다 한 줄
            if codex.count == 1, let account = codex.first, let limits = account.usage, !limits.windows.isEmpty {
                CodexUsageCard(usage: limits, isWide: layout.isCodexWide, density: layout.density(.codex),
                               name: account.account != ".codex" ? AgentsStyle.accountName(account.account) : nil)
            } else if !codex.isEmpty {
                CodexLimitsCard(accounts: codex, density: layout.density(.codex))
            }
            if !claude.isEmpty {
                switch display {
                case .limits: ClaudeLimitsCard(accounts: claude, density: layout.density(.claude))
                case .cost: ClaudeUsageCard(accounts: claude, compact: layout.isCostCompact)
                }
            }
            if let antigravity = usage.antigravity, !antigravity.groups.isEmpty {
                AntigravityLimitsCard(usage: antigravity, density: layout.density(.antigravity))
            }
            if !local.isEmpty, layout.local != .hidden { LocalModelsCard(servers: local, compact: layout.local == .summary) }
        }
        // 폭만 내용에 맞춘다. 높이는 줄 높이를 채워야 두 줄짜리 카드의 글자가 테두리에 붙지 않는다
        .fixedSize(horizontal: true, vertical: false)
    }

    /// 로그인이 풀린 계정은 보여줄 사용량이 없으니 뺀다 (계정 화면에는 "로그인 필요"로 나온다). 모두 풀렸으면 그걸 알 수 있게 남긴다.
    /// 로그인된 계정은 한도 기록이 아직 없어도 빼지 않는다
    private static func signedIn<Account>(_ accounts: [Account], isSignedOut: (Account) -> Bool) -> [Account] {
        let active = accounts.filter { !isSignedOut($0) }
        return active.isEmpty ? accounts : active
    }

    private func buttons(compact: Bool) -> some View {
        HStack(spacing: 6) {
            Button { pane = pane == .accounts ? .session : .accounts } label: {
                Image(systemName: "person.2")
                    .agentsFont(size: 10.5, weight: .semibold)
                    .agentsFrame(width: 26, height: 26)
                    .background(.white.opacity(pane == .accounts ? 0.2 : 0.1), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("계정")
            .accessibilityLabel("계정")
            Button { pane = pane == .launcher ? .session : .launcher } label: {
                HStack(spacing: 4) {
                    Image(systemName: "plus")
                        .agentsFont(size: 9.5, weight: .bold)
                    if !compact {
                        Text("새 에이전트")
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                .agentsFont(size: 11, weight: .semibold)
                .frame(minWidth: compact ? 26 : nil)
                .padding(.horizontal, compact ? 0 : 10)
                .agentsFrame(height: 26)
                .background(.white.opacity(pane == .launcher ? 0.2 : 0.1), in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("새 에이전트")
            .accessibilityLabel("새 에이전트")
            Button { pane = pane == .setup ? .session : .setup } label: {
                Image(systemName: "gearshape")
                    .agentsFont(size: 11.5, weight: .semibold)
                    .agentsFrame(width: 26, height: 26)
                    .background(.white.opacity(pane == .setup ? 0.2 : 0.1), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("연결 설정")
            .accessibilityLabel("연결 설정")
        }
    }
}

/// 한도를 얼마나 촘촘하게 보여줄지
private enum LimitsDensity {
    /// "5시간 ▬▬ 12%"
    case bars
    /// "5시간 12%"
    case numbers
    /// 가장 많이 찬 한도 하나만, 숫자로 ("주간 61%")
    case tightest
}

/// 한도 여러 개를 나란히
private struct LimitGauges: View {
    let windows: [UsageWindow]
    let density: LimitsDensity

    var body: some View {
        ForEach(density == .tightest ? [windows.tightest(at: Date())].compactMap { $0 } : windows) { window in
            LimitGauge(window: window, hasBar: density == .bars)
        }
    }
}

/// Codex 계정이 하나일 때: 5시간 · 주간 한도 막대와 초기화까지 남은 시간
private struct CodexUsageCard: View {
    let usage: CodexUsage
    let isWide: Bool
    let density: LimitsDensity
    /// 기본 폴더가 아니면 계정 이름 ("account2")
    var name: String?

    var body: some View {
        HStack(spacing: 10) {
            UsageCardTitle(kind: .codex, title: "Codex", detail: name ?? usage.plan)
            if isWide {
                ForEach(usage.windows) { AccountUsageBar(window: $0).agentsFrame(width: 124) }
            } else {
                HStack(spacing: 8) { LimitGauges(windows: usage.windows, density: density) }
            }
        }
        .padding(.horizontal, 10)
        .frame(maxHeight: .infinity)
        .background(AgentsStyle.cardFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .help("Codex\(name.map { " · \($0)" } ?? "") 사용 한도 · \(AgentsStyle.ago(usage.updatedAt)) 확인")
    }
}

/// 작은 한도 한 칸: "5시간 ▬▬ 12%". 초기화 시각은 마우스를 올리면 보인다
private struct LimitGauge: View {
    let window: UsageWindow
    let hasBar: Bool

    var body: some View {
        let now = Date()
        let percent = window.percent(at: now)
        HStack(spacing: 4) {
            Text(AgentsStyle.windowName(window))
                .agentsFont(size: 9.5)
                .foregroundStyle(.secondary)
                .fixedSize()
            // 줄마다 이름 길이가 달라도 막대와 숫자는 칸 오른쪽에 맞춘다
            Spacer(minLength: 0)
            if hasBar {
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.1))
                    if let percent {
                        Capsule().fill(AgentsStyle.usageColor(percent))
                            .frame(width: max(30 * min(percent / 100, 1), 2))
                    }
                }
                .frame(width: 30, height: 3)
            }
            Text(AgentsStyle.percent(percent))
                .agentsFont(size: 10.5, weight: .semibold)
                .monospacedDigit()
                .foregroundStyle(numberColor(percent))
                .fixedSize()
                .agentsFrame(width: hasBar ? 28 : nil, alignment: .trailing)
        }
        .help(help(now: now, isKnown: percent != nil))
    }

    /// 막대가 없으면 많이 찬 한도를 숫자 색으로 알린다
    private func numberColor(_ percent: Double?) -> Color {
        guard let percent else { return .white.opacity(0.45) }
        return hasBar || percent < 50 ? .white : AgentsStyle.usageColor(percent)
    }

    private func help(now: Date, isKnown: Bool) -> String {
        let name = AgentsStyle.windowName(window)
        guard isKnown else { return "\(name) 한도 · 초기화됨 · 그 뒤 사용량은 아직 확인 못 함" }
        guard let resetsAt = window.resetsAt else { return "\(name) 한도" }
        return "\(name) 한도 · \(AgentsStyle.until(resetsAt, now: now)) 초기화"
    }
}

/// 에이전트 하나의 계정별 한도: 계정 하나에 한 줄. 두 줄이 넘으면 카드 안에서 아래로 스크롤한다
private struct AccountLimitsCard: View {
    struct Row: Identifiable {
        var id: String
        /// 계정 이름 (기본 계정 하나뿐이면 nil)
        var name: String?
        var windows: [UsageWindow]
        /// 한도가 없을 때 보일 글자와 설명
        var emptyText = "한도 정보 없음"
        var emptyHelp: String
    }

    let kind: AgentKind
    let title: String
    let detail: String?
    let rows: [Row]
    let help: String
    let density: LimitsDensity

    /// 이 줄 수까지는 스크롤 없이 보인다 (사용량 줄 높이에 두 줄이 들어간다)
    private static let visibleRows = 2

    var body: some View {
        HStack(spacing: 10) {
            UsageCardTitle(kind: kind, title: title, detail: detail)
            if rows.count > Self.visibleRows {
                ScrollView(.vertical, showsIndicators: false) { grid.padding(.vertical, 4) }
                    .fixedSize(horizontal: true, vertical: false)
            } else {
                grid
            }
        }
        .padding(.horizontal, 10)
        .frame(maxHeight: .infinity)
        .background(AgentsStyle.cardFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .help(help)
    }

    private var grid: some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 3) {
            ForEach(rows) { row in
                GridRow {
                    if let name = row.name {
                        Text(name)
                            .agentsFont(size: 9.5)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .fixedSize()
                    }
                    if row.windows.isEmpty {
                        Text(row.emptyText)
                            .agentsFont(size: 9.5)
                            .foregroundStyle(.tertiary)
                            .fixedSize()
                            .gridCellColumns(density == .tightest ? 1 : 2)
                            .help(row.emptyHelp)
                    } else {
                        LimitGauges(windows: row.windows, density: density)
                    }
                }
            }
        }
    }
}

/// Codex 계정이 여럿일 때: 계정마다 5시간 · 주간 (무료 요금제는 30일) 한도
private struct CodexLimitsCard: View {
    let accounts: [CodexAccountUsage]
    let density: LimitsDensity

    var body: some View {
        AccountLimitsCard(
            kind: .codex, title: "Codex", detail: accounts.count > 1 ? "계정 \(accounts.count)개" : nil,
            rows: accounts.map { account in
                .init(id: account.home, name: AgentsStyle.accountName(account.account), windows: account.windows,
                      emptyText: account.isSignedOut ? "로그인 필요" : "한도 정보 없음",
                      emptyHelp: account.isSignedOut ? AgentsStyle.signInHelp(.codex, dir: account.home) : "이 계정의 Codex 사용 기록 없음")
            },
            help: (["Codex 사용 한도"] + accounts.map { account in
                ([AgentsStyle.accountName(account.account), account.plan] + [account.usage.map { "\(AgentsStyle.ago($0.updatedAt)) 확인" }])
                    .compactMap { $0 }.joined(separator: " · ")
            }).joined(separator: "\n"),
            density: density)
    }
}

/// Antigravity CLI: 모델 묶음(Gemini, Claude · GPT)마다 한 줄
private struct AntigravityLimitsCard: View {
    let usage: AntigravityUsage
    let density: LimitsDensity

    var body: some View {
        AccountLimitsCard(
            kind: .antigravity, title: "Antigravity", detail: nil,
            rows: usage.groups.map { group in
                .init(id: group.name, name: AntigravityQuota.shortName(group.name), windows: group.windows,
                      emptyHelp: "agy usage 결과에 한도 없음")
            },
            help: (["Antigravity 사용 한도", usage.email, "\(AgentsStyle.ago(usage.updatedAt)) 확인"].compactMap { $0 })
                .joined(separator: "\n"),
            density: density)
    }
}

/// Claude 계정마다 구독의 5시간 · 주간 한도 (계정 하나에 한 줄). 모델별 한도는 설명과 계정 화면에
private struct ClaudeLimitsCard: View {
    let accounts: [ClaudeUsage]
    let density: LimitsDensity

    var body: some View {
        AccountLimitsCard(
            kind: .claude, title: "Claude", detail: "구독",
            rows: accounts.map { account in
                .init(id: account.account,
                      name: accounts.count > 1 || account.account != ".claude" ? AgentsStyle.accountName(account.account) : nil,
                      windows: account.limits.accountWide,
                      emptyText: account.isSignedOut ? "로그인 필요" : "한도 정보 없음",
                      emptyHelp: account.isSignedOut ? AgentsStyle.signInHelp(.claude, dir: account.configDir) : "Claude Code에서 한도를 받지 못함")
            },
            help: help, density: density)
    }

    private var help: String {
        let lines = accounts.compactMap { account -> String? in
            guard let date = account.limitsUpdatedAt, !account.limits.isEmpty else { return nil }
            return "\(AgentsStyle.accountName(account.account)): \(AgentsStyle.limitSummary(account.limits)) · \(AgentsStyle.ago(date)) 확인"
        }
        return (["Claude 구독 한도"] + lines).joined(separator: "\n")
    }
}

/// Claude 계정마다 오늘 쓴 토큰을 API 가격으로 셈한 비용과 지금 5시간 구간 비용. 구독이면 실제로 청구되는 돈이 아니다
private struct ClaudeUsageCard: View {
    let accounts: [ClaudeUsage]
    let compact: Bool

    var body: some View {
        HStack(spacing: 12) {
            UsageCardTitle(kind: .claude, title: "Claude", detail: "API 환산")
            ForEach(accounts, id: \.account) { account in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        if accounts.count > 1 || account.account != ".claude" {
                            Text(AgentsStyle.accountName(account.account))
                                .agentsFont(size: 9.5)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Text(AgentsStyle.cost(account.todayCostUSD))
                            .agentsFont(size: 11, weight: .semibold)
                            .monospacedDigit()
                        if !compact {
                            Text(AgentsStyle.tokens(account.todayTokens))
                                .agentsFont(size: 9.5)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                    .fixedSize()
                    Text(blockText(account))
                        .agentsFont(size: 9)
                        .foregroundStyle(.tertiary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                }
                .help(help(account))
            }
        }
        .padding(.horizontal, 10)
        .frame(maxHeight: .infinity)
        .background(AgentsStyle.cardFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func blockText(_ account: ClaudeUsage) -> String {
        guard account.blockCostUSD > 0 || account.blockEndsAt != nil else { return "5시간 구간 없음" }
        var text = "5시간 \(AgentsStyle.cost(account.blockCostUSD))"
        if !compact, let end = account.blockEndsAt, end > Date() { text += " · \(AgentsStyle.until(end))" }
        return text
    }

    private func help(_ account: ClaudeUsage) -> String {
        var lines = ["\(AgentsStyle.accountName(account.account)): 오늘 \(AgentsStyle.cost(account.todayCostUSD)) · 토큰 \(AgentsStyle.tokens(account.todayTokens))",
                     "API 가격 환산 · 구독 요금제는 청구되지 않음"]
        lines.append("지금 5시간 구간 \(AgentsStyle.cost(account.blockCostUSD))")
        if let end = account.blockEndsAt, end > Date() { lines.append("구간 \(AgentsStyle.until(end)) 종료") }
        return lines.joined(separator: "\n")
    }
}

/// 메모리에 올라온 로컬 모델: 모델 하나에 한 줄 ("Ollama  qwen3:8b  5.2GB"). 두 줄이 넘으면 아래로 스크롤
private struct LocalModelsCard: View {
    let servers: [LocalModelServer]
    /// 제목과 모델 수 · 메모리 합만
    var compact = false

    private var rows: [(server: String, model: LocalModel)] {
        servers.flatMap { server in server.models.map { (server.kind.displayName, $0) } }
    }

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text("로컬")
                    .agentsFont(size: 10, weight: .semibold)
                    .foregroundStyle(AgentsStyle.localColor)
                Text(compact ? summary : "모델 \(rows.count)개")
                    .agentsFont(size: 9)
                    .foregroundStyle(.tertiary)
            }
            .lineLimit(1)
            .fixedSize()
            if compact {
                EmptyView()
            } else if rows.count > 2 {
                ScrollView(.vertical, showsIndicators: false) { grid.padding(.vertical, 4) }
                    .fixedSize(horizontal: true, vertical: false)
            } else {
                grid
            }
        }
        .padding(.horizontal, 10)
        .frame(maxHeight: .infinity)
        .background(AgentsStyle.cardFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .help(rows.map { row in
            "\(row.server) · \(row.model.name)" + (row.model.memoryBytes.map { " · \(AgentsStyle.bytes($0))" } ?? "")
        }.joined(separator: "\n"))
    }

    /// "모델 2개 · 9.4GB"
    private var summary: String {
        let total = rows.compactMap(\.model.memoryBytes).reduce(0, +)
        return "모델 \(rows.count)개" + (total > 0 ? " · \(AgentsStyle.bytes(total))" : "")
    }

    private var grid: some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 3) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                GridRow {
                    Text(row.server)
                        .agentsFont(size: 9.5)
                        .foregroundStyle(.secondary)
                    // 긴 이름은 앞부분만 (카드가 사용량 줄을 다 차지하지 않게)
                    Text(row.model.name.count > 26 ? row.model.name.prefix(25) + "…" : row.model.name)
                        .agentsFont(size: 10.5, weight: .semibold)
                    Text(row.model.memoryBytes.map(AgentsStyle.bytes) ?? "")
                        .agentsFont(size: 10)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .lineLimit(1)
                .fixedSize()
            }
        }
    }
}

private struct UsageCardTitle: View {
    let kind: AgentKind
    let title: String
    let detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .agentsFont(size: 10, weight: .semibold)
                .foregroundStyle(AgentsStyle.color(kind))
            if let detail {
                Text(detail)
                    .agentsFont(size: 9)
                    .foregroundStyle(.tertiary)
            }
        }
        .lineLimit(1)
        .fixedSize()
    }
}
