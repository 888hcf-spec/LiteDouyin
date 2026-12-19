import XCTest
@testable import LiteDouyin

final class LiteDouyinTests: XCTestCase {

    func testCompactNumber() {
        XCTAssertEqual(Format.compactNumber(0), "0")
        XCTAssertEqual(Format.compactNumber(999), "999")
        XCTAssertEqual(Format.compactNumber(10_000), "1万")
        XCTAssertEqual(Format.compactNumber(15_000), "1.5万")
        XCTAssertEqual(Format.compactNumber(120_000_000), "1.2亿")
    }

    func testDurationFormat() {
        XCTAssertEqual(Format.duration(0), "0:00")
        XCTAssertEqual(Format.duration(65), "1:05")
        XCTAssertEqual(Format.duration(600), "10:00")
    }

    func testCapabilityMatrixHonesty() {
        XCTAssertEqual(CapabilityMatrix.status(forFeatureContaining: "推荐流"), .unsupported)
        XCTAssertEqual(CapabilityMatrix.status(forFeatureContaining: "私信"), .unsupported)
        XCTAssertEqual(CapabilityMatrix.status(forFeatureContaining: "评论发布"), .unsupported)
        XCTAssertEqual(CapabilityMatrix.status(forFeatureContaining: "本人作品"), .authorized)
        XCTAssertFalse(CapabilityMatrix.all.isEmpty)
    }

    func testModelProviderDefaults() {
        XCTAssertTrue(ModelProvider.openAI.isOpenAICompatible)
        XCTAssertTrue(ModelProvider.deepSeek.isOpenAICompatible)
        XCTAssertTrue(ModelProvider.custom.isOpenAICompatible)
        XCTAssertFalse(ModelProvider.gemini.isOpenAICompatible)
        XCTAssertFalse(ModelProvider.claude.isOpenAICompatible)
        for provider in ModelProvider.allCases {
            XCTAssertTrue(provider.defaultBaseURL.hasPrefix("https://"))
            XCTAssertFalse(provider.defaultModel.isEmpty)
        }
        XCTAssertEqual(ModelConfig.defaults().count, ModelProvider.allCases.count)
    }

    func testVideoItemCodableRoundtrip() throws {
        let item = VideoItem(id: "x1", title: "标题", author: "作者",
                             tags: ["日常"], source: .local, localFileName: "a.mp4")
        let data = try JSONEncoder().encode(item)
        let decoded = try JSONDecoder().decode(VideoItem.self, from: data)
        XCTAssertEqual(decoded, item)
        XCTAssertTrue(decoded.isPlayable)
    }

    func testSampleVideosAreLabelled() {
        let samples = AppStore.sampleVideos()
        XCTAssertEqual(samples.count, 3)
        for sample in samples {
            XCTAssertEqual(sample.source, .sample)
            XCTAssertTrue(sample.title.contains("示例"))
            XCTAssertTrue(sample.playURL.hasPrefix("https://"))
        }
    }

    @MainActor
    func testToolRegistryMatching() {
        let analyze = AgentToolRegistry.match(prompt: "分析我最近十条作品的数据")
        XCTAssertTrue(analyze.contains(where: { $0.id == "analyze" }))
        let favorites = AgentToolRegistry.match(prompt: "帮我把收藏整理成主题列表")
        XCTAssertTrue(favorites.contains(where: { $0.id == "favorites" }))
        XCTAssertTrue(AgentToolRegistry.match(prompt: "今天天气怎么样").isEmpty)
    }

    func testConfirmationGate() {
        XCTAssertTrue(AgentToolRegistry.needsConfirmation(prompt: "帮我发布这个视频"))
        XCTAssertTrue(AgentToolRegistry.needsConfirmation(prompt: "给这个视频写评论"))
        XCTAssertTrue(AgentToolRegistry.needsConfirmation(prompt: "帮我发私信给他"))
        XCTAssertFalse(AgentToolRegistry.needsConfirmation(prompt: "分析我的作品数据"))
    }

    func testExtractTopic() {
        XCTAssertEqual(AgentToolRegistry.extractTopic("帮我生成一条视频文案"), "视频文案")
        XCTAssertFalse(AgentToolRegistry.extractTopic("").isEmpty)
    }
}

// MARK: - v1.1.0 audit-fix tests
// Fake transports/responders below are unit-test doubles only; they do not
// claim live Douyin or model API verification.

final class FakeTransport: DouyinTransport {
    var handler: (URLRequest) throws -> (Data, HTTPURLResponse)
    var requests: [URLRequest] = []
    init(handler: @escaping (URLRequest) throws -> (Data, HTTPURLResponse)) {
        self.handler = handler
    }
    func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        return try handler(request)
    }
    static func json(_ object: [String: Any], status: Int = 200) -> (Data, HTTPURLResponse) {
        let data = try! JSONSerialization.data(withJSONObject: object)
        let response = HTTPURLResponse(url: URL(string: "https://open.douyin.com/")!,
                                       statusCode: status, httpVersion: nil, headerFields: nil)!
        return (data, response)
    }
}

extension LiteDouyinTests {

    // OAuth state validation
    func testOAuthCallbackStateMatch() throws {
        let url = URL(string: "litedouyin://oauth?code=abc12345xyz&state=s3cr3tstate")!
        XCTAssertEqual(try DouyinOAuth.validateCallback(url, expectedState: "s3cr3tstate"),
                       "abc12345xyz")
    }
    func testOAuthCallbackStateMismatchRejected() {
        let url = URL(string: "litedouyin://oauth?code=abc12345xyz&state=wrong")!
        XCTAssertThrowsError(try DouyinOAuth.validateCallback(url, expectedState: "s3cr3tstate"))
    }
    func testOAuthCallbackMissingStateRejected() {
        let url = URL(string: "litedouyin://oauth?code=abc12345xyz")!
        XCTAssertThrowsError(try DouyinOAuth.validateCallback(url, expectedState: "s3cr3tstate"))
        XCTAssertThrowsError(try DouyinOAuth.validateCallback(url, expectedState: nil))
    }
    func testOAuthCallbackCancelAndError() {
        let denied = URL(string: "litedouyin://oauth?error=access_denied&state=s")!
        XCTAssertThrowsError(try DouyinOAuth.validateCallback(denied, expectedState: "s")) { error in
            XCTAssertTrue(error.localizedDescription.contains("取消"))
        }
        let noCode = URL(string: "litedouyin://oauth?state=s")!
        XCTAssertThrowsError(try DouyinOAuth.validateCallback(noCode, expectedState: "s"))
    }

    // Form encoding boundaries
    func testFormEncoding() {
        XCTAssertEqual(DouyinOAuth.formEncodeComponent("a&b=c"), "a%26b%3Dc")
        XCTAssertEqual(DouyinOAuth.formEncodeComponent("a+b c"), "a%2Bb+c")
        XCTAssertEqual(DouyinOAuth.formEncodeComponent("100%"), "100%25")
        XCTAssertEqual(DouyinOAuth.formEncodeComponent("中文"), "%E4%B8%AD%E6%96%87")
        XCTAssertEqual(DouyinOAuth.formEncodeComponent("a/b?d"), "a%2Fb%3Fd")
        XCTAssertEqual(DouyinOAuth.formEncode(["b": "2", "a": "1 1"]), "a=1+1&b=2")
    }

    // API error parsing / totals / pagination clamp
    func testAPIErrorParsing() {
        let err = DouyinOAuth.apiError(
            json: ["data": ["error_code": 10008, "description": "access_token expired"]],
            httpStatus: 200)
        XCTAssertEqual(err?.code, 10008)
        XCTAssertTrue(err?.isTokenInvalid == true)
        XCTAssertNil(DouyinOAuth.apiError(json: ["data": ["list": []]], httpStatus: 200))
        XCTAssertNotNil(DouyinOAuth.apiError(json: [:], httpStatus: 500))
    }
    func testParseTotalNeverUsesPageCount() {
        // Fixture shaped like the documented list response; a page of 1 item
        // without a total must yield nil (unknown), never 1-as-total.
        let noTotal: [String: Any] = ["data": ["list": [["open_id": "x"]], "has_more": true]]
        XCTAssertNil(DouyinOAuth.parseTotal(noTotal))
        let withTotal: [String: Any] = ["data": ["list": [["open_id": "x"]], "total": 42]]
        XCTAssertEqual(DouyinOAuth.parseTotal(withTotal), 42)
    }
    func testClampCount() {
        XCTAssertEqual(DouyinOAuth.clampCount(0), 1)
        XCTAssertEqual(DouyinOAuth.clampCount(20), 20)
        XCTAssertEqual(DouyinOAuth.clampCount(100), 20)
    }

    // Token expiry / refresh rotation / failure clearing / network keep
    @MainActor
    func testTokenRefreshRotation() async {
        let secrets = InMemorySecretStore()
        secrets.set("old-access", for: "douyin.accessToken")
        secrets.set("old-refresh", for: "douyin.refreshToken")
        secrets.set("open-1", for: "douyin.openID")
        secrets.set(String(Date().timeIntervalSince1970 - 10), for: "douyin.tokenExpiry")
        let transport = FakeTransport { _ in
            FakeTransport.json(["data": ["access_token": "new-access",
                                         "refresh_token": "new-refresh",
                                         "open_id": "open-1", "expires_in": 3600]])
        }
        let manager = DouyinManager(secrets: secrets, transport: transport)
        XCTAssertEqual(manager.loginState, .expiredRefreshable)
        let ok = await manager.refreshTokenIfNeeded()
        XCTAssertTrue(ok)
        XCTAssertEqual(manager.loginState, .loggedIn)
        XCTAssertEqual(secrets.get("douyin.accessToken"), "new-access")
        XCTAssertEqual(secrets.get("douyin.refreshToken"), "new-refresh")
    }
    @MainActor
    func testTokenRefreshFailureClearsLogin() async {
        let secrets = InMemorySecretStore()
        secrets.set("old-access", for: "douyin.accessToken")
        secrets.set("old-refresh", for: "douyin.refreshToken")
        secrets.set(String(Date().timeIntervalSince1970 - 10), for: "douyin.tokenExpiry")
        let transport = FakeTransport { _ in
            FakeTransport.json(["data": ["error_code": 2190008,
                                         "description": "invalid_grant"]])
        }
        let manager = DouyinManager(secrets: secrets, transport: transport)
        let ok = await manager.refreshTokenIfNeeded()
        XCTAssertFalse(ok)
        XCTAssertNil(secrets.get("douyin.accessToken"))
        XCTAssertFalse(manager.isLoggedIn)
        if case .invalidated = manager.loginState {} else {
            XCTFail("expected invalidated, got \(manager.loginState)")
        }
    }
    @MainActor
    func testTokenRefreshNetworkErrorKeepsTokens() async {
        let secrets = InMemorySecretStore()
        secrets.set("old-access", for: "douyin.accessToken")
        secrets.set("old-refresh", for: "douyin.refreshToken")
        secrets.set(String(Date().timeIntervalSince1970 - 10), for: "douyin.tokenExpiry")
        let transport = FakeTransport { _ in
            throw DouyinAPIError(code: -3, message: "网络错误", isNetwork: true)
        }
        let manager = DouyinManager(secrets: secrets, transport: transport)
        let ok = await manager.refreshTokenIfNeeded()
        XCTAssertFalse(ok)
        XCTAssertEqual(secrets.get("douyin.accessToken"), "old-access")
        if case .unverifiedNetwork = manager.loginState {} else {
            XCTFail("expected unverifiedNetwork, got \(manager.loginState)")
        }
    }
    @MainActor
    func testKeychainWriteFailureSurfaced() async {
        let secrets = InMemorySecretStore()
        secrets.failWrites = true
        let manager = DouyinManager(secrets: secrets,
                                    transport: FakeTransport { _ in FakeTransport.json([:]) })
        manager.clientKey = "k"
        manager.clientSecret = "s"
        XCTAssertFalse(manager.saveConfig())
        XCTAssertTrue(manager.lastError.contains("Keychain"))
    }

    // Sync pagination + totals + access-token header (fake transport)
    @MainActor
    func testSyncPaginationAndTotals() async {
        let secrets = InMemorySecretStore()
        secrets.set("token-1", for: "douyin.accessToken")
        secrets.set("open-1", for: "douyin.openID")
        secrets.set(String(Date().timeIntervalSince1970 + 3600), for: "douyin.tokenExpiry")
        let transport = FakeTransport { request in
            let url = request.url?.absoluteString ?? ""
            if url.contains("/oauth/userinfo/") {
                return FakeTransport.json(["data": ["nickname": "测试号"]])
            }
            if url.contains("/video/list/") {
                if url.contains("cursor=0") {
                    return FakeTransport.json(["data": [
                        "list": [["item_id": "1", "title": "第一条"]],
                        "has_more": true, "cursor": 111]])
                }
                return FakeTransport.json(["data": [
                    "list": [["item_id": "2", "title": "第二条"]],
                    "has_more": false, "cursor": 222]])
            }
            if url.contains("/following/list/") {
                return FakeTransport.json(["data": ["list": [["open_id": "a"]]]])
            }
            if url.contains("/fans/list/") {
                return FakeTransport.json(["data": ["list": [["open_id": "b"]], "total": 42]])
            }
            return FakeTransport.json(["data": [:]])
        }
        let manager = DouyinManager(secrets: secrets, transport: transport)
        let videos = await manager.syncAll()
        XCTAssertEqual(videos.count, 2)
        XCTAssertNil(manager.followingCount)
        XCTAssertEqual(manager.fansCount, 42)
        XCTAssertTrue(transport.requests.contains {
            $0.value(forHTTPHeaderField: "access-token") == "token-1"
        })
    }

    // Tool Calling codec
    @MainActor
    func testToolCallingSchemasAndParsing() {
        let tools = AgentToolRegistry.describedTools
        let openAI = ToolCallingCodec.openAITools(tools)
        XCTAssertEqual(openAI.count, tools.count)
        let firstFn = (openAI.first?["function"] as? [String: Any]) ?? [:]
        XCTAssertFalse((firstFn["description"] as? String ?? "").isEmpty)
        XCTAssertNotNil(firstFn["parameters"])

        let parsed = ToolCallingCodec.parseOpenAIResponse(["choices": [["message": [
            "content": "",
            "tool_calls": [["id": "call-1", "type": "function",
                            "function": ["name": "analyze", "arguments": "{}"]]]
        ]]]])
        if case .toolCalls(let calls, _) = parsed {
            XCTAssertEqual(calls.first?.name, "analyze")
            XCTAssertEqual(calls.first?.id, "call-1")
        } else { XCTFail("expected toolCalls") }

        let claude = ToolCallingCodec.parseClaudeResponse(["content": [
            ["type": "tool_use", "id": "t1", "name": "caption",
             "input": ["topic": "日常"]]
        ]])
        if case .toolCalls(let calls, _) = claude {
            XCTAssertEqual(calls.first?.arguments["topic"], "日常")
        } else { XCTFail("expected claude toolCalls") }

        let gemini = ToolCallingCodec.parseGeminiResponse(["candidates": [["content": [
            "parts": [["functionCall": ["name": "works", "args": ["limit": 5]]]]
        ]]]])
        if case .toolCalls(let calls, _) = gemini {
            XCTAssertEqual(calls.first?.name, "works")
            XCTAssertEqual(calls.first?.arguments["limit"], "5")
        } else { XCTFail("expected gemini toolCalls") }

        let toolMessage = AgentMessage(role: "tool", content: "结果",
                                       toolCallID: "call-1", toolName: "analyze")
        let converted = ToolCallingCodec.openAIMessages([toolMessage])
        XCTAssertEqual(converted.first?["role"] as? String, "tool")
        XCTAssertEqual(converted.first?["tool_call_id"] as? String, "call-1")
    }

    // Multi-round loop + duplicate-confirmation idempotency (fake model)
    @MainActor
    func testAgentMultiRoundAndConfirmIdempotent() async {
        let store = AppStore()
        store.chatMessages = []
        store.drafts = []
        store.pendingActions = []
        let douyin = DouyinManager(secrets: InMemorySecretStore(),
                                   transport: FakeTransport { _ in FakeTransport.json([:]) })
        var callCount = 0
        let engine = AgentEngine(store: store, douyin: douyin) { _, messages, _, _ in
            callCount += 1
            if messages.contains(where: { $0.role == "tool" }) {
                return .text("多轮完成")
            }
            return .toolCalls([ToolCallRequest(
                id: "action-1", name: "publishDraft",
                arguments: ["title": "测试标题"],
                argumentsJSON: "{\"title\":\"测试标题\"}")], assistantText: "")
        }
        engine.send("帮我发布一个视频")
        try? await Task.sleep(nanoseconds: 600_000_000)
        XCTAssertNotNil(engine.pendingAction)
        XCTAssertTrue(engine.confirmPending())
        try? await Task.sleep(nanoseconds: 600_000_000)
        XCTAssertEqual(store.drafts.count, 1)
        XCTAssertFalse(engine.confirmPending())
        XCTAssertEqual(store.drafts.count, 1)
        XCTAssertTrue(store.chatMessages.contains(where: { $0.text.contains("多轮完成") }))
    }

    // Cancel race: old task must not overwrite new task state
    @MainActor
    func testAgentCancelRaceGeneration() async {
        let store = AppStore()
        store.chatMessages = []
        let douyin = DouyinManager(secrets: InMemorySecretStore(),
                                   transport: FakeTransport { _ in FakeTransport.json([:]) })
        var first = true
        let engine = AgentEngine(store: store, douyin: douyin) { _, _, _, _ in
            if first {
                first = false
                try? await Task.sleep(nanoseconds: 500_000_000)
                return .text("旧任务结果")
            }
            return .text("新任务结果")
        }
        engine.send("第一个任务")
        try? await Task.sleep(nanoseconds: 100_000_000)
        engine.cancelRunning()
        engine.send("第二个任务")
        try? await Task.sleep(nanoseconds: 900_000_000)
        XCTAssertTrue(store.chatMessages.contains(where: { $0.text.contains("新任务结果") }))
        XCTAssertFalse(store.chatMessages.contains(where: { $0.text.contains("旧任务结果") }))
    }

    // Account isolation + API key never in JSON
    @MainActor
    func testAccountIsolation() {
        let store = AppStore()
        let ns = "test-\(UUID().uuidString)"
        store.switchAccount(namespace: ns)
        store.addDraft(Draft(kind: .publish, title: "隔离草稿", body: "x"))
        XCTAssertEqual(store.drafts.count, 1)
        store.switchAccount(namespace: "guest")
        XCTAssertFalse(store.drafts.contains(where: { $0.title == "隔离草稿" }))
        store.switchAccount(namespace: ns)
        XCTAssertTrue(store.drafts.contains(where: { $0.title == "隔离草稿" }))
        store.clearAccountData(namespace: ns)
        XCTAssertTrue(store.drafts.isEmpty)
        store.switchAccount(namespace: "guest")
    }
    func testModelConfigJSONHasNoAPIKey() throws {
        let config = ModelConfig(provider: .openAI, baseURL: "https://x", model: "m")
        let data = try JSONEncoder().encode(config)
        let text = String(data: data, encoding: .utf8) ?? ""
        XCTAssertFalse(text.lowercased().contains("apikey"))
        XCTAssertFalse(text.lowercased().contains("api_key"))
    }
}
