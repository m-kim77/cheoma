import ApplicationServices
import Foundation

/// 메뉴 실행과 ⌘V 대체 경로 모두 실행 직전에 같은 검사를 거친다.
@MainActor
struct DictationPasteExecutor {
    enum Outcome: Equatable {
        case pasted(DictationInsertionRoute)
        case menuUnconfirmed
        case focusChanged
        case clipboardChanged
        case secure
        case keyFailed
    }

    enum Destination { case ready, changed, secure }

    var destination: (pid_t) async -> Destination = { pid in
        await Task.detached(priority: .userInitiated) {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, DictationFocus.messagingTimeout)
            var focused: CFTypeRef?
            let focusError = AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focused)
            if focusError == .cannotComplete { return Destination.changed }
            var subrole: CFTypeRef?
            if let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() {
                let field = focused as! AXUIElement
                AXUIElementSetMessagingTimeout(field, DictationFocus.messagingTimeout)
                let error = AXUIElementCopyAttributeValue(field, kAXSubroleAttribute as CFString, &subrole)
                if error == .cannotComplete { return Destination.changed }
            }
            if subrole as? String == kAXSecureTextFieldSubrole { return .secure }
            guard DictationFocus.focusedApplicationPID() == pid else { return .changed }
            let enabled = DictationFocus.isSecureInputEnabled
            let holder = enabled ? DictationFocus.secureInputHolderPID : nil
            return DictationFocus.secureInputBlocks(isEnabled: enabled, holder: holder, target: pid) ? .secure : .ready
        }.value
    }
    var postKey: (pid_t) async -> Bool = { await DictationPasteKey.post(keyCode: DictationPasteKey.current(), to: $0) }

    func paste(pid: pid_t?, menu: (() async -> AXError)?, clipboardUnchanged: () -> Bool = { true }) async -> Outcome {
        guard let pid else { return .focusChanged }
        if let menu {
            if let blocked = await blockedOutcome(pid, clipboardUnchanged: clipboardUnchanged) { return blocked }
            switch await menu() {
            case .success: return .pasted(.menuPaste)
            case .cannotComplete: return .menuUnconfirmed
            default: break
            }
        }
        if let blocked = await blockedOutcome(pid, clipboardUnchanged: clipboardUnchanged) { return blocked }
        return await postKey(pid) ? .pasted(.commandV) : .keyFailed
    }

    private func blockedOutcome(_ pid: pid_t, clipboardUnchanged: () -> Bool) async -> Outcome? {
        let current = await destination(pid)
        guard clipboardUnchanged() else { return .clipboardChanged }
        return switch current {
        case .ready: nil
        case .changed: .focusChanged
        case .secure: .secure
        }
    }
}
