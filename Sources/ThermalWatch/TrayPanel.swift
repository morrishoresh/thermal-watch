import AppKit
import SwiftUI

/// Borderless glass panel shown below the status item, used instead of NSPopover. MenuBarAgent tracks a popover
/// attached to a status item: if the app exits while one is shown, the menu bar stays revealed in full-screen Spaces
/// until MenuBarAgent restarts. This panel is not tracked, and only closes when AppDelegate orders it out.
final class TrayPanel: NSPanel {
    private weak var anchor: NSStatusBarButton?
    private var resizeObserver: NSObjectProtocol?
    private let onEscape: () -> Void

    init<Content: View>(rootView: Content, anchor: NSStatusBarButton, onEscape: @escaping () -> Void) {
        self.anchor = anchor
        self.onEscape = onEscape
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let content = rootView
            .background(GlassBackground(cornerRadius: 12))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        contentView = NSHostingView(rootView: content)

        // Keep the top edge pinned below the menu bar when the content changes height.
        resizeObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: self, queue: .main) { [weak self] _ in
            self?.reposition()
        }
    }

    deinit {
        if let resizeObserver { NotificationCenter.default.removeObserver(resizeObserver) }
    }

    override var canBecomeKey: Bool { true }

    /// Esc closes the panel while it is key. Being non-activating, it can be key without activating the app.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == 53 {
            onEscape()
            return
        }
        super.sendEvent(event)
    }

    func show() {
        setContentSize(contentView?.fittingSize ?? .zero)
        reposition()
        orderFrontRegardless()
        makeKey()
    }

    /// Centers the panel under the status item, kept on screen.
    func reposition() {
        guard let button = anchor, let buttonWindow = button.window else { return }
        let buttonFrame = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let visible = (buttonWindow.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        var origin = NSPoint(x: buttonFrame.midX - frame.width / 2, y: buttonFrame.minY - frame.height - 6)
        origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - frame.width - 8)
        if frame.origin != origin { setFrameOrigin(origin) }
        invalidateShadow()
    }
}

/// The system glass material (macOS 26+), falling back to the popover material on older systems.
private struct GlassBackground: NSViewRepresentable {
    let cornerRadius: CGFloat

    func makeNSView(context: Context) -> NSView {
        if #available(macOS 26.0, *) {
            let view = NSGlassEffectView()
            view.style = .regular
            view.cornerRadius = cornerRadius
            return view
        }
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        // Panel loses key when another app is clicked; keep the material from going flat when inactive.
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
