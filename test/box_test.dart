import 'dart:math' as math;

import 'package:caliper_app/models/box.dart';
import 'package:caliper_app/models/gear.dart' show GearMesh;
import 'package:flutter_test/flutter_test.dart';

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

bool _hasVertex(GearMesh m, double x, double y, double z) {
  for (var i = 0; i < m.tris.length; i += 3) {
    if ((m.tris[i] - x).abs() < 1e-3 &&
        (m.tris[i + 1] - y).abs() < 1e-3 &&
        (m.tris[i + 2] - z).abs() < 1e-3) {
      return true;
    }
  }
  return false;
}

const _plain = BoxSpec(width: 60, depth: 40, height: 25, lidScrews: false);

void main() {
  earTests();
  earStringTests();
  boardAndPosts();
  test('a plain box has the volume of its floor and four walls', () {
    final p = buildBox(_plain);
    const wo = 64.0, dp = 44.0;
    final expected = wo * dp * 2 + 2 * wo * 25 * 2 + 2 * (dp - 4) * 25 * 2;
    expect(_volume(p.base), closeTo(expected, 1e-3));
    expect(_volume(p.lid), closeTo(wo * dp * 2.5, 1e-3));
  });

  test('an opening takes away its volume, on every face', () {
    for (final face in ['front', 'back', 'left', 'right']) {
      final s = BoxSpec(
          width: 60,
          depth: 40,
          height: 25,
          lidScrews: false,
          cutouts: [Cutout(face, 20, 10, 8, 4)]);
      final p = buildBox(s);
      final plain = _volume(buildBox(_plain).base);
      expect(plain - _volume(p.base), closeTo(8 * 4 * 2, 1e-3), reason: face);
    }
  });

  test('openings land where the face says, seen from outside', () {
    BoxSpec one(String face) => BoxSpec(
        width: 60,
        depth: 40,
        height: 25,
        lidScrews: false,
        cutouts: [Cutout(face, 20, 10, 8, 4)]);
    const wo = 64.0, dp = 44.0, w = 2.0, fl = 2.0;
    // front: x = u, y on the front wall, z = floor + v
    expect(_hasVertex(buildBox(one('front')).base, 16, 0, fl + 8), isTrue);
    expect(_hasVertex(buildBox(one('front')).base, 24, w, fl + 12), isTrue);
    // back: seen from behind the left edge is at x = wo
    expect(_hasVertex(buildBox(one('back')).base, wo - 24, dp, fl + 8), isTrue);
    expect(_hasVertex(buildBox(one('back')).base, wo - 16, dp - w, fl + 12), isTrue);
    // left: seen from outside the left edge is the back, y = dp - u
    expect(_hasVertex(buildBox(one('left')).base, 0, dp - 24, fl + 8), isTrue);
    expect(_hasVertex(buildBox(one('left')).base, w, dp - 16, fl + 12), isTrue);
    // right: the left edge is the front, y = u
    expect(_hasVertex(buildBox(one('right')).base, wo, 16, fl + 8), isTrue);
    expect(_hasVertex(buildBox(one('right')).base, wo - w, 24, fl + 12), isTrue);
  });

  test('top and bottom openings go through the lid and the floor', () {
    const s = BoxSpec(width: 60, depth: 40, height: 25, lidScrews: false, cutouts: [
      Cutout('top', 30, 20, 10, 10, round: true),
      Cutout('bottom', 30, 20, 10, 6),
    ]);
    final p = buildBox(s);
    final disc = math.pi * 25;
    expect(_volume(buildBox(_plain).lid) - _volume(p.lid), closeTo(disc * 2.5, disc * 2.5 * 0.025));
    expect(_volume(buildBox(_plain).base) - _volume(p.base), closeTo(60 * 2, 1e-3));
  });

  test('lid posts and the lid holes, for each way of fixing the screw', () {
    final plain = _volume(buildBox(_plain).base);
    for (final f in Fixing.values) {
      final s = BoxSpec(width: 60, depth: 40, height: 25, fixing: f);
      final p = buildBox(s);
      expect(_volume(p.base), greaterThan(plain + 4 * 100), reason: '$f');
      expect(_volume(p.lid), lessThan(64 * 44 * 2.5), reason: '$f');
      // four holes of the clearance diameter in the lid
      final lost = 64 * 44 * 2.5 - _volume(p.lid);
      expect(lost, closeTo(4 * math.pi * 1.7 * 1.7 * 2.5, 2.5), reason: '$f');
    }
    // the nut needs a bigger post than the thread-forming screw
    expect(const BoxSpec(width: 60, depth: 40, height: 25, fixing: Fixing.nut).postDia,
        greaterThan(const BoxSpec(width: 60, depth: 40, height: 25).postDia));
  });

  test('a board on standoffs adds four posts at the holes', () {
    const board = Board(
        width: 50,
        depth: 30,
        standoff: 5,
        holes: [BoardHole(3, 3), BoardHole(47, 3), BoardHole(3, 27), BoardHole(47, 27)]);
    final s = const BoxSpec(width: 60, depth: 40, height: 25, lidScrews: false, board: board);
    expect(s.problems(), isEmpty);
    final p = buildBox(s);
    // the board is centred: offset 5 and 5 inside, plus the wall of 2
    expect(_hasVertex(p.base, 2 + 5 + 3 + (2.05 + 3.2) / 2, 2 + 5 + 3, 2 + 5), isTrue);
    expect(_volume(p.base), greaterThan(_volume(buildBox(_plain).base)));
  });

  test('impossible boxes are refused with a reason', () {
    expect(const BoxSpec(width: 5, depth: 40, height: 25).problems(), isNotEmpty);
    expect(const BoxSpec(width: 60, depth: 40, height: 25, wall: 0.5).problems(), isNotEmpty);
    expect(
        const BoxSpec(
            width: 60,
            depth: 40,
            height: 25,
            board: Board(width: 70, depth: 30)).problems(),
        contains('La carte ne rentre pas dans la boite.'));
    expect(
        const BoxSpec(
            width: 60,
            depth: 40,
            height: 25,
            cutouts: [Cutout('front', 5, 10, 20, 4, label: 'USB')]).problems(),
        isNotEmpty);
    expect(
        const BoxSpec(
            width: 60,
            depth: 40,
            height: 25,
            cutouts: [Cutout('moon', 5, 10, 2, 4)]).problems(),
        isNotEmpty);
    expect(() => buildBox(const BoxSpec(width: 5, depth: 5, height: 5)), throwsStateError);
  });

  test('the spec survives being saved', () {
    const s = BoxSpec(
        width: 60,
        depth: 40,
        height: 25,
        screw: ScrewSize.m25,
        fixing: Fixing.insert,
        board: Board(width: 50, depth: 30, holes: [BoardHole(3, 3)]),
        cutouts: [Cutout('front', 20, 10, 8, 4, label: 'USB')]);
    final back = BoxSpec.fromJson(s.toJson());
    expect(back.screw.name, 'M2.5');
    expect(back.fixing, Fixing.insert);
    expect(back.board!.holes.single.x, 3);
    expect(back.cutouts.single.label, 'USB');
    expect(back.toJson(), s.toJson());
  });
}

void boardAndPosts() {
  test('a board that touches a lid post is refused, one that clears it is not', () {
    const touching = BoxSpec(
        width: 60, depth: 40, height: 25, board: Board(width: 50, depth: 30));
    expect(touching.problems().join(' '), contains('plot de vis'));
    const clear = BoxSpec(
        width: 60, depth: 40, height: 25, board: Board(width: 40, depth: 20));
    expect(clear.problems(), isEmpty);
    // without lid screws there are no posts to touch
    const noPosts = BoxSpec(
        width: 60,
        depth: 40,
        height: 25,
        lidScrews: false,
        board: Board(width: 50, depth: 30));
    expect(noPosts.problems(), isEmpty);
  });
}

void earTests() {
  const base = BoxSpec(width: 60, depth: 40, height: 25, lidScrews: false);

  test('a mounting tab adds a flat plate with a hole, on each of the four faces', () {
    final plain = _volume(buildBox(base).base);
    for (final side in ['front', 'back', 'left', 'right']) {
      final s = BoxSpec(
          width: 60, depth: 40, height: 25, lidScrews: false, ears: [Ear(side, 20)]);
      expect(s.problems(), isEmpty, reason: side);
      final added = _volume(buildBox(s).base) - plain;
      // strip 16 x 5 (one millimetre of it inside the wall), round end of radius 8, less the hole of 4.5, 3 mm thick
      const area = 16 * 5 + 3.14159 * 64 / 2 - 3.14159 * 2.25 * 2.25;
      expect(added, closeTo(area * 3, area * 3 * 0.04), reason: side);
    }
  });

  test('the hole of a tab is where the face says, seen from outside', () {
    const wo = 64.0, dp = 44.0;
    BoxSpec one(String side) =>
        BoxSpec(width: 60, depth: 40, height: 25, lidScrews: false, ears: [Ear(side, 20)]);
    // the round end is 12 - 8 = 4 mm out of the wall: the hole is centred there, a vertex of its outline is 2.25 mm to the side
    expect(_hasVertex(buildBox(one('front')).base, 22.25, -4, 0), isTrue);
    expect(_hasVertex(buildBox(one('back')).base, wo - 20 + 2.25, dp + 4, 0), isTrue);
    expect(_hasVertex(buildBox(one('left')).base, -4 + 2.25, dp - 20, 0), isTrue);
    expect(_hasVertex(buildBox(one('right')).base, wo + 4 + 2.25, 20, 0), isTrue);
  });

  test('four tabs, two on each long side, make a wall mount', () {
    final s = BoxSpec(width: 60, depth: 40, height: 25, ears: [
      const Ear('left', 11),
      const Ear('left', 33),
      const Ear('right', 11),
      const Ear('right', 33),
    ]);
    expect(s.problems(), isEmpty);
    expect(buildBox(s).base.count, greaterThan(buildBox(const BoxSpec(width: 60, depth: 40, height: 25)).base.count));
  });

  test('tabs that do not work are refused with the reason', () {
    List<String> p(List<Ear> e) =>
        BoxSpec(width: 60, depth: 40, height: 25, ears: e).problems();
    expect(p([const Ear('top', 20)]), isNotEmpty);
    expect(p([const Ear('front', 3)]).join(' '), contains('bord de la face'));
    expect(p([const Ear('front', 20, w: 4)]).join(' '), contains('entre 8 et 40'));
    expect(p([const Ear('front', 20, hole: 14)]).join(' '), contains('trou'));
    expect(p([const Ear('front', 20, depth: 6)]).join(' '), contains('depasser'));
    expect(p([const Ear('front', 20, thickness: 12)]).join(' '), contains('epaisseur'));
    expect(p([const Ear('front', 20), const Ear('front', 30)]).join(' '), contains('se touchent'));
    expect(p([const Ear('front', 20), const Ear('back', 20)]), isEmpty); // different faces
    expect(p([for (var i = 0; i < 9; i++) Ear('front', 10.0 + i * 0.1)]).join(' '), contains('Trop de pattes'));
  });

  test('tabs are saved with the box', () {
    const s = BoxSpec(width: 60, depth: 40, height: 25, ears: [Ear('left', 11, w: 20, depth: 15, thickness: 4, hole: 5)]);
    final back = BoxSpec.fromJson(s.toJson());
    expect(back.ears.single.side, 'left');
    expect(back.ears.single.w, 20);
    expect(back.ears.single.hole, 5);
    expect(back.toJson(), s.toJson());
    // a box saved before the tabs existed has none
    expect(BoxSpec.fromJson({'width': 60, 'depth': 40, 'height': 25}).ears, isEmpty);
  });
}

void earStringTests() {
  test('the ears can be written as a string by the assistant', () {
    final s = BoxSpec.fromJson({
      'width': 60, 'depth': 40, 'height': 20, 'cutouts': [],
      'ears': 'left 10 16 12 3 4.5; right 30 16 12 3 4.5; nonsense 1',
    });
    expect(s.ears.length, 2);
    expect(s.ears.first.side, 'left');
    expect(s.ears.last.u, 30);
    expect(BoxSpec.fromJson({'width': 60, 'depth': 40, 'height': 20, 'cutouts': [], 'ears': ''}).ears, isEmpty);
  });
}
