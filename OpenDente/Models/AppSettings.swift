import Foundation
import SwiftUI

/// All user-configurable settings, backed by UserDefaults.
/// Production uses `.standard` via `AppSettings.shared`.
/// Tests pass an isolated suite to avoid polluting real settings.
@MainActor
final class AppSettings: ObservableObject {

    static let shared = AppSettings()

    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    // MARK: - Charging

    var chargingEnabled: Bool {
        get { defaults.object(forKey: "chargingEnabled") as? Bool ?? true }
        set { objectWillChange.send(); defaults.set(newValue, forKey: "chargingEnabled") }
    }

    /// Charge limit percentage (20-100), clamped on set
    var chargeLimit: Int {
        get {
            let v = defaults.integer(forKey: "chargeLimit")
            return v == 0 ? 80 : min(100, max(20, v))
        }
        set {
            objectWillChange.send()
            defaults.set(min(100, max(20, newValue)), forKey: "chargeLimit")
        }
    }

    // MARK: - Scheduled Limit

    /// Malformed or unknown JSON reads as an empty schedule and never touches other settings.
    var chargeLimitSchedule: ChargeLimitSchedule {
        get {
            defaults.data(forKey: "chargeLimitSchedule")
                .flatMap { try? JSONDecoder().decode(ChargeLimitSchedule.self, from: $0) } ?? ChargeLimitSchedule()
        }
        set {
            guard let data = try? JSONEncoder().encode(newValue) else { return }
            objectWillChange.send()
            defaults.set(data, forKey: "chargeLimitSchedule")
        }
    }

    /// Set only while a scheduled window has changed the limit; see `ChargeLimitScheduler`.
    var chargeLimitScheduleState: ChargeLimitScheduleState? {
        get {
            defaults.data(forKey: "chargeLimitScheduleState")
                .flatMap { try? JSONDecoder().decode(ChargeLimitScheduleState.self, from: $0) }
        }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) { defaults.set(data, forKey: "chargeLimitScheduleState") }
            else { defaults.removeObject(forKey: "chargeLimitScheduleState") }
        }
    }

    // MARK: - Sailing Mode

    var sailingModeEnabled: Bool {
        get { defaults.object(forKey: "sailingModeEnabled") as? Bool ?? true }
        set { objectWillChange.send(); defaults.set(newValue, forKey: "sailingModeEnabled") }
    }

    /// Sailing range percentage (2-25), clamped on set
    var sailingRange: Int {
        get {
            let v = defaults.integer(forKey: "sailingRange")
            return v == 0 ? 10 : min(25, max(2, v))
        }
        set {
            objectWillChange.send()
            defaults.set(min(25, max(2, newValue)), forKey: "sailingRange")
        }
    }

    // MARK: - Heat Protection

    var heatProtectionEnabled: Bool {
        get { defaults.object(forKey: "heatProtectionEnabled") as? Bool ?? true }
        set { objectWillChange.send(); defaults.set(newValue, forKey: "heatProtectionEnabled") }
    }

    /// Heat protection temperature threshold in Celsius (30-45), clamped on get/set
    var heatProtectionTemp: Double {
        get {
            let v = defaults.double(forKey: "heatProtectionTemp")
            return (v == 0 ? 35.0 : v).clamped(to: 30...45)
        }
        set {
            objectWillChange.send()
            defaults.set(newValue.clamped(to: 30...45), forKey: "heatProtectionTemp")
        }
    }

    // MARK: - Discharge

    var automaticDischarge: Bool {
        get { defaults.bool(forKey: "automaticDischarge") }
        set { objectWillChange.send(); defaults.set(newValue, forKey: "automaticDischarge") }
    }

    // MARK: - Sleep

    var stopChargingWhenSleeping: Bool {
        get { defaults.bool(forKey: "stopChargingWhenSleeping") }
        set { objectWillChange.send(); defaults.set(newValue, forKey: "stopChargingWhenSleeping") }
    }

    var disableSleepUntilChargeLimit: Bool {
        get { defaults.bool(forKey: "disableSleepUntilChargeLimit") }
        set { objectWillChange.send(); defaults.set(newValue, forKey: "disableSleepUntilChargeLimit") }
    }

    // MARK: - Status Bar Display

    var statusBarShowPercentage: Bool {
        get { defaults.object(forKey: "statusBarShowPercentage") as? Bool ?? true }
        set { objectWillChange.send(); defaults.set(newValue, forKey: "statusBarShowPercentage") }
    }

    var statusBarShowTemperature: Bool {
        get { defaults.bool(forKey: "statusBarShowTemperature") }
        set { objectWillChange.send(); defaults.set(newValue, forKey: "statusBarShowTemperature") }
    }

    var statusBarShowPower: Bool {
        get { defaults.bool(forKey: "statusBarShowPower") }
        set { objectWillChange.send(); defaults.set(newValue, forKey: "statusBarShowPower") }
    }

    var statusBarShowMode: Bool {
        get { defaults.object(forKey: "statusBarShowMode") as? Bool ?? true }
        set { objectWillChange.send(); defaults.set(newValue, forKey: "statusBarShowMode") }
    }

    // MARK: - Power Flow

    var showPowerFlow: Bool {
        get { defaults.object(forKey: "showPowerFlow") as? Bool ?? true }
        set { objectWillChange.send(); defaults.set(newValue, forKey: "showPowerFlow") }
    }

    // MARK: - MagSafe LED

    var controlMagSafeLED: Bool {
        get { defaults.object(forKey: "controlMagSafeLED") as? Bool ?? true }
        set { objectWillChange.send(); defaults.set(newValue, forKey: "controlMagSafeLED") }
    }

    var magSafeLEDOffWhenInactive: Bool {
        get { defaults.bool(forKey: "magSafeLEDOffWhenInactive") }
        set { objectWillChange.send(); defaults.set(newValue, forKey: "magSafeLEDOffWhenInactive") }
    }

    // MARK: - General

    var languageSelection: LanguageSelection {
        get {
            defaults.string(forKey: "languageSelection").flatMap(LanguageSelection.init(rawValue:)) ?? .system
        }
        set {
            objectWillChange.send()
            defaults.set(newValue.rawValue, forKey: "languageSelection")
        }
    }

    var launchAtLogin: Bool {
        get { defaults.bool(forKey: "launchAtLogin") }
        set { objectWillChange.send(); defaults.set(newValue, forKey: "launchAtLogin") }
    }

    var useHardwareBatteryPercentage: Bool {
        get { defaults.bool(forKey: "useHardwareBatteryPercentage") }
        set { objectWillChange.send(); defaults.set(newValue, forKey: "useHardwareBatteryPercentage") }
    }

    var showNotifications: Bool {
        get { defaults.object(forKey: "showNotifications") as? Bool ?? true }
        set { objectWillChange.send(); defaults.set(newValue, forKey: "showNotifications") }
    }

    var notifyChargeLimitReached: Bool {
        get { defaults.object(forKey: "notifyChargeLimitReached") as? Bool ?? true }
        set { objectWillChange.send(); defaults.set(newValue, forKey: "notifyChargeLimitReached") }
    }

    var notifyTopUpComplete: Bool {
        get { defaults.object(forKey: "notifyTopUpComplete") as? Bool ?? true }
        set { objectWillChange.send(); defaults.set(newValue, forKey: "notifyTopUpComplete") }
    }

    var notifyHeatProtection: Bool {
        get { defaults.object(forKey: "notifyHeatProtection") as? Bool ?? true }
        set { objectWillChange.send(); defaults.set(newValue, forKey: "notifyHeatProtection") }
    }

    var notifyDischargeComplete: Bool {
        get { defaults.object(forKey: "notifyDischargeComplete") as? Bool ?? true }
        set { objectWillChange.send(); defaults.set(newValue, forKey: "notifyDischargeComplete") }
    }

    var notifyLongPlugged: Bool {
        get { defaults.object(forKey: "notifyLongPlugged") as? Bool ?? false }
        set { objectWillChange.send(); defaults.set(newValue, forKey: "notifyLongPlugged") }
    }

    /// Start of the current plug-in session and whether its notice was sent; survives relaunch.
    var pluggedSince: Date? {
        get { (defaults.object(forKey: "pluggedSince") as? Double).map(Date.init(timeIntervalSince1970:)) }
        set { defaults.set(newValue?.timeIntervalSince1970, forKey: "pluggedSince") }
    }

    var longPluggedNotified: Bool {
        get { defaults.bool(forKey: "longPluggedNotified") }
        set { defaults.set(newValue, forKey: "longPluggedNotified") }
    }

    /// Hours plugged in at the limit before the long-plugged notice (1-72).
    var longPluggedHours: Int {
        get {
            let v = defaults.integer(forKey: "longPluggedHours")
            return v == 0 ? 12 : min(72, max(1, v))
        }
        set { objectWillChange.send(); defaults.set(min(72, max(1, newValue)), forKey: "longPluggedHours") }
    }

    // MARK: - Popover Detail Items

    /// Ordered list of enabled detail items in the popover
    var popoverDetailItems: [PopoverDetailItem] {
        get {
            // Decode raw names so one unknown value (e.g. from a newer build) keeps the rest.
            guard let data = defaults.data(forKey: "popoverDetailItems"),
                  let names = try? JSONDecoder().decode([String].self, from: data)
            else {
                return PopoverDetailItem.defaultItems
            }
            let items = names.compactMap(PopoverDetailItem.init(rawValue:))
            return items.isEmpty && !names.isEmpty ? PopoverDetailItem.defaultItems : items
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                objectWillChange.send()
                defaults.set(data, forKey: "popoverDetailItems")
            }
        }
    }

    // MARK: - Computed

    /// Lower bound of sailing range
    var sailingLowerBound: Int {
        max(0, chargeLimit - sailingRange)
    }
}
