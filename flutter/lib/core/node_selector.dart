import 'dart:async';
import 'dart:io';

import 'speed_node.dart';

class NodeRanking {
  final SpeedNode node;
  final double latencyMs;

  const NodeRanking({required this.node, required this.latencyMs});
}

/// 自动选点：并发探测候选节点的首字节时间，按升序返回。
///
/// 只用一次小请求（`Range: bytes=0-0`）测，不做带内打流，
/// 一是快，二是不会因为选点本身消耗掉几十 MB 流量。
class NodeSelector {
  NodeSelector._();

  static Future<double?> probe(SpeedNode node,
      {Duration timeout = const Duration(seconds: 4)}) async {
    final uri = node.latencyRequestUri;
    if (uri == null) return null;

    final client = HttpClient()
      ..autoUncompress = false
      ..connectionTimeout = timeout
      ..idleTimeout = const Duration(seconds: 1);
    final sw = Stopwatch()..start();
    try {
      final req = await client.getUrl(uri).timeout(timeout);
      req.headers.set('Accept-Encoding', 'identity');
      req.headers.set('Range', 'bytes=0-0');
      req.headers.set('User-Agent', HTTPHeaders.browserUA);
      final resp = await req.close().timeout(timeout);
      sw.stop();
      // 不读响应体：拿到响应头就算首字节时间，随即释放连接
      final sub = resp.listen((_) {}, onError: (_) {});
      await sub.cancel();
      if (resp.statusCode < 200 || resp.statusCode >= 300) return null;
      final ms = sw.elapsedMicroseconds / 1000.0;
      if (!ms.isFinite || ms <= 0) return null;
      return ms;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// 上游条件 `needUpload` 为真时只保留支持上传的节点，避免选出来的节点跑不了上行。
  static Future<List<NodeRanking>> rank(
    List<SpeedNode> nodes, {
    required bool needUpload,
    Duration timeout = const Duration(seconds: 4),
  }) async {
    final candidates =
        needUpload ? nodes.where((n) => n.supportsUpload).toList() : nodes;
    if (candidates.isEmpty) return [];

    final results = await Future.wait(candidates.map((n) async {
      final ms = await probe(n, timeout: timeout);
      return ms == null
          ? null
          : NodeRanking(node: n, latencyMs: ms);
    }));
    final out = results.whereType<NodeRanking>().toList()
      ..sort((a, b) => a.latencyMs.compareTo(b.latencyMs));
    return out;
  }

  static Future<SpeedNode?> best(
    List<SpeedNode> nodes, {
    required bool needUpload,
  }) async {
    final ranked = await rank(nodes, needUpload: needUpload);
    return ranked.isEmpty ? null : ranked.first.node;
  }
}
