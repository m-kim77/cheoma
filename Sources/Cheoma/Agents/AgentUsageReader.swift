import Foundation

/// 에이전트 기록 파일에서 사용량과 최근 세션을 읽는다 (내 맥 안의 파일만, 네트워크 없음).
/// - Codex: ~/.codex/sessions/**/rollout-*.jsonl 의 token_count 이벤트 → rate_limits (5시간 · 1주 사용 %, 리셋 시각)
/// - Claude Code: ~/.claude*/projects/**/*.jsonl (설정 폴더마다 계정 하나) → 오늘 · 지금 5시간 구간의 비용과 토큰, 세션 제목
/// 파일에 남은 한도는 이 맥의 터미널에서 마지막으로 쓴 때 값이라, CLI에 물은 값(`AgentLimitsPoller`)을 받아 새것을 고른다.
/// 파일마다 어디까지 읽었는지 기억해서 바뀐 부분만 이어서 읽는다. 바뀐 게 없으면 파일 상태만 확인한다. 백그라운드 큐에서 부른다
final class AgentUsageReader {
    /// 이 시간 안에 바뀐 Claude 기록만 읽는다 (오늘 + 진행 중인 5시간 구간을 찾으려면 그 앞의 빈 시간까지 필요하다)
    static let usageWindow: TimeInterval = 48 * 3_600
    static let recentWindow: TimeInterval = 24 * 3_600
    static let blockLength: TimeInterval = 5 * 3_600
    /// 로그인이 없다는 답보다 상태 줄을 믿는 시간
    private static let statusLineTrust: TimeInterval = 24 * 3_600
    static let maxRecentSessions = 30

    private let home: String
    private let environment: [String: String]
    private let lock = NSLock()
    var buffer = [UInt8]()

    // Claude
    private var claudeAccounts: [String: ClaudeAccount] = [:]
    var modelIndexes: [String: Int] = [:]
    var modelNames: [String] = []
    private var costSamples: [String: (stat: JSONLFile.Stat, sample: CostStateSample?)] = [:]
    /// 배운 모델별 단가. 한 번 배운 것은 그 세션이 목록에서 밀려나도 둔다
    private var rates: [String: ClaudeRate] = [:]

    // Codex (폴더마다)
    private var codexHomes: [String: CodexHome] = [:]

    // Antigravity CLI 대화 목록 (DB · WAL 파일이 바뀌었을 때만 다시 읽는다)
    private var antigravityRecords: (stamp: [JSONLFile.Stat?], records: [RecordedSession])?

    // 계정 파일 (바뀌었을 때만 다시 읽는다)
    private var accountFiles: [String: (stat: JSONLFile.Stat, claude: AgentAccounts.Claude?, codex: AgentAccounts.Codex?)] = [:]

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
         environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.home = home.path
        self.environment = environment
    }

    /// live: CLI에 물은 계정별 한도 (설정 폴더 · CODEX_HOME 경로 → 한도)
    func read(live: [String: LimitSnapshot] = [:], now: Double = Date().timeIntervalSince1970) -> AgentUsage {
        lock.lock()
        defer { lock.unlock() }
        var usage = AgentUsage()
        var sessions: [RecordedSession] = []

        let dirs = Self.claudeConfigDirs(home: URL(fileURLWithPath: home), environment: environment).map(\.path)
        for dir in dirs {
            let account = claudeAccounts[dir] ?? ClaudeAccount(dir: dir)
            claudeAccounts[dir] = account
            refreshClaude(account, now: now)
        }
        claudeAccounts = claudeAccounts.filter { dirs.contains($0.key) }
        learnRates(accounts: dirs.compactMap { claudeAccounts[$0] }, now: now)
        for dir in dirs {
            guard let account = claudeAccounts[dir],
                  FileManager.default.fileExists(atPath: dir + "/projects") || FileManager.default.fileExists(atPath: dir + "/.claude.json")
            else { continue }
            usage.claude.append(summarize(account, live: live[dir], now: now))
            sessions += recentSessions(account, now: now)
        }

        let codexDirs = Self.codexHomes(home: URL(fileURLWithPath: home), environment: environment).map(\.path)
        for dir in codexDirs {
            let state = codexHomes[dir] ?? CodexHome(dir: dir)
            codexHomes[dir] = state
            let recorded = refreshCodex(state, now: now, sessions: &sessions)
            let login = codexAccount(codexHome: dir)
            guard login != nil || recorded != nil else { continue }
            usage.codex.append(Self.codexAccount(CodexAccountUsage(account: state.name, home: dir, login: login, usage: recorded), live: live[dir]))
        }
        codexHomes = codexHomes.filter { codexDirs.contains($0.key) }

        sessions += readAntigravity(now: now)

        // 이어 한 Codex 세션은 기록 파일이 여러 개라 같은 세션이 두 번 나온다. 가장 최근 것만 남긴다
        var seen = Set<String>()
        let unique = sessions.sorted { $0.lastActivity > $1.lastActivity }.filter { seen.insert("\($0.kind.rawValue):\($0.id)").inserted }
        usage.recentSessions = Array(unique.prefix(Self.maxRecentSessions))
        usage.local = LocalModelReader.read()
        return usage
    }

    private func readAntigravity(now: Double) -> [RecordedSession] {
        let path = AntigravityRecords.databasePath(home: home)
        let stamp = [JSONLFile.stat(path), JSONLFile.stat(path + "-wal")]
        guard stamp[0] != nil else { return [] }
        let since = Date(timeIntervalSince1970: now - Self.recentWindow)
        if let cached = antigravityRecords, cached.stamp == stamp {
            return cached.records.filter { $0.lastActivity >= since }
        }
        let records = AntigravityRecords.read(path: path, since: since)
        antigravityRecords = (stamp, records)
        return records
    }

    // MARK: - 설정 폴더

    /// Claude Code 설정 폴더들: $CLAUDE_CONFIG_DIR, ~/.claude, 그리고 projects/가 있는 ~/.claude-* (계정마다 하나).
    /// 링크로 이어진 폴더도 사용자가 쓰는 경로 그대로 준다: Claude Code는 로그인을 CLAUDE_CONFIG_DIR 글자 그대로의 이름으로 키체인에 둔다
    static func claudeConfigDirs(home: URL, environment: [String: String]) -> [URL] {
        let manager = FileManager.default
        var result: [URL] = []
        func add(_ url: URL) {
            let standardized = url.standardizedFileURL
            let target = standardized.resolvingSymlinksInPath().path
            var isDirectory: ObjCBool = false
            guard manager.fileExists(atPath: target, isDirectory: &isDirectory), isDirectory.boolValue,
                  !result.contains(where: { $0.resolvingSymlinksInPath().path == target }) else { return }
            result.append(standardized)
        }
        add(home.appendingPathComponent(".claude"))
        let others = (try? manager.contentsOfDirectory(atPath: home.path)) ?? []
        for name in others.sorted() where name.hasPrefix(".claude-") {
            let dir = home.appendingPathComponent(name)
            // 써 본 계정(projects/) 또는 로그인만 한 계정(.claude.json)
            if manager.fileExists(atPath: dir.appendingPathComponent("projects").path)
                || manager.fileExists(atPath: dir.appendingPathComponent(".claude.json").path) { add(dir) }
        }
        if let custom = environment["CLAUDE_CONFIG_DIR"], !custom.isEmpty {
            add(URL(fileURLWithPath: (custom as NSString).expandingTildeInPath))
        }
        return result
    }

    static func codexHome(home: URL, environment: [String: String]) -> URL {
        if let custom = environment["CODEX_HOME"], !custom.isEmpty { return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath) }
        return home.appendingPathComponent(".codex")
    }

    /// Codex 폴더들: ~/.codex, auth.json이나 sessions/가 있는 ~/.codex-* (CODEX_HOME으로 쓰는 계정마다 하나), $CODEX_HOME
    static func codexHomes(home: URL, environment: [String: String]) -> [URL] {
        let manager = FileManager.default
        var result: [URL] = []
        func add(_ url: URL) {
            let standardized = url.standardizedFileURL.resolvingSymlinksInPath()
            var isDirectory: ObjCBool = false
            guard manager.fileExists(atPath: standardized.path, isDirectory: &isDirectory), isDirectory.boolValue,
                  !result.contains(where: { $0.path == standardized.path }) else { return }
            result.append(standardized)
        }
        add(home.appendingPathComponent(".codex"))
        let others = (try? manager.contentsOfDirectory(atPath: home.path)) ?? []
        for name in others.sorted() where name.hasPrefix(".codex-") {
            let dir = home.appendingPathComponent(name)
            if manager.fileExists(atPath: dir.appendingPathComponent("auth.json").path)
                || manager.fileExists(atPath: dir.appendingPathComponent("sessions").path) { add(dir) }
        }
        if let custom = environment["CODEX_HOME"], !custom.isEmpty {
            add(URL(fileURLWithPath: (custom as NSString).expandingTildeInPath))
        }
        return result
    }

    // MARK: - Claude

    private func refreshClaude(_ account: ClaudeAccount, now: Double) {
        let windowStart = now - Self.usageWindow
        let projects = account.dir + "/projects"
        var sessionFiles: [(path: String, stat: JSONLFile.Stat)] = []
        var transcripts: [(path: String, stat: JSONLFile.Stat, isSubagent: Bool, session: String)] = []
        for (project, isDirectory) in JSONLFile.list(projects) where isDirectory {
            let folder = projects + "/" + project
            let entries = JSONLFile.list(folder)
            var activeSessions = Set<String>()
            for (name, isDirectory) in entries where !isDirectory && name.hasSuffix(".jsonl") {
                let path = folder + "/" + name
                guard let stat = JSONLFile.stat(path) else { continue }
                let session = String(name.dropLast(6))
                sessionFiles.append((path, stat))
                transcripts.append((path, stat, false, session))
                if stat.mtime >= windowStart { activeSessions.insert(session) }
            }
            // 하위 에이전트 기록은 부모 세션이 최근에 움직였을 때만 찾는다 (오래된 세션 폴더 수천 개를 매번 훑지 않으려고)
            for (name, isDirectory) in entries where isDirectory && activeSessions.contains(name) {
                for path in Self.jsonlFiles(under: folder + "/" + name, depth: 4) {
                    guard let stat = JSONLFile.stat(path) else { continue }
                    transcripts.append((path, stat, true, name))
                }
            }
        }
        account.sessionFiles = sessionFiles

        var needsReset = false
        var alive = Set<String>()
        for item in transcripts {
            alive.insert(item.path)
            if let file = account.files[item.path] {
                if file.stat == item.stat { continue }
                // 파일이 바뀌어 쓰였거나 줄어들었으면 처음부터 다시 읽는다 (중복 제거 상태가 꼬이지 않게 계정 전체를)
                if file.stat.inode != item.stat.inode || item.stat.size < file.offset {
                    needsReset = true
                    break
                }
                file.stat = item.stat
                parseClaude(file, path: item.path, account: account, windowStart: windowStart)
            } else if item.stat.mtime >= windowStart {
                let file = ClaudeFile(stat: item.stat, isSubagent: item.isSubagent, sessionID: item.session)
                account.files[item.path] = file
                parseClaude(file, path: item.path, account: account, windowStart: windowStart)
            }
        }
        if needsReset {
            account.reset()
            refreshClaude(account, now: now)
            return
        }
        if account.files.count > alive.count { account.files = account.files.filter { alive.contains($0.key) } }
        if account.needsSort {
            account.records.sort { $0.time < $1.time }
            account.needsSort = false
        }
        if let first = account.records.first, first.time < windowStart {
            account.records.removeAll { $0.time < windowStart }
        }
    }

    private func parseClaude(_ file: ClaudeFile, path: String, account: ClaudeAccount, windowStart: Double) {
        file.offset = JSONLFile.readLines(path: path, from: file.offset, to: file.stat.size, buffer: &buffer) { line in
            parseClaudeLine(line, file: file, account: account, windowStart: windowStart)
        }
    }

    static func jsonlFiles(under dir: String, depth: Int) -> [String] {
        guard depth > 0 else { return [] }
        var result: [String] = []
        for (name, isDirectory) in JSONLFile.list(dir) {
            let path = dir + "/" + name
            if isDirectory {
                result += jsonlFiles(under: path, depth: depth - 1)
            } else if name.hasSuffix(".jsonl") {
                result.append(path)
            }
        }
        return result
    }

    /// 최근에 끝난 세션들의 cost-state로 모델별 단가를 배운다. 바뀐 파일만 끝부분을 다시 읽는다
    private func learnRates(accounts: [ClaudeAccount], now: Double) {
        var changed = false
        var wanted = Set<String>()
        for account in accounts {
            // 최근 24시간 세션은 모두 (세션 비용에 쓴다), 그보다 오래된 것은 최근 60개만
            let sorted = account.sessionFiles.sorted { $0.stat.mtime > $1.stat.mtime }
            for (index, item) in sorted.enumerated() where index < 60 || item.stat.mtime >= now - Self.recentWindow {
                wanted.insert(item.path)
                if costSamples[item.path]?.stat == item.stat { continue }
                costSamples[item.path] = (item.stat, readCostState(path: item.path, stat: item.stat))
                changed = true
            }
        }
        if costSamples.count > wanted.count {
            costSamples = costSamples.filter { wanted.contains($0.key) }
            changed = true
        }
        if changed { rates.merge(ClaudePricing.learnRates(from: costSamples.values.compactMap(\.sample))) { _, new in new } }
    }

    private func modelRates() -> [ClaudeRate?] {
        modelNames.map { ClaudePricing.rate(for: $0, learned: rates) }
    }

    private func summarize(_ account: ClaudeAccount, live: LimitSnapshot?, now: Double) -> ClaudeUsage {
        let info = claudeAccount(configDir: account.dir)
        let name = URL(fileURLWithPath: account.dir).lastPathComponent
        let statusLine = ClaudeStatusLine.load(account: name, home: URL(fileURLWithPath: home))
        let limits = Self.claudeLimits(live: live, cached: info?.cachedLimits,
                                       statusLine: statusLine.map { LimitSnapshot(windows: $0.windows, date: $0.updatedAt) })
        let cost = cost(of: account, fiveHour: limits?.windows.accountWide.first { $0.windowMinutes == 300 }, now: now)
        return ClaudeUsage(account: name, todayCostUSD: cost.today, todayTokens: cost.todayTokens,
                           blockCostUSD: cost.block, blockStartedAt: cost.blockStart, blockEndsAt: cost.blockStart?.addingTimeInterval(Self.blockLength),
                           limits: limits?.windows ?? [], limitsUpdatedAt: limits?.date,
                           // 구독이 아닌 계정(API 키 · Console)도 한도가 없다. 요금제가 적혀 있을 때만 로그인이 풀린 것이다
                           isSignedOut: limits?.isSignedOut == true && info?.plan != nil,
                           configDir: account.dir, email: info?.email, plan: info?.plan)
    }

    /// 서버에서 받은 값(CLI에 물은 것, Claude Code가 저장해 둔 것) 중 새것에, 그 뒤에 온 상태 줄 값을 합친다
    static func claudeLimits(live: LimitSnapshot?, cached: LimitSnapshot?, statusLine: LimitSnapshot?) -> LimitSnapshot? {
        let fetched = [live, cached].compactMap { $0 }.max { $0.date < $1.date }
        // 요즘 터미널 세션이 한도를 받았는데 로그인이 없다고 하면, 로그인이 셸 환경(토큰 변수)에만 있는 것이다
        if let statusLine, let fetched, fetched.isSignedOut, fetched.date.timeIntervalSince(statusLine.date) < statusLineTrust { return statusLine }
        guard let statusLine, statusLine.date > (fetched?.date ?? .distantPast) else { return fetched }
        guard let fetched else { return statusLine }
        // 상태 줄 파일에는 초기화가 지나 빠진 구간이 옛 값으로 남아 있다 (ClaudeStatusLine.receive). 서버에서 받은 값을 덮지 않게 뺀다
        let current = statusLine.windows.filter { $0.percent(at: statusLine.date) != nil }
        return LimitSnapshot(windows: UsageWindow.merging(fetched.windows, with: current), date: statusLine.date)
    }

    /// Codex 기록은 그 시각의 서버 값이라 믿을 수 있다: 기록과 물은 값 중 새것
    private static func codexAccount(_ recorded: CodexAccountUsage, live: LimitSnapshot?) -> CodexAccountUsage {
        guard let live, live.date > (recorded.usage?.updatedAt ?? .distantPast) else { return recorded }
        var account = recorded
        account.isSignedOut = live.isSignedOut && recorded.login?.mode != "apikey"
        account.usage = live.isSignedOut ? nil : CodexUsage(primary: live.windows.first, secondary: live.windows.dropFirst().first,
                                                            plan: live.plan, updatedAt: live.date)
        return account
    }

    private struct ClaudeCost {
        var today = 0.0
        var todayTokens = 0
        var block = 0.0
        var blockStart: Date?
    }

    /// 오늘과 지금 5시간 구간의 비용. 구독의 실제 구간(fiveHour)을 알면 그 구간으로, 모르면 ccusage처럼 셈한다
    private func cost(of account: ClaudeAccount, fiveHour: UsageWindow?, now: Double) -> ClaudeCost {
        let rates = modelRates()
        let todayStart = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: now)).timeIntervalSince1970
        let resets = fiveHour?.resetsAt?.timeIntervalSince1970 ?? 0
        let blockStart = resets > now ? resets - Self.blockLength : estimatedBlockStart(account, now: now)
        var result = ClaudeCost(blockStart: blockStart.map(Date.init(timeIntervalSince1970:)))
        for record in account.records {
            let cost = rates[record.model].map(record.billed.cost) ?? 0
            if record.time >= todayStart {
                result.today += cost
                result.todayTokens += record.tokens
            }
            if let blockStart, record.time >= blockStart { result.block += cost }
        }
        return result
    }

    /// ccusage와 같은 5시간 구간: 앞 요청과 5시간 넘게 떨어졌거나 구간이 5시간을 넘으면 새 구간. 시작은 정시로 내린다. 진행 중인 구간이 없으면 nil
    private func estimatedBlockStart(_ account: ClaudeAccount, now: Double) -> Double? {
        // 구간은 앞에서부터 이어 셈하므로 48시간이 지난 기록이 빠질 때마다 시작이 밀린다. 진행 중인 구간은 정한 대로 둔다
        if let known = account.blockStart, now < known + Self.blockLength { return known }
        var start: Double?
        var lastTime = -Double.infinity
        for record in account.records {
            if start.map({ record.time - $0 > Self.blockLength }) ?? true || record.time - lastTime > Self.blockLength {
                start = (record.time / 3_600).rounded(.down) * 3_600
            }
            lastTime = record.time
        }
        account.blockStart = start.flatMap { now < $0 + Self.blockLength ? $0 : nil }
        return account.blockStart
    }

    private func claudeAccount(configDir: String) -> AgentAccounts.Claude? {
        let homeURL = URL(fileURLWithPath: home)
        let path = AgentAccounts.claudeFile(configDir: URL(fileURLWithPath: configDir), home: homeURL).path
        return accountFile(path, claude: { AgentAccounts.claude(json: $0) })?.claude
    }

    private func codexAccount(codexHome: String) -> AgentAccounts.Codex? {
        accountFile(codexHome + "/auth.json", codex: { AgentAccounts.codex(authJSON: $0) })?.codex
    }

    private func accountFile(_ path: String, claude: ((Data) -> AgentAccounts.Claude?)? = nil,
                             codex: ((Data) -> AgentAccounts.Codex?)? = nil)
        -> (stat: JSONLFile.Stat, claude: AgentAccounts.Claude?, codex: AgentAccounts.Codex?)? {
        guard let stat = JSONLFile.stat(path) else {
            accountFiles[path] = nil
            return nil
        }
        if let cached = accountFiles[path], cached.stat == stat { return cached }
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        let entry = (stat: stat, claude: claude?(data), codex: codex?(data))
        accountFiles[path] = entry
        return entry
    }

    private func recentSessions(_ account: ClaudeAccount, now: Double) -> [RecordedSession] {
        let rates = modelRates()
        var subagents: [String: [Int: ClaudeTokens]] = [:]
        for file in account.files.values where file.isSubagent {
            subagents[file.sessionID, default: [:]].merge(file.billed, uniquingKeysWith: +)
        }
        var result: [RecordedSession] = []
        for item in account.sessionFiles where item.stat.mtime >= now - Self.recentWindow {
            guard let file = account.files[item.path], file.hasMessages else { continue }
            let billed = file.billed.merging(subagents[file.sessionID] ?? [:], uniquingKeysWith: +)
            let costs = billed.compactMap { model, tokens in rates[model].map(tokens.cost) }
            let estimate = costs.isEmpty ? nil : costs.reduce(0, +)
            // 끝난 세션은 cost-state가 정확하다. 이어 한 세션은 cost-state가 일부만 셀 수 있어서 큰 쪽을 쓴다
            let recorded = costSamples[item.path]?.sample?.totalCostUSD
            let cost: Double? = switch (estimate, recorded) {
            case let (a?, b?): max(a, b)
            case let (a, b): a ?? b
            }
            result.append(RecordedSession(id: file.sessionID, kind: .claude, cwd: file.cwd, title: file.title ?? file.summary,
                                          lastActivity: Date(timeIntervalSince1970: item.stat.mtime), costUSD: cost,
                                          lastMessage: file.lastMessage, isTurnComplete: file.isTurnComplete,
                                          account: URL(fileURLWithPath: account.dir).lastPathComponent, transcriptPath: item.path))
        }
        return result
    }

    // MARK: - Codex

    private func refreshCodex(_ home: CodexHome, now: Double, sessions: inout [RecordedSession]) -> CodexUsage? {
        let rollouts = Self.jsonlFiles(under: home.dir + "/sessions", depth: 4)
            .filter { ($0 as NSString).lastPathComponent.hasPrefix("rollout-") }
            .compactMap { path in JSONLFile.stat(path).map { (path: path, stat: $0) } }
        guard !rollouts.isEmpty else {
            home.files = [:]
            return nil
        }
        let recentStart = now - Self.recentWindow
        var alive = Set<String>()
        for item in rollouts where item.stat.mtime >= recentStart {
            alive.insert(item.path)
            let file: CodexFile
            if let existing = home.files[item.path] {
                if existing.stat == item.stat { continue }
                if existing.stat.inode != item.stat.inode || item.stat.size < existing.offset {
                    file = CodexFile(stat: item.stat)
                    home.files[item.path] = file
                } else {
                    file = existing
                    file.stat = item.stat
                }
            } else {
                file = CodexFile(stat: item.stat)
                home.files[item.path] = file
            }
            file.offset = JSONLFile.readLines(path: item.path, from: file.offset, to: item.stat.size, buffer: &buffer) { line in
                parseCodexLine(line, file: file)
            }
        }
        home.files = home.files.filter { alive.contains($0.key) }
        refreshCodexTitles(home)

        for (path, file) in home.files {
            guard let stat = rollouts.first(where: { $0.path == path })?.stat, stat.mtime >= recentStart else { continue }
            let id = file.sessionID ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            sessions.append(RecordedSession(id: id, kind: .codex, cwd: file.cwd, title: file.sessionID.flatMap { home.titles[$0] },
                                            lastActivity: Date(timeIntervalSince1970: stat.mtime), costUSD: nil,
                                            lastMessage: file.lastMessage, isTurnComplete: file.isTurnComplete, account: home.name, transcriptPath: path))
        }

        // 한도는 가장 최근 기록에서. 마지막 세션이 오류로 끝나면 rate_limits가 없어서 그 앞 파일들까지 끝부분을 본다
        var best = home.files.values.compactMap(\.limits).max { $0.time < $1.time }
        let newest = rollouts.sorted { $0.stat.mtime > $1.stat.mtime }.prefix(6)
        for item in newest {
            let limits: CodexLimits?
            if let cached = home.tails[item.path], cached.stat == item.stat {
                limits = cached.limits
            } else {
                let file = CodexFile(stat: item.stat)
                JSONLFile.readTail(path: item.path, size: item.stat.size, maxBytes: 512 << 10, buffer: &buffer) { line in
                    parseCodexLine(line, file: file)
                }
                limits = file.limits
                home.tails[item.path] = (item.stat, limits)
            }
            if let limits, limits.time > (best?.time ?? 0) { best = limits }
        }
        let newestPaths = Set(newest.map(\.path))
        home.tails = home.tails.filter { newestPaths.contains($0.key) }
        return best?.usage
    }

    /// session_index.jsonl: 세션 ID → 제목 (뒤에 적힌 것이 최신)
    private func refreshCodexTitles(_ home: CodexHome) {
        let path = home.dir + "/session_index.jsonl"
        guard let stat = JSONLFile.stat(path) else { return }
        var offset: Int64 = 0
        if let index = home.index {
            if index.stat == stat { return }
            if index.stat.inode == stat.inode, stat.size >= index.offset { offset = index.offset } else { home.titles = [:] }
        }
        offset = JSONLFile.readLines(path: path, from: offset, to: stat.size, buffer: &buffer) { line in
            if let (id, name) = parseCodexIndexLine(line) { home.titles[id] = name }
        }
        home.index = (stat, offset)
    }
}
