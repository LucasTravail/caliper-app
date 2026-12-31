import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The picture of the jetons: an energy capsule, a glass cylinder between two metal caps, filled with glowing energy and
/// a lightning bolt in the middle, like the power cells of a video game. [fill] is how full it is (0 to 1).
class EnergyCapsule extends StatelessWidget {
  const EnergyCapsule(
      {super.key,
      this.height = 40,
      this.fill = 1,
      this.color = const Color(0xFFF2C94C),
      this.bolt = true,
      this.glow = true});

  final double height, fill;
  final Color color;
  final bool bolt, glow;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: height * 0.52,
        height: height,
        child: CustomPaint(
            painter: _CapsulePainter(fill.clamp(0, 1).toDouble(), color, bolt, glow)),
      );
}

/// Several capsules side by side, a little apart: the size of a recharge (1, 2 or 3).
class CapsuleStack extends StatelessWidget {
  const CapsuleStack({super.key, required this.count, this.height = 30, this.color = const Color(0xFFF2C94C)});
  final int count;
  final double height;
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: height * 0.52 * count + height * 0.12 * (count - 1),
        height: height,
        child: Stack(children: [
          for (var i = 0; i < count; i++)
            Positioned(
                left: i * height * 0.64,
                top: 0,
                child: EnergyCapsule(height: height, color: color)),
        ]),
      );
}

class _CapsulePainter extends CustomPainter {
  _CapsulePainter(this.fill, this.color, this.bolt, this.glow);
  final double fill;
  final Color color;
  final bool bolt, glow;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final cap = h * 0.16; // height of each metal cap
    final ry = w * 0.16; // half height of the ellipses (the cylinder seen a little from above)
    final glass = Rect.fromLTRB(w * 0.1, cap, w * 0.9, h - cap);

    // the glow behind
    if (glow && fill > 0) {
      canvas.drawRRect(
          RRect.fromRectAndRadius(glass.inflate(w * 0.06), Radius.circular(w * 0.3)),
          Paint()
            ..color = color.withValues(alpha: 0.45 * fill)
            ..maskFilter = MaskFilter.blur(BlurStyle.normal, w * 0.22));
    }

    // the glass tube, dark inside
    final tube = RRect.fromRectAndRadius(glass, Radius.elliptical(glass.width / 2, ry));
    canvas.drawRRect(tube, Paint()..color = const Color(0xFF14181C));

    // the energy, from the bottom up to [fill]
    if (fill > 0) {
      final top = glass.bottom - glass.height * fill;
      canvas.save();
      canvas.clipRRect(tube);
      final energy = Rect.fromLTRB(glass.left, top, glass.right, glass.bottom);
      canvas.drawRect(
          energy,
          Paint()
            ..shader = LinearGradient(colors: [
              Color.lerp(color, Colors.black, 0.35)!,
              Color.lerp(color, Colors.white, 0.55)!,
              color,
              Color.lerp(color, Colors.black, 0.45)!,
            ], stops: const [0, 0.35, 0.6, 1])
                .createShader(energy));
      // its surface, an ellipse a little lighter
      canvas.drawOval(
          Rect.fromCenter(center: Offset(w / 2, top), width: glass.width, height: ry * 1.4),
          Paint()..color = Color.lerp(color, Colors.white, 0.6)!.withValues(alpha: 0.9));
      canvas.restore();
    }

    // the reflection on the glass
    canvas.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromLTWH(glass.left + glass.width * 0.16, glass.top + h * 0.04, glass.width * 0.14,
                glass.height - h * 0.08),
            Radius.circular(w)),
        Paint()..color = Colors.white.withValues(alpha: 0.28));

    // the two metal caps, each a short cylinder
    void metal(double y0, double y1, bool topCap) {
      final r = Rect.fromLTRB(0, y0, w, y1);
      final body = RRect.fromRectAndRadius(r, Radius.elliptical(w / 2, ry));
      canvas.drawRRect(
          body,
          Paint()
            ..shader = const LinearGradient(colors: [
              Color(0xFF4A5057),
              Color(0xFFE3E7EB),
              Color(0xFF9AA1A8),
              Color(0xFF3A3F45),
            ], stops: [0, 0.32, 0.62, 1])
                .createShader(r));
      // a groove around it
      canvas.drawLine(Offset(w * 0.04, (y0 + y1) / 2), Offset(w * 0.96, (y0 + y1) / 2),
          Paint()
            ..color = const Color(0xFF2A2E33)
            ..strokeWidth = math.max(1, h * 0.012));
      if (topCap) {
        canvas.drawOval(Rect.fromLTRB(w * 0.06, y0, w * 0.94, y0 + ry * 2),
            Paint()..color = const Color(0xFFCCD2D8));
        // the contact on top
        canvas.drawRRect(
            RRect.fromRectAndRadius(
                Rect.fromCenter(center: Offset(w / 2, y0 + ry * 0.7), width: w * 0.34, height: ry * 0.9),
                Radius.circular(w)),
            Paint()..color = const Color(0xFF8E959C));
      }
    }

    metal(0, cap + ry, true);
    metal(h - cap - ry, h, false);

    // the lightning bolt in the middle
    if (bolt) {
      final c = Offset(w / 2, h / 2);
      final s = glass.height * 0.42;
      final p = Path()
        ..moveTo(c.dx + s * 0.10, c.dy - s * 0.55)
        ..lineTo(c.dx - s * 0.30, c.dy + s * 0.08)
        ..lineTo(c.dx - s * 0.02, c.dy + s * 0.08)
        ..lineTo(c.dx - s * 0.12, c.dy + s * 0.55)
        ..lineTo(c.dx + s * 0.30, c.dy - s * 0.10)
        ..lineTo(c.dx + s * 0.02, c.dy - s * 0.10)
        ..close();
      canvas.drawPath(
          p,
          Paint()
            ..color = fill > 0.45 ? const Color(0xFF3B2A00) : Color.lerp(color, Colors.white, 0.4)!
            ..style = PaintingStyle.fill);
    }
  }

  @override
  bool shouldRepaint(_CapsulePainter o) =>
      o.fill != fill || o.color != color || o.bolt != bolt || o.glow != glow;
}
