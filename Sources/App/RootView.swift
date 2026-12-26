import SwiftUI
import UIKit

/// Four-tab root: 首页 / 搜索 / Agent / 我的. Publishing lives on the feed
/// as a floating glass button so the tab bar stays minimal.
///
/// The tab bar is custom (not TabView) on purpose: iOS covers the system
/// tab bar with the keyboard, which made tab switching impossible while
/// typing in Agent (iPhone 13 real-device report). Here the bar lives in
/// a bottom `safeAreaInset`, so when the keyboard rises the bar rides
/// directly above the keyboard — always visible and tappable — and the
/// page content (including the Agent composer) shrinks above it. No view
/// ignores the keyboard safe area. When the keyboard dismisses, the bar
/// returns to its normal position above the home indicator.
///
/// All four pages stay mounted (opacity + hit-testing toggled) so scroll
/// position, composer text and player state survive tab switches; pages
/// observe `store.selectedTab` to pause playback / drop focus when hidden.
struct RootView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var douyin: DouyinManager

    private struct TabItem: Identifiable {
        let id: Int
        let title: String
        let icon: String
    }

    private let tabs = [
        TabItem(id: 0, title: "首页", icon: "play.rectangle.fill"),
        TabItem(id: 1, title: "搜索", icon: "magnifyingglass"),
        TabItem(id: 2, title: "Agent", icon: "sparkles"),
        TabItem(id: 3, title: "我的", icon: "person.crop.circle.fill")
    ]

    /// Tab bar content height (excluding the home-indicator safe area,
    /// which the safeAreaInset container adds automatically).
    static let tabBarHeight: CGFloat = 56

    var body: some View {
        ZStack {
            // Page background follows 跟随系统 / 浅色 / 深色 via LDTheme;
            // the feed's immersive video area stays dark on top of it.
            LDTheme.background.ignoresSafeArea()
            page(0) { FeedView() }
            page(1) { SearchView() }
            page(2) { AgentView() }
            page(3) { ProfileView() }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { tabBar }
        .tint(LDTheme.accentCyan)
        // Stored preference (Settings「外观」), or the -appearance launch
        // override for CI screenshots/debug. Switching is immediate.
        .preferredColorScheme(
            LDAppearance.effectiveColorScheme(storedRaw: store.appearanceRaw))
        .onChange(of: store.selectedTab) { _, _ in
            UIApplication.shared.sendAction(
                #selector(UIResponder.resignFirstResponder),
                to: nil, from: nil, for: nil)
        }
        .onAppear { syncAccountNamespace() }
        .onChange(of: douyin.openID) { _, _ in syncAccountNamespace() }
        .onChange(of: douyin.loginState) { _, _ in syncAccountNamespace() }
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
    }

    private var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(tabs) { tab in
                Button {
                    guard store.selectedTab != tab.id else { return }
                    store.selectedTab = tab.id
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 21))
                            .overlay(alignment: .topTrailing) {
                                if tab.id == 3 && store.unreadCount > 0 {
                                    Text("\(min(store.unreadCount, 99))")
                                        .font(.caption2.bold()).foregroundStyle(LDTheme.textOnVideo)
                                        .padding(.horizontal, 5).padding(.vertical, 1)
                                        .background(LDTheme.accentPink, in: Capsule())
                                        .offset(x: 14, y: -6)
                                }
                            }
                        Text(tab.title).font(.caption2)
                    }
                    .foregroundStyle(store.selectedTab == tab.id
                                     ? LDTheme.textPrimary : LDTheme.textSecondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: Self.tabBarHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(store.selectedTab == tab.id ? .isSelected : [])
            }
        }
        .padding(.horizontal, 8)
        // Solid token background (no blur) so the bar matches the page
        // in both modes and stays crisp above the keyboard.
        .background(LDTheme.background)
        .overlay(alignment: .top) {
            Rectangle().fill(LDTheme.separator).frame(height: 0.5)
        }
    }

    /// Local data isolation: logged-in account data lives in its own
    /// namespace file; logged out uses the guest namespace.
    private func syncAccountNamespace() {
        let target = douyin.isLoggedIn && !douyin.openID.isEmpty ? douyin.openID : "guest"
        store.switchAccount(namespace: target)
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
