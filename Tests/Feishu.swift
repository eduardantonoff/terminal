import AppKit

private final class OfflineFeishuFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.timedOut)) }
}

private final class FeishuFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    private func tool(_ name: String, _ arguments: FeishuJSON) -> FeishuJSON {
        switch name {
        case "lumen_account": return ["open_id": "ou_me"]
        case "search_v2_message_create":
            let data = arguments["data"] as! FeishuJSON
            precondition(data["at_chatter_ids"] == nil && data["from_ids"] == nil)
            if data["chat_type"] as? String == "group_chat" {
                return ["items": ["om_mention", "om_group_sent"]]
            }
            return ["items": ["om_new", "om_old", "om_direct_sent"]]
        case "im_v1_message_get":
            let id = (arguments["path"] as! [String: String])["message_id"]!
            return ["items": [message(id)]]
        case "im_v1_message_list":
            if (arguments["params"] as? FeishuJSON)?["container_id"] as? String == "oc_group" {
                let older = (1...29).map { index -> FeishuJSON in
                    var item = message(index == 1 ? "om_old" : "om_mine")
                    item["chat_id"] = "oc_group"
                    item["create_time"] = String(1000 - index)
                    if index != 1 { item["message_id"] = "om_group_\(index)" }
                    return item
                }
                return ["items": [message("om_mention")] + older]
            }
            return ["items": [message("om_new"), message("om_mine"), message("om_old"), message("om_mention")]]
        case "im_v1_chat_get":
            let chat = (arguments["path"] as! [String: String])["chat_id"]
            if chat == "oc_direct_sent" { return [:] }
            return ["name": chat == "oc_group_sent" ? "Design" : "Operations"]
        case "contact_user_basicBatch": return ["users": [["user_id": "ou_alex", "name": "Alex"]]]
        default: fatalError("Unexpected Feishu tool")
        }
    }

    private func message(_ id: String) -> FeishuJSON {
        if id.hasSuffix("_sent") {
            return [
                "chat_id": id.replacingOccurrences(of: "om_", with: "oc_"), "message_id": id,
                "sender": ["id": "ou_me"], "msg_type": "text", "create_time": id == "om_group_sent" ? "900" : "800",
                "body": ["content": #"{"text":"Sent without a mention"}"#],
            ]
        }
        return [
            "chat_id": id == "om_mention" ? "oc_group" : "oc_direct", "message_id": id,
            "sender": ["id": id == "om_mine" ? "ou_me" : "ou_alex"], "msg_type": id == "om_old" ? "image" : "text",
            "create_time": id == "om_new" ? "2000" : id == "om_mine" ? "1500" : "1000",
            "body": ["content": id == "om_old" ? #"{"image_key":"img_sample"}"# : #"{"text":"Hi @_user_1"}"#],
            "mentions": [["key": "@_user_1", "name": "Lee"]],
        ]
    }

    override func startLoading() {
        let url = request.url!
        var result: FeishuJSON = [:]
        if url.path == "/token" {
            result = ["access_token": "test", "refresh_token": "rotated", "expires_in": 3600]
        } else if url.path == "/mcp" {
            precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer test")
            var body = request.httpBody ?? Data()
            if let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var buf = [UInt8](repeating: 0, count: 512)
                while stream.hasBytesAvailable {
                    let count = stream.read(&buf, maxLength: 512)
                    if count <= 0 { break }
                    body.append(contentsOf: buf.prefix(count))
                }
            }
            let rpc = try! JSONSerialization.jsonObject(with: body) as! FeishuJSON
            let params = rpc["params"] as! FeishuJSON
            var value: FeishuJSON = [:]
            switch rpc["method"] as! String {
            case "tools/call":
                if params["name"] as? String == "im_v1_messageResource_get" {
                    let args = params["arguments"] as! FeishuJSON
                    precondition(
                        args["path"] as? [String: String] == ["message_id": "om_old", "file_key": "img_sample"])
                    precondition(args["params"] as? [String: String] == ["type": "image"])
                    // A red source makes an accidental color preview visible in the test window.
                    let pixel =
                        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAAXNSR0IArs4c6QAAADhlWElmTU0AKgAAAAgAAYdpAAQAAAABAAAAGgAAAAAAAqACAAQAAAABAAAAAaADAAQAAAABAAAAAQAAAADa6r/EAAAADUlEQVQIHWP4z8DwHwAFAAH/yA9iFgAAAABJRU5ErkJggg=="
                    value = ["content": [["type": "image", "mimeType": "image/png", "data": pixel]]]
                    break
                }
                let data = tool(params["name"] as! String, params["arguments"] as! FeishuJSON)
                let text = String(decoding: try! JSONSerialization.data(withJSONObject: data), as: UTF8.self)
                value = ["content": [["type": "text", "text": text]]]
            case "initialize", "notifications/initialized": break
            default: fatalError("Unexpected RPC")
            }
            if let id = rpc["id"] { result = ["id": id, "jsonrpc": "2.0", "result": value] }
        } else {
            precondition(url.path == "/revoke")
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: result))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private func mockFeishu(_ fixture: URLProtocol.Type = FeishuFixture.self) -> FeishuClient {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [fixture]
    return FeishuClient(refreshToken: "fixture", network: URLSession(configuration: config)) {
        precondition($0 == Data("rotated".utf8))
    }
}

@MainActor func checkFeishuSidebar(_ panel: ConnectionPanel, window: NSWindow) {
    func wait(line: UInt = #line, _ condition: () -> Bool) {
        let stop = Date().addingTimeInterval(4)
        while !condition(), Date() < stop { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        precondition(condition(), "Timed out at line \(line)")
    }
    let inbox = FeishuInbox.shared
    Task { await inbox.connect(mockFeishu(), exchange: nil) }
    wait { !inbox.rows.isEmpty }
    let thread = panel.thread
    let console = thread.console!
    let shell = console.shell
    func transcript(_ view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView, !(scroll.documentView is NSTextView) { return scroll }
        return view.subviews.compactMap(transcript).first
    }
    func atBottom() -> Bool {
        guard let pane = console.previewView, let scroll = transcript(pane), let document = scroll.documentView,
            document.frame.height > scroll.contentSize.height
        else { return false }
        return abs(scroll.documentVisibleRect.maxY - document.bounds.maxY) < 3
    }
    func capture(_ name: String) {
        guard ProcessInfo.processInfo.environment["LUMEN_CAPTURE_FEISHU"] == "1" else { return }
        RunLoop.current.run(until: Date().addingTimeInterval(0.45))
        let scroll = transcript(console.previewView!)!
        let bitmap = scroll.bitmapImageRepForCachingDisplay(in: scroll.bounds)!
        scroll.cacheDisplay(in: scroll.bounds, to: bitmap)
        let file = Bundle.main.bundleURL.appendingPathComponent(name + ".png")
        try! bitmap.representation(using: .png, properties: [:])!.write(to: file)
        precondition(atBottom())
    }
    thread.open(inbox.rows[0])
    precondition(thread.history == [inbox.rows[0].latest])
    wait { thread.history.count == 3 && window.firstResponder is FeishuPane }
    func table(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView { return table }
        return view.subviews.compactMap { table(in: $0) }.first
    }
    wait {
        guard let list = table(in: panel), list.numberOfRows >= 2 else { return false }
        let actions = list.delegate?.tableView?(list, rowActionsForRow: 0, edge: .leading)
        return actions?.first?.title == "Hide"
    }
    precondition(console.previewView is FeishuPane && console.previewView?.frame == console.shellFrame)
    precondition(console.tab.root.alphaValue == 0)
    precondition(window.firstResponder === console.previewView)
    precondition(thread.row?.chatURL?.query == "openChatId=" + thread.row!.id)
    thread.open(inbox.rows[1])
    precondition(thread.history == [inbox.rows[1].latest])
    wait { thread.history.count == 30 && atBottom() }
    capture("cold-chat")
    let history = transcript(console.previewView!)!
    let wheel = CGEvent(
        scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 80, wheel2: 0, wheel3: 0)!
    history.scrollWheel(with: NSEvent(cgEvent: wheel)!)
    wait { !atBottom() }
    precondition(
        !history.hasVerticalScroller || history.verticalScroller?.isHiddenOrHasHiddenAncestor == true,
        "Transcript scroller visible while scrolling: \(String(describing: history.verticalScroller))")
    thread.open(inbox.rows[0])
    precondition(thread.history.count == 3)
    thread.open(inbox.rows[1])
    precondition(thread.history.count == 30)
    wait { atBottom() }
    capture("warm-chat")
    thread.open(inbox.rows[0])
    precondition(thread.history.allSatisfy { $0.chat == "oc_direct" })
    wait { window.firstResponder is FeishuPane }
    let direct = inbox.rows[0]
    thread.hide(direct)
    wait { thread.row == nil && window.firstResponder === shell.terminal }
    inbox.refresh()
    wait { !inbox.loading }
    precondition(!inbox.rows.contains(where: { $0.id == direct.id }) && inbox.unread.isEmpty)
    func poll(_ sender: String, _ time: String) {
        let message = FeishuMessage([
            "chat_id": direct.id, "message_id": "om_" + time, "sender": ["id": sender], "create_time": time,
        ])!
        let row = FeishuConversation(title: direct.title, group: false, latest: message)
        inbox.merge([row], employee: "ou_me")
    }
    poll("ou_me", "3000")
    precondition(inbox.rows.first?.id == direct.id && inbox.unread.isEmpty)
    thread.hide(inbox.rows[0])
    poll("ou_me", "3000")
    precondition(!inbox.rows.contains(where: { $0.id == direct.id }))
    poll("ou_alex", "4000")
    precondition(inbox.rows.first?.id == direct.id && inbox.unread == [direct.id])
    precondition(thread.row == nil && window.firstResponder === shell.terminal)
    thread.open(inbox.rows[0])
    wait { window.firstResponder is FeishuPane && !thread.history.isEmpty }
    // The desktop harness deliberately leaves its window in the background.
    if !window.isKeyWindow { inbox.viewed(direct.id, latest: inbox.rows[0].latest) }
    precondition(inbox.unread.isEmpty)
    window.sendEvent(
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
            charactersIgnoringModifiers: "\u{1b}",
            isARepeat: false, keyCode: 53)!)
    wait { thread.row == nil && window.firstResponder === shell.terminal }
    precondition(console.previewView == nil && console.tab.root.alphaValue == 1)
    print(
        "Feishu cold and cached bottom position, chat switching, hide and return, read-only focus and Escape verified")
}

func checkFeishu() throws {
    let login = FeishuLogin()
    let state = URLComponents(url: login.url, resolvingAgainstBaseURL: false)!.queryItems!.first { $0.name == "state" }!
        .value!
    let callback = FeishuLogin.redirect + "?code=test&state=\(state)&iss=" + FeishuLogin.origin + "/"
    let fields = try login.exchange(URL(string: callback)!)
    precondition(fields["code_verifier"]?.count == 43)
    for invalid in [callback + "&state=bad", callback + "wrong", callback.replacingOccurrences(of: state, with: "bad")]
    {
        precondition((try? login.exchange(URL(string: invalid)!)) == nil)
    }
    let done = DispatchSemaphore(value: 0)
    Task.detached {
        do {
            _ = try await mockFeishu(OfflineFeishuFixture.self).connect(exchange: fields)
            preconditionFailure("Unexpected sign-in on a timed out connection")
        } catch FeishuError.network(.timedOut) {}
        let api = mockFeishu()
        let me = try await api.connect(exchange: fields)
        let mailbox = FeishuMessages(client: api, employee: me)
        let rows = try await mailbox.inbox()
        precondition(rows.prefix(3).map(\.title) == ["Alex", "Operations", "Design"])
        precondition(rows[2].group && rows[2].latest.sender == me)
        precondition(rows[3].id == "oc_direct_sent" && !rows[3].group && rows[3].latest.sender == me)
        precondition(rows[1].group && rows[0].latest.text == "Hi @Lee")
        let (history, _) = try await mailbox.history("oc_direct")
        precondition(history.map(\.id) == ["om_old", "om_mine", "om_new"])
        precondition(history[1].sender == me && rows[0].latest.date == history.last?.date)
        let suite = "lumen.hidden.test." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var hidden = FeishuHiddenChats(defaults: defaults)
        hidden.hide(rows[0].id, employee: me, through: rows[0].latest.date)
        var restored = FeishuHiddenChats(defaults: defaults)
        precondition(restored.visibility(of: rows[0], employee: "ou_other") == .visible)
        precondition(restored.visibility(of: rows[0], employee: me) == .hidden)
        precondition(history.first?.parts == [.image("img_sample")])
        let image = try await mailbox.images.load(message: "om_old", key: "img_sample")
        precondition(image.width == 1 && image.height == 1)
        precondition(image.colorSpace?.model == .monochrome && image.alphaInfo == .premultipliedLast)
        let post: FeishuJSON = [
            "message_id": "om_post", "chat_id": "oc_group", "create_time": "3000", "sender": ["id": "ou_alex"],
            "msg_type": "post",
            "body": ["content": #"{"content":[[{"tag":"text","text":"Look"},{"tag":"img","image_key":"img_one"}]]}"#],
        ]
        precondition(FeishuMessage(post)?.parts == [.text("Look"), .image("img_one")])
        precondition((try? FeishuImages.thumbnail(Data("bad".utf8))) == nil)
        do {
            _ = try await api.call("im_v1_message_create", [:])
            preconditionFailure("Read-only account sent a message")
        } catch FeishuError.permission {}
        try await api.revoke()
        done.signal()
    }
    precondition(done.wait(timeout: .now() + 10) == .success)
    print("Feishu callback, inbox, history and send denial passed")
}
