import XCTest
import SwiftUI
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
        // Legacy single slot migrated into the per-account namespace.
        XCTAssertEqual(manager.openID, "open-1")
        XCTAssertNil(secrets.get("douyin.accessToken"))
        let ok = await manager.refreshTokenIfNeeded()
        XCTAssertTrue(ok)
        XCTAssertEqual(manager.loginState, .loggedIn)
        XCTAssertEqual(secrets.get("douyin.account.open-1.accessToken"), "new-access")
        XCTAssertEqual(secrets.get("douyin.account.open-1.refreshToken"), "new-refresh")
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
        let result = await manager.syncAll()
        XCTAssertEqual(result.videos.count, 2)
        XCTAssertTrue(result.profileSucceeded)
        XCTAssertTrue(result.videosSucceeded)
        XCTAssertTrue(result.coreSucceeded)
        XCTAssertNotNil(result.syncedAt)
        XCTAssertNotNil(manager.lastSync)
        XCTAssertTrue(result.followingSucceeded)
        XCTAssertNil(result.followingCount)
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
        let confirmResult1 = await engine.confirmPending()
        XCTAssertTrue(confirmResult1)
        try? await Task.sleep(nanoseconds: 600_000_000)
        XCTAssertEqual(store.drafts.count, 1)
        let confirmResult2 = await engine.confirmPending()
        XCTAssertFalse(confirmResult2)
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


// MARK: - v1.1.1 truthfulness tests
// Local-template / demo / no-data outcomes must never pose as model success.

extension LiteDouyinTests {

    @MainActor
    func makeCleanStore() -> AppStore {
        let store = AppStore()
        store.videos = []
        store.likedIDs = []
        store.favoriteIDs = []
        store.drafts = []
        store.notifications = []
        store.chatMessages = []
        store.agentTasks = []
        store.pendingActions = []
        return store
    }

    @MainActor
    func makeOfflineDouyin() -> DouyinManager {
        DouyinManager(secrets: InMemorySecretStore(),
                      transport: FakeTransport { _ in FakeTransport.json([:]) })
    }

    func testStatusLabelsTruthful() {
        XCTAssertEqual(AgentTaskRecord.Status.degraded.label, "降级完成")
        XCTAssertEqual(AgentTaskRecord.Status.noData.label, "无数据")
        XCTAssertEqual(AgentTaskRecord.Status.awaitingConfirmation.label, "等待确认")
        XCTAssertEqual(AgentTaskRecord.Status.waitingConfirmation.label, "等待确认")
        XCTAssertEqual(AgentTaskRecord.Status.succeeded.label, "已完成")
        XCTAssertEqual(AgentTaskRecord.Status.failed.label, "失败")
    }

    func testAggregateStatusDegradedRules() {
        func step(_ toolID: String, _ status: AgentTaskRecord.Status) -> AgentStepRecord {
            AgentStepRecord(toolID: toolID, title: toolID, status: status)
        }
        // All noData stays noData, even in local-template mode.
        XCTAssertEqual(
            AgentTaskRecord.aggregateStatus(
                stepRecords: [step("profile", .noData), step("works", .noData)],
                usedLocalTemplate: true),
            .noData)
        // Any degraded, or noData mixed with a real result, is degraded.
        XCTAssertEqual(
            AgentTaskRecord.aggregateStatus(
                stepRecords: [step("caption", .degraded)]),
            .degraded)
        XCTAssertEqual(
            AgentTaskRecord.aggregateStatus(
                stepRecords: [step("model", .succeeded), step("profile", .noData)]),
            .degraded)
        // Failure and awaiting confirmation dominate.
        XCTAssertEqual(
            AgentTaskRecord.aggregateStatus(
                stepRecords: [step("model", .succeeded), step("nope", .failed)]),
            .failed)
        XCTAssertEqual(
            AgentTaskRecord.aggregateStatus(
                stepRecords: [step("publishDraft", .awaitingConfirmation)]),
            .awaitingConfirmation)
        // Local-template success is at best degraded; model success is real.
        XCTAssertEqual(
            AgentTaskRecord.aggregateStatus(
                stepRecords: [step("favorites", .succeeded)],
                usedLocalTemplate: true),
            .degraded)
        XCTAssertEqual(
            AgentTaskRecord.aggregateStatus(
                stepRecords: [step("model", .succeeded), step("favorites", .succeeded)]),
            .succeeded)
        // Meta steps never decide the outcome; empty local run is degraded.
        XCTAssertEqual(
            AgentTaskRecord.aggregateStatus(
                stepRecords: [step("local", .degraded), step("works", .noData)],
                usedLocalTemplate: true),
            .noData)
        XCTAssertEqual(
            AgentTaskRecord.aggregateStatus(stepRecords: [], usedLocalTemplate: true),
            .degraded)
    }

    @MainActor
    func testDemoExcludedFromFavoriteStats() async {
        let store = makeCleanStore()
        let samples = AppStore.sampleVideos()
        let real = VideoItem(id: "real-1", title: "我的视频", author: "我",
                             tags: ["日常"], source: .local, localFileName: "a.mp4")
        store.videos = samples + [real]
        store.favoriteIDs = [samples[0].id, real.id]
        store.likedIDs = [samples[1].id]
        XCTAssertTrue(samples.allSatisfy { $0.isDemo && $0.author.contains("示例") })
        XCTAssertFalse(real.isDemo)
        XCTAssertEqual(store.favoriteCountExcludingDemo, 1)
        XCTAssertEqual(store.likedCountExcludingDemo, 0)
        XCTAssertEqual(store.demoFavoriteCount, 1)
        XCTAssertEqual(store.demoLikedCount, 1)

        let douyin = makeOfflineDouyin()
        let favorites = AgentToolRegistry.tool(id: "favorites")!
        let mixed = await favorites.runOutcome(store, douyin, "整理我的收藏", [:])
        XCTAssertEqual(mixed.status, .succeeded)
        XCTAssertTrue(mixed.text.contains("已排除示例 2 条"))

        // Only demo favorites/likes left: noData, and it says so.
        store.favoriteIDs = [samples[0].id]
        store.likedIDs = [samples[1].id]
        let demoOnly = await favorites.runOutcome(store, douyin, "整理我的收藏", [:])
        XCTAssertEqual(demoOnly.status, .noData)
        XCTAssertTrue(demoOnly.text.contains("示例"))
        XCTAssertEqual(store.favoriteCountExcludingDemo, 0)
    }

    @MainActor
    func testToolOutcomeClassification() async {
        let store = makeCleanStore()
        store.videos = AppStore.sampleVideos()
        let douyin = makeOfflineDouyin()
        func outcome(_ id: String, prompt: String = "",
                     args: [String: String] = [:]) async -> ToolOutcome {
            await AgentToolRegistry.tool(id: id)!.runOutcome(store, douyin, prompt, args)
        }
        let outcomeProfile = await outcome("profile")
        XCTAssertEqual(outcomeProfile.status, .noData)
        let outcomeWorks = await outcome("works")
        XCTAssertEqual(outcomeWorks.status, .noData)
        let outcomeAnalyze = await outcome("analyze")
        XCTAssertEqual(outcomeAnalyze.status, .noData)
        let outcomeLocal = await outcome("local")
        XCTAssertEqual(outcomeLocal.status, .noData)
        let outcomeFollowing = await outcome("following")
        XCTAssertEqual(outcomeFollowing.status, .noData)
        let outcomeSyncDouyin = await outcome("syncDouyin")
        XCTAssertEqual(outcomeSyncDouyin.status, .noData)
        let outcomeAccountStatus = await outcome("accountStatus")
        XCTAssertEqual(outcomeAccountStatus.status, .noData)

        // Summary of a demo sample: degraded, flagged, labelled 示例.
        let summary = await outcome("summary", prompt: "帮我总结这个视频")
        XCTAssertEqual(summary.status, .degraded)
        XCTAssertTrue(summary.usedDemoData)
        XCTAssertTrue(summary.text.contains("示例"))

        // Caption is always a local template; image prompts note no vision.
        let caption = await outcome("caption", prompt: "给这张图片写文案",
                                    args: ["topic": "图片文案"])
        XCTAssertEqual(caption.status, .degraded)
        XCTAssertTrue(caption.usedLocalTemplate)
        XCTAssertTrue(caption.text.contains("没有视觉模型"))

        // Draft creation really succeeds, and still says nothing was sent.
        let draft = await outcome("commentDraft", args: ["text": "写得好"])
        XCTAssertEqual(draft.status, .succeeded)
        XCTAssertTrue(draft.text.contains("不会假装已发送"))
        XCTAssertEqual(store.drafts.count, 1)
    }

    func testOldAgentTaskRecordJSONDecodes() throws {
        // v1.1.0 record: no stepRecords/modelName/usedModel/... keys at all.
        let json = """
        {"id":"t1","executionID":"e1","generation":2,"prompt":"旧任务",\
        "steps":["第一步"],"status":"waitingConfirmation","createdAt":0}
        """
        let decoded = try JSONDecoder().decode(
            AgentTaskRecord.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.status, .waitingConfirmation)
        XCTAssertEqual(decoded.status.label, "等待确认")
        XCTAssertTrue(decoded.stepRecords.isEmpty)
        XCTAssertNil(decoded.modelName)
        XCTAssertFalse(decoded.usedModel)
        XCTAssertFalse(decoded.usedLocalTemplate)
        XCTAssertNil(decoded.finishedAt)

        // New records round-trip with structured steps intact.
        var record = AgentTaskRecord(prompt: "新任务")
        record.createdAt = Date(timeIntervalSinceReferenceDate: 1000)
        record.status = .degraded
        record.usedLocalTemplate = true
        record.finishedAt = Date(timeIntervalSinceReferenceDate: 2000)
        record.stepRecords = [AgentStepRecord(
            id: "s1", toolID: "caption", title: "生成文案", status: .degraded,
            resultSummary: "本地模板", usedLocalTemplate: true,
            startedAt: Date(timeIntervalSinceReferenceDate: 1500),
            finishedAt: Date(timeIntervalSinceReferenceDate: 1600))]
        let data = try JSONEncoder().encode(record)
        let roundtripped = try JSONDecoder().decode(AgentTaskRecord.self, from: data)
        XCTAssertEqual(roundtripped, record)
    }

    @MainActor
    func testNotificationDedup() {
        let store = makeCleanStore()
        let t0 = Date(timeIntervalSinceReferenceDate: 10_000)
        store.notify(title: "Agent 任务无数据", body: "整理收藏", now: t0)
        store.notify(title: "Agent 任务无数据", body: "整理收藏",
                     now: t0.addingTimeInterval(60))
        XCTAssertEqual(store.notifications.count, 1)
        XCTAssertEqual(store.notifications[0].createdAt, t0.addingTimeInterval(60))
        XCTAssertFalse(store.notifications[0].isRead)

        // Read but still inside the window: still merges, back to unread.
        store.notifications[0].isRead = true
        store.notify(title: "Agent 任务无数据", body: "整理收藏",
                     now: t0.addingTimeInterval(120))
        XCTAssertEqual(store.notifications.count, 1)
        XCTAssertFalse(store.notifications[0].isRead)

        // Read and older than the window: a genuinely new entry.
        store.notifications[0].isRead = true
        store.notify(title: "Agent 任务无数据", body: "整理收藏",
                     now: t0.addingTimeInterval(120 + AppStore.notificationDedupWindow + 1))
        XCTAssertEqual(store.notifications.count, 2)

        // Different body never merges.
        store.notify(title: "Agent 任务无数据", body: "别的任务", now: t0)
        XCTAssertEqual(store.notifications.count, 3)
    }

    @MainActor
    func testDraftCRUD() {
        let store = makeCleanStore()
        var draft = Draft(kind: .publish, title: "初稿", body: "正文")
        store.addDraft(draft)
        XCTAssertEqual(store.drafts.count, 1)
        XCTAssertEqual(store.draft(id: draft.id)?.title, "初稿")

        draft.title = "改过的标题"
        draft.body = "改过的正文"
        XCTAssertTrue(store.updateDraft(draft))
        XCTAssertEqual(store.drafts.count, 1)
        XCTAssertEqual(store.draft(id: draft.id)?.title, "改过的标题")

        let missing = Draft(kind: .comment, title: "不存在", body: "x")
        XCTAssertFalse(store.updateDraft(missing))
        XCTAssertEqual(store.drafts.count, 1)
        XCTAssertFalse(store.deleteDraft(missing))

        XCTAssertTrue(store.deleteDraft(draft))
        XCTAssertTrue(store.drafts.isEmpty)
        XCTAssertFalse(store.deleteDraft(draft))
    }

    @MainActor
    func testLocalModeNoKeyTruthful() async throws {
        let store = makeCleanStore()
        try XCTSkipIf(
            !AgentProviderClient.apiKey(for: store.selectedModel).isEmpty,
            "本机已配置模型 Key，跳过无 Key 本地模式测试")
        let samples = AppStore.sampleVideos()
        store.videos = samples
        store.favoriteIDs = [samples[0].id]
        let engine = AgentEngine(store: store, douyin: makeOfflineDouyin())
        XCTAssertEqual(engine.modelStatusText, "尚未配置模型")

        engine.send("整理我的收藏")
        try? await Task.sleep(nanoseconds: 600_000_000)
        let task = try XCTUnwrap(store.agentTasks.last)
        XCTAssertEqual(task.status, .noData)
        XCTAssertFalse(task.usedModel)
        XCTAssertNil(task.modelName)
        XCTAssertTrue(task.usedLocalTemplate)
        XCTAssertNotNil(task.finishedAt)
        XCTAssertTrue(task.stepRecords.contains {
            $0.toolID == "favorites" && $0.status == .noData
        })
        XCTAssertTrue(store.chatMessages.contains {
            $0.text.contains("尚未配置模型，请先在设置中配置 API Key。")
        })
        XCTAssertEqual(store.notifications.first?.title, "Agent 任务无数据")
        XCTAssertEqual(engine.modelStatusText, "尚未配置模型")
        XCTAssertNotEqual(engine.statusText, "任务已完成")

        // Local caption: degraded, still no model claimed.
        engine.send("帮我写一条文案")
        try? await Task.sleep(nanoseconds: 600_000_000)
        let captionTask = try XCTUnwrap(store.agentTasks.last)
        XCTAssertEqual(captionTask.status, .degraded)
        XCTAssertFalse(captionTask.usedModel)
        XCTAssertNil(captionTask.modelName)
        XCTAssertTrue(captionTask.stepRecords.contains {
            $0.toolID == "caption" && $0.status == .degraded && $0.usedLocalTemplate
        })
        XCTAssertEqual(store.notifications.first?.title, "Agent 任务降级完成")
    }

    @MainActor
    func testModelFailureStepRecorded() async {
        let store = makeCleanStore()
        let engine = AgentEngine(store: store, douyin: makeOfflineDouyin()) { _, _, _, _ in
            throw NSError(domain: "Test", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "boom"])
        }
        XCTAssertEqual(engine.modelStatusText, "本地模板 · 未调用 AI 模型")
        engine.send("分析我的作品")
        try? await Task.sleep(nanoseconds: 700_000_000)
        let task = store.agentTasks.last
        XCTAssertEqual(task?.status, .failed)
        XCTAssertEqual(task?.usedModel, false)
        XCTAssertNil(task?.modelName)
        XCTAssertTrue(task?.stepRecords.contains {
            $0.toolID == "model" && $0.status == .failed
                && $0.errorMessage == "boom" && !$0.usedModel
        } == true)
        XCTAssertEqual(store.notifications.first?.title, "Agent 任务失败")
        XCTAssertTrue(engine.modelStatusText.contains("失败"))
    }

    @MainActor
    func testUnknownToolStepFailedAndModelRecorded() async {
        let store = makeCleanStore()
        var callCount = 0
        let engine = AgentEngine(store: store, douyin: makeOfflineDouyin()) { _, messages, _, _ in
            callCount += 1
            if messages.contains(where: { $0.role == "tool" }) {
                return .text("已处理")
            }
            return .toolCalls([ToolCallRequest(
                id: "call-x", name: "noSuchTool", arguments: [:],
                argumentsJSON: "{}")], assistantText: "")
        }
        engine.send("做点什么")
        try? await Task.sleep(nanoseconds: 900_000_000)
        XCTAssertEqual(callCount, 2)
        let task = store.agentTasks.last
        // The unknown-tool step failed, so the task is failed even though
        // the model later replied; the model itself really was used.
        XCTAssertEqual(task?.status, .failed)
        XCTAssertEqual(task?.usedModel, true)
        XCTAssertEqual(task?.modelName, store.selectedModel.model)
        XCTAssertTrue(task?.stepRecords.contains {
            $0.toolID == "noSuchTool" && $0.status == .failed
                && $0.errorMessage != nil
        } == true)
        XCTAssertEqual(
            engine.modelStatusText,
            "\(store.selectedModel.provider.rawValue) / \(store.selectedModel.model)")
    }

    @MainActor
    func testConfirmPendingUpdatesStepRecords() async {
        let store = makeCleanStore()
        let engine = AgentEngine(store: store, douyin: makeOfflineDouyin()) { _, messages, _, _ in
            if messages.contains(where: { $0.role == "tool" }) {
                return .text("完成")
            }
            return .toolCalls([ToolCallRequest(
                id: "action-9", name: "publishDraft",
                arguments: ["title": "标题"],
                argumentsJSON: "{\"title\":\"标题\"}")], assistantText: "")
        }
        engine.send("帮我发布一个视频")
        try? await Task.sleep(nanoseconds: 600_000_000)
        XCTAssertEqual(store.agentTasks.last?.status, .awaitingConfirmation)
        XCTAssertNil(store.agentTasks.last?.finishedAt)
        let confirmResult3 = await engine.confirmPending()
        XCTAssertTrue(confirmResult3)
        try? await Task.sleep(nanoseconds: 700_000_000)
        let task = store.agentTasks.last
        XCTAssertEqual(task?.status, .succeeded)
        XCTAssertNotNil(task?.finishedAt)
        XCTAssertEqual(task?.usedModel, true)
        // The awaiting step was updated in place to the real outcome.
        XCTAssertTrue(task?.stepRecords.contains {
            $0.toolID == "publishDraft" && $0.status == .succeeded
                && $0.finishedAt != nil
        } == true)
        XCTAssertFalse(task?.stepRecords.contains {
            $0.status.isAwaitingConfirmation
        } == true)
        let confirmResult4 = await engine.confirmPending()
        XCTAssertFalse(confirmResult4)
        XCTAssertEqual(store.drafts.count, 1)
    }

    // MARK: - v1.2.0 status capsule + appearance

    func testStatusCapsuleTruthfulMapping() {
        typealias C = AgentStatusCapsule
        XCTAssertEqual(C.text(for: .init()), "尚未配置模型")
        XCTAssertEqual(C.text(for: .init(isModelConfigured: true)), "待机中")
        XCTAssertEqual(C.text(for: .init(phase: .thinking, isModelConfigured: true,
                                         isRunning: true)), "正在思考")
        // Local run never claims model thinking.
        XCTAssertEqual(C.text(for: .init(phase: .thinking, isRunning: true)),
                       "本地模式 · 正在处理")
        XCTAssertEqual(C.text(for: .init(phase: .executing, isRunning: true,
                                         currentStepTitle: "读取作品")),
                       "正在执行任务 · 读取作品")
        XCTAssertEqual(C.text(for: .init(hasPendingAction: true)), "等待你确认")
        XCTAssertEqual(C.text(for: .init(phase: .succeeded)), "任务已完成")
        XCTAssertEqual(C.text(for: .init(phase: .degraded,
                                         usedLocalTemplate: true)),
                       "本地模式·降级完成")
        XCTAssertEqual(C.text(for: .init(phase: .noData)), "暂无可处理的数据")
        XCTAssertEqual(C.text(for: .init(phase: .failed)), "执行失败")
    }

    func testAppearanceParseAndScheme() {
        XCTAssertEqual(LDAppearance.parse(arguments: ["-appearance", "light"]), .light)
        XCTAssertEqual(LDAppearance.parse(arguments: ["-appearance", "dark"]), .dark)
        XCTAssertEqual(LDAppearance.parse(arguments: ["-appearance", "system"]), .system)
        XCTAssertNil(LDAppearance.parse(arguments: ["-appearance"]))
        XCTAssertNil(LDAppearance.parse(arguments: ["-appearance", "bogus"]))
        XCTAssertNil(LDAppearance.parse(arguments: []))
        XCTAssertNil(LDAppearance.system.colorScheme)
        XCTAssertEqual(LDAppearance.light.colorScheme, .light)
        XCTAssertEqual(LDAppearance.dark.colorScheme, .dark)
        XCTAssertEqual(LDAppearance(rawValue: "system"), .system)
    }

    func testAppVersionReadsBundleInfo() {
        let info: [String: Any] = ["CFBundleShortVersionString": "9.8.7",
                                   "CFBundleVersion": "42"]
        XCTAssertEqual(AppVersion.marketing(info: info), "9.8.7")
        XCTAssertEqual(AppVersion.build(info: info), "42")
        XCTAssertEqual(AppVersion.display(info: info), "9.8.7 (42)")
        XCTAssertEqual(AppVersion.display(info: nil), "未知 (未知)")
        XCTAssertEqual(AppVersion.marketing(info: ["CFBundleShortVersionString": "  "]),
                       "未知")
    }

    func testInitialTabLaunchArgument() {
        // v1.3.0 tab semantics: 0 首页 / 1 朋友 / 2 消息 / 3 我的
        // (tab 2 was Agent before v1.3.0; Agent now opens from 消息).
        XCTAssertEqual(AppStore.initialTabFromLaunchArguments(["app"]), 0)
        for tab in 0...3 {
            XCTAssertEqual(AppStore.initialTabFromLaunchArguments(
                ["app", "-initialTab", "\(tab)"]), tab)
        }
        // Out-of-range, non-numeric and missing values fall back to 首页.
        XCTAssertEqual(AppStore.initialTabFromLaunchArguments(
            ["app", "-initialTab", "-1"]), 0)
        XCTAssertEqual(AppStore.initialTabFromLaunchArguments(
            ["app", "-initialTab", "4"]), 0)
        XCTAssertEqual(AppStore.initialTabFromLaunchArguments(
            ["app", "-initialTab", "9"]), 0)
        XCTAssertEqual(AppStore.initialTabFromLaunchArguments(
            ["app", "-initialTab", "abc"]), 0)
        XCTAssertEqual(AppStore.initialTabFromLaunchArguments(
            ["app", "-initialTab"]), 0)
        XCTAssertEqual(AppStore.launchArgumentValue(
            "-initialSheet", ["app", "-initialSheet", "drafts"]), "drafts")
        // v1.3.0 CI screenshot switches are consumed via the same generic
        // launch-argument reader in AppStore (-initialSidebar 1 opens the
        // sidebar, -initialAgent 1 opens the assistant from 消息).
        XCTAssertEqual(AppStore.launchArgumentValue(
            "-initialSidebar", ["app", "-initialTab", "0", "-initialSidebar", "1"]), "1")
        XCTAssertEqual(AppStore.launchArgumentValue(
            "-initialAgent", ["app", "-initialTab", "2", "-initialAgent", "1"]), "1")
        XCTAssertNil(AppStore.launchArgumentValue("-initialSidebar", ["app"]))
        XCTAssertNil(AppStore.launchArgumentValue("-initialAgent", ["app", "-initialAgent"]))
    }
}

// MARK: - v1.3.0 navigation / messages-agent / glass tests
// Four tabs 首页/朋友/消息/我的; Agent「小轻」is entered from 消息, search
// and the sidebar are overlay entries instead of tabs.

extension LiteDouyinTests {

    func testTabTitlesFourTabs() {
        XCTAssertEqual(RootView.tabTitles, ["首页", "朋友", "消息", "我的"])
        XCTAssertEqual(RootView.tabTitles.count, 4)
        XCTAssertEqual(Set(RootView.tabTitles).count, 4, "tab titles must be unique")
        // Index semantics the rest of the app (and -initialTab) relies on.
        XCTAssertEqual(RootView.tabTitles[0], "首页")
        XCTAssertEqual(RootView.tabTitles[1], "朋友")
        XCTAssertEqual(RootView.tabTitles[2], "消息")
        XCTAssertEqual(RootView.tabTitles[3], "我的")
        // 搜索 / Agent are no longer tabs in v1.3.0.
        XCTAssertFalse(RootView.tabTitles.contains("搜索"))
        XCTAssertFalse(RootView.tabTitles.contains("Agent"))
    }

    func testAssistantEntryStatusUnconfigured() {
        // Without a configured model the 消息页 assistant entry must say so,
        // whatever the capsule would otherwise claim.
        for capsule in ["待机中", "任务已完成", "正在思考", ""] {
            let text = AssistantEntryStatus.text(
                isModelConfigured: false, capsuleText: capsule)
            XCTAssertTrue(text.contains("尚未配置模型"),
                          "unconfigured entry must not pose as ready: \(text)")
        }
    }

    func testAssistantEntryStatusConfiguredShowsRealCapsule() {
        // Configured: the entry reflects the real capsule state (standby
        // when idle) and never claims the model is unconfigured.
        let standby = AssistantEntryStatus.text(
            isModelConfigured: true, capsuleText: "待机中")
        XCTAssertTrue(standby.contains("待机中"))
        XCTAssertFalse(standby.contains("尚未配置模型"))
        let thinking = AssistantEntryStatus.text(
            isModelConfigured: true, capsuleText: "正在思考")
        XCTAssertTrue(thinking.contains("正在思考"))
        XCTAssertFalse(thinking.contains("尚未配置模型"))
    }

    @MainActor
    func testAppStoreNavigationOverlayDefaults() {
        // Sidebar / assistant / search overlays start closed in normal use
        // (CI opens them only via -initialSidebar / -initialAgent).
        let store = AppStore()
        XCTAssertFalse(store.sidebarOpen)
        XCTAssertFalse(store.showAgent)
        XCTAssertFalse(store.showSearch)
        store.sidebarOpen = true
        store.showAgent = true
        store.showSearch = true
        XCTAssertTrue(store.sidebarOpen)
        XCTAssertTrue(store.showAgent)
        XCTAssertTrue(store.showSearch)
    }

    func testGlassModifiersConstructible() {
        // The Liquid Glass wrappers in DesignSystem/Glass.swift must stay
        // constructible on the deployment target (iOS 26+ glassEffect with
        // material fallback below); pages call these, never glassEffect
        // directly.
        XCTAssertNil(GlassCapsuleModifier().tint)
        XCTAssertNotNil(GlassCapsuleModifier(tint: .blue).tint)
        _ = GlassCircleModifier()
        XCTAssertEqual(GlassRoundedModifier().radius, 20)
        XCTAssertEqual(GlassRoundedModifier(radius: 12).radius, 12)
        _ = Text("胶囊").glassCapsule()
        _ = Text("胶囊").glassCapsule(tint: .blue)
        _ = Text("圆").glassCircle()
        _ = Text("卡片").glassRounded()
        _ = Text("卡片").glassRounded(radius: 12)
        _ = GlassGroup { Text("分组") }
        _ = GlassGroup(spacing: 8) { Text("分组") }
    }
}

// MARK: - v1.4.0 audit-fix tests
// Structured sync, login-apply, multi-account isolation/migration,
// invalidation display clearing, masking, interaction labels, Agent
// sync/limit/title. Fake transports only — no real-account verification.

extension LiteDouyinTests {

    @MainActor
    func makeLoggedInManager(accountID: String,
                             transport: FakeTransport) -> DouyinManager {
        let secrets = InMemorySecretStore()
        secrets.set("token-\(accountID)", for: "douyin.account.\(accountID).accessToken")
        secrets.set("refresh-\(accountID)", for: "douyin.account.\(accountID).refreshToken")
        secrets.set(String(Date().timeIntervalSince1970 + 3600),
                    for: "douyin.account.\(accountID).tokenExpiry")
        secrets.set("user_info,video.list",
                    for: "douyin.account.\(accountID).authorizedScopes")
        let index = try! JSONEncoder().encode([accountID])
        secrets.set(String(data: index, encoding: .utf8)!,
                    for: "douyin.accounts.index")
        secrets.set(accountID, for: "douyin.accounts.current")
        return DouyinManager(secrets: secrets, transport: transport)
    }

    func uniqueAccountID(_ prefix: String) -> String {
        "\(prefix)-\(UUID().uuidString.prefix(8))"
    }

    // P0-2: works fetch failure keeps old works, counts and lastSync.
    @MainActor
    func testSyncFailureKeepsOldWorksCountsAndLastSync() async {
        let accountID = uniqueAccountID("fail")
        UserDefaults.standard.set(9, forKey: "douyin.counts.\(accountID).following")
        let transport = FakeTransport { request in
            let url = request.url?.absoluteString ?? ""
            if url.contains("/oauth/userinfo/") {
                return FakeTransport.json(["data": ["nickname": "失败号"]])
            }
            if url.contains("/video/list/") {
                return FakeTransport.json(["data": [
                    "error_code": 999001, "description": "works unavailable"]])
            }
            if url.contains("/following/list/") {
                return FakeTransport.json(["data": [
                    "error_code": 999002, "description": "following unavailable"]])
            }
            if url.contains("/fans/list/") {
                return FakeTransport.json(["data": ["list": [], "total": 5]])
            }
            return FakeTransport.json(["data": [:]])
        }
        let manager = makeLoggedInManager(accountID: accountID,
                                          transport: transport)
        XCTAssertEqual(manager.followingCount, 9)
        XCTAssertNil(manager.lastSync)

        let store = makeCleanStore()
        store.switchAccount(namespace: accountID)
        let old = VideoItem(id: "douyin-old", title: "旧作品", author: "失败号",
                            authorID: accountID, source: .douyin)
        store.videos = [old]
        store.save()

        let result = await manager.syncAll()
        XCTAssertTrue(result.profileSucceeded)
        XCTAssertFalse(result.videosSucceeded)
        XCTAssertFalse(result.followingSucceeded)
        XCTAssertTrue(result.fansSucceeded)
        XCTAssertNil(result.syncedAt)
        XCTAssertNil(manager.lastSync)
        XCTAssertEqual(manager.followingCount, 9)
        XCTAssertEqual(manager.fansCount, 5)

        let applied = store.applyDouyinSync(result,
                                            currentOpenID: manager.openID)
        XCTAssertFalse(applied)
        XCTAssertEqual(store.videos.map { $0.id }, ["douyin-old"])
        store.clearAccountData(namespace: accountID)
        store.switchAccount(namespace: "guest")
    }

    // P0-1: exchangeCode publishes the sync result; applying it (the
    // RootView path) lands works in the account namespace / feed library.
    @MainActor
    func testLoginExchangePublishesAndAppliesWorks() async {
        let accountID = uniqueAccountID("login")
        let transport = FakeTransport { request in
            let url = request.url?.absoluteString ?? ""
            if url.contains("/oauth/access_token/") {
                return FakeTransport.json(["data": [
                    "access_token": "tok", "refresh_token": "ref",
                    "open_id": accountID, "expires_in": 3600,
                    "refresh_expires_in": 7200,
                    "scope": "user_info,video.list"]])
            }
            if url.contains("/oauth/userinfo/") {
                return FakeTransport.json(["data": ["nickname": "登录号"]])
            }
            if url.contains("/video/list/") {
                return FakeTransport.json(["data": [
                    "list": [["item_id": "w1", "title": "登录作品",
                              "share_url": "https://example.com/w1"]],
                    "has_more": false, "cursor": 0]])
            }
            return FakeTransport.json(["data": ["list": [], "total": 3]])
        }
        let secrets = InMemorySecretStore()
        let manager = DouyinManager(secrets: secrets, transport: transport)
        manager.clientKey = "key"
        manager.clientSecret = "secret"
        let result = await manager.exchangeCode("code12345678")
        XCTAssertNotNil(result)
        XCTAssertEqual(manager.openID, accountID)
        XCTAssertEqual(manager.authorizedScopes, "user_info,video.list")
        XCTAssertNotNil(manager.tokenExpiryDate)
        XCTAssertEqual(manager.pendingSyncResult?.id, result?.id)
        XCTAssertEqual(result?.videos.count, 1)

        let store = makeCleanStore()
        let applied = store.applyDouyinSync(result!,
                                            currentOpenID: manager.openID)
        manager.consumeSyncResult(id: result!.id)
        XCTAssertTrue(applied)
        XCTAssertNil(manager.pendingSyncResult)
        XCTAssertEqual(store.accountNamespace, accountID)
        XCTAssertTrue(store.videos.contains {
            $0.source == .douyin && $0.title == "登录作品"
        })
        // Scopes/expiry persisted per account across manager instances.
        let reloaded = DouyinManager(secrets: secrets, transport: transport)
        XCTAssertEqual(reloaded.authorizedScopes, "user_info,video.list")
        XCTAssertNotNil(reloaded.tokenExpiryDate)
        XCTAssertNotNil(reloaded.lastSync)
        store.clearAccountData(namespace: accountID)
        store.switchAccount(namespace: "guest")
    }

    // Multi-account: legacy migration, add second account, isolation of
    // counts/lastSync/library, switching back.
    @MainActor
    func testMultiAccountMigrationIsolationAndSwitch() async {
        let accountA = uniqueAccountID("multiA")
        let accountB = uniqueAccountID("multiB")
        UserDefaults.standard.set(7, forKey: "douyin.counts.\(accountA).following")
        let secrets = InMemorySecretStore()
        secrets.set("tok-a", for: "douyin.accessToken")
        secrets.set("ref-a", for: "douyin.refreshToken")
        secrets.set(accountA, for: "douyin.openID")
        secrets.set(String(Date().timeIntervalSince1970 + 3600),
                    for: "douyin.tokenExpiry")
        let transport = FakeTransport { request in
            let url = request.url?.absoluteString ?? ""
            if url.contains("/oauth/access_token/") {
                return FakeTransport.json(["data": [
                    "access_token": "tok-b", "refresh_token": "ref-b",
                    "open_id": accountB, "expires_in": 3600,
                    "scope": "user_info,video.list"]])
            }
            if url.contains("/oauth/userinfo/") {
                return FakeTransport.json(["data": ["nickname": "账号B"]])
            }
            if url.contains("/video/list/") {
                return FakeTransport.json(["data": [
                    "list": [["item_id": "b1", "title": "B的作品"]],
                    "has_more": false, "cursor": 0]])
            }
            if url.contains("/following/list/") {
                return FakeTransport.json(["data": ["list": [], "total": 3]])
            }
            return FakeTransport.json(["data": ["list": [], "total": 4]])
        }
        let manager = DouyinManager(secrets: secrets, transport: transport)
        // Migrated: namespaced, legacy slot gone, A active with its counts.
        XCTAssertEqual(manager.openID, accountA)
        XCTAssertNil(secrets.get("douyin.accessToken"))
        XCTAssertEqual(secrets.get("douyin.account.\(accountA).accessToken"), "tok-a")
        XCTAssertEqual(manager.accounts.count, 1)
        XCTAssertEqual(manager.followingCount, 7)
        XCTAssertNil(manager.lastSync)

        manager.clientKey = "key"
        manager.clientSecret = "secret"
        let result = await manager.exchangeCode("code12345678")
        XCTAssertEqual(manager.openID, accountB)
        XCTAssertEqual(manager.accounts.count, 2)
        XCTAssertEqual(manager.followingCount, 3)
        XCTAssertEqual(manager.fansCount, 4)
        XCTAssertNotNil(manager.lastSync)

        let store = makeCleanStore()
        XCTAssertTrue(store.applyDouyinSync(result!,
                                            currentOpenID: manager.openID))
        XCTAssertTrue(store.videos.contains { $0.title == "B的作品" })
        // A's library does not contain B's works.
        store.switchAccount(namespace: accountA)
        XCTAssertFalse(store.videos.contains { $0.title == "B的作品" })

        // Switch back to A: its counts/lastSync are its own.
        XCTAssertTrue(manager.switchAccount(openID: accountA))
        XCTAssertEqual(manager.openID, accountA)
        XCTAssertEqual(manager.followingCount, 7)
        XCTAssertNil(manager.fansCount)
        XCTAssertNil(manager.lastSync)
        // Unknown / unauthorized accounts cannot be switched to.
        XCTAssertFalse(manager.switchAccount(openID: "no-such-account"))
        store.clearAccountData(namespace: accountA)
        store.clearAccountData(namespace: accountB)
        store.switchAccount(namespace: "guest")
    }

    // P0-3: invalidation clears profile/openID/counts/scopes/expiry display.
    @MainActor
    func testInvalidationClearsDisplayState() async {
        let accountID = uniqueAccountID("invalid")
        let transport = FakeTransport { request in
            let url = request.url?.absoluteString ?? ""
            if url.contains("/oauth/userinfo/") {
                return FakeTransport.json(["data": ["nickname": "失效号"]])
            }
            if url.contains("/video/list/") {
                return FakeTransport.json(["data": [
                    "list": [["item_id": "x1", "title": "作品"]],
                    "has_more": false, "cursor": 0]])
            }
            return FakeTransport.json(["data": ["list": [], "total": 6]])
        }
        let manager = makeLoggedInManager(accountID: accountID,
                                          transport: transport)
        _ = await manager.syncAll()
        XCTAssertEqual(manager.profile?.nickname, "失效号")
        XCTAssertEqual(manager.followingCount, 6)
        XCTAssertFalse(manager.authorizedScopes.isEmpty)

        transport.handler = { _ in
            FakeTransport.json(["data": [
                "error_code": 10008, "description": "access_token expired"]])
        }
        let result = await manager.syncAll()
        XCTAssertFalse(result.videosSucceeded)
        XCTAssertTrue(manager.needsReauthorization)
        XCTAssertFalse(manager.isLoggedIn)
        XCTAssertNil(manager.profile)
        XCTAssertEqual(manager.openID, "")
        XCTAssertNil(manager.followingCount)
        XCTAssertNil(manager.fansCount)
        XCTAssertEqual(manager.authorizedScopes, "")
        XCTAssertNil(manager.tokenExpiryDate)
        XCTAssertNil(manager.lastSync)
        // Entry kept for re-authorize, marked unauthorized.
        XCTAssertEqual(manager.accounts.count, 1)
        XCTAssertEqual(manager.accounts.first?.isAuthorized, false)
        XCTAssertFalse(manager.switchAccount(openID: accountID))
    }

    // Keychain write failure during exchange: no half-login.
    @MainActor
    func testExchangeKeychainFailureRollsBack() async {
        let secrets = InMemorySecretStore()
        let transport = FakeTransport { _ in
            FakeTransport.json(["data": [
                "access_token": "tok", "open_id": "open-x",
                "expires_in": 3600]])
        }
        let manager = DouyinManager(secrets: secrets, transport: transport)
        manager.clientKey = "key"
        manager.clientSecret = "secret"
        secrets.failWrites = true
        let result = await manager.exchangeCode("code12345678")
        XCTAssertNil(result)
        XCTAssertFalse(manager.isLoggedIn)
        XCTAssertTrue(manager.accounts.isEmpty)
        XCTAssertTrue(manager.lastError.contains("Keychain"))
    }

    func testMaskedAuthorizationID() {
        XCTAssertEqual(DouyinProfile.maskAuthorizationID("abcdefgh12345678"),
                       "abcd…5678")
        XCTAssertEqual(DouyinProfile.maskAuthorizationID("abc123"), "ab…23")
        XCTAssertEqual(DouyinProfile.maskAuthorizationID(""), "未知")
        let label = DouyinProfile.maskedAuthorizationIDLabel("abcdefgh12345678")
        XCTAssertTrue(label.contains("授权 ID"))
        XCTAssertTrue(label.contains("非抖音号"))
        XCTAssertFalse(label.contains("abcdefgh12345678"))
    }

    func testInteractionSourceLabels() {
        let douyinVideo = VideoItem(id: "d1", title: "作品", author: "我",
                                    source: .douyin,
                                    originalURL: "https://example.com/v")
        let caption = InteractionSource.caption(for: douyinVideo)
        XCTAssertTrue(caption.contains("官方计数"))
        XCTAssertTrue(caption.contains("本地互动"))
        XCTAssertTrue(caption.contains("官方未开放"))
        XCTAssertEqual(InteractionSource.shareLabel(for: douyinVideo,
                                                    hasLocalFile: false),
                       "分享·原链接")
        let sample = AppStore.sampleVideos()[0]
        XCTAssertTrue(InteractionSource.caption(for: sample).contains("示例"))
        XCTAssertTrue(InteractionSource.caption(for: sample).contains("不计入"))
        let local = VideoItem(id: "l1", title: "本地", author: "我",
                              source: .local, localFileName: "a.mp4")
        XCTAssertEqual(InteractionSource.shareLabel(for: local,
                                                    hasLocalFile: true),
                       "分享·本地文件")
        XCTAssertTrue(InteractionSource.shareText(for: local).contains("本地导入"))
        // Feed channels never promise a recommendation feed.
        XCTAssertFalse(FeedChannel.allCases.contains { $0.rawValue.contains("推荐") })
        XCTAssertTrue(FeedChannel.allCases.contains(.authorizedWorks))
        XCTAssertEqual(FeedChannel.initialFromLaunchArguments(
            ["app", "-initialFeedChannel", "authorized"]), .authorizedWorks)
        XCTAssertEqual(FeedChannel.initialFromLaunchArguments(["app"]), .all)
    }

    @MainActor
    func testSampleTombstoneCommentToggleAndFollowMigration() {
        let store = makeCleanStore()
        let ns = uniqueAccountID("store")
        store.switchAccount(namespace: ns)
        let samples = AppStore.sampleVideos()
        store.videos = samples
        store.deleteVideo(samples[0])
        XCTAssertTrue(store.deletedSampleIDs.contains(samples[0].id))
        store.switchAccount(namespace: "guest")
        store.switchAccount(namespace: ns)
        XCTAssertTrue(store.deletedSampleIDs.contains(samples[0].id))
        XCTAssertFalse(store.videos.contains { $0.id == samples[0].id })

        // Comment like is a true toggle.
        store.addComment(videoID: "v1", text: "好", author: "我")
        let comment = store.commentsFor("v1")[0]
        store.toggleCommentLike(comment)
        XCTAssertEqual(store.commentsFor("v1")[0].likeCount, 1)
        XCTAssertTrue(store.commentsFor("v1")[0].likedByMe)
        store.toggleCommentLike(store.commentsFor("v1")[0])
        XCTAssertEqual(store.commentsFor("v1")[0].likeCount, 0)
        XCTAssertFalse(store.commentsFor("v1")[0].likedByMe)

        // Legacy name follow migrates to authorID when unambiguous.
        let work = VideoItem(id: "w1", title: "作品", author: "张三",
                             authorID: "author-1", source: .douyin)
        store.videos = [work]
        store.followedAuthors = ["张三"]
        store.followedAuthorIDs = []
        XCTAssertTrue(store.migrateFollowedAuthorsToIDs())
        XCTAssertTrue(store.followedAuthors.isEmpty)
        XCTAssertTrue(store.isFollowing(work))
        XCTAssertEqual(store.followedAuthorNames, ["张三"])
        // Ambiguous same-name authors stay as legacy name follows.
        store.videos = [
            VideoItem(id: "w2", title: "a", author: "李四",
                      authorID: "author-2", source: .douyin),
            VideoItem(id: "w3", title: "b", author: "李四",
                      authorID: "author-3", source: .douyin)
        ]
        store.followedAuthors = ["李四"]
        XCTAssertFalse(store.migrateFollowedAuthorsToIDs())
        XCTAssertTrue(store.followedAuthors.contains("李四"))
        store.clearAccountData(namespace: ns)
        store.switchAccount(namespace: "guest")
    }

    // Agent: sync tool, works limit, summary title, account status.
    @MainActor
    func testAgentSyncLimitTitleAndAccountStatus() async {
        let accountID = uniqueAccountID("agent")
        let transport = FakeTransport { request in
            let url = request.url?.absoluteString ?? ""
            if url.contains("/oauth/userinfo/") {
                return FakeTransport.json(["data": ["nickname": "Agent号"]])
            }
            if url.contains("/video/list/") {
                return FakeTransport.json(["data": [
                    "list": [["item_id": "s1", "title": "同步作品一"],
                             ["item_id": "s2", "title": "同步作品二"],
                             ["item_id": "s3", "title": "同步作品三"]],
                    "has_more": false, "cursor": 0]])
            }
            return FakeTransport.json(["data": ["list": [], "total": 2]])
        }
        let manager = makeLoggedInManager(accountID: accountID,
                                          transport: transport)
        let store = makeCleanStore()
        store.switchAccount(namespace: accountID)

        let syncTool = AgentToolRegistry.tool(id: "syncDouyin")!
        let synced = await syncTool.runOutcome(store, manager, "同步抖音数据", [:])
        XCTAssertEqual(synced.status, .succeeded)
        XCTAssertTrue(synced.text.contains("最后同步"))
        XCTAssertEqual(store.videos.filter { $0.source == .douyin }.count, 3)

        // works limit really limits.
        XCTAssertEqual(AgentToolRegistry.worksLimit([:]), 10)
        XCTAssertEqual(AgentToolRegistry.worksLimit(["limit": "2"]), 2)
        XCTAssertEqual(AgentToolRegistry.worksLimit(["limit": "999"]), 50)
        XCTAssertEqual(AgentToolRegistry.worksLimit(["limit": "0"]), 1)
        let worksTool = AgentToolRegistry.tool(id: "works")!
        let limited = await worksTool.runOutcome(
            store, manager, "列作品", ["limit": "2"])
        XCTAssertEqual(limited.status, .succeeded)
        XCTAssertTrue(limited.text.contains("同步作品二"))
        XCTAssertFalse(limited.text.contains("同步作品三"))
        XCTAssertTrue(limited.text.contains("来源：抖音官方授权同步"))
        XCTAssertTrue(limited.text.contains("最后同步"))

        // summary title really selects; unknown title is noData.
        let summaryTool = AgentToolRegistry.tool(id: "summary")!
        let picked = await summaryTool.runOutcome(
            store, manager, "总结", ["title": "作品二"])
        XCTAssertTrue(picked.text.contains("同步作品二"))
        let missing = await summaryTool.runOutcome(
            store, manager, "总结", ["title": "不存在的标题xyz"])
        XCTAssertEqual(missing.status, .noData)
        XCTAssertTrue(missing.text.contains("暂无数据"))

        // accountStatus: masked ID, scopes, never the full open_id.
        let statusTool = AgentToolRegistry.tool(id: "accountStatus")!
        let status = await statusTool.runOutcome(store, manager, "账号状态", [:])
        XCTAssertEqual(status.status, .succeeded)
        XCTAssertTrue(status.text.contains("非抖音号"))
        XCTAssertTrue(status.text.contains("user_info,video.list"))
        XCTAssertFalse(status.text.contains(accountID))

        // Local-mode prompt limit parsing.
        XCTAssertEqual(AgentEngine.promptWorksLimit("分析我最近十条作品"), 10)
        XCTAssertEqual(AgentEngine.promptWorksLimit("最近 5 条作品"), 5)
        XCTAssertNil(AgentEngine.promptWorksLimit("分析作品数据"))
        store.clearAccountData(namespace: accountID)
        store.switchAccount(namespace: "guest")
    }
}
