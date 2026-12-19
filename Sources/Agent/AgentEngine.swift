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
/// tool registry, clearly labelled as local mode.
///
/// Concurrency: every run carries a generation token. Cancelling bumps the
/// generation, so late callbacks from an old task cannot overwrite the
/// state of a newer task.
@MainActor
final class AgentEngine: ObservableObject {
    typealias ModelResponder = (ModelConfig, [AgentMessage], [AgentTool],
                                @escaping (String) -> Void) async throws -> ModelTurnResult

    @Published var state: MascotState = .idle
    @Published var statusText: String = "待机中"
    @Published var isRunning = false
    @Published var isPaused = false
    /// Saved write action awaiting confirmation (nil when none).
    @Published var pendingAction: PendingAction?
    @Published var lastError: String = ""

    /// Back-compat summary for views.
    var pendingConfirmation: String? { pendingAction?.summary }

    static let maxSteps = 8

    private let store: AppStore
    private let douyin: DouyinManager
    private let responder: ModelResponder
    /// True when a responder was injected (unit tests); counts as model-ready.
    private let hasInjectedResponder: Bool
    private var currentTask: Task<Void, Never>?
    private var generation = 0
    private var lastPrompt: String = ""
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
    }

    // MARK: - Public controls

    func send(_ rawPrompt: String) {
        let prompt = rawPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, !isRunning else { return }
        lastPrompt = prompt
        store.chatMessages.append(ChatMessage(role: .user, text: prompt))
        store.save()
        startRun(prompt: prompt)
    }

    /// Execute the saved pending action exactly once. Replaying confirmation
    /// after consumption is a no-op. Returns true when an action ran.
    @discardableResult
    func confirmPending() -> Bool {
        guard let action = pendingAction, action.status == .pending else {
            return false
        }
        // Mark consumed BEFORE executing: idempotency barrier.
        var consumed = action
        consumed.status = .consumed
        store.updatePendingAction(consumed)
        pendingAction = nil
        guard let tool = AgentToolRegistry.tool(id: action.toolName) else {
            appendAssistant("待确认动作的工具「\(action.toolName)」不存在，已取消该动作。")
            return false
        }
        let args = ToolCallingCodec.parseArgumentsJSON(action.argumentsJSON)
        let result = tool.run(store, douyin, lastPrompt, args)
        store.save()
        if let cont = continuation, cont.actionID == action.id {
            continuation = nil
            var messages = cont.messages
            messages.append(AgentMessage(role: "tool", content: result,
                                         toolCallID: action.id, toolName: action.toolName))
            appendAssistant("已确认并执行：\(action.summary)\n\(result)")
            resumeModelLoop(prompt: cont.prompt, taskID: cont.taskID, messages: messages)
        } else {
            state = .success
            statusText = "任务已完成"
            appendAssistant("已确认并执行：\(action.summary)\n\(result)")
        }
        return true
    }

    func cancelPending() {
        if var action = pendingAction {
            action.status = .cancelled
            store.updatePendingAction(action)
        }
        pendingAction = nil
        continuation = nil
        state = .idle
        statusText = "已取消"
        appendAssistant("已取消该动作，未执行任何写操作。")
    }

    func cancelRunning() {
        // Bump generation first: any late callback from the old task is
        // recognised as stale and dropped.
        generation += 1
        currentTask?.cancel()
        currentTask = nil
        isRunning = false
        isPaused = false
        state = .idle
        statusText = "已取消"
    }

    func pauseRunning() {
        guard isRunning, !isPaused else { return }
        isPaused = true
        statusText = "已暂停（步间生效）"
    }

    func resumeRunning() {
        guard isPaused else { return }
        isPaused = false
        statusText = "正在执行任务"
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
        state = .thinking
        statusText = "正在思考"
        lastError = ""
        var record = AgentTaskRecord(prompt: prompt)
        record.generation = gen
        store.agentTasks.append(record)
        store.save()
        let taskID = record.id
        currentTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.execute(prompt: prompt, taskID: taskID, generation: gen)
        }
    }

    private func resumeModelLoop(prompt: String, taskID: String, messages: [AgentMessage]) {
        generation += 1
        let gen = generation
        isRunning = true
        state = .thinking
        statusText = "正在思考"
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

    private func addStep(_ text: String, taskID: String, generation gen: Int) {
        guard gen == generation else { return }
        if let i = store.agentTasks.firstIndex(where: { $0.id == taskID }) {
            store.agentTasks[i].steps.append(text)
            store.save()
        }
    }

    private func finish(_ status: AgentTaskRecord.Status, taskID: String, generation gen: Int) {
        guard gen == generation else { return }
        if let i = store.agentTasks.firstIndex(where: { $0.id == taskID }) {
            store.agentTasks[i].status = status
        }
        store.save()
        isRunning = false
        isPaused = false
    }

    private func appendAssistant(_ text: String) {
        store.chatMessages.append(ChatMessage(role: .assistant, text: text))
        store.save()
    }

    private func execute(prompt: String, taskID: String, generation gen: Int) async {
        let config = store.selectedModel
        let hasKey = hasInjectedResponder
            || !AgentProviderClient.apiKey(for: config).isEmpty
        if hasKey {
            addStep("模型 Tool Calling：\(config.provider.rawValue) / \(config.model)",
                    taskID: taskID, generation: gen)
            var messages = [AgentMessage(role: "system", content: Self.systemPrompt)]
            for msg in store.chatMessages.suffix(12) {
                messages.append(AgentMessage(role: msg.role.rawValue, content: msg.text))
            }
            await modelLoop(prompt: prompt, taskID: taskID, generation: gen,
                            messages: messages, startStep: 0)
        } else {
            await localLoop(prompt: prompt, taskID: taskID, generation: gen)
        }
        if isCurrent(gen) {
            store.notify(title: "Agent 任务完成", body: String(prompt.prefix(60)))
        }
    }

    static let systemPrompt = """
    你是轻抖的 AI Agent「小轻」。你可以使用提供的工具读取真实授权数据与本地数据，\
    根据工具结果决定下一步，不要编造账号数据。抖音推荐流、私信、评论发布等官方未开放的\
    功能要如实说明。写操作工具会先请用户确认。回答简洁、中文。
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
            statusText = stepIndex == 0 ? "正在思考" : "正在规划下一步（第 \(stepIndex + 1) 步）"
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
                switch result {
                case .text(let text):
                    let finalText = streamed.text.isEmpty ? text : streamed.text
                    if streamed.messageIndex == nil {
                        appendAssistant(finalText.isEmpty ? "（模型未返回内容）" : finalText)
                    } else {
                        store.save()
                    }
                    state = .success
                    statusText = "任务已完成"
                    addStep("模型回复完成", taskID: taskID, generation: gen)
                    finish(.succeeded, taskID: taskID, generation: gen)
                    return
                case .toolCalls(let calls, let assistantText):
                    messages.append(AgentMessage(role: "assistant",
                                                 content: assistantText,
                                                 toolCalls: calls))
                    for call in calls {
                        await waitWhilePaused(generation: gen)
                        guard isCurrent(gen) else { return }
                        guard let tool = AgentToolRegistry.tool(id: call.name) else {
                            addStep("模型请求了未知工具「\(call.name)」，已回传错误",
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
                            statusText = "正在等待确认"
                            addStep("等待用户确认：\(action.summary)",
                                    taskID: taskID, generation: gen)
                            appendAssistant("我准备执行「\(action.summary)」。这是会影响账号或他人的写操作，确认后我只执行这一个已保存的动作；官方未开放的功能不会假装已发送。")
                            finish(.waitingConfirmation, taskID: taskID, generation: gen)
                            return
                        }
                        state = .working
                        statusText = "正在执行：\(tool.title)"
                        addStep("调用工具「\(tool.title)」", taskID: taskID, generation: gen)
                        let output = tool.run(store, douyin, prompt, call.arguments)
                        store.save()
                        addStep("工具「\(tool.title)」完成", taskID: taskID, generation: gen)
                        messages.append(AgentMessage(role: "tool", content: output,
                                                     toolCallID: call.id, toolName: call.name))
                    }
                }
            } catch {
                guard isCurrent(gen) else { return }
                state = .failure
                statusText = "任务执行失败"
                lastError = error.localizedDescription
                appendAssistant("模型调用失败：\(error.localizedDescription)\n请检查设置中的 API Key、Base URL 与模型名，或点重试。")
                addStep("模型调用失败", taskID: taskID, generation: gen)
                finish(.failed, taskID: taskID, generation: gen)
                return
            }
        }
        guard isCurrent(gen) else { return }
        state = .failure
        statusText = "任务执行失败"
        appendAssistant("已达到最大执行步数（\(Self.maxSteps) 步），任务停止。可以把需求拆小一点再试。")
        addStep("达到最大步数停止", taskID: taskID, generation: gen)
        finish(.failed, taskID: taskID, generation: gen)
    }

    // MARK: - Local deterministic mode (no API key, clearly labelled)

    private func localLoop(prompt: String, taskID: String, generation gen: Int) async {
        addStep("本地工具模式（未配置模型 API Key）", taskID: taskID, generation: gen)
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
                statusText = "正在等待确认"
                addStep("等待用户确认：\(action.summary)", taskID: taskID, generation: gen)
                let preview = results.isEmpty
                    ? "我准备执行「\(action.summary)」，确认后只执行这一个已保存的动作。"
                    : results.joined(separator: "\n\n")
                        + "\n\n另外我准备执行「\(action.summary)」，确认后只执行这一个已保存的动作。"
                appendAssistant(preview)
                finish(.waitingConfirmation, taskID: taskID, generation: gen)
                return
            }
            state = .working
            statusText = "正在执行：\(tool.title)"
            addStep("调用工具「\(tool.title)」", taskID: taskID, generation: gen)
            results.append(tool.run(store, douyin, prompt, [:]))
            addStep("工具「\(tool.title)」完成", taskID: taskID, generation: gen)
        }
        guard isCurrent(gen) else { return }
        let answer: String
        if results.isEmpty {
            answer = "我是小轻。现在还没配置模型 API Key，我先用本地工具帮你处理账号数据、收藏整理、文案草稿等。"
                + "在「设置 → Agent 模型」填入 OpenAI / DeepSeek / Gemini / Claude 或任意 OpenAI 兼容服务的 Key 后，我就能用 Tool Calling 自主规划多步骤任务。"
                + "\n\n你可以试试：「分析我最近十条作品」「整理我的收藏」「帮我总结这个视频」。"
        } else {
            answer = results.joined(separator: "\n\n")
                + "\n\n（本地工具结果；配置模型 API Key 后可获得 Tool Calling 多步骤分析。）"
        }
        appendAssistant(answer)
        state = .success
        statusText = "任务已完成"
        finish(.succeeded, taskID: taskID, generation: gen)
    }

    private static func localArguments(for toolID: String, prompt: String) -> [String: String] {
        switch toolID {
        case "publishDraft":
            return ["title": AgentToolRegistry.extractTopic(prompt)]
        case "commentDraft", "messageDraft":
            return ["text": AgentToolRegistry.extractTopic(prompt)]
        default:
            return [:]
        }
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
