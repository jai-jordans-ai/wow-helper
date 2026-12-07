import AppKit
import Foundation

// press-one: on launch, waits a random 60–120 seconds, presses 1, and repeats.
// The focused window receives the key.

setvbuf(stdout, nil, _IOLBF, 0)

let config = Config.parse(Array(CommandLine.arguments.dropFirst()))

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

KeyPress.warnIfUntrusted()
Log.info("press-one starting — presses 1 after a random \(config.min)–\(config.max)s wait, then repeats")
Log.info("Focus the window that should receive 1. Ctrl-C to quit.")

let loop = Task { @MainActor in
    while !Task.isCancelled {
        var remaining = Int.random(in: config.min...config.max)
        while remaining > 0 && !Task.isCancelled {
            Log.info("next 1 in \(remaining)s")
            try? await Task.sleep(for: .seconds(1))
            remaining -= 1
        }
        if Task.isCancelled { break }
        await KeyPress.tapOne()
    }
}

signal(SIGINT, SIG_IGN)
let sigint = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
sigint.setEventHandler {
    Log.info("Stopping")
    loop.cancel()
    exit(0)
}
sigint.resume()

app.run()

struct Config {
    var min: Int = 60
    var max: Int = 120

    static let usage = """
    press-one — presses the 1 key after a random wait, then repeats.
    The target window must be focused.

    USAGE: press-one [options]

    OPTIONS:
      --min <sec>    Shortest wait before each press. Default: 60
      --max <sec>    Longest wait before each press. Default: 120
      -h, --help     Show this help
    """

    static func parse(_ args: [String]) -> Config {
        var c = Config()
        var i = 0
        func value(_ flag: String) -> String {
            i += 1
            guard i < args.count else { fail("missing value for \(flag)") }
            return args[i]
        }
        func number(_ flag: String) -> Int {
            let v = value(flag)
            guard let n = Int(v) else { fail("invalid number for \(flag): \(v)") }
            return n
        }
        while i < args.count {
            let a = args[i]
            switch a {
            case "--min": c.min = number(a)
            case "--max": c.max = number(a)
            case "-h", "--help":
                print(usage)
                exit(0)
            default:
                fail("unknown option: \(a)")
            }
            i += 1
        }
        if c.min < 1 { fail("--min must be >= 1") }
        if c.max < c.min { fail("--max must be >= --min") }
        return c
    }

    private static func fail(_ msg: String) -> Never {
        FileHandle.standardError.write(Data("error: \(msg)\n\n\(usage)\n".utf8))
        exit(2)
    }
}
