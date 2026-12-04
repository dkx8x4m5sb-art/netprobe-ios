import SwiftUI

@main
struct NetProbeApp: App {
    @State private var history = HistoryStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(history)
        }
    }
}

struct RootView: View {
    var body: some View {
        TabView {
            NavigationStack { ConfigView() }
                .tabItem { Label("测试", systemImage: "speedometer") }

            NavigationStack { HistoryView() }
                .tabItem { Label("历史", systemImage: "clock.arrow.circlepath") }

            NavigationStack { AboutView() }
                .tabItem { Label("说明", systemImage: "info.circle") }
        }
    }
}
