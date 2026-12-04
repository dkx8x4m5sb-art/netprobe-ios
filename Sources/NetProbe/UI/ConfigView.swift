import SwiftUI

struct ActiveRun: Identifiable {
    let id = UUID()
    let config: TestConfig
}

struct ConfigView: View {
    @Environment(HistoryStore.self) private var history
    @State private var config = TestConfig()
    @State private var active: ActiveRun?

    private var blockExponent: Binding<Double> {
        Binding(
            get: { log2(Double(config.blockSize)) },
            set: { config.blockSize = TestConfig.clampBlockSize($0) }
        )
    }

    private var streamsValue: Binding<Double> {
        Binding(
            get: { Double(config.streams) },
            set: { config.streams = Int($0.rounded()) }
        )
    }

    private var durationValue: Binding<Double> {
        Binding(
            get: { config.durationSeconds },
            set: { config.durationSeconds = $0.rounded() }
        )
    }

    var body: some View {
        Form {
            Section {
                Picker("模式", selection: $config.mode) {
                    ForEach(TestMode.allCases) { m in
                        Text(m.title).tag(m)
                    }
                }
                Text(config.mode.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("测试模式")
            }

            if config.mode != .loopback {
                Section {
                    TextField("对端地址", text: $config.host)
                        .keyboardType(.decimalPad)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    HStack {
                        Text("端口")
                        Spacer()
                        TextField("5201", value: Binding(
                            get: { Int(config.port) },
                            set: { config.port = UInt16(clamping: max(1, min(65535, $0))) }
                        ), format: .number)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 90)
                    }
                    if config.mode == .lanServer {
                        Text("本机监听该端口，请让对端在 60 秒内连入。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("对端")
                } footer: {
                    Text(config.mode == .lanServer
                         ? "若对端用 peer_server.py，请反过来在手机上点开始，再执行 --connect 参数指向本机。"
                         : "对端可运行仓库内 tools/peer_server.py，或另一台设备切到「LAN 服务端」模式。")
                }
            }

            Section("传输") {
                Picker("协议", selection: $config.transport) {
                    ForEach(Transport.allCases) { t in
                        Text(t.title).tag(t)
                    }
                }
                .pickerStyle(.segmented)

                Picker("方向", selection: $config.direction) {
                    ForEach(Direction.allCases) { d in
                        Text("\(d.arrow) \(d.title)").tag(d)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(config.transport == .udp)

                Text(directionNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("流量参数") {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("并发流")
                        Spacer()
                        Text("\(config.streams)").monospacedDigit().foregroundStyle(.secondary)
                    }
                    Slider(value: streamsValue, in: 1...8, step: 1)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("块大小")
                        Spacer()
                        Text(MetricFormat.bytes(config.blockSize)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    Slider(value: blockExponent, in: 10...22, step: 1)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("时长")
                        Spacer()
                        Text("\(Int(config.durationSeconds)) s").monospacedDigit().foregroundStyle(.secondary)
                    }
                    Slider(value: durationValue, in: 5...120, step: 5)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("预热")
                        Spacer()
                        Text("\(Int(config.warmupSeconds)) s").monospacedDigit().foregroundStyle(.secondary)
                    }
                    Slider(value: $config.warmupSeconds, in: 0...10, step: 1)
                }
            }

            if config.transport == .udp {
                Section {
                    Toggle("不限速打流", isOn: $config.udpUnlimited)

                    if !config.udpUnlimited {
                        Picker("目标速率", selection: $config.udpTargetBitsPerSecond) {
                            Text("10 Mbps").tag(10_000_000.0)
                            Text("50 Mbps").tag(50_000_000.0)
                            Text("100 Mbps").tag(100_000_000.0)
                            Text("200 Mbps").tag(200_000_000.0)
                            Text("500 Mbps").tag(500_000_000.0)
                            Text("1 Gbps").tag(1_000_000_000.0)
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("包长")
                            Spacer()
                            Text("\(config.udpPacketSize) B").monospacedDigit().foregroundStyle(.secondary)
                        }
                        Slider(value: Binding(
                            get: { Double(config.udpPacketSize) },
                            set: { config.udpPacketSize = Int($0) }
                        ), in: 200...1400, step: 20)
                    }
                } header: {
                    Text("UDP 参数")
                } footer: {
                    Text(config.udpUnlimited
                         ? "不限速会直接压满链路，丢包率反映缓冲区溢出，不代表链路质量。"
                         : "限速才能测出稳定的抖动与丢包。建议不超过链路上限的 80%。")
                }
            }

            Section("系统调用") {
                Toggle("TCP_NODELAY", isOn: $config.tcpNoDelay)

                Picker("发送缓冲", selection: $config.sendBufferBytes) {
                    Text("系统默认").tag(0)
                    Text("256 KB").tag(262_144)
                    Text("1 MB").tag(1_048_576)
                    Text("4 MB").tag(4_194_304)
                }

                Picker("接收缓冲", selection: $config.recvBufferBytes) {
                    Text("系统默认").tag(0)
                    Text("256 KB").tag(262_144)
                    Text("1 MB").tag(1_048_576)
                    Text("4 MB").tag(4_194_304)
                }
            }

            Section {
                Button {
                    active = ActiveRun(config: config)
                } label: {
                    HStack {
                        Spacer()
                        Label("开始测试", systemImage: "play.fill")
                            .font(.headline)
                        Spacer()
                    }
                }
                .listRowBackground(Color.accentColor)
                .foregroundStyle(.white)
            }
        }
        .navigationTitle("NetProbe")
        .fullScreenCover(item: $active) { item in
            RunView(config: item.config)
                .environment(history)
        }
    }

    private var directionNote: String {
        if config.transport == .udp {
            return "UDP 仅支持单向上行或下行：双向同时打流时，丢包无法归因到某一方向。"
        }
        switch config.direction {
        case .download:
            return "对端发、本机收。本机统计到的就是真正落地的字节。"
        case .upload:
            return "本机发、对端收。最终数字由对端回传，本机曲线仅为发送侧参考。"
        case .bidirectional:
            return "双向同时打流，总吞吐为两个方向之和。"
        }
    }
}
