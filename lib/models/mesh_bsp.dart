import 'dart:math' as math;
import 'dart:typed_data';

/// The triangles of a part sorted once in a BSP tree (binary space partition), so that any view gives them far to near exactly:
/// sorting by the depth of their centres is wrong where two surfaces are close one behind the other (the wall of a hole, the
/// inside of a box), and a piece of the far one then shows over the near one. A triangle that crosses the plane of another is cut
/// in two along it.
class MeshBsp {
  MeshBsp._(this.tris, this.normals, this.origin, this._planes, this._front,
      this._back, this._onStart, this._onCount, this._on, this._loose);

  /// 9 numbers per triangle (3 corners x, y, z), as given or cut.
  final Float32List tris;

  /// 9 numbers per triangle: the normal at each corner (null if none were given).
  final Float32List? normals;

  /// For each triangle, the triangle it comes from in what was given.
  final Int32List origin;

  int get count => origin.length;

  final Float64List _planes; // nx, ny, nz, d per node
  final Int32List _front, _back; // child node, -1: none
  final Int32List _onStart,
      _onCount; // the triangles in the plane of the node, in _on
  final Int32List _on;
  final Uint8List
      _loose; // 1: a leaf not sorted (too many cuts), sorted by depth at each view; 2: one surface, any order is right

  /// The triangles far to near, for a view looking along -[v] (v: the direction towards the viewer).
  List<int> order(double vx, double vy, double vz) {
    final out = Int32List(count);
    var o = 0;
    if (_front.isEmpty) return out;
    // explicit stack: a node to open (>= 0), or the triangles of node -k-1 to put out; each node goes in at most twice
    final stack = Int32List(_front.length * 2 + 2);
    var top = 0;
    stack[top++] = 0;
    while (top > 0) {
      final s = stack[--top];
      if (s < 0) {
        final nd = -s - 1;
        final a = _onStart[nd], c = _onCount[nd];
        if (_loose[nd] != 1) {
          for (var k = a; k < a + c; k++) {
            out[o++] = _on[k];
          }
        } else {
          final ids = [for (var k = a; k < a + c; k++) _on[k]];
          double depth(int t) {
            final b = t * 9;
            return (tris[b] + tris[b + 3] + tris[b + 6]) * vx +
                (tris[b + 1] + tris[b + 4] + tris[b + 7]) * vy +
                (tris[b + 2] + tris[b + 5] + tris[b + 8]) * vz;
          }

          ids.sort((p, q) => depth(p).compareTo(depth(q)));
          for (final t in ids) {
            out[o++] = t;
          }
        }
        continue;
      }
      final toViewer = _planes[s * 4] * vx +
              _planes[s * 4 + 1] * vy +
              _planes[s * 4 + 2] * vz >
          0;
      // the far side first, then the plane, then the near side (pushed in reverse)
      final far = toViewer ? _back[s] : _front[s];
      final near = toViewer ? _front[s] : _back[s];
      if (near >= 0) stack[top++] = near;
      stack[top++] = -s - 1;
      if (far >= 0) stack[top++] = far;
    }
    return Int32List.sublistView(out, 0, o);
  }
}

/// Builds the tree of [tris] (9 numbers per triangle), with their corner [normals] and [origin] if any. [maxGrowth]: past this
/// many times the triangles given, the parts left are no longer cut (sorted by depth instead).
MeshBsp buildBsp(Float32List tris,
    {Float32List? normals, Int32List? origin, double maxGrowth = 3}) {
  final n0 = tris.length ~/ 9;
  final p = <double>[...tris];
  final nr = normals == null ? null : <double>[...normals];
  final org = <int>[
    for (var i = 0; i < n0; i++) origin != null ? origin[i] : i
  ];
  final pl =
      <double>[]; // the plane of each triangle (of the triangle it comes from): nx, ny, nz, d
  var lo = double.infinity, hi = -double.infinity;
  for (var i = 0; i < n0; i++) {
    final k = i * 9;
    final ux = p[k + 3] - p[k],
        uy = p[k + 4] - p[k + 1],
        uz = p[k + 5] - p[k + 2];
    final wx = p[k + 6] - p[k],
        wy = p[k + 7] - p[k + 1],
        wz = p[k + 8] - p[k + 2];
    var nx = uy * wz - uz * wy, ny = uz * wx - ux * wz, nz = ux * wy - uy * wx;
    final l = math.sqrt(nx * nx + ny * ny + nz * nz);
    if (l > 0) {
      nx /= l;
      ny /= l;
      nz /= l;
    }
    pl.addAll([nx, ny, nz, nx * p[k] + ny * p[k + 1] + nz * p[k + 2]]);
    for (var q = 0; q < 9; q++) {
      lo = math.min(lo, p[k + q]);
      hi = math.max(hi, p[k + q]);
    }
  }
  final eps = math.max(1e-9, (hi - lo).abs() * 1e-6);
  final cap = (n0 * maxGrowth).ceil();

  final planes = <double>[];
  final front = <int>[], back = <int>[];
  final onStart = <int>[], onCount = <int>[], loose = <int>[];
  final on = <int>[];
  int newNode() {
    planes.addAll(const [0, 0, 0, 0]);
    front.add(-1);
    back.add(-1);
    onStart.add(0);
    onCount.add(0);
    loose.add(0);
    return front.length - 1;
  }

  // a new triangle from points of triangle [t]: corners given as (a, b, s) = the point a + (b - a) * s
  void addFrom(int t, List<(int, int, double)> c) {
    final k = t * 9;
    for (final (a, b, s) in c) {
      for (var q = 0; q < 3; q++) {
        p.add(p[k + a * 3 + q] + (p[k + b * 3 + q] - p[k + a * 3 + q]) * s);
        if (nr != null) {
          nr.add(
              nr[k + a * 3 + q] + (nr[k + b * 3 + q] - nr[k + a * 3 + q]) * s);
        }
      }
    }
    org.add(org[t]);
    pl.addAll([pl[t * 4], pl[t * 4 + 1], pl[t * 4 + 2], pl[t * 4 + 3]]);
  }

  bool flat(int t) =>
      pl[t * 4] == 0 && pl[t * 4 + 1] == 0 && pl[t * 4 + 2] == 0;

  final work = <(int, List<int>)>[];
  if (n0 > 0) work.add((newNode(), [for (var i = 0; i < n0; i++) i]));
  final d = List<double>.filled(3, 0);
  while (work.isNotEmpty) {
    final (node, set) = work.removeLast();
    // the plane that cuts the fewest triangles and halves the rest best, among a few candidates
    var best = -1;
    var bestCost = double.infinity;
    final tooMany = org.length > cap;
    // all on one side of every plane tried: a convex (or concave) surface, a fillet, a cylinder. Seen from any side its faces
    // turned to the viewer never cover one another: sorting them by depth is right, and cutting them one by one would take
    // a time growing with the square of their number
    var oneSided = true;
    if (!tooMany) {
      // more planes tried on a big set: a well balanced cut there saves a lot of work below
      final step = math.max(1, set.length ~/ (set.length > 2000 ? 24 : 6));
      final probe = math.max(1, set.length ~/ 300);
      for (var c = 0; c < set.length; c += step) {
        final t = set[c];
        if (flat(t)) continue;
        var f = 0, b = 0, cut = 0;
        for (var j = 0; j < set.length; j += probe) {
          final u = set[j] * 9;
          var pos = false, neg = false;
          for (var q = 0; q < 3; q++) {
            final x = pl[t * 4] * p[u + q * 3] +
                pl[t * 4 + 1] * p[u + q * 3 + 1] +
                pl[t * 4 + 2] * p[u + q * 3 + 2] -
                pl[t * 4 + 3];
            if (x > eps) pos = true;
            if (x < -eps) neg = true;
          }
          if (pos && neg) {
            cut++;
          } else if (pos) {
            f++;
          } else if (neg) {
            b++;
          }
        }
        if (cut > 0 || (f > 0 && b > 0)) oneSided = false;
        final cost = cut * 6.0 + (f - b).abs();
        if (cost < bestCost) {
          bestCost = cost;
          best = t;
        }
      }
    }
    if (best >= 0 && oneSided && set.length > 24) {
      // a closer look before taking it as one surface: more planes, all the triangles
      final step = math.max(1, set.length ~/ 24);
      for (var c = 0; c < set.length && oneSided; c += step) {
        final t = set[c];
        if (flat(t)) continue;
        var f = 0, b = 0;
        for (final j in set) {
          final u = j * 9;
          for (var q = 0; q < 3; q++) {
            final x = pl[t * 4] * p[u + q * 3] +
                pl[t * 4 + 1] * p[u + q * 3 + 1] +
                pl[t * 4 + 2] * p[u + q * 3 + 2] -
                pl[t * 4 + 3];
            if (x > eps) f++;
            if (x < -eps) b++;
          }
          if (f > 0 && b > 0) {
            oneSided = false;
            break;
          }
        }
      }
      if (oneSided) best = -1;
    }
    if (best < 0) {
      // nothing to cut with (or cut enough): a leaf, sorted by depth at each view; one surface needs no sort
      onStart[node] = on.length;
      onCount[node] = set.length;
      loose[node] = oneSided && !tooMany ? 2 : 1;
      on.addAll(set);
      continue;
    }
    final nx = pl[best * 4], ny = pl[best * 4 + 1], nz = pl[best * 4 + 2];
    final dd = pl[best * 4 + 3];
    planes[node * 4] = nx;
    planes[node * 4 + 1] = ny;
    planes[node * 4 + 2] = nz;
    planes[node * 4 + 3] = dd;
    final here = <int>[], fs = <int>[], bs = <int>[];
    for (final t in set) {
      final u = t * 9;
      var pos = 0, neg = 0;
      for (var q = 0; q < 3; q++) {
        d[q] = nx * p[u + q * 3] +
            ny * p[u + q * 3 + 1] +
            nz * p[u + q * 3 + 2] -
            dd;
        if (d[q] > eps) pos++;
        if (d[q] < -eps) neg++;
      }
      if (pos == 0 && neg == 0) {
        here.add(t);
      } else if (neg == 0) {
        fs.add(t);
      } else if (pos == 0) {
        bs.add(t);
      } else {
        // cut along the plane: the corners on each side, plus the points where the edges cross it
        final f = <(int, int, double)>[], b = <(int, int, double)>[];
        for (var q = 0; q < 3; q++) {
          final r = (q + 1) % 3;
          final sq = d[q] > eps ? 1 : (d[q] < -eps ? -1 : 0);
          final sr = d[r] > eps ? 1 : (d[r] < -eps ? -1 : 0);
          if (sq >= 0) f.add((q, q, 0));
          if (sq <= 0) b.add((q, q, 0));
          if (sq * sr < 0) {
            final x = (q, r, d[q] / (d[q] - d[r]));
            f.add(x);
            b.add(x);
          }
        }
        for (final (poly, into) in [(f, fs), (b, bs)]) {
          for (var k = 1; k + 1 < poly.length; k++) {
            addFrom(t, [poly[0], poly[k], poly[k + 1]]);
            into.add(org.length - 1);
          }
        }
      }
    }
    onStart[node] = on.length;
    onCount[node] = here.length;
    on.addAll(here);
    if (fs.isNotEmpty) {
      final c = newNode();
      front[node] = c;
      work.add((c, fs));
    }
    if (bs.isNotEmpty) {
      final c = newNode();
      back[node] = c;
      work.add((c, bs));
    }
  }
  // keep only the triangles in the tree (not the ones that were cut), numbered in the order of the tree
  final m = on.length;
  final pt = Float32List(m * 9);
  final nt = nr == null ? null : Float32List(m * 9);
  final ot = Int32List(m);
  for (var k = 0; k < m; k++) {
    final t = on[k];
    pt.setRange(k * 9, k * 9 + 9, p, t * 9);
    if (nt != null) nt.setRange(k * 9, k * 9 + 9, nr!, t * 9);
    ot[k] = org[t];
  }
  return MeshBsp._(
      pt,
      nt,
      ot,
      Float64List.fromList(planes),
      Int32List.fromList(front),
      Int32List.fromList(back),
      Int32List.fromList(onStart),
      Int32List.fromList(onCount),
      Int32List.fromList([for (var k = 0; k < m; k++) k]),
      Uint8List.fromList(loose));
}
