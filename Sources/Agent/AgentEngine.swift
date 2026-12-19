import Foundation
import SwiftUI

/// Agent execution engine: intent routing -> tool execution (visible steps)
/// -> model synthesis with tool results as context. Without an API key the
/// deterministic local tool results are returned directly. Write actions
/// pause for explicit user confirmation and never pretend to have sent
/// anything the official API does not support.
@MainActor
final class AgentEngine: ObservableObject {
@Published var state: MascotState = .idle
@Published var statusText: String = "待机中"
@Published var isRunning = false
@Published var pendingConfirmation: String? // prompt awaiting confirmation
@Published var lastError: String = ""

private let store: AppStore
private let douyin: DouyinManager
private var currentTask: Task<Void, Never>?
private var lastPrompt: String = ""

init(store: AppStore, douyin: DouyinManager) {
self.store = store
self.douyin = douyin
}

func send(_ rawPrompt: String) {
let prompt = rawPrompt.trimmingCharacters(in:.whitespacesAndNewlines)
guard !prompt.isEmpty, !isRunning else { return}
lastPrompt = prompt
store.chatMessages.append(ChatMessage(role:.user, text: prompt))
store.save()
run(prompt: prompt, confirmed: false)
}

func confirmPending() {
guard let prompt = pendingConfirmation else { return}
pendingConfirmation = nil
run(prompt: prompt, confirmed: true, appendUserMessage: false)
}

func cancelPending() {
pendingConfirmation = nil
state = .idle
statusText = "已取消，草稿已保留"
store.chatMessages.append(ChatMessage(role:.assistant,
text: "已取消执行。刚才生成的草稿已保留在草稿箱，可随时查看或删除。"))
store.save()
}

func cancelRunning() {
currentTask?.cancel()
isRunning = false
state = .idle
statusText = "已取消"
}

func retryLast() {
guard !lastPrompt.isEmpty, !isRunning else { return}
run(prompt: lastPrompt, confirmed: false, appendUserMessage: false)
}

private func run(prompt: String, confirmed: Bool, appendUserMessage: Bool = true) {
_ = appendUserMessage
isRunning = true
state = .thinking
statusText = "正在思考"
lastError = ""

var record = AgentTaskRecord(prompt: prompt)
store.agentTasks.append(record)
let recordID = record.id
store.save()

currentTask = Task { @MainActor [weak self] in
guard let self else { return}
@MainActor func step(_ text: String) {
record.steps.append(text)
if let i = self.store.agentTasks.firstIndex(where: { $0.id == recordID}) {
self.store.agentTasks[i] = record
self.store.save()
}
}
@MainActor func finish(_ status: AgentTaskRecord.Status) {
record.status = status
if let i = self.store.agentTasks.firstIndex(where: { $0.id == recordID}) {
self.store.agentTasks[i] = record
}
self.store.save()
self.isRunning = false
}

// 1) Intent routing + tool execution
let tools = AgentToolRegistry.match(prompt: prompt)
var toolResults: [String] = []
if tools.isEmpty {
step("未匹配到本地工具，直接对话")
}
for tool in tools {
if Task.isCancelled { finish(.cancelled); self.state = .idle; self.statusText = "已取消"; return}
self.state = .working
self.statusText = "正在执行：\(tool.title)"
step("调用工具「\(tool.title)」")
let result = tool.run(self.store, self.douyin, prompt)
toolResults.append("\n\(result)")
step("工具「\(tool.title)」完成")
}

// 2) Confirmation gate for write actions
let needsConfirm = tools.contains(where: { $0.needsConfirmation})
|| AgentToolRegistry.needsConfirmation(prompt: prompt)
if needsConfirm && !confirmed {
self.state = .waiting
self.statusText = "正在等待确认"
self.pendingConfirmation = prompt
record.status = .waitingConfirmation
step("等待用户确认（涉及发布/评论/私信/关注类动作）")
let preview = toolResults.isEmpty
? "我已准备好草稿，确认后我会说明官方接口的实际支持情况，绝不假装已发送。"
: toolResults.joined(separator: "\n\n")
self.store.chatMessages.append(ChatMessage(role:.assistant, text: preview))
finish(.waitingConfirmation)
self.isRunning = false
return
}

// 3) Model synthesis (or deterministic local answer)
let config = self.store.selectedModel
let hasKey = !AgentProviderClient.apiKey(for: config).isEmpty
if hasKey {
self.state = .thinking
self.statusText = "正在生成回复（\(config.provider.rawValue)）"
step("调用模型 \(config.provider.rawValue) / \(config.model)")
let system = """
你是轻抖的 AI Agent「小轻」。基于下面工具返回的真实数据回答，不要编造账号数据；\
抖音推荐流、私信、评论发布等官方未开放的功能要如实说明。回答简洁、中文。
工具结果：
\(toolResults.joined(separator: "\n\n"))
"""
var turns = [AgentChatTurn(role: "system", content: system)]
for msg in self.store.chatMessages.suffix(12) {
turns.append(AgentChatTurn(role: msg.role.rawValue, content: msg.text))
}
var assistantIndex: Int? = nil
do {
try await AgentProviderClient.send(config: config, turns: turns) { delta in
Task { @MainActor in
if let idx = assistantIndex, idx < self.store.chatMessages.count {
self.store.chatMessages[idx].text += delta
} else {
self.store.chatMessages.append(ChatMessage(role:.assistant, text: delta))
assistantIndex = self.store.chatMessages.count - 1
}
}
}
// Let queued delta updates land before saving.
try? await Task.sleep(nanoseconds: 150_000_000)
self.store.save()
self.state = .success
self.statusText = "任务已完成"
step("模型回复完成")
finish(.succeeded)
} catch {
if Task.isCancelled {
finish(.cancelled); self.state = .idle; self.statusText = "已取消"; return
}
self.state = .failure
self.statusText = "任务执行失败"
self.lastError = error.localizedDescription
let fallback = toolResults.isEmpty
? "模型调用失败：\(error.localizedDescription)\n请检查设置中的 API Key、Base URL 与模型名，或点重试。"
: "模型调用失败（\(error.localizedDescription)），先给你本地工具的真实结果：\n\n"
+ toolResults.joined(separator: "\n\n")
self.store.chatMessages.append(ChatMessage(role:.assistant, text: fallback))
self.store.save()
step("模型调用失败，已回退本地结果")
finish(.failed)
}
} else {
let answer: String
if toolResults.isEmpty {
answer = "我是小轻。现在还没配置模型 API Key，我先用本地工具帮你处理账号数据、收藏整理、文案草稿等。"
+ "在「设置 → Agent 模型」填入 OpenAI / DeepSeek / Gemini / Claude 或任意 OpenAI 兼容服务的 Key 后，我就能自由对话与深度分析。"
+ "\n\n你可以试试：「分析我最近十条作品」「整理我的收藏」「帮我总结这个视频」。"
} else {
answer = toolResults.joined(separator: "\n\n")
+ "\n\n（本地工具结果；配置模型 API Key 后可获得更深入的分析与文案。）"
}
self.store.chatMessages.append(ChatMessage(role:.assistant, text: answer))
self.store.save()
self.state = .success
self.statusText = "任务已完成"
step("本地工具回复完成")
finish(.succeeded)
}
self.store.notify(title: "Agent 任务完成", body: String(prompt.prefix(60)))
}
}
}
