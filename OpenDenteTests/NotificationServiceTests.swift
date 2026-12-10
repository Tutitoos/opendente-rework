import XCTest
import UserNotifications
@testable import OpenDente

@MainActor
final class NotificationServiceTests: XCTestCase {

    private let suiteName = "com.opendente.tests.notifications"
    private var service: NotificationService!
    private var settings: AppSettings!
    private var sender: RecordingNotificationSender!

    override func setUp() async throws {
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        sender = RecordingNotificationSender()
        service = NotificationService(sender: sender)
        settings = AppSettings(defaults: defaults)
    }

    override func tearDown() async throws {
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
        service = nil
        settings = nil
        sender = nil
    }

    // MARK: - Gating

    func testSend_whenDisabled_doesNotTrackEvent() {
        settings.showNotifications = false
        service.send(.chargeLimitReached, settings: settings)
        XCTAssertNil(service.lastEvent, "Should not track event when notifications disabled")
    }

    func testSend_whenEventDisabled_doesNotTrack() {
        settings.notifyHeatProtection = false
        service.send(.heatProtection, settings: settings)
        XCTAssertNil(service.lastEvent, "Should not track event when that event type is disabled")
    }

    func testSend_otherEventsStillWorkWhenOneDisabled() {
        settings.notifyHeatProtection = false
        service.send(.chargeLimitReached, settings: settings)
        XCTAssertEqual(service.lastEvent, .chargeLimitReached, "Other events should still fire")
    }

    // MARK: - Anti-Spam

    func testSend_sameEventTwice_blocksSecond() {
        service.send(.chargeLimitReached, settings: settings)
        XCTAssertEqual(service.lastEvent, .chargeLimitReached)

        service.send(.chargeLimitReached, settings: settings)
        XCTAssertEqual(service.lastEvent, .chargeLimitReached)
        XCTAssertEqual(sender.requests.count, 1)
    }

    func testSend_differentEvent_allowed() {
        service.send(.chargeLimitReached, settings: settings)
        XCTAssertEqual(service.lastEvent, .chargeLimitReached)

        service.send(.heatProtection, settings: settings)
        XCTAssertEqual(service.lastEvent, .heatProtection)
    }

    func testClearLastEvent_allowsRedelivery() {
        service.send(.chargeLimitReached, settings: settings)
        XCTAssertEqual(service.lastEvent, .chargeLimitReached)

        service.clearLastEvent()
        XCTAssertNil(service.lastEvent)

        // Same event should now be allowed again
        service.send(.chargeLimitReached, settings: settings)
        XCTAssertEqual(service.lastEvent, .chargeLimitReached)
        XCTAssertEqual(sender.requests.count, 2)
    }

    // MARK: - Long plugged

    private final class Clock { var date = Date(timeIntervalSince1970: 1_800_000_000) }

    private func longPluggedService(_ clock: Clock) -> NotificationService {
        settings.notifyLongPlugged = true
        settings.longPluggedHours = 12
        return NotificationService(sender: sender, now: { clock.date })
    }

    func testLongPlugged_firesOnceAtTheConfiguredHoursAndOnlyAtTheLimit() {
        let clock = Clock()
        let service = longPluggedService(clock)
        let plugged = makeBatteryState(percentage: 80)
        service.handlePluggedDuration(plugged, mode: .paused, settings: settings)
        clock.date.addTimeInterval(12 * 3600 - 60)
        service.handlePluggedDuration(plugged, mode: .paused, settings: settings)
        XCTAssertEqual(sender.requests.count, 0, "11 h 59 m is too early")
        clock.date.addTimeInterval(60)
        service.handlePluggedDuration(plugged, mode: .charging, settings: settings)
        XCTAssertEqual(sender.requests.count, 0, "Not at the limit: wait")
        service.handlePluggedDuration(plugged, mode: .paused, settings: settings)
        XCTAssertEqual(sender.requests.count, 1)
        clock.date.addTimeInterval(3600)
        service.handlePluggedDuration(plugged, mode: .paused, settings: settings)
        XCTAssertEqual(sender.requests.count, 1, "Once per plug-in session")
    }

    func testLongPlugged_unplugStartsANewSession() {
        let clock = Clock()
        let service = longPluggedService(clock)
        let plugged = makeBatteryState(percentage: 80)
        service.handlePluggedDuration(plugged, mode: .paused, settings: settings)
        clock.date.addTimeInterval(13 * 3600)
        service.handlePluggedDuration(plugged, mode: .paused, settings: settings)
        XCTAssertEqual(sender.requests.count, 1)
        service.handlePluggedDuration(makeBatteryState(percentage: 80, isPluggedIn: false), mode: .onBattery, settings: settings)
        service.handlePluggedDuration(plugged, mode: .paused, settings: settings)
        clock.date.addTimeInterval(13 * 3600)
        service.handlePluggedDuration(plugged, mode: .paused, settings: settings)
        XCTAssertEqual(sender.requests.count, 2)
    }

    func testLongPlugged_sessionSurvivesARelaunchWithoutRepeatingTheNotice() {
        let clock = Clock()
        let first = longPluggedService(clock)
        let plugged = makeBatteryState(percentage: 80)
        first.handlePluggedDuration(plugged, mode: .paused, settings: settings)
        clock.date.addTimeInterval(13 * 3600)
        first.handlePluggedDuration(plugged, mode: .paused, settings: settings)
        XCTAssertEqual(sender.requests.count, 1)
        // Relaunch: a new service instance over the same settings.
        let relaunched = NotificationService(sender: sender, now: { clock.date })
        clock.date.addTimeInterval(13 * 3600)
        relaunched.handlePluggedDuration(plugged, mode: .paused, settings: settings)
        XCTAssertEqual(sender.requests.count, 1)
    }

    func testLongPlugged_isOffByDefaultAndSurvivesAClockSetBackwards() {
        let clock = Clock()
        let service = NotificationService(sender: sender, now: { clock.date })
        let plugged = makeBatteryState(percentage: 80)
        service.handlePluggedDuration(plugged, mode: .paused, settings: settings)
        clock.date.addTimeInterval(100 * 3600)
        service.handlePluggedDuration(plugged, mode: .paused, settings: settings)
        XCTAssertEqual(sender.requests.count, 0, "Disabled unless the user opts in")
        settings.notifyLongPlugged = true
        clock.date.addTimeInterval(-200 * 3600)
        service.handlePluggedDuration(plugged, mode: .paused, settings: settings)
        clock.date.addTimeInterval(11 * 3600)
        service.handlePluggedDuration(plugged, mode: .paused, settings: settings)
        XCTAssertEqual(sender.requests.count, 0, "The session restarted at the new clock time")
    }
}

@MainActor
final class RecordingNotificationSender: NotificationDelivering {
    var requests: [UNNotificationRequest] = []
    var error: Error?
    var defersDelivery = false
    var completions: [@MainActor (Error?) -> Void] = []
    func add(_ request: UNNotificationRequest, completion: @escaping @MainActor (Error?) -> Void) {
        requests.append(request)
        if defersDelivery { completions.append(completion) } else { completion(error) }
    }
}
