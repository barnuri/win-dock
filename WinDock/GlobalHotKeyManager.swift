import AppKit
import Carbon.HIToolbox

/// System-wide Windows shortcuts. Carbon hot keys need no Accessibility permission and
/// swallow the key press, so the front app never sees it.
final class GlobalHotKeyManager {
    static let shared = GlobalHotKeyManager()

    private static let signature: OSType = 0x5744_484B // "WDHK"
    private static let taskManagerID: UInt32 = 1

    private var hotKeyRefs: [EventHotKeyRef] = []
    private var eventHandler: EventHandlerRef?

    private init() {}

    func start() {
        guard eventHandler == nil else { return }

        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hotKeyID = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            DispatchQueue.main.async { GlobalHotKeyManager.shared.handle(hotKeyID.id) }
            return noErr
        }, 1, &eventType, nil, &eventHandler)
        guard status == noErr else {
            AppLogger.shared.error("GlobalHotKeyManager: could not install handler (\(status))")
            return
        }

        // Ctrl+Shift+Esc opens Activity Monitor, like Task Manager on Windows.
        register(keyCode: UInt32(kVK_Escape), modifiers: UInt32(controlKey | shiftKey), id: Self.taskManagerID)
    }

    private func register(keyCode: UInt32, modifiers: UInt32, id: UInt32) {
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
        let status = RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref)
        if status == noErr, let ref {
            hotKeyRefs.append(ref)
            AppLogger.shared.info("GlobalHotKeyManager: registered hot key \(id)")
        } else {
            AppLogger.shared.error("GlobalHotKeyManager: could not register hot key \(id) (\(status))")
        }
    }

    private func handle(_ id: UInt32) {
        switch id {
        case Self.taskManagerID:
            openApp("com.apple.ActivityMonitor")
        default:
            break
        }
    }

    private func openApp(_ bundleIdentifier: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }
}
