.pragma library

// Minimal reader for Omarchy colors.toml: flat `key = "#rrggbb"` lines only.
function parse(text) {
    var out = ({});
    if (!text)
        return out;
    var lines = String(text).split(/\r?\n/);
    for (var i = 0; i < lines.length; i++) {
        var line = lines[i].replace(/#.*$/, "").trim();
        var m = /^([A-Za-z0-9_]+)\s*=\s*"([^"]+)"/.exec(line);
        if (m)
            out[m[1]] = m[2];
    }
    return out;
}

function pick(tokens, key, fallback) {
    var value = tokens ? tokens[key] : undefined;
    return value && /^#[0-9a-fA-F]{6}$/.test(value) ? value : fallback;
}
