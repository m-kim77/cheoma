import XCTest
@testable import Cheoma

/// 한도 구간 하나: 초기화가 지난 값, 여러 곳에서 온 값 합치기, 가장 빡빡한 한도 고르기
final class UsageWindowTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_797_970_000)

    private func window(_ percent: Double, _ minutes: Int, resetsIn seconds: TimeInterval?, scope: String? = nil) -> UsageWindow {
        UsageWindow(usedPercent: percent, windowMinutes: minutes, resetsAt: seconds.map { now.addingTimeInterval($0) }, scope: scope)
    }

    /// 초기화 시각이 지난 98%를 0%로 보여주면 그 뒤에 쓴 만큼이 틀린다. 모르는 값은 모른다고 한다
    func testPercentIsUnknownOnceTheWindowHasReset() {
        XCTAssertEqual(window(98, 10_080, resetsIn: 60).percent(at: now), 98)
        XCTAssertNil(window(98, 10_080, resetsIn: -60).percent(at: now))
        XCTAssertNil(window(98, 10_080, resetsIn: 0).percent(at: now))
        // 아직 쓰지 않은 구간은 초기화 시각이 없다
        XCTAssertEqual(window(0, 300, resetsIn: nil).percent(at: now), 0)
    }

    func testIDsStayUniqueWithModelLimits() {
        let windows = [window(39, 300, resetsIn: 60), window(23, 10_080, resetsIn: 60), window(5, 10_080, resetsIn: 60, scope: "Fable")]
        XCTAssertEqual(Set(windows.map(\.id)).count, 3)
        XCTAssertEqual(windows.accountWide.map(\.usedPercent), [39, 23])
    }

    func testTightestIsTheLimitThatRunsOutFirst() {
        let weeklyFull = [window(0, 300, resetsIn: 60), window(98, 10_080, resetsIn: 60)]
        XCTAssertEqual(weeklyFull.tightest(at: now)?.windowMinutes, 10_080)
        // 같으면 짧은 구간, 초기화가 지난 값은 세지 않는다
        XCTAssertEqual([window(40, 300, resetsIn: 60), window(40, 10_080, resetsIn: 60)].tightest(at: now)?.windowMinutes, 300)
        XCTAssertEqual([window(10, 300, resetsIn: 60), window(98, 10_080, resetsIn: -60)].tightest(at: now)?.windowMinutes, 300)
        XCTAssertEqual([window(98, 300, resetsIn: -60), window(0, 10_080, resetsIn: 60)].tightest(at: now)?.windowMinutes, 10_080)
        // 모두 지났으면 짧은 구간을 고르되 값은 모른다
        let unknown = [window(98, 10_080, resetsIn: -60), window(40, 300, resetsIn: -60)].tightest(at: now)
        XCTAssertEqual(unknown?.windowMinutes, 300)
        XCTAssertNil(unknown?.percent(at: now))
        XCTAssertNil([UsageWindow]().tightest(at: now))
    }

    /// 깨진 파일이나 CLI의 말이 안 되는 숫자를 글자로 바꾸다 앱이 멈추지 않는다
    func testNonsenseNumbersAreTamed() {
        XCTAssertEqual(UsageWindow(usedPercent: 1e300, windowMinutes: 300, resetsAt: nil).usedPercent, 100)
        XCTAssertEqual(UsageWindow(usedPercent: -5, windowMinutes: 300, resetsAt: nil).usedPercent, 0)
        XCTAssertEqual(UsageWindow(usedPercent: .nan, windowMinutes: 300, resetsAt: nil).usedPercent, 0)
        // 초 대신 밀리초로 온 시각
        XCTAssertNil(UsageWindow(usedPercent: 1, windowMinutes: 300, resetsAt: Date(timeIntervalSince1970: 1_797_970_000_000)).resetsAt)
        XCTAssertEqual(AntigravityQuota.minutes("999999999999999999h"), 600_000)
        XCTAssertEqual(AntigravityQuota.minutes("5h"), 300)
    }

    /// 상태 줄에는 모델별 한도가 없고 초기화가 지난 구간도 빠져서 온다. 새로 온 구간만 바꾼다
    /// (한도 초기화권을 쓰거나 요금제를 올리면 같은 구간에서도 비율이 줄 수 있어서, 큰 값이 아니라 새 값을 쓴다)
    func testMergeReplacesUpdatedWindowsAndKeepsTheRest() {
        let old = [window(91, 300, resetsIn: -100), window(30, 10_080, resetsIn: 86_400), window(5, 10_080, resetsIn: 86_400, scope: "Fable")]
        let merged = UsageWindow.merging(old, with: [window(4, 10_080, resetsIn: 86_400)])
        XCTAssertEqual(merged.map(\.windowMinutes), [300, 10_080, 10_080])
        XCTAssertEqual(merged.map(\.usedPercent), [91, 4, 5])
        XCTAssertEqual(merged.map(\.scope), [nil, nil, "Fable"])
    }
}

/// `claude`에 한도를 묻는 제어 요청(get_usage)의 답 읽기 (2.1.353에서 받은 모양)
final class ClaudeLimitsQueryTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_797_970_000)

    private func json(_ text: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    private func response(_ body: String) throws -> [String: Any] {
        try json(#"{"type":"control_response","response":{"subtype":"success","request_id":"usage","response":\#(body)}}"#)
    }

    func testReadsSessionWeeklyAndModelLimits() throws {
        let answer = try response("""
        {"subscription_type":"max","rate_limits_available":true,"rate_limits":{
          "five_hour":{"utilization":4,"utilization_precise":3.4,"resets_at":"2026-12-22T23:30:00+00:00"},
          "seven_day":{"utilization":53,"utilization_precise":52.9,"resets_at":"2026-12-29T06:00:00+00:00"},
          "seven_day_opus":null,
          "limits":[
            {"kind":"weekly_scoped","group":"weekly","percent":76,"percent_precise":75.1,"resets_at":"2026-12-29T06:00:00+00:00",
             "scope":{"model":{"display_name":"Fable","id":null},"surface":null}},
            {"kind":"weekly_all","group":"weekly","percent":53,"percent_precise":52.9,"resets_at":"2026-12-29T06:00:00+00:00","scope":null},
            {"kind":"session","group":"session","percent":4,"percent_precise":3.4,"resets_at":"2026-12-22T23:30:00+00:00","scope":null},
            {"kind":"some_new_kind","group":"monthly","percent":1,"resets_at":null,"scope":null}]}}
        """)
        let snapshot = try XCTUnwrap(ClaudeLimitsQuery.snapshot(answer, date: date))
        XCTAssertFalse(snapshot.isSignedOut)
        XCTAssertEqual(snapshot.date, date)
        XCTAssertEqual(snapshot.windows.map(\.windowMinutes), [300, 10_080, 10_080])
        // Claude는 소수 값을 올림해서 보여 준다: 3.4%면 /usage에도 4%로 나온다
        XCTAssertEqual(snapshot.windows.map(\.usedPercent), [4, 53, 76])
        XCTAssertEqual(snapshot.windows.map(\.scope), [nil, nil, "Fable"])
        XCTAssertEqual(snapshot.windows.first?.resetsAt, ISO8601DateFormatter().date(from: "2026-12-22T23:30:00Z"))
    }

    /// limits 목록이 없는 예전 모양, 아직 시작하지 않은 5시간 구간
    func testReadsAnswerWithoutLimitRows() throws {
        let answer = try response("""
        {"subscription_type":"pro","rate_limits_available":true,"rate_limits":{
          "five_hour":{"utilization":0,"resets_at":null},"seven_day":{"utilization":67,"utilization_precise":66.2,"resets_at":"2026-11-05T07:59:00.651958+00:00"}}}
        """)
        let windows = try XCTUnwrap(ClaudeLimitsQuery.snapshot(answer, date: date)).windows
        XCTAssertEqual(windows.map(\.windowMinutes), [300, 10_080])
        XCTAssertEqual(windows.map(\.usedPercent), [0, 67])
        XCTAssertNil(windows[0].resetsAt)
        XCTAssertNotNil(windows[1].resetsAt)
    }

    func testSignedOutAccountIsAnAnswer() throws {
        let answer = try response(#"{"subscription_type":null,"rate_limits_available":false,"rate_limits":null,"behaviors":null}"#)
        let snapshot = try XCTUnwrap(ClaudeLimitsQuery.snapshot(answer, date: date))
        XCTAssertTrue(snapshot.isSignedOut)
        XCTAssertTrue(snapshot.windows.isEmpty)
    }

    /// 예전 CLI가 모르는 요청이라고 답하거나, 로그인은 됐는데 서버에서 못 받았으면 알던 값을 그대로 둔다
    func testFailuresAreNotAnswers() throws {
        let unsupported = try json(#"{"type":"control_response","response":{"subtype":"error","request_id":"usage","error":"Unsupported control request subtype: get_usage"}}"#)
        XCTAssertNil(ClaudeLimitsQuery.snapshot(unsupported, date: date))
        XCTAssertNil(ClaudeLimitsQuery.snapshot(try response(#"{"subscription_type":"max","rate_limits_available":true,"rate_limits":null}"#), date: date))
        XCTAssertNil(ClaudeLimitsQuery.snapshot(try json("{}"), date: date))
    }

    /// 그 계정의 구독 로그인으로 묻게 한다: 기본 폴더에는 CLAUDE_CONFIG_DIR를 붙이지 않고, 물려받은 API 키 · 세션 변수는 뺀다
    func testEnvironmentSelectsTheAccount() {
        let base = ["HOME": "/Users/me", "PATH": "/usr/bin:/bin", "CLAUDE_CONFIG_DIR": "/x", "CLAUDECODE": "1", "CLAUDE_CODE_ENTRYPOINT": "cli",
                    "ANTHROPIC_API_KEY": "k", "HTTPS_PROXY": "http://proxy"]
        let standard = ClaudeLimitsQuery.environment(executable: "/Users/me/.local/bin/claude", configDir: "/Users/me/.claude", base: base, home: "/Users/me")
        XCTAssertNil(standard["CLAUDE_CONFIG_DIR"])
        XCTAssertNil(standard["CLAUDECODE"])
        XCTAssertNil(standard["CLAUDE_CODE_ENTRYPOINT"])
        XCTAssertNil(standard["ANTHROPIC_API_KEY"])
        XCTAssertEqual(standard["HTTPS_PROXY"], "http://proxy")
        let second = ClaudeLimitsQuery.environment(executable: "/Users/me/.local/bin/claude", configDir: "/Users/me/.claude-account2", base: base, home: "/Users/me")
        XCTAssertEqual(second["CLAUDE_CONFIG_DIR"], "/Users/me/.claude-account2")
    }

    /// 사용자 설정(훅 · 플러그인)은 읽지 않지만, 그 안의 프록시 · 인증서와 꺼 둔 통신은 지킨다
    func testKeepsNetworkSettingsAndOptOuts() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cheoma-settings-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(#"{"env":{"HTTPS_PROXY":"http://office","DISABLE_TELEMETRY":1,"MY_SECRET":"x","ANTHROPIC_API_KEY":"k"}}"#.utf8)
            .write(to: dir.appendingPathComponent("settings.json"))
        let settings = ClaudeLimitsQuery.settingsEnvironment(configDir: dir.path)
        let environment = ClaudeLimitsQuery.environment(executable: "/x/claude", configDir: dir.path, settings: settings,
                                                        base: ["HTTPS_PROXY": "http://home", "CLAUDE_CODE_CLIENT_CERT": "/c.pem"], home: "/Users/me")
        XCTAssertEqual(environment["HTTPS_PROXY"], "http://office")
        XCTAssertEqual(environment["DISABLE_TELEMETRY"], "1")
        XCTAssertEqual(environment["CLAUDE_CODE_CLIENT_CERT"], "/c.pem")
        XCTAssertNil(environment["MY_SECRET"])
        XCTAssertNil(environment["ANTHROPIC_API_KEY"])
        XCTAssertEqual(ClaudeLimitsQuery.settingsEnvironment(configDir: "/no/such"), [:])
        XCTAssertEqual([nil, "0", "false", "1", "true"].map(ClaudeLimitsQuery.isOn), [false, false, false, true, true])
    }

    /// 필수가 아닌 통신을 꺼 둔 계정은 CLI를 띄우지도 않는다
    func testDoesNotAskWhenNonessentialTrafficIsOff() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cheoma-quiet-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // 띄우면 흔적을 남기고 답하는 가짜 CLI
        let cli = dir.appendingPathComponent("claude"), trace = dir.appendingPathComponent("started")
        try Data("""
        #!/bin/sh
        touch '\(trace.path)'
        read request
        echo '{"type":"control_response","response":{"subtype":"success","response":{"rate_limits":{"five_hour":{"utilization":41,"resets_at":null}}}}}'
        """.utf8).write(to: cli)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cli.path)
        XCTAssertEqual(ClaudeLimitsQuery.ask(executable: cli.path, configDir: dir.path)?.windows.map(\.usedPercent), [41])
        try FileManager.default.removeItem(at: trace)

        try Data(#"{"env":{"CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC":"1"}}"#.utf8).write(to: dir.appendingPathComponent("settings.json"))
        XCTAssertNil(ClaudeLimitsQuery.ask(executable: cli.path, configDir: dir.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: trace.path))
    }
}

/// `codex app-server`의 account/rateLimits/read 답 읽기 (codex-cli 0.178에서 받은 모양)
final class CodexLimitsQueryTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_797_970_000)

    private func json(_ text: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    func testReadsBothWindows() throws {
        let answer = try json("""
        {"id":1,"result":{"rateLimits":{"limitId":"other","primary":{"usedPercent":77,"windowDurationMins":60,"resetsAt":1797987654},"secondary":null,"planType":"plus"},
         "rateLimitsByLimitId":{"codex":{"limitId":"codex","primary":{"usedPercent":0,"windowDurationMins":300,"resetsAt":1797987654},
           "secondary":{"usedPercent":61,"windowDurationMins":10080,"resetsAt":1798350679},"planType":"plus"}}}}
        """)
        let snapshot = try XCTUnwrap(CodexLimitsQuery.snapshot(answer, date: date))
        XCTAssertEqual(snapshot.windows.map(\.windowMinutes), [300, 10_080])
        XCTAssertEqual(snapshot.windows.map(\.usedPercent), [0, 61])
        XCTAssertEqual(snapshot.windows.last?.resetsAt, Date(timeIntervalSince1970: 1_798_350_679))
        XCTAssertEqual(snapshot.plan, "plus")
    }

    func testFreePlanHasOneMonthlyWindow() throws {
        let answer = try json(#"{"id":1,"result":{"rateLimits":{"limitId":"codex","primary":{"usedPercent":4,"windowDurationMins":43200,"resetsAt":1799427063},"secondary":null,"planType":"free"}}}"#)
        let snapshot = try XCTUnwrap(CodexLimitsQuery.snapshot(answer, date: date))
        XCTAssertEqual(snapshot.windows.map(\.windowMinutes), [43_200])
        XCTAssertEqual(snapshot.plan, "free")
    }

    func testSignedOutAndOtherErrors() throws {
        let signedOut = try json(#"{"id":1,"error":{"code":-32600,"message":"codex account authentication required to read rate limits"}}"#)
        XCTAssertEqual(CodexLimitsQuery.snapshot(signedOut, date: date)?.isSignedOut, true)
        let offline = try json(#"{"id":1,"error":{"code":-32603,"message":"failed to fetch codex rate limits: error sending request"}}"#)
        XCTAssertNil(CodexLimitsQuery.snapshot(offline, date: date))
    }

    /// 다른 곳에서 로그아웃하면 로그인 파일은 남아 있어도 서버가 거절한다: 값을 모르는 것이 아니라 다시 로그인해야 하는 것이다
    func testRefusedSignInNeedsANewSignIn() throws {
        func failed(_ status: String, _ code: String) throws -> LimitSnapshot? {
            let message = "failed to fetch codex rate limits: GET https://chatgpt.com/backend-api/wham/usage failed: \(status); content-type=text/plain; body={\"error\":{\"code\":\"\(code)\"},\"status\":0}"
            return CodexLimitsQuery.snapshot(["id": 1, "error": ["code": -32_603, "message": message]], date: date)
        }
        let revoked = try XCTUnwrap(failed("401 Unauthorized", "token_revoked"))
        XCTAssertTrue(revoked.isSignedOut)
        XCTAssertTrue(revoked.windows.isEmpty)
        // 서버 쪽 문제는 로그인과 상관없다. 답 안에 401이라는 글자가 있어도 상태 코드만 본다
        XCTAssertNil(try failed("503 Service Unavailable", "upstream_401 Unauthorized"))
        XCTAssertNil(try failed("429 Too Many Requests", "rate_limited"))
    }

    /// 플러그인을 켜 두면 물을 때마다 플러그인 저장소의 새 버전을 확인하고 받아 온다
    func testAsksWithoutPlugins() {
        XCTAssertEqual(CodexLimitsQuery.arguments, ["--disable", "plugins", "app-server"])
    }
}

/// CLI와 줄 단위로 묻고 답하기
final class AgentCommandAskTests: XCTestCase {
    private func ask(_ script: String, timeout: TimeInterval = 5) -> [String: Any]? {
        AgentCommandRunner.ask("/bin/sh", ["-c", script], requests: [["id": 0], ["id": 1]], environment: ["PATH": "/usr/bin:/bin"],
                               timeout: timeout) { $0["id"] as? Int == 1 && $0["result"] != nil }
    }

    /// 다른 알림은 건너뛰고, 상대가 끝나기를 기다리지 않고 답을 바로 돌려준다
    func testReturnsTheAnswerWithoutWaitingForExit() {
        let start = Date()
        let answer = ask(#"read a; read b; echo not-json; echo '{"id":0,"result":1}'; echo '{"method":"note"}'; echo '{"id":1,"result":"ok"}'; sleep 5"#)
        XCTAssertEqual(answer?["result"] as? String, "ok")
        XCTAssertLessThan(Date().timeIntervalSince(start), 3)
    }

    /// 입력을 먼저 닫으면 답하기 전에 끝나는 CLI가 있다 (codex app-server): 답이 올 때까지 입력을 열어 둔다
    func testKeepsInputOpenUntilTheAnswer() {
        // 입력이 닫히면 뒤에서 읽던 cat이 끝난다. 조금 뒤에도 살아 있어야 답한다
        let answer = ask(#"read a; read b; exec 3<&0; cat <&3 >/dev/null & sleep 0.4; kill -0 $! 2>/dev/null && echo '{"id":1,"result":"open"}'"#)
        XCTAssertEqual(answer?["result"] as? String, "open")
    }

    /// 읽지 않고 끝나는 CLI(node가 없는 codex 등)에 쓰면 SIGPIPE로 앱까지 죽는다. 요청이 파이프 버퍼보다 커야 상대가 끝난 뒤에도 쓰고 있다
    func testSurvivesACommandThatExitsWithoutReading() throws {
        let text = String(repeating: "x", count: 1 << 20)
        XCTAssertNil(AgentCommandRunner.ask("/bin/sh", ["-c", "exit 127"], requests: [["id": 1, "text": text]], environment: [:], timeout: 5) { _ in true })
        XCTAssertEqual(try AgentCommandRunner.run("/bin/sh", ["-c", "exit 3"], input: text, timeout: 5).status, 3)
        XCTAssertNil(AgentCommandRunner.ask("/no/such/cli", [], requests: [["id": 1]], environment: [:], timeout: 1) { _ in true })
    }

    func testGivesUpAfterTheTimeout() {
        let start = Date()
        XCTAssertNil(ask("sleep 30", timeout: 0.3))
        XCTAssertLessThan(Date().timeIntervalSince(start), 3)
    }

    /// Finder에서 띄운 앱의 PATH에는 node가 없어서 npm으로 깐 codex가 실행되지 않는다
    func testEnvironmentFindsNodeNextToTheCLI() {
        let environment = AgentCommandRunner.environment(for: "/opt/homebrew/bin/codex", base: ["PATH": "/usr/bin:/bin", "LANG": "ko"], home: "/Users/me")
        let path = environment["PATH"]?.split(separator: ":").map(String.init) ?? []
        // 그 CLI의 폴더 다음에는 원래 순서대로, 흔한 폴더는 맨 뒤 (시스템 명령이 가려지지 않게)
        XCTAssertEqual(Array(path.prefix(3)), ["/opt/homebrew/bin", "/usr/bin", "/bin"])
        XCTAssertEqual(Set(path).count, path.count)
        XCTAssertTrue(path.contains("/Users/me/.local/bin"))
        XCTAssertEqual(environment["LANG"], "ko")
    }
}

/// 언제 CLI에 묻는지
@MainActor
final class AgentLimitsPollerTests: XCTestCase {
    private typealias Source = AgentLimitsPoller.Source
    private let now = Date(timeIntervalSince1970: 1_797_970_000)

    /// 물은 순서를 적어 두고 바로 답한다
    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [Source] = []
        var asked: [Source] { lock.withLock { list } }
        func answer(_ source: Source, percent: Double, date: Date) -> AgentLimitsPoller.Answer? {
            lock.withLock { list.append(source) }
            return .account(LimitSnapshot(windows: [UsageWindow(usedPercent: percent, windowMinutes: 300, resetsAt: nil)], date: date))
        }
    }

    /// 준비한 답을 차례로 준다. 다 쓰면 마지막 답을 되풀이한다
    private final class Answers: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [AgentLimitsPoller.Answer?]
        init(_ list: [AgentLimitsPoller.Answer?]) { self.list = list }
        func next() -> AgentLimitsPoller.Answer? { lock.withLock { list.count > 1 ? list.removeFirst() : list[0] } }
    }

    private func waitForChanges(_ poller: AgentLimitsPoller, _ count: Int, _ work: () -> Void) {
        let done = expectation(description: "answers")
        done.expectedFulfillmentCount = count
        poller.onChange = { done.fulfill() }
        work()
        wait(for: [done], timeout: 5)
        poller.onChange = nil
    }

    func testAsksEachAccountWhenShownAndThenWaits() {
        let recorder = Recorder(), date = now
        let poller = AgentLimitsPoller { recorder.answer($0, percent: 41, date: date) }
        let sources = [Source(kind: .claude, dir: "/a"), Source(kind: .codex, dir: "/b")]
        poller.refresh(sources + [Source(kind: .pi)], isVisible: false, now: now)
        XCTAssertTrue(poller.asking.isEmpty)

        waitForChanges(poller, 2) { poller.refresh(sources + [Source(kind: .pi)], isVisible: true, now: now) }
        XCTAssertEqual(Set(recorder.asked), Set(sources))
        XCTAssertEqual(poller.accounts["/a"]?.windows.first?.usedPercent, 41)

        // 조금 뒤에는 다시 묻지 않고, 시간이 지나면 다시 묻는다
        poller.refresh(sources, isVisible: true, now: now.addingTimeInterval(AgentLimitsPoller.interval - 1))
        XCTAssertTrue(poller.asking.isEmpty)
        waitForChanges(poller, 2) { poller.refresh(sources, isVisible: true, now: now.addingTimeInterval(AgentLimitsPoller.interval)) }
        XCTAssertEqual(recorder.asked.count, 4)

        // 숨기거나 지운 계정의 값은 버린다
        poller.refresh([sources[1]], isVisible: false, now: now.addingTimeInterval(AgentLimitsPoller.interval + 1))
        XCTAssertEqual(Array(poller.accounts.keys), ["/b"])
    }

    /// agy는 답이 5초 넘게 걸려서, 탭을 잠깐 열어 볼 때도 새 값이 보이게 닫혀 있을 때 받아 둔다: 처음 한 번, 그 뒤로는 agy를 쓴 뒤에만
    func testAntigravityIsAskedWhileHiddenOnlyAfterUse() {
        let poller = AgentLimitsPoller { [now] _ in .antigravity(AntigravityUsage(email: nil, groups: [], updatedAt: now)) }
        let source = Source(kind: .antigravity), gap = AgentLimitsPoller.antigravityHiddenInterval
        func refresh(after seconds: TimeInterval, usedAt: Date?) {
            poller.refresh([source], isVisible: false, antigravityUsedAt: usedAt, now: now.addingTimeInterval(seconds))
        }
        waitForChanges(poller, 1) { refresh(after: 0, usedAt: nil) }

        // 쓰지 않았으면 며칠이 지나도 묻지 않는다. 물어보기 전에 쓴 것도 마찬가지다
        refresh(after: 3 * 86_400, usedAt: nil)
        XCTAssertTrue(poller.asking.isEmpty)
        refresh(after: 3 * 86_400, usedAt: now.addingTimeInterval(-60))
        XCTAssertTrue(poller.asking.isEmpty)

        // 쓰는 동안에는 간격을 두고 묻고, 받아 둔 뒤로 더 쓰지 않았으면 다시 묻지 않는다
        let used = now.addingTimeInterval(30)
        refresh(after: gap - 1, usedAt: used)
        XCTAssertTrue(poller.asking.isEmpty)
        waitForChanges(poller, 1) { refresh(after: gap, usedAt: used) }
        refresh(after: 3 * gap, usedAt: used)
        XCTAssertTrue(poller.asking.isEmpty)
    }

    /// 탭을 열면 쓴 적이 없어도 묻는다 (다른 기기 · Antigravity 앱에서 쓴 만큼은 물어야 안다).
    /// 물을 때마다 MCP 서버까지 켜므로 받아 둔 값이 있으면 드물게, 못 받았으면 곧 다시 묻는다
    func testAntigravityIsAskedLessOftenWhileVisible() {
        let answers = Answers([nil, .antigravity(AntigravityUsage(email: nil, groups: [], updatedAt: now))])
        let poller = AgentLimitsPoller { _ in answers.next() }
        let source = Source(kind: .antigravity)
        let retry = AgentLimitsPoller.interval, gap = AgentLimitsPoller.antigravityInterval
        XCTAssertGreaterThan(gap, retry)

        poller.refresh([source], isVisible: true, now: now)
        XCTAssertEqual(poller.asking, [source])
        let failed = expectation(for: NSPredicate { _, _ in MainActor.assumeIsolated { poller.asking.isEmpty } }, evaluatedWith: nil)
        wait(for: [failed], timeout: 5)
        XCTAssertNil(poller.antigravity)

        waitForChanges(poller, 1) { poller.refresh([source], isVisible: true, now: now.addingTimeInterval(retry)) }
        XCTAssertNotNil(poller.antigravity)
        poller.refresh([source], isVisible: true, now: now.addingTimeInterval(retry + gap - 1))
        XCTAssertTrue(poller.asking.isEmpty)
        poller.refresh([source], isVisible: true, now: now.addingTimeInterval(retry + gap))
        XCTAssertEqual(poller.asking, [source])
    }

    /// 묻기를 껐다 켜거나 에이전트를 숨겼다 되돌리면 값을 버렸으니 처음처럼 다시 묻는다
    func testAsksAgainWhenAnAccountComesBack() {
        let poller = AgentLimitsPoller { [now] _ in .antigravity(AntigravityUsage(email: nil, groups: [], updatedAt: now)) }
        let source = Source(kind: .antigravity)
        waitForChanges(poller, 1) { poller.refresh([source], isVisible: false, now: now) }
        poller.refresh([], isVisible: false, now: now.addingTimeInterval(5))
        XCTAssertNil(poller.antigravity)
        poller.refresh([source], isVisible: false, now: now.addingTimeInterval(10))
        XCTAssertEqual(poller.asking, [source])
    }

    /// 묻지 말라는 설정은 어떤 모양으로 저장돼 있어도 지킨다
    func testSwitchIsOnUntilTurnedOff() throws {
        let name = "cheoma-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertTrue(AgentStore.asksLimits(in: defaults))
        for (value, expected) in [(false, false), ("NO", false), (0, false), (true, true), ("YES", true)] as [(Any, Bool)] {
            defaults.set(value, forKey: AgentStore.asksLimitsKey)
            XCTAssertEqual(AgentStore.asksLimits(in: defaults), expected, "\(value)")
        }
    }

    /// 못 물었으면 알던 값을 그대로 둔다
    func testFailureKeepsTheLastAnswer() throws {
        final class Flag: @unchecked Sendable { var fails = false }
        let flag = Flag(), date = now, failed = expectation(description: "asked again")
        let poller = AgentLimitsPoller { _ in
            if flag.fails { failed.fulfill(); return nil }
            return .account(LimitSnapshot(windows: [UsageWindow(usedPercent: 7, windowMinutes: 300, resetsAt: nil)], date: date))
        }
        let source = [Source(kind: .claude, dir: "/a")]
        waitForChanges(poller, 1) { poller.refresh(source, isVisible: true, now: now) }
        flag.fails = true
        poller.refresh(source, isVisible: true, now: now.addingTimeInterval(600))
        wait(for: [failed], timeout: 5)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(poller.accounts["/a"]?.windows.first?.usedPercent, 7)
    }
}

/// 임시 홈 폴더의 기록과 CLI가 알려 준 값을 합쳐 계정마다 무엇을 보여주는지
final class UsageReaderLimitsTests: XCTestCase {
    private var home = URL(fileURLWithPath: "/")
    private let now = Date(timeIntervalSince1970: 1_797_970_000)

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("cheoma-usage-\(UUID().uuidString)").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: home)
    }

    private func write(_ text: String, to path: String, modified: Date? = nil) throws {
        let file = home.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
        if let modified { try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: file.path) }
    }

    private func window(_ percent: Double, _ minutes: Int, resetsIn seconds: TimeInterval) -> UsageWindow {
        UsageWindow(usedPercent: percent, windowMinutes: minutes, resetsAt: now.addingTimeInterval(seconds))
    }

    private func read(_ live: [String: LimitSnapshot] = [:]) -> AgentUsage {
        AgentUsageReader(home: home, environment: [:]).read(live: live, now: now.timeIntervalSince1970)
    }

    private func dir(_ name: String) -> String { home.appendingPathComponent(name).path }

    private let login = #"{"oauthAccount":{"emailAddress":"a@example.com","organizationType":"claude_max","organizationRateLimitTier":"default_claude_max_5x","accountUuid":"u1"}"#

    /// 터미널을 안 쓴 사흘 동안 상태 줄 값은 98%에 멈춰 있었다. 물어본 값이 이긴다
    func testFreshAnswerBeatsOldStatusLine() throws {
        try write(login + "}", to: ".claude.json")
        try write("", to: ".claude/projects/.keep")
        ClaudeStatusLine.save([window(98, 10_080, resetsIn: -50_000)], account: ".claude", date: now.addingTimeInterval(-260_000), home: home)
        let old = try XCTUnwrap(read().claude.first)
        XCTAssertEqual(old.limits.map(\.usedPercent), [98])
        XCTAssertNil(old.limits.first?.percent(at: now))

        let live = LimitSnapshot(windows: [window(41, 300, resetsIn: 9_000), window(24, 10_080, resetsIn: 500_000)], date: now)
        let fresh = try XCTUnwrap(read([dir(".claude"): live]).claude.first)
        XCTAssertEqual(fresh.limits.map(\.usedPercent), [41, 24])
        XCTAssertEqual(fresh.limitsUpdatedAt, now)
        XCTAssertEqual(fresh.plan, "Max 5x")
    }

    /// 물은 뒤에 터미널 세션이 더 썼으면 그 값을, 모델별 한도는 물었던 값을 그대로 보여준다
    func testNewerStatusLineAddsToTheAnswer() throws {
        try write(login + "}", to: ".claude.json")
        try write("", to: ".claude/projects/.keep")
        var fable = window(5, 10_080, resetsIn: 500_000)
        fable.scope = "Fable"
        let live = LimitSnapshot(windows: [window(41, 300, resetsIn: 9_000), window(24, 10_080, resetsIn: 500_000), fable], date: now.addingTimeInterval(-600))
        ClaudeStatusLine.save([window(55, 300, resetsIn: 9_000), window(25, 10_080, resetsIn: 500_000)], account: ".claude",
                              date: now.addingTimeInterval(-30), home: home)
        let usage = try XCTUnwrap(read([dir(".claude"): live]).claude.first)
        XCTAssertEqual(usage.limits.map(\.usedPercent), [55, 25, 5])
        XCTAssertEqual(usage.limits.map(\.scope), [nil, nil, "Fable"])
    }

    /// 상태 줄 파일에는 초기화가 지나 빠진 5시간 구간이 옛 값(91%)으로 남아 있다. 방금 물은 새 구간의 값(4%)을 덮지 않는다
    func testExpiredWindowInTheStatusLineDoesNotHideTheAnswer() throws {
        try write(login + "}", to: ".claude.json")
        try write("", to: ".claude/projects/.keep")
        let live = LimitSnapshot(windows: [window(4, 300, resetsIn: 17_000), window(24, 10_080, resetsIn: 500_000)], date: now.addingTimeInterval(-30))
        ClaudeStatusLine.save([window(91, 300, resetsIn: -60), window(26, 10_080, resetsIn: 500_000)], account: ".claude",
                              date: now.addingTimeInterval(-10), home: home)
        XCTAssertEqual(read([dir(".claude"): live]).claude.first?.limits.map(\.usedPercent), [4, 26])
    }

    func testSignedOutAccountShowsNoOldLimits() throws {
        try write(login + #","cachedUsageUtilization":{"fetchedAtMs":1794983272110,"accountUuid":"u1","utilization":{"seven_day":{"utilization":70,"resets_at":"2026-11-20T14:00:00+00:00"}}}}"#,
                  to: ".claude-account2/.claude.json")
        XCTAssertEqual(read().claude.first?.limits.map(\.usedPercent), [70])
        let usage = try XCTUnwrap(read([dir(".claude-account2"): LimitSnapshot(windows: [], isSignedOut: true, date: now)]).claude.first)
        XCTAssertTrue(usage.isSignedOut)
        XCTAssertTrue(usage.limits.isEmpty)
    }

    /// 로그인을 셸의 토큰 변수로만 쓰면 앱이 띄운 CLI는 로그인이 없다고 답한다. 터미널 세션이 요즘 받은 한도가 있으면 그 값을 쓴다
    func testRecentStatusLineOutweighsASignedOutAnswer() throws {
        try write(login + "}", to: ".claude.json")
        try write("", to: ".claude/projects/.keep")
        let signedOut = [dir(".claude"): LimitSnapshot(windows: [], isSignedOut: true, date: now)]
        ClaudeStatusLine.save([window(33, 300, resetsIn: 9_000)], account: ".claude", date: now.addingTimeInterval(-3_600), home: home)
        let usage = try XCTUnwrap(read(signedOut).claude.first)
        XCTAssertFalse(usage.isSignedOut)
        XCTAssertEqual(usage.limits.map(\.usedPercent), [33])
        ClaudeStatusLine.save([window(33, 300, resetsIn: 9_000)], account: ".claude", date: now.addingTimeInterval(-90_000), home: home)
        XCTAssertEqual(read(signedOut).claude.first?.isSignedOut, true)
    }

    /// 설정 폴더가 dotfiles 저장소로 이어진 링크여도 쓰던 경로 그대로 다룬다. 기본 폴더의 로그인 정보는 홈의 ~/.claude.json,
    /// 다른 폴더의 로그인은 CLAUDE_CONFIG_DIR에 준 글자 그대로의 이름으로 키체인에 있다
    func testLinkedFoldersKeepThePathTheUserSignedInWith() throws {
        try write(login + "}", to: ".claude.json")
        for name in ["claude", "work"] { try write("", to: "dotfiles/\(name)/projects/.keep") }
        for (link, target) in [(".claude", "claude"), (".claude-work", "work"), (".claude-same", "work")] {
            try FileManager.default.createSymbolicLink(at: home.appendingPathComponent(link), withDestinationURL: home.appendingPathComponent("dotfiles/\(target)"))
        }
        let accounts = read().claude
        // 같은 폴더로 이어진 링크 둘은 계정 하나다
        XCTAssertEqual(accounts.map(\.configDir), [dir(".claude"), dir(".claude-same")])
        XCTAssertEqual(accounts.first?.email, "a@example.com")
        XCTAssertTrue(AgentResume.isDefault(configDir: dir("dotfiles/claude"), home: home.path))
        func variable(_ dir: String) -> String? {
            ClaudeLimitsQuery.environment(executable: "/x/claude", configDir: dir, base: [:], home: home.path)["CLAUDE_CONFIG_DIR"]
        }
        XCTAssertNil(variable(accounts[0].configDir))
        XCTAssertEqual(variable(accounts[1].configDir), dir(".claude-same"))
    }

    /// 같은 폴더에서 다른 계정으로 로그인했으면 저장돼 있던 한도는 앞 계정 것이다
    func testCachedLimitsOfAnotherLoginAreIgnored() throws {
        try write(login + #","cachedUsageUtilization":{"fetchedAtMs":1797969000000,"accountUuid":"u2","utilization":{"seven_day":{"utilization":70,"resets_at":"2026-12-29T06:00:00+00:00"}}}}"#,
                  to: ".claude.json")
        try write("", to: ".claude/projects/.keep")
        XCTAssertEqual(read().claude.first?.limits, [])
    }

    private func rollout(percent: Int, at date: Date) -> String {
        let time = ISO8601DateFormatter().string(from: date).replacingOccurrences(of: "Z", with: ".000Z")
        return """
        {"timestamp":"\(time)","type":"event_msg","payload":{"type":"token_count","info":null,"rate_limits":{"limit_id":"codex","primary":{"used_percent":\(percent).0,"window_minutes":300,"resets_at":\(Int(now.timeIntervalSince1970) + 9_000)},"secondary":null,"plan_type":"plus"}}}

        """
    }

    /// Codex는 기록과 물은 값 중 새것 (다른 기기나 ChatGPT 앱에서 쓴 만큼은 물어야 안다)
    func testCodexUsesTheNewerOfRecordAndAnswer() throws {
        try write(#"{"auth_mode":"chatgpt"}"#, to: ".codex/auth.json")
        try write(rollout(percent: 30, at: now.addingTimeInterval(-3_600)), to: ".codex/sessions/2026/12/23/rollout-a.jsonl", modified: now.addingTimeInterval(-3_600))
        XCTAssertEqual(read().codex.first?.windows.map(\.usedPercent), [30])

        let newer = LimitSnapshot(windows: [window(80, 300, resetsIn: 9_000)], plan: "pro", date: now)
        let live = try XCTUnwrap(read([dir(".codex"): newer]).codex.first)
        XCTAssertEqual(live.windows.map(\.usedPercent), [80])
        XCTAssertEqual(live.plan, "pro")

        let older = LimitSnapshot(windows: [window(10, 300, resetsIn: 9_000)], plan: "plus", date: now.addingTimeInterval(-7_200))
        XCTAssertEqual(read([dir(".codex"): older]).codex.first?.windows.map(\.usedPercent), [30])
    }

    func testCodexSignedOutButNotForAPIKeys() throws {
        try write(#"{"auth_mode":"chatgpt"}"#, to: ".codex/auth.json")
        try write(#"{"auth_mode":"apikey"}"#, to: ".codex-work/auth.json")
        let signedOut = LimitSnapshot(windows: [], isSignedOut: true, date: now)
        let codex = read([dir(".codex"): signedOut, dir(".codex-work"): signedOut]).codex
        XCTAssertEqual(codex.map(\.isSignedOut), [true, false])
    }

    // MARK: - 비용

    private func message(_ id: String, model: String, at date: Date, input: Int = 0, output: Int = 0, cacheRead: Int = 0,
                         fiveMinutes: Int = 0, oneHour: Int = 0, speed: String = "standard") -> String {
        let time = ISO8601DateFormatter().string(from: date).replacingOccurrences(of: "Z", with: ".000Z")
        return """
        {"type":"assistant","timestamp":"\(time)","requestId":"r-\(id)","cwd":"/p","message":{"id":"m-\(id)","model":"\(model)","role":"assistant","content":[],"stop_reason":"end_turn","usage":{"input_tokens":\(input),"output_tokens":\(output),"cache_read_input_tokens":\(cacheRead),"cache_creation_input_tokens":\(fiveMinutes + oneHour),"cache_creation":{"ephemeral_5m_input_tokens":\(fiveMinutes),"ephemeral_1h_input_tokens":\(oneHour)},"speed":"\(speed)"}}}

        """
    }

    /// 끝난 세션이 없어 배운 단가가 없어도 공식 가격으로 셈한다. 캐시 읽기 배율은 모델마다 다르다
    func testCostUsesEachModelsCacheReadPrice() throws {
        let time = now.addingTimeInterval(-60)
        try write(message("1", model: "claude-mythos-5-2", at: time, output: 100_000, cacheRead: 10_000_000, oneHour: 100_000)
                  + message("2", model: "claude-opus-5-6", at: time, output: 100_000, cacheRead: 10_000_000, fiveMinutes: 100_000)
                  // 같은 응답이 여러 줄로 적혀도 한 번만 센다
                  + message("2", model: "claude-opus-5-6", at: time, output: 100_000, cacheRead: 10_000_000, fiveMinutes: 100_000),
                  to: ".claude/projects/-p/s1.jsonl", modified: now)
        let usage = try XCTUnwrap(read().claude.first)
        // mythos 5.2: 출력 $4 + 캐시 읽기 $2 + 1시간 쓰기 $1.6, opus 5.6: 출력 $2 + 캐시 읽기 $2 + 5분 쓰기 $0.5
        XCTAssertEqual(usage.todayCostUSD, 7.6 + 4.5, accuracy: 0.0001)
        XCTAssertEqual(usage.todayTokens, 20_400_000)
    }

    /// 5시간 구간은 정시가 아니라 구독의 실제 구간(초기화 5시간 전부터)으로 센다
    func testBlockFollowsTheRealFiveHourWindow() throws {
        let resets = now.addingTimeInterval(9_000)
        let start = resets.addingTimeInterval(-5 * 3_600)
        try write(message("1", model: "claude-opus-5-6", at: start.addingTimeInterval(-60), output: 1_000_000)
                  + message("2", model: "claude-opus-5-6", at: start.addingTimeInterval(60), output: 100_000)
                  + message("3", model: "claude-opus-5-6", at: now.addingTimeInterval(-60), output: 50_000),
                  to: ".claude/projects/-p/s1.jsonl", modified: now)
        let live = LimitSnapshot(windows: [window(41, 300, resetsIn: 9_000)], date: now)
        let usage = try XCTUnwrap(read([dir(".claude"): live]).claude.first)
        XCTAssertEqual(usage.blockStartedAt, start)
        XCTAssertEqual(usage.blockEndsAt, resets)
        XCTAssertEqual(usage.blockCostUSD, 3, accuracy: 0.0001)
    }

    func testFastModeCostsTwice() throws {
        try write(message("1", model: "claude-opus-5-6", at: now.addingTimeInterval(-60), output: 100_000, speed: "fast"),
                  to: ".claude/projects/-p/s1.jsonl", modified: now)
        XCTAssertEqual(try XCTUnwrap(read().claude.first).todayCostUSD, 4, accuracy: 0.0001)
    }
}

/// 한도를 화면 글자로
final class LimitTextTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_797_970_000)

    private func window(_ percent: Double, _ minutes: Int, resetsIn seconds: TimeInterval, scope: String? = nil) -> UsageWindow {
        UsageWindow(usedPercent: percent, windowMinutes: minutes, resetsAt: now.addingTimeInterval(seconds), scope: scope)
    }

    func testWindowNames() {
        XCTAssertEqual(AgentsStyle.windowName(window(0, 300, resetsIn: 1)), "5시간")
        XCTAssertEqual(AgentsStyle.windowName(window(0, 10_080, resetsIn: 1, scope: "Fable")), "Fable 주간")
        XCTAssertEqual(AgentsStyle.windowName(window(0, 43_200, resetsIn: 1)), "30일")
        // 구간 길이를 모르면 "0일"이 아니라
        XCTAssertEqual(AgentsStyle.windowName(window(0, 0, resetsIn: 1)), "한도")
    }

    func testSummaryDoesNotClaimZeroAfterAReset() {
        let windows = [window(61.4, 300, resetsIn: 60), window(98, 10_080, resetsIn: -60)]
        XCTAssertEqual(AgentsStyle.limitSummary(windows, now: now), "5시간 61% · 주간 –")
    }

    /// 단추에는 먼저 막히는 한도를 붙인다. 모델 하나에만 걸린 한도는 계정을 고르는 기준이 아니다
    func testTightestLimitLabel() {
        let windows = [window(0, 300, resetsIn: 60), window(61, 10_080, resetsIn: 60), window(100, 10_080, resetsIn: 60, scope: "Fable")]
        XCTAssertEqual(AgentsStyle.tightestLimit(windows, now: now), "주간 61%")
        XCTAssertNil(AgentsStyle.tightestLimit([], now: now))
    }
}

/// 끝난 세션의 cost-state로 모델별 단가 배우기 (이 맥의 실제 기록에서 확인한 값)
final class ClaudePricingTests: XCTestCase {
    private typealias Sample = AgentUsageReader.CostStateSample
    private typealias Model = AgentUsageReader.CostStateSample.Model

    private func sample(_ name: String, input: Double, cacheRead: Double, cost: Double, hasCacheSplit: Bool = true) -> Sample {
        Sample(totalCostUSD: cost, models: [name: Model(tokens: .init(input: input, cacheRead: cacheRead), cost: cost, hasCacheSplit: hasCacheSplit)],
               hasUnknownModelCost: false)
    }

    /// 목록에 없는 새 모델: 세션마다 캐시 읽기 비중이 달라서 단가와 배율이 함께 정해진다
    func testLearnsRateAndCacheReadRatioOfANewModel() throws {
        let samples = [(1.0, 40.0), (2.0, 10.0), (0.5, 80.0)].map { input, read in
            sample("claude-new-9", input: input * 1e6, cacheRead: read * 1e6, cost: 6 * input + 0.15 * read)
        }
        let rate = try XCTUnwrap(ClaudePricing.learnRates(from: samples)["claude-new-9"])
        XCTAssertEqual(rate.input * 1e6, 6, accuracy: 0.001)
        XCTAssertEqual(rate.cacheRead * 1e6, 0.15, accuracy: 0.0001)
    }

    /// 5분 · 1시간 캐시 쓰기를 나눠 적지 않은 옛 기록은 비용이 맞지 않아 배우지 않는다
    func testIgnoresRecordsWithoutTheCacheSplit() throws {
        let samples = [sample("claude-new-9", input: 1e6, cacheRead: 1e6, cost: 99, hasCacheSplit: false),
                       sample("claude-new-9", input: 1e6, cacheRead: 0, cost: 6), sample("claude-new-9", input: 2e6, cacheRead: 0, cost: 12)]
        XCTAssertEqual(try XCTUnwrap(ClaudePricing.learnRates(from: samples)["claude-new-9"]).input * 1e6, 6, accuracy: 0.001)
    }

    /// 공식 가격표 (12/23 확인): 배운 게 없을 때
    func testListPrices() throws {
        let expected: [String: (Double, Double)] = [
            "claude-fable-5-2": (8, 0.2), "claude-mythos-5-2": (8, 0.2), "claude-fable-5-1": (10, 0.25), "claude-opus-5-6": (4, 0.2),
            "claude-opus-5-5": (4, 0.2), "claude-opus-5": (5, 0.5), "claude-opus-4-8": (5, 0.5),
            "claude-opus-4-1-20250805": (15, 1.5), "us.anthropic.claude-opus-5-6-v1:0": (4, 0.2), "claude-sonnet-5-6[1m]": (2, 0.1), "claude-sonnet-5-6": (2, 0.1),
            "claude-sonnet-4-6": (3, 0.3), "claude-haiku-5-5": (0.1, 0.01), "claude-haiku-4-5-20251001": (1, 0.1),
        ]
        for (model, price) in expected {
            let rate = try XCTUnwrap(ClaudePricing.rate(for: model, learned: [:]), model)
            XCTAssertEqual(rate.input * 1e6, price.0, accuracy: 1e-9, model)
            XCTAssertEqual(rate.cacheRead * 1e6, price.1, accuracy: 1e-9, model)
        }
    }

    /// 처음 보는 버전은 같은 계열의 가장 새 가격, 모르는 계열은 셈하지 않는다. 배운 단가가 있으면 그것이 먼저다
    func testUnknownVersionsBorrowFromTheFamily() throws {
        XCTAssertEqual(try XCTUnwrap(ClaudePricing.rate(for: "claude-opus-7", learned: [:])).input * 1e6, 4, accuracy: 1e-9)
        XCTAssertNil(ClaudePricing.rate(for: "some-local-model", learned: [:]))
        let learned = ["claude-opus-7": ClaudeRate(input: 3e-6, cacheRead: 1e-7)]
        XCTAssertEqual(ClaudePricing.rate(for: "claude-opus-7", learned: learned), learned["claude-opus-7"])
        XCTAssertEqual(ClaudePricing.rate(for: "claude-opus-7-1", learned: learned), learned["claude-opus-7"])
    }
}
