import Foundation

/// Claude Code 상태 줄 ↔ Cheoma.
/// 구독의 5시간 · 주간 한도는 Claude Code가 상태 줄 명령에 넘기는 JSON(`rate_limits`)에 있다.
/// `Cheoma --agent-statusline <설정 폴더>`를 상태 줄로 걸어 두고, 받은 한도를 계정마다 파일로 남겨 앱이 읽는다.
/// `rate_limits`는 그 세션에서 첫 요청을 보낸 뒤부터 들어온다 (10/31 확인: five_hour · seven_day의 used_percentage, resets_at).
/// 상태 줄은 터미널 세션에서만 돈다. 데스크톱 앱에서 쓴 만큼은 `ClaudeLimitsQuery`로 묻고, 이 값은 그 사이와 묻지 못할 때 쓴다
enum ClaudeStatusLine {
    /// 계정마다 한도를 적어 두는 폴더
    static func limitsFolder(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent("Library/Application Support/Cheoma/claude-limits")
    }

    /// 상태 줄 명령 (Claude Code가 자주 부른다). stdin의 JSON에서 한도를 꺼내 저장하고, 상태 줄에 보일 한 줄을 찍는다
    static func run(arguments: [String]) {
        guard let configDir = arguments.first else { return }
        let input = FileHandle.standardInput.readDataToEndOfFile()
        guard let windows = receive(input, account: URL(fileURLWithPath: configDir).lastPathComponent, date: Date()) else { return }
        print(line(windows, now: Date()))
    }

    /// 상태 줄 입력에서 한도를 꺼내 저장한다. 한도가 없으면 nil.
    /// 쉬는 세션도 권한 모드를 바꾸거나 초기화 시각이 지나면 상태 줄을 다시 그리는데, 그때 오는 한도는 그 세션이 마지막으로 응답받은 때
    /// (몇 시간 전) 값이다. 새 응답이 없었던 세션의 값은 저장하지 않는다
    @discardableResult
    static func receive(_ input: Data, account: String, date: Date,
                        home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [UsageWindow]? {
        guard let windows = limits(from: input) else { return nil }
        let known = stored(account: account, home: home)
        let response = lastResponse(in: input)
        if let response, known?.responses?.contains(response) == true { return windows }
        let responses = (known?.responses ?? []).filter { $0.session != response?.session } + [response].compactMap { $0 }
        save(UsageWindow.merging(known.map(windows(of:)) ?? [], with: windows), account: account, date: date,
             responses: responses.suffix(maxResponses), home: home)
        return windows
    }

    /// 세션이 마지막으로 응답받은 때를 가리는 값: 응답을 받을 때마다 늘어나는 API 대기 시간
    private static func lastResponse(in json: Data) -> Response? {
        guard let object = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any], let session = object["session_id"] as? String,
              let time = ((object["cost"] as? [String: Any])?["total_api_duration_ms"] as? NSNumber)?.doubleValue else { return nil }
        return Response(session: session, apiTime: time)
    }

    /// 상태 줄 입력 → 한도 (5시간, 주간 순). `rate_limits`가 없으면 nil
    static func limits(from json: Data) -> [UsageWindow]? {
        guard let object = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any],
              let rates = object["rate_limits"] as? [String: Any] else { return nil }
        let windows = [("five_hour", 300), ("seven_day", 10_080)].compactMap { key, minutes -> UsageWindow? in
            guard let window = rates[key] as? [String: Any], let used = (window["used_percentage"] as? NSNumber)?.doubleValue else { return nil }
            let resets = (window["resets_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
            return UsageWindow(usedPercent: used, windowMinutes: minutes, resetsAt: resets)
        }
        return windows.isEmpty ? nil : windows
    }

    /// "5시간 12% · 주간 68%"
    static func line(_ windows: [UsageWindow], now: Date) -> String {
        windows.map { window in
            let name = window.windowMinutes <= 300 ? "5시간" : "주간"
            let reset = window.resetsAt.map { $0 <= now } ?? false
            return "\(name) \(reset ? 0 : Int(window.usedPercent.rounded()))%"
        }.joined(separator: " · ")
    }

    // MARK: - 파일

    struct Response: Codable, Equatable {
        var session: String
        var apiTime: Double
    }

    /// 세션마다 마지막 응답을 이만큼까지 적어 둔다
    private static let maxResponses = 40

    private struct Stored: Codable {
        struct Window: Codable {
            var usedPercent: Double
            var windowMinutes: Int
            var resetsAt: Date?
        }
        var windows: [Window]
        var updatedAt: Date
        /// 0.3.0까지의 파일에는 없다
        var responses: [Response]?
    }

    static func save(_ windows: [UsageWindow], account: String, date: Date, responses: [Response] = [],
                     home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        let folder = limitsFolder(home: home)
        let stored = Stored(windows: windows.map { .init(usedPercent: $0.usedPercent, windowMinutes: $0.windowMinutes, resetsAt: $0.resetsAt) },
                            updatedAt: date, responses: responses)
        guard let data = try? JSONEncoder().encode(stored) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: folder.appendingPathComponent("\(account).json"), options: .atomic)
    }

    /// 저장해 둔 한도와 받은 시각
    static func load(account: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> (windows: [UsageWindow], updatedAt: Date)? {
        stored(account: account, home: home).map { (windows(of: $0), $0.updatedAt) }
    }

    private static func stored(account: String, home: URL) -> Stored? {
        let file = limitsFolder(home: home).appendingPathComponent("\(account).json")
        return (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Stored.self, from: $0) }
    }

    private static func windows(of stored: Stored) -> [UsageWindow] {
        stored.windows.map { UsageWindow(usedPercent: $0.usedPercent, windowMinutes: $0.windowMinutes, resetsAt: $0.resetsAt) }
    }

    // MARK: - 돌고 있는 세션

    /// Claude Code 프로세스가 적어 두는 `<설정 폴더>/sessions/<pid>.json`: 세션 ID, 상태(idle · busy · waiting).
    /// 설정 폴더마다 찾아본다 (어느 계정으로 도는지도 여기서 안다)
    static func liveSession(pid: pid_t, configDirs: [URL]) -> LiveClaudeSession? {
        for dir in configDirs {
            let file = dir.appendingPathComponent("sessions/\(pid).json")
            guard let data = try? Data(contentsOf: file) else { continue }
            return liveSession(json: data, account: dir.lastPathComponent)
        }
        return nil
    }

    static func liveSession(json: Data, account: String) -> LiveClaudeSession? {
        guard let object = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any],
              let sessionID = object["sessionId"] as? String, !sessionID.isEmpty else { return nil }
        let since = (object["statusUpdatedAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
        return LiveClaudeSession(sessionID: sessionID, account: account, status: object["status"] as? String, statusSince: since)
    }
}
