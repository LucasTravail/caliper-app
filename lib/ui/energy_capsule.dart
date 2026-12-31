import 'dart:math' as math;

import 'package:flutter/material.dart';

const _dark = Color(0xFF3B2A00);
const _gold = Color(0xFFF2C94C);

/// The lightning bolt of a jeton, centred on [o], [s] high.
Path _bolt(Offset o, double s) => Path()
  ..moveTo(o.dx + s * 0.10, o.dy - s * 0.55)
  ..lineTo(o.dx - s * 0.30, o.dy + s * 0.08)
  ..lineTo(o.dx - s * 0.02, o.dy + s * 0.08)
  ..lineTo(o.dx - s * 0.12, o.dy + s * 0.55)
  ..lineTo(o.dx + s * 0.30, o.dy - s * 0.10)
  ..lineTo(o.dx + s * 0.02, o.dy - s * 0.10)
  ..close();

/// Draws one jeton: a dark round with a gold lightning bolt, centred on [o], of radius [r].
void paintJeton(Canvas c, Offset o, double r, {Color color = _gold, bool rim = false}) {
  c.drawCircle(o, r, Paint()..color = _dark);
  if (rim) {
    c.drawCircle(
        o,
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1, r * 0.08)
          ..color = color.withValues(alpha: 0.7));
  }
  c.drawPath(_bolt(o, r * 1.38), Paint()..color = color);
}

/// The picture of the jetons: a lightning bolt in a dark round. With [fill] (0 to 1) a ring around it shows how many
/// are left.
class JetonIcon extends StatelessWidget {
  const JetonIcon({super.key, this.size = 40, this.fill, this.color = _gold});

  final double size;
  final double? fill;
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: size,
        height: size,
        child: CustomPaint(painter: _JetonPainter(fill?.clamp(0, 1).toDouble(), color)),
      );
}

class _JetonPainter extends CustomPainter {
  _JetonPainter(this.fill, this.color);
  final double? fill;
  final Color color;

  @override
  void paint(Canvas c, Size s) {
    final o = s.center(Offset.zero);
    final r = s.shortestSide / 2;
    final f = fill;
    if (f == null) {
      paintJeton(c, o, r, color: color);
      return;
    }
    final ring = r * 0.12;
    final box = Rect.fromCircle(center: o, radius: r - ring / 2);
    c.drawCircle(
        o,
        r - ring / 2,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = ring
          ..color = Colors.white12);
    if (f > 0) {
      c.drawArc(
          box,
          -math.pi / 2,
          2 * math.pi * f,
          false,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = ring
            ..strokeCap = StrokeCap.round
            ..color = color);
    }
    paintJeton(c, o, r - ring * 1.7, color: color);
  }

  @override
  bool shouldRepaint(_JetonPainter o) => o.fill != fill || o.color != color;
}

/// The picture of a recharge: more jetons for a bigger one ([level] 0 to 3 : 1, 2, 3 then 6 jetons).
class RechargeArt extends StatelessWidget {
  const RechargeArt({super.key, required this.level, this.size = 90});
  final int level;
  final double size;

  @override
  Widget build(BuildContext context) =>
      SizedBox(width: size, height: size, child: CustomPaint(painter: _ArtPainter(level)));
}

class _ArtPainter extends CustomPainter {
  _ArtPainter(this.level);
  final int level;

  @override
  void paint(Canvas c, Size s) {
    final w = s.width, h = s.height;
    // centres (in fractions of the size) and radius of each jeton, the back ones first
    final List<(double, double)> at;
    final double r;
    switch (level) {
      case 0:
        at = [(0.5, 0.5)];
        r = 0.3;
      case 1:
        at = [(0.36, 0.42), (0.64, 0.58)];
        r = 0.25;
      case 2:
        at = [(0.5, 0.3), (0.3, 0.64), (0.7, 0.64)];
        r = 0.22;
      default:
        at = [(0.5, 0.2), (0.34, 0.46), (0.66, 0.46), (0.18, 0.75), (0.5, 0.75), (0.82, 0.75)];
        r = 0.17;
    }
    if (level > 0) {
      c.drawCircle(
          Offset(w / 2, h / 2),
          w * (0.3 + level * 0.04),
          Paint()
            ..color = _gold.withValues(alpha: 0.12 + level * 0.06)
            ..maskFilter = MaskFilter.blur(BlurStyle.normal, w * 0.12));
    }
    for (final (x, y) in at) {
      paintJeton(c, Offset(w * x, h * y), w * r, rim: level > 0);
    }
  }

  @override
  bool shouldRepaint(_ArtPainter o) => o.level != level;
}
