import SwiftUI
import UIKit

/// Message center: local notifications (Agent tasks, sync events, system
/// notices) and DM drafts are separate sections. Douyin DM read/write is
/// not officially open — drafts stay local, are never sent by 轻抖, and must
/// be pasted into the Douyin app by hand. Stated plainly, never faked.
struct MessagesView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    @Environment(\.openURL) var openURL
    @State private var dmText = ""
    @State private var dmTarget = ""
    @State private var statusMessage = ""
    @State private var toastMessage = ""
    @State private var toastToken = UUID()
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case target
        case body
    }

    /// Notifications merged for display: identical title+body collapse into
    /// one row with a repeat count, so legacy duplicates don't flood the list.
    private struct GroupedNotification: Identifiable {
        var item: NotificationItem
        var count: Int
        var hasUnread: Bool
        var id: String { item.id }
    }

    private var groupedNotifications: [GroupedNotification] {
        var order: [String] = []
        var groups: [String: GroupedNotification] = [:]
        for item in store.notifications {
            let key = item.title + "\u{1}" + item.body
            if var existing = groups[key] {
                existing.count += 1
                existing.hasUnread = existing.hasUnread || !item.isRead
                groups[key] = existing
            } else {
                order.append(key)
                groups[key] = GroupedNotification(item: item, count: 1,
                                                  hasUnread: !item.isRead)
            }
        }
        return order.compactMap { groups[$0] }
    }

    private var messageDrafts: [Draft] {
        store.drafts.filter { $0.kind == .message }
    }

    private var canSaveDraft: Bool {
        !dmText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            List {
                notificationsSection
                draftsSection
                newDraftSection
                explanationSection
            }
            .ldListPage()
            .navigationTitle("消息")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("收起键盘") { focusedField = nil }
                }
            }
            // Save bar stays reachable above the keyboard while typing.
            .safeAreaInset(edge: .bottom) { saveBar }
            .overlay(alignment: .bottom) { toastView }
            .animation(.easeInOut(duration: 0.25), value: toastMessage)
            .onAppear { store.markAllNotificationsRead() }
        }
        .ldPage()
    }

    // MARK: - 通知

    private var notificationsSection: some View {
        Section("通知（本地真实产生）") {
            if groupedNotifications.isEmpty {
                Text("暂无通知。Agent 任务完成、数据同步等事件会出现在这里。")
                    .font(.caption).foregroundStyle(LDTheme.textSecondary)
            }
            ForEach(groupedNotifications) { group in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: group.hasUnread ? "bell.badge.fill" : "bell")
                        .foregroundStyle(group.hasUnread ? LDTheme.accentCyan : LDTheme.textSecondary)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(group.item.title).font(.subheadline.bold())
                                .foregroundStyle(LDTheme.textPrimary)
                            if group.count > 1 {
                                Text("×\(group.count)")
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 6).padding(.vertical, 1)
                                    .background(LDTheme.accentCyan.opacity(0.15), in: Capsule())
                                    .foregroundStyle(LDTheme.accentCyan)
                            }
                        }
                        Text(group.item.body).font(.caption).foregroundStyle(LDTheme.textSecondary)
                        Text(Format.date(group.item.createdAt)).font(.caption2)
                            .foregroundStyle(LDTheme.textTertiary)
                    }
                }
            }
            if store.unreadCount > 0 {
                Button("全部标为已读") { store.markAllNotificationsRead() }
            }
        }
    }

    // MARK: - 私信草稿列表

    private var draftsSection: some View {
        Section("私信草稿（\(messageDrafts.count)）") {
            if messageDrafts.isEmpty {
                Text("还没有私信草稿。在下方「新建草稿」写好保存后，会列在这里，可查看、编辑、复制，再到抖音手动粘贴发送。")
                    .font(.caption).foregroundStyle(LDTheme.textSecondary)
            }
            ForEach(messageDrafts) { draft in
                NavigationLink {
                    DraftDetailView(draftID: draft.id)
                } label: {
                    draftRow(draft)
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button(role: .destructive) {
                        deleteDraft(draft)
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                }
                .swipeActions(edge: .leading, allowsFullSwipe: false) {
                    Button {
                        copyDraft(draft)
                    } label: {
                        Label("复制文案", systemImage: "doc.on.doc")
                    }
                    .tint(LDTheme.accentCyan)
                }
                .contextMenu {
                    Button {
                        copyDraft(draft)
                    } label: {
                        Label("复制文案", systemImage: "doc.on.doc")
                    }
                    Button {
                        openDouyin(copying: draft.body)
                    } label: {
                        Label("复制并打开抖音", systemImage: "arrow.up.forward.app")
                    }
                    Button(role: .destructive) {
                        deleteDraft(draft)
                    } label: {
                        Label("删除草稿", systemImage: "trash")
                    }
                }
            }
        }
    }

    private func draftRow(_ draft: Draft) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(draft.kind.label).font(.caption2.bold())
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(LDTheme.accentCyan.opacity(0.15), in: Capsule())
                    .foregroundStyle(LDTheme.accentCyan)
                Text(draft.title).font(.subheadline.bold()).lineLimit(1)
                    .foregroundStyle(LDTheme.textPrimary)
            }
            Text(draft.body).font(.caption).foregroundStyle(LDTheme.textSecondary)
                .lineLimit(2)
            Text(Format.date(draft.createdAt)).font(.caption2)
                .foregroundStyle(LDTheme.textTertiary)
        }
        .padding(.vertical, 2)
    }

    // MARK: - 新建草稿

    private var newDraftSection: some View {
        Section("新建草稿") {
            TextField("发给谁（昵称）", text: $dmTarget)
                .focused($focusedField, equals: .target)
                .submitLabel(.next)
                .onSubmit { focusedField = .body }
            TextField("私信内容", text: $dmText, axis: .vertical)
                .lineLimit(2...5)
                .focused($focusedField, equals: .body)
            if !statusMessage.isEmpty {
                Label(statusMessage, systemImage: "checkmark.circle.fill")
                    .font(.caption).foregroundStyle(LDTheme.success)
            }
            Text("写好后点底部「保存私信草稿」。草稿只保存在本机，未发送；发送需复制文案后到抖音 App 手动粘贴。")
                .font(.caption).foregroundStyle(LDTheme.textSecondary)
        }
    }

    private var explanationSection: some View {
        Section("说明") {
            Text("抖音私信读写官方未开放，轻抖无法读取或发送你的抖音私信，也不会假装。草稿保存后点进草稿可复制文案并跳转抖音，再手动粘贴发送。")
                .font(.caption).foregroundStyle(LDTheme.textSecondary)
            Text("评论/点赞/粉丝等抖音侧互动通知没有官方接口，无法同步。轻抖内的通知只来自本地事件（Agent、同步、草稿）。")
                .font(.caption).foregroundStyle(LDTheme.textSecondary)
        }
    }

    // MARK: - 底部保存栏与反馈

    private var saveBar: some View {
        Button {
            saveNewDraft()
        } label: {
            Label("保存私信草稿", systemImage: "square.and.pencil")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
        }
        .buttonStyle(.ldPrimary)
        .disabled(!canSaveDraft)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(LDTheme.background)
        .overlay(alignment: .top) {
            Rectangle().fill(LDTheme.separator).frame(height: 0.5)
        }
    }

    @ViewBuilder
    private var toastView: some View {
        if !toastMessage.isEmpty {
            Label(toastMessage, systemImage: "checkmark.circle.fill")
                .font(.subheadline.bold())
                .foregroundStyle(LDTheme.toastText)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(LDTheme.toastBackground, in: Capsule())
                .padding(.bottom, 76)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private func showToast(_ message: String) {
        toastMessage = message
        let token = UUID()
        toastToken = token
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            if toastToken == token { toastMessage = "" }
        }
    }

    // MARK: - 草稿操作（直接改 store.drafts 后 save，不依赖新 API）

    private func saveNewDraft() {
        let body = dmText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return }
        let target = dmTarget.trimmingCharacters(in: .whitespacesAndNewlines)
        store.addDraft(Draft(kind: .message,
                             title: target.isEmpty ? "私信草稿" : "给 \(target) 的私信",
                             body: body,
                             note: "私信官方未开放，需在抖音 App 手动发送。"))
        dmText = ""
        dmTarget = ""
        focusedField = nil
        statusMessage = "已保存私信草稿（未发送，需到抖音手动粘贴发送）"
        showToast("已保存私信草稿")
    }

    private func deleteDraft(_ draft: Draft) {
        store.drafts.removeAll { $0.id == draft.id }
        store.save()
        statusMessage = ""
        showToast("已删除草稿")
    }

    private func copyDraft(_ draft: Draft) {
        UIPasteboard.general.string = draft.body
        showToast("已复制文案")
    }

    /// Copy the text, then try the Douyin app scheme; fall back to the
    /// Douyin website and say so. The draft is never sent by 轻抖.
    private func openDouyin(copying text: String) {
        UIPasteboard.general.string = text
        guard let appURL = URL(string: "snssdk1128://") else { return }
        openURL(appURL) { accepted in
            if accepted {
                showToast("已复制文案，请在抖音粘贴发送")
            } else if let webURL = URL(string: "https://www.douyin.com") {
                openURL(webURL)
                showToast("未能打开抖音 App，已打开网页版，请手动粘贴发送")
            }
        }
    }
}

// MARK: - 草稿详情 / 编辑

/// View and edit one draft by id, so edits always apply to the stored copy.
/// Copy and "open Douyin" live here; the draft itself is never sent.
struct DraftDetailView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    @Environment(\.openURL) var openURL
    var draftID: String
    @State private var title = ""
    @State private var bodyText = ""
    @State private var loaded = false
    @State private var feedback = ""
    @State private var showDeleteConfirm = false
    @State private var fallbackMessage = ""
    @FocusState private var editorFocused: Bool

    private var draft: Draft? {
        store.drafts.first(where: { $0.id == draftID })
    }

    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        Form {
            if let draft {
                Section("草稿") {
                    HStack(spacing: 6) {
                        Text(draft.kind.label).font(.caption2.bold())
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(LDTheme.accentCyan.opacity(0.15), in: Capsule())
                            .foregroundStyle(LDTheme.accentCyan)
                        Text(Format.date(draft.createdAt)).font(.caption2)
                            .foregroundStyle(LDTheme.textSecondary)
                    }
                    TextField("标题", text: $title)
                        .focused($editorFocused)
                    TextField("正文", text: $bodyText, axis: .vertical)
                        .lineLimit(4...10)
                        .focused($editorFocused)
                    if !draft.note.isEmpty {
                        Text(draft.note).font(.caption).foregroundStyle(LDTheme.warning)
                    }
                    if !draft.tags.isEmpty {
                        Text(draft.tags.map { "#\($0)" }.joined(separator: " "))
                            .font(.caption).foregroundStyle(LDTheme.textSecondary)
                    }
                    if !draft.location.isEmpty {
                        Label(draft.location, systemImage: "mappin.and.ellipse")
                            .font(.caption).foregroundStyle(LDTheme.textSecondary)
                    }
                }
                Section {
                    Button {
                        saveEdits()
                    } label: {
                        Label("保存修改", systemImage: "checkmark.circle")
                    }
                    .disabled(!canSave)
                    Button {
                        UIPasteboard.general.string = bodyText
                        feedback = "已复制文案。草稿未发送，请到抖音手动粘贴发送。"
                    } label: {
                        Label("复制文案", systemImage: "doc.on.doc")
                    }
                    .disabled(bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button {
                        openDouyin()
                    } label: {
                        Label("复制并打开抖音（手动粘贴发送）",
                              systemImage: "arrow.up.forward.app")
                    }
                    .disabled(bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if !feedback.isEmpty {
                        Label(feedback, systemImage: "checkmark.circle.fill")
                            .font(.caption).foregroundStyle(LDTheme.success)
                    }
                } footer: {
                    Text("抖音私信官方未开放，轻抖不会发送这条草稿。复制后到抖音 App 找到对方，粘贴发送。")
                }
                Section {
                    Button(role: .destructive) {
                        showDeleteConfirm = true
                    } label: {
                        Label("删除草稿", systemImage: "trash")
                    }
                }
            } else {
                Section {
                    Text("这条草稿已不存在（可能已被删除）。")
                        .font(.caption).foregroundStyle(LDTheme.textSecondary)
                }
            }
        }
        .ldListPage()
        .navigationTitle("草稿详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("收起键盘") { editorFocused = false }
            }
        }
        .confirmationDialog("删除这条草稿？", isPresented: $showDeleteConfirm,
                            titleVisibility: .visible) {
            Button("删除草稿", role: .destructive) { deleteDraft() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("删除后无法恢复。")
        }
        .alert("未能打开抖音 App", isPresented: Binding(
            get: { !fallbackMessage.isEmpty },
            set: { if !$0 { fallbackMessage = "" } })) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text(fallbackMessage)
        }
        .onAppear {
            guard !loaded, let draft else { return }
            title = draft.title
            bodyText = draft.body
            loaded = true
        }
    }

    private func saveEdits() {
        guard canSave,
              let index = store.drafts.firstIndex(where: { $0.id == draftID })
        else { return }
        store.drafts[index].title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        store.drafts[index].body = bodyText.trimmingCharacters(in: .whitespacesAndNewlines)
        store.save()
        editorFocused = false
        feedback = "已保存修改（草稿未发送）。"
    }

    private func deleteDraft() {
        store.drafts.removeAll { $0.id == draftID }
        store.save()
        dismiss()
    }

    private func openDouyin() {
        UIPasteboard.general.string = bodyText
        guard let appURL = URL(string: "snssdk1128://") else { return }
        openURL(appURL) { accepted in
            if accepted {
                feedback = "已复制文案，请在抖音粘贴发送。草稿未发送。"
            } else if let webURL = URL(string: "https://www.douyin.com") {
                openURL(webURL)
                fallbackMessage = "已打开抖音网页版。文案已复制，草稿未发送，请手动粘贴发送。"
            }
        }
    }
}
