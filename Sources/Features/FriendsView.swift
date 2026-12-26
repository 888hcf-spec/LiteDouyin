import SwiftUI

/// 朋友 tab (v1.3.0). What is real here:
/// - Douyin following / fans *counts* synced through the official
///   OAuth APIs (`DouyinManager.followingCount` / `fansCount`), with
///   the same sync entry as the profile page.
/// - Authors followed locally inside 轻抖 (`store.followedAuthors`)
///   and their works already in the local / synced library.
///
/// What is deliberately NOT shown: a Douyin friend list or friend
/// activity feed. The official `following.list` / `fans.list`
/// endpoints need open-platform capability review plus user
/// authorization; until that is granted 轻抖 only reads the totals
/// during sync and says so plainly instead of inventing names or
/// dynamics.
struct FriendsView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var douyin: DouyinManager
    @State private var selectedAuthor: String?
    @State private var detailVideo: VideoItem?
    @State private var syncMessage = ""

    private var followedAuthors: [String] {
        store.followedAuthorNames
    }
    private var followedWorks: [VideoItem] {
        store.videos.filter { store.isFollowing($0) }
    }
    private var visibleWorks: [VideoItem] {
        guard let selectedAuthor else { return followedWorks }
        return followedWorks.filter { $0.author == selectedAuthor }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    accountCard
                    capabilityNote
                    localFollowingSection
                    worksSection
                }
                .padding(.vertical, 14)
                .padding(.bottom, 10)
            }
            .refreshable {
                if douyin.isLoggedIn { await sync() }
            }
            .navigationTitle("朋友")
            .ldPage()
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { SidebarMenuButton() }
                ToolbarItem(placement: .topBarTrailing) { SearchEntryButton() }
            }
            .sheet(item: $detailVideo) { VideoDetailView(video: $0) }
            .onChange(of: store.followedAuthorNames) { _, authors in
                if let selectedAuthor, !authors.contains(selectedAuthor) {
                    self.selectedAuthor = nil
                }
            }
        }
    }

    // MARK: - Account + official counts

    private var accountCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                AvatarView(urlString: douyin.profile?.avatarURL ?? "",
                           name: douyin.profile?.nickname ?? "轻", size: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text(douyin.profile?.nickname ?? "未登录抖音")
                        .font(.headline).foregroundStyle(LDTheme.textPrimary)
                        .lineLimit(1)
                    Label(douyin.loginState.label,
                          systemImage: douyin.loginState == .loggedIn
                            ? "checkmark.seal.fill" : "exclamationmark.circle")
                        .font(.caption)
                        .foregroundStyle(douyin.loginState == .loggedIn
                                         ? LDTheme.success : LDTheme.warning)
                    if douyin.isLoggedIn {
                        Text(douyin.maskedAuthorizationIDLabel)
                            .font(.caption2).foregroundStyle(LDTheme.textSecondary)
                    }
                }
                Spacer()
            }
            HStack(spacing: 10) {
                statChip(value: douyin.followingCount.map(String.init) ?? "—",
                         label: "抖音关注")
                statChip(value: douyin.fansCount.map(String.init) ?? "—",
                         label: "抖音粉丝")
                statChip(value: "\(store.localFollowCount)",
                         label: "本地关注")
            }
            if douyin.isLoggedIn {
                Button {
                    Task { await sync() }
                } label: {
                    Label(douyin.isSyncing ? "同步中…" : "同步账号数据",
                          systemImage: "arrow.triangle.2.circlepath")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.ldPrimary)
                .disabled(douyin.isSyncing)
            } else {
                Button {
                    douyin.startAuthorization()
                } label: {
                    Label("登录抖音（官方授权）", systemImage: "person.badge.key.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.ldPrimary)
            }
            if let lastSync = douyin.lastSync {
                Text("最后同步：\(Format.date(lastSync))（缓存，非实时）")
                    .font(.caption).foregroundStyle(LDTheme.textSecondary)
            } else if douyin.isLoggedIn {
                Text("尚未同步，关注 / 粉丝总数待同步后显示。")
                    .font(.caption).foregroundStyle(LDTheme.textSecondary)
            }
            if !douyin.lastError.isEmpty {
                Text(douyin.lastError).font(.caption).foregroundStyle(LDTheme.warning)
            }
            if !syncMessage.isEmpty {
                Text(syncMessage).font(.caption).foregroundStyle(LDTheme.textSecondary)
            }
        }
        .padding(14)
        .ldCard(radius: 18)
        .padding(.horizontal, 14)
    }

    private func statChip(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.headline).foregroundStyle(LDTheme.textPrimary)
            Text(label).font(.caption).foregroundStyle(LDTheme.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .glassRounded(radius: 14)
    }

    private var capabilityNote: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(LDTheme.accentCyan)
            Text("官方 following.list / fans.list 需开放平台能力审核与用户授权。轻抖当前仅在同步时读取关注 / 粉丝总数，不展示好友名单与好友动态，也不会造假；下方「本地关注」是你在轻抖内关注的作者（本机数据），与抖音关注列表相互独立。")
                .font(.caption).foregroundStyle(LDTheme.textSecondary)
        }
        .padding(12)
        .glassRounded(radius: 16)
        .padding(.horizontal, 14)
    }

    // MARK: - Local following

    private var localFollowingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(title: "本地关注", count: followedAuthors.count)
            if followedAuthors.isEmpty {
                VStack(spacing: 10) {
                    MascotView(state: .idle, size: 64)
                    Text("还没有本地关注的作者")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(LDTheme.textPrimary)
                    Text("在首页视频右侧点头像下方的「+」即可关注作者（本地关注），其已入库作品会汇总到这里。")
                        .font(.caption).foregroundStyle(LDTheme.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                    Button("去首页看看") { store.selectedTab = 0 }
                        .buttonStyle(.ldSecondary(compact: true))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .ldCard(radius: 18)
            } else {
                ForEach(followedAuthors, id: \.self) { author in
                    authorRow(author)
                }
            }
        }
        .padding(.horizontal, 14)
    }

    private func authorRow(_ author: String) -> some View {
        let works = store.videos.filter { $0.author == author }
        let selected = selectedAuthor == author
        return HStack(spacing: 12) {
            Button {
                selectedAuthor = selected ? nil : author
            } label: {
                HStack(spacing: 12) {
                    AvatarView(urlString: works.first?.avatarURL ?? "",
                               name: author, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(author).font(.subheadline.weight(.semibold))
                            .foregroundStyle(LDTheme.textPrimary).lineLimit(1)
                        Text(works.isEmpty ? "暂无已入库作品" : "已入库作品 \(works.count) 条")
                            .font(.caption).foregroundStyle(LDTheme.textSecondary)
                    }
                    Spacer()
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(LDTheme.accentCyan)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                // Unfollow by stable authorID when known, else legacy name.
                let authorID = works.first(where: { !$0.authorID.isEmpty })?.authorID ?? ""
                store.toggleFollow(author: author, authorID: authorID)
            } label: {
                Text("取消关注").font(.caption.weight(.semibold))
                    .foregroundStyle(LDTheme.textSecondary)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .glassCapsule()
            }
            .buttonStyle(.plain)
            .accessibilityLabel("取消关注 \(author)")
        }
        .padding(12)
        .ldCard(radius: 16)
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(selected ? LDTheme.accentCyan : Color.clear, lineWidth: 1.5))
    }

    // MARK: - Followed authors' works

    private var worksSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                sectionHeader(title: "关注作者的作品", count: visibleWorks.count)
                Spacer()
                if let selectedAuthor {
                    Button {
                        self.selectedAuthor = nil
                    } label: {
                        Label(selectedAuthor, systemImage: "xmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(LDTheme.textPrimary)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .glassCapsule()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除作者筛选，显示全部关注作品")
                }
            }
            if visibleWorks.isEmpty {
                Text(worksEmptyText)
                    .font(.subheadline).foregroundStyle(LDTheme.textSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                    .ldCard(radius: 18)
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 3),
                                    GridItem(.flexible(), spacing: 3),
                                    GridItem(.flexible(), spacing: 3)], spacing: 3) {
                    ForEach(visibleWorks) { video in
                        Button { detailVideo = video } label: {
                            VideoGridCell(video: video)
                                .overlay(alignment: .topLeading) {
                                    if video.source == .sample {
                                        Text("示例").font(.caption2.bold())
                                            .foregroundStyle(LDTheme.textOnVideo)
                                            .padding(.horizontal, 6).padding(.vertical, 2)
                                            .background(LDTheme.sampleBadge, in: Capsule())
                                            .padding(4)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
            }
        }
        .padding(.horizontal, 14)
    }

    private var worksEmptyText: String {
        if followedAuthors.isEmpty {
            return douyin.isLoggedIn
                ? "本地关注作者后，其已入库作品会出现在这里。"
                : "未登录且无本地关注，暂无作品可显示。"
        }
        if let selectedAuthor {
            return "「\(selectedAuthor)」暂无已入库作品，同步账号数据或导入后可能出现。"
        }
        return "关注作者暂无已入库作品，同步账号数据或导入后可能出现。"
    }

    private func sectionHeader(title: String, count: Int) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.headline).foregroundStyle(LDTheme.textPrimary)
            Text("\(count)").font(.caption.bold())
                .foregroundStyle(LDTheme.textSecondary)
                .padding(.horizontal, 7).padding(.vertical, 2)
                .ldChip()
        }
    }

    /// Same sync path as the profile page: structured result, works
    /// replaced only on success, failure keeps the old library.
    private func sync() async {
        let result = await douyin.syncAll()
        let applied = store.applyDouyinSync(result, currentOpenID: douyin.openID)
        douyin.consumeSyncResult(id: result.id)
        syncMessage = result.summaryText
        if applied {
            store.notify(title: "抖音数据同步完成",
                         body: "作品 \(result.videos.count) 条已更新（离线统计）。")
        }
    }
}
