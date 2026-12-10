import Foundation

/// Applies `ChargeLimitSchedule` through the same limit setter the UI uses. It never edits the
/// usual limit directly: it remembers it when a rule engages and puts it back when the window ends.
@MainActor
final class ChargeLimitScheduler {
    static let retryAfterFailure: TimeInterval = 300

    private let settings: AppSettings
    private let now: () -> Date
    private let calendar: Calendar
    private let currentLimit: () -> Int
    private let apply: (Int) -> Bool
    private let canChange: () -> Bool
    private var lastFailure: Date?

    /// - `canChange` is false while a temporary override (monthly or one-off full charge) or a
    ///   backend handoff is in progress; the scheduler then waits instead of fighting it.
    init(settings: AppSettings, now: @escaping () -> Date = Date.init, calendar: Calendar = .autoupdatingCurrent,
         currentLimit: @escaping () -> Int, apply: @escaping (Int) -> Bool, canChange: @escaping () -> Bool) {
        self.settings = settings
        self.now = now
        self.calendar = calendar
        self.currentLimit = currentLimit
        self.apply = apply
        self.canChange = canChange
    }

    func evaluate() {
        let schedule = settings.chargeLimitSchedule
        var state = settings.chargeLimitScheduleState
        guard !schedule.rules.isEmpty || state != nil, canChange() else { return }
        let date = now()
        if let lastFailure, date.timeIntervalSince(lastFailure) < Self.retryAfterFailure, date >= lastFailure { return }
        let current = currentLimit()

        if let desired = schedule.limit(at: date, calendar: calendar) {
            if var engaged = state {
                if engaged.suppressed { return }
                if current != engaged.appliedLimit {
                    engaged.suppressed = true
                    settings.chargeLimitScheduleState = engaged
                } else if desired != engaged.appliedLimit {
                    if apply(desired) { engaged.appliedLimit = desired; settings.chargeLimitScheduleState = engaged }
                    else { lastFailure = date }
                }
            } else if desired != current {
                if apply(desired) {
                    state = ChargeLimitScheduleState(restoreLimit: current, appliedLimit: desired)
                    settings.chargeLimitScheduleState = state
                } else { lastFailure = date }
            }
        } else if let engaged = state {
            // Window over. Restore only if nobody changed the limit meanwhile.
            if engaged.suppressed || current != engaged.appliedLimit || engaged.restoreLimit == current {
                settings.chargeLimitScheduleState = nil
            } else if apply(engaged.restoreLimit) {
                settings.chargeLimitScheduleState = nil
            } else { lastFailure = date }
        }
    }
}
