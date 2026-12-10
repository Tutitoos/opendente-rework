import AppIntents
import Foundation

/// What a Shortcuts action did, decided apart from AppIntents so it can be tested.
enum IntentActions {
    struct Failure: Error, CustomLocalizedStringResourceConvertible {
        let message: String
        var localizedStringResource: LocalizedStringResource { LocalizedStringResource(stringLiteral: message) }
    }

    /// `apply` is `ChargingManager.setChargeLimit`; `reason` is its last user-facing error, if any.
    @MainActor
    static func setChargeLimit(_ limit: Int, apply: (Int) -> Bool, reason: () -> String?) throws -> String {
        guard apply(limit) else {
            throw Failure(message: reason() ?? L10n.tr("The charge limit could not be applied."))
        }
        return L10n.format("Charge limit set to %d%%.", limit)
    }

    @MainActor
    static func chargeToFullNow(start: () -> Bool) throws -> String {
        guard start() else {
            throw Failure(message: L10n.tr("A full charge needs the charger connected and macOS support for a temporary full charge."))
        }
        return L10n.tr("Charging to 100% once. The previous limit returns afterwards.")
    }
}

struct SetChargeLimitIntent: AppIntent {
    static let title: LocalizedStringResource = "Set Charge Limit"
    static let description = IntentDescription("Sets the battery charge limit.")

    @Parameter(title: "Limit", inclusiveRange: (20, 100))
    var limit: Int

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let charging = ChargingManager.shared
        let text = try IntentActions.setChargeLimit(limit, apply: { charging.setChargeLimit($0) },
                                                    reason: { charging.isUsingNativeChargeLimit ? charging.localizedNativeChargeLimitError : nil })
        return .result(dialog: IntentDialog(stringLiteral: text))
    }
}

struct ChargeToFullNowIntent: AppIntent {
    static let title: LocalizedStringResource = "Charge to 100% Once"
    static let description = IntentDescription("Runs a one-off full charge, then restores the usual limit.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let text = try IntentActions.chargeToFullNow {
            MonthlyFullChargeService.shared.startNow(BatteryService.shared.batteryState)
        }
        return .result(dialog: IntentDialog(stringLiteral: text))
    }
}
