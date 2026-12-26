import Foundation
import SwiftUI

/// Agent execution engine with real model Tool Calling.
///
/// Flow (model configured): the model receives tool schemas, chooses tools,
/// tool results are returned to the model, and it plans the next step, up
/// to `maxSteps` rounds. Write actions never execute inside the loop: they
/// become a saved PendingAction and only run once after explicit user
/// confirmation (idempotent — replaying confirmation does not re-run).
///
/// Flow (no API key): deterministic local keyword routing over the same
/// tool registry, clearly labelled as local-template mode. A local run is
/// never marked as a model success: its final status is degraded / noData /
/// failed / awaitingConfirmation according to the real tool outcomes.
///
/// Truthfulness: every step writes an AgentStepRecord. `usedModel` and
/// `modelName` are recorded only after the responder actually returned;
/// `modelStatusText` shows a provider/model only while calling it or after
/// a call really succeeded. Notifications are worded by the real final
/// status, never unconditionally "任务完成".
///
/// Concurrency: every run carries a generation token. Cancelling bumps the
/// generation, so late callbacks from an old task cannot overwrite the
/// state of a newer task.
/// Truthful activity phase for the Agent status capsule. `thinking` is
/// set only immediately before a real model request, `executing` only
/// while a tool (or the dispatch into one) is really running, and the
/// terminal phases come from the aggregate task status in finalizeTask.
/// A fresh launch starts at `idle`, so a previous session's outcome is
/// never presented as the current status.
enum AgentCapsulePhase: Equatable {
    case idle, thinking, executing, awaitingConfirmation
    case succeeded, degraded, noData, failed, cancelled
}

@MainActor
final class AgentEngine: ObservableObject {
    typealias ModelResponder = (ModelConfig, [AgentMessage], [AgentTool],
                                @escaping (String) -> Void) async throws -> ModelTurnResult

    @Published var state: MascotState = .idle
    @Published var statusText: String = "待机中"
    /// Truthful top-of-screen model status: "尚未配置模型" when no key is
    /// configured, "本地模板 · 未调用 AI 模型" before the first real call,
    /// "正在调用 X" during a call, and provider/model only after a call
    /// really returned.
    @Published var modelStatusText: String = "尚未配置模型"
    @Published var isRunning = false
    @Published var isPaused = false
    /// Saved write action awaiting confirmation (nil when none).
    @Published var pendingAction: PendingAction?
    @Published var lastError: String = ""
    /// Capsule phase / current tool title / local-template flag of the
    /// latest run, exposed for the status capsule (see AgentCapsulePhase).
    @Published private(set) var capsulePhase: AgentCapsulePhase = .idle
    @Published private(set) var currentStepTitle: String?
    @Published private(set) var lastRunUsedLocalTemplate = false
    @Published private(set) var lastRunUsedModel = false

    /// Back-compat summary for views.
    var pendingConfirmation: String? { pendingAction?.summary }

    static let maxSteps = 8
    static let noModelHint = "尚未配置模型，请先在设置中配置 API Key。"

    private let store: AppStore
    private let douyin: DouyinManager
    private let responder: ModelResponder
    /// True when a responder was injected (unit tests); counts as model-ready.
    private let hasInjectedResponder: Bool
    private var currentTask: Task<Void, Never>?
    private var currentTaskID: String?
    private var generation = 0
    private var lastPrompt: String = ""
    /// Set only after a responder call really returned in this session.
    private var hasModelSucceeded = false
    private var lastModelDisplay: String?
    /// In-memory continuation for resuming the model loop after confirmation.
    private var continuation: (actionID: String, taskID: String,
                               messages: [AgentMessage], prompt: String)?

    init(store: AppStore, douyin: DouyinManager, responder: ModelResponder? = nil) {
        self.store = store
        self.douyin = douyin
        self.hasInjectedResponder = responder != nil
        self.responder = responder ?? { config, messages, tools, onDelta in
            try await AgentProviderClient.sendWithTools(
                config: config, messages: messages, tools: tools, onDelta: onDelta)
        }
        // Restore a still-pending action after relaunch (confirmation then
        // executes the saved action once, without model continuation).
        pendingAction = store.pendingActions.first(where: { $0.status == .pending })
        if pendingAction != nil {
            capsulePhase = .awaitingConfirmation
        }
        refreshModelStatusText()
    }

    /// Whether the selected model has an API key (UI entry-point state).
    var isModelConfigured: Bool { hasModelKey }

    private var hasModelKey: Bool {
        hasInjectedResponder
            || !AgentProviderClient.apiKey(for: store.selectedModel).isEmpty
    }

    /// Recompute the idle model status (e.g. after the user saves a key in
    /// Settings). Never claims a model was called before one really was.
    func refreshModelStatusText() {
        guard !isRunning else { return }
        if !hasModelKey {
            modelStatusText = "尚未配置模型"
        } else if hasModelSucceeded, let display = lastModelDisplay {
            modelStatusText = display
        } else {
            modelStatusText = "本地模板 · 未调用 AI 模型"
        }
    }

    // MARK: - Public controls

    func send(_ rawPrompt: String) {
        let prompt = rawPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, !isRunning else { return }
        lastPrompt = prompt
        refreshModelStatusText()
        store.chatMessages.append(ChatMessage(role: .user, text: prompt))
        store.save()
        startRun(prompt: prompt)
    }

    /// Execute the saved pending action exactly once. Replaying confirmation
    /// after consumption is a no-op. Returns true when an action ran.
    @discardableResult
    func confirmPending() async -> Bool {
        guard let action = pendingAction, action.status == .pending else {
            return false
        }
        // Mark consumed BEFORE executing: idempotency barrier.
        var consumed = action
        consumed.status = .consumed
        store.updatePendingAction(consumed)
        pendingAction = nil
        let taskID = action.taskID
        guard let tool = AgentToolRegistry.tool(id: action.toolName) else {
            appendStepRecord(
                AgentStepRecord(toolID: action.toolName, title: "待确认动作",
                                status: .failed,
                                resultSummary: "工具「\(action.toolName)」不存在，动作已取消",
                                finishedAt: Date(),
                                errorMessage: "未知工具：\(action.toolName)"),
                taskID: taskID)
            appendAssistant("待确认动作的工具「\(action.toolName)」不存在，已取消该动作。")
            finalizeTask(taskID: taskID, status: .failed)
            return false
        }
        capsulePhase = .executing
        currentStepTitle = tool.title
        let args = ToolCallingCodec.parseArgumentsJSON(action.argumentsJSON)
        let prompt = lastPrompt.isEmpty ? taskPrompt(taskID: taskID) : lastPrompt
        let startedAt = Date()
        let outcome = await tool.runOutcome(store, douyin, prompt, args)
        updateAwaitingStep(taskID: taskID, tool: tool, outcome: outcome,
                           startedAt: startedAt)
        store.save()
        if let cont = continuation, cont.actionID == action.id {
            continuation = nil
            var messages = cont.messages
            messages.append(AgentMessage(role: "tool", content: outcome.text,
                                         toolCallID: action.id, toolName: action.toolName))
            appendAssistant("已确认并执行：\(action.summary)\n\(outcome.text)")
            setTaskStatus(taskID: taskID, status: .running)
            resumeModelLoop(prompt: cont.prompt, taskID: cont.taskID, messages: messages)
        } else {
            appendAssistant("已确认并执行：\(action.summary)\n\(outcome.text)")
            finalizeTask(taskID: taskID, status: aggregateStatus(taskID: taskID))
        }
        return true
    }

    func cancelPending() {
        guard let action = pendingAction else { return }
        var cancelled = action
        cancelled.status = .cancelled
        store.updatePendingAction(cancelled)
        pendingAction = nil
        continuation = nil
        updateAwaitingStepStatus(taskID: action.taskID, toolID: action.toolName,
                                 status: .cancelled, summary: "用户已取消，未执行")
        setTaskStatus(taskID: action.taskID, status: .cancelled, finished: true)
        capsulePhase = .cancelled
        currentStepTitle = nil
        state = .idle
        statusText = "已取消"
        appendAssistant("已取消该动作，未执行任何写操作。")
    }

    func cancelRunning() {
        if isRunning, let taskID = currentTaskID {
            appendStepRecord(
                AgentStepRecord(toolID: "system", title: "用户取消任务",
                                status: .cancelled, resultSummary: "任务已取消",
                                finishedAt: Date()),
                taskID: taskID)
            setTaskStatus(taskID: taskID, status: .cancelled, finished: true)
        }
        // Bump generation first: any late callback from the old task is
        // recognised as stale and dropped.
        if isRunning {
            capsulePhase = .cancelled
            currentStepTitle = nil
        }
        generation += 1
        currentTask?.cancel()
        currentTask = nil
        isRunning = false
        isPaused = false
        state = .idle
        statusText = "已取消"
        refreshModelStatusText()
    }

    func pauseRunning() {
        guard isRunning, !isPaused else { return }
        isPaused = true
        statusText = "已暂停（步间生效）"
        if let taskID = currentTaskID {
            setTaskStatus(taskID: taskID, status: .paused)
        }
    }

    func resumeRunning() {
        guard isPaused else { return }
        isPaused = false
        statusText = "正在执行任务"
        if let taskID = currentTaskID {
            setTaskStatus(taskID: taskID, status: .running)
        }
    }

    func retryLast() {
        guard !lastPrompt.isEmpty, !isRunning else { return }
        startRun(prompt: lastPrompt)
    }

    // MARK: - Run lifecycle

    private func startRun(prompt: String) {
        generation += 1
        let gen = generation
        isRunning = true
        isPaused = false
        capsulePhase = .executing
        currentStepTitle = nil
        lastRunUsedLocalTemplate = false
        lastRunUsedModel = false
        state = .thinking
        statusText = "正在思考"
        lastError = ""
        var record = AgentTaskRecord(prompt: prompt)
        record.generation = gen
        store.agentTasks.append(record)
        store.save()
        let taskID = record.id
        currentTaskID = taskID
        currentTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.execute(prompt: prompt, taskID: taskID, generation: gen)
        }
    }

    private func resumeModelLoop(prompt: String, taskID: String, messages: [AgentMessage]) {
        generation += 1
        let gen = generation
        isRunning = true
        isPaused = false
        capsulePhase = .executing
        currentStepTitle = nil
        state = .thinking
        statusText = "正在思考"
        currentTaskID = taskID
        currentTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.modelLoop(prompt: prompt, taskID: taskID,
                                 generation: gen, messages: messages, startStep: 1)
        }
    }

    private func isCurrent(_ gen: Int) -> Bool {
        gen == generation && !Task.isCancelled
    }

    private func waitWhilePaused(generation gen: Int) async {
        while isPaused && isCurrent(gen) {
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
    }

    // MARK: - Step / task recording

    private func taskIndex(taskID: String) -> Int? {
        store.agentTasks.firstIndex(where: { $0.id == taskID })
    }

    private func taskPrompt(taskID: String) -> String {
        guard let i = taskIndex(taskID: taskID) else { return "" }
        return store.agentTasks[i].prompt
    }

    static func truncatedSummary(_ text: String, limit: Int = 120) -> String {
        let singleLine = text
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespaces)
        if singleLine.count <= limit { return singleLine }
        return String(singleLine.prefix(limit)) + "…"
    }

    /// Derive task-level model/template flags from the real step records.
    /// modelName comes only from a step where the model really returned.
    private func syncTaskFlags(index i: Int) {
        let records = store.agentTasks[i].stepRecords
        if let modelStep = records.last(where: { $0.usedModel }) {
            store.agentTasks[i].usedModel = true
            if let name = modelStep.modelName {
                store.agentTasks[i].modelName = name
            }
        }
        if records.contains(where: { $0.usedLocalTemplate }) {
            store.agentTasks[i].usedLocalTemplate = true
        }
    }

    private func appendStepRecord(_ record: AgentStepRecord, taskID: String) {
        guard let i = taskIndex(taskID: taskID) else { return }
        store.agentTasks[i].stepRecords.append(record)
        var line = "\(record.title)（\(record.status.label)）"
        if !record.resultSummary.isEmpty {
            line += "：\(record.resultSummary)"
        }
        store.agentTasks[i].steps.append(line)
        syncTaskFlags(index: i)
        store.save()
    }

    private func addStepRecord(_ record: AgentStepRecord, taskID: String,
                               generation gen: Int) {
        guard gen == generation else { return }
        appendStepRecord(record, taskID: taskID)
    }

    /// Meta / narrative step (toolID "system" or "local"); excluded from
    /// the aggregate outcome by AgentTaskRecord.aggregateStatus.
    private func addStep(_ text: String, taskID: String, generation gen: Int,
                         toolID: String = "system",
                         status: AgentTaskRecord.Status = .succeeded,
                         usedLocalTemplate: Bool = false,
                         errorMessage: String? = nil) {
        addStepRecord(
            AgentStepRecord(toolID: toolID, title: text, status: status,
                            resultSummary: Self.truncatedSummary(text),
                            usedLocalTemplate: usedLocalTemplate,
                            finishedAt: Date(), errorMessage: errorMessage),
            taskID: taskID, generation: gen)
    }

    private func recordToolOutcome(tool: AgentTool, outcome: ToolOutcome,
                                   startedAt: Date, taskID: String,
                                   generation gen: Int) {
        addStepRecord(
            AgentStepRecord(toolID: tool.id, title: tool.title,
                            status: outcome.status,
                            resultSummary: Self.truncatedSummary(outcome.text),
                            usedLocalTemplate: outcome.usedLocalTemplate,
                            usedDemoData: outcome.usedDemoData,
                            startedAt: startedAt, finishedAt: Date(),
                            errorMessage: outcome.errorMessage),
            taskID: taskID, generation: gen)
    }

    /// After confirmation, the awaiting step becomes the real outcome step
    /// (so the aggregate no longer sees a dangling 等待确认）.
    private func updateAwaitingStep(taskID: String, tool: AgentTool,
                                    outcome: ToolOutcome, startedAt: Date) {
        guard let i = taskIndex(taskID: taskID) else { return }
        if let j = store.agentTasks[i].stepRecords.lastIndex(where: {
            $0.toolID == tool.id && $0.status.isAwaitingConfirmation
        }) {
            store.agentTasks[i].stepRecords[j].status = outcome.status
            store.agentTasks[i].stepRecords[j].resultSummary =
                Self.truncatedSummary(outcome.text)
            store.agentTasks[i].stepRecords[j].usedLocalTemplate =
                store.agentTasks[i].stepRecords[j].usedLocalTemplate
                || outcome.usedLocalTemplate
            store.agentTasks[i].stepRecords[j].usedDemoData = outcome.usedDemoData
            store.agentTasks[i].stepRecords[j].startedAt = startedAt
            store.agentTasks[i].stepRecords[j].finishedAt = Date()
            store.agentTasks[i].stepRecords[j].errorMessage = outcome.errorMessage
            store.agentTasks[i].steps.append(
                "确认执行：\(tool.title)（\(outcome.status.label)）")
            syncTaskFlags(index: i)
            store.save()
        } else {
            appendStepRecord(
                AgentStepRecord(toolID: tool.id, title: tool.title,
                                status: outcome.status,
                                resultSummary: Self.truncatedSummary(outcome.text),
                                usedLocalTemplate: outcome.usedLocalTemplate,
                                usedDemoData: outcome.usedDemoData,
                                startedAt: startedAt, finishedAt: Date(),
                                errorMessage: outcome.errorMessage),
                taskID: taskID)
        }
    }

    private func updateAwaitingStepStatus(taskID: String, toolID: String,
                                          status: AgentTaskRecord.Status,
                                          summary: String) {
        guard let i = taskIndex(taskID: taskID) else { return }
        if let j = store.agentTasks[i].stepRecords.lastIndex(where: {
            $0.toolID == toolID && $0.status.isAwaitingConfirmation
        }) {
            store.agentTasks[i].stepRecords[j].status = status
            store.agentTasks[i].stepRecords[j].resultSummary = summary
            store.agentTasks[i].stepRecords[j].finishedAt = Date()
            store.agentTasks[i].steps.append("\(summary)（\(status.label)）")
            store.save()
        }
    }

    private func setTaskStatus(taskID: String, status: AgentTaskRecord.Status,
                               finished: Bool = false) {
        guard let i = taskIndex(taskID: taskID) else { return }
        store.agentTasks[i].status = status
        store.agentTasks[i].finishedAt = finished ? Date() : nil
        store.save()
    }

    private func aggregateStatus(taskID: String) -> AgentTaskRecord.Status {
        guard let i = taskIndex(taskID: taskID) else { return .failed }
        return AgentTaskRecord.aggregateStatus(
            stepRecords: store.agentTasks[i].stepRecords,
            usedLocalTemplate: store.agentTasks[i].usedLocalTemplate)
    }

    static func notificationTitle(for status: AgentTaskRecord.Status) -> String? {
        switch status {
        case .succeeded: return "Agent 任务完成"
        case .degraded: return "Agent 任务降级完成"
        case .noData: return "Agent 任务无数据"
        case .failed: return "Agent 任务失败"
        case .awaitingConfirmation, .waitingConfirmation: return "Agent 等待确认"
        case .cancelled: return "Agent 任务已取消"
        case .running, .paused: return nil
        }
    }

    /// Single exit point for a run segment: records the real final status,
    /// presentation, and a status-worded notification (deduplicated in
    /// AppStore.notify).
    private func finalizeTask(taskID: String, status: AgentTaskRecord.Status) {
        var prompt = ""
        if let i = taskIndex(taskID: taskID) {
            syncTaskFlags(index: i)
            store.agentTasks[i].status = status
            store.agentTasks[i].finishedAt =
                status.isAwaitingConfirmation ? nil : Date()
            prompt = store.agentTasks[i].prompt
            lastRunUsedLocalTemplate = store.agentTasks[i].usedLocalTemplate
            lastRunUsedModel = store.agentTasks[i].usedModel
        }
        if !status.isAwaitingConfirmation {
            currentStepTitle = nil
        }
        store.save()
        isRunning = false
        isPaused = false
        switch status {
        case .succeeded:
            capsulePhase = .succeeded
            state = .success
            statusText = "任务已完成"
        case .degraded:
            capsulePhase = .degraded
            state = .degraded
            statusText = "降级完成"
        case .noData:
            capsulePhase = .noData
            state = .noData
            statusText = "无数据"
        case .failed:
            capsulePhase = .failed
            state = .failure
            statusText = "任务执行失败"
        case .awaitingConfirmation, .waitingConfirmation:
            capsulePhase = .awaitingConfirmation
            state = .waiting
            statusText = "正在等待确认"
        case .cancelled:
            capsulePhase = .cancelled
            state = .idle
            statusText = "已取消"
        case .running, .paused:
            break
        }
        if let title = Self.notificationTitle(for: status) {
            store.notify(title: title, body: String(prompt.prefix(60)))
        }
    }

    private func finish(_ status: AgentTaskRecord.Status, taskID: String,
                        generation gen: Int) {
        guard gen == generation else { return }
        finalizeTask(taskID: taskID, status: status)
    }

    private func appendAssistant(_ text: String) {
        store.chatMessages.append(ChatMessage(role: .assistant, text: text))
        store.save()
    }

    private func execute(prompt: String, taskID: String, generation gen: Int) async {
        if hasModelKey {
            var messages = [AgentMessage(role: "system", content: Self.systemPrompt)]
            for msg in store.chatMessages.suffix(12) {
                messages.append(AgentMessage(role: msg.role.rawValue, content: msg.text))
            }
            await modelLoop(prompt: prompt, taskID: taskID, generation: gen,
                            messages: messages, startStep: 0)
        } else {
            await localLoop(prompt: prompt, taskID: taskID, generation: gen)
        }
    }

    static let systemPrompt = """
    你是轻抖的 AI Agent「小轻」。你可以使用提供的工具读取真实授权数据与本地数据，\
    根据工具结果决定下一步，不要编造账号数据。抖音推荐流、私信、评论发布等官方未开放的\
    功能要如实说明。当前没有视觉模型，看不到图片内容，涉及图片时要如实说明并降级处理。\
    写操作工具会先请用户确认。回答简洁、中文。
    """

    // MARK: - Model tool-calling loop

    private func modelLoop(prompt: String, taskID: String, generation gen: Int,
                           messages initial: [AgentMessage], startStep: Int) async {
        var messages = initial
        let config = store.selectedModel
        let tools = AgentToolRegistry.describedTools
        for stepIndex in startStep..<Self.maxSteps {
            await waitWhilePaused(generation: gen)
            guard isCurrent(gen) else { return }
            state = .thinking
            capsulePhase = .thinking
            currentStepTitle = nil
            statusText = stepIndex == 0 ? "正在思考" : "正在规划下一步（第 \(stepIndex + 1) 步）"
            modelStatusText = "正在调用 \(config.provider.rawValue) / \(config.model)"
            let startedAt = Date()
            let streamed = StreamBox()
            do {
                let result = try await responder(config, messages, tools) { [weak self] delta in
                    Task { @MainActor in
                        guard let self, self.isCurrent(gen) else { return }
                        streamed.append(delta, store: self.store)
                    }
                }
                guard isCurrent(gen) else { return }
                // Let queued delta updates land before deciding.
                try? await Task.sleep(nanoseconds: 120_000_000)
                guard isCurrent(gen) else { return }
                // The responder really returned: only now may the task and
                // the top status claim this provider/model.
                hasModelSucceeded = true
                lastModelDisplay = "\(config.provider.rawValue) / \(config.model)"
                modelStatusText = lastModelDisplay ?? modelStatusText
                switch result {
                case .text(let text):
                    let finalText = streamed.text.isEmpty ? text : streamed.text
                    if streamed.messageIndex == nil {
                        appendAssistant(finalText.isEmpty ? "（模型未返回内容）" : finalText)
                    } else {
                        store.save()
                    }
                    addStepRecord(
                        AgentStepRecord(
                            toolID: "model", title: "模型回复",
                            status: finalText.isEmpty ? .degraded : .succeeded,
                            usedModel: true, modelName: config.model,
                            resultSummary: finalText.isEmpty
                                ? "模型未返回内容"
                                : Self.truncatedSummary(finalText),
                            startedAt: startedAt, finishedAt: Date()),
                        taskID: taskID, generation: gen)
                    finish(aggregateStatus(taskID: taskID),
                           taskID: taskID, generation: gen)
                    return
                case .toolCalls(let calls, let assistantText):
                    addStepRecord(
                        AgentStepRecord(
                            toolID: "model", title: "模型规划",
                            status: .succeeded,
                            usedModel: true, modelName: config.model,
                            resultSummary: "请求调用工具："
                                + calls.map { $0.name }.joined(separator: "、"),
                            startedAt: startedAt, finishedAt: Date()),
                        taskID: taskID, generation: gen)
                    messages.append(AgentMessage(role: "assistant",
                                                 content: assistantText,
                                                 toolCalls: calls))
                    for call in calls {
                        await waitWhilePaused(generation: gen)
                        guard isCurrent(gen) else { return }
                        guard let tool = AgentToolRegistry.tool(id: call.name) else {
                            addStepRecord(
                                AgentStepRecord(
                                    toolID: call.name,
                                    title: "未知工具「\(call.name)」",
                                    status: .failed,
                                    resultSummary: "工具 \(call.name) 不存在，已回传错误",
                                    finishedAt: Date(),
                                    errorMessage: "未知工具：\(call.name)"),
                                taskID: taskID, generation: gen)
                            messages.append(AgentMessage(
                                role: "tool", content: "错误：工具 \(call.name) 不存在。",
                                toolCallID: call.id, toolName: call.name))
                            continue
                        }
                        if tool.needsConfirmation {
                            // Save the exact action; do not execute yet.
                            let action = PendingAction(
                                id: call.id, taskID: taskID, toolName: tool.id,
                                argumentsJSON: call.argumentsJSON,
                                summary: "\(tool.title)：\(call.arguments.values.first ?? prompt)")
                            store.addPendingAction(action)
                            pendingAction = action
                            continuation = (actionID: action.id, taskID: taskID,
                                            messages: messages, prompt: prompt)
                            state = .waiting
                            capsulePhase = .awaitingConfirmation
                            currentStepTitle = tool.title
                            statusText = "正在等待确认"
                            addStepRecord(
                                AgentStepRecord(
                                    toolID: tool.id, title: tool.title,
                                    status: .awaitingConfirmation,
                                    resultSummary: Self.truncatedSummary(action.summary)),
                                taskID: taskID, generation: gen)
                            appendAssistant("我准备执行「\(action.summary)」。这是会影响账号或他人的写操作，确认后我只执行这一个已保存的动作；官方未开放的功能不会假装已发送。")
                            finish(.awaitingConfirmation, taskID: taskID, generation: gen)
                            return
                        }
                        state = .working
                        capsulePhase = .executing
                        currentStepTitle = tool.title
                        statusText = "正在执行：\(tool.title)"
                        let toolStartedAt = Date()
                        let outcome = await tool.runOutcome(store, douyin, prompt,
                                                            call.arguments)
                        store.save()
                        recordToolOutcome(tool: tool, outcome: outcome,
                                          startedAt: toolStartedAt,
                                          taskID: taskID, generation: gen)
                        messages.append(AgentMessage(role: "tool",
                                                     content: outcome.text,
                                                     toolCallID: call.id,
                                                     toolName: call.name))
                    }
                }
            } catch {
                guard isCurrent(gen) else { return }
                state = .failure
                statusText = "任务执行失败"
                lastError = error.localizedDescription
                modelStatusText = "模型调用失败，未获得回复"
                addStepRecord(
                    AgentStepRecord(
                        toolID: "model", title: "模型调用",
                        status: .failed,
                        resultSummary: Self.truncatedSummary(error.localizedDescription),
                        startedAt: startedAt, finishedAt: Date(),
                        errorMessage: error.localizedDescription),
                    taskID: taskID, generation: gen)
                appendAssistant("模型调用失败：\(error.localizedDescription)\n请检查设置中的 API Key、Base URL 与模型名，或点重试。")
                finish(.failed, taskID: taskID, generation: gen)
                return
            }
        }
        guard isCurrent(gen) else { return }
        appendAssistant("已达到最大执行步数（\(Self.maxSteps) 步），任务停止。可以把需求拆小一点再试。")
        addStep("达到最大步数停止", taskID: taskID, generation: gen,
                status: .failed, errorMessage: "达到最大执行步数")
        finish(.failed, taskID: taskID, generation: gen)
    }

    // MARK: - Local deterministic mode (no API key, clearly labelled)

    private func localLoop(prompt: String, taskID: String, generation gen: Int) async {
        modelStatusText = "尚未配置模型"
        if let i = taskIndex(taskID: taskID) {
            store.agentTasks[i].usedLocalTemplate = true
            store.agentTasks[i].usedModel = false
            store.agentTasks[i].modelName = nil
            store.save()
        }
        addStep("本地模板模式（尚未配置模型）", taskID: taskID, generation: gen,
                toolID: "local", status: .degraded, usedLocalTemplate: true)
        let tools = AgentToolRegistry.match(prompt: prompt)
        var results: [String] = []
        for tool in tools {
            await waitWhilePaused(generation: gen)
            guard isCurrent(gen) else { return }
            if tool.needsConfirmation {
                let args = Self.localArguments(for: tool.id, prompt: prompt)
                let action = PendingAction(
                    taskID: taskID, toolName: tool.id,
                    argumentsJSON: ToolCallingCodec.argumentsJSON(args),
                    summary: "\(tool.title)：\(args.values.first ?? prompt)")
                store.addPendingAction(action)
                pendingAction = action
                state = .waiting
                capsulePhase = .awaitingConfirmation
                currentStepTitle = tool.title
                statusText = "正在等待确认"
                addStepRecord(
                    AgentStepRecord(
                        toolID: tool.id, title: tool.title,
                        status: .awaitingConfirmation,
                        resultSummary: Self.truncatedSummary(action.summary),
                        usedLocalTemplate: true),
                    taskID: taskID, generation: gen)
                let preview = results.isEmpty
                    ? "我准备执行「\(action.summary)」，确认后只执行这一个已保存的动作。"
                    : results.joined(separator: "\n\n")
                        + "\n\n另外我准备执行「\(action.summary)」，确认后只执行这一个已保存的动作。"
                appendAssistant(preview + "\n\n" + Self.noModelHint)
                finish(.awaitingConfirmation, taskID: taskID, generation: gen)
                return
            }
            state = .working
            capsulePhase = .executing
            currentStepTitle = tool.title
            statusText = "正在执行：\(tool.title)"
            let startedAt = Date()
            let outcome = await tool.runOutcome(
                store, douyin, prompt,
                Self.localArguments(for: tool.id, prompt: prompt))
            store.save()
            recordToolOutcome(tool: tool, outcome: outcome, startedAt: startedAt,
                              taskID: taskID, generation: gen)
            results.append(outcome.text)
        }
        guard isCurrent(gen) else { return }
        let answer: String
        if results.isEmpty {
            var text = "我是小轻。" + Self.noModelHint
                + "我先用本地工具帮你处理账号数据、收藏整理、文案草稿等。"
                + "在「设置 → Agent 模型」填入 OpenAI / DeepSeek / Gemini / Claude 或任意 OpenAI 兼容服务的 Key 后，我就能用 Tool Calling 自主规划多步骤任务。"
                + "\n\n你可以试试：「分析我最近十条作品」「整理我的收藏」「帮我总结这个视频」。"
            if ["图片", "照片", "看图", "这张图", "截图"].contains(where: { prompt.contains($0) }) {
                text += "\n注意：当前没有视觉模型，我看不到图片内容，只能按文字处理。"
            }
            answer = text
        } else {
            answer = results.joined(separator: "\n\n")
                + "\n\n" + Self.noModelHint
                + "\n（以上为本地工具结果，未调用 AI 模型。）"
        }
        appendAssistant(answer)
        finish(aggregateStatus(taskID: taskID), taskID: taskID, generation: gen)
    }

    private static func localArguments(for toolID: String, prompt: String) -> [String: String] {
        switch toolID {
        case "publishDraft":
            return ["title": AgentToolRegistry.extractTopic(prompt)]
        case "commentDraft", "messageDraft":
            return ["text": AgentToolRegistry.extractTopic(prompt)]
        case "works":
            // 「最近十条」/「最近 5 条」in local mode really limits the list.
            if let limit = Self.promptWorksLimit(prompt) {
                return ["limit": String(limit)]
            }
            return [:]
        default:
            return [:]
        }
    }

    /// Parse an explicit count from prompts like 最近十条 / 最近5条作品.
    static func promptWorksLimit(_ prompt: String) -> Int? {
        let chinese: [String: Int] = ["一": 1, "二": 2, "两": 2, "三": 3, "四": 4,
                                      "五": 5, "六": 6, "七": 7, "八": 8,
                                      "九": 9, "十": 10]
        for (word, value) in chinese where prompt.contains("\(word)条") {
            return value
        }
        var digits = ""
        for ch in prompt {
            if ch.isNumber { digits.append(ch) }
            else if ch == "条", let value = Int(digits), value > 0 {
                return value
            } else if !digits.isEmpty && ch != " " {
                digits = ""
            }
        }
        return nil
    }
}

/// Reference box for streamed assistant text (avoids capturing a var).
@MainActor
final class StreamBox {
    private(set) var text = ""
    private(set) var messageIndex: Int?
    func append(_ delta: String, store: AppStore) {
        text += delta
        if let index = messageIndex, index < store.chatMessages.count {
            store.chatMessages[index].text += delta
        } else {
            store.chatMessages.append(ChatMessage(role: .assistant, text: delta))
            messageIndex = store.chatMessages.count - 1
        }
    }
}
