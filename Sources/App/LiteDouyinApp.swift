import SwiftUI

@main
struct LiteDouyinApp: App {
    @StateObject private var store: AppStore
    @StateObject private var douyin: DouyinManager
    @StateObject private var agent: AgentEngine

    init() {
        let store = AppStore()
        let douyin = DouyinManager()
        _store = StateObject(wrappedValue: store)
        _douyin = StateObject(wrappedValue: douyin)
        _agent = StateObject(wrappedValue: AgentEngine(store: store, douyin: douyin))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(douyin)
                .environmentObject(agent)
                .preferredColorScheme(LDAppearance.effectiveColorScheme(storedRaw: store.appearanceRaw))
                .tint(Theme.accent)
        }
    }
}
