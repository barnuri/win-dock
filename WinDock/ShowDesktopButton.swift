import AppKit
import SwiftUI

/// Windows' "Show desktop": hides every app so the desktop is visible; the next click brings
/// back exactly the apps that were hidden, with the same app in front as before.
final class ShowDesktopController {
    static let shared = ShowDesktopController()

    private var hiddenApps: [NSRunningApplication] = []
    private var previousFrontmost: NSRunningApplication?

    private init() {}

    func toggle() {
        let stillHidden = hiddenApps.filter { !$0.isTerminated && $0.isHidden }
        if !stillHidden.isEmpty {
            restore(stillHidden)
        } else {
            hideAll()
        }
    }

    private func hideAll() {
        let ownBundleID = Bundle.main.bundleIdentifier
        previousFrontmost = NSWorkspace.shared.frontmostApplication
        hiddenApps = NSWorkspace.shared.runningApplications.filter { app in
            app.activationPolicy == .regular && !app.isHidden && !app.isTerminated
                && app.bundleIdentifier != ownBundleID
        }
        for app in hiddenApps { app.hide() }
        AppLogger.shared.info("Show desktop: hid \(hiddenApps.count) apps")
    }

    private func restore(_ apps: [NSRunningApplication]) {
        for app in apps { app.unhide() }
        if let front = previousFrontmost, !front.isTerminated, apps.contains(front) {
            front.activate()
        }
        AppLogger.shared.info("Show desktop: restored \(apps.count) apps")
        hiddenApps = []
        previousFrontmost = nil
    }
}

/// The thin strip at the far right of the taskbar, like on Windows.
struct ShowDesktopButton: View {
    @State private var isHovering = false

    var body: some View {
        Button(action: { ShowDesktopController.shared.toggle() }) {
            HStack(spacing: 0) {
                Rectangle()
                    .fill(Color.primary.opacity(0.25))
                    .frame(width: 1, height: 26)
                Rectangle()
                    .fill(isHovering ? Color.primary.opacity(0.15) : Color.clear)
                    .frame(width: 10)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help("Show desktop")
    }
}
