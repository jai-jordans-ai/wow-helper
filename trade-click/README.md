# trade-click

A small macOS command-line copy of press-one. It keeps the timed **1** press, and also clicks through a trade.

Between trades it counts down once a second and presses **1** after a random 45–90 second wait. When a trade window is open it right-clicks the bottom section (the left slot labeled **Will not be traded**). If the other player puts a lockbox in their **Will not be traded** slot, it right-clicks that lockbox and then clicks **Trade**. About 3 seconds later the confirm window asks "Are you sure you want to accept this trade?" and it clicks **Accept**. The 1-press holds until that trade is finished. It does the trade clicks once per trade. The game window has to be on screen for the clicks to land.

It looks at the WoW window every 400ms, plus the time to capture and read the window. Windowed and fullscreen use the same timing. Windowed mode is what makes the window readable.

Each second it prints the seconds until the next **1** and only the step it is on, such as `Can't see a trade window.` or `Can see lockbox. Right clicking.` When the lockbox is in the bottom slot, the cursor moves onto that icon and right-clicks before it clicks Trade.

## Requirements

- macOS 14 (Sonoma) or later
- Swift 5.9+ toolchain (Xcode or Command Line Tools)
- WoW in windowed or borderless windowed mode

## Run

```sh
./run.sh
```

The wrapper builds if needed. The binary is at `.build/release/trade-click`.

To see what it can read, without clicking:

```sh
./run.sh --calibrate
```

## Permissions

Clicks need Accessibility. Reading the trade window needs Screen & System Audio Recording. Enable both for the app you launch from (Terminal, iTerm, Ghostty, VS Code…), then quit and relaunch it.

1. Open **System Settings › Privacy & Security › Accessibility**.
2. Open **System Settings › Privacy & Security › Screen & System Audio Recording**.
3. Enable that app in both, then relaunch it.
