import SwiftUI

struct AboutView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("NetProbe")
                        .font(.largeTitle.bold())
                    Text("本地回环与局域网吞吐 / 时延测量")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                card("先搞清楚测的是什么") {
                    Text("「回环」的流量不经过无线芯片，测到的是用户态拷贝与协议栈的上限。现代 iPhone 上通常是数 GB/s，它不能当作网络性能看，价值在于给出基线：当局域网只跑到 80 Mbps 时，你能立刻排除掉「是不是我的代码太慢」。")
                    Text("真正的链路能力要看「局域网」模式。两种模式的数字不可横向比较。")
                }

                card("四种组合") {
                    bullet("回环 + TCP", "协议栈吞吐上限，数字最大，也最容易被误读。")
                    bullet("回环 + UDP", "结果主要受 SO_RCVBUF 影响，跑不满往往说明接收缓冲太小。")
                    bullet("LAN + TCP", "受 Wi-Fi 链路与 CPU 双重限制。单流常常先撞 CPU 上限，多流才能压出链路带宽。")
                    bullet("LAN + UDP", "测丢包与抖动。不限速打流时丢包反映的是缓冲区溢出，不代表链路质量。")
                }

                card("为什么强调「接收端统计」") {
                    Text("TCP 的 send() 只要把数据拷进内核发送缓冲就返回，此时数据还没上链路。按下发字节算吞吐，会稳定虚高一个缓冲区的量。")
                    Text("所以上行测试必须由对端统计收到的字节再回传；下行测试本机就是接收端，天然准确。界面上标了「发送侧参考值」的地方，都不是最终口径。")
                }

                card("怎么读抖动") {
                    Text("抖动按 RFC 3550 的滑动平均算法计算，只用相邻两个包的时延差，因此两端时钟不齐也不影响结论。绝对单向时延需要时钟同步，本工具不报告它。")
                }

                card("使用前提") {
                    bullet("前台运行", "iOS 不允许后台持续打流。测试期间请保持屏幕常亮，工具已自动禁止息屏。")
                    bullet("本地网络权限", "首次访问局域网会弹窗，拒绝后所有 LAN 模式都会失败。")
                    bullet("对端", "PC/Mac 上运行 tools/peer_server.py；或让另一台设备切到「LAN 服务端」模式。")
                }

                card("结果可信度提示") {
                    Text("跨设备的数字没有可比性。请连同设备型号、热状态、是否低电量一并记录——过热降频可以让同一台机器的成绩相差 30% 以上。")
                }
            }
            .padding(20)
        }
        .navigationTitle("说明")
    }

    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)
            content()
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private func bullet(_ k: String, _ v: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("·").foregroundStyle(.tertiary)
            VStack(alignment: .leading, spacing: 2) {
                Text(k).font(.callout.weight(.medium)).foregroundStyle(.primary)
                Text(v).font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}
