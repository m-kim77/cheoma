import Foundation

/// 계정 한도를 언제 CLI에 물을지. 묻는 일은 뒤에서 하고 답이 오면 알린다. 어느 CLI도 모델은 부르지 않는다.
/// 파일에 남은 한도는 이 맥의 터미널에서 마지막으로 쓴 때 값이라, 데스크톱 앱 · 웹 · 다른 기기에서 쓴 만큼은 이렇게 물어야 안다.
/// 한도가 화면에 보이는 동안만 묻는다. agy만 답이 5초 넘게 걸려서, 탭을 잠깐 열어 볼 때도 새 값이 보이게 닫혀 있을 때 받아 둔다:
/// 처음 한 번, 그 뒤로는 agy를 쓴 뒤에만. agy는 물을 때마다 연결된 MCP 서버까지 켜고 그걸 끄는 설정이 없다 (1.6.4, 12/28 확인)
@MainActor
final class AgentLimitsPoller {
    /// 물을 계정 하나
    struct Source: Hashable, Sendable {
        var kind: AgentKind
        /// Claude 설정 폴더 · CODEX_HOME 전체 경로. Antigravity는 계정이 하나라 비워 둔다
        var dir = ""
    }

    enum Answer: Sendable {
        case account(LimitSnapshot)
        case antigravity(AntigravityUsage)
    }

    /// 폴더 경로 → 마지막으로 받은 한도
    private(set) var accounts: [String: LimitSnapshot] = [:]
    private(set) var antigravity: AntigravityUsage?
    /// 새 답을 받았다
    var onChange: (() -> Void)?

    private let ask: @Sendable (Source) -> Answer?
    private var askedAt: [Source: Date] = [:]
    /// 답을 기다리는 계정
    private(set) var asking = Set<Source>()

    init(ask: @escaping @Sendable (Source) -> Answer? = AgentLimitsPoller.askCLI) {
        self.ask = ask
    }

    /// 보이는 동안 다시 묻는 간격
    static let interval: TimeInterval = 60
    /// 받아 둔 값이 있을 때 agy에 다시 묻는 간격
    static let antigravityInterval: TimeInterval = 300
    /// 닫혀 있는 동안 agy를 쓰고 있을 때 다시 묻는 간격
    static let antigravityHiddenInterval: TimeInterval = 900

    /// 물을 때가 된 계정에 묻는다. sources에 없는 계정(숨긴 에이전트, 지운 폴더)의 값은 버리고, 돌아오면 처음처럼 묻는다.
    /// antigravityUsedAt: 이 맥에서 agy를 마지막으로 쓴 때
    func refresh(_ sources: [Source], isVisible: Bool, antigravityUsedAt: Date? = nil, now: Date = Date()) {
        accounts = accounts.filter { dir, _ in sources.contains { $0.dir == dir } }
        if !sources.contains(where: { $0.kind == .antigravity }) { antigravity = nil }
        askedAt = askedAt.filter { source, _ in sources.contains(source) }
        for source in sources where !asking.contains(source) && isDue(source, isVisible: isVisible, usedAt: antigravityUsedAt, now: now) {
            askedAt[source] = now
            start(source)
        }
    }

    private func isDue(_ source: Source, isVisible: Bool, usedAt: Date?, now: Date) -> Bool {
        let last = askedAt[source]
        let elapsed = last.map { now.timeIntervalSince($0) } ?? .infinity
        switch source.kind {
        case .claude, .codex:
            return isVisible && elapsed >= Self.interval
        case .antigravity where isVisible:
            return elapsed >= (antigravity == nil ? Self.interval : Self.antigravityInterval)
        case .antigravity:
            guard let last else { return true }
            return elapsed >= Self.antigravityHiddenInterval && (usedAt ?? .distantPast) > last
        default:
            return false
        }
    }

    private func start(_ source: Source) {
        asking.insert(source)
        DispatchQueue.global(qos: .utility).async { [weak self, ask] in
            let answer = ask(source)
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.receive(answer, from: source) }
            }
        }
    }

    /// 못 물었으면(nil) 알던 값을 그대로 둔다. 초기화 시각이 지나면 화면이 스스로 모른다고 보여준다
    private func receive(_ answer: Answer?, from source: Source) {
        asking.remove(source)
        switch answer {
        case .account(let snapshot): accounts = accounts.merging([source.dir: snapshot]) { _, new in new }
        case .antigravity(let usage): antigravity = usage
        case nil: return
        }
        onChange?()
    }

    /// 설치된 CLI에 묻는다 (백그라운드 큐에서 부른다)
    @Sendable nonisolated static func askCLI(_ source: Source) -> Answer? {
        guard let executable = AgentStore.executablePath(source.kind) else { return nil }
        switch source.kind {
        case .claude: return ClaudeLimitsQuery.ask(executable: executable, configDir: source.dir).map(Answer.account)
        case .codex: return CodexLimitsQuery.ask(executable: executable, codexHome: source.dir).map(Answer.account)
        case .antigravity: return AntigravityQuota.read(executable: executable).map(Answer.antigravity)
        default: return nil
        }
    }
}
