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
    /// Where the data comes from （来源/真实性）.
    var source: String = ""
    /// Login / authorization requirement （需登录/需授权）.
    var requirement: String = ""
    /// Hard limit the user must know （限制）.
    var limitation: String = ""
}

/// Honest capability matrix based on Douyin Open Platform (open.douyin.com).
/// Anything not officially open is labelled as such — never faked.
enum CapabilityMatrix {
    static let all: [Capability] = [
        Capability(feature: "抖音账号授权登录（OAuth）", status: .authorized,
                   detail: "官方 OAuth 授权页，scope 如 user_info；需开发者在开放平台入驻建应用并通过能力审核。"),
        Capability(feature: "本人资料（昵称/头像/简介）", status: .authorized,
                   detail: "GET /oauth/userinfo/，scope user_info。",
                   source: "官方接口 /oauth/userinfo/ 返回的真实资料",
                   requirement: "需登录授权（scope user_info）",
                   limitation: "字段以接口返回为准，缺失不编造；授权 ID 为 open_id，非抖音号"),
        Capability(feature: "本人作品列表与统计", status: .authorized,
                   detail: "GET /video/list/，scope video.list；statistics 含播放/点赞/评论/分享，离线数据限 30 天内作品。",
                   source: "官方接口 /video/list/ 返回的本人作品与离线统计",
                   requirement: "需登录授权（scope video.list，能力审核）",
                   limitation: "统计限 30 天内作品；通常无可播地址，显示封面+原链接"),
        Capability(feature: "关注列表", status: .authorized,
                   detail: "官方关注列表接口，需申请对应 scope 并通过审核；未开通时接口会报错，应用如实提示。",
                   source: "官方关注列表接口",
                   requirement: "需登录授权（scope following.list，能力审核）",
                   limitation: "未开通时报错如实提示；总数无 total 显示未知"),
        Capability(feature: "粉丝列表", status: .authorized,
                   detail: "官方粉丝列表接口，需申请对应 scope 并通过审核；未开通时接口会报错，应用如实提示。",
                   source: "官方粉丝列表接口",
                   requirement: "需登录授权（scope fans.list，能力审核）",
                   limitation: "未开通时报错如实提示；总数无 total 显示未知"),
        Capability(feature: "视频发布", status: .authorized,
                   detail: "需 video.create.bind 等能力与审核；未开通前轻抖只生成发布草稿，不假装已发布。"),
        Capability(feature: "推荐流 / 同城流", status: .unsupported,
                   detail: "官方开放平台未提供。首页只播放授权作品、本地导入、手动直链与明确标注的示例源。",
                   source: "无官方来源",
                   requirement: "登录授权也不能解锁",
                   limitation: "官方未开放；首页以合法来源替代并标注"),
        Capability(feature: "他人主页与他人作品抓取", status: .unsupported,
                   detail: "官方未开放，轻抖不做未授权抓取。"),
        Capability(feature: "点赞列表 / 收藏列表（抖音侧）", status: .unsupported,
                   detail: "官方未开放。轻抖内的喜欢/收藏是本地数据。",
                   source: "轻抖内为本机数据",
                   requirement: "本地功能无需抖音登录",
                   limitation: "不与抖音同步；官方计数与本地互动分开标注"),
        Capability(feature: "私信读写", status: .unsupported,
                   detail: "官方未开放。轻抖只提供私信草稿，不假装发送。",
                   source: "轻抖内仅私信草稿（本机）",
                   requirement: "—",
                   limitation: "官方未开放，不假装发送"),
        Capability(feature: "评论发布", status: .unsupported,
                   detail: "评论发布未对普通开发者开放。轻抖只提供评论草稿与本地评论。",
                   source: "轻抖内仅本地评论与评论草稿（本机）",
                   requirement: "—",
                   limitation: "官方未开放，不假装已发布"),
        Capability(feature: "本地视频导入/剪辑/工具箱", status: .localOnly,
                   detail: "相册/文件导入、裁剪导出、提取音频、压缩、关键帧，全部在设备本地完成。"),
        Capability(feature: "AI Agent 分析与草稿", status: .localOnly,
                   detail: "基于已授权数据与本地数据；模型由用户自备 API Key 调用。",
                   source: "已授权同步数据 + 本机数据（结果标注来源与同步时间）",
                   requirement: "抖音数据需登录授权；模型需自备 API Key",
                   limitation: "无数据时如实报暂无数据，不编造；写操作先确认、只建草稿"),
        Capability(feature: "多账号切换", status: .authorized,
                   detail: "每账号独立 Keychain 命名空间、资料/计数/最后同步与本地数据隔离；切换/添加/重新授权走同一官方 OAuth。",
                   source: "官方 OAuth 授权（每 open_id 独立）",
                   requirement: "每个账号分别授权；失效账号需重新授权后才能切换",
                   limitation: "退出仅清本机凭证，不宣称服务端撤销；授权 ID 为 open_id，非抖音号"),
        Capability(feature: "首页频道（全部（全部来源）/授权作品/关注·本地/本地）", status: .localOnly,
                   detail: "频道按真实来源命名，不设「推荐」频道；授权作品为本人作品的本地排序，非算法推荐。",
                   source: "授权作品 / 本地导入 / 手动直链 / 示例源，逐条标注",
                   requirement: "授权作品需登录并同步；其余为本机数据",
                   limitation: "推荐流/同城流官方未开放，不抓取、不伪造")
    ]

    static func status(forFeatureContaining keyword: String) -> CapabilityStatus? {
        all.first(where: { $0.feature.contains(keyword) })?.status
    }
}
