import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The picture of the jetons: a glossy gold energy capsule standing up, with a lightning bolt, like the gems of a mobile
/// game. [fill] is how full it is (0 to 1): the gold goes down, the empty part stays as dark glass.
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
        width: height * 0.5,
        height: height,
        child: CustomPaint(
            painter: CapsulePainter(
                fill: fill.clamp(0, 1).toDouble(), color: color, bolt: bolt, glow: glow)),
      );
}

/// Draws one capsule in [rect] (standing up).
void paintCapsule(Canvas c, Rect rect,
    {double fill = 1, Color color = const Color(0xFFF2C94C), bool bolt = true, bool glow = true}) {
  final w = rect.width, h = rect.height;
  final r = RRect.fromRectAndRadius(rect, Radius.circular(w / 2));
  if (glow && fill > 0) {
    c.drawRRect(
        r.inflate(w * 0.06),
        Paint()
          ..color = color.withValues(alpha: 0.4)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, w * 0.25));
  }
  // the empty part: dark glass
  c.drawRRect(r, Paint()..color = const Color(0xFF1C2024));
  if (fill > 0) {
    c.save();
    c.clipRRect(r);
    final top = rect.bottom - h * fill;
    final gold = Rect.fromLTRB(rect.left, top, rect.right, rect.bottom);
    // round shading from left to right, like a cylinder
    c.drawRect(
        gold,
        Paint()
          ..shader = LinearGradient(colors: [
            Color.lerp(color, Colors.black, 0.25)!,
            Color.lerp(color, Colors.white, 0.45)!,
            color,
            Color.lerp(color, Colors.black, 0.35)!,
          ], stops: const [0, 0.3, 0.62, 1])
              .createShader(rect));
    c.restore();
  }
  // the outline and the gloss: a long white stripe on the left, a small spot on the top
  c.drawRRect(
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1, w * 0.05)
        ..color = Color.lerp(color, Colors.black, 0.45)!);
  c.drawRRect(
      RRect.fromRectAndRadius(
          Rect.fromLTWH(rect.left + w * 0.2, rect.top + h * 0.1, w * 0.16, h * 0.62), Radius.circular(w)),
      Paint()..color = Colors.white.withValues(alpha: 0.5));
  c.drawCircle(Offset(rect.left + w * 0.62, rect.top + h * 0.13), w * 0.07,
      Paint()..color = Colors.white.withValues(alpha: 0.6));
  if (bolt) {
    final o = rect.center;
    final s = h * 0.38;
    final p = Path()
      ..moveTo(o.dx + s * 0.12, o.dy - s * 0.55)
      ..lineTo(o.dx - s * 0.30, o.dy + s * 0.08)
      ..lineTo(o.dx - s * 0.02, o.dy + s * 0.08)
      ..lineTo(o.dx - s * 0.14, o.dy + s * 0.55)
      ..lineTo(o.dx + s * 0.30, o.dy - s * 0.10)
      ..lineTo(o.dx + s * 0.02, o.dy - s * 0.10)
      ..close();
    c.drawPath(
        p,
        Paint()
          ..color = fill >= 0.5
              ? const Color(0xFF3B2A00)
              : Color.lerp(color, Colors.white, 0.3)!);
  }
}

class CapsulePainter extends CustomPainter {
  CapsulePainter({this.fill = 1, this.color = const Color(0xFFF2C94C), this.bolt = true, this.glow = true});
  final double fill;
  final Color color;
  final bool bolt, glow;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width * 0.84, h = size.height * 0.92;
    paintCapsule(canvas, Rect.fromCenter(center: size.center(Offset.zero), width: w, height: h),
        fill: fill, color: color, bolt: bolt, glow: glow);
  }

  @override
  bool shouldRepaint(CapsulePainter o) =>
      o.fill != fill || o.color != color || o.bolt != bolt || o.glow != glow;
}

/// The picture of a recharge, bigger with its size, like the shop of a game: one capsule, a small heap, a small chest,
/// a big chest overflowing with capsules ([level] 0 to 3).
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

  /// A capsule lying at an angle, its centre at [o], its height [h].
  void _cap(Canvas c, Offset o, double h, double angle, {bool glow = false}) {
    c.save();
    c.translate(o.dx, o.dy);
    c.rotate(angle);
    paintCapsule(c, Rect.fromCenter(center: Offset.zero, width: h * 0.48, height: h), glow: glow, bolt: h > 14);
    c.restore();
  }

  /// A heap of capsules over [base] (centre of its bottom), [n] of them, [h] high each.
  void _heap(Canvas c, Offset base, double width, double h, int n, int seed) {
    final rnd = math.Random(seed);
    final rows = (n / 4).ceil();
    var k = 0;
    for (var row = 0; row < rows && k < n; row++) {
      final inRow = math.max(1, 5 - row);
      for (var i = 0; i < inRow && k < n; i++, k++) {
        final x = base.dx + (i - (inRow - 1) / 2) * width / 5.2 + (rnd.nextDouble() - 0.5) * h * 0.2;
        final y = base.dy - row * h * 0.42 - h * 0.25;
        _cap(c, Offset(x, y), h, (rnd.nextDouble() - 0.5) * 1.6);
      }
    }
  }

  void _sparkle(Canvas c, Offset o, double s) {
    final p = Paint()..color = Colors.white.withValues(alpha: 0.9);
    final path = Path()
      ..moveTo(o.dx, o.dy - s)
      ..quadraticBezierTo(o.dx, o.dy, o.dx + s, o.dy)
      ..quadraticBezierTo(o.dx, o.dy, o.dx, o.dy + s)
      ..quadraticBezierTo(o.dx, o.dy, o.dx - s, o.dy)
      ..quadraticBezierTo(o.dx, o.dy, o.dx, o.dy - s)
      ..close();
    c.drawPath(path, p);
  }

  /// An open chest: green body with gold bands, its lid tilted back, [fullness] of capsules on top.
  void _chest(Canvas c, Size s, {required bool big}) {
    final w = s.width, h = s.height;
    final bw = w * (big ? 0.86 : 0.7), bh = h * (big ? 0.38 : 0.34);
    final body = Rect.fromCenter(center: Offset(w / 2, h * 0.76), width: bw, height: bh);
    final wood = Paint()
      ..shader = const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF5E7A3A), Color(0xFF3B5124), Color(0xFF2A3A19)])
          .createShader(body);
    final band = Paint()
      ..shader = const LinearGradient(colors: [Color(0xFFB98A1E), Color(0xFFF6DC8A), Color(0xFFB98A1E)])
          .createShader(body);
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.015
      ..color = const Color(0xFF1B2410);

    // the lid, open, behind
    final lid = Path()
      ..moveTo(body.left + bw * 0.04, body.top)
      ..lineTo(body.left + bw * 0.1, body.top - bh * 0.95)
      ..quadraticBezierTo(w / 2, body.top - bh * 1.25, body.right - bw * 0.1, body.top - bh * 0.95)
      ..lineTo(body.right - bw * 0.04, body.top)
      ..close();
    c.drawPath(lid, Paint()..color = const Color(0xFF34481F));
    c.drawPath(lid, edge);
    // the glow from inside
    c.drawOval(
        Rect.fromCenter(center: Offset(w / 2, body.top), width: bw * 1.05, height: bh * 0.9),
        Paint()
          ..color = const Color(0xFFF2C94C).withValues(alpha: 0.55)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, w * 0.08));
    // the capsules, heaped over the edge
    _heap(c, Offset(w / 2, body.top + bh * 0.25), bw, h * (big ? 0.2 : 0.2), big ? 16 : 9, big ? 7 : 3);

    // the body and its bands, in front
    c.drawRRect(RRect.fromRectAndRadius(body, Radius.circular(w * 0.03)), wood);
    for (final x in [0.12, 0.88]) {
      c.drawRect(Rect.fromLTWH(body.left + bw * x - bw * 0.04, body.top, bw * 0.08, bh), band);
    }
    c.drawRect(Rect.fromLTWH(body.left, body.top, bw, bh * 0.14), band);
    // the lock
    final lock = Rect.fromCenter(center: Offset(w / 2, body.top + bh * 0.42), width: bw * 0.14, height: bh * 0.34);
    c.drawRRect(RRect.fromRectAndRadius(lock, Radius.circular(w * 0.02)), band);
    c.drawCircle(lock.center, lock.width * 0.18, Paint()..color = const Color(0xFF3B2A00));
    c.drawRRect(RRect.fromRectAndRadius(body, Radius.circular(w * 0.03)), edge);
    if (big) {
      // a few that fell in front
      _cap(c, Offset(body.left + bw * 0.05, body.bottom - bh * 0.05), h * 0.17, -1.2);
      _cap(c, Offset(body.right - bw * 0.02, body.bottom - bh * 0.12), h * 0.17, 0.9);
    }
  }

  @override
  void paint(Canvas c, Size s) {
    final w = s.width, h = s.height;
    switch (level) {
      case 0:
        _cap(c, Offset(w / 2, h * 0.52), h * 0.62, 0.18, glow: true);
      case 1:
        c.drawOval(
            Rect.fromCenter(center: Offset(w / 2, h * 0.62), width: w * 0.7, height: h * 0.4),
            Paint()
              ..color = const Color(0xFFF2C94C).withValues(alpha: 0.35)
              ..maskFilter = MaskFilter.blur(BlurStyle.normal, w * 0.08));
        _cap(c, Offset(w * 0.34, h * 0.64), h * 0.4, -0.6);
        _cap(c, Offset(w * 0.66, h * 0.64), h * 0.4, 0.7);
        _cap(c, Offset(w * 0.5, h * 0.48), h * 0.46, 0.05);
      case 2:
        _chest(c, s, big: false);
      default:
        _chest(c, s, big: true);
    }
    // the sparkles
    if (level >= 1) _sparkle(c, Offset(w * 0.85, h * 0.18), w * 0.05);
    if (level >= 2) _sparkle(c, Offset(w * 0.14, h * 0.3), w * 0.04);
    if (level >= 3) _sparkle(c, Offset(w * 0.72, h * 0.06), w * 0.035);
  }

  @override
  bool shouldRepaint(_ArtPainter o) => o.level != level;
}
