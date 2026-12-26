import Foundation
import SwiftUI
import AVFoundation
import UIKit

/// Central local data store. Everything here is either the user's own local
/// data or data synced through the official Douyin OAuth APIs. Sample
/// streams are explicitly labelled and removable.
@MainActor
final class AppStore: ObservableObject {
    @Published var videos: [VideoItem] = []
    @Published var likedIDs: Set<String> = []
    @Published var favoriteIDs: Set<String> = []
    /// Legacy local follows keyed by author display name (pre-v1.4.0).
    /// Migrated to followedAuthorIDs on load when unambiguous.
    @Published var followedAuthors: Set<String> = []
    /// Local follows keyed by stable authorID (Douyin open_id for synced
    /// works). Local-only: Douyin-side follow writes are not open.
    @Published var followedAuthorIDs: Set<String> = []
    /// Tombstones for deleted sample videos: a deleted 示例 never
    /// re-seeds on relaunch / namespace switch.
    @Published var deletedSampleIDs: Set<String> = []
    @Published var historyIDs: [String] = []
    @Published var comments: [CommentItem] = []
    @Published var drafts: [Draft] = []
    @Published var notifications: [NotificationItem] = []
    @Published var searchHistory: [String] = []
    @Published var chatMessages: [ChatMessage] = []
    @Published var agentTasks: [AgentTaskRecord] = []
    @Published var pendingActions: [PendingAction] = []
    /// Account namespace for local data isolation: "guest" when logged out,
    /// otherwise the Douyin open_id. Each namespace has its own data file.
    @Published var accountNamespace: String = "guest"
    @Published var modelConfigs: [ModelConfig] = ModelConfig.defaults()
    @Published var selectedModelID: String = ""
    /// Bottom tab index (v1.3.0): 0 首页 / 1 朋友 / 2 消息 / 3 我的.
    /// Search and the Agent are no longer tabs — they present over the
    /// current page via `showSearch` / `showAgent` below.
    @Published var selectedTab: Int = AppStore.initialTabFromLaunchArguments()
    /// Left sidebar drawer (RootView overlay). CI/debug launch override:
    /// `-initialSidebar 1` starts with the drawer open.
    @Published var sidebarOpen: Bool =
        AppStore.initialFlagFromLaunchArguments("-initialSidebar")
    /// Agent full-screen cover presented by RootView. The Messages page
    /// (and sidebar / toolbox) open it by setting this to true; AgentView's
    /// own back button closes it. CI/debug: `-initialAgent 1`.
    @Published var showAgent: Bool =
        AppStore.initialFlagFromLaunchArguments("-initialAgent")
    /// Search sheet presented by RootView (Feed / Friends search buttons).
    @Published var showSearch: Bool = false
    /// Profile （我的） section: 0 作品 / 1 喜欢 / 2 收藏 / 3 历史 / 4 草稿.
    /// The sidebar sets this before switching to tab 3; ProfileView keeps
    /// its local picker in sync both ways.
    @Published var profileSection: Int = 0

    /// CI screenshot support: `simctl launch <id> -initialTab 2` opens that
    /// tab (0 首页 / 1 朋友 / 2 消息 / 3 我的）. Absent/invalid values fall
    /// back to 首页 (0). No effect in normal use.
    nonisolated static func initialTabFromLaunchArguments(
        _ arguments: [String] = ProcessInfo.processInfo.arguments) -> Int {
        guard let index = arguments.firstIndex(of: "-initialTab"),
              index + 1 < arguments.count,
              let tab = Int(arguments[index + 1]), (0...3).contains(tab) else { return 0 }
        return tab
    }

    /// CI screenshot support for boolean launch flags, e.g.
    /// `-initialSidebar 1` / `-initialAgent 1`. Only "1"/"true" count as
    /// on; absent or anything else is off. No effect in normal use.
    nonisolated static func initialFlagFromLaunchArguments(
        _ name: String,
        _ arguments: [String] = ProcessInfo.processInfo.arguments) -> Bool {
        guard let index = arguments.firstIndex(of: name),
              index + 1 < arguments.count else { return false }
        return arguments[index + 1] == "1" || arguments[index + 1] == "true"
    }

    nonisolated static func launchArgumentValue(
        _ name: String, _ arguments: [String] = ProcessInfo.processInfo.arguments) -> String? {
        guard let index = arguments.firstIndex(of: name),
              index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }
    @AppStorage("appearance") var appearanceRaw: String = "system"

    var appearance: ColorScheme? {
        switch appearanceRaw {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }

    var selectedModel: ModelConfig {
        modelConfigs.first(where: { $0.id == selectedModelID }) ?? modelConfigs[0]
    }

    // MARK: - Paths

    nonisolated static var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    nonisolated static var videosURL: URL { documentsURL.appendingPathComponent("Videos", isDirectory: true) }
    nonisolated static var coversURL: URL { documentsURL.appendingPathComponent("Covers", isDirectory: true) }
    nonisolated static var exportsURL: URL { documentsURL.appendingPathComponent("Exports", isDirectory: true) }
    nonisolated static func dataURL(namespace: String) -> URL {
        let safe = namespace.unicodeScalars.map { scalar -> Character in
            CharacterSet.alphanumerics.contains(scalar) || scalar == "-" ? Character(scalar) : "_"
        }
        return documentsURL.appendingPathComponent("litedouyin-data-\(String(safe)).json")
    }
    private nonisolated static var legacyDataURL: URL {
        documentsURL.appendingPathComponent("litedouyin-data.json")
    }

    func localFileURL(for video: VideoItem) -> URL? {
        guard !video.localFileName.isEmpty else { return nil }
        return Self.videosURL.appendingPathComponent(video.localFileName)
    }
    func coverFileURL(for video: VideoItem) -> URL? {
        guard !video.coverFileName.isEmpty else { return nil }
        return Self.coversURL.appendingPathComponent(video.coverFileName)
    }
    func playableURL(for video: VideoItem) -> URL? {
        if let local = localFileURL(for: video), FileManager.default.fileExists(atPath: local.path) {
            return local
        }
        if !video.playURL.isEmpty { return URL(string: video.playURL) }
        return nil
    }

    // MARK: - Persistence

    private struct Snapshot: Codable {
        var videos: [VideoItem]
        var likedIDs: [String]
        var favoriteIDs: [String]
        var followedAuthors: [String]
        var followedAuthorIDs: [String]
        var deletedSampleIDs: [String]
        var historyIDs: [String]
        var comments: [CommentItem]
        var drafts: [Draft]
        var notifications: [NotificationItem]
        var searchHistory: [String]
        var chatMessages: [ChatMessage]
        var agentTasks: [AgentTaskRecord]
        var pendingActions: [PendingAction]
        var modelConfigs: [ModelConfig]
        var selectedModelID: String

        enum CodingKeys: String, CodingKey {
            case videos, likedIDs, favoriteIDs, followedAuthors,
                 followedAuthorIDs, deletedSampleIDs, historyIDs,
                 comments, drafts, notifications, searchHistory, chatMessages,
                 agentTasks, pendingActions, modelConfigs, selectedModelID
        }
        init(videos: [VideoItem], likedIDs: [String], favoriteIDs: [String],
             followedAuthors: [String], followedAuthorIDs: [String] = [],
             deletedSampleIDs: [String] = [],
             historyIDs: [String], comments: [CommentItem],
             drafts: [Draft], notifications: [NotificationItem], searchHistory: [String],
             chatMessages: [ChatMessage], agentTasks: [AgentTaskRecord],
             pendingActions: [PendingAction], modelConfigs: [ModelConfig],
             selectedModelID: String) {
            self.videos = videos; self.likedIDs = likedIDs; self.favoriteIDs = favoriteIDs
            self.followedAuthors = followedAuthors
            self.followedAuthorIDs = followedAuthorIDs
            self.deletedSampleIDs = deletedSampleIDs
            self.historyIDs = historyIDs
            self.comments = comments; self.drafts = drafts; self.notifications = notifications
            self.searchHistory = searchHistory; self.chatMessages = chatMessages
            self.agentTasks = agentTasks; self.pendingActions = pendingActions
            self.modelConfigs = modelConfigs; self.selectedModelID = selectedModelID
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            videos = try c.decodeIfPresent([VideoItem].self, forKey: .videos) ?? []
            likedIDs = try c.decodeIfPresent([String].self, forKey: .likedIDs) ?? []
            favoriteIDs = try c.decodeIfPresent([String].self, forKey: .favoriteIDs) ?? []
            followedAuthors = try c.decodeIfPresent([String].self, forKey: .followedAuthors) ?? []
            // Absent in pre-v1.4.0 snapshots.
            followedAuthorIDs = try c.decodeIfPresent([String].self, forKey: .followedAuthorIDs) ?? []
            deletedSampleIDs = try c.decodeIfPresent([String].self, forKey: .deletedSampleIDs) ?? []
            historyIDs = try c.decodeIfPresent([String].self, forKey: .historyIDs) ?? []
            comments = try c.decodeIfPresent([CommentItem].self, forKey: .comments) ?? []
            drafts = try c.decodeIfPresent([Draft].self, forKey: .drafts) ?? []
            notifications = try c.decodeIfPresent([NotificationItem].self, forKey: .notifications) ?? []
            searchHistory = try c.decodeIfPresent([String].self, forKey: .searchHistory) ?? []
            chatMessages = try c.decodeIfPresent([ChatMessage].self, forKey: .chatMessages) ?? []
            agentTasks = try c.decodeIfPresent([AgentTaskRecord].self, forKey: .agentTasks) ?? []
            pendingActions = try c.decodeIfPresent([PendingAction].self, forKey: .pendingActions) ?? []
            modelConfigs = try c.decodeIfPresent([ModelConfig].self, forKey: .modelConfigs) ?? []
            selectedModelID = try c.decodeIfPresent(String.self, forKey: .selectedModelID) ?? ""
        }
        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(videos, forKey: .videos)
            try c.encode(likedIDs, forKey: .likedIDs)
            try c.encode(favoriteIDs, forKey: .favoriteIDs)
            try c.encode(followedAuthors, forKey: .followedAuthors)
            try c.encode(followedAuthorIDs, forKey: .followedAuthorIDs)
            try c.encode(deletedSampleIDs, forKey: .deletedSampleIDs)
            try c.encode(historyIDs, forKey: .historyIDs)
            try c.encode(comments, forKey: .comments)
            try c.encode(drafts, forKey: .drafts)
            try c.encode(notifications, forKey: .notifications)
            try c.encode(searchHistory, forKey: .searchHistory)
            try c.encode(chatMessages, forKey: .chatMessages)
            try c.encode(agentTasks, forKey: .agentTasks)
            try c.encode(pendingActions, forKey: .pendingActions)
            try c.encode(modelConfigs, forKey: .modelConfigs)
            try c.encode(selectedModelID, forKey: .selectedModelID)
        }
    }

    init() {
        for dir in [Self.videosURL, Self.coversURL, Self.exportsURL] {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        migrateLegacyDataIfNeeded()
        load()
        if videos.isEmpty {
            let seed = Self.sampleVideos().filter { !deletedSampleIDs.contains($0.id) }
            if !seed.isEmpty {
                videos = seed
                notify(title: "欢迎使用轻抖", body: "首页已内置明确标注的示例测试流（Apple 公开 HLS），用于验证播放器，可随时删除，删除后不再出现。导入本地视频或登录抖音授权后，内容会显示在这里。")
                save()
            }
        }
        if selectedModelID.isEmpty { selectedModelID = modelConfigs[0].id }
    }

    private func migrateLegacyDataIfNeeded() {
        let guest = Self.dataURL(namespace: "guest")
        if !FileManager.default.fileExists(atPath: guest.path),
           FileManager.default.fileExists(atPath: Self.legacyDataURL.path) {
            try? FileManager.default.copyItem(at: Self.legacyDataURL, to: guest)
        }
    }

    /// Switch local-data namespace (guest <-> Douyin open_id). Current data
    /// is saved first; the target namespace loads its own file, so accounts
    /// never see each other's likes/drafts/chat.
    func switchAccount(namespace: String) {
        let target = namespace.isEmpty ? "guest" : namespace
        guard target != accountNamespace else { return }
        save()
        accountNamespace = target
        videos = []; likedIDs = []; favoriteIDs = []; followedAuthors = []
        followedAuthorIDs = []; deletedSampleIDs = []
        historyIDs = []; comments = []; drafts = []; notifications = []
        searchHistory = []; chatMessages = []; agentTasks = []; pendingActions = []
        load()
        if target == "guest" && videos.isEmpty {
            videos = Self.sampleVideos().filter { !deletedSampleIDs.contains($0.id) }
        }
        if selectedModelID.isEmpty { selectedModelID = modelConfigs[0].id }
        save()
    }

    /// Delete one namespace's local data file (account cleanup on logout).
    func clearAccountData(namespace: String) {
        let url = Self.dataURL(namespace: namespace)
        try? FileManager.default.removeItem(at: url)
        if namespace == accountNamespace {
            videos = []; likedIDs = []; favoriteIDs = []; followedAuthors = []
            followedAuthorIDs = []; deletedSampleIDs = []
            historyIDs = []; comments = []; drafts = []; notifications = []
            searchHistory = []; chatMessages = []; agentTasks = []; pendingActions = []
            if namespace == "guest" { videos = Self.sampleVideos() }
            save()
        }
    }

    func addPendingAction(_ action: PendingAction) {
        pendingActions.removeAll { $0.id == action.id }
        pendingActions.append(action)
        save()
    }
    func updatePendingAction(_ action: PendingAction) {
        if let i = pendingActions.firstIndex(where: { $0.id == action.id }) {
            pendingActions[i] = action
        } else {
            pendingActions.append(action)
        }
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: Self.dataURL(namespace: accountNamespace)),
              let snap = try? JSONDecoder().decode(Snapshot.self, from: data) else { return }
        videos = snap.videos
        likedIDs = Set(snap.likedIDs)
        favoriteIDs = Set(snap.favoriteIDs)
        followedAuthors = Set(snap.followedAuthors)
        followedAuthorIDs = Set(snap.followedAuthorIDs)
        deletedSampleIDs = Set(snap.deletedSampleIDs)
        historyIDs = snap.historyIDs
        comments = snap.comments
        drafts = snap.drafts
        notifications = snap.notifications
        searchHistory = snap.searchHistory
        chatMessages = snap.chatMessages
        agentTasks = snap.agentTasks
        pendingActions = snap.pendingActions
        if !snap.modelConfigs.isEmpty { modelConfigs = snap.modelConfigs }
        selectedModelID = snap.selectedModelID
        if migrateFollowedAuthorsToIDs() { save() }
    }

    /// Pre-v1.4.0 follows were keyed by display name. When a name maps to
    /// exactly one authorID in the library, move it to the ID set; ambiguous
    /// or unknown names stay as legacy name follows (still honoured).
    @discardableResult
    func migrateFollowedAuthorsToIDs() -> Bool {
        var changed = false
        for name in Array(followedAuthors) {
            let ids = Set(videos.filter { $0.author == name && !$0.authorID.isEmpty }
                .map { $0.authorID })
            if ids.count == 1, let id = ids.first {
                followedAuthorIDs.insert(id)
                followedAuthors.remove(name)
                changed = true
            }
        }
        return changed
    }

    func save() {
        let snap = Snapshot(
            videos: videos, likedIDs: Array(likedIDs), favoriteIDs: Array(favoriteIDs),
            followedAuthors: Array(followedAuthors),
            followedAuthorIDs: Array(followedAuthorIDs),
            deletedSampleIDs: Array(deletedSampleIDs),
            historyIDs: historyIDs,
            comments: comments, drafts: drafts, notifications: notifications,
            searchHistory: searchHistory, chatMessages: Array(chatMessages.suffix(200)),
            agentTasks: Array(agentTasks.suffix(100)),
            pendingActions: Array(pendingActions.suffix(50)),
            modelConfigs: modelConfigs,
            selectedModelID: selectedModelID)
        // NOTE: ModelConfig carries no API key; keys live in Keychain only,
        // so this JSON never contains secrets.
        if let data = try? JSONEncoder().encode(snap) {
            // completeUntilFirstUserAuthentication: encrypted at rest until
            // first unlock after boot, still writable by background sync
            // afterwards (unlike .complete, which would break it).
            try? data.write(to: Self.dataURL(namespace: accountNamespace),
                            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    nonisolated static func sampleVideos() -> [VideoItem] {
        [
            VideoItem(id: "sample-bipbop-16x9", title: "示例源 · Apple 公开测试流（可删除）",
                      author: "示例 · Apple HLS", caption: "这是用于验证播放器的公开测试流，不是抖音推荐内容。删除后不再出现。",
                      music: "无", tags: ["示例", "播放器测试"], source: .sample,
                      playURL: "https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_16x9/bipbop_16x9_variant.m3u8"),
            VideoItem(id: "sample-bipbop-adv", title: "示例源 · Apple 高级 HLS 测试流（可删除）",
                      author: "示例 · Apple HLS", caption: "自适应码率测试流。导入你的本地视频后，首页会以你的内容为主。",
                      music: "无", tags: ["示例", "HLS"], source: .sample,
                      playURL: "https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_hevc/master.m3u8"),
            VideoItem(id: "sample-bipbop-4x3", title: "示例源 · Apple 4:3 测试流（可删除）",
                      author: "示例 · Apple HLS", caption: "第三条示例流，仅验证竖向分页与自动播放。",
                      music: "无", tags: ["示例"], source: .sample,
                      playURL: "https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_4x3/bipbop_4x3_variant.m3u8")
        ]
    }

    // MARK: - Video actions

    func toggleLike(_ video: VideoItem) {
        if likedIDs.contains(video.id) { likedIDs.remove(video.id) } else { likedIDs.insert(video.id) }
        save()
    }
    func toggleFavorite(_ video: VideoItem) {
        if favoriteIDs.contains(video.id) { favoriteIDs.remove(video.id) } else { favoriteIDs.insert(video.id) }
        save()
    }
    func isFollowing(author: String, authorID: String = "") -> Bool {
        if !authorID.isEmpty && followedAuthorIDs.contains(authorID) { return true }
        return followedAuthors.contains(author)
    }
    func isFollowing(_ video: VideoItem) -> Bool {
        isFollowing(author: video.author, authorID: video.authorID)
    }
    /// Local follow toggle. With a stable authorID the follow is keyed by
    /// ID (and any legacy name entry for the same author is folded in);
    /// without one it falls back to the display name. This never writes to
    /// Douyin — follow/unfollow there is officially not open.
    func toggleFollow(author: String, authorID: String = "") {
        if !authorID.isEmpty {
            if followedAuthorIDs.contains(authorID) || followedAuthors.contains(author) {
                followedAuthorIDs.remove(authorID)
                followedAuthors.remove(author)
            } else {
                followedAuthorIDs.insert(authorID)
            }
        } else if followedAuthors.contains(author) {
            followedAuthors.remove(author)
        } else {
            followedAuthors.insert(author)
        }
        save()
    }
    func toggleFollow(_ video: VideoItem) {
        toggleFollow(author: video.author, authorID: video.authorID)
    }
    /// Display names of all locally followed authors (ID follows resolved
    /// through the library, plus unresolved legacy name follows).
    var followedAuthorNames: [String] {
        var names = followedAuthors
        for video in videos where followedAuthorIDs.contains(video.authorID) {
            names.insert(video.author)
        }
        return names.sorted()
    }
    var localFollowCount: Int {
        followedAuthorIDs.count + followedAuthors.count
    }
    func recordHistory(_ video: VideoItem) {
        historyIDs.removeAll { $0 == video.id }
        historyIDs.insert(video.id, at: 0)
        historyIDs = Array(historyIDs.prefix(200))
        save()
    }
    func deleteVideo(_ video: VideoItem) {
        if video.isDemo { deletedSampleIDs.insert(video.id) }
        videos.removeAll { $0.id == video.id }
        likedIDs.remove(video.id)
        favoriteIDs.remove(video.id)
        if let local = localFileURL(for: video) { try? FileManager.default.removeItem(at: local) }
        if let cover = coverFileURL(for: video) { try? FileManager.default.removeItem(at: cover) }
        save()
    }
    func addVideo(_ video: VideoItem) {
        videos.removeAll { $0.id == video.id }
        videos.insert(video, at: 0)
        save()
    }
    /// Replace all Douyin-sourced videos with a fresh sync result.
    /// Callers must only pass a successful works fetch (see applyDouyinSync);
    /// passing an empty array here really does clear synced works.
    func replaceDouyinVideos(_ fresh: [VideoItem]) {
        videos.removeAll { $0.source == .douyin }
        videos.insert(contentsOf: fresh, at: 0)
        save()
    }

    /// Apply a structured sync result into the matching account namespace.
    /// - Switches namespace to the result's account first (login flow).
    /// - Replaces works ONLY when the works section succeeded; a failed
    ///   fetch keeps the previously synced works untouched.
    /// - Refuses stale results whose account is no longer the active one.
    /// Returns true when works were applied.
    @discardableResult
    func applyDouyinSync(_ result: DouyinSyncResult,
                         currentOpenID: String) -> Bool {
        guard !result.accountID.isEmpty,
              result.accountID == currentOpenID else { return false }
        switchAccount(namespace: result.accountID)
        guard result.videosSucceeded else { return false }
        replaceDouyinVideos(result.videos)
        return true
    }

    func commentsFor(_ videoID: String) -> [CommentItem] {
        comments.filter { $0.videoID == videoID }.sorted { $0.createdAt < $1.createdAt }
    }
    func addComment(videoID: String, text: String, author: String, replyToID: String = "") {
        comments.append(CommentItem(videoID: videoID, author: author, text: text, replyToID: replyToID))
        save()
    }
    /// True toggle for a local comment like: flips likedByMe and moves the
    /// count by exactly one in the matching direction (never below zero).
    func toggleCommentLike(_ comment: CommentItem) {
        if let i = comments.firstIndex(where: { $0.id == comment.id }) {
            if comments[i].likedByMe {
                comments[i].likedByMe = false
                comments[i].likeCount = max(0, comments[i].likeCount - 1)
            } else {
                comments[i].likedByMe = true
                comments[i].likeCount += 1
            }
            save()
        }
    }

    func addDraft(_ draft: Draft) {
        drafts.insert(draft, at: 0)
        notify(title: "草稿已保存", body: "\(draft.kind.label)：\(draft.title)")
        save()
    }
    /// Replace an existing draft by id. Returns false (and inserts
    /// nothing) when no draft with that id exists.
    @discardableResult
    func updateDraft(_ draft: Draft) -> Bool {
        guard let i = drafts.firstIndex(where: { $0.id == draft.id }) else {
            return false
        }
        drafts[i] = draft
        save()
        return true
    }
    @discardableResult
    func deleteDraft(_ draft: Draft) -> Bool {
        let before = drafts.count
        drafts.removeAll { $0.id == draft.id }
        guard drafts.count != before else { return false }
        save()
        return true
    }
    func draft(id: String) -> Draft? {
        drafts.first(where: { $0.id == id })
    }

    // MARK: - Real statistics (demo samples never counted)

    var favoriteVideosExcludingDemo: [VideoItem] {
        videos.filter { favoriteIDs.contains($0.id) && !$0.isDemo }
    }
    var likedVideosExcludingDemo: [VideoItem] {
        videos.filter { likedIDs.contains($0.id) && !$0.isDemo }
    }
    var favoriteCountExcludingDemo: Int { favoriteVideosExcludingDemo.count }
    var likedCountExcludingDemo: Int { likedVideosExcludingDemo.count }
    /// Favorited/liked demo samples, for "已排除示例 N 条" disclosures.
    var demoFavoriteCount: Int {
        videos.filter { favoriteIDs.contains($0.id) && $0.isDemo }.count
    }
    var demoLikedCount: Int {
        videos.filter { likedIDs.contains($0.id) && $0.isDemo }.count
    }
    /// Distinct demo videos excluded from favorite/like statistics.
    var demoFavoriteOrLikedCount: Int {
        videos.filter {
            $0.isDemo && (favoriteIDs.contains($0.id) || likedIDs.contains($0.id))
        }.count
    }
    var demoVideoCount: Int { videos.filter { $0.isDemo }.count }
    var realVideoCount: Int { videos.filter { !$0.isDemo }.count }

    /// Same title+body merges into one entry (time refreshed, moved to
    /// front, marked unread) while the previous copy is unread or within
    /// this window; a read, older copy does not suppress a new one.
    static let notificationDedupWindow: TimeInterval = 600

    func notify(title: String, body: String, now: Date = Date()) {
        let duplicates = notifications.indices.filter {
            notifications[$0].title == title && notifications[$0].body == body
        }
        let shouldMerge = duplicates.contains {
            !notifications[$0].isRead
                || now.timeIntervalSince(notifications[$0].createdAt)
                    < Self.notificationDedupWindow
        }
        if shouldMerge, let first = duplicates.first {
            var merged = notifications[first]
            for i in duplicates.reversed() {
                notifications.remove(at: i)
            }
            merged.createdAt = now
            merged.isRead = false
            notifications.insert(merged, at: 0)
        } else {
            notifications.insert(
                NotificationItem(title: title, body: body, createdAt: now), at: 0)
        }
        notifications = Array(notifications.prefix(100))
        save()
    }
    func markAllNotificationsRead() {
        for i in notifications.indices { notifications[i].isRead = true }
        save()
    }
    var unreadCount: Int { notifications.filter { !$0.isRead }.count }

    func addSearchHistory(_ term: String) {
        let t = term.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        searchHistory.removeAll { $0 == t }
        searchHistory.insert(t, at: 0)
        searchHistory = Array(searchHistory.prefix(20))
        save()
    }

    /// Hot topics aggregated from the real local library only (demo samples
    /// excluded) — labelled as such in UI.
    var hotTags: [(tag: String, count: Int)] {
        var counts: [String: Int] = [:]
        for v in videos where !v.isDemo { for t in v.tags { counts[t, default: 0] += 1 } }
        return counts.map { (tag: $0.key, count: $0.value) }.sorted { $0.count > $1.count }
    }

    func clearHistory() { historyIDs = []; save() }
    func clearSearchHistory() { searchHistory = []; save() }
    func clearExports() {
        if let files = try? FileManager.default.contentsOfDirectory(at: Self.exportsURL, includingPropertiesForKeys: nil) {
            for f in files { try? FileManager.default.removeItem(at: f) }
        }
    }

    // MARK: - Import

    /// Copy an imported file into Documents/Videos, extract a cover frame, register it.
    func importLocalVideo(from sourceURL: URL, title: String, caption: String = "", tags: [String] = []) async -> VideoItem? {
        let ext = sourceURL.pathExtension.isEmpty ? "mp4" : sourceURL.pathExtension
        let fileName = UUID().uuidString + "." + ext
        let dest = Self.videosURL.appendingPathComponent(fileName)
        do {
            let scoped = sourceURL.startAccessingSecurityScopedResource()
            defer { if scoped { sourceURL.stopAccessingSecurityScopedResource() } }
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.copyItem(at: sourceURL, to: dest)
        } catch {
            return nil
        }
        var item = VideoItem(id: "local-" + UUID().uuidString, title: title, author: "我（本地）",
                             caption: caption, tags: tags, source: .local, localFileName: fileName)
        let asset = AVURLAsset(url: dest)
        if let duration = try? await asset.load(.duration) {
            item.durationSeconds = CMTimeGetSeconds(duration)
        }
        if let cover = await Self.extractCover(from: dest) {
            item.coverFileName = cover
        }
        addVideo(item)
        return item
    }

    static func extractCover(from url: URL, at seconds: Double = 0.5) async -> String? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 720, height: 1280)
        let time = CMTime(seconds: seconds, preferredTimescale: 600)
        guard let cgImage = try? await generator.image(at: time).image,
              let data = UIImage(cgImage: cgImage).jpegData(compressionQuality: 0.8) else { return nil }
        let name = UUID().uuidString + ".jpg"
        let dest = coversURL.appendingPathComponent(name)
        do { try data.write(to: dest); return name } catch { return nil }
    }
}
