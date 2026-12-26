import SwiftUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var douyin: DouyinManager
    @Environment(\.dismiss) var dismiss
    @State private var manualCode = ""
    @State private var manualState = ""
    @State private var showClearConfirm = false
    @State private var showLogoutConfirm = false

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
            Form {
                Section {
                    appearanceRow(value: "system", title: "跟随系统",
                                  subtitle: "随 iPhone 外观自动切换", icon: "circle.lefthalf.filled")
                    appearanceRow(value: "light", title: "浅色",
                                  subtitle: "白 / 浅底，深色文字", icon: "sun.max.fill")
                    appearanceRow(value: "dark", title: "深色",
                                  subtitle: "精致深色底，浅色文字", icon: "moon.fill")
                } header: {
                    Text("外观")
                } footer: {
                    Text(LDAppearance.launchOverride != nil
                         ? "当前由启动参数 -appearance 覆盖（仅截图/调试），本次运行不随此处选择变化；选择会保存，下次正常启动生效。"
                         : "切换立即生效，无需重启；选择会保存。默认跟随系统。")
                }
                Section("Agent 模型") {
                    NavigationLink("模型管理（OpenAI / DeepSeek / Gemini / Claude / 自定义）") {
                        ModelSettingsView()
                    }
                    HStack {
                        Text("当前模型")
                        Spacer()
                        Text("\(store.selectedModel.provider.rawValue) · \(store.selectedModel.model)")
                            .foregroundStyle(LDTheme.textSecondary).lineLimit(1)
                    }
                }
                Section("抖音授权（官方开放平台）") {
                    HStack {
                        Text("登录状态")
                        Spacer()
                        Text(douyin.loginState.label)
                            .foregroundStyle(douyin.loginState == .loggedIn ? LDTheme.success : LDTheme.warning)
                    }
                    .id("douyin-auth")
                    if douyin.isLoggedIn {
                        LabeledContent("当前账号",
                                       value: douyin.profile?.nickname ?? "已授权（资料待同步）")
                        LabeledContent("授权 ID", value: DouyinProfile.maskAuthorizationID(douyin.openID))
                        Text("授权 ID 是 open_id，不是抖音号；官方接口不返回抖音号，这里不冒充。")
                            .font(.caption).foregroundStyle(LDTheme.textSecondary)
                        LabeledContent("授权范围",
                                       value: douyin.authorizedScopes.isEmpty ? "接口未返回（未知）" : douyin.authorizedScopes)
                        if let expiry = douyin.tokenExpiryDate {
                            LabeledContent("授权到期", value: Format.date(expiry))
                        }
                        LabeledContent("最后同步",
                                       value: douyin.lastSync.map { Format.date($0) } ?? "尚未同步")
                    }
                    if !douyin.accounts.isEmpty {
                        ForEach(douyin.accounts) { account in
                            HStack(spacing: 10) {
                                AvatarView(urlString: account.avatarURL,
                                           name: account.displayName, size: 32)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(account.displayName).lineLimit(1)
                                    Text("授权 ID（非抖音号）：\(account.maskedAuthorizationID)"
                                         + (account.isCurrent ? " · 当前"
                                            : (account.isAuthorized ? "" : " · 需重新授权")))
                                        .font(.caption2).foregroundStyle(LDTheme.textSecondary)
                                }
                                Spacer()
                                if !account.isCurrent && account.isAuthorized {
                                    Button("切换") {
                                        if douyin.switchAccount(openID: account.openID) {
                                            store.switchAccount(namespace: account.openID)
                                        }
                                    }
                                    .font(.caption.weight(.semibold))
                                }
                            }
                        }
                    }
                    if !douyin.isConfigured {
                        VStack(alignment: .leading, spacing: 6) {
                            Label("尚未配置凭证，暂时无法登录", systemImage: "exclamationmark.circle")
                                .font(.subheadline.bold()).foregroundStyle(LDTheme.warning)
                            Text("申请与本机配置：1）在 open.douyin.com 入驻开放平台并完成主体认证；2）创建应用，拿到 client_key / client_secret；3）在应用后台登记回调地址（与下方一致）并申请 user_info、video.list 等 scope 等审核；4）把 client_key 填到下方，client_secret 只存本机 Keychain（或改填自建服务端交换地址，secret 不进手机）。没有凭证时只能用本地/示例功能，轻抖不会用 Cookie 或密码代登录绕过。")
                                .font(.caption).foregroundStyle(LDTheme.textSecondary)
                        }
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
                                let result = await douyin.syncAll()
                                store.applyDouyinSync(result,
                                                      currentOpenID: douyin.openID)
                                douyin.consumeSyncResult(id: result.id)
                            }
                        }
                        Button("重新授权当前账号") { douyin.reauthorize() }
                        Button("添加另一个抖音账号") { douyin.addAccount() }
                        Button("退出登录…", role: .destructive) {
                            showLogoutConfirm = true
                        }
                    } else if douyin.needsReauthorization {
                        Button("重新授权登录抖音") { douyin.reauthorize() }
                        Button("添加另一个抖音账号") { douyin.addAccount() }
                    } else {
                        Button("用官方授权页登录抖音") { douyin.startAuthorization() }
                        Button("添加抖音账号") { douyin.addAccount() }
                    }
                    TextField("手动粘贴授权 code（回调为 https 时）", text: $manualCode)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    TextField("手动粘贴回调 state（与 code 一起）", text: $manualState)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    Button("用 code + state 换取登录") {
                        Task {
                            // exchange publishes the sync result; apply it
                            // here (RootView would also apply it once).
                            if let result = await douyin.exchangeManualCode(
                                manualCode, state: manualState) {
                                store.applyDouyinSync(result,
                                                      currentOpenID: douyin.openID)
                                douyin.consumeSyncResult(id: result.id)
                            }
                        }
                    }
                    .disabled(manualCode.trimmingCharacters(in: .whitespaces).isEmpty)
                    Text("接入指引：1）在 open.douyin.com 入驻并创建移动/网站应用；2）在应用里配置回调地址（与上方一致）；3）申请 user_info、video.list 等能力并等审核；4）把 client_key 填到这里。")
                        .font(.caption).foregroundStyle(LDTheme.textSecondary)
                    Text("安全提示：client_secret 放在手机 App 里可被提取，Keychain 不是保险箱。生产环境请填「服务端交换地址」，由你自己的服务端持有 secret 换 Token（设计见仓库 docs/SECURITY.md）；直连模式仅适合个人开发者自用。手动粘贴 code 时请同时粘贴 state 校验；没有待验证授权时无法校验 state，请确认 code 来源可信。")
                        .font(.caption).foregroundStyle(LDTheme.warning)
                    if !douyin.lastError.isEmpty {
                        Text(douyin.lastError).font(.caption).foregroundStyle(LDTheme.warning)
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
                        Text(AppVersion.display()).foregroundStyle(LDTheme.textSecondary)
                    }
                    Text("轻抖是独立开发的第三方客户端，与抖音及字节跳动无隶属关系。无广告、无广告 SDK；AI 模型由用户自备 API Key。开源许可见仓库 README。")
                        .font(.caption).foregroundStyle(LDTheme.textSecondary)
                }
            }
            .ldListPage()
            .confirmationDialog("退出抖音授权？", isPresented: $showLogoutConfirm,
                                titleVisibility: .visible) {
                Button("仅退出，保留本地数据") { logout(clearLocalData: false) }
                Button("退出并清除该账号本地数据", role: .destructive) {
                    logout(clearLocalData: true)
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("仅退出：清除本机授权凭证，保留本地数据，重新授权后可继续使用。退出并清除：同时删除该账号本地数据，不可恢复。两者都只是本机退出，不宣称已在抖音服务端撤销授权。")
            }
            .navigationTitle("设置")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear {
                // CI screenshot: -initialSettingsSection douyin lands on
                // the authorization section.
                if AppStore.launchArgumentValue("-initialSettingsSection") == "douyin" {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        withAnimation { proxy.scrollTo("douyin-auth", anchor: .top) }
                    }
                }
            }
            }
        }
        .ldPage()
    }

    private func logout(clearLocalData: Bool) {
        let namespace = douyin.openID
        douyin.logout(clearAccountData: clearLocalData)
        if clearLocalData && !namespace.isEmpty {
            store.clearAccountData(namespace: namespace)
        }
        store.switchAccount(namespace: "guest")
    }

    private func appearanceRow(value: String, title: String,
                               subtitle: String, icon: String) -> some View {
        Button {
            store.appearanceRaw = value
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .foregroundStyle(LDTheme.accentCyan)
                    .frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(LDTheme.textPrimary)
                    Text(subtitle).font(.caption)
                        .foregroundStyle(LDTheme.textSecondary)
                }
                Spacer()
                if store.appearanceRaw == value {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(LDTheme.accentCyan)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(store.appearanceRaw == value ? .isSelected : [])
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
                    .font(.caption).foregroundStyle(LDTheme.textSecondary)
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
                            Text("已填 Key").font(.caption).foregroundStyle(LDTheme.success)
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
                        Text(result).font(.caption).foregroundStyle(LDTheme.textSecondary)
                    }
                }
            }
        }
        .ldListPage()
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
