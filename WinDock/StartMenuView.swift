import SwiftUI
import AppKit

/// Start menu: search, pinned apps or the full app list, quick actions, and the user and power row.
/// Every label is a localization key, so the menu follows the system language (see Localizable.xcstrings).
struct StartMenuView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var userProfile = UserProfileManager.shared
    @ObservedObject private var catalog = StartMenuAppCatalog.shared
    @State private var searchText = ""
    @State private var showAllApps = false
    @FocusState private var searchFocused: Bool

    private static let pinnedColumns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 6)
    private static let quickActionColumns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 2)

    private var searchResults: [StartMenuApp] { catalog.search(searchText) }
    private var isSearching: Bool { !searchText.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            searchField
                .padding(16)

            VStack(alignment: .leading, spacing: 0) {
                if isSearching {
                    appList(searchResults, emptyText: "No apps found")
                } else if showAllApps {
                    allAppsSection
                } else {
                    pinnedSection
                    quickActionsSection
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .frame(height: 400, alignment: .top)

            Divider()
            footer
        }
        .frame(width: 460)
        .background(Color(NSColor.windowBackgroundColor))
        .onAppear {
            userProfile.loadUserProfile()
            catalog.reload()
            DispatchQueue.main.async { searchFocused = true }
        }
        .onExitCommand { dismiss() }
    }

    // MARK: - Sections

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundColor(.secondary)
            TextField("Type to search", text: $searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .focused($searchFocused)
                .onSubmit {
                    if let first = searchResults.first { open(first) }
                }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.1), lineWidth: 0.5))
    }

    private var pinnedSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Pinned").font(.system(size: 13, weight: .semibold))
                Spacer()
                Button {
                    showAllApps = true
                } label: {
                    HStack(spacing: 4) {
                        Text("All apps")
                        Image(systemName: "chevron.right")
                    }
                    .font(.system(size: 12))
                }
                .buttonStyle(StartMenuPillButtonStyle())
            }

            if catalog.pinnedApps.isEmpty {
                Text("Right-click an app in All apps to pin it here.")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                LazyVGrid(columns: Self.pinnedColumns, spacing: 4) {
                    ForEach(catalog.pinnedApps.prefix(18)) { app in
                        StartMenuAppTile(app: app) { open(app) }
                            .contextMenu { pinMenuItem(for: app) }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
    }

    private var quickActionsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Quick actions")
                .font(.system(size: 13, weight: .semibold))
                .padding(.top, 12)
            LazyVGrid(columns: Self.quickActionColumns, spacing: 0) {
                StartMenuButton(title: "Show desktop", icon: "menubar.dock.rectangle", action: showDesktop)
                StartMenuButton(title: "Hide all windows", icon: "eye.slash", action: hideAllWindows)
                StartMenuButton(title: "Close all windows", icon: "xmark.square", action: closeAllWindows)
                StartMenuButton(title: "Mission Control", icon: "square.grid.3x2", action: openMissionControl)
                StartMenuButton(title: "Bluetooth", icon: "dot.radiowaves.left.and.right", action: openBluetoothSettings)
                StartMenuButton(title: "Network", icon: "network", action: openNetworkSettings)
                StartMenuButton(title: "Task Manager", icon: "waveform.path.ecg.rectangle") { openApp("com.apple.ActivityMonitor") }
                StartMenuButton(title: "System Settings", icon: "gearshape") { openApp("com.apple.systempreferences") }
                StartMenuButton(title: "Terminal", icon: "terminal") { openApp("com.apple.Terminal") }
            }
        }
        .padding(.horizontal, 16)
    }

    private var allAppsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("All apps").font(.system(size: 13, weight: .semibold))
                Spacer()
                Button {
                    showAllApps = false
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                        Text("Back")
                    }
                    .font(.system(size: 12))
                }
                .buttonStyle(StartMenuPillButtonStyle())
            }
            .padding(.horizontal, 16)
            appList(catalog.apps, emptyText: "No apps found")
        }
    }

    private func appList(_ apps: [StartMenuApp], emptyText: LocalizedStringKey) -> some View {
        Group {
            if apps.isEmpty {
                Text(emptyText)
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(apps) { app in
                            StartMenuAppRow(app: app, isHighlighted: isSearching && app == apps.first) { open(app) }
                                .contextMenu { pinMenuItem(for: app) }
                        }
                    }
                    .padding(.horizontal, 8)
                }
            }
        }
    }

    @ViewBuilder
    private func pinMenuItem(for app: StartMenuApp) -> some View {
        if catalog.isPinned(app) {
            Button("Unpin from Start", systemImage: "pin.slash") { catalog.unpin(app) }
        } else {
            Button("Pin to Start", systemImage: "pin") { catalog.pin(app) }
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if let profileImage = userProfile.userProfileImage {
                Image(nsImage: profileImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 28, height: 28)
                    .clipShape(Circle())
            } else {
                Image(systemName: "person.crop.circle")
                    .font(.system(size: 26))
                    .foregroundColor(.secondary)
            }
            Text(NSFullUserName())
                .font(.system(size: 13))
            Spacer()

            Button(action: openWinDockSettings) {
                Image(systemName: "gearshape")
                    .font(.system(size: 15))
            }
            .buttonStyle(StartMenuPillButtonStyle())
            .help(Text("WinDock settings"))

            Menu {
                Button("Lock screen", systemImage: "lock", action: lockScreen)
                Button("Sleep", systemImage: "moon", action: sleep)
                Button("Restart", systemImage: "arrow.clockwise", action: restart)
                Button("Shut down", systemImage: "power", action: shutdown)
                Button("Log out", systemImage: "rectangle.portrait.and.arrow.right", action: logOut)
                Divider()
                Button("Quit WinDock", systemImage: "xmark.circle", action: quitWinDock)
            } label: {
                Image(systemName: "power")
                    .font(.system(size: 15))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(Text("Power"))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    // MARK: - Actions

    private func open(_ app: StartMenuApp) {
        catalog.open(app)
        dismiss()
    }

    private func openApp(_ bundleIdentifier: String) {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
        dismiss()
    }

    private func openBluetoothSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Bluetooth") {
            NSWorkspace.shared.open(url)
        }
        dismiss()
    }

    private func openNetworkSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.NetworkSettings") {
            NSWorkspace.shared.open(url)
        }
        dismiss()
    }

    private func closeAllWindows() {
        let script = """
        tell application "System Events"
            set allProcesses to every process whose visible is true
            repeat with currentProcess in allProcesses
                if name of currentProcess is not "WinDock" and name of currentProcess is not "Finder" and name of currentProcess is not "System Events" then
                    try
                        click button 1 of every window of currentProcess
                    end try
                end if
            end repeat
        end tell
        """
        executeAppleScript(script)
        dismiss()
    }

    private func hideAllWindows() {
        let script = """
        tell application "System Events"
            set allProcesses to every process whose visible is true
            repeat with currentProcess in allProcesses
                if name of currentProcess is not "WinDock" and name of currentProcess is not "Finder" and name of currentProcess is not "System Events" then
                    try
                        set visible of currentProcess to false
                    end try
                end if
            end repeat
        end tell
        """
        executeAppleScript(script)
        dismiss()
    }

    private func showDesktop() {
        let script = """
        tell application "System Events"
            key code 103 using {command down}
        end tell
        """
        executeAppleScript(script)
        dismiss()
    }

    private func openMissionControl() {
        let script = """
        tell application "System Events"
            key code 126 using {control down}
        end tell
        """
        executeAppleScript(script)
        dismiss()
    }

    private func openWinDockSettings() {
        AppLogger.shared.info("Opening WinDock settings from StartMenuView")
        SettingsHelper.shared.requestOpenSettings()
        dismiss()
    }

    private func quitWinDock() {
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            NSApplication.shared.terminate(nil)
        }
    }

    private func sleep() {
        executeAppleScript("tell application \"Finder\" to sleep")
        dismiss()
    }

    private func restart() {
        executeAppleScript("tell application \"System Events\" to restart")
        dismiss()
    }

    private func shutdown() {
        executeAppleScript("tell application \"System Events\" to shut down")
        dismiss()
    }

    private func lockScreen() {
        executeAppleScript("tell application \"System Events\" to keystroke \"q\" using {control down, command down}")
        dismiss()
    }

    private func logOut() {
        executeAppleScript("tell application \"System Events\" to log out")
        dismiss()
    }

    private func executeAppleScript(_ script: String) {
        guard let appleScript = NSAppleScript(source: script) else { return }
        var error: NSDictionary?
        appleScript.executeAndReturnError(&error)
        if let error = error {
            AppLogger.shared.error("AppleScript error: \(error)")
        }
    }
}

// MARK: - Building blocks

struct StartMenuAppTile: View {
    let app: StartMenuApp
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                StartMenuAppIcon(app: app, size: 36)
                Text(app.name)
                    .font(.system(size: 11))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundColor(.primary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 6).fill(isHovered ? Color.primary.opacity(0.08) : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(app.name)
    }
}

struct StartMenuAppRow: View {
    let app: StartMenuApp
    let isHighlighted: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                StartMenuAppIcon(app: app, size: 24)
                Text(app.name)
                    .font(.system(size: 13))
                    .foregroundColor(.primary)
                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 6).fill(
                isHovered || isHighlighted ? Color.primary.opacity(0.08) : Color.clear
            ))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

struct StartMenuButton: View {
    let title: LocalizedStringKey
    let icon: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 13))
                    .foregroundColor(.accentColor)
                    .frame(width: 18, alignment: .center)
                Text(title)
                    .font(.system(size: 13))
                    .foregroundColor(.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 6).fill(isHovered ? Color.primary.opacity(0.08) : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

struct StartMenuPillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        StartMenuPillButton(configuration: configuration)
    }

    private struct StartMenuPillButton: View {
        let configuration: ButtonStyle.Configuration
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .foregroundColor(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6).fill(
                    Color.primary.opacity(configuration.isPressed ? 0.12 : isHovered ? 0.07 : 0)
                ))
                .contentShape(Rectangle())
                .onHover { isHovered = $0 }
        }
    }
}

#Preview {
    StartMenuView()
        .preferredColorScheme(.dark)
}
