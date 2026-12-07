import AppKit
import ApplicationServices

/// Makes the green window button behave like the Windows maximize button: a click fills the
/// space between the menu bar and the taskbar, a second click restores the previous size.
/// Option-click keeps the macOS behaviour (full screen). Uses a mouse event tap, which works
/// with the Accessibility permission WinDock already has.
final class ZoomButtonMaximizer {
    static let shared = ZoomButtonMaximizer()
    static let settingKey = "greenButtonMaximizes"

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var swallowNextMouseUp = false
    /// Frames to go back to on the second click, per window.
    private var restoreFrames: [(window: AXUIElement, maximized: CGRect, previous: CGRect)] = []
    private let tolerance: CGFloat = 4

    private init() {}

    var isEnabled: Bool {
        UserDefaults.standard.object(forKey: Self.settingKey) as? Bool ?? true
    }

    func start() {
        guard eventTap == nil else { return }
        let mask = (1 << CGEventType.leftMouseDown.rawValue) | (1 << CGEventType.leftMouseUp.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let maximizer = Unmanaged<ZoomButtonMaximizer>.fromOpaque(refcon).takeUnretainedValue()
            return maximizer.handle(type: type, event: event)
        }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            AppLogger.shared.error("ZoomButtonMaximizer: could not create event tap (Accessibility permission?)")
            return
        }
        eventTap = tap
        runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        AppLogger.shared.info("ZoomButtonMaximizer started")
    }

    func stop() {
        if let tap = eventTap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source = runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        eventTap = nil
        runLoopSource = nil
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap = eventTap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        case .leftMouseUp:
            if swallowNextMouseUp {
                swallowNextMouseUp = false
                return nil
            }
            return Unmanaged.passUnretained(event)
        case .leftMouseDown:
            guard isEnabled, !event.flags.contains(.maskAlternate),
                  let window = zoomButtonWindow(at: event.location) else {
                return Unmanaged.passUnretained(event)
            }
            swallowNextMouseUp = true
            DispatchQueue.main.async { [weak self] in self?.toggleMaximize(window) }
            return nil
        default:
            return Unmanaged.passUnretained(event)
        }
    }

    /// The window whose green button is under the mouse, or nil. Windows that are already in
    /// macOS full screen are left alone, so the green button still takes them out of it.
    private func zoomButtonWindow(at point: CGPoint) -> AXUIElement? {
        let systemWide = AXUIElementCreateSystemWide()
        var elementRef: AXUIElement?
        guard AXUIElementCopyElementAtPosition(systemWide, Float(point.x), Float(point.y), &elementRef) == .success,
              let element = elementRef,
              stringAttribute(element, kAXRoleAttribute) == (kAXButtonRole as String) else { return nil }
        let subrole = stringAttribute(element, kAXSubroleAttribute)
        guard subrole == "AXFullScreenButton" || subrole == (kAXZoomButtonSubrole as String) else { return nil }

        var windowRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXWindowAttribute as CFString, &windowRef) == .success,
              let windowValue = windowRef, CFGetTypeID(windowValue) == AXUIElementGetTypeID() else { return nil }
        let window = windowValue as! AXUIElement

        var pid: pid_t = 0
        if AXUIElementGetPid(window, &pid) == .success, pid == ProcessInfo.processInfo.processIdentifier {
            return nil
        }
        var fullScreenRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(window, "AXFullScreen" as CFString, &fullScreenRef) == .success,
           (fullScreenRef as? Bool) == true {
            return nil
        }
        return window
    }

    private func toggleMaximize(_ window: AXUIElement) {
        guard let current = frame(of: window) else { return }
        restoreFrames.removeAll { entry in
            var pid: pid_t = 0
            return AXUIElementGetPid(entry.window, &pid) != .success || NSRunningApplication(processIdentifier: pid) == nil
        }

        if let index = restoreFrames.firstIndex(where: { CFEqual($0.window, window) }),
           close(current, restoreFrames[index].maximized) {
            let previous = restoreFrames[index].previous
            restoreFrames.remove(at: index)
            setFrame(previous, of: window)
            return
        }

        guard let target = Self.maximizedFrame(for: current) else { return }
        restoreFrames.removeAll { CFEqual($0.window, window) }
        setFrame(target, of: window)
        // Store what the window actually became: some apps (games) keep their aspect ratio.
        let result = frame(of: window) ?? target
        restoreFrames.append((window, result, current))
        AppLogger.shared.info("ZoomButtonMaximizer: maximized window from \(current) to \(result)")
    }

    /// The space between the menu bar and the taskbar on the screen that holds most of the
    /// window, in CG coordinates (origin top-left of the main screen).
    static func maximizedFrame(for windowFrame: CGRect) -> CGRect? {
        guard let mainHeight = NSScreen.screens.first?.frame.height else { return nil }
        let screens = NSScreen.screens.map { screen -> (NSScreen, CGRect) in
            let cg = CGRect(x: screen.frame.minX, y: mainHeight - screen.frame.maxY,
                            width: screen.frame.width, height: screen.frame.height)
            return (screen, cg)
        }
        guard let screen = screens.max(by: { area($0.1.intersection(windowFrame)) < area($1.1.intersection(windowFrame)) })?.0
        else { return nil }

        var usable = screen.visibleFrame
        let position = DockPosition(rawValue: UserDefaults.standard.string(forKey: "dockPosition") ?? "bottom") ?? .bottom
        let autoHide = UserDefaults.standard.bool(forKey: "autoHide")
        if !autoHide {
            let dock = dockFrame(for: position, screen: screen)
            switch position {
            case .bottom:
                usable = NSRect(x: usable.minX, y: dock.maxY, width: usable.width, height: usable.maxY - dock.maxY)
            case .top:
                usable = NSRect(x: usable.minX, y: usable.minY, width: usable.width, height: dock.minY - usable.minY)
            case .left:
                usable = NSRect(x: dock.maxX, y: usable.minY, width: usable.maxX - dock.maxX, height: usable.height)
            case .right:
                usable = NSRect(x: usable.minX, y: usable.minY, width: dock.minX - usable.minX, height: usable.height)
            }
        }
        return CGRect(x: usable.minX, y: mainHeight - usable.maxY, width: usable.width, height: usable.height)
    }

    private static func area(_ rect: CGRect) -> CGFloat {
        rect.isNull ? 0 : rect.width * rect.height
    }

    private func close(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance &&
            abs(a.width - b.width) <= tolerance && abs(a.height - b.height) <= tolerance
    }

    private func frame(of window: AXUIElement) -> CGRect? {
        var positionRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &positionRef) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let positionValue = positionRef, let sizeValue = sizeRef else { return nil }
        var origin = CGPoint.zero
        var size = CGSize.zero
        AXValueGetValue(positionValue as! AXValue, .cgPoint, &origin)
        AXValueGetValue(sizeValue as! AXValue, .cgSize, &size)
        return CGRect(origin: origin, size: size)
    }

    /// Position first, then size, then position again: a window that is moved up before it is
    /// made taller is not pushed off the bottom of the screen by macOS.
    private func setFrame(_ frame: CGRect, of window: AXUIElement) {
        var origin = frame.origin
        var size = frame.size
        if let position = AXValueCreate(.cgPoint, &origin) {
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, position)
        }
        if let sizeValue = AXValueCreate(.cgSize, &size) {
            AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
        }
        if let position = AXValueCreate(.cgPoint, &origin) {
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, position)
        }
    }

    private func stringAttribute(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }
}
