import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:netprobe/core/app_paths.dart';
import 'package:netprobe/core/carrier_directory.dart';
import 'package:netprobe/core/errors.dart';
import 'package:netprobe/core/history_store.dart';
import 'package:netprobe/core/metrics.dart';
import 'package:netprobe/core/models.dart';
import 'package:netprobe/core/node_catalog.dart';
import 'package:netprobe/core/reading_value.dart';
import 'package:netprobe/core/speed_node.dart';

void main() {
  test('Stats percentile / median', () {
    final v = [1.0, 2.0, 3.0, 4.0];
    expect(Stats.median(v), closeTo(2.5, 1e-9));
    expect(Stats.percentile(v, 0.95), closeTo(3.85, 1e-9));
    expect(Stats.percentile([7.0], 0.95), 7.0);
    expect(Stats.mean([1.0, 2.0, 3.0]), closeTo(2.0, 1e-9));
    expect(Stats.mean([]), 0);
  });

  test('ReadingValue 单位换算与边界', () {
    final a = ReadingValue.fromBps(123400000);
    expect(a.unit, 'Mbps');
    expect(a.decimals, 0);
    expect(a.text, '123');

    final b = ReadingValue.fromBps(12.34e6);
    expect(b.unit, 'Mbps');
    expect(b.text, '12.3');

    final c = ReadingValue.fromBps(1500e6);
    expect(c.unit, 'Gbps');
    expect(c.text, '1.50');

    final d = ReadingValue.fromBps(0);
    expect(d.text, '0.0');
    expect(ReadingValue.fromBps(-5), ReadingValue.fromBps(0));
  });

  test('MetricFormat', () {
    expect(MetricFormat.mbps(1234e6), '1.23 Gbps');
    expect(MetricFormat.mbps(123e6), '123.0 Mbps');
    expect(MetricFormat.mbps(12.34e6), '12.34 Mbps');
    expect(MetricFormat.mbps(0.5e6), '500 Kbps');
    expect(MetricFormat.bytes(1536), '1.50 KB');
    expect(MetricFormat.bytes(512), '512 B');
    expect(MetricFormat.percent(1.234), '1.23%');
  });

  test('TestConfig 缺省与往返', () {
    final def = TestConfig.fromJson({});
    expect(def.mode, TestMode.outbound);
    expect(def.transport, Transport.tcp);
    expect(def.durationSeconds, 10);
    expect(def.warmupSeconds, 2);
    expect(def.autoSelectNode, isTrue);
    expect(def.displayIntervalMs, 250);

    final cfg = TestConfig(
      mode: TestMode.lanClient,
      direction: Direction.upload,
      streams: 3,
      nodeID: 'x',
      autoSelectNode: false,
    );
    final back = TestConfig.fromJson(
        jsonDecode(jsonEncode(cfg.toJson())) as Map<String, dynamic>);
    expect(back.mode, TestMode.lanClient);
    expect(back.direction, Direction.upload);
    expect(back.streams, 3);
    expect(back.nodeID, 'x');
    expect(back.autoSelectNode, isFalse);

    expect(cfg.copyWith(clearNodeID: true).nodeID, isNull);
  });

  test('effectiveDirection / receiverIsLocal', () {
    final udpBi = TestConfig(
        mode: TestMode.loopback, transport: Transport.udp, direction: Direction.bidirectional);
    expect(udpBi.effectiveDirection, Direction.upload);

    final outboundBi = TestConfig(
        mode: TestMode.outbound, transport: Transport.udp, direction: Direction.bidirectional);
    expect(outboundBi.effectiveDirection, Direction.bidirectional);

    expect(TestConfig(mode: TestMode.outbound, direction: Direction.download).receiverIsLocal, isTrue);
    expect(TestConfig(mode: TestMode.outbound, direction: Direction.upload).receiverIsLocal, isFalse);
    expect(TestConfig(mode: TestMode.loopback, direction: Direction.upload).receiverIsLocal, isTrue);
    expect(TestConfig(mode: TestMode.lanClient, direction: Direction.upload).receiverIsLocal, isFalse);
    expect(TestConfig(mode: TestMode.lanServer, direction: Direction.upload).receiverIsLocal, isTrue);
  });

  test('SpeedNode URL 模板与缺省解码', () {
    const n = SpeedNode(
      id: 'cf',
      name: 'CF',
      region: NodeRegion.global,
      carrier: 'Cloudflare',
      downloadURL: 'https://speed.cloudflare.com/__down?bytes={bytes}',
      uploadURL: 'https://speed.cloudflare.com/__up',
      latencyURL: 'https://speed.cloudflare.com/__down?bytes=1',
    );
    expect(n.usesByteParameter, isTrue);
    expect(n.downloadRequestUri(4096).toString(),
        'https://speed.cloudflare.com/__down?bytes=4096');
    expect(n.supportsUpload, isTrue);
    expect(n.latencyRequestUri.toString(),
        'https://speed.cloudflare.com/__down?bytes=1');

    final parsed = SpeedNode.fromJson({
      'name': '我的节点',
      'downloadURL': 'http://example.com/a.bin',
      'region': 'nonsense',
    });
    expect(parsed.region, NodeRegion.custom);
    expect(parsed.builtin, isFalse);
    expect(parsed.supportsUpload, isFalse);
    expect(parsed.latencyURL, '');

    final bad = SpeedNode(
      id: 'bad',
      name: 'bad',
      region: NodeRegion.custom,
      carrier: '',
      downloadURL: 'ftp://example.com/x',
      latencyURL: '',
    );
    expect(bad.downloadRequestUri(1), isNull);
  });

  test('内置节点 8 个，默认节点支持上传', () {
    expect(BuiltinNodes.all.length, 8);
    final defaultNode = BuiltinNodes.all.firstWhere((n) => n.supportsUpload);
    expect(defaultNode.id, 'cloudflare-anycast');
  });

  test('Ookla 列表 JSON / XML 解析与运营商归类', () {
    final jsonText = jsonEncode([
      {
        'url': 'http://speed.example.cn:8080/speedtest/upload.php',
        'lat': '39.9',
        'lon': '116.4',
        'name': '北京',
        'country': 'China',
        'cc': 'CN',
        'sponsor': 'China Telecom',
        'id': '111',
        'host': 'speed.example.cn:8080',
      },
      {
        'url': 'https://sp.example.com/speedtest/upload.php',
        'name': 'Seoul',
        'country': 'South Korea',
        'cc': 'KR',
        'sponsor': 'Korea Telecom',
        'id': '222',
      },
      {
        'url': 'https://sp.example.com/speedtest/upload.php',
        'name': 'NoId',
        'sponsor': 'X',
      },
    ]);
    final fromJson = OoklaListParser.serversFromJson(jsonText);
    expect(fromJson.length, 3);
    expect(fromJson[0].host, 'speed.example.cn:8080');
    expect(fromJson[0].https, isFalse);
    expect(fromJson[1].host, 'sp.example.com');
    expect(fromJson[1].https, isTrue);
    expect(fromJson[2].id, 'sp.example.com');

    final node = fromJson[0].toNode()!;
    expect(node.id, 'ookla-111');
    expect(node.region, NodeRegion.carrier);
    expect(node.downloadURL, 'http://speed.example.cn:8080/speedtest/download?size={bytes}');
    expect(node.uploadURL, 'http://speed.example.cn:8080/speedtest/upload.php');
    expect(node.latencyURL, 'http://speed.example.cn:8080/speedtest/latency.txt');
    expect(node.name, '北京 · 电信');

    const xml = '''
<settings>
<servers>
<server url="http://a.example.com:8080/speedtest/upload.php" lat="31.2" lon="121.4" name="上海" country="China" cc="CN" sponsor="China Unicom" id="333" host="a.example.com:8080" />
<server url="https://b.example.com/speedtest/upload.php" name="Tokyo" sponsor="JPIX" id="444" />
</servers>
</settings>''';
    final fromXml = OoklaListParser.serversFromXml(xml);
    expect(fromXml.length, 2);
    expect(fromXml[0].city, '上海');
    expect(fromXml[0].sponsor, 'China Unicom');
    expect(fromXml[0].https, isFalse);
    expect(fromXml[1].host, 'b.example.com');
    expect(fromXml[1].https, isTrue);

    expect(CarrierKindX.classify('China Telecom'), CarrierKind.telecom);
    expect(CarrierKindX.classify('中国联通'), CarrierKind.unicom);
    expect(CarrierKindX.classify('CMCC'), CarrierKind.mobile);
    expect(CarrierKindX.classify('CBN 广电'), CarrierKind.broadcast);
    expect(CarrierKindX.classify('CERNET'), CarrierKind.education);
    expect(CarrierKindX.classify('Seednet Taiwan'), CarrierKind.overseas);
    expect(CarrierKindX.classify('Some VPS'), CarrierKind.other);
  });

  test('NodeCatalog 导入 / 导出 / 校验', () {
    final tmp = Directory.systemTemp.createTempSync('netprobe_test_');
    AppPaths.support = tmp;
    AppPaths.temp = tmp;

    final catalog = NodeCatalog();
    expect(catalog.allNodes.length, BuiltinNodes.all.length);
    expect(catalog.defaultNode?.id, 'cloudflare-anycast');

    const good = '''
[
  {"id":"my-1","name":"我的 VPS","region":"custom","carrier":"自建",
   "downloadURL":"https://example.com/100mb.bin","uploadURL":"https://example.com/upload",
   "latencyURL":"https://example.com/1kb.bin","note":"自建"},
  {"id":"my-2","name":"缺 latency","downloadURL":"http://example.com/f.bin"},
  {"id":"","name":"无 id","downloadURL":"https://example.com/x.bin"},
  {"name":"无效地址","downloadURL":"ftp://example.com/x"},
  {"name":"","downloadURL":"https://example.com/y"},
  {"id":"aliyun-cn","name":"重复内置 ID","downloadURL":"https://example.com/z"}
]''';
    final n = catalog.importJsonString(good);
    expect(n, 3); // my-1, my-2, 无 id（无效地址/空名/重复被跳过）
    expect(catalog.customNodes.length, 3);
    final imported = catalog.customNodes.firstWhere((e) => e.id == 'my-2');
    expect(imported.latencyURL, imported.downloadURL);

    expect(() => catalog.importJsonString('not json'), throwsA(isA<NodeImportException>()));
    expect(() => catalog.importJsonString('[]'), throwsA(isA<NodeImportException>()));
    expect(() => catalog.importJsonString('[{"name":"x","downloadURL":"ftp://a"}]'),
        throwsA(isA<NodeImportException>()));

    // addCustom 校验
    final dup = SpeedNode(
      id: 'aliyun-cn',
      name: 'dup',
      region: NodeRegion.custom,
      carrier: 'x',
      downloadURL: 'https://example.com/a',
      latencyURL: 'https://example.com/a',
    );
    expect(catalog.addCustom(dup), isFalse);
    expect(catalog.lastError, '节点 ID 已存在');

    final emptyName = dup.copyWith(id: 'new-1', name: '   ');
    expect(catalog.addCustom(emptyName), isFalse);
    expect(catalog.lastError, '节点名称不能为空');

    final ok = dup.copyWith(id: 'new-1', name: '新节点');
    expect(catalog.addCustom(ok), isTrue);
    expect(catalog.nodeById('new-1'), isNotNull);

    final exported = jsonDecode(catalog.exportJsonString()) as List;
    expect(exported.length, 4);

    catalog.removeCustom('new-1');
    expect(catalog.nodeById('new-1'), isNull);
  });

  test('RunResult JSON 兼容旧字段并导出 CSV', () {
    final tmp = Directory.systemTemp.createTempSync('netprobe_hist_');
    AppPaths.support = tmp;
    AppPaths.temp = tmp;

    final old = {
      'id': 'abc',
      'createdAt': '2026-01-02T03:04:05.000Z',
      'config': {'mode': 'outbound', 'transport': 'tcp', 'direction': 'download'},
      'totalBytes': 1000,
      'measuredSeconds': 2.0,
      'summary': {'avgBps': 1, 'medianBps': 2, 'p95Bps': 3, 'peakBps': 4, 'steadyBps': 5},
      'samples': [
        {'index': 0, 't': 0.1, 'bps': 1000000},
        {'index': 1, 't': 0.2, 'bps': 2000000},
      ],
      'cpuPercent': 12.5,
      'measuredAtReceiver': true,
      'thermalState': '正常',
      'lowPowerMode': false,
      'deviceModel': 'iPhone',
      'osVersion': '18.0',
      'appVersion': '1.0',
    };
    final r = RunResult.fromJson(old);
    expect(r.id, 'abc');
    expect(r.config.durationSeconds, 10);
    expect(r.samples.length, 2);
    expect(r.nodeName, isNull);
    expect(r.udp, isNull);

    final store = HistoryStore();
    store.add(r);
    expect(store.items.length, 1);
    final csvFile = store.exportCsv(r)!;
    final csv = csvFile.readAsStringSync();
    expect(csv.split('\n').first, 'index,seconds,bps,mbps');
    expect(csv.contains('outbound,tcp,download'), isTrue);
    final jsonFile = store.exportJson(r)!;
    final decoded = jsonDecode(jsonFile.readAsStringSync()) as Map<String, dynamic>;
    expect(decoded['id'], 'abc');

    store.delete('abc');
    expect(store.items, isEmpty);
  });
}
