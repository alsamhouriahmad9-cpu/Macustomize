import SwiftUI
import UniformTypeIdentifiers

/// The notch silhouette: concave "ears" at the top, rounded corners at the bottom.
struct NotchShape: Shape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(topRadius, bottomRadius) }
        set { topRadius = newValue.first; bottomRadius = newValue.second }
    }

    func path(in r: CGRect) -> Path {
        let tr = topRadius
        let br = max(0, min(bottomRadius, r.height - tr, (r.width - 2 * tr) / 2))
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX + tr, y: r.minY + tr), control: CGPoint(x: r.minX + tr, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + tr, y: r.maxY - br))
        p.addQuadCurve(to: CGPoint(x: r.minX + tr + br, y: r.maxY), control: CGPoint(x: r.minX + tr, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - tr - br, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX - tr, y: r.maxY - br), control: CGPoint(x: r.maxX - tr, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - tr, y: r.minY + tr))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.maxX - tr, y: r.minY))
        p.closeSubpath()
        return p
    }
}

struct IslandView: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var player: NowPlayingMonitor
    @ObservedObject var battery: BatteryMonitor
    @ObservedObject var settings: Settings
    @ObservedObject var recent: RecentApps
    @ObservedObject var focus: FocusTimer
    let actions: IslandActions

    var body: some View {
        let size = model.size(player: player)
        let open = model.isOpen
        let tr = open ? IslandModel.topRadius.expanded : IslandModel.topRadius.collapsed
        let br = open ? settings.data.cornerRadius : model.edge != nil ? 28 : 12
        let shadowOn = open && settings.data.shadow
        let theme = lit(Theme.named(settings.data.theme))
        let shape = NotchShape(topRadius: tr, bottomRadius: br)
        let glow: Color? = {
            switch settings.data.glowMode {
            case .theme: return theme.glow
            case .artwork: return theme.led ? theme.aura.dropFirst().first ?? player.accent : player.accent
            case .custom: return Settings.color(settings.data.glowColor)
            case .off: return nil
            }
        }()
        let strength = settings.data.glowStrength

        let glass = open && settings.data.islandStyle == .glass

        ZStack(alignment: .top) {
            shape
                .fill(Color.black.opacity(glass ? 0 : 1))
                .background {
                    if glass {
                        GlassBackground(shape: shape, data: settings.data, notch: model.notchSize)
                            .transition(.opacity)
                    }
                }
                .overlay {
                    // Soft light from below, in the color you picked (warm amber by default).
                    if open, let glow {
                        ZStack {
                            if settings.data.glowTint {
                                LinearGradient(colors: [glow.opacity(strength * 0.25), glow.opacity(strength * 0.6)],
                                               startPoint: .top, endPoint: .bottom)
                            }
                            RadialGradient(colors: [glow.opacity(strength), .clear], center: .bottom,
                                           startRadius: 0, endRadius: size.width * 0.6)
                        }
                        .clipShape(shape)
                    }
                }
                .overlay {
                    if model.dropTargeted && open && model.dragKind == nil {
                        shape.stroke(theme.glow ?? .white, lineWidth: 2)
                    }
                }
                .overlay {
                    if let edge = model.edge {
                        EdgeAura(shape: shape, colors: edge.colors(in: theme)).transition(.opacity)
                    } else if theme.neon, let colors = rim(theme, open: open) {
                        EdgeAura(shape: shape, colors: colors, fill: false, strength: open ? 0.9 : 0.6).transition(.opacity)
                    }
                }
                .frame(width: size.width, height: size.height)
                .shadow(color: .black.opacity(shadowOn ? 0.5 : 0), radius: 16, y: 6)
                .onTapGesture { if !open { actions.open() } }

            ZStack(alignment: .top) {
                if open {
                    ExpandedView(model: model, player: player, battery: battery,
                                 settings: settings, recent: recent, focus: focus, actions: actions)
                        .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .top)))
                } else {
                    CollapsedView(model: model, player: player, battery: battery,
                                  settings: settings, focus: focus)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .frame(width: size.width - 2 * tr, height: size.height, alignment: .top)
            .clipped()
        }
        .onDrop(of: [.fileURL, .url, .plainText], isTargeted: $model.dropTargeted) { actions.drop($0) }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(theme.text)
        .fontDesign(theme.rounded ? .rounded : .default)
        .environment(\.theme, theme)
        .environment(\.colorScheme, .dark)
        .animation(.spring(response: 0.42, dampingFraction: 0.74), value: open)
        .animation(.spring(response: 0.38, dampingFraction: 0.78), value: size)
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: model.peek)
        .animation(.easeInOut(duration: 0.8), value: player.palette) // one song's light melts into the next
    }
}

extension IslandView {
    /// Neon takes its light from the song, your glow color, or its own blue and violet.
    private func lit(_ theme: Theme) -> Theme {
        guard theme.neon else { return theme }
        var t = theme
        switch settings.data.glowMode {
        case .artwork:
            t.led = player.track != nil
            t.aura = t.led ? player.palette : Color.neonTrio
        case .custom:
            t.led = true
            t.aura = Color.aura(from: Settings.color(settings.data.glowColor))
        case .theme, .off: break
        }
        return t
    }

    /// The light around the island's edge, or none when the closed notch has nothing to show.
    private func rim(_ theme: Theme, open: Bool) -> [Color]? {
        if open { return settings.data.glowMode == .off ? nil : theme.aura }
        switch model.activity(player) {
        case .none: return model.showsClock(.none) ? theme.aura : nil
        case .peek where model.peek?.icon == "music.note": return theme.aura
        case .peek: return Color.aura(from: model.peek?.tint ?? .white)
        case .recording: return EdgeAction.record.colors
        case .charging: return Color.aura(from: .green)
        case .phase(let p): return Color.aura(from: p.isBreak ? settings.breakColor : settings.focusColor)
        case .focus: return Color.aura(from: focus.phase.isBreak ? settings.breakColor : settings.focusColor)
        case .music, .screenshot: return theme.aura
        }
    }
}

// MARK: - Collapsed (live activity around the notch)

struct CollapsedView: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var player: NowPlayingMonitor
    @ObservedObject var battery: BatteryMonitor
    @ObservedObject var settings: Settings
    @ObservedObject var focus: FocusTimer
    @Environment(\.theme) private var theme

    var body: some View {
        let activity = model.activity(player)
        let clock = model.showsClock(activity)
        let ear = (activity == .none ? 0 : model.earWidth) - 6
        let phaseColor = focus.phase.isBreak ? settings.breakColor : settings.focusColor

        if let edge = model.edge {
            EdgeHUDView(hud: edge, notch: model.notchSize)
        } else if activity == .peek, let peek = model.peek {
            PeekView(peek: peek, notch: model.notchSize)
                .id(peek.id.uuidString)
        } else {
        HStack(spacing: 0) {
            Group {
                switch activity {
                case .recording:
                    Circle().fill(.red).frame(width: 10, height: 10)
                        .shadow(color: .red.opacity(0.9), radius: 5)
                case .screenshot:
                    if let shot = model.screenshot {
                        Image(nsImage: shot.image)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: model.notchSize.height - 10, height: model.notchSize.height - 10)
                            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                case .charging:
                    ChargingBolt()
                case .phase(let p):
                    Image(systemName: p.isBreak ? "cup.and.saucer.fill" : "brain.head.profile")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(p.isBreak ? settings.breakColor : settings.focusColor)
                case .focus:
                    ProgressRing(progress: focus.progress, color: phaseColor, lineWidth: 2.5)
                        .frame(width: 15, height: 15)
                case .music:
                    Artwork(image: player.artwork, size: model.notchSize.height - 12, radius: 5)
                case .none, .peek:
                    EmptyView()
                }
            }
            .frame(width: max(0, ear), height: model.notchSize.height)
            if clock { DigitalClock().frame(width: IslandModel.clockWidth) }

            Spacer(minLength: 0)

            if clock { ClockDate().frame(width: IslandModel.clockWidth) }

            Group {
                switch activity {
                case .recording:
                    Text(model.recordingSince ?? Date(), style: .timer)
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                case .screenshot:
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.green)
                case .charging:
                    ChargingBattery(level: battery.level)
                case .phase(let p):
                    Text(p.isBreak ? "Break" : "Focus")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(p.isBreak ? settings.breakColor : settings.focusColor)
                case .focus:
                    Text(focus.timeText)
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(phaseColor)
                case .music:
                    MusicBars(playing: true, color: theme.neon && settings.data.accentMode == .artwork ? theme.aura.first ?? .white : settings.accent(artwork: player.accent), fps: settings.animationFPS)
                case .none, .peek:
                    EmptyView()
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .frame(width: max(0, ear), height: model.notchSize.height)
        }
        .frame(height: model.notchSize.height)
        .padding(.horizontal, activity == .none ? 6 : 3)
        }
    }
}

/// Plugging in: a bolt that pops in, then breathes.
/// Flags for one-off appear animations (SwiftUI's @State needs Xcode's macros, which aren't here).
final class AppearFlags: ObservableObject {
    @Published var shown = false
    @Published var glow = false
    @Published var fill: CGFloat = 0
}

struct ChargingBolt: View {
    @StateObject private var a = AppearFlags()

    var body: some View {
        Image(systemName: "bolt.fill")
            .font(.system(size: 14, weight: .bold))
            .foregroundStyle(.green)
            .shadow(color: .green.opacity(a.glow ? 0.9 : 0.2), radius: a.glow ? 6 : 2)
            .scaleEffect(a.shown ? 1 : 0.2)
            .opacity(a.shown ? 1 : 0)
            .onAppear {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.5)) { a.shown = true }
                withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true).delay(0.35)) { a.glow = true }
            }
    }
}

/// Plugging in: a little battery that fills up to the current level, the number inside.
struct ChargingBattery: View {
    let level: Int
    @StateObject private var a = AppearFlags()

    var body: some View {
        HStack(spacing: 1) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color.green.opacity(0.22))
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color.green)
                    .frame(width: 30 * a.fill)
                Text("\(level)")
                    .font(.system(size: 10, weight: .bold).monospacedDigit())
                    .foregroundStyle(.black.opacity(0.85))
                    .frame(width: 30)
            }
            .frame(width: 30, height: 15)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            RoundedRectangle(cornerRadius: 1).fill(Color.green.opacity(0.5)).frame(width: 2, height: 5)
        }
        .onAppear {
            withAnimation(.easeOut(duration: 1.0).delay(0.15)) { a.fill = CGFloat(max(8, level)) / 100 }
        }
        .accessibilityLabel("Charging, \(level) percent")
    }
}

/// The closed island grown for a moment: a song, device or battery card.
struct PeekView: View {
    let peek: IslandModel.Peek
    let notch: CGSize

    var body: some View {
        VStack(spacing: 0) {
            // The camera sits in the middle of this row; things go either side of it.
            HStack(spacing: 0) {
                Group {
                    if let img = peek.image {
                        Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
                            .frame(width: notch.height - 10, height: notch.height - 10)
                            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    } else {
                        Image(systemName: peek.icon)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(peek.tint)
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
                .frame(width: 40)
                Spacer(minLength: 0)
                Image(systemName: peek.icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(peek.tint)
                    .frame(width: 40)
            }
            .frame(height: notch.height)
            .padding(.horizontal, 8)

            VStack(spacing: 1) {
                Text(peek.title)
                    .font(.system(size: 12, weight: .semibold))
                if !peek.subtitle.isEmpty {
                    Text(peek.subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 18)
            .padding(.top, 2)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(peek.subtitle.isEmpty ? peek.title : "\(peek.title), \(peek.subtitle)")
    }
}


// MARK: - Expanded

struct ExpandedView: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var player: NowPlayingMonitor
    @ObservedObject var battery: BatteryMonitor
    @ObservedObject var settings: Settings
    @ObservedObject var recent: RecentApps
    @ObservedObject var focus: FocusTimer
    let actions: IslandActions
    @Environment(\.theme) private var theme

    var body: some View {
        let s = settings.data
        let tabs = settings.enabledTabs
        let tab = model.currentTab

        VStack(spacing: 0) {
            // The tabs and icons sit beside the camera, with a small gap so nothing hides behind it.
            let inner = model.size(player: player).width - 2 * IslandModel.topRadius.expanded - 20
            let gapWidth = model.notchSize.width + 2 * IslandModel.notchGap
            let side = max(0, (inner - gapWidth) / 2)
            HStack(spacing: 0) {
                topItems(settings.topRow(left: true), tabs: tabs, tab: tab, s: s)
                    .frame(width: side, alignment: .leading)
                Spacer(minLength: gapWidth)
                topItems(settings.topRow(left: false), tabs: tabs, tab: tab, s: s)
                    .frame(width: side, alignment: .trailing)
            }
            .frame(height: model.notchSize.height)
            .padding(.horizontal, 10)

            if let kind = model.dragKind {
                DropZone(kind: kind, targeted: model.dropTargeted)
                    .frame(height: IslandModel.shelfHeight)
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                    .transition(.opacity)
            } else if let shot = model.screenshot {
                ScreenshotCard(shot: shot, copied: settings.data.screenshotCopy, act: actions.screenshotAction)
                    .frame(height: IslandModel.screenshotHeight)
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.96, anchor: .top)),
                                            removal: .identity))
            } else {
            Group {
                switch tab {
                case .home:
                    HomeView(model: model, player: player, settings: settings, recent: recent,
                             showDate: tabs.count > 1 && s.showDate, actions: actions)
                case .library:
                    LibraryView(player: player, settings: settings, actions: actions)
                        .padding(.horizontal, 20)
                        .padding(.top, 12)
                case .focus:
                    FocusView(focus: focus, settings: settings)
                        .padding(.horizontal, 22)
                        .padding(.top, 12)
                case .shelf:
                    ShelfView(say: actions.say)
                        .frame(height: IslandModel.shelfHeight)
                        .padding(.horizontal, 20)
                        .padding(.top, 12)
                case .clipboard:
                    ClipboardView(say: actions.say)
                        .frame(height: IslandModel.clipboardHeight)
                        .padding(.horizontal, 18)
                        .padding(.top, 12)
                        .padding(.horizontal, 20)
                        .padding(.top, 12)
                }
            }
            .id(tab)
            // Switching tabs cross-fades; a screenshot or drop zone replaces it instantly (no ghosting).
            .transition(model.screenshot == nil && model.dragKind == nil ? .opacity : .identity)
            }

            Spacer(minLength: 0)
        }
        .overlay(alignment: .bottom) {
            if let hint = model.hint {
                Text(hint)
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(Capsule().fill(Color(white: 0.16)))
                    .overlay(Capsule().strokeBorder(theme.text.opacity(0.12)))
                    .padding(.bottom, 8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: tab)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: model.hint)
    }
}

/// The screenshot you just took: drag it anywhere, or copy, open, show or trash it.
struct ScreenshotCard: View {
    let shot: IslandModel.Screenshot
    let copied: Bool
    let act: (ScreenshotAction) -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 14) {
            Image(nsImage: shot.image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(maxWidth: 150, maxHeight: 92)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(theme.text.opacity(0.15)))
                .shadow(color: .black.opacity(0.4), radius: 6, y: 2)
                .onDrag { NSItemProvider(contentsOf: shot.url) ?? NSItemProvider() }
                .help("Drag it into any app")
                .accessibilityLabel("Screenshot preview")

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text(copied ? "Copied — paste with ⌘V" : "Screenshot saved")
                        .foregroundStyle(theme.text)
                }
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .fixedSize()

                HStack(spacing: 6) {
                    chip("Copy", "doc.on.doc") { act(.copy) }
                    chip("Open", "eye") { act(.open) }
                    chip("Finder", "folder") { act(.reveal) }
                    chip("Delete", "trash") { act(.trash) }
                }
                .fixedSize()

                Text("Or drag the picture into any app")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Button { act(.dismiss) } label: {
                Image(systemName: "xmark.circle.fill").font(.system(size: 14)).foregroundStyle(.tertiary)
            }
            .buttonStyle(TileStyle())
            .help("Hide")
            .accessibilityLabel("Hide screenshot")
        }
    }

    private func chip(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 10, weight: .semibold))
                Text(title).font(.system(size: 11, weight: .medium))
            }
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(Surface(shape: Capsule()))
            .contentShape(Capsule())
        }
        .buttonStyle(TileStyle())
        .accessibilityLabel(title)
    }
}

extension ExpandedView {
    @ViewBuilder
    /// One side of the top row, in the order chosen in Settings.
    func topItems(_ items: [TopItem], tabs: [IslandTab], tab: IslandTab, s: SettingsData) -> some View {
        let showTabs = tabs.count > 1
        let visible = items.filter { $0.tab == nil || showTabs }
        return HStack(spacing: 0) {
            if visible.isEmpty && !showTabs && items.contains(where: { $0.tab != nil }) && s.showDate {
                DateLabel()
            }
            ForEach(Array(visible.enumerated()), id: \.element) { k, item in
                Group {
                switch item {
                case .stats: StatsBadge(tint: settings.topColor(.stats))
                case .battery: BatteryBadge(battery: battery, tint: settings.topColor(.battery))
                case .settings:
                    Button(action: actions.openSettings) {
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(settings.topColor(.settings).map(AnyShapeStyle.init) ?? AnyShapeStyle(.secondary))
                            .frame(width: 15, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    .help("Macustomize Settings")
                default:
                    if let t = item.tab {
                        TabButton(tab: t, selected: t == tab, focusRunning: focus.isRunning,
                                  focusColor: settings.focusColor, tint: settings.topColor(item)) { model.tab = t }
                    }
                }
                }
                // the same gap between every icon; tab buttons sit a little closer together
                .padding(.leading, k == 0 ? 0 : TopItem.gap(visible[k - 1], item))
            }
        }
        .fixedSize()
    }
}

/// Shown below the camera while you drag something onto the island.
struct DropZone: View {
    let kind: IslandModel.DragKind
    let targeted: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        let accent = theme.glow ?? theme.text
        HStack(spacing: 12) {
            Image(systemName: kind == .files ? "tray.and.arrow.down.fill" : "music.note.list")
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(accent)
                .scaleEffect(targeted ? 1.15 : 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(kind == .files ? "Drop to keep it on your Shelf" : "Drop to add to your Spotify library")
                    .font(.system(size: 13, weight: .semibold))
                Text(kind == .files ? "Drag it back out whenever you need it" : "Playlists, albums and artists all work")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(accent.opacity(targeted ? 0.16 : 0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(accent.opacity(targeted ? 0.9 : 0.4), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
        )
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: targeted)
    }
}

struct DateLabel: View {
    var body: some View {
        Text(Date.now, format: .dateTime.weekday(.wide).day().month(.abbreviated))
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.secondary)
    }
}

// MARK: - Home tab

struct HomeView: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var player: NowPlayingMonitor
    @ObservedObject var settings: Settings
    @ObservedObject var recent: RecentApps
    let showDate: Bool
    let actions: IslandActions

    var body: some View {
        let s = settings.data
        let apps = model.visibleApps
        VStack(spacing: 0) {
            if model.showsMedia(player) {
                Group {
                    if s.showNowPlaying, let track = player.track {
                        NowPlayingCard(track: track, player: player,
                                       accent: settings.accent(artwork: player.accent),
                                       showProgress: s.showProgress, fps: settings.animationFPS,
                                       openSpotify: actions.openSpotify, search: actions.search)
                    } else {
                        IdleCard(showDate: showDate,
                                 openSpotify: actions.openSpotify)
                    }
                }
                .frame(height: model.mediaHeight)
                .padding(.horizontal, 22)
                .padding(.top, 12)
            }

            if model.showsLyrics, let track = player.track {
                LyricLine(track: track, accent: settings.accent(artwork: player.accent))
                    .frame(height: IslandModel.lyricHeight)
                    .padding(.horizontal, 22)
                    .padding(.top, 6)
            }

            if !apps.isEmpty {
                RecentAppsRow(apps: apps, running: recent.running,
                              showNames: s.showAppNames, open: actions.openApp)
                    .frame(height: model.appsRowHeight)
                    .padding(.horizontal, 14)
                    .padding(.top, 12)
            }

            if !model.showsMedia(player) && apps.isEmpty {
                Text("Turn on widgets in Settings")
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
                    .padding(.top, 16)
            }
        }
    }
}

/// The song that's playing: artwork, title, controls, and where you are in the song.
struct NowPlayingCard: View {
    let track: TrackInfo
    @ObservedObject var player: NowPlayingMonitor
    let accent: Color
    let showProgress: Bool
    let fps: Double?
    let openSpotify: () -> Void
    var search: MusicSearch? = nil
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 14) {
                Button(action: track.source == NowPlayingMonitor.spotify ? openSpotify : player.showSource) {
                    Artwork(image: player.artwork, size: 78, radius: 16)
                        .overlay {
                            if theme.neon { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(theme.light, lineWidth: 1.5) }
                        }
                        .shadow(color: theme.neon ? (theme.aura.dropFirst().first ?? accent).opacity(0.65) : accent.opacity(0.4), radius: 12)
                }
                .buttonStyle(PressStyle())
                .help(track.source == NowPlayingMonitor.spotify ? "Open Spotify" : "Go to this video")

                if let search, let kind = MusicSearch.kind(for: track) {
                    SearchSwap(search: search, kind: kind) { info }
                } else {
                    info
                }
            }
            if showProgress {
                SongProgress(track: track, accent: accent) { player.seek(to: $0) }
                    .frame(height: 12)
            }
        }
    }

    /// One button split in two, Spotify and Anghami by their logos, and a small YouTube logo beside it.
    /// The half for the player already on the card just opens that app.
    @ViewBuilder private var switchButtons: some View {
        let onSpotify = track.source == NowPlayingMonitor.spotify
        let onAnghami = track.source == NowPlayingMonitor.anghami
        HStack(spacing: 6) {
            SplitSwitch(halves: [
                .init(id: NowPlayingMonitor.spotify, name: "Spotify",
                      help: onSpotify ? "Open Spotify" : "Pause this and play Spotify",
                      action: onSpotify ? player.showSource : player.switchToSpotify),
                .init(id: NowPlayingMonitor.anghami, name: "Anghami",
                      help: onAnghami ? "Open Anghami" : "Pause this and open Anghami",
                      action: onAnghami ? player.showSource : player.switchToAnghami),
            ])
            if !player.isYouTube(track) && player.canGoToYouTube {
                SwitchDot(fill: Color(red: 1, green: 0, blue: 0), symbol: "play.fill", symbolColor: .white,
                          help: "Pause this and go back to your YouTube video", action: player.switchToYouTube)
            }
        }
    }

    /// Title, artist and controls.
    private var info: some View {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .center, spacing: 8) {
                        Button(action: player.showSource) {
                            Text(track.title)
                                .font(.system(size: 15, weight: .semibold))
                                .lineLimit(1)
                        }
                        .buttonStyle(PressStyle())
                        .help(track.source == NowPlayingMonitor.spotify ? "Open Spotify" : "Go to this video")
                        Spacer(minLength: 0)
                        if track.isAd {
                            SkipAdButton(ready: track.canSkipAd, action: player.skipAd)
                        }
                        switchButtons
                    }
                    Text(track.artist)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Spacer(minLength: 6)

                    HStack(spacing: 18) {
                        ControlButton(symbol: "backward.fill", size: 16, action: player.previous)
                        PlayButton(playing: track.playing, action: player.togglePlay)
                        ControlButton(symbol: "forward.fill", size: 16, action: player.next)
                        Spacer()
                        MusicBars(playing: track.playing, color: theme.neon ? theme.aura.first ?? accent : accent, fps: fps)
                        if let search, let kind = MusicSearch.kind(for: track) {
                            ControlButton(symbol: "magnifyingglass", size: 13, action: search.open)
                                .foregroundStyle(.secondary)
                                .help(kind == .spotify ? "Search Spotify" : "Search YouTube")
                        }
                        if track.source == NowPlayingMonitor.spotify {
                            ControlButton(symbol: "arrow.up.forward.app", size: 13, action: openSpotify)
                                .foregroundStyle(.secondary)
                                .help("Open Spotify")
                        }
                    }
                }
                .frame(height: 78)
    }
}

/// Swaps the song details for the search field (and its results) while searching.
struct SearchSwap<Info: View>: View {
    @ObservedObject var search: MusicSearch
    let kind: MusicSearch.Kind
    @ViewBuilder let info: () -> Info

    var body: some View {
        if search.active {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    AutoFocusField(text: $search.query,
                                   placeholder: kind == .spotify ? "Search Spotify songs" : "Search YouTube",
                                   onSubmit: search.submit, onCancel: search.close)
                    if search.busy { ProgressView().controlSize(.mini) }
                    Button(action: search.close) {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    .buttonStyle(PressStyle())
                    .help("Close search")
                }
                .padding(.horizontal, 8).frame(height: 24)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.1)))

                ForEach(search.results) { r in
                    Button { search.play(r) } label: {
                        HStack(spacing: 6) {
                            RemoteThumb(url: r.imageURL).frame(width: 14, height: 14)
                            Text(r.title).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                            Text(r.artist).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    .help("Play \(r.title)")
                }
                if let note = search.note {
                    Text(note).font(.system(size: 11)).foregroundStyle(.secondary)
                } else if search.results.isEmpty {
                    Text(kind == .spotify ? "Press Return to search" : "Press Return to search YouTube")
                        .font(.system(size: 10)).foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
            }
            .frame(height: 78)
        } else {
            info()
        }
    }
}

/// A tiny cover loaded from the web.
struct RemoteThumb: View {
    let url: String?
    var body: some View {
        AsyncImage(url: url.flatMap(URL.init(string:))) { img in
            img.resizable().aspectRatio(contentMode: .fill)
        } placeholder: {
            Color.white.opacity(0.1)
        }
        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
    }
}

/// A plain text field that takes the keyboard as soon as it appears (Return submits, Esc closes).
struct AutoFocusField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let onSubmit: () -> Void
    let onCancel: () -> Void

    func makeNSView(context: Context) -> NSTextField {
        let f = NSTextField()
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.font = .systemFont(ofSize: 12)
        f.textColor = .white
        f.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [
            .foregroundColor: NSColor.white.withAlphaComponent(0.4), .font: NSFont.systemFont(ofSize: 12)])
        f.delegate = context.coordinator
        f.cell?.usesSingleLineMode = true
        DispatchQueue.main.async { f.window?.makeFirstResponder(f) }
        return f
    }

    func updateNSView(_ f: NSTextField, context: Context) {
        context.coordinator.parent = self
        if f.stringValue != text { f.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: AutoFocusField
        init(_ p: AutoFocusField) { parent = p }
        func controlTextDidChange(_ n: Notification) {
            if let f = n.object as? NSTextField { parent.text = f.stringValue }
        }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
            if sel == #selector(NSResponder.insertNewline(_:)) { parent.onSubmit(); return true }
            if sel == #selector(NSResponder.cancelOperation(_:)) { parent.onCancel(); return true }
            return false
        }
    }
}

/// Shown while a YouTube ad plays: presses YouTube's Skip button (greyed out until it's up).
struct SkipAdButton: View {
    let ready: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(ready ? "Skip ad" : "Ad").font(.system(size: 11, weight: .semibold))
                if ready { Image(systemName: "forward.end.fill").font(.system(size: 8, weight: .bold)) }
            }
            .foregroundStyle(ready ? Color.black : Color.secondary)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Capsule().fill(ready ? Color.yellow : Color.white.opacity(0.12)))
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
        .disabled(!ready)
        .help(ready ? "Skip this ad" : "YouTube hasn't offered a Skip button yet")
        .accessibilityLabel(ready ? "Skip ad" : "Ad playing")
    }
}

/// One capsule with a half per installed player, each showing only that app's logo.
struct SplitSwitch: View {
    struct Half: Identifiable {
        let id: String // the app's bundle id
        let name: String
        let help: String
        let action: () -> Void
    }
    let halves: [Half]
    @Environment(\.theme) private var theme

    /// The app's own icon, or nil if it isn't installed.
    private static func icon(_ id: String) -> NSImage? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map(AppIcon.of)
    }

    var body: some View {
        let shown = halves.compactMap { h in Self.icon(h.id).map { (half: h, icon: $0) } }
        if !shown.isEmpty {
            HStack(spacing: 0) {
                ForEach(shown, id: \.half.id) { item in
                    if item.half.id != shown[0].half.id {
                        if theme.neon {
                            LinearGradient(colors: [.clear, .white.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom).frame(width: 1)
                        } else {
                            Rectangle().fill(.white.opacity(0.25)).frame(width: 1)
                        }
                    }
                    Button(action: item.half.action) {
                        // Both icons are a logo on black, so they blend into the black capsule.
                        if theme.neon { NeonLogo(id: item.half.id, icon: item.icon) } else {
                        Image(nsImage: item.icon)
                            .resizable().interpolation(.high)
                            .frame(width: 28, height: 28)
                            .frame(width: 32, height: 22)
                            // Spotify's icon is on a very dark grey, not quite black.
                            .background(item.half.id == NowPlayingMonitor.spotify ? Color(red: 0.07, green: 0.07, blue: 0.07) : .black)
                            .contentShape(Rectangle())
                        }
                    }
                    .buttonStyle(TileStyle())
                    .help(item.half.help)
                    .accessibilityLabel(item.half.help)
                }
            }
            .frame(height: 22)
            .background(Color.black)
            .clipShape(Capsule())
            .overlay {
                if theme.neon {
                    Capsule().strokeBorder(theme.light, lineWidth: 1).allowsHitTesting(false)
                } else {
                    Capsule().strokeBorder(.white.opacity(0.25), lineWidth: 1).allowsHitTesting(false)
                }
            }
            .shadow(color: theme.neon ? (theme.aura.dropFirst().first ?? .clear).opacity(0.45) : .clear, radius: 6)
        }
    }
}

/// A logo cut out of its dark icon and lit in the island's own colors.
struct NeonLogo: View {
    let id: String
    let icon: NSImage
    @Environment(\.theme) private var theme

    /// The bright parts of the icon as a stencil, made once for each app.
    private static var stencils: [String: NSImage] = [:]
    private static func stencil(_ id: String, _ icon: NSImage) -> NSImage {
        if let made = stencils[id] { return made }
        let n = 224
        var px = [UInt8](repeating: 0, count: n * n * 4)
        let made = px.withUnsafeMutableBytes { raw -> NSImage? in
            guard let ctx = CGContext(data: raw.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            icon.draw(in: NSRect(x: 0, y: 0, width: n, height: n))
            NSGraphicsContext.restoreGraphicsState()
            for i in stride(from: 0, to: n * n * 4, by: 4) {
                let light = Double(max(raw[i], raw[i + 1], raw[i + 2])) / 255
                let a = UInt8(max(0, min(1, (light - 0.3) * 4)) * 255)
                raw[i] = a; raw[i + 1] = a; raw[i + 2] = a; raw[i + 3] = a
            }
            return ctx.makeImage().map { NSImage(cgImage: $0, size: NSSize(width: n / 4, height: n / 4)) }
        } ?? icon
        made.isTemplate = true
        stencils[id] = made
        return made
    }

    var body: some View {
        Image(nsImage: Self.stencil(id, icon))
            .resizable().interpolation(.high)
            .frame(width: 28, height: 28)
            .foregroundStyle(theme.light)
            .brightness(0.08)
            .frame(width: 32, height: 22) // no glow here: it would fill the gaps between the lines
            .contentShape(Rectangle())
    }
}

/// A small logo for a second player, tucked in the corner.
struct SwitchDot: View {
    let fill: Color
    let symbol: String
    let symbolColor: Color
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 7, weight: .heavy))
                .foregroundStyle(symbolColor)
                .offset(x: 0.5)
                .frame(width: 23, height: 16)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(fill))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .help(help)
        .accessibilityLabel(help)
    }
}

/// A thin playhead bar. Click or drag along it to jump to that point in the song.
struct SongProgress: View {
    let track: TrackInfo
    let accent: Color
    let seek: (Double) -> Void
    @Environment(\.theme) private var theme

    private func time(_ s: Double) -> String {
        let t = Int(s.rounded())
        return String(format: "%d:%02d", t / 60, t % 60)
    }

    var body: some View {
        // Drawn and moved by the system (one slow animation for the bar, two tiny labels updated each
        // second), so the island itself isn't redrawn every second while a song plays.
        let pos = track.currentPosition(at: Date())
        return LiveProgress(track: track, colors: (theme.neon ? theme.aura : [accent, accent]).map { NSColor($0) }, ticks: theme.neon)
            .frame(height: 12)
            .overlay {
                // Tap or drag on the bar to jump; the labels' columns are left alone.
                GeometryReader { g in
                    Color.clear
                        .contentShape(Rectangle())
                        .padding(.horizontal, 37)
                        .gesture(DragGesture(minimumDistance: 0).onEnded { v in
                            let w = max(1, g.size.width - 74)
                            seek(max(0, min(1, (v.location.x - 37) / w)) * track.duration)
                        })
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Song position")
            .accessibilityValue("\(time(pos)) of \(time(track.duration))")
            .accessibilityAdjustableAction { dir in
                seek(max(0, min(track.duration, pos + (dir == .increment ? 10 : -10))))
            }
    }
}

struct LiveProgress: NSViewRepresentable {
    let track: TrackInfo
    let colors: [NSColor]
    let ticks: Bool // a row of small lights (Neon) instead of a solid bar
    func makeNSView(context: Context) -> LiveProgressView { LiveProgressView() }
    func updateNSView(_ v: LiveProgressView, context: Context) { v.configure(track: track, colors: colors, ticks: ticks) }
}

/// Elapsed time · bar · time left, all Core Animation layers: the bar glides to the end of the song
/// in one animation and the labels change once a second, without SwiftUI redrawing anything.
final class LiveProgressView: NSView {
    private let elapsed = CATextLayer(), left = CATextLayer()
    private let bar = CALayer(), groove = CALayer(), fill = CAGradientLayer(), lights = CAShapeLayer()
    private var ticks = false
    private var track: TrackInfo?
    private var timer: Timer?
    private let font = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium)
    private let labelW: CGFloat = 30, gap: CGFloat = 7

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for t in [elapsed, left] {
            t.font = font; t.fontSize = 9
            t.foregroundColor = NSColor.white.withAlphaComponent(0.55).cgColor
            t.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
            layer?.addSublayer(t)
        }
        elapsed.alignmentMode = .right
        left.alignmentMode = .left
        groove.backgroundColor = NSColor.white.withAlphaComponent(0.13).cgColor
        fill.anchorPoint = CGPoint(x: 0, y: 0.5)
        fill.actions = ["bounds": NSNull(), "position": NSNull()]
        fill.startPoint = CGPoint(x: 0, y: 0.5)
        fill.endPoint = CGPoint(x: 1, y: 0.5)
        layer?.addSublayer(bar)
        bar.addSublayer(groove)
        bar.addSublayer(fill)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        elapsed.contentsScale = scale; left.contentsScale = scale
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { timer?.invalidate(); timer = nil } else { refresh() }
    }

    override func layout() {
        super.layout()
        refresh()
    }

    func configure(track: TrackInfo, colors: [NSColor], ticks: Bool) {
        self.track = track
        self.ticks = ticks
        fill.colors = colors.map(\.cgColor)
        refresh()
    }

    private func refresh() {
        timer?.invalidate(); timer = nil
        guard let track, window != nil, bounds.width > 0 else { return }
        let W = bounds.width, H = bounds.height
        let barX = labelW + gap, barW = max(1, W - 2 * (labelW + gap) - 4)
        let textH: CGFloat = 12
        CATransaction.begin(); CATransaction.setDisableActions(true)
        elapsed.frame = CGRect(x: 0, y: (H - textH) / 2, width: labelW, height: textH)
        left.frame = CGRect(x: barX + barW + gap, y: (H - textH) / 2, width: labelW + 4, height: textH)
        let thick: CGFloat = ticks ? 9 : 4
        bar.frame = bounds
        groove.frame = CGRect(x: barX, y: (H - thick) / 2, width: barW, height: thick)
        groove.cornerRadius = ticks ? 0 : 2
        fill.cornerRadius = ticks ? 0 : 2
        if ticks {
            let path = CGMutablePath()
            let n = max(2, Int(barW / 5.5)), gap = (barW - 2.5) / CGFloat(n - 1)
            for i in 0..<n { path.addRoundedRect(in: CGRect(x: barX + CGFloat(i) * gap, y: (H - thick) / 2, width: 2.5, height: thick), cornerWidth: 1.25, cornerHeight: 1.25) }
            lights.frame = bounds
            lights.path = path
            bar.mask = lights
        } else {
            bar.mask = nil
        }
        let pos = track.currentPosition(at: Date())
        let frac = track.duration > 0 ? min(1, pos / track.duration) : 0
        fill.position = CGPoint(x: barX, y: H / 2)
        fill.bounds = CGRect(x: 0, y: 0, width: max(4, barW * frac), height: thick)
        fill.removeAllAnimations()
        CATransaction.commit()
        updateLabels(pos)
        guard track.playing, track.duration > pos else { return }
        // One animation all the way to the end of the song.
        let anim = CABasicAnimation(keyPath: "bounds.size.width")
        anim.fromValue = max(4, barW * frac)
        anim.toValue = barW
        anim.duration = track.duration - pos
        anim.timingFunction = CAMediaTimingFunction(name: .linear)
        anim.fillMode = .forwards
        anim.isRemovedOnCompletion = false
        fill.add(anim, forKey: "progress")
        // Labels: on each whole second of the song.
        let wait = 1 - (pos - pos.rounded(.down))
        let t = Timer.scheduledTimer(withTimeInterval: max(0.05, wait), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        t.tolerance = 0.05
        timer = t
    }

    private func tick() {
        guard let track else { return }
        updateLabels(track.currentPosition(at: Date()))
        let t = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let tr = self.track else { return }
                self.updateLabels(tr.currentPosition(at: Date()))
            }
        }
        t.tolerance = 0.1
        timer = t
    }

    private func updateLabels(_ pos: Double) {
        guard let track else { return }
        func time(_ s: Double) -> String { let t = Int(s.rounded()); return String(format: "%d:%02d", t / 60, t % 60) }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        elapsed.string = time(min(pos, track.duration))
        left.string = "-" + time(max(0, track.duration - pos))
        CATransaction.commit()
    }
}

struct IdleCard: View {
    let showDate: Bool
    let openSpotify: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let (greeting, icon) = Greeting.text(ctx.date)
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 0) {
                    Label(greeting, systemImage: icon)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.glow ?? theme.text)
                    Text(ctx.date, format: .dateTime.hour().minute())
                        .font(.system(size: 40, weight: theme.neon ? .thin : .light).monospacedDigit())
                        .foregroundStyle(theme.neon ? AnyShapeStyle(LinearGradient(colors: [.white] + theme.aura.suffix(2), startPoint: .leading, endPoint: .trailing)) : AnyShapeStyle(theme.text))
                    if showDate { DateLabel() }
                }
                Spacer()
                Button(action: openSpotify) {
                    VStack(spacing: 5) {
                        Image(systemName: "music.note").font(.system(size: 18))
                        Text("Open Spotify").font(.system(size: 11))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(Surface(shape: RoundedRectangle(cornerRadius: 14, style: .continuous)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(TileStyle())
                .help("Open Spotify and pick something to play")
            }
        }
    }
}

struct RecentAppsRow: View {
    let apps: [RecentApp]
    let running: Set<String>
    let showNames: Bool
    let open: (RecentApp) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(apps) { app in
                Button { open(app) } label: {
                    VStack(spacing: 3) {
                        Image(nsImage: app.icon)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 38, height: 38)
                        if showNames {
                            Text(app.name)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        Circle()
                            .fill(.secondary)
                            .opacity(running.contains(app.id) ? 1 : 0)
                            .frame(width: 3, height: 3)
                    }
                    .frame(maxWidth: 72)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(TileStyle())
                .help(app.name)
            }
        }
    }
}

// MARK: - Library tab (Spotify)

struct LibraryView: View {
    @ObservedObject var player: NowPlayingMonitor
    @ObservedObject var settings: Settings
    let actions: IslandActions
    @EnvironmentObject var account: SpotifyAccount
    @Environment(\.theme) private var theme

    private func speaker(_ v: Int) -> String {
        switch v {
        case 0: return "speaker.slash.fill"
        case 1..<34: return "speaker.wave.1.fill"
        case 34..<67: return "speaker.wave.2.fill"
        default: return "speaker.wave.3.fill"
        }
    }

    var body: some View {
        let accent = settings.accent(artwork: player.accent)
        let lists = settings.data.playlists
        let picks = settings.data.showCozyPicks ? settings.unsavedPicks : []

        VStack(spacing: 12) {
            HStack(spacing: 10) {
                if let t = player.track {
                    Artwork(image: player.artwork, size: 26, radius: 6)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(t.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        Text(t.artist).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    ControlButton(symbol: t.playing ? "pause.fill" : "play.fill", size: 13, action: player.togglePlay)
                    ControlButton(symbol: "forward.fill", size: 11, action: player.next)
                    ToggleIcon(symbol: "shuffle", on: t.shuffle, color: accent, help: "Shuffle") {
                        player.setShuffle(!t.shuffle)
                    }
                    ToggleIcon(symbol: "repeat", on: t.repeating, color: accent, help: "Repeat") {
                        player.setRepeat(!t.repeating)
                    }
                    Image(systemName: speaker(t.volume))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .frame(width: 16)
                    Slider(value: Binding(
                        get: { Double(t.volume) },
                        set: { player.setVolume(Int($0)) }
                    ), in: 0...100)
                    .controlSize(.mini)
                    .tint(accent)
                    .frame(width: 70)
                } else {
                    Image(systemName: "music.note").foregroundStyle(.secondary)
                    Text("Pick something cozy to play")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            }
            .frame(height: IslandModel.libraryControlsHeight)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 10) {
                    OpenSpotifyTile(action: actions.openSpotify)

                    if settings.data.showAccountPlaylists && account.connected {
                        ForEach(account.playlists) { list in
                            PlaylistTile(list: list, badge: nil) { actions.playPlaylist(list) }
                                .contextMenu {
                                    Button("Play") { actions.playPlaylist(list) }
                                    Button("Shuffle Play") { player.playSpotify(uri: list.uri, shuffle: true) }
                                }
                        }
                        if !account.playlists.isEmpty && !lists.isEmpty {
                            Divider().frame(height: 58).overlay(Color.white.opacity(0.15))
                        }
                    }

                    ForEach(lists) { list in
                        PlaylistTile(list: list, badge: nil) { actions.playPlaylist(list) }
                            .contextMenu {
                                Button("Play") { actions.playPlaylist(list) }
                                Button("Shuffle Play") {
                                    player.playSpotify(uri: list.uri, shuffle: true)
                                }
                                Divider()
                                Button("Move Left") { settings.movePlaylist(list, by: -1) }
                                Button("Move Right") { settings.movePlaylist(list, by: 1) }
                                Divider()
                                Button("Remove from Library", role: .destructive) { settings.removePlaylist(list) }
                            }
                    }

                    AddTile(action: actions.addFromClipboard)

                    if !picks.isEmpty {
                        VStack(spacing: 4) {
                            Text("COZY\nPICKS")
                                .font(.system(size: 8, weight: .bold))
                                .multilineTextAlignment(.center)
                                .foregroundStyle(.tertiary)
                                .frame(width: 34, height: 58)
                        }
                        ForEach(picks) { pick in
                            PlaylistTile(list: pick, badge: "plus") { actions.playPlaylist(pick) }
                                .contextMenu {
                                    Button("Play") { actions.playPlaylist(pick) }
                                    Button("Add to Library") { settings.save(pick) }
                                }
                                .overlay(alignment: .topTrailing) {
                                    Button { settings.save(pick) } label: {
                                        Image(systemName: "plus")
                                            .font(.system(size: 9, weight: .bold))
                                            .foregroundStyle(.black)
                                            .frame(width: 18, height: 18)
                                            .background(Circle().fill(theme.text))
                                    }
                                    .buttonStyle(TileStyle())
                                    .help("Add to your library")
                                    .offset(x: -1, y: -5)
                                }
                        }
                    }
                }
                .padding(.top, 4)
            }
            .frame(height: IslandModel.libraryTilesHeight)
        }
    }
}

struct PlaylistTile: View {
    let list: SavedPlaylist
    let badge: String?
    let play: () -> Void

    var body: some View {
        Button(action: play) {
            VStack(spacing: 4) {
                Cover(url: list.imageURL, size: 58)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 8))
                            .foregroundStyle(.black)
                            .frame(width: 18, height: 18)
                            .background(Circle().fill(Color(red: 0.12, green: 0.84, blue: 0.38)))
                            .padding(4)
                    }
                Text(list.name)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(width: 66)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(TileStyle())
        .help("Play \(list.name)")
        .accessibilityLabel("Play \(list.name)")
    }
}

/// Opens the Spotify app so you can choose what to play there.
struct OpenSpotifyTile: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(red: 0.12, green: 0.84, blue: 0.38))
                    .frame(width: 58, height: 58)
                    .overlay(
                        Image(systemName: "arrow.up.forward.app.fill")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(.black)
                    )
                Text("Open Spotify")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .frame(width: 66)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(TileStyle())
        .help("Open Spotify and pick anything from your library")
    }
}

/// Adds whatever Spotify link is on the clipboard.
struct AddTile: View {
    let action: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(theme.text.opacity(0.25), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                    .background(Surface(shape: RoundedRectangle(cornerRadius: 10, style: .continuous)))
                    .frame(width: 58, height: 58)
                    .overlay(Image(systemName: "plus").font(.system(size: 18, weight: .medium)))
                Text("Paste link")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .frame(width: 66)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(TileStyle())
        .help("In Spotify: Share → Copy link, then click here. You can also drag a playlist onto the island.")
    }
}

struct Cover: View {
    let url: String?
    let size: CGFloat

    var body: some View {
        if url == nil {
            // Liked Songs and anything without artwork
            LinearGradient(colors: [Color(red: 0.3, green: 0.2, blue: 0.85), Color(red: 0.6, green: 0.8, blue: 0.85)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
                .overlay(Image(systemName: "heart.fill").font(.system(size: size * 0.32)).foregroundStyle(.white))
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        } else {
            remote
        }
    }

    private var remote: some View {
        AsyncImage(url: url.flatMap(URL.init(string:))) { phase in
            if let image = phase.image {
                image.resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    LinearGradient(colors: [Color(red: 0.12, green: 0.73, blue: 0.33), .black],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "music.note.list").font(.system(size: size * 0.35))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

struct ToggleIcon: View {
    let symbol: String
    let on: Bool
    let color: Color
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(on ? AnyShapeStyle(color) : AnyShapeStyle(.secondary))
                .frame(width: 24, height: 22)
                .background(Capsule().fill(on ? color.opacity(0.18) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(TileStyle())
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - Focus tab (study / mindful breaks)

struct FocusView: View {
    @ObservedObject var focus: FocusTimer
    @ObservedObject var settings: Settings
    @EnvironmentObject var ambient: AmbientPlayer
    @Environment(\.theme) private var theme

    static let breakTips = [
        "Roll your shoulders and stretch",
        "Sip some water or tea",
        "Look at something far away",
        "Stand up and walk around",
        "Rest your eyes for a moment",
        "Open a window, get some air",
    ]

    var body: some View {
        let s = settings.data
        let color = focus.phase.isBreak ? settings.breakColor : settings.focusColor

        VStack(spacing: 10) {
            HStack(spacing: 16) {
                TimelineView(.animation(minimumInterval: 1 / (settings.animationFPS ?? 1),
                                        paused: !(focus.phase.isBreak && focus.isRunning) || settings.animationFPS == nil)) { ctx in
                    let breath = settings.animationFPS == nil ? 0.6 : Self.breath(ctx.date)
                    ZStack {
                        if focus.phase.isBreak {
                            Circle()
                                .fill(color.opacity(0.18))
                                .scaleEffect(0.5 + 0.42 * breath)
                        }
                        ProgressRing(progress: focus.progress, color: color, lineWidth: 6)
                        VStack(spacing: 1) {
                            Text(focus.timeText)
                                .font(.system(size: 18, weight: .semibold).monospacedDigit())
                            Image(systemName: focus.phase.isBreak ? "cup.and.saucer.fill" : "brain.head.profile")
                                .font(.system(size: 10))
                                .foregroundStyle(color)
                        }
                    }
                }
                .frame(width: 80, height: 80)

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(focus.phase.title)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(color)
                        if focus.phase == .focus {
                            Text("\(min(focus.cycleCount + 1, s.sessionsBeforeLongBreak))/\(s.sessionsBeforeLongBreak)")
                                .font(.system(size: 10, weight: .medium).monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                    }
                    if focus.phase.isBreak {
                        TimelineView(.periodic(from: .now, by: 1)) { ctx in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(focus.isRunning ? (Self.breath(ctx.date) > 0.5 ? "Breathe in…" : "Breathe out…") : "Take a breath")
                                    .font(.system(size: 12, weight: .medium))
                                Text(Self.breakTips[Int(ctx.date.timeIntervalSince1970 / 45) % Self.breakTips.count])
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    } else {
                        TextField("What are you working on?", text: $settings.data.intention)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Surface(shape: RoundedRectangle(cornerRadius: 7, style: .continuous)))
                            .frame(maxWidth: 190)
                    }
                    GoalDots(done: focus.completedToday, goal: s.dailyGoal, color: settings.focusColor)
                }

                Spacer(minLength: 0)

                HStack(spacing: 8) {
                    ControlButton(symbol: "arrow.counterclockwise", size: 13, action: focus.reset)
                        .help("Restart this session")
                    Button(action: focus.toggle) {
                        Image(systemName: focus.isRunning ? "pause.fill" : "play.fill")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(.black)
                            .frame(width: 44, height: 44)
                            .background(Circle().fill(theme.neon ? AnyShapeStyle(LinearGradient(colors: Color.aura(from: color), startPoint: .topLeading, endPoint: .bottomTrailing)) : AnyShapeStyle(color)))
                            .shadow(color: color.opacity(0.5), radius: 8)
                            .contentShape(Circle())
                    }
                    .buttonStyle(TileStyle())
                    .help(focus.isRunning ? "Pause" : "Start")
                    ControlButton(symbol: "forward.end.fill", size: 13, action: focus.skip)
                        .help(focus.phase.isBreak ? "Skip break" : "Skip to break")
                }
            }
            .frame(height: IslandModel.focusHeight)

            HStack(spacing: 6) {
                ForEach(AmbientSound.allCases, id: \.self) { sound in
                    let on = ambient.current == sound
                    Button { ambient.toggle(sound) } label: {
                        Label(sound.title, systemImage: sound.icon)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(on ? AnyShapeStyle(Color.black) : AnyShapeStyle(.secondary))
                            .padding(.horizontal, 9).padding(.vertical, 5)
                            .background(Capsule().fill(on ? AnyShapeStyle(color) : AnyShapeStyle(theme.card)))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(TileStyle())
                    .help(on ? "Stop \(sound.title.lowercased())" : "Play \(sound.title.lowercased()) sounds")
                }
                Spacer(minLength: 4)
                WeekBars(days: focus.lastDays(7), color: settings.focusColor)
                    .help("Minutes focused over the last 7 days")
                if focus.streak > 0 || focus.minutesToday > 0 {
                    HStack(spacing: 4) {
                        Image(systemName: "flame.fill").foregroundStyle(settings.focusColor)
                        Text(focus.streak > 1 ? "\(focus.streak) days · \(focus.minutesToday) min" : "\(focus.minutesToday) min today")
                            .monospacedDigit()
                    }
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                }
            }
            .frame(height: IslandModel.ambientRowHeight)
        }
    }

    /// 0…1…0 over an 8-second breathing cycle (4 in, 4 out).
    static func breath(_ date: Date) -> Double {
        let p = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 8) / 8
        return 0.5 - 0.5 * cos(p * 2 * .pi)
    }
}

/// Seven tiny bars: minutes focused on each of the last seven days.
struct WeekBars: View {
    let days: [(label: String, minutes: Int)]
    let color: Color

    var body: some View {
        let top = max(30, days.map(\.minutes).max() ?? 0)
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(days.indices, id: \.self) { i in
                Capsule()
                    .fill(days[i].minutes > 0 ? AnyShapeStyle(color.opacity(i == days.count - 1 ? 1 : 0.6)) : AnyShapeStyle(.quaternary))
                    .frame(width: 3, height: max(3, 16 * CGFloat(days[i].minutes) / CGFloat(top)))
            }
        }
        .frame(height: 16, alignment: .bottom)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("This week: " + days.map { "\($0.label) \($0.minutes) minutes" }.joined(separator: ", "))
    }
}

struct GoalDots: View {
    let done: Int
    let goal: Int
    let color: Color

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<min(goal, 12), id: \.self) { i in
                Circle()
                    .fill(i < done ? AnyShapeStyle(color) : AnyShapeStyle(.quaternary))
                    .frame(width: 6, height: 6)
            }
            Text("\(done)/\(goal) today")
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.leading, 3)
        }
    }
}

struct ProgressRing: View {
    let progress: Double
    let color: Color
    let lineWidth: CGFloat
    @Environment(\.theme) private var theme

    var body: some View {
        let shades = Color.aura(from: color)
        let paint = theme.neon ? AnyShapeStyle(AngularGradient(colors: [shades[0], shades[1], shades[2], shades[0]], center: .center)) : AnyShapeStyle(color)
        ZStack {
            Circle().stroke(.white.opacity(0.1), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(paint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .shadow(color: theme.neon && lineWidth > 4 ? color.opacity(0.8) : .clear, radius: 6)
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.5), value: progress)
        }
    }
}

// MARK: - Shelf tab

struct ShelfView: View {
    let say: (String) -> Void
    @EnvironmentObject var shelf: Shelf
    @Environment(\.theme) private var theme

    var body: some View {
        if shelf.items.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "tray.and.arrow.down").font(.system(size: 20))
                Text("Drop files on the notch to keep them handy")
                    .font(.system(size: 11))
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(theme.text.opacity(0.2), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            )
        } else {
            HStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(shelf.items) { item in
                            VStack(spacing: 4) {
                                Image(nsImage: shelf.thumbnails[item.id] ?? item.icon)
                                    .resizable()
                                    .interpolation(.high)
                                    .aspectRatio(contentMode: .fit)
                                    .frame(width: 44, height: 44)
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                Text(item.name)
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .frame(width: 66)
                            }
                            .padding(6)
                            .background(Surface(shape: RoundedRectangle(cornerRadius: 10, style: .continuous)))
                            .overlay(alignment: .topTrailing) {
                                // Take just this one off the shelf (the file itself stays where it is).
                                Button { withAnimation(.easeOut(duration: 0.2)) { shelf.remove(item) } } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 7, weight: .heavy))
                                        .foregroundStyle(theme.text.opacity(0.75))
                                        .frame(width: 15, height: 15)
                                        .background(Circle().fill(theme.text.opacity(0.16)))
                                        .contentShape(Circle())
                                }
                                .buttonStyle(TileStyle())
                                .padding(3)
                                .help("Remove from the shelf (the file stays where it is)")
                                .accessibilityLabel("Remove \(item.name) from the shelf")
                            }
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) { shelf.open(item) }
                            .onDrag { NSItemProvider(contentsOf: item.url) ?? NSItemProvider() }
                            .contextMenu {
                                Button("Open") { shelf.open(item) }
                                Button("Show in Finder") { shelf.reveal(item) }
                                Button("Copy") { shelf.copy(item); say("Copied \(item.name)") }
                                Button("AirDrop…") { shelf.airDrop(item) }
                                Menu("Share") {
                                    let services = shelf.shareServices(item)
                                    ForEach(services.indices, id: \.self) { i in
                                        Button(services[i].title) { services[i].perform(withItems: [item.url]) }
                                    }
                                }
                                Divider()
                                Button("Remove from Shelf", role: .destructive) { shelf.remove(item) }
                            }
                            .help("Drag out to use it, double-click to open, right-click for AirDrop and more")
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(item.name)
                            .accessibilityAction(named: "Open") { shelf.open(item) }
                        }
                    }
                }
                Button { shelf.clear() } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 14))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(TileStyle())
                .help("Clear the shelf (files stay where they are)")
                .accessibilityLabel("Clear the shelf")
            }
        }
    }
}

// MARK: - Clipboard tab

struct ClipboardView: View {
    let say: (String) -> Void
    @EnvironmentObject var clipboard: ClipboardHistory
    @Environment(\.theme) private var theme

    var body: some View {
        if clipboard.items.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "list.clipboard").font(.system(size: 20))
                Text("Text you copy shows up here. Click one to copy it again.")
                    .font(.system(size: 11))
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                // Clear all sits above the list, on its own, so it isn't hit by mistake.
                HStack {
                    Button { clipboard.clear() } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 30, height: 26)
                            .background(Surface(shape: RoundedRectangle(cornerRadius: 8, style: .continuous)))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(TileStyle())
                    .help("Clear all (deletes every item)")
                    .accessibilityLabel("Clear clipboard history")
                    .offset(x: -29) // one tile out to the left of the list
                    Spacer()
                }
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 4) {
                        ForEach(clipboard.items) { item in
                            HStack(spacing: 4) {
                            Button {
                                clipboard.copy(item)
                                say("Copied, ready to paste")
                            } label: {
                                HStack(spacing: 8) {
                                    Text(item.text.replacingOccurrences(of: "\n", with: " "))
                                        .font(.system(size: 11))
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                    Spacer(minLength: 6)
                                    Text(item.date, format: .relative(presentation: .numeric, unitsStyle: .abbreviated))
                                        .font(.system(size: 9))
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.horizontal, 10)
                                .frame(height: 24)
                                .background(Surface(shape: RoundedRectangle(cornerRadius: 7, style: .continuous)))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(TileStyle())
                            .contextMenu {
                                Button("Copy") { clipboard.copy(item); say("Copied, ready to paste") }
                                Button("Remove", role: .destructive) { clipboard.remove(item) }
                            }
                            .help(String(item.text.prefix(400)))
                            .accessibilityLabel("Copy: \(item.text.prefix(80))")

                            Button { clipboard.remove(item) } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 22, height: 24)
                                    .background(Surface(shape: RoundedRectangle(cornerRadius: 7, style: .continuous)))
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(TileStyle())
                            .help("Delete this one")
                            .accessibilityLabel("Delete: \(item.text.prefix(80))")
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Pieces

struct Artwork: View {
    let image: NSImage?
    let size: CGFloat
    let radius: CGFloat

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                LinearGradient(colors: [Color(red: 0.95, green: 0.6, blue: 0.4), Color(red: 0.55, green: 0.3, blue: 0.5)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "music.note").font(.system(size: size * 0.45, weight: .semibold))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

/// Play and pause: a glowing disc in Neon, a plain symbol otherwise.
struct PlayButton: View {
    let playing: Bool
    let action: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        if theme.neon {
            Button(action: action) {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle((theme.aura.dropFirst().first ?? .blue).ink)
                    .offset(x: playing ? 0 : 1)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(theme.light).shadow(color: (theme.aura.dropFirst().first ?? .clear).opacity(0.8), radius: 8))
                    .overlay(Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.65), .clear], startPoint: .top, endPoint: .bottom), lineWidth: 0.8))
                    .contentShape(Circle())
            }
            .buttonStyle(TileStyle())
            .accessibilityLabel(playing ? "Pause" : "Play")
        } else {
            ControlButton(symbol: playing ? "pause.fill" : "play.fill", size: 22, action: action)
        }
    }
}

struct ControlButton: View {
    let symbol: String
    let size: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size))
                .frame(width: 30, height: 30)
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(Self.names[symbol] ?? symbol)
    }

    static let names = [
        "backward.fill": "Previous song", "forward.fill": "Next song", "play.fill": "Play", "pause.fill": "Pause",
        "arrow.counterclockwise": "Restart session", "forward.end.fill": "Skip", "arrow.up.forward.app": "Open Spotify",
    ]
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Circle().fill(.white.opacity(configuration.isPressed ? 0.18 : 0)))
            .scaleEffect(configuration.isPressed ? 0.88 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct TileStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.88 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// Apple's Liquid Glass behind the open island (macOS 26 and later), with your choice of clarity,
/// darkness, colour tint and edge shine. Older systems get a frosted blur instead.
struct GlassBackground: View {
    let shape: NotchShape
    let data: SettingsData
    let notch: CGSize

    var body: some View {
        let tint: Color? = data.glassTintOn ? Settings.color(data.glassTint).opacity(data.glassTintStrength) : nil
        base
            // Apple's glass mostly ignores a black tint, so darken and colour it with layers of our own.
            .overlay(shape.fill(Color.black.opacity(data.glassDarkness)))
            .overlay { if let tint { shape.fill(tint) } }
            // Solid black around the notch, melting into the glass on every side, so it grows out of the notch.
            .overlay { if data.glassNotchFade { shape.fill(Color.black.opacity(data.glassFadeDarkness)).mask(notchFade) } }
            .overlay {
                if data.glassShine {
                    shape.stroke(LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.08), .white.opacity(0.25)],
                                                startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                        .mask(shineMask)
                }
            }
    }

    /// A soft black glow shaped like the notch: solid over it, fading out over `glassFadeLength`
    /// points to the left, right and below. (It runs off the top edge, so the top stays solid.)
    private var notchFade: some View {
        let f = CGFloat(data.glassFadeLength)
        let lift: CGFloat = 40
        return RoundedRectangle(cornerRadius: notch.height * 0.5, style: .continuous)
            .fill(Color.black)
            .frame(width: notch.width + f * 0.5, height: notch.height + f * 0.25 + lift)
            .offset(y: -lift)
            .blur(radius: f * 0.45)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// Keeps the shiny rim off the black part around the notch.
    @ViewBuilder private var shineMask: some View {
        if data.glassNotchFade {
            Rectangle().fill(Color.black)
                .overlay(notchFade.blendMode(BlendMode.destinationOut))
                .compositingGroup()
        } else {
            Rectangle().fill(Color.black)
        }
    }

    @ViewBuilder private var base: some View {
        if #available(macOS 26.0, *) {
            Color.clear.glassEffect(data.glassClear ? .clear : .regular, in: shape)
        } else {
            shape.fill(data.glassClear ? AnyShapeStyle(.ultraThinMaterial) : AnyShapeStyle(.thinMaterial))
        }
    }
}
