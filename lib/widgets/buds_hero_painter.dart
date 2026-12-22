import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../models/buds_models.dart';
import '../theme/realme_theme.dart';

/// Animated vector hero showcasing the realme Buds T100 earbuds and open case
/// in the user's selected colorway (Pop White, Punk Black, Jazz Blue, Rockin' Red).
class BudsHeroIllustration extends StatefulWidget {
  const BudsHeroIllustration({
    super.key,
    required this.colorway,
    required this.connected,
    required this.gameMode,
  });

  final BudsColorway colorway;
  final bool connected;
  final bool gameMode;

  @override
  State<BudsHeroIllustration> createState() => _BudsHeroIllustrationState();
}

class _BudsHeroIllustrationState extends State<BudsHeroIllustration>
    with SingleTickerProviderStateMixin {
  late final AnimationController _floatCtrl;

  @override
  void initState() {
    super.initState();
    _floatCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3200),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _floatCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return SizedBox(
      height: 196,
      width: double.infinity,
      child: AnimatedBuilder(
        animation: _floatCtrl,
        builder: (context, _) {
          final offset = math.sin(_floatCtrl.value * math.pi) * 4.5;
          return Stack(
            alignment: Alignment.center,
            children: [
              // Ambient glow ring behind the earbuds
              AnimatedContainer(
                duration: const Duration(milliseconds: 450),
                width: widget.gameMode ? 210 : 186,
                height: widget.gameMode ? 210 : 186,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      (widget.gameMode
                              ? RealmeColors.yellow
                              : widget.connected
                                  ? widget.colorway.accentDot
                                  : Colors.grey)
                          .withValues(alpha: isDark ? 0.22 : 0.20),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
              CustomPaint(
                size: const Size(290, 180),
                painter: _BudsT100Painter(
                  colorway: widget.colorway,
                  floatOffset: offset,
                  connected: widget.connected,
                  isDark: isDark,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _BudsT100Painter extends CustomPainter {
  _BudsT100Painter({
    required this.colorway,
    required this.floatOffset,
    required this.connected,
    required this.isDark,
  });

  final BudsColorway colorway;
  final double floatOffset;
  final bool connected;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;

    // Ground soft shadow under charging case
    final shadowPaint = Paint()
      ..color = Colors.black.withValues(alpha: isDark ? 0.45 : 0.12)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12);
    canvas.drawOval(
      Rect.fromCenter(center: Offset(cx, size.height - 14), width: 150, height: 18),
      shadowPaint,
    );

    // Draw open charging case (center-back)
    _drawCase(canvas, Offset(cx, size.height - 62));

    // Draw Left & Right earbuds floating slightly above/beside the case
    _drawEarbud(
      canvas,
      center: Offset(cx - 88, 76 + floatOffset),
      isLeft: true,
    );
    _drawEarbud(
      canvas,
      center: Offset(cx + 88, 76 - floatOffset * 0.7),
      isLeft: false,
    );
  }

  void _drawCase(Canvas canvas, Offset center) {
    // Open upper lid
    final lidRect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset(center.dx, center.dy - 36), width: 112, height: 48),
      const Radius.circular(24),
    );
    final lidPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          colorway.caseOuter,
          colorway.shellShade,
        ],
      ).createShader(lidRect.outerRect);
    canvas.drawRRect(lidRect, lidPaint);

    // Signature two-tone inner lid accent (realme Buds T100 hallmark)
    final innerLidRect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset(center.dx, center.dy - 26), width: 96, height: 32),
      const Radius.circular(16),
    );
    final innerLidPaint = Paint()..color = colorway.caseInner;
    canvas.drawRRect(innerLidRect, innerLidPaint);

    // Lower case body
    final bodyRect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset(center.dx, center.dy + 12), width: 122, height: 68),
      const Radius.circular(30),
    );
    final bodyPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          colorway.shellColor,
          colorway.caseOuter,
          colorway.shellShade,
        ],
      ).createShader(bodyRect.outerRect);
    canvas.drawRRect(bodyRect, bodyPaint);

    // Subtle rim outline for white variant contrast on light background
    final rimPaint = Paint()
      ..color = Colors.black.withValues(alpha: isDark ? 0.25 : 0.08)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    canvas.drawRRect(bodyRect, rimPaint);
    canvas.drawRRect(lidRect, rimPaint);

    // Case lid seam slot
    final seamRect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset(center.dx, center.dy - 14), width: 34, height: 4),
      const Radius.circular(2),
    );
    canvas.drawRRect(
      seamRect,
      Paint()..color = Colors.black.withValues(alpha: 0.14),
    );

    // Charging LED dot
    final ledColor = connected ? RealmeColors.green : const Color(0xFFB0B7C3);
    if (connected) {
      canvas.drawCircle(
        Offset(center.dx, center.dy + 8),
        6,
        Paint()
          ..color = ledColor.withValues(alpha: 0.35)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
      );
    }
    canvas.drawCircle(
      Offset(center.dx, center.dy + 8),
      2.6,
      Paint()..color = ledColor,
    );

    // Minimalist "realme" wordmark hint bar
    final labelPaint = Paint()
      ..color = (colorway == BudsColorway.popWhite
              ? Colors.black
              : Colors.white)
          .withValues(alpha: 0.22);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(center.dx, center.dy + 26), width: 32, height: 2.2),
        const Radius.circular(1.5),
      ),
      labelPaint,
    );
  }

  void _drawEarbud(
    Canvas canvas, {
    required Offset center,
    required bool isLeft,
  }) {
    final dir = isLeft ? 1.0 : -1.0;

    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(dir * -0.14);

    // Vertical stem
    final stemRect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset(-dir * 4, 24), width: 15, height: 64),
      const Radius.circular(8),
    );
    final stemPaint = Paint()
      ..shader = LinearGradient(
        begin: isLeft ? Alignment.centerLeft : Alignment.centerRight,
        end: isLeft ? Alignment.centerRight : Alignment.centerLeft,
        colors: [
          colorway.shellColor,
          colorway.shellShade,
        ],
      ).createShader(stemRect.outerRect);
    canvas.drawRRect(stemRect, stemPaint);

    final outline = Paint()
      ..color = Colors.black.withValues(alpha: isDark ? 0.28 : 0.09)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1;
    canvas.drawRRect(stemRect, outline);

    // Metallic charging pin tip at bottom of stem
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(-dir * 4, 54), width: 9, height: 4),
        const Radius.circular(2),
      ),
      Paint()..color = const Color(0xFFD4AF37),
    );

    // Touch panel groove / subtle dot near top of stem
    canvas.drawCircle(
      Offset(-dir * 4, 6),
      2.2,
      Paint()..color = colorway.accentDot.withValues(alpha: 0.9),
    );

    // Rounded earbud head
    final headCenter = Offset(dir * 6, -6);
    final headRect = Rect.fromCenter(center: headCenter, width: 38, height: 34);
    final headPaint = Paint()
      ..shader = RadialGradient(
        center: Alignment(-dir * 0.3, -0.4),
        radius: 0.9,
        colors: [
          Colors.white.withValues(alpha: colorway == BudsColorway.popWhite ? 1.0 : 0.25),
          colorway.shellColor,
          colorway.shellShade,
        ],
        stops: const [0.0, 0.35, 1.0],
      ).createShader(headRect);
    canvas.drawOval(headRect, headPaint);
    canvas.drawOval(headRect, outline);

    // Silicone ear tip nozzle facing inward
    final tipCenter = Offset(dir * 23, -8);
    final tipRect = Rect.fromCenter(center: tipCenter, width: 16, height: 22);
    final tipPaint = Paint()
      ..color = colorway == BudsColorway.popWhite
          ? const Color(0xFFDCE0E6)
          : colorway.stemShadow;
    canvas.drawOval(tipRect, tipPaint);
    canvas.drawOval(
      Rect.fromCenter(center: Offset(dir * 27, -8), width: 5, height: 11),
      Paint()..color = Colors.black.withValues(alpha: 0.35),
    );

    // Specular highlight
    canvas.drawOval(
      Rect.fromCenter(center: Offset(-dir * 1, -13), width: 10, height: 6),
      Paint()..color = Colors.white.withValues(alpha: 0.45),
    );

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _BudsT100Painter oldDelegate) {
    return oldDelegate.colorway != colorway ||
        oldDelegate.floatOffset != floatOffset ||
        oldDelegate.connected != connected ||
        oldDelegate.isDark != isDark;
  }
}
