import 'dart:math';

/// 生成 RFC 4122 v4 UUID（与 iOS 版 `UUID().uuidString` 的字符串形态一致）。
String newUuid() {
  final r = Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  String h(int x) => x.toRadixString(16).padLeft(2, '0');
  final hex = b.map(h).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
      '${hex.substring(16, 20)}-${hex.substring(20)}';
}

enum TestMode { outbound, loopback, lanClient, lanServer }

extension TestModeX on TestMode {
  String get title {
    switch (this) {
      case TestMode.outbound:
        return '外网测速';
      case TestMode.loopback:
        return '本机回环（基线）';
      case TestMode.lanClient:
        return '局域网（本机作客户端）';
      case TestMode.lanServer:
        return '局域网（本机作服务端）';
    }
  }

  String get short {
    switch (this) {
      case TestMode.outbound:
        return '外网';
      case TestMode.loopback:
        return '回环';
      case TestMode.lanClient:
        return 'LAN 客户端';
      case TestMode.lanServer:
        return 'LAN 服务端';
    }
  }

  String get detail {
    switch (this) {
      case TestMode.outbound:
        return '对互联网上的测速节点打流，结果反映宽带到该节点的实际能力。数字受节点、路由、时段共同影响，同一个宽带换节点会有差异。';
      case TestMode.loopback:
        return '流量走 127.0.0.1，不经过无线芯片。测的是用户态拷贝与协议栈上限，属于基线对照，不能当作网络性能。';
      case TestMode.lanClient:
        return '向对端（PC 上的 peer_server.py 或另一台运行本 App 的设备）发起连接并打流，结果反映真实局域网链路能力。';
      case TestMode.lanServer:
        return '本机监听端口，由对端连入打流。适合用另一台设备把流量压向这台机器。';
    }
  }

  /// 外网模式走 HTTP，不区分 TCP/UDP，也没有对端地址。
  bool get isOutbound => this == TestMode.outbound;

  bool get isLAN => this == TestMode.lanClient || this == TestMode.lanServer;
}

enum Transport { tcp, udp }

extension TransportX on Transport {
  String get title => this == Transport.tcp ? 'TCP' : 'UDP';

  String get detail => this == Transport.tcp
      ? '有拥塞控制与重传，测稳定吞吐。'
      : '无重传，测丢包率与抖动，更能暴露链路真实状况。';
}

enum Direction { download, upload, bidirectional }

extension DirectionX on Direction {
  String get title {
    switch (this) {
      case Direction.download:
        return '下行';
      case Direction.upload:
        return '上行';
      case Direction.bidirectional:
        return '双向';
    }
  }

  String get arrow {
    switch (this) {
      case Direction.download:
        return '↓';
      case Direction.upload:
        return '↑';
      case Direction.bidirectional:
        return '↕';
    }
  }
}

T _enumByName<T extends Enum>(List<T> values, Object? raw, T fallback) {
  if (raw is String) {
    for (final v in values) {
      if (v.name == raw) return v;
    }
  }
  return fallback;
}

double _asDouble(Object? v, double def) =>
    v is num ? v.toDouble() : (v is String ? double.tryParse(v) ?? def : def);

int _asInt(Object? v, int def) =>
    v is num ? v.toInt() : (v is String ? int.tryParse(v) ?? def : def);

bool _asBool(Object? v, bool def) => v is bool ? v : def;

/// 测试配置。字段名与 iOS 版 JSON 保持完全一致，导出文件可互相读取。
class TestConfig {
  TestMode mode;
  Transport transport;
  Direction direction;

  double durationSeconds;
  int streams;
  int blockSize;

  bool tcpNoDelay;
  int sendBufferBytes;
  int recvBufferBytes;

  double udpTargetBitsPerSecond;
  int udpPacketSize;
  bool udpUnlimited;

  double warmupSeconds;

  /// 实时读数的刷新间隔（毫秒）。采样仍固定 100 ms，只影响数字与曲线的推送频率。
  int displayIntervalMs;

  String host;
  int port;

  /// 选中的节点 ID；为空表示按规则自动分配。
  String? nodeID;

  /// 为空时是否自动挑最优节点。用户手动选过之后置为 false。
  bool autoSelectNode;

  TestConfig({
    this.mode = TestMode.outbound,
    this.transport = Transport.tcp,
    this.direction = Direction.download,
    this.durationSeconds = 10,
    this.streams = 4,
    this.blockSize = 64 * 1024,
    this.tcpNoDelay = true,
    this.sendBufferBytes = 0,
    this.recvBufferBytes = 0,
    this.udpTargetBitsPerSecond = 100000000,
    this.udpPacketSize = 1200,
    this.udpUnlimited = false,
    this.warmupSeconds = 2,
    this.displayIntervalMs = 250,
    this.host = '192.168.1.10',
    this.port = 5201,
    this.nodeID,
    this.autoSelectNode = true,
  });

  factory TestConfig.fromJson(Map<String, dynamic> json) {
    return TestConfig(
      mode: _enumByName(TestMode.values, json['mode'], TestMode.outbound),
      transport: _enumByName(Transport.values, json['transport'], Transport.tcp),
      direction:
          _enumByName(Direction.values, json['direction'], Direction.download),
      durationSeconds: _asDouble(json['durationSeconds'], 10),
      streams: _asInt(json['streams'], 4),
      blockSize: _asInt(json['blockSize'], 64 * 1024),
      tcpNoDelay: _asBool(json['tcpNoDelay'], true),
      sendBufferBytes: _asInt(json['sendBufferBytes'], 0),
      recvBufferBytes: _asInt(json['recvBufferBytes'], 0),
      udpTargetBitsPerSecond:
          _asDouble(json['udpTargetBitsPerSecond'], 100000000),
      udpPacketSize: _asInt(json['udpPacketSize'], 1200),
      udpUnlimited: _asBool(json['udpUnlimited'], false),
      warmupSeconds: _asDouble(json['warmupSeconds'], 2),
      displayIntervalMs: _asInt(json['displayIntervalMs'], 250),
      host: json['host'] is String ? json['host'] as String : '192.168.1.10',
      port: _asInt(json['port'], 5201),
      nodeID: json['nodeID'] is String ? json['nodeID'] as String : null,
      autoSelectNode: _asBool(json['autoSelectNode'], true),
    );
  }

  Map<String, dynamic> toJson() => {
        'mode': mode.name,
        'transport': transport.name,
        'direction': direction.name,
        'durationSeconds': durationSeconds,
        'streams': streams,
        'blockSize': blockSize,
        'tcpNoDelay': tcpNoDelay,
        'sendBufferBytes': sendBufferBytes,
        'recvBufferBytes': recvBufferBytes,
        'udpTargetBitsPerSecond': udpTargetBitsPerSecond,
        'udpPacketSize': udpPacketSize,
        'udpUnlimited': udpUnlimited,
        'warmupSeconds': warmupSeconds,
        'displayIntervalMs': displayIntervalMs,
        'host': host,
        'port': port,
        'nodeID': nodeID,
        'autoSelectNode': autoSelectNode,
      };

  TestConfig copyWith({
    TestMode? mode,
    Transport? transport,
    Direction? direction,
    double? durationSeconds,
    int? streams,
    int? blockSize,
    bool? tcpNoDelay,
    int? sendBufferBytes,
    int? recvBufferBytes,
    double? udpTargetBitsPerSecond,
    int? udpPacketSize,
    bool? udpUnlimited,
    double? warmupSeconds,
    int? displayIntervalMs,
    String? host,
    int? port,
    String? nodeID,
    bool clearNodeID = false,
    bool? autoSelectNode,
  }) {
    return TestConfig(
      mode: mode ?? this.mode,
      transport: transport ?? this.transport,
      direction: direction ?? this.direction,
      durationSeconds: durationSeconds ?? this.durationSeconds,
      streams: streams ?? this.streams,
      blockSize: blockSize ?? this.blockSize,
      tcpNoDelay: tcpNoDelay ?? this.tcpNoDelay,
      sendBufferBytes: sendBufferBytes ?? this.sendBufferBytes,
      recvBufferBytes: recvBufferBytes ?? this.recvBufferBytes,
      udpTargetBitsPerSecond:
          udpTargetBitsPerSecond ?? this.udpTargetBitsPerSecond,
      udpPacketSize: udpPacketSize ?? this.udpPacketSize,
      udpUnlimited: udpUnlimited ?? this.udpUnlimited,
      warmupSeconds: warmupSeconds ?? this.warmupSeconds,
      displayIntervalMs: displayIntervalMs ?? this.displayIntervalMs,
      host: host ?? this.host,
      port: port ?? this.port,
      nodeID: clearNodeID ? null : (nodeID ?? this.nodeID),
      autoSelectNode: autoSelectNode ?? this.autoSelectNode,
    );
  }

  /// UDP 不支持双向：两端同时打流会让丢包与抖动归因失效。
  /// 非外网模式下统一收敛为上行，并在 UI 里注明。
  Direction get effectiveDirection {
    if (transport == Transport.udp &&
        direction == Direction.bidirectional &&
        !mode.isOutbound) {
      return Direction.upload;
    }
    return direction;
  }

  double get effectiveUDPRate => udpUnlimited ? 0 : udpTargetBitsPerSecond;

  /// 服务端模式下，实际吞吐只能由自己收到的字节算出；下行方向需要来回传导。
  bool get receiverIsLocal {
    if (mode.isOutbound) {
      return effectiveDirection == Direction.download;
    }
    switch (effectiveDirection) {
      case Direction.upload:
        return mode == TestMode.lanServer || mode == TestMode.loopback;
      case Direction.download:
        return mode == TestMode.lanClient || mode == TestMode.loopback;
      case Direction.bidirectional:
        return true;
    }
  }

  static int clampBlockSize(double v) {
    final e = v.round().clamp(10, 22);
    return 1 << e;
  }
}
