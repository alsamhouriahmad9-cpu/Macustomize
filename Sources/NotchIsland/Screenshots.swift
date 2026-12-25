import AppKit

/// Notices new screenshots the moment macOS saves them, by watching your screenshot folder
/// (the one set in the Screenshot app, Desktop by default). Follows the folder if you change it.
@MainActor
final class ScreenshotWatcher {
    var onNew: ((URL) -> Void)?

    private var folder: URL?
    private var source: DispatchSourceFileSystemObject?
    private var known = Set<String>()
    private var checkTimer: Timer?
    private var recheck: DispatchWorkItem?
    /// Listing a big (or iCloud-synced) Desktop can take over a second: never do it on the main thread.
    private let io = DispatchQueue(label: "notchisland.screenshots", qos: .utility)
    private var ready = false
    private var generation = 0
    private static let imageTypes: Set<String> = ["png", "jpg", "jpeg", "heic", "tiff", "pdf", "gif"]

    init() {
        watchCurrentFolder()
        // If you change the screenshot folder, follow it.
        checkTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if Self.screenshotFolder() != self.folder { self.watchCurrentFolder() }
            }
        }
    }

    static func screenshotFolder() -> URL {
        UserDefaults(suiteName: "com.apple.screencapture")?.synchronize()
        let raw = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location")
        let path = ((raw?.isEmpty == false ? raw! : "~/Desktop") as NSString).expandingTildeInPath
        var dir: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &dir), dir.boolValue {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
    }

    /// Captures the whole screen now, into your screenshot folder (where the watcher picks it up).
    /// macOS asks once for Screen Recording; false until you allow it.
    static func capture() -> Bool {
        guard CGPreflightScreenCaptureAccess() else {
            CGRequestScreenCaptureAccess()
            return false
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let file = screenshotFolder().appendingPathComponent("Screenshot \(f.string(from: Date())).png")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-m", file.path] // the main display, with the usual camera sound
        return (try? p.run()) != nil
    }

    private func watchCurrentFolder() {
        source?.cancel()
        source = nil
        let url = Self.screenshotFolder()
        folder = url
        ready = false
        generation += 1
        let gen = generation
        // Opening the folder can wait on macOS's privacy check (seconds), so do it off the main thread.
        io.async { [weak self] in
            let fd = open(url.path, O_EVTONLY)
            let names = Set(Self.list(url))
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self, self.generation == gen else { if fd >= 0 { close(fd) }; return }
                self.known = names
                self.ready = true
                guard fd >= 0 else { return }
                let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename], queue: .main)
                src.setEventHandler { [weak self] in
                    MainActor.assumeIsolated { self?.scan() }
                }
                src.setCancelHandler { close(fd) }
                src.resume()
                self.source = src
            } }
        }
    }

    nonisolated private static func list(_ url: URL) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
    }

    private func scan() {
        guard let folder, ready else { return }
        let gen = generation
        io.async { [weak self] in
            let now = Set(Self.list(folder))
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self, self.generation == gen else { return }
                self.diff(now, in: folder)
            } }
        }
    }

    private func diff(_ now: Set<String>, in folder: URL) {
        let added = now.subtracting(known)
        known = now
        var pending = false
        for name in added where !name.hasPrefix(".") {
            let url = folder.appendingPathComponent(name)
            guard Self.imageTypes.contains(url.pathExtension.lowercased()) else { continue }
            let created = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            guard Date().timeIntervalSince(created) < 30 else { continue } // a new capture, not a file moved in
            // Give macOS a moment to finish writing it.
            if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 {
                let u = url
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                    MainActor.assumeIsolated { self?.onNew?(u) }
                }
            } else {
                known.remove(name)
                pending = true
            }
        }
        if pending {
            recheck?.cancel()
            let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.scan() } }
            recheck = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
        }
    }
}
