import 'dart:math' as math;
import 'dart:typed_data';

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
      this.height = 260,
      this.colors});

  /// The colour of each triangle of [mesh] (0: grey), as the assistant gave them.
  final Uint32List? colors;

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
    final (yaw, pitch) = clearView(mesh, dim);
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
    // as tall as the room it is given (a measure step fills the screen), else [height]
    return LayoutBuilder(
        builder: (context, room) => GearViewer(
              mesh: mesh,
              height: room.hasBoundedHeight ? room.maxHeight : height,
              colors: colors,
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
            ));
  }

  static final _views = Expando<(double, double)>();

  /// The point of view of [dim]: one from which its two measured points are not hidden by the object (a dimension under the board is
  /// seen from below), the dimension not seen end on, and as near as possible to the view the assistant asked for. Not a strict rule:
  /// with no view showing both points, the one showing the most.
  static (double, double) clearView(GearMesh mesh, CadDim dim) =>
      _views[dim] ??= _clearView(mesh, dim);

  static (double, double) _clearView(GearMesh mesh, CadDim dim) {
    final wanted = viewOf(dim.view);
    final v = mesh.tris, n = mesh.count;
    if (n == 0) return wanted;
    final box = _box(mesh);
    final size = math.sqrt(math.pow(box[3] - box[0], 2) +
        math.pow(box[4] - box[1], 2) +
        math.pow(box[5] - box[2], 2));
    final a = dim.a, b = dim.b;
    final ux = b[0] - a[0], uy = b[1] - a[1], uz = b[2] - a[2];
    final ul = math.sqrt(ux * ux + uy * uy + uz * uz);
    // towards the viewer, for a yaw and a pitch of the viewer
    (double, double, double) toward(double yaw, double pitch) => (
          -math.sin(pitch) * math.sin(yaw),
          -math.sin(pitch) * math.cos(yaw),
          math.cos(pitch)
        );
    final eps = math.max(size * 0.004, 0.02);
    // is the point seen from that side: no triangle between it and the viewer (Moller-Trumbore, a little off the surface)
    bool seen(List<double> p, (double, double, double) d) {
      final (dx, dy, dz) = d;
      final ox = p[0] + dx * eps, oy = p[1] + dy * eps, oz = p[2] + dz * eps;
      for (var t = 0; t < n; t++) {
        final o = t * 9;
        final e1x = v[o + 3] - v[o],
            e1y = v[o + 4] - v[o + 1],
            e1z = v[o + 5] - v[o + 2];
        final e2x = v[o + 6] - v[o],
            e2y = v[o + 7] - v[o + 1],
            e2z = v[o + 8] - v[o + 2];
        final px = dy * e2z - dz * e2y,
            py = dz * e2x - dx * e2z,
            pz = dx * e2y - dy * e2x;
        final det = e1x * px + e1y * py + e1z * pz;
        if (det.abs() < 1e-12) continue;
        final inv = 1 / det;
        final sx = ox - v[o], sy = oy - v[o + 1], sz = oz - v[o + 2];
        final uu = (sx * px + sy * py + sz * pz) * inv;
        if (uu < 0 || uu > 1) continue;
        final qx = sy * e1z - sz * e1y,
            qy = sz * e1x - sx * e1z,
            qz = sx * e1y - sy * e1x;
        final vv = (dx * qx + dy * qy + dz * qz) * inv;
        if (vv < 0 || uu + vv > 1) continue;
        if ((e2x * qx + e2y * qy + e2z * qz) * inv > 0) return false;
      }
      return true;
    }

    final (wx, wy, wz) = toward(wanted.$1, wanted.$2);
    var best = wanted;
    var bestScore = -double.infinity;
    // never square to a face (see [viewOf]); a pitch past pi/2 looks from below
    for (final pitch in const [0.42, 0.8, 1.22, 1.92, 2.34, 2.72]) {
      for (var k = 0; k < 16; k++) {
        final yaw = 0.12 + k * math.pi / 8;
        final d = toward(yaw, pitch);
        final (dx, dy, dz) = d;
        // the dimension seen end on is useless: the length it shows on the screen
        final along = ul < 1e-9 ? 0.0 : (ux * dx + uy * dy + uz * dz) / ul;
        final shown = math.sqrt(math.max(0.0, 1 - along * along));
        var score = 1.5 * shown + 0.4 * (dx * wx + dy * wy + dz * wz);
        if (dz > 0) score += 0.1; // from above, when it changes nothing
        if (score + 4 <= bestScore)
          continue; // even with both points seen it would lose
        score += (seen(a, d) ? 2 : 0) + (seen(b, d) ? 2 : 0);
        if (score > bestScore) {
          bestScore = score;
          best = (yaw, pitch);
        }
      }
    }
    // the view asked for, when it is as good: the assistant chose it
    final d = toward(wanted.$1, wanted.$2);
    final (dx, dy, dz) = d;
    final along = ul < 1e-9 ? 0.0 : (ux * dx + uy * dy + uz * dz) / ul;
    final mine = 1.5 * math.sqrt(math.max(0.0, 1 - along * along)) +
        0.4 +
        (dz > 0 ? 0.1 : 0) +
        (seen(a, d) ? 2 : 0) +
        (seen(b, d) ? 2 : 0);
    return mine >= bestScore - 0.25 ? wanted : best;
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
