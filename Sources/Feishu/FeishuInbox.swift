import AuthenticationServices
import Combine
import CryptoKit
import UserNotifications

// Keep only the last known message time, scoped to the account and chat.
struct FeishuHiddenChats {
    enum Visibility { case visible, hidden, returned }
    private static let key = "feishuHiddenChats"
    private let defaults: UserDefaults?
    private var cutoffs: [String: Date] {
        didSet { defaults?.set(cutoffs, forKey: Self.key) }
    }

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        cutoffs = defaults?.dictionary(forKey: Self.key) as? [String: Date] ?? [:]
    }

    private func key(_ chat: String, employee: String) -> String {
        Data(SHA256.hash(data: Data("\(employee)/\(chat)".utf8))).base64EncodedString()
    }

    mutating func hide(_ chat: String, employee: String, through date: Date) {
        cutoffs[key(chat, employee: employee)] = date
    }

    mutating func visibility(of row: FeishuConversation, employee: String) -> Visibility {
        guard !cutoffs.isEmpty else { return .visible }
        let id = key(row.id, employee: employee)
        guard let cutoff = cutoffs[id] else { return .visible }
        guard let incoming = row.latestIncoming, incoming > cutoff else { return .hidden }
        cutoffs.removeValue(forKey: id)
        return .returned
    }
}

@MainActor
final class FeishuInbox: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = FeishuInbox()

    @Published private(set) var mailbox: FeishuMessages?
    @Published private(set) var busy = false
    @Published private(set) var loading = false
    @Published private(set) var message: String?
    @Published private(set) var rows: [FeishuConversation] = []
    @Published private(set) var unread: Set<String> = []
    @Published private(set) var banners = UserDefaults.standard.bool(forKey: "feishuBanners") {
        didSet { UserDefaults.standard.set(banners, forKey: "feishuBanners") }
    }
    private var initial = true
    private var started = false
    private var nextRead = Date.distantPast
    private var client: FeishuClient?
    private var web: ASWebAuthenticationSession?
    private var anchor: NSWindow?
    private var polling: Task<Void, Never>?
    private var hidden = FeishuHiddenChats(defaults: testing ? nil : .standard)
    fileprivate let didHide = PassthroughSubject<String, Never>()

    func hide(_ item: FeishuConversation, lastSeen: Date?) {
        guard let mailbox else { return }
        let chat = item.id
        let latest = rows.first { $0.id == chat }?.latest ?? item.latest
        let cutoff = max(latest.date, lastSeen ?? .distantPast)
        hidden.hide(chat, employee: mailbox.employee, through: cutoff)
        unread.remove(chat)
        rows.removeAll { $0.id == chat }
        didHide.send(chat)
    }

    func toggleBanners() {
        guard !testing else { return }
        if banners { banners = false; return }
        Task {
            let granted = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
            guard mailbox != nil else { return }
            banners = granted == true
            if !banners { message = "Allow banners in System Settings" }
        }
    }

    private func notify() {
        guard banners, !NSApp.isActive, !testing else { return }
        let content = UNMutableNotificationContent()
        content.title = "Feishu"
        content.body = "New messages in lumen"
        let request = UNNotificationRequest(identifier: "lumen.feishu", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        anchor ?? ASPresentationAnchor()
    }

    func tick() {
        guard !testing, !busy else { return }
        if !started {
            started = true
            busy = true
            Task {
                do {
                    let saved = try await Task.detached { try CredentialStore.feishu.read() }.value
                    if let saved, let token = String(data: saved, encoding: .utf8) {
                        await connect(FeishuClient(refreshToken: token), exchange: nil)
                    } else {
                        busy = false
                    }
                } catch {
                    message = FeishuError.keychain.localizedDescription
                    busy = false
                }
            }
        } else if Date() >= nextRead {
            refresh()
        }
    }

    func signIn(_ window: NSWindow) {
        guard !busy, !testing else { return }
        let login = FeishuLogin()
        busy = true
        message = nil
        anchor = window
        web = ASWebAuthenticationSession(url: login.url, callbackURLScheme: FeishuLogin.scheme) {
            [weak self] url, error in
            Task { @MainActor in
                guard let self else { return }
                self.web = nil
                self.anchor = nil
                guard let url, let exchange = try? login.exchange(url) else {
                    if (error as? ASWebAuthenticationSessionError)?.code != .canceledLogin {
                        self.message = "Sign-in failed"
                    }
                    self.busy = false
                    return
                }
                await self.connect(FeishuClient(), exchange: exchange)
            }
        }
        web?.presentationContextProvider = self
        if web?.start() != true {
            web = nil
            anchor = nil
            busy = false
            message = "Cannot open sign-in"
        }
    }

    func connect(_ client: FeishuClient, exchange: [String: String]?) async {
        self.client = client
        do {
            let (employee, canSend) = try await client.connect(exchange: exchange)
            mailbox = FeishuMessages(client: client, employee: employee, canSend: canSend)
            busy = false
            refresh()
        } catch {
            message = (error as? FeishuError ?? .unavailable).localizedDescription
            busy = false
        }
    }

    private func clear() {
        polling?.cancel()
        polling = nil
        loading = false
        mailbox = nil
        message = nil
        rows = []
        unread = []
        initial = true
    }

    func disconnect() {
        guard !busy else { return }
        banners = false
        busy = true
        clear()
        let old = client
        client = nil
        Task {
            do { try await old?.revoke() } catch { message = "Revoke access in Feishu" }
            do { try await Task.detached { try CredentialStore.feishu.remove() }.value } catch {
                message = FeishuError.keychain.localizedDescription
            }
            busy = false
        }
    }

    func failed(_ error: Error) {
        let failure = error as? FeishuError ?? .unavailable
        if case .signIn = failure { clear() }
        if case .retry(let seconds) = failure { nextRead = Date().addingTimeInterval(Double(seconds)) }
        message = failure.localizedDescription
    }

    func refresh() {
        guard let mailbox, polling == nil, !busy else { return }
        nextRead = Date().addingTimeInterval(60)
        loading = true
        polling = Task {
            defer { if self.mailbox === mailbox { polling = nil; loading = false } }
            do {
                let latest = try await mailbox.inbox()
                guard self.mailbox === mailbox else { return }
                merge(latest, employee: mailbox.employee)
                message = nil
            } catch {
                if self.mailbox === mailbox { failed(error) }
            }
        }
    }

    func merge(_ latest: [FeishuConversation], employee: String) {
        var received = false
        var merged = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        for row in latest {
            let visibility = hidden.visibility(of: row, employee: employee)
            if visibility == .hidden { continue }
            let previous = merged[row.id]?.latest
            if let previous, previous.date > row.latest.date { continue }
            if visibility == .returned
                || (!initial && previous?.id != row.latest.id && row.latest.sender != employee)
            {
                unread.insert(row.id)
                received = true
            }
            merged[row.id] = row
        }
        initial = false
        rows = Array(merged.values.sorted { $0.latest.date > $1.latest.date }.prefix(20))
        unread.formIntersection(rows.map(\.id))
        if received { notify() }
    }

    func viewed(_ chat: String, latest: FeishuMessage?) {
        if unread.contains(chat) { unread.remove(chat) }
        if let latest, let i = rows.firstIndex(where: { $0.id == chat }), latest.date > rows[i].latest.date {
            rows[i].latest = latest
            rows.sort { $0.latest.date > $1.latest.date }
        }
    }
}

// Selection, scrollback and drafts belong to the window, while the account and
// rotating credentials are shared by every open window.
@MainActor
final class FeishuThread: ObservableObject {
    weak var console: Console?
    weak var editor: NSTextView?
    @Published private(set) var row: FeishuConversation?
    @Published private(set) var history: [FeishuMessage] = []
    @Published private(set) var names: [String: String] = [:]
    @Published private(set) var sending = false
    @Published private(set) var status: String?
    @Published var draft = ""
    private var drafts: [String: String] = [:]
    private struct Snapshot {
        let items: [FeishuMessage]
        let fetched = Date()
    }
    private var recent: [String: Snapshot] = [:]
    private static let refreshInterval: TimeInterval = 15
    private var attempts: [String: (text: String, id: UUID)] = [:]
    private var read: Task<Void, Never>?
    private var nextRead = Date.distantPast
    private var subscriptions = Set<AnyCancellable>()
    private let inbox = FeishuInbox.shared

    init(console: Console) {
        self.console = console
        inbox.$mailbox.dropFirst().sink { [weak self] _ in
            self?.close()
            self?.drafts.removeAll()
            self?.recent.removeAll()
            self?.names.removeAll()
            self?.attempts.removeAll()
            self?.sending = false
        }.store(in: &subscriptions)
        inbox.didHide.sink { [weak self] chat in
            self?.recent.removeValue(forKey: chat)
            if self?.row?.id == chat { self?.close() }
        }.store(in: &subscriptions)
    }

    func hide(_ item: FeishuConversation) {
        let seen = row?.id == item.id ? history.last?.date : nil
        inbox.hide(item, lastSeen: seen)
    }

    func open(_ item: FeishuConversation) {
        guard let console, !console.tabs.isEmpty, let mailbox = inbox.mailbox else { return }
        if row?.id == item.id { close(); return }
        console.picker?.dismiss(restore: false)
        console.closeFind()
        console.closePreview(focus: false)
        row = item
        draft = drafts[item.id] ?? ""
        let snapshot = recent[item.id]
        history = snapshot?.items ?? []
        let needsUpdate = history.last?.id != item.latest.id && item.latest.date >= (history.last?.date ?? .distantPast)
        if needsUpdate {
            // The inbox already has the full last message, even on first open.
            history.append(item.latest)
        } else if history.last?.id == item.latest.id {
            history[history.count - 1] = item.latest
        }
        nextRead = snapshot?.fetched.addingTimeInterval(Self.refreshInterval) ?? .distantPast
        let view = FeishuConversationView(thread: self, row: item, mailbox: mailbox)
        let pane = FeishuPane(rootView: view)
        pane.sizingOptions = []
        console.presentPreview(pane, fade: false)
        if needsUpdate || inbox.unread.contains(item.id) || Date() >= nextRead {
            load()
        }
    }

    func close() {
        if row != nil { console?.closePreview() }
    }

    func leaveConversation() {
        guard let row else { return }
        editor = nil
        drafts[row.id] = draft
        read?.cancel()
        read = nil
        self.row = nil
        history = []
        draft = ""
        status = nil
    }

    func tick() {
        inbox.tick()
        if row != nil && Date() >= nextRead && read == nil && !sending { load() }
    }

    private func load() {
        guard let mailbox = inbox.mailbox, let row else { return }
        read?.cancel()
        nextRead = Date().addingTimeInterval(Self.refreshInterval)
        read = Task { [weak self] in
            do {
                let (items, names) = try await mailbox.history(row.id)
                guard let self, !Task.isCancelled, self.inbox.mailbox === mailbox, self.row?.id == row.id else {
                    return
                }
                self.recent[row.id] = Snapshot(items: items)
                if self.recent.count > 8, let oldest = self.recent.min(by: { $0.value.fetched < $1.value.fetched }) {
                    self.recent.removeValue(forKey: oldest.key)
                }
                if self.names != names { self.names = names }
                if self.history != items { self.history = items }
                self.status = nil
                if self.console?.window?.isKeyWindow == true { self.inbox.viewed(row.id, latest: items.last) }
                if row.group {
                    let resolved = try await mailbox.senderNames(for: items)
                    guard !Task.isCancelled, self.inbox.mailbox === mailbox else { return }
                    if self.names != resolved { self.names = resolved }
                }
                self.read = nil
            } catch {
                guard let self, !Task.isCancelled, self.inbox.mailbox === mailbox else { return }
                self.read = nil
                let failure = error as? FeishuError ?? .unavailable
                self.status = failure.localizedDescription
                if case .retry(let seconds) = failure { self.nextRead = Date().addingTimeInterval(Double(seconds)) }
                if case .signIn = failure { self.inbox.failed(failure) }
            }
        }
    }

    func send() {
        guard !sending, let row, let mailbox = inbox.mailbox, mailbox.canSend, row.identified,
            draft.utf16.count <= 4000, !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return }
        let text = draft
        let previous = attempts[row.id]
        let id = previous.flatMap { $0.text == text ? $0.id : nil } ?? UUID()
        attempts[row.id] = (text, id)
        sending = true
        status = "Sending…"
        Task {
            do {
                _ = try await mailbox.send(text, to: row, requestID: id)
                guard inbox.mailbox === mailbox else { return }
                attempts.removeValue(forKey: row.id)
                recent.removeValue(forKey: row.id)
                drafts.removeValue(forKey: row.id)
                sending = false
                if self.row?.id == row.id {
                    draft = ""
                    status = nil
                    load()
                }
            } catch {
                guard inbox.mailbox === mailbox else { return }
                sending = false
                if self.row?.id == row.id { status = "Unconfirmed · check Feishu" }
                if case FeishuError.signIn = error { inbox.failed(error) }
            }
        }
    }
}
