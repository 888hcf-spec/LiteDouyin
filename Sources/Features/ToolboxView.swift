import SwiftUI
import AVFoundation
import UIKit

/// Local video toolbox: extract audio, compress, keyframes, metadata,
/// AI summary entry. Only processes the user's own local videos.
struct ToolboxView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    @State private var selected: VideoItem?
    @State private var status = ""
    @State private var exportedURL: URL?
    @State private var keyframes: [UIImage] = []
    @State private var metadataText = ""
    @State private var isWorking = false

    var locals: [VideoItem] { store.videos.filter { $0.source == .local } }

    var body: some View {
        NavigationStack {
            List {
                Section("选择本地视频") {
                    if locals.isEmpty {
                        Text("本地还没有视频。先在发布页导入，或在首页添加。")
                            .font(.caption).foregroundStyle(LDTheme.textSecondary)
                    }
                    ForEach(locals) { video in
                        Button {
                            selected = video
                            exportedURL = nil
                            keyframes = []
                            metadataText = ""
                            status = ""
                        } label: {
                            HStack(spacing: 12) {
                                CoverView(video: video)
                                    .frame(width: 44, height: 58)
                                    .clipShape(RoundedRectangle(cornerRadius: LDTheme.cornerRadiusSmall,
                                                                style: .continuous))
                                VStack(alignment: .leading) {
                                    Text(video.title).foregroundStyle(LDTheme.textPrimary).lineLimit(1)
                                    Text("时长 \(Format.duration(video.durationSeconds))")
                                        .font(.caption).foregroundStyle(LDTheme.textSecondary)
                                }
                                Spacer()
                                if selected?.id == video.id {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(LDTheme.accentCyan)
                                }
                            }
                        }
                    }
                }
                if let selected {
                    Section("工具（仅处理你自己的视频）") {
                        toolButton("提取音频（m4a）", icon: "waveform") {
                            await runExport(preset: AVAssetExportPresetAppleM4A, ext: "m4a",
                                            label: "音频已提取")
                        }
                        toolButton("压缩导出（中等画质）", icon: "arrow.down.right.and.arrow.up.left") {
                            await runExport(preset: AVAssetExportPresetMediumQuality, ext: "mp4",
                                            label: "压缩完成")
                        }
                        toolButton("提取关键帧", icon: "photo.on.rectangle.angled") {
                            await extractKeyframes(selected)
                        }
                        toolButton("查看元数据", icon: "info.circle") {
                            await loadMetadata(selected)
                        }
                        Button {
                            // Agent is a full-screen cover now (v1.3.0),
                            // not tab 2 （消息）. Dismiss this sheet first,
                            // then present, so the two presentations do
                            // not collide.
                            dismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                store.showAgent = true
                            }
                        } label: {
                            Label("AI 总结这个视频（去 Agent）", systemImage: "sparkles")
                        }
                    }
                    if !status.isEmpty {
                        Section { Text(status).font(.caption).foregroundStyle(LDTheme.textSecondary) }
                    }
                    if let exportedURL {
                        Section {
                            ShareLink(item: exportedURL) {
                                Label("分享 / 保存导出文件", systemImage: "square.and.arrow.up")
                            }
                        }
                    }
                    if !keyframes.isEmpty {
                        Section("关键帧") {
                            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()),
                                                GridItem(.flexible())], spacing: 6) {
                                ForEach(Array(keyframes.enumerated()), id: \.offset) { _, image in
                                    Image(uiImage: image).resizable().scaledToFill()
                                        .frame(height: 110)
                                        .clipShape(RoundedRectangle(cornerRadius: LDTheme.cornerRadiusSmall,
                                                                    style: .continuous))
                                }
                            }
                        }
                    }
                    if !metadataText.isEmpty {
                        Section("元数据") {
                            Text(metadataText).font(.caption.monospaced())
                                .foregroundStyle(LDTheme.textSecondary)
                        }
                    }
                }
            }
            .ldListPage()
            .navigationTitle("视频工具箱")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .ldPage()
    }

    private func toolButton(_ title: String, icon: String,
                            action: @escaping () async -> Void) -> some View {
        Button {
            Task { await action() }
        } label: {
            Label(isWorking ? "处理中…" : title, systemImage: icon)
                .foregroundStyle(LDTheme.textPrimary)
        }
        .disabled(isWorking)
    }

    private func runExport(preset: String, ext: String, label: String) async {
        guard let selected, let source = store.localFileURL(for: selected) else { return }
        isWorking = true
        defer { isWorking = false }
        if let out = await VideoExporter.export(source: source, preset: preset, fileExtension: ext) {
            exportedURL = out
            let size = (try? FileManager.default.attributesOfItem(atPath: out.path)[.size] as? NSNumber)?.intValue ?? 0
            status = "\(label)：\(out.lastPathComponent)（\(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))）"
            store.notify(title: "工具箱导出完成", body: status)
        } else {
            status = "导出失败，该视频可能不支持此操作。"
        }
    }

    private func extractKeyframes(_ video: VideoItem) async {
        guard let source = store.localFileURL(for: video) else { return }
        isWorking = true
        defer { isWorking = false }
        let asset = AVURLAsset(url: source)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 480, height: 854)
        let duration = video.durationSeconds > 0 ? video.durationSeconds : 10
        var images: [UIImage] = []
        for fraction in [0.1, 0.35, 0.6, 0.85] {
            let time = CMTime(seconds: duration * fraction, preferredTimescale: 600)
            if let cg = try? await generator.image(at: time).image {
                images.append(UIImage(cgImage: cg))
            }
        }
        keyframes = images
        status = images.isEmpty ? "关键帧提取失败。" : "已提取 \(images.count) 张关键帧。"
    }

    private func loadMetadata(_ video: VideoItem) async {
        guard let source = store.localFileURL(for: video) else { return }
        let asset = AVURLAsset(url: source)
        var lines: [String] = []
        if let duration = try? await asset.load(.duration) {
            lines.append("时长：\(Format.duration(CMTimeGetSeconds(duration)))")
        }
        if let tracks = try? await asset.load(.tracks) {
            for track in tracks {
                let size = (try? await track.load(.naturalSize)) ?? .zero
                lines.append("轨道 \(track.mediaType.rawValue)：\(Int(size.width))×\(Int(size.height))")
            }
        }
        if let attrs = try? FileManager.default.attributesOfItem(atPath: source.path),
           let size = attrs[.size] as? NSNumber {
            lines.append("文件大小：\(ByteCountFormatter.string(fromByteCount: size.int64Value, countStyle: .file))")
        }
        lines.append("来源：\(video.source.label)")
        metadataText = lines.joined(separator: "\n")
    }
}
