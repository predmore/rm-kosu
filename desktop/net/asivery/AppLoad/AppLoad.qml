import QtQuick 2.5

Item {
    id: stub
    property string applicationID: ""
    signal messageReceived(int type, string contents)

    function sendMessage(type, contents) {
        var xhr = new XMLHttpRequest()
        xhr.open("POST", "http://127.0.0.1:8765/rpc")
        xhr.setRequestHeader("Content-Type", "application/json")
        xhr.onreadystatechange = function() {
            if (xhr.readyState === XMLHttpRequest.DONE)
                stub.messageReceived(type + 1000, xhr.responseText || "{\"ok\":false,\"error\":\"network\"}")
        }
        xhr.send(contents)
    }

    function sendMesssage(type, contents) {
        sendMessage(type, contents)
    }

    function terminate() {
    }
}
