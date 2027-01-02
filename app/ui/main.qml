import QtQuick 2.5
import QtQuick.Controls 2.5
import net.asivery.AppLoad 1.0

Rectangle {
    id: root
    anchors.fill: parent
    color: paper

    signal close
    function unloading() {
        endpoint.terminate()
    }

    readonly property color paper: "#f7f4ee"
    readonly property color ink: "#161616"
    readonly property color mute: "#5c574e"
    readonly property color line: "#d8d2c6"
    readonly property color card: "#fffdf8"
    readonly property int tap: 68
    readonly property int pad: 28

    // Stay on "startup" until the backend says whether a server is saved.
    property string screen: "startup"
    property bool startupGreeting: true
    property bool startupSlow: false
    property int startupTimeout: 10000
    property int startupLast: 0
    property var snapshot: ({})
    property var shelf: ({})
    property var chaptersState: ({})
    property var reader: ({})
    property string statusText: ""
    property bool footerShown: false
    property int requestType: 1
    property string authMode: "none"
    property bool busy: false
    property string readerTitle: ""
    property int statusRequest: 0
    property int setupHold: 0
    property var coverRequests: ({})
    readonly property var resume: shelf["continue"] || null
    property bool closeToLibrary: false
    property int resumeRequest: 0
    readonly property bool canPrev: (reader.page || 0) > 1

    readonly property int shelfCols: Math.max(2, Math.floor((width - pad * 2 + 18) / 210))
    readonly property int shelfGap: 18
    readonly property int shelfCell: Math.floor((width - pad * 2 - shelfGap * (shelfCols - 1)) / shelfCols)

    AppLoad {
        id: endpoint
        applicationID: "rm-kosu"
        onMessageReceived: (type, contents) => {
            var replyType = type - 1000
            var data
            try {
                data = JSON.parse(contents)
            } catch (e) {
                if (root.screen === "startup") {
                    if (root.ownsStatus(replyType))
                        root.leaveStartup("Kosu could not start. Exit and open it again.")
                } else if (replyType <= root.startupLast) {
                    return
                } else if (replyType === root.statusRequest) {
                    root.busy = false
                    root.statusText = "Kosu sent a reply this app could not read."
                }
                return
            }
            root.handleReply(data, replyType)
        }
    }

    function send(payload) {
        requestType += 1
        if (payload.op === "cover") {
            coverRequests[requestType] = true
        } else {
            busy = true
            statusRequest = requestType
            if (screen === "reader")
                statusText = ""
        }
        endpoint.sendMessage(requestType, JSON.stringify(payload))
    }

    function isCoverReply(replyType) {
        return !!coverRequests[replyType]
    }

    function ownsStatus(replyType) {
        return replyType === statusRequest
    }

    function fileUrl(path) {
        if (!path)
            return ""
        if (path.indexOf("file:") === 0)
            return path
        return "file://" + path
    }

    function friendlyError(code) {
        if (code === "invalid_url")
            return "Enter a full address, such as http://192.168.1.20:4567."
        if (code === "network" || (code && code.indexOf("network") === 0))
            return "Could not reach the Suwayomi server."
        if (code === "no_server")
            return "Connect to a Suwayomi server first."
        if (code === "unauthorized" || code === "auth")
            return "The server rejected that username or password."
        if (code === "password_required")
            return "Enter the password for this server."
        if (code === "not_downloaded")
            return "This chapter isn't downloaded. Connect and try again."
        if (code === "no_progress")
            return "Open a chapter first."
        if (code === "before_start")
            return "This is the first page."
        if (code === "no_session")
            return "Open a chapter first."
        if (code === "simple_login_failed")
            return "Simple login failed."
        if (code && code.indexOf("http ") === 0)
            return "The Suwayomi server returned an error."
        if (!code)
            return "The request failed."
        return code.replace(/_/g, " ")
    }

    function sortLabel() {
        var sort = (shelf.settings && shelf.settings.sort) || "title"
        if (sort === "title_desc")
            return "Sort: Z-A"
        if (sort === "unread")
            return "Sort: Unread"
        if (sort === "last_read")
            return "Sort: Recent"
        return "Sort: Title"
    }

    function unreadOn() {
        return !!(shelf.settings && shelf.settings.unread_only)
    }

    function categoryId() {
        if (shelf.settings && shelf.settings.category_id !== undefined && shelf.settings.category_id !== null)
            return shelf.settings.category_id
        return null
    }

    function addressHasPassword(url) {
        var settings = (shelf.settings || snapshot.settings || {})
        var servers = settings.servers || []
        var want = (url || "").replace(/\/+$/, "")
        for (var i = 0; i < servers.length; i++) {
            var have = (servers[i].base_url || "").replace(/\/+$/, "")
            if (have === want && servers[i].has_password)
                return true
        }
        return false
    }

    function fillSetup() {
        var settings = (shelf.settings || snapshot.settings || {})
        var servers = settings.servers || []
        var activeId = settings.active_id
        var server = null
        for (var i = 0; i < servers.length; i++) {
            if (!activeId || servers[i].id === activeId)
                server = servers[i]
        }
        if (!server)
            return
        urlField.text = server.base_url || ""
        userField.text = server.username || ""
        passField.text = ""
        authMode = server.auth_mode || "none"
    }

    function hideKeyboard() {
        urlField.focus = false
        userField.focus = false
        passField.focus = false
        keyboardSink.forceActiveFocus()
        Qt.inputMethod.hide()
    }

    function leaveApp() {
        hideKeyboard()
        endpoint.terminate()
        root.close()
    }

    function connectServer() {
        hideKeyboard()
        send({
            op: "save_server",
            base_url: urlField.text,
            auth_mode: root.authMode,
            username: userField.text,
            password: root.authMode === "none" ? "" : passField.text
        })
    }

    function startUp() {
        startupSlow = false
        startupTimer.restart()
        startupLast = requestType + 1
        if (startupGreeting)
            send({op: "hello"})
        else
            send({op: "library", refresh: true})
    }

    function leaveStartup(message) {
        startupTimer.stop()
        startupSlow = false
        busy = false
        statusText = message
        fillSetup()
        screen = "setup"
    }

    // Returns true when the reply carries the library for handleReply to show.
    function handleStartup(data, replyType) {
        if (startupGreeting) {
            // AppLoad can drop a request sent before the backend connects.
            // The backend then sends its own greeting, so accept either one.
            var known = data && data.ok && (data.has_server === true || data.has_server === false)
            if (!known) {
                if (ownsStatus(replyType))
                    leaveStartup("Kosu could not start. Exit and open it again.")
                return false
            }
            startupGreeting = false
            snapshot = data
            if (data.has_server) {
                fillSetup()
                startUp()
            } else {
                leaveStartup("")
            }
            return false
        }
        if (!ownsStatus(replyType))
            return false
        if (!data || !data.ok) {
            leaveStartup(friendlyError(data ? data.error : ""))
            return false
        }
        if (!data.sections) {
            leaveStartup(friendlyError(""))
            return false
        }
        startupTimer.stop()
        startupSlow = false
        return true
    }

    function handleReply(data, replyType) {
        if (screen === "startup") {
            if (!handleStartup(data, replyType))
                return
        } else if (replyType <= startupLast) {
            // A late startup reply must not close Setup.
            return
        }
        var coverReply = isCoverReply(replyType)
        if (coverReply)
            delete coverRequests[replyType]
        if (!coverReply && ownsStatus(replyType))
            busy = false
        if (!data.ok) {
            if (!coverReply && ownsStatus(replyType)) {
                statusText = friendlyError(data.error)
                if (data.error === "not_downloaded" && resume) {
                    var offlineShelf = ({})
                    for (var offlineKey in shelf)
                        offlineShelf[offlineKey] = shelf[offlineKey]
                    var offlineResume = ({})
                    for (var resumeKey in resume)
                        offlineResume[resumeKey] = resume[resumeKey]
                    offlineResume.unavailable = true
                    offlineShelf["continue"] = offlineResume
                    shelf = offlineShelf
                }
            }
            return
        }
        if (data.saved) {
            if (ownsStatus(replyType))
                statusText = "Saved for offline reading."
            return
        }
        if (ownsStatus(replyType) && (!data.cover_file || data.sections || data.chapters || data.page_file))
            statusText = ""
        if (data.settings)
            snapshot = data
        if (data.sections && ownsStatus(replyType)) {
            var keepCategoryX = categoryBar.contentX
            shelf = data
            snapshot = data
            var stayOnSetup = screen === "setup" && replyType === setupHold
            if (!stayOnSetup && (data.closed || (screen !== "reader" && screen !== "chapters")))
                screen = "library"
            categoryBar.contentX = keepCategoryX
            Qt.callLater(function() {
                categoryBar.contentX = keepCategoryX
            })
        }
        if (data.chapters && ownsStatus(replyType)) {
            chaptersState = data
            if (!(screen === "setup" && replyType === setupHold))
                screen = "chapters"
        }
        if ((data.page_file || data.finished) && ownsStatus(replyType)) {
            if (data.finished) {
                if (!(screen === "setup" && replyType === setupHold))
                    statusText = "End of chapter"
            } else if (!(screen === "setup" && replyType === setupHold)) {
                var keepFooter = screen === "reader" && footerShown
                reader = data
                screen = "reader"
                footerShown = keepFooter
            }
        }
        if (data.has_server === false && ownsStatus(replyType)) {
            screen = "setup"
            fillSetup()
            setupHold = replyType
        }
        if (screen !== "setup")
            hideKeyboard()
        if (data.has_server === true && screen === "setup" && ownsStatus(replyType)) {
            fillSetup()
            send({op: "library", refresh: true})
        }
        if (data.cover_file && data.manga_id && chaptersState.manga && chaptersState.manga.id === data.manga_id) {
            var nextChapters = ({})
            for (var chapterKey in chaptersState)
                nextChapters[chapterKey] = chaptersState[chapterKey]
            nextChapters.cover_file = data.cover_file
            chaptersState = nextChapters
        }
        if (data.cover_file && data.manga_id && shelf.sections) {
            var nextSections = []
            var sections = shelf.sections
            for (var s = 0; s < sections.length; s++) {
                var section = sections[s]
                var mangas = section.mangas || []
                var nextMangas = []
                for (var m = 0; m < mangas.length; m++) {
                    var manga = mangas[m]
                    if (manga.id === data.manga_id) {
                        var nextManga = ({})
                        for (var mangaKey in manga)
                            nextManga[mangaKey] = manga[mangaKey]
                        nextManga.cover_file = data.cover_file
                        nextMangas.push(nextManga)
                    } else {
                        nextMangas.push(manga)
                    }
                }
                var nextSection = ({})
                for (var sectionKey in section)
                    nextSection[sectionKey] = section[sectionKey]
                nextSection.mangas = nextMangas
                nextSections.push(nextSection)
            }
            var nextShelf = ({})
            for (var shelfKey in shelf)
                nextShelf[shelfKey] = shelf[shelfKey]
            nextShelf.sections = nextSections
            var keepY = libraryView.contentY
            var keepX = categoryBar.contentX
            shelf = nextShelf
            libraryView.contentY = keepY
            categoryBar.contentX = keepX
            Qt.callLater(function() {
                libraryView.contentY = keepY
                categoryBar.contentX = keepX
            })
        }
    }

    function turn(delta) {
        send({op: "turn", delta: delta})
    }

    function startChapterId() {
        var chapters = chaptersState.chapters || []
        var best = null
        for (var i = 0; i < chapters.length; i++) {
            var chapter = chapters[i]
            if (!best) {
                best = chapter
                continue
            }
            var left = chapter.source_order || 0
            var right = best.source_order || 0
            if (left < right || (left === right && chapter.id < best.id))
                best = chapter
        }
        return best ? best.id : 0
    }

    function openContinue() {
        if (!chaptersState.manga)
            return
        var chapterId = chaptersState.continue_id
        if (!chapterId)
            chapterId = startChapterId()
        if (!chapterId)
            return
        readerTitle = chaptersState.manga.title
        closeToLibrary = false
        send({op: "open", manga_id: chaptersState.manga.id, chapter_id: chapterId, start_at_first: false})
    }

    function resumeReading() {
        if (!resume)
            return
        readerTitle = resume.chapter_title || ""
        closeToLibrary = true
        send({op: "continue"})
        resumeRequest = statusRequest
    }

    // The part of the detail line that must survive truncation.
    function resumeLead() {
        if (!resume)
            return ""
        var parts = []
        var number = resume.chapter_number > 0 ? "Ch. " + resume.chapter_number : ""
        if (resume.unavailable) {
            parts.push(statusText === friendlyError("not_downloaded") ? "Still offline" : "Offline")
            if (number)
                parts.push(number)
            if (resume.state === "resume")
                parts.push("p. " + ((resume.index || 0) + 1) + (resume.page_count > 0 ? "/" + resume.page_count : ""))
        } else if (resume.state === "next") {
            parts.push(number || resume.chapter_name ? "Up next" : "Next chapter")
            if (number)
                parts.push(number)
        } else {
            if (number)
                parts.push(number)
            var page = "p. " + ((resume.index || 0) + 1)
            parts.push(resume.page_count > 0 ? page + "/" + resume.page_count : page)
        }
        return parts.join("  ·  ")
    }

    function applySettings(sort, unreadOnly, category, clearCategory) {
        send({
            op: "settings",
            sort: sort,
            unread_only: unreadOnly,
            direction: shelf.settings ? shelf.settings.direction : "rtl",
            chapter_order: shelf.settings ? shelf.settings.chapter_order : "desc",
            category_id: category,
            clear_category: clearCategory
        })
    }

    onScreenChanged: {
        if (screen !== "setup")
            hideKeyboard()
    }

    Component.onCompleted: startUp()

    Timer {
        id: startupTimer
        interval: root.startupTimeout
        onTriggered: root.startupSlow = true
    }

    Item {
        id: keyboardSink
    }

    Rectangle {
        id: topBar
        visible: root.screen !== "reader"
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        height: 92
        color: paper
        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: 2
            color: line
        }
        Rectangle {
            id: exitButton
            anchors.verticalCenter: parent.verticalCenter
            anchors.left: parent.left
            anchors.leftMargin: 18
            width: 118
            height: 64
            radius: 4
            color: card
            border.width: 2
            border.color: ink
            Text {
                anchors.centerIn: parent
                color: ink
                font.pixelSize: 20
                text: "Exit"
            }
            MouseArea {
                anchors.fill: parent
                onClicked: root.leaveApp()
            }
        }
        Text {
            id: titleText
            anchors.verticalCenter: parent.verticalCenter
            anchors.left: exitButton.right
            anchors.leftMargin: 16
            anchors.right: toolbar.left
            anchors.rightMargin: 16
            elide: Text.ElideRight
            color: ink
            font.pixelSize: 34
            font.bold: true
            text: {
                if (root.screen === "library")
                    return "Kosu"
                if (root.screen === "chapters")
                    return chaptersState.manga ? chaptersState.manga.title : "Chapters"
                if (root.screen === "setup" && shelf.sections)
                    return "Setup"
                return "Kosu"
            }
        }
        Row {
            id: toolbar
            anchors.verticalCenter: parent.verticalCenter
            anchors.right: parent.right
            anchors.rightMargin: 18
            spacing: 10
            Repeater {
                model: {
                    if (root.screen === "library")
                        return ["Setup"]
                    if (root.screen === "chapters")
                        return ["Library"]
                    if (root.screen === "setup" && shelf.sections)
                        return ["Library"]
                    return []
                }
                Rectangle {
                    width: Math.max(118, label.implicitWidth + 28)
                    height: 64
                    radius: 4
                    color: {
                        if (modelData === "Unread on")
                            return ink
                        return card
                    }
                    border.width: 2
                    border.color: ink
                    Text {
                        id: label
                        anchors.centerIn: parent
                        color: modelData === "Unread on" ? paper : ink
                        font.pixelSize: 20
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
        if (label.indexOf("Sort:") === 0) {
            var order = ["title", "title_desc", "unread", "last_read"]
            var current = (shelf.settings && shelf.settings.sort) || "title"
            var next = order[(order.indexOf(current) + 1) % order.length]
            applySettings(next, unreadOn(), categoryId(), false)
        } else if (label === "Unread" || label === "Unread on") {
            applySettings((shelf.settings && shelf.settings.sort) || "title", !unreadOn(), categoryId(), false)
        } else if (label === "Refresh") {
            send({op: "library", refresh: true})
        } else if (label === "Setup") {
            fillSetup()
            screen = "setup"
            setupHold = statusRequest
        } else if (label === "Library") {
            hideKeyboard()
            screen = "library"
            send({op: "library", refresh: false})
        } else if (label === "Continue") {
            openContinue()
        } else if (label === "Save" && chaptersState.manga) {
            send({op: "save_offline", manga_id: chaptersState.manga.id})
        }
    }

    Text {
        id: statusLine
        anchors.top: topBar.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: pad
        anchors.rightMargin: pad
        anchors.topMargin: 10
        visible: root.screen !== "reader" && root.screen !== "startup" && !resumeCard.opening && (statusText !== "" || busy)
        wrapMode: Text.Wrap
        horizontalAlignment: Text.AlignHCenter
        font.pixelSize: 24
        color: root.busy || statusText === "Saved for offline reading." || statusText === "End of chapter" ? mute : "#8a1c1c"
        text: root.busy ? "Loading…" : statusText
    }

    // Startup
    Item {
        visible: root.screen === "startup"
        anchors.fill: parent
        Text {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.margins: pad
            y: Math.round(parent.height / 2) - 80
            height: 100
            verticalAlignment: Text.AlignVCenter
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            font.pixelSize: 28
            color: root.startupSlow ? ink : mute
            text: {
                if (root.startupSlow)
                    return "This is taking longer than expected."
                return root.startupGreeting ? "Loading…" : "Loading your library…"
            }
        }
        Row {
            visible: root.startupSlow
            anchors.horizontalCenter: parent.horizontalCenter
            y: Math.round(parent.height / 2) + 46
            spacing: 20
            Repeater {
                model: root.startupGreeting ? ["Try again", "Setup"] : ["Setup"]
                Rectangle {
                    width: 190
                    height: tap
                    radius: 4
                    color: card
                    border.width: 2
                    border.color: ink
                    Text {
                        anchors.centerIn: parent
                        color: ink
                        font.pixelSize: 22
                        text: modelData
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: {
                            if (modelData === "Try again")
                                root.startUp()
                            else
                                root.leaveStartup("")
                        }
                    }
                }
            }
        }
    }

    // Setup
    Flickable {
        visible: root.screen === "setup"
        anchors.top: statusLine.visible ? statusLine.bottom : topBar.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        contentHeight: setupCard.height + 56
        clip: true
        onVisibleChanged: {
            if (!visible)
                root.hideKeyboard()
        }
        Rectangle {
            id: setupCard
            x: Math.max(pad, (root.width - width) / 2)
            y: Math.max(28, Math.round((root.height - topBar.height - height) / 2) - 20)
            width: Math.min(root.width - pad * 2, 680)
            height: setupColumn.height + 40
            color: card
            border.width: 2
            border.color: ink
        Column {
            id: setupColumn
            x: 20
            y: 20
            width: setupCard.width - 40
            spacing: 14
            Text {
                width: parent.width
                wrapMode: Text.Wrap
                font.pixelSize: 22
                color: mute
                text: "Connect to your Suwayomi server to load the library."
            }
            Text { font.pixelSize: 20; color: ink; text: "Server address" }
            Rectangle {
                width: parent.width
                height: tap
                color: card
                border.width: 2
                border.color: ink
                TextField {
                    id: urlField
                    anchors.fill: parent
                    anchors.margins: 4
                    font.pixelSize: 24
                    color: ink
                    placeholderText: "http://192.168.1.20:4567"
                    placeholderTextColor: mute
                    background: Item {}
                    selectByMouse: true
                    onAccepted: root.connectServer()
                }
            }
            Text { font.pixelSize: 20; color: ink; text: "Authentication" }
            Grid {
                width: parent.width
                columns: 2
                spacing: 10
                Repeater {
                    model: [
                        {id: "none", label: "None"},
                        {id: "basic_auth", label: "Basic"},
                        {id: "ui_login", label: "UI login"},
                        {id: "simple_login", label: "Simple login"}
                    ]
                    Rectangle {
                        width: (setupColumn.width - 10) / 2
                        height: 60
                        radius: 4
                        color: root.authMode === modelData.id ? ink : card
                        border.width: 2
                        border.color: ink
                        Text {
                            anchors.centerIn: parent
                            color: root.authMode === modelData.id ? paper : ink
                            font.pixelSize: 22
                            text: modelData.label
                        }
                        MouseArea {
                            anchors.fill: parent
                            onClicked: {
                                root.hideKeyboard()
                                root.authMode = modelData.id
                                if (modelData.id === "none")
                                    passField.text = ""
                                root.statusText = ""
                            }
                        }
                    }
                }
            }
            Text {
                visible: root.authMode !== "none"
                font.pixelSize: 20
                color: ink
                text: "Username"
            }
            Rectangle {
                visible: root.authMode !== "none"
                width: parent.width
                height: tap
                color: card
                border.width: 2
                border.color: ink
                TextField {
                    id: userField
                    anchors.fill: parent
                    anchors.margins: 4
                    font.pixelSize: 24
                    color: ink
                    placeholderText: "Username"
                    placeholderTextColor: mute
                    background: Item {}
                    selectByMouse: true
                    onAccepted: root.connectServer()
                }
            }
            Text {
                visible: root.authMode !== "none"
                font.pixelSize: 20
                color: ink
                text: "Password"
            }
            Rectangle {
                visible: root.authMode !== "none"
                width: parent.width
                height: tap
                color: card
                border.width: 2
                border.color: ink
                TextField {
                    id: passField
                    anchors.fill: parent
                    anchors.margins: 4
                    font.pixelSize: 24
                    color: ink
                    echoMode: TextInput.Password
                    placeholderText: "Password"
                    placeholderTextColor: mute
                    background: Item {}
                    selectByMouse: true
                    onAccepted: root.connectServer()
                }
            }
            Text {
                visible: root.authMode !== "none" && root.addressHasPassword(urlField.text)
                width: parent.width
                wrapMode: Text.Wrap
                font.pixelSize: 18
                color: mute
                text: "Leave the password blank to keep the saved password."
            }
            Rectangle {
                width: parent.width
                height: 72
                radius: 4
                color: ink
                Text {
                    anchors.centerIn: parent
                    color: paper
                    font.pixelSize: 26
                    font.bold: true
                    text: "Connect"
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: root.connectServer()
                }
            }
        }
        }
    }

    // Library
    Item {
        id: libraryPane
        visible: root.screen === "library"
        anchors.top: statusLine.visible ? statusLine.bottom : topBar.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        clip: true
        // Continue reading. It sits above the filters because it ignores them.
        Rectangle {
            id: resumeCard
            readonly property real scaleUp: root.width >= 1300 ? 1.2 : 1
            readonly property bool opening: root.resumeRequest !== 0 && root.resumeRequest === root.statusRequest && root.busy
            readonly property bool unavailable: !!root.resume && !!root.resume.unavailable
            visible: !!root.resume
            x: pad
            y: 16
            width: parent.width - pad * 2
            height: Math.max(Math.round(128 * scaleUp), resumeText.height + 36)
            radius: 4
            color: card
            border.width: 2
            border.color: ink
            Rectangle {
                id: resumeCover
                x: 14
                anchors.verticalCenter: parent.verticalCenter
                height: Math.round(100 * resumeCard.scaleUp)
                width: Math.round(height * 0.7)
                color: "#e6e0d4"
                border.width: 1
                border.color: ink
                clip: true
                Image {
                    anchors.fill: parent
                    anchors.margins: 1
                    fillMode: Image.PreserveAspectCrop
                    cache: false
                    source: root.resume ? root.fileUrl(root.resume.cover_file) : ""
                    visible: !!root.resume && !!root.resume.cover_file
                }
                Text {
                    anchors.centerIn: parent
                    visible: !!root.resume && !root.resume.cover_file
                    font.pixelSize: Math.round(36 * resumeCard.scaleUp)
                    color: ink
                    text: root.resume ? (root.resume.letter || "?") : ""
                }
            }
            Column {
                id: resumeText
                anchors.left: resumeCover.right
                anchors.leftMargin: 18
                anchors.right: resumeButton.left
                anchors.rightMargin: 18
                anchors.verticalCenter: parent.verticalCenter
                spacing: 8
                Text {
                    width: parent.width
                    wrapMode: Text.Wrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                    font.pixelSize: Math.round(26 * resumeCard.scaleUp)
                    font.bold: true
                    color: ink
                    text: root.resume ? root.resume.manga_title : ""
                }
                Item {
                    width: parent.width
                    height: resumeLead.implicitHeight
                    Text {
                        id: resumeLead
                        width: Math.min(implicitWidth, parent.width)
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                        font.pixelSize: Math.round(21 * resumeCard.scaleUp)
                        color: "#2e2b27"
                        text: root.resumeLead()
                    }
                    Text {
                        anchors.left: resumeLead.right
                        anchors.right: parent.right
                        visible: width > 60
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                        font.pixelSize: resumeLead.font.pixelSize
                        color: resumeLead.color
                        text: {
                            var name = root.resume && !resumeCard.unavailable ? (root.resume.chapter_name || "") : ""
                            if (!name)
                                return ""
                            return resumeLead.text ? "  ·  " + name : name
                        }
                    }
                }
                Rectangle {
                    visible: !!root.resume && root.resume.state === "resume" && root.resume.page_count > 0
                    width: resumeCard.scaleUp > 1 ? Math.min(parent.width, 640) : parent.width
                    height: 8
                    color: "#bdb5a6"
                    Rectangle {
                        width: root.resume && root.resume.page_count > 0 ? parent.width * Math.min(1, ((root.resume.index || 0) + 1) / root.resume.page_count) : 0
                        height: parent.height
                        color: ink
                    }
                }
            }
            Rectangle {
                id: resumeButton
                anchors.right: parent.right
                anchors.rightMargin: 16
                anchors.verticalCenter: parent.verticalCenter
                width: Math.round(156 * resumeCard.scaleUp)
                height: Math.round(tap * resumeCard.scaleUp)
                radius: 4
                color: resumeCard.unavailable ? card : ink
                border.width: 2
                border.color: ink
                Text {
                    anchors.centerIn: parent
                    color: resumeCard.unavailable ? ink : paper
                    font.pixelSize: Math.round(22 * resumeCard.scaleUp)
                    font.bold: true
                    text: {
                        if (resumeCard.opening)
                            return "Opening…"
                        if (resumeCard.unavailable)
                            return "Retry"
                        return root.resume && root.resume.state === "next" ? "Read next" : "Continue"
                    }
                }
            }
            MouseArea {
                anchors.fill: parent
                onClicked: {
                    if (!resumeCard.opening)
                        root.resumeReading()
                }
            }
        }
        Row {
            id: libraryTools
            anchors.top: root.resume ? resumeCard.bottom : parent.top
            anchors.topMargin: root.resume ? 22 : 12
            anchors.left: parent.left
            anchors.leftMargin: pad
            spacing: 10
            Repeater {
                model: [root.sortLabel(), root.unreadOn() ? "Unread on" : "Unread", "Refresh"]
                Rectangle {
                    width: Math.max(118, toolLabel.implicitWidth + 28)
                    height: 64
                    radius: 4
                    color: modelData === "Unread on" ? ink : card
                    border.width: 2
                    border.color: ink
                    Text {
                        id: toolLabel
                        anchors.centerIn: parent
                        color: modelData === "Unread on" ? paper : ink
                        font.pixelSize: 20
                        text: modelData
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: root.onToolbar(modelData)
                    }
                }
            }
        }
        Flickable {
            id: categoryBar
            anchors.top: libraryTools.bottom
            anchors.topMargin: 12
            anchors.left: parent.left
            anchors.right: parent.right
            height: 68
            contentWidth: categoryRow.x + categoryRow.width + pad
            flickableDirection: Flickable.HorizontalFlick
            clip: true
            Row {
                id: categoryRow
                x: pad
                spacing: 10
                Repeater {
                    model: {
                        var items = [{id: null, name: "All"}]
                        var cats = shelf.categories || []
                        for (var i = 0; i < cats.length; i++)
                            items.push({id: cats[i].id, name: cats[i].name})
                        return items
                    }
                    Rectangle {
                        width: Math.max(96, catLabel.implicitWidth + 28)
                        height: 64
                        radius: 4
                        readonly property bool chosen: {
                            var selected = root.categoryId()
                            if (modelData.id === null)
                                return selected === null
                            return selected === modelData.id
                        }
                        color: chosen ? ink : card
                        border.width: 2
                        border.color: ink
                        Text {
                            id: catLabel
                            anchors.centerIn: parent
                            color: chosen ? paper : ink
                            font.pixelSize: 20
                            text: modelData.name
                        }
                        MouseArea {
                            anchors.fill: parent
                            onClicked: {
                                if (modelData.id === null)
                                    root.applySettings((shelf.settings && shelf.settings.sort) || "title", root.unreadOn(), null, true)
                                else
                                    root.applySettings((shelf.settings && shelf.settings.sort) || "title", root.unreadOn(), modelData.id, false)
                            }
                        }
                    }
                }
            }
        }
    Flickable {
        id: libraryView
        anchors.top: categoryBar.bottom
        anchors.topMargin: 8
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        contentHeight: shelfColumn.height + 36
        clip: true
        Column {
            id: shelfColumn
            width: parent.width
            spacing: 22
            Item { width: 1; height: 4 }
            Text {
                visible: !(shelf.sections && shelf.sections.length)
                width: parent.width - pad * 2
                x: pad
                wrapMode: Text.Wrap
                font.pixelSize: 24
                color: mute
                text: root.unreadOn() ? "No unread titles in this view." : "No titles in this library yet."
            }
            Repeater {
                model: shelf.sections || []
                Column {
                    width: shelfColumn.width
                    spacing: 12
                    Text {
                        x: pad
                        font.pixelSize: 26
                        font.bold: true
                        color: ink
                        text: modelData.title
                    }
                    Grid {
                        x: pad
                        columns: root.shelfCols
                        columnSpacing: root.shelfGap
                        rowSpacing: 20
                        Repeater {
                            model: modelData.mangas
                            Item {
                                width: root.shelfCell
                                height: coverBox.height + 58
                                Rectangle {
                                    id: coverBox
                                    width: parent.width
                                    height: Math.round(parent.width * 1.42)
                                    color: card
                                    border.width: 2
                                    border.color: ink
                                    clip: true
                                    Image {
                                        anchors.fill: parent
                                        anchors.margins: 2
                                        fillMode: Image.PreserveAspectCrop
                                        cache: false
                                        source: root.fileUrl(modelData.cover_file)
                                        visible: !!modelData.cover_file
                                    }
                                    Text {
                                        anchors.centerIn: parent
                                        visible: !modelData.cover_file
                                        font.pixelSize: 56
                                        color: ink
                                        text: modelData.letter || "?"
                                    }
                                    Rectangle {
                                        visible: modelData.unread > 0
                                        anchors.top: parent.top
                                        anchors.right: parent.right
                                        anchors.margins: 8
                                        width: unreadBadge.implicitWidth + 16
                                        height: 32
                                        color: ink
                                        Text {
                                            id: unreadBadge
                                            anchors.centerIn: parent
                                            color: paper
                                            font.pixelSize: 18
                                            text: modelData.unread
                                        }
                                    }
                                }
                                Text {
                                    anchors.top: coverBox.bottom
                                    anchors.topMargin: 8
                                    width: parent.width
                                    height: 48
                                    wrapMode: Text.Wrap
                                    elide: Text.ElideRight
                                    maximumLineCount: 2
                                    font.pixelSize: 20
                                    color: ink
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
    }

    // Chapters
    Item {
        id: chaptersPane
        visible: root.screen === "chapters"
        anchors.top: statusLine.visible ? statusLine.bottom : topBar.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        clip: true
        Row {
            id: chapterTools
            anchors.top: parent.top
            anchors.topMargin: 12
            anchors.left: parent.left
            anchors.leftMargin: pad
            spacing: 10
            Repeater {
                model: ["Continue", "Save"]
                Rectangle {
                    width: Math.max(118, chapterToolLabel.implicitWidth + 28)
                    height: 64
                    radius: 4
                    color: card
                    border.width: 2
                    border.color: ink
                    Text {
                        id: chapterToolLabel
                        anchors.centerIn: parent
                        color: ink
                        font.pixelSize: 20
                        text: modelData
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: root.onToolbar(modelData)
                    }
                }
            }
        }
    Flickable {
        id: chaptersView
        anchors.top: chapterTools.bottom
        anchors.topMargin: 8
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        contentHeight: chapterColumn.height + 36
        clip: true
        Column {
            id: chapterColumn
            width: parent.width
            spacing: 0
            Item { width: 1; height: 18 }
            Item {
                width: parent.width
                height: 168
                Rectangle {
                    x: pad
                    y: 0
                    width: 108
                    height: 152
                    color: card
                    border.width: 2
                    border.color: ink
                    clip: true
                    Image {
                        anchors.fill: parent
                        anchors.margins: 2
                        fillMode: Image.PreserveAspectCrop
                        cache: false
                        source: root.fileUrl(chaptersState.cover_file)
                        visible: !!chaptersState.cover_file
                    }
                }
                Text {
                    x: pad + 128
                    y: 8
                    width: parent.width - pad * 2 - 128
                    elide: Text.ElideRight
                    font.pixelSize: 28
                    font.bold: true
                    color: ink
                    text: chaptersState.manga ? chaptersState.manga.title : ""
                }
                Text {
                    x: pad + 128
                    y: 52
                    width: parent.width - pad * 2 - 128
                    font.pixelSize: 20
                    color: mute
                    text: chaptersState.manga ? (chaptersState.manga.author || "") : ""
                }
                Text {
                    x: pad + 128
                    y: 84
                    width: parent.width - pad * 2 - 128
                    font.pixelSize: 20
                    color: mute
                    text: {
                        var chapters = chaptersState.chapters || []
                        var n = chapters.length
                        var unread = 0
                        for (var i = 0; i < chapters.length; i++) {
                            if (chapters[i].badge !== "read")
                                unread += 1
                        }
                        return n + (n === 1 ? " chapter" : " chapters") + (unread ? ("  ·  " + unread + " unread") : "")
                    }
                }
            }
            Text {
                visible: !(chaptersState.chapters && chaptersState.chapters.length)
                x: pad
                width: parent.width - pad * 2
                font.pixelSize: 24
                color: mute
                text: "No chapters for this title."
            }
            Repeater {
                model: chaptersState.chapters || []
                Rectangle {
                    width: chapterColumn.width
                    height: 84
                    color: modelData.badge === "read" ? "#efeae0" : paper
                    Rectangle {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        height: 1
                        color: line
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: parent.left
                        anchors.leftMargin: pad
                        anchors.right: badge.left
                        anchors.rightMargin: 16
                        elide: Text.ElideRight
                        font.pixelSize: 24
                        color: ink
                        text: modelData.label
                    }
                    Text {
                        id: badge
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.right: parent.right
                        anchors.rightMargin: pad
                        font.pixelSize: 20
                        color: mute
                        text: {
                            if (modelData.badge === "read")
                                return "Read"
                            if (modelData.badge === "started")
                                return "Page " + (modelData.resume_index + 1)
                            if (modelData.page_count)
                                return modelData.page_count + " pages"
                            return ""
                        }
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: {
                            root.readerTitle = modelData.label
                            root.closeToLibrary = false
                            send({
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
    }
    }

    // Reader
    Item {
        visible: root.screen === "reader"
        anchors.fill: parent
        Rectangle {
            anchors.fill: parent
            color: paper
        }
        Item {
            id: pageStage
            anchors.fill: parent
            anchors.topMargin: root.footerShown ? 92 : 0
            anchors.bottomMargin: root.footerShown ? 120 : 0
            Image {
                id: pageImage
                anchors.centerIn: parent
                readonly property bool rotated: {
                    var pageW = sourceSize.width
                    var pageH = sourceSize.height
                    if (pageW <= 0 || pageH <= 0)
                        return false
                    return (pageW > pageH && root.width < root.height)
                        || (pageW < pageH && root.width > root.height)
                }
                width: rotated ? pageStage.height : pageStage.width
                height: rotated ? pageStage.width : pageStage.height
                rotation: rotated ? 90 : 0
                fillMode: Image.PreserveAspectFit
                cache: false
                asynchronous: false
                source: root.fileUrl(reader.page_file)
            }
        }
        MouseArea {
            id: pageTap
            anchors.fill: parent
            anchors.topMargin: root.footerShown ? 92 : 0
            anchors.bottomMargin: root.footerShown ? 120 : 0
            property real pressX: 0
            property bool swiped: false
            onPressed: {
                pressX = mouse.x
                swiped = false
            }
            onReleased: {
                var dx = mouse.x - pressX
                if (Math.abs(dx) > 80) {
                    swiped = true
                    var ltr = reader.direction === "ltr"
                    if (dx < 0)
                        root.turn(ltr ? 1 : -1)
                    else
                        root.turn(ltr ? -1 : 1)
                }
            }
            onClicked: {
                if (swiped) {
                    swiped = false
                    return
                }
                if (root.footerShown) {
                    root.footerShown = false
                    return
                }
                var w = root.width
                if (mouse.x < w / 3)
                    root.turn(-1)
                else if (mouse.x > w * 2 / 3)
                    root.turn(1)
                else
                    root.footerShown = true
            }
        }
        Rectangle {
            visible: root.footerShown
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            height: 92
            color: paper
            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: 2
                color: line
            }
            MouseArea {
                anchors.fill: parent
            }
            Rectangle {
                id: readerExitButton
                anchors.verticalCenter: parent.verticalCenter
                anchors.left: parent.left
                anchors.leftMargin: 18
                width: 118
                height: 64
                radius: 4
                color: card
                border.width: 2
                border.color: ink
                Text {
                    anchors.centerIn: parent
                    color: ink
                    font.pixelSize: 20
                    text: "Exit"
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: root.leaveApp()
                }
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                anchors.left: readerExitButton.right
                anchors.leftMargin: 16
                anchors.right: closeButton.left
                anchors.rightMargin: 16
                elide: Text.ElideRight
                color: ink
                font.pixelSize: 26
                font.bold: true
                text: {
                    var chapter = reader.chapter_title || readerTitle
                    var manga = reader.manga_title || (chaptersState.manga ? chaptersState.manga.title : "")
                    if (chapter && manga && chapter !== manga)
                        return manga + "  ·  " + chapter
                    return chapter || manga || "Chapter"
                }
            }
            Rectangle {
                id: closeButton
                anchors.verticalCenter: parent.verticalCenter
                anchors.right: parent.right
                anchors.rightMargin: 18
                width: 132
                height: 64
                radius: 4
                color: ink
                Text {
                    anchors.centerIn: parent
                    color: paper
                    font.pixelSize: 22
                    text: "Close"
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: send({op: "close_chapter", to_library: root.closeToLibrary})
                }
            }
        }
        Rectangle {
            visible: root.footerShown
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: 120
            color: paper
            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                height: 2
                color: line
            }
            MouseArea {
                anchors.fill: parent
            }
            Rectangle {
                id: prevButton
                anchors.verticalCenter: parent.verticalCenter
                anchors.left: parent.left
                anchors.leftMargin: pad
                width: 148
                height: 64
                radius: 4
                color: root.canPrev ? card : paper
                border.width: 2
                border.color: root.canPrev ? ink : line
                Text {
                    anchors.centerIn: parent
                    color: root.canPrev ? ink : mute
                    font.pixelSize: 22
                    font.bold: true
                    text: "Previous"
                }
                MouseArea {
                    anchors.fill: parent
                    enabled: root.canPrev
                    onClicked: root.turn(-1)
                }
            }
            Text {
                anchors.centerIn: parent
                color: ink
                font.pixelSize: 28
                text: (reader.page || 0) + " / " + (reader.count || 0)
            }
            Rectangle {
                id: nextButton
                anchors.verticalCenter: parent.verticalCenter
                anchors.right: parent.right
                anchors.rightMargin: pad
                width: 148
                height: 64
                radius: 4
                color: ink
                Text {
                    anchors.centerIn: parent
                    color: paper
                    font.pixelSize: 22
                    font.bold: true
                    text: "Next"
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: root.turn(1)
                }
            }
        }
        Rectangle {
            visible: root.statusText !== ""
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: root.footerShown ? 132 : 28
            width: Math.min(root.width - pad * 2, readerStatus.implicitWidth + 36)
            height: 48
            radius: 4
            color: paper
            border.width: 2
            border.color: ink
            Text {
                id: readerStatus
                anchors.centerIn: parent
                font.pixelSize: 22
                color: ink
                text: root.statusText
            }
            MouseArea {
                anchors.fill: parent
            }
        }
    }
}
