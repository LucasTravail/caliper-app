import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../dxf/dxf.dart';
import '../models/plate.dart';

/// Colours of the groups of identical holes.
const List<Color> groupPalette = [
  Color(0xFFFFB74D),
  Color(0xFF64B5F6),
  Color(0xFFBA68C8),
  Color(0xFF81C784)
];

/// The outline of the plate: a rectangle with the corners rounded by [corners] (fractions of the width: top-left, top-right,
/// bottom-right, bottom-left), never more than half of the narrow side.
RRect plateRRect(Rect r, List<double> corners) {
  final cap = math.min(r.width, r.height) / 2;
  Radius rad(int i) =>
      Radius.circular((corners[i] * r.width).clamp(0.0, cap).toDouble());
  return RRect.fromRectAndCorners(r,
      topLeft: rad(0),
      topRight: rad(1),
      bottomRight: rad(2),
      bottomLeft: rad(3));
}

/// Schematic of the plate (no real sizes).
///
/// * Measuring: [current] = the arrow being measured (bold), [done] = already measured (dim); with [focus] the view
///   zooms on the current dimension so that a small hole stays readable.
/// * Analysis: [showArrows] false + [numbered] shows the holes found, numbered, identical ones in the same colour.
class PlateSchematic extends StatelessWidget {
  const PlateSchematic({
    super.key,
    required this.plan,
    this.current,
    this.done = const {},
    this.height = 260,
    this.focus = false,
    this.showArrows = true,
    this.numbered = false,
    this.dark = false,
  });

  final PlatePlan plan;
  final int? current;
  final Set<int> done;
  final double height;
  final bool focus;
  final bool showArrows;
  final bool numbered;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    return Container(
      height: height,
      width: double.infinity,
      decoration: dark
          ? BoxDecoration(
              color: Colors.black, borderRadius: BorderRadius.circular(12))
          : null,
      child: ClipRect(
        child: CustomPaint(
          painter: _SchematicPainter(plan, current, done, focus, showArrows,
              numbered, s.primary, s.onSurfaceVariant, s.outline),
        ),
      ),
    );
  }
}

class _SchematicPainter extends CustomPainter {
  _SchematicPainter(this.plan, this.current, this.done, this.focus,
      this.showArrows, this.numbered, this.accent, this.line, this.dim);

  final PlatePlan plan;
  final int? current;
  final Set<int> done;
  final bool focus, showArrows, numbered;
  final Color accent, line, dim;

  @override
  void paint(Canvas canvas, Size size) {
    const margin = 36.0;
    final avail = Size(size.width - 2 * margin, size.height - 2 * margin);
    final aspect = plan.plate.aspect;
    var w = avail.width, h = w / aspect;
    if (h > avail.height) {
      h = avail.height;
      w = h * aspect;
    }
    final origin = Offset((size.width - w) / 2, (size.height - h) / 2);
    Offset at(Offset n) => origin + Offset(n.dx * w, n.dy * h);

    // zoom on the dimension being measured
    var k =
        1.0; // 1 / zoom: keeps line widths and letters the same size on screen
    // (the plate's own width / height need the whole plate in view, so no zoom for them)
    if (focus &&
        current != null &&
        (plan.items[current!].hole >= 0 ||
            plan.items[current!].kind == MeasureKind.cornerRadius)) {
      final it = plan.items[current!];
      var r = Rect.fromPoints(at(it.from), at(it.to));
      if (it.hole >= 0) {
        final hole = plan.plate.holes[it.hole];
        r = r.expandToInclude(Rect.fromPoints(
            at(Offset(hole.x0, hole.y0)), at(Offset(hole.x1, hole.y1))));
      } else if (it.corners.isNotEmpty) {
        // a corner radius: show the whole corner, a square a bit bigger than the arc
        final c = it.corners.first, len = (at(it.to) - at(it.from)).distance;
        final cx = (c == 0 || c == 3) ? origin.dx : origin.dx + w;
        final cy = c < 2 ? origin.dy : origin.dy + h;
        r = r.expandToInclude(Rect.fromCenter(
            center: Offset(cx, cy), width: len * 2.2, height: len * 2.2));
      }
      final pad =
          math.max(r.shortestSide, math.min(r.longestSide * 0.2, 60)) * 0.6 +
              18;
      r = r.inflate(pad);
      final zoom = math
          .min(size.width / r.width, size.height / r.height)
          .clamp(1.0, 8.0);
      if (zoom > 1.05) {
        k = 1 / zoom;
        canvas.translate(size.width / 2, size.height / 2);
        canvas.scale(zoom);
        canvas.translate(-r.center.dx, -r.center.dy);
      }
    }

    final plateRect = plateRRect(origin & Size(w, h), plan.plate.corners);
    canvas.drawRRect(plateRect, Paint()..color = line.withValues(alpha: 0.15));
    canvas.drawRRect(
      plateRect,
      Paint()
        ..color = line
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5 * k,
    );

    final groups = plan.plate.similarGroups();
    Color? groupColor(int hole) {
      for (var g = 0; g < groups.length; g++) {
        if (groups[g].contains(hole))
          return groupPalette[g % groupPalette.length];
      }
      return null;
    }

    for (var i = 0; i < plan.plate.holes.length; i++) {
      final hole = plan.plate.holes[i];
      final r = Rect.fromPoints(
          at(Offset(hole.x0, hole.y0)), at(Offset(hole.x1, hole.y1)));
      final shape = RRect.fromRectAndRadius(
          r, Radius.circular(r.shortestSide / 2)); // circle or slot end
      canvas.drawRRect(
          shape, Paint()..color = Colors.black.withValues(alpha: 0.4));
      final gc = numbered ? groupColor(i) : null;
      canvas.drawRRect(
        shape,
        Paint()
          ..color = gc ?? line
          ..style = PaintingStyle.stroke
          ..strokeWidth = (gc != null ? 4 : 2) * k,
      );
      if (numbered)
        _text(canvas, '${i + 1}', r.center, gc ?? line,
            math.max(14, math.min(r.shortestSide * 0.6, 40)),
            center: true);
    }
    if (!showArrows) return;
    for (var i = 0; i < plan.items.length; i++) {
      final it = plan.items[i];
      if (it.kind == MeasureKind.thickness)
        continue; // no arrow: it is measured on the edge, not on the sketch
      final isCurrent = current == i;
      // while measuring: only the dimension being measured and the finished ones, the pending arrows would pile up
      if (current != null && !isCurrent && !done.contains(i)) continue;
      final color = isCurrent
          ? accent
          : (done.contains(i)
              ? dim
              : line.withValues(alpha: current == null ? 0.9 : 0.35));
      _arrow(canvas, at(it.from), at(it.to), it.letter, color,
          (isCurrent ? 4 : 2) * k, (isCurrent ? 24 : 16) * k);
    }
  }

  void _text(Canvas canvas, String s, Offset p, Color color, double size,
      {bool center = false}) {
    final tp = TextPainter(
      text: TextSpan(
          text: s,
          style: TextStyle(
              color: color, fontSize: size, fontWeight: FontWeight.bold)),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, center ? p - Offset(tp.width / 2, tp.height / 2) : p);
  }

  void _arrow(Canvas canvas, Offset a, Offset b, String label, Color color,
      double width, double fontSize) {
    final p = Paint()
      ..color = color
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(a, b, p);
    final d = b - a;
    if (d.distance < 0.5) return;
    final dir = d / d.distance;
    final n = Offset(-dir.dy, dir.dx);
    final head = math.min(10.0 * width / 2.5, d.distance / 3);
    for (final e in [(a, dir), (b, -dir)]) {
      canvas.drawLine(e.$1, e.$1 + e.$2 * head + n * head * 0.6, p);
      canvas.drawLine(e.$1, e.$1 + e.$2 * head - n * head * 0.6, p);
    }
    final tp = TextPainter(
      text: TextSpan(
          text: label,
          style: TextStyle(
              color: color, fontSize: fontSize, fontWeight: FontWeight.bold)),
      textDirection: TextDirection.ltr,
    )..layout();
    final mid = (a + b) / 2;
    // the label goes on the side of the arrow, away from the line
    final gap = fontSize * 0.15;
    final off = (dir.dx.abs() > dir.dy.abs())
        ? Offset(-tp.width / 2, -tp.height - gap)
        : Offset(gap * 2, -tp.height / 2);
    tp.paint(canvas, mid + off);
  }

  @override
  bool shouldRepaint(_SchematicPainter old) =>
      old.current != current ||
      old.done.length != done.length ||
      old.plan != plan ||
      old.focus != focus ||
      old.showArrows != showArrows ||
      old.numbered != numbered;
}

/// The plate seen from its edge, with the thickness pointed out: for the "thickness" measure, which has no place on the sketch.
class ThicknessDiagram extends StatelessWidget {
  const ThicknessDiagram({super.key, required this.letter, this.height = 200});

  final String letter;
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
          painter: _ThicknessPainter(letter, s.primary, s.onSurfaceVariant)),
    );
  }
}

class _ThicknessPainter extends CustomPainter {
  _ThicknessPainter(this.letter, this.accent, this.line);

  final String letter;
  final Color accent, line;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final slab = Rect.fromCenter(
        center: c, width: size.width * 0.62, height: size.height * 0.2);
    canvas.drawRect(slab, Paint()..color = line.withValues(alpha: 0.25));
    canvas.drawRect(
        slab,
        Paint()
          ..color = line
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5);
    final p = Paint()
      ..color = accent
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    final x = slab.right + 28;
    final a = Offset(x, slab.top), b = Offset(x, slab.bottom);
    canvas.drawLine(a, b, p);
    for (final e in [(a, 1.0), (b, -1.0)]) {
      canvas.drawLine(e.$1, e.$1 + Offset(-7, e.$2 * 11), p);
      canvas.drawLine(e.$1, e.$1 + Offset(7, e.$2 * 11), p);
    }
    // the jaws of the caliper, on each face
    for (final y in [slab.top - 14, slab.bottom + 14]) {
      canvas.drawLine(
          Offset(slab.left + 20, y),
          Offset(slab.right - 20, y),
          Paint()
            ..color = line.withValues(alpha: 0.5)
            ..strokeWidth = 5
            ..strokeCap = StrokeCap.round);
    }
    final tp = TextPainter(
      text: TextSpan(
          text: letter,
          style: TextStyle(
              color: accent, fontSize: 26, fontWeight: FontWeight.bold)),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(x + 14, c.dy - tp.height / 2));
  }

  @override
  bool shouldRepaint(_ThicknessPainter old) => old.letter != letter;
}

/// Preview of the final drawing (the DXF entities), fitted to the box, Y up.
class DxfPreview extends StatelessWidget {
  const DxfPreview({super.key, required this.entities, this.height = 280});

  final List<DxfEntity> entities;
  final double height;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    return Container(
      height: height,
      width: double.infinity,
      decoration: BoxDecoration(
          color: Colors.black, borderRadius: BorderRadius.circular(12)),
      child: CustomPaint(painter: _DxfPainter(entities, s.primary)),
    );
  }
}

/// The rectangle (minX, minY, maxX, maxY) that holds every entity, arcs included (their true extent, not their whole circle).
({double minX, double minY, double maxX, double maxY}) dxfBounds(
    List<DxfEntity> entities) {
  var minX = double.infinity, minY = double.infinity;
  var maxX = -double.infinity, maxY = -double.infinity;
  void add(double x, double y) {
    minX = math.min(minX, x);
    maxX = math.max(maxX, x);
    minY = math.min(minY, y);
    maxY = math.max(maxY, y);
  }

  for (final e in entities) {
    switch (e) {
      case DxfLine():
        add(e.x1, e.y1);
        add(e.x2, e.y2);
      case DxfCircle():
        add(e.cx - e.r, e.cy - e.r);
        add(e.cx + e.r, e.cy + e.r);
      case DxfArc():
        final a0 = e.startDeg % 360;
        var sweep = (e.endDeg % 360 - a0) % 360;
        if (sweep <= 0) sweep += 360;
        double rad(double d) => d * math.pi / 180;
        add(e.cx + e.r * math.cos(rad(a0)), e.cy + e.r * math.sin(rad(a0)));
        final a1 = a0 + sweep;
        add(e.cx + e.r * math.cos(rad(a1)), e.cy + e.r * math.sin(rad(a1)));
        // the extreme points of the circle that the arc passes through
        for (var q = 0; q < 8; q++) {
          final d = q * 90.0;
          if (d >= a0 && d <= a1) {
            add(e.cx + e.r * math.cos(rad(d)), e.cy + e.r * math.sin(rad(d)));
          }
        }
    }
  }
  if (minX > maxX) return (minX: 0, minY: 0, maxX: 1, maxY: 1);
  return (minX: minX, minY: minY, maxX: maxX, maxY: maxY);
}

class _DxfPainter extends CustomPainter {
  _DxfPainter(this.entities, this.color);

  final List<DxfEntity> entities;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final b = dxfBounds(entities);
    final w = math.max(b.maxX - b.minX, 1e-6),
        h = math.max(b.maxY - b.minY, 1e-6);
    final small = math.min(size.width, size.height);
    // a margin of 10 % (at least 6 px, at most 24 px): a thumbnail uses its whole square
    final m = (small * 0.10).clamp(6.0, 24.0);
    final k = math.min((size.width - 2 * m) / w, (size.height - 2 * m) / h);
    // centred in both directions, Y up
    final ox = (size.width - w * k) / 2 - b.minX * k;
    final oy = (size.height + h * k) / 2 + b.minY * k;
    Offset pt(double x, double y) => Offset(ox + x * k, oy - y * k);
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..isAntiAlias = true
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      // fine lines on a thumbnail, a bit more on a large view
      ..strokeWidth = small < 160 ? 1.2 : (small < 320 ? 1.6 : 2);
    for (final e in entities) {
      switch (e) {
        case DxfLine():
          canvas.drawLine(pt(e.x1, e.y1), pt(e.x2, e.y2), p);
        case DxfCircle():
          canvas.drawCircle(pt(e.cx, e.cy), e.r * k, p);
        case DxfArc():
          final rect = Rect.fromCircle(center: pt(e.cx, e.cy), radius: e.r * k);
          final start = e.startDeg % 360, end = e.endDeg % 360;
          var sweep = (end - start) % 360;
          if (sweep == 0) sweep = 360;
          // screen Y is flipped: a counter-clockwise DXF angle is the opposite sign on screen
          canvas.drawArc(
              rect, -start * math.pi / 180, -sweep * math.pi / 180, false, p);
      }
    }
  }

  @override
  bool shouldRepaint(_DxfPainter old) =>
      old.entities != entities || old.color != color;
}
