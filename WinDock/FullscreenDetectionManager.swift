import AppKit
import SwiftUI

class FullscreenDetectionManager: ObservableObject {
    static let shared = FullscreenDetectionManager()
    
    @Published private(set) var hasFullscreenWindow = false
    private var monitoringTimer: Timer?
    private var isRunning = false
    private var startupTime: Date?
    private var monitoringGeneration = 0
    private static let maxDisplayCount: UInt32 = 32
    private static let boundsTolerance: CGFloat = 2
    private static let maxNotchInset: CGFloat = 64
    
    private init() {}
    
    func startMonitoring() {
        guard !isRunning else { return }
        
        isRunning = true
        startupTime = Date()
        monitoringGeneration += 1
        let generation = monitoringGeneration
        
        // Add delay to prevent false positives during startup
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) { [weak self] in
            guard let self = self, self.isRunning, self.monitoringGeneration == generation else { return }
            // Low-frequency safety poll; space/activation notifications below drive prompt updates.
            self.monitoringTimer?.invalidate()
            self.monitoringTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
                self?.checkForFullscreenWindows()
            }

            // Run initial check after delay
            self.checkForFullscreenWindows()
        }

        // Listen for app activation and Space changes for immediate, event-driven updates
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(appDidBecomeActive),
            name: NSApplication.didBecomeActiveNotification,
            object: nil
        )

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(appDidResignActive),
            name: NSApplication.didResignActiveNotification,
            object: nil
        )

        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(appDidBecomeActive),
            name: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil
        )

        // Switching to another app (Cmd+Tab, a click) must show or hide the taskbar right away,
        // not only at the next safety poll.
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(appDidBecomeActive),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )

        AppLogger.shared.info("FullscreenDetectionManager started monitoring")
    }
    
    func stopMonitoring() {
        guard isRunning else { return }
        
        isRunning = false
        monitoringTimer?.invalidate()
        monitoringTimer = nil

        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        AppLogger.shared.info("FullscreenDetectionManager stopped monitoring")
    }
    
    @objc private func appDidBecomeActive() {
        // Check immediately when an app becomes active
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.checkForFullscreenWindows()
        }
    }

    @objc private func appDidResignActive() {
        // Check when an app resigns active status
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.checkForFullscreenWindows()
        }
    }

    private func checkForFullscreenWindows() {
        // Skip detection for the first 10 seconds after startup to avoid false positives
        if let startupTime = startupTime, Date().timeIntervalSince(startupTime) < 10.0 {
            return
        }

        let frontmostPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let detected = Self.detectFullscreenWindow(displayBounds: Self.activeDisplayBounds(), frontmostPID: frontmostPID)
            DispatchQueue.main.async {
                guard let self = self else { return }
                let previousState = self.hasFullscreenWindow
                self.hasFullscreenWindow = detected
                guard previousState != detected else { return }
                AppLogger.shared.info("Fullscreen state changed: \(detected)")
                NotificationCenter.default.post(
                    name: NSNotification.Name("FullscreenStateChanged"),
                    object: nil,
                    userInfo: ["hasFullscreen": detected]
                )
            }
        }
    }

    private static func activeDisplayBounds() -> [CGRect] {
        var displayIDs = [CGDirectDisplayID](repeating: 0, count: Int(maxDisplayCount))
        var displayCount: UInt32 = 0
        guard CGGetActiveDisplayList(maxDisplayCount, &displayIDs, &displayCount) == .success else {
            return []
        }
        return displayIDs.prefix(Int(displayCount)).map { CGDisplayBounds($0) }
    }

    static func windowMatchesAnyDisplay(_ windowBounds: CGRect, displayBounds: [CGRect]) -> Bool {
        displayBounds.contains { display in
            abs(windowBounds.width - display.width) <= boundsTolerance &&
                abs(windowBounds.height - display.height) <= boundsTolerance &&
                abs(windowBounds.origin.x - display.origin.x) <= boundsTolerance &&
                abs(windowBounds.origin.y - display.origin.y) <= boundsTolerance
        }
    }

    /// Same width and bottom edge as a display, with only a small strip free at the top
    /// (the notch area that macOS keeps out of full-screen windows).
    static func windowMatchesAnyDisplayBelowTopInset(_ windowBounds: CGRect, displayBounds: [CGRect]) -> Bool {
        displayBounds.contains { display in
            let topInset = windowBounds.minY - display.minY
            return abs(windowBounds.width - display.width) <= boundsTolerance &&
                abs(windowBounds.minX - display.minX) <= boundsTolerance &&
                abs(windowBounds.maxY - display.maxY) <= boundsTolerance &&
                topInset > boundsTolerance && topInset <= maxNotchInset
        }
    }

    /// As wide and as tall as a display, starting at (about) its top edge, like a game in full
    /// screen mode (World of Warcraft: 0,0 or 0,37 with the display's full height). A game in
    /// windowed mode is shorter (it stays below the menu bar), keeps the taskbar and is fitted
    /// above it like any other window.
    static func windowFillsAnyDisplay(_ windowBounds: CGRect, displayBounds: [CGRect]) -> Bool {
        displayBounds.contains { display in
            let topInset = windowBounds.minY - display.minY
            return abs(windowBounds.width - display.width) <= boundsTolerance &&
                abs(windowBounds.minX - display.minX) <= boundsTolerance &&
                windowBounds.height >= display.height - boundsTolerance &&
                topInset >= -boundsTolerance && topInset <= maxNotchInset
        }
    }

    /// A zoomed window with the menu bar visible can have exactly the same frame, so the
    /// window's own AXFullScreen flag decides.
    private static func isNativeFullScreenWindow(pid: Int32, frame: CGRect) -> Bool {
        let axApp = AXUIElementCreateApplication(pid)
        var windowsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &windowsRef) == .success,
              let axWindows = windowsRef as? [AXUIElement] else { return false }

        return axWindows.contains { axWindow in
            var fullScreenRef: CFTypeRef?
            var positionRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(axWindow, "AXFullScreen" as CFString, &fullScreenRef) == .success,
                  (fullScreenRef as? Bool) == true,
                  AXUIElementCopyAttributeValue(axWindow, kAXPositionAttribute as CFString, &positionRef) == .success,
                  let positionValue = positionRef else { return false }
            var origin = CGPoint.zero
            AXValueGetValue(positionValue as! AXValue, .cgPoint, &origin)
            return abs(origin.x - frame.minX) <= boundsTolerance && abs(origin.y - frame.minY) <= boundsTolerance
        }
    }

    private static func detectFullscreenWindow(displayBounds: [CGRect], frontmostPID: Int32?) -> Bool {
        guard !displayBounds.isEmpty else { return false }

        // Get all on-screen windows
        guard let windowList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }

        for windowInfo in windowList {
            // Check window layer - skip non-main windows (docks, menus, etc.)
            guard let layer = windowInfo[kCGWindowLayer as String] as? Int,
                  layer == 0 else {
                continue
            }

            // Check if window covers the entire screen
            guard let boundsDict = windowInfo[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) else {
                continue
            }

            // Check if the window is on-screen and has full alpha
            guard let isOnScreen = windowInfo[kCGWindowIsOnscreen as String] as? Bool,
                  isOnScreen,
                  let alpha = windowInfo[kCGWindowAlpha as String] as? CGFloat,
                  alpha > 0.9 else {
                continue
            }

            // Window and display bounds are both in CG global coordinates (top-left origin).
            // On notched displays a native full-screen window leaves the notch strip free, so it
            // only fills the display below the top inset; confirm those through AXFullScreen.
            // The AX check also stands in for the window-name check, since window names are
            // only readable with Screen Recording permission.
            let ownerPID = windowInfo[kCGWindowOwnerPID as String] as? Int32
            let windowName = windowInfo[kCGWindowName as String] as? String ?? ""
            let matchesWholeDisplay = windowMatchesAnyDisplay(bounds, displayBounds: displayBounds) && !windowName.isEmpty
            let isConfirmedNotchFullscreen = !matchesWholeDisplay
                && windowMatchesAnyDisplayBelowTopInset(bounds, displayBounds: displayBounds)
                && ownerPID.map { isNativeFullScreenWindow(pid: $0, frame: bounds) } == true
            // Only the app in front counts here, so a game left open behind other windows
            // does not keep the taskbar hidden.
            let isFrontmostScreenFiller = !matchesWholeDisplay && !isConfirmedNotchFullscreen
                && ownerPID != nil && ownerPID == frontmostPID
                && windowFillsAnyDisplay(bounds, displayBounds: displayBounds)
            guard matchesWholeDisplay || isConfirmedNotchFullscreen || isFrontmostScreenFiller else {
                continue
            }

            // NSRunningApplication lookup is an IPC round-trip, so it runs only for candidates.
            if let ownerPID = windowInfo[kCGWindowOwnerPID as String] as? Int32,
               let app = NSRunningApplication(processIdentifier: ownerPID),
               app.bundleIdentifier == Bundle.main.bundleIdentifier || app.activationPolicy != .regular {
                continue
            }

            AppLogger.shared.info("Detected fullscreen window: \(windowName)")
            return true
        }

        return false
    }
    
    deinit {
        stopMonitoring()
    }
}
