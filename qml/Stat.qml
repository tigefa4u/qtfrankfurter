import QtQuick

Item {
    id: control
    property string label: ""
    property string value: ""
    property color ink: "#8cb4fa"
    property color mutedColor: "#98a2b3"
    property color lineColor: "#2b3240"
    property real labelSize: 12
    property real valueSize: 22
    implicitWidth: 96
    implicitHeight: labelText.implicitHeight + valueText.implicitHeight + 8

    Text {
        id: labelText
        text: control.label
        color: control.mutedColor
        font.pixelSize: control.labelSize
        font.family: "monospace"
        font.letterSpacing: 1
        anchors.left: parent.left
        anchors.top: parent.top
    }
    Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: labelText.bottom
        anchors.topMargin: 4
        height: 1
        color: control.lineColor
        opacity: 0.7
    }
    Text {
        id: valueText
        anchors.left: parent.left
        anchors.top: labelText.bottom
        anchors.topMargin: 7
        text: control.value
        color: control.ink
        font.pixelSize: control.valueSize
        font.family: "monospace"
        font.letterSpacing: 0.5
    }
}
