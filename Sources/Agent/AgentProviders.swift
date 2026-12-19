import Foundation

struct AgentChatTurn {
    var role: String // user / assistant / system
    var content: String
}

/// One model-requested tool invocation.
struct ToolCallRequest: Equatable {
    var id: String
    var name: String
    var arguments: [String: String]
    var argumentsJSON: String
}

/// Provider-agnostic conversation message for the tool-calling loop.
struct AgentMessage {
    var role: String // system / user / assistant / tool
    var content: String = ""
    var toolCalls: [ToolCallRequest] = []
    var toolCallID: String = ""
    var toolName: String = ""
}

enum ModelTurnResult {
    case text(String)
    case toolCalls([ToolCallRequest], assistantText: String)
}

/// Pure request-building / response-parsing for Tool Calling, separated so
/// unit tests can verify schemas and parsing with fixture JSON (test doubles,
/// never presented as live API verification).
enum ToolCallingCodec {

    // MARK: OpenAI / DeepSeek / OpenAI-compatible

    static func openAITools(_ tools: [AgentTool]) -> [[String: Any]] {
        tools.map { tool in
            ["type": "function",
             "function": ["name": tool.id,
                          "description": tool.toolDescription,
                          "parameters": tool.parametersSchema]]
        }
    }

    static func openAIMessages(_ messages: [AgentMessage]) -> [[String: Any]] {
        messages.map { msg in
            switch msg.role {
            case "tool":
                return ["role": "tool", "tool_call_id": msg.toolCallID, "content": msg.content]
            case "assistant" where !msg.toolCalls.isEmpty:
                return ["role": "assistant",
                        "content": msg.content.isEmpty ? NSNull() : msg.content,
                        "tool_calls": msg.toolCalls.map { call in
                            ["id": call.id, "type": "function",
                             "function": ["name": call.name, "arguments": call.argumentsJSON]]
                        }]
            default:
                return ["role": msg.role, "content": msg.content]
            }
        }
    }

    static func parseArgumentsJSON(_ text: String) -> [String: String] {
        guard let data = text.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return [:] }
        return stringifyValues(obj)
    }

    static func stringifyValues(_ obj: [String: Any]) -> [String: String] {
        var out: [String: String] = [:]
        for (key, value) in obj {
            if let s = value as? String { out[key] = s }
            else if let n = value as? NSNumber { out[key] = n.stringValue }
            else if let data = try? JSONSerialization.data(withJSONObject: value),
                    let s = String(data: data, encoding: .utf8) { out[key] = s }
        }
        return out
    }

    static func argumentsJSON(_ args: [String: String]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: args),
              let s = String(data: data, encoding: .utf8) else { return "{}" }
        return s
    }

    /// Parse a non-streaming OpenAI-compatible chat completion body.
    static func parseOpenAIResponse(_ json: [String: Any]) -> ModelTurnResult {
        guard let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any] else {
            return .text("")
        }
        let text = (message["content"] as? String) ?? ""
        let rawCalls = (message["tool_calls"] as? [[String: Any]]) ?? []
        let calls: [ToolCallRequest] = rawCalls.compactMap { raw in
            guard let fn = raw["function"] as? [String: Any],
                  let name = fn["name"] as? String else { return nil }
            let argsText = (fn["arguments"] as? String) ?? "{}"
            return ToolCallRequest(id: (raw["id"] as? String) ?? UUID().uuidString,
                                   name: name,
                                   arguments: parseArgumentsJSON(argsText),
                                   argumentsJSON: argsText)
        }
        return calls.isEmpty ? .text(text) : .toolCalls(calls, assistantText: text)
    }

    // MARK: Claude

    static func claudeTools(_ tools: [AgentTool]) -> [[String: Any]] {
        tools.map { tool in
            ["name": tool.id, "description": tool.toolDescription,
             "input_schema": tool.parametersSchema]
        }
    }

    static func claudeMessages(_ messages: [AgentMessage]) -> [[String: Any]] {
        var out: [[String: Any]] = []
        for msg in messages where msg.role != "system" {
            switch msg.role {
            case "tool":
                out.append(["role": "user",
                            "content": [["type": "tool_result",
                                         "tool_use_id": msg.toolCallID,
                                         "content": msg.content]]])
            case "assistant" where !msg.toolCalls.isEmpty:
                var blocks: [[String: Any]] = []
                if !msg.content.isEmpty {
                    blocks.append(["type": "text", "text": msg.content])
                }
                for call in msg.toolCalls {
                    blocks.append(["type": "tool_use", "id": call.id, "name": call.name,
                                   "input": parseArgumentsJSON(call.argumentsJSON)])
                }
                out.append(["role": "assistant", "content": blocks])
            default:
                out.append(["role": msg.role, "content": msg.content])
            }
        }
        return out
    }

    static func parseClaudeResponse(_ json: [String: Any]) -> ModelTurnResult {
        let blocks = (json["content"] as? [[String: Any]]) ?? []
        var text = ""
        var calls: [ToolCallRequest] = []
        for block in blocks {
            switch block["type"] as? String {
            case "text":
                text += (block["text"] as? String) ?? ""
            case "tool_use":
                let input = (block["input"] as? [String: Any]) ?? [:]
                let args = stringifyValues(input)
                calls.append(ToolCallRequest(
                    id: (block["id"] as? String) ?? UUID().uuidString,
                    name: (block["name"] as? String) ?? "",
                    arguments: args,
                    argumentsJSON: argumentsJSON(args)))
            default:
                break
            }
        }
        return calls.isEmpty ? .text(text) : .toolCalls(calls, assistantText: text)
    }

    // MARK: Gemini

    static func geminiTools(_ tools: [AgentTool]) -> [[String: Any]] {
        [["functionDeclarations": tools.map { tool in
            ["name": tool.id, "description": tool.toolDescription,
             "parameters": tool.parametersSchema]
        }]]
    }

    static func geminiContents(_ messages: [AgentMessage]) -> [[String: Any]] {
        var out: [[String: Any]] = []
        for msg in messages where msg.role != "system" {
            switch msg.role {
            case "tool":
                out.append(["role": "user",
                            "parts": [["functionResponse": [
                                "name": msg.toolName,
                                "response": ["result": msg.content]]]]])
            case "assistant" where !msg.toolCalls.isEmpty:
                var parts: [[String: Any]] = []
                if !msg.content.isEmpty { parts.append(["text": msg.content]) }
                for call in msg.toolCalls {
                    parts.append(["functionCall": [
                        "name": call.name,
                        "args": parseArgumentsJSON(call.argumentsJSON)]])
                }
                out.append(["role": "model", "parts": parts])
            default:
                out.append(["role": msg.role == "assistant" ? "model" : "user",
                            "parts": [["text": msg.content]]])
            }
        }
        return out
    }

    static func parseGeminiResponse(_ json: [String: Any]) -> ModelTurnResult {
        guard let candidates = json["candidates"] as? [[String: Any]],
              let content = candidates.first?["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]] else {
            return .text("")
        }
        var text = ""
        var calls: [ToolCallRequest] = []
        for part in parts {
            if let t = part["text"] as? String { text += t }
            if let fn = part["functionCall"] as? [String: Any],
               let name = fn["name"] as? String {
                let args = stringifyValues((fn["args"] as? [String: Any]) ?? [:])
                calls.append(ToolCallRequest(id: UUID().uuidString, name: name,
                                             arguments: args,
                                             argumentsJSON: argumentsJSON(args)))
            }
        }
        return calls.isEmpty ? .text(text) : .toolCalls(calls, assistantText: text)
    }
}

/// Multi-provider model client with real Tool Calling.
/// API keys come from Keychain (user-supplied), never hardcoded.
/// OpenAI-compatible providers stream text via SSE while accumulating
/// streamed tool_calls deltas; Claude/Gemini tool rounds are non-streaming
/// (their final text is delivered in one piece).
enum AgentProviderClient {

    static func apiKey(for config: ModelConfig) -> String {
        KeychainStore.get(config.provider.keychainKey) ?? ""
    }

    static func testConnection(config: ModelConfig) async -> String {
        let key = apiKey(for: config)
        guard !key.isEmpty else { return "未填写 API Key（保存在 Keychain）。" }
        do {
            var reply = ""
            try await send(config: config,
                           turns: [AgentChatTurn(role: "user", content: "只回复两个字：正常")],
                           onDelta: { reply += $0 })
            return "连接成功，模型回复：\(reply.prefix(60))"
        } catch {
            return "连接失败：\(error.localizedDescription)"
        }
    }

    /// Plain chat (no tools), used for connection tests.
    static func send(config: ModelConfig, turns: [AgentChatTurn],
                     onDelta: @escaping (String) -> Void) async throws {
        let messages = turns.map { AgentMessage(role: $0.role, content: $0.content) }
        let result = try await sendWithTools(config: config, messages: messages,
                                             tools: [], onDelta: onDelta)
        if case .text(let text) = result, config.provider == .gemini || config.provider == .claude {
            onDelta(text)
        }
    }

    /// One model turn with tools available. The model may answer with text
    /// or request tool calls; the engine executes them and loops.
    static func sendWithTools(config: ModelConfig, messages: [AgentMessage],
                              tools: [AgentTool],
                              onDelta: @escaping (String) -> Void) async throws -> ModelTurnResult {
        let key = apiKey(for: config)
        guard !key.isEmpty else {
            throw NSError(domain: "Agent", code: -1,
                          userInfo: [NSLocalizedDescriptionKey: "未配置 \(config.provider.rawValue) 的 API Key"])
        }
        switch config.provider {
        case .openAI, .deepSeek, .custom:
            return try await sendOpenAICompatible(config: config, key: key,
                                                  messages: messages, tools: tools,
                                                  onDelta: onDelta)
        case .gemini:
            return try await sendGemini(config: config, key: key,
                                        messages: messages, tools: tools)
        case .claude:
            return try await sendClaude(config: config, key: key,
                                        messages: messages, tools: tools)
        }
    }

    // MARK: OpenAI-compatible (SSE streaming text + streamed tool_calls)

    private static func sendOpenAICompatible(config: ModelConfig, key: String,
                                             messages: [AgentMessage], tools: [AgentTool],
                                             onDelta: @escaping (String) -> Void) async throws -> ModelTurnResult {
        let base = config.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: base + "/chat/completions") else {
            throw NSError(domain: "Agent", code: -2, userInfo: [NSLocalizedDescriptionKey: "Base URL 无效"])
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        var payload: [String: Any] = [
            "model": config.model,
            "temperature": config.temperature,
            "stream": true,
            "messages": ToolCallingCodec.openAIMessages(messages)
        ]
        if !tools.isEmpty {
            payload["tools"] = ToolCallingCodec.openAITools(tools)
            payload["tool_choice"] = "auto"
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw NSError(domain: "Agent", code: -3, userInfo: [NSLocalizedDescriptionKey: "网络响应异常"])
        }
        if http.statusCode != 200 {
            var body = ""
            for try await line in bytes.lines { body += line }
            throw NSError(domain: "Agent", code: http.statusCode,
                          userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode)：\(body.prefix(300))"])
        }
        var fullText = ""
        // Accumulate streamed tool_calls by index: id/name arrive once,
        // arguments arrive as string fragments.
        var callIDs: [Int: String] = [:]
        var callNames: [Int: String] = [:]
        var callArgs: [Int: String] = [:]
        for try await line in bytes.lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("data:") else { continue }
            let jsonText = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            if jsonText == "[DONE]" { break }
            guard let data = jsonText.data(using: .utf8),
                  let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let choices = json["choices"] as? [[String: Any]],
                  let first = choices.first else { continue }
            // Non-streaming fallback body inside the stream.
            if let message = first["message"] as? [String: Any] {
                let result = ToolCallingCodec.parseOpenAIResponse(json)
                if case .text(let text) = result, !text.isEmpty {
                    fullText += text
                    onDelta(text)
                }
                _ = message
                if case .toolCalls = result { return result }
                continue
            }
            guard let delta = first["delta"] as? [String: Any] else { continue }
            if let content = delta["content"] as? String, !content.isEmpty {
                fullText += content
                onDelta(content)
            }
            if let rawCalls = delta["tool_calls"] as? [[String: Any]] {
                for raw in rawCalls {
                    let index = (raw["index"] as? NSNumber)?.intValue ?? 0
                    if let id = raw["id"] as? String, !id.isEmpty { callIDs[index] = id }
                    if let fn = raw["function"] as? [String: Any] {
                        if let name = fn["name"] as? String, !name.isEmpty {
                            callNames[index] = (callNames[index] ?? "") + name
                        }
                        if let fragment = fn["arguments"] as? String {
                            callArgs[index] = (callArgs[index] ?? "") + fragment
                        }
                    }
                }
            }
        }
        if !callNames.isEmpty {
            let calls = callNames.keys.sorted().map { index in
                let argsText = callArgs[index] ?? "{}"
                return ToolCallRequest(id: callIDs[index] ?? UUID().uuidString,
                                       name: callNames[index] ?? "",
                                       arguments: ToolCallingCodec.parseArgumentsJSON(argsText),
                                       argumentsJSON: argsText)
            }
            return .toolCalls(calls, assistantText: fullText)
        }
        if fullText.isEmpty {
            throw NSError(domain: "Agent", code: -4,
                          userInfo: [NSLocalizedDescriptionKey: "模型未返回内容，请检查模型名与 Base URL"])
        }
        return .text(fullText)
    }

    // MARK: Gemini (function calling, non-streaming)

    private static func sendGemini(config: ModelConfig, key: String,
                                   messages: [AgentMessage],
                                   tools: [AgentTool]) async throws -> ModelTurnResult {
        let base = config.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let urlText = "\(base)/models/\(config.model):generateContent?key=\(key)"
        guard let url = URL(string: urlText) else {
            throw NSError(domain: "Agent", code: -2, userInfo: [NSLocalizedDescriptionKey: "Base URL 无效"])
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let systemText = messages.filter { $0.role == "system" }.map { $0.content }.joined(separator: "\n")
        var payload: [String: Any] = [
            "contents": ToolCallingCodec.geminiContents(messages),
            "generationConfig": ["temperature": config.temperature]
        ]
        if !systemText.isEmpty {
            payload["systemInstruction"] = ["parts": [["text": systemText]]]
        }
        if !tools.isEmpty {
            payload["tools"] = ToolCallingCodec.geminiTools(tools)
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let json = try await performJSON(request)
        let result = ToolCallingCodec.parseGeminiResponse(json)
        if case .text(let text) = result, text.isEmpty {
            throw NSError(domain: "Agent", code: -4, userInfo: [NSLocalizedDescriptionKey: "Gemini 未返回内容"])
        }
        return result
    }

    // MARK: Claude (tool use, non-streaming)

    private static func sendClaude(config: ModelConfig, key: String,
                                   messages: [AgentMessage],
                                   tools: [AgentTool]) async throws -> ModelTurnResult {
        let base = config.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: base + "/messages") else {
            throw NSError(domain: "Agent", code: -2, userInfo: [NSLocalizedDescriptionKey: "Base URL 无效"])
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        let systemText = messages.filter { $0.role == "system" }.map { $0.content }.joined(separator: "\n")
        var payload: [String: Any] = [
            "model": config.model,
            "max_tokens": 2048,
            "temperature": config.temperature,
            "messages": ToolCallingCodec.claudeMessages(messages)
        ]
        if !systemText.isEmpty { payload["system"] = systemText }
        if !tools.isEmpty { payload["tools"] = ToolCallingCodec.claudeTools(tools) }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let json = try await performJSON(request)
        let result = ToolCallingCodec.parseClaudeResponse(json)
        if case .text(let text) = result, text.isEmpty {
            throw NSError(domain: "Agent", code: -4, userInfo: [NSLocalizedDescriptionKey: "Claude 未返回内容"])
        }
        return result
    }

    private static func performJSON(_ request: URLRequest) async throws -> [String: Any] {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw NSError(domain: "Agent", code: -3, userInfo: [NSLocalizedDescriptionKey: "网络响应异常"])
        }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        if http.statusCode != 200 {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw NSError(domain: "Agent", code: http.statusCode,
                          userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode)：\(body.prefix(300))"])
        }
        return json
    }
}
