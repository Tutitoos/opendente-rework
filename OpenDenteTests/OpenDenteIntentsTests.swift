import Testing
@testable import OpenDente

@MainActor
@Suite("Shortcuts actions")
struct OpenDenteIntentsTests {
    @Test func setLimitAppliesOnceAndReportsTheLimit() throws {
        var applied: [Int] = []
        let text = try IntentActions.setChargeLimit(85, apply: { applied.append($0); return true }, reason: { nil })
        #expect(applied == [85])
        #expect(text.contains("85"))
    }

    @Test func refusedLimitFailsWithTheManagersReason() {
        #expect(throws: IntentActions.Failure.self) {
            try IntentActions.setChargeLimit(85, apply: { _ in false }, reason: { "macOS only supports 80, 85, 90, 95, 100." })
        }
        do {
            _ = try IntentActions.setChargeLimit(85, apply: { _ in false }, reason: { "reason text" })
        } catch let failure as IntentActions.Failure {
            #expect(failure.message == "reason text")
        } catch { Issue.record("unexpected error \(error)") }
    }

    @Test func fullChargeFailsWhenItDidNotStart() throws {
        #expect(throws: IntentActions.Failure.self) { try IntentActions.chargeToFullNow(start: { false }) }
        var started = 0
        _ = try IntentActions.chargeToFullNow(start: { started += 1; return true })
        #expect(started == 1)
    }
}
