import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Which dimension a [BearingDiagram] points out.
enum BearingDim { none, bore, outer, width }

const String deepGroovePhoto = 'assets/images/deep_groove.jpg';

/// Technical drawing of a ball bearing with the dimension to measure (d, D or B) pointed out. No photo: a schematic is clearer.
class BearingDiagram extends StatelessWidget {
  const BearingDiagram(
      {super.key, this.highlight = BearingDim.none, this.size = 200});

  final BearingDim highlight;
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: highlight == BearingDim.width
            ? _SidePainter(scheme.primary, scheme.onSurfaceVariant)
            : _FacePainter(highlight, scheme.primary, scheme.onSurfaceVariant),
      ),
    );
  }
}

/// Technical-style face view: outer ring, inner ring, balls, with d or D dimensioned.
class _FacePainter extends CustomPainter {
  _FacePainter(this.dim, this.accent, this.line);

  final BearingDim dim;
  final Color accent;
  final Color line;

  @override
  void paint(Canvas canvas, Size s) {
    final c = s.center(Offset.zero);
    final rOut = s.width * 0.40;
    final rIn = rOut * 0.45;
    final stroke = Paint()
      ..color = line
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    canvas.drawCircle(c, rOut, Paint()..color = line.withValues(alpha: 0.12));
    canvas.drawCircle(
        c, rIn, Paint()..color = Colors.black.withValues(alpha: 0.35));
    canvas.drawCircle(c, rOut, stroke);
    canvas.drawCircle(c, rIn, stroke);
    final rMid = (rOut + rIn) / 2;
    canvas.drawCircle(c, rMid, stroke..strokeWidth = 1);
    for (var i = 0; i < 8; i++) {
      final a = i * math.pi / 4;
      canvas.drawCircle(c + Offset(math.cos(a), math.sin(a)) * rMid,
          (rOut - rIn) * 0.2, Paint()..color = line);
    }
    if (dim == BearingDim.bore) {
      _dimension(canvas, c - Offset(rIn, 0), c + Offset(rIn, 0), 'A', accent);
    } else if (dim == BearingDim.outer) {
      _dimension(canvas, c - Offset(rOut, 0), c + Offset(rOut, 0), 'B', accent);
    }
  }

  @override
  bool shouldRepaint(_FacePainter old) =>
      old.dim != dim || old.accent != accent || old.line != line;
}

void _dimension(Canvas canvas, Offset a, Offset b, String label, Color accent) {
  final p = Paint()
    ..color = accent
    ..strokeWidth = 4
    ..strokeCap = StrokeCap.round;
  canvas.drawLine(a, b, p);
  for (final e in [(a, 1.0), (b, -1.0)]) {
    canvas.drawLine(e.$1, e.$1 + Offset(e.$2 * 11, 7), p);
    canvas.drawLine(e.$1, e.$1 + Offset(e.$2 * 11, -7), p);
  }
  final tp = TextPainter(
    text: TextSpan(
        text: label,
        style: TextStyle(
            color: accent, fontSize: 26, fontWeight: FontWeight.bold)),
    textDirection: TextDirection.ltr,
  )..layout();
  tp.paint(
      canvas, Offset((a.dx + b.dx) / 2 - tp.width / 2, a.dy - tp.height - 6));
}

/// Bearing seen from the side: a block, with the width B pointed out.
class _SidePainter extends CustomPainter {
  _SidePainter(this.accent, this.line);

  final Color accent;
  final Color line;

  @override
  void paint(Canvas canvas, Size s) {
    final c = s.center(Offset.zero);
    final r = Rect.fromCenter(
        center: c - const Offset(0, 8),
        width: s.width * 0.3,
        height: s.height * 0.6);
    final rr = RRect.fromRectAndRadius(r, const Radius.circular(6));
    canvas.drawRRect(rr, Paint()..color = const Color(0xFF8E959B));
    canvas.drawRRect(
      rr,
      Paint()
        ..color = line
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    for (final f in [-0.2, 0.2]) {
      canvas.drawLine(
        Offset(r.left, c.dy - 8 + r.height * f),
        Offset(r.right, c.dy - 8 + r.height * f),
        Paint()
          ..color = Colors.black26
          ..strokeWidth = 1.5,
      );
    }
    final y = r.bottom + 18;
    final a = Offset(r.left, y);
    final b = Offset(r.right, y);
    final p = Paint()
      ..color = accent
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(a, b, p);
    for (final e in [(a, 1.0), (b, -1.0)]) {
      canvas.drawLine(e.$1, e.$1 + Offset(e.$2 * 10, 7), p);
      canvas.drawLine(e.$1, e.$1 + Offset(e.$2 * 10, -7), p);
    }
    final tp = TextPainter(
      text: TextSpan(
          text: 'C',
          style: TextStyle(
              color: accent, fontSize: 26, fontWeight: FontWeight.bold)),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset((a.dx + b.dx) / 2 - tp.width / 2, y + 6));
  }

  @override
  bool shouldRepaint(_SidePainter old) =>
      old.accent != accent || old.line != line;
}
