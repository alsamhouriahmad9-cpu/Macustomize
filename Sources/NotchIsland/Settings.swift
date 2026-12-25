import AppKit
import SwiftUI
import ServiceManagement

/// Something in the island's top row, beside the notch.
enum TopItem: String, Codable, CaseIterable, Identifiable {
    case home, library, focus, shelf, clipboard, stats, battery, settings
    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "Home tab"
        case .library: return "Spotify Library tab"
        case .focus: return "Focus tab"
        case .shelf: return "Shelf tab"
        case .clipboard: return "Clipboard tab"
        case .stats: return "CPU and memory"
        case .battery: return "Battery"
        case .settings: return "Settings button"
        }
    }

    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .library: return "music.note.list"
        case .focus: return "timer"
        case .shelf: return "tray.full.fill"
        case .clipboard: return "list.clipboard.fill"
        case .stats: return "cpu"
        case .battery: return "battery.75percent"
        case .settings: return "gearshape.fill"
        }
    }

    var tab: IslandTab? { IslandTab(rawValue: rawValue) }
    /// Home and Settings can be moved but not removed (you'd lose your way back).
    var removable: Bool { self != .home && self != .settings }

    /// Space between two neighbours in the top row.
    static func gap(_ a: TopItem, _ b: TopItem) -> CGFloat { a.tab != nil && b.tab != nil ? 2 : 8 }

    /// Width it takes in the top row, for sizing the island.
    var width: CGFloat {
        switch self {
        case .stats: return 47
        case .battery: return 37
        case .settings: return 15
        default: return 21
        }
    }
}

enum IslandTab: String, Codable, CaseIterable {
    case home, library, focus, shelf, clipboard
}

enum AnimationLevel: String, Codable, CaseIterable { case full, gentle, off }
enum DisplayChoice: String, Codable, CaseIterable { case builtIn, main }

enum ThemeName: String, Codable, CaseIterable { case neon, cozy, classic }

struct SavedPlaylist: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var name: String
    var uri: String       // e.g. spotify:playlist:37i9dQZF1DXcBWIGoYBM5M
    var imageURL: String?

    var kind: String { uri.split(separator: ":").dropFirst().first.map { $0.capitalized } ?? "Link" }
}

struct SettingsData: Codable, Equatable {
    enum OpenMode: String, Codable, CaseIterable { case hover, click }
    enum AccentMode: String, Codable, CaseIterable { case artwork, custom, white }
    /// The soft light glowing up from the bottom of the open island.
    enum GlowMode: String, Codable, CaseIterable { case theme, artwork, custom, off }
    /// Solid black (blends into the notch) or Apple's see-through Liquid Glass.
    enum IslandStyle: String, Codable, CaseIterable { case black, glass }
    enum OpenTo: String, Codable, CaseIterable { case smart, home, last }

    // General
    var openMode = OpenMode.hover
    var hoverDelay = 0.2
    var stayClosedWhileDragging = true
    var haptics = true
    var openTo = OpenTo.smart
    var hideInFullScreen = true
    var screenChoice = DisplayChoice.builtIn
    var animationLevel = AnimationLevel.gentle
    var hotkeyEnabled = true
    var hotkeyCode = 45            // N
    var hotkeyMods = 6144          // ⌃⌥ (Carbon controlKey | optionKey)
    var hotkeyLabel = "⌃⌥N"

    // Appearance
    var expandedWidth = 560.0
    var cornerRadius = 30.0
    var shadow = true
    var accentMode = AccentMode.artwork
    var customAccent: [Double] = [0.35, 0.78, 1.0]
    var theme = ThemeName.neon

    // Home and tabs
    var showDate = true
    var showBattery = true
    var showNowPlaying = true
    var showProgress = true
    var showClockWhenIdle = true
    var showRecentApps = true
    var recentAppCount = 6
    var showAppNames = true
    var hideFrontmostApp = true
    var showLibraryTab = true
    var showFocusTab = true
    var showShelfTab = true
    var showClipboardTab = true
    var showLyrics = true
    var youTubeInBrowser = true
    var otherPlayers = true
    var showStats = true
    var topLeft: [TopItem] = [.home, .library, .focus, .shelf, .clipboard]
    var topRight: [TopItem] = [.stats, .battery, .settings]
    var topColors: [String: [Double]] = [:]   // your own color for any top-row item
    var glowMode = GlowMode.theme
    var glowColor: [Double] = [0.45, 0.55, 1.0]
    var glowStrength = 0.2
    var glowTint = false                     // also tint the whole background, not just the bottom
    var islandStyle = IslandStyle.black
    var glassDarkness = 0.35                 // how much the glass is tinted dark, so text stays readable
    var glassClear = false                   // Apple's clearer glass variant instead of frosted
    var glassTintOn = false
    var glassTint: [Double] = [0.45, 0.55, 1.0]
    var glassTintStrength = 0.2
    var glassShine = true                    // a thin bright rim, like light catching the edge
    var glassNotchFade = true                // solid black at the notch, melting into the glass below
    var glassFadeLength = 50.0               // points below the notch the fade takes
    var glassFadeDarkness = 1.0              // how black the fade is at the notch, where it starts
    var lyricsOffset = 0.0
    var autoLyricTiming = true

    // Clipboard
    var clipboardLimit = 25
    var clipboardRemember = false

    // Screenshots
    var screenshotsEnabled = true
    var screenshotCopy = true
    var screenshotPreview = true   // open the island with a preview
    var screenshotShelf = true
    var screenshotSeconds = 5.0

    // Peeks: the closed island grows for a moment to show something
    var peekSongChange = true
    var peekBluetooth = true
    var lowBatteryAlert = true
    var lowBatteryLevel = 20.0
    var peekSeconds = 2.0

    // Music bars follow the real beat (listens to Spotify/Music audio only)

    // Feel
    var swipeGestures = true
    var hoverGrow = true

    // Trackpad edges: hold a key, then slide or tap the edges
    var trackpadEdges = true
    var edgeKey = EdgeKey.rightCommand
    var edgeTools = EdgeTool.standard   // along the top edge, left to right (as many as you like, up to 8)

    // Draw to open: hold a key and draw a shape to open its app
    var recordingFolder = "" // where screen recordings go; empty: see EdgeToolRunner.folder(for:)
    var doodleKey = EdgeKey.rightOption
    var doodles: [Doodle] = []

    // Live activities (shown around the closed notch)
    var musicActivity = true
    var chargingActivity = true
    var peekAirDrop = true
    var cornerStash = true          // a file pocket that pops out of the top-left corner
    var chargingDuration = 3.0
    var focusActivity = true
    var compactActivities = false
    var notchClock = NotchClock.idle // a digital clock on the closed notch

    // Focus (study / break)
    var focusMinutes = 25.0
    var shortBreakMinutes = 5.0
    var longBreakMinutes = 15.0
    var sessionsBeforeLongBreak = 4
    var dailyGoal = 8
    var autoStartBreaks = true
    var autoStartFocus = false
    var playSound = true
    var sound = "Glass"
    var openOnPhaseEnd = true
    var notifyOnPhaseEnd = true
    var pauseMusicOnBreak = false
    var focusColor: [Double] = [0.96, 0.6, 0.42]
    var breakColor: [Double] = [0.62, 0.83, 0.6]
    var intention = ""
    var ambientDuringFocus = "none" // an AmbientSound raw value, or "none"
    var ambientVolume = 0.5
    var shortcutOnFocusStart = ""   // name of a Shortcuts shortcut, e.g. one that turns on Do Not Disturb
    var shortcutOnFocusEnd = ""

    // Spotify
    var playlists: [SavedPlaylist] = []
    var shuffleOnPlay = false
    var showCozyPicks = true
    var spotifyClientID = ""
    var showAccountPlaylists = true
}

@MainActor
final class Settings: ObservableObject {
    private static let key = "settings.v1"
    static let sounds = ["Glass", "Hero", "Ping", "Pop", "Purr", "Submarine", "Funk", "Blow", "Bottle", "Tink"]

    @Published var data: SettingsData {
        didSet {
            if let json = try? JSONEncoder().encode(data) {
                UserDefaults.standard.set(json, forKey: Self.key)
            }
            cloud?.localChanged()
        }
    }
    /// Syncs these settings through iCloud Drive (set up at the end of init).
    private(set) var cloud: CloudSync?
    @Published private(set) var launchAtLogin = SMAppService.mainApp.status == .enabled || Settings.loginAgentInstalled
    /// Shown under the toggle if turning it on didn't work.
    @Published private(set) var loginNote: String?

    init() {
        // The app moved or was renamed (Notch Island → Macustomize): point "open at login" at it.
        if Self.loginAgentInstalled,
           let d = try? Data(contentsOf: Self.loginAgentURL),
           let plist = try? PropertyListSerialization.propertyList(from: d, format: nil) as? [String: Any],
           let args = plist["ProgramArguments"] as? [String], args.last != Bundle.main.bundlePath {
            _ = Self.installLoginAgent()
        }
        if let json = UserDefaults.standard.data(forKey: Self.key),
           let saved = Self.decodeMerged(json) {
            data = saved
            // Older versions opened almost instantly, which got in the way of the menu bar.
            if !UserDefaults.standard.bool(forKey: "migrated.v2") {
                if data.hoverDelay < 0.15 { data.hoverDelay = 0.2 }
                UserDefaults.standard.set(true, forKey: "migrated.v2")
            }
            if !UserDefaults.standard.bool(forKey: "migrated.v6") {
                // the top row is now sized to fit, so let the island be as narrow as it allows
                if data.expandedWidth <= 560 { data.expandedWidth = 500 }
                UserDefaults.standard.set(true, forKey: "migrated.v6")
            }
            if !UserDefaults.standard.bool(forKey: "migrated.v4") {
                if data.expandedWidth < 560 { data.expandedWidth = 560 } // room for five tabs beside the notch
                UserDefaults.standard.set(true, forKey: "migrated.v4")
            }
            // The clock makes way for the music, unless you choose "Always" again.
            if !UserDefaults.standard.bool(forKey: "migrated.v8") {
                if data.notchClock == .always { data.notchClock = .idle }
                UserDefaults.standard.set(true, forKey: "migrated.v8")
            }
            // The new Neon look, once; Cozy and Classic are still in Settings › Look.
            if !UserDefaults.standard.bool(forKey: "migrated.v7") {
                data.theme = .neon
                UserDefaults.standard.set(true, forKey: "migrated.v7")
            }
            // Switch the old bright default colors to the warmer cozy ones.
            if !UserDefaults.standard.bool(forKey: "migrated.v3") {
                if data.focusColor == [1.0, 0.42, 0.33] { data.focusColor = SettingsData().focusColor }
                if data.breakColor == [0.3, 0.85, 0.55] { data.breakColor = SettingsData().breakColor }
                UserDefaults.standard.set(true, forKey: "migrated.v3")
            }
        } else {
            data = SettingsData()
        }
        cloud = CloudSync(settings: self)
    }

    /// Settings that came from iCloud (another Mac): laid over the defaults like saved ones.
    func applySynced(_ json: Data) {
        if let synced = Self.decodeMerged(json) { data = synced }
    }

    /// Saved settings laid over the defaults, so options added in newer versions get their default value.
    private static func decodeMerged(_ json: Data) -> SettingsData? {
        guard let defaults = try? JSONEncoder().encode(SettingsData()),
              var base = try? JSONSerialization.jsonObject(with: defaults) as? [String: Any],
              let saved = try? JSONSerialization.jsonObject(with: json) as? [String: Any]
        else { return nil }
        for (k, v) in saved where base[k] != nil { base[k] = v }
        guard let merged = try? JSONSerialization.data(withJSONObject: base) else { return nil }
        return try? JSONDecoder().decode(SettingsData.self, from: merged)
    }

    /// Resets everything except your saved playlists and Spotify sign-in.
    func reset() {
        let playlists = data.playlists
        let client = data.spotifyClientID
        data = SettingsData()
        data.playlists = playlists
        data.spotifyClientID = client
    }

    /// Frames per second for decorative animations (sound bars, breathing), or nil for none.
    var animationFPS: Double? {
        switch data.animationLevel {
        case .full: return 30
        case .gentle: return ProcessInfo.processInfo.isLowPowerModeEnabled ? nil : 12
        case .off: return nil
        }
    }

    /// Turns opening at login on or off. macOS's login-item service often refuses apps that aren't
    /// signed by a registered developer (like this one), so if it won't, a standard launch agent
    /// in ~/Library/LaunchAgents opens the app at login instead.
    func setLaunchAtLogin(_ on: Bool) {
        loginNote = nil
        if on {
            try? SMAppService.mainApp.register()
            if SMAppService.mainApp.status != .enabled {
                // don't leave a half-registered item waiting for approval
                try? SMAppService.mainApp.unregister()
                if !Self.installLoginAgent() { loginNote = "Couldn't turn this on. Add Macustomize in System Settings › General › Login Items." }
            }
        } else {
            try? SMAppService.mainApp.unregister()
            Self.removeLoginAgent()
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled || Self.loginAgentInstalled
    }

    private static var loginAgentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/local.notchisland.login.plist")
    }
    static var loginAgentInstalled: Bool { FileManager.default.fileExists(atPath: loginAgentURL.path) }

    private static func installLoginAgent() -> Bool {
        let plist: [String: Any] = [
            "Label": "local.notchisland.login",
            "ProgramArguments": ["/usr/bin/open", "-a", Bundle.main.bundlePath],
            "RunAtLoad": true,
        ]
        guard let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) else { return false }
        try? FileManager.default.createDirectory(at: loginAgentURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        return (try? data.write(to: loginAgentURL)) != nil
    }

    private static func removeLoginAgent() { try? FileManager.default.removeItem(at: loginAgentURL) }

    /// Tabs in the order they appear in the top row (left to right).
    var enabledTabs: [IslandTab] {
        let tabs = (topRow(left: true) + topRow(left: false)).compactMap(\.tab)
        return tabs.contains(.home) ? tabs : [.home] + tabs
    }

    // MARK: Top row

    func isShown(_ i: TopItem) -> Bool {
        switch i {
        case .home, .settings: return true
        case .library: return data.showLibraryTab
        case .focus: return data.showFocusTab
        case .shelf: return data.showShelfTab
        case .clipboard: return data.showClipboardTab
        case .stats: return data.showStats
        case .battery: return data.showBattery
        }
    }

    func setShown(_ i: TopItem, _ on: Bool) {
        switch i {
        case .home, .settings: break
        case .library: data.showLibraryTab = on
        case .focus: data.showFocusTab = on
        case .shelf: data.showShelfTab = on
        case .clipboard: data.showClipboardTab = on
        case .stats: data.showStats = on
        case .battery: data.showBattery = on
        }
    }

    /// Every item, in order, on one side (shown or not). Anything missing goes back to its usual side.
    func topOrder(left: Bool) -> [TopItem] {
        var l = data.topLeft.uniqued(), r = data.topRight.filter { !l.contains($0) }.uniqued()
        for i in TopItem.allCases where !l.contains(i) && !r.contains(i) {
            if i.tab != nil { l.append(i) } else { r.append(i) }
        }
        return left ? l : r
    }

    /// What's actually shown on one side, in order.
    func topRow(left: Bool) -> [TopItem] { topOrder(left: left).filter(isShown) }

    func moveTop(_ i: TopItem, by step: Int) {
        var l = topOrder(left: true), r = topOrder(left: false)
        if let k = l.firstIndex(of: i) {
            let n = k + step; guard l.indices.contains(n) else { return }
            l.swapAt(k, n)
        } else if let k = r.firstIndex(of: i) {
            let n = k + step; guard r.indices.contains(n) else { return }
            r.swapAt(k, n)
        }
        data.topLeft = l; data.topRight = r
    }

    func moveTop(left: Bool, from: IndexSet, to: Int) {
        var list = topOrder(left: left)
        list.move(fromOffsets: from, toOffset: to)
        if left { data.topLeft = list; data.topRight = topOrder(left: false) }
        else { data.topRight = list; data.topLeft = topOrder(left: true) }
    }

    /// Moves an item to the other side of the notch (to the end nearest the notch).
    func switchSide(_ i: TopItem) {
        var l = topOrder(left: true), r = topOrder(left: false)
        if let k = l.firstIndex(of: i) { l.remove(at: k); r.insert(i, at: 0) }
        else if let k = r.firstIndex(of: i) { r.remove(at: k); l.append(i) }
        data.topLeft = l; data.topRight = r
    }

    // MARK: Colors

    static func color(_ c: [Double]) -> Color {
        let c = c + [1, 1, 1]
        return Color(.sRGB, red: c[0], green: c[1], blue: c[2])
    }

    static func components(_ color: Color) -> [Double]? {
        guard let ns = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        return [ns.redComponent, ns.greenComponent, ns.blueComponent].map(Double.init)
    }

    func colorBinding(_ path: WritableKeyPath<SettingsData, [Double]>) -> Binding<Color> {
        Binding(
            get: { Self.color(self.data[keyPath: path]) },
            set: { if let c = Self.components($0) { self.data[keyPath: path] = c } }
        )
    }

    /// Your chosen color for a top-row item, or nil for its usual look.
    func topColor(_ i: TopItem) -> Color? { data.topColors[i.rawValue].map(Self.color) }

    func topColorBinding(_ i: TopItem) -> Binding<Color> {
        Binding(
            get: { self.topColor(i) ?? .white },
            set: { if let c = Self.components($0) { self.data.topColors[i.rawValue] = c } }
        )
    }

    func resetTopColor(_ i: TopItem) { data.topColors[i.rawValue] = nil }

    var focusColor: Color { Self.color(data.focusColor) }
    var breakColor: Color { Self.color(data.breakColor) }

    func accent(artwork: Color) -> Color {
        switch data.accentMode {
        case .artwork: return artwork
        case .custom: return Self.color(data.customAccent)
        case .white: return .white
        }
    }
}

// MARK: - Spotify library helpers

extension Settings {
    /// Cozy playlists from Spotify you can play or add with one click.
    static let cozyPicks: [SavedPlaylist] = [
        SavedPlaylist(id: "pick-lofi", name: "lofi beats", uri: "spotify:playlist:37i9dQZF1DWWQRwui0ExPn",
                      imageURL: "https://i.scdn.co/image/ab67706f00000002266beb50b0032b0f140a749e"),
        SavedPlaylist(id: "pick-focus", name: "Deep Focus", uri: "spotify:playlist:37i9dQZF1DWZeKCadgRdKQ",
                      imageURL: "https://i.scdn.co/image/ab67706f000000026020f2f6476db518ef747da4"),
        SavedPlaylist(id: "pick-piano", name: "Peaceful Piano", uri: "spotify:playlist:37i9dQZF1DX4sWSpwq3LiO",
                      imageURL: "https://i.scdn.co/image/ab67706f0000000270e1fb7db7b45809d6a80377"),
        SavedPlaylist(id: "pick-jazz", name: "Jazz Vibes", uri: "spotify:playlist:37i9dQZF1DX0SM0LYsmbMT",
                      imageURL: "https://i.scdn.co/image/ab67706f00000002b1275110babf9cdaaea44cef"),
        SavedPlaylist(id: "pick-study", name: "chill lofi study beats", uri: "spotify:playlist:37i9dQZF1DX8Uebhn9wzrS",
                      imageURL: "https://i.scdn.co/image/ab67706f000000021498ddc160581579f9b55979"),
        SavedPlaylist(id: "pick-rain", name: "Night Rain", uri: "spotify:playlist:37i9dQZF1DXbcPC6Vvqudd",
                      imageURL: "https://i.scdn.co/image/ab67706f00000002e33921151f34f084b36d4480"),
    ]

    /// Picks that aren't already in your library.
    var unsavedPicks: [SavedPlaylist] {
        let saved = Set(data.playlists.map(\.uri))
        return Self.cozyPicks.filter { !saved.contains($0.uri) }
    }

    func isSaved(_ uri: String) -> Bool { data.playlists.contains { $0.uri == uri } }

    func save(_ list: SavedPlaylist) {
        guard !isSaved(list.uri) else { return }
        var copy = list
        copy.id = UUID().uuidString
        data.playlists.append(copy)
    }

    func removePlaylist(_ list: SavedPlaylist) {
        data.playlists.removeAll { $0.uri == list.uri }
    }

    func movePlaylist(_ list: SavedPlaylist, by d: Int) {
        guard let i = data.playlists.firstIndex(where: { $0.uri == list.uri }) else { return }
        let j = i + d
        guard data.playlists.indices.contains(j) else { return }
        data.playlists.swapAt(i, j)
    }

    enum AddResult { case added, addedWithoutInfo, duplicate, notSpotify }

    /// Adds a Spotify share link or URI, looking up its name and cover.
    func addSpotify(link: String) async -> AddResult {
        guard let uri = SpotifyLink.uri(from: link) else { return .notSpotify }
        if isSaved(uri) { return .duplicate }
        let info = await SpotifyLink.lookup(uri: uri)
        if isSaved(uri) { return .duplicate }
        let fallback = uri.split(separator: ":").dropFirst().first.map { String($0).capitalized } ?? "Spotify"
        data.playlists.append(SavedPlaylist(name: info?.name ?? fallback, uri: uri, imageURL: info?.image))
        return info == nil ? .addedWithoutInfo : .added
    }
}


extension Array where Element: Hashable {
    func uniqued() -> [Element] { var seen = Set<Element>(); return filter { seen.insert($0).inserted } }
}
