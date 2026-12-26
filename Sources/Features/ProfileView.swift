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
    @State private var showLogoutConfirm = false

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
                if douyin.isLoggedIn {
                    Text(douyin.maskedAuthorizationIDLabel)
                        .font(.caption2).foregroundStyle(LDTheme.textSecondary)
                    Text("授权范围：\(douyin.authorizedScopes.isEmpty ? "接口未返回（未知）" : douyin.authorizedScopes)")
                        .font(.caption2).foregroundStyle(LDTheme.textSecondary)
                        .lineLimit(2)
                    if let expiry = douyin.tokenExpiryDate {
                        Text("授权到期：\(Format.date(expiry))（过期后自动刷新，刷新失败需重新授权）")
                            .font(.caption2).foregroundStyle(LDTheme.textSecondary)
                    }
                    Text(douyin.lastSync.map { "最后同步：\(Format.date($0))（缓存，非实时）" }
                         ?? "尚未同步，暂无授权数据")
                        .font(.caption2).foregroundStyle(LDTheme.textSecondary)
                }
            }
            Spacer()
        }
        .padding(.horizontal, 16).padding(.top, 8)
    }

    private var statsRow: some View {
        VStack(spacing: 6) {
        HStack(spacing: 0) {
            // 关注 / 粉丝 counts live on the 朋友 tab (v1.3.0).
            Button { store.selectedTab = 1 } label: {
                statItem(value: douyin.followingCount.map(String.init) ?? "—", label: "关注")
            }
            .buttonStyle(.plain)
            Button { store.selectedTab = 1 } label: {
                statItem(value: douyin.fansCount.map(String.init) ?? "—", label: "粉丝")
            }
            .buttonStyle(.plain)
            statItem(value: "\(works.count)", label: "作品")
            statItem(value: Format.compactNumber(works.reduce(0) { $0 + $1.likeCount }), label: "获赞")
        }
        Text("来源：关注/粉丝为官方同步总数（接口未返回总数显示「—」，不用列表条数冒充）；作品为已同步授权作品数；获赞为已同步作品官方点赞合计。本地点赞不计入获赞。")
            .font(.caption2).foregroundStyle(LDTheme.textSecondary)
            .multilineTextAlignment(.center).padding(.horizontal, 10)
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
        VStack(spacing: 10) {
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
                    Button("退出", role: .destructive) { showLogoutConfirm = true }
                        .buttonStyle(.ldSecondary(tint: LDTheme.accentPink))
                } else if douyin.needsReauthorization {
                    Button {
                        douyin.reauthorize()
                    } label: {
                        Label("重新授权登录", systemImage: "person.badge.key.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.ldPrimary)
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
            if !douyin.isConfigured && !douyin.isLoggedIn {
                Text("尚未配置开放平台凭证，暂时无法登录：请到「设置 → 抖音授权」按指引申请 client_key 并在本机配置。轻抖不提供 Cookie/密码代登录。")
                    .font(.caption).foregroundStyle(LDTheme.warning)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            accountSwitcher
        }
        .padding(.horizontal, 14)
        .confirmationDialog("退出抖音授权？", isPresented: $showLogoutConfirm,
                            titleVisibility: .visible) {
            Button("仅退出，保留本地数据") { logout(clearLocalData: false) }
            Button("退出并清除该账号本地数据", role: .destructive) {
                logout(clearLocalData: true)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("仅退出：清除本机授权凭证，保留该账号的本地作品/喜欢/草稿，重新授权后可继续使用。退出并清除：同时删除该账号本地数据，不可恢复。两者都只是本机退出，不宣称已在抖音服务端撤销授权。")
        }
    }

    private func logout(clearLocalData: Bool) {
        let namespace = douyin.openID
        douyin.logout(clearAccountData: clearLocalData)
        if clearLocalData && !namespace.isEmpty {
            store.clearAccountData(namespace: namespace)
        }
        store.switchAccount(namespace: "guest")
        store.notify(title: "已退出抖音授权",
                     body: clearLocalData
                        ? "本机凭证与该账号本地数据已清除。"
                        : "本机凭证已清除，本地数据已保留，重新授权后可继续使用。")
    }

    /// Multi-account switcher: current account, other authorized accounts,
    /// entries needing re-authorization, and add-account entry.
    private var accountSwitcher: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("抖音账号", systemImage: "person.2").font(.subheadline.bold())
                    .foregroundStyle(LDTheme.textPrimary)
                Spacer()
                Button {
                    douyin.addAccount()
                } label: {
                    Label("添加账号", systemImage: "plus.circle")
                        .font(.caption.weight(.semibold))
                }
            }
            if douyin.accounts.isEmpty {
                Text("暂无已授权账号。添加账号走官方 OAuth，每账号数据隔离。")
                    .font(.caption).foregroundStyle(LDTheme.textSecondary)
            }
            ForEach(douyin.accounts) { account in
                HStack(spacing: 10) {
                    AvatarView(urlString: account.avatarURL,
                               name: account.displayName, size: 36)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(account.displayName).font(.subheadline)
                            .foregroundStyle(LDTheme.textPrimary).lineLimit(1)
                        Text("授权 ID（非抖音号）：\(account.maskedAuthorizationID)"
                             + (account.isCurrent ? " · 当前账号"
                                : (account.isAuthorized ? "" : " · 需重新授权"))
                             + (account.lastSync.map { " · 最后同步 \(Format.date($0))" } ?? ""))
                            .font(.caption2).foregroundStyle(LDTheme.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    if account.isCurrent {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(LDTheme.success)
                    } else if account.isAuthorized {
                        Button("切换") {
                            if douyin.switchAccount(openID: account.openID) {
                                store.switchAccount(namespace: account.openID)
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.ldSecondary(compact: true))
                    } else {
                        Button("重新授权") { douyin.reauthorize() }
                            .font(.caption.weight(.semibold))
                            .buttonStyle(.ldSecondary(compact: true))
                    }
                }
            }
        }
        .padding(12)
        .ldCard(radius: 16)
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
            dataRow(title: "个人资料", state: douyin.profile != nil ? "最近同步" : (douyin.isLoggedIn ? "待同步" : "未授权"),
                    note: "来源：官方接口 · 需登录授权 user_info · 授权 ID 非抖音号")
            dataRow(title: "作品与统计（30 天离线）", state: works.isEmpty ? "暂无数据" : "最近同步 \(works.count) 条",
                    note: "来源：官方接口 · 需授权 video.list（审核）· 同步失败保留旧作品")
            dataRow(title: "关注 / 粉丝", state: douyin.followingCount != nil ? "最近同步" : "未开通或未同步",
                    note: "来源：官方接口 · 需授权 following/fans.list（审核）· 无总数显示「—」")
            dataRow(title: "推荐流 / 私信 / 评论发布", state: "官方未开放",
                    note: "来源：无官方接口 · 登录也不能解锁 · 只提供本地草稿")
            dataRow(title: "喜欢 / 收藏 / 历史 / 草稿",
                    state: "本地数据 · 喜欢 \(likedCountExcludingDemo) · 收藏 \(favoriteCountExcludingDemo)（不含示例）",
                    note: "来源：本机数据 · 不与抖音同步 · 官方计数与本地互动分开标注")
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

    private func dataRow(title: String, state: String, note: String = "") -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.subheadline).foregroundStyle(LDTheme.textPrimary)
                Spacer()
                Text(state).font(.caption).foregroundStyle(LDTheme.textSecondary)
                    .padding(.horizontal, 8).padding(.vertical, 3).ldChip()
            }
            if !note.isEmpty {
                Text(note).font(.caption2).foregroundStyle(LDTheme.textTertiary)
            }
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
        let result = await douyin.syncAll()
        let applied = store.applyDouyinSync(result, currentOpenID: douyin.openID)
        douyin.consumeSyncResult(id: result.id)
        syncMessage = result.summaryText
        if applied {
            store.notify(title: "抖音数据同步完成",
                         body: "作品 \(result.videos.count) 条已更新（离线统计）。")
        } else if !result.videosSucceeded {
            store.notify(title: "抖音作品同步未完成",
                         body: "已保留旧作品，未清空。\(result.videosError ?? "")")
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
                    if !cap.source.isEmpty {
                        Text("来源/真实性：\(cap.source)").font(.caption2)
                            .foregroundStyle(LDTheme.textTertiary)
                    }
                    if !cap.requirement.isEmpty {
                        Text("需登录/需授权：\(cap.requirement)").font(.caption2)
                            .foregroundStyle(LDTheme.textTertiary)
                    }
                    if !cap.limitation.isEmpty {
                        Text("限制：\(cap.limitation)").font(.caption2)
                            .foregroundStyle(LDTheme.textTertiary)
                    }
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
