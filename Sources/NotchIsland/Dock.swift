import Foundation

// MARK: - Tune-up

/// The Dock's own settings, some of which System Settings doesn't show. The Dock reads them when it starts.
enum DockTuner {
    private static let id = "com.apple.dock" as CFString

    static func value(_ key: String) -> Any? {
        CFPreferencesAppSynchronize(id)
        return CFPreferencesCopyAppValue(key as CFString, id)
    }
    static func bool(_ key: String) -> Bool { (value(key) as? NSNumber)?.boolValue ?? false }

    private static func set(_ key: String, _ v: Any?) {
        CFPreferencesSetAppValue(key as CFString, v.map { $0 as CFPropertyList }, id)
    }

    /// Writes the changes and restarts the Dock, which takes about a second.
    private static func apply() {
        CFPreferencesAppSynchronize(id)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        p.arguments = ["Dock"]
        try? p.run()
    }

    static var hidesRecents: Bool {
        get { !((value("show-recents") as? NSNumber)?.boolValue ?? true) }
        set { set("show-recents", !newValue); apply() }
    }
    static var autoHides: Bool {
        get { bool("autohide") }
        set { set("autohide", newValue); apply() }
    }
    static var instant: Bool {
        get { (value("autohide-delay") as? NSNumber)?.doubleValue == 0 }
        set {
            set("autohide-delay", newValue ? 0.0 : nil)
            set("autohide-time-modifier", newValue ? 0.15 : nil)
            apply()
        }
    }

    private static var apps: [[String: Any]] { value("persistent-apps") as? [[String: Any]] ?? [] }
    private static func isGap(_ t: [String: Any]) -> Bool { (t["tile-type"] as? String)?.contains("spacer") == true }
    static var gaps: Int { apps.filter(isGap).count }

    static func addGap() {
        let now = apps
        guard !now.isEmpty else { return } // never replace a list we couldn't read
        set("persistent-apps", now + [["tile-type": "small-spacer-tile", "tile-data": [String: Any]()] as [String: Any]])
        apply()
    }
    static func removeGaps() {
        let now = apps
        guard now.contains(where: isGap) else { return }
        set("persistent-apps", now.filter { !isGap($0) })
        apply()
    }
}
