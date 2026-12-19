import Foundation
import AVFoundation
import SwiftUI
import UIKit

/// AVPlayer wrapper: one shared player for the feed, auto-plays the current
/// page, loops, exposes progress and seek. Playback is always real media.
@MainActor
final class PlayerController: ObservableObject {
    let player = AVPlayer()
    @Published var isPlaying = false
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
    @Published var currentVideoID: String = ""
    @Published var loadError: String = ""

    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var statusObservation: NSKeyValueObservation?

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
    }

    func load(videoID: String, url: URL?) {
        guard currentVideoID != videoID else {
            if !isPlaying { play() }
            return
        }
        currentVideoID = videoID
        loadError = ""
        currentTime = 0
        duration = 0
        guard let url else {
            player.replaceCurrentItem(with: nil)
            isPlaying = false
            return
        }
        let item = AVPlayerItem(url: url)
        statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            Task { @MainActor in
                if item.status == .failed {
                    self?.loadError = item.error?.localizedDescription ?? "视频加载失败"
                    self?.isPlaying = false
                }
            }
        }
        player.replaceCurrentItem(with: item)
        play()
    }

    func play() {
        player.play()
        isPlaying = true
    }
    func pause() {
        player.pause()
        isPlaying = false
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
    }
}

struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer
    func makeUIView(context: Context) -> PlayerUIView {
        let view = PlayerUIView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspectFill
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
