import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../core/reading_value.dart';

/// 大号读数：数字变化时按方向上下滚动，并带轻微动态模糊。
///
/// iOS 版用的是系统 `ContentTransition.numericText`；Flutter 没有对应接口，
/// 这里用「旧值滑出 + 新值滑入」的 300 ms 动画模拟：数值变大时向上滚、变小向下滚。
/// 模糊上限压得很低，并且只在变化超过 2% 时触发，否则 10 Hz 刷新下会糊成一团。
class RollingNumber extends StatefulWidget {
  const RollingNumber({
    super.key,
    required this.reading,
    this.size = 54,
    this.maxWidth = 160,
  });

  final ReadingValue reading;
  final double size;

  /// 可用宽度，超出时自动缩字号，保证不越出圆环。
  final double maxWidth;

  @override
  State<RollingNumber> createState() => _RollingNumberState();
}

class _RollingNumberState extends State<RollingNumber>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  String _from = '';
  String _to = '';
  int _dir = 1;

  @override
  void initState() {
    super.initState();
    _to = widget.reading.text;
    _from = _to;
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    )..value = 1;
  }

  @override
  void didUpdateWidget(covariant RollingNumber oldWidget) {
    super.didUpdateWidget(oldWidget);
    final newText = widget.reading.text;
    if (newText == _to && widget.reading.value == oldWidget.reading.value) {
      return;
    }
    final oldVal = oldWidget.reading.value;
    final newVal = widget.reading.value;
    final relative = (newVal - oldVal).abs() / math.max(newVal.abs(), 1.0);
    if (relative <= 0.02) {
      // 变化太小不播动画，直接替换，避免刷新过快时动画互相打断
      _from = newText;
      _to = newText;
      _controller.value = 1;
      return;
    }
    _dir = newVal >= oldVal ? 1 : -1;
    _from = _to;
    _to = newText;
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurface;
    final style = TextStyle(
      fontSize: widget.size,
      fontWeight: FontWeight.w700,
      height: 1.05,
      color: color,
      fontFeatures: const [ui.FontFeature.tabularFigures()],
    );

    return SizedBox(
      width: widget.maxWidth,
      height: widget.size * 1.2,
      child: ClipRect(
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            final t = _controller.value;
            if (t >= 1 || _from == _to) {
              return Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(_to, maxLines: 1, softWrap: false, style: style),
                ),
              );
            }
            final e = Curves.easeOutCubic.transform(t);
            final blur = math.sin(math.pi * e) * 1.2;
            final travel = widget.size * 1.15;
            Widget layer(String text, double dy, double opacity) {
              return Transform.translate(
                offset: Offset(0, dy),
                child: Opacity(
                  opacity: opacity.clamp(0.0, 1.0),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(text,
                        maxLines: 1, softWrap: false, style: style),
                  ),
                ),
              );
            }

            final stack = Stack(
              alignment: Alignment.center,
              clipBehavior: Clip.hardEdge,
              children: [
                layer(_from, -_dir * e * travel, 1 - e),
                layer(_to, _dir * (1 - e) * travel, e),
              ],
            );
            if (blur < 0.05) return stack;
            return ImageFiltered(
              imageFilter: ui.ImageFilter.blur(sigmaX: 0, sigmaY: blur),
              child: stack,
            );
          },
        ),
      ),
    );
  }
}
