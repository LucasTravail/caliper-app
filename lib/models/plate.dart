import 'dart:math' as math;
import 'dart:ui' show Offset;

import '../dxf/dxf.dart';
import 'plate_mesh.dart';

/// A flat plate seen on a photo: a rectangle (a square is a rectangle) with round holes and slots.
///
/// The photo only gives the *shape*: the real sizes come from the user's measures with the Caliper.
/// Coordinates are normalized to the plate's bounding box: (0,0) top-left, (1,1) bottom-right.
enum HoleKind { circle, slot }

class Hole {
  const Hole(this.kind, this.x0, this.y0, this.x1, this.y1);

  final HoleKind kind;
  final double x0, y0, x1, y1;

  double get cx => (x0 + x1) / 2;
  double get cy => (y0 + y1) / 2;

  /// Width / height of the hole in units of the plate's width (so a circle has the same value for both).
  double wUnits() => x1 - x0;
  double hUnits(double aspect) => (y1 - y0) / aspect;

  /// A round hole centred on ([cx], [cy]) with diameter [d] (as a fraction of the plate's width).
  factory Hole.circleAt(double cx, double cy, double d, double aspect) =>
      Hole.boxAt(HoleKind.circle, cx, cy, d, d, aspect);

  /// A slot centred on ([cx], [cy]); [length] is along the long side (horizontal or vertical), [width] across it.
  factory Hole.slotAt(double cx, double cy, double length, double width,
          bool horizontal, double aspect) =>
      Hole.boxAt(HoleKind.slot, cx, cy, horizontal ? length : width,
          horizontal ? width : length, aspect);

  /// A hole of [sx] x [sy] (units of the plate's width) centred on ([cx], [cy]), kept inside the plate.
  factory Hole.boxAt(HoleKind kind, double cx, double cy, double sx, double sy,
      double aspect) {
    final hx = sx / 2,
        hy = sy * aspect / 2; // half sizes in normalized coordinates
    final x = cx.clamp(hx, 1 - hx).toDouble(),
        y = cy.clamp(hy, 1 - hy).toDouble();
    return Hole(kind, x - hx, y - hy, x + hx, y + hy);
  }

  /// The same hole moved so that its centre is at ([cx], [cy]) (kept inside the plate).
  Hole movedTo(double cx, double cy, double aspect) =>
      Hole.boxAt(kind, cx, cy, wUnits(), hUnits(aspect), aspect);

  factory Hole.fromJson(Map<String, dynamic> j) {
    double v(String k) => ((j[k] as num).toDouble()).clamp(0.0, 1.0);
    final a = v('x0'), b = v('x1'), c = v('y0'), d = v('y1');
    return Hole(
      j['kind'] == 'slot' ? HoleKind.slot : HoleKind.circle,
      a < b ? a : b,
      c < d ? c : d,
      a < b ? b : a,
      c < d ? d : c,
    );
  }
}

class Plate {
  const Plate(
      {required this.aspect,
      required this.holes,
      this.corners = const [0, 0, 0, 0]});

  /// width / height of the plate seen from the front.
  final double aspect;
  final List<Hole> holes;

  /// Radius of each corner as a fraction of the plate's width, in the order top-left, top-right, bottom-right, bottom-left
  /// (as seen on the photo). 0 = sharp corner; 0.5 = the whole end of the plate is a half circle.
  final List<double> corners;

  static const int maxHoles = 12;

  /// From this fraction of the width a corner is a half-round end: its radius is half the width, nothing to measure.
  static const double fullFraction = 0.42;

  static const List<String> cornerNames = [
    'haut gauche',
    'haut droit',
    'bas droit',
    'bas gauche'
  ];

  bool get hasRoundedCorners => corners.any((c) => c >= 0.01);

  bool isFullCorner(int i) => corners[i] >= fullFraction;

  /// Groups of rounded corners (not the half-round ones) that look the same: each group is measured once.
  List<List<int>> cornerGroups() {
    final small = [
      for (var i = 0; i < 4; i++)
        if (corners[i] >= 0.01 && !isFullCorner(i)) i
    ]..sort((a, b) => corners[a].compareTo(corners[b]));
    final groups = <List<int>>[];
    for (final i in small) {
      if (groups.isNotEmpty &&
          (corners[i] - corners[groups.last.first]).abs() <=
              0.25 * corners[i]) {
        groups.last.add(i);
      } else {
        groups.add([i]);
      }
    }
    for (final g in groups) {
      g.sort();
    }
    return groups..sort((a, b) => a.first.compareTo(b.first));
  }

  /// The same plate with other corners.
  Plate withCorners(List<double> c) =>
      Plate(aspect: aspect, holes: holes, corners: List.of(c));

  /// The same plate with other holes.
  Plate withHoles(List<Hole> h) =>
      Plate(aspect: aspect, holes: List.of(h), corners: corners);

  /// The same plate with other proportions: the holes keep their size (relative to the plate's width) and their centre.
  Plate withAspect(double a) => Plate(aspect: a, corners: corners, holes: [
        for (final h in holes)
          Hole.boxAt(h.kind, h.cx, h.cy, h.wUnits(), h.hUnits(aspect), a)
      ]);

  /// Parses the answer of the vision model; throws [FormatException] if the plate is not usable.
  factory Plate.fromJson(Map<String, dynamic> j) {
    if (j['plate_found'] != true) {
      throw const FormatException('Aucune plaque reconnue sur la photo.');
    }
    if (j['outline'] != 'rectangle') {
      throw const FormatException(
          'Pour l\'instant seules les plaques rectangulaires ou carrees sont gerees.');
    }
    final aspect = (j['aspect_ratio'] as num).toDouble();
    if (!(aspect > 0.1 && aspect < 10))
      throw const FormatException('Proportions de la plaque incoherentes.');
    final holes = [
      for (final h in (j['holes'] as List))
        Hole.fromJson(h as Map<String, dynamic>)
    ];
    // corner radii: missing or absurd values mean a sharp corner; at most half the width
    final cr = (j['corner_radii'] as Map?) ?? const {};
    double corner(String k) =>
        ((cr[k] as num?)?.toDouble() ?? 0).clamp(0.0, 0.5);
    return Plate(
      aspect: aspect,
      holes: holes.take(maxHoles).toList(),
      corners: [
        corner('top_left'),
        corner('top_right'),
        corner('bottom_right'),
        corner('bottom_left')
      ],
    );
  }

  /// A square plate with one round hole, to try the app without a photo or an API key.
  static const Plate demo = Plate(
      aspect: 1.0, holes: [Hole(HoleKind.circle, 0.25, 0.30, 0.55, 0.60)]);

  /// A tab with a half-round end, small rounded corners at the top, 4 holes and a long slot: what the AI read on a real photo.
  static const Plate demoEye = Plate(
    aspect: 0.37,
    corners: [0.08, 0.08, 0.5, 0.5],
    holes: [
      Hole(HoleKind.circle, 0.16, 0.05, 0.33, 0.10),
      Hole(HoleKind.circle, 0.67, 0.05, 0.84, 0.10),
      Hole(HoleKind.circle, 0.16, 0.17, 0.33, 0.23),
      Hole(HoleKind.circle, 0.67, 0.17, 0.84, 0.23),
      Hole(HoleKind.slot, 0.19, 0.49, 0.82, 0.93),
    ],
  );

  /// A plate with 4 identical holes in the corners (a flange), to try the "identical holes" option.
  static const Plate demoFour = Plate(aspect: 1.2, holes: [
    Hole(HoleKind.circle, 0.10, 0.12, 0.22, 0.12 + 0.12 * 1.2),
    Hole(HoleKind.circle, 0.78, 0.12, 0.90, 0.12 + 0.12 * 1.2),
    Hole(HoleKind.circle, 0.10, 0.88 - 0.12 * 1.2, 0.22, 0.88),
    Hole(HoleKind.circle, 0.78, 0.88 - 0.12 * 1.2, 0.90, 0.88),
  ]);

  /// For keeping the plate in the library (the shape the AI found, possibly edited by the user).
  Map<String, dynamic> toStored() => {
        'aspect': aspect,
        'corners': corners,
        'holes': [
          for (final h in holes)
            {
              'kind': h.kind == HoleKind.slot ? 'slot' : 'circle',
              'x0': h.x0,
              'y0': h.y0,
              'x1': h.x1,
              'y1': h.y1,
            }
        ],
      };

  factory Plate.fromStored(Map<String, dynamic> j) => Plate(
        aspect: (j['aspect'] as num).toDouble(),
        // plates saved before the corners existed have sharp corners
        corners: j['corners'] is List && (j['corners'] as List).length == 4
            ? [for (final c in (j['corners'] as List)) (c as num).toDouble()]
            : const [0, 0, 0, 0],
        holes: [
          for (final h in (j['holes'] as List))
            Hole.fromJson(h as Map<String, dynamic>)
        ],
      );

  /// True if the hole is wider than tall once the plate's proportions are taken into account.
  bool horizontal(Hole h) => (h.x1 - h.x0) >= (h.y1 - h.y0) / aspect;

  /// Groups (of 2 or more hole indices) of holes with the same kind and the same size (to 12 %): "mêmes diametres". The
  /// positions can be anything. Only a suggestion.
  List<List<int>> sizeGroups() {
    bool close(double a, double b) => (a - b).abs() <= 0.12 * math.max(a, b);
    bool same(Hole a, Hole b) {
      if (a.kind != b.kind || horizontal(a) != horizontal(b)) return false;
      return close(a.wUnits(), b.wUnits()) &&
          close(a.hUnits(aspect), b.hUnits(aspect));
    }

    final used = <int>{};
    final groups = <List<int>>[];
    for (var i = 0; i < holes.length; i++) {
      if (used.contains(i)) continue;
      final g = [i];
      for (var j = i + 1; j < holes.length; j++) {
        if (!used.contains(j) && same(holes[i], holes[j])) g.add(j);
      }
      if (g.length > 1) {
        used.addAll(g);
        groups.add(g);
      }
    }
    return groups;
  }

  /// Groups (of 2 or more hole indices) of holes that look identical: same kind, same size and the same distance to the
  /// nearest sides, like the 4 holes of a flange. Only a suggestion: the user decides whether to measure them once.
  List<List<int>> similarGroups() {
    bool close(double a, double b, double tol) => (a - b).abs() <= tol;
    bool similar(Hole a, Hole b) {
      if (a.kind != b.kind || horizontal(a) != horizontal(b)) return false;
      final wa = a.x1 - a.x0, wb = b.x1 - b.x0;
      final ha = (a.y1 - a.y0) / aspect, hb = (b.y1 - b.y0) / aspect;
      if (!close(wa, wb, 0.12 * math.max(wa, wb)) ||
          !close(ha, hb, 0.12 * math.max(ha, hb))) return false;
      double side(double c) =>
          math.min(c, 1 - c); // distance of the centre to the nearest side
      return close(side(a.cx), side(b.cx), 0.04) &&
          close(side(a.cy), side(b.cy), 0.04);
    }

    final used = <int>{};
    final groups = <List<int>>[];
    for (var i = 0; i < holes.length; i++) {
      if (used.contains(i)) continue;
      final g = [i];
      for (var j = i + 1; j < holes.length; j++) {
        if (!used.contains(j) && similar(holes[i], holes[j])) g.add(j);
      }
      if (g.length > 1) {
        used.addAll(g);
        groups.add(g);
      }
    }
    return groups;
  }
}

/// [v] rounded to the nearest multiple of [step] (step 0 = unchanged), without float noise.
double roundTo(double v, double step) => step <= 0
    ? v
    : double.parse(((v / step).round() * step).toStringAsFixed(4));

enum MeasureKind {
  plateWidth,
  plateHeight,
  diameter,
  slotLength,
  slotWidth,
  edgeX,
  edgeY,

  /// Radius of rounded corners: measured from the side of the plate to where the arc ends (that length is the radius).
  cornerRadius,

  /// Thickness of the plate: only asked when the user also wants the 3D part. It has no arrow on the sketch.
  thickness
}

/// One thing the user has to measure with the Caliper, named by a letter (A, B, C...).
class MeasureItem {
  const MeasureItem({
    required this.letter,
    required this.kind,
    required this.hole,
    required this.title,
    required this.how,
    required this.from,
    required this.to,
    this.corners = const [],
  });

  /// For a corner radius: the corners concerned (0 top-left, 1 top-right, 2 bottom-right, 3 bottom-left).
  final List<int> corners;

  final String letter;
  final MeasureKind kind;

  /// Index of the hole concerned, -1 for the outline.
  final int hole;
  final String title;
  final String how;

  /// The dimension arrow, in the normalized plate coordinates (may lie just outside 0..1).
  final Offset from, to;
}

/// What to measure for a [Plate], and how to turn the measures into a drawing.
class PlatePlan {
  PlatePlan._(
      this.plate, this.items, this.source, this.groups, this.sizeSource);

  final Plate plate;
  final List<MeasureItem> items;

  /// hole index -> the hole whose SIZE it copies (same diameter / same slot), its position still being measured.
  final Map<int, int> sizeSource;

  /// hole index -> the hole whose measures it copies (only for holes the user declared identical).
  final Map<int, int> source;

  /// The groups of identical holes the user chose to measure only once.
  final List<List<int>> groups;

  /// "des coins du haut", "du coin bas gauche"... for the title of a corner radius measure.
  static String _cornerLabel(List<int> g) {
    if (g.length == 1) return 'du coin ${Plate.cornerNames[g.first]}';
    final s = g.toSet();
    if (s.length == 4) return 'des 4 coins';
    if (s.containsAll({0, 1})) return 'des coins du haut';
    if (s.containsAll({2, 3})) return 'des coins du bas';
    if (s.containsAll({0, 3})) return 'des coins de gauche';
    if (s.containsAll({1, 2})) return 'des coins de droite';
    return 'des coins ${g.map((i) => Plate.cornerNames[i]).join(', ')}';
  }

  /// A, B ... Z, then AA, AB ... (a plate with many holes).
  static String _letter(int i) {
    const a = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ';
    return i < 26 ? a[i] : '${a[i ~/ 26 - 1]}${a[i % 26]}';
  }

  /// [sameGroups] = indices (in [Plate.similarGroups]) of the groups to measure only once: the other holes of such a group
  /// get the same size and the same distances to their nearest sides. By default every hole is measured.
  factory PlatePlan.of(Plate plate,
      {Set<int> sameGroups = const {},
      Set<int> sizeGroups = const {},
      bool withThickness = false}) {
    final all = plate.similarGroups();
    final source = <int, int>{};
    final sizeSource = <int, int>{};
    final sizeAll = plate.sizeGroups();
    for (final g in sizeGroups) {
      if (g < 0 || g >= sizeAll.length) continue;
      for (final k in sizeAll[g].skip(1)) {
        sizeSource[k] = sizeAll[g].first;
      }
    }
    final selected = <List<int>>[];
    for (final g in sameGroups) {
      if (g < 0 || g >= all.length) continue;
      selected.add(all[g]);
      for (final k in all[g].skip(1)) {
        source[k] = all[g].first;
      }
    }
    final items = <MeasureItem>[];
    void add(MeasureKind k, int hole, String title, String how, Offset from,
        Offset to,
        {List<int> corners = const []}) {
      items.add(MeasureItem(
          letter: _letter(items.length),
          kind: k,
          hole: hole,
          title: title,
          how: how,
          from: from,
          to: to,
          corners: corners));
    }

    add(
      MeasureKind.plateWidth,
      -1,
      'Largeur de la plaque',
      'Serrez la plaque entre les grands becs, dans le sens de la largeur du dessin.',
      const Offset(0, -0.1),
      const Offset(1, -0.1),
    );
    add(
      MeasureKind.plateHeight,
      -1,
      'Hauteur de la plaque',
      'Serrez la plaque entre les grands becs, dans le sens de la hauteur du dessin.',
      const Offset(-0.1, 0),
      const Offset(-0.1, 1),
    );
    // rounded corners: the half-round ends need nothing (radius = half the width); each group of similar small ones is measured once
    for (final g in plate.cornerGroups()) {
      final c = g.first, f = plate.corners[c];
      final top = c < 2, left = c == 0 || c == 3;
      final y = top ? -0.05 : 1.05;
      add(
        MeasureKind.cornerRadius,
        -1,
        'Rayon ' + _cornerLabel(g),
        'Du bord de la plaque jusqu\'a l\'endroit ou l\'arrondi s\'arrete : un bec contre le cote de la plaque, l\'autre la ou le bord '
        'redevient droit. Cette longueur est le rayon.',
        left ? Offset(0, y) : Offset(1 - f, y),
        left ? Offset(f, y) : Offset(1, y),
        corners: g,
      );
    }
    for (var i = 0; i < plate.holes.length; i++) {
      final h = plate.holes[i];
      final copiesAll = source.containsKey(
          i); // same size and same distances to the sides as another hole
      final copiesSize = copiesAll || sizeSource.containsKey(i);
      if (copiesAll && copiesSize) continue;
      final twins = selected.where((g) => g.first == i).toList();
      final tag = twins.isNotEmpty
          ? ' (trous ${twins.first.map((k) => k + 1).join(', ')} : tous identiques)'
          : (plate.holes.length > 1 ? ' (trou ${i + 1})' : '');
      final horizontal = plate.horizontal(h);
      if (copiesSize) {
        // the size comes from another hole: only the position is measured
      } else if (h.kind == HoleKind.circle) {
        add(
          MeasureKind.diameter,
          i,
          'Diametre du trou$tag',
          'Utilisez les petits becs du haut dans le trou, ecartez-les jusqu\'a toucher les bords opposes.',
          Offset(h.x0, h.cy),
          Offset(h.x1, h.cy),
        );
      } else {
        add(
          MeasureKind.slotLength,
          i,
          'Longueur de l\'oblong$tag',
          'Becs interieurs, dans le sens le plus long de l\'oblong, bord a bord.',
          horizontal ? Offset(h.x0, h.cy) : Offset(h.cx, h.y0),
          horizontal ? Offset(h.x1, h.cy) : Offset(h.cx, h.y1),
        );
        add(
          MeasureKind.slotWidth,
          i,
          'Largeur de l\'oblong$tag',
          'Becs interieurs, dans le sens le plus court de l\'oblong, bord a bord.',
          horizontal ? Offset(h.cx, h.y0) : Offset(h.x0, h.cy),
          horizontal ? Offset(h.cx, h.y1) : Offset(h.x1, h.cy),
        );
      }
      if (copiesAll) continue;
      final left = h.cx < 0.5;
      final top = h.cy < 0.5;
      add(
        MeasureKind.edgeX,
        i,
        'Bande de matiere ${left ? 'a gauche' : 'a droite'} du trou$tag',
        'Du bord ${left ? 'gauche' : 'droit'} de la plaque jusqu\'au bord du trou le plus proche : un bec sur le bord de la plaque, '
            'l\'autre dans le trou contre son bord. C\'est l\'epaisseur de matiere entre les deux.',
        left ? Offset(0, h.cy) : Offset(h.x1, h.cy),
        left ? Offset(h.x0, h.cy) : const Offset(1, 0) + Offset(0, h.cy),
      );
      add(
        MeasureKind.edgeY,
        i,
        'Bande de matiere ${top ? 'en haut' : 'en bas'} du trou$tag',
        'Du bord ${top ? 'haut' : 'bas'} de la plaque jusqu\'au bord du trou le plus proche, meme methode : '
            'un bec sur le bord de la plaque, l\'autre dans le trou.',
        top ? Offset(h.cx, 0) : Offset(h.cx, h.y1),
        top ? Offset(h.cx, h.y0) : Offset(h.cx, 1),
      );
    }
    if (withThickness) {
      add(
        MeasureKind.thickness,
        -1,
        'Epaisseur de la plaque',
        'Posez la plaque sur sa tranche et serrez-la entre les grands becs, sur l\'epaisseur de la tole.',
        Offset.zero,
        Offset.zero,
      );
    }
    return PlatePlan._(plate, items, source, selected, sizeSource);
  }

  /// The thickness measured (mm), or null if it was not asked.
  double? thickness(Map<String, double> v) {
    for (final it in items) {
      if (it.kind == MeasureKind.thickness) return v[it.letter];
    }
    return null;
  }

  /// The outline of every hole as a closed polygon, in mm (origin bottom-left), for the 3D part. Holes whose measures are
  /// missing are left out.
  List<List<Offset>> holePolygons(Map<String, double> v) {
    final w = v['A'], h = v['B'];
    if (w == null || h == null) return const [];
    final out = <List<Offset>>[];
    for (var i = 0; i < plate.holes.length; i++) {
      final r = _holeRect(i, v, w, h);
      if (r == null) continue;
      final (x0, y0, x1, y1) = r;
      final cx = (x0 + x1) / 2, cy = (y0 + y1) / 2, sx = x1 - x0, sy = y1 - y0;
      if (plate.holes[i].kind == HoleKind.circle) {
        out.add(circlePolygon(cx, cy, sx / 2));
      } else if (sx >= sy) {
        final half = (sx - sy) / 2;
        out.add(
            slotPolygon(Offset(cx - half, cy), Offset(cx + half, cy), sy / 2));
      } else {
        final half = (sy - sx) / 2;
        out.add(
            slotPolygon(Offset(cx, cy - half), Offset(cx, cy + half), sx / 2));
      }
    }
    return out;
  }

  /// Problems in the measures that make the drawing impossible (hole outside the plate...), empty if all is fine.
  List<String> check(Map<String, double> v) {
    final out = <String>[];
    final w = v['A'], h = v['B'];
    if (w == null || h == null || w <= 0 || h <= 0)
      return ['Il manque la largeur (A) ou la hauteur (B) de la plaque.'];
    for (final it in items) {
      if (it.kind == MeasureKind.cornerRadius && v[it.letter] == null) {
        out.add('Il manque le rayon ${_cornerLabel(it.corners)}.');
      }
    }
    final rr = radii(v);
    if (rr[0] + rr[1] > w + 0.01 ||
        rr[3] + rr[2] > w + 0.01 ||
        rr[0] + rr[3] > h + 0.01 ||
        rr[1] + rr[2] > h + 0.01) {
      out.add(
          'Un arrondi est trop grand pour la plaque : reverifiez les rayons.');
    }
    for (var i = 0; i < plate.holes.length; i++) {
      final r = _holeRect(i, v, w, h);
      if (r == null) {
        out.add('Il manque des mesures pour le trou ${i + 1}.');
        continue;
      }
      if (r.$1 < -0.01 || r.$2 < -0.01 || r.$3 > w + 0.01 || r.$4 > h + 0.01) {
        out.add('Le trou ${i + 1} sort de la plaque : reverifiez ses mesures.');
      }
    }
    return out;
  }

  /// Holes the user measured one by one that turn out to sit at (nearly) the same distance from the same side of the plate:
  /// "ces trous sont alignes". Only a notice at the end, so the user can set them to one common value. Holes declared
  /// identical (their position was copied) and measures further apart than [tol] mm are left out.
  List<HoleAlignment> alignments(Map<String, double> v, {double tol = 0.3}) {
    // (axis, side) -> entries (hole index, letter, value)
    final buckets = <(MeasureKind, bool), List<(int, String, double)>>{};
    for (final it in items) {
      if (it.hole < 0 || source.containsKey(it.hole)) continue;
      if (it.kind != MeasureKind.edgeX && it.kind != MeasureKind.edgeY)
        continue;
      final val = v[it.letter];
      if (val == null) continue;
      final h = plate.holes[it.hole];
      final near = it.kind == MeasureKind.edgeX ? h.cx < 0.5 : h.cy < 0.5;
      buckets.putIfAbsent(
          (it.kind, near), () => []).add((it.hole, it.letter, val));
    }
    final out = <HoleAlignment>[];
    buckets.forEach((key, list) {
      list.sort((a, b) => a.$3.compareTo(b.$3));
      var start = 0;
      for (var i = 1; i <= list.length; i++) {
        if (i < list.length && list[i].$3 - list[i - 1].$3 <= tol) continue;
        final run = list.sublist(start, i);
        start = i;
        if (run.length < 2) continue;
        final spread =
            run.last.$3 - run.first.$3; // run is sorted by value here
        run.sort((a, b) => a.$1.compareTo(b.$1));
        out.add(HoleAlignment(
          holes: [for (final e in run) e.$1],
          letters: [for (final e in run) e.$2],
          vertical: key.$1 == MeasureKind.edgeX,
          nearFirstSide: key.$2,
          mean: run.fold<double>(0, (a, e) => a + e.$3) / run.length,
          spread: spread,
        ));
      }
    });
    out.sort((a, b) => a.holes.first.compareTo(b.holes.first));
    return out;
  }

  /// (x0, y0, x1, y1) of a hole in mm (origin bottom-left), or null if a measure is missing.
  (double, double, double, double)? _holeRect(
      int i, Map<String, double> v, double w, double h) {
    final hole = plate.holes[i];
    final src = source[i] ??
        i; // position: a hole declared identical to another one reuses its distances
    final sizeSrc =
        sizeSource[i] ?? src; // size: or only its diameter / slot sizes
    double? get(MeasureKind k, [int? from]) {
      for (final it in items) {
        if (it.hole == (from ?? src) && it.kind == k) return v[it.letter];
      }
      return null;
    }

    final dx = hole.kind == HoleKind.circle
        ? get(MeasureKind.diameter, sizeSrc)
        : null;
    double? sx, sy;
    if (hole.kind == HoleKind.circle) {
      sx = sy = dx;
    } else {
      final len = get(MeasureKind.slotLength, sizeSrc),
          wid = get(MeasureKind.slotWidth, sizeSrc);
      final horizontal = plate.horizontal(hole);
      sx = horizontal ? len : wid;
      sy = horizontal ? wid : len;
    }
    final ex = get(MeasureKind.edgeX), ey = get(MeasureKind.edgeY);
    if (sx == null || sy == null || ex == null || ey == null) return null;
    final left = hole.cx < 0.5;
    final top = hole.cy < 0.5;
    final x0 = left ? ex : w - ex - sx;
    final yTop =
        top ? ey : h - ey - sy; // distance from the top edge to the hole's top
    final y0 = h - yTop - sy;
    return (x0, y0, x0 + sx, y0 + sy);
  }

  /// The radius of each corner in mm, in the order top-left, top-right, bottom-right, bottom-left: half the narrow side for a
  /// half-round end (nothing was measured), the measured value for the other rounded corners, 0 for a sharp corner.
  List<double> radii(Map<String, double> v) {
    final w = v['A'] ?? 0, h = v['B'] ?? 0;
    final r = List<double>.filled(4, 0);
    for (var i = 0; i < 4; i++) {
      if (plate.isFullCorner(i)) r[i] = math.min(w, h) / 2;
    }
    for (final it in items) {
      final val = v[it.letter];
      if (it.kind != MeasureKind.cornerRadius || val == null) continue;
      for (final c in it.corners) {
        r[c] = val;
      }
    }
    return r;
  }

  /// The outline of the plate as a closed polygon (counter-clockwise, mm, origin bottom-left), for the 3D part.
  List<Offset> outlinePolygon(Map<String, double> v) =>
      roundedOutline(v['A'] ?? 0, v['B'] ?? 0, radii(v));

  /// The outline as lines and arcs: a rectangle whose corners [r] (top-left, top-right, bottom-right, bottom-left) are rounded.
  static List<DxfEntity> _outlineEntities(double w, double h, List<double> r) {
    final tl = r[0], tr = r[1], br = r[2], bl = r[3];
    final out = <DxfEntity>[];
    void line(double x1, double y1, double x2, double y2) {
      if ((x2 - x1).abs() + (y2 - y1).abs() > 1e-6)
        out.add(DxfLine(x1, y1, x2, y2));
    }

    line(bl, 0, w - br, 0);
    line(w, br, w, h - tr);
    line(w - tr, h, tl, h);
    line(0, h - tl, 0, bl);
    if (br > 1e-6) out.add(DxfArc(w - br, br, br, 270, 360));
    if (tr > 1e-6) out.add(DxfArc(w - tr, h - tr, tr, 0, 90));
    if (tl > 1e-6) out.add(DxfArc(tl, h - tl, tl, 90, 180));
    if (bl > 1e-6) out.add(DxfArc(bl, bl, bl, 180, 270));
    return out;
  }

  /// The drawing for the given measures (letter -> mm): outline, holes and slots.
  List<DxfEntity> build(Map<String, double> v) {
    final w = v['A']!, h = v['B']!;
    final out = _outlineEntities(w, h, radii(v));
    for (var i = 0; i < plate.holes.length; i++) {
      final r = _holeRect(i, v, w, h);
      if (r == null) continue;
      final (x0, y0, x1, y1) = r;
      final cx = (x0 + x1) / 2, cy = (y0 + y1) / 2;
      final sx = x1 - x0, sy = y1 - y0;
      if (plate.holes[i].kind == HoleKind.circle) {
        out.add(DxfCircle(cx, cy, sx / 2));
      } else if (sx >= sy) {
        final rr = sy / 2, half = (sx - sy) / 2; // straight part, horizontal
        out
          ..add(DxfLine(cx - half, cy + rr, cx + half, cy + rr))
          ..add(DxfLine(cx - half, cy - rr, cx + half, cy - rr))
          ..add(DxfArc(cx + half, cy, rr, 270, 90))
          ..add(DxfArc(cx - half, cy, rr, 90, 270));
      } else {
        final rr = sx / 2, half = (sy - sx) / 2; // straight part, vertical
        out
          ..add(DxfLine(cx + rr, cy - half, cx + rr, cy + half))
          ..add(DxfLine(cx - rr, cy - half, cx - rr, cy + half))
          ..add(DxfArc(cx, cy + half, rr, 0, 180))
          ..add(DxfArc(cx, cy - half, rr, 180, 360));
      }
    }
    return out;
  }
}

/// Several holes at (nearly) the same distance from one side of the plate, found among the measures ([PlatePlan.alignments]).
class HoleAlignment {
  const HoleAlignment({
    required this.holes,
    required this.letters,
    required this.vertical,
    required this.nearFirstSide,
    required this.mean,
    required this.spread,
  });

  /// Indices of the holes, and the letters of their measure of the distance to that side.
  final List<int> holes;
  final List<String> letters;

  /// True: same distance to the left / right side (the holes are on a vertical line). False: to the top / bottom side.
  final bool vertical;

  /// True for the left (or top) side, false for the right (or bottom) one.
  final bool nearFirstSide;

  /// The mean of the measures (mm) and the gap between the smallest and the largest one.
  final double mean;
  final double spread;

  String get side => vertical
      ? (nearFirstSide ? 'du bord gauche' : 'du bord droit')
      : (nearFirstSide ? 'du bord haut' : 'du bord bas');

  /// "Les trous 1, 2 et 3 sont a la meme distance du bord gauche (12,40 mm) : ils sont alignes en hauteur."
  String message() {
    final n = holes.map((k) => k + 1).toList();
    final list = n.length == 2
        ? '${n[0]} et ${n[1]}'
        : '${n.sublist(0, n.length - 1).join(', ')} et ${n.last}';
    final m = mean.toStringAsFixed(2).replaceAll('.', ',');
    final line = vertical
        ? 'sur une meme ligne verticale'
        : 'sur une meme ligne horizontale';
    return 'Les trous $list sont a la meme distance $side ($m mm) : ils sont $line.';
  }
}
