# NetProbe

iOS 与 Android 上的网络吞吐与时延测量工具。**外网测速为主**，局域网与回环作为对照手段。无统计上报。

- **iOS**：纯 Swift（SwiftUI），无第三方依赖，最低 iOS 17
- **Android**：Flutter 3.29（Dart 3.7）实现，见 [`flutter/`](flutter/README.md)，最低 Android 5.0（minSdk 21）。两端功能对齐、数据格式互通、局域网协议与 `tools/peer_server.py` 通用

## 三种口径，别混着看

| 模式 | 链路 | 典型量级 | 说明 |
|---|---|---|---|
| **外网测速** | 手机 → 互联网节点 | 取决于宽带与节点 | 唯一能代表「网速」的数字 |
| 局域网 | 手机 ↔ PC / 另一台手机 | 数十 ~ 数百 Mbps | 受 Wi-Fi 与 CPU 双重限制，与宽带无关 |
| 本机回环 | 127.0.0.1 | 数 GB/s | 只作基线，不能当网络性能 |

外网节点在首页直接选，或交给自动选点。局域网与回环收在「局域网与回环测速」二级页面里——它们解决的问题不同，放在同一层容易误读。

## 外网测速

### 节点

内置 8 个节点，覆盖中国大陆、日韩、欧洲、美国，外加 Cloudflare 的全球 Anycast 入口。

节点用的是公开镜像源（Ubuntu 仓库索引文件），路径稳定、单个约 40 MB，通过 HTTP `Range` 读固定字节，不会真的传完整个文件。

**只有 Cloudflare 支持上传**，镜像站是只读的。所以测上行时会自动只在支持上传的节点里挑。

另有一组**运营商节点（实验）**：从 speedtest.net 网页端自用的服务器列表拉取离你最近的约 20 台，按电信/联通/移动/广电/教育网归类，用旧版 HTTP 协议驱动（下载/上传/延迟各有端点）。它没有官方 API 支持，随时可能失效，设置页可以刷新或清空。

完整的节点清单、来源说明与自定义方法见 [docs/NODES.md](docs/NODES.md)。

### 自动选点

开始测速时并发探测全部节点的首字节时间，取最快的一个。方向为上/下行时，先过滤掉不支持上传的节点。

手动点选节点后自动选择关闭，后续固定使用；回节点列表重新打开开关即可恢复。

### 指标

| 指标 | 来源 |
|---|---|
| 下行吞吐 | `URLSession` 每收到一段数据就累加，数的是真正落地的字节 |
| 上行吞吐 | `didSendBodyData` 增量累加，可能含少量发送缓冲 |
| 建连耗时 | `URLSessionTaskMetrics.connectDuration`，TCP 握手 + TLS |
| 延迟 P50/P95 | 20 次 1 字节请求的耗时统计 |
| 探测失败率 | 上述 20 次里超时或被拒的比例 |

**「探测失败率」不是丢包率。** HTTP 跑在 TCP 上，真丢包被重传补掉了，这个数字只适合横向比较节点稳定性。口径细节见 [docs/METRICS.md](docs/METRICS.md)。

## 安装

### iOS

Release 提供的是**未签名 IPA**（arm64），必须自行签名：

- Sideloadly / AltStore / TrollStore 均可
- 免费 Apple ID 签名 7 天有效，到期重签
- Bundle ID `com.hexi.netprobe`，签名工具里可改

### Android

Release 里的 `NetProbe-android.apk` 是 universal APK（arm64-v8a / armeabi-v7a / x86_64），用**调试签名**打包：

- 手机端允许「安装未知来源应用」后直接装，或 `adb install NetProbe-android.apk`
- 包名 `com.hexi.netprobe`，最低 Android 5.0（minSdk 21）
- 调试签名只适合自用与测试，不能上架，也不能覆盖以后用正式 keystore 签的版本
- 仓库 `dist/NetProbe-android.apk` 是最近一次构建的存档

## 自己构建

```bash
brew install xcodegen
xcodegen generate
open NetProbe.xcodeproj
```

`NetProbe.xcodeproj` 与 `Info.plist` 都是 XcodeGen 产物，不入库。改配置请改 `project.yml`。

命令行出未签名 IPA：

```bash
xcodebuild -project NetProbe.xcodeproj -scheme NetProbe \
  -configuration Release -sdk iphoneos \
  -destination 'generic/platform=iOS' -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
```

CI（`.github/workflows/build.yml`）会自动完成构建并发布到 Release；失败时把日志提交到 `ci/last-failure.log`。

Android 版用 Flutter 构建：

```bash
cd flutter
flutter pub get
flutter analyze
flutter test --concurrency=1
flutter build apk --release        # build/app/outputs/flutter-apk/app-release.apk
```

CI（`.github/workflows/build-android.yml`）在 `flutter/**` 变更时触发，跑 `pub get → analyze → test → build apk`，把 APK 发布成 Release（tag `android-<run>-<sha>`）；失败日志提交到 `ci/android-last-failure.log`。两端 CI 用路径过滤互相排除，只改一侧不会触发另一侧构建。

## 局域网对端

### PC / Mac

```bash
python3 tools/peer_server.py            # 默认 5201
python3 tools/peer_server.py --port 6000
```

启动后打印本机 IP，填进 App。可连续接受多次测试，每次结束打印收发字节、丢包率与抖动。

### 另一台手机

A 机选「局域网（本机作服务端）」，B 机选客户端并填 A 的 IP。服务端最多等待 60 秒。iOS 与 Android 之间可以直接互测（控制通道协议一致）。

## 参数

| 参数 | 建议 |
|---|---|
| 并发连接 | 外网建议 4；Wi-Fi 下单流常先撞 CPU 上限 |
| 时长 | 至少 10 s，5 s 以内受 TCP 慢启动影响严重 |
| 预热 | 默认 2 s，统计时剔除 |
| 块大小（LAN） | 测带宽 64–256 KB，测小包 1–4 KB |
| UDP 速率 | 不超过链路上限 80%，不限速测的是缓冲区 |

## 结果口径

- **下行**：本机是接收端，字节数直接可信
- **上行**：外网按已发送字节统计，可能略偏高；局域网由对端回传
- **TCP 无抖动指标**：有重传，抖动没有物理意义，只报 RTT 分位
- **UDP 抖动**：RFC 3550 滑动平均，只依赖相邻包时差，无需两端时钟同步

## 读数呈现

iOS 版实时读数用系统接口 `ContentTransition.numericText(value:)`（iOS 17+）实现上下滚动：新旧值之差决定滚向，数值变大向上、变小向下，进位时整列一起滚。数字用等宽字形，避免文字宽度跳动。Android 版没有系统接口，用 `RollingNumber` 自绘同样的双向滚动，规则一致。

模糊不是系统的一部分。苹果在 iOS 18 才开放逐字形渲染的 `TextRenderer`（可在 `GraphicsContext` 上 `addFilter(.blur)` 逐个 run slice 处理），本项目最低支持 iOS 17，所以用「随变化幅度衰减的外层模糊」近似动感，幅度上限 1.6 pt，且只在变化超过 2% 时触发，稳态会收回 0。

两个和「数字乱跳」直接相关的约束：

- **读数刷新频率可调**（100 ms / 250 ms / 500 ms / 1 s，默认 250 ms）。采样固定 100 ms 不变，只改推送频率——数字变化比动画还快时，每次滚动都会打断上一次，视觉上就是一团糊影。
- **读数不会跑出圆环**：显示值按量级换单位（< 1000 Mbps 用 Mbps，超过换 Gbps），最多 4 位整数加 1~2 位小数；再配合固定宽度与 `minimumScaleFactor` 兜底。

详见 `Sources/NetProbe/UI/RollingNumber.swift` 的注释。

## 图标

图标是程序化渲染的，不依赖外部素材，浅色 / 深色两套共用同一套几何与光照模型（Android 用浅色源图派生出自适应图标、圆形与传统图标）：

- 主体：一块有厚度的玻璃切片，边缘倒角产生折射与色散，表面叠加菲涅尔反射、弯月形环境光带与细亮切边
- 图案：速度表弧、刻度、指针与轴心，与测速页的 `DialBackdrop` 同一视觉语言
- 浅色模式：亮蓝渐变背景 + 通透玻璃；深色模式：低亮度深蓝背景 + 深色玻璃 + 增强的边缘高光
- 输出 1024 × 1024 RGB PNG（无圆角、无文字、无 alpha），作为 `AppIcon` 的默认与 `luminosity=dark` 变体编进 `Assets.car`

源图见 `design/icon-light.png`、`design/icon-dark.png`，重新生成：

```bash
python3 tools/make_icon.py design       # 需要 numpy、Pillow、scipy
python3 tools/make_android_icons.py     # 由 design/icon-light.png 生成 Android mipmap
```

Android 自适应图标画布 108dp、可见区中央 72dp、安全区 66dp：前景把源图缩到 0.90 倍放进 108dp 画布再羽化裁圆，背景按 `1/0.90` 放大同一张图，保证两层像素连续、桌面视差位移时不露缝。

## 目录结构

```
project.yml                   XcodeGen 工程定义
Sources/NetProbe/
  Assets.xcassets/            AppIcon（Light / Dark）
  Core/                       引擎：节点、选点、HTTP 打流、socket、统计
  UI/                         SwiftUI 界面
flutter/                      Android 版（Flutter 工程，详见 flutter/README.md）
  lib/core/                   模型、节点、历史、探测引擎、四种传输实现
  lib/ui/                     Material 3 界面
  android/                    Gradle 工程、清单、图标资源
design/                       图标设计稿（1024 PNG）
docs/
  NODES.md                    节点来源、选点规则、自定义方法
  METRICS.md                  指标口径与判读
  TESTING.md                  验证步骤与常见问题
tools/make_icon.py            图标生成脚本（iOS 源图）
tools/make_android_icons.py   Android 图标生成脚本
tools/peer_server.py          PC/Mac 局域网对端
.github/workflows/build.yml         iOS 未签名 IPA 流水线
.github/workflows/build-android.yml Android APK 流水线
```

## 已知限制

- **运营商节点不是官方 API**：取自 speedtest.net 网页端的内部接口，只返回就近约 20 台，字段或策略随时可能变；节点由第三方运营，结果仅供横向比较
- 后台不能持续打流，测试期间必须前台（iOS 已自动禁止息屏；Android 请手动保持亮屏）
- 外网测速会消耗蜂窝流量，10 秒千兆测试可能超过 1 GB
- 跨设备、跨时间的数字没有可比性，请连同机型与热状态一起记录
- 服务端模式无法测 RTT（本机只被动应答）
- UDP 不支持双向：两端同时打流时丢包无法归因
- **Android 版由 Dart 运行时管理网络栈**：不开放 `TCP_NODELAY`、TCP/UDP 收发缓冲的手动设置，这几项在界面上以说明替代；热状态取自 `PowerManager`，Android 10 以下记「未知」
- **Android 安装包用调试签名**，升级到正式签名版本需先卸载
