import 'dart:math' as math;
import 'dart:typed_data';

import 'gear.dart' show GearMesh;
import 'text_strokes.dart';

// ---------------------------------------------------------------------------------------------------------------
// Free-form solids. The assistant describes a part as a short program of shapes combined together (the way a CAD sketch is made
// of blocks, cylinders, spheres..., added to or cut out of each other); the app evaluates it as a signed distance field and turns it
// into a triangle mesh (marching tetrahedra), so rounded edges, round holes, curved supports... all work.
//
// The text, one instruction per line (millimetres, Z up, X to the right, Y away from the viewer):
//   part Name                         starts a new piece (each piece is printed on its own)
//   + box c=0,0,5 s=40,30,10 round=2  add a block (c = centre, s = sizes, round = radius of the edges)
//   - cyl c=0,0,5 r=12 h=20 axis=z    cut a cylinder (axis x, y or z; default z)
//   & sphere r=30                     keep only what is inside the shape (intersection)
// Shapes: box (s, round), cyl (r, h, round), cone (r bottom, r2 top, h), sphere (r), ell (s: an ellipsoid), capsule (r, h total
// length, axis), torus (rb big radius, r tube radius, axis), ext (pts=x,y/x,y/... a polygon, z0=, z1= the extrusion).
// Any shape: c=x,y,z  rx= ry= rz= (degrees, around its centre)  k= (smooth blend radius with what is already there).
// Lettering: - text c=x,y,z size=4 txt=BOOT plane=top d=0.5 engraves capitals (+ text: raised); see text_strokes.dart.
// Lines starting with # are comments.

/// What went wrong in a text, or the pieces built from it.
class SolidResult {
  SolidResult(this.names, this.meshes, this.problems,
      [this.offsets = const []]);

  final List<String> names;
  final List<GearMesh> meshes;

  /// For each piece, what to add to a point of its mesh to get back to the frame the text was written in (the meshes are
  /// centred on X/Y and rest on Z = 0).
  final List<List<double>> offsets;
  final List<String> problems;

  bool get ok => meshes.isNotEmpty && problems.isEmpty;
}

class _Shape {
  _Shape(this.op, this.kind, this.k);

  final String op; // + - &
  final String kind;
  final double k;

  // placement
  double cx = 0, cy = 0, cz = 0;
  // inverse rotation matrix (row-major 3x3), identity by default
  List<double> inv = const [1, 0, 0, 0, 1, 0, 0, 0, 1];
  bool rotated = false;

  double sx = 10, sy = 10, sz = 10; // box, ell sizes
  double r = 5, r2 = 5, h = 10, big = 10, round = 0;
  int axis = 2;
  List<double> poly = const []; // x0,y0,x1,y1...
  double z0 = 0, z1 = 10;

  /// A radius around the centre that contains the shape (to size the grid).
  double get reach {
    switch (kind) {
      case 'box':
      case 'ell':
        return 0.5 * math.sqrt(sx * sx + sy * sy + sz * sz);
      case 'cyl':
        return math.sqrt(r * r + h * h / 4);
      case 'cone':
        return math.sqrt(math.max(r, r2) * math.max(r, r2) + h * h / 4);
      case 'sphere':
        return r;
      case 'capsule':
        return h / 2 + r;
      case 'torus':
        return big + r;
      default:
        var m = 0.0;
        for (var i = 0; i < poly.length; i += 2) {
          m = math.max(
              m, math.sqrt(poly[i] * poly[i] + poly[i + 1] * poly[i + 1]));
        }
        return math.sqrt(m * m +
            math.max(z0.abs(), z1.abs()) * math.max(z0.abs(), z1.abs()));
    }
  }

  double dist(double x, double y, double z) {
    var px = x - cx, py = y - cy, pz = z - cz;
    if (rotated) {
      final a = px, b = py, c = pz;
      px = inv[0] * a + inv[1] * b + inv[2] * c;
      py = inv[3] * a + inv[4] * b + inv[5] * c;
      pz = inv[6] * a + inv[7] * b + inv[8] * c;
    }
    // bring the shape's own axis to Z
    if (axis == 0) {
      final t = px;
      px = py;
      py = pz;
      pz = t;
    } else if (axis == 1) {
      final t = py;
      py = pz;
      pz = px;
      px = t;
    }
    switch (kind) {
      case 'box':
        final rd = math.min(round, math.min(sx, math.min(sy, sz)) / 2);
        final qx = px.abs() - (sx / 2 - rd),
            qy = py.abs() - (sy / 2 - rd),
            qz = pz.abs() - (sz / 2 - rd);
        final ox = math.max(qx, 0), oy = math.max(qy, 0), oz = math.max(qz, 0);
        return math.sqrt(ox * ox + oy * oy + oz * oz) +
            math.min(math.max(qx, math.max(qy, qz)), 0) -
            rd;
      case 'ell':
        final a = px / (sx / 2), b = py / (sy / 2), c = pz / (sz / 2);
        return (math.sqrt(a * a + b * b + c * c) - 1) *
            math.min(sx, math.min(sy, sz)) /
            2;
      case 'cyl':
        final rd = math.min(round, math.min(r, h / 2));
        final dx = math.sqrt(px * px + py * py) - (r - rd),
            dy = pz.abs() - (h / 2 - rd);
        return math.min(math.max(dx, dy), 0) +
            math.sqrt(math.max(dx, 0) * math.max(dx, 0) +
                math.max(dy, 0) * math.max(dy, 0)) -
            rd;
      case 'sphere':
        return math.sqrt(px * px + py * py + pz * pz) - r;
      case 'capsule':
        final half = math.max(h / 2 - r, 0);
        final cz2 = pz.clamp(-half, half);
        return math.sqrt(px * px + py * py + (pz - cz2) * (pz - cz2)) - r;
      case 'torus':
        final q = math.sqrt(px * px + py * py) - big;
        return math.sqrt(q * q + pz * pz) - r;
      case 'cone':
        final hh = h / 2;
        final qx = math.sqrt(px * px + py * py), qy = pz;
        final k1x = r2, k1y = hh, k2x = r2 - r, k2y = 2 * hh;
        final cax = qx - math.min(qx, qy < 0 ? r : r2), cay = qy.abs() - hh;
        final dot2k2 = k2x * k2x + k2y * k2y;
        final t =
            (((k1x - qx) * k2x + (k1y - qy) * k2y) / dot2k2).clamp(0.0, 1.0);
        final cbx = qx - k1x + k2x * t, cby = qy - k1y + k2y * t;
        final s = (cbx < 0 && cay < 0) ? -1.0 : 1.0;
        return s *
            math.sqrt(math.min(cax * cax + cay * cay, cbx * cbx + cby * cby));
      default: // ext: a polygon pushed along Z between z0 and z1
        final n = poly.length ~/ 2;
        var d =
            (px - poly[0]) * (px - poly[0]) + (py - poly[1]) * (py - poly[1]);
        var s = 1.0;
        for (var i = 0, j = n - 1; i < n; j = i, i++) {
          final ex = poly[j * 2] - poly[i * 2],
              ey = poly[j * 2 + 1] - poly[i * 2 + 1];
          final wx = px - poly[i * 2], wy = py - poly[i * 2 + 1];
          final t = ((wx * ex + wy * ey) / (ex * ex + ey * ey)).clamp(0.0, 1.0);
          final bx = wx - ex * t, by = wy - ey * t;
          d = math.min(d, bx * bx + by * by);
          final c1 = py >= poly[i * 2 + 1],
              c2 = py < poly[j * 2 + 1],
              c3 = ex * wy > ey * wx;
          if ((c1 && c2 && c3) || (!c1 && !c2 && !c3)) s = -s;
        }
        final d2 = s * math.sqrt(d);
        final mid = (z0 + z1) / 2, half = (z1 - z0).abs() / 2;
        final wx2 = d2,
            wy2 = (pz + cz - mid).abs() -
                half; // ext is placed by z0/z1, not by c
        return math.min(math.max(wx2, wy2), 0) +
            math.sqrt(math.max(wx2, 0) * math.max(wx2, 0) +
                math.max(wy2, 0) * math.max(wy2, 0));
    }
  }
}

class _Part {
  _Part(this.name);

  final String name;
  final List<_Shape> shapes = [];
}

/// Reads the text; [problems] gets what could not be understood.
List<_Part> _parse(String text, List<String> problems) {
  final parts = <_Part>[];
  var lineNo = 0;
  text = expandTexts(text);
  for (var raw in text.split(RegExp(r'[\r\n]+'))) {
    lineNo++;
    raw = raw.trim();
    final hash = raw.indexOf('#');
    if (hash >= 0) raw = raw.substring(0, hash).trim();
    if (raw.isEmpty) continue;
    final w = raw.split(RegExp(r'\s+'));
    if (w.first == 'part') {
      parts.add(_Part(
          w.length > 1 ? w.sublist(1).join(' ') : 'Piece ${parts.length + 1}'));
      continue;
    }
    final op = w.first;
    if (!const ['+', '-', '&'].contains(op) || w.length < 2) {
      problems.add('Ligne $lineNo illisible : "$raw".');
      continue;
    }
    final kind = w[1];
    if (!const [
      'box',
      'cyl',
      'cone',
      'sphere',
      'ell',
      'capsule',
      'torus',
      'ext'
    ].contains(kind)) {
      problems.add('Ligne $lineNo : forme "$kind" inconnue.');
      continue;
    }
    final args = <String, String>{};
    for (final t in w.skip(2)) {
      final eq = t.indexOf('=');
      if (eq > 0) args[t.substring(0, eq).toLowerCase()] = t.substring(eq + 1);
    }
    double num(String k, double def) => double.tryParse(args[k] ?? '') ?? def;
    List<double> list(String k, int n, List<double> def) {
      final v = args[k];
      if (v == null) return def;
      final p = [for (final s in v.split(',')) double.tryParse(s)];
      if (p.length != n || p.contains(null)) {
        problems.add(
            'Ligne $lineNo : "$k" attend $n nombres separes par des virgules.');
        return def;
      }
      return [for (final x in p) x!];
    }

    final s = _Shape(op, kind, math.max(0, num('k', 0)));
    final c = list('c', 3, const [0, 0, 0]);
    s.cx = c[0];
    s.cy = c[1];
    s.cz = c[2];
    if (kind == 'box' || kind == 'ell') {
      final sz = list('s', 3, const [10, 10, 10]);
      s.sx = sz[0].abs();
      s.sy = sz[1].abs();
      s.sz = sz[2].abs();
    }
    s.r = num('r', 5).abs();
    s.r2 = num('r2', s.r).abs();
    s.h = num('h', 10).abs();
    s.big = num('rb', 10).abs();
    s.round = math.max(0, num('round', 0));
    s.axis = switch ((args['axis'] ?? 'z').toLowerCase()) {
      'x' => 0,
      'y' => 1,
      _ => 2
    };
    if (kind == 'ext') {
      final pts = (args['pts'] ?? '').split('/');
      final poly = <double>[];
      for (final p in pts) {
        final xy = p.split(',');
        if (xy.length != 2) continue;
        final x = double.tryParse(xy[0]), y = double.tryParse(xy[1]);
        if (x != null && y != null) poly.addAll([x, y]);
      }
      if (poly.length < 6) {
        problems.add(
            'Ligne $lineNo : "ext" demande au moins 3 points (pts=x,y/x,y/x,y).');
        continue;
      }
      s.poly = poly;
      s.z0 = num('z0', 0);
      s.z1 = num('z1', 10);
      s.cx = 0;
      s.cy = 0;
      s.cz = 0;
    }
    final rx = num('rx', 0), ry = num('ry', 0), rz = num('rz', 0);
    if (rx != 0 || ry != 0 || rz != 0) {
      s.rotated = true;
      s.inv = _inverseRotation(rx, ry, rz);
    }
    if (parts.isEmpty) parts.add(_Part('Piece'));
    parts.last.shapes.add(s);
  }
  return parts;
}

/// The inverse of Rz * Ry * Rx (angles in degrees), row-major.
List<double> _inverseRotation(double rx, double ry, double rz) {
  final a = rx * math.pi / 180, b = ry * math.pi / 180, c = rz * math.pi / 180;
  final ca = math.cos(a),
      sa = math.sin(a),
      cb = math.cos(b),
      sb = math.sin(b),
      cc = math.cos(c),
      sc = math.sin(c);
  // R = Rz * Ry * Rx
  final r = [
    cc * cb,
    cc * sb * sa - sc * ca,
    cc * sb * ca + sc * sa,
    sc * cb,
    sc * sb * sa + cc * ca,
    sc * sb * ca - cc * sa,
    -sb,
    cb * sa,
    cb * ca,
  ];
  // the inverse of a rotation is its transpose
  return [r[0], r[3], r[6], r[1], r[4], r[7], r[2], r[5], r[8]];
}

double _smoothMin(double a, double b, double k) {
  final h = (0.5 + 0.5 * (b - a) / k).clamp(0.0, 1.0);
  return b * (1 - h) + a * h - k * h * (1 - h);
}

double _smoothMax(double a, double b, double k) => -_smoothMin(-a, -b, k);

double _field(List<_Shape> shapes, double x, double y, double z) {
  var d = 1e9;
  var any = false;
  for (final s in shapes) {
    final v = s.dist(x, y, z);
    if (!any) {
      // a part that starts with a cut or an intersection has nothing to cut yet: it starts empty
      d = s.op == '+' ? v : 1e9;
      any = true;
      continue;
    }
    switch (s.op) {
      case '+':
        d = s.k > 0 ? _smoothMin(d, v, s.k) : math.min(d, v);
      case '-':
        d = s.k > 0 ? _smoothMax(d, -v, s.k) : math.max(d, -v);
      default:
        d = s.k > 0 ? _smoothMax(d, v, s.k) : math.max(d, v);
    }
  }
  return d;
}

// The six tetrahedra of a cube, all sharing the diagonal 0-6 (corner numbering: bit0 = x, bit1 = y, bit2 = z).
const _tets = [
  [0, 1, 3, 7],
  [0, 3, 2, 7],
  [0, 2, 6, 7],
  [0, 6, 4, 7],
  [0, 4, 5, 7],
  [0, 5, 1, 7],
];

/// Evaluates every piece of [text] and builds its mesh. Each mesh is centred on X/Y and rests on Z = 0.
/// [maxTriangles] makes the grid coarser when a piece would need more.
SolidResult buildSolid(String text,
    {double? resolution, int maxTriangles = 900000}) {
  final problems = <String>[];
  final parts = _parse(text, problems);
  final names = <String>[];
  final meshes = <GearMesh>[];
  final offsets = <List<double>>[];
  for (final part in parts) {
    if (!part.shapes.any((s) => s.op == '+')) {
      problems.add('La piece "${part.name}" n\'a aucune forme ajoutee (+).');
      continue;
    }
    var h = resolution;
    GearMesh? mesh;
    List<double>? off;
    for (var attempt = 0; attempt < 4 && mesh == null; attempt++) {
      final m = _mesh(part, h, maxTriangles, problems, (o) => off = o);
      if (m == null) break;
      if (m.count > maxTriangles) {
        h = (h ?? 0.5) * 1.35;
        continue;
      }
      mesh = m;
    }
    if (mesh == null || mesh.count == 0) {
      if (!problems.any((p) => p.contains(part.name)))
        problems.add('La piece "${part.name}" est vide.');
      continue;
    }
    names.add(part.name);
    meshes.add(mesh);
    offsets.add(off ?? const [0, 0, 0]);
  }
  return SolidResult(names, meshes, problems, offsets);
}

GearMesh? _mesh(_Part part, double? res, int maxTriangles,
    List<String> problems, void Function(List<double>) setOffset) {
  // the volume that can hold the part: around what is added
  var minX = 1e9, minY = 1e9, minZ = 1e9, maxX = -1e9, maxY = -1e9, maxZ = -1e9;
  for (final s in part.shapes) {
    if (s.op != '+') continue;
    final r = s.reach + s.k;
    minX = math.min(minX, s.cx - r);
    maxX = math.max(maxX, s.cx + r);
    minY = math.min(minY, s.cy - r);
    maxY = math.max(maxY, s.cy + r);
    minZ = math.min(minZ, s.cz - r);
    maxZ = math.max(maxZ, s.cz + r);
  }
  final extent = math.max(maxX - minX, math.max(maxY - minY, maxZ - minZ));
  if (!extent.isFinite || extent <= 0) return null;
  if (extent > 400) {
    problems.add('La piece "${part.name}" depasse 400 mm.');
    return null;
  }
  var h = res ?? math.max(0.5, extent / 160);
  const pad = 1.5;
  minX -= pad;
  minY -= pad;
  minZ -= pad;
  maxX += pad;
  maxY += pad;
  maxZ += pad;
  int cells(double a, double b) => math.max(2, ((b - a) / h).ceil());
  var nx = cells(minX, maxX), ny = cells(minY, maxY), nz = cells(minZ, maxZ);
  // keep the grid within what the phone can hold
  while ((nx + 1) * (ny + 1) * (nz + 1) > 9000000) {
    h *= 1.15;
    nx = cells(minX, maxX);
    ny = cells(minY, maxY);
    nz = cells(minZ, maxZ);
  }
  final sx = nx + 1, sy = ny + 1, sz = nz + 1;
  final val = Float32List(sx * sy * sz);
  final state = Uint8List(sx *
      sy *
      sz); // 0 not seen, 1 exact, 2 filled by a block that holds no surface
  int at(int i, int j, int k) => (k * sy + j) * sx + i;

  // the field is evaluated by blocks: a block far from any surface is filled at once
  const bs = 8;
  final diag = h * bs * math.sqrt(3);
  for (var bk = 0; bk < nz; bk += bs) {
    for (var bj = 0; bj < ny; bj += bs) {
      for (var bi = 0; bi < nx; bi += bs) {
        final ie = math.min(bi + bs, nx),
            je = math.min(bj + bs, ny),
            ke = math.min(bk + bs, nz);
        final cx = minX + (bi + ie) / 2 * h,
            cy = minY + (bj + je) / 2 * h,
            cz = minZ + (bk + ke) / 2 * h;
        final dc = _field(part.shapes, cx, cy, cz);
        final far = dc.abs() > diag * 0.5 * 1.6 + 0.01;
        for (var k = bk; k <= ke; k++) {
          for (var j = bj; j <= je; j++) {
            for (var i = bi; i <= ie; i++) {
              final id = at(i, j, k);
              if (far) {
                if (state[id] == 0) {
                  val[id] = dc > 0 ? 1e3 : -1e3;
                  state[id] = 2;
                }
              } else {
                val[id] = _field(
                    part.shapes, minX + i * h, minY + j * h, minZ + k * h);
                state[id] = 1;
              }
            }
          }
        }
      }
    }
  }

  final out = <double>[];
  final cv = List<double>.filled(8, 0);
  final cx = List<double>.filled(8, 0),
      cy = List<double>.filled(8, 0),
      cz = List<double>.filled(8, 0);
  for (var k = 0; k < nz; k++) {
    for (var j = 0; j < ny; j++) {
      for (var i = 0; i < nx; i++) {
        var neg = 0;
        for (var c = 0; c < 8; c++) {
          final ci = i + (c & 1),
              cj = j + ((c >> 1) & 1),
              ck = k + ((c >> 2) & 1);
          final v = val[at(ci, cj, ck)];
          cv[c] = v;
          if (v < 0) neg++;
          cx[c] = minX + ci * h;
          cy[c] = minY + cj * h;
          cz[c] = minZ + ck * h;
        }
        if (neg == 0 || neg == 8) continue;
        for (final t in _tets) {
          _tetra(t, cv, cx, cy, cz, out);
        }
        if (out.length ~/ 9 > maxTriangles * 1.2)
          return GearMesh(Float32List(maxTriangles * 9 + 9));
      }
    }
  }
  if (out.isEmpty) return GearMesh(Float32List(0));

  // centred on X/Y, resting on Z = 0
  var bx0 = 1e9, bx1 = -1e9, by0 = 1e9, by1 = -1e9, bz0 = 1e9;
  for (var i = 0; i < out.length; i += 3) {
    bx0 = math.min(bx0, out[i]);
    bx1 = math.max(bx1, out[i]);
    by0 = math.min(by0, out[i + 1]);
    by1 = math.max(by1, out[i + 1]);
    bz0 = math.min(bz0, out[i + 2]);
  }
  final ox = (bx0 + bx1) / 2, oy = (by0 + by1) / 2;
  setOffset([ox, oy, bz0]);
  final tris = Float32List(out.length);
  for (var i = 0; i < out.length; i += 3) {
    tris[i] = out[i] - ox;
    tris[i + 1] = out[i + 1] - oy;
    tris[i + 2] = out[i + 2] - bz0;
  }
  return GearMesh(tris);
}

void _tetra(List<int> t, List<double> v, List<double> x, List<double> y,
    List<double> z, List<double> out) {
  final inside = <int>[], outside = <int>[];
  for (final c in t) {
    (v[c] < 0 ? inside : outside).add(c);
  }
  if (inside.isEmpty || outside.isEmpty) return;
  List<double> cut(int a, int b) {
    final da = v[a], db = v[b];
    final f = da / (da - db);
    return [
      x[a] + (x[b] - x[a]) * f,
      y[a] + (y[b] - y[a]) * f,
      z[a] + (z[b] - z[a]) * f
    ];
  }

  // triangles face the outside (where the field is positive)
  void tri(List<double> a, List<double> b, List<double> c) {
    var ci = [0.0, 0.0, 0.0], co = [0.0, 0.0, 0.0];
    for (final i in inside) {
      ci = [
        ci[0] + x[i] / inside.length,
        ci[1] + y[i] / inside.length,
        ci[2] + z[i] / inside.length
      ];
    }
    for (final o in outside) {
      co = [
        co[0] + x[o] / outside.length,
        co[1] + y[o] / outside.length,
        co[2] + z[o] / outside.length
      ];
    }
    final ux = b[0] - a[0], uy = b[1] - a[1], uz = b[2] - a[2];
    final wx = c[0] - a[0], wy = c[1] - a[1], wz = c[2] - a[2];
    final nx = uy * wz - uz * wy,
        ny = uz * wx - ux * wz,
        nz = ux * wy - uy * wx;
    final dir =
        nx * (co[0] - ci[0]) + ny * (co[1] - ci[1]) + nz * (co[2] - ci[2]);
    if (dir >= 0) {
      out.addAll([...a, ...b, ...c]);
    } else {
      out.addAll([...a, ...c, ...b]);
    }
  }

  if (inside.length == 1) {
    final a = inside.first;
    tri(cut(a, outside[0]), cut(a, outside[1]), cut(a, outside[2]));
  } else if (outside.length == 1) {
    final a = outside.first;
    tri(cut(a, inside[0]), cut(a, inside[1]), cut(a, inside[2]));
  } else {
    final p0 = cut(inside[0], outside[0]), p1 = cut(inside[0], outside[1]);
    final p2 = cut(inside[1], outside[1]), p3 = cut(inside[1], outside[0]);
    tri(p0, p1, p2);
    tri(p0, p2, p3);
  }
}

/// The volume of a triangle soup (mm3), for checks.
double meshVolume(GearMesh m) {
  var v = 0.0;
  final t = m.tris;
  for (var i = 0; i < t.length; i += 9) {
    v += (t[i] * (t[i + 4] * t[i + 8] - t[i + 5] * t[i + 7]) -
            t[i + 1] * (t[i + 3] * t[i + 8] - t[i + 5] * t[i + 6]) +
            t[i + 2] * (t[i + 3] * t[i + 7] - t[i + 4] * t[i + 6])) /
        6;
  }
  return v;
}

/// How far each piece is moved along X in the preview, where the pieces stand side by side with 8 mm between them.
List<double> previewShifts(List<GearMesh> parts) {
  final out = <double>[];
  var x = 0.0;
  for (final p in parts) {
    var lo = 1e9, hi = -1e9;
    for (var i = 0; i < p.tris.length; i += 3) {
      lo = math.min(lo, p.tris[i]);
      hi = math.max(hi, p.tris[i]);
    }
    out.add(x - lo);
    x += hi - lo + 8;
  }
  return out;
}

/// Several pieces side by side for the preview.
GearMesh previewOfSolids(List<GearMesh> parts) {
  if (parts.length == 1) return parts.first;
  final all = <double>[];
  final shifts = previewShifts(parts);
  for (var n = 0; n < parts.length; n++) {
    final p = parts[n];
    final shift = shifts[n];
    for (var i = 0; i < p.tris.length; i += 3) {
      all
        ..add(p.tris[i] + shift)
        ..add(p.tris[i + 1])
        ..add(p.tris[i + 2]);
    }
  }
  return GearMesh(Float32List.fromList(all));
}
