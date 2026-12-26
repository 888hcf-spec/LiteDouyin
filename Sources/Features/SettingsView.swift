import SwiftUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var douyin: DouyinManager
    @Environment(\.dismiss) var dismiss
    @State private var manualCode = ""
    @State private var manualState = ""
    @State private var showClearConfirm = false

    var body: some View {
        NavigationStack {
            Form {
                Section("外观") {
                    Picker("主题", selection: $store.appearanceRaw) {
                        Text("跟随系统").tag("system")
                        Text("浅色").tag("light")
                        Text("深色").tag("dark")
                    }
                }
                Section("Agent 模型") {
                    NavigationLink("模型管理（OpenAI / DeepSeek / Gemini / Claude / 自定义）") {
                        ModelSettingsView()
                    }
                    HStack {
                        Text("当前模型")
                        Spacer()
                        Text("\(store.selectedModel.provider.rawValue) · \(store.selectedModel.model)")
                            .foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Section("抖音授权（官方开放平台）") {
                    HStack {
                        Text("登录状态")
                        Spacer()
                        Text(douyin.loginState.label)
                            .foregroundStyle(douyin.loginState == .loggedIn ? .green : .orange)
                    }
                    TextField("client_key", text: $douyin.clientKey)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    SecureField("client_secret（直连模式，存 Keychain）", text: $douyin.clientSecret)
                    TextField("服务端交换地址（可选，生产推荐）", text: $douyin.serverExchangeURL)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                    TextField("回调地址 redirect_uri", text: $douyin.redirectURI)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    TextField("scopes（逗号分隔）", text: $douyin.scopes)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    HStack {
                        Button("复制推荐 scopes") {
                            UIPasteboard.general.string = "user_info,video.list,following.list,fans.list"
                        }
                        Spacer()
                        Button("复制回调示例") {
                            UIPasteboard.general.string = "litedouyin://oauth"
                        }
                    }
                    .font(.caption)
                    Button("保存授权配置") {
                        douyin.saveConfig()
                        store.notify(title: "抖音授权配置已保存", body: "凭证保存在 Keychain，不会上传。")
                    }
                    if douyin.isLoggedIn {
                        Button("同步账号数据") {
                            Task {
                                let videos = await douyin.syncAll()
                                if douyin.isLoggedIn && !douyin.openID.isEmpty {
                                    store.switchAccount(namespace: douyin.openID)
                                    store.replaceDouyinVideos(videos)
                                }
                            }
                        }
                        Button("退出登录并清除该账号本地数据", role: .destructive) {
                            let namespace = douyin.openID
                            douyin.logout(clearAccountData: true)
                            if !namespace.isEmpty {
                                store.clearAccountData(namespace: namespace)
                            }
                            store.switchAccount(namespace: "guest")
                        }
                    } else {
                        Button("用官方授权页登录抖音") { douyin.startAuthorization() }
                    }
                    TextField("手动粘贴授权 code（回调为 https 时）", text: $manualCode)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    TextField("手动粘贴回调 state（与 code 一起）", text: $manualState)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    Button("用 code + state 换取登录") {
                        Task {
                            await douyin.exchangeManualCode(manualCode, state: manualState)
                            if douyin.isLoggedIn && !douyin.openID.isEmpty {
                                store.switchAccount(namespace: douyin.openID)
                            }
                        }
                    }
                    .disabled(manualCode.trimmingCharacters(in: .whitespaces).isEmpty)
                    Text("接入指引：1）在 open.douyin.com 入驻并创建移动/网站应用；2）在应用里配置回调地址（与上方一致）；3）申请 user_info、video.list 等能力并等审核；4）把 client_key 填到这里。")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("安全提示：client_secret 放在手机 App 里可被提取，Keychain 不是保险箱。生产环境请填「服务端交换地址」，由你自己的服务端持有 secret 换 Token（设计见仓库 docs/SECURITY.md）；直连模式仅适合个人开发者自用。手动粘贴 code 时请同时粘贴 state 校验；没有待验证授权时无法校验 state，请确认 code 来源可信。")
                        .font(.caption).foregroundStyle(.orange)
                    if !douyin.lastError.isEmpty {
                        Text(douyin.lastError).font(.caption).foregroundStyle(.orange)
                    }
                }
                Section("数据管理") {
                    Button("清空浏览历史") { store.clearHistory() }
                    Button("清空搜索历史") { store.clearSearchHistory() }
                    Button("清空导出缓存") { store.clearExports() }
                    Button("删除示例视频") {
                        for v in store.videos.filter({ $0.source == .sample }) {
                            store.deleteVideo(v)
                        }
                    }
                }
                Section("关于") {
                    NavigationLink("能力矩阵（官方接口边界）") { CapabilityMatrixView() }
                    HStack {
                        Text("版本")
                        Spacer()
                        Text(AppVersion.display()).foregroundStyle(.secondary)
                    }
                    Text("轻抖是独立开发的第三方客户端，与抖音及字节跳动无隶属关系。无广告、无广告 SDK；AI 模型由用户自备 API Key。开源许可见仓库 README。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("设置")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

struct ModelSettingsView: View {
    @EnvironmentObject var store: AppStore
    @State private var testResults: [String: String] = [:]
    @State private var keyInputs: [String: String] = [:]

    var body: some View {
        Form {
            Section {
                Text("API Key 只保存在 iOS Keychain，不会写进源码或上传。五家供应商均支持 Tool Calling：OpenAI 兼容类流式输出并解析 tool_calls，Claude/Gemini 工具轮次非流式。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(store.modelConfigs) { config in
                Section(config.provider.rawValue) {
                    HStack {
                        Button {
                            store.selectedModelID = config.id
                            store.save()
                        } label: {
                            Label(store.selectedModelID == config.id ? "当前使用" : "设为当前",
                                  systemImage: store.selectedModelID == config.id
                                    ? "checkmark.circle.fill" : "circle")
                        }
                        Spacer()
                        if !(KeychainStore.get(config.provider.keychainKey) ?? "").isEmpty {
                            Text("已填 Key").font(.caption).foregroundStyle(.green)
                        }
                    }
                    TextField("Base URL", text: binding(config.id, \.baseURL))
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    TextField("模型名", text: binding(config.id, \.model))
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    HStack {
                        Text("温度 \(String(format: "%.1f", config.temperature))").font(.caption)
                        Slider(value: binding(config.id, \.temperature), in: 0...1.5)
                    }
                    SecureField("API Key", text: Binding(
                        get: { keyInputs[config.id] ?? "" },
                        set: { keyInputs[config.id] = $0 }))
                    HStack {
                        Button("保存 Key") {
                            let key = (keyInputs[config.id] ?? "")
                                .trimmingCharacters(in: .whitespaces)
                            if key.isEmpty {
                                KeychainStore.delete(config.provider.keychainKey)
                            } else {
                                KeychainStore.set(key, for: config.provider.keychainKey)
                            }
                            keyInputs[config.id] = ""
                            testResults[config.id] = "Key 已保存到 Keychain。"
                        }
                        Spacer()
                        Button("测试连接") {
                            testResults[config.id] = "测试中…"
                            Task {
                                let result = await AgentProviderClient.testConnection(config: config)
                                testResults[config.id] = result
                            }
                        }
                    }
                    if let result = testResults[config.id] {
                        Text(result).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("模型管理")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func binding<T>(_ id: String, _ keyPath: WritableKeyPath<ModelConfig, T>) -> Binding<T> {
        Binding(
            get: { store.modelConfigs.first(where: { $0.id == id })![keyPath: keyPath] },
            set: { newValue in
                if let i = store.modelConfigs.firstIndex(where: { $0.id == id }) {
                    store.modelConfigs[i][keyPath: keyPath] = newValue
                    store.save()
                }
            })
    }
}
