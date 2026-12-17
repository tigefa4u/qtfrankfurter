#!/bin/sh
# Qt Quick runtime only: no Rust, no CMake, no compile step.
here=$(cd "$(dirname "$0")" && pwd)
export QML_XHR_ALLOW_FILE_READ=1   # read Omarchy colors.toml + currency catalog
exec qml6 "$here/qml/Main.qml" "$@"
