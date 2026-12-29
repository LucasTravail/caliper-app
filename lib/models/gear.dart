import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset;

import '../dxf/dxf.dart';
import 'plate_mesh.dart' show triangulate;

/// Cylindrical gears: spur (straight teeth) and helical. Standard tooth proportions (ISO 53): addendum = 1 module,
/// dedendum = 1.25 module, pressure angle 20 degrees in the normal plane.

/// Standard modules (ISO 54), mm.
const List<double> standardModules = [
  0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9, 1.0, 1.25, 1.5, 1.75, 2.0, 2.25, 2.5, 2.75,
  3.0, //
  3.5, 4.0, 4.5, 5.0, 5.5, 6.0, 7.0, 8.0, 9.0, 10.0, 12.0, 14.0, 16.0, 20.0,
];

/// Helix angles that are common on catalogue helical gears, degrees.
const List<double> typicalHelixAngles = [
  8,
  10,
  12,
  15,
  16,
  20,
  25,
  30,
  35,
  40,
  45
];

double _rad(double deg) => deg * math.pi / 180;
double _deg(double rad) => rad * 180 / math.pi;
double _inv(double a) => math.tan(a) - a;

/// The geometry of a cylindrical gear. All lengths in mm, angles in degrees.
class GearSpec {
  const GearSpec({
    required this.z,
    required this.mn,
    this.beta = 0,
    this.alpha = 20,
    required this.faceWidth,
    required this.bore,
    this.hubDia,
    this.hubLen,
    this.keyWidth,
    this.keyTotal,
    this.screwCount,
    this.screwDia,
    this.leftHand = false,
  });

  final int z;

  /// Normal module (the one printed on the catalogues).
  final double mn;

  /// Helix angle, 0 for a spur gear.
  final double beta;
  final double alpha;
  final double faceWidth;
  final double bore;
  final double? hubDia, hubLen;

  /// Keyway in the bore: its width, and the usual shop measure "d + t2": from the bore wall opposite the keyway to the
  /// bottom of the keyway.
  final double? keyWidth, keyTotal;

  /// Set screws locking the gear on its shaft: radial holes through the hub, how many, and the drill diameter.
  final int? screwCount;
  final double? screwDia;

  /// Hand of the helix: false = right hand, true = left hand (a meshing pair has opposite hands).
  final bool leftHand;

  Map<String, dynamic> toJson() => {
        'z': z,
        'mn': mn,
        'beta': beta,
        'alpha': alpha,
        'face': faceWidth,
        'bore': bore,
        if (hubDia != null) 'hubDia': hubDia,
        if (hubLen != null) 'hubLen': hubLen,
        if (keyWidth != null) 'keyWidth': keyWidth,
        if (keyTotal != null) 'keyTotal': keyTotal,
        if (screwCount != null) 'screwCount': screwCount,
        if (screwDia != null) 'screwDia': screwDia,
        if (leftHand) 'left': true,
      };

  factory GearSpec.fromJson(Map<String, dynamic> j) {
    double? opt(String k) => (j[k] as num?)?.toDouble();
    return GearSpec(
      z: (j['z'] as num).toInt(),
      mn: (j['mn'] as num).toDouble(),
      beta: opt('beta') ?? 0,
      alpha: opt('alpha') ?? 20,
      faceWidth: (j['face'] as num).toDouble(),
      bore: (j['bore'] as num).toDouble(),
      hubDia: opt('hubDia'),
      hubLen: opt('hubLen'),
      keyWidth: opt('keyWidth'),
      keyTotal: opt('keyTotal'),
      screwCount: (j['screwCount'] as num?)?.toInt(),
      screwDia: opt('screwDia'),
      leftHand: j['left'] == true,
    );
  }

  double get _b => _rad(beta);

  /// Transverse (apparent) module: mn / cos(beta).
  double get mt => mn / math.cos(_b);
  double get alphaT => math.atan(math.tan(_rad(alpha)) / math.cos(_b));
  double get pitchDia => mt * z;
  double get tipDia => pitchDia + 2 * mn;
  double get rootDia => pitchDia - 2.5 * mn;
  double get baseDia => pitchDia * math.cos(alphaT);

  /// How much the profile turns over the face width, radians (right hand), 0 for a spur gear.
  double get twist => beta == 0
      ? 0
      : (leftHand ? -1 : 1) * faceWidth * math.tan(_b) / (pitchDia / 2);

  bool get hasHub =>
      (hubDia ?? 0) > bore + 1 &&
      (hubLen ?? 0) > 0 &&
      (hubDia ?? 0) < rootDia - 0.5;
  double get height => faceWidth + (hasHub ? hubLen! : 0);

  /// True if the keyway measures make a possible keyway (narrower than the bore, deeper than the bore wall, not through the teeth).
  bool get hasKey {
    final w = keyWidth, t = keyTotal;
    if (w == null || t == null || w <= 0 || bore < 1 || w >= bore * 0.95) {
      return false;
    }
    final r = bore / 2,
        xk = t -
            r; // x of the bottom of the keyway, the bore centred on the origin
    // a keyway at least 0.3 mm deep (d + t2 > d), deeper than the chord it cuts, and not reaching the teeth
    return t - bore >= 0.3 &&
        xk > math.sqrt(r * r - w * w / 4) + 0.05 &&
        xk < rootDia / 2 - 1;
  }

  /// Screws were asked for (with or without a hub; the 3D drawing needs the hub).
  bool get wantsScrews => (screwCount ?? 0) > 0 && (screwDia ?? 0) > 0;

  /// Angles of the set-screw holes around the axis: evenly spread, none on the keyway side (angle 0).
  List<double> get screwAngles {
    final n = screwCount ?? 0;
    // two screws are 90 degrees apart (never face to face): 45 degrees either side of the side opposite the keyway
    if (n == 2) return [3 * math.pi / 4, 5 * math.pi / 4];
    return [for (var i = 0; i < n; i++) math.pi / n + 2 * math.pi * i / n];
  }

  /// True if the set-screw holes (radial, through the hub wall, half way along the hub) can be drawn: the gear has a hub
  /// long enough, the holes do not touch each other nor the keyway.
  bool get hasScrews {
    if (!wantsScrews || !hasHub) return false;
    final n = screwCount!, rs = screwDia! / 2;
    final rIn = bore / 2, rOut = hubDia! / 2;
    if (n > 8 || rs * 2 + 1 > hubLen! || rs >= rIn * 0.9) return false;
    final half =
        math.asin(rs / rIn); // angular half width of the hole on the bore wall
    final keyHalf = hasKey ? math.asin(keyWidth! / 2 / rIn) : 0.0;
    final room = n == 2
        ? math.pi / 4
        : math.pi / n - keyHalf; // to the next hole, or to the keyway
    return rOut - rIn >= 1 && half * 1.15 < room && half < 1.2;
  }

  /// Problems that make the part impossible to draw, empty if fine.
  List<String> problems() {
    final out = <String>[];
    if (z < 6) out.add('Au moins 6 dents.');
    if (mn <= 0 || faceWidth <= 0)
      out.add('Module et largeur doivent etre positifs.');
    if (bore < 0 || bore >= rootDia - 1)
      out.add('L\'alesage est trop grand pour ce pignon.');
    if (keyWidth != null && keyTotal != null && !hasKey) {
      out.add(
          'La rainure ne correspond pas : verifiez sa largeur et la cote sous clavette.');
    }
    if (wantsScrews && hasHub && !hasScrews) {
      out.add(
          'Les trous de vis ne rentrent pas : il faut un moyeu assez long, moins de trous ou un trou plus petit.');
    }
    return out;
  }
}

/// Outline of the toothed disc seen from the front: the closed polyline (counter-clockwise), centre at the origin.
List<Offset> gearOutline(GearSpec g, {int steps = 8}) {
  final rb = g.baseDia / 2, ra = g.tipDia / 2, rf = g.rootDia / 2;
  final aT = g.alphaT;
  // half of the angle taken by a tooth at radius rho (the involute flank)
  double half(double rho) {
    final r = math.max(rho, rb);
    final ar = math.acos(rb / r);
    return math.max(0.02, math.pi / (2 * g.z) + _inv(aT) - _inv(ar));
  }

  final radii = <double>[];
  if (rf < rb) {
    radii.add(rf); // below the base circle the flank is a radial line
    for (var i = 0; i <= steps; i++) {
      radii.add(rb + (ra - rb) * i / steps);
    }
  } else {
    for (var i = 0; i <= steps; i++) {
      radii.add(rf + (ra - rf) * i / steps);
    }
  }
  final pitch = 2 * math.pi / g.z;
  final pts = <Offset>[];
  Offset at(double r, double a) => Offset(r * math.cos(a), r * math.sin(a));
  for (var t = 0; t < g.z; t++) {
    final c = t * pitch;
    for (final r in radii) {
      pts.add(at(r, c - half(r))); // left flank, going up
    }
    final hA = half(ra);
    for (var k = 1; k <= 2; k++) {
      pts.add(at(ra, c - hA + 2 * hA * k / 3)); // tip
    }
    for (final r in radii.reversed) {
      pts.add(at(r, c + half(r))); // right flank, going down
    }
    final gap = pitch - 2 * half(rf);
    if (gap > 0.05) {
      for (var k = 1; k <= 2; k++) {
        pts.add(at(rf, c + half(rf) + gap * k / 3)); // root
      }
    }
  }
  return pts;
}

// ---------------------------------------------------------------------------------------------------------------
// 3D mesh

/// Triangles of a closed solid: 9 floats (3 vertices x, y, z) per triangle, counter-clockwise seen from outside.
class GearMesh {
  GearMesh(this.tris);

  final Float32List tris;
  int get count => tris.length ~/ 9;
}

class _Tris {
  final List<double> d = [];

  void add(List<double> a, List<double> b, List<double> c) => d
    ..addAll(a)
    ..addAll(b)
    ..addAll(c);
}

List<double> _p(Offset o, double z) => [o.dx, o.dy, z];

/// Rotates a ring of points about the Z axis.
List<Offset> _rot(List<Offset> ring, double a) {
  if (a == 0) return ring;
  final c = math.cos(a), s = math.sin(a);
  return [
    for (final p in ring) Offset(p.dx * c - p.dy * s, p.dx * s + p.dy * c)
  ];
}

List<Offset> _circle(double r, int n) => [
      for (var i = 0; i < n; i++)
        Offset(r * math.cos(2 * math.pi * i / n),
            r * math.sin(2 * math.pi * i / n))
    ];

/// The bore as a closed polyline (counter-clockwise): a circle, with the keyway notch on the +X side if the gear has one.
List<Offset> gearBoreRing(GearSpec g, [int m = 64]) {
  final r = g.bore / 2;
  if (!g.hasKey) return _circle(r, m);
  final b2 = g.keyWidth! / 2, xk = g.keyTotal! - r;
  final a0 = math.asin(b2 / r); // the circle is open between -a0 and +a0
  final ring = <Offset>[
    for (var i = 0; i <= m; i++)
      Offset(r * math.cos(a0 + (2 * math.pi - 2 * a0) * i / m),
          r * math.sin(a0 + (2 * math.pi - 2 * a0) * i / m)),
    Offset(xk,
        -b2), // out along the lower side of the keyway, across its bottom, back along the upper side
    Offset(xk, b2),
  ];
  return ring;
}

/// Side wall between two stacked rings (outward normal when [outward], else towards the axis).
void _wall(_Tris t, List<Offset> r0, double z0, List<Offset> r1, double z1,
    bool outward) {
  final n = r0.length;
  for (var i = 0; i < n; i++) {
    final j = (i + 1) % n;
    final a = _p(r0[i], z0),
        b = _p(r0[j], z0),
        c = _p(r1[i], z1),
        d = _p(r1[j], z1);
    if (outward) {
      t.add(a, b, c);
      t.add(b, d, c);
    } else {
      t.add(a, c, b);
      t.add(b, c, d);
    }
  }
}

/// Flat annulus between an outer and an inner ring (both counter-clockwise, star-shaped about the origin), at height [z],
/// facing up (+Z) or down.
void _cap(_Tris t, List<Offset> outer, List<Offset> inner, double z, bool up) {
  void tri(Offset a, Offset b, Offset c) {
    if (up) {
      t.add(_p(a, z), _p(b, z), _p(c, z));
    } else {
      t.add(_p(a, z), _p(c, z), _p(b, z));
    }
  }

  if (inner.isEmpty) {
    for (var i = 0; i < outer.length; i++) {
      tri(outer[i], outer[(i + 1) % outer.length], Offset.zero);
    }
    return;
  }
  // walk both rings by increasing angle, starting from the first point of the outer ring
  final a0 = math.atan2(outer[0].dy, outer[0].dx);
  double rel(Offset p) {
    var a = (math.atan2(p.dy, p.dx) - a0) % (2 * math.pi);
    if (a < 0) a += 2 * math.pi;
    return a;
  }

  List<Offset> start(List<Offset> ring) {
    var k = 0;
    var best = double.infinity;
    for (var i = 0; i < ring.length; i++) {
      final a = rel(ring[i]);
      if (a < best) {
        best = a;
        k = i;
      }
    }
    return [...ring.sublist(k), ...ring.sublist(0, k)];
  }

  final o = start(outer), n = start(inner);
  final ao = [for (final p in o) rel(p)], an = [for (final p in n) rel(p)];
  var i = 0, j = 0;
  while (i < o.length || j < n.length) {
    final nextO = i < o.length
        ? (i + 1 < o.length ? ao[i + 1] : 2 * math.pi)
        : double.infinity;
    final nextN = j < n.length
        ? (j + 1 < n.length ? an[j + 1] : 2 * math.pi)
        : double.infinity;
    final oi = o[i % o.length], oj = o[(i + 1) % o.length];
    final ni = n[j % n.length], nj = n[(j + 1) % n.length];
    if (i < o.length && (nextO <= nextN || j >= n.length)) {
      tri(oi, oj, ni);
      i++;
    } else {
      tri(oi, nj, ni);
      j++;
    }
  }
}

/// The solid gear (with its bore and, if any, its hub on the +Z side). [steps] = points per flank.
GearMesh buildGearMesh(GearSpec g, {int steps = 8}) {
  final t = _Tris();
  final outline = gearOutline(g, steps: steps);
  final layers =
      g.twist == 0 ? 1 : (_deg(g.twist.abs()) / 2.5).ceil().clamp(6, 40);
  const m = 64;
  final bore = g.bore >= 0.5 ? gearBoreRing(g, m) : <Offset>[];
  final hub = g.hasHub ? _circle(g.hubDia! / 2, m) : null;
  final b = g.faceWidth, h = g.height;

  final rings = [
    for (var k = 0; k <= layers; k++) _rot(outline, g.twist * k / layers)
  ];
  for (var k = 0; k < layers; k++) {
    _wall(
        t, rings[k], b * k / layers, rings[k + 1], b * (k + 1) / layers, true);
  }
  _cap(t, outline, bore, 0, false);
  _cap(t, rings[layers], hub ?? bore, b, true);
  if (hub != null) {
    _cap(t, hub, bore, h, true);
  }
  final radial = g.hasScrews && bore.isNotEmpty && hub != null;
  if (radial) {
    _screwWalls(t, g, bore, hub, b, h);
  } else {
    if (hub != null) _wall(t, hub, b, hub, h, true);
    if (bore.isNotEmpty) _wall(t, bore, 0, bore, h, false);
  }
  return GearMesh(Float32List.fromList(t.d));
}

/// The bore wall and the hub wall when set-screw holes go through the hub: each wall is unrolled into a strip (angle along,
/// height up), triangulated with the hole outlines cut out, and the holes are joined by a straight tunnel.
void _screwWalls(_Tris t, GearSpec g, List<Offset> bore, List<Offset> hub,
    double b, double h) {
  final rs = g.screwDia! / 2, zc = b + g.hubLen! / 2;
  final rIn = g.bore / 2, rOut = g.hubDia! / 2;
  const k = 24;
  final a0b = math.atan2(bore[0].dy, bore[0].dx);
  final a0h = math.atan2(hub[0].dy, hub[0].dx);
  double un(double a, double a0) {
    var d = (a - a0) % (2 * math.pi);
    if (d < 0) d += 2 * math.pi;
    return d;
  }

  // the corner of a hole outline, in (u, z) and in 3D, on a wall of radius r
  (Offset, List<double>) corner(int i, double theta, double r, double a0) {
    final tt = 2 * math.pi * i / k;
    final s = rs * math.cos(tt), dz = rs * math.sin(tt);
    final ang = theta + math.asin(s / r);
    return (
      Offset(un(ang, a0), zc + dz),
      [r * math.cos(ang), r * math.sin(ang), zc + dz]
    );
  }

  void strip(List<Offset> ring, double z0, double z1, double a0, double r,
      bool outward) {
    final n = ring.length;
    final us = [for (final p in ring) un(math.atan2(p.dy, p.dx), a0)];
    double uAt(int i) => i >= n ? 2 * math.pi : us[i];
    // the quads that a hole touches (its angular width, with a margin) are triangulated; the others stay plain quads
    final half = math.asin(rs / r) + 0.05;
    final needs = List<bool>.filled(n, false);
    final centres = [for (final th in g.screwAngles) un(th, a0)];
    for (final u0 in centres) {
      for (var i = 0; i < n; i++) {
        if (uAt(i + 1) >= u0 - half && uAt(i) <= u0 + half) needs[i] = true;
      }
    }
    var i = 0;
    while (i < n) {
      if (!needs[i]) {
        final j = (i + 1) % n;
        final p = _p(ring[i], z0), q = _p(ring[j], z0);
        final c = _p(ring[i], z1), d = _p(ring[j], z1);
        if (outward) {
          t.add(p, q, c);
          t.add(q, d, c);
        } else {
          t.add(p, c, q);
          t.add(q, c, d);
        }
        i++;
        continue;
      }
      var e = i;
      while (e + 1 < n && needs[e + 1]) {
        e++;
      }
      // the run of quads i..e as one rectangle with the holes cut out
      final pos = <Offset, List<double>>{};
      Offset v(Offset u, List<double> p) {
        pos[u] = p;
        return u;
      }

      final outer = <Offset>[
        for (var m = i; m <= e + 1; m++)
          v(Offset(uAt(m), z0), _p(ring[m % n], z0)),
        for (var m = e + 1; m >= i; m--)
          v(Offset(uAt(m), z1), _p(ring[m % n], z1)),
      ];
      final holes = <List<Offset>>[];
      for (var h2 = 0; h2 < g.screwAngles.length; h2++) {
        if (centres[h2] < uAt(i) || centres[h2] > uAt(e + 1)) continue;
        holes.add([
          for (var m = 0; m < k; m++)
            () {
              final c = corner(m, g.screwAngles[h2], r, a0);
              return v(c.$1, c.$2);
            }()
        ]);
      }
      for (final tr in triangulate(outer, holes)) {
        final p = [for (final q in tr) pos[q]!];
        outward ? t.add(p[0], p[1], p[2]) : t.add(p[0], p[2], p[1]);
      }
      i = e + 1;
    }
  }

  strip(bore, 0, h, a0b, rIn, false);
  strip(hub, b, h, a0h, rOut, true);
  // the tunnels: from the outline on the bore to the outline on the hub, facing the axis of the hole
  for (final theta in g.screwAngles) {
    for (var i = 0; i < k; i++) {
      final j = (i + 1) % k;
      final p0 = corner(i, theta, rIn, a0b).$2,
          p1 = corner(j, theta, rIn, a0b).$2;
      final q0 = corner(i, theta, rOut, a0h).$2,
          q1 = corner(j, theta, rOut, a0h).$2;
      t.add(p0, q0, p1);
      t.add(p1, q0, q1);
    }
  }
}

/// Binary STL (units are whatever the receiving software assumes: say millimetres when importing).
Uint8List writeBinaryStl(GearMesh mesh, {String header = 'Caliper gear'}) {
  final n = mesh.count;
  final data = ByteData(84 + 50 * n);
  for (var i = 0; i < header.length && i < 79; i++) {
    data.setUint8(i, header.codeUnitAt(i) & 0x7F);
  }
  data.setUint32(80, n, Endian.little);
  var o = 84;
  final v = mesh.tris;
  for (var i = 0; i < n; i++) {
    final k = i * 9;
    final ux = v[k + 3] - v[k],
        uy = v[k + 4] - v[k + 1],
        uz = v[k + 5] - v[k + 2];
    final wx = v[k + 6] - v[k],
        wy = v[k + 7] - v[k + 1],
        wz = v[k + 8] - v[k + 2];
    var nx = uy * wz - uz * wy, ny = uz * wx - ux * wz, nz = ux * wy - uy * wx;
    final len = math.sqrt(nx * nx + ny * ny + nz * nz);
    if (len > 0) {
      nx /= len;
      ny /= len;
      nz /= len;
    }
    data.setFloat32(o, nx, Endian.little);
    data.setFloat32(o + 4, ny, Endian.little);
    data.setFloat32(o + 8, nz, Endian.little);
    for (var q = 0; q < 9; q++) {
      data.setFloat32(o + 12 + 4 * q, v[k + q], Endian.little);
    }
    data.setUint16(o + 48, 0, Endian.little);
    o += 50;
  }
  return data.buffer.asUint8List();
}

/// The flat profile (front view) as DXF entities, positive coordinates: outline, bore and, if any, hub circle.
List<DxfEntity> gearProfileDxf(GearSpec g) {
  final pts = gearOutline(g, steps: 10);
  final c = g.tipDia / 2;
  final out = <DxfEntity>[
    for (var i = 0; i < pts.length; i++)
      DxfLine(pts[i].dx + c, pts[i].dy + c, pts[(i + 1) % pts.length].dx + c,
          pts[(i + 1) % pts.length].dy + c),
  ];
  if (g.bore >= 0.5) {
    if (g.hasKey) {
      final ring = gearBoreRing(g, 72); // the bore with its keyway, as lines
      for (var i = 0; i < ring.length; i++) {
        final a = ring[i], b = ring[(i + 1) % ring.length];
        out.add(DxfLine(a.dx + c, a.dy + c, b.dx + c, b.dy + c));
      }
    } else {
      out.add(DxfCircle(c, c, g.bore / 2));
    }
  }
  if (g.hasHub) out.add(DxfCircle(c, c, g.hubDia! / 2));
  return out;
}

// ---------------------------------------------------------------------------------------------------------------
// Finding the module from the measures

/// With an odd number of teeth there is no tooth exactly opposite a tooth: across a tip and the opposite gap the caliper
/// reads a little less than the true tip diameter. Multiply the reading by this to get the true value.
double oddToothCorrection(int z) =>
    z.isOdd ? 1 / math.cos(math.pi / (2 * z)) : 1;

/// A module (and helix angle) that explains the measures.
class GearCandidate {
  const GearCandidate(
      {required this.mn,
      required this.beta,
      required this.tipError,
      this.rootError,
      required this.typicalBeta});

  final double mn;

  /// Helix angle in degrees (0 = spur gear).
  final double beta;

  /// Difference between the measured tip diameter and the one this module gives, mm.
  final double tipError;
  final double? rootError;

  /// The standard helix angle (15, 20...) this one is within 0.6 degrees of, or null.
  final double? typicalBeta;

  /// The helix angle to draw: the standard one when the measure is that close to it.
  double get betaUsed => typicalBeta ?? beta;
}

double? _nearestTypical(double beta) {
  for (final t in typicalHelixAngles) {
    if ((beta - t).abs() <= 0.6) return t;
  }
  return null;
}

/// Candidate (module, helix angle) pairs, best first.
///
/// * With the root diameter [rootDia] the module comes straight out of the tooth height: da - df = 4.5 mn (standard teeth),
///   whatever the helix angle; the helix angle then follows from the tip diameter.
/// * Without it, every standard module is tried, and for a helical gear the helix angle each one would need is computed:
///   the user recognises the standard one (15, 20...).
/// * With a known helix angle [betaKnown] only the module is searched.
List<GearCandidate> gearCandidates({
  required int z,
  required double tipDia,
  double? rootDia,
  required bool helical,
  double? betaKnown,
}) {
  final out = <GearCandidate>[];
  GearCandidate? make(double m, double beta) {
    final b = _rad(beta);
    final predTip = m * (z / math.cos(b) + 2);
    final predRoot = m * (z / math.cos(b) - 2.5);
    final tipErr = tipDia - predTip;
    if (tipErr.abs() > math.max(0.35, 0.012 * tipDia)) return null;
    return GearCandidate(
      mn: m,
      beta: beta,
      tipError: tipErr,
      rootError: rootDia == null ? null : rootDia - predRoot,
      typicalBeta: helical ? _nearestTypical(beta) : null,
    );
  }

  for (final m in standardModules) {
    if (rootDia != null && ((tipDia - rootDia) / 4.5 - m).abs() / m > 0.12)
      continue;
    if (!helical) {
      final c = make(m, 0);
      if (c != null) out.add(c);
    } else if (betaKnown != null) {
      final c = make(m, betaKnown);
      if (c != null) out.add(c);
    } else {
      // helix angle this module would need to give the measured tip diameter
      final cosB = z * m / (tipDia - 2 * m);
      if (cosB <= 1 && cosB > 0) {
        final beta = _deg(math.acos(cosB));
        if (beta >= 5 && beta <= 46) {
          final c = make(m, beta);
          if (c != null) out.add(c);
        }
      }
    }
  }
  int score(GearCandidate c) {
    // typical helix angles first, then the smallest error
    final e = c.tipError.abs() + (c.rootError?.abs() ?? 0) * 0.3;
    return ((c.typicalBeta == null && c.beta != 0 && betaKnown == null
                ? 1000
                : 0) +
            e * 100)
        .round();
  }

  out.sort((a, b) => score(a).compareTo(score(b)));
  return out.take(6).toList();
}

/// Helix angle (degrees) from the imprint of the teeth: [shift] is how far the trace of a tooth tip slides along the paper
/// between the two faces of the gear, [faceWidth] the width of the toothed part, [z] the number of teeth. The trace follows the
/// tip cylinder, so the shift is face x tan(beta) x tip radius / pitch radius.
double helixAngleFromShift(
    {required double shift, required double faceWidth, required int z}) {
  var beta = math.atan(shift.abs() / faceWidth);
  for (var i = 0; i < 4; i++) {
    // tip radius / pitch radius = (z / cos(beta) + 2) / (z / cos(beta)) with the module cancelled
    final k = (z / math.cos(beta)) / (z / math.cos(beta) + 2);
    beta = math.atan(shift.abs() / faceWidth * k);
  }
  return _deg(beta);
}

/// The standard helix angle this measured one is close to (within 2 degrees), else the measured angle itself.
double snapHelixAngle(double beta) {
  double best = beta, d = 2.0;
  for (final t in typicalHelixAngles) {
    if ((t - beta).abs() < d) {
      d = (t - beta).abs();
      best = t;
    }
  }
  return best;
}

// ---------------------------------------------------------------------------------------------------------------
// What to measure

enum GearDim {
  tip,
  root,
  bore,
  face,
  shift,
  hubDia,
  hubLen,
  keyWidth,
  keyTotal
}

class GearMeasure {
  const GearMeasure(this.letter, this.dim, this.title, this.how);

  final String letter;
  final GearDim dim;
  final String title;
  final String how;
}

/// The dimensions to measure with the Caliper, named A, B, C... The root diameter needs an even number of teeth (two gaps
/// face to face); the hub only if the gear has one.
List<GearMeasure> gearMeasures(
    {required int z, required bool hub, bool key = false, bool shift = false}) {
  final out = <GearMeasure>[];
  void add(GearDim d, String title, String how) =>
      out.add(GearMeasure(String.fromCharCode(65 + out.length), d, title, how));
  add(
    GearDim.tip,
    'Diametre exterieur (sommet des dents)',
    z.isOdd
        ? 'Grands becs : d\'un sommet de dent au creux en face (le nombre de dents est impair). Cherchez la valeur maximale. '
            'L\'application corrige l\'ecart.'
        : 'Grands becs : de un sommet de dent au sommet de la dent en face. Cherchez la valeur maximale.',
  );
  if (z.isEven) {
    add(
      GearDim.root,
      'Diametre de pied (fond des dents)',
      'Pointes des grands becs dans deux creux face a face, jusqu\'au fond. Cherchez la valeur minimale. '
          'Avec la hauteur de dent, l\'application en deduit le module (et l\'angle d\'helice).',
    );
  }
  add(GearDim.bore, 'Alesage',
      'Petits becs du haut dans le trou, ecartez-les jusqu\'a toucher les parois, sans forcer.');
  add(GearDim.face, 'Largeur de denture',
      'Grands becs sur les deux faces de la partie dentee (sans le moyeu).');
  if (shift) {
    add(
        GearDim.shift,
        'Decalage de la trace d\'une dent',
        'Roulez la denture sur une feuille (dents encrees) ou frottez-la au crayon : chaque dent laisse une trace oblique. '
            'Mesurez, le long de la feuille, le decalage entre le haut et le bas d\'une trace (parallelement au bord de la feuille).');
  }
  if (hub) {
    add(GearDim.hubDia, 'Diametre du moyeu',
        'Grands becs autour du moyeu (la partie ronde sans dents).');
    add(GearDim.hubLen, 'Longueur du moyeu',
        'Longueur du moyeu depuis la denture jusqu\'a son extremite.');
  }
  if (key) {
    add(GearDim.keyWidth, 'Largeur de la rainure de clavette',
        'Becs de mesure interieure, dans la rainure, d\'une paroi a l\'autre.');
    add(
        GearDim.keyTotal,
        'Cote sous clavette',
        'De la paroi de l\'alesage EN FACE de la rainure jusqu\'au fond de la rainure : '
            'un petit bec contre la paroi, l\'autre dans le fond de la rainure.');
  }
  return out;
}
