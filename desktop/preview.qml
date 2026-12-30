import QtQuick 2.5
import QtQuick.Window 2.2

Window {
    visible: true
    width: 810
    height: 1080
    title: "Kosu desktop preview"
    Loader {
        id: ui
        anchors.fill: parent
        source: Qt.resolvedUrl("../app/ui/main.qml")
        onLoaded: {
            ui.item.close.connect(function() {
                if (ui.item.unloading)
                    ui.item.unloading()
                Qt.quit()
            })
        }
    }
}
