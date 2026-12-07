# bobber-alert

A small macOS command-line tool that listens **only** to World of Warcraft's audio and
flashes a big **BITE!** overlay on screen when the fishing bobber splashes.

On a bite it presses **F**, waits half a second, then presses **F** again. If 31 seconds
pass with no bite and no F press, it presses **F** once. The game window has to be focused
for those keystrokes to land. The on-screen flash is turned off for now.
Calibration mode (`--calibrate`) only prints levels and does not press keys.

## Requirements

- macOS 14 (Sonoma) or later
- Swift 5.9+ toolchain (Xcode or Command Line Tools)

## Build

```sh
swift build -c release
```

The binary is at `.build/release/bobber-alert`. Or just use the wrapper, which builds if
needed and passes all arguments through:

```sh
./run.sh            # default: auto-detect WoW and listen only to it
./run.sh --sound    # also play the Glass sound on a bite
```

## Permission: Accessibility

Pressing F uses a system key event, so macOS requires Accessibility permission for the
app you launch from (Terminal, iTerm, Ghostty, VS Code…):

1. Open **System Settings › Privacy & Security › Accessibility**.
2. Enable that app.
3. Quit and relaunch it.

The first run prompts for this if it is not already allowed.

## Permission: Screen & System Audio Recording

Audio is captured with ScreenCaptureKit, which requires permission:

1. Open **System Settings › Privacy & Security › Screen & System Audio Recording**.
2. Enable the app you **launch bobber-alert from** (Terminal, iTerm, Ghostty, VS Code…).
3. Quit and relaunch that terminal app.

On first run macOS may prompt you automatically. If capture fails to start, this is
almost always the cause.

## Recommended WoW sound settings

Game Menu › Settings › Audio:

| Setting                      | Value   |
|------------------------------|---------|
| Music                        | **Off** |
| Ambience                     | **Off** |
| Sound Effects                | **100%**|
| Enable Sound in Background   | **On**  |
| Dialog                       | low/off (optional) |

The quieter everything except sound effects is, the cleaner the splash stands out. Fishing
somewhere without crowds/combat nearby helps too.

## Which app is captured

By default bobber-alert captures only the WoW game process. On macOS the client may show
up as `Wow` rather than "World of Warcraft", so matching is by bundle identifier: any app
whose bundle id starts with `com.blizzard.worldofwarcraft`. Only if none is running does it
fall back to an app whose name contains `wow` or `warcraft`. System helpers under
`com.apple.*` (such as `AutoFill (Wow)`) are always excluded, including with `--app`. The
startup log prints the name, bundle id and pid of each captured app.

## Usage

```
bobber-alert [options]

  --app <name>         App to listen to: case-insensitive substring of the app name or
                       bundle id. Default: auto-detect WoW (bundle id
                       com.blizzard.worldofwarcraft*, else name containing "wow"/"warcraft").
                       com.apple.* helpers (e.g. "AutoFill (Wow)") are always excluded.
  --all-audio          Capture whole-system audio instead of a single app (for testing)
  --threshold <ratio>  Trigger when RMS exceeds baseline by this ratio. Default: 11.0 (≈ +20.8 dB)
  --floor <abs>        Minimum absolute RMS (0..1) required to trigger. Default: 0.04
  --cooldown <sec>     Minimum seconds between triggers. Default: 3.0
  --no-filter          Disable the 500 Hz – 5 kHz band-pass emphasis
  --calibrate          Print live RMS / baseline / ratio levels (no alert window)
  --sound              Also play the "Glass" system sound on trigger
  --verbose            Extra logging (audio format, near-misses)
```

Each trigger prints a timestamped log line, e.g.:

```
[2026-11-09 18:02:11.514] BITE  BITE! rms=0.0731 baseline=0.0042 ratio=17.4x (24.8 dB over baseline)
```

### How detection works

Audio is down-mixed to mono, band-passed to ~500 Hz–5 kHz (where the splash lives), and
split into 20 ms frames. Each frame's RMS is compared against the median RMS of the last
~2 s. A bite fires when the frame is both `--threshold` times louder than that baseline
**and** above `--floor`, and at least `--cooldown` seconds have passed since the last one.

## Tuning with `--calibrate`

```sh
./run.sh --calibrate
```

Prints levels four times per second plus a `WOULD TRIGGER` line whenever the current
settings would fire:

```
INFO  rms=0.0039 ( -48.2 dB) baseline=0.0041 ratio=  0.9x | peak250ms rms=0.0052 ratio=  1.3x |################                        |
BITE  WOULD TRIGGER  rms=0.0815 baseline=0.0040 ratio=20.4x
```

1. Fish for a few casts and note the `peak250ms ratio` and `rms` at the splash vs. at idle
   (casting, other sounds).
2. Set `--threshold` comfortably between the idle peaks and the splash peaks.
3. Set `--floor` a bit above the idle `rms` so near-silence noise can't trigger.
4. If the cast sound itself triggers, raise `--threshold`; if splashes are missed, lower it.

To test without WoW running, use `--all-audio` and play some sound.

## Troubleshooting

- **"No running application matching …"** — WoW isn't running, or it isn't identifiable;
  the error lists running apps with their bundle ids. Pass part of the name or bundle id
  with `--app`.
- **No triggers at all** — check the Screen & System Audio Recording permission, make sure
  "Enable Sound in Background" is on, and run `--calibrate` to see levels.
- **Overlay not visible over the game** — run WoW in windowed / windowed-fullscreen mode.
  The overlay is click-through and never takes focus.
