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
