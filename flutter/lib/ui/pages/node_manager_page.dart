import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../core/speed_node.dart';
import '../../core/store.dart';

/// 自定义节点列表 + 清空 / 删除；下方附带内置节点只读列表。
class NodeManagerPage extends StatelessWidget {
  const NodeManagerPage({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final muted = Theme.of(context)
        .textTheme
        .bodySmall
        ?.copyWith(color: scheme.onSurfaceVariant);

    return Scaffold(
      appBar: AppBar(title: const Text('节点列表')),
      body: ListenableBuilder(
        listenable: nodeCatalog,
        builder: (context, _) {
          final custom = nodeCatalog.customNodes;
          final groups = nodeCatalog.grouped
              .where((g) => g.region != NodeRegion.custom)
              .toList();
          return ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              if (custom.isEmpty) ...[
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text('还没有自定义节点。', style: muted),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Text(
                    '在上一页点「添加节点」，或从 JSON 导入。模板可以在 docs/NODES.md 里找到。',
                    style: muted,
                  ),
                ),
              ] else ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
                  child: Text('自定义',
                      style: Theme.of(context)
                          .textTheme
                          .labelLarge
                          ?.copyWith(color: scheme.primary)),
                ),
                for (final n in custom)
                  Dismissible(
                    key: ValueKey(n.id),
                    direction: DismissDirection.endToStart,
                    background: Container(
                      color: scheme.error,
                      alignment: Alignment.centerRight,
                      padding: const EdgeInsets.only(right: 20),
                      child: Icon(Icons.delete_outline, color: scheme.onError),
                    ),
                    onDismissed: (_) => nodeCatalog.removeCustom(n.id),
                    child: ListTile(
                      title: Text(n.name),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${n.carrier} · ${n.region.title}'),
                          Text(
                            n.downloadURL,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: muted,
                          ),
                        ],
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      style: TextButton.styleFrom(foregroundColor: scheme.error),
                      onPressed: () => nodeCatalog.removeAllCustom(),
                      icon: const Icon(Icons.delete_sweep_outlined),
                      label: const Text('清空全部自定义节点'),
                    ),
                  ),
                ),
              ],
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 18, 16, 6),
                child: Text('内置',
                    style: Theme.of(context)
                        .textTheme
                        .labelLarge
                        ?.copyWith(color: scheme.primary)),
              ),
              for (final g in groups)
                for (final n in g.nodes)
                  ListTile(
                    dense: true,
                    title: Text(n.name),
                    subtitle: Text('${n.carrier} · ${n.region.title}'),
                  ),
            ],
          );
        },
      ),
    );
  }
}

/// 添加自定义节点。
class AddNodePage extends StatefulWidget {
  const AddNodePage({super.key});

  @override
  State<AddNodePage> createState() => _AddNodePageState();
}

class _AddNodePageState extends State<AddNodePage> {
  final _name = TextEditingController();
  final _carrier = TextEditingController();
  final _downloadURL = TextEditingController();
  final _uploadURL = TextEditingController();
  final _latencyURL = TextEditingController();
  final _note = TextEditingController();
  NodeRegion _region = NodeRegion.custom;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _carrier.dispose();
    _downloadURL.dispose();
    _uploadURL.dispose();
    _latencyURL.dispose();
    _note.dispose();
    super.dispose();
  }

  void _save() {
    final download = _downloadURL.text.trim();
    final node = SpeedNode(
      id: 'custom-${newUuid().substring(0, 8)}',
      name: _name.text.trim(),
      region: _region,
      carrier: _carrier.text.trim().isEmpty ? '自定义' : _carrier.text.trim(),
      downloadURL: download,
      uploadURL:
          _uploadURL.text.trim().isEmpty ? null : _uploadURL.text.trim(),
      latencyURL: _latencyURL.text.trim().isEmpty
          ? download
          : _latencyURL.text.trim(),
      note: _note.text.trim().isEmpty ? null : _note.text.trim(),
      builtin: false,
    );
    if (nodeCatalog.addCustom(node)) {
      Navigator.of(context).pop(true);
    } else {
      setState(() => _error = nodeCatalog.lastError ?? '保存失败');
    }
  }

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context)
        .textTheme
        .bodySmall
        ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);
    return Scaffold(
      appBar: AppBar(
        title: const Text('添加节点'),
        actions: [
          TextButton(onPressed: _save, child: const Text('保存')),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _name,
            decoration: const InputDecoration(
              labelText: '名称，例如「家里宽带」',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _carrier,
            decoration: const InputDecoration(
              labelText: '运营方，例如「中国电信」',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<NodeRegion>(
            value: _region,
            decoration: const InputDecoration(
              labelText: '区域',
              border: OutlineInputBorder(),
            ),
            items: [
              for (final r in NodeRegion.values)
                DropdownMenuItem(value: r, child: Text(r.title)),
            ],
            onChanged: (v) {
              if (v != null) setState(() => _region = v);
            },
          ),
          const SizedBox(height: 18),
          Text('端点',
              style: Theme.of(context)
                  .textTheme
                  .labelLarge
                  ?.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          TextField(
            controller: _downloadURL,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: '下载地址',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _uploadURL,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: '上传地址（可留空）',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _latencyURL,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: '延迟探测地址（留空则用下载地址）',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '下载地址可以带 {bytes} 占位符；不带时改用 Range 请求，读满 16 MB 断开，所以任意大文件都能用。',
            style: muted,
          ),
          const SizedBox(height: 18),
          TextField(
            controller: _note,
            decoration: const InputDecoration(
              labelText: '备注（可选）',
              border: OutlineInputBorder(),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 14),
            Text(
              _error!,
              style: TextStyle(
                  color: Theme.of(context).colorScheme.error, fontSize: 13),
            ),
          ],
        ],
      ),
    );
  }
}
