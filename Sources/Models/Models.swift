import Foundation

enum VideoSource: String, Codable, CaseIterable {
    case douyin
    case local
    case remote
    case sample

    var label: String {
        switch self {
        case .douyin: return "抖音授权作品"
        case .local: return "本地导入"
        case .remote: return "手动直链"
        case .sample: return "示例源"
        }
    }
    /// Short badge text for grids / rails.
    var badgeLabel: String {
        switch self {
        case .douyin: return "授权作品"
        case .local: return "本地"
        case .remote: return "直链"
        case .sample: return "示例"
        }
    }
}

/// The three interaction classes shown everywhere counts appear. Official
/// counts come from the last Douyin sync; local interactions live only on
/// this device; Douyin-side like/comment/follow writes are not open to
/// third parties and must never be implied.
enum InteractionSource: String, CaseIterable {
    case officialCount
    case localOnly
    case unsupported
    var label: String {
        switch self {
        case .officialCount: return "官方计数（最近同步）"
        case .localOnly: return "本地互动（仅本机）"
        case .unsupported: return "抖音侧互动官方未开放"
        }
    }
    /// Truthful interaction caption for one video.
    static func caption(for video: VideoItem) -> String {
        switch video.source {
        case .douyin:
            return "赞/评论/分享为\(InteractionSource.officialCount.label) · "
                + "点赞/收藏/评论为\(InteractionSource.localOnly.label) · "
                + InteractionSource.unsupported.label
        case .sample:
            return "示例 · \(InteractionSource.localOnly.label)，不计入喜欢/收藏 · "
                + InteractionSource.unsupported.label
        case .local, .remote:
            return "\(InteractionSource.localOnly.label) · 无官方计数（暂无数据） · "
                + InteractionSource.unsupported.label
        }
    }
    /// Where a share actually points, so the share button can say so.
    static func shareLabel(for video: VideoItem, hasLocalFile: Bool) -> String {
        if !video.originalURL.isEmpty { return "分享·原链接" }
        if !video.playURL.isEmpty { return "分享·直链" }
        if hasLocalFile { return "分享·本地文件" }
        return "分享·文本"
    }
    static func shareText(for video: VideoItem) -> String {
        "《\(video.title)》—— 来自轻抖（来源：\(video.source.label)）"
    }
}

struct VideoItem: Identifiable, Codable, Hashable {
    var id: String
    var title: String
    var author: String
    var authorID: String = ""
    var avatarURL: String = ""
    var caption: String = ""
    var music: String = ""
    var tags: [String] = []
    var source: VideoSource
    /// Playable URL string (https HLS/mp4) when available.
    var playURL: String = ""
    /// Local file name inside Documents/Videos when source == .local.
    var localFileName: String = ""
    /// Local cover file name inside Documents/Covers.
    var coverFileName: String = ""
    var coverURL: String = ""
    /// Original page link (e.g. Douyin share URL) when no playable stream exists.
    var originalURL: String = ""
    var createdAt: Date = Date()
    var playCount: Int = 0
    var likeCount: Int = 0
    var commentCount: Int = 0
    var shareCount: Int = 0
    var durationSeconds: Double = 0

    var isPlayable: Bool {
        !playURL.isEmpty || !localFileName.isEmpty
    }

    /// True only for the built-in labelled sample streams. Demo items must
    /// never be counted as the user's real likes / favorites / works.
    var isDemo: Bool { source == .sample }
}

struct CommentItem: Identifiable, Codable, Hashable {
    var id: String = UUID().uuidString
    var videoID: String
    var author: String
    var text: String
    var createdAt: Date = Date()
    var likeCount: Int = 0
    var replyToID: String = ""
    /// Whether *I* liked this local comment (v1.4.0). Toggling flips this
    /// and moves likeCount by exactly one in the matching direction.
    var likedByMe: Bool = false
}

extension CommentItem {
    enum CodingKeys: String, CodingKey {
        case id, videoID, author, text, createdAt, likeCount, replyToID, likedByMe
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        videoID = try c.decodeIfPresent(String.self, forKey: .videoID) ?? ""
        author = try c.decodeIfPresent(String.self, forKey: .author) ?? ""
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        likeCount = try c.decodeIfPresent(Int.self, forKey: .likeCount) ?? 0
        replyToID = try c.decodeIfPresent(String.self, forKey: .replyToID) ?? ""
        // Absent in pre-v1.4.0 snapshots: not liked by me.
        likedByMe = try c.decodeIfPresent(Bool.self, forKey: .likedByMe) ?? false
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(videoID, forKey: .videoID)
        try c.encode(author, forKey: .author)
        try c.encode(text, forKey: .text)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encode(likeCount, forKey: .likeCount)
        try c.encode(replyToID, forKey: .replyToID)
        try c.encode(likedByMe, forKey: .likedByMe)
    }
}

enum DraftKind: String, Codable, CaseIterable {
    case publish
    case comment
    case message
    var label: String {
        switch self {
        case .publish: return "发布草稿"
        case .comment: return "评论草稿"
        case .message: return "私信草稿"
        }
    }
}

struct Draft: Identifiable, Codable, Hashable {
    var id: String = UUID().uuidString
    var kind: DraftKind
    var title: String
    var body: String
    var tags: [String] = []
    var location: String = ""
    var videoID: String = ""
    var localFileName: String = ""
    var createdAt: Date = Date()
    var note: String = ""
}

struct ChatMessage: Identifiable, Codable, Hashable {
    enum Role: String, Codable { case user, assistant, system }
    var id: String = UUID().uuidString
    var role: Role
    var text: String
    var createdAt: Date = Date()
}

/// One real execution step of an agent task. `usedModel` / `modelName` are
/// only set after the model responder actually returned; local-template and
/// demo-data steps are flagged as such instead of posing as model results.
struct AgentStepRecord: Identifiable, Codable, Hashable {
    var id: String = UUID().uuidString
    var toolID: String
    var title: String
    var status: AgentTaskRecord.Status
    var usedModel: Bool = false
    var modelName: String? = nil
    var resultSummary: String = ""
    var usedLocalTemplate: Bool = false
    var usedDemoData: Bool = false
    var startedAt: Date = Date()
    var finishedAt: Date? = nil
    var errorMessage: String? = nil
}

extension AgentStepRecord {
    enum CodingKeys: String, CodingKey {
        case id, toolID, title, status, usedModel, modelName, resultSummary
        case usedLocalTemplate, usedDemoData, startedAt, finishedAt, errorMessage
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        toolID = try c.decodeIfPresent(String.self, forKey: .toolID) ?? ""
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        status = try c.decodeIfPresent(AgentTaskRecord.Status.self, forKey: .status) ?? .running
        usedModel = try c.decodeIfPresent(Bool.self, forKey: .usedModel) ?? false
        modelName = try c.decodeIfPresent(String.self, forKey: .modelName)
        resultSummary = try c.decodeIfPresent(String.self, forKey: .resultSummary) ?? ""
        usedLocalTemplate = try c.decodeIfPresent(Bool.self, forKey: .usedLocalTemplate) ?? false
        usedDemoData = try c.decodeIfPresent(Bool.self, forKey: .usedDemoData) ?? false
        startedAt = try c.decodeIfPresent(Date.self, forKey: .startedAt) ?? Date()
        finishedAt = try c.decodeIfPresent(Date.self, forKey: .finishedAt)
        errorMessage = try c.decodeIfPresent(String.self, forKey: .errorMessage)
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(toolID, forKey: .toolID)
        try c.encode(title, forKey: .title)
        try c.encode(status, forKey: .status)
        try c.encode(usedModel, forKey: .usedModel)
        try c.encodeIfPresent(modelName, forKey: .modelName)
        try c.encode(resultSummary, forKey: .resultSummary)
        try c.encode(usedLocalTemplate, forKey: .usedLocalTemplate)
        try c.encode(usedDemoData, forKey: .usedDemoData)
        try c.encode(startedAt, forKey: .startedAt)
        try c.encodeIfPresent(finishedAt, forKey: .finishedAt)
        try c.encodeIfPresent(errorMessage, forKey: .errorMessage)
    }
}

struct AgentTaskRecord: Identifiable, Codable, Hashable {
    enum Status: String, Codable {
        // degraded / noData / awaitingConfirmation are the truthful
        // outcomes; waitingConfirmation is kept so old records still decode.
        case running, paused, waitingConfirmation, awaitingConfirmation
        case succeeded, degraded, noData, failed, cancelled
        var label: String {
            switch self {
            case .running: return "执行中"
            case .paused: return "已暂停"
            case .waitingConfirmation, .awaitingConfirmation: return "等待确认"
            case .succeeded: return "已完成"
            case .degraded: return "降级完成"
            case .noData: return "无数据"
            case .failed: return "失败"
            case .cancelled: return "已取消"
            }
        }
        var isAwaitingConfirmation: Bool {
            self == .awaitingConfirmation || self == .waitingConfirmation
        }
    }
    /// Unique task ID.
    var id: String = UUID().uuidString
    /// Idempotency key for this execution attempt; a retry gets a new one,
    /// a confirmation replay reuses the saved PendingAction instead.
    var executionID: String = UUID().uuidString
    /// Generation token: callbacks from an older generation must not write
    /// state over a newer task (cancel race protection).
    var generation: Int = 0
    var prompt: String
    /// Legacy human-readable step summaries, kept in sync with stepRecords.
    var steps: [String] = []
    var status: Status = .running
    var createdAt: Date = Date()
    /// Structured per-step records (v1.1.1+; absent in old JSON).
    var stepRecords: [AgentStepRecord] = []
    /// Set only after a model responder actually returned a result.
    var modelName: String? = nil
    var usedModel: Bool = false
    var usedLocalTemplate: Bool = false
    var finishedAt: Date? = nil
}

extension AgentTaskRecord {
    /// Truthful final status from real step outcomes. Meta steps
    /// (toolID "local" / "system") never decide the outcome. All-noData
    /// stays noData, any degraded (or a noData mixed with real results)
    /// is degraded, any failure is failed, and a purely local-template
    /// run is at best degraded — never a model-grade success.
    static func aggregateStatus(stepRecords: [AgentStepRecord],
                                usedLocalTemplate: Bool = false) -> Status {
        let outcomes = stepRecords.filter {
            $0.toolID != "local" && $0.toolID != "system"
                && $0.status != .running && $0.status != .paused
        }
        if outcomes.contains(where: { $0.status.isAwaitingConfirmation }) {
            return .awaitingConfirmation
        }
        if outcomes.contains(where: { $0.status == .cancelled }) {
            return .cancelled
        }
        if outcomes.contains(where: { $0.status == .failed }) {
            return .failed
        }
        if outcomes.isEmpty {
            return usedLocalTemplate ? .degraded : .noData
        }
        if outcomes.allSatisfy({ $0.status == .noData }) {
            return .noData
        }
        if outcomes.contains(where: { $0.status == .degraded || $0.status == .noData }) {
            return .degraded
        }
        return usedLocalTemplate ? .degraded : .succeeded
    }
}

/// A write action awaiting explicit user confirmation. Saved once with a
/// unique actionID; confirming executes exactly this saved action exactly
/// once (status flips to consumed), never re-runs the whole prompt.
struct PendingAction: Identifiable, Codable, Hashable {
    enum Status: String, Codable { case pending, consumed, cancelled }
    var id: String = UUID().uuidString
    var taskID: String = ""
    var toolName: String
    var argumentsJSON: String = "{}"
    var summary: String = ""
    var status: Status = .pending
    var createdAt: Date = Date()
}

struct NotificationItem: Identifiable, Codable, Hashable {
    var id: String = UUID().uuidString
    var title: String
    var body: String
    var createdAt: Date = Date()
    var isRead: Bool = false
}

struct DouyinProfile: Codable, Hashable {
    var openID: String = ""
    var nickname: String = ""
    var avatarURL: String = ""
    var signature: String = ""
    var city: String = ""
    var province: String = ""
    var country: String = ""
    var gender: Int = 0
    var eAccountRole: String = ""

    var maskedAuthorizationID: String { Self.maskAuthorizationID(openID) }
    var maskedAuthorizationIDLabel: String {
        Self.maskedAuthorizationIDLabel(openID)
    }

    /// Mask an open_id for display: first 4 + … + last 4. Short IDs show
    /// less so the full value is never revealed. This is the OAuth
    /// authorization ID — it is NOT the user's Douyin handle （抖音号）,
    /// which the official API does not return here.
    static func maskAuthorizationID(_ openID: String) -> String {
        let id = openID.trimmingCharacters(in: .whitespacesAndNewlines)
        if id.isEmpty { return "未知" }
        if id.count <= 8 {
            return "\(id.prefix(2))…\(id.suffix(2))"
        }
        return "\(id.prefix(4))…\(id.suffix(4))"
    }
    static func maskedAuthorizationIDLabel(_ openID: String) -> String {
        "授权 ID（open_id，非抖音号）：\(maskAuthorizationID(openID))"
    }
}

/// One authorized Douyin account as shown in account switchers. Carries no
/// token; `isAuthorized` is false after logout/invalidation, when the entry
/// is kept only so the user can re-authorize or clear its local data.
struct DouyinAccountSummary: Identifiable, Hashable {
    var openID: String
    var nickname: String = ""
    var avatarURL: String = ""
    var isCurrent: Bool = false
    var isAuthorized: Bool = false
    var lastSync: Date? = nil
    var id: String { openID }
    var maskedAuthorizationID: String {
        DouyinProfile.maskAuthorizationID(openID)
    }
    var displayName: String {
        nickname.isEmpty ? "抖音账号 \(maskedAuthorizationID)" : nickname
    }
}

enum ModelProvider: String, Codable, CaseIterable, Identifiable {
    case openAI = "OpenAI"
    case deepSeek = "DeepSeek"
    case gemini = "Google Gemini"
    case claude = "Anthropic Claude"
    case custom = "OpenAI 兼容（自定义）"
    var id: String { rawValue }

    var defaultBaseURL: String {
        switch self {
        case .openAI: return "https://api.openai.com/v1"
        case .deepSeek: return "https://api.deepseek.com/v1"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta"
        case .claude: return "https://api.anthropic.com/v1"
        case .custom: return "https://api.example.com/v1"
        }
    }
    var defaultModel: String {
        switch self {
        case .openAI: return "gpt-4o-mini"
        case .deepSeek: return "deepseek-chat"
        case .gemini: return "gemini-2.0-flash"
        case .claude: return "claude-3-5-sonnet-latest"
        case .custom: return "your-model-name"
        }
    }
    var isOpenAICompatible: Bool {
        self == .openAI || self == .deepSeek || self == .custom
    }
    var keychainKey: String { "model.apikey.\(rawValue)" }
}

struct ModelConfig: Identifiable, Codable, Hashable {
    var id: String = UUID().uuidString
    var provider: ModelProvider
    var baseURL: String
    var model: String
    var temperature: Double = 0.7

    static func defaults() -> [ModelConfig] {
        ModelProvider.allCases.map {
            ModelConfig(provider: $0, baseURL: $0.defaultBaseURL, model: $0.defaultModel)
        }
    }
}

enum Format {
    static func compactNumber(_ value: Int) -> String {
        let v = Double(value)
        if value >= 100_000_000 {
            return trim(v / 100_000_000) + "亿"
        }
        if value >= 10_000 {
            return trim(v / 10_000) + "万"
        }
        return "\(value)"
    }
    private static func trim(_ v: Double) -> String {
        let s = String(format: "%.1f", v)
        return s.hasSuffix(".0") ? String(s.dropLast(2)) : s
    }
    static func duration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
    static func date(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.string(from: date)
    }
}


extension AgentTaskRecord {
    enum CodingKeys: String, CodingKey {
        case id, executionID, generation, prompt, steps, status, createdAt
        case stepRecords, modelName, usedModel, usedLocalTemplate, finishedAt
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        executionID = try c.decodeIfPresent(String.self, forKey: .executionID) ?? UUID().uuidString
        generation = try c.decodeIfPresent(Int.self, forKey: .generation) ?? 0
        prompt = try c.decodeIfPresent(String.self, forKey: .prompt) ?? ""
        steps = try c.decodeIfPresent([String].self, forKey: .steps) ?? []
        status = try c.decodeIfPresent(Status.self, forKey: .status) ?? .running
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        // v1.1.1 fields: old records simply do not have these keys.
        stepRecords = try c.decodeIfPresent([AgentStepRecord].self, forKey: .stepRecords) ?? []
        modelName = try c.decodeIfPresent(String.self, forKey: .modelName)
        usedModel = try c.decodeIfPresent(Bool.self, forKey: .usedModel) ?? false
        usedLocalTemplate = try c.decodeIfPresent(Bool.self, forKey: .usedLocalTemplate) ?? false
        finishedAt = try c.decodeIfPresent(Date.self, forKey: .finishedAt)
    }
}


extension AgentTaskRecord {
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(executionID, forKey: .executionID)
        try c.encode(generation, forKey: .generation)
        try c.encode(prompt, forKey: .prompt)
        try c.encode(steps, forKey: .steps)
        try c.encode(status, forKey: .status)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encode(stepRecords, forKey: .stepRecords)
        try c.encodeIfPresent(modelName, forKey: .modelName)
        try c.encode(usedModel, forKey: .usedModel)
        try c.encode(usedLocalTemplate, forKey: .usedLocalTemplate)
        try c.encodeIfPresent(finishedAt, forKey: .finishedAt)
    }
}
