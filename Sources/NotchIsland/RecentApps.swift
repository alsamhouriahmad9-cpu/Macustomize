import AppKit

struct RecentApp: Identifiable, Equatable {
    let id: String // bundle id
    let name: String
    let url: URL
    let icon: NSImage

    static func == (a: RecentApp, b: RecentApp) -> Bool { a.id == b.id }
}

/// Keeps the apps you switched to most recently, newest first. Saved between launches.
@MainActor
final class RecentApps: ObservableObject {
    private static let key = "recentApps.v1"
    private static let limit = 16

    @Published private(set) var apps: [RecentApp] = []
    @Published private(set) var frontmost: String?
    @Published private(set) var running: Set<String> = []

    init() {
        let saved = UserDefaults.standard.stringArray(forKey: Self.key) ?? []
        let ids = saved.isEmpty
            ? NSWorkspace.shared.runningApplications
                .filter { $0.activationPolicy == .regular }
                .compactMap(\.bundleIdentifier)
            : saved
        apps = ids.compactMap(Self.make)
        refreshRunning()
        frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier

        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let id = app?.bundleIdentifier
            MainActor.assumeIsolated { self?.activated(id) }
        }
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshRunning() }
            }
        }
    }

    /// Apps to show, optionally without the one you're already in.
    func visible(count: Int, hideFrontmost: Bool) -> [RecentApp] {
        Array(apps.filter { !(hideFrontmost && $0.id == frontmost) }.prefix(count))
    }

    func open(_ app: RecentApp) {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: app.url, configuration: config)
    }

    func clear() {
        apps = apps.filter { $0.id == frontmost }
        save()
    }

    private func activated(_ id: String?) {
        guard let id, id != Bundle.main.bundleIdentifier else { return }
        frontmost = id
        let entry = apps.first { $0.id == id } ?? Self.make(id)
        guard let entry else { return }
        apps.removeAll { $0.id == id }
        apps.insert(entry, at: 0)
        if apps.count > Self.limit { apps.removeLast(apps.count - Self.limit) }
        save()
    }

    private func refreshRunning() {
        running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
    }

    private func save() {
        UserDefaults.standard.set(apps.map(\.id), forKey: Self.key)
    }

    private static func make(_ id: String) -> RecentApp? {
        guard id != Bundle.main.bundleIdentifier,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        let name = FileManager.default.displayName(atPath: url.path)
            .replacingOccurrences(of: ".app", with: "")
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 64, height: 64)
        return RecentApp(id: id, name: name, url: url, icon: icon)
    }
}
