import 'package:flutter/material.dart';

import '../models/box_project.dart';

/// The flat view of a circuit board with its parts, and the dimensions to measure drawn as lettered arrows.
/// [current] is the arrow being measured now (the others are faint); null shows them all the same.
class BoardSchematic extends StatelessWidget {
  const BoardSchematic({
    super.key,
    required this.layout,
    required this.arrows,
    this.current,
    this.done = const {},
    this.height = 260,
  });

  final BoardLayout layout;

  /// One entry per measure, in order (letter A, B, C...); null where the measure has no arrow on this view.
  final List<MeasureArrow?> arrows;
  final int? current;

  /// Indices already measured.
  final Set<int> done;
  final double height;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    return Container(
      height: height,
      width: double.infinity,
      decoration: BoxDecoration(
          color: Colors.black, borderRadius: BorderRadius.circular(12)),
      child: CustomPaint(
        painter: _Painter(layout, arrows, current, done, s.primary),
      ),
    );
  }
}

class _Painter extends CustomPainter {
  _Painter(this.layout, this.arrows, this.current, this.done, this.accent);

  final BoardLayout layout;
  final List<MeasureArrow?> arrows;
  final int? current;
  final Set<int> done;
  final Color accent;

  void _text(Canvas c, String t, Offset at,
      {double size = 12, Color color = Colors.white, bool bold = false}) {
    final tp = TextPainter(
      text: TextSpan(
          text: t,
          style: TextStyle(
              color: color,
              fontSize: size,
              fontWeight: bold ? FontWeight.bold : FontWeight.normal)),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(c, at - Offset(tp.width / 2, tp.height / 2));
  }

  @override
  void paint(Canvas c, Size size) {
    // fit the board in the area, leaving a margin for the arrows
    const m = 34.0;
    final aw = size.width - 2 * m, ah = size.height - 2 * m - 14;
    var w = aw, h = aw * layout.aspect;
    if (h > ah) {
      h = ah;
      w = ah / layout.aspect;
    }
    final origin = Offset((size.width - w) / 2, m - 4);
    Offset pt(double x, double y) => origin + Offset(x * w, y * h);
    final rect = Rect.fromLTWH(origin.dx, origin.dy, w, h);

    final pcb = RRect.fromRectAndRadius(rect, const Radius.circular(6));
    c.drawRRect(pcb, Paint()..color = const Color(0xFF14382B));
    c.drawRRect(
        pcb,
        Paint()
          ..color = const Color(0xFF3E8F6B)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2);
    _text(c, 'AVANT', Offset(size.width / 2, rect.bottom + 14),
        size: 10, color: Colors.white54);

    for (final p in layout.parts) {
      if (p.kind == 'outline') continue;
      final r = Rect.fromPoints(pt(p.x0, p.y0), pt(p.x1, p.y1));
      switch (p.kind) {
        case 'hole':
          final ctr = r.center, rad = (r.shortestSide / 2).clamp(3.0, 40.0);
          c.drawCircle(ctr, rad, Paint()..color = Colors.black);
          c.drawCircle(
              ctr,
              rad,
              Paint()
                ..color = const Color(0xFFD9B44A)
                ..style = PaintingStyle.stroke
                ..strokeWidth = 1.5);
        case 'connector':
          final rr = RRect.fromRectAndRadius(r, const Radius.circular(2));
          c.drawRRect(rr, Paint()..color = const Color(0xFFB8BEC6));
          c.drawRRect(
              rr,
              Paint()
                ..color = Colors.white
                ..style = PaintingStyle.stroke);
          if (p.label.isNotEmpty) {
            _text(c, p.label, r.center,
                size: 9, color: Colors.black87, bold: true);
          }
        default:
          final rr = RRect.fromRectAndRadius(r, const Radius.circular(2));
          c.drawRRect(
              rr,
              Paint()
                ..color = Colors.white38
                ..style = PaintingStyle.stroke);
          if (p.label.isNotEmpty) {
            _text(c, p.label, r.center, size: 9, color: Colors.white60);
          }
      }
    }

    // the arrows
    for (var i = 0; i < arrows.length; i++) {
      final a = arrows[i];
      if (a == null) continue;
      final isCur = current == null || current == i;
      final isDone = done.contains(i);
      final col = isDone && current != i
          ? const Color(0xFF66BB6A)
          : (isCur ? accent : accent.withValues(alpha: 0.30));
      final p0 = pt(a.a.dx, a.a.dy), p1 = pt(a.b.dx, a.b.dy);
      final paint = Paint()
        ..color = col
        ..strokeWidth = current == i ? 4 : 2
        ..strokeCap = StrokeCap.round;
      c.drawLine(p0, p1, paint);
      for (final e in [(p0, p1), (p1, p0)]) {
        final d = (e.$2 - e.$1);
        final len = d.distance;
        if (len < 1) continue;
        final u = d / len, n = Offset(-u.dy, u.dx);
        final tip = e.$1;
        final path = Path()
          ..moveTo(tip.dx, tip.dy)
          ..lineTo((tip + u * 9 + n * 4).dx, (tip + u * 9 + n * 4).dy)
          ..lineTo((tip + u * 9 - n * 4).dx, (tip + u * 9 - n * 4).dy)
          ..close();
        c.drawPath(path, Paint()..color = col);
      }
      final mid = (p0 + p1) / 2;
      final side = (p1 - p0);
      // the letter sits beside the arrow, on its normal
      final nrm = side.distance < 1
          ? const Offset(0, -1)
          : Offset(-side.dy, side.dx) / side.distance;
      final lp = mid + nrm * 14;
      c.drawCircle(lp, current == i ? 11 : 9, Paint()..color = col);
      _text(c, String.fromCharCode(65 + i), lp,
          size: current == i ? 13 : 11, color: Colors.black, bold: true);
    }
  }

  @override
  bool shouldRepaint(covariant _Painter o) =>
      o.layout != layout ||
      o.arrows != arrows ||
      o.current != current ||
      o.done != done;
}
