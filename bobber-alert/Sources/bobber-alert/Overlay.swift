import AppKit

/// A panel that can never become key or main, so showing it never steals focus.
final class NonActivatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class AlertView: NSView {
    var color = NSColor.systemRed

    override func draw(_ dirtyRect: NSRect) {
        // Thick border around the whole screen.
        let border: CGFloat = 36
        color.withAlphaComponent(0.75).setStroke()
        let borderPath = NSBezierPath(rect: bounds.insetBy(dx: border / 2, dy: border / 2))
        borderPath.lineWidth = border
        borderPath.stroke()

        // Central banner.
        let bannerSize = NSSize(width: min(bounds.width * 0.6, 900), height: 260)
        let banner = NSRect(x: bounds.midX - bannerSize.width / 2, y: bounds.midY - bannerSize.height / 2,
                            width: bannerSize.width, height: bannerSize.height)
        color.withAlphaComponent(0.6).setFill()
        NSBezierPath(roundedRect: banner, xRadius: 32, yRadius: 32).fill()

        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.6)
        shadow.shadowBlurRadius = 8
        shadow.shadowOffset = NSSize(width: 0, height: -3)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 180, weight: .black),
            .foregroundColor: NSColor.white,
            .shadow: shadow,
        ]
        let text = NSAttributedString(string: "BITE!", attributes: attrs)
        let size = text.size()
        text.draw(at: NSPoint(x: banner.midX - size.width / 2, y: banner.midY - size.height / 2))
    }
}

/// Click-through, always-on-top, non-activating overlay shown over fullscreen apps.
@MainActor
final class AlertOverlay {
    private let panel: NonActivatingPanel
    private let view = AlertView()
    private var hideWork: DispatchWorkItem?
    private let duration: TimeInterval

    init(duration: TimeInterval = 1.5) {
        self.duration = duration
        let frame = NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        panel = NonActivatingPanel(contentRect: frame,
                                   styleMask: [.borderless, .nonactivatingPanel],
                                   backing: .buffered, defer: false)
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.ignoresMouseEvents = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        view.frame = NSRect(origin: .zero, size: frame.size)
        view.autoresizingMask = [.width, .height]
        panel.contentView = view
    }

    func flash() {
        // Follow the screen the user is currently looking at (where the mouse is).
        let mouse = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main {
            panel.setFrame(screen.frame, display: false)
        }
        view.needsDisplay = true

        hideWork?.cancel()
        panel.alphaValue = 1
        // orderFrontRegardless shows the panel without activating this app.
        panel.orderFrontRegardless()
        pulse(step: 0)

        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.fadeOut() }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration - 0.25, execute: work)
    }

    private func fadeOut() {
        let panel = self.panel
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.25
            panel.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated {
                panel.orderOut(nil)
                panel.alphaValue = 1
            }
        })
    }

    /// Quick alternating colour flash during the first ~0.6 s to catch the eye.
    private func pulse(step: Int) {
        guard step < 6 else { view.color = .systemRed; view.needsDisplay = true; return }
        view.color = step.isMultiple(of: 2) ? .systemRed : .systemOrange
        view.needsDisplay = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            MainActor.assumeIsolated { self?.pulse(step: step + 1) }
        }
    }
}
