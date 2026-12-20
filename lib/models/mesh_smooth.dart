import 'dart:math' as math;
import 'dart:typed_data';

/// A mesh prepared to be drawn without stripes: long thin triangles cut into small ones (so that sorting them by depth is right)
/// and, for each corner, a smooth normal (so that a hole or a fillet shades evenly instead of facet by facet).
class SmoothMesh {
  SmoothMesh(this.tris, this.normals, this.origin);

  /// 9 numbers per triangle (3 corners x, y, z).
  final Float32List tris;

  /// 9 numbers per triangle: the unit normal at each corner.
  final Float32List normals;

  /// For each triangle, the index of the triangle of the original mesh it comes from.
  final Int32List origin;

  int get count => origin.length;
}

/// [creaseDeg]: an edge sharper than this stays sharp, a gentler one is shaded smoothly. [maxEdge]: longest edge kept, in mesh units
/// (null: a twentieth of the size of the part). [maxTriangles]: the cut stops being finer past this many.
SmoothMesh smoothMesh(Float32List src,
    {double creaseDeg = 38, double? maxEdge, int maxTriangles = 30000}) {
  final n = src.length ~/ 9;
  if (n == 0) return SmoothMesh(Float32List(0), Float32List(0), Int32List(0));

  // face normals (unit) and areas
  final fn = Float32List(n * 3), area = Float32List(n);
  for (var i = 0; i < n; i++) {
    final k = i * 9;
    final ux = src[k + 3] - src[k],
        uy = src[k + 4] - src[k + 1],
        uz = src[k + 5] - src[k + 2];
    final wx = src[k + 6] - src[k],
        wy = src[k + 7] - src[k + 1],
        wz = src[k + 8] - src[k + 2];
    var nx = uy * wz - uz * wy, ny = uz * wx - ux * wz, nz = ux * wy - uy * wx;
    final l = math.sqrt(nx * nx + ny * ny + nz * nz);
    area[i] = l / 2;
    if (l > 0) {
      nx /= l;
      ny /= l;
      nz /= l;
    }
    fn[i * 3] = nx;
    fn[i * 3 + 1] = ny;
    fn[i * 3 + 2] = nz;
  }

  // the corners that meet at the same point
  int key(double x, double y, double z) =>
      ((x * 500).round() * 73856093) ^
      ((y * 500).round() * 19349663) ^
      ((z * 500).round() * 83492791);
  final groups = <int, List<int>>{};
  for (var c = 0; c < n * 3; c++) {
    groups
        .putIfAbsent(
            key(src[c * 3].toDouble(), src[c * 3 + 1].toDouble(),
                src[c * 3 + 2].toDouble()),
            () => [])
        .add(c);
  }
  final cosCrease = math.cos(creaseDeg * math.pi / 180);
  final cn = Float32List(n * 9); // smooth normal per corner
  for (final g in groups.values) {
    for (final c in g) {
      final t = c ~/ 3;
      var sx = 0.0, sy = 0.0, sz = 0.0;
      for (final o in g) {
        final u = o ~/ 3;
        final d = fn[t * 3] * fn[u * 3] +
            fn[t * 3 + 1] * fn[u * 3 + 1] +
            fn[t * 3 + 2] * fn[u * 3 + 2];
        if (d >= cosCrease) {
          final a = area[u].toDouble();
          sx += fn[u * 3] * a;
          sy += fn[u * 3 + 1] * a;
          sz += fn[u * 3 + 2] * a;
        }
      }
      final l = math.sqrt(sx * sx + sy * sy + sz * sz);
      if (l > 1e-12) {
        cn[c * 3] = sx / l;
        cn[c * 3 + 1] = sy / l;
        cn[c * 3 + 2] = sz / l;
      } else {
        cn[c * 3] = fn[t * 3];
        cn[c * 3 + 1] = fn[t * 3 + 1];
        cn[c * 3 + 2] = fn[t * 3 + 2];
      }
    }
  }

  // size of the part
  final lo = [double.infinity, double.infinity, double.infinity],
      hi = [-double.infinity, -double.infinity, -double.infinity];
  for (var i = 0; i < n * 3; i++) {
    for (var q = 0; q < 3; q++) {
      final x = src[i * 3 + q].toDouble();
      if (x < lo[q]) lo[q] = x;
      if (x > hi[q]) hi[q] = x;
    }
  }
  final diag = math.sqrt(math.pow(hi[0] - lo[0], 2) +
      math.pow(hi[1] - lo[1], 2) +
      math.pow(hi[2] - lo[2], 2));
  var limit = maxEdge ?? math.max(diag / 20, 1e-6);

  for (var attempt = 0; attempt < 8; attempt++) {
    final r = _cut(src, cn, n, limit, maxTriangles);
    if (r != null) return r;
    limit *= 1.6;
  }
  // too fine already: draw the mesh as it is
  final origin = Int32List(n);
  for (var i = 0; i < n; i++) {
    origin[i] = i;
  }
  return SmoothMesh(Float32List.fromList(src), cn, origin);
}

SmoothMesh? _cut(
    Float32List src, Float32List cn, int n, double limit, int cap) {
  final tris = <double>[], nors = <double>[];
  final origin = <int>[];
  final p = List<List<double>>.generate(3, (_) => List<double>.filled(3, 0));
  final q = List<List<double>>.generate(3, (_) => List<double>.filled(3, 0));
  // an explicit stack of triangles still to look at: 3 points, then 3 normals
  final stack = <List<List<double>>>[];
  for (var i = 0; i < n; i++) {
    for (var c = 0; c < 3; c++) {
      p[c] = [
        src[i * 9 + c * 3].toDouble(),
        src[i * 9 + c * 3 + 1].toDouble(),
        src[i * 9 + c * 3 + 2].toDouble()
      ];
      q[c] = [
        cn[i * 9 + c * 3].toDouble(),
        cn[i * 9 + c * 3 + 1].toDouble(),
        cn[i * 9 + c * 3 + 2].toDouble()
      ];
    }
    stack.add([
      ...p.map((e) => List<double>.of(e)),
      ...q.map((e) => List<double>.of(e))
    ]);
    while (stack.isNotEmpty) {
      final t = stack.removeLast();
      var best = 0;
      var bestL = -1.0;
      for (var e = 0; e < 3; e++) {
        final a = t[e], b = t[(e + 1) % 3];
        final l = math.sqrt(math.pow(a[0] - b[0], 2) +
            math.pow(a[1] - b[1], 2) +
            math.pow(a[2] - b[2], 2));
        if (l > bestL) {
          bestL = l;
          best = e;
        }
      }
      if (bestL <= limit) {
        for (var c = 0; c < 3; c++) {
          tris.addAll(t[c]);
          nors.addAll(t[3 + c]);
        }
        origin.add(i);
        if (origin.length > cap) return null;
        continue;
      }
      final a = best, b = (best + 1) % 3, k = (best + 2) % 3;
      final m = [
        (t[a][0] + t[b][0]) / 2,
        (t[a][1] + t[b][1]) / 2,
        (t[a][2] + t[b][2]) / 2
      ];
      var mn = [
        (t[3 + a][0] + t[3 + b][0]),
        (t[3 + a][1] + t[3 + b][1]),
        (t[3 + a][2] + t[3 + b][2])
      ];
      final l = math.sqrt(mn[0] * mn[0] + mn[1] * mn[1] + mn[2] * mn[2]);
      mn = l > 1e-12
          ? [mn[0] / l, mn[1] / l, mn[2] / l]
          : List<double>.of(t[3 + a]);
      // the same order of corners, so the triangles keep facing the same way
      stack.add([t[a], m, t[k], t[3 + a], mn, t[3 + k]]);
      stack.add([m, t[b], t[k], mn, t[3 + b], t[3 + k]]);
      if (stack.length + origin.length > cap * 2) return null;
    }
  }
  return SmoothMesh(Float32List.fromList(tris), Float32List.fromList(nors),
      Int32List.fromList(origin));
}
