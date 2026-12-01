import Foundation

/// One reading of the SoC die sensors.
struct TemperatureSample: TimedSample {
    let date: Date
    /// Hottest die sensor, °C.
    let maxCelsius: Double
    /// Mean of the die sensors, °C.
    let averageCelsius: Double
}

/// Reads the SoC die temperature sensors (`PMU tdie*`, `PMU2 tdie*`) through the private IOHIDEventSystemClient API,
/// which needs no root. Apple doesn't document which core or cluster each sensor sits on, so only their maximum and
/// mean are reported.
final class DieTemperature {
    private typealias ClientCreate = @convention(c) (CFAllocator?) -> OpaquePointer?
    private typealias SetMatching = @convention(c) (OpaquePointer, CFDictionary) -> Void
    private typealias CopyServices = @convention(c) (OpaquePointer) -> Unmanaged<CFArray>?
    private typealias CopyProperty = @convention(c) (OpaquePointer, CFString) -> Unmanaged<AnyObject>?
    private typealias CopyEvent = @convention(c) (OpaquePointer, Int64, Int32, Int64) -> OpaquePointer?
    private typealias GetFloatValue = @convention(c) (OpaquePointer, Int32) -> Double

    private static let temperatureEvent: Int64 = 15  // kIOHIDEventTypeTemperature
    private static let temperatureField = Int32(temperatureEvent << 16)
    /// Some sensors report placeholder values (on an M4, three `tdev` sensors read -22 °C); die sensors are filtered
    /// to this range for the same reason.
    private static let plausible = 1.0...150.0

    private let copyEvent: CopyEvent
    private let getFloatValue: GetFloatValue
    /// Keeps `sensors` alive.
    private let services: CFArray
    private let sensors: [OpaquePointer]

    /// Nil when the API is missing or there are no die sensors.
    init?() {
        guard let iokit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY) else { return nil }
        func symbol<T>(_ name: String, _: T.Type) -> T? {
            dlsym(iokit, name).map { unsafeBitCast($0, to: T.self) }
        }
        guard let create = symbol("IOHIDEventSystemClientCreate", ClientCreate.self),
              let setMatching = symbol("IOHIDEventSystemClientSetMatching", SetMatching.self),
              let copyServices = symbol("IOHIDEventSystemClientCopyServices", CopyServices.self),
              let copyProperty = symbol("IOHIDServiceClientCopyProperty", CopyProperty.self),
              let copyEvent = symbol("IOHIDServiceClientCopyEvent", CopyEvent.self),
              let getFloatValue = symbol("IOHIDEventGetFloatValue", GetFloatValue.self),
              let client = create(kCFAllocatorDefault)  // never released: lives as long as the app
        else { return nil }

        // Vendor usage page 0xff00, usage 5: temperature sensors.
        setMatching(client, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary)
        guard let services = copyServices(client)?.takeRetainedValue() else { return nil }
        let sensors = (0..<CFArrayGetCount(services)).compactMap { index -> OpaquePointer? in
            guard let service = CFArrayGetValueAtIndex(services, index) else { return nil }
            let pointer = OpaquePointer(service)
            let name = copyProperty(pointer, "Product" as CFString)?.takeRetainedValue() as? String ?? ""
            return name.hasPrefix("PMU") && name.contains(" tdie") ? pointer : nil
        }
        guard !sensors.isEmpty else { return nil }

        self.copyEvent = copyEvent
        self.getFloatValue = getFloatValue
        self.services = services
        self.sensors = sensors
    }

    var sensorCount: Int { sensors.count }

    func read() -> TemperatureSample? {
        let values = sensors.compactMap { sensor -> Double? in
            guard let event = copyEvent(sensor, Self.temperatureEvent, 0, 0) else { return nil }
            defer { Unmanaged<AnyObject>.fromOpaque(UnsafeRawPointer(event)).release() }
            let celsius = getFloatValue(event, Self.temperatureField)
            return Self.plausible.contains(celsius) ? celsius : nil
        }
        guard let max = values.max() else { return nil }
        return TemperatureSample(date: Date(), maxCelsius: max,
                                 averageCelsius: values.reduce(0, +) / Double(values.count))
    }
}
