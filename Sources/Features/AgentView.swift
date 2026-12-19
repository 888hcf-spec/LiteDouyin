import SwiftUI
import PhotosUI
import Speech
import AVFoundation
import UniformTypeIdentifiers

/// Agent page: mascot on top center, liquid-glass status capsule, chat
/// stream, composer with attachment + voice, and task execution records.
struct AgentView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var agent: AgentEngine
    @EnvironmentObject var douyin: DouyinManager
    @State private var input = ""
    @State private var showTasks = false
    @State private var photoItem: PhotosPickerItem?
    @StateObject private var speech = SpeechInput()
    @State private var speechNote = ""

    private let suggestions = [
        "分析我最近十条作品的数据",
        "帮我把收藏整理成主题列表",
        "帮我总结这个视频",
        "帮我生成一条视频文案",
        "分析一下我的抖音账号"
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                mascotHeader
                chatList
                if agent.pendingAction != nil {
                    confirmationBar
                }
                composer
            }
            .navigationTitle("Agent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showTasks = true } label: {
                        Label("任务记录", systemImage: "list.bullet.rectangle")
                    }
                }
            }
            .sheet(isPresented: $showTasks) { TaskRecordsView() }
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task { await handleAttachment(item) }
            }
        }
    }

    private var mascotHeader: some View {
        VStack(spacing: 8) {
            MascotView(state: agent.state, size: 92)
            HStack(spacing: 7) {
                if agent.isRunning {
                    ProgressView().controlSize(.small)
                } else {
                    Circle().fill(agent.state == .failure ? Color.orange : Color.green)
                        .frame(width: 8, height: 8)
                }
                Text(agent.statusText).font(.subheadline.weight(.medium))
                Text("· \(store.selectedModel.provider.rawValue)")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .glassCapsule()
            if !agent.lastError.isEmpty {
                HStack(spacing: 8) {
                    Text(agent.lastError).font(.caption).foregroundStyle(.orange)
                        .lineLimit(2)
                    Button("重试") { agent.retryLast() }.font(.caption.bold())
                }
                .padding(.horizontal, 16)
            }
            if !speechNote.isEmpty {
                Text(speechNote).font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
            }
        }
        .padding(.top, 6).padding(.bottom, 8)
    }

    private var chatList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if store.chatMessages.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("我是小轻，你的视频运营 Agent。")
                                .font(.headline)
                            Text("配置模型后我会用 Tool Calling 自主选工具、多步骤规划；没配置时用本地工具。涉及发布/评论/私信的动作会先请你确认，官方未开放的功能我会如实说明。")
                                .font(.subheadline).foregroundStyle(.secondary)
                            ForEach(suggestions, id: \.self) { s in
                                Button(s) { agent.send(s) }
                                    .font(.subheadline)
                                    .padding(.horizontal, 12).padding(.vertical, 8)
                                    .glassCapsule()
                                    .foregroundStyle(.primary)
                            }
                        }
                        .padding(16)
                    }
                    ForEach(store.chatMessages) { msg in
                        HStack {
                            if msg.role == .user { Spacer(minLength: 48) }
                            Text(msg.text)
                                .font(.body)
                                .padding(.horizontal, 14).padding(.vertical, 10)
                                .background(msg.role == .user
                                            ? Theme.accent.opacity(0.22)
                                            : Color.primary.opacity(0.06),
                                            in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                                .textSelection(.enabled)
                            if msg.role != .user { Spacer(minLength: 48) }
                        }
                        .id(msg.id)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
            }
            .onChange(of: store.chatMessages.count) { _, _ in
                if let last = store.chatMessages.last {
                    withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
        }
    }

    private var confirmationBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "hand.raised.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("待确认动作").font(.subheadline.bold())
                Text(agent.pendingAction?.summary ?? "")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                Text("确认后只执行这一个已保存的动作一次。")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            Button("取消") { agent.cancelPending() }
                .buttonStyle(.bordered)
            Button("确认") { agent.confirmPending() }
                .buttonStyle(.borderedProminent)
        }
        .padding(12)
        .glassRounded(radius: 16)
        .padding(.horizontal, 14).padding(.bottom, 8)
    }

    private var composer: some View {
        HStack(spacing: 10) {
            PhotosPicker(selection: $photoItem, matching: .any(of: [.videos, .images])) {
                Image(systemName: "paperclip")
                    .font(.headline).padding(10).glassCircle()
                    .foregroundStyle(.primary)
            }
            .accessibilityLabel("添加附件")
            TextField("和 小轻 说点什么…", text: $input, axis: .vertical)
                .lineLimit(1...4)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .glassRounded(radius: 22)
            Button {
                toggleSpeech()
            } label: {
                Image(systemName: speech.isRecording ? "stop.circle.fill" : "mic.fill")
                    .font(.headline)
                    .foregroundStyle(speech.isRecording ? Color.red : Color.primary)
                    .padding(10).glassCircle()
            }
            .accessibilityLabel("语音输入")
            if agent.isRunning {
                Button { agent.isPaused ? agent.resumeRunning() : agent.pauseRunning() } label: {
                    Image(systemName: agent.isPaused ? "play.fill" : "pause.fill")
                        .foregroundStyle(.primary).padding(10).glassCircle()
                }
                .accessibilityLabel(agent.isPaused ? "恢复任务" : "暂停任务")
                Button { agent.cancelRunning() } label: {
                    Image(systemName: "stop.fill")
                        .foregroundStyle(.white).padding(11)
                        .background(Color.red, in: Circle())
                }
                .accessibilityLabel("停止任务")
            } else {
                Button {
                    let text = input
                    input = ""
                    agent.send(text)
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.headline.bold()).foregroundStyle(.white)
                        .padding(11)
                        .background(input.trimmingCharacters(in: .whitespaces).isEmpty
                                    ? Color.secondary : Theme.accent, in: Circle())
                }
                .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityLabel("发送")
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    private func toggleSpeech() {
        if speech.isRecording {
            speech.stop()
            return
        }
        speech.start { text in
            input = text
        } onError: { message in
            speechNote = message
        }
    }

    private func handleAttachment(_ item: PhotosPickerItem) async {
        if let movie = try? await item.loadTransferable(type: ImportedMovie.self) {
            if let video = await store.importLocalVideo(from: movie.url, title: "Agent 附件视频") {
                agent.send("帮我总结这个视频：\(video.title)")
            }
        } else {
            speechNote = "已收到附件。图片理解需要模型支持视觉；你可以描述图片内容，我来帮你生成文案。"
            input = "帮我根据这张图生成一条视频文案："
        }
        photoItem = nil
    }
}

struct TaskRecordsView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    var body: some View {
        NavigationStack {
            List {
                if store.agentTasks.isEmpty {
                    Text("暂无任务记录。和 小轻 对话后，每次执行的步骤会记录在这里。")
                        .foregroundStyle(.secondary)
                }
                ForEach(store.agentTasks.reversed()) { task in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(task.prompt).font(.subheadline.bold()).lineLimit(2)
                            Spacer()
                            Text(task.status.label).font(.caption.bold())
                                .foregroundStyle(task.status == .succeeded ? .green
                                                 : task.status == .failed ? .orange : .secondary)
                        }
                        ForEach(Array(task.steps.enumerated()), id: \.offset) { _, step in
                            Label(step, systemImage: "checkmark.circle")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Text(Format.date(task.createdAt)).font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
            }
            .navigationTitle("任务执行记录")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Speech input (graceful degradation)

@MainActor
final class SpeechInput: ObservableObject {
    @Published var isRecording = false
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?

    func start(onText: @escaping (String) -> Void, onError: @escaping (String) -> Void) {
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            Task { @MainActor in
                guard let self else { return }
                guard status == .authorized else {
                    onError("语音识别未授权，可在系统设置中开启；也可以直接打字。")
                    return
                }
                AVAudioSession.sharedInstance().requestRecordPermission { granted in
                    Task { @MainActor in
                        guard granted else {
                            onError("麦克风未授权，可在系统设置中开启；也可以直接打字。")
                            return
                        }
                        self.begin(onText: onText, onError: onError)
                    }
                }
            }
        }
    }

    private func begin(onText: @escaping (String) -> Void, onError: @escaping (String) -> Void) {
        guard let recognizer, recognizer.isAvailable else {
            onError("当前设备语音识别不可用，请直接打字。")
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            self.request = request
            let inputNode = engine.inputNode
            let format = inputNode.outputFormat(forBus: 0)
            inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                request.append(buffer)
            }
            engine.prepare()
            try engine.start()
            isRecording = true
            task = recognizer.recognitionTask(with: request) { [weak self] result, error in
                Task { @MainActor in
                    if let result {
                        onText(result.bestTranscription.formattedString)
                    }
                    if error != nil || (result?.isFinal ?? false) {
                        self?.stop()
                    }
                }
            }
        } catch {
            onError("语音输入启动失败：\(error.localizedDescription)")
            stop()
        }
    }

    func stop() {
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
        isRecording = false
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
    }
}

// MARK: - PhotosPicker movie transfer

struct ImportedMovie: Transferable {
    var url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mp4" : received.file.pathExtension
            let dest = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString + "." + ext)
            try FileManager.default.copyItem(at: received.file, to: dest)
            return ImportedMovie(url: dest)
        }
    }
}
