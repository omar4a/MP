import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../core/constants.dart';
import '../core/theme.dart';
import '../core/models.dart';

/// Interactive head diagram showing electrode positions with contact quality
/// indicators. RED (critical) electrodes pulse with a breathing animation.
class ElectrodeMap extends StatefulWidget {
  const ElectrodeMap({
    super.key,
    required this.statuses,
    this.size = 280,
  });

  final List<ElectrodeStatus> statuses;
  final double size;

  @override
  State<ElectrodeMap> createState() => _ElectrodeMapState();
}

class _ElectrodeMapState extends State<ElectrodeMap>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
    _updatePulse();
  }

  @override
  void didUpdateWidget(ElectrodeMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    _updatePulse();
  }

  void _updatePulse() {
    final hasCriticalOrCalibrating = widget.statuses.any(
      (s) => s.quality == ElectrodeQuality.critical || s.quality == ElectrodeQuality.calibrating,
    );
    if (hasCriticalOrCalibrating && !_pulseController.isAnimating) {
      _pulseController.repeat(reverse: true);
    } else if (!hasCriticalOrCalibrating && _pulseController.isAnimating) {
      _pulseController.stop();
      _pulseController.value = 0.0;
    }
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: _pulseController,
          builder: (context, child) {
            final pulseValue = 0.4 + 0.6 * (0.5 + 0.5 * math.sin(
              _pulseController.value * math.pi,
            ));
            return CustomPaint(
              painter: _ElectrodeMapPainter(
                statuses: widget.statuses,
                pulseValue: pulseValue,
              ),
              size: Size(widget.size, widget.size),
            );
          },
        ),
      ),
    );
  }
}

class _ElectrodeMapPainter extends CustomPainter {
  _ElectrodeMapPainter({
    required this.statuses,
    required this.pulseValue,
  });

  final List<ElectrodeStatus> statuses;
  final double pulseValue;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2 + 6;
    final radius = size.width * 0.38;

    // Draw head background with a beautiful radial gradient
    final headPaint = Paint()
      ..shader = RadialGradient(
        colors: [
          kSurfaceElevated,
          kSurfaceDark.withValues(alpha: 0.9),
        ],
      ).createShader(Rect.fromCircle(center: Offset(cx, cy), radius: radius))
      ..style = PaintingStyle.fill;

    // Draw head stroke with a neon linear gradient
    final headStroke = Paint()
      ..shader = LinearGradient(
        colors: [
          kAccentCyan.withValues(alpha: 0.4),
          kAccentPurple.withValues(alpha: 0.4),
        ],
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
      ).createShader(Rect.fromCircle(center: Offset(cx, cy), radius: radius))
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;

    canvas.drawCircle(Offset(cx, cy), radius, headPaint);
    canvas.drawCircle(Offset(cx, cy), radius, headStroke);

    // Draw nose with a smooth quadratic bezier curve
    final nosePaint = Paint()
      ..color = kSurfaceElevated
      ..style = PaintingStyle.fill;
    final noseStroke = Paint()
      ..color = kBorderSubtle
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;

    final nosePath = Path()
      ..moveTo(cx - 10, cy - radius + 2)
      ..quadraticBezierTo(cx, cy - radius - 15, cx + 10, cy - radius + 2)
      ..close();
    canvas.drawPath(nosePath, nosePaint);
    canvas.drawPath(nosePath, noseStroke);

    // Draw ears
    final earPaint = Paint()
      ..color = kBorderSubtle
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    // Left ear
    canvas.drawArc(
      Rect.fromCenter(center: Offset(cx - radius - 5, cy), width: 14, height: 44),
      math.pi / 2, math.pi, false, earPaint,
    );
    // Right ear
    canvas.drawArc(
      Rect.fromCenter(center: Offset(cx + radius + 5, cy), width: 14, height: 44),
      -math.pi / 2, math.pi, false, earPaint,
    );

    // Draw faint brain mapping grid/neural network connections
    final gridPaint = Paint()
      ..color = kBorderSubtle.withValues(alpha: 0.35)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    const connections = [
      ('Fz', 'C3'), ('Fz', 'Cz'), ('Fz', 'C4'),
      ('C3', 'Cz'), ('Cz', 'C4'),
      ('C3', 'Pz'), ('Cz', 'Pz'), ('C4', 'Pz'),
      ('Pz', 'PO7'), ('Pz', 'Oz'), ('Pz', 'PO8'),
      ('PO7', 'Oz'), ('Oz', 'PO8'),
    ];

    for (final conn in connections) {
      final pos1 = kElectrodePositions[conn.$1];
      final pos2 = kElectrodePositions[conn.$2];
      if (pos1 != null && pos2 != null) {
        final x1 = cx - radius + (2 * radius * pos1.$1);
        final y1 = cy - radius + (2 * radius * pos1.$2);
        final x2 = cx - radius + (2 * radius * pos2.$1);
        final y2 = cy - radius + (2 * radius * pos2.$2);
        canvas.drawLine(Offset(x1, y1), Offset(x2, y2), gridPaint);
      }
    }

    // Draw electrodes
    for (var i = 0; i < kChannelLabels.length; i++) {
      final label = kChannelLabels[i];
      final pos = kElectrodePositions[label];
      if (pos == null) continue;

      final ex = cx - radius + (2 * radius * pos.$1);
      final ey = cy - radius + (2 * radius * pos.$2);

      final status = i < statuses.length ? statuses[i] : ElectrodeStatus.unknown;
      final (outerColor, innerColor) = _qualityColors(status.quality);

      final isCritical = status.quality == ElectrodeQuality.critical;
      final isCalibrating = status.quality == ElectrodeQuality.calibrating;

      // Outer glow - pulses if critical or calibrating
      final glowRadius = (isCritical || isCalibrating) ? 14.0 + (5.0 * pulseValue) : 14.0;
      final glowAlpha = (isCritical || isCalibrating) ? 0.30 * pulseValue : 0.12;
      final glowPaint = Paint()
        ..color = innerColor.withValues(alpha: glowAlpha)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6);
      canvas.drawCircle(Offset(ex, ey), glowRadius, glowPaint);

      // Node base circle
      canvas.drawCircle(
        Offset(ex, ey), 11.5,
        Paint()
          ..color = innerColor
          ..style = PaintingStyle.fill,
      );

      // Node border
      canvas.drawCircle(
        Offset(ex, ey), 11.5,
        Paint()
          ..color = Colors.white.withValues(alpha: 0.25)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0,
      );

      // Channel label inside the node
      final labelPainter = TextPainter(
        text: TextSpan(
          text: label,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 7.5,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.2,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      
      labelPainter.paint(
        canvas,
        Offset(ex - labelPainter.width / 2, ey - labelPainter.height / 2),
      );
    }
  }

  (Color, Color) _qualityColors(ElectrodeQuality quality) {
    switch (quality) {
      case ElectrodeQuality.good:
        return (const Color(0xFF0C3D26), const Color(0xFF00E676));
      case ElectrodeQuality.unstable:
        return (const Color(0xFF5C3C00), const Color(0xFFFFAB00));
      case ElectrodeQuality.critical:
        return (const Color(0xFF6C1515), const Color(0xFFFF5252));
      case ElectrodeQuality.calibrating:
        return (const Color(0xFF2C3E50), const Color(0xFF90A4AE));
    }
  }

  @override
  bool shouldRepaint(covariant _ElectrodeMapPainter oldDelegate) {
    return oldDelegate.statuses != statuses ||
           oldDelegate.pulseValue != pulseValue;
  }
}
