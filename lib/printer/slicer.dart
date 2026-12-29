import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset;

/// A filament: what it needs on the nozzle and the bed, and its weight.
class FilamentProfile {
  const FilamentProfile(this.id, this.label, this.nozzle, this.bed,
      this.density, this.fan, this.hint);

  final String id, label, hint;

  /// Nozzle and bed temperatures (°C), density (g/cm3) and part-cooling fan (%).
  final double nozzle, bed, density;
  final int fan;
}

extension FilamentProfileTweaks on FilamentProfile {
  /// The same filament with another nozzle temperature (the one a spool asks for, kept within the printer's limits).
  FilamentProfile withNozzle(double nozzleTemp) =>
      FilamentProfile(id, label, nozzleTemp, bed, density, fan, hint);
}

/// The profile that fits what an AMS slot says it holds ("PLA", "PETG-CF", "ASA"...), or null for a material not known here.
String? materialIdOf(String type) {
  final t = type.toUpperCase();
  if (t.contains('PETG')) return 'petg';
  if (t.contains('PLA')) return 'pla';
  if (t.contains('ABS')) return 'abs';
  if (t.contains('ASA')) return 'asa';
  if (t.contains('TPU')) return 'tpu';
  return null;
}

const List<FilamentProfile> filamentProfiles = [
  FilamentProfile('pla', 'PLA', 220, 55, 1.24, 100, 'le plus simple'),
  FilamentProfile('petg', 'PETG', 250, 70, 1.27, 50, 'solide, un peu souple'),
  FilamentProfile('abs', 'ABS', 270, 90, 1.04, 20, 'imprimante fermee'),
  FilamentProfile('asa', 'ASA', 265, 90, 1.07, 20, 'resiste au soleil'),
  FilamentProfile('tpu', 'TPU', 230, 35, 1.21, 60, 'flexible, lent'),
];

FilamentProfile filamentById(String? id) => filamentProfiles
    .firstWhere((f) => f.id == id, orElse: () => filamentProfiles.first);

/// What the user chooses, and the printer it is for.
class SliceSettings {
  const SliceSettings({
    this.layerHeight = 0.2,
    this.walls = 3,
    this.infill = 15,
    this.filament = const FilamentProfile('pla', 'PLA', 220, 55, 1.24, 100, ''),
    this.bedX = 256,
    this.bedY = 256,
    this.maxZ = 256,
    this.maxNozzle = 300,
    this.name = 'linea',
    this.nozzle = 0.4,
  });

  /// Layer height (mm), number of walls, infill (%).
  final double layerHeight;
  final int walls, infill;
  final FilamentProfile filament;
  final double bedX, bedY, maxZ, maxNozzle;
  final String name;

  /// The diameter of the nozzle on the printer (mm): it sets the width of the lines and the layer heights that make sense.
  final double nozzle;

  static const double filamentDia = 1.75;

  /// Width of a printed line: a little more than the nozzle.
  double get lineWidth => nozzle * 1.05;

  /// Height of the first layer: half the nozzle (0.2 mm for 0.4).
  double get firstLayerHeight => nozzle * 0.5;

  /// Thickness of the solid skin under the top and over the bottom: 0.8 mm for a 0.4 nozzle, thicker for a bigger one.
  double get skinThickness => 0.8 + (nozzle - 0.4).clamp(0.0, 0.6) * 1.0;

  /// Solid layers under the top and over the bottom.
  int get skinLayers => math.max(3, (skinThickness / layerHeight).ceil());
}

/// A part to print: its triangles (x, y, z for each of 3 vertices) in its own coordinates.
class SlicePart {
  const SlicePart(this.name, this.tris);
  final String name;
  final Float32List tris;
}

/// One layer as drawn on the preview: segments (x0, y0, x1, y1) of the walls and of the infill.
class LayerPreview {
  const LayerPreview(this.z, this.walls, this.fill);
  final double z;
  final Float32List walls, fill;
}

class SliceResult {
  const SliceResult({
    required this.gcode,
    required this.layers,
    required this.seconds,
    required this.filamentMm,
    required this.grams,
    required this.minX,
    required this.minY,
    required this.maxX,
    required this.maxY,
    required this.height,
    required this.preview,
  });

  final String gcode;
  final int layers;
  final double seconds, filamentMm, grams;
  final double minX, minY, maxX, maxY, height;
  final List<LayerPreview> preview;

  double get filamentMeters => filamentMm / 1000;
}

class SliceException implements Exception {
  SliceException(this.message);
  final String message;
  @override
  String toString() => message;
}

// ---------------------------------------------------------------------------------------------------------------

class _Ev {
  _Ev(this.x, this.d);
  final double x;
  final int d;
}

/// Lays the parts side by side on the plate, centred, resting on it. Returns the triangles ready to slice, and their box.
({
  Float32List tris,
  double minX,
  double minY,
  double maxX,
  double maxY,
  double height
}) arrangeParts(List<SlicePart> parts, double bedX, double bedY,
    {double gap = 12}) {
  final moved = <Float32List>[];
  var cursor = 0.0;
  var maxY = 0.0, height = 0.0;
  for (final p in parts) {
    var minX = double.infinity, minY = double.infinity, minZ = double.infinity;
    var mxX = -double.infinity, mxY = -double.infinity, mxZ = -double.infinity;
    final v = p.tris;
    for (var i = 0; i < v.length; i += 3) {
      minX = math.min(minX, v[i]);
      mxX = math.max(mxX, v[i]);
      minY = math.min(minY, v[i + 1]);
      mxY = math.max(mxY, v[i + 1]);
      minZ = math.min(minZ, v[i + 2]);
      mxZ = math.max(mxZ, v[i + 2]);
    }
    final dx = cursor - minX, dy = -minY, dz = -minZ;
    final out = Float32List(v.length);
    for (var i = 0; i < v.length; i += 3) {
      out[i] = v[i] + dx;
      out[i + 1] = v[i + 1] + dy;
      out[i + 2] = v[i + 2] + dz;
    }
    moved.add(out);
    cursor += (mxX - minX) + gap;
    maxY = math.max(maxY, mxY - minY);
    height = math.max(height, mxZ - minZ);
  }
  final width = cursor - gap;
  final ox = (bedX - width) / 2, oy = (bedY - maxY) / 2;
  var n = 0;
  for (final m in moved) {
    n += m.length;
  }
  final all = Float32List(n);
  var o = 0;
  for (final m in moved) {
    for (var i = 0; i < m.length; i += 3) {
      all[o + i] = m[i] + ox;
      all[o + i + 1] = m[i + 1] + oy;
      all[o + i + 2] = m[i + 2];
    }
    o += m.length;
  }
  return (
    tris: all,
    minX: ox,
    minY: oy,
    maxX: ox + width,
    maxY: oy + maxY,
    height: height
  );
}

/// Squared distance transform of one line (Felzenszwalb): [f] holds 0 or a big number, the result goes in [d].
void _edt1d(Float64List f, Float64List d, Int32List v, Float64List z, int n) {
  var k = 0;
  v[0] = 0;
  z[0] = -1e30;
  z[1] = 1e30;
  for (var q = 1; q < n; q++) {
    double s() =>
        ((f[q] + q * q) - (f[v[k]] + v[k] * v[k])) / (2 * q - 2 * v[k]);
    var x = s();
    while (x <= z[k]) {
      k--;
      x = s();
    }
    k++;
    v[k] = q;
    z[k] = x;
    z[k + 1] = 1e30;
  }
  k = 0;
  for (var q = 0; q < n; q++) {
    while (z[k + 1] < q) {
      k++;
    }
    final dq = (q - v[k]).toDouble();
    d[q] = dq * dq + f[v[k]];
  }
}

/// Distance (in cells) from every cell to the nearest cell where [mask] equals [target]... as a squared grid.
Float64List _edt2d(Uint8List mask, int nx, int ny, int zeroWhere) {
  const big = 1e12;
  final g = Float64List(nx * ny);
  for (var i = 0; i < g.length; i++) {
    g[i] = mask[i] == zeroWhere ? 0 : big;
  }
  final n = math.max(nx, ny);
  final f = Float64List(n), d = Float64List(n), z = Float64List(n + 1);
  final v = Int32List(n);
  // columns
  for (var x = 0; x < nx; x++) {
    for (var y = 0; y < ny; y++) {
      f[y] = g[y * nx + x];
    }
    _edt1d(f, d, v, z, ny);
    for (var y = 0; y < ny; y++) {
      g[y * nx + x] = d[y];
    }
  }
  // rows
  for (var y = 0; y < ny; y++) {
    for (var x = 0; x < nx; x++) {
      f[x] = g[y * nx + x];
    }
    _edt1d(f, d, v, z, nx);
    for (var x = 0; x < nx; x++) {
      g[y * nx + x] = d[x];
    }
  }
  return g;
}

/// Douglas-Peucker: drops the points that are within [tol] of the line between their neighbours.
List<Offset> _simplify(List<Offset> pts, double tol) {
  if (pts.length < 4) return pts;
  final keep = List<bool>.filled(pts.length, false);
  keep[0] = keep[pts.length - 1] = true;
  final stack = <(int, int)>[(0, pts.length - 1)];
  while (stack.isNotEmpty) {
    final (a, b) = stack.removeLast();
    var best = 0.0, at = -1;
    final pa = pts[a], pb = pts[b];
    final dx = pb.dx - pa.dx, dy = pb.dy - pa.dy;
    final len = math.sqrt(dx * dx + dy * dy);
    for (var i = a + 1; i < b; i++) {
      final p = pts[i];
      final d = len < 1e-9
          ? (p - pa).distance
          : ((p.dx - pa.dx) * dy - (p.dy - pa.dy) * dx).abs() / len;
      if (d > best) {
        best = d;
        at = i;
      }
    }
    if (best > tol && at >= 0) {
      keep[at] = true;
      stack.add((a, at));
      stack.add((at, b));
    }
  }
  return [
    for (var i = 0; i < pts.length; i++)
      if (keep[i]) pts[i]
  ];
}

/// The closed outlines of the region where [f] >= [level] (marching squares, with linear interpolation).
/// Cell (i, j) has its centre at (ox + (i + 0.5) res, oy + (j + 0.5) res).
List<List<Offset>> _contours(Float32List f, int nx, int ny, double level,
    double res, double ox, double oy) {
  // an edge between two cells: horizontal id 2*(j*nx+i) joins (i,j)-(i+1,j), vertical 2*(j*nx+i)+1 joins (i,j)-(i,j+1)
  final links = <int, List<int>>{};
  void link(int a, int b) {
    (links[a] ??= []).add(b);
    (links[b] ??= []).add(a);
  }

  for (var j = 0; j < ny - 1; j++) {
    for (var i = 0; i < nx - 1; i++) {
      final a = f[j * nx + i], b = f[j * nx + i + 1];
      final c = f[(j + 1) * nx + i + 1], d = f[(j + 1) * nx + i];
      final idx = (a >= level ? 1 : 0) |
          (b >= level ? 2 : 0) |
          (c >= level ? 4 : 0) |
          (d >= level ? 8 : 0);
      if (idx == 0 || idx == 15) continue;
      final bo = 2 * (j * nx + i); // bottom
      final le = 2 * (j * nx + i) + 1; // left
      final ri = 2 * (j * nx + i + 1) + 1; // right
      final to = 2 * ((j + 1) * nx + i); // top
      switch (idx) {
        case 1:
        case 14:
          link(le, bo);
        case 2:
        case 13:
          link(bo, ri);
        case 3:
        case 12:
          link(le, ri);
        case 4:
        case 11:
          link(ri, to);
        case 6:
        case 9:
          link(bo, to);
        case 7:
        case 8:
          link(le, to);
        case 5:
          if ((a + b + c + d) / 4 >= level) {
            link(bo, ri);
            link(le, to);
          } else {
            link(le, bo);
            link(ri, to);
          }
        case 10:
          if ((a + b + c + d) / 4 >= level) {
            link(le, bo);
            link(ri, to);
          } else {
            link(bo, ri);
            link(le, to);
          }
      }
    }
  }
  Offset point(int e) {
    final horizontal = e.isEven;
    final cell = e >> 1;
    final i = cell % nx, j = cell ~/ nx;
    final x0 = ox + (i + 0.5) * res, y0 = oy + (j + 0.5) * res;
    if (horizontal) {
      final va = f[cell], vb = f[cell + 1];
      final t = (level - va) / (vb - va);
      return Offset(x0 + t * res, y0);
    }
    final va = f[cell], vb = f[cell + nx];
    final t = (level - va) / (vb - va);
    return Offset(x0, y0 + t * res);
  }

  final loops = <List<Offset>>[];
  final seen = <int>{};
  for (final start in links.keys) {
    if (seen.contains(start)) continue;
    final loop = <Offset>[];
    int? prev;
    var cur = start;
    while (true) {
      seen.add(cur);
      loop.add(point(cur));
      final nb = links[cur]!;
      int? next;
      for (final n in nb) {
        if (n != prev && !(seen.contains(n) && n != start)) {
          next = n;
          break;
        }
      }
      if (next == null || next == start) break;
      prev = cur;
      cur = next;
    }
    if (loop.length >= 3) loops.add(loop);
  }
  return loops;
}

/// Turns the parts into G-code for a Bambu Lab printer, with a picture of each layer.
SliceResult slice(List<SlicePart> parts, SliceSettings s,
    {void Function(double)? onProgress}) {
  if (parts.isEmpty) throw SliceException('Rien a imprimer.');
  final arr = arrangeParts(parts, s.bedX, s.bedY);
  final width = arr.maxX - arr.minX, depth = arr.maxY - arr.minY;
  if (width > s.bedX - 10 || depth > s.bedY - 10) {
    throw SliceException(
        'Les pieces ne tiennent pas sur le plateau (${s.bedX.round()} x ${s.bedY.round()} mm) : imprimez-les une par une.');
  }
  if (arr.height > s.maxZ - 5) {
    throw SliceException(
        'La piece est trop haute pour l\'imprimante (${s.maxZ.round()} mm).');
  }
  if (s.filament.nozzle > s.maxNozzle) {
    throw SliceException(
        'Cette imprimante ne chauffe pas la buse a ${s.filament.nozzle.round()} °C.');
  }
  final tris = arr.tris;
  final nTri = tris.length ~/ 9;

  // ---- layers ----
  final lh = s.layerHeight;
  final h0 = math.max(s.firstLayerHeight, lh);
  final nLayers = arr.height <= h0 ? 1 : 1 + ((arr.height - h0) / lh).round();
  final real = nLayers == 1 ? arr.height : (arr.height - h0) / (nLayers - 1);
  final tops = <double>[
    for (var i = 0; i < nLayers; i++)
      i == 0 ? (nLayers == 1 ? arr.height : h0) : h0 + i * real
  ];
  final heights = <double>[
    for (var i = 0; i < nLayers; i++) i == 0 ? tops[0] : real
  ];
  // the cutting plane is nudged a hair so that it never falls exactly on a vertex of the model
  final mids = <double>[
    for (var i = 0; i < nLayers; i++) tops[i] - heights[i] / 2 + 0.000137
  ];

  // ---- the grid ----
  final area = width * depth;
  final res = area < 40000 ? 0.15 : 0.25;
  const margin = 6.0;
  final ox = arr.minX - margin, oy = arr.minY - margin;
  final nx = ((width + 2 * margin) / res).ceil() + 2,
      ny = ((depth + 2 * margin) / res).ceil() + 2;
  if (nx * ny * nLayers > 260e6) {
    throw SliceException(
        'Piece trop grande pour etre decoupee sur le telephone.');
  }

  // triangles by layer
  final byLayer = List<List<int>>.generate(nLayers, (_) => <int>[]);
  for (var t = 0; t < nTri; t++) {
    final k = t * 9;
    final z0 = math.min(tris[k + 2], math.min(tris[k + 5], tris[k + 8]));
    final z1 = math.max(tris[k + 2], math.max(tris[k + 5], tris[k + 8]));
    if (z1 - z0 < 1e-9) continue;
    // first layer whose middle plane is above z0
    var lo = 0, hi = nLayers;
    while (lo < hi) {
      final m = (lo + hi) >> 1;
      if (mids[m] >= z0) {
        hi = m;
      } else {
        lo = m + 1;
      }
    }
    for (var i = lo; i < nLayers && mids[i] < z1; i++) {
      byLayer[i].add(t);
    }
  }

  // ---- the shape of every layer: the union of the closed shells, by winding number ----
  final masks = <Uint8List>[];
  for (var li = 0; li < nLayers; li++) {
    final z = mids[li];
    final rows = <int, List<_Ev>>{};
    for (final t in byLayer[li]) {
      final k = t * 9;
      final pts = <List<double>>[];
      for (var e = 0; e < 3; e++) {
        final a = k + e * 3, b = k + ((e + 1) % 3) * 3;
        final za = tris[a + 2] - z, zb = tris[b + 2] - z;
        if ((za < 0) != (zb < 0)) {
          final u = za / (za - zb);
          pts.add([
            tris[a] + u * (tris[b] - tris[a]),
            tris[a + 1] + u * (tris[b + 1] - tris[a + 1]),
          ]);
        }
      }
      if (pts.length != 2) continue;
      // outward normal -> direction of the boundary with the inside on its left
      final ux = tris[k + 3] - tris[k],
          uy = tris[k + 4] - tris[k + 1],
          uz = tris[k + 5] - tris[k + 2];
      final vx = tris[k + 6] - tris[k],
          vy = tris[k + 7] - tris[k + 1],
          vz = tris[k + 8] - tris[k + 2];
      final nxn = uy * vz - uz * vy, nyn = uz * vx - ux * vz;
      var p = pts[0], q = pts[1];
      final dx = q[0] - p[0], dy = q[1] - p[1];
      if (dx * (-nyn) + dy * nxn < 0) {
        final tmp = p;
        p = q;
        q = tmp;
      }
      // every row (centre line of the cells) that this segment crosses
      final y0 = p[1], y1 = q[1];
      if ((y1 - y0).abs() < 1e-12) continue;
      final up = y1 > y0;
      final ylo = up ? y0 : y1, yhi = up ? y1 : y0;
      var j0 = ((ylo - oy) / res - 0.5).ceil(),
          j1 = ((yhi - oy) / res - 0.5).ceil() - 1;
      j0 = math.max(j0, 0);
      j1 = math.min(j1, ny - 1);
      for (var j = j0; j <= j1; j++) {
        final y = oy + (j + 0.5) * res;
        final u = (y - y0) / (y1 - y0);
        (rows[j] ??= []).add(_Ev(p[0] + u * (q[0] - p[0]), up ? 1 : -1));
      }
    }
    final mask = Uint8List(nx * ny);
    for (final e in rows.entries) {
      final ev = e.value..sort((a, b) => a.x.compareTo(b.x));
      var w = 0;
      for (var q = 0; q < ev.length - 1; q++) {
        w += ev[q].d;
        if (w != 0) {
          final i0 = math.max(((ev[q].x - ox) / res - 0.5).ceil(), 0);
          final i1 =
              math.min(((ev[q + 1].x - ox) / res - 0.5).ceil() - 1, nx - 1);
          for (var i = i0; i <= i1; i++) {
            mask[e.key * nx + i] = 1;
          }
        }
      }
    }
    masks.add(mask);
    onProgress?.call(0.25 * (li + 1) / nLayers);
  }

  // ---- toolpaths ----
  final fil = s.filament;
  final w = s.lineWidth;
  // what the hotend can melt: about 14 mm3 per second for PLA, so a thick line goes slower than a thin one
  const maxFlow = 14.0;
  double capped(double feed, double h) => math.min(feed, maxFlow / (w * h));
  final skin = s.skinLayers;
  final g = StringBuffer();
  final preview = <LayerPreview>[];
  var seconds = 0.0, extruded = 0.0;
  double curX = 0, curY = 0;
  var curZ = 0.0;
  var firstMove = true;

  const feedFirst = 30.0,
      feedOuter = 60.0,
      feedInner = 100.0,
      feedSparse = 120.0,
      feedSolid = 80.0,
      feedTravel = 250.0;
  final filArea = math.pi * math.pow(SliceSettings.filamentDia / 2, 2);

  String n3(double v) => v.toStringAsFixed(3);

  // a bead is a rounded strip, so neighbouring beads sit a little closer than the line width to touch: spacing = area / height
  double pitchFor(double h) => ((w - h) * h + math.pi * (h / 2) * (h / 2)) / h;

  double eFor(double len, double h) {
    final area = (w - h) * h + math.pi * (h / 2) * (h / 2);
    return len * area * 0.98 / filArea;
  }

  void travel(double x, double y, {bool retract = true}) {
    final d = math.sqrt((x - curX) * (x - curX) + (y - curY) * (y - curY));
    if (d < 1e-6) return;
    final doRetract = retract && d > 1.5 && !firstMove;
    if (doRetract) g.writeln('G1 E-0.8 F1800');
    g.writeln('G0 X${n3(x)} Y${n3(y)} F${(feedTravel * 60).round()}');
    if (doRetract) g.writeln('G1 E0.8 F1800');
    seconds += d / feedTravel;
    curX = x;
    curY = y;
    firstMove = false;
  }

  void line(double x, double y, double h, double feed, List<double>? rec) {
    final d = math.sqrt((x - curX) * (x - curX) + (y - curY) * (y - curY));
    if (d < 1e-6) return;
    final e = eFor(d, h);
    feed = capped(feed, h);
    g.writeln(
        'G1 X${n3(x)} Y${n3(y)} E${e.toStringAsFixed(4)} F${(feed * 60).round()}');
    seconds += d / feed;
    extruded += e;
    rec?.addAll([curX, curY, x, y]);
    curX = x;
    curY = y;
  }

  // a loop starting at its lower left point, so the seams of the layers line up
  List<Offset> seamFirst(List<Offset> l) {
    var best = 0;
    for (var i = 1; i < l.length; i++) {
      final a = l[i], b = l[best];
      if (a.dy + a.dx * 0.001 < b.dy + b.dx * 0.001) best = i;
    }
    return [...l.sublist(best), ...l.sublist(0, best)];
  }

  // header and start
  g.writeln('; Linea Measure - ${s.name}');
  g.writeln(
      '; layers ${nLayers}, layer height ${lh}, walls ${s.walls}, infill ${s.infill}%, ${fil.label}, nozzle ${s.nozzle}');
  g.writeln('M17');
  g.writeln('G90');
  g.writeln('M83');
  g.writeln('M140 S${fil.bed.round()}');
  g.writeln('M104 S150');
  g.writeln('G28');
  g.writeln('M190 S${fil.bed.round()}');
  g.writeln('M109 S${fil.nozzle.round()}');
  g.writeln('G92 E0');
  g.writeln('M106 S0');

  Uint8List? cachedMask;
  var cachedH = -1.0;
  List<({List<Offset> loop, bool outer})> cachedWalls = const [];
  List<List<Offset>> cachedSkirt = const [];
  Float32List? field;

  for (var li = 0; li < nLayers; li++) {
    final mask = masks[li];
    final h = heights[li];
    final z = tops[li];
    final first = li == 0;

    // outlines: only worked out again when the shape changed from the layer below
    var same = false;
    if (cachedMask != null) {
      same = true;
      for (var i = 0; i < mask.length; i++) {
        if (mask[i] != cachedMask[i]) {
          same = false;
          break;
        }
      }
    }
    if (!same || first || (h - cachedH).abs() > 1e-9) {
      final din = _edt2d(mask, nx, ny, 0);
      final dout = _edt2d(mask, nx, ny, 1);
      field = Float32List(nx * ny);
      for (var i = 0; i < field.length; i++) {
        field[i] = mask[i] == 1
            ? ((math.sqrt(din[i]) - 0.5) * res)
            : (-(math.sqrt(dout[i]) - 0.5) * res);
      }
      final walls = <({List<Offset> loop, bool outer})>[];
      final pitch = pitchFor(h);
      for (var k = s.walls - 1; k >= 0; k--) {
        // the outer bead has its edge on the surface; the next ones sit one pitch further in
        final level = 0.5 * w + k * pitch;
        for (final loop in _contours(field, nx, ny, level, res, ox, oy)) {
          final simple = _simplify([...loop, loop.first], 0.02);
          if (simple.length < 4) continue;
          simple.removeLast();
          walls.add((loop: seamFirst(simple), outer: k == 0));
        }
      }
      cachedWalls = walls;
      if (first) {
        final sk = <List<Offset>>[];
        for (final d in [4.0, 4.5]) {
          for (final loop in _contours(field, nx, ny, -d, res, ox, oy)) {
            final simple = _simplify([...loop, loop.first], 0.05);
            if (simple.length < 4) continue;
            simple.removeLast();
            sk.add(seamFirst(simple));
          }
        }
        cachedSkirt = sk;
      }
      cachedMask = mask;
      cachedH = h;
    }
    final fld = field!;
    final wallsHere = cachedWalls;

    g.writeln(';LAYER_CHANGE');
    g.writeln(';Z:${n3(z)}');
    g.writeln(';HEIGHT:${n3(h)}');
    // fans: off on the first layers, then the filament's setting
    final fan = li < 2 ? 0 : (li == 2 ? (fil.fan / 2).round() : fil.fan);
    g.writeln('M106 S${(fan * 255 / 100).round()}');
    if (first) {
      // up and over to the first point, then down: the nozzle never drops where it stands after homing
      g.writeln('G1 Z${n3(z + 3)} F1200');
      final start = cachedSkirt.isNotEmpty
          ? cachedSkirt.first.first
          : (cachedWalls.isNotEmpty
              ? cachedWalls.first.loop.first
              : Offset(curX, curY));
      travel(start.dx, start.dy, retract: false);
      g.writeln('G1 Z${n3(z)} F600');
    } else {
      g.writeln('G1 Z${n3(z)} F1200');
    }
    curZ = z;

    final wallRec = <double>[], fillRec = <double>[];
    final speedOuter = first ? feedFirst : feedOuter;
    final speedInner = first ? feedFirst : feedInner;

    // skirt on the first layer: it primes the nozzle
    if (first) {
      var primed = false;
      for (final loop in cachedSkirt) {
        travel(loop.first.dx, loop.first.dy);
        if (!primed) {
          g.writeln('G1 E3 F300');
          extruded += 3;
          primed = true;
        }
        for (var i = 1; i < loop.length; i++) {
          line(loop[i].dx, loop[i].dy, h, feedFirst, null);
        }
        line(loop.first.dx, loop.first.dy, h, feedFirst, null);
      }
    }

    // walls: the inner ones first, the outer one last
    for (final wl in wallsHere) {
      final loop = wl.loop;
      final outer = wl.outer;
      travel(loop.first.dx, loop.first.dy);
      for (var i = 1; i < loop.length; i++) {
        line(loop[i].dx, loop[i].dy, h, outer ? speedOuter : speedInner,
            wallRec);
      }
      line(loop.first.dx, loop.first.dy, h, outer ? speedOuter : speedInner,
          wallRec);
    }

    // infill: solid where there is air above or below within a few layers, sparse elsewhere
    final solid = Uint8List(nx * ny);
    for (var i = 0; i < solid.length; i++) {
      if (mask[i] == 0) continue;
      var s0 = false;
      for (var d = 1; d <= skin && !s0; d++) {
        if (li + d >= nLayers || masks[li + d][i] == 0) s0 = true;
        if (li - d < 0 || masks[li - d][i] == 0) s0 = true;
      }
      solid[i] = s0 ? 1 : 0;
    }
    final pitchNow = pitchFor(h);
    final threshold = w + (s.walls - 1) * pitchNow - 0.1 * w;
    void fillPass(bool wantSolid, double spacing, double feed, double angle) {
      final ca = math.cos(angle), sa = math.sin(angle);
      // the box of the part in the rotated frame (u along the line, v across)
      var uMin = double.infinity,
          uMax = -double.infinity,
          vMin = double.infinity,
          vMax = -double.infinity;
      for (final c in [
        Offset(arr.minX, arr.minY),
        Offset(arr.maxX, arr.minY),
        Offset(arr.maxX, arr.maxY),
        Offset(arr.minX, arr.maxY)
      ]) {
        final u = c.dx * ca + c.dy * sa, v = -c.dx * sa + c.dy * ca;
        uMin = math.min(uMin, u);
        uMax = math.max(uMax, u);
        vMin = math.min(vMin, v);
        vMax = math.max(vMax, v);
      }
      final step = res * 0.7;
      var parity = 0;
      for (var v = (vMin / spacing).floor() * spacing;
          v <= vMax;
          v += spacing) {
        final segs = <(double, double)>[];
        double? from;
        for (var u = uMin; u <= uMax; u += step) {
          final x = u * ca - v * sa, y = u * sa + v * ca;
          final ci = ((x - ox) / res - 0.5).round(),
              cj = ((y - oy) / res - 0.5).round();
          var inside = false;
          if (ci >= 0 && ci < nx && cj >= 0 && cj < ny) {
            final idx = cj * nx + ci;
            inside = mask[idx] == 1 &&
                fld[idx] >= threshold &&
                ((solid[idx] == 1) == wantSolid);
          }
          if (inside) {
            from ??= u;
          } else if (from != null) {
            if (u - step - from >= 1.0) segs.add((from, u - step));
            from = null;
          }
        }
        if (from != null && uMax - from >= 1.0) segs.add((from, uMax));
        if (segs.isEmpty) continue;
        final ordered = parity.isEven ? segs : segs.reversed.toList();
        for (final sg in ordered) {
          final a = parity.isEven ? sg.$1 : sg.$2,
              b = parity.isEven ? sg.$2 : sg.$1;
          travel(a * ca - v * sa, a * sa + v * ca);
          line(b * ca - v * sa, b * sa + v * ca, h, feed, fillRec);
        }
        parity++;
      }
    }

    final angle = (li.isEven ? 45 : 135) * math.pi / 180;
    if (solid.any((b) => b == 1)) {
      fillPass(true, pitchNow, first ? feedFirst : feedSolid, angle);
    }
    if (s.infill > 0) {
      final spacing = s.infill >= 100 ? pitchNow : w * 100 / s.infill;
      fillPass(false, spacing, first ? feedFirst : feedSparse, angle);
    }

    preview.add(LayerPreview(
        z, Float32List.fromList(wallRec), Float32List.fromList(fillRec)));
    onProgress?.call(0.25 + 0.75 * (li + 1) / nLayers);
  }
  cachedMask = null;

  // end
  g.writeln('G1 E-1 F1800');
  g.writeln('M104 S0');
  g.writeln('M140 S0');
  g.writeln('M106 S0');
  g.writeln('G1 Z${n3(math.min(s.maxZ - 2, curZ + 10))} F1200');
  g.writeln(
      'G1 X${n3(s.bedX / 2)} Y${n3(s.bedY - 10)} F${(feedTravel * 60).round()}');
  g.writeln('M84');

  final mm = extruded;
  final cm3 = mm * filArea / 1000;
  return SliceResult(
    gcode: g.toString(),
    layers: nLayers,
    seconds: seconds * 1.25 + 180, // acceleration, heating
    filamentMm: mm,
    grams: cm3 * fil.density,
    minX: arr.minX,
    minY: arr.minY,
    maxX: arr.maxX,
    maxY: arr.maxY,
    height: arr.height,
    preview: preview,
  );
}
