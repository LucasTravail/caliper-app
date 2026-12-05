import 'package:flutter/material.dart';

import 'dart:math' as math;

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
    this.view,
    this.mark,
  });

  final BoardLayout layout;

  /// One entry per measure, in order (letter A, B, C...); null where the measure has no arrow on this view.
  final List<MeasureArrow?> arrows;
  final int? current;

  /// Indices already measured.
  final Set<int> done;
  final double height;

  /// A close-up: only this part of the board is drawn (x from 0 to 1, y from 0 to 1 like the layout), as large as it fits.
  final Rect? view;

  /// A frame drawn on the whole board to show where the close-up is.
  final Rect? mark;

  /// The close-up that shows [arrow] well: null when the arrow is already big enough on the whole board. It takes in the arrow
  /// and the parts it touches, with some room around.
  static Rect? closeUp(BoardLayout layout, MeasureArrow arrow) {
    final a = layout.aspect;
    // work in board units: x as is, y times the aspect, so that a square is square
    var box = Rect.fromPoints(Offset(arrow.a.dx, arrow.a.dy * a), Offset(arrow.b.dx, arrow.b.dy * a));
    if (math.max(box.width, box.height) > 0.4) return null;
    var grown = box;
    for (final p in layout.parts) {
      if (p.kind == 'outline') continue;
      final pr = Rect.fromLTRB(math.min(p.x0, p.x1), math.min(p.y0, p.y1) * a, math.max(p.x0, p.x1), math.max(p.y0, p.y1) * a);
      if (pr.inflate(0.01).overlaps(box)) grown = grown.expandToInclude(pr);
    }
    // not too much: a part that is huge would bring the whole board back
    if (math.max(grown.width, grown.height) <= 0.5) box = grown;
    final side = math.max(math.max(box.width, box.height) * 1.5, 0.12);
    final c = box.center;
    var v = Rect.fromCenter(center: c, width: side * 1.6, height: side);
    // keep it on the board
    final shift = Offset(
      v.left < 0 ? -v.left : (v.right > 1 ? 1 - v.right : 0),
      v.top < 0 ? -v.top : (v.bottom > a ? a - v.bottom : 0),
    );
    v = v.shift(shift);
    return Rect.fromLTRB(v.left.clamp(0, 1), (v.top / a).clamp(0, 1), v.right.clamp(0, 1), (v.bottom / a).clamp(0, 1));
  }

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    return Container(
      height: height,
      width: double.infinity,
      decoration: BoxDecoration(
          color: Colors.black, borderRadius: BorderRadius.circular(12)),
      child: CustomPaint(
        painter: _Painter(layout, arrows, current, done, s.primary, view, mark),
      ),
    );
  }
}

class _Painter extends CustomPainter {
  _Painter(this.layout, this.arrows, this.current, this.done, this.accent, this.view, this.mark);

  final Rect? view, mark;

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
    var origin = Offset((size.width - w) / 2, m - 4);
    final v = view;
    if (v != null) {
      // the close-up: the board is enlarged so that the wanted part fills the area, and the rest goes off the canvas
      final vw = v.width.clamp(0.02, 1.0), vh = (v.height * layout.aspect).clamp(0.02, 10.0);
      final k = math.min(aw / vw, ah / vh); // pixels per board unit
      w = k;
      h = k * layout.aspect;
      final cx = (v.left + v.right) / 2, cy = (v.top + v.bottom) / 2;
      origin = Offset(size.width / 2 - cx * w, m - 4 + ah / 2 - cy * h);
      c.clipRect(Offset.zero & size);
    }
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
    if (v == null) {
      _text(c, 'AVANT', Offset(size.width / 2, rect.bottom + 14), size: 10, color: Colors.white54);
    }

    for (final p in layout.parts) {
      if (p.kind == 'outline') continue;
      final r = Rect.fromPoints(pt(p.x0, p.y0), pt(p.x1, p.y1));
      switch (p.kind) {
        case 'hole':
          final ctr = r.center, rad = (r.shortestSide / 2).clamp(3.0, 400.0);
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

    final mk = mark;
    if (mk != null) {
      c.drawRect(
          Rect.fromPoints(pt(mk.left, mk.top), pt(mk.right, mk.bottom)),
          Paint()
            ..color = const Color(0xFFFFC107)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2);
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
      o.done != done ||
      o.view != view ||
      o.mark != mark;
}
