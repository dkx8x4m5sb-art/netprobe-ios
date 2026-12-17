import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/date_format.dart';
import '../../core/history_store.dart';
import '../../core/metrics.dart';
import '../../core/models.dart';
import '../../core/store.dart';
import 'sparkline.dart';

/// 单次测试结果详情：大号读数 + 曲线 + 吞吐 / UDP / 时延 / 节点 / 运行环境 + 导出。
class ResultDetail extends StatelessWidget {
  const ResultDetail({super.key, required this.result, this.history});

  final RunResult result;
  final HistoryStore? history;

  HistoryStore get _store => history ?? historyStore;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final sm = result.summary;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // headline
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (result.nodeName != null)
              Text(
                result.nodeName!,
                style: text.titleSmall?.copyWith(fontWeight: FontWeight.w600),
              ),
            const SizedBox(height: 2),
            Text(
              formatDateTime(result.createdAt),
              style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 6),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  MetricFormat.mbpsValue(sm.steadyBps),
                  style: text.displaySmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [ui.FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  MetricFormat.mbpsUnit(sm.steadyBps),
                  style: text.titleMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              result.measuredAtReceiver ? '接收端统计，可信口径' : '发送端统计，含未上链路的缓冲',
              style: text.bodySmall?.copyWith(
                color: result.measuredAtReceiver
                    ? scheme.onSurfaceVariant
                    : Colors.orange,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 130,
          child: Sparkline(samples: result.samples),
        ),
        const SizedBox(height: 18),

        _Section(
          title: '吞吐',
          child: StatGrid(cells: [
            StatCell(
                title: '平均', value: MetricFormat.mbps(sm.avgBps), accent: true),
            StatCell(title: '中位', value: MetricFormat.mbps(sm.medianBps)),
            StatCell(title: 'P95', value: MetricFormat.mbps(sm.p95Bps)),
            StatCell(title: '峰值', value: MetricFormat.mbps(sm.peakBps)),
            StatCell(title: '稳态', value: MetricFormat.mbps(sm.steadyBps)),
            StatCell(title: '总字节', value: MetricFormat.bytes(result.totalBytes)),
          ]),
        ),

        if (result.udp != null) ...[
          const SizedBox(height: 14),
          _Section(
            title: 'UDP 质量',
            child: StatGrid(cells: [
              StatCell(
                title: '丢包率',
                value: MetricFormat.percent(result.udp!.lossPercent),
                accent: result.udp!.lossPercent > 1,
              ),
              StatCell(title: '抖动', value: MetricFormat.ms(result.udp!.jitterMs)),
              StatCell(
                  title: '收/应到',
                  value: '${result.udp!.received}/${result.udp!.expected}'),
            ]),
          ),
        ],

        if (result.rtt != null) ...[
          const SizedBox(height: 14),
          _Section(
            title: '时延',
            child: StatGrid(cells: [
              StatCell(
                  title: 'P50',
                  value: MetricFormat.ms(result.rtt!.p50Ms),
                  accent: true),
              StatCell(title: 'P95', value: MetricFormat.ms(result.rtt!.p95Ms)),
              StatCell(
                title: '最小/最大',
                value: '${result.rtt!.minMs.toStringAsFixed(1)}/'
                    '${result.rtt!.maxMs.toStringAsFixed(1)}',
              ),
            ]),
          ),
        ],

        if (result.isOutbound) ...[
          const SizedBox(height: 14),
          _Section(
            title: '节点与链路',
            child: Column(
              children: [
                _InfoRow(label: '节点', value: result.nodeName ?? '—'),
                const SizedBox(height: 8),
                _InfoRow(label: '运营方', value: result.nodeCarrier ?? '—'),
                if (result.connectMs != null) ...[
                  const SizedBox(height: 8),
                  _InfoRow(label: '建连', value: MetricFormat.ms(result.connectMs!)),
                ],
                if (result.probeLossPercent != null) ...[
                  const SizedBox(height: 8),
                  _InfoRow(
                    label: '探测失败',
                    value: MetricFormat.percent(result.probeLossPercent!),
                  ),
                ],
              ],
            ),
          ),
        ],

        const SizedBox(height: 14),
        _Section(
          title: '运行环境',
          child: Column(
            children: [
              _InfoRow(
                label: '模式',
                value: '${result.config.mode.short} · '
                    '${result.config.transport.title} · '
                    '${result.config.effectiveDirection.title}',
              ),
              const SizedBox(height: 8),
              _InfoRow(
                label: '参数',
                value: '${result.config.streams} 流 · '
                    '${MetricFormat.bytes(result.config.blockSize)} · '
                    '${result.config.durationSeconds.round()} s',
              ),
              const SizedBox(height: 8),
              _InfoRow(
                label: 'CPU 占用',
                value: '${result.cpuPercent.toStringAsFixed(0)}%（单核为 100%）',
              ),
              const SizedBox(height: 8),
              _InfoRow(
                label: '设备',
                value: '${result.deviceModel} · ${result.osVersion}',
              ),
              const SizedBox(height: 8),
              _InfoRow(
                label: '热状态',
                value: result.thermalState == '未知'
                    ? '未知（未采集）'
                    : result.thermalState,
              ),
              if (result.note != null) ...[
                const SizedBox(height: 8),
                _InfoRow(label: '口径', value: result.note!),
              ],
            ],
          ),
        ),

        const SizedBox(height: 18),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _share(context, json: true),
                icon: const Icon(Icons.ios_share, size: 18),
                label: const Text('JSON'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _share(context, json: false),
                icon: const Icon(Icons.table_chart_outlined, size: 18),
                label: const Text('CSV'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _share(BuildContext context, {required bool json}) async {
    final file = json ? _store.exportJson(result) : _store.exportCsv(result);
    if (file == null) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('导出失败')));
      }
      return;
    }
    await Share.shareXFiles([XFile(file.path)], text: 'NetProbe 测试结果');
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 68,
          child: Text(
            label,
            style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ),
        Expanded(
          child: Text(value, style: text.bodySmall),
        ),
      ],
    );
  }
}
