# 轻抖 LiteDouyin 安全说明

本文说明轻抖的凭证风险、推荐的服务端 Token 交换架构、Keychain 与文件保护、数据隔离原则。轻抖不内置任何抖音凭证、不内置公共交换服务端；所有 `client_key` / `client_secret`、模型 API Key 与 Token 都由用户自行配置与保管。

## 1. `client_secret` 放在客户端的可提取风险

抖音开放平台的 code 换 token、refresh_token 刷新都需要 `client_secret`。只要 secret 出现在客户端，**无论存放在哪里，都存在被提取的风险**：

- 写死在 App 包里：可被解包、字符串扫描、逆向直接读出，等于公开。
- 由用户在设置页自填并存 Keychain（轻抖的本机直连模式）：比写死安全得多，但仍不能保证不可提取。设备越狱、调试注入、备份提取、恶意签名包、用户把 secret 发给他人等场景下，secret 仍可能泄露。Keychain 提高的是提取门槛，不是把 secret 变成“只可使用、不可读出”的硬件密钥。
- 一旦 secret 泄露，攻击者可冒充该开放平台应用，用窃得的授权 code / refresh_token 换取 Token，或进行钓鱼授权，责任与封禁风险落在应用所有者身上。

因此：

- **个人自用、自己建应用、自己填 secret** 时，本机直连模式的风险主要由用户自己承担；请勿把自己的 `client_secret` 发给任何人，也不要把填好 secret 的包分发给他人。
- **要分发给多人使用**时，不要把同一个 `client_secret` 放进客户端或让所有用户共用；应使用下文的服务端交换模式，secret 只保存在服务端。
- 怀疑 secret 泄露时，立即在抖音开放平台重置 secret，并让已登录用户重新授权。

## 2. 服务端 Token 交换模式（推荐架构）

服务端交换模式下，App 永远不接触 `client_secret`：App 完成官方授权页登录拿到一次性 `code` 后，把 `code` 交给用户自建的服务端，由服务端持 secret 向抖音开放平台换 Token 再返回给 App；刷新同理。轻抖只定义接口约定，不提供公共服务端，用户需自行部署（例如自己的云函数 / VPS），并在 App 设置中填写自己的交换服务地址。

### 2.1 接口设计

所有接口只走 HTTPS，请求与响应均为 JSON。服务端地址由用户配置，App 不写死任何第三方交换域名。

#### `POST /douyin/oauth/exchange`

用授权 code 换 Token。

请求体：

```json
{
  "code": "<授权回调得到的一次性 code>",
  "redirect_uri": "<与开放平台配置一致的回调地址>",
  "client_key": "<开放平台应用 client_key>"
}
```

服务端行为：

1. 校验调用者身份（见 2.2），校验 `client_key` 是否为本服务允许的应用，校验 `redirect_uri` 是否在白名单内；不通过直接拒绝，不向抖音发起请求。
2. 用服务端保存的 `client_secret` 调用抖音官方 `POST https://open.douyin.com/oauth/access_token/`（`client_key` + `client_secret` + `code` + `grant_type=authorization_code`）。
3. 把抖音返回的 Token 字段原样以 JSON 返回给 App，例如：

```json
{
  "access_token": "<access_token>",
  "refresh_token": "<refresh_token>",
  "expires_in": 1296000,
  "refresh_expires_in": 2592000,
  "open_id": "<open_id>",
  "scope": "<实际授权 scopes>"
}
```

字段以抖音官方接口实际返回为准，服务端不臆造字段；官方返回错误时，服务端返回非 2xx 状态码与脱敏后的错误信息（错误码与简要描述），不把 secret、完整上游请求或堆栈返回给客户端。

#### `POST /douyin/oauth/refresh`

用 refresh_token 刷新 access_token。

请求体：

```json
{
  "refresh_token": "<当前 refresh_token>"
}
```

服务端行为：

1. 校验调用者身份与限流（见 2.2、2.3）。
2. 用服务端保存的 `client_key` / `client_secret` 调用抖音官方 `POST https://open.douyin.com/oauth/refresh_token/`。
3. 返回刷新后的 Token JSON（字段同 exchange，以官方返回为准；若官方轮换了 refresh_token，App 必须保存新值并丢弃旧值）。

刷新失败（如 refresh_token 过期或被撤销）时返回非 2xx，App 的 Token 状态机转入“需重新授权”状态并提示用户重新登录，不静默重试到天荒地老，也不假装仍处于已登录状态。

### 2.2 服务端必须做的安全控制

- **secret 只存服务端**：`client_secret` 存放在服务端的密钥管理 / 环境变量中，不进代码仓库、不下发到客户端、不出现在任何响应与日志里。
- **校验用户身份**：交换接口不能做成谁都能调用的开放代理。至少做到：校验 App 侧携带的用户凭证（如用户自建账号体系的登录态、或部署时约定的访问令牌），并校验 `client_key` 与 `redirect_uri` 白名单；无法确认调用者身份时拒绝交换。注意：写死在 App 里的“接口密钥”同样可被提取，只能作为弱校验，不能替代用户身份校验。
- **限流**：按用户身份与 IP 对 exchange / refresh 做频率限制（如每用户每分钟次数上限、异常 code 重放拦截），防止被刷接口、撞 code 或放大调用抖音官方接口导致应用被限流/封禁。`code` 是一次性的，同一 code 重复提交应直接拒绝。
- **日志脱敏**：日志只记录时间、接口名、结果状态、错误码等元信息；禁止记录 `client_secret`、`code`、`access_token`、`refresh_token`、完整请求/响应体。确需排查时只记录不可逆的摘要或前后各极少数字符，并设置日志保留期限。
- **传输安全**：只提供 HTTPS，证书有效；App 侧不接受自签名证书绕过、不降级到 HTTP。
- **最小权限**：服务端只做 exchange / refresh 两件事，不保存用户 Token（无状态转发），不代理 userinfo / video/list 等业务接口，缩小泄露面。若业务上必须保存 Token，应加密存储并单独评估风险，本文不推荐。
- **错误不泄露内部信息**：对客户端只返回脱敏错误，不返回上游完整响应、secret 相关提示或服务端路径。

### 2.3 App 侧配合

- 授权请求生成随机 `state` 并在回调时严格校验，校验失败拒绝登录，防止回调伪造/串话。
- `code` 只经 HTTPS 发给用户自己配置的交换服务，不发给任何其他地址，不写日志。
- 拿到的 Token 只存 Keychain；Token 状态机明确区分未登录 / 授权中 / 已登录 / 刷新中 / 已过期 / 需重新授权，刷新失败如实提示重新授权。
- 未配置交换服务时才使用本机直连模式，并在设置页明确提示 `client_secret` 的可提取风险（见第 1 节）。

## 3. Keychain 与文件保护

- **密钥只进 Keychain**：抖音 `client_secret`（直连模式）、access_token / refresh_token、各模型供应商 API Key 只保存在 iOS Keychain，不写入 UserDefaults、普通文件或日志。退出登录时删除对应 Token；删除模型配置时删除对应 Key。
- **本地文件启用文件保护**：本地持久化数据（草稿、收藏、历史、同步缓存等）启用 iOS Data Protection，设备锁定时文件不可读；敏感程度更高的数据应使用更严格的保护等级。文件保护依赖设备锁屏密码，无锁屏密码时保护强度有限，这是 iOS 平台的固有边界。
- **不打敏感日志**：App 日志与崩溃信息不包含 Token、secret、API Key、授权 code；上报问题时请勿把包含凭证的截图/日志发给他人。
- **仓库零凭证**：代码仓库、Release 附件与 CI artifact 不包含任何 API Key、Token、Cookie、签名私钥或 `client_secret`；CI 只构建未签名 IPA，签名由用户用自己的 Apple ID 在本机完成。

## 4. 数据隔离

- **账号数据与本地数据隔离**：抖音授权同步的数据（资料、作品、关注/粉丝）与本地数据（导入视频、收藏、草稿、本地评论）分开存储、分开标注来源；切换抖音账号或退出登录时，旧账号的同步数据不串到新账号，本地数据不被误当作抖音官方数据展示。
- **来源如实标注**：授权作品、本地导入、用户直链、示例源在 UI 上明确区分；官方未开放的能力（推荐流、私信、评论发布等）如实标注，不用本地数据冒充。
- **总数未知不冒充**：关注/粉丝总数接口未返回时显示未知（「—」），不用已拉取列表条数冒充总数。
- **Agent 工具边界**：Agent 工具只读真实的本地/已授权数据；写动作（发布、评论、私信、关注）只生成草稿并经用户确认，同一确认重复触发只执行一次（确认幂等）；官方接口不支持时保留草稿并说明，绝不假装已发送。模型 API Key 只用于用户配置的供应商地址，工具结果注入模型上下文前不包含 Token/secret。
- **合法视频来源**：只播放授权作品、用户导入的本地视频、用户有权观看的直链与标注示例源；禁止 Cookie 盗用、抓包伪造、绕风控、盗链、绕过付费墙/DRM。

## 5. 报告安全问题

发现安全问题时，请不要在公开 Issue 中贴出任何真实 Token、secret 或 API Key；先私下联系仓库维护者，描述影响范围与复现步骤（凭证打码），待修复后再公开细节。
