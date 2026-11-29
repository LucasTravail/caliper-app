import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset;

import 'gear.dart' show GearMesh;
import 'plate_mesh.dart';

/// Screw sizes: the hole to drill for a thread-forming screw, the clearance hole, the hole of a heat-set insert,
/// and the pocket of a nut (width across the flats, thickness).
class ScrewSize {
  const ScrewSize(this.name, this.tap, this.clearance, this.insert, this.nutFlats,
      this.nutThick, this.head);
  final String name;
  final double tap, clearance, insert, nutFlats, nutThick, head;

  static const m2 = ScrewSize('M2', 1.6, 2.4, 3.2, 4.0, 1.6, 3.8);
  static const m25 = ScrewSize('M2.5', 2.05, 2.9, 3.6, 5.0, 2.0, 4.7);
  static const m3 = ScrewSize('M3', 2.5, 3.4, 4.2, 5.5, 2.4, 5.6);
  static const m4 = ScrewSize('M4', 3.3, 4.5, 5.6, 7.0, 3.2, 7.5);
  static const all = [m2, m25, m3, m4];

  static ScrewSize byName(String? n) =>
      all.firstWhere((s) => s.name == n, orElse: () => m3);
}

/// How a screw is held in its post.
enum Fixing { selfTap, insert, nut }

Fixing fixingByName(String? n) => switch (n) {
      'insert' => Fixing.insert,
      'nut' => Fixing.nut,
      _ => Fixing.selfTap,
    };

String fixingName(Fixing f) => switch (f) {
      Fixing.insert => 'insert',
      Fixing.nut => 'nut',
      Fixing.selfTap => 'self_tap',
    };

/// An opening in one face of the box. [u] is measured along the face seen from outside, from its left edge; [v] is the height
/// of the centre above the inside of the floor (for the top and bottom faces: the distance from the front edge).
class Cutout {
  const Cutout(this.face, this.u, this.v, this.w, this.h,
      {this.round = false, this.label = ''});

  /// `front`, `back`, `left`, `right`, `top` (the lid) or `bottom`.
  final String face;
  final double u, v, w, h;
  final bool round;
  final String label;

  Map<String, dynamic> toJson() => {
        'face': face,
        'u': u,
        'v': v,
        'w': w,
        'h': h,
        'round': round,
        'label': label,
      };

  factory Cutout.fromJson(Map<String, dynamic> j) => Cutout(
        j['face'] as String,
        (j['u'] as num).toDouble(),
        (j['v'] as num).toDouble(),
        (j['w'] as num).toDouble(),
        (j['h'] as num).toDouble(),
        round: j['round'] == true,
        label: (j['label'] as String?) ?? '',
      );
}

/// A mounting tab outside the box, flat on the bottom, with a screw hole: to fix the box on a wall or a plate. [side] is the face it
/// sticks out of (`front`, `back`, `left`, `right`); [u] is where its middle is along that face, measured like the openings (from the
/// left edge of the face seen from outside); [w] its width along the wall, [depth] how far it sticks out, [thickness] its thickness,
/// [hole] the diameter of the screw hole (round end, centred in it).
class Ear {
  const Ear(this.side, this.u,
      {this.w = 16, this.depth = 12, this.thickness = 3, this.hole = 4.5});

  final String side;
  final double u, w, depth, thickness, hole;

  Map<String, dynamic> toJson() =>
      {'side': side, 'u': u, 'w': w, 'depth': depth, 'thickness': thickness, 'hole': hole};

  factory Ear.fromJson(Map<String, dynamic> j) {
    double d(String k, double def) => (j[k] as num?)?.toDouble() ?? def;
    return Ear((j['side'] ?? 'left').toString(), d('u', 0),
        w: d('w', 16), depth: d('depth', 12), thickness: d('thickness', 3), hole: d('hole', 4.5));
  }
}

/// A screw hole of a circuit board, measured from its lower left corner (seen from above, connectors toward the front).
class BoardHole {
  const BoardHole(this.x, this.y);
  final double x, y;
}

/// The circuit board that sits in the box on standoffs.
class Board {
  const Board({
    required this.width,
    required this.depth,
    this.thickness = 1.6,
    this.offsetX,
    this.offsetY,
    this.standoff = 5,
    this.holes = const [],
    this.holeScrew = ScrewSize.m25,
  });

  /// Size seen from above (width along X, depth along Y) and thickness.
  final double width, depth, thickness;

  /// Where its lower left corner sits inside the box, from the inside of the left and front walls (centred if null).
  final double? offsetX, offsetY;

  /// Height of the standoffs.
  final double standoff;
  final List<BoardHole> holes;
  final ScrewSize holeScrew;
}

/// Everything that defines the box. Lengths in mm.
class BoxSpec {
  const BoxSpec({
    required this.width,
    required this.depth,
    required this.height,
    this.wall = 2.0,
    this.floor = 2.0,
    this.lid = 2.5,
    this.screw = ScrewSize.m3,
    this.fixing = Fixing.selfTap,
    this.lidScrews = true,
    this.board,
    this.cutouts = const [],
    this.ears = const [],
  });

  /// Inside of the box: width (X), depth (Y), height (Z, floor to lid).
  final double width, depth, height;
  final double wall, floor, lid;

  /// The screws that hold the lid, in the four corners.
  final ScrewSize screw;
  final Fixing fixing;
  final bool lidScrews;
  final Board? board;
  final List<Cutout> cutouts;

  /// Mounting tabs outside the box.
  final List<Ear> ears;

  double get outerWidth => width + 2 * wall;
  double get outerDepth => depth + 2 * wall;

  /// Diameter of a corner post.
  double get postDia => switch (fixing) {
        Fixing.selfTap => math.max(6, screw.tap + 4),
        Fixing.insert => screw.insert + 3.6,
        Fixing.nut => screw.nutFlats * 2 / math.sqrt(3) + 3,
      };

  /// Centres of the four lid posts, in the box's outer coordinates.
  List<Offset> get postCentres {
    final r = postDia / 2 - 0.3; // a little inside the walls so they fuse with them
    final o = wall + r;
    return [
      Offset(o, o),
      Offset(outerWidth - o, o),
      Offset(outerWidth - o, outerDepth - o),
      Offset(o, outerDepth - o),
    ];
  }

  /// What makes the box impossible to build, empty if fine.
  List<String> problems() {
    final out = <String>[];
    if (width < 10 || depth < 10 || height < 5) {
      out.add('L\'interieur est trop petit (10 x 10 x 5 mm au minimum).');
    }
    if (wall < 1 || floor < 1 || lid < 1.2) {
      out.add('Parois trop fines pour s\'imprimer (1 mm au minimum).');
    }
    final b = board;
    if (b != null) {
      final ox = b.offsetX ?? (width - b.width) / 2;
      final oy = b.offsetY ?? (depth - b.depth) / 2;
      if (ox < 0 || oy < 0 || ox + b.width > width || oy + b.depth > depth) {
        out.add('La carte ne rentre pas dans la boite.');
      }
      if (lidScrews) {
        // the four lid posts stand in the corners over the whole height: the board must not touch them
        final r = postDia / 2;
        final x0 = wall + ox, x1 = x0 + b.width, y0 = wall + oy, y1 = y0 + b.depth;
        for (final c in postCentres) {
          final dx = c.dx < x0 ? x0 - c.dx : (c.dx > x1 ? c.dx - x1 : 0.0);
          final dy = c.dy < y0 ? y0 - c.dy : (c.dy > y1 ? c.dy - y1 : 0.0);
          if (dx * dx + dy * dy < r * r) {
            out.add('La carte touche un plot de vis du couvercle : agrandissez la boite ou deplacez la carte.');
            break;
          }
        }
      }
      if (b.standoff + b.thickness > height) {
        out.add('La boite n\'est pas assez haute pour la carte sur ses entretoises.');
      }
    }
    for (final c in cutouts) {
      final e = _cutoutProblem(c);
      if (e != null) out.add(e);
    }
    out.addAll(_earProblems());
    return out;
  }

  /// Length of the face a tab sticks out of (along u).
  double _earFace(String side) =>
      side == 'front' || side == 'back' ? outerWidth : outerDepth;

  List<String> _earProblems() {
    final out = <String>[];
    if (ears.length > 8) out.add('Trop de pattes de fixation (8 au maximum).');
    for (final e in ears) {
      if (!const ['front', 'back', 'left', 'right'].contains(e.side)) {
        out.add('Face inconnue pour une patte de fixation.');
        continue;
      }
      if (e.w < 8 || e.w > 40) out.add('Une patte doit faire entre 8 et 40 mm de large.');
      if (e.hole < 2 || e.hole > e.w - 4) out.add('Le trou d\'une patte est trop grand ou trop petit pour sa largeur.');
      if (e.depth < e.w / 2 + 2 || e.depth > 40) {
        out.add('Une patte doit depasser de la boite d\'au moins ${(e.w / 2 + 2).toStringAsFixed(0)} mm et d\'au plus 40 mm.');
      }
      if (e.thickness < 2 || e.thickness > 8) out.add('L\'epaisseur d\'une patte doit etre entre 2 et 8 mm.');
      if (e.u - e.w / 2 < 0 || e.u + e.w / 2 > _earFace(e.side)) {
        out.add('Une patte depasse du bord de la face ${e.side}.');
      }
    }
    // two tabs on the same face must not touch
    for (var i = 0; i < ears.length; i++) {
      for (var k = i + 1; k < ears.length; k++) {
        final a = ears[i], b = ears[k];
        if (a.side == b.side && (a.u - b.u).abs() < (a.w + b.w) / 2 + 1) {
          out.add('Deux pattes se touchent sur la face ${a.side}.');
        }
      }
    }
    return out;
  }

  /// The face's size (along u, along v) for a cutout, and the coordinate range inside which it must stay.
  (double, double) _faceSize(String face) => switch (face) {
        'front' || 'back' => (outerWidth, height + floor),
        'left' || 'right' => (outerDepth, height + floor),
        _ => (outerWidth, outerDepth),
      };

  String? _cutoutProblem(Cutout c) {
    if (!const ['front', 'back', 'left', 'right', 'top', 'bottom']
        .contains(c.face)) {
      return 'Face inconnue pour l\'ouverture « ${c.label} ».';
    }
    final (fw, fh) = _faceSize(c.face);
    final side = c.face != 'top' && c.face != 'bottom';
    final u0 = c.u - c.w / 2, u1 = c.u + c.w / 2;
    var v0 = c.v - c.h / 2, v1 = c.v + c.h / 2;
    // for the side faces v is the height above the inside of the floor
    if (side) {
      if (v0 < 0 || v1 > height) {
        return 'L\'ouverture « ${c.label} » depasse en hauteur.';
      }
      // the left and right plates only cover the depth between the front and back walls
      final lo = (c.face == 'left' || c.face == 'right') ? wall : 0.0;
      if (u0 < lo || u1 > fw - lo) {
        return 'L\'ouverture « ${c.label} » depasse sur le cote.';
      }
    } else if (u0 < wall || u1 > fw - wall || v0 < wall || v1 > fh - wall) {
      return 'L\'ouverture « ${c.label} » sort de la face.';
    }
    if (c.w < 1 || c.h < 1) return 'L\'ouverture « ${c.label} » est trop petite.';
    return null;
  }

  Map<String, dynamic> toJson() => {
        'width': width,
        'depth': depth,
        'height': height,
        'wall': wall,
        'floor': floor,
        'lid': lid,
        'screw': screw.name,
        'fixing': fixingName(fixing),
        'lid_screws': lidScrews,
        if (board != null)
          'board': {
            'width': board!.width,
            'depth': board!.depth,
            'thickness': board!.thickness,
            if (board!.offsetX != null) 'offset_x': board!.offsetX,
            if (board!.offsetY != null) 'offset_y': board!.offsetY,
            'standoff': board!.standoff,
            'screw': board!.holeScrew.name,
            'holes': [
              for (final h in board!.holes) {'x': h.x, 'y': h.y}
            ],
          },
        'cutouts': [for (final c in cutouts) c.toJson()],
        'ears': [for (final e in ears) e.toJson()],
      };

  factory BoxSpec.fromJson(Map<String, dynamic> j) {
    double d(String k, double def) => (j[k] as num?)?.toDouble() ?? def;
    Board? board;
    final b = j['board'];
    if (b is Map<String, dynamic>) {
      double bd(String k, double def) => (b[k] as num?)?.toDouble() ?? def;
      board = Board(
        width: bd('width', 50),
        depth: bd('depth', 50),
        thickness: bd('thickness', 1.6),
        offsetX: (b['offset_x'] as num?)?.toDouble(),
        offsetY: (b['offset_y'] as num?)?.toDouble(),
        standoff: bd('standoff', 5),
        holeScrew: ScrewSize.byName(b['screw'] as String?),
        holes: [
          for (final h in (b['holes'] as List? ?? const []))
            BoardHole((h['x'] as num).toDouble(), (h['y'] as num).toDouble())
        ],
      );
    }
    return BoxSpec(
      width: d('width', 60),
      depth: d('depth', 40),
      height: d('height', 25),
      wall: d('wall', 2),
      floor: d('floor', 2),
      lid: d('lid', 2.5),
      screw: ScrewSize.byName(j['screw'] as String?),
      fixing: fixingByName(j['fixing'] as String?),
      lidScrews: j['lid_screws'] != false,
      board: board,
      ears: _earsOf(j['ears']),
      cutouts: [
        for (final c in (j['cutouts'] as List? ?? const []))
          Cutout.fromJson(c as Map<String, dynamic>)
      ],
    );
  }
}

/// The two printed parts of a box.
class BoxParts {
  const BoxParts(this.base, this.lid);
  final GearMesh base, lid;
}

// ---------------------------------------------------------------------------------------------------------------
// Building the solids: every piece is a flat shape (with holes) pushed along an axis; touching or overlapping closed pieces
// make the part (slicers merge them).


/// A flat piece placed in space: local (a, b, c) -> origin + a*ex + b*ey + c*ez. The winding is flipped if the axes mirror it.
GearMesh _place(GearMesh m, List<double> o, List<double> ex, List<double> ey,
    List<double> ez) {
  final det = ex[0] * (ey[1] * ez[2] - ey[2] * ez[1]) -
      ex[1] * (ey[0] * ez[2] - ey[2] * ez[0]) +
      ex[2] * (ey[0] * ez[1] - ey[1] * ez[0]);
  final src = m.tris;
  final out = Float32List(src.length);
  for (var t = 0; t < m.count; t++) {
    for (var v = 0; v < 3; v++) {
      final i = t * 9 + v * 3;
      final a = src[i], b = src[i + 1], c = src[i + 2];
      final x = o[0] + a * ex[0] + b * ey[0] + c * ez[0];
      final y = o[1] + a * ex[1] + b * ey[1] + c * ez[1];
      final z = o[2] + a * ex[2] + b * ey[2] + c * ez[2];
      // a mirrored placement swaps two vertices to keep the triangles facing outward
      final j = det < 0 ? t * 9 + (v == 1 ? 6 : (v == 2 ? 3 : 0)) : i;
      out[j] = x;
      out[j + 1] = y;
      out[j + 2] = z;
    }
  }
  return GearMesh(out);
}

GearMesh _merge(List<GearMesh> parts) {
  var n = 0;
  for (final p in parts) {
    n += p.tris.length;
  }
  final out = Float32List(n);
  var o = 0;
  for (final p in parts) {
    out.setRange(o, o + p.tris.length, p.tris);
    o += p.tris.length;
  }
  return GearMesh(out);
}

List<Offset> _rect(double x0, double y0, double x1, double y1) =>
    [Offset(x0, y0), Offset(x1, y0), Offset(x1, y1), Offset(x0, y1)];

List<Offset> _hexagon(Offset c, double flats) {
  final r = flats / math.sqrt(3); // circumradius
  return [
    for (var i = 0; i < 6; i++)
      Offset(c.dx + r * math.cos(math.pi / 6 + i * math.pi / 3),
          c.dy + r * math.sin(math.pi / 6 + i * math.pi / 3))
  ];
}

/// A horizontal piece: [outline] extruded from z0 to z0 + t, with [holes].
GearMesh _flat(List<Offset> outline, double z0, double t,
    [List<List<Offset>> holes = const []]) {
  final m = buildPlateMesh(0, 0, t, holes, outline: outline);
  return _place(m, [0, 0, z0], [1, 0, 0], [0, 1, 0], [0, 0, 1]);
}

/// A post: round, from z0 up to z0 + h; the hole [dia] goes down from the top for [depth] (a blind hole), or all the way if
/// [depth] >= h. [hex] puts a hexagonal pocket (nut) of that width across flats at the top instead.
List<GearMesh> _post(Offset c, double dia, double z0, double h,
    {double holeDia = 0, double depth = 0, double hexFlats = 0}) {
  final outline = circlePolygon(c.dx, c.dy, dia / 2, 32);
  final out = <GearMesh>[];
  if (hexFlats > 0) {
    // clear hole through, nut pocket on top
    final pocket = depth.clamp(0.5, h - 0.8).toDouble();
    out.add(_flat(outline, z0, h - pocket, [circlePolygon(c.dx, c.dy, holeDia / 2, 24)]));
    out.add(_flat(outline, z0 + h - pocket, pocket, [_hexagon(c, hexFlats)]));
    return out;
  }
  if (holeDia <= 0) return [_flat(outline, z0, h)];
  final d = depth >= h ? h : depth;
  final hole = circlePolygon(c.dx, c.dy, holeDia / 2, 24);
  if (d >= h) return [_flat(outline, z0, h, [hole])];
  out.add(_flat(outline, z0, h - d)); // solid below the blind hole
  out.add(_flat(outline, z0 + h - d, d, [hole]));
  return out;
}

List<Offset> _cutPolygon(Cutout c, double cu, double cv) => c.round
    ? circlePolygon(cu, cv, math.min(c.w, c.h) / 2, 28)
    : _rect(cu - c.w / 2, cv - c.h / 2, cu + c.w / 2, cv + c.h / 2);

/// The outline of a tab in the plan of the box (X to the right, Y to the back): a strip that starts one millimetre inside the wall,
/// with a round end. Its middle is at [u] along the face as seen from outside.
List<Offset> _earOutline(Ear e, double wo, double dp) {
  // local frame: a along the wall, o outward from the wall (negative = inside the wall)
  final pts = <(double, double)>[
    (-e.w / 2, -1),
    (e.w / 2, -1),
    (e.w / 2, e.depth - e.w / 2),
    for (var i = 1; i < 12; i++)
      (e.w / 2 * math.cos(math.pi * i / 12), e.depth - e.w / 2 + e.w / 2 * math.sin(math.pi * i / 12)),
    (-e.w / 2, e.depth - e.w / 2),
  ];
  Offset at(double a, double o) => switch (e.side) {
        'front' => Offset(e.u + a, -o),
        'back' => Offset(wo - e.u + a, dp + o),
        'left' => Offset(-o, dp - e.u + a),
        _ => Offset(wo + o, e.u + a),
      };
  return [for (final p in pts) at(p.$1, p.$2)];
}

Offset _earHole(Ear e, double wo, double dp) {
  final o = e.depth - e.w / 2; // the centre of the round end
  return switch (e.side) {
    'front' => Offset(e.u, -o),
    'back' => Offset(wo - e.u, dp + o),
    'left' => Offset(-o, dp - e.u),
    _ => Offset(wo + o, e.u),
  };
}

/// Builds the base and the lid of [s]. Throws [StateError] if [BoxSpec.problems] is not empty.
BoxParts buildBox(BoxSpec s) {
  final p = s.problems();
  if (p.isNotEmpty) throw StateError(p.first);
  final wo = s.outerWidth, dp = s.outerDepth;
  final w = s.wall, fl = s.floor, hi = s.height;
  final base = <GearMesh>[];

  // the floor, with the openings of the bottom face
  final floorHoles = <List<Offset>>[];
  for (final c in s.cutouts.where((c) => c.face == 'bottom')) {
    floorHoles.add(_cutPolygon(c, c.u, c.v));
  }
  base.add(_flat(_rect(0, 0, wo, dp), 0, fl, floorHoles));

  // four walls, each a plate with its own openings. Front/back span the full width, left/right the space between them.
  List<List<Offset>> holesOf(String face, double Function(double) mapU,
      double lo) {
    return [
      for (final c in s.cutouts.where((c) => c.face == face))
        _cutPolygon(c, mapU(c.u) - lo, c.v)
    ];
  }

  // front wall: x = u, plate local (a=x, b=z above the floor, c=y thickness); it seen from outside looks toward +y
  base.add(_place(
      buildPlateMesh(wo, hi, w, holesOf('front', (u) => u, 0)),
      [0, 0, fl],
      [1, 0, 0],
      [0, 0, 1],
      [0, 1, 0]));
  // back wall: viewed from the back the left edge is at x = wo, so the plate is mirrored in x
  base.add(_place(
      buildPlateMesh(wo, hi, w, holesOf('back', (u) => wo - u, 0)),
      [0, dp - w, fl],
      [1, 0, 0],
      [0, 0, 1],
      [0, 1, 0]));
  // left wall (x = 0..w): seen from outside the left edge is the back, so y = dp - u
  base.add(_place(
      buildPlateMesh(dp - 2 * w, hi, w, holesOf('left', (u) => dp - u, w)),
      [0, w, fl],
      [0, 1, 0],
      [0, 0, 1],
      [1, 0, 0]));
  // right wall (x = wo-w..wo): seen from outside the left edge is the front, so y = u
  base.add(_place(
      buildPlateMesh(dp - 2 * w, hi, w, holesOf('right', (u) => u, w)),
      [wo - w, w, fl],
      [0, 1, 0],
      [0, 0, 1],
      [1, 0, 0]));

  // posts for the lid screws
  if (s.lidScrews) {
    for (final c in s.postCentres) {
      switch (s.fixing) {
        case Fixing.selfTap:
          base.addAll(_post(c, s.postDia, fl, hi,
              holeDia: s.screw.tap, depth: math.min(hi - 1, 12)));
        case Fixing.insert:
          base.addAll(_post(c, s.postDia, fl, hi,
              holeDia: s.screw.insert, depth: math.min(hi - 1, 6)));
        case Fixing.nut:
          base.addAll(_post(c, s.postDia, fl, hi,
              holeDia: s.screw.clearance,
              hexFlats: s.screw.nutFlats + 0.3,
              depth: s.screw.nutThick + 0.3));
      }
    }
  }

  // the board's standoffs
  final b = s.board;
  if (b != null) {
    final ox = w + (b.offsetX ?? (s.width - b.width) / 2);
    final oy = w + (b.offsetY ?? (s.depth - b.depth) / 2);
    final dia = b.holeScrew.tap + 3.2;
    for (final h in b.holes) {
      base.addAll(_post(Offset(ox + h.x, oy + h.y), dia, fl, b.standoff,
          holeDia: b.holeScrew.tap, depth: math.min(b.standoff, 6)));
    }
  }

  // the mounting tabs: flat on the bottom, each with its screw hole
  for (final e in s.ears) {
    final c = _earHole(e, wo, dp);
    base.add(_flat(_earOutline(e, wo, dp), 0, e.thickness, [circlePolygon(c.dx, c.dy, e.hole / 2, 24)]));
  }

  // the lid: a plate with the corner holes and its own openings
  final lidHoles = <List<Offset>>[];
  if (s.lidScrews) {
    for (final c in s.postCentres) {
      lidHoles.add(circlePolygon(c.dx, c.dy, s.screw.clearance / 2, 24));
    }
  }
  for (final c in s.cutouts.where((c) => c.face == 'top')) {
    lidHoles.add(_cutPolygon(c, c.u, c.v));
  }
  final lid = _flat(_rect(0, 0, wo, dp), 0, s.lid, lidHoles);
  return BoxParts(_merge(base), lid);
}

/// Both parts side by side (the lid next to the base) for the preview.
GearMesh boxPreview(BoxParts p, BoxSpec s) {
  final lid = _place(p.lid, [s.outerWidth + 8, 0, 0], [1, 0, 0], [0, 1, 0], [0, 0, 1]);
  return _merge([p.base, lid]);
}

/// The ears of a plan: a list of maps (saved projects) or "left 25 16 12 3 4.5; right 25 16 12 3 4.5" as the assistant writes them
/// (side, u, w, depth, thickness, hole).
List<Ear> _earsOf(Object? j) {
  if (j is List) {
    return [
      for (final e in j)
        if (e is Map<String, dynamic>) Ear.fromJson(e)
    ];
  }
  if (j is! String) return const [];
  final out = <Ear>[];
  for (final part in j.split(';')) {
    final w = part.trim().split(RegExp(r'\s+'));
    if (w.length < 2 || !const ['front', 'back', 'left', 'right'].contains(w[0])) continue;
    final n = [for (final v in w.skip(1)) double.tryParse(v)];
    if (n.first == null) continue;
    double at(int i, double def) => i < n.length ? (n[i] ?? def) : def;
    out.add(Ear(w[0], n[0]!, w: at(1, 16), depth: at(2, 12), thickness: at(3, 3), hole: at(4, 4.5)));
  }
  return out;
}
