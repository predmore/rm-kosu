import QtQuick 2.5
import QtQuick.Window 2.2

Window {
    visible: true
    width: 810
    height: 1080
    title: "Kosu desktop preview"
    Loader {
        anchors.fill: parent
        source: Qt.resolvedUrl("../app/ui/main.qml")
    }
}
