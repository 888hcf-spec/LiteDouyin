import SwiftUI
import PhotosUI
import AVFoundation
import UIKit

/// Publish flow: pick a video, preview, trim-export, cover frame, title /
/// tags / location, save draft, export/share. Official Douyin publishing
/// needs the video.create.bind capability + review — labelled honestly.
struct PublishView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    @State private var pickerItem: PhotosPickerItem?
    @State private var pickedURL: URL?
    @State private var title = ""
    @State private var caption = ""
    @State private var tagsText = ""
    @State private var location = ""
    @State private var duration: Double = 0
    @State private var trimStart: Double = 0
    @State private var trimEnd: Double = 0
    @State private var coverImage: UIImage?
    @State private var coverAt: Double = 0.5
    @State private var status = ""
    @State private var isExporting = false
    @StateObject private var player = PlayerController()

    var body: some View {
        NavigationStack {
            Form {
                Section("视频") {
                    PhotosPicker(selection: $pickerItem, matching: .videos) {
                        Label(pickedURL == nil ? "从相册选择视频" : "更换视频",
                              systemImage: "video.badge.plus")
                    }
                    if pickedURL != nil {
                        ZStack {
                            LDTheme.videoBackground
                            PlayerLayerView(player: player.player)
                        }
                        .aspectRatio(9.0 / 16.0, contentMode: .fit)
                        .frame(maxHeight: 360)
                        .clipShape(RoundedRectangle(cornerRadius: LDTheme.cornerRadiusCard,
                                                    style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: LDTheme.cornerRadiusCard,
                                                  style: .continuous)
                            .strokeBorder(LDTheme.separator, lineWidth: 0.75))
                        .onTapGesture { player.toggle() }
                        Text("时长 \(Format.duration(duration)) · 点画面播放/暂停")
                            .font(.caption).foregroundStyle(LDTheme.textSecondary)
                    }
                }
                if pickedURL != nil {
                    Section("基础剪辑（导出时生效）") {
                        HStack {
                            Text("开始 \(Format.duration(trimStart))").font(.caption)
                            Slider(value: $trimStart, in: 0...max(duration, 0.1))
                        }
                        HStack {
                            Text("结束 \(Format.duration(trimEnd))").font(.caption)
                            Slider(value: $trimEnd, in: 0...max(duration, 0.1))
                        }
                        HStack {
                            Text("封面帧 \(Format.duration(coverAt))").font(.caption)
                            Slider(value: $coverAt, in: 0...max(duration, 0.1))
                            Button("提取") { Task { await extractCover() } }
                                .font(.caption)
                        }
                        if let coverImage {
                            Image(uiImage: coverImage)
                                .resizable().scaledToFit().frame(maxHeight: 160)
                                .clipShape(RoundedRectangle(cornerRadius: LDTheme.cornerRadiusSmall,
                                                            style: .continuous))
                        }
                    }
                }
                Section("文案") {
                    TextField("标题", text: $title)
                    TextField("描述", text: $caption, axis: .vertical).lineLimit(2...4)
                    TextField("话题（空格分隔，如 日常 旅行）", text: $tagsText)
                    TextField("位置（可选）", text: $location)
                }
                Section {
                    Button {
                        Task { await saveDraft() }
                    } label: {
                        Label(isExporting ? "处理中…" : "保存到草稿箱并加入本地库",
                              systemImage: "tray.and.arrow.down.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.ldPrimary)
                    .disabled(pickedURL == nil || isExporting)
                    if let pickedURL {
                        ShareLink(item: pickedURL) {
                            Label("导出 / 分享原视频", systemImage: "square.and.arrow.up")
                        }
                    }
                    if !status.isEmpty {
                        Text(status).font(.caption).foregroundStyle(LDTheme.textSecondary)
                    }
                }
                Section("发布到抖音") {
                    Text("官方发布需开放平台 video.create.bind 等能力并通过审核。未开通前，轻抖不会假装发布：请保存草稿后导出，在抖音 App 内手动发布。能力开通后可在此接入。")
                        .font(.caption).foregroundStyle(LDTheme.textSecondary)
                }
            }
            .ldListPage()
            .navigationTitle("发布")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onChange(of: pickerItem) { _, item in
                guard let item else { return }
                Task { await loadPicked(item) }
            }
            .onDisappear { player.pause() }
        }
        .ldPage()
    }

    private func loadPicked(_ item: PhotosPickerItem) async {
        guard let movie = try? await item.loadTransferable(type: ImportedMovie.self) else {
            status = "视频读取失败，请换一个视频重试。"
            return
        }
        pickedURL = movie.url
        let asset = AVURLAsset(url: movie.url)
        if let d = try? await asset.load(.duration) {
            duration = CMTimeGetSeconds(d)
            trimStart = 0
            trimEnd = duration
            coverAt = min(0.5, duration)
        }
        player.load(videoID: "publish-preview", url: movie.url)
        await extractCover()
    }

    private func extractCover() async {
        guard let pickedURL else { return }
        let asset = AVURLAsset(url: pickedURL)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 720, height: 1280)
        if let cg = try? await generator.image(
            at: CMTime(seconds: coverAt, preferredTimescale: 600)).image {
            coverImage = UIImage(cgImage: cg)
        }
    }

    private func saveDraft() async {
        guard let pickedURL else { return }
        isExporting = true
        defer { isExporting = false }
        var sourceURL = pickedURL
        // Trim export when the user actually trimmed.
        if duration > 0, trimEnd > trimStart, trimStart > 0.05 || trimEnd < duration - 0.05 {
            if let trimmed = await VideoExporter.export(
                source: pickedURL, preset: AVAssetExportPresetHighestQuality,
                start: trimStart, end: trimEnd, fileExtension: "mp4") {
                sourceURL = trimmed
                status = "已按 \(Format.duration(trimStart))–\(Format.duration(trimEnd)) 裁剪导出。"
            } else {
                status = "裁剪导出失败，已保存原视频。"
            }
        }
        let tags = tagsText.split(separator: " ").map(String.init)
        let finalTitle = title.isEmpty ? "未命名作品" : title
        guard let video = await store.importLocalVideo(
            from: sourceURL, title: finalTitle, caption: caption, tags: tags) else {
            status = "保存失败，请重试。"
            return
        }
        store.addDraft(Draft(kind: .publish, title: finalTitle, body: caption,
                             tags: tags, location: location, videoID: video.id,
                             localFileName: video.localFileName,
                             note: "官方发布未开通前，请导出后在抖音 App 手动发布。"))
        status = "已保存草稿并加入本地库，可在首页「本地」频道播放。"
        store.notify(title: "发布草稿已保存", body: finalTitle)
    }
}

/// Shared AVAssetExportSession helper (trim / compress / audio).
enum VideoExporter {
    static func export(source: URL, preset: String,
                       start: Double? = nil, end: Double? = nil,
                       fileExtension: String) async -> URL? {
        let asset = AVURLAsset(url: source)
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            return nil
        }
        let out = AppStore.exportsURL
            .appendingPathComponent(UUID().uuidString + "." + fileExtension)
        session.outputURL = out
        session.outputFileType = fileExtension == "m4a" ? .m4a : .mp4
        session.shouldOptimizeForNetworkUse = true
        if let start, let end, end > start {
            session.timeRange = CMTimeRange(
                start: CMTime(seconds: start, preferredTimescale: 600),
                end: CMTime(seconds: end, preferredTimescale: 600))
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { continuation.resume() }
        }
        return session.status == .completed ? out : nil
    }
}
