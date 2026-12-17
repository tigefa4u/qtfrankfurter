import QtQuick
import QtQuick.Controls
import QtQuick.Window
import QtQuick.Layouts
import QtCore
import "Theme.js" as Theme

ApplicationWindow {
    id: root
    width: 1120
    height: 760
    minimumWidth: 640
    minimumHeight: 420
    visible: true
    title: "qtfrankfurter"
    color: bg
    flags: Qt.Window | Qt.FramelessWindowHint

    Settings {
        id: prefs
        category: "qtfrankfurter"
        property string base: "USD"
        property int rangeDays: 30
        property int intervalMs: 60000
        property real amount: 1
        property real windowWidth: 1120
        property real windowHeight: 760
        property string targets: "IDR,EUR,GBP,JPY,CNY,SGD,MYR,AUD"
        property string page: "overview"
    }

    // ---- Palette: colors.toml of the live Omarchy theme.
    property var tokens: ({})
    property color bg: Theme.pick(tokens, "background", "#15181e")
    property color fg: Theme.pick(tokens, "foreground", "#e3e7ee")
    property color accent: Theme.pick(tokens, "accent", "#8cb4fa")
    property color faint: Qt.tint(bg, Qt.rgba(fg.r, fg.g, fg.b, 0.05))
    property color line: Qt.tint(bg, Qt.rgba(fg.r, fg.g, fg.b, 0.14))
    property color muted: Qt.tint(bg, Qt.rgba(fg.r, fg.g, fg.b, 0.62))
    property color up: Theme.pick(tokens, "green", "#66c07a")
    property color down: Theme.pick(tokens, "red", "#e97870")
    property int baseSize: 12
    property string mono: "monospace"

    // ---- State
    property string base: prefs.base
    property var targets: prefs.targets.split(",").filter(function (c) { return c.length === 3; })
    property int rangeDays: prefs.rangeDays
    property int intervalMs: prefs.intervalMs
    property real amount: prefs.amount
    property bool paused: false
    property bool busy: false
    property var latest: ({})
    property var previous: ({})
    property var series: ({})
    property var catalog: []
    property string status: "Starting"
    property string lastUpdate: "—"
    property int selected: 0
    property string page: prefs.page
    property string filter: ""

    Component.onCompleted: {
        loadTheme();
        loadCatalog();
        width = Math.max(640, prefs.windowWidth);
        height = Math.max(420, prefs.windowHeight);
        refresh();
    }

    function loadTheme() {
        let home = StandardPaths.writableLocation(StandardPaths.HomeLocation);
        let xhr = new XMLHttpRequest();
        xhr.open("GET", home + "/.local/state/omarchy/current/theme/colors.toml", false);
        xhr.send();
        if (xhr.status === 0 || xhr.status === 200)
            tokens = Theme.parse(xhr.responseText);
    }
    function loadCatalog() {
        let xhr = new XMLHttpRequest();
        xhr.open("GET", Qt.resolvedUrl("currencies.json"), false);
        xhr.send();
        if (xhr.status !== 0 && xhr.status !== 200)
            return;
        try {
            let all = JSON.parse(xhr.responseText);
            catalog = all.filter(function (c) { return c.type === "currency"; })
                         .map(function (c) { return { code: c.iso_code, name: c.name }; });
        } catch (e) { catalog = []; }
    }
    function nameOf(code) {
        for (let i = 0; i < catalog.length; i++)
            if (catalog[i].code === code)
                return catalog[i].name;
        return code;
    }

    property var active: {
        let out = [];
        for (let i = 0; i < targets.length; i++)
            if (targets[i] !== base && targets[i].length === 3)
                out.push(targets[i]);
        return out;
    }

    // ---- Rows: latest rate, daily change, sparkline series.
    property var rows: {
        let result = [];
        for (let i = 0; i < active.length; i++) {
            let q = active[i];
            let now = latest[q];
            if (!now)
                continue;
            let prev = previous[q];
            let pts = series[q] || [];
            let lo = Infinity, hi = -Infinity;
            for (let k = 0; k < pts.length; k++) {
                lo = Math.min(lo, pts[k].rate);
                hi = Math.max(hi, pts[k].rate);
            }
            result.push({
                quote: q,
                name: nameOf(q),
                rate: now.rate,
                date: now.date,
                pct: prev ? (now.rate / prev - 1) * 100 : null,
                points: pts,
                lo: lo,
                hi: hi
            });
        }
        return result;
    }
    property var visibleRows: filter.length
        ? rows.filter(function (r) { return r.quote.indexOf(filter.toUpperCase()) === 0 || r.name.toLowerCase().indexOf(filter.toLowerCase()) >= 0; })
        : rows
    property var current: visibleRows.length ? visibleRows[Math.min(selected, visibleRows.length - 1)] : null

    function formatRate(value) {
        if (!isFinite(value))
            return "—";
        if (value >= 1000) return value.toFixed(0);
        if (value >= 100) return value.toFixed(2);
        if (value >= 1) return value.toFixed(4);
        return value.toFixed(6);
    }
    function formatMoney(value) {
        if (!isFinite(value))
            return "—";
        let decimals = value >= 1000 ? 0 : value >= 10 ? 2 : value >= 1 ? 3 : 5;
        return value.toLocaleString(Qt.locale(), "f", decimals);
    }
    function formatPct(value) {
        if (value === null || !isFinite(value))
            return "—";
        return (value > 0 ? "+" : "") + value.toFixed(2) + "%";
    }
    function pctColor(value) {
        if (value === null || !isFinite(value)) return muted;
        if (value > 0.0001) return up;
        if (value < -0.0001) return down;
        return muted;
    }
    function savePrefs() {
        prefs.base = base;
        prefs.rangeDays = rangeDays;
        prefs.intervalMs = intervalMs;
        prefs.amount = amount;
        prefs.targets = targets.join(",");
        prefs.windowWidth = width;
        prefs.windowHeight = height
        prefs.page = page;
    }

    function refresh() {
        if (busy || paused || active.length === 0)
            return;
        busy = true;
        status = "Fetching rates";
        let start = new Date();
        start.setDate(start.getDate() - rangeDays);
        let xhr = new XMLHttpRequest();
        xhr.onreadystatechange = function () {
            if (xhr.readyState !== XMLHttpRequest.DONE)
                return;
            busy = false;
            if (xhr.status !== 200) {
                status = xhr.status === 0 ? "Offline · showing last data" : "API error " + xhr.status;
                return;
            }
            let payload;
            try { payload = JSON.parse(xhr.responseText); }
            catch (e) { status = "Malformed response"; return; }
            let byQuote = ({});
            for (let i = 0; i < payload.length; i++) {
                let row = payload[i];
                if (!byQuote[row.quote])
                    byQuote[row.quote] = [];
                byQuote[row.quote].push({ date: row.date, rate: row.rate });
            }
            let newest = ({}), prior = ({}), ordered = ({});
            for (let q in byQuote) {
                let list = byQuote[q];
                ordered[q] = list;
                newest[q] = list[list.length - 1];
                if (list.length > 1)
                    prior[q] = list[list.length - 2].rate;
            }
            series = ordered;
            latest = newest;
            previous = prior;
            lastUpdate = new Date().toTimeString().slice(0, 8);
            status = "Live · api.frankfurter.dev/v2 · " + active.length + " pairs";
        };
        xhr.open("GET", "https://api.frankfurter.dev/v2/rates?base=" + base
                 + "&from=" + start.toISOString().slice(0, 10)
                 + "&quotes=" + active.join(","));
        xhr.send();
    }

    function setBase(code) {
        base = code;
        savePrefs();
        refresh();
    }
    function knownCode(code) {
        for (let i = 0; i < catalog.length; i++)
            if (catalog[i].code === code)
                return true;
        return false;
    }
    function commitAdd() {
        let code = addField.text.trim().toUpperCase();
        if (!knownCode(code)) {
            status = "Unknown currency " + (code || "—");
            return;
        }
        addTarget(code);
        addField.text = "";
    }
    function addTarget(code) {
        if (!code || targets.indexOf(code) >= 0)
            return;
        targets = targets.concat([code]);
        savePrefs();
        if (code !== base)
            refresh();
    }
    function removeTarget(code) {
        targets = targets.filter(function (c) { return c !== code; });
        savePrefs();
    }
    function copyCsv() {
        let text = "date,base,quote,rate\n";
        let rowsOut = 0;
        for (let q in series)
            for (let i = 0; i < series[q].length; i++) {
                text += series[q][i].date + "," + base + "," + q + "," + series[q][i].rate + "\n";
                rowsOut++;
            }
        clipboard.text = text;
        clipboard.selectAll();
        clipboard.copy();
        status = "Copied CSV to clipboard · " + rowsOut + " rows";
    }
    function copySelected() {
        if (!current)
            return;
        clipboard.text = "1 " + base + " = " + formatRate(current.rate) + " " + current.quote
                + " (" + current.date + ", api.frankfurter.dev)";
        clipboard.selectAll();
        clipboard.copy();
        status = "Copied " + current.quote;
    }
    TextEdit { id: clipboard; visible: false }

    Timer {
        interval: root.intervalMs
        running: !root.paused
        repeat: true
        onTriggered: root.refresh()
    }

    // ---- Chrome
    header: Rectangle {
        height: 56
        color: root.bg
        MouseArea {
            anchors.fill: parent
            onPressed: root.startSystemMove()
        }
        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 10
            anchors.rightMargin: 48
            spacing: 8
            ToolButton {
                text: "☰"
                onClicked: sidebar.visible = !sidebar.visible
            }
            Text {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: "QTFRANKFURTER"
                elide: Text.ElideRight
                color: root.accent
                font.pixelSize: root.baseSize
                font.family: root.mono
                font.bold: true
                font.letterSpacing: 1
            }
            Button {
                visible: root.width >= 760
                text: "Convert"
                onClicked: root.page = "convert"
            }
            Button {
                visible: root.width >= 760
                text: "Refresh now"
                onClicked: root.refresh()
            }
            Button {
                visible: root.width >= 760
                text: root.paused ? "Resume" : "Pause"
                onClicked: root.paused = !root.paused
            }
            ToolButton {
                text: "⋮"
                onClicked: windowMenu.popup()
            }
        }
        ToolButton {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            width: 40
            text: "×"
            font.pixelSize: 22
            onClicked: {
                root.savePrefs();
                root.close();
            }
        }
        Rectangle {
            anchors.bottom: parent.bottom
            width: parent.width
            height: 1
            color: root.line
        }
    }
    Rectangle {
        z: 100
        anchors.fill: parent
        color: "transparent"
        border.width: 2
        border.color: root.accent
    }
    MouseArea {
        z: 110
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        width: 18
        height: 18
        cursorShape: Qt.SizeFDiagCursor
        onPressed: root.startSystemResize(Qt.RightEdge | Qt.BottomEdge)
        onReleased: root.savePrefs()
        Text {
            anchors.centerIn: parent
            text: "◢"
            color: root.muted
            font.pixelSize: 12
        }
    }
    Shortcut {
        sequence: "Escape"
        enabled: !windowMenu.visible
        onActivated: { root.savePrefs(); root.close(); }
    }
    Shortcut {
        sequence: "F5"
        onActivated: root.refresh()
    }
    Shortcut { sequence: "Ctrl+1"; onActivated: root.page = "overview" }
    Shortcut { sequence: "Ctrl+2"; onActivated: root.page = "rates" }
    Shortcut { sequence: "Ctrl+3"; onActivated: root.page = "convert" }
    Shortcut { sequence: "Ctrl+C"; enabled: !amountField.activeFocus; onActivated: root.copySelected() }
    Shortcut { sequence: "Ctrl+E"; onActivated: root.copyCsv() }
    Shortcut { sequence: "Ctrl+F"; onActivated: amountField.forceActiveFocus() }
    Shortcut { sequence: "Ctrl+N"; onActivated: { root.page = "convert"; addField.forceActiveFocus(); } }

    Menu {
        id: windowMenu
        MenuItem { text: "Copy rates as CSV"; onTriggered: root.copyCsv() }
        MenuItem { text: "Copy selected rate"; onTriggered: root.copySelected() }
        MenuSeparator {}
        MenuItem { text: "About"; onTriggered: about.open() }
    }

    Dialog {
        id: about
        title: "qtfrankfurter"
        modal: true
        anchors.centerIn: parent
        width: 400
        contentItem: Text {
            text: "Qt Quick + QML only, no Rust worker, no build step.\n"
                + "Rates: api.frankfurter.dev/v2 (ECB + 132 central banks).\n"
                + "Daily reference data · no API key · no quota.\n"
                + "Theme read live from Omarchy colors.toml.\n"
                + "No file-write API exists in pure QML, so CSV goes to the clipboard."
            color: root.fg
            font.pixelSize: 12
            font.family: root.mono
            wrapMode: Text.WordWrap
            padding: 14
        }
        standardButtons: Dialog.Ok
    }

    // ---- Shell
    RowLayout {
        anchors.fill: parent
        spacing: 0

        Rectangle {
            id: sidebar
            Layout.preferredWidth: 208
            Layout.fillHeight: true
            color: root.faint
            visible: root.width >= 860
            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 12
                spacing: 6
                Text {
                    text: "WORKSPACE"
                    color: root.muted
                    font.pixelSize: 11
                    font.family: root.mono
                    font.letterSpacing: 1
                }
                Repeater {
                    model: [
                        { name: "Overview", page: "overview", mark: "◷" },
                        { name: "Rates", page: "rates", mark: "▦" },
                        { name: "Conversion", page: "convert", mark: "⇄" }
                    ]
                    delegate: Button {
                        required property var modelData
                        Layout.fillWidth: true
                        Layout.preferredHeight: 34
                        text: modelData.mark + "   " + modelData.name
                        checkable: true
                        checked: root.page === modelData.page
                        flat: true
                        contentItem: Text {
                            leftPadding: 10
                            text: parent.text
                            color: parent.checked ? root.accent : root.fg
                            font.pixelSize: 12
                            font.family: root.mono
                            font.bold: parent.checked
                            verticalAlignment: Text.AlignVCenter
                            elide: Text.ElideRight
                        }
                        background: Rectangle {
                            color: parent.checked
                                ? Qt.tint(root.bg, Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.12))
                                : "transparent"
                        }
                        onClicked: {
                    root.page = modelData.page;
                    root.savePrefs();
                }
                    }
                }
                Item { Layout.fillHeight: true }
                Text { text: "Base currency"; color: root.muted; font.pixelSize: 12; font.family: root.mono }
                ComboBox {
                    id: baseBox
                    Layout.fillWidth: true
                    model: ["USD", "EUR", "GBP", "JPY", "CNY", "SGD", "AUD", "CHF"]
                    Component.onCompleted: currentIndex = Math.max(0, model.indexOf(root.base))
                    onActivated: root.setBase(currentText)
                }
                Text { text: "Range"; color: root.muted; font.pixelSize: 12; font.family: root.mono }
                ComboBox {
                    Layout.fillWidth: true
                    model: ["7 days", "30 days", "90 days"]
                    Component.onCompleted: currentIndex = [7, 30, 90].indexOf(root.rangeDays)
                    onActivated: {
                        root.rangeDays = [7, 30, 90][currentIndex];
                        root.savePrefs();
                        root.refresh();
                    }
                }
                Text { text: "Refresh interval"; color: root.muted; font.pixelSize: 12; font.family: root.mono }
                ComboBox {
                    Layout.fillWidth: true
                    model: ["1 minute", "5 minutes", "15 minutes"]
                    Component.onCompleted: currentIndex = [60000, 300000, 900000].indexOf(root.intervalMs)
                    onActivated: {
                        root.intervalMs = [60000, 300000, 900000][currentIndex];
                        root.savePrefs();
                    }
                }
                Text {
                    text: "v0.1.0 · Preview"
                    color: root.muted
                    font.pixelSize: 11
                    font.family: root.mono
                    Layout.topMargin: 10
                }
            }
        }
        Rectangle {
            Layout.fillHeight: true
            Layout.preferredWidth: 1
            color: root.line
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumWidth: 0
            Layout.margins: 18
            spacing: 12

            // Heading + stat block
            RowLayout {
                Layout.fillWidth: true
                spacing: 14
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: 4
                    Text {
                        text: root.page === "convert" ? "Conversion" : root.page === "rates" ? "Rates" : "Overview"
                        color: root.fg
                        font.pixelSize: 16
                        font.family: root.mono
                        font.bold: true
                    }
                    Text {
                        Layout.fillWidth: true
                        elide: Text.ElideRight
                        text: root.page === "convert"
                            ? "Convert from " + root.base + " · daily reference rates"
                            : "Base " + root.base + " · " + root.rangeDays + "-day history · daily reference rates"
                        color: root.muted
                        font.pixelSize: 12
                        font.family: root.mono
                    }
                }
                Stat {
                    Layout.preferredWidth: 96
                    label: "PAIRS"
                    value: String(root.rows.length)
                    ink: root.fg
                    mutedColor: root.muted
                    lineColor: root.line
                    labelSize: 11
                    valueSize: 24
                }
                Rectangle { Layout.preferredHeight: 36; Layout.preferredWidth: 1; color: root.line }
                Stat {
                    Layout.preferredWidth: 190
                    label: "RANGE " + (root.current ? root.current.quote : "—")
                    value: root.current
                        ? root.formatRate(root.current.lo) + " – " + root.formatRate(root.current.hi)
                        : "—"
                    ink: root.accent
                    mutedColor: root.muted
                    lineColor: root.line
                    labelSize: 11
                    valueSize: 18
                }
            }

            // Rate table + detail
            Rectangle {
                Layout.fillWidth: true
                visible: root.page !== "convert"
                height: 34
                border.width: 1
                border.color: root.line
                color: "transparent"
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    spacing: 8
                    Text { Layout.fillWidth: true; text: "PAIR"; color: root.muted; font.pixelSize: 11; font.family: root.mono; font.letterSpacing: 1 }
                    Text { Layout.preferredWidth: 96; text: "RATE"; color: root.muted; font.pixelSize: 11; font.family: root.mono; font.letterSpacing: 1; horizontalAlignment: Text.AlignRight }
                    Text { Layout.preferredWidth: 82; text: "DAY"; color: root.muted; font.pixelSize: 11; font.family: root.mono; font.letterSpacing: 1; horizontalAlignment: Text.AlignRight }
                    Text { Layout.preferredWidth: 116; text: "TREND"; color: root.muted; font.pixelSize: 11; font.family: root.mono; font.letterSpacing: 1; horizontalAlignment: Text.AlignRight }
                }
            }

            ListView {
                id: table
                Layout.fillWidth: true
                Layout.fillHeight: root.page !== "convert"
                visible: root.page !== "convert"
                clip: true
                model: root.visibleRows
                currentIndex: root.selected
                onCurrentIndexChanged: root.selected = currentIndex
                delegate: Item {
                    required property var modelData
                    required property int index
                    width: ListView.view.width
                    height: 52
                    Rectangle {
                        anchors.fill: parent
                        color: index === root.selected
                            ? Qt.tint(root.bg, Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.10))
                            : "transparent"
                        Rectangle {
                            anchors.bottom: parent.bottom
                            width: parent.width
                            height: 1
                            color: root.line
                            opacity: 0.6
                        }
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: root.selected = index
                        onDoubleClicked: {
                            root.selected = index;
                            root.copySelected();
                        }
                    }
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        spacing: 8
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 1
                            Text {
                                Layout.fillWidth: true
                                text: root.base + " / " + modelData.quote
                                color: root.fg
                                font.pixelSize: 13
                                font.family: root.mono
                                elide: Text.ElideRight
                            }
                            Text {
                                Layout.fillWidth: true
                                text: modelData.name
                                color: root.muted
                                font.pixelSize: 10
                                font.family: root.mono
                                elide: Text.ElideRight
                            }
                        }
                        Text {
                            Layout.preferredWidth: 96
                            text: root.formatRate(modelData.rate)
                            color: root.fg
                            font.pixelSize: 13
                            font.family: root.mono
                            horizontalAlignment: Text.AlignRight
                        }
                        Text {
                            Layout.preferredWidth: 82
                            text: root.formatPct(modelData.pct)
                            color: root.pctColor(modelData.pct)
                            font.pixelSize: 13
                            font.family: root.mono
                            horizontalAlignment: Text.AlignRight
                        }
                        Sparkline {
                            Layout.preferredWidth: 116
                            Layout.preferredHeight: 34
                            points: modelData.points
                            ink: root.pctColor(modelData.pct) === root.muted ? root.accent : root.pctColor(modelData.pct)
                            grid: Qt.tint(root.bg, Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.10))
                        }
                    }
                }
                ScrollBar.vertical: ScrollBar {}
            }

            // Conversion page
            ColumnLayout {
                visible: root.page === "convert"
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 10
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10
                    TextField {
                        id: amountField
                        Layout.preferredWidth: 160
                        text: String(root.amount)
                        font.family: root.mono
                        validator: DoubleValidator { bottom: 0; decimals: 4 }
                        onTextEdited: {
                            let v = parseFloat(text);
                            if (isFinite(v)) {
                                root.amount = v;
                                root.savePrefs();
                            }
                        }
                    }
                    Text {
                        text: root.base
                        color: root.accent
                        font.pixelSize: 16
                        font.family: root.mono
                        font.bold: true
                    }
                    Row {
                        Layout.fillWidth: true
                        spacing: 6
                        TextField {
                            id: addField
                            width: 200
                            placeholderText: "Add code, e.g. CHF"
                            font.family: root.mono
                            maximumLength: 3
                            onAccepted: root.commitAdd()
                            onTextEdited: text = text.toUpperCase()
                        }
                        Button {
                            text: "Add"
                            onClicked: root.commitAdd()
                        }
                        Text {
                            text: root.addField ? root.nameOf(root.addField.text) : ""
                            color: root.muted
                            font.pixelSize: 11
                            font.family: root.mono
                            anchors.verticalCenter: parent.verticalCenter
                        }
                    }
                }
                Repeater {
                    model: root.rows
                    delegate: RowLayout {
                        required property var modelData
                        Layout.fillWidth: true
                        height: 44
                        Text {
                            Layout.preferredWidth: 60
                            text: modelData.quote
                            color: root.accent
                            font.pixelSize: 13
                            font.family: root.mono
                            font.bold: true
                        }
                        Text {
                            Layout.fillWidth: true
                            text: root.formatMoney(root.amount * modelData.rate) + "  " + modelData.quote
                            color: root.fg
                            font.pixelSize: 18
                            font.family: root.mono
                        }
                        Text {
                            text: "1 " + root.base + " = " + root.formatRate(modelData.rate)
                            color: root.muted
                            font.pixelSize: 11
                            font.family: root.mono
                        }
                        Button {
                            text: "✕"
                            flat: true
                            onClicked: root.removeTarget(modelData.quote)
                        }
                    }
                }
                Item { Layout.fillHeight: true }
            }

            Rectangle { Layout.fillWidth: true; height: 1; color: root.line }

            RowLayout {
                Layout.fillWidth: true
                spacing: 10
                Text {
                    Layout.fillWidth: true
                    text: root.status + " · updated " + root.lastUpdate + (root.paused ? " · paused" : "")
                    color: root.muted
                    font.pixelSize: 12
                    font.family: root.mono
                    elide: Text.ElideRight
                }
                Button { text: "Copy rate"; onClicked: root.copySelected() }
                Button { text: "Copy CSV"; onClicked: root.copyCsv() }
            }
        }
    }
}
