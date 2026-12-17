import 'package:flutter/material.dart';

import '../../core/metrics.dart';
import '../../core/node_selector.dart';
import '../../core/speed_node.dart';
import '../../core/store.dart';

/// 节点选择页：自动选点开关、延迟排序、按区域分组的完整节点列表。
class NodePickerPage extends StatefulWidget {
  const NodePickerPage({
    super.key,
    required this.selectedID,
    required this.autoSelect,
    required this.onAutoChanged,
    required this.onSelected,
  });

  final String? selectedID;
  final bool autoSelect;
  final ValueChanged<bool> onAutoChanged;
  final ValueChanged<SpeedNode> onSelected;

  @override
  State<NodePickerPage> createState() => _NodePickerPageState();
}

class _NodePickerPageState extends State<NodePickerPage> {
  late bool _auto = widget.autoSelect;
  late String? _selectedID = widget.selectedID;
  List<NodeRanking> _ranking = [];
  bool _testing = false;

  double? _latencyFor(String id) {
    for (final r in _ranking) {
      if (r.node.id == id) return r.latencyMs;
    }
    return null;
  }

  Future<void> _runRanking() async {
    setState(() => _testing = true);
    final result =
        await NodeSelector.rank(nodeCatalog.allNodes, needUpload: false);
    if (!mounted) return;
    setState(() {
      _testing = false;
      _ranking = result;
    });
    if (result.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('所有节点都没有响应。请检查网络，或换一批节点再试。'),
      ));
    }
  }

  void _pick(SpeedNode node) {
    setState(() {
      _auto = false;
      _selectedID = node.id;
    });
    widget.onAutoChanged(false);
    widget.onSelected(node);
  }

  Color _latencyColor(double ms) {
    if (ms < 80) return Colors.green;
    if (ms < 200) return Colors.orange;
    return Colors.red;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final muted = text.bodySmall?.copyWith(color: scheme.onSurfaceVariant);

    return Scaffold(
      appBar: AppBar(
        title: const Text('测速节点'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('完成'),
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: nodeCatalog,
        builder: (context, _) {
          final groups = nodeCatalog.grouped;
          return ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              SwitchListTile(
                title: const Text('自动选择最优节点'),
                value: _auto,
                onChanged: (v) {
                  setState(() => _auto = v);
                  widget.onAutoChanged(v);
                },
              ),
              ListTile(
                leading: const Icon(Icons.wifi_find),
                title: const Text('测试全部节点延迟'),
                trailing: _testing
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : (_ranking.isNotEmpty
                        ? Text(MetricFormat.ms(_ranking.first.latencyMs),
                            style: muted)
                        : null),
                onTap: _testing ? null : _runRanking,
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Text(
                  '这里只做一次轻量探测（每个节点一个 1 字节请求），用来排序，不产生流量消耗。自动模式下每次开始测速都会重新探测。',
                  style: muted,
                ),
              ),
              if (_ranking.isNotEmpty) ...[
                _header(context, '延迟排序'),
                for (var i = 0; i < _ranking.length; i++)
                  _nodeRow(
                    context,
                    _ranking[i].node,
                    latency: _ranking[i].latencyMs,
                    rank: i + 1,
                  ),
              ],
              for (final g in groups) ...[
                _header(context, '${g.region.title} · ${g.nodes.length}'),
                for (final n in g.nodes)
                  _nodeRow(context, n, latency: _latencyFor(n.id)),
                if (g.region == NodeRegion.carrier)
                  _footer(
                      context,
                      '来自 Ookla 公共列表，由第三方运营，质量参差，只适合横向比较。'
                      '可在「设置 → 运营商节点」刷新或清空。')
                else if (g.region == NodeRegion.custom && g.nodes.isEmpty)
                  _footer(context,
                      '还没有自定义节点。到「设置 → 节点管理」里添加，或导入 JSON。'),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _header(BuildContext context, String title) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 6),
      child: Text(
        title,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: scheme.primary,
              fontWeight: FontWeight.w600,
            ),
      ),
    );
  }

  Widget _footer(BuildContext context, String s) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Text(
        s,
        style: Theme.of(context)
            .textTheme
            .bodySmall
            ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    );
  }

  Widget _nodeRow(
    BuildContext context,
    SpeedNode node, {
    double? latency,
    int? rank,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final selected = !_auto && _selectedID == node.id;
    return ListTile(
      dense: true,
      onTap: () => _pick(node),
      leading: rank != null
          ? SizedBox(
              width: 22,
              child: Text('$rank',
                  textAlign: TextAlign.right,
                  style: text.bodySmall
                      ?.copyWith(color: scheme.onSurfaceVariant)),
            )
          : null,
      title: Row(
        children: [
          Flexible(
            child: Text(node.name,
                maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          if (node.supportsUpload) ...[
            const SizedBox(width: 6),
            Text(
              '↑↓',
              style: text.labelSmall?.copyWith(
                color: Colors.green,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ],
      ),
      subtitle: Text(
        latency != null
            ? '${node.carrier} · ${MetricFormat.ms(latency)}'
            : (node.note != null && node.note!.isNotEmpty
                ? '${node.carrier} · ${node.note}'
                : node.carrier),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (latency != null)
            Text(
              latency.toStringAsFixed(0),
              style: text.bodySmall?.copyWith(color: _latencyColor(latency)),
            ),
          if (selected) ...[
            const SizedBox(width: 8),
            Icon(Icons.check, size: 20, color: scheme.primary),
          ],
        ],
      ),
    );
  }
}
