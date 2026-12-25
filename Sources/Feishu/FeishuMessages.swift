import Foundation

struct FeishuMessage: Identifiable, Equatable {
    let id: String
    let chat: String
    let sender: String
    let date: Date
    enum Part: Equatable {
        case text(String)
        case image(String)
    }
    let parts: [Part]
    var text: String {
        parts.map { part in
            switch part {
            case let .text(value): return value
            case .image: return "[Image]"
            }
        }.joined(separator: " ")
    }

    init?(_ json: FeishuJSON) {
        guard let id = json["message_id"] as? String, id.hasPrefix("om_"),
            let chat = json["chat_id"] as? String, chat.hasPrefix("oc_"),
            let millis = json["create_time"] as? String, let time = Double(millis), time.isFinite,
            let sender = (json["sender"] as? FeishuJSON)?["id"] as? String
        else { return nil }
        self.id = id
        self.chat = chat
        self.sender = sender
        date = Date(timeIntervalSince1970: time / 1000)
        let kind = json["msg_type"] as? String ?? "message"
        if json["deleted"] as? Bool == true {
            parts = [.text("[Deleted]")]
            return
        }
        let raw = (json["body"] as? FeishuJSON)?["content"] as? String ?? ""
        let body = (try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? FeishuJSON) ?? [:]
        var content: [Part] = []
        if kind == "text", var value = body["text"] as? String {
            for mention in json["mentions"] as? [FeishuJSON] ?? [] {
                if let key = mention["key"] as? String, !key.isEmpty, let name = mention["name"] as? String {
                    value = value.replacingOccurrences(of: key, with: "@" + name)
                }
            }
            content.append(.text(value))
        } else if kind == "image", let key = body["image_key"] as? String {
            content.append(.image(key))
        } else if kind == "post" {
            let post = (body["en_us"] ?? body["zh_cn"]) as? FeishuJSON ?? body
            var lines: [String] = []
            if let title = post["title"] as? String, !title.isEmpty { lines.append(title) }
            func flushLines() {
                guard !lines.isEmpty else { return }
                content.append(.text(lines.joined(separator: "\n")))
                lines.removeAll()
            }
            for paragraph in post["content"] as? [[FeishuJSON]] ?? [] {
                var line = ""
                for node in paragraph {
                    if node["tag"] as? String == "img", let key = node["image_key"] as? String {
                        if !line.isEmpty { lines.append(line); line = "" }
                        flushLines()
                        content.append(.image(key))
                    } else {
                        line += (node["text"] ?? node["user_name"] ?? node["href"]) as? String ?? ""
                    }
                }
                if !line.isEmpty { lines.append(line) }
            }
            flushLines()
        }
        parts = content.isEmpty ? [.text("[\(kind)]")] : content
    }
}

struct FeishuConversation: Identifiable, Equatable {
    var id: String { latest.chat }
    let title: String
    let group: Bool
    let recipient: String?
    var identified: Bool { recipient != nil }
    var latest: FeishuMessage
    // An outgoing reply can be newer than an incoming message in the same poll.
    let latestIncoming: Date?
}

actor FeishuMessages {
    let client: FeishuClient
    let images: FeishuImages
    let employee: String
    let canSend: Bool
    private var names: [String: String] = [:]
    private var groups: [String: String] = [:]
    private var cached: [String: FeishuMessage] = [:]
    private var cacheExpiry = Date.distantPast

    init(client: FeishuClient, employee: String, canSend: Bool) {
        self.client = client
        images = FeishuImages(client: client)
        self.employee = employee
        self.canSend = canSend
    }

    private func find(group: Bool) async throws -> [String] {
        var data: FeishuJSON = ["query": "", "chat_type": group ? "group_chat" : "p2p_chat", "from_type": "user"]
        if group { data["at_chatter_ids"] = [employee] }
        let result = try await client.call(
            "search_v2_message_create",
            [
                "data": data, "params": ["page_size": group ? 5 : 12, "user_id_type": "open_id"] as FeishuJSON,
            ])
        return result["items"] as? [String] ?? []
    }

    private func resolve(_ messages: [FeishuMessage]) async throws {
        let missing = Set(messages.map(\.sender)).filter { $0.hasPrefix("ou_") && $0 != employee && names[$0] == nil }
        let ids = Array(missing)
        for start in stride(from: 0, to: ids.count, by: 10) {
            do {
                let result = try await client.call(
                    "contact_user_basicBatch",
                    [
                        "data": ["user_ids": Array(ids[start...].prefix(10))], "params": ["user_id_type": "open_id"],
                    ])
                for user in result["users"] as? [FeishuJSON] ?? [] {
                    if let id = user["user_id"] as? String, let name = user["name"] as? String, !name.isEmpty {
                        names[id] = name
                    }
                }
            } catch FeishuError.permission { continue }
        }
    }

    private func lookup(_ id: String) async throws -> FeishuMessage? {
        if let hit = cached[id] { return hit }
        do {
            let result = try await client.call(
                "im_v1_message_get",
                [
                    "path": ["message_id": id], "params": ["user_id_type": "open_id"],
                ])
            guard let raw = (result["items"] as? [FeishuJSON])?.first,
                let message = FeishuMessage(raw), message.id == id
            else { return nil }
            cached[id] = message
            return message
        } catch FeishuError.permission { return nil }
    }

    // The connector admits four simultaneous requests. Keep two available
    // for opening a conversation and sending while the inbox is loading.
    func inbox() async throws -> [FeishuConversation] {
        if Date() >= cacheExpiry {
            cached.removeAll()
            cacheExpiry = Date().addingTimeInterval(600)
        }
        async let directSearch = find(group: false)
        async let groupSearch = find(group: true)
        let (direct, mentions) = try await (directSearch, groupSearch)
        let groupIDs = Set(mentions)
        var messages: [FeishuMessage] = []
        var pending = (direct + mentions).makeIterator()
        while let id = pending.next() {
            async let first = lookup(id)
            if let next = pending.next(), let message = try await lookup(next) { messages.append(message) }
            if let message = try await first { messages.append(message) }
        }
        let hits = Set(direct + mentions)
        cached = cached.filter { hits.contains($0.key) }
        if !hits.isEmpty && messages.isEmpty { throw FeishuError.permission }
        try await resolve(messages)
        var rows = [FeishuConversation]()
        for (chat, items) in Dictionary(grouping: messages, by: \.chat) {
            guard let newest = items.max(by: { $0.date < $1.date }) else { continue }
            let group = groupIDs.contains(newest.id)
            if group && groups[chat] == nil {
                do {
                    let info = try await client.call("im_v1_chat_get", ["path": ["chat_id": chat]])
                    if let title = info["name"] as? String, !title.isEmpty { groups[chat] = title }
                } catch FeishuError.permission { /* Show unresolved mentions read-only. */  }
            }
            let peer = items.first { $0.sender != employee }?.sender
            if !group && peer == nil { continue }
            let title = group ? groups[chat] : peer.flatMap { names[$0] }
            let fallback =
                group
                ? "Mention · " + (names[newest.sender] ?? String(chat.suffix(6))) : "DM · " + String(chat.suffix(6))
            rows.append(
                FeishuConversation(
                    title: title ?? fallback, group: group,
                    recipient: title == nil ? nil : (group ? chat : peer), latest: newest,
                    latestIncoming: items.filter { $0.sender != employee }.map(\.date).max()))
        }
        return rows.sorted { $0.latest.date > $1.latest.date }
    }

    func history(_ chat: String) async throws -> ([FeishuMessage], [String: String]) {
        let params: FeishuJSON = [
            "container_id": chat, "container_id_type": "chat", "sort_type": "ByCreateTimeDesc",
            "page_size": 30, "user_id_type": "open_id",
        ]
        let result = try await client.call("im_v1_message_list", ["params": params])
        let messages = (result["items"] as? [FeishuJSON] ?? []).compactMap(FeishuMessage.init)
            .filter { $0.chat == chat }.reversed()
        let history = Array(messages)
        for message in history where cached[message.id] != nil { cached[message.id] = message }
        return (history, names)
    }

    func senderNames(for messages: [FeishuMessage]) async throws -> [String: String] {
        try await resolve(messages)
        return names
    }

    func send(_ text: String, to row: FeishuConversation, requestID: UUID) async throws -> String {
        guard canSend, let recipient = row.recipient, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            text.utf16.count <= 4000
        else { throw FeishuError.permission }
        let result = try await client.call(
            "im_v1_message_create",
            [
                "recipient": recipient, "text": text, "request_id": requestID.uuidString.lowercased(),
            ])
        guard let id = result["message_id"] as? String, id.hasPrefix("om_") else { throw FeishuError.invalid }
        return id
    }
}
