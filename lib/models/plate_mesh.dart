import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset;

import 'gear.dart' show GearMesh;

/// Extrusion of a flat plate with holes into a solid (for 3D printing / CAD): rectangle [w] x [h] mm, thickness [t],
/// holes given as closed polygons in the plate's coordinates (any orientation).
GearMesh buildPlateMesh(double w, double h, double t, List<List<Offset>> holes,
    {List<Offset>? outline}) {
  // counter-clockwise: the rectangle, or the given outline (a rectangle with rounded corners...)
  final outer = outline != null && outline.length >= 3
      ? _ccw(outline)
      : [Offset.zero, Offset(w, 0), Offset(w, h), Offset(0, h)];
  final hs = [
    for (final p in holes)
      if (p.length >= 3) _ccw(p)
  ];
  final tris = <double>[];
  void add(Offset a, double za, Offset b, double zb, Offset c, double zc) =>
      tris.addAll([a.dx, a.dy, za, b.dx, b.dy, zb, c.dx, c.dy, zc]);

  // top and bottom faces
  for (final tr in triangulate(outer, hs)) {
    add(tr[0], t, tr[1], t, tr[2], t); // top, facing up
    add(tr[0], 0, tr[2], 0, tr[1], 0); // bottom, facing down
  }
  // side walls: outward for the outline, towards the hole for the holes
  void wall(List<Offset> ring, bool outward) {
    for (var i = 0; i < ring.length; i++) {
      final p = ring[i], q = ring[(i + 1) % ring.length];
      if (outward) {
        add(p, 0, q, 0, p, t);
        add(q, 0, q, t, p, t);
      } else {
        add(p, 0, p, t, q, 0);
        add(q, 0, p, t, q, t);
      }
    }
  }

  wall(outer, true);
  for (final hole in hs) {
    wall(hole, false);
  }
  return GearMesh(Float32List.fromList(tris));
}

List<Offset> _ccw(List<Offset> p) => _area(p) >= 0 ? p : p.reversed.toList();

/// Signed area (positive for a counter-clockwise polygon).
double _area(List<Offset> p) {
  var a = 0.0;
  for (var i = 0; i < p.length; i++) {
    final q = p[(i + 1) % p.length];
    a += p[i].dx * q.dy - q.dx * p[i].dy;
  }
  return a / 2;
}

double _cross(Offset o, Offset a, Offset b) =>
    (a.dx - o.dx) * (b.dy - o.dy) - (a.dy - o.dy) * (b.dx - o.dx);

/// True if segments ab and cd cross each other properly (a shared end point does not count).
bool _crosses(Offset a, Offset b, Offset c, Offset d) {
  const eps = 1e-9;
  final d1 = _cross(a, b, c),
      d2 = _cross(a, b, d),
      d3 = _cross(c, d, a),
      d4 = _cross(c, d, b);
  return ((d1 > eps && d2 < -eps) || (d1 < -eps && d2 > eps)) &&
      ((d3 > eps && d4 < -eps) || (d3 < -eps && d4 > eps));
}

bool _inside(Offset p, List<Offset> poly) {
  var c = false;
  for (var i = 0, j = poly.length - 1; i < poly.length; j = i++) {
    final a = poly[i], b = poly[j];
    if ((a.dy > p.dy) != (b.dy > p.dy) &&
        p.dx < (b.dx - a.dx) * (p.dy - a.dy) / (b.dy - a.dy) + a.dx) c = !c;
  }
  return c;
}

/// Triangles (counter-clockwise) filling the polygon [outer] (counter-clockwise) minus the [holes] (counter-clockwise too).
/// Every hole is joined to the outline by a bridge, then the resulting single polygon is cut into triangles by ear clipping.
List<List<Offset>> triangulate(List<Offset> outer, List<List<Offset>> holes) {
  var poly = List<Offset>.of(outer);
  final pending = [
    for (final h in holes) h.reversed.toList()
  ]; // clockwise when merged
  while (pending.isNotEmpty) {
    // the hole closest to the outline first (any order works, this keeps bridges short)
    pending.sort((a, b) => a
        .map((p) => p.dx)
        .reduce(math.min)
        .compareTo(b.map((p) => p.dx).reduce(math.min)));
    final hole = pending.removeAt(0);
    poly = _bridge(poly, hole, pending);
  }
  return _earClip(poly);
}

/// Merges [hole] into [poly] along the shortest segment that does not cross anything and stays in the material.
List<Offset> _bridge(
    List<Offset> poly, List<Offset> hole, List<List<Offset>> others) {
  final cands = <(double, int, int)>[];
  for (var i = 0; i < poly.length; i++) {
    for (var j = 0; j < hole.length; j++) {
      cands.add(((poly[i] - hole[j]).distanceSquared, i, j));
    }
  }
  cands.sort((a, b) => a.$1.compareTo(b.$1));
  for (final (_, i, j) in cands) {
    final a = poly[i], b = hole[j];
    var ok = true;
    for (var k = 0; k < poly.length && ok; k++) {
      if (_crosses(a, b, poly[k], poly[(k + 1) % poly.length])) ok = false;
    }
    for (var k = 0; k < hole.length && ok; k++) {
      if (_crosses(a, b, hole[k], hole[(k + 1) % hole.length])) ok = false;
    }
    for (final o in others) {
      for (var k = 0; k < o.length && ok; k++) {
        if (_crosses(a, b, o[k], o[(k + 1) % o.length])) ok = false;
      }
    }
    if (!ok) continue;
    final mid = (a + b) / 2;
    if (!_inside(mid, poly))
      continue; // the segment must run through the material
    var inOther = false;
    for (final o in others) {
      if (_inside(mid, o)) inOther = true;
    }
    if (inOther) continue;
    return [
      ...poly.sublist(0, i + 1),
      ...hole.sublist(j),
      ...hole.sublist(0, j),
      hole[j],
      ...poly.sublist(i),
    ];
  }
  return poly; // no bridge found (should not happen for holes inside the plate): the hole is left out
}

bool _inTriangle(Offset p, Offset a, Offset b, Offset c) {
  const eps = 1e-12;
  return _cross(a, b, p) >= -eps &&
      _cross(b, c, p) >= -eps &&
      _cross(c, a, p) >= -eps;
}

List<List<Offset>> _earClip(List<Offset> poly) {
  const eps = 1e-12;
  final idx = List<int>.generate(poly.length, (i) => i);
  final out = <List<Offset>>[];
  var guard = poly.length * poly.length + 10;
  while (idx.length > 3 && guard-- > 0) {
    var clipped = false;
    for (var k = 0; k < idx.length && !clipped; k++) {
      final ia = idx[(k - 1 + idx.length) % idx.length],
          ib = idx[k],
          ic = idx[(k + 1) % idx.length];
      final a = poly[ia], b = poly[ib], c = poly[ic];
      if (_cross(a, b, c) <= eps) continue; // not a convex corner
      var empty = true;
      for (final m in idx) {
        if (m == ia || m == ib || m == ic) continue;
        final p = poly[m];
        if (p == a || p == b || p == c)
          continue; // the copies made by the bridges
        if (_inTriangle(p, a, b, c)) {
          empty = false;
          break;
        }
      }
      if (empty) {
        out.add([a, b, c]);
        idx.removeAt(k);
        clipped = true;
      }
    }
    if (!clipped) {
      // no clean ear: clip a flat corner (an empty triangle, it keeps the surface closed), else give up on this corner
      var k = 0;
      for (var q = 0; q < idx.length; q++) {
        final a = poly[idx[(q - 1 + idx.length) % idx.length]],
            b = poly[idx[q]],
            c = poly[idx[(q + 1) % idx.length]];
        if (_cross(a, b, c).abs() <= 1e-9) {
          k = q;
          break;
        }
      }
      final a = poly[idx[(k - 1 + idx.length) % idx.length]],
          b = poly[idx[k]],
          c = poly[idx[(k + 1) % idx.length]];
      out.add([a, b, c]);
      idx.removeAt(k);
    }
  }
  if (idx.length == 3) out.add([poly[idx[0]], poly[idx[1]], poly[idx[2]]]);
  return out;
}

/// The outline of a rectangle [w] x [h] whose corners are rounded with the radii [r] (top-left, top-right, bottom-right,
/// bottom-left, in mm): a closed polygon, counter-clockwise, origin bottom-left. A corner of radius 0 stays sharp.
List<Offset> roundedOutline(double w, double h, List<double> r,
    [int arc = 16]) {
  final tl = r[0], tr = r[1], br = r[2], bl = r[3];
  final pts = <Offset>[];
  void arcAround(double cx, double cy, double rad, double fromDeg) {
    if (rad < 1e-6) {
      pts.add(Offset(cx, cy)); // sharp corner
      return;
    }
    for (var i = 0; i <= arc; i++) {
      final a = (fromDeg + 90 * i / arc) * math.pi / 180;
      pts.add(Offset(cx + rad * math.cos(a), cy + rad * math.sin(a)));
    }
  }

  // going counter-clockwise from the bottom edge: bottom-right, top-right, top-left, bottom-left corners
  arcAround(w - br, br, br, 270);
  arcAround(w - tr, h - tr, tr, 0);
  arcAround(tl, h - tl, tl, 90);
  arcAround(bl, bl, bl, 180);
  // drop points that coincide (a half-round end: the two arcs meet in the middle of the edge)
  final out = <Offset>[];
  for (final p in pts) {
    if (out.isEmpty || (out.last - p).distance > 1e-9) out.add(p);
  }
  if (out.length > 1 && (out.first - out.last).distance <= 1e-9)
    out.removeLast();
  return out;
}

/// A closed polygon for a round hole: [n] points, counter-clockwise.
List<Offset> circlePolygon(double cx, double cy, double r, [int n = 40]) => [
      for (var i = 0; i < n; i++)
        Offset(cx + r * math.cos(2 * math.pi * i / n),
            cy + r * math.sin(2 * math.pi * i / n))
    ];

/// A closed polygon for a slot (a stadium): the segment from [a] to [b] widened by [r] on each side, counter-clockwise.
List<Offset> slotPolygon(Offset a, Offset b, double r, [int arc = 20]) {
  final theta = math.atan2(b.dy - a.dy, b.dx - a.dx);
  final pts = <Offset>[];
  void arcAround(Offset c, double from) {
    for (var i = 0; i <= arc; i++) {
      final ang = from + math.pi * i / arc;
      pts.add(Offset(c.dx + r * math.cos(ang), c.dy + r * math.sin(ang)));
    }
  }

  arcAround(
      b,
      theta -
          math.pi /
              2); // round end around b, from its right side to its left side
  arcAround(a, theta + math.pi / 2); // then round end around a
  // drop consecutive copies (a slot as wide as it is long is a circle)
  final out = <Offset>[];
  for (final p in pts) {
    if (out.isEmpty || (out.last - p).distance > 1e-9) out.add(p);
  }
  if (out.length > 1 && (out.first - out.last).distance <= 1e-9)
    out.removeLast();
  return out;
}
