import Foundation

/// 프로세스가 GPU 드라이버에 연 통로(클라이언트)마다 지금까지 쓴 GPU 시간.
/// `IOAccelerator` 아래 클라이언트의 `AppUsage`에 누적 시간(accumulatedGPUTime)이 적혀 있다. 다른 계정 · 시스템 프로세스 것도 권한 없이 읽힌다.
/// 모두 더하면 맞지만 프로세스마다의 몫은 여럿이 나눠 쓸 때 틀려서, 앱별로는 보여 주지 않는다 (docs/NOTES.md의 "센서")
struct GPUTimes {
    /// 레지스트리 번호(다시 쓰이지 않는다) → 쓴 시간(ns)
    var clients: [UInt64: UInt64]
    /// 읽은 시각 (MonotonicClock)
    var time: TimeInterval

    /// 이보다 오래 못 쟀으면(잠자기 등) 그 사이 평균은 지금과 상관없다
    private static let maximumInterval: TimeInterval = 30

    static func read() -> GPUTimes {
        var clients: [UInt64: UInt64] = [:]
        IORegistry.forEach(matching: "IOAccelerator") { accelerator in
            IORegistry.forEachChild(of: accelerator) { service in
                // 클라이언트 대부분은 GPU를 쓴 적이 없어 비어 있다
                guard let usage = IORegistry.property("AppUsage", of: service) as? [[String: Any]], let time = nanoseconds(in: usage),
                      let id = IORegistry.entryID(of: service) else { return }
                clients[id] = time
            }
        }
        return GPUTimes(clients: clients, time: MonotonicClock.now)
    }

    /// old 뒤로 GPU를 쓴 시간의 비율 (내내 썼으면 1). 간격이 0이거나 너무 길면 nil
    func busyShare(since old: GPUTimes) -> Double? {
        let elapsed = time - old.time
        guard elapsed > 0, elapsed <= Self.maximumInterval else { return nil }
        let used = clients.reduce(0.0) { total, client in
            // 그 사이 새로 연 통로는 쓴 시간이 모두 이번 것이다. 닫힌 통로가 마지막에 쓴 시간은 알 수 없어 빠진다
            let before = old.clients[client.key] ?? 0
            return client.value > before ? total + Double(client.value - before) : total
        }
        return used / 1e9 / elapsed
    }

    /// 통로 하나가 쓴 시간의 합. 시간이 하나도 적혀 있지 않으면 nil (0초와 구별해야 드라이버 값으로 넘어갈 수 있다)
    static func nanoseconds(in usage: [[String: Any]]) -> UInt64? {
        let times = usage.compactMap { $0.int64("accumulatedGPUTime") }
        return times.isEmpty ? nil : times.reduce(0) { $0 + UInt64(max($1, 0)) }
    }
}

/// GPU 사용률: 지난번 뒤로 모든 프로세스가 GPU를 쓴 시간의 합. 다른 값은 쓰지 않는다 (잰 것은 docs/NOTES.md의 "센서")
/// - 드라이버의 `Device Utilization %`(활성 상태 보기의 GPU 기록): GPU가 꽉 차 있어도 몇 %로 나올 때가 있다
/// - GPU가 깨어 있던 시간(IOReport): 짧은 작업 사이의 쉬는 시간까지 세어서 실제 33%가 62%로 나온다
final class GPUSampler {
    private let readTimes: () -> GPUTimes
    private let driverValue: () -> Double?
    private var previous: GPUTimes?

    init(readTimes: @escaping () -> GPUTimes = GPUTimes.read, driverValue: @escaping () -> Double? = GPUSampler.deviceUtilization) {
        self.readTimes = readTimes
        self.driverValue = driverValue
    }

    /// 처음 한 번은 기준만 잡고 nil
    func sample() -> Double? {
        let times = readTimes()
        defer { previous = times }
        // 프로세스별 시간을 알려 주지 않는 드라이버(다른 GPU, 바뀐 macOS)면 드라이버 값이라도 보여 준다
        guard !times.clients.isEmpty else { return driverValue() }
        return previous.flatMap { times.busyShare(since: $0) }.map { min($0, 1) }
    }

    private static func deviceUtilization() -> Double? {
        IORegistry.property("PerformanceStatistics", matching: "IOAccelerator").lazy
            .compactMap { ($0 as? [String: Any])?.double("Device Utilization %") }.first.map { $0 / 100 }
    }
}
