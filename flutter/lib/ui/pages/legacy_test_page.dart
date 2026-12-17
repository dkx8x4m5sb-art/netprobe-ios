import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/metrics.dart';
import '../../core/models.dart';
import 'run_page.dart';

/// 局域网与回环测速（附属功能）。
class LegacyTestPage extends StatefulWidget {
  const LegacyTestPage({super.key});

  @override
  State<LegacyTestPage> createState() => _LegacyTestPageState();
}

class _LegacyTestPageState extends State<LegacyTestPage> {
  final TestConfig _config = TestConfig(mode: TestMode.loopback);
  late final TextEditingController _hostController =
      TextEditingController(text: _config.host);
  late final TextEditingController _portController =
      TextEditingController(text: '${_config.port}');

  static const List<TestMode> _modes = [
    TestMode.loopback,
    TestMode.lanClient,
    TestMode.lanServer,
  ];

  @override
  void dispose() {
    _hostController.dispose();
    _portController.dispose();
    super.dispose();
  }

  String get _directionNote {
    if (_config.transport == Transport.udp) {
      return 'UDP 仅支持单向上行或下行：双向同时打流时，丢包无法归因到某一方向。';
    }
    switch (_config.direction) {
      case Direction.download:
        return '对端发、本机收。本机统计到的就是真正落地的字节。';
      case Direction.upload:
        return '本机发、对端收。最终数字由对端回传，本机曲线仅为发送侧参考。';
      case Direction.bidirectional:
        return '双向同时打流，总吞吐为两个方向之和。';
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final muted = text.bodySmall?.copyWith(color: scheme.onSurfaceVariant);

    return Scaffold(
      appBar: AppBar(title: const Text('局域网与回环')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          _SectionLabel('测试模式'),
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final m in _modes)
                        ChoiceChip(
                          label: Text(m.title),
                          selected: _config.mode == m,
                          onSelected: (_) =>
                              setState(() => _config.mode = m),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(_config.mode.detail, style: muted),
                ],
              ),
            ),
          ),
          const SizedBox(height: 18),

          if (_config.mode.isLAN) ...[
            _SectionLabel('对端'),
            Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 6, 14, 12),
                child: Column(
                  children: [
                    TextField(
                      controller: _hostController,
                      keyboardType: TextInputType.url,
                      autocorrect: false,
                      decoration: const InputDecoration(
                        labelText: '对端地址',
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (v) => _config.host = v.trim(),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _portController,
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                      ],
                      decoration: const InputDecoration(
                        labelText: '端口',
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (v) {
                        final p = int.tryParse(v) ?? 5201;
                        _config.port = p.clamp(1, 65535);
                      },
                    ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        _config.mode == TestMode.lanServer
                            ? '本机监听该端口，请让对端在 60 秒内连入。若对端用 peer_server.py，请反过来在手机上点开始，再执行 --connect 参数指向本机。'
                            : '对端可运行仓库内 tools/peer_server.py，或另一台设备切到「LAN 服务端」模式。',
                        style: muted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 18),
          ],

          _SectionLabel('传输'),
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SegmentedButton<Transport>(
                    segments: [
                      for (final t in Transport.values)
                        ButtonSegment(value: t, label: Text(t.title)),
                    ],
                    selected: {_config.transport},
                    onSelectionChanged: (s) =>
                        setState(() => _config.transport = s.first),
                  ),
                  const SizedBox(height: 10),
                  SegmentedButton<Direction>(
                    segments: [
                      for (final d in Direction.values)
                        ButtonSegment(
                          value: d,
                          label: Text('${d.arrow} ${d.title}'),
                        ),
                    ],
                    selected: {_config.direction},
                    onSelectionChanged: _config.transport == Transport.udp
                        ? null
                        : (s) => setState(() => _config.direction = s.first),
                  ),
                  const SizedBox(height: 10),
                  Text(_directionNote, style: muted),
                ],
              ),
            ),
          ),
          const SizedBox(height: 18),

          _SectionLabel('流量参数'),
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
              child: Column(
                children: [
                  _SliderRow(
                    label: '并发流',
                    valueText: '${_config.streams}',
                    value: _config.streams.toDouble(),
                    min: 1,
                    max: 8,
                    divisions: 7,
                    onChanged: (v) =>
                        setState(() => _config.streams = v.round()),
                  ),
                  _SliderRow(
                    label: '块大小',
                    valueText: MetricFormat.bytes(_config.blockSize),
                    value: math.log(_config.blockSize) / math.ln2,
                    min: 10,
                    max: 22,
                    divisions: 12,
                    onChanged: (v) => setState(
                        () => _config.blockSize = TestConfig.clampBlockSize(v)),
                  ),
                  _SliderRow(
                    label: '时长',
                    valueText: '${_config.durationSeconds.round()} s',
                    value: _config.durationSeconds.clamp(5, 120),
                    min: 5,
                    max: 120,
                    divisions: 23,
                    onChanged: (v) => setState(
                        () => _config.durationSeconds = v.roundToDouble()),
                  ),
                  _SliderRow(
                    label: '预热',
                    valueText: '${_config.warmupSeconds.round()} s',
                    value: _config.warmupSeconds,
                    min: 0,
                    max: 10,
                    divisions: 10,
                    onChanged: (v) => setState(
                        () => _config.warmupSeconds = v.roundToDouble()),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 18),

          if (_config.transport == Transport.udp) ...[
            _SectionLabel('UDP 参数'),
            Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(4, 4, 4, 12),
                child: Column(
                  children: [
                    SwitchListTile(
                      title: const Text('不限速打流'),
                      value: _config.udpUnlimited,
                      onChanged: (v) =>
                          setState(() => _config.udpUnlimited = v),
                    ),
                    if (!_config.udpUnlimited)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: DropdownButtonFormField<double>(
                          value: _config.udpTargetBitsPerSecond,
                          decoration: const InputDecoration(
                            labelText: '目标速率',
                            border: OutlineInputBorder(),
                          ),
                          items: const [
                            DropdownMenuItem(
                                value: 10000000, child: Text('10 Mbps')),
                            DropdownMenuItem(
                                value: 50000000, child: Text('50 Mbps')),
                            DropdownMenuItem(
                                value: 100000000, child: Text('100 Mbps')),
                            DropdownMenuItem(
                                value: 200000000, child: Text('200 Mbps')),
                            DropdownMenuItem(
                                value: 500000000, child: Text('500 Mbps')),
                            DropdownMenuItem(
                                value: 1000000000, child: Text('1 Gbps')),
                          ],
                          onChanged: (v) {
                            if (v != null) {
                              setState(() =>
                                  _config.udpTargetBitsPerSecond = v);
                            }
                          },
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
                      child: _SliderRow(
                        label: '包长',
                        valueText: '${_config.udpPacketSize} B',
                        value: _config.udpPacketSize.toDouble(),
                        min: 200,
                        max: 1400,
                        divisions: 60,
                        onChanged: (v) => setState(
                            () => _config.udpPacketSize = v.round()),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 2, 14, 0),
                      child: Text(
                        _config.udpUnlimited
                            ? '不限速会直接压满链路，丢包率反映缓冲区溢出，不代表链路质量。'
                            : '限速才能测出稳定的抖动与丢包。建议不超过链路上限的 80%。',
                        style: muted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 18),
          ],

          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              'Android 版由 Dart 运行时与系统管理 TCP 缓冲和 Nagle 算法，不开放 TCP_NODELAY / 收发缓冲的手动设置。',
              style: muted,
            ),
          ),
          const SizedBox(height: 18),

          SizedBox(
            height: 52,
            child: FilledButton.icon(
              onPressed: () {
                Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => RunPage(config: _config.copyWith(), node: null),
                ));
              },
              icon: const Icon(Icons.play_arrow_rounded),
              label: const Text(
                '开始测试',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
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
                style: Theme.of(context)
                    .textTheme
                    .bodyMedium
                    ?.copyWith(color: scheme.onSurfaceVariant)),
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
