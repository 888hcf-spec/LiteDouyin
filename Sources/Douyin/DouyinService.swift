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
/// password/SMS proxy login, no scraping, no simulated client, no bypassing
/// platform security — ever. There is no official recommendation-feed API;
/// the feed only shows authorized works / local / direct-link / sample
/// sources, each labelled.
///
/// Security notes (see docs/SECURITY.md): a client_secret embedded in an
/// iOS app can be extracted, so Keychain is not a vault for it. Production
/// should use the optional server-side token exchange (serverExchangeURL):
/// the app sends the code to your own server, which holds the secret and
/// talks to Douyin. Direct mode is for personal-developer self-use only.
///
/// Multi-account (v1.4.0): every authorized account's tokens live in their
/// own Keychain namespace (`douyin.account.<open_id>.*`), with an account
/// index + current-account pointer. The pre-v1.4.0 single slot
/// (`douyin.accessToken` etc.) is migrated on first launch. lastSync and
/// following/fans counts are stored per open_id, so accounts never see each
/// other's numbers. Local library data is isolated separately by AppStore
/// namespace (the open_id).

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
    var needsReauthorization: Bool {
        if case .invalidated = self { return true }
        return false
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

// MARK: - Structured sync result

/// Outcome of one syncAll(), section by section. Callers must apply works
/// only when `videosSucceeded` is true — a failed works fetch keeps the
/// previously synced library instead of clearing it. `syncedAt` is set
/// only when the core sections (profile + works) both succeeded, and
/// DouyinManager.lastSync follows the same rule.
struct DouyinSyncResult: Identifiable {
    var id: UUID = UUID()
    /// Account this result belongs to (snapshot taken at sync start).
    var accountID: String = ""
    var profileSucceeded = false
    var profileError: String? = nil
    var videos: [VideoItem] = []
    var videosSucceeded = false
    var videosError: String? = nil
    var followingSucceeded = false
    var followingError: String? = nil
    /// Total only when the API returned one; nil = unknown, never a page count.
    var followingCount: Int? = nil
    var fansSucceeded = false
    var fansError: String? = nil
    var fansCount: Int? = nil
    /// Set only on core success (profile + works).
    var syncedAt: Date? = nil

    var coreSucceeded: Bool { profileSucceeded && videosSucceeded }
    var anySucceeded: Bool {
        profileSucceeded || videosSucceeded || followingSucceeded || fansSucceeded
    }
    var allSucceeded: Bool {
        coreSucceeded && followingSucceeded && fansSucceeded
    }
    var errors: [String] {
        [profileError, videosError, followingError, fansError].compactMap { $0 }
    }
    /// One-line truthful summary for UI / Agent.
    var summaryText: String {
        if accountID.isEmpty && !anySucceeded {
            return "暂无数据：未登录或无可用授权，未同步到任何内容。"
        }
        var parts: [String] = []
        parts.append(profileSucceeded ? "资料已同步" : "资料同步失败")
        parts.append(videosSucceeded ? "作品 \(videos.count) 条已同步"
                                     : "作品同步失败（已保留旧作品）")
        parts.append(followingSucceeded
            ? "关注 \(followingCount.map(String.init) ?? "未知（接口未返回总数）")"
            : "关注同步失败")
        parts.append(fansSucceeded
            ? "粉丝 \(fansCount.map(String.init) ?? "未知（接口未返回总数）")"
            : "粉丝同步失败")
        var text = parts.joined(separator: "；") + "。"
        if let syncedAt {
            text += "最后同步：\(Format.date(syncedAt))（官方授权数据，非实时）。"
        } else {
            text += "本次未完整同步，最后同步时间未更新。"
        }
        if !errors.isEmpty {
            text += "错误：" + errors.joined(separator: "；")
        }
        return text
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
    /// Scopes the platform actually granted for the current account
    /// (persisted per account; empty = unknown / not returned).
    @Published var authorizedScopes: String = ""
    @Published var tokenExpiryDate: Date?
    @Published var refreshExpiryDate: Date?
    /// All known accounts (index order), for switchers. No tokens inside.
    @Published var accounts: [DouyinAccountSummary] = []
    /// Current account open_id; empty when logged out / invalidated.
    @Published private(set) var currentAccountID: String = ""
    /// Latest sync result awaiting application into AppStore. RootView
    /// observes this after login / open_id change and applies it into the
    /// matching namespace, then consumes it. Manual-sync callers may apply
    /// and consume it themselves; application is idempotent.
    @Published var pendingSyncResult: DouyinSyncResult?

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
    var needsReauthorization: Bool { loginState.needsReauthorization }
    /// Current open_id, or "" when no account is active. Cleared on
    /// logout/invalidation so stale identity is never displayed.
    var openID: String { currentAccountID }
    var maskedAuthorizationIDLabel: String {
        DouyinProfile.maskedAuthorizationIDLabel(currentAccountID)
    }

    private let secrets: SecretStore
    private let transport: DouyinTransport
    private var authSession: ASWebAuthenticationSession?
    private var pendingState: String?
    /// Account index (open_ids) mirrored from Keychain.
    private var accountIDs: [String] = []

    private enum Keys {
        static let clientKey = "douyin.clientKey"
        static let clientSecret = "douyin.clientSecret"
        static let redirectURI = "douyin.redirectURI"
        static let scopes = "douyin.scopes"
        static let serverExchangeURL = "douyin.serverExchangeURL"
        static let pendingState = "douyin.pendingState"
        // Multi-account index / pointer.
        static let accountIndex = "douyin.accounts.index"
        static let currentAccount = "douyin.accounts.current"
        // Pre-v1.4.0 single slot (migration source; also the storage for a
        // legacy token whose open_id was never recorded).
        static let legacyAccessToken = "douyin.accessToken"
        static let legacyRefreshToken = "douyin.refreshToken"
        static let legacyOpenID = "douyin.openID"
        static let legacyTokenExpiry = "douyin.tokenExpiry"
        static let legacyRefreshExpiry = "douyin.refreshExpiry"

        static func accessToken(_ accountID: String) -> String {
            accountID.isEmpty ? legacyAccessToken
                              : "douyin.account.\(accountID).accessToken"
        }
        static func refreshToken(_ accountID: String) -> String {
            accountID.isEmpty ? legacyRefreshToken
                              : "douyin.account.\(accountID).refreshToken"
        }
        static func tokenExpiry(_ accountID: String) -> String {
            accountID.isEmpty ? legacyTokenExpiry
                              : "douyin.account.\(accountID).tokenExpiry"
        }
        static func refreshExpiry(_ accountID: String) -> String {
            accountID.isEmpty ? legacyRefreshExpiry
                              : "douyin.account.\(accountID).refreshExpiry"
        }
        static func authorizedScopes(_ accountID: String) -> String {
            "douyin.account.\(accountID).authorizedScopes"
        }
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
        migrateLegacyAccountIfNeeded()
        accountIDs = loadAccountIndex()
        currentAccountID = secrets.get(Keys.currentAccount) ?? ""
        if !currentAccountID.isEmpty && !accountIDs.contains(currentAccountID) {
            // Pointer to an account no longer in the index: do not trust it.
            currentAccountID = ""
            secrets.delete(Keys.currentAccount)
        }
        loginState = initialLoginState()
        if loginState.isUsable && !currentAccountID.isEmpty {
            loadAccountDisplayState(accountID: currentAccountID)
        } else if !loginState.isUsable {
            // Invalidated/logged-out at launch: no stale profile, counts,
            // scopes or expiry may be displayed for the old account.
            clearDisplayState()
            if loginState.needsReauthorization {
                // Keep the index entry (for re-authorize / clear), drop the
                // active pointer so openID reads empty until re-login.
                currentAccountID = ""
                secrets.delete(Keys.currentAccount)
            }
        }
        refreshAccountSummaries()
    }

    // MARK: Account storage helpers

    private func loadAccountIndex() -> [String] {
        guard let raw = secrets.get(Keys.accountIndex),
              let data = raw.data(using: .utf8),
              let ids = try? JSONDecoder().decode([String].self, from: data)
        else { return [] }
        return ids.filter { !$0.isEmpty }
    }

    @discardableResult
    private func persistAccountIndex() -> Bool {
        guard let data = try? JSONEncoder().encode(accountIDs),
              let raw = String(data: data, encoding: .utf8) else { return false }
        return secrets.set(raw, for: Keys.accountIndex)
    }

    /// Move the pre-v1.4.0 single slot into the per-account namespace.
    /// Runs only when no index exists yet and a legacy open_id is known;
    /// a legacy token without open_id stays in the legacy slot (accountID
    /// "") until a refresh/exchange reveals the open_id.
    private func migrateLegacyAccountIfNeeded() {
        guard secrets.get(Keys.accountIndex) == nil,
              let legacyID = secrets.get(Keys.legacyOpenID), !legacyID.isEmpty,
              secrets.get(Keys.legacyAccessToken) != nil else { return }
        let pairs: [(String, String)] = [
            (Keys.legacyAccessToken, Keys.accessToken(legacyID)),
            (Keys.legacyRefreshToken, Keys.refreshToken(legacyID)),
            (Keys.legacyTokenExpiry, Keys.tokenExpiry(legacyID)),
            (Keys.legacyRefreshExpiry, Keys.refreshExpiry(legacyID))
        ]
        for (from, to) in pairs {
            if let value = secrets.get(from) {
                guard secrets.set(value, for: to) else { return }
            }
        }
        accountIDs = [legacyID]
        guard persistAccountIndex(),
              secrets.set(legacyID, for: Keys.currentAccount) else {
            accountIDs = []
            return
        }
        // Migration complete: remove the single slot.
        for key in [Keys.legacyAccessToken, Keys.legacyRefreshToken,
                    Keys.legacyOpenID, Keys.legacyTokenExpiry,
                    Keys.legacyRefreshExpiry] {
            secrets.delete(key)
        }
        // Per-account lastSync inherits the old global value once.
        if let ts = UserDefaults.standard.object(forKey: "douyin.lastSync") as? Date,
           UserDefaults.standard.object(forKey: lastSyncKey(legacyID)) == nil {
            UserDefaults.standard.set(ts, forKey: lastSyncKey(legacyID))
        }
    }

    private func profileCacheKey(_ accountID: String) -> String {
        "douyin.profile.cache.\(accountID)"
    }
    private func lastSyncKey(_ accountID: String) -> String {
        "douyin.lastSync.\(accountID)"
    }
    private func countKey(_ accountID: String, _ kind: String) -> String {
        "douyin.counts.\(accountID).\(kind)"
    }

    private func cachedProfile(_ accountID: String) -> DouyinProfile? {
        guard !accountID.isEmpty,
              let data = UserDefaults.standard.data(forKey: profileCacheKey(accountID)),
              let cached = try? JSONDecoder().decode(DouyinProfile.self, from: data)
        else { return nil }
        return cached
    }

    /// Load profile/counts/scopes/expiry/lastSync for an active account.
    private func loadAccountDisplayState(accountID: String) {
        profile = cachedProfile(accountID)
        followingCount = UserDefaults.standard.object(
            forKey: countKey(accountID, "following")) as? Int
        fansCount = UserDefaults.standard.object(
            forKey: countKey(accountID, "fans")) as? Int
        authorizedScopes = secrets.get(Keys.authorizedScopes(accountID)) ?? ""
        tokenExpiryDate = expiryDate(Keys.tokenExpiry(accountID))
        refreshExpiryDate = expiryDate(Keys.refreshExpiry(accountID))
        lastSync = UserDefaults.standard.object(forKey: lastSyncKey(accountID)) as? Date
    }

    /// Clear every in-memory trace of the previous account's display data.
    private func clearDisplayState() {
        profile = nil
        followingCount = nil
        fansCount = nil
        authorizedScopes = ""
        tokenExpiryDate = nil
        refreshExpiryDate = nil
        lastSync = nil
    }

    private func expiryDate(_ key: String) -> Date? {
        guard let raw = secrets.get(key), let ts = Double(raw) else { return nil }
        return Date(timeIntervalSince1970: ts)
    }

    func refreshAccountSummaries() {
        accounts = accountIDs.map { id in
            let cached = cachedProfile(id)
            return DouyinAccountSummary(
                openID: id,
                nickname: cached?.nickname ?? "",
                avatarURL: cached?.avatarURL ?? "",
                isCurrent: id == currentAccountID && loginState.isUsable,
                isAuthorized: secrets.get(Keys.accessToken(id)) != nil,
                lastSync: UserDefaults.standard.object(
                    forKey: lastSyncKey(id)) as? Date)
        }
    }

    private func initialLoginState() -> DouyinLoginState {
        let accountID = currentAccountID
        guard secrets.get(Keys.accessToken(accountID)) != nil else {
            return .loggedOut
        }
        if tokenExpired(accountID: accountID) {
            return secrets.get(Keys.refreshToken(accountID)) != nil
                ? .expiredRefreshable
                : .invalidated("登录已过期且无刷新凭证，请重新授权。")
        }
        return .loggedIn
    }

    var isConfigured: Bool {
        !clientKey.isEmpty && (!clientSecret.isEmpty || !serverExchangeURL.isEmpty)
    }

    func tokenExpired(accountID: String) -> Bool {
        guard let expiry = expiryDate(Keys.tokenExpiry(accountID)) else {
            return secrets.get(Keys.accessToken(accountID)) != nil
        }
        return Date() > expiry
    }
    var tokenExpired: Bool { tokenExpired(accountID: currentAccountID) }

    @discardableResult
    func saveConfig() -> Bool {
        // Check every write; a partial config must not look saved.
        var ok = true
        ok = secrets.set(clientKey, for: Keys.clientKey) && ok
        ok = secrets.set(clientSecret, for: Keys.clientSecret) && ok
        ok = secrets.set(redirectURI, for: Keys.redirectURI) && ok
        ok = secrets.set(scopes, for: Keys.scopes) && ok
        ok = secrets.set(serverExchangeURL, for: Keys.serverExchangeURL) && ok
        if !ok { lastError = "保存授权配置失败：Keychain 写入被拒绝。" }
        return ok
    }

    // MARK: Logout / invalidation / switching

    /// Log out the current account. Tokens are removed and all display
    /// state cleared. With clearAccountData=false the account entry and its
    /// local library namespace are kept (re-authorize later, data intact);
    /// with true the entry, profile cache, counts and lastSync are removed
    /// too (the caller clears the AppStore namespace). Other accounts stay
    /// available for switching either way. This is a local logout only —
    /// it does not claim server-side revocation.
    func logout(clearAccountData: Bool = false) {
        let accountID = currentAccountID
        clearTokens(accountID: accountID)
        clearPendingState()
        currentAccountID = ""
        secrets.delete(Keys.currentAccount)
        profile = nil
        loginState = .loggedOut
        clearDisplayState()
        pendingSyncResult = nil
        if clearAccountData && !accountID.isEmpty {
            accountIDs.removeAll { $0 == accountID }
            persistAccountIndex()
            UserDefaults.standard.removeObject(forKey: profileCacheKey(accountID))
            UserDefaults.standard.removeObject(forKey: lastSyncKey(accountID))
            UserDefaults.standard.removeObject(forKey: countKey(accountID, "following"))
            UserDefaults.standard.removeObject(forKey: countKey(accountID, "fans"))
            secrets.delete(Keys.authorizedScopes(accountID))
        }
        refreshAccountSummaries()
    }

    private func clearTokens(accountID: String) {
        for key in [Keys.accessToken(accountID), Keys.refreshToken(accountID),
                    Keys.tokenExpiry(accountID), Keys.refreshExpiry(accountID)] {
            secrets.delete(key)
        }
        if accountID.isEmpty {
            secrets.delete(Keys.legacyOpenID)
        }
    }

    /// Authorization is definitively invalid: drop tokens AND every piece
    /// of in-memory display state (profile / openID / counts / scopes /
    /// expiry / lastSync) so the old account is never still shown. The
    /// index entry remains so the user can re-authorize or clear it.
    private func invalidate(reason: String, accountID: String? = nil) {
        let target = accountID ?? currentAccountID
        clearTokens(accountID: target)
        if target == currentAccountID {
            currentAccountID = ""
            secrets.delete(Keys.currentAccount)
            clearDisplayState()
            pendingSyncResult = nil
        }
        loginState = .invalidated(reason)
        lastError = reason
        refreshAccountSummaries()
    }

    /// Switch the active account. Only accounts with stored tokens can be
    /// switched to; a logged-out/invalidated entry must re-authorize first.
    /// Display state is replaced wholesale from the target account.
    @discardableResult
    func switchAccount(openID target: String) -> Bool {
        guard accountIDs.contains(target) else {
            lastError = "该账号不在本机账号列表中，请重新授权添加。"
            return false
        }
        guard secrets.get(Keys.accessToken(target)) != nil else {
            lastError = "该账号授权已失效或已退出，请重新授权后再切换。"
            return false
        }
        guard secrets.set(target, for: Keys.currentAccount) else {
            lastError = "切换账号失败：Keychain 写入被拒绝。"
            return false
        }
        currentAccountID = target
        clearDisplayState()
        pendingSyncResult = nil
        loginState = initialLoginState()
        if loginState.isUsable {
            loadAccountDisplayState(accountID: target)
        } else {
            clearDisplayState()
        }
        lastError = ""
        refreshAccountSummaries()
        return true
    }

    /// Add another account: same official OAuth flow; the resulting
    /// open_id becomes a new index entry (or refreshes the existing one)
    /// and the active account. Existing accounts are untouched.
    func addAccount() { startAuthorization() }

    /// Re-authorize (e.g. after invalidation): same official OAuth flow.
    func reauthorize() { startAuthorization() }

    // MARK: - OAuth flow

    func startAuthorization() {
        saveConfig()
        guard isConfigured else {
            lastError = "请先在「设置 → 抖音授权」填写开放平台 client_key，以及 client_secret 或服务端交换地址。未配置凭证时无法登录，轻抖不会用 Cookie 或代登录绕过。"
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
                        // User cancelled: the pending state must not linger
                        // and be reusable by a later stray callback.
                        self.clearPendingState()
                        self.lastError = "你已取消抖音授权，未登录。"
                    } else {
                        // Keep pendingState: with an https redirect the
                        // session cannot capture the callback, and the
                        // manual code+state path still needs to verify it.
                        self.lastError = "授权未完成：\(error.localizedDescription)。若回调地址是 https，请把回调中的 code 与 state 一起粘贴到设置页手动换取。"
                    }
                    return
                }
                guard let callbackURL else {
                    self.clearPendingState()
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
    @discardableResult
    func exchangeManualCode(_ code: String, state: String) async -> DouyinSyncResult? {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard DouyinOAuth.isPlausibleCode(trimmed) else {
            lastError = "code 格式不正确，请粘贴回调地址中完整的 code 参数。"
            return nil
        }
        if let pending = pendingState {
            guard state.trimmingCharacters(in: .whitespaces) == pending else {
                lastError = "state 与本次授权请求不匹配，已拒绝换取 Token。请粘贴回调中的 state，或重新发起授权。"
                return nil
            }
            clearPendingState()
        }
        return await exchangeCode(trimmed)
    }

    /// Exchange an authorization code, store tokens under the returned
    /// open_id, make it the active account, then sync. The sync result is
    /// published as pendingSyncResult (RootView applies it into the store)
    /// and also returned — it is never discarded.
    @discardableResult
    func exchangeCode(_ code: String) async -> DouyinSyncResult? {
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
            let accountID = try storeTokens(from: json, makeCurrent: true)
            loginState = .loggedIn
            lastError = ""
            loadAccountDisplayState(accountID: accountID)
            refreshAccountSummaries()
            return await syncAll()
        } catch {
            lastError = "换取 token 失败：\(error.localizedDescription)"
            return nil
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
        let accountID = currentAccountID
        guard secrets.get(Keys.accessToken(accountID)) != nil else {
            if accountID == currentAccountID { loginState = .loggedOut }
            return false
        }
        guard tokenExpired(accountID: accountID) else {
            if accountID == currentAccountID, loginState == .expiredRefreshable {
                loginState = .loggedIn
            }
            return true
        }
        guard let refresh = secrets.get(Keys.refreshToken(accountID)) else {
            invalidate(reason: "登录已过期且无刷新凭证，请重新授权。",
                       accountID: accountID)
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
            // Bind to the account snapshot: a refresh response for another
            // open_id must not overwrite a different account, and a switch
            // mid-refresh must not resurrect the old account as current.
            let storedID = try storeTokens(from: json,
                                           expectedAccountID: accountID,
                                           makeCurrent: false)
            // Legacy slot just revealed its open_id: adopt it as current.
            if accountID.isEmpty && currentAccountID.isEmpty && !storedID.isEmpty {
                currentAccountID = storedID
                secrets.set(storedID, for: Keys.currentAccount)
                loadAccountDisplayState(accountID: storedID)
            }
            if storedID == currentAccountID {
                loginState = .loggedIn
                tokenExpiryDate = expiryDate(Keys.tokenExpiry(storedID))
                refreshExpiryDate = expiryDate(Keys.refreshExpiry(storedID))
                authorizedScopes = secrets.get(Keys.authorizedScopes(storedID)) ?? ""
                refreshAccountSummaries()
            }
            return true
        } catch let error as DouyinAPIError where error.isNetwork {
            if accountID == currentAccountID {
                loginState = .unverifiedNetwork(error.message)
                lastError = "网络异常，登录状态待验证，凭证已保留。"
            }
            return false
        } catch {
            invalidate(reason: "登录已过期且刷新失败（\(error.localizedDescription)），请重新授权。",
                       accountID: accountID)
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

    /// Persist a token response under its open_id namespace. Every write is
    /// checked; on any failure the previous values are restored and an
    /// error is thrown, so a half-written login never looks successful.
    /// Returns the account open_id.
    @discardableResult
    private func storeTokens(from json: [String: Any],
                             expectedAccountID: String? = nil,
                             makeCurrent: Bool) throws -> String {
        let data = (json["data"] as? [String: Any]) ?? json
        guard let token = data["access_token"] as? String, !token.isEmpty else {
            let msg = (data["description"] as? String) ?? (json["message"] as? String) ?? "接口未返回 access_token"
            throw DouyinAPIError(code: -1, message: msg)
        }
        let returnedID = (data["open_id"] as? String) ?? ""
        let accountID: String
        if let expectedAccountID {
            if !returnedID.isEmpty && !expectedAccountID.isEmpty
                && returnedID != expectedAccountID {
                throw DouyinAPIError(
                    code: -22,
                    message: "刷新返回的账号与当前账号不一致，已拒绝写入，请重新授权。")
            }
            accountID = expectedAccountID.isEmpty ? returnedID : expectedAccountID
        } else {
            accountID = returnedID
        }
        guard !accountID.isEmpty else {
            throw DouyinAPIError(
                code: -23,
                message: "接口未返回 open_id，无法确定授权账号，已拒绝保存 Token。")
        }

        var writes: [(key: String, value: String)] = [
            (Keys.accessToken(accountID), token)
        ]
        // Refresh-token rotation: replace when the response carries a new one.
        if let refresh = data["refresh_token"] as? String, !refresh.isEmpty {
            writes.append((Keys.refreshToken(accountID), refresh))
        }
        if let expires = (data["expires_in"] as? NSNumber)?.doubleValue {
            writes.append((Keys.tokenExpiry(accountID),
                           String(Date().timeIntervalSince1970 + expires)))
        }
        if let refreshExpires = (data["refresh_expires_in"] as? NSNumber)?.doubleValue {
            writes.append((Keys.refreshExpiry(accountID),
                           String(Date().timeIntervalSince1970 + refreshExpires)))
        }
        if let scope = data["scope"] as? String, !scope.isEmpty {
            writes.append((Keys.authorizedScopes(accountID), scope))
        }
        let isNewAccount = !accountIDs.contains(accountID)
        var newIndex = accountIDs
        if isNewAccount { newIndex.append(accountID) }
        if let indexData = try? JSONEncoder().encode(newIndex),
           let indexRaw = String(data: indexData, encoding: .utf8) {
            writes.append((Keys.accountIndex, indexRaw))
        }
        if makeCurrent {
            writes.append((Keys.currentAccount, accountID))
        }

        // Snapshot previous values for rollback.
        let previous: [(key: String, value: String?)] = writes.map {
            ($0.key, secrets.get($0.key))
        }
        for write in writes {
            if !secrets.set(write.value, for: write.key) {
                for entry in previous {
                    if let old = entry.value {
                        secrets.set(old, for: entry.key)
                    } else {
                        secrets.delete(entry.key)
                    }
                }
                throw DouyinAPIError(
                    code: -21,
                    message: "Token 保存失败：Keychain 写入被拒绝，已回滚，未登录。")
            }
        }
        accountIDs = newIndex
        if makeCurrent { currentAccountID = accountID }
        // A legacy token that just revealed its open_id leaves the old slot.
        if expectedAccountID == "" {
            clearTokens(accountID: "")
        }
        return accountID
    }

    // MARK: - Data sync

    /// Sync profile, own works and following/fans totals for the current
    /// account. The result is structured per section: a failed works fetch
    /// reports videosSucceeded=false so callers keep the old library, and
    /// lastSync moves only on core (profile + works) success. The result
    /// is published as pendingSyncResult for RootView to apply, and also
    /// returned. Requests bind to the account snapshot taken here; if the
    /// user switches/logs out mid-sync, stale display state is not
    /// published and callers must not apply the result to another account.
    @discardableResult
    func syncAll() async -> DouyinSyncResult {
        var result = DouyinSyncResult(accountID: currentAccountID)
        guard isLoggedIn, !currentAccountID.isEmpty else {
            result.profileError = "资料：暂无数据（未登录）"
            result.videosError = "作品：暂无数据（未登录）"
            lastError = "尚未登录抖音，暂无数据可同步。请先用官方 OAuth 授权。"
            pendingSyncResult = result
            return result
        }
        let accountID = currentAccountID
        result.accountID = accountID
        isSyncing = true
        defer { isSyncing = false }
        guard await refreshTokenIfNeeded(),
              accountID == currentAccountID,
              let token = secrets.get(Keys.accessToken(accountID)) else {
            let reason = lastError.isEmpty
                ? "未找到登录凭证，请重新授权。" : lastError
            result.profileError = "资料：\(reason)"
            result.videosError = "作品：\(reason)"
            result.followingError = "关注：\(reason)"
            result.fansError = "粉丝：\(reason)"
            pendingSyncResult = result
            return result
        }

        // Profile. Official userinfo takes open_id (+ access_token) as query
        // and also accepts the access-token header; send both.
        do {
            let json = try await getJSON(
                url: "https://open.douyin.com/oauth/userinfo/",
                query: ["access_token": token, "open_id": accountID],
                accessToken: token)
            let data = (json["data"] as? [String: Any]) ?? [:]
            var p = DouyinProfile()
            p.openID = accountID
            p.nickname = Self.string(data, ["nickname", "nick_name"])
            p.avatarURL = Self.string(data, ["avatar", "avatar_url", "avatar_larger"])
            p.signature = Self.string(data, ["signature", "description"])
            p.city = Self.string(data, ["city"])
            p.province = Self.string(data, ["province"])
            p.country = Self.string(data, ["country"])
            p.gender = (data["gender"] as? NSNumber)?.intValue ?? 0
            p.eAccountRole = Self.string(data, ["e_account_role"])
            result.profileSucceeded = true
            if accountID == currentAccountID {
                profile = p
                if let encoded = try? JSONEncoder().encode(p) {
                    UserDefaults.standard.set(encoded,
                                              forKey: profileCacheKey(accountID))
                }
            }
        } catch {
            result.profileError = "资料：\(error.localizedDescription)"
            handleAPIError(error, accountID: accountID)
        }

        // Own videos (paginated; count clamped to the documented page cap).
        // Any page failure fails the section: partial pages are reported in
        // the result but must not replace the stored library.
        var videos: [VideoItem] = []
        var cursor = 0
        var seenCursors: Set<Int> = []
        var videosFailed = false
        for _ in 0..<5 {
            do {
                let json = try await getJSON(
                    url: "https://open.douyin.com/video/list/",
                    query: ["open_id": accountID, "cursor": String(cursor),
                            "count": String(DouyinOAuth.clampCount(20))],
                    accessToken: token)
                let data = (json["data"] as? [String: Any]) ?? [:]
                let list = (data["list"] as? [[String: Any]]) ?? []
                for entry in list {
                    videos.append(parseVideo(entry, accountID: accountID))
                }
                let hasMore = (data["has_more"] as? NSNumber)?.boolValue ?? false
                let nextCursor = (data["cursor"] as? NSNumber)?.intValue ?? 0
                if !hasMore || list.isEmpty || seenCursors.contains(nextCursor) { break }
                seenCursors.insert(nextCursor)
                cursor = nextCursor
            } catch {
                result.videosError = "作品：\(error.localizedDescription)"
                handleAPIError(error, accountID: accountID)
                videosFailed = true
                break
            }
        }
        result.videos = videos
        result.videosSucceeded = !videosFailed

        // Following / fans totals: only a real total field counts; a page
        // of results is never presented as the total. A failed count fetch
        // keeps the previously synced count for this account.
        let following = await fetchCount(
            path: "https://open.douyin.com/following/list/",
            token: token, accountID: accountID, label: "关注")
        result.followingSucceeded = following.succeeded
        result.followingError = following.error
        result.followingCount = following.count
        let fans = await fetchCount(
            path: "https://open.douyin.com/fans/list/",
            token: token, accountID: accountID, label: "粉丝")
        result.fansSucceeded = fans.succeeded
        result.fansError = fans.error
        result.fansCount = fans.count

        if accountID == currentAccountID {
            if following.succeeded {
                followingCount = following.count
                persistCount(following.count, accountID: accountID, kind: "following")
            }
            if fans.succeeded {
                fansCount = fans.count
                persistCount(fans.count, accountID: accountID, kind: "fans")
            }
            if result.coreSucceeded {
                let now = Date()
                result.syncedAt = now
                lastSync = now
                UserDefaults.standard.set(now, forKey: lastSyncKey(accountID))
            }
            lastError = result.errors.joined(separator: "；")
        }
        refreshAccountSummaries()
        pendingSyncResult = result
        return result
    }

    private func persistCount(_ count: Int?, accountID: String, kind: String) {
        if let count {
            UserDefaults.standard.set(count, forKey: countKey(accountID, kind))
        } else {
            UserDefaults.standard.removeObject(forKey: countKey(accountID, kind))
        }
    }

    /// RootView / callers consume the pending result after applying it, so
    /// it is applied exactly once per sync.
    func consumeSyncResult(id: UUID) {
        if pendingSyncResult?.id == id { pendingSyncResult = nil }
    }

    private func handleAPIError(_ error: Error, accountID: String) {
        guard let apiError = error as? DouyinAPIError else { return }
        if apiError.isNetwork {
            if accountID == currentAccountID {
                loginState = .unverifiedNetwork(apiError.message)
            }
        } else if apiError.isTokenInvalid {
            invalidate(reason: "抖音授权已失效（\(apiError.message)），请重新授权。",
                       accountID: accountID)
        }
    }

    private func fetchCount(path: String, token: String, accountID: String,
                            label: String)
        async -> (succeeded: Bool, count: Int?, error: String?) {
        do {
            let json = try await getJSON(
                url: path,
                query: ["open_id": accountID, "cursor": "0",
                        "count": String(DouyinOAuth.clampCount(1))],
                accessToken: token)
            return (true, DouyinOAuth.parseTotal(json), nil)
        } catch {
            handleAPIError(error, accountID: accountID)
            return (false, nil, "\(label)：\(error.localizedDescription)")
        }
    }

    private func parseVideo(_ entry: [String: Any], accountID: String) -> VideoItem {
        let stats = (entry["statistics"] as? [String: Any]) ?? [:]
        let ownerProfile = accountID == currentAccountID
            ? profile : cachedProfile(accountID)
        var item = VideoItem(
            id: "douyin-" + Self.string(entry, ["item_id", "id", "video_id"]),
            title: Self.string(entry, ["title"]),
            author: ownerProfile?.nickname ?? "我（抖音）",
            authorID: accountID,
            avatarURL: ownerProfile?.avatarURL ?? "",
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
