import Foundation

enum CapabilityStatus: String, Codable {
    case officialAPI = "官方 API 可实现"
    case authorized = "用户授权后可实现"
    case localOnly = "仅本地交互"
    case unsupported = "官方未开放"
}

struct Capability: Identifiable, Hashable {
    var id: String { feature }
    var feature: String
    var status: CapabilityStatus
    var detail: String
}

/// Honest capability matrix based on Douyin Open Platform (open.douyin.com).
/// Anything not officially open is labelled as such — never faked.
enum CapabilityMatrix {
    static let all: [Capability] = [
        Capability(feature: "抖音账号授权登录（OAuth）", status: .authorized,
                   detail: "官方 OAuth 授权页，scope 如 user_info；需开发者在开放平台入驻建应用并通过能力审核。"),
        Capability(feature: "本人资料（昵称/头像/简介）", status: .authorized,
                   detail: "GET /oauth/userinfo/，scope user_info。"),
        Capability(feature: "本人作品列表与统计", status: .authorized,
                   detail: "GET /video/list/，scope video.list；statistics 含播放/点赞/评论/分享，离线数据限 30 天内作品。"),
        Capability(feature: "关注列表", status: .authorized,
                   detail: "官方关注列表接口，需申请对应 scope 并通过审核；未开通时接口会报错，应用如实提示。"),
        Capability(feature: "粉丝列表", status: .authorized,
                   detail: "官方粉丝列表接口，需申请对应 scope 并通过审核；未开通时接口会报错，应用如实提示。"),
        Capability(feature: "视频发布", status: .authorized,
                   detail: "需 video.create.bind 等能力与审核；未开通前轻抖只生成发布草稿，不假装已发布。"),
        Capability(feature: "推荐流 / 同城流", status: .unsupported,
                   detail: "官方开放平台未提供。首页只播放授权作品、本地导入、手动直链与明确标注的示例源。"),
        Capability(feature: "他人主页与他人作品抓取", status: .unsupported,
                   detail: "官方未开放，轻抖不做未授权抓取。"),
        Capability(feature: "点赞列表 / 收藏列表（抖音侧）", status: .unsupported,
                   detail: "官方未开放。轻抖内的喜欢/收藏是本地数据。"),
        Capability(feature: "私信读写", status: .unsupported,
                   detail: "官方未开放。轻抖只提供私信草稿，不假装发送。"),
        Capability(feature: "评论发布", status: .unsupported,
                   detail: "评论发布未对普通开发者开放。轻抖只提供评论草稿与本地评论。"),
        Capability(feature: "本地视频导入/剪辑/工具箱", status: .localOnly,
                   detail: "相册/文件导入、裁剪导出、提取音频、压缩、关键帧，全部在设备本地完成。"),
        Capability(feature: "AI Agent 分析与草稿", status: .localOnly,
                   detail: "基于已授权数据与本地数据；模型由用户自备 API Key 调用。")
    ]

    static func status(forFeatureContaining keyword: String) -> CapabilityStatus? {
        all.first(where: { $0.feature.contains(keyword) })?.status
    }
}
