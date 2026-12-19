import Foundation
import AuthenticationServices
import UIKit

/// Douyin Open Platform integration (official OAuth only).
///
/// - Authorization page: https://open.douyin.com/platform/oauth/connect/
/// - Code -> token:      POST https://open.douyin.com/oauth/access_token/
/// - Refresh:            POST https://open.douyin.com/oauth/refresh_token/
/// - User info:          GET  https://open.douyin.com/oauth/userinfo/
/// - Own videos:         GET  https://open.douyin.com/video/list/
///
/// The developer must register an app on open.douyin.com and pass capability
/// review for each scope. Tokens live in Keychain only. No cookies, no
/// scraping, no bypassing platform security — ever.
///
/// Security notes (see docs/SECURITY.md): a client_secret embedded in an
/// iOS app can be extracted, so Keychain is not a vault for it. Production
/// should use the optional server-side token exchange (serverExchangeURL):
/// the app sends the code to your own server, which holds the secret and
/// talks to Douyin. Direct mode is for personal-developer self-use only.

// MARK: - Login state machine

enum DouyinLoginState: Equatable {
    case loggedOut
    case loggedIn
    /// Access token expired but a refresh token exists.
    case expiredRefreshable
    /// Refresh failed / authorization revoked: tokens cleared, re-auth needed.
    case invalidated(String)
    /// Network error while verifying: tokens kept, state unconfirmed.
    case unverifiedNetwork(String)

    var label: String {
        switch self {
        case .loggedOut: return "未登录"
        case .loggedIn: return "抖音已授权"
        case .expiredRefreshable: return "授权已过期，同步时自动刷新"
        case .invalidated: return "授权已失效，请重新授权"
        case .unverifiedNetwork: return "网络异常，登录状态待验证"
        }
    }
    var isUsable: Bool {
        switch self {
        case .loggedIn, .expiredRefreshable, .unverifiedNetwork: return true
        case .loggedOut, .invalidated: return false
        }
    }
}

struct DouyinAPIError: Error, LocalizedError {
    var code: Int
    var message: String
    var isNetwork: Bool = false
    var errorDescription: String? { message }
    /// Token-invalid family: access token expired/revoked (official codes
    /// 10008 / 2190008 and friends) or invalid_grant on refresh.
    var isTokenInvalid: Bool {
        [10008, 2190008, 28001003, 28001008].contains(code)
            || message.contains("invalid_grant")
            || message.contains("access_token")
    }
}

// MARK: - Transport (injectable for unit tests)

protocol DouyinTransport {
    func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

struct URLSessionTransport: DouyinTransport {
    func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw DouyinAPIError(code: -2, message: "网络响应异常", isNetwork: true)
            }
            return (data, http)
        } catch let error as DouyinAPIError {
            throw error
        } catch {
            throw DouyinAPIError(code: -3, message: "网络错误：\(error.localizedDescription)",
                                 isNetwork: true)
        }
    }
}

// MARK: - Pure OAuth / parsing helpers (unit-tested)

enum DouyinOAuth {
    /// Cryptographically random OAuth state (32 hex chars).
    static func makeState() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    /// Standard application/x-www-form-urlencoded encoding:
    /// unreserved [A-Za-z0-9-._~] pass through, space becomes '+',
    /// everything else is percent-encoded UTF-8.
    static func formEncodeComponent(_ value: String) -> String {
        var out = ""
        for byte in value.utf8 {
            switch byte {
            case 0x41...0x5A, 0x61...0x7A, 0x30...0x39, 0x2D, 0x2E, 0x5F, 0x7E:
                out.append(Character(UnicodeScalar(byte)))
            case 0x20:
                out.append("+")
            default:
                out += String(format: "%%%02X", byte)
            }
        }
        return out
    }

    static func formEncode(_ fields: [String: String]) -> String {
        fields.keys.sorted().map { key in
            "\(formEncodeComponent(key))=\(formEncodeComponent(fields[key] ?? ""))"
        }.joined(separator: "&")
    }

    /// Validate an OAuth callback URL against the saved state.
    /// Returns the authorization code, or throws with a user-facing reason.
    /// A code alone is never enough: state must match, error must be absent.
    static func validateCallback(_ url: URL, expectedState: String?) throws -> String {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? {
            items.first(where: { $0.name == name })?.value
        }
        if let error = value("error"), !error.isEmpty {
            let desc = value("error_description") ?? error
            if error.contains("access_denied") || error.contains("cancel") {
                throw DouyinAPIError(code: -10, message: "你已取消抖音授权，未登录。")
            }
            throw DouyinAPIError(code: -11, message: "抖音授权失败：\(desc)")
        }
        guard let expected = expectedState, !expected.isEmpty else {
            throw DouyinAPIError(code: -12,
                message: "授权状态校验失败：本地没有待验证的授权请求，请重新发起登录。")
        }
        guard value("state") == expected else {
            throw DouyinAPIError(code: -13,
                message: "授权状态校验失败（state 不匹配），已拒绝换取 Token，请重新授权。")
        }
        guard let code = value("code"), isPlausibleCode(code) else {
            throw DouyinAPIError(code: -14, message: "授权回调中没有有效的 code，请重试。")
        }
        return code
    }

    static func isPlausibleCode(_ code: String) -> Bool {
        code.count >= 8 && code.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
    }

    /// Pagination count clamp. Official list endpoints document small page
    /// sizes (video/list commonly max 20); clamp defensively to 1...20.
    static func clampCount(_ count: Int) -> Int { min(max(count, 1), 20) }

    /// Total from a list response, or nil when the API does not provide one.
    /// Never substitute a single page's list.count for the total.
    static func parseTotal(_ json: [String: Any]) -> Int? {
        let data = (json["data"] as? [String: Any]) ?? json
        for key in ["total", "total_count"] {
            if let n = data[key] as? NSNumber { return n.intValue }
        }
        return nil
    }

    /// Extract an API error from a response body, if present. Douyin wraps
    /// errors in data.error_code / description even with HTTP 200; an error
    /// body must never be treated as successful data.
    static func apiError(json: [String: Any], httpStatus: Int) -> DouyinAPIError? {
        let inner = (json["data"] as? [String: Any]) ?? [:]
        let code = (inner["error_code"] as? NSNumber)?.intValue
            ?? (json["error_code"] as? NSNumber)?.intValue ?? 0
        if httpStatus != 200 || code != 0 {
            let msg = (inner["description"] as? String)
                ?? (json["message"] as? String)
                ?? (json["description"] as? String)
                ?? "HTTP \(httpStatus)"
            return DouyinAPIError(code: code == 0 ? httpStatus : code, message: msg)
        }
        return nil
    }
}

// MARK: - Manager

@MainActor
final class DouyinManager: NSObject, ObservableObject {
    @Published var profile: DouyinProfile?
    @Published var loginState: DouyinLoginState = .loggedOut
    @Published var lastSync: Date?
    @Published var lastError: String = ""
    @Published var isSyncing = false
    @Published var followingCount: Int?
    @Published var fansCount: Int?
    @Published var authorizedScopes: String = ""

    // Config (persisted in Keychain)
    @Published var clientKey: String = ""
    @Published var clientSecret: String = ""
    @Published var redirectURI: String = "litedouyin://oauth"
    @Published var scopes: String = "user_info,video.list,following.list,fans.list"
    /// Optional server-side token exchange endpoint (recommended for
    /// production; see docs/SECURITY.md). Empty = direct exchange.
    @Published var serverExchangeURL: String = ""

    /// True only when tokens exist AND the state machine says usable.
    /// Never inferred from Keychain presence alone.
    var isLoggedIn: Bool { loginState.isUsable }
    var openID: String { secrets.get(Keys.openID) ?? "" }

    private let secrets: SecretStore
    private let transport: DouyinTransport
    private var authSession: ASWebAuthenticationSession?
    private var pendingState: String?

    private enum Keys {
        static let clientKey = "douyin.clientKey"
        static let clientSecret = "douyin.clientSecret"
        static let redirectURI = "douyin.redirectURI"
        static let scopes = "douyin.scopes"
        static let serverExchangeURL = "douyin.serverExchangeURL"
        static let accessToken = "douyin.accessToken"
        static let refreshToken = "douyin.refreshToken"
        static let openID = "douyin.openID"
        static let tokenExpiry = "douyin.tokenExpiry"
        static let refreshExpiry = "douyin.refreshExpiry"
        static let pendingState = "douyin.pendingState"
    }

    init(secrets: SecretStore = KeychainStore.shared,
         transport: DouyinTransport = URLSessionTransport()) {
        self.secrets = secrets
        self.transport = transport
        super.init()
        clientKey = secrets.get(Keys.clientKey) ?? ""
        clientSecret = secrets.get(Keys.clientSecret) ?? ""
        redirectURI = secrets.get(Keys.redirectURI) ?? "litedouyin://oauth"
        scopes = secrets.get(Keys.scopes) ?? "user_info,video.list,following.list,fans.list"
        serverExchangeURL = secrets.get(Keys.serverExchangeURL) ?? ""
        pendingState = secrets.get(Keys.pendingState)
        loginState = initialLoginState()
        if !openID.isEmpty,
           let data = UserDefaults.standard.data(forKey: profileCacheKey),
           let cached = try? JSONDecoder().decode(DouyinProfile.self, from: data) {
            profile = cached
        }
        if let ts = UserDefaults.standard.object(forKey: "douyin.lastSync") as? Date {
            lastSync = ts
        }
    }

    private var profileCacheKey: String { "douyin.profile.cache.\(openID)" }

    private func initialLoginState() -> DouyinLoginState {
        guard secrets.get(Keys.accessToken) != nil else { return .loggedOut }
        if tokenExpired {
            return secrets.get(Keys.refreshToken) != nil
                ? .expiredRefreshable
                : .invalidated("登录已过期且无刷新凭证")
        }
        return .loggedIn
    }

    var isConfigured: Bool {
        !clientKey.isEmpty && (!clientSecret.isEmpty || !serverExchangeURL.isEmpty)
    }

    var tokenExpired: Bool {
        guard let raw = secrets.get(Keys.tokenExpiry),
              let ts = Double(raw) else { return secrets.get(Keys.accessToken) != nil }
        return Date().timeIntervalSince1970 > ts
    }

    @discardableResult
    func saveConfig() -> Bool {
        let ok = secrets.set(clientKey, for: Keys.clientKey)
            && secrets.set(clientSecret, for: Keys.clientSecret)
            && secrets.set(redirectURI, for: Keys.redirectURI)
            && secrets.set(scopes, for: Keys.scopes)
            && secrets.set(serverExchangeURL, for: Keys.serverExchangeURL)
        if !ok { lastError = "保存授权配置失败：Keychain 写入被拒绝。" }
        return ok
    }

    /// Log out. With clearAccountData, also drops the cached profile for
    /// this open_id (the caller clears the AppStore namespace data).
    func logout(clearAccountData: Bool = false) {
        let cacheKey = profileCacheKey
        for key in [Keys.accessToken, Keys.refreshToken, Keys.openID,
                    Keys.tokenExpiry, Keys.refreshExpiry, Keys.pendingState] {
            secrets.delete(key)
        }
        pendingState = nil
        profile = nil
        loginState = .loggedOut
        followingCount = nil
        fansCount = nil
        authorizedScopes = ""
        UserDefaults.standard.removeObject(forKey: cacheKey)
        if clearAccountData {
            UserDefaults.standard.removeObject(forKey: "douyin.lastSync")
            lastSync = nil
        }
    }

    private func invalidate(reason: String) {
        let cacheKey = profileCacheKey
        for key in [Keys.accessToken, Keys.refreshToken, Keys.tokenExpiry, Keys.refreshExpiry] {
            secrets.delete(key)
        }
        loginState = .invalidated(reason)
        lastError = reason
        UserDefaults.standard.removeObject(forKey: cacheKey)
    }

    // MARK: - OAuth flow

    func startAuthorization() {
        saveConfig()
        guard isConfigured else {
            lastError = "请先在「设置 → 抖音授权」填写开放平台 client_key，以及 client_secret 或服务端交换地址。"
            return
        }
        let state = DouyinOAuth.makeState()
        pendingState = state
        secrets.set(state, for: Keys.pendingState)
        var components = URLComponents(string: "https://open.douyin.com/platform/oauth/connect/")!
        components.queryItems = [
            URLQueryItem(name: "client_key", value: clientKey),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: scopes),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "state", value: state)
        ]
        guard let url = components.url else { return }
        let scheme = URL(string: redirectURI)?.scheme ?? "litedouyin"
        let session = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) { [weak self] callbackURL, error in
            Task { @MainActor in
                guard let self else { return }
                if let error {
                    let nsError = error as NSError
                    if nsError.domain == ASWebAuthenticationSessionErrorDomain,
                       nsError.code == ASWebAuthenticationSessionError.canceledLogin.rawValue {
                        self.lastError = "你已取消抖音授权，未登录。"
                    } else {
                        self.lastError = "授权未完成：\(error.localizedDescription)。若回调地址是 https，请把回调中的 code 与 state 一起粘贴到设置页手动换取。"
                    }
                    return
                }
                guard let callbackURL else {
                    self.lastError = "授权回调为空，请重试。"
                    return
                }
                do {
                    let code = try DouyinOAuth.validateCallback(
                        callbackURL, expectedState: self.pendingState)
                    self.clearPendingState()
                    await self.exchangeCode(code)
                } catch {
                    self.clearPendingState()
                    self.lastError = error.localizedDescription
                }
            }
        }
        session.presentationContextProvider = self
        session.prefersEphemeralWebBrowserSession = false
        authSession = session
        session.start()
    }

    private func clearPendingState() {
        pendingState = nil
        secrets.delete(Keys.pendingState)
    }

    /// Manual code entry (https callback). When a pending authorization
    /// exists, the pasted state must match it; without one, the code format
    /// is checked and the UI warns this path cannot verify state.
    func exchangeManualCode(_ code: String, state: String) async {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard DouyinOAuth.isPlausibleCode(trimmed) else {
            lastError = "code 格式不正确，请粘贴回调地址中完整的 code 参数。"
            return
        }
        if let pending = pendingState {
            guard state.trimmingCharacters(in: .whitespaces) == pending else {
                lastError = "state 与本次授权请求不匹配，已拒绝换取 Token。请粘贴回调中的 state，或重新发起授权。"
                return
            }
            clearPendingState()
        }
        await exchangeCode(trimmed)
    }

    func exchangeCode(_ code: String) async {
        saveConfig()
        do {
            let json: [String: Any]
            if !serverExchangeURL.isEmpty {
                json = try await serverExchange(code: code)
            } else {
                json = try await postForm(
                    url: "https://open.douyin.com/oauth/access_token/",
                    fields: ["client_key": clientKey, "client_secret": clientSecret,
                             "code": code, "grant_type": "authorization_code"])
            }
            try storeTokens(from: json)
            loginState = .loggedIn
            lastError = ""
            _ = await syncAll()
        } catch {
            lastError = "换取 token 失败：\(error.localizedDescription)"
        }
    }

    /// Server-side exchange: app sends only the code; the server holds the
    /// client_secret. Expected response mirrors Douyin's token JSON.
    private func serverExchange(code: String) async throws -> [String: Any] {
        guard let url = URL(string: serverExchangeURL) else {
            throw DouyinAPIError(code: -20, message: "服务端交换地址无效")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "code": code, "redirect_uri": redirectURI, "client_key": clientKey
        ])
        return try await perform(request)
    }

    /// Refresh when expired. Returns true when a usable token exists after.
    /// Network errors keep tokens and mark state unverified; invalid_grant
    /// style failures clear tokens and mark the login invalidated.
    @discardableResult
    func refreshTokenIfNeeded() async -> Bool {
        guard secrets.get(Keys.accessToken) != nil else {
            loginState = .loggedOut
            return false
        }
        guard tokenExpired else {
            if loginState == .expiredRefreshable { loginState = .loggedIn }
            return true
        }
        guard let refresh = secrets.get(Keys.refreshToken) else {
            invalidate(reason: "登录已过期且无刷新凭证，请重新授权。")
            return false
        }
        do {
            let json: [String: Any]
            if !serverExchangeURL.isEmpty {
                json = try await serverRefresh(refreshToken: refresh)
            } else {
                json = try await postForm(
                    url: "https://open.douyin.com/oauth/refresh_token/",
                    fields: ["client_key": clientKey, "grant_type": "refresh_token",
                             "refresh_token": refresh])
            }
            try storeTokens(from: json)
            loginState = .loggedIn
            return true
        } catch let error as DouyinAPIError where error.isNetwork {
            loginState = .unverifiedNetwork(error.message)
            lastError = "网络异常，登录状态待验证，凭证已保留。"
            return false
        } catch {
            invalidate(reason: "登录已过期且刷新失败（\(error.localizedDescription)），请重新授权。")
            return false
        }
    }

    private func serverRefresh(refreshToken: String) async throws -> [String: Any] {
        guard let url = URL(string: serverExchangeURL) else {
            throw DouyinAPIError(code: -20, message: "服务端交换地址无效")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "refresh_token": refreshToken, "grant_type": "refresh_token",
            "client_key": clientKey
        ])
        return try await perform(request)
    }

    private func storeTokens(from json: [String: Any]) throws {
        let data = (json["data"] as? [String: Any]) ?? json
        guard let token = data["access_token"] as? String, !token.isEmpty else {
            let msg = (data["description"] as? String) ?? (json["message"] as? String) ?? "接口未返回 access_token"
            throw DouyinAPIError(code: -1, message: msg)
        }
        guard secrets.set(token, for: Keys.accessToken) else {
            throw DouyinAPIError(code: -21, message: "Token 保存失败：Keychain 写入被拒绝。")
        }
        // Refresh-token rotation: replace when the response carries a new one.
        if let refresh = data["refresh_token"] as? String, !refresh.isEmpty {
            secrets.set(refresh, for: Keys.refreshToken)
        }
        if let openID = data["open_id"] as? String, !openID.isEmpty {
            secrets.set(openID, for: Keys.openID)
        }
        if let expires = (data["expires_in"] as? NSNumber)?.doubleValue {
            secrets.set(String(Date().timeIntervalSince1970 + expires), for: Keys.tokenExpiry)
        }
        if let refreshExpires = (data["refresh_expires_in"] as? NSNumber)?.doubleValue {
            secrets.set(String(Date().timeIntervalSince1970 + refreshExpires),
                        for: Keys.refreshExpiry)
        }
        if let scope = data["scope"] as? String { authorizedScopes = scope }
    }

    // MARK: - Data sync

    /// Returns synced own videos (empty when not logged in / no permission).
    func syncAll() async -> [VideoItem] {
        guard isLoggedIn else { return [] }
        isSyncing = true
        defer { isSyncing = false }
        guard await refreshTokenIfNeeded(),
              let token = secrets.get(Keys.accessToken),
              !openID.isEmpty else {
            if lastError.isEmpty { lastError = "未找到登录凭证，请重新授权。" }
            return []
        }
        var errors: [String] = []

        // Profile. Official userinfo takes open_id (+ access_token) as query
        // and also accepts the access-token header; send both.
        do {
            let json = try await getJSON(
                url: "https://open.douyin.com/oauth/userinfo/",
                query: ["access_token": token, "open_id": openID],
                accessToken: token)
            let data = (json["data"] as? [String: Any]) ?? [:]
            var p = DouyinProfile()
            p.openID = openID
            p.nickname = Self.string(data, ["nickname", "nick_name"])
            p.avatarURL = Self.string(data, ["avatar", "avatar_url", "avatar_larger"])
            p.signature = Self.string(data, ["signature", "description"])
            p.city = Self.string(data, ["city"])
            p.province = Self.string(data, ["province"])
            p.country = Self.string(data, ["country"])
            p.gender = (data["gender"] as? NSNumber)?.intValue ?? 0
            p.eAccountRole = Self.string(data, ["e_account_role"])
            profile = p
            if let encoded = try? JSONEncoder().encode(p) {
                UserDefaults.standard.set(encoded, forKey: profileCacheKey)
            }
        } catch {
            errors.append("资料：\(error.localizedDescription)")
            handleAPIError(error)
        }

        // Own videos (paginated; count clamped to the documented page cap).
        var videos: [VideoItem] = []
        var cursor = 0
        var seenCursors: Set<Int> = []
        for _ in 0..<5 {
            do {
                let json = try await getJSON(
                    url: "https://open.douyin.com/video/list/",
                    query: ["open_id": openID, "cursor": String(cursor),
                            "count": String(DouyinOAuth.clampCount(20))],
                    accessToken: token)
                let data = (json["data"] as? [String: Any]) ?? [:]
                let list = (data["list"] as? [[String: Any]]) ?? []
                for entry in list {
                    videos.append(parseVideo(entry))
                }
                let hasMore = (data["has_more"] as? NSNumber)?.boolValue ?? false
                let nextCursor = (data["cursor"] as? NSNumber)?.intValue ?? 0
                if !hasMore || list.isEmpty || seenCursors.contains(nextCursor) { break }
                seenCursors.insert(nextCursor)
                cursor = nextCursor
            } catch {
                errors.append("作品：\(error.localizedDescription)")
                handleAPIError(error)
                break
            }
        }

        // Following / fans totals: only a real total field counts; a page
        // of results is never presented as the total.
        followingCount = await fetchCount(path: "https://open.douyin.com/following/list/",
                                          token: token, errors: &errors, label: "关注")
        fansCount = await fetchCount(path: "https://open.douyin.com/fans/list/",
                                     token: token, errors: &errors, label: "粉丝")

        lastSync = Date()
        UserDefaults.standard.set(lastSync, forKey: "douyin.lastSync")
        lastError = errors.joined(separator: "；")
        return videos
    }

    private func handleAPIError(_ error: Error) {
        guard let apiError = error as? DouyinAPIError else { return }
        if apiError.isNetwork {
            loginState = .unverifiedNetwork(apiError.message)
        } else if apiError.isTokenInvalid {
            invalidate(reason: "抖音授权已失效（\(apiError.message)），请重新授权。")
        }
    }

    private func fetchCount(path: String, token: String,
                            errors: inout [String], label: String) async -> Int? {
        do {
            let json = try await getJSON(
                url: path,
                query: ["open_id": openID, "cursor": "0",
                        "count": String(DouyinOAuth.clampCount(1))],
                accessToken: token)
            return DouyinOAuth.parseTotal(json)
        } catch {
            errors.append("\(label)：\(error.localizedDescription)")
            handleAPIError(error)
            return nil
        }
    }

    private func parseVideo(_ entry: [String: Any]) -> VideoItem {
        let stats = (entry["statistics"] as? [String: Any]) ?? [:]
        var item = VideoItem(
            id: "douyin-" + Self.string(entry, ["item_id", "id", "video_id"]),
            title: Self.string(entry, ["title"]),
            author: profile?.nickname ?? "我（抖音）",
            authorID: openID,
            avatarURL: profile?.avatarURL ?? "",
            caption: Self.string(entry, ["title", "desc"]),
            source: .douyin)
        item.coverURL = Self.string(entry, ["cover", "cover_url", "poster"])
        item.originalURL = Self.string(entry, ["share_url", "url"])
        // Only use a playable URL if the official response actually contains one.
        item.playURL = Self.string(entry, ["play_url", "download_url", "video_url"])
        if let ts = (entry["create_time"] as? NSNumber)?.doubleValue, ts > 0 {
            item.createdAt = Date(timeIntervalSince1970: ts)
        }
        item.playCount = (stats["play_count"] as? NSNumber)?.intValue ?? 0
        item.likeCount = (stats["digg_count"] as? NSNumber)?.intValue ?? 0
        item.commentCount = (stats["comment_count"] as? NSNumber)?.intValue ?? 0
        item.shareCount = (stats["share_count"] as? NSNumber)?.intValue ?? 0
        if item.title.isEmpty { item.title = "抖音作品" }
        return item
    }

    // MARK: - HTTP helpers

    static func string(_ dict: [String: Any], _ keys: [String]) -> String {
        for key in keys {
            if let s = dict[key] as? String, !s.isEmpty { return s }
            if let n = dict[key] as? NSNumber { return n.stringValue }
        }
        return ""
    }

    func postForm(url: String, fields: [String: String]) async throws -> [String: Any] {
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(DouyinOAuth.formEncode(fields).utf8)
        return try await perform(request)
    }

    func getJSON(url: String, query: [String: String],
                 accessToken: String? = nil) async throws -> [String: Any] {
        var components = URLComponents(string: url)!
        components.queryItems = query.keys.sorted().map {
            URLQueryItem(name: $0, value: query[$0])
        }
        var request = URLRequest(url: components.url!)
        if let accessToken {
            request.setValue(accessToken, forHTTPHeaderField: "access-token")
        }
        return try await perform(request)
    }

    private func perform(_ request: URLRequest) async throws -> [String: Any] {
        let (data, http) = try await transport.perform(request)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        if let error = DouyinOAuth.apiError(json: json, httpStatus: http.statusCode) {
            throw error
        }
        return json
    }
}

extension DouyinManager: ASWebAuthenticationPresentationContextProviding {
    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        for scene in scenes {
            if let window = scene.windows.first(where: { $0.isKeyWindow }) { return window }
            if let window = scene.windows.first { return window }
        }
        return ASPresentationAnchor()
    }
}
