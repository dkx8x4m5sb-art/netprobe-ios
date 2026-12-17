# 指标口径

这份文档说明每个数字是怎么算出来的，以及哪些数字不能拿来比较。

## 吞吐

- **采样**：每 100 ms 读一次累计字节数，差值除以实际时间间隔得到瞬时速率。使用 `DispatchTime.uptimeNanoseconds`（单调时钟），不使用 `Date()`——测速期间系统校时会造成负值或尖峰。
- **平均**：`总字节 × 8 / 实测秒数`
- **稳态**：剔除预热段后的采样均值。预热默认 2 s，用于跳过 TCP 慢启动。
- **P95 / 峰值**：稳态窗口内瞬时采样的分位数与最大值。

## 外网测速的计数方式

外网模式走 HTTP，与回环/LAN 的 socket 计数不是一套实现，数字不可直接对比。

**下行**：`URLSession` 通过 `urlSession(_:dataTask:didReceive:)` 逐段回调，每段立即累加并把数据丢弃，不驻留内存。数的是应用层收到的字节。

**上行**：`urlSession(_:task:didSendBodyData:...)` 的 `bytesSent` 增量累加。这个值是 URLSession 已交给系统发送的量，**可能含少量仍在发送缓冲中的数据**，因此会比实际到达节点的字节略高。结果页会标注这一点。

**必须关掉压缩**：请求头固定带 `Accept-Encoding: identity`。否则 URLSession 会自动解开 `gzip`，计数器数到的是解压后的大小，可能比链路实际传输的大好几倍，结果严重虚高。

**分块续传**：单次请求带 `Range: bytes=0-16777215`（16 MB），读满即断开，再发下一个。这样任何大文件都能当测速源，也不必等待整个文件传完。返回 416（Range 越界）时停止该条流，不续发。

## 建连耗时

取自 `URLSessionTaskMetrics.transactionMetrics.last` 的 `connectStartDate` 到 `connectEndDate` 的间隔，单位毫秒，取所有连接的中位数。

它包含 TCP 三次握手与 TLS 协商，**不含 DNS 解析**（DNS 在 `domainLookupStartDate`–`domainLookupEndDate` 里单独计）。连接被复用时这两个日期为 `nil`，该次不记录。数值偏大通常说明路由绕行或链路拥塞，与带宽高低是两个独立维度。

## 「探测失败率」不是丢包率

测速结束后，串行发 20 个 `Range: bytes=0-0` 的请求，统计超时（6 s）或被拒的比例。

**这个数字低于物理丢包率**，原因是 HTTP 跑在 TCP 上：链路丢包会被 TCP 重传补掉，应用层看到的是「慢」，而不是「丢」。

所以它有明确的使用边界：

- 可以：横向比较不同节点的稳定性、发现明显异常的节点
- 不可以：写进报告当作线路丢包率、与 UDP 打流的丢包数字比较

要测真实丢包，只能用 UDP 向自己可控的对端打流——这也是局域网 UDP 模式存在的意义。

## 为什么必须接收端计数

TCP 的 `send()` 把数据拷进内核发送缓冲就返回，此时数据尚未上链路。按发送字节算吞吐会稳定多算一个缓冲区的量（通常数百 KB）。测试时长越短，虚高越明显。

因此：

| 场景 | 计数方 | 是否权威 |
|---|---|---|
| 回环 | 同进程接收侧 | 是 |
| LAN 下行 | 本机接收侧 | 是 |
| LAN 上行 | 对端接收侧，经控制通道回传 | 是 |
| LAN 双向 | 两侧各自接收 | 是 |

界面只在「上行 + LAN」时显示「发送侧参考值」，因为实时曲线来自本机发送计数；最终结果仍用对端回传的数字。

## UDP 丢包

每个数据报带 8 字节头：4 字节序号 + 4 字节发送时刻（微秒，32 位截断）。

- `expected = maxSeq + 1`，`lost = expected - received`，负数截断为 0
- 乱序会导致瞬时的 received 超过 expected，因此丢包率在测试结束时才有意义
- 32 位微秒在 71 分钟处环绕，单次测试不会触发

## 抖动

按 RFC 3550 的指数滑动平均：

```
transit(i) = recvTime - sendTime
D(i)       = transit(i) - transit(i-1)
jitter    += (|D(i)| - jitter) / 16
```

只依赖相邻两个包的时延差，因此**两端时钟不同步也不影响结果**。绝对单向时延需要时钟同步，本工具不报告。

## RTT

- 回环：专门的 TCP 回声连接，收发 8 字节
- LAN 客户端：控制通道 ping/pong，含 JSON 序列化开销，通常 < 0.1 ms，相对 Wi-Fi 的毫秒级可忽略
- LAN 服务端：只被动应答，不发起测量，因此不报 RTT

## CPU

`task_info(TASK_THREAD_TIMES_INFO)` 读取进程内全部线程的用户态 + 内核态时间，除以墙钟时长。**单核跑满 = 100%**，多核可超过 100%。

回环测试必须看这个数：你测的本来就是 CPU，不报 CPU 的吞吐数字没有意义。

## 环境字段

结果里记录了机型（`uname` 的 machine 标识，如 `iPhone16,1`）、iOS 版本、热状态、是否低电量模式。

这些不是装饰。同一台设备在「过热降频」状态下，成绩可以比正常状态低 30% 以上；低电量模式会限制网络与 CPU 调度。缺了这些字段的测试结果无法跨时间比较。

## Android 版的实现差异

口径与 iOS 版完全一致，换的是取数接口（代码见 `flutter/lib/core/`）：

| 项 | iOS | Android（Dart） |
|---|---|---|
| 单调时钟 | `DispatchTime.uptimeNanoseconds` | `Stopwatch`（`core/clock.dart`） |
| 下行字节 | `URLSession` data 回调 | `HttpClient` 响应流按 chunk 累加，`autoUncompress = false` 且带 `Accept-Encoding: identity` |
| 上行字节 | `didSendBodyData` | 请求体写入并 `flush` 后按写入字节累加，同样可能含发送缓冲 |
| 建连耗时 | `URLSessionTaskMetrics` | 单独 `Socket.connect` / `SecureSocket.connect` 计时，取中位数（不含 DNS） |
| CPU | `TASK_THREAD_TIMES_INFO` | 读 `/proc/self/stat` 的 utime + stime（CLK_TCK = 100），单核 100% |
| 机型 / 系统 | `uname` + `UIDevice` | MethodChannel `netprobe/device` 读 `Build.MANUFACTURER`/`MODEL`/`VERSION`（`core/device_info.dart`） |
| 热状态 | `ProcessInfo.thermalState` | `PowerManager.currentThermalStatus`（API 29+，档位一一映射；更低版本记「未知」），测试收尾时读取 |
| 低电量 | `isLowPowerModeEnabled` | `PowerManager.isPowerSaveMode` |
| TCP_NODELAY / 收发缓冲 | 可手动设置 | Dart 不暴露 socket 选项，由系统决定 |

因此 Android 版的回环 / LAN 数字不要直接与 iOS 版对比绝对值，只对比同一台机器上的相对变化。
