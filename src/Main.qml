import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "Theme.js" as Theme

// A task-manager-shaped window: frameless with an accent border, a workspace
// sidebar, and the rates table as the main pane, all following the Omarchy
// theme and language live.
ApplicationWindow {
    id: win
    width: 1120
    height: 760
    minimumWidth: 640
    minimumHeight: 460
    visible: true
    title: qsTr("qtfrankfurter")
    color: win.bg
    flags: Qt.Window | Qt.FramelessWindowHint
    palette.window: win.bg
    palette.windowText: win.fg
    palette.base: win.panel
    palette.text: win.fg
    palette.button: win.panel
    palette.buttonText: win.fg
    palette.highlight: win.accent
    palette.highlightedText: win.bg
    palette.mid: win.line
    palette.placeholderText: win.muted
    font.family: win.mono
    font.pixelSize: win.fontSize("body", 12)

    Component.onCompleted: backend.refresh()

    readonly property bool rightToLeft: Qt.application.layoutDirection === Qt.RightToLeft
    readonly property string mono: "monospace"
    // Surface and type tokens copied from omarchy-task-manager's QML design.
    property color bg: theme.background
    property color fg: theme.foreground
    property color accent: theme.accent
    property color panel: Qt.tint(bg, Qt.rgba(fg.r, fg.g, fg.b, 0.045))
    property color line: Qt.tint(bg, Qt.rgba(fg.r, fg.g, fg.b, 0.14))
    property color muted: Qt.tint(bg, Qt.rgba(fg.r, fg.g, fg.b, 0.65))
    readonly property var tokens: theme.tokens
    property real baseSize: Theme.number(tokens, "font.base-size", 12, 8, 32)
    property real layoutScale: Math.max(1, win.fontSize("body", 12) / 12)
    function fontSize(name, fallback) {
        return Theme.number(tokens, "font." + name, fallback * baseSize / 12, 8, 48)
    }
    // The page shows one pane at a time.
    property string page: backend.preference("page", "overview")
    property bool sidebarOpen: backend.preference("sidebar", "true") === "true"
    // The selected row, kept while the data refreshes underneath it.
    property int selected: 0
    readonly property var current: backend.rows.length ? backend.rows[Math.min(selected, backend.rows.length - 1)] : null
    property real amount: Number(backend.preference("amount", "1"))
    // Single-key shortcuts are off while a field has the keyboard, or typing an
    // A in a field would add a pair.
    readonly property bool typing: addDialog.opened || help.opened
                                   || amountField.activeFocus || addField.activeFocus
                                   || codeField.activeFocus

    function changeText(pct) {
        if (pct === undefined)
            return "—";
        return (pct > 0 ? "+" : "") + pct.toLocaleString(Qt.locale(), "f", 2) + "%";
    }
    function amountText(value) {
        if (!isFinite(value))
            return "—";
        const decimals = value >= 1000 ? 0 : value >= 10 ? 2 : value >= 1 ? 3 : 5;
        return value.toLocaleString(Qt.locale(), "f", decimals);
    }
    function showSources() {
        if (!win.current)
            return;
        backend.loadSources(win.current.quote);
        sourcesDialog.open();
    }
    // What the range picker is showing, in the unit it was picked in: past 90
    // days the bars are monthly, and past a year the span reads in years.
    readonly property string historyText: {
        let text;
        if (backend.mode === "snapshot")
            text = qsTr("Base %1 · rates on %2").arg(backend.base).arg(backend.snapshotDate);
        else if (backend.mode === "range")
            text = qsTr("Base %1 · %2 to %3 · %4")
                .arg(backend.base).arg(backend.dateFrom).arg(backend.dateTo)
                .arg(win.spanText(backend.dateFrom, backend.dateTo));
        else if (backend.rangeDays > 365)
            text = qsTr("Base %1 · %2-year history · monthly averages")
                .arg(backend.base).arg(Math.round(backend.rangeDays / 365));
        else if (backend.rangeDays > 90)
            text = qsTr("Base %1 · %2-day history · weekly averages")
                .arg(backend.base).arg(backend.rangeDays);
        else
            text = qsTr("Base %1 · %2-day history · daily reference rates")
                .arg(backend.base).arg(backend.rangeDays);
        // When a bank is chosen the bars are that bank's, so the line says so.
        return backend.providerFilter.length
            ? qsTr("%1 · from %2").arg(text).arg(win.providerName(backend.providerFilter))
            : text;
    }
    function spanText(from, to) {
        const days = new Date(to) - new Date(from);
        if (!isFinite(days) || days < 0)
            return qsTr("daily reference rates");
        const count = Math.round(days / 86400000);
        if (count > 450)
            return qsTr("monthly averages");
        if (count > 90)
            return qsTr("weekly averages");
        return qsTr("daily reference rates");
    }
    function pickProvider(key) {
        backend.providerFilter = key;
        sourcesDialog.close();
    }
    function providerName(key) {
        // Reading the revision keeps a line that names a bank current: the
        // names arrive after the first fetch, which only carries keys.
        return backend.providerRevision >= 0 ? backend.providerName(key) : key;
    }
    function goTo(page) {
        win.page = page;
        backend.savePreference("page", page);
    }

    // The backend reports a code and its argument; the sentence is written
    // here, where a language switch re-evaluates it.
    readonly property string status: {
        switch (backend.statusCode) {
        case "offline": return qsTr("Offline: %1").arg(backend.statusDetail)
        case "catalog-missing": return qsTr("Currency names unavailable")
        case "fetching": return qsTr("Fetching rates")
        case "malformed": return qsTr("Malformed response")
        case "live": return qsTr("Live · %1 pairs").arg(backend.statusDetail)
        case "live-provider": {
            const parts = backend.statusDetail.split(",");
            return qsTr("Live · %1 pairs · from %2").arg(parts[0]).arg(win.providerName(parts[1]));
        }
        case "unknown-currency": return qsTr("Unknown currency %1").arg(backend.statusDetail)
        case "already-shown": return qsTr("%1 is already shown").arg(backend.statusDetail)
        case "copied": return qsTr("Copied %1").arg(backend.statusDetail)
        case "copied-csv": return qsTr("Copied rates as CSV")
        default: return qsTr("Starting")
        }
    }

    Shortcut { sequence: "?"; enabled: !typing; onActivated: help.opened ? help.close() : help.open() }
    Shortcut { sequence: "F1"; enabled: !typing; onActivated: help.opened ? help.close() : help.open() }
    Shortcut { sequence: "Q"; enabled: !typing; onActivated: Qt.quit() }
    Shortcut { sequence: "Ctrl+Q"; onActivated: Qt.quit() }
    Shortcut { sequence: "Space"; enabled: !typing; onActivated: backend.refresh() }
    Shortcut { sequence: "A"; enabled: !typing; onActivated: addDialog.open() }
    Shortcut { sequence: "C"; enabled: !typing && current; onActivated: backend.copyRate(selected) }
    Shortcut { sequence: "E"; enabled: !typing; onActivated: backend.copyCsv() }
    Shortcut { sequence: "Up"; enabled: !typing; onActivated: win.selected = Math.max(0, win.selected - 1) }
    Shortcut { sequence: "Down"; enabled: !typing; onActivated: win.selected = Math.min(backend.rows.length - 1, win.selected + 1) }
    Shortcut { sequence: "S"; enabled: !typing && current; onActivated: win.showSources() }
    Shortcut { sequence: "Ctrl+1"; onActivated: goTo("overview") }
    Shortcut { sequence: "Ctrl+2"; onActivated: goTo("convert") }
    Shortcut { sequence: "Escape"; enabled: !typing; onActivated: Qt.quit() }

    // Frameless window chrome: a title bar to drag by, and a grip to resize by.
    header: Rectangle {
        height: 44 * win.layoutScale + 12
        color: win.bg
        MouseArea {
            anchors.fill: parent
            onPressed: win.startSystemMove()
        }
        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 10
            anchors.rightMargin: 48
            spacing: 8

            ToolButton {
                objectName: "sidebarToggle"
                text: "☰"
                focusPolicy: Qt.NoFocus
                onClicked: {
                    win.sidebarOpen = !win.sidebarOpen;
                    backend.savePreference("sidebar", win.sidebarOpen ? "true" : "false");
                }
            }
            PlainLabel {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: qsTr("QTFRANKFURTER")
                elide: Text.ElideRight
                color: win.accent
                font.family: win.mono
                font.bold: true
                font.letterSpacing: 1
            }
            PanelButton {
                text: qsTr("Convert")
                focusPolicy: Qt.NoFocus
                onClicked: goTo(win.page === "convert" ? "overview" : "convert")
            }
            PanelButton {
                objectName: "refreshButton"
                text: qsTr("Refresh now")
                focusPolicy: Qt.NoFocus
                onClicked: backend.refresh()
            }
        }
        ToolButton {
            objectName: "closeButton"
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            width: 40
            text: "×"
            font.pixelSize: 22
            focusPolicy: Qt.NoFocus
            onClicked: win.close()
        }
        Rectangle {
            anchors.bottom: parent.bottom
            width: parent.width
            height: 1
            color: win.line
        }
    }

    // The accent frame, above everything, as the task manager reference has it.
    Rectangle {
        z: 100
        anchors.fill: parent
        color: "transparent"
        border.width: 2
        border.color: win.accent
        MouseArea {
            // The frame must not swallow clicks meant for what is under it.
            anchors.fill: parent
            enabled: false
        }
    }
    MouseArea {
        objectName: "resizeGrip"
        z: 110
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        width: 18
        height: 18
        cursorShape: Qt.SizeFDiagCursor
        onPressed: win.startSystemResize(Qt.RightEdge | Qt.BottomEdge)
        PlainLabel {
            anchors.centerIn: parent
            text: "◢"
            color: win.muted
            font.pixelSize: 12
        }
    }

    Item {
        anchors.fill: parent
        LayoutMirroring.enabled: win.rightToLeft
        LayoutMirroring.childrenInherit: true

        RowLayout {
            anchors.fill: parent
            spacing: 0

            // Workspace sidebar: the pages, what the rates are quoted against,
            // and how far back the trend lines look.
            Rectangle {
                id: sidebar
                visible: win.sidebarOpen
                Layout.preferredWidth: 184 * win.layoutScale
                Layout.fillHeight: true
                color: win.panel

                ScrollView {
                    id: sidebarScroll
                    anchors.fill: parent
                    anchors.margins: 12
                    contentWidth: availableWidth
                    clip: true

                    ColumnLayout {
                        width: sidebarScroll.availableWidth
                        height: Math.max(sidebarScroll.availableHeight, implicitHeight)
                        spacing: 6

                        PlainLabel {
                            text: qsTr("WORKSPACE")
                            color: win.muted
                            font.family: win.mono
                            font.pixelSize: win.fontSize("body-small", 11)
                            font.bold: true
                            font.letterSpacing: 1.3
                            Layout.topMargin: 14
                            Layout.bottomMargin: 10
                        }

                    Repeater {
                        model: [
                            { page: "overview", name: qsTr("Overview"), mark: "◷" },
                            { page: "convert", name: qsTr("Conversion"), mark: "⇄" }
                        ]
                        delegate: Button {
                            id: pageButton
                            required property var modelData
                            objectName: "sidebar-" + modelData.page
                            Layout.fillWidth: true
                            Layout.minimumHeight: 34
                            Layout.preferredHeight: 36 * win.layoutScale
                            text: modelData.mark + "   " + modelData.name
                            checkable: true
                            checked: win.page === modelData.page
                            hoverEnabled: true
                            onClicked: goTo(modelData.page)
                            contentItem: PlainLabel {
                                leftPadding: 12
                                text: pageButton.text
                                font.family: win.mono
                                font.bold: pageButton.checked
                                color: pageButton.checked ? win.accent : win.fg
                                verticalAlignment: Text.AlignVCenter
                                elide: Text.ElideRight
                            }
                            background: Rectangle {
                                radius: theme.radius
                                color: pageButton.checked
                                    ? Qt.tint(win.bg, Qt.rgba(win.accent.r, win.accent.g,
                                                               win.accent.b, 0.12))
                                    : pageButton.hovered
                                        ? Qt.tint(win.bg, Qt.rgba(win.fg.r, win.fg.g, win.fg.b, 0.08))
                                        : "transparent"
                                border.width: pageButton.activeFocus ? 1 : 0
                                border.color: pageButton.activeFocus ? win.accent : "transparent"
                            }
                        }
                    }

                    Item { Layout.fillHeight: true }

                    PlainLabel {
                        text: qsTr("Base currency")
                        color: win.muted
                        font.family: win.mono
                        font.pixelSize: win.fontSize("body", 12)
                    }
                    ComboBox {
                        id: baseBox
                        objectName: "baseBox"
                        Layout.fillWidth: true
                        font.family: win.mono
                        model: {
                            const codes = [];
                            for (let i = 0; i < backend.currencies.length; ++i) {
                                const code = backend.currencies[i].code;
                                if (codes.indexOf(code) < 0)
                                    codes.push(code);
                            }
                            if (codes.indexOf(backend.base) < 0)
                                codes.unshift(backend.base);
                            return codes;
                        }
                        currentIndex: Math.max(0, model.indexOf(backend.base))
                        onActivated: backend.base = currentText
                    }

                    PlainLabel {
                        text: qsTr("Range")
                        color: win.muted
                        font.family: win.mono
                        font.pixelSize: win.fontSize("body", 12)
                    }
                    ComboBox {
                        id: rangeBox
                        Layout.fillWidth: true
                        font.family: win.mono
                        // Past 90 days the backend asks for monthly bars, so a
                        // five-year range stays a readable 60 points.
                        readonly property var days: [7, 30, 90, 365, 1825]
                        model: [qsTr("7 days"), qsTr("30 days"), qsTr("90 days"),
                                qsTr("1 year"), qsTr("5 years")]
                        Component.onCompleted: currentIndex = Math.max(0, days.indexOf(backend.rangeDays))
                        onActivated: backend.rangeDays = days[currentIndex]
                    }

                    // The live range, one date, or a from-to span the user picks.
                    PlainLabel {
                        text: qsTr("Show")
                        color: win.muted
                        font.family: win.mono
                        font.pixelSize: win.fontSize("body", 12)
                    }
                    ComboBox {
                        id: modeBox
                        Layout.fillWidth: true
                        font.family: win.mono
                        readonly property var modes: ["live", "snapshot", "range"]
                        model: [qsTr("Latest"), qsTr("One date"), qsTr("Date range")]
                        Component.onCompleted: currentIndex = Math.max(0, modes.indexOf(backend.mode))
                        onActivated: backend.mode = modes[currentIndex]
                    }

                    // A date the API answers for; an empty field reads as today.
                    PlainLabel {
                        visible: backend.mode === "snapshot"
                        text: qsTr("Date")
                        color: win.muted
                        font.family: win.mono
                        font.pixelSize: win.fontSize("body", 12)
                    }
                    TextField {
                        id: snapshotField
                        objectName: "snapshotField"
                        visible: backend.mode === "snapshot"
                        Layout.fillWidth: true
                        text: backend.snapshotDate
                        placeholderText: "yyyy-MM-dd"
                        inputMask: "0000-00-00"
                        font.family: win.mono
                        onEditingFinished: {
                            if (backend.snapshotDate === text)
                                return;
                            backend.snapshotDate = text.length === 10 ? text : Qt.formatDate(new Date(), "yyyy-MM-dd");
                        }
                    }

                    PlainLabel {
                        visible: backend.mode === "range"
                        text: qsTr("From")
                        color: win.muted
                        font.family: win.mono
                        font.pixelSize: win.fontSize("body", 12)
                    }
                    TextField {
                        id: fromField
                        objectName: "fromField"
                        visible: backend.mode === "range"
                        Layout.fillWidth: true
                        text: backend.dateFrom
                        placeholderText: "yyyy-MM-dd"
                        inputMask: "0000-00-00"
                        font.family: win.mono
                        onEditingFinished: {
                            if (text.length === 10 && text !== backend.dateFrom)
                                backend.dateFrom = text;
                        }
                    }
                    PlainLabel {
                        visible: backend.mode === "range"
                        text: qsTr("To")
                        color: win.muted
                        font.family: win.mono
                        font.pixelSize: win.fontSize("body", 12)
                    }
                    TextField {
                        id: toField
                        objectName: "toField"
                        visible: backend.mode === "range"
                        Layout.fillWidth: true
                        text: backend.dateTo
                        placeholderText: "yyyy-MM-dd"
                        inputMask: "0000-00-00"
                        font.family: win.mono
                        onEditingFinished: {
                            if (text.length === 10 && text !== backend.dateTo)
                                backend.dateTo = text;
                        }
                    }

                    // The history a range can actually draw, from /coverage:
                    // a pair that starts in 2001 says so instead of offering
                    // 1948 and then drawing a gap.
                    PlainLabel {
                        objectName: "coverage"
                        visible: backend.earliest.length > 0
                        Layout.fillWidth: true
                        wrapMode: Text.Wrap
                        text: qsTr("History from %1").arg(backend.earliest.substring(0, 4))
                        color: win.muted
                        font.family: win.mono
                        font.pixelSize: win.fontSize("body-small", 11)
                    }
                        PlainLabel {
                            text: qsTr("v0.6.0 · Preview")
                            color: win.muted
                            font.family: win.mono
                            font.pixelSize: win.fontSize("body-small", 11)
                            Layout.topMargin: 10
                        }
                    }
                }
            }

            Rectangle {
                visible: win.sidebarOpen
                Layout.fillHeight: true
                Layout.preferredWidth: 1
                color: win.line
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.minimumWidth: 0
                Layout.margins: 18
                spacing: 14

                // Heading, and the numbers worth reading from across the room.
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 24

                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: 2
                        PlainLabel {
                            Layout.fillWidth: true
                            text: win.page === "convert" ? qsTr("Conversion") : qsTr("Overview")
                            font.family: win.mono
                            font.pixelSize: win.fontSize("heading", 16)
                            font.bold: true
                            color: win.fg
                            elide: Text.ElideRight
                        }
                        PlainLabel {
                            Layout.fillWidth: true
                            text: win.page === "convert"
                                ? qsTr("Convert from %1 · daily reference rates").arg(backend.base)
                                : win.historyText
                            color: win.muted
                            elide: Text.ElideRight
                        }
                    }

                    ColumnLayout {
                        spacing: 0
                        PlainLabel {
                            text: qsTr("PAIRS")
                            font.family: win.mono
                            font.pixelSize: win.fontSize("body-small", 11)
                            font.bold: true
                            font.letterSpacing: 1.3
                            color: win.muted
                        }
                        PlainLabel {
                            objectName: "pairCount"
                            text: String(backend.rows.length)
                            font.family: win.mono
                            font.pixelSize: win.fontSize("display", 24)
                            color: win.accent
                        }
                    }

                    Rectangle {
                        Layout.preferredHeight: 36 * win.layoutScale
                        Layout.preferredWidth: 1
                        color: win.line
                    }

                    ColumnLayout {
                        spacing: 0
                        PlainLabel {
                            text: qsTr("RANGE %1").arg(win.current ? win.current.quote : "—")
                            font.family: win.mono
                            font.pixelSize: win.fontSize("body-small", 11)
                            font.bold: true
                            font.letterSpacing: 1.3
                            color: win.muted
                        }
                        PlainLabel {
                            text: win.current ? win.current.range : "—"
                            font.family: win.mono
                            font.pixelSize: win.fontSize("heading", 16)
                            color: win.fg
                        }
                    }
                }

                // The rates table.
                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: win.page === "overview"
                    visible: win.page === "overview"
                    color: "transparent"
                    border.color: win.line
                    radius: theme.radius
                    clip: true

                    ColumnLayout {
                        id: tableColumn
                        anchors.fill: parent
                        spacing: 0

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 40 * win.layoutScale
                            color: win.panel
                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 12
                                anchors.rightMargin: 12
                                spacing: 12
                                PlainLabel {
                                    Layout.fillWidth: true
                                    text: qsTr("PAIR")
                                    font.family: win.mono
                                    font.pixelSize: win.fontSize("body-small", 11)
                                    font.bold: true
                                    font.letterSpacing: 1.3
                                    color: win.muted
                                }
                                PlainLabel {
                                    Layout.preferredWidth: 110 * win.layoutScale
                                    text: qsTr("RATE")
                                    horizontalAlignment: Text.AlignRight
                                    font.family: win.mono
                                    font.pixelSize: win.fontSize("body-small", 11)
                                    font.bold: true
                                    font.letterSpacing: 1.3
                                    color: win.muted
                                }
                                PlainLabel {
                                    Layout.preferredWidth: 90 * win.layoutScale
                                    text: qsTr("DAY")
                                    horizontalAlignment: Text.AlignRight
                                    font.family: win.mono
                                    font.pixelSize: win.fontSize("body-small", 11)
                                    font.bold: true
                                    font.letterSpacing: 1.3
                                    color: win.muted
                                }
                                Item { Layout.preferredWidth: 130 * win.layoutScale }
                            }
                        }
                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 1
                            color: win.line
                        }

                        ListView {
                            id: table
                            objectName: "table"
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            clip: true
                            model: backend.rows
                            currentIndex: win.selected
                            onCurrentIndexChanged: win.selected = currentIndex
                            ScrollBar.vertical: ScrollBar {}

                            delegate: Rectangle {
                                required property var modelData
                                required property int index
                                property bool hovered: false
                                width: ListView.view.width
                                height: 52 * win.layoutScale
                                color: index === win.selected
                                    ? Qt.tint(win.bg, Qt.rgba(win.accent.r, win.accent.g,
                                                               win.accent.b, 0.15))
                                    : hovered ? win.panel : "transparent"

                                Rectangle {
                                    width: 3
                                    height: parent.height
                                    color: win.accent
                                    visible: index === win.selected
                                    z: 1
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    onEntered: parent.hovered = true
                                    onExited: parent.hovered = false
                                    onClicked: win.selected = index
                                    onDoubleClicked: backend.copyRate(index)
                                }

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 12
                                    spacing: 12

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 0
                                        PlainLabel {
                                            Layout.fillWidth: true
                                            text: backend.base + " / " + modelData.quote
                                                  + (modelData.partial && modelData.start.length
                                                     ? "   " + qsTr("from %1").arg(modelData.start.substring(0, 4))
                                                     : "")
                                            font.family: win.mono
                                            elide: Text.ElideRight
                                        }
                                        PlainLabel {
                                            Layout.fillWidth: true
                                            text: modelData.name
                                            font.family: win.mono
                                            font.pixelSize: win.fontSize("body-small", 11)
                                            elide: Text.ElideRight
                                            color: win.muted
                                        }
                                    }
                                    PlainLabel {
                                        Layout.preferredWidth: 110 * win.layoutScale
                                        text: modelData.rateText
                                        horizontalAlignment: Text.AlignRight
                                        font.family: win.mono
                                    }
                                    PlainLabel {
                                        Layout.preferredWidth: 90 * win.layoutScale
                                        horizontalAlignment: Text.AlignRight
                                        text: win.changeText(modelData.pct)
                                        font.family: win.mono
                                        color: modelData.pct === undefined ? win.muted
                                             : modelData.pct > 0 ? theme.colors.green
                                             : modelData.pct < 0 ? theme.colors.red
                                             : win.muted
                                    }
                                    Sparkline {
                                        Layout.preferredWidth: 130 * win.layoutScale
                                        Layout.preferredHeight: 34 * win.layoutScale
                                        points: modelData.points
                                        ink: modelData.pct < 0 ? theme.colors.red : theme.colors.green
                                        grid: win.line
                                    }
                                }
                            }
                        }

                    }

                    // An empty table says why, never blank. It sits over the
                    // rows as a sibling of the layout, so it isn't a layout child.
                    PlainLabel {
                        objectName: "emptyMessage"
                        anchors.centerIn: parent
                        width: parent.width - 48
                        visible: backend.rows.length === 0
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.Wrap
                        text: backend.busy ? qsTr("Fetching rates…") : win.status
                        color: win.muted
                    }
                }

                // Conversion: one amount into every watched pair.
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: win.page === "convert"
                    visible: win.page === "convert"
                    spacing: 10

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10

                        PlainLabel {
                            text: qsTr("Amount")
                            color: win.muted
                            font.family: win.mono
                        }
                        TextField {
                            id: amountField
                            objectName: "amountField"
                            Layout.preferredWidth: 160
                            text: String(win.amount)
                            font.family: win.mono
                            validator: DoubleValidator { bottom: 0; decimals: 4 }
                            onTextEdited: {
                                const value = parseFloat(text);
                                if (isFinite(value)) {
                                    win.amount = value;
                                    backend.savePreference("amount", text);
                                }
                            }
                        }
                        PlainLabel {
                            text: backend.base
                            color: win.accent
                            font.family: win.mono
                            font.bold: true
                        }
                        Item { Layout.fillWidth: true }

                        TextField {
                            id: addField
                            objectName: "addField"
                            Layout.preferredWidth: 140
                            placeholderText: qsTr("e.g. CHF")
                            font.family: win.mono
                            maximumLength: 8
                            onTextEdited: text = text.toUpperCase()
                            onAccepted: win.commitAdd()
                        }
                        PanelButton {
                            text: qsTr("Add")
                            focusPolicy: Qt.NoFocus
                            onClicked: win.commitAdd()
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.leftMargin: 12
                        Layout.rightMargin: 12
                        Layout.preferredHeight: 1
                        color: win.line
                    }

                    ListView {
                        id: conversionList
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        model: backend.rows
                        ScrollBar.vertical: ScrollBar {}

                        delegate: RowLayout {
                            required property var modelData
                            width: ListView.view.width
                            height: 44 * win.layoutScale
                            spacing: 10

                            PlainLabel {
                                Layout.preferredWidth: 56
                                text: modelData.quote
                                color: win.accent
                                font.family: win.mono
                                font.bold: true
                            }
                            PlainLabel {
                                Layout.fillWidth: true
                                text: (modelData.symbol ? modelData.symbol + " " : "")
                                      + win.amountText(win.amount * modelData.rate)
                                font.family: win.mono
                                font.pixelSize: win.fontSize("heading", 16)
                                elide: Text.ElideRight
                            }
                            PlainLabel {
                                text: "1 " + backend.base + " = " + modelData.rateText
                                color: win.muted
                                font.family: win.mono
                                font.pixelSize: win.fontSize("body-small", 11)
                            }
                            ToolButton {
                                text: "✕"
                                focusPolicy: Qt.NoFocus
                                onClicked: backend.removeTarget(modelData.quote)
                            }
                        }
                    }

                    // Nothing to convert says how to add a pair, never blank.
                    PlainLabel {
                        Layout.fillWidth: true
                        visible: backend.rows.length === 0
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.Wrap
                        text: qsTr("Add a pair to convert into")
                        color: win.muted
                    }
                }

                // Footer: what the app is doing, and what it puts on the clipboard.
                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 1
                    color: win.line
                }
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    PlainLabel {
                        objectName: "status"
                        Layout.fillWidth: true
                        text: win.status + (backend.updated.length ? " · " + backend.updated : "")
                        elide: Text.ElideRight
                        color: win.muted
                        font.pixelSize: win.fontSize("body-small", 11)
                    }
                    PanelButton {
                        text: qsTr("Add")
                        visible: win.page === "overview"
                        focusPolicy: Qt.NoFocus
                        onClicked: addDialog.open()
                    }
                    PanelButton {
                        text: qsTr("Sources")
                        visible: win.page === "overview"
                        focusPolicy: Qt.NoFocus
                        enabled: win.current !== null
                        onClicked: win.showSources()
                    }
                    PanelButton {
                        text: qsTr("Copy rate")
                        focusPolicy: Qt.NoFocus
                        enabled: win.current !== null
                        onClicked: backend.copyRate(win.selected)
                    }
                    PanelButton {
                        text: qsTr("Copy CSV")
                        focusPolicy: Qt.NoFocus
                        onClicked: backend.copyCsv()
                    }
                }
            }
        }
    }

    function commitAdd() {
        if (addField.text.trim() !== "")
            backend.addTarget(addField.text.trim().toUpperCase());
        addField.text = "";
    }

    // Adding a pair from the overview: type a code, Enter accepts.
    Dialog {
        id: addDialog
        objectName: "addDialog"
        anchors.centerIn: Overlay.overlay
        modal: true
        title: qsTr("Add a pair")
        background: Rectangle {
            color: win.bg
            border.color: win.line
            radius: theme.radius
        }
        standardButtons: Dialog.Ok | Dialog.Cancel
        onOpened: {
            codeField.text = "";
            codeField.forceActiveFocus();
        }
        // A hidden field would keep the keyboard and swallow single-key
        // shortcuts as text, so the table takes it back.
        onClosed: table.forceActiveFocus()
        onAccepted: if (codeField.text.trim() !== "") backend.addTarget(codeField.text.trim().toUpperCase())

        // A dialog sizes itself to its content's implicit size.
        TextField {
            id: codeField
            objectName: "codeField"
            implicitWidth: 320
            placeholderText: qsTr("ISO code, for example CHF")
            maximumLength: 8
            onTextEdited: text = text.toUpperCase()
            onAccepted: addDialog.accept()
        }
    }

    // The banks behind the selected pair: their own rates, and the day each
    // one published, so a source that is a day behind can't pass for today's.
    Dialog {
        id: sourcesDialog
        objectName: "sourcesDialog"
        anchors.centerIn: Overlay.overlay
        modal: true
        width: Math.min(win.width - 60, 760 * win.layoutScale)
        title: qsTr("Sources for %1").arg(backend.sourcesQuote)
        background: Rectangle {
            color: win.bg
            border.color: win.line
            radius: theme.radius
        }
        standardButtons: Dialog.Close
        onClosed: table.forceActiveFocus()

        ColumnLayout {
            LayoutMirroring.enabled: win.rightToLeft
            LayoutMirroring.childrenInherit: true
            implicitWidth: 680 * win.layoutScale
            spacing: 8

            PlainLabel {
                Layout.fillWidth: true
                text: qsTr("Aggregate %1 · %2 · %3 of %4 sources older than it")
                          .arg(backend.sources.rateText !== undefined ? backend.sources.rateText : "—")
                          .arg(backend.sources.date !== undefined ? backend.sources.date : "—")
                          .arg(backend.sources.staleCount !== undefined ? backend.sources.staleCount : 0)
                          .arg(backend.sources.count !== undefined ? backend.sources.count : 0)
                color: win.muted
                font.family: win.mono
                font.pixelSize: win.fontSize("body-small", 11)
                wrapMode: Text.Wrap
            }

            ListView {
                objectName: "sourcesList"
                Layout.fillWidth: true
                Layout.preferredWidth: 680 * win.layoutScale
                Layout.preferredHeight: Math.min(380 * win.layoutScale, Math.max(84 * win.layoutScale, (backend.sources.count || 0) * 42 * win.layoutScale))
                clip: true
                model: backend.sources.list !== undefined ? backend.sources.list : []
                ScrollBar.vertical: ScrollBar {}

                delegate: Rectangle {
                    required property var modelData
                    width: ListView.view.width
                    height: 42 * win.layoutScale
                    radius: Math.min(4, theme.radius)
                    color: backend.providerFilter === modelData.key
                        ? Qt.tint(win.bg, Qt.rgba(win.accent.r, win.accent.g, win.accent.b, 0.14))
                        : "transparent"

                    MouseArea {
                        anchors.fill: parent
                        onClicked: win.pickProvider(modelData.key)
                    }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        spacing: 10

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 0
                            PlainLabel {
                                Layout.fillWidth: true
                                text: modelData.name
                                elide: Text.ElideRight
                                font.family: win.mono
                            }
                            // What kind of number this bank publishes, in the
                            // bank's country: "transaction · ID" reads honestly
                            // next to a reference rate.
                            PlainLabel {
                                Layout.fillWidth: true
                                visible: modelData.rateType !== undefined
                                text: [modelData.rateType, modelData.country].filter(function (x) { return x; }).join(" · ")
                                color: win.muted
                                font.family: win.mono
                                font.pixelSize: win.fontSize("caption", 10)
                                elide: Text.ElideRight
                            }
                        }
                        PlainLabel {
                            text: modelData.rateText
                            horizontalAlignment: Text.AlignRight
                            Layout.preferredWidth: 100 * win.layoutScale
                            font.family: win.mono
                        }
                        PlainLabel {
                            Layout.preferredWidth: 88 * win.layoutScale
                            text: modelData.date
                            color: modelData.stale ? theme.colors.orange : win.muted
                            font.family: win.mono
                            font.pixelSize: win.fontSize("body-small", 11)
                        }
                        PlainLabel {
                            Layout.preferredWidth: 44 * win.layoutScale
                            visible: modelData.stale
                            text: qsTr("older")
                            color: theme.colors.orange
                            font.family: win.mono
                            font.pixelSize: win.fontSize("body-small", 11)
                        }
                        ToolButton {
                            objectName: "sourcePage"
                            Layout.preferredWidth: 28
                            visible: modelData.url !== undefined && modelData.url.length > 0
                            text: "\u2197"
                            focusPolicy: Qt.NoFocus
                            onClicked: Qt.openUrlExternally(modelData.url)
                            ToolTip.visible: hovered
                            ToolTip.text: qsTr("Open the bank's page")
                        }
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                PlainLabel {
                    Layout.fillWidth: true
                    text: backend.providerFilter.length
                        ? qsTr("Showing %1 by %2").arg(backend.sourcesQuote).arg(win.providerName(backend.providerFilter))
                        : qsTr("Showing the aggregate over every source")
                    color: win.muted
                    font.family: win.mono
                    font.pixelSize: win.fontSize("body-small", 11)
                    wrapMode: Text.Wrap
                }
                PanelButton {
                    visible: backend.providerFilter.length > 0
                    text: qsTr("Use the aggregate")
                    focusPolicy: Qt.NoFocus
                    onClicked: {
                        backend.providerFilter = "";
                        sourcesDialog.close();
                    }
                }
            }

            PlainLabel {
                Layout.fillWidth: true
                visible: (backend.sources.count || 0) === 0
                horizontalAlignment: Text.AlignHCenter
                text: backend.sourcesBusy ? qsTr("Fetching sources…") : qsTr("No source data")
                color: win.muted
            }
        }
    }

    Popup {
        id: help
        objectName: "help"
        anchors.centerIn: Overlay.overlay
        modal: true
        focus: true
        padding: 24
        background: Rectangle {
            color: win.bg
            border.color: win.line
            radius: theme.radius
        }

        ColumnLayout {
            spacing: 8
            LayoutMirroring.enabled: win.rightToLeft
            LayoutMirroring.childrenInherit: true

            Repeater {
                model: [
                    { keys: "Space", action: qsTr("Fetch the latest rates") },
                    { keys: "A", action: qsTr("Add a pair") },
                    { keys: "C", action: qsTr("Copy the selected rate") },
                    { keys: "E", action: qsTr("Copy every rate as CSV") },
                    { keys: "Up Down", action: qsTr("Move between pairs") },
                    { keys: "S", action: qsTr("Show where the selected rate comes from") },
                    { keys: "Ctrl+1 Ctrl+2", action: qsTr("Switch between overview and conversion") },
                    { keys: "? F1", action: qsTr("Show or hide the shortcuts") },
                    { keys: "Q", action: qsTr("Quit") }
                ]
                delegate: RowLayout {
                    required property var modelData
                    spacing: 24
                    PlainLabel {
                        Layout.preferredWidth: 120
                        text: modelData.keys
                        color: win.accent
                        font.family: win.mono
                        font.bold: true
                    }
                    PlainLabel { text: modelData.action }
                }
            }
        }
    }
}
