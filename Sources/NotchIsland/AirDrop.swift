import Foundation

/// Notices files arriving by AirDrop: they land in Downloads, tagged as coming from AirDrop (sharingd).
@MainActor
final class AirDropWatcher {
    var onReceive: ((URL) -> Void)?
    private var source: DispatchSourceFileSystemObject?
    private var known: Set<String> = []
    private var pending: DispatchWorkItem?
    private let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
    private let io = DispatchQueue(label: "notchisland.airdrop", qos: .utility)

    func start() {
        guard source == nil else { return }
        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else { return }
        known = Set(list())
        let s = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        s.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.changed() } }
        s.setCancelHandler { close(fd) }
        s.resume()
        source = s
    }

    func stop() {
        source?.cancel()
        source = nil
    }

    private func list() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    }

    /// Waits a moment (the file may still be settling), then looks for new AirDrop files.
    private func changed() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let folder = self.folder
            let before = self.known
            self.io.async {
                let now = Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
                let fresh = now.subtracting(before)
                    .filter { !$0.hasPrefix(".") }
                    .map { folder.appendingPathComponent($0) }
                    .filter(Self.cameByAirDrop)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self.known = now
                        if let first = fresh.first { self.onReceive?(first) }
                    }
                }
            }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    /// AirDrop marks what it saves with a quarantine note naming sharingd.
    nonisolated private static func cameByAirDrop(_ url: URL) -> Bool {
        var buf = [CChar](repeating: 0, count: 512)
        let n = getxattr(url.path, "com.apple.quarantine", &buf, buf.count - 1, 0, 0)
        guard n > 0 else { return false }
        let note = String(cString: buf)
        return note.contains("sharingd") || note.localizedCaseInsensitiveContains("airdrop")
    }
}
