import SwiftUI
import Darwin

@main
struct NetProbeApp: App {
    var body: some Scene {
        WindowGroup {
            VStack(spacing: 10) {
                Text("NetProbe").font(.largeTitle.bold())
                Text("pipeline smoke build").foregroundStyle(.secondary)
                Text("setsockopt probe -> \(NetProbeApp.socketProbe())")
                    .font(.footnote.monospaced())
            }
            .padding()
        }
    }

    static func socketProbe() -> String {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return "fail(errno \(errno))" }
        var one: Int32 = 1
        let rc = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        close(fd)
        return "ok(fd \(fd), nosigpipe \(rc == 0))"
    }
}
