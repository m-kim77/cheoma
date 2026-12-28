import AppKit

/// 앱과 똑같이 `NSApp.run()`으로 이벤트를 돌리며 기다린다 (`--bench`, 배치 횟수를 세는 테스트).
///
/// macOS 26은 SDK 26 이상으로 링크한 프로그램을 `NSApp.run()` 안에서만 화면 주사율에 맞춰 그린다.
/// `RunLoop.main.run(until:)`이나 `NSApp.nextEvent`로 기다리면 맞춰 주는 곳이 없어서, SwiftUI 애니메이션이 도는 동안
/// 코어 하나를 다 쓰며 초당 수만 번 다시 배치한다. 앱에서는 일어나지 않는 일이라 재는 값이 틀린다
@MainActor
enum AppEventLoop {
    static func run(for seconds: TimeInterval) {
        let app = NSApplication.shared
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            app.stop(nil)
            // stop은 이벤트를 하나 처리하고 나서야 멈춘다
            if let wake = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
                                             windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) {
                app.postEvent(wake, atStart: true)
            }
        }
        app.run()
    }
}
