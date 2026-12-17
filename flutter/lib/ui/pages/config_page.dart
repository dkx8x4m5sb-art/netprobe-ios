import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../core/node_selector.dart';
import '../../core/speed_node.dart';
import '../../core/store.dart';
import 'legacy_test_page.dart';
import 'node_picker_page.dart';
import 'run_page.dart';

/// 主界面：外网测速。
/// 局域网与回环收进二级页面，作为对照手段而不是主角。
class ConfigPage extends StatefulWidget {
  const ConfigPage({super.key});

  @override
  State<ConfigPage> createState() => _ConfigPageState();
}

class _ConfigPageState extends State<ConfigPage> {
  final TestConfig _config = TestConfig();
  bool _preparing = false;

  SpeedNode? get _selectedNode {
    final id = _config.nodeID;
    if (id != null) {
      final n = nodeCatalog.nodeById(id);
      if (n != null) return n;
    }
    return nodeCatalog.defaultNode;
  }

  Future<void> _openPicker() async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => NodePickerPage(
        selectedID: _config.nodeID,
        autoSelect: _config.autoSelectNode,
        onAutoChanged: (v) => setState(() => _config.autoSelectNode = v),
        onSelected: (n) => setState(() {
          _config.autoSelectNode = false;
          _config.nodeID = n.id;
        }),
      ),
    ));
  }

  Future<void> _startRun() async {
    var cfg = _config.copyWith(mode: TestMode.outbound);
    setState(() => _preparing = true);

    final needUpload = cfg.effectiveDirection != Direction.download;
    SpeedNode? node;
    if (cfg.autoSelectNode) {
      node = await NodeSelector.best(nodeCatalog.allNodes,
          needUpload: needUpload);
    } else if (cfg.nodeID != null) {
      node = nodeCatalog.nodeById(cfg.nodeID);
    }
    if (node == null) {
      for (final n in nodeCatalog.allNodes) {
        if (!needUpload || n.supportsUpload) {
          node = n;
          break;
        }
      }
    }

    if (!mounted) return;
    setState(() => _preparing = false);
    if (node == null) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('无法开始'),
          content: Text(needUpload
              ? '没有支持上行测试的节点。请选择 Cloudflare，或在设置里添加带上传端点的自定义节点。'
              : '没有可用的节点。请检查网络，或在设置里添加自定义节点。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('好'),
            ),
          ],
        ),
      );
      return;
    }

    cfg = cfg.copyWith(nodeID: node.id);
    final picked = node;
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => RunPage(config: cfg, node: picked),
    ));
  }

  String get _nodeSubtitle {
    if (_config.autoSelectNode) {
      return '共 ${nodeCatalog.allNodes.length} 个节点 · 按延迟择优';
    }
    final n = _selectedNode;
    if (n == null) return '点此选择节点';
    return '${n.carrier} · ${n.region.title}';
  }

  String get _directionNote {
    switch (_config.direction) {
      case Direction.download:
        return '从节点下载。字节数由本机统计，口径最可信。';
      case Direction.upload:
        return '向节点上传。只有提供上传端点的节点支持（内置里是 Cloudflare）。';
      case Direction.bidirectional:
        return '两个方向同时打流，总吞吐为两者之和，单向上限会因此降低。';
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final muted = text.bodySmall?.copyWith(color: scheme.onSurfaceVariant);
    final selected = _selectedNode;

    return Scaffold(
      appBar: AppBar(title: const Text('NetProbe')),
      body: Stack(
        children: [
          ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              _SectionLabel('测速节点'),
              Card(
                margin: EdgeInsets.zero,
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: _openPicker,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      _config.autoSelectNode
                                          ? '自动选择最优节点'
                                          : (selected?.name ?? '未选择'),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: text.bodyLarge?.copyWith(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  if (!_config.autoSelectNode &&
                                      selected != null &&
                                      !selected.supportsUpload) ...[
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 6, vertical: 1),
                                      decoration: BoxDecoration(
                                        color: Colors.orange
                                            .withValues(alpha: 0.15),
                                        borderRadius:
                                            BorderRadius.circular(999),
                                      ),
                                      child: Text(
                                        '仅下行',
                                        style: text.labelSmall
                                            ?.copyWith(color: Colors.orange),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(_nodeSubtitle, style: muted),
                            ],
                          ),
                        ),
                        Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
                      ],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 6, 4, 16),
                child: Text(
                  '自动模式会在开始时并发探测各节点延迟，挑最快的一个；手动选中某个节点后不再自动切换。上行测试只会选支持上传的节点。',
                  style: muted,
                ),
              ),

              _SectionLabel('测试方向'),
              Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SegmentedButton<Direction>(
                        segments: [
                          for (final d in Direction.values)
                            ButtonSegment(
                              value: d,
                              label: Text('${d.arrow} ${d.title}'),
                            ),
                        ],
                        selected: {_config.direction},
                        onSelectionChanged: (s) => setState(
                            () => _config.direction = s.first),
                      ),
                      const SizedBox(height: 10),
                      Text(_directionNote, style: muted),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),

              _SectionLabel('参数'),
              Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
                  child: Column(
                    children: [
                      _SliderRow(
                        label: '时长',
                        valueText: '${_config.durationSeconds.round()} s',
                        value: _config.durationSeconds.roundToDouble(),
                        min: 5,
                        max: 60,
                        divisions: 11,
                        onChanged: (v) => setState(() =>
                            _config.durationSeconds = v.roundToDouble()),
                      ),
                      _SliderRow(
                        label: '并发连接',
                        valueText: '${_config.streams}',
                        value: _config.streams.toDouble(),
                        min: 1,
                        max: 8,
                        divisions: 7,
                        onChanged: (v) =>
                            setState(() => _config.streams = v.round()),
                      ),
                      _SliderRow(
                        label: '预热',
                        valueText: '${_config.warmupSeconds.round()} s',
                        value: _config.warmupSeconds,
                        min: 0,
                        max: 10,
                        divisions: 10,
                        onChanged: (v) =>
                            setState(() => _config.warmupSeconds = v.roundToDouble()),
                      ),
                      const Divider(height: 8),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: [
                            const Text('读数刷新'),
                            const Spacer(),
                            DropdownButton<int>(
                              value: _config.displayIntervalMs,
                              underline: const SizedBox.shrink(),
                              items: const [
                                DropdownMenuItem(value: 100, child: Text('100 ms')),
                                DropdownMenuItem(value: 250, child: Text('250 ms')),
                                DropdownMenuItem(value: 500, child: Text('500 ms')),
                                DropdownMenuItem(value: 1000, child: Text('1 s')),
                              ],
                              onChanged: (v) {
                                if (v != null) {
                                  setState(() => _config.displayIntervalMs = v);
                                }
                              },
                            ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(0, 0, 0, 10),
                        child: Text(
                          '读数刷新只影响实时数字与曲线的推送频率，采样与统计仍按 100 ms 进行。数字变化太快时滚动动画会互相打断，看起来就是一片糊影。',
                          style: muted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),

              Card(
                margin: EdgeInsets.zero,
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  leading: const Icon(Icons.build_outlined),
                  title: const Text('局域网与回环测速'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => const LegacyTestPage(),
                  )),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 6, 4, 18),
                child: Text(
                  '回环测的是本机协议栈上限，只作基线；局域网需要另一台设备运行对端脚本。这两项都不反映宽带能力。',
                  style: muted,
                ),
              ),

              SizedBox(
                height: 52,
                child: FilledButton.icon(
                  onPressed: _preparing ? null : _startRun,
                  icon: const Icon(Icons.bolt),
                  label: const Text(
                    '开始测速',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ],
          ),
          if (_preparing)
            Positioned.fill(
              child: ColoredBox(
                color: Colors.black.withValues(alpha: 0.18),
                child: Center(
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 26, vertical: 20),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const CircularProgressIndicator(),
                          const SizedBox(height: 12),
                          Text('正在探测节点延迟…', style: muted),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelLarge?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
      ),
    );
  }
}

class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.label,
    required this.valueText,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
  });

  final String label;
  final String valueText;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(label),
            const Spacer(),
            Text(valueText,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontFeatures: const [],
                    )),
          ],
        ),
        Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          divisions: divisions,
          onChanged: onChanged,
        ),
      ],
    );
  }
}
