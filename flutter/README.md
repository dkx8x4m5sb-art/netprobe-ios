# NetProbe Android（Flutter）

NetProbe 的 Android 版本，用 Flutter 3.29（Dart 3.7）实现，与 iOS 版功能对齐：外网测速、局域网 TCP/UDP 客户端/服务端、本机回环、历史与导出、设置与说明。包名 `com.hexi.netprobe`，minSdk 21。

## 构建

```bash
cd flutter
flutter pub get
flutter analyze
flutter test --concurrency=1
flutter build apk --release      # 产物：build/app/outputs/flutter-apk/app-release.apk
```

需要 Flutter 3.29.x（Dart 3.7）、JDK 17、Android SDK 35。本仓库没有提交 `android/local.properties`、`gradlew` 等本机产物，由 Flutter 工具在构建时补齐。

Release 使用模板默认的**调试签名**（`android/app/build.gradle.kts` 里 `signingConfig = debug`），可直接侧载安装，不适合上架；要正式签名请配 `key.properties` 与自己的 keystore。

CI：`.github/workflows/build-android.yml` 在 `flutter/**` 变更时触发，跑 `pub get → analyze → test → build apk`，把 `NetProbe-android.apk` 挂到 Release（tag `android-<run>-<sha>`），失败日志写入 `ci/android-last-failure.log`。

## 目录

```
lib/
  main.dart                 入口、主题（Material 3）、底部四 tab 外壳
  core/
    clock.dart              单调时钟（Stopwatch）
    device_info.dart        机型 / 系统 / 热状态 / 省电模式（MethodChannel）
    models.dart             TestMode / Transport / Direction / TestConfig
    metrics.dart            Sample / Summary / Stats / RunResult（JSON 与 CSV）
    speed_node.dart         SpeedNode、BuiltinNodes、URL 模板
    carrier_directory.dart  Ookla 服务器列表解析与运营商归类
    node_catalog.dart       自定义节点 / 运营商节点持久化与增删
    node_selector.dart      并发测首字节、自动选点
    history_store.dart      历史记录（最多 200 条）与导出
    probe_engine.dart       测试状态机、100 ms 采样、CPU 统计
    transports/             outbound（HTTP）/ lan client+server（NDJSON 控制通道）/ loopback
  ui/
    pages/                  config / run / history / settings / about / legacy（LAN 与回环）
    widgets/                rolling_number / dial_backdrop / sparkline / result_view
test/                       logic_test（模型、节点、历史、CSV）、transports_test（本地 socket）、widget_test
android/                    Gradle 工程、清单、图标资源（mipmap-* 由 tools/make_android_icons.py 生成）
```

## 数据与互通

历史、自定义节点、运营商节点存在应用私有目录（`getApplicationSupportDirectory()`）下的 JSON 文件，字段名与 iOS 版一致：

- `netprobe-runs.json` 历史记录
- `netprobe-custom-nodes.v1.json` 自定义节点
- `netprobe-carrier-nodes.v1.json` 运营商节点缓存

局域网控制通道与 `tools/peer_server.py` 完全兼容：NDJSON，`hello / ready / config / ok / start / stop / result`，所以 Android、iOS 与 PC 脚本可以互通，任意一端都能做客户端或服务端。

## 与 iOS 版的差异

| 项 | iOS | Android（Flutter） |
|---|---|---|
| 建连耗时 | `URLSessionTaskMetrics.connectDuration` | `Socket.connect` / `SecureSocket.connect` 单独计时（TCP 握手 + TLS） |
| 下载计数 | `URLSession` 回调累加 | `HttpClient` 响应流 chunk 累加（禁用透明解压） |
| 上传计数 | `didSendBodyData` | 请求体写入后 `flush` 计数 |
| TCP_NODELAY / 收发缓冲 | 可手动设置 | Dart 不暴露 socket 选项，交给系统；界面已注明 |
| UDP 收发缓冲 | 可手动设置 | 同上，不可设置 |
| 热状态 | `ProcessInfo.thermalState` | `PowerManager.currentThermalStatus`（Android 10+，映射为正常/轻微/中等/严重/临界/紧急/关机；更低版本记「未知」），在测试收尾读取 |
| 低电量模式 | `isLowPowerModeEnabled` | `PowerManager.isPowerSaveMode` |
| 机型 / 系统 | `uname` + `UIDevice` | MethodChannel `netprobe/device`（`MainActivity.kt`）读 `Build.MANUFACTURER`/`MODEL`/`VERSION` |
| 实时读数滚动 | `ContentTransition.numericText` | 自绘双向滚动 + 幅度衰减模糊（`RollingNumber`） |
| CPU 占用 | `task_thread_times_info` | 读 `/proc/self/stat` 的 utime+stime（CLK_TCK=100） |
| 图标 | Light / Dark 两套 AppIcon | 单套自适应图标（前景 + 背景位图）、传统图标与圆形图标 |

## 图标

Android 图标同样由 `design/icon-light.png` 派生：

```bash
python3 tools/make_android_icons.py
```

生成传统图标 48–192 px、圆形图标、自适应图标的前景/背景（108dp 画布，内容缩到 0.90 倍落在 66dp 安全区内）以及 `mipmap-anydpi-v26` 的 XML。

## 权限与明文

- `INTERNET`：测速、运营商节点列表、局域网
- Dart 的 `HttpClient` 走 BSD socket，不受 Android 明文流量策略（`usesCleartextTraffic`）影响，运营商节点的 `http://` 端点无需额外配置
- 启动窗口背景为品牌蓝 `#0A84FF`（`res/values/colors.xml`）
