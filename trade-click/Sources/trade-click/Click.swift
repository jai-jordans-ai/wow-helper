import ApplicationServices
import CoreGraphics
import Foundation

/// Posts a real mouse click. `point` is in global display coordinates: origin at the
/// top-left of the main display, y growing downward (the same space CGEvent uses).
enum Click {
    enum Button {
        case left, right
    }

    static func warnIfUntrusted() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(options) {
            Log.error("Accessibility permission is required to click. System Settings > Privacy & Security > Accessibility: enable the app you launch trade-click from, then relaunch it.")
        }
    }

    static func location() -> CGPoint? {
        CGEvent(source: nil)?.location
    }

    static func isNear(_ point: CGPoint, within radius: CGFloat = 20) -> Bool {
        guard let cursor = location() else { return false }
        return hypot(cursor.x - point.x, cursor.y - point.y) <= radius
    }

    /// Slides the cursor from where it is now onto `point`, so the move is visible.
    static func glide(to point: CGPoint) async {
        let source = CGEventSource(stateID: .hidSystemState)
        source?.localEventsSuppressionInterval = 0
        let start = CGEvent(source: nil)?.location ?? point
        let steps = 14
        for i in 1...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let p = CGPoint(
                x: start.x + (point.x - start.x) * t,
                y: start.y + (point.y - start.y) * t
            )
            CGWarpMouseCursorPosition(p)
            CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)?
                .post(tap: .cghidEventTap)
            try? await Task.sleep(for: .milliseconds(28))
        }
        // Rest on the icon so the right-click is clearly on the lockbox.
        try? await Task.sleep(for: .milliseconds(280))
    }

    static func perform(_ button: Button, at point: CGPoint) async {
        let source = CGEventSource(stateID: .hidSystemState)
        source?.localEventsSuppressionInterval = 0
        CGWarpMouseCursorPosition(point)
        post(type: .mouseMoved, button: .left, at: point, source: source)
        try? await Task.sleep(for: .milliseconds(80))
        switch button {
        case .left:
            post(type: .leftMouseDown, button: .left, at: point, source: source)
            try? await Task.sleep(for: .milliseconds(45))
            post(type: .leftMouseUp, button: .left, at: point, source: source)
        case .right:
            // Button number has to be set or WoW receives this as a left click.
            post(type: .rightMouseDown, button: .right, at: point, source: source)
            try? await Task.sleep(for: .milliseconds(70))
            post(type: .rightMouseUp, button: .right, at: point, source: source)
        }
    }

    private static func post(type: CGEventType, button: CGMouseButton, at point: CGPoint, source: CGEventSource?) {
        guard let event = CGEvent(
            mouseEventSource: source,
            mouseType: type,
            mouseCursorPosition: point,
            mouseButton: button
        ) else { return }
        let number: Int64
        switch button {
        case .right: number = 1
        case .center: number = 2
        default: number = 0
        }
        event.setIntegerValueField(.mouseEventButtonNumber, value: number)
        event.setIntegerValueField(.mouseEventClickState, value: type == .mouseMoved ? 0 : 1)
        event.post(tap: .cghidEventTap)
    }
}
