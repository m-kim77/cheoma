import Foundation

/// Claude 구독 한도(5시간 · 주간 · 모델별 주간)를 그 계정의 Claude Code에 묻는다. 모델은 부르지 않고, 로그인 토큰은 Claude Code만 다룬다.
///
/// 상태 줄(`ClaudeStatusLine`)은 터미널 세션에서만 돌고, `.claude.json`의 cachedUsageUtilization은 누가 물었을 때만 새로 적힌다.
/// 그래서 데스크톱 앱에서 쓴 만큼은 물어야 안다. `claude -p --input-format stream-json`이 받는 제어 요청 get_usage를 보낸다
/// (`skip_behaviors`: 며칠 치 기록을 훑는 "What's contributing" 부분을 뺀다). 0.4초, CPU 0.2초쯤 (2.1.353, 12/23 확인).
/// - 훅 · 플러그인 · MCP가 따라 돌지 않게 사용자 설정을 읽지 않고, 대화 기록도 남기지 않는다
enum ClaudeLimitsQuery {
    private static let arguments = ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
                                    "--no-session-persistence", "--strict-mcp-config", "--setting-sources", ""]
    private static var request: [String: Any] {
        ["type": "control_request", "request_id": "usage", "request": ["subtype": "get_usage", "skip_behaviors": true]]
    }

    static func ask(executable: String, configDir: String) -> LimitSnapshot? {
        let environment = environment(executable: executable, configDir: configDir, settings: settingsEnvironment(configDir: configDir))
        // 필수가 아닌 통신을 꺼 둔 사용자에게는 묻지 않는다 (물어도 서버 대신 저장해 둔 옛 값으로 답한다)
        guard !isOn(environment["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"]) else { return nil }
        return AgentCommandRunner.ask(executable, arguments, requests: [request], environment: environment, timeout: 20) {
            $0["type"] as? String == "control_response"
        }
        .flatMap { snapshot($0, date: Date()) }
    }

    /// 사용자 설정을 읽지 않고 띄우지만 지켜야 하는 것: 프록시 · 인증서, 그리고 사용자가 꺼 둔 통신
    private static let keptKeys: Set<String> = [
        "HTTPS_PROXY", "HTTP_PROXY", "NO_PROXY", "ALL_PROXY", "https_proxy", "http_proxy", "no_proxy", "all_proxy",
        "NODE_EXTRA_CA_CERTS", "CLAUDE_CODE_CERT_STORE", "CLAUDE_CODE_CLIENT_CERT", "CLAUDE_CODE_CLIENT_KEY", "CLAUDE_CODE_CLIENT_KEY_PASSPHRASE",
        "DISABLE_TELEMETRY", "DISABLE_ERROR_REPORTING", "DISABLE_AUTOUPDATER", "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC",
    ]

    /// 그 폴더의 구독 로그인으로 묻게 한다. 기본 폴더(~/.claude)에는 CLAUDE_CONFIG_DIR를 붙이지 않는다 (`AgentResume.isDefault`).
    /// 물려받은 API 키나 다른 Claude Code 세션의 변수가 있으면 그쪽으로 답하므로 뺀다. settings: 그 폴더 settings.json의 env
    static func environment(executable: String, configDir: String, settings: [String: String] = [:],
                            base: [String: String] = ProcessInfo.processInfo.environment, home: String = NSHomeDirectory()) -> [String: String] {
        let inherited = base.filter { keptKeys.contains($0.key) || !$0.key.hasPrefix("CLAUDE") && !$0.key.hasPrefix("ANTHROPIC_") }
            .merging(settings.filter { keptKeys.contains($0.key) }) { _, new in new }
        let environment = AgentCommandRunner.environment(for: executable, base: inherited, home: home)
        if AgentResume.isDefault(configDir: configDir, home: home) { return environment }
        return environment.merging(["CLAUDE_CONFIG_DIR": configDir]) { _, new in new }
    }

    /// Claude Code 설정의 env ({"HTTPS_PROXY": "…", "DISABLE_TELEMETRY": 1})
    static func settingsEnvironment(configDir: String) -> [String: String] {
        guard let data = FileManager.default.contents(atPath: configDir + "/settings.json"),
              let settings = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let environment = settings["env"] as? [String: Any] else { return [:] }
        return environment.mapValues { "\($0)" }
    }

    static func isOn(_ value: String?) -> Bool {
        value.map { !["", "0", "false", "no", "off"].contains($0.lowercased()) } ?? false
    }

    /// 제어 요청의 답 → 한도. 못 물은 것(모르는 요청이라는 예전 CLI, 서버에서 못 받음)이면 nil
    static func snapshot(_ answer: [String: Any], date: Date) -> LimitSnapshot? {
        guard let response = answer["response"] as? [String: Any], response["subtype"] as? String == "success",
              let body = response["response"] as? [String: Any] else { return nil }
        if let limits = body["rate_limits"] as? [String: Any] { return LimitSnapshot(windows: windows(limits), date: date) }
        guard body["rate_limits_available"] as? Bool == false else { return nil }
        return LimitSnapshot(windows: [], isSignedOut: true, date: date)
    }

    /// 서버가 주는 한도 → 구간들. `limits` 목록(모델별 한도까지)이 없으면 five_hour · seven_day만.
    /// 소수 값(_precise)도 오지만 Claude가 자기 화면에 쓰는 정수(올림한 값)를 쓴다. 3.4%를 반올림하면 /usage의 4%와 1 어긋난다.
    /// `.claude.json`의 cachedUsageUtilization.utilization도 같은 모양이다
    static func windows(_ limits: [String: Any]) -> [UsageWindow] {
        let rows = (limits["limits"] as? [[String: Any]] ?? []).compactMap(window)
        if !rows.isEmpty { return rows.sortedForDisplay() }
        return [("five_hour", 300), ("seven_day", 10_080)].compactMap { key, minutes in
            guard let value = limits[key] as? [String: Any],
                  let used = number(value["utilization"]) ?? number(value["utilization_precise"]) else { return nil }
            return UsageWindow(usedPercent: used, windowMinutes: minutes, resetsAt: resetDate(value))
        }
    }

    private static func window(_ row: [String: Any]) -> UsageWindow? {
        guard let used = number(row["percent"]) ?? number(row["percent_precise"]) else { return nil }
        switch row["kind"] as? String {
        case "session":
            return UsageWindow(usedPercent: used, windowMinutes: 300, resetsAt: resetDate(row))
        case "weekly_all":
            return UsageWindow(usedPercent: used, windowMinutes: 10_080, resetsAt: resetDate(row))
        case "weekly_scoped":
            // 모델 하나(또는 쓰는 곳 하나)에만 걸린 주간 한도
            let scope = row["scope"] as? [String: Any]
            let name = ["model", "surface"].lazy.compactMap { (scope?[$0] as? [String: Any])?["display_name"] as? String }.first
            return name.map { UsageWindow(usedPercent: used, windowMinutes: 10_080, resetsAt: resetDate(row), scope: $0) }
        default:
            return nil
        }
    }

    private static func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }
    private static func resetDate(_ row: [String: Any]) -> Date? { (row["resets_at"] as? String).flatMap(AgentAccounts.date) }
}
