import SwiftUI

struct AboutView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("NetProbe")
                        .font(.largeTitle.bold())
                    Text("外网 / 局域网 / 回环  三种口径的吞吐与时延测量")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                card("先分清三种「速度」") {
                    Text("外网测速：对互联网上的节点打流，反映宽带到该节点的能力。这是唯一能代表「网速」的数字。")
                    Text("局域网测速：本机与另一台设备的链路能力，受 Wi-Fi 与 CPU 双重限制，与宽带无关。")
                    Text("回环测速：流量不出本机，测的是用户态拷贝与协议栈上限，通常数 GB/s。它只有一个用途——给出基线，帮你排除「是不是代码太慢」。")
                    Text("三者不可横向比较。把它们混在一起看，是解读测速结果最常见的错误。")
                }

                card("外网测速怎么读") {
                    bullet("节点决定上限", "同一个宽带连不同节点，结果可以差一倍以上。跨省、跨境、跨运营商的路径完全不同。")
                    bullet("先看延迟", "建连耗时反映路由质量。延迟 20 ms 以内是同城或同网，100 ms 以上通常已经绕行。")
                    bullet("再看稳态", "峰值只说明瞬时能力，稳态均值才是你能持续用到的带宽。")
                    bullet("「探测失败」不是丢包率", "HTTP 跑在 TCP 上，真丢包被重传补掉了。这个数字只能横向比较节点稳定性。")
                }

                card("自动选点做了什么") {
                    Text("开始时对所有节点并发发一个 1 字节请求，按首字节时间排序取最快。不做带内打流，所以选点本身不消耗流量。")
                    Text("选上行或双向时，只在支持上传的节点里挑——内置节点中只有 Cloudflare 提供上传端点，其余是镜像站，只测下行。")
                }

                card("局域网与回环（附属能力）") {
                    bullet("局域网 + TCP", "受 Wi-Fi 链路与 CPU 双重限制。单流常常先撞 CPU 上限，多流才能压出链路带宽。")
                    bullet("局域网 + UDP", "测丢包与抖动。不限速打流时丢包反映的是缓冲区溢出，不代表链路质量。")
                    bullet("回环 + TCP", "协议栈吞吐上限，数字最大，也最容易被误读。")
                    bullet("回环 + UDP", "结果主要受 SO_RCVBUF 影响，跑不满往往说明接收缓冲太小。")
                }

                card("为什么强调「接收端统计」") {
                    Text("TCP 的 send() 只要把数据拷进内核发送缓冲就返回，此时数据还没上链路。按下发字节算吞吐，会稳定虚高一个缓冲区的量。")
                    Text("所以上行测试必须由对端统计收到的字节再回传；下行测试本机就是接收端，天然准确。外网测速的上行由 URLSession 上报已发送字节，仍可能含少量发送缓冲，界面上会标注。")
                }

                card("使用前提") {
                    bullet("前台运行", "iOS 不允许后台持续打流。测试期间请保持屏幕常亮，工具已自动禁止息屏。")
                    bullet("蜂窝流量", "一次 10 秒的千兆测试可能跑掉 1 GB 以上流量，注意套餐。")
                    bullet("本地网络权限", "局域网模式首次使用会弹窗，拒绝后所有 LAN 功能都会失败。")
                }

                card("结果可信度") {
                    Text("跨设备的数字没有可比性。请连同设备型号、热状态、是否低电量一并记录——过热降频可以让同一台机器的成绩相差 30% 以上。")
                    Text("测速期间请勿同时下载、更新系统或播放视频，否则测到的是被抢占后的剩余带宽。")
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
