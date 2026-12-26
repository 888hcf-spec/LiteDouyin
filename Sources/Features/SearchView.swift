import SwiftUI

/// Search over the local library + synced authorized works.
/// Hot topics are aggregated from local tags and labelled as such;
/// there is no official Douyin search API for third parties.
struct SearchView: View {
    @EnvironmentObject var store: AppStore
    @State private var query = ""
    @State private var scope = 0 // 0 视频 1 用户 2 话题
    @State private var detailVideo: VideoItem?

    var results: [VideoItem] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return [] }
        return store.videos.filter {
            $0.title.lowercased().contains(q) || $0.caption.lowercased().contains(q)
                || $0.author.lowercased().contains(q)
                || $0.tags.contains(where: { $0.lowercased().contains(q) })
        }
    }
    var authorResults: [String] {
        Array(Set(results.map { $0.author })).sorted()
    }
    func authorID(for author: String) -> String {
        store.videos.first(where: { $0.author == author && !$0.authorID.isEmpty })?
            .authorID ?? ""
    }
    var tagResults: [String] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return store.hotTags.map { $0.tag }.filter { q.isEmpty || $0.lowercased().contains(q) }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").foregroundStyle(LDTheme.textTertiary)
                        TextField("搜索本地库与授权作品", text: $query)
                            .submitLabel(.search)
                            .onSubmit { store.addSearchHistory(query) }
                        if !query.isEmpty {
                            Button { query = "" } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(LDTheme.textTertiary)
                            }
                        }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .ldInput(capsule: true)
                }
                .padding(.horizontal, 14).padding(.top, 8)

                Picker("分类", selection: $scope) {
                    Text("视频").tag(0)
                    Text("用户").tag(1)
                    Text("话题").tag(2)
                }
                .pickerStyle(.segmented)
                .padding(14)

                if query.trimmingCharacters(in: .whitespaces).isEmpty {
                    discoverList
                } else {
                    resultsList
                }
            }
            .navigationTitle("搜索")
            .ldPage()
            .sheet(item: $detailVideo) { video in
                VideoDetailView(video: video)
            }
        }
    }

    private var discoverList: some View {
        List {
            if !store.searchHistory.isEmpty {
                Section {
                    ForEach(store.searchHistory, id: \.self) { term in
                        Button(term) { query = term }
                            .foregroundStyle(LDTheme.textPrimary)
                    }
                    Button("清空搜索历史", role: .destructive) { store.clearSearchHistory() }
                } header: { Text("搜索历史") }
            }
            Section {
                if store.hotTags.isEmpty {
                    Text("本地库暂无标签。导入视频并添加话题后，这里会按本地标签聚合。")
                        .font(.caption).foregroundStyle(LDTheme.textSecondary)
                }
                ForEach(store.hotTags, id: \.tag) { entry in
                    Button {
                        query = entry.tag
                        store.addSearchHistory(entry.tag)
                    } label: {
                        HStack {
                            Text("#\(entry.tag)").foregroundStyle(LDTheme.textPrimary)
                            Spacer()
                            Text("\(entry.count) 条").font(.caption)
                                .foregroundStyle(LDTheme.textSecondary)
                        }
                    }
                }
            } header: {
                Text("热门话题（本地标签聚合，非抖音热搜）")
            }
            Section {
                Text("抖音官方未开放搜索接口，搜索范围为本地库与已同步的授权作品。")
                    .font(.caption).foregroundStyle(LDTheme.textSecondary)
            }
        }
        .scrollContentBackground(.hidden)
        .listRowBackground(LDTheme.surface)
        .listRowSeparatorTint(LDTheme.separator)
    }

    private var resultsList: some View {
        Group {
            if scope == 1 {
                List(authorResults, id: \.self) { author in
                    HStack(spacing: 12) {
                        AvatarView(name: author, size: 44)
                        VStack(alignment: .leading) {
                            Text(author).font(.headline)
                                .foregroundStyle(LDTheme.textPrimary)
                            Text("\(store.videos.filter { $0.author == author }.count) 条视频（本地/授权）")
                                .font(.caption).foregroundStyle(LDTheme.textSecondary)
                        }
                        Spacer()
                        Button(store.isFollowing(author: author,
                                                 authorID: authorID(for: author))
                               ? "已关注（本地）" : "关注（本地）") {
                            store.toggleFollow(author: author,
                                               authorID: authorID(for: author))
                        }
                        .buttonStyle(.ldSecondary(compact: true))
                    }
                }
                .scrollContentBackground(.hidden)
                .listRowBackground(LDTheme.surface)
                .listRowSeparatorTint(LDTheme.separator)
            } else if scope == 2 {
                List(tagResults, id: \.self) { tag in
                    Button("#\(tag)") { query = tag; scope = 0 }
                        .foregroundStyle(LDTheme.textPrimary)
                }
                .scrollContentBackground(.hidden)
                .listRowBackground(LDTheme.surface)
                .listRowSeparatorTint(LDTheme.separator)
            } else if results.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").font(.largeTitle)
                        .foregroundStyle(LDTheme.textTertiary)
                    Text("本地库与授权作品中没有「\(query)」")
                        .foregroundStyle(LDTheme.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 3),
                                        GridItem(.flexible(), spacing: 3),
                                        GridItem(.flexible(), spacing: 3)], spacing: 3) {
                        ForEach(results) { video in
                            Button { detailVideo = video } label: {
                                VideoGridCell(video: video)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(3)
                }
            }
        }
    }
}

struct VideoGridCell: View {
    var video: VideoItem
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            CoverView(video: video)
                .aspectRatio(3.0 / 4.0, contentMode: .fill)
            // Source badge on every grid cell; samples get their own
            // unmistakable 示例 badge instead of posing as real works.
            Text(video.source.badgeLabel)
                .font(.caption2.bold()).foregroundStyle(LDTheme.textOnVideo)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(video.isDemo ? LDTheme.sampleBadge
                                         : Color.black.opacity(0.45),
                            in: Capsule())
                .padding(4)
                .frame(maxWidth: .infinity, maxHeight: .infinity,
                       alignment: .topLeading)
            VStack(alignment: .leading, spacing: 2) {
                Text(video.title).font(.caption2).lineLimit(2)
                Label(Format.compactNumber(video.likeCount), systemImage: "heart.fill")
                    .font(.caption2)
            }
            .foregroundStyle(LDTheme.textOnVideo)
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LinearGradient(colors: [.clear, LDTheme.scrim],
                                       startPoint: .top, endPoint: .bottom))
        }
        .clipped()
        .contentShape(Rectangle())
    }
}

/// Video detail: real player + metadata + local interactions.
struct VideoDetailView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    var video: VideoItem
    @StateObject private var player = PlayerController()
    @State private var showComments = false

    private var shareURL: URL? {
        if !video.originalURL.isEmpty { return URL(string: video.originalURL) }
        if !video.playURL.isEmpty { return URL(string: video.playURL) }
        return store.localFileURL(for: video)
    }
    private var shareLabel: String {
        InteractionSource.shareLabel(
            for: video, hasLocalFile: store.localFileURL(for: video) != nil)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ZStack {
                        LDTheme.videoBackground
                        if video.isPlayable {
                            PlayerLayerView(player: player.player)
                        } else {
                            CoverView(video: video)
                        }
                    }
                    .aspectRatio(9.0 / 16.0, contentMode: .fit)
                    .frame(maxHeight: 520)
                    .clipped()
                    .onTapGesture { player.toggle() }

                    VStack(alignment: .leading, spacing: 8) {
                        Text(video.title).font(.title3.bold())
                            .foregroundStyle(LDTheme.textPrimary)
                        HStack(spacing: 8) {
                            AvatarView(urlString: video.avatarURL, name: video.author, size: 32)
                            Text("@\(video.author)").font(.subheadline)
                                .foregroundStyle(LDTheme.textPrimary)
                            Text(video.source.label).font(.caption)
                                .foregroundStyle(LDTheme.textSecondary)
                                .padding(.horizontal, 8).padding(.vertical, 3).ldChip()
                        }
                        if !video.caption.isEmpty {
                            Text(video.caption).font(.body)
                                .foregroundStyle(LDTheme.textPrimary)
                        }
                        if !video.tags.isEmpty {
                            Text(video.tags.map { "#\($0)" }.joined(separator: " "))
                                .foregroundStyle(LDTheme.accentCyan).font(.subheadline)
                        }
                        Text("播放 \(Format.compactNumber(video.playCount)) · 赞 \(Format.compactNumber(video.likeCount)) · 评论 \(Format.compactNumber(video.commentCount)) · 分享 \(Format.compactNumber(video.shareCount))")
                            .font(.caption).foregroundStyle(LDTheme.textSecondary)
                        Text(InteractionSource.caption(for: video))
                            .font(.caption2).foregroundStyle(LDTheme.textTertiary)
                        if !video.isPlayable {
                            Text("官方接口未返回可播地址。")
                                .font(.caption).foregroundStyle(LDTheme.textSecondary)
                            if !video.originalURL.isEmpty, let url = URL(string: video.originalURL) {
                                Link("在抖音打开原视频", destination: url)
                            }
                        }
                        HStack(spacing: 18) {
                            Button {
                                store.toggleLike(video)
                            } label: {
                                Label(store.likedIDs.contains(video.id) ? "已喜欢" : "喜欢",
                                      systemImage: store.likedIDs.contains(video.id) ? "heart.fill" : "heart")
                            }
                            .foregroundStyle(store.likedIDs.contains(video.id)
                                             ? LDTheme.accentPink : LDTheme.textPrimary)
                            Button {
                                store.toggleFavorite(video)
                            } label: {
                                Label(store.favoriteIDs.contains(video.id) ? "已收藏" : "收藏",
                                      systemImage: store.favoriteIDs.contains(video.id) ? "star.fill" : "star")
                            }
                            .foregroundStyle(store.favoriteIDs.contains(video.id)
                                             ? LDTheme.favorite : LDTheme.textPrimary)
                            Button { showComments = true } label: {
                                Label("评论", systemImage: "bubble.left")
                            }
                            .foregroundStyle(LDTheme.textPrimary)
                            // Share fallback chain, labelled by what it
                            // actually shares: original link → direct
                            // link → local file → source-labelled text.
                            if let shareURL {
                                ShareLink(item: shareURL) {
                                    Label(shareLabel, systemImage: "square.and.arrow.up")
                                }
                                .foregroundStyle(LDTheme.textPrimary)
                            } else {
                                ShareLink(item: InteractionSource.shareText(for: video)) {
                                    Label(shareLabel, systemImage: "square.and.arrow.up")
                                }
                                .foregroundStyle(LDTheme.textPrimary)
                            }
                        }
                        .font(.subheadline)
                        .padding(.top, 4)
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.bottom, 24)
            }
            .navigationTitle("视频详情")
            .navigationBarTitleDisplayMode(.inline)
            .ldPage()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .sheet(isPresented: $showComments) {
                CommentsView(video: video).presentationDetents([.medium, .large])
            }
            .onAppear {
                player.load(videoID: video.id, url: store.playableURL(for: video))
                store.recordHistory(video)
            }
            .onDisappear { player.pause() }
        }
        .ldPage()
    }
}
