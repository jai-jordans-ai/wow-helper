import AppKit
import Foundation

// trade-click: when someone trades, right-click the bottom section of the trade
// window. If they put a lockbox in the slot labeled "Will not be traded", right-click
// that lockbox, then click Trade. Three seconds later, click Accept on the confirm dialog.

setvbuf(stdout, nil, _IOLBF, 0)

let config = Config.parse(Array(CommandLine.arguments.dropFirst()))
Log.verbose = config.verbose

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

if !config.calibrate {
    Click.warnIfUntrusted()
}

Log.info(config.calibrate
    ? "trade-click calibrate — reading the trade window, not clicking. Ctrl-C to quit."
    : "trade-click starting — presses 1 on a \(config.min)–\(config.max)s countdown, and on a trade right-clicks the bottom section, then Trade, then Accept")
Log.info("Looks at the WoW window about every half second, plus the time to read it. WoW should be windowed. Ctrl-C to quit.")

let trader = MainActor.assumeIsolated { Trader(config: config) }
let loop = Task { @MainActor in
    while !Task.isCancelled {
        await trader.step()
        try? await Task.sleep(for: .milliseconds(400))
    }
}
let keys: Task<Void, Never>? = config.calibrate ? nil : Task { @MainActor in
    await pressOneCountdown(trader, min: config.min, max: config.max)
}

signal(SIGINT, SIG_IGN)
let sigint = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
sigint.setEventHandler {
    Log.info("Stopping")
    loop.cancel()
    keys?.cancel()
    exit(0)
}
sigint.resume()

app.run()

/// Same wait as press-one: a random gap, a one-second countdown, then the 1 key.
/// Holds the countdown while a trade is being clicked so 1 does not land mid-trade.
@MainActor
func pressOneCountdown(_ trader: Trader, min: Int, max: Int) async {
    while !Task.isCancelled {
        var remaining = Int.random(in: min...max)
        while remaining > 0 && !Task.isCancelled {
            let held = trader.trading
            trader.tick(seconds: remaining, held: held)
            try? await Task.sleep(for: .seconds(1))
            if !held { remaining -= 1 }
        }
        if Task.isCancelled { break }
        while trader.trading && !Task.isCancelled {
            trader.tick(seconds: remaining, held: true)
            try? await Task.sleep(for: .seconds(1))
        }
        if Task.isCancelled { break }
        trader.markPressingOne()
        await KeyPress.tapOne()
    }
}

@MainActor
final class Trader {
    private let config: Config

    /// True while the mouse is being moved or a click is in progress.
    private var busyClicking = false
    var trading: Bool { busyClicking }

    private var secondsLeft: Int?
    private var pressHeld = false
    private var note = "Starting."
    private var lastStatus = ""
    private var missing = 0
    /// Cooldowns only. The step itself is chosen from the latest screenshot.
    private var lastRightClick: ContinuousClock.Instant?
    private var lastTradeClick: ContinuousClock.Instant?
    private var lastAcceptClick: ContinuousClock.Instant?

    func tick(seconds: Int, held: Bool) {
        secondsLeft = seconds
        pressHeld = held
        showStatus(force: true)
    }

    func markPressingOne() {
        secondsLeft = 0
        pressHeld = false
        note = "Pressing 1."
        showStatus(force: true)
    }

    init(config: Config) {
        self.config = config
    }

    func step() async {
        let scene: Scene?
        do {
            scene = try await Watch.look(appName: config.appName)
        } catch let error as WatchError {
            Log.error(error.description)
            exit(1)
        } catch {
            Log.error(error.localizedDescription)
            exit(1)
        }

        guard let scene else {
            missing += 1
            if missing >= 3 { lastRightClick = nil }
            note = "Can't see WoW client."
            showStatus()
            return
        }
        missing = 0

        if config.calibrate {
            note = scene.detail
            showStatus()
            return
        }

        // Each look picks the step from this screenshot. Nothing is skipped because an
        // earlier look already moved the cursor or clicked.
        if let accept = scene.confirmAccept {
            if !Click.isNear(accept, within: 6) {
                note = "Moving the cursor onto Accept."
                showStatus(force: true)
                await performClick { await Click.glide(to: accept) }
                return
            }
            note = "Can see trade confirmation. Clicking it."
            showStatus(force: true)
            if cooled(&lastAcceptClick, for: .milliseconds(900)) {
                await performClick { await Click.perform(.left, at: accept) }
            }
            return
        }

        if scene.pickLock {
            note = "Can see Pick Lock. Clicking Trade."
            showStatus(force: true)
            if let trade = scene.tradeButton, cooled(&lastTradeClick, for: .milliseconds(900)) {
                await performClick { await Click.glide(to: trade); await Click.perform(.left, at: trade) }
            }
            return
        }

        guard scene.tradeOpen else {
            lastRightClick = nil
            note = "Can't see a trade window."
            showStatus()
            return
        }

        guard let slot = scene.theirSlot else {
            note = "Can see trade window. Can't see their slot."
            showStatus()
            return
        }

        // Hover is not finished just because we moved once. Compare the cursor to the
        // slot on this look, and move again when it is off the icon.
        if !Click.isNear(slot, within: 5) {
            note = "Moving the cursor onto their slot."
            showStatus(force: true)
            await performClick { await Click.glide(to: slot) }
            return
        }

        guard scene.lockbox != nil else {
            lastRightClick = nil
            note = "Cursor is over their slot."
            showStatus()
            return
        }

        guard cooled(&lastRightClick, for: .milliseconds(900)) else {
            note = "Can see lockbox. Waiting for Pick Lock."
            showStatus()
            return
        }
        note = "Can see lockbox. Right clicking."
        showStatus(force: true)
        await performClick { await Click.perform(.right, at: slot) }
    }

    /// True when this action has not run within `interval`. Records the time when it is due.
    private func cooled(_ last: inout ContinuousClock.Instant?, for interval: Duration) -> Bool {
        let ready = last.map { ContinuousClock.now - $0 >= interval } ?? true
        if ready { last = .now }
        return ready
    }

    private func performClick(_ work: () async -> Void) async {
        busyClicking = true
        await focusWoW()
        await work()
        busyClicking = false
    }

    private func showStatus(force: Bool = false) {
        let clock: String
        if let secondsLeft {
            clock = pressHeld ? "\(secondsLeft)s held" : "\(secondsLeft)s"
        } else {
            clock = "starting"
        }
        let line = "\(clock) — \(note)"
        if !force && line == lastStatus { return }
        lastStatus = line
        Log.plain(line)
    }

    private func focusWoW() async {
        let running = NSWorkspace.shared.runningApplications.first { app in
            let bundle = app.bundleIdentifier?.lowercased() ?? ""
            let name = app.localizedName?.lowercased() ?? ""
            if let wanted = config.appName?.lowercased() {
                return bundle.contains(wanted) || name.contains(wanted)
            }
            return bundle.hasPrefix(Watch.wowBundlePrefix) || name.contains("warcraft") || name == "wow"
        }
        running?.activate()
        try? await Task.sleep(for: .milliseconds(120))
    }
}

struct Config {
    var appName: String?
    var min = 45
    var max = 90
    var calibrate = false
    var verbose = false

    static let usage = """
    trade-click — presses 1 on a timer, and clicks through a WoW trade.

    Between trades it counts down and presses 1, same as press-one.
    On a trade, right-clicks the bottom section. If the other player puts a lockbox
    in the slot labeled "Will not be traded", right-clicks that lockbox, then clicks Trade.
    About 3 seconds later, clicks Accept on "Are you sure you want to accept this trade?"
    The 1-press waits until that trade is finished.

    USAGE: trade-click [options]

    OPTIONS:
      --min <sec>    Shortest wait before each 1. Default: 45
      --max <sec>    Longest wait before each 1. Default: 90
      --app <name>   App to watch: case-insensitive substring of the app name or
                     bundle id. Default: World of Warcraft.
      --calibrate    Print what it sees. Does not click or press 1.
      --verbose      Extra logging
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
            case "--app": c.appName = value(a)
            case "--calibrate": c.calibrate = true
            case "--verbose": c.verbose = true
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
