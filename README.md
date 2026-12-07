# wow-helper

macOS helpers for World of Warcraft. Each tool is its own Swift package.

| Folder | What it does |
| --- | --- |
| `bobber-alert` | Listens to WoW audio and presses F when the fishing bobber splashes. |
| `press-one` | Waits a random interval, presses 1, and repeats. |
| `trade-click` | Presses 1 on a countdown, and on a trade right-clicks the bottom slot, clicks Trade, then Accepts the confirm. |

Build either one from its folder:

```sh
cd bobber-alert && ./run.sh
cd press-one && ./run.sh
cd trade-click && ./run.sh
```
