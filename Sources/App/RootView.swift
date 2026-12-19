import SwiftUI
import UIKit

/// Four-tab root: 首页 / 搜索 / Agent / 我的. Publishing lives on the feed
/// as a floating glass button so the tab bar stays minimal.
struct RootView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var douyin: DouyinManager

    var body: some View {
        TabView(selection: $store.selectedTab) {
            FeedView()
                .tabItem { Label("首页", systemImage: "play.rectangle.fill") }
                .tag(0)
            SearchView()
                .tabItem { Label("搜索", systemImage: "magnifyingglass") }
                .tag(1)
            AgentView()
                .tabItem { Label("Agent", systemImage: "sparkles") }
                .tag(2)
            ProfileView()
                .tabItem { Label("我的", systemImage: "person.crop.circle.fill") }
                .tag(3)
                .badge(store.unreadCount)
        }
        // Switching tabs always drops the keyboard first, so it can
        // never linger over (or block) the tab bar / next page. No view
        // here ignores the safe area, so the tab bar stays reachable
        // while the keyboard is up.
        .onChange(of: store.selectedTab) { _, _ in
            UIApplication.shared.sendAction(
                #selector(UIResponder.resignFirstResponder),
                to: nil, from: nil, for: nil)
        }
        .onAppear { syncAccountNamespace() }
        .onChange(of: douyin.openID) { _, _ in syncAccountNamespace() }
        .onChange(of: douyin.loginState) { _, _ in syncAccountNamespace() }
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
    var body: some View {
        ZStack {
            LinearGradient(colors: [Theme.accentDeep.opacity(0.55), Color.black.opacity(0.85)],
                           startPoint: .top, endPoint: .bottom)
            if let local = store.coverFileURL(for: video),
               let image = UIImage(contentsOfFile: local.path) {
                Image(uiImage: image).resizable().scaledToFill()
            } else if !video.coverURL.isEmpty, let url = URL(string: video.coverURL) {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        Image(systemName: "play.circle")
                            .font(.largeTitle).foregroundStyle(.white.opacity(0.7))
                    }
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: video.isPlayable ? "play.circle" : "photo")
                        .font(.largeTitle).foregroundStyle(.white.opacity(0.7))
                    Text(video.title).font(.caption).foregroundStyle(.white.opacity(0.85))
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
        .overlay(Circle().strokeBorder(Color.white.opacity(0.6), lineWidth: 1))
    }
    private var placeholder: some View {
        ZStack {
            Circle().fill(Theme.accent.opacity(0.35))
            Text(String(name.prefix(1)).isEmpty ? "轻" : String(name.prefix(1)))
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(.primary)
        }
    }
}
