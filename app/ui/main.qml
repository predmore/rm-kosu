import QtQuick 2.5
import QtQuick.Controls 2.5
import net.asivery.AppLoad 1.0

Rectangle {
    id: root
    anchors.fill: parent
    color: "#f4f1ea"

    signal close
    function unloading() {
        endpoint.terminate()
    }

    property string screen: "setup"
    property var snapshot: ({})
    property var shelf: ({})
    property var chaptersState: ({})
    property var reader: ({})
    property string statusText: ""
    property bool footerShown: false
    property int requestType: 1
    property string authMode: "none"

    AppLoad {
        id: endpoint
        applicationID: "rm-kosu"
        onMessageReceived: (type, contents) => {
            var data
            try {
                data = JSON.parse(contents)
            } catch (e) {
                root.statusText = "Bad reply from Kosu"
                return
            }
            root.handleReply(data)
        }
    }

    function send(payload) {
        requestType += 1
        endpoint.sendMessage(requestType, JSON.stringify(payload))
    }

    function fileUrl(path) {
        if (!path)
            return ""
        if (path.indexOf("file:") === 0)
            return path
        return "file://" + path
    }

    function handleReply(data) {
        if (!data.ok) {
            statusText = data.error || "Request failed"
            return
        }
        statusText = ""
        if (data.sections) {
            shelf = data
            snapshot = data
            if (data.closed || (screen !== "reader" && screen !== "chapters"))
                screen = "library"
        }
        if (data.chapters) {
            chaptersState = data
            screen = "chapters"
        }
        if (data.page_file || data.finished) {
            if (data.finished) {
                statusText = "End of chapter"
            } else {
                reader = data
                screen = "reader"
            }
        }
        if (data.has_server === false)
            screen = "setup"
        if (data.has_server === true && screen === "setup")
            send({op: "library", refresh: true})
        if (data.cover_file && chaptersState.manga)
            chaptersState.cover_file = data.cover_file
    }

    function turn(delta) {
        send({op: "turn", delta: delta})
    }

    Component.onCompleted: send({op: "hello"})

    Rectangle {
        id: topBar
        visible: root.screen !== "reader" || root.footerShown
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        height: 88
        color: "#111111"
        Text {
            anchors.verticalCenter: parent.verticalCenter
            anchors.left: parent.left
            anchors.leftMargin: 24
            color: "white"
            font.pixelSize: 32
            text: root.screen === "library" ? "Kosu" : (root.screen === "chapters" ? (chaptersState.manga ? chaptersState.manga.title : "Chapters") : (root.screen === "reader" ? ((reader.page || 0) + " / " + (reader.count || 0)) : "Kosu"))
        }
        Row {
            anchors.verticalCenter: parent.verticalCenter
            anchors.right: parent.right
            anchors.rightMargin: 16
            spacing: 12
            Repeater {
                model: {
                    if (root.screen === "library")
                        return ["Refresh", "Sort", "Unread", "Setup"]
                    if (root.screen === "chapters")
                        return ["Continue", "Save", "Library"]
                    if (root.screen === "reader")
                        return ["Close"]
                    return []
                }
                Rectangle {
                    width: 140
                    height: 56
                    color: "#f4f1ea"
                    Text {
                        anchors.centerIn: parent
                        font.pixelSize: 22
                        text: modelData
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: root.onToolbar(modelData)
                    }
                }
            }
        }
    }

    function onToolbar(label) {
        if (label === "Refresh")
            send({op: "library", refresh: true})
        else if (label === "Sort") {
            var order = ["title", "title_desc", "unread", "last_read"]
            var current = (shelf.settings && shelf.settings.sort) || "title"
            var next = order[(order.indexOf(current) + 1) % order.length]
            send({op: "settings", sort: next, unread_only: shelf.settings ? shelf.settings.unread_only : false, direction: shelf.settings ? shelf.settings.direction : "rtl", chapter_order: shelf.settings ? shelf.settings.chapter_order : "desc"})
        } else if (label === "Unread") {
            var unread = !(shelf.settings && shelf.settings.unread_only)
            send({op: "settings", sort: shelf.settings ? shelf.settings.sort : "title", unread_only: unread, direction: shelf.settings ? shelf.settings.direction : "rtl", chapter_order: shelf.settings ? shelf.settings.chapter_order : "desc"})
        } else if (label === "Setup")
            screen = "setup"
        else if (label === "Library") {
            screen = "library"
            send({op: "library", refresh: false})
        } else if (label === "Continue" && chaptersState.continue_id)
            send({op: "open", manga_id: chaptersState.manga.id, chapter_id: chaptersState.continue_id, start_at_first: false})
        else if (label === "Save" && chaptersState.manga)
            send({op: "save_offline", manga_id: chaptersState.manga.id})
        else if (label === "Close")
            send({op: "close_chapter"})
    }

    Text {
        anchors.top: topBar.bottom
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.topMargin: 8
        visible: statusText !== "" && root.screen !== "reader"
        font.pixelSize: 22
        color: "#8a1c1c"
        text: statusText
    }

    // Setup
    Column {
        visible: root.screen === "setup"
        anchors.centerIn: parent
        spacing: 16
        width: Math.min(parent.width - 80, 720)
        Text { font.pixelSize: 36; text: "Suwayomi server" }
        TextField {
            id: urlField
            width: parent.width
            font.pixelSize: 24
            placeholderText: "http://192.168.1.20:4567"
        }
        TextField {
            id: userField
            width: parent.width
            font.pixelSize: 24
            placeholderText: "Username"
        }
        TextField {
            id: passField
            width: parent.width
            font.pixelSize: 24
            echoMode: TextInput.Password
            placeholderText: "Password"
        }
        Row {
            spacing: 12
            Repeater {
                model: ["none", "basic_auth", "ui_login", "simple_login"]
                Rectangle {
                    width: 160
                    height: 52
                    color: root.authMode === modelData ? "#111111" : "#ffffff"
                    border.color: "#111111"
                    Text {
                        anchors.centerIn: parent
                        color: root.authMode === modelData ? "white" : "black"
                        font.pixelSize: 18
                        text: modelData
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: root.authMode = modelData
                    }
                }
            }
        }
        Rectangle {
            width: parent.width
            height: 64
            color: "#111111"
            Text { anchors.centerIn: parent; color: "white"; font.pixelSize: 26; text: "Connect" }
            MouseArea {
                anchors.fill: parent
                onClicked: send({
                    op: "save_server",
                    base_url: urlField.text,
                    auth_mode: root.authMode,
                    username: userField.text,
                    password: passField.text
                })
            }
        }
    }

    // Library
    Flickable {
        visible: root.screen === "library"
        anchors.top: topBar.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        contentHeight: shelfColumn.height + 40
        clip: true
        Column {
            id: shelfColumn
            width: parent.width
            spacing: 18
            Repeater {
                model: shelf.sections || []
                Column {
                    width: shelfColumn.width
                    spacing: 10
                    Text {
                        x: 24
                        font.pixelSize: 28
                        font.bold: true
                        text: modelData.title
                    }
                    Grid {
                        x: 24
                        columns: Math.max(2, Math.floor((root.width - 48) / 220))
                        spacing: 16
                        Repeater {
                            model: modelData.mangas
                            Rectangle {
                                width: 200
                                height: 300
                                color: "#ffffff"
                                border.color: "#222222"
                                Image {
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.top: parent.top
                                    anchors.margins: 6
                                    height: 230
                                    fillMode: Image.PreserveAspectFit
                                    cache: false
                                    source: root.fileUrl(modelData.cover_file)
                                    visible: !!modelData.cover_file
                                }
                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    anchors.top: parent.top
                                    anchors.topMargin: 80
                                    visible: !modelData.cover_file
                                    font.pixelSize: 64
                                    text: modelData.letter || "?"
                                }
                                Text {
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.bottom: parent.bottom
                                    anchors.margins: 8
                                    height: 52
                                    wrapMode: Text.Wrap
                                    font.pixelSize: 18
                                    text: modelData.title
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    onClicked: {
                                        if (!modelData.cover_file)
                                            send({op: "cover", manga_id: modelData.id})
                                        send({op: "chapters", manga_id: modelData.id, refresh: true})
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // Chapters
    Flickable {
        visible: root.screen === "chapters"
        anchors.top: topBar.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        contentHeight: chapterColumn.height + 40
        clip: true
        Column {
            id: chapterColumn
            width: parent.width
            spacing: 8
            Repeater {
                model: chaptersState.chapters || []
                Rectangle {
                    width: chapterColumn.width - 32
                    x: 16
                    height: 72
                    color: modelData.badge === "read" ? "#e4e0d6" : "#ffffff"
                    border.color: "#222222"
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: parent.left
                        anchors.leftMargin: 16
                        font.pixelSize: 24
                        text: modelData.label
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.right: parent.right
                        anchors.rightMargin: 16
                        font.pixelSize: 20
                        text: modelData.badge === "read" ? "Read" : (modelData.badge === "started" ? ("Page " + (modelData.resume_index + 1)) : "")
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: send({
                            op: "open",
                            manga_id: chaptersState.manga.id,
                            chapter_id: modelData.id,
                            start_at_first: modelData.badge !== "started"
                        })
                    }
                }
            }
        }
    }

    // Reader
    Item {
        visible: root.screen === "reader"
        anchors.fill: parent
        Image {
            id: pageImage
            anchors.fill: parent
            fillMode: Image.PreserveAspectFit
            cache: false
            asynchronous: false
            source: root.fileUrl(reader.page_file)
        }
        MouseArea {
            anchors.fill: parent
            property real pressX: 0
            onPressed: pressX = mouse.x
            onReleased: {
                var dx = mouse.x - pressX
                if (Math.abs(dx) > 80) {
                    var ltr = reader.direction === "ltr"
                    if (dx < 0)
                        root.turn(ltr ? 1 : -1)
                    else
                        root.turn(ltr ? -1 : 1)
                    return
                }
            }
            onClicked: {
                if (root.footerShown) {
                    root.footerShown = false
                    return
                }
                var w = root.width
                var ltr = reader.direction === "ltr"
                if (mouse.x < w / 3)
                    root.turn(ltr ? -1 : 1)
                else if (mouse.x > w * 2 / 3)
                    root.turn(ltr ? 1 : -1)
                else
                    root.footerShown = true
            }
        }
        Rectangle {
            visible: root.footerShown
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: 120
            color: "#111111"
            Text {
                anchors.centerIn: parent
                color: "white"
                font.pixelSize: 32
                text: (reader.page || 0) + " / " + (reader.count || 0)
            }
        }
    }
}
