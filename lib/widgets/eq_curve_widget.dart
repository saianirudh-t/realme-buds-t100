import 'package:flutter/material.dart';

import '../models/buds_models.dart';
import '../theme/realme_theme.dart';

/// Smooth frequency-response curve preview matching the selected EQ preset.
class EqCurvePreview extends StatelessWidget {
  const EqCurvePreview({
    super.key,
    required this.preset,
    this.height = 54,
  });

  final SoundPreset preset;
  final double height;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(
        painter: _EqCurvePainter(
          points: preset.curvePoints,
          isDark: isDark,
        ),
      ),
    );
  }
}

class _EqCurvePainter extends CustomPainter {
  _EqCurvePainter({
    required this.points,
    required this.isDark,
  });

  final List<double> points;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;

    // Subtle baseline grid
    final gridPaint = Paint()
      ..color = (isDark ? Colors.white : Colors.black).withValues(alpha: 0.06)
      ..strokeWidth = 1;
    for (final frac in [0.25, 0.5, 0.75]) {
      final y = size.height * frac;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    final stepX = size.width / (points.length - 1);
    final coords = List<Offset>.generate(points.length, (i) {
      final x = i * stepX;
      final y = size.height * (1.0 - points[i].clamp(0.1, 0.92));
      return Offset(x, y);
    });

    final linePath = Path()..moveTo(coords.first.dx, coords.first.dy);
    for (var i = 0; i < coords.length - 1; i++) {
      final curr = coords[i];
      final next = coords[i + 1];
      final midX = (curr.dx + next.dx) / 2;
      linePath.cubicTo(midX, curr.dy, midX, next.dy, next.dx, next.dy);
    }

    // Soft yellow gradient fill under the curve
    final fillPath = Path.from(linePath)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();

    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          RealmeColors.yellow.withValues(alpha: isDark ? 0.30 : 0.34),
          RealmeColors.yellow.withValues(alpha: 0.02),
        ],
      ).createShader(Offset.zero & size);

    canvas.drawPath(fillPath, fillPaint);

    // Stroke
    final strokePaint = Paint()
      ..color = RealmeColors.yellowDeep
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(linePath, strokePaint);

    // Band dots
    final dotFill = Paint()..color = RealmeColors.yellow;
    final dotStroke = Paint()
      ..color = isDark ? RealmeColors.darkCard : Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;

    for (final pt in coords) {
      canvas.drawCircle(pt, 3.6, dotFill);
      canvas.drawCircle(pt, 3.6, dotStroke);
    }
  }

  @override
  bool shouldRepaint(covariant _EqCurvePainter oldDelegate) {
    return oldDelegate.points != points || oldDelegate.isDark != isDark;
  }
}
