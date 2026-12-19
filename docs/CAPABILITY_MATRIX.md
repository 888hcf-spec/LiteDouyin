# 抖音开放平台能力矩阵

基于抖音开放平台（open.douyin.com）官方文档与授权体系。原则：官方开放的走官方接口；未开放的如实标注，禁止 Cookie 盗用、抓包伪造、绕验证码/风控，禁止用假数据冒充真实账号数据。

## 官方授权流程（已实现）

- 授权页：`https://open.douyin.com/platform/oauth/connect/?client_key=…&response_type=code&scope=…&redirect_uri=…&state=…`
  - scope 示例：`user_info`、`video.list`、`following.list`、`fans.list`、`video.create.bind`（每个能力需在开放平台申请并通过审核）。
- code 换 token：`POST https://open.douyin.com/oauth/access_token/`（`client_key` + `client_secret` + `code` + `grant_type=authorization_code`）。access_token 约 15 天，refresh_token 约 30 天。
- 刷新：`POST https://open.douyin.com/oauth/refresh_token/`。
- 用户信息：`GET https://open.douyin.com/oauth/userinfo/?access_token=…&open_id=…`
- 授权账号视频列表：`GET https://open.douyin.com/video/list/?access_token=…&open_id=…&cursor=…&count=…`
  - `statistics` 含播放/点赞/评论/分享；离线数据限 30 天内作品。接口通常不返回可直接播放的视频地址，此时轻抖显示封面 + 原视频链接并标注。
- 关注/粉丝列表：官方对应接口，需申请 scope 并审核；未开通时接口报错，轻抖如实提示。

前提：开发者须在开放平台入驻、创建应用、配置回调地址并通过各能力审核。轻抖把 `client_key`/`client_secret`/回调/scopes 做成用户自填（Keychain 保存），不内置任何凭证。

## 能力矩阵

| 功能 | 分类 | 说明 |
|---|---|---|
| 抖音账号授权登录（OAuth） | 用户授权后可实现 | 官方授权页 + code 换 token；需建应用与审核 |
| 本人资料（昵称/头像/简介） | 用户授权后可实现 | `/oauth/userinfo/`，scope `user_info` |
| 本人作品列表与统计 | 用户授权后可实现 | `/video/list/`，scope `video.list`；30 天离线统计 |
| 关注列表 / 粉丝列表 | 用户授权后可实现 | 官方接口，需对应 scope 审核 |
| 视频发布 | 用户授权后可实现 | 需 `video.create.bind` 等能力与审核；未开通前只生成草稿 |
| 推荐流 / 同城流 | 官方未开放 | 首页只播授权作品、本地导入、直链、标注示例源 |
| 他人主页与他人作品抓取 | 官方未开放 | 不做未授权抓取 |
| 点赞列表 / 收藏列表（抖音侧） | 官方未开放 | 轻抖内喜欢/收藏为本地数据 |
| 私信读写 | 官方未开放 | 只提供私信草稿 |
| 评论发布 | 官方未开放 | 只提供评论草稿与本地评论 |
| 本地导入/剪辑/工具箱 | 仅本地交互 | 相册/文件导入、裁剪、提音频、压缩、关键帧 |
| AI Agent 分析与草稿 | 仅本地交互 | 基于已授权+本地数据；模型用户自备 Key |

## 数据真实性约定

- UI 区分：实时获取 / 最近同步（带时间）/ 本地缓存 / 本地数据 / 暂不支持。
- 示例视频明确标注「示例源」，可删除，绝不冒充抖音推荐。
- Agent 工具只读真实本地/已授权数据；无数据时明确说没有，不编造。
- 发布/评论/私信/关注类动作必须用户确认；官方不支持时保留草稿并说明，绝不假装已发送。
