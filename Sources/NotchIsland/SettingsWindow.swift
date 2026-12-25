import AppKit
import SwiftUI
import Charts

// MARK: - Window

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let settings: Settings
    private let recent: RecentApps
    private let player: NowPlayingMonitor
    private let battery: BatteryMonitor
    private let focus: FocusTimer
    private let islandModel: IslandModel
    private let shelf: Shelf
    private let ambient: AmbientPlayer
    private let clipboard: ClipboardHistory
    private let spotifyAccount: SpotifyAccount
    private let previewModel: IslandModel
    private let nav: SettingsNav
    private let draft = SpotifyDraft()
    var onVisibilityChange: ((Bool) -> Void)?

    init(settings: Settings, recent: RecentApps, player: NowPlayingMonitor,
         battery: BatteryMonitor, focus: FocusTimer, islandModel: IslandModel,
         shelf: Shelf, ambient: AmbientPlayer,
         clipboard: ClipboardHistory, spotifyAccount: SpotifyAccount) {
        self.shelf = shelf
        self.ambient = ambient
        self.clipboard = clipboard
        self.spotifyAccount = spotifyAccount
        self.settings = settings
        self.recent = recent
        self.player = player
        self.battery = battery
        self.focus = focus
        self.islandModel = islandModel
        previewModel = IslandModel(settings: settings, recent: recent, focus: focus)
        nav = SettingsNav(preview: previewModel)
    }

    func show() {
        previewModel.notchSize = islandModel.notchSize
        nav.configurePreview()
        if window == nil {
            let w = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 820, height: 640),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered, defer: false
            )
            w.title = "Macustomize"
            w.titlebarAppearsTransparent = true
            w.toolbarStyle = .unified
            w.minSize = NSSize(width: 760, height: 560)
            w.contentViewController = NSHostingController(rootView: SettingsView(
                settings: settings, recent: recent, player: player, battery: battery,
                focus: focus, preview: previewModel, nav: nav, draft: draft
            )
            .environmentObject(shelf).environmentObject(ambient)
            .environmentObject(clipboard).environmentObject(spotifyAccount))
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.setFrameAutosaveName("NotchIslandSettings")
            if !w.setFrameUsingName("NotchIslandSettings") { w.center() }
            window = w
        }
        onVisibilityChange?(true)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        onVisibilityChange?(false)
        // Free the settings views (and the live preview) while the window is closed.
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let w = self.window, !w.isVisible else { return }
                w.contentViewController = nil
                self.window = nil
            }
        }
    }
}

// MARK: - Navigation

@MainActor
final class SettingsNav: ObservableObject {
    enum Page: String, CaseIterable, Identifiable {
        case general, appearance, widgets, keyboard, focus, spotify, screenshots, shelf, clipboard, activities, tools, dock, about
        /// What the sidebar shows; the others are folded into these.
        static let sidebar: [Page] = [.general, .appearance, .widgets, .dock, .spotify, .focus, .tools]
        var id: String { rawValue }

        var title: String {
            switch self {
            case .general: return "General"
            case .appearance: return "Look"
            case .tools: return "Tools"
            case .dock: return "Dock"
            case .widgets: return "Island"
            case .focus: return "Focus"
            case .spotify: return "Music"
            case .shelf: return "Shelf"
            case .keyboard: return "Keyboard"
            case .screenshots: return "Screenshots"
            case .clipboard: return "Clipboard"
            case .activities: return "Live Activities"
            case .about: return "About"
            }
        }

        var icon: String {
            switch self {
            case .general: return "gearshape.fill"
            case .appearance: return "paintbrush.fill"
            case .widgets: return "square.grid.2x2.fill"
            case .focus: return "timer"
            case .spotify: return "music.note.list"
            case .shelf: return "tray.full.fill"
            case .keyboard: return "keyboard.fill"
            case .screenshots: return "camera.viewfinder"
            case .clipboard: return "list.clipboard.fill"
            case .tools: return "wrench.and.screwdriver.fill"
            case .dock: return "dock.rectangle"
            case .activities: return "waveform"
            case .about: return "info.circle.fill"
            }
        }

        var color: Color {
            switch self {
            case .general: return .gray
            case .appearance: return .blue
            case .widgets: return .indigo
            case .focus: return .orange
            case .spotify: return Color(red: 0.11, green: 0.73, blue: 0.33)
            case .shelf: return .brown
            case .keyboard: return .gray
            case .screenshots: return .purple
            case .clipboard: return .teal
            case .tools: return .indigo
            case .dock: return .cyan
            case .activities: return .pink
            case .about: return .secondary
            }
        }
    }

    enum ActivityPreview: String, CaseIterable {
        case open = "Open island", music = "Music", focus = "Focus timer", charging = "Charging"
        var activity: IslandModel.Activity {
            switch self {
            case .open: return .none
            case .music: return .music
            case .focus: return .focus
            case .charging: return .charging
            }
        }
    }

    /// Opens on the page you were on last time.
    @Published var page: Page? = UserDefaults.standard.string(forKey: "settingsPage").flatMap(Page.init) ?? .general {
        didSet {
            configurePreview()
            if let page { UserDefaults.standard.set(page.rawValue, forKey: "settingsPage") }
        }
    }
    @Published var search = ""
    @Published var activityPreview = ActivityPreview.open { didSet { configurePreview() } }
    @Published var confirmReset = false
    let recorder = HotkeyRecorder()

    private let preview: IslandModel

    init(preview: IslandModel) {
        self.preview = preview
        configurePreview()
    }

    /// Points the preview at whatever the current page is about.
    private var peekClear: DispatchWorkItem?

    /// Shows a peek on the preview island for a couple of seconds.
    func previewPeek(_ p: IslandModel.Peek) {
        preview.expanded = false
        preview.peek = p
        peekClear?.cancel()
        let w = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.preview.peek = nil
                self?.configurePreview()
            }
        }
        peekClear = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: w)
    }

    func configurePreview() {
        preview.forcedActivity = nil
        preview.expanded = true
        switch page ?? .general {
        case .focus: preview.tab = .focus
        case .spotify: preview.tab = .library
        case .shelf: preview.tab = .shelf
        case .clipboard, .tools: preview.tab = .clipboard
        case .activities, .widgets:
            if activityPreview == .open {
                preview.tab = .home
            } else {
                preview.expanded = false
                preview.forcedActivity = activityPreview.activity
            }
        default: preview.tab = .home
        }
    }
}

// MARK: - Search

/// One searchable setting: its label, the page it's on, and extra words people might type.
struct SettingEntry: Identifiable {
    let title: String
    let page: SettingsNav.Page
    let part: String
    let keywords: String
    var id: String { title + page.rawValue }

    func matches(_ q: String) -> Bool {
        let hay = "\(title) \(page.title) \(part) \(keywords)".lowercased()
        return q.lowercased().split(separator: " ").allSatisfy { hay.contains($0) }
    }

    static let all: [SettingEntry] = [
        .init(title: "Automatic timing", page: .spotify, part: "Lyrics", keywords: "lyrics delay sync learn auto"),
        .init(title: "Other apps (YouTube app, Netflix, podcasts…)", page: .spotify, part: "Players", keywords: "youtube app web app netflix podcasts now playing other"),
        .init(title: "Dock", page: .dock, part: "Dock", keywords: "dock taskbar hide recent apps gap space spacer autohide delay"),
        .init(title: "Time on the notch", page: .widgets, part: "On the closed notch", keywords: "clock time digital date hour closed notch"),
        .init(title: "Draw to open", page: .tools, part: "Draw to open", keywords: "draw drawing shape gesture letter doodle sketch trackpad open launch app option key"),
        .init(title: "Trackpad edges", page: .tools, part: "Trackpad edges", keywords: "brightness volume slider dimmer trackpad touchpad gesture buttons command key tools copy text ocr qr record color picker speakers awake dark lock shortcut app"),
        .init(title: "Corner stash", page: .widgets, part: "Corner stash", keywords: "stash corner pocket files drop keep top left"),
        .init(title: "YouTube in Chrome or Safari", page: .spotify, part: "Players", keywords: "youtube browser chrome safari video music player"),
        .init(title: "Background glow", page: .appearance, part: "Background", keywords: "background colour color orange amber tint glow"),
        .init(title: "Style", page: .appearance, part: "Background", keywords: "glass liquid transparent see-through black apple frosted blur"),
        .init(title: "Glass darkness", page: .appearance, part: "Background", keywords: "glass liquid transparent tint dark readable see-through"),
        .init(title: "Glass", page: .appearance, part: "Background", keywords: "frosted clear see-through transparent blur liquid"),
        .init(title: "Tint the glass", page: .appearance, part: "Background", keywords: "glass colour color tint"),
        .init(title: "Shiny edge", page: .appearance, part: "Background", keywords: "glass rim border edge shine highlight"),
        .init(title: "Blend into the notch", page: .appearance, part: "Background", keywords: "glass fade black notch gradient blend"),
        .init(title: "Fade length", page: .appearance, part: "Background", keywords: "glass fade black notch gradient"),
        .init(title: "Fade darkness", page: .appearance, part: "Background", keywords: "glass fade black notch gradient start dark opacity"),
        .init(title: "Glow color", page: .appearance, part: "Background", keywords: "background colour color orange"),
        .init(title: "Top row", page: .widgets, part: "", keywords: "rearrange reorder move remove icons colour color tabs"),
        .init(title: "Open Macustomize at login", page: .general, part: "", keywords: "startup launch boot"),
        .init(title: "Sync settings with iCloud", page: .general, part: "", keywords: "icloud sync sign in account apple id backup save settings other mac"),
        .init(title: "Open the island by", page: .general, part: "", keywords: ""),
        .init(title: "Trackpad haptic when it opens", page: .general, part: "", keywords: ""),
        .init(title: "Grow a little when the pointer reaches it", page: .general, part: "", keywords: ""),
        .init(title: "Trackpad swipes", page: .general, part: "", keywords: "gestures"),
        .init(title: "Start on", page: .general, part: "", keywords: ""),
        .init(title: "Show the island on", page: .general, part: "", keywords: ""),
        .init(title: "Hide while an app is full screen", page: .general, part: "", keywords: ""),
        .init(title: "Animations", page: .appearance, part: "", keywords: "motion smooth gentle off battery fps"),
        .init(title: "Hover delay", page: .general, part: "", keywords: "speed"),
        .init(title: "Don't open while dragging", page: .general, part: "", keywords: "drag window move hover automatically accident"),
        .init(title: "Theme", page: .appearance, part: "", keywords: "cozy classic dark"),
        .init(title: "Size and shape", page: .appearance, part: "", keywords: ""),
        .init(title: "Drop shadow", page: .appearance, part: "", keywords: ""),
        .init(title: "Accent color", page: .appearance, part: "", keywords: "colour"),
        .init(title: "Width when open", page: .appearance, part: "", keywords: "size wide narrow"),
        .init(title: "Corner roundness", page: .appearance, part: "", keywords: ""),
        .init(title: "Spotify Library", page: .widgets, part: "", keywords: ""),
        .init(title: "Focus timer", page: .widgets, part: "", keywords: ""),
        .init(title: "Shelf", page: .widgets, part: "", keywords: ""),
        .init(title: "Clipboard history", page: .widgets, part: "", keywords: ""),
        .init(title: "Macustomize's CPU and memory, next to the battery", page: .widgets, part: "", keywords: ""),
        .init(title: "Top row", page: .widgets, part: "", keywords: ""),
        .init(title: "Date", page: .widgets, part: "", keywords: ""),
        .init(title: "Battery", page: .widgets, part: "", keywords: ""),
        .init(title: "Now playing (Music and Spotify)", page: .widgets, part: "", keywords: ""),
        .init(title: "Song progress bar (click it to jump)", page: .widgets, part: "", keywords: ""),
        .init(title: "Big clock when nothing is playing", page: .widgets, part: "", keywords: ""),
        .init(title: "Recent apps", page: .widgets, part: "", keywords: ""),
        .init(title: "Show recent apps", page: .widgets, part: "", keywords: ""),
        .init(title: "Show names", page: .widgets, part: "", keywords: ""),
        .init(title: "Leave out the app I'm using", page: .widgets, part: "", keywords: ""),
        .init(title: "When a session ends", page: .focus, part: "", keywords: ""),
        .init(title: "Start breaks automatically", page: .focus, part: "", keywords: ""),
        .init(title: "Start the next focus session automatically", page: .focus, part: "", keywords: ""),
        .init(title: "Open the island for a few seconds", page: .focus, part: "", keywords: ""),
        .init(title: "Pause music during breaks", page: .focus, part: "", keywords: ""),
        .init(title: "Play a sound", page: .focus, part: "", keywords: ""),
        .init(title: "Sound", page: .focus, part: "", keywords: ""),
        .init(title: "Play during focus", page: .focus, part: "", keywords: ""),
        .init(title: "This week", page: .focus, part: "", keywords: ""),
        .init(title: "Streak", page: .focus, part: "", keywords: ""),
        .init(title: "Focused today", page: .focus, part: "", keywords: ""),
        .init(title: "Send a notification", page: .focus, part: "", keywords: ""),
        .init(title: "When focus starts, run", page: .focus, part: "", keywords: ""),
        .init(title: "When focus stops, run", page: .focus, part: "", keywords: ""),
        .init(title: "Shortcuts app", page: .focus, part: "", keywords: ""),
        .init(title: "Colors", page: .focus, part: "", keywords: ""),
        .init(title: "Focus", page: .focus, part: "", keywords: ""),
        .init(title: "Break", page: .focus, part: "", keywords: ""),
        .init(title: "Timer", page: .focus, part: "", keywords: ""),
        .init(title: "Short break", page: .focus, part: "", keywords: ""),
        .init(title: "Long break", page: .focus, part: "", keywords: ""),
        .init(title: "Volume", page: .focus, part: "", keywords: "loud sound"),
        .init(title: "Show them in the island", page: .spotify, part: "", keywords: ""),
        .init(title: "Show cozy picks in the island", page: .spotify, part: "", keywords: ""),
        .init(title: "Playback", page: .spotify, part: "", keywords: ""),
        .init(title: "Shuffle when I start a playlist", page: .spotify, part: "", keywords: ""),
        .init(title: "In the island (\\(settings.data.playlists.count))", page: .spotify, part: "", keywords: ""),
        .init(title: "Show synced lyrics under the song", page: .spotify, part: "Lyrics", keywords: "karaoke words"),
        .init(title: "Lyrics timing", page: .spotify, part: "Lyrics", keywords: "delay offset early late sync"),
        .init(title: "Keyboard shortcut", page: .general, part: "Keyboard", keywords: "hotkey"),
        .init(title: "Open or close the island", page: .general, part: "Keyboard", keywords: ""),
        .init(title: "While it's open from the keyboard", page: .general, part: "Keyboard", keywords: ""),
        .init(title: "Switch tabs", page: .general, part: "Keyboard", keywords: ""),
        .init(title: "Play / pause", page: .general, part: "Keyboard", keywords: ""),
        .init(title: "Do something when I take a screenshot", page: .tools, part: "Screenshots", keywords: ""),
        .init(title: "Copy it to the clipboard", page: .tools, part: "Screenshots", keywords: ""),
        .init(title: "Open the island with a preview", page: .tools, part: "Screenshots", keywords: ""),
        .init(title: "Keep it on the Shelf", page: .tools, part: "Screenshots", keywords: ""),
        .init(title: "Screenshots are saved to", page: .tools, part: "Screenshots", keywords: ""),
        .init(title: "Screenshot options", page: .tools, part: "Screenshots", keywords: ""),
        .init(title: "Open Screenshot app", page: .tools, part: "Screenshots", keywords: ""),
        .init(title: "Show it for", page: .tools, part: "Screenshots", keywords: ""),
        .init(title: "Keep clipboard history", page: .tools, part: "Clipboard", keywords: ""),
        .init(title: "Keep history after quitting", page: .tools, part: "Clipboard", keywords: ""),
        .init(title: "Show the Shelf tab", page: .tools, part: "Shelf", keywords: ""),
        .init(title: "Files on the shelf", page: .tools, part: "Shelf", keywords: ""),
        .init(title: "Empty the shelf", page: .tools, part: "Shelf", keywords: ""),
        .init(title: "Show on the closed notch", page: .widgets, part: "On the closed notch", keywords: ""),
        .init(title: "Music: album art and sound bars", page: .widgets, part: "On the closed notch", keywords: ""),
        .init(title: "Focus timer: progress ring and time left", page: .widgets, part: "On the closed notch", keywords: ""),
        .init(title: "Charging: bolt and battery level", page: .widgets, part: "On the closed notch", keywords: ""),
        .init(title: "Compact (covers less of the menu bar)", page: .widgets, part: "On the closed notch", keywords: ""),
        .init(title: "New song: cover, name and artist", page: .widgets, part: "On the closed notch", keywords: ""),
        .init(title: "AirPods and Bluetooth: connected or disconnected", page: .widgets, part: "On the closed notch", keywords: ""),
        .init(title: "Low battery warning", page: .widgets, part: "On the closed notch", keywords: "power"),
        .init(title: "AirPods", page: .widgets, part: "On the closed notch", keywords: ""),
        .init(title: "Show charging for", page: .widgets, part: "On the closed notch", keywords: ""),
        .init(title: "Warn at", page: .widgets, part: "On the closed notch", keywords: ""),
        .init(title: "Show peeks for", page: .widgets, part: "On the closed notch", keywords: ""),
        .init(title: "Reset to Defaults…", page: .about, part: "", keywords: ""),
        .init(title: "Quit Macustomize", page: .about, part: "", keywords: "")
    ]
}

// MARK: - Root

struct SettingsView: View {
    @ObservedObject var settings: Settings
    @ObservedObject var recent: RecentApps
    let player: NowPlayingMonitor
    let battery: BatteryMonitor
    let focus: FocusTimer
    let preview: IslandModel
    @ObservedObject var nav: SettingsNav
    @ObservedObject var draft: SpotifyDraft

    var body: some View {
        NavigationSplitView {
            List(selection: $nav.page) {
                if nav.search.trimmingCharacters(in: .whitespaces).isEmpty {
                    Section {
                        ForEach(SettingsNav.Page.sidebar) { row($0) }
                    }
                    Section {
                        row(.about)
                    }
                } else {
                    let hits = SettingEntry.all.filter { $0.matches(nav.search) }
                    if hits.isEmpty {
                        Text("No settings match").foregroundStyle(.secondary)
                    }
                    ForEach(hits) { e in
                        Button {
                            nav.page = e.page
                            nav.search = ""
                        } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(e.title).lineLimit(2)
                                Text(e.part.isEmpty ? e.page.title : "\(e.page.title) › \(e.part)")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(settings.data.theme == .neon ? .hidden : .automatic)
            .background {
                if settings.data.theme == .neon {
                    LinearGradient(colors: [Color(red: 0.07, green: 0.06, blue: 0.16), Color(red: 0.03, green: 0.07, blue: 0.13)],
                                   startPoint: .top, endPoint: .bottom).ignoresSafeArea()
                }
            }
            .searchable(text: $nav.search, placement: .sidebar, prompt: "Search settings")
            .navigationSplitViewColumnWidth(min: 190, ideal: 200, max: 240)
        } detail: {
            let page = nav.page ?? .general
            VStack(spacing: 0) {
                if page != .about {
                    PreviewStage(model: preview, player: player, battery: battery,
                                 settings: settings, recent: recent, focus: focus)
                        .frame(height: 200)
                        .padding(.horizontal, 20)
                        .padding(.top, 12)
                }
                detail(page)
            }
            .navigationTitle(page.title)
        }
        .frame(minWidth: 760, minHeight: 560)
        .modifier(NeonBackdrop(on: settings.data.theme == .neon))
        .confirmationDialog("Reset all settings?", isPresented: $nav.confirmReset) {
            Button("Reset", role: .destructive) { settings.reset() }
        } message: {
            Text("Every option goes back to its default. Your saved Spotify playlists are kept.")
        }
    }

    private func row(_ p: SettingsNav.Page) -> some View {
        Label {
            Text(p.title)
        } icon: {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(settings.data.theme == .neon ? AnyShapeStyle(LinearGradient(colors: Color.aura(from: p.color), startPoint: .topLeading, endPoint: .bottomTrailing)) : AnyShapeStyle(p.color.gradient))
                .frame(width: 22, height: 22)
                .shadow(color: settings.data.theme == .neon ? Color.aura(from: p.color)[1].opacity(0.6) : .clear, radius: 4)
                .overlay(Image(systemName: p.icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white))
        }
        .tag(p)
    }

    @ViewBuilder
    private func detail(_ page: SettingsNav.Page) -> some View {
        if page == .about {
            AboutPage(nav: nav)
        } else {
            Form { pageContent(page) }
                .formStyle(.grouped)
                .scrollContentBackground(settings.data.theme == .neon ? .hidden : .automatic)
                .id(page) // start each page at the top
        }
    }

    /// A heading that separates the parts of a combined page.
    private func part(_ title: String, _ icon: String) -> some View {
        Section {} header: {
            Label(title, systemImage: icon)
                .font(.title3.weight(.semibold))
                .foregroundStyle(settings.data.theme == .neon
                                 ? AnyShapeStyle(LinearGradient(colors: Color.neonTrio, startPoint: .leading, endPoint: .trailing))
                                 : AnyShapeStyle(.primary))
                .padding(.top, 8)
        }
    }

    @ViewBuilder
    private func pageContent(_ page: SettingsNav.Page) -> some View {
        switch page {
        case .general:
            GeneralPage(settings: settings)
            part("Keyboard", "keyboard")
            KeyboardPage(settings: settings, recorder: nav.recorder)
        case .widgets:
            WidgetsPage(settings: settings, recent: recent)
            part("On the closed notch", "waveform")
            ActivitiesPage(settings: settings, nav: nav)
            part("Corner stash", "tray.full.fill")
            StashPage(settings: settings)
        case .spotify:
            MusicExtras(settings: settings, player: player)
            SpotifyPage(settings: settings, player: player, draft: draft)
        case .dock: DockPage()
        case .tools:
            part("Trackpad edges", "rectangle.and.hand.point.up.left.fill")
            EdgesPage(settings: settings)
            part("Draw to open", "scribble.variable")
            DoodlesPage(settings: settings)
            part("Screenshots", "camera.viewfinder")
            ScreenshotsPage(settings: settings)
            part("Shelf", "tray.full")
            ShelfPage(settings: settings)
            part("Clipboard", "list.clipboard")
            ClipboardPage(settings: settings)
        default:
            legacyPage(page)
        }
    }

    @ViewBuilder
    private func legacyPage(_ page: SettingsNav.Page) -> some View {
        switch page {
        case .general: GeneralPage(settings: settings)
        case .appearance: AppearancePage(settings: settings)
        case .widgets: WidgetsPage(settings: settings, recent: recent)
        case .focus: FocusPage(settings: settings, focus: focus)
        case .dock: DockPage()
        case .shelf: ShelfPage(settings: settings)
        case .keyboard: KeyboardPage(settings: settings, recorder: nav.recorder)
        case .screenshots: ScreenshotsPage(settings: settings)
        case .clipboard: ClipboardPage(settings: settings)
        case .spotify: SpotifyPage(settings: settings, player: player, draft: draft)
        case .activities: ActivitiesPage(settings: settings, nav: nav)
        case .tools, .about: EmptyView()
        }
    }
}

// MARK: - Live preview

/// A scaled-down island over a pretend desktop, updating as settings change.
struct PreviewStage: View {
    static let stats = ProcessStats()
    static let lyrics = LyricsStore()
    @ObservedObject var model: IslandModel
    let player: NowPlayingMonitor
    let battery: BatteryMonitor
    @ObservedObject var settings: Settings
    let recent: RecentApps
    let focus: FocusTimer
    @EnvironmentObject var shelf: Shelf
    @EnvironmentObject var ambient: AmbientPlayer
    @EnvironmentObject var clipboard: ClipboardHistory
    @EnvironmentObject var account: SpotifyAccount

    var body: some View {
        GeometryReader { geo in
            let scale = min(0.8, (geo.size.width - 40) / 640)
            ZStack(alignment: .top) {
                LinearGradient(
                    colors: settings.data.theme == .neon
                        ? [Color(red: 0.05, green: 0.12, blue: 0.3), Color(red: 0.16, green: 0.1, blue: 0.42), Color(red: 0.42, green: 0.16, blue: 0.5)]
                        : [Color(red: 0.16, green: 0.18, blue: 0.42),
                           Color(red: 0.45, green: 0.22, blue: 0.55),
                           Color(red: 0.95, green: 0.55, blue: 0.4)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
                Rectangle()
                    .fill(.black.opacity(0.22))
                    .frame(height: model.notchSize.height * scale)
                IslandView(
                    model: model, player: player, battery: battery,
                    settings: settings, recent: recent, focus: focus,
                    actions: IslandActions(open: {}, openApp: { _ in }, openSettings: {}, playPlaylist: { _ in },
                                           addFromClipboard: {}, drop: { _ in false }, showTab: { _ in },
                                           openSpotify: {}, say: { _ in })
                )
                .environmentObject(shelf)
                .environmentObject(ambient)
                .environmentObject(clipboard)
                .environmentObject(account)
                .environmentObject(PreviewStage.stats)
                .environmentObject(PreviewStage.lyrics)
                .frame(width: 760, height: 320)
                .scaleEffect(scale, anchor: .top)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
                .allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(settings.data.theme == .neon
                                  ? AnyShapeStyle(LinearGradient(colors: Color.neonTrio, startPoint: .topLeading, endPoint: .bottomTrailing).opacity(0.7))
                                  : AnyShapeStyle(.white.opacity(0.08)))
            )
            .shadow(color: settings.data.theme == .neon ? Color.neonTrio[1].opacity(0.45) : .clear, radius: 16)
            .overlay(alignment: .bottomTrailing) {
                Text("Preview")
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(8)
            }
        }
    }
}

// MARK: - Building blocks

private struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let format: (Double) -> String

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 10) {
                Slider(value: $value, in: range, step: step)
                    .frame(minWidth: 160)
                Text(format(value))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 58, alignment: .trailing)
            }
        }
    }
}

private struct Hint: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.callout).foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Top row editor

/// Rearrange the island's top row: drag or use the arrows to reorder, ⇄ to move an item to the
/// other side of the notch, − to remove it and + to bring it back.
private struct TopRowEditor: View {
    @ObservedObject var settings: Settings

    var body: some View {
        Group {
            side(left: true)
            side(left: false)
            let hidden = TopItem.allCases.filter { !settings.isShown($0) }
            if !hidden.isEmpty {
                Section("Removed") {
                    ForEach(hidden) { item in
                        HStack(spacing: 10) {
                            itemLabel(item).foregroundStyle(.secondary)
                            Spacer()
                            Button { settings.setShown(item, true) } label: {
                                Label("Add back", systemImage: "plus.circle.fill")
                            }
                            .buttonStyle(.borderless)
                            .help("Show it in the top row again")
                        }
                    }
                }
            }
            Section {
                Toggle("Show the date when there's only one tab", isOn: $settings.data.showDate)
            }
        }
    }

    private func side(left: Bool) -> some View {
        let items = settings.topOrder(left: left).filter(settings.isShown)
        return Section {
            if items.isEmpty {
                Text("Nothing here").foregroundStyle(.tertiary)
            }
            ForEach(items) { item in row(item, items: items, left: left) }
                .onMove { from, to in
                    // map positions in the shown list back to the full list
                    let full = settings.topOrder(left: left)
                    let fromFull = IndexSet(from.compactMap { full.firstIndex(of: items[$0]) })
                    let toFull = to < items.count ? (full.firstIndex(of: items[to]) ?? full.count) : full.count
                    settings.moveTop(left: left, from: fromFull, to: toFull)
                }
        } header: {
            Text(left ? "Left of the notch" : "Right of the notch")
        } footer: {
            if !left {
                Hint("Drag rows or use the arrows to reorder. ⇄ moves an item to the other side of the notch, − removes it. Click the color well to recolor an item; ↺ undoes it. Home and Settings can't be removed. The battery still turns green when charging and red when low.")
            }
        }
    }

    private func row(_ item: TopItem, items: [TopItem], left: Bool) -> some View {
        let k = items.firstIndex(of: item) ?? 0
        return HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary).font(.system(size: 11))
            itemLabel(item)
            Spacer()
            ColorPicker("Color", selection: settings.topColorBinding(item), supportsOpacity: false)
                .labelsHidden()
                .help("Pick a color for \(item.title)")
                .accessibilityLabel("Color for \(item.title)")
            if settings.topColor(item) != nil {
                Button { settings.resetTopColor(item) } label: { Image(systemName: "arrow.counterclockwise") }
                    .buttonStyle(.borderless)
                    .help("Back to the usual color")
                    .accessibilityLabel("Reset color for \(item.title)")
            }
            Group {
                Button { settings.moveTop(item, by: -1) } label: { Image(systemName: left ? "arrow.left" : "arrow.left") }
                    .disabled(k == 0)
                    .help("Move left")
                    .accessibilityLabel("Move \(item.title) left")
                Button { settings.moveTop(item, by: 1) } label: { Image(systemName: "arrow.right") }
                    .disabled(k == items.count - 1)
                    .help("Move right")
                    .accessibilityLabel("Move \(item.title) right")
                Button { settings.switchSide(item) } label: { Image(systemName: "arrow.left.arrow.right") }
                    .help(left ? "Move to the right of the notch" : "Move to the left of the notch")
                    .accessibilityLabel("Move \(item.title) to the \(left ? "right" : "left") of the notch")
                if item.removable {
                    Button { settings.setShown(item, false) } label: {
                        Image(systemName: "minus.circle.fill").foregroundStyle(.red)
                    }
                    .help("Remove from the top row")
                    .accessibilityLabel("Remove \(item.title)")
                } else {
                    Image(systemName: "lock.fill").foregroundStyle(.tertiary)
                        .frame(width: 16)
                        .help("Always shown")
                }
            }
            .buttonStyle(.borderless)
        }
    }

    private func itemLabel(_ item: TopItem) -> some View {
        Label {
            Text(item.title)
        } icon: {
            Image(systemName: item.icon)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 18)
        }
    }
}

// MARK: - Pages

/// Sign-in is your Apple ID: settings go through iCloud Drive to every Mac you use.
private struct CloudSection: View {
    @ObservedObject var cloud: CloudSync

    var body: some View {
        Section {
            Toggle("Sync settings with iCloud", isOn: $cloud.enabled)
            if cloud.enabled {
                if let problem = cloud.problem {
                    Label(problem, systemImage: "exclamationmark.icloud").foregroundStyle(.orange)
                } else if let date = cloud.lastSync {
                    HStack {
                        Label {
                            Text("Synced \(date, format: .relative(presentation: .named))\(cloud.lastFrom.map { " from \($0)" } ?? "")")
                        } icon: {
                            Image(systemName: "checkmark.icloud")
                        }
                        .foregroundStyle(.secondary)
                        Spacer()
                        Button("Sync now") { cloud.syncNow() }
                    }
                }
            }
            Hint("Uses the Apple ID this Mac is signed in to, no extra account. Your settings are kept in iCloud Drive › Macustomize, and any Mac signed in to the same Apple ID with Macustomize gets them too. Your shelf, stash and clipboard stay on each Mac.")
        } header: {
            Text("iCloud")
        }
    }
}

private struct GeneralPage: View {
    @ObservedObject var settings: Settings

    var body: some View {
        Group {
            Section {
                Toggle("Open Macustomize at login", isOn: Binding(
                    get: { settings.launchAtLogin },
                    set: { settings.setLaunchAtLogin($0) }
                ))
                if let note = settings.loginNote { Hint(note) }
            }
            if let cloud = settings.cloud { CloudSection(cloud: cloud) }
            Section {
                Picker("Open the island by", selection: $settings.data.openMode) {
                    Text("Hovering").tag(SettingsData.OpenMode.hover)
                    Text("Clicking").tag(SettingsData.OpenMode.click)
                }
                .pickerStyle(.segmented)
                if settings.data.openMode == .hover {
                    SliderRow(title: "Hover delay", value: $settings.data.hoverDelay,
                              range: 0.05...0.8, step: 0.05) { "\(Int($0 * 1000)) ms" }
                }
                if settings.data.openMode == .hover {
                    Toggle("Don't open while dragging", isOn: $settings.data.stayClosedWhileDragging)
                    Hint("Moving a window or selecting something near the top won't pop the island open. Dragging files to the notch still opens it so you can drop them on the shelf.")
                }
                Toggle("Trackpad haptic when it opens", isOn: $settings.data.haptics)
                Toggle("Grow a little when the pointer reaches it", isOn: $settings.data.hoverGrow)
                Toggle("Trackpad swipes", isOn: $settings.data.swipeGestures)
                if settings.data.swipeGestures {
                    Hint("On the notch: swipe down to open, up to close, left or right to switch tabs (or skip songs while it's closed).")
                }
                Picker("Start on", selection: $settings.data.openTo) {
                    Text("Focus if a timer is going, else Home").tag(SettingsData.OpenTo.smart)
                    Text("Home").tag(SettingsData.OpenTo.home)
                    Text("Last tab used").tag(SettingsData.OpenTo.last)
                }
            } header: {
                Text("Opening")
            } footer: {
                Hint(settings.data.openMode == .hover
                     ? "A longer delay stops it opening when you just pass by on the way to the menu bar. It closes when the pointer leaves or you click elsewhere."
                     : "Click the notch to open. It closes when the pointer leaves or you click elsewhere.")
            }
            Section {
                Picker("Show the island on", selection: $settings.data.screenChoice) {
                    Text("Built-in display (notch)").tag(DisplayChoice.builtIn)
                    Text("Main display (menu bar)").tag(DisplayChoice.main)
                }
                Toggle("Hide while an app is full screen", isOn: $settings.data.hideInFullScreen)
            } header: {
                Text("Where it shows")
            } footer: {
                Hint("With the lid closed, \"Built-in\" falls back to the main display. When hidden for full screen, the keyboard shortcut still opens it.")
            }
        }
    }
}

private struct AppearancePage: View {
    @ObservedObject var settings: Settings

    var body: some View {
        Group {
            Section {
                Picker("Theme", selection: $settings.data.theme) {
                    Text("Neon").tag(ThemeName.neon)
                    Text("Cozy").tag(ThemeName.cozy)
                    Text("Classic").tag(ThemeName.classic)
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Mood")
            } footer: {
                Hint("Neon lights up the island's edge, its controls and these settings; the light follows the song when Background glow is set to Album art. Cozy uses warm cream text, a soft amber glow and rounded type. Classic is crisp white.")
            }
            Section {
                Picker("Style", selection: $settings.data.islandStyle) {
                    Text("Black").tag(SettingsData.IslandStyle.black)
                    Text("Glass").tag(SettingsData.IslandStyle.glass)
                }
                .pickerStyle(.segmented)
                if settings.data.islandStyle == .glass {
                    Picker("Glass", selection: $settings.data.glassClear) {
                        Text("Frosted").tag(false)
                        Text("Clear").tag(true)
                    }
                    .pickerStyle(.segmented)
                    SliderRow(title: "Glass darkness", value: $settings.data.glassDarkness, range: 0...0.9, step: 0.05) {
                        $0 == 0 ? "None" : "\(Int(($0 * 100).rounded()))%"
                    }
                    Toggle("Tint the glass", isOn: $settings.data.glassTintOn)
                    if settings.data.glassTintOn {
                        ColorPicker("Tint color", selection: settings.colorBinding(\.glassTint), supportsOpacity: false)
                        SliderRow(title: "Tint strength", value: $settings.data.glassTintStrength, range: 0.05...0.7, step: 0.05) {
                            "\(Int(($0 * 100).rounded()))%"
                        }
                    }
                    Toggle("Shiny edge", isOn: $settings.data.glassShine)
                    Toggle("Blend into the notch", isOn: $settings.data.glassNotchFade)
                    if settings.data.glassNotchFade {
                        SliderRow(title: "Fade darkness", value: $settings.data.glassFadeDarkness, range: 0.1...1, step: 0.05) {
                            "\(Int(($0 * 100).rounded()))%"
                        }
                        SliderRow(title: "Fade length", value: $settings.data.glassFadeLength, range: 10...140, step: 5) {
                            "\(Int($0)) pt"
                        }
                    }
                }
                Picker("Background glow", selection: $settings.data.glowMode) {
                    Text("Theme").tag(SettingsData.GlowMode.theme)
                    Text("Album art").tag(SettingsData.GlowMode.artwork)
                    Text("My color").tag(SettingsData.GlowMode.custom)
                    Text("None").tag(SettingsData.GlowMode.off)
                }
                .pickerStyle(.segmented)
                if settings.data.glowMode == .custom {
                    ColorPicker("Glow color", selection: settings.colorBinding(\.glowColor), supportsOpacity: false)
                }
                if settings.data.glowMode != .off {
                    SliderRow(title: "Strength", value: $settings.data.glowStrength, range: 0.05...0.6, step: 0.05) {
                        "\(Int(($0 * 100).rounded()))%"
                    }
                    Toggle("Tint the whole background, not just the bottom", isOn: $settings.data.glowTint)
                }
            } header: {
                Text("Background")
            } footer: {
                Hint(settings.data.islandStyle == .glass
                     ? "Glass is Apple's see-through Liquid Glass when the island is open; closed, it stays black so it blends into the notch. More darkness keeps text readable over bright wallpapers. The glow is the soft light rising from the bottom."
                     : "Black blends into the notch. The glow is the soft light rising from the bottom: Theme is the cozy amber (none with Classic), Album art follows the song's cover.")
            }
            Section {
                Picker("Animations", selection: $settings.data.animationLevel) {
                    Text("Smooth").tag(AnimationLevel.full)
                    Text("Gentle").tag(AnimationLevel.gentle)
                    Text("Off").tag(AnimationLevel.off)
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Motion")
            } footer: {
                Hint("Smooth: the sound bars and the break-time breathing circle move fully. Gentle: calmer, and they stop in Low Power Mode. Off: they stay still. Opening and closing the island always animate.")
            }
            Section("Size and shape") {
                SliderRow(title: "Width when open", value: $settings.data.expandedWidth,
                          range: 500...700, step: 10) { "\(Int($0)) pt" }
                SliderRow(title: "Corner roundness", value: $settings.data.cornerRadius,
                          range: 10...44, step: 1) { "\(Int($0))" }
                Toggle("Drop shadow", isOn: $settings.data.shadow)
                Hint("The tabs and icons sit beside the camera, so the island is never narrower than about 500 pt.")
            }
            Section {
                Picker("Accent color", selection: $settings.data.accentMode) {
                    Text("Album art").tag(SettingsData.AccentMode.artwork)
                    Text("Custom").tag(SettingsData.AccentMode.custom)
                    Text("White").tag(SettingsData.AccentMode.white)
                }
                .pickerStyle(.segmented)
                if settings.data.accentMode == .custom {
                    ColorPicker("Custom color", selection: settings.colorBinding(\.customAccent), supportsOpacity: false)
                }
            } header: {
                Text("Color")
            } footer: {
                Hint("Used for the sound bars, shuffle and repeat, and the glow behind album art.")
            }
        }
    }
}

private struct WidgetsPage: View {
    @ObservedObject var settings: Settings
    @ObservedObject var recent: RecentApps

    var body: some View {
        Group {
            TopRowEditor(settings: settings)
            Section("Home") {
                Toggle("Now playing (Music and Spotify)", isOn: $settings.data.showNowPlaying)
                Toggle("Song progress bar (click it to jump)", isOn: $settings.data.showProgress)
                Toggle("Big clock when nothing is playing", isOn: $settings.data.showClockWhenIdle)
            }
            Section("Recent apps") {
                Toggle("Show recent apps", isOn: $settings.data.showRecentApps)
                if settings.data.showRecentApps {
                    Stepper("How many: \(settings.data.recentAppCount)",
                            value: $settings.data.recentAppCount, in: 3...9)
                    Toggle("Show names", isOn: $settings.data.showAppNames)
                    Toggle("Leave out the app I'm using", isOn: $settings.data.hideFrontmostApp)
                    LabeledContent("History") {
                        Button("Clear") { recent.clear() }
                    }
                }
            }
        }
    }
}

private struct FocusPage: View {
    @ObservedObject var settings: Settings
    @ObservedObject var focus: FocusTimer
    @EnvironmentObject var ambient: AmbientPlayer

    var body: some View {
        Group {
            Section {
                SliderRow(title: "Focus", value: $settings.data.focusMinutes, range: 5...90, step: 5) { "\(Int($0)) min" }
                SliderRow(title: "Short break", value: $settings.data.shortBreakMinutes, range: 1...30, step: 1) { "\(Int($0)) min" }
                SliderRow(title: "Long break", value: $settings.data.longBreakMinutes, range: 5...60, step: 5) { "\(Int($0)) min" }
                Stepper("Long break after \(settings.data.sessionsBeforeLongBreak) sessions",
                        value: $settings.data.sessionsBeforeLongBreak, in: 2...8)
                Stepper("Daily goal: \(settings.data.dailyGoal) sessions",
                        value: $settings.data.dailyGoal, in: 1...16)
            } header: {
                Text("Sessions")
            } footer: {
                Hint("Today: \(focus.completedToday) of \(settings.data.dailyGoal) sessions done.")
            }
            Section("When a session ends") {
                Toggle("Start breaks automatically", isOn: $settings.data.autoStartBreaks)
                Toggle("Start the next focus session automatically", isOn: $settings.data.autoStartFocus)
                Toggle("Open the island for a few seconds", isOn: $settings.data.openOnPhaseEnd)
                Toggle("Pause music during breaks", isOn: $settings.data.pauseMusicOnBreak)
                Toggle("Play a sound", isOn: $settings.data.playSound)
                if settings.data.playSound {
                    LabeledContent("Sound") {
                        HStack {
                            Picker("", selection: $settings.data.sound) {
                                ForEach(Settings.sounds, id: \.self) { Text($0).tag($0) }
                            }
                            .labelsHidden()
                            .frame(width: 140)
                            Button {
                                NSSound(named: NSSound.Name(settings.data.sound))?.play()
                            } label: {
                                Image(systemName: "speaker.wave.2.fill")
                            }
                            .help("Play sound")
                        }
                    }
                }
            }
            Section {
                Picker("Play during focus", selection: $settings.data.ambientDuringFocus) {
                    Text("Nothing").tag("none")
                    ForEach(AmbientSound.allCases, id: \.self) { Label($0.title, systemImage: $0.icon).tag($0.rawValue) }
                }
                SliderRow(title: "Volume", value: $settings.data.ambientVolume, range: 0...1, step: 0.05) { "\(Int($0 * 100))%" }
                LabeledContent("Try one") {
                    HStack {
                        ForEach(AmbientSound.allCases, id: \.self) { sound in
                            Button { ambient.toggle(sound) } label: {
                                Image(systemName: ambient.current == sound ? "stop.fill" : sound.icon)
                            }
                            .help(sound.title)
                        }
                    }
                }
            } header: {
                Text("Ambient sounds")
            } footer: {
                Hint("Soft background sound that starts with your focus session and stops on breaks. You can also tap the sounds in the island.")
            }
            Section("This week") {
                let days = focus.lastDays(7)
                Chart(days, id: \.label) { d in
                    BarMark(x: .value("Day", d.label), y: .value("Minutes", d.minutes))
                        .foregroundStyle(settings.focusColor.gradient)
                        .cornerRadius(4)
                }
                .chartYAxisLabel("minutes")
                .frame(height: 120)
                LabeledContent("Streak", value: focus.streak == 1 ? "1 day" : "\(focus.streak) days")
                LabeledContent("Focused today", value: "\(focus.minutesToday) min")
            }
            Section {
                Toggle("Send a notification", isOn: $settings.data.notifyOnPhaseEnd)
                LabeledContent("When focus starts, run") {
                    TextField("", text: $settings.data.shortcutOnFocusStart, prompt: Text("Shortcut name"))
                        .frame(width: 200)
                }
                LabeledContent("When focus stops, run") {
                    TextField("", text: $settings.data.shortcutOnFocusEnd, prompt: Text("Shortcut name"))
                        .frame(width: 200)
                }
                LabeledContent("Shortcuts app") {
                    Button("Open Shortcuts") {
                        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Shortcuts.app"))
                    }
                }
            } header: {
                Text("Notifications and Do Not Disturb")
            } footer: {
                Hint("macOS doesn't let apps switch Focus modes directly, but Shortcuts can. In Shortcuts, make one called \"Focus On\" with the action Set Focus → Do Not Disturb → On, and one called \"Focus Off\" that turns it off. Type those names here.")
            }
            Section("Colors") {
                ColorPicker("Focus", selection: settings.colorBinding(\.focusColor), supportsOpacity: false)
                ColorPicker("Break", selection: settings.colorBinding(\.breakColor), supportsOpacity: false)
            }
            Section {
                LabeledContent("Timer") {
                    HStack {
                        Button(focus.isRunning ? "Pause" : "Start") { focus.toggle() }
                        Button("Start over") { focus.resetAll() }
                    }
                }
            }
        }
    }
}

// MARK: Spotify

@MainActor
final class SpotifyDraft: ObservableObject {
    @Published var link = ""
    @Published var busy = false
    @Published var message: String?

    func add(to settings: Settings) {
        busy = true
        message = nil
        let text = link
        Task { @MainActor in
            let result = await settings.addSpotify(link: text)
            busy = false
            switch result {
            case .added: link = ""
            case .addedWithoutInfo:
                link = ""
                message = "Added, but couldn't fetch its name and cover (are you offline?)."
            case .duplicate: message = "That one is already in your library."
            case .notSpotify: message = "That doesn't look like a Spotify link. In Spotify, click ··· → Share → Copy link."
            }
        }
    }
}

private struct SpotifyPage: View {
    @ObservedObject var settings: Settings
    let player: NowPlayingMonitor
    @ObservedObject var draft: SpotifyDraft
    @EnvironmentObject var account: SpotifyAccount

    private func move(_ i: Int, by d: Int) {
        let j = i + d
        guard settings.data.playlists.indices.contains(j) else { return }
        settings.data.playlists.swapAt(i, j)
    }

    var body: some View {
        Group {
            Section {
                if account.connected {
                    LabeledContent("Signed in as", value: account.userName ?? "…")
                    LabeledContent("From your account", value: "\(account.playlists.count) playlists and albums")
                    Toggle("Show them in the island", isOn: $settings.data.showAccountPlaylists)
                    HStack {
                        Button("Refresh") { account.reload() }
                        Button("Disconnect", role: .destructive) { account.disconnect() }
                        if account.busy { ProgressView().controlSize(.small) }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("1. Go to developer.spotify.com/dashboard and click Create app (any name).")
                        HStack(spacing: 6) {
                            Text("2. As the Redirect URI, add")
                            Text(SpotifyAccount.redirect).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(SpotifyAccount.redirect, forType: .string)
                            } label: { Image(systemName: "doc.on.doc") }
                            .buttonStyle(.borderless)
                            .help("Copy")
                        }
                        Text("3. Tick \"Web API\", save, then copy the app's Client ID here.")
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    HStack {
                        TextField("", text: $settings.data.spotifyClientID, prompt: Text("Client ID"))
                            .textFieldStyle(.roundedBorder)
                        Button("Open dashboard") {
                            NSWorkspace.shared.open(URL(string: "https://developer.spotify.com/dashboard")!)
                        }
                        Button(account.busy ? "Waiting…" : "Sign in") { account.connect(clientID: settings.data.spotifyClientID) }
                            .buttonStyle(.borderedProminent)
                            .disabled(settings.data.spotifyClientID.isEmpty)
                    }
                }
                if let m = account.message {
                    Label(m, systemImage: "info.circle").font(.callout).foregroundStyle(.secondary)
                }
            } header: {
                Text("Your Spotify account")
            } footer: {
                Hint("Optional. Signing in lets the Library tab show your own playlists, Liked Songs and saved albums. You sign in on Spotify's site; this app never sees your password. Spotify sets the rules for these developer apps and sometimes changes them, so if it refuses, its message shows above.")
            }

            Section {
                HStack {
                    TextField("", text: $draft.link, prompt: Text("https://open.spotify.com/playlist/…"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { draft.add(to: settings) }
                    Button {
                        if let s = NSPasteboard.general.string(forType: .string) { draft.link = s }
                    } label: {
                        Image(systemName: "doc.on.clipboard")
                    }
                    .help("Paste")
                    Button(draft.busy ? "Adding…" : "Add") { draft.add(to: settings) }
                        .buttonStyle(.borderedProminent)
                        .disabled(draft.busy || draft.link.isEmpty)
                }
                if let m = draft.message {
                    Label(m, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.secondary)
                }
            } header: {
                Text("Add a playlist, album or artist")
            } footer: {
                Hint("Three easy ways: paste a link here, click the + tile in the island's Library tab after copying a link, or drag a playlist from Spotify straight onto the notch.")
            }

            Section("In the island (\(settings.data.playlists.count))") {
                if settings.data.playlists.isEmpty {
                    Text("Nothing added yet.").foregroundStyle(.secondary)
                }
                ForEach(Array(settings.data.playlists.enumerated()), id: \.element.id) { i, list in
                    HStack(spacing: 12) {
                        Cover(url: list.imageURL, size: 36)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(list.name).lineLimit(1)
                            Text(list.kind).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        HStack(spacing: 14) {
                            Button { player.playSpotify(uri: list.uri, shuffle: settings.data.shuffleOnPlay) } label: {
                                Image(systemName: "play.fill")
                            }
                            .help("Play now")
                            Button { move(i, by: -1) } label: { Image(systemName: "arrow.up") }
                                .disabled(i == 0)
                                .help("Move earlier")
                            Button { move(i, by: 1) } label: { Image(systemName: "arrow.down") }
                                .disabled(i == settings.data.playlists.count - 1)
                                .help("Move later")
                            Button { settings.data.playlists.removeAll { $0.id == list.id } } label: {
                                Image(systemName: "trash").foregroundStyle(.red)
                            }
                            .help("Remove")
                        }
                        .buttonStyle(.borderless)
                    }
                    .padding(.vertical, 2)
                }
            }

            Section {
                Toggle("Show cozy picks in the island", isOn: $settings.data.showCozyPicks)
                ForEach(Settings.cozyPicks) { pick in
                    HStack(spacing: 12) {
                        Cover(url: pick.imageURL, size: 30)
                        Text(pick.name)
                        Spacer()
                        if settings.isSaved(pick.uri) {
                            Label("Added", systemImage: "checkmark").foregroundStyle(.secondary).labelStyle(.titleAndIcon)
                        } else {
                            Button("Add") { settings.save(pick) }
                        }
                    }
                }
            } header: {
                Text("Cozy picks")
            } footer: {
                Hint("Spotify playlists for studying and winding down. Click one in the island to play it.")
            }
            Section("Playback") {
                Toggle("Shuffle when I start a playlist", isOn: $settings.data.shuffleOnPlay)
            }
        }
    }
}

// MARK: Music extras

private struct MusicExtras: View {
    @ObservedObject var settings: Settings
    @ObservedObject var player: NowPlayingMonitor

    var body: some View {
        Section {
            Toggle("Other apps (YouTube app, Netflix, podcasts…)", isOn: $settings.data.otherPlayers)
            Toggle("YouTube in Chrome or Safari", isOn: $settings.data.youTubeInBrowser)
            if settings.data.youTubeInBrowser {
                if let b = player.blockedBrowser {
                    Label("\(b) isn't letting Macustomize read the YouTube tab yet.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                Hint("Shows YouTube and YouTube Music playing in your browser, with lyrics and controls. One-time setup: in Chrome, choose View → Developer → Allow JavaScript from Apple Events. In Safari, turn on Settings → Advanced → Show features for web developers, then Develop → Allow JavaScript from Apple Events. macOS also asks once to let Macustomize control the browser.")
            }
        } header: {
            Text("Players")
        }
        Section {
            Toggle("Show synced lyrics under the song", isOn: $settings.data.showLyrics)
            if settings.data.showLyrics {
                Toggle("Automatic timing", isOn: $settings.data.autoLyricTiming)
                Hint("Learns from your − / + fixes: once you've fixed a couple of songs, others start with the fix you usually make. Songs you've fixed keep their own timing. It also picks lyrics that time every word, when there are some.")
            }
            if settings.data.showLyrics {
                SliderRow(title: "Lyrics timing", value: $settings.data.lyricsOffset, range: -3...3, step: 0.1) {
                    $0 == 0 ? "On time" : String(format: "%.1f s %@", abs($0), $0 < 0 ? "earlier" : "later")
                }
            }
        } header: {
            Text("While music plays")
        } footer: {
            Hint("The beat bars listen to Spotify and Music only (macOS asks once for \"System Audio Recording\"); nothing is recorded, and it stops when the music stops. Lyrics come from LRCLIB, a free lyrics database: only the song's name and artist are sent to look them up. Its timings are made by volunteers, so if one song is off, hover the lyric line and click ‹ or › to fix it; that song remembers it.")
        }
    }
}

// MARK: Keyboard

@MainActor
final class HotkeyRecorder: ObservableObject {
    @Published private(set) var recording = false
    private var monitor: Any?

    func start(_ settings: Settings) {
        stop()
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            MainActor.assumeIsolated {
                if e.keyCode == 53 { self?.stop(); return nil } // Esc cancels
                let mods = HotKey.carbonMods(e.modifierFlags)
                if mods == 0 || mods == 512 { NSSound.beep(); return nil } // needs ⌘, ⌥ or ⌃
                settings.data.hotkeyCode = Int(e.keyCode)
                settings.data.hotkeyMods = mods
                settings.data.hotkeyLabel = HotKey.label(for: e)
                self?.stop()
                return nil
            }
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
    }
}

private struct KeyboardPage: View {
    @ObservedObject var settings: Settings
    @ObservedObject var recorder: HotkeyRecorder

    var body: some View {
        Group {
            Section {
                Toggle("Keyboard shortcut", isOn: $settings.data.hotkeyEnabled)
                if settings.data.hotkeyEnabled {
                    LabeledContent("Open or close the island") {
                        Button {
                            if recorder.recording { recorder.stop() } else { recorder.start(settings) }
                        } label: {
                            Text(recorder.recording ? "Press keys…" : settings.data.hotkeyLabel)
                                .font(.system(.body, design: .rounded).weight(.medium))
                                .frame(minWidth: 90)
                        }
                        .help("Click, then press the new shortcut. Esc cancels.")
                    }
                }
            } footer: {
                Hint("Use ⌘, ⌥ or ⌃ with a key. Click the shortcut, press the new one, done.")
            }
            Section("While it's open from the keyboard") {
                LabeledContent("Close", value: "Esc, or the shortcut again")
                LabeledContent("Switch tabs", value: "← →  or  1–5")
                LabeledContent("Play / pause", value: "Space (starts the timer on the Focus tab)")
            }
        }
        .onDisappear { recorder.stop() }
    }
}

// MARK: Screenshots

private struct ScreenshotsPage: View {
    @ObservedObject var settings: Settings

    private func chooseRecordings() {
        let p = NSOpenPanel()
        p.directoryURL = EdgeToolRunner.folder(for: settings.data.recordingFolder)
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.prompt = "Choose"
        if p.runModal() == .OK, let u = p.url { settings.data.recordingFolder = u.path }
    }

    private var folder: String {
        let raw = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location") ?? "~/Desktop"
        return (raw as NSString).abbreviatingWithTildeInPath
    }

    var body: some View {
        Group {
            Section {
                Toggle("Do something when I take a screenshot", isOn: $settings.data.screenshotsEnabled)
                if settings.data.screenshotsEnabled {
                    Toggle("Copy it to the clipboard", isOn: $settings.data.screenshotCopy)
                    Toggle("Open the island with a preview", isOn: $settings.data.screenshotPreview)
                    Toggle("Keep it on the Shelf", isOn: $settings.data.screenshotShelf)
                    SliderRow(title: "Show it for", value: $settings.data.screenshotSeconds, range: 2...15, step: 1) {
                        "\(Int($0)) s"
                    }
                }
            } footer: {
                Hint("The preview has Copy, Open, Finder and Delete buttons, and you can drag the picture straight into any app. With the preview off, a small thumbnail shows on the closed notch instead.")
            }
            Section {
                LabeledContent("Screenshots are saved to", value: folder)
                LabeledContent("Screen recordings are saved to") {
                    HStack {
                        Text((EdgeToolRunner.folder(for: settings.data.recordingFolder).path as NSString).abbreviatingWithTildeInPath)
                        Button("Change…") { chooseRecordings() }
                    }
                }
                LabeledContent("Screenshot options") {
                    Button("Open Screenshot app") {
                        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Screenshot.app"))
                    }
                }
            } header: {
                Text("Good to know")
            } footer: {
                Hint("macOS waits about 5 seconds before saving while its own floating thumbnail is showing. For instant results, press ⇧⌘5, click Options and untick \"Show Floating Thumbnail\". The first time, macOS may ask to let Macustomize read that folder.")
            }
        }
    }
}

// MARK: Clipboard

private struct ClipboardPage: View {
    @ObservedObject var settings: Settings
    @EnvironmentObject var clipboard: ClipboardHistory

    var body: some View {
        Group {
            Section {
                Toggle("Keep clipboard history", isOn: $settings.data.showClipboardTab)
                if settings.data.showClipboardTab {
                    Stepper("Remember the last \(settings.data.clipboardLimit) items",
                            value: $settings.data.clipboardLimit, in: 5...100, step: 5)
                    Toggle("Keep history after quitting", isOn: $settings.data.clipboardRemember)
                    LabeledContent("Items now", value: "\(clipboard.items.count)")
                    LabeledContent("History") {
                        Button("Clear") { clipboard.clear() }.disabled(clipboard.items.isEmpty)
                    }
                }
            } footer: {
                Hint("Only text is kept. Anything a password manager marks as secret is skipped. With \"Keep history after quitting\" off, it lives only in memory.")
            }
        }
    }
}

private struct ShelfPage: View {
    @ObservedObject var settings: Settings
    @EnvironmentObject var shelf: Shelf

    var body: some View {
        Group {
            Section {
                Toggle("Show the Shelf tab", isOn: $settings.data.showShelfTab)
                LabeledContent("Files on the shelf", value: "\(shelf.items.count)")
                LabeledContent("Empty the shelf") {
                    Button("Clear") { shelf.clear() }.disabled(shelf.items.isEmpty)
                }
            } footer: {
                Hint("Drag any file onto the notch to park it on the shelf, then drag it out wherever you need it. The files themselves never move; clearing the shelf just forgets them.")
            }
        }
    }
}

/// The Dock's settings, read again after each change.
@MainActor
private final class DockState: ObservableObject {
    @Published var hidesRecents = false
    @Published var autoHides = false
    @Published var instant = false
    @Published var gaps = 0
    init() { read() }
    func read() {
        hidesRecents = DockTuner.hidesRecents
        autoHides = DockTuner.autoHides
        instant = DockTuner.instant
        gaps = DockTuner.gaps
    }
    func change(_ work: () -> Void) { work(); read() }
}

private struct DockPage: View {
    @StateObject private var dock = DockState()

    var body: some View {
        Section {
            Toggle("Hide recent apps", isOn: Binding(get: { dock.hidesRecents }, set: { on in dock.change { DockTuner.hidesRecents = on } }))
            LabeledContent("Gaps between apps") {
                HStack {
                    Text("\(dock.gaps)").foregroundStyle(.secondary)
                    Button("Add a gap") { dock.change { DockTuner.addGap() } }
                    Button("Remove all") { dock.change { DockTuner.removeGaps() } }.disabled(dock.gaps == 0)
                }
            }
            Toggle("Hide the Dock when it's not in use", isOn: Binding(get: { dock.autoHides }, set: { on in dock.change { DockTuner.autoHides = on } }))
            Toggle("Show and hide it instantly", isOn: Binding(get: { dock.instant }, set: { on in dock.change { DockTuner.instant = on } }))
        } header: {
            Text("Tune-up")
        } footer: {
            Hint("These are the Dock's own settings, so they stay even without Macustomize. Each change restarts the Dock, which takes about a second. A new gap appears at the end: drag it where you want it, or drag it off to remove it.")
        }
        .onAppear { dock.read() }
    }
}

private struct DoodlesPage: View {
    @ObservedObject var settings: Settings
    @ObservedObject private var lesson = DoodleLesson.shared

    var body: some View {
        Section {
            Picker("Hold", selection: $settings.data.doodleKey) {
                ForEach(EdgeKey.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            ForEach(settings.data.doodles) { row($0) }
            HStack {
                Text(settings.data.doodles.isEmpty ? "No drawings yet" : "").foregroundStyle(.secondary)
                Spacer()
                Button { add() } label: { Label("Add a drawing", systemImage: "plus") }
            }
            Hint("Pick an app, then hold the key and draw a shape for it on the trackpad, such as an S. After that, hold the key and draw it anywhere to open the app. You can lift your finger between lines; it's done when you let go of the key. Letters and simple shapes that don't look alike work best.")
            if settings.data.trackpadEdges && settings.data.doodleKey == settings.data.edgeKey {
                Hint("This is also the Trackpad edges key, so start your drawing away from the edges.")
            }
        }
        .onDisappear { lesson.learning = nil; lesson.problem = nil }
    }

    private func row(_ d: Doodle) -> some View {
        let learning = lesson.learning == d.id
        return HStack(spacing: 12) {
            Image(nsImage: d.icon).resizable().interpolation(.high).frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(d.name)
                if learning {
                    Text(lesson.problem ?? "Hold \(settings.data.doodleKey.title) and draw on the trackpad now")
                        .font(.callout).foregroundStyle(lesson.problem == nil ? AnyShapeStyle(.tint) : AnyShapeStyle(.orange))
                } else if d.strokes.isEmpty {
                    Text("Nothing drawn yet").font(.callout).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if !d.strokes.isEmpty && !learning {
                DoodleInk(strokes: d.strokes, fit: true, width: 2.5)
                    .frame(width: 58, height: 44)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(white: 0.07)))
                    .accessibilityLabel("Your drawing")
            }
            Button(learning ? "Cancel" : d.strokes.isEmpty ? "Draw it" : "Redraw") {
                lesson.problem = nil
                lesson.learning = learning ? nil : d.id
            }
            Button {
                if learning { lesson.learning = nil }
                settings.data.doodles.removeAll { $0.id == d.id }
            } label: { Image(systemName: "minus.circle.fill").foregroundStyle(.red) }
                .buttonStyle(.borderless)
                .help("Remove this drawing")
                .accessibilityLabel("Remove the drawing for \(d.name)")
        }
    }

    private func add() {
        let p = NSOpenPanel()
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        p.allowedContentTypes = [.application]
        p.prompt = "Choose"
        guard p.runModal() == .OK, let u = p.url else { return }
        let d = Doodle(app: u.path)
        settings.data.doodles.append(d)
        lesson.problem = nil
        lesson.learning = d.id
    }
}

private struct EdgesPage: View {
    @ObservedObject var settings: Settings

    var body: some View {
        Section {
            Toggle("Trackpad edges", isOn: $settings.data.trackpadEdges)
            if settings.data.trackpadEdges {
                pad
                Picker("Hold", selection: $settings.data.edgeKey) {
                    ForEach(EdgeKey.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                ForEach(settings.data.edgeTools.indices, id: \.self) { i in row(i) }
                HStack {
                    Text("\(settings.data.edgeTools.count) of \(Self.most) tools").foregroundStyle(.secondary)
                    Spacer()
                    Button { addTool() } label: { Label("Add a tool", systemImage: "plus") }
                        .disabled(settings.data.edgeTools.count >= Self.most)
                }
            }
            Hint("Hold the key, then slide the trackpad's left edge for brightness or the right edge for volume, or tap the top edge for a tool. Let go of the key and it's a normal trackpad again. The first time you use a screenshot, recording or text tool, macOS asks you to allow Screen Recording.")
        }
    }

    @ViewBuilder private func row(_ i: Int) -> some View {
        LabeledContent("Tool \(i + 1)") {
            HStack(spacing: 10) {
                Picker("Tool \(i + 1)", selection: action(i)) {
                    ForEach(EdgeAction.allCases) { Label($0.title, systemImage: $0.icon).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                Button { move(i, by: -1) } label: { Image(systemName: "chevron.up") }
                    .disabled(i == 0)
                    .help("Move it left on the trackpad")
                Button { move(i, by: 1) } label: { Image(systemName: "chevron.down") }
                    .disabled(i >= settings.data.edgeTools.count - 1)
                    .help("Move it right on the trackpad")
                Button { remove(i) } label: { Image(systemName: "minus.circle.fill").foregroundStyle(.red) }
                    .help("Remove this tool")
                    .accessibilityLabel("Remove tool \(i + 1)")
            }
            .buttonStyle(.borderless)
        }
        switch tool(i).wrappedValue.action {
        case .app:
            LabeledContent("App for tool \(i + 1)") {
                Button(tool(i).wrappedValue.target.isEmpty ? "Choose…" : FileManager.default.displayName(atPath: tool(i).wrappedValue.target)) { chooseApp(i) }
            }
        case .shortcut:
            TextField("Shortcut for tool \(i + 1)", text: tool(i).target, prompt: Text("Its name in the Shortcuts app"))
        default: EmptyView()
        }
    }

    private func tool(_ i: Int) -> Binding<EdgeTool> {
        Binding(get: { settings.data.edgeTools.indices.contains(i) ? settings.data.edgeTools[i] : EdgeTool(action: .none) },
                set: { if settings.data.edgeTools.indices.contains(i) { settings.data.edgeTools[i] = $0 } })
    }

    /// Choosing another tool forgets the app or shortcut picked for the old one.
    private func action(_ i: Int) -> Binding<EdgeAction> {
        Binding(get: { tool(i).wrappedValue.action }, set: { tool(i).wrappedValue = EdgeTool(action: $0) })
    }

    /// The trackpad is wide enough for about this many to hit reliably.
    private static let most = 8

    private func addTool() {
        guard settings.data.edgeTools.count < Self.most else { return }
        let used = Set(settings.data.edgeTools.map(\.action))
        let next = EdgeAction.allCases.first { !used.contains($0) && $0 != .none } ?? .app
        settings.data.edgeTools.append(EdgeTool(action: next))
    }

    private func remove(_ i: Int) {
        if settings.data.edgeTools.indices.contains(i) { settings.data.edgeTools.remove(at: i) }
    }

    private func move(_ i: Int, by d: Int) {
        let j = i + d
        guard settings.data.edgeTools.indices.contains(i), settings.data.edgeTools.indices.contains(j) else { return }
        settings.data.edgeTools.swapAt(i, j)
    }

    private func chooseApp(_ i: Int) {
        let p = NSOpenPanel()
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        p.allowedContentTypes = [.application]
        p.prompt = "Choose"
        if p.runModal() == .OK, let u = p.url { tool(i).target.wrappedValue = u.path }
    }

    /// A little trackpad showing what's where.
    private var pad: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                ForEach(settings.data.edgeTools.indices, id: \.self) { i in
                    let t = settings.data.edgeTools[i]
                    zone(t.action.colors) {
                        if let icon = t.appIcon { Image(nsImage: icon).resizable().frame(width: 18, height: 18) }
                        else { Image(systemName: t.action.icon) }
                    }
                    .frame(height: 28)
                }
            }
            HStack(spacing: 6) {
                zone(EdgeHUD.brightness(0).colors) { Image(systemName: "sun.max.fill") }.frame(width: 26)
                Spacer()
                zone(EdgeHUD.volume(0).colors) { Image(systemName: "speaker.wave.2.fill") }.frame(width: 26)
            }
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.white)
        .padding(8)
        .frame(width: 290, height: 170)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(white: 0.07)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.14)))
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .accessibilityHidden(true)
    }

    private func zone<V: View>(_ colors: [Color], @ViewBuilder _ label: () -> V) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return label()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(shape.fill(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom).opacity(0.35)))
            .overlay(shape.strokeBorder(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom), lineWidth: 1))
    }
}

private struct StashPage: View {
    @ObservedObject var settings: Settings

    var body: some View {
        Section {
            Toggle("Corner stash", isOn: $settings.data.cornerStash)
            if settings.data.cornerStash {
                Button("Open the stash folder") {
                    try? FileManager.default.createDirectory(at: StashModel.folder, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(StashModel.folder)
                }
            }
            Hint("A pocket in the top-left corner. Rest the pointer in the very corner and a small Stash tab appears: click it to open. Dragging a file near the corner opens it straight away. Drop files in to keep copies (in Documents → Stash); click one to open it, drag it back out, or right-click for more.")
        }
    }
}

private struct ActivitiesPage: View {
    @ObservedObject var settings: Settings
    @ObservedObject var nav: SettingsNav

    var body: some View {
        Group {
            Section {
                Picker("Preview", selection: $nav.activityPreview) {
                    ForEach(SettingsNav.ActivityPreview.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
            } footer: {
                Hint("Live activities widen the closed notch to show what's going on, without opening it.")
            }
            Section("Show on the closed notch") {
                Toggle("Music: album art and sound bars", isOn: $settings.data.musicActivity)
                Toggle("Focus timer: progress ring and time left", isOn: $settings.data.focusActivity)
                Toggle("Charging: bolt and battery level", isOn: $settings.data.chargingActivity)
                Picker("Digital time and date", selection: $settings.data.notchClock) {
                    ForEach(NotchClock.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Toggle("Compact (covers less of the menu bar)", isOn: $settings.data.compactActivities)
                if settings.data.chargingActivity {
                    SliderRow(title: "Show charging for", value: $settings.data.chargingDuration,
                              range: 1...10, step: 1) { "\(Int($0)) s" }
                }
            }
            Section {
                Toggle("New song: cover, name and artist", isOn: $settings.data.peekSongChange)
                Toggle("AirPods and Bluetooth: connected or disconnected", isOn: $settings.data.peekBluetooth)
                Toggle("AirDrop: a file arrived", isOn: $settings.data.peekAirDrop)
                Toggle("Low battery warning", isOn: $settings.data.lowBatteryAlert)
                if settings.data.lowBatteryAlert {
                    SliderRow(title: "Warn at", value: $settings.data.lowBatteryLevel, range: 10...50, step: 5) {
                        "\(Int($0))% (then 10% and 5%)"
                    }
                }
                SliderRow(title: "Show peeks for", value: $settings.data.peekSeconds, range: 1...6, step: 0.5) {
                    String(format: "%.1f s", $0)
                }
                HStack {
                    Text("Try it").foregroundStyle(.secondary)
                    Spacer()
                    Button("Song") { nav.previewPeek(.init(icon: "music.note", tint: .orange, title: "Song name", subtitle: "Artist")) }
                    Button("AirDrop") { nav.previewPeek(.init(icon: "square.and.arrow.down.fill", tint: .blue, title: "AirDrop", subtitle: "Photo.jpeg")) }
                    Button("AirPods") { nav.previewPeek(.init(icon: "airpodspro", tint: .blue, title: "AirPods Pro", subtitle: "Connected")) }
                }
            } header: {
                Text("Quick peeks")
            } footer: {
                Hint("The closed island grows for a moment to show these, like on iPhone. The first AirPods alert may ask for Bluetooth permission.")
            }
        }
    }
}

private struct AboutPage: View {
    @ObservedObject var nav: SettingsNav

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(nsImage: AppIcon.of(Bundle.main.bundleURL))
                .resizable()
                .frame(width: 104, height: 104)
                .shadow(color: Color.neonTrio[1].opacity(0.7), radius: 22)
            Text("Macustomize").font(.title.bold())
            Text("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")")
                .foregroundStyle(.secondary)
            Text("Rain, waves and fireplace sounds are public-domain (CC0) recordings from OpenGameArt.org.")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button("Reset to Defaults…") { nav.confirmReset = true }
                Button("Quit Macustomize") { NSApp.terminate(nil) }
            }
            .padding(.top, 8)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}
