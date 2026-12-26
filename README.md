# 轻抖 LiteDouyin

原生 SwiftUI 的第三方短视频客户端 + AI Agent。无广告、无广告 SDK，iPhone 优先、iPad 自适应，iOS 17+，iOS 26+ 使用 Apple 官方 Liquid Glass API（`.glassEffect` / `GlassEffectContainer`），低版本回退系统材质。

当前源码版本为 **v1.4.1**（`project.yml` 的 `MARKETING_VERSION`，build 11；v1.4.0 构建失败无 IPA，由 v1.4.1 取代）；是否已发布以 GitHub 上的 `v1.4.1` tag 与 Releases 为准，未打 tag 前不要把源码版本当作已发布版本，真机验证状态以实际测试记录为准。

> 设计预览（非真机截图）见 Release 附件 `preview.png`，由仓库内 `tools/render_icon.swift`（Swift + Core Graphics 原生绘制）生成；App Icon 为原创手绘贝塞尔音符轮廓 + 多层玻璃折射/高光/色散绘制（纯黑底 + 透明 Liquid Glass 质感音符，仅用于桌面图标；`make_icon.py` 为旧版参考实现，不再参与构建）。CI 另附模拟器多页截图（深色 home/friends/messages/sidebar/agent/profile/settings/drafts/login/settings-douyin/feed-authorized-empty + 浅色对应图）artifact（tag 发布时附到 Release），模拟器截图同样不等于真机验证。

## 导航结构（v1.3.0）

底部四 Tab：**首页（0）/ 朋友（1）/ 消息（2）/ 我的（3）**（`RootView.tabTitles`）。搜索与 Agent 不再占底部 Tab：搜索由入口打开（`AppStore.showSearch`），Agent「小轻」整合进消息页、由消息页助手入口打开（`AppStore.showAgent`）；首页可打开侧边栏（`AppStore.sidebarOpen`）集中账号与常用入口。CI 截图启动参数：`-initialTab 0...3`、`-initialSidebar 1`、`-initialAgent 1`、`-initialSheet settings|drafts`、`-initialSettingsSection douyin`（设置授权区）、`-initialFeedChannel all|authorized|following|local`（作品流频道/空状态）、`-appearance dark|light|system`。

## 功能

- **首页**：全屏竖向分页视频流，AVPlayer 真实播放、自动播放当前条、循环、进度拖动、双击点赞（本地持久化）、收藏、本地评论（含回复/点赞）、分享、长按菜单、作者/文案/音乐/来源标注；播放时预加载下一条，滑动切换等待更短。频道按真实来源命名：全部（全部来源）/ 授权作品 / 关注·本地 / 本地（不设「推荐」频道），频道下显示来源与最后同步提示；互动分官方计数（最近同步）/本地互动（仅本机）/抖音侧未开放三类标注，分享标注来源。
  - 视频来源真实、合法且标注：抖音授权作品、相册/文件导入的本地视频、用户手动添加且有权观看的直链、首次运行内置 3 条明确标注「示例源 · Apple 公开测试流，可删除」的 HLS 测试流。不抓取、不盗链、不绕过付费墙/DRM 获取视频。
  - **抖音推荐流/同城流官方未开放**，轻抖不冒充，UI 与文档均如实说明。
- **朋友**：本地关注与已同步关注/粉丝信息聚合；私信读写、他人主页抓取等官方未开放能力如实标注，不伪造好友动态。
- **搜索**（入口打开，不占底部 Tab）：本地库 + 已同步授权作品，视频/用户/话题分类，搜索历史持久化，热门话题由本地标签聚合（标注来源，非抖音热搜）。
- **我的**：抖音官方 OAuth 登录状态、真实头像/昵称/简介（授权后）、脱敏授权 ID（open_id 首尾 4 位，非抖音号）、授权范围/到期/最后同步、作品列表与统计、关注/粉丝数（接口返回总数才显示数字，未返回时显示未知「—」，不用列表条数冒充总数）、喜欢/收藏/历史/草稿（本地）、账号数据中心（逐项标注来源/需授权/限制）、能力矩阵、多账号切换/添加/重新授权、退出确认（仅退出保留本地 / 退出并清除）。同步为结构化结果：作品同步失败保留旧作品，`lastSync` 仅核心同步成功才更新；授权失效清除旧账号展示并提示重新授权。
- **抖音 OAuth 与登录体验**：`ASWebAuthenticationSession` 打开官方授权页，授权请求带随机 `state` 并在回调时严格校验，校验失败拒绝登录；登录态由 Token 状态机管理（未登录 / 授权中 / 已登录 / 刷新中 / 已过期 / 需重新授权），access_token 过期先自动刷新，刷新失败明确提示重新授权，不假装已登录。userinfo、video/list 分页、following/fans 有权限才成功，失败如实报错。Token 存 Keychain，不打日志。
  - 两种换 Token 模式：**本机直连**（设置页自填 `client_key` / `client_secret` / 回调地址 / scopes，Keychain 保存）简单但 `client_secret` 放在客户端存在可提取风险；**服务端交换（推荐）**把 `client_secret` 只放在用户自建服务端，App 只提交授权 `code` / `refresh_token` 换 Token。轻抖不内置公共交换服务端，风险与接口设计见 [docs/SECURITY.md](docs/SECURITY.md)。
- **Agent「小轻」**（消息页入口打开）：原创吉祥物（SwiftUI 形状绘制，待机/思考/执行/等待确认/成功/失败状态），液态玻璃状态胶囊，聊天流、附件（视频/图片）、语音输入（Speech，失败优雅降级）、任务执行记录、取消/重试。消息页入口文案绑定真实状态：未配置模型显示「尚未配置模型」，已配置显示真实胶囊文案（`AssistantEntryStatus.text(isModelConfigured:capsuleText:)`）。
  - **真 Tool Calling 多轮**：对支持原生工具调用的供应商，模型发出工具调用 → 本地执行 → 结果回传模型 → 模型继续调用或给出最终回答，设轮次上限，步骤全程可见；不支持原生 Tool Calling 的供应商走本地意图路由回退，无 API Key 时本地工具仍给出确定性真实结果。
  - 工具注册表：账号资料、作品列表（`limit` 生效）、作品数据分析、收藏整理、本地视频列表、视频总结（`title` 生效）、生成文案、评论/私信/发布草稿、关注数据、同步抖音数据（`syncDouyin`，真同步并应用）、账号授权状态（`accountStatus`）。工具异步执行，只读真实本地/已授权数据，结果带来源与同步时间，无数据时明确说暂无数据、不标成功。
  - 发布/评论/私信/关注类动作只生成草稿并弹确认，同一确认重复点击/重试只执行一次（确认幂等）；官方接口不支持时明确告知并保留草稿，绝不假装已发送。
- **模型供应商**：OpenAI、DeepSeek、OpenAI 兼容（自定义 Base URL）、Google Gemini、Anthropic Claude；模型名/温度可配，Key 存 Keychain，连接测试，OpenAI 兼容类 SSE 流式输出。
- **发布**：选视频、预览、标题/话题/位置、封面帧提取、基础裁剪导出（AVAssetExportSession）、保存草稿、导出/分享；官方发布标注需 `video.create.bind` 能力与审核。
- **消息**：小轻助手入口（真实状态文案）+ 本地通知中心（Agent 任务、同步事件、系统消息，本地真实产生）+ 私信官方未开放说明与私信草稿。
- **工具箱**：提取音频（m4a）、压缩导出、关键帧提取、元数据查看、AI 总结入口。仅处理用户自己的视频。
- **设置**：外观（深/浅/跟随系统）、Agent 模型管理、抖音授权配置、数据管理、关于与能力矩阵。

## Liquid Glass 代码位置

玻璃封装统一定义在 `Sources/DesignSystem/Glass.swift`，页面只调用封装、不直接写 `.glassEffect`：

- `GlassCapsuleModifier` / `View.glassCapsule(tint:)`：胶囊控件（状态胶囊、频道切换、底部栏等）。
- `GlassCircleModifier` / `View.glassCircle()`：圆形按钮。
- `GlassRoundedModifier` / `View.glassRounded(radius:)`：圆角卡片/浮层。
- `GlassGroup`：iOS 26+ 用官方 `GlassEffectContainer` 分组融合，低版本直接透传内容。

iOS 26+ 走 Apple 官方 `.glassEffect` API，iOS 17–25 回退 `.ultraThinMaterial` + 左上高光渐变描边模拟玻璃边缘；深浅色自动适配，颜色取自 `LDTheme`。玻璃只用于控件/导航/胶囊/按钮/浮层，不作全屏背景，保证文字可读。各页（首页、朋友、消息、我的、侧边栏、助手等）通过上述封装调用，新增玻璃元素时先在 `Glass.swift` 加封装再在页面引用。

## 吉祥物素材

小轻为原创 SwiftUI 形状绘制，**未使用 Dots 原版素材，也未使用任何无授权素材**；仓库内没有第三方吉祥物图片。如要替换为图片素材，请提供以下任一格式（原创或已获授权，并注明来源与授权范围）：

- **透明 PNG 多尺寸**：透明背景，至少 @1x/@2x/@3x 三档（如 256/512/1024 px 方图），主体居中、四周留安全边距，不烘焙文字、背景色与投影；或
- **SVG / PDF 矢量**：单一矢量源文件（PDF 需为矢量内容），可无损缩放，颜色分层清晰；
- **状态图集**：在上述格式基础上按状态成套提供——待机 / 思考 / 执行 / 等待确认 / 成功 / 失败（及降级/无数据如需区分）——同一画布尺寸与主体位置对齐，文件名标注状态（如 `mascot-idle@3x.png`）。

素材到位后放入 `Sources/Assets.xcassets` 并在吉祥物视图中按真实执行状态切换；状态文案与胶囊仍绑定真实状态，不因换素材改变真实性口径。

## 抖音官方接口边界（能力矩阵）

详见 [docs/CAPABILITY_MATRIX.md](docs/CAPABILITY_MATRIX.md)。要点：

| 功能 | 状态 |
|---|---|
| OAuth 登录、本人资料、本人作品与统计、关注/粉丝、视频发布 | 官方 API / 授权后可实现（需开发者入驻建应用并通过能力审核） |
| 推荐流/同城流、他人主页抓取、点赞/收藏列表、私信读写、评论发布 | **官方未开放**，轻抖不做、不假装 |

轻抖禁止 Cookie 盗用、抓包伪造、绕风控，不用假数据冒充真实账号数据。合法视频来源只有四类：用户授权账号的作品、用户导入的本地视频、用户有权观看并手动添加的直链、明确标注的示例源；关注/粉丝总数接口未返回时显示未知，不用列表条数冒充。

## 安全

`client_secret` 放在任何客户端里都存在被提取的风险，Keychain 只能提高提取门槛、不能让 secret 变成不可提取。推荐使用服务端交换模式把 secret 留在自建服务端。完整说明（风险、服务端交换接口设计、Keychain 与文件保护、数据隔离）见 [docs/SECURITY.md](docs/SECURITY.md)。

## 安装

从 [Releases](https://github.com/888hcf-spec/LiteDouyin/releases) 下载最新 `LiteDouyin-vX.Y.Z-unsigned.ipa`，用全能签等工具个人签名后安装。完整步骤见 [INSTALL.md](INSTALL.md)。IPA 未经 Apple 官方签名（无付费开发者证书），请勿误以为是官方签名包。

## 构建

GitHub Actions（`.github/workflows/build-ipa.yml`）：

- push `main`：生成图标预览 → XcodeGen 生成工程 → 按 UDID 选模拟器跑单元测试 → `iphoneos` 未签名构建 → 打包 IPA + 含版本号的独立 `.sha256` → IPA 结构校验（`Payload/LiteDouyin.app`、Bundle ID、版本、图标、权限说明键）→ 模拟器多页截图（深色 8 张 + 浅色 4 张，失败不阻塞但逐张报告）→ 上传 IPA / SHA256 / 截图 artifact。**普通 push 不发 Release、不覆盖任何历史版本。**
- push `v*` tag：同上构建通过后才创建 Release，附 IPA、`.sha256`、INSTALL.md 与截图（若有）；tag 必须与 `MARKETING_VERSION` 一致，已有 Release 且 IPA 资产已存在时直接失败、绝不覆盖，需要重发请升版本打新 tag。
- 手动运行（workflow_dispatch）：默认不发 Release；只有勾选 `release=true` 且运行 ref 选的是 `v*` tag 时才发布，勾选了却选分支会直接失败并说明原因。

本地构建（需 Mac + Xcode 26）：

```bash
swift tools/render_icon.swift
brew install xcodegen && xcodegen generate
open LiteDouyin.xcodeproj
```

## 架构

见 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)。模块：`App / DesignSystem / Models / Services / Douyin / Player / Agent / Features`，MVVM + 服务层分离，Agent 与模型供应商分离，Tool Calling 独立注册表并支持多轮调用循环。安全模型见 [docs/SECURITY.md](docs/SECURITY.md)，能力边界见 [docs/CAPABILITY_MATRIX.md](docs/CAPABILITY_MATRIX.md)，版本变更见 [CHANGELOG.md](CHANGELOG.md)。

## 许可证与声明

- 本项目代码为独立原创实现，以 [MIT](LICENSE) 发布。
- 开发时仅参考了开源项目 LiLite（liuliuya2333/LiLite，PolyForm Noncommercial License 1.0.0）的工程架构思路（模块化、原生 SwiftUI、播放器与 UI 分离）；未复制其代码、资源或品牌。轻抖的品牌、图标、吉祥物与实现均为原创。
- 轻抖与抖音、字节跳动无隶属或合作关系。「抖音」为其权利人的商标；本项目仅通过官方开放平台接口在用户授权范围内访问数据。
- 仓库中不包含任何 API Key、Token、Cookie 或签名私钥；所有凭证由用户在本机 Keychain 中自行配置。
