import ApplicationServices
import CoreGraphics
import Foundation

/// Posts real key-down / key-up events. The focused app receives them, which requires
/// Accessibility permission for whatever process launches this tool.
enum KeyPress {
    /// Carbon `kVK_ANSI_F`.
    static let f: CGKeyCode = 0x03
    /// Pause between the two F taps.
    static let gap: Duration = .milliseconds(500)

    static func warnIfUntrusted() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(options) {
            Log.error("Accessibility permission is required to press F. System Settings > Privacy & Security > Accessibility: enable the app you launch bobber-alert from, then relaunch it.")
        }
    }

    /// One F tap.
    static func tapF() async {
        await tap(f)
        Log.info("pressed F")
    }

    /// Tap F, wait `gap`, tap F again.
    static func doubleTapF() async {
        await tap(f)
        Log.info("pressed F, waiting 0.5s")
        try? await Task.sleep(for: gap)
        await tap(f)
        Log.info("pressed F again")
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
