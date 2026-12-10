import Foundation
import ServiceManagement
import Testing
@testable import OpenDente

@MainActor
private final class FakeRegistration: HelperRegistering {
    var status: SMAppService.Status = .enabled
    var statusAfterRegister: SMAppService.Status = .enabled
    var unregisterError: Error?
    var registerError: Error?
    var calls: [String] = []
    func register() throws {
        calls.append("register")
        status = statusAfterRegister
        if let registerError { throw registerError }
    }
    func unregister() async throws {
        calls.append("unregister")
        if let unregisterError { throw unregisterError }
        status = .notRegistered
    }
}

@MainActor
@Suite("Helper restart")
struct HelperRestartTests {
    private struct Failure: LocalizedError { var errorDescription: String? { "boom" } }

    @Test func resetsThenUnregistersThenRegisters() async {
        let service = FakeRegistration()
        let result = await HelperInstaller.restart(using: service) { service.calls.append("reset"); return true }
        #expect(result == .restarted)
        #expect(service.calls == ["reset", "unregister", "register"])
    }

    @Test func failedResetLeavesTheRunningHelperUntouched() async {
        let service = FakeRegistration()
        let result = await HelperInstaller.restart(using: service) { false }
        #expect(result == .resetFailed)
        #expect(service.calls.isEmpty)
    }

    @Test func registrationThatNeedsApprovalIsReportedNotFailed() async {
        let service = FakeRegistration()
        service.statusAfterRegister = .requiresApproval
        #expect(await HelperInstaller.restart(using: service) { true } == .needsApproval)
        service.registerError = Failure()
        #expect(await HelperInstaller.restart(using: service) { true } == .needsApproval)
    }

    @Test func unregisterAndRegisterErrorsCarryTheirDetail() async {
        let first = FakeRegistration()
        first.unregisterError = Failure()
        #expect(await HelperInstaller.restart(using: first) { true } == .unregisterFailed("boom"))
        #expect(first.calls == ["unregister"])

        let second = FakeRegistration()
        second.registerError = Failure()
        second.statusAfterRegister = .notRegistered
        #expect(await HelperInstaller.restart(using: second) { true } == .registerFailed("boom"))
    }
}
