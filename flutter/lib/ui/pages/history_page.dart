import 'package:flutter/material.dart';

import '../../core/date_format.dart';
import '../../core/metrics.dart';
import '../../core/models.dart';
import '../../core/store.dart';
import '../widgets/result_view.dart';

class HistoryPage extends StatelessWidget {
  const HistoryPage({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('历史'),
        actions: [
          ListenableBuilder(
            listenable: historyStore,
            builder: (context, _) {
              if (historyStore.items.isEmpty) return const SizedBox.shrink();
              return PopupMenuButton<String>(
                icon: const Icon(Icons.more_horiz),
                onSelected: (v) {
                  if (v == 'clear') historyStore.clear();
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'clear', child: Text('清空全部')),
                ],
              );
            },
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: historyStore,
        builder: (context, _) {
          final items = historyStore.items;
          if (items.isEmpty) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.bar_chart_rounded,
                      size: 48, color: scheme.onSurfaceVariant),
                  const SizedBox(height: 12),
                  Text('还没有测试记录',
                      style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text(
                    '完成一次测试后会自动保存在这里',
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            );
          }
          return ListView.separated(
            itemCount: items.length,
            separatorBuilder: (_, __) => const Divider(height: 1, indent: 16),
            itemBuilder: (context, i) {
              final r = items[i];
              return Dismissible(
                key: ValueKey(r.id),
                direction: DismissDirection.endToStart,
                background: Container(
                  color: scheme.error,
                  alignment: Alignment.centerRight,
                  padding: const EdgeInsets.only(right: 20),
                  child: Icon(Icons.delete_outline, color: scheme.onError),
                ),
                onDismissed: (_) => historyStore.delete(r.id),
                child: _HistoryRow(
                  result: r,
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => ResultPage(result: r),
                  )),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _HistoryRow extends StatelessWidget {
  const _HistoryRow({required this.result, required this.onTap});

  final RunResult result;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final r = result;
    final loss = r.udp?.lossPercent;

    return ListTile(
      onTap: onTap,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      title: Row(
        children: [
          Text(r.isOutbound ? '外网' : r.config.mode.short,
              style: text.bodySmall?.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(width: 6),
          Text('·', style: text.bodySmall?.copyWith(color: scheme.outline)),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              r.isOutbound ? (r.nodeName ?? '—') : r.config.transport.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
          const SizedBox(width: 6),
          Text(r.config.effectiveDirection.arrow,
              style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
        ],
      ),
      subtitle: Text(
        formatDateShort(r.createdAt),
        style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
      ),
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            MetricFormat.mbps(r.summary.steadyBps),
            style: text.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
              fontFeatures: const [],
            ),
          ),
          if (loss != null && loss > 0)
            Text(
              '丢包 ${MetricFormat.percent(loss)}',
              style: text.bodySmall?.copyWith(color: Colors.orange, fontSize: 11),
            ),
        ],
      ),
    );
  }
}

class ResultPage extends StatelessWidget {
  const ResultPage({super.key, required this.result});

  final RunResult result;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('记录详情')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: ResultDetail(result: result),
      ),
    );
  }
}
