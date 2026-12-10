import Foundation
import ServiceManagement
import os.log

private let log = Logger(subsystem: "com.opendente.app", category: "HelperInstaller")

/// What launch-time helper handling should do. Pure so every combination is testable.
enum HelperInstallPolicy {
    enum Action: Equatable { case none, register, unregister }

    /// - `usingNative`: the native macOS limit is the active backend.
    /// - `nativeConfirmed`: a native policy snapshot was read successfully (not a transient failure).
    /// - `ownsSMCGate`: the app may still hold an SMC inhibit/discharge override that the helper must release.
    static func action(status: SMAppService.Status, usingNative: Bool,
                       nativeConfirmed: Bool, ownsSMCGate: Bool) -> Action {
        switch status {
        case .notRegistered: return usingNative ? .none : .register
        case .enabled: return usingNative && nativeConfirmed && !ownsSMCGate ? .unregister : .none
        default: return .none
        }
    }
}

/// The registration operations a helper restart needs; fakeable in tests.
@MainActor
protocol HelperRegistering {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() async throws
}

struct SystemHelperRegistering: HelperRegistering {
    private var service: SMAppService { SMAppService.daemon(plistName: HelperConstants.launchdPlistName) }
    var status: SMAppService.Status { service.status }
    func register() throws { try service.register() }
    func unregister() async throws { try await service.unregister() }
}

enum HelperRestartResult: Equatable {
    case restarted, resetFailed, needsApproval
    case unregisterFailed(String), registerFailed(String)
}

/// Manages registration of the privileged helper daemon via SMAppService.
/// Uses the modern SMAppService.daemon() API (macOS 13+), no SMJobBless needed.
@MainActor
enum HelperInstaller {

    private static var service: SMAppService {
        SMAppService.daemon(plistName: HelperConstants.launchdPlistName)
    }

    /// Current registration status
    static var status: SMAppService.Status {
        service.status
    }

    /// Whether the helper is registered and enabled
    static var isRegistered: Bool {
        service.status == .enabled
    }

    /// Register the helper daemon. Returns true if registration succeeded.
    /// When status is `.requiresApproval`, register() can't help — the user must
    /// toggle the helper ON in System Settings > General > Login Items.
    @discardableResult
    static func register() -> Bool {
        let currentStatus = service.status

        if currentStatus == .requiresApproval {
            log.info("Helper requires approval — opening System Settings")
            openSystemSettings()
            return false
        }

        log.notice("Helper status before register: \(String(describing: currentStatus), privacy: .public)")
        do {
            try service.register()
            log.notice("Helper daemon registered successfully (status now: \(String(describing: service.status), privacy: .public))")
            return service.status == .enabled
        } catch {
            log.error("Failed to register helper daemon: \(error, privacy: .public)")
            return false
        }
    }

    /// Unregister the helper daemon
    static func unregister() {
        do {
            try service.unregister()
            log.info("Helper daemon unregistered")
        } catch {
            log.error("Failed to unregister helper daemon: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Restart the daemon so it runs the binary of the installed bundle, without root.
    /// Charging is reset first; a failed reset leaves the running helper untouched.
    static func restart(using service: any HelperRegistering, reset: () async -> Bool) async -> HelperRestartResult {
        guard await reset() else { return .resetFailed }
        do { try await service.unregister() }
        catch { return .unregisterFailed(error.localizedDescription) }
        do { try service.register() }
        catch {
            return service.status == .requiresApproval ? .needsApproval : .registerFailed(error.localizedDescription)
        }
        switch service.status {
        case .enabled: return .restarted
        case .requiresApproval: return .needsApproval
        default: return .registerFailed(String(describing: service.status))
        }
    }

    /// Unregister and wait for macOS to finish; the daemon is stopped (SIGTERM, which resets charging).
    static func unregisterAndWait() async -> Bool {
        do {
            try await service.unregister()
            log.notice("Helper daemon unregistered (status now: \(String(describing: service.status), privacy: .public))")
            return true
        } catch {
            log.error("Failed to unregister helper daemon: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// Open System Settings to the Login Items pane where the user can toggle the helper
    static func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    /// Human-readable status description
    static var statusDescription: String {
        switch service.status {
        case .enabled:          return "Enabled"
        case .notRegistered:    return "Not Installed"
        case .requiresApproval: return "Requires Approval"
        case .notFound:         return "Not Found in Bundle"
        @unknown default:       return "Unknown"
        }
    }
}
