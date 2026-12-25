import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers
import UserNotifications

enum Flash: Equatable {
    case screenshot
    case charging
    case phase(FocusTimer.Phase) // a focus or break just started
}

@MainActor
final class IslandModel: ObservableObject {
    @Published var expanded = false
    @Published var notchSize = CGSize(width: 185, height: 32)
    @Published var flash: Flash?
    @Published var tab: IslandTab = .home
    @Published var dropTargeted = false
    @Published var dragKind: DragKind? // something is being dragged onto the island
    @Published var screenshot: Screenshot? // the screenshot you just took, shown in the island
    @Published var peek: Peek?             // the closed island grows for a moment to show this
    @Published var hovering = false        // pointer is on the notch, about to open
    @Published var edge: EdgeHUD?          // a trackpad edge is in use: brightness, volume or its tools
    @Published var recordingSince: Date?   // the screen is being recorded

    struct Peek: Equatable {
        let id = UUID()
        var icon: String
        var tint: Color = .white
        var title: String
        var subtitle: String = ""
        var image: NSImage? = nil
        static func == (a: Peek, b: Peek) -> Bool { a.id == b.id }
    }

    struct Screenshot: Equatable {
        let url: URL
        let image: NSImage
    }

    enum DragKind { case files, link }
    @Published var hint: String? // short message shown in the island, e.g. after adding a playlist

    let settings: Settings
    let recent: RecentApps
    let focus: FocusTimer

    static let topRadius: (collapsed: CGFloat, expanded: CGFloat) = (8, 16)
    var mediaHeight: CGFloat { settings.data.showProgress && settings.data.showNowPlaying ? 94 : 78 }
    static let notchGap: CGFloat = 6       // empty space kept on each side of the camera
    static let focusHeight: CGFloat = 88
    static let libraryControlsHeight: CGFloat = 30
    static let libraryTilesHeight: CGFloat = 84
    static let ambientRowHeight: CGFloat = 28
    static let shelfHeight: CGFloat = 84
    static let clipboardHeight: CGFloat = 100
    static let screenshotHeight: CGFloat = 104
    static let lyricHeight: CGFloat = 24
    weak var lyrics: LyricsStore?

    /// A lyric line shows under the player when the song has synced lyrics.
    var showsLyrics: Bool { settings.data.showLyrics && settings.data.showNowPlaying && (lyrics?.available ?? false) }

    init(settings: Settings, recent: RecentApps, focus: FocusTimer) {
        self.settings = settings
        self.recent = recent
        self.focus = focus
        // The top row's width only changes with settings: work it out then, not on every mouse move.
        headerSide = Self.measureHeader(settings)
        sideCancel = settings.$data.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self else { return }
                self.headerSide = Self.measureHeader(self.settings)
            } }
        }
    }

    private var sideCancel: AnyCancellable?

    var isOpen: Bool { expanded && edge == nil }

    /// The tab to draw: falls back to Home if the chosen tab was turned off.
    var currentTab: IslandTab { settings.enabledTabs.contains(tab) ? tab : .home }

    func showsMedia(_ player: NowPlayingMonitor) -> Bool {
        let s = settings.data
        return (s.showNowPlaying && player.track != nil) || s.showClockWhenIdle
    }

    var visibleApps: [RecentApp] {
        let s = settings.data
        guard s.showRecentApps else { return [] }
        return recent.visible(count: s.recentAppCount, hideFrontmost: s.hideFrontmostApp)
    }

    var appsRowHeight: CGFloat { settings.data.showAppNames ? 60 : 44 }

    // MARK: Live activities, highest priority first

    enum Activity: Equatable { case peek, recording, screenshot, charging, phase(FocusTimer.Phase), focus, music, none }


    /// Settings preview uses this to show a specific live activity.
    var forcedActivity: Activity?

    func activity(_ player: NowPlayingMonitor) -> Activity {
        if let forcedActivity { return forcedActivity }
        let s = settings.data
        if peek != nil { return .peek }
        if recordingSince != nil { return .recording }
        if flash == .screenshot && screenshot != nil { return .screenshot }
        if flash == .charging && s.chargingActivity { return .charging }
        if case .phase(let p) = flash, s.focusActivity { return .phase(p) }
        if s.focusActivity && s.showFocusTab && focus.isRunning { return .focus }
        if s.musicActivity && s.showNowPlaying && player.isPlaying { return .music }
        return .none
    }

    // MARK: Size

    private func contentHeight(_ player: NowPlayingMonitor) -> CGFloat {
        if dragKind != nil { return Self.shelfHeight + 12 }
        if screenshot != nil { return Self.screenshotHeight + 12 }
        switch currentTab {
        case .home:
            var h: CGFloat = 0
            if showsMedia(player) { h += mediaHeight + 12 }
            if showsLyrics && player.track != nil { h += Self.lyricHeight + 6 }
            if !visibleApps.isEmpty { h += appsRowHeight + 12 }
            return max(h, 40)
        case .library:
            return Self.libraryControlsHeight + 12 + Self.libraryTilesHeight + 12
        case .focus:
            return Self.focusHeight + 10 + Self.ambientRowHeight + 12
        case .shelf:
            return Self.shelfHeight + 12
        case .clipboard:
            return Self.clipboardHeight + 12
        }
    }

    /// Width of each side of a live activity. Compact keeps more of the menu bar free.
    /// The clock's share of each side: the time on the left, the date on the right.
    static let clockWidth: CGFloat = 55
    func showsClock(_ a: Activity) -> Bool {
        switch a {
        case .none: return settings.data.notchClock != .off
        case .music: return settings.data.notchClock == .always
        default: return false
        }
    }
    /// How far the closed notch reaches out on each side.
    func ear(_ a: Activity) -> CGFloat {
        let clock = showsClock(a) ? Self.clockWidth : 0
        return a == .none ? (clock > 0 ? clock + 10 : 0) : earWidth + clock
    }
    var earWidth: CGFloat { notchSize.height + (settings.data.compactActivities ? 2 : 14) }

    /// Width needed to fit the tabs and icons beside the camera.
    /// Room each side of the notch needs: whichever is wider, the tabs or the icons (measured, so no wasted space).
    @Published private(set) var headerSide: CGFloat = 120

    private static func measureHeader(_ settings: Settings) -> CGFloat {
        func width(_ items: [TopItem]) -> CGFloat {
            let shown = items.filter { $0.tab == nil || settings.enabledTabs.count > 1 }
            let gaps = zip(shown, shown.dropFirst()).reduce(CGFloat(0)) { $0 + TopItem.gap($1.0, $1.1) }
            let w = shown.reduce(0) { $0 + $1.width } + gaps
            return shown.isEmpty || (shown.allSatisfy { $0.tab != nil } && settings.enabledTabs.count <= 1) ? 70 : w
        }
        return ceil(max(width(settings.topRow(left: true)), width(settings.topRow(left: false)))) + 2
    }
    var sideBySideWidth: CGFloat { notchSize.width + 2 * (Self.notchGap + headerSide + 10 + Self.topRadius.expanded) }

    /// Visible size of the island for the current state.
    func size(player: NowPlayingMonitor) -> CGSize {
        if isOpen {
            var h = notchSize.height + contentHeight(player) + 12
            let w = max(settings.data.expandedWidth, sideBySideWidth)
            return CGSize(width: w, height: h)
        }
        var w = notchSize.width + 2 * Self.topRadius.collapsed
        if let edge { return CGSize(width: w + 2 * EdgeHUDView.side(edge, notch: notchSize.width), height: notchSize.height + EdgeHUDView.drop(edge)) }
        if let peek {
            // Grows below the notch, like a sneak peek.
            w += 2 * 92
            return CGSize(width: w, height: notchSize.height + 44)
        }
        var h = notchSize.height
        let now = activity(player)
        if ear(now) > 0 {
            w += 2 * ear(now) // "ears" on each side of the notch
            // Neon's outline needs to clear the camera housing, which would hide half the line.
            if settings.data.theme == .neon { h += 1.5 }
        }
        if hovering && settings.data.hoverGrow {
            w += 14; h += 4 // a little "I'm about to open" nudge
        }
        return CGSize(width: w, height: h)
    }
}

/// Things the island's buttons can ask the app to do.
struct IslandActions {
    var open: () -> Void
    var openApp: (RecentApp) -> Void
    var openSettings: () -> Void
    var playPlaylist: (SavedPlaylist) -> Void
    var addFromClipboard: () -> Void
    var drop: ([NSItemProvider]) -> Bool
    var showTab: (IslandTab) -> Void
    var openSpotify: () -> Void
    var say: (String) -> Void
    var screenshotAction: (ScreenshotAction) -> Void = { _ in }
    var search: MusicSearch? = nil
}

enum ScreenshotAction { case copy, open, reveal, trash, dismiss }

/// Borderless panel that floats above the menu bar and never steals focus.
final class NotchPanel: NSPanel {
    // Only becomes key when you click into a text field (see becomesKeyOnlyIfNeeded).
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Lets buttons respond to the first click without activating the app.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class NotchController {
    let settings = Settings()
    let recent = RecentApps()
    let focus: FocusTimer
    let model: IslandModel
    let player = NowPlayingMonitor()
    let battery = BatteryMonitor()
    let shelf = Shelf()
    let ambient = AmbientPlayer()
    let clipboard = ClipboardHistory()
    let spotifyAccount = SpotifyAccount()
    private lazy var musicSearch: MusicSearch = {
        let m = MusicSearch(player: player, account: spotifyAccount)
        m.makeKey = { [weak self] in self?.panel.makeKey() }
        return m
    }()
    let screenshots = ScreenshotWatcher()
    let bluetooth = BluetoothMonitor()
    private let airDrop = AirDropWatcher()
    private let fixedSpace = FixedSpace()
    let lyrics = LyricsStore()
    let stats = ProcessStats()
    private var peekClear: DispatchWorkItem?
    private var swipe = CGPoint.zero
    private var swipeDone = false
    private var lastBatteryAlert = 101
    private var screenshotClear: DispatchWorkItem?
    let settingsWindow: SettingsWindowController
    private var bag: Set<AnyCancellable> = []

    private let panel: NotchPanel
    /// The window's fixed size: room for the open island plus its shadow. (Resizing it to hug the
    /// island was tried; every resize re-lays out everything and the hover area jumps around.)
    private let canvas = CGSize(width: 760, height: 380)
    private var monitors: [Any] = []
    private var pending: DispatchWorkItem?
    private var flashClear: DispatchWorkItem?
    private var holdOpenUntil = Date.distantPast
    private var dragStartCount = 0
    private var dragFromOutside = false
    /// Polls during drags that start in the island: macOS doesn't report those to the app's event monitors.
    private var dragWatch: Timer?

    /// A file or link is being dragged right now (not just a window or a text selection).
    private var fileDragActive: Bool {
        NSEvent.pressedMouseButtons != 0 && NSPasteboard(name: .drag).changeCount != dragStartCount
    }

    /// While something is dragged, the island steps out of the fixed layer so macOS offers it the
    /// drop (otherwise the file lands on whatever is behind it). It goes back once the drag is over.
    private var unpinnedForDrop = false
    private func unpinForDrop() {
        guard !unpinnedForDrop else { return }
        unpinnedForDrop = true
        fixedSpace.release(panel)
        Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { t.invalidate(); return }
                guard NSEvent.pressedMouseButtons == 0 else { return }
                t.invalidate()
                // Let the drop finish before going back.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    self.unpinnedForDrop = false
                    if self.panel.isVisible { self.fixedSpace.hold(self.panel) }
                }
            }
        }
    }

    private func startDragWatch() {
        dragWatch?.invalidate()
        let t = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { t.invalidate(); return }
                if NSEvent.pressedMouseButtons == 0 { t.invalidate(); self.dragWatch = nil; return }
                self.checkDrag()
                self.updateHover()
            }
        }
        t.tolerance = 0.03
        dragWatch = t
    }
    private var musicPausedForBreak = false
    private var hotKey: HotKey?
    private var keyboardOpen = false        // opened with the shortcut: stays open until you close it
    private var hiddenForFullScreen = false
    private let edges = TrackpadEdges()
    private let edgeTools = EdgeToolRunner()
    private lazy var stash = CornerStash(level: NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3))

    init() {
        focus = FocusTimer(settings: settings)
        model = IslandModel(settings: settings, recent: recent, focus: focus)
        settingsWindow = SettingsWindowController(settings: settings, recent: recent, player: player,
                                                  battery: battery, focus: focus, islandModel: model,
                                                  shelf: shelf, ambient: ambient,
                                                  clipboard: clipboard,
                                                  spotifyAccount: spotifyAccount)
        panel = NotchPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isMovable = false
        panel.ignoresMouseEvents = true
        panel.becomesKeyOnlyIfNeeded = true

        let actions = IslandActions(
            open: { [weak self] in self?.setExpanded(true) },
            openApp: { [weak self] app in
                self?.recent.open(app)
                self?.setExpanded(false)
            },
            openSettings: { [weak self] in self?.openSettings() },
            playPlaylist: { [weak self] list in
                guard let self else { return }
                self.player.playSpotify(uri: list.uri, shuffle: self.settings.data.shuffleOnPlay)
                self.say("Playing \(list.name)")
            },
            addFromClipboard: { [weak self] in self?.addFromClipboard() },
            drop: { [weak self] providers in self?.handleDrop(providers) ?? false },
            showTab: { [weak self] tab in self?.model.tab = tab },
            openSpotify: { [weak self] in self?.openSpotify() },
            say: { [weak self] text in self?.say(text) },
            screenshotAction: { [weak self] action in self?.screenshotAction(action) },
            search: musicSearch
        )
        let root = IslandView(model: model, player: player, battery: battery,
                              settings: settings, recent: recent, focus: focus, actions: actions)
            .environmentObject(shelf)
            .environmentObject(ambient)
            .environmentObject(clipboard)
            .environmentObject(spotifyAccount)
            .environmentObject(lyrics)
            .environmentObject(stats)
        let host = FirstMouseHostingView(rootView: root)
        host.frame = NSRect(origin: .zero, size: canvas)
        host.autoresizingMask = [.width, .height]
        panel.contentView = host

        battery.onPluggedIn = { [weak self] in self?.showFlash(.charging, for: self?.settings.data.chargingDuration ?? 3) }
        focus.onPhaseEnd = { [weak self] ended, next, autoStarted in
            self?.phaseEnded(ended, next: next, autoStarted: autoStarted)
        }
        focus.onStateChange = { [weak self] in self?.focusChanged() }
        screenshots.onNew = { [weak self] url in self?.screenshotTaken(url) }
        setUpPeeks()
        setUpStash()
        setUpEdges()
        setUpDrawing()

        ambient.volume = settings.data.ambientVolume
        settings.$data.map(\.ambientVolume).removeDuplicates().sink { [weak self] v in
            MainActor.assumeIsolated { self?.ambient.volume = v }
        }.store(in: &bag)
        settingsWindow.onVisibilityChange = { [weak self] visible in
            if visible { self?.player.refresh() }
        }
        // Clipboard follows its settings.
        settings.$data
            .map { "\($0.clipboardLimit)|\($0.clipboardRemember)|\($0.showClipboardTab)" }
            .removeDuplicates()
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        let d = self.settings.data
                        self.clipboard.enabled = d.showClipboardTab
                        self.clipboard.limit = d.clipboardLimit
                        self.clipboard.remember = d.clipboardRemember
                    }
                }
            }
            .store(in: &bag)
        reposition()

        // Keyboard shortcut to open and close the island.
        hotKey = HotKey { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.toggleFromKeyboard() } }
        }
        settings.$data
            .map { [$0.hotkeyEnabled ? 1 : 0, $0.hotkeyCode, $0.hotkeyMods] }
            .removeDuplicates()
            .sink { [weak self] v in
                MainActor.assumeIsolated {
                    if v[0] == 1 { self?.hotKey?.register(code: v[1], mods: v[2]) } else { self?.hotKey?.unregister() }
                }
            }
            .store(in: &bag)
        // Move to another display, or show/hide for full screen, when those settings change.
        settings.$data
            .map { "\($0.screenChoice.rawValue)|\($0.hideInFullScreen)" }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.reposition()
                        self?.checkFullScreen()
                    }
                }
            }
            .store(in: &bag)
    }

    func openSettings() {
        settingsWindow.show()
    }

    private lazy var welcomeWindow = WelcomeWindowController(settings: settings, island: model) { [weak self] in
        self?.openSettings()
    }

    func openWelcome() {
        welcomeWindow.show()
    }

    func willQuit() {
        edgeTools.stopRecording()
        focus.prepareForQuit()
        if focusShortcutOn { ShortcutsRunner.run(settings.data.shortcutOnFocusEnd) }
    }

    func show() {
        panel.orderFrontRegardless()
        fixedSpace.hold(panel)

        let handler: (NSEvent) -> Void = { [weak self] e in
            MainActor.assumeIsolated {
                if e.type == .leftMouseDragged { self?.checkDrag() }
                self?.updateHover()
            }
        }
        // Only drags from other apps here. Watching every mouse move on the whole screen woke the app
        // 60–120 times a second whenever you used the mouse; the hover timer looks at the pointer instead.
        if let g = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged], handler: handler) {
            monitors.append(g)
        }
        manageHoverTimer()
        if let l = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .mouseExited], handler: { e in
            handler(e); return e
        }) {
            monitors.append(l)
        }
        // Remember where a drag starts, so only drags from other apps show the drop area.
        if let d = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown], handler: { [weak self] e in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.dragFromOutside = false
                self.dragStartCount = NSPasteboard(name: .drag).changeCount
                self.startDragWatch()
            }
            return e
        }) {
            monitors.append(d)
        }
        let mouseUp: (NSEvent) -> Void = { [weak self] _ in
            MainActor.assumeIsolated {
                // Let the drop finish first, then put the island back to normal.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self?.model.dragKind = nil }
            }
        }
        if let u = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp], handler: mouseUp) { monitors.append(u) }
        if let u = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseUp], handler: { e in mouseUp(e); return e }) {
            monitors.append(u)
        }
        // Clicking anywhere outside the open island closes it right away.
        if let c = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] e in
            MainActor.assumeIsolated {
                guard let self else { return }
                if e.type == .leftMouseDown {
                    self.dragFromOutside = true
                    self.dragStartCount = NSPasteboard(name: .drag).changeCount
                }
                guard self.model.expanded,
                      !self.islandRect(margin: 6).contains(NSEvent.mouseLocation) else { return }
                self.holdOpenUntil = .distantPast
                self.setExpanded(false)
            }
        }) {
            monitors.append(c)
        }
        // Trackpad swipes on the island.
        let scroll: (NSEvent) -> Void = { [weak self] e in MainActor.assumeIsolated { self?.handleScroll(e) } }
        // Scrolling elsewhere on screen is only watched while the pointer is near the notch (see manageHoverTimer).
        globalScroll = scroll
        if let l = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel], handler: { e in scroll(e); return e }) {
            monitors.append(l)
        }
        // Keys while the island has the keyboard (after opening it with the shortcut).
        if let k = NSEvent.addLocalMonitorForEvents(matching: [.keyDown], handler: { [weak self] e in
            MainActor.assumeIsolated { (self?.handleKey(e) ?? false) ? nil : e }
        }) {
            monitors.append(k)
        }

        // Hide while an app is full screen.
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    // Spaces animate; check again once they've settled.
                    self?.checkFullScreen()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self?.checkFullScreen() }
                }
            }
        }
        // Safety net only; switching apps or Spaces already triggers a check.
        let fs = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkFullScreen() }
        }
        fs.tolerance = 5
    }

    // MARK: Full screen

    private func checkFullScreen() {
        guard let s = screen else { return }
        let hide = settings.data.hideInFullScreen && FullScreenDetector.isFullScreen(on: s)
        guard hide != hiddenForFullScreen else { return }
        hiddenForFullScreen = hide
        if hide {
            setExpanded(false)
            panel.orderOut(nil)
        } else {
            panel.orderFrontRegardless()
            fixedSpace.hold(panel)
        }
    }

    // MARK: Keyboard

    func toggleFromKeyboard() {
        if model.expanded {
            setExpanded(false)
            return
        }
        if hiddenForFullScreen { panel.orderFrontRegardless(); fixedSpace.hold(panel) }
        keyboardOpen = true
        setExpanded(true)
        panel.makeKey()
    }

    /// Esc closes, ←/→ or 1–5 switch tabs, Space plays/pauses (or starts the timer on the Focus tab).
    private func handleKey(_ e: NSEvent) -> Bool {
        guard model.expanded, panel.isKeyWindow else { return false }
        if e.keyCode == 53 { setExpanded(false); return true } // Esc
        if panel.firstResponder is NSTextView { return false }   // typing in the intention box
        let tabs = settings.enabledTabs
        let i = tabs.firstIndex(of: model.currentTab) ?? 0
        switch e.keyCode {
        case 123: model.tab = tabs[(i - 1 + tabs.count) % tabs.count]; return true
        case 124: model.tab = tabs[(i + 1) % tabs.count]; return true
        case 49:
            if model.currentTab == .focus { focus.toggle() } else { player.togglePlay() }
            return true
        default:
            if let n = Int(e.charactersIgnoringModifiers ?? ""), n >= 1, n <= tabs.count {
                model.tab = tabs[n - 1]
                return true
            }
            return false
        }
    }

    private var screen: NSScreen? {
        switch settings.data.screenChoice {
        case .builtIn:
            return NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.screens.first
        case .main:
            return NSScreen.screens.first // the display with the menu bar
        }
    }

    func reposition() {
        guard let s = screen else { return }
        let f = s.frame
        var height = s.safeAreaInsets.top
        var width: CGFloat = 185
        if height > 0, let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea {
            width = f.width - l.width - r.width
        } else {
            height = 32 // no notch: show a pill at the top of the screen
            width = 160
        }
        model.notchSize = CGSize(width: width, height: height)
        stash.place()
        panel.setFrame(
            NSRect(x: f.midX - canvas.width / 2, y: f.maxY - canvas.height,
                   width: canvas.width, height: canvas.height),
            display: true
        )
    }

    /// Where the pointer counts as "on the island" for hovering: while closed, only the notch
    /// itself (not the song "ears" beside it or the space around it); while open, the whole island.
    private func pointerIsOn() -> Bool {
        let p = NSEvent.mouseLocation
        if model.expanded { return islandRect(margin: 6).contains(p) }
        // Holding a mouse button (dragging a window, selecting text…): don't open.
        // Files dragged up to the notch still open it, to drop them on the shelf (see checkDrag).
        if settings.data.stayClosedWhileDragging && NSEvent.pressedMouseButtons != 0 && !fileDragActive { return false }
        let f = panel.frame, n = model.notchSize
        return NSRect(x: f.midX - n.width / 2, y: f.maxY - n.height, width: n.width, height: n.height + 2).contains(p)
    }

    /// The island's visible area on screen, grown by `margin` on each side.
    private func islandRect(margin: CGFloat) -> NSRect {
        let size = model.size(player: player)
        let f = panel.frame
        // Extend a bit above the top edge so the very top pixel row always counts.
        return NSRect(x: f.midX - size.width / 2, y: f.maxY - size.height,
                      width: size.width, height: size.height + 2)
            .insetBy(dx: -margin, dy: -margin)
    }

    /// The panel only takes the mouse while the pointer is over the island itself,
    /// so windows and menu bar items around it keep working.
    private func updatePassThrough() {
        let over = islandRect(margin: 2).contains(NSEvent.mouseLocation)
        let interactive = over && (model.expanded || settings.data.openMode == .click)
        if panel.ignoresMouseEvents == interactive { panel.ignoresMouseEvents = !interactive }
    }

    private func setExpanded(_ on: Bool) {
        pending?.cancel()
        pending = nil
        guard model.expanded != on else { return }
        if !on { musicSearch.close() }
        if on {
            switch settings.data.openTo {
            case .home: model.tab = .home
            case .smart: model.tab = focus.isActive && settings.data.showFocusTab ? .focus : .home
            case .last: break
            }
        }
        model.expanded = on
        model.hovering = false
        player.islandOpen = on
        stats.active = on && settings.data.showStats
        if on { shelf.prune() }
        if on { clearPeek() }
        if !on {
            model.dragKind = nil
            keyboardOpen = false
            if model.flash != .screenshot { model.screenshot = nil }
        }
        updatePassThrough()
        if !on && panel.isKeyWindow {
            // Give the keyboard back to the app you were using.
            panel.makeFirstResponder(nil)
            panel.resignKey()
            NSWorkspace.shared.frontmostApplication?.activate()
        }
        if on {
            if settings.data.haptics {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
            player.refresh()
        }
    }

    /// Fallback check (in case no mouse event arrives, e.g. the pointer leaves very fast).
    /// Runs only while the pointer is near the notch or the island is open, so it costs nothing otherwise.
    private var hoverTimer: Timer?
    private var hoverInterval: TimeInterval = 0
    private var globalScroll: ((NSEvent) -> Void)?
    private var scrollMonitor: Any?

    /// Checks where the pointer is: 10 times a second near the notch or while open (so it still opens
    /// within a blink), twice a second anywhere else. Far cheaper than being told about every mouse move.
    private func manageHoverTimer() {
        let near = islandRect(margin: 120).contains(NSEvent.mouseLocation)
        let busy = model.expanded || model.hovering || near || pending != nil
        // Open: 4 times a second is plenty to notice the pointer leaving (it also gets mouse events then).
        let every: TimeInterval = model.expanded ? 0.25 : (busy ? 0.1 : 0.5)
        // Watch trackpad swipes only near the notch, not every scroll anywhere on screen.
        let wantScroll = near && settings.data.swipeGestures && globalScroll != nil
        if wantScroll, scrollMonitor == nil, let h = globalScroll {
            scrollMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.scrollWheel], handler: h)
        } else if !wantScroll, let m = scrollMonitor {
            NSEvent.removeMonitor(m)
            scrollMonitor = nil
        }
        guard every != hoverInterval || hoverTimer == nil else { return }
        hoverTimer?.invalidate()
        hoverInterval = every
        let t = Timer.scheduledTimer(withTimeInterval: every, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateHover() }
        }
        t.tolerance = every * 0.2
        hoverTimer = t
    }

    private func updateHover() {
        defer { manageHoverTimer() }
        if hiddenForFullScreen { return }
        updatePassThrough()
        let inside = pointerIsOn()
        let nudge = inside && !model.expanded && settings.data.openMode == .hover && !keyboardOpen
        if model.hovering != nudge { model.hovering = nudge }

        // Opened with the keyboard: stays open until Esc, the shortcut or a click elsewhere.
        // Once the pointer comes over it, it behaves normally again.
        if keyboardOpen {
            if inside { keyboardOpen = false }
            return
        }

        // Typing in a box on the island: stay open until Esc or a click elsewhere.
        if model.expanded && !inside && panel.isKeyWindow && panel.firstResponder is NSTextView { return }

        // Opened by the app itself (e.g. a session ended): stay open for a moment.
        if model.expanded && !inside && Date() < holdOpenUntil { return }

        // Click mode: the view opens it on tap; only closing is handled here.
        if settings.data.openMode == .click && !model.expanded { return }

        guard inside != model.expanded else { pending?.cancel(); pending = nil; return }
        guard pending == nil else { return }

        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.pending = nil
                guard self.pointerIsOn() == inside else { return }
                self.setExpanded(inside)
            }
        }
        pending = work
        let delay = inside ? settings.data.hoverDelay : 0.15
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func showFlash(_ flash: Flash, for seconds: Double) {
        model.flash = flash
        flashClear?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.model.flash = nil }
        }
        flashClear = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    // MARK: Focus

    private func phaseEnded(_ ended: FocusTimer.Phase, next: FocusTimer.Phase, autoStarted: Bool) {
        let s = settings.data
        if s.playSound { NSSound(named: NSSound.Name(s.sound))?.play() }
        if s.notifyOnPhaseEnd { notify(ended: ended, next: next, autoStarted: autoStarted) }

        if s.pauseMusicOnBreak {
            if next.isBreak, player.isPlaying {
                player.pause()
                musicPausedForBreak = true
            } else if next == .focus, musicPausedForBreak {
                if autoStarted { player.play() }
                musicPausedForBreak = false
            }
        }

        if s.openOnPhaseEnd && s.showFocusTab {
            model.tab = .focus
            holdOpenUntil = Date().addingTimeInterval(5)
            setExpanded(true)
        } else {
            showFlash(.phase(next), for: 4)
        }
    }

    // MARK: Trackpad edges

    private func setUpEdges() {
        edges.show = { [weak self] hud in
            guard let self, self.model.edge != hud else { return }
            // Hidden for a full-screen app: come out just for this, then go back.
            if self.hiddenForFullScreen {
                if hud != nil { self.panel.orderFrontRegardless(); self.fixedSpace.hold(self.panel) }
                else if !self.model.expanded { self.panel.orderOut(nil) }
            }
            self.model.edge = hud
        }
        edges.perform = { [weak self] tool in
            // Once the buttons have left the notch, so they aren't in the picture.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { MainActor.assumeIsolated { self?.edgeTools.run(tool) } }
        }
        edges.active = { [weak self] in self?.edgeTools.active ?? [] }
        edgeTools.say = { [weak self] icon, tint, title, detail in
            self?.peek(.init(icon: icon, tint: tint, title: title, subtitle: detail), seconds: 2.5)
        }
        edgeTools.recordingChanged = { [weak self] since in self?.model.recordingSince = since }
        settings.$data.sink { [weak self] d in
            MainActor.assumeIsolated {
                guard let edges = self?.edges else { return }
                edges.key = d.edgeKey
                edges.tools = d.edgeTools
                edges.haptics = d.haptics
                self?.edgeTools.recordingFolder = d.recordingFolder
            }
        }.store(in: &bag)
        settings.$data.map(\.trackpadEdges).removeDuplicates().sink { [weak self] on in
            MainActor.assumeIsolated { self?.edges.setEnabled(on) }
        }.store(in: &bag)
    }

    // MARK: Draw to open

    private func setUpDrawing() {
        edges.drawing = { [weak self] strokes in self?.edges.show?(strokes.map { .drawing($0, nil) }) }
        edges.drew = { [weak self] strokes in self?.drew(strokes) }
        // Listen for the key only if there's a drawing to recognize or to record.
        settings.$data.combineLatest(DoodleLesson.shared.$learning).sink { [weak self] d, learning in
            MainActor.assumeIsolated {
                self?.edges.drawKey = learning != nil || d.doodles.contains { !$0.strokes.isEmpty } ? d.doodleKey : nil
            }
        }.store(in: &bag)
    }

    private func drew(_ strokes: [[CGPoint]]) {
        let lesson = DoodleLesson.shared, all = settings.data.doodles
        let result: EdgeHUD.DrawingResult
        if let id = lesson.learning, let i = all.firstIndex(where: { $0.id == id }) {
            if let twin = DoodleMatcher.twin(of: strokes, in: all.filter { $0.id != id }) {
                lesson.problem = "That looks too much like the one for \(twin.name). Try a different shape."
                result = .unknown("Too close to \(twin.name)'s, try another")
            } else {
                lesson.problem = nil
                settings.data.doodles[i].strokes = DoodleMatcher.compact(strokes)
                lesson.learning = nil
                result = .saved(settings.data.doodles[i])
            }
        } else if let match = DoodleMatcher.best(strokes, in: all) {
            if FileManager.default.fileExists(atPath: match.app) {
                NSWorkspace.shared.open(URL(fileURLWithPath: match.app))
                result = .opens(match)
            } else {
                result = .unknown("\(match.name) isn't on this Mac")
            }
        } else {
            result = .unknown("Not sure which one that is, try again")
        }
        if case .unknown = result {} else { edges.tick() }
        let hud = EdgeHUD.drawing(strokes, result)
        edges.show?(hud)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { [weak self] in
            MainActor.assumeIsolated { if self?.model.edge == hud { self?.edges.show?(nil) } }
        }
    }

    // MARK: Corner stash

    private func setUpStash() {
        settings.$data.map(\.cornerStash).removeDuplicates().sink { [weak self] on in
            MainActor.assumeIsolated { self?.stash.setEnabled(on) }
        }.store(in: &bag)
        settings.$data.map { $0.theme == .neon }.removeDuplicates().sink { [weak self] on in
            MainActor.assumeIsolated { self?.stash.setNeon(on) }
        }.store(in: &bag)
    }

    // MARK: Peeks (song, Bluetooth, battery)

    private func setUpPeeks() {
        bluetooth.onChange = { [weak self] name, connected, icon in
            guard let self, self.settings.data.peekBluetooth else { return }
            self.peek(.init(icon: icon, tint: connected ? .blue : .secondary, title: name,
                            subtitle: connected ? "Connected" : "Disconnected"), seconds: self.settings.data.peekSeconds + 0.5)
        }
        if settings.data.peekBluetooth { bluetooth.start() }
        settings.$data.map(\.peekBluetooth).removeDuplicates().sink { [weak self] on in
            MainActor.assumeIsolated { if on { self?.bluetooth.start() } }
        }.store(in: &bag)

        // A new song: show its cover and name for a moment.
        player.$track
            .map { t -> String in t.map { "\($0.title)|\($0.artist)" } ?? "" }
            .removeDuplicates()
            .dropFirst()
            .debounce(for: .milliseconds(700), scheduler: RunLoop.main) // give the cover time to load
            .sink { [weak self] key in
                MainActor.assumeIsolated {
                    guard let self, !key.isEmpty, self.settings.data.peekSongChange,
                          let t = self.player.track, t.playing else { return }
                    self.peek(.init(icon: "music.note", tint: self.settings.accent(artwork: self.player.accent),
                                    title: t.title, subtitle: t.artist, image: self.player.artwork),
                              seconds: self.settings.data.peekSeconds + 1)
                }
            }.store(in: &bag)

        // AirDrop: a file landed in Downloads.
        airDrop.onReceive = { [weak self] url in
            guard let self, self.settings.data.peekAirDrop else { return }
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            icon.size = NSSize(width: 64, height: 64)
            self.peek(.init(icon: "square.and.arrow.down.fill", tint: .blue, title: "AirDrop",
                            subtitle: url.lastPathComponent, image: icon), seconds: self.settings.data.peekSeconds + 1.5)
        }
        if settings.data.peekAirDrop { airDrop.start() }
        settings.$data.map(\.peekAirDrop).removeDuplicates().dropFirst().sink { [weak self] on in
            MainActor.assumeIsolated { on ? self?.airDrop.start() : self?.airDrop.stop() }
        }.store(in: &bag)

        // Low battery warning.
        battery.$level.removeDuplicates().sink { [weak self] level in
            MainActor.assumeIsolated {
                guard let self else { return }
                let s = self.settings.data
                if self.battery.isPluggedIn || level > Int(s.lowBatteryLevel) { self.lastBatteryAlert = 101; return }
                guard s.lowBatteryAlert else { return }
                let steps = [Int(s.lowBatteryLevel), 10, 5]
                guard let step = steps.first(where: { level <= $0 && $0 < self.lastBatteryAlert }) else { return }
                self.lastBatteryAlert = step
                self.peek(.init(icon: "battery.25percent", tint: level <= 10 ? .red : .orange,
                                title: "Battery low: \(level)%", subtitle: "Plug in soon"), seconds: 4)
            }
        }.store(in: &bag)

        // Lyrics follow the song.
        model.lyrics = lyrics
        lyrics.enabled = settings.data.showLyrics
        lyrics.defaultOffset = settings.data.lyricsOffset
        lyrics.autoTiming = settings.data.autoLyricTiming
        player.includeBrowsers = settings.data.youTubeInBrowser
        player.includeSystem = settings.data.otherPlayers
        settings.$data.map(\.otherPlayers).removeDuplicates().dropFirst().sink { [weak self] on in
            MainActor.assumeIsolated { self?.player.includeSystem = on; self?.player.refresh() }
        }.store(in: &bag)
        settings.$data.map(\.youTubeInBrowser).removeDuplicates().dropFirst().sink { [weak self] on in
            MainActor.assumeIsolated { self?.player.includeBrowsers = on; self?.player.refresh() }
        }.store(in: &bag)
        settings.$data.map(\.autoLyricTiming).removeDuplicates().sink { [weak self] on in
            MainActor.assumeIsolated { self?.lyrics.autoTiming = on }
        }.store(in: &bag)
        settings.$data.map(\.lyricsOffset).removeDuplicates().sink { [weak self] v in
            MainActor.assumeIsolated { self?.lyrics.defaultOffset = v }
        }.store(in: &bag)
        settings.$data.map(\.showLyrics).removeDuplicates().sink { [weak self] on in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.lyrics.enabled = on
                self.lyrics.update(for: self.player.track)
            }
        }.store(in: &bag)
        player.$track.sink { [weak self] t in
            MainActor.assumeIsolated { self?.lyrics.update(for: t); BeatClock.shared.update(for: t) }
        }.store(in: &bag)
        lyrics.$lines.map(\.count).removeDuplicates().sink { [weak self] _ in
            MainActor.assumeIsolated { self?.model.objectWillChange.send() } // resize for the lyric row
        }.store(in: &bag)

    }

    private func peek(_ p: IslandModel.Peek, seconds: Double) {
        guard !model.expanded, !hiddenForFullScreen else { return }
        model.peek = p
        peekClear?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.model.peek = nil } }
        peekClear = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func clearPeek() {
        peekClear?.cancel()
        model.peek = nil
    }

    // MARK: Swipes

    private func handleScroll(_ e: NSEvent) {
        guard settings.data.swipeGestures, !hiddenForFullScreen, e.hasPreciseScrollingDeltas,
              e.momentumPhase.isEmpty else { return }
        if e.phase.contains(.began) { swipe = .zero; swipeDone = false }
        guard islandRect(margin: 10).contains(NSEvent.mouseLocation), !swipeDone else { return }
        // Measure in finger direction, whatever the scroll direction setting is.
        let flip: CGFloat = e.isDirectionInvertedFromDevice ? 1 : -1
        swipe.x += e.scrollingDeltaX * flip
        swipe.y += e.scrollingDeltaY * flip
        let horizontal = abs(swipe.x) > abs(swipe.y) * 1.5

        if model.expanded {
            if horizontal, abs(swipe.x) > 60 {
                // fingers right = next tab (like turning a page the way you swiped)
                let tabs = settings.enabledTabs
                guard tabs.count > 1, model.screenshot == nil else { return }
                let i = tabs.firstIndex(of: model.currentTab) ?? 0
                model.tab = tabs[(i + (swipe.x > 0 ? 1 : -1) + tabs.count) % tabs.count]
                swipeDone = true
            } else if !horizontal, swipe.y < -45, panel.ignoresMouseEvents || !isScrollableTab {
                setExpanded(false) // fingers up: tuck it away
                swipeDone = true
            }
        } else {
            if !horizontal, swipe.y > 30 {
                setExpanded(true) // fingers down: pull it open
                swipeDone = true
            } else if horizontal, abs(swipe.x) > 60, player.track != nil {
                swipe.x > 0 ? player.next() : player.previous()
                swipeDone = true
            }
        }
    }

    /// Tabs whose content scrolls up and down themselves.
    private var isScrollableTab: Bool { model.currentTab == .clipboard }

    // MARK: Screenshots

    private func screenshotTaken(_ url: URL) {
        let s = settings.data
        guard s.screenshotsEnabled, let image = Self.thumbnail(url, maxPixels: 640) else { return }
        if s.screenshotCopy { copyImage(at: url) }
        if s.screenshotShelf { shelf.add([url]) }

        model.screenshot = .init(url: url, image: image)
        screenshotClear?.cancel()
        if s.screenshotPreview && !hiddenForFullScreen {
            // Pop the island open with the preview, then tuck it away again.
            model.flash = nil
            holdOpenUntil = Date().addingTimeInterval(s.screenshotSeconds)
            if model.expanded { model.objectWillChange.send() } else { setExpanded(true) }
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, !self.islandRect(margin: 6).contains(NSEvent.mouseLocation) else { return }
                    self.setExpanded(false)
                    self.model.screenshot = nil
                }
            }
            screenshotClear = work
            DispatchQueue.main.asyncAfter(deadline: .now() + s.screenshotSeconds, execute: work)
        } else {
            // Just a thumbnail on the closed notch.
            showFlash(.screenshot, for: s.screenshotSeconds)
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated { if self?.model.flash == nil && self?.model.expanded == false { self?.model.screenshot = nil } }
            }
            screenshotClear = work
            DispatchQueue.main.asyncAfter(deadline: .now() + s.screenshotSeconds + 0.1, execute: work)
        }
    }

    /// Puts the screenshot file on the clipboard as an image (and as a file for Finder),
    /// without decoding the whole picture into memory.
    private func copyImage(at url: URL) {
        guard let data = try? Data(contentsOf: url) else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        let item = NSPasteboardItem()
        let type = NSPasteboard.PasteboardType(UTType(filenameExtension: url.pathExtension)?.identifier ?? "public.png")
        item.setData(data, forType: type)
        item.setString(url.absoluteString, forType: .fileURL)
        pb.writeObjects([item])
    }

    /// A small preview image, so a 5K screenshot doesn't sit in memory just to show a thumbnail.
    static func thumbnail(_ url: URL, maxPixels: Int) -> NSImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixels,
                kCGImageSourceCreateThumbnailWithTransform: true,
              ] as CFDictionary) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width / 2, height: cg.height / 2))
    }

    private func screenshotAction(_ action: ScreenshotAction) {
        guard let shot = model.screenshot else { return }
        switch action {
        case .copy:
            copyImage(at: shot.url)
            say("Copied, ready to paste")
        case .open:
            NSWorkspace.shared.open(shot.url)
            setExpanded(false)
        case .reveal:
            NSWorkspace.shared.activateFileViewerSelecting([shot.url])
            setExpanded(false)
        case .trash:
            NSWorkspace.shared.recycle([shot.url]) { _, _ in }
            if let item = shelf.items.first(where: { $0.url == shot.url }) { shelf.remove(item) }
            model.screenshot = nil
            say("Moved to Trash")
        case .dismiss:
            model.screenshot = nil
        }
    }

    // MARK: Dragging onto the notch

    /// When a file or link from another app is dragged up to the notch, open the island
    /// right away and show a big drop area below the camera.
    private func checkDrag() {
        // Dragging something out of the open island: leave it be while it's still inside. Once the
        // island has closed (you left with it), bringing it back opens the drop area like any other file.
        if !dragFromOutside && model.expanded { return }
        let pb = NSPasteboard(name: .drag)
        guard fileDragActive else { return } // a plain mouse drag, not drag-and-drop
        unpinForDrop()
        guard islandRect(margin: 30).contains(NSEvent.mouseLocation) else { return }
        let types = pb.types ?? []
        let kind: IslandModel.DragKind
        if types.contains(.fileURL) {
            kind = .files
        } else if types.contains(.URL) || types.contains(.string) {
            kind = .link
        } else {
            return
        }
        if model.dragKind != kind { model.dragKind = kind }
        if !model.expanded {
            holdOpenUntil = .distantPast
            setExpanded(true)
        }
    }

    // MARK: Spotify

    func openSpotify() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: NowPlayingMonitor.spotify) {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: config)
            setExpanded(false)
        } else if let web = URL(string: "https://open.spotify.com") {
            say("Spotify app not found, opening the web player")
            NSWorkspace.shared.open(web)
        }
    }

    // MARK: Ambient sound follows the timer

    /// A banner in Notification Center, so you notice even in a full-screen app or away from the notch.
    private func notify(ended: FocusTimer.Phase, next: FocusTimer.Phase, autoStarted: Bool) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            if ended == .focus {
                content.title = "Nice work, time for a break ☕"
                content.body = autoStarted ? "Your \(next.title.lowercased()) has started." : "Start your \(next.title.lowercased()) when you're ready."
            } else {
                content.title = "Break's over"
                content.body = autoStarted ? "Your next focus session has started." : "Start your next focus session when you're ready."
            }
            center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }

    private var focusShortcutOn = false

    private func focusChanged() {
        // Run your Shortcuts (e.g. Do Not Disturb on/off) as focusing starts and stops.
        let focusing = focus.isRunning && focus.phase == .focus
        if focusing != focusShortcutOn {
            focusShortcutOn = focusing
            ShortcutsRunner.run(focusing ? settings.data.shortcutOnFocusStart : settings.data.shortcutOnFocusEnd)
        }
        guard let sound = AmbientSound(rawValue: settings.data.ambientDuringFocus) else { return }
        if focus.isRunning && focus.phase == .focus {
            if ambient.current == nil {
                ambient.play(sound)
                ambient.startedByFocus = true
            }
        } else if ambient.startedByFocus {
            ambient.stop()
            ambient.startedByFocus = false
        }
    }

    // MARK: Adding things

    private var hintClear: DispatchWorkItem?

    /// Shows a short message inside the island for a couple of seconds.
    func say(_ text: String) {
        model.hint = text
        hintClear?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.model.hint = nil }
        }
        hintClear = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: work)
    }

    private func addLink(_ text: String) {
        Task { @MainActor in
            switch await settings.addSpotify(link: text) {
            case .added, .addedWithoutInfo:
                model.tab = .library
                say("Added \(settings.data.playlists.last?.name ?? "it") to your library")
            case .duplicate: say("Already in your library")
            case .notSpotify: say("Copy a Spotify link first (Share → Copy link)")
            }
        }
    }

    func addFromClipboard() {
        addLink(NSPasteboard.general.string(forType: .string) ?? "")
    }

    /// Files go on the shelf; Spotify links go in your library.
    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        model.dragKind = nil
        var handled = false
        for p in providers {
            if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                handled = true
                _ = p.loadObject(ofClass: URL.self) { [weak self] url, _ in
                    guard let url else { return }
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            guard let self else { return }
                            self.shelf.add([url])
                            if self.settings.data.showShelfTab { self.model.tab = .shelf }
                            self.say("Saved to your shelf")
                        }
                    }
                }
            } else if p.canLoadObject(ofClass: URL.self) {
                handled = true
                _ = p.loadObject(ofClass: URL.self) { [weak self] url, _ in
                    guard let url else { return }
                    DispatchQueue.main.async { MainActor.assumeIsolated { self?.addLink(url.absoluteString) } }
                }
            } else if p.canLoadObject(ofClass: String.self) {
                handled = true
                _ = p.loadObject(ofClass: String.self) { [weak self] text, _ in
                    guard let text else { return }
                    DispatchQueue.main.async { MainActor.assumeIsolated { self?.addLink(text) } }
                }
            }
        }
        return handled
    }
}
