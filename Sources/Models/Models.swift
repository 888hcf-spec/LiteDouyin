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
}

struct CommentItem: Identifiable, Codable, Hashable {
    var id: String = UUID().uuidString
    var videoID: String
    var author: String
    var text: String
    var createdAt: Date = Date()
    var likeCount: Int = 0
    var replyToID: String = ""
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

struct AgentTaskRecord: Identifiable, Codable, Hashable {
    enum Status: String, Codable {
        case running, waitingConfirmation, succeeded, failed, cancelled
        var label: String {
            switch self {
            case .running: return "执行中"
            case .waitingConfirmation: return "等待确认"
            case .succeeded: return "已完成"
            case .failed: return "失败"
            case .cancelled: return "已取消"
            }
        }
    }
    var id: String = UUID().uuidString
    var prompt: String
    var steps: [String] = []
    var status: Status = .running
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
