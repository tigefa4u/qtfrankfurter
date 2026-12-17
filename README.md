# qtfrankfurter

A Task-Manager-style desktop window for daily exchange rates, written in **Qt Quick + QML only** — no Rust, no C++, no CMake, no build step.

![qtfrankfurter overview](screens/overview.png)

## Run

```sh
./run.sh
```

Requires Qt 6 (`qml6` from `qt6-declarative`). Tested on Qt 6.12 / Hyprland / Omarchy.

## What it does

- **Overview / Rates** — table of `BASE / QUOTE` pairs with latest rate, day change, 7/30/90-day sparkline, pair search, sortable columns, resizable window.
- **Conversion** — enter an amount, see every target currency converted, add or remove targets from the full 161-currency catalogue.
- **Live theme** — colours are read straight from `~/.local/state/omarchy/current/theme/colors.toml` (`background`, `foreground`, `accent`, `green`, `red`), so the window follows the current Omarchy theme.
- **Settings persist** across restarts (base currency, range, interval, targets, window geometry, page).
- **Keyboard**: `Ctrl+1/2/3` pages · `F5` refresh · `Ctrl+F` amount · `Ctrl+N` add currency · `Ctrl+C` copy rate · `Ctrl+E` copy CSV · `Esc` close.
- Double-click a row copies its rate.

## Data

Rates come from [Frankfurter](https://frankfurter.dev) v2 (`https://api.frankfurter.dev/v2`), the open currency API built on ECB and 132 central-bank reference rates. No API key, no quota. One request per refresh:

```
GET /v2/rates?base=USD&from=2026-11-17&quotes=IDR,EUR,GBP,...
```

That returns `[{date, base, quote, rate}, ...]`. Daily reference data only — not intraday quotes. A live fetch is also what `curl` shows; if the network is offline the app keeps the last data and says so in the footer.

## Layout

```
qml/Main.qml          window, pages, table, conversion
qml/Sparkline.qml     Canvas trend line
qml/Stat.qml          header stat block
qml/Theme.js          colors.toml parser
qml/currencies.json   bundled currency names (ISO code -> name)
run.sh                launcher (sets QML_XHR_ALLOW_FILE_READ=1)
```

## Known limits

- Pure QML has no file-write API: the QtCore `File` type is not exported by the `qml6` runtime and `XMLHttpRequest` `PUT` truncates to zero bytes. **CSV goes to the clipboard**, not to disk.
- The window is frameless; under tiled Hyprland it fills the tile until you float it.
- Frankfurter is a daily reference feed: no bid/ask, no intraday ticks, no weekend rows.

## License

MIT — see [LICENSE](LICENSE).
