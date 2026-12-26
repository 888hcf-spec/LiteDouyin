import SwiftUI
import PhotosUI

/// Feed channels (v1.4.0): named after their real source, never "推荐" —
/// the official Douyin recommendation feed is not open to third parties.
enum FeedChannel: String, CaseIterable {
    case all = "全部"
    case authorizedWorks = "授权作品"
    case followingLocal = "关注·本地"
    case local = "本地"

    var sourceNote: String {
        switch self {
        case .all: return "全部来源：授权/本地/直链/示例"
        case .authorizedWorks: return "来源：授权作品（非推荐）"
        case .followingLocal: return "来源：本地关注（本机）"
        case .local: return "来源：本地导入（本机）"
        }
    }
    /// CI/debug launch override: -initialFeedChannel all|authorized|following|local
    static func initialFromLaunchArguments(
        _ arguments: [String] = ProcessInfo.processInfo.arguments) -> FeedChannel {
        switch AppStore.launchArgumentValue("-initialFeedChannel", arguments) {
        case "authorized": return .authorizedWorks
        case "following": return .followingLocal
        case "local": return .local
        default: return .all
        }
    }
}

/// Full-screen vertical paging feed with real AVPlayer playback.
/// Sources are always labelled: Douyin authorized works, local imports,
/// manual direct links, and clearly-marked sample streams. The official
/// Douyin recommendation feed is not open to third parties — we say so.
struct FeedView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var douyin: DouyinManager
    @StateObject private var player = PlayerController()
    @State private var channel: FeedChannel =
        FeedChannel.initialFromLaunchArguments()
    @State private var currentID: String?
    @State private var commentVideo: VideoItem?
    @State private var showPublish = false
    @State private var showAddLink = false
    @State private var showChannelNote = false
    /// Whether playback was running when a cover (sidebar / Agent /
    /// search) opened, so closing it resumes only if it was playing —
    /// a user-paused video stays paused.
    @State private var resumeAfterOverlay = false

    var feedVideos: [VideoItem] {
        switch channel {
        case .all:
            return store.videos
        case .authorizedWorks:
            return store.videos.filter { $0.source == .douyin }
        case .followingLocal:
            return store.videos.filter { store.isFollowing($0) }
        case .local:
            return store.videos.filter { $0.source == .local }
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                LDTheme.videoBackground.ignoresSafeArea()
                if feedVideos.isEmpty {
                    emptyState
                } else {
                    pagingFeed
                }
                topBar
            }
            .navigationBarHidden(true)
            .sheet(item: $commentVideo) { video in
                CommentsView(video: video)
                    .presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $showPublish) { PublishView() }
            .sheet(isPresented: $showAddLink) { AddLinkView() }
            .alert("关于内容来源", isPresented: $showChannelNote) {
                Button("知道了", role: .cancel) {}
            } message: {
                Text("抖音官方开放平台未开放推荐流/同城流接口，所以这里没有「推荐」频道。轻抖首页只播放：抖音授权作品（本人作品）、你导入的本地视频、手动添加的直链，以及明确标注的示例源。绝不冒充官方推荐。")
            }
            .onAppear {
                // Cold start may begin under the sidebar / Agent cover
                // (-initialSidebar / -initialAgent): stay paused then.
                if store.selectedTab == 0 && !overlayOpen { loadCurrent() }
            }
            .onDisappear { player.pause() }
            .onChange(of: store.selectedTab) { _, tab in
                // Pages stay mounted under the custom tab bar.
                if tab == 0 && !overlayOpen { loadCurrent() } else { player.pause() }
            }
            .onChange(of: store.sidebarOpen) { _, open in overlayChanged(open: open) }
            .onChange(of: store.showAgent) { _, open in overlayChanged(open: open) }
            .onChange(of: store.showSearch) { _, open in overlayChanged(open: open) }
            .onChange(of: channel) { _, _ in
                currentID = feedVideos.first?.id
                loadCurrent()
            }
            .onChange(of: currentID) { _, _ in loadCurrent() }
            // Works landing from a login/manual sync while the feed is
            // showing: start playing instead of staying on the empty state.
            .onChange(of: store.videos.map { $0.id }) { _, _ in
                if store.selectedTab == 0 && !overlayOpen { loadCurrent() }
            }
        }
    }

    private var pagingFeed: some View {
        GeometryReader { geo in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 0) {
                    ForEach(feedVideos) { video in
                        VideoPageView(video: video,
                                      isCurrent: video.id == (currentID ?? feedVideos.first?.id),
                                      player: player,
                                      onComment: { commentVideo = video })
                            .frame(width: geo.size.width, height: geo.size.height)
                            .opacity(video.id == (currentID ?? feedVideos.first?.id) ? 1 : 0.9)
                            .animation(.easeInOut(duration: 0.25), value: currentID)
                            .id(video.id)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $currentID)
            // No ignoresSafeArea: pages live between the status bar and
            // the custom tab bar, so top bar / description / progress
            // can never slide under either (only the black backdrop
            // behind the ZStack extends full-bleed).
        }
    }

    /// Top chrome over the immersive video: sidebar menu (left, glass
    /// circle), channel capsule （全部 / 授权作品 / 关注·本地 / 本地）, search and the
    /// publish entry. Infrequent actions （关于内容来源、添加直链） sit
    /// in a smaller second row so the main row never crowds on narrow
    /// phones. Messages live on tab 2 now, so there is no bell here.
    private var topBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                SidebarMenuButton(onVideo: true)
                GlassGroup {
                    HStack(spacing: 4) {
                        ForEach(FeedChannel.allCases, id: \.self) { ch in
                            Button(ch.rawValue) {
                                withAnimation(.easeInOut(duration: 0.2)) { channel = ch }
                            }
                                .font(.footnote.weight(channel == ch ? .bold : .regular))
                                .foregroundStyle(channel == ch ? LDTheme.textOnVideo
                                                               : LDTheme.textOnVideoSecondary)
                                .padding(.horizontal, 9).frame(minHeight: 36)
                                .background(channel == ch ? Color.white.opacity(0.18) : Color.clear,
                                            in: Capsule())
                        }
                    }
                    .padding(4)
                    .glassCapsule()
                }
                Spacer(minLength: 0)
                SearchEntryButton(onVideo: true)
                Button { showPublish = true } label: {
                    Image(systemName: "plus")
                        .font(.headline).foregroundStyle(LDTheme.textOnVideo)
                        .frame(width: 48, height: 44)
                        .glassCapsule(tint: LDTheme.accentPinkOnVideo)
                }
                .accessibilityLabel("发布")
            }
            HStack(spacing: 8) {
                Text(sourceSyncNote)
                    .font(.caption2).foregroundStyle(LDTheme.textOnVideoSecondary)
                    .lineLimit(1).minimumScaleFactor(0.75)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .glassCapsule()
                Spacer(minLength: 0)
                Button { showChannelNote = true } label: {
                    Image(systemName: "info.circle")
                        .foregroundStyle(LDTheme.textOnVideo)
                        .frame(width: 36, height: 36).glassCircle()
                }
                .accessibilityLabel("关于内容来源")
                Button { showAddLink = true } label: {
                    Image(systemName: "link")
                        .foregroundStyle(LDTheme.textOnVideo)
                        .frame(width: 36, height: 36).glassCircle()
                }
                .accessibilityLabel("添加直链视频")
            }
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
    }

    /// Channel source + last-sync hint shown under the channel capsule.
    private var sourceSyncNote: String {
        var note = channel.sourceNote
        if channel == .authorizedWorks || channel == .all {
            if let sync = douyin.lastSync {
                note += " · 最后同步 \(Format.date(sync))"
            } else if douyin.isLoggedIn {
                note += " · 尚未同步"
            } else {
                note += " · 未登录，暂无授权作品"
            }
        }
        return note
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            MascotView(state: .idle, size: 88)
            Text(emptyTitle)
                .font(.headline).foregroundStyle(LDTheme.textOnVideo)
            Text(emptyMessage)
                .font(.subheadline).foregroundStyle(LDTheme.textOnVideoSecondary)
                .multilineTextAlignment(.center).padding(.horizontal, 32)
            if channel == .authorizedWorks {
                if douyin.isLoggedIn {
                    Button(douyin.isSyncing ? "同步中…" : "同步授权作品") {
                        Task {
                            let result = await douyin.syncAll()
                            store.applyDouyinSync(result,
                                                  currentOpenID: douyin.openID)
                            douyin.consumeSyncResult(id: result.id)
                        }
                    }
                    .buttonStyle(.ldPrimary)
                    .disabled(douyin.isSyncing)
                } else {
                    Button("去登录抖音（官方授权）") { store.selectedTab = 3 }
                        .buttonStyle(.ldPrimary)
                }
            }
            Button("导入 / 发布视频") { showPublish = true }
                .buttonStyle(.ldSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyTitle: String {
        switch channel {
        case .authorizedWorks: return "暂无授权作品"
        case .followingLocal: return "还没有本地关注作者的视频"
        case .local: return "暂无本地导入视频"
        case .all: return "这里还没有视频"
        }
    }
    private var emptyMessage: String {
        switch channel {
        case .authorizedWorks:
            return douyin.isLoggedIn
                ? "暂无数据：点下方「同步授权作品」拉取本人作品（需 video.list 能力审核通过）。同步失败会保留旧作品，不会清空。"
                : "暂无数据：登录抖音官方授权并同步后，本人作品会出现在这里。推荐流官方未开放，这里不会用示例冒充。"
        case .followingLocal:
            return "在视频右侧点头像下方的「+」关注作者（本地关注，仅本机），其已入库作品会汇总到这里。"
        case .local:
            return "导入相册/文件中的自有视频后，会在这里播放（本机数据）。"
        case .all:
            return "导入本地视频、添加直链，或登录抖音同步授权作品。"
        }
    }

    private var overlayOpen: Bool {
        store.sidebarOpen || store.showAgent || store.showSearch
    }

    /// Pause under the sidebar / Agent cover / search sheet; resume on
    /// close only if it was playing (or never loaded, e.g. cold start
    /// with -initialAgent 1) and the feed is the visible tab.
    private func overlayChanged(open: Bool) {
        if open {
            resumeAfterOverlay = player.isPlaying
            player.pause()
        } else if store.selectedTab == 0 && !overlayOpen
                    && (resumeAfterOverlay || player.currentVideoID.isEmpty) {
            loadCurrent()
        }
    }

    private func loadCurrent() {
        guard let video = feedVideos.first(where: { $0.id == currentID }) ?? feedVideos.first else {
            player.stop()
            return
        }
        if currentID == nil { currentID = video.id }
        player.load(videoID: video.id, url: store.playableURL(for: video))
        store.recordHistory(video)
        // 预加载下一条（及上一条），滑动切换时直接复用已缓冲的 item。
        let videos = feedVideos
        guard let index = videos.firstIndex(where: { $0.id == video.id }) else { return }
        if index + 1 < videos.count {
            let next = videos[index + 1]
            player.preload(videoID: next.id, url: store.playableURL(for: next))
        }
        if index > 0 {
            let previous = videos[index - 1]
            player.preload(videoID: previous.id, url: store.playableURL(for: previous))
        }
    }
}

// MARK: - Single video page

struct VideoPageView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var douyin: DouyinManager
    var video: VideoItem
    var isCurrent: Bool
    @ObservedObject var player: PlayerController
    var onComment: () -> Void
    @State private var heartScale: CGFloat = 0
    @State private var showMenu = false

    var body: some View {
        ZStack {
            LDTheme.videoBackground
            if isCurrent && video.isPlayable {
                // 缓冲时先垫封面占位，播起来后播放层淡入盖住封面。
                if player.isBuffering {
                    CoverView(video: video, immersive: true)
                }
                PlayerLayerView(player: player.player)
                    .opacity(player.isBuffering ? 0 : 1)
                    .animation(.easeInOut(duration: 0.25), value: player.isBuffering)
            } else {
                CoverView(video: video, immersive: true)
            }
            LinearGradient(colors: [.clear, LDTheme.scrim],
                           startPoint: .center, endPoint: .bottom)
                .allowsHitTesting(false)

            if isCurrent && player.isBuffering && video.isPlayable && player.loadError.isEmpty {
                ProgressView()
                    .tint(LDTheme.textOnVideo)
                    .scaleEffect(1.2)
                    .padding(18).glassCircle()
            } else if isCurrent && !player.isPlaying && video.isPlayable {
                Image(systemName: "play.fill")
                    .font(.system(size: 54)).foregroundStyle(LDTheme.textOnVideo)
                    .padding(22).glassCircle()
            }
            if heartScale > 0 {
                Image(systemName: "heart.fill")
                    .font(.system(size: 96)).foregroundStyle(LDTheme.accentPinkOnVideo)
                    .scaleEffect(heartScale)
                    .opacity(heartScale > 1 ? 0 : 1)
            }
            if isCurrent && !player.loadError.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle").font(.title)
                    Text("播放失败：\(player.loadError)").font(.caption)
                        .multilineTextAlignment(.center).padding(.horizontal, 24)
                    Button("重试播放") {
                        player.load(videoID: video.id,
                                    url: store.playableURL(for: video))
                    }
                    .buttonStyle(.ldPrimary)
                }
                .foregroundStyle(LDTheme.textOnVideo)
                .padding(16).glassRounded()
            }
            if !video.isPlayable {
                VStack(spacing: 10) {
                    Text("该作品官方接口未返回可播地址").font(.subheadline.bold())
                    if !video.originalURL.isEmpty, let url = URL(string: video.originalURL) {
                        Link(destination: url) {
                            Label("在抖音打开原视频", systemImage: "arrow.up.forward.app")
                        }
                        .buttonStyle(.ldPrimary)
                    }
                }
                .foregroundStyle(LDTheme.textOnVideo)
                .padding(16).glassRounded()
            }

            VStack {
                Spacer()
                HStack(alignment: .bottom, spacing: 12) {
                    infoColumn
                    Spacer()
                    actionRail
                }
                .padding(.horizontal, 14)
                progressBar
                    .padding(.horizontal, 14)
                    .padding(.top, 4).padding(.bottom, 8)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            if !store.likedIDs.contains(video.id) { store.toggleLike(video) }
            withAnimation(.spring(response: 0.35, dampingFraction: 0.55)) { heartScale = 1 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
                withAnimation(.easeOut(duration: 0.3)) { heartScale = 1.4 }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { heartScale = 0 }
            }
        }
        .onTapGesture(count: 1) {
            if isCurrent && video.isPlayable { player.toggle() }
        }
        .onLongPressGesture { showMenu = true }
        .confirmationDialog(video.title, isPresented: $showMenu, titleVisibility: .visible) {
            Button(store.favoriteIDs.contains(video.id) ? "取消收藏" : "收藏") {
                store.toggleFavorite(video)
            }
            Button("不感兴趣 / 删除此条", role: .destructive) { store.deleteVideo(video) }
            Button("举报（本地记录）") {
                store.notify(title: "已记录举报", body: "《\(video.title)》已在本地记录。官方举报接口未开放，如需处理请在抖音 App 内举报。")
            }
            Button("取消", role: .cancel) {}
        }
    }

    private var infoColumn: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("@\(video.author)").font(.headline).foregroundStyle(LDTheme.textOnVideo)
                // 示例隔离：sample 源（等价 isDemo）明确标「示例」，
                // 不与抖音真实作品混同。
                if video.source == .sample {
                    Text("示例").font(.caption2.bold()).foregroundStyle(LDTheme.textOnVideo)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(LDTheme.sampleBadge, in: Capsule())
                }
            }
            Text(video.title).font(.subheadline).foregroundStyle(LDTheme.textOnVideo)
                .lineLimit(2)
            if !video.caption.isEmpty && video.caption != video.title {
                Text(video.caption).font(.caption).foregroundStyle(LDTheme.textOnVideoSecondary)
                    .lineLimit(2)
            }
            if !video.tags.isEmpty {
                Text(video.tags.map { "#\($0)" }.joined(separator: " "))
                    .font(.caption).foregroundStyle(LDTheme.accentCyanOnVideo)
            }
            HStack(spacing: 6) {
                Image(systemName: "music.note").font(.caption2)
                Text(video.music.isEmpty ? "原声" : video.music).font(.caption)
                Text("· \(video.source.label)").font(.caption2)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .glassCapsule()
            }
            .foregroundStyle(LDTheme.textOnVideo)
            // 互动三类标注：官方计数（最近同步）/ 本地互动（仅本机）/
            // 抖音侧互动官方未开放。示例互动不计入喜欢/收藏计数。
            Text(InteractionSource.caption(for: video))
                .font(.caption2).foregroundStyle(LDTheme.textOnVideoSecondary)
                .lineLimit(2)
                .padding(.horizontal, 7).padding(.vertical, 2)
                .glassCapsule()
        }
        .frame(maxWidth: 262, alignment: .leading)
    }

    private var actionRail: some View {
        VStack(spacing: 10) {
            VStack(spacing: 4) {
                AvatarView(urlString: video.avatarURL, name: video.author, size: 48, immersive: true)
                Button {
                    store.toggleFollow(video)
                } label: {
                    Image(systemName: store.isFollowing(video) ? "checkmark" : "plus")
                        .font(.caption2.bold()).foregroundStyle(LDTheme.textOnVideo)
                        .padding(4).background(LDTheme.accentPinkOnVideo, in: Circle())
                }
                .offset(y: -10)
            }
            // 抖音作品只显示抖音原始计数，本地点赞/评论不混入（见 info 区标签）；
            // 非抖音作品显示本地互动计数。
            railButton(icon: store.likedIDs.contains(video.id) ? "heart.fill" : "heart",
                       tint: store.likedIDs.contains(video.id) ? LDTheme.accentPinkOnVideo : LDTheme.textOnVideo,
                       label: Format.compactNumber(video.source == .douyin
                           ? video.likeCount
                           : video.likeCount + (store.likedIDs.contains(video.id) ? 1 : 0))) {
                store.toggleLike(video)
            }
            railButton(icon: "bubble.left.fill", tint: LDTheme.textOnVideo,
                       label: Format.compactNumber(video.source == .douyin
                           ? video.commentCount
                           : video.commentCount + store.commentsFor(video.id).count)) {
                onComment()
            }
            railButton(icon: store.favoriteIDs.contains(video.id) ? "star.fill" : "star",
                       tint: store.favoriteIDs.contains(video.id) ? LDTheme.favoriteOnVideo : LDTheme.textOnVideo,
                       label: "收藏") {
                store.toggleFavorite(video)
            }
            if let shareURL = shareURL {
                ShareLink(item: shareURL) {
                    railLabel(icon: "arrowshape.turn.up.right.fill", tint: LDTheme.textOnVideo, label: shareLabel)
                }
            } else {
                ShareLink(item: InteractionSource.shareText(for: video)) {
                    railLabel(icon: "arrowshape.turn.up.right.fill", tint: LDTheme.textOnVideo, label: shareLabel)
                }
            }
        }
        .padding(.bottom, 8)
    }

    private var shareLabel: String {
        InteractionSource.shareLabel(
            for: video, hasLocalFile: store.localFileURL(for: video) != nil)
    }
    private var shareURL: URL? {
        if !video.originalURL.isEmpty { return URL(string: video.originalURL) }
        if !video.playURL.isEmpty { return URL(string: video.playURL) }
        return store.localFileURL(for: video)
    }

    private func railButton(icon: String, tint: Color, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { railLabel(icon: icon, tint: tint, label: label) }
    }
    private func railLabel(icon: String, tint: Color, label: String) -> some View {
        VStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: 28)).foregroundStyle(tint)
                .shadow(color: .black.opacity(0.4), radius: 4)
            Text(label).font(.caption2).foregroundStyle(LDTheme.textOnVideo)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(width: 52, height: 52)
        .contentShape(Rectangle())
    }

    private var progressBar: some View {
        VStack(spacing: 2) {
            if isCurrent && player.duration > 0 {
                Slider(value: Binding(
                    get: { min(player.currentTime, player.duration) },
                    set: { player.seek(to: $0) }),
                       in: 0...max(player.duration, 0.1))
                    .tint(LDTheme.accentCyanOnVideo)
                    .controlSize(.mini)
                HStack {
                    Text(Format.duration(player.currentTime))
                    Spacer()
                    Text(Format.duration(player.duration))
                }
                .font(.caption2).foregroundStyle(LDTheme.textOnVideoSecondary)
            }
        }
    }
}

// MARK: - Comments (local; official comment APIs are not open)

struct CommentsView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var douyin: DouyinManager
    var video: VideoItem
    @State private var text = ""
    @State private var replyTo: CommentItem?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Text("本地评论 · 抖音评论发布官方未开放，评论只保存在本机")
                    .font(.caption).foregroundStyle(LDTheme.textSecondary)
                    .padding(.vertical, 8)
                List(store.commentsFor(video.id)) { comment in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(comment.author).font(.subheadline.bold())
                                .foregroundStyle(LDTheme.textPrimary)
                            Spacer()
                            Button {
                                store.toggleCommentLike(comment)
                            } label: {
                                Label("\(comment.likeCount)",
                                      systemImage: comment.likedByMe ? "heart.fill" : "heart")
                                    .font(.caption)
                                    .foregroundStyle(comment.likedByMe
                                        ? LDTheme.accentPink : LDTheme.textSecondary)
                            }
                            .accessibilityLabel(comment.likedByMe ? "取消点赞评论" : "点赞评论（本地）")
                        }
                        if !comment.replyToID.isEmpty {
                            Text("回复一条评论").font(.caption2).foregroundStyle(LDTheme.textSecondary)
                        }
                        Text(comment.text).font(.body)
                            .foregroundStyle(LDTheme.textPrimary)
                        HStack {
                            Text(Format.date(comment.createdAt)).font(.caption2)
                                .foregroundStyle(LDTheme.textTertiary)
                            Button("回复") { replyTo = comment }
                                .font(.caption)
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .listRowBackground(LDTheme.background)
                .listRowSeparatorTint(LDTheme.separator)
                if let replyTo {
                    HStack {
                        Text("回复 \(replyTo.author)：\(replyTo.text.prefix(20))")
                            .font(.caption).lineLimit(1)
                            .foregroundStyle(LDTheme.textSecondary)
                        Spacer()
                        Button("取消") { self.replyTo = nil }.font(.caption)
                    }
                    .padding(.horizontal).padding(.top, 6)
                }
                HStack(spacing: 10) {
                    TextField("说点什么…", text: $text, axis: .vertical)
                        .lineLimit(1...3)
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .ldInput(capsule: true)
                    Button("发送") {
                        let author = douyin.profile?.nickname ?? "我"
                        store.addComment(videoID: video.id, text: text, author: author,
                                         replyToID: replyTo?.id ?? "")
                        text = ""
                        replyTo = nil
                    }
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .padding(12)
            }
            .navigationTitle("评论 \(store.commentsFor(video.id).count)")
            .navigationBarTitleDisplayMode(.inline)
            .ldPage()
        }
        .ldPage()
    }
}

// MARK: - Add direct link

struct AddLinkView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    @State private var urlText = ""
    @State private var title = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("视频直链（mp4 / HLS）") {
                    TextField("https://…", text: $urlText)
                        .keyboardType(.URL).autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    TextField("标题（可选）", text: $title)
                }
                Section {
                    Text("仅添加你有权观看/下载的直链。轻抖不会解析抖音分享链接或绕过平台限制。")
                        .font(.caption).foregroundStyle(LDTheme.textSecondary)
                }
            }
            .ldListPage()
            .navigationTitle("添加直链视频")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("添加") {
                        let item = VideoItem(
                            id: "remote-" + UUID().uuidString,
                            title: title.isEmpty ? "直链视频" : title,
                            author: "手动添加", source: .remote,
                            playURL: urlText.trimmingCharacters(in: .whitespaces))
                        store.addVideo(item)
                        dismiss()
                    }
                    .disabled(URL(string: urlText.trimmingCharacters(in: .whitespaces)) == nil)
                }
            }
        }
        .ldPage()
    }
}
