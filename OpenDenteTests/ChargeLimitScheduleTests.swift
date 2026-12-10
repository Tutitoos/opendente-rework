import Foundation
import Testing
@testable import OpenDente

private func calendar(_ zone: String = "UTC") -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: zone)!
    return calendar
}

/// 2026-12-07 is a Monday (weekday 2).
private func date(_ day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 12, zone: String = "UTC") -> Date {
    calendar(zone).date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
}

private func rule(_ weekdays: Set<Int>, _ start: Int, _ end: Int, limit: Int) -> ChargeLimitRule {
    ChargeLimitRule(weekdays: weekdays, startMinute: start * 60, endMinute: end * 60, limit: limit)
}

@Suite("Charge limit schedule")
struct ChargeLimitScheduleTests {
    @Test func ruleSpanningMidnightBelongsToTheDayItStarted() {
        let schedule = ChargeLimitSchedule(rules: [rule([6], 22, 6, limit: 100)]) // Fridays 22:00-06:00
        #expect(schedule.limit(at: date(11, 23, 30), calendar: calendar()) == 100) // Fri 23:30
        #expect(schedule.limit(at: date(12, 5), calendar: calendar()) == 100)      // Sat 05:00
        #expect(schedule.limit(at: date(12, 7), calendar: calendar()) == nil)      // Sat 07:00
        #expect(schedule.limit(at: date(12, 23, 30), calendar: calendar()) == nil) // Sat 23:30: Saturday is not selected
        #expect(schedule.limit(at: date(11, 21, 59), calendar: calendar()) == nil)
    }

    @Test func emptyWindowWeekdayFilterAndOverlap() {
        let c = calendar()
        #expect(ChargeLimitSchedule(rules: [rule([2], 9, 9, limit: 90)]).limit(at: date(7, 9), calendar: c) == nil)
        #expect(ChargeLimitSchedule(rules: [rule([3], 8, 18, limit: 90)]).limit(at: date(7, 10), calendar: c) == nil) // Monday, rule is Tuesday
        let overlapping = ChargeLimitSchedule(rules: [rule([2], 8, 18, limit: 85), rule([2], 9, 12, limit: 95)])
        #expect(overlapping.limit(at: date(7, 10), calendar: c) == 95)
        #expect(overlapping.limit(at: date(7, 13), calendar: c) == 85)
    }

    @Test func wallClockWindowSurvivesTheSpringForwardGap() {
        let c = calendar("America/New_York")
        let schedule = ChargeLimitSchedule(rules: [rule([1], 1, 4, limit: 90)]) // Sundays 01:00-04:00
        // 2026-03-08: clocks jump from 02:00 to 03:00 local.
        #expect(schedule.limit(at: date(8, 3, 30, month: 3, zone: "America/New_York"), calendar: c) == 90)
        #expect(schedule.limit(at: date(8, 4, 0, month: 3, zone: "America/New_York"), calendar: c) == nil)
    }

    @MainActor @Test func malformedStoredScheduleReadsAsEmptyAndKeepsOtherSettings() {
        let name = "com.opendente.tests.schedule." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        settings.chargeLimit = 90
        defaults.set(Data("not json".utf8), forKey: "chargeLimitSchedule")
        #expect(settings.chargeLimitSchedule.rules.isEmpty)
        #expect(settings.chargeLimit == 90)
        settings.chargeLimitSchedule = ChargeLimitSchedule(rules: [rule([2], 9, 17, limit: 95)])
        #expect(settings.chargeLimitSchedule.rules.map(\.limit) == [95])
    }
}

@MainActor
private final class SchedulerFixture {
    let suite = "com.opendente.tests.scheduler." + UUID().uuidString
    let settings: AppSettings
    var clock = date(7, 8)          // Monday 08:00
    var limit = 80
    var allow = true
    var accept = true
    private(set) var applied: [Int] = []
    lazy var scheduler = makeScheduler()

    init(rules: [ChargeLimitRule] = [rule([2], 9, 17, limit: 100)]) {
        settings = AppSettings(defaults: UserDefaults(suiteName: suite)!)
        settings.chargeLimitSchedule = ChargeLimitSchedule(rules: rules)
    }

    func makeScheduler() -> ChargeLimitScheduler {
        ChargeLimitScheduler(settings: settings, now: { [unowned self] in clock }, calendar: calendar(),
                             currentLimit: { [unowned self] in limit },
                             apply: { [unowned self] in
                                 applied.append($0)
                                 if accept { limit = $0 }
                                 return accept
                             },
                             canChange: { [unowned self] in allow })
    }
    func at(_ hour: Int, _ minute: Int = 0) { clock = date(7, hour, minute); scheduler.evaluate() }
    func cleanUp() { settings.defaults.removePersistentDomain(forName: suite) }
}

@MainActor
@Suite("Charge limit scheduler")
struct ChargeLimitSchedulerTests {
    @Test func engagesInsideTheWindowAndRestoresTheUsualLimitAfterIt() {
        let f = SchedulerFixture()
        defer { f.cleanUp() }
        f.at(8)
        #expect(f.applied.isEmpty)
        f.at(10)
        #expect(f.applied == [100])
        #expect(f.settings.chargeLimitScheduleState == ChargeLimitScheduleState(restoreLimit: 80, appliedLimit: 100))
        f.at(11)
        #expect(f.applied == [100])
        f.at(18)
        #expect(f.applied == [100, 80])
        #expect(f.settings.chargeLimitScheduleState == nil)
    }

    @Test func aLimitChangedByTheUserDuringTheWindowIsNeverOverwrittenOrRestored() {
        let f = SchedulerFixture()
        defer { f.cleanUp() }
        f.at(10)
        f.limit = 90
        f.at(11)
        #expect(f.applied == [100])
        #expect(f.settings.chargeLimitScheduleState?.suppressed == true)
        f.at(18)
        #expect(f.applied == [100])
        #expect(f.limit == 90)
        #expect(f.settings.chargeLimitScheduleState == nil)
    }

    @Test func waitsWhileAnOverrideOwnsTheLimit() {
        let f = SchedulerFixture()
        defer { f.cleanUp() }
        f.allow = false
        f.at(10)
        #expect(f.applied.isEmpty && f.settings.chargeLimitScheduleState == nil)
        f.allow = true
        f.at(10, 1)
        #expect(f.applied == [100])
    }

    @Test func aFailedApplyBacksOffFiveMinutes() {
        let f = SchedulerFixture()
        defer { f.cleanUp() }
        f.accept = false
        f.at(10)
        f.at(10, 4)
        #expect(f.applied == [100])
        #expect(f.settings.chargeLimitScheduleState == nil)
        f.accept = true
        f.at(10, 6)
        #expect(f.applied == [100, 100])
        #expect(f.settings.chargeLimitScheduleState?.restoreLimit == 80)
    }

    @Test func aWindowThatEndedWhileTheAppWasClosedIsRestoredOnRelaunch() {
        let f = SchedulerFixture()
        defer { f.cleanUp() }
        f.at(10)
        let relaunched = SchedulerFixture.relaunch(of: f)
        f.clock = date(7, 20)
        relaunched.evaluate()
        #expect(f.applied == [100, 80])
        #expect(f.settings.chargeLimitScheduleState == nil)
    }

    @Test func removingTheLastRuleStillRestoresAnEngagedLimit() {
        let f = SchedulerFixture()
        defer { f.cleanUp() }
        f.at(10)
        f.settings.chargeLimitSchedule = ChargeLimitSchedule()
        f.at(11)
        #expect(f.applied == [100, 80])
    }
}

extension SchedulerFixture {
    static func relaunch(of fixture: SchedulerFixture) -> ChargeLimitScheduler { fixture.makeScheduler() }
}
