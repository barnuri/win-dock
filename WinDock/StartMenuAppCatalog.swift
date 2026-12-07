import AppKit
import SwiftUI

struct StartMenuApp: Identifiable, Hashable {
    /// Bundle identifier.
    let id: String
    /// Name as Finder shows it, in the user's language.
    let name: String
    let url: URL
}

/// The installed apps for the Start menu, plus the user's pinned apps.
@MainActor
final class StartMenuAppCatalog: ObservableObject {
    static let shared = StartMenuAppCatalog()

    static let pinnedAppsKey = "startMenuPinnedApps"
    static let defaultPinnedApps = [
        "com.apple.finder",
        "com.apple.Safari",
        "com.apple.mail",
        "com.apple.iCal",
        "com.apple.Photos",
        "com.apple.Notes",
        "com.apple.reminders",
        "com.apple.Music",
        "com.apple.MobileSMS",
        "com.apple.AppStore",
        "com.apple.systempreferences",
        "com.apple.ActivityMonitor",
    ]

    @Published private(set) var apps: [StartMenuApp] = []
    @Published private(set) var pinnedApps: [StartMenuApp] = []

    private var pinnedIDs: [String]
    private var isLoading = false

    private init() {
        pinnedIDs = UserDefaults.standard.stringArray(forKey: Self.pinnedAppsKey) ?? Self.defaultPinnedApps
    }

    /// Rescans the application folders in the background; the menu shows the previous list meanwhile.
    func reload() {
        guard !isLoading else { return }
        isLoading = true
        Task.detached(priority: .userInitiated) {
            let scanned = Self.scanApplications()
            await MainActor.run {
                self.apps = scanned
                self.isLoading = false
                self.resolvePinnedApps()
            }
        }
    }

    func isPinned(_ app: StartMenuApp) -> Bool {
        pinnedIDs.contains(app.id)
    }

    func pin(_ app: StartMenuApp) {
        guard !isPinned(app) else { return }
        pinnedIDs.append(app.id)
        savePinnedApps()
    }

    func unpin(_ app: StartMenuApp) {
        pinnedIDs.removeAll { $0 == app.id }
        savePinnedApps()
    }

    func open(_ app: StartMenuApp) {
        NSWorkspace.shared.openApplication(at: app.url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if let error {
                AppLogger.shared.error("Failed to open \(app.name) from Start menu: \(error.localizedDescription)")
            }
        }
    }

    func search(_ query: String) -> [StartMenuApp] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        let matches = apps.filter { $0.name.localizedStandardContains(query) }
        // Names that start with the query come first, like the Windows Start menu.
        return matches.filter { $0.name.localizedLowercase.hasPrefix(query.localizedLowercase) }
            + matches.filter { !$0.name.localizedLowercase.hasPrefix(query.localizedLowercase) }
    }

    private func savePinnedApps() {
        UserDefaults.standard.set(pinnedIDs, forKey: Self.pinnedAppsKey)
        resolvePinnedApps()
    }

    private func resolvePinnedApps() {
        let byID = Dictionary(apps.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        pinnedApps = pinnedIDs.compactMap { id in
            if let app = byID[id] { return app }
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
            return Self.makeApp(at: url)
        }
    }

    nonisolated private static func scanApplications() -> [StartMenuApp] {
        let fileManager = FileManager.default
        let folders = [
            "/Applications",
            "/Applications/Utilities",
            "/System/Applications",
            "/System/Applications/Utilities",
            NSHomeDirectory() + "/Applications",
        ]
        var urls = folders.flatMap { folder in
            (try? fileManager.contentsOfDirectory(
                at: URL(fileURLWithPath: folder),
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )) ?? []
        }
        .filter { $0.pathExtension == "app" }
        // Finder lives outside the application folders.
        urls.append(URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"))

        var seen = Set<String>()
        var result: [StartMenuApp] = []
        for url in urls {
            guard let app = makeApp(at: url), seen.insert(app.id).inserted else { continue }
            result.append(app)
        }
        return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    nonisolated private static func makeApp(at url: URL) -> StartMenuApp? {
        guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { return nil }
        // Background-only helpers can't be opened as apps.
        if bundle.object(forInfoDictionaryKey: "LSBackgroundOnly") as? Bool == true { return nil }
        var name = FileManager.default.displayName(atPath: url.path)
        if name.hasSuffix(".app") { name.removeLast(4) }
        return StartMenuApp(id: id, name: name, url: url)
    }
}

/// App icon loaded when the row or tile appears, so long lists stay fast.
struct StartMenuAppIcon: View {
    let app: StartMenuApp
    let size: CGFloat
    @State private var icon: NSImage?

    var body: some View {
        Group {
            if let icon {
                Image(nsImage: icon).resizable()
            } else {
                RoundedRectangle(cornerRadius: size * 0.22).fill(Color.secondary.opacity(0.15))
            }
        }
        .frame(width: size, height: size)
        .onAppear {
            if icon == nil { icon = NSWorkspace.shared.icon(forFile: app.url.path) }
        }
    }
}
