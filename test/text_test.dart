import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:caliper_app/models/box.dart';
import 'package:caliper_app/models/solid.dart';
import 'package:caliper_app/models/text_strokes.dart';

void main() {
  moreTests();
  test('every letter, digit and sign of the font has strokes', () {
    for (final ch in 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-./+_:'.split('')) {
      expect(canDraw(ch), isTrue, reason: ch);
      expect(textStrokes(ch, 6), isNotEmpty, reason: ch);
    }
    expect(canDraw('é'), isFalse);
  });

  test('text is centred and as wide as said', () {
    final st = textStrokes('BOOT', 6);
    final xs = [for (final s in st) ...[s.x0, s.x1]];
    final w = xs.reduce(math.max) - xs.reduce(math.min);
    expect(w, closeTo(textWidth('BOOT', 6), 0.01));
    expect((xs.reduce(math.max) + xs.reduce(math.min)) / 2, closeTo(0, 0.01));
    expect(textWidth('AB', 12), closeTo(2 * textWidth('AB', 6), 0.01));
  });

  // The slot of an engraved "I" (2 wide, 10 high plus the stroke width) on each face of a block: the bottom of the slot is a plane at
  // the depth; its vertices tell where the strokes went.
  for (final plane in ['top', 'front', 'back', 'left', 'right']) {
    test('engraved I on the $plane face has the right size and direction', () {
      final surf = switch (plane) {
        'top' => [0.0, 0.0, 40.0],
        'front' => [0.0, -20.0, 20.0],
        'back' => [0.0, 20.0, 20.0],
        'left' => [-20.0, 0.0, 20.0],
        _ => [20.0, 0.0, 20.0],
      };
      final res = buildSolid('part B\n+ box c=0,0,20 s=40,40,40\n- text c=${surf.join(',')} size=10 txt=I plane=$plane d=0.3 w=1', resolution: 0.25);
      expect(res.problems, isEmpty);
      final m = res.meshes.first;
      // block extents in the mesh frame
      var lo = [1e9, 1e9, 1e9], hi = [-1e9, -1e9, -1e9];
      for (var i = 0; i < m.tris.length; i += 3) {
        for (var a = 0; a < 3; a++) {
          lo[a] = math.min(lo[a], m.tris[i + a]);
          hi[a] = math.max(hi[a], m.tris[i + a]);
        }
      }
      final nAxis = plane == 'top' ? 2 : (plane == 'front' || plane == 'back' ? 1 : 0);
      final sign = plane == 'top' || plane == 'back' || plane == 'right' ? 1 : -1;
      final bottom = sign > 0 ? hi[nAxis] - 0.3 : lo[nAxis] + 0.3;
      final pl = [1e9, 1e9, 1e9], ph = [-1e9, -1e9, -1e9];
      var n = 0;
      for (var i = 0; i < m.tris.length; i += 3) {
        if ((m.tris[i + nAxis] - bottom).abs() > 0.06) continue;
        var near = true;
        for (var a = 0; a < 3; a++) {
          if (a != nAxis && (m.tris[i + a] - surf[a]).abs() > 8) near = false;
        }
        if (!near) continue;
        n++;
        for (var a = 0; a < 3; a++) {
          pl[a] = math.min(pl[a], m.tris[i + a]);
          ph[a] = math.max(ph[a], m.tris[i + a]);
        }
      }
      expect(n, greaterThan(20));
      final span = [for (var a = 0; a < 3; a++) ph[a] - pl[a]];
      // the other two axes: the width (2 + 1) and the height (10 + 1); in the plane the vertical is Z for the walls, Y for the top
      final vert = plane == 'top' ? 1 : 2;
      final horiz = plane == 'top' || plane == 'front' || plane == 'back' ? 0 : 1;
      expect(span[horiz], closeTo(4.0, 0.7), reason: 'width $span');
      expect(span[vert], closeTo(10.8, 0.7), reason: 'height $span');
    });
  }

  // An "L" is not symmetric: the bar must be on the left and the foot at the bottom as seen from outside.
  for (final plane in ['top', 'front', 'back', 'left', 'right']) {
    test('an L reads the right way on the $plane face', () {
      final surf = switch (plane) {
        'top' => [0.0, 0.0, 40.0],
        'front' => [0.0, -20.0, 20.0],
        'back' => [0.0, 20.0, 20.0],
        'left' => [-20.0, 0.0, 20.0],
        _ => [20.0, 0.0, 20.0],
      };
      final res = buildSolid('part B\n+ box c=0,0,20 s=40,40,40\n- text c=${surf.join(',')} size=10 txt=L plane=$plane d=0.3 w=1', resolution: 0.25);
      final m = res.meshes.first;
      final nAxis = plane == 'top' ? 2 : (plane == 'front' || plane == 'back' ? 1 : 0);
      final sign = plane == 'top' || plane == 'back' || plane == 'right' ? 1 : -1;
      var hi = -1e9, lo = 1e9;
      for (var i = nAxis; i < m.tris.length; i += 3) {
        hi = math.max(hi, m.tris[i]);
        lo = math.min(lo, m.tris[i]);
      }
      final bottom = sign > 0 ? hi - 0.3 : lo + 0.3;
      final horiz = plane == 'top' || plane == 'front' || plane == 'back' ? 0 : 1;
      final vert = plane == 'top' ? 1 : 2;
      var sh = 0.0, sv = 0.0, n = 0;
      for (var i = 0; i < m.tris.length; i += 3) {
        if ((m.tris[i + nAxis] - bottom).abs() > 0.06) continue;
        if ((m.tris[i + horiz] - surf[horiz]).abs() > 8 || (m.tris[i + vert] - surf[vert]).abs() > 8) continue;
        sh += m.tris[i + horiz] - surf[horiz];
        sv += m.tris[i + vert] - surf[vert];
        n++;
      }
      expect(n, greaterThan(20));
      // the bar is on the left of the viewer: -X on top and front, +X on the back, +Y on the left wall, -Y on the right wall
      final leftIsPositive = plane == 'back' || plane == 'left';
      expect(sh / n * (leftIsPositive ? 1 : -1), greaterThan(0.5), reason: 'horizontal mean ${sh / n}');
      expect(sv / n, lessThan(-0.5), reason: 'vertical mean ${sv / n}'); // the foot of the L is at the bottom
    });
  }

  test('raised text stands out', () {
    final plain = meshVol(buildSolid('part B\n+ box c=0,0,5 s=20,20,10', resolution: 0.4));
    final raised = meshVol(buildSolid('part B\n+ box c=0,0,5 s=20,20,10\n+ text c=0,0,10 size=8 txt=ESP plane=top d=0.6', resolution: 0.4));
    expect(raised, greaterThan(plain + 5));
  });

  group('labels on the box', () {
    BoxSpec spec(List<Label> labels) => BoxSpec(width: 40, depth: 66, height: 20, labels: labels);

    test('the compact text is read', () {
      final s = BoxSpec.fromJson({'width': 40, 'depth': 66, 'height': 20, 'labels': 'top 16 20 4 BOOT; front 22 8 5 ESP32_C3 raised'});
      expect(s.labels.length, 2);
      expect(s.labels[0].text, 'BOOT');
      expect(s.labels[1].text, 'ESP32 C3');
      expect(s.labels[1].raised, isTrue);
      expect(s.needsDesign, isTrue);
    });

    test('engraved text on the lid takes material away, raised adds', () {
      final plain = buildBoxDesigned(spec(const []));
      final eng = buildBoxDesigned(spec(const [Label('top', 22, 33, 6, 'ESP')]));
      final rai = buildBoxDesigned(spec(const [Label('top', 22, 33, 6, 'ESP', raised: true)]));
      expect(meshVol2(eng.lid), lessThan(meshVol2(plain.lid) - 1));
      expect(meshVol2(rai.lid), greaterThan(meshVol2(plain.lid) + 1));
    });

    test('text that does not fit is said', () {
      expect(spec(const [Label('top', 3, 33, 6, 'BOOT')]).problems().any((e) => e.contains('sort')), isTrue);
      expect(spec(const [Label('top', 22, 33, 6, 'é')]).problems().any((e) => e.contains('dessine')), isTrue);
    });
  });
}

double meshVol(SolidResult r) => meshVol2(r.meshes.first);

double meshVol2(dynamic m) {
  var v = 0.0;
  final t = m.tris;
  for (var i = 0; i < m.count; i++) {
    final k = i * 9;
    v += (t[k] * (t[k + 4] * t[k + 8] - t[k + 5] * t[k + 7]) -
            t[k + 1] * (t[k + 3] * t[k + 8] - t[k + 5] * t[k + 6]) +
            t[k + 2] * (t[k + 3] * t[k + 7] - t[k + 4] * t[k + 6])) /
        6;
  }
  return v.abs();
}

void moreTests() {
  test('text on a screw hole or an opening is refused', () {
    BoxSpec spec(List<Label> l) => BoxSpec(
        width: 40, depth: 66, height: 20, labels: l, cutouts: const [Cutout('top', 20, 20, 6, 6, round: true, label: 'EN')]);
    expect(spec(const [Label('top', 10, 4, 6, 'BOOT')]).problems().any((e) => e.contains('trou de vis')), isTrue);
    expect(spec(const [Label('top', 20, 20, 4, 'EN')]).problems().any((e) => e.contains('ouverture')), isTrue);
    expect(spec(const [Label('top', 22, 40, 5, 'ESP32')]).problems(), isEmpty);
  });
}
