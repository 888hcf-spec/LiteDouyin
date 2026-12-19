import SwiftUI

/// Message center: real local notifications (Agent tasks, sync events,
/// system notices) + DM drafts. Douyin DM read/write is not officially
/// open — stated plainly, never faked.
struct MessagesView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    @State private var dmText = ""
    @State private var dmTarget = ""

    var body: some View {
        NavigationStack {
            List {
                Section("通知（本地真实产生）") {
                    if store.notifications.isEmpty {
                        Text("暂无通知。Agent 任务完成、数据同步等事件会出现在这里。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(store.notifications) { item in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: item.isRead ? "bell" : "bell.badge.fill")
                                .foregroundStyle(item.isRead ? Color.secondary : Theme.accent)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title).font(.subheadline.bold())
                                Text(item.body).font(.caption).foregroundStyle(.secondary)
                                Text(Format.date(item.createdAt)).font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    if store.unreadCount > 0 {
                        Button("全部标为已读") { store.markAllNotificationsRead() }
                    }
                }
                Section("私信") {
                    Text("抖音私信读写官方未开放，轻抖无法读取或发送你的抖音私信，也不会假装。这里可以先写好私信草稿，再到抖音 App 手动发送。")
                        .font(.caption).foregroundStyle(.secondary)
                    TextField("发给谁（昵称）", text: $dmTarget)
                    TextField("私信内容", text: $dmText, axis: .vertical).lineLimit(2...4)
                    Button("保存私信草稿") {
                        store.addDraft(Draft(kind: .message,
                                             title: dmTarget.isEmpty ? "私信草稿" : "给 \(dmTarget) 的私信",
                                             body: dmText,
                                             note: "私信官方未开放，需在抖音 App 手动发送。"))
                        dmText = ""
                    }
                    .disabled(dmText.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Section("互动通知说明") {
                    Text("评论/点赞/粉丝等抖音侧互动通知没有官方接口，无法同步。轻抖内的通知只来自本地事件（Agent、同步、草稿）。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("消息")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear { store.markAllNotificationsRead() }
        }
    }
}
