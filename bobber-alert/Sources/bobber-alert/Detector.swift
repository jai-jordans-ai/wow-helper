import Foundation

/// RBJ-cookbook biquad (Direct Form I).
struct Biquad {
    private var b0: Float = 1, b1: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0
    private var x1: Float = 0, x2: Float = 0, y1: Float = 0, y2: Float = 0

    static func highpass(freq: Double, sampleRate: Double, q: Double = 0.7071) -> Biquad {
        let w0 = 2 * Double.pi * freq / sampleRate
        let alpha = sin(w0) / (2 * q)
        let c = cos(w0)
        let a0 = 1 + alpha
        var f = Biquad()
        f.b0 = Float(((1 + c) / 2) / a0)
        f.b1 = Float((-(1 + c)) / a0)
        f.b2 = Float(((1 + c) / 2) / a0)
        f.a1 = Float((-2 * c) / a0)
        f.a2 = Float((1 - alpha) / a0)
        return f
    }

    static func lowpass(freq: Double, sampleRate: Double, q: Double = 0.7071) -> Biquad {
        let w0 = 2 * Double.pi * freq / sampleRate
        let alpha = sin(w0) / (2 * q)
        let c = cos(w0)
        let a0 = 1 + alpha
        var f = Biquad()
        f.b0 = Float(((1 - c) / 2) / a0)
        f.b1 = Float((1 - c) / a0)
        f.b2 = Float(((1 - c) / 2) / a0)
        f.a1 = Float((-2 * c) / a0)
        f.a2 = Float((1 - alpha) / a0)
        return f
    }

    mutating func process(_ x: Float) -> Float {
        let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2 = x1; x1 = x
        y2 = y1; y1 = y
        return y
    }
}

/// Splits incoming mono audio into ~20 ms frames, computes RMS, and fires when a frame's
/// RMS jumps well above the rolling median baseline of the last ~2 s.
/// Not thread-safe: feed it from a single serial queue.
final class SplashDetector {
    struct Frame {
        let rms: Float
        let baseline: Float
        let ratio: Float
    }

    private let config: Config
    private let onTrigger: (Frame) -> Void

    private var sampleRate: Double = 0
    private var frameLength = 960
    private var hp = Biquad()
    private var lp = Biquad()

    private var sumSquares: Double = 0
    private var count = 0

    private var history: [Float] = []
    private var historyIndex = 0
    private var historyCapacity = 100
    private var lastTrigger: CFAbsoluteTime = 0

    // Calibration stats
    private var calibPeakRMS: Float = 0
    private var calibPeakRatio: Float = 0
    private var calibLast: CFAbsoluteTime = 0

    private static let frameSeconds = 0.020
    private static let baselineSeconds = 2.0
    private static let minBaseline: Float = 1e-5

    init(config: Config, onTrigger: @escaping (Frame) -> Void) {
        self.config = config
        self.onTrigger = onTrigger
    }

    private func configure(sampleRate sr: Double) {
        sampleRate = sr
        frameLength = max(1, Int(sr * Self.frameSeconds))
        historyCapacity = max(10, Int(Self.baselineSeconds / Self.frameSeconds))
        history.removeAll(keepingCapacity: true)
        historyIndex = 0
        hp = .highpass(freq: 500, sampleRate: sr)
        lp = .lowpass(freq: min(5000, sr * 0.45), sampleRate: sr)
        sumSquares = 0
        count = 0
        Log.debug("detector configured: sampleRate=\(Int(sr)) frame=\(frameLength) samples, baseline window=\(historyCapacity) frames")
    }

    func process(mono samples: UnsafeBufferPointer<Float>, sampleRate sr: Double) {
        if sr != sampleRate { configure(sampleRate: sr) }
        for var s in samples {
            if config.bandpass {
                s = lp.process(hp.process(s))
            }
            sumSquares += Double(s * s)
            count += 1
            if count >= frameLength {
                let rms = Float((sumSquares / Double(count)).squareRoot())
                sumSquares = 0
                count = 0
                handleFrame(rms: rms)
            }
        }
    }

    private func handleFrame(rms: Float) {
        let warm = history.count >= historyCapacity / 2
        let baseline = max(median(), Self.minBaseline)
        let ratio = rms / baseline
        let frame = Frame(rms: rms, baseline: baseline, ratio: ratio)

        // Push after computing the ratio so the spike doesn't raise its own baseline.
        if history.count < historyCapacity {
            history.append(rms)
        } else {
            history[historyIndex] = rms
            historyIndex = (historyIndex + 1) % historyCapacity
        }

        let now = CFAbsoluteTimeGetCurrent()
        let hit = warm && ratio >= config.threshold && rms >= config.floor
        let cooledDown = now - lastTrigger >= config.cooldown

        if config.calibrate {
            calibrate(frame: frame, hit: hit && cooledDown, now: now)
        } else if config.verbose && ratio >= config.threshold * 0.5 && rms >= config.floor * 0.5 {
            Log.debug(String(format: "near-miss rms=%.4f baseline=%.4f ratio=%.1fx", rms, baseline, ratio))
        }

        if hit && cooledDown {
            lastTrigger = now
            onTrigger(frame)
        }
    }

    private func calibrate(frame: Frame, hit: Bool, now: CFAbsoluteTime) {
        calibPeakRMS = max(calibPeakRMS, frame.rms)
        calibPeakRatio = max(calibPeakRatio, frame.ratio)
        if hit {
            Log.write(.bite, String(format: "WOULD TRIGGER  rms=%.4f baseline=%.4f ratio=%.1fx", frame.rms, frame.baseline, frame.ratio))
        }
        guard now - calibLast >= 0.25 else { return }
        calibLast = now
        let db = 20 * log10(max(frame.rms, 1e-9))
        let barLen = max(0, min(40, Int((db + 80) / 2)))
        let bar = String(repeating: "#", count: barLen).padding(toLength: 40, withPad: " ", startingAt: 0)
        Log.info(String(format: "rms=%.4f (%6.1f dB) baseline=%.4f ratio=%5.1fx | peak250ms rms=%.4f ratio=%5.1fx |%@|",
                        frame.rms, db, frame.baseline, frame.ratio, calibPeakRMS, calibPeakRatio, bar))
        calibPeakRMS = 0
        calibPeakRatio = 0
    }

    private func median() -> Float {
        guard !history.isEmpty else { return 0 }
        let sorted = history.sorted()
        return sorted[sorted.count / 2]
    }
}
