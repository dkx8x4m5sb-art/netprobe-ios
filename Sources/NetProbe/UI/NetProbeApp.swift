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
    }
}
