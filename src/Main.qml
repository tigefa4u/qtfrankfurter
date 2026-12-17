import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

ApplicationWindow {
    id: win
    width: 960
    height: 680
    minimumWidth: 640
    minimumHeight: 460
    visible: true
    title: qsTr("qtfrankfurter")
    color: theme.background

    Material.theme: theme.light ? Material.Light : Material.Dark
    Material.accent: theme.accent
    Material.background: theme.background
    Material.foreground: theme.foreground

    Component.onCompleted: backend.refresh()

    readonly property bool rightToLeft: Qt.application.layoutDirection === Qt.RightToLeft
    // The selected row, kept while the data refreshes underneath it.
    property int selected: 0
    readonly property var current: backend.rows.length ? backend.rows[Math.min(selected, backend.rows.length - 1)] : null
    // Single-key shortcuts are off while a field has the keyboard, or typing an
    // A in the dialog would open another one.
    readonly property bool typing: addDialog.opened || help.opened
    function changeText(pct) {
        if (pct === undefined)
            return "—";
        return (pct > 0 ? "+" : "") + pct.toLocaleString(Qt.locale(), "f", 1 + 1) + "%";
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
        case "unknown-currency": return qsTr("Unknown currency %1").arg(backend.statusDetail)
        case "already-shown": return qsTr("%1 is already shown").arg(backend.statusDetail)
        case "copied": return qsTr("Copied %1").arg(backend.statusDetail)
        case "copied-csv": return qsTr("Copied rates as CSV")
        default: return qsTr("Starting")
        }
    }

    Shortcut { sequence: "?"; enabled: !addDialog.opened; onActivated: help.opened ? help.close() : help.open() }
    Shortcut { sequence: "Q"; enabled: !win.typing; onActivated: Qt.quit() }
    Shortcut { sequence: "Space"; enabled: !win.typing; onActivated: backend.refresh() }
    Shortcut { sequence: "A"; enabled: !win.typing; onActivated: addDialog.open() }
    Shortcut { sequence: "C"; enabled: !win.typing && win.current; onActivated: backend.copyRate(win.selected) }
    Shortcut { sequence: "E"; enabled: !win.typing; onActivated: backend.copyCsv() }
    Shortcut { sequence: "Up"; enabled: !win.typing; onActivated: win.selected = Math.max(0, win.selected - 1) }
    Shortcut { sequence: "Down"; enabled: !win.typing; onActivated: win.selected = Math.min(backend.rows.length - 1, win.selected + 1) }
    Shortcut { sequence: "Escape"; enabled: !win.typing; onActivated: Qt.quit() }

    Item {
        anchors.fill: parent
        LayoutMirroring.enabled: win.rightToLeft
        LayoutMirroring.childrenInherit: true

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 24
            spacing: 12

            // Heading and the two numbers worth seeing from across the room.
            RowLayout {
                Layout.fillWidth: true
                spacing: 24

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2
                    Label {
                        Layout.fillWidth: true
                        text: qsTr("Rates")
                        font.pixelSize: 26
                        font.bold: true
                        elide: Text.ElideRight
                    }
                    Label {
                        Layout.fillWidth: true
                        text: qsTr("Daily reference rates for %1, from Frankfurter").arg(backend.base)
                        color: theme.colors.muted || theme.foreground
                        elide: Text.ElideRight
                    }
                }

                ColumnLayout {
                    spacing: 0
                    Label {
                        text: qsTr("PAIRS")
                        font.pixelSize: 11
                        font.letterSpacing: 1
                        color: theme.colors.muted || theme.foreground
                    }
                    Label {
                        objectName: "pairCount"
                        text: String(backend.rows.length)
                        font.pixelSize: 24
                    }
                }

                ColumnLayout {
                    spacing: 0
                    Label {
                        text: qsTr("RANGE %1").arg(win.current ? win.current.quote : "—")
                        font.pixelSize: 11
                        font.letterSpacing: 1
                        color: theme.colors.muted || theme.foreground
                    }
                    Label {
                        text: win.current ? win.current.range : "—"
                        font.pixelSize: 18
                    }
                }
            }

            // The table's column captions, aligned with the rows below.
            RowLayout {
                Layout.fillWidth: true
                Layout.leftMargin: 12
                Layout.rightMargin: 12
                spacing: 12
                Label {
                    Layout.fillWidth: true
                    text: qsTr("PAIR")
                    font.pixelSize: 11
                    font.letterSpacing: 1
                    color: theme.colors.muted || theme.foreground
                }
                Label {
                    Layout.preferredWidth: 110
                    text: qsTr("RATE")
                    horizontalAlignment: Text.AlignRight
                    font.pixelSize: 11
                    font.letterSpacing: 1
                    color: theme.colors.muted || theme.foreground
                }
                Label {
                    Layout.preferredWidth: 90
                    text: qsTr("DAY")
                    horizontalAlignment: Text.AlignRight
                    font.pixelSize: 11
                    font.letterSpacing: 1
                    color: theme.colors.muted || theme.foreground
                }
                Item { Layout.preferredWidth: 130 }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                color: "transparent"
                border.color: theme.colors.selection || theme.foreground
                radius: theme.radius
                clip: true

                ListView {
                    id: table
                    objectName: "table"
                    anchors.fill: parent
                    anchors.margins: 2
                    clip: true
                    model: backend.rows
                    currentIndex: win.selected
                    onCurrentIndexChanged: win.selected = currentIndex
                    ScrollBar.vertical: ScrollBar {}

                    delegate: Rectangle {
                        required property var modelData
                        required property int index
                        width: ListView.view.width
                        height: 52
                        // A tint of the accent reads in both light and dark themes,
                        // where the theme's selection colour can leave the
                        // muted second line unreadable.
                        color: index === win.selected
                               ? Qt.tint(theme.background, Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b,
                                                                   theme.light ? 0.16 : 0.14))
                               : "transparent"
                        radius: Math.min(4, theme.radius)

                        MouseArea {
                            anchors.fill: parent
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
                                Label {
                                    Layout.fillWidth: true
                                    text: backend.base + " / " + modelData.quote
                                    elide: Text.ElideRight
                                }
                                Label {
                                    Layout.fillWidth: true
                                    text: modelData.name
                                    font.pixelSize: 11
                                    elide: Text.ElideRight
                                    color: theme.colors.muted || theme.foreground
                                    opacity: index === win.selected ? 1 : 0.85
                                }
                            }
                            Label {
                                Layout.preferredWidth: 110
                                text: modelData.rateText
                                horizontalAlignment: Text.AlignRight
                                font.features: { "tnum": 1 }
                            }
                            Label {
                                Layout.preferredWidth: 90
                                horizontalAlignment: Text.AlignRight
                                text: win.changeText(modelData.pct)
                                color: modelData.pct === undefined ? (theme.colors.muted || theme.foreground)
                                     : modelData.pct > 0 ? theme.colors.green
                                     : modelData.pct < 0 ? theme.colors.red
                                     : (theme.colors.muted || theme.foreground)
                            }
                            Sparkline {
                                Layout.preferredWidth: 130
                                Layout.preferredHeight: 34
                                points: modelData.points
                                ink: modelData.pct < 0 ? theme.colors.red : theme.colors.green
                            }
                        }
                    }
                }

                // An empty table says why, never blank.
                Label {
                    anchors.centerIn: parent
                    width: parent.width - 48
                    visible: backend.rows.length === 0
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.Wrap
                    text: backend.busy ? qsTr("Fetching rates…") : win.status
                    color: theme.colors.muted || theme.foreground
                }
            }

            // Footer: what the app is doing, and what it can put on the clipboard.
            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Label {
                    objectName: "status"
                    Layout.fillWidth: true
                    text: win.status + (backend.updated.length ? " · " + backend.updated : "")
                    elide: Text.ElideRight
                    color: theme.colors.muted || theme.foreground
                }
                Button {
                    id: addButton
                    text: qsTr("Add")
                    highlighted: true
                    Material.roundedScale: theme.radius
                    focusPolicy: Qt.NoFocus
                    onClicked: addDialog.open()
                    contentItem: Label {
                        text: addButton.text
                        font: addButton.font
                        color: theme.accentForeground
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                    }
                }
                Button {
                    text: qsTr("Copy rate")
                    Material.roundedScale: theme.radius
                    focusPolicy: Qt.NoFocus
                    enabled: win.current !== null
                    onClicked: backend.copyRate(win.selected)
                }
                Button {
                    text: qsTr("Copy CSV")
                    Material.roundedScale: theme.radius
                    focusPolicy: Qt.NoFocus
                    onClicked: backend.copyCsv()
                }
            }
        }
    }

    // Adding a pair: type a code, Enter accepts.
    Dialog {
        id: addDialog
        objectName: "addDialog"
        anchors.centerIn: Overlay.overlay
        modal: true
        title: qsTr("Add a pair")
        Material.roundedScale: theme.radius
        background: Rectangle {
            color: theme.background
            border.color: theme.colors.selection || theme.foreground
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
            maximumLength: 3
            onTextEdited: text = text.toUpperCase()
            onAccepted: addDialog.accept()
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
            color: theme.background
            border.color: theme.colors.selection || theme.foreground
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
                    { keys: "?", action: qsTr("Show or hide the shortcuts") },
                    { keys: "Q", action: qsTr("Quit") }
                ]
                delegate: RowLayout {
                    required property var modelData
                    spacing: 24
                    Label {
                        Layout.preferredWidth: 88
                        text: modelData.keys
                        color: theme.accent
                        font.bold: true
                    }
                    Label { text: modelData.action }
                }
            }
        }
    }
}
