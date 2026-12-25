import AppKit
import SwiftUI

// MARK: - Window

/// A short guide shown the first time Macustomize opens: what it is, a look, the features you want,
/// how it opens, and a try-it-now step. Also reachable later from the menu bar icon.
@MainActor
final class WelcomeWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let settings: Settings
    private let island: IslandModel
    private let openSettings: () -> Void

    init(settings: Settings, island: IslandModel, openSettings: @escaping () -> Void) {
        self.settings = settings
        self.island = island
        self.openSettings = openSettings
    }

    func show() {
        if window == nil {
            let w = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 600, height: 560),
                styleMask: [.titled, .closable, .fullSizeContentView],
                backing: .buffered, defer: false
            )
            w.title = "Welcome to Macustomize"
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isMovableByWindowBackground = true
            let model = WelcomeModel()
            w.contentViewController = NSHostingController(rootView: WelcomeView(
                settings: settings, island: island, model: model,
                finish: { [weak self] in self?.window?.close() },
                openSettings: { [weak self] in self?.window?.close(); self?.openSettings() }
            ))
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        // Free the views while the guide is closed.
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let w = self.window, !w.isVisible else { return }
                w.contentViewController = nil
                self.window = nil
            }
        }
    }
}

@MainActor
final class WelcomeModel: ObservableObject {
    @Published var step = 0
    @Published var triedIsland = false
    static let steps = 5
}

// MARK: - Views

private struct WelcomeView: View {
    @ObservedObject var settings: Settings
    @ObservedObject var island: IslandModel
    @ObservedObject var model: WelcomeModel
    let finish: () -> Void
    let openSettings: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch model.step {
                case 0: HelloStep()
                case 1: LookStep(settings: settings)
                case 2: FeaturesStep(settings: settings)
                case 3: OpeningStep(settings: settings)
                default: TryStep(settings: settings, tried: model.triedIsland)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 40)
            .padding(.top, 34)
            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                    removal: .move(edge: .leading).combined(with: .opacity)))
            .id(model.step)

            footer
        }
        .frame(width: 600, height: 560)
        .background { if settings.data.theme != .neon { Rectangle().fill(.background) } }
        .modifier(NeonBackdrop(on: settings.data.theme == .neon))
        .onReceive(island.$expanded) { open in
            if open && model.step == WelcomeModel.steps - 1 {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.7)) { model.triedIsland = true }
            }
        }
    }

    private var footer: some View {
        HStack {
            if model.step > 0 {
                Button("Back") { go(-1) }
                    .keyboardShortcut(.cancelAction)
            } else {
                Button("Skip") { finish() }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 7) {
                ForEach(0..<WelcomeModel.steps, id: \.self) { i in
                    Capsule()
                        .fill(i == model.step ? Color.accentColor : Color.secondary.opacity(0.3))
                        .frame(width: i == model.step ? 18 : 7, height: 7)
                }
            }
            .animation(.spring(response: 0.35, dampingFraction: 0.8), value: model.step)
            Spacer()
            if model.step < WelcomeModel.steps - 1 {
                Button(model.step == 0 ? "Get started" : "Continue") { go(1) }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            } else {
                HStack {
                    Button("More settings…") { openSettings() }
                    Button("Done") { finish() }
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .controlSize(.large)
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
        .background { if settings.data.theme != .neon { Rectangle().fill(.bar) } }
    }

    private func go(_ by: Int) {
        withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) {
            model.step = min(max(model.step + by, 0), WelcomeModel.steps - 1)
        }
    }
}

private struct StepTitle: View {
    let title: String
    let subtitle: String
    var body: some View {
        VStack(spacing: 8) {
            Text(title).font(.system(size: 26, weight: .bold, design: .rounded))
            Text(subtitle)
                .font(.system(size: 14)).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 460)
    }
}

// Step 1: what it is.
private struct HelloStep: View {
    var body: some View {
        VStack(spacing: 22) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().frame(width: 112, height: 112)
                .shadow(color: .purple.opacity(0.35), radius: 18, y: 8)
            StepTitle(title: "Welcome to Macustomize",
                      subtitle: "Your notch becomes a Dynamic Island: music, a focus timer, a place for files and more, right at the top of your screen.")
            VStack(alignment: .leading, spacing: 12) {
                Tip(icon: "cursorarrow.motionlines", text: "Move your pointer to the notch to open it.")
                Tip(icon: "slider.horizontal.3", text: "Find Macustomize in the menu bar, next to the clock.")
                Tip(icon: "clock", text: "It takes under a minute to set up. You can change everything later.")
            }
            .padding(.top, 4)
            Spacer(minLength: 0)
        }
    }
}

private struct Tip: View {
    let icon: String
    let text: String
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.accentColor)
                .frame(width: 26)
            Text(text).font(.system(size: 13.5))
        }
    }
}

// Step 2: the look.
private struct LookStep: View {
    @ObservedObject var settings: Settings

    var body: some View {
        VStack(spacing: 22) {
            StepTitle(title: "Pick a look", subtitle: "The island updates as you choose. Move your pointer to the notch to peek.")
            HStack(spacing: 14) {
                StyleCard(title: "Black", detail: "Blends into the notch",
                          selected: settings.data.islandStyle == .black) {
                    MiniDesktop { RoundedRectangle(cornerRadius: 12).fill(.black) }
                } action: { settings.data.islandStyle = .black }
                StyleCard(title: "Glass", detail: "Frosted, see-through",
                          selected: settings.data.islandStyle == .glass) {
                    MiniDesktop {
                        RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.22))
                            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.45), lineWidth: 0.8))
                    }
                } action: { settings.data.islandStyle = .glass }
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("Accent color").font(.headline)
                HStack(alignment: .top, spacing: 10) {
                    AccentChip(label: "From the music", selected: settings.data.accentMode == .artwork,
                               fill: AnyShapeStyle(AngularGradient(colors: [.pink, .orange, .yellow, .green, .cyan, .purple, .pink], center: .center))) {
                        settings.data.accentMode = .artwork
                    }
                    AccentChip(label: "White", selected: settings.data.accentMode == .white,
                               fill: AnyShapeStyle(Color.white)) {
                        settings.data.accentMode = .white
                    }
                    ForEach(Self.colors, id: \.name) { name, c in
                        AccentChip(label: name,
                                   selected: settings.data.accentMode == .custom && settings.data.customAccent == c,
                                   fill: AnyShapeStyle(Settings.color(c))) {
                            settings.data.customAccent = c
                            settings.data.accentMode = .custom
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 0)
        }
    }

    static let colors: [(name: String, rgb: [Double])] = [
        ("Blue", [0.35, 0.78, 1.0]), ("Purple", [0.62, 0.45, 1.0]), ("Pink", [1.0, 0.42, 0.62]),
        ("Orange", [1.0, 0.62, 0.3]), ("Green", [0.45, 0.85, 0.55]),
    ]
}

/// A tiny desktop with the island hanging from the notch, to show a style.
private struct MiniDesktop<Island: View>: View {
    @ViewBuilder let island: () -> Island
    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [Color(red: 0.95, green: 0.45, blue: 0.6), Color(red: 0.5, green: 0.35, blue: 0.95),
                                    Color(red: 0.25, green: 0.55, blue: 0.95)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            island().frame(width: 150, height: 54).offset(y: 6)
            UnevenRoundedRectangle(bottomLeadingRadius: 7, bottomTrailingRadius: 7)
                .fill(.black).frame(width: 54, height: 12)
            // A song, so it reads as the island and not a box.
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 4).fill(LinearGradient(colors: [.orange, .pink], startPoint: .top, endPoint: .bottom))
                    .frame(width: 22, height: 22)
                VStack(alignment: .leading, spacing: 3) {
                    Capsule().fill(.white.opacity(0.9)).frame(width: 52, height: 5)
                    Capsule().fill(.white.opacity(0.5)).frame(width: 34, height: 4)
                }
                Spacer(minLength: 0)
            }
            .frame(width: 128).offset(y: 30)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

private struct StyleCard<Preview: View>: View {
    let title: String
    let detail: String
    let selected: Bool
    @ViewBuilder let preview: () -> Preview
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                preview().frame(height: 96)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 16).fill(Color.secondary.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: 16)
                .strokeBorder(selected ? Color.accentColor : Color.secondary.opacity(0.2), lineWidth: selected ? 2.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct AccentChip: View {
    let label: String
    let selected: Bool
    let fill: AnyShapeStyle
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Circle().fill(fill)
                    .overlay(Circle().strokeBorder(Color.secondary.opacity(0.25)))
                    .frame(width: 30, height: 30)
                    .padding(3)
                    .overlay(Circle().strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2.5))
                Text(label).font(.caption2).foregroundStyle(selected ? .primary : .secondary).fixedSize()
            }
        }
        .buttonStyle(.plain)
        .help(label)
    }
}

// Step 3: features.
private struct FeaturesStep: View {
    @ObservedObject var settings: Settings

    var body: some View {
        VStack(spacing: 20) {
            StepTitle(title: "What do you want in your notch?", subtitle: "Turn on what you'll use. Everything is on to start.")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                Feature(icon: "music.note", color: .pink, title: "Music",
                        detail: "Song, cover and controls", isOn: $settings.data.showNowPlaying)
                Feature(icon: "quote.bubble.fill", color: .purple, title: "Lyrics",
                        detail: "Words that follow the song", isOn: $settings.data.showLyrics)
                Feature(icon: "timer", color: .orange, title: "Focus timer",
                        detail: "Work in focused blocks", isOn: $settings.data.showFocusTab)
                Feature(icon: "tray.full.fill", color: .blue, title: "Shelf",
                        detail: "Drop files on the notch", isOn: $settings.data.showShelfTab)
                Feature(icon: "doc.on.clipboard.fill", color: .teal, title: "Clipboard",
                        detail: "Things you copied", isOn: $settings.data.showClipboardTab)
                Feature(icon: "archivebox.fill", color: .indigo, title: "Corner stash",
                        detail: "A file pocket, top-left corner", isOn: $settings.data.cornerStash)
                Feature(icon: "bolt.fill", color: .green, title: "Charging",
                        detail: "A glow when you plug in", isOn: $settings.data.chargingActivity)
                Feature(icon: "camera.viewfinder", color: .gray, title: "Screenshots",
                        detail: "Preview and copy right away", isOn: $settings.data.screenshotsEnabled)
            }
            Spacer(minLength: 0)
        }
    }
}

private struct Feature: View {
    let icon: String
    let color: Color
    let title: String
    let detail: String
    @Binding var isOn: Bool

    var body: some View {
        Button { isOn.toggle() } label: {
            HStack(spacing: 11) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(RoundedRectangle(cornerRadius: 8).fill(isOn ? color : Color.secondary.opacity(0.4)))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18)).foregroundStyle(isOn ? Color.accentColor : Color.secondary.opacity(0.5))
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.secondary.opacity(isOn ? 0.1 : 0.04)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.15), value: isOn)
    }
}

// Step 4: how it opens.
private struct OpeningStep: View {
    @ObservedObject var settings: Settings

    var body: some View {
        VStack(spacing: 22) {
            StepTitle(title: "How should it open?", subtitle: "Pick what feels natural. You can always use the keyboard too.")
            HStack(spacing: 14) {
                Choice(icon: "cursorarrow.rays", title: "Hover", detail: "Rest the pointer on the notch",
                       selected: settings.data.openMode == .hover) { settings.data.openMode = .hover }
                Choice(icon: "cursorarrow.click.2", title: "Click", detail: "Click the notch to open",
                       selected: settings.data.openMode == .click) { settings.data.openMode = .click }
            }
            VStack(spacing: 0) {
                Row(icon: "keyboard", title: "Keyboard shortcut",
                    detail: "Press \(settings.data.hotkeyLabel) to open it anywhere") {
                    Toggle("", isOn: $settings.data.hotkeyEnabled).labelsHidden().toggleStyle(.switch)
                }
                Divider().padding(.leading, 46)
                Row(icon: "power", title: "Open at login", detail: "Start Macustomize when you log in") {
                    Toggle("", isOn: Binding(get: { settings.launchAtLogin }, set: { settings.setLaunchAtLogin($0) }))
                        .labelsHidden().toggleStyle(.switch)
                }
                if let cloud = settings.cloud {
                    Divider().padding(.leading, 46)
                    CloudRow(cloud: cloud)
                }
            }
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color.secondary.opacity(0.07)))
            Spacer(minLength: 0)
        }
    }
}

private struct CloudRow: View {
    @ObservedObject var cloud: CloudSync
    var body: some View {
        Row(icon: "icloud", title: "Sync with iCloud", detail: "The same setup on all your Macs") {
            Toggle("", isOn: $cloud.enabled).labelsHidden().toggleStyle(.switch)
        }
    }
}

private struct Row<Trailing: View>: View {
    let icon: String
    let title: String
    let detail: String
    @ViewBuilder let trailing: () -> Trailing
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 15)).foregroundStyle(Color.accentColor).frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            Spacer()
            trailing()
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
    }
}

private struct Choice: View {
    let icon: String
    let title: String
    let detail: String
    let selected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 26)).foregroundStyle(selected ? Color.accentColor : .secondary)
                Text(title).font(.headline)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 18)
            .background(RoundedRectangle(cornerRadius: 16).fill(Color.secondary.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: 16)
                .strokeBorder(selected ? Color.accentColor : Color.secondary.opacity(0.2), lineWidth: selected ? 2.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// Step 5: try it.
private struct TryStep: View {
    @ObservedObject var settings: Settings
    let tried: Bool

    var body: some View {
        VStack(spacing: 22) {
            ZStack {
                Circle().fill(tried ? Color.green.opacity(0.15) : Color.accentColor.opacity(0.12)).frame(width: 110, height: 110)
                Image(systemName: tried ? "checkmark" : (settings.data.openMode == .hover ? "cursorarrow.rays" : "cursorarrow.click.2"))
                    .font(.system(size: 42, weight: .semibold))
                    .foregroundStyle(tried ? Color.green : Color.accentColor)
                    .contentTransition(.symbolEffect(.replace))
            }
            StepTitle(title: tried ? "You've got it!" : "Now try it",
                      subtitle: tried
                        ? "That's your island. Here's what else you can do:"
                        : (settings.data.openMode == .hover
                            ? "Move your pointer up to the notch at the top of your screen."
                            : "Click the notch at the top of your screen."))
            VStack(alignment: .leading, spacing: 12) {
                Tip(icon: "play.circle", text: "Play a song in Spotify or Music, or a YouTube video, to see it in the notch.")
                Tip(icon: "arrow.down.doc", text: "Drag a file onto the notch to keep it on the shelf.")
                Tip(icon: "slider.horizontal.3", text: "Click the menu bar icon for Settings, or to see this guide again.")
            }
            .opacity(tried ? 1 : 0.75)
            Spacer(minLength: 0)
        }
    }
}
