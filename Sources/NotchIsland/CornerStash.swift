import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The corner stash: a black pocket that grows out of the top-left corner of the screen, like the
/// island grows out of the notch. It pops out when the pointer rests in the very corner, or when a
/// file is dragged near it. Files dropped in are copied to ~/Documents/Stash (originals stay put).
@MainActor
final class StashModel: ObservableObject {
    @Published var open = false
    @Published var neon = true // follows the theme
    @Published var targeted = false
    @Published var files: [URL] = []
    var topInset: CGFloat = 32

    // The little tab that shows when the pointer rests in the corner (click it to open).
    @Published var peeking = false
    var openTapped: (() -> Void)?

    static let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Stash", isDirectory: true)

    func reload() {
        let fm = FileManager.default
        let items = (try? fm.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: [.addedToDirectoryDateKey],
                                                 options: [.skipsHiddenFiles])) ?? []
        let dated = items.map { url in
            (url, (try? url.resourceValues(forKeys: [.addedToDirectoryDateKey]).addedToDirectoryDate) ?? .distantPast)
        }
        let sorted = dated.sorted { $0.1 > $1.1 }.map(\.0)
        if sorted != files { files = sorted }
    }

    func add(_ urls: [URL]) {
        let folder = Self.folder
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let fm = FileManager.default
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
            for url in urls where url.isFileURL && url.deletingLastPathComponent().standardizedFileURL != folder.standardizedFileURL {
                var dest = folder.appendingPathComponent(url.lastPathComponent)
                var n = 2
                while fm.fileExists(atPath: dest.path) {
                    let base = url.deletingPathExtension().lastPathComponent, ext = url.pathExtension
                    dest = folder.appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
                    n += 1
                }
                try? fm.copyItem(at: url, to: dest) // a copy: the original stays where it was
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.reload() } }
        }
    }

    /// Takes a file out of the stash by moving it to the Trash (so it can still be put back).
    func remove(_ url: URL) {
        NSWorkspace.shared.recycle([url]) { [weak self] _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.reload() } }
        }
    }

    /// The old Notch Monster's belly becomes the stash, so nothing it held is lost.
    static func adoptOldFolder() {
        let fm = FileManager.default
        let old = folder.deletingLastPathComponent().appendingPathComponent("Monster Belly", isDirectory: true)
        guard fm.fileExists(atPath: old.path) else { return }
        let inside = (try? fm.contentsOfDirectory(atPath: old.path).filter { !$0.hasPrefix(".") }) ?? []
        if !fm.fileExists(atPath: folder.path) {
            try? fm.moveItem(at: old, to: folder)
        } else if inside.isEmpty {
            try? fm.removeItem(at: old) // an empty folder, nothing to keep
        }
    }
}

@MainActor
final class CornerStash {
    static let openSize = NSSize(width: 320, height: 250)

    let model = StashModel()
    private let panel: NSPanel
    private var monitors: [Any] = []
    private var enabled = false
    private var dragStartCount = 0
    private var dragFromStash = false
    /// A file is being dragged out of the stash: stay open until it's let go (closing would cancel the drag).
    private var draggingOut: Bool { dragFromStash && NSEvent.pressedMouseButtons != 0 }
    private var dwell: DispatchWorkItem?
    private var pointerPoll: Timer?
    private var peekTimeout: DispatchWorkItem?
    private var peekSpent = false // one sad peek per visit to the corner
    private var closing: DispatchWorkItem?
    private var folderWatch: DispatchSourceFileSystemObject?

    init(level: NSWindow.Level) {
        StashModel.adoptOldFolder()
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: Self.openSize),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = level
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        let host = FirstMouseHostingView(rootView: StashView(model: model))
        host.frame = NSRect(origin: .zero, size: Self.openSize)
        host.autoresizingMask = [.width, .height]
        let drop = StashDropView(frame: NSRect(origin: .zero, size: Self.openSize))
        drop.addSubview(host)
        drop.model = model
        panel.contentView = drop
        model.openTapped = { [weak self] in self?.setOpen(true) }
    }

    var window: NSWindow { panel }

    private var screen: NSScreen? { NSScreen.screens.first }

    func setNeon(_ on: Bool) { model.neon = on }

    func setEnabled(_ on: Bool) {
        guard on != enabled else { return }
        enabled = on
        if on {
            place()
            model.reload()
            panel.orderFrontRegardless()
            watch()
        } else {
            setOpen(false)
            monitors.forEach { NSEvent.removeMonitor($0) }
            monitors = []
            pointerPoll?.invalidate(); pointerPoll = nil
            folderWatch?.cancel(); folderWatch = nil
            panel.orderOut(nil)
        }
    }

    func place() {
        guard let s = screen else { return }
        let f = s.frame
        model.topInset = max(24, s.safeAreaInsets.top)
        panel.setFrame(NSRect(x: f.minX, y: f.maxY - Self.openSize.height,
                              width: Self.openSize.width, height: Self.openSize.height), display: false)
    }

    private func watch() {
        // Not every mouse move on screen (that woke the app 60–120 times a second while you used the
        // mouse): presses and drags come as events, the pointer itself is checked 10 times a second.
        let kinds: NSEvent.EventTypeMask = [.leftMouseDragged, .leftMouseDown, .leftMouseUp]
        let poll = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.handle(.mouseMoved) }
        }
        poll.tolerance = 0.04
        pointerPoll = poll
        if let g = NSEvent.addGlobalMonitorForEvents(matching: kinds, handler: { [weak self] e in
            let type = e.type
            MainActor.assumeIsolated { self?.handle(type) }
        }) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: kinds, handler: { [weak self] e in
            let type = e.type
            MainActor.assumeIsolated { self?.handle(type) }
            return e
        }) { monitors.append(l) }
        // Keep the list right if files are added or removed in Finder.
        try? FileManager.default.createDirectory(at: StashModel.folder, withIntermediateDirectories: true)
        let fd = open(StashModel.folder.path, O_EVTONLY)
        if fd >= 0 {
            let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
            src.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.model.reload() } }
            src.setCancelHandler { close(fd) }
            src.resume()
            folderWatch = src
        }
    }

    private func handle(_ type: NSEvent.EventType) {
        guard enabled, let s = screen else { return }
        let p = NSEvent.mouseLocation
        let f = s.frame
        let fromLeft = p.x - f.minX, fromTop = f.maxY - p.y

        // While no button is held near the corner, note the drag clipboard as it is. Then only a drag
        // that really starts during this press counts, not a menu or window drag (the clipboard
        // keeps saying "file" long after the last file drag, and menu bar presses never reach us).
        if NSEvent.pressedMouseButtons == 0, fromLeft < 260, fromTop < 260 {
            dragStartCount = NSPasteboard(name: .drag).changeCount
        }
        if type == .leftMouseDown {
            dragStartCount = NSPasteboard(name: .drag).changeCount
            dragFromStash = model.open && panelRect(margin: 0).contains(p) // dragging a file back out
            return
        }
        if type == .leftMouseDragged, !dragFromStash, !model.open, fromLeft < 220, fromTop < 220 {
            // A file dragged near the corner: open right away so it can be dropped.
            let pb = NSPasteboard(name: .drag)
            if pb.changeCount != dragStartCount, pb.types?.contains(.fileURL) == true {
                setOpen(true)
                return
            }
        }
        if type == .leftMouseUp {
            if model.open && !panelRect(margin: 0).contains(p) { scheduleClose() }
            return
        }

        if !model.open {
            if type == .leftMouseDragged {
                // A file dragged near the corner: open right away so it can be dropped.
                return
            }
            // Moving away from the tab puts it away again.
            if model.peeking {
                let size = StashView.peekSize(topInset: model.topInset)
                let r = NSRect(x: f.minX, y: f.maxY - size.height, width: size.width, height: size.height).insetBy(dx: -20, dy: -20)
                if !r.contains(p) { endPeek() }
            }
            // Leaving the corner area lets it peek again next time.
            if fromLeft > 60 || fromTop > 60 { peekSpent = false }
            // Resting in the very corner (a short wait, so a quick flick to the Apple menu doesn't trigger it):
            // with no file, only the small Stash tab shows; a click on it opens the stash.
            if fromLeft <= 3, fromTop <= 3, !model.peeking, !peekSpent {
                if dwell == nil {
                    let w = DispatchWorkItem { [weak self] in
                        MainActor.assumeIsolated {
                            guard let self else { return }
                            self.dwell = nil
                            let q = NSEvent.mouseLocation
                            if q.x - f.minX <= 12, f.maxY - q.y <= 12 { self.peek() }
                        }
                    }
                    dwell = w
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: w)
                }
            } else {
                dwell?.cancel(); dwell = nil
            }
            return
        }

        // Open: close once the pointer leaves it (but not while a drop is hovering over it).
        if panelRect(margin: 6).contains(p) || model.targeted {
            closing?.cancel(); closing = nil
        } else if (NSEvent.pressedMouseButtons == 0 || type == .leftMouseDragged) && !draggingOut {
            scheduleClose()
        }
    }

    private func panelRect(margin: CGFloat) -> NSRect {
        panel.frame.insetBy(dx: -margin, dy: -margin)
    }

    private func scheduleClose() {
        guard closing == nil else { return }
        let w = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.closing = nil
                if self.draggingOut { self.scheduleClose(); return } // stay until the file is let go
                if !self.panelRect(margin: 6).contains(NSEvent.mouseLocation), !self.model.targeted { self.setOpen(false) }
            }
        }
        closing = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06, execute: w)
    }

    /// Shows the little Stash tab; it stays until you click it (opens the stash) or move away.
    private func peek() {
        guard !model.open, !model.peeking else { return }
        peekSpent = true
        panel.ignoresMouseEvents = false // so it can be clicked
        withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) { model.peeking = true }
        // Not clicked within 2 seconds: put the tab away again.
        peekTimeout?.cancel()
        let w = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.peekTimeout = nil; self?.endPeek() }
        }
        peekTimeout = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: w)
    }

    private func endPeek() {
        peekTimeout?.cancel(); peekTimeout = nil
        guard model.peeking else { return }
        withAnimation(.spring(response: 0.34, dampingFraction: 1)) { model.peeking = false }
        if !model.open { panel.ignoresMouseEvents = true }
    }

    func setOpen(_ on: Bool) {
        if on { peekTimeout?.cancel(); peekTimeout = nil }
        if on, model.peeking {
                model.peeking = false
        }
        guard on != model.open else { return }
        if on { model.reload() }
        panel.ignoresMouseEvents = !on
        // Opens with a little spring; closes with a smooth glide back into the corner (no bounce).
        withAnimation(on ? .spring(response: 0.38, dampingFraction: 0.72) : .spring(response: 0.34, dampingFraction: 1)) { model.open = on }
    }
}

/// Takes the drops (an AppKit drop target: dependable in a panel that only takes the mouse while open).
final class StashDropView: NSView {
    weak var model: StashModel?

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setTargeted(_ on: Bool) {
        MainActor.assumeIsolated {
            guard let model, model.targeted != on else { return }
            withAnimation(.easeOut(duration: 0.15)) { model.targeted = on }
        }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if sender.draggingSource != nil { return [] } // a file dragged out of the stash itself
        setTargeted(true)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { sender.draggingSource != nil ? [] : .copy }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        setTargeted(false)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                         options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        setTargeted(false)
        guard !urls.isEmpty else { return false }
        MainActor.assumeIsolated { model?.add(urls) }
        return true
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) { setTargeted(false) }
}

// MARK: - The view

struct StashView: View {
    @ObservedObject var model: StashModel

    static func peekSize(topInset: CGFloat) -> NSSize { NSSize(width: 96, height: topInset + 44) }

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 4)

    var body: some View {
        let peekSize = Self.peekSize(topInset: model.topInset)
        let size = model.open ? CornerStash.openSize : model.peeking ? peekSize : NSSize(width: 14, height: 14)
        let radius: CGFloat = model.open ? 26 : model.peeking ? 22 : 7
        ZStack(alignment: .topLeading) {
            UnevenRoundedRectangle(bottomTrailingRadius: radius, style: .continuous)
                .fill(Color.black)
                .overlay(
                    UnevenRoundedRectangle(bottomTrailingRadius: radius, style: .continuous)
                        .strokeBorder(model.targeted ? Color.accentColor : Color.white.opacity(0.08), lineWidth: model.targeted ? 2 : 1)
                )
                .overlay {
                    if model.neon && !model.targeted {
                        EdgeAura(shape: UnevenRoundedRectangle(bottomTrailingRadius: radius, style: .continuous), colors: Color.neonTrio, strength: 0.9)
                    }
                }
            if model.open {
                content
                    .transition(.opacity.combined(with: .scale(scale: 0.8, anchor: .topLeading)))
            } else if model.peeking {
                VStack(spacing: 3) {
                    Image(systemName: "tray.full.fill").font(.system(size: 17))
                    Text(model.files.isEmpty ? "Stash" : "Stash · \(model.files.count)")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(.white.opacity(0.85))
                .padding(.top, model.topInset - 2)
                .frame(width: peekSize.width, height: peekSize.height)
                    .contentShape(Rectangle())
                    .onTapGesture { model.openTapped?() }
                    .help("Click to open the stash")
                    .transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipShape(UnevenRoundedRectangle(bottomTrailingRadius: radius, style: .continuous))
        .opacity(model.open || model.peeking ? 1 : 0)
        .frame(width: CornerStash.openSize.width, height: CornerStash.openSize.height, alignment: .topLeading)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "tray.full.fill").foregroundStyle(.white.opacity(0.85))
                Text("Stash").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                Text(model.files.isEmpty ? "" : "\(model.files.count)")
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.45))
                Spacer()
                Button {
                    try? FileManager.default.createDirectory(at: StashModel.folder, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(StashModel.folder)
                } label: {
                    Image(systemName: "folder").font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.7))
                }
                .buttonStyle(.plain)
                .help("Open in Finder")
            }
            .padding(.top, max(8, model.topInset - 22))
            .padding(.leading, 6)

            if model.files.isEmpty || model.targeted {
                dropArea
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(model.files, id: \.self) { url in FileTile(url: url, model: model) }
                    }
                    .padding(.top, 6) // room for the × buttons, which sit a little above the icons
                    .padding(.bottom, 6)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
    }

    private var dropArea: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            .foregroundStyle(model.targeted ? Color.accentColor : Color.white.opacity(0.25))
            .overlay(
                VStack(spacing: 6) {
                    Image(systemName: model.targeted ? "arrow.down.circle.fill" : "arrow.down.doc")
                        .font(.system(size: 22, weight: .medium))
                    Text(model.targeted ? "Drop to stash" : "Drag files here to keep them")
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(model.targeted ? Color.accentColor : Color.white.opacity(0.5))
            )
    }
}

private struct FileTile: View {
    let url: URL
    @ObservedObject var model: StashModel

    var body: some View {
        VStack(spacing: 3) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .interpolation(.high)
                .frame(width: 38, height: 38)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .topTrailing) {
                    // One click to the Trash (it can still be put back from there).
                    Button { withAnimation(.easeOut(duration: 0.2)) { model.remove(url) } } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 7, weight: .heavy))
                            .foregroundStyle(.white.opacity(0.85))
                            .frame(width: 15, height: 15)
                            .background(Circle().fill(Color(white: 0.28)))
                            .overlay(Circle().strokeBorder(Color.black, lineWidth: 1))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Move to Trash")
                    .offset(x: -2, y: -2)
                }
            Text(url.lastPathComponent)
                .font(.system(size: 9.5))
                .foregroundStyle(.white.opacity(0.8))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .help(url.lastPathComponent)
        // Drag it out to put it anywhere (Finder moves it out of the stash; apps get a copy).
        .onDrag {
            let item = NSItemProvider(object: url as NSURL)
            item.suggestedName = url.lastPathComponent
            return item
        }
        .onTapGesture { NSWorkspace.shared.open(url) }
        .contextMenu {
            Button("Open") { NSWorkspace.shared.open(url) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Divider()
            Button("Move to Trash") { model.remove(url) }
        }
    }
}
