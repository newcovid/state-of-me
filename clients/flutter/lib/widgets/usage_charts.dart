import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme/flclash_theme.dart';

class UsageBarDatum {
  const UsageBarDatum({required this.label, required this.value});
  final String label;
  final double value;
}

class UsageBarChart extends StatelessWidget {
  const UsageBarChart({
    super.key,
    required this.data,
    this.height = 112,
  });

  final List<UsageBarDatum> data;
  final double height;

  @override
  Widget build(BuildContext context) {
    final tokens = FlClashTheme.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final track = tokens.cardSurfaceElevated;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: height,
          child: CustomPaint(
            painter: _UsageBarPainter(
              data: data,
              barColor: primary,
              trackColor: track,
            ),
          ),
        ),
        if (data.isNotEmpty) ...[
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                data.first.label,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: tokens.fgMuted,
                ),
              ),
              if (data.length > 2)
                Text(
                  data[data.length ~/ 2].label,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: tokens.fgMuted,
                  ),
                ),
              Text(
                data.last.label,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: tokens.fgMuted,
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class _UsageBarPainter extends CustomPainter {
  _UsageBarPainter({
    required this.data,
    required this.barColor,
    required this.trackColor,
  });

  final List<UsageBarDatum> data;
  final Color barColor;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (data.isEmpty) return;
    final maxVal = data.fold<double>(
      1.0,
      (prev, item) => math.max(prev, item.value),
    );
    final step = size.width / data.length;
    final barWidth = math.max(3.0, step * 0.62);
    final trackPaint = Paint()..color = trackColor.withValues(alpha: 0.45);
    final barPaint = Paint()..color = barColor;

    for (var i = 0; i < data.length; i++) {
      final left = i * step + (step - barWidth) / 2;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(left, 0, barWidth, size.height),
          const Radius.circular(4),
        ),
        trackPaint,
      );
      final ratio = (data[i].value / maxVal).clamp(0.0, 1.0);
      final h = math.max(data[i].value > 0 ? 4.0 : 0.0, size.height * ratio);
      if (h > 0) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(left, size.height - h, barWidth, h),
            const Radius.circular(4),
          ),
          barPaint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _UsageBarPainter oldDelegate) {
    return oldDelegate.data != data || oldDelegate.barColor != barColor;
  }
}

class SparklineChart extends StatelessWidget {
  const SparklineChart({
    super.key,
    required this.points,
    this.height = 38,
  });

  final List<double> points;
  final double height;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(
        painter: _SparklinePainter(points: points, color: color),
      ),
    );
  }
}

class _SparklinePainter extends CustomPainter {
  _SparklinePainter({required this.points, required this.color});

  final List<double> points;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;
    final maxVal = points.fold<double>(1.0, math.max);
    final minVal = points.fold<double>(0.0, math.min);
    final span = math.max(1e-6, maxVal - minVal);

    final linePath = Path();
    final areaPath = Path();
    for (var i = 0; i < points.length; i++) {
      final x = (i / (points.length - 1)) * size.width;
      final norm = (points[i] - minVal) / span;
      final y = size.height - 4 - norm * (size.height - 8);
      if (i == 0) {
        linePath.moveTo(x, y);
        areaPath.moveTo(x, size.height);
        areaPath.lineTo(x, y);
      } else {
        linePath.lineTo(x, y);
        areaPath.lineTo(x, y);
      }
    }
    areaPath.lineTo(size.width, size.height);
    areaPath.close();

    final fillPaint =
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              color.withValues(alpha: 0.28),
              color.withValues(alpha: 0.0),
            ],
          ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));
    canvas.drawPath(areaPath, fillPaint);

    final strokePaint =
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(linePath, strokePaint);
  }

  @override
  bool shouldRepaint(covariant _SparklinePainter oldDelegate) {
    return oldDelegate.points != points || oldDelegate.color != color;
  }
}

class TopAppProgressBar extends StatelessWidget {
  const TopAppProgressBar({
    super.key,
    required this.label,
    required this.durationText,
    required this.fraction,
  });

  final String label;
  final String durationText;
  final double fraction;

  @override
  Widget build(BuildContext context) {
    final tokens = FlClashTheme.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: tokens.fg,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                durationText,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: tokens.fgMuted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: fraction.clamp(0.0, 1.0),
              minHeight: 6,
              backgroundColor: tokens.cardSurfaceElevated,
              valueColor: AlwaysStoppedAnimation<Color>(primary),
            ),
          ),
        ],
      ),
    );
  }
}
