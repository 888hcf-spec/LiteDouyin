import SwiftUI
import UIKit

/// Four-tab root (v1.3.0): 首页 / 朋友 / 消息 / 我的. Search and the
/// Agent are no longer tabs — Search presents as a sheet and the Agent
/// as a full-screen cover over the current page (`store.showSearch` /
/// `store.showAgent`), opened from the Feed/Friends top bars, the
/// sidebar, the toolbox and the Messages page. Publishing lives on the
/// feed as a floating glass button so the tab bar stays minimal.
///
/// The tab bar is custom (not TabView) on purpose: iOS covers the system
/// tab bar with the keyboard, which made tab switching impossible while
/// typing (iPhone 13 real-device report). Here the floating glass
/// capsule lives in a bottom `safeAreaInset`, so when the keyboard
/// rises the bar rides directly above the keyboard — always visible and
/// tappable — and the page content shrinks above it. No view ignores
/// the keyboard safe area. When the keyboard dismisses, the bar returns
/// to its normal position above the home indicator.
///
/// All four pages stay mounted (opacity + hit-testing toggled) so scroll
/// position, composer text and player state survive tab switches; pages
/// observe `store.selectedTab` to pause playback / drop focus when
/// hidden, and switching tabs resigns first responder here so a hidden
/// page never keeps the keyboard up.
struct RootView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var douyin: DouyinManager

    /// Bottom tab titles by index: 0 首页 / 1 朋友 / 2 消息 / 3 我的.
    static let tabTitles = ["首页", "朋友", "消息", "我的"]

    private struct TabItem: Identifiable {
        let id: Int
        let title: String
        let icon: String
        let selectedIcon: String
    }

    private let tabs = [
        TabItem(id: 0, title: RootView.tabTitles[0],
                icon: "play.rectangle", selectedIcon: "play.rectangle.fill"),
        TabItem(id: 1, title: RootView.tabTitles[1],
                icon: "person.2", selectedIcon: "person.2.fill"),
        TabItem(id: 2, title: RootView.tabTitles[2],
                icon: "message", selectedIcon: "message.fill"),
        TabItem(id: 3, title: RootView.tabTitles[3],
                icon: "person.crop.circle", selectedIcon: "person.crop.circle.fill")
    ]

    /// Floating capsule height (buttons + capsule padding), excluding
    /// the outer margins and the home-indicator safe area, which the
    /// safeAreaInset container adds automatically.
    static let tabBarHeight: CGFloat = 58

    @Namespace private var tabPill

    var body: some View {
        ZStack {
            // Page background follows 跟随系统 / 浅色 / 深色 via LDTheme;
            // the feed's immersive video area stays dark on top of it.
            LDTheme.background.ignoresSafeArea()
            page(0) { FeedView() }
            page(1) { FriendsView() }
            page(2) { MessagesView() }
            page(3) { ProfileView() }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { tabBar }
        // Left drawer + scrim above pages and tab bar; layout underneath
        // never shifts, closing restores the exact previous state.
        .overlay { SidebarView() }
        .sheet(isPresented: $store.showSearch) {
            SearchView().presentationDragIndicator(.visible)
        }
        .fullScreenCover(isPresented: $store.showAgent) { AgentView() }
        .tint(LDTheme.accentCyan)
        // Stored preference (Settings「外观」), or the -appearance launch
        // override for CI screenshots/debug. Switching is immediate.
        .preferredColorScheme(
            LDAppearance.effectiveColorScheme(storedRaw: store.appearanceRaw))
        .onChange(of: store.selectedTab) { _, _ in resignKeyboard() }
        .onChange(of: store.sidebarOpen) { _, open in
            if open { resignKeyboard() }
        }
        .onChange(of: store.showAgent) { _, open in
            if open { resignKeyboard() }
        }
        .onAppear {
            syncAccountNamespace()
            applyPendingSyncResult()
        }
        .onChange(of: douyin.openID) { _, _ in syncAccountNamespace() }
        .onChange(of: douyin.loginState) { _, _ in syncAccountNamespace() }
        // Login / re-authorize / account switch finish inside
        // DouyinManager, which publishes the structured sync result;
        // RootView is the orchestrator that lands it in AppStore.
        .onChange(of: douyin.pendingSyncResult?.id) { _, _ in
            applyPendingSyncResult()
        }
    }

    @ViewBuilder
    private func page<Content: View>(_ tab: Int,
                                     @ViewBuilder content: () -> Content) -> some View {
        let active = store.selectedTab == tab
        content()
            .opacity(active ? 1 : 0)
            .allowsHitTesting(active)
            .accessibilityHidden(!active)
            .zIndex(active ? 1 : 0)
            .animation(.easeInOut(duration: 0.2), value: store.selectedTab)
    }

    /// Floating glass capsule tab bar: native Liquid Glass on iOS 26+
    /// (`glassCapsule` / `GlassGroup` in Glass.swift), system material
    /// below. The selected tab gets a sliding pill behind icon + label.
    private var tabBar: some View {
        GlassGroup {
            HStack(spacing: 2) {
                ForEach(tabs) { tab in
                    tabButton(tab)
                }
            }
            .padding(4)
            .glassCapsule()
            .shadow(color: Color.black.opacity(0.14), radius: 16, y: 6)
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 8)
    }

    private func tabButton(_ tab: TabItem) -> some View {
        let selected = store.selectedTab == tab.id
        return Button {
            guard store.selectedTab != tab.id else { return }
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                store.selectedTab = tab.id
            }
        } label: {
            VStack(spacing: 2) {
                Image(systemName: selected ? tab.selectedIcon : tab.icon)
                    .font(.system(size: 20, weight: selected ? .semibold : .regular))
                    .overlay(alignment: .topTrailing) {
                        if tab.id == 2 && store.unreadCount > 0 {
                            Text("\(min(store.unreadCount, 99))")
                                .font(.caption2.bold()).foregroundStyle(LDTheme.textOnVideo)
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(LDTheme.accentPink, in: Capsule())
                                .offset(x: 14, y: -6)
                        }
                    }
                Text(tab.title)
                    .font(.caption2.weight(selected ? .semibold : .regular))
            }
            .foregroundStyle(selected ? LDTheme.textPrimary : LDTheme.textSecondary)
            .frame(maxWidth: .infinity)
            .frame(height: Self.tabBarHeight - 8)
            .background {
                if selected {
                    Capsule()
                        .fill(LDTheme.textPrimary.opacity(0.10))
                        .matchedGeometryEffect(id: "tabPill", in: tabPill)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title)
        .accessibilityValue(tab.id == 2 && store.unreadCount > 0
                            ? "\(store.unreadCount) 条未读" : "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func resignKeyboard() {
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder),
            to: nil, from: nil, for: nil)
    }

    /// Local data isolation: logged-in account data lives in its own
    /// namespace file; logged out uses the guest namespace.
    private func syncAccountNamespace() {
        let target = douyin.isLoggedIn && !douyin.openID.isEmpty ? douyin.openID : "guest"
        store.switchAccount(namespace: target)
    }

    /// Apply the manager's pending sync result: switch to that account's
    /// namespace first, then replace works only if the works section
    /// succeeded (a failed fetch keeps the old library). Stale results
    /// (account no longer active) are consumed and dropped.
    private func applyPendingSyncResult() {
        guard let result = douyin.pendingSyncResult else { return }
        if douyin.isLoggedIn && result.accountID == douyin.openID {
            store.applyDouyinSync(result, currentOpenID: douyin.openID)
        }
        douyin.consumeSyncResult(id: result.id)
    }
}

/// Shared cover thumbnail: local file, remote URL, or a calm placeholder.
struct CoverView: View {
    @EnvironmentObject var store: AppStore
    var video: VideoItem
    /// True inside the immersive feed, where the placeholder stays dark
    /// with white text in both modes; elsewhere it follows the theme.
    var immersive: Bool = false
    var body: some View {
        ZStack {
            if immersive {
                LinearGradient(colors: [LDTheme.accentDeep.opacity(0.55),
                                        Color.black.opacity(0.85)],
                               startPoint: .top, endPoint: .bottom)
            } else {
                LinearGradient(colors: [LDTheme.surfaceElevated, LDTheme.background],
                               startPoint: .top, endPoint: .bottom)
            }
            if let local = store.coverFileURL(for: video),
               let image = UIImage(contentsOfFile: local.path) {
                Image(uiImage: image).resizable().scaledToFill()
            } else if !video.coverURL.isEmpty, let url = URL(string: video.coverURL) {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        Image(systemName: "play.circle")
                            .font(.largeTitle)
                            .foregroundStyle(immersive ? LDTheme.textOnVideoSecondary
                                                       : LDTheme.textTertiary)
                    }
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: video.isPlayable ? "play.circle" : "photo")
                        .font(.largeTitle)
                        .foregroundStyle(immersive ? LDTheme.textOnVideoSecondary
                                                   : LDTheme.textTertiary)
                    Text(video.title).font(.caption)
                        .foregroundStyle(immersive ? LDTheme.textOnVideoSecondary
                                                   : LDTheme.textSecondary)
                        .multilineTextAlignment(.center).padding(.horizontal, 12)
                }
            }
        }
        .clipped()
    }
}

struct AvatarView: View {
    var urlString: String = ""
    var name: String = ""
    var size: CGFloat = 44
    /// True on the immersive feed rail (white ring over video).
    var immersive: Bool = false
    var body: some View {
        Group {
            if !urlString.isEmpty, let url = URL(string: urlString) {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else { placeholder }
                }
            } else { placeholder }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(immersive ? Color.white.opacity(0.6)
                                                 : LDTheme.separator,
                                       lineWidth: 1))
    }
    private var placeholder: some View {
        ZStack {
            Circle().fill(immersive ? Color.black.opacity(0.35)
                                    : LDTheme.surfaceElevated)
            Text(String(name.prefix(1)).isEmpty ? "轻" : String(name.prefix(1)))
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(immersive ? LDTheme.textOnVideo : LDTheme.textPrimary)
        }
    }
}
