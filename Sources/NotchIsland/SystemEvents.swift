import AppKit
import IOBluetooth
import SwiftUI

/// Tells you when a Bluetooth device (AirPods, headphones, a mouse) connects or disconnects.
@MainActor
final class BluetoothMonitor: NSObject {
    var onChange: ((String, Bool, String) -> Void)? // name, connected, SF Symbol
    private var connectNote: IOBluetoothUserNotification?
    private var started = Date()
    private var starting = false

    func start() {
        guard connectNote == nil, !starting else { return }
        starting = true
        // macOS's Bluetooth service can take seconds to answer the first time. Make that first
        // contact on a background thread, then sign up for notices here once it's ready.
        DispatchQueue.global(qos: .utility).async { [weak self] in
            IOBluetoothDevice.register(forConnectNotifications: Warmup.shared, selector: #selector(Warmup.ignore(_:device:)))?.unregister()
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self else { return }
                self.started = Date()
                self.connectNote = IOBluetoothDevice.register(forConnectNotifications: self, selector: #selector(self.connected(_:device:)))
            } }
        }
    }

    private final class Warmup: NSObject, @unchecked Sendable {
        static let shared = Warmup()
        @objc func ignore(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {}
    }

    @objc nonisolated private func connected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        let name = device.name ?? "Bluetooth device"
        let cls = device.deviceClassMajor, minor = device.deviceClassMinor
        MainActor.assumeIsolated {
            device.register(forDisconnectNotification: self, selector: #selector(disconnected(_:device:)))
            // Devices already connected are reported right at launch: ignore those.
            guard Date().timeIntervalSince(started) > 4 else { return }
            onChange?(name, true, Self.symbol(name: name, major: cls, minor: minor))
        }
    }

    @objc nonisolated private func disconnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        let name = device.name ?? "Bluetooth device"
        let cls = device.deviceClassMajor, minor = device.deviceClassMinor
        note.unregister()
        MainActor.assumeIsolated { onChange?(name, false, Self.symbol(name: name, major: cls, minor: minor)) }
    }

    nonisolated static func symbol(name: String, major: BluetoothDeviceClassMajor, minor: BluetoothDeviceClassMinor) -> String {
        let n = name.lowercased()
        if n.contains("airpods max") { return "airpodsmax" }
        if n.contains("airpods pro") { return "airpodspro" }
        if n.contains("airpods") { return "airpods" }
        if n.contains("beats") { return "beats.headphones" }
        if n.contains("keyboard") { return "keyboard" }
        if n.contains("mouse") { return "magicmouse.fill" }
        if n.contains("trackpad") { return "rectangle.and.hand.point.up.left.fill" }
        if major == 0x04 { return "headphones" }       // audio
        if major == 0x05 { return "keyboard" }         // peripheral
        if major == 0x02 { return "iphone" }           // phone
        return "dot.radiowaves.left.and.right"
    }
}
