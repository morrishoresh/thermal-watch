import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let monitor = Monitor()
    private var statusItem: NSStatusItem!
    private var panel: TrayPanel?
    private var terminateSignal: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePanel)

        monitor.onPressureChange = { [weak self] in self?.showPressure($0) }
        monitor.start()
        showPressure(monitor.pressure)
        terminateOnSIGTERM()
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitor.stop()
    }

    /// SIGTERM (e.g. pkill in build.sh --install) would otherwise exit without applicationWillTerminate, which stops
    /// powermetrics.
    private func terminateOnSIGTERM() {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { NSApp.terminate(nil) }
        source.resume()
        terminateSignal = source
    }

    /// Template thermometer at nominal pressure; in the thermal pressure color while throttled.
    private func showPressure(_ pressure: ThermalPressure) {
        guard let button = statusItem?.button else { return }
        let size = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        let image: NSImage?
        if pressure.isThrottling {
            image = NSImage(systemSymbolName: "thermometer.high", accessibilityDescription: "CPU throttled by heat")?
                .withSymbolConfiguration(size.applying(.init(paletteColors: [NSColor(Palette.throttled(pressure))])))
            image?.isTemplate = false
        } else {
            image = NSImage(systemSymbolName: "thermometer.medium", accessibilityDescription: "CPU not throttled")?
                .withSymbolConfiguration(size)
            image?.isTemplate = true
        }
        button.image = image
        button.toolTip = "Thermal pressure: \(pressure.name)"
    }

    /// The panel closes only when the status item is clicked again or Esc is pressed, so it can stay open while
    /// working in other apps.
    @objc private func togglePanel() {
        if panel != nil {
            closePanel()
            return
        }
        guard let button = statusItem.button else { return }
        // Fresh content each time so the Launch at Login state is current.
        let panel = TrayPanel(rootView: MonitorView(monitor: monitor), anchor: button) { [weak self] in
            self?.closePanel()
        }
        panel.show()
        self.panel = panel
    }

    private func closePanel() {
        panel?.orderOut(nil)
        panel = nil
    }
}
