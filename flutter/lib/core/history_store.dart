import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'app_paths.dart';
import 'metrics.dart';

/// 历史记录：最多保留 200 条，落盘为 JSON 文件（与 iOS 版格式互通）。
class HistoryStore extends ChangeNotifier {
  final List<RunResult> _items = [];

  List<RunResult> get items => List.unmodifiable(_items);

  File get _file => File('${AppPaths.support.path}/netprobe-runs.json');

  void load() {
    try {
      if (!_file.existsSync()) return;
      final decoded = jsonDecode(_file.readAsStringSync());
      if (decoded is! List) return;
      _items
        ..clear()
        ..addAll(decoded
            .whereType<Map>()
            .map((m) => RunResult.fromJson(Map<String, dynamic>.from(m))));
    } catch (_) {
      // 历史损坏时保持为空，不影响新测试
    }
  }

  void add(RunResult r) {
    _items.insert(0, r);
    if (_items.length > 200) _items.removeRange(200, _items.length);
    _persist();
    notifyListeners();
  }

  void delete(String id) {
    _items.removeWhere((r) => r.id == id);
    _persist();
    notifyListeners();
  }

  void clear() {
    _items.clear();
    _persist();
    notifyListeners();
  }

  void _persist() {
    try {
      _file.writeAsStringSync(
          jsonEncode(_items.map((e) => e.toJson()).toList()));
    } catch (_) {
      // 写失败不崩
    }
  }

  String _shortId(RunResult r) =>
      r.id.length >= 8 ? r.id.substring(0, 8) : r.id;

  /// 写出 JSON 文件到临时目录，供系统分享。
  File? exportJson(RunResult r) {
    try {
      const encoder = JsonEncoder.withIndent('  ');
      final file = File('${AppPaths.temp.path}/netprobe-${_shortId(r)}.json');
      file.writeAsStringSync(encoder.convert(r.toJson()));
      return file;
    } catch (_) {
      return null;
    }
  }

  /// 写出 CSV 文件到临时目录（逐样本曲线 + 一行汇总，列与 iOS 版一致）。
  File? exportCsv(RunResult r) {
    try {
      final lines = <String>['index,seconds,bps,mbps'];
      for (final s in r.samples) {
        lines.add('${s.index},${s.t.toStringAsFixed(2)},'
            '${s.bps.toStringAsFixed(0)},${(s.bps / 1000000).toStringAsFixed(3)}');
      }
      lines.add('');
      lines.add('mode,transport,direction,streams,block,duration_s,total_bytes,'
          'avg_mbps,median_mbps,p95_mbps,peak_mbps,steady_mbps,cpu_percent,'
          'loss_percent,jitter_ms,rtt_p50_ms');
      final sm = r.summary;
      lines.add([
        r.config.mode.name,
        r.config.transport.name,
        r.config.effectiveDirection.name,
        '${r.config.streams}',
        '${r.config.blockSize}',
        r.config.durationSeconds.toStringAsFixed(1),
        '${r.totalBytes}',
        (sm.avgBps / 1e6).toStringAsFixed(3),
        (sm.medianBps / 1e6).toStringAsFixed(3),
        (sm.p95Bps / 1e6).toStringAsFixed(3),
        (sm.peakBps / 1e6).toStringAsFixed(3),
        (sm.steadyBps / 1e6).toStringAsFixed(3),
        r.cpuPercent.toStringAsFixed(1),
        r.udp?.lossPercent.toStringAsFixed(3) ?? '',
        r.udp?.jitterMs.toStringAsFixed(3) ?? '',
        r.rtt?.p50Ms.toStringAsFixed(2) ?? '',
      ].join(','));
      final file = File('${AppPaths.temp.path}/netprobe-${_shortId(r)}.csv');
      file.writeAsStringSync(lines.join('\n'));
      return file;
    } catch (_) {
      return null;
    }
  }
}
