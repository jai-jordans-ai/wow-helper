import Foundation

struct Config {
    var appName: String? = nil      // nil = auto-detect WoW (see AudioCapture.matchApps)
    var allAudio = false
    var threshold: Float = 11.0     // RMS ratio over baseline (11x ≈ +20.8 dB)
    var floor: Float = 0.04         // absolute RMS floor (band-passed, 0...1 full scale)
    var cooldown: Double = 3.0      // seconds between triggers
    var calibrate = false
    var sound = false
    var verbose = false
    var bandpass = true

    static let usage = """
    bobber-alert — when the WoW fishing bobber splashes, presses F, waits 0.5s,
    and presses F again. If 31s pass with no bite and no F, presses F once.
    The game window must be focused.

    USAGE: bobber-alert [options]

    OPTIONS:
      --app <name>         App to listen to: case-insensitive substring of the app name or
                           bundle id. Default: auto-detect WoW (bundle id
                           com.blizzard.worldofwarcraft*, else name containing "wow"/"warcraft").
                           com.apple.* helpers (e.g. "AutoFill (Wow)") are always excluded.
      --all-audio          Capture whole-system audio instead of a single app (for testing)
      --threshold <ratio>  Trigger when RMS exceeds baseline by this ratio. Default: 11.0
      --floor <abs>        Minimum absolute RMS (0..1) required to trigger. Default: 0.04
      --cooldown <sec>     Minimum seconds between triggers. Default: 3.0
      --no-filter          Disable the 500 Hz – 5 kHz band-pass emphasis
      --calibrate          Print live RMS / baseline / ratio levels (no alert window)
      --sound              Also play the "Glass" system sound on trigger
      --verbose            Extra logging
      -h, --help           Show this help
    """

    static func parse(_ args: [String]) -> Config {
        var c = Config()
        var i = 0
        func value(_ flag: String) -> String {
            i += 1
            guard i < args.count else { fail("missing value for \(flag)") }
            return args[i]
        }
        func number<T: LosslessStringConvertible>(_ flag: String) -> T {
            let v = value(flag)
            guard let n = T(v) else { fail("invalid number for \(flag): \(v)") }
            return n
        }
        while i < args.count {
            let a = args[i]
            switch a {
            case "--app": c.appName = value(a)
            case "--all-audio": c.allAudio = true
            case "--threshold": c.threshold = number(a)
            case "--floor": c.floor = number(a)
            case "--cooldown": c.cooldown = number(a)
            case "--no-filter": c.bandpass = false
            case "--calibrate": c.calibrate = true
            case "--sound": c.sound = true
            case "--verbose", "-v": c.verbose = true
            case "-h", "--help":
                print(usage)
                exit(0)
            default:
                fail("unknown option: \(a)")
            }
            i += 1
        }
        if c.threshold <= 1 { fail("--threshold must be > 1") }
        if c.floor < 0 { fail("--floor must be >= 0") }
        if c.cooldown < 0 { fail("--cooldown must be >= 0") }
        return c
    }

    private static func fail(_ msg: String) -> Never {
        FileHandle.standardError.write(Data("error: \(msg)\n\n\(usage)\n".utf8))
        exit(2)
    }
}
