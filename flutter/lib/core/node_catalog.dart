import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'app_paths.dart';
import 'carrier_directory.dart';
import 'errors.dart';
import 'models.dart';
import 'speed_node.dart';

class NodeGroup {
  final NodeRegion region;
  final List<SpeedNode> nodes;

  const NodeGroup(this.region, this.nodes);
}

/// 节点目录：内置节点 + 运营商节点 + 用户自定义节点，负责持久化与导入导出。
class NodeCatalog extends ChangeNotifier {
  final List<SpeedNode> _customNodes = [];
  final List<SpeedNode> _carrierNodes = [];
  DateTime? _carrierUpdatedAt;
  String? _carrierError;
  bool _carrierLoading = false;
  String? _lastError;

  List<SpeedNode> get customNodes => List.unmodifiable(_customNodes);
  List<SpeedNode> get carrierNodes => List.unmodifiable(_carrierNodes);
  DateTime? get carrierUpdatedAt => _carrierUpdatedAt;
  String? get carrierError => _carrierError;
  bool get carrierLoading => _carrierLoading;
  String? get lastError => _lastError;

  File get _customFile => File('${AppPaths.support.path}/netprobe-custom-nodes.v1.json');
  File get _carrierFile => File('${AppPaths.support.path}/netprobe-carrier-nodes.v1.json');
  File get _carrierTimeFile => File('${AppPaths.support.path}/netprobe-carrier-time.v1.txt');

  List<SpeedNode> get allNodes => [...BuiltinNodes.all, ..._carrierNodes, ..._customNodes];

  List<NodeGroup> get grouped {
    final byRegion = <NodeRegion, List<SpeedNode>>{};
    for (final n in allNodes) {
      byRegion.putIfAbsent(n.region, () => []).add(n);
    }
    for (final list in byRegion.values) {
      list.sort((a, b) => a.name.compareTo(b.name));
    }
    final groups = byRegion.entries
        .map((e) => NodeGroup(e.key, e.value))
        .toList()
      ..sort((a, b) => a.region.order.compareTo(b.region.order));
    return groups;
  }

  SpeedNode? nodeById(String? id) {
    if (id == null) return null;
    for (final n in allNodes) {
      if (n.id == id) return n;
    }
    return null;
  }

  /// 默认选中：优先支持上传的节点（Cloudflare），否则取第一个内置节点。
  SpeedNode? get defaultNode {
    for (final n in allNodes) {
      if (n.supportsUpload) return n;
    }
    return allNodes.isEmpty ? null : allNodes.first;
  }

  // MARK: - 持久化

  void load() {
    try {
      if (_customFile.existsSync()) {
        final decoded = jsonDecode(_customFile.readAsStringSync());
        if (decoded is List) {
          _customNodes
            ..clear()
            ..addAll(decoded
                .whereType<Map>()
                .map((m) => SpeedNode.fromJson(Map<String, dynamic>.from(m))));
        }
      }
    } catch (_) {
      // 文件损坏时放弃自定义节点，不影响内置节点
    }
    try {
      if (_carrierFile.existsSync()) {
        final decoded = jsonDecode(_carrierFile.readAsStringSync());
        if (decoded is List) {
          _carrierNodes
            ..clear()
            ..addAll(decoded
                .whereType<Map>()
                .map((m) => SpeedNode.fromJson(Map<String, dynamic>.from(m))));
        }
      }
      if (_carrierTimeFile.existsSync()) {
        _carrierUpdatedAt =
            DateTime.tryParse(_carrierTimeFile.readAsStringSync().trim());
      }
    } catch (_) {
      // 同上
    }
  }

  void _saveCustom() {
    try {
      _customFile.writeAsStringSync(jsonEncode(_customNodes.map((e) => e.toJson()).toList()));
    } catch (_) {
      // 写失败不崩
    }
  }

  void _saveCarriers() {
    try {
      _carrierFile
          .writeAsStringSync(jsonEncode(_carrierNodes.map((e) => e.toJson()).toList()));
      _carrierTimeFile.writeAsStringSync(
          _carrierUpdatedAt?.toUtc().toIso8601String() ?? '');
    } catch (_) {
      // 同上
    }
  }

  // MARK: - 自定义节点

  bool addCustom(SpeedNode node) {
    final trimmed = node.name.trim();
    if (trimmed.isEmpty) {
      _lastError = '节点名称不能为空';
      return false;
    }
    if (!_isValidDownloadURL(node.downloadURL)) {
      _lastError = '下载地址必须是 http 或 https';
      return false;
    }
    if (allNodes.any((n) => n.id == node.id)) {
      _lastError = '节点 ID 已存在';
      return false;
    }
    _customNodes.add(node.copyWith(name: trimmed, builtin: false));
    _saveCustom();
    _lastError = null;
    notifyListeners();
    return true;
  }

  void removeCustom(String id) {
    _customNodes.removeWhere((n) => n.id == id && !n.builtin);
    _saveCustom();
    notifyListeners();
  }

  void removeAllCustom() {
    _customNodes.clear();
    _saveCustom();
    notifyListeners();
  }

  static bool _isValidDownloadURL(String raw) {
    final uri = Uri.tryParse(raw.replaceAll('{bytes}', '0'));
    if (uri == null) return false;
    final scheme = uri.scheme.toLowerCase();
    return (scheme == 'http' || scheme == 'https') && uri.host.isNotEmpty;
  }

  /// 导入 JSON 数组，返回成功条数。整批校验：不合法的条目跳过，全不合法则报错。
  int importJsonString(String text) {
    dynamic decoded;
    try {
      decoded = jsonDecode(text);
    } catch (e) {
      throw NodeImportException('JSON 格式不正确：$e');
    }
    if (decoded is! List) {
      throw const NodeImportException('JSON 格式不正确：顶层应为数组');
    }
    if (decoded.isEmpty) {
      throw const NodeImportException('文件里没有节点');
    }

    final accepted = <SpeedNode>[];
    for (final raw in decoded) {
      if (raw is! Map) continue;
      var n = SpeedNode.fromJson(Map<String, dynamic>.from(raw));
      final name = n.name.trim();
      if (name.isEmpty) continue;
      if (!_isValidDownloadURL(n.downloadURL)) continue;
      if (n.id.isEmpty) {
        n = n.copyWith(id: 'custom-${newUuid().substring(0, 8)}');
      }
      if (allNodes.any((x) => x.id == n.id) || accepted.any((x) => x.id == n.id)) {
        continue;
      }
      if (n.latencyURL.isEmpty) n = n.copyWith(latencyURL: n.downloadURL);
      n = n.copyWith(name: name, builtin: false);
      accepted.add(n);
    }
    if (accepted.isEmpty) {
      throw const NodeImportException('没有可用的节点，请检查 name 与 downloadURL');
    }
    _customNodes.addAll(accepted);
    _saveCustom();
    notifyListeners();
    return accepted.length;
  }

  String exportJsonString() {
    const encoder = JsonEncoder.withIndent('  ');
    return encoder.convert(_customNodes.map((e) => e.toJson()).toList());
  }

  // MARK: - 运营商节点

  /// 拉取一次 Ookla 公共列表。失败不清空旧缓存，避免一次网络抖动把节点全弄丢。
  Future<void> refreshCarriers() async {
    if (_carrierLoading) return;
    _carrierLoading = true;
    _carrierError = null;
    notifyListeners();
    try {
      final servers = await OoklaList.fetchNearest();
      final seen = <String>{};
      final nodes = <SpeedNode>[];
      for (final s in servers) {
        final n = s.toNode();
        if (n == null) continue;
        if (seen.add(n.id)) nodes.add(n);
      }
      nodes.sort((a, b) => a.name.compareTo(b.name));
      if (nodes.isEmpty) {
        _carrierError = '列表已返回，但没有解析出可用节点。接口字段可能变了。';
        return;
      }
      _carrierNodes
        ..clear()
        ..addAll(nodes.take(40));
      _carrierUpdatedAt = DateTime.now();
      _saveCarriers();
    } catch (e) {
      _carrierError = '拉取失败：$e。可直接用自定义节点手动添加。';
    } finally {
      _carrierLoading = false;
      notifyListeners();
    }
  }

  void clearCarriers() {
    _carrierNodes.clear();
    _carrierUpdatedAt = null;
    _carrierError = null;
    _saveCarriers();
    notifyListeners();
  }

  bool get carriersStale {
    final t = _carrierUpdatedAt;
    if (t == null) return true;
    return DateTime.now().difference(t).inDays > 7;
  }
}
