import AppKit
import CoreAudio
import SwiftUI

/// The key that wakes the trackpad's edges while you hold it.
enum EdgeKey: String, Codable, CaseIterable {
    case leftCommand, rightCommand, rightOption, fn
    var code: CGKeyCode { switch self { case .leftCommand: return 55; case .rightCommand: return 54; case .rightOption: return 61; case .fn: return 63 } }
    /// The same key as a bit in the modifier flags (left and right have their own).
    var flag: UInt64 { switch self { case .leftCommand: return 0x08; case .rightCommand: return 0x10; case .rightOption: return 0x40; case .fn: return 0x80_0000 } }
    var title: String { switch self { case .leftCommand: return "Left ⌘"; case .rightCommand: return "Right ⌘"; case .rightOption: return "Right ⌥"; case .fn: return "fn / 🌐" } }
}

/// What a button along the trackpad's top edge does.
enum EdgeAction: String, Codable, CaseIterable, Identifiable {
    case playPause, next, previous, mute, screenshot, missionControl, island, focus, none
    var id: String { rawValue }
    var title: String {
        switch self {
        case .playPause: return "Play / pause"
        case .next: return "Next song"
        case .previous: return "Previous song"
        case .mute: return "Mute"
        case .screenshot: return "Screenshot"
        case .missionControl: return "Mission Control"
        case .island: return "Open the island"
        case .focus: return "Start / pause focus"
        case .none: return "Nothing"
        }
    }
    var icon: String {
        switch self {
        case .playPause: return "playpause.fill"
        case .next: return "forward.fill"
        case .previous: return "backward.fill"
        case .mute: return "speaker.slash.fill"
        case .screenshot: return "camera.fill"
        case .missionControl: return "rectangle.3.group.fill"
        case .island: return "macwindow"
        case .focus: return "timer"
        case .none: return "minus"
        }
    }
}

/// What the notch shows while an edge is in use.
enum EdgeHUD: Equatable {
    case brightness(Int), volume(Int) // percent
    case unavailable(String)
    case buttons([EdgeAction], selected: Int)
}

// MARK: - Trackpad touches

/// Raw finger positions from the trackpad (MultitouchSupport, a private Apple framework). It runs only
/// while the key is held, so normal trackpad use never wakes the app. No permission needed.
private enum Touchpad {
    struct Finger { let id: Int32; let x: Float; let y: Float; var landing = false } // 0...1 from the bottom-left corner

    private typealias Frame = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Void
    private typealias Create = @convention(c) () -> Unmanaged<CFArray>?
    private typealias Register = @convention(c) (AnyObject, Frame) -> Void
    private typealias Start = @convention(c) (AnyObject, Int32) -> Int32
    private typealias Stop = @convention(c) (AnyObject) -> Int32

    private static let lib = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW)
    private static func symbol<T>(_ name: String, _ type: T.Type) -> T? {
        guard let lib, let p = dlsym(lib, name) else { return nil }
        return unsafeBitCast(p, to: type)
    }

    nonisolated(unsafe) static var onFrame: (@Sendable ([Finger]) -> Void)?
    nonisolated(unsafe) private static var running: [AnyObject] = []
    /// Stopped ones are kept until the next start: a last frame may still be on its way.
    nonisolated(unsafe) private static var stopped: [AnyObject] = []
    private static let fingerSize = 96 // bytes per finger in a frame

    static func start() {
        guard running.isEmpty,
              let create = symbol("MTDeviceCreateList", Create.self),
              let register = symbol("MTRegisterContactFrameCallback", Register.self),
              let begin = symbol("MTDeviceStart", Start.self),
              let list = create()?.takeRetainedValue() as [AnyObject]? else { return }
        for d in list {
            register(d) { _, data, count, _, _ in
                var fingers: [Finger] = []
                if let data {
                    for i in 0..<Int(count) {
                        let f = data + i * Touchpad.fingerSize
                        let state = f.load(fromByteOffset: 20, as: Int32.self)
                        guard state == 3 || state == 4 else { continue } // landing or touching (not hovering or lifting)
                        fingers.append(Finger(id: f.load(fromByteOffset: 16, as: Int32.self),
                                              x: f.load(fromByteOffset: 32, as: Float.self),
                                              y: f.load(fromByteOffset: 36, as: Float.self),
                                              landing: state == 3))
                    }
                }
                Touchpad.onFrame?(fingers)
            }
            _ = begin(d, 0)
        }
        running = list
    }

    static func stop() {
        if let end = symbol("MTDeviceStop", Stop.self) { for d in running { _ = end(d) } }
        stopped = running
        running = []
    }
}

// MARK: - Brightness and volume

enum ScreenBrightness {
    private static let lib = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
    private typealias Get = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (UInt32, Float) -> Int32

    private static var display: CGDirectDisplayID {
        var ids = [CGDirectDisplayID](repeating: 0, count: 8), n: UInt32 = 0
        CGGetActiveDisplayList(8, &ids, &n)
        return ids.prefix(Int(n)).first { CGDisplayIsBuiltin($0) != 0 } ?? CGMainDisplayID()
    }

    static func get() -> Float? {
        guard let lib, let p = dlsym(lib, "DisplayServicesGetBrightness") else { return nil }
        var v: Float = 0
        return unsafeBitCast(p, to: Get.self)(display, &v) == 0 ? v : nil
    }

    static func set(_ v: Float) {
        guard let lib, let p = dlsym(lib, "DisplayServicesSetBrightness") else { return }
        _ = unsafeBitCast(p, to: Set.self)(display, max(0, min(1, v)))
    }
}

enum SystemVolume {
    private static func address(_ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> AudioObjectPropertyAddress {
        .init(mSelector: s, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
    private static let volume = AudioObjectPropertySelector(0x766D_7663) // 'vmvc', the volume the keyboard keys change

    private static var output: AudioObjectID? {
        var a = address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
        var id = AudioObjectID(0), size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id) == noErr, id != 0 else { return nil }
        return id
    }

    /// nil if this output has no volume of its own (some HDMI screens).
    static func get() -> Float? {
        guard let id = output else { return nil }
        var a = address(volume, kAudioDevicePropertyScopeOutput)
        var can = DarwinBoolean(false)
        guard AudioObjectHasProperty(id, &a), AudioObjectIsPropertySettable(id, &a, &can) == noErr, can.boolValue else { return nil }
        var v: Float32 = 0, size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr ? v : nil
    }

    static func set(_ v: Float) {
        guard let id = output else { return }
        var a = address(volume, kAudioDevicePropertyScopeOutput)
        var x = Float32(max(0, min(1, v)))
        AudioObjectSetPropertyData(id, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &x)
        if x > 0, muted { setMuted(false) }
    }

    static var muted: Bool {
        guard let id = output else { return false }
        var a = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)
        var v: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr && v != 0
    }

    static func setMuted(_ on: Bool) {
        guard let id = output else { return }
        var a = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)
        var v: UInt32 = on ? 1 : 0
        AudioObjectSetPropertyData(id, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &v)
    }
}

// MARK: - The edges

/// Hold a key and the trackpad's edges become controls: slide the left edge for brightness, the right
/// edge for volume, tap the top edge for three buttons you choose. Let go and it's a normal trackpad.
@MainActor
final class TrackpadEdges {
    var show: ((EdgeHUD?) -> Void)?
    var perform: ((EdgeAction) -> Void)?
    var actions: [EdgeAction] = []
    var haptics = true
    var key = EdgeKey.rightCommand { didSet { if key != oldValue { release() } } }

    private enum Use {
        case slider(brightness: Bool, from: Float, value: Float?, moving: Bool)
        case buttons(selected: Int, since: Date)
        case ignored // a finger that landed in the middle, or slid off a button
    }

    /// How much of the edge counts, as a share of the trackpad.
    private static let side: Float = 0.09, top: Float = 0.86

    private var poll: Timer?
    private var held = false
    private var finger: Int32?
    private var use = Use.ignored
    private var known: Set<Int32> = []
    private var firstFrame = true
    private var frozen: CGPoint?
    private var shield: NSPanel?
    private var shieldHide: DispatchWorkItem?

    func setEnabled(_ on: Bool) {
        poll?.invalidate(); poll = nil
        guard on else { release(); return }
        Touchpad.onFrame = { [weak self] fingers in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.frame(fingers) } }
        }
        // Being told about key presses needs Accessibility; asking whether one key is down doesn't.
        let t = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkKey() }
        }
        t.tolerance = 0.02
        poll = t
    }

    private func checkKey() {
        let down = CGEventSource.keyState(.combinedSessionState, key: key.code)
            || CGEventSource.flagsState(.combinedSessionState).rawValue & key.flag != 0
        guard down != held else { return }
        if down {
            held = true
            firstFrame = true
            known = []
            Touchpad.start()
        } else {
            release()
        }
    }

    private func release() {
        guard held else { return }
        held = false
        Touchpad.stop()
        endTouch()
        known = []
    }

    private func frame(_ fingers: [Touchpad.Finger]) {
        guard held else { return }
        // The trackpad only reports while it's touched, so the first report is often the finger landing.
        // One that was there before the key went down can still slide, but doesn't press a button.
        let resting = firstFrame ? Set(fingers.filter { !$0.landing }.map(\.id)) : []
        firstFrame = false
        if let id = finger {
            if let f = fingers.first(where: { $0.id == id }) { moved(f) } else { lifted() }
        }
        // A new finger on an edge; it also takes over from one that's only resting there.
        if finger == nil || idle, let f = fingers.first(where: { !known.contains($0.id) && !(resting.contains($0.id) && $0.y > Self.top) }) {
            landed(f)
        }
        known = Set(fingers.map(\.id))
    }

    /// The finger being followed is on a slider but hasn't moved yet.
    private var idle: Bool { if case .slider(_, _, _, false) = use { return true } else { return false } }

    private func landed(_ f: Touchpad.Finger) {
        if f.y > Self.top {
            guard actions.contains(where: { $0 != .none }) else { return }
            let i = min(2, max(0, Int(f.x * 3)))
            use = .buttons(selected: i, since: Date())
            show?(.buttons(actions, selected: i))
            tick()
            freezePointer()
        } else if f.x < Self.side || f.x > 1 - Self.side {
            let bright = f.x < Self.side
            use = .slider(brightness: bright, from: f.y, value: bright ? ScreenBrightness.get() : SystemVolume.get(), moving: false)
        } else {
            return
        }
        finger = f.id
    }

    private func moved(_ f: Touchpad.Finger) {
        holdPointer()
        switch use {
        case .slider(let bright, let from, let value, let moving):
            // A resting palm wobbles: only a real slide counts.
            if !moving {
                guard abs(f.y - from) > 0.02 else { return }
                if frozen == nil { freezePointer() }
                guard let value else {
                    show?(.unavailable(bright ? "This display can't be dimmed" : "This output has no volume control"))
                    return
                }
                use = .slider(brightness: bright, from: f.y, value: value, moving: true)
                show?(bright ? .brightness(Int((value * 100).rounded())) : .volume(Int((value * 100).rounded())))
                return
            }
            guard let value else { return }
            let new = max(0, min(1, value + (f.y - from) * 1.25))
            guard Int((new * 100).rounded()) != Int((value * 100).rounded()) || new == 0 || new == 1 else { return }
            use = .slider(brightness: bright, from: f.y, value: new, moving: true)
            guard new != value else { return }
            if bright { ScreenBrightness.set(new) } else { SystemVolume.set(new) }
            if new == 0 || new == 1 { tick() }
            show?(bright ? .brightness(Int((new * 100).rounded())) : .volume(Int((new * 100).rounded())))
        case .buttons(let selected, let since):
            if f.y < Self.top - 0.12 { // slid off the buttons: cancel
                use = .ignored
                show?(nil)
                return
            }
            let i = min(2, max(0, Int(f.x * 3)))
            if i != selected {
                use = .buttons(selected: i, since: since)
                show?(.buttons(actions, selected: i))
                tick()
            }
        case .ignored:
            break
        }
    }

    private func lifted() {
        if case .buttons(let i, _) = use, actions.indices.contains(i), actions[i] != .none { perform?(actions[i]) }
        endTouch()
    }

    private func endTouch() {
        guard finger != nil else { return }
        finger = nil
        use = .ignored
        show?(nil)
        thawPointer()
    }

    private func tick() {
        if haptics { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
    }

    // MARK: The pointer stays put while an edge is in use

    private func freezePointer() {
        frozen = CGEvent(source: nil)?.location
        CGAssociateMouseAndMouseCursorPosition(0)
        shieldHide?.cancel(); shieldHide = nil
        // An invisible patch under the pointer, so a tap on an edge doesn't click what's there.
        let p = shield ?? {
            let w = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 60, height: 60),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            w.isOpaque = false
            w.backgroundColor = NSColor(white: 0, alpha: 0.01) // fully clear windows let clicks through
            w.hasShadow = false
            w.level = .screenSaver
            w.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            return w
        }()
        shield = p
        let m = NSEvent.mouseLocation
        p.setFrameOrigin(NSPoint(x: m.x - 30, y: m.y - 30))
        p.orderFrontRegardless()
    }

    private func holdPointer() {
        guard let frozen, let now = CGEvent(source: nil)?.location else { return }
        if abs(now.x - frozen.x) > 1 || abs(now.y - frozen.y) > 1 { CGWarpMouseCursorPosition(frozen) }
    }

    private func thawPointer() {
        guard frozen != nil else { return }
        holdPointer()
        frozen = nil
        CGAssociateMouseAndMouseCursorPosition(1)
        // A tap's click arrives just after the finger lifts.
        let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.shield?.orderOut(nil) } }
        shieldHide = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
    }
}

// MARK: - In the notch

struct EdgeHUDView: View {
    let hud: EdgeHUD
    let notch: CGSize
    let accent: Color
    static let drop: CGFloat = 40 // how far it grows below the notch

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: notch.height)
            Group {
                switch hud {
                case .brightness(let p):
                    bar(p, low: "sun.min.fill", high: "sun.max.fill", name: "Brightness")
                case .volume(let p):
                    bar(p, low: p == 0 ? "speaker.slash.fill" : "speaker.fill", high: "speaker.wave.3.fill", name: "Volume")
                case .unavailable(let why):
                    Text(why).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                case .buttons(let actions, let selected):
                    HStack(spacing: 6) {
                        ForEach(Array(actions.enumerated()), id: \.offset) { i, a in
                            Image(systemName: a.icon)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(i == selected ? Color.black : .white.opacity(0.7))
                                .frame(maxWidth: .infinity)
                                .frame(height: 26)
                                .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(i == selected ? accent : .white.opacity(0.1)))
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(actions.indices.contains(selected) ? actions[selected].title : "")
                }
            }
            .padding(.horizontal, 16)
            .frame(height: Self.drop - 6)
            Spacer(minLength: 0)
        }
    }

    private func bar(_ percent: Int, low: String, high: String, name: String) -> some View {
        HStack(spacing: 9) {
            Image(systemName: low).frame(width: 16)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.16))
                    Capsule().fill(accent)
                        .frame(width: percent == 0 ? 0 : max(8, g.size.width * CGFloat(percent) / 100))
                        .shadow(color: accent.opacity(0.6), radius: 5)
                }
            }
            .frame(height: 8)
            Image(systemName: high).frame(width: 18)
            Text("\(percent)")
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white)
                .frame(width: 26, alignment: .trailing)
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(.white.opacity(0.65))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), \(percent) percent")
    }
}
