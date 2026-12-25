import AppKit
import CoreAudio
import IOKit.pwr_mgt
import SwiftUI
import Vision

/// What a button along the trackpad's top edge does.
enum EdgeAction: String, Codable, CaseIterable, Identifiable {
    case copyText, area, screenshot, record, color, audioOutput, awake, darkMode, lock, app, shortcut, none
    var id: String { rawValue }

    /// A tool from a newer or older version (synced from another Mac) becomes "Nothing" instead of an error.
    init(from decoder: Decoder) throws {
        self = EdgeAction(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .none
    }

    var title: String {
        switch self {
        case .copyText: return "Copy text from screen"
        case .area: return "Screenshot an area"
        case .screenshot: return "Screenshot everything"
        case .record: return "Record the screen"
        case .color: return "Pick a color"
        case .audioOutput: return "Switch speakers"
        case .awake: return "Keep the Mac awake"
        case .darkMode: return "Light or dark mode"
        case .lock: return "Lock the screen"
        case .app: return "Open an app"
        case .shortcut: return "Run a shortcut"
        case .none: return "Nothing"
        }
    }

    var icon: String {
        switch self {
        case .copyText: return "text.viewfinder"
        case .area: return "crop"
        case .screenshot: return "camera.fill"
        case .record: return "record.circle"
        case .color: return "eyedropper.halffull"
        case .audioOutput: return "hifispeaker.fill"
        case .awake: return "cup.and.saucer.fill"
        case .darkMode: return "circle.lefthalf.filled"
        case .lock: return "lock.fill"
        case .app: return "app.fill"
        case .shortcut: return "bolt.fill"
        case .none: return "circle.dotted"
        }
    }

    /// Two colors that light the tool up.
    var colors: [Color] {
        switch self {
        case .copyText: return [Color(red: 0.25, green: 0.9, blue: 1), Color(red: 0.25, green: 0.45, blue: 1)]
        case .area: return [Color(red: 0.4, green: 0.65, blue: 1), Color(red: 0.55, green: 0.3, blue: 1)]
        case .screenshot: return [Color(red: 0.8, green: 0.5, blue: 1), Color(red: 0.5, green: 0.25, blue: 1)]
        case .record: return [Color(red: 1, green: 0.45, blue: 0.5), Color(red: 1, green: 0.1, blue: 0.35)]
        case .color: return [Color(red: 1, green: 0.7, blue: 0.3), Color(red: 1, green: 0.3, blue: 0.6)]
        case .audioOutput: return [Color(red: 0.3, green: 1, blue: 0.8), Color(red: 0.1, green: 0.6, blue: 0.9)]
        case .awake: return [Color(red: 1, green: 0.8, blue: 0.4), Color(red: 1, green: 0.45, blue: 0.2)]
        case .darkMode: return [Color(red: 0.7, green: 0.75, blue: 1), Color(red: 0.35, green: 0.35, blue: 0.85)]
        case .lock: return [Color(red: 0.6, green: 1, blue: 0.6), Color(red: 0.1, green: 0.75, blue: 0.5)]
        case .app: return [Color(red: 0.6, green: 0.9, blue: 1), Color(red: 0.4, green: 0.5, blue: 1)]
        case .shortcut: return [Color(red: 1, green: 0.55, blue: 0.85), Color(red: 0.6, green: 0.3, blue: 1)]
        case .none: return [.white.opacity(0.3), .white.opacity(0.15)]
        }
    }
}

/// An app's icon in its own colors, read once. (The system's version comes tinted when the Mac's icon style is.)
@MainActor
enum AppIcon {
    private static var known: [String: NSImage] = [:]
    static func of(_ url: URL) -> NSImage {
        if let i = known[url.path] { return i }
        let name = Bundle(url: url)?.object(forInfoDictionaryKey: "CFBundleIconFile") as? String ?? ""
        let file = url.appendingPathComponent("Contents/Resources/" + (name.hasSuffix(".icns") ? name : name + ".icns"))
        let i = NSImage(contentsOf: file) ?? NSWorkspace.shared.icon(forFile: url.path)
        known[url.path] = i
        return i
    }
}

/// A button and, for "Open an app" and "Run a shortcut", which one.
struct EdgeTool: Codable, Equatable {
    var action: EdgeAction
    var target = "" // the app's path or the shortcut's name

    var title: String {
        guard !target.isEmpty else { return action.title }
        switch action {
        case .app: return "Open " + ((target as NSString).lastPathComponent as NSString).deletingPathExtension
        case .shortcut: return target
        default: return action.title
        }
    }
    @MainActor var appIcon: NSImage? { action == .app && !target.isEmpty ? AppIcon.of(URL(fileURLWithPath: target)) : nil }

    static let standard: [EdgeTool] = [.init(action: .copyText), .init(action: .area), .init(action: .record),
                                       .init(action: .color), .init(action: .screenshot)]
}

/// Does the work behind the buttons and says what happened in the notch.
@MainActor
final class EdgeToolRunner {
    /// A short message in the notch: icon, color, title, second line.
    var say: ((String, Color, String, String) -> Void)?
    /// Set while the screen is being recorded.
    var recordingChanged: ((Date?) -> Void)?

    /// The folder chosen in Settings, if any.
    var recordingFolder = ""
    private var recorder: Process?

    /// The chosen folder, else "Screen Recordings" on the Desktop if there is one, else with the screenshots.
    static func folder(for chosen: String) -> URL {
        let desktop = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop/Screen Recordings", isDirectory: true)
        for url in [chosen.isEmpty ? nil : URL(fileURLWithPath: chosen, isDirectory: true), desktop].compactMap({ $0 }) {
            var dir: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &dir), dir.boolValue { return url }
        }
        return ScreenshotWatcher.screenshotFolder()
    }
    private var awake: IOPMAssertionID?
    private var sampler: NSColorSampler?

    /// Tools that are on right now, so their button can show it.
    var active: Set<EdgeAction> {
        var s = Set<EdgeAction>()
        if recorder != nil { s.insert(.record) }
        if awake != nil { s.insert(.awake) }
        return s
    }

    func run(_ tool: EdgeTool) {
        switch tool.action {
        case .copyText: copyText()
        case .area: if allowed() { capture(["-i", newFile("Screenshot", "png").path]) }
        case .screenshot: if allowed() { capture(["-m", newFile("Screenshot", "png").path]) }
        case .record: recorder == nil ? startRecording() : stopRecording()
        case .color: pickColor()
        case .audioOutput: nextOutput()
        case .awake: toggleAwake()
        case .darkMode: toggleDarkMode()
        case .lock: lock()
        case .app:
            guard !tool.target.isEmpty else { say?("app.fill", .orange, "No app chosen", "Pick one in Settings › Tools"); return }
            NSWorkspace.shared.open(URL(fileURLWithPath: tool.target))
        case .shortcut:
            guard !tool.target.isEmpty else { say?("bolt.fill", .orange, "No shortcut chosen", "Type its name in Settings › Tools"); return }
            ShortcutsRunner.run(tool.target)
            say?("bolt.fill", .purple, tool.target, "Running")
        case .none: break
        }
    }

    // MARK: Screen

    /// macOS asks once for Screen Recording; false until you allow it.
    private func allowed() -> Bool {
        if CGPreflightScreenCaptureAccess() { return true }
        CGRequestScreenCaptureAccess()
        say?("camera.fill", .orange, "Allow Screen Recording", "Then reopen Macustomize")
        return false
    }

    private func newFile(_ kind: String, _ type: String) -> URL {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return ScreenshotWatcher.screenshotFolder().appendingPathComponent("\(kind) \(f.string(from: Date())).\(type)")
    }

    @discardableResult
    private func capture(_ args: [String], done: (@Sendable () -> Void)? = nil) -> Process? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = args
        if let done { p.terminationHandler = { _ in done() } }
        return (try? p.run()) != nil ? p : nil
    }

    /// Drag over anything (a photo, a video, a locked PDF) and its text lands on the clipboard. A QR code gives its link.
    private func copyText() {
        guard allowed() else { return }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("macustomize-text-\(UUID().uuidString).png")
        capture(["-i", "-x", file.path]) { [weak self] in
            defer { try? FileManager.default.removeItem(at: file) }
            guard let data = try? Data(contentsOf: file) else { return } // cancelled with Esc
            let text = Self.read(data)
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let text else { self?.say?("text.viewfinder", .orange, "No text found", "Try a bigger area"); return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                self?.say?("text.viewfinder", .cyan, "Text copied", text.replacingOccurrences(of: "\n", with: " "))
            } }
        }
    }

    nonisolated static func read(_ image: Data) -> String? {
        let handler = VNImageRequestHandler(data: image)
        let codes = VNDetectBarcodesRequest()
        codes.symbologies = [.qr]
        let words = VNRecognizeTextRequest()
        words.recognitionLevel = .accurate
        words.usesLanguageCorrection = true
        words.automaticallyDetectsLanguage = true
        words.recognitionLanguages = ["en-US", "ar-SA"]
        try? handler.perform([codes, words])
        if let link = codes.results?.compactMap(\.payloadStringValue).first { return link }
        let lines = words.results?.compactMap { $0.topCandidates(1).first?.string } ?? []
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    private func startRecording() {
        guard allowed() else { return }
        let folder = Self.folder(for: recordingFolder)
        let file = folder.appendingPathComponent(newFile("Screen Recording", "mov").lastPathComponent)
        recorder = capture(["-v", "-m", file.path]) { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self else { return }
                self.recorder = nil
                self.recordingChanged?(nil)
                if FileManager.default.fileExists(atPath: file.path) {
                    self.say?("checkmark.circle.fill", .green, "Recording saved", "In \(folder.lastPathComponent)")
                } else {
                    self.say?("record.circle", .orange, "Couldn't record the screen", "")
                }
            } }
        }
        if recorder != nil { recordingChanged?(Date()) }
    }

    /// Ends the recording the way Ctrl-C would, so the movie is finished properly.
    func stopRecording() { recorder?.interrupt() }

    // MARK: Everything else

    private func pickColor() {
        let s = NSColorSampler()
        sampler = s
        s.show { [weak self] color in
            MainActor.assumeIsolated {
                self?.sampler = nil
                guard let c = color?.usingColorSpace(.sRGB) else { return }
                let hex = String(format: "#%02X%02X%02X", Int((c.redComponent * 255).rounded()),
                                 Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(hex, forType: .string)
                self?.say?("circle.fill", Color(nsColor: c), hex, "Copied")
            }
        }
    }

    private func nextOutput() {
        let all = AudioOutputs.all()
        guard all.count > 1, let now = AudioOutputs.current() else {
            say?("hifispeaker.fill", .secondary, "Only one speaker", all.first?.name ?? "")
            return
        }
        let i = all.firstIndex { $0.id == now } ?? -1
        let next = all[(i + 1) % all.count]
        AudioOutputs.select(next.id)
        say?("hifispeaker.fill", .cyan, next.name, "Sound plays here now")
    }

    private func toggleAwake() {
        if let id = awake {
            IOPMAssertionRelease(id)
            awake = nil
            say?("moon.zzz.fill", .secondary, "Sleeps as usual", "")
            return
        }
        var id = IOPMAssertionID(0)
        guard IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                          IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                          "Keep awake (Macustomize)" as CFString, &id) == kIOReturnSuccess else { return }
        awake = id
        say?("cup.and.saucer.fill", .orange, "Staying awake", "Tap again to turn off")
    }

    private func toggleDarkMode() {
        guard let lib = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW),
              let get = dlsym(lib, "SLSGetAppearanceThemeLegacy"), let set = dlsym(lib, "SLSSetAppearanceThemeLegacy") else { return }
        let dark = unsafeBitCast(get, to: (@convention(c) () -> Bool).self)()
        unsafeBitCast(set, to: (@convention(c) (Bool) -> Void).self)(!dark)
    }

    private func lock() {
        guard let lib = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_NOW),
              let f = dlsym(lib, "SACLockScreenImmediate") else { return }
        _ = unsafeBitCast(f, to: (@convention(c) () -> Int32).self)()
    }
}

/// The places sound can play: speakers, headphones, AirPods.
enum AudioOutputs {
    private static func address(_ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        .init(mSelector: s, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
    private static let system = AudioObjectID(kAudioObjectSystemObject)

    static func current() -> AudioObjectID? {
        var a = address(kAudioHardwarePropertyDefaultOutputDevice)
        var id = AudioObjectID(0), size = UInt32(MemoryLayout<AudioObjectID>.size)
        return AudioObjectGetPropertyData(system, &a, 0, nil, &size, &id) == noErr ? id : nil
    }

    static func all() -> [(id: AudioObjectID, name: String)] {
        var a = address(kAudioHardwarePropertyDevices), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            // Only real outputs you could pick in System Settings, not other apps' virtual devices.
            var can = address(kAudioDevicePropertyDeviceCanBeDefaultDevice, kAudioDevicePropertyScopeOutput)
            var ok: UInt32 = 0, n = UInt32(MemoryLayout<UInt32>.size)
            guard AudioObjectGetPropertyData(id, &can, 0, nil, &n, &ok) == noErr, ok != 0 else { return nil }
            var kind = address(kAudioDevicePropertyTransportType), t: UInt32 = 0
            n = UInt32(MemoryLayout<UInt32>.size)
            _ = AudioObjectGetPropertyData(id, &kind, 0, nil, &n, &t)
            guard t != kAudioDeviceTransportTypeVirtual, t != kAudioDeviceTransportTypeAggregate else { return nil }
            var label = address(kAudioObjectPropertyName), name: Unmanaged<CFString>?
            n = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            guard AudioObjectGetPropertyData(id, &label, 0, nil, &n, &name) == noErr, let name else { return nil }
            return (id, name.takeRetainedValue() as String)
        }
    }

    static func select(_ id: AudioObjectID) {
        var a = address(kAudioHardwarePropertyDefaultOutputDevice), v = id
        AudioObjectSetPropertyData(system, &a, 0, nil, UInt32(MemoryLayout<AudioObjectID>.size), &v)
    }
}
