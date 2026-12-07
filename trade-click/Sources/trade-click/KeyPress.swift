import ApplicationServices
import CoreGraphics
import Foundation

/// Posts a real key-down / key-up for the "1" key. The focused app receives it.
enum KeyPress {
    /// Carbon `kVK_ANSI_1`.
    static let one: CGKeyCode = 0x12

    static func tapOne() async {
        let source = CGEventSource(stateID: .hidSystemState)
        source?.localEventsSuppressionInterval = 0
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: one, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: one, keyDown: false) else {
            Log.error("could not create keyboard event")
            return
        }
        down.post(tap: .cghidEventTap)
        // A zero-length tap is dropped by some apps; hold it briefly.
        try? await Task.sleep(for: .milliseconds(30))
        up.post(tap: .cghidEventTap)
    }
}
