import 'dart:math' as math;

import 'package:caliper_app/dxf/dxf.dart';
import 'package:caliper_app/models/gear.dart' show GearMesh;
import 'package:caliper_app/models/plate.dart';
import 'package:caliper_app/models/plate_library.dart';
import 'package:caliper_app/models/plate_mesh.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A plate like a tab with a hanging eye: small rounded corners at the top, a half-round end at the bottom, four holes at the
/// top and one long slot in the lower half (what the AI saw on the real photo).
const _eye = Plate(
  aspect: 0.35,
  corners: [0.08, 0.08, 0.5, 0.5],
  holes: [
    Hole(HoleKind.circle, 0.155, 0.052, 0.335, 0.052 + 0.18 * 0.35),
    Hole(HoleKind.circle, 0.665, 0.052, 0.845, 0.052 + 0.18 * 0.35),
    Hole(HoleKind.circle, 0.155, 0.188, 0.335, 0.188 + 0.18 * 0.35),
    Hole(HoleKind.circle, 0.665, 0.188, 0.845, 0.188 + 0.18 * 0.35),
    Hole(HoleKind.slot, 0.18, 0.514, 0.83, 0.93),
  ],
);

bool _closed(GearMesh m) {
  String key(int i) {
    String r(double x) => (x * 1e4).round().toString();
    return '${r(m.tris[i])},${r(m.tris[i + 1])},${r(m.tris[i + 2])}';
  }

  final e = <String, int>{};
  for (var t = 0; t < m.count; t++) {
    final k = [key(t * 9), key(t * 9 + 3), key(t * 9 + 6)];
    for (var i = 0; i < 3; i++) {
      final a = k[i], b = k[(i + 1) % 3];
      if (a == b) continue;
      e['$a>$b'] = (e['$a>$b'] ?? 0) + 1;
    }
  }
  for (final en in e.entries) {
    if (en.value != 1) return false;
    final p = en.key.split('>');
    if (e['${p[1]}>${p[0]}'] != 1) return false;
  }
  return true;
}

double _volume(GearMesh m) {
  var v = 0.0;
  for (var t = 0; t < m.count; t++) {
    final k = t * 9, f = m.tris;
    v += (f[k] * (f[k + 4] * f[k + 8] - f[k + 5] * f[k + 7]) -
            f[k + 1] * (f[k + 3] * f[k + 8] - f[k + 5] * f[k + 6]) +
            f[k + 2] * (f[k + 3] * f[k + 7] - f[k + 4] * f[k + 6])) /
        6;
  }
  return v;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('what the AI returns', () {
    Map<String, dynamic> answer(Map<String, dynamic>? corners) => {
          'plate_found': true,
          'outline': 'rectangle',
          'aspect_ratio': 0.35,
          if (corners != null) 'corner_radii': corners,
          'holes': [],
          'notes': '',
        };

    test('the radii of the four corners', () {
      final p = Plate.fromJson(answer({
        'top_left': 0.08,
        'top_right': 0.08,
        'bottom_right': 0.5,
        'bottom_left': 0.5
      }));
      expect(p.corners, [0.08, 0.08, 0.5, 0.5]);
      expect(p.hasRoundedCorners, isTrue);
    });

    test(
        'missing or absurd radii mean sharp corners, never more than half the width',
        () {
      expect(Plate.fromJson(answer(null)).corners, [0, 0, 0, 0]);
      final p = Plate.fromJson(answer({
        'top_left': -3,
        'top_right': 9,
        'bottom_right': 0.2,
        'bottom_left': 0
      }));
      expect(p.corners, [0, 0.5, 0.2, 0]);
    });
  });

  group('what is measured', () {
    test(
        'the half-round end needs nothing; the two small top corners are measured once',
        () {
      expect(_eye.cornerGroups(), [
        [0, 1]
      ]);
      expect(_eye.isFullCorner(2) && _eye.isFullCorner(3), isTrue);
      final plan = PlatePlan.of(_eye);
      final c = plan.items[2];
      expect(c.kind, MeasureKind.cornerRadius);
      expect(c.letter, 'C');
      expect(c.corners, [0, 1]);
      expect(c.title, 'Rayon des coins du haut');
      expect(plan.items.where((i) => i.kind == MeasureKind.cornerRadius).length,
          1);
      expect(
          plan.items.length,
          2 +
              1 +
              4 * 3 +
              4); // A B, the radius, 4 round holes, the slot (length, width, 2 strips)
    });

    test('groups of corners', () {
      expect(
          const Plate(aspect: 1, holes: [], corners: [0.1, 0.1, 0.1, 0.1])
              .cornerGroups(),
          [
            [0, 1, 2, 3]
          ]);
      expect(
          const Plate(aspect: 1, holes: [], corners: [0.05, 0.12, 0.05, 0])
              .cornerGroups(),
          [
            [0, 2],
            [1]
          ]);
      expect(const Plate(aspect: 1, holes: []).cornerGroups(), isEmpty);
      expect(PlatePlan.of(Plate.demo).items.length,
          5); // sharp corners: nothing more to measure
    });
  });

  group('the drawing', () {
    // a 40 x 114 mm plate: top corners 5 mm, half-round bottom (20 mm), radius measured as C
    const v = {'A': 40.0, 'B': 114.0, 'C': 5.0};
    final plan = PlatePlan.of(
        const Plate(aspect: 0.35, corners: [0.12, 0.12, 0.5, 0.5], holes: []));

    test('the radii in mm', () {
      expect(plan.radii(v), [5, 5, 20, 20]);
    });

    test(
        'lines and arcs: four arcs, no bottom line (the half circle takes the whole width)',
        () {
      final e = plan.build(v);
      expect(e.whereType<DxfArc>().length, 4);
      expect(e.whereType<DxfLine>().length, 3); // left, right, top
      final top =
          e.whereType<DxfLine>().firstWhere((l) => l.y1 == 114 && l.y2 == 114);
      expect((top.x1 - top.x2).abs(), closeTo(30, 1e-9)); // 40 - 2 x 5
      final bottomArcs =
          e.whereType<DxfArc>().where((a) => a.cy == 20).toList();
      expect(bottomArcs.length, 2);
      expect(bottomArcs.every((a) => a.r == 20), isTrue);
    });

    test('sharp corners give the same four lines as before', () {
      final e = PlatePlan.of(Plate.demo)
          .build({'A': 100, 'B': 80, 'C': 20, 'D': 15, 'E': 10});
      expect(e.whereType<DxfArc>(), isEmpty);
      expect(e.whereType<DxfLine>().length, 4);
    });

    test('a radius that does not fit the plate is refused', () {
      expect(plan.check(v), isEmpty);
      expect(plan.check({...v, 'C': 25.0}), isNotEmpty); // 25 + 25 > 40 wide
      expect(plan.check({'A': 40.0, 'B': 114.0}),
          isNotEmpty); // the radius was not measured
    });

    test('the outline polygon has the area of the rounded rectangle', () {
      final p = plan.outlinePolygon(v);
      var a = 0.0;
      for (var i = 0; i < p.length; i++) {
        final q = p[(i + 1) % p.length];
        a += p[i].dx * q.dy - q.dx * p[i].dy;
      }
      expect(a, greaterThan(0)); // counter-clockwise
      // each rounded corner takes r2 x (1 - pi/4) off the rectangle
      final exact = 40 * 114 - (4 - math.pi) / 4 * (5 * 5 * 2 + 20 * 20 * 2);
      expect(a / 2, closeTo(exact, exact * 0.01));
    });
  });

  group('3D', () {
    test(
        'a plate with rounded corners and holes is a closed solid of the right volume',
        () {
      final plan = PlatePlan.of(_eye, withThickness: true);
      // A, B, C = radius, then 4 holes x (diameter, strip x, strip y), the slot (length, width, strip x, strip y), thickness
      final v = <String, double>{'A': 40.0, 'B': 114.0, 'C': 5.0};
      var next = 3;
      String letter() => plan.items[next++].letter;
      for (var i = 0; i < 4; i++) {
        v[letter()] = 6.0; // diameter
        v[letter()] = 6.0; // strip to the side
        v[letter()] = i < 2 ? 8.0 : 24.0; // strip to the top
      }
      v[letter()] = 50.0; // slot length
      v[letter()] = 22.0; // slot width
      v[letter()] = 4.0; // strip to the side
      v[letter()] = 6.0; // strip to the bottom
      v[letter()] = 3.0; // thickness
      expect(plan.check(v), isEmpty, reason: plan.check(v).join(' / '));
      final m = buildPlateMesh(40, 114, 3, plan.holePolygons(v),
          outline: plan.outlinePolygon(v));
      expect(_closed(m), isTrue);
      var holes = 0.0;
      for (final h in plan.holePolygons(v)) {
        var a = 0.0;
        for (var i = 0; i < h.length; i++) {
          final q = h[(i + 1) % h.length];
          a += h[i].dx * q.dy - q.dx * h[i].dy;
        }
        holes += a.abs() / 2;
      }
      var o = 0.0;
      final p = plan.outlinePolygon(v);
      for (var i = 0; i < p.length; i++) {
        final q = p[(i + 1) % p.length];
        o += p[i].dx * q.dy - q.dx * p[i].dy;
      }
      expect(_volume(m), closeTo((o / 2 - holes) * 3, 1e-1));
    });

    test('the rounded outline helper: a sharp rectangle stays a rectangle', () {
      expect(roundedOutline(10, 5, [0, 0, 0, 0]).length, 4);
      final half = roundedOutline(20, 50, [0, 0, 10, 10]);
      expect(half.length,
          lessThan(2 * 17 + 3)); // the two arcs meet: no duplicated point
    });
  });

  group('saving', () {
    test(
        'the corners are kept; a plate saved before they existed has sharp corners',
        () async {
      final p = await PlateStore.save(
        name: 'oeil',
        plate: _eye,
        sameGroups: {},
        withThickness: false,
        values: {'A': 40.0, 'B': 114.0, 'C': 5.0},
        roundStep: 0,
      );
      final back = (await PlateStore.load()).single;
      expect(back.plate.corners, [0.08, 0.08, 0.5, 0.5]);
      expect(back.plan.items[2].kind, MeasureKind.cornerRadius);
      expect(p.id, back.id);

      final old = Plate.fromStored({
        'aspect': 1.0,
        'holes': [
          {'kind': 'circle', 'x0': 0.2, 'y0': 0.2, 'x1': 0.4, 'y1': 0.4}
        ]
      });
      expect(old.corners, [0, 0, 0, 0]);
    });
  });
}
