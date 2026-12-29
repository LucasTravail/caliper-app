import 'dart:math' as math;
import 'dart:typed_data';

import 'gear.dart' show GearMesh;

/// Which triangles touch which (through shared edges), the plane each belongs to and whether it is part of a wide plane.
/// Built once per mesh: it is what lets a tap on a fillet or a chamfer take the whole fillet, and what finds the edges to measure.
class MeshTopo {
  MeshTopo._(this.mesh);

  final GearMesh mesh;
  static final _cache = Expando<MeshTopo>();

  static MeshTopo of(GearMesh m) => _cache[m] ??= MeshTopo._(m).._build();

  late final int count;
  late final Float32List normal; // per triangle, unit
  late final Float32List area;
  late final Int32List vid; // vertex id of each corner (3 per triangle)
  late final List<List<double>> verts; // position of each vertex id
  late final List<List<int>> neighbours; // triangles sharing an edge
  late final List<bool>
      wide; // in a wide plane (a real flat face), not a fillet/chamfer strip

  void _build() {
    final v = mesh.tris;
    count = mesh.count;
    normal = Float32List(count * 3);
    area = Float32List(count);
    vid = Int32List(count * 3);
    verts = [];
    final ids = <int, int>{};
    // a point to the nearest 0.01 mm, as one number (no two points share it)
    int key(double x, double y, double z) =>
        (((x * 100).round() + 524288) << 40) |
        (((y * 100).round() + 524288) << 20) |
        ((z * 100).round() + 524288);
    for (var i = 0; i < count; i++) {
      final k = i * 9;
      final ux = v[k + 3] - v[k],
          uy = v[k + 4] - v[k + 1],
          uz = v[k + 5] - v[k + 2];
      final wx = v[k + 6] - v[k],
          wy = v[k + 7] - v[k + 1],
          wz = v[k + 8] - v[k + 2];
      var nx = uy * wz - uz * wy,
          ny = uz * wx - ux * wz,
          nz = ux * wy - uy * wx;
      final l = math.sqrt(nx * nx + ny * ny + nz * nz);
      area[i] = l / 2;
      if (l > 0) {
        nx /= l;
        ny /= l;
        nz /= l;
      }
      normal[i * 3] = nx;
      normal[i * 3 + 1] = ny;
      normal[i * 3 + 2] = nz;
      for (var q = 0; q < 3; q++) {
        final x = v[k + q * 3].toDouble(),
            y = v[k + q * 3 + 1].toDouble(),
            z = v[k + q * 3 + 2].toDouble();
        final id = ids.putIfAbsent(key(x, y, z), () {
          verts.add([x, y, z]);
          return verts.length - 1;
        });
        vid[i * 3 + q] = id;
      }
    }
    final byEdge = <int, List<int>>{};
    for (var i = 0; i < count; i++) {
      for (var q = 0; q < 3; q++) {
        byEdge
            .putIfAbsent(
                edgeKey(vid[i * 3 + q], vid[i * 3 + (q + 1) % 3]), () => [])
            .add(i);
      }
    }
    neighbours = List.generate(count, (_) => <int>[]);
    for (final t in byEdge.values) {
      for (final a in t) {
        for (final b in t) {
          if (a != b) neighbours[a].add(b);
        }
      }
    }
    // planes: connected triangles in the plane of the first one; wide = the plane is not a thin strip
    wide = List.filled(count, false);
    final seen = Uint8List(count);
    for (var s = 0; s < count; s++) {
      if (seen[s] != 0 || area[s] == 0) continue;
      final n0 = [normal[s * 3], normal[s * 3 + 1], normal[s * 3 + 2]];
      final p0 = verts[vid[s * 3]];
      final d0 = n0[0] * p0[0] + n0[1] * p0[1] + n0[2] * p0[2];
      final group = <int>[s];
      seen[s] = 1;
      for (var g = 0; g < group.length; g++) {
        for (final j in neighbours[group[g]]) {
          if (seen[j] != 0) continue;
          final dot = normal[j * 3] * n0[0] +
              normal[j * 3 + 1] * n0[1] +
              normal[j * 3 + 2] * n0[2];
          if (dot < 0.9995) continue;
          final p = verts[vid[j * 3]];
          if ((n0[0] * p[0] + n0[1] * p[1] + n0[2] * p[2] - d0).abs() > 0.05)
            continue;
          seen[j] = 1;
          group.add(j);
        }
      }
      var a = 0.0;
      final lo = [1e9, 1e9, 1e9], hi = [-1e9, -1e9, -1e9];
      for (final t in group) {
        a += area[t];
        for (var q = 0; q < 3; q++) {
          final p = verts[vid[t * 3 + q]];
          for (var c = 0; c < 3; c++) {
            if (p[c] < lo[c]) lo[c] = p[c];
            if (p[c] > hi[c]) hi[c] = p[c];
          }
        }
      }
      final longest =
          [for (var c = 0; c < 3; c++) hi[c] - lo[c]].reduce(math.max);
      final isWide = a >= 6 && longest > 0 && a / longest >= 1.5;
      if (isWide) {
        for (final t in group) {
          wide[t] = true;
        }
      }
    }
  }

  static int edgeKey(int a, int b) => a < b ? a * 4194304 + b : b * 4194304 + a;

  double dot(int a, int b) =>
      normal[a * 3] * normal[b * 3] +
      normal[a * 3 + 1] * normal[b * 3 + 1] +
      normal[a * 3 + 2] * normal[b * 3 + 2];

  /// The whole fillet, chamfer or round surface around [seed]: every touching triangle that is not part of a wide flat face and
  /// that does not turn away sharply. A fillet stops where it becomes tangent to the plane next to it, a hole where its wall ends.
  Set<int> smoothRegion(int seed) {
    final out = <int>{seed};
    final queue = [seed];
    while (queue.isNotEmpty) {
      final i = queue.removeLast();
      for (final j in neighbours[i]) {
        if (out.contains(j) || wide[j] || dot(i, j) < 0.8) continue;
        out.add(j);
        queue.add(j);
      }
    }
    return out;
  }

  /// Edges of the face made of [tris]: the segments that have a triangle outside on the other side (or none).
  List<(int, int)> boundary(Set<int> tris) {
    final out = <(int, int)>[];
    for (final i in tris) {
      for (var q = 0; q < 3; q++) {
        final a = vid[i * 3 + q], b = vid[i * 3 + (q + 1) % 3];
        var shared = false;
        for (final j in neighbours[i]) {
          if (!tris.contains(j)) continue;
          for (var r = 0; r < 3; r++) {
            if (edgeKey(vid[j * 3 + r], vid[j * 3 + (r + 1) % 3]) ==
                edgeKey(a, b)) shared = true;
          }
          if (shared) break;
        }
        if (!shared) out.add((a, b));
      }
    }
    return out;
  }
}

/// What the user measured: an edge (straight, arc or circle) or a face.
class MeasureItem {
  MeasureItem.edge({
    required this.points,
    required this.length,
    this.radius,
    this.closed = false,
    required this.triangles,
  })  : isFace = false,
        area = 0,
        planar = false,
        normal = const [0, 0, 1],
        size = const [],
        cylinder = null;

  MeasureItem.face({
    required this.area,
    required this.planar,
    required this.normal,
    required this.size,
    required List<double> centre,
    required this.triangles,
    this.cylinder,
  })  : centre0 = centre,
        isFace = true,
        points = const [],
        length = 0,
        radius = null,
        closed = false;

  final bool isFace;
  final List<List<double>> points; // the edge, as a line of points (mm)
  final double length; // mm
  final double? radius; // an arc or a circle
  final bool closed;
  final double area;
  final bool planar;
  final List<double> normal;
  final List<double> size;

  /// A curved face that is a cylinder (a hole, a boss, a fillet): its axis and radius.
  final Cylinder? cylinder;
  List<double>? centre0;
  final Set<int> triangles;

  List<double> get centre {
    if (centre0 != null) return centre0!;
    final c = [0.0, 0.0, 0.0];
    for (final p in points) {
      for (var q = 0; q < 3; q++) {
        c[q] += p[q] / points.length;
      }
    }
    return c;
  }

  set centre(List<double> v) => centre0 = v;

  bool get isCircle => !isFace && radius != null && closed;
  bool get isArc => !isFace && radius != null && !closed;
  bool get isStraight => !isFace && radius == null;

  /// Direction of a straight edge.
  List<double> get direction {
    final a = points.first, b = points.last;
    final d = [b[0] - a[0], b[1] - a[1], b[2] - a[2]];
    final l = math.sqrt(d[0] * d[0] + d[1] * d[1] + d[2] * d[2]);
    return l == 0 ? [1, 0, 0] : [d[0] / l, d[1] / l, d[2] / l];
  }

  static String mm(double v) => v.toStringAsFixed(v.abs() < 100 ? 2 : 1);

  /// The area of a face, in words (mm²).
  String get areaText => '${area.toStringAsFixed(area < 100 ? 1 : 0)} mm²';

  String get title {
    if (isFace) {
      return planar
          ? 'Face plane'
          : (cylinder != null ? 'Cylindre' : 'Surface courbe');
    }
    if (isCircle) return 'Cercle';
    if (isArc) return 'Arc';
    return 'Arete';
  }

  /// The lines to read, in mm.
  List<String> get lines {
    if (isFace && cylinder != null) {
      return ['Diametre ${mm(cylinder!.radius * 2)} mm'];
    }
    if (isFace) {
      final s = [...size]..sort((a, b) => b.compareTo(a));
      return [
        if (planar && s.length == 3) 'Etendue ${mm(s[0])} x ${mm(s[1])} mm',
        if (!planar) 'Etendue ${size.map(mm).join(' x ')} mm',
      ];
    }
    if (isCircle) {
      return [
        'Diametre ${mm(radius! * 2)} mm',
        'Rayon ${mm(radius!)} mm',
        'Perimetre ${mm(length)} mm'
      ];
    }
    if (isArc) return ['Longueur ${mm(length)} mm', 'Rayon ${mm(radius!)} mm'];
    return ['Longueur ${mm(length)} mm'];
  }
}

double _dist(List<double> a, List<double> b) =>
    math.sqrt(math.pow(a[0] - b[0], 2) +
        math.pow(a[1] - b[1], 2) +
        math.pow(a[2] - b[2], 2));

/// Nearest point of the segment [a, b] to [p], and its distance.
(double, List<double>) _toSegment(
    List<double> p, List<double> a, List<double> b) {
  final ab = [b[0] - a[0], b[1] - a[1], b[2] - a[2]];
  final l2 = ab[0] * ab[0] + ab[1] * ab[1] + ab[2] * ab[2];
  var t = l2 == 0
      ? 0.0
      : ((p[0] - a[0]) * ab[0] +
              (p[1] - a[1]) * ab[1] +
              (p[2] - a[2]) * ab[2]) /
          l2;
  t = t.clamp(0.0, 1.0);
  final q = [a[0] + ab[0] * t, a[1] + ab[1] * t, a[2] + ab[2] * t];
  return (_dist(p, q), q);
}

/// Radius of the circle through three points (null if they are in line).
double? _circumRadius(List<double> a, List<double> b, List<double> c) {
  final ab = _dist(a, b), bc = _dist(b, c), ca = _dist(c, a);
  final u = [b[0] - a[0], b[1] - a[1], b[2] - a[2]],
      w = [c[0] - a[0], c[1] - a[1], c[2] - a[2]];
  final cx = u[1] * w[2] - u[2] * w[1],
      cy = u[2] * w[0] - u[0] * w[2],
      cz = u[0] * w[1] - u[1] * w[0];
  final area2 = math.sqrt(cx * cx + cy * cy + cz * cz); // twice the area
  if (area2 < 1e-6) return null;
  return ab * bc * ca / (2 * area2);
}

/// The edge of the face [face] nearest to the touched point [p], followed all along (straight, or turning smoothly) so that the
/// whole edge is measured, not one little segment of the mesh.
MeasureItem? edgeNear(MeshTopo t, Set<int> face, List<double> p) {
  final segs = t.boundary(face);
  if (segs.isEmpty) return null;
  // at each vertex, the boundary segments that end there
  final at = <int, List<int>>{};
  for (var i = 0; i < segs.length; i++) {
    at.putIfAbsent(segs[i].$1, () => []).add(i);
    at.putIfAbsent(segs[i].$2, () => []).add(i);
  }
  var best = -1;
  var bestD = double.infinity;
  for (var i = 0; i < segs.length; i++) {
    final (d, _) = _toSegment(p, t.verts[segs[i].$1], t.verts[segs[i].$2]);
    if (d < bestD) {
      bestD = d;
      best = i;
    }
  }
  if (best < 0) return null;
  List<double> dirOf(int from, int to) {
    final a = t.verts[from], b = t.verts[to];
    final d = [b[0] - a[0], b[1] - a[1], b[2] - a[2]];
    final l = math.sqrt(d[0] * d[0] + d[1] * d[1] + d[2] * d[2]);
    return l == 0 ? [0, 0, 0] : [d[0] / l, d[1] / l, d[2] / l];
  }

  // follow from the nearest segment in both directions while the edge goes on without a corner
  final used = <int>{best};
  final chain = <int>[segs[best].$1, segs[best].$2];
  var closed = false;
  var minDot = 0.9995;
  void extend(bool atEnd) {
    for (var guard = 0; guard < 100000; guard++) {
      final from = atEnd ? chain[chain.length - 2] : chain[1];
      final tip = atEnd ? chain.last : chain.first;
      final here = dirOf(from, tip);
      int? next;
      var nextTo = -1;
      var bestDot = 0.0;
      for (final s in at[tip] ?? const <int>[]) {
        if (used.contains(s)) continue;
        final other = segs[s].$1 == tip ? segs[s].$2 : segs[s].$1;
        final d = dirOf(tip, other);
        final dp = here[0] * d[0] + here[1] * d[1] + here[2] * d[2];
        if (dp > bestDot) {
          bestDot = dp;
          next = s;
          nextTo = other;
        }
      }
      // a straight edge goes on while it stays in line; a curve while each step turns little
      if (next == null || bestDot < minDot) return;
      // along a curve the pieces of the mesh are all alike: a much longer or shorter one is a straight edge that begins
      if (minDot < 0.99) {
        final l1 = _dist(t.verts[from], t.verts[tip]),
            l2 = _dist(t.verts[tip], t.verts[nextTo]);
        if (l2 > l1 * 2.5 || l2 < l1 / 2.5) return;
      }
      used.add(next);
      if (atEnd) {
        if (nextTo == chain.first) {
          closed = true;
          return;
        }
        chain.add(nextTo);
      } else {
        if (nextTo == chain.last) {
          closed = true;
          return;
        }
        chain.insert(0, nextTo);
      }
    }
  }

  // first a straight edge (no turn at all); if the nearest segment does not lead straight on, a curve (small turns)
  extend(true);
  if (!closed) extend(false);
  if (chain.length == 2) {
    minDot = 0.9;
    used
      ..clear()
      ..add(best);
    extend(true);
    if (!closed) extend(false);
  }
  final pts = [for (final id in chain) t.verts[id]];
  if (closed) pts.add(pts.first);
  var len = 0.0;
  for (var i = 1; i < pts.length; i++) {
    len += _dist(pts[i - 1], pts[i]);
  }
  // straight if every point is on the line from the first to the last
  double? radius;
  var straight = !closed;
  if (!closed && pts.length >= 2) {
    for (final q in pts) {
      final (d, _) = _toSegment(q, pts.first, pts.last);
      if (d > 0.05) {
        straight = false;
        break;
      }
    }
  }
  if (straight) {
    final a = pts.first, b = pts.last;
    return MeasureItem.edge(
        points: [a, b], length: _dist(a, b), triangles: face);
  }
  if (closed) {
    final c = [0.0, 0.0, 0.0];
    final m = pts.length - 1;
    for (var i = 0; i < m; i++) {
      for (var q = 0; q < 3; q++) {
        c[q] += pts[i][q] / m;
      }
    }
    var r = 0.0;
    for (var i = 0; i < m; i++) {
      r += _dist(pts[i], c) / m;
    }
    radius = r;
    var spread = 0.0;
    for (var i = 0; i < m; i++) {
      spread = math.max(spread, (_dist(pts[i], c) - r).abs());
    }
    // a closed outline that is not a circle (a rectangle, a slot): its perimeter only
    if (spread > 0.03 * r + 0.05) radius = null;
  } else {
    radius = _circumRadius(pts.first, pts[pts.length ~/ 2], pts.last);
  }
  return MeasureItem.edge(
      points: pts,
      length: len,
      radius: radius,
      closed: closed,
      triangles: face);
}

/// The reading between two things the user picked (mm), in words.
List<String> between(MeasureItem a, MeasureItem b) {
  final out = <String>[];
  final cc = _dist(a.centre, b.centre);
  if (a.isFace && b.isFace && a.planar && b.planar) {
    final dp = a.normal[0] * b.normal[0] +
        a.normal[1] * b.normal[1] +
        a.normal[2] * b.normal[2];
    if (dp.abs() > 0.998) {
      final d = [for (var q = 0; q < 3; q++) b.centre[q] - a.centre[q]];
      final gap =
          (d[0] * a.normal[0] + d[1] * a.normal[1] + d[2] * a.normal[2]).abs();
      out.add(
          'Ecart entre les deux faces (paralleles) : ${MeasureItem.mm(gap)} mm');
    } else {
      final ang = math.acos(dp.abs().clamp(0.0, 1.0)) * 180 / math.pi;
      out.add('Angle entre les deux faces : ${ang.toStringAsFixed(1)} deg');
    }
  } else if (a.isCircle && b.isCircle) {
    out.add('Entraxe : ${MeasureItem.mm(cc)} mm');
    out.add(
        'Bord a bord : ${MeasureItem.mm(math.max(0.0, cc - a.radius! - b.radius!))} mm');
  } else if (a.isStraight && b.isStraight) {
    var best = double.infinity;
    for (final p in [a.points.first, a.points.last, a.centre]) {
      best = math.min(best, _toSegment(p, b.points.first, b.points.last).$1);
    }
    for (final p in [b.points.first, b.points.last, b.centre]) {
      best = math.min(best, _toSegment(p, a.points.first, a.points.last).$1);
    }
    final da = a.direction, db = b.direction;
    final dp = (da[0] * db[0] + da[1] * db[1] + da[2] * db[2]).abs();
    if (dp > 0.998) {
      out.add(
          'Ecart entre les deux aretes (paralleles) : ${MeasureItem.mm(best)} mm');
    } else {
      out.add('Distance la plus courte : ${MeasureItem.mm(best)} mm');
      out.add(
          'Angle : ${(math.acos(dp.clamp(0.0, 1.0)) * 180 / math.pi).toStringAsFixed(1)} deg');
    }
  } else if (a.isFace != b.isFace && (a.isFace ? a : b).planar) {
    final f = a.isFace ? a : b, e = a.isFace ? b : a;
    final d = [for (var q = 0; q < 3; q++) e.centre[q] - f.centre[q]];
    out.add(
        'Distance a la face : ${MeasureItem.mm((d[0] * f.normal[0] + d[1] * f.normal[1] + d[2] * f.normal[2]).abs())} mm');
  }
  out.add('Entre les centres : ${MeasureItem.mm(cc)} mm');
  return out;
}

/// The dimension drawn on the part between two picked things: its two ends (mm, frame of the mesh) and what is written on it.
class MeasureDim {
  const MeasureDim(this.a, this.b, this.text);
  final List<double> a, b;
  final String text;
}

double _dot(List<double> u, List<double> v) =>
    u[0] * v[0] + u[1] * v[1] + u[2] * v[2];

/// A cylinder: a point on its axis (in the middle of its length), the direction of the axis (length 1) and the radius (mm).
class Cylinder {
  const Cylinder(this.point, this.axis, this.radius);
  final List<double> point, axis;
  final double radius;
}

/// The eigenvalues (smallest first) and eigenvectors of a symmetric 3 x 3 matrix (Jacobi rotations).
(List<double>, List<List<double>>) _eigen(List<List<double>> m0) {
  final a = [
    for (final r in m0) [...r]
  ];
  final v = [
    [1.0, 0.0, 0.0],
    [0.0, 1.0, 0.0],
    [0.0, 0.0, 1.0]
  ];
  for (var sweep = 0; sweep < 30; sweep++) {
    final off = a[0][1].abs() + a[0][2].abs() + a[1][2].abs();
    if (off < 1e-15) break;
    for (final (p, q) in [(0, 1), (0, 2), (1, 2)]) {
      if (a[p][q].abs() < 1e-18) continue;
      final th = (a[q][q] - a[p][p]) / (2 * a[p][q]);
      final t = (th >= 0 ? 1 : -1) / (th.abs() + math.sqrt(th * th + 1));
      final c = 1 / math.sqrt(t * t + 1), sn = t * c;
      for (var k = 0; k < 3; k++) {
        final akp = a[k][p], akq = a[k][q];
        a[k][p] = c * akp - sn * akq;
        a[k][q] = sn * akp + c * akq;
      }
      for (var k = 0; k < 3; k++) {
        final apk = a[p][k], aqk = a[q][k];
        a[p][k] = c * apk - sn * aqk;
        a[q][k] = sn * apk + c * aqk;
      }
      for (var k = 0; k < 3; k++) {
        final vkp = v[k][p], vkq = v[k][q];
        v[k][p] = c * vkp - sn * vkq;
        v[k][q] = sn * vkp + c * vkq;
      }
    }
  }
  final idx = [0, 1, 2]..sort((i, j) => a[i][i].compareTo(a[j][j]));
  return (
    [for (final i in idx) a[i][i]],
    [
      for (final i in idx) [v[0][i], v[1][i], v[2][i]]
    ]
  );
}

/// The cylinder that the triangles [tris] of [mesh] lie on, or null when they do not make one (a sphere, a free form, or too
/// small a part of a turn to tell). The axis is the direction square to all the normals; then the axis point and the radius come
/// from the triangle corners.
Cylinder? fitCylinder(GearMesh mesh, Set<int> tris) {
  if (tris.length < 4) return null;
  final v = mesh.tris;
  final m = [
    [0.0, 0.0, 0.0],
    [0.0, 0.0, 0.0],
    [0.0, 0.0, 0.0]
  ];
  final ns = <List<double>>[], cs = <List<double>>[], ws = <double>[];
  var wsum = 0.0;
  for (final i in tris) {
    final k = i * 9;
    final ux = v[k + 3] - v[k],
        uy = v[k + 4] - v[k + 1],
        uz = v[k + 5] - v[k + 2];
    final wx = v[k + 6] - v[k],
        wy = v[k + 7] - v[k + 1],
        wz = v[k + 8] - v[k + 2];
    final nx = uy * wz - uz * wy,
        ny = uz * wx - ux * wz,
        nz = ux * wy - uy * wx;
    final l = math.sqrt(nx * nx + ny * ny + nz * nz);
    if (l == 0) continue;
    final n = [nx / l, ny / l, nz / l], w = l / 2;
    for (var r = 0; r < 3; r++) {
      for (var c = 0; c < 3; c++) {
        m[r][c] += w * n[r] * n[c];
      }
    }
    ns.add(n);
    ws.add(w);
    wsum += w;
    cs.add([
      for (var q = 0; q < 3; q++) (v[k + q] + v[k + 3 + q] + v[k + 6 + q]) / 3
    ]);
  }
  if (wsum == 0) return null;
  final (ev, vec) = _eigen(m);
  // the normals all square to one direction, and spread enough around it to find the axis
  if (ev[0] / wsum > 0.01 || ev[1] / wsum < 0.04) return null;
  final d = vec[0], e1 = vec[1], e2 = vec[2];
  // corner = axis point + s * normal, solved in the plane square to the axis (s: the radius, minus for a hole)
  var a11 = 0.0, a13 = 0.0, a22 = 0.0, a23 = 0.0, a33 = 0.0;
  var b1 = 0.0, b2 = 0.0, b3 = 0.0;
  for (var i = 0; i < ns.length; i++) {
    final w = ws[i];
    final nx = _dot(ns[i], e1), ny = _dot(ns[i], e2);
    final cx = _dot(cs[i], e1), cy = _dot(cs[i], e2);
    a11 += w;
    a22 += w;
    a13 += w * nx;
    a23 += w * ny;
    a33 += w * (nx * nx + ny * ny);
    b1 += w * cx;
    b2 += w * cy;
    b3 += w * (cx * nx + cy * ny);
  }
  // [[a11, 0, a13], [0, a22, a23], [a13, a23, a33]] (px, py, s) = (b1, b2, b3)
  final det = a11 * (a22 * a33 - a23 * a23) - a13 * (a22 * a13);
  if (det.abs() < 1e-12) return null;
  final s3 = (a11 * (a22 * b3 - a23 * b2) - a13 * (a22 * b1)) / det;
  final px = (b1 - a13 * s3) / a11, py = (b2 - a23 * s3) / a22;
  // the radius at the corners (on the true surface), and how well they sit on it
  var rs = 0.0, n = 0, tlo = double.infinity, thi = -double.infinity;
  final rr = <double>[];
  for (final i in tris) {
    for (var q = 0; q < 3; q++) {
      final p = [v[i * 9 + q * 3], v[i * 9 + q * 3 + 1], v[i * 9 + q * 3 + 2]]
          .map((e) => e.toDouble())
          .toList();
      final x = _dot(p, e1) - px, y = _dot(p, e2) - py, t = _dot(p, d);
      final r = math.sqrt(x * x + y * y);
      rr.add(r);
      rs += r;
      n++;
      if (t < tlo) tlo = t;
      if (t > thi) thi = t;
    }
  }
  final r = rs / n;
  if (r < 0.05 || r > 1e4 || s3.abs() < r * 0.5) return null;
  var dev = 0.0;
  for (final x in rr) {
    dev = math.max(dev, (x - r).abs());
  }
  if (dev > 0.03 * r + 0.05) return null;
  final tm = (tlo + thi) / 2;
  return Cylinder(
      [for (var q = 0; q < 3; q++) e1[q] * px + e2[q] * py + d[q] * tm], d, r);
}

/// What the user wants between two things when one of them is round: the centre (the « entraxe »), the nearest or the farthest.
enum MeasureKind { centre, min, max }

/// The axis of a round thing, for a centre distance: a cylinder, or the centre of a circle or an arc with the normal of its plane.
Cylinder? roundOf(MeasureItem m) {
  if (m.isFace) return m.cylinder;
  if (m.radius == null || m.points.length < 3) return null;
  final a = m.points.first,
      b = m.points[m.points.length ~/ 3],
      c = m.points[(m.points.length * 2) ~/ 3];
  final u = [for (var q = 0; q < 3; q++) b[q] - a[q]],
      w = [for (var q = 0; q < 3; q++) c[q] - a[q]];
  final nn = [
    u[1] * w[2] - u[2] * w[1],
    u[2] * w[0] - u[0] * w[2],
    u[0] * w[1] - u[1] * w[0]
  ];
  final l = math.sqrt(_dot(nn, nn));
  if (l < 1e-9) return null;
  final n = [for (final x in nn) x / l];
  // the centre of the circle through a, b, c
  final uu = _dot(u, u), ww = _dot(w, w), uw = _dot(u, w);
  final den = 2 * (uu * ww - uw * uw);
  if (den.abs() < 1e-12) return null;
  final s = ww * (uu - uw) / den, t = uu * (ww - uw) / den;
  return Cylinder(
      [for (var q = 0; q < 3; q++) a[q] + s * u[q] + t * w[q]], n, m.radius!);
}

/// Whether [measureOf] can give the centre, the nearest and the farthest distance (one of the two is round).
bool hasRoundChoice(MeasureItem a, MeasureItem b) =>
    roundOf(a) != null || roundOf(b) != null;

/// The dimension between two picked things: with something round, from its axis ([MeasureKind.centre]) or from its surface, on
/// the near or the far side; else as [dimensionOf].
MeasureDim measureOf(MeasureItem a, MeasureItem b,
    [MeasureKind kind = MeasureKind.centre]) {
  final ra = roundOf(a), rb = roundOf(b);
  if (ra == null && rb == null) return dimensionOf(a, b);
  // the line of the centre distance, from the axis of the round one (first) to the other thing
  final swap = ra == null;
  final r1 = swap ? rb! : ra;
  final o = swap ? a : b;
  final r2 = swap ? null : rb;
  late List<double> p1, p2;
  var off2 = 0.0; // radius at the far end
  if (r2 != null) {
    final vv = [for (var q = 0; q < 3; q++) r2.point[q] - r1.point[q]];
    final w = _dot(r1.axis, r2.axis).abs() > 0.998
        ? [for (var q = 0; q < 3; q++) vv[q] - r1.axis[q] * _dot(vv, r1.axis)]
        : vv;
    p1 = r1.point;
    p2 = [for (var q = 0; q < 3; q++) p1[q] + w[q]];
    off2 = r2.radius;
  } else if (o.isFace && o.planar) {
    final t =
        _dot([for (var q = 0; q < 3; q++) r1.point[q] - o.centre[q]], o.normal);
    p1 = r1.point;
    p2 = [for (var q = 0; q < 3; q++) p1[q] - o.normal[q] * t];
    if (_dot(r1.axis, o.normal).abs() > 0.05)
      kind = MeasureKind.centre; // the axis goes through the face
  } else if (o.isStraight) {
    p1 = r1.point;
    p2 = _toSegment(p1, o.points.first, o.points.last).$2;
  } else {
    p1 = r1.point;
    p2 = o.centre;
  }
  final dd = [for (var q = 0; q < 3; q++) p2[q] - p1[q]];
  final len = math.sqrt(_dot(dd, dd));
  if (len > 1e-6 && kind != MeasureKind.centre) {
    final u = [for (final x in dd) x / len];
    final k = kind == MeasureKind.min ? 1.0 : -1.0;
    p1 = [for (var q = 0; q < 3; q++) p1[q] + u[q] * r1.radius * k];
    p2 = [for (var q = 0; q < 3; q++) p2[q] - u[q] * off2 * k];
  }
  final gap = [for (var q = 0; q < 3; q++) p2[q] - p1[q]];
  final dist = math.sqrt(_dot(gap, gap));
  return swap
      ? MeasureDim(p2, p1, '${MeasureItem.mm(dist)} mm')
      : MeasureDim(p1, p2, '${MeasureItem.mm(dist)} mm');
}

/// The main reading of [between], as a line on the part: the gap square to two parallel faces (the "planar" distance), the
/// distance from an edge to a face, the shortest gap between two edges, the centre distance of two circles, or else centre to centre.
MeasureDim dimensionOf(MeasureItem a, MeasureItem b) {
  List<double> along(List<double> p, List<double> n, double t) =>
      [for (var q = 0; q < 3; q++) p[q] + n[q] * t];
  final ca = a.centre, cb = b.centre;
  if (a.isFace && b.isFace && a.planar && b.planar) {
    final dp = _dot(a.normal, b.normal);
    if (dp.abs() > 0.998) {
      final d = [for (var q = 0; q < 3; q++) cb[q] - ca[q]];
      final t = _dot(d, a.normal);
      return MeasureDim(
          ca, along(ca, a.normal, t), '${MeasureItem.mm(t.abs())} mm');
    }
    final ang = math.acos(dp.abs().clamp(0.0, 1.0)) * 180 / math.pi;
    return MeasureDim(ca, cb, '${ang.toStringAsFixed(1)}°');
  }
  if (a.isFace != b.isFace && (a.isFace ? a : b).planar) {
    final f = a.isFace ? a : b, e = a.isFace ? b : a;
    final d = [for (var q = 0; q < 3; q++) e.centre[q] - f.centre[q]];
    final t = _dot(d, f.normal);
    return MeasureDim(e.centre, along(e.centre, f.normal, -t),
        '${MeasureItem.mm(t.abs())} mm');
  }
  if (a.isStraight && b.isStraight) {
    var best = double.infinity;
    List<double> p1 = ca, p2 = cb;
    for (final p in [a.points.first, a.points.last, ca]) {
      final r = _toSegment(p, b.points.first, b.points.last);
      if (r.$1 < best) (best, p1, p2) = (r.$1, p, r.$2);
    }
    for (final p in [b.points.first, b.points.last, cb]) {
      final r = _toSegment(p, a.points.first, a.points.last);
      if (r.$1 < best) (best, p1, p2) = (r.$1, r.$2, p);
    }
    return MeasureDim(p1, p2, '${MeasureItem.mm(best)} mm');
  }
  return MeasureDim(ca, cb, '${MeasureItem.mm(_dist(ca, cb))} mm');
}
