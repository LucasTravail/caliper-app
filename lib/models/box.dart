import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset;

import 'gear.dart' show GearMesh;
import 'plate_mesh.dart';
import 'solid.dart';
import 'text_strokes.dart';

/// Screw sizes: the hole to drill for a thread-forming screw, the clearance hole, the hole of a heat-set insert,
/// and the pocket of a nut (width across the flats, thickness).
class ScrewSize {
  const ScrewSize(this.name, this.tap, this.clearance, this.insert,
      this.nutFlats, this.nutThick, this.head, this.headH);
  final String name;

  /// [head] and [headH]: diameter and height of a cylindrical screw head.
  final double tap, clearance, insert, nutFlats, nutThick, head, headH;

  static const m2 = ScrewSize('M2', 1.6, 2.4, 3.2, 4.0, 1.6, 3.8, 2.0);
  static const m25 = ScrewSize('M2.5', 2.05, 2.9, 3.6, 5.0, 2.0, 4.7, 2.5);
  static const m3 = ScrewSize('M3', 2.5, 3.4, 4.2, 5.5, 2.4, 5.6, 3.0);
  static const m4 = ScrewSize('M4', 3.3, 4.5, 5.6, 7.0, 3.2, 7.5, 4.0);
  static const all = [m2, m25, m3, m4];

  static ScrewSize byName(String? n) =>
      all.firstWhere((s) => s.name == n, orElse: () => m3);
}

/// How the lid screws show on the lid: heads on top of it, heads sunk in a cylindrical recess (cylinder-head screws), or in a cone
/// (countersunk screws).
enum Head { visible, counterbore, countersunk }

Head headByName(String? n) => switch (n) {
      'counterbore' => Head.counterbore,
      'countersunk' => Head.countersunk,
      _ => Head.visible,
    };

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
      {this.w = 16,
      this.depth = 12,
      this.thickness = 3,
      this.hole = 4.5,
      this.head = 0,
      this.inside = false,
      this.onLid = false});

  final String side;
  final double u, w, depth, thickness, hole;

  /// Diameter of a countersunk screw head (0 = a plain hole, for round-head screws that sit on top).
  final double head;

  /// The tab is inside the box (a pad on the floor, against the wall) instead of sticking out of it.
  final bool inside;

  /// The tab belongs to the lid, not to the base.
  final bool onLid;

  /// Depth of the countersink for [head] (90 degrees).
  double get sinkDepth => head > hole ? (head - hole) / 2 : 0;

  Map<String, dynamic> toJson() => {
        'side': side,
        'u': u,
        'w': w,
        'depth': depth,
        'thickness': thickness,
        'hole': hole,
        'head': head,
        'inside': inside,
        'lid': onLid,
      };

  factory Ear.fromJson(Map<String, dynamic> j) {
    double d(String k, double def) => (j[k] as num?)?.toDouble() ?? def;
    return Ear((j['side'] ?? 'left').toString(), d('u', 0),
        w: d('w', 16),
        depth: d('depth', 12),
        thickness: d('thickness', 3),
        hole: d('hole', 4.5),
        head: d('head', 0),
        inside: j['inside'] == true,
        onLid: j['lid'] == true);
  }
}

/// Lettering on a face. [face] as for the openings (`top` is the lid); [u] and [v] the middle of the text, measured like an opening
/// (along the face from the left as seen from outside; for a wall, the height above the inside of the floor; for the lid, the
/// distance from the front edge); [size] the height of the capitals; [raised] makes it stand out instead of being engraved.
class Label {
  const Label(this.face, this.u, this.v, this.size, this.text,
      {this.raised = false});
  final String face;
  final double u, v, size;
  final String text;
  final bool raised;

  Map<String, dynamic> toJson() => {
        'face': face,
        'u': u,
        'v': v,
        'size': size,
        'text': text,
        'raised': raised
      };

  factory Label.fromJson(Map<String, dynamic> j) => Label(
      (j['face'] ?? 'top').toString(),
      (j['u'] as num?)?.toDouble() ?? 0,
      (j['v'] as num?)?.toDouble() ?? 0,
      (j['size'] as num?)?.toDouble() ?? 4,
      (j['text'] ?? '').toString(),
      raised: j['raised'] == true);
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
    this.corner = 0,
    this.head = Head.visible,
    this.labels = const [],
  });

  /// Lettering (engraved or raised) on the faces.
  final List<Label> labels;

  /// Outer radius of the vertical corners (0 = square). The faces that lie on the print bed are never rounded.
  final double corner;

  /// How the lid screws sit in the lid.
  final Head head;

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

  /// The plan needs the designed builder (rounded corners, sunk screw heads, countersunk, inside or lid tabs).
  bool get needsDesign =>
      corner > 0 ||
      head != Head.visible ||
      labels.isNotEmpty ||
      ears.any((e) => e.head > 0 || e.inside || e.onLid);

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
    final r =
        postDia / 2 - 0.3; // a little inside the walls so they fuse with them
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
        final x0 = wall + ox,
            x1 = x0 + b.width,
            y0 = wall + oy,
            y1 = y0 + b.depth;
        for (final c in postCentres) {
          final dx = c.dx < x0 ? x0 - c.dx : (c.dx > x1 ? c.dx - x1 : 0.0);
          final dy = c.dy < y0 ? y0 - c.dy : (c.dy > y1 ? c.dy - y1 : 0.0);
          if (dx * dx + dy * dy < r * r) {
            out.add(
                'La carte touche un plot de vis du couvercle : agrandissez la boite ou deplacez la carte.');
            break;
          }
        }
      }
      if (b.standoff + b.thickness > height) {
        out.add(
            'La boite n\'est pas assez haute pour la carte sur ses entretoises.');
      }
    }
    for (final c in cutouts) {
      final e = _cutoutProblem(c);
      if (e != null) out.add(e);
    }
    out.addAll(_earProblems());
    out.addAll(_labelProblems());
    if (lidScrews && head == Head.counterbore && lid < screw.headH + 0.8) {
      out.add(
          'Le couvercle est trop fin pour noyer la tete des vis : ${(screw.headH + 0.8).toStringAsFixed(1)} mm au minimum.');
    }
    if (lidScrews &&
        head == Head.countersunk &&
        lid < (screw.head - screw.clearance) / 2 + 0.8) {
      out.add(
          'Le couvercle est trop fin pour des vis fraisees : ${((screw.head - screw.clearance) / 2 + 0.8).toStringAsFixed(1)} mm au minimum.');
    }
    return out;
  }

  List<String> _labelProblems() {
    final out = <String>[];
    if (labels.length > 12) out.add('Trop de textes (12 au maximum).');
    for (final l in labels) {
      if (!const ['top', 'front', 'back', 'left', 'right'].contains(l.face)) {
        out.add(
            'Face inconnue pour le texte « ${l.text} » (top, front, back, left ou right).');
        continue;
      }
      if (l.text.trim().isEmpty || l.text.length > 30)
        out.add('Un texte doit faire entre 1 et 30 caracteres.');
      if (l.size < 2.5 || l.size > 40)
        out.add(
            'Les lettres de « ${l.text} » doivent faire entre 2.5 et 40 mm de haut.');
      final bad = [
        for (final ch in l.text.split(''))
          if (!canDraw(ch) && ch != '_') ch
      ];
      if (bad.isNotEmpty)
        out.add(
            '« ${bad.join()} » ne peut pas etre dessine (majuscules, chiffres et - . / + _ : seulement).');
      final tw = textWidth(l.text.replaceAll('_', ' '), l.size);
      final (fw, fh) = l.face == 'top'
          ? (outerWidth, outerDepth)
          : (
              l.face == 'front' || l.face == 'back' ? outerWidth : outerDepth,
              height
            );
      if (l.u - tw / 2 < 1 || l.u + tw / 2 > fw - 1)
        out.add('Le texte « ${l.text} » sort de la face ${l.face}.');
      if (l.face == 'top') {
        if (l.v - l.size / 2 < 1 || l.v + l.size / 2 > fh - 1)
          out.add('Le texte « ${l.text} » sort du couvercle.');
      } else if (l.v - l.size / 2 < 0.5 || l.v + l.size / 2 > fh - 0.5) {
        out.add('Le texte « ${l.text} » sort de la paroi ${l.face}.');
      }
      if (l.face == 'top') {
        // the lettering must not run over a screw hole (or its recess) or an opening of the lid
        final rx0 = l.u - tw / 2 - 0.8,
            rx1 = l.u + tw / 2 + 0.8,
            ry0 = l.v - l.size / 2 - 0.8,
            ry1 = l.v + l.size / 2 + 0.8;
        if (lidScrews) {
          final pr =
              (head == Head.visible ? screw.clearance : screw.head + 0.5) / 2 +
                  0.5;
          for (final c in postCentres) {
            final nx = c.dx.clamp(rx0, rx1), ny = c.dy.clamp(ry0, ry1);
            if ((c.dx - nx) * (c.dx - nx) + (c.dy - ny) * (c.dy - ny) <
                pr * pr) {
              out.add(
                  'Le texte « ${l.text} » touche un trou de vis du couvercle : deplace-le ou reduis-le.');
              break;
            }
          }
        }
        for (final c in cutouts.where((c) => c.face == 'top')) {
          if (c.u + c.w / 2 > rx0 &&
              c.u - c.w / 2 < rx1 &&
              c.v + c.h / 2 > ry0 &&
              c.v - c.h / 2 < ry1) {
            out.add(
                'Le texte « ${l.text} » touche l\'ouverture « ${c.label} » du couvercle.');
          }
        }
      }
      final depthNeeded = l.raised ? 0.0 : 1.2;
      if (!l.raised && l.face == 'top' && lid < depthNeeded)
        out.add(
            'Le couvercle est trop fin pour graver « ${l.text} » (1.2 mm au minimum).');
      if (!l.raised && l.face != 'top' && wall < depthNeeded)
        out.add(
            'La paroi est trop fine pour graver « ${l.text} » (1.2 mm au minimum).');
    }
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
      if (e.w < 8 || e.w > 40)
        out.add('Une patte doit faire entre 8 et 40 mm de large.');
      if (e.hole < 2 || e.hole > e.w - 4)
        out.add(
            'Le trou d\'une patte est trop grand ou trop petit pour sa largeur.');
      if (e.depth < e.w / 2 + 2 || e.depth > 40) {
        out.add(
            'Une patte doit depasser de la boite d\'au moins ${(e.w / 2 + 2).toStringAsFixed(0)} mm et d\'au plus 40 mm.');
      }
      if (e.thickness < 2 || e.thickness > 8)
        out.add('L\'epaisseur d\'une patte doit etre entre 2 et 8 mm.');
      if (e.head > 0) {
        if (e.head < e.hole + 1)
          out.add(
              'La tete d\'une vis fraisee doit etre plus large que son trou.');
        if (e.w < e.head + 3)
          out.add(
              'Une patte pour une tete de ${e.head.toStringAsFixed(1)} mm doit faire au moins ${(e.head + 3).toStringAsFixed(0)} mm de large.');
        if (e.thickness < e.sinkDepth + 0.8) {
          out.add(
              'Une patte pour vis fraisee doit faire au moins ${(e.sinkDepth + 0.8).toStringAsFixed(1)} mm d\'epaisseur.');
        }
      }
      if (e.inside) {
        final room = (e.side == 'front' || e.side == 'back') ? depth : width;
        if (e.depth > room / 2 - 1)
          out.add(
              'Une patte interieure depasse trop vers le milieu de la boite.');
      }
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
    if (c.w < 1 || c.h < 1)
      return 'L\'ouverture « ${c.label} » est trop petite.';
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
        'corner': corner,
        'head': head.name,
        'labels': [for (final l in labels) l.toJson()],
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
      corner: _styleOf(j).$1,
      head: _styleOf(j).$2,
      labels: _labelsOf(j['labels']),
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
    out.add(_flat(
        outline, z0, h - pocket, [circlePolygon(c.dx, c.dy, holeDia / 2, 24)]));
    out.add(_flat(outline, z0 + h - pocket, pocket, [_hexagon(c, hexFlats)]));
    return out;
  }
  if (holeDia <= 0) return [_flat(outline, z0, h)];
  final d = depth >= h ? h : depth;
  final hole = circlePolygon(c.dx, c.dy, holeDia / 2, 24);
  if (d >= h)
    return [
      _flat(outline, z0, h, [hole])
    ];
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
      (
        e.w / 2 * math.cos(math.pi * i / 12),
        e.depth - e.w / 2 + e.w / 2 * math.sin(math.pi * i / 12)
      ),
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
  List<List<Offset>> holesOf(
      String face, double Function(double) mapU, double lo) {
    return [
      for (final c in s.cutouts.where((c) => c.face == face))
        _cutPolygon(c, mapU(c.u) - lo, c.v)
    ];
  }

  // front wall: x = u, plate local (a=x, b=z above the floor, c=y thickness); it seen from outside looks toward +y
  base.add(_place(buildPlateMesh(wo, hi, w, holesOf('front', (u) => u, 0)),
      [0, 0, fl], [1, 0, 0], [0, 0, 1], [0, 1, 0]));
  // back wall: viewed from the back the left edge is at x = wo, so the plate is mirrored in x
  base.add(_place(buildPlateMesh(wo, hi, w, holesOf('back', (u) => wo - u, 0)),
      [0, dp - w, fl], [1, 0, 0], [0, 0, 1], [0, 1, 0]));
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
  for (final e in s.ears.where((e) => !e.inside && !e.onLid)) {
    final c = _earHole(e, wo, dp);
    base.add(_flat(_earOutline(e, wo, dp), 0, e.thickness,
        [circlePolygon(c.dx, c.dy, e.hole / 2, 24)]));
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
  final lid =
      _place(p.lid, [s.outerWidth + 8, 0, 0], [1, 0, 0], [0, 1, 0], [0, 0, 1]);
  return _merge([p.base, lid]);
}

/// The lettering of a plan: a list of maps (saved projects) or "top 16 20 4 BOOT; front 22 6 5 ESP32 raised" as the assistant writes it
/// (face, u, v, size, text, then raised for relief; an underscore in the text is a space).
List<Label> _labelsOf(Object? j) {
  if (j is List) {
    return [
      for (final l in j)
        if (l is Map<String, dynamic>) Label.fromJson(l)
    ];
  }
  if (j is! String) return const [];
  final out = <Label>[];
  for (final part in j.split(';')) {
    final w = part.trim().split(RegExp(r'\s+'));
    if (w.length < 5 ||
        !const ['top', 'front', 'back', 'left', 'right'].contains(w[0]))
      continue;
    final u = double.tryParse(w[1]),
        v = double.tryParse(w[2]),
        size = double.tryParse(w[3]);
    if (u == null || v == null || size == null) continue;
    out.add(Label(w[0], u, v, size, w[4].replaceAll('_', ' ').toUpperCase(),
        raised: w.skip(5).any((t) => t == 'raised')));
  }
  return out;
}

/// The corner radius and the screw heads of a plan: the compact "3 counterbore" of the assistant, or the two fields of a saved project.
(double, Head) _styleOf(Map<String, dynamic> j) {
  final st = j['style'];
  if (st is String) {
    final w = st.trim().split(RegExp(r'\s+'));
    final c = w.isEmpty ? null : double.tryParse(w.first);
    return (
      (c ?? 0).clamp(0, 12).toDouble(),
      headByName(
          w.length > 1 ? w[1] : (c == null && w.isNotEmpty ? w.first : null))
    );
  }
  return (
    ((j['corner'] as num?)?.toDouble() ?? 0).clamp(0, 12).toDouble(),
    headByName(j['head'] as String?)
  );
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
    if (w.length < 2 ||
        !const ['front', 'back', 'left', 'right'].contains(w[0])) continue;
    // numbers in order: u, width, depth, thickness, hole, head ; words: in / out, lid / base
    final n = <double>[];
    var inside = false, lid = false;
    for (final t in w.skip(1)) {
      final v = double.tryParse(t);
      if (v != null) {
        n.add(v);
      } else if (t == 'in' || t == 'inside') {
        inside = true;
      } else if (t == 'lid') {
        lid = true;
      }
    }
    if (n.isEmpty) continue;
    double at(int i, double def) => i < n.length ? n[i] : def;
    out.add(Ear(w[0], n[0],
        w: at(1, 16),
        depth: at(2, 12),
        thickness: at(3, 3),
        hole: at(4, 4.5),
        head: at(5, 0),
        inside: inside,
        onLid: lid));
  }
  return out;
}

// ---------------------------------------------------------------------------------------------------------------
// The designed box: the same plan, written as a free-form solid so that it can have rounded corners. What lies flat on the print bed
// (the underside of the base, the inner face of the lid) is never rounded; the vertical corners, inside and out, and the foot of the
// posts are.

String _n(double v) => v.toStringAsFixed(3);

/// The free-form text (two pieces, "Base" and "Couvercle") of a plan. Same coordinates as [buildBox]: X to the right, Y to the back,
/// Z up, the base on Z = 0, the lid with its inner face on Z = 0 and its outer face (where the screw heads are) up.
String boxDesignText(BoxSpec s) {
  final wo = s.outerWidth,
      dp = s.outerDepth,
      w = s.wall,
      fl = s.floor,
      hi = s.height;
  final top = fl + hi;
  final rr =
      math.max(0.0, math.min(s.corner, math.min(wo, dp) / 2 - 0.5)).toDouble();
  final rc = math.max(0.0, math.min(rr - w, hi / 2 - 0.1)).toDouble();
  final b = StringBuffer('part Base\n');
  // the shell: a tall rounded box whose rounded ends are cut off below, so the underside stays flat and sharp
  b.writeln(
      '+ box c=${_n(wo / 2)},${_n(dp / 2)},${_n(top / 2)} s=${_n(wo)},${_n(dp)},${_n(top + 2 * rr)} round=${_n(rr)}');
  final ch = hi + rc + 1;
  b.writeln(
      '- box c=${_n(wo / 2)},${_n(dp / 2)},${_n(fl + ch / 2)} s=${_n(s.width)},${_n(s.depth)},${_n(ch)} round=${_n(rc)}');

  if (s.lidScrews) {
    for (final c in s.postCentres) {
      final len = hi + 0.5;
      b.writeln(
          '+ cyl c=${_n(c.dx)},${_n(c.dy)},${_n(fl - 0.5 + len / 2)} r=${_n(s.postDia / 2)} h=${_n(len)} k=1.2');
      switch (s.fixing) {
        case Fixing.selfTap:
          final d = math.min(hi - 1, 12.0);
          b.writeln(
              '- cyl c=${_n(c.dx)},${_n(c.dy)},${_n(top - d / 2 + 0.5)} r=${_n(s.screw.tap / 2)} h=${_n(d + 1)}');
        case Fixing.insert:
          final d = math.min(hi - 1, 6.0);
          b.writeln(
              '- cyl c=${_n(c.dx)},${_n(c.dy)},${_n(top - d / 2 + 0.5)} r=${_n(s.screw.insert / 2)} h=${_n(d + 1)}');
        case Fixing.nut:
          final pocket = s.screw.nutThick + 0.3;
          b.writeln(
              '- cyl c=${_n(c.dx)},${_n(c.dy)},${_n(fl + len / 2)} r=${_n(s.screw.clearance / 2)} h=${_n(len + 1)}');
          b.writeln(
              '- ext pts=${_hexagon(c, s.screw.nutFlats + 0.3).map((p) => '${_n(p.dx)},${_n(p.dy)}').join('/')} z0=${_n(top - pocket)} z1=${_n(top + 1)}');
      }
    }
  }

  final bd = s.board;
  if (bd != null) {
    final ox = w + (bd.offsetX ?? (s.width - bd.width) / 2);
    final oy = w + (bd.offsetY ?? (s.depth - bd.depth) / 2);
    final dia = bd.holeScrew.tap + 3.2;
    for (final h in bd.holes) {
      final x = ox + h.x, y = oy + h.y;
      b.writeln(
          '+ cyl c=${_n(x)},${_n(y)},${_n(fl - 0.5 + (bd.standoff + 0.5) / 2)} r=${_n(dia / 2)} h=${_n(bd.standoff + 0.5)} k=1.2');
      final d = math.min(bd.standoff, 6.0);
      b.writeln(
          '- cyl c=${_n(x)},${_n(y)},${_n(fl + bd.standoff - d / 2 + 0.5)} r=${_n(bd.holeScrew.tap / 2)} h=${_n(d + 1)}');
    }
  }

  // openings of the walls and of the floor
  for (final c in s.cutouts) {
    final z = fl + c.v;
    switch (c.face) {
      case 'front':
        b.writeln(_hole(c, c.u, w / 2, z, 'y', w + 1));
      case 'back':
        b.writeln(_hole(c, wo - c.u, dp - w / 2, z, 'y', w + 1));
      case 'left':
        b.writeln(_hole(c, w / 2, dp - c.u, z, 'x', w + 1));
      case 'right':
        b.writeln(_hole(c, wo - w / 2, c.u, z, 'x', w + 1));
      case 'bottom':
        b.writeln(_hole(c, c.u, c.v, fl / 2, 'z', fl + 1));
    }
  }
  for (final e in s.ears.where((e) => !e.onLid && e.inside)) {
    final pts = _insideEarOutline(e, wo, dp, w);
    final c = _insideEarHole(e, wo, dp, w);
    final top2 = fl + e.thickness;
    b.writeln(
        '+ ext pts=${pts.map((p) => '${_n(p.dx)},${_n(p.dy)}').join('/')} z0=${_n(fl - 0.3)} z1=${_n(top2)} k=2');
    b.writeln(
        '- cyl c=${_n(c.dx)},${_n(c.dy)},${_n(top2 / 2)} r=${_n(e.hole / 2)} h=${_n(top2 + 2)}');
    if (e.head > 0) b.writeln(_sink(c, e.hole, e.head, top2));
  }
  // engraved lettering of the walls (before the outline is applied)
  for (final l in s.labels.where((l) => l.face != 'top' && !l.raised)) {
    b.writeAll(_labelLines(s, l), '\n');
    b.writeln();
  }
  // the rounded outline keeps what sticks out of the corners (the posts) inside, and the bottom is cut flat
  b.writeln(
      '& box c=${_n(wo / 2)},${_n(dp / 2)},${_n(top / 2)} s=${_n(wo)},${_n(dp)},${_n(top + 2 * rr)} round=${_n(rr)}');
  b.writeln(
      '& box c=${_n(wo / 2)},${_n(dp / 2)},${_n(top / 2)} s=${_n(wo + 2)},${_n(dp + 2)},${_n(top)}');

  // raised lettering of the walls (after the outline, so that it is not cut off)
  for (final l in s.labels.where((l) => l.face != 'top' && l.raised)) {
    _labelLines(s, l).forEach(b.writeln);
  }
  // outside tabs: flat on the bed
  final outsideEars = s.ears.where((e) => !e.onLid && !e.inside).toList();
  for (final e in outsideEars) {
    _earLines(
        b, e, _earOutline(e, wo, dp), _earHole(e, wo, dp), 0, e.thickness);
  }
  // the fillets must not go under the bed: cut flat again (the box is already inside its own outline)
  if (outsideEars.isNotEmpty)
    b.writeln(
        '& box c=${_n(wo / 2)},${_n(dp / 2)},${_n(top / 2)} s=${_n(wo + 200)},${_n(dp + 200)},${_n(top)}');
  // the lid
  final t = s.lid;
  b.writeln('part Couvercle');
  b.writeln(
      '+ box c=${_n(wo / 2)},${_n(dp / 2)},${_n(t / 2)} s=${_n(wo)},${_n(dp)},${_n(t + 2 * rr)} round=${_n(rr)}');
  if (s.lidScrews) {
    for (final c in s.postCentres) {
      b.writeln(
          '- cyl c=${_n(c.dx)},${_n(c.dy)},${_n(t / 2)} r=${_n(s.screw.clearance / 2)} h=${_n(t + 2)}');
      switch (s.head) {
        case Head.visible:
          break;
        case Head.counterbore:
          final d = math.min(s.screw.headH + 0.3, t - 0.8);
          b.writeln(
              '- cyl c=${_n(c.dx)},${_n(c.dy)},${_n(t - d / 2 + 0.5)} r=${_n((s.screw.head + 0.5) / 2)} h=${_n(d + 1)}');
        case Head.countersunk:
          final cs =
              math.min((s.screw.head + 0.2 - s.screw.clearance) / 2, t - 0.6);
          final zb = t - cs, zt = t + 0.5;
          b.writeln(
              '- cone c=${_n(c.dx)},${_n(c.dy)},${_n((zb + zt) / 2)} r=${_n(s.screw.clearance / 2)} r2=${_n(s.screw.clearance / 2 + cs + 0.5)} h=${_n(zt - zb)}');
      }
    }
  }
  for (final c in s.cutouts.where((c) => c.face == 'top')) {
    b.writeln(_hole(c, c.u, c.v, t / 2, 'z', t + 1));
  }
  for (final l in s.labels.where((l) => l.face == 'top' && !l.raised)) {
    _labelLines(s, l).forEach(b.writeln);
  }
  b.writeln(
      '& box c=${_n(wo / 2)},${_n(dp / 2)},${_n(t / 2)} s=${_n(wo + 2)},${_n(dp + 2)},${_n(t)}');
  for (final l in s.labels.where((l) => l.face == 'top' && l.raised)) {
    _labelLines(s, l).forEach(b.writeln);
  }
  final lidEars = s.ears.where((e) => e.onLid).toList();
  for (final e in lidEars) {
    _earLines(
        b, e, _earOutline(e, wo, dp), _earHole(e, wo, dp), 0, e.thickness);
  }
  if (lidEars.isNotEmpty) {
    final tall = lidEars.map((e) => e.thickness).fold(t, math.max);
    b.writeln(
        '& box c=${_n(wo / 2)},${_n(dp / 2)},${_n(tall / 2)} s=${_n(wo + 200)},${_n(dp + 200)},${_n(tall)}');
  }
  return b.toString();
}

/// The strokes of a label, on the surface of its face (the walls of the base: front y = 0, back y = depth, left x = 0, right
/// x = width, the height measured from the inside of the floor; the lid: its outer face at z = thickness).
List<String> _labelLines(BoxSpec s, Label l) {
  final wo = s.outerWidth, dp = s.outerDepth, z = s.floor + l.v;
  final c = switch (l.face) {
    'top' => [l.u, l.v, s.lid],
    'front' => [l.u, 0.0, z],
    'back' => [wo - l.u, dp, z],
    'left' => [0.0, dp - l.u, z],
    _ => [wo, l.u, z],
  };
  // an underscore is a space; a stroke may not be thinner than the printer can do
  return textLines(l.text.replaceAll('_', ' '), c, l.face, l.size,
      raised: l.raised, depth: 0.3);
}

/// A tab: the flat [outline] from [z0] to [z1], its screw hole at [c], countersunk when the tab has a screw head.
void _earLines(StringBuffer b, Ear e, List<Offset> outline, Offset c, double z0,
    double z1) {
  // k: the tab is blended into the wall with a fillet, which makes it much stronger where it breaks first
  b.writeln(
      '+ ext pts=${outline.map((p) => '${_n(p.dx)},${_n(p.dy)}').join('/')} z0=${_n(z0)} z1=${_n(z1)} k=${_n(math.min(3.0, e.thickness))}');
  b.writeln(
      '- cyl c=${_n(c.dx)},${_n(c.dy)},${_n((z0 + z1) / 2)} r=${_n(e.hole / 2)} h=${_n(z1 - z0 + 2)}');
  if (e.head > 0) b.writeln(_sink(c, e.hole, e.head, z1));
}

/// The cone of a countersunk screw head whose top is at [zTop]: [hole] wide at the bottom, [head] wide at the top (90 degrees).
String _sink(Offset c, double hole, double head, double zTop) {
  final cs = (head - hole) / 2;
  final zb = zTop - cs, zt = zTop + 0.5;
  return '- cone c=${_n(c.dx)},${_n(c.dy)},${_n((zb + zt) / 2)} r=${_n(hole / 2)} r2=${_n(hole / 2 + cs + 0.5)} h=${_n(zt - zb)}';
}

/// The outline of a tab inside the box, in the plan: from the inner face of its wall, 1 mm into the wall, [Ear.depth] inward, with a
/// round end. [wall] is the wall thickness.
List<Offset> _insideEarOutline(Ear e, double wo, double dp, double wall) {
  final pts = <(double, double)>[
    (-e.w / 2, -1),
    (e.w / 2, -1),
    (e.w / 2, e.depth - e.w / 2),
    for (var i = 1; i < 12; i++)
      (
        e.w / 2 * math.cos(math.pi * i / 12),
        e.depth - e.w / 2 + e.w / 2 * math.sin(math.pi * i / 12)
      ),
    (-e.w / 2, e.depth - e.w / 2),
  ];
  return [for (final p in pts) _insideAt(e, wo, dp, wall, p.$1, p.$2)];
}

Offset _insideEarHole(Ear e, double wo, double dp, double wall) =>
    _insideAt(e, wo, dp, wall, 0, e.depth - e.w / 2);

/// A point of an inside tab: [a] along the wall, [i] inward from the wall's inner face.
Offset _insideAt(
        Ear e, double wo, double dp, double wall, double a, double i) =>
    switch (e.side) {
      'front' => Offset(e.u + a, wall + i),
      'back' => Offset(wo - e.u + a, dp - wall - i),
      'left' => Offset(wall + i, dp - e.u + a),
      _ => Offset(wo - wall - i, e.u + a),
    };

/// An opening at [a], [b], [z] (its middle), cut along [axis] through [len] mm.
String _hole(Cutout c, double x, double y, double z, String axis, double len) {
  // the opening's sides in the plane it is cut in, as (along X or Y, along Z) for a wall; (X, Y) for the floor and the lid
  final String size;
  if (c.round) {
    return '- cyl c=${_n(x)},${_n(y)},${_n(z)} r=${_n(math.min(c.w, c.h) / 2)} h=${_n(len)} axis=$axis';
  }
  size = switch (axis) {
    'y' => '${_n(c.w)},${_n(len)},${_n(c.h)}',
    'x' => '${_n(len)},${_n(c.w)},${_n(c.h)}',
    _ => '${_n(c.w)},${_n(c.h)},${_n(len)}',
  };
  return '- box c=${_n(x)},${_n(y)},${_n(z)} s=$size';
}

/// The designed box: the base and the lid as meshes (each centred on X/Y, resting on Z = 0). Throws [StateError] when the plan
/// cannot be built.
BoxParts buildBoxDesigned(BoxSpec s, {double? resolution}) {
  final p = s.problems();
  if (p.isNotEmpty) throw StateError(p.first);
  // a layer of lettering is 0.3 mm thick: the grid must be fine enough to hold it
  final r = buildSolid(boxDesignText(s),
      resolution: resolution ?? (s.labels.isEmpty ? 0.3 : 0.2));
  if (r.meshes.length != 2)
    throw StateError(r.problems.isEmpty
        ? 'La boite n\'a pas pu etre construite.'
        : r.problems.first);
  return BoxParts(r.meshes[0], r.meshes[1]);
}

/// Both parts side by side for the preview, whichever way they were built.
GearMesh boxPreviewOf(BoxParts p, {required bool designed, BoxSpec? spec}) =>
    designed || spec == null
        ? previewOfSolids([p.base, p.lid])
        : boxPreview(p, spec);
