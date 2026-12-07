import ApplicationServices
import CoreGraphics
import Foundation

/// Posts a real key-down / key-up for the "1" key. The focused app receives it, which
/// requires Accessibility permission for whatever process launches this tool.
enum KeyPress {
    /// Carbon `kVK_ANSI_1`.
    static let one: CGKeyCode = 0x12

    static func warnIfUntrusted() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(options) {
            Log.error("Accessibility permission is required to press 1. System Settings > Privacy & Security > Accessibility: enable the app you launch press-one from, then relaunch it.")
        }
    }

    static func tapOne() async {
        await tap(one)
        Log.info("pressed 1")
    }

    private static func tap(_ key: CGKeyCode) async {
        let source = CGEventSource(stateID: .hidSystemState)
        source?.localEventsSuppressionInterval = 0
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false) else {
            Log.error("could not create keyboard event")
            return
        }
        down.post(tap: .cghidEventTap)
        // A zero-length tap is dropped by some apps; hold it briefly.
        try? await Task.sleep(for: .milliseconds(30))
        up.post(tap: .cghidEventTap)
    }
}
