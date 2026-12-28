import XCTest
@testable import Cheoma

/// 프로세스들이 쓴 GPU 시간
final class GPUTimesTests: XCTestCase {
    /// 레지스트리 번호 → 쓴 시간(초)
    private func times(_ clients: [UInt64: Double], at time: TimeInterval) -> GPUTimes {
        GPUTimes(clients: clients.mapValues { UInt64($0 * 1e9) }, time: time)
    }

    /// 지난 시간으로 나눠 GPU를 내내 썼으면 1이다
    func testAddsUpEveryClient() throws {
        let before = times([1: 5, 2: 1, 3: 0], at: 10)
        let share = try XCTUnwrap(times([1: 5.5, 2: 1.3, 3: 0.2], at: 12).busyShare(since: before))
        XCTAssertEqual(share, 0.5, accuracy: 0.001)   // (0.5 + 0.3 + 0.2) / 2초
    }

    /// 통로를 닫으면 누적 시간이 통째로 사라진다. 새로 연 통로는 쓴 시간이 모두 이번 것이고, 줄어든 시간은 0으로 본다
    func testClosedNewAndResetClients() throws {
        let before = times([1: 900, 2: 3, 3: 50], at: 0)
        let share = try XCTUnwrap(times([2: 3.5, 3: 10, 4: 0.25], at: 1).busyShare(since: before))
        XCTAssertEqual(share, 0.75, accuracy: 0.001)
    }

    /// 잠자기 등으로 오래 못 쟀거나 같은 때 읽은 것이면 값이 없다
    func testNeedsAReasonableInterval() {
        let first = times([1: 0], at: 100)
        XCTAssertNil(times([1: 1], at: 100).busyShare(since: first))
        XCTAssertNil(times([1: 1], at: 400).busyShare(since: first))
        XCTAssertNotNil(times([1: 1], at: 104).busyShare(since: first))
    }

    /// macOS가 이름을 바꾸면 0초로 읽지 않고 모르는 것으로 친다 (그래야 드라이버 값으로 넘어간다)
    func testUsageWithoutTimesIsUnknown() {
        XCTAssertEqual(GPUTimes.nanoseconds(in: [["API": "Metal", "accumulatedGPUTime": 5], ["accumulatedGPUTime": 7]]), 12)
        XCTAssertNil(GPUTimes.nanoseconds(in: [["API": "Metal", "renamedGPUTime": 5]]))
        XCTAssertNil(GPUTimes.nanoseconds(in: []))
    }

    /// 실제 기기: 화면을 그리는 WindowServer가 늘 GPU를 쓴다 (다른 계정이지만 읽힌다)
    func testReadsThisMac() throws {
        let first = GPUTimes.read()
        try XCTSkipIf(first.clients.isEmpty, "이 GPU 드라이버는 프로세스별 시간을 알려 주지 않는다")
        XCTAssertTrue(first.clients.values.contains { $0 > 0 })
        usleep(200_000)
        XCTAssertLessThan(try XCTUnwrap(GPUTimes.read().busyShare(since: first)), 1.5)
    }
}

/// 전체 GPU 사용률
final class GPUSamplerTests: XCTestCase {
    /// 준비한 기록을 차례로 읽는 샘플러
    private func sampler(_ readings: [GPUTimes], driverValue: Double? = nil) -> GPUSampler {
        var rest = readings
        return GPUSampler(readTimes: { rest.removeFirst() }, driverValue: { driverValue })
    }

    private func times(_ clients: [UInt64: Double], at time: TimeInterval) -> GPUTimes {
        GPUTimes(clients: clients.mapValues { UInt64($0 * 1e9) }, time: time)
    }

    /// 드라이버 값은 GPU가 꽉 차 있어도 몇 %로 나올 때가 있다: 프로세스들이 쓴 시간을 더한다
    func testAddsUpEveryProcessInsteadOfTheDriverValue() throws {
        let sampler = sampler([times([1: 0, 2: 0, 3: 0], at: 0), times([1: 1, 2: 0.6, 3: 0.3], at: 2), times([1: 1, 2: 0.6, 3: 0.3], at: 4)], driverValue: 0.08)
        XCTAssertNil(sampler.sample())
        XCTAssertEqual(try XCTUnwrap(sampler.sample()), 0.95, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(sampler.sample()), 0)
    }

    /// 읽은 시각의 작은 어긋남으로 100%를 넘지 않는다
    func testNeverGoesOverOneHundredPercent() {
        let sampler = sampler([times([1: 0], at: 0), times([1: 1.02], at: 1)])
        _ = sampler.sample()
        XCTAssertEqual(sampler.sample(), 1)
    }

    /// 프로세스별 시간을 알려 주지 않는 드라이버에서는 드라이버 값이라도 보여 준다
    func testFallsBackToTheDriverValue() {
        XCTAssertEqual(sampler([times([:], at: 0)], driverValue: 0.42).sample(), 0.42)
    }
}
