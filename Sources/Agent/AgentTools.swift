import Foundation

/// Truthful tool result: the text plus how it must be classified. Tools
/// read only real local data or data synced via official Douyin OAuth;
/// write actions only ever create drafts needing explicit confirmation.
/// noData = nothing real to report, degraded = local template / demo data /
/// partial result, succeeded = a real result (a created draft counts, and
/// its text still says nothing was sent).
struct ToolOutcome {
    var text: String
    var status: AgentTaskRecord.Status
    var usedDemoData: Bool = false
    var usedLocalTemplate: Bool = false
    var errorMessage: String? = nil
}

struct AgentTool: Identifiable {
    var id: String
    var title: String
    var keywords: [String]
    /// Model-facing description for Tool Calling.
    var toolDescription: String = ""
    /// JSON Schema (as JSON text) for the tool parameters object.
    var parametersJSON: String = "{\"type\":\"object\",\"properties\":{}}"
    var needsConfirmation: Bool = false
    /// Arguments come from the model tool call (or empty in local mode);
    /// prompt is the original user text for local deterministic mode.
    /// Async since v1.4.0: syncDouyin really awaits the official APIs.
    var runOutcome: @MainActor (AppStore, DouyinManager, String, [String: String]) async -> ToolOutcome

    /// Text-only compatibility wrapper over runOutcome.
    var run: @MainActor (AppStore, DouyinManager, String, [String: String]) async -> String {
        let outcome = runOutcome
        return { store, douyin, prompt, args in
            await outcome(store, douyin, prompt, args).text
        }
    }

    var parametersSchema: [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(parametersJSON.utf8))) as? [String: Any]
            ?? ["type": "object", "properties": [String: Any]()]
    }
}

enum AgentToolRegistry {
    @MainActor
    static let all: [AgentTool] = [
        AgentTool(id: "profile", title: "读取账号资料",
                  keywords: ["账号", "资料", "我的抖音", "分析一下我", "分析我的账号"]) { _, douyin, _, _ in
            guard douyin.isLoggedIn, let p = douyin.profile else {
                return ToolOutcome(
                    text: "尚未登录抖音或未同步到资料。请到「我的」用官方 OAuth 授权登录（需先在设置里填写开放平台 client_key/client_secret）。在登录前我不会编造账号数据。",
                    status: .noData)
            }
            var lines = ["昵称：\(p.nickname)", "简介：\(p.signature.isEmpty ? "（未填写）" : p.signature)"]
            lines.append(douyin.maskedAuthorizationIDLabel)
            if !p.city.isEmpty { lines.append("地区：\(p.province) \(p.city)") }
            lines.append("关注：\(douyin.followingCount.map(String.init) ?? "未知（接口未返回总数）")")
            lines.append("粉丝：\(douyin.fansCount.map(String.init) ?? "未知（接口未返回总数）")")
            lines.append("授权范围：\(douyin.authorizedScopes.isEmpty ? "接口未返回（未知）" : douyin.authorizedScopes)")
            if let expiry = douyin.tokenExpiryDate {
                lines.append("授权到期：\(Format.date(expiry))")
            }
            lines.append(sourceLine(douyin))
            return ToolOutcome(text: lines.joined(separator: "\n"), status: .succeeded)
        },
        AgentTool(id: "works", title: "读取作品列表",
                  keywords: ["作品", "视频列表", "最近十条", "最近的视频", "发布了什么"]) { store, douyin, _, args in
            let works = store.videos.filter { $0.source == .douyin }
            if works.isEmpty {
                return ToolOutcome(
                    text: "暂无数据：没有已同步的抖音作品。登录并同步后（scope video.list），这里会列出真实作品；在那之前我不会用示例数据冒充你的作品。",
                    status: .noData)
            }
            let limit = worksLimit(args)
            var lines = ["已同步授权作品 \(works.count) 条，显示前 \(min(limit, works.count)) 条（官方离线统计）："]
            lines += works.prefix(limit).enumerated().map { i, v in
                "\(i + 1). 《\(v.title)》播放 \(Format.compactNumber(v.playCount)) · 赞 \(Format.compactNumber(v.likeCount)) · 评论 \(Format.compactNumber(v.commentCount)) · 分享 \(Format.compactNumber(v.shareCount))（\(Format.date(v.createdAt))）"
            }
            lines.append(sourceLine(douyin))
            return ToolOutcome(text: lines.joined(separator: "\n"), status: .succeeded)
        },
        AgentTool(id: "analyze", title: "作品数据分析",
                  keywords: ["分析", "播放量", "为什么下降", "效果最好", "数据", "运营", "趋势"]) { store, douyin, _, _ in
            analyzeWorks(store: store, douyin: douyin)
        },
        AgentTool(id: "favorites", title: "整理收藏",
                  keywords: ["收藏", "喜欢", "整理"]) { store, _, _, _ in
            // Demo samples never count as the user's real favorites/likes.
            let favs = store.favoriteVideosExcludingDemo
            let liked = store.likedVideosExcludingDemo
            let excludedDemo = store.demoFavoriteOrLikedCount
            if favs.isEmpty && liked.isEmpty {
                var text = "本地收藏与喜欢都是空的。在首页双击点赞、点星标收藏后，我可以按主题帮你整理。注意：抖音侧的点赞/收藏列表官方未开放，这里只有轻抖本地数据。"
                if excludedDemo > 0 {
                    text = "你收藏/喜欢的只有示例视频（\(excludedDemo) 条，已排除不计入），没有真实收藏或喜欢。在真实视频上双击点赞、点星标收藏后，我再帮你整理；抖音侧的点赞/收藏列表官方未开放，这里只有轻抖本地数据。"
                }
                return ToolOutcome(text: text, status: .noData)
            }
            var byTag: [String: [String]] = [:]
            for v in favs + liked {
                let key = v.tags.first ?? "未分类"
                byTag[key, default: []].append(v.title)
            }
            var lines = ["本地收藏 \(favs.count) 条、喜欢 \(liked.count) 条（已排除示例 \(excludedDemo) 条），按主题整理："]
            for (tag, titles) in byTag.sorted(by: { $0.value.count > $1.value.count }) {
                lines.append("· \(tag)（\(titles.count)）：\(titles.prefix(5).joined(separator: "；"))")
            }
            lines.append("来源：轻抖本机数据（本地喜欢/收藏，不与抖音同步）。")
            return ToolOutcome(text: lines.joined(separator: "\n"), status: .succeeded)
        },
        AgentTool(id: "local", title: "本地视频列表",
                  keywords: ["本地", "素材", "导入"]) { store, _, _, _ in
            let locals = store.videos.filter { $0.source == .local }
            if locals.isEmpty {
                return ToolOutcome(text: "本地还没有导入的视频。可以在首页点「+」发布入口，或在工具箱里导入。",
                                   status: .noData)
            }
            var lines = locals.enumerated().map { i, v in
                "\(i + 1). 《\(v.title)》时长 \(Format.duration(v.durationSeconds))"
            }
            lines.append("来源：本机导入视频（本地数据）。")
            return ToolOutcome(text: lines.joined(separator: "\n"), status: .succeeded)
        },
        AgentTool(id: "summary", title: "视频总结",
                  keywords: ["总结", "蒸馏", "概括", "讲了什么"]) { store, _, prompt, args in
            summarize(store: store, prompt: prompt, title: args["title"])
        },
        AgentTool(id: "caption", title: "生成文案",
                  keywords: ["文案", "标题", "脚本", "写一条"]) { _, _, prompt, args in
            // Always a local template here, even when a model chose this
            // tool — classify degraded, never as model output. There is no
            // vision model, so image prompts cannot be "seen" either.
            var text = "文案草稿（本地模板生成，接入模型后会更贴合你的主题）：\n"
                + "「\(args["topic"] ?? extractTopic(prompt))」\n"
                + "把日常过成值得记录的样子。#日常 #记录生活\n"
                + "提示：在设置里配置模型 API Key 后，我会结合你的作品数据生成更个性化的文案。"
            let topicText = (args["topic"] ?? "") + prompt
            if ["图片", "照片", "看图", "这张图", "截图"].contains(where: { topicText.contains($0) }) {
                text += "\n注意：当前没有视觉模型，我看不到图片内容，以上只是按文字主题套的本地模板，没有识别画面。"
            }
            return ToolOutcome(text: text, status: .degraded, usedLocalTemplate: true)
        },
        AgentTool(id: "commentDraft", title: "评论草稿", keywords: ["评论"],
                  needsConfirmation: true) { store, _, prompt, args in
            let text = args["text"] ?? "说得太对了，尤其是「\(extractTopic(prompt))」这一点，深有同感。"
            store.addDraft(Draft(kind: .comment, title: "评论草稿", body: text,
                                 note: "评论发布官方未开放，确认后保留为草稿，需在抖音 App 内手动发布。"))
            return ToolOutcome(
                text: "已生成评论草稿：「\(text)」\n评论发布官方未开放，我不会假装已发送；确认后草稿会保留，你可在抖音 App 内手动发布。",
                status: .succeeded)
        },
        AgentTool(id: "messageDraft", title: "私信草稿", keywords: ["私信", "回复他", "回复她", "发消息给"],
                  needsConfirmation: true) { store, _, prompt, args in
            let text = args["text"] ?? "你好，关于「\(extractTopic(prompt))」，我明天会处理，处理好第一时间告诉你。"
            store.addDraft(Draft(kind: .message, title: "私信草稿", body: text,
                                 note: "私信读写官方未开放，确认后保留为草稿，需在抖音 App 内手动发送。"))
            return ToolOutcome(
                text: "已生成私信草稿：「\(text)」\n私信官方未开放，我不会假装已发送；确认后草稿会保留。",
                status: .succeeded)
        },
        AgentTool(id: "publishDraft", title: "发布草稿", keywords: ["发布", "发视频", "投稿"],
                  needsConfirmation: true) { store, _, prompt, args in
            let title = args["title"] ?? extractTopic(prompt)
            store.addDraft(Draft(kind: .publish, title: title.isEmpty ? "未命名作品" : title,
                                 body: "由 Agent 创建的发布草稿，可在发布页选择视频后补全。",
                                 tags: ["日常"],
                                 note: "官方发布需 video.create.bind 能力与审核；未开通前不假装发布。"))
            return ToolOutcome(
                text: "已创建发布草稿《\(title)》。官方发布接口需 video.create.bind 能力审核，未开通前请在发布页导出后到抖音 App 手动发布；确认后草稿保留。",
                status: .succeeded)
        },
        AgentTool(id: "following", title: "关注数据",
                  keywords: ["关注了谁", "关注列表", "粉丝"]) { _, douyin, _, _ in
            if douyin.followingCount == nil && douyin.fansCount == nil {
                return ToolOutcome(
                    text: "关注/粉丝数据尚未同步成功。这需要开放平台对应 scope 审核通过；未开通时接口会报错，我不会编造名单。",
                    status: .noData)
            }
            let followingText = douyin.followingCount.map { "\($0) 人" } ?? "未知（未同步到总数）"
            let fansText = douyin.fansCount.map { "\($0) 人" } ?? "未知（未同步到总数）"
            return ToolOutcome(
                text: "已同步：关注 \(followingText)，粉丝 \(fansText)。关注/粉丝明细列表需对应 scope 审核通过后才能拉取。\n\(sourceLine(douyin))",
                status: .succeeded)
        },
        AgentTool(id: "syncDouyin", title: "同步抖音数据",
                  keywords: ["同步抖音", "同步账号", "同步作品", "刷新抖音", "同步数据"]) { store, douyin, _, _ in
            guard douyin.isLoggedIn else {
                return ToolOutcome(
                    text: "暂无数据：尚未登录抖音，无法同步。请先在「我的」用官方 OAuth 授权（需先在设置里配置开放平台凭证）；我不会用示例数据冒充同步结果。",
                    status: .noData)
            }
            let result = await douyin.syncAll()
            let applied = store.applyDouyinSync(result,
                                                currentOpenID: douyin.openID)
            douyin.consumeSyncResult(id: result.id)
            var text = result.summaryText
            text += applied
                ? "作品已更新到首页「授权作品」频道。"
                : "作品未更新（同步失败时保留旧作品，不清空）。"
            let status: AgentTaskRecord.Status
            if result.coreSucceeded {
                status = .succeeded
            } else if result.anySucceeded {
                status = .degraded
            } else {
                status = .failed
            }
            return ToolOutcome(text: text, status: status,
                               errorMessage: result.errors.isEmpty
                                   ? nil : result.errors.joined(separator: "；"))
        },
        AgentTool(id: "accountStatus", title: "账号授权状态",
                  keywords: ["账号状态", "登录状态", "授权状态", "授权到期", "授权范围", "几个账号"]) { _, douyin, _, _ in
            accountStatusOutcome(douyin: douyin)
        }
    ]

    /// Source + last-sync line attached to real authorized-data results.
    @MainActor
    static func sourceLine(_ douyin: DouyinManager) -> String {
        if let sync = douyin.lastSync {
            return "来源：抖音官方授权同步 · 最后同步：\(Format.date(sync))（缓存，非实时）"
        }
        return "来源：抖音官方授权同步 · 尚未同步（暂无同步时间）"
    }

    /// works limit argument: default 10, clamped to 1...50.
    static func worksLimit(_ args: [String: String]) -> Int {
        guard let raw = args["limit"], let value = Int(raw) else { return 10 }
        return min(max(value, 1), 50)
    }

    @MainActor
    static func accountStatusOutcome(douyin: DouyinManager) -> ToolOutcome {
        if !douyin.isConfigured && !douyin.isLoggedIn {
            return ToolOutcome(
                text: "尚未配置开放平台凭证（client_key + client_secret 或服务端交换地址），暂时无法登录抖音。请到「设置 → 抖音授权」按指引申请并在本机配置；轻抖不提供 Cookie/密码代登录。暂无授权数据。",
                status: .noData)
        }
        var lines = ["登录状态：\(douyin.loginState.label)"]
        if douyin.isLoggedIn {
            lines.append("当前账号：\(douyin.profile?.nickname ?? "已授权（资料待同步）")")
            lines.append(douyin.maskedAuthorizationIDLabel)
            lines.append("授权范围：\(douyin.authorizedScopes.isEmpty ? "接口未返回（未知）" : douyin.authorizedScopes)")
            if let expiry = douyin.tokenExpiryDate {
                lines.append("授权到期：\(Format.date(expiry))")
            }
            lines.append(sourceLine(douyin))
        }
        if !douyin.accounts.isEmpty {
            let names = douyin.accounts.map {
                "\($0.displayName)（\($0.maskedAuthorizationID)"
                + ($0.isCurrent ? "，当前" : ($0.isAuthorized ? "" : "，需重新授权")) + "）"
            }
            lines.append("本机账号 \(douyin.accounts.count) 个：\(names.joined(separator: "、"))")
        }
        if douyin.needsReauthorization {
            lines.append("授权已失效，请在「我的」点重新授权；失效账号的旧资料已清除展示，不会继续冒充已登录。")
            return ToolOutcome(text: lines.joined(separator: "\n"), status: .degraded)
        }
        if !douyin.isLoggedIn {
            lines.append("暂无授权数据：登录后这里会显示真实账号状态。")
            return ToolOutcome(text: lines.joined(separator: "\n"), status: .noData)
        }
        return ToolOutcome(text: lines.joined(separator: "\n"), status: .succeeded)
    }

    /// Keyword intent routing: returns matched tools in registry order.
    @MainActor
    static func match(prompt: String) -> [AgentTool] {
        let matched = all.filter { tool in
            tool.keywords.contains { prompt.contains($0) }
        }
        return matched.isEmpty ? [] : matched
    }

    static func needsConfirmation(prompt: String) -> Bool {
        ["发布", "发视频", "投稿", "评论", "私信", "回复他", "回复她", "关注他", "关注她"]
            .contains { prompt.contains($0) }
    }

    @MainActor
    static func analyzeWorks(store: AppStore, douyin: DouyinManager? = nil) -> ToolOutcome {
        let works = store.videos.filter { $0.source == .douyin }
        guard !works.isEmpty else {
            let locals = store.videos.filter { $0.source == .local }
            return ToolOutcome(
                text: "暂无已同步的抖音作品数据，无法做真实运营分析（本地视频 \(locals.count) 条没有播放数据）。"
                    + "登录抖音并同步作品后（scope video.list，统计为 30 天内离线数据），我会给出播放/点赞/评论/分享的真实分析。",
                status: .noData)
        }
        let totalPlay = works.reduce(0) { $0 + $1.playCount }
        let totalLike = works.reduce(0) { $0 + $1.likeCount }
        let totalComment = works.reduce(0) { $0 + $1.commentCount }
        let totalShare = works.reduce(0) { $0 + $1.shareCount }
        let sorted = works.sorted { $0.playCount > $1.playCount }
        let avg = totalPlay / max(1, works.count)
        var lines = [
            "共 \(works.count) 条已同步作品：总播放 \(Format.compactNumber(totalPlay))，平均 \(Format.compactNumber(avg))；"
                + "总赞 \(Format.compactNumber(totalLike))，评论 \(Format.compactNumber(totalComment))，分享 \(Format.compactNumber(totalShare))。"
        ]
        if totalPlay > 0 {
            let rate = Double(totalLike + totalComment + totalShare) / Double(totalPlay) * 100
            lines.append(String(format: "整体互动率约 %.2f%%（赞+评论+分享 ÷ 播放）。", rate))
        }
        lines.append("播放最高：《\(sorted[0].title)》（\(Format.compactNumber(sorted[0].playCount))）。")
        if sorted.count > 1 {
            lines.append("播放最低：《\(sorted[sorted.count - 1].title)》（\(Format.compactNumber(sorted[sorted.count - 1].playCount))）。")
        }
        let recent = Array(works.prefix(5))
        let older = Array(works.dropFirst(5).prefix(5))
        if !older.isEmpty {
            let recentAvg = recent.reduce(0) { $0 + $1.playCount } / recent.count
            let olderAvg = older.reduce(0) { $0 + $1.playCount } / older.count
            lines.append("最近 \(recent.count) 条平均播放 \(Format.compactNumber(recentAvg))，此前 \(older.count) 条平均 \(Format.compactNumber(olderAvg))，"
                + (recentAvg >= olderAvg ? "趋势向上。" : "趋势向下，建议复盘选题与开头 3 秒。"))
        }
        lines.append("注：以上为官方接口返回的离线统计（限 30 天内作品），非实时数据。")
        if let douyin { lines.append(sourceLine(douyin)) }
        return ToolOutcome(text: lines.joined(separator: "\n"), status: .succeeded)
    }

    @MainActor
    static func summarize(store: AppStore, prompt: String,
                          title: String? = nil) -> ToolOutcome {
        // An explicit title argument must really match; no match is
        // noData, never a silent summary of some other video.
        if let title = title?.trimmingCharacters(in: .whitespacesAndNewlines),
           !title.isEmpty {
            guard let match = store.videos.first(where: {
                $0.title.localizedCaseInsensitiveContains(title)
            }) else {
                return ToolOutcome(
                    text: "暂无数据：本地库与已同步授权作品中没有标题包含「\(title)」的视频，我不会拿别的视频冒充总结。",
                    status: .noData)
            }
            return summarizeVideo(match)
        }
        // Pick the video whose title appears in the prompt, else the most
        // recent real (non-demo) video, else a demo sample — which is then
        // explicitly labelled 示例 and classified degraded.
        let target = store.videos.first(where: { !$0.title.isEmpty && prompt.contains($0.title) })
            ?? store.videos.first(where: { !$0.isDemo })
            ?? store.videos.first(where: { $0.isDemo })
        guard let v = target else {
            return ToolOutcome(
                text: "暂无数据：还没有可总结的视频。先导入本地视频或同步抖音作品，再让我蒸馏；我会基于标题、文案、标签与元数据做结构化总结，不会编造画面内容。",
                status: .noData)
        }
        return summarizeVideo(v)
    }

    @MainActor
    static func summarizeVideo(_ v: VideoItem) -> ToolOutcome {
        var lines = [v.isDemo
            ? "【示例】《\(v.title)》结构化总结（这是内置示例测试流，不是你的真实视频；基于元数据，非画面识别）："
            : "《\(v.title)》结构化总结（基于元数据，非画面识别）："]
        if !v.caption.isEmpty { lines.append("· 文案：\(v.caption)") }
        if !v.tags.isEmpty { lines.append("· 主题标签：\(v.tags.joined(separator: "、"))") }
        if v.durationSeconds > 0 { lines.append("· 时长：\(Format.duration(v.durationSeconds))") }
        if v.source == .douyin {
            lines.append("· 数据：播放 \(Format.compactNumber(v.playCount))，赞 \(Format.compactNumber(v.likeCount))，评论 \(Format.compactNumber(v.commentCount))")
        }
        lines.append("· 来源：\(v.source.label)。如需字幕级蒸馏，可在工具箱提取音频后把字幕文本发给我，我再提炼观点与时间节点。")
        if v.isDemo {
            return ToolOutcome(text: lines.joined(separator: "\n"),
                               status: .degraded, usedDemoData: true)
        }
        return ToolOutcome(text: lines.joined(separator: "\n"), status: .succeeded)
    }

    static func extractTopic(_ prompt: String) -> String {
        var text = prompt
        for prefix in ["帮我", "请", "生成", "写一条", "写一个", "一条", "一个", "发布这个视频，标题是", "标题是", "关于"] {
            text = text.replacingOccurrences(of: prefix, with: "")
        }
        let trimmed = text.trimmingCharacters(in: CharacterSet(charactersIn: " 。，,、：:\"“”"))
        return trimmed.isEmpty ? "今天的日常" : String(trimmed.prefix(30))
    }
}


extension AgentToolRegistry {
    /// Tool metadata for model Tool Calling: description + parameter schema.
    static func metadata(for id: String) -> (description: String, schemaJSON: String) {
        switch id {
        case "profile":
            return ("读取当前已授权抖音账号的真实资料（昵称、简介、地区、关注/粉丝数、最近同步时间）。未登录时返回未登录说明，绝不编造。",
                    "{\"type\":\"object\",\"properties\":{}}")
        case "works":
            return ("列出已同步的抖音授权作品及播放/点赞/评论/分享数据（官方离线统计）。",
                    "{\"type\":\"object\",\"properties\":{\"limit\":{\"type\":\"integer\",\"description\":\"返回条数，默认10\"}}}")
        case "analyze":
            return ("分析已同步作品的真实数据：总量、平均、互动率、最高/最低、近期趋势。无数据时如实说明。",
                    "{\"type\":\"object\",\"properties\":{}}")
        case "favorites":
            return ("整理轻抖本地收藏与喜欢，按主题分组。注意这是本地数据，不是抖音侧收藏列表（官方未开放）。",
                    "{\"type\":\"object\",\"properties\":{}}")
        case "local":
            return ("列出用户导入的本地视频素材。",
                    "{\"type\":\"object\",\"properties\":{}}")
        case "summary":
            return ("基于标题/文案/标签/元数据结构化总结一个视频，不编造画面内容。",
                    "{\"type\":\"object\",\"properties\":{\"title\":{\"type\":\"string\",\"description\":\"视频标题关键词，可选\"}}}") 
        case "caption":
            return ("为给定主题生成一条视频文案草稿。",
                    "{\"type\":\"object\",\"properties\":{\"topic\":{\"type\":\"string\",\"description\":\"文案主题\"}},\"required\":[\"topic\"]}")
        case "commentDraft":
            return ("创建评论草稿（写操作，需用户确认；评论发布官方未开放，只保留草稿）。",
                    "{\"type\":\"object\",\"properties\":{\"text\":{\"type\":\"string\",\"description\":\"评论内容\"}},\"required\":[\"text\"]}")
        case "messageDraft":
            return ("创建私信草稿（写操作，需用户确认；私信官方未开放，只保留草稿）。",
                    "{\"type\":\"object\",\"properties\":{\"text\":{\"type\":\"string\",\"description\":\"私信内容\"}},\"required\":[\"text\"]}")
        case "publishDraft":
            return ("创建发布草稿（写操作，需用户确认；官方发布需 video.create.bind 审核）。",
                    "{\"type\":\"object\",\"properties\":{\"title\":{\"type\":\"string\",\"description\":\"作品标题\"}},\"required\":[\"title\"]}")
        case "syncDouyin":
            return ("立即通过官方 OAuth 接口同步当前抖音账号的资料、作品与关注/粉丝总数，并把作品更新到本地库。同步失败保留旧作品；未登录返回暂无数据。",
                    "{\"type\":\"object\",\"properties\":{}}")
        case "accountStatus":
            return ("读取抖音授权状态：登录状态、脱敏授权 ID（非抖音号）、授权范围、到期时间、最后同步与本机账号列表。未配置凭证/未登录如实说明。",
                    "{\"type\":\"object\",\"properties\":{}}")
        case "following":
            return ("读取已同步的关注/粉丝数量（无总数时为未知，不编造名单）。",
                    "{\"type\":\"object\",\"properties\":{}}")
        default:
            return ("轻抖本地工具", "{\"type\":\"object\",\"properties\":{}}")
        }
    }

    @MainActor
    static func tool(id: String) -> AgentTool? { all.first(where: { $0.id == id }) }

    /// Registry with model-facing metadata filled in.
    @MainActor
    static var describedTools: [AgentTool] {
        all.map { tool in
            var copy = tool
            let meta = metadata(for: tool.id)
            copy.toolDescription = meta.description
            copy.parametersJSON = meta.schemaJSON
            return copy
        }
    }
}
