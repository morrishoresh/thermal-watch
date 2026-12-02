import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Time allowed for closing the popover to reach MenuBarAgent before the process exits.
    private static let popoverCloseDelay: TimeInterval = 0.3

    private let monitor = Monitor()
    private let popover = NSPopover()
    private var statusItem: NSStatusItem!
    private var terminateSignal: DispatchSourceSignal?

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
        terminateOnSIGTERM()
    }

    /// If the process exits while the popover is shown, MenuBarAgent keeps the menu bar revealed in full-screen Spaces
    /// until MenuBarAgent restarts. The popover is closed first.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard popover.isShown else { return .terminateNow }
        popover.close()
        // A run loop timer, not GCD: terminate may be called from a main-queue block (the SIGTERM handler), and the
        // main queue does not drain while AppKit waits for the reply.
        let timer = Timer(timeInterval: Self.popoverCloseDelay, repeats: false) { _ in
            sender.reply(toApplicationShouldTerminate: true)
        }
        RunLoop.main.add(timer, forMode: .common)
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitor.stop()
    }

    /// SIGTERM (e.g. pkill in build.sh --install) would otherwise exit without going through applicationShouldTerminate.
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
