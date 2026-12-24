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
  late final List<bool> wide; // in a wide plane (a real flat face), not a fillet/chamfer strip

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
      final ux = v[k + 3] - v[k], uy = v[k + 4] - v[k + 1], uz = v[k + 5] - v[k + 2];
      final wx = v[k + 6] - v[k], wy = v[k + 7] - v[k + 1], wz = v[k + 8] - v[k + 2];
      var nx = uy * wz - uz * wy, ny = uz * wx - ux * wz, nz = ux * wy - uy * wx;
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
        final x = v[k + q * 3].toDouble(), y = v[k + q * 3 + 1].toDouble(), z = v[k + q * 3 + 2].toDouble();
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
        byEdge.putIfAbsent(edgeKey(vid[i * 3 + q], vid[i * 3 + (q + 1) % 3]), () => []).add(i);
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
          final dot = normal[j * 3] * n0[0] + normal[j * 3 + 1] * n0[1] + normal[j * 3 + 2] * n0[2];
          if (dot < 0.9995) continue;
          final p = verts[vid[j * 3]];
          if ((n0[0] * p[0] + n0[1] * p[1] + n0[2] * p[2] - d0).abs() > 0.05) continue;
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
      final longest = [for (var c = 0; c < 3; c++) hi[c] - lo[c]].reduce(math.max);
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
      normal[a * 3] * normal[b * 3] + normal[a * 3 + 1] * normal[b * 3 + 1] + normal[a * 3 + 2] * normal[b * 3 + 2];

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
            if (edgeKey(vid[j * 3 + r], vid[j * 3 + (r + 1) % 3]) == edgeKey(a, b)) shared = true;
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
        size = const [];

  MeasureItem.face({
    required this.area,
    required this.planar,
    required this.normal,
    required this.size,
    required List<double> centre,
    required this.triangles,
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

  String get title {
    if (isFace) return planar ? 'Face plane' : 'Surface courbe';
    if (isCircle) return 'Cercle';
    if (isArc) return 'Arc';
    return 'Arete';
  }

  /// The lines to read, in mm.
  List<String> get lines {
    if (isFace) {
      final s = [...size]..sort((a, b) => b.compareTo(a));
      return [
        'Aire ${area.toStringAsFixed(area < 100 ? 1 : 0)} mm2',
        if (planar && s.length == 3) 'Etendue ${mm(s[0])} x ${mm(s[1])} mm',
        if (!planar) 'Etendue ${size.map(mm).join(' x ')} mm',
      ];
    }
    if (isCircle) {
      return ['Diametre ${mm(radius! * 2)} mm', 'Rayon ${mm(radius!)} mm', 'Perimetre ${mm(length)} mm'];
    }
    if (isArc) return ['Longueur ${mm(length)} mm', 'Rayon ${mm(radius!)} mm'];
    return ['Longueur ${mm(length)} mm'];
  }
}

double _dist(List<double> a, List<double> b) =>
    math.sqrt(math.pow(a[0] - b[0], 2) + math.pow(a[1] - b[1], 2) + math.pow(a[2] - b[2], 2));

/// Nearest point of the segment [a, b] to [p], and its distance.
(double, List<double>) _toSegment(List<double> p, List<double> a, List<double> b) {
  final ab = [b[0] - a[0], b[1] - a[1], b[2] - a[2]];
  final l2 = ab[0] * ab[0] + ab[1] * ab[1] + ab[2] * ab[2];
  var t = l2 == 0 ? 0.0 : ((p[0] - a[0]) * ab[0] + (p[1] - a[1]) * ab[1] + (p[2] - a[2]) * ab[2]) / l2;
  t = t.clamp(0.0, 1.0);
  final q = [a[0] + ab[0] * t, a[1] + ab[1] * t, a[2] + ab[2] * t];
  return (_dist(p, q), q);
}

/// Radius of the circle through three points (null if they are in line).
double? _circumRadius(List<double> a, List<double> b, List<double> c) {
  final ab = _dist(a, b), bc = _dist(b, c), ca = _dist(c, a);
  final u = [b[0] - a[0], b[1] - a[1], b[2] - a[2]], w = [c[0] - a[0], c[1] - a[1], c[2] - a[2]];
  final cx = u[1] * w[2] - u[2] * w[1], cy = u[2] * w[0] - u[0] * w[2], cz = u[0] * w[1] - u[1] * w[0];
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
        final l1 = _dist(t.verts[from], t.verts[tip]), l2 = _dist(t.verts[tip], t.verts[nextTo]);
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
    return MeasureItem.edge(points: [a, b], length: _dist(a, b), triangles: face);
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
  return MeasureItem.edge(points: pts, length: len, radius: radius, closed: closed, triangles: face);
}

/// The reading between two things the user picked (mm), in words.
List<String> between(MeasureItem a, MeasureItem b) {
  final out = <String>[];
  final cc = _dist(a.centre, b.centre);
  if (a.isFace && b.isFace && a.planar && b.planar) {
    final dp = a.normal[0] * b.normal[0] + a.normal[1] * b.normal[1] + a.normal[2] * b.normal[2];
    if (dp.abs() > 0.998) {
      final d = [for (var q = 0; q < 3; q++) b.centre[q] - a.centre[q]];
      final gap = (d[0] * a.normal[0] + d[1] * a.normal[1] + d[2] * a.normal[2]).abs();
      out.add('Ecart entre les deux faces (paralleles) : ${MeasureItem.mm(gap)} mm');
    } else {
      final ang = math.acos(dp.abs().clamp(0.0, 1.0)) * 180 / math.pi;
      out.add('Angle entre les deux faces : ${ang.toStringAsFixed(1)} deg');
    }
  } else if (a.isCircle && b.isCircle) {
    out.add('Entraxe : ${MeasureItem.mm(cc)} mm');
    out.add('Bord a bord : ${MeasureItem.mm(math.max(0.0, cc - a.radius! - b.radius!))} mm');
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
      out.add('Ecart entre les deux aretes (paralleles) : ${MeasureItem.mm(best)} mm');
    } else {
      out.add('Distance la plus courte : ${MeasureItem.mm(best)} mm');
      out.add('Angle : ${(math.acos(dp.clamp(0.0, 1.0)) * 180 / math.pi).toStringAsFixed(1)} deg');
    }
  } else if (a.isFace != b.isFace && (a.isFace ? a : b).planar) {
    final f = a.isFace ? a : b, e = a.isFace ? b : a;
    final d = [for (var q = 0; q < 3; q++) e.centre[q] - f.centre[q]];
    out.add('Distance a la face : ${MeasureItem.mm((d[0] * f.normal[0] + d[1] * f.normal[1] + d[2] * f.normal[2]).abs())} mm');
  }
  out.add('Entre les centres : ${MeasureItem.mm(cc)} mm');
  return out;
}
