import Foundation

/// 터미널 연동과 사용량에 쓰는 짧은 명령(tmux, osascript, 에이전트 CLI)을 실행하고 출력을 모은다.
/// 백그라운드 큐에서 부르는 동기 함수: 끝날 때까지(또는 시간이 다 될 때까지) 기다린다
enum AgentCommandRunner {
    struct Result {
        var status: Int32
        var output: String
        var error: String
        var timedOut: Bool
    }

    /// 실행 파일을 인자와 함께 돌린다. 시간이 넘으면 끝내고 timedOut = true.
    /// 실행 자체를 못 하면(파일 없음 등) 던진다
    static func run(_ executable: String, _ arguments: [String], input: String? = nil,
                    environment: [String: String]? = nil, directory: URL? = nil, timeout: TimeInterval) throws -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let environment { process.environment = environment }
        if let directory { process.currentDirectoryURL = directory }
        let outPipe = Pipe(), errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        let inPipe = input.map { _ in Pipe() }
        process.standardInput = inPipe ?? FileHandle.nullDevice

        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        try process.run()

        // 출력이 파이프 버퍼(64KB)보다 크면 자식이 쓰기에서 멈추므로, 끝나기를 기다리는 동안 따로 읽는다
        let output = PipeCollector(outPipe.fileHandleForReading)
        let error = PipeCollector(errPipe.fileHandleForReading)
        if let inPipe, let input {
            let handle = inPipe.fileHandleForWriting
            ignoreBrokenPipe(handle)
            DispatchQueue.global(qos: .userInitiated).async {
                try? handle.write(contentsOf: Data(input.utf8))
                try? handle.close()
            }
        }

        var timedOut = false
        if finished.wait(timeout: .now() + timeout) == .timedOut {
            timedOut = true
            process.terminate()
            if finished.wait(timeout: .now() + 0.5) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
                _ = finished.wait(timeout: .now() + 0.5)
            }
        }
        // 자식이 띄운 손자(tmux 서버 등)가 파이프를 물고 있어도 오래 기다리지 않는다
        let deadline = DispatchTime.now() + 0.5
        return Result(status: process.isRunning ? -1 : process.terminationStatus,
                      output: output.text(waitingUntil: deadline),
                      error: error.text(waitingUntil: deadline),
                      timedOut: timedOut)
    }

    /// 파이프를 끝까지(EOF) 읽어서 모아 둔다
    private final class PipeCollector: @unchecked Sendable {
        private var data = Data()
        private let lock = NSLock()
        private let done = DispatchSemaphore(value: 0)

        init(_ handle: FileHandle) {
            DispatchQueue.global(qos: .userInitiated).async { [self] in
                while true {
                    let chunk = handle.availableData
                    if chunk.isEmpty { break }
                    lock.withLock { data.append(chunk) }
                }
                done.signal()
            }
        }

        func text(waitingUntil deadline: DispatchTime) -> String {
            _ = done.wait(timeout: deadline)
            return lock.withLock { String(decoding: data, as: UTF8.self) }
        }
    }
}

// MARK: - 줄마다 JSON을 주고받는 CLI

extension AgentCommandRunner {
    /// 줄마다 JSON을 주고받는 CLI에 묻는다 (`codex app-server`, `claude`의 제어 요청). 임시 폴더에서 띄운다.
    /// 요청을 쓰고 입력을 열어 둔 채 `isAnswer`인 줄을 기다린다 (입력을 먼저 닫으면 답하기 전에 끝난다).
    /// 답을 받으면 CLI가 끝나기를 기다리지 않고 바로 돌려준다. 실행하지 못했거나, 답 없이 끝났거나, 시간이 넘으면 nil
    static func ask(_ executable: String, _ arguments: [String], requests: [[String: Any]], environment: [String: String],
                    timeout: TimeInterval, isAnswer: ([String: Any]) -> Bool) -> [String: Any]? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }

        let writer = input.fileHandleForWriting
        ignoreBrokenPipe(writer)
        let lines = LineReader(output.fileHandleForReading)
        let deadline = DispatchTime.now() + timeout
        for request in requests {
            guard let data = try? JSONSerialization.data(withJSONObject: request) else { continue }
            try? writer.write(contentsOf: data + Data("\n".utf8))
        }
        var answer: [String: Any]?
        while answer == nil, let line = lines.next(until: deadline) {
            guard let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], isAnswer(object) else { continue }
            answer = object
        }
        // 입력을 닫으면 CLI가 스스로 끝난다. 답이 없었으면 기다리지 않고 끝낸다
        lines.stop()
        try? writer.close()
        end(process, after: answer == nil ? 0 : 2)
        return answer
    }

    /// 상대가 먼저 끝난 파이프에 쓰면 SIGPIPE로 앱까지 죽는다. 그 대신 쓰기가 오류를 던지게 한다
    private static func ignoreBrokenPipe(_ handle: FileHandle) {
        _ = fcntl(handle.fileDescriptor, F_SETNOSIGPIPE, 1)
    }

    /// 스스로 끝날 시간을 준 뒤에도 남아 있으면 끝낸다
    private static func end(_ process: Process, after delay: TimeInterval) {
        let queue = DispatchQueue.global(qos: .utility)
        queue.asyncAfter(deadline: .now() + delay) {
            guard process.isRunning else { return }
            process.terminate()
            queue.asyncAfter(deadline: .now() + 1) {
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            }
        }
    }

    /// 출력을 줄마다 모아 둔다. 기다리는 쪽은 시간이 다 되면 그만둔다.
    /// 읽는 스레드를 붙잡아 두지 않는다: CLI가 띄운 다른 프로세스가 출력을 물고 있어도 묻기가 끝나면 놓는다
    private final class LineReader: @unchecked Sendable {
        /// 답은 몇 KB다. 이보다 많이 쏟아내면 그만 읽는다
        private static let maxBytes = 4 << 20

        private let handle: FileHandle
        private let lock = NSLock()
        private let arrived = DispatchSemaphore(value: 0)
        private var pending = Data()
        private var lines: [Data] = []
        private var received = 0
        private var isClosed = false

        init(_ handle: FileHandle) {
            self.handle = handle
            handle.readabilityHandler = { [weak self] handle in
                let chunk = handle.availableData
                guard let self, self.receive(chunk) else {
                    handle.readabilityHandler = nil
                    return
                }
            }
        }

        /// 그만 읽는다. 파일은 닫지 않는다 (읽는 중인 다른 스레드가 있으면 죽는다): 파이프가 놓일 때 닫힌다
        func stop() {
            handle.readabilityHandler = nil
        }

        /// 더 읽을지 돌려준다
        private func receive(_ chunk: Data) -> Bool {
            let isOpen = lock.withLock { () -> Bool in
                append(chunk)
                return !isClosed
            }
            arrived.signal()
            return isOpen
        }

        private func append(_ chunk: Data) {
            received += chunk.count
            if chunk.isEmpty || received > Self.maxBytes { isClosed = true }
            pending.append(chunk)
            while let newline = pending.firstIndex(of: 0x0A) {
                lines.append(Data(pending[pending.startIndex..<newline]))
                pending = Data(pending[pending.index(after: newline)...])
            }
        }

        /// 다음 줄. 출력이 끝났거나 시간이 다 되면 nil
        func next(until deadline: DispatchTime) -> Data? {
            while true {
                let (line, isClosed) = lock.withLock { (lines.isEmpty ? nil : lines.removeFirst(), self.isClosed) }
                if let line { return line }
                if isClosed || arrived.wait(timeout: deadline) == .timedOut { return nil }
            }
        }
    }

    /// CLI가 흔히 설치되는 폴더 (앱은 셸의 PATH를 받지 못해서 직접 본다)
    static func toolFolders(home: String = NSHomeDirectory()) -> [String] {
        ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.bun/bin",
         "\(home)/.npm-global/bin", "\(home)/.volta/bin", "\(home)/.cargo/bin", "\(home)/bin"]
    }

    /// CLI를 띄울 환경. npm으로 깐 CLI는 `#!/usr/bin/env node`인데 Finder에서 띄운 앱의 PATH(/usr/bin:/bin …)에는 node가 없다.
    /// 그래서 그 CLI가 있는 폴더(보통 node도 거기 있다)를 맨 앞에, 흔한 폴더를 맨 뒤에 붙인다
    static func environment(for executable: String, base: [String: String] = ProcessInfo.processInfo.environment,
                            home: String = NSHomeDirectory()) -> [String: String] {
        let inherited = (base["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin").split(separator: ":").map(String.init)
        var seen = Set<String>()
        let path = ([(executable as NSString).deletingLastPathComponent] + inherited + toolFolders(home: home)).filter { seen.insert($0).inserted }
        return base.merging(["PATH": path.joined(separator: ":")]) { _, new in new }
    }
}

extension AgentCommandRunner {
    /// 셸에 넘길 글자를 작은따옴표로 감싼다 (안의 작은따옴표도 안전하게)
    static func shellQuoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// 끝의 빈 줄을 지운다. ANSI 색 코드만 남은 줄도 빈 줄로 친다
    static func trimmingTrailingBlankLines(_ text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        while let last = lines.last, ANSIText.plain(last).allSatisfy(\.isWhitespace) {
            lines.removeLast()
        }
        return lines.joined(separator: "\n")
    }
}
