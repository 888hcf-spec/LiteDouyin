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
/// review for each scope. Client key/secret and tokens live in Keychain only.
/// No cookies, no scraping, no bypassing platform security — ever.
@MainActor
final class DouyinManager: NSObject, ObservableObject {
    @Published var profile: DouyinProfile?
    @Published var isLoggedIn = false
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

    private var authSession: ASWebAuthenticationSession?

    private enum Keys {
        static let clientKey = "douyin.clientKey"
        static let clientSecret = "douyin.clientSecret"
        static let redirectURI = "douyin.redirectURI"
        static let scopes = "douyin.scopes"
        static let accessToken = "douyin.accessToken"
        static let refreshToken = "douyin.refreshToken"
        static let openID = "douyin.openID"
        static let tokenExpiry = "douyin.tokenExpiry"
    }

    override init() {
        super.init()
        clientKey = KeychainStore.get(Keys.clientKey) ?? ""
        clientSecret = KeychainStore.get(Keys.clientSecret) ?? ""
        redirectURI = KeychainStore.get(Keys.redirectURI) ?? "litedouyin://oauth"
        scopes = KeychainStore.get(Keys.scopes) ?? "user_info,video.list,following.list,fans.list"
        isLoggedIn = KeychainStore.get(Keys.accessToken) != nil
        if let data = UserDefaults.standard.data(forKey: "douyin.profile.cache"),
           let cached = try? JSONDecoder().decode(DouyinProfile.self, from: data) {
            profile = cached
        }
        if let ts = UserDefaults.standard.object(forKey: "douyin.lastSync") as? Date {
            lastSync = ts
        }
    }

    var isConfigured: Bool { !clientKey.isEmpty && !clientSecret.isEmpty }
    var tokenExpired: Bool {
        guard let raw = KeychainStore.get(Keys.tokenExpiry),
              let ts = Double(raw) else { return isLoggedIn }
        return Date().timeIntervalSince1970 > ts
    }

    func saveConfig() {
        KeychainStore.set(clientKey, for: Keys.clientKey)
        KeychainStore.set(clientSecret, for: Keys.clientSecret)
        KeychainStore.set(redirectURI, for: Keys.redirectURI)
        KeychainStore.set(scopes, for: Keys.scopes)
    }

    func logout() {
        for key in [Keys.accessToken, Keys.refreshToken, Keys.openID, Keys.tokenExpiry] {
            KeychainStore.delete(key)
        }
        profile = nil
        isLoggedIn = false
        followingCount = nil
        fansCount = nil
        UserDefaults.standard.removeObject(forKey: "douyin.profile.cache")
    }

    // MARK: - OAuth flow

    func startAuthorization() {
        saveConfig()
        guard isConfigured else {
            lastError = "请先在「设置 → 抖音授权」填写开放平台的 client_key 与 client_secret。"
            return
        }
        var components = URLComponents(string: "https://open.douyin.com/platform/oauth/connect/")!
        components.queryItems = [
            URLQueryItem(name: "client_key", value: clientKey),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: scopes),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "state", value: UUID().uuidString)
        ]
        guard let url = components.url else { return }
        let scheme = URL(string: redirectURI)?.scheme ?? "litedouyin"
        let session = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) { [weak self] callbackURL, error in
            Task { @MainActor in
                guard let self else { return }
                if let error {
                    self.lastError = "授权未完成：\(error.localizedDescription)。若回调地址是 https，请在授权后把地址栏中的 code 粘贴到设置页手动换取。"
                    return
                }
                guard let callbackURL,
                      let code = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)?
                        .queryItems?.first(where: { $0.name == "code" })?.value else {
                    self.lastError = "授权回调中没有 code，请重试或手动粘贴 code。"
                    return
                }
                await self.exchangeCode(code)
            }
        }
        session.presentationContextProvider = self
        session.prefersEphemeralWebBrowserSession = false
        authSession = session
        session.start()
    }

    func exchangeCode(_ code: String) async {
        saveConfig()
        do {
            let json = try await Self.postForm(
                url: "https://open.douyin.com/oauth/access_token/",
                fields: ["client_key": clientKey, "client_secret": clientSecret,
                         "code": code, "grant_type": "authorization_code"])
            try storeTokens(from: json)
            isLoggedIn = true
            lastError = ""
            _ = await syncAll()
        } catch {
            lastError = "换取 token 失败：\(error.localizedDescription)"
        }
    }

    func refreshTokenIfNeeded() async {
        guard tokenExpired, let refresh = KeychainStore.get(Keys.refreshToken) else { return }
        do {
            let json = try await Self.postForm(
                url: "https://open.douyin.com/oauth/refresh_token/",
                fields: ["client_key": clientKey, "grant_type": "refresh_token",
                         "refresh_token": refresh])
            try storeTokens(from: json)
        } catch {
            lastError = "登录已过期且刷新失败，请重新授权。"
        }
    }

    private func storeTokens(from json: [String: Any]) throws {
        let data = (json["data"] as? [String: Any]) ?? json
        guard let token = data["access_token"] as? String, !token.isEmpty else {
            let msg = (data["description"] as? String) ?? (json["message"] as? String) ?? "接口未返回 access_token"
            throw NSError(domain: "Douyin", code: -1, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        KeychainStore.set(token, for: Keys.accessToken)
        if let refresh = data["refresh_token"] as? String {
            KeychainStore.set(refresh, for: Keys.refreshToken)
        }
        if let openID = data["open_id"] as? String {
            KeychainStore.set(openID, for: Keys.openID)
        }
        if let expires = (data["expires_in"] as? NSNumber)?.doubleValue {
            KeychainStore.set(String(Date().timeIntervalSince1970 + expires), for: Keys.tokenExpiry)
        }
        if let scope = data["scope"] as? String { authorizedScopes = scope }
    }

    // MARK: - Data sync

    /// Returns synced own videos (empty when not logged in / no permission).
    func syncAll() async -> [VideoItem] {
        guard isLoggedIn else { return [] }
        isSyncing = true
        defer { isSyncing = false }
        await refreshTokenIfNeeded()
        guard let token = KeychainStore.get(Keys.accessToken),
              let openID = KeychainStore.get(Keys.openID) else {
            lastError = "未找到登录凭证，请重新授权。"
            return []
        }
        var errors: [String] = []

        // Profile
        do {
            let json = try await Self.getJSON(
                url: "https://open.douyin.com/oauth/userinfo/",
                query: ["access_token": token, "open_id": openID])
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
                UserDefaults.standard.set(encoded, forKey: "douyin.profile.cache")
            }
        } catch {
            errors.append("资料：\(error.localizedDescription)")
        }

        // Own videos (paginated, max 5 pages)
        var videos: [VideoItem] = []
        var cursor = 0
        for _ in 0..<5 {
            do {
                let json = try await Self.getJSON(
                    url: "https://open.douyin.com/video/list/",
                    query: ["access_token": token, "open_id": openID,
                            "cursor": String(cursor), "count": "20"])
                let data = (json["data"] as? [String: Any]) ?? [:]
                let list = (data["list"] as? [[String: Any]]) ?? []
                for entry in list {
                    videos.append(parseVideo(entry))
                }
                let hasMore = (data["has_more"] as? NSNumber)?.boolValue ?? false
                cursor = (data["cursor"] as? NSNumber)?.intValue ?? 0
                if !hasMore || list.isEmpty { break }
            } catch {
                errors.append("作品：\(error.localizedDescription)")
                break
            }
        }

        // Following / fans counts (only when the capability is approved)
        followingCount = await fetchCount(path: "https://open.douyin.com/following/list/",
                                          token: token, openID: openID, errors: &errors, label: "关注")
        fansCount = await fetchCount(path: "https://open.douyin.com/fans/list/",
                                     token: token, openID: openID, errors: &errors, label: "粉丝")

        lastSync = Date()
        UserDefaults.standard.set(lastSync, forKey: "douyin.lastSync")
        lastError = errors.joined(separator: "；")
        return videos
    }

    private func fetchCount(path: String, token: String, openID: String,
                            errors: inout [String], label: String) async -> Int? {
        do {
            let json = try await Self.getJSON(url: path,
                query: ["access_token": token, "open_id": openID, "cursor": "0", "count": "1"])
            let data = (json["data"] as? [String: Any]) ?? [:]
            if let total = (data["total"] as? NSNumber)?.intValue { return total }
            if let list = data["list"] as? [Any] { return list.count }
            return nil
        } catch {
            errors.append("\(label)：\(error.localizedDescription)")
            return nil
        }
    }

    private func parseVideo(_ entry: [String: Any]) -> VideoItem {
        let stats = (entry["statistics"] as? [String: Any]) ?? [:]
        var item = VideoItem(
            id: "douyin-" + Self.string(entry, ["item_id", "id", "video_id"]),
            title: Self.string(entry, ["title"]),
            author: profile?.nickname ?? "我（抖音）",
            authorID: KeychainStore.get(Keys.openID) ?? "",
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

    // MARK: - HTTP helpers (flexible JSON, never crash on field drift)

    static func string(_ dict: [String: Any], _ keys: [String]) -> String {
        for key in keys {
            if let s = dict[key] as? String, !s.isEmpty { return s }
            if let n = dict[key] as? NSNumber { return n.stringValue }
        }
        return ""
    }

    static func postForm(url: String, fields: [String: String]) async throws -> [String: Any] {
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let body = fields.map { key, value in
            "\(key)=\(value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? value)"
        }.joined(separator: "&")
        request.httpBody = Data(body.utf8)
        return try await perform(request)
    }

    static func getJSON(url: String, query: [String: String]) async throws -> [String: Any] {
        var components = URLComponents(string: url)!
        components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        return try await perform(URLRequest(url: components.url!))
    }

    private static func perform(_ request: URLRequest) async throws -> [String: Any] {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw NSError(domain: "Douyin", code: -2, userInfo: [NSLocalizedDescriptionKey: "网络响应异常"])
        }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        // Douyin wraps errors in data.error_code / message even with HTTP 200.
        let inner = (json["data"] as? [String: Any]) ?? [:]
        let errorCode = (inner["error_code"] as? NSNumber)?.intValue ?? 0
        if http.statusCode != 200 || errorCode != 0 {
            let msg = (inner["description"] as? String)
                ?? (json["message"] as? String)
                ?? "HTTP \(http.statusCode)"
            throw NSError(domain: "Douyin", code: errorCode,
                          userInfo: [NSLocalizedDescriptionKey: msg])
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
