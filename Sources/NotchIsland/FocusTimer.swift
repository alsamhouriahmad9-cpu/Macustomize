import Foundation
import Combine

/// A study timer: focus sessions separated by short breaks, with a long break every few sessions.
@MainActor
final class FocusTimer: ObservableObject {
    enum Phase: String {
        case focus, shortBreak, longBreak
        var isBreak: Bool { self != .focus }
        var title: String {
            switch self {
            case .focus: return "Focus"
            case .shortBreak: return "Short break"
            case .longBreak: return "Long break"
            }
        }
    }

    @Published private(set) var phase = Phase.focus { didSet { if phase != oldValue { onStateChange?() } } }
    @Published private(set) var remaining: TimeInterval = 25 * 60
    @Published private(set) var isRunning = false { didSet { if isRunning != oldValue { onStateChange?() } } }
    @Published private(set) var minutesToday = 0
    @Published private(set) var streak = 0

    /// Called whenever the timer starts, stops or changes phase.
    var onStateChange: (() -> Void)?
    @Published private(set) var completedToday = 0
    @Published private(set) var cycleCount = 0 // focus sessions finished since the last long break

    /// Called when a phase finishes on its own: (phase that ended, phase that starts next, next auto-started).
    var onPhaseEnd: ((Phase, Phase, Bool) -> Void)?

    private let settings: Settings
    private var endDate: Date?
    private var ticker: Timer?
    private var fresh = true // untouched since the phase began, so duration changes apply
    private var segmentStart: Date? // when the current stretch of focusing began, for counting real minutes
    private var bag: Set<AnyCancellable> = []

    init(settings: Settings) {
        self.settings = settings
        remaining = duration(.focus)
        migrateHistory()
        loadToday()
        restoreState()
        settings.$data
            .map { [$0.focusMinutes, $0.shortBreakMinutes, $0.longBreakMinutes] }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.fresh, !self.isRunning else { return }
                    DispatchQueue.main.async { self.remaining = self.total }
                }
            }
            .store(in: &bag)
    }

    var total: TimeInterval { duration(phase) }
    var progress: Double { total > 0 ? min(1, max(0, 1 - remaining / total)) : 0 }
    var isActive: Bool { isRunning || !fresh }

    var timeText: String {
        let s = Int(remaining.rounded(.up))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    func duration(_ p: Phase) -> TimeInterval {
        let d = settings.data
        switch p {
        case .focus: return d.focusMinutes * 60
        case .shortBreak: return d.shortBreakMinutes * 60
        case .longBreak: return d.longBreakMinutes * 60
        }
    }

    func toggle() { isRunning ? pause() : start() }

    func start() {
        guard !isRunning else { return }
        endDate = Date().addingTimeInterval(remaining)
        if phase == .focus { segmentStart = Date() }
        isRunning = true
        fresh = false
        startTicker()
        saveState()
    }

    private func startTicker() {
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        ticker?.tolerance = 0.1
    }

    func pause() {
        guard isRunning else { return }
        if let endDate { remaining = max(0, endDate.timeIntervalSinceNow) }
        closeSegment()
        stopTicking()
        saveState()
    }

    /// Back to the start of the current phase.
    func reset() {
        closeSegment()
        stopTicking()
        remaining = total
        fresh = true
        saveState()
    }

    /// Back to a fresh focus session and clear the cycle.
    func resetAll() {
        closeSegment()
        stopTicking()
        phase = .focus
        cycleCount = 0
        remaining = total
        fresh = true
        saveState()
    }

    /// Saves the timer before the app quits, so it can carry on next time.
    func prepareForQuit() {
        closeSegment()
        if isRunning, phase == .focus { segmentStart = Date() } // keep counting after relaunch
        saveState()
    }

    func skip() { advance(completed: false) }

    private func stopTicking() {
        ticker?.invalidate()
        ticker = nil
        isRunning = false
    }

    private func tick() {
        guard let endDate else { return }
        remaining = max(0, endDate.timeIntervalSinceNow)
        if remaining <= 0 { advance(completed: true) }
    }

    private func advance(completed: Bool) {
        let ended = phase
        let d = settings.data
        closeSegment()
        if ended == .focus {
            if completed {
                loadToday()
                completedToday += 1
                saveToday()
            }
            cycleCount += 1
        }
        let next: Phase
        if ended == .focus {
            next = cycleCount >= d.sessionsBeforeLongBreak ? .longBreak : .shortBreak
        } else {
            if ended == .longBreak { cycleCount = 0 }
            next = .focus
        }
        stopTicking()
        phase = next
        remaining = total
        fresh = true

        let auto = completed && (next.isBreak ? d.autoStartBreaks : d.autoStartFocus)
        if auto { start() }
        saveState()
        if completed { onPhaseEnd?(ended, next, auto) }
    }

    // MARK: Keeping the timer across quits and restarts

    private static let stateKey = "focus.state"

    private func saveState() {
        var st: [String: Any] = [
            "phase": phase.rawValue, "remaining": remaining, "running": isRunning,
            "cycle": cycleCount, "fresh": fresh,
        ]
        if let endDate { st["end"] = endDate.timeIntervalSince1970 }
        if let segmentStart { st["segment"] = segmentStart.timeIntervalSince1970 }
        UserDefaults.standard.set(st, forKey: Self.stateKey)
    }

    private func restoreState() {
        guard let st = UserDefaults.standard.dictionary(forKey: Self.stateKey),
              let p = (st["phase"] as? String).flatMap(Phase.init(rawValue:)) else { return }
        phase = p
        cycleCount = st["cycle"] as? Int ?? 0
        fresh = st["fresh"] as? Bool ?? true
        remaining = st["remaining"] as? Double ?? total
        if fresh { remaining = total }
        segmentStart = (st["segment"] as? Double).map(Date.init(timeIntervalSince1970:))
        guard st["running"] as? Bool == true, let end = st["end"] as? Double else {
            segmentStart = nil
            return
        }
        endDate = Date(timeIntervalSince1970: end)
        if endDate! > Date() {
            remaining = endDate!.timeIntervalSinceNow
            isRunning = true
            startTicker()
        } else {
            // It finished while the app was closed: wrap it up once everything is set up.
            remaining = 0
            isRunning = true
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.advance(completed: true) }
            }
        }
    }

    // MARK: Daily count

    private static var today: String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    private func loadToday() {
        let ud = UserDefaults.standard
        completedToday = ud.string(forKey: "focus.day") == Self.today ? ud.integer(forKey: "focus.count") : 0
        refreshStats()
    }

    // MARK: History (time actually spent focusing, per day)

    private static let historyKey = "focus.historySeconds"

    private var history: [String: Int] {
        get { UserDefaults.standard.dictionary(forKey: Self.historyKey) as? [String: Int] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: Self.historyKey) }
    }

    /// Older versions stored whole minutes of finished sessions only.
    private func migrateHistory() {
        let ud = UserDefaults.standard
        guard ud.dictionary(forKey: Self.historyKey) == nil,
              let old = ud.dictionary(forKey: "focus.history") as? [String: Int] else { return }
        history = old.mapValues { $0 * 60 }
    }

    private static func dayKey(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    /// Adds the time focused since the last start (or resume) to today's total.
    private func closeSegment() {
        guard let start = segmentStart else { return }
        segmentStart = nil
        let secs = Int(Date().timeIntervalSince(start))
        guard secs > 0, secs < 6 * 3600 else { return }
        var h = history
        h[Self.dayKey(Date()), default: 0] += secs
        history = h
        refreshStats()
    }

    private func refreshStats() {
        let h = history
        minutesToday = (h[Self.today] ?? 0) / 60
        let cal = Calendar.current
        var day = Date()
        if (h[Self.dayKey(day)] ?? 0) < 60 { day = cal.date(byAdding: .day, value: -1, to: day)! }
        var count = 0
        while (h[Self.dayKey(day)] ?? 0) >= 60 {
            count += 1
            day = cal.date(byAdding: .day, value: -1, to: day)!
        }
        streak = count
    }

    /// Minutes focused on each of the last `n` days, oldest first.
    func lastDays(_ n: Int) -> [(label: String, minutes: Int)] {
        let h = history
        let cal = Calendar.current
        let f = DateFormatter()
        f.dateFormat = "EEE"
        return (0..<n).reversed().map { back in
            let d = cal.date(byAdding: .day, value: -back, to: Date())!
            return (back == 0 ? "Today" : f.string(from: d), (h[Self.dayKey(d)] ?? 0) / 60)
        }
    }

    private func saveToday() {
        UserDefaults.standard.set(Self.today, forKey: "focus.day")
        UserDefaults.standard.set(completedToday, forKey: "focus.count")
    }
}
