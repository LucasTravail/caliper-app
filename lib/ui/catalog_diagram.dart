import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Small drawings for the measures of seals, belts and springs: the part in grey, the dimension asked in blue.
class CatDiagram extends StatelessWidget {
  const CatDiagram(
      {super.key,
      required this.variant,
      required this.field,
      this.letter = ''});

  /// `oring`, `lip`, `toothed`, `vbelt`, `polyv` or `spring`.
  final String variant;

  /// The field being measured (`id`, `cs`, `d`, `D`, `B`, `pitch`, `thick`, `width`, `height`, `wire`, `outer`, `length`).
  final String field;
  final String letter;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      height: 170,
      width: double.infinity,
      child: CustomPaint(
        painter: _Painter(variant, field, letter, cs.primary,
            cs.onSurface.withValues(alpha: 0.55), cs.surfaceContainerHighest),
      ),
    );
  }
}

class _Painter extends CustomPainter {
  _Painter(
      this.variant, this.field, this.letter, this.hi, this.grey, this.fill);

  final String variant, field, letter;
  final Color hi, grey, fill;

  late final Paint _shape = Paint()
    ..color = grey
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2;
  late final Paint _body = Paint()..color = fill;
  late final Paint _arrow = Paint()
    ..color = hi
    ..style = PaintingStyle.stroke
    ..strokeWidth = 3
    ..strokeCap = StrokeCap.round;

  void _head(Canvas c, Offset tip, Offset from) {
    final a = math.atan2(tip.dy - from.dy, tip.dx - from.dx);
    final p = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(tip.dx - 9 * math.cos(a - 0.45), tip.dy - 9 * math.sin(a - 0.45))
      ..lineTo(tip.dx - 9 * math.cos(a + 0.45), tip.dy - 9 * math.sin(a + 0.45))
      ..close();
    c.drawPath(p, Paint()..color = hi);
  }

  void _dim(Canvas c, Offset a, Offset b) {
    c.drawLine(a, b, _arrow);
    _head(c, a, b);
    _head(c, b, a);
    if (letter.isNotEmpty) {
      final tp = TextPainter(
        text: TextSpan(
            text: letter,
            style: TextStyle(
                color: hi, fontSize: 20, fontWeight: FontWeight.bold)),
        textDirection: TextDirection.ltr,
      )..layout();
      final m = (a + b) / 2;
      final vertical = (a.dx - b.dx).abs() < (a.dy - b.dy).abs();
      tp.paint(
          c, vertical ? m + const Offset(8, -10) : m + const Offset(-6, -28));
    }
  }

  @override
  void paint(Canvas c, Size s) {
    final w = s.width, h = s.height, cx = w / 2, cy = h / 2;
    switch (variant) {
      case 'oring':
        final ro = h * 0.4, ri = h * 0.27;
        c.drawCircle(Offset(cx, cy), ro, _body);
        c.drawCircle(
            Offset(cx, cy), ri, Paint()..color = const Color(0x00000000));
        c.drawCircle(Offset(cx, cy), ro, _shape);
        c.drawCircle(Offset(cx, cy), ri, _shape);
        if (field == 'id') _dim(c, Offset(cx - ri, cy), Offset(cx + ri, cy));
        if (field == 'cs') {
          _dim(c, Offset(cx + ri + 2, cy - 14), Offset(cx + ro - 2, cy - 14));
        }
      case 'lip':
        final x0 = cx - 38, x1 = cx + 38, y0 = h * 0.08, y1 = h * 0.92;
        final r = Rect.fromLTRB(x0, y0, x1, y1);
        c.drawRect(r, _body);
        c.drawRect(r, _shape);
        final hole = Rect.fromLTRB(x0, h * 0.3, x1, h * 0.7);
        c.drawRect(hole, Paint()..color = const Color(0xFF101418));
        c.drawRect(hole, _shape);
        if (field == 'D') _dim(c, Offset(x0 - 14, y0), Offset(x0 - 14, y1));
        if (field == 'd') _dim(c, Offset(cx, h * 0.3), Offset(cx, h * 0.7));
        if (field == 'B') _dim(c, Offset(x0, y1 + 0), Offset(x1, y1 + 0));
      case 'toothed':
        if (field == 'width') {
          final r =
              Rect.fromCenter(center: Offset(cx, cy), width: 140, height: 70);
          c.drawRect(r, _body);
          c.drawRect(r, _shape);
          _dim(c, Offset(cx + 90, cy - 35), Offset(cx + 90, cy + 35));
          return;
        }
        final y = h * 0.62, back = y - 20, tw = 22.0, n = 7;
        final x0 = cx - n * tw / 2;
        c.drawRect(Rect.fromLTRB(x0, back - 14, x0 + n * tw, back), _body);
        final p = Path()..moveTo(x0, back);
        for (var i = 0; i < n; i++) {
          final a = x0 + i * tw;
          p
            ..lineTo(a + 3, y)
            ..lineTo(a + tw - 3, y)
            ..lineTo(a + tw, back);
        }
        c.drawPath(p, _body);
        c.drawPath(p, _shape);
        c.drawRect(Rect.fromLTRB(x0, back - 14, x0 + n * tw, back), _shape);
        if (field == 'pitch') {
          _dim(c, Offset(x0 + 2, y + 16), Offset(x0 + 5 * tw + 2, y + 16));
        }
        if (field == 'thick') {
          _dim(c, Offset(x0 - 12, back - 14), Offset(x0 - 12, y));
        }
      case 'vbelt':
        final top = h * 0.2, bot = h * 0.8, tw = 70.0, bw = 36.0;
        final p = Path()
          ..moveTo(cx - tw, top)
          ..lineTo(cx + tw, top)
          ..lineTo(cx + bw, bot)
          ..lineTo(cx - bw, bot)
          ..close();
        c.drawPath(p, _body);
        c.drawPath(p, _shape);
        if (field == 'width')
          _dim(c, Offset(cx - tw, top - 8), Offset(cx + tw, top - 8));
        if (field == 'height')
          _dim(c, Offset(cx + tw + 14, top), Offset(cx + tw + 14, bot));
      case 'polyv':
        final top = h * 0.3, y = h * 0.7, n = 8, rw = 18.0;
        final x0 = cx - n * rw / 2;
        c.drawRect(Rect.fromLTRB(x0, top, x0 + n * rw, top + 22), _body);
        final p = Path()..moveTo(x0, top + 22);
        for (var i = 0; i < n; i++) {
          p
            ..lineTo(x0 + i * rw + rw / 2, y)
            ..lineTo(x0 + (i + 1) * rw, top + 22);
        }
        c.drawPath(p, _body);
        c.drawPath(p, _shape);
        c.drawRect(Rect.fromLTRB(x0, top, x0 + n * rw, top + 22), _shape);
        if (field == 'pitch') {
          _dim(c, Offset(x0 + rw / 2, y + 14), Offset(x0 + 5.5 * rw, y + 14));
        }
        if (field == 'height')
          _dim(c, Offset(x0 - 12, top), Offset(x0 - 12, y));
      case 'spring':
        final x0 = cx - 34, x1 = cx + 34, y0 = h * 0.12, y1 = h * 0.88;
        final p = Path()..moveTo(x0, y0);
        const n = 7;
        for (var i = 0; i < n; i++) {
          final ya = y0 + (y1 - y0) * i / n, yb = y0 + (y1 - y0) * (i + 1) / n;
          p
            ..lineTo(x1, ya + (yb - ya) * 0.5)
            ..lineTo(x0, yb);
        }
        c.drawPath(
            p,
            Paint()
              ..color = grey
              ..style = PaintingStyle.stroke
              ..strokeWidth = 4);
        if (field == 'outer') _dim(c, Offset(x0, y0 - 6), Offset(x1, y0 - 6));
        if (field == 'length')
          _dim(c, Offset(x1 + 18, y0), Offset(x1 + 18, y1));
        if (field == 'wire') {
          final m = Offset(cx + 58, cy);
          c.drawCircle(m, 14, _body);
          c.drawCircle(m, 14, _shape);
          _dim(c, m + const Offset(-14, 0), m + const Offset(14, 0));
        }
    }
  }

  @override
  bool shouldRepaint(covariant _Painter o) =>
      o.variant != variant || o.field != field || o.letter != letter;
}
