import AppKit
import IOKit.ps
import CheomaShared
import SwiftUI

/// `Cheoma --bench [초]`: 상황마다 이 앱이 CPU를 얼마나 쓰는지 잰다 (개발용, 최적화 전후 비교).
/// 노치 창은 앱과 똑같이 닫힌 채로 띄웠다가 펼친다. 1% 불투명도에 마우스도 통과시켜서 화면에는 사실상 보이지 않는다. 팬은 건드리지 않는다.
@MainActor
enum Benchmark {
    /// only가 있으면 그 탭만 잰다 (프로파일러를 붙여서 볼 때)
    static func run(seconds: TimeInterval, only: DashboardTab? = nil) {
        NSApplication.shared.setActivationPolicy(.prohibited)
        NSApp.finishLaunching()
        let savedTab = UserDefaults.standard.object(forKey: "dashboardTab")
        defer { UserDefaults.standard.set(savedTab, forKey: "dashboardTab") }

        if only == nil { measureSamplers() }

        let stats = StatsStore(savesHistory: false)
        let fans = FanController()
        let model = NotchModel()
        stats.start()
        let panel = OverlayPanel(size: .zero)
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
        panel.ignoresMouseEvents = true
        panel.alphaValue = 0.01
        let hosting = FirstMouseHostingView(rootView: NotchView(model: model, stats: stats, fans: fans, agents: AgentStore.preview()))
        hosting.sizingOptions = []
        let fitter = NotchPanelFitter(model: model, panel: panel, canvas: hosting)
        defer { withExtendedLifetime(fitter) {} }
        if let screen = NSScreen.main { fitter.place(on: screen.frame) }
        panel.orderFrontRegardless()

        print("== 상황별 CPU 사용률 (\(Int(seconds))초씩)")
        if only == nil { measure("대시보드 닫힘", seconds: seconds) }

        for tab in DashboardTab.allCases where only == nil || tab == only {
            model.previewOpen(tab)
            stats.isDashboardOpen = true
            stats.showsApps = tab == .apps
            stats.showsFans = tab == .fans || tab == .thermal
            // 열리는 애니메이션이 끝난 뒤부터 잰다
            AppEventLoop.run(for: 1.5)
            measure("\(tab.rawValue) 탭 열림", seconds: seconds)
        }
        if only == nil {
            // 창이 줄어든 뒤에도 배치가 이어지지 않는지
            model.previewClose()
            stats.isDashboardOpen = false
            AppEventLoop.run(for: 1.5)
            measure("다시 닫은 뒤", seconds: seconds)
            measureMoves(model: model, stats: stats)
        }
        panel.orderOut(nil)
    }

    private static func measure(_ name: String, seconds: TimeInterval) {
        let start = Counters.now, wallStart = Date()
        AppEventLoop.run(for: seconds)
        let elapsed = Date().timeIntervalSince(wallStart), used = Counters.now - start
        print(name.padding(toLength: 14, withPad: " ", startingAt: 0)
              + String(format: "%6.2f%%   그래프 %5.1f번/초   배치 %7.1f번/초",
                       used.cpu / elapsed * 100, used.draws / elapsed, used.layouts / elapsed))
    }

    // MARK: 움직일 때

    private static let moveRepeats = 3
    /// SwiftUI는 스프링이 멎은 뒤에도 0.3초쯤 더 배치한다. 그것까지 센다
    private static let moveTail: TimeInterval = 0.5

    /// 펼치고 닫을 때, 마우스가 스쳐 갈 때마다 드는 CPU와 배치 횟수.
    /// 움직이는 동안의 배치가 화면이 새로 그려지는 횟수(붙어 있는 모니터 주사율의 합)를 크게 넘으면 헛도는 것이다
    private static func measureMoves(model: NotchModel, stats: StatsStore) {
        let rates = NSScreen.screens.map { String($0.maximumFramesPerSecond) }.joined(separator: " + ")
        print("== 움직일 때마다 (\(moveRepeats)번 평균, 화면 주사율 \(rates)Hz)")
        for tab in [DashboardTab.overview, .agents] {
            var opening: [Move] = [], closing: [Move] = []
            for _ in 0..<moveRepeats {
                opening.append(move { model.previewOpen(tab); stats.isDashboardOpen = true })
                closing.append(move { model.previewClose(); stats.isDashboardOpen = false })
            }
            report("\(tab.rawValue) 펼치기", opening)
            report("\(tab.rawValue) 닫기", closing)
        }
        report("마우스 스침", (0..<moveRepeats).map { _ in
            move {
                model.updateMouse(inHotZone: true, inOpenZone: true)
                // 0.18초 머물면 펼쳐진다
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { model.updateMouse(inHotZone: false, inOpenZone: false) }
            }
        })
    }

    private struct Move {
        /// 끝까지 쓴 것
        let total: Counters
        /// 스프링이 움직이는 동안 초당 배치
        let layoutsPerSecond: Double
    }

    private static func move(_ change: () -> Void) -> Move {
        let start = Counters.now, wallStart = Date()
        change()
        AppEventLoop.run(for: NotchView.settlingDuration)
        let layoutsPerSecond = (Counters.now - start).layouts / Date().timeIntervalSince(wallStart)
        AppEventLoop.run(for: moveTail)
        return Move(total: Counters.now - start, layoutsPerSecond: layoutsPerSecond)
    }

    private static func report(_ name: String, _ moves: [Move]) {
        let average = { (value: (Move) -> Double) in moves.map(value).reduce(0, +) / Double(max(moves.count, 1)) }
        print(name.padding(toLength: 14, withPad: " ", startingAt: 0)
              + String(format: "CPU %.3f초   배치 %5.0f번 (초당 %.0f번)", average(\.total.cpu), average(\.total.layouts), average(\.layoutsPerSecond)))
    }

    /// 지금까지 쓴 CPU 시간(모든 스레드, 초)과 그래프를 그린 횟수, 창을 배치한 횟수
    private struct Counters {
        let cpu, draws, layouts: Double

        @MainActor static var now: Counters {
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            let seconds = { (time: timeval) in Double(time.tv_sec) + Double(time.tv_usec) / 1e6 }
            return Counters(cpu: seconds(usage.ru_utime) + seconds(usage.ru_stime),
                            draws: Double(TimeGraph.drawCount), layouts: Double(HostingLayoutCounter.count))
        }

        static func - (end: Counters, start: Counters) -> Counters {
            Counters(cpu: end.cpu - start.cpu, draws: end.draws - start.draws, layouts: end.layouts - start.layouts)
        }
    }

    /// 센서마다 한 번 읽는 데 걸리는 시간
    private static func measureSamplers() {
        print("== 센서 한 번 읽기 (20번 평균)")
        let cpu = CPUSampler()
        let memory = MemorySampler()
        let gpu = GPUSampler()
        let network = NetworkSampler()
        let disk = DiskSampler()
        let power = PowerSampler()
        let thermal = ThermalSampler()
        let apps = AppUsageSampler()
        time("CPU") { _ = cpu.sample() }
        time("메모리") { _ = memory.sample() }
        time("GPU") { _ = gpu.sample() }
        time("네트워크") { _ = network.sample() }
        time("디스크") { _ = disk.sample() }
        time("전력") { _ = power.sample() }
        let energy = IOReportEnergy()
        let smc = SMC()
        time("  └ IOReport") { _ = energy?.sample() }
        time("  └ SMC PSTR·PDTR") { _ = smc?.float("PSTR"); _ = smc?.float("PDTR") }
        time("  └ 어댑터 정보") { _ = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() }
        time("  └ 남은 시간 추정") { _ = IOPSGetTimeRemainingEstimate() }
        time("온도 전체 (\(thermal.sensorCount)개)") { _ = thermal.sample() }
        time("팬 RPM만") { _ = thermal.sampleFans() }
        time("앱별 사용량") { _ = apps.sample() }
    }

    private static func time(_ name: String, _ body: () -> Void) {
        body()  // 처음 한 번은 캐시를 채우느라 느릴 수 있어서 빼고 잰다
        let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        for _ in 0..<20 { body() }
        let milliseconds = Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start) / 20 / 1e6
        print(name.padding(toLength: 20, withPad: " ", startingAt: 0) + String(format: "%7.3f ms", milliseconds))
    }
}
