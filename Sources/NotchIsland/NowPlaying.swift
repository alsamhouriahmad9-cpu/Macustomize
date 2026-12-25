import AppKit
import CoreAudio
import SwiftUI

struct TrackInfo: Equatable {
    var source: String // bundle id of the player
    var title: String
    var artist: String
    var playing: Bool
    var shuffle: Bool
    var repeating: Bool
    var volume: Int
    var position: Double = 0     // seconds into the song when this was read
    var duration: Double = 0     // seconds
    var fetchedAt = Date()
    var artworkURL: String?
    var tab: String? = nil       // which browser tab (YouTube); nil for Spotify and Music
    var viaSystem = false        // read from macOS Now Playing (YouTube app, Netflix, podcasts...)
    var appName = ""             // for those: the app's name, to bring it forward
    var isAd = false             // YouTube is showing an ad
    var canSkipAd = false        // ...and its Skip button is up
    var artworkData: Data? = nil

    /// Where the song is now, counting time since it was read.
    func currentPosition(at date: Date = Date()) -> Double {
        let p = position + (playing ? date.timeIntervalSince(fetchedAt) : 0)
        return duration > 0 ? min(duration, max(0, p)) : max(0, p)
    }

    /// Same song and state, ignoring the playhead (which changes every read).
    /// Pause or resume the clock at exactly where the song is now.
    mutating func setPlaying(_ on: Bool, at date: Date = Date()) {
        position = currentPosition(at: date)
        fetchedAt = date
        playing = on
    }

    func sameAs(_ o: TrackInfo?) -> Bool {
        guard let o else { return false }
        return source == o.source && title == o.title && artist == o.artist && playing == o.playing
            && shuffle == o.shuffle && repeating == o.repeating && volume == o.volume && duration == o.duration
            && isAd == o.isAd && canSkipAd == o.canSkipAd
            && abs(currentPosition() - o.currentPosition()) < 1.5
    }
}

/// Reads the current song from Music, Spotify and YouTube in Chrome or Safari via AppleScript.
/// Only talks to a player that is already running, so it never launches one
/// (except when you pick a Spotify playlist, which opens Spotify on purpose).
@MainActor
final class NowPlayingMonitor: ObservableObject {
    @Published private(set) var track: TrackInfo?
    @Published private(set) var artwork: NSImage?
    @Published private(set) var accent: Color = .white
    @Published private(set) var palette = Color.neonTrio // the Neon look's light for this song

    var isPlaying: Bool { track?.playing ?? false }

    /// When each player last started playing (only touched on the player's queue).
    nonisolated(unsafe) private static var playStarts: [String: Date] = [:]
    /// When each player was last seen playing, and the last song from an app read through macOS
    /// (only touched on the player's queue).
    nonisolated(unsafe) private static var lastPlayed: [String: Date] = [:]
    nonisolated(unsafe) private static var lastOthers: [String: TrackInfo] = [:]
    nonisolated(unsafe) private static var readThisRound: String?

    /// Whether an app (or one of its helper processes) is sending sound out right now.
    nonisolated static func makingSound(_ bundle: String) -> Bool {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr, size > 0 else { return false }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &ids) == noErr else { return false }
        for id in ids {
            var a = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyBundleID,
                                               mScope: kAudioObjectPropertyScopeGlobal,
                                               mElement: kAudioObjectPropertyElementMain)
            var name: Unmanaged<CFString>?
            var sz = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            guard AudioObjectGetPropertyData(id, &a, 0, nil, &sz, &name) == noErr,
                  let n = name?.takeRetainedValue() as String?, n.hasPrefix(bundle) else { continue }
            a.mSelector = kAudioProcessPropertyIsRunningOutput
            var on: UInt32 = 0
            sz = UInt32(MemoryLayout<UInt32>.size)
            if AudioObjectGetPropertyData(id, &a, 0, nil, &sz, &on) == noErr, on != 0 { return true }
        }
        return false
    }

    /// A remembered song (not read this time), which mustn't keep itself "playing".
    nonisolated private static func isStandIn(_ t: TrackInfo, results: [TrackInfo]) -> Bool {
        t.viaSystem && !isBrowser(t.source) && t.source != readThisRound
    }
    nonisolated static let music = "com.apple.Music"
    nonisolated static let spotify = "com.spotify.client"
    nonisolated static let chrome = "com.google.Chrome"
    nonisolated static let safari = "com.apple.Safari"
    nonisolated static func isBrowser(_ id: String) -> Bool { id == chrome || id == safari }

    /// Also look for YouTube / YouTube Music playing in Chrome or Safari (Settings → Music).
    var includeBrowsers = true
    /// Also show anything else macOS lists as Now Playing (the YouTube app, Netflix, podcasts...).
    var includeSystem = true
    nonisolated private static let system = SystemNowPlaying()
    /// Set when a YouTube tab is open but the browser won't let apps read it (its name), for the hint in Settings.
    @Published private(set) var blockedBrowser: String?

    private let queue = DispatchQueue(label: "notchisland.nowplaying")
    private var artKey = ""
    private var timer: Timer?
    private var volumeWork: DispatchWorkItem?
    private var holdUntil = Date.distantPast // ignore polls briefly after a change, so controls don't flicker

    init() {
        schedulePolling()
        let dnc = DistributedNotificationCenter.default()
        for name in ["com.apple.Music.playerInfo", "com.spotify.client.PlaybackStateChanged"] {
            dnc.addObserver(forName: .init(name), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
        refresh()
    }

    /// True while the island is open: then the volume and position are kept fresh every 3 s.
    /// (A drift under 0.3 s is left alone: re-sending the song redraws the whole island.)
    /// Closed, Spotify and Music tell us about song changes themselves, so a slow safety check is enough.
    var islandOpen = false {
        didSet {
            guard islandOpen != oldValue else { return }
            schedulePolling()
            if islandOpen { refresh() }
        }
    }

    private func schedulePolling() {
        timer?.invalidate()
        // Browsers don't announce song changes like Spotify does, so check a bit more often while one is open.
        let browserOpen = includeBrowsers && NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier.map(Self.isBrowser) ?? false
        }
        let every: TimeInterval = islandOpen ? 3 : (browserOpen || track?.viaSystem == true ? 6 : 20)
        let t = Timer.scheduledTimer(withTimeInterval: every, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        t.tolerance = every * 0.25
        timer = t
    }

    func refresh() {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        var candidates = [Self.spotify, Self.music]
        if includeBrowsers { candidates += [Self.chrome, Self.safari] }
        candidates = candidates.filter(running.contains)
        let includeSystemNow = includeSystem
        if !includeSystem { Self.system.stop() }
        queue.async { [weak self] in
            var blocked: String?
            let results = candidates.compactMap { id -> TrackInfo? in
                guard Self.isBrowser(id) else { return Self.query(id) }
                let r = Self.queryBrowser(id)
                if r.blocked { blocked = id == Self.chrome ? "Chrome" : "Safari" }
                return r.track
            }
            var all = results
            var readNow: String?
            // Anything else playing: only if no player we read directly already has it.
            if includeSystemNow, let s = Self.system.current(),
               ![Self.spotify, Self.music].contains(s.source),
               !(results.contains { $0.playing } && !s.playing),
               !results.contains(where: { $0.playing && Self.isBrowser($0.source) }) {
                all.append(s)
                readNow = s.source
            }
            Self.readThisRound = readNow
            let now = Date()
            // macOS names only one "current" player, and it flips between open players (Spotify,
            // Anghami, the YouTube app). Remember each app's last song, and keep it while the app is
            // open; it counts as playing if it was seen playing in the last few seconds.
            for t in all where t.viaSystem && !Self.isBrowser(t.source) { Self.lastOthers[t.source] = t }
            for (id, t) in Self.lastOthers where !all.contains(where: { $0.source == id }) {
                guard NSWorkspace.shared.runningApplications.contains(where: { $0.localizedName == t.appName }) else {
                    Self.lastOthers[id] = nil; continue
                }
                var stand = t
                // Sound coming out of the app settles it; otherwise, playing if seen playing just now.
                let recent = Self.makingSound(id)
                    || now.timeIntervalSince(Self.lastPlayed[id] ?? .distantPast) < 15
                if stand.playing != recent { stand.setPlaying(recent, at: now) }
                all.append(stand)
            }
            // Two players at once (Spotify and Anghami, say): show the one you pressed play on last.
            for t in all {
                if t.playing {
                    if Self.playStarts[t.source] == nil { Self.playStarts[t.source] = now }
                    if !Self.isStandIn(t, results: results) || Self.makingSound(t.source) { Self.lastPlayed[t.source] = now }
                } else { Self.playStarts[t.source] = nil }
            }
            for id in Self.playStarts.keys where !all.contains(where: { $0.source == id }) { Self.playStarts[id] = nil }
            // Nothing playing: stay on the player you used last, not whichever comes first.
            let best = all.filter(\.playing).max { (Self.playStarts[$0.source] ?? .distantPast) < (Self.playStarts[$1.source] ?? .distantPast) }
                ?? all.max { (Self.lastPlayed[$0.source] ?? .distantPast) < (Self.lastPlayed[$1.source] ?? .distantPast) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if self?.blockedBrowser != blocked { self?.blockedBrowser = blocked }
                    self?.apply(best)
                }
            }
        }
    }

    private func apply(_ incoming: TrackInfo?) {
        guard Date() >= holdUntil else { return }
        var new = incoming
        // Just switched to YouTube: keep showing it (paused) until it plays, instead of the paused
        // Spotify song. Spotify playing again ends that.
        if preferYouTube {
            if let n = new, n.source == Self.spotify, n.playing {
                preferYouTube = false
            } else if new == nil || (new!.source == Self.spotify && !new!.playing) {
                if let stand = youTubeStandIn() { new = stand } else { preferYouTube = false }
            }
        }
        if let n = new, n.source != Self.spotify,
           Self.isBrowser(n.source) || n.appName.localizedCaseInsensitiveContains("youtube") {
            lastYouTube = n
        }
        if new == nil || !(new!.sameAs(track)) {
            track = new
        } else if let n = new, let t = track, abs(n.currentPosition() - t.currentPosition()) > 0.3 {
            track = n // keep the clock exactly in step (and catch up if the song was moved in Spotify)
        }
        guard let t = new else {
            artwork = nil
            accent = .white
            artKey = ""
            return
        }
        let key = "\(t.source)|\(t.title)|\(t.artist)"
        if key == artKey, artwork == nil, t.artworkData != nil { loadArtwork(for: t, key: key); return } // late picture
        guard key != artKey else { return }
        artKey = key
        artwork = nil
        accent = .white
        loadArtwork(for: t, key: key)
        // The last song's light stays until the new cover is in; if none comes, the song gets its own.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.artKey == key, self.artwork == nil else { return }
                self.palette = Palette.of(nil, song: "\(t.title)|\(t.artist)")
            }
        }
    }

    private func loadArtwork(for t: TrackInfo, key: String) {
        let finish: @Sendable (Data?) -> Void = { [weak self] data in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.artKey == key, let data, let img = NSImage(data: data) else { return }
                    self.artwork = img
                    self.accent = Color(nsColor: img.accentColor)
                    self.palette = Palette.of(img, song: "\(t.title)|\(t.artist)")
                }
            }
        }
        if let d = t.artworkData {
            finish(d)
        } else if t.viaSystem {
            return
        } else if t.source != Self.music, let s = t.artworkURL, let url = URL(string: s) {
            URLSession.shared.dataTask(with: url) { data, _, _ in finish(data) }.resume()
        } else if t.source == Self.music {
            queue.async {
                let d = Self.run("tell application id \"com.apple.Music\" to get raw data of artwork 1 of current track")
                finish(d?.data)
            }
        }
    }

    // MARK: Controls

    func togglePlay() {
        if let t = track { track?.setPlaying(!t.playing) }
        hold()
        send("playpause")
    }
    func next() { send("next track") }
    func previous() { send("previous track") }

    func pause() {
        guard isPlaying else { return }
        track?.setPlaying(false)
        hold()
        send("pause")
    }

    func play() {
        track?.setPlaying(true)
        hold()
        send("play")
    }

    /// Jumps to a point in the song (seconds).
    func seek(to seconds: Double) {
        guard track != nil else { return }
        track?.position = seconds
        track?.fetchedAt = Date()
        hold()
        send("set player position to \(Int(seconds))")
    }

    func setShuffle(_ on: Bool) {
        guard let t = track else { return }
        track?.shuffle = on
        hold()
        send(t.source == Self.spotify ? "set shuffling to \(on)" : "set shuffle enabled to \(on)")
    }

    func setRepeat(_ on: Bool) {
        guard let t = track else { return }
        track?.repeating = on
        hold()
        send(t.source == Self.spotify ? "set repeating to \(on)" : "set song repeat to \(on ? "all" : "off")")
    }

    /// Updates right away in the UI, sends to the player once the slider settles.
    func setVolume(_ v: Int) {
        guard track != nil else { return }
        track?.volume = v
        hold()
        volumeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.send("set sound volume to \(v)", refreshAfter: false) }
        }
        volumeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    /// Brings forward whatever is playing: the exact browser tab, the YouTube app, Spotify or Music.
    func showSource() {
        guard let t = track else { return }
        if t.viaSystem {
            let name = t.appName
            if let app = NSWorkspace.shared.runningApplications.first(where: {
                $0.localizedName == name && $0.activationPolicy == .regular
            }) {
                Self.bringForward(app)
            } else if name.localizedCaseInsensitiveContains("youtube"),
                      let q = t.title.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
                      let url = URL(string: "https://www.youtube.com/results?search_query=\(q)") {
                NSWorkspace.shared.open(url)
            }
            return
        }
        guard Self.isBrowser(t.source), let tab = t.tab else {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: t.source) {
                NSWorkspace.shared.openApplication(at: url, configuration: .init())
            }
            return
        }
        let script: String
        if t.source == Self.chrome {
            script = """
            tell application id "\(Self.chrome)"
                repeat with w in windows
                    set i to 0
                    repeat with x in tabs of w
                        set i to i + 1
                        if (id of x as string) is "\(tab)" then
                            set active tab index of w to i
                            set index of w to 1
                            activate
                            return
                        end if
                    end repeat
                end repeat
            end tell
            """
        } else {
            let p = tab.split(separator: ",")
            guard p.count == 2 else { return }
            script = """
            tell application id "\(Self.safari)"
                set current tab of window \(p[0]) to tab \(p[1]) of window \(p[0])
                set index of window \(p[0]) to 1
                activate
            end tell
            """
        }
        queue.async { _ = Self.run(script) }
    }

    /// Plays one Spotify song (keeps your shuffle setting).
    func playSpotifyTrack(uri: String) {
        let safe = uri.replacingOccurrences(of: "\"", with: "")
        queue.async { [weak self] in
            _ = Self.run("tell application id \"\(Self.spotify)\" to play track \"\(safe)\"")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { MainActor.assumeIsolated { self?.refresh() } }
        }
    }

    /// Opens a YouTube page where YouTube is playing: in that browser tab, the YouTube app, or the browser.
    func openYouTube(_ url: URL) {
        guard let t = track else { NSWorkspace.shared.open(url); return }
        if Self.isBrowser(t.source), let tab = t.tab {
            let js = "(function(){location.href='\(url.absoluteString.replacingOccurrences(of: "'", with: "%27"))';return 'ok'})()"
            queue.async { _ = Self.runInTab(t.source, tab: tab, js: js) }
            showSource()
        } else if t.viaSystem, let app = NSWorkspace.shared.runningApplications.first(where: {
            $0.localizedName == t.appName && $0.activationPolicy == .regular
        }), let appURL = app.bundleURL {
            NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    /// Presses YouTube's own Skip button on the ad that's playing.
    func skipAd() {
        guard let t = track, t.canSkipAd else { return }
        track?.isAd = false
        track?.canSkipAd = false
        hold()
        if Self.isBrowser(t.source), let tab = t.tab { // YouTube in Chrome or Safari
            let js = "(function(){var b=document.querySelector( + SKIPSEL + );if(b){b.click();return 'ok'}return ''})()"
            queue.async { [weak self] in
                _ = Self.runInTab(t.source, tab: tab, js: js)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { MainActor.assumeIsolated { self?.refresh() } }
            }
        }
    }

    /// The last YouTube video seen playing (browser tab or the YouTube app), to go back to from Spotify.
    private(set) var lastYouTube: TrackInfo?

    /// Brings another app to the front. (A background app like this one can't just call activate():
    /// macOS ignores it. Asking the system to open the app is allowed.)
    static func bringForward(_ app: NSRunningApplication) {
        guard let url = app.bundleURL else { app.activate(); return }
        let c = NSWorkspace.OpenConfiguration()
        c.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: c, completionHandler: nil)
    }

    /// The YouTube app (a web app made with Safari), if it's open.
    nonisolated static func youTubeApp() -> NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first {
            $0.activationPolicy == .regular && ($0.localizedName ?? "").localizedCaseInsensitiveContains("youtube")
        }
    }

    /// A YouTube video seen in a browser tab whose browser is still open.
    private var youTubeTab: TrackInfo? {
        guard let y = lastYouTube, !y.viaSystem, y.tab != nil,
              NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier == y.source }) else { return nil }
        return y
    }

    /// Whether there's a YouTube to go back to: the YouTube app is open, or a tab played one.
    var canGoToYouTube: Bool { youTubeTab != nil || Self.youTubeApp() != nil }

    /// Set by the YouTube button: the island shows YouTube until it (or Spotify) plays.
    private var preferYouTube = false

    /// YouTube as last seen, paused (or a plain "YouTube" card if none was seen since launch).
    private func youTubeStandIn() -> TrackInfo? {
        if var y = youTubeTab {
            y.setPlaying(false)
            return y
        }
        guard let app = Self.youTubeApp() else { return nil }
        let name = app.localizedName ?? "YouTube"
        if var y = lastYouTube, y.viaSystem, y.appName == name {
            y.setPlaying(false)
            y.isAd = false
            y.canSkipAd = false
            return y
        }
        return TrackInfo(source: "web." + name, title: name, artist: "Press play to continue",
                         playing: false, shuffle: false, repeating: false, volume: 100,
                         viaSystem: true, appName: name)
    }

    /// From Spotify back to YouTube: pauses Spotify and plays the video where it left off.
    func switchToYouTube() {
        preferYouTube = true
        if let stand = youTubeStandIn() {
            track = stand
            artKey = "" // load its cover
            apply(stand)
            hold()
        }
        // The browser tab if that's where YouTube last played; otherwise the YouTube app.
        let tabTrack = youTubeTab
        let appID = Self.youTubeApp()?.bundleIdentifier
        guard tabTrack != nil || appID != nil else { return }
        let spotifyID = Self.spotify
        queue.async { [weak self] in
            _ = Self.run("tell application id \"\(spotifyID)\" to pause")
            if let y = tabTrack, let tab = y.tab {
                _ = Self.runInTab(y.source, tab: tab, js: "(function(){var v=document.querySelector('#movie_player video')||document.querySelector('video');if(v)v.play();return 'ok'})()")
            } else if appID != nil {
                // The YouTube app (a Safari web app) can't be told to play from outside: macOS sends
                // play to Spotify instead. So bring it forward on the video; one press of play continues.
                DispatchQueue.main.async { if let app = Self.youTubeApp() { Self.bringForward(app) } }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
    }

    /// From YouTube (or anything else) back to Spotify: pauses what's playing and resumes Spotify
    /// where it left off, without bringing Spotify to the front.
    func switchToSpotify() {
        preferYouTube = false
        if track?.playing == true, track?.source != Self.spotify { send("pause", refreshAfter: false) }
        queue.async { [weak self] in
            _ = Self.run("tell application id \"\(Self.spotify)\" to play")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
    }

    nonisolated static let anghami = "com.anghami.anghami"

    /// Whether Anghami is installed, for its switch button.
    var canGoToAnghami: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.anghami) != nil
    }

    /// Whether this card is YouTube (a browser tab or the YouTube app).
    func isYouTube(_ t: TrackInfo) -> Bool {
        Self.isBrowser(t.source) || t.appName.localizedCaseInsensitiveContains("youtube")
    }

    /// Pauses what's playing and brings Anghami forward (opening it if needed), ready to play.
    /// Anghami's Mac app can't be told to play from outside: macOS hands any "play" to Spotify
    /// instead, so one press of play in Anghami continues.
    func switchToAnghami() {
        preferYouTube = false
        let current = track
        if current?.playing == true, current?.source != Self.anghami {
            if current?.source == Self.spotify {
                queue.async { _ = Self.run("tell application id \"\(Self.spotify)\" to pause") }
            } else {
                send("pause", refreshAfter: false)
            }
        }
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: Self.anghami).first {
            Self.bringForward(app)
        } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.anghami) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    /// Plays a Spotify playlist, album, artist or track by its URI. Opens Spotify if needed.
    func playSpotify(uri: String, shuffle: Bool) {
        let safe = uri.replacingOccurrences(of: "\"", with: "")
        let script = """
        tell application id "\(Self.spotify)"
            set shuffling to \(shuffle)
            play track "\(safe)"
        end tell
        """
        queue.async { [weak self] in
            _ = Self.run(script)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
    }

    private func hold() { holdUntil = Date().addingTimeInterval(1.2) }

    private func send(_ command: String, refreshAfter: Bool = true) {
        guard let id = track?.source else { return }
        if track?.viaSystem == true {
            let line: String?
            switch command {
            case "playpause": line = "cmd 2"
            case "play": line = "cmd 0"
            case "pause": line = "cmd 1"
            case "next track": line = "cmd 4"
            case "previous track": line = "cmd 5"
            default:
                if command.hasPrefix("set player position to ") {
                    line = "seek " + command.dropFirst("set player position to ".count)
                } else { line = nil } // no shuffle/repeat/volume for other apps
            }
            guard let line else { return }
            let name = track?.appName ?? ""
            let appID = NSWorkspace.shared.runningApplications.first {
                $0.localizedName == name && $0.activationPolicy == .regular
            }?.bundleIdentifier
            queue.async { [weak self] in
                // macOS sends commands to whatever it lists as playing. If this app isn't listed (a
                // paused web app it has forgotten), the command would reach another player, so
                // bring the app forward instead (to press play there).
                // (Being on macOS's list isn't enough: commands still go to the one it treats as current.)
                if let appID, Self.system.current()?.appName != name {
                    if line == "cmd 0" || line == "cmd 2" {
                        DispatchQueue.main.async {
                            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: appID).first {
                                Self.bringForward(app)
                            }
                        }
                    }
                    return
                }
                Self.system.send(line)
                guard refreshAfter else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    MainActor.assumeIsolated { self?.refresh() }
                }
            }
            return
        }
        if Self.isBrowser(id) {
            guard let js = Self.browserJS(for: command), let tab = track?.tab else { return }
            queue.async { [weak self] in
                _ = Self.runInTab(id, tab: tab, js: js)
                guard refreshAfter else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    MainActor.assumeIsolated { self?.refresh() }
                }
            }
            return
        }
        queue.async { [weak self] in
            _ = Self.run("tell application id \"\(id)\" to \(command)")
            guard refreshAfter else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
    }

    // MARK: YouTube in the browser

    /// Asks each YouTube tab what it's playing (the same details it gives your keyboard's media keys).
    nonisolated private static let pageJS = "(function(){var v=document.querySelector('#movie_player video')||document.querySelector('video');if(!v||!isFinite(v.duration)||v.duration<=0)return '';var m=navigator.mediaSession&&navigator.mediaSession.metadata;var art='';if(m&&m.artwork&&m.artwork.length){art=m.artwork[m.artwork.length-1].src;}var id=new URLSearchParams(location.search).get('v')||'';if(!art&&id){art='https://i.ytimg.com/vi/'+id+'/hqdefault.jpg';}return [v.paused?0:1,(m&&m.title)||document.title,(m&&m.artist)||'',Math.round(v.currentTime*1000),Math.round(v.duration),art,Math.round(v.volume*100),document.querySelector('.ad-showing')?1:0,(function(){var b=document.querySelector('.ytp-skip-ad-button,.ytp-ad-skip-button,.ytp-ad-skip-button-modern,.ytp-ad-skip-button-container button');return b&&b.offsetParent?1:0;})()].join(String.fromCharCode(10));})()"

    nonisolated private static func isYouTubeTest(_ v: String) -> String {
        "(\(v) contains \"youtube.com/watch\" or \(v) contains \"music.youtube.com\")"
    }

    nonisolated private static func queryBrowser(_ id: String) -> (track: TrackInfo?, blocked: Bool) {
        let js = pageJS.replacingOccurrences(of: "\"", with: "\\\"")
        let source: String
        if id == chrome {
            source = """
            tell application id "\(chrome)"
                set out to ""
                set blocked to false
                repeat with w in windows
                    repeat with t in tabs of w
                        set u to URL of t
                        if \(isYouTubeTest("u")) then
                            try
                                set r to execute t javascript "\(js)"
                                if r is not missing value and r is not "" then set out to out & (id of t as string) & linefeed & r & linefeed & "<<END>>" & linefeed
                            on error
                                set blocked to true
                            end try
                        end if
                    end repeat
                end repeat
                if out is "" and blocked then return "BLOCKED"
                return out
            end tell
            """
        } else {
            source = """
            tell application id "\(safari)"
                set out to ""
                set blocked to false
                repeat with wi from 1 to count of windows
                    repeat with ti from 1 to count of tabs of window wi
                        set u to URL of tab ti of window wi
                        if u is not missing value and \(isYouTubeTest("u")) then
                            try
                                set r to do JavaScript "\(js)" in tab ti of window wi
                                if r is not missing value and r is not "" then set out to out & (wi as string) & "," & (ti as string) & linefeed & r & linefeed & "<<END>>" & linefeed
                            on error
                                set blocked to true
                            end try
                        end if
                    end repeat
                end repeat
                if out is "" and blocked then return "BLOCKED"
                return out
            end tell
            """
        }
        guard let out = run(source, key: id)?.stringValue else { return (nil, false) }
        let readAt = Date()
        if out == "BLOCKED" { return (nil, true) }
        var found: [TrackInfo] = []
        for block in out.components(separatedBy: "<<END>>") {
            let p = block.trimmingCharacters(in: .newlines).components(separatedBy: "\n")
            guard p.count >= 8, !p[2].isEmpty else { continue }
            let (title, artist) = cleanYouTube(title: p[2], channel: p[3])
            found.append(TrackInfo(
                source: id, title: title, artist: artist,
                playing: p[1] == "1", shuffle: false, repeating: false,
                volume: Int(p[7]) ?? 100,
                position: (Double(p[4]) ?? 0) / 1000,
                duration: Double(p[5]) ?? 0,
                fetchedAt: readAt.addingTimeInterval(-0.02),
                artworkURL: p[6].isEmpty ? nil : p[6],
                tab: p[0],
                isAd: p.count > 8 && p[8] == "1",
                canSkipAd: p.count > 9 && p[9] == "1"))
        }
        return (found.first(where: \.playing) ?? found.first, false)
    }

    /// "Artist - Song (Official Video)" by "ArtistVEVO" → "Song" by "Artist".
    nonisolated static func cleanYouTube(title raw: String, channel raw2: String) -> (String, String) {
        var title = raw.replacingOccurrences(of: #"^\(\d+\)\s*"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s*-\s*YouTube( Music)?$"#, with: "", options: .regularExpression)
        var artist = raw2.replacingOccurrences(of: #"\s*-\s*Topic$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"VEVO$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        if let r = title.range(of: " - ") ?? title.range(of: " – ") ?? title.range(of: " — ") {
            artist = String(title[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
            title = String(title[r.upperBound...])
        }
        title = title.replacingOccurrences(
            of: #"\s*[\(\[][^\)\]]*(official|lyric|audio|video|visuali[sz]er|music video|hd|4k|mv)[^\)\]]*[\)\]]"#,
            with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"\s+(4K|HD|HQ)$"#, with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespaces)
        return (title.isEmpty ? raw : title, artist)
    }

    /// The page script for a player command (the same words used for Spotify and Music).
    nonisolated private static func browserJS(for command: String) -> String? {
        let v = "var v=document.querySelector('#movie_player video')||document.querySelector('video');if(!v)return '';"
        func wrap(_ body: String) -> String { "(function(){\(v)\(body)return 'ok';})()" }
        switch command {
        case "playpause": return wrap("if(v.paused){v.play()}else{v.pause()}")
        case "play": return wrap("v.play();")
        case "pause": return wrap("v.pause();")
        case "next track":
            return wrap("var b=document.querySelector('.ytp-next-button')||document.querySelector('ytmusic-player-bar .next-button');if(b)b.click();")
        case "previous track":
            return wrap("if(v.currentTime>3){v.currentTime=0}else{var b=document.querySelector('ytmusic-player-bar .previous-button')||document.querySelector('.ytp-prev-button');if(b&&b.offsetParent){b.click()}else{history.back()}}")
        default:
            if command.hasPrefix("set player position to "), let s = Double(command.dropFirst("set player position to ".count)) {
                return wrap("v.currentTime=\(s);")
            }
            if command.hasPrefix("set sound volume to "), let n = Double(command.dropFirst("set sound volume to ".count)) {
                return wrap("v.volume=\(max(0, min(1, n / 100)));")
            }
            return nil // shuffle and repeat aren't a thing on a YouTube page
        }
    }

    nonisolated private static func runInTab(_ id: String, tab: String, js raw: String) -> NSAppleEventDescriptor? {
        let js = raw.replacingOccurrences(of: "\"", with: "\\\"")
        if id == chrome {
            return run("""
            tell application id "\(chrome)"
                repeat with w in windows
                    repeat with t in tabs of w
                        if (id of t as string) is "\(tab)" then return execute t javascript "\(js)"
                    end repeat
                end repeat
            end tell
            """)
        }
        let parts = tab.split(separator: ",")
        guard parts.count == 2 else { return nil }
        return run("tell application id \"\(safari)\" to do JavaScript \"\(js)\" in tab \(parts[1]) of window \(parts[0])")
    }

    // MARK: AppleScript

    nonisolated private static func query(_ id: String) -> TrackInfo? {
        let modes = id == spotify
            ? "(shuffling as string) & linefeed & (repeating as string)"
            : "(shuffle enabled as string) & linefeed & ((song repeat is not off) as string)"
        let art = id == spotify ? " & linefeed & (artwork url of current track)" : ""
        // Spotify gives the length in milliseconds, Music in seconds. Rounded so the decimal separator never matters.
        let length = id == spotify ? "((round (dd / 1000)) as string)" : "((round dd) as string)"
        // Everything else is read first and the position last, so we know almost exactly when it was true.
        // Milliseconds, as a whole number, so the decimal separator never matters.
        let source = """
        tell application id "\(id)"
            if player state is stopped then return ""
            set s to "0"
            if player state is playing then set s to "1"
            set dd to duration of current track
            set head to s & linefeed & (name of current track) & linefeed & (artist of current track) & linefeed & \(modes) & linefeed & (sound volume as string)
            set tail to \(length)\(art)
            set pp to player position
            return head & linefeed & ((round (pp * 1000)) as string) & linefeed & tail
        end tell
        """
        guard let out = run(source, key: id)?.stringValue else { return nil }
        let readAt = Date() // the position was read at the very end, just before the reply
        let p = out.components(separatedBy: "\n")
        guard p.count >= 8, !p[1].isEmpty else { return nil }
        return TrackInfo(
            source: id, title: p[1], artist: p[2],
            playing: p[0] == "1",
            shuffle: p[3] == "true",
            repeating: p[4] == "true",
            volume: Int(p[5]) ?? 50,
            position: (Double(p[6]) ?? 0) / 1000,
            duration: Double(p[7]) ?? 0,
            fetchedAt: readAt.addingTimeInterval(-0.015),
            artworkURL: p.count > 8 ? p[8] : nil
        )
    }

    /// Scripts are compiled once and reused (faster replies = more accurate timing).
    nonisolated(unsafe) private static var compiled: [String: NSAppleScript] = [:]

    nonisolated private static func run(_ source: String, key: String) -> NSAppleEventDescriptor? {
        let script: NSAppleScript
        if let c = compiled[key] {
            script = c
        } else {
            guard let c = NSAppleScript(source: source) else { return nil }
            var e: NSDictionary?
            c.compileAndReturnError(&e)
            compiled[key] = c
            script = c
        }
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        return error == nil ? result : nil
    }

    nonisolated private static func run(_ source: String) -> NSAppleEventDescriptor? {
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        return error == nil ? result : nil
    }
}

// MARK: - Spotify links

enum SpotifyLink {
    static let kinds = ["playlist", "album", "artist", "track", "show", "episode"]

    /// Turns a share link (open.spotify.com/...) or a spotify: URI into a spotify: URI.
    static func uri(from text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("spotify:") { return t }
        guard let url = URL(string: t), let host = url.host, host.hasSuffix("spotify.com") else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard let i = parts.firstIndex(where: kinds.contains), i + 1 < parts.count else { return nil }
        return "spotify:\(parts[i]):\(parts[i + 1])"
    }

    /// Looks up the name and cover image using Spotify's public oEmbed endpoint (no login needed).
    static func lookup(uri: String) async -> (name: String, image: String?)? {
        let parts = uri.split(separator: ":")
        guard parts.count >= 3 else { return nil }
        let web = "https://open.spotify.com/\(parts[1])/\(parts[2])"
        var comps = URLComponents(string: "https://open.spotify.com/oembed")!
        comps.queryItems = [URLQueryItem(name: "url", value: web)]
        guard let url = comps.url,
              let (data, _) = try? await URLSession.shared.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let title = json["title"] as? String
        else { return nil }
        return (title, json["thumbnail_url"] as? String)
    }
}

extension NSImage {
    /// A bright version of the image's average color, for tinting UI.
    var accentColor: NSColor {
        guard let cg = cgImage(forProposedRect: nil, context: nil, hints: nil) else { return .white }
        var px = [UInt8](repeating: 0, count: 4)
        px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(
                data: buf.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        let c = NSColor(red: CGFloat(px[0]) / 255, green: CGFloat(px[1]) / 255,
                        blue: CGFloat(px[2]) / 255, alpha: 1)
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.usingColorSpace(.deviceRGB)?.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        if s < 0.12 { return .white }
        return NSColor(hue: h, saturation: min(s * 1.3, 0.85), brightness: max(b, 0.85), alpha: 1)
    }
}

// MARK: - macOS Now Playing

/// Reads what macOS shows as "Now Playing" (the YouTube app, Netflix, podcasts, other browsers...).
/// macOS only hands that to Apple's own programs, so a tiny helper runs inside Apple's /usr/bin/perl
/// and answers one line at a time. Used only from the player's background queue.
final class SystemNowPlaying: @unchecked Sendable {
    private var process: Process?
    private var input: FileHandle?
    private var output: FileHandle?
    private var buffer = Data()
    private var lastArt: Data?
    private var lastArtID = ""
    private var failures = 0
    // For players that report only the song (Anghami): our own clock, and details looked up once per song.
    private var ownClockKey = ""
    private var ownClockPosition = 0.0
    private var ownClockAt = Date()
    private var looked: [String: (art: String?, duration: Double)] = [:]

    private var helper: String? {
        Bundle.main.path(forResource: "NowPlayingHelper", ofType: "dylib")
    }

    private func start() -> Bool {
        if process?.isRunning == true { return true }
        guard failures < 5, let helper else { return false }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        p.arguments = ["-e", "use DynaLoader; my $l = DynaLoader::dl_load_file($ARGV[0], 0) or exit 1; my $s = DynaLoader::dl_find_symbol($l, 'notchisland_nowplaying_loop') or exit 1; my $x = DynaLoader::dl_install_xsub('main::loop', $s); &$x();", helper]
        let i = Pipe(), o = Pipe()
        p.standardInput = i; p.standardOutput = o; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { failures += 1; return false }
        process = p; input = i.fileHandleForWriting; output = o.fileHandleForReading
        buffer = Data(); lastArtID = ""
        return true
    }

    func stop() {
        process?.terminate(); process = nil; input = nil; output = nil
    }

    /// Sends one line and waits (briefly) for the one-line reply.
    @discardableResult func send(_ line: String) -> String? {
        guard start(), let input, let output else { return nil }
        do { try input.write(contentsOf: Data((line + "\n").utf8)) } catch { stop(); failures += 1; return nil }
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            if let nl = buffer.firstIndex(of: 10) {
                let reply = String(decoding: buffer[..<nl], as: UTF8.self)
                buffer.removeSubrange(...nl)
                return reply
            }
            let chunk = output.availableData // blocks until there's something (or the helper quits)
            if chunk.isEmpty { stop(); failures += 1; return nil }
            buffer.append(chunk)
        }
        return nil
    }

    func current() -> TrackInfo? {
        guard let reply = send("get"), let data = reply.data(using: .utf8),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawTitle = o["title"] as? String, !rawTitle.isEmpty else { return nil }
        let readAt = Date()
        failures = 0
        var bundle = o["bundle"] as? String ?? ""
        var app = (o["app"] as? String ?? "").replacingOccurrences(of: " Graphics and Media", with: "")
        if bundle.hasPrefix("com.apple.WebKit") { bundle = "web." + app } // a web app's media process
        if app.isEmpty { app = bundle }
        // The helper sends the picture only when it changes, and it can arrive a moment after the title.
        if let artID = o["artID"] as? String, artID != lastArtID {
            lastArtID = artID
            lastArt = nil
        }
        if let a = (o["art"] as? String).flatMap({ Data(base64Encoded: $0) }) { lastArt = a }
        var title = rawTitle, artist = o["artist"] as? String ?? ""
        if app.localizedCaseInsensitiveContains("youtube") || artist.hasSuffix("VEVO") || artist.hasSuffix(" - Topic") {
            (title, artist) = NowPlayingMonitor.cleanYouTube(title: rawTitle, channel: artist)
        }
        if artist.isEmpty { artist = app }
        // Some players leave the play speed at 0 while playing (Anghami); macOS's own flag knows better.
        let rate = o["rate"] as? Double ?? 0
        let playing = rate > 0 || (o["isPlaying"] as? Bool ?? false)
        var position = o["elapsed"] as? Double ?? 0
        var duration = o["duration"] as? Double ?? 0
        var artURL: String?
        if duration <= 0 && position <= 0 && rate <= 0 && artist != app {
            // Only the song's name: look up its length and cover, and keep time ourselves.
            let key = title + "|" + artist
            if looked[key] == nil { looked[key] = Self.lookUp(title: title, artist: artist) }
            duration = looked[key]?.duration ?? 0
            if lastArt == nil { artURL = looked[key]?.art }
            if key != ownClockKey {
                ownClockKey = key; ownClockPosition = 0; ownClockAt = readAt
            } else if ownClockPlaying {
                ownClockPosition += readAt.timeIntervalSince(ownClockAt)
            }
            ownClockAt = readAt
            ownClockPlaying = playing
            position = duration > 0 ? min(ownClockPosition, duration) : ownClockPosition
        }
        return TrackInfo(
            source: bundle, title: title, artist: artist,
            playing: playing, shuffle: false, repeating: false, volume: 100,
            position: position,
            duration: duration,
            fetchedAt: readAt,
            artworkURL: artURL,
            viaSystem: true, appName: app, artworkData: lastArt)
    }

    private var ownClockPlaying = false

    /// The song's length and cover from Deezer's public search (no account), once per song.
    private static func lookUp(title: String, artist: String) -> (art: String?, duration: Double) {
        let clean = title.replacingOccurrences(of: #"\s*[\(\[].*?[\)\]]"#, with: "", options: .regularExpression)
        var c = URLComponents(string: "https://api.deezer.com/search")!
        c.queryItems = [.init(name: "q", value: "track:\"\(clean)\" artist:\"\(artist)\""), .init(name: "limit", value: "1")]
        guard let url = c.url else { return (nil, 0) }
        var req = URLRequest(url: url, timeoutInterval: 6)
        req.setValue("Macustomize (macOS app)", forHTTPHeaderField: "User-Agent")
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var result: (art: String?, duration: Double) = (nil, 0)
        URLSession.shared.dataTask(with: req) { data, _, _ in
            if let data, let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let first = (o["data"] as? [[String: Any]])?.first {
                let album = first["album"] as? [String: Any]
                result = (album?["cover_xl"] as? String ?? album?["cover_big"] as? String,
                          Double(first["duration"] as? Int ?? 0))
            }
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + 7)
        return result
    }
}
