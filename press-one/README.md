# press-one

A small macOS command-line copy of bobber-alert that does not listen for the fishing
bobber. When you run it, it waits a random time between 60 and 120 seconds, presses **1**,
then repeats. The window you want to receive the key has to be focused.

## Requirements

- macOS 14 (Sonoma) or later
- Swift 5.9+ toolchain (Xcode or Command Line Tools)

## Run

```sh
./run.sh
```

The wrapper builds if needed. The binary is at `.build/release/press-one`.

A fixed interval is the same flag with both ends equal:

```sh
./run.sh --min 60 --max 60
```

## Permission: Accessibility

Pressing 1 uses a system key event, so macOS requires Accessibility permission for the
app you launch from (Terminal, iTerm, Ghostty, VS Code…):

1. Open **System Settings › Privacy & Security › Accessibility**.
2. Enable that app.
3. Quit and relaunch it.
