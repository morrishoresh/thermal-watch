import AppKit
import Charts
import ServiceManagement
import SwiftUI

/// The panel shown from the menu-bar icon.
struct MonitorView: View {
    let monitor: Monitor
    /// The time under the pointer in any of the time charts; all of them show it. (`@State` is a macro in this SDK
    /// and Command Line Tools don't ship its plugin, so the property wrapper is declared directly.)
    private var hover = State<Date?>(initialValue: nil)
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        TimelineView(.periodic(from: .now, by: PowerMetrics.interval)) { timeline in
            content(now: timeline.date)
        }
        .onDisappear { hover.wrappedValue = nil }
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        let palette = Palette(colorScheme)
        let domain = monitor.chartDomain(now: now)
        let spans = monitor.pressureSpans(in: domain)
        let throttled = spans.filter { $0.level.isThrottling }
        let hovered = monitor.samples.nearest(to: hover.wrappedValue)
        let hoveredTemperature = monitor.temperatures.nearest(to: hover.wrappedValue)
        VStack(alignment: .leading, spacing: 16) {
            StatusHeader(monitor: monitor, palette: palette)
            if monitor.status == .needsSetup {
                SetupCard(monitor: monitor)
            }
            PressureStrip(spans: spans, domain: domain, hover: hover.projectedValue, palette: palette)
            if let latest = monitor.temperatures.last {
                TemperatureChart(samples: monitor.temperatures, shown: hoveredTemperature ?? latest,
                                 time: hoveredTemperature?.date, domain: domain, throttled: throttled,
                                 showsTimes: monitor.samples.isEmpty, hover: hover.projectedValue, palette: palette)
            }
            if let latest = monitor.samples.last {
                FrequencyChart(samples: monitor.samples, shown: hovered ?? latest, time: hovered?.date, domain: domain,
                               throttled: throttled, hover: hover.projectedValue, palette: palette)
                PowerChart(samples: monitor.samples, shown: hovered ?? latest, time: hovered?.date, domain: domain,
                           throttled: throttled, hover: hover.projectedValue, palette: palette)
                CoreLoadChart(sample: hovered ?? latest, time: hovered?.date, palette: palette)
            } else {
                NoSamples(status: monitor.status)
            }
            Footer(monitor: monitor)
        }
        .padding(16)
        .frame(width: 400)
    }
}

// MARK: - Sections

private struct StatusHeader: View {
    let monitor: Monitor
    let palette: Palette

    var body: some View {
        let throttling = monitor.pressure.isThrottling
        HStack(spacing: 10) {
            Image(systemName: throttling ? "thermometer.high" : "checkmark.circle.fill")
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(throttling ? palette.pressure(monitor.pressure) : palette.good)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(throttling ? "CPU throttled by heat" : "Not throttled")
                    .font(.headline)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var detail: String {
        let time = Date.FormatStyle().hour().minute()
        if let since = monitor.throttledSince {
            return "Thermal pressure \(monitor.pressure.name) since \(since.formatted(time))"
        }
        if let end = monitor.lastThrottleEnd {
            return "Thermal pressure Nominal · last throttled at \(end.formatted(time))"
        }
        return "Thermal pressure Nominal"
    }
}

private struct SetupCard: View {
    let monitor: Monitor

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("CPU frequency, power and core load come from powermetrics, which runs as root.")
                .font(.callout)
            Text("Allow asks for an administrator password once and adds \(SudoersRule.path), which lets only "
                 + "this command run without a password:")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(SudoersRule.command)
                .font(.caption.monospaced())
                .textSelection(.enabled)
            HStack(spacing: 10) {
                Button(monitor.isInstallingRule ? "Waiting for password…" : "Allow…") {
                    monitor.installSudoersRule()
                }
                .buttonStyle(.borderedProminent)
                .disabled(monitor.isInstallingRule)
                if let error = monitor.ruleError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary.opacity(0.6)))
    }
}

private struct NoSamples: View {
    let status: Monitor.Status

    var body: some View {
        Text(status == .starting ? "Waiting for the first powermetrics sample…"
             : "CPU frequency, power and core load show here once powermetrics runs.")
            .font(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding()
            .frame(maxWidth: .infinity, minHeight: 96)
            .background(RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary))
    }
}

private struct Footer: View {
    let monitor: Monitor
    /// Read again whenever the panel opens, since the login item can also be changed in System Settings.
    private var launchAtLogin = State(initialValue: SMAppService.mainApp.status == .enabled)  // see MonitorView.hover

    var body: some View {
        HStack(spacing: 8) {
            Text(statusText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .textSelection(.enabled)
            Spacer(minLength: 8)
            if case .failed = monitor.status {
                Button("Retry") { monitor.retry() }
            }
            Toggle("Launch at Login", isOn: Binding(get: { launchAtLogin.wrappedValue }, set: setLaunchAtLogin))
                .toggleStyle(.checkbox)
            Button("Activity Monitor") { openActivityMonitor() }
            Button("Quit") { NSApp.terminate(nil) }
        }
        .controlSize(.small)
        .onAppear { launchAtLogin.wrappedValue = SMAppService.mainApp.status == .enabled }
    }

    private func openActivityMonitor() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            log.error("Launch at login toggle failed: \(error.localizedDescription, privacy: .public)")
            NSAlert(error: error).runModal()
        }
        if on && SMAppService.mainApp.status == .requiresApproval {
            // Turned off in System Settings › General › Login Items: only the user can turn it back on there.
            SMAppService.openSystemSettingsLoginItems()
        }
        launchAtLogin.wrappedValue = SMAppService.mainApp.status == .enabled
    }

    private var statusText: String {
        switch monitor.status {
        case .starting: "Starting powermetrics…"
        case .running: "powermetrics, every \(Int(PowerMetrics.interval)) s"
        case .needsSetup: "powermetrics needs root"
        case .failed(let message): "powermetrics: \(message)"
        }
    }
}

// MARK: - Charts

private struct PressureStrip: View {
    let spans: [Monitor.PressureSpan]
    let domain: ClosedRange<Date>
    @Binding var hover: Date?
    let palette: Palette

    var body: some View {
        let current = hover.flatMap { date in spans.last { $0.start <= date }?.level } ?? spans.last?.level ?? .nominal
        VStack(alignment: .leading, spacing: 6) {
            ChartHeader(title: "Thermal pressure", time: hover)
            HStack(spacing: 12) {
                ForEach([ThermalPressure.nominal, .moderate, .heavy, .trapping], id: \.self) { level in
                    let isCurrent = level == current || (level == .trapping && current == .sleeping)
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(palette.pressure(level))
                            .frame(width: 8, height: 8)
                        Text(level == .trapping && current == .sleeping ? ThermalPressure.sleeping.name : level.name)
                            .fontWeight(isCurrent ? .semibold : .regular)
                            .foregroundStyle(isCurrent ? .primary : .secondary)
                    }
                }
            }
            .font(.caption)
            Chart {
                ForEach(spans) { span in
                    RectangleMark(xStart: .value("Start", span.start), xEnd: .value("End", span.end),
                                  yStart: .value("Bottom", 0), yEnd: .value("Top", 1))
                        .foregroundStyle(palette.pressure(span.level))
                }
                if let hover {
                    HoverRule(date: hover)
                }
            }
            .chartXScale(domain: domain)
            .chartYScale(domain: 0...1)
            .chartXAxis(.hidden)
            .chartYAxis {
                // No labels, but the same width as the other charts' labels, so the time axes line up.
                AxisMarks(position: .leading, values: [0]) { _ in
                    AxisValueLabel { Color.clear.frame(width: axisLabelWidth, height: 1) }
                }
            }
            .chartPlotStyle { $0.clipShape(RoundedRectangle(cornerRadius: 3)) }
            .trackHover($hover)
            .frame(height: 12)
        }
    }
}

private struct TemperatureChart: View {
    let samples: [TemperatureSample]
    /// The hovered sample, or the latest.
    let shown: TemperatureSample
    /// The hovered sample's time; nil when not hovering.
    let time: Date?
    let domain: ClosedRange<Date>
    let throttled: [Monitor.PressureSpan]
    /// Only while it is the last time chart, without the powermetrics charts below it.
    let showsTimes: Bool
    @Binding var hover: Date?
    let palette: Palette

    private static let names = ["Max", "Average"]

    var body: some View {
        let points = LinePoint.series(samples) { [("Max", $0.maxCelsius), ("Average", $0.averageCelsius)] }
        let values = points.map(\.value)
        let bottom = min(20, ((values.min() ?? 20) / 10).rounded(.down) * 10)
        let top = max(60, ((values.max() ?? 0) / 10).rounded(.up) * 10)
        VStack(alignment: .leading, spacing: 6) {
            ChartHeader(title: "Die temperature", time: time)
            HStack(spacing: 14) {
                SeriesValue(color: palette.series(0), name: "Max", value: celsius(shown.maxCelsius))
                SeriesValue(color: palette.series(1), name: "Average", value: celsius(shown.averageCelsius))
            }
            Chart {
                ThrottleBands(spans: throttled, palette: palette)
                ForEach(points) { point in
                    LineMark(x: .value("Time", point.date), y: .value("°C", point.value),
                             series: .value("Line", point.line))
                        .foregroundStyle(by: .value("Sensor", point.series))
                        .lineStyle(lineStyle)
                }
                if let time {
                    HoverRule(date: time)
                }
            }
            .chartForegroundStyleScale(domain: Self.names, range: Self.names.indices.map(palette.series))
            .chartLegend(.hidden)
            .timeAxes(domain: domain, bottom: bottom, top: top, showsTimes: showsTimes) { "\(Int($0.rounded()))°" }
            .trackHover($hover)
            .frame(height: showsTimes ? 104 : 90)
        }
    }
}

private struct FrequencyChart: View {
    let samples: [PowerSample]
    /// The hovered sample, or the latest.
    let shown: PowerSample
    /// The hovered sample's time; nil when not hovering.
    let time: Date?
    let domain: ClosedRange<Date>
    let throttled: [Monitor.PressureSpan]
    @Binding var hover: Date?
    let palette: Palette

    var body: some View {
        let names = samples.last?.clusters.map(\.name) ?? []
        let points = LinePoint.series(samples) { $0.clusters.map { ($0.name, $0.mhz) } }
        let top = max(1000, ((points.map(\.value).max() ?? 0) / 1000).rounded(.up) * 1000)
        VStack(alignment: .leading, spacing: 6) {
            ChartHeader(title: "CPU frequency", time: time)
            HStack(spacing: 14) {
                ForEach(Array(names.enumerated()), id: \.offset) { index, name in
                    SeriesValue(color: palette.series(index), name: name,
                                value: mhz(shown.clusters.first { $0.name == name }?.mhz))
                }
            }
            Chart {
                ThrottleBands(spans: throttled, palette: palette)
                ForEach(points) { point in
                    LineMark(x: .value("Time", point.date), y: .value("MHz", point.value),
                             series: .value("Line", point.line))
                        .foregroundStyle(by: .value("Cluster", point.series))
                        .lineStyle(lineStyle)
                }
                if let time {
                    HoverRule(date: time)
                }
            }
            .chartForegroundStyleScale(domain: names, range: names.indices.map(palette.series))
            .chartLegend(.hidden)
            .timeAxes(domain: domain, top: top, showsTimes: false) { $0.formatted(.number.precision(.fractionLength(0))) }
            .trackHover($hover)
            .frame(height: 90)
        }
    }
}

private struct PowerChart: View {
    let samples: [PowerSample]
    let shown: PowerSample
    let time: Date?
    let domain: ClosedRange<Date>
    let throttled: [Monitor.PressureSpan]
    @Binding var hover: Date?
    let palette: Palette

    private static let names = ["CPU", "GPU"]

    var body: some View {
        let points = LinePoint.series(samples) { [("CPU", $0.cpuWatts), ("GPU", $0.gpuWatts)] }
        let peak = points.map(\.value).max() ?? 0
        let top = [1.0, 2, 5, 10, 15, 20, 30, 40, 50, 60, 80, 100, 150, 200].first { $0 >= peak } ?? peak
        VStack(alignment: .leading, spacing: 6) {
            ChartHeader(title: "Power", time: time)
            HStack(spacing: 14) {
                SeriesValue(color: palette.series(0), name: "CPU", value: watts(shown.cpuWatts))
                SeriesValue(color: palette.series(1), name: "GPU", value: watts(shown.gpuWatts))
                HStack(spacing: 5) {
                    Text("Combined").foregroundStyle(.secondary)
                    Text(watts(shown.combinedWatts)).fontWeight(.medium)
                }
                .font(.caption.monospacedDigit())
            }
            Chart {
                ThrottleBands(spans: throttled, palette: palette)
                ForEach(points) { point in
                    LineMark(x: .value("Time", point.date), y: .value("W", point.value),
                             series: .value("Line", point.line))
                        .foregroundStyle(by: .value("Source", point.series))
                        .lineStyle(lineStyle)
                }
                if let time {
                    HoverRule(date: time)
                }
            }
            .chartForegroundStyleScale(domain: Self.names, range: Self.names.indices.map(palette.series))
            .chartLegend(.hidden)
            .timeAxes(domain: domain, top: top, showsTimes: true) { $0.formatted(.number.precision(.fractionLength(0...1))) }
            .trackHover($hover)
            .frame(height: 104)
        }
    }
}

private struct CoreLoadChart: View {
    let sample: PowerSample
    let time: Date?
    let palette: Palette
    private var hoveredCPU = State<Int?>(initialValue: nil)  // see MonitorView.hover

    private struct Bar: Identifiable {
        let core: PowerSample.Core
        let cluster: String
        var id: Int { core.cpu }
    }

    var body: some View {
        let names = sample.clusters.map(\.name)
        let bars = sample.clusters.flatMap { cluster in cluster.cores.map { Bar(core: $0, cluster: cluster.name) } }
            .sorted { $0.core.cpu < $1.core.cpu }
        let hovered = bars.first { $0.core.cpu == hoveredCPU.wrappedValue }
        let barWidth = min(24, 300 / CGFloat(max(bars.count, 1)) * 0.6)
        VStack(alignment: .leading, spacing: 6) {
            ChartHeader(title: "Core load", time: time)
            HStack(spacing: 14) {
                if let hovered {
                    HStack(spacing: 5) {
                        Text("CPU \(hovered.core.cpu)").fontWeight(.medium)
                        Text("\(hovered.cluster) · \(percent(hovered.core.active)) active at \(mhz(hovered.core.mhz))")
                            .foregroundStyle(.secondary)
                    }
                    .font(.caption.monospacedDigit())
                } else {
                    ForEach(Array(sample.clusters.enumerated()), id: \.offset) { index, cluster in
                        SeriesValue(color: palette.series(index), name: cluster.name, value: percent(cluster.active),
                                    key: .bar)
                    }
                }
            }
            Chart(bars) { bar in
                BarMark(x: .value("CPU", String(bar.core.cpu)), y: .value("Active", bar.core.active * 100),
                        width: .fixed(barWidth))
                    .foregroundStyle(by: .value("Cluster", bar.cluster))
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
                    .opacity(hoveredCPU.wrappedValue == nil || hoveredCPU.wrappedValue == bar.core.cpu ? 1 : 0.45)
            }
            .chartForegroundStyleScale(domain: names, range: names.indices.map(palette.series))
            .chartLegend(.hidden)
            .chartYScale(domain: 0...100)
            .chartYAxis {
                AxisMarks(position: .leading, values: [0, 50, 100]) { value in
                    AxisGridLine(stroke: hairline)
                    AxisValueLabel {
                        Text("\(value.as(Int.self) ?? 0)%").frame(width: axisLabelWidth, alignment: .trailing)
                    }
                }
            }
            .chartXAxis {
                AxisMarks { _ in AxisValueLabel() }
            }
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .onContinuousHover { phase in
                            guard case .active(let location) = phase, let plot = proxy.plotFrame else {
                                hoveredCPU.wrappedValue = nil
                                return
                            }
                            let x = location.x - geometry[plot].origin.x
                            hoveredCPU.wrappedValue = proxy.value(atX: x, as: String.self).flatMap { Int($0) }
                        }
                }
            }
            .frame(height: 84)
        }
    }
}

// MARK: - Chart parts

private let axisLabelWidth: CGFloat = 36
private let hairline = StrokeStyle(lineWidth: 0.5)
private let lineStyle = StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)

private struct ChartHeader: View {
    let title: String
    /// Hovered time; nil shows nothing.
    let time: Date?

    var body: some View {
        HStack {
            Text(title).font(.caption.weight(.semibold))
            Spacer()
            if let time {
                Text(time, format: .dateTime.hour().minute().second())
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// A legend entry that also shows the series' value at the hovered time, or the latest value.
private struct SeriesValue: View {
    enum Key { case line, bar }

    let color: Color
    let name: String
    let value: String
    var key = Key.line

    var body: some View {
        HStack(spacing: 5) {
            switch key {
            case .line: Capsule().fill(color).frame(width: 12, height: 2)
            case .bar: RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8)
            }
            Text(name).foregroundStyle(.secondary)
            Text(value).fontWeight(.medium)
        }
        .font(.caption.monospacedDigit())
    }
}

/// Throttled stretches, shaded behind a time chart's lines in their thermal pressure color.
private struct ThrottleBands: ChartContent {
    let spans: [Monitor.PressureSpan]
    let palette: Palette

    var body: some ChartContent {
        ForEach(spans) { span in
            RectangleMark(xStart: .value("Start", span.start), xEnd: .value("End", span.end))
                .foregroundStyle(palette.wash(span.level))
        }
    }
}

private struct HoverRule: ChartContent {
    let date: Date

    var body: some ChartContent {
        RuleMark(x: .value("Time", date))
            .foregroundStyle(Color.secondary)
            .lineStyle(StrokeStyle(lineWidth: 1))
    }
}

private struct LinePoint: Identifiable {
    let id: String
    let date: Date
    let series: String
    /// The series plus a run number, so the line breaks where samples are missing (sleep, a restart).
    let line: String
    let value: Double

    static func series<Sample: TimedSample>(_ samples: [Sample],
                                            values: (Sample) -> [(String, Double?)]) -> [LinePoint] {
        var points: [LinePoint] = []
        var run = 0
        var previous: Date?
        for sample in samples {
            if let previous, sample.date.timeIntervalSince(previous) > 3 * PowerMetrics.interval {
                run += 1
            }
            previous = sample.date
            for case let (name, value?) in values(sample) {
                points.append(LinePoint(id: "\(name) \(sample.date.timeIntervalSinceReferenceDate)", date: sample.date,
                                        series: name, line: "\(name) \(run)", value: value))
            }
        }
        return points
    }
}

private extension View {
    /// Time axis and value axis shared by the time charts: hairline grid, value labels of the same width.
    func timeAxes(domain: ClosedRange<Date>, bottom: Double = 0, top: Double, showsTimes: Bool,
                  label: @escaping (Double) -> String) -> some View {
        chartXScale(domain: domain)
            .chartYScale(domain: bottom...top)
            .chartXAxis {
                // A gridline every 2 minutes; every minute while the window is shorter than 5 minutes.
                let minutes = domain.upperBound.timeIntervalSince(domain.lowerBound) > 300 ? 2 : 1
                AxisMarks(values: .stride(by: .minute, count: minutes)) { _ in
                    AxisGridLine(stroke: hairline)
                    if showsTimes {
                        AxisValueLabel(format: .dateTime.hour().minute())
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine(stroke: hairline)
                    AxisValueLabel {
                        Text(label(value.as(Double.self) ?? 0)).frame(width: axisLabelWidth, alignment: .trailing)
                    }
                }
            }
    }

    /// Writes the time under the pointer, in a time chart's plot area, to `date`.
    func trackHover(_ date: Binding<Date?>) -> some View {
        chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        guard case .active(let location) = phase, let plot = proxy.plotFrame else {
                            date.wrappedValue = nil
                            return
                        }
                        let x = location.x - geometry[plot].origin.x
                        date.wrappedValue = (0...geometry[plot].width).contains(x)
                            ? proxy.value(atX: x, as: Date.self) : nil
                    }
            }
        }
    }
}

private extension Array where Element: TimedSample {
    /// The sample closest to `date`, if one is within three sample intervals of it.
    func nearest(to date: Date?) -> Element? {
        guard let date,
              let sample = self.min(by: { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }),
              abs(sample.date.timeIntervalSince(date)) <= 3 * PowerMetrics.interval
        else { return nil }
        return sample
    }
}

private func watts(_ value: Double?) -> String {
    value.map { String(format: "%.1f W", $0) } ?? "–"
}

private func celsius(_ value: Double) -> String {
    String(format: "%.1f °C", value)
}

private func mhz(_ value: Double?) -> String {
    value.map { "\(Int($0.rounded()).formatted()) MHz" } ?? "–"
}

private func percent(_ ratio: Double) -> String {
    "\(Int((ratio * 100).rounded()))%"
}

// MARK: - Palette

/// The dataviz reference palette: categorical slots for series, yellow-orange-red for thermal pressure, status
/// colors for the header. Light and dark steps are validated against the popover's surfaces.
struct Palette {
    private let seriesColors: [Color]
    private let pressureColors: [Color]
    private let washOpacity: Double
    let good = Color(hex: 0x0AAC23)

    init(_ scheme: ColorScheme) {
        let dark = scheme == .dark
        // Slots 1-7. Slot 8 (red) is left out so that no series looks like throttling.
        seriesColors = (dark
            ? [0x338CED, 0xE76624, 0x00A888, 0xD28E05, 0xE24D8B, 0x0AAC23, 0x9887EF]
            : [0x257DE0, 0xF47230, 0x00B894, 0xF2A600, 0xEE7FAC, 0x008A17, 0x6A4CE2]).map(Color.init(hex:))
        // Moderate, heavy, trapping: yellow, orange, red in both modes, so severity reads from the hue. Neighboring
        // levels stay distinguishable with full color vision and under color blindness. Sleeping shares the red.
        pressureColors = [Color.primary.opacity(0.12)] + Self.throttledPressureHex.map(Color.init(hex:))
        washOpacity = dark ? 0.22 : 0.2
    }

    /// Moderate, heavy, trapping. Same in light and dark mode; also used for the menu-bar icon.
    static let throttledPressureHex = [0xF2C94C, 0xFD7E14, 0xE03131]

    /// The pressure color of a throttled level, for views outside SwiftUI's color scheme.
    static func throttled(_ level: ThermalPressure) -> Color {
        Color(hex: throttledPressureHex[min(max(level.rawValue - 1, 0), throttledPressureHex.count - 1)])
    }

    func series(_ index: Int) -> Color { seriesColors[min(index, seriesColors.count - 1)] }

    func pressure(_ level: ThermalPressure) -> Color { pressureColors[min(level.rawValue, pressureColors.count - 1)] }

    func wash(_ level: ThermalPressure) -> Color { pressure(level).opacity(washOpacity) }
}

extension Color {
    init(hex: Int) {
        self.init(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}
