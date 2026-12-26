import SwiftUI

/// Profile + account data center. Shows only real authorized data or
/// clearly-labelled local data; sync state distinguishes realtime / cached
/// / unsupported.
struct ProfileView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var douyin: DouyinManager
    /// 0 作品 1 喜欢 2 收藏 3 历史 4 草稿. Kept in sync with
    /// `store.profileSection` so the sidebar can deep-link a section.
    @State private var tab = 0
    @State private var detailVideo: VideoItem?
    @State private var showSettings = false
    @State private var showToolbox = false
    @State private var syncMessage = ""

    var works: [VideoItem] { store.videos.filter { $0.source == .douyin } }
    var liked: [VideoItem] { store.videos.filter { store.likedIDs.contains($0.id) } }
    var favorites: [VideoItem] { store.videos.filter { store.favoriteIDs.contains($0.id) } }
    // 示例隔离：喜欢/收藏计数排除示例视频（source == .sample，等价 isDemo），
    // 示例本身仍可在列表中看到并带「示例」徽标。
    var likedCountExcludingDemo: Int { liked.filter { $0.source != .sample }.count }
    var favoriteCountExcludingDemo: Int { favorites.filter { $0.source != .sample }.count }
    var history: [VideoItem] {
        store.historyIDs.compactMap { id in store.videos.first(where: { $0.id == id }) }
    }
    var currentList: [VideoItem] {
        switch tab {
        case 0: return works
        case 1: return liked
        case 2: return favorites
        default: return history
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    header
                    statsRow
                    actionRow
                    dataCenter
                    Picker("内容", selection: $tab) {
                        Text("作品").tag(0)
                        Text("喜欢 \(likedCountExcludingDemo)").tag(1)
                        Text("收藏 \(favoriteCountExcludingDemo)").tag(2)
                        Text("历史").tag(3)
                        Text("草稿").tag(4)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 14)
                    if tab == 1 || tab == 2 {
                        Text("喜欢/收藏计数不含示例视频；示例仍会显示在下方并标「示例」。")
                            .font(.caption).foregroundStyle(LDTheme.textSecondary)
                            .padding(.horizontal, 14)
                    }
                    if tab == 4 {
                        draftsList
                    } else if currentList.isEmpty {
                        Text(emptyText).font(.subheadline).foregroundStyle(LDTheme.textSecondary)
                            .padding(.vertical, 28)
                    } else {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 3),
                                            GridItem(.flexible(), spacing: 3),
                                            GridItem(.flexible(), spacing: 3)], spacing: 3) {
                            ForEach(currentList) { video in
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
                .padding(.bottom, 24)
            }
            .navigationTitle("我的")
            .ldPage()
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { SidebarMenuButton() }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: {
                        Image(systemName: "gearshape.fill")
                    }
                    .accessibilityLabel("设置")
                }
            }
            .sheet(item: $detailVideo) { VideoDetailView(video: $0) }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .sheet(isPresented: $showToolbox) { ToolboxView() }
            .onAppear {
                tab = Self.clampedSection(store.profileSection)
                // CI screenshots: -initialSheet settings|messages|drafts
                // (messages is tab 2 since v1.3.0, no longer a sheet)
                switch AppStore.launchArgumentValue("-initialSheet") {
                case "settings": showSettings = true
                case "messages": store.selectedTab = 2
                case "drafts":
                    tab = 4
                    store.profileSection = 4
                default: break
                }
            }
            // Sidebar deep-links set profileSection while this page stays
            // mounted; picker taps write back so both stay in sync.
            .onChange(of: store.profileSection) { _, section in
                let clamped = Self.clampedSection(section)
                if tab != clamped { tab = clamped }
            }
            .onChange(of: tab) { _, section in
                if store.profileSection != section {
                    store.profileSection = section
                }
            }
        }
    }

    private static func clampedSection(_ section: Int) -> Int {
        min(max(section, 0), 4)
    }

    private var emptyText: String {
        switch tab {
        case 0: return douyin.isLoggedIn ? "暂无已同步作品，点上方「同步」拉取。" : "登录抖音授权后，这里显示你的真实作品。"
        case 1: return "还没有喜欢的视频（本地数据）。"
        case 2: return "还没有收藏（本地数据）。"
        default: return "还没有浏览历史（本地数据）。"
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            AvatarView(urlString: douyin.profile?.avatarURL ?? "",
                       name: douyin.profile?.nickname ?? "轻", size: 72)
            VStack(alignment: .leading, spacing: 5) {
                Text(douyin.profile?.nickname ?? "未登录抖音")
                    .font(.title3.bold())
                    .foregroundStyle(LDTheme.textPrimary)
                Text(douyin.profile?.signature.isEmpty == false
                     ? douyin.profile!.signature
                     : (douyin.isLoggedIn ? "已授权，资料同步中…" : "官方 OAuth 登录后显示真实资料"))
                    .font(.subheadline).foregroundStyle(LDTheme.textSecondary).lineLimit(2)
                Label(douyin.loginState.label,
                      systemImage: douyin.loginState == .loggedIn
                        ? "checkmark.seal.fill" : "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(douyin.loginState == .loggedIn ? LDTheme.success : LDTheme.warning)
            }
            Spacer()
        }
        .padding(.horizontal, 16).padding(.top, 8)
    }

    private var statsRow: some View {
        HStack(spacing: 0) {
            // 关注 / 粉丝 counts live on the 朋友 tab (v1.3.0).
            Button { store.selectedTab = 1 } label: {
                statItem(value: douyin.followingCount.map(String.init) ?? "未知", label: "关注")
            }
            .buttonStyle(.plain)
            Button { store.selectedTab = 1 } label: {
                statItem(value: douyin.fansCount.map(String.init) ?? "未知", label: "粉丝")
            }
            .buttonStyle(.plain)
            statItem(value: "\(works.count)", label: "作品")
            statItem(value: Format.compactNumber(works.reduce(0) { $0 + $1.likeCount }), label: "获赞")
        }
        .padding(.vertical, 10)
        .ldCard(radius: 18)
        .padding(.horizontal, 14)
    }
    private func statItem(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.headline).foregroundStyle(LDTheme.textPrimary)
            Text(label).font(.caption).foregroundStyle(LDTheme.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }

    private var actionRow: some View {
        HStack(spacing: 10) {
            if douyin.isLoggedIn {
                Button {
                    Task { await sync() }
                } label: {
                    Label(douyin.isSyncing ? "同步中…" : "同步账号数据", systemImage: "arrow.triangle.2.circlepath")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.ldPrimary)
                .disabled(douyin.isSyncing)
                Button("退出", role: .destructive) {
                    let namespace = douyin.openID
                    douyin.logout(clearAccountData: true)
                    if !namespace.isEmpty { store.clearAccountData(namespace: namespace) }
                    store.switchAccount(namespace: "guest")
                    store.notify(title: "已退出抖音授权", body: "本地凭证与该账号本地数据已清除。")
                }
                .buttonStyle(.ldSecondary(tint: LDTheme.accentPink))
            } else {
                Button {
                    douyin.startAuthorization()
                } label: {
                    Label("登录抖音（官方授权）", systemImage: "person.badge.key.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.ldPrimary)
            }
        }
        .padding(.horizontal, 14)
    }

    private var dataCenter: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("账号数据中心", systemImage: "server.rack").font(.headline)
                    .foregroundStyle(LDTheme.textPrimary)
                Spacer()
                NavigationLink("能力矩阵") { CapabilityMatrixView() }
                    .font(.subheadline)
            }
            dataRow(title: "个人资料", state: douyin.profile != nil ? "最近同步" : (douyin.isLoggedIn ? "待同步" : "未授权"))
            dataRow(title: "作品与统计（30 天离线）", state: works.isEmpty ? "暂无数据" : "最近同步 \(works.count) 条")
            dataRow(title: "关注 / 粉丝", state: douyin.followingCount != nil ? "最近同步" : "未开通或未同步")
            dataRow(title: "推荐流 / 私信 / 评论发布", state: "官方未开放")
            dataRow(title: "喜欢 / 收藏 / 历史 / 草稿",
                    state: "本地数据 · 喜欢 \(likedCountExcludingDemo) · 收藏 \(favoriteCountExcludingDemo)（不含示例）")
            if let sync = douyin.lastSync {
                Text("最后同步：\(Format.date(sync))（缓存，非实时）")
                    .font(.caption).foregroundStyle(LDTheme.textSecondary)
            }
            if !douyin.lastError.isEmpty {
                Text(douyin.lastError).font(.caption).foregroundStyle(LDTheme.warning)
            }
            if !syncMessage.isEmpty {
                Text(syncMessage).font(.caption).foregroundStyle(LDTheme.textSecondary)
            }
            HStack(spacing: 10) {
                Button { showToolbox = true } label: {
                    Label("视频工具箱", systemImage: "wrench.and.screwdriver.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.ldSecondary)
                Button { store.selectedTab = 2 } label: {
                    Label("消息中心", systemImage: "bell.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.ldSecondary)
            }
        }
        .padding(14)
        .ldCard(radius: 18)
        .padding(.horizontal, 14)
    }

    private func dataRow(title: String, state: String) -> some View {
        HStack {
            Text(title).font(.subheadline).foregroundStyle(LDTheme.textPrimary)
            Spacer()
            Text(state).font(.caption).foregroundStyle(LDTheme.textSecondary)
                .padding(.horizontal, 8).padding(.vertical, 3).ldChip()
        }
    }

    private var draftsList: some View {
        VStack(spacing: 10) {
            if store.drafts.isEmpty {
                Text("草稿箱是空的。发布页保存的草稿、Agent 生成的评论/私信草稿会出现在这里。")
                    .font(.subheadline).foregroundStyle(LDTheme.textSecondary)
                    .multilineTextAlignment(.center).padding(.horizontal, 24).padding(.vertical, 20)
            }
            ForEach(store.drafts) { draft in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(draft.kind.label).font(.caption.bold())
                            .foregroundStyle(LDTheme.accentCyan)
                            .padding(.horizontal, 8).padding(.vertical, 3).ldChip()
                        Text(draft.title).font(.headline).lineLimit(1)
                            .foregroundStyle(LDTheme.textPrimary)
                        Spacer()
                        Button(role: .destructive) { store.deleteDraft(draft) } label: {
                            Image(systemName: "trash")
                        }
                    }
                    Text(draft.body).font(.subheadline).foregroundStyle(LDTheme.textSecondary)
                    if !draft.note.isEmpty {
                        Text(draft.note).font(.caption).foregroundStyle(LDTheme.warning)
                    }
                    Text(Format.date(draft.createdAt)).font(.caption2).foregroundStyle(LDTheme.textTertiary)
                }
                .padding(12)
                .ldCard()
                .padding(.horizontal, 14)
            }
        }
    }

    private func sync() async {
        let videos = await douyin.syncAll()
        if douyin.isLoggedIn {
            store.replaceDouyinVideos(videos)
            syncMessage = "同步完成：作品 \(videos.count) 条。"
            store.notify(title: "抖音数据同步完成", body: "作品 \(videos.count) 条已更新（离线统计）。")
        }
    }
}

struct CapabilityMatrixView: View {
    var body: some View {
        List {
            Section {
                Text("基于抖音开放平台（open.douyin.com）官方能力。未开放的功能如实标注，轻抖不盗用 Cookie、不抓包伪造、不绕风控。")
                    .font(.caption).foregroundStyle(LDTheme.textSecondary)
            }
            ForEach(CapabilityMatrix.all) { cap in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(cap.feature).font(.subheadline.bold())
                            .foregroundStyle(LDTheme.textPrimary)
                        Spacer()
                        Text(cap.status.rawValue)
                            .font(.caption2.bold())
                            .foregroundStyle(color(for: cap.status))
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(color(for: cap.status).opacity(0.14), in: Capsule())
                    }
                    Text(cap.detail).font(.caption).foregroundStyle(LDTheme.textSecondary)
                }
                .padding(.vertical, 2)
            }
        }
        .ldListPage()
        .navigationTitle("能力矩阵")
        .navigationBarTitleDisplayMode(.inline)
    }
    private func color(for status: CapabilityStatus) -> Color {
        switch status {
        case .officialAPI, .authorized: return LDTheme.success
        case .localOnly: return LDTheme.accentCyan
        case .unsupported: return LDTheme.warning
        }
    }
}
