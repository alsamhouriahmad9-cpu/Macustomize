import AppKit
import CoreAudio
import SwiftUI

/// A key that turns the trackpad into controls, or a drawing pad, while you hold it.
enum EdgeKey: String, Codable, CaseIterable {
    case leftCommand, rightCommand, rightOption, fn
    var code: CGKeyCode { switch self { case .leftCommand: return 55; case .rightCommand: return 54; case .rightOption: return 61; case .fn: return 63 } }
    /// The same key as a bit in the modifier flags (left and right have their own).
    var flag: UInt64 { switch self { case .leftCommand: return 0x08; case .rightCommand: return 0x10; case .rightOption: return 0x40; case .fn: return 0x80_0000 } }
    var title: String { switch self { case .leftCommand: return "Left ⌘"; case .rightCommand: return "Right ⌘"; case .rightOption: return "Right ⌥"; case .fn: return "fn / 🌐" } }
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
/// edge for volume, tap the top edge for tools you choose. Let go and it's a normal trackpad.
@MainActor
final class TrackpadEdges {
    var show: ((EdgeHUD?) -> Void)?
    var perform: ((EdgeTool) -> Void)?
    var tools: [EdgeTool] = []
    /// Tools that are switched on right now.
    var active: () -> Set<EdgeAction> = { [] }
    var haptics = true
    var key = EdgeKey.rightCommand { didSet { if key != oldValue { release() } } }
    /// Hold this one and draw anywhere on the trackpad; nil when there's nothing to draw for.
    var drawKey: EdgeKey? { didSet { if drawKey != oldValue { release(); watch() } } }
    /// The drawing so far (nil: it was only a touch), and the finished one once the key is let go.
    var drawing: (([[CGPoint]]?) -> Void)?
    var drew: (([[CGPoint]]) -> Void)?

    private enum Use {
        case slider(brightness: Bool, from: Float, value: Float?, moving: Bool)
        case buttons(selected: Int, since: Date)
        case ignored // a finger that landed in the middle, or slid off a button
    }

    /// How much of the edge counts, as a share of the trackpad.
    private static let side: Float = 0.09, top: Float = 0.86

    private var poll: Timer?
    private var edgesOn = false
    private var held = false
    private var forEdges = false, forDrawing = false // what the held key is for (it can be the same key)
    private var strokes: [[CGPoint]] = []
    private var pen: Int32?
    private var penRested = false // it was already on the trackpad, and still: maybe just a palm
    private var inked = false   // it has moved enough to be a drawing
    private var notDrawing = false // scrolling, clicking or dragging instead, until the key is let go
    private var finger: Int32?
    private var use = Use.ignored
    private var known: Set<Int32> = []
    private var firstFrame = true
    private var frozen: CGPoint?
    private var shield: NSPanel?
    private var shieldHide: DispatchWorkItem?

    func setEnabled(_ on: Bool) {
        edgesOn = on
        if !on { release() }
        watch()
    }

    /// Looks for the keys only while there's something to use them for.
    private func watch() {
        guard edgesOn || drawKey != nil else { poll?.invalidate(); poll = nil; return }
        guard poll == nil else { return }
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
        let edges = edgesOn && isDown(key), draw = drawKey.map(isDown) ?? false
        let down = held ? (forEdges && edges) || (forDrawing && draw) : edges || draw
        guard down != held else { return }
        if down {
            held = true
            forEdges = edges
            forDrawing = draw
            firstFrame = true
            known = []
            Touchpad.start()
        } else {
            release()
        }
    }

    private func isDown(_ k: EdgeKey) -> Bool {
        CGEventSource.keyState(.combinedSessionState, key: k.code)
            || CGEventSource.flagsState(.combinedSessionState).rawValue & k.flag != 0
    }

    private func release() {
        guard held else { return }
        held = false
        Touchpad.stop()
        endTouch()
        known = []
        let done = inked ? strokes : []
        strokes = []; pen = nil; inked = false; notDrawing = false
        guard !done.isEmpty else { return }
        thawPointer()
        let all = done.flatMap { $0 }
        let wide = all.map(\.x).max()! - all.map(\.x).min()!, high = all.map(\.y).max()! - all.map(\.y).min()!
        if max(wide, high) > 0.15 { drew?(done) } else { drawing?(nil) }
    }

    // MARK: Drawing

    /// Follows one finger as a pen. False if this touch isn't for drawing, so the edges may have it.
    private func sketch(_ fingers: [Touchpad.Finger]) -> Bool {
        guard !notDrawing else { return false }
        if !inked, NSEvent.pressedMouseButtons != 0 { return stopDrawing() } // a click or a drag
        let new = fingers.filter { !known.contains($0.id) }
        if penRested, strokes.first?.count == 1, new.count == 1 { pen = nil; strokes = [] }
        if let id = pen {
            if !inked, !new.isEmpty { return stopDrawing() } // a second finger: scrolling
            guard let f = fingers.first(where: { $0.id == id }) else { // lifted
                pen = nil
                if !inked { strokes = [] }
                return true
            }
            let p = Self.point(f)
            guard let last = strokes.last?.last, hypot(p.x - last.x, p.y - last.y) > 0.012 else { holdPointer(); return true }
            strokes[strokes.count - 1].append(p)
            if !inked, let start = strokes[0].first, hypot(p.x - start.x, p.y - start.y) > 0.05 {
                inked = true
                freezePointer()
                tick()
            }
            holdPointer()
            if inked { drawing?(strokes) }
            return true
        }
        if !inked, new.count > 1 { return firstFrame ? false : stopDrawing() }
        guard let f = new.first else { return inked }
        if forEdges, !inked, f.y > Self.top || f.x < Self.side || f.x > 1 - Self.side { return false }
        pen = f.id
        penRested = firstFrame && !f.landing
        strokes.append([Self.point(f)])
        return true
    }

    private func stopDrawing() -> Bool {
        notDrawing = true
        strokes = []; pen = nil
        return false
    }

    /// In trackpad heights from the top-left corner, so shapes keep their proportions.
    private static func point(_ f: Touchpad.Finger) -> CGPoint {
        CGPoint(x: CGFloat(f.x) * DoodleInk.aspect, y: CGFloat(1 - f.y))
    }

    private func frame(_ fingers: [Touchpad.Finger]) {
        guard held else { return }
        if forDrawing, finger == nil, sketch(fingers) || !forEdges {
            firstFrame = false
            known = Set(fingers.map(\.id))
            return
        }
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
            guard tools.contains(where: { $0.action != .none }) else { return }
            let i = button(at: f.x)
            use = .buttons(selected: i, since: Date())
            show?(.buttons(tools, selected: i, active: active()))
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

    private func button(at x: Float) -> Int { min(tools.count - 1, max(0, Int(x * Float(tools.count)))) }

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
            let i = button(at: f.x)
            if i != selected {
                use = .buttons(selected: i, since: since)
                show?(.buttons(tools, selected: i, active: active()))
                tick()
            }
        case .ignored:
            break
        }
    }

    private func lifted() {
        if case .buttons(let i, _) = use, tools.indices.contains(i), tools[i].action != .none { perform?(tools[i]) }
        endTouch()
    }

    private func endTouch() {
        guard finger != nil else { return }
        finger = nil
        use = .ignored
        show?(nil)
        thawPointer()
    }

    func tick() {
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
