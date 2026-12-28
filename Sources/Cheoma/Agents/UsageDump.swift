import Foundation

/// `Cheoma --usage`: 에이전트 사용량과 최근 세션, 훅 설치 상태를 출력한다 (개발용).
/// 두 번 읽어서 처음(전부 읽기)과 다음(바뀐 것만)의 시간을 같이 찍는다. 두 번째에는 CLI에 물은 한도를 합친다 (앱과 같은 길)
enum UsageDump {
    static func run() {
        let reader = AgentUsageReader()
        var start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let recorded = reader.read()
        let first = Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start) / 1e6
        let answers = ask(recorded.claude.map { .init(kind: .claude, dir: $0.configDir) } + recorded.codex.map { .init(kind: .codex, dir: $0.home) }
                          + [.init(kind: .antigravity)])
        start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let usage = reader.read(live: answers.accounts)
        let second = Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start) / 1e6
        print(String(format: "읽는 데 처음 %.1fms, 다음 %.1fms", first, second))

        print("\nCodex")
        if usage.codex.isEmpty { print("  기록 없음") }
        for item in usage.codex {
            print("  \(item.account)  \(item.home)")
            if let account = item.login {
                print("    로그인 \(account.mode ?? "-") · \(account.email ?? "-") · \(account.plan ?? "-")")
            }
            guard let codex = item.usage else {
                print("    \(item.isSignedOut ? "로그인 필요" : "한도 기록 없음")")
                continue
            }
            print("    요금제 \(codex.plan ?? "?") · \(ago(codex.updatedAt)) 확인")
            printLimits(codex.windows)
        }

        print("\nAntigravity")
        if let antigravity = answers.antigravity {
            print("  계정 \(antigravity.email ?? "-")")
            for group in antigravity.groups {
                print("  \(AntigravityQuota.shortName(group.name))")
                printLimits(group.windows)
            }
        } else {
            print("  한도 정보 없음")
        }

        print("\n로컬 모델")
        if usage.local.isEmpty { print("  켜진 서버 없음") }
        for server in usage.local {
            let state = server.isServerOff ? "앱만 켜짐 · API 서버 꺼짐" : (server.address ?? "-")
            print("  \(server.kind.displayName)  \(state)  모델 \(server.models.count)개")
            for model in server.models {
                let memory = model.memoryBytes.map { String(format: "%.1fGB", Double($0) / 1e9) } ?? "-"
                print("    \(model.name)  \(model.detail ?? "")  메모리 \(memory)  컨텍스트 \(model.contextLength.map(String.init) ?? "-")"
                      + (model.expiresAt.map { "  \(date($0))에 내려감" } ?? ""))
            }
        }

        print("\nClaude Code")
        if usage.claude.isEmpty { print("  기록 없음") }
        for account in usage.claude {
            print(String(format: "  %@  오늘 $%.2f · %@ 토큰", account.account, account.todayCostUSD, tokens(account.todayTokens)))
            print("    계정 \(account.email ?? "-") · 요금제 \(account.plan ?? "-") · \(account.limitsUpdatedAt.map { "\(ago($0)) 확인" } ?? "확인 못 함")"
                  + (account.isSignedOut ? " · 로그인 필요" : ""))
            if let started = account.blockStartedAt, let ends = account.blockEndsAt {
                print(String(format: "    5시간 구간 $%.2f (%@ ~ %@)", account.blockCostUSD, date(started), date(ends)))
            }
            printLimits(account.limits)
        }

        print("\n최근 세션 \(usage.recentSessions.count)개")
        for session in usage.recentSessions.prefix(12) {
            let cost = session.costUSD.map { String(format: " · $%.2f", $0) } ?? ""
            let done = session.isTurnComplete.map { $0 ? " · 끝남" : " · 진행 중" } ?? ""
            print("  \(session.kind.rawValue)  \(ago(session.lastActivity))\(cost)\(done)  \(session.cwd ?? "?")")
            if let title = session.title { print("      제목 \(title)") }
            if let message = session.lastMessage { print("      마지막 \(message.prefix(100))") }
        }

        print("\n훅")
        let status = HookInstaller.status()
        for target in status.claude {
            print("  Claude \(target.configDir.path): \(target.isInstalled ? "설치됨" : "없음")")
        }
        print("  Codex: \(status.codex)")
    }

    private typealias Source = AgentLimitsPoller.Source

    /// 계정마다 CLI에 한꺼번에 묻고 걸린 시간을 찍는다
    private static func ask(_ sources: [Source]) -> (accounts: [String: LimitSnapshot], antigravity: AntigravityUsage?) {
        final class Answers: @unchecked Sendable {
            let lock = NSLock()
            var list: [(source: Source, answer: AgentLimitsPoller.Answer?, seconds: Double)] = []
        }
        let answers = Answers()
        DispatchQueue.concurrentPerform(iterations: sources.count) { index in
            let start = Date()
            let answer = AgentLimitsPoller.askCLI(sources[index])
            answers.lock.withLock { answers.list.append((sources[index], answer, Date().timeIntervalSince(start))) }
        }
        print("CLI에 물음")
        var accounts: [String: LimitSnapshot] = [:]
        var antigravity: AntigravityUsage?
        for (source, answer, seconds) in answers.list.sorted(by: { $0.seconds < $1.seconds }) {
            let name = "\(source.kind.command) \(source.dir.isEmpty ? "" : URL(fileURLWithPath: source.dir).lastPathComponent)"
            print(String(format: "  %@  %.2f초  %@", name, seconds, answer == nil ? "답 없음" : "받음"))
            switch answer {
            case .account(let snapshot): accounts[source.dir] = snapshot
            case .antigravity(let usage): antigravity = usage
            case nil: break
            }
        }
        return (accounts, antigravity)
    }

    private static func printLimits(_ windows: [UsageWindow]) {
        for window in windows {
            let reset = window.resetsAt.map { " · \(date($0)) 초기화\($0 <= Date() ? "됨" : "")" } ?? ""
            print("    \(AgentsStyle.windowName(window)) \(AgentsStyle.percent(window.percent(at: Date())))\(reset)")
        }
    }

    private static func ago(_ date: Date) -> String {
        let seconds = Int(Date().timeIntervalSince(date))
        if seconds < 60 { return "\(seconds)초 전" }
        if seconds < 3_600 { return "\(seconds / 60)분 전" }
        if seconds < 86_400 { return "\(seconds / 3_600)시간 전" }
        return "\(seconds / 86_400)일 전"
    }

    private static func date(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "M/d HH:mm"
        return formatter.string(from: date)
    }

    private static func tokens(_ count: Int) -> String {
        count >= 1_000_000 ? String(format: "%.1fM", Double(count) / 1e6) : String(format: "%.0fk", Double(count) / 1e3)
    }
}
