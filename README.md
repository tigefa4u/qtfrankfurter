# qtfrankfurter

Daily exchange rates for the pairs you watch, in one small keyboard-driven window.

![qtfrankfurter showing rates](screens/overview.png)

![the sources pane for a pair](screens/sources.png)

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
| S | Show where the selected rate comes from |
| Ctrl+1 / Ctrl+2 | Overview / Conversion |
| ? or F1 | Show or hide the shortcuts |
| Q | Quit |

Double-clicking a row copies its rate. The window follows the Omarchy theme's colours, popup surfaces, typography scale and control chrome from `colors.toml` and `shell.toml`, light or dark, and the Omarchy language live.

## What it does

- A frameless window with the accent frame, a workspace sidebar, an accented table row, and a monospace title, styled after `tcballard/omarchy-task-manager`'s PanelButton, PlainLabel and derived panel/line/muted palette.
- **Overview** shows the base currency's rate against each watched pair, the day's change, and a 7/30/90-day/1-year/5-year trend line; past a quarter Frankfurter is asked for weekly bars (`group=week`), and past a year for monthly ones (`group=month`), so a five-year range stays a readable 60 points. **Conversion** turns one amount into every pair.
- The base currency, the range, the watched pairs, and the page persist between runs (`~/.config/qtfrankfurter/settings.ini`). Ships English, Danish, and Indonesian; it follows the Omarchy language live.
- **Sources** (`S`) names the central banks behind the selected pair's rate, each with the rate type it publishes (reference, transaction, indicative), its country, and a link to the bank's own page (its terms when it has them, its data page otherwise), plus its own date: a source that published a day earlier than the aggregate is flagged `older`, never passed off as today's. Choosing a bank shows that bank's numbers — the rate, the trend line, and the subtitle all say so — and the choice survives a restart; clearing the filter returns to the aggregate.
- **Show** picks what the table answers for: the latest range, **one date** (`/rates?date=`), or an explicit **from-to span** (`/rates?from=&to=`), which groups by week past a quarter and by month past a year.
- Each currency or asset's symbol comes from `/currency/{code}`, so the conversion reads `Rp 18,428` rather than a bare number, and a pair whose history starts after the window says so instead of drawing a flat line.
- The range picker starts where `/coverage` says the base currency's history begins, so it never offers years that come back empty.
- Says what went wrong in the window when the network or the response fails, instead of showing stale numbers as if they were new.
- Adds and removes pairs from Frankfurter's full catalogue of 219 currencies and 39 other assets (metals and crypto), and holds USD/EUR/GBP/JPY/CNY/SGD/MYR/AUD by default.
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
