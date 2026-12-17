import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../core/metrics.dart';

class Sparkline extends StatelessWidget {
  const Sparkline({super.key, required this.samples, this.showGrid = true});

  final List<Sample> samples;
  final bool showGrid;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return CustomPaint(
      painter: _SparkPainter(
        samples: samples,
        line: scheme.primary,
        grid: scheme.onSurface.withValues(alpha: 0.10),
        showGrid: showGrid,
      ),
      size: Size.infinite,
    );
  }
}

class _SparkPainter extends CustomPainter {
  _SparkPainter({
    required this.samples,
    required this.line,
    required this.grid,
    required this.showGrid,
  });

  final List<Sample> samples;
  final Color line;
  final Color grid;
  final bool showGrid;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    if (showGrid) {
      final gp = Paint()
        ..color = grid
        ..strokeWidth = 0.5;
      for (var i = 1; i <= 3; i++) {
        final y = size.height * i / 4;
        canvas.drawLine(Offset(0, y), Offset(size.width, y), gp);
      }
    }

    if (samples.length < 2) return;

    var maxV = 1.0;
    for (final s in samples) {
      if (s.bps > maxV) maxV = s.bps;
    }

    final path = Path();
    for (var i = 0; i < samples.length; i++) {
      final x = size.width * i / (samples.length - 1);
      final y = size.height * (1 - samples[i].bps / maxV);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }

    final area = Path.from(path)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();

    final fill = Paint()
      ..shader = ui.Gradient.linear(
        Offset.zero,
        Offset(0, size.height),
        [
          line.withValues(alpha: 0.30),
          line.withValues(alpha: 0.02),
        ],
      );
    canvas.drawPath(area, fill);

    final stroke = Paint()
      ..color = line
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(path, stroke);
  }

  @override
  bool shouldRepaint(covariant _SparkPainter oldDelegate) {
    return oldDelegate.samples != samples ||
        oldDelegate.line != line ||
        oldDelegate.showGrid != showGrid;
  }
}

/// 小号指标格：上方标题，下方数值。
class StatCell extends StatelessWidget {
  const StatCell({
    super.key,
    required this.title,
    required this.value,
    this.accent = false,
  });

  final String title;
  final String value;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
        ),
        const SizedBox(height: 3),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
                color: accent ? scheme.primary : scheme.onSurface,
                fontWeight: FontWeight.w600,
                fontFeatures: const [ui.FontFeature.tabularFigures()],
              ),
        ),
      ],
    );
  }
}

/// 网格排布的指标格。
class StatGrid extends StatelessWidget {
  const StatGrid({super.key, required this.cells, this.columns = 3});

  final List<StatCell> cells;
  final int columns;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < cells.length; i += columns) {
      final row = <Widget>[];
      for (var j = 0; j < columns; j++) {
        final idx = i + j;
        row.add(Expanded(
          child: idx < cells.length ? cells[idx] : const SizedBox.shrink(),
        ));
      }
      rows.add(Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var j = 0; j < row.length; j++) ...[
            if (j > 0) const SizedBox(width: 10),
            row[j],
          ],
        ],
      ));
      if (i + columns < cells.length) rows.add(const SizedBox(height: 14));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: rows,
    );
  }
}
