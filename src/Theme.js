.pragma library

// Copied from tcballard/omarchy-task-manager's Theme.js: read a numeric
// shell.toml token with fallback and clamping, without losing QML reactivity.
function number(tokens, key, fallback, low, high) {
    var raw = tokens ? tokens[key] : undefined;
    var value = Number(raw);
    if (raw === undefined || raw === null || raw === "" || !isFinite(value))
        value = fallback;
    return Math.max(low, Math.min(high, value));
}
