import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/box_project.dart';

/// A picture of a dimension to measure, for the ones the flat view of the board cannot show: a hole's diameter, the height of a
/// connector, the thickness of the board... drawn from the kind of dimension and what it belongs to, with the arrow in blue and the
/// jaws of the caliper to use written under it.
class FigureDiagram extends StatelessWidget {
  const FigureDiagram(
      {super.key, required this.figure, this.letter = '', this.height = 210});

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
    if (f.ctx == 'motor' && ['hole', 'pilot', 'flange'].contains(f.shape))
      return 'motor';
    if (f.shape == 'holesfar') return 'holesfar';
    if (f.shape == 'holesgap') return 'holesgap';
    if (f.kind == 'distance') return 'distance';
    if (f.kind == 'thickness') return 'slab';
    const round = ['screw', 'rod', 'cylinder', 'pipe', 'tube', 'shaft'];
    if (round.contains(f.shape) && f.kind == 'length') return 'rodlen';
    if (round.contains(f.shape)) return 'rod';
    if (f.shape == 'hole' &&
        (f.kind == 'diameter' || f.kind == 'width' || f.kind == 'length'))
      return 'hole';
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
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            gradient: const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xFF111820), Color(0xFF1C2630)]),
          ),
          child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: CustomPaint(painter: FigurePainter(f, letter, c.primary))),
        ),
        if (f != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.straighten, size: 16, color: c.primary),
              const SizedBox(width: 6),
              Flexible(
                  child: Text(jawsText(f.jaws),
                      style: Theme.of(context).textTheme.bodySmall)),
            ]),
          ),
      ],
    );
  }
}

/// The picture of a dimension: the object drawn like a clean technical illustration (steel shading, thin crisp outlines), the jaws of the
/// caliper holding it where they must, and the dimension line in the accent colour with its letter.
class FigurePainter extends CustomPainter {
  FigurePainter(this.f, this.letter, this.accent);

  final MeasureFigure? f;
  final String letter;
  final Color accent;

  /// The caliper itself is not drawn for now: the picture must stand on its own with the part and the dimension.
  static const showJaws = false;

  static const _edge = Color(0xFF0B0F14);
  static const _hi = Color(0xCCFFFFFF);

  static const _steel = [
    Color(0xFFE3E9F0),
    Color(0xFFB3BECA),
    Color(0xFF7C8997)
  ];
  static const _stock = [
    Color(0xFFC9B79A),
    Color(0xFFA8957A),
    Color(0xFF7D6C57)
  ]; // a neutral workpiece (wood / plastic)
  static const _pcb = [Color(0xFF2F8F68), Color(0xFF1E6A4B), Color(0xFF12402E)];

  List<Color> get _object => f?.shape == 'board'
      ? _pcb
      : (f?.shape == 'wall'
          ? const [Color(0xFFB9BEC4), Color(0xFF9AA0A8), Color(0xFF727980)]
          : _stock);

  Paint _fill(Rect r, List<Color> cs, {bool vertical = true}) => Paint()
    ..shader = LinearGradient(
      begin: vertical ? Alignment.topCenter : Alignment.centerLeft,
      end: vertical ? Alignment.bottomCenter : Alignment.centerRight,
      colors: cs,
    ).createShader(r);

  final Paint _line = Paint()
    ..color = _edge
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.4
    ..strokeJoin = StrokeJoin.round;

  void _shadow(Canvas c, Rect r, {double dy = 6, double blur = 8}) {
    c.drawRRect(
        RRect.fromRectAndRadius(
            r.shift(Offset(0, dy)).deflate(2), const Radius.circular(4)),
        Paint()
          ..color = const Color(0x66000000)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, blur));
  }

  /// A solid block with a lit top edge.
  void _block(Canvas c, Rect r, List<Color> cs,
      {double radius = 3, bool vertical = true}) {
    final rr = RRect.fromRectAndRadius(r, Radius.circular(radius));
    c.drawRRect(rr, _fill(r, cs, vertical: vertical));
    c.drawRRect(rr, _line);
    c.drawLine(
        r.topLeft + Offset(radius + 1, 1.5),
        r.topRight + Offset(-radius - 1, 1.5),
        Paint()
          ..color = _hi
          ..strokeWidth = 1);
  }

  void _poly(Canvas c, List<Offset> pts, List<Color> cs, Rect shade,
      {bool vertical = false}) {
    final path = Path()..addPolygon(pts, true);
    c.drawPath(path, _fill(shade, cs, vertical: vertical));
    c.drawPath(path, _line);
  }

  void _text(Canvas c, String t, Offset at,
      {Color color = const Color(0xB3FFFFFF),
      double size = 12,
      FontWeight w = FontWeight.w500}) {
    final tp = TextPainter(
        text: TextSpan(
            text: t,
            style: TextStyle(color: color, fontSize: size, fontWeight: w)),
        textDirection: TextDirection.ltr)
      ..layout();
    tp.paint(c, at - Offset(tp.width / 2, tp.height / 2));
  }

  void _badge(Canvas c, Offset at, String label) {
    final text = label.isEmpty ? '?' : label;
    c.drawCircle(at, 13, Paint()..color = accent);
    c.drawCircle(
        at,
        13,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5);
    _text(c, text, at, color: Colors.white, size: 15, w: FontWeight.w800);
  }

  /// A dimension line between [a] and [b] (ISO style: thin extension lines from the object, a line with two sharp arrowheads) with
  /// the letter in a badge at its middle. [side] pushes the line away from the object along its normal.
  void _dim(Canvas c, Offset a, Offset b,
      {Offset? from1, Offset? from2, bool badge = true}) {
    final d = b - a;
    final len = d.distance;
    if (len < 1) return;
    final u = d / len;
    final ext = Paint()
      ..color = const Color(0x99FFFFFF)
      ..strokeWidth = 1;
    if (from1 != null)
      c.drawLine(from1 + (a - from1) / (a - from1).distance * 3,
          a + (a - from1) / (a - from1).distance * 6, ext);
    if (from2 != null)
      c.drawLine(from2 + (b - from2) / (b - from2).distance * 3,
          b + (b - from2) / (b - from2).distance * 6, ext);
    final line = Paint()
      ..color = accent
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    c.drawLine(a, b, line);
    for (final (tip, dir) in [(a, u), (b, -u)]) {
      final n = Offset(-dir.dy, dir.dx);
      final path = Path()
        ..moveTo(tip.dx, tip.dy)
        ..lineTo(tip.dx + dir.dx * 12 + n.dx * 3.6,
            tip.dy + dir.dy * 12 + n.dy * 3.6)
        ..lineTo(tip.dx + dir.dx * 12 - n.dx * 3.6,
            tip.dy + dir.dy * 12 - n.dy * 3.6)
        ..close();
      c.drawPath(path, Paint()..color = accent);
    }
    if (badge) _badge(c, (a + b) / 2, letter);
  }

  /// The caliper seen from the front holding something between x = [xl] and [xr] with its big jaws: the beam above, the fixed jaw on
  /// the left, the sliding jaw on the right. [top] = y of the beam, [bottom] = where the jaw tips end.
  void _outerJaws(Canvas c, double xl, double xr, double top, double bottom) {
    if (!showJaws)
      return; // the drawing shows the part and the dimension, not the tool
    const jawW = 22.0, beamH = 22.0;
    final beam = Rect.fromLTRB(xl - 22, top, xr + 50, top + beamH);
    _shadow(c, beam, dy: 4, blur: 6);
    // the sliding body
    final slider = Rect.fromLTRB(xr, top - 7, xr + 42, top + beamH + 9);
    final jawL = [
      Offset(xl - jawW, top),
      Offset(xl, top),
      Offset(xl, bottom),
      Offset(xl - 5, bottom + 7),
      Offset(xl - jawW, bottom - 14)
    ];
    final jawR = [
      Offset(xr, top),
      Offset(xr + jawW, top),
      Offset(xr + jawW, bottom - 14),
      Offset(xr + 5, bottom + 7),
      Offset(xr, bottom)
    ];
    _block(c, beam, _steel, radius: 2);
    // the scale
    final tick = Paint()
      ..color = const Color(0xFF39434E)
      ..strokeWidth = 1;
    for (var x = beam.left + 6; x < slider.left - 4; x += 6) {
      final long = ((x - beam.left) ~/ 6) % 5 == 0;
      c.drawLine(Offset(x, beam.bottom),
          Offset(x, beam.bottom - (long ? 8 : 5)), tick);
    }
    _poly(c, jawL, _steel, Rect.fromLTRB(xl - jawW, top, xl, bottom),
        vertical: false);
    _poly(c, jawR, _steel, Rect.fromLTRB(xr, top, xr + jawW, bottom),
        vertical: false);
    _block(c, slider,
        const [Color(0xFFCBD3DC), Color(0xFF96A2AF), Color(0xFF66727F)],
        radius: 4);
    c.drawCircle(Offset(slider.center.dx, slider.center.dy), 5,
        Paint()..color = const Color(0xFF3A4550));
    c.drawCircle(Offset(slider.center.dx, slider.center.dy), 5, _line);
  }

  /// The same, turned so that it measures a height at x = [x]: the object is on its left, the beam on its right.
  void _outerJawsVertical(
      Canvas c, double x, double yTop, double yBottom, double reach) {
    c.save();
    c.translate(x, 0);
    c.rotate(math.pi / 2);
    _outerJaws(c, yTop, yBottom, -reach, -2);
    c.restore();
  }

  /// A stepper motor seen from the front (square flange, round pilot, shaft, four holes), or a plate with two holes, with ONE dimension
  /// drawn exactly where it is measured: [what] = holesfar (outer edge of one hole to the outer edge of the other), holesgap
  /// (the material between the two holes), hole (diameter of a hole), pilot (diameter of the round boss), flange (width of the square).
  /// The holes and the edges concerned are circled in the accent colour so the picture needs no explanation.
  void _motor(Canvas c, Size s, String what) {
    final cx = s.width / 2;
    final body =
        Rect.fromCenter(center: Offset(cx, 102), width: 132, height: 132);
    _shadow(c, body);
    // flange with cut corners, like a real NEMA motor
    final cut = 14.0;
    final flange = Path()
      ..moveTo(body.left + cut, body.top)
      ..lineTo(body.right - cut, body.top)
      ..lineTo(body.right, body.top + cut)
      ..lineTo(body.right, body.bottom - cut)
      ..lineTo(body.right - cut, body.bottom)
      ..lineTo(body.left + cut, body.bottom)
      ..lineTo(body.left, body.bottom - cut)
      ..lineTo(body.left, body.top + cut)
      ..close();
    c.drawPath(
        flange,
        _fill(body,
            const [Color(0xFF9AA4B0), Color(0xFF69737E), Color(0xFF424A53)]));
    c.drawPath(flange, _line);
    final mid = body.center;
    const pr = 32.0, hr = 7.5;
    final ring = Rect.fromCircle(center: mid, radius: pr);
    c.drawCircle(mid, pr, _fill(ring, _steel));
    c.drawCircle(mid, pr, _line);
    c.drawCircle(
        mid,
        pr - 6,
        Paint()
          ..color = const Color(0x22000000)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1);
    // the shaft with its flat
    final sh = Path()
      ..addArc(Rect.fromCircle(center: mid, radius: 9), -math.pi / 2 + 0.55,
          math.pi * 2 - 1.1)
      ..close();
    c.drawPath(sh, Paint()..color = const Color(0xFFEEF2F6));
    c.drawPath(sh, _line);
    const inset = 21.0;
    final holes = [
      Offset(body.left + inset, body.top + inset),
      Offset(body.right - inset, body.top + inset),
      Offset(body.left + inset, body.bottom - inset),
      Offset(body.right - inset, body.bottom - inset),
    ];
    final mark = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4;
    for (var i = 0; i < holes.length; i++) {
      final h = holes[i];
      c.drawCircle(h, hr, Paint()..color = const Color(0xFF0C1015));
      c.drawCircle(
          h,
          hr,
          Paint()
            ..color = const Color(0xFFDCE3EA)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6);
      if ((what == 'holesfar' || what == 'holesgap') && i >= 2)
        c.drawCircle(h, hr + 4, mark);
    }
    final y = body.bottom - inset, xl = holes[2].dx, xr = holes[3].dx;
    final dimY = body.bottom + 22;
    switch (what) {
      case 'holesfar':
        _dim(c, Offset(xl - hr, dimY), Offset(xr + hr, dimY),
            from1: Offset(xl - hr, y + 2), from2: Offset(xr + hr, y + 2));
        _text(c, 'du bord gauche du trou gauche\nau bord droit du trou droit',
            Offset(cx, 14),
            size: 11);
      case 'holesgap':
        _dim(c, Offset(xl + hr, dimY), Offset(xr - hr, dimY),
            from1: Offset(xl + hr, y + 2), from2: Offset(xr - hr, y + 2));
        _text(
            c,
            'la matiere entre les deux trous\n(du bord droit du trou gauche au bord gauche du trou droit)',
            Offset(cx, 14),
            size: 11);
      case 'hole':
        final h = holes[0];
        c.drawCircle(h, hr + 4, mark);
        _dim(c, Offset(h.dx - hr, body.top - 12),
            Offset(h.dx + hr, body.top - 12),
            from1: Offset(h.dx - hr, h.dy - 2),
            from2: Offset(h.dx + hr, h.dy - 2));
        _text(c, 'diametre d\'un trou de fixation', Offset(cx, 8), size: 11);
      case 'pilot':
        c.drawCircle(mid, pr + 4, mark);
        _dim(c, Offset(mid.dx - pr, dimY), Offset(mid.dx + pr, dimY),
            from1: Offset(mid.dx - pr, mid.dy + 4),
            from2: Offset(mid.dx + pr, mid.dy + 4));
        _text(c, 'diametre du rond central (pilote)', Offset(cx, 14), size: 11);
      default: // flange
        _dim(c, Offset(body.left, dimY), Offset(body.right, dimY),
            from1: Offset(body.left, body.bottom - cut),
            from2: Offset(body.right, body.bottom - cut));
        _text(c, 'largeur de la bride (carre)', Offset(cx, 14), size: 11);
    }
  }

  /// The same for a plain plate with two holes (no motor).
  void _plateHoles(Canvas c, Size s, bool far) {
    final cx = s.width / 2;
    final body = Rect.fromCenter(
        center: Offset(cx, 100), width: s.width * 0.8, height: 90);
    _shadow(c, body);
    _block(c, body, _object, radius: 6);
    const r = 11.0;
    final dx = s.width * 0.2, y = body.center.dy;
    final xl = cx - dx, xr = cx + dx;
    final mark = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4;
    for (final x in [xl, xr]) {
      c.drawCircle(Offset(x, y), r, Paint()..color = const Color(0xFF0C1015));
      c.drawCircle(
          Offset(x, y),
          r,
          Paint()
            ..color = const Color(0xFFDCE3EA)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6);
      c.drawCircle(Offset(x, y), r + 4, mark);
    }
    final dimY = body.bottom + 22;
    final a = far ? xl - r : xl + r, b = far ? xr + r : xr - r;
    _dim(c, Offset(a, dimY), Offset(b, dimY),
        from1: Offset(a, y + 2), from2: Offset(b, y + 2));
    _text(
        c,
        far
            ? 'du bord exterieur d\'un trou\nau bord exterieur de l\'autre'
            : 'la matiere entre les deux trous',
        Offset(cx, 14),
        size: 11);
  }

  @override
  void paint(Canvas c, Size s) {
    final cx = s.width / 2, cy = s.height / 2;
    switch (FigureDiagram.drawingOf(f)) {
      case 'hole':
        // a plate seen from above with the hole, and the small jaws inside it
        final plate = Rect.fromCenter(
            center: Offset(cx, cy + 6),
            width: s.width * 0.74,
            height: s.height * 0.74);
        _shadow(c, plate);
        _block(c, plate, _object, radius: 6);
        final ctr = Offset(cx, plate.center.dy + 6);
        const r = 44.0;
        c.drawCircle(ctr, r, Paint()..color = const Color(0xFF0C1015));
        c.drawCircle(
            ctr,
            r,
            Paint()
              ..shader = LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: const [Color(0xFF3A444F), Color(0xFFE6ECF2)])
                  .createShader(Rect.fromCircle(center: ctr, radius: r))
              ..style = PaintingStyle.stroke
              ..strokeWidth = 3);
        c.drawCircle(ctr, r + 1.5, _line);
        _dim(
            c, Offset(ctr.dx - r, ctr.dy + 22), Offset(ctr.dx + r, ctr.dy + 22),
            from1: Offset(ctr.dx - r, ctr.dy + 4),
            from2: Offset(ctr.dx + r, ctr.dy + 4));
        _text(c, 'vue de dessus', Offset(cx, 12), size: 11);
      case 'holesfar':
      case 'holesgap':
        if (f?.ctx == 'motor') {
          _motor(c, s, FigureDiagram.drawingOf(f));
        } else {
          _plateHoles(c, s, FigureDiagram.drawingOf(f) == 'holesfar');
        }
      case 'motor':
        _motor(c, s, f!.shape);
      case 'distance':
        final plate = Rect.fromCenter(
            center: Offset(cx, cy + 4),
            width: s.width * 0.8,
            height: s.height * 0.56);
        _shadow(c, plate);
        _block(c, plate, _object, radius: 6);
        final h1 = Offset(plate.left + plate.width * 0.28, plate.center.dy),
            h2 = Offset(plate.left + plate.width * 0.72, plate.center.dy);
        for (final h in [h1, h2]) {
          c.drawCircle(h, 15, Paint()..color = const Color(0xFF0C1015));
          c.drawCircle(
              h,
              15,
              Paint()
                ..color = const Color(0xFFDCE3EA)
                ..style = PaintingStyle.stroke
                ..strokeWidth = 2);
          final dash = Paint()
            ..color = const Color(0xCCFFFFFF)
            ..strokeWidth = 1;
          c.drawLine(h - const Offset(0, 26), h + const Offset(0, 26), dash);
          c.drawLine(h - const Offset(26, 0), h + const Offset(26, 0), dash);
        }
        _dim(c, Offset(h1.dx, plate.bottom + 16),
            Offset(h2.dx, plate.bottom + 16),
            from1: Offset(h1.dx, h1.dy + 26), from2: Offset(h2.dx, h2.dy + 26));
        _text(c, 'entraxe : centre a centre', Offset(cx, 14), size: 11);
      case 'side':
        // a block on a base, seen from the side: its height, with the jaws on its right
        final base = Rect.fromLTWH(s.width * 0.1, 136, s.width * 0.8, 20);
        final block = Rect.fromLTWH(s.width * 0.26, 52, s.width * 0.26, 84);
        _shadow(c, base);
        _block(c, base, _pcb);
        _block(c, block, _object, radius: 4);
        final x = block.right + 18;
        _dim(c, Offset(block.left - 20, block.top),
            Offset(block.left - 20, block.bottom),
            from1: Offset(block.left, block.top),
            from2: Offset(block.left, block.bottom));
        _outerJawsVertical(c, block.right, block.top, block.bottom, 66);
        if (x > 0) _text(c, 'vue de cote', Offset(cx, 12), size: 11);
      case 'slab':
        // a plate seen from its edge: its thickness, held between the jaws
        final plate = Rect.fromCenter(
            center: Offset(cx - 30, cy + 4), width: s.width * 0.55, height: 26);
        _shadow(c, plate);
        _block(c, plate, _object, radius: 2);
        _outerJawsVertical(
            c, plate.left + plate.width * 0.7, plate.top, plate.bottom, 60);
        _dim(c, Offset(plate.left - 22, plate.top),
            Offset(plate.left - 22, plate.bottom),
            from1: Offset(plate.left, plate.top),
            from2: Offset(plate.left, plate.bottom));
        _text(c, 'tranche', Offset(cx, 12), size: 11);
      case 'rod':
        // a round part (screw, rod, pipe) seen from the side, pinched by the jaws across its diameter
        final rod =
            Rect.fromLTRB(s.width * 0.1, cy - 8, s.width * 0.62, cy + 32);
        _shadow(c, rod, dy: 8);
        c.drawRRect(
            RRect.fromRectAndRadius(rod, const Radius.circular(3)),
            Paint()
              ..shader = LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: const [
                    Color(0xFF59636E),
                    Color(0xFFF1F5F9),
                    Color(0xFFB9C3CE),
                    Color(0xFF59636E)
                  ],
                  stops: const [
                    0,
                    0.3,
                    0.65,
                    1
                  ]).createShader(rod));
        c.drawRRect(
            RRect.fromRectAndRadius(rod, const Radius.circular(3)), _line);
        // the thread of a screw
        if (f?.shape == 'screw') {
          final th = Paint()
            ..color = const Color(0x553A444F)
            ..strokeWidth = 1.4;
          for (var x = rod.left + 14; x < rod.right - 6; x += 9) {
            c.drawLine(
                Offset(x, rod.top + 1), Offset(x + 6, rod.bottom - 1), th);
          }
        }
        final jx = rod.right;
        _outerJawsVertical(c, jx, rod.top, rod.bottom, 52);
        _dim(c, Offset(rod.left + 36, rod.top),
            Offset(rod.left + 36, rod.bottom),
            badge: true);
        _text(c, 'diametre', Offset(cx, 12), size: 11);
      case 'rodlen':
        final rod = Rect.fromCenter(
            center: Offset(cx - 6, cy + 24), width: s.width * 0.58, height: 32);
        _shadow(c, rod, dy: 8);
        c.drawRRect(
            RRect.fromRectAndRadius(rod, const Radius.circular(3)),
            Paint()
              ..shader = LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: const [
                    Color(0xFF59636E),
                    Color(0xFFF1F5F9),
                    Color(0xFFB9C3CE),
                    Color(0xFF59636E)
                  ],
                  stops: const [
                    0,
                    0.3,
                    0.65,
                    1
                  ]).createShader(rod));
        c.drawRRect(
            RRect.fromRectAndRadius(rod, const Radius.circular(3)), _line);
        _outerJaws(c, rod.left, rod.right, rod.top - 52, rod.top + 12);
        _dim(c, Offset(rod.left, rod.bottom + 20),
            Offset(rod.right, rod.bottom + 20),
            from1: Offset(rod.left, rod.bottom),
            from2: Offset(rod.right, rod.bottom));
        _text(c, 'longueur', Offset(cx, 12), size: 11);
      case 'top':
        final horizontal = f?.kind != 'length';
        final w = s.width * 0.46, h = s.height * 0.34;
        final r = Rect.fromCenter(
            center: Offset(cx - 30, horizontal ? cy + 22 : cy - 8),
            width: horizontal ? w : h * 1.25,
            height: horizontal ? h : w * 0.62);
        _shadow(c, r);
        if (f?.shape == 'slot') {
          final rr = RRect.fromRectAndRadius(r, Radius.circular(r.height / 2));
          c.drawRRect(rr, Paint()..color = const Color(0xFF0C1015));
          c.drawRRect(
              rr,
              Paint()
                ..color = const Color(0xFFDCE3EA)
                ..style = PaintingStyle.stroke
                ..strokeWidth = 2.5);
        } else {
          _block(c, r, f?.shape == 'connector' ? _steel : _object, radius: 4);
        }
        if (horizontal) {
          _outerJaws(c, r.left, r.right, r.top - 40, r.top + r.height * 0.55);
          _dim(c, Offset(r.left, r.bottom + 18), Offset(r.right, r.bottom + 18),
              from1: Offset(r.left, r.bottom),
              from2: Offset(r.right, r.bottom));
        } else {
          _outerJawsVertical(c, r.right, r.top, r.bottom, 64);
          _dim(c, Offset(r.left - 18, r.top), Offset(r.left - 18, r.bottom),
              from1: Offset(r.left, r.top), from2: Offset(r.left, r.bottom));
        }
        _text(c, 'vue de dessus', Offset(cx, 12), size: 11);
      default:
        // no picture for this one: a ruler
        final p = Paint()
          ..color = const Color(0x88FFFFFF)
          ..strokeWidth = 2;
        c.drawLine(Offset(s.width * 0.15, cy), Offset(s.width * 0.85, cy), p);
        for (var i = 0; i <= 10; i++) {
          final x = s.width * 0.15 + s.width * 0.7 * i / 10;
          c.drawLine(Offset(x, cy), Offset(x, cy + (i % 5 == 0 ? 18 : 10)), p);
        }
        _text(c, 'Mesurez avec le pied a coulisse', Offset(cx, cy - 30),
            size: 14);
    }
  }

  @override
  bool shouldRepaint(covariant FigurePainter o) =>
      o.f != f || o.letter != letter || o.accent != accent;
}
