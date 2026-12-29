import 'dart:math' as math;
import 'dart:typed_data';

import 'gear.dart' show GearMesh;
import 'mesh_measure.dart' show MeshTopo;

/// A face of a part the user touched, found in the triangles of its mesh: the triangles that make it, and what to tell the
/// assistant about it.
class FaceInfo {
  FaceInfo({
    required this.tris,
    required this.normal,
    required this.centre,
    required this.size,
    required this.area,
    required this.planar,
  });

  final Set<int> tris;
  final List<double> normal; // unit
  final List<double> centre; // mm, in the frame of the mesh
  final List<double> size; // mm, extent of the face along X, Y and Z
  final double area; // mm2
  final bool planar;

  /// Which way the face looks, in words (X to the right, Y toward the back, Z up).
  String get direction {
    final ax = normal[0].abs(), ay = normal[1].abs(), az = normal[2].abs();
    final m = math.max(ax, math.max(ay, az));
    if (m < 0.9) return 'inclinee';
    if (az == m) return normal[2] > 0 ? 'dessus' : 'dessous';
    if (ay == m) return normal[1] > 0 ? 'arriere' : 'avant';
    return normal[0] > 0 ? 'droite' : 'gauche';
  }

  String get label {
    String n(double v) => v.toStringAsFixed(v.abs() < 10 ? 1 : 0);
    final dims = [
      for (final s in size)
        if (s > 0.2) n(s)
    ];
    return '${planar ? 'Face plane' : 'Surface courbe'} $direction${dims.length >= 2 ? ' (${dims.join(' x ')} mm)' : ''}';
  }

  /// The text for the assistant; [shift] moves the mesh frame back to the frame the assistant wrote the part in.
  String describe({List<double> shift = const [0, 0, 0], String? part}) {
    String n(double v) => v.toStringAsFixed(1);
    final c = [for (var i = 0; i < 3; i++) centre[i] + shift[i]];
    final nm = normal.map((v) => v.toStringAsFixed(2)).join(',');
    return '${part != null ? 'piece "$part" : ' : ''}${planar ? 'face plane' : 'surface courbe'} tournee vers le $direction, '
        'centre (${n(c[0])}, ${n(c[1])}, ${n(c[2])}) mm, normale ($nm), etendue ${size.map(n).join(' x ')} mm, aire ${n(area)} mm2';
  }
}

/// The face around triangle [seed]: all the triangles of the same plane that touch each other, or, on a curved surface, the
/// neighbours that turn gently away from the touched spot.
FaceInfo faceAround(GearMesh mesh, int seed) {
  final v = mesh.tris;
  final n = mesh.count;
  final nor = Float32List(n * 3);
  final cen = Float32List(n * 3);
  final ar = Float32List(n);
  for (var i = 0; i < n; i++) {
    final k = i * 9;
    final ux = v[k + 3] - v[k],
        uy = v[k + 4] - v[k + 1],
        uz = v[k + 5] - v[k + 2];
    final wx = v[k + 6] - v[k],
        wy = v[k + 7] - v[k + 1],
        wz = v[k + 8] - v[k + 2];
    var nx = uy * wz - uz * wy, ny = uz * wx - ux * wz, nz = ux * wy - uy * wx;
    final l = math.sqrt(nx * nx + ny * ny + nz * nz);
    ar[i] = l / 2;
    if (l > 0) {
      nx /= l;
      ny /= l;
      nz /= l;
    }
    nor[i * 3] = nx;
    nor[i * 3 + 1] = ny;
    nor[i * 3 + 2] = nz;
    for (var q = 0; q < 3; q++) {
      cen[i * 3 + q] = (v[k + q] + v[k + 3 + q] + v[k + 6 + q]) / 3;
    }
  }
  final n0 = [
    nor[seed * 3].toDouble(),
    nor[seed * 3 + 1].toDouble(),
    nor[seed * 3 + 2].toDouble()
  ];
  final c0 = [
    cen[seed * 3].toDouble(),
    cen[seed * 3 + 1].toDouble(),
    cen[seed * 3 + 2].toDouble()
  ];

  int key(double x, double y, double z) =>
      ((x * 50).round() * 73856093) ^
      ((y * 50).round() * 19349663) ^
      ((z * 50).round() * 83492791);

  Set<int> region(bool Function(int) ok) {
    // the candidates, then those connected to the seed through shared corners
    final cand = <int>[
      for (var i = 0; i < n; i++)
        if (i == seed || ok(i)) i
    ];
    final byCorner = <int, List<int>>{};
    for (final i in cand) {
      for (var q = 0; q < 3; q++) {
        final k = i * 9 + q * 3;
        byCorner
            .putIfAbsent(
                key(v[k].toDouble(), v[k + 1].toDouble(), v[k + 2].toDouble()),
                () => [])
            .add(i);
      }
    }
    final seen = <int>{seed};
    final queue = [seed];
    while (queue.isNotEmpty) {
      final i = queue.removeLast();
      for (var q = 0; q < 3; q++) {
        final k = i * 9 + q * 3;
        for (final j in byCorner[key(
                v[k].toDouble(), v[k + 1].toDouble(), v[k + 2].toDouble())] ??
            const <int>[]) {
          if (seen.add(j)) queue.add(j);
        }
      }
    }
    return seen;
  }

  double dist(int i) =>
      (cen[i * 3] - c0[0]) * n0[0] +
      (cen[i * 3 + 1] - c0[1]) * n0[1] +
      (cen[i * 3 + 2] - c0[2]) * n0[2];
  double dot(int i) =>
      nor[i * 3] * n0[0] + nor[i * 3 + 1] * n0[1] + nor[i * 3 + 2] * n0[2];
  double areaOf(Set<int> s) => s.fold(0.0, (a, i) => a + ar[i]);

  var tris = region((i) => dot(i) > 0.998 && dist(i).abs() < 0.15);
  var planar = true;
  // a real plane is wide in both directions; the thin strip of a cylinder that happens to be flat enough is long and narrow
  double widthOf(Set<int> t) {
    final lo = [1e9, 1e9, 1e9], hi = [-1e9, -1e9, -1e9];
    for (final i in t) {
      for (var q = 0; q < 3; q++) {
        for (var a = 0; a < 3; a++) {
          final x = v[i * 9 + q * 3 + a].toDouble();
          if (x < lo[a]) lo[a] = x;
          if (x > hi[a]) hi[a] = x;
        }
      }
    }
    final longest =
        [for (var a = 0; a < 3; a++) hi[a] - lo[a]].reduce(math.max);
    return longest <= 0 ? 0 : areaOf(t) / longest;
  }

  if (areaOf(tris) < 6 || widthOf(tris) < 2) {
    // a curved surface: the touching triangles that do not turn away too fast, within a few millimetres
    planar = false;
    // the whole fillet / chamfer / round: everything that touches and is not part of a wide flat face
    tris = MeshTopo.of(mesh).smoothRegion(seed);
  }
  final lo = [1e9, 1e9, 1e9], hi = [-1e9, -1e9, -1e9];
  for (final i in tris) {
    for (var q = 0; q < 3; q++) {
      for (var a = 0; a < 3; a++) {
        final x = v[i * 9 + q * 3 + a].toDouble();
        if (x < lo[a]) lo[a] = x;
        if (x > hi[a]) hi[a] = x;
      }
    }
  }
  return FaceInfo(
    tris: tris,
    normal: n0,
    centre: [for (var a = 0; a < 3; a++) (lo[a] + hi[a]) / 2],
    size: [for (var a = 0; a < 3; a++) hi[a] - lo[a]],
    area: areaOf(tris),
    planar: planar,
  );
}
