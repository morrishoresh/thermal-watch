import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let monitor = Monitor()
    private let popover = NSPopover()
    private var statusItem: NSStatusItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePanel)

        let host = NSHostingController(rootView: MonitorView(monitor: monitor))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        popover.behavior = .transient

        monitor.onPressureChange = { [weak self] in self?.showPressure($0) }
        monitor.start()
        showPressure(monitor.pressure)
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitor.stop()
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

    @objc private func togglePanel() {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            NSApp.activate()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    }
}
