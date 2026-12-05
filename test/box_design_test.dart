import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:caliper_app/models/box.dart';
import 'package:caliper_app/models/gear.dart';

/// Area of the triangles that face straight down (or up) at height [z].
double flatArea(GearMesh m, double z, {required bool down}) {
  var a = 0.0;
  final v = m.tris;
  for (var i = 0; i < m.count; i++) {
    final k = i * 9;
    if ((v[k + 2] - z).abs() > 0.02 || (v[k + 5] - z).abs() > 0.02 || (v[k + 8] - z).abs() > 0.02) continue;
    final ux = v[k + 3] - v[k], uy = v[k + 4] - v[k + 1];
    final wx = v[k + 6] - v[k], wy = v[k + 7] - v[k + 1];
    final nz = ux * wy - uy * wx;
    if ((nz < 0) == down) a += nz.abs() / 2;
  }
  return a;
}

(double, double, double, double) bbox(GearMesh m) {
  var x0 = 1e9, x1 = -1e9, z0 = 1e9, z1 = -1e9;
  for (var i = 0; i < m.tris.length; i += 3) {
    x0 = math.min(x0, m.tris[i]);
    x1 = math.max(x1, m.tris[i]);
    z0 = math.min(z0, m.tris[i + 2]);
    z1 = math.max(z1, m.tris[i + 2]);
  }
  return (x0, x1, z0, z1);
}

void main() {
  BoxSpec spec({double corner = 3, Head head = Head.visible, double lid = 2.5}) => BoxSpec(
        width: 40,
        depth: 66,
        height: 20,
        corner: corner,
        head: head,
        lid: lid,
        board: const Board(width: 28, depth: 54.4, standoff: 4, holes: [BoardHole(3.85, 3.85), BoardHole(24, 50)]),
        cutouts: const [Cutout('front', 22, 7, 8.6, 3.8, label: 'USB')],
      );

  test('rounded box: the underside is flat with only the corners cut, the parts have their size', () {
    final s = spec();
    final p = buildBoxDesigned(s);
    final (x0, x1, z0, z1) = bbox(p.base);
    expect(x1 - x0, closeTo(s.outerWidth, 0.6));
    expect(z0, closeTo(0, 0.05));
    expect(z1, closeTo(22, 0.3));
    // the underside is a full rounded rectangle: the corners are rounded, but the flat is whole (no rounded edge under it)
    final expected = s.outerWidth * s.outerDepth - (4 - math.pi) * 9;
    expect(flatArea(p.base, 0, down: true), closeTo(expected, expected * 0.04));
    final (_, _, lz0, lz1) = bbox(p.lid);
    expect(lz1 - lz0, closeTo(2.5, 0.1));
    expect(flatArea(p.lid, 0, down: true), greaterThan(expected * 0.9));
  });

  test('square corners when corner is 0', () {
    final s = spec(corner: 0);
    final p = buildBoxDesigned(s);
    final full = s.outerWidth * s.outerDepth;
    expect(flatArea(p.base, 0, down: true), closeTo(full, full * 0.03));
  });

  test('screw heads sunk in the lid take material away', () {
    final plain = flatArea(buildBoxDesigned(spec()).lid, 2.5, down: false);
    final sunk = flatArea(buildBoxDesigned(spec(head: Head.counterbore, lid: 4)).lid, 4, down: false);
    final cone = flatArea(buildBoxDesigned(spec(head: Head.countersunk)).lid, 2.5, down: false);
    // the outer face of a lid with recesses has less flat area at full height than a lid with only small holes
    expect(sunk, lessThan(plain));
    expect(cone, lessThan(plain));
  });

  test('a lid too thin for the heads is refused', () {
    expect(spec(head: Head.counterbore, lid: 2.5).problems().any((e) => e.contains('couvercle')), isTrue);
  });

  group('tabs', () {
    BoxSpec withEars(List<Ear> ears) => BoxSpec(
          width: 40,
          depth: 66,
          height: 20,
          corner: 3,
          ears: ears,
          board: const Board(width: 28, depth: 54.4, standoff: 4, holes: [BoardHole(3.85, 3.85)]),
        );

    test('the compact text gives head, inside and lid', () {
      final s = BoxSpec.fromJson({
        'width': 40, 'depth': 66, 'height': 20,
        'ears': 'left 25 14 12 4 4 8; right 30 14 8 4 4 8 in; front 20 14 12 4 4 8 lid',
      });
      expect(s.ears.length, 3);
      expect(s.ears[0].head, 8);
      expect(s.ears[0].inside, isFalse);
      expect(s.ears[1].inside, isTrue);
      expect(s.ears[2].onLid, isTrue);
      expect(s.needsDesign, isTrue);
    });

    test('a countersunk tab out of the box is built, with a cone in it', () {
      final plain = buildBoxDesigned(withEars(const [Ear('left', 33, w: 14, depth: 12, thickness: 4, hole: 4)]));
      final sunk = buildBoxDesigned(withEars(const [Ear('left', 33, w: 14, depth: 12, thickness: 4, hole: 4, head: 8)]));
      // the flat top of the tab (z = 4) is smaller with a countersink
      expect(flatArea(sunk.base, 4, down: false), lessThan(flatArea(plain.base, 4, down: false)));
      expect(bbox(sunk.base).$1, lessThan(-8)); // it sticks out on the left
    });

    test('an inside tab stays inside the box, a lid tab is on the lid', () {
      final p = buildBoxDesigned(withEars(const [Ear('front', 22, w: 14, depth: 10, thickness: 3, hole: 3, head: 6.5, inside: true)]));
      final s = withEars(const []);
      expect(bbox(p.base).$2 - bbox(p.base).$1, closeTo(s.outerWidth, 0.6));
      final lid = buildBoxDesigned(withEars(const [Ear('left', 33, w: 14, depth: 12, thickness: 3, hole: 4, onLid: true)]));
      // meshes are centred: the lid is wider than the box with its tab, and the base is not
      expect(bbox(lid.lid).$2 - bbox(lid.lid).$1, greaterThan(s.outerWidth + 8));
      expect(bbox(lid.base).$2 - bbox(lid.base).$1, closeTo(s.outerWidth, 0.6));
    });

    test('too thin for the countersink is said', () {
      final s = withEars(const [Ear('left', 33, w: 14, depth: 12, thickness: 2, hole: 4, head: 9)]);
      expect(s.problems().any((e) => e.contains('epaisseur')), isTrue);
    });
  });
}
