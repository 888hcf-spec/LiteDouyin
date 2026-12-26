import Foundation
import AVFoundation
import SwiftUI
import UIKit

/// AVPlayer wrapper: one shared player for the feed, auto-plays the current
/// page, loops, exposes progress and seek. Playback is always real media.
///
/// 缓存策略：只在内存里预创建相邻视频的 AVPlayerItem（最多 2 个），让
/// asset 解析与首段缓冲提前开始，滑动切换时直接复用；不把他人内容
/// 下载落盘。HLS 分段走系统 AVFoundation 缓存，本地文件直接读原文件，
/// 预加载 item 被淘汰或 stop() 时即释放。
@MainActor
final class PlayerController: ObservableObject {
    let player = AVPlayer()
    @Published var isPlaying = false
    @Published var isBuffering = false
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
    @Published var currentVideoID: String = ""
    @Published var loadError: String = ""

    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var timeControlObservation: NSKeyValueObservation?
    private var itemObservations: [NSKeyValueObservation] = []

    /// 预加载缓存：videoID -> item，preloadOrder 记录先后用于淘汰最旧的。
    private var preloadedItems: [String: AVPlayerItem] = [:]
    private var preloadOrder: [String] = []
    private let maxPreloadedCount = 2

    init() {
        player.actionAtItemEnd = .none
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] time in
            Task { @MainActor in
                guard let self else { return }
                self.currentTime = CMTimeGetSeconds(time)
                if let item = self.player.currentItem {
                    let d = CMTimeGetSeconds(item.duration)
                    if d.isFinite { self.duration = d }
                }
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.player.seek(to: .zero)
                self?.player.play()
            }
        }
        timeControlObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.refreshBuffering() }
        }
    }

    /// 预创建相邻视频的 item 放入内存缓存；重复预加载只刷新淘汰顺序。
    func preload(videoID: String, url: URL?) {
        guard let url, !videoID.isEmpty, videoID != currentVideoID else { return }
        if let existing = preloadedItems[videoID] {
            cacheItem(existing, for: videoID)
            return
        }
        cacheItem(makeItem(url: url), for: videoID)
    }

    func load(videoID: String, url: URL?) {
        guard currentVideoID != videoID else {
            if !isPlaying { play() }
            return
        }
        loadError = ""
        currentTime = 0
        duration = 0
        guard let url else {
            player.replaceCurrentItem(with: nil)
            currentVideoID = videoID
            isPlaying = false
            isBuffering = false
            return
        }
        // 命中预加载直接复用；未命中才新建。
        let item: AVPlayerItem
        if let cached = preloadedItems.removeValue(forKey: videoID) {
            preloadOrder.removeAll { $0 == videoID }
            item = cached
        } else {
            item = makeItem(url: url)
        }
        // 上一条放回缓存，滑回去时不用重新缓冲（失败的 item 不缓存）。
        if let oldItem = player.currentItem, !currentVideoID.isEmpty,
           currentVideoID != videoID, oldItem.status != .failed {
            oldItem.seek(to: .zero, completionHandler: nil)
            cacheItem(oldItem, for: currentVideoID)
        }
        currentVideoID = videoID
        observe(item: item)
        isBuffering = true
        player.replaceCurrentItem(with: item)
        play()
    }

    func play() {
        player.play()
        isPlaying = true
        refreshBuffering()
    }
    func pause() {
        player.pause()
        isPlaying = false
        isBuffering = false
    }
    func toggle() { isPlaying ? pause() : play() }

    func seek(to seconds: Double) {
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
        currentTime = seconds
    }
    func stop() {
        pause()
        player.replaceCurrentItem(with: nil)
        currentVideoID = ""
        preloadedItems.removeAll()
        preloadOrder.removeAll()
        itemObservations = []
    }

    // MARK: - Internals

    private func makeItem(url: URL) -> AVPlayerItem {
        let item = AVPlayerItem(url: url)
        // 前向缓冲 8 秒：切换后能较快起播，又不至于为滑走的视频囤太多流量。
        item.preferredForwardBufferDuration = 8
        // 允许预加载 item 在未播放时也用网络缓冲首段（仅内存，不落盘）。
        item.canUseNetworkResourcesForLiveStreamingWhilePaused = true
        return item
    }

    private func cacheItem(_ item: AVPlayerItem, for videoID: String) {
        preloadedItems[videoID] = item
        preloadOrder.removeAll { $0 == videoID }
        preloadOrder.append(videoID)
        while preloadOrder.count > maxPreloadedCount {
            let evicted = preloadOrder.removeFirst()
            preloadedItems.removeValue(forKey: evicted)
        }
    }

    private func observe(item: AVPlayerItem) {
        itemObservations = [
            item.observe(\.status, options: [.new]) { [weak self] item, _ in
                Task { @MainActor in
                    if item.status == .failed {
                        self?.loadError = item.error?.localizedDescription ?? "视频加载失败"
                        self?.isPlaying = false
                        self?.isBuffering = false
                    } else {
                        self?.refreshBuffering()
                    }
                }
            },
            item.observe(\.isPlaybackLikelyToKeepUp, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in self?.refreshBuffering() }
            },
            item.observe(\.loadedTimeRanges, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in self?.refreshBuffering() }
            }
        ]
    }

    /// isBuffering 只表示「想播但还没播起来」；用户暂停时不算缓冲中。
    private func refreshBuffering() {
        guard isPlaying, let item = player.currentItem, item.status != .failed else {
            isBuffering = false
            return
        }
        switch player.timeControlStatus {
        case .playing:
            isBuffering = false
        case .waitingToPlayAtSpecifiedRate:
            isBuffering = true
        case .paused:
            isBuffering = item.status != .readyToPlay || !item.isPlaybackLikelyToKeepUp
        @unknown default:
            isBuffering = false
        }
    }
}

struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer
    func makeUIView(context: Context) -> PlayerUIView {
        let view = PlayerUIView()
        view.playerLayer.player = player
        // Letterbox, never stretch/crop: portrait video fits the
        // container by height, landscape by width (iPhone 13 report).
        view.playerLayer.videoGravity = .resizeAspect
        view.backgroundColor = .black
        return view
    }
    func updateUIView(_ uiView: PlayerUIView, context: Context) {
        uiView.playerLayer.player = player
    }
}

final class PlayerUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
