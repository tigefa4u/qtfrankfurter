# qtfrankfurter

Daily exchange rates for the pairs you watch, in one small keyboard-driven window.

![qtfrankfurter showing rates](screens/rates.png)

Rates come from [Frankfurter](https://frankfurter.dev) v2, the open currency API built on ECB and 132 central-bank reference rates: no key, no quota, daily data.

## Install

```sh
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release
cmake --install build --prefix ~/.local
```

Then open **qtfrankfurter** from the app launcher, or run `qtfrankfurter`.

## Shortcuts

| Key | Action |
| --- | --- |
| Space | Fetch the latest rates |
| Up / Down | Move between pairs |
| A | Add a pair (ISO code, for example `CHF`) |
| C | Copy the selected rate |
| E | Copy every rate as CSV |
| ? | Show or hide the shortcuts |
| Q | Quit |

Double-clicking a row copies its rate. The window follows the Omarchy theme's colours, light or dark, and the Omarchy language live.

## What it does

- Shows the base currency's rate against each watched pair, the day's change, and a 30-day trend line.
- Says what went wrong in the window when the network or the response fails, instead of showing stale numbers as if they were new.
- Adds and removes pairs from the full 161-currency catalogue Frankfurter serves, and holds USD/EUR/GBP/JPY/CNY/SGD/MYR/AUD by default.
- Copies a rate as `1 USD = 18412 IDR (2026-12-17)`, or the whole set as CSV, to the clipboard.
- Reads rates over the network in the background, never on the GUI thread, so the window stays responsive while it fetches.

Frankfurter publishes central-bank reference rates once a day, so there is no intraday tick and no weekend row; the app says so rather than pretending otherwise.

## Build and test

```sh
bin/build   # CMake into build/
bin/test    # builds, then runs ctest offscreen
```

Requires Qt 6 (Core, Network, Qml, Quick, QuickControls2) and CMake. The tests use a local HTTP server, a temporary theme and language, and no network.

## Layout

```
src/main.cpp        app setup, theme, language, the offscreen screenshot hook
src/backend.*       fetching, the rows, and what the window says
src/theme.*         the Omarchy palette and Hyprland's rounding, live
src/translator.*    the Omarchy language, live
src/Main.qml        the window, the table, the dialogs, every key
src/Sparkline.qml   the trend line
src/i18n/*.json     English and Danish catalogs
share/              .desktop entry and icon
```

## License

MIT. The starter files come from the Omarchy app templates (Omacut, Monologue and the other Omarchy apps), Copyright (c) David Heinemeier Hansson, under the same license.
