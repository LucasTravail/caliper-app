import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The things the app can measure or make, each with its own drawn icon.
enum ToolKind { bearing, gear, plate, spring, seal, belt, box, printer }

/// A line icon of a [ToolKind], drawn in [color] (so it follows the theme like any icon).
class ToolIcon extends StatelessWidget {
  const ToolIcon(this.kind, {super.key, this.size = 28, required this.color});

  final ToolKind kind;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: size,
        height: size,
        child: CustomPaint(painter: _IconPainter(kind, color)),
      );
}

class _IconPainter extends CustomPainter {
  _IconPainter(this.kind, this.color);

  final ToolKind kind;
  final Color color;

  @override
  void paint(Canvas c, Size s) {
    final u = s.width / 24; // drawn on a 24 x 24 grid
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.9 * u
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final fill = Paint()..color = color;
    Offset p(double x, double y) => Offset(x * u, y * u);

    switch (kind) {
      case ToolKind.bearing:
        // outer ring, inner ring, balls between
        c.drawCircle(p(12, 12), 10 * u, line);
        c.drawCircle(p(12, 12), 4 * u, line);
        for (var i = 0; i < 6; i++) {
          final a = i * math.pi / 3;
          c.drawCircle(
              p(12 + 7 * math.cos(a), 12 + 7 * math.sin(a)), 1.35 * u, fill);
        }
      case ToolKind.gear:
        final path = Path();
        const n = 10;
        var first = true;
        for (var i = 0; i < n; i++) {
          final a = 2 * math.pi * i / n;
          final w = math.pi / n * 0.55;
          for (final q in [
            [a - w * 1.5, 7.2],
            [a - w * 0.8, 10.4],
            [a + w * 0.8, 10.4],
            [a + w * 1.5, 7.2]
          ]) {
            final pt =
                p(12 + q[1] * math.cos(q[0]), 12 + q[1] * math.sin(q[0]));
            if (first) {
              path.moveTo(pt.dx, pt.dy);
              first = false;
            } else {
              path.lineTo(pt.dx, pt.dy);
            }
          }
        }
        path.close();
        c.drawPath(path, line);
        c.drawCircle(p(12, 12), 3 * u, line);
      case ToolKind.plate:
        final r = RRect.fromRectAndRadius(
            Rect.fromLTWH(2.5 * u, 5 * u, 19 * u, 14 * u),
            Radius.circular(2 * u));
        c.drawRRect(r, line);
        for (final h in [p(7, 9.5), p(17, 9.5), p(7, 14.5), p(17, 14.5)]) {
          c.drawCircle(h, 1.6 * u, line);
        }
      case ToolKind.spring:
        final path = Path()..moveTo(12 * u, 1.5 * u);
        path.lineTo(12 * u, 4 * u);
        for (var i = 0; i < 4; i++) {
          final y = 4 + i * 4.6;
          path
            ..lineTo(18 * u, (y + 1.1) * u)
            ..lineTo(6 * u, (y + 3.4) * u);
        }
        path
          ..lineTo(12 * u, 22.4 * u)
          ..lineTo(12 * u, 22.8 * u);
        c.drawPath(path, line);
      case ToolKind.seal:
        // an O-ring seen from above, with its section
        c.drawCircle(p(12, 12), 9.5 * u, line);
        c.drawCircle(p(12, 12), 5.5 * u, line);
      case ToolKind.belt:
        // a belt looped over two pulleys
        c.drawCircle(p(6.5, 12), 3.6 * u, line);
        c.drawCircle(p(17.5, 12), 3.6 * u, line);
        c.drawLine(p(6.5, 6.8), p(17.5, 6.8), line);
        c.drawLine(p(6.5, 17.2), p(17.5, 17.2), line);
        c.drawArc(Rect.fromCircle(center: p(6.5, 12), radius: 5.2 * u),
            math.pi / 2, math.pi, false, line);
        c.drawArc(Rect.fromCircle(center: p(17.5, 12), radius: 5.2 * u),
            -math.pi / 2, math.pi, false, line);
      case ToolKind.printer:
        // a 3D printer: frame, gantry bar, nozzle and the bed with a part on it
        c.drawRRect(
            RRect.fromRectAndRadius(
                Rect.fromLTWH(3.5 * u, 2.5 * u, 17 * u, 18 * u),
                Radius.circular(2 * u)),
            line);
        c.drawLine(p(3.5, 8), p(20.5, 8), line);
        c.drawRect(Rect.fromLTWH(10.5 * u, 8.6 * u, 3 * u, 2.2 * u), fill);
        c.drawLine(p(7, 17), p(17, 17), line);
        c.drawRect(Rect.fromLTWH(9.5 * u, 13.8 * u, 5 * u, 3.2 * u), fill);
      case ToolKind.box:
        // an open box in perspective
        final top = Path()
          ..moveTo(12 * u, 3 * u)
          ..lineTo(21 * u, 7.5 * u)
          ..lineTo(12 * u, 12 * u)
          ..lineTo(3 * u, 7.5 * u)
          ..close();
        c.drawPath(top, line);
        c.drawLine(p(3, 7.5), p(3, 16.5), line);
        c.drawLine(p(21, 7.5), p(21, 16.5), line);
        c.drawLine(p(3, 16.5), p(12, 21), line);
        c.drawLine(p(21, 16.5), p(12, 21), line);
        c.drawLine(p(12, 12), p(12, 21), line);
    }
  }

  @override
  bool shouldRepaint(covariant _IconPainter o) =>
      o.kind != kind || o.color != color;
}
