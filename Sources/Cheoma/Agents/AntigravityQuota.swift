import Foundation

/// Antigravity CLI(agy) 계정의 한도. 모델 묶음(Gemini, Claude · GPT)마다 5시간 · 주간 한도가 따로 있다
struct AntigravityUsage: Equatable, Sendable {
    struct Group: Equatable, Sendable {
        /// "Gemini Models", "Claude and GPT models"
        var name: String
        var windows: [UsageWindow]
    }

    var email: String?
    var groups: [Group]
    var updatedAt: Date
}

/// `agy usage --json`으로 한도를 묻는다 (agy 1.5.22부터, 문서에 스크립트용으로 적혀 있다). 모델을 부르지 않고 대화도 만들지 않는다.
/// agy가 한도를 파일에 남기지 않아서 이렇게 묻는다. 한 번에 5~7초, CPU 0.8초쯤. 그동안 연결된 MCP 서버도 같이 뜬다 (1.6.4, 12/28 확인)
enum AntigravityQuota {
    static func read(executable: String) -> AntigravityUsage? {
        // agy는 띄울 때마다 자기 로그 폴더에 파일을 하나 만든다. 우리가 부른 것은 임시 파일로 돌리고 지운다.
        // 로그인한 계정의 이메일은 답에 없고 이 로그에만 있다. 묻는 중에 앱이 꺼져 남아도 다음에 지워지게 늘 같은 이름을 쓴다
        let folder = FileManager.default.temporaryDirectory
        let log = folder.appendingPathComponent("cheoma-agy.log")
        try? FileManager.default.removeItem(at: log)
        defer { try? FileManager.default.removeItem(at: log) }
        guard let result = try? AgentCommandRunner.run(executable, ["--log-file", log.path, "usage", "--json"],
                                                       environment: environment(executable: executable), directory: folder, timeout: 30),
              result.status == 0, let groups = parse(Data(result.output.utf8)) else { return nil }
        let email = (try? String(contentsOf: log, encoding: .utf8)).flatMap(email(inLog:))
        return AntigravityUsage(email: email, groups: groups, updatedAt: Date())
    }

    /// agy는 뜰 때 새 버전이 있으면 스스로 업데이트한다. 한도를 물었다고 업데이트되지 않게 끈다 (직접 켠 agy는 그대로 업데이트된다)
    static func environment(executable: String, base: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        AgentCommandRunner.environment(for: executable, base: base).merging(["AGY_CLI_DISABLE_AUTO_UPDATE": "true"]) { _, new in new }
    }

    /// command.data.groups[].buckets[]: window("weekly", "5h" …), remaining_fraction, reset_time (안 쓴 구간에는 없다)
    static func parse(_ data: Data) -> [AntigravityUsage.Group]? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let command = json["command"] as? [String: Any], let body = command["data"] as? [String: Any],
              let groups = body["groups"] as? [[String: Any]] else { return nil }
        let formatter = ISO8601DateFormatter()
        return groups.map { group in
            let buckets = group["buckets"] as? [[String: Any]] ?? []
            let windows = buckets.compactMap { bucket -> UsageWindow? in
                guard let remaining = (bucket["remaining_fraction"] as? NSNumber)?.doubleValue else { return nil }
                return UsageWindow(usedPercent: max(0, min(100, (1 - remaining) * 100)),
                                   windowMinutes: minutes(bucket["window"] as? String),
                                   resetsAt: (bucket["reset_time"] as? String).flatMap(formatter.date(from:)))
            }
            return AntigravityUsage.Group(name: group["name"] as? String ?? "?", windows: windows.sortedForDisplay())
        }
    }

    /// "weekly" → 10080분, "5h" → 300분
    static func minutes(_ window: String?) -> Int {
        switch window?.lowercased() {
        case "weekly": 10_080
        case "daily": 1_440
        case "hourly": 60
        case let value? where value.hasSuffix("h"): Int(value.dropLast()).map { min(max($0, 0), 10_000) * 60 } ?? 0
        default: 0
        }
    }

    /// "Gemini Models" → "Gemini", "Claude and GPT models" → "Claude · GPT"
    static func shortName(_ group: String) -> String {
        var name = group.replacingOccurrences(of: " models", with: "", options: .caseInsensitive)
        name = name.replacingOccurrences(of: " and ", with: " · ")
        return name
    }

    /// 로그인한 계정: agy 로그의 "applyAuthResult: email=…"
    static func email(inLog text: String) -> String? {
        guard let range = text.range(of: "email=", options: .backwards) else { return nil }
        let email = text[range.upperBound...].prefix { $0 != "," && !$0.isWhitespace }
        return email.isEmpty ? nil : String(email)
    }
}
