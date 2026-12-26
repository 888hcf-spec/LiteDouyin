import SwiftUI
import PhotosUI
import Speech
import AVFoundation
import UniformTypeIdentifiers

/// Agent page: mascot on top center, liquid-glass status capsule, chat
/// stream, composer with attachment + voice, and task execution records.
///
/// Keyboard rules: focus is only ever gained by tapping the text field.
/// Nothing auto-focuses on appear / on change, focus is never persisted,
/// and there are three explicit ways to dismiss: the keyboard toolbar
/// button, the chevron button in the composer, and tapping the chat area
/// (plus interactive scroll dismissal). Sending is only triggered by the
/// send button with non-empty text; suggestions and attachments only fill
/// the composer for review.
struct AgentView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var agent: AgentEngine
    @EnvironmentObject var douyin: DouyinManager
    @State private var input = ""
    @State private var showTasks = false
    @State private var photoItem: PhotosPickerItem?
    @StateObject private var speech = SpeechInput()
    @State private var speechNote = ""
    /// Composer focus. Deliberately not persisted and never set to true
    /// programmatically, so a cold start (or returning to this tab) never
    /// pops the keyboard.
    @FocusState private var inputFocused: Bool
    /// Floating mascot placement (bounds / snap / visibility) is owned
    /// by MascotPositionManager, not ad-hoc view state.
    @StateObject private var mascotManager = MascotPositionManager()
    @State private var showModelSettings = false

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
            // Floating mascot lives in an overlay above the chat stream,
            // but MascotPlacement bounds keep it out of the navigation
            // bar, the composer and the tab bar, so it can never cover
            // the send / suggestion / confirmation controls. It is not
            // rendered at all while the task-records sheet is open.
            .overlay {
                if !showTasks && !showModelSettings && !inputFocused
                    && store.selectedTab == 2 {
                    floatingMascot
                }
            }
            .navigationTitle("Agent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showTasks = true } label: {
                        Label("任务记录", systemImage: "list.bullet.rectangle")
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("收起键盘") { inputFocused = false }
                }
            }
            .sheet(isPresented: $showTasks) { TaskRecordsView() }
            .sheet(isPresented: $showModelSettings, onDismiss: {
                agent.refreshModelStatusText()
            }) {
                NavigationStack {
                    ModelSettingsView()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("完成") { showModelSettings = false }
                            }
                        }
                }
            }
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task { await handleAttachment(item) }
            }
            .onChange(of: showTasks) { _, shown in
                if shown { inputFocused = false }
            }
            .onAppear {
                // Cold start / first appearance: mascot at its default
                // safe position, keyboard stays closed (focus untouched).
                mascotManager.resetToDefault()
                agent.refreshModelStatusText()
            }
            .onChange(of: store.selectedTab) { _, tab in
                // Pages stay mounted under the custom tab bar, so tab
                // switches arrive here instead of onDisappear: leaving
                // Agent drops the keyboard; returning never re-focuses
                // and re-checks the mascot position.
                if tab != 2 {
                    inputFocused = false
                    mascotManager.resetToDefault()
                } else {
                    agent.refreshModelStatusText()
                }
            }
            .onChange(of: inputFocused) { _, focused in
                mascotManager.isSuppressed = focused || showTasks
            }
        }
    }

    /// Status dot colour follows the real engine state: idle grey,
    /// thinking/working (running) blue, waiting orange, success green,
    /// failure red.
    private var statusDotColor: Color {
        switch agent.state {
        case .idle: return .gray
        case .thinking, .working: return .blue
        case .waiting: return .orange
        case .success: return .green
        case .failure: return .red
        }
    }

    private var mascotHeader: some View {
        VStack(spacing: 8) {
            MascotView(state: agent.state, size: 92)
            HStack(spacing: 7) {
                Circle().fill(statusDotColor)
                    .frame(width: 8, height: 8)
                if agent.isRunning {
                    ProgressView().controlSize(.small)
                }
                Text(agent.statusText).font(.subheadline.weight(.medium))
                    .lineLimit(1)
                // Real model status from the engine (actual model in use,
                // or local-template mode); never a permanent provider name.
                Text("· \(agent.modelStatusText)")
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .glassCapsule()
            .padding(.horizontal, 16)
            if !agent.isModelConfigured && !agent.isRunning {
                Button {
                    inputFocused = false
                    showModelSettings = true
                } label: {
                    Label("尚未配置模型 · 前往设置 API Key", systemImage: "key.fill")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .glassCapsule(tint: Theme.accent)
                }
                .accessibilityHint("打开模型设置填写 API Key；不配置也可使用本地工具")
                Text("未配置时只用本地工具，结果会标注「本地模板 · 未调用 AI 模型」。")
                    .font(.caption2).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).padding(.horizontal, 24)
            }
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
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
            }
        }
        .padding(.top, 6).padding(.bottom, 8)
    }

    /// Draggable floating mascot (52pt), placement owned by
    /// MascotPositionManager: confined to the band below the header
    /// (agentTopReservedHeight) and above the composer, snapped to the
    /// left/right safe edge on release, hidden while typing or while a
    /// sheet is open. A tap only shows the status hint — never sends.
    /// The gesture is attached to the mascot alone, so it cannot steal
    /// taps from controls underneath elsewhere on screen.
    private var floatingMascot: some View {
        GeometryReader { geo in
            let bottomReserved = agent.pendingAction != nil
                ? MascotPlacement.bottomReservedHeight + 84
                : MascotPlacement.bottomReservedHeight
            let current = mascotManager.currentPoint(
                container: geo.size, safeInsets: geo.safeAreaInsets,
                bottomReserved: bottomReserved)
            MascotView(state: agent.state, size: mascotManager.size)
                .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
                .frame(width: 56, height: 56)
                .contentShape(Circle())
                .position(current)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            mascotManager.dragChanged(
                                translation: value.translation,
                                container: geo.size,
                                safeInsets: geo.safeAreaInsets,
                                bottomReserved: bottomReserved)
                        }
                        .onEnded { value in
                            let wasTap = mascotManager.dragEnded(
                                translation: value.translation,
                                container: geo.size,
                                safeInsets: geo.safeAreaInsets,
                                bottomReserved: bottomReserved)
                            if wasTap {
                                // Tap: status hint only, never agent.send.
                                speechNote = agent.statusText
                            }
                        }
                )
                .accessibilityHint("可拖动，点击查看当前状态")
                .onChange(of: geo.size) { _, _ in
                    mascotManager.reclamp(container: geo.size,
                                          safeInsets: geo.safeAreaInsets,
                                          bottomReserved: bottomReserved)
                }
        }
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
                                // Suggestions only fill the composer for
                                // review; sending happens solely via the
                                // send button, so a stray tap here (e.g.
                                // while the keyboard shifts layout) can
                                // never dispatch a task.
                                Button(s) {
                                    input = s
                                    speechNote = "已填入输入框，确认后点发送。"
                                }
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
            .scrollDismissesKeyboard(.interactively)
            // Tapping blank chat area dismisses the keyboard. Simultaneous
            // so buttons / links / text selection keep working; the tap
            // only resigns focus and triggers nothing else.
            .simultaneousGesture(TapGesture().onEnded { inputFocused = false })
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

    /// Two-row composer. Row 1 is the text field alone (full width);
    /// row 2 gives attachment / microphone / dismiss-keyboard / send
    /// their own fixed 44pt slots, so the dismiss button can never
    /// squeeze against or cover mic/send (iPhone 13 report). The whole
    /// composer sits in the page VStack above the custom tab bar, which
    /// rides above the keyboard via safeAreaInset — the composer ends
    /// up directly above the tab bar / keyboard, nothing overlaps, and
    /// no keyboard safe area is ignored anywhere.
    private var composer: some View {
        VStack(spacing: 6) {
            TextField("和 小轻 说点什么…", text: $input, axis: .vertical)
                .lineLimit(1...4)
                .focused($inputFocused)
                .submitLabel(.send)
                .onSubmit { sendCurrentInput() }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .frame(minHeight: 44)
                .glassRounded(radius: 22)
            HStack(spacing: 8) {
                PhotosPicker(selection: $photoItem,
                             matching: .any(of: [.videos, .images])) {
                    Image(systemName: "paperclip")
                        .font(.headline)
                        .frame(width: 44, height: 44).glassCircle()
                        .foregroundStyle(.primary)
                }
                .accessibilityLabel("添加附件")
                Button { toggleSpeech() } label: {
                    Image(systemName: speech.isRecording ? "stop.circle.fill" : "mic.fill")
                        .font(.headline)
                        .foregroundStyle(speech.isRecording ? Color.red : Color.primary)
                        .frame(width: 44, height: 44).glassCircle()
                }
                .accessibilityLabel("语音输入")
                Spacer(minLength: 0)
                // Fixed slot inside the composer (not floating): always
                // present so layout never shifts; disabled while the
                // keyboard is already down.
                Button { inputFocused = false } label: {
                    Image(systemName: "keyboard.chevron.compact.down")
                        .font(.headline)
                        .frame(width: 44, height: 44).glassCircle()
                        .foregroundStyle(inputFocused ? Color.primary : Color.secondary)
                }
                .disabled(!inputFocused)
                .accessibilityLabel("收起键盘")
                if agent.isRunning {
                    Button {
                        agent.isPaused ? agent.resumeRunning() : agent.pauseRunning()
                    } label: {
                        Image(systemName: agent.isPaused ? "play.fill" : "pause.fill")
                            .foregroundStyle(.primary)
                            .frame(width: 44, height: 44).glassCircle()
                    }
                    .accessibilityLabel(agent.isPaused ? "恢复任务" : "暂停任务")
                    Button { agent.cancelRunning() } label: {
                        Image(systemName: "stop.fill")
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(Color.red, in: Circle())
                    }
                    .accessibilityLabel("停止任务")
                } else {
                    Button { sendCurrentInput() } label: {
                        Image(systemName: "arrow.up")
                            .font(.headline.bold()).foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(input.trimmingCharacters(in: .whitespaces).isEmpty
                                        ? Color.secondary : Theme.accent, in: Circle())
                    }
                    .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityLabel("发送")
                }
            }
        }
        .padding(.horizontal, 14).padding(.top, 8).padding(.bottom, 8)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) { Divider() }
    }

    /// The one and only send path: explicit send-button tap (or return
    /// key) with non-empty text. Focus is left as-is and never
    /// programmatically re-gained after sending.
    private func sendCurrentInput() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !agent.isRunning else { return }
        input = ""
        agent.send(text)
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
                input = "帮我总结这个视频：\(video.title)"
                speechNote = "附件视频已导入并填入输入框，确认后点发送。"
            } else {
                speechNote = "附件视频导入失败，未发送任何任务。"
            }
        } else {
            // Image path is honest about its limits: no visual analysis
            // happens, the request degrades to the local template, and
            // the user supplies the description themselves.
            speechNote = "已收到图片附件。当前未做视觉分析（图片内容不会被模型读取），将按本地模板降级处理；请在输入框补充图片描述，确认后再点发送。"
            input = "帮我根据这张图生成一条视频文案："
        }
        photoItem = nil
    }
}

/// Task execution records: original request, the model actually used (or
/// an explicit local-template note), and per-step records with honest
/// status icons. Legacy records without stepRecords show their old step
/// strings with grey dots — never a green check they did not earn.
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
                    taskRow(task)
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

    @ViewBuilder
    private func taskRow(_ task: AgentTaskRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("原始请求").font(.caption2).foregroundStyle(.secondary)
                    Text(task.prompt).font(.subheadline.bold())
                }
                Spacer()
                Text(task.status.label).font(.caption.bold())
                    .foregroundStyle(statusColor(String(describing: task.status)))
            }
            modelLine(task)
            if !task.stepRecords.isEmpty {
                ForEach(Array(task.stepRecords.enumerated()), id: \.offset) { _, step in
                    stepRow(step)
                }
            } else if !task.steps.isEmpty {
                Text("旧版记录（无逐步状态）")
                    .font(.caption2).foregroundStyle(.secondary)
                ForEach(Array(task.steps.enumerated()), id: \.offset) { _, step in
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "circle.fill")
                            .font(.system(size: 6)).foregroundStyle(.gray)
                            .padding(.top, 4)
                        Text(step).font(.caption).foregroundStyle(.secondary)
                    }
                }
            } else {
                Text("暂无步骤记录").font(.caption).foregroundStyle(.secondary)
            }
            Text(Format.date(task.createdAt)).font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func modelLine(_ task: AgentTaskRecord) -> some View {
        if task.usedModel {
            let model = nonEmptyText(task.modelName)
            HStack(spacing: 6) {
                Label(model.isEmpty ? "模型：未知模型" : "模型：\(model)",
                      systemImage: "cpu")
                    .font(.caption).foregroundStyle(.secondary)
                if task.usedLocalTemplate {
                    badge("含本地模板降级", color: .orange)
                }
            }
        } else {
            Label("本地模板 · 未调用 AI 模型", systemImage: "doc.text")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func stepRow(_ step: AgentStepRecord) -> some View {
        let key = String(describing: step.status)
        let title = nonEmptyText(step.title)
        let toolID = nonEmptyText(step.toolID)
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: statusIcon(key))
                    .font(.caption).foregroundStyle(statusColor(key))
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(title.isEmpty ? toolID : title)
                            .font(.caption.weight(.medium))
                        Text(statusLabel(key)).font(.caption2.bold())
                            .foregroundStyle(statusColor(key))
                    }
                    if !toolID.isEmpty && toolID != title {
                        Text("工具：\(toolID)")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Text(timeRange(step)).font(.caption2)
                    .foregroundStyle(.secondary)
            }
            let summary = nonEmptyText(step.resultSummary)
            if !summary.isEmpty {
                Text(summary).font(.caption).foregroundStyle(.secondary)
                    .padding(.leading, 20)
            }
            let badges = stepBadges(step)
            if !badges.isEmpty {
                HStack(spacing: 6) {
                    ForEach(badges, id: \.self) { text in
                        badge(text, color: text == "示例数据" ? .orange : .gray)
                    }
                }
                .padding(.leading, 20)
            }
            let error = nonEmptyText(step.errorMessage)
            if !error.isEmpty {
                Text(error).font(.caption).foregroundStyle(.red)
                    .padding(.leading, 20)
            }
        }
    }

    private func stepBadges(_ step: AgentStepRecord) -> [String] {
        var badges: [String] = []
        if step.usedDemoData { badges.append("示例数据") }
        if step.usedLocalTemplate { badges.append("本地模板") }
        if step.usedModel {
            let model = nonEmptyText(step.modelName)
            badges.append(model.isEmpty ? "AI 模型" : model)
        }
        return badges
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text).font(.caption2.weight(.medium))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }

    private func timeRange(_ step: AgentStepRecord) -> String {
        let start = timeText(step.startedAt)
        let finish = timeText(step.finishedAt)
        if finish.isEmpty || finish == start { return start }
        return "\(start)–\(finish)"
    }

    // Status presentation keyed by the status case name, so task-level
    // and step-level statuses share one honest mapping:
    // succeeded green check, degraded orange, noData grey, failed red,
    // awaiting confirmation orange, running blue.
    private func statusIcon(_ key: String) -> String {
        switch key {
        case "succeeded": return "checkmark.circle.fill"
        case "degraded": return "exclamationmark.triangle.fill"
        case "noData": return "minus.circle.fill"
        case "failed": return "xmark.circle.fill"
        case "awaitingConfirmation", "waitingConfirmation", "waiting":
            return "hand.raised.fill"
        case "running": return "circle.dotted"
        case "paused": return "pause.circle.fill"
        case "cancelled": return "slash.circle.fill"
        default: return "circle.fill"
        }
    }

    private func statusColor(_ key: String) -> Color {
        switch key {
        case "succeeded": return .green
        case "degraded", "awaitingConfirmation", "waitingConfirmation",
             "waiting", "paused":
            return .orange
        case "failed": return .red
        case "running": return .blue
        default: return .gray
        }
    }

    private func statusLabel(_ key: String) -> String {
        switch key {
        case "succeeded": return "已完成"
        case "degraded": return "已降级"
        case "noData": return "无数据"
        case "failed": return "失败"
        case "awaitingConfirmation", "waitingConfirmation", "waiting":
            return "等待确认"
        case "running": return "执行中"
        case "paused": return "已暂停"
        case "cancelled": return "已取消"
        default: return key
        }
    }

    // Overloads accept both String and String? (likewise Date / Date?)
    // so the view compiles whichever optionality the core records use.
    private func nonEmptyText(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func nonEmptyText(_ value: String?) -> String {
        nonEmptyText(value ?? "")
    }

    private func timeText(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    private func timeText(_ date: Date?) -> String {
        guard let date else { return "" }
        return timeText(date)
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
