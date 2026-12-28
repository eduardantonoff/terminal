import AuthenticationServices
import CryptoKit
import Foundation
import Network

typealias FeishuJSON = [String: Any]

enum FeishuError: LocalizedError {
    case signIn, unavailable, retry(Int), permission, keychain, invalid
    case network(URLError.Code)
    case server(Int)

    var errorDescription: String? {
        switch self {
        case .signIn: return "Sign in again"
        case .unavailable: return "Lark unavailable"
        case .retry: return "Waiting to retry"
        case .permission: return "Check Lark permissions"
        case .keychain: return "Check Keychain access"
        case .invalid: return "Unexpected Lark response"
        case .server(let status): return "Lark connector · HTTP \(status)"
        case .network(let code):
            switch code {
            case .notConnectedToInternet: return "No internet connection"
            case .cannotFindHost, .dnsLookupFailed: return "Lark DNS lookup failed"
            case .timedOut: return "Lark connection timed out"
            case .secureConnectionFailed, .serverCertificateHasBadDate, .serverCertificateUntrusted,
                .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid:
                return "Lark TLS connection failed"
            default: return "Lark network error \(code.rawValue)"
            }
        }
    }
}

struct FeishuLogin {
    static let origin = "https://trendbase-feishu-mcp.eduard-antonoff.workers.dev"
    static let resource = origin + "/mcp"
    static let client = "lumen-macos"
    static let scheme = "local.lumen.console"
    static let redirect = scheme + ":/feishu"

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    private let state = UUID().uuidString
    private let verifier = base64URL(SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) })

    var url: URL {
        var url = URLComponents(string: Self.origin + "/authorize")!
        let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        url.queryItems = [
            "client_id": Self.client, "response_type": "code", "redirect_uri": Self.redirect,
            "state": state, "code_challenge_method": "S256", "code_challenge": challenge,
            "scope": "feishu.read", "resource": Self.resource,
        ].map { URLQueryItem(name: $0.key, value: $0.value) }
        return url.url!
    }

    func exchange(_ callback: URL) throws -> [String: String] {
        guard var parts = URLComponents(url: callback, resolvingAgainstBaseURL: false) else { throw FeishuError.signIn }
        let fields = parts.queryItems ?? []
        parts.query = nil
        func value(_ name: String) -> String? {
            let matches = fields.filter { $0.name == name }
            return matches.count == 1 ? matches.first?.value : nil
        }
        guard parts.string == Self.redirect, value("state") == state, value("iss") == Self.origin + "/",
            !fields.contains(where: { $0.name == "error" }), let code = value("code"), !code.isEmpty
        else { throw FeishuError.signIn }
        return [
            "grant_type": "authorization_code", "code": code, "redirect_uri": Self.redirect, "code_verifier": verifier,
        ]
    }
}

// The connector is a stateless, JSON-only MCP server. Never follow a redirect
// with a bearer token, authorization code, refresh token or chat content.
private final class FeishuNetwork: NSObject, URLSessionTaskDelegate {
    static let session: URLSession = {
        // URLSession uses the process privacy context. Prefer configured encrypted
        // DNS and supply a fallback for networks returning incorrect Worker addresses.
        NWParameters.PrivacyContext.default.requireEncryptedNameResolution(
            true, fallbackResolver: .https(URL(string: "https://cloudflare-dns.com/dns-query")!, serverAddresses: []))
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 35
        return URLSession(configuration: config, delegate: FeishuNetwork(), delegateQueue: nil)
    }()

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) { completionHandler(nil) }
}

actor FeishuClient {
    private let network: URLSession
    private let save: (Data) throws -> Void
    private var refreshToken: String?
    private var bearer = ""
    private var expiry = Date.distantPast
    private var rotation: Task<Void, Error>?
    private var closed = false

    init(
        refreshToken: String? = nil, network: URLSession? = nil,
        save: @escaping (Data) throws -> Void = CredentialStore.feishu.save
    ) {
        self.refreshToken = refreshToken
        self.network = network ?? FeishuNetwork.session
        self.save = save
    }

    private func post(_ request: URLRequest) async throws -> FeishuJSON {
        let data: Data
        let raw: URLResponse
        do {
            (data, raw) = try await network.data(for: request)
        } catch let error as URLError {
            throw FeishuError.network(error.code)
        }
        guard let response = raw as? HTTPURLResponse else { throw FeishuError.invalid }
        switch response.statusCode {
        case 401: throw FeishuError.signIn
        case 400 where request.url?.path == "/token": throw FeishuError.signIn
        case 403: throw FeishuError.permission
        case 429:
            throw FeishuError.retry(max(5, Int(response.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 30))
        case 200...299: break
        default: throw FeishuError.server(response.statusCode)
        }
        if data.isEmpty { return [:] }
        guard let json = try JSONSerialization.jsonObject(with: data) as? FeishuJSON else { throw FeishuError.invalid }
        return json
    }

    private func form(_ path: String, _ fields: [String: String]) async throws -> FeishuJSON {
        var request = URLRequest(url: URL(string: FeishuLogin.origin + path)!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var body = URLComponents()
        body.queryItems = (fields.merging(["client_id": FeishuLogin.client]) { _, new in new })
            .map { URLQueryItem(name: $0.key, value: $0.value) }
        request.httpBody = body.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        return try await post(request)
    }

    private func rotate(_ fields: [String: String]) async throws {
        let token = try await form("/token", fields.merging(["resource": FeishuLogin.resource]) { _, new in new })
        guard let access = token["access_token"] as? String, !access.isEmpty,
            let refresh = token["refresh_token"] as? String, !refresh.isEmpty,
            let seconds = token["expires_in"] as? Int, seconds > 0
        else { throw FeishuError.invalid }
        guard !closed else {
            _ = try? await form("/revoke", ["token": refresh])
            throw CancellationError()
        }
        refreshToken = refresh
        do { try save(Data(refresh.utf8)) } catch { throw FeishuError.keychain }
        bearer = access
        expiry = Date().addingTimeInterval(TimeInterval(seconds - 60))
    }

    private func access() async throws -> String {
        guard !closed else { throw CancellationError() }
        if expiry > Date() { return bearer }
        if let rotation {
            try await rotation.value
        } else {
            guard let refreshToken else { throw FeishuError.signIn }
            let task = Task { try await rotate(["grant_type": "refresh_token", "refresh_token": refreshToken]) }
            rotation = task
            defer { rotation = nil }
            try await task.value
        }
        guard !closed else { throw CancellationError() }
        return bearer
    }

    func revoke() async throws {
        closed = true
        if let refreshToken { _ = try await form("/revoke", ["token": refreshToken]) }
    }

    private func rpc(_ method: String, _ params: FeishuJSON, notification: Bool = false) async throws -> FeishuJSON {
        let token = try await access()
        try Task.checkCancellation()
        let id = UUID().uuidString
        var payload: FeishuJSON = ["jsonrpc": "2.0", "method": method, "params": params]
        if !notification { payload["id"] = id }
        var request = URLRequest(url: URL(string: FeishuLogin.resource)!)
        request.httpMethod = "POST"
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("2025-06-18", forHTTPHeaderField: "MCP-Protocol-Version")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let response = try await post(request)
        guard !closed else { throw CancellationError() }
        if notification { return [:] }
        guard response["id"] as? String == id, let result = response["result"] as? FeishuJSON else {
            throw FeishuError.invalid
        }
        return result
    }

    func connect(exchange: [String: String]?) async throws -> String {
        if let exchange { try await rotate(exchange) }
        _ = try await rpc(
            "initialize",
            [
                "protocolVersion": "2025-06-18", "capabilities": [:] as FeishuJSON,
                "clientInfo": ["name": "lumen", "version": "1"],
            ])
        _ = try await rpc("notifications/initialized", [:], notification: true)
        let account = try await call("lumen_account", [:])
        guard let id = account["open_id"] as? String, id.hasPrefix("ou_") else { throw FeishuError.invalid }
        return id
    }

    // Search uses a POST on Feishu but never creates a message.
    private static let reads: Set<String> = [
        "lumen_account", "im_v1_messageResource_get", "search_v2_message_create",
        "contact_user_basicBatch", "im_v1_message_get", "im_v1_chat_get", "im_v1_message_list",
    ]

    private func content(_ name: String, _ args: FeishuJSON) async throws -> FeishuJSON {
        guard Self.reads.contains(name) else { throw FeishuError.permission }
        let result = try await rpc("tools/call", ["name": name, "arguments": args])
        guard let block = (result["content"] as? [FeishuJSON])?.first else { throw FeishuError.invalid }
        if result["isError"] as? Bool == true {
            if (block["text"] as? String)?.hasPrefix("Attachment exceeds") == true {
                throw FeishuImages.Failure.tooLarge
            }
            throw FeishuError.permission
        }
        return block
    }

    func image(message: String, key: String) async throws -> Data {
        let block = try await content(
            "im_v1_messageResource_get",
            [
                "path": ["message_id": message, "file_key": key], "params": ["type": "image"],
            ])
        guard block["type"] as? String == "image", let encoded = block["data"] as? String,
            encoded.utf8.count <= 2_796_204, let bytes = Data(base64Encoded: encoded), bytes.count <= 2_097_152
        else { throw FeishuError.invalid }
        return bytes
    }

    func call(_ name: String, _ args: FeishuJSON) async throws -> FeishuJSON {
        let block = try await content(name, args)
        guard let text = block["text"] as? String,
            let data = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? FeishuJSON
        else { throw FeishuError.invalid }
        return data
    }
}
