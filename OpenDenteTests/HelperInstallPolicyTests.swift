import ServiceManagement
import Testing
@testable import OpenDente

@Suite("Helper install policy")
struct HelperInstallPolicyTests {
    private func action(_ status: SMAppService.Status, native: Bool = false, confirmed: Bool = false,
                        owns: Bool = false) -> HelperInstallPolicy.Action {
        HelperInstallPolicy.action(status: status, usingNative: native, nativeConfirmed: confirmed, ownsSMCGate: owns)
    }

    @Test func registersOnlyWhenNativeIsNotActive() {
        #expect(action(.notRegistered, native: true) == .none)
        #expect(action(.notRegistered, native: false) == .register)
    }

    @Test func unregistersAnUnneededHelperOnlyWhenNativeIsConfirmedAndNoOverrideRemains() {
        #expect(action(.enabled, native: true, confirmed: true, owns: false) == .unregister)
        #expect(action(.enabled, native: true, confirmed: true, owns: true) == .none)
        // Native entered after a failed read is not proof that native control works.
        #expect(action(.enabled, native: true, confirmed: false) == .none)
        #expect(action(.enabled, native: false, confirmed: true) == .none)
    }

    @Test func approvalAndMissingBundleAreNeverChanged() {
        for native in [false, true] {
            #expect(action(.requiresApproval, native: native, confirmed: native) == .none)
            #expect(action(.notFound, native: native, confirmed: native) == .none)
        }
    }
}
