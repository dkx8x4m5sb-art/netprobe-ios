import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/metrics.dart';
import '../../core/models.dart';
import '../../core/probe_engine.dart';
import '../../core/reading_value.dart';
import '../../core/speed_node.dart';
import '../../core/store.dart';
import '../widgets/dial_backdrop.dart';
import '../widgets/result_view.dart';
import '../widgets/rolling_number.dart';
import '../widgets/sparkline.dart';

/// 测速页：全屏，实时读数 / 结果 / 失败三种状态。
class RunPage extends StatefulWidget {
  const RunPage({super.key, required this.config, this.node});

  final TestConfig config;
  final SpeedNode? node;

  @override
  State<RunPage> createState() => _RunPageState();
}

class _RunPageState extends State<RunPage> {
  final ProbeEngine _engine = ProbeEngine();
  bool _saved = false;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    _engine.addListener(_onEngine);
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  void _onEngine() {
    if (!mounted) return;
    // 结束后自动存历史
    if (_engine.phase == ProbePhase.finished &&
        !_saved &&
        _engine.result != null) {
      _saved = true;
      historyStore.add(_engine.result!);
    }
    setState(() {});
  }

  Future<void> _start() async {
    if (_started) return;
    _started = true;
    await _engine.start(widget.config, node: widget.node);
  }

  @override
  void dispose() {
    _engine.removeListener(_onEngine);
    _engine.cancel();
    _engine.dispose();
    super.dispose();
  }

  void _close() {
    _engine.cancel();
    Navigator.of(context).pop();
  }

  String get _title {
    switch (_engine.phase) {
      case ProbePhase.finished:
        return '测试结果';
      case ProbePhase.failed:
        return '测试失败';
      default:
        if (widget.config.mode.isOutbound) {
          return widget.node?.name ?? '外网测速';
        }
        return '${widget.config.mode.short} · ${widget.config.transport.title}';
    }
  }

  @override
  Widget build(BuildContext context) {
    final phase = _engine.phase;
    final result = _engine.result;

    return Scaffold(
      appBar: AppBar(
        title: Text(_title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            onPressed: _close,
            icon: const Icon(Icons.close),
            tooltip: '关闭',
          ),
        ],
      ),
      body: phase == ProbePhase.finished && result != null
          ? _FinishedBody(result: result, onDone: _close)
          : phase == ProbePhase.failed
              ? _FailureBody(
                  message: _engine.errorText ?? '未知错误', onClose: _close)
              : _LiveBody(
                  engine: _engine,
                  config: widget.config,
                ),
    );
  }
}

class _FinishedBody extends StatelessWidget {
  const _FinishedBody({required this.result, required this.onDone});

  final RunResult result;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: ResultDetail(result: result),
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: SizedBox(
              width: double.infinity,
              height: 48,
              child: FilledButton(
                onPressed: onDone,
                child: const Text('完成'),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _FailureBody extends StatelessWidget {
  const _FailureBody({required this.message, required this.onClose});

  final String message;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.warning_amber_rounded,
                size: 46, color: Colors.orange),
            const SizedBox(height: 16),
            Text(
              message,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 20),
            FilledButton(onPressed: onClose, child: const Text('关闭')),
          ],
        ),
      ),
    );
  }
}

class _LiveBody extends StatelessWidget {
  const _LiveBody({required this.engine, required this.config});

  final ProbeEngine engine;
  final TestConfig config;

  String get _directionTitle {
    if (!config.mode.isOutbound) return '实时吞吐';
    switch (config.effectiveDirection) {
      case Direction.download:
        return '下载';
      case Direction.upload:
        return '上传';
      case Direction.bidirectional:
        return '双向';
    }
  }

  IconData get _directionIcon {
    switch (config.effectiveDirection) {
      case Direction.download:
        return Icons.arrow_downward;
      case Direction.upload:
        return Icons.arrow_upward;
      case Direction.bidirectional:
        return Icons.swap_vert;
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final reading = ReadingValue.fromBps(engine.currentBps);
    final width = MediaQuery.of(context).size.width;
    final diameter = math.min(228.0, width * 0.62);
    final preparing = engine.phase == ProbePhase.preparing;

    final cells = <StatCell>[
      StatCell(title: '已传输', value: MetricFormat.bytes(engine.totalBytes)),
      StatCell(title: '峰值', value: MetricFormat.mbps(engine.peakBps)),
      StatCell(
          title: 'CPU', value: '${engine.cpuPercent.toStringAsFixed(0)}%'),
      StatCell(title: '并发流', value: '${config.streams}'),
      StatCell(title: '块大小', value: MetricFormat.bytes(config.blockSize)),
      if (config.transport == Transport.udp) ...[
        StatCell(
          title: '丢包',
          value: engine.liveLoss != null
              ? MetricFormat.percent(engine.liveLoss!)
              : '—',
        ),
        StatCell(
          title: '抖动',
          value: engine.liveJitter != null
              ? MetricFormat.ms(engine.liveJitter!)
              : '—',
        ),
      ] else
        StatCell(
          title: '方向',
          value: '${config.effectiveDirection.arrow} '
              '${config.effectiveDirection.title}',
        ),
    ];

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(0, 4, 0, 24),
      child: Column(
        children: [
          SizedBox(
            width: diameter,
            height: diameter,
            child: Stack(
              alignment: Alignment.center,
              children: [
                DialBackdrop(
                  active: engine.phase == ProbePhase.running,
                  diameter: diameter,
                ),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _directionTitle,
                      style: text.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    if (preparing)
                      SizedBox(
                        width: 148,
                        height: 62,
                        child: Center(
                          child: Text(
                            '—',
                            style: TextStyle(
                              fontSize: 50,
                              fontWeight: FontWeight.w700,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      )
                    else
                      RollingNumber(reading: reading, size: 50, maxWidth: 148),
                    const SizedBox(height: 2),
                    Text(
                      reading.unit,
                      style: text.titleSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: scheme.primary.withValues(alpha: 0.40),
                          width: 1.4,
                        ),
                      ),
                      child: Icon(_directionIcon, size: 15, color: scheme.primary),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 18,
            child: preparing
                ? Text(
                    engine.statusText,
                    style: text.bodySmall
                        ?.copyWith(color: scheme.onSurfaceVariant),
                  )
                : engine.liveIsSenderSide
                    ? Text(
                        '发送侧参考值，最终结果以对端统计为准',
                        style: text.bodySmall?.copyWith(color: Colors.orange),
                      )
                    : const SizedBox.shrink(),
          ),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SizedBox(
              height: 112,
              child: Sparkline(samples: engine.samples),
            ),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: LinearProgressIndicator(
              value: engine.progress.clamp(0.0, 1.0),
              minHeight: 4,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
            child: Row(
              children: [
                Text(MetricFormat.seconds(engine.elapsed),
                    style: text.bodySmall
                        ?.copyWith(color: scheme.onSurfaceVariant)),
                const Spacer(),
                Text(MetricFormat.seconds(config.durationSeconds),
                    style: text.bodySmall
                        ?.copyWith(color: scheme.onSurfaceVariant)),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
            child: StatGrid(cells: cells),
          ),
          const SizedBox(height: 22),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: SizedBox(
              width: double.infinity,
              height: 46,
              child: FilledButton.tonalIcon(
                onPressed: engine.cancel,
                style: FilledButton.styleFrom(
                  foregroundColor: scheme.error,
                  backgroundColor: scheme.errorContainer.withValues(alpha: 0.5),
                ),
                icon: const Icon(Icons.stop_rounded, size: 20),
                label: Text(preparing ? '取消' : '停止'),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
