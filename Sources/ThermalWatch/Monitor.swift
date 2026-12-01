import Foundation
import Observation
import os

let log = Logger(subsystem: "com.morrishoresh.ThermalWatch", category: "app")

/// A sample on the charts' time axis.
protocol TimedSample {
    var date: Date { get }
}

/// Thermal pressure and the last 10 minutes of powermetrics and die temperature samples, for the menu-bar icon and
/// the panel.
@Observable
final class Monitor {
    enum Status: Equatable {
        case starting
        case running
        /// sudo asked for a password: the sudoers rule is not installed.
        case needsSetup
        case failed(String)
    }

    struct PressureChange {
        let date: Date
        let level: ThermalPressure
    }

    struct PressureSpan: Identifiable {
        let start: Date
        let end: Date
        let level: ThermalPressure
        var id: Date { start }
    }

    /// How far back the charts go.
    static let window: TimeInterval = 10 * 60

    private(set) var pressure: ThermalPressure = .nominal
    /// Level changes, oldest first. The first one is the level in effect at the start of the window.
    private(set) var pressureChanges: [PressureChange] = []
    private(set) var throttledSince: Date?
    private(set) var lastThrottleEnd: Date?
    private(set) var samples: [PowerSample] = []
    private(set) var temperatures: [TemperatureSample] = []
    private(set) var status = Status.starting
    private(set) var isInstallingRule = false
    private(set) var ruleError: String?

    @ObservationIgnored var onPressureChange: ((ThermalPressure) -> Void)?
    @ObservationIgnored private var watcher: ThermalPressureWatcher?
    @ObservationIgnored private let powerMetrics = PowerMetrics()
    @ObservationIgnored private var ruleJustInstalled = false
    @ObservationIgnored private var temperatureTimer: DispatchSourceTimer?

    func start() {
        let watcher = ThermalPressureWatcher { [weak self] level in self?.record(level) }
        self.watcher = watcher
        record(watcher.current)
        runPowerMetrics()
        readTemperatures()
    }

    func stop() {
        powerMetrics.stop()
        temperatureTimer?.cancel()
    }

    func record(_ level: ThermalPressure, at date: Date = Date()) {
        guard level != pressure || pressureChanges.isEmpty else { return }
        if level.isThrottling && (!pressure.isThrottling || pressureChanges.isEmpty) {
            throttledSince = date
        } else if !level.isThrottling && pressure.isThrottling {
            throttledSince = nil
            lastThrottleEnd = date
        }
        pressure = level
        pressureChanges.append(PressureChange(date: date, level: level))
        prune(before: date.addingTimeInterval(-Self.window))
        log.notice("Thermal pressure: \(level.name, privacy: .public)")
        onPressureChange?(level)
    }

    func add(_ sample: PowerSample) {
        samples.append(sample)
        if status != .running {
            status = .running
            log.notice("powermetrics running")
        }
        prune(before: sample.date.addingTimeInterval(-Self.window))
    }

    func add(_ sample: TemperatureSample) {
        temperatures.append(sample)
        prune(before: sample.date.addingTimeInterval(-Self.window))
    }

    /// From launch, or the last 10 minutes; at least one minute wide.
    func chartDomain(now: Date) -> ClosedRange<Date> {
        let start = max(pressureChanges.first?.date ?? now, now.addingTimeInterval(-Self.window))
        return min(start, now.addingTimeInterval(-60))...now
    }

    func pressureSpans(in domain: ClosedRange<Date>) -> [PressureSpan] {
        pressureChanges.indices.compactMap { i in
            let start = max(pressureChanges[i].date, domain.lowerBound)
            let end = min(i + 1 < pressureChanges.count ? pressureChanges[i + 1].date : domain.upperBound, domain.upperBound)
            return end > start ? PressureSpan(start: start, end: end, level: pressureChanges[i].level) : nil
        }
    }

    func installSudoersRule() {
        isInstallingRule = true
        ruleError = nil
        SudoersRule.install { [weak self] outcome in
            guard let self else { return }
            isInstallingRule = false
            switch outcome {
            case .installed:
                log.notice("Installed \(SudoersRule.path, privacy: .public)")
                ruleJustInstalled = true
                runPowerMetrics()
            case .canceled:
                break
            case .failed(let message):
                ruleError = message
            }
        }
    }

    func retry() {
        runPowerMetrics()
    }

    private func runPowerMetrics() {
        status = .starting
        powerMetrics.start(
            onSample: { [weak self] in self?.add($0) },
            onExit: { [weak self] failure, samples in self?.powerMetricsStopped(failure, samples: samples) })
    }

    /// Reads the die sensors on a background queue, at the powermetrics interval. Needs no root.
    private func readTemperatures() {
        guard let sensors = DieTemperature() else {
            log.error("No die temperature sensors")
            return
        }
        log.notice("Reading \(sensors.sensorCount) die temperature sensors")
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "temperature", qos: .utility))
        timer.schedule(deadline: .now(), repeating: PowerMetrics.interval)
        timer.setEventHandler { [weak self] in
            guard let sample = sensors.read() else { return }
            DispatchQueue.main.async { self?.add(sample) }
        }
        timer.resume()
        temperatureTimer = timer
    }

    private func powerMetricsStopped(_ failure: PowerMetrics.Failure, samples: Int) {
        switch failure {
        case .needsPassword:
            status = .needsSetup
            if ruleJustInstalled {
                ruleError = "\(SudoersRule.path) is installed, but sudo still asks for a password. "
                    + "Check that /etc/sudoers includes /etc/sudoers.d."
            }
        case .exited(let message):
            log.error("powermetrics stopped after \(samples) samples: \(message, privacy: .public)")
            if samples > 0 {
                // It was working: start it again.
                status = .starting
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.runPowerMetrics() }
            } else {
                status = .failed(message)
            }
        }
        ruleJustInstalled = false
    }

    private func prune(before cutoff: Date) {
        // Keep the last change before the cutoff: it is the level at the start of the window.
        while pressureChanges.count > 1 && pressureChanges[1].date <= cutoff {
            pressureChanges.removeFirst()
        }
        let old = samples.prefix { $0.date < cutoff }.count
        if old > 0 {
            samples.removeFirst(old)
        }
        let oldTemperatures = temperatures.prefix { $0.date < cutoff }.count
        if oldTemperatures > 0 {
            temperatures.removeFirst(oldTemperatures)
        }
    }
}
