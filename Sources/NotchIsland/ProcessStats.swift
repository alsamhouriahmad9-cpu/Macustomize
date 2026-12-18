import Foundation
import Darwin

/// Macustomize's own CPU and memory use, measured every 3 s while the island is open.
@MainActor
final class ProcessStats: ObservableObject {
    @Published private(set) var cpu: Double = 0     // percent of one core
    @Published private(set) var memoryMB: Double = 0
    private var timer: Timer?
    private var lastCPU: Double = 0
    private var lastWall = Date()

    var active = false {
        didSet {
            guard active != oldValue else { return }
            timer?.invalidate(); timer = nil
            guard active else { return }
            memoryMB = Self.footprintMB()
            // Start counting once the opening animation is over, so the first reading isn't inflated
            // by it. Until then the last steady reading stays up.
            let t = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.active else { return }
                    self.lastCPU = Self.cpuSeconds(); self.lastWall = Date()
                    let r = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
                        MainActor.assumeIsolated { self?.sample() }
                    }
                    r.tolerance = 0.3
                    self.timer = r
                }
            }
            timer = t
        }
    }

    private func sample() {
        let c = Self.cpuSeconds(), now = Date()
        let wall = now.timeIntervalSince(lastWall)
        // Only publish when the number on screen would change: each change redraws the island.
        if wall > 0 {
            let v = (max(0, (c - lastCPU) / wall * 100) * 10).rounded() / 10
            if v != cpu { cpu = v }
        }
        lastCPU = c; lastWall = now
        let m = Self.footprintMB().rounded()
        if m != memoryMB { memoryMB = m }
    }

    /// Total CPU time used by the app so far (all threads).
    private static func cpuSeconds() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
    }

    /// Memory as Activity Monitor shows it ("Memory" column = physical footprint).
    private static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let r = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return r == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }
}
