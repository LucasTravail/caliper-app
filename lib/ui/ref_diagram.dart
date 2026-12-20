import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../ai/cad_client.dart';
import '../models/gear.dart';
import 'gear_widgets.dart';

/// The picture of a dimension drawn on the model of the real object the assistant made (motor, board...): the object in 3D, which
/// the user can turn, and the dimension between its two points, in the accent colour with its letter.
class RefDiagram extends StatelessWidget {
  const RefDiagram(
      {super.key,
      required this.mesh,
      required this.dim,
      this.letter = '',
      this.height = 260});

  final GearMesh mesh;
  final CadDim dim;
  final String letter;
  final double height;

  /// The first point of view of each `view` (yaw, pitch of [GearViewer]).
  /// The first point of view of each `view` (yaw, pitch of [GearViewer]). Never exactly square to a face: without edges drawn, a
  /// face seen straight on is one flat colour and its bosses and holes disappear.
  static (double, double) viewOf(String view) => switch (view) {
        'top' => (0.12, 0.42),
        'front' => (0.22, 1.22),
        'side' => (math.pi / 2 - 0.22, 1.22),
        _ => (0.6, 1.0),
      };

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final (yaw, pitch) = viewOf(dim.view);
    final box = _box(mesh);
    // the camera goes to the dimension: centred on it, closer for a small one (the whole object stays in view for a long one)
    final a = dim.a, b = dim.b;
    final len = math.sqrt(math.pow(a[0] - b[0], 2) +
        math.pow(a[1] - b[1], 2) +
        math.pow(a[2] - b[2], 2));
    final radius = 0.5 *
        math.sqrt(math.pow(box[3] - box[0], 2) +
            math.pow(box[4] - box[1], 2) +
            math.pow(box[5] - box[2], 2));
    final zoom = (0.9 * radius / math.max(len, 0.1)).clamp(1.0, 2.6);
    final t =
        ((zoom - 1) / 1.6).clamp(0.0, 1.0); // 0: the object, 1: the dimension
    final focus = [
      for (var q = 0; q < 3; q++)
        (box[q] + box[q + 3]) / 2 * (1 - t) + (a[q] + b[q]) / 2 * t
    ];
    return GearViewer(
      mesh: mesh,
      height: height,
      yaw: yaw,
      pitch: pitch,
      zoom: zoom,
      focus: focus,
      animate: true,
      smooth: true,
      fullscreenButton: false,
      color: const Color(0xFFB4BEC9),
      overlay: (canvas, size, project) =>
          paintDimension(canvas, project, dim, box, letter, accent),
    );
  }

  /// The bounding box of the model: [xmin, ymin, zmin, xmax, ymax, zmax].
  static List<double> _box(GearMesh m) {
    final v = m.tris;
    final lo = [double.infinity, double.infinity, double.infinity];
    final hi = [-double.infinity, -double.infinity, -double.infinity];
    for (var i = 0; i < v.length; i++) {
      final q = i % 3;
      if (v[i] < lo[q]) lo[q] = v[i].toDouble();
      if (v[i] > hi[q]) hi[q] = v[i].toDouble();
    }
    return v.isEmpty ? List.filled(6, 0) : [...lo, ...hi];
  }
}

/// The dimension line between the two points of [dim], as on a drawing: pushed out of the object ([box] = its bounding box
/// xmin ymin zmin xmax ymax zmax) when that is not too far, otherwise just beside the points; thin extension lines, a dot on each
/// measured point, arrowheads and the letter.
void paintDimension(Canvas c, Offset Function(double, double, double) project,
    CadDim dim, List<double> box, String letter, Color accent) {
  final mid = [for (var q = 0; q < 3; q++) (box[q] + box[q + 3]) / 2];
  final pa = project(dim.a[0], dim.a[1], dim.a[2]);
  final pb = project(dim.b[0], dim.b[1], dim.b[2]);
  final centre = project(mid[0], mid[1], mid[2]);
  final d = pb - pa;
  final len = d.distance;
  final dot = Paint()..color = accent;
  if (len < 6) {
    // seen end on in this view: only the point
    c.drawCircle(pa, 5, dot);
    return;
  }
  final u = d / len;
  var n = Offset(-u.dy, u.dx);
  final m = (pa + pb) / 2;
  if (((m - centre).dx * n.dx + (m - centre).dy * n.dy) < 0) n = -n;
  // how far the outline of the object goes on each side of the points: the line goes out on the nearer side, if not too far
  double reach(Offset dir) {
    var out = 0.0;
    for (var k = 0; k < 8; k++) {
      final p = project(box[k & 1 == 0 ? 0 : 3], box[k & 2 == 0 ? 1 : 4],
          box[k & 4 == 0 ? 2 : 5]);
      out = math.max(out, (p - m).dx * dir.dx + (p - m).dy * dir.dy);
    }
    return out;
  }

  var out = reach(n);
  final back = reach(-n);
  if (back + 18 <= 90 && back < out) {
    n = -n;
    out = back;
  }
  final off = out + 18 <= 90 ? out + 18 : 22.0;
  final a = pa + n * off, b = pb + n * off;
  final ext = Paint()
    ..color = accent.withValues(alpha: 0.75)
    ..strokeWidth = 1.2;
  c.drawLine(pa + n * 3, a + n * 6, ext);
  c.drawLine(pb + n * 3, b + n * 6, ext);
  final halo = Paint()
    ..color = const Color(0xAA000000)
    ..strokeWidth = 5
    ..strokeCap = StrokeCap.round;
  c.drawLine(a, b, halo);
  final line = Paint()
    ..color = accent
    ..strokeWidth = 2.4
    ..strokeCap = StrokeCap.round;
  c.drawLine(a, b, line);
  for (final (tip, dir) in [(a, u), (b, -u)]) {
    final q = Offset(-dir.dy, dir.dx);
    c.drawPath(
        Path()
          ..moveTo(tip.dx, tip.dy)
          ..lineTo(
              tip.dx + dir.dx * 13 + q.dx * 4, tip.dy + dir.dy * 13 + q.dy * 4)
          ..lineTo(
              tip.dx + dir.dx * 13 - q.dx * 4, tip.dy + dir.dy * 13 - q.dy * 4)
          ..close(),
        dot);
  }
  for (final p in [pa, pb]) {
    c.drawCircle(p, 5.5, Paint()..color = Colors.white);
    c.drawCircle(p, 3.8, dot);
  }
  if (letter.isEmpty) return;
  final bc = (a + b) / 2;
  c.drawCircle(bc, 15, Paint()..color = accent);
  c.drawCircle(
      bc,
      15,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2);
  final tp = TextPainter(
      text: TextSpan(
          text: letter,
          style: const TextStyle(
              color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800)),
      textDirection: TextDirection.ltr)
    ..layout();
  tp.paint(c, bc - Offset(tp.width / 2, tp.height / 2));
}
