import 'dart:math' as math;

import 'package:flutter/material.dart';

/// A hot end seen from the front: the heater block with the diameter written on it, the brass nozzle under it.
class NozzleArt extends StatelessWidget {
  const NozzleArt(this.diameter, {super.key, this.size = 56});
  final double diameter;
  final double size;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size(size, size), painter: _NozzlePainter(diameter));
}

class _NozzlePainter extends CustomPainter {
  _NozzlePainter(this.d);
  final double d;

  @override
  void paint(Canvas canvas, Size s) {
    final w = s.width, h = s.height;
    // heat break (the tube above)
    canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.42, 0, w * 0.16, h * 0.18),
            const Radius.circular(2)),
        Paint()..color = const Color(0xFF9AA3AD));
    // heater block
    final block = Rect.fromLTWH(w * 0.12, h * 0.16, w * 0.76, h * 0.42);
    canvas.drawRRect(RRect.fromRectAndRadius(block, Radius.circular(w * 0.08)),
        Paint()..color = const Color(0xFF5B6470));
    canvas.drawRRect(
        RRect.fromRectAndRadius(block, Radius.circular(w * 0.08)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = Colors.white24);
    // the diameter, on the block
    final tp = TextPainter(
      text: TextSpan(
          text: d.toStringAsFixed(1).replaceAll('.', ','),
          style: TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w800,
              fontSize: h * 0.24)),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(
        canvas,
        Offset(
            block.center.dx - tp.width / 2, block.center.dy - tp.height / 2));
    // brass hex, then the cone and its tip
    const brass = Color(0xFFD4A53A), brassDark = Color(0xFFA77C22);
    canvas.drawRect(Rect.fromLTWH(w * 0.33, h * 0.58, w * 0.34, h * 0.12),
        Paint()..color = brass);
    final cone = Path()
      ..moveTo(w * 0.36, h * 0.70)
      ..lineTo(w * 0.64, h * 0.70)
      ..lineTo(w * 0.53, h * 0.90)
      ..lineTo(w * 0.47, h * 0.90)
      ..close();
    canvas.drawPath(cone, Paint()..color = brassDark);
    // the bore, wider for a bigger nozzle
    final r = (w * 0.02 + d * w * 0.03).clamp(1.0, w * 0.06);
    canvas.drawCircle(
        Offset(w * 0.5, h * 0.93), r, Paint()..color = const Color(0xFFFF8A3D));
  }

  @override
  bool shouldRepaint(_NozzlePainter old) => old.d != d;
}

/// A build plate seen from above, slightly tilted: gold for the textured PEI, with its grain.
class PlateArt extends StatelessWidget {
  const PlateArt({super.key, this.textured = true, this.size = 56});
  final bool textured;
  final double size;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size(size, size), painter: _PlatePainter(textured));
}

class _PlatePainter extends CustomPainter {
  _PlatePainter(this.textured);
  final bool textured;

  @override
  void paint(Canvas canvas, Size s) {
    final w = s.width, h = s.height;
    final top = Path()
      ..moveTo(w * 0.22, h * 0.26)
      ..lineTo(w * 0.78, h * 0.26)
      ..lineTo(w * 0.96, h * 0.70)
      ..lineTo(w * 0.04, h * 0.70)
      ..close();
    // the edge under it
    canvas.drawPath(top.shift(Offset(0, h * 0.06)),
        Paint()..color = const Color(0xFF3A3F45));
    final gold = textured ? const Color(0xFFC9A04A) : const Color(0xFF2B2F36);
    canvas.drawPath(top, Paint()..color = gold);
    if (textured) {
      // the grain: small dots, regular so that it does not flicker
      final dot = Paint()..color = const Color(0xFFE6C77A);
      final rnd = math.Random(3);
      canvas.save();
      canvas.clipPath(top);
      for (var i = 0; i < 90; i++) {
        canvas.drawCircle(
            Offset(
                rnd.nextDouble() * w, h * 0.26 + rnd.nextDouble() * h * 0.44),
            w * 0.012,
            dot);
      }
      canvas.restore();
    }
    canvas.drawPath(
        top,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = Colors.white30);
  }

  @override
  bool shouldRepaint(_PlatePainter old) => old.textured != textured;
}
