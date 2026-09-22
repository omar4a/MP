import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../core/theme.dart';

class CircularGauge extends StatelessWidget {
  const CircularGauge({
    super.key,
    required this.value,
    required this.label,
    this.size = 140,
    this.strokeWidth = 10,
    this.colors = const [kAccentCyan, kAccentPurple],
    this.centerWidget,
  });

  final double value;
  final String label;
  final double size;
  final double strokeWidth;
  final List<Color> colors;
  final Widget? centerWidget;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          CustomPaint(
            size: Size(size, size),
            painter: _GaugePainter(
              value: value.clamp(0.0, 1.0),
              strokeWidth: strokeWidth,
              colors: colors,
            ),
          ),
          centerWidget ?? Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${(value * 100).round()}',
                style: TextStyle(
                  fontSize: size * 0.22,
                  fontWeight: FontWeight.w700,
                  color: kTextPrimary,
                ),
              ),
              Text(label,
                style: TextStyle(fontSize: size * 0.08, color: kTextMuted),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _GaugePainter extends CustomPainter {
  _GaugePainter({required this.value, required this.strokeWidth, required this.colors});
  final double value;
  final double strokeWidth;
  final List<Color> colors;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.width - strokeWidth) / 2;
    const start = math.pi * 0.75;
    const sweep = math.pi * 1.5;
    final rect = Rect.fromCircle(center: center, radius: radius);

    canvas.drawArc(rect, start, sweep, false,
      Paint()..color = kSurfaceElevated..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth..strokeCap = StrokeCap.round);

    if (value > 0) {
      canvas.drawArc(rect, start, sweep * value, false,
        Paint()
          ..shader = SweepGradient(startAngle: start, endAngle: start + sweep * value, colors: colors).createShader(rect)
          ..style = PaintingStyle.stroke..strokeWidth = strokeWidth..strokeCap = StrokeCap.round);
    }
  }

  @override
  bool shouldRepaint(covariant _GaugePainter o) => o.value != value;
}
