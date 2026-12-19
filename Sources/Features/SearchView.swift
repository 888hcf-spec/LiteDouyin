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
    var tagResults: [String] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return store.hotTags.map { $0.tag }.filter { q.isEmpty || $0.lowercased().contains(q) }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("搜索本地库与授权作品", text: $query)
                            .submitLabel(.search)
                            .onSubmit { store.addSearchHistory(query) }
                        if !query.isEmpty {
                            Button { query = "" } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .glassCapsule()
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
                            .foregroundStyle(.primary)
                    }
                    Button("清空搜索历史", role: .destructive) { store.clearSearchHistory() }
                } header: { Text("搜索历史") }
            }
            Section {
                if store.hotTags.isEmpty {
                    Text("本地库暂无标签。导入视频并添加话题后，这里会按本地标签聚合。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(store.hotTags, id: \.tag) { entry in
                    Button {
                        query = entry.tag
                        store.addSearchHistory(entry.tag)
                    } label: {
                        HStack {
                            Text("#\(entry.tag)").foregroundStyle(.primary)
                            Spacer()
                            Text("\(entry.count) 条").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text("热门话题（本地标签聚合，非抖音热搜）")
            }
            Section {
                Text("抖音官方未开放搜索接口，搜索范围为本地库与已同步的授权作品。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var resultsList: some View {
        Group {
            if scope == 1 {
                List(authorResults, id: \.self) { author in
                    HStack(spacing: 12) {
                        AvatarView(name: author, size: 44)
                        VStack(alignment: .leading) {
                            Text(author).font(.headline)
                            Text("\(store.videos.filter { $0.author == author }.count) 条视频（本地/授权）")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(store.followedAuthors.contains(author) ? "已关注" : "关注") {
                            store.toggleFollow(author: author)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            } else if scope == 2 {
                List(tagResults, id: \.self) { tag in
                    Button("#\(tag)") { query = tag; scope = 0 }
                        .foregroundStyle(.primary)
                }
            } else if results.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text("本地库与授权作品中没有「\(query)」").foregroundStyle(.secondary)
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
            VStack(alignment: .leading, spacing: 2) {
                Text(video.title).font(.caption2).lineLimit(2)
                Label(Format.compactNumber(video.likeCount), systemImage: "heart.fill")
                    .font(.caption2)
            }
            .foregroundStyle(.white)
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LinearGradient(colors: [.clear, .black.opacity(0.6)],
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

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ZStack {
                        Color.black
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
                        HStack(spacing: 8) {
                            AvatarView(urlString: video.avatarURL, name: video.author, size: 32)
                            Text("@\(video.author)").font(.subheadline)
                            Text(video.source.label).font(.caption)
                                .padding(.horizontal, 8).padding(.vertical, 3).glassCapsule()
                        }
                        if !video.caption.isEmpty { Text(video.caption).font(.body) }
                        if !video.tags.isEmpty {
                            Text(video.tags.map { "#\($0)" }.joined(separator: " "))
                                .foregroundStyle(Theme.accent).font(.subheadline)
                        }
                        Text("播放 \(Format.compactNumber(video.playCount)) · 赞 \(Format.compactNumber(video.likeCount)) · 评论 \(Format.compactNumber(video.commentCount)) · 分享 \(Format.compactNumber(video.shareCount))")
                            .font(.caption).foregroundStyle(.secondary)
                        if !video.isPlayable {
                            Text("官方接口未返回可播地址。")
                                .font(.caption).foregroundStyle(.secondary)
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
                            Button {
                                store.toggleFavorite(video)
                            } label: {
                                Label(store.favoriteIDs.contains(video.id) ? "已收藏" : "收藏",
                                      systemImage: store.favoriteIDs.contains(video.id) ? "star.fill" : "star")
                            }
                            Button { showComments = true } label: {
                                Label("评论", systemImage: "bubble.left")
                            }
                            if !video.originalURL.isEmpty, let url = URL(string: video.originalURL) {
                                ShareLink(item: url) { Label("分享", systemImage: "square.and.arrow.up") }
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
    }
}
