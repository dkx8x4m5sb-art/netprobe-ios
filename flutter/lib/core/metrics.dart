import 'models.dart';

class Sample {
  final int index;

  /// 距测试开始的秒数
  final double t;

  /// 比特/秒
  final double bps;

  const Sample({required this.index, required this.t, required this.bps});

  factory Sample.fromJson(Map<String, dynamic> j) => Sample(
        index: (j['index'] as num?)?.toInt() ?? 0,
        t: (j['t'] as num?)?.toDouble() ?? 0,
        bps: (j['bps'] as num?)?.toDouble() ?? 0,
      );

  Map<String, dynamic> toJson() => {'index': index, 't': t, 'bps': bps};
}

class Summary {
  final double avgBps;
  final double medianBps;
  final double p95Bps;
  final double peakBps;

  /// 剔除预热段后的平均
  final double steadyBps;

  const Summary({
    required this.avgBps,
    required this.medianBps,
    required this.p95Bps,
    required this.peakBps,
    required this.steadyBps,
  });

  factory Summary.fromJson(Map<String, dynamic> j) => Summary(
        avgBps: (j['avgBps'] as num?)?.toDouble() ?? 0,
        medianBps: (j['medianBps'] as num?)?.toDouble() ?? 0,
        p95Bps: (j['p95Bps'] as num?)?.toDouble() ?? 0,
        peakBps: (j['peakBps'] as num?)?.toDouble() ?? 0,
        steadyBps: (j['steadyBps'] as num?)?.toDouble() ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'avgBps': avgBps,
        'medianBps': medianBps,
        'p95Bps': p95Bps,
        'peakBps': peakBps,
        'steadyBps': steadyBps,
      };
}

class Stats {
  static double mean(List<double> v) {
    if (v.isEmpty) return 0;
    var s = 0.0;
    for (final x in v) {
      s += x;
    }
    return s / v.length;
  }

  static double percentile(List<double> v, double p) {
    if (v.isEmpty) return 0;
    final s = List<double>.from(v)..sort();
    if (s.length == 1) return s[0];
    final rank = p.clamp(0.0, 1.0) * (s.length - 1);
    final lo = rank.floor();
    final hi = rank.ceil();
    if (lo == hi) return s[lo];
    final w = rank - lo;
    return s[lo] * (1 - w) + s[hi] * w;
  }

  static double median(List<double> v) => percentile(v, 0.5);
}

class RoundTripStats {
  final int count;
  final double p50Ms;
  final double p95Ms;
  final double minMs;
  final double maxMs;

  const RoundTripStats({
    required this.count,
    required this.p50Ms,
    required this.p95Ms,
    required this.minMs,
    required this.maxMs,
  });

  static RoundTripStats? fromSamples(List<double> samples) {
    if (samples.isEmpty) return null;
    var mn = samples.first;
    var mx = samples.first;
    for (final s in samples) {
      if (s < mn) mn = s;
      if (s > mx) mx = s;
    }
    return RoundTripStats(
      count: samples.length,
      p50Ms: Stats.median(samples),
      p95Ms: Stats.percentile(samples, 0.95),
      minMs: mn,
      maxMs: mx,
    );
  }

  factory RoundTripStats.fromJson(Map<String, dynamic> j) => RoundTripStats(
        count: (j['count'] as num?)?.toInt() ?? 0,
        p50Ms: (j['p50Ms'] as num?)?.toDouble() ?? 0,
        p95Ms: (j['p95Ms'] as num?)?.toDouble() ?? 0,
        minMs: (j['minMs'] as num?)?.toDouble() ?? 0,
        maxMs: (j['maxMs'] as num?)?.toDouble() ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'count': count,
        'p50Ms': p50Ms,
        'p95Ms': p95Ms,
        'minMs': minMs,
        'maxMs': maxMs,
      };
}

class UDPLossStats {
  final int received;
  final int expected;
  final int lost;
  final double lossPercent;
  final double jitterMs;

  const UDPLossStats({
    required this.received,
    required this.expected,
    required this.lost,
    required this.lossPercent,
    required this.jitterMs,
  });

  factory UDPLossStats.fromJson(Map<String, dynamic> j) => UDPLossStats(
        received: (j['received'] as num?)?.toInt() ?? 0,
        expected: (j['expected'] as num?)?.toInt() ?? 0,
        lost: (j['lost'] as num?)?.toInt() ?? 0,
        lossPercent: (j['lossPercent'] as num?)?.toDouble() ?? 0,
        jitterMs: (j['jitterMs'] as num?)?.toDouble() ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'received': received,
        'expected': expected,
        'lost': lost,
        'lossPercent': lossPercent,
        'jitterMs': jitterMs,
      };
}

class RunResult {
  final String id;
  final DateTime createdAt;
  final TestConfig config;
  final int totalBytes;
  final double measuredSeconds;
  final Summary summary;
  final List<Sample> samples;
  final double cpuPercent;
  final RoundTripStats? rtt;
  final UDPLossStats? udp;

  /// 吞吐数字来自接收端还是发送端（发送端含未上链路的缓冲，仅作参考）
  final bool measuredAtReceiver;
  final String thermalState;
  final bool lowPowerMode;
  final String deviceModel;
  final String osVersion;
  final String appVersion;
  final String? note;

  // 外网测速专用（旧记录里为空）
  final String? nodeID;
  final String? nodeName;
  final String? nodeCarrier;

  /// TCP/TLS 建连耗时中位数，毫秒
  final double? connectMs;

  /// 应用层探测失败率
  final double? probeLossPercent;

  RunResult({
    String? id,
    DateTime? createdAt,
    required this.config,
    required this.totalBytes,
    required this.measuredSeconds,
    required this.summary,
    required this.samples,
    required this.cpuPercent,
    this.rtt,
    this.udp,
    required this.measuredAtReceiver,
    required this.thermalState,
    required this.lowPowerMode,
    required this.deviceModel,
    required this.osVersion,
    required this.appVersion,
    this.note,
    this.nodeID,
    this.nodeName,
    this.nodeCarrier,
    this.connectMs,
    this.probeLossPercent,
  })  : id = id ?? newUuid(),
        createdAt = createdAt ?? DateTime.now().toUtc();

  double get mbps => summary.steadyBps / 1000000;

  bool get isOutbound => config.mode.isOutbound;

  factory RunResult.fromJson(Map<String, dynamic> j) {
    final cfg = j['config'] is Map
        ? TestConfig.fromJson(Map<String, dynamic>.from(j['config'] as Map))
        : TestConfig();
    final summary = j['summary'] is Map
        ? Summary.fromJson(Map<String, dynamic>.from(j['summary'] as Map))
        : const Summary(
            avgBps: 0, medianBps: 0, p95Bps: 0, peakBps: 0, steadyBps: 0);
    final samples = <Sample>[];
    if (j['samples'] is List) {
      for (final s in j['samples'] as List) {
        if (s is Map) samples.add(Sample.fromJson(Map<String, dynamic>.from(s)));
      }
    }
    final createdAt = j['createdAt'] is String
        ? (DateTime.tryParse(j['createdAt'] as String) ?? DateTime.now().toUtc())
        : DateTime.now().toUtc();

    return RunResult(
      id: j['id'] is String ? j['id'] as String : newUuid(),
      createdAt: createdAt,
      config: cfg,
      totalBytes: (j['totalBytes'] as num?)?.toInt() ?? 0,
      measuredSeconds: (j['measuredSeconds'] as num?)?.toDouble() ?? 0,
      summary: summary,
      samples: samples,
      cpuPercent: (j['cpuPercent'] as num?)?.toDouble() ?? 0,
      rtt: j['rtt'] is Map
          ? RoundTripStats.fromJson(Map<String, dynamic>.from(j['rtt'] as Map))
          : null,
      udp: j['udp'] is Map
          ? UDPLossStats.fromJson(Map<String, dynamic>.from(j['udp'] as Map))
          : null,
      measuredAtReceiver: j['measuredAtReceiver'] is bool
          ? j['measuredAtReceiver'] as bool
          : true,
      thermalState:
          j['thermalState'] is String ? j['thermalState'] as String : '未知',
      lowPowerMode: j['lowPowerMode'] is bool ? j['lowPowerMode'] as bool : false,
      deviceModel: j['deviceModel'] is String ? j['deviceModel'] as String : '',
      osVersion: j['osVersion'] is String ? j['osVersion'] as String : '',
      appVersion: j['appVersion'] is String ? j['appVersion'] as String : '',
      note: j['note'] is String ? j['note'] as String : null,
      nodeID: j['nodeID'] is String ? j['nodeID'] as String : null,
      nodeName: j['nodeName'] is String ? j['nodeName'] as String : null,
      nodeCarrier: j['nodeCarrier'] is String ? j['nodeCarrier'] as String : null,
      connectMs: (j['connectMs'] as num?)?.toDouble(),
      probeLossPercent: (j['probeLossPercent'] as num?)?.toDouble(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'createdAt': createdAt.toUtc().toIso8601String(),
        'config': config.toJson(),
        'totalBytes': totalBytes,
        'measuredSeconds': measuredSeconds,
        'summary': summary.toJson(),
        'samples': samples.map((s) => s.toJson()).toList(),
        'cpuPercent': cpuPercent,
        'rtt': rtt?.toJson(),
        'udp': udp?.toJson(),
        'measuredAtReceiver': measuredAtReceiver,
        'thermalState': thermalState,
        'lowPowerMode': lowPowerMode,
        'deviceModel': deviceModel,
        'osVersion': osVersion,
        'appVersion': appVersion,
        'note': note,
        'nodeID': nodeID,
        'nodeName': nodeName,
        'nodeCarrier': nodeCarrier,
        'connectMs': connectMs,
        'probeLossPercent': probeLossPercent,
      };
}

class MetricFormat {
  MetricFormat._();

  static String mbps(double bps) {
    final m = bps / 1000000;
    if (m >= 1000) return '${(m / 1000).toStringAsFixed(2)} Gbps';
    if (m >= 100) return '${m.toStringAsFixed(1)} Mbps';
    if (m >= 1) return '${m.toStringAsFixed(2)} Mbps';
    return '${(bps / 1000).toStringAsFixed(0)} Kbps';
  }

  static String mbpsValue(double bps) {
    final m = bps / 1000000;
    if (m >= 1000) return (m / 1000).toStringAsFixed(2);
    if (m >= 100) return m.toStringAsFixed(1);
    if (m >= 1) return m.toStringAsFixed(2);
    return (bps / 1000).toStringAsFixed(0);
  }

  static String mbpsUnit(double bps) {
    return bps / 1000000 >= 1000 ? 'Gbps' : 'Mbps';
  }

  static String bytes(int n) {
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    var v = n.toDouble();
    var i = 0;
    while (v >= 1024 && i < units.length - 1) {
      v /= 1024;
      i++;
    }
    return i == 0 ? '$n B' : '${v.toStringAsFixed(2)} ${units[i]}';
  }

  static String seconds(double s) => '${s.toStringAsFixed(1)} s';

  static String percent(double p) => '${p.toStringAsFixed(2)}%';

  static String ms(double v) => '${v.toStringAsFixed(1)} ms';
}
