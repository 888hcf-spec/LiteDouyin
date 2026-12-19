import Foundation

struct AgentChatTurn {
    var role: String // user / assistant / system
    var content: String
}

/// Multi-provider model client. API keys come from Keychain (user-supplied),
/// never hardcoded. OpenAI-compatible providers stream via SSE; Gemini and
/// Claude use their official non-streaming endpoints.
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

    static func send(config: ModelConfig, turns: [AgentChatTurn],
                     onDelta: @escaping (String) -> Void) async throws {
        let key = apiKey(for: config)
        guard !key.isEmpty else {
            throw NSError(domain: "Agent", code: -1,
                          userInfo: [NSLocalizedDescriptionKey: "未配置 \(config.provider.rawValue) 的 API Key"])
        }
        switch config.provider {
        case .openAI, .deepSeek, .custom:
            try await sendOpenAICompatible(config: config, key: key, turns: turns, onDelta: onDelta)
        case .gemini:
            let text = try await sendGemini(config: config, key: key, turns: turns)
            onDelta(text)
        case .claude:
            let text = try await sendClaude(config: config, key: key, turns: turns)
            onDelta(text)
        }
    }

    // MARK: OpenAI-compatible (SSE streaming, falls back to plain JSON)

    private static func sendOpenAICompatible(config: ModelConfig, key: String,
                                             turns: [AgentChatTurn],
                                             onDelta: @escaping (String) -> Void) async throws {
        let base = config.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: base + "/chat/completions") else {
            throw NSError(domain: "Agent", code: -2, userInfo: [NSLocalizedDescriptionKey: "Base URL 无效"])
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let payload: [String: Any] = [
            "model": config.model,
            "temperature": config.temperature,
            "stream": true,
            "messages": turns.map { ["role": $0.role, "content": $0.content] }
        ]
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
        var receivedAny = false
        for try await line in bytes.lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("data:") else { continue }
            let jsonText = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            if jsonText == "[DONE]" { break }
            guard let data = jsonText.data(using: .utf8),
                  let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let choices = json["choices"] as? [[String: Any]],
                  let first = choices.first else { continue }
            if let delta = first["delta"] as? [String: Any],
               let content = delta["content"] as? String, !content.isEmpty {
                receivedAny = true
                onDelta(content)
            } else if let message = first["message"] as? [String: Any],
                      let content = message["content"] as? String, !content.isEmpty {
                receivedAny = true
                onDelta(content)
            }
        }
        if !receivedAny {
            throw NSError(domain: "Agent", code: -4,
                          userInfo: [NSLocalizedDescriptionKey: "模型未返回内容，请检查模型名与 Base URL"])
        }
    }

    // MARK: Gemini

    private static func sendGemini(config: ModelConfig, key: String,
                                   turns: [AgentChatTurn]) async throws -> String {
        let base = config.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let urlText = "\(base)/models/\(config.model):generateContent?key=\(key)"
        guard let url = URL(string: urlText) else {
            throw NSError(domain: "Agent", code: -2, userInfo: [NSLocalizedDescriptionKey: "Base URL 无效"])
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let systemText = turns.filter { $0.role == "system" }.map { $0.content }.joined(separator: "\n")
        let contents: [[String: Any]] = turns.filter { $0.role != "system" }.map {
            ["role": $0.role == "assistant" ? "model" : "user",
             "parts": [["text": $0.content]]]
        }
        var payload: [String: Any] = [
            "contents": contents,
            "generationConfig": ["temperature": config.temperature]
        ]
        if !systemText.isEmpty {
            payload["systemInstruction"] = ["parts": [["text": systemText]]]
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let json = try await performJSON(request)
        guard let candidates = json["candidates"] as? [[String: Any]],
              let content = candidates.first?["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]] else {
            throw NSError(domain: "Agent", code: -4, userInfo: [NSLocalizedDescriptionKey: "Gemini 未返回内容"])
        }
        return parts.compactMap { $0["text"] as? String }.joined()
    }

    // MARK: Claude

    private static func sendClaude(config: ModelConfig, key: String,
                                   turns: [AgentChatTurn]) async throws -> String {
        let base = config.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: base + "/messages") else {
            throw NSError(domain: "Agent", code: -2, userInfo: [NSLocalizedDescriptionKey: "Base URL 无效"])
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        let systemText = turns.filter { $0.role == "system" }.map { $0.content }.joined(separator: "\n")
        var payload: [String: Any] = [
            "model": config.model,
            "max_tokens": 2048,
            "temperature": config.temperature,
            "messages": turns.filter { $0.role != "system" }
                .map { ["role": $0.role, "content": $0.content] }
        ]
        if !systemText.isEmpty { payload["system"] = systemText }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let json = try await performJSON(request)
        guard let content = json["content"] as? [[String: Any]] else {
            throw NSError(domain: "Agent", code: -4, userInfo: [NSLocalizedDescriptionKey: "Claude 未返回内容"])
        }
        return content.compactMap { $0["text"] as? String }.joined()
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
