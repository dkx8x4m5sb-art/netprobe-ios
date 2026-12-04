import SwiftUI

@main
struct NetProbeApp: App {
    @State private var history = HistoryStore()
    @State private var catalog = NodeCatalog()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(history)
                .environment(catalog)
        }
    }
}

struct RootView: View {
    @Environment(NodeCatalog.self) private var catalog

    var body: some View {
        TabView {
            NavigationStack { ConfigView() }
                .tabItem { Label("测速", systemImage: "speedometer") }

            NavigationStack { HistoryView() }
                .tabItem { Label("历史", systemImage: "clock.arrow.circlepath") }

            NavigationStack { SettingsView() }
                .tabItem { Label("设置", systemImage: "gearshape") }

            NavigationStack { AboutView() }
                .tabItem { Label("说明", systemImage: "info.circle") }
        }
        .task {
            // 首次启动或缓存超过 7 天时静默拉一次；失败不打扰，设置页里可以手动重试。
            let stale = catalog.carrierUpdatedAt.map { Date().timeIntervalSince($0) > 7 * 86_400 } ?? true
            if catalog.carrierNodes.isEmpty || stale {
                await catalog.refreshCarriers()
            }
        }
    }
}
