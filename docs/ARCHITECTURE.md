# 轻抖 LiteDouyin 架构

原生 SwiftUI，iOS 17 部署目标，iPhone 优先、iPad 自适应。无第三方依赖（仅 Apple 框架：SwiftUI / AVFoundation / PhotosUI / Speech / AuthenticationServices / Security）。

## 模块（Sources/）

| 模块 | 职责 |
|---|---|
| `App` | 入口、根 Tab（首页/搜索/Agent/我的）、共享封面/头像组件 |
| `DesignSystem` | Liquid Glass 封装（iOS 26+ 官方 `.glassEffect`/`GlassEffectContainer`，低版本材质回退）、主题色、原创吉祥物「小轻」 |
| `Models` | VideoItem / Comment / Draft / Chat / AgentTask / Notification / DouyinProfile / ModelConfig、格式化工具 |
| `Services` | `AppStore`（本地数据与持久化、数据隔离、文件保护、导入、封面提取）、`KeychainStore`（所有密钥与 Token） |
| `Douyin` | `DouyinManager`（官方 OAuth + `state` 校验、Token 状态机与刷新、本机直连/服务端交换两种换 Token 模式、资料/作品/关注粉丝同步、宽容 JSON 解析）、能力矩阵 |
| `Player` | `PlayerController`（AVPlayer 封装：自动播放、循环、进度、seek、错误状态、下一条预加载）、`AVPlayerLayer` 视图 |
| `Agent` | `AgentProviderClient`（OpenAI/DeepSeek/自定义 SSE 流式、Gemini、Claude、原生 Tool Calling 适配）、`AgentToolRegistry`（工具注册与意图路由）、`AgentEngine`（多轮 Tool Calling 循环、任务分解、步骤记录、确认门与确认幂等、取消/重试、本地回退） |
| `Features` | Feed / Search / Profile / Agent / Publish / Toolbox / Messages / Settings 页面 |

## 关键设计

- **播放器与 UI 分离**：全 feed 共用一个 `PlayerController` 播放当前页，其余页显示封面；同时预加载下一条的播放资源以缩短滑动切换等待，预加载范围受控以省内存与流量。只预加载本地列表中已有的合法来源，不抓取官方未开放的推荐流。
- **数据层分离与隔离**：`AppStore` 只管本地与已同步数据（JSON 落盘并启用 iOS 文件保护）；抖音账号同步数据与本地数据分开存储、标注来源，切换账号/退出登录不串数据；抖音网络只在 `DouyinManager`；密钥与 Token 只进 Keychain，不落普通文件、不打日志。安全模型见 [SECURITY.md](SECURITY.md)。
- **OAuth 与 Token 状态机**：授权请求带随机 `state` 并在回调时严格校验；登录态显式建模为未登录 / 授权中 / 已登录 / 刷新中 / 已过期 / 需重新授权，刷新失败如实转入需重新授权。换 Token 支持本机直连（自填 `client_secret`，有可提取风险）与服务端交换（secret 只放用户自建服务端）两种模式，接口约定见 [SECURITY.md](SECURITY.md)。
- **Agent 与供应商分离、真 Tool Calling 多轮**：工具注册表与模型客户端解耦；支持原生工具调用的供应商走多轮循环（模型请求工具 → 本地执行 → 结果回传 → 继续或收尾，设轮次上限），不支持的走本地意图路由回退；无 Key 时确定性本地回答；写动作走确认门且确认幂等，同一确认重复触发只执行一次。
- **诚实边界**：能力矩阵是代码内单一事实源（`CapabilityMatrix`），UI 与文档共用同一口径；关注/粉丝总数接口未返回时显示未知，不用列表条数冒充。详见 [CAPABILITY_MATRIX.md](CAPABILITY_MATRIX.md)。
- **编译安全**：Swift 5 语言模式、`@MainActor` 标注、少用冷门 API；XcodeGen 生成工程，CI 跑单元测试 + 未签名构建 + IPA 结构校验，tag 才发 Release。

## 构建与发布

`.github/workflows/build-ipa.yml` 分 build / release 两个 job，默认只读权限，只有 release job 有 `contents: write`：

- push `main`（或手动运行未勾选发布）：生成图标预览（`make_icon.py`）→ XcodeGen → 按 UDID 选模拟器跑单元测试（日志 tee 落盘，`error:` 行以 `::error::` 透出）→ iphoneos 未签名构建（同样透出错误行）→ ditto 打包 Payload 出 IPA + 含版本号的独立 `.sha256` → IPA 结构校验（`Payload/LiteDouyin.app`、Bundle ID `com.litedouyin.app`、版本、图标文件、相册/麦克风/语音识别权限键）→ 模拟器构建并截图首页（失败不阻塞）→ 上传 IPA / SHA256 / 截图 artifact。**普通 push 不发 Release、不覆盖历史。**
- push `v*` tag：构建与校验通过后 release job 才创建 Release，附 IPA、`.sha256`、INSTALL.md 与截图（若有）；tag 与 `MARKETING_VERSION` 不一致直接失败；Release 已存在且 IPA 资产已存在时失败拒绝覆盖，已存在但无 IPA 时只补传缺失资产。
- 手动运行（workflow_dispatch）：输入 `release` 布尔默认 `false`；只有勾选 `true` 且运行 ref 是 `v*` tag 才发布，勾选了却在分支上运行会直接失败并说明原因。
