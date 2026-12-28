import Foundation

/// Codex 한도(5시간 · 주간, 무료 요금제는 30일)를 그 계정의 Codex에 묻는다: `codex app-server`(stdio, 줄마다 JSON-RPC)의 account/rateLimits/read.
/// 모델은 부르지 않고, 로그인 토큰은 Codex만 다룬다. 세션 기록(`CodexRollouts`)의 한도는 이 맥의 Codex를 마지막으로 쓴 때 값이라,
/// ChatGPT 앱 · 웹 · 다른 기기에서 쓴 만큼과 그 뒤의 초기화는 물어야 안다. 0.7초, CPU 0.1초쯤 (codex-cli 0.178, 12/23 확인)
enum CodexLimitsQuery {
    private static let answerID = 1
    /// 플러그인은 끄고 띄운다: 켜 두면 물을 때마다 플러그인 저장소의 새 버전을 확인하고(git ls-remote) 받아 온다. 한도 답은 똑같다
    static let arguments = ["--disable", "plugins", "app-server"]

    static func ask(executable: String, codexHome: String) -> LimitSnapshot? {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        let requests: [[String: Any]] = [
            ["id": 0, "method": "initialize", "params": ["clientInfo": ["name": "cheoma", "title": "Cheoma", "version": version]]],
            ["method": "initialized"],
            ["id": answerID, "method": "account/rateLimits/read"],
        ]
        return AgentCommandRunner.ask(executable, arguments, requests: requests,
                                      environment: environment(executable: executable, codexHome: codexHome), timeout: 15) {
            // 사이에 오는 알림과 요청에는 method가 있다
            ($0["id"] as? NSNumber)?.intValue == answerID && $0["method"] == nil
        }
        .flatMap { snapshot($0, date: Date()) }
    }

    /// 그 폴더의 로그인으로 묻게 한다. 물려받은 Codex 세션의 변수는 빼고, 회사 망에서 쓰는 인증서 설정은 둔다
    static func environment(executable: String, codexHome: String, base: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        let inherited = base.filter { !$0.key.hasPrefix("CODEX_") || $0.key == "CODEX_CA_CERTIFICATE" }
        return AgentCommandRunner.environment(for: executable, base: inherited).merging(["CODEX_HOME": codexHome]) { _, new in new }
    }

    /// 답 → 한도. 로그인해야 한다는 오류도 답이다. 못 물은 것(네트워크 등)이면 nil
    static func snapshot(_ answer: [String: Any], date: Date) -> LimitSnapshot? {
        if let error = answer["error"] as? [String: Any] {
            return needsSignIn(error["message"] as? String ?? "") ? LimitSnapshot(windows: [], isSignedOut: true, date: date) : nil
        }
        guard let result = answer["result"] as? [String: Any],
              let limits = (result["rateLimitsByLimitId"] as? [String: Any])?["codex"] as? [String: Any]
                ?? result["rateLimits"] as? [String: Any] else { return nil }
        let windows = ["primary", "secondary"].compactMap { key -> UsageWindow? in
            guard let window = limits[key] as? [String: Any], let used = (window["usedPercent"] as? NSNumber)?.doubleValue else { return nil }
            return UsageWindow(usedPercent: used, windowMinutes: (window["windowDurationMins"] as? NSNumber)?.intValue ?? 0,
                               resetsAt: (window["resetsAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) })
        }
        return LimitSnapshot(windows: windows, plan: limits["planType"] as? String, date: date)
    }

    /// 로그인이 없거나("codex account authentication required to read rate limits") 서버가 그 로그인을 거절했다
    /// ("failed to fetch codex rate limits: GET … failed: 401 Unauthorized; …": 다른 곳에서 로그아웃한 token_revoked 등)
    private static func needsSignIn(_ message: String) -> Bool {
        message.contains("authentication required") || message.contains(" failed: 401 ")
    }
}
