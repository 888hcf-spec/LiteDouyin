import SwiftUI
import UIKit
import PhotosUI
import Speech
import AVFoundation
import UniformTypeIdentifiers

// MARK: - Status capsule (pure, testable)

/// Maps the agent's real execution state to the status-capsule text.
/// Pure function of its input so the integrator can unit-test every
/// branch. Truthfulness rules:
/// - `thinking` text only when a model is configured *and* the engine is
///   in the thinking phase (set only around a real model request);
///   a local run never claims to be "thinking" with a model.
/// - Tool execution shows the real current step title when known.
/// - Terminal text comes from the aggregate task status: a local-template
///   degraded finish is labelled as such, never as a model success.
enum AgentStatusCapsule {
    struct Input: Equatable {
        var phase: AgentCapsulePhase = .idle
        var isModelConfigured: Bool = false
        var isRunning: Bool = false
        var isPaused: Bool = false
        var hasPendingAction: Bool = false
        var currentStepTitle: String? = nil
        var usedLocalTemplate: Bool = false
        var usedModel: Bool = false
    }

    enum Tone: Equatable {
        case neutral, active, waiting, success, degraded, failure
    }

    static func text(for input: Input) -> String {
        if input.hasPendingAction || input.phase == .awaitingConfirmation {
            return "等待你确认"
        }
        if input.isRunning && input.isPaused {
            // Pause takes effect between steps; an in-flight request is
            // not claimed to have halted.
            return "已暂停（步间生效）"
        }
        if input.isRunning {
            switch input.phase {
            case .thinking:
                return input.isModelConfigured
                    ? "正在思考" : "本地模式 · 正在处理"
            case .executing, .idle:
                if let title = input.currentStepTitle?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   !title.isEmpty {
                    return "正在执行任务 · \(title)"
                }
                return "正在执行任务"
            case .awaitingConfirmation:
                return "等待你确认"
            case .succeeded, .degraded, .noData, .failed, .cancelled:
                // Stale terminal phase while a new run dispatches.
                return "正在执行任务"
            }
        }
        switch input.phase {
        case .succeeded:
            return "任务已完成"
        case .degraded:
            if input.usedLocalTemplate && !input.usedModel {
                return "本地模式·降级完成"
            }
            return input.usedLocalTemplate ? "降级完成（含本地模板）" : "降级完成"
        case .noData:
            return "暂无可处理的数据"
        case .failed:
            return "执行失败"
        case .cancelled:
            return "已取消"
        case .awaitingConfirmation:
            return "等待你确认"
        case .thinking, .executing, .idle:
            return input.isModelConfigured ? "待机中" : "尚未配置模型"
        }
    }

    static func tone(for input: Input) -> Tone {
        if input.hasPendingAction || input.phase == .awaitingConfirmation {
            return .waiting
        }
        if input.isRunning {
            return input.isPaused ? .waiting : .active
        }
        switch input.phase {
        case .succeeded: return .success
        case .degraded, .noData: return .degraded
        case .failed: return .failure
        case .awaitingConfirmation: return .waiting
        case .idle, .thinking, .executing, .cancelled: return .neutral
        }
    }
}

// MARK: - Quick actions

/// One-tap shortcuts. Tapping only fills the composer (never sends,
/// never executes); the subtitle and the post-tap hint state the real
/// capability limits up front (official-API permission, local-only data,
/// draft-only output), so nothing looks more executable than it is.
private struct AgentQuickAction: Identifiable {
    let id: String
    let title: String
    let limitation: String
    let icon: String
    let prompt: String
    let hint: String

    static let all: [AgentQuickAction] = [
        AgentQuickAction(
            id: "works", title: "分析最近作品",
            limitation: "需授权同步作品 · video.list",
            icon: "chart.bar.xaxis",
            prompt: "分析我最近十条作品的数据",
            hint: "已填入输入框。未授权同步作品时会如实说明无数据，不会编造播放量。"),
        AgentQuickAction(
            id: "caption", title: "生成视频文案",
            limitation: "生成草稿 · 不会直接发布",
            icon: "doc.text",
            prompt: "帮我生成一条视频文案，主题是：",
            hint: "已填入输入框，补上主题后点发送。生成的是文案草稿，不会直接发布。"),
        AgentQuickAction(
            id: "favorites", title: "整理收藏",
            limitation: "仅轻抖本地收藏",
            icon: "star",
            prompt: "帮我把收藏整理成主题列表",
            hint: "已填入输入框。抖音侧收藏列表官方未开放，只整理轻抖本地收藏与喜欢。"),
        AgentQuickAction(
            id: "video", title: "视频内容分析",
            limitation: "需本地或已同步视频",
            icon: "film",
            prompt: "帮我总结这个视频：",
            hint: "已填入输入框，可先点附件导入视频。当前没有视觉模型，不会假装看过画面。"),
        AgentQuickAction(
            id: "account", title: "抖音账号数据分析",
            limitation: "需官方 OAuth 授权",
            icon: "person.crop.circle",
            prompt: "分析一下我的抖音账号",
            hint: "已填入输入框。未用官方 OAuth 授权登录时，不会编造账号数据。"),
        AgentQuickAction(
            id: "advice", title: "运营建议",
            limitation: "基于已同步作品数据",
            icon: "lightbulb",
            prompt: "根据我的作品数据给我运营建议",
            hint: "已填入输入框。没有已同步作品数据时会如实说明，不会给假建议。")
    ]
}

// MARK: - Agent page

/// Agent page, Dots-style layout, presented full-screen from the
/// Messages tab's 小轻 entry card (RootView fullScreenCover on
/// `store.showAgent`): navigation bar (back + 小轻 + new conversation +
/// task records) → large mascot fixed at the visual centre →
/// real-status capsule → intro / current task → quick actions / recent
/// tasks / conversation → fixed two-row composer. The mascot is 轻抖's
/// original blue 小轻， not a Dots asset.
///
/// Appearance: fully semantic colours (systemBackground / primary /
/// secondary / secondarySystemBackground …) so the page follows
/// 跟随系统 / 浅色 / 深色 with no hard-coded black background or white
/// text; glass is reserved for the capsule, buttons and floating cards.
/// The blue mascot itself is unchanged across appearances.
///
/// Keyboard rules (unchanged): focus is only ever gained by tapping the
/// text field; nothing auto-focuses on appear / re-opening the cover,
/// focus is never persisted, leaving (back button / onDisappear) always
/// resigns it, and dismissal is via the keyboard toolbar, the
/// composer's chevron, tapping the chat area, or interactive scrolling.
/// Sending happens only via the send button with non-empty text; quick
/// actions, suggestions, attachments and mascot taps never send.
struct AgentView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var agent: AgentEngine
    @EnvironmentObject var douyin: DouyinManager
    @State private var input = ""
    @State private var showTasks = false
    @State private var photoItem: PhotosPickerItem?
    @StateObject private var speech = SpeechInput()
    @State private var hintText = ""
    /// Composer focus. Deliberately not persisted and never set to true
    /// programmatically, so a cold start (or returning to this tab) never
    /// pops the keyboard.
    @FocusState private var inputFocused: Bool
    @State private var showModelSettings = false
    @State private var showNewConversationConfirm = false

    private var capsuleInput: AgentStatusCapsule.Input {
        AgentStatusCapsule.Input(
            phase: agent.capsulePhase,
            isModelConfigured: agent.isModelConfigured,
            isRunning: agent.isRunning,
            isPaused: agent.isPaused,
            hasPendingAction: agent.pendingAction != nil,
            currentStepTitle: agent.currentStepTitle,
            usedLocalTemplate: agent.lastRunUsedLocalTemplate,
            usedModel: agent.lastRunUsedModel)
    }

    private var capsuleText: String {
        AgentStatusCapsule.text(for: capsuleInput)
    }

    private var capsuleDotColor: Color {
        switch AgentStatusCapsule.tone(for: capsuleInput) {
        case .neutral: return Color.secondary
        case .active: return Theme.accentDeep
        case .waiting: return Color.orange
        case .success: return Color.green
        case .degraded: return Color.orange
        case .failure: return Color.red
        }
    }

    /// Hero mascot shrinks while chatting / typing so the conversation
    /// keeps the space; it is always centred, never floating/draggable.
    private var mascotSize: CGFloat {
        if inputFocused { return 76 }
        return store.chatMessages.isEmpty ? 168 : 112
    }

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
            .background(Color(.systemBackground))
            .navigationTitle("小轻")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color(.systemBackground), for: .navigationBar)
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    // Back to the Messages tab: resign focus first so
                    // the keyboard never lingers over the cover close.
                    Button {
                        inputFocused = false
                        store.showAgent = false
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.headline)
                            .frame(width: 36, height: 36)
                            .glassCircle()
                    }
                    .accessibilityLabel("返回消息")
                    Button {
                        inputFocused = false
                        showModelSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                            .frame(width: 36, height: 36)
                            .glassCircle()
                    }
                    .accessibilityLabel("模型设置")
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { requestNewConversation() } label: {
                        Image(systemName: "square.and.pencil")
                            .frame(width: 36, height: 36)
                            .glassCircle()
                    }
                    .accessibilityLabel("新建对话")
                    .accessibilityHint("清空当前对话消息，任务记录保留")
                    Button {
                        inputFocused = false
                        showTasks = true
                    } label: {
                        Image(systemName: "list.bullet.rectangle")
                            .frame(width: 36, height: 36)
                            .glassCircle()
                    }
                    .accessibilityLabel("任务记录")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("收起键盘") { inputFocused = false }
                }
            }
            .confirmationDialog("新建对话？", isPresented: $showNewConversationConfirm,
                                titleVisibility: .visible) {
                Button("清空对话并新建", role: .destructive) {
                    startNewConversation()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("当前对话消息将被清空且无法恢复；之前的任务记录会保留，可在「任务记录」里查看。")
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
                // Cold start / cover opening: keyboard stays closed
                // (focus untouched); refresh the truthful model status.
                agent.refreshModelStatusText()
            }
            .onDisappear {
                // Presented as a full-screen cover now, not a tab:
                // leaving for any reason drops the keyboard (and any
                // live dictation); re-opening never re-focuses.
                inputFocused = false
                if speech.isRecording { speech.stop() }
            }
        }
    }

    // MARK: New conversation

    /// New-conversation entry. `chatMessages` and `agentTasks` are
    /// separate persisted arrays in AppStore, so clearing the former
    /// (after confirmation) starts a genuinely fresh conversation —
    /// including the model's recent-message context — while every task
    /// record stays viewable under 任务记录 / 最近任务. A view-local
    /// "session marker" was rejected: it would reset when the cover is
    /// re-presented and old messages would reappear. Blocked while a
    /// task is running or awaiting confirmation, so an in-flight run's
    /// streamed reply / pending action is never orphaned.
    private func requestNewConversation() {
        inputFocused = false
        if agent.isRunning {
            hintText = "任务正在执行中，不能新建对话；可先暂停或取消任务。"
            return
        }
        if agent.pendingAction != nil {
            hintText = "有动作等待你确认，不能新建对话；请先确认或取消。"
            return
        }
        if store.chatMessages.isEmpty && input.isEmpty {
            hintText = "当前已是新对话。"
            return
        }
        showNewConversationConfirm = true
    }

    private func startNewConversation() {
        guard !agent.isRunning, agent.pendingAction == nil else { return }
        inputFocused = false
        input = ""
        store.chatMessages.removeAll()
        store.save()
        hintText = "已新建对话。之前的任务记录仍可在「任务记录」查看。"
    }

    // MARK: Header (mascot + capsule + intro / current task)

    private var subtitleText: String? {
        if agent.pendingAction != nil {
            return "有动作等你确认，确认前不会执行任何写操作。"
        }
        if agent.isRunning, let task = store.agentTasks.last {
            return "正在处理：\(task.prompt)"
        }
        if store.chatMessages.isEmpty {
            return agent.isModelConfigured
                ? "我是小轻，你的视频运营 Agent。配置模型后可用 Tool Calling 多步规划；涉及发布/评论/私信的动作会先请你确认。"
                : "我是小轻，你的视频运营 Agent。未配置模型时只用本地工具，结果会标注「本地模板 · 未调用 AI 模型」。"
        }
        return nil
    }

    private var mascotHeader: some View {
        VStack(spacing: 8) {
            // Tap shows the status hint only — never sends a message.
            Button {
                hintText = agent.modelStatusText == capsuleText
                    ? capsuleText
                    : "\(capsuleText) · \(agent.modelStatusText)"
            } label: {
                MascotView(state: agent.state, size: mascotSize,
                           isPaused: agent.isPaused)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("小轻，\(capsuleText)")
            .accessibilityHint("点击查看当前状态，不会发送消息")

            HStack(spacing: 7) {
                Circle().fill(capsuleDotColor)
                    .frame(width: 8, height: 8)
                if agent.isRunning && !agent.isPaused {
                    ProgressView().controlSize(.small)
                }
                Text(capsuleText)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .glassCapsule()

            if !inputFocused {
                if agent.modelStatusText != capsuleText {
                    Text(agent.modelStatusText)
                        .font(.caption).foregroundStyle(Color.secondary)
                        .lineLimit(1)
                }
                if let subtitle = subtitleText {
                    Text(subtitle)
                        .font(.subheadline).foregroundStyle(Color.secondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                        .padding(.horizontal, 28)
                }
                if !agent.isModelConfigured && !agent.isRunning {
                    Button {
                        inputFocused = false
                        showModelSettings = true
                    } label: {
                        Label("尚未配置模型 · 前往设置 API Key",
                              systemImage: "key.fill")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.primary)
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .glassCapsule(tint: Theme.accent)
                    }
                    .accessibilityHint("打开模型设置填写 API Key；不配置也可使用本地工具")
                }
                if !agent.lastError.isEmpty {
                    HStack(spacing: 8) {
                        Text(agent.lastError).font(.caption)
                            .foregroundStyle(Color.orange).lineLimit(2)
                        Button("重试") { agent.retryLast() }
                            .font(.caption.bold())
                    }
                    .padding(.horizontal, 16)
                }
                if !hintText.isEmpty {
                    Text(hintText).font(.caption)
                        .foregroundStyle(Color.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 4).padding(.bottom, 10)
        .animation(.easeInOut(duration: 0.25), value: mascotSize)
    }

    // MARK: Quick actions / recent tasks

    private func fillComposer(with action: AgentQuickAction) {
        input = action.prompt
        hintText = action.hint
    }

    private var quickActionGrid: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("快捷操作").font(.headline).foregroundStyle(Color.primary)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10),
                                GridItem(.flexible(), spacing: 10)],
                      spacing: 10) {
                ForEach(AgentQuickAction.all) { action in
                    Button { fillComposer(with: action) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Image(systemName: action.icon)
                                .font(.headline)
                                .foregroundStyle(Theme.accentDeep)
                                .frame(width: 36, height: 36)
                                .glassCircle()
                            Text(action.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.primary)
                                .lineLimit(1)
                            Text(action.limitation)
                                .font(.caption)
                                .foregroundStyle(Color.secondary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .glassRounded(radius: 16)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("填入输入框，不会直接发送。\(action.limitation)")
                }
            }
        }
    }

    private var quickActionChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(AgentQuickAction.all) { action in
                    Button(action.title) { fillComposer(with: action) }
                        .font(.subheadline)
                        .foregroundStyle(Color.primary)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .glassCapsule()
                        .accessibilityHint("填入输入框，不会直接发送。\(action.limitation)")
                }
            }
            .padding(.horizontal, 2).padding(.vertical, 2)
        }
    }

    @ViewBuilder
    private var recentTasksSection: some View {
        if !store.agentTasks.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("最近任务").font(.headline)
                        .foregroundStyle(Color.primary)
                    Spacer()
                    Button("查看全部") { showTasks = true }
                        .font(.subheadline)
                }
                ForEach(Array(store.agentTasks.suffix(3).reversed())) { task in
                    Button { showTasks = true } label: {
                        HStack(spacing: 10) {
                            Image(systemName: AgentStepPresentation.icon(task.status))
                                .foregroundStyle(AgentStepPresentation.color(task.status))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(task.prompt)
                                    .font(.subheadline)
                                    .foregroundStyle(Color.primary)
                                    .lineLimit(1)
                                Text("\(task.status.label) · \(Format.date(task.createdAt)) · \(task.usedModel ? (task.modelName ?? "AI 模型") : "本地模板")")
                                    .font(.caption)
                                    .foregroundStyle(Color.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(Color.secondary)
                        }
                        .padding(12)
                        .glassRounded(radius: 14)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: Conversation + live task card

    private var lastTaskStepCount: Int {
        store.agentTasks.last?.stepRecords.count ?? 0
    }

    private var chatList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if store.chatMessages.isEmpty {
                        quickActionGrid
                        recentTasksSection
                    } else {
                        quickActionChips
                        ForEach(store.chatMessages) { msg in
                            messageBubble(msg).id(msg.id)
                        }
                        if let task = store.agentTasks.last {
                            latestTaskCard(task).id("agent-latest-task")
                        }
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
            .onChange(of: lastTaskStepCount) { _, _ in
                if agent.isRunning || agent.pendingAction != nil {
                    withAnimation {
                        proxy.scrollTo("agent-latest-task", anchor: .bottom)
                    }
                }
            }
            .onChange(of: agent.pendingAction != nil) { _, pending in
                if pending {
                    withAnimation {
                        proxy.scrollTo("agent-latest-task", anchor: .bottom)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func messageBubble(_ msg: ChatMessage) -> some View {
        if msg.role == .system {
            Text(msg.text)
                .font(.caption).foregroundStyle(Color.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .textSelection(.enabled)
        } else {
            HStack {
                if msg.role == .user { Spacer(minLength: 48) }
                Text(msg.text)
                    .font(.body)
                    .foregroundStyle(msg.role == .user
                                     ? Color.white : Color.primary)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(msg.role == .user
                                ? Theme.accentDeep
                                : Color(.secondarySystemBackground),
                                in: RoundedRectangle(cornerRadius: 18,
                                                     style: .continuous))
                    .textSelection(.enabled)
                if msg.role != .user { Spacer(minLength: 48) }
            }
        }
    }

    /// Live / latest task detail: real step records with honest status,
    /// plus pause / cancel while running. The confirmation itself lives
    /// in the fixed confirmation bar above the composer.
    private func latestTaskCard(_ task: AgentTaskRecord) -> some View {
        let isCurrent = agent.isRunning || agent.pendingAction != nil
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(isCurrent ? "当前任务" : "最近任务")
                    .font(.subheadline.bold()).foregroundStyle(Color.primary)
                Text(task.status.label)
                    .font(.caption.bold())
                    .foregroundStyle(AgentStepPresentation.color(task.status))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(AgentStepPresentation.color(task.status)
                                    .opacity(0.14), in: Capsule())
                Spacer()
                Button("任务详情") { showTasks = true }
                    .font(.caption)
            }
            Text(task.prompt)
                .font(.subheadline).foregroundStyle(Color.primary)
                .lineLimit(2)
            Text(task.usedModel
                 ? "模型：\(task.modelName ?? "未知模型")\(task.usedLocalTemplate ? " · 含本地模板降级" : "")"
                 : "本地模板 · 未调用 AI 模型")
                .font(.caption).foregroundStyle(Color.secondary)
            if task.stepRecords.isEmpty {
                Text(agent.isRunning ? "正在准备…" : "暂无步骤记录")
                    .font(.caption).foregroundStyle(Color.secondary)
            } else {
                ForEach(task.stepRecords) { step in
                    AgentStepRow(step: step)
                }
            }
            if agent.isRunning {
                HStack(spacing: 10) {
                    Button {
                        agent.isPaused ? agent.resumeRunning()
                                       : agent.pauseRunning()
                    } label: {
                        Label(agent.isPaused ? "恢复" : "暂停",
                              systemImage: agent.isPaused
                                  ? "play.fill" : "pause.fill")
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .glassCapsule()
                    }
                    .foregroundStyle(Color.primary)
                    Button(role: .destructive) { agent.cancelRunning() } label: {
                        Label("取消任务", systemImage: "stop.fill")
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .glassCapsule()
                    }
                    Spacer()
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassRounded(radius: 18)
    }

    private var confirmationBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "hand.raised.fill").foregroundStyle(Color.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("等待你确认").font(.subheadline.bold())
                    .foregroundStyle(Color.primary)
                Text(agent.pendingAction?.summary ?? "")
                    .font(.caption).foregroundStyle(Color.secondary)
                    .lineLimit(2)
                Text("确认后只执行这一个已保存的动作一次；官方未开放的功能不会假装已发送。")
                    .font(.caption2).foregroundStyle(Color.secondary)
                    .lineLimit(2)
            }
            Spacer()
            Button { agent.cancelPending() } label: {
                Text("取消")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.primary)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .glassCapsule()
            }
            Button { Task { await agent.confirmPending() } } label: {
                Text("确认")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .glassCapsule(tint: Theme.accentDeep)
            }
        }
        .padding(12)
        .glassRounded(radius: 16)
        .padding(.horizontal, 14).padding(.bottom, 8)
    }

    // MARK: Composer (two rows, keyboard-safe)

    /// Two-row composer. Row 1 is the text field alone (full width);
    /// row 2 gives attachment / microphone / dismiss-keyboard / send
    /// their own fixed 44pt slots, so the dismiss button can never
    /// squeeze against or cover mic/send (iPhone 13 report). The whole
    /// composer is a floating glass panel (Glass.swift) at the bottom
    /// of the page VStack inside the full-screen cover — it ends up
    /// directly above the keyboard / home indicator, nothing overlaps,
    /// and no keyboard safe area is ignored anywhere.
    private var composer: some View {
        GlassGroup(spacing: 8) {
        VStack(spacing: 6) {
            TextField("和 小轻 说点什么…", text: $input, axis: .vertical)
                .lineLimit(1...4)
                .focused($inputFocused)
                .submitLabel(.send)
                .onSubmit { sendCurrentInput() }
                .foregroundStyle(Color.primary)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .frame(minHeight: 44)
                .glassRounded(radius: 22)
            HStack(spacing: 8) {
                PhotosPicker(selection: $photoItem,
                             matching: .any(of: [.videos, .images])) {
                    Image(systemName: "paperclip")
                        .font(.headline)
                        .frame(width: 44, height: 44).glassCircle()
                        .foregroundStyle(Color.primary)
                }
                .accessibilityLabel("添加附件")
                Button { toggleSpeech() } label: {
                    Image(systemName: speech.isRecording
                          ? "stop.circle.fill" : "mic.fill")
                        .font(.headline)
                        .foregroundStyle(speech.isRecording
                                         ? Color.red : Color.primary)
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
                        .foregroundStyle(inputFocused
                                         ? Color.primary : Color.secondary)
                }
                .disabled(!inputFocused)
                .accessibilityLabel("收起键盘")
                if agent.isRunning {
                    Button {
                        agent.isPaused ? agent.resumeRunning()
                                       : agent.pauseRunning()
                    } label: {
                        Image(systemName: agent.isPaused
                              ? "play.fill" : "pause.fill")
                            .foregroundStyle(Color.primary)
                            .frame(width: 44, height: 44).glassCircle()
                    }
                    .accessibilityLabel(agent.isPaused ? "恢复任务" : "暂停任务")
                    Button { agent.cancelRunning() } label: {
                        // Tinted glass: colour disc under the glass
                        // circle so stop stays unmistakably red.
                        ZStack {
                            Circle().fill(Color.red)
                            Image(systemName: "stop.fill")
                                .foregroundStyle(Color.white)
                        }
                        .frame(width: 44, height: 44)
                        .glassCircle()
                    }
                    .accessibilityLabel("停止任务")
                } else {
                    Button { sendCurrentInput() } label: {
                        ZStack {
                            Circle().fill(input.trimmingCharacters(
                                              in: .whitespaces).isEmpty
                                          ? Color(.systemGray3)
                                          : Theme.accentDeep)
                            Image(systemName: "arrow.up")
                                .font(.headline.bold())
                                .foregroundStyle(Color.white)
                        }
                        .frame(width: 44, height: 44)
                        .glassCircle()
                    }
                    .disabled(input.trimmingCharacters(
                        in: .whitespaces).isEmpty)
                    .accessibilityLabel("发送")
                }
            }
        }
        .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 10)
        // Floating glass panel via Glass.swift (iOS 26 glassEffect;
        // material fallback inside the wrapper) — no direct
        // ultraThinMaterial here.
        .glassRounded(radius: 24)
        }
        .padding(.horizontal, 10).padding(.bottom, 8)
    }

    /// The one and only send path: explicit send-button tap (or return
    /// key) with non-empty text. Focus is left as-is and never
    /// programmatically re-gained after sending.
    private func sendCurrentInput() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !agent.isRunning else { return }
        input = ""
        hintText = ""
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
            hintText = message
        }
    }

    private func handleAttachment(_ item: PhotosPickerItem) async {
        if let movie = try? await item.loadTransferable(type: ImportedMovie.self) {
            if let video = await store.importLocalVideo(from: movie.url, title: "Agent 附件视频") {
                input = "帮我总结这个视频：\(video.title)"
                hintText = "附件视频已导入并填入输入框，确认后点发送。"
            } else {
                hintText = "附件视频导入失败，未发送任何任务。"
            }
        } else {
            // Image path is honest about its limits: no visual analysis
            // happens, the request degrades to the local template, and
            // the user supplies the description themselves.
            hintText = "已收到图片附件。当前未做视觉分析（图片内容不会被模型读取），将按本地模板降级处理；请在输入框补充图片描述，确认后再点发送。"
            input = "帮我根据这张图生成一条视频文案："
        }
        photoItem = nil
    }
}

// MARK: - Step presentation (shared by task card + records)

/// One honest mapping from the real step/task status to icon + colour:
/// succeeded green check, degraded orange, noData grey, failed red,
/// awaiting confirmation orange hand, running blue, paused orange,
/// cancelled grey. Legacy records without stepRecords never get a
/// green check they did not earn (see TaskRecordsView).
enum AgentStepPresentation {
    static func icon(_ status: AgentTaskRecord.Status) -> String {
        switch status {
        case .succeeded: return "checkmark.circle.fill"
        case .degraded: return "exclamationmark.triangle.fill"
        case .noData: return "minus.circle.fill"
        case .failed: return "xmark.circle.fill"
        case .awaitingConfirmation, .waitingConfirmation:
            return "hand.raised.fill"
        case .running: return "circle.dotted"
        case .paused: return "pause.circle.fill"
        case .cancelled: return "slash.circle.fill"
        }
    }

    static func color(_ status: AgentTaskRecord.Status) -> Color {
        switch status {
        case .succeeded: return .green
        case .degraded, .awaitingConfirmation, .waitingConfirmation, .paused:
            return .orange
        case .failed: return .red
        case .running: return Theme.accentDeep
        case .noData, .cancelled: return .secondary
        }
    }
}

/// Compact real step row: status icon, title, status label, result
/// summary, demo/local/model badges and any error — all from the
/// recorded AgentStepRecord, nothing embellished.
struct AgentStepRow: View {
    let step: AgentStepRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: AgentStepPresentation.icon(step.status))
                    .font(.caption)
                    .foregroundStyle(AgentStepPresentation.color(step.status))
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(step.title.isEmpty ? step.toolID : step.title)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.primary)
                        Text(step.status.label)
                            .font(.caption2.bold())
                            .foregroundStyle(
                                AgentStepPresentation.color(step.status))
                    }
                    if !step.toolID.isEmpty && step.toolID != step.title {
                        Text("工具：\(step.toolID)")
                            .font(.caption2)
                            .foregroundStyle(Color.secondary)
                    }
                }
                Spacer()
                Text(timeRange)
                    .font(.caption2).foregroundStyle(Color.secondary)
            }
            if !step.resultSummary.isEmpty {
                Text(step.resultSummary)
                    .font(.caption).foregroundStyle(Color.secondary)
                    .padding(.leading, 20)
            }
            if !badges.isEmpty {
                HStack(spacing: 6) {
                    ForEach(badges, id: \.self) { text in
                        Text(text)
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background((text == "示例数据"
                                         ? Color.orange : Color.secondary)
                                            .opacity(0.15), in: Capsule())
                            .foregroundStyle(text == "示例数据"
                                             ? Color.orange : Color.secondary)
                    }
                }
                .padding(.leading, 20)
            }
            if let error = step.errorMessage, !error.isEmpty {
                Text(error).font(.caption).foregroundStyle(Color.red)
                    .padding(.leading, 20)
            }
        }
    }

    private var badges: [String] {
        var result: [String] = []
        if step.usedDemoData { result.append("示例数据") }
        if step.usedLocalTemplate { result.append("本地模板") }
        if step.usedModel {
            result.append(step.modelName ?? "AI 模型")
        }
        return result
    }

    private var timeRange: String {
        let start = step.startedAt.formatted(date: .omitted, time: .shortened)
        guard let finished = step.finishedAt else { return start }
        let finish = finished.formatted(date: .omitted, time: .shortened)
        return finish == start ? start : "\(start)–\(finish)"
    }
}

// MARK: - Task records

/// Task execution records: original request, the model actually used (or
/// an explicit local-template note), and per-step records with honest
/// status icons. Legacy records without stepRecords show their old step
/// strings with grey dots — never a green check they did not earn.
/// Colours are semantic, so the sheet follows the app appearance.
struct TaskRecordsView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss

    var body: some View {
        NavigationStack {
            List {
                if store.agentTasks.isEmpty {
                    Text("暂无任务记录。和 小轻 对话后，每次执行的步骤会记录在这里。")
                        .foregroundStyle(Color.secondary)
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
                    Text("原始请求").font(.caption2)
                        .foregroundStyle(Color.secondary)
                    Text(task.prompt).font(.subheadline.bold())
                        .foregroundStyle(Color.primary)
                }
                Spacer()
                Text(task.status.label).font(.caption.bold())
                    .foregroundStyle(AgentStepPresentation.color(task.status))
            }
            modelLine(task)
            if !task.stepRecords.isEmpty {
                ForEach(task.stepRecords) { step in
                    AgentStepRow(step: step)
                }
            } else if !task.steps.isEmpty {
                Text("旧版记录（无逐步状态）")
                    .font(.caption2).foregroundStyle(Color.secondary)
                ForEach(Array(task.steps.enumerated()), id: \.offset) { _, step in
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "circle.fill")
                            .font(.system(size: 6))
                            .foregroundStyle(Color.secondary)
                            .padding(.top, 4)
                        Text(step).font(.caption)
                            .foregroundStyle(Color.secondary)
                    }
                }
            } else {
                Text("暂无步骤记录").font(.caption)
                    .foregroundStyle(Color.secondary)
            }
            Text(Format.date(task.createdAt)).font(.caption2)
                .foregroundStyle(Color.secondary)
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func modelLine(_ task: AgentTaskRecord) -> some View {
        if task.usedModel {
            HStack(spacing: 6) {
                Label("模型：\(task.modelName ?? "未知模型")",
                      systemImage: "cpu")
                    .font(.caption).foregroundStyle(Color.secondary)
                if task.usedLocalTemplate {
                    Text("含本地模板降级")
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.orange.opacity(0.15), in: Capsule())
                        .foregroundStyle(Color.orange)
                }
            }
        } else {
            Label("本地模板 · 未调用 AI 模型", systemImage: "doc.text")
                .font(.caption).foregroundStyle(Color.secondary)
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
