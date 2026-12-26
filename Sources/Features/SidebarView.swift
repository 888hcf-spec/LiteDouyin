import SwiftUI

/// Top-left hamburger button that opens the sidebar. On the immersive
/// feed it is a white-on-video glass circle; in navigation bars it is a
/// plain token-colored icon (the system bar provides its own glass on
/// iOS 26+). Used by Feed / Friends / Profile; Messages wires its own.
struct SidebarMenuButton: View {
    @EnvironmentObject var store: AppStore
    var onVideo: Bool = false

    var body: some View {
        Button { store.sidebarOpen = true } label: {
            if onVideo {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(LDTheme.textOnVideo)
                    .frame(width: 44, height: 44)
                    .glassCircle()
            } else {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(LDTheme.textPrimary)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("打开侧边栏")
    }
}

/// Search entry button: opens the RootView search sheet. Same two
/// styles as `SidebarMenuButton`.
struct SearchEntryButton: View {
    @EnvironmentObject var store: AppStore
    var onVideo: Bool = false

    var body: some View {
        Button { store.showSearch = true } label: {
            if onVideo {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(LDTheme.textOnVideo)
                    .frame(width: 44, height: 44)
                    .glassCircle()
            } else {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(LDTheme.textPrimary)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("搜索")
    }
}

/// Left sidebar drawer (v1.3.0), presented as a RootView overlay above
/// the pages and the tab bar. Opening/closing only slides the drawer
/// and fades the scrim — the layout underneath never shifts, and
/// closing (scrim tap, swipe left, close button, or picking an entry)
/// restores the exact previous state.
///
/// Every entry wires to an existing surface: Profile sections via
/// `store.profileSection` + tab 3, Publish/Toolbox/Settings sheets,
/// and the Agent cover via `store.showAgent`. Counts shown are the
/// real local/authorized numbers (demo samples excluded where the
/// profile excludes them); empty states are handled by the destination
/// pages themselves.
struct SidebarView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var douyin: DouyinManager
    @State private var showSettings = false
    @State private var showToolbox = false
    @State private var showPublish = false

    private var historyCount: Int {
        let ids = Set(store.videos.map { $0.id })
        return store.historyIDs.filter { ids.contains($0) }.count
    }

    var body: some View {
        GeometryReader { geo in
            let width = min(320, geo.size.width * 0.82)
            ZStack(alignment: .leading) {
                scrim
                drawer(width: width)
                    .offset(x: store.sidebarOpen ? 0 : -width - 24)
                    .allowsHitTesting(store.sidebarOpen)
                    .accessibilityHidden(!store.sidebarOpen)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .ignoresSafeArea()
        .animation(.spring(response: 0.38, dampingFraction: 0.88),
                   value: store.sidebarOpen)
        .sheet(isPresented: $showSettings) { SettingsView() }
        .sheet(isPresented: $showToolbox) { ToolboxView() }
        .sheet(isPresented: $showPublish) { PublishView() }
    }

    private var scrim: some View {
        Button { close() } label: {
            Color.black.opacity(store.sidebarOpen ? 0.38 : 0)
                .ignoresSafeArea()
        }
        .buttonStyle(.plain)
        .disabled(!store.sidebarOpen)
        .allowsHitTesting(store.sidebarOpen)
        .accessibilityLabel("关闭侧边栏")
        .accessibilityHidden(!store.sidebarOpen)
    }

    private func drawer(width: CGFloat) -> some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("轻抖").font(.headline)
                        .foregroundStyle(LDTheme.textPrimary)
                    Spacer()
                    Button { close() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(LDTheme.textPrimary)
                            .frame(width: 36, height: 36)
                            .glassCircle()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭侧边栏")
                }

                accountCard

                GlassGroup {
                    VStack(spacing: 2) {
                        entry(icon: "person.crop.circle.fill", title: "个人主页",
                              subtitle: "作品与账号数据") {
                            openProfile(section: 0)
                        }
                        entry(icon: "clock.arrow.circlepath", title: "浏览记录",
                              subtitle: "本地历史 \(historyCount) 条") {
                            openProfile(section: 3)
                        }
                        entry(icon: "star.fill", title: "收藏与喜欢",
                              subtitle: "收藏 \(store.favoriteCountExcludingDemo) · 喜欢 \(store.likedCountExcludingDemo)（不含示例）") {
                            openProfile(section: 2)
                        }
                        entry(icon: "tray.full.fill", title: "草稿箱",
                              subtitle: store.drafts.isEmpty
                                ? "暂无草稿" : "\(store.drafts.count) 条草稿",
                              badge: store.drafts.count) {
                            openProfile(section: 4)
                        }
                        entry(icon: "plus.square.fill", title: "创作工具",
                              subtitle: "发布 / 导入视频") {
                            presentAfterClose { showPublish = true }
                        }
                        entry(icon: "wrench.and.screwdriver.fill", title: "视频运营工具",
                              subtitle: "提取音频 · 压缩 · 关键帧") {
                            presentAfterClose { showToolbox = true }
                        }
                        entry(icon: "sparkles", title: "AI 助手",
                              subtitle: "小轻 Agent", tint: LDTheme.accentPink) {
                            presentAfterClose { store.showAgent = true }
                        }
                        entry(icon: "gearshape.fill", title: "设置",
                              subtitle: "外观 · 模型 · 抖音授权") {
                            presentAfterClose { showSettings = true }
                        }
                    }
                    .padding(6)
                    .glassRounded(radius: 20)
                }

                Text("抖音数据经官方授权同步；喜欢 / 收藏 / 历史 / 草稿为本机数据。")
                    .font(.caption2).foregroundStyle(LDTheme.textTertiary)
                    .padding(.horizontal, 4)
            }
            .padding(.horizontal, 16)
            .padding(.top, 56)
            .padding(.bottom, 40)
        }
        .frame(width: width)
        .frame(maxHeight: .infinity)
        .background {
            // Drawer surface stays a solid theme token for readability;
            // the controls inside use native Liquid Glass (Glass.swift).
            Rectangle().fill(LDTheme.background.opacity(0.96))
            .clipShape(UnevenRoundedRectangle(
                topLeadingRadius: 0, bottomLeadingRadius: 0,
                bottomTrailingRadius: 28, topTrailingRadius: 28,
                style: .continuous))
            .overlay(alignment: .trailing) {
                Rectangle().fill(LDTheme.separator).frame(width: 0.75)
            }
            .shadow(color: Color.black.opacity(0.18), radius: 24, x: 8)
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 16)
                .onEnded { value in
                    if value.translation.width < -50,
                       abs(value.translation.width) > abs(value.translation.height) {
                        close()
                    }
                })
    }

    private var accountCard: some View {
        Button { openProfile(section: 0) } label: {
            HStack(spacing: 12) {
                AvatarView(urlString: douyin.profile?.avatarURL ?? "",
                           name: douyin.profile?.nickname ?? "轻", size: 54)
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
                    Text("关注 \(douyin.followingCount.map(String.init) ?? "—") · 粉丝 \(douyin.fansCount.map(String.init) ?? "—")（官方同步）")
                        .font(.caption).foregroundStyle(LDTheme.textSecondary)
                    if douyin.isLoggedIn {
                        Text(douyin.maskedAuthorizationIDLabel)
                            .font(.caption2).foregroundStyle(LDTheme.textTertiary)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.bold()).foregroundStyle(LDTheme.textTertiary)
            }
            .padding(14)
            .glassRounded(radius: 20)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("个人账号，\(douyin.profile?.nickname ?? "未登录抖音")，\(douyin.loginState.label)")
    }

    private func entry(icon: String, title: String, subtitle: String,
                       badge: Int = 0, tint: Color = LDTheme.accentCyan,
                       action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 38, height: 38)
                    .glassCircle()
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.subheadline.weight(.semibold))
                        .foregroundStyle(LDTheme.textPrimary)
                    Text(subtitle).font(.caption)
                        .foregroundStyle(LDTheme.textSecondary)
                        .lineLimit(1)
                }
                Spacer()
                if badge > 0 {
                    Text("\(min(badge, 99))")
                        .font(.caption2.bold()).foregroundStyle(LDTheme.textOnVideo)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(LDTheme.accentPink, in: Capsule())
                }
                Image(systemName: "chevron.right")
                    .font(.caption2.bold()).foregroundStyle(LDTheme.textTertiary)
            }
            .padding(.horizontal, 8).padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private func close() {
        store.sidebarOpen = false
    }

    /// Switch to 我的 at the given section; the page is revealed as the
    /// drawer slides away.
    private func openProfile(section: Int) {
        store.profileSection = section
        store.selectedTab = 3
        close()
    }

    /// Sheets/covers present after the drawer has mostly slid away so
    /// the two animations do not fight.
    private func presentAfterClose(_ present: @escaping () -> Void) {
        close()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) { present() }
    }
}
