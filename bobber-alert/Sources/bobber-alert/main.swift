import AppKit
import Foundation

// bobber-alert: reads app audio via ScreenCaptureKit and, on a bite, presses F,
// waits 0.5s, then presses F again. If 31s pass with no bite and no F, it presses
// F once. The on-screen flash is commented out for now.

setvbuf(stdout, nil, _IOLBF, 0)

let config = Config.parse(Array(CommandLine.arguments.dropFirst()))
Log.verbose = config.verbose

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

// Screen flash overlay, off for now.
// Top-level code runs on the main thread at startup, so it's safe to assert main-actor
// isolation for constructing AppKit objects.
// let overlay: AlertOverlay? = MainActor.assumeIsolated {
//     config.calibrate ? nil : AlertOverlay(duration: 1.5)
// }

// Presses are serialized so a bite and the 31s timeout can't overlap.
let keys: IdleF? = MainActor.assumeIsolated {
    config.calibrate ? nil : IdleF()
}

let detector = SplashDetector(config: config) { frame in
    Log.write(.bite, String(format: "BITE! rms=%.4f baseline=%.4f ratio=%.1fx (%.1f dB over baseline)",
                            frame.rms, frame.baseline, frame.ratio, 20 * log10(frame.ratio)))
    // Called on the capture queue; hop to the main actor before touching AppKit.
    Task { @MainActor in
        // overlay?.flash()
        if config.sound { NSSound(named: "Glass")?.play() }
        // Calibration only watches levels; it must not send keys.
        keys?.onBite()
    }
}

let capture = AudioCapture(config: config, detector: detector)

Log.info("bobber-alert starting — on a bite: press F, wait 0.5s, press F; if nothing for 31s, press F once")
if !config.calibrate {
    KeyPress.warnIfUntrusted()
}
Log.info(String(format: "threshold=%.1fx floor=%.4f cooldown=%.1fs bandpass=%@%@",
                config.threshold, config.floor, config.cooldown,
                config.bandpass ? "500Hz-5kHz" : "off", config.calibrate ? " [CALIBRATE]" : ""))

Task {
    do {
        try await capture.start()
        if config.calibrate {
            Log.info("Calibration mode: cast your line and watch the levels. Ctrl-C to quit.")
        } else {
            await MainActor.run { keys?.start() }
            Log.info("Waiting for splashes… Ctrl-C to quit.")
        }
    } catch let error as CaptureError {
        Log.error(error.description)
        exit(1)
    } catch {
        Log.error("Failed to start capture: \(error.localizedDescription)")
        Log.error("Grant Screen Recording permission to your terminal: System Settings > Privacy & Security > Screen & System Audio Recording, then relaunch the terminal.")
        exit(1)
    }
}

signal(SIGINT, SIG_IGN)
let sigint = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
sigint.setEventHandler {
    Log.info("Stopping")
    Task {
        await capture.stop()
        exit(0)
    }
}
sigint.resume()

app.run()

/// Remembers the last bite or F press. After 31s of neither, presses F once.
@MainActor
final class IdleF {
    private var lastActivity = ContinuousClock.now
    private var tail: Task<Void, Never>?
    private var idleQueued = false
    private let idle: Duration = .seconds(31)

    func start() {
        mark()
        Task { await self.watch() }
    }

    /// A splash was heard. Double-tap F, and restart the 31s wait from the last press.
    func onBite() {
        mark()
        enqueue {
            await KeyPress.doubleTapF()
            self.mark()
        }
    }

    private func mark() {
        lastActivity = ContinuousClock.now
    }

    private func enqueue(_ work: @escaping @MainActor () async -> Void) {
        let previous = tail
        tail = Task { @MainActor in
            await previous?.value
            await work()
        }
    }

    private func watch() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
            guard !idleQueued else { continue }
            guard ContinuousClock.now - lastActivity >= idle else { continue }
            idleQueued = true
            enqueue {
                defer { self.idleQueued = false }
                // A bite may have landed while this press was waiting its turn.
                guard ContinuousClock.now - self.lastActivity >= self.idle else { return }
                Log.info("31s with no bite and no F, pressing F once")
                await KeyPress.tapF()
                self.mark()
            }
        }
    }
}
