# 轻抖 LiteDouyin 架构

原生 SwiftUI，iOS 17 部署目标，iPhone 优先、iPad 自适应。无第三方依赖（仅 Apple 框架：SwiftUI / AVFoundation / PhotosUI / Speech / AuthenticationServices / Security）。

## 模块（Sources/）

| 模块 | 职责 |
|---|---|
| `App` | 入口、根 Tab（首页/搜索/Agent/我的）、共享封面/头像组件 |
| `DesignSystem` | Liquid Glass 封装（iOS 26+ 官方 `.glassEffect`/`GlassEffectContainer`，低版本材质回退）、主题色、原创吉祥物「小轻」 |
| `Models` | VideoItem / Comment / Draft / Chat / AgentTask / Notification / DouyinProfile / ModelConfig、格式化工具 |
| `Services` | `AppStore`（本地数据与持久化、导入、封面提取）、`KeychainStore`（所有密钥） |
| `Douyin` | `DouyinManager`（官方 OAuth、token 刷新、资料/作品/关注粉丝同步、宽容 JSON 解析）、能力矩阵 |
| `Player` | `PlayerController`（AVPlayer 封装：自动播放、循环、进度、seek、错误状态）、`AVPlayerLayer` 视图 |
| `Agent` | `AgentProviderClient`（OpenAI/DeepSeek/自定义 SSE 流式、Gemini、Claude）、`AgentToolRegistry`（工具注册与意图路由）、`AgentEngine`（任务分解、步骤记录、确认门、取消/重试、本地回退） |
| `Features` | Feed / Search / Profile / Agent / Publish / Toolbox / Messages / Settings 页面 |

## 关键设计

- **播放器与 UI 分离**：全 feed 共用一个 `PlayerController`，只加载当前页，其余页显示封面，省内存与流量。
- **数据层分离**：`AppStore` 只管本地与已同步数据（JSON 落盘 Documents）；抖音网络只在 `DouyinManager`；密钥只进 Keychain。
- **Agent 与供应商分离**：工具注册表与模型客户端解耦；工具结果作为上下文注入模型；无 Key 时确定性本地回答；写动作走确认门。
- **诚实边界**：能力矩阵是代码内单一事实源（`CapabilityMatrix`），UI 与文档共用同一口径。
- **编译安全**：Swift 5 语言模式、`@MainActor` 标注、少用冷门 API；XcodeGen 生成工程，CI 跑单元测试 + 未签名构建 + 自动 Release。

## 构建与发布

`.github/workflows/build-ipa.yml`：push main → 生成图标（`make_icon.py`）→ XcodeGen → 模拟器测试 → iphoneos 未签名构建 → ditto 打包 Payload 出 IPA + SHA256 → 按 `MARKETING_VERSION` 派生 tag，自动创建/更新 GitHub Release 并附 IPA、SHA256、INSTALL.md、preview.png。改版本号即出新正式版。
