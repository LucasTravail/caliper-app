import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/box_project.dart';

/// A picture of a dimension to measure, for the ones the flat view of the board cannot show: a hole's diameter, the height of a
/// connector, the thickness of the board... drawn from the kind of dimension and what it belongs to, with the arrow in blue and the
/// jaws of the caliper to use written under it.
class FigureDiagram extends StatelessWidget {
  const FigureDiagram({super.key, required this.figure, this.letter = '', this.height = 190});

  final MeasureFigure? figure;
  final String letter;
  final double height;

  /// "Becs exterieurs" ...: which part of the caliper to use.
  static String jawsText(String jaws) => switch (jaws) {
        'inner' => 'Petits becs du haut (mesure interieure)',
        'depth' => 'Tige de profondeur, a l\'arriere du pied a coulisse',
        _ => 'Grands becs (mesure exterieure)',
      };

  /// Which of the drawings fits: `hole`, `distance`, `top` (a shape seen from above), `side` (a block seen from the side),
  /// `slab` (the thickness of a board) or `generic`.
  static String drawingOf(MeasureFigure? f) {
    if (f == null) return 'generic';
    if (f.kind == 'distance') return 'distance';
    if (f.kind == 'thickness') return 'slab';
    if (f.shape == 'hole' && (f.kind == 'diameter' || f.kind == 'width' || f.kind == 'length')) return 'hole';
    if (f.kind == 'height' || f.kind == 'depth') return 'side';
    if (f.kind == 'diameter') return 'hole';
    return 'top';
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final f = figure;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          height: height,
          width: double.infinity,
          decoration: BoxDecoration(color: Colors.black, borderRadius: BorderRadius.circular(12)),
          child: CustomPaint(painter: _FigurePainter(f, letter, c.primary)),
        ),
        if (f != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.straighten, size: 16, color: c.primary),
              const SizedBox(width: 6),
              Flexible(child: Text(jawsText(f.jaws), style: Theme.of(context).textTheme.bodySmall)),
            ]),
          ),
      ],
    );
  }
}

class _FigurePainter extends CustomPainter {
  _FigurePainter(this.f, this.letter, this.accent);

  final MeasureFigure? f;
  final String letter;
  final Color accent;

  static const _pcb = Color(0xFF14382B);
  static const _pcbEdge = Color(0xFF3E8F6B);
  static const _gold = Color(0xFFD9B44A);

  late final Paint _arrow = Paint()
    ..color = accent
    ..style = PaintingStyle.stroke
    ..strokeWidth = 3.5
    ..strokeCap = StrokeCap.round;

  void _head(Canvas c, Offset tip, Offset from) {
    final a = math.atan2(tip.dy - from.dy, tip.dx - from.dx);
    final p = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(tip.dx - 11 * math.cos(a - 0.45), tip.dy - 11 * math.sin(a - 0.45))
      ..lineTo(tip.dx - 11 * math.cos(a + 0.45), tip.dy - 11 * math.sin(a + 0.45))
      ..close();
    c.drawPath(p, Paint()..color = accent);
  }

  /// A dimension arrow between [a] and [b], with the little feet of a dimension line and the letter beside it.
  void _dim(Canvas c, Offset a, Offset b, {String? label}) {
    c.drawLine(a, b, _arrow);
    _head(c, a, b);
    _head(c, b, a);
    final d = b - a;
    final n = d.distance < 1 ? const Offset(0, -1) : Offset(-d.dy, d.dx) / d.distance;
    final feet = Paint()
      ..color = accent.withValues(alpha: 0.6)
      ..strokeWidth = 1.5;
    c.drawLine(a + n * 12, a - n * 12, feet);
    c.drawLine(b + n * 12, b - n * 12, feet);
    final text = label ?? letter;
    if (text.isNotEmpty) {
      final tp = TextPainter(
        text: TextSpan(text: text, style: TextStyle(color: accent, fontSize: 22, fontWeight: FontWeight.bold)),
        textDirection: TextDirection.ltr,
      )..layout();
      final m = (a + b) / 2 + n * 24;
      tp.paint(c, m - Offset(tp.width / 2, tp.height / 2));
    }
  }

  void _label(Canvas c, String t, Offset at, {Color color = Colors.white60, double size = 12}) {
    final tp = TextPainter(
      text: TextSpan(text: t, style: TextStyle(color: color, fontSize: size)),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(c, at - Offset(tp.width / 2, tp.height / 2));
  }

  void _board(Canvas c, Rect r) {
    final rr = RRect.fromRectAndRadius(r, const Radius.circular(8));
    c.drawRRect(rr, Paint()..color = _pcb);
    c.drawRRect(
        rr,
        Paint()
          ..color = _pcbEdge
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2);
  }

  void _hole(Canvas c, Offset ctr, double r) {
    c.drawCircle(ctr, r, Paint()..color = Colors.black);
    c.drawCircle(
        ctr,
        r,
        Paint()
          ..color = _gold
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5);
  }

  void _centerCross(Canvas c, Offset ctr, double s) {
    final p = Paint()
      ..color = Colors.white54
      ..strokeWidth = 1.2;
    c.drawLine(ctr - Offset(s, 0), ctr + Offset(s, 0), p);
    c.drawLine(ctr - Offset(0, s), ctr + Offset(0, s), p);
  }

  /// The assistant's own drawing of the object, on its 200 x 100 canvas, scaled to fit, with the arrow of the dimension.
  void _paintDrawing(Canvas c, Size s, FigureDrawing d) {
    final k = math.min((s.width - 24) / 200, (s.height - 34) / 100);
    final origin = Offset((s.width - 200 * k) / 2, (s.height - 100 * k) / 2 - 8);
    Offset p(double x, double y) => origin + Offset(x * k, y * k);
    Rect box(DrawnShape h) => Rect.fromPoints(p(h.x1, h.y1), p(h.x2, h.y2));
    final line = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    for (final h in d.shapes) {
      switch (h.type) {
        case 'line':
          c.drawLine(p(h.x1, h.y1), p(h.x2, h.y2), line);
        case 'ellipse':
          final r = box(h);
          c.drawOval(r, Paint()..color = h.fill ? const Color(0xFF8A929C) : const Color(0xFF2A3038));
          c.drawOval(r, line);
        default:
          final r = box(h);
          final rr = RRect.fromRectAndRadius(r, Radius.circular(h.round ? math.min(r.width, r.height) / 2 : 3));
          c.drawRRect(rr, Paint()..color = h.fill ? const Color(0xFF8A929C) : const Color(0xFF2A3038));
          c.drawRRect(rr, line);
      }
    }
    _dim(c, p(d.dim.x1, d.dim.y1), p(d.dim.x2, d.dim.y2));
    if (d.caption.isNotEmpty) _label(c, d.caption, Offset(s.width / 2, s.height - 12));
  }

  @override
  void paint(Canvas c, Size s) {
    final cx = s.width / 2, cy = s.height / 2;
    final d = f?.drawing;
    if (d != null) return _paintDrawing(c, s, d);
    switch (FigureDiagram.drawingOf(f)) {
      case 'hole':
        // a corner of the board seen from above, with the hole to measure
        _board(c, Rect.fromCenter(center: Offset(cx, cy), width: s.width * 0.8, height: s.height * 0.78));
        final ctr = Offset(cx, cy);
        _hole(c, ctr, 34);
        _dim(c, ctr - const Offset(34, 0), ctr + const Offset(34, 0), label: letter.isEmpty ? 'Ø' : letter);
        _label(c, 'vue de dessus', Offset(cx, s.height - 12));
      case 'distance':
        final r = Rect.fromCenter(center: Offset(cx, cy), width: s.width * 0.82, height: s.height * 0.78);
        _board(c, r);
        final ctr = Offset(r.left + r.width * 0.55, cy);
        _hole(c, ctr, 18);
        _centerCross(c, ctr, 26);
        _dim(c, Offset(r.left, cy + 36), Offset(ctr.dx, cy + 36));
        _label(c, 'vue de dessus', Offset(cx, s.height - 12));
      case 'side':
        // the board seen from the side, with a block on it (a connector, a component)
        final slab = Rect.fromLTWH(s.width * 0.1, cy + 38, s.width * 0.8, 18);
        c.drawRect(slab, Paint()..color = _pcb);
        c.drawRect(slab, Paint()..color = _pcbEdge..style = PaintingStyle.stroke..strokeWidth = 2);
        final block = Rect.fromLTWH(cx - 52, slab.top - 76, 104, 76);
        c.drawRect(block, Paint()..color = const Color(0xFFB8BEC6));
        c.drawRect(block, Paint()..color = Colors.white..style = PaintingStyle.stroke..strokeWidth = 1.5);
        _dim(c, Offset(block.right + 26, block.top), Offset(block.right + 26, block.bottom));
        _label(c, 'vue de cote', Offset(cx, s.height - 12));
      case 'slab':
        // the board seen from the side, thickness exaggerated
        final slab = Rect.fromCenter(center: Offset(cx, cy), width: s.width * 0.75, height: 30);
        c.drawRect(slab, Paint()..color = _pcb);
        c.drawRect(slab, Paint()..color = _pcbEdge..style = PaintingStyle.stroke..strokeWidth = 2);
        _dim(c, Offset(slab.right + 28, slab.top), Offset(slab.right + 28, slab.bottom));
        _label(c, 'epaisseur de la carte (tranche)', Offset(cx, s.height - 12));
      case 'top':
        final horizontal = f?.kind != 'length';
        final r = Rect.fromCenter(center: Offset(cx, cy), width: s.width * 0.62, height: s.height * 0.5);
        if (f?.shape == 'slot') {
          final rr = RRect.fromRectAndRadius(r, Radius.circular(r.height / 2));
          c.drawRRect(rr, Paint()..color = Colors.black);
          c.drawRRect(rr, Paint()..color = _gold..style = PaintingStyle.stroke..strokeWidth = 2.5);
        } else if (f?.shape == 'connector') {
          c.drawRect(r, Paint()..color = const Color(0xFFB8BEC6));
          c.drawRect(r, Paint()..color = Colors.white..style = PaintingStyle.stroke..strokeWidth = 1.5);
        } else {
          _board(c, r);
        }
        if (horizontal) {
          _dim(c, Offset(r.left, r.bottom + 28), Offset(r.right, r.bottom + 28));
        } else {
          _dim(c, Offset(r.right + 28, r.top), Offset(r.right + 28, r.bottom));
        }
        _label(c, 'vue de dessus', Offset(cx, s.height - 12));
      default:
        // no picture for this one: the ruler alone
        final p = Paint()
          ..color = Colors.white38
          ..strokeWidth = 2;
        c.drawLine(Offset(s.width * 0.15, cy), Offset(s.width * 0.85, cy), p);
        for (var i = 0; i <= 10; i++) {
          final x = s.width * 0.15 + s.width * 0.7 * i / 10;
          c.drawLine(Offset(x, cy), Offset(x, cy + (i % 5 == 0 ? 18 : 10)), p);
        }
        _label(c, 'Mesurez avec le pied a coulisse', Offset(cx, cy - 30), size: 14);
    }
  }

  @override
  bool shouldRepaint(covariant _FigurePainter o) => o.f != f || o.letter != letter || o.accent != accent;
}
