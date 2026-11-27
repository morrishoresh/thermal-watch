import Foundation
import notify

/// The system thermal pressure level. `powermetrics --samplers thermal` prints this same value, read from the same
/// notification (`kOSThermalNotificationPressureLevelName`), which needs no root.
enum ThermalPressure: Int, Comparable {
    case nominal, moderate, heavy, trapping, sleeping

    var name: String {
        switch self {
        case .nominal: "Nominal"
        case .moderate: "Moderate"
        case .heavy: "Heavy"
        case .trapping: "Trapping"
        case .sleeping: "Sleeping"
        }
    }

    /// Above nominal, macOS lowers CPU and GPU frequencies to shed heat.
    var isThrottling: Bool { self != .nominal }

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// Reports the thermal pressure level on the main queue each time it changes.
final class ThermalPressureWatcher {
    private var token: Int32 = NOTIFY_TOKEN_INVALID

    init(onChange: @escaping (ThermalPressure) -> Void) {
        let status = notify_register_dispatch(kOSThermalNotificationPressureLevelName, &token, .main) { token in
            onChange(Self.level(token))
        }
        if status != NOTIFY_STATUS_OK {
            log.error("notify_register_dispatch failed: \(status)")
        }
    }

    deinit {
        notify_cancel(token)
    }

    var current: ThermalPressure { Self.level(token) }

    private static func level(_ token: Int32) -> ThermalPressure {
        var state: UInt64 = 0
        guard notify_get_state(token, &state) == NOTIFY_STATUS_OK else { return .nominal }
        return ThermalPressure(rawValue: Int(min(state, 4)))!
    }
}
