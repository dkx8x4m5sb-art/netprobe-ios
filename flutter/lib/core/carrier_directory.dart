import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'errors.dart';
import 'speed_node.dart';

/// Ookla 公共服务器列表里的一个条目。
///
/// 这份列表是 speedtest.net 网页版自己用的数据接口，不是公开 API：
/// 没有文档、没有 SLA、随时可能改字段或封 UA。因此这里只做「尽力而为」：
/// 拉取失败就保留上一次缓存，缓存也没有就留空，不影响内置节点使用。
class OoklaServer {
  final String id;
  final String city;
  final String sponsor;
  final String country;
  final String cc;
  final String host;
  final bool https;

  const OoklaServer({
    required this.id,
    required this.city,
    required this.sponsor,
    required this.country,
    required this.cc,
    required this.host,
    required this.https,
  });

  /// 旧版 HTTP 测速协议：`/speedtest/download?size=N`、`/speedtest/upload.php`、
  /// `/speedtest/latency.txt`。这套接口没有鉴权，也不需要 token，正好套进 `{bytes}` 模板。
  SpeedNode? toNode() {
    if (host.isEmpty) return null;
    final scheme = https ? 'https' : 'http';
    final base = '$scheme://$host/speedtest';
    final kind = CarrierKindX.classify('$sponsor $city');
    return SpeedNode(
      id: 'ookla-$id',
      name: '$city · ${kind.title}',
      region: NodeRegion.carrier,
      carrier: sponsor,
      downloadURL: '$base/download?size={bytes}',
      uploadURL: '$base/upload.php',
      latencyURL: '$base/latency.txt',
      note: 'Ookla 公共列表 · $cc',
      builtin: false,
    );
  }
}

/// 运营商归类，只用于命名与分组，不影响测速行为。
enum CarrierKind { telecom, unicom, mobile, broadcast, education, overseas, other }

extension CarrierKindX on CarrierKind {
  String get title {
    switch (this) {
      case CarrierKind.telecom:
        return '电信';
      case CarrierKind.unicom:
        return '联通';
      case CarrierKind.mobile:
        return '移动';
      case CarrierKind.broadcast:
        return '广电';
      case CarrierKind.education:
        return '教育网';
      case CarrierKind.overseas:
        return '海外';
      case CarrierKind.other:
        return '其他';
    }
  }

  static CarrierKind classify(String raw) {
    final s = raw.toLowerCase();
    if (s.contains('telecom') ||
        s.contains('chinanet') ||
        raw.contains('电信')) {
      return CarrierKind.telecom;
    }
    if (s.contains('unicom') || raw.contains('联通')) return CarrierKind.unicom;
    if (s.contains('mobile') ||
        s.contains('cmcc') ||
        raw.contains('移动')) {
      return CarrierKind.mobile;
    }
    if (s.contains('broadcast') ||
        s.contains('cbn') ||
        raw.contains('广电')) {
      return CarrierKind.broadcast;
    }
    if (s.contains('education') ||
        s.contains('university') ||
        s.contains('cernet') ||
        s.contains('edu.cn')) {
      return CarrierKind.education;
    }
    if (s.contains('taiwan') ||
        s.contains('korea') ||
        s.contains('japan') ||
        s.contains('singapore') ||
        s.contains('seednet')) {
      return CarrierKind.overseas;
    }
    return CarrierKind.other;
  }
}

/// 两种列表格式的解析。都不依赖第三方库。
class OoklaListParser {
  OoklaListParser._();

  /// JSON（`/api/js/servers`）
  static List<OoklaServer> serversFromJson(String text) {
    dynamic decoded;
    try {
      decoded = jsonDecode(text);
    } catch (_) {
      return [];
    }
    if (decoded is! List) return [];
    final out = <OoklaServer>[];
    for (final item in decoded) {
      if (item is! Map) continue;
      final url = item['url'] is String ? item['url'] as String : '';
      var host = item['host'] is String ? item['host'] as String : hostPart(url);
      if (host.isEmpty) continue;
      final idRaw = item['id'];
      final id = idRaw is num
          ? '${idRaw.toInt()}'
          : (idRaw is String ? idRaw : host);
      out.add(OoklaServer(
        id: id,
        city: item['name'] is String ? item['name'] as String : host,
        sponsor: item['sponsor'] is String ? item['sponsor'] as String : 'Ookla',
        country: item['country'] is String ? item['country'] as String : '',
        cc: item['cc'] is String ? item['cc'] as String : '',
        host: host,
        https: url.startsWith('https'),
      ));
    }
    return out;
  }

  /// XML（speedtest-servers-static.php）
  static List<OoklaServer> serversFromXml(String text) {
    final out = <OoklaServer>[];
    var cursor = 0;
    while (true) {
      final open = text.indexOf('<server ', cursor);
      if (open < 0) break;
      final close = text.indexOf('>', open + 8);
      if (close < 0) break;
      final body = text.substring(open + 8, close);
      cursor = close + 1;

      final a = _attributes(body);
      final url = a['url'] ?? '';
      final host = (a['host'] != null && a['host']!.isNotEmpty)
          ? a['host']!
          : hostPart(url);
      if (host.isEmpty) continue;
      out.add(OoklaServer(
        id: a['id'] ?? host,
        city: a['name'] ?? host,
        sponsor: a['sponsor'] ?? 'Ookla',
        country: a['country'] ?? '',
        cc: a['cc'] ?? '',
        host: host,
        https: url.startsWith('https'),
      ));
    }
    return out;
  }

  /// 从 `http://host:8080/speedtest/upload.php` 里取 `host:8080`。
  static String hostPart(String url) {
    final i = url.indexOf('://');
    if (i < 0) return '';
    final rest = url.substring(i + 3);
    final slash = rest.indexOf('/');
    final host = slash < 0 ? rest : rest.substring(0, slash);
    return host;
  }

  /// 极简属性扫描：只处理 `key="value"`，够用且不会引入 XML 依赖。
  static Map<String, String> _attributes(String s) {
    final result = <String, String>{};
    var i = 0;
    while (i < s.length) {
      final eq = s.indexOf('=', i);
      if (eq < 0) break;
      final key = s.substring(i, eq).trim();
      var j = eq + 1;
      if (j >= s.length || s[j] != '"') {
        i = j;
        continue;
      }
      j++;
      final end = s.indexOf('"', j);
      if (end < 0) break;
      if (key.isNotEmpty) result[key] = s.substring(j, end);
      i = end + 1;
    }
    return result;
  }
}

/// 拉取 Ookla 公共列表。两个入口互为备份：
/// - JSON 接口数据更全，但缺少 Referer 会被 403；
/// - 静态 XML 不需要额外请求头，但只给最近 10 台。
class OoklaList {
  OoklaList._();

  static Future<List<OoklaServer>> fetchJson({int limit = 20}) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final uri = Uri.parse(
          'https://www.speedtest.net/api/js/servers?engine=js&limit=$limit');
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 12));
      req.headers.set('User-Agent', HTTPHeaders.browserUA);
      req.headers.set('Accept', 'application/json');
      req.headers.set('Referer', 'https://www.speedtest.net/');
      req.headers.set('Origin', 'https://www.speedtest.net');
      final resp = await req.close().timeout(const Duration(seconds: 12));
      final text = await resp.transform(utf8.decoder).join();
      if (resp.statusCode != 200) {
        throw ProbeException('HTTP ${resp.statusCode}');
      }
      return OoklaListParser.serversFromJson(text);
    } finally {
      client.close(force: true);
    }
  }

  static Future<List<OoklaServer>> fetchXml() async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final uri = Uri.parse('https://c.speedtest.net/speedtest-servers-static.php');
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 12));
      req.headers.set('User-Agent', HTTPHeaders.browserUA);
      final resp = await req.close().timeout(const Duration(seconds: 12));
      final text = await resp.transform(utf8.decoder).join();
      if (resp.statusCode != 200) {
        throw ProbeException('HTTP ${resp.statusCode}');
      }
      return OoklaListParser.serversFromXml(text);
    } finally {
      client.close(force: true);
    }
  }

  /// 先 JSON 后 XML，任一成功即返回；都失败则抛出最后一个错误。
  static Future<List<OoklaServer>> fetchNearest() async {
    try {
      final s = await fetchJson();
      if (s.isNotEmpty) return s;
    } catch (_) {
      // 落到 XML
    }
    return fetchXml();
  }
}
