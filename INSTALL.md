# 轻抖 LiteDouyin 安装说明

轻抖的 IPA 是**未签名包**（没有 Apple 付费开发者证书，未经 Apple 官方签名），需要用全能签等工具用你自己的 Apple ID 个人签名后安装到 iPhone。

## 步骤

1. 打开 GitHub Release 页面，下载最新版 `LiteDouyin-v<版本号>-unsigned.ipa`（以及可选的 `.sha256` 校验文件）。
2. 在 iPhone 上打开「全能签」，导入下载的 IPA。
3. 选择你的 Apple ID 证书签名（免费 Apple ID 即可；免费签名通常 7 天有效，到期后在全能签里重新签名即可，数据一般保留）。
4. 签名完成后安装，回到桌面打开「轻抖」。
5. 若提示「未受信任的开发者」：到 iOS「设置 → 通用 → VPN 与设备管理」里信任你的开发者证书。

## 首次使用

- 首页内置 3 条明确标注的示例测试流（Apple 公开 HLS），用于验证播放器，可长按删除。
- 点右上角「+」导入本地视频发布/保存草稿；点链接图标添加你有权观看的视频直链。
- 想接真实抖音账号：先在抖音开放平台（open.douyin.com）入驻创建应用并申请能力审核，拿到 `client_key` / `client_secret` 后，在轻抖「设置 → 抖音授权」填写，再到「我的」登录授权。没有开放平台应用时，本地功能与 Agent 本地工具仍可正常使用。
- 想用 AI 对话：在「设置 → Agent 模型」填入你自己的 OpenAI / DeepSeek / Gemini / Claude 或任意 OpenAI 兼容服务的 API Key（只存本机 Keychain）。

## 更新

每个正式版本都会在 GitHub Release 发布新 IPA。下载新版后用全能签覆盖签名安装即可（Bundle ID 不变，本地数据保留）。

## 说明

- 最低系统 iOS 17；iOS 26+ 显示官方 Liquid Glass 效果。
- 全应用无广告、无广告 SDK。
- 抖音推荐流、私信、评论发布等官方未开放功能无法实现，应用内已如实标注，详见仓库 `docs/CAPABILITY_MATRIX.md`。
