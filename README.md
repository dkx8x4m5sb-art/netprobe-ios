# NetProbe

iOS 上的本地回环 / 局域网吞吐与时延测量工具。纯 Swift，无第三方依赖。

## 这个工具测什么

| 模式 | 链路 | 典型量级 | 价值 |
|---|---|---|---|
| 本机回环 + TCP | 127.0.0.1，不经过无线芯片 | 数 GB/s | 给出「代码与协议栈」的上限基线 |
| 本机回环 + UDP | 同上 | 受 `SO_RCVBUF` 限制 | 观察接收缓冲对丢包的影响 |
| 局域网 + TCP | Wi-Fi + AP | 数十 ~ 数百 Mbps | 真实链路吞吐 |
| 局域网 + UDP | Wi-Fi + AP | 看丢包与抖动 | 链路质量 |

**回环数字不等于网络性能。** 它的作用是反证：当局域网只跑出 80 Mbps，而回环能跑 2 GB/s，瓶颈就不在你的代码里。两种模式的数字不能横向比较。

## 安装

Release 里提供的是**未签名 IPA**（arm64），必须自行签名后安装：

- Sideloadly / AltStore / TrollStore 均可
- 免费 Apple ID 签名有效期 7 天，到期重签
- Bundle ID 为 `com.hexi.netprobe`，签名工具里可以改

首次进入局域网模式时，iOS 会弹「本地网络」授权，**必须允许**，否则所有 LAN 测试都会失败。

## 自己构建

```bash
brew install xcodegen
xcodegen generate
open NetProbe.xcodeproj
```

`NetProbe.xcodeproj` 和 `Info.plist` 都是 XcodeGen 的产物，不入库。改工程配置请改 `project.yml`。

命令行构建未签名 IPA：

```bash
xcodebuild -project NetProbe.xcodeproj -scheme NetProbe \
  -configuration Release -sdk iphoneos \
  -destination 'generic/platform=iOS' -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
```

CI（`.github/workflows/build.yml`）会自动完成上述流程并发布到 Release；构建失败时会把错误日志提交到 `ci/last-failure.log`。

## 局域网对端

### 方式一：PC / Mac 跑 Python 脚本

```bash
python3 tools/peer_server.py            # 默认监听 5201
python3 tools/peer_server.py --port 6000
```

启动后会打印本机 IP，把它和端口填进 App。脚本可连续接受多次测试，每次结束会打印收/发字节数、丢包率与抖动。

### 方式二：另一台 iPhone 作服务端

A 机选「局域网（本机作服务端）」，B 机选「局域网（本机作客户端）」并填 A 的 IP。

服务端模式下，本机最多等待 60 秒让对端连入。

## 参数怎么选

| 参数 | 建议 |
|---|---|
| 并发流 | Wi-Fi 下苹果设备单流常先撞 CPU 上限，**先用 4 流**，再试 1 流对比 |
| 块大小 | 测带宽用 64 KB ~ 256 KB；测小包能力用 1~4 KB |
| 时长 | 至少 10 s。5 s 以内受 TCP 慢启动影响严重 |
| 预热 | 默认 2 s，统计时剔除，避免把慢启动算进成绩 |
| UDP 速率 | 不超过链路上限的 80%。不限速模式测的是缓冲区而非链路 |
| 收发缓冲 | 回环 UDP 跑不满时，把接收缓冲调到 4 MB 再看 |

## 结果口径

- **接收端统计**：下行测试本机就是接收端，数字可信
- **发送端统计**：上行测试本机只在发送，`send()` 返回只代表写进内核缓冲，会虚高一个缓冲区；界面会标注「发送侧参考值」，最终数字来自对端回传
- **TCP 无抖动指标**：TCP 有重传，抖动没有物理意义，只报 RTT 的 P50/P95
- **UDP 抖动**按 RFC 3550 计算，只依赖相邻包时延差，不需要两端时钟同步

## 目录结构

```
project.yml                 XcodeGen 工程定义
Sources/NetProbe/
  Core/                     引擎：socket、收发循环、统计、三种 Transport
  UI/                       SwiftUI 界面
tools/peer_server.py        PC/Mac 对端
.github/workflows/build.yml 未签名 IPA 构建流水线
```

## 已知限制

- 后台不能持续打流，测试期间必须前台，工具已自动禁止息屏
- 服务端模式无法测量 RTT（本机只被动应答 ping）
- UDP 不支持双向：两端同时打流时丢包无法归因
- 跨设备、跨时间的数字没有可比性，请连同机型与热状态一起记录
