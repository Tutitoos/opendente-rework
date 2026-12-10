import Foundation
import Testing
@testable import OpenDente

@Suite("History refresh policy")
struct HistoryRefreshPolicyTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func dayRangeReloadsOnEveryRevision() {
        #expect(HistoryRefreshPolicy.shouldReload(rangeDays: 1, selectionChanged: false,
                                                  lastReload: now.addingTimeInterval(-60), now: now))
    }

    @Test func longRangesThrottleRevisionOnlyChanges() {
        #expect(!HistoryRefreshPolicy.shouldReload(rangeDays: 30, selectionChanged: false,
                                                   lastReload: now.addingTimeInterval(-299), now: now))
        #expect(HistoryRefreshPolicy.shouldReload(rangeDays: 30, selectionChanged: false,
                                                  lastReload: now.addingTimeInterval(-300), now: now))
        #expect(!HistoryRefreshPolicy.shouldReload(rangeDays: 7, selectionChanged: false,
                                                   lastReload: now.addingTimeInterval(-119), now: now))
        #expect(HistoryRefreshPolicy.shouldReload(rangeDays: 7, selectionChanged: false,
                                                  lastReload: now.addingTimeInterval(-120), now: now))
    }

    @Test func userSelectionChangesFirstLoadAndClockJumpsAlwaysReload() {
        #expect(HistoryRefreshPolicy.shouldReload(rangeDays: 30, selectionChanged: true,
                                                  lastReload: now.addingTimeInterval(-1), now: now))
        #expect(HistoryRefreshPolicy.shouldReload(rangeDays: 30, selectionChanged: false, lastReload: nil, now: now))
        // The clock moved backwards since the last reload: never stay stale for an unbounded time.
        #expect(HistoryRefreshPolicy.shouldReload(rangeDays: 30, selectionChanged: false,
                                                  lastReload: now.addingTimeInterval(3600), now: now))
    }
}
