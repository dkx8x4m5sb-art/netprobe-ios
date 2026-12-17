import 'package:flutter/material.dart';

/// 读数背后的同心圆环与呼吸脉冲，只在测试进行时扩散。
class DialBackdrop extends StatefulWidget {
  const DialBackdrop({
    super.key,
    required this.active,
    this.diameter = 228,
  });

  final bool active;
  final double diameter;

  @override
  State<DialBackdrop> createState() => _DialBackdropState();
}

class _DialBackdropState extends State<DialBackdrop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  double get _inner => widget.diameter * 0.74;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    );
    if (widget.active) _controller.repeat();
  }

  @override
  void didUpdateWidget(covariant DialBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active != oldWidget.active) {
      _controller.value = 0;
      if (widget.active) {
        _controller.repeat();
      } else {
        _controller.stop();
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = scheme.primary;
    final d = widget.diameter;
    final inner = _inner;

    return IgnorePointer(
      child: SizedBox(
        width: d,
        height: d,
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            final t = Curves.easeOut.transform(_controller.value);
            return Stack(
              alignment: Alignment.center,
              children: [
                Container(
                  width: d,
                  height: d,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [
                        accent.withValues(alpha: 0.22),
                        accent.withValues(alpha: 0.02),
                      ],
                      radius: 0.85,
                    ),
                  ),
                ),
                for (var i = 0; i < 4; i++)
                  Container(
                    width: inner * (1 + i * 0.12),
                    height: inner * (1 + i * 0.12),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: accent.withValues(alpha: 0.11 - i * 0.022),
                        width: 0.7,
                      ),
                    ),
                  ),
                if (widget.active)
                  Opacity(
                    opacity: (1 - t).clamp(0.0, 1.0),
                    child: Transform.scale(
                      scale: 1 + 0.9 * t,
                      child: Container(
                        width: inner,
                        height: inner,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: accent.withValues(alpha: 0.30),
                            width: 1,
                          ),
                        ),
                      ),
                    ),
                  ),
                Container(
                  width: inner,
                  height: inner,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: scheme.surface.withValues(alpha: 0.55),
                    border: Border.all(
                      color: scheme.onSurface.withValues(alpha: 0.06),
                      width: 0.5,
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
